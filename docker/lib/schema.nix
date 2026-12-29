# Load versioned Docker daemon.json schemas and expose version-aware lookup
# and completeness checking.
{ lib }:
let
  parsers = import ./parsers.nix { inherit lib; };

  inherit (builtins)
    attrNames
    elem
    elemAt
    filter
    fromJSON
    listToAttrs
    match
    readDir
    readFile
    ;
  inherit (lib)
    concatMap
    optional
    sort
    ;

  schemaDir = ../schema;

  # Discover all `docker-<major>.json` files in ../schema.
  entries = readDir schemaDir;
  versionFiles = concatMap (
    name:
    let
      m = match "docker-([0-9]+)[.]json" name;
    in
    optional (m != null) {
      version = elemAt m 0;
      file = schemaDir + "/${name}";
    }
  ) (attrNames entries);

  sortedFiles = sort (a: b: builtins.fromJSON a.version < builtins.fromJSON b.version) versionFiles;
  versions = map (f: f.version) sortedFiles;

  rawSchemas = listToAttrs (
    map (f: {
      name = f.version;
      value = fromJSON (readFile f.file);
    }) sortedFiles
  );
in
version:
let
  vs = toString version;
  raw =
    if rawSchemas ? ${vs} then
      rawSchemas.${vs}
    else
      throw "typed-docker.nix: unsupported Docker schema version `${vs}` (supported: ${lib.concatStringsSep ", " versions})";

  options = lib.mapAttrs (k: spec: spec // { key = k; }) raw.options;

  # First shipped version > `vs` that has option `name`.
  introducedIn =
    name:
    let
      newer = filter (v: builtins.fromJSON v > builtins.fromJSON vs) versions;
    in
    lib.findFirst (v: rawSchemas.${v}.options ? ${name}) null newer;

  # First shipped version <= `vs` where option `name` disappeared after being
  # present in an earlier shipped version.
  removedIn =
    name:
    let
      older = filter (v: builtins.fromJSON v < builtins.fromJSON vs) versions;
      existedBefore = lib.any (v: rawSchemas.${v}.options ? ${name}) older;
    in
    if !existedBefore then
      null
    else
      let
        upToNow = filter (v: builtins.fromJSON v <= builtins.fromJSON vs) versions;
      in
      lib.findFirst (v: !(rawSchemas.${v}.options ? ${name})) null (lib.drop 1 upToNow);

  # Every option's `type` must have a matching entry in `parsers.byType`.
  missing = filter (k: !(parsers.byType ? ${options.${k}.type})) (attrNames options);
in
{
  version = vs;
  dockerVersion = raw.dockerVersion;
  inherit
    versions
    options
    introducedIn
    removedIn
    missing
    parsers
    ;
}
