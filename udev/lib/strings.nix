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
in
rec {
  matches = re: s: match re s != null;

  splitOn = re: s: filter isString (split re s);
  words = s: filter (w: w != "") (splitOn "[ \t]+" s);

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
