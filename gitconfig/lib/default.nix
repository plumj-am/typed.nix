# The public library for typed-gitconfig.nix.
# Eval-time validation and generation of Git configuration files (`gitconfig`).
{
  lib,
  # Major.minor Git version string (e.g. "2.56"), or null for latest.
  version ? null,
}@args:
let
  str = import ./strings.nix { inherit lib; };
  loadSchema = import ./schema.nix { inherit lib; };
  schema = loadSchema { inherit version; };
  runChecks = import ./checks.nix { inherit lib; };
  helpers = schema.parsers._helpers;

  inherit (builtins)
    attrNames
    concatLists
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
    concatMap
    concatMapStrings
    mapAttrsToList
    optional
    ;

  ok = value: {
    inherit value;
    error = null;
  };
  bad = error: {
    value = null;
    inherit error;
  };

  isPlainAttrs = v: isAttrs v && !(v ? outPath);

  encodeScalar =
    v:
    if isString v then
      ok v
    else if isBool v then
      ok (if v then "true" else "false")
    else if isInt v then
      ok (toString v)
    else if isPath v || (isAttrs v && v ? outPath) then
      ok "${v}"
    else
      bad "cannot represent a Nix ${
        if isAttrs v then "attribute set" else typeOf v
      } as a gitconfig value";

  # Validate a single scalar value for `(section, subsection, key)`.
  checkSingleValue =
    {
      section,
      subsection,
      key,
      path,
      resolved,
      rawVal,
    }:
    let
      displayKey =
        if subsection == null then "${section}.${key}" else "${section}.\"${subsection}\".${key}";
      encoded = encodeScalar rawVal;
      line = if encoded.error != null then encoded else str.singleLine encoded.value;
      val = line.value;
      parserFn = if resolved.found then schema.parsers.${resolved.meta.type} else null;
      checkErr =
        if !resolved.found then
          resolved.error
        else if line.error != null then
          line.error
        else
          let
            err = parserFn resolved.meta val;
          in
          if err == null then null else "`${str.show val}`: ${err}";
    in
    if checkErr != null then
      {
        entry = null;
        problem = {
          scope = "settings";
          inherit path;
          message = "`${displayKey}`: ${checkErr}";
        };
      }
    else
      {
        entry = {
          inherit
            section
            subsection
            key
            path
            ;
          value = val;
          inherit (resolved) canonical meta;
        };
        problem = null;
      };

  # Flatten and validate all `(section, subsection, key)` items in `settings`.
  checkKeyValues =
    section: subsection: key: path: raw:
    let
      secErr = helpers.checkSectionName section;
      subErr = if subsection != null then (str.singleLine subsection).error else null;
      keyErr = helpers.checkKeyName key;
      includeIfErr =
        if lib.toLower section == "includeif" && subsection != null then
          helpers.checkIncludeIfCondition subsection
        else
          null;
      displayKey =
        if subsection == null then "${section}.${key}" else "${section}.\"${subsection}\".${key}";
      structuralErr =
        if secErr != null then
          secErr
        else if subErr != null then
          "subsection `${str.show subsection}`: ${subErr}"
        else if keyErr != null then
          keyErr
        else
          includeIfErr;
    in
    if raw == null then
      {
        entries = [ ];
        problems = [ ];
      }
    else if structuralErr != null then
      {
        entries = [ ];
        problems = [
          {
            scope = "settings";
            inherit path;
            message = "`${displayKey}`: ${structuralErr}";
          }
        ];
      }
    else if isPlainAttrs raw then
      {
        entries = [ ];
        problems = [
          {
            scope = "settings";
            inherit path;
            message = "`${displayKey}`: Git config only supports 2 or 3 levels (`section.key` or `section.<subsection>.key`), not a nested attribute set";
          }
        ];
      }
    else
      let
        resolved = schema.resolve section subsection key;
        rawList = if isList raw then raw else [ raw ];
      in
      if !resolved.found then
        {
          entries = [ ];
          problems = [
            {
              scope = "settings";
              inherit path;
              message = resolved.error;
            }
          ];
        }
      else
        let
          results = map (
            rawVal:
            checkSingleValue {
              inherit
                section
                subsection
                key
                path
                resolved
                rawVal
                ;
            }
          ) rawList;
        in
        {
          entries = concatMap (r: optional (r.entry != null) r.entry) results;
          problems = concatMap (r: optional (r.problem != null) r.problem) results;
        };

  checkSection =
    section: body:
    if body == null then
      {
        entries = [ ];
        problems = [ ];
      }
    else if !isPlainAttrs body then
      {
        entries = [ ];
        problems = [
          {
            scope = "settings";
            path = [ section ];
            message = "section `${section}` must be an attribute set, got ${typeOf body}";
          }
        ];
      }
    else
      let
        secErr = helpers.checkSectionName section;
      in
      if secErr != null then
        {
          entries = [ ];
          problems = [
            {
              scope = "settings";
              path = [ section ];
              message = secErr;
            }
          ];
        }
      else
        let
          perKey = mapAttrsToList (
            k2: v2:
            if v2 == null then
              {
                entries = [ ];
                problems = [ ];
              }
            else if isPlainAttrs v2 then
              # 3-level: section.<subsection>.<key>
              let
                subResults = mapAttrsToList (
                  k3: v3:
                  checkKeyValues section k2 k3 [
                    section
                    k2
                    k3
                  ] v3
                ) v2;
              in
              {
                entries = concatMap (r: r.entries) subResults;
                problems = concatMap (r: r.problems) subResults;
              }
            else
              # 2-level: section.<key>
              checkKeyValues section null k2 [
                section
                k2
              ] v2
          ) body;
        in
        {
          entries = concatMap (r: r.entries) perKey;
          problems = concatMap (r: r.problems) perKey;
        };

  checkIncludes =
    includes:
    concatLists (
      lib.imap0 (
        idx: p:
        let
          encoded = encodeScalar p;
          line = if encoded.error != null then encoded else str.singleLine encoded.value;
          err =
            if line.error != null then
              line.error
            else if line.value == "" then
              "path must not be empty"
            else
              null;
        in
        optional (err != null) {
          scope = "includes";
          path = [ idx ];
          message = "`includes` entry #${toString (idx + 1)}: ${err}";
        }
      ) includes
    );

  checkIncludeIfs =
    includeIfs:
    concatLists (
      lib.imap0 (
        idx: rule:
        let
          cond = rule.condition or "";
          condLine = str.singleLine cond;
          condErr =
            if condLine.error != null then
              "condition: ${condLine.error}"
            else
              helpers.checkIncludeIfCondition cond;
          pEnc = encodeScalar (rule.path or "");
          pLine = if pEnc.error != null then pEnc else str.singleLine pEnc.value;
          pathErr =
            if pLine.error != null then
              "path: ${pLine.error}"
            else if pLine.value == "" then
              "path must not be empty"
            else
              null;
        in
        optional (condErr != null) {
          scope = "includeIf";
          path = [ idx ];
          message = "`includeIf` entry #${toString (idx + 1)}: ${condErr}";
        }
        ++ optional (pathErr != null) {
          scope = "includeIf";
          path = [ idx ];
          message = "`includeIf` entry #${toString (idx + 1)}: ${pathErr}";
        }
      ) includeIfs
    );

  # Render validated entries, includes, and includeIf blocks to Git INI text.
  renderText =
    {
      entries,
      includes,
      includeIf,
    }:
    let
      # Group entries by section header preserving deterministic order.
      headerOf =
        e:
        if e.subsection == null then
          "[${e.section}]"
        else
          "[${e.section} \"${str.escapeSubsection e.subsection}\"]";

      headers = lib.unique (map headerOf entries);

      renderGroup =
        hdr:
        let
          group = filter (e: headerOf e == hdr) entries;
        in
        "${hdr}\n" + concatMapStrings (e: "\t${e.key} = ${str.escapeValue e.value}\n") group;

      settingsText = concatMapStrings renderGroup headers;

      includesText =
        if includes == [ ] then
          ""
        else
          "[include]\n" + concatMapStrings (p: "\tpath = ${str.escapeValue (toString p)}\n") includes;

      includeIfText = concatMapStrings (
        rule:
        "[includeIf \"${str.escapeSubsection rule.condition}\"]\n\tpath = ${str.escapeValue (toString rule.path)}\n"
      ) includeIf;
    in
    settingsText + includesText + includeIfText;

  # Build the list-of-attrsets format accepted by NixOS `programs.git.config`.
  toNixosGitConfig =
    {
      settings,
      includes,
      includeIf,
    }:
    let
      cleanSection =
        body:
        lib.mapAttrs (_: v2: if isPlainAttrs v2 then lib.filterAttrs (_: v3: v3 != null) v2 else v2) (
          lib.filterAttrs (_: v2: v2 != null) body
        );
      cleanSettings = lib.mapAttrs (_: cleanSection) (lib.filterAttrs (_: v: v != null) settings);
      baseBlock = optional (cleanSettings != { }) cleanSettings;
      includeBlock = optional (includes != [ ]) {
        include.path = map toString includes;
      };
      includeIfBlocks = map (rule: {
        includeIf.${rule.condition}.path = toString rule.path;
      }) includeIf;
    in
    baseBlock ++ includeBlock ++ includeIfBlocks;

  # Normalize input to `{ settings, includes, includeIf }`.
  # Accepts either `{ settings ? {}, includes ? [], includeIf ? [] }` or a raw
  # settings attrset (e.g. `{ core.editor = "hx"; }`).
  normalizeInput =
    input:
    let
      isStructured =
        (input ? settings && isPlainAttrs input.settings)
        || (input ? includes && isList input.includes)
        || (input ? includeIf && isList input.includeIf);
    in
    if isStructured then
      {
        settings = input.settings or { };
        includes = input.includes or [ ];
        includeIf = input.includeIf or [ ];
      }
    else
      {
        settings = input;
        includes = [ ];
        includeIf = [ ];
      };

  checkConfig' =
    rawInput:
    let
      cfg = normalizeInput rawInput;
      sectionNames = attrNames (lib.filterAttrs (_: v: v != null) cfg.settings);
      perSection = mapAttrsToList checkSection cfg.settings;
      entries = concatMap (r: r.entries) perSection;
      settingProblems = concatMap (r: r.problems) perSection;
      includeProblems = checkIncludes cfg.includes ++ checkIncludeIfs cfg.includeIf;

      whole = runChecks {
        sections = sectionNames;
        inherit entries;
      };

      problems = settingProblems ++ includeProblems ++ whole.errors;
      errors = map (p: p.message) problems;
      warnings = map (w: w.message) whole.warnings;
    in
    {
      inherit
        problems
        errors
        warnings
        entries
        ;
      text =
        if errors == [ ] then
          renderText {
            inherit entries;
            inherit (cfg) includes includeIf;
          }
        else
          null;
      gitConfig = if errors == [ ] then toNixosGitConfig cfg else null;
    };

  report =
    errors:
    "typed-gitconfig.nix: configuration is not valid (checked against Git ${schema.version}):\n"
    + concatMapStrings (e: "  - ${e}\n") errors;

  mkConfig =
    rawInput:
    let
      cfg = normalizeInput rawInput;
      r = checkConfig' cfg;
      warned = lib.foldr (w: lib.warn "typed-gitconfig.nix: ${w}");
    in
    if r.errors != [ ] then
      throw (report r.errors)
    else
      warned {
        inherit (cfg) settings includes includeIf;
        inherit (r) text gitConfig warnings;
      } r.warnings;

  # Auto-detect closest supported schema version from a Git package.
  detectGit =
    gitPkg:
    let
      verStr = gitPkg.version or "";
      m = match "([0-9]+[.][0-9]+).*" verStr;
      detectedVer = if m == null then null else elemAt m 0;
      avail = schema.supportedVersions;
    in
    if detectedVer == null then
      lib.last avail
    else if elem detectedVer avail then
      detectedVer
    else
      let
        olderOrEqual = filter (v: !str.versionNewer v detectedVer) avail;
      in
      if olderOrEqual != [ ] then lib.last olderOrEqual else lib.head avail;

  configModule = import ./modules.nix {
    inherit checkConfig';
    inherit (schema) version;
    gitconfigLib = public;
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
        settings
        includes
        includeIf
        text
        gitConfig
        warnings
        ;
    };

  public = {
    inherit (schema) version gitVersion supportedVersions;

    forVersion =
      v:
      import ./. {
        inherit lib;
        version = v;
      };

    forGit =
      gitPkg:
      import ./. {
        inherit lib;
        version = detectGit gitPkg;
      };

    checkConfig = checkConfig';
    inherit mkConfig evalConfig;
    module = configModule;

    schema = {
      inherit (schema)
        version
        gitVersion
        keys
        subsectionPatterns
        sectionWildcards
        fixedSubsectionWildcards
        inheritSubsections
        missing
        ;
    };

    buildConfig =
      {
        pkgs,
        modules ? null,
        config ? null,
        settings ? null,
        git ? pkgs.git,
        verify ? true,
        name ? "gitconfig",
        specialArgs ? { },
      }:
      let
        self = if (args.version or null) == null then public.forGit git else public;
        evaluated =
          if modules != null then
            self.evalConfig {
              inherit specialArgs;
              modules = [ { _module.args.pkgs = lib.mkDefault pkgs; } ] ++ modules;
            }
          else if config != null then
            self.mkConfig config
          else if settings != null then
            self.mkConfig { inherit settings; }
          else
            throw "typed-gitconfig.nix: buildConfig requires `modules`, `config`, or `settings`";
      in
      import ./build.nix { inherit lib; } {
        inherit
          pkgs
          git
          verify
          name
          ;
        inherit (evaluated) text;
        passthru = evaluated;
      };

    internal = {
      inherit schema report detectGit;
    };
  };
in
public
