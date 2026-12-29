# Module system for typed-udev.nix: declares `rules`, `assertions`, and `warnings`,
# tracks file locations via `definitionsWithLocations`, and produces one
# consolidated error report.
{
  checkRules',
  udevLib,
}:
{
  lib,
  config,
  options,
  ...
}:
let
  inherit (lib)
    concatMap
    concatMapStrings
    concatStringsSep
    filter
    isAttrs
    mkOption
    optionals
    types
    unique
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
    name = "udevRule";
    description = "udev rule (structured record or ordered list of clauses)";
    check = v: isAttrs v || lib.isList v;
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
          comment = "Universal Vial rule.";
          match = {
            KERNEL = "hidraw*";
            SUBSYSTEM = "hidraw";
            ATTRS.serial = "*vial:f64c2b3c*";
          };
          set = {
            MODE = "0660";
            GROUP = "users";
          };
          add = {
            TAG = [ "uaccess" ];
          };
        }
      ];
      description = ''
        Ordered list of udev rules. Each rule may be a structured record
        (`{ comment?, match?, notMatch?, set?, add?, remove?, final?, clauses? }`)
        or an explicit list of `{ key, attr?, op, value }` clauses.
      '';
    };

    assertions = mkOption {
      type = types.listOf (
        types.submodule {
          options = {
            assertion = mkOption { type = types.bool; };
            message = mkOption { type = types.str; };
          };
        }
      );
      default = [ ];
      description = "Conditions that must hold, each with the message to fail with if it doesn't.";
    };

    warnings = mkOption {
      type = types.listOf types.str;
      default = [ ];
      description = "Messages to emit during evaluation.";
    };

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
      description = "The validated udev rules: { rules, text, warnings }.";
    };
  };

  config = {
    _module.args.udev = udevLib;

    problems = {
      inherit errors warnings;
      assertions = failedAssertions;
    };

    result =
      if errors != [ ] || failedAssertions != [ ] then
        throw "typed-udev.nix: invalid udev rules:\n${report}"
      else
        lib.foldr (w: lib.warn "typed-udev.nix: ${w}") {
          inherit (config) rules;
          inherit (checked) text;
          inherit warnings;
        } warnings;
  };
}
