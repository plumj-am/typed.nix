# NixOS integration: PAM `limits.conf(5)` entries declared under
# `typed.limits` (`limits` or `rules`) are validated at eval time and
# forwarded into `security.pam.loginLimits`.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  limitsLib = import ../lib { inherit lib; };
  cfg = config.typed.limits;
  hasConfig = cfg.limits != [ ] || cfg.rules != [ ] || cfg.assertions != [ ] || cfg.warnings != [ ];
in
{
  options.typed.limits = lib.mkOption {
    type = lib.types.submoduleWith {
      modules = [
        limitsLib.module
        { _module.args.pkgs = pkgs; }
      ];
    };
    default = { };
    description = ''
      PAM `limits.conf(5)` entries validated at evaluation time and forwarded
      into `security.pam.loginLimits`.
    '';
  };

  config = lib.mkIf hasConfig {
    # Force evaluation of `cfg.result` so eval-time validation errors,
    # assertions, and warnings fire before building the system configuration.
    security.pam.loginLimits = cfg.result.loginLimits;
  };
}
