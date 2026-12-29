# Public library for typed-forgejo.nix.
{
  lib,
  # Forgejo major version to validate against (e.g. "17"). Defaults to the
  # newest shipped schema; `buildConfig` derives it from `forgejo` when omitted.
  version ? null,
}@args:
let
  loadSchema = import ./schema.nix { inherit lib; };
  str = import ../../lib/strings.nix { inherit lib; };
  sharedMod = import ../../lib/modules.nix { inherit lib; };
  buildDrv = import ./build.nix { inherit lib; };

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
    listToAttrs
    match
    typeOf
    ;
  inherit (lib)
    concatMap
    concatMapStrings
    concatStringsSep
    hasInfix
    hasPrefix
    hasSuffix
    mkOption
    optional
    optionalString
    sort
    toLower
    types
    unique
    ;

  # Discover shipped versions from schema/forgejo-<major>.json.
  supportedVersions = sort lib.versionOlder (
    map (f: elemAt (match "forgejo-([0-9]+)\\.json" f) 0) (
      filter (str.matches "forgejo-[0-9]+\\.json") (attrNames (builtins.readDir ../schema))
    )
  );
  newestVersion = lib.last supportedVersions;
  version = if args.version or null == null then newestVersion else toString args.version;

  schema = loadSchema version;
  checks = import ./checks.nix { inherit lib schema; };

  # Extract major version (e.g. "17") from a Forgejo package version like "17.0.5".
  parseForgejoVersion =
    pkgVersion:
    let
      m = match "([0-9]+).*" (toString pkgVersion);
    in
    if m == null then
      throw "typed-forgejo.nix: cannot parse Forgejo version from `${toString pkgVersion}`"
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
        throw "typed-forgejo.nix: Forgejo ${vs} is older than the earliest supported schema (${lib.head supportedVersions})";

  # --- Value encoding & INI rendering ---------------------------------------

  quoteIniValue =
    s:
    if
      hasInfix ";" s
      || hasInfix "#" s
      || hasPrefix " " s
      || hasSuffix " " s
      || hasPrefix "\t" s
      || hasSuffix "\t" s
    then
      "\"${lib.replaceStrings [ "\\" "\"" ] [ "\\\\" "\\\"" ] s}\""
    else
      s;

  encodeValue =
    v:
    if isBool v then
      {
        raw = if v then "true" else "false";
        nixosValue = v;
        error = null;
      }
    else if isInt v then
      {
        raw = toString v;
        nixosValue = v;
        error = null;
      }
    else if isFloat v then
      {
        raw = toString v;
        nixosValue = v;
        error = null;
      }
    else if isPath v || (isAttrs v && v ? outPath) then
      let
        s = toString v;
      in
      {
        raw = s;
        nixosValue = s;
        error = null;
      }
    else if isString v then
      {
        raw = v;
        nixosValue = v;
        error = null;
      }
    else if isList v then
      let
        badItem = lib.findFirst (x: !(isString x || isInt x || isPath x)) null v;
      in
      if badItem != null then
        {
          raw = null;
          nixosValue = null;
          error = "list element must be a string, int, or path, got ${typeOf badItem}";
        }
      else
        let
          joined = concatStringsSep "," (map toString v);
        in
        {
          raw = joined;
          nixosValue = joined;
          error = null;
        }
    else
      {
        raw = null;
        nixosValue = null;
        error = "expected bool, int, float, string, path, or list, got ${typeOf v}";
      };

  # --- Core validation ------------------------------------------------------

  checkSettings' =
    settings:
    let
      rawSecNames = sort builtins.lessThan (attrNames settings);

      # Detect duplicate section names that differ only in case (e.g. `default` + `DEFAULT`).
      secState =
        foldl'
          (
            st: rawSec:
            let
              secVal = settings.${rawSec};
            in
            if secVal == null then
              st
            else if !isAttrs secVal then
              st
              // {
                problems = st.problems ++ [
                  {
                    scope = "settings";
                    path = [ rawSec ];
                    message = "section `${rawSec}` must be an attribute set of key = value pairs, got ${typeOf secVal}";
                  }
                ];
              }
            else
              let
                secSpec = schema.resolveSection rawSec;
              in
              if secSpec == null then
                let
                  intro = schema.sectionIntroducedIn rawSec;
                  hint =
                    if intro != null then
                      "; introduced in Forgejo ${intro} (current target is ${version})"
                    else
                      str.didYouMean schema.sectionNames rawSec;
                in
                st
                // {
                  problems = st.problems ++ [
                    {
                      scope = "settings";
                      path = [ rawSec ];
                      message = "unknown Forgejo section `${rawSec}`${hint}";
                    }
                  ];
                }
              else if secSpec.invalidSubName != null then
                st
                // {
                  problems = st.problems ++ [
                    {
                      scope = "settings";
                      path = [ rawSec ];
                      message = "invalid dynamic section name `${rawSec}`: subsection `${secSpec.invalidSubName}` must match [A-Za-z0-9_.-]+";
                    }
                  ];
                }
              else
                let
                  canonSec = secSpec.canonical;
                  lowSec = toLower canonSec;
                  dupSec = st.seenSections.${lowSec} or null;
                in
                if dupSec != null then
                  st
                  // {
                    problems = st.problems ++ [
                      {
                        scope = "settings";
                        path = [ rawSec ];
                        message = "section `${rawSec}` duplicates `${dupSec}` (both normalize to `${canonSec}`)";
                      }
                    ];
                  }
                else
                  let
                    keyRes = checkSectionKeys rawSec canonSec secSpec secVal;
                  in
                  {
                    seenSections = st.seenSections // {
                      ${lowSec} = rawSec;
                    };
                    problems = st.problems ++ keyRes.problems;
                    norm =
                      if keyRes.normKeys == { } then
                        st.norm
                      else
                        st.norm
                        // {
                          ${canonSec} = keyRes.normKeys;
                        };
                    nixos =
                      if keyRes.nixosKeys == { } then
                        st.nixos
                      else
                        st.nixos
                        // {
                          ${canonSec} = keyRes.nixosKeys;
                        };
                  }
          )
          {
            seenSections = { };
            problems = [ ];
            norm = { };
            nixos = { };
          }
          rawSecNames;

      checkSectionKeys =
        rawSec: canonSec: secSpec: secVal:
        let
          rawKeys = sort builtins.lessThan (attrNames secVal);
          validKeyNames = attrNames secSpec.keys;
        in
        foldl'
          (
            st: rawKey:
            let
              v = secVal.${rawKey};
            in
            if v == null then
              st
            else
              let
                keySpec = schema.resolveKey secSpec rawKey;
              in
              if keySpec == null then
                let
                  intro = schema.keyIntroducedIn canonSec rawKey;
                  typoHint = str.didYouMean validKeyNames rawKey;
                  otherSectionsWithKey = filter (
                    s:
                    s != canonSec
                    && !(schema.sections.${s}.freeform)
                    && schema.resolveKey schema.sections.${s} rawKey != null
                  ) schema.sectionNames;
                  hint =
                    if intro != null then
                      "; introduced in Forgejo ${intro} (current target is ${version})"
                    else if typoHint != "" then
                      typoHint
                    else if otherSectionsWithKey != [ ] && builtins.length otherSectionsWithKey <= 3 then
                      "; key exists in ${concatStringsSep ", " (map (s: "`[${s}]`") otherSectionsWithKey)}"
                    else
                      "";
                in
                st
                // {
                  problems = st.problems ++ [
                    {
                      scope = "settings";
                      path = [
                        rawSec
                        rawKey
                      ];
                      message = "unknown key `${rawKey}` in section `[${canonSec}]`${hint}";
                    }
                  ];
                }
              else
                let
                  canonKey = keySpec.canonical;
                  lowKey = if keySpec.freeform then canonKey else toLower canonKey;
                  dupKey = st.seenKeys.${lowKey} or null;
                in
                if dupKey != null then
                  st
                  // {
                    problems = st.problems ++ [
                      {
                        scope = "settings";
                        path = [
                          rawSec
                          rawKey
                        ];
                        message = "${canonSec}.${rawKey}: duplicates `${dupKey}` (both normalize to `${canonKey}`)";
                      }
                    ];
                  }
                else
                  let
                    enc = encodeValue v;
                  in
                  if enc.error != null then
                    st
                    // {
                      problems = st.problems ++ [
                        {
                          scope = "settings";
                          path = [
                            rawSec
                            rawKey
                          ];
                          message = "${canonSec}.${canonKey}: ${enc.error}";
                        }
                      ];
                    }
                  else
                    let
                      parsed = schema.parsers.validate keySpec enc.raw;
                    in
                    if parsed.error != null then
                      st
                      // {
                        problems = st.problems ++ [
                          {
                            scope = "settings";
                            path = [
                              rawSec
                              rawKey
                            ];
                            message = "${canonSec}.${canonKey}: ${parsed.error}";
                          }
                        ];
                      }
                    else
                      {
                        seenKeys = st.seenKeys // {
                          ${lowKey} = rawKey;
                        };
                        problems = st.problems;
                        normKeys = st.normKeys // {
                          ${canonKey} = parsed.value;
                        };
                        nixosKeys = st.nixosKeys // {
                          ${canonKey} = enc.nixosValue;
                        };
                      }
          )
          {
            seenKeys = { };
            problems = [ ];
            normKeys = { };
            nixosKeys = { };
          }
          rawKeys;

      cross = checks.checkAll secState.norm;
      allProblems = secState.problems ++ cross.errors;

      renderSectionKeys =
        keys:
        concatMapStrings (k: "${k} = ${quoteIniValue keys.${k}}\n") (
          sort builtins.lessThan (attrNames keys)
        );

      defaultText = if secState.norm ? DEFAULT then renderSectionKeys secState.norm.DEFAULT else "";

      otherSections = sort builtins.lessThan (filter (s: s != "DEFAULT") (attrNames secState.norm));

      sectionsText = concatStringsSep "\n" (
        map (s: "[${s}]\n${renderSectionKeys secState.norm.${s}}") otherSections
      );

      iniText =
        if defaultText != "" && sectionsText != "" then
          "${defaultText}\n${sectionsText}"
        else if defaultText != "" then
          defaultText
        else
          sectionsText;
    in
    {
      problems = allProblems;
      errors = map (p: p.message) allProblems;
      warnings = cross.warnings;
      inherit iniText;
      nixosSettings = secState.nixos;
      normalized = secState.norm;
    };

  checkConfig =
    settings:
    let
      r = checkSettings' settings;
    in
    {
      inherit (r)
        errors
        warnings
        iniText
        nixosSettings
        ;
    };

  renderConfig =
    settings:
    let
      r = checkConfig settings;
    in
    if r.errors != [ ] then
      throw (
        "typed-forgejo.nix: invalid Forgejo ${version} configuration:\n"
        + concatMapStrings (e: "  - ${e}\n") r.errors
      )
    else
      r.iniText;

  # --- Module system --------------------------------------------------------

  settingValueType = lib.mkOptionType {
    name = "forgejoSettingValue";
    description = "Forgejo app.ini setting value (bool, int, float, string, path, or list)";
    check =
      v:
      v == null
      || isBool v
      || isInt v
      || isFloat v
      || isString v
      || isPath v
      || (isAttrs v && v ? outPath)
      || isList v;
    merge =
      loc: defs:
      let
        vals = map (d: d.value) defs;
      in
      if lib.all isList vals then unique (lib.concatLists vals) else lib.mergeEqualOption loc defs;
  };

  mkModule =
    {
      lib,
      config,
      options,
      ...
    }:
    let
      checked = checkSettings' config.settings;

      attachFiles =
        p:
        let
          files = if p.scope == "settings" then sharedMod.filesFor options.settings p.path else [ ];
        in
        p // { inherit files; };

      errors = map attachFiles checked.problems;
      failedAssertions = map (a: a.message) (filter (a: !a.assertion) config.assertions);
      warnings = checked.warnings ++ config.warnings;
      report = sharedMod.formatReport errors failedAssertions;

      resultValue =
        if errors != [ ] || failedAssertions != [ ] then
          throw "typed-forgejo.nix: invalid Forgejo ${version} configuration:\n${report}"
        else
          lib.showWarnings warnings {
            inherit (checked) iniText nixosSettings;
          };
    in
    {
      options = {
        settings = mkOption {
          type = types.attrsOf (types.nullOr (types.attrsOf settingValueType));
          default = { };
          description = "Forgejo `app.ini` sections and keys (`settings.<section>.<KEY>`).";
        };

        assertions = sharedMod.assertionsOption;
        warnings = sharedMod.warningsOption;

        result = mkOption {
          type = types.raw;
          internal = true;
          readOnly = true;
          default = resultValue;
          description = "Validated rendered `app.ini` text and NixOS `services.forgejo.settings` attrset.";
        };
      };
    };

  eval =
    modules:
    let
      evaluated = lib.evalModules {
        modules = [ mkModule ] ++ (if isList modules then modules else [ modules ]);
      };
    in
    evaluated.config.result;

  selfFor =
    v:
    import ./. {
      inherit lib;
      version = v;
    };

  forVersion = v: selfFor (resolveSchemaVersion v);

  forForgejo = pkg: forVersion (parseForgejoVersion pkg.version);

  buildConfig =
    {
      pkgs,
      config ? null,
      settings ? null,
      forgejo ? pkgs.forgejo,
      verify ? true,
      name ? "typed-forgejo-config",
      passthru ? { },
    }:
    let
      targetLib = if args.version or null != null then selfFor version else forForgejo forgejo;
      evaluated =
        if config != null then
          targetLib.eval config
        else if settings != null then
          targetLib.eval { inherit settings; }
        else
          throw "typed-forgejo.nix: buildConfig requires either `config` or `settings`";
    in
    buildDrv {
      inherit
        pkgs
        forgejo
        verify
        name
        passthru
        ;
      iniText = evaluated.iniText;
    };
in
{
  inherit
    version
    supportedVersions
    schema
    forVersion
    forForgejo
    checkConfig
    renderConfig
    eval
    buildConfig
    ;
  inherit (schema) versions parsers;
  check = checkConfig;
  render = renderConfig;
  module = mkModule;
}
