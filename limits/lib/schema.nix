# Load a versioned Linux-PAM limits schema and expose its validators.
{ lib }:
version:
let
  str = import ./strings.nix { inherit lib; };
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
    ;
  inherit (lib)
    sort
    versionOlder
    ;

  versions = sort versionOlder (
    map (f: elemAt (match "pam-([0-9]+\\.[0-9]+\\.[0-9]+)\\.json" f) 0) (
      filter (str.matches "pam-[0-9]+\\.[0-9]+\\.[0-9]+\\.json") (attrNames (readDir ../schema))
    )
  );

  load = v: fromJSON (readFile (../schema + "/pam-${v}.json"));

  raw =
    if pathExists (../schema + "/pam-${version}.json") then
      load version
    else
      throw "typed-limits.nix: no schema for Linux-PAM ${toString version}; supported versions are ${str.oneOf versions}";

  parsers = import ./parsers.nix {
    inherit lib;
    schema = raw;
  };

  missingParsers = attrNames (
    builtins.removeAttrs (listToAttrs (
      map (spec: {
        name = spec.parser;
        value = null;
      }) (attrValues raw.items)
    )) (attrNames parsers.values)
  );
in
{
  inherit
    version
    versions
    raw
    parsers
    ;

  inherit (raw)
    types
    unlimitedKeywords
    items
    ;

  # Parser keys referenced by the schema that have no validator; must be empty.
  missing = missingParsers;
}
