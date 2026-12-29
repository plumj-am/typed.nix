# String, version, and Git INI escaping helpers for typed-gitconfig.nix.
{ lib }:
let
  shared = import ../../lib/strings.nix { inherit lib; };
  inherit (builtins)
    elemAt
    match
    replaceStrings
    stringLength
    ;
  inherit (lib)
    hasInfix
    substring
    ;
in
shared
// rec {
  parseVersion =
    v:
    let
      m = match "([0-9]+)[.]([0-9]+)" v;
    in
    {
      major = lib.toInt (elemAt m 0);
      minor = lib.toInt (elemAt m 1);
    };

  versionOlder =
    a: b:
    let
      pa = parseVersion a;
      pb = parseVersion b;
    in
    pa.major < pb.major || (pa.major == pb.major && pa.minor < pb.minor);

  versionNewer = a: b: versionOlder b a;

  # Escape a Git subsection name for `[section "subsection"]`.
  escapeSubsection = replaceStrings [ "\\" "\"" ] [ "\\\\" "\\\"" ];

  # Escape a Git config value. Quote when empty or containing characters that
  # Git's config parser treats specially (comments, quotes, escapes, or
  # leading/trailing whitespace).
  escapeValue =
    s:
    let
      len = stringLength s;
      leadingSpace = len > 0 && (substring 0 1 s == " " || substring 0 1 s == "\t");
      trailingSpace = len > 0 && (substring (len - 1) 1 s == " " || substring (len - 1) 1 s == "\t");
      needsQuotes =
        s == ""
        || leadingSpace
        || trailingSpace
        || hasInfix "\\" s
        || hasInfix "\"" s
        || hasInfix "#" s
        || hasInfix ";" s
        || hasInfix "\t" s;
    in
    if needsQuotes then "\"${replaceStrings [ "\\" "\"" "\t" ] [ "\\\\" "\\\"" "\\t" ] s}\"" else s;
}
