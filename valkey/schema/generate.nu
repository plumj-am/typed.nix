#!/usr/bin/env nu
# Extract Valkey/Redis configuration directives, types, bounds, enums, aliases,
# deprecated directives, and defaults directly from Valkey source (`src/config.c`,
# `src/version.h`, and `valkey.conf`).

# Parse a simple C integer expression used in `static_configs[]` bounds/defaults.
def eval-c-int [raw: string, macros: record]: nothing -> any {
  let s = ($raw | str trim)
  if ($s in ["NULL", "ULLONG_MAX", "ULONG_MAX", "LLONG_MAX", "LONG_MAX", "SSIZE_MAX"]) {
    return null
  }
  if $s == "INT_MAX" { return 2147483647 }
  if $s == "INT_MIN" { return (-2147483648) }
  if $s == "UINT_MAX" { return 4294967295 }
  if ($s in $macros) {
    return ($macros | get $s)
  }

  # Strip C integer suffixes like `ll`, `ULL`, `L`, `U`.
  let clean = ($s | str replace --all --regex '([0-9])([uUlL]+)\b' '$1')

  # Handle shift expression: `A << B`
  let shift_m = ($clean | parse --regex '^(\d+)\s*<<\s*(\d+)$')
  if ($shift_m | is-not-empty) {
    let a = ($shift_m.0.capture0 | into int)
    let b = ($shift_m.0.capture1 | into int)
    return ($a * (2 ** $b | into int))
  }

  # Handle multiplication expression: `A * B` or `A * B * C`
  if ($clean | str contains "*") {
    let parts = ($clean | split row "*" | each {|p| $p | str trim })
    if ($parts | all {|p| ($p =~ '^-?\d+$') }) {
      return ($parts | each {|p| $p | into int } | reduce {|it, acc| $acc * $it })
    }
  }

  # Handle octal literal like `0777`
  if ($clean =~ '^0[0-7]+$') {
    mut acc = 0
    for ch in ($clean | split chars | skip 1) {
      $acc = ($acc * 8) + ($ch | into int)
    }
    return $acc
  }

  # Plain decimal integer
  if ($clean =~ '^-?\d+$') {
    return ($clean | into int)
  }

  null
}

# Split top-level comma-separated C macro arguments (respecting quotes & parens).
def split-c-args [arg_str: string]: nothing -> list<string> {
  mut args = []
  mut cur = ""
  mut depth = 0
  mut in_str = false
  mut escaped = false

  for ch in ($arg_str | split chars) {
    if $escaped {
      $cur = $cur + $ch
      $escaped = false
    } else if $in_str {
      $cur = $cur + $ch
      if $ch == "\\" {
        $escaped = true
      } else if $ch == '"' {
        $in_str = false
      }
    } else if $ch == '"' {
      $in_str = true
      $cur = $cur + $ch
    } else if $ch == "(" {
      $depth = $depth + 1
      $cur = $cur + $ch
    } else if $ch == ")" {
      $depth = $depth - 1
      $cur = $cur + $ch
    } else if $ch == "," and $depth == 0 {
      $args = ($args | append ($cur | str trim))
      $cur = ""
    } else {
      $cur = $cur + $ch
    }
  }
  if ($cur | str trim | is-not-empty) {
    $args = ($args | append ($cur | str trim))
  }
  $args
}

# Strip surrounding C double-quotes, or return null for `NULL`.
def parse-c-string [raw: string]: nothing -> any {
  let s = ($raw | str trim)
  if $s == "NULL" {
    return null
  }
  if ($s | str starts-with '"') and ($s | str ends-with '"') {
    return ($s | str substring 1..-2)
  }
  $s
}

# Parse all `configEnum <name>[] = { ... };` tables from `src/config.c`.
def parse-enums [config_c: string]: nothing -> record {
  mut enums = {}
  let matches = ($config_c | parse --regex '(?s)configEnum\s+(\w+)\[\]\s*=\s*\{(.*?)\};')
  for m in $matches {
    let enum_name = $m.capture0
    let body = $m.capture1
    let entries = ($body | parse --regex '\{\s*"([^"]+)"\s*,\s*([^}]+?)\s*\}')
    let values = ($entries | each {|e| $e.capture0 })
    mut by_macro = {}
    for e in $entries {
      let macro_name = ($e.capture1 | str trim)
      if not ($macro_name in $by_macro) {
        $by_macro = ($by_macro | upsert $macro_name $e.capture0)
      }
    }
    $enums = ($enums | upsert $enum_name { values: $values, by_macro: $by_macro })
  }
  $enums
}

# Parse `deprecatedConfig deprecated_configs[] = { ... };` from `src/config.c`.
def parse-deprecated [config_c: string]: nothing -> list<string> {
  let m = ($config_c | parse --regex '(?s)deprecatedConfig\s+deprecated_configs\[\]\s*=\s*\{(.*?)\};')
  if ($m | is-empty) {
    return []
  }
  $m.0.capture0
  | parse --regex '\{\s*"([^"]+)"'
  | each {|e| $e.capture0 }
  | sort
}

# Parse active (non-commented) defaults from `valkey.conf`.
def parse-valkey-conf-defaults [valkey_conf: string]: nothing -> record {
  mut defaults = {}
  for line in ($valkey_conf | lines) {
    let trimmed = ($line | str trim)
    if ($trimmed | is-empty) or ($trimmed | str starts-with "#") {
      continue
    }
    let parts = ($trimmed | split row --regex '\s+' --number 2)
    if ($parts | length) == 2 {
      let key = ($parts.0 | str lowercase)
      let val = ($parts.1 | str trim)
      if ($key in $defaults) {
        let prev = ($defaults | get $key)
        if ($prev | describe) == "string" {
          $defaults = ($defaults | upsert $key [$prev, $val])
        } else {
          $defaults = ($defaults | upsert $key ($prev | append $val))
        }
      } else {
        $defaults = ($defaults | upsert $key $val)
      }
    }
  }
  $defaults
}

# Parse `#define` integer/string macros from `src/server.h` and `src/config.c`.
def parse-macros [src_dir: path]: nothing -> record {
  mut macros = {
    CONFIG_DEFAULT_HZ: 10
    CONFIG_ACTIVE_DEFRAG_DEFAULT: 0
    IO_THREADS_MAX_NUM: 128
    SERVER_NAME: "valkey"
    CONFIG_DEFAULT_PROC_TITLE_TEMPLATE: "{title} {listen-addr} {server-mode}"
  }
  let server_h_path = ($src_dir | path join "src" "server.h")
  if ($server_h_path | path exists) {
    let server_h = (open --raw $server_h_path)
    for m in ($server_h | parse --regex '(?m)^#define\s+(CONFIG_DEFAULT_HZ|IO_THREADS_MAX_NUM|CONFIG_ACTIVE_DEFRAG_DEFAULT)\s+(\d+)') {
      $macros = ($macros | upsert $m.capture0 ($m.capture1 | into int))
    }
  }
  $macros
}

# Special directives handled by `createSpecialConfig` in `src/config.c`.
def special-config-meta [name: string, conf_defaults: record]: nothing -> record {
  match $name {
    "dir" => { type: "string", default: ($conf_defaults | get --optional "dir" | default "./"), allow_empty: false }
    "save" => { type: "save", default: ($conf_defaults | get --optional "save" | default "3600 1 300 100 60 10000"), multi: true, multi_arg: true }
    "client-output-buffer-limit" => { type: "client_output_buffer_limit", default: ($conf_defaults | get --optional "client-output-buffer-limit"), multi: true, multi_arg: true }
    "oom-score-adj-values" => { type: "oom_score_adj_values", default: "0 200 800", multi_arg: true }
    "notify-keyspace-events" => { type: "notify_keyspace_events", default: "", allow_empty: true }
    "bind" => { type: "bind", default: ($conf_defaults | get --optional "bind" | default "127.0.0.1 -::1"), multi_arg: true }
    "rdma-bind" => { type: "bind", default: null, multi_arg: true }
    "replicaof" => { type: "replicaof", default: null, multi_arg: true }
    "latency-tracking-info-percentiles" => { type: "percentiles", default: "50 99 99.9", multi_arg: true }
    _ => { type: "string", default: null }
  }
}

def main [
  --valkey-src: path       # Path to unpacked Valkey source tree (contains src/config.c and valkey.conf)
  --output: path           # Destination JSON file path
  --version: string        # Optional major.minor schema version override (default: extracted from src/version.h)
]: nothing -> nothing {
  let config_c_path = ($valkey_src | path join "src" "config.c")
  let valkey_conf_path = ($valkey_src | path join "valkey.conf")
  let version_h_path = ($valkey_src | path join "src" "version.h")

  if not ($config_c_path | path exists) {
    error make { msg: $"src/config.c not found under ($valkey_src)" }
  }

  let config_c = (open --raw $config_c_path)
  let valkey_conf = if ($valkey_conf_path | path exists) { open --raw $valkey_conf_path } else { "" }

  let full_version = if ($version_h_path | path exists) {
    let vh = (open --raw $version_h_path)
    let vm = ($vh | parse --regex '#define\s+VALKEY_VERSION\s+"([^"]+)"')
    if ($vm | is-not-empty) { $vm.0.capture0 } else { "0.0.0" }
  } else {
    "0.0.0"
  }

  let schema_version = if $version != null {
    $version
  } else {
    let parts = ($full_version | split row ".")
    if ($parts | length) >= 2 { $"($parts.0).($parts.1)" } else { $full_version }
  }

  let enums = (parse-enums $config_c)
  let deprecated = (parse-deprecated $config_c)
  let conf_defaults = (parse-valkey-conf-defaults $valkey_conf)
  let macros = (parse-macros $valkey_src)

  # Extract the `static_configs[] = { ... };` block.
  let static_match = ($config_c | parse --regex '(?s)standardConfig\s+static_configs\[\]\s*=\s*\{(.*?)\n\};')
  if ($static_match | is-empty) {
    error make { msg: "could not locate `static_configs[]` in src/config.c" }
  }
  let static_block = ($static_match.0.capture0 | str replace --all --regex '(?s)#ifdef\s+LOG_REQ_RES\b.*?#endif' '')

  mut directives = {}
  mut aliases = {}

  # Match each `create*Config(...)` invocation in `static_configs[]`.
  let calls = ($static_block | parse --regex '(?m)^\s*(create\w+Config)\(([^\n]+)\),\s*(?:/\*.*\*/\s*)?$')

  for call in $calls {
    let macro = $call.capture0
    let args = (split-c-args $call.capture1)
    let name = (parse-c-string $args.0 | str lowercase)
    let alias = (parse-c-string $args.1)
    let flags_str = $args.2

    let immutable = ($flags_str | str contains "IMMUTABLE_CONFIG")
    let hidden = ($flags_str | str contains "HIDDEN_CONFIG")
    let sensitive = ($flags_str | str contains "SENSITIVE_CONFIG")
    let multi_arg = ($flags_str | str contains "MULTI_ARG_CONFIG")

    mut entry: record = {
      type: "string"
      default: null
    }

    if $macro == "createBoolConfig" {
      let def_int = (eval-c-int $args.4 $macros)
      $entry = {
        type: "bool"
        default: ($def_int == 1)
      }
    } else if ($macro in ["createStringConfig", "createSDSConfig"]) {
      let allow_empty = ($args.3 | str contains "ALLOW_EMPTY_STRING")
      let raw_def = ($args.5 | str trim)
      let def_val = if ($raw_def in $macros) {
        $macros | get $raw_def
      } else {
        parse-c-string $raw_def
      }
      $entry = {
        type: "string"
        default: $def_val
        allow_empty: $allow_empty
      }
    } else if $macro == "createEnumConfig" {
      let enum_name = ($args.3 | str trim)
      let enum_info = ($enums | get --optional $enum_name)
      if $enum_info == null {
        error make { msg: $"unknown enum `($enum_name)` referenced by directive `($name)`" }
      }
      let raw_def = ($args.5 | str trim)
      let def_val = if ($raw_def in $enum_info.by_macro) {
        $enum_info.by_macro | get $raw_def
      } else if $raw_def == "0" {
        if ($enum_info.values | is-not-empty) { $enum_info.values.0 } else { null }
      } else {
        null
      }
      $entry = {
        type: (if $multi_arg { "enum_multi" } else { "enum" })
        values: $enum_info.values
        default: $def_val
      }
    } else if $macro == "createSpecialConfig" {
      $entry = (special-config-meta $name $conf_defaults)
    } else {
      # Numeric configs: createIntConfig, createUIntConfig, createLongConfig,
      # createULongConfig, createLongLongConfig, createULongLongConfig,
      # createSizeTConfig, createSSizeTConfig, createTimeTConfig, createOffTConfig
      let lower = (eval-c-int $args.3 $macros)
      let upper = (eval-c-int $args.4 $macros)
      let def_val = (eval-c-int $args.6 $macros)
      let num_flags = $args.7

      let is_octal = ($num_flags | str contains "OCTAL_CONFIG")
      let is_memory = ($num_flags | str contains "MEMORY_CONFIG")
      let is_percent = ($num_flags | str contains "PERCENT_CONFIG")
      let is_signed_mem = ($num_flags | str contains "SIGNED_MEMORY_CONFIG")

      let dtype = if $is_octal {
        "octal"
      } else if ($is_memory and $is_percent) {
        "memory_or_percent"
      } else if ($is_memory and $is_signed_mem) {
        "signed_memory"
      } else if $is_memory {
        "memory"
      } else {
        "int"
      }

      $entry = {
        type: $dtype
        default: $def_val
        min: $lower
        max: $upper
      }
    }

    if $alias != null {
      let alias_lc = ($alias | str lowercase)
      $entry = ($entry | upsert alias $alias_lc)
      $aliases = ($aliases | upsert $alias_lc $name)
    }
    if $immutable { $entry = ($entry | upsert immutable true) }
    if $hidden { $entry = ($entry | upsert hidden true) }
    if $sensitive { $entry = ($entry | upsert sensitive true) }
    if $multi_arg { $entry = ($entry | upsert multi_arg true) }

    $directives = ($directives | upsert $name $entry)
  }

  # File-level directives handled directly in `loadServerConfigFromString`.
  let file_directives = {
    "include": { type: "string", default: null, multi: true, allow_empty: false }
    "rename-command": { type: "rename_command", default: null, multi: true, multi_arg: true }
    "loadmodule": { type: "string", default: null, multi: true, multi_arg: true, allow_empty: false }
    "user": { type: "string", default: null, multi: true, multi_arg: true, allow_empty: false }
    "role": { type: "string", default: null, multi: true, multi_arg: true, allow_empty: false }
  }
  for k in ($file_directives | columns) {
    $directives = ($directives | upsert $k ($file_directives | get $k))
  }

  # Sort directives and aliases deterministically for clean diffs.
  mut sorted_directives = {}
  for k in ($directives | columns | sort) {
    $sorted_directives = ($sorted_directives | upsert $k ($directives | get $k))
  }
  mut sorted_aliases = {}
  for k in ($aliases | columns | sort) {
    $sorted_aliases = ($sorted_aliases | upsert $k ($aliases | get $k))
  }

  let schema = {
    version: $schema_version
    valkey_version: $full_version
    directives: $sorted_directives
    aliases: $sorted_aliases
    deprecated: $deprecated
  }

  $schema | to json --indent 2 | save --force $output
  print $"Wrote ($output): Valkey ($full_version) \(schema ($schema_version)\) with ($sorted_directives | columns | length) directives, ($sorted_aliases | columns | length) aliases, ($deprecated | length) deprecated"
}
