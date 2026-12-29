#!/usr/bin/env nu
# Generate versioned OpenSSH sshd_config schemas for typed-openssh.nix.
#
# Supports three modes:
#   1. Default: emit curated + live-probed versioned schemas for OpenSSH
#      9.6, 9.8, 9.9, 10.0, 10.2, and 10.6 into `schema/openssh-<ver>.json`.
#   2. Source extraction (`--servconf path/to/servconf.c`): parse OpenSSH's
#      `keywords[]` table directly from `servconf.c`, combining with `ssh -Q`
#      crypto vocabularies.
#   3. Verification (`--verify-live`): verify `openssh-10.6.json` against the
#      local `sshd -t` and `ssh -Q` binaries.

const BASE_DIRECTIVES = {
  AcceptEnv: { parser: "env_pattern_list", match: true, multi: true }
  AddressFamily: { parser: "address_family", match: false, multi: false }
  AgentSocketPath: { parser: "agent_socket_path", match: true, multi: false, since: "10.6" }
  AllowAgentForwarding: { parser: "bool", match: true, multi: false }
  AllowGroups: { parser: "pattern_list", match: true, multi: true }
  AllowStreamLocalForwarding: { parser: "forwarding_mode", match: true, multi: false }
  AllowTcpForwarding: { parser: "forwarding_mode", match: true, multi: false }
  AllowUsers: { parser: "pattern_list", match: true, multi: true }
  AuthenticationMethods: { parser: "auth_methods", match: true, multi: false }
  AuthorizedKeysCommand: { parser: "command_or_none", match: true, multi: false }
  AuthorizedKeysCommandUser: { parser: "user_or_none", match: true, multi: false }
  AuthorizedKeysFile: { parser: "authorized_keys_file", match: true, multi: false }
  AuthorizedPrincipalsCommand: { parser: "command_or_none", match: true, multi: false }
  AuthorizedPrincipalsCommandUser: { parser: "user_or_none", match: true, multi: false }
  AuthorizedPrincipalsFile: { parser: "path_or_none", match: true, multi: false }
  Banner: { parser: "path_or_none", match: true, multi: false }
  CASignatureAlgorithms: { parser: "alg_sig", match: true, multi: false }
  ChallengeResponseAuthentication: { parser: "bool", match: true, multi: false, deprecatedIn: "9.6" }
  ChannelTimeout: { parser: "channel_timeout", match: true, multi: false }
  ChrootDirectory: { parser: "path_or_none", match: true, multi: false }
  Ciphers: { parser: "alg_cipher", match: false, multi: false }
  ClientAliveCountMax: { parser: "uint", match: true, multi: false }
  ClientAliveInterval: { parser: "duration_or_int", match: true, multi: false }
  Compression: { parser: "compression", match: false, multi: false }
  DenyGroups: { parser: "pattern_list", match: true, multi: true }
  DenyUsers: { parser: "pattern_list", match: true, multi: true }
  DisableForwarding: { parser: "bool", match: true, multi: false }
  ExposeAuthInfo: { parser: "bool", match: true, multi: false }
  FingerprintHash: { parser: "fingerprint_hash", match: false, multi: false }
  ForceCommand: { parser: "string_or_none", match: true, multi: false }
  GatewayPorts: { parser: "gateway_ports", match: true, multi: false }
  HostbasedAcceptedAlgorithms: { parser: "alg_key_sig", match: true, multi: false }
  HostbasedAcceptedKeyTypes: { parser: "alg_key_sig", match: true, multi: false, deprecatedIn: "9.6" }
  HostbasedAuthentication: { parser: "bool", match: true, multi: false }
  HostbasedUsesNameFromPacketOnly: { parser: "bool", match: true, multi: false }
  HostCertificate: { parser: "path", match: false, multi: true }
  HostKey: { parser: "path", match: false, multi: true }
  HostKeyAgent: { parser: "string_or_none", match: false, multi: false }
  HostKeyAlgorithms: { parser: "alg_key_sig", match: false, multi: false }
  IgnoreRhosts: { parser: "ignore_rhosts", match: true, multi: false }
  IgnoreUserKnownHosts: { parser: "bool", match: false, multi: false }
  Include: { parser: "path_list", match: true, multi: true }
  IPQoS: { parser: "ip_qos", match: true, multi: false }
  KbdInteractiveAuthentication: { parser: "bool", match: true, multi: false }
  KexAlgorithms: { parser: "alg_kex", match: false, multi: false }
  ListenAddress: { parser: "listen_address", match: false, multi: true }
  LoginGraceTime: { parser: "duration_or_int", match: false, multi: false }
  LogLevel: { parser: "log_level", match: true, multi: false }
  LogVerbose: { parser: "pattern_list", match: true, multi: false }
  MACs: { parser: "alg_mac", match: false, multi: false }
  MaxAuthTries: { parser: "uint", match: true, multi: false }
  MaxSessions: { parser: "uint", match: true, multi: false }
  MaxStartups: { parser: "max_startups", match: false, multi: false }
  ModuliFile: { parser: "path", match: false, multi: false }
  PAMServiceName: { parser: "token", match: true, multi: false, since: "9.8" }
  PasswordAuthentication: { parser: "bool", match: true, multi: false }
  PermitEmptyPasswords: { parser: "bool", match: true, multi: false }
  PermitListen: { parser: "permit_open", match: true, multi: true }
  PermitOpen: { parser: "permit_open", match: true, multi: true }
  PermitRootLogin: { parser: "permit_root_login", match: true, multi: false }
  PermitTTY: { parser: "bool", match: true, multi: false }
  PermitTunnel: { parser: "permit_tunnel", match: true, multi: false }
  PermitUserEnvironment: { parser: "permit_user_env", match: false, multi: false }
  PermitUserRC: { parser: "bool", match: true, multi: false }
  PerSourceMaxStartups: { parser: "per_source_max_startups", match: false, multi: false }
  PerSourceNetBlockSize: { parser: "per_source_net_block_size", match: false, multi: false }
  PerSourcePenalties: { parser: "per_source_penalties", match: false, multi: false, since: "9.8" }
  PerSourcePenaltyExemptList: { parser: "cidr_list_or_none", match: false, multi: false, since: "9.8" }
  PidFile: { parser: "path_or_none", match: false, multi: false }
  Port: { parser: "port", match: false, multi: true }
  PrintLastLog: { parser: "bool", match: false, multi: false }
  PrintMotd: { parser: "bool", match: false, multi: false }
  PubkeyAcceptedAlgorithms: { parser: "alg_key_sig", match: true, multi: false }
  PubkeyAcceptedKeyTypes: { parser: "alg_key_sig", match: true, multi: false, deprecatedIn: "9.6" }
  PubkeyAuthentication: { parser: "bool", match: true, multi: false }
  PubkeyAuthOptions: { parser: "pubkey_auth_options", match: true, multi: false }
  RDomain: { parser: "token_or_none", match: true, multi: false }
  RefuseConnection: { parser: "bool", match: true, multi: false, since: "9.9" }
  RekeyLimit: { parser: "rekey_limit", match: true, multi: false }
  RequiredRSASize: { parser: "rsa_size", match: true, multi: false }
  RevokedKeys: { parser: "path_or_none", match: true, multi: false }
  SecurityKeyProvider: { parser: "string_or_none", match: false, multi: false }
  SetEnv: { parser: "set_env", match: true, multi: true }
  SshdAuthPath: { parser: "path", match: false, multi: false, since: "10.0" }
  SshdSessionPath: { parser: "path", match: false, multi: false, since: "9.8" }
  StreamLocalBindMask: { parser: "octal_mode", match: true, multi: false }
  StreamLocalBindUnlink: { parser: "bool", match: true, multi: false }
  StrictModes: { parser: "bool", match: false, multi: false }
  Subsystem: { parser: "subsystem", match: true, multi: true }
  SyslogFacility: { parser: "syslog_facility", match: false, multi: false }
  TCPKeepAlive: { parser: "bool", match: false, multi: false }
  TrustedUserCAKeys: { parser: "path_or_none", match: true, multi: false }
  UnusedConnectionTimeout: { parser: "duration_or_none", match: true, multi: false }
  UseDNS: { parser: "bool", match: false, multi: false }
  UsePAM: { parser: "bool", match: false, multi: false }
  VersionAddendum: { parser: "string_or_none", match: false, multi: false }
  WarnWeakCrypto: { parser: "bool", match: false, multi: false, since: "10.2" }
  X11DisplayOffset: { parser: "uint", match: true, multi: false }
  X11Forwarding: { parser: "bool", match: true, multi: false }
  X11UseLocalhost: { parser: "bool", match: true, multi: false }
  XAuthLocation: { parser: "path", match: false, multi: false }
}

const MATCH_CRITERIA = {
  All: { takesArg: false }
  User: { takesArg: true }
  Group: { takesArg: true }
  Host: { takesArg: true }
  LocalAddress: { takesArg: true }
  LocalPort: { takesArg: true }
  RDomain: { takesArg: true }
  Address: { takesArg: true }
  Invalid-User: { takesArg: false, since: "9.9" }
  Version: { takesArg: true, since: "10.0" }
}

const ENUMS = {
  address_family: [ "any" "inet" "inet6" ]
  compression: [ "yes" "no" "delayed" ]
  fingerprint_hash: [ "md5" "sha256" ]
  forwarding_mode: [ "yes" "all" "no" "local" "remote" ]
  gateway_ports: [ "no" "yes" "clientspecified" ]
  ignore_rhosts: [ "yes" "no" "shosts-only" ]
  log_level: [ "QUIET" "FATAL" "ERROR" "INFO" "VERBOSE" "DEBUG" "DEBUG1" "DEBUG2" "DEBUG3" ]
  permit_root_login: [ "yes" "prohibit-password" "without-password" "forced-commands-only" "no" ]
  permit_tunnel: [ "yes" "no" "point-to-point" "ethernet" ]
  syslog_facility: [ "DAEMON" "USER" "AUTH" "LOCAL0" "LOCAL1" "LOCAL2" "LOCAL3" "LOCAL4" "LOCAL5" "LOCAL6" "LOCAL7" ]
  ip_qos: [
    "af11" "af12" "af13" "af21" "af22" "af23" "af31" "af32" "af33"
    "af41" "af42" "af43" "cs0" "cs1" "cs2" "cs3" "cs4" "cs5" "cs6" "cs7"
    "ef" "le" "lowdelay" "throughput" "reliability" "none"
  ]
  channel_types: [
    "agent-connection"
    "direct-tcpip"
    "direct-streamlocal@openssh.com"
    "forwarded-tcpip"
    "forwarded-streamlocal@openssh.com"
    "session"
    "tun-connection"
    "x11-connection"
    "global"
  ]
}

const BASE_CIPHERS = [
  "3des-cbc"
  "aes128-cbc"
  "aes192-cbc"
  "aes256-cbc"
  "aes128-ctr"
  "aes192-ctr"
  "aes256-ctr"
  "aes128-gcm@openssh.com"
  "aes256-gcm@openssh.com"
  "chacha20-poly1305@openssh.com"
]

const BASE_MACS = [
  "hmac-sha1"
  "hmac-sha1-96"
  "hmac-sha2-256"
  "hmac-sha2-512"
  "hmac-md5"
  "hmac-md5-96"
  "umac-64@openssh.com"
  "umac-128@openssh.com"
  "hmac-sha1-etm@openssh.com"
  "hmac-sha1-96-etm@openssh.com"
  "hmac-sha2-256-etm@openssh.com"
  "hmac-sha2-512-etm@openssh.com"
  "hmac-md5-etm@openssh.com"
  "hmac-md5-96-etm@openssh.com"
  "umac-64-etm@openssh.com"
  "umac-128-etm@openssh.com"
]

const BASE_KEX = [
  "diffie-hellman-group1-sha1"
  "diffie-hellman-group14-sha1"
  "diffie-hellman-group14-sha256"
  "diffie-hellman-group16-sha512"
  "diffie-hellman-group18-sha512"
  "diffie-hellman-group-exchange-sha1"
  "diffie-hellman-group-exchange-sha256"
  "ecdh-sha2-nistp256"
  "ecdh-sha2-nistp384"
  "ecdh-sha2-nistp521"
  "curve25519-sha256"
  "curve25519-sha256@libssh.org"
  "sntrup761x25519-sha512"
  "sntrup761x25519-sha512@openssh.com"
]

const BASE_KEY_SIG = [
  "ssh-ed25519"
  "ssh-ed25519-cert-v01@openssh.com"
  "sk-ssh-ed25519@openssh.com"
  "sk-ssh-ed25519-cert-v01@openssh.com"
  "ecdsa-sha2-nistp256"
  "ecdsa-sha2-nistp256-cert-v01@openssh.com"
  "ecdsa-sha2-nistp384"
  "ecdsa-sha2-nistp384-cert-v01@openssh.com"
  "ecdsa-sha2-nistp521"
  "ecdsa-sha2-nistp521-cert-v01@openssh.com"
  "sk-ecdsa-sha2-nistp256@openssh.com"
  "sk-ecdsa-sha2-nistp256-cert-v01@openssh.com"
  "webauthn-sk-ecdsa-sha2-nistp256@openssh.com"
  "webauthn-sk-ecdsa-sha2-nistp256-cert-v01@openssh.com"
  "ssh-rsa"
  "ssh-rsa-cert-v01@openssh.com"
  "rsa-sha2-256"
  "rsa-sha2-256-cert-v01@openssh.com"
  "rsa-sha2-512"
  "rsa-sha2-512-cert-v01@openssh.com"
]

const BASE_SIG = [
  "ssh-ed25519"
  "sk-ssh-ed25519@openssh.com"
  "ecdsa-sha2-nistp256"
  "ecdsa-sha2-nistp384"
  "ecdsa-sha2-nistp521"
  "sk-ecdsa-sha2-nistp256@openssh.com"
  "webauthn-sk-ecdsa-sha2-nistp256@openssh.com"
  "ssh-rsa"
  "rsa-sha2-256"
  "rsa-sha2-512"
]

const SAMPLE_VALUES = {
  bool: "yes"
  port: "22"
  uint: "10"
  rsa_size: "2048"
  duration_or_int: "60"
  duration_or_none: "5m"
  address_family: "any"
  agent_socket_path: "user:.ssh/agent"
  alg_cipher: "chacha20-poly1305@openssh.com"
  alg_mac: "hmac-sha2-256-etm@openssh.com"
  alg_kex: "curve25519-sha256"
  alg_key_sig: "ssh-ed25519"
  alg_sig: "ssh-ed25519"
  auth_methods: "publickey"
  authorized_keys_file: ".ssh/authorized_keys"
  channel_timeout: "session=5m"
  cidr_list_or_none: "127.0.0.1/32"
  command_or_none: "none"
  compression: "no"
  env_pattern_list: "LANG"
  fingerprint_hash: "sha256"
  forwarding_mode: "yes"
  gateway_ports: "no"
  ignore_rhosts: "yes"
  ip_qos: "lowdelay throughput"
  listen_address: "0.0.0.0"
  log_level: "INFO"
  max_startups: "10:30:100"
  octal_mode: "0177"
  path: "/bin/true"
  path_list: "/etc/ssh/sshd_config.d/*.conf"
  path_or_none: "none"
  pattern_list: "alice"
  per_source_max_startups: "none"
  per_source_net_block_size: "32:128"
  per_source_penalties: "no"
  permit_open: "any"
  permit_root_login: "no"
  permit_tunnel: "no"
  permit_user_env: "no"
  pubkey_auth: "yes"
  pubkey_auth_options: "none"
  rekey_limit: "default none"
  set_env: "FOO=bar"
  string_or_none: "none"
  subsystem: "sftp internal-sftp"
  syslog_facility: "AUTH"
  token: "sshd"
  token_or_none: "none"
  user_or_none: "none"
}

const VERSIONS = [ "9.6" "9.8" "9.9" "10.0" "10.2" "10.6" ]

# Compare major.minor version strings; returns -1, 0, or 1.
def ver-cmp [a: string, b: string]: nothing -> int {
  let pa = ($a | split row "." | each { into int })
  let pb = ($b | split row "." | each { into int })
  if $pa.0 != $pb.0 {
    if $pa.0 < $pb.0 { -1 } else { 1 }
  } else if $pa.1 != $pb.1 {
    if $pa.1 < $pb.1 { -1 } else { 1 }
  } else {
    0
  }
}

def ver-gte [a: string, b: string]: nothing -> bool { (ver-cmp $a $b) >= 0 }
def ver-lt [a: string, b: string]: nothing -> bool { (ver-cmp $a $b) < 0 }

def query-ssh-algorithms [ssh_bin: string = "ssh"]: nothing -> record {
  let queries = [
    [ key query ];
    [ ciphers cipher ]
    [ macs mac ]
    [ kex kex ]
    [ keySig key-sig ]
    [ sig sig ]
  ]
  $queries | reduce --fold {} {|row, acc|
    let out = (^$ssh_bin -Q $row.query | lines | each { str trim } | where { is-not-empty })
    $acc | insert $row.key $out
  }
}

def algorithms-for-version [version: string, live_ssh?: string]: nothing -> record {
  if $version == "10.6" and $live_ssh != null and ((which $live_ssh) | is-not-empty) {
    return (query-ssh-algorithms $live_ssh)
  }

  let ciphers = $BASE_CIPHERS
  let macs = $BASE_MACS
  let kex = (
    $BASE_KEX
    ++ (if (ver-gte $version "9.9") { [ "mlkem768x25519-sha256" ] } else { [] })
    ++ (if (ver-gte $version "10.2") { [ "mlkem768nistp256-sha256" ] } else { [] })
  )
  let key_sig = (
    $BASE_KEY_SIG
    ++ (if (ver-lt $version "10.0") { [ "ssh-dss" "ssh-dss-cert-v01@openssh.com" ] } else { [] })
    ++ (if (ver-gte $version "10.6") { [ "ssh-mldsa44-ed25519" "ssh-mldsa44-ed25519-cert" ] } else { [] })
  )
  let sig = (
    $BASE_SIG
    ++ (if (ver-lt $version "10.0") { [ "ssh-dss" ] } else { [] })
    ++ (if (ver-gte $version "10.6") { [ "ssh-mldsa44-ed25519" ] } else { [] })
  )

  {
    ciphers: $ciphers
    macs: $macs
    kex: $kex
    keySig: $key_sig
    sig: $sig
  }
}

def penalty-keys-for-version [version: string]: nothing -> list<string> {
  (
    [
      "crash" "authfail" "noauth" "max" "min"
      "max-sources4" "max-sources6" "overflow" "overflow6"
    ]
    ++ (if (ver-gte $version "9.9") { [ "refuseconnection" ] } else { [] })
    ++ (if (ver-gte $version "10.0") { [ "grace-exceeded" "invaliduser" ] } else { [] })
  ) | sort
}

def build-schema [version: string, live_ssh?: string]: nothing -> record {
  let directives = (
    $BASE_DIRECTIVES
    | columns
    | sort
    | reduce --fold {} {|name, acc|
        let spec = ($BASE_DIRECTIVES | get $name)
        let since = ($spec | get --optional since)
        if $since != null and (ver-lt $version $since) {
          $acc
        } else {
          let match_allowed = if $name == "Subsystem" and (ver-lt $version "9.8") {
            false
          } else {
            $spec.match
          }
          let dep_in = ($spec | get --optional deprecatedIn)
          let base_entry = {
            parser: $spec.parser
            match: $match_allowed
            multi: $spec.multi
          }
          let entry = if $dep_in != null and (ver-gte $version $dep_in) {
            $base_entry | insert deprecated true
          } else {
            $base_entry
          }
          $acc | insert $name $entry
        }
      }
  )

  let match_criteria = (
    $MATCH_CRITERIA
    | columns
    | sort
    | reduce --fold {} {|cname, acc|
        let cspec = ($MATCH_CRITERIA | get $cname)
        let since = ($cspec | get --optional since)
        if $since != null and (ver-lt $version $since) {
          $acc
        } else {
          $acc | insert $cname { takesArg: $cspec.takesArg }
        }
      }
  )

  let enums = (
    $ENUMS
    | insert penalty_keys (penalty-keys-for-version $version)
    | insert penalty_overflow [ "deny-all" "permissive" ]
    | insert pubkey_auth_options [ "none" "touch-required" "verify-required" ]
  )

  {
    version: $version
    directives: $directives
    matchCriteria: $match_criteria
    algorithms: (algorithms-for-version $version $live_ssh)
    enums: $enums
  }
}

def parse-servconf-c [servconf_path: path]: nothing -> record {
  let src = (open --raw $servconf_path | decode utf-8)
  let blocks = ($src | parse --regex '(?s)keywords\[\]\s*=\s*\{(?<body>.*?)\{\s*NULL\s*,')
  if ($blocks | is-empty) {
    error make { msg: $"Could not locate `keywords[]` table in ($servconf_path)" }
  }

  let body = (
    $blocks.0.body
    | str replace --all --regex '(?s)/\*.*?\*/' ''
    | str replace --all --regex '//.*' ''
  )

  let canonical_by_lower = (
    $BASE_DIRECTIVES
    | columns
    | reduce --fold {} {|k, acc| $acc | insert ($k | str lowercase) $k }
  )

  let rows = (
    $body
    | parse --regex '\{\s*"(?<kw>[^"]+)"\s*,\s*(?<opcode>o\w+)\s*,\s*(?<flags>[^}]+?)\s*\}'
    | where {|r| $r.opcode not-in [ "oBadOption" "oUnsupported" "oDeprecated" "oMatch" ] }
  )

  let unsorted = (
    $rows | reduce --fold {} {|r, acc|
      let canon = ($canonical_by_lower | get --optional ($r.kw | str lowercase) | default $r.kw)
      let match_allowed = ($r.flags | str contains "SSHCFG_MATCH") or ($r.flags | str contains "SSHCFG_ALL")
      let base = ($BASE_DIRECTIVES | get --optional $canon | default { parser: "string", multi: false })
      $acc | upsert $canon {
        parser: $base.parser
        match: $match_allowed
        multi: $base.multi
      }
    }
  )

  $unsorted | columns | sort | reduce --fold {} {|k, acc| $acc | insert $k ($unsorted | get $k) }
}

def verify-live [schema_path: path, sshd_bin: string = "sshd", ssh_bin: string = "ssh"]: nothing -> nothing {
  let schema = (open $schema_path)
  let live_algs = (query-ssh-algorithms $ssh_bin)
  mut errors = []

  for item in ($live_algs | items {|cat, expected| { cat: $cat, expected: $expected } }) {
    let actual = ($schema.algorithms | get --optional $item.cat | default [])
    let missing = ($item.expected | where {|x| $x not-in $actual })
    let extra = ($actual | where {|x| $x not-in $item.expected })
    if ($missing | is-not-empty) or ($extra | is-not-empty) {
      $errors ++= [ $"Algorithm mismatch in ($item.cat): missing=($missing | to json --raw), extra=($extra | to json --raw)" ]
    }
  }

  let tmp = (mktemp --directory)
  let probe_errors = try {
    let key = ($tmp | path join "host_ed25519")
    ^ssh-keygen -t ed25519 -N "" -f $key -q
    let cfg = ($tmp | path join "sshd_config")

    mut found = []
    for item in ($schema.directives | items {|name, spec| { name: $name, spec: $spec } }) {
      let val = if $item.name in [ "HostKey" "HostCertificate" ] {
        $key
      } else {
        $SAMPLE_VALUES | get $item.spec.parser
      }
      $"Match User alice\n  ($item.name) ($val)\n" | save --force $cfg
      let proc = (^$sshd_bin -t -f $cfg -h $key | complete)

      if ($proc.stderr | str contains "Bad configuration option") {
        $found ++= [ $"Directive ($item.name) rejected as unknown by live sshd" ]
      }
      let disallowed = ($proc.stderr | str contains "not allowed within a Match block")
      if $item.spec.match and $disallowed {
        $found ++= [ $"Directive ($item.name): schema says match=true, sshd rejects in Match" ]
      }
      if (not $item.spec.match) and (not $disallowed) {
        $found ++= [ $"Directive ($item.name): schema says match=false, sshd allows in Match" ]
      }
    }
    $found
  } catch {|err|
    rm --recursive --force $tmp
    error make $err
  }
  rm --recursive --force $tmp

  $errors ++= $probe_errors

  if ($errors | is-not-empty) {
    for e in $errors {
      print --stderr $"ERROR: ($e)"
    }
    exit 1
  }

  let total_directives = ($schema.directives | columns | length)
  let total_algs = ($live_algs | values | each { length } | math sum)
  print $"Verified ($total_directives) directives and ($total_algs) algorithms against live sshd."
}

# Generate versioned OpenSSH sshd_config schemas for typed-openssh.nix.
def main [
  --servconf: path            # Path to OpenSSH servconf.c
  --version: string = "10.6"  # Version label when using --servconf
  --output: path              # Output path when using --servconf
  --ssh: string = "ssh"       # Path to ssh binary for `ssh -Q`
  --sshd: string = "sshd"     # Path to sshd binary for `--verify-live`
  --verify-live               # Verify openssh-10.6.json against live sshd
]: nothing -> nothing {
  let schema_dir = $env.FILE_PWD

  if $servconf != null {
    let base = (build-schema $version $ssh)
    let schema = ($base | upsert directives (parse-servconf-c $servconf))
    let out_path = ($output | default ($schema_dir | path join $"openssh-($version).json"))
    (($schema | to json --indent 2) + "\n") | save --force $out_path
    print $"Wrote ($out_path) \(($schema.directives | columns | length) directives\)"
    return
  }

  for ver in $VERSIONS {
    let schema = (build-schema $ver $ssh)
    let out_path = ($schema_dir | path join $"openssh-($ver).json")
    (($schema | to json --indent 2) + "\n") | save --force $out_path
    print $"Wrote ($out_path | path basename) \(($schema.directives | columns | length) directives, ($schema.matchCriteria | columns | length) match criteria\)"
  }

  if $verify_live {
    verify-live ($schema_dir | path join "openssh-10.6.json") $sshd $ssh
  }
}
