# Schema loader for typed-valkey.nix: reads `valkey/schema/valkey-<ver>.json`,
# resolves directives case-insensitively (including aliases and deprecated
# no-op directives), and verifies parser coverage.
{ lib }:
let
  inherit (builtins)
    attrNames
    elem
    filter
    listToAttrs
    mapAttrs
    readDir
    readFile
    ;
  inherit (lib)
    hasPrefix
    hasSuffix
    removePrefix
    removeSuffix
    sort
    toLower
    ;

  schemaDir = ../schema;

  # Discover all `valkey-<ver>.json` files in `valkey/schema/`.
  schemaFiles = filter (n: hasPrefix "valkey-" n && hasSuffix ".json" n) (
    attrNames (readDir schemaDir)
  );

  versions = sort (a: b: lib.versionOlder a b) (
    map (n: removePrefix "valkey-" (removeSuffix ".json" n)) schemaFiles
  );

  parsers = import ./parsers.nix { inherit lib; };

  loadVersion =
    version:
    let
      path = schemaDir + "/valkey-${version}.json";
      raw = builtins.fromJSON (readFile path);
      directives = raw.directives;
      aliases = raw.aliases or { };
      deprecated = raw.deprecated or [ ];

      # Case-insensitive index for directives, aliases, and deprecated names.
      directivesByLower = listToAttrs (
        map (name: {
          name = toLower name;
          value = directives.${name} // {
            canonical = name;
            isAlias = false;
            isDeprecated = false;
          };
        }) (attrNames directives)
      );

      aliasesByLower = listToAttrs (
        map (aliasName: {
          name = toLower aliasName;
          value = directives.${aliases.${aliasName}} // {
            canonical = aliases.${aliasName};
            aliasName = aliasName;
            isAlias = true;
            isDeprecated = false;
          };
        }) (attrNames aliases)
      );

      deprecatedByLower = listToAttrs (
        map (depName: {
          name = toLower depName;
          value = {
            canonical = depName;
            type = "string";
            default = null;
            allow_empty = true;
            isAlias = false;
            isDeprecated = true;
          };
        }) deprecated
      );

      allNames = attrNames directives ++ attrNames aliases;

      resolveDirective =
        name:
        let
          k = toLower name;
        in
        if directivesByLower ? ${k} then
          directivesByLower.${k}
        else if aliasesByLower ? ${k} then
          aliasesByLower.${k}
        else if deprecatedByLower ? ${k} then
          deprecatedByLower.${k}
        else
          null;

      # Check that every directive type in the JSON schema has a parser.
      missing = filter (name: !(parsers.types ? ${directives.${name}.type})) (attrNames directives);
    in
    {
      inherit
        version
        versions
        directives
        aliases
        deprecated
        allNames
        resolveDirective
        parsers
        missing
        ;
      valkeyVersion = raw.valkey_version or version;
    };
in
loadVersion
