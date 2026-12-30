# Load the generated WireGuard schema JSON.
{ ... }:
let
  raw = builtins.fromJSON (builtins.readFile ../schema/wireguard-1.0.20260223.json);
in
{
  inherit (raw)
    schemaVersion
    wireguardToolsVersion
    constraints
    wgKeys
    wgQuickKeys
    sections
    ;

  interfaceKeys = raw.sections.Interface;
  peerKeys = raw.sections.Peer;
}
