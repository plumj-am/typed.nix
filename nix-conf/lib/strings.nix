# String, integer, size, base64, and spelling-suggestion helpers.
{ lib }:
let
  inherit (builtins)
    elemAt
    filter
    foldl'
    isString
    match
    split
    stringLength
    substring
    ;
  inherit (lib) toLower;
  shared = import ../../lib/strings.nix { inherit lib; };
in
rec {
  inherit (shared)
    matches
    splitOn
    words
    closest
    oneOf
    didYouMean
    show
    ;

  # Ensure a value stays on a single logical nix.conf line (no smuggling
  # another setting via embedded newlines or trailing continuation backslashes).
  logicalLine =
    s:
    let
      trimmed = lib.removeSuffix "\n" (lib.replaceStrings [ "\r\n" ] [ "\n" ] s);
    in
    if lib.hasInfix "\n" trimmed then
      {
        value = null;
        error = "contains a newline, which would end the setting";
      }
    else if lib.hasInfix "\r" trimmed then
      {
        value = null;
        error = "contains a carriage return, which would end the setting";
      }
    else if lib.hasSuffix "\\" trimmed then
      {
        value = null;
        error = "ends in a backslash, which would continue into the next line";
      }
    else
      {
        value = trimmed;
        error = null;
      };

  # Unsigned 64-bit decimal integer check (0 .. 18446744073709551615).
  isU64 =
    s:
    let
      m = match "0*([0-9]+)" s;
    in
    if m == null then
      false
    else
      let
        digits = elemAt m 0;
        n = stringLength digits;
      in
      n < 20 || (n == 20 && digits <= "18446744073709551615");

  # Signed 64-bit decimal integer check (-9223372036854775808 .. 9223372036854775807).
  isI64 =
    s:
    let
      m = match "(-?)0*([0-9]+)" s;
    in
    if m == null then
      false
    else
      let
        neg = elemAt m 0 == "-";
        digits = elemAt m 1;
        n = stringLength digits;
        limit = if neg then "9223372036854775808" else "9223372036854775807";
      in
      n < 19 || (n == 19 && digits <= limit);

  # Nix size format: unsigned integer with optional K/M/G/T/P/E suffix (case-insensitive).
  isNixSize =
    s:
    let
      m = match "([0-9]+)([KkMmGgTtPpEe])?" s;
    in
    m != null && isU64 (elemAt m 0);

  # tmpfs size format for sandbox-dev-shm-size: percentage (1-100%) or size with optional k/m/g suffix.
  isTmpfsSize =
    s:
    let
      pct = match "([0-9]+)%" s;
      sz = match "([0-9]+)([kmgKMG])?" s;
    in
    if pct != null then
      let
        n = builtins.fromJSON (elemAt pct 0);
      in
      n >= 1 && n <= 100
    else if sz != null then
      isU64 (elemAt sz 0)
    else
      false;

  # Validate standard base64 string and compute its decoded byte length (or null if invalid).
  base64DecodedLen =
    s:
    let
      n = stringLength s;
      validChars = matches "[A-Za-z0-9+/]+={0,2}" s;
      pad =
        if lib.hasSuffix "==" s then
          2
        else if lib.hasSuffix "=" s then
          1
        else
          0;
    in
    if n == 0 || lib.mod n 4 != 0 || !validChars then null else (n / 4) * 3 - pad;

  # Compare two "major.minor" version strings numerically.
  parseVersion =
    v:
    let
      parts = map builtins.fromJSON (lib.splitString "." v);
    in
    {
      major = elemAt parts 0;
      minor = if builtins.length parts > 1 then elemAt parts 1 else 0;
    };

  versionOlder =
    a: b:
    let
      va = parseVersion a;
      vb = parseVersion b;
    in
    va.major < vb.major || (va.major == vb.major && va.minor < vb.minor);

  versionNewer = a: b: versionOlder b a;

}
