# Module system for typed-limits.nix: declares `limits` (with `rules` alias),
# `assertions`, and `warnings`, tracks file locations via
# `definitionsWithLocations`, and produces one consolidated error report.
{
  checkConfig',
  version,
  limitsLib,
}:
{
  lib,
  config,
  options,
  ...
}:
let
  inherit (lib)
    filter
    isAttrs
    mkOption
    types
    ;

  shared = import ../../lib/modules.nix { inherit lib; };
  limitFiles = shared.filesFor options.limits [ ] ++ shared.filesFor options.rules [ ];
  allLimits = config.limits ++ config.rules;

  checked = checkConfig' allLimits;

  errors = map (
    p:
    p
    // {
      files = if p.scope == "limits" then lib.unique limitFiles else [ ];
    }
  ) checked.problems;

  failedAssertions = map (a: a.message) (filter (a: !a.assertion) config.assertions);
  warnings = checked.warnings ++ config.warnings;

  report = shared.formatReport errors failedAssertions;

  entryType = lib.mkOptionType {
    name = "pamLimitEntry";
    description = "PAM limits.conf entry ({ domain, type?, item, value })";
    check = isAttrs;
    merge = lib.mergeOneOption;
  };
in
{
  options = {
    limits = mkOption {
      type = types.listOf entryType;
      default = [ ];
      example = [
        {
          domain = "*";
          type = "soft";
          item = "nofile";
          value = 65536;
        }
        {
          domain = "@audio";
          type = "-";
          item = "rtprio";
          value = 95;
        }
      ];
      description = ''
        PAM `limits.conf(5)` entries validated at evaluation time and forwarded
        to `security.pam.loginLimits`.
      '';
    };

    rules = mkOption {
      type = types.listOf entryType;
      default = [ ];
      description = ''
        Alias for `limits`: PAM `limits.conf(5)` entries validated at
        evaluation time and forwarded to `security.pam.loginLimits`.
      '';
    };

    assertions = shared.assertionsOption;
    warnings = shared.warningsOption;

    problems = mkOption {
      type = types.raw;
      readOnly = true;
      internal = true;
      description = "What `result` reports: { errors, assertions, warnings }.";
    };

    result = mkOption {
      type = types.raw;
      readOnly = true;
      internal = true;
      description = "The validated limits config: { limits, loginLimits, text, warnings }.";
    };
  };

  config = {
    _module.args.limits = limitsLib;

    problems = {
      inherit errors warnings;
      assertions = failedAssertions;
    };

    result =
      if errors != [ ] || failedAssertions != [ ] then
        throw "typed-limits.nix: invalid PAM limits configuration (checked against Linux-PAM ${version}):\n${report}"
      else
        lib.foldr (w: lib.warn "typed-limits.nix: ${w}") {
          limits = allLimits;
          inherit (checked) loginLimits text;
          inherit warnings;
        } warnings;
  };
}
