# Load a versioned systemd tmpfiles.d schema from `tmpfiles/schema/`.
{ lib }:
version:
let
  str = import ../../lib/strings.nix { inherit lib; };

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
    versionOlder
    ;

  versions = sort versionOlder (
    map (f: elemAt (match "systemd-([0-9]+(\\.[0-9]+)*)\\.json" f) 0) (
      filter (str.matches "systemd-[0-9]+(\\.[0-9]+)*\\.json") (attrNames (readDir ../schema))
    )
  );

  load = v: fromJSON (readFile (../schema + "/systemd-${v}.json"));

  raw =
    if pathExists (../schema + "/systemd-${version}.json") then
      load version
    else
      throw "typed-tmpfiles.nix: no schema for systemd version ${toString version}; supported versions are ${str.oneOf versions}";

  modifierFields = listToAttrs (
    map (ch: {
      name = raw.modifiers.${ch}.field;
      value = ch;
    }) (attrNames raw.modifiers)
  );
in
{
  inherit
    version
    versions
    raw
    modifierFields
    ;

  inherit (raw)
    source
    modifiers
    chattrFlags
    ageByFlags
    pathSpecifiers
    specifiers
    types
    ;
}
