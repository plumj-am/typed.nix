# Load a versioned tmux schema and resolve options to validators.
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
    hasPrefix
    sort
    versionOlder
    ;

  versions = sort versionOlder (
    map (f: elemAt (match "tmux-([0-9]+\\.[0-9]+[a-z]?)\\.json" f) 0) (
      filter (str.matches "tmux-[0-9]+\\.[0-9]+[a-z]?\\.json") (attrNames (readDir ../schema))
    )
  );

  load = v: fromJSON (readFile (../schema + "/tmux-${v}.json"));

  raw =
    if pathExists (../schema + "/tmux-${version}.json") then
      load version
    else
      throw "typed-tmux.nix: no schema for tmux ${toString version}; supported versions are ${str.oneOf versions}";

  # Resolve an option name (including aliases from `options_other_names` and
  # `@user-option` custom options).
  resolveOption =
    name:
    if hasPrefix "@" name && builtins.stringLength name > 1 then
      {
        canonical = name;
        type = "string";
        scopes = [
          "server"
          "session"
          "window"
          "pane"
        ];
        isArray = false;
        isHook = false;
        isStyle = false;
        isColour = false;
        isUserOption = true;
      }
    else
      let
        canonical = raw.aliases.${name} or name;
        spec = raw.options.${canonical} or null;
      in
      if spec == null then
        null
      else
        spec
        // {
          inherit canonical;
          isUserOption = false;
        };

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
    resolveOption
    ;

  options = raw.options;
  aliases = raw.aliases;
  namedColours = raw.namedColours;
  keyTables = raw.keyTables;

  # First supported version > current that has `name`, or null.
  introducedIn =
    name:
    let
      hasIn =
        v:
        let
          s = load v;
          canon = s.aliases.${name} or name;
        in
        s.options ? ${canon};
      having = filter (v: versionOlder version v && hasIn v) versions;
    in
    if having == [ ] then null else lib.head having;

  # Option types referenced by the schema that have no validator; must be empty.
  missing = attrNames (
    builtins.removeAttrs (listToAttrs (
      map (spec: {
        name = spec.type;
        value = null;
      }) (builtins.attrValues raw.options)
    )) (attrNames parsers)
  );
}
