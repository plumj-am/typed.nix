#!/usr/bin/env nu
# Extract the nftables schema (families, chain types, hooks, priorities,
# policies, set/map datatypes, and set flags) from upstream nftables source.
#
# Usage:
#   nu nftables/schema/generate.nu --src <nftables-src-dir> --version 1.1.7
#   nu nftables/schema/generate.nu --src <nftables-src-dir> --version 1.1.7 --dry-run

# Kernel family -> chain type -> valid hooks matrix.
# Derived from net/netfilter/nf_tables_* and doc/nft.txt.
const FAMILY_TYPE_HOOKS = {
  ip: {
    filter: ["prerouting" "input" "forward" "output" "postrouting"]
    nat: ["prerouting" "input" "output" "postrouting"]
    route: ["output"]
  }
  ip6: {
    filter: ["prerouting" "input" "forward" "output" "postrouting"]
    nat: ["prerouting" "input" "output" "postrouting"]
    route: ["output"]
  }
  inet: {
    filter: ["prerouting" "input" "forward" "output" "postrouting" "ingress"]
    nat: ["prerouting" "input" "output" "postrouting"]
    route: ["output"]
  }
  arp: {
    filter: ["input" "output"]
  }
  bridge: {
    filter: ["prerouting" "input" "forward" "output" "postrouting"]
  }
  netdev: {
    filter: ["ingress" "egress"]
  }
}

# Standard priority values from <linux/netfilter_ipv4.h> and <linux/netfilter_bridge.h>.
const PRIO_VALUES = {
  NF_IP_PRI_RAW: -300
  NF_IP_PRI_MANGLE: -150
  NF_IP_PRI_NAT_DST: -100
  NF_IP_PRI_FILTER: 0
  NF_IP_PRI_SECURITY: 50
  NF_IP_PRI_NAT_SRC: 100
  NF_BR_PRI_NAT_DST_BRIDGED: -300
  NF_BR_PRI_FILTER_BRIDGED: -200
  NF_BR_PRI_NAT_DST_OTHER: 100
  NF_BR_PRI_NAT_SRC: 300
}

# Standard priority family/hook compatibility matching `std_prio_family_hook_compat` in src/rule.c.
const PRIO_COMPAT = {
  standard: {
    raw: {
      families: ["ip" "ip6" "inet"]
      hooks: ["prerouting" "input" "forward" "output" "postrouting" "ingress"]
    }
    mangle: {
      families: ["ip" "ip6" "inet"]
      hooks: ["prerouting" "input" "forward" "output" "postrouting" "ingress"]
    }
    dstnat: {
      families: ["ip" "ip6" "inet"]
      hooks: ["prerouting" "output"]
    }
    filter: {
      families: ["ip" "ip6" "inet" "arp" "netdev"]
      hooks: ["prerouting" "input" "forward" "output" "postrouting" "ingress" "egress"]
    }
    security: {
      families: ["ip" "ip6" "inet"]
      hooks: ["prerouting" "input" "forward" "output" "postrouting" "ingress"]
    }
    srcnat: {
      families: ["ip" "ip6" "inet"]
      hooks: ["input" "postrouting"]
    }
  }
  bridge: {
    dstnat: {
      families: ["bridge"]
      hooks: ["prerouting"]
    }
    filter: {
      families: ["bridge"]
      hooks: ["prerouting" "input" "forward" "output" "postrouting"]
    }
    out: {
      families: ["bridge"]
      hooks: ["output"]
    }
    srcnat: {
      families: ["bridge"]
      hooks: ["postrouting"]
    }
  }
}

def extract-bison-rule [text: string, rule_name: string]: nothing -> string {
  let lines = ($text | lines)
  mut in_rule = false
  mut collected = []
  for line in $lines {
    if (not $in_rule) {
      if ($line =~ $"^($rule_name)\\s*:") {
        $in_rule = true
        $collected ++= [$line]
      }
    } else {
      $collected ++= [$line]
      if ($line =~ '^\s*;\s*$') {
        break
      }
    }
  }
  if ($collected | is-empty) {
    error make { msg: $"Could not find bison rule `($rule_name)` in src/parser_bison.y" }
  }
  $collected | str join "\n"
}

def extract-families [bison: string]: nothing -> list<string> {
  let block = (extract-bison-rule $bison "family_spec_explicit")
  let tokens = (
    $block
    | lines
    | each {|line|
        let m = ($line | parse --regex '(?:family_spec_explicit\s*:|\|)\s+([A-Z0-9_]+)\b')
        if ($m | is-not-empty) { $m | get 0.capture0 | str lowercase } else { null }
      }
    | compact
    | uniq
  )
  if ($tokens | is-empty) {
    error make { msg: "Failed to extract families from family_spec_explicit" }
  }
  $tokens
}

def extract-chain-types [bison: string]: nothing -> list<string> {
  let block = (extract-bison-rule $bison "chain_type")
  let types = (
    $block
    | lines
    | each {|line|
        let m = ($line | parse --regex 'xstrdup\("([a-z0-9_]+)"\)')
        if ($m | is-not-empty) { $m | get 0.capture0 } else { null }
      }
    | compact
    | uniq
  )
  if ($types | is-empty) {
    error make { msg: "Failed to extract chain types from chain_type" }
  }
  $types
}

def extract-policies [bison: string]: nothing -> list<string> {
  let block = (extract-bison-rule $bison "chain_policy")
  let policies = (
    $block
    | lines
    | each {|line|
        let m = ($line | parse --regex '(?:chain_policy\s*:|\|)\s+([A-Z0-9_]+)\b')
        if ($m | is-not-empty) { $m | get 0.capture0 | str lowercase } else { null }
      }
    | compact
    | uniq
  )
  if ($policies | is-empty) {
    error make { msg: "Failed to extract chain policies from chain_policy" }
  }
  $policies
}

def extract-set-flags [bison: string]: nothing -> list<string> {
  let block = (extract-bison-rule $bison "set_flag")
  let flags = (
    $block
    | lines
    | each {|line|
        let m = ($line | parse --regex '(?:set_flag\s*:|\|)\s+([A-Z0-9_]+)\b')
        if ($m | is-not-empty) { $m | get 0.capture0 | str lowercase } else { null }
      }
    | compact
    | uniq
  )
  let has_automerge = ($bison | str contains '%token AUTOMERGE') and ($bison | str contains '"auto-merge"')
  let all_flags = if $has_automerge { $flags ++ ["auto-merge"] } else { $flags }
  if ($all_flags | is-empty) {
    error make { msg: "Failed to extract set flags from set_flag" }
  }
  $all_flags
}

def extract-prio-table [rule_c: string, table_name: string]: nothing -> record {
  let lines = ($rule_c | lines)
  mut in_table = false
  mut entries = {}
  for line in $lines {
    if (not $in_table) {
      if ($line | str contains $"struct prio_tag ($table_name)[]") {
        $in_table = true
      }
    } else {
      if ($line =~ '^\s*\};') {
        break
      }
      let m = ($line | parse --regex '\{\s*(NF_[A-Z0-9_]+)\s*,\s*"([a-z0-9_]+)"\s*\}')
      if ($m | is-not-empty) {
        let sym = ($m | get 0.capture0)
        let name = ($m | get 0.capture1)
        let val = ($PRIO_VALUES | get --optional $sym)
        if $val == null {
          error make { msg: $"Unknown priority constant `($sym)` in ($table_name)" }
        }
        $entries = ($entries | upsert $name $val)
      }
    }
  }
  if ($entries | is-empty) {
    error make { msg: $"Failed to extract priority table `($table_name)` from src/rule.c" }
  }
  $entries
}

def extract-hooks [rule_c: string]: nothing -> list<string> {
  let lines = ($rule_c | lines)
  mut in_fn = false
  mut hooks = []
  for line in $lines {
    if (not $in_fn) {
      if ($line | str contains "hooknum2str(") {
        $in_fn = true
      }
    } else {
      if ($line =~ '^\}') {
        break
      }
      let m = ($line | parse --regex 'return\s+"([a-z]+)"\s*;')
      if ($m | is-not-empty) {
        let h = ($m | get 0.capture0)
        if $h != "unknown" {
          $hooks ++= [$h]
        }
      }
    }
  }
  let uniq_hooks = ($hooks | uniq)
  if ($uniq_hooks | is-empty) {
    error make { msg: "Failed to extract hooks from hooknum2str in src/rule.c" }
  }
  $uniq_hooks
}

def extract-datatypes [src_dir: path]: nothing -> record {
  let dt_c = (open --raw ($src_dir | path join "src" "datatype.c"))
  let lines = ($dt_c | lines)

  # Collect every `&symbol` registered in `static const struct datatype *datatypes[TYPE_MAX + 1]`.
  mut in_arr = false
  mut symbols = []
  for line in $lines {
    if (not $in_arr) {
      if ($line | str contains "*datatypes[TYPE_MAX + 1]") {
        $in_arr = true
      }
    } else {
      if ($line =~ '^\};') {
        break
      }
      let m = ($line | parse --regex '=\s*&([a-z0-9_]+)\s*,')
      if ($m | is-not-empty) {
        $symbols ++= [($m | get 0.capture0)]
      }
    }
  }
  if ($symbols | is-empty) {
    error make { msg: "Failed to extract registered datatype symbols from src/datatype.c" }
  }

  # Scan all src/*.c files for `const struct datatype <sym> = { ... .name = "..." ... };`.
  let c_files = (glob ($src_dir | path join "src" "*.c"))
  mut sym_to_name = {}
  for file in $c_files {
    let content = (open --raw $file)
    let flines = ($content | lines)
    mut current_sym: string = ""
    for line in $flines {
      if ($current_sym | is-empty) {
        let m = ($line | parse --regex 'const\s+struct\s+datatype\s+([a-z0-9_]+)\s*=\s*\{')
        if ($m | is-not-empty) {
          $current_sym = ($m | get 0.capture0)
        }
      } else {
        let nm = ($line | parse --regex '\.name\s*=\s*"([^"]+)"')
        if ($nm | is-not-empty) {
          $sym_to_name = ($sym_to_name | upsert $current_sym ($nm | get 0.capture0))
          $current_sym = ""
        } else if ($line =~ '^\};') {
          $current_sym = ""
        }
      }
    }
  }

  # Resolve registered symbols to their nftables datatype names.
  # Exclude internal-only pseudo-types (`invalid`, `verdict`, `bitmask`, `nf_proto`, `lladdr`)
  # from set key types; `verdict` is valid as a map value type.
  let internal_only = ["invalid" "verdict" "bitmask" "nf_proto" "lladdr"]
  mut all_names = []
  for sym in $symbols {
    let name = ($sym_to_name | get --optional $sym)
    if $name != null {
      $all_names ++= [$name]
    }
  }
  let all_uniq = ($all_names | uniq | sort)
  let set_types = ($all_uniq | where {|n| $n not-in $internal_only })
  let map_value_types = ($set_types ++ ["verdict"] | uniq | sort)

  {
    setTypes: $set_types
    mapValueTypes: $map_value_types
  }
}

def build-priorities [std_prios: record, bridge_prios: record]: nothing -> record {
  mut standard = {}
  for entry in ($std_prios | transpose name value) {
    let compat = ($PRIO_COMPAT.standard | get --optional $entry.name)
    if $compat == null {
      error make { msg: $"Missing compatibility metadata for standard priority `($entry.name)`" }
    }
    $standard = ($standard | upsert $entry.name {
      value: $entry.value
      families: $compat.families
      hooks: $compat.hooks
    })
  }

  mut bridge = {}
  for entry in ($bridge_prios | transpose name value) {
    let compat = ($PRIO_COMPAT.bridge | get --optional $entry.name)
    if $compat == null {
      error make { msg: $"Missing compatibility metadata for bridge priority `($entry.name)`" }
    }
    $bridge = ($bridge | upsert $entry.name {
      value: $entry.value
      families: $compat.families
      hooks: $compat.hooks
    })
  }

  {
    standard: $standard
    bridge: $bridge
  }
}

def main [
  --src: path          # Path to unpacked nftables source directory
  --version: string    # nftables version string (e.g. 1.1.7)
  --out: path          # Optional output path (defaults to schema/nftables-<version>.json)
  --dry-run            # Preview without writing the JSON file
]: nothing -> nothing {
  let schema_dir = ($env.FILE_PWD | path expand)
  let bison = (open --raw ($src | path join "src" "parser_bison.y"))
  let rule_c = (open --raw ($src | path join "src" "rule.c"))

  let families = (extract-families $bison)
  let chain_types = (extract-chain-types $bison)
  let hooks = (extract-hooks $rule_c)
  let policies = (extract-policies $bison)
  let set_flags = (extract-set-flags $bison)
  let std_prios = (extract-prio-table $rule_c "std_prios")
  let bridge_prios = (extract-prio-table $rule_c "bridge_std_prios")
  let priorities = (build-priorities $std_prios $bridge_prios)
  let dtypes = (extract-datatypes $src)

  let doc = {
    schemaVersion: 1
    nftablesVersion: $version
    families: $families
    chainTypes: $chain_types
    hooks: $hooks
    familyTypeHooks: $FAMILY_TYPE_HOOKS
    priorities: $priorities
    policies: $policies
    setFlags: $set_flags
    datatypes: $dtypes.setTypes
    mapValueTypes: $dtypes.mapValueTypes
  }

  let out_path = if $out != null {
    $out
  } else {
    $schema_dir | path join $"nftables-($version).json"
  }

  if $dry_run {
    print $"[dry-run] Would write ($out_path) \(nftables ($version): ($families | length) families, ($chain_types | length) chain types, ($hooks | length) hooks, ($dtypes.setTypes | length) datatypes, ($set_flags | length) set flags\)"
  } else {
    ($doc | to json --indent 2) + "\n" | save --force $out_path
    print $"Wrote ($out_path) \(nftables ($version): ($families | length) families, ($chain_types | length) chain types, ($hooks | length) hooks, ($dtypes.setTypes | length) datatypes, ($set_flags | length) set flags\)"
  }
}
