#!/usr/bin/env nu
# Generate a versioned Podman configuration schema (`podman-<major>.<minor>.json`)
# by parsing the upstream Go TOML config structs in `pkgs.podman.src` for:
#   - containers.conf (`common/pkg/config/config.go`)
#   - storage.conf    (`storage/types/options.go`, `storage/pkg/config/config.go`)
#   - registries.conf (`image/v5/pkg/sysregistriesv2/system_registries_v2.go`, `shortnames.go`)

# Map a Go field type string to our normalized schema type name.
def map-go-type [go_type: string]: nothing -> string {
  match $go_type {
    "string" => "string"
    "PodExitPolicy" => "string"
    "bool" => "bool"
    "int" | "*int" | "int64" => "int"
    "uint" | "uint16" | "uint32" | "uint64" | "eventsLogMaxSize" => "uint"
    "os.FileMode" => "octalMode"
    "configfile.Slice" | "[]string" => "stringList"
    "map[string]string" => "stringMap"
    "map[string][]string" => "stringListMap"
    "map[string]Destination" => "destinationMap"
    "[]SubnetPool" => "subnetPoolList"
    "*types.IPNet" => "cidr"
    _ => "string"
  }
}

# Extract `toml:"<key>..."` tagged fields from a named Go struct in `src_text`.
def parse-go-struct [
  src_text: string
  struct_name: string
]: nothing -> record {
  let lines = ($src_text | lines)
  let header_re = $"^type\\s+($struct_name)\\s+struct\\s*\\{"

  mut in_struct = false
  mut depth = 0
  mut fields = {}

  for line in $lines {
    if not $in_struct {
      if ($line | parse --regex $header_re | is-not-empty) {
        $in_struct = true
        $depth = 1
      }
      continue
    }

    let trimmed = ($line | str trim)
    if ($trimmed | str starts-with "//") or ($trimmed | is-empty) {
      continue
    }

    # Track nested anonymous structs like `Btrfs struct{ BtrfsOptionsConfig }`
    let opens = ($line | split chars | where {|c| $c == "{" } | length)
    let closes = ($line | split chars | where {|c| $c == "}" } | length)

    if $depth == 1 {
      let m = ($trimmed | parse --regex '^([A-Za-z0-9_]+)\s+([^\s`]+(?:\s*struct\s*\{[^}]*\})?)\s+`[^`]*toml:"([^"]+)"[^`]*`')
      if ($m | is-not-empty) {
        let row = ($m | first)
        let go_type = ($row.capture1 | str trim)
        let raw_tag = ($row.capture2 | split row "," | first)
        if ($raw_tag != "-") and ($raw_tag | is-not-empty) and (not ($go_type | str starts-with "struct")) {
          $fields = ($fields | insert $raw_tag { type: (map-go-type $go_type) })
        }
      }
    }

    $depth = $depth + $opens - $closes
    if $depth <= 0 {
      break
    }
  }

  $fields
}

# Extract fields from the nested `Storage struct { ... }` inside `TomlConfig`.
def parse-storage-toml-config [src_text: string]: nothing -> record {
  let lines = ($src_text | lines)
  mut in_toml = false
  mut in_storage = false
  mut fields = {}

  for line in $lines {
    let trimmed = ($line | str trim)
    if not $in_toml {
      if ($trimmed | str starts-with "type TomlConfig struct") {
        $in_toml = true
      }
      continue
    }
    if not $in_storage {
      if ($trimmed | str starts-with "Storage struct") {
        $in_storage = true
      }
      continue
    }
    if ($trimmed | str starts-with "}") {
      break
    }
    if ($trimmed | str starts-with "//") or ($trimmed | is-empty) {
      continue
    }
    let m = ($trimmed | parse --regex '^([A-Za-z0-9_]+)\s+([^\s`]+)\s+`[^`]*toml:"([^"]+)"[^`]*`')
    if ($m | is-not-empty) {
      let row = ($m | first)
      let go_type = ($row.capture1 | str trim)
      let raw_tag = ($row.capture2 | split row "," | first)
      if ($raw_tag != "-") and ($raw_tag != "options") and ($raw_tag | is-not-empty) {
        $fields = ($fields | insert $raw_tag { type: (map-go-type $go_type) })
      }
    }
  }

  $fields
}

# Merge metadata overrides (enums, formats, deprecations) into an extracted field map.
def apply-overrides [base: record, overrides: record]: nothing -> record {
  mut out = $base
  for entry in ($overrides | transpose key patch) {
    if ($out | get --optional $entry.key) != null {
      let merged = (($out | get $entry.key) | merge $entry.patch)
      $out = ($out | upsert $entry.key $merged)
    }
  }
  $out
}

# Resolve vendor base path (`vendor/go.podman.io` in Podman 6+, `vendor/github.com/containers` in 5.x).
def find-vendor-base [podman_src: path]: nothing -> path {
  let v6 = ($podman_src | path join "vendor" "go.podman.io")
  let v5 = ($podman_src | path join "vendor" "github.com" "containers")
  if ($v6 | path exists) {
    $v6
  } else if ($v5 | path exists) {
    $v5
  } else {
    error make { msg: $"Could not locate vendored containers packages under ($podman_src)" }
  }
}

# Parse `major.minor` from a full Podman version string (e.g. "6.2.1" -> "6.2").
def parse-major-minor [raw: string]: nothing -> string {
  let m = ($raw | str trim | parse --regex '^([0-9]+\.[0-9]+)')
  if ($m | is-empty) {
    error make { msg: $"Cannot parse major.minor version from `($raw)`" }
  }
  $m | first | get capture0
}

def main [
  --podman-src: path     # Path to unpacked Podman source tree (e.g. pkgs.podman.src)
  --version: string      # Full Podman version string (e.g. 6.2.1)
  --output: path         # Destination JSON file path
]: nothing -> nothing {
  if $podman_src == null {
    error make { msg: "--podman-src is required" }
  }
  if $version == null {
    error make { msg: "--version is required" }
  }
  if $output == null {
    error make { msg: "--output is required" }
  }

  let vendor = (find-vendor-base $podman_src)
  let config_go = (open --raw ($vendor | path join "common" "pkg" "config" "config.go"))
  let storage_options_go = (open --raw ($vendor | path join "storage" "types" "options.go"))
  let storage_pkg_go = (open --raw ($vendor | path join "storage" "pkg" "config" "config.go"))
  let registries_go = (open --raw ($vendor | path join "image" "v5" "pkg" "sysregistriesv2" "system_registries_v2.go"))
  let shortnames_go = (open --raw ($vendor | path join "image" "v5" "pkg" "sysregistriesv2" "shortnames.go"))

  # --- containers.conf ------------------------------------------------------
  let containers_fields = (
    parse-go-struct $config_go "ContainersConfig"
    | apply-overrides $in {
      cgroupns: { format: "namespace", values: ["private", "host"] }
      cgroups: { values: ["enabled", "disabled", "no-conmon", "split"] }
      default_ulimits: { itemFormat: "ulimit" }
      dns_servers: { itemFormat: "ip" }
      interface_name: { values: ["", "device"] }
      ipcns: { format: "namespace", values: ["host", "none", "private", "shareable"] }
      log_driver: { values: ["k8s-file", "journald", "none", "passthrough", "passthrough-tty"] }
      log_size_max: { format: "log_size_max" }
      netns: { format: "namespace", values: ["bridge", "host", "none", "private", "pasta"] }
      oom_score_adj: { min: -1000, max: 1000 }
      pids_limit: { min: -1 }
      pidns: { format: "namespace", values: ["host", "private"] }
      shm_size: { format: "size" }
      tz: { format: "tz" }
      umask: { format: "umask" }
      utsns: { format: "namespace", values: ["host", "private"] }
      userns: { format: "namespace", values: ["auto", "host", "keep-id", "nomap", "private"] }
      userns_size: { deprecated: true, min: 0 }
      init_path: { format: "path" }
    }
  )

  let engine_fields = (
    parse-go-struct $config_go "EngineConfig"
    | apply-overrides $in {
      cgroup_manager: { values: ["systemd", "cgroupfs"] }
      compression_format: { values: ["gzip", "zstd", "zstd:chunked"] }
      database_backend: { values: ["sqlite", "boltdb"] }
      events_logger: { values: ["journald", "file", "none"] }
      image_build_format: { deprecated: true, values: ["oci", "docker"] }
      image_default_format: { values: ["oci", "v2s2", "v2s1"] }
      image_volume_mode: { values: ["anonymous", "tmpfs", "ignore", "bind"] }
      init_path: { deprecated: true, format: "path" }
      kube_generate_type: { values: ["pod", "deployment", "job"] }
      lock_type: { values: ["shm", "file"] }
      pod_exit_policy: { values: ["continue", "stop"] }
      podmansh_timeout: { deprecated: true }
      pull_policy: { values: ["always", "missing", "never", "newer"] }
      remote_identity: { deprecated: true }
      remote_uri: { deprecated: true }
      retry_delay: { format: "duration" }
    }
  )

  let network_fields = (
    parse-go-struct $config_go "NetworkConfig"
    | apply-overrides $in {
      default_rootless_network_cmd: { values: ["pasta"] }
      default_subnet: { format: "cidr" }
      dns_bind_port: { min: 0, max: 65535 }
      firewall_driver: { values: ["nftables", "none"] }
      network_backend: { values: ["netavark"] }
      rootless_port_forwarder: { values: ["rootlessport", "pasta"] }
    }
  )

  let secrets_fields = (
    parse-go-struct $config_go "SecretConfig"
    | apply-overrides $in {
      driver: { values: ["file", "pass", "shell"] }
    }
  )

  let configmaps_fields = (
    parse-go-struct $config_go "ConfigMapConfig"
    | apply-overrides $in {
      driver: { values: ["file", "pass"] }
    }
  )

  let machine_fields = (
    parse-go-struct $config_go "MachineConfig"
    | apply-overrides $in {
      provider: { values: ["qemu", "applehv", "libkrun", "hyperv", "wsl", ""] }
    }
  )

  let farms_fields = (parse-go-struct $config_go "FarmConfig")
  let podmansh_fields = (parse-go-struct $config_go "PodmanshConfig")
  let destination_fields = (parse-go-struct $config_go "Destination")
  let subnet_pool_fields = (
    parse-go-struct $config_go "SubnetPool"
    | apply-overrides $in {
      size: { min: 1, max: 32 }
    }
  )

  # --- storage.conf ---------------------------------------------------------
  let storage_top = (
    parse-storage-toml-config $storage_options_go
    | apply-overrides $in {
      driver: { values: ["overlay", "vfs", "btrfs", "zfs", "overlay2"] }
      driver_priority: { itemValues: ["overlay", "vfs", "btrfs", "zfs"] }
      rootless_storage_path: { deprecated: true }
    }
  )

  let storage_options = (
    parse-go-struct $storage_pkg_go "OptionsConfig"
    | apply-overrides $in {
      ignore_chown_errors: { format: "boolString" }
      skip_mount_home: { format: "boolString" }
      use_composefs: { format: "boolString" }
      size: { format: "size" }
    }
  )

  let overlay_options = (
    parse-go-struct $storage_pkg_go "OverlayOptionsConfig"
    | apply-overrides $in {
      ignore_chown_errors: { format: "boolString" }
      skip_mount_home: { format: "boolString" }
      use_composefs: { format: "boolString" }
      sync: { format: "boolString" }
      force_mask: { format: "octal" }
      size: { format: "size" }
    }
  )

  let vfs_options = (
    parse-go-struct $storage_pkg_go "VfsOptionsConfig"
    | apply-overrides $in {
      ignore_chown_errors: { format: "boolString" }
      sync: { format: "boolString" }
    }
  )

  let btrfs_options = (
    parse-go-struct $storage_pkg_go "BtrfsOptionsConfig"
    | apply-overrides $in {
      min_space: { format: "size" }
      size: { format: "size" }
    }
  )

  let zfs_options = (
    parse-go-struct $storage_pkg_go "ZfsOptionsConfig"
    | apply-overrides $in {
      size: { format: "size" }
    }
  )

  # --- registries.conf ------------------------------------------------------
  let endpoint_fields = (
    parse-go-struct $registries_go "Endpoint"
    | apply-overrides $in {
      pull-from-mirror: { values: ["all", "digest-only", "tag-only"] }
    }
  )

  let registry_own = (parse-go-struct $registries_go "Registry")
  # Registry embeds Endpoint (except pull-from-mirror is only valid on mirrors).
  let registry_fields = (
    $endpoint_fields
    | reject --optional pull-from-mirror
    | merge ($registry_own | reject --optional mirror)
    | insert mirror { type: "mirrorList" }
  )

  let registries_top = (
    parse-go-struct $registries_go "V2RegistriesConf"
    | merge (parse-go-struct $shortnames_go "shortNameAliasConf")
    | reject --optional registry
    | insert registry { type: "registryList" }
    | apply-overrides $in {
      short-name-mode: { values: ["enforcing", "permissive", "disabled"] }
    }
  )

  let mm = (parse-major-minor $version)
  let schema = {
    version: $mm
    sourceVersion: $version
    containers: {
      sections: {
        containers: $containers_fields
        engine: $engine_fields
        network: $network_fields
        secrets: $secrets_fields
        configmaps: $configmaps_fields
        machine: $machine_fields
        farms: $farms_fields
        podmansh: $podmansh_fields
      }
      subtables: {
        "engine.service_destinations": $destination_fields
        "network.default_subnet_pools": $subnet_pool_fields
      }
    }
    storage: {
      storage: $storage_top
      options: $storage_options
      drivers: {
        overlay: $overlay_options
        vfs: $vfs_options
        btrfs: $btrfs_options
        zfs: $zfs_options
      }
    }
    registries: {
      topLevel: $registries_top
      registry: $registry_fields
      mirror: $endpoint_fields
    }
  }

  $schema | to json --indent 2 | save --force $output
  print $"Wrote ($output) \(Podman ($version), containers: ($containers_fields | columns | length), engine: ($engine_fields | columns | length), network: ($network_fields | columns | length), storage: ($storage_top | columns | length), registries: ($registries_top | columns | length)\)"
}
