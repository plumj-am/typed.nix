{
  description = "typed-nix-conf.nix: type-safe, version and implementation-aware eval-time validation and generation of nix.conf";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";

  outputs =
    inputs:
    let
      inherit (inputs.nixpkgs) lib;

      supportedSystems = [
        "x86_64-linux"
        "aarch64-linux"
        "x86_64-darwin"
        "aarch64-darwin"
      ];

      forEachSupportedSystem =
        f:
        lib.genAttrs supportedSystems (
          system:
          f {
            inherit system;
            pkgs = import inputs.nixpkgs { inherit system; };
          }
        );

      nixConfLib = import ./lib { inherit lib; };
    in
    {
      lib = nixConfLib;

      nixosModules.default = ./nixos/module.nix;
      darwinModules.default = ./darwin/module.nix;

      checks = forEachSupportedSystem (
        { pkgs, ... }:
        let
          evalResult = import ./tests/eval.nix { inherit lib; };
        in
        {
          eval-tests = pkgs.runCommand "typed-nix-conf-eval-tests" { } ''
            echo "Passed ${toString evalResult.count} eval tests"
            echo "${toString evalResult.count}" > "$out"
          '';

          build-config = nixConfLib.buildConfig {
            inherit pkgs;
            verify = true;
            settings = {
              experimental-features = [
                "nix-command"
                "flakes"
              ];
              max-jobs = "auto";
              cores = 0;
              sandbox = true;
              accept-flake-config = true;
              substituters = [ "https://cache.nixos.org" ];
              trusted-public-keys = [
                "cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY="
              ];
            };
          };
        }
      );
    };
}
