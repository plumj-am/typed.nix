# Value tokenizers, arity checks, and type validators for nginx directives.
{ lib }:
let
  str = import ../../lib/strings.nix { inherit lib; };

  inherit (builtins)
    elem
    elemAt
    filter
    foldl'
    length
    match
    stringLength
    substring
    ;
  inherit (lib)
    concatStringsSep
    hasPrefix
    toIntBase10
    toLower
    ;

  # --- Argument tokenizer (respects '...' and "..." quotes) -----------------
  # Also rejects unquoted `;`, `{`, `}` (directive/block smuggling) and
  # unclosed quotes.
  tokenizeArgs =
    s:
    let
      len = stringLength s;
      step =
        idx: st:
        if idx >= len || st.error != null then
          st
        else
          let
            ch = substring idx 1 s;
          in
          if st.quote != null then
            if st.escape then
              step (idx + 1) (
                st
                // {
                  cur = st.cur + ch;
                  escape = false;
                }
              )
            else if ch == "\\" && st.quote == "\"" then
              step (idx + 1) (
                st
                // {
                  cur = st.cur + ch;
                  escape = true;
                }
              )
            else if ch == st.quote then
              step (idx + 1) (
                st
                // {
                  quote = null;
                  inToken = true;
                }
              )
            else
              step (idx + 1) (st // { cur = st.cur + ch; })
          else if ch == " " || ch == "\t" then
            if st.inToken then
              step (idx + 1) (
                st
                // {
                  tokens = st.tokens ++ [ st.cur ];
                  cur = "";
                  inToken = false;
                }
              )
            else
              step (idx + 1) st
          else if ch == "'" || ch == "\"" then
            step (idx + 1) (
              st
              // {
                quote = ch;
                inToken = true;
              }
            )
          else if ch == ";" then
            st
            // {
              error = "contains an unquoted `;`, which would terminate or smuggle a directive";
            }
          else if ch == "{" || ch == "}" then
            st
            // {
              error = "contains an unquoted `${ch}`, which would open or close a configuration block";
            }
          else
            step (idx + 1) (
              st
              // {
                cur = st.cur + ch;
                inToken = true;
              }
            );

      init = {
        tokens = [ ];
        cur = "";
        inToken = false;
        quote = null;
        escape = false;
        error = null;
      };

      lineCheck = str.singleLine s;
    in
    if lineCheck.error != null then
      {
        tokens = [ ];
        error = lineCheck.error;
      }
    else
      let
        res = step 0 init;
      in
      if res.error != null then
        {
          tokens = [ ];
          error = res.error;
        }
      else if res.quote != null then
        {
          tokens = [ ];
          error = "unclosed ${res.quote} quote";
        }
      else
        {
          tokens = if res.inToken then res.tokens ++ [ res.cur ] else res.tokens;
          error = null;
        };

  # --- Arity checking -------------------------------------------------------

  arityMatches =
    n: a:
    if a == "noargs" then
      n == 0
    else if a == "take1" || a == "flag" then
      n == 1
    else if a == "take2" then
      n == 2
    else if a == "take3" then
      n == 3
    else if a == "take4" then
      n == 4
    else if a == "take5" then
      n == 5
    else if a == "take6" then
      n == 6
    else if a == "take7" then
      n == 7
    else if a == "1more" then
      n >= 1
    else if a == "2more" then
      n >= 2
    else if a == "any" then
      true
    else
      true;

  describeArity =
    a:
    if a == "noargs" then
      "0 arguments"
    else if a == "take1" then
      "1 argument"
    else if a == "flag" then
      "1 flag (`on` or `off`)"
    else if a == "take2" then
      "2 arguments"
    else if a == "take3" then
      "3 arguments"
    else if a == "take4" then
      "4 arguments"
    else if a == "take5" then
      "5 arguments"
    else if a == "take6" then
      "6 arguments"
    else if a == "take7" then
      "7 arguments"
    else if a == "1more" then
      "1 or more arguments"
    else if a == "2more" then
      "2 or more arguments"
    else if a == "any" then
      "any number of arguments"
    else
      a;

  checkArity =
    arities: tokens:
    let
      n = length tokens;
    in
    if arities == [ ] || lib.any (arityMatches n) arities then
      null
    else
      "expected ${concatStringsSep " or " (map describeArity arities)}, got ${toString n}";

  # --- Primitive value validators -------------------------------------------

  isIntStr = s: str.matches "-?[0-9]+" s;
  isUintStr = s: str.matches "[0-9]+" s;

  checkFlag =
    s:
    let
      lo = toLower s;
    in
    if lo == "on" || lo == "off" then null else "expected `on` or `off`, got `${str.show s}`";

  checkSize =
    s:
    if str.matches "[0-9]+[kKmMgG]?" s then
      null
    else
      "expected a size (e.g. `10m`, `8k`, `1g`, `0`), got `${str.show s}`";

  # nginx ngx_parse_time: `0`, bare integer, or compound units like `60s`,
  # `500ms`, `1m30s`, `7d`, `1w`, `1M`, `1y`.
  checkTime =
    s:
    if str.matches "[0-9]+" s || str.matches "([0-9]+(ms|s|m|h|d|w|M|y))+" s then
      null
    else
      "expected a time duration (e.g. `60s`, `5m`, `500ms`, `1h`), got `${str.show s}`";

  checkInt = s: if isIntStr s then null else "expected an integer, got `${str.show s}`";

  checkPort =
    s:
    if !isUintStr s then
      "expected a TCP/UDP port (1-65535), got `${str.show s}`"
    else
      let
        p = toIntBase10 s;
      in
      if p >= 1 && p <= 65535 then null else "port ${toString p} is out of range (1-65535)";

  checkStatusCode =
    s:
    if !isUintStr s then
      "expected an HTTP status code (100-599), got `${str.show s}`"
    else
      let
        code = toIntBase10 s;
      in
      if code >= 100 && code <= 599 then
        null
      else
        "HTTP status code ${toString code} is out of range (100-599)";

  checkBufs =
    tokens:
    if length tokens != 2 then
      "expected `<number> <size>` (e.g. `4 8k`), got ${toString (length tokens)} arguments"
    else
      let
        nStr = elemAt tokens 0;
        szStr = elemAt tokens 1;
        nErr =
          if !isUintStr nStr || toIntBase10 nStr < 1 then
            "buffer count must be a positive integer, got `${str.show nStr}`"
          else
            null;
        szErr = checkSize szStr;
      in
      if nErr != null then nErr else szErr;

  # --- Directive-specific validators ----------------------------------------

  # Validate the address[:port] or unix:/path token of a `listen` directive.
  checkListenAddress =
    addr:
    if hasPrefix "unix:" addr then
      if stringLength addr > 5 then null else "unix socket path in `listen` must not be empty"
    else if isUintStr addr then
      checkPort addr
    else
      let
        # IPv6 with port: [::]:443 or [::1]:8080
        v6Port = match "\\[[0-9a-fA-F:.]+]:([0-9]+)" addr;
        # IPv6 without port: [::]
        v6Only = match "\\[[0-9a-fA-F:.]+]" addr;
        # host:port or *:port or ip:port
        hostPort = match "[^:]+:([0-9]+)" addr;
        # bare IPv4 or hostname (no colon)
        bareHost = match "[a-zA-Z0-9._*-]+" addr;
      in
      if v6Port != null then
        checkPort (elemAt v6Port 0)
      else if v6Only != null then
        null
      else if hostPort != null then
        checkPort (elemAt hostPort 0)
      else if bareHost != null then
        null
      else
        "invalid `listen` address `${str.show addr}`";

  knownListenFlags = [
    "default_server"
    "default"
    "ssl"
    "http2"
    "quic"
    "spdy"
    "proxy_protocol"
    "deferred"
    "bind"
    "reuseport"
    "udp"
    "multipath"
  ];

  checkListenParam =
    tok:
    if elem tok knownListenFlags then
      null
    else if hasPrefix "ipv6only=" tok then
      let
        v = substring 9 (stringLength tok - 9) tok;
      in
      if v == "on" || v == "off" then
        null
      else
        "`listen` parameter `ipv6only` must be `on` or `off`, got `${v}`"
    else if
      hasPrefix "backlog=" tok
      || hasPrefix "rcvbuf=" tok
      || hasPrefix "sndbuf=" tok
      || hasPrefix "accept_filter=" tok
      || hasPrefix "setfib=" tok
      || hasPrefix "fastopen=" tok
      || hasPrefix "so_keepalive=" tok
    then
      null
    else
      "unknown `listen` parameter `${str.show tok}`${str.didYouMean knownListenFlags tok}";

  checkListen =
    tokens:
    let
      addrErr = checkListenAddress (elemAt tokens 0);
      paramErrs = filter (e: e != null) (map checkListenParam (lib.tail tokens));
    in
    if addrErr != null then
      addrErr
    else if paramErrs != [ ] then
      elemAt paramErrs 0
    else
      null;

  validSslProtocols = [
    "SSLv2"
    "SSLv3"
    "TLSv1"
    "TLSv1.1"
    "TLSv1.2"
    "TLSv1.3"
  ];

  weakSslProtocols = [
    "SSLv2"
    "SSLv3"
    "TLSv1"
    "TLSv1.1"
  ];

  checkSslProtocols =
    tokens:
    let
      bad = filter (t: !elem t validSslProtocols) tokens;
    in
    if bad == [ ] then
      null
    else
      "unknown TLS protocol `${str.show (elemAt bad 0)}` (expected one of: ${str.oneOf validSslProtocols})";

  warnSslProtocols =
    tokens:
    let
      weak = filter (t: elem t weakSslProtocols) tokens;
    in
    if weak == [ ] then
      null
    else
      "weak/deprecated TLS protocol(s) enabled: ${str.oneOf weak} (prefer `TLSv1.2 TLSv1.3`)";

  checkReturn =
    tokens:
    let
      n = length tokens;
      first = elemAt tokens 0;
    in
    if n == 1 then
      if isUintStr first then
        checkStatusCode first
      else if
        hasPrefix "http://" first
        || hasPrefix "https://" first
        || hasPrefix "/" first
        || hasPrefix "$" first
      then
        null
      else
        "single-argument `return` expects a status code (100-599) or URL, got `${str.show first}`"
    else
      checkStatusCode first;

  checkWorkerProcesses =
    tokens:
    let
      v = elemAt tokens 0;
    in
    if v == "auto" then
      null
    else if isUintStr v && toIntBase10 v >= 1 then
      null
    else
      "expected `auto` or a positive integer, got `${str.show v}`";

  checkPositiveInt =
    tokens:
    let
      v = elemAt tokens 0;
    in
    if isUintStr v && toIntBase10 v >= 1 then
      null
    else
      "expected a positive integer, got `${str.show v}`";

  checkGzipCompLevel =
    tokens:
    let
      v = elemAt tokens 0;
    in
    if !isUintStr v then
      "expected an integer between 1 and 9, got `${str.show v}`"
    else
      let
        n = toIntBase10 v;
      in
      if n >= 1 && n <= 9 then null else "gzip_comp_level ${toString n} is out of range (1-9)";

  checkKeepaliveTimeout =
    tokens:
    let
      errs = filter (e: e != null) (map checkTime tokens);
    in
    if errs == [ ] then null else elemAt errs 0;

  warnServerTokens =
    tokens:
    if length tokens >= 1 && toLower (elemAt tokens 0) == "on" then
      "`server_tokens on` exposes the nginx version in responses; set `server_tokens off` to harden"
    else
      null;

  # Validate a directive's tokenized arguments using both its schema parser and
  # directive-specific rules. Returns { error, warning }.
  validateValue =
    name: spec: tokens:
    let
      arityErr = checkArity spec.arity tokens;
      parserErr =
        if arityErr != null then
          arityErr
        else if name == "listen" then
          checkListen tokens
        else if name == "ssl_protocols" then
          checkSslProtocols tokens
        else if name == "return" then
          checkReturn tokens
        else if name == "worker_processes" then
          checkWorkerProcesses tokens
        else if name == "worker_connections" then
          checkPositiveInt tokens
        else if name == "gzip_comp_level" then
          checkGzipCompLevel tokens
        else if name == "keepalive_timeout" then
          checkKeepaliveTimeout tokens
        else if spec.parser == "flag" then
          checkFlag (elemAt tokens 0)
        else if spec.parser == "size" then
          checkSize (elemAt tokens 0)
        else if spec.parser == "time" then
          checkTime (elemAt tokens 0)
        else if spec.parser == "int" then
          checkInt (elemAt tokens 0)
        else if spec.parser == "bufs" then
          checkBufs tokens
        else
          null;

      warning =
        if parserErr != null then
          null
        else if name == "ssl_protocols" then
          warnSslProtocols tokens
        else if name == "server_tokens" then
          warnServerTokens tokens
        else
          null;
    in
    {
      error = parserErr;
      inherit warning;
    };
in
{
  inherit
    tokenizeArgs
    checkArity
    checkFlag
    checkSize
    checkTime
    checkInt
    checkPort
    checkStatusCode
    checkBufs
    checkListen
    checkSslProtocols
    warnSslProtocols
    checkReturn
    validateValue
    ;
}
