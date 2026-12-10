{ config, ... }:

{
  networking = {
    nameservers = [
      "10.229.53.1" # Fyne
      "10.229.53.2" # Habiki
      "1.1.1.1" # Cloudflare
      "8.8.8.8" # Google
    ];
    networkmanager.dns = "none";
  };

  networking = {
    firewall.enable = true;

    hosts = {
      "127.0.0.1" = [
        "localhost"
        "syncthing.scetrov.local"
      ];
      "10.229.10.1" = [
        "fyne"
        "fyne.net.scetrov.live"
      ];
      "10.229.10.2" = [
        "habiki"
        "habiki.net.scetrov.live"
        "s3.net.scetrov.live"
        "garage-admin.net.scetrov.live"
        "crl.net.scetrov.live"
        "source.net.scetrov.live"
        "feed.net.scetrov.live"
        "files.net.scetrov.live"
        "zomboid.net.scetrov.live"
        "metrics.net.scetrov.live"
        "identity.net.scetrov.live"
        "tailnet.net.scetrov.live"
        "immich.net.scetrov.live"
        "hermes.net.scetrov.live"
        "artcraft.net.scetrov.live"
        "dtrack.net.scetrov.live"
        "penpot.net.scetrov.live"
        "dtrack-api.net.scetrov.live"
        "homeassistant.net.scetrov.live"
      ];
      "10.229.10.10" = [
        "bullit"
        "bullit.net.scetrov.live"
      ];
      "10.229.10.11" = [
        "woodford"
        "woodford.net.scetrov.live"
      ];
      "10.229.10.15" = [
        "test-878ad223"
        "test-878ad223.net.scetrov.live"
        "id.reapers.scetrov.live"
        "argo.reapers.scetrov.live"
        "grafana.reapers.scetrov.live"
      ];
      "10.229.5.18" = [
        "www.reapers.scetrov.live"
      ];
    };
  };
}
