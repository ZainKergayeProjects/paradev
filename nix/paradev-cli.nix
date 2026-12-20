{ pkgs, bun, src, version, bunDeps }:
let
  inherit (pkgs) lib;
  node = pkgs.nodejs_22;
  runtimeInputs = with pkgs; [
    git gh openssh procps curl bashInteractive coreutils findutils gnugrep gnused
    ripgrep gnutar gzip unzip
  ];
  compiledHost = pkgs.stdenv.mkDerivation {
    pname = "paradev-cli-compiled";
    inherit version src;
    nativeBuildInputs = with pkgs; [ bun node node-gyp python3 pkg-config ];
    dontConfigure = true;
    dontStrip = true; # The Bun executable contains the compiled CLI payload.
    env = {
      npm_config_nodedir = "${node}";
      npm_config_build_from_source = "true";
      LD_LIBRARY_PATH = lib.makeLibraryPath [ pkgs.stdenv.cc.cc ];
      CI = "1";
    };
    postPatch = ''
      # Use Nix's Node runtime and locally rebuilt addons, without build-time downloads.
      substituteInPlace packages/cli/scripts/build-dist.ts \
        --replace-fail 'chmodSync,' 'chmodSync, symlinkSync,' \
        --replace-fail 'await downloadAndExtractNode(target, join(stagingRoot, "lib"));' \
          'symlinkSync("${node}/bin/node", join(stagingRoot, "lib", "node"));' \
        --replace-fail 'await fixNativeBinariesForNode(join(stagingRoot, "lib"), target);' "" \
        --replace-fail '"bunx",' '"bun",' \
        --replace-fail '"cli-framework",' '"../cli-framework/src/bin.ts",' \
        --replace-fail '`--target=bun-''${target}`,' ""
    '';
    buildPhase = ''
      runHook preBuild
      export HOME="$TMPDIR/home"
      mkdir -p "$HOME" "$TMPDIR/bun-cache"
      for cachedPackage in ${bunDeps}/*; do
        ln -s "$cachedPackage" "$TMPDIR/bun-cache/"
      done
      bun install --filter '@superset/desktop' --filter '@superset/cli' \
        --offline --frozen-lockfile --ignore-scripts --backend=copyfile \
        --cache-dir "$TMPDIR/bun-cache"
      chmod -R u+w node_modules
      patchShebangs node_modules
      # Compile for Node's ABI, independently of the desktop's Electron addons.
      for package in packages/host-service/node_modules/better-sqlite3 \
        packages/host-service/node_modules/node-pty \
        packages/workspace-fs/node_modules/@parcel/watcher; do
        # The nixpkgs node-gyp wrapper forces its own Node version and headers.
        (cd "$package" && ${node}/bin/node \
          ${pkgs.node-gyp}/lib/node_modules/node-gyp/bin/node-gyp.js \
          rebuild --nodedir=${node} --target=${node.version} --jobs="$NIX_BUILD_CORES")
      done
      watcher=$(realpath packages/workspace-fs/node_modules/@parcel/watcher)
      cp "$watcher/build/Release/watcher.node" \
        "$watcher/../watcher-linux-x64-glibc/watcher.node"
      bun run --filter '@superset/i18n' build
      cd packages/cli
      bun run scripts/build-dist.ts --target=linux-x64
      runHook postBuild
    '';
    installPhase = ''
      runHook preInstall
      mkdir -p "$out"
      cp -r dist/superset-linux-x64/. "$out/"
      chmod -R u+w "$out"
      install -Dm644 ../../LICENSE.md "$out/share/licenses/paradev/LICENSE.md"
      runHook postInstall
    '';
    dontFixup = true;
  };
in
pkgs.stdenv.mkDerivation {
  pname = "paradev-cli";
  inherit version;
  dontUnpack = true;
  dontConfigure = true;
  dontBuild = true;
  dontStrip = true;
  nativeBuildInputs = with pkgs; [ makeWrapper autoPatchelfHook python3 node ];
  # A source-built Bun can link against ICU rather than embedding it.
  buildInputs = [ pkgs.icu ];
  installPhase = ''
    runHook preInstall
    mkdir -p "$out"
    cp -r ${compiledHost}/. "$out/"
    chmod -R u+w "$out"
    # Use the native addon built above, not npm's platform prebuilds.
    rm -rf "$out/lib/node_modules/node-pty/prebuilds" \
      "$out/lib/node_modules/node-pty/third_party/conpty"
    find "$out/lib/node_modules" -name '*.musl.node' -delete
    # Native build products and non-Linux prebuilds are not runtime inputs.
    find "$out/lib/node_modules" -type d \
      \( -name obj.target -o -name .deps -o -name darwin-arm64 -o -name darwin-x64 -o -name win32-x64 -o -name win32-arm64 \) \
      -prune -exec rm -rf {} +
    patchShebangs "$out/bin"
    wrapProgram "$out/bin/superset" --prefix PATH : ${lib.makeBinPath runtimeInputs}
    wrapProgram "$out/bin/superset-host" --prefix PATH : ${lib.makeBinPath runtimeInputs}
    runHook postInstall
  '';
  doInstallCheck = true;
  installCheckPhase = ''
    runHook preInstallCheck
    export HOME="$TMPDIR/check-home"
    export SHELL="${pkgs.bashInteractive}/bin/bash"
    mkdir -p "$HOME"
    "$out/bin/paradev" --version
    "$out/bin/paradev" start --help
    ${node}/bin/node - "$out" <<'JS'
    const path = require('node:path');
    const root = path.join(process.argv[2], 'lib/node_modules');
    const Database = require(path.join(root, 'better-sqlite3'));
    const db = new Database(':memory:');
    if (db.prepare('SELECT 42 AS value').get().value !== 42) throw new Error('SQLite failed');
    db.close();
    require(path.join(root, '@parcel/watcher'));
    const pty = require(path.join(root, 'node-pty'));
    const terminal = pty.spawn('${pkgs.bash}/bin/bash', ['-c', 'printf paradev-pty-ok'], {
      name: 'xterm', cols: 80, rows: 24, env: process.env,
    });
    let output = "";
    const deadline = setTimeout(() => { terminal.kill(); process.exit(1); }, 10000);
    terminal.onData(data => { output += data; });
    terminal.onExit(({exitCode}) => {
      clearTimeout(deadline);
      if (exitCode !== 0 || !output.includes('paradev-pty-ok')) process.exit(1);
      console.log('Node native runtimes and terminal spawn passed');
    });
    JS
    python3 ${../tests/host-smoke.py} "$out"
    runHook postInstallCheck
  '';
  passthru = { inherit compiledHost; };
  meta = {
    description = "Paradev standalone CLI and headless host server";
    homepage = "https://docs.paradev.com/cli/host-server";
    license = lib.licenses.mit;
    platforms = [ "x86_64-linux" ];
    mainProgram = "paradev";
  };
}
