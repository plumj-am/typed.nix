# Load a versioned Podman configuration schema (`podman-<major>.<minor>.json`).
{ lib }:
version:
let
  str = import ../../lib/strings.nix { inherit lib; };
  inherit (builtins)
    attrNames
    elemAt
    filter
    fromJSON
    match
    pathExists
    readDir
    readFile
    ;
  inherit (lib) sort versionOlder;

  versions = sort versionOlder (
    map (f: elemAt (match "podman-([0-9]+\\.[0-9]+)\\.json" f) 0) (
      filter (str.matches "podman-[0-9]+\\.[0-9]+\\.json") (attrNames (readDir ../schema))
    )
  );

  load = v: fromJSON (readFile (../schema + "/podman-${v}.json"));

  raw =
    if pathExists (../schema + "/podman-${version}.json") then
      load version
    else
      throw "typed-podman.nix: no schema for Podman ${toString version}; supported versions are ${str.oneOf versions}";
in
{
  inherit
    version
    versions
    raw
    ;
  inherit (raw)
    sourceVersion
    containers
    storage
    registries
    ;
}
