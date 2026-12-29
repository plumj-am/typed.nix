# Module system integration for typed-gitconfig.nix.
# Declares `settings`, `includes`, `includeIf`, `assertions`, `warnings`,
# `problems`, and `result`, tracking file locations via `definitionsWithLocations`
# for consolidated error reporting.
{
  checkConfig',
  version,
  gitconfigLib,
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
    isBool
    isInt
    isList
    isPath
    isString
    mkOption
    types
    ;

  shared = import ../../lib/modules.nix { inherit lib; };
  inherit (shared) filesFor;

  isPlainAttrs = v: isAttrs v && !(v ? outPath);

  scalarOrListType = lib.mkOptionType {
    name = "gitconfigValue";
    description = "gitconfig value (bool, int, string, path, or list of scalars)";
    check =
      v:
      v == null
      || isBool v
      || isInt v
      || isString v
      || isPath v
      || (isAttrs v && v ? outPath)
      || isList v;
    merge =
      loc: defs:
      let
        vals = map (d: d.value) defs;
      in
      if lib.all isList vals then lib.concatLists vals else lib.mergeEqualOption loc defs;
  };

  # Each section can hold either direct keys (`core.editor = "hx"`) or
  # subsections (`url."ssh://git@github.com/".insteadOf = "gh:"`).
  sectionEntryType = lib.mkOptionType {
    name = "gitconfigSectionEntry";
    description = "gitconfig key value or subsection attribute set";
    check = v: scalarOrListType.check v || isPlainAttrs v;
    merge =
      loc: defs:
      let
        vals = map (d: d.value) defs;
      in
      if lib.all isPlainAttrs vals then
        (types.attrsOf scalarOrListType).merge loc defs
      else
        scalarOrListType.merge loc defs;
  };

  includeIfRuleType = types.submodule {
    options = {
      condition = mkOption {
        type = types.str;
        example = "gitdir:~/work/";
        description = "Git `includeIf` condition (e.g. `gitdir:~/work/`, `onbranch:main`, `hasconfig:remote.*.url:https://example.com/**`).";
      };

      path = mkOption {
        type = types.either types.str types.path;
        example = "~/.gitconfig-work";
        description = "Path to the gitconfig file to include when `condition` matches.";
      };
    };
  };

  checked = checkConfig' {
    inherit (config) settings includes includeIf;
  };

  attachFiles =
    p:
    let
      files =
        if p.scope == "settings" then
          filesFor options.settings p.path
        else if p.scope == "includes" then
          filesFor options.includes [ ]
        else if p.scope == "includeIf" then
          filesFor options.includeIf [ ]
        else
          [ ];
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
      type = types.attrsOf (types.attrsOf sectionEntryType);
      default = { };
      example = lib.literalExpression ''
        {
          user.name = "Jane Doe";
          user.email = "jane@example.com";
          core.editor = "hx";
          init.defaultBranch = "main";
          url."ssh://git@github.com/".insteadOf = "gh:";
        }
      '';
      description = ''
        Git configuration settings as a nested attribute set, validated at
        evaluation time against Git ${version}.
      '';
    };

    includes = mkOption {
      type = types.listOf (types.either types.str types.path);
      default = [ ];
      example = [ "~/.gitconfig.local" ];
      description = "Files included via `[include] path = ...` directives.";
    };

    includeIf = mkOption {
      type = types.listOf includeIfRuleType;
      default = [ ];
      example = [
        {
          condition = "gitdir:~/work/";
          path = "~/.gitconfig-work";
        }
      ];
      description = "Conditional includes rendered in order as `[includeIf \"<condition>\"] path = ...`.";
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
      description = "The validated gitconfig result: { settings, includes, includeIf, text, gitConfig, warnings }.";
    };
  };

  config = {
    _module.args.gitconfig = gitconfigLib;

    problems = {
      inherit errors warnings;
      assertions = failedAssertions;
    };

    result =
      if errors != [ ] || failedAssertions != [ ] then
        throw "typed-gitconfig.nix: invalid Git configuration (checked against Git ${version}):\n${report}"
      else
        lib.foldr (w: lib.warn "typed-gitconfig.nix: ${w}") {
          inherit (config) settings includes includeIf;
          inherit (checked) text gitConfig;
          inherit warnings;
        } warnings;
  };
}
