#!/usr/bin/env nu
# Generate a WireGuard configuration schema JSON from upstream wireguard-tools
# sources (`src/config.c` and `src/wg-quick/linux.bash`).

def extract-wg-keys [config_c_path: path]: nothing -> record {
  let content = (open --raw $config_c_path)
  let lines = ($content | lines)

  mut in_process_line = false
  mut section = ""
  mut interface_keys = []
  mut peer_keys = []

  for line in $lines {
    if ($line | str contains "static bool process_line(") {
      $in_process_line = true
      continue
    }
    if not $in_process_line {
      continue
    }
    if ($line | str starts-with "}") {
      break
    }

    if ($line | str contains "if (ctx->is_device_section)") {
      $section = "interface"
    } else if ($line | str contains "else if (ctx->is_peer_section)") {
      $section = "peer"
    }

    let matched = ($line | parse --regex 'key_match\("(?<key>[A-Za-z0-9]+)"\)')
    if ($matched | is-not-empty) {
      let k = $matched.0.key
      if $section == "interface" {
        $interface_keys = ($interface_keys | append $k)
      } else if $section == "peer" {
        $peer_keys = ($peer_keys | append $k)
      }
    }
  }

  {
    interface: ($interface_keys | uniq)
    peer: ($peer_keys | uniq)
  }
}

def extract-wg-quick-keys [linux_bash_path: path]: nothing -> record {
  let content = (open --raw $linux_bash_path)
  let lines = ($content | lines)

  mut in_case = false
  mut keys = []
  mut iface_regex = ""

  for line in $lines {
    if ($iface_regex | is-empty) {
      let m = ($line | parse --regex 'CONFIG_FILE =~ (?<re>\^\[[^\]]+\]\{1,15\}\$)')
      if ($m | is-not-empty) {
        $iface_regex = $m.0.re
      }
    }

    if ($line | str contains 'case "$key" in') {
      $in_case = true
      continue
    }
    if not $in_case {
      continue
    }
    if ($line | str trim) == "esac" {
      break
    }

    let matched = ($line | parse --regex '^\s*(?<key>[A-Za-z0-9]+)\)')
    if ($matched | is-not-empty) {
      $keys = ($keys | append $matched.0.key)
    }
  }

  {
    interface: ($keys | uniq)
    interfaceNameRegex: (if ($iface_regex | is-empty) { "^[a-zA-Z0-9_=+.-]{1,15}$" } else { $iface_regex })
  }
}

def interface-metadata []: nothing -> record {
  {
    PrivateKey: {
      source: "wg"
      type: "base64Key"
      repeatable: false
      secret: true
      description: "Base64-encoded 32-byte private key for the interface."
    }
    PrivateKeyFile: {
      source: "nixos"
      type: "filePath"
      repeatable: false
      secret: false
      description: "Path to a file containing the base64-encoded 32-byte private key."
    }
    ListenPort: {
      source: "wg"
      type: "port"
      repeatable: false
      secret: false
      description: "UDP port to listen on (1-65535)."
    }
    FwMark: {
      source: "wg"
      type: "fwMark"
      repeatable: false
      secret: false
      description: "32-bit firewall mark for outgoing WireGuard packets (off, uint32, or 0x hex)."
    }
    Address: {
      source: "wg-quick"
      type: "cidrList"
      repeatable: true
      secret: false
      description: "IPv4 or IPv6 addresses with CIDR prefix length to assign to the interface."
    }
    DNS: {
      source: "wg-quick"
      type: "dnsList"
      repeatable: true
      secret: false
      description: "DNS server IP addresses or search domains configured while the interface is up."
    }
    MTU: {
      source: "wg-quick"
      type: "mtu"
      repeatable: false
      secret: false
      description: "Interface MTU in bytes (typically 1280-1420 for standard 1500-byte Ethernet)."
    }
    Table: {
      source: "wg-quick"
      type: "table"
      repeatable: false
      secret: false
      description: "Routing table for AllowedIPs routes (auto, off, uint32, or table name)."
    }
    PreUp: {
      source: "wg-quick"
      type: "hook"
      repeatable: true
      secret: false
      description: "Shell command(s) executed before bringing the interface up."
    }
    PostUp: {
      source: "wg-quick"
      type: "hook"
      repeatable: true
      secret: false
      description: "Shell command(s) executed after bringing the interface up."
    }
    PreDown: {
      source: "wg-quick"
      type: "hook"
      repeatable: true
      secret: false
      description: "Shell command(s) executed before bringing the interface down."
    }
    PostDown: {
      source: "wg-quick"
      type: "hook"
      repeatable: true
      secret: false
      description: "Shell command(s) executed after bringing the interface down."
    }
    SaveConfig: {
      source: "wg-quick"
      type: "bool"
      repeatable: false
      secret: false
      description: "Whether wg-quick saves runtime state back to the config file on shutdown."
    }
  }
}

def peer-metadata []: nothing -> record {
  {
    PublicKey: {
      source: "wg"
      type: "base64Key"
      required: true
      repeatable: false
      secret: false
      description: "Base64-encoded 32-byte public key of the peer."
    }
    PresharedKey: {
      source: "wg"
      type: "base64Key"
      required: false
      repeatable: false
      secret: true
      description: "Optional base64-encoded 32-byte preshared key for post-quantum resistance."
    }
    PresharedKeyFile: {
      source: "nixos"
      type: "filePath"
      required: false
      repeatable: false
      secret: false
      description: "Path to a file containing the optional base64-encoded 32-byte preshared key."
    }
    AllowedIPs: {
      source: "wg"
      type: "cidrList"
      required: false
      repeatable: true
      secret: false
      description: "IPv4/IPv6 CIDR prefixes allowed from and routed to this peer."
    }
    Endpoint: {
      source: "wg"
      type: "endpoint"
      required: false
      repeatable: false
      secret: false
      description: "Peer endpoint as host:port or [ipv6]:port."
    }
    PersistentKeepalive: {
      source: "wg"
      type: "keepalive"
      required: false
      repeatable: false
      secret: false
      description: "Keepalive interval in seconds (0-65535 or off)."
    }
  }
}

# Generate a WireGuard schema JSON file from wireguard-tools source tree.
def main [
  --src: path       # Path to extracted wireguard-tools source directory
  --version: string # wireguard-tools version string (e.g. 1.0.20260223)
  --output: path    # Output JSON file path
]: nothing -> nothing {
  let config_c = ($src | path join "src" "config.c")
  let linux_bash = ($src | path join "src" "wg-quick" "linux.bash")

  if not ($config_c | path exists) {
    error make { msg: $"Could not find src/config.c in ($src)" }
  }
  if not ($linux_bash | path exists) {
    error make { msg: $"Could not find src/wg-quick/linux.bash in ($src)" }
  }

  let wg = (extract-wg-keys $config_c)
  let wg_quick = (extract-wg-quick-keys $linux_bash)

  let iface_meta = (interface-metadata)
  let peer_meta = (peer-metadata)

  # Verify every extracted upstream key has metadata.
  let all_upstream_iface = ($wg.interface ++ $wg_quick.interface | uniq)
  for k in $all_upstream_iface {
    if ($iface_meta | get --optional $k) == null {
      error make { msg: $"Upstream [Interface] key `($k)` missing from interface-metadata" }
    }
  }
  for k in $wg.peer {
    if ($peer_meta | get --optional $k) == null {
      error make { msg: $"Upstream [Peer] key `($k)` missing from peer-metadata" }
    }
  }

  let schema = {
    schemaVersion: 1
    wireguardToolsVersion: $version
    constraints: {
      interfaceNameMaxLength: 15
      interfaceNameRegex: $wg_quick.interfaceNameRegex
      keyBase64Length: 44
      keyBytes: 32
      portMin: 1
      portMax: 65535
      mtuMinValid: 68
      mtuMinIpv6: 1280
      mtuRecommendedMaxEthernet: 1420
      mtuMax: 65535
      keepaliveMin: 0
      keepaliveMax: 65535
      fwMarkMax: 4294967295
      tableIdMax: 4294967295
    }
    wgKeys: {
      interface: ($wg.interface | sort)
      peer: ($wg.peer | sort)
    }
    wgQuickKeys: {
      interface: ($wg_quick.interface | sort)
    }
    sections: {
      Interface: $iface_meta
      Peer: $peer_meta
    }
  }

  $schema | to json --indent 2 | save --force $output
  print $"Wrote ($output) \(wireguard-tools ($version): ($wg.interface | length) wg [Interface], ($wg_quick.interface | length) wg-quick [Interface], ($wg.peer | length) [Peer] keys\)"
}
