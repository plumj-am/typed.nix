# Standalone example: validate and generate a nix.conf file.
{ pkgs, nixConf }:
nixConf.buildConfig {
  inherit pkgs;
  verify = true;
  settings = {
    experimental-features = [
      "nix-command"
      "flakes"
    ];
    accept-flake-config = true;
    max-jobs = "auto";
    cores = 0;
    sandbox = true;
    min-free = "10G";
    max-free = "40G";
    substituters = [
      "https://cache.nixos.org"
      "https://nix-community.cachix.org"
    ];
    trusted-public-keys = [
      "cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY="
      "nix-community.cachix.org-1:mB9FSh9qf2dCimDSUo8Zy7bkq5CX+/rkCWyvRCYg3Fs="
    ];
    trusted-users = [
      "root"
      "@wheel"
    ];
  };
}
