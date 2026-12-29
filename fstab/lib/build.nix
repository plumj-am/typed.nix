# Build a derivation containing `etc/fstab`, optionally verifying it at build
# time with `findmnt --verify --tab-file` from `pkgs.util-linux`.
{ lib }:
{
  pkgs,
  text,
  entryCount,
  verify,
  name,
  passthru ? { },
}:
pkgs.runCommand name
  {
    preferLocalBuild = true;
    inherit text passthru;
    passAsFile = [ "text" ];
    nativeBuildInputs = lib.optionals verify [ pkgs.util-linux ];
  }
  (
    ''
      mkdir -p "$out/etc"
      cp "$textPath" "$out/etc/fstab"
    ''
    + lib.optionalString verify ''
      # Run findmnt --verify --tab-file in verbose mode.
      # Inside a Nix build sandbox, mountpoint directories and block devices/UUIDs
      # do not exist, so findmnt reports `[E] unreachable on boot required target|source`.
      # Any parse error or any other `[E]` error fails the build.
      verify_out=$(findmnt --verify --tab-file "$out/etc/fstab" --verbose 2>&1 || true)

      if printf '%s\n' "$verify_out" | grep -Eq 'parse error at line|[1-9][0-9]* parse error'; then
        echo "typed-fstab.nix build verification failed (findmnt parse error):" >&2
        printf '%s\n' "$verify_out" >&2
        exit 1
      fi

      unexpected_errors=$(
        printf '%s\n' "$verify_out" \
          | grep -E '^[[:space:]]*\[E\]' \
          | grep -Ev 'unreachable on boot required (target|source)' \
          || true
      )
      if [ -n "$unexpected_errors" ]; then
        echo "typed-fstab.nix build verification failed (unexpected findmnt errors):" >&2
        printf '%s\n' "$unexpected_errors" >&2
        exit 1
      fi

      # Verify libmount parses every entry cleanly.
      parsed_count=$(
        findmnt --fstab --tab-file "$out/etc/fstab" --raw --noheadings --output TARGET \
          | grep -c . || true
      )
      if [ "$parsed_count" -ne ${toString entryCount} ]; then
        echo "typed-fstab.nix build verification failed: expected ${toString entryCount} fstab entries, findmnt parsed $parsed_count" >&2
        exit 1
      fi
    ''
  )
