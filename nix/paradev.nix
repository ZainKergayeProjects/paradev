{ pkgs, bun }:
let
  inherit (pkgs) lib;
  version = "2.0.20";
  electron = pkgs.electron_44;
  src = pkgs.fetchurl {
    url = "https://github.com/ParadevAI/Paradev/archive/refs/tags/desktop-v${version}.tar.gz";
    hash = "sha256-YxLNbosmG2qjDFulxMkOrba8idPntTngrucyu0pXFDc=";
  };
  bunDeps = pkgs.stdenvNoCC.mkDerivation {
    pname = "paradev-bun-deps";
    inherit version src;
    nativeBuildInputs = [ bun pkgs.cacert pkgs.git pkgs.python3 ];
    dontConfigure = true;
    dontBuild = true;
    installPhase = ''
      export HOME="$TMPDIR/home"
      mkdir -p "$HOME"
      bun install --filter '@superset/desktop' --filter '@superset/cli' --frozen-lockfile --ignore-scripts --cache-dir "$out"
      find "$out" -name '*.npm' -delete
      python3 ${./relativize-cache.py} "$out"
    '';
    dontFixup = true;
    outputHashMode = "recursive";
    outputHashAlgo = "sha256";
    outputHash = "sha256-z5qLkTjbR99OgRulDn9rqVYfnF95Sa3BytuwGnPgOTE=";
  };
  desktopItem = pkgs.makeDesktopItem {
    name = "paradev";
    desktopName = "Paradev";
    comment = "Workspace for coding agents";
    exec = "paradev %U";
    icon = "paradev";
    startupWMClass = "superset";
    categories = [ "Development" "IDE" ];
    mimeTypes = [ "x-scheme-handler/paradev" "x-scheme-handler/superset" ];
    actions.new-window = { name = "New Window"; exec = "paradev --new-window"; };
  };
  runtimeInputs = with pkgs; [
    git gh openssh procps ripgrep gnutar gzip bubblewrap xdg-utils
    pulseaudio alsa-utils
  ];
  runtimeLibraries = with pkgs; [
    libsecret libappindicator libxkbfile gtk4 libGL libnotify pipewire
    libpulseaudio speechd-minimal pciutils
  ];
  compiledApp = pkgs.stdenv.mkDerivation {
    pname = "paradev-compiled";
    inherit version src;
    nativeBuildInputs = with pkgs; [
      bun nodejs_24 python3 pkg-config patchelf
    ];
    buildInputs = with pkgs; [ gtk3 libx11 libxkbfile libsecret libappindicator ];
    env = {
      ELECTRON_SKIP_BINARY_DOWNLOAD = "1";
      npm_config_nodedir = electron.headers;
      npm_config_build_from_source = "true";
      CI = "1";
      LD_LIBRARY_PATH = lib.makeLibraryPath [ pkgs.stdenv.cc.cc pkgs.libx11 pkgs.libxkbfile ];
    };
    postPatch = ''
      # The hosted telemetry endpoint is private and optional without a Sentry DSN.
      substituteInPlace apps/desktop/src/main/env.main.ts \
        --replace-fail 'SAZABI_OTLP_URL_HOST_SERVICE: z.url(),' 'SAZABI_OTLP_URL_HOST_SERVICE: z.url().optional(),'
      substituteInPlace packages/cli/package.json \
        --replace-fail '"build": "cli-framework build"' '"build": "bun ../cli-framework/src/bin.ts build"'
      substituteInPlace apps/desktop/src/main/lib/auto-updater.ts \
        --replace-fail 'const IS_AUTO_UPDATE_PLATFORM = PLATFORM.IS_MAC || PLATFORM.IS_LINUX;' 'const IS_AUTO_UPDATE_PLATFORM = false;'
      # Paradev generates agent wrappers from this template.  On NixOS there
      # is no /bin/bash, so the wrapper otherwise dies before it can locate
      # Codex or any other Bash-based agent CLI.
      substituteInPlace packages/agent-setup/src/agent-wrappers-common.ts \
        --replace-fail '#!/bin/bash' '#!${pkgs.bash}/bin/bash'
    '';
    dontConfigure = true;
    dontStrip = true; # Bun's compiled CLI stores its program in the executable.
    buildPhase = ''
      runHook preBuild
      export HOME="$TMPDIR/home"
      mkdir -p "$HOME"
      mkdir -p "$TMPDIR/bun-cache"
      for cachedPackage in ${bunDeps}/*; do
        ln -s "$cachedPackage" "$TMPDIR/bun-cache/"
      done
      bun install --filter '@superset/desktop' --filter '@superset/cli' --offline --frozen-lockfile --ignore-scripts \
        --backend=copyfile --cache-dir "$TMPDIR/bun-cache"
      chmod -R u+w node_modules
      patchShebangs node_modules
      export npm_config_jobs="$NIX_BUILD_CORES"
      while IFS= read -r -d "" binary; do
        interpreter=$(patchelf --print-interpreter "$binary" 2>/dev/null || true)
        case "$interpreter" in
          */ld-linux-x86-64.so.2)
            patchelf --set-interpreter "$(cat $NIX_CC/nix-support/dynamic-linker)" "$binary"
            ;;
        esac
      done < <(find node_modules -type f -executable -print0)
      cd apps/desktop
      # pdev is distributed separately as a precompiled executable.
      substituteInPlace package.json --replace-fail '"bundle:pdev": "bun run scripts/build-bundled-pdev.ts"' '"bundle:pdev": "true"'
      substituteInPlace package.json \
        --replace-fail '"electron": "44.10.0"' '"electron": "${electron.version}"'
      substituteInPlace scripts/build-bundled-cli.ts \
        --replace-fail '`--target=''${getBunTarget()}`, ' ""
      substituteInPlace electron-builder.ts \
        --replace-fail 'const config: Configuration = {' 'const config: Configuration = { buildDependenciesFromSource: true,'
      bun run install:deps
      export NODE_ENV=production
      bun run generate:icons
      bun run compile:app
      bun run copy:native-modules
      bun run validate:native-runtime
      bunx --no-install electron-builder --linux --dir --publish never \
        --config electron-builder.ts \
        --config.npmRebuild=false \
        --config.electronDist=${electron.dist} \
        --config.electronVersion=${electron.version}
      runHook postBuild
    '';
    installPhase = ''
      runHook preInstall
      mkdir -p "$out/lib/paradev"
      cp -r release/linux-unpacked/. "$out/lib/paradev/"
      install -Dm644 ../../LICENSE.md "$out/share/licenses/paradev/LICENSE.md"
      install -Dm644 src/resources/build/icons/icon.png "$out/share/icons/hicolor/1024x1024/apps/paradev.png"
      runHook postInstall
    '';
    # Final ELF patching and runtime checks belong to the packaging derivation.
    dontFixup = true;
  };
in
pkgs.stdenv.mkDerivation {
  pname = "paradev";
  inherit version;
  dontUnpack = true;
  dontConfigure = true;
  dontBuild = true;
  dontStrip = true;
  nativeBuildInputs = with pkgs; [ makeWrapper wrapGAppsHook3 autoPatchelfHook ];
  buildInputs = with pkgs; [
    gtk3 libx11 libxkbfile libsecret libappindicator nss nspr libgbm alsa-lib
    libpulseaudio flac libxslt icu
  ];
  installPhase = ''
    runHook preInstall
    mkdir -p "$out"
    cp -r ${compiledApp}/. "$out/"
    chmod -R u+w "$out"
    nativeModules="$out/lib/paradev/resources/app.asar.unpacked/node_modules"
    cp "$nativeModules/@parcel/watcher/build/Release/watcher.node" \
      "$nativeModules/@parcel/watcher-linux-x64-glibc/watcher.node"
    rm -rf "$nativeModules/@parcel/watcher-linux-x64-musl"
    # npm tarballs can contain prebuilt native modules for several platforms.
    # The native rebuild above supplies the Linux modules we actually use.
    rm -rf "$nativeModules/node-pty/prebuilds" \
      "$nativeModules/bufferutil/prebuilds" \
      "$nativeModules/utf-8-validate/prebuilds" \
      "$nativeModules/node-pty/third_party/conpty" \
      "$nativeModules/expo-device-hub/vendor/serve-sim"
    find "$nativeModules" -name '*.musl.node' -delete
    mkdir -p "$out/libexec/paradev-cli"
    ln -s "$out/lib/paradev/resources/resources/bin/superset" \
      "$out/libexec/paradev-cli/paradev"
    ln -s "$out/lib/paradev/resources/resources/bin/superset" \
      "$out/libexec/paradev-cli/superset"
    makeWrapper "$out/lib/paradev/superset" "$out/bin/paradev" \
      --unset ELECTRON_RUN_AS_NODE \
      --prefix PATH : "$out/libexec/paradev-cli:${lib.makeBinPath runtimeInputs}" \
      --prefix LD_LIBRARY_PATH : ${lib.makeLibraryPath runtimeLibraries}
    mkdir -p "$out/share/applications"
    cp ${desktopItem}/share/applications/paradev.desktop "$out/share/applications/"
    runHook postInstall
  '';
  doInstallCheck = true;
  installCheckPhase = ''
    runHook preInstallCheck
    export HOME="$TMPDIR/check-home"
    mkdir -p "$HOME"
    ELECTRON_RUN_AS_NODE=1 "$out/lib/paradev/superset" - "$out" <<'JS'
    const path = require("node:path");
    const root = path.join(process.argv[2], "lib/paradev/resources/app.asar/node_modules");
    for (const name of ["better-sqlite3", "node-pty", "native-keymap", "@parcel/watcher"]) {
      const binding = require(path.join(root, name));
      if (name === "better-sqlite3") new binding(":memory:").close();
      console.log("Loaded native runtime: " + name);
    }
    for (const [name, binary] of [["bufferutil", "bufferutil.node"], ["utf-8-validate", "validation.node"]]) {
      require(path.join(root, name, "build/Release", binary));
      console.log("Loaded rebuilt native runtime: " + name);
    }
    const pty = require(path.join(root, "node-pty"));
    const terminal = pty.spawn("${pkgs.bash}/bin/bash", ["-c", "printf paradev-pty-ok"], {
      name: "xterm", cols: 80, rows: 24, env: process.env,
    });
    let output = "";
    const deadline = setTimeout(() => { terminal.kill(); process.exit(1); }, 10000);
    terminal.onData(data => { output += data; });
    terminal.onExit(({exitCode}) => {
      clearTimeout(deadline);
      if (exitCode !== 0 || !output.includes("paradev-pty-ok")) process.exit(1);
      console.log("Terminal spawn passed");
    });
    JS
    "$out/lib/paradev/resources/resources/bin/superset" --version
    runHook postInstallCheck
  '';
  passthru = { inherit bun bunDeps electron compiledApp; };
  meta = {
    description = "Desktop workspace for running coding agents in parallel";
    homepage = "https://github.com/ParadevAI/Paradev";
    license = lib.licenses.mit;
    platforms = [ "x86_64-linux" ];
    mainProgram = "paradev";
  };
}
