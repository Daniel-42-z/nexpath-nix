{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.programs.nexpath;
  tunnelDir = "/usr/local/lib/NexPathTunnel";
  tunnelBin = "${tunnelDir}/NexPathTunnel";

  # NexPathTunnel derives helper.port and helper.log beside os.Executable(),
  # and the GUI expects /usr/local/lib/NexPathTunnel/helper.port to exist.
  syncScript = pkgs.writeShellScript "nexpathtunnel-sync" ''
    set -euo pipefail
    src="${cfg.package}/libexec/nexpath/NexPathTunnel"
    dst="${tunnelBin}"

    ${pkgs.coreutils}/bin/install -d -m 0755 "${tunnelDir}"
    if ! ${pkgs.diffutils}/bin/cmp -s "$src" "$dst" 2>/dev/null; then
      tmp="$(${pkgs.coreutils}/bin/mktemp "${tunnelDir}/.NexPathTunnel.XXXXXX")"
      ${pkgs.coreutils}/bin/install -m 0755 "$src" "$tmp"
      ${pkgs.coreutils}/bin/mv -f "$tmp" "$dst"
    fi
  '';
in
{
  options.programs.nexpath = {
    enable = lib.mkEnableOption "NexPath proxy client";

    package = lib.mkOption {
      type = lib.types.package;
      default = pkgs.callPackage ./package.nix { };
      defaultText = lib.literalExpression "inputs.nexpath.packages.\${pkgs.stdenv.hostPlatform.system}.nexpath";
      description = "The NexPath package to install.";
    };

    tunMode = lib.mkEnableOption "the privileged NexPathTunnel daemon for VPN/TUN mode";

    autoStart = lib.mkEnableOption "NexPath desktop autostart";
  };

  config = lib.mkIf cfg.enable {
    environment.systemPackages = [
      cfg.package
    ]
    ++ lib.optional cfg.autoStart (
      pkgs.makeAutostartItem {
        name = "nexpath";
        package = cfg.package;
      }
    );

    # Sing-box's default "mixed" (and "system") TUN stack injects NATed TCP SYNs
    # back into the kernel as incoming packets on interface NexPathTunnel.
    # Without trusting NexPathTunnel in the firewall, nixos-fw drops all TCP traffic.
    networking.firewall = lib.mkIf cfg.tunMode {
      checkReversePath = lib.mkDefault "loose";
      trustedInterfaces = [ "NexPathTunnel" ];
    };

    assertions = [
      {
        assertion =
          cfg.tunMode
          -> config.networking.firewall.checkReversePath != true
          && config.networking.firewall.checkReversePath != "strict";
        message = ''
          programs.nexpath.tunMode requires networking.firewall.checkReversePath
          to be set to false or "loose".
        '';
      }
    ];

    systemd.tmpfiles.rules = lib.mkIf cfg.tunMode [
      "d ${tunnelDir} 0755 root root -"
    ];

    systemd.services.nexpathtunnel = lib.mkIf cfg.tunMode {
      description = "NexPath Tunnel Service";
      after = [
        "network-online.target"
        "systemd-tmpfiles-setup.service"
        "systemd-tmpfiles-resetup.service"
      ];
      wants = [ "network-online.target" ];
      wantedBy = [ "multi-user.target" ];
      restartTriggers = [ cfg.package ];

      path = [
        pkgs.iproute2
        pkgs.iptables
        pkgs.nftables
      ];

      serviceConfig = {
        Type = "simple";
        ExecStartPre = "${syncScript}";
        ExecStart = "${tunnelBin} run";
        ExecStopPost = "-${pkgs.coreutils}/bin/rm -f ${tunnelDir}/helper.port";
        WorkingDirectory = tunnelDir;
        Restart = "on-failure";
        RestartSec = 3;

        NoNewPrivileges = true;
        ProtectSystem = "full";
        ReadWritePaths = [ tunnelDir ];
        ProtectHome = true;
        PrivateTmp = true;
        ProtectControlGroups = true;
        ProtectKernelModules = true;
        ProtectKernelLogs = true;
        RestrictSUIDSGID = true;
        LockPersonality = true;
      };
    };
  };
}
