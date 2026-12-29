# Public library for typed-limits.nix.
{
  lib,
  # Linux-PAM version to validate against (e.g. "1.7.4"). Defaults to the
  # newest shipped schema.
  version ? null,
}@args:
let
  loadSchema = import ./schema.nix { inherit lib; };
  str = import ./strings.nix { inherit lib; };

  # Discover available versions from the schema directory.
  supportedVersions =
    let
      files = builtins.attrNames (builtins.readDir ../schema);
      matched = builtins.filter (str.matches "pam-[0-9]+\\.[0-9]+\\.[0-9]+\\.json") files;
    in
    lib.sort lib.versionOlder (
      map (f: builtins.elemAt (builtins.match "pam-([0-9]+\\.[0-9]+\\.[0-9]+)\\.json" f) 0) matched
    );

  newestVersion = lib.last supportedVersions;
  version = if args.version or null == null then newestVersion else args.version;

  schema = loadSchema version;
  checks = import ./checks.nix { inherit lib schema; };

  inherit (builtins)
    attrNames
    elem
    filter
    isAttrs
    isInt
    isList
    isString
    typeOf
    ;
  inherit (lib)
    concatMap
    concatMapStrings
    imap0
    optional
    optionals
    ;

  allowedFields = [
    "domain"
    "type"
    "item"
    "value"
  ];

  encodeValue =
    v:
    if isInt v then
      {
        value = toString v;
        error = null;
      }
    else if isString v then
      str.singleLine v
    else
      {
        value = null;
        error = "expected a string or integer, got ${if isAttrs v then "attribute set" else typeOf v}";
      };

  checkEntry =
    raw:
    if !isAttrs raw then
      {
        entry = null;
        errors = [ "expected an attribute set `{ domain, type, item, value }`, got ${typeOf raw}" ];
        warnings = [ ];
      }
    else
      let
        unknownFields = filter (k: !(elem k allowedFields)) (attrNames raw);
        unknownErrs = map (k: "unknown field `${k}`${str.didYouMean allowedFields k}") unknownFields;

        missingDomain = !(raw ? domain);
        missingItem = !(raw ? item);
        missingValue = !(raw ? value);

        missingErrs =
          optional missingDomain "missing required field `domain`"
          ++ optional missingItem "missing required field `item`"
          ++ optional missingValue "missing required field `value`";

        # Match NixOS `security.pam.loginLimits` default when `type` is omitted.
        rawType = raw.type or "-";

        domainRes =
          if missingDomain then
            {
              error = null;
              meta = null;
            }
          else
            schema.parsers.parseDomain raw.domain;

        typeErr = schema.parsers.parseType rawType;

        itemErr = if missingItem then null else schema.parsers.parseItem raw.item;

        encVal =
          if missingValue then
            {
              value = null;
              error = null;
            }
          else
            encodeValue raw.value;

        valRes =
          if missingItem || itemErr != null || missingValue || encVal.error != null then
            {
              error = null;
              isUnlimited = false;
              numericValue = null;
            }
          else
            let
              spec = schema.items.${raw.item};
              parser = schema.parsers.values.${spec.parser};
            in
            parser spec encVal.value;

        fieldErrs =
          optional (domainRes.error != null) "domain: ${domainRes.error}"
          ++ optional (typeErr != null) "type: ${typeErr}"
          ++ optional (itemErr != null) "item: ${itemErr}"
          ++ optional (encVal.error != null) "value: ${encVal.error}"
          ++ optional (
            valRes.error != null
          ) "value `${str.show encVal.value}` for `${raw.item}`: ${valRes.error}";

        errors = unknownErrs ++ missingErrs ++ fieldErrs;
      in
      {
        entry =
          if errors == [ ] then
            {
              domain = raw.domain;
              domainMeta = domainRes.meta;
              type = rawType;
              item = raw.item;
              value = encVal.value;
              inherit (valRes) isUnlimited numericValue;
            }
          else
            null;
        inherit errors;
        warnings = [ ];
      };

  normalizeInput =
    cfg:
    if isList cfg then
      cfg
    else if isAttrs cfg then
      (cfg.limits or [ ]) ++ (cfg.rules or [ ])
    else
      throw "typed-limits.nix: configuration must be a list of limit entries or an attribute set with `limits` / `rules`";

  renderLine = e: "${e.domain}\t${e.type}\t${e.item}\t${e.value}\n";

  checkConfig' =
    rawCfg:
    let
      rawList = normalizeInput rawCfg;
      checked = imap0 (idx: raw: (checkEntry raw) // { inherit idx; }) rawList;

      itemProblems = concatMap (
        c:
        map (m: {
          scope = "limits";
          path = [ c.idx ];
          message = "limits[${toString c.idx}]: ${m}";
        }) c.errors
      ) checked;

      validEntries = concatMap (
        c: optional (c.entry != null && c.errors == [ ]) (c.entry // { inherit (c) idx; })
      ) checked;

      wholeRes = checks.checkWhole validEntries;

      wholeProblems = map (m: {
        scope = "whole";
        path = [ ];
        message = m;
      }) wholeRes.errors;

      problems = itemProblems ++ optionals (itemProblems == [ ]) wholeProblems;
      errors = map (p: p.message) problems;
      warnings = optionals (itemProblems == [ ]) wholeRes.warnings;

      loginLimits = map (e: {
        inherit (e)
          domain
          type
          item
          value
          ;
      }) validEntries;

      text = concatMapStrings renderLine validEntries;
    in
    {
      inherit
        problems
        errors
        warnings
        loginLimits
        text
        ;
    };

  report =
    errors:
    "typed-limits.nix: invalid PAM limits configuration (checked against Linux-PAM ${version}):\n"
    + concatMapStrings (e: "  - ${e}\n") errors;

  mkConfig =
    rawCfg:
    let
      r = checkConfig' rawCfg;
      warned = lib.foldr (w: lib.warn "typed-limits.nix: ${w}");
    in
    if r.errors != [ ] then
      throw (report r.errors)
    else
      warned {
        limits = normalizeInput rawCfg;
        inherit (r) loginLimits text;
      } r.warnings;

  configModule = import ./modules.nix {
    inherit checkConfig' version;
    limitsLib = public;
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
        limits
        loginLimits
        text
        warnings
        ;
    };

  public = {
    inherit
      version
      supportedVersions
      checkEntry
      mkConfig
      evalConfig
      ;

    # The same library, validating against another Linux-PAM schema version.
    forVersion =
      v:
      import ./. {
        inherit lib;
        version = v;
      };

    # Validate a config without throwing:
    #   { errors, warnings, problems, loginLimits, text }
    checkConfig = checkConfig';

    # Schema metadata for introspection.
    schema = {
      inherit (schema)
        version
        types
        unlimitedKeywords
        items
        missing
        ;
    };

    # NixOS-style module declaring `limits`, `rules`, `assertions`, `warnings`.
    module = configModule;

    # Build a derivation containing `etc/security/limits.conf`, optionally
    # verifying limits.conf(5) syntax at build time.
    buildConfig =
      {
        pkgs,
        modules ? [ ],
        config ? null,
        specialArgs ? { },
        verify ? true,
        name ? "typed-limits-config",
        fileName ? "limits.conf",
      }:
      let
        evaluated =
          if config != null then
            public.mkConfig config
          else
            public.evalConfig {
              inherit specialArgs;
              modules = [ { _module.args.pkgs = lib.mkDefault pkgs; } ] ++ modules;
            };
      in
      import ./build.nix { inherit lib; } {
        inherit
          pkgs
          verify
          name
          fileName
          ;
        inherit (evaluated) text;
        allowedItems = attrNames schema.items;
        passthru = evaluated;
      };

    # For tests.
    internal = {
      inherit
        schema
        report
        checkConfig'
        ;
      buildFile = import ./build.nix { inherit lib; };
    };
  };
in
public
