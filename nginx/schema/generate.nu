#!/usr/bin/env nu
# Extract nginx directive schemas from nginx C source (`ngx_command_t` tables
# across `src/core/`, `src/event/`, `src/http/`, `src/stream/`, `src/mail/`,
# and `src/misc/`).

const ALL_CONTEXTS = [
  "main"
  "events"
  "http"
  "server"
  "location"
  "upstream"
  "if"
  "limit_except"
  "stream"
  "stream_server"
  "stream_upstream"
  "mail"
  "mail_server"
]

def map-contexts [flags: list<string>]: nothing -> list<string> {
  if "NGX_ANY_CONF" in $flags {
    return $ALL_CONTEXTS
  }

  mut ctxs = []
  if "NGX_MAIN_CONF" in $flags { $ctxs ++= [ "main" ] }
  if "NGX_EVENT_CONF" in $flags { $ctxs ++= [ "events" ] }
  if "NGX_HTTP_MAIN_CONF" in $flags { $ctxs ++= [ "http" ] }
  if "NGX_HTTP_SRV_CONF" in $flags { $ctxs ++= [ "server" ] }
  if "NGX_HTTP_LOC_CONF" in $flags { $ctxs ++= [ "location" ] }
  if "NGX_HTTP_UPS_CONF" in $flags { $ctxs ++= [ "upstream" ] }
  if ("NGX_HTTP_SIF_CONF" in $flags) or ("NGX_HTTP_LIF_CONF" in $flags) { $ctxs ++= [ "if" ] }
  if "NGX_HTTP_LMT_CONF" in $flags { $ctxs ++= [ "limit_except" ] }
  if "NGX_STREAM_MAIN_CONF" in $flags { $ctxs ++= [ "stream" ] }
  if "NGX_STREAM_SRV_CONF" in $flags { $ctxs ++= [ "stream_server" ] }
  if "NGX_STREAM_UPS_CONF" in $flags { $ctxs ++= [ "stream_upstream" ] }
  if "NGX_MAIL_MAIN_CONF" in $flags { $ctxs ++= [ "mail" ] }
  if "NGX_MAIL_SRV_CONF" in $flags { $ctxs ++= [ "mail_server" ] }

  $ctxs | uniq
}

def map-arity [flags: list<string>]: nothing -> list<string> {
  mut arities = []
  for f in $flags {
    match $f {
      "NGX_CONF_NOARGS" => { $arities ++= [ "noargs" ] }
      "NGX_CONF_TAKE1" => { $arities ++= [ "take1" ] }
      "NGX_CONF_TAKE2" => { $arities ++= [ "take2" ] }
      "NGX_CONF_TAKE3" => { $arities ++= [ "take3" ] }
      "NGX_CONF_TAKE4" => { $arities ++= [ "take4" ] }
      "NGX_CONF_TAKE5" => { $arities ++= [ "take5" ] }
      "NGX_CONF_TAKE6" => { $arities ++= [ "take6" ] }
      "NGX_CONF_TAKE7" => { $arities ++= [ "take7" ] }
      "NGX_CONF_TAKE12" => { $arities ++= [ "take1" "take2" ] }
      "NGX_CONF_TAKE13" => { $arities ++= [ "take1" "take3" ] }
      "NGX_CONF_TAKE23" => { $arities ++= [ "take2" "take3" ] }
      "NGX_CONF_TAKE123" => { $arities ++= [ "take1" "take2" "take3" ] }
      "NGX_CONF_TAKE1234" => { $arities ++= [ "take1" "take2" "take3" "take4" ] }
      "NGX_CONF_FLAG" => { $arities ++= [ "flag" ] }
      "NGX_CONF_ANY" => { $arities ++= [ "any" ] }
      "NGX_CONF_1MORE" => { $arities ++= [ "1more" ] }
      "NGX_CONF_2MORE" => { $arities ++= [ "2more" ] }
      _ => {}
    }
  }
  $arities | uniq
}

def map-parser [setter: string, arities: list<string>]: nothing -> string {
  if "flag" in $arities {
    return "flag"
  }
  match $setter {
    "ngx_conf_set_flag_slot" => "flag"
    "ngx_conf_set_size_slot" => "size"
    "ngx_conf_set_off_slot" => "size"
    "ngx_conf_set_msec_slot" => "time"
    "ngx_conf_set_sec_slot" => "time"
    "ngx_conf_set_num_slot" => "int"
    "ngx_conf_set_bufs_slot" => "bufs"
    _ => "string"
  }
}

def strip-c-comments [src: string]: nothing -> string {
  # Remove /* ... */ block comments and // ... line comments
  $src
  | str replace --all --regex '(?s)/\*.*?\*/' ''
  | str replace --all --regex '(?m)//[^\n]*' ''
}

def module-name-from-path [file_path: path]: nothing -> string {
  let stem = ($file_path | path parse | get stem)
  match $stem {
    "nginx" => "ngx_core_module"
    "ngx_conf_file" => "ngx_conf_module"
    "ngx_log" => "ngx_errlog_module"
    "ngx_event" => "ngx_events_module"
    "ngx_http" => "ngx_http_module"
    "ngx_stream" => "ngx_stream_module"
    "ngx_mail" => "ngx_mail_module"
    _ => $stem
  }
}

# Extract all ngx_command_t entries from a single C source file.
def parse-c-file [file_path: path]: nothing -> list<record> {
  let raw = (open --raw $file_path)
  if not ($raw | str contains "ngx_command_t") {
    return []
  }

  let cleaned = (strip-c-comments $raw)
  let mod_name = (module-name-from-path $file_path)

  # Match each `static ngx_command_t ...[] = { ... ngx_null_command };` table
  let tables = (
    $cleaned
    | parse --regex '(?s)static\s+ngx_command_t\s+\w+\s*\[\s*\]\s*=\s*\{(?<body>.*?)ngx_null_command\s*\};'
  )

  if ($tables | is-empty) {
    return []
  }

  mut entries = []
  for tbl in $tables {
    let body = $tbl.body
    # Match each `{ ngx_string("name"), flags, setter, ... }` entry
    let cmds = (
      $body
      | parse --regex '(?s)\{\s*ngx_string\(\s*"(?<name>[^"]+)"\s*\)\s*,\s*(?<flags>[^,]+?)\s*,\s*(?<setter>[a-zA-Z0-9_]+)\s*,'
    )

    for cmd in $cmds {
      let flag_tokens = (
        $cmd.flags
        | str replace --all "\n" " "
        | split row "|"
        | each { str trim }
        | where { is-not-empty }
      )
      let contexts = (map-contexts $flag_tokens)
      let arity = (map-arity $flag_tokens)
      let is_block = ("NGX_CONF_BLOCK" in $flag_tokens)
      let parser = (map-parser $cmd.setter $arity)

      if ($contexts | is-not-empty) {
        $entries ++= [
          {
            name: $cmd.name
            contexts: $contexts
            arity: $arity
            block: $is_block
            parser: $parser
            setter: $cmd.setter
            module: $mod_name
          }
        ]
      }
    }
  }

  $entries
}

def resolve-src-root [src_path: path, work_dir: path]: nothing -> path {
  if ($src_path | path type) == "dir" {
    if ($src_path | path join "src" | path exists) {
      return $src_path
    }
    let found = (glob ($src_path | path join "*" "src"))
    if ($found | is-not-empty) {
      return ($found.0 | path dirname)
    }
    error make { msg: $"Could not locate nginx src/ directory under ($src_path)" }
  }

  let proc = (do { cd $work_dir; ^tar -xf $src_path } | complete)
  if $proc.exit_code != 0 {
    error make { msg: $"Failed to extract nginx archive ($src_path): ($proc.stderr | str trim)" }
  }

  let found = (glob ($work_dir | path join "*" "src"))
  if ($found | is-empty) {
    error make { msg: $"Extracted archive ($src_path) did not contain a src/ directory" }
  }
  $found.0 | path dirname
}

def main [
  --src: path       # Path to unpacked nginx source directory or source tarball
  --version: string # nginx major.minor version (e.g. "1.30")
  --output: path    # Output JSON schema path
]: nothing -> nothing {
  if $src == null {
    error make { msg: "Missing required --src argument" }
  }
  if $version == null {
    error make { msg: "Missing required --version argument" }
  }
  if $output == null {
    error make { msg: "Missing required --output argument" }
  }

  let tmp = (mktemp --directory)
  let result = try {
    let src_root = (resolve-src-root $src $tmp)
    let subdirs = [ "core" "event" "http" "stream" "mail" "misc" ]

    mut all_files = []
    for sub in $subdirs {
      let dir = ($src_root | path join "src" $sub)
      if ($dir | path exists) {
        let c_files = (glob ($dir | path join "**" "*.c") | sort)
        $all_files ++= $c_files
      }
    }

    mut raw_entries = []
    for f in $all_files {
      let parsed = (parse-c-file $f)
      if ($parsed | is-not-empty) {
        $raw_entries ++= $parsed
      }
    }

    # Group entries by directive name, merging contexts/modules and recording
    # contextSpecs whenever a directive has distinct arity/block/parser across
    # contexts (e.g. `server` in `http` vs `upstream`).
    let grouped = ($raw_entries | group-by name)
    let names = ($grouped | columns | sort)

    mut directives = {}
    for name in $names {
      let items = ($grouped | get $name)
      let all_contexts = ($items | each { get contexts } | flatten | uniq)
      let all_modules = ($items | each { get module } | uniq | sort)
      let first = $items.0

      # Check if all occurrences agree on arity, block, and parser
      let has_variant = (
        $items
        | any {|it|
            ($it.arity != $first.arity) or ($it.block != $first.block) or ($it.parser != $first.parser)
          }
      )

      let base = {
        contexts: $all_contexts
        arity: ($items | each { get arity } | flatten | uniq)
        block: $first.block
        parser: $first.parser
        modules: $all_modules
      }

      let spec = if $has_variant {
        mut ctx_specs = {}
        for it in $items {
          for ctx in $it.contexts {
            $ctx_specs = ($ctx_specs | upsert $ctx {
              arity: $it.arity
              block: $it.block
              parser: $it.parser
              module: $it.module
            })
          }
        }
        $base | insert contextSpecs $ctx_specs
      } else {
        $base
      }

      $directives = ($directives | insert $name $spec)
    }

    {
      version: $version
      directiveCount: ($names | length)
      directives: $directives
    }
  } catch {|err|
    rm --recursive --force $tmp
    error make $err
  }

  rm --recursive --force $tmp

  $result | to json --indent 2 | save --force $output
  print $"Wrote ($output) with ($result.directiveCount) directives \(nginx ($version)\)."
}
