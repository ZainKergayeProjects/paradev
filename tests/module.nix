{ pkgs, nixpkgs, module }:
let
  inherit (pkgs) lib;
  fakePackage = pkgs.writeShellScriptBin "paradev" "exit 0";
  evaluate = settings: (nixpkgs.lib.nixosSystem {
    system = pkgs.stdenv.hostPlatform.system;
    modules = [ module {
      system.stateVersion = "26.11";
      services.paradev = { package = fakePackage; } // settings;
    } ];
  }).config;
  disabled = evaluate { };
  enabled = evaluate { enable = true; };
  custom = evaluate {
    enable = true;
    createUser = false;
    user = "worker";
    group = "workers";
    dataDir = "/srv/paradev";
    environmentFile = "/run/secrets/paradev.env";
    organization = "Research Team";
    port = 4242;
    extraPackages = [ pkgs.hello ];
    environment.SUPERSET_API_URL = "https://example.invalid";
  };
  service = enabled.systemd.services.paradev;
  customService = custom.systemd.services.paradev;
  invalid = evaluate { enable = true; environmentFile = "relative.env"; };
in
assert !(disabled.systemd.services ? paradev);
assert !(disabled.users.users ? paradev);
assert service.serviceConfig.KillMode == "process";
assert service.serviceConfig.Restart == "on-failure";
assert service.serviceConfig.Type == "simple";
assert !(lib.hasInfix "--daemon" service.serviceConfig.ExecStart);
assert !(service.serviceConfig ? EnvironmentFile);
assert service.environment.HOME == "/var/lib/paradev";
assert enabled.users.users.paradev.isSystemUser;
assert builtins.elem "multi-user.target" service.wantedBy;
assert customService.serviceConfig.User == "worker";
assert customService.serviceConfig.Group == "workers";
assert customService.serviceConfig.WorkingDirectory == "/srv/paradev";
assert customService.serviceConfig.EnvironmentFile == "/run/secrets/paradev.env";
assert customService.environment.SUPERSET_HOME_DIR == "/srv/paradev/.paradev";
assert customService.environment.SUPERSET_API_URL == "https://example.invalid";
assert builtins.elem pkgs.hello customService.path;
assert lib.hasInfix "Research Team" customService.serviceConfig.ExecStart;
assert lib.hasInfix "4242" customService.serviceConfig.ExecStart;
assert !(custom.users.users ? worker);
assert builtins.any (a:
  !a.assertion && a.message == "services.paradev.environmentFile must be an absolute runtime filename."
) invalid.assertions;
pkgs.runCommand "paradev-module-check" { } ''
  mkdir -p "$out"
  cp ${enabled.systemd.units."paradev.service".unit}/paradev.service "$out/paradev.service"
  cp ${custom.systemd.units."paradev.service".unit}/paradev.service "$out/paradev-custom.service"
''
