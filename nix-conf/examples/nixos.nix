# NixOS module example:
#   imports = [ inputs.nix-conf-nix.nixosModules.default ];
#
# Automatically detects the Nix implementation (CppNix / Lix / Determinate Nix)
# and version from `config.nix.package`, validates `nix-conf.settings` at eval
# time, and forwards the validated settings to `nix.settings`.
{ pkgs, ... }:
{
  nix.package = pkgs.nix;

  nix-conf = {
    settings = {
      experimental-features = [
        "nix-command"
        "flakes"
      ];
      auto-optimise-store = true;
      max-jobs = "auto";
      cores = 0;
      sandbox = true;
      min-free = "20G";
      max-free = "50G";
      substituters = [ "https://cache.nixos.org" ];
      trusted-public-keys = [
        "cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY="
      ];
    };

    assertions = [
      {
        assertion = true;
        message = "Example assertion";
      }
    ];
  };
}
