# Value, identifier, priority, datatype, set/map element, and injection-safety
# parsers for typed-nftables.nix.
{ lib, schema }:
let
  str = import ../../lib/strings.nix { inherit lib; };

  inherit (builtins)
    attrNames
    elem
    elemAt
    filter
    foldl'
    isInt
    isList
    isString
    length
    match
    stringLength
    substring
    ;
  inherit (lib)
    all
    concatMap
    hasInfix
    optional
    splitString
    stringToCharacters
    toInt
    ;

  # Reserved keywords that nftables cannot parse as unquoted table/chain/set/map names.
  reservedKeywords = [
    "table"
    "chain"
    "set"
    "map"
    "flowtable"
    "counter"
    "quota"
    "limit"
    "type"
    "hook"
    "priority"
    "policy"
    "device"
    "devices"
    "flags"
    "elements"
    "flush"
    "delete"
    "add"
    "insert"
    "replace"
    "create"
    "destroy"
    "list"
    "ruleset"
    "ip"
    "ip6"
    "inet"
    "arp"
    "bridge"
    "netdev"
    "ct"
    "rt"
    "meta"
    "tcp"
    "udp"
    "icmp"
    "icmpv6"
    "ether"
    "vlan"
    "fib"
    "socket"
    "secmark"
    "synproxy"
    "tunnel"
  ];

  # Reject newlines, carriage returns, braces, and semicolons for tokens that
  # must not break out of their nftables syntactic slot.
  checkSafeToken =
    label: s:
    let
      sl = str.singleLine s;
    in
    if sl.error != null then
      "${label} ${sl.error}"
    else if hasInfix "{" s || hasInfix "}" s then
      "${label} contains `{` or `}`, which could break out of the nftables block"
    else if hasInfix ";" s then
      "${label} contains `;`, which could inject another statement"
    else
      null;

  # Check that a rule line is single-line and has balanced `{}` braces (outside
  # double-quoted strings), preventing block-escape injection.
  checkSafeRule =
    s:
    let
      sl = str.singleLine s;
    in
    if sl.error != null then
      "rule ${sl.error}"
    else if str.matches "[ \t]*" s then
      "rule must not be empty"
    else
      let
        chars = stringToCharacters s;
        final =
          foldl'
            (
              st: ch:
              if st.err != null then
                st
              else if st.escaped then
                st // { escaped = false; }
              else if st.inQuote then
                if ch == "\\" then
                  st // { escaped = true; }
                else if ch == "\"" then
                  st // { inQuote = false; }
                else
                  st
              else if ch == "\"" then
                st // { inQuote = true; }
              else if ch == "{" then
                st // { depth = st.depth + 1; }
              else if ch == "}" then
                if st.depth == 0 then
                  st // { err = "rule has unmatched `}`, which would close the enclosing chain block"; }
                else
                  st // { depth = st.depth - 1; }
              else
                st
            )
            {
              depth = 0;
              inQuote = false;
              escaped = false;
              err = null;
            }
            chars;
      in
      if final.err != null then
        final.err
      else if final.inQuote then
        "rule has an unclosed double quote `\"`"
      else if final.depth != 0 then
        "rule has unclosed `{` brace (depth ${toString final.depth})"
      else
        null;

  # Validate an nftables identifier (table, chain, set, or map name).
  checkIdentifier =
    kind: s:
    if !isString s then
      "${kind} name must be a string"
    else
      let
        tokErr = checkSafeToken "${kind} name" s;
      in
      if tokErr != null then
        tokErr
      else if s == "" then
        "${kind} name must not be empty"
      else if stringLength s > 255 then
        "${kind} name `${str.show s}` exceeds 255 characters"
      else if elem s reservedKeywords then
        "${kind} name `${s}` is a reserved nftables keyword"
      else if !str.matches "[A-Za-z_][A-Za-z0-9_.-]*" s then
        "${kind} name `${str.show s}` must match `[A-Za-z_][A-Za-z0-9_.-]*`"
      else
        null;

  # Validate a network interface name (optionally with trailing `*` wildcard).
  checkDevice =
    s:
    if !isString s then
      "device must be a string"
    else
      let
        tokErr = checkSafeToken "device" s;
      in
      if tokErr != null then
        tokErr
      else if s == "" then
        "device must not be empty"
      else if stringLength s > 15 then
        "device `${str.show s}` exceeds Linux IFNAMSIZ limit (15 characters)"
      else if hasInfix "\"" s then
        "device `${str.show s}` must not contain quotes"
      else if !str.matches "[A-Za-z0-9_.:@-]+[*]?" s then
        "device `${str.show s}` contains invalid interface characters"
      else
        null;

  # Validate a chain policy (`accept` or `drop`).
  checkPolicy =
    s:
    if !isString s then
      "policy must be a string (expected one of: ${str.oneOf schema.policies})"
    else
      let
        tokErr = checkSafeToken "policy" s;
      in
      if tokErr != null then
        tokErr
      else if !elem s schema.policies then
        "invalid policy `${str.show s}` (expected one of: ${str.oneOf schema.policies})${str.didYouMean schema.policies s}"
      else
        null;

  # Validate and resolve a chain priority expression (integer or named priority
  # with optional `+ N` / `- N` offset) against `(family, chainType, hook)`.
  # Returns `{ value = int | null; rendered = string | null; error = string | null; }`.
  parsePriority =
    {
      family,
      chainType,
      hook,
      raw,
    }:
    let
      prioTable = if family == "bridge" then schema.priorities.bridge else schema.priorities.standard;
      validNames = attrNames prioTable;

      checkNatLimit =
        val: rendered:
        if chainType == "nat" && val <= -200 then
          {
            value = null;
            rendered = null;
            error = "priority `${rendered}` resolves to ${toString val}, but `nat` chains require priority > -200 (conntrack hooks at -200)";
          }
        else
          {
            value = val;
            inherit rendered;
            error = null;
          };
    in
    if isInt raw then
      checkNatLimit raw (toString raw)
    else if !isString raw then
      {
        value = null;
        rendered = null;
        error = "priority must be an integer or priority expression string (e.g. `0`, `\"filter\"`, `\"dstnat - 10\"`)";
      }
    else
      let
        tokErr = checkSafeToken "priority" raw;
        trimmed = lib.strings.trim raw;
      in
      if tokErr != null then
        {
          value = null;
          rendered = null;
          error = tokErr;
        }
      else if trimmed == "" then
        {
          value = null;
          rendered = null;
          error = "priority must not be empty";
        }
      else
        let
          intMatch = match "(-?[0-9]+)" trimmed;
          namedMatch = match "([a-z]+)([ \t]*([+-])[ \t]*([0-9]+))?" trimmed;
        in
        if intMatch != null then
          let
            val = toInt (elemAt intMatch 0);
          in
          checkNatLimit val (toString val)
        else if namedMatch != null then
          let
            name = elemAt namedMatch 0;
            sign = elemAt namedMatch 2;
            offsetStr = elemAt namedMatch 3;
          in
          if !(prioTable ? ${name}) then
            {
              value = null;
              rendered = null;
              error = "unknown priority name `${name}` for family `${family}` (valid names: ${str.oneOf validNames})${str.didYouMean validNames name}";
            }
          else
            let
              spec = prioTable.${name};
            in
            if !elem family spec.families then
              {
                value = null;
                rendered = null;
                error = "priority `${name}` is not valid for family `${family}` (valid families: ${str.oneOf spec.families})";
              }
            else if !elem hook spec.hooks then
              {
                value = null;
                rendered = null;
                error = "priority `${name}` is not valid for hook `${hook}` in family `${family}` (valid hooks: ${str.oneOf spec.hooks})";
              }
            else
              let
                offset =
                  if sign == null then
                    0
                  else if sign == "+" then
                    toInt offsetStr
                  else
                    -(toInt offsetStr);
                resolved = spec.value + offset;
                rendered = if sign == null then name else "${name} ${sign} ${offsetStr}";
              in
              checkNatLimit resolved rendered
        else
          {
            value = null;
            rendered = null;
            error = "invalid priority expression `${str.show raw}` (expected integer or `<name> [+/- <offset>]` where name is one of: ${str.oneOf validNames})";
          };

  # Validate a set key datatype or concatenated datatype (e.g. `ipv4_addr . inet_service`).
  checkDatatype =
    allowVerdict: s:
    if !isString s then
      "type must be a string"
    else
      let
        tokErr = checkSafeToken "type" s;
      in
      if tokErr != null then
        tokErr
      else
        let
          parts = map lib.strings.trim (splitString " . " s);
          allowed = if allowVerdict then schema.mapValueTypes else schema.datatypes;
          bad = filter (p: !elem p allowed) parts;
        in
        if parts == [ "" ] || elem "" parts then
          "datatype `${str.show s}` contains an empty component"
        else if bad != [ ] then
          let
            b = elemAt bad 0;
          in
          "unknown nftables datatype `${str.show b}`${str.didYouMean allowed b}"
        else
          null;

  # Validate set/map flags and their compatibility.
  checkSetFlags =
    flags:
    if !isList flags then
      [ "flags must be a list of strings" ]
    else
      let
        invalid = concatMap (
          f:
          if !isString f then
            [ "set flag must be a string" ]
          else
            let
              tokErr = checkSafeToken "set flag" f;
            in
            if tokErr != null then
              [ tokErr ]
            else if !elem f schema.setFlags then
              [
                "unknown set flag `${str.show f}` (allowed: ${str.oneOf schema.setFlags})${str.didYouMean schema.setFlags f}"
              ]
            else
              [ ]
        ) flags;
        compat =
          optional (
            elem "constant" flags && elem "dynamic" flags
          ) "set flags `constant` and `dynamic` are mutually exclusive"
          ++ optional (
            elem "constant" flags && elem "timeout" flags
          ) "set flags `constant` and `timeout` are mutually exclusive"
          ++ optional (
            elem "auto-merge" flags && !elem "interval" flags
          ) "set flag `auto-merge` requires the `interval` flag";
      in
      invalid ++ compat;

  # Validate a timeout / gc-interval duration (e.g. `30s`, `5m`, `1h30m`, `7d`, or integer seconds).
  checkDuration =
    label: v:
    if isInt v then
      if v < 0 then "${label} must be non-negative (got ${toString v})" else null
    else if !isString v then
      "${label} must be an integer or duration string (e.g. `\"30s\"`, `\"5m\"`, `\"1h\"`)"
    else
      let
        tokErr = checkSafeToken label v;
      in
      if tokErr != null then
        tokErr
      else if !str.matches "([0-9]+(d|h|m|s|ms))+" v && !str.matches "[0-9]+" v then
        "${label} `${str.show v}` is not a valid nftables duration (e.g. `30s`, `5m`, `1h30m`, `7d`)"
      else
        null;

  # --- Primitive value validators for set/map elements ---

  isValidOctet =
    s:
    str.matches "[0-9]{1,3}" s
    && (
      let
        n = toInt s;
      in
      n >= 0 && n <= 255
    );

  isValidIPv4 =
    s:
    let
      parts = splitString "." s;
    in
    length parts == 4 && all isValidOctet parts;

  isValidIPv4Cidr =
    s:
    let
      parts = splitString "/" s;
    in
    length parts == 2
    && isValidIPv4 (elemAt parts 0)
    && str.matches "[0-9]{1,2}" (elemAt parts 1)
    && (
      let
        p = toInt (elemAt parts 1);
      in
      p >= 0 && p <= 32
    );

  isValidIPv6 =
    s:
    if s == "" || !str.matches "[0-9A-Fa-f:.]+" s || !hasInfix ":" s then
      false
    else if hasInfix ":::" s then
      false
    else
      let
        ddParts = splitString "::" s;
      in
      if length ddParts > 2 then
        false
      else
        let
          hasCompression = length ddParts == 2;
          left = if elemAt ddParts 0 == "" then [ ] else splitString ":" (elemAt ddParts 0);
          right =
            if !hasCompression || elemAt ddParts 1 == "" then [ ] else splitString ":" (elemAt ddParts 1);
          groups = left ++ right;
          validGroup = g: str.matches "[0-9A-Fa-f]{1,4}" g;
        in
        all validGroup groups && (if hasCompression then length groups < 8 else length groups == 8);

  isValidIPv6Cidr =
    s:
    let
      parts = splitString "/" s;
    in
    length parts == 2
    && isValidIPv6 (elemAt parts 0)
    && str.matches "[0-9]{1,3}" (elemAt parts 1)
    && (
      let
        p = toInt (elemAt parts 1);
      in
      p >= 0 && p <= 128
    );

  isValidPort =
    s:
    str.matches "[0-9]{1,5}" s
    && (
      let
        p = toInt s;
      in
      p >= 0 && p <= 65535
    );

  isValidEtherAddr =
    s:
    let
      parts = splitString ":" s;
    in
    length parts == 6 && all (p: str.matches "[0-9A-Fa-f]{2}" p) parts;

  # Validate a single atomic element value against a single datatype.
  checkAtomicElement =
    {
      dtype,
      hasInterval,
      raw,
    }:
    let
      s = lib.strings.trim (if isInt raw then toString raw else raw);
    in
    if dtype == "ipv4_addr" then
      if isValidIPv4 s then
        null
      else if isValidIPv4Cidr s then
        if !hasInterval then "CIDR element `${s}` requires `flags = [ \"interval\" ]`" else null
      else
        let
          rangeParts = splitString "-" s;
        in
        if
          length rangeParts == 2
          && isValidIPv4 (lib.strings.trim (elemAt rangeParts 0))
          && isValidIPv4 (lib.strings.trim (elemAt rangeParts 1))
        then
          if !hasInterval then "IPv4 range element `${s}` requires `flags = [ \"interval\" ]`" else null
        else
          "invalid `ipv4_addr` element `${str.show s}` (expected IPv4 address, CIDR, or `a.b.c.d-e.f.g.h` range)"
    else if dtype == "ipv6_addr" then
      if isValidIPv6 s then
        null
      else if isValidIPv6Cidr s then
        if !hasInterval then "IPv6 CIDR element `${s}` requires `flags = [ \"interval\" ]`" else null
      else
        let
          rangeParts = splitString "-" s;
        in
        if
          length rangeParts == 2
          && isValidIPv6 (lib.strings.trim (elemAt rangeParts 0))
          && isValidIPv6 (lib.strings.trim (elemAt rangeParts 1))
        then
          if !hasInterval then "IPv6 range element `${s}` requires `flags = [ \"interval\" ]`" else null
        else
          "invalid `ipv6_addr` element `${str.show s}` (expected IPv6 address, CIDR, or range)"
    else if dtype == "inet_service" then
      if isValidPort s then
        null
      else if str.matches "[A-Za-z][A-Za-z0-9_-]*" s || str.matches "\"[A-Za-z][A-Za-z0-9_-]*\"" s then
        null
      else
        let
          rangeParts = splitString "-" s;
        in
        if
          length rangeParts == 2
          && isValidPort (lib.strings.trim (elemAt rangeParts 0))
          && isValidPort (lib.strings.trim (elemAt rangeParts 1))
        then
          let
            lo = toInt (lib.strings.trim (elemAt rangeParts 0));
            hi = toInt (lib.strings.trim (elemAt rangeParts 1));
          in
          if lo > hi then
            "port range `${s}` has start (${toString lo}) > end (${toString hi})"
          else if !hasInterval then
            "port range element `${s}` requires `flags = [ \"interval\" ]`"
          else
            null
        else
          "invalid `inet_service` element `${str.show s}` (expected port 0-65535, service name, or port range)"
    else if dtype == "ether_addr" then
      if isValidEtherAddr s then
        null
      else
        "invalid `ether_addr` element `${str.show s}` (expected `xx:xx:xx:xx:xx:xx`)"
    else if dtype == "inet_proto" then
      if str.matches "[0-9]{1,3}" s && toInt s >= 0 && toInt s <= 255 then
        null
      else if str.matches "[a-z][a-z0-9_-]*" s then
        null
      else
        "invalid `inet_proto` element `${str.show s}` (expected protocol name or 0-255)"
    else if dtype == "mark" || dtype == "integer" then
      let
        isNum = x: str.matches "(0x[0-9A-Fa-f]+|[0-9]+)" x;
        rangeParts = splitString "-" s;
      in
      if isNum s then
        null
      else if
        length rangeParts == 2
        && isNum (lib.strings.trim (elemAt rangeParts 0))
        && isNum (lib.strings.trim (elemAt rangeParts 1))
      then
        if !hasInterval then "range element `${s}` requires `flags = [ \"interval\" ]`" else null
      else
        "invalid `${dtype}` element `${str.show s}` (expected integer or hex literal)"
    else if dtype == "ifname" then
      let
        unquoted =
          let
            m = match "\"(.*)\"" s;
          in
          if m != null then elemAt m 0 else s;
      in
      checkDevice unquoted
    else if dtype == "verdict" then
      let
        m = match "(accept|drop|return|continue|(jump|goto)[ \t]+([A-Za-z_][A-Za-z0-9_.-]*))" s;
      in
      if m != null then
        null
      else
        "invalid `verdict` `${str.show s}` (expected `accept`, `drop`, `return`, `continue`, `jump <chain>`, or `goto <chain>`)"
    else if s == "" then
      "empty element for datatype `${dtype}`"
    else
      null;

  # Validate a set element (supports concatenated types `t1 . t2` and optional
  # trailing `timeout <dur>` or `comment "..."` modifiers).
  checkElement =
    {
      dtype,
      hasInterval,
      raw,
    }:
    if !(isString raw || isInt raw) then
      "set element must be a string or integer"
    else
      let
        s = if isInt raw then toString raw else raw;
        tokErr = checkSafeToken "set element" s;
      in
      if tokErr != null then
        tokErr
      else
        let
          # Strip optional trailing `comment "..."` and `timeout <dur>` clauses.
          strippedComment =
            let
              m = match "(.*)[ \t]+comment[ \t]+\"[^\"]*\"[ \t]*" s;
            in
            if m != null then lib.strings.trim (elemAt m 0) else lib.strings.trim s;
          strippedTimeout =
            let
              m = match "(.*)[ \t]+timeout[ \t]+([0-9]+(d|h|m|s|ms)?)" strippedComment;
            in
            if m != null then lib.strings.trim (elemAt m 0) else strippedComment;

          typeParts = map lib.strings.trim (splitString " . " dtype);
          valParts =
            if length typeParts == 1 then
              [ strippedTimeout ]
            else
              map lib.strings.trim (splitString " . " strippedTimeout);
        in
        if length valParts != length typeParts then
          "element `${str.show s}` has ${toString (length valParts)} component(s), expected ${toString (length typeParts)} for type `${dtype}`"
        else
          let
            errs = filter (e: e != null) (
              lib.zipListsWith (
                t: v:
                checkAtomicElement {
                  dtype = t;
                  inherit hasInterval;
                  raw = v;
                }
              ) typeParts valParts
            );
          in
          if errs == [ ] then null else elemAt errs 0;
in
{
  inherit
    checkSafeToken
    checkSafeRule
    checkIdentifier
    checkDevice
    checkPolicy
    parsePriority
    checkDatatype
    checkSetFlags
    checkDuration
    checkAtomicElement
    checkElement
    ;
}
