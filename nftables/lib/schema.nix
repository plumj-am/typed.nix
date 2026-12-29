# Load the generated nftables schema JSON.
{ lib }:
let
  raw = builtins.fromJSON (builtins.readFile ../schema/nftables-1.1.7.json);
in
{
  inherit (raw)
    schemaVersion
    nftablesVersion
    families
    chainTypes
    hooks
    familyTypeHooks
    priorities
    policies
    setFlags
    datatypes
    mapValueTypes
    ;
}
