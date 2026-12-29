{
  description = "typed-sysctl.nix: type-safe, kernel-version-aware eval-time validation and generation of Linux sysctl and kernelParams";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

  outputs =
    inputs:
    let
      inherit (inputs.nixpkgs) lib;

      supportedSystems = [
        "x86_64-linux"
        "aarch64-linux"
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

      sysctlLib = import ./lib { inherit lib; };
    in
    {
      lib = sysctlLib;

      nixosModules.default = ./nixos/module.nix;

      checks = forEachSupportedSystem (
        { pkgs, ... }:
        let
          evalTests = import ./tests/eval.nix { inherit lib pkgs; };
          hardenedConfig = sysctlLib.buildConfig {
            inherit pkgs;
            config = import ./examples/hardened.nix;
          };
          desktopConfig = sysctlLib.buildConfig {
            inherit pkgs;
            config = import ./examples/desktop.nix;
          };
          routerConfig = sysctlLib.buildConfig {
            inherit pkgs;
            config = import ./examples/router.nix;
          };
        in
        {
          eval =
            if evalTests == [ ] then
              pkgs.runCommand "typed-sysctl-eval-tests" { preferLocalBuild = true; } ''
                echo "All eval tests passed." > "$out"
              ''
            else
              throw "typed-sysctl.nix eval tests failed:\n${builtins.toJSON evalTests}";

          build-hardened = hardenedConfig;
          build-desktop = desktopConfig;
          build-router = routerConfig;

          differential =
            pkgs.runCommand "typed-sysctl-differential"
              {
                preferLocalBuild = true;
                nativeBuildInputs = [ pkgs.nushell ];
              }
              ''
                nu ${./tests/differential.nu} \
                  --schema ${./schema/linux-7.3.json} \
                  --report "$out" \
                  ${hardenedConfig}/etc/sysctl.d/99-typed-sysctl.conf \
                  ${desktopConfig}/etc/sysctl.d/99-typed-sysctl.conf \
                  ${routerConfig}/etc/sysctl.d/99-typed-sysctl.conf
              '';
        }
      );
    };
}
