# String, integer, interface-name, and spelling helpers for typed-sysctl.nix.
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
    ;
  inherit (lib)
    concatStringsSep
    hasInfix
    toLower
    ;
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

  # Ensure a rendered value stays on a single line so it cannot smuggle in
  # another sysctl assignment or kernel command-line token.
  singleLine =
    s:
    if hasInfix "\n" s then
      {
        value = null;
        error = "contains a newline";
      }
    else if hasInfix "\r" s then
      {
        value = null;
        error = "contains a carriage return";
      }
    else
      {
        value = s;
        error = null;
      };

  # Non-throwing signed 64-bit decimal integer parser.
  toSignedInt =
    s:
    let
      m = match "(-?)0*([0-9]+)" s;
    in
    if m == null then
      null
    else
      let
        sign = elemAt m 0;
        digits = elemAt m 1;
        len = stringLength digits;
        inRange =
          len <= 18
          || (
            len == 19
            && (if sign == "-" then digits <= "9223372036854775808" else digits <= "9223372036854775807")
          );
      in
      if !inRange then
        null
      else if digits == "0" then
        0
      else if sign == "-" then
        if digits == "9223372036854775808" then -9223372036854775807 - 1 else -(builtins.fromJSON digits)
      else
        builtins.fromJSON digits;

  toInt =
    s:
    let
      n = toSignedInt s;
    in
    if n != null && n >= 0 then n else null;

  intBetween =
    lo: hi: s:
    let
      n = toSignedInt s;
    in
    if n == null || (lo != null && n < lo) || (hi != null && n > hi) then
      if lo != null && hi != null then
        "expected an integer from ${toString lo} to ${toString hi}"
      else if lo != null then
        "expected an integer >= ${toString lo}"
      else if hi != null then
        "expected an integer <= ${toString hi}"
      else
        "expected an integer"
    else
      null;

  # Linux network interface name validation (IFNAMSIZ is 16 including NUL,
  # so max 15 chars; sysctl segment cannot contain '/', '.', or whitespace).
  isValidInterfaceName = s: s != "" && stringLength s <= 15 && matches "[A-Za-z0-9_-]+" s;

  # Valid Linux kernel module parameter name: `<module>.<param>`.
  isValidModuleParam = s: matches "[A-Za-z0-9_-]+\\.[A-Za-z0-9_-]+" s;

}
