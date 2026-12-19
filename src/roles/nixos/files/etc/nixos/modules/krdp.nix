{
  config,
  pkgs,
  ...
}:
let
  knownHosts = pkgs.writeText "krdp-crl-known-hosts" ''
    10.229.10.2 ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIJ6Gw0SitGQ9Z2WcxD/KyS142YlBZYg6aFeYymRIdMFR
  '';
  prepare = pkgs.writeShellScript "krdp-tls-renew" ''
    set -euo pipefail
    ${pkgs.python3}/bin/python3 ${./xrdp-tls-renew.py} renew \
      --target /var/lib/krdp-tls --state /var/lib/xrdp-ca \
      --ca ${config.age.secrets.xrdp_ca_cert.path} --ca-key ${config.age.secrets.xrdp_ca_key.path} \
      --openssl ${pkgs.openssl}/bin/openssl --group krdp-tls \
      --sftp ${pkgs.openssh}/bin/sftp --identity "$CREDENTIALS_DIRECTORY/publisher-key" \
      --known-hosts ${knownHosts} --trust-bundle ${config.security.pki.caBundle}
  '';
in
{
  # Preserve the existing issuer and CRL identity for KRdp certificates.
  age.secrets.xrdp_ca_cert.file = /root/secrets/xrdp_ca_cert.age;
  age.secrets.xrdp_ca_key.file = /root/secrets/xrdp_ca_key.age;
  age.secrets.xrdp_crl_publisher_key.file = /root/secrets/xrdp_crl_publisher_key.age;
  systemd.tmpfiles.rules = [ "d /var/lib/xrdp-ca 0700 root root -" ];

  services.displayManager = {
    sddm.enable = true;
    defaultSession = "plasma";
    autoLogin = {
      enable = true;
      user = "scetrov";
    };
  };
  services.desktopManager.plasma6.enable = true;
  environment.systemPackages = [ pkgs.kdePackages.krdp ];
  networking.firewall.allowedTCPPorts = [ 3389 ];

  # Reserve the old key's GID until its on-disk state is retired securely.
  users.groups.xrdp.gid = 991;
  users.groups.krdp-tls = { };
  users.users.scetrov.extraGroups = [ "krdp-tls" ];

  # KConfig reads this as a system default; no credentials are stored here.
  environment.etc."xdg/krdpserverrc".text = ''
    [General]
    SystemUserEnabled=true
    ExclusiveMode=true
    AutogenerateCertificates=false
    Certificate=/var/lib/krdp-tls/current/cert.pem
    CertificateKey=/var/lib/krdp-tls/current/key.pem
  '';

  systemd.services.krdp-tls-renew = {
    description = "Issue and renew the separate Bullit KRdp TLS certificate";
    wantedBy = [ "multi-user.target" ];
    after = [
      "agenix-install-secrets.service"
      "agenix-chown.service"
      "network-online.target"
    ];
    wants = [ "network-online.target" ];
    before = [ "display-manager.service" ];
    serviceConfig = {
      Type = "oneshot";
      ExecStart = prepare;
      User = "root";
      Group = "krdp-tls";
      LoadCredential = [ "publisher-key:${config.age.secrets.xrdp_crl_publisher_key.path}" ];
      StateDirectory = "krdp-tls";
      StateDirectoryMode = "0750";
      ReadWritePaths = [ "/var/lib/xrdp-ca" ];
      TimeoutStartSec = "180s";
      UMask = "0077";
      ProtectSystem = "strict";
      ProtectHome = true;
      PrivateTmp = true;
      NoNewPrivileges = true;
    };
  };
  systemd.timers.krdp-tls-renew = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "daily";
      Persistent = true;
      RandomizedDelaySec = "1h";
    };
  };

  # Do not start the listener until the screen saver reports an active lock.
  systemd.user.services.krdp-test-lock = {
    description = "Lock the automatically logged in Plasma session";
    wantedBy = [ "plasma-workspace.target" ];
    after = [ "plasma-ksmserver.service" ];
    unitConfig.ConditionUser = "scetrov";
    serviceConfig = {
      Type = "oneshot";
      ExecStart = pkgs.writeShellScript "krdp-lock-session" ''
        set -eu
        for attempt in $(${pkgs.coreutils}/bin/seq 1 30); do
          ${pkgs.systemd}/bin/busctl --user call org.freedesktop.ScreenSaver /ScreenSaver org.freedesktop.ScreenSaver Lock 2>/dev/null || true
          if [ "$(${pkgs.systemd}/bin/busctl --user call org.freedesktop.ScreenSaver /ScreenSaver org.freedesktop.ScreenSaver GetActive 2>/dev/null || true)" = "b true" ]; then
            exit 0
          fi
          ${pkgs.coreutils}/bin/sleep 1
        done
        echo "Plasma screen lock did not become active" >&2
        exit 1
      '';
      RemainAfterExit = true;
    };
  };
  systemd.user.services.krdp-test-server = {
    description = "KRdp exclusive remote desktop";
    # Use Progressive graphics: MSTSC disconnects on 5120-wide AVC420 streams.
    environment.KRDP_DISABLE_H264 = "1";
    wantedBy = [ "plasma-workspace.target" ];
    requires = [ "krdp-test-lock.service" ];
    after = [
      "krdp-test-lock.service"
      "plasma-xdg-desktop-portal-kde.service"
    ];
    unitConfig.ConditionUser = "scetrov";
    serviceConfig = {
      ExecStart = "${pkgs.kdePackages.krdp}/bin/krdpserver --mode RemoteAccess --certificate /var/lib/krdp-tls/current/cert.pem --certificate-key /var/lib/krdp-tls/current/key.pem";
      Restart = "on-abnormal";
    };
  };
}
