{
  pkgs ? import <nixpkgs> { },
}:
let
  inherit (pkgs) lib;
  variable = "SUI_MAINTENANCE_WITHDRAWALS_FILE";
  policy = builtins.toFile "sui-withdrawals-test.json" ''
    {"schemaVersion":1,"withdrawals":[]}
  '';
  eval =
    options:
    (import <nixpkgs/nixos/lib/eval-config.nix> {
      inherit (pkgs.stdenv.hostPlatform) system;
      modules = [
        ../files/etc/nixos/modules/sui-maintenance.nix
        ({ lib, ... }: { options.age.secrets = lib.mkOption { default = { }; }; })
        {
          system.stateVersion = "26.05";
          scetrov.services.sui-maintenance = {
            enable = true;
            revision = lib.concatStrings (lib.replicate 40 "1");
            hash = "sha256-AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=";
          }
          // options;
        }
      ];
    }).config.systemd.services.sui-maintenance;
  baseline = eval { };
  optedIn = eval { withdrawalPolicyFile = policy; };
  mutable = builtins.tryEval (
    (eval { withdrawalPolicyFile = "/var/lib/sui-maintenance/withdrawals.json"; })
    .environment.${variable}
  );
in
assert lib.assertMsg (!(baseline.environment ? ${variable})) "withdrawal policy must be opt-in";
assert lib.assertMsg (
  optedIn.environment == (baseline.environment // { ${variable} = policy; })
  && optedIn.script == baseline.script
  && !(optedIn.serviceConfig ? LoadCredential)
) "the policy must only add a store path, without changing discovery or loading credentials";
assert lib.assertMsg (!mutable.success) "withdrawal policy must not use a mutable path";
true
