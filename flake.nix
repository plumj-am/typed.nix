{
  description = "typed.nix: eval-time validators and generators for OpenSSH, nix.conf, PostgreSQL, udev, sysctl, and WireGuard";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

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
      linuxSystems = [
        "x86_64-linux"
        "aarch64-linux"
      ];

      forEachSystem =
        systems: f:
        lib.genAttrs systems (
          system:
          f {
            inherit system;
            pkgs = import inputs.nixpkgs { inherit system; };
          }
        );

      opensshLib = import ./openssh/lib { inherit lib; };
      nixConfLib = import ./nix-conf/lib { inherit lib; };
      postgresLib = import ./postgres/lib { inherit lib; };
      udevLib = import ./udev/lib { inherit lib; };
      sysctlLib = import ./sysctl/lib { inherit lib; };
      wireguardLib = import ./wireguard/lib { inherit lib; };
    in
    {
      lib = {
        openssh = opensshLib;
        nix-conf = nixConfLib;
        postgres = postgresLib;
        udev = udevLib;
        sysctl = sysctlLib;
        wireguard = wireguardLib;
      };

      nixosModules = {
        openssh = ./openssh/nixos/module.nix;
        nix-conf = ./nix-conf/nixos/module.nix;
        postgres = ./postgres/nixos/module.nix;
        udev = ./udev/nixos/module.nix;
        sysctl = ./sysctl/nixos/module.nix;
        wireguard = ./wireguard/nixos/module.nix;
        default = {
          imports = [
            ./openssh/nixos/module.nix
            ./nix-conf/nixos/module.nix
            ./postgres/nixos/module.nix
            ./udev/nixos/module.nix
            ./sysctl/nixos/module.nix
            ./wireguard/nixos/module.nix
          ];
        };
      };

      darwinModules = {
        nix-conf = ./nix-conf/darwin/module.nix;
        default = ./nix-conf/darwin/module.nix;
      };

      checks = forEachSystem supportedSystems (
        { pkgs, system }:
        let
          isLinux = lib.elem system linuxSystems;

          # --- eval test suites (pure Nix, run on all platforms) ---
          opensshEval = import ./openssh/tests/eval.nix { inherit lib pkgs; };
          nixConfEval = import ./nix-conf/tests/eval.nix { inherit lib; };
          postgresEval = import ./postgres/tests/eval.nix { inherit lib pkgs; };
          udevEval = import ./udev/tests/eval.nix { inherit lib pkgs; };
          sysctlEval = import ./sysctl/tests/eval.nix { inherit lib pkgs; };
          wireguardEval = import ./wireguard/tests/eval.nix { inherit lib pkgs; };

          mkEvalCheck =
            name: results:
            if results == [ ] then
              pkgs.runCommand name { preferLocalBuild = true; } ''
                echo "All eval tests passed." > "$out"
              ''
            else
              throw "${name} failed:\n${builtins.toJSON results}";

          commonChecks = {
            openssh-eval = mkEvalCheck "typed-openssh-eval" opensshEval;

            nix-conf-eval = pkgs.runCommand "typed-nix-conf-eval" { preferLocalBuild = true; } ''
              echo "Passed ${toString nixConfEval.count} eval tests" > "$out"
            '';

            nix-conf-build = nixConfLib.buildConfig {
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

            postgres-eval = mkEvalCheck "typed-postgres-eval" postgresEval;
            udev-eval = mkEvalCheck "typed-udev-eval" udevEval;
            sysctl-eval = mkEvalCheck "typed-sysctl-eval" sysctlEval;
            wireguard-eval = mkEvalCheck "typed-wireguard-eval" wireguardEval;
          };

          linuxChecks = lib.optionalAttrs isLinux {
            openssh-build-hardened = opensshLib.buildConfig {
              inherit pkgs;
              config = import ./openssh/examples/hardened.nix;
            };
            openssh-build-jumphost = opensshLib.buildConfig {
              inherit pkgs;
              config = import ./openssh/examples/jumphost.nix;
            };
            openssh-differential =
              let
                cases = import ./openssh/tests/differential-cases.nix { inherit lib; };
                casesJson = pkgs.writeText "openssh-differential-cases.json" (builtins.toJSON cases);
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
                  nu ${./openssh/tests/differential.nu} ${casesJson} "$out"
                '';

            postgres-build = postgresLib.buildConfig {
              inherit pkgs;
              postgresql = pkgs.postgresql_17;
              config = import ./postgres/examples/production.nix;
            };
            postgres-differential =
              let
                cases = import ./postgres/tests/differential-cases.nix { inherit lib; };
                casesJson = pkgs.writeText "postgres-differential-cases.json" (builtins.toJSON cases);
              in
              pkgs.runCommand "typed-postgres-differential"
                {
                  preferLocalBuild = true;
                  nativeBuildInputs = [
                    pkgs.nushell
                    pkgs.postgresql_17
                  ];
                }
                ''
                  nu ${./postgres/tests/differential.nu} ${casesJson} "$out"
                '';

            udev-build-vial = udevLib.buildRules {
              inherit pkgs;
              rules = import ./udev/examples/vial.nix;
              name = "typed-udev-vial";
            };
            udev-build-storage = udevLib.buildRules {
              inherit pkgs;
              rules = import ./udev/examples/storage.nix;
              name = "typed-udev-storage";
            };
            udev-differential =
              let
                cases = import ./udev/tests/differential-cases.nix { inherit lib; };
                casesJson = pkgs.writeText "udev-differential-cases.json" (builtins.toJSON cases);
              in
              pkgs.runCommand "typed-udev-differential"
                {
                  preferLocalBuild = true;
                  nativeBuildInputs = [
                    pkgs.nushell
                    pkgs.systemd
                  ];
                }
                ''
                  nu ${./udev/tests/differential.nu} ${casesJson} "$out"
                '';

            sysctl-build-hardened = sysctlLib.buildConfig {
              inherit pkgs;
              config = import ./sysctl/examples/hardened.nix;
            };
            sysctl-build-desktop = sysctlLib.buildConfig {
              inherit pkgs;
              config = import ./sysctl/examples/desktop.nix;
            };
            sysctl-build-router = sysctlLib.buildConfig {
              inherit pkgs;
              config = import ./sysctl/examples/router.nix;
            };
            sysctl-differential =
              let
                hardened = sysctlLib.buildConfig {
                  inherit pkgs;
                  config = import ./sysctl/examples/hardened.nix;
                };
                desktop = sysctlLib.buildConfig {
                  inherit pkgs;
                  config = import ./sysctl/examples/desktop.nix;
                };
                router = sysctlLib.buildConfig {
                  inherit pkgs;
                  config = import ./sysctl/examples/router.nix;
                };
              in
              pkgs.runCommand "typed-sysctl-differential"
                {
                  preferLocalBuild = true;
                  nativeBuildInputs = [ pkgs.nushell ];
                }
                ''
                  nu ${./sysctl/tests/differential.nu} \
                    --report "$out" \
                    --schema ${./sysctl/schema/linux-7.3.json} \
                    ${hardened}/etc/sysctl.d/99-typed-sysctl.conf \
                    ${desktop}/etc/sysctl.d/99-typed-sysctl.conf \
                    ${router}/etc/sysctl.d/99-typed-sysctl.conf
                '';

            wireguard-build = wireguardLib.buildConfig {
              inherit pkgs;
              config = import ./wireguard/examples/server.nix;
            };
            wireguard-build-client = wireguardLib.buildConfig {
              inherit pkgs;
              config = import ./wireguard/examples/client.nix;
            };
            wireguard-differential =
              let
                cases = import ./wireguard/tests/differential-cases.nix { inherit lib; };
                casesJson = pkgs.writeText "wireguard-differential-cases.json" (builtins.toJSON cases);
              in
              pkgs.runCommand "typed-wireguard-differential"
                {
                  preferLocalBuild = true;
                  nativeBuildInputs = [
                    pkgs.nushell
                    pkgs.wireguard-tools
                  ];
                }
                ''
                  nu ${./wireguard/tests/differential.nu} ${casesJson} "$out"
                '';
          };
        in
        commonChecks // linuxChecks
      );
    };
}
