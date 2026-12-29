#!/usr/bin/env nu
# Extract a Docker `daemon.json` schema from a Moby source tree
# (`daemon/config/config.go`, `config_common_unix.go`, `config_linux.go`,
# and `registry/config.go` / `daemon/pkg/registry/config.go`).

# Structs in `daemon/config/*.go` that contribute top-level `daemon.json` keys
# (either directly on `Config` or via embedded structs).
const TOP_LEVEL_STRUCTS = [
  "Config"
  "CommonConfig"
  "BridgeConfig"
  "DefaultBridgeConfig"
  "commonBridgeConfig"
  "NetworkConfig"
  "LogConfig"
  "DaemonLogConfig"
  "TLSOptions"
  "DNSConfig"
  "ContainerDefaults"
  "ServiceOptions"
]

# Known enum constraints for specific `daemon.json` keys.
const ENUM_VALUES = {
  "log-level": [ "panic" "fatal" "error" "warn" "info" "debug" "trace" ]
  "log-format": [ "text" "json" ]
  "default-ipc-mode": [ "shareable" "private" ]
  "default-cgroupns-mode": [ "host" "private" ]
  "firewall-backend": [ "iptables" "nftables" ]
  "storage-driver": [ "overlay2" "overlay" "btrfs" "zfs" "vfs" "fuse-overlayfs" "devicemapper" "aufs" ]
  "log-driver": [
    "json-file" "local" "syslog" "journald" "gelf" "fluentd"
    "awslogs" "splunk" "etwlogs" "gcplogs" "logentries" "none"
  ]
}

# Semantic type overrides for keys whose Go type is plain `string` or `[]string`
# but which carry stronger validation semantics in Docker.
const TYPE_OVERRIDES = {
  "bip": "cidr-v4"
  "bip6": "cidr-v6"
  "fixed-cidr": "cidr-v4"
  "fixed-cidr-v6": "cidr-v6"
  "ip": "ipv4"
  "default-gateway": "ipv4"
  "default-gateway-v6": "ipv6"
  "hosts": "host-list"
  "metrics-addr": "metrics-addr"
  "registry-mirrors": "mirror-list"
  "insecure-registries": "insecure-registry-list"
  "dns-search": "dns-search-list"
  "exec-opts": "exec-opts"
  "labels": "label-list"
  "node-generic-resources": "label-list"
  "bridge-accept-fwmark": "fwmark"
  "min-api-version": "api-version"
  "seccomp-profile": "seccomp-profile"
  "data-root": "abs-path"
  "exec-root": "abs-path"
  "pidfile": "abs-path"
  "tlscacert": "abs-path"
  "tlscert": "abs-path"
  "tlskey": "abs-path"
  "userland-proxy-path": "abs-path"
  "resolv-conf": "abs-path"
  "cdi-spec-dirs": "abs-path-list"
  "network-diagnostic-port": "port"
  "mtu": "non-neg-int"
  "network-control-plane-mtu": "non-neg-int"
  "max-concurrent-downloads": "non-neg-int"
  "max-concurrent-uploads": "non-neg-int"
  "max-download-attempts": "non-neg-int"
  "default-stop-timeout": "non-neg-int"
  "shutdown-timeout": "non-neg-int"
  "oom-score-adjust": "oom-score-adjust"
  "log-level": "enum"
  "log-format": "enum"
  "default-ipc-mode": "enum"
  "default-cgroupns-mode": "enum"
  "firewall-backend": "enum"
  "storage-driver": "storage-driver"
  "log-driver": "log-driver"
}

# Map a Go field type to a normalized schema type.
def map-go-type [key: string, go_type: string]: nothing -> string {
  if ($key in $TYPE_OVERRIDES) {
    return ($TYPE_OVERRIDES | get $key)
  }

  match $go_type {
    "bool" | "*bool" => "bool"
    "int" | "int64" => "int"
    "uint32" | "uint64" | "uint" => "uint"
    "string" | "log.OutputFormat" => "string"
    "[]string" => "string-list"
    "net.IP" | "netip.Addr" => "ip"
    "[]net.IP" | "[]netip.Addr" => "ip-list"
    "map[string]string" => "string-map"
    "map[string]bool" => "bool-map"
    "map[string]map[string]string" => "nested-string-map"
    "opts.PoolsOpt" => "address-pools"
    "opts.MemBytes" => "mem-bytes"
    "opts.NRIOpts" => "nri-opts"
    "map[string]system.Runtime" => "runtimes"
    "map[string]*container.Ulimit" | "map[string]*units.Ulimit" => "ulimits"
    "BuilderConfig" => "builder"
    "ExtensionsConfig" => "extensions"
    "Proxies" => "proxies"
    _ => "string"
  }
}

# Parse top-level struct definitions and their JSON-tagged fields from a Go file.
def parse-go-structs [file_path: path]: nothing -> table<key: string, go_type: string, struct_name: string, deprecated: bool> {
  if not ($file_path | path exists) {
    return []
  }

  let content = (open --raw $file_path)
  let file_lines = ($content | lines)

  mut in_struct = ""
  mut brace_depth = 0
  mut results = []
  mut prev_comment = ""

  for line in $file_lines {
    let trimmed = ($line | str trim)

    if $in_struct == "" {
      let struct_match = ($trimmed | parse --regex '^type\s+(?P<name>[A-Za-z0-9_]+)\s+struct\s*\{')
      if ($struct_match | is-not-empty) {
        let name = ($struct_match | get 0.name)
        if ($name in $TOP_LEVEL_STRUCTS) {
          $in_struct = $name
          $brace_depth = 1
          $prev_comment = ""
        }
      }
      continue
    }

    # Track nested braces inside the struct.
    let opens = ($trimmed | split chars | where {|c| $c == "{" } | length)
    let closes = ($trimmed | split chars | where {|c| $c == "}" } | length)
    $brace_depth = $brace_depth + $opens - $closes
    if $brace_depth <= 0 {
      $in_struct = ""
      $brace_depth = 0
      $prev_comment = ""
      continue
    }

    if ($trimmed | str starts-with "//") {
      $prev_comment = ($prev_comment + " " + $trimmed)
      continue
    }
    if $trimmed == "" {
      $prev_comment = ""
      continue
    }

    # Match struct field with json tag:
    #   FieldName Type `json:"key,omitempty"` // optional comment
    #   EmbeddedType `json:"key"`
    let tag_match = ($trimmed | parse --regex '^(?P<head>[^`]+)`[^`]*json:"(?P<tag>[^"]+)"[^`]*`(?P<tail>.*)$')
    if ($tag_match | is-not-empty) {
      let head = ($tag_match | get 0.head | str trim)
      let tag = ($tag_match | get 0.tag)
      let tail = ($tag_match | get 0.tail)
      let json_key = ($tag | split row "," | get 0)

      if $json_key != "" and $json_key != "-" {
        let head_parts = ($head | split row --regex '\s+')
        let go_type = if ($head_parts | length) >= 2 {
          $head_parts | get 1
        } else {
          $head_parts | get 0
        }

        let is_deprecated = (
          ($prev_comment | str contains "Deprecated:")
          or ($tail | str contains "Deprecated:")
        )

        $results ++= [
          {
            key: $json_key
            go_type: $go_type
            struct_name: $in_struct
            deprecated: $is_deprecated
          }
        ]
      }
    }

    $prev_comment = ""
  }

  $results
}

# Extract keys from `var skipValidateOptions = map[string]bool{ ... }` that are
# explicitly documented as deprecated/ignored in daemon.json.
def parse-deprecated-skip-keys [config_go: path]: nothing -> list<string> {
  if not ($config_go | path exists) {
    return []
  }

  let content = (open --raw $config_go)
  let block = ($content | parse --regex '(?s)var\s+skipValidateOptions\s*=\s*map\[string\]bool\s*\{(?P<body>[^}]*)\}')
  if ($block | is-empty) {
    return []
  }

  let body = ($block | get 0.body)
  mut found = []
  for line in ($body | lines) {
    let m = ($line | str trim | parse --regex '^"(?P<key>[a-z0-9-]+)"\s*:\s*true,')
    if ($m | is-not-empty) {
      let k = ($m | get 0.key)
      if $k in [ "deprecated-key-path" "allow-nondistributable-artifacts" ] {
        $found ++= [ $k ]
      }
    }
  }
  $found
}

def main [
  --moby-src: path       # Path to Moby source tree
  --version: string      # Docker version string (e.g. "29.10.2")
  --output: path         # Destination JSON schema path
]: nothing -> nothing {
  if $moby_src == null or $version == null or $output == null {
    error make { msg: "usage: generate.nu --moby-src <dir> --version <ver> --output <file>" }
  }

  let config_dir = ($moby_src | path join "daemon" "config")
  let registry_candidates = [
    ($moby_src | path join "daemon" "pkg" "registry" "config.go")
    ($moby_src | path join "registry" "config.go")
  ]
  let registry_file = ($registry_candidates | where {|p| $p | path exists } | get --optional 0)

  let source_files = (
    [
      ($config_dir | path join "config.go")
      ($config_dir | path join "config_common_unix.go")
      ($config_dir | path join "config_linux.go")
    ]
    | append (if $registry_file != null { [ $registry_file ] } else { [] })
  )

  mut raw_fields = []
  for f in $source_files {
    $raw_fields ++= (parse-go-structs $f)
  }

  let deprecated_skip = (parse-deprecated-skip-keys ($config_dir | path join "config.go"))

  let sorted_fields = ($raw_fields | uniq-by key | sort-by key)
  mut options = {}

  for f in $sorted_fields {
    let schema_type = (map-go-type $f.key $f.go_type)
    mut entry = {
      type: $schema_type
      goType: $f.go_type
    }
    if ($f.key in $ENUM_VALUES) {
      $entry = ($entry | insert values ($ENUM_VALUES | get $f.key))
    }
    if $f.deprecated {
      $entry = ($entry | insert deprecated true)
    }
    $options = ($options | insert $f.key $entry)
  }

  # Include deprecated-but-accepted keys from skipValidateOptions if not already present.
  for k in ($deprecated_skip | sort) {
    if not ($k in $options) {
      let typ = if $k == "allow-nondistributable-artifacts" { "string-list" } else { "string" }
      $options = ($options | insert $k {
        type: $typ
        goType: (if $typ == "string-list" { "[]string" } else { "string" })
        deprecated: true
      })
    }
  }

  let major = ($version | split row "." | get 0)
  let schema = {
    dockerVersion: $version
    majorVersion: $major
    optionCount: ($options | columns | length)
    options: $options
  }

  $schema | to json --indent 2 | $"($in)\n" | save --force $output
  print $"Wrote ($options | columns | length) options for Docker ($version) to ($output)"
}
