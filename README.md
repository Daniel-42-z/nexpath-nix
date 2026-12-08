# NexPath Nix Flake

Native Nix package and NixOS module for the [NexPath](https://nexpath.vip) desktop proxy client (`x86_64-linux`).

Repackages the official `.deb` with `autoPatchelfHook` and `wrapGAppsHook3` (no `buildFHSEnv` sandbox), preserving both the unprivileged GTK3/AppIndicator system tray icon and privileged VPN/TUN mode on NixOS.

## NixOS usage (GUI tray icon + VPN/TUN mode)

Running `NexPath` under `sudo` breaks the system tray icon because `libayatana-appindicator3` requires the desktop user's session D-Bus (`DBUS_SESSION_BUS_ADDRESS`). Meanwhile, runtime `pkexec` installation of `NexPathTunnel` fails on NixOS because `/etc/systemd/system` is read-only.

Use the NixOS module so the GUI runs unprivileged as your desktop user while `nexpathtunnel.service` runs `NexPathTunnel` as root:

```nix
{
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
    nexpath = {
      url = "github:YOUR_USER/nexpath-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs = { nixpkgs, nexpath, ... }: {
    nixosConfigurations.my-host = nixpkgs.lib.nixosSystem {
      system = "x86_64-linux";
      modules = [
        nexpath.nixosModules.default
        {
          programs.nexpath = {
            enable = true;
            tunMode = true; # defaults to false; set true to enable nexpathtunnel.service for VPN/TUN mode
            # autoStart = true;
          };
        }
      ];
    };
  };
}
```

### Module options (`programs.nexpath`)

- `enable` (`bool`, default `false`): Installs `nexpath` into `environment.systemPackages`.
- `package` (`package`, defaults to this flake's `nexpath`): Package derivation to install.
- `tunMode` (`bool`, default `false`): Enables `nexpathtunnel.service` (syncing `NexPathTunnel` into `/usr/local/lib/NexPathTunnel/NexPathTunnel` so `helper.port` and `helper.log` work as expected), adds `"NexPathTunnel"` to `networking.firewall.trustedInterfaces` (required for sing-box's `mixed`/`system` TUN TCP stack), and sets `networking.firewall.checkReversePath = lib.mkDefault "loose"`.
- `autoStart` (`bool`, default `false`): Installs an XDG autostart desktop entry.

## Standalone usage (System Proxy mode + tray icon)

Without enabling the NixOS module, you can still run the GUI unprivileged with System Proxy mode and the tray icon:

```bash
nix run .#default
```

Never launch `nexpath` with `sudo`; use `programs.nexpath.tunMode = true;` in your NixOS configuration for VPN/TUN mode.

## Automated upstream updates

Package source metadata lives in `sources.json`. To check for a newer release manually:

```bash
nix run .#update
```

This queries NexPath's release API (`/api/public/releases`), fetches the new `.deb` SRI hash via `nix store prefetch-file`, and updates `sources.json`.

### GitHub Actions setup

- `.github/workflows/ci.yml` runs `nix flake check -L` on pushes to `main` and pull requests.
- `.github/workflows/update.yml` runs daily (`04:00 UTC`) and on `workflow_dispatch`, executes `nix run .#update`, verifies the updated package with `nix flake check -L`, opens a PR via `peter-evans/create-pull-request`, and triggers squash auto-merge.

In repository settings on GitHub:

- Enable **Allow auto-merge** and **Allow GitHub Actions to create and approve pull requests**.
- Optional (recommended for full branch protection): add an `AUTO_UPDATE_TOKEN` repository secret (PAT or GitHub App token with `contents: write` and `pull-requests: write`) so PRs opened by `update.yml` trigger `ci.yml` as a required status check before auto-merging (GitHub suppresses `pull_request` workflows for PRs created by the default `GITHUB_TOKEN`).

## Testing

Fast checks (package build, ELF/`ldd`/`RUNPATH`/desktop validation, and NixOS module evaluation):

```bash
nix flake check -L
```

Full NixOS VM test verifying `nexpathtunnel.service`, port `18030`, `helper.port`, `helper.log`, and `rp_filter` (requires KVM):

```bash
nix build .#nexpath.tests.nixos-tun-service -L
```
