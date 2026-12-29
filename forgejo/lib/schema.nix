# Load a versioned Forgejo schema and resolve section/key names (including
# dynamic subsections like `log.<logger>`, `storage.<name>`, `queue.<name>`,
# `cron.<task>`, `markup.<name>`, `markup.sanitizer.<name>`, `funding.<name>`).
{ lib }:
version:
let
  str = import ../../lib/strings.nix { inherit lib; };
  inherit (builtins)
    attrNames
    attrValues
    elemAt
    filter
    fromJSON
    listToAttrs
    map
    match
    pathExists
    readDir
    readFile
    stringLength
    ;
  inherit (lib)
    concatMap
    findFirst
    hasPrefix
    removePrefix
    sort
    toLower
    versionOlder
    ;

  versions = sort versionOlder (
    map (f: elemAt (match "forgejo-([0-9]+)\\.json" f) 0) (
      filter (str.matches "forgejo-[0-9]+\\.json") (attrNames (readDir ../schema))
    )
  );

  load = v: fromJSON (readFile (../schema + "/forgejo-${v}.json"));

  raw =
    if pathExists (../schema + "/forgejo-${version}.json") then
      load version
    else
      throw "typed-forgejo.nix: no schema for Forgejo ${toString version}; supported versions are ${str.oneOf versions}";

  parsers = import ./parsers.nix {
    inherit lib;
    schema = raw;
  };

  # Longest dynamic prefixes first so `markup.sanitizer` matches before `markup`.
  dynamicPrefixes = sort (a: b: stringLength a > stringLength b) (attrNames raw.dynamicSections);

  # Case-insensitive lookup for static sections (`default` -> `DEFAULT`).
  staticByLower = listToAttrs (
    map (name: {
      name = toLower name;
      value = name;
    }) (attrNames raw.sections)
  );

  validSubName = s: s != "" && str.matches "[A-Za-z0-9_.-]+" s;

  resolveSectionIn =
    schemaData: name:
    let
      low = toLower name;
      byLower = listToAttrs (
        map (n: {
          name = toLower n;
          value = n;
        }) (attrNames schemaData.sections)
      );
      canon = byLower.${low} or null;
      dynPrefixes = sort (a: b: stringLength a > stringLength b) (attrNames schemaData.dynamicSections);
      matchedPrefix = findFirst (p: hasPrefix "${p}." low) null dynPrefixes;
    in
    if canon != null then
      schemaData.sections.${canon}
      // {
        canonical = canon;
        dynamic = false;
        dynamicPrefix = null;
        invalidSubName = null;
      }
    else if matchedPrefix != null then
      let
        # Preserve suffix case while canonicalizing the prefix to lowercase.
        suffix = builtins.substring (stringLength matchedPrefix + 1) (
          stringLength name - stringLength matchedPrefix - 1
        ) name;
      in
      {
        freeform = false;
        keys = schemaData.dynamicSections.${matchedPrefix}.keys;
        canonical = "${matchedPrefix}.${suffix}";
        dynamic = true;
        dynamicPrefix = matchedPrefix;
        invalidSubName = if validSubName suffix then null else suffix;
      }
    else
      null;

  resolveSection =
    name:
    let
      low = toLower name;
      canon = staticByLower.${low} or null;
      matchedPrefix = findFirst (p: hasPrefix "${p}." low) null dynamicPrefixes;
    in
    if canon != null then
      raw.sections.${canon}
      // {
        canonical = canon;
        dynamic = false;
        dynamicPrefix = null;
        invalidSubName = null;
      }
    else if matchedPrefix != null then
      let
        suffix = builtins.substring (stringLength matchedPrefix + 1) (
          stringLength name - stringLength matchedPrefix - 1
        ) name;
      in
      {
        freeform = false;
        keys = raw.dynamicSections.${matchedPrefix}.keys;
        canonical = "${matchedPrefix}.${suffix}";
        dynamic = true;
        dynamicPrefix = matchedPrefix;
        invalidSubName = if validSubName suffix then null else suffix;
      }
    else
      null;

  resolveKey =
    sectionSpec: key:
    if sectionSpec.freeform then
      {
        type = "string";
        default = "";
        canonical = key;
        freeform = true;
      }
    else
      let
        byLower = listToAttrs (
          map (k: {
            name = toLower k;
            value = k;
          }) (attrNames sectionSpec.keys)
        );
        canon = byLower.${toLower key} or null;
      in
      if canon == null then
        null
      else
        sectionSpec.keys.${canon}
        // {
          canonical = canon;
          freeform = false;
        };

  # First supported version > current that has `section`, or null.
  sectionIntroducedIn =
    section:
    let
      hasIn = v: resolveSectionIn (load v) section != null;
      having = filter (v: versionOlder version v && hasIn v) versions;
    in
    if having == [ ] then null else lib.head having;

  # First supported version > current that has `section.key`, or null.
  keyIntroducedIn =
    section: key:
    let
      hasIn =
        v:
        let
          sec = resolveSectionIn (load v) section;
        in
        sec != null && resolveKey sec key != null;
      having = filter (v: versionOlder version v && hasIn v) versions;
    in
    if having == [ ] then null else lib.head having;

  allSpecs =
    concatMap (s: attrValues s.keys) (attrValues raw.sections)
    ++ concatMap (s: attrValues s.keys) (attrValues raw.dynamicSections);

  # Value types referenced by the schema that have no parser; must be empty.
  missing = attrNames (
    builtins.removeAttrs (listToAttrs (
      map (spec: {
        name = spec.type;
        value = null;
      }) allSpecs
    )) (attrNames parsers.valueTypes)
  );
in
{
  inherit
    version
    versions
    raw
    parsers
    resolveSection
    resolveKey
    sectionIntroducedIn
    keyIntroducedIn
    dynamicPrefixes
    missing
    ;

  sections = raw.sections;
  dynamicSections = raw.dynamicSections;
  sectionNames = attrNames raw.sections;
}
