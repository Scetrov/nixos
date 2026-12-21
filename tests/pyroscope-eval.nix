{ }:
let
  pkgs = import <nixpkgs> { };
  lib = pkgs.lib;
  # Capture the exact Nix settings passed to the YAML generator without building
  # a Grafana Pyroscope package or importing a parser dependency.
  testPkgs = pkgs // {
    formats = pkgs.formats // {
      yaml = _: { generate = _: settings: builtins.toJSON settings; };
    };
  };
  module = import ../src/roles/nixos/files/etc/nixos/modules/pyroscope.nix {
    inherit lib;
    pkgs = testPkgs;
  };
  args = lib.splitString " -config.file=" module.systemd.services.pyroscope.serviceConfig.ExecStart;
in
{
  version = pkgs.pyroscope.version;
  settings = builtins.fromJSON (builtins.unsafeDiscardStringContext (builtins.elemAt args 1));
}
