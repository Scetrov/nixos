{ config, pkgs, ... }:
let
  baseconfig = {
    allowUnfree = true;
  };
  unstable = import <nixos-unstable> { config = baseconfig; };
in
{
  nixpkgs.config.allowUnfree = true;

  environment.systemPackages =
    with pkgs;
    [
      age
      ansible
      bat
      dig
      gcc
      go_1_27
      niv
      nixos-generators
      nodejs_26
      osv-scanner
      pnpm
      postgresql_17
      networkmanager-openvpn
      opentofu
      openvpn
      pass
      (python3.withPackages (ps: with ps; [ cryptography ]))
      semgrep
      wget
      xclip
      (pkgs.callPackage <agenix/pkgs/agenix.nix> { })
    ]
    ++ pkgs.lib.optionals (pkgs.stdenv.hostPlatform.system == "x86_64-linux") [
      # SteamCMD ships only for x86_64; evaluating it on Fyne (aarch64) fails.
      steamcmd
    ];
}
