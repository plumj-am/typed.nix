# The public library for nix.conf.nix.
# Type-safe, version- and implementation-aware eval-time validation and
# generation of nix.conf.
{
  lib,
  # Nix implementation: "nix" (CppNix), "lix", or "determinate".
  impl ? "nix",
  # Major.minor version string (e.g. "2.37", "2.93", "3.0"), or null for latest.
  version ? null,
}@args:
let
  str = import ./strings.nix { inherit lib; };
  loadSchema = import ./schema.nix { inherit lib; };
  schema = loadSchema { inherit impl version; };
  runChecks = import ./checks.nix { inherit lib schema; };

  inherit (builtins)
    attrNames
    concatLists
    elem
    elemAt
    filter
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
    mapAttrsToList
    optional
    optionals
    ;

  ok = value: {
    inherit value;
    error = null;
  };
  bad = error: {
    value = null;
    inherit error;
  };

  encodeScalar =
    v:
    if isString v then
      ok v
    else if isBool v then
      ok (if v then "true" else "false")
    else if isInt v then
      ok (toString v)
    else if isFloat v then
      ok (lib.strings.floatToString v)
    else if isPath v || (isAttrs v && v ? outPath) then
      ok "${v}"
    else
      bad "cannot represent a Nix ${if isAttrs v then "attribute set" else typeOf v} here";

  encodeValue =
    parser: v:
    if parser == "json-list" && isList v then
      ok (builtins.toJSON v)
    else if parser == "builders" && isList v then
      let
        encoded = map encodeScalar v;
        firstBad = lib.findFirst (e: e.error != null) null encoded;
      in
      if firstBad != null then
        firstBad
      else
        ok (concatStringsSep " ; " (map (e: e.value) encoded))
    else if isList v then
      let
        encoded = map encodeScalar v;
        firstBad = lib.findFirst (e: e.error != null) null encoded;
      in
      if firstBad != null then
        firstBad
      else
        ok (concatStringsSep " " (map (e: e.value) encoded))
    else if
      isAttrs v
      && !(v ? outPath)
      && elem parser [
        "access-tokens"
        "env-map"
        "string-map"
        "sandbox-paths"
      ]
    then
      let
        pairs = mapAttrsToList (
          k: x:
          let
            e = encodeScalar x;
          in
          if e.error != null then bad "`${k}`: ${e.error}" else ok "${k}=${e.value}"
        ) (lib.filterAttrs (_: x: x != null) v);
        firstBad = lib.findFirst (e: e.error != null) null pairs;
      in
      if firstBad != null then
        firstBad
      else
        ok (concatStringsSep " " (map (e: e.value) pairs))
    else
      encodeScalar v;

  unknownSettingMessage =
    name:
    let
      introduced = schema.introducedIn name;
      elsewhere = schema.availableIn name;
      suggestion = str.didYouMean schema.allKnownNames name;
    in
    if introduced != null then
      "requires ${schema.implDisplay schema.impl} ${introduced} or later (validating against ${schema.impl} ${schema.version})"
    else if elsewhere != [ ] then
      "not supported by ${schema.implDisplay schema.impl} ${schema.version}; available in ${str.oneOf elsewhere}"
    else
      "unknown setting${suggestion}";

  # Validate a single setting: returns { name, resolved, value, errors, warnings }.
  checkSetting =
    name: v:
    if v == null then
      {
        inherit name;
        resolved = null;
        value = null;
        errors = [ ];
        warnings = [ ];
      }
    else
      let
        resolved = schema.resolve name;
        parserKey = if resolved.found then resolved.meta.parser else null;
        p = if parserKey != null then schema.parsers.${parserKey} else null;
        encoded = encodeValue parserKey v;
        line = if encoded.error != null then encoded else str.logicalLine encoded.value;
        val = line.value;
        checkErr =
          if !resolved.found then
            (if resolved.error != null then resolved.error else unknownSettingMessage name)
          else if line.error != null then
            line.error
          else if val == "" then
            (if p.empty then null else "must not be empty")
          else
            let
              err = p.check val;
            in
            if err == null then null else "`${str.show val}`: ${err}";
        warnMsg =
          if !resolved.found || line.error != null || checkErr != null then
            null
          else
            let
              w = p.warn val;
            in
            if w == null then null else "`${str.show val}`: ${w}";
      in
      {
        inherit name resolved;
        value = if checkErr == null then val else null;
        errors = optional (checkErr != null) checkErr;
        warnings = optional (warnMsg != null) warnMsg;
      };

  # Render validated entries into nix.conf text.
  # Emit experimental-features / extra-experimental-features first so Nix enables
  # them before parsing any gated settings that follow.
  renderText =
    entries:
    let
      isExpFeat = e: e.canonical == "experimental-features";
      first = filter isExpFeat entries;
      rest = filter (e: !isExpFeat e) entries;
      ordered = first ++ rest;
    in
    concatMapStrings (e: "${e.name} = ${e.value}\n") ordered;

  # Validate an entire nix.conf attrset without throwing.
  checkConfig' =
    settings:
    let
      names = attrNames settings;
      perSetting = map (n: checkSetting n settings.${n}) names;

      settingProblems = concatMap (
        r:
        map (m: {
          setting = r.name;
          message = "`${r.name}`: ${m}";
        }) r.errors
      ) perSetting;

      settingWarnings = concatMap (r: map (m: "`${r.name}`: ${m}") r.warnings) perSetting;

      validEntries = concatMap (
        r:
        optional (r.value != null && r.resolved != null && r.resolved.found) {
          inherit (r) name value;
          inherit (r.resolved)
            canonical
            isExtra
            isAlias
            meta
            ;
        }
      ) perSetting;

      # Whole-config checks only run when individual settings parsed cleanly,
      # avoiding noisy cascading errors on top of broken values.
      whole =
        if settingProblems == [ ] then
          runChecks validEntries
        else
          {
            errors = [ ];
            warnings = [ ];
          };

      problems = settingProblems ++ whole.errors;
      errors = map (p: p.message) problems;
      warnings = settingWarnings ++ map (w: w.message) whole.warnings;
      normalized = builtins.listToAttrs (
        map (e: {
          inherit (e) name value;
        }) validEntries
      );
    in
    {
      inherit
        problems
        errors
        warnings
        normalized
        ;
      text = if errors == [ ] then renderText validEntries else null;
    };

  report =
    errors:
    "nix.conf.nix: configuration is not valid (checked against ${schema.impl} ${schema.version}):\n"
    + concatMapStrings (e: "  - ${e}\n") errors;

  mkConfig =
    settings:
    let
      r = checkConfig' settings;
      warned = lib.foldr (w: lib.warn "nix.conf.nix: ${w}");
    in
    if r.errors != [ ] then
      throw (report r.errors)
    else
      warned {
        inherit settings;
        inherit (r) text normalized;
      } r.warnings;

  # Auto-detect implementation and closest supported version from a Nix package.
  detectNix =
    nixPkg:
    let
      rawName = lib.toLower (nixPkg.pname or nixPkg.name or "nix");
      detectedImpl =
        if lib.hasInfix "lix" rawName then
          "lix"
        else if lib.hasInfix "determinate" rawName then
          "determinate"
        else
          "nix";
      verStr = nixPkg.version or "";
      m = match "([0-9]+[.][0-9]+).*" verStr;
      detectedVer = if m == null then null else elemAt m 0;
      avail = schema.versionsFor detectedImpl;
      # Pick exact match, else latest supported version <= detectedVer, else closest boundary.
      chosenVer =
        if detectedVer == null then
          lib.last avail
        else if elem detectedVer avail then
          detectedVer
        else
          let
            olderOrEqual = filter (v: !str.versionNewer v detectedVer) avail;
          in
          if olderOrEqual != [ ] then lib.last olderOrEqual else lib.head avail;
    in
    {
      impl = detectedImpl;
      version = chosenVer;
    };

  configModule = import ./modules.nix {
    inherit checkConfig';
    inherit (schema) impl version;
    nixConfLib = public;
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
      inherit (eval.config.result) settings text normalized;
    };

  public = {
    inherit (schema) impl version;
    supportedImplementations = schema.supportedImpls;
    supportedVersions = schema.versionsFor schema.impl;
    supportedSchemas = map (s: { inherit (s) impl version; }) schema.allSchemas;

    forVersion =
      v:
      import ./. {
        inherit lib;
        inherit (schema) impl;
        version = v;
      };

    forImpl =
      i: v:
      import ./. {
        inherit lib;
        impl = i;
        version = v;
      };

    forNix =
      nixPkg:
      let
        d = detectNix nixPkg;
      in
      import ./. {
        inherit lib;
        inherit (d) impl version;
      };

    inherit checkSetting mkConfig evalConfig;
    checkConfig = checkConfig';

    module = configModule;

    schema = {
      inherit (schema)
        impl
        version
        settings
        experimentalFeatures
        aliases
        missing
        ;
    };

    buildConfig =
      {
        pkgs,
        modules ? null,
        settings ? null,
        nix ? pkgs.nix,
        verify ? true,
        name ? "nix.conf",
        specialArgs ? { },
      }:
      let
        self =
          if (args.version or null) == null && (args.impl or null) == null then
            public.forNix nix
          else
            public;
        evaluated =
          if modules != null then
            self.evalConfig {
              inherit specialArgs;
              modules = [ { _module.args.pkgs = lib.mkDefault pkgs; } ] ++ modules;
            }
          else if settings != null then
            self.mkConfig settings
          else
            throw "nix.conf.nix: buildConfig requires either `modules` or `settings`";
      in
      import ./build.nix { inherit lib; } {
        inherit
          pkgs
          nix
          verify
          name
          ;
        inherit (evaluated) text;
        passthru = evaluated;
      };

    internal = {
      inherit schema report detectNix;
    };
  };
in
public
