# Write validated postgresql.conf and pg_hba.conf to a store directory and
# optionally verify both at build time against real PostgreSQL.
{ lib }:
{
  pkgs,
  confText,
  hbaText,
  postgresql,
  verify,
  name,
  passthru ? { },
}:
pkgs.runCommand name
  {
    preferLocalBuild = true;
    inherit confText hbaText passthru;
    passAsFile = [
      "confText"
      "hbaText"
    ];
    nativeBuildInputs = lib.optionals verify [ postgresql ];
  }
  (
    ''
      mkdir -p "$out"
      cp "$confTextPath" "$out/postgresql.conf"
      cp "$hbaTextPath" "$out/pg_hba.conf"
    ''
    + lib.optionalString verify ''
      # 1. Verify postgresql.conf via `postgres -D <dir> -C config_file`.
      conf_dir="$TMPDIR/confcheck"
      mkdir -p "$conf_dir"
      cp "$out/postgresql.conf" "$conf_dir/postgresql.conf"
      if ! conf_log=$(postgres -D "$conf_dir" -C config_file 2>&1 >/dev/null); then
        echo "postgres rejected the generated postgresql.conf:" >&2
        echo "$conf_log" >&2
        exit 1
      fi

      # 2. Verify pg_hba.conf (when non-empty) via a temporary initdb + pg_hba_file_rules.
      if [ -s "$out/pg_hba.conf" ]; then
        pgdata="$TMPDIR/pgdata"
        sockdir="$TMPDIR/sock"
        mkdir -p "$sockdir"
        initdb -D "$pgdata" --auth=trust --no-sync -U postgres >/dev/null 2>&1
        # Keep the running server's in-memory `trust` HBA so psql can connect,
        # then overwrite pg_hba.conf on disk and query `pg_hba_file_rules`
        # (which always parses the on-disk pg_hba.conf fresh).
        pg_ctl -D "$pgdata" -o "-k $sockdir -c listen_addresses=" -l "$TMPDIR/pg.log" start >/dev/null 2>&1
        trap 'pg_ctl -D "$pgdata" -m immediate stop >/dev/null 2>&1 || true' EXIT

        cp "$out/pg_hba.conf" "$pgdata/pg_hba.conf"
        hba_errors=$(psql -h "$sockdir" -U postgres -d postgres -v ON_ERROR_STOP=1 -tAc \
          "SELECT 'line ' || line_number || ': ' || error FROM pg_hba_file_rules WHERE error IS NOT NULL AND error NOT LIKE '%cannot match because SSL is disabled%' AND error NOT LIKE '%GSSAPI%';")
        pg_ctl -D "$pgdata" -m fast -w stop >/dev/null 2>&1
        trap - EXIT

        if [ -n "$hba_errors" ]; then
          echo "postgres rejected the generated pg_hba.conf:" >&2
          echo "$hba_errors" >&2
          exit 1
        fi
      fi
    ''
  )
