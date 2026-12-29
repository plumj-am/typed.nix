# Build a derivation containing `etc/sysctl.d/99-typed-sysctl.conf` and
# `kernel-params.txt`, optionally verifying syntax at build time.
{ lib }:
{
  pkgs,
  sysctlText,
  kernelParamsText,
  verify,
  name,
  passthru ? { },
}:
pkgs.runCommand name
  {
    preferLocalBuild = true;
    inherit sysctlText kernelParamsText passthru;
    passAsFile = [
      "sysctlText"
      "kernelParamsText"
    ];
  }
  (
    ''
      mkdir -p "$out/etc/sysctl.d"
      cp "$sysctlTextPath" "$out/etc/sysctl.d/99-typed-sysctl.conf"
      cp "$kernelParamsTextPath" "$out/kernel-params.txt"
    ''
    + lib.optionalString verify ''
      # Verify every non-empty, non-comment line in 99-typed-sysctl.conf has
      # valid `key = value` sysctl.d(5) syntax.
      while IFS= read -r line; do
        [ -z "$line" ] && continue
        case "$line" in
          \#*|\;*) continue ;;
        esac
        if ! printf '%s\n' "$line" | grep -Eq '^[A-Za-z0-9_./-]+[[:space:]]*=[[:space:]]*.*$'; then
          echo "typed-sysctl.nix build verification failed: invalid sysctl.d line: $line" >&2
          exit 1
        fi
      done < "$out/etc/sysctl.d/99-typed-sysctl.conf"

      # Verify kernel-params.txt is at most one line of non-empty tokens.
      line_count=$(wc -l < "$out/kernel-params.txt")
      if [ "$line_count" -gt 1 ]; then
        echo "typed-sysctl.nix build verification failed: kernel-params.txt has $line_count lines (expected <= 1)" >&2
        exit 1
      fi
    ''
  )
