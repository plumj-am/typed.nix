# Module system for typed-valkey.nix: declares `settings`, `assertions`, and
# `warnings`, tracks file locations via `definitionsWithLocations`, and
# produces one consolidated error report.
{
  checkConfig',
  version,
  valkeyLib,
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
    unique
    ;

  shared = import ../../lib/modules.nix { inherit lib; };
  inherit (shared) filesFor;

  checked = checkConfig' config.settings;

  attachFiles =
    p:
    let
      files = if p.scope == "settings" then filesFor options.settings p.path else [ ];
    in
    p // { inherit files; };

  errors = map attachFiles checked.problems;
  failedAssertions = map (a: a.message) (filter (a: !a.assertion) config.assertions);
  warnings = checked.warnings ++ config.warnings;

  report = shared.formatReport errors failedAssertions;

  settingValueType = lib.mkOptionType {
    name = "valkeySettingValue";
    description = "valkey.conf directive value (bool, int, float, string, path, or list)";
    check =
      v:
      v == null
      || lib.isBool v
      || lib.isInt v
      || lib.isFloat v
      || lib.isString v
      || lib.isPath v
      || (isAttrs v && v ? outPath)
      || lib.isList v;
    merge =
      loc: defs:
      let
        vals = map (d: d.value) defs;
      in
      if lib.all lib.isList vals then unique (lib.concatLists vals) else lib.mergeEqualOption loc defs;
  };
in
{
  options = {
    settings = mkOption {
      type = types.attrsOf settingValueType;
      default = { };
      example = {
        port = 6379;
        bind = [
          "127.0.0.1"
          "-::1"
        ];
        maxmemory = "256mb";
        maxmemory-policy = "allkeys-lru";
      };
      description = ''
        `valkey.conf` / `redis.conf` directives, validated at evaluation time
        against the target Valkey schema.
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
      description = "The validated Valkey configuration: { text, settings, nixosSettings, warnings }.";
    };
  };

  config = {
    _module.args.valkey = valkeyLib;

    problems = {
      inherit errors warnings;
      assertions = failedAssertions;
    };

    result =
      if errors != [ ] || failedAssertions != [ ] then
        throw "typed-valkey.nix: invalid Valkey configuration (checked against Valkey ${version}):\n${report}"
      else
        lib.foldr (w: lib.warn "typed-valkey.nix: ${w}") {
          inherit (config) settings;
          inherit (checked) text nixosSettings;
          inherit warnings;
        } warnings;
  };
}
