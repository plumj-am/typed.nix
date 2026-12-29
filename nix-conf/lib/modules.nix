# Module system integration for typed-nix-conf.nix.
# Declares `settings`, `assertions`, `warnings`, `problems`, and `result`,
# tracking file locations via `definitionsWithLocations` for consolidated
# error reporting.
{
  checkConfig',
  impl,
  version,
  nixConfLib,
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
    mkOption
    optional
    optionals
    ;

  # Discharge mkIf, mkMerge, mkOrder, mkOverride wrappers to find defining files.
  dischargeProperties =
    v:
    let
      t = v._type or null;
    in
    if !lib.isAttrs v then
      [ v ]
    else if t == "merge" then
      concatMap dischargeProperties v.contents
    else if t == "if" then
      optionals v.condition (dischargeProperties v.content)
    else if t == "order" then
      dischargeProperties v.content
    else
      [ v ];

  filesFor =
    option: path:
    let
      discharge =
        defs:
        lib.filterOverrides (
          concatMap (
            d:
            map (value: {
              inherit (d) file;
              inherit value;
            }) (dischargeProperties d.value)
          ) defs
        );
      descend =
        defs: name:
        concatMap (
          d:
          optional (lib.isAttrs d.value && d.value ? ${name}) {
            inherit (d) file;
            value = d.value.${name};
          }
        ) (discharge defs);
    in
    lib.filter (f: f != (lib.modules.unknownModule or "<unknown-file>")) (
      lib.unique (
        map (d: toString d.file) (discharge (lib.foldl' descend option.definitionsWithLocations path))
      )
    );

  # Value type for individual nix.conf settings: supports merging lists and
  # attribute sets across modules while preserving standard scalar override
  # semantics (mkDefault / mkForce).
  isPlainAttrs = v: lib.isAttrs v && !(v ? outPath);

  settingValueType = lib.mkOptionType {
    name = "nixConfSettingValue";
    description = "nix.conf setting value (bool, int, float, string, path, list, or attribute set)";
    check =
      v:
      v == null
      || lib.isBool v
      || lib.isInt v
      || lib.isFloat v
      || lib.isString v
      || lib.isPath v
      || (lib.isAttrs v && v ? outPath)
      || lib.isList v
      || isPlainAttrs v;
    merge =
      loc: defs:
      let
        vals = map (d: d.value) defs;
      in
      if lib.all lib.isList vals then
        lib.unique (lib.concatLists vals)
      else if lib.all isPlainAttrs vals then
        lib.foldl' (acc: x: acc // x) { } vals
      else
        lib.mergeEqualOption loc defs;
  };

  checked = checkConfig' config.settings;

  checkIncludePath =
    kind: p:
    let
      s = toString p;
    in
    if s == "" then
      [
        {
          setting = null;
          message = "`${kind}` path must not be empty";
        }
      ]
    else if lib.hasInfix "\n" s || lib.hasInfix "\r" s then
      [
        {
          setting = null;
          message = "`${kind}` path `${s}` must not contain newlines";
        }
      ]
    else
      [ ];

  includeProblems =
    concatMap (checkIncludePath "includes") config.includes
    ++ concatMap (checkIncludePath "optionalIncludes") config.optionalIncludes;

  includeText =
    concatMapStrings (p: "include ${toString p}\n") config.includes
    + concatMapStrings (p: "!include ${toString p}\n") config.optionalIncludes;

  errors = map (p: {
    inherit (p) setting message;
    files = if p.setting == null then [ ] else filesFor options.settings [ p.setting ];
  }) (checked.problems ++ includeProblems);

  failedAssertions = map (a: a.message) (lib.filter (a: !a.assertion) config.assertions);
  warnings = checked.warnings ++ config.warnings;

  report =
    concatMapStrings (
      e:
      "  - ${e.message}\n"
      + lib.optionalString (e.files != [ ]) "    set in ${lib.concatStringsSep ", " e.files}\n"
    ) errors
    + lib.optionalString (failedAssertions != [ ]) (
      "\nfailed assertions:\n" + concatMapStrings (m: "  - ${m}\n") failedAssertions
    );
in
{
  options = {
    settings = mkOption {
      type = lib.types.attrsOf settingValueType;
      default = { };
      example = lib.literalExpression ''
        {
          experimental-features = [ "nix-command" "flakes" ];
          max-jobs = "auto";
          cores = 0;
          sandbox = true;
          substituters = [ "https://cache.nixos.org" ];
          trusted-public-keys = [
            "cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY="
          ];
        }
      '';
      description = ''
        `nix.conf` settings, validated during evaluation against ${impl} ${version}.
      '';
    };

    includes = mkOption {
      type = lib.types.listOf (lib.types.either lib.types.str lib.types.path);
      default = [ ];
      example = [ "/etc/nix/local.conf" ];
      description = "Files included via `include <path>` directives (fails if missing).";
    };

    optionalIncludes = mkOption {
      type = lib.types.listOf (lib.types.either lib.types.str lib.types.path);
      default = [ ];
      example = [ "/run/secrets/rendered/nix-access-tokens" ];
      description = "Files included via `!include <path>` directives (ignored if missing).";
    };

    assertions = mkOption {
      type = lib.types.listOf (
        lib.types.submodule {
          options = {
            assertion = mkOption { type = lib.types.bool; };
            message = mkOption { type = lib.types.str; };
          };
        }
      );
      default = [ ];
      description = "Conditions that must hold, each with the message to fail with if it doesn't.";
    };

    warnings = mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = "Messages to emit during evaluation.";
    };

    problems = mkOption {
      type = lib.types.raw;
      readOnly = true;
      internal = true;
      description = "Structured validation result: { errors, assertions, warnings }.";
    };

    result = mkOption {
      type = lib.types.raw;
      readOnly = true;
      internal = true;
      description = "The validated nix.conf result: { settings, text, normalized }.";
    };
  };

  config = {
    _module.args.nixConf = nixConfLib;
    problems = {
      inherit errors warnings;
      assertions = failedAssertions;
    };
    result =
      if errors != [ ] || failedAssertions != [ ] then
        throw "typed-nix-conf.nix: invalid configuration (checked against ${impl} ${version}):\n${report}"
      else
        lib.foldr (w: lib.warn "typed-nix-conf.nix: ${w}") {
          settings = config.settings;
          inherit (checked) normalized;
          inherit includeText warnings;
          text = checked.text + includeText;
        } warnings;
  };
}
