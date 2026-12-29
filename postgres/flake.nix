{
  description = "typed-postgres.nix: type-safe, version-aware eval-time validation and generation of PostgreSQL postgresql.conf and pg_hba.conf";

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

      postgresLib = import ./lib { inherit lib; };
    in
    {
      lib = postgresLib;

      nixosModules.default = ./nixos/module.nix;

      checks = forEachSupportedSystem (
        { pkgs, ... }:
        let
          evalTests = import ./tests/eval.nix { inherit lib pkgs; };
          productionConfig = postgresLib.buildConfig {
            inherit pkgs;
            postgresql = pkgs.postgresql_17;
            config = import ./examples/production.nix;
          };
        in
        {
          eval =
            if evalTests == [ ] then
              pkgs.runCommand "typed-postgres-nix-eval-tests" { preferLocalBuild = true; } ''
                echo "All eval tests passed." > "$out"
              ''
            else
              throw "typed-postgres.nix eval tests failed:\n${builtins.toJSON evalTests}";

          build-production = productionConfig;

          differential =
            let
              cases = import ./tests/differential-cases.nix { inherit lib; };
              casesJson = pkgs.writeText "differential-cases.json" (builtins.toJSON cases);
            in
            pkgs.runCommand "typed-postgres-nix-differential"
              {
                preferLocalBuild = true;
                nativeBuildInputs = [
                  pkgs.nushell
                  pkgs.postgresql_17
                ];
              }
              ''
                nu ${./tests/differential.nu} ${casesJson} "$out"
              '';
        }
      );
    };
}
