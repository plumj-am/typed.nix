# Whole-configuration cross-checks and security/operational warnings for
# Valkey / Redis (`valkey.conf`).
{ lib, schema }:
let
  inherit (builtins)
    elem
    filter
    isList
    ;
  inherit (lib)
    hasPrefix
    optional
    optionals
    removePrefix
    toLower
    ;

  parsers = schema.parsers;

  # Get the last raw string value for a canonical directive (or null).
  getVal =
    settings: name:
    if !(settings ? ${name}) then
      null
    else
      let
        v = settings.${name};
      in
      if isList v then (if v == [ ] then null else lib.last v) else v;

  isTrue = v: v != null && toLower v == "yes";
  isFalse = v: v != null && toLower v == "no";
  isNonEmpty = v: v != null && v != "" && v != "\"\"" && v != "''";

  # Loopback addresses (IPv4 127.0.0.0/8, IPv6 ::1, localhost), ignoring optional `-` prefix.
  isLoopbackAddr =
    tok:
    let
      addr = toLower (if hasPrefix "-" tok then removePrefix "-" tok else tok);
    in
    addr == "127.0.0.1" || hasPrefix "127." addr || addr == "::1" || addr == "localhost";

  # True if `bind` exposes Valkey on a non-loopback interface (including wildcard
  # `0.0.0.0`, `::`, `*`, empty `bind ""`, or any non-loopback IP).
  bindExposesNonLoopback =
    bindRaw:
    if bindRaw == null then
      false
    else
      let
        toks = parsers.splitTokens bindRaw;
      in
      if toks == [ ] then
        true # empty `bind ""` listens on all interfaces
      else
        lib.any (t: !isLoopbackAddr t) toks;

  checkWhole =
    { settings }:
    let
      protectedMode = getVal settings "protected-mode";
      bind = getVal settings "bind";
      requirepass = getVal settings "requirepass";
      aclfile = getVal settings "aclfile";
      users = settings.user or [ ];
      hasAuth = isNonEmpty requirepass || isNonEmpty aclfile || users != [ ];
      hasInclude = (settings.include or [ ]) != [ ];

      tlsPortRaw = getVal settings "tls-port";
      tlsPort = if tlsPortRaw != null then parsers.parseInt tlsPortRaw else null;
      tlsCert = getVal settings "tls-cert-file";
      tlsKey = getVal settings "tls-key-file";
      tlsEnabled = tlsPort != null && tlsPort > 0;

      maxmemoryRaw = getVal settings "maxmemory";
      maxmemoryParsed = if maxmemoryRaw != null then (parsers.parseMemory maxmemoryRaw).value else null;
      maxmemorySet = maxmemoryParsed != null && maxmemoryParsed > 0;
      maxmemoryPolicy = getVal settings "maxmemory-policy";

      appendonly = getVal settings "appendonly";
      appendfsync = getVal settings "appendfsync";

      defragMinRaw = getVal settings "active-defrag-cycle-min";
      defragMaxRaw = getVal settings "active-defrag-cycle-max";
      defragMin = if defragMinRaw != null then parsers.parseInt defragMinRaw else null;
      defragMax = if defragMaxRaw != null then parsers.parseInt defragMaxRaw else null;

      defragLowRaw = getVal settings "active-defrag-threshold-lower";
      defragHighRaw = getVal settings "active-defrag-threshold-upper";
      defragLow = if defragLowRaw != null then parsers.parseInt defragLowRaw else null;
      defragHigh = if defragHighRaw != null then parsers.parseInt defragHighRaw else null;

      # Errors: configurations that Valkey itself will refuse to start with.
      tlsMissingCert = tlsEnabled && !isNonEmpty tlsCert;
      tlsMissingKey = tlsEnabled && !isNonEmpty tlsKey;

      errors = optionals (!hasInclude) (
        optional tlsMissingCert "`tls-port` is ${toString tlsPort} (> 0) without `tls-cert-file` configured"
        ++ optional tlsMissingKey "`tls-port` is ${toString tlsPort} (> 0) without `tls-key-file` configured"
      );

      warnings =
        # Security warning: protected-mode disabled on non-loopback interface without auth.
        optional (isFalse protectedMode && bindExposesNonLoopback bind && !hasAuth)
          "security warning: `protected-mode` is disabled with non-loopback `bind` (`${bind}`) and no `requirepass`, `aclfile`, or `user` ACL configured"
        # If `include` is present, downgrade missing TLS cert/key to warnings.
        ++ optionals hasInclude (
          optional tlsMissingCert "`tls-port` is ${toString tlsPort} (> 0) without `tls-cert-file` (ensure it is set in an included file)"
          ++ optional tlsMissingKey "`tls-port` is ${toString tlsPort} (> 0) without `tls-key-file` (ensure it is set in an included file)"
        )
        # maxmemory-policy set without maxmemory > 0.
        ++
          optional (maxmemoryPolicy != null && !maxmemorySet)
            "`maxmemory-policy` (`${maxmemoryPolicy}`) is set without `maxmemory` > 0; eviction policy has no effect until `maxmemory` is set"
        # appendfsync set when appendonly is explicitly false (or not enabled).
        ++
          optional (appendfsync != null && (isFalse appendonly || appendonly == null))
            "`appendfsync` (`${appendfsync}`) is set while `appendonly` is disabled; it has no effect until `appendonly = true`"
        # Active defrag cycle/threshold ordering.
        ++
          optional (defragMin != null && defragMax != null && defragMin > defragMax)
            "`active-defrag-cycle-min` (${toString defragMin}) is greater than `active-defrag-cycle-max` (${toString defragMax})"
        ++
          optional (defragLow != null && defragHigh != null && defragLow > defragHigh)
            "`active-defrag-threshold-lower` (${toString defragLow}) is greater than `active-defrag-threshold-upper` (${toString defragHigh})";
    in
    {
      inherit errors warnings;
    };
in
{
  inherit checkWhole;
}
