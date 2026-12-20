# Paradev Nix package

This flake builds Paradev 2.0.21 from its upstream source release for Linux
x86_64. Linux support is experimental upstream.

```console
nix build .
nix run .
```

Or add it to a flake input and install `packages.x86_64-linux.paradev`.
The installed executable is `paradev`, with a desktop launcher, icons, and
`paradev://` / `superset://` URL handlers.

The build fetches dependencies using upstream's frozen Bun lockfile and a
fixed-output cache. Application compilation and native-module rebuilds run
offline in the Nix sandbox. The Electron version comes from the pinned
nixpkgs input; the native modules are rebuilt against its matching headers.
Self-updates are disabled; update this package through Nix.
Install checks load the packaged native modules, start a PTY, and exercise the
bundled Paradev CLI.

The Paradev application and CLI code, native addons, and Electron are defined
using source builds. The CLI currently embeds Bun's runtime, which nixpkgs
obtains as an upstream binary. Nix may also substitute cached builds of these
packages and their build tools. To force a local rebuild of Electron and the
compiled app, run the following before `nix build .`:

```console
nix build --rebuild --no-link .#paradev.electron.unwrapped
nix build --rebuild --no-link .#paradev.compiledApp
```

To use a locally source-built Bun instead of the nixpkgs Bun binary, point the
flake at its executable. This copies the executable into the Nix store and
uses it to build both CLIs. The Bun build itself is not managed by this flake;
the environment variable and `--impure` are required for subsequent builds.
For Bun 1.4.4, use its `build:release:local` profile with the WebKit commit
specified in Bun's `scripts/build/deps/webkit.ts`: the regular release profile
downloads a prebuilt WebKit. Bun's own build still needs a bootstrap Bun and
other build tools. See [Bun's source build instructions](https://github.com/oven-sh/bun/blob/bun-v1.4.4/CONTRIBUTING.md#building-webkit-locally--debug-mode-of-jsc).

```console
PARADEV_SOURCE_BUN=/absolute/path/to/bun nix build --impure .#paradev
PARADEV_SOURCE_BUN=/absolute/path/to/bun nix flake check --impure .
```

Electron includes Chromium and its rebuild requires substantial disk space and
build time. The experimental `pdev` helper is omitted because upstream publishes
it as a precompiled executable without its source. Agent CLIs can be installed
separately. The optional `codex` flake output still uses upstream's Codex
binary; it is not included in the desktop or standalone host packages.

The runtime includes Git, GitHub CLI (`gh`), OpenSSH, Bubblewrap, process
utilities, ripgrep, tar/gzip, notification audio players, and native keyboard
and GTK3 tray libraries.

## Choosing coding agents

Paradev includes integrations for Claude Code, Codex, Gemini CLI, OpenCode,
and other agents. The desktop and standalone host packages do not include
those agent CLIs by default. Install only the agents you want and make them
available on the machine that runs the workspace. Paradev can find existing
agent executables on `PATH`; the same Paradev package can be shared by users
who choose different agents.

For example, a NixOS user can select Claude Code and add other agents by
uncommenting them:

```nix
{ lib, pkgs, ... }: {
  # Claude Code is unfree; merge this with any existing unfree policy.
  nixpkgs.config.allowUnfreePredicate = pkg:
    builtins.elem (lib.getName pkg) [ "claude-code" ];

  environment.systemPackages = with pkgs; [
    claude-code
    # codex
    # gemini-cli
    # opencode
  ];
}
```

For per-user selection, put the chosen packages in that user's Home Manager
`home.packages` instead. If using Claude Code, allow it in the nixpkgs
configuration used by Home Manager.

Nixpkgs' `claude-code` package contains a vendor-provided precompiled
executable. Choosing it downloads that agent binary; it is separate from the
source-built Paradev package. Agent packages have their own licenses and
distribution methods. The optional `codex` output of this flake also uses a
precompiled executable. Users can instead provide their own agent executables.

Choose the installed agent when creating a workspace or configure the list in
**Settings → Terminal → Agent settings**. Some agents, including Gemini CLI,
must be added there before they appear. Sign in to each provider separately.
If a desktop launcher cannot find an installed agent, start `paradev` from a
shell where that agent is on `PATH`, or add it to the graphical session's
`PATH`. See [Paradev's agent settings](https://github.com/ParadevAI/Paradev/blob/desktop-v2.0.21/apps/docs/content/docs/agent-integration.mdx#agent-settings).

Agent integrations occupy some space in the app, but adding or removing an
agent package does not rebuild Paradev. Electron and its dependencies remain
the largest part of the desktop installation.

## Headless hosts on NixOS

Paradev's [standalone host](https://docs.paradev.com/cli/host-server) runs
without Electron, X11, or a desktop session. This flake exposes it as
`packages.x86_64-linux.paradev-cli` (`nix run .#paradev-cli -- --help`).
It builds the CLI, host server, and terminal daemon from source and rebuilds
native addons for the pinned Node 22 runtime. Agent CLIs are optional.

Add this flake as an input named `paradev`, then include its module in each
machine's `nixosSystem.modules`:

```nix
modules = [
  paradev.nixosModules.default
  ({ pkgs, ... }: {
    services.paradev = {
      enable = true;
      environmentFile = "/run/secrets/paradev.env";
      organization = "your-org"; # ID, slug, or name
      extraPackages = [
        # Add only the agents and tools this host should run, for example:
        # pkgs.claude-code  # unfree, precompiled
        # pkgs.codex
        # pkgs.gemini-cli
        # pkgs.opencode
      ];
    };
  })
];
```

Provision `/run/secrets/paradev.env` through your secret manager, or use a
persistent root-readable file such as `/etc/paradev/host.env` instead. Its
contents are systemd environment-file assignments:

```ini
SUPERSET_API_KEY=sk_live_replace_me
# Optional, for private GitHub repositories:
GH_TOKEN=replace_me
```

Keep the filename a quoted string in Nix; do not put the key or a secret
file path literal in the configuration. API keys come from Paradev's
Settings → API Keys. An organization is required when the key can access
more than one. Agent-provider credentials can be supplied in the same file
or configured as the service user. See [headless authentication and remote
access](https://docs.paradev.com/remote-access).

The `extraPackages` list adds the selected executables to the service's
`PATH`; it defaults to empty. A headless host uses its own service user and
home directory, so authenticate the selected agents for that user or provide
their credentials through the environment file.

The service starts at boot as `paradev:paradev`, with home `/var/lib/paradev`
and state in `/var/lib/paradev/.paradev`. Repositories and agent settings
persist there. Set `user`, `group`, `dataDir`, and `createUser = false` to
use an existing account. Run management commands as that account with the
same home, organization, and authentication as the service.

```console
sudo nixos-rebuild switch --flake .#your-host
systemctl status paradev
journalctl -u paradev -f
```

The host listens only on loopback (an automatic port, or `services.paradev.port`)
and connects out to the Paradev relay; the module opens no firewall ports.
Remote access requires Paradev's paid plan. See [Bring Your Own
Cloud](https://docs.paradev.com/bring-your-own-cloud).

The unit uses foreground `paradev start`, `Restart=on-failure`, and upstream's
required `KillMode=process`: host restarts preserve terminals and agents.
Stopping the unit leaves those terminal processes running; to end them too,
stop the unit first, then run `paradev stop --terminals` as the same account
with its authentication. Self-updates stay off; deploy updates with Nix.

Run `nix flake check` to verify the module configurations and build/test the
standalone host. The runtime checks exercise SQLite, filesystem-watcher
loading, a real PTY spawn, and host/chat database startup in a temporary home
with fake credentials. Relay registration still requires your API key.

## Continuous integration

Two GitHub Actions workflows run on pull requests, pushes to `maain`, `main`, or `master`,
and manual dispatch:

- **Build** builds the desktop app and standalone host.
- **Tests** runs `nix flake check`, covering module configurations and the
  headless native-addon, terminal, migration, and startup checks.

Both use pinned action commits and the `zain-system-cache` Cachix cache, matching
[nixosdotfiles](https://github.com/ZainKergaye/nixosdotfiles/blob/master/.github/workflows/build-pr.yml).
Set the repository secret `CACHIX_AUTH_TOKEN` to allow uploads on pushes and
manual runs. Pull requests only download cached builds and receive no Cachix
token. No Paradev API key is needed for CI.

Builds run one Nix job at a time to limit memory and disk usage on hosted
runners.
