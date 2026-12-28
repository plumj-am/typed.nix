# Load the generated udev rule schema and wire in eval-time parsers.
{ lib }:
let
  raw = builtins.fromJSON (builtins.readFile ../schema/udev.json);
  parsers = import ./parsers.nix {
    inherit lib;
    inherit (raw) enums;
  };
in
{
  inherit raw;
  inherit (raw)
    schemaVersion
    verifiedWithSystemd
    keys
    removedKeys
    enums
    ;
  inherit (parsers) attrParsers valueParsers;
}
