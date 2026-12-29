# String, number, memory/time unit, network, and spelling helpers for typed-postgres.nix.
{ lib }:
let
  inherit (builtins)
    elem
    elemAt
    filter
    foldl'
    isList
    isString
    length
    match
    split
    stringLength
    ;
  inherit (lib)
    concatStringsSep
    hasInfix
    hasPrefix
    replaceStrings
    toLower
    ;
in
rec {
  matches = re: s: match re s != null;

  splitOn = re: s: filter isString (split re s);
  words = s: filter (w: w != "") (splitOn "[ \t]+" s);
  trim =
    s:
    let
      m = match "[ \t]*(.*[^ \t])[ \t]*" s;
    in
    if m == null then "" else elemAt m 0;

  # Ensure a rendered value stays on a single config line so it cannot
  # smuggle in another directive or pg_hba rule.
  singleLine =
    s:
    if hasInfix "\n" s then
      {
        value = null;
        error = "contains a newline, which would end the line";
      }
    else if hasInfix "\r" s then
      {
        value = null;
        error = "contains a carriage return, which would end the line";
      }
    else
      {
        value = s;
        error = null;
      };

  # PostgreSQL single-quoted string escaping: double every single quote.
  pgQuote = s: "'${replaceStrings [ "'" ] [ "''" ] s}'";

  # Quote a pg_hba.conf token with double quotes if it contains whitespace,
  # commas, `#`, or quotes.
  hbaQuote =
    s:
    if s == "" || matches ".*[ \t\"#,].*" s then "\"${replaceStrings [ "\"" ] [ "\"\"" ] s}\"" else s;

  # Non-throwing signed decimal integer parser (up to 63-bit Nix int).
  toInt =
    s:
    let
      m = match "([+-]?)0*([0-9]+)" (trim s);
    in
    if m == null then
      null
    else
      let
        sign = elemAt m 0;
        digits = elemAt m 1;
        okRange =
          stringLength digits <= 18
          || (
            stringLength digits == 19
            && (if sign == "-" then digits <= "9223372036854775808" else digits <= "9223372036854775807")
          );
      in
      if !okRange then
        null
      else if sign == "-" then
        -(builtins.fromJSON digits)
      else
        builtins.fromJSON digits;

  # Non-throwing signed decimal/scientific floating-point parser.
  toFloat =
    s:
    let
      t = trim s;
      # Match standard numbers: optional sign, digits with optional fraction or
      # leading dot, optional exponent.
      m = match "([+-]?)(([0-9]+(\\.[0-9]*)?)|(\\.[0-9]+))([eE][+-]?[0-9]+)?" t;
    in
    if m == null then
      null
    else
      let
        sign = if elemAt m 0 == "-" then "-" else "";
        body = elemAt m 1;
        exp = if elemAt m 5 == null then "" else elemAt m 5;
        # Normalize for builtins.fromJSON (no leading '+', no leading '.', no trailing '.').
        normBody =
          let
            b1 = if hasPrefix "." body then "0${body}" else body;
          in
          if lib.hasSuffix "." b1 then "${b1}0" else b1;
        # Strip leading zeros before integer part (e.g. "007" -> "7", "00.5" -> "0.5").
        mLead = match "0+([0-9].*)" normBody;
        cleanBody = if mLead != null && !hasPrefix "." (elemAt mLead 0) then elemAt mLead 0 else normBody;
        # Normalize exponent (strip '+' after e/E, strip leading zeros in exp).
        cleanExp =
          if exp == "" then
            ""
          else
            let
              me = match "[eE]([+-]?)0*([0-9]+)" exp;
              es = if elemAt me 0 == "-" then "-" else "";
              ed = elemAt me 1;
            in
            "e${es}${ed}";
      in
      builtins.fromJSON "${sign}${cleanBody}${cleanExp}";

  # PostgreSQL memory unit multipliers in bytes (case-sensitive!).
  memoryUnits = {
    B = 1.0;
    kB = 1024.0;
    "8kB" = 8192.0;
    MB = 1048576.0;
    GB = 1073741824.0;
    TB = 1099511627776.0;
  };

  validMemoryUnitNames = [
    "B"
    "kB"
    "MB"
    "GB"
    "TB"
  ];

  # PostgreSQL time unit multipliers in microseconds (case-sensitive!).
  timeUnits = {
    us = 1.0;
    ms = 1000.0;
    s = 1000000.0;
    min = 60000000.0;
    h = 3600000000.0;
    d = 86400000000.0;
  };

  validTimeUnitNames = [
    "us"
    "ms"
    "s"
    "min"
    "h"
    "d"
  ];

  isMemoryBaseUnit =
    u:
    u != null
    && elem u [
      "B"
      "kB"
      "8kB"
      "MB"
    ];
  isTimeBaseUnit =
    u:
    u != null
    && elem u [
      "us"
      "ms"
      "s"
      "min"
      "h"
      "d"
    ];

  # Parse a PostgreSQL integer-with-memory-unit value (e.g. "128MB", "8192", "1.5GB")
  # and convert it to `baseUnit` ("B", "kB", "8kB", "MB").
  # Returns { value (float or int in baseUnit), error }.
  parseMemoryValue =
    baseUnit: s:
    let
      t = trim s;
      m = match "([+-]?([0-9]+(\\.[0-9]*)?|\\.[0-9]+))[ \t]*([A-Za-z]*)" t;
    in
    if m == null then
      {
        value = null;
        error = "expected a memory size (valid units: ${oneOf validMemoryUnitNames})";
      }
    else
      let
        numStr = elemAt m 0;
        unitStr = elemAt m 3;
      in
      if unitStr == "" then
        let
          n = toInt numStr;
        in
        if n == null then
          {
            value = null;
            error = "expected an integer or a number with a valid memory unit (${oneOf validMemoryUnitNames})";
          }
        else
          {
            value = n;
            error = null;
          }
      else if !(elem unitStr validMemoryUnitNames) then
        {
          value = null;
          error = "invalid memory unit `${unitStr}`; valid units are ${oneOf validMemoryUnitNames} (case-sensitive)";
        }
      else
        let
          f = toFloat numStr;
        in
        if f == null then
          {
            value = null;
            error = "invalid numeric value `${numStr}`";
          }
        else if f < 0 then
          {
            value = null;
            error = "negative memory value with unit is not allowed";
          }
        else
          let
            inBase = (f * memoryUnits.${unitStr}) / memoryUnits.${baseUnit};
          in
          {
            value = builtins.floor inBase;
            error = null;
          };

  # Parse a PostgreSQL time value (e.g. "500ms", "5s", "10min", "1h", "1d", or bare number)
  # and convert it to `baseUnit` ("ms", "s", "min").
  # When `isReal` is true, returns float in baseUnit; otherwise integer (floored).
  parseTimeValue =
    {
      baseUnit,
      isReal ? false,
    }:
    s:
    let
      t = trim s;
      m = match "([+-]?([0-9]+(\\.[0-9]*)?|\\.[0-9]+))[ \t]*([A-Za-z]*)" t;
    in
    if m == null then
      {
        value = null;
        error = "expected a time duration (valid units: ${oneOf validTimeUnitNames})";
      }
    else
      let
        numStr = elemAt m 0;
        unitStr = elemAt m 3;
      in
      if unitStr == "" then
        let
          n = if isReal then toFloat numStr else toInt numStr;
        in
        if n == null then
          {
            value = null;
            error = "expected ${
              if isReal then "a number" else "an integer"
            } or a duration with a valid time unit (${oneOf validTimeUnitNames})";
          }
        else
          {
            value = n;
            error = null;
          }
      else if !(elem unitStr validTimeUnitNames) then
        {
          value = null;
          error = "invalid time unit `${unitStr}`; valid units are ${oneOf validTimeUnitNames} (case-sensitive)";
        }
      else
        let
          f = toFloat numStr;
        in
        if f == null then
          {
            value = null;
            error = "invalid numeric value `${numStr}`";
          }
        else if f < 0 then
          {
            value = null;
            error = "negative time duration with unit is not allowed";
          }
        else
          let
            inBase = (f * timeUnits.${unitStr}) / timeUnits.${baseUnit};
          in
          {
            value = if isReal then inBase else builtins.floor inBase;
            error = null;
          };

  isIPv4 =
    s:
    let
      m = match "([0-9]+)\\.([0-9]+)\\.([0-9]+)\\.([0-9]+)" s;
      okOctet =
        o:
        let
          n = toInt o;
        in
        n != null && n >= 0 && n <= 255;
    in
    m != null && lib.all okOctet m;

  isIPv6 =
    s:
    let
      base = elemAt (splitOn "%" s) 0;
      hasDouble = hasInfix "::" base;
      doubleSplit = lib.splitString "::" base;
      validGroup = g: matches "[0-9a-fA-F]{1,4}" g;
      checkParts =
        ps:
        let
          n = length ps;
        in
        if n == 0 then
          true
        else if isIPv4 (lib.last ps) then
          lib.all validGroup (lib.init ps)
        else
          lib.all validGroup ps;
      groupCount =
        ps:
        if ps == [ ] then
          0
        else if isIPv4 (lib.last ps) then
          length ps + 1
        else
          length ps;
    in
    if !hasInfix ":" base || hasInfix ":::" base then
      false
    else if hasDouble then
      if length doubleSplit != 2 then
        false
      else
        let
          left = filter (x: x != "") (lib.splitString ":" (elemAt doubleSplit 0));
          right = filter (x: x != "") (lib.splitString ":" (elemAt doubleSplit 1));
        in
        checkParts left && checkParts right && (groupCount left + groupCount right) < 8
    else
      let
        parts = lib.splitString ":" base;
      in
      checkParts parts && groupCount parts == 8;

  isCIDR =
    s:
    let
      m = match "([^/]+)/([0-9]+)" s;
    in
    if m == null then
      false
    else
      let
        addr = elemAt m 0;
        prefix = toInt (elemAt m 1);
      in
      if prefix == null then
        false
      else if isIPv4 addr then
        prefix >= 0 && prefix <= 32
      else if isIPv6 addr then
        prefix >= 0 && prefix <= 128
      else
        false;

  isHostname =
    s:
    s != ""
    && stringLength s <= 253
    && matches "[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?" s
    && !hasInfix ".." s;

  # PostgreSQL pg_hba.conf also allows suffix-matched domain names starting with `.`
  # e.g. `.example.com`.
  isHbaHostname = s: if hasPrefix "." s then isHostname (lib.removePrefix "." s) else isHostname s;

  isLoopbackAddress =
    addr:
    let
      a = toLower (trim addr);
    in
    a == "localhost"
    || a == "127.0.0.1"
    || a == "127.0.0.1/32"
    || a == "127.0.0.0/8"
    || a == "::1"
    || a == "::1/128"
    || a == "samehost";

  # Closest candidate to `s`, or null when nothing is close.
  closest =
    candidates: s:
    let
      limit =
        if stringLength s < 4 then
          1
        else if stringLength s < 12 then
          2
        else
          3;
      s' = toLower s;
      near = filter (
        c:
        let
          d = stringLength c - stringLength s;
        in
        d <= limit && -d <= limit
      ) candidates;
      best = foldl' (
        acc: c:
        let
          d = lib.strings.levenshtein s' (toLower c);
        in
        if d <= limit && (acc == null || d < acc.d) then { inherit c d; } else acc
      ) null near;
    in
    if best == null then null else best.c;

  oneOf = concatStringsSep ", ";

  didYouMean =
    candidates: s:
    let
      c = closest candidates s;
    in
    if c == null then "" else "; did you mean `${c}`?";

  show = v: if stringLength v > 80 then "${lib.substring 0 77 v}..." else v;
}
