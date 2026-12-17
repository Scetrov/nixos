# nix-instantiate --eval --strict tests/xrdp-session-eval.nix
let
  cfg =
    (import <nixpkgs/nixos/lib/eval-config.nix> {
      system = "x86_64-linux";
      modules = [
        ../src/roles/nixos/files/etc/nixos/modules/xrdp.nix
        ../src/roles/nixos/files/etc/nixos/modules/programs.nix
        {
          boot.isContainer = true;
          system.stateVersion = "26.05";
        }
      ];
    }).config;
in
assert cfg.services.xserver.desktopManager.xfce.enable;
assert cfg.services.desktopManager.plasma6.enable;
assert cfg.programs.gnupg.agent.enableSSHSupport;
assert !cfg.services.gnome.gcr-ssh-agent.enable;
assert builtins.match ".*xrdp-startxfce" cfg.services.xrdp.defaultWindowManager != null;
true
