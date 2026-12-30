# Public library for typed-valkey.nix.
{
  lib,
  # Valkey major.minor version to validate against (e.g. "9.2"). Defaults to
  # the newest shipped schema; `buildConfig` derives it from the `valkey`
  # package when omitted.
  version ? null,
}@args:
let
  loadSchema = import ./schema.nix { inherit lib; };
  str = import ../../lib/strings.nix { inherit lib; };

  supportedVersions = (loadSchema (lib.last (loadSchema "9.2").versions)).versions;
  newestVersion = lib.last supportedVersions;
  version = if args.version or null == null then newestVersion else toString args.version;

  schema = loadSchema version;
  checks = import ./checks.nix { inherit lib schema; };

  inherit (builtins)
    attrNames
    elem
    elemAt
    filter
    foldl'
    isAttrs
    isBool
    isFloat
    isInt
    isList
    isPath
    isString
    length
    match
    replaceStrings
    typeOf
    ;
  inherit (lib)
    concatMap
    concatMapStrings
    concatStringsSep
    hasInfix
    optional
    optionals
    sort
    stringToCharacters
    toLower
    ;

  # Extract major.minor (e.g. "9.2") from a Valkey/Redis package version like "9.2.2".
  parseValkeyVersion =
    pkgVersion:
    let
      m = match "([0-9]+\\.[0-9]+).*" (toString pkgVersion);
    in
    if m == null then
      throw "typed-valkey.nix: cannot parse Valkey version from `${toString pkgVersion}`"
    else
      elemAt m 0;

  # Pick the exact matching schema version, or the newest schema <= target.
  resolveSchemaVersion =
    v:
    let
      vs = toString v;
    in
    if elem vs supportedVersions then
      vs
    else
      let
        olderOrEq = filter (sv: !lib.versionOlder vs sv) supportedVersions;
      in
      if olderOrEq != [ ] then
        lib.last olderOrEq
      else
        throw "typed-valkey.nix: Valkey ${vs} is older than the earliest supported schema (${lib.head supportedVersions})";

  # --- Quoting & quote-balance helpers for valkey.conf ----------------------

  # Quote a single-argument value when empty or containing characters that
  # `sdssplitargs()` would split or interpret.
  quoteValkeyArg =
    s:
    if s == "" then
      ''""''
    else if str.matches ".*[ \t\"'\\\\].*" s || lib.hasPrefix "#" s then
      ''"${replaceStrings [ "\\" ''"'' ] [ "\\\\" ''\"'' ] s}"''
    else
      s;

  # Check that quotes in a multi-arg raw string are balanced so `sdssplitargs()`
  # will not reject the line with "Unbalanced quotes in configuration line".
  hasBalancedQuotes =
    s:
    let
      step =
        st: ch:
        if st.escaped then
          st // { escaped = false; }
        else if st.quote == "\"" && ch == "\\" then
          st // { escaped = true; }
        else if st.quote == null && (ch == "\"" || ch == "'") then
          st // { quote = ch; }
        else if st.quote == ch then
          st // { quote = null; }
        else
          st;
      final = foldl' step {
        quote = null;
        escaped = false;
      } (stringToCharacters s);
    in
    final.quote == null && !final.escaped;

  # --- Value encoding -------------------------------------------------------

  ok =
    {
      rawValues,
      renderedLines,
      nixosValue,
    }:
    {
      inherit rawValues renderedLines nixosValue;
      error = null;
    };

  bad = error: {
    rawValues = [ ];
    renderedLines = [ ];
    nixosValue = null;
    inherit error;
  };

  checkSingleLine =
    s:
    let
      l = str.singleLine s;
    in
    if l.error != null then "`${str.show s}`: ${l.error}" else null;

  # Encode a single scalar (bool/int/float/string/path) to a string for a
  # directive value.
  scalarToString =
    v:
    if isBool v then
      {
        value = if v then "yes" else "no";
        error = null;
      }
    else if isInt v || isFloat v then
      {
        value = toString v;
        error = null;
      }
    else if isString v then
      let
        err = checkSingleLine v;
      in
      if err != null then
        {
          value = null;
          error = err;
        }
      else
        {
          value = v;
          error = null;
        }
    else if isPath v || (isAttrs v && v ? outPath) then
      let
        s = "${v}";
        err = checkSingleLine s;
      in
      if err != null then
        {
          value = null;
          error = err;
        }
      else
        {
          value = s;
          error = null;
        }
    else
      {
        value = null;
        error = "cannot represent a Nix ${if isAttrs v then "attribute set" else typeOf v} here";
      };

  # Format a single line for a directive value (multi_arg vs single-arg).
  renderLineValue =
    isMultiArg: raw:
    if isMultiArg then
      if raw == "" || raw == ''""'' || raw == "''" then ''""'' else raw
    else
      quoteValkeyArg raw;

  encodeValue =
    spec: v:
    let
      isMulti = spec.multi or false;
      isMultiArg = spec.multi_arg or false;
    in
    # Special case: `save = [ ]` or `save = [ [ 900 1 ] [ 300 10 ] ]` or `save = [ "900 1" "300 10" ]`
    if spec.type == "save" && isList v then
      if v == [ ] then
        ok {
          rawValues = [ "" ];
          renderedLines = [ ''""'' ];
          nixosValue = ''""'';
        }
      else
        let
          encodeItem =
            item:
            if isList item then
              if length item == 2 && isInt (elemAt item 0) && isInt (elemAt item 1) then
                {
                  value = "${toString (elemAt item 0)} ${toString (elemAt item 1)}";
                  error = null;
                }
              else
                {
                  value = null;
                  error = "list element in `save` must be a string (`\"900 1\"`) or `[ seconds changes ]` int pair";
                }
            else if isString item then
              let
                err = checkSingleLine item;
              in
              if err != null then
                {
                  value = null;
                  error = err;
                }
              else if !hasBalancedQuotes item then
                {
                  value = null;
                  error = "`${str.show item}`: unbalanced quotes";
                }
              else
                {
                  value = item;
                  error = null;
                }
            else
              {
                value = null;
                error = "list elements in `save` must be strings or `[ seconds changes ]` pairs";
              };
          encoded = map encodeItem v;
          errs = filter (x: x.error != null) encoded;
        in
        if errs != [ ] then
          bad (lib.head errs).error
        else
          let
            raws = map (x: x.value) encoded;
            lines = map (renderLineValue true) raws;
          in
          ok {
            rawValues = raws;
            renderedLines = lines;
            nixosValue = lines;
          }
    # Multi-line directives (`client-output-buffer-limit`, `rename-command`, `include`, `loadmodule`, `user`, `role`)
    else if isMulti && isList v then
      let
        encoded = map (
          item:
          let
            r = scalarToString item;
          in
          if r.error != null then
            r
          else if isMultiArg && !hasBalancedQuotes r.value then
            {
              value = null;
              error = "`${str.show r.value}`: unbalanced quotes";
            }
          else
            r
        ) v;
        errs = filter (x: x.error != null) encoded;
      in
      if errs != [ ] then
        bad (lib.head errs).error
      else
        let
          raws = map (x: x.value) encoded;
          lines = map (renderLineValue isMultiArg) raws;
        in
        ok {
          rawValues = raws;
          renderedLines = lines;
          nixosValue = lines;
        }
    # Single-line multi-arg directives passed as a Nix list (`bind`, `oom-score-adj-values`, `percentiles`, `enum_multi`, `replicaof`)
    else if isMultiArg && isList v then
      if v == [ ] then
        ok {
          rawValues = [ "" ];
          renderedLines = [ ''""'' ];
          nixosValue = ''""'';
        }
      else
        let
          encoded = map scalarToString v;
          errs = filter (x: x.error != null) encoded;
        in
        if errs != [ ] then
          bad (lib.head errs).error
        else
          let
            toks = map (x: x.value) encoded;
            joined = concatStringsSep " " toks;
          in
          if !hasBalancedQuotes joined then
            bad "`${str.show joined}`: unbalanced quotes"
          else
            ok {
              rawValues = [ joined ];
              renderedLines = [ (renderLineValue true joined) ];
              nixosValue = renderLineValue true joined;
            }
    # Reject lists for single-value directives
    else if isList v then
      bad "takes a single value, not a list"
    # Scalar value
    else
      let
        r = scalarToString v;
      in
      if r.error != null then
        bad r.error
      else if isMultiArg && !hasBalancedQuotes r.value then
        bad "`${str.show r.value}`: unbalanced quotes"
      else
        let
          rendered = renderLineValue isMultiArg r.value;
          nixVal =
            if spec.type == "bool" then
              (if isBool v then v else toLower r.value == "yes")
            else if spec.type == "int" && isInt v then
              v
            else
              rendered;
        in
        ok {
          rawValues = [ r.value ];
          renderedLines = [ rendered ];
          nixosValue = nixVal;
        };

  # --- Directive validation -------------------------------------------------

  checkDirective =
    name: v:
    if v == null then
      {
        canonical =
          let
            r = schema.resolveDirective name;
          in
          if r == null then toLower name else r.canonical;
        rawValues = [ ];
        renderedLines = [ ];
        nixosValue = null;
        errors = [ ];
        warnings = [ ];
      }
    else
      let
        resolved = schema.resolveDirective name;
      in
      if resolved == null then
        {
          canonical = name;
          rawValues = [ ];
          renderedLines = [ ];
          nixosValue = null;
          errors = [ "unknown directive${str.didYouMean schema.allNames name}" ];
          warnings = [ ];
        }
      else
        let
          p = schema.parsers.types.${resolved.type};
          enc = encodeValue resolved v;
          prefix = s: m: if s == "" then m else "`${str.show s}`: ${m}";

          valErrors =
            if enc.error != null then
              [ enc.error ]
            else
              concatMap (
                raw:
                let
                  e = p.check resolved raw;
                in
                optional (e != null) (prefix raw e)
              ) enc.rawValues;

          valWarnings =
            if enc.error != null then
              [ ]
            else
              concatMap (
                raw:
                let
                  w = p.warn resolved raw;
                in
                optional (w != null) (prefix raw w)
              ) enc.rawValues;

          aliasWarnings = optional (
            resolved.isAlias && hasInfix "slave" resolved.aliasName
          ) "deprecated alias `${resolved.aliasName}`; use `${resolved.canonical}` instead";

          depWarnings = optional resolved.isDeprecated "deprecated no-op directive `${resolved.canonical}`; ignored by Valkey ${version}";
        in
        {
          canonical = resolved.canonical;
          rawValues = if enc.error == null then enc.rawValues else [ ];
          renderedLines = if enc.error == null then enc.renderedLines else [ ];
          nixosValue = if enc.error == null then enc.nixosValue else null;
          errors = valErrors;
          warnings = aliasWarnings ++ depWarnings ++ valWarnings;
        };

  # --- Whole config check & rendering ---------------------------------------

  normalizeInput =
    cfg: if isAttrs cfg && cfg ? settings && isAttrs cfg.settings then cfg.settings else cfg;

  checkConfig' =
    rawCfg:
    let
      attrs = normalizeInput rawCfg;
    in
    if !isAttrs attrs then
      {
        problems = [
          {
            scope = "settings";
            path = [ ];
            message = "settings must be an attribute set";
          }
        ];
        errors = [ "settings must be an attribute set" ];
        warnings = [ ];
        text = "";
        nixosSettings = { };
      }
    else
      let
        rawNames = attrNames attrs;
        checked = map (
          rawName:
          let
            r = checkDirective rawName attrs.${rawName};
          in
          r // { inherit rawName; }
        ) rawNames;

        # Detect case-insensitive or alias collisions (e.g. `port` + `Port`, or `replicaof` + `slaveof`).
        collisionCheck =
          foldl'
            (
              st: item:
              let
                k = toLower item.canonical;
              in
              if attrs.${item.rawName} == null then
                st
              else if st.seen ? ${k} then
                st
                // {
                  problems = st.problems ++ [
                    {
                      scope = "settings";
                      path = [ item.rawName ];
                      message = "${item.rawName}: duplicates `${st.seen.${k}}` (both resolve to `${item.canonical}`)";
                    }
                  ];
                }
              else
                st
                // {
                  seen = st.seen // {
                    ${k} = item.rawName;
                  };
                }
            )
            {
              seen = { };
              problems = [ ];
            }
            checked;

        dirProblems = concatMap (
          item:
          map (m: {
            scope = "settings";
            path = [ item.rawName ];
            message = "${item.canonical}: ${m}";
          }) item.errors
        ) checked;

        dirWarnings = concatMap (item: map (m: "${item.canonical}: ${m}") item.warnings) checked;

        activeEntries = sort (a: b: a.canonical < b.canonical) (filter (e: e.renderedLines != [ ]) checked);

        byCanonical = builtins.listToAttrs (
          map (e: {
            name = e.canonical;
            value = if length e.rawValues == 1 then elemAt e.rawValues 0 else e.rawValues;
          }) activeEntries
        );

        nixosSettings = builtins.listToAttrs (
          map (e: {
            name = e.canonical;
            value = e.nixosValue;
          }) activeEntries
        );

        itemProblems = collisionCheck.problems ++ dirProblems;

        wholeRes = checks.checkWhole {
          settings = byCanonical;
        };

        wholeProblems = map (m: {
          scope = "whole";
          path = [ ];
          message = m;
        }) wholeRes.errors;

        problems = itemProblems ++ optionals (itemProblems == [ ]) wholeProblems;
        errors = map (p: p.message) problems;
        warnings = dirWarnings ++ optionals (itemProblems == [ ]) wholeRes.warnings;

        text = concatMapStrings (
          e: concatMapStrings (line: "${e.canonical} ${line}\n") e.renderedLines
        ) activeEntries;
      in
      {
        inherit
          problems
          errors
          warnings
          text
          nixosSettings
          ;
      };

  report =
    errors:
    "typed-valkey.nix: invalid Valkey configuration (checked against Valkey ${version}):\n"
    + concatMapStrings (e: "  - ${e}\n") errors;

  mkConfig =
    rawCfg:
    let
      settings = normalizeInput rawCfg;
      r = checkConfig' settings;
      warned = lib.foldr (w: lib.warn "typed-valkey.nix: ${w}");
    in
    if r.errors != [ ] then
      throw (report r.errors)
    else
      warned {
        inherit settings;
        inherit (r) text nixosSettings;
      } r.warnings;

  configModule = import ./modules.nix {
    inherit checkConfig' version;
    valkeyLib = public;
  };

  evalConfig =
    {
      modules,
      specialArgs ? { },
    }:
    let
      eval = lib.evalModules {
        inherit specialArgs;
        modules = [ configModule ] ++ modules;
      };
    in
    {
      inherit (eval) config options;
      inherit (eval.config.result)
        text
        settings
        nixosSettings
        ;
    };

  public = {
    inherit
      version
      supportedVersions
      checkDirective
      mkConfig
      evalConfig
      ;

    # The same library, validating against another Valkey major.minor version.
    forVersion =
      v:
      import ./. {
        inherit lib;
        version = toString v;
      };

    # The same library, deriving the schema version from a Valkey/Redis package.
    forValkey =
      pkg:
      import ./. {
        inherit lib;
        version = resolveSchemaVersion (parseValkeyVersion pkg.version);
      };

    # Validate a config without throwing: { errors, warnings, problems, text, nixosSettings }.
    checkConfig = checkConfig';

    # Schema metadata for introspection.
    schema = {
      inherit (schema)
        version
        valkeyVersion
        directives
        aliases
        deprecated
        missing
        ;
    };

    # NixOS-style module declaring `settings`, `assertions`, `warnings`.
    module = configModule;

    # Build a derivation containing `valkey.conf`, optionally verified at build
    # time against real `valkey-server`.
    buildConfig =
      {
        pkgs,
        modules ? [ ],
        config ? null,
        specialArgs ? { },
        valkey ? pkgs.valkey,
        verify ? true,
        name ? "valkey.conf",
      }:
      let
        self = if args.version or null == null then public.forValkey valkey else public;
        evaluated =
          if config != null then
            self.mkConfig config
          else
            self.evalConfig {
              inherit specialArgs;
              modules = [ { _module.args.pkgs = lib.mkDefault pkgs; } ] ++ modules;
            };
      in
      import ./build.nix { inherit lib; } {
        inherit
          pkgs
          valkey
          verify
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
        checkConfig'
        parseValkeyVersion
        resolveSchemaVersion
        ;
    };
  };
in
public
