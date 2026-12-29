# NixOS integration: Docker `daemon.json` settings declared under
# `typed.docker.settings` are validated at evaluation time against the version
# of `config.virtualisation.docker.package`, then forwarded to
# `virtualisation.docker.daemon.settings`.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  dockerLib = (import ../lib { inherit lib; }).forDocker config.virtualisation.docker.package;
  cfg = config.typed.docker;
  hasSettings = cfg.settings != { };
  hasConfig = hasSettings || cfg.assertions != [ ] || cfg.warnings != [ ];
in
{
  options.typed.docker = lib.mkOption {
    type = lib.types.submoduleWith {
      modules = [
        dockerLib.module
        { _module.args.pkgs = pkgs; }
      ];
    };
    default = { };
    description = ''
      Docker `daemon.json` settings, validated at evaluation time against
      `virtualisation.docker.package`.
    '';
  };

  config = lib.mkIf hasConfig {
    # Force evaluation of `cfg.result` so eval-time validation errors and
    # assertions fire before building the system configuration.
    # Priority 90 overrides NixOS's un-defaulted `group` / `hosts` (priority
    # 100) while still yielding to `mkForce` (50).
    virtualisation.docker.daemon.settings = lib.mkIf hasSettings (
      lib.mapAttrs (_: lib.mkOverride 90) cfg.result.settings
    );
    assertions = lib.mkIf (!hasSettings) (builtins.seq cfg.result [ ]);
  };
}
