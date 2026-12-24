{
  pkgs ? import <nixpkgs> { },
}:
let
  inherit (pkgs) lib;
  evaluate =
    host: enable: destinationId: sourceAppId: destinationAppId:
    (import <nixpkgs/nixos/lib/eval-config.nix> {
      system = "x86_64-linux";
      modules = [
        ../files/etc/nixos/modules/reapers-arsenal-sync.nix
        {
          options.age.secrets = lib.mkOption {
            type = lib.types.attrsOf (
              lib.types.submodule (
                { name, ... }: {
                  options = {
                    file = lib.mkOption { type = lib.types.path; };
                    path = lib.mkOption { default = "/run/agenix/${name}"; };
                  };
                }
              )
            );
            default = { };
          };
          config = {
            system.stateVersion = "26.05";
            networking.hostName = host;
            scetrov.services.reapers-arsenal-sync = {
              inherit
                enable
                destinationId
                sourceAppId
                destinationAppId
                ;
            };
          };
        }
      ];
    }).config;
  disabled = evaluate "habiki" false 0 0 0;
  enabled = evaluate "habiki" true 123 111 222;
  service = enabled.systemd.services.reapers-arsenal-sync.serviceConfig;
  rules = import ../../secrets/files/secrets/secrets.nix;
  habikiRecipients = rules."github_sbom_collector_private_key.age".publicKeys;
  gate =
    config:
    (lib.findFirst (a: lib.hasPrefix "Reapers Arsenal sync requires" a.message) null config.assertions)
    .assertion;
in
assert !(disabled.systemd.services ? reapers-arsenal-sync);
assert !(disabled.systemd.timers ? reapers-arsenal-sync);
assert disabled.age.secrets == { };
assert !(gate (evaluate "fyne" true 123 111 222));
assert !(gate (evaluate "habiki" true 0 111 222));
assert !(gate (evaluate "habiki" true 123 0 222));
assert !(gate (evaluate "habiki" true 123 111 111));
assert gate enabled;
assert service.DynamicUser && service.StateDirectoryMode == "0700";
assert
  service.LoadCredential == [
    "source.pem:/run/agenix/reapers_arsenal_sync_source_app_key"
    "destination.pem:/run/agenix/reapers_arsenal_sync_destination_app_key"
  ];
assert rules."reapers_arsenal_sync_source_app_key.age".publicKeys == habikiRecipients;
assert rules."reapers_arsenal_sync_destination_app_key.age".publicKeys == habikiRecipients;
assert enabled.systemd.timers.reapers-arsenal-sync.timerConfig.Persistent;
assert enabled.networking.firewall.allowedTCPPorts == disabled.networking.firewall.allowedTCPPorts;
{
  passed = true;
}
