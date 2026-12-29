# Write a validated nginx.conf to a store path and optionally verify it at
# build time with the real `nginx -t -c <file> -p <tmpdir>`.
{ lib }:
{
  pkgs,
  text,
  nginx,
  verify,
  name,
  passthru ? { },
}:
pkgs.runCommand name
  {
    preferLocalBuild = true;
    inherit text passthru;
    passAsFile = [ "text" ];
    nativeBuildInputs = lib.optionals verify [ nginx ];
  }
  (
    ''
      cp "$textPath" "$out"
    ''
    + lib.optionalString verify ''
      tmpdir="$TMPDIR/nginx-check"
      mkdir -p "$tmpdir/logs"
      cp "$out" "$tmpdir/nginx.conf"

      # In the Nix build sandbox /var/log/nginx does not exist. When the config
      # omits `access_log` inside `http { ... }`, inject a sandbox access_log
      # into the temporary verification copy so `nginx -t` can complete without
      # altering `$out`.
      if grep -qE '^[[:space:]]*http[[:space:]]*\{' "$tmpdir/nginx.conf" \
        && ! grep -qE '^  access_log[[:space:]]' "$tmpdir/nginx.conf"; then
        awk -v logpath="$tmpdir/logs/access.log" '
          !done && /^[[:space:]]*http[[:space:]]*\{/ {
            print
            print "  access_log " logpath ";"
            done = 1
            next
          }
          { print }
        ' "$tmpdir/nginx.conf" > "$tmpdir/nginx.conf.tmp"
        mv "$tmpdir/nginx.conf.tmp" "$tmpdir/nginx.conf"
      fi

      global_args=()
      if ! grep -qE '^[[:space:]]*pid[[:space:]]' "$tmpdir/nginx.conf"; then
        global_args=(-g "pid $tmpdir/nginx.pid;")
      fi

      if ! out_log=$(nginx -t -c "$tmpdir/nginx.conf" -p "$tmpdir" -e "$tmpdir/logs/error.log" "''${global_args[@]}" 2>&1); then
        echo "nginx -t rejected the generated nginx.conf:" >&2
        echo "$out_log" >&2
        exit 1
      fi
    ''
  )
