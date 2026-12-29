# Build a gitconfig derivation and optionally verify it at build time using
# the real `git config --file <file> --list` command.
{ lib }:
{
  pkgs,
  text,
  git ? pkgs.git,
  verify ? true,
  name ? "gitconfig",
  passthru ? { },
}:
pkgs.runCommand name
  {
    inherit text passthru;
    passAsFile = [ "text" ];
    preferLocalBuild = true;
    nativeBuildInputs = lib.optionals verify [ git ];
  }
  (
    ''
      cp "$textPath" "$out"
    ''
    + lib.optionalString verify ''
      if ! git config --file "$out" --list >/dev/null 2>"$TMPDIR/stderr.log"; then
        echo "typed-gitconfig.nix: build-time verification with \`git config --file\` failed:" >&2
        cat "$TMPDIR/stderr.log" >&2
        exit 1
      fi
    ''
  )
