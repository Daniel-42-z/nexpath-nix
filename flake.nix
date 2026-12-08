{
  description = "Nix flake and NixOS module for the NexPath proxy client";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
  };

  outputs =
    {
      self,
      nixpkgs,
    }:
    let
      system = "x86_64-linux";
      pkgs = import nixpkgs {
        inherit system;
        config.allowUnfree = true;
      };
      inherit (pkgs) lib;

      nexpathPkg = pkgs.callPackage ./package.nix { };

      updateApp = pkgs.writeShellApplication {
        name = "update-nexpath";
        runtimeInputs = [
          pkgs.coreutils
          pkgs.curl
          pkgs.jq
          pkgs.nix
        ];
        text = builtins.readFile ./scripts/update.sh;
      };

      mkNixosEval =
        nexpathConfig: extraConfig:
        nixpkgs.lib.nixosSystem {
          inherit system;
          modules = [
            self.nixosModules.default
            {
              nixpkgs.config.allowUnfree = true;
              system.stateVersion = "25.11";
              boot.isContainer = true;
              programs.nexpath = nexpathConfig;
            }
            extraConfig
          ];
        };

      evalDefault = mkNixosEval {
        enable = true;
      } { };

      evalTun = mkNixosEval {
        enable = true;
        tunMode = true;
        autoStart = true;
      } { };

      evalStrictRpFilter = mkNixosEval {
        enable = true;
        tunMode = true;
      } {
        networking.firewall.checkReversePath = "strict";
      };

      failingAssertions = cfg: builtins.filter (a: !a.assertion) cfg.config.assertions;
    in
    {
      packages.${system} = {
        nexpath = nexpathPkg;
        default = nexpathPkg;
      };

      overlays.default = final: _prev: {
        nexpath = final.callPackage ./package.nix { };
      };

      nixosModules = {
        nexpath =
          {
            pkgs,
            lib,
            ...
          }:
          {
            imports = [ ./module.nix ];
            programs.nexpath.package = lib.mkDefault self.packages.${pkgs.stdenv.hostPlatform.system}.nexpath;
          };
        default = self.nixosModules.nexpath;
      };

      apps.${system} = {
        default = {
          type = "app";
          program = lib.getExe nexpathPkg;
        };
        update = {
          type = "app";
          program = lib.getExe updateApp;
        };
      };

      checks.${system} = {
        package = nexpathPkg;

        elf-and-desktop =
          pkgs.runCommand "nexpath-elf-and-desktop-check"
            {
              nativeBuildInputs = [
                pkgs.binutils
                pkgs.glibc.bin
                pkgs.gnugrep
              ];
            }
            ''
              pkg="${nexpathPkg}"
              test -x "$pkg/bin/nexpath"
              test -x "$pkg/libexec/nexpath/NexPath"
              test -x "$pkg/libexec/nexpath/NexPathTunnel"

              "$pkg/libexec/nexpath/NexPathTunnel" version | grep -Eq '^[0-9]+$'

              if ldd "$pkg/libexec/nexpath/NexPath" | grep -F "not found"; then
                echo "Missing shared libraries for NexPath" >&2
                exit 1
              fi

              for so in "$pkg/libexec/nexpath/lib/"*.so; do
                if [ "$(basename "$so")" = "libapp.so" ]; then
                  continue
                fi
                if ldd "$so" | grep -F "not found"; then
                  echo "Missing shared libraries for $so" >&2
                  exit 1
                fi
                if readelf -d "$so" | grep -F "/home/runner"; then
                  echo "Stale CI RUNPATH left in $so" >&2
                  exit 1
                fi
              done

              if readelf -d "$pkg/libexec/nexpath/NexPath" | grep -F "/home/runner"; then
                echo "Stale CI RUNPATH left in NexPath" >&2
                exit 1
              fi

              readelf -d "$pkg/libexec/nexpath/lib/libflutter_linux_gtk.so" | grep -F "${pkgs.glib.out}/lib" >/dev/null
              readelf -d "$pkg/libexec/nexpath/lib/libflutter_linux_gtk.so" | grep -F "$pkg/libexec/nexpath/lib" >/dev/null

              grep -Fx "Exec=nexpath %U" "$pkg/share/applications/nexpath.desktop" >/dev/null
              if grep -F "/opt/NexPath" "$pkg/share/applications/nexpath.desktop"; then
                echo "Unpatched /opt/NexPath path in desktop entry" >&2
                exit 1
              fi
              test -f "$pkg/share/icons/hicolor/256x256/apps/nexpath.png"

              touch "$out"
            '';

        nixos-module-eval =
          assert failingAssertions evalDefault == [ ];
          assert evalDefault.config.programs.nexpath.tunMode == false;
          assert !(builtins.elem "NexPathTunnel" evalDefault.config.networking.firewall.trustedInterfaces);
          assert !(evalDefault.config.systemd.services ? nexpathtunnel) || !evalDefault.config.systemd.services.nexpathtunnel.enable;
          assert builtins.elem nexpathPkg evalDefault.config.environment.systemPackages;
          assert failingAssertions evalTun == [ ];
          assert evalTun.config.systemd.services.nexpathtunnel.enable;
          assert evalTun.config.systemd.services.nexpathtunnel.serviceConfig.ExecStart == "/usr/local/lib/NexPathTunnel/NexPathTunnel run";
          assert evalTun.config.networking.firewall.checkReversePath == "loose";
          assert builtins.elem "NexPathTunnel" evalTun.config.networking.firewall.trustedInterfaces;
          assert builtins.any (r: lib.hasInfix "/usr/local/lib/NexPathTunnel" r) evalTun.config.systemd.tmpfiles.rules;
          assert builtins.length evalTun.config.environment.systemPackages > builtins.length evalDefault.config.environment.systemPackages;
          assert builtins.length (failingAssertions evalStrictRpFilter) == 1;
          pkgs.writeText "nexpath-nixos-module-eval" "ok\n";
      };
    };
}
