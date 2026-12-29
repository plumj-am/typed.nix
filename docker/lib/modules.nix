# Module system integration for typed-docker.nix: declares `settings`,
# `assertions`, and `warnings`, tracks file locations via
# `definitionsWithLocations`, and produces one consolidated error report.
{
  checkConfig',
  version,
  dockerLib,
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

  isPlainAttrs = v: isAttrs v && !(v ? outPath);

  settingValueType = lib.mkOptionType {
    name = "dockerSettingValue";
    description = "Docker daemon.json value (bool, int, string, path, list, or attribute set)";
    check =
      v:
      v == null
      || lib.isBool v
      || lib.isInt v
      || lib.isString v
      || lib.isPath v
      || (isAttrs v && v ? outPath)
      || lib.isList v
      || isPlainAttrs v;
    merge =
      loc: defs:
      let
        vals = map (d: d.value) defs;
      in
      if lib.all lib.isList vals then
        unique (lib.concatLists vals)
      else if lib.all isPlainAttrs vals then
        lib.foldl' lib.recursiveUpdate { } vals
      else
        lib.mergeEqualOption loc defs;
  };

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
in
{
  options = {
    settings = mkOption {
      type = types.attrsOf settingValueType;
      default = { };
      example = {
        storage-driver = "overlay2";
        live-restore = true;
        log-driver = "json-file";
        log-opts = {
          max-size = "10m";
          max-file = "3";
        };
      };
      description = ''
        Docker `daemon.json` settings, validated at evaluation time against
        Docker ${version}.
      '';
    };

    assertions = shared.assertionsOption;
    warnings = shared.warningsOption;

    problems = mkOption {
      type = types.raw;
      readOnly = true;
      internal = true;
      description = "Structured validation result: { errors, assertions, warnings }.";
    };

    result = mkOption {
      type = types.raw;
      readOnly = true;
      internal = true;
      description = "The validated Docker daemon configuration: { settings, normalized, json, text, warnings }.";
    };
  };

  config = {
    _module.args.docker = dockerLib;

    problems = {
      inherit errors warnings;
      assertions = failedAssertions;
    };

    result =
      if errors != [ ] || failedAssertions != [ ] then
        throw "typed-docker.nix: invalid Docker daemon configuration (checked against Docker ${version}):\n${report}"
      else
        lib.foldr (w: lib.warn "typed-docker.nix: ${w}") {
          settings = checked.normalized;
          inherit (checked)
            normalized
            json
            text
            ;
          inherit warnings;
        } warnings;
  };
}
