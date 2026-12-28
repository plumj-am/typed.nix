# String, number, duration, network, and spelling helpers for openssh.nix.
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
    replaceStrings
    toLower
    ;
in
rec {
  matches = re: s: match re s != null;

  splitOn = re: s: filter isString (split re s);
  words = s: filter (w: w != "") (splitOn "[ \t]+" s);

  # Ensure a rendered value stays on a single sshd_config line so it cannot
  # smuggle in another directive.
  singleLine =
    s:
    if hasInfix "\n" s then
      {
        value = null;
        error = "contains a newline, which would end the directive";
      }
    else if hasInfix "\r" s then
      {
        value = null;
        error = "contains a carriage return, which would end the directive";
      }
    else
      {
        value = s;
        error = null;
      };

  quote = s: "\"${replaceStrings [ "\"" ] [ "\\\"" ] s}\"";

  # Quote a single OpenSSH argument token only when necessary.
  quoteIfNeeded =
    s:
    if s == "" || matches ".*[ \t\"#].*" s then
      quote s
    else
      s;

  # Non-throwing unsigned decimal integer parser (up to 63-bit Nix int).
  toInt =
    s:
    let
      m = match "0*([0-9]+)" s;
    in
    if
      m != null
      && (
        stringLength (elemAt m 0) <= 18
        || (stringLength (elemAt m 0) == 19 && elemAt m 0 <= "9223372036854775807")
      )
    then
      builtins.fromJSON (elemAt m 0)
    else
      null;

  intBetween =
    lo: hi: s:
    let
      n = toInt s;
    in
    if n == null || n < lo || n > hi then
      "expected an integer from ${toString lo} to ${toString hi}"
    else
      null;

  # Parse OpenSSH convtime() duration: e.g. "60", "5m", "1h30m", "2d", "1w".
  # Returns { seconds, error }.
  parseDuration =
    s:
    let
      unitSeconds = {
        "" = 1;
        s = 1;
        m = 60;
        h = 3600;
        d = 86400;
        w = 604800;
      };
      # OpenSSH convtime accepts one or more <digits><optional-unit> chunks,
      # with bare digits only allowed at the end.
      validShape = matches "([0-9]+[sSmMhHdDwW])+[0-9]*|[0-9]+" s;
      parts = filter isList (split "([0-9]+)([sSmMhHdDwW]?)" s);
      step =
        acc: m:
        if acc == null then
          null
        else
          let
            n = toInt (elemAt m 0);
            u = toLower (elemAt m 1);
            mult = unitSeconds.${u};
          in
          if n == null || n > 2147483647 / mult then
            null
          else
            let
              total = acc + n * mult;
            in
            if total > 2147483647 then null else total;
      total = foldl' step 0 parts;
    in
    if !validShape then
      {
        seconds = null;
        error = "expected a duration such as 60, 5m, 1h30m, or 2d";
      }
    else if total == null then
      {
        seconds = null;
        error = "duration overflows 32-bit seconds";
      }
    else
      {
        seconds = total;
        error = null;
      };

  # OpenSSH scan_scaled() byte size (for RekeyLimit), e.g. "512M", "1G", "64K".
  isScaledSize =
    s:
    let
      m = match "([0-9]+)([kKmMgGtTpPeE]?)" s;
    in
    m != null && toInt (elemAt m 0) != null && toInt (elemAt m 0) > 0;

  isPort =
    s:
    let
      n = toInt s;
    in
    n != null && n >= 1 && n <= 65535;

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
      # Strip optional %zone interface suffix.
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
