# nix-instantiate --eval --strict --expr 'import ./tests/krdp-eval.nix {}'
{ }:
let
  lib = (import <nixpkgs> { }).lib;
  cfg =
    (import <nixpkgs/nixos/lib/eval-config.nix> {
      system = "x86_64-linux";
      modules = [
        ../src/roles/nixos/files/etc/nixos/modules/krdp.nix
        ../src/roles/nixos/files/etc/nixos/modules/plasma6.nix
        ({ ... }: {
          options.age.secrets = lib.mkOption {
            type = lib.types.attrsOf (
              lib.types.submodule (
                { name, ... }: {
                  options.path = lib.mkOption {
                    type = lib.types.str;
                    default = "/run/agenix/${name}";
                  };
                  options.file = lib.mkOption {
                    type = lib.types.path;
                  };
                }
              )
            );
            default = { };
          };
          config = {
            boot.isContainer = true;
            system.stateVersion = "26.05";
            users.users.scetrov.isNormalUser = true;
          };
        })
      ];
    }).config;
  server = cfg.systemd.user.services.krdp-test-server;
  issuer = cfg.systemd.services.krdp-tls-renew;
  ghostty = cfg.systemd.user.services."app-com.mitchellh.ghostty";
  systemPackageNames = map lib.getName cfg.environment.systemPackages;
in
assert cfg.services.displayManager.autoLogin.user == "scetrov";
assert cfg.services.displayManager.autoLogin.enable;
assert cfg.services.displayManager.defaultSession == "plasma";
assert !cfg.services.xrdp.enable;
assert !cfg.services.xserver.desktopManager.xfce.enable;
assert !cfg.programs.kde-pim.enable;
assert ghostty.overrideStrategy == "asDropin";
# Inherit the user manager's login PATH rather than replacing it with Nix store tools.
assert ghostty.path == [ ];
assert !(ghostty.environment ? PATH);
assert ghostty.serviceConfig.EnvironmentFile == "-%t/ghostty-plasma.env";
assert ghostty.serviceConfig ? ExecStartPre;
assert !(ghostty.serviceConfig ? ExecStart);
assert builtins.elem "discover" (map lib.getName cfg.environment.plasma6.excludePackages);
assert builtins.all (name: !(builtins.elem name systemPackageNames)) [
  "parole"
  "mousepad"
  "ristretto"
  "kmail"
  "kontact"
  "merkuro"
  "discover"
];
assert builtins.elem "krdp" systemPackageNames;
assert !(builtins.hasAttr "xrdp-tls-renew" cfg.systemd.services);
assert cfg.age.secrets.xrdp_ca_cert.file == /root/secrets/xrdp_ca_cert.age;
assert builtins.elem "krdp-tls" cfg.users.users.scetrov.extraGroups;
assert issuer.serviceConfig.User == "root";
assert issuer.serviceConfig.Group == "krdp-tls";
assert issuer.serviceConfig.StateDirectoryMode == "0750";
assert issuer.serviceConfig.ReadWritePaths == [ "/var/lib/xrdp-ca" ];
assert builtins.elem "krdp-test-lock.service" server.requires;
assert server.environment.KRDP_DISABLE_H264 == "1";
assert lib.hasInfix "--mode RemoteAccess" server.serviceConfig.ExecStart;
assert !(lib.hasInfix "--plasma" server.serviceConfig.ExecStart);
assert lib.hasInfix "/var/lib/krdp-tls/current/key.pem" server.serviceConfig.ExecStart;
assert lib.hasInfix "SystemUserEnabled=true" cfg.environment.etc."xdg/krdpserverrc".text;
assert cfg.systemd.timers.krdp-tls-renew.timerConfig.Persistent;
{
  passed = true;
}
