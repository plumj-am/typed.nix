#!/usr/bin/env nu
# Extract PostgreSQL GUC metadata from a live PostgreSQL instance (via
# `initdb` + `pg_ctl` + `psql` querying `pg_settings`) and emit versioned JSON
# schemas for typed-postgres.nix.

# Query `pg_settings` from a PostgreSQL binary directory and return a record
# `{ version, fullVersion, directives }`.
def extract-from-postgres [
  postgres_bin: path
]: nothing -> record {
  let tmp = (mktemp --directory)
  let data_dir = ($tmp | path join "data")
  let log_file = ($tmp | path join "pg.log")
  let initdb = ($postgres_bin | path join "initdb")
  let pg_ctl = ($postgres_bin | path join "pg_ctl")
  let psql = ($postgres_bin | path join "psql")

  let result = try {
    let init = (^$initdb --pgdata $data_dir --auth trust --no-sync --username postgres | complete)
    if $init.exit_code != 0 {
      error make { msg: $"initdb failed: ($init.stderr)" }
    }

    let start = (^$pg_ctl --pgdata $data_dir --options $"-k ($tmp) -c listen_addresses=''" --log $log_file start | complete)
    if $start.exit_code != 0 {
      error make { msg: $"pg_ctl start failed: ($start.stderr)" }
    }

    let ver_sql = "SELECT current_setting('server_version');"
    let ver_res = (^$psql --host $tmp --username postgres --dbname postgres --tuples-only --no-align --command $ver_sql | complete)
    if $ver_res.exit_code != 0 {
      error make { msg: $"psql version query failed: ($ver_res.stderr)" }
    }
    let full_version = ($ver_res.stdout | str trim)
    let major_version = ($full_version | split row "." | first | split row " " | first)

    let settings_sql = "
      SELECT json_agg(
        json_build_object(
          'name', name,
          'type', vartype,
          'unit', unit,
          'minVal', min_val,
          'maxVal', max_val,
          'enumVals', enumvals,
          'context', context,
          'category', category
        ) ORDER BY name
      )
      FROM pg_settings;
    "
    let res = (^$psql --host $tmp --username postgres --dbname postgres --tuples-only --no-align --command $settings_sql | complete)
    if $res.exit_code != 0 {
      error make { msg: $"psql pg_settings query failed: ($res.stderr)" }
    }

    let rows = ($res.stdout | from json)
    let directives = (
      $rows
      | reduce --fold {} {|row, acc|
          let base = {
            type: $row.type
            context: $row.context
          }
          let with_unit = if $row.unit != null {
            $base | insert unit $row.unit
          } else {
            $base
          }
          let with_min = if $row.minVal != null {
            $with_unit | insert minVal $row.minVal
          } else {
            $with_unit
          }
          let with_max = if $row.maxVal != null {
            $with_min | insert maxVal $row.maxVal
          } else {
            $with_min
          }
          let with_enum = if $row.enumVals != null {
            $with_max | insert enumVals $row.enumVals
          } else {
            $with_max
          }
          $acc | insert $row.name $with_enum
        }
    )

    ^$pg_ctl --pgdata $data_dir --mode fast stop | complete | ignore
    {
      version: $major_version
      fullVersion: $full_version
      directives: $directives
    }
  } catch {|err|
    ^$pg_ctl --pgdata $data_dir --mode immediate stop | complete | ignore
    rm --recursive --force $tmp
    error make $err
  }

  rm --recursive --force $tmp
  $result
}

# Remove a list of keys from a directive record if present.
def drop-keys [keys: list<string>]: record -> record {
  let start = $in
  $keys | reduce --fold $start {|k, acc|
    if ($k in $acc) {
      $acc | reject $k
    } else {
      $acc
    }
  }
}

# Derive versioned PostgreSQL 14..18 schemas from a live PostgreSQL 17 schema.
def build-versioned-schemas [base17: record]: nothing -> record {
  let d17 = $base17.directives

  # --- PostgreSQL 18 deltas (added over 17) ---------------------------------
  let added_in_18 = {
    io_method: {
      type: "enum"
      context: "postmaster"
      enumVals: ["sync" "worker" "io_uring"]
    }
    io_workers: {
      type: "integer"
      context: "postmaster"
      minVal: "1"
      maxVal: "32"
    }
    io_max_combine_limit: {
      type: "integer"
      context: "postmaster"
      unit: "8kB"
      minVal: "1"
      maxVal: "128"
    }
    io_max_concurrency: {
      type: "integer"
      context: "postmaster"
      minVal: "-1"
      maxVal: "1024"
    }
    autovacuum_worker_slots: {
      type: "integer"
      context: "postmaster"
      minVal: "1"
      maxVal: "262143"
    }
    autovacuum_vacuum_max_threshold: {
      type: "integer"
      context: "sighup"
      minVal: "-1"
      maxVal: "2147483647"
    }
    vacuum_max_eager_freeze_failure_rate: {
      type: "real"
      context: "user"
      minVal: "0"
      maxVal: "1"
    }
    vacuum_truncate: {
      type: "bool"
      context: "user"
    }
    idle_replication_slot_timeout: {
      type: "integer"
      context: "sighup"
      unit: "min"
      minVal: "0"
      maxVal: "35791394"
    }
    max_active_replication_origins: {
      type: "integer"
      context: "postmaster"
      minVal: "0"
      maxVal: "262143"
    }
    oauth_validator_libraries: {
      type: "string"
      context: "postmaster"
    }
    ssl_tls13_ciphers: {
      type: "string"
      context: "sighup"
    }
    ssl_groups: {
      type: "string"
      context: "sighup"
    }
  }
  let d18 = ($d17 | merge $added_in_18)

  # --- PostgreSQL 16 deltas (undo 17 additions, restore 17 removals) --------
  let added_in_17 = [
    "allow_alter_system"
    "summarize_wal"
    "wal_summary_keep_time"
    "sync_replication_slots"
    "synchronized_standby_slots"
    "io_combine_limit"
    "commit_timestamp_buffers"
    "multixact_member_buffers"
    "multixact_offset_buffers"
    "notify_buffers"
    "serializable_buffers"
    "subtransaction_buffers"
    "transaction_buffers"
    "ssl_negotiation"
    "event_triggers"
    "transaction_timeout"
  ]
  let removed_in_17 = {
    old_snapshot_threshold: {
      type: "integer"
      context: "postmaster"
      unit: "min"
      minVal: "-1"
      maxVal: "86400"
    }
    db_user_namespace: {
      type: "bool"
      context: "sighup"
    }
    trace_recovery_messages: {
      type: "enum"
      context: "sighup"
      enumVals: ["debug5" "debug4" "debug3" "debug2" "debug1" "log" "notice" "warning" "error"]
    }
  }
  let d16 = ($d17 | drop-keys $added_in_17 | merge $removed_in_17)

  # --- PostgreSQL 15 deltas (undo 16 additions, restore 16 removals) --------
  let added_in_16 = [
    "scram_iterations"
    "reserved_connections"
    "createrole_self_grant"
    "debug_logical_replication_streaming"
    "debug_parallel_query"
    "enable_presorted_aggregate"
    "gss_accept_delegation"
    "icu_validation_level"
    "vacuum_buffer_usage_limit"
    "send_abort_for_crash"
    "send_abort_for_kill"
  ]
  let removed_in_16 = {
    promote_trigger_file: {
      type: "string"
      context: "sighup"
    }
    vacuum_defer_cleanup_age: {
      type: "integer"
      context: "sighup"
      minVal: "0"
      maxVal: "1000000"
    }
    force_parallel_mode: {
      type: "enum"
      context: "user"
      enumVals: ["off" "on" "regress"]
    }
  }
  let d15 = ($d16 | drop-keys $added_in_16 | merge $removed_in_16)

  # --- PostgreSQL 14 deltas (undo 15 additions, restore 15 removals) --------
  let added_in_15 = [
    "log_startup_progress_interval"
    "recovery_prefetch"
    "wal_decode_buffer_size"
    "recursive_worktable_factor"
    "stats_fetch_consistency"
    "shared_memory_size"
    "shared_memory_size_in_huge_pages"
  ]
  let removed_in_15 = {
    stats_temp_directory: {
      type: "string"
      context: "sighup"
    }
  }
  let d14 = (
    $d15
    | drop-keys $added_in_15
    | merge $removed_in_15
    | upsert wal_compression {
        type: "bool"
        context: "sighup"
      }
  )

  {
    "14": { version: "14", fullVersion: "14", directives: $d14 }
    "15": { version: "15", fullVersion: "15", directives: $d15 }
    "16": { version: "16", fullVersion: "16", directives: $d16 }
    "17": { version: "17", fullVersion: $base17.fullVersion, directives: $d17 }
    "18": { version: "18", fullVersion: "18", directives: $d18 }
  }
}

# Sort record keys alphabetically for deterministic JSON output.
def sort-record []: record -> record {
  let rec = $in
  $rec
  | columns
  | sort
  | reduce --fold {} {|k, acc| $acc | insert $k ($rec | get $k) }
}

def main [
  --postgres-bin: path     # Path to PostgreSQL bin/ directory (contains initdb, pg_ctl, psql)
  --output: path           # Output JSON file (single-version mode) or directory (--all mode)
  --all                    # Emit postgres-14.json .. postgres-18.json into --output directory
]: nothing -> nothing {
  let pg_bin = if $postgres_bin != null {
    $postgres_bin
  } else {
    let found = (which postgres | get --optional 0.path)
    if $found == null {
      error make { msg: "postgres not found in PATH; pass --postgres-bin <dir>" }
    }
    $found | path dirname
  }

  let extracted = (extract-from-postgres $pg_bin)

  if $all {
    let out_dir = if $output != null { $output } else { "." }
    mkdir $out_dir
    let schemas = (build-versioned-schemas $extracted)
    for ver in ($schemas | columns | sort) {
      let s = ($schemas | get $ver)
      let sorted = {
        version: $s.version
        fullVersion: $s.fullVersion
        directives: ($s.directives | sort-record)
      }
      let out_file = ($out_dir | path join $"postgres-($ver).json")
      ($sorted | to json --indent 2) + "\n" | save --force $out_file
      let count = ($sorted.directives | columns | length)
      print $"Wrote ($out_file) [($count) directives]"
    }
  } else {
    let sorted = {
      version: $extracted.version
      fullVersion: $extracted.fullVersion
      directives: ($extracted.directives | sort-record)
    }
    let out_file = if $output != null {
      $output
    } else {
      $"postgres-($extracted.version).json"
    }
    ($sorted | to json --indent 2) + "\n" | save --force $out_file
    let count = ($sorted.directives | columns | length)
    print $"Wrote ($out_file) [($count) directives]"
  }
}
