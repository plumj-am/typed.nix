# Shared string, single-line, and spelling helpers used by all typed.nix sub-libraries.
{ lib }:
let
  inherit (builtins)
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
    substring
    toLower
    ;
in
rec {
  matches = re: s: match re s != null;

  splitOn = re: s: filter isString (split re s);

  words = s: filter (w: w != "") (splitOn "[ \t]+" s);

  # Ensure a rendered value stays on a single line so it cannot smuggle in
  # another directive.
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

  # Closest candidate to `s` by Levenshtein distance, or null when nothing is close.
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

  show = v: if stringLength v > 80 then "${substring 0 77 v}..." else v;
}
