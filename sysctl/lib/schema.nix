# Load a versioned Linux kernel schema and resolve sysctl keys (including
# interface wildcards) and kernelParams to validators.
{ lib }:
version:
let
  str = import ./strings.nix { inherit lib; };
  inherit (builtins)
    attrNames
    attrValues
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
    sort
    versionOlder
    ;

  versions = sort versionOlder (
    map (f: elemAt (match "linux-([0-9]+\\.[0-9]+)\\.json" f) 0) (
      filter (str.matches "linux-[0-9]+\\.[0-9]+\\.json") (attrNames (readDir ../schema))
    )
  );

  load = v: fromJSON (readFile (../schema + "/linux-${v}.json"));

  raw =
    if pathExists (../schema + "/linux-${version}.json") then
      load version
    else
      throw "sysctl.nix: no schema for Linux ${toString version}; supported versions are ${str.oneOf versions}";

  parsers = import ./parsers.nix {
    inherit lib;
    schema = raw;
  };

  # Match wildcard interface sysctl keys like:
  #   net.ipv4.conf.<iface>.<leaf>
  #   net.ipv4.neigh.<iface>.<leaf>
  #   net.ipv6.conf.<iface>.<leaf>
  #   net.ipv6.neigh.<iface>.<leaf>
  parseWildcardKey =
    key:
    let
      m = match "(net\\.ipv[46]\\.(conf|neigh))\\.([^.]+)\\.([^.]+)" key;
    in
    if m == null then
      null
    else
      {
        prefix = elemAt m 0;
        iface = elemAt m 2;
        leaf = elemAt m 3;
        pattern = "${elemAt m 0}.<iface>.${elemAt m 3}";
      };

  resolveSysctlIn =
    sysctlMap: key:
    if sysctlMap ? ${key} then
      sysctlMap.${key}
      // {
        canonical = key;
        pattern = key;
        iface = null;
        invalidInterface = null;
      }
    else
      let
        w = parseWildcardKey key;
      in
      if w != null && sysctlMap ? ${w.pattern} then
        if str.isValidInterfaceName w.iface then
          sysctlMap.${w.pattern}
          // {
            canonical = key;
            inherit (w) pattern iface;
            invalidInterface = null;
          }
        else
          sysctlMap.${w.pattern}
          // {
            canonical = key;
            inherit (w) pattern iface;
            invalidInterface = w.iface;
          }
      else
        null;

  resolveSysctl = resolveSysctlIn raw.sysctl;

  resolveKernelParam =
    key:
    if raw.kernelParams ? ${key} then
      raw.kernelParams.${key} // { canonical = key; }
    else
      null;

  sysctlIntroducedIn =
    key:
    let
      hasIn = v: resolveSysctlIn (load v).sysctl key != null;
      having = filter (v: versionOlder version v && hasIn v) versions;
    in
    if having == [ ] then null else lib.head having;

  sysctlRemovedAfter =
    key:
    let
      hasIn = v: resolveSysctlIn (load v).sysctl key != null;
      having = filter (v: versionOlder v version && hasIn v) versions;
    in
    if having == [ ] then null else lib.last having;

  kernelParamIntroducedIn =
    key:
    let
      hasIn = v: (load v).kernelParams ? ${key};
      having = filter (v: versionOlder version v && hasIn v) versions;
    in
    if having == [ ] then null else lib.head having;

  missingSysctlParsers = attrNames (
    builtins.removeAttrs (listToAttrs (
      map (spec: {
        name = spec.parser;
        value = null;
      }) (attrValues raw.sysctl)
    )) (attrNames parsers.sysctl)
  );

  missingKernelParamParsers = attrNames (
    builtins.removeAttrs (listToAttrs (
      map (spec: {
        name = spec.parser;
        value = null;
      }) (attrValues raw.kernelParams)
    )) (attrNames parsers.kernelParams)
  );
in
{
  inherit
    version
    versions
    raw
    parsers
    resolveSysctl
    resolveKernelParam
    sysctlIntroducedIn
    sysctlRemovedAfter
    kernelParamIntroducedIn
    parseWildcardKey
    ;

  sysctl = raw.sysctl;
  kernelParams = raw.kernelParams;

  # Parser keys referenced by the schema that have no validator; must be empty.
  missing =
    map (p: "sysctl:${p}") missingSysctlParsers
    ++ map (p: "kernelParams:${p}") missingKernelParamParsers;
}
