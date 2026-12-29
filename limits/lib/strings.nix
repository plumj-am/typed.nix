# String helpers for typed-limits.nix (extends the shared lib/strings.nix).
{ lib }:
let
  shared = import ../../lib/strings.nix { inherit lib; };
in
shared
// {
  hasWhitespace = shared.matches ".*[ \t\r\n].*";
  hasComment = lib.hasInfix "#";
}
