{
  description = "typed-udev.nix: type-safe eval-time validation and generation of Linux udev rules";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

  outputs =
    inputs:
    let
      inherit (inputs.nixpkgs) lib;

      supportedSystems = [
        "x86_64-linux"
        "aarch64-linux"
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

      udevLib = import ./lib { inherit lib; };
    in
    {
      lib = udevLib;

      nixosModules.default = ./nixos/module.nix;

      checks = forEachSupportedSystem (
        { pkgs, ... }:
        let
          evalTests = import ./tests/eval.nix { inherit lib pkgs; };
          vialRules = udevLib.buildRules {
            inherit pkgs;
            rules = import ./examples/vial.nix;
            fileName = "99-vial.rules";
            name = "udev-rules-vial";
          };
          storageRules = udevLib.buildRules {
            inherit pkgs;
            rules = import ./examples/storage.nix;
            fileName = "99-storage.rules";
            name = "udev-rules-storage";
          };
        in
        {
          eval =
            if evalTests == [ ] then
              pkgs.runCommand "typed-udev-nix-eval-tests" { preferLocalBuild = true; } ''
                echo "All eval tests passed." > "$out"
              ''
            else
              throw "typed-udev.nix eval tests failed:\n${builtins.toJSON evalTests}";

          build-vial = vialRules;
          build-storage = storageRules;

          differential =
            let
              cases = import ./tests/differential-cases.nix { inherit lib; };
              casesJson = pkgs.writeText "differential-cases.json" (builtins.toJSON cases);
            in
            pkgs.runCommand "typed-udev-nix-differential"
              {
                preferLocalBuild = true;
                nativeBuildInputs = [
                  pkgs.nushell
                  pkgs.systemd
                ];
              }
              ''
                nu ${./tests/differential.nu} ${casesJson} "$out"
              '';
        }
      );
    };
}
