{
  description = "typed.nix: eval-time validators and config generators for NixOS and nix-darwin";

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
      sudoersLib = import ./sudoers/lib { inherit lib; };
      gitconfigLib = import ./gitconfig/lib { inherit lib; };
      dockerLib = import ./docker/lib { inherit lib; };
      forgejoLib = import ./forgejo/lib { inherit lib; };
      limitsLib = import ./limits/lib { inherit lib; };
      fstabLib = import ./fstab/lib { inherit lib; };
      nginxLib = import ./nginx/lib { inherit lib; };
      nftablesLib = import ./nftables/lib { inherit lib; };
      valkeyLib = import ./valkey/lib { inherit lib; };
      tmuxLib = import ./tmux/lib { inherit lib; };
      podmanLib = import ./podman/lib { inherit lib; };
      wireguardLib = import ./wireguard/lib { inherit lib; };
      tmpfilesLib = import ./tmpfiles/lib { inherit lib; };
    in
    {
      lib = {
        openssh = opensshLib;
        nix-conf = nixConfLib;
        postgres = postgresLib;
        udev = udevLib;
        sysctl = sysctlLib;
        sudoers = sudoersLib;
        gitconfig = gitconfigLib;
        docker = dockerLib;
        forgejo = forgejoLib;
        limits = limitsLib;
        fstab = fstabLib;
        nginx = nginxLib;
        nftables = nftablesLib;
        valkey = valkeyLib;
        tmux = tmuxLib;
        podman = podmanLib;
        wireguard = wireguardLib;
        tmpfiles = tmpfilesLib;
      };

      nixosModules = {
        openssh = ./openssh/nixos/module.nix;
        nix-conf = ./nix-conf/nixos/module.nix;
        postgres = ./postgres/nixos/module.nix;
        udev = ./udev/nixos/module.nix;
        sysctl = ./sysctl/nixos/module.nix;
        sudoers = ./sudoers/nixos/module.nix;
        gitconfig = ./gitconfig/nixos/module.nix;
        docker = ./docker/nixos/module.nix;
        forgejo = ./forgejo/nixos/module.nix;
        limits = ./limits/nixos/module.nix;
        fstab = ./fstab/nixos/module.nix;
        nginx = ./nginx/nixos/module.nix;
        nftables = ./nftables/nixos/module.nix;
        valkey = ./valkey/nixos/module.nix;
        tmux = ./tmux/nixos/module.nix;
        podman = ./podman/nixos/module.nix;
        wireguard = ./wireguard/nixos/module.nix;
        tmpfiles = ./tmpfiles/nixos/module.nix;
        default = {
          imports = [
            ./openssh/nixos/module.nix
            ./nix-conf/nixos/module.nix
            ./postgres/nixos/module.nix
            ./udev/nixos/module.nix
            ./sysctl/nixos/module.nix
            ./sudoers/nixos/module.nix
            ./gitconfig/nixos/module.nix
            ./docker/nixos/module.nix
            ./forgejo/nixos/module.nix
            ./limits/nixos/module.nix
            ./fstab/nixos/module.nix
            ./nginx/nixos/module.nix
            ./nftables/nixos/module.nix
            ./valkey/nixos/module.nix
            ./tmux/nixos/module.nix
            ./podman/nixos/module.nix
            ./wireguard/nixos/module.nix
            ./tmpfiles/nixos/module.nix
          ];
        };
      };

      darwinModules = {
        openssh = ./openssh/darwin/module.nix;
        nix-conf = ./nix-conf/darwin/module.nix;
        sudoers = ./sudoers/darwin/module.nix;
        gitconfig = ./gitconfig/darwin/module.nix;
        tmux = ./tmux/darwin/module.nix;
        default = {
          imports = [
            ./openssh/darwin/module.nix
            ./nix-conf/darwin/module.nix
            ./sudoers/darwin/module.nix
            ./gitconfig/darwin/module.nix
            ./tmux/darwin/module.nix
          ];
        };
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
          sudoersEval = import ./sudoers/tests/eval.nix { inherit lib pkgs; };
          gitconfigEval = import ./gitconfig/tests/eval.nix { inherit lib pkgs; };
          dockerEval = import ./docker/tests/eval.nix { inherit lib pkgs; };
          forgejoEval = import ./forgejo/tests/eval.nix { inherit lib pkgs; };
          limitsEval = import ./limits/tests/eval.nix { inherit lib pkgs; };
          fstabEval = import ./fstab/tests/eval.nix { inherit lib pkgs; };
          nginxEval = import ./nginx/tests/eval.nix { inherit lib pkgs; };
          nftablesEval = import ./nftables/tests/eval.nix { inherit lib pkgs; };
          valkeyEval = import ./valkey/tests/eval.nix { inherit lib pkgs; };
          tmuxEval = import ./tmux/tests/eval.nix { inherit lib pkgs; };
          podmanEval = import ./podman/tests/eval.nix { inherit lib; };
          wireguardEval = import ./wireguard/tests/eval.nix { inherit lib pkgs; };
          tmpfilesEval = import ./tmpfiles/tests/eval.nix { inherit lib pkgs; };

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
            sudoers-eval = mkEvalCheck "typed-sudoers-eval" sudoersEval;
            gitconfig-eval = mkEvalCheck "typed-gitconfig-eval" gitconfigEval;
            gitconfig-build = gitconfigLib.buildConfig {
              inherit pkgs;
              config = import ./gitconfig/examples/developer.nix;
            };
            gitconfig-differential =
              let
                cases = import ./gitconfig/tests/differential-cases.nix { inherit lib; };
                casesJson = pkgs.writeText "gitconfig-differential-cases.json" (builtins.toJSON cases);
              in
              pkgs.runCommand "typed-gitconfig-differential"
                {
                  preferLocalBuild = true;
                  nativeBuildInputs = [
                    pkgs.nushell
                    pkgs.git
                  ];
                }
                ''
                  nu ${./gitconfig/tests/differential.nu} ${casesJson} "$out"
                '';
            docker-eval = mkEvalCheck "typed-docker-eval" dockerEval;
            forgejo-eval = mkEvalCheck "typed-forgejo-eval" forgejoEval;
            limits-eval = mkEvalCheck "typed-limits-eval" limitsEval;
            fstab-eval = mkEvalCheck "typed-fstab-eval" fstabEval;
            nginx-eval = mkEvalCheck "typed-nginx-eval" nginxEval;
            nftables-eval = mkEvalCheck "typed-nftables-eval" nftablesEval;
            valkey-eval = mkEvalCheck "typed-valkey-eval" valkeyEval;
            tmux-eval = mkEvalCheck "typed-tmux-eval" tmuxEval;

            tmux-build = tmuxLib.buildConfig {
              inherit pkgs;
              config = import ./tmux/examples/modern.nix;
            };
            tmux-differential =
              let
                cases = import ./tmux/tests/differential-cases.nix { inherit lib; };
                casesJson = pkgs.writeText "tmux-differential-cases.json" (builtins.toJSON cases);
              in
              pkgs.runCommand "typed-tmux-differential"
                {
                  preferLocalBuild = true;
                  nativeBuildInputs = [
                    pkgs.nushell
                    pkgs.tmux
                  ];
                }
                ''
                  nu ${./tmux/tests/differential.nu} ${casesJson} "$out"
                '';
            podman-eval = mkEvalCheck "typed-podman-eval" podmanEval;
            wireguard-eval = mkEvalCheck "typed-wireguard-eval" wireguardEval;
            tmpfiles-eval = mkEvalCheck "typed-tmpfiles-eval" tmpfilesEval;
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
            openssh-build-client = opensshLib.buildClientConfig {
              inherit pkgs;
              config = import ./openssh/examples/client.nix;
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
            openssh-client-differential =
              let
                cases = import ./openssh/tests/differential-client-cases.nix { inherit lib; };
                casesJson = pkgs.writeText "openssh-client-differential-cases.json" (builtins.toJSON cases);
              in
              pkgs.runCommand "typed-openssh-client-differential"
                {
                  preferLocalBuild = true;
                  nativeBuildInputs = [
                    pkgs.nushell
                    pkgs.openssh
                  ];
                }
                ''
                  nu ${./openssh/tests/differential-client.nu} ${casesJson} "$out"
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

            sudoers-build = sudoersLib.buildConfig {
              inherit pkgs;
              config = import ./sudoers/examples/hardened.nix;
              name = "typed-sudoers-hardened";
            };
            sudoers-build-desktop = sudoersLib.buildConfig {
              inherit pkgs;
              config = import ./sudoers/examples/desktop.nix;
              name = "typed-sudoers-desktop";
            };
            sudoers-differential =
              let
                cases = import ./sudoers/tests/differential-cases.nix { inherit lib; };
                casesJson = pkgs.writeText "sudoers-differential-cases.json" (builtins.toJSON cases);
              in
              pkgs.runCommand "typed-sudoers-differential"
                {
                  preferLocalBuild = true;
                  nativeBuildInputs = [
                    pkgs.nushell
                    pkgs.sudo
                  ];
                }
                ''
                  nu ${./sudoers/tests/differential.nu} ${casesJson} "$out"
                '';

            docker-build = dockerLib.buildConfig {
              inherit pkgs;
              config = import ./docker/examples/production.nix;
            };
            docker-build-hardened = dockerLib.buildConfig {
              inherit pkgs;
              config = import ./docker/examples/hardened.nix;
            };
            docker-differential =
              let
                cases = import ./docker/tests/differential-cases.nix { inherit lib; };
                casesJson = pkgs.writeText "docker-differential-cases.json" (builtins.toJSON cases);
              in
              pkgs.runCommand "typed-docker-differential"
                {
                  preferLocalBuild = true;
                  nativeBuildInputs = [
                    pkgs.nushell
                    pkgs.docker
                  ];
                }
                ''
                  nu ${./docker/tests/differential.nu} ${casesJson} "$out"
                '';

            forgejo-build = forgejoLib.buildConfig {
              inherit pkgs;
              forgejo = pkgs.forgejo;
              config = import ./forgejo/examples/production.nix;
            };
            forgejo-differential =
              let
                cases = import ./forgejo/tests/differential-cases.nix { inherit lib; };
                casesJson = pkgs.writeText "forgejo-differential-cases.json" (builtins.toJSON cases);
              in
              pkgs.runCommand "typed-forgejo-differential"
                {
                  preferLocalBuild = true;
                  nativeBuildInputs = [
                    pkgs.nushell
                    pkgs.forgejo
                  ];
                }
                ''
                  nu ${./forgejo/tests/differential.nu} ${casesJson} "$out"
                '';

            limits-build = limitsLib.buildConfig {
              inherit pkgs;
              config = import ./limits/examples/desktop.nix;
            };
            limits-differential =
              let
                desktop = limitsLib.buildConfig {
                  inherit pkgs;
                  config = import ./limits/examples/desktop.nix;
                };
                hardened = limitsLib.buildConfig {
                  inherit pkgs;
                  config = import ./limits/examples/hardened.nix;
                };
              in
              pkgs.runCommand "typed-limits-differential"
                {
                  preferLocalBuild = true;
                  nativeBuildInputs = [ pkgs.nushell ];
                }
                ''
                  nu ${./limits/tests/differential.nu} \
                    --report "$out" \
                    --schema ${./limits/schema/pam-1.7.4.json} \
                    --pam-src ${pkgs.linux-pam.src} \
                    ${desktop}/etc/security/limits.conf \
                    ${hardened}/etc/security/limits.conf
                '';

            fstab-build = fstabLib.buildConfig {
              inherit pkgs;
              config = import ./fstab/examples/workstation.nix;
            };
            fstab-build-server = fstabLib.buildConfig {
              inherit pkgs;
              config = import ./fstab/examples/server.nix;
            };
            fstab-differential =
              let
                workstation = fstabLib.buildConfig {
                  inherit pkgs;
                  config = import ./fstab/examples/workstation.nix;
                };
                server = fstabLib.buildConfig {
                  inherit pkgs;
                  config = import ./fstab/examples/server.nix;
                };
              in
              pkgs.runCommand "typed-fstab-differential"
                {
                  preferLocalBuild = true;
                  nativeBuildInputs = [
                    pkgs.nushell
                    pkgs.util-linux
                  ];
                }
                ''
                  nu ${./fstab/tests/differential.nu} \
                    --report "$out" \
                    ${workstation}/etc/fstab \
                    ${server}/etc/fstab
                '';

            nginx-build = nginxLib.buildConfig {
              inherit pkgs;
              config = import ./nginx/examples/reverse-proxy.nix;
            };
            nginx-differential =
              let
                cases = import ./nginx/tests/differential-cases.nix { inherit lib; };
                casesJson = pkgs.writeText "nginx-differential-cases.json" (builtins.toJSON cases);
              in
              pkgs.runCommand "typed-nginx-differential"
                {
                  preferLocalBuild = true;
                  nativeBuildInputs = [
                    pkgs.nushell
                    pkgs.nginx
                  ];
                }
                ''
                  nu ${./nginx/tests/differential.nu} ${casesJson} "$out"
                '';

            nftables-build = nftablesLib.buildConfig {
              inherit pkgs;
              config = import ./nftables/examples/server.nix;
              name = "typed-nftables-server";
            };
            nftables-build-router = nftablesLib.buildConfig {
              inherit pkgs;
              config = import ./nftables/examples/router.nix;
              name = "typed-nftables-router";
            };
            nftables-differential =
              let
                cases = import ./nftables/tests/differential-cases.nix { inherit lib; };
                casesJson = pkgs.writeText "nftables-differential-cases.json" (builtins.toJSON cases);
              in
              pkgs.runCommand "typed-nftables-differential"
                {
                  preferLocalBuild = true;
                  nativeBuildInputs = [
                    pkgs.nushell
                    pkgs.nftables
                  ];
                }
                ''
                  export NIX_REDIRECTS="/etc/protocols=${pkgs.iana-etc}/etc/protocols:/etc/services=${pkgs.iana-etc}/etc/services"
                  nu ${./nftables/tests/differential.nu} \
                    --ld-preload "${pkgs.libredirect}/lib/libredirect.so ${pkgs.lklWithFirewall.lib}/lib/liblkl-hijack.so" \
                    ${casesJson} "$out"
                '';

            valkey-build = valkeyLib.buildConfig {
              inherit pkgs;
              config = import ./valkey/examples/persistent.nix;
            };
            valkey-differential =
              let
                cases = import ./valkey/tests/differential-cases.nix { inherit lib; };
                casesJson = pkgs.writeText "valkey-differential-cases.json" (builtins.toJSON cases);
              in
              pkgs.runCommand "typed-valkey-differential"
                {
                  preferLocalBuild = true;
                  nativeBuildInputs = [
                    pkgs.nushell
                    pkgs.valkey
                  ];
                }
                ''
                  nu ${./valkey/tests/differential.nu} ${casesJson} "$out"
                '';

            podman-build = podmanLib.buildConfig {
              inherit pkgs;
              config = import ./podman/examples/production.nix;
            };
            podman-build-rootless = podmanLib.buildConfig {
              inherit pkgs;
              config = import ./podman/examples/rootless.nix;
            };
            podman-differential =
              let
                cases = import ./podman/tests/differential-cases.nix { inherit lib; };
                casesJson = pkgs.writeText "podman-differential-cases.json" (builtins.toJSON cases);
              in
              pkgs.runCommand "typed-podman-differential"
                {
                  preferLocalBuild = true;
                  nativeBuildInputs = [
                    pkgs.nushell
                    pkgs.podman
                  ];
                }
                ''
                  export TZDIR="${pkgs.tzdata}/share/zoneinfo"
                  nu ${./podman/tests/differential.nu} ${casesJson} "$out"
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

            tmpfiles-build = tmpfilesLib.buildConfig {
              inherit pkgs;
              rules = import ./tmpfiles/examples/server.nix;
              name = "typed-tmpfiles-server";
            };
            tmpfiles-build-service = tmpfilesLib.buildConfig {
              inherit pkgs;
              rules = import ./tmpfiles/examples/service.nix;
              name = "typed-tmpfiles-service";
            };
            tmpfiles-differential =
              let
                cases = import ./tmpfiles/tests/differential-cases.nix { inherit lib; };
                casesJson = pkgs.writeText "tmpfiles-differential-cases.json" (builtins.toJSON cases);
              in
              pkgs.runCommand "typed-tmpfiles-differential"
                {
                  preferLocalBuild = true;
                  nativeBuildInputs = [
                    pkgs.nushell
                    pkgs.systemd
                  ];
                }
                ''
                  nu ${./tmpfiles/tests/differential.nu} ${casesJson} "$out"
                '';
          };
        in
        commonChecks // linuxChecks
      );
    };
}
