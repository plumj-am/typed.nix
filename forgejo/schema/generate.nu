#!/usr/bin/env nu
# Extract Forgejo `app.ini` schema (sections, dynamic section templates, keys,
# types, enums, and defaults) from a Forgejo source tree's
# `custom/conf/app.example.ini`.

const FREEFORM_SECTIONS = [
  "git.config"
  "highlight.mapping"
  "repository.mimetype_mapping"
  "mailer.override_header"
]

# Curated enum definitions for Forgejo settings where `app.example.ini`
# documents a closed set of allowed values.
def curated-enums []: nothing -> record {
  {
    "DEFAULT.RUN_MODE": { values: [ "dev" "prod" ] caseInsensitive: false }
    "server.PROTOCOL": { values: [ "http" "https" "http+unix" "fcgi" "fcgi+unix" ] caseInsensitive: false }
    "server.SSL_MIN_VERSION": { values: [ "" "TLSv1.0" "TLSv1.1" "TLSv1.2" "TLSv1.3" ] caseInsensitive: false }
    "server.SSL_MAX_VERSION": { values: [ "" "TLSv1.0" "TLSv1.1" "TLSv1.2" "TLSv1.3" ] caseInsensitive: false }
    "database.DB_TYPE": { values: [ "mysql" "postgres" "sqlite3" ] caseInsensitive: false }
    "database.SSL_MODE": { values: [ "disable" "require" "verify-ca" "verify-full" "prefer" "true" "false" "skip-verify" ] caseInsensitive: false }
    "log.LEVEL": { values: [ "Trace" "Debug" "Info" "Warn" "Error" "Critical" "Fatal" "None" ] caseInsensitive: true }
    "log.STACKTRACE_LEVEL": { values: [ "Trace" "Debug" "Info" "Warn" "Error" "Critical" "Fatal" "None" ] caseInsensitive: true }
    "log.%(WriterMode).LEVEL": { values: [ "" "Trace" "Debug" "Info" "Warn" "Error" "Critical" "Fatal" "None" ] caseInsensitive: true }
    "log.conn.PROTOCOL": { values: [ "tcp" "unix" "udp" ] caseInsensitive: false }
    "session.PROVIDER": { values: [ "memory" "file" "redis" "db" "mysql" "couchbase" "memcache" "postgres" ] caseInsensitive: false }
    "session.SAME_SITE": { values: [ "none" "lax" "strict" ] caseInsensitive: true }
    "cache.ADAPTER": { values: [ "memory" "redis" "memcache" "twoqueue" ] caseInsensitive: false }
    "mailer.PROTOCOL": { values: [ "" "smtp" "smtps" "smtp+starttls" "smtp+unix" "sendmail" "dummy" ] caseInsensitive: false }
    "repository.pull-request.DEFAULT_MERGE_STYLE": { values: [ "merge" "rebase" "rebase-merge" "squash" "fast-forward-only" ] caseInsensitive: false }
    "repository.pull-request.DEFAULT_UPDATE_STYLE": { values: [ "merge" "rebase" ] caseInsensitive: false }
    "repository.signing.FORMAT": { values: [ "openpgp" "ssh" ] caseInsensitive: false }
    "storage.STORAGE_TYPE": { values: [ "local" "minio" ] caseInsensitive: false }
    "storage.my_minio.STORAGE_TYPE": { values: [ "local" "minio" ] caseInsensitive: false }
    "storage.my_minio.MINIO_BUCKET_LOOKUP": { values: [ "" "auto" "dns" "path" ] caseInsensitive: false }
    "queue.TYPE": { values: [ "channel" "persistable-channel" "level" "redis" "dummy" "immediate" ] caseInsensitive: false }
    "indexer.ISSUE_INDEXER_TYPE": { values: [ "bleve" "db" "elasticsearch" "meilisearch" ] caseInsensitive: false }
    "indexer.REPO_INDEXER_TYPE": { values: [ "bleve" "elasticsearch" "meilisearch" ] caseInsensitive: false }
    "actions.LOG_COMPRESSION": { values: [ "zstd" "none" ] caseInsensitive: false }
    "actions.ID_TOKEN_SIGNING_ALGORITHM": { values: [ "RS256" "ES256" "RS384" "ES384" "RS512" "ES512" "PS256" "PS384" "PS512" ] caseInsensitive: false }
    "markup.asciidoc.RENDER_CONTENT_MODE": { values: [ "sanitized" "no-sanitizer" "iframe" ] caseInsensitive: false }
    "security.PASSWORD_HASH_ALGO": { values: [ "pbkdf2" "pbkdf2_hi" "pbkdf2_v1" "pbkdf2_v2" "argon2" "scrypt" "bcrypt" ] caseInsensitive: false }
    "service.DEFAULT_USER_VISIBILITY": { values: [ "public" "limited" "private" ] caseInsensitive: false }
    "service.DEFAULT_ORG_VISIBILITY": { values: [ "public" "limited" "private" ] caseInsensitive: false }
    "service.CAPTCHA_TYPE": { values: [ "image" "recaptcha" "hcaptcha" "mcaptcha" "cfturnstile" ] caseInsensitive: false }
    "ui.DEFAULT_SHOW_FULL_NAME": { values: [ "true" "false" ] caseInsensitive: true }
  }
}

# Strip an inline `; comment` outside double quotes and trim whitespace.
def strip-inline-comment [raw: string]: nothing -> string {
  mut in_quote = false
  mut out = ""
  for ch in ($raw | split chars) {
    if $ch == '"' {
      $in_quote = (not $in_quote)
      $out = ($out + $ch)
    } else if ($ch == ';') and (not $in_quote) {
      break
    } else {
      $out = ($out + $ch)
    }
  }
  $out | str trim
}

# Remove surrounding double quotes if present.
def unquote [val: string]: nothing -> string {
  let len = ($val | str length)
  if $len >= 2 and ($val | str starts-with '"') and ($val | str ends-with '"') {
    $val | str substring 1..($len - 2)
  } else {
    $val
  }
}

# Infer the schema type for a `(section, key, default_val, doc)` tuple.
def infer-spec [
  section: string
  key: string
  default_val: string
  doc: string
  enums: record
]: nothing -> record {
  let full_key = $"($section).($key)"
  let enum_def = ($enums | get --optional $full_key)
  if $enum_def != null {
    if ($enum_def.values == [ "true" "false" ]) {
      return { type: "bool" default: $default_val }
    }
    return {
      type: "enum"
      values: $enum_def.values
      caseInsensitive: $enum_def.caseInsensitive
      default: $default_val
    }
  }

  let val = (unquote $default_val)
  let low_val = ($val | str downcase)

  # Human-readable byte sizes (go-humanize.ParseBytes, e.g. packages.LIMIT_SIZE_*)
  if ($section == "packages" and ($key == "LIMIT_TOTAL_OWNER_SIZE" or ($key | str starts-with "LIMIT_SIZE_"))) or ($doc =~ '1 MB.*1 GiB') {
    return { type: "size" default: $val }
  }

  # Booleans
  if $low_val == "true" or $low_val == "false" {
    return { type: "bool" default: $low_val }
  }

  # Go durations (e.g. 5s, 30s, 10m, 3h, 24h, -1s)
  if ($val =~ '^-?[0-9]+(\.[0-9]+)?(ns|us|µs|ms|s|m|h)+$') {
    return { type: "duration" default: $val }
  }

  # Integers
  if ($val =~ '^-?[0-9]+$') {
    return { type: "int" default: $val }
  }

  # Floats
  if ($val =~ '^-?[0-9]+\.[0-9]+$') {
    return { type: "float" default: $val }
  }

  # URLs
  if (
    ($key | str ends-with "_URL")
    or ($key | str ends-with "_URI")
    or $key == "URL"
    or $key == "CONN_STR"
  ) and (not ($key | str starts-with "ENABLE_")) and (not ($key | str starts-with "DISABLE_")) and (not ($key | str starts-with "ALLOW_")) {
    return { type: "url" default: $val }
  }

  # Paths
  if (
    ($key | str ends-with "_PATH")
    or ($key | str ends-with "_FILE")
    or ($key | str ends-with "_DIR")
    or $key == "PATH"
    or $key == "DATADIR"
    or $key == "ROOT"
  ) and (not ($key | str starts-with "ENABLE_")) and (not ($key | str starts-with "DISABLE_")) and (not ($key | str starts-with "USE_")) {
    return { type: "path" default: $val }
  }

  { type: "string" default: $val }
}

# Sort a record's keys lexicographically for deterministic JSON output.
def sort-record [rec: record]: nothing -> record {
  let keys = ($rec | columns | sort)
  $keys | reduce --fold {} {|k, acc| $acc | insert $k ($rec | get $k) }
}

def main [
  --src: path         # Path to Forgejo source tree containing custom/conf/app.example.ini
  --version: string   # Forgejo version string (e.g. "17.0.5")
  --output: path      # Output JSON schema path
]: nothing -> nothing {
  let ini_path = ($src | path join "custom" "conf" "app.example.ini")
  if not ($ini_path | path exists) {
    error make { msg: $"app.example.ini not found at ($ini_path)" }
  }

  let major_match = ($version | parse --regex '^([0-9]+)')
  if ($major_match | is-empty) {
    error make { msg: $"cannot extract major version from '($version)'" }
  }
  let major = ($major_match | first | get capture0)

  let enums = (curated-enums)
  let lines = (open --raw $ini_path | lines)

  mut current_section = "DEFAULT"
  mut doc_lines = []
  mut raw_sections = { DEFAULT: {} }

  for line in $lines {
    let trimmed = ($line | str trim)

    if ($trimmed | is-empty) {
      $doc_lines = []
      continue
    }

    # Section header: `[section]`, `;[section]`, or `; [section]`
    let sec_match = ($trimmed | parse --regex '^;?\s*\[([^\]]+)\]$')
    if ($sec_match | is-not-empty) {
      $current_section = ($sec_match | first | get capture0 | str trim)
      if ($raw_sections | get --optional $current_section) == null {
        $raw_sections = ($raw_sections | insert $current_section {})
      }
      $doc_lines = []
      continue
    }

    # Documentation comment line (`;; ...`)
    if ($trimmed | str starts-with ";;") {
      $doc_lines = ($doc_lines | append ($trimmed | str replace --regex '^;+\s*' ''))
      continue
    }

    # Key = Value line (either active `KEY = val` or single-semicolon `;KEY = val`)
    let kv_match = ($trimmed | parse --regex '^;?([A-Za-z0-9_.-]+)\s*=\s*(.*)$')
    if ($kv_match | is-not-empty) {
      let key = ($kv_match | first | get capture0)
      let raw_val = ($kv_match | first | get capture1)
      let cleaned = (strip-inline-comment $raw_val)
      let doc = ($doc_lines | str join " ")
      let spec = (infer-spec $current_section $key $cleaned $doc $enums)

      let sec_map = ($raw_sections | get --optional $current_section | default {})
      if ($sec_map | get --optional $key) == null {
        $raw_sections = ($raw_sections | upsert $current_section ($sec_map | insert $key $spec))
      }
      $doc_lines = []
      continue
    }

    # Other single-semicolon comments (e.g. `; Timeout to wait...`)
    if ($trimmed | str starts-with ";") {
      $doc_lines = ($doc_lines | append ($trimmed | str replace --regex '^;+\s*' ''))
    }
  }

  # Merge dynamic section templates from illustrative sections in app.example.ini.
  let log_template = (
    ($raw_sections | get --optional "log.%(WriterMode)" | default {})
    | merge ($raw_sections | get --optional "log.console" | default {})
    | merge ($raw_sections | get --optional "log.file" | default {})
    | merge ($raw_sections | get --optional "log.conn" | default {})
  )

  let storage_template = (
    ($raw_sections | get --optional "storage" | default {})
    | merge ($raw_sections | get --optional "storage.my_minio" | default {})
    | merge ($raw_sections | get --optional "storage.repo-archive" | default {})
    | merge ($raw_sections | get --optional "storage.packages" | default {})
    | merge ($raw_sections | get --optional "storage.actions_log" | default {})
    | merge ($raw_sections | get --optional "storage.actions_artifacts" | default {})
    | merge {
      PATH: { type: "path" default: "" }
      SERVE_DIRECT: { type: "bool" default: "false" }
      MINIO_BASE_PATH: { type: "path" default: "" }
      MINIO_CHECKSUM_ALGORITHM: { type: "string" default: "default" }
      MINIO_SERVE_DIRECT_URL_PARAMS: { type: "string" default: "" }
    }
  )

  let queue_template = ($raw_sections | get --optional "queue" | default {})

  # Collect union of all keys across `cron.*` sections for dynamic `cron.<task>`.
  mut cron_template = {
    ENABLED: { type: "bool" default: "true" }
    RUN_AT_START: { type: "bool" default: "false" }
    SCHEDULE: { type: "string" default: "" }
    NO_SUCCESS_NOTICE: { type: "bool" default: "false" }
    NOTICE_ON_SUCCESS: { type: "bool" default: "false" }
  }
  for col in ($raw_sections | columns) {
    if ($col | str starts-with "cron.") {
      $cron_template = ($cron_template | merge ($raw_sections | get $col))
    }
  }

  let markup_template = (
    ($raw_sections | get --optional "markup.asciidoc" | default {})
    | merge {
      NEED_POSTPROCESS: { type: "bool" default: "true" }
    }
  )

  let markup_sanitizer_template = (
    ($raw_sections | get --optional "markup.sanitizer.1" | default {})
    | merge {
      ALLOW_DATA_URI_IMAGES: { type: "bool" default: "false" }
    }
  )

  let funding_template = (
    ($raw_sections | get --optional "funding.example" | default {})
    | merge {
      NAME: { type: "string" default: "" }
      DISPLAY_NAME: { type: "string" default: "" }
      ICON: { type: "string" default: "" }
      URL: { type: "url" default: "" }
    }
  )

  # Build final static sections map (excluding placeholder `log.%(WriterMode)`).
  let dynamic_sections = (sort-record {
    log: { keys: (sort-record $log_template) }
    storage: { keys: (sort-record $storage_template) }
    queue: { keys: (sort-record $queue_template) }
    cron: { keys: (sort-record $cron_template) }
    markup: { keys: (sort-record $markup_template) }
    "markup.sanitizer": { keys: (sort-record $markup_sanitizer_template) }
    funding: { keys: (sort-record $funding_template) }
  })

  # Ensure `repository.pull-request` includes `DEFAULT_UPDATE_STYLE` (present in Go
  # `modules/setting/repository.go` even when omitted from `app.example.ini`).
  if ($raw_sections | get --optional "repository.pull-request") != null {
    let pr = ($raw_sections | get "repository.pull-request")
    if ($pr | get --optional "DEFAULT_UPDATE_STYLE") == null {
      $raw_sections = ($raw_sections | upsert "repository.pull-request" ($pr | insert "DEFAULT_UPDATE_STYLE" {
        type: "enum"
        values: [ "merge" "rebase" ]
        caseInsensitive: false
        default: "merge"
      }))
    }
  }

  let dyn_prefixes = ($dynamic_sections | columns | sort-by {|p| $p | str length } --reverse)

  mut sections = {}
  for sec_name in ($raw_sections | columns | sort) {
    if $sec_name == "log.%(WriterMode)" {
      continue
    }
    let is_freeform = ($sec_name in $FREEFORM_SECTIONS)
    mut sec_keys = ($raw_sections | get $sec_name)
    # Merge parent dynamic template keys into concrete subsections (e.g. `log.console`
    # inherits `LEVEL`, `MODE`, etc. from `log`; `storage.packages` inherits `storage`).
    for p in $dyn_prefixes {
      if ($sec_name | str starts-with $"($p).") {
        $sec_keys = (($dynamic_sections | get $p | get keys) | merge $sec_keys)
        break
      }
    }
    let keys = (sort-record $sec_keys)
    $sections = ($sections | insert $sec_name {
      freeform: $is_freeform
      keys: $keys
    })
  }

  # Ensure `storage` static section also accepts all storage keys (e.g. PATH, MINIO_*).
  if ($sections | get --optional "storage") != null {
    $sections = ($sections | upsert "storage" {
      freeform: false
      keys: (sort-record $storage_template)
    })
  }

  let schema = {
    version: $version
    major: $major
    sections: $sections
    dynamicSections: $dynamic_sections
  }

  let out_dir = ($output | path dirname)
  mkdir $out_dir
  $schema | to json --indent 2 | save --force $output

  let total_keys = ($sections | values | each {|s| $s.keys | columns | length } | math sum)
  print $"Wrote ($output): Forgejo ($version) \(major ($major)\) — ($sections | columns | length) sections, ($total_keys) keys, ($dynamic_sections | columns | length) dynamic templates"
}
