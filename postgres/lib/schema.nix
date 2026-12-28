# Load a versioned PostgreSQL schema and resolve GUC names to validators.
{ lib }:
version:
let
  str = import ./strings.nix { inherit lib; };
  inherit (builtins)
    attrNames
    elemAt
    filter
    fromJSON
    listToAttrs
    map
    match
    pathExists
    readDir
    readFile
    ;
  inherit (lib)
    sort
    toLower
    versionOlder
    ;

  versions = sort versionOlder (
    map (f: elemAt (match "postgres-([0-9]+)\\.json" f) 0) (
      filter (str.matches "postgres-[0-9]+\\.json") (attrNames (readDir ../schema))
    )
  );

  load = v: fromJSON (readFile (../schema + "/postgres-${v}.json"));

  raw =
    if pathExists (../schema + "/postgres-${version}.json") then
      load version
    else
      throw "postgres.nix: no schema for PostgreSQL ${toString version}; supported versions are ${str.oneOf versions}";

  # PostgreSQL GUC names are case-insensitive; canonical form is lowercase.
  canonicalByLower = listToAttrs (
    map (name: {
      name = toLower name;
      value = name;
    }) (attrNames raw.directives)
  );

  resolveDirective =
    name:
    let
      canon = canonicalByLower.${toLower name} or null;
    in
    if canon == null then
      null
    else
      raw.directives.${canon} // { canonical = canon; };

  parsers = import ./parsers.nix {
    inherit lib;
    schema = raw;
  };
in
{
  inherit
    version
    versions
    raw
    parsers
    resolveDirective
    ;

  directives = raw.directives;

  # First supported version > current that has `name` (case-insensitive), or null.
  introducedIn =
    name:
    let
      low = toLower name;
      hasIn = v: (load v).directives ? ${low};
      having = filter (v: versionOlder version v && hasIn v) versions;
    in
    if having == [ ] then null else lib.head having;

  # If `name` existed in an older version < current and is absent in current,
  # return the first version where it was removed, or null.
  removedIn =
    name:
    let
      low = toLower name;
      hasIn = v: (load v).directives ? ${low};
      olderHaving = filter (v: versionOlder v version && hasIn v) versions;
      # Find the first version after the last version that had it.
      lastHad = lib.last olderHaving;
      afterLast = filter (v: versionOlder lastHad v && !hasIn v) versions;
    in
    if olderHaving == [ ] || hasIn version || afterLast == [ ] then
      null
    else
      lib.head afterLast;

  # GUC types referenced by the schema that have no parser; must be empty.
  missing = attrNames (
    builtins.removeAttrs (listToAttrs (
      map (spec: {
        name = spec.type;
        value = null;
      }) (builtins.attrValues raw.directives)
    )) (attrNames parsers.gucTypes)
  );
}
