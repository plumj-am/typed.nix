# NixOS integration: `containers.conf`, `storage.conf`, and `registries.conf`
# settings declared under `typed.podman` are validated at eval time against
# `config.virtualisation.podman.package`, then wired into
# `virtualisation.containers.{containersConf,storage,registries}.settings`.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  podmanLib = (import ../lib { inherit lib; }).forPodman config.virtualisation.podman.package;
  cfg = config.typed.podman;
  hasContainers = cfg.containers != { };
  hasStorage = cfg.storage != { };
  hasRegistries = cfg.registries != { };
  hasConfig =
    hasContainers || hasStorage || hasRegistries || cfg.assertions != [ ] || cfg.warnings != [ ];
in
{
  options.typed.podman = lib.mkOption {
    type = lib.types.submoduleWith {
      modules = [
        podmanLib.module
        { _module.args.pkgs = pkgs; }
      ];
    };
    default = { };
    description = ''
      Podman / containers (`containers.conf`, `storage.conf`, `registries.conf`)
      settings, validated at evaluation time against
      `virtualisation.podman.package`.
    '';
  };

  config = lib.mkIf hasConfig {
    # Force evaluation of `cfg.result` so eval-time validation errors,
    # warnings, and assertions fire even when only `assertions` or `warnings`
    # are declared.
    assertions = [
      {
        assertion = builtins.seq cfg.result true;
        message = "typed.podman configuration is valid";
      }
    ];
    virtualisation.containers = {
      containersConf.settings = lib.mkIf hasContainers cfg.result.nixosContainers;
      storage.settings = lib.mkIf hasStorage cfg.result.nixosStorage;
      registries.settings = lib.mkIf hasRegistries cfg.result.nixosRegistries;
    };
  };
}
