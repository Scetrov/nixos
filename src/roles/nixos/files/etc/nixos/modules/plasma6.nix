{ lib, pkgs, ... }:
{
  environment.plasma6.excludePackages = with pkgs.kdePackages; [
    konsole
    kate
    elisa
    discover
  ];

  programs.kde-pim.enable = false;

  # Retain desktop and SSH-agent settings previously shared with XRDP.
  services.xserver.enable = true;
  programs.gnupg.agent.pinentryPackage = lib.mkForce pkgs.pinentry-qt;
  # Pinentry disables Secret Service passphrase caching in KDE unless explicitly opted in.
  systemd.user.services.gpg-agent.environment.PINENTRY_KDE_USE_WALLET = "1";
  services.gnome.gcr-ssh-agent.enable = false;
  security.pam.services.kwallet = {
    name = "kwallet";
    enableKwallet = true;
  };
  programs.chromium.enablePlasmaBrowserIntegration = true;
  services.xserver.xkb = {
    layout = "gb";
    variant = "";
  };

  # The user manager can lose WAYLAND_DISPLAY while Plasma is still running.
  # systemd rereads EnvironmentFile after ExecStartPre, before Ghostty starts.
  systemd.user.services."app-com.mitchellh.ghostty" = {
    overrideStrategy = "asDropin";
    # Do not replace the user manager's login PATH with systemd's default tool set.
    path = lib.mkForce [ ];
    serviceConfig = {
      EnvironmentFile = "-%t/ghostty-plasma.env";
      ExecStartPre = pkgs.writeShellScript "ghostty-plasma-display" ''
        set -eu
        umask 077
        file="$XDG_RUNTIME_DIR/ghostty-plasma.env"
        : > "$file"
        pid=$(${pkgs.systemd}/bin/systemctl --user show plasma-plasmashell.service -p MainPID --value) || exit 0
        [ -r "/proc/$pid/environ" ] || exit 0
        while IFS= read -r -d "" entry; do
          if [[ $entry =~ ^WAYLAND_DISPLAY=(wayland-[0-9]+)$ ]]; then
            socket="$XDG_RUNTIME_DIR/''${BASH_REMATCH[1]}"
            if [[ -S $socket && -O $socket ]]; then
              printf '%s\n' "$entry" > "$file"
            fi
            break
          fi
        done < "/proc/$pid/environ"
      '';
    };
  };

  # Remove xterm from the X11 server default packages
  services.xserver.excludePackages = [ pkgs.xterm ];
}
