{ }:
let
  lib = (import <nixpkgs> { }).lib;
  cfg =
    (import <nixpkgs/nixos/lib/eval-config.nix> {
      system = "x86_64-linux";
      modules = [
        ../src/roles/nixos/files/etc/nixos/modules/grafana.nix
        ({ ... }: {
          options.age.secrets = lib.mkOption {
            type = lib.types.attrsOf (
              lib.types.submodule (
                { name, ... }: {
                  options = {
                    path = lib.mkOption {
                      type = lib.types.str;
                      default = "/run/agenix/${name}";
                    };
                    file = lib.mkOption { type = lib.types.path; };
                    mode = lib.mkOption {
                      type = lib.types.str;
                      default = "0400";
                    };
                    owner = lib.mkOption {
                      type = lib.types.str;
                      default = "root";
                    };
                    group = lib.mkOption {
                      type = lib.types.str;
                      default = "root";
                    };
                  };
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
in
{
  version = cfg.services.grafana.package.version;
  plugins = map (p: p.pname or (lib.getName p)) cfg.services.grafana.declarativePlugins;
  datasourceTypes = map (d: d.type) cfg.services.grafana.provision.datasources.settings.datasources;
}
