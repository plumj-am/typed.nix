# Load a versioned Git configuration schema (`schema/git-<major>.<minor>.json`)
# and resolve `(section, subsection, key)` triples with case-insensitive lookup
# and did-you-mean suggestions.
{ lib }:
{
  version ? null,
}:
let
  str = import ./strings.nix { inherit lib; };
  inherit (builtins)
    attrNames
    attrValues
    elem
    elemAt
    filter
    fromJSON
    listToAttrs
    match
    pathExists
    readDir
    readFile
    ;
  inherit (lib)
    mapAttrs'
    nameValuePair
    toLower
    ;

  schemaFiles = filter (str.matches "git-[0-9]+[.][0-9]+[.]json") (attrNames (readDir ../schema));

  allSchemas = map (
    f:
    let
      m = match "git-([0-9]+[.][0-9]+)[.]json" f;
    in
    {
      version = elemAt m 0;
      file = ../schema + "/${f}";
    }
  ) schemaFiles;

  supportedVersions = lib.sort str.versionOlder (map (s: s.version) allSchemas);

  resolvedVersion =
    if supportedVersions == [ ] then
      throw "typed-gitconfig.nix: no schema files found in gitconfig/schema/"
    else if version == null then
      lib.last supportedVersions
    else
      version;

  schemaPath = ../schema + "/git-${resolvedVersion}.json";

  raw =
    if pathExists schemaPath then
      fromJSON (readFile schemaPath)
    else
      throw "typed-gitconfig.nix: no schema for Git ${resolvedVersion}; supported versions are ${str.oneOf supportedVersions}";

  keys = raw.keys;
  subsectionPatterns = raw.subsectionPatterns;
  sectionWildcards = raw.sectionWildcards;
  fixedSubsectionWildcards = raw.fixedSubsectionWildcards;
  inheritSubsections = raw.inheritSubsections;

  # Case-insensitive lookup tables.
  keysByLower = mapAttrs' (
    k: meta:
    nameValuePair (toLower k) {
      canonical = k;
      inherit meta;
    }
  ) keys;

  subPatternsByLower = mapAttrs' (
    k: meta:
    nameValuePair (toLower k) {
      canonical = k;
      inherit meta;
    }
  ) subsectionPatterns;

  sectionWildcardsByLower = mapAttrs' (
    k: meta:
    nameValuePair (toLower k) {
      canonical = k;
      inherit meta;
    }
  ) sectionWildcards;

  fixedSubWildcardsByLower = mapAttrs' (
    k: meta:
    nameValuePair (toLower k) {
      canonical = k;
      inherit meta;
    }
  ) fixedSubsectionWildcards;

  inheritSubsectionsByLower = mapAttrs' (
    k: meta:
    nameValuePair (toLower k) {
      canonical = k;
      inherit meta;
    }
  ) inheritSubsections;

  allKeyNames = attrNames keys;
  allSubPatternNames = attrNames subsectionPatterns;

  # Keys grouped by lowercase section for scoped did-you-mean suggestions.
  keysInSection = secLower: filter (k: lib.hasPrefix "${secLower}." (toLower k)) allKeyNames;

  subPatternsInSection =
    secLower: filter (k: lib.hasPrefix "${secLower}.*." (toLower k)) allSubPatternNames;

  parsers = import ./parsers.nix { inherit lib; };

  # Resolve a `(section, subsection, key)` entry.
  # Returns:
  #   { found = true; canonical; meta; error = null; }
  # or
  #   { found = false; canonical = null; meta = null; error = "..."; }
  resolve =
    section: subsection: key:
    let
      secLower = toLower section;
      keyLower = toLower key;
    in
    if subsection == null then
      let
        fullLower = "${secLower}.${keyLower}";
      in
      if keysByLower ? ${fullLower} then
        let
          hit = keysByLower.${fullLower};
        in
        {
          found = true;
          inherit (hit) canonical meta;
          error = null;
        }
      else if sectionWildcardsByLower ? ${secLower} then
        let
          hit = sectionWildcardsByLower.${secLower};
        in
        {
          found = true;
          canonical = "${hit.canonical}.${key}";
          inherit (hit) meta;
          error = null;
        }
      else
        let
          sameSec = keysInSection secLower;
          secSuggestion = if sameSec != [ ] then str.didYouMean sameSec "${section}.${key}" else "";
          globalSuggestion =
            if secSuggestion != "" then secSuggestion else str.didYouMean allKeyNames "${section}.${key}";
        in
        {
          found = false;
          canonical = null;
          meta = null;
          error = "unknown key `${section}.${key}`${globalSuggestion}";
        }
    else
      let
        subLower = toLower subsection;
        exact3Lower = "${secLower}.${subLower}.${keyLower}";
        fixedSubLower = "${secLower}.${subLower}";
        patLower = "${secLower}.*.${keyLower}";
        inheritKeyLower = "${secLower}.${keyLower}";
      in
      if keysByLower ? ${exact3Lower} then
        let
          hit = keysByLower.${exact3Lower};
        in
        {
          found = true;
          inherit (hit) canonical meta;
          error = null;
        }
      else if fixedSubWildcardsByLower ? ${fixedSubLower} then
        let
          hit = fixedSubWildcardsByLower.${fixedSubLower};
          slots = hit.meta.slots or null;
        in
        if slots == null then
          {
            found = true;
            canonical = "${hit.canonical}.${key}";
            inherit (hit) meta;
            error = null;
          }
        else if elem keyLower (map toLower slots) then
          {
            found = true;
            canonical = "${hit.canonical}.${key}";
            inherit (hit) meta;
            error = null;
          }
        else
          {
            found = false;
            canonical = null;
            meta = null;
            error = "unknown slot `${key}` for `${hit.canonical}`${str.didYouMean slots key} (expected one of ${str.oneOf slots})";
          }
      else if subPatternsByLower ? ${patLower} then
        let
          hit = subPatternsByLower.${patLower};
        in
        {
          found = true;
          inherit (hit) canonical meta;
          error = null;
        }
      else if inheritSubsectionsByLower ? ${secLower} then
        let
          inh = inheritSubsectionsByLower.${secLower};
        in
        if keysByLower ? ${inheritKeyLower} then
          let
            hit = keysByLower.${inheritKeyLower};
          in
          {
            found = true;
            canonical = "${section}.${subsection}.${key}";
            inherit (hit) meta;
            error = null;
          }
        else if inh.meta.allowExtraKeys or false then
          {
            found = true;
            canonical = "${section}.${subsection}.${key}";
            meta = {
              type = "string";
            };
            error = null;
          }
        else
          let
            sameSec = keysInSection secLower;
            suggestion = str.didYouMean sameSec "${section}.${key}";
          in
          {
            found = false;
            canonical = null;
            meta = null;
            error = "unknown key `${key}` under `${section}.\"${subsection}\"`${suggestion}";
          }
      else
        let
          sameSub = subPatternsInSection secLower;
          suggestion =
            if sameSub != [ ] then
              str.didYouMean sameSub "${section}.*.${key}"
            else
              str.didYouMean allSubPatternNames "${section}.*.${key}";
        in
        {
          found = false;
          canonical = null;
          meta = null;
          error = "unknown key `${section}.\"${subsection}\".${key}`${suggestion}";
        };

  # Verify every `type` referenced in the schema has a parser in parsers.nix.
  referencedTypes =
    map (m: m.type) (attrValues keys)
    ++ map (m: m.type) (attrValues subsectionPatterns)
    ++ map (m: m.type) (attrValues sectionWildcards)
    ++ map (m: m.type) (attrValues fixedSubsectionWildcards);

  missing = attrNames (
    builtins.removeAttrs (listToAttrs (
      map (t: {
        name = t;
        value = null;
      }) referencedTypes
    )) (attrNames parsers)
  );
in
{
  inherit
    allSchemas
    supportedVersions
    raw
    keys
    subsectionPatterns
    sectionWildcards
    fixedSubsectionWildcards
    inheritSubsections
    parsers
    resolve
    missing
    ;
  version = resolvedVersion;
  gitVersion = raw.gitVersion or resolvedVersion;
}
