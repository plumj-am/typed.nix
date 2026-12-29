# Load a versioned fstab schema and resolve filesystem types and mount options.
{ lib }:
version:
let
  str = import ../../lib/strings.nix { inherit lib; };
  parsers = import ./parsers.nix { inherit lib; };

  inherit (builtins)
    attrNames
    attrValues
    elem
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
    concatMap
    hasPrefix
    sort
    unique
    versionOlder
    ;

  versions = sort versionOlder (
    map (f: elemAt (match "fstab-([0-9]+\\.[0-9]+)\\.json" f) 0) (
      filter (str.matches "fstab-[0-9]+\\.[0-9]+\\.json") (attrNames (readDir ../schema))
    )
  );

  load = v: fromJSON (readFile (../schema + "/fstab-${v}.json"));

  raw =
    if pathExists (../schema + "/fstab-${version}.json") then
      load version
    else
      throw "typed-fstab.nix: no schema for version ${toString version}; supported versions are ${str.oneOf versions}";

  fsAliases = raw.fsAliases or { };
  extraKnownFsTypes = raw.extraKnownFsTypes or [ ];

  canonicalFsType = fsType: fsAliases.${fsType} or fsType;

  # Whether fsType has a strict per-filesystem option table in the schema.
  hasStrictFsOptions =
    fsType:
    let
      c = canonicalFsType fsType;
    in
    raw.filesystems ? ${c};

  # Whether fsType is a known Linux filesystem type (strict table, alias, fuse.*, or extraKnownFsTypes).
  isKnownFsType =
    fsType:
    let
      c = canonicalFsType fsType;
    in
    raw.filesystems ? ${c} || elem fsType extraKnownFsTypes || hasPrefix "fuse." fsType;

  allKnownFsTypes = sort (a: b: a < b) (
    unique (attrNames raw.filesystems ++ attrNames fsAliases ++ extraKnownFsTypes)
  );

  fsOptionsFor =
    fsType:
    let
      c = canonicalFsType fsType;
    in
    if raw.filesystems ? ${c} then raw.filesystems.${c}.options else { };

  # Look up a mount option key for a given fsType.
  # Precedence: per-filesystem option (can override VFS e.g. tmpfs mode/uid/gid)
  # -> systemd x-systemd.* -> VFS/userspace.
  resolveOption =
    fsType: key:
    let
      fsOpts = fsOptionsFor fsType;
    in
    if fsOpts ? ${key} then
      fsOpts.${key} // { scope = "fs"; }
    else if raw.systemd ? ${key} then
      raw.systemd.${key} // { scope = "systemd"; }
    else if raw.vfs ? ${key} then
      raw.vfs.${key} // { scope = "vfs"; }
    else
      null;

  candidateOptionsFor =
    fsType:
    sort (a: b: a < b) (
      unique (attrNames (fsOptionsFor fsType) ++ attrNames raw.systemd ++ attrNames raw.vfs)
    );

  allSpecs =
    attrValues raw.vfs
    ++ attrValues raw.systemd
    ++ concatMap (fs: attrValues fs.options) (attrValues raw.filesystems);

  missing = attrNames (
    builtins.removeAttrs (listToAttrs (
      map (spec: {
        name = spec.parser;
        value = null;
      }) allSpecs
    )) (attrNames parsers)
  );
in
{
  inherit
    version
    versions
    raw
    parsers
    fsAliases
    canonicalFsType
    hasStrictFsOptions
    isKnownFsType
    allKnownFsTypes
    fsOptionsFor
    resolveOption
    candidateOptionsFor
    missing
    ;

  vfs = raw.vfs;
  systemd = raw.systemd;
  filesystems = raw.filesystems;
  contradictions = raw.contradictions or [ ];
}
