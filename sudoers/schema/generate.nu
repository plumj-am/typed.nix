#!/usr/bin/env nu
# Generate a versioned sudoers Defaults schema from sudo's `def_data.in`
# (plugins/sudoers/def_data.in).
#
# Usage:
#   nu sudoers/schema/generate.nu --def-data path/to/def_data.in --version 1.9.17 --output sudoers/schema/sudo-1.9.17.json
#   nu sudoers/schema/generate.nu --def-data path/to/def_data.in --version 1.9.17 --visudo /path/to/visudo --verify-live

const TYPE_MAP = {
  T_FLAG: "flag"
  T_INT: "int"
  T_UINT: "uint"
  T_STR: "str"
  T_MODE: "mode"
  T_LIST: "list"
  T_LOGFAC: "logfac"
  T_LOGPRI: "logpri"
  T_TUPLE: "tuple"
  T_TIMESPEC: "timespec"
  T_TIMEOUT: "timeout"
  T_RLIMIT: "rlimit"
  T_PLUGIN: "plugin"
}

const SCOPES = [ "global" "host" "user" "cmnd" "runas" ]

const TAGS = [
  "EXEC"
  "FOLLOW"
  "INTERCEPT"
  "LOG_INPUT"
  "LOG_OUTPUT"
  "MAIL"
  "NOEXEC"
  "NOFOLLOW"
  "NOINTERCEPT"
  "NOLOG_INPUT"
  "NOLOG_OUTPUT"
  "NOMAIL"
  "NOPASSWD"
  "NOSETENV"
  "PASSWD"
  "SETENV"
]

const ENUMS = {
  syslog_facility: [
    "auth"
    "authpriv"
    "daemon"
    "local0"
    "local1"
    "local2"
    "local3"
    "local4"
    "local5"
    "local6"
    "local7"
    "user"
  ]
  syslog_priority: [
    "alert"
    "crit"
    "debug"
    "emerg"
    "err"
    "info"
    "none"
    "notice"
    "warning"
  ]
}

const SAMPLE_VALUES = {
  int: "3"
  uint: "3"
  str: "example"
  path: "/var/log/sudo.log"
  chpath: "/tmp"
  mode: "0022"
  list: "\"FOO BAR\""
  logfac: "auth"
  logpri: "notice"
  timespec: "15"
  timeout: "5m"
  rlimit: "default"
  plugin: "example"
}

# Parse `plugins/sudoers/def_data.in` into a sorted record of Defaults option specs.
def parse-def-data [def_data_path: path]: nothing -> record {
  let raw_lines = (open --raw $def_data_path | decode utf-8 | lines)

  # State machine over def_data.in entries:
  #   var_name          (non-indented, non-comment, non-blank)
  #     TYPE            (tab-indented)
  #     "description"   (tab-indented)
  #     val1 val2 ...   (optional tab-indented line when TYPE includes T_TUPLE)
  mut entries = {}
  mut current_name = ""
  mut current_fields = []

  let flush = {|name: string, fields: list<string>, acc: record|
    if $name == "" {
      $acc
    } else {
      if ($fields | is-empty) {
        error make { msg: $"def_data.in entry `($name)` has no type line" }
      }
      let type_tokens = ($fields.0 | split row "|" | each { str trim } | where { is-not-empty })
      let base_tokens = ($type_tokens | where {|t| $t in ($TYPE_MAP | columns) })
      if ($base_tokens | is-empty) {
        error make { msg: $"def_data.in entry `($name)` has unknown base type: ($fields.0)" }
      }
      let base_type = ($TYPE_MAP | get $base_tokens.0)
      let has_bool = ("T_BOOL" in $type_tokens)
      let has_path = ("T_PATH" in $type_tokens)
      let has_chpath = ("T_CHPATH" in $type_tokens)
      let has_space = ("T_SPACE" in $type_tokens)

      let negatable = ($base_type == "flag") or $has_bool
      let bare_allowed = ($base_type == "flag") or ($base_type == "logfac") or (($base_type == "tuple") and $has_bool)

      mut spec = {
        type: $base_type
        negatable: $negatable
        bareAllowed: $bare_allowed
      }

      if $has_path {
        $spec = ($spec | insert path "path")
      } else if $has_chpath {
        $spec = ($spec | insert path "chpath")
      }

      if $has_space {
        $spec = ($spec | insert preserveSpaces true)
      }

      if $base_type == "tuple" {
        if ($fields | length) < 3 {
          error make { msg: $"def_data.in tuple entry `($name)` missing values line" }
        }
        let tuple_vals = ($fields.2 | split row --regex '\s+' | where { is-not-empty })
        $spec = ($spec | insert values $tuple_vals)
      }

      $acc | insert $name $spec
    }
  }

  for line in $raw_lines {
    let trimmed = ($line | str trim)
    if $trimmed == "" or ($trimmed | str starts-with "#") {
      continue
    }
    if ($line | str starts-with "\t") or ($line | str starts-with " ") {
      $current_fields ++= [ $trimmed ]
    } else {
      $entries = (do $flush $current_name $current_fields $entries)
      $current_name = $trimmed
      $current_fields = []
    }
  }
  $entries = (do $flush $current_name $current_fields $entries)

  # Sort keys deterministically.
  let final_entries = $entries
  $final_entries | columns | sort | reduce --fold {} {|k, acc| $acc | insert $k ($final_entries | get $k) }
}

# Verify every option in the generated schema against live `visudo --check --strict`.
def verify-live [schema: record, visudo_bin: string]: nothing -> nothing {
  let tmp = (mktemp --directory)
  let errors = try {
    mut found = []
    let cfg = ($tmp | path join "test.sudoers")

    for item in ($schema.defaults | items {|name, spec| { name: $name, spec: $spec } }) {
      let line = if $item.spec.type == "flag" {
        $"Defaults ($item.name)\nDefaults !($item.name)\n"
      } else if $item.spec.type == "tuple" {
        let v = $item.spec.values.0
        let base = $"Defaults ($item.name)=($v)\n"
        if $item.spec.negatable {
          $"($base)Defaults !($item.name)\n"
        } else {
          $base
        }
      } else {
        let sample = if $item.name == "sudoers_locale" {
          "C"
        } else if ($item.spec | get --optional path) == "path" {
          $SAMPLE_VALUES.path
        } else if ($item.spec | get --optional path) == "chpath" {
          $SAMPLE_VALUES.chpath
        } else {
          $SAMPLE_VALUES | get $item.spec.type
        }
        let base = $"Defaults ($item.name)=($sample)\n"
        if $item.spec.negatable {
          $"($base)Defaults !($item.name)\n"
        } else {
          $base
        }
      }

      $line | save --force $cfg
      let proc = (^$visudo_bin --check --strict --file $cfg | complete)
      if $proc.exit_code != 0 {
        let detail = ($proc.stderr | str trim | str replace --all "\n" " | ")
        $found ++= [ $"Defaults option `($item.name)` rejected by visudo: ($detail)" ]
      }
    }
    $found
  } catch {|err|
    rm --recursive --force $tmp
    error make $err
  }
  rm --recursive --force $tmp

  if ($errors | is-not-empty) {
    for e in $errors {
      print --stderr $"ERROR: ($e)"
    }
    exit 1
  }

  let count = ($schema.defaults | columns | length)
  print $"Verified ($count) Defaults options against live visudo."
}

def main [
  --def-data: path              # Path to sudo's plugins/sudoers/def_data.in
  --version: string = "1.9.17"  # Sudo version label (e.g. 1.9.17)
  --output: path                # Output JSON path (defaults to sudoers/schema/sudo-<version>.json)
  --visudo: string = "visudo"   # Path to visudo binary for --verify-live
  --verify-live                 # Verify every extracted Defaults option against live visudo
]: nothing -> nothing {
  if $def_data == null {
    error make { msg: "Missing required --def-data path to sudo's plugins/sudoers/def_data.in" }
  }

  let defaults = (parse-def-data $def_data)
  let schema = {
    version: $version
    scopes: $SCOPES
    tags: $TAGS
    enums: $ENUMS
    defaults: $defaults
  }

  if $verify_live {
    verify-live $schema $visudo
  }

  let schema_dir = $env.FILE_PWD
  let out_path = ($output | default ($schema_dir | path join $"sudo-($version).json"))
  (($schema | to json --indent 2) + "\n") | save --force $out_path
  print $"Wrote ($out_path) \(($defaults | columns | length) Defaults options\)"
}
