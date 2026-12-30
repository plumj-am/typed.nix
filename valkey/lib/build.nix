# Write a validated valkey.conf to a store path and optionally verify it at
# build time against real `valkey-server`.
{ lib }:
{
  pkgs,
  text,
  valkey,
  verify,
  name,
  passthru ? { },
}:
pkgs.runCommand name
  {
    preferLocalBuild = true;
    inherit text passthru;
    passAsFile = [ "text" ];
    nativeBuildInputs = lib.optionals verify [ valkey ];
  }
  (
    ''
      cp "$textPath" "$out"
    ''
    + lib.optionalString verify ''
      # Verify the generated valkey.conf by feeding it to `valkey-server` with
      # `--port 0 --tls-port 0 --unixsocket ""` so it parses and validates the
      # entire config file, logs `Configuration loaded`, and exits cleanly
      # without binding any sockets.
      work_dir="$TMPDIR/valkey-check"
      mkdir -p "$work_dir"
      check_conf="$TMPDIR/verify.conf"

      # Rewrite runtime-only filesystem paths (`dir`, `logfile`) that do not
      # exist inside the Nix build sandbox while leaving all directive names
      # and values intact for valkey-server to validate.
      cp "$out" "$check_conf"
      sed -i \
        -e "s|^[[:space:]]*dir[[:space:]].*|dir $work_dir|I" \
        -e "s|^[[:space:]]*logfile[[:space:]].*|logfile \"\"|I" \
        "$check_conf"

      out_log=$(valkey-server "$check_conf" \
        --port 0 \
        --tls-port 0 \
        --unixsocket "" \
        --dir "$work_dir" \
        --daemonize no \
        --supervised no \
        --logfile "" \
        --pidfile "" \
        --bind "" \
        --cluster-enabled no \
        --syslog-enabled no \
        --requirepass "" \
        --aclfile "" \
        --replicaof no one \
        2>&1 || true)

      if ! printf '%s\n' "$out_log" | grep -q "Configuration loaded"; then
        echo "valkey-server rejected the generated valkey.conf:" >&2
        echo "$out_log" >&2
        exit 1
      fi
    ''
  )
