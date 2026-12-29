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

  dischargeProperties =
    v:
    let
      t = v._type or null;
    in
    if !isAttrs v then
      [ v ]
    else if t == "merge" then
      concatMap dischargeProperties v.contents
    else if t == "if" then
      optionals v.condition (dischargeProperties v.content)
    else if t == "order" then
      dischargeProperties v.content
    else
      [ v ];

  ruleFiles = filter (f: f != (lib.modules.unknownModule or "<unknown-file>")) (
    unique (
      map (d: toString d.file) (
        lib.filterOverrides (
          concatMap (
            d:
            map (value: {
              inherit (d) file;
              inherit value;
            }) (dischargeProperties d.value)
          ) options.rules.definitionsWithLocations
        )
      )
    )
  );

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

  report =
    concatMapStrings (
      e:
      "  - ${e.message}\n"
      + lib.optionalString (e.files != [ ]) "    set in ${concatStringsSep ", " e.files}\n"
    ) errors
    + lib.optionalString (failedAssertions != [ ]) (
      "\nfailed assertions:\n" + concatMapStrings (m: "  - ${m}\n") failedAssertions
    );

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
