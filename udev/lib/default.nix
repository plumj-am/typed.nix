# Public library for typed-udev.nix. See README.md for usage and examples.
{ lib }:
let
  schema = import ./schema.nix { inherit lib; };
  str = import ./strings.nix { inherit lib; };
  checks = import ./checks.nix { inherit lib schema; };

  inherit (builtins)
    attrNames
    elem
    elemAt
    filter
    isAttrs
    isBool
    isInt
    isList
    isPath
    isString
    match
    typeOf
    ;
  inherit (lib)
    concatLists
    concatMap
    concatMapStrings
    concatStringsSep
    imap1
    optional
    optionals
    sort
    ;

  validOps = [
    "=="
    "!="
    "="
    "+="
    "-="
    ":="
  ];

  validRuleFields = [
    "comment"
    "match"
    "notMatch"
    "set"
    "add"
    "remove"
    "final"
    "clauses"
  ];

  isPlainAttrs = v: isAttrs v && !(v ? outPath);

  encodeScalar =
    v:
    if isString v then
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
        error = "cannot represent a Nix ${if isBool v then "bool" else typeOf v} as a udev value";
      };

  # Split optional inline `KEY{attr}` syntax into `{ key, attr }`.
  splitKeyAttr =
    rawKey: explicitAttr:
    if explicitAttr != null then
      {
        key = rawKey;
        attr = explicitAttr;
      }
    else
      let
        m = match "([A-Za-z0-9_]+)[{](.*)[}]" rawKey;
      in
      if m != null then
        {
          key = elemAt m 0;
          attr = elemAt m 1;
        }
      else
        {
          key = rawKey;
          attr = null;
        };

  # Expand a shorthand group (e.g. `match = { KERNEL = "hidraw*"; ATTRS.idVendor = "4653"; }`)
  # into a list of raw clause descriptors.
  expandGroup =
    op: groupAttrs:
    let
      rawKeys = sort (
        a: b:
        # Keep GOTO last within `set` so assignments precede jump.
        if a == "GOTO" && b != "GOTO" then
          false
        else if b == "GOTO" && a != "GOTO" then
          true
        else
          a < b
      ) (attrNames groupAttrs);

      expandEntry =
        rawKey:
        let
          v = groupAttrs.${rawKey};
        in
        if v == null then
          [ ]
        else if isPlainAttrs v then
          concatMap (
            attrName:
            let
              av = v.${attrName};
            in
            if av == null then
              [ ]
            else if isList av then
              map (item: {
                key = rawKey;
                attr = attrName;
                inherit op;
                value = item;
              }) av
            else
              [
                {
                  key = rawKey;
                  attr = attrName;
                  inherit op;
                  value = av;
                }
              ]
          ) (sort (a: b: a < b) (attrNames v))
        else if isList v then
          map (item: {
            key = rawKey;
            attr = null;
            inherit op;
            value = item;
          }) v
        else
          [
            {
              key = rawKey;
              attr = null;
              inherit op;
              value = v;
            }
          ];
    in
    concatMap expandEntry rawKeys;

  # Validate a single clause descriptor `{ key, attr?, op, value }`.
  checkClause =
    rulePrefix: rawClause:
    if !isAttrs rawClause then
      {
        clause = null;
        errors = [ "${rulePrefix}clause must be an attribute set `{ key, op, value, attr? }`" ];
        warnings = [ ];
      }
    else if !(rawClause ? key) || !isString rawClause.key then
      {
        clause = null;
        errors = [ "${rulePrefix}clause missing string `key`" ];
        warnings = [ ];
      }
    else if !(rawClause ? op) || !isString rawClause.op then
      {
        clause = null;
        errors = [ "${rulePrefix}${rawClause.key}: clause missing string `op`" ];
        warnings = [ ];
      }
    else if !(rawClause ? value) then
      {
        clause = null;
        errors = [ "${rulePrefix}${rawClause.key}: clause missing `value`" ];
        warnings = [ ];
      }
    else
      let
        rawAttr = rawClause.attr or null;
        attrTypeErr = optional (
          rawAttr != null && !isString rawAttr
        ) "${rulePrefix}${rawClause.key}: `attr` must be a string or null";

        split = splitKeyAttr rawClause.key (if isString rawAttr then rawAttr else null);
        inherit (split) key attr;
        inherit (rawClause) op;

        # Check key existence.
        knownKeys = attrNames schema.keys;
      in
      if attrTypeErr != [ ] then
        {
          clause = null;
          errors = attrTypeErr;
          warnings = [ ];
        }
      else if schema.removedKeys ? ${key} then
        {
          clause = null;
          errors = [ "${rulePrefix}${key}: ${schema.removedKeys.${key}}" ];
          warnings = [ ];
        }
      else if !(schema.keys ? ${key}) then
        {
          clause = null;
          errors = [
            "${rulePrefix}unknown udev key `${str.show key}`${str.didYouMean knownKeys key}"
          ];
          warnings = [ ];
        }
      else
        let
          spec = schema.keys.${key};
          opErrors =
            if !elem op validOps then
              [
                "${rulePrefix}${key}: invalid operator `${str.show op}` (expected one of: ${str.oneOf validOps})"
              ]
            else if !elem op spec.operators then
              [
                "${rulePrefix}${key}: operator `${op}` is not allowed for ${key} (allowed: ${str.oneOf spec.operators})"
              ]
            else
              [ ];

          attrPresenceErrors =
            if spec.attr == "required" && attr == null then
              [ "${rulePrefix}${key}: requires a `{attribute}` argument (e.g. `${key}{...}`)" ]
            else if spec.attr == "forbidden" && attr != null then
              [ "${rulePrefix}${key}: does not take a `{attribute}` argument (got `{${str.show attr}}`)" ]
            else
              [ ];

          attrLineRes =
            if attr != null then
              str.singleLine attr
            else
              {
                value = null;
                error = null;
              };
          attrLineErrors = optional (
            attrLineRes.error != null
          ) "${rulePrefix}${key}{...}: attribute ${attrLineRes.error}";

          attrParseErrors =
            if attr != null && attrPresenceErrors == [ ] && attrLineErrors == [ ] && spec ? attrParser then
              let
                p = schema.attrParsers.${spec.attrParser};
                e = p.check attr;
              in
              optional (e != null) "${rulePrefix}${key}{${str.show attr}}: ${e}"
            else
              [ ];

          valEnc = encodeScalar rawClause.value;
          valLineRes =
            if valEnc.error == null then
              str.singleLine valEnc.value
            else
              {
                value = null;
                error = null;
              };
          valEncErrors =
            optional (valEnc.error != null) "${rulePrefix}${key}: ${valEnc.error}"
            ++ optional (
              valLineRes.error != null
            ) "${rulePrefix}${key}: value `${str.show valEnc.value}` ${valLineRes.error}";

          valParser = schema.valueParsers.${spec.valueParser};
          valParseErrors =
            if valEncErrors == [ ] && attrPresenceErrors == [ ] && attrParseErrors == [ ] then
              let
                e = valParser.check {
                  inherit attr;
                  value = valEnc.value;
                };
              in
              optional (e != null) "${rulePrefix}${key}${if attr != null then "{${attr}}" else ""}: ${e}"
            else
              [ ];

          valWarnings =
            if valEncErrors == [ ] && attrPresenceErrors == [ ] && attrParseErrors == [ ] then
              let
                w = valParser.warn {
                  inherit attr;
                  value = valEnc.value;
                };
              in
              optional (w != null) "${rulePrefix}${key}: ${w}"
            else
              [ ];

          allErrors =
            opErrors
            ++ attrPresenceErrors
            ++ attrLineErrors
            ++ attrParseErrors
            ++ valEncErrors
            ++ valParseErrors;
        in
        {
          clause =
            if allErrors == [ ] then
              {
                inherit key attr op;
                value = valEnc.value;
              }
            else
              null;
          errors = allErrors;
          warnings = valWarnings;
        };

  # Normalize and validate a single rule (either a list of clauses or a structured record).
  checkRule =
    idx: rawRule:
    let
      prefix = "rule #${toString idx}: ";
    in
    if isList rawRule then
      let
        checked = map (checkClause prefix) rawRule;
      in
      {
        comment = [ ];
        clauses = filter (c: c != null) (map (r: r.clause) checked);
        errors = concatMap (r: r.errors) checked;
        warnings = concatMap (r: r.warnings) checked;
      }
    else if isPlainAttrs rawRule then
      let
        unknownFields = filter (k: !elem k validRuleFields) (attrNames rawRule);
        fieldErrors = map (
          f:
          "${prefix}unknown rule field `${f}` (allowed: ${str.oneOf validRuleFields})${str.didYouMean validRuleFields f}"
        ) unknownFields;

        # Validate comment field.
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

        groupDefs = [
          {
            field = "match";
            op = "==";
          }
          {
            field = "notMatch";
            op = "!=";
          }
          {
            field = "set";
            op = "=";
          }
          {
            field = "add";
            op = "+=";
          }
          {
            field = "remove";
            op = "-=";
          }
          {
            field = "final";
            op = ":=";
          }
        ];

        checkGroup =
          { field, op }:
          let
            v = rawRule.${field} or { };
          in
          if v == null then
            {
              clauses = [ ];
              errors = [ ];
            }
          else if !isPlainAttrs v then
            {
              clauses = [ ];
              errors = [ "${prefix}`${field}` must be an attribute set" ];
            }
          else
            {
              clauses = expandGroup op v;
              errors = [ ];
            };

        gMatch = checkGroup (elemAt groupDefs 0);
        gNotMatch = checkGroup (elemAt groupDefs 1);
        gSet = checkGroup (elemAt groupDefs 2);
        gAdd = checkGroup (elemAt groupDefs 3);
        gRemove = checkGroup (elemAt groupDefs 4);
        gFinal = checkGroup (elemAt groupDefs 5);

        rawExplicit = rawRule.clauses or [ ];
        explicitRes =
          if rawExplicit == null then
            {
              clauses = [ ];
              errors = [ ];
            }
          else if !isList rawExplicit then
            {
              clauses = [ ];
              errors = [ "${prefix}`clauses` must be a list" ];
            }
          else
            {
              clauses = rawExplicit;
              errors = [ ];
            };

        structErrors =
          fieldErrors
          ++ commentRes.errors
          ++ gMatch.errors
          ++ gNotMatch.errors
          ++ explicitRes.errors
          ++ gSet.errors
          ++ gAdd.errors
          ++ gRemove.errors
          ++ gFinal.errors;

        allRawClauses =
          gMatch.clauses
          ++ gNotMatch.clauses
          ++ explicitRes.clauses
          ++ gSet.clauses
          ++ gAdd.clauses
          ++ gRemove.clauses
          ++ gFinal.clauses;

        checked = map (checkClause prefix) allRawClauses;
      in
      {
        comment = commentRes.lines;
        clauses = filter (c: c != null) (map (r: r.clause) checked);
        errors = structErrors ++ concatMap (r: r.errors) checked;
        warnings = concatMap (r: r.warnings) checked;
      }
    else
      {
        comment = [ ];
        clauses = [ ];
        errors = [
          "${prefix}rule must be a structured attribute set or a list of clauses (got ${typeOf rawRule})"
        ];
        warnings = [ ];
      };

  renderClause =
    c: "${c.key}${if c.attr != null then "{${c.attr}}" else ""}${c.op}\"${str.escapeValue c.value}\"";

  renderRule =
    r:
    let
      commentText = concatMapStrings (line: if line == "" then "#\n" else "# ${line}\n") r.comment;
      clauseLine =
        if r.clauses == [ ] then "" else "${concatStringsSep ", " (map renderClause r.clauses)}\n";
    in
    commentText + clauseLine;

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
        text = "";
      }
    else
      let
        ruleResults = imap1 checkRule rawRules;
        clauseProblems = concatMap (
          r:
          map (m: {
            scope = "rules";
            message = m;
          }) r.errors
        ) ruleResults;
        clauseWarnings = concatMap (r: r.warnings) ruleResults;

        wholeRes = checks.checkWhole (map (r: r.clauses) ruleResults);
        wholeProblems = map (m: {
          scope = "whole";
          message = m;
        }) wholeRes.errors;

        problems = clauseProblems ++ optionals (clauseProblems == [ ]) wholeProblems;
        errors = map (p: p.message) problems;
        warnings = clauseWarnings ++ optionals (clauseProblems == [ ]) wholeRes.warnings;
        text = concatMapStrings renderRule ruleResults;
      in
      {
        inherit
          problems
          errors
          warnings
          text
          ;
      };

  report =
    errors: "typed-udev.nix: invalid udev rules:\n" + concatMapStrings (e: "  - ${e}\n") errors;

  mkRules =
    rawRules:
    let
      r = checkRules' rawRules;
      warned = lib.foldr (w: lib.warn "typed-udev.nix: ${w}");
    in
    if r.errors != [ ] then
      throw (report r.errors)
    else
      warned {
        rules = rawRules;
        inherit (r) text warnings;
      } r.warnings;

  rulesModule = import ./modules.nix {
    inherit checkRules';
    udevLib = public;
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
      inherit (eval.config.result) rules text warnings;
    };

  public = {
    inherit
      mkRules
      evalRules
      ;

    # Validate rules without throwing: { problems, errors, warnings, text }.
    checkRules = checkRules';

    # Schema metadata for introspection.
    schema = {
      inherit (schema)
        schemaVersion
        verifiedWithSystemd
        keys
        removedKeys
        enums
        ;
    };

    # NixOS-style module declaring `rules`, `assertions`, `warnings`.
    module = rulesModule;

    # Build a derivation containing `etc/udev/rules.d/<fileName>`, verified
    # at build time with `udevadm verify --resolve-names=never --no-summary`.
    buildRules =
      {
        pkgs,
        modules ? [ ],
        rules ? null,
        specialArgs ? { },
        systemd ? pkgs.systemd,
        verify ? true,
        resolveNames ? "never",
        fileName ? "99-typed-udev.rules",
        name ? "udev-rules",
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
          resolveNames
          fileName
          name
          ;
        inherit (evaluated) text;
        passthru = evaluated;
      };

    # For tests.
    internal = {
      inherit
        schema
        report
        checkRules'
        ;
      buildFile = import ./build.nix { inherit lib; };
    };
  };
in
public
