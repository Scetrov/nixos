{
  config,
  lib,
  pkgs,
  ...
}:

let
  hostname = "headscale.net.scetrov.live";
  policyFile = "/etc/headscale/policy.hujson";
  headplaneKey = "/var/lib/headplane-credential/api-key";
  rotateHeadplaneKey = pkgs.writeShellScript "rotate-headplane-api-key" ''
    export HEADPLANE_KEY_PATH=${headplaneKey}
    export HEADSCALE_BIN=${lib.getExe config.services.headscale.package}
    export JQ_BIN=${lib.getExe pkgs.jq}
    export SYSTEMCTL_BIN=${pkgs.systemd}/bin/systemctl
    exec ${pkgs.bash}/bin/bash ${./headplane-key.sh}
  '';
in
{
  # Token scope: Zone / DNS / Edit for the scetrov.live zone only. The DDNS
  # client needs an environment file rather than a bare token file.
  age.secrets.cloudflare_headscale_ddns_api_token = {
    file = /root/secrets/cloudflare_headscale_ddns_api_token.age;
    owner = "cloudflare-ddns";
    group = "cloudflare-ddns";
    mode = "0400";
  };

  services.cloudflare-ddns = {
    enable = true;
    credentialsFile = config.age.secrets.cloudflare_headscale_ddns_api_token.path;
    ip4Domains = [ hostname ];
    provider.ipv6 = "none";
    updateCron = "@every 5m";
    ttl = 1;
    # Traffic must reach Habiki's router-forwarded TCP listener directly.
    proxied = "false";
    recordComment = "Managed by Habiki Headscale DDNS";
  };

  # Habiki joins its own tailnet so private services can bind to a stable
  # Headscale address. Its one-time enrolment is handled idempotently by the
  # NixOS deployment role after tailscaled is available.
  services.tailscale.enable = true;

  age.secrets.headscale_oidc_client_secret = {
    file = /root/secrets/headscale_oidc_client_secret.age;
    owner = "headscale";
    group = "headscale";
    mode = "0400";
  };

  services.headscale = {
    enable = true;
    address = "127.0.0.1";
    port = 8090;
    settings = {
      server_url = "https://${hostname}:8443";
      database = {
        type = "sqlite";
        sqlite = {
          path = "/var/lib/headscale/db.sqlite";
          write_ahead_log = true;
        };
      };
      dns = {
        magic_dns = true;
        base_domain = "tailnet.net.scetrov.live";
        override_local_dns = false;
        extra_records = [
          {
            name = "tailnet.net.scetrov.live";
            type = "A";
            value = "100.64.0.1";
          }
          {
            name = "s3.tailnet.net.scetrov.live";
            type = "A";
            value = "100.64.0.1";
          }
        ];
      };
      oidc = {
        issuer = "https://identity.net.scetrov.live/application/o/headscale/";
        client_id = "headscale";
        client_secret_path = config.age.secrets.headscale_oidc_client_secret.path;
        pkce.enabled = true;
        # Keep the controller available during an IdP outage; enrolment resumes
        # after the provider is reachable and Headscale is restarted.
        only_start_if_oidc_is_available = false;
      };
      # The debug and metrics listener must not be exposed through Caddy.
      metrics_listen_addr = "127.0.0.1:9091";
      policy = {
        mode = "file";
        path = policyFile;
      };
    };
  };

  age.secrets.headplane_oidc_client_secret = {
    file = /root/secrets/headplane_oidc_client_secret.age;
    owner = "headplane";
    group = "headplane";
    mode = "0400";
  };
  age.secrets.headplane_cookie_secret = {
    file = /root/secrets/headplane_cookie_secret.age;
    owner = "headplane";
    group = "headplane";
    mode = "0400";
  };

  users.groups.headplane = { };
  users.users.headplane = {
    isSystemUser = true;
    group = "headplane";
  };

  services.headplane = {
    enable = true;
    settings = {
      server = {
        host = "127.0.0.1";
        port = 7891;
        base_url = "https://tailnet.net.scetrov.live";
        cookie_secret_path = config.age.secrets.headplane_cookie_secret.path;
        cookie_max_age = 86400;
        cookie_secure = true;
      };
      headscale.api_key_path = "/run/credentials/headplane.service/headscale-api-key";
      oidc = {
        issuer = "https://identity.net.scetrov.live/application/o/headplane/";
        client_id = "headplane";
        client_secret_path = config.age.secrets.headplane_oidc_client_secret.path;
        disable_api_key_login = true;
        use_pkce = true;
      };
    };
  };

  systemd.services.headplane-key = {
    description = "Provision and rotate the Headplane Headscale API credential";
    after = [ "headscale.service" ];
    requires = [ "headscale.service" ];
    serviceConfig = {
      Type = "oneshot";
      ExecStart = rotateHeadplaneKey;
      UMask = "0077";
    };
  };
  systemd.timers.headplane-key = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnBootSec = "10min";
      OnUnitActiveSec = "1d";
      Persistent = true;
    };
  };
  systemd.services.headplane = {
    requires = [ "headplane-key.service" ];
    after = [ "headplane-key.service" ];
    serviceConfig = {
      User = lib.mkForce "headplane";
      Group = lib.mkForce "headplane";
      LoadCredential = [ "headscale-api-key:${headplaneKey}" ];
      NoNewPrivileges = true;
      PrivateTmp = true;
      ProtectHome = true;
      ProtectSystem = "strict";
    };
  };

  # Headscale's NixOS module creates /var/lib/headscale as a service-owned
  # StateDirectory with restrictive permissions. Keep the policy declarative
  # while preserving the database and controller keys across rebuilds.
  environment.etc."headscale/policy.hujson".text = ''
    {
      "groups": {
        "group:admins": [],
        "group:project": []
      },
      "tagOwners": {
        "tag:admin": ["group:admins"],
        "tag:project": ["group:project"]
      },
      "acls": [
        { "action": "accept", "src": ["*"], "dst": ["*:*"] }
      ]
    }
  '';

  environment.systemPackages = [
    (pkgs.writeShellScriptBin "headscale-enrolment" ''
      set -euo pipefail

      usage() {
        echo "usage: headscale-enrolment create-user <name> | create-key <numeric-user-id> [1h|24h|7d] | revoke <key-id>" >&2
        exit 64
      }

      [ "$#" -ge 1 ] || usage
      case "$1" in
        create-user)
          [ "$#" -eq 2 ] || usage
          exec ${lib.getExe config.services.headscale.package} users create "$2"
          ;;
        create-key)
          [ "$#" -eq 2 ] || [ "$#" -eq 3 ] || usage
          expiration="''${3:-24h}"
          case "$expiration" in 1h|24h|7d) ;; *) usage ;; esac
          exec ${lib.getExe config.services.headscale.package} preauthkeys create --user "$2" --reusable --expiration "$expiration"
          ;;
        revoke)
          [ "$#" -eq 2 ] || usage
          exec ${lib.getExe config.services.headscale.package} preauthkeys expire --id "$2"
          ;;
        *) usage ;;
      esac
    '')
  ];

  assertions = [
    {
      assertion = config.services.headscale.address == "127.0.0.1";
      message = "Headscale must remain bound to loopback; Caddy is its only public listener.";
    }
    {
      assertion = config.services.headscale.settings.server_url == "https://${hostname}:8443";
      message = "Headscale must advertise its dedicated HTTPS endpoint on TCP 8443.";
    }
  ];
}
