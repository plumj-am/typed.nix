# Load a versioned OpenSSH schema (`openssh-<ver>.json` or `client-<ver>.json`)
# and resolve directives to validators.
{
  lib,
  prefix ? "openssh",
}:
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
    map (f: elemAt (match "${prefix}-([0-9]+\\.[0-9]+)\\.json" f) 0) (
      filter (str.matches "${prefix}-[0-9]+\\.[0-9]+\\.json") (attrNames (readDir ../schema))
    )
  );

  load = v: fromJSON (readFile (../schema + "/${prefix}-${v}.json"));

  raw =
    if pathExists (../schema + "/${prefix}-${version}.json") then
      load version
    else
      throw "typed-openssh.nix: no ${prefix} schema for OpenSSH ${toString version}; supported versions are ${str.oneOf versions}";

  # OpenSSH keywords are case-insensitive; map lowercase -> canonical PascalCase.
  canonicalByLower = listToAttrs (
    map (name: {
      name = toLower name;
      value = name;
    }) (attrNames raw.directives)
  );

  matchCriteriaByLower = listToAttrs (
    map (name: {
      name = toLower name;
      value = name;
    }) (attrNames raw.matchCriteria)
  );

  resolveDirective =
    name:
    let
      canon = canonicalByLower.${toLower name} or null;
    in
    if canon == null then null else raw.directives.${canon} // { canonical = canon; };

  resolveMatchCriterion =
    name:
    let
      canon = matchCriteriaByLower.${toLower name} or null;
    in
    if canon == null then null else raw.matchCriteria.${canon} // { canonical = canon; };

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
    resolveMatchCriterion
    ;

  directives = raw.directives;
  matchCriteria = raw.matchCriteria;

  # First supported version > current that has `name` (case-insensitive), or null.
  introducedIn =
    name:
    let
      low = toLower name;
      hasIn =
        v:
        let
          d = (load v).directives;
        in
        lib.any (k: toLower k == low) (attrNames d);
      having = filter (v: versionOlder version v && hasIn v) versions;
    in
    if having == [ ] then null else lib.head having;

  # First supported version > current that supports Match criterion `name`, or null.
  matchCriterionIntroducedIn =
    name:
    let
      low = toLower name;
      hasIn =
        v:
        let
          mc = (load v).matchCriteria;
        in
        lib.any (k: toLower k == low) (attrNames mc);
      having = filter (v: versionOlder version v && hasIn v) versions;
    in
    if having == [ ] then null else lib.head having;

  # Parser keys referenced by the schema that have no validator; must be empty.
  missing = attrNames (
    builtins.removeAttrs (listToAttrs (
      map (spec: {
        name = spec.parser;
        value = null;
      }) (builtins.attrValues raw.directives)
    )) (attrNames parsers)
  );
}
