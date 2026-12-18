# nix-instantiate --eval --strict --expr 'import ./tests/xrdp-tls-eval.nix {}'
{ }:
let
  evaluate =
    enabled:
    (import <nixpkgs/nixos/lib/eval-config.nix> {
      system = "x86_64-linux";
      modules = [
        ../src/roles/nixos/files/etc/nixos/modules/xrdp-tls.nix
        ({ lib, ... }: {
          options.age.secrets = lib.mkOption {
            type = lib.types.attrsOf (
              lib.types.submodule (
                { name, ... }: {
                  options.file = lib.mkOption { type = lib.types.path; };
                  options.path = lib.mkOption {
                    type = lib.types.str;
                    default = "/run/agenix/${name}";
                  };
                }
              )
            );
            default = { };
          };
          config = {
            boot.isContainer = true;
            system.stateVersion = "26.05";
            services.xrdp.enable = enabled;
            age.secrets = {
              xrdp_ca_cert.path = "/run/agenix/xrdp_ca_cert";
              xrdp_ca_key.path = "/run/agenix/xrdp_ca_key";
              xrdp_crl_publisher_key.path = "/run/agenix/xrdp_crl_publisher_key";
            };
          };
        })
      ];
    }).config;
  cfg = evaluate true;
  disabled = evaluate false;
  libHas = (import <nixpkgs> { }).lib.hasInfix;
  service = cfg.systemd.services.xrdp;
  renew = cfg.systemd.services.xrdp-tls-renew;
in
assert !(builtins.hasAttr "xrdp" disabled.systemd.services);
assert cfg.services.xrdp.sslCert == "/var/lib/xrdp-tls/current/cert.pem";
assert cfg.services.xrdp.sslKey == "/var/lib/xrdp-tls/current/key.pem";
assert builtins.elem "xrdp-tls-renew.service" service.requires;
assert builtins.elem "xrdp-tls-renew.service" service.after;
assert builtins.all (
  unit: builtins.hasAttr (builtins.replaceStrings [ ".service" ] [ "" ] unit) cfg.systemd.services
) renew.requires;
assert builtins.elem "xrdp.service" renew.before;
assert !(libHas "req -x509" service.preStart);
assert libHas "test -s /var/lib/xrdp-tls/current/key.pem" service.preStart;
assert libHas "security_layer=tls" cfg.services.xrdp.extraConfDirCommands;
assert renew.serviceConfig.ProtectSystem == "strict";
assert renew.serviceConfig.Group == "xrdp";
assert renew.serviceConfig.User == "root";
assert renew.serviceConfig.ReadWritePaths == [ "/var/lib/xrdp-ca" ];
assert builtins.elem "publisher-key:/run/agenix/xrdp_crl_publisher_key"
  renew.serviceConfig.LoadCredential;
assert cfg.systemd.timers.xrdp-tls-renew.timerConfig.Persistent;
assert cfg.systemd.timers.xrdp-tls-renew.timerConfig.OnCalendar == "daily";
{
  passed = true;
}
