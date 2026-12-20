# Paradev Nix package

This flake packages the official Paradev 2.0.12 Linux x86_64 AppImage. Linux
support is experimental upstream.

Run it without installing:

```console
nix run .
```

Or add it to a flake input and install `packages.x86_64-linux.paradev`.

The installed executable is `paradev`. It includes OpenAI Codex CLI 0.160.0,
its matching `codex-code-mode-host`, and forces
`features.code_mode_host=true` so Code Mode can start its required companion
process. Its runtime includes Git, GitHub CLI (`gh`), OpenSSH, Bubblewrap, process
utilities, ripgrep, tar/gzip, and notification audio players. Native keyboard
mapping and GTK3 tray libraries are included alongside the standard AppImage
runtime. The package also installs the application launcher, icons, and
`paradev://` / `superset://` URL handlers. The standalone CLI is available as `nix run .#codex`.
