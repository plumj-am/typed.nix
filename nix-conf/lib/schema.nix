# Load a versioned/dialect nix.conf schema and resolve setting names, aliases,
# `extra-*` prefixes, and cross-version / cross-implementation hints.
{ lib }:
{
  impl ? "nix",
  version ? null,
}:
let
  str = import ./strings.nix { inherit lib; };
  inherit (builtins)
    attrNames
    concatLists
    elem
    elemAt
    filter
    fromJSON
    head
    listToAttrs
    map
    match
    pathExists
    readDir
    readFile
    ;

  schemaFiles = filter (str.matches "[a-z]+-[0-9]+[.][0-9]+[.]json") (attrNames (readDir ../schema));

  allSchemas = map (
    f:
    let
      m = match "([a-z]+)-([0-9]+[.][0-9]+)[.]json" f;
    in
    {
      impl = elemAt m 0;
      version = elemAt m 1;
      file = ../schema + "/${f}";
    }
  ) schemaFiles;

  implDisplay =
    i:
    if i == "nix" then
      "CppNix"
    else if i == "lix" then
      "Lix"
    else if i == "determinate" then
      "Determinate Nix"
    else
      i;

  versionsFor =
    i: lib.sort str.versionOlder (map (s: s.version) (filter (s: s.impl == i) allSchemas));

  supportedImpls = lib.unique (map (s: s.impl) allSchemas);

  implVersions = versionsFor impl;

  resolvedVersion =
    if implVersions == [ ] then
      throw "typed-nix-conf.nix: unknown implementation `${impl}`; supported implementations are ${str.oneOf supportedImpls}"
    else if version == null then
      lib.last implVersions
    else
      version;

  schemaPath = ../schema + "/${impl}-${resolvedVersion}.json";

  loadRaw = p: fromJSON (readFile p);

  raw =
    if pathExists schemaPath then
      loadRaw schemaPath
    else
      throw "typed-nix-conf.nix: no schema for ${impl} ${resolvedVersion}; supported versions for ${impl} are ${str.oneOf implVersions}";

  # Build alias -> canonical setting name map.
  aliases = listToAttrs (
    concatLists (
      lib.mapAttrsToList (
        canonical: meta:
        map (alias: {
          name = alias;
          value = canonical;
        }) (meta.aliases or [ ])
      ) raw.settings
    )
  );

  allKnownNames =
    attrNames raw.settings
    ++ attrNames aliases
    ++ map (n: "extra-${n}") (filter (n: raw.settings.${n}.appendable) (attrNames raw.settings));

  # Cross-implementation lookup for experimental features.
  featureAvailableIn =
    feat:
    let
      matching = filter (
        s:
        !(s.impl == impl && s.version == resolvedVersion) && elem feat (loadRaw s.file).experimentalFeatures
      ) allSchemas;
      byImpl = lib.groupBy (s: s.impl) matching;
    in
    lib.mapAttrsToList (
      i: ss:
      let
        vs = lib.sort str.versionOlder (map (s: s.version) ss);
      in
      "${implDisplay i} ${head vs}${if builtins.length vs > 1 then "+" else ""}"
    ) byImpl;

  parsers = import ./parsers.nix {
    inherit lib featureAvailableIn;
    schema = raw;
  };

  # Resolve a setting name (canonical, alias, or `extra-<name>` / `extra-<alias>`).
  resolve =
    name:
    let
      isExtra = lib.hasPrefix "extra-" name;
      base = if isExtra then lib.removePrefix "extra-" name else name;
      canonical =
        if raw.settings ? ${base} then
          base
        else if aliases ? ${base} then
          aliases.${base}
        else
          null;
      meta = if canonical == null then null else raw.settings.${canonical};
      isAlias = canonical != null && base != canonical;
    in
    if canonical == null then
      {
        found = false;
        inherit isExtra base;
        canonical = null;
        isAlias = false;
        meta = null;
        error = null;
      }
    else if isExtra && !meta.appendable then
      {
        found = false;
        inherit
          isExtra
          base
          canonical
          isAlias
          meta
          ;
        error = "`${canonical}` is a scalar setting and does not support the `extra-` prefix";
      }
    else
      {
        found = true;
        inherit
          isExtra
          base
          canonical
          isAlias
          meta
          ;
        error = null;
      };

  # First newer version of the same implementation that has `name` (canonical or alias).
  introducedIn =
    name:
    let
      base = if lib.hasPrefix "extra-" name then lib.removePrefix "extra-" name else name;
      hasSetting =
        s:
        let
          r = loadRaw s.file;
          hasAlias = lib.any (m: elem base (m.aliases or [ ])) (builtins.attrValues r.settings);
        in
        r.settings ? ${base} || hasAlias;
      newer = filter (
        s: s.impl == impl && str.versionNewer s.version resolvedVersion && hasSetting s
      ) allSchemas;
      sorted = lib.sort (a: b: str.versionOlder a.version b.version) newer;
    in
    if sorted == [ ] then null else (head sorted).version;

  # Other implementations where `name` exists (cross-dialect hints).
  availableIn =
    name:
    let
      base = if lib.hasPrefix "extra-" name then lib.removePrefix "extra-" name else name;
      hasSetting =
        s:
        let
          r = loadRaw s.file;
          hasAlias = lib.any (m: elem base (m.aliases or [ ])) (builtins.attrValues r.settings);
        in
        r.settings ? ${base} || hasAlias;
      other = filter (s: s.impl != impl && hasSetting s) allSchemas;
      byImpl = lib.groupBy (s: s.impl) other;
    in
    lib.mapAttrsToList (
      i: ss:
      let
        vs = lib.sort str.versionOlder (map (s: s.version) ss);
      in
      "${implDisplay i} ${head vs}${if builtins.length vs > 1 then "+" else ""}"
    ) byImpl;

  # Parser keys referenced in this schema that have no validator in parsers.nix (must be []).
  missing = attrNames (
    builtins.removeAttrs (listToAttrs (
      map (m: {
        name = m.parser;
        value = null;
      }) (builtins.attrValues raw.settings)
    )) (attrNames parsers)
  );
in
{
  inherit
    impl
    implDisplay
    allSchemas
    supportedImpls
    versionsFor
    raw
    aliases
    allKnownNames
    parsers
    resolve
    introducedIn
    availableIn
    featureAvailableIn
    missing
    ;
  version = resolvedVersion;
  settings = raw.settings;
  experimentalFeatures = raw.experimentalFeatures;
}
