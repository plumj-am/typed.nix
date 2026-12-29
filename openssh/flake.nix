{
  description = "typed-openssh.nix: type-safe, version-aware eval-time validation and generation of OpenSSH sshd_config";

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

      opensshLib = import ./lib { inherit lib; };
    in
    {
      lib = opensshLib;

      nixosModules.default = ./nixos/module.nix;

      checks = forEachSupportedSystem (
        { pkgs, ... }:
        let
          evalTests = import ./tests/eval.nix { inherit lib pkgs; };
          hardenedConfig = opensshLib.buildConfig {
            inherit pkgs;
            config = import ./examples/hardened.nix;
          };
          jumphostConfig = opensshLib.buildConfig {
            inherit pkgs;
            config = import ./examples/jumphost.nix;
          };
        in
        {
          eval =
            if evalTests == [ ] then
              pkgs.runCommand "typed-openssh-eval-tests" { preferLocalBuild = true; } ''
                echo "All eval tests passed." > "$out"
              ''
            else
              throw "typed-openssh.nix eval tests failed:\n${builtins.toJSON evalTests}";

          build-hardened = hardenedConfig;
          build-jumphost = jumphostConfig;

          differential =
            let
              cases = import ./tests/differential-cases.nix { inherit lib; };
              casesJson = pkgs.writeText "differential-cases.json" (builtins.toJSON cases);
            in
            pkgs.runCommand "typed-openssh-differential"
              {
                preferLocalBuild = true;
                nativeBuildInputs = [
                  pkgs.nushell
                  pkgs.openssh
                ];
              }
              ''
                nu ${./tests/differential.nu} ${casesJson} "$out"
              '';
        }
      );
    };
}
