# Public library for typed-tmpfiles.nix.
{
  lib,
  # Systemd schema version (e.g. "262.2"). Defaults to the newest shipped schema.
  version ? null,
}@args:
let
  loadSchema = import ./schema.nix { inherit lib; };
  str = import ../../lib/strings.nix { inherit lib; };

  supportedVersions = (loadSchema "262.2").versions;
  newestVersion = lib.last supportedVersions;
  version = if args.version or null == null then newestVersion else args.version;

  schema = loadSchema version;
  parsers = import ./parsers.nix { inherit lib schema; };
  checks = import ./checks.nix { inherit lib schema; };

  inherit (builtins)
    attrNames
    elem
    filter
    isAttrs
    isBool
    isInt
    isList
    isPath
    isString
    typeOf
    ;
  inherit (lib)
    concatMap
    concatMapStrings
    concatStringsSep
    imap1
    optional
    optionals
    ;

  canonicalModOrder = [
    "!"
    "+"
    "-"
    "="
    "~"
    "^"
    "$"
    "?"
  ];

  modifierFieldNames =
    map (ch: schema.modifiers.${ch}.field) (filter (ch: schema.modifiers ? ${ch}) canonicalModOrder)
    ++ filter (f: !elem schema.modifierFields.${f} canonicalModOrder) (attrNames schema.modifierFields);

  validRuleFields = [
    "type"
    "path"
    "mode"
    "user"
    "group"
    "age"
    "argument"
    "comment"
  ]
  ++ modifierFieldNames;

  isPlainAttrs = v: isAttrs v && !(v ? outPath);

  encodeScalar =
    fieldName: v:
    if v == null then
      {
        value = null;
        error = null;
      }
    else if isString v then
      {
        value = v;
        error = null;
      }
    else if isInt v then
      {
        value = toString v;
        error = null;
      }
    else if isPath v || (isAttrs v && v ? outPath) then
      {
        value = "${v}";
        error = null;
      }
    else
      {
        value = null;
        error = "`${fieldName}` must be a string, int, path, or null (got ${typeOf v})";
      };

  # Quote a path token if it contains whitespace, quotes, or backslashes.
  formatPath =
    p:
    if str.matches ".*[ \t\"'\\\\].*" p then
      "\"${lib.replaceStrings [ "\\" "\"" ] [ "\\\\" "\\\"" ] p}\""
    else
      p;

  renderRuleLine =
    r:
    let
      action = r.code + concatStringsSep "" r.modifiers;
      path = formatPath r.path;
      mode = if r.mode == null then "-" else r.mode;
      user = if r.user == null then "-" else r.user;
      group = if r.group == null then "-" else r.group;
      age = if r.age == null then "-" else formatPath r.age;
      base = "${action} ${path} ${mode} ${user} ${group} ${age}";
    in
    if r.argument != null then "${base} ${r.argument}" else base;

  renderRuleWithComments =
    r:
    let
      commentText = concatMapStrings (line: if line == "" then "#\n" else "# ${line}\n") r.comment;
      ruleLine = if r.line == null then "" else "${r.line}\n";
    in
    commentText + ruleLine;

  # Validate a normalized parsed rule record.
  validateNormalized =
    prefix:
    {
      action,
      extraMods ? [ ],
      path,
      mode ? null,
      user ? null,
      group ? null,
      age ? null,
      argument ? null,
      comment ? [ ],
    }:
    let
      actRes = parsers.parseAction action extraMods;
      pathErr = parsers.checkPath path;
      modeErr = parsers.checkMode mode;
      userErr = parsers.checkUserOrGroup "user" user;
      groupErr = parsers.checkUserOrGroup "group" group;
      ageErr = parsers.checkAge (if actRes.code != null then actRes.code else "") age;
      argErr =
        if actRes.spec != null then
          parsers.checkArgument {
            inherit (actRes) code spec modifiers;
            inherit argument;
          }
        else
          null;

      fieldErrors =
        map (e: "${prefix}${e}") actRes.errors
        ++ optional (pathErr != null) "${prefix}${pathErr}"
        ++ optional (modeErr != null) "${prefix}${modeErr}"
        ++ optional (userErr != null) "${prefix}${userErr}"
        ++ optional (groupErr != null) "${prefix}${groupErr}"
        ++ optional (ageErr != null) "${prefix}${ageErr}"
        ++ optional (argErr != null) "${prefix}${argErr}";

      normField = v: if v == null || v == "-" then null else v;

      parsed =
        if fieldErrors == [ ] then
          {
            inherit (actRes) code modifiers;
            inherit path comment;
            mode = normField mode;
            user = normField user;
            group = normField group;
            age = normField age;
            argument = normField argument;
          }
        else
          null;

      sem =
        if parsed != null then
          checks.checkRuleSemantics prefix parsed
        else
          {
            errors = [ ];
            warnings = [ ];
          };

      allErrors = fieldErrors ++ sem.errors;
      line = if allErrors == [ ] && parsed != null then renderRuleLine parsed else null;
    in
    {
      rule = if allErrors == [ ] then parsed else null;
      inherit line comment;
      errors = allErrors;
      warnings = sem.warnings;
    };

  # Validate a single raw `tmpfiles.d` rule string.
  validateRuleStringWithPrefix =
    prefix: rawStr:
    if !isString rawStr then
      {
        rule = null;
        line = null;
        comment = [ ];
        errors = [ "${prefix}expected a string rule, got ${typeOf rawStr}" ];
        warnings = [ ];
      }
    else
      let
        parsed = parsers.parseLine rawStr;
      in
      if parsed.error != null then
        {
          rule = null;
          line = null;
          comment = [ ];
          errors = [ "${prefix}${parsed.error}" ];
          warnings = [ ];
        }
      else if parsed.kind == "blank" || parsed.kind == "comment" then
        {
          rule = null;
          line = rawStr;
          comment = [ ];
          errors = [ ];
          warnings = [ ];
        }
      else
        validateNormalized prefix {
          inherit (parsed)
            action
            path
            mode
            user
            group
            age
            argument
            ;
        };

  # Validate a single structured rule attrset or raw rule string.
  validateRuleWithPrefix =
    prefix: rawRule:
    if isString rawRule then
      validateRuleStringWithPrefix prefix rawRule
    else if isPlainAttrs rawRule then
      let
        unknownFields = filter (k: !elem k validRuleFields) (attrNames rawRule);
        unknownErrors = map (
          f:
          "${prefix}unknown rule field `${f}` (allowed: ${str.oneOf validRuleFields})${str.didYouMean validRuleFields f}"
        ) unknownFields;

        rawComment = rawRule.comment or null;
        commentRes =
          if rawComment == null then
            {
              lines = [ ];
              errors = [ ];
            }
          else if isString rawComment then
            {
              lines = lib.splitString "\n" rawComment;
              errors = [ ];
            }
          else if isList rawComment && lib.all isString rawComment then
            {
              lines = concatMap (lib.splitString "\n") rawComment;
              errors = [ ];
            }
          else
            {
              lines = [ ];
              errors = [ "${prefix}`comment` must be a string, list of strings, or null" ];
            };

        typeMissing = !(rawRule ? type) || !isString rawRule.type;
        typeErr = optional typeMissing "${prefix}missing required string field `type`";

        pathEnc =
          if !(rawRule ? path) then
            {
              value = null;
              error = "missing required field `path`";
            }
          else
            encodeScalar "path" rawRule.path;
        pathEncErr = optional (pathEnc.error != null) "${prefix}${pathEnc.error}";

        modeEnc = encodeScalar "mode" (rawRule.mode or null);
        userEnc = encodeScalar "user" (rawRule.user or null);
        groupEnc = encodeScalar "group" (rawRule.group or null);
        ageEnc = encodeScalar "age" (rawRule.age or null);
        argEnc = encodeScalar "argument" (rawRule.argument or null);

        scalarErrors =
          optional (modeEnc.error != null) "${prefix}${modeEnc.error}"
          ++ optional (userEnc.error != null) "${prefix}${userEnc.error}"
          ++ optional (groupEnc.error != null) "${prefix}${groupEnc.error}"
          ++ optional (ageEnc.error != null) "${prefix}${ageEnc.error}"
          ++ optional (argEnc.error != null) "${prefix}${argEnc.error}";

        modFieldResults = map (
          fname:
          let
            v = rawRule.${fname} or false;
          in
          if !isBool v then
            {
              error = "${prefix}`${fname}` must be a boolean (got ${typeOf v})";
              mod = null;
            }
          else
            {
              error = null;
              mod = if v then schema.modifierFields.${fname} else null;
            }
        ) modifierFieldNames;

        modFieldErrors = filter (e: e != null) (map (r: r.error) modFieldResults);
        extraMods = filter (m: m != null) (map (r: r.mod) modFieldResults);

        structErrors =
          unknownErrors ++ commentRes.errors ++ typeErr ++ pathEncErr ++ scalarErrors ++ modFieldErrors;
      in
      if structErrors != [ ] then
        {
          rule = null;
          line = null;
          comment = commentRes.lines;
          errors = structErrors;
          warnings = [ ];
        }
      else
        validateNormalized prefix {
          action = rawRule.type;
          inherit extraMods;
          path = pathEnc.value;
          mode = modeEnc.value;
          user = userEnc.value;
          group = groupEnc.value;
          age = ageEnc.value;
          argument = argEnc.value;
          comment = commentRes.lines;
        }
    else
      {
        rule = null;
        line = null;
        comment = [ ];
        errors = [
          "${prefix}rule must be a structured attribute set or a string (got ${typeOf rawRule})"
        ];
        warnings = [ ];
      };

  validateRule = validateRuleWithPrefix "";
  validateRuleString = validateRuleStringWithPrefix "";

  checkRules' =
    rawRules:
    if !isList rawRules then
      {
        problems = [
          {
            scope = "rules";
            message = "rules must be a list";
          }
        ];
        errors = [ "rules must be a list" ];
        warnings = [ ];
        lines = [ ];
        text = "";
      }
    else
      let
        ruleResults = imap1 (idx: r: validateRuleWithPrefix "rule #${toString idx}: " r) rawRules;

        itemProblems = concatMap (
          r:
          map (m: {
            scope = "rules";
            message = m;
          }) r.errors
        ) ruleResults;

        itemWarnings = concatMap (r: r.warnings) ruleResults;
        validRules = filter (r: r != null) (map (r: r.rule) ruleResults);

        wholeRes = checks.checkWhole validRules;
        wholeProblems = map (m: {
          scope = "whole";
          message = m;
        }) wholeRes.errors;

        problems = itemProblems ++ optionals (itemProblems == [ ]) wholeProblems;
        errors = map (p: p.message) problems;
        warnings = itemWarnings ++ optionals (itemProblems == [ ]) wholeRes.warnings;

        lines = filter (l: l != null) (map (r: r.line) ruleResults);
        text = concatMapStrings renderRuleWithComments ruleResults;
      in
      {
        inherit
          problems
          errors
          warnings
          lines
          text
          ;
      };

  report =
    errors:
    "typed-tmpfiles.nix: invalid tmpfiles rules (systemd ${version}):\n"
    + concatMapStrings (e: "  - ${e}\n") errors;

  mkRules =
    rawRules:
    let
      r = checkRules' rawRules;
      warned = lib.foldr (w: lib.warn "typed-tmpfiles.nix: ${w}");
    in
    if r.errors != [ ] then
      throw (report r.errors)
    else
      warned {
        rules = rawRules;
        inherit (r) lines text warnings;
      } r.warnings;

  rulesModule = import ./modules.nix {
    inherit checkRules' version;
    tmpfilesLib = public;
  };

  evalRules =
    {
      modules,
      specialArgs ? { },
    }:
    let
      eval = lib.evalModules {
        inherit specialArgs;
        modules = [ rulesModule ] ++ modules;
      };
    in
    {
      inherit (eval) config options;
      inherit (eval.config.result)
        rules
        lines
        text
        warnings
        ;
    };

  public = {
    inherit
      version
      supportedVersions
      validateRule
      validateRuleString
      mkRules
      evalRules
      ;

    forVersion =
      v:
      import ./. {
        inherit lib;
        version = v;
      };

    # Validate rules without throwing: { problems, errors, warnings, lines, text }.
    checkRules = checkRules';

    schema = {
      inherit (schema)
        version
        source
        modifiers
        modifierFields
        chattrFlags
        ageByFlags
        pathSpecifiers
        specifiers
        types
        ;
    };

    module = rulesModule;

    buildConfig =
      {
        pkgs,
        modules ? [ ],
        rules ? null,
        specialArgs ? { },
        systemd ? pkgs.systemd,
        verify ? true,
        fileName ? "99-typed-tmpfiles.conf",
        name ? "tmpfiles-config",
      }:
      let
        evaluated =
          if rules != null then
            mkRules rules
          else
            evalRules {
              inherit specialArgs;
              modules = [ { _module.args.pkgs = lib.mkDefault pkgs; } ] ++ modules;
            };
      in
      import ./build.nix { inherit lib; } {
        inherit
          pkgs
          systemd
          verify
          fileName
          name
          ;
        inherit (evaluated) text;
        passthru = evaluated;
      };

    internal = {
      inherit
        schema
        parsers
        checks
        report
        checkRules'
        formatPath
        renderRuleLine
        ;
      buildFile = import ./build.nix { inherit lib; };
    };
  };
in
public
