#!/usr/bin/env nu
# Generate versioned OpenSSH client (`ssh_config`) schemas for typed-openssh.nix.
#
# Supports three modes:
#   1. Default: emit curated + live-probed versioned schemas for OpenSSH
#      9.6, 9.8, 9.9, 10.0, 10.2, and 10.6 into `schema/client-<ver>.json`.
#   2. Source extraction (`--readconf path/to/readconf.c`): parse OpenSSH's
#      `keywords[]` table directly from `readconf.c`, combining with `ssh -Q`
#      crypto vocabularies.
#   3. Verification (`--verify-live`): verify `client-10.6.json` against the
#      local `ssh -G -F` and `ssh -Q` binaries.

const BASE_DIRECTIVES = {
  AddKeysToAgent: { parser: "add_keys_to_agent", multi: false }
  AddressFamily: { parser: "address_family", multi: false }
  BatchMode: { parser: "client_bool", multi: false }
  BindAddress: { parser: "token_or_none", multi: false }
  BindInterface: { parser: "token_or_none", multi: false }
  CanonicalDomains: { parser: "pattern_list", multi: false }
  CanonicalizeFallbackLocal: { parser: "client_bool", multi: false }
  CanonicalizeHostname: { parser: "canonicalize_hostname", multi: false }
  CanonicalizeMaxDots: { parser: "uint", multi: false }
  CanonicalizePermittedCNAMEs: { parser: "canonical_cnames", multi: false }
  CASignatureAlgorithms: { parser: "alg_sig", multi: false }
  CertificateFile: { parser: "client_path_or_none", multi: true }
  ChallengeResponseAuthentication: { parser: "client_bool", multi: false, deprecatedIn: "9.6" }
  ChannelTimeout: { parser: "channel_timeout", multi: false }
  CheckHostIP: { parser: "client_bool", multi: false }
  Ciphers: { parser: "alg_cipher", multi: false }
  ClearAllForwardings: { parser: "client_bool", multi: false }
  Compression: { parser: "client_compression", multi: false }
  ConnectionAttempts: { parser: "uint", multi: false }
  ConnectTimeout: { parser: "connect_timeout", multi: false }
  ControlMaster: { parser: "control_master", multi: false }
  ControlPath: { parser: "client_path_or_none", multi: false }
  ControlPersist: { parser: "control_persist", multi: false }
  DSAAuthentication: { parser: "pubkey_auth", multi: false, deprecatedIn: "9.6" }
  DynamicForward: { parser: "dynamic_forward", multi: true }
  EnableEscapeCommandline: { parser: "client_bool", multi: false }
  EnableSSHKeysign: { parser: "client_bool", multi: false }
  EscapeChar: { parser: "escape_char", multi: false }
  ExitOnForwardFailure: { parser: "client_bool", multi: false }
  FingerprintHash: { parser: "fingerprint_hash", multi: false }
  ForkAfterAuthentication: { parser: "client_bool", multi: false }
  ForwardAgent: { parser: "forward_agent", multi: false }
  ForwardX11: { parser: "client_bool", multi: false }
  ForwardX11Timeout: { parser: "duration_or_int", multi: false }
  ForwardX11Trusted: { parser: "client_bool", multi: false }
  GatewayPorts: { parser: "client_bool", multi: false }
  GlobalKnownHostsFile: { parser: "path_list", multi: false }
  GSSAPIAuthentication: { parser: "client_bool", multi: false }
  GSSAPIDelegateCredentials: { parser: "client_bool", multi: false }
  HashKnownHosts: { parser: "client_bool", multi: false }
  HostbasedAcceptedAlgorithms: { parser: "alg_key_sig", multi: false }
  HostbasedAuthentication: { parser: "client_bool", multi: false }
  HostbasedKeyTypes: { parser: "alg_key_sig", multi: false, deprecatedIn: "9.6" }
  HostKeyAlgorithms: { parser: "alg_key_sig", multi: false }
  HostKeyAlias: { parser: "token", multi: false }
  HostName: { parser: "token", multi: false }
  IdentitiesOnly: { parser: "client_bool", multi: false }
  IdentityAgent: { parser: "identity_agent", multi: false }
  IdentityFile: { parser: "client_path_or_none", multi: true }
  IdentityFile2: { parser: "client_path_or_none", multi: true, deprecatedIn: "9.6" }
  IgnoreUnknown: { parser: "pattern_list", multi: false }
  Include: { parser: "path_list", multi: true }
  IPQoS: { parser: "ip_qos", multi: false }
  KbdInteractiveAuthentication: { parser: "client_bool", multi: false }
  KbdInteractiveDevices: { parser: "token", multi: false }
  KeepAlive: { parser: "tcp_keep_alive", multi: false, deprecatedIn: "9.6" }
  KexAlgorithms: { parser: "alg_kex", multi: false }
  KnownHostsCommand: { parser: "string_or_none", multi: false }
  LocalCommand: { parser: "string_or_none", multi: false }
  LocalForward: { parser: "local_forward", multi: true }
  LogLevel: { parser: "log_level", multi: false }
  LogVerbose: { parser: "pattern_list", multi: false }
  MACs: { parser: "alg_mac", multi: false }
  NoHostAuthenticationForLocalhost: { parser: "client_bool", multi: false }
  NumberOfPasswordPrompts: { parser: "uint", multi: false }
  ObscureKeystrokeTiming: { parser: "obscure_keystroke_timing", multi: false }
  PasswordAuthentication: { parser: "client_bool", multi: false }
  PermitLocalCommand: { parser: "client_bool", multi: false }
  PermitRemoteOpen: { parser: "permit_open", multi: true }
  PKCS11Provider: { parser: "client_path_or_none", multi: false }
  Port: { parser: "port", multi: false }
  PreferredAuthentications: { parser: "preferred_auth", multi: false }
  ProxyCommand: { parser: "string_or_none", multi: false }
  ProxyJump: { parser: "proxy_jump", multi: false }
  ProxyUseFdpass: { parser: "client_bool", multi: false }
  PubkeyAcceptedAlgorithms: { parser: "alg_key_sig", multi: false }
  PubkeyAcceptedKeyTypes: { parser: "alg_key_sig", multi: false, deprecatedIn: "9.6" }
  PubkeyAuthentication: { parser: "pubkey_auth", multi: false }
  RefuseConnection: { parser: "quoted_string", multi: false, since: "10.2" }
  RekeyLimit: { parser: "rekey_limit", multi: false }
  RemoteCommand: { parser: "string_or_none", multi: false }
  RemoteForward: { parser: "remote_forward", multi: true }
  RequestTTY: { parser: "request_tty", multi: false }
  RequiredRSASize: { parser: "rsa_size", multi: false }
  RevokedHostKeys: { parser: "client_path_or_none", multi: false }
  SecurityKeyProvider: { parser: "string_or_none", multi: false }
  SendEnv: { parser: "env_pattern_list", multi: true }
  ServerAliveCountMax: { parser: "uint", multi: false }
  ServerAliveInterval: { parser: "uint", multi: false }
  SessionType: { parser: "session_type", multi: false }
  SetEnv: { parser: "set_env", multi: true }
  SkeyAuthentication: { parser: "client_bool", multi: false, deprecatedIn: "9.6" }
  SmartcardDevice: { parser: "client_path_or_none", multi: false, deprecatedIn: "9.6" }
  StdinNull: { parser: "client_bool", multi: false }
  StreamLocalBindMask: { parser: "octal_mode", multi: false }
  StreamLocalBindUnlink: { parser: "client_bool", multi: false }
  StrictHostKeyChecking: { parser: "strict_host_key_checking", multi: false }
  SyslogFacility: { parser: "syslog_facility", multi: false }
  Tag: { parser: "token", multi: false }
  TCPKeepAlive: { parser: "tcp_keep_alive", multi: false }
  TISAuthentication: { parser: "client_bool", multi: false, deprecatedIn: "9.6" }
  Tunnel: { parser: "client_tunnel", multi: false }
  TunnelDevice: { parser: "tunnel_device", multi: false }
  UpdateHostKeys: { parser: "yes_no_ask", multi: false }
  User: { parser: "token", multi: false }
  UserKnownHostsFile: { parser: "path_list", multi: false }
  VerifyHostKeyDNS: { parser: "yes_no_ask", multi: false }
  VersionAddendum: { parser: "string_or_none", multi: false, since: "10.0" }
  VisualHostKey: { parser: "client_bool", multi: false }
  WarnWeakCrypto: { parser: "warn_weak_crypto", multi: false, since: "10.2" }
  XAuthLocation: { parser: "path", multi: false }
}

const MATCH_CRITERIA = {
  all: { takesArg: false }
  canonical: { takesArg: false }
  command: { takesArg: true, since: "10.0", allowEmpty: true }
  exec: { takesArg: true }
  final: { takesArg: false }
  host: { takesArg: true }
  localnetwork: { takesArg: true }
  localuser: { takesArg: true }
  originalhost: { takesArg: true }
  sessiontype: { takesArg: true, since: "10.0" }
  tagged: { takesArg: true, allowEmpty: true }
  user: { takesArg: true }
  version: { takesArg: true, since: "10.0" }
}

const ENUMS = {
  address_family: [ "any" "inet" "inet6" ]
  canonicalize_hostname: [ "yes" "no" "true" "false" "always" ]
  client_bool: [ "yes" "no" "true" "false" ]
  client_compression: [ "yes" "no" ]
  client_tunnel: [ "yes" "no" "true" "false" "point-to-point" "ethernet" ]
  control_master: [ "yes" "no" "true" "false" "auto" "ask" "autoask" ]
  fingerprint_hash: [ "md5" "sha256" ]
  log_level: [ "QUIET" "FATAL" "ERROR" "INFO" "VERBOSE" "DEBUG" "DEBUG1" "DEBUG2" "DEBUG3" ]
  preferred_auth: [
    "gssapi-with-mic"
    "hostbased"
    "publickey"
    "keyboard-interactive"
    "password"
  ]
  pubkey_auth: [ "yes" "no" "true" "false" "unbound" "host-bound" ]
  request_tty: [ "yes" "no" "true" "false" "force" "auto" ]
  session_type: [ "none" "subsystem" "default" ]
  strict_host_key_checking: [ "yes" "no" "true" "false" "ask" "off" "accept-new" ]
  syslog_facility: [ "DAEMON" "USER" "AUTH" "LOCAL0" "LOCAL1" "LOCAL2" "LOCAL3" "LOCAL4" "LOCAL5" "LOCAL6" "LOCAL7" ]
  tcp_keep_alive: [ "yes" "no" "true" "false" "transport" "all" ]
  warn_weak_crypto: [ "yes" "no" "true" "false" "no-pq-kex" ]
  yes_no_ask: [ "yes" "no" "true" "false" "ask" ]
  yes_no_ask_confirm: [ "yes" "no" "true" "false" "ask" "confirm" ]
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
  add_keys_to_agent: "yes"
  address_family: "any"
  alg_cipher: "chacha20-poly1305@openssh.com"
  alg_kex: "curve25519-sha256"
  alg_key_sig: "ssh-ed25519"
  alg_mac: "hmac-sha2-256-etm@openssh.com"
  alg_sig: "ssh-ed25519"
  canonical_cnames: "*.a.example.com:*.b.example.com"
  canonicalize_hostname: "no"
  channel_timeout: "session=5m"
  client_bool: "yes"
  client_compression: "no"
  client_path_or_none: "~/.ssh/id_ed25519"
  client_tunnel: "no"
  connect_timeout: "10"
  control_master: "auto"
  control_persist: "10m"
  duration_or_int: "60"
  dynamic_forward: "127.0.0.1:1080"
  env_pattern_list: "LANG"
  escape_char: "~"
  fingerprint_hash: "sha256"
  forward_agent: "no"
  identity_agent: "none"
  ip_qos: "lowdelay throughput"
  local_forward: "127.0.0.1:8080 127.0.0.1:80"
  log_level: "INFO"
  obscure_keystroke_timing: "yes"
  octal_mode: "0177"
  path: "/bin/true"
  path_list: "~/.ssh/known_hosts"
  pattern_list: "example.com"
  permit_open: "any"
  port: "22"
  preferred_auth: "publickey,password"
  proxy_jump: "none"
  pubkey_auth: "yes"
  quoted_string: "deprecated"
  rekey_limit: "default none"
  remote_forward: "127.0.0.1:8080 127.0.0.1:80"
  request_tty: "auto"
  rsa_size: "2048"
  session_type: "default"
  set_env: "FOO=bar"
  strict_host_key_checking: "accept-new"
  string_or_none: "none"
  syslog_facility: "USER"
  tcp_keep_alive: "yes"
  token: "example"
  token_or_none: "none"
  tunnel_device: "any:any"
  uint: "10"
  warn_weak_crypto: "yes"
  yes_no_ask: "yes"
}

const VERSIONS = [ "9.6" "9.8" "9.9" "10.0" "10.2" "10.6" ]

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
          let dep_in = ($spec | get --optional deprecatedIn)
          let base_entry = {
            parser: $spec.parser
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
          let base_entry = { takesArg: $cspec.takesArg }
          let allow_empty = ($cspec | get --optional allowEmpty | default false)
          let entry = if $allow_empty {
            $base_entry | insert allowEmpty true
          } else {
            $base_entry
          }
          $acc | insert $cname $entry
        }
      }
  )

  {
    version: $version
    directives: $directives
    matchCriteria: $match_criteria
    algorithms: (algorithms-for-version $version $live_ssh)
    enums: $ENUMS
  }
}

def parse-readconf-c [readconf_path: path]: nothing -> record {
  let src = (open --raw $readconf_path | decode utf-8)
  let blocks = ($src | parse --regex '(?s)keywords\[\]\s*=\s*\{(?<body>.*?)\{\s*NULL\s*,')
  if ($blocks | is-empty) {
    error make { msg: $"Could not locate `keywords[]` table in ($readconf_path)" }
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
    | parse --regex '\{\s*"(?<kw>[^"]+)"\s*,\s*(?<opcode>o\w+)\s*\}'
    | where {|r| $r.opcode not-in [ "oBadOption" "oUnsupported" "oDeprecated" "oIgnore" "oHost" "oMatch" ] }
  )

  let unsorted = (
    $rows | reduce --fold {} {|r, acc|
      let canon = ($canonical_by_lower | get --optional ($r.kw | str lowercase) | default $r.kw)
      let base = ($BASE_DIRECTIVES | get --optional $canon | default { parser: "string_or_none", multi: false })
      let dep_in = ($base | get --optional deprecatedIn)
      let entry = {
        parser: $base.parser
        multi: $base.multi
      }
      let entry = if $dep_in != null { $entry | insert deprecated true } else { $entry }
      $acc | upsert $canon $entry
    }
  )

  $unsorted | columns | sort | reduce --fold {} {|k, acc| $acc | insert $k ($unsorted | get $k) }
}

def verify-live [schema_path: path, ssh_bin: string = "ssh"]: nothing -> nothing {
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
    let cfg = ($tmp | path join "ssh_config")
    mut found = []
    for item in ($schema.directives | items {|name, spec| { name: $name, spec: $spec } }) {
      let val = if $item.name == "Include" {
        "/nonexistent/typed-openssh-probe/*.conf"
      } else if $item.name == "ForkAfterAuthentication" {
        "no"
      } else {
        $SAMPLE_VALUES | get $item.spec.parser
      }
      let content = if $item.name in [ "RefuseConnection" "CanonicalizePermittedCNAMEs" ] {
        $"Host __never_match__\n  ($item.name) ($val)\n"
      } else {
        $"($item.name) ($val)\n"
      }
      $content | save --force $cfg
      let proc = (^$ssh_bin -G -F $cfg testhost | complete)

      if ($proc.stderr | str contains "Bad configuration option") {
        $found ++= [ $"Directive ($item.name) rejected as unknown by live ssh" ]
      } else if $proc.exit_code != 0 {
        $found ++= [ $"Directive ($item.name) failed live ssh -G -F with sample `($val)`: ($proc.stderr | str trim)" ]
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
  print $"Verified ($total_directives) client directives and ($total_algs) algorithms against live ssh."
}

# Generate versioned OpenSSH client (`ssh_config`) schemas for typed-openssh.nix.
def main [
  --readconf: path            # Path to OpenSSH readconf.c
  --version: string = "10.6"  # Version label when using --readconf
  --output: path              # Output path when using --readconf
  --ssh: string = "ssh"       # Path to ssh binary for `ssh -Q` and `--verify-live`
  --verify-live               # Verify client-10.6.json against live `ssh -G -F`
]: nothing -> nothing {
  let schema_dir = $env.FILE_PWD

  if $readconf != null {
    let base = (build-schema $version $ssh)
    let schema = ($base | upsert directives (parse-readconf-c $readconf))
    let out_path = ($output | default ($schema_dir | path join $"client-($version).json"))
    (($schema | to json --indent 2) + "\n") | save --force $out_path
    print $"Wrote ($out_path) \(($schema.directives | columns | length) directives\)"
    return
  }

  for ver in $VERSIONS {
    let schema = (build-schema $ver $ssh)
    let out_path = ($schema_dir | path join $"client-($ver).json")
    (($schema | to json --indent 2) + "\n") | save --force $out_path
    print $"Wrote ($out_path | path basename) \(($schema.directives | columns | length) directives, ($schema.matchCriteria | columns | length) match criteria\)"
  }

  if $verify_live {
    verify-live ($schema_dir | path join "client-10.6.json") $ssh
  }
}
