{ lib, pkgs, ... }:

let
  xrdpXfceSession = pkgs.writeShellScript "xrdp-startxfce" ''
    export XDG_SESSION_TYPE=x11
    export SSH_AUTH_SOCK="$(${pkgs.gnupg}/bin/gpgconf --list-dirs agent-ssh-socket)"
    unset SSH_AGENT_PID

    exec ${pkgs.dbus}/bin/dbus-run-session ${pkgs.writeShellScript "xrdp-xfce-session" ''
      ${pkgs.dbus}/bin/dbus-update-activation-environment --systemd SSH_AUTH_SOCK
      # XFCE otherwise starts its own empty ssh-agent and replaces this socket.
      ${pkgs.xfconf}/bin/xfconf-query -c xfce4-session \
        -p /startup/ssh-agent/enabled --create -t bool -s false
      exec ${pkgs.xfce4-session}/bin/startxfce4
    ''}
  '';
in
{
  services.xserver.enable = true;
  services.displayManager.sddm.enable = true;
  services.desktopManager.plasma6.enable = true;
  services.xserver.desktopManager.xfce.enable = true;
  environment.systemPackages = [ pkgs.xfce4-whiskermenu-plugin ];
  # Both desktops select a pinentry; keep Plasma's graphical choice for both.
  programs.gnupg.agent.pinentryPackage = lib.mkForce pkgs.pinentry-qt;

  # GCR otherwise overwrites the systemd user environment's SSH_AUTH_SOCK.
  services.gnome.gcr-ssh-agent.enable = false;

  services.xrdp = {
    enable = true;
    openFirewall = true;
    defaultWindowManager = "${xrdpXfceSession}";
  };

  security.pam.services.kwallet = {
    name = "kwallet";
    enableKwallet = true;
  };

  programs.chromium.enablePlasmaBrowserIntegration = true;

  services.xserver.xkb = {
    layout = "gb";
    variant = "";
  };
}
