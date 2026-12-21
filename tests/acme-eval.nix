{ modulePath }:
let
  lib = (import <nixpkgs> { }).lib;
  cfg =
    (import <nixpkgs/nixos/lib/eval-config.nix> {
      system = "x86_64-linux";
      modules = [
        (builtins.toPath modulePath)
        ({ ... }: {
          options.age.secrets = lib.mkOption {
            type = lib.types.attrsOf (
              lib.types.submodule (
                { name, ... }: {
                  options.path = lib.mkOption {
                    type = lib.types.str;
                    default = "/run/agenix/${name}";
                  };
                  options.file = lib.mkOption { type = lib.types.path; };
                }
              )
            );
            default = { };
          };
          config = {
            boot.isContainer = true;
            system.stateVersion = "24.11";
          };
        })
      ];
    }).config;
  legacy = lib.versionOlder lib.version "26.11";
in
{
  inherit legacy;
  certs = builtins.mapAttrs (
    _: cert:
    {
      inherit (cert) keyType extraLegoFlags;
    }
    // (
      if legacy then
        {
          inherit (cert) dnsPropagationCheck;
        }
      else
        {
          inherit (cert) dnsAuthoritativePropagationCheck dnsRecursivePropagationCheck;
        }
    )
  ) cfg.security.acme.certs;
}
