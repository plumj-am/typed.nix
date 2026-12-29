# Sudoers schema loader for typed-sudoers.nix.
{ lib }:
let
  raw = builtins.fromJSON (builtins.readFile ../schema/sudo-1.9.17.json);
in
{
  inherit (raw)
    version
    scopes
    tags
    enums
    defaults
    ;

  defaultNames = builtins.attrNames raw.defaults;

  reservedAliasNames = [
    "ALL"
    "Defaults"
    "User_Alias"
    "Runas_Alias"
    "Host_Alias"
    "Cmnd_Alias"
  ]
  ++ raw.tags;

  scopeSigils = {
    global = "";
    host = "@";
    user = ":";
    cmnd = "!";
    runas = ">";
  };
}
