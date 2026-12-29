# Public library for typed-postgres.nix.
{
  lib,
  # PostgreSQL major version to validate against (e.g. "17"). Defaults to the
  # newest shipped schema; `buildConfig` derives it from the `postgresql`
  # package when omitted.
  version ? null,
}@args:
let
  loadSchema = import ./schema.nix { inherit lib; };
  str = import ./strings.nix { inherit lib; };

  supportedVersions = (loadSchema "17").versions;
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
    match
    typeOf
    ;
  inherit (lib)
    concatMap
    concatMapStrings
    concatStringsSep
    imap0
    optional
    optionals
    sort
    toLower
    ;

  # Extract major version (e.g. "17") from a PostgreSQL package version like
  # "17.12" or "18.0-beta1".
  parsePostgresVersion =
    pkgVersion:
    let
      m = match "([0-9]+).*" (toString pkgVersion);
    in
    if m == null then
      throw "typed-postgres.nix: cannot parse PostgreSQL version from `${toString pkgVersion}`"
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
        throw "typed-postgres.nix: PostgreSQL ${vs} is older than the earliest supported schema (${lib.head supportedVersions})";

  # --- Value encoding for postgresql.conf -----------------------------------

  ok =
    {
      raw,
      rendered,
      nixosValue,
    }:
    {
      inherit raw rendered nixosValue;
      error = null;
    };

  bad = error: {
    raw = null;
    rendered = null;
    nixosValue = null;
    inherit error;
  };

  # String GUCs where a Nix list naturally joins with ",".
  commaListGucs = [
    "listen_addresses"
    "shared_preload_libraries"
    "local_preload_libraries"
    "session_preload_libraries"
    "log_destination"
    "search_path"
    "synchronous_standby_names"
    "synchronized_standby_slots"
    "createrole_self_grant"
    "temp_tablespaces"
    "oauth_validator_libraries"
  ];

  encodeGucValue =
    spec: v:
    if isBool v then
      let
        s = if v then "on" else "off";
      in
      ok {
        raw = s;
        rendered = s;
        nixosValue = v;
      }
    else if isInt v || isFloat v then
      let
        s = toString v;
      in
      ok {
        raw = s;
        rendered = s;
        nixosValue = v;
      }
    else if isString v then
      let
        l = str.singleLine v;
      in
      if l.error != null then
        bad "`${str.show v}`: ${l.error}"
      else
        ok {
          raw = v;
          rendered = str.pgQuote v;
          nixosValue = v;
        }
    else if isPath v || (isAttrs v && v ? outPath) then
      let
        s = "${v}";
        l = str.singleLine s;
      in
      if l.error != null then
        bad "`${str.show s}`: ${l.error}"
      else
        ok {
          raw = s;
          rendered = str.pgQuote s;
          nixosValue = s;
        }
    else if isList v then
      if !(elem spec.canonical commaListGucs) then
        bad "takes a single value, not a list"
      else
        let
          nonStrings = filter (x: !isString x) v;
        in
        if nonStrings != [ ] then
          bad "list elements must be strings"
        else
          let
            lineErrs = filter (x: (str.singleLine x).error != null) v;
          in
          if lineErrs != [ ] then
            bad "`${str.show (lib.head lineErrs)}`: ${(str.singleLine (lib.head lineErrs)).error}"
          else
            let
              joined = concatStringsSep "," v;
            in
            ok {
              raw = joined;
              rendered = str.pgQuote joined;
              nixosValue = joined;
            }
    else
      bad "cannot represent a Nix ${if isAttrs v then "attribute set" else typeOf v} here";

  # --- Directive validation -------------------------------------------------

  unknownDirectiveError =
    name:
    let
      intro = schema.introducedIn name;
      rem = schema.removedIn name;
    in
    if intro != null then
      "needs PostgreSQL ${intro} or later (validating against ${version})"
    else if rem != null then
      "was removed in PostgreSQL ${rem} (validating against ${version})"
    else
      "unknown parameter${str.didYouMean (attrNames schema.directives) name}";

  checkDirective =
    name: v:
    if v == null then
      {
        canonical =
          let
            r = schema.resolveDirective name;
          in
          if r == null then toLower name else r.canonical;
        raw = null;
        rendered = null;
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
          raw = null;
          rendered = null;
          nixosValue = null;
          errors = [ (unknownDirectiveError name) ];
          warnings = [ ];
        }
      else if (resolved.context or "") == "internal" then
        {
          canonical = resolved.canonical;
          raw = null;
          rendered = null;
          nixosValue = null;
          errors = [ "cannot be changed in postgresql.conf (context is `internal`)" ];
          warnings = [ ];
        }
      else
        let
          p = schema.parsers.gucTypes.${resolved.type};
          enc = encodeGucValue resolved v;
          prefix = s: m: if s == "" then m else "`${str.show s}`: ${m}";
          valueError =
            if enc.error != null then
              null
            else
              let
                e = p.check resolved enc.raw;
              in
              if e == null then null else prefix enc.raw e;
          valueWarning =
            if enc.error != null then
              null
            else
              let
                w = p.warn resolved enc.raw;
              in
              if w == null then null else prefix enc.raw w;
        in
        {
          canonical = resolved.canonical;
          raw = if enc.error == null then enc.raw else null;
          rendered = if enc.error == null then enc.rendered else null;
          nixosValue = if enc.error == null then enc.nixosValue else null;
          errors = optional (enc.error != null) enc.error ++ optional (valueError != null) valueError;
          warnings = optional (valueWarning != null) valueWarning;
        };

  checkHbaRule = schema.parsers.checkHbaRule;

  # --- Whole config check & rendering ---------------------------------------

  normalizeInput =
    cfg:
    if isAttrs cfg && (cfg ? settings || cfg ? hba) then
      {
        settings = cfg.settings or { };
        hba = cfg.hba or [ ];
      }
    else
      {
        settings = cfg;
        hba = [ ];
      };

  checkSettings =
    attrs:
    if !isAttrs attrs then
      {
        entries = [ ];
        byCanonical = { };
        nixosSettings = { };
        problems = [
          {
            scope = "settings";
            path = [ ];
            message = "settings must be an attribute set";
          }
        ];
        warnings = [ ];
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

        # Detect case-insensitive collisions (e.g. `Port` and `port`).
        collisionCheck =
          foldl'
            (
              st: item:
              let
                k = toLower item.canonical;
              in
              if st.seen ? ${k} then
                st
                // {
                  problems = st.problems ++ [
                    {
                      scope = "settings";
                      path = [ item.rawName ];
                      message = "${item.rawName}: duplicates `${st.seen.${k}}` (PostgreSQL parameter names are case-insensitive)";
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

        activeEntries = sort (a: b: a.canonical < b.canonical) (filter (e: e.rendered != null) checked);

        byCanonical = builtins.listToAttrs (
          map (e: {
            name = e.canonical;
            value = e.raw;
          }) activeEntries
        );

        nixosSettings = builtins.listToAttrs (
          map (e: {
            name = e.canonical;
            value = e.nixosValue;
          }) activeEntries
        );
      in
      {
        entries = activeEntries;
        inherit byCanonical nixosSettings;
        problems = collisionCheck.problems ++ dirProblems;
        warnings = dirWarnings;
      };

  checkHbaList =
    rules:
    if !isList rules then
      {
        lines = [ ];
        normalized = [ ];
        problems = [
          {
            scope = "hba";
            path = [ ];
            message = "hba must be a list of rule attribute sets";
          }
        ];
        warnings = [ ];
      }
    else
      let
        checked = imap0 (
          idx: rule:
          let
            r = checkHbaRule rule;
            prefix = "pg_hba rule #${toString (idx + 1)}: ";
          in
          {
            inherit (r) line normalized;
            problems = map (m: {
              scope = "hba";
              path = [ ];
              message = "${prefix}${m}";
            }) r.errors;
            warnings = map (m: "${prefix}${m}") r.warnings;
          }
        ) rules;
      in
      {
        lines = concatMap (r: optional (r.line != null) r.line) checked;
        normalized = concatMap (r: optional (r.normalized != null) r.normalized) checked;
        problems = concatMap (r: r.problems) checked;
        warnings = concatMap (r: r.warnings) checked;
      };

  checkConfig' =
    rawCfg:
    let
      cfg = normalizeInput rawCfg;
      settingsRes = checkSettings cfg.settings;
      hbaRes = checkHbaList cfg.hba;

      itemProblems = settingsRes.problems ++ hbaRes.problems;
      itemWarnings = settingsRes.warnings ++ hbaRes.warnings;

      wholeRes = checks.checkWhole {
        settings = settingsRes.byCanonical;
        hbaRules = hbaRes.normalized;
      };

      wholeProblems = map (m: {
        scope = "whole";
        path = [ ];
        message = m;
      }) wholeRes.errors;

      problems = itemProblems ++ optionals (itemProblems == [ ]) wholeProblems;
      errors = map (p: p.message) problems;
      warnings = itemWarnings ++ optionals (itemProblems == [ ]) wholeRes.warnings;

      confText = concatMapStrings (e: "${e.canonical} = ${e.rendered}\n") settingsRes.entries;
      hbaText = concatMapStrings (l: "${l}\n") hbaRes.lines;
    in
    {
      inherit
        problems
        errors
        warnings
        confText
        hbaText
        ;
      inherit (settingsRes) nixosSettings;
      text = confText;
    };

  report =
    errors:
    "typed-postgres.nix: invalid PostgreSQL configuration (checked against PostgreSQL ${version}):\n"
    + concatMapStrings (e: "  - ${e}\n") errors;

  mkConfig =
    rawCfg:
    let
      cfg = normalizeInput rawCfg;
      r = checkConfig' cfg;
      warned = lib.foldr (w: lib.warn "typed-postgres.nix: ${w}");
    in
    if r.errors != [ ] then
      throw (report r.errors)
    else
      warned {
        inherit (cfg) settings hba;
        inherit (r)
          text
          confText
          hbaText
          nixosSettings
          ;
      } r.warnings;

  configModule = import ./modules.nix {
    inherit checkConfig' version;
    postgresLib = public;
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
        confText
        hbaText
        settings
        hba
        nixosSettings
        ;
    };

  public = {
    inherit
      version
      supportedVersions
      checkDirective
      checkHbaRule
      mkConfig
      evalConfig
      ;

    # The same library, validating against another PostgreSQL major version.
    forVersion =
      v:
      import ./. {
        inherit lib;
        version = toString v;
      };

    # The same library, deriving the schema version from a PostgreSQL package.
    forPostgres =
      postgresql:
      import ./. {
        inherit lib;
        version = resolveSchemaVersion (parsePostgresVersion postgresql.version);
      };

    # Validate a config without throwing: { errors, warnings, problems, text, confText, hbaText }.
    checkConfig = checkConfig';

    # Schema metadata for introspection.
    schema = {
      inherit (schema)
        version
        directives
        missing
        ;
      inherit (schema.parsers) hbaTypes hbaMethods;
    };

    # NixOS-style module declaring `settings`, `hba`, `assertions`, `warnings`.
    module = configModule;

    # Build a derivation containing `postgresql.conf` and `pg_hba.conf`,
    # optionally verified at build time against real PostgreSQL.
    buildConfig =
      {
        pkgs,
        modules ? [ ],
        config ? null,
        specialArgs ? { },
        postgresql ? pkgs.postgresql_17,
        verify ? true,
        name ? "postgresql-config",
      }:
      let
        self = if args.version or null == null then public.forPostgres postgresql else public;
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
          postgresql
          verify
          name
          ;
        inherit (evaluated) confText hbaText;
        passthru = evaluated;
      };

    # For tests.
    internal = {
      inherit
        schema
        report
        checkConfig'
        parsePostgresVersion
        resolveSchemaVersion
        ;
      buildDir = import ./build.nix { inherit lib; };
    };
  };
in
public
