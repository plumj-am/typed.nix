# Build a derivation containing `etc/security/limits.conf` (or a custom path)
# and optionally verify its limits.conf(5) syntax at build time.
{ lib }:
{
  pkgs,
  text,
  verify,
  name,
  fileName ? "limits.conf",
  allowedItems,
  passthru ? { },
}:
let
  itemsRegex = lib.concatStringsSep "|" allowedItems;
in
pkgs.runCommand name
  {
    preferLocalBuild = true;
    inherit text passthru;
    passAsFile = [ "text" ];
  }
  (
    ''
      mkdir -p "$out/etc/security"
      cp "$textPath" "$out/etc/security/${fileName}"
    ''
    + lib.optionalString verify ''
      # Verify every non-empty, non-comment line has 4 fields:
      #   <domain> <type> <item> <value>
      # with a valid type and schema item.
      line_no=0
      while IFS= read -r line || [ -n "$line" ]; do
        line_no=$((line_no + 1))
        stripped=$(printf '%s\n' "$line" | sed -e 's/#.*//' -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')
        [ -z "$stripped" ] && continue

        set -- $stripped
        if [ "$#" -ne 4 ]; then
          echo "typed-limits.nix build verification failed: line $line_no has $# fields (expected 4): $line" >&2
          exit 1
        fi
        domain=$1
        ltype=$2
        item=$3
        val=$4

        case "$ltype" in
          soft|hard|-) ;;
          *)
            echo "typed-limits.nix build verification failed: line $line_no has invalid type '$ltype': $line" >&2
            exit 1
            ;;
        esac

        if ! printf '%s\n' "$item" | grep -Eq '^(${itemsRegex})$'; then
          echo "typed-limits.nix build verification failed: line $line_no has unknown item '$item': $line" >&2
          exit 1
        fi

        if [ -z "$domain" ] || [ -z "$val" ]; then
          echo "typed-limits.nix build verification failed: line $line_no has empty domain or value: $line" >&2
          exit 1
        fi
      done < "$out/etc/security/${fileName}"
    ''
  )
