# String, number, escape, and spelling helpers for typed-udev.nix.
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
    replaceStrings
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

  # Ensure a rendered value stays on a single udev rule line so it cannot
  # smuggle in another rule or break line syntax.
  singleLine =
    s:
    if hasInfix "\n" s then
      {
        value = null;
        error = "contains a newline, which would terminate the udev rule";
      }
    else if hasInfix "\r" s then
      {
        value = null;
        error = "contains a carriage return, which would terminate the udev rule";
      }
    else
      {
        value = s;
        error = null;
      };

  # Escape a string for inclusion inside double quotes in a `.rules` file.
  escapeValue = s: replaceStrings [ "\\" "\"" ] [ "\\\\" "\\\"" ] s;

  # Detect udev format substitutions (%k, %E{...}, $attr{...}, $env{...}, etc.).
  hasSubst = s: hasInfix "%" s || hasInfix "$" s;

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

  isSignedInt =
    s:
    let
      m = match "[-+]?([0-9]+)" s;
    in
    m != null && toInt (elemAt m 0) != null;

  # Octal permission mode (000..777, 0000..7777, or 00000..07777).
  isOctalMode = s: matches "0?[0-7]{3,4}" s;

}
