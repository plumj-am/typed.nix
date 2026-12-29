# Module system for typed-sudoers.nix: declares `defaults`, `aliases`, `rules`,
# `assertions`, and `warnings`, tracks file locations via
# `definitionsWithLocations`, and produces one consolidated error report.
{
  checkConfig',
  sudoersLib,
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
  defaultFiles = shared.filesFor options.defaults [ ];
  aliasFiles = shared.filesFor options.aliases [ ];
  ruleFiles = shared.filesFor options.rules [ ];

  checked = checkConfig' {
    inherit (config) defaults aliases rules;
  };

  errors = map (
    p:
    p
    // {
      files =
        if p.scope == "defaults" then
          defaultFiles
        else if p.scope == "aliases" then
          aliasFiles
        else if p.scope == "rules" then
          ruleFiles
        else
          [ ];
    }
  ) checked.problems;

  failedAssertions = map (a: a.message) (filter (a: !a.assertion) config.assertions);
  warnings = checked.warnings ++ config.warnings;

  report = shared.formatReport errors failedAssertions;

  defaultsValueType = lib.mkOptionType {
    name = "sudoersDefaultsValue";
    description = "sudoers Defaults value (merges attribute sets and concatenates lists)";
    check = _: true;
    merge =
      loc: defs:
      if lib.all (d: lib.isList d.value) defs then
        lib.concatMap (d: d.value) defs
      else if lib.all (d: isAttrs d.value && !(d.value ? outPath)) defs then
        (types.attrsOf defaultsValueType).merge loc defs
      else
        lib.mergeEqualOption loc defs;
  };

  ruleType = lib.mkOptionType {
    name = "sudoersRule";
    description = "sudoers privilege rule record";
    check = isAttrs;
    merge = lib.mergeOneOption;
  };
in
{
  options = {
    defaults = mkOption {
      type = types.attrsOf defaultsValueType;
      default = { };
      example = {
        pwfeedback = true;
        lecture = false;
        env_keep = {
          add = [
            "DISPLAY"
            "EDITOR"
            "PATH"
          ];
        };
        timestamp_timeout = 0;
        ":%wheel" = {
          requiretty = false;
        };
      };
      description = ''
        Sudoers `Defaults` entries. Top-level option names emit global `Defaults`
        directives; keys prefixed with `@` (host), `:` (user), `!` (command),
        or `>` (runas) emit scoped `Defaults` directives.
      '';
    };

    aliases = mkOption {
      type = types.submodule {
        options = {
          users = mkOption {
            type = types.attrsOf (types.listOf types.str);
            default = { };
            description = "`User_Alias` definitions (`NAME = [ ... ]`).";
          };
          runas = mkOption {
            type = types.attrsOf (types.listOf types.str);
            default = { };
            description = "`Runas_Alias` definitions (`NAME = [ ... ]`).";
          };
          hosts = mkOption {
            type = types.attrsOf (types.listOf types.str);
            default = { };
            description = "`Host_Alias` definitions (`NAME = [ ... ]`).";
          };
          commands = mkOption {
            type = types.attrsOf (types.listOf types.str);
            default = { };
            description = "`Cmnd_Alias` definitions (`NAME = [ ... ]`).";
          };
        };
      };
      default = { };
      description = "Sudoers `User_Alias`, `Runas_Alias`, `Host_Alias`, and `Cmnd_Alias` definitions.";
    };

    rules = mkOption {
      type = types.listOf ruleType;
      default = [ ];
      example = [
        {
          users = [ "%wheel" ];
          hosts = "ALL";
          runAs = "ALL:ALL";
          commands = [ "ALL" ];
        }
      ];
      description = ''
        Ordered list of sudoers user privilege specifications
        (`{ comment?, users, hosts?, runAs?, tags?, commands }`).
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
      description = "The validated sudoers configuration: { config, text, warnings }.";
    };
  };

  config = {
    _module.args.sudoers = sudoersLib;

    problems = {
      inherit errors warnings;
      assertions = failedAssertions;
    };

    result =
      if errors != [ ] || failedAssertions != [ ] then
        throw "typed-sudoers.nix: invalid sudoers configuration:\n${report}"
      else
        lib.foldr (w: lib.warn "typed-sudoers.nix: ${w}") {
          config = {
            inherit (config) defaults aliases rules;
          };
          inherit (checked) text;
          inherit warnings;
        } warnings;
  };
}
