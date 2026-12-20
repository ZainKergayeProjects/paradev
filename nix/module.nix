{ config, lib, pkgs, utils, ... }:
let
  cfg = config.services.paradev;
in
{
  options.services.paradev = {
    enable = lib.mkEnableOption "the Paradev headless host";
    package = lib.mkOption {
      type = lib.types.package;
      description = "Standalone Paradev CLI package, including superset-host.";
    };
    user = lib.mkOption {
      type = lib.types.str;
      default = "paradev";
      description = "User that owns the host's repositories, terminals, and agent credentials.";
    };
    group = lib.mkOption {
      type = lib.types.str;
      default = "paradev";
      description = "Group under which the host runs.";
    };
    createUser = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Create the configured service user and group. Disable when using an existing account.";
    };
    dataDir = lib.mkOption {
      type = lib.types.str;
      default = "/var/lib/paradev";
      description = "Persistent home for repositories, Paradev state, and agent configuration.";
    };
    environmentFile = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "/run/secrets/paradev.env";
      description = ''
        Runtime environment file containing SUPERSET_API_KEY and optionally GH_TOKEN
        and provider credentials. Use a quoted absolute filename, not a Nix path
        literal, to keep credentials out of the Nix store. Null uses saved CLI login.
      '';
    };
    organization = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Organization ID, slug, or name. Required for keys belonging to multiple organizations.";
    };
    port = lib.mkOption {
      type = lib.types.nullOr lib.types.port;
      default = null;
      description = "Loopback host-server port. Null lets Paradev choose an available port.";
    };
    extraPackages = lib.mkOption {
      type = lib.types.listOf lib.types.package;
      default = [ ];
      example = lib.literalExpression "[ pkgs.codex pkgs.nodejs pkgs.nix ]";
      description = "Agent CLIs and development tools available to the host and its terminals.";
    };
    environment = lib.mkOption {
      type = lib.types.attrsOf lib.types.str;
      default = { };
      description = "Additional non-secret service environment variables. Put secrets in environmentFile.";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = lib.hasPrefix "/" cfg.dataDir;
        message = "services.paradev.dataDir must be an absolute path.";
      }
      {
        assertion = cfg.environmentFile == null || lib.hasPrefix "/" cfg.environmentFile;
        message = "services.paradev.environmentFile must be an absolute runtime filename.";
      }
    ];
    users.users = lib.mkIf cfg.createUser {
      ${cfg.user} = {
        isSystemUser = true;
        group = cfg.group;
        home = cfg.dataDir;
        createHome = true;
        shell = pkgs.bashInteractive;
      };
    };
    users.groups = lib.mkIf cfg.createUser { ${cfg.group} = { }; };
    systemd.tmpfiles.rules = [
      "d ${lib.escapeShellArg cfg.dataDir} 0750 ${cfg.user} ${cfg.group} -"
    ];
    environment.systemPackages = [ cfg.package ];
    systemd.services.paradev = {
      description = "Paradev headless host";
      documentation = [ "https://docs.paradev.com/cli/host-server" ];
      wantedBy = [ "multi-user.target" ];
      wants = [ "network-online.target" ];
      after = [ "network-online.target" ];
      path = [ cfg.package pkgs.bashInteractive ] ++ cfg.extraPackages;
      environment = {
        HOME = cfg.dataDir;
        SUPERSET_HOME_DIR = "${cfg.dataDir}/.paradev";
        SHELL = "${pkgs.bashInteractive}/bin/bash";
      } // cfg.environment;
      serviceConfig = {
        Type = "simple";
        User = cfg.user;
        Group = cfg.group;
        WorkingDirectory = cfg.dataDir;
        ExecStart = utils.escapeSystemdExecArgs (
          [ "${cfg.package}/bin/paradev" "start" ]
          ++ lib.optionals (cfg.organization != null) [ "--org" cfg.organization ]
          ++ lib.optionals (cfg.port != null) [ "--port" (toString cfg.port) ]
        );
        Restart = "on-failure";
        RestartSec = 5;
        # Upstream requires this so restarting the host preserves terminals/agents.
        KillMode = "process";
        TimeoutStopSec = 30;
      } // lib.optionalAttrs (cfg.environmentFile != null) {
        EnvironmentFile = cfg.environmentFile;
      };
    };
  };
}
