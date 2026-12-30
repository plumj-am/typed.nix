# Value parsers and validators for Valkey / Redis configuration directives.
# Mirrors Valkey's `src/config.c` and `src/util.c` (`memtoull`).
{ lib }:
let
  str = import ../../lib/strings.nix { inherit lib; };

  inherit (builtins)
    elem
    elemAt
    filter
    foldl'
    length
    match
    stringLength
    ;
  inherit (lib)
    concatStringsSep
    hasPrefix
    hasSuffix
    removePrefix
    removeSuffix
    stringToCharacters
    toLower
    ;

  # Parse a non-negative or signed base-10 integer string.
  parseInt =
    s:
    let
      m = match "(-?[0-9]+)" s;
    in
    if m == null then
      null
    else
      let
        # Avoid leading-zero octal issues in fromJSON (JSON rejects leading zeros like 01).
        neg = hasPrefix "-" s;
        digits = if neg then removePrefix "-" s else s;
        stripped =
          let
            m2 = match "0*([0-9]+)" digits;
          in
          if m2 == null then "0" else elemAt m2 0;
        # Guard against 64-bit overflow (> 18 digits might overflow signed int64).
        len = stringLength stripped;
      in
      if len > 18 then null else builtins.fromJSON (if neg then "-${stripped}" else stripped);

  # Parse a non-negative decimal/float string (e.g. "50", "99.9", "0.0").
  parseFloat =
    s:
    let
      m = match "([0-9]+(\\.[0-9]+)?)" s;
    in
    if m == null then
      null
    else
      let
        parts = str.splitOn "\\." s;
        intPart =
          let
            m2 = match "0*([0-9]+)" (elemAt parts 0);
          in
          if m2 == null then "0" else elemAt m2 0;
        norm = if length parts == 2 then "${intPart}.${elemAt parts 1}" else intPart;
      in
      if stringLength intPart > 15 then null else builtins.fromJSON norm;

  # Parse an octal integer string (digits 0-7 only, matching strtoll(..., 8)).
  parseOctal =
    s:
    if !str.matches "[0-7]+" s then
      null
    else
      let
        chars = stringToCharacters s;
        step = acc: ch: acc * 8 + builtins.fromJSON ch;
      in
      if length chars > 10 then null else foldl' step 0 chars;

  # Parse a Valkey memory size string (matching `memtoull` in `src/util.c`):
  #   <digits>[b|k|kb|m|mb|g|gb] (case-insensitive)
  #   k  = 1000,   kb = 1024
  #   m  = 1000^2, mb = 1024^2
  #   g  = 1000^3, gb = 1024^3
  memoryMultipliers = {
    "" = 1;
    "b" = 1;
    "k" = 1000;
    "kb" = 1024;
    "m" = 1000000;
    "mb" = 1048576;
    "g" = 1000000000;
    "gb" = 1073741824;
  };

  parseMemory =
    s:
    let
      m = match "([0-9]+)([A-Za-z]*)" s;
    in
    if m == null then
      {
        value = null;
        error = "expected a non-negative memory size (e.g. `256mb`, `2gb`, `1024`)";
      }
    else
      let
        digits = elemAt m 0;
        unit = toLower (elemAt m 1);
      in
      if !(memoryMultipliers ? ${unit}) then
        {
          value = null;
          error = "invalid memory unit `${elemAt m 1}`; expected one of b, k, kb, m, mb, g, gb";
        }
      else
        let
          n = parseInt digits;
          mul = memoryMultipliers.${unit};
        in
        if n == null then
          {
            value = null;
            error = "memory size out of range";
          }
        else if mul > 1 && n > 9000000000000000000 / mul then
          {
            value = null;
            error = "memory size overflows 64-bit integer";
          }
        else
          {
            value = n * mul;
            error = null;
          };

  checkBounds =
    spec: n:
    let
      lo = spec.min or null;
      hi = spec.max or null;
    in
    if lo != null && n < lo then
      if hi != null then
        "must be between ${toString lo} and ${toString hi} inclusive"
      else
        "must be at least ${toString lo}"
    else if hi != null && n > hi then
      if lo != null then
        "must be between ${toString lo} and ${toString hi} inclusive"
      else
        "must be at most ${toString hi}"
    else
      null;

  # Split a config value line into whitespace-separated tokens, supporting
  # simple single/double quoted empty string `""` / `''`.
  splitTokens =
    s:
    let
      trimmed = lib.strings.trim s;
    in
    if trimmed == "" || trimmed == "\"\"" || trimmed == "''" then [ ] else str.words trimmed;

  noWarn = _spec: _raw: null;

  # Client classes accepted by `client-output-buffer-limit`.
  obufClasses = [
    "normal"
    "replica"
    "slave"
    "pubsub"
  ];

  # Valid characters for `notify-keyspace-events` (from `src/notify.c` / `src/config.c`).
  keyspaceChars = stringToCharacters "Ag$lshzxeKEtmdnp";

  # Check a single `save` string (e.g. `""`, `"900 1"`, `"3600 1 300 100"`).
  checkSaveString =
    raw:
    let
      toks = splitTokens raw;
      n = length toks;
    in
    if n == 0 then
      null
    else if (n - (n / 2) * 2) != 0 then
      "save parameters must be `<seconds> <changes>` pairs (or `\"\"` to disable)"
    else
      let
        checkPair =
          idx:
          if idx >= n then
            null
          else
            let
              secStr = elemAt toks idx;
              chgStr = elemAt toks (idx + 1);
              sec = parseInt secStr;
              chg = parseInt chgStr;
            in
            if sec == null || sec < 1 then
              "invalid save seconds `${secStr}`: must be an integer >= 1"
            else if chg == null || chg < 0 then
              "invalid save changes `${chgStr}`: must be an integer >= 0"
            else
              checkPair (idx + 2);
      in
      checkPair 0;

  # Check a single `client-output-buffer-limit` entry: `<class> <hard> <soft> <soft_seconds>`
  # (or multiple groups of 4).
  checkObufString =
    raw:
    let
      toks = splitTokens raw;
      n = length toks;
    in
    if n == 0 || (n - (n / 4) * 4) != 0 then
      "expected `<class> <hard> <soft> <soft_seconds>` (4 arguments per class)"
    else
      let
        checkGroup =
          idx:
          if idx >= n then
            null
          else
            let
              cls = toLower (elemAt toks idx);
              hard = parseMemory (elemAt toks (idx + 1));
              soft = parseMemory (elemAt toks (idx + 2));
              secs = parseInt (elemAt toks (idx + 3));
            in
            if !(elem cls obufClasses) then
              "invalid client class `${elemAt toks idx}`; expected one of ${str.oneOf obufClasses}${str.didYouMean obufClasses cls}"
            else if hard.error != null then
              "invalid hard limit `${elemAt toks (idx + 1)}`: ${hard.error}"
            else if soft.error != null then
              "invalid soft limit `${elemAt toks (idx + 2)}`: ${soft.error}"
            else if secs == null || secs < 0 then
              "invalid soft_seconds `${elemAt toks (idx + 3)}`: must be a non-negative integer"
            else
              checkGroup (idx + 4);
      in
      checkGroup 0;

  warnObufString =
    raw:
    let
      toks = splitTokens raw;
      hasSlave =
        let
          go =
            idx:
            if idx >= length toks then
              false
            else if toLower (elemAt toks idx) == "slave" then
              true
            else
              go (idx + 4);
        in
        go 0;
    in
    if hasSlave then "client class `slave` is deprecated; use `replica` instead" else null;

  types = {
    bool = {
      check =
        _spec: raw:
        let
          lc = toLower raw;
        in
        if lc == "yes" || lc == "no" then null else "expected a boolean (`yes` or `no`)";
      warn = noWarn;
    };

    int = {
      check =
        spec: raw:
        let
          n = parseInt raw;
        in
        if n == null then "expected an integer" else checkBounds spec n;
      warn = noWarn;
    };

    octal = {
      check =
        spec: raw:
        let
          n = parseOctal raw;
        in
        if n == null then
          "expected an octal permission value (digits 0-7, e.g. `660` or `0700`)"
        else
          checkBounds spec n;
      warn = noWarn;
    };

    memory = {
      check =
        spec: raw:
        let
          m = parseMemory raw;
        in
        if m.error != null then m.error else checkBounds spec m.value;
      warn = noWarn;
    };

    signed_memory = {
      check =
        spec: raw:
        if hasPrefix "-" raw then
          let
            n = parseInt raw;
          in
          if n == null then "expected `-1` or a memory size" else checkBounds spec n
        else
          let
            m = parseMemory raw;
          in
          if m.error != null then m.error else checkBounds spec m.value;
      warn = noWarn;
    };

    memory_or_percent = {
      check =
        spec: raw:
        if hasSuffix "%" raw then
          let
            numStr = removeSuffix "%" raw;
            n = parseInt numStr;
            maxPct = if (spec.min or null) != null && spec.min < 0 then -spec.min else 100;
          in
          if n == null || n < 0 || n > maxPct then
            "percentage must be an integer between 0% and ${toString maxPct}%"
          else
            null
        else if hasPrefix "-" raw then
          "expected a non-negative memory size or percentage (e.g. `256mb` or `5%`)"
        else
          let
            m = parseMemory raw;
          in
          if m.error != null then m.error else checkBounds spec m.value;
      warn = noWarn;
    };

    enum = {
      check =
        spec: raw:
        let
          lc = toLower raw;
          vals = spec.values;
          valsLower = map toLower vals;
        in
        if elem lc valsLower then null else "expected one of ${str.oneOf vals}${str.didYouMean vals raw}";
      warn = noWarn;
    };

    enum_multi = {
      check =
        spec: raw:
        let
          toks = splitTokens raw;
          vals = spec.values;
          valsLower = map toLower vals;
          bad = filter (t: !(elem (toLower t) valsLower)) toks;
        in
        if toks == [ ] then
          "expected one or more of ${str.oneOf vals}"
        else if bad != [ ] then
          let
            b = lib.head bad;
          in
          "invalid value `${b}`; expected one of ${str.oneOf vals}${str.didYouMean vals b}"
        else
          null;
      warn = noWarn;
    };

    string = {
      check =
        spec: raw:
        if raw == "" && (spec.allow_empty or true) == false then "value cannot be empty" else null;
      warn = noWarn;
    };

    save = {
      check = _spec: raw: checkSaveString raw;
      warn = noWarn;
    };

    bind = {
      check =
        _spec: raw:
        let
          toks = splitTokens raw;
          # CONFIG_BINDADDR_MAX is 16 in Valkey.
          badAddr = filter (
            t:
            let
              addr = if hasPrefix "-" t then removePrefix "-" t else t;
            in
            addr == ""
          ) toks;
        in
        if length toks > 16 then
          "too many bind addresses (maximum 16)"
        else if badAddr != [ ] then
          "invalid empty bind address `-`"
        else
          null;
      warn = noWarn;
    };

    replicaof = {
      check =
        _spec: raw:
        let
          toks = splitTokens raw;
        in
        if length toks != 2 then
          "expected `<host> <port>` or `no one`"
        else
          let
            host = elemAt toks 0;
            portStr = elemAt toks 1;
          in
          if toLower host == "no" && toLower portStr == "one" then
            null
          else
            let
              p = parseInt portStr;
            in
            if p == null || p < 0 || p > 65535 then
              "invalid primary port `${portStr}`; must be between 0 and 65535 inclusive"
            else
              null;
      warn = noWarn;
    };

    client_output_buffer_limit = {
      check = _spec: raw: checkObufString raw;
      warn = _spec: raw: warnObufString raw;
    };

    oom_score_adj_values = {
      check =
        _spec: raw:
        let
          toks = splitTokens raw;
        in
        if length toks != 3 then
          "expected exactly 3 integers `<primary> <replica> <bgchild>`"
        else
          let
            parsed = map parseInt toks;
            bad = filter (n: n == null || n < -2000 || n > 2000) parsed;
          in
          if bad != [ ] then "each oom-score-adj value must be an integer between -2000 and 2000" else null;
      warn =
        _spec: raw:
        let
          toks = splitTokens raw;
          parsed = map parseInt toks;
        in
        if length parsed == 3 && lib.all (x: x != null) parsed then
          let
            a = elemAt parsed 0;
            b = elemAt parsed 1;
            c = elemAt parsed 2;
          in
          if b < a || c < b then
            "non-monotonic values (${toString a} ${toString b} ${toString c}) may not work for non-privileged processes"
          else
            null
        else
          null;
    };

    notify_keyspace_events = {
      check =
        _spec: raw:
        let
          chars = stringToCharacters raw;
          bad = filter (c: !(elem c keyspaceChars)) chars;
        in
        if bad != [ ] then
          "invalid event class character `${lib.head bad}`; valid characters are `Ag$lshzxeKEtmdnp`"
        else
          null;
      warn = noWarn;
    };

    percentiles = {
      check =
        _spec: raw:
        let
          toks = splitTokens raw;
          checkOne =
            t:
            let
              f = parseFloat t;
            in
            f != null && f >= 0 && f <= 100;
          bad = filter (t: !checkOne t) toks;
        in
        if bad != [ ] then
          "invalid percentile `${lib.head bad}`; must be a number between 0.0 and 100.0"
        else
          null;
      warn = noWarn;
    };

    rename_command = {
      check =
        _spec: raw:
        let
          trimmed = lib.strings.trim raw;
          toks = str.words trimmed;
        in
        if length toks != 2 then
          "expected `<command> <new-name>` (use `\"\"` as new-name to disable a command)"
        else
          null;
      warn = noWarn;
    };
  };
in
{
  inherit
    types
    parseInt
    parseMemory
    parseOctal
    splitTokens
    ;
}
