# Load and query versioned nginx directive schemas (`schema/nginx-<ver>.json`).
{ lib }:
let
  inherit (builtins)
    attrNames
    elem
    elemAt
    filter
    match
    readDir
    readFile
    ;
  inherit (lib)
    sort
    versionOlder
    ;

  schemaDir = ../schema;

  versionFiles = filter (n: match "nginx-[0-9]+\\.[0-9]+\\.json" n != null) (
    attrNames (readDir schemaDir)
  );

  versions = sort versionOlder (
    map (n: elemAt (match "nginx-([0-9]+\\.[0-9]+)\\.json" n) 0) versionFiles
  );

  loadRaw = ver: builtins.fromJSON (readFile (schemaDir + "/nginx-${ver}.json"));
in
ver:
if !elem ver versions then
  throw "typed-nginx.nix: unsupported nginx schema version `${ver}`; available: ${lib.concatStringsSep ", " versions}"
else
  let
    raw = loadRaw ver;
    directives = raw.directives;

    # Resolve the effective directive spec for a given context (applying
    # contextSpecs overrides when a directive differs across contexts, e.g.
    # `server` in `http` vs `upstream`).
    specForContext =
      name: ctx:
      let
        d = directives.${name} or null;
      in
      if d == null then
        null
      else if (d ? contextSpecs) && (d.contextSpecs ? ${ctx}) then
        d // d.contextSpecs.${ctx}
      else
        d;
  in
  {
    version = raw.version;
    inherit
      versions
      raw
      directives
      specForContext
      ;
    directiveNames = attrNames directives;
    resolveDirective = name: directives.${name} or null;
  }
