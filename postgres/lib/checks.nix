# Whole-config semantic checks for postgresql.conf and pg_hba.conf.
{ lib, schema }:
let
  str = import ./strings.nix { inherit lib; };
  inherit (builtins)
    elem
    foldl'
    ;
  inherit (lib)
    imap0
    optional
    toLower
    ;

  # Determine the address family of a pg_hba address for shadowing analysis:
  # "all", "v4", "v6", or "other".
  addrFamily =
    addr:
    let
      a = toLower addr;
    in
    if a == "all" then
      "all"
    else if str.isIPv4 a || (str.isCIDR a && str.isIPv4 (lib.head (lib.splitString "/" a))) then
      "v4"
    else if str.isIPv6 a || (str.isCIDR a && str.isIPv6 (lib.head (lib.splitString "/" a))) then
      "v6"
    else
      "other";

  isCatchAllV4 = addr: addr == "0.0.0.0/0";
  isCatchAllV6 =
    addr:
    elem (toLower addr) [
      "::/0"
      "::0/0"
      "0:0:0:0:0:0:0:0/0"
    ];

  # Check if `earlier` pg_hba rule completely shadows `later`.
  shadows =
    earlier: later:
    let
      sameDb = earlier.database == "all" || earlier.database == later.database;
      sameUser = earlier.user == "all" || earlier.user == later.user;
    in
    if !(sameDb && sameUser) then
      false
    else if earlier.type == "local" then
      later.type == "local"
    else if later.type == "local" then
      false
    else
      let
        typeCovers = earlier.type == "host" || earlier.type == later.type;
        laterFam = addrFamily later.address;
        addrCovers =
          toLower earlier.address == "all"
          || earlier.address == later.address
          || (isCatchAllV4 earlier.address && laterFam == "v4")
          || (isCatchAllV6 earlier.address && laterFam == "v6");
      in
      typeCovers && addrCovers;

  # Check pg_hba.conf rules for unreachable/shadowed entries.
  checkHbaShadowing =
    rules:
    let
      indexed = imap0 (i: r: r // { idx = i + 1; }) rules;
      step =
        st: r:
        let
          shadowedBy = lib.findFirst (prev: shadows prev r) null st.seen;
        in
        {
          seen = st.seen ++ [ r ];
          warnings =
            st.warnings
            ++
              optional (shadowedBy != null)
                "pg_hba rule #${toString r.idx} (${r.type} ${r.database} ${r.user}${
                  lib.optionalString (r.address != null) " ${r.address}"
                } ${r.method}) is shadowed by earlier catch-all rule #${toString shadowedBy.idx}";
        };
    in
    (foldl' step {
      seen = [ ];
      warnings = [ ];
    } indexed).warnings;

  # Parse a setting's memory value in bytes for cross-GUC comparisons, or null.
  toBytes =
    gucName: rawVal:
    let
      spec = schema.resolveDirective gucName;
    in
    if spec == null || !(str.isMemoryBaseUnit (spec.unit or null)) then
      null
    else
      let
        p = str.parseMemoryValue spec.unit rawVal;
      in
      if p.error != null || p.value == null then null else p.value * str.memoryUnits.${spec.unit};

  isBoolTrue =
    s:
    elem (toLower (str.trim s)) [
      "on"
      "true"
      "yes"
      "1"
    ];

  # Cross-directive checks on postgresql.conf and pg_hba.conf.
  checkWhole =
    {
      settings, # canonical lowercase name -> raw string value
      hbaRules, # list of normalized valid hba rules
    }:
    let
      # 1. max_wal_size < min_wal_size
      minWal = if settings ? min_wal_size then toBytes "min_wal_size" settings.min_wal_size else null;
      maxWal = if settings ? max_wal_size then toBytes "max_wal_size" settings.max_wal_size else null;
      walWarnings = optional (
        minWal != null && maxWal != null && maxWal < minWal
      ) "max_wal_size (${settings.max_wal_size}) is smaller than min_wal_size (${settings.min_wal_size})";

      # 2. ssl = on with explicitly empty ssl_cert_file or ssl_key_file
      sslOn = settings ? ssl && isBoolTrue settings.ssl;
      sslErrors =
        optional (
          sslOn && settings ? ssl_cert_file && str.trim settings.ssl_cert_file == ""
        ) "ssl is enabled, but `ssl_cert_file` is explicitly empty"
        ++ optional (
          sslOn && settings ? ssl_key_file && str.trim settings.ssl_key_file == ""
        ) "ssl is enabled, but `ssl_key_file` is explicitly empty";

      # 3. work_mem > shared_buffers sanity warning
      workMem = if settings ? work_mem then toBytes "work_mem" settings.work_mem else null;
      sharedBuf =
        if settings ? shared_buffers then toBytes "shared_buffers" settings.shared_buffers else null;
      memWarnings =
        optional (workMem != null && sharedBuf != null && workMem > sharedBuf)
          "work_mem (${settings.work_mem}) exceeds shared_buffers (${settings.shared_buffers}); per-operation memory may cause OOM under concurrency";

      # 4. hostssl rule when ssl is explicitly disabled
      sslExplicitOff = settings ? ssl && !isBoolTrue settings.ssl;
      hasHostSsl = lib.any (r: r.type == "hostssl") hbaRules;
      sslHbaWarnings = optional (
        sslExplicitOff && hasHostSsl
      ) "pg_hba contains `hostssl` rule(s), which cannot match while `ssl` is disabled";

      # 5. pg_hba shadowing
      hbaWarnings = checkHbaShadowing hbaRules;
    in
    {
      errors = sslErrors;
      warnings = walWarnings ++ memWarnings ++ sslHbaWarnings ++ hbaWarnings;
    };
in
{
  inherit checkWhole;
}
