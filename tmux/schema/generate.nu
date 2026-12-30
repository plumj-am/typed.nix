#!/usr/bin/env nu
# Generate a versioned tmux option schema JSON from tmux's C source
# (`options-table.c`, `colour.c`, and `tmux.h`).

def parse-choice-lists [src: string]: nothing -> record {
  let matches = (
    $src
    | parse --regex '(?s)static const char \*(?<name>options_table_[a-z0-9_]+_list)\[\]\s*=\s*\{(?<body>[^}]+)\};'
  )

  $matches | reduce --fold {} {|row, acc|
    let items = (
      $row.body
      | parse --regex '"(?<val>[^"]+)"'
      | get val
    )
    $acc | insert $row.name $items
  }
}

def parse-aliases [src: string]: nothing -> record {
  let m = (
    $src
    | parse --regex '(?s)const struct options_name_map options_other_names\[\]\s*=\s*\{(?<body>.*?)\{\s*NULL,\s*NULL\s*\}\s*\};'
  )
  if ($m | is-empty) {
    return {}
  }

  $m.0.body
  | parse --regex '\{\s*"(?<alias>[^"]+)",\s*"(?<target>[^"]+)"\s*\}'
  | sort-by alias
  | reduce --fold {} {|row, acc| $acc | insert $row.alias $row.target }
}

def parse-input-buf-default-size [tmux_h_path: path]: nothing -> int {
  if not ($tmux_h_path | path exists) {
    return 1048576
  }
  let text = (open --raw $tmux_h_path)
  let m = ($text | parse --regex '#define\s+INPUT_BUF_DEFAULT_SIZE\s+(?<val>\d+)')
  if ($m | is-empty) {
    1048576
  } else {
    $m.0.val | into int
  }
}

def resolve-c-int [raw: string, input_buf_size: int]: nothing -> int {
  let s = ($raw | str trim)
  match $s {
    "INT_MAX" => 2147483647
    "UINT_MAX" => 4294967295
    "SHRT_MAX" => 32767
    "USHRT_MAX" => 65535
    "INPUT_BUF_DEFAULT_SIZE" => $input_buf_size
    _ => ($s | into int)
  }
}

def parse-scopes [raw: string]: nothing -> list<string> {
  mut scopes = []
  if ($raw | str contains "OPTIONS_TABLE_SERVER") { $scopes = ($scopes | append "server") }
  if ($raw | str contains "OPTIONS_TABLE_SESSION") { $scopes = ($scopes | append "session") }
  if ($raw | str contains "OPTIONS_TABLE_WINDOW") { $scopes = ($scopes | append "window") }
  if ($raw | str contains "OPTIONS_TABLE_PANE") { $scopes = ($scopes | append "pane") }
  $scopes
}

def parse-type [raw: string]: nothing -> string {
  match ($raw | str trim) {
    "OPTIONS_TABLE_STRING" => "string"
    "OPTIONS_TABLE_NUMBER" => "number"
    "OPTIONS_TABLE_KEY" => "key"
    "OPTIONS_TABLE_COLOUR" => "colour"
    "OPTIONS_TABLE_FLAG" => "flag"
    "OPTIONS_TABLE_CHOICE" => "choice"
    "OPTIONS_TABLE_COMMAND" => "command"
    $other => (error make { msg: $"Unknown tmux option type: ($other)" })
  }
}

def parse-options-table [
  src: string
  choice_lists: record
  input_buf_size: int
]: nothing -> record {
  let table_match = (
    $src
    | parse --regex '(?s)const struct options_table_entry options_table\[\]\s*=\s*\{(?<body>.*?)\{\s*\.name\s*=\s*NULL\s*\}\s*\};'
  )
  if ($table_match | is-empty) {
    error make { msg: "Could not locate options_table[] in options-table.c" }
  }
  let body = $table_match.0.body

  mut entries = []

  # 1. Explicit struct entries: { .name = "...", ... }
  let struct_blocks = (
    $body
    | parse --regex '(?s)\{\s*\.name\s*=\s*"(?<name>[^"]+)"(?<rest>.*?)\n\s*\}'
  )
  for blk in $struct_blocks {
    let rest = $blk.rest
    let type_m = ($rest | parse --regex '\.type\s*=\s*(?<t>OPTIONS_TABLE_[A-Z]+)')
    let scope_m = ($rest | parse --regex '\.scope\s*=\s*(?<s>[A-Z0-9_|]+)')
    if ($type_m | is-empty) or ($scope_m | is-empty) {
      error make { msg: $"Missing .type or .scope for option `($blk.name)`" }
    }

    let opt_type = (parse-type $type_m.0.t)
    let scopes = (parse-scopes $scope_m.0.s)

    let flags_m = ($rest | parse --regex '\.flags\s*=\s*(?<f>[A-Z0-9_|]+)')
    let flags_str = if ($flags_m | is-empty) { "" } else { $flags_m.0.f }
    let is_array = ($flags_str | str contains "OPTIONS_TABLE_IS_ARRAY")
    let is_hook = ($flags_str | str contains "OPTIONS_TABLE_IS_HOOK")
    let is_style = ($flags_str | str contains "OPTIONS_TABLE_IS_STYLE")
    let is_colour = ($flags_str | str contains "OPTIONS_TABLE_IS_COLOUR")

    mut spec = {
      type: $opt_type
      scopes: $scopes
      isArray: $is_array
      isHook: $is_hook
      isStyle: $is_style
      isColour: $is_colour
    }

    let min_m = ($rest | parse --regex '\.minimum\s*=\s*(?<v>[A-Za-z0-9_-]+)')
    if ($min_m | is-not-empty) {
      $spec = ($spec | insert minimum (resolve-c-int $min_m.0.v $input_buf_size))
    }

    let max_m = ($rest | parse --regex '\.maximum\s*=\s*(?<v>[A-Za-z0-9_-]+)')
    if ($max_m | is-not-empty) {
      $spec = ($spec | insert maximum (resolve-c-int $max_m.0.v $input_buf_size))
    }

    let choices_m = ($rest | parse --regex '\.choices\s*=\s*(?<c>options_table_[a-z0-9_]+_list)')
    if ($choices_m | is-not-empty) {
      let cname = $choices_m.0.c
      let clist = ($choice_lists | get --optional $cname)
      if $clist == null {
        error make { msg: $"Choice list `($cname)` referenced by `($blk.name)` not found" }
      }
      $spec = ($spec | insert choices $clist)
    }

    let sep_m = ($rest | parse --regex '\.separator\s*=\s*"(?<s>[^"]*)"')
    if ($sep_m | is-not-empty) {
      $spec = ($spec | insert separator $sep_m.0.s)
    }

    $entries = ($entries | append { name: $blk.name, spec: $spec })
  }

  # 2. Hook macros: OPTIONS_TABLE_AFTER_HOOK / HOOK / PANE_HOOK / WINDOW_HOOK
  let after_hooks = ($body | parse --regex 'OPTIONS_TABLE_AFTER_HOOK\("(?<cmd>[^"]+)"\)')
  for h in $after_hooks {
    $entries = ($entries | append {
      name: $"after-($h.cmd)"
      spec: {
        type: "command"
        scopes: [ "session" ]
        isArray: true
        isHook: true
        isStyle: false
        isColour: false
        separator: ""
      }
    })
  }

  let session_hooks = ($body | parse --regex 'OPTIONS_TABLE_HOOK\("(?<name>[^"]+)"')
  for h in $session_hooks {
    $entries = ($entries | append {
      name: $h.name
      spec: {
        type: "command"
        scopes: [ "session" ]
        isArray: true
        isHook: true
        isStyle: false
        isColour: false
        separator: ""
      }
    })
  }

  let pane_hooks = ($body | parse --regex 'OPTIONS_TABLE_PANE_HOOK\("(?<name>[^"]+)"')
  for h in $pane_hooks {
    $entries = ($entries | append {
      name: $h.name
      spec: {
        type: "command"
        scopes: [ "window" "pane" ]
        isArray: true
        isHook: true
        isStyle: false
        isColour: false
        separator: ""
      }
    })
  }

  let window_hooks = ($body | parse --regex 'OPTIONS_TABLE_WINDOW_HOOK\("(?<name>[^"]+)"')
  for h in $window_hooks {
    $entries = ($entries | append {
      name: $h.name
      spec: {
        type: "command"
        scopes: [ "window" ]
        isArray: true
        isHook: true
        isStyle: false
        isColour: false
        separator: ""
      }
    })
  }

  $entries
  | sort-by name
  | reduce --fold {} {|row, acc| $acc | insert $row.name $row.spec }
}

def parse-named-colours [colour_c_path: path]: nothing -> list<string> {
  let base = [
    "black" "red" "green" "yellow" "blue" "magenta" "cyan" "white"
    "default" "terminal"
    "brightblack" "brightred" "brightgreen" "brightyellow"
    "brightblue" "brightmagenta" "brightcyan" "brightwhite"
  ]

  if not ($colour_c_path | path exists) {
    return ($base | sort)
  }

  let text = (open --raw $colour_c_path)

  # Theme colours (tmux 3.6+)
  let theme_m = (
    $text
    | parse --regex '(?s)colour_theme_table\[\]\s*=\s*\{(?<body>.*?)\};'
  )
  let theme_names = if ($theme_m | is-empty) {
    []
  } else {
    $theme_m.0.body
    | parse --regex '\{\s*"(?<name>theme[a-z]+)"'
    | get name
    | each { str lowercase }
  }

  # X11/CSS named colours from colour_byname()
  let byname_m = (
    $text
    | parse --regex '(?s)colour_byname\(const char \*name\)(?<body>.*?)\n\}'
  )
  let x11_names = if ($byname_m | is-empty) {
    []
  } else {
    $byname_m.0.body
    | parse --regex '\{\s*"(?<name>[A-Za-z0-9]+)",\s*0x[0-9a-fA-F]+\s*\}'
    | get name
    | each { str lowercase }
  }

  ($base ++ $theme_names ++ $x11_names) | uniq | sort
}

# Generate a tmux option schema JSON from tmux source files.
def main [
  --src: path       # Path to tmux source directory (containing options-table.c)
  --version: string # Tmux version string (e.g. "3.8")
  --output: path    # Output JSON file path
]: nothing -> nothing {
  let options_c = ($src | path join "options-table.c")
  if not ($options_c | path exists) {
    error make { msg: $"Could not find options-table.c in ($src)" }
  }

  let src_text = (open --raw $options_c)
  let choice_lists = (parse-choice-lists $src_text)
  let aliases = (parse-aliases $src_text)
  let input_buf_size = (parse-input-buf-default-size ($src | path join "tmux.h"))
  let options = (parse-options-table $src_text $choice_lists $input_buf_size)
  let named_colours = (parse-named-colours ($src | path join "colour.c"))

  let schema = {
    version: $version
    source: "options-table.c"
    keyTables: [ "prefix" "root" "copy-mode" "copy-mode-vi" ]
    aliases: $aliases
    namedColours: $named_colours
    options: $options
  }

  $schema | to json --indent 2 | save --force $output
  print $"Wrote ($output) with ($options | columns | length) options, ($aliases | columns | length) aliases, ($named_colours | length) named colours."
}
