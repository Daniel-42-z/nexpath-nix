{
  lib,
  stdenv,
  fetchurl,
  dpkg,
  autoPatchelfHook,
  wrapGAppsHook3,
  makeWrapper,
  at-spi2-atk,
  ayatana-ido,
  cairo,
  fontconfig,
  gdk-pixbuf,
  glib,
  gsettings-desktop-schemas,
  gtk3,
  harfbuzz,
  hicolor-icon-theme,
  libayatana-appindicator,
  libayatana-indicator,
  libdbusmenu-gtk3,
  libepoxy,
  pango,
  xdg-utils,
  zlib,
  testers,
}:
let
  source = builtins.fromJSON (builtins.readFile ./sources.json);
in
stdenv.mkDerivation (finalAttrs: {
  pname = "nexpath";
  inherit (source) version;

  src = fetchurl {
    inherit (source) url hash;
  };

  nativeBuildInputs = [
    dpkg
    autoPatchelfHook
    wrapGAppsHook3
    makeWrapper
  ];

  buildInputs = [
    at-spi2-atk
    ayatana-ido
    cairo
    fontconfig
    gdk-pixbuf
    glib
    gsettings-desktop-schemas
    gtk3
    harfbuzz
    hicolor-icon-theme
    libayatana-appindicator
    libayatana-indicator
    libdbusmenu-gtk3
    libepoxy
    pango
    stdenv.cc.cc.lib
    zlib
  ];

  dontConfigure = true;
  dontBuild = true;
  # Never strip Dart AOT (libapp.so) or Go pclntab (NexPathTunnel).
  dontStrip = true;
  # Wrap manually in postFixup so libexec/nexpath/NexPath keeps its exact filename and NexPathTunnel is unwrapped.
  dontWrapGApps = true;
  # Patch ELF files selectively in postFixup so Dart AOT libapp.so is never altered.
  dontAutoPatchelf = true;

  appendRunpaths = [
    "${placeholder "out"}/libexec/nexpath/lib"
  ];

  unpackPhase = ''
    runHook preUnpack
    dpkg-deb -x "$src" .
    runHook postUnpack
  '';

  installPhase = ''
    runHook preInstall

    mkdir -p "$out/bin" "$out/libexec/nexpath" "$out/share/applications" "$out/share/icons"
    cp -a opt/NexPath/. "$out/libexec/nexpath/"
    chmod +x "$out/libexec/nexpath/NexPath" "$out/libexec/nexpath/NexPathTunnel"

    cp -a usr/share/icons/. "$out/share/icons/"
    substitute usr/share/applications/nexpath.desktop "$out/share/applications/nexpath.desktop" \
      --replace-fail "Exec=/opt/NexPath/NexPath" "Exec=nexpath"

    runHook postInstall
  '';

  postFixup = ''
    addAutoPatchelfSearchPath "$out/libexec/nexpath/lib"

    patchelfTargets=("$out/libexec/nexpath/NexPath")
    for libFile in "$out/libexec/nexpath/lib/"*.so; do
      if [ "$(basename "$libFile")" != "libapp.so" ]; then
        patchelfTargets+=("$libFile")
      fi
    done
    autoPatchelf -- "''${patchelfTargets[@]}"

    makeWrapper "$out/libexec/nexpath/NexPath" "$out/bin/nexpath" \
      "''${gappsWrapperArgs[@]}" \
      --prefix PATH : "${lib.makeBinPath [ glib.bin xdg-utils ]}"
  '';

  passthru.tests.nixos-tun-service = testers.runNixOSTest {
    name = "nexpath-nixos-tun-service";
    nodes.machine = {
      imports = [ ./module.nix ];
      programs.nexpath = {
        enable = true;
        package = finalAttrs.finalPackage;
        tunMode = true;
      };
    };
    testScript = ''
      machine.wait_for_unit("nexpathtunnel.service")
      machine.wait_for_open_port(18030)

      machine.succeed(
          "cmp -s /usr/local/lib/NexPathTunnel/NexPathTunnel ${finalAttrs.finalPackage}/libexec/nexpath/NexPathTunnel"
      )
      machine.succeed(
          "test \"$(tr -d '\\n' < /usr/local/lib/NexPathTunnel/helper.port)\" = '18030'"
      )
      machine.succeed(
          "test \"$(stat -c '%a' /usr/local/lib/NexPathTunnel/helper.port)\" = '644'"
      )
      machine.succeed(
          "grep -q 'Server listening on 127.0.0.1:18030' /usr/local/lib/NexPathTunnel/helper.log"
      )
      machine.succeed(
          "/usr/local/lib/NexPathTunnel/NexPathTunnel version | grep -Eq '^[0-9]+$'"
      )
      machine.succeed(
          "rp=$(sysctl -n net.ipv4.conf.all.rp_filter); test \"$rp\" = '0' -o \"$rp\" = '2'"
      )
      machine.succeed("iptables -S nixos-fw | grep -q -- '-i NexPathTunnel -j nixos-fw-accept'")
      machine.succeed("ip6tables -S nixos-fw | grep -q -- '-i NexPathTunnel -j nixos-fw-accept'")
      machine.succeed("command -v nexpath")
      machine.succeed("test -f /run/current-system/sw/share/applications/nexpath.desktop")

      machine.systemctl("stop nexpathtunnel.service")
      machine.succeed("test ! -e /usr/local/lib/NexPathTunnel/helper.port")
      machine.systemctl("start nexpathtunnel.service")
      machine.wait_for_open_port(18030)
    '';
  };

  meta = {
    description = "NexPath desktop proxy client";
    homepage = "https://nexpath.vip";
    license = lib.licenses.unfree;
    mainProgram = "nexpath";
    platforms = [ "x86_64-linux" ];
    sourceProvenance = with lib.sourceTypes; [ binaryNativeCode ];
  };
})
