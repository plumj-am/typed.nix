#!/usr/bin/env nu
# Generate `tmpfiles/schema/systemd-<version>.json` by extracting `ItemType`
# codes, modifier flags, purge/glob/attribute/age-by tables, and per-type rules
# from nixpkgs `pkgs.systemd.src` (`src/tmpfiles/tmpfiles.c`).
#
# Usage:
#   nu tmpfiles/schema/generate.nu
#   nu tmpfiles/schema/generate.nu --systemd-src /path/to/systemd --systemd-version 262.2
#   nu tmpfiles/schema/generate.nu --dry-run

const MODIFIER_METADATA = {
  "!": {
    field: "bootOnly"
    description: "Only execute during boot (when --boot is passed)."
  }
  "+": {
    field: "force"
    description: "Force replacement/truncation, append content, or merge ACLs/copies/capabilities."
  }
  "-": {
    field: "ignoreErrors"
    description: "Ignore errors when applying this line."
  }
  "=": {
    field: "replace"
    description: "Remove existing inode of a different type before creating."
  }
  "~": {
    field: "base64"
    description: "Decode the argument from base64 before writing."
  }
  "^": {
    field: "credential"
    description: "Read the argument content from the named systemd credential."
  }
  "$": {
    field: "purge"
    description: "Include this entry when --purge is invoked."
  }
  "?": {
    field: "ignoreIfTargetMissing"
    description: "Skip creating the symlink if its target does not exist."
  }
}

const TYPE_METADATA = {
  f: {
    category: "create"
    argument: "optional"
    argumentParser: "text"
    supportsMode: true
    supportsOwner: true
    supportsAge: false
    allowForce: true
    allowReplace: true
    allowBase64: true
    allowCredential: true
    description: "Create a file if it does not exist yet (with +: create or truncate)."
  }
  F: {
    category: "create"
    argument: "optional"
    argumentParser: "text"
    supportsMode: true
    supportsOwner: true
    supportsAge: false
    allowForce: true
    allowReplace: true
    allowBase64: true
    allowCredential: true
    deprecated: "type `F` is deprecated; use `f+` instead"
    description: "Create or truncate a file (deprecated alias for f+)."
  }
  w: {
    category: "write"
    argument: "required"
    argumentParser: "text"
    supportsMode: false
    supportsOwner: false
    supportsAge: false
    allowForce: true
    allowReplace: false
    allowBase64: true
    allowCredential: true
    description: "Write the argument parameter to an existing file (with +: append)."
  }
  d: {
    category: "create"
    argument: "forbidden"
    supportsMode: true
    supportsOwner: true
    supportsAge: true
    allowForce: false
    allowReplace: true
    allowBase64: false
    allowCredential: false
    description: "Create a directory (and clean its contents according to Age)."
  }
  D: {
    category: "create"
    argument: "forbidden"
    supportsMode: true
    supportsOwner: true
    supportsAge: true
    allowForce: false
    allowReplace: true
    allowBase64: false
    allowCredential: false
    description: "Create a directory and remove all its contents when --remove is passed."
  }
  e: {
    category: "modify"
    argument: "forbidden"
    supportsMode: true
    supportsOwner: true
    supportsAge: true
    allowForce: false
    allowReplace: false
    allowBase64: false
    allowCredential: false
    description: "Adjust permissions/ownership of an existing directory and clean its contents."
  }
  v: {
    category: "create"
    argument: "forbidden"
    supportsMode: true
    supportsOwner: true
    supportsAge: true
    allowForce: false
    allowReplace: true
    allowBase64: false
    allowCredential: false
    description: "Create a btrfs subvolume if possible, otherwise a regular directory."
  }
  q: {
    category: "create"
    argument: "forbidden"
    supportsMode: true
    supportsOwner: true
    supportsAge: true
    allowForce: false
    allowReplace: true
    allowBase64: false
    allowCredential: false
    description: "Create a btrfs subvolume inheriting quota group, or a regular directory."
  }
  Q: {
    category: "create"
    argument: "forbidden"
    supportsMode: true
    supportsOwner: true
    supportsAge: true
    allowForce: false
    allowReplace: true
    allowBase64: false
    allowCredential: false
    description: "Create a btrfs subvolume with a new quota group, or a regular directory."
  }
  p: {
    category: "create"
    argument: "forbidden"
    supportsMode: true
    supportsOwner: true
    supportsAge: false
    allowForce: true
    allowReplace: true
    allowBase64: false
    allowCredential: false
    description: "Create a named pipe (FIFO) if it does not exist yet (with +: replace)."
  }
  L: {
    category: "create"
    argument: "required"
    argumentParser: "symlinkTarget"
    supportsMode: false
    supportsOwner: true
    supportsAge: false
    allowForce: true
    allowReplace: true
    allowBase64: false
    allowCredential: false
    description: "Create a symlink if it does not exist yet (with +: replace existing)."
  }
  c: {
    category: "create"
    argument: "required"
    argumentParser: "devnum"
    supportsMode: true
    supportsOwner: true
    supportsAge: false
    allowForce: true
    allowReplace: true
    allowBase64: false
    allowCredential: false
    description: "Create a character device node (argument: major:minor)."
  }
  b: {
    category: "create"
    argument: "required"
    argumentParser: "devnum"
    supportsMode: true
    supportsOwner: true
    supportsAge: false
    allowForce: true
    allowReplace: true
    allowBase64: false
    allowCredential: false
    description: "Create a block device node (argument: major:minor)."
  }
  C: {
    category: "create"
    argument: "optional"
    argumentParser: "absPath"
    supportsMode: true
    supportsOwner: true
    supportsAge: true
    allowForce: true
    allowReplace: true
    allowBase64: false
    allowCredential: true
    description: "Recursively copy a file or directory if destination does not exist."
  }
  x: {
    category: "ignore"
    argument: "forbidden"
    supportsMode: false
    supportsOwner: false
    supportsAge: false
    allowForce: false
    allowReplace: false
    allowBase64: false
    allowCredential: false
    description: "Ignore a path (and its contents if a directory) during cleaning."
  }
  X: {
    category: "ignore"
    argument: "forbidden"
    supportsMode: false
    supportsOwner: false
    supportsAge: false
    allowForce: false
    allowReplace: false
    allowBase64: false
    allowCredential: false
    description: "Ignore a path during cleaning (without ignoring its contents)."
  }
  r: {
    category: "remove"
    argument: "forbidden"
    supportsMode: false
    supportsOwner: false
    supportsAge: false
    allowForce: false
    allowReplace: false
    allowBase64: false
    allowCredential: false
    description: "Remove a file or empty directory if it exists."
  }
  R: {
    category: "remove"
    argument: "forbidden"
    supportsMode: false
    supportsOwner: false
    supportsAge: false
    allowForce: false
    allowReplace: false
    allowBase64: false
    allowCredential: false
    description: "Recursively remove a path and all its subdirectories."
  }
  z: {
    category: "modify"
    argument: "forbidden"
    supportsMode: true
    supportsOwner: true
    supportsAge: false
    allowForce: false
    allowReplace: false
    allowBase64: false
    allowCredential: false
    description: "Adjust the access mode, user, group, and SELinux context of a path."
  }
  Z: {
    category: "modify"
    argument: "forbidden"
    supportsMode: true
    supportsOwner: true
    supportsAge: false
    allowForce: false
    allowReplace: false
    allowBase64: false
    allowCredential: false
    description: "Recursively adjust the access mode, user, group, and SELinux context."
  }
  m: {
    category: "modify"
    argument: "forbidden"
    supportsMode: true
    supportsOwner: true
    supportsAge: false
    allowForce: false
    allowReplace: false
    allowBase64: false
    allowCredential: false
    deprecated: "type `m` is legacy; use `z` instead"
    description: "Legacy alias for `z`."
  }
  t: {
    category: "modify"
    argument: "required"
    argumentParser: "xattrs"
    supportsMode: false
    supportsOwner: false
    supportsAge: false
    allowForce: false
    allowReplace: false
    allowBase64: false
    allowCredential: false
    description: "Set extended attributes (key=value pairs) on a path."
  }
  T: {
    category: "modify"
    argument: "required"
    argumentParser: "xattrs"
    supportsMode: false
    supportsOwner: false
    supportsAge: false
    allowForce: false
    allowReplace: false
    allowBase64: false
    allowCredential: false
    description: "Recursively set extended attributes (key=value pairs) on a path."
  }
  h: {
    category: "modify"
    argument: "required"
    argumentParser: "chattr"
    supportsMode: false
    supportsOwner: false
    supportsAge: false
    allowForce: false
    allowReplace: false
    allowBase64: false
    allowCredential: false
    description: "Set file/directory attributes (chattr flags)."
  }
  H: {
    category: "modify"
    argument: "required"
    argumentParser: "chattr"
    supportsMode: false
    supportsOwner: false
    supportsAge: false
    allowForce: false
    allowReplace: false
    allowBase64: false
    allowCredential: false
    description: "Recursively set file/directory attributes (chattr flags)."
  }
  a: {
    category: "modify"
    argument: "required"
    argumentParser: "acl"
    supportsMode: false
    supportsOwner: false
    supportsAge: false
    allowForce: true
    allowReplace: false
    allowBase64: false
    allowCredential: false
    description: "Set POSIX ACLs on a path (with +: append/modify instead of replace)."
  }
  A: {
    category: "modify"
    argument: "required"
    argumentParser: "acl"
    supportsMode: false
    supportsOwner: false
    supportsAge: false
    allowForce: true
    allowReplace: false
    allowBase64: false
    allowCredential: false
    description: "Recursively set POSIX ACLs on a path (with +: append/modify)."
  }
  k: {
    category: "modify"
    argument: "required"
    argumentParser: "fcaps"
    supportsMode: false
    supportsOwner: false
    supportsAge: false
    allowForce: true
    allowReplace: false
    allowBase64: false
    allowCredential: false
    description: "Set file capabilities on a path."
  }
  K: {
    category: "modify"
    argument: "required"
    argumentParser: "fcaps"
    supportsMode: false
    supportsOwner: false
    supportsAge: false
    allowForce: true
    allowReplace: false
    allowBase64: false
    allowCredential: false
    description: "Recursively set file capabilities on a path."
  }
}

# Extract `typedef enum ItemType { ... } ItemType;` entries as list of { enumName, code }.
def extract-item-types [c_text: string]: nothing -> list<record<enumName: string, code: string>> {
  let block = (
    $c_text
    | parse --regex '(?s)typedef enum ItemType \{(?<body>.*?)\} ItemType;'
  )
  if ($block | is-empty) {
    error make { msg: "could not find `typedef enum ItemType` in tmpfiles.c" }
  }
  let body = ($block | first | get body)
  $body
  | lines
  | each {|line|
    let m = ($line | parse --regex '^\s*([A-Z_]+)\s*=\s*\x27([A-Za-z])\x27')
    if ($m | is-empty) {
      null
    } else {
      let row = ($m | first)
      { enumName: $row.capture0, code: $row.capture1 }
    }
  }
  | compact
}

# Extract modifier chars from `parse_line` (`action[pos] == '<char>'`).
def extract-modifiers [c_text: string]: nothing -> list<string> {
  $c_text
  | lines
  | each {|line|
    let m = ($line | parse --regex 'action\[pos\]\s*==\s*\x27(.)\x27')
    if ($m | is-empty) { null } else { $m | first | get capture0 }
  }
  | compact
  | uniq
}

# Extract enum names inside a helper function like `needs_purge` or `needs_glob`.
def extract-enum-set [c_text: string, fn_name: string]: nothing -> list<string> {
  let pat = '(?s)static bool ' + $fn_name + '\(ItemType t\)\s*\{(?<body>.*?)\}'
  let block = ($c_text | parse --regex $pat)
  if ($block | is-empty) {
    return []
  }
  let body = ($block | first | get body)
  $body
  | parse --regex '([A-Z][A-Z0-9_]{2,})'
  | get capture0
  | where {|n| $n != "IN_SET" }
  | uniq
}

# Extract chattr attribute characters from `parse_attribute_from_arg`.
def extract-chattr-flags [c_text: string]: nothing -> list<string> {
  let block = (
    $c_text
    | parse --regex '(?s)static int parse_attribute_from_arg\(Item \*item\)\s*\{(?<body>.*?)\};'
  )
  if ($block | is-empty) {
    error make { msg: "could not find `parse_attribute_from_arg` in tmpfiles.c" }
  }
  let body = ($block | first | get body)
  $body
  | lines
  | each {|line|
    let m = ($line | parse --regex '\{\s*\x27([A-Za-z])\x27\s*,\s*FS_')
    if ($m | is-empty) { null } else { $m | first | get capture0 }
  }
  | compact
  | uniq
}

# Extract age-by characters from `parse_age_by_from_arg`.
def extract-age-by-flags [c_text: string]: nothing -> list<string> {
  let block = (
    $c_text
    | parse --regex '(?s)static int parse_age_by_from_arg\([^\)]*\)\s*\{(?<body>.*?)\};'
  )
  if ($block | is-empty) {
    error make { msg: "could not find `parse_age_by_from_arg` in tmpfiles.c" }
  }
  let body = ($block | first | get body)
  $body
  | lines
  | each {|line|
    let m = ($line | parse --regex '\{\s*\x27([a-z])\x27\s*,\s*AGE_BY_')
    if ($m | is-empty) { null } else { $m | first | get capture0 }
  }
  | compact
  | uniq
}

def main [
  --systemd-src: path        # Path to unpacked systemd source tree
  --systemd-version: string  # systemd version string (e.g. "262.2")
  --out: path                # Output JSON path (defaults to tmpfiles/schema/systemd-<version>.json)
  --dry-run                  # Print generated summary without writing files
]: nothing -> nothing {
  let schema_dir = ($env.FILE_PWD | path expand)
  let repo_root = ($schema_dir | path dirname | path dirname)

  let ver = if $systemd_version != null {
    $systemd_version
  } else {
    let ver_res = (
      ^nix eval --raw --inputs-from $repo_root "nixpkgs#systemd.version"
      | complete
    )
    if $ver_res.exit_code != 0 {
      print --stderr $ver_res.stderr
      error make { msg: "failed to evaluate nixpkgs#systemd.version" }
    }
    $ver_res.stdout | str trim
  }

  let src = if $systemd_src != null {
    $systemd_src
  } else {
    let build_res = (
      ^nix build --no-link --print-out-paths --inputs-from $repo_root "nixpkgs#systemd.src"
      | complete
    )
    if $build_res.exit_code != 0 {
      print --stderr $build_res.stderr
      error make { msg: "failed to build nixpkgs#systemd.src" }
    }
    $build_res.stdout | lines | get --optional 0 | default "" | str trim
  }

  let tmpfiles_c = ($src | path join "src" "tmpfiles" "tmpfiles.c")
  if not ($tmpfiles_c | path exists) {
    error make { msg: $"tmpfiles.c not found at ($tmpfiles_c)" }
  }

  let c_text = (open --raw $tmpfiles_c)

  let item_types = (extract-item-types $c_text)
  let c_modifiers = (extract-modifiers $c_text)
  let purge_enums = (extract-enum-set $c_text "needs_purge")
  let glob_enums = (extract-enum-set $c_text "needs_glob")
  let ignore_missing_enums = (extract-enum-set $c_text "supports_ignore_if_target_missing")
  let chattr_flags = (extract-chattr-flags $c_text)
  let age_by_flags = (extract-age-by-flags $c_text)

  # Ensure every extracted ItemType and modifier has metadata.
  let known_types = ($TYPE_METADATA | columns)
  let unknown_types = ($item_types | where {|it| $it.code not-in $known_types })
  if ($unknown_types | is-not-empty) {
    let names = ($unknown_types | each {|u| $"($u.code) \(($u.enumName)\)" } | str join ", ")
    error make { msg: $"systemd ($ver) defines ItemType codes missing from TYPE_METADATA: ($names)" }
  }

  let known_mods = ($MODIFIER_METADATA | columns)
  let unknown_mods = ($c_modifiers | where {|m| $m not-in $known_mods })
  if ($unknown_mods | is-not-empty) {
    error make { msg: $"systemd ($ver) defines modifiers missing from MODIFIER_METADATA: ($unknown_mods | str join ', ')" }
  }

  let modifiers_record = (
    $c_modifiers | reduce --fold {} {|m, acc|
      let meta = ($MODIFIER_METADATA | get $m)
      $acc | insert $m $meta
    }
  )

  let types_record = (
    $item_types
    | sort-by code
    | reduce --fold {} {|it, acc|
      let code = $it.code
      let meta = ($TYPE_METADATA | get $code)
      let allow_purge = ($it.enumName in $purge_enums)
      let allow_ignore_missing = ($it.enumName in $ignore_missing_enums)
      let takes_glob = ($it.enumName in $glob_enums)

      mut allowed_mods = [ "!" "-" ]
      if $meta.allowForce { $allowed_mods = ($allowed_mods | append "+") }
      if $meta.allowReplace { $allowed_mods = ($allowed_mods | append "=") }
      if $meta.allowBase64 { $allowed_mods = ($allowed_mods | append "~") }
      if $meta.allowCredential { $allowed_mods = ($allowed_mods | append "^") }
      if $allow_purge { $allowed_mods = ($allowed_mods | append "$") }
      if $allow_ignore_missing { $allowed_mods = ($allowed_mods | append "?") }

      mut entry = {
        enumName: $it.enumName
        category: $meta.category
        takesGlob: $takes_glob
        argument: $meta.argument
        supportsMode: $meta.supportsMode
        supportsOwner: $meta.supportsOwner
        supportsAge: $meta.supportsAge
        allowedModifiers: $allowed_mods
        description: $meta.description
      }
      if (($meta | get --optional argumentParser) != null) {
        $entry = ($entry | insert argumentParser $meta.argumentParser)
      }
      if (($meta | get --optional deprecated) != null) {
        $entry = ($entry | insert deprecated $meta.deprecated)
      }
      $acc | insert $code $entry
    }
  )

  let schema_doc = {
    version: $ver
    source: $"systemd ($ver) \(src/tmpfiles/tmpfiles.c\)"
    modifiers: $modifiers_record
    chattrFlags: $chattr_flags
    ageByFlags: $age_by_flags
    pathSpecifiers: [ "h" "C" "D" "L" "S" "t" "T" "V" ]
    specifiers: [
      "%" "h" "C" "D" "L" "S" "t" "T" "V"
      "a" "A" "b" "B" "H" "l" "q" "m" "M" "o" "v" "w" "W"
      "g" "G" "u" "U"
    ]
    types: $types_record
  }

  let out_path = if $out != null {
    $out
  } else {
    $schema_dir | path join $"systemd-($ver).json"
  }

  let rendered = (($schema_doc | to json --indent 2) + "\n")

  if $dry_run {
    print $"[dry-run] Would write ($out_path) \(($item_types | length) types, ($c_modifiers | length) modifiers\)"
    return
  }

  $rendered | save --force $out_path
  print $"Wrote ($out_path) \(($item_types | length) types, ($c_modifiers | length) modifiers from systemd ($ver)\)"
}
