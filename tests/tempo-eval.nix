{ }:
let
  cfg =
    (import <nixpkgs/nixos/lib/eval-config.nix> {
      system = "x86_64-linux";
      modules = [
        ../src/roles/nixos/files/etc/nixos/modules/tempo.nix
        ({ ... }: {
          boot.isContainer = true;
          system.stateVersion = "24.11";
        })
      ];
    }).config;
in
{
  inherit (cfg.services.tempo) settings;
  version = (import <nixpkgs> { }).tempo.version;
  package = (import <nixpkgs> { }).tempo.outPath;
}
