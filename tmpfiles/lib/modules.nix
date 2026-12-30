# Reusable NixOS-style module for typed-tmpfiles.nix: declares `rules`,
# `assertions`, and `warnings`, tracks file locations via
# `definitionsWithLocations`, and produces one consolidated error report.
{
  checkRules',
  version,
  tmpfilesLib,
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
    isString
    mkOption
    types
    ;

  shared = import ../../lib/modules.nix { inherit lib; };
  ruleFiles = shared.filesFor options.rules [ ];

  checked = checkRules' config.rules;

  errors = map (
    p:
    p
    // {
      files = if p.scope == "rules" then ruleFiles else [ ];
    }
  ) checked.problems;

  failedAssertions = map (a: a.message) (filter (a: !a.assertion) config.assertions);
  warnings = checked.warnings ++ config.warnings;

  report = shared.formatReport errors failedAssertions;

  ruleType = lib.mkOptionType {
    name = "tmpfilesRule";
    description = "tmpfiles.d rule (structured attribute set or raw tmpfiles.d rule string)";
    check = v: isAttrs v || isString v;
    merge = lib.mergeOneOption;
  };
in
{
  options = {
    rules = mkOption {
      type = types.listOf ruleType;
      default = [ ];
      example = [
        {
          type = "d";
          path = "/var/lib/myapp";
          mode = "0750";
          user = "myapp";
          group = "myapp";
        }
        {
          type = "L";
          force = true;
          path = "/var/lib/myapp/current";
          argument = "/var/lib/myapp/v1";
        }
      ];
      description = ''
        Ordered list of `tmpfiles.d(5)` rules. Each rule may be a structured
        attribute set (`{ type, path, mode?, user?, group?, age?, argument?,
        bootOnly?, force?, ignoreErrors?, replace?, base64?, credential?,
        purge?, ignoreIfTargetMissing?, comment? }`) or a raw `tmpfiles.d`
        rule string.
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
      description = "The validated tmpfiles rules: { rules, lines, text, warnings }.";
    };
  };

  config = {
    _module.args.tmpfiles = tmpfilesLib;

    problems = {
      inherit errors warnings;
      assertions = failedAssertions;
    };

    result =
      if errors != [ ] || failedAssertions != [ ] then
        throw "typed-tmpfiles.nix: invalid tmpfiles rules (systemd ${version}):\n${report}"
      else
        lib.foldr (w: lib.warn "typed-tmpfiles.nix: ${w}") {
          inherit (config) rules;
          inherit (checked) lines text;
          inherit warnings;
        } warnings;
  };
}
