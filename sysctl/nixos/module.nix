# NixOS integration: `sysctl` and `kernelParams` declared under `typed.sysctl`
# are validated at eval time against the version of
# `config.boot.kernelPackages.kernel`, then wired into `boot.kernel.sysctl`
# and `boot.kernelParams`.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  sysctlLib = (import ../lib { inherit lib; }).forKernel config.boot.kernelPackages.kernel;
  cfg = config.typed.sysctl;
  hasConfig = cfg.sysctl != { } || cfg.kernelParams != [ ];
in
{
  options.typed.sysctl = lib.mkOption {
    type = lib.types.submoduleWith {
      modules = [
        sysctlLib.module
        { _module.args.pkgs = pkgs; }
      ];
    };
    default = { };
    description = ''
      Linux `sysctl` and `kernelParams` settings, validated at evaluation time
      against `boot.kernelPackages.kernel`.
    '';
  };

  config = lib.mkIf hasConfig {
    # Force evaluation of `cfg.result` so eval-time validation errors and
    # assertions fire before building the system configuration.
    boot.kernel.sysctl = lib.mkIf (cfg.sysctl != { }) cfg.result.sysctl;
    boot.kernelParams = lib.mkIf (cfg.kernelParams != [ ]) cfg.result.kernelParams;
  };
}
