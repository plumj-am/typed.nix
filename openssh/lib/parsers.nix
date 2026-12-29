# Eval-time validators for every OpenSSH sshd_config parser category.
#
# Each validator returns:
#   {
#     check = string -> null | errorMessage;
#     warn  = string -> null | warningMessage;
#   }
#
# tests/eval.nix asserts that `schema.missing == []` across every supported version.
{ lib, schema }:
let
  str = import ./strings.nix { inherit lib; };
  inherit (builtins)
    elem
    elemAt
    filter
    head
    length
    match
    tail
    ;
  inherit (lib)
    hasInfix
    hasPrefix
    removePrefix
    toLower
    toUpper
    ;
  inherit (str)
    didYouMean
    intBetween
    isCIDR
    isHostname
    isIPv4
    isIPv6
    isPort
    isScaledSize
    matches
    oneOf
    parseDuration
    splitOn
    toInt
    words
    ;

  firstError =
    errs:
    let
      bad = filter (e: e != null) errs;
    in
    if bad == [ ] then null else head bad;

  each = f: xs: firstError (map f xs);

  mk =
    {
      check,
      warn ? _: null,
    }:
    {
      inherit check warn;
    };

  enumCI =
    values: s:
    let
      low = toLower s;
      lows = map toLower values;
    in
    if elem low lows then null else "expected one of ${oneOf values}${didYouMean values s}";

  isBoolStr =
    s:
    elem (toLower s) [
      "yes"
      "no"
    ];

  # Validate an algorithm list directive (Ciphers, MACs, KexAlgorithms, etc.).
  # Supports OpenSSH's leading '+', '-', '^' modifiers.
  # When prefixed with '-', OpenSSH allows wildcard patterns (e.g. '-*cbc').
  checkAlgorithmList =
    kind: allowed: s:
    let
      hasMod = hasPrefix "+" s || hasPrefix "-" s || hasPrefix "^" s;
      isMinus = hasPrefix "-" s;
      body = if hasMod then lib.substring 1 (builtins.stringLength s - 1) s else s;
      items = lib.splitString "," body;
      checkItem =
        alg:
        if alg == "" then
          "empty algorithm name in list"
        else if isMinus && (hasInfix "*" alg || hasInfix "?" alg) then
          null
        else if elem alg allowed then
          null
        else
          "unknown ${kind} `${alg}`${didYouMean allowed alg}";
    in
    if body == "" then "expected at least one ${kind}" else each checkItem items;

  # Validate a single ListenAddress value:
  #   host | host:port | [ipv6] | [ipv6]:port [rdomain <name>]
  checkListenAddress =
    s:
    let
      ws = words s;
      n = length ws;
      addrPart = elemAt ws 0;
      rdomainOk =
        n == 1 || (n == 3 && toLower (elemAt ws 1) == "rdomain" && matches "[A-Za-z0-9._-]+" (elemAt ws 2));
      bracketMatch = match "\\[([0-9a-fA-F:.%A-Za-z0-9_-]+)](:([0-9]+))?" addrPart;
      hostPortMatch = match "([^:]+):([0-9]+)" addrPart;
      validHost = h: h == "*" || isIPv4 h || isHostname h;
      addrErr =
        if bracketMatch != null then
          let
            ip = elemAt bracketMatch 0;
            port = elemAt bracketMatch 2;
          in
          if !isIPv6 ip then
            "invalid IPv6 address `${ip}`"
          else if port != null && !isPort port then
            "invalid port `${port}` (expected 1..65535)"
          else
            null
        else if isIPv6 addrPart then
          null
        else if hostPortMatch != null then
          let
            host = elemAt hostPortMatch 0;
            port = elemAt hostPortMatch 1;
          in
          if !validHost host then
            "invalid listen host `${host}`"
          else if !isPort port then
            "invalid port `${port}` (expected 1..65535)"
          else
            null
        else if validHost addrPart then
          null
        else
          "expected an IPv4/IPv6 address or hostname, optionally with :port (e.g. `0.0.0.0`, `[::]:2222`)";
    in
    if ws == [ ] then
      "must not be empty"
    else if !rdomainOk then
      "unexpected trailing tokens (only optional `rdomain <name>` is allowed)"
    else
      addrErr;

  # Validate MaxStartups: `start` or `start:rate:full`.
  checkMaxStartups =
    s:
    let
      parts = lib.splitString ":" s;
      n = length parts;
    in
    if n == 1 then
      intBetween 0 2147483647 (elemAt parts 0)
    else if n == 3 then
      let
        start = toInt (elemAt parts 0);
        rate = toInt (elemAt parts 1);
        full = toInt (elemAt parts 2);
      in
      if start == null || rate == null || full == null then
        "expected `start:rate:full` with unsigned integers (e.g. `10:30:100`)"
      else if rate < 1 || rate > 100 then
        "drop rate `${elemAt parts 1}` must be between 1 and 100"
      else if full < start then
        "full threshold (${toString full}) must be >= start (${toString start})"
      else
        null
    else
      "expected `start` or `start:rate:full` (e.g. `10:30:100`)";

  # Validate PerSourceNetBlockSize: `ipv4` or `ipv4:ipv6`.
  checkNetBlockSize =
    s:
    let
      parts = lib.splitString ":" s;
      n = length parts;
    in
    if n == 1 then
      intBetween 0 32 (elemAt parts 0)
    else if n == 2 then
      firstError [
        (intBetween 0 32 (elemAt parts 0))
        (intBetween 0 128 (elemAt parts 1))
      ]
    else
      "expected `ipv4` (0..32) or `ipv4:ipv6` (0..32:0..128), e.g. `32:128`";

  # Validate PerSourcePenalties: `no`, `yes`, or space-separated `key:val`.
  checkPerSourcePenalties =
    s:
    let
      ws = words s;
      validKeys = schema.enums.penalty_keys;
      overflowVals = schema.enums.penalty_overflow;
      checkToken =
        tok:
        let
          m = match "([a-z0-9-]+):(.*)" (toLower tok);
        in
        if m == null then
          "expected `key:value` (e.g. `crash:90s authfail:5s`), got `${tok}`"
        else
          let
            k = elemAt m 0;
            v = elemAt m 1;
          in
          if !elem k validKeys then
            "unknown penalty key `${k}`${didYouMean validKeys k}"
          else if k == "overflow" || k == "overflow6" then
            enumCI overflowVals v
          else if k == "max-sources4" || k == "max-sources6" then
            intBetween 1 2147483647 v
          else
            (parseDuration v).error;
    in
    if ws == [ ] then
      "must not be empty"
    else if length ws == 1 && isBoolStr (head ws) then
      null
    else
      each checkToken ws;

  # Validate ChannelTimeout: `none` or space-separated `type=interval`.
  # OpenSSH accepts any type pattern at parse time, so unknown types warn
  # while malformed pairs or invalid durations are errors.
  checkChannelTimeout =
    s:
    let
      ws = words s;
      checkItem =
        tok:
        let
          m = match "([^=]+)=([^=]+)" tok;
        in
        if m == null then
          "expected `channel-type=duration` (e.g. `session=5m`), got `${tok}`"
        else
          (parseDuration (elemAt m 1)).error;
    in
    if ws == [ ] then
      "must not be empty"
    else if length ws == 1 && toLower (head ws) == "none" then
      null
    else
      each checkItem ws;

  warnChannelTimeout =
    s:
    let
      ws = words s;
      validTypes = schema.enums.channel_types;
      checkItem =
        tok:
        let
          m = match "([^=]+)=([^=]+)" tok;
        in
        if m == null then
          null
        else
          let
            ctype = elemAt m 0;
            hasWild = hasInfix "*" ctype || hasInfix "?" ctype;
          in
          if !hasWild && !elem ctype validTypes then
            "unknown channel type `${ctype}`${didYouMean validTypes ctype}"
          else
            null;
    in
    if ws == [ ] || (length ws == 1 && toLower (head ws) == "none") then null else each checkItem ws;

  # Validate AuthenticationMethods: `any` or space-separated comma-chains of methods.
  validAuthMethodNames = [
    "publickey"
    "password"
    "keyboard-interactive"
    "hostbased"
    "gssapi-with-mic"
    "none"
  ];
  checkAuthMethods =
    s:
    let
      ws = words s;
      checkOne =
        method:
        let
          base = elemAt (lib.splitString ":" method) 0;
        in
        if elem base validAuthMethodNames then
          null
        else
          "unknown authentication method `${method}`${didYouMean validAuthMethodNames base}";
      checkChain =
        chain:
        let
          parts = lib.splitString "," chain;
        in
        if elem "" parts then "empty method in chain `${chain}`" else each checkOne parts;
    in
    if ws == [ ] then
      "must not be empty"
    else if length ws == 1 && toLower (head ws) == "any" then
      null
    else
      each checkChain ws;

  # Validate PermitOpen / PermitListen: `any`, `none`, or space-separated host:port / port.
  checkPermitOpen =
    s:
    let
      ws = words s;
      checkSpec =
        spec:
        let
          bracket = match "\\[([0-9a-fA-F:.%A-Za-z0-9_-]+)]:(\\*|[0-9]+)" spec;
          hostPort = match "([^:]+):(\\*|[0-9]+)" spec;
          checkPortOrStar = p: if p == "*" || isPort p then null else "invalid port `${p}`";
        in
        if bracket != null then
          if !isIPv6 (elemAt bracket 0) then
            "invalid IPv6 address `${elemAt bracket 0}`"
          else
            checkPortOrStar (elemAt bracket 1)
        else if hostPort != null then
          let
            h = elemAt hostPort 0;
          in
          if h != "*" && !isIPv4 h && !isHostname h then
            "invalid host `${h}`"
          else
            checkPortOrStar (elemAt hostPort 1)
        else if isPort spec || spec == "*" then
          null
        else
          "expected `host:port`, `[ipv6]:port`, or `port`, got `${spec}`";
    in
    if ws == [ ] then
      "must not be empty"
    else if
      length ws == 1
      && elem (toLower (head ws)) [
        "any"
        "none"
      ]
    then
      null
    else
      each checkSpec ws;

  # Validate RekeyLimit: `default` or scaled size, optionally followed by `none` or duration.
  checkRekeyLimit =
    s:
    let
      ws = words s;
      n = length ws;
      sizeOk =
        v:
        if toLower v == "default" || isScaledSize v then
          null
        else
          "expected `default` or a byte size (e.g. `512M`, `1G`), got `${v}`";
      timeOk = v: if toLower v == "none" then null else (parseDuration v).error;
    in
    if n == 1 then
      sizeOk (elemAt ws 0)
    else if n == 2 then
      firstError [
        (sizeOk (elemAt ws 0))
        (timeOk (elemAt ws 1))
      ]
    else
      "expected `<size>` or `<size> <time>` (e.g. `default none` or `1G 1h`)";

  # Validate IPQoS: 1 or 2 QoS tokens or integer 0..255.
  checkIpQos =
    s:
    let
      ws = words s;
      n = length ws;
      valid = schema.enums.ip_qos;
      checkOne = tok: if toInt tok != null then intBetween 0 255 tok else enumCI valid tok;
    in
    if n < 1 || n > 2 then
      "expected 1 or 2 QoS values (interactive [non-interactive])"
    else
      each checkOne ws;

  # Validate Subsystem: `<name> <command> [args...]`.
  checkSubsystem =
    s:
    let
      ws = words s;
    in
    if length ws < 2 then
      "expected `<name> <command> [args...]` (e.g. `sftp internal-sftp`)"
    else if !matches "[A-Za-z0-9._@-]+" (elemAt ws 0) then
      "invalid subsystem name `${elemAt ws 0}`"
    else
      let
        cmd = elemAt ws 1;
      in
      if cmd == "internal-sftp" || hasPrefix "/" cmd then
        null
      else
        "subsystem command must be `internal-sftp` or an absolute path, got `${cmd}`";

  # Validate PubkeyAuthOptions: `none` or space-separated options.
  checkPubkeyAuthOptions =
    s:
    let
      ws = words s;
      valid = schema.enums.pubkey_auth_options;
      checkTok =
        tok:
        let
          low = toLower tok;
          m = match "max-pk-ok:([0-9]+)" low;
        in
        if elem low valid then
          null
        else if m != null then
          intBetween 1 2147483647 (elemAt m 0)
        else
          "unknown PubkeyAuthOptions token `${tok}` (expected ${oneOf valid}, or `max-pk-ok:<n>`)";
    in
    if ws == [ ] then "must not be empty" else each checkTok ws;

  # Validate PerSourcePenaltyExemptList: `none` or comma-separated CIDR/IP entries.
  checkCidrListOrNone =
    s:
    let
      items = lib.splitString "," s;
      checkOne =
        item:
        if isCIDR item || isIPv4 item || isIPv6 item then
          null
        else
          "expected an IP address or CIDR block (e.g. `127.0.0.1/32`, `::1/128`), got `${item}`";
    in
    if toLower s == "none" then null else each checkOne items;
  unquote =
    s:
    if hasPrefix "\"" s && lib.hasSuffix "\"" s && builtins.stringLength s >= 2 then
      builtins.substring 1 (builtins.stringLength s - 2) s
    else
      s;

  isClientBoolStr =
    s:
    elem (toLower s) [
      "yes"
      "no"
      "true"
      "false"
    ];

  # Validate [bind_address:]port or socket path for LocalForward/RemoteForward/DynamicForward.
  checkBindSpec =
    s:
    let
      u = unquote s;
      bracket = match "\\[([0-9a-fA-F:.%A-Za-z0-9_-]+)]:([0-9]+)" u;
      hostPort = match "([^:]+):([0-9]+)" u;
      colonPort = match ":([0-9]+)" u;
      validBindHost = h: h == "*" || isIPv4 h || isHostname h;
    in
    if hasPrefix "/" u || hasPrefix "~/" u || hasPrefix "%" u then
      null
    else if isPort u then
      null
    else if colonPort != null then
      if isPort (elemAt colonPort 0) then null else "invalid port `${elemAt colonPort 0}`"
    else if bracket != null then
      if !isIPv6 (elemAt bracket 0) then
        "invalid IPv6 bind address `${elemAt bracket 0}`"
      else if !isPort (elemAt bracket 1) then
        "invalid port `${elemAt bracket 1}`"
      else
        null
    else if hostPort != null then
      if !validBindHost (elemAt hostPort 0) then
        "invalid bind address `${elemAt hostPort 0}`"
      else if !isPort (elemAt hostPort 1) then
        "invalid port `${elemAt hostPort 1}`"
      else
        null
    else
      "expected `[bind_address:]port` or socket path, got `${u}`";

  checkTargetSpec =
    s:
    let
      u = unquote s;
      bracket = match "\\[([0-9a-fA-F:.%A-Za-z0-9_-]+)]:([0-9]+)" u;
      hostPort = match "([^:]+):([0-9]+)" u;
    in
    if hasPrefix "/" u || hasPrefix "~/" u || hasPrefix "%" u then
      null
    else if bracket != null then
      if !isIPv6 (elemAt bracket 0) then
        "invalid IPv6 host `${elemAt bracket 0}`"
      else if !isPort (elemAt bracket 1) then
        "invalid port `${elemAt bracket 1}`"
      else
        null
    else if hostPort != null then
      if !isIPv4 (elemAt hostPort 0) && !isHostname (elemAt hostPort 0) then
        "invalid target host `${elemAt hostPort 0}`"
      else if !isPort (elemAt hostPort 1) then
        "invalid port `${elemAt hostPort 1}`"
      else
        null
    else
      "expected `host:port`, `[ipv6]:port`, or socket path, got `${u}`";

  checkLocalForward =
    s:
    let
      ws = words s;
    in
    if length ws != 2 then
      "expected `<[bind_address:]port|local_socket> <host:hostport|remote_socket>`"
    else
      firstError [
        (checkBindSpec (elemAt ws 0))
        (checkTargetSpec (elemAt ws 1))
      ];

  checkRemoteForward =
    s:
    let
      ws = words s;
    in
    if length ws == 1 then
      checkBindSpec (elemAt ws 0)
    else if length ws == 2 then
      firstError [
        (checkBindSpec (elemAt ws 0))
        (checkTargetSpec (elemAt ws 1))
      ]
    else
      "expected `<[bind_address:]port|remote_socket> [host:hostport|local_socket]`";

  checkDynamicForward =
    s:
    let
      ws = words s;
    in
    if length ws != 1 then
      "expected `[bind_address:]port`"
    else
      let
        tok = elemAt ws 0;
      in
      if hasPrefix "/" tok then "DynamicForward does not accept a socket path" else checkBindSpec tok;

  checkAddKeysToAgent =
    s:
    let
      ws = words s;
      n = length ws;
      valid = schema.enums.yes_no_ask_confirm;
    in
    if n == 1 then
      let
        t = head ws;
      in
      if elem (toLower t) valid || (parseDuration t).error == null then
        null
      else
        "expected one of ${oneOf valid} or a duration (e.g. `1h`), got `${t}`"
    else if n == 2 && toLower (elemAt ws 0) == "confirm" then
      (parseDuration (elemAt ws 1)).error
    else
      "expected `yes`, `no`, `ask`, `confirm`, `<duration>`, or `confirm <duration>`";

  checkControlPersist =
    s:
    if isClientBoolStr s || (parseDuration s).error == null then
      null
    else
      "expected `yes`, `no`, or a duration (e.g. `10m`, `60m`, `1h`)";

  checkForwardAgent =
    s:
    let
      u = unquote s;
    in
    if
      isClientBoolStr u
      || hasPrefix "/" u
      || hasPrefix "~" u
      || hasPrefix "%" u
      || hasPrefix "$" u
      || u == "SSH_AUTH_SOCK"
    then
      null
    else
      "expected `yes`, `no`, `SSH_AUTH_SOCK`, `$ENV_VAR`, or a socket path";

  checkIdentityAgent =
    s:
    let
      u = unquote s;
    in
    if
      toLower u == "none"
      || u == "SSH_AUTH_SOCK"
      || hasPrefix "/" u
      || hasPrefix "~" u
      || hasPrefix "%" u
      || hasPrefix "$" u
    then
      null
    else
      "expected `none`, `SSH_AUTH_SOCK`, `$ENV_VAR`, or a socket path";

  checkObscureKeystrokeTiming =
    s:
    let
      low = toLower s;
      m = match "interval:([0-9]+)" low;
    in
    if isClientBoolStr s then
      null
    else if m != null then
      intBetween 1 1000 (elemAt m 0)
    else
      "expected `yes`, `no`, or `interval:<1..1000>`";

  checkEscapeChar =
    s:
    if s == "none" || builtins.stringLength s == 1 then
      null
    else if builtins.stringLength s == 2 && hasPrefix "^" s then
      null
    else
      "expected `none`, a single character (e.g. `~`), or `^<char>`";

  checkTunnelDevice =
    s:
    let
      parts = lib.splitString ":" s;
      okPart = p: p == "any" || intBetween 0 2147483647 p == null;
    in
    if length parts == 1 && okPart (elemAt parts 0) then
      null
    else if length parts == 2 && okPart (elemAt parts 0) && okPart (elemAt parts 1) then
      null
    else
      "expected `local_tun[:remote_tun]` where each is `any` or an integer";

  checkPreferredAuth =
    s:
    let
      items = lib.splitString "," s;
      valid = schema.enums.preferred_auth;
    in
    if s == "" then "must not be empty" else each (enumCI valid) items;

  checkProxyJump =
    s:
    let
      items = lib.splitString "," s;
      checkHop =
        hop:
        if hop == "" then
          "empty ProxyJump hop"
        else if hasInfix " " hop || hasInfix "\t" hop then
          "whitespace not allowed in ProxyJump hop `${hop}`"
        else
          let
            # Strip optional ssh:// prefix and user@ prefix.
            noProto = if hasPrefix "ssh://" hop then removePrefix "ssh://" hop else hop;
            atParts = lib.splitString "@" noProto;
            hostPort = if length atParts > 1 then lib.last atParts else noProto;
            bracket = match "\\[([0-9a-fA-F:.%A-Za-z0-9_-]+)](:([0-9]+))?" hostPort;
            hp = match "([^:]+):([0-9]+)" hostPort;
          in
          if bracket != null then
            if elemAt bracket 2 != null && !isPort (elemAt bracket 2) then
              "invalid port `${elemAt bracket 2}` in ProxyJump hop `${hop}`"
            else
              null
          else if hp != null then
            if !isPort (elemAt hp 1) then "invalid port `${elemAt hp 1}` in ProxyJump hop `${hop}`" else null
          else if hostPort == "" then
            "missing hostname in ProxyJump hop `${hop}`"
          else
            null;
    in
    if toLower s == "none" then null else each checkHop items;

  checkCanonicalCnames =
    s:
    let
      ws = words s;
      checkRule =
        r:
        let
          parts = lib.splitString ":" r;
        in
        if length parts != 2 || elemAt parts 0 == "" || elemAt parts 1 == "" then
          "expected `source_domain_list:target_domain_list`, got `${r}`"
        else
          null;
    in
    if ws == [ ] then
      "must not be empty"
    else if length ws == 1 && toLower (head ws) == "none" then
      null
    else
      each checkRule ws;
in
{
  bool = mk {
    check = s: if isBoolStr s then null else "expected `yes` or `no`";
  };

  port = mk {
    check = intBetween 1 65535;
  };

  uint = mk {
    check = intBetween 0 2147483647;
  };

  rsa_size = mk {
    check = intBetween 0 16384;
    warn =
      s:
      let
        n = toInt s;
      in
      if n != null && n > 0 && n < 1024 then
        "RequiredRSASize ${s} is below OpenSSH's 1024-bit minimum; consider >= 2048"
      else
        null;
  };

  duration_or_int = mk {
    check = s: (parseDuration s).error;
  };

  duration_or_none = mk {
    check = s: if toLower s == "none" then null else (parseDuration s).error;
  };

  address_family = mk {
    check = enumCI schema.enums.address_family;
  };

  agent_socket_path = mk {
    check =
      s:
      if toLower s == "none" || hasPrefix "/" s || hasPrefix "user:" s then
        null
      else
        "expected `none`, `user:<path>`, or an absolute path";
  };

  alg_cipher = mk {
    check = checkAlgorithmList "cipher" schema.algorithms.ciphers;
  };

  alg_mac = mk {
    check = checkAlgorithmList "MAC" schema.algorithms.macs;
  };

  alg_kex = mk {
    check = checkAlgorithmList "KEX algorithm" schema.algorithms.kex;
  };

  alg_key_sig = mk {
    check = checkAlgorithmList "key/signature algorithm" schema.algorithms.keySig;
  };

  alg_sig = mk {
    check = checkAlgorithmList "CA signature algorithm" schema.algorithms.sig;
  };

  auth_methods = mk {
    check = checkAuthMethods;
  };

  authorized_keys_file = mk {
    check =
      s:
      let
        ws = words s;
      in
      if ws == [ ] then "must not be empty" else null;
  };

  channel_timeout = mk {
    check = checkChannelTimeout;
    warn = warnChannelTimeout;
  };

  cidr_list_or_none = mk {
    check = checkCidrListOrNone;
  };

  command_or_none = mk {
    check =
      s:
      if toLower s == "none" then
        null
      else if hasPrefix "/" s then
        null
      else
        "expected `none` or an absolute path to an executable";
  };

  compression = mk {
    check = enumCI schema.enums.compression;
  };

  env_pattern_list = mk {
    check =
      s:
      let
        ws = words s;
        ok = t: matches "[A-Za-z0-9_*?-]+" t;
      in
      if ws == [ ] then
        "must not be empty"
      else
        each (t: if ok t then null else "invalid environment variable pattern `${t}`") ws;
  };

  fingerprint_hash = mk {
    check = enumCI schema.enums.fingerprint_hash;
  };

  forwarding_mode = mk {
    check = enumCI schema.enums.forwarding_mode;
  };

  gateway_ports = mk {
    check = enumCI schema.enums.gateway_ports;
  };

  ignore_rhosts = mk {
    check = enumCI schema.enums.ignore_rhosts;
  };

  ip_qos = mk {
    check = checkIpQos;
  };

  listen_address = mk {
    check = checkListenAddress;
  };

  log_level = mk {
    check = enumCI schema.enums.log_level;
  };

  max_startups = mk {
    check = checkMaxStartups;
  };

  octal_mode = mk {
    check =
      s: if matches "0?[0-7]{3,4}" s then null else "expected an octal umask mode (e.g. `0177`, `0022`)";
  };

  path = mk {
    check =
      s:
      let
        u = unquote s;
      in
      if hasPrefix "/" u then null else "expected an absolute path starting with `/`";
  };

  path_list = mk {
    check = s: if words s == [ ] then "must not be empty" else null;
  };

  path_or_none = mk {
    check =
      s:
      let
        u = unquote s;
      in
      if toLower u == "none" || hasPrefix "/" u || hasPrefix "%" u then
        null
      else
        "expected `none` or an absolute path starting with `/`";
  };

  pattern_list = mk {
    check = s: if words s == [ ] then "must not be empty" else null;
  };

  per_source_max_startups = mk {
    check = s: if toLower s == "none" then null else intBetween 1 2147483647 s;
  };

  per_source_net_block_size = mk {
    check = checkNetBlockSize;
  };

  per_source_penalties = mk {
    check = checkPerSourcePenalties;
  };

  permit_open = mk {
    check = checkPermitOpen;
  };

  permit_root_login = mk {
    check = enumCI schema.enums.permit_root_login;
    warn =
      s:
      if toLower s == "without-password" then
        "`without-password` is a legacy alias for `prohibit-password`"
      else
        null;
  };

  permit_tunnel = mk {
    check = enumCI schema.enums.permit_tunnel;
  };

  permit_user_env = mk {
    check =
      s:
      if isBoolStr s then
        null
      else
        let
          items = lib.splitString "," s;
        in
        each (
          t: if t != "" && matches "[A-Za-z0-9_*?=-]+" t then null else "invalid environment pattern `${t}`"
        ) items;
  };

  pubkey_auth_options = mk {
    check = checkPubkeyAuthOptions;
  };

  rekey_limit = mk {
    check = checkRekeyLimit;
  };

  set_env = mk {
    check =
      s:
      let
        u = unquote s;
        isQuoted = hasPrefix "\"" s && lib.hasSuffix "\"" s && builtins.stringLength s >= 2;
        ws = words s;
      in
      if isQuoted then
        if matches "[A-Za-z_][A-Za-z0-9_]*=.*" u then null else "expected `NAME=VALUE`, got `${u}`"
      else if ws == [ ] then
        "must not be empty"
      else if length ws == 1 && toLower (head ws) == "none" then
        null
      else
        each (
          t: if matches "[A-Za-z_][A-Za-z0-9_]*=.*" t then null else "expected `NAME=VALUE`, got `${t}`"
        ) ws;
  };

  string_or_none = mk {
    check = s: if s == "" then "must not be empty" else null;
  };

  subsystem = mk {
    check = checkSubsystem;
  };

  syslog_facility = mk {
    check = enumCI schema.enums.syslog_facility;
  };

  token = mk {
    check =
      s:
      if s == "" || hasInfix " " s || hasInfix "\t" s then
        "expected a single token without whitespace"
      else
        null;
  };

  token_or_none = mk {
    check =
      s:
      if s == "" || hasInfix " " s || hasInfix "\t" s then
        "expected `none` or a single token without whitespace"
      else
        null;
  };

  user_or_none = mk {
    check =
      s:
      if toLower s == "none" || matches "[A-Za-z0-9_.-]+" s then
        null
      else
        "expected `none` or a valid username";
  };

  # --- Client (`ssh_config`) parsers ----------------------------------------

  add_keys_to_agent = mk {
    check = checkAddKeysToAgent;
  };

  canonical_cnames = mk {
    check = checkCanonicalCnames;
  };

  canonicalize_hostname = mk {
    check = enumCI schema.enums.canonicalize_hostname;
  };

  client_bool = mk {
    check = s: if isClientBoolStr s then null else "expected `yes` or `no`";
  };

  client_compression = mk {
    check = enumCI schema.enums.client_compression;
  };

  client_path_or_none = mk {
    check =
      s:
      let
        u = unquote s;
      in
      if u == "" then "must not be empty" else null;
  };

  client_tunnel = mk {
    check = enumCI schema.enums.client_tunnel;
  };

  connect_timeout = mk {
    check = s: if toLower s == "none" then null else intBetween 1 2147483647 s;
  };

  control_master = mk {
    check = enumCI schema.enums.control_master;
  };

  control_persist = mk {
    check = checkControlPersist;
  };

  dynamic_forward = mk {
    check = checkDynamicForward;
  };

  escape_char = mk {
    check = checkEscapeChar;
  };

  forward_agent = mk {
    check = checkForwardAgent;
  };

  identity_agent = mk {
    check = checkIdentityAgent;
  };

  local_forward = mk {
    check = checkLocalForward;
  };

  obscure_keystroke_timing = mk {
    check = checkObscureKeystrokeTiming;
  };

  preferred_auth = mk {
    check = checkPreferredAuth;
  };

  proxy_jump = mk {
    check = checkProxyJump;
  };

  pubkey_auth = mk {
    check = enumCI schema.enums.pubkey_auth;
  };

  quoted_string = mk {
    check = s: if unquote s == "" then "must not be empty" else null;
  };

  remote_forward = mk {
    check = checkRemoteForward;
  };

  request_tty = mk {
    check = enumCI schema.enums.request_tty;
  };

  session_type = mk {
    check = enumCI schema.enums.session_type;
  };

  strict_host_key_checking = mk {
    check = enumCI schema.enums.strict_host_key_checking;
  };

  tcp_keep_alive = mk {
    check = enumCI schema.enums.tcp_keep_alive;
  };

  tunnel_device = mk {
    check = checkTunnelDevice;
  };

  warn_weak_crypto = mk {
    check = enumCI schema.enums.warn_weak_crypto;
  };

  yes_no_ask = mk {
    check = enumCI schema.enums.yes_no_ask;
  };
}
