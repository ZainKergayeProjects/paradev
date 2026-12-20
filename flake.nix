{
  description = "Paradev desktop app built from source";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

  outputs = { self, nixpkgs }:
    let
      system = "x86_64-linux";
      pkgs = import nixpkgs { inherit system; };
      # An independently built Bun can be supplied for a CLI without the
      # upstream Bun executable embedded by nixpkgs' binary package.
      sourceBun = builtins.getEnv "PARADEV_SOURCE_BUN";
      bun = if sourceBun == "" then pkgs.bun else pkgs.stdenv.mkDerivation {
        pname = "bun-local-source-build";
        version = "1.4.4";
        src = builtins.path {
          path = builtins.toPath sourceBun;
          name = "bun-source-build";
        };
        dontUnpack = true;
        dontStrip = true;
        nativeBuildInputs = [ pkgs.autoPatchelfHook ];
        buildInputs = with pkgs; [ stdenv.cc.cc openssl libuv zlib icu ];
        installPhase = ''
          install -Dm755 "$src" "$out/bin/bun"
          ln -s bun "$out/bin/bunx"
        '';
        doInstallCheck = true;
        installCheckPhase = ''
          test "$("$out/bin/bun" --version)" = "1.4.4"
        '';
      };
      codex = pkgs.stdenvNoCC.mkDerivation rec {
        pname = "codex";
        version = "0.174.0";

        src = pkgs.fetchurl {
          url = "https://github.com/openai/codex/releases/download/rust-v${version}/codex-x86_64-unknown-linux-musl.tar.gz";
          hash = "sha256-9yRAMgTpxCzk1PfUo94Vsdeq2yZ80N2G4fjW5tpUrKE=";
        };
        codeModeHostSrc = pkgs.fetchurl {
          url = "https://github.com/openai/codex/releases/download/rust-v${version}/codex-code-mode-host-x86_64-unknown-linux-musl.tar.gz";
          hash = "sha256-nN0xDzb3LnyrYYVqniGCBRIjW9QZI+qx+Gz3NiPRHnQ=";
        };

        dontUnpack = true;
        nativeBuildInputs = [ pkgs.makeWrapper ];
        installPhase = ''
          tar -xzf "$src"
          tar -xzf "$codeModeHostSrc"
          install -Dm755 codex-x86_64-unknown-linux-musl "$out/bin/codex-real"
          install -Dm755 codex-code-mode-host-x86_64-unknown-linux-musl \
            "$out/bin/codex-code-mode-host"
          makeWrapper "$out/bin/codex-real" "$out/bin/codex" \
            --add-flags "--config features.code_mode_host=true"
        '';

        meta = with pkgs.lib; {
          description = "OpenAI Codex CLI";
          homepage = "https://github.com/openai/codex";
          license = licenses.asl20;
          platforms = [ "x86_64-linux" ];
          mainProgram = "codex";
        };
      };
    in
    {
      packages.${system} = rec {
        paradev = import ./nix/paradev.nix { inherit pkgs bun; };
        paradev-cli = import ./nix/paradev-cli.nix {
          inherit pkgs bun;
          inherit (paradev) bunDeps;
          inherit (paradev.compiledApp) src version;
        };

        default = paradev;
        inherit codex;
      };

      nixosModules.paradev = { lib, pkgs, ... }: {
        imports = [ ./nix/module.nix ];
        services.paradev.package = lib.mkDefault self.packages.${pkgs.stdenv.hostPlatform.system}.paradev-cli;
      };
      nixosModules.default = self.nixosModules.paradev;

      checks.${system} = {
        module = import ./tests/module.nix {
          inherit pkgs nixpkgs;
          module = self.nixosModules.paradev;
        };
        headless = self.packages.${system}.paradev-cli;
      };
    };
}
