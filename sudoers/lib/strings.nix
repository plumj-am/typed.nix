# String, quoting, number, and spelling helpers for typed-sudoers.nix.
{ lib }:
let
  inherit (builtins)
    elemAt
    match
    stringLength
    ;
  inherit (lib)
    hasInfix
    replaceStrings
    ;
  shared = import ../../lib/strings.nix { inherit lib; };
in
rec {
  inherit (shared)
    matches
    splitOn
    words
    singleLine
    closest
    oneOf
    didYouMean
    show
    ;

  # Sudoers alias names must start with an uppercase ASCII letter and contain
  # only uppercase ASCII letters, digits, and underscores.
  isAliasName = matches "[A-Z][A-Z0-9_]*";

  # Escape a string for inclusion inside double quotes in a sudoers file.
  escapeQuoted = s: replaceStrings [ "\\" "\"" ] [ "\\\\" "\\\"" ] s;

  # Quote a Defaults value when it contains whitespace or sudoers syntax chars.
  needsQuoting = s: s == "" || matches ".*[ \t,=:#\"\\\\].*" s || matches "!.*" s;

  quoteValue = s: "\"${escapeQuoted s}\"";

  formatDefaultsValue = s: if needsQuoting s then quoteValue s else s;

  # Non-throwing unsigned decimal integer parser (up to 63-bit Nix int).
  toUint =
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

  # 32-bit unsigned integer (0..4294967295).
  isUint32 =
    s:
    let
      n = toUint s;
    in
    n != null && n >= 0 && n <= 4294967295;

  # 32-bit signed integer (-2147483648..2147483647).
  isInt32 =
    s:
    let
      m = match "([-+]?)([0-9]+)" s;
    in
    if m == null then
      false
    else
      let
        sign = elemAt m 0;
        n = toUint (elemAt m 1);
      in
      if n == null then
        false
      else if sign == "-" then
        n <= 2147483648
      else
        n <= 2147483647;

  # Octal permission mode accepted by sudo's sudo_strtomode (0..07777).
  isOctalMode = matches "0?[0-7]{1,4}";

  # Sudoers timespec (minutes, optionally signed and fractional, e.g. 0, -1, 15, 0.5).
  isTimespec = matches "[-+]?[0-9]+(\\.[0-9]+)?";

  # Sudoers command timeout (1d2h3m4s in order, or bare seconds).
  isTimeout =
    s: s != "" && matches "([0-9]+[dD])?([0-9]+[hH])?([0-9]+[mM])?([0-9]+[sS]?)?" s && !hasInfix " " s;

  isRlimitAtom = s: s == "infinity" || toUint s != null;

  isRlimit =
    s:
    if s == "user" || s == "default" then
      true
    else
      let
        parts = lib.splitString "," s;
      in
      if builtins.length parts == 1 then
        isRlimitAtom (elemAt parts 0)
      else if builtins.length parts == 2 then
        isRlimitAtom (elemAt parts 0) && isRlimitAtom (elemAt parts 1)
      else
        false;
}
