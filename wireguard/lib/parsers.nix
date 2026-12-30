# Value parsers and validators for WireGuard (`wg` and `wg-quick`) settings.
{ lib, schema }:
let
  str = import ../../lib/strings.nix { inherit lib; };

  inherit (builtins)
    bitAnd
    elem
    elemAt
    filter
    foldl'
    genList
    isBool
    isInt
    isList
    isPath
    isString
    length
    match
    stringLength
    substring
    ;
  inherit (lib)
    concatStringsSep
    hasPrefix
    splitString
    toLower
    ;

  # Powers of 2 up to 2^16 for bitmasking IPv4 octets and IPv6 hextets.
  pow2 = [
    1
    2
    4
    8
    16
    32
    64
    128
    256
    512
    1024
    2048
    4096
    8192
    16384
    32768
    65536
  ];

  # Parse a non-negative decimal integer string without leading zeros (except "0").
  parseUint =
    s:
    if !isString s || s == "" then
      null
    else if s == "0" then
      0
    else if match "[1-9][0-9]*" s == null then
      null
    else if stringLength s > 18 then
      null
    else
      lib.toInt s;

  hexDigit =
    c:
    {
      "0" = 0;
      "1" = 1;
      "2" = 2;
      "3" = 3;
      "4" = 4;
      "5" = 5;
      "6" = 6;
      "7" = 7;
      "8" = 8;
      "9" = 9;
      "a" = 10;
      "b" = 11;
      "c" = 12;
      "d" = 13;
      "e" = 14;
      "f" = 15;
    }
    .${toLower c} or null;

  parseHex =
    s:
    let
      len = stringLength s;
      chars = genList (i: substring i 1 s) len;
    in
    if len == 0 || len > 15 then
      null
    else
      foldl' (
        acc: c:
        let
          d = hexDigit c;
        in
        if acc == null || d == null then null else acc * 16 + d
      ) 0 chars;

  # Validate an RFC 1123 hostname / DNS search domain.
  isValidHostname =
    s:
    let
      # Strip optional trailing dot for FQDN.
      trimmed =
        if stringLength s > 1 && substring (stringLength s - 1) 1 s == "." then
          substring 0 (stringLength s - 1) s
        else
          s;
      labels = splitString "." trimmed;
      validLabel =
        l:
        let
          n = stringLength l;
        in
        n >= 1 && n <= 63 && match "[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?" l != null;
    in
    trimmed != ""
    && stringLength trimmed <= 253
    && lib.all validLabel labels
    && match "[0-9]+" (lib.last labels) == null;

  # --- Interface name ---

  checkInterfaceName =
    name:
    if !isString name || name == "" then
      "interface name must be a non-empty string"
    else if stringLength name > schema.constraints.interfaceNameMaxLength then
      "interface name `${str.show name}` exceeds Linux IFNAMSIZ limit of ${toString schema.constraints.interfaceNameMaxLength} characters (got ${toString (stringLength name)})"
    else if name == "." || name == ".." then
      "interface name cannot be `${name}`"
    else if match "[A-Za-z0-9_=+.-]+" name == null then
      "interface name `${str.show name}` contains invalid characters (allowed: letters, digits, `_`, `=`, `+`, `.`, `-`)"
    else
      null;

  # --- Base64 32-byte key ---

  allZeroKey = "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=";

  checkBase64Key =
    v:
    if !isString v then
      {
        error = "expected a 44-character base64 string";
        warning = null;
      }
    else
      let
        sl = str.singleLine v;
      in
      if sl.error != null then
        {
          error = sl.error;
          warning = null;
        }
      else if stringLength v != schema.constraints.keyBase64Length then
        {
          error = "invalid WireGuard key `${str.show v}`: expected 44 base64 characters (32 bytes), got ${toString (stringLength v)}";
          warning = null;
        }
      else if substring 43 1 v != "=" then
        {
          error = "invalid WireGuard key `${str.show v}`: 32-byte base64 key must end with `=`";
          warning = null;
        }
      else if match "[A-Za-z0-9+/]{43}=" v == null then
        {
          error = "invalid WireGuard key `${str.show v}`: contains non-base64 characters";
          warning = null;
        }
      else if match "[A-Za-z0-9+/]{42}[AEIMQUYcgkosw048]=" v == null then
        {
          error = "invalid WireGuard key `${str.show v}`: non-zero trailing padding bits in 43rd character `${substring 42 1 v}` (must be one of A,E,I,M,Q,U,Y,c,g,k,o,s,w,0,4,8)";
          warning = null;
        }
      else if v == allZeroKey then
        {
          error = null;
          warning = "all-zero key `${allZeroKey}` is a degenerate/empty key";
        }
      else
        {
          error = null;
          warning = null;
        };

  # --- IPv4 / IPv6 / CIDR ---

  parseIPv4 =
    s:
    let
      parts = splitString "." s;
      nums = map parseUint parts;
    in
    if length parts != 4 || lib.any (n: n == null || n < 0 || n > 255) nums then
      null
    else
      {
        family = 4;
        parts = nums;
      };

  parseHextet =
    h: if h == "" || stringLength h > 4 || match "[0-9A-Fa-f]+" h == null then null else parseHex h;

  parseIPv6 =
    s:
    let
      # Split on "::" — at most one occurrence allowed.
      halves = splitString "::" s;
    in
    if !lib.hasInfix ":" s then
      null
    else if length halves > 2 then
      null
    else
      let
        # Convert a colon-separated side into a list of 16-bit ints.
        # Only the final token of the full address may be an IPv4 dotted quad.
        parseSide =
          allowV4: side:
          if side == "" then
            [ ]
          else
            let
              tokens = splitString ":" side;
              n = length tokens;
              lastTok = elemAt tokens (n - 1);
              hasV4 = allowV4 && lib.hasInfix "." lastTok;
            in
            if hasV4 then
              let
                v4 = parseIPv4 lastTok;
                headToks = lib.take (n - 1) tokens;
                headNums = map parseHextet headToks;
              in
              if v4 == null || lib.any (x: x == null) headNums then
                null
              else
                headNums
                ++ [
                  (elemAt v4.parts 0 * 256 + elemAt v4.parts 1)
                  (elemAt v4.parts 2 * 256 + elemAt v4.parts 3)
                ]
            else
              let
                nums = map parseHextet tokens;
              in
              if lib.any (x: x == null) nums then null else nums;
      in
      if length halves == 1 then
        let
          groups = parseSide true (elemAt halves 0);
        in
        if groups == null || length groups != 8 then
          null
        else
          {
            family = 6;
            parts = groups;
          }
      else
        let
          left = parseSide false (elemAt halves 0);
          right = parseSide true (elemAt halves 1);
        in
        if left == null || right == null then
          null
        else
          let
            missing = 8 - (length left + length right);
          in
          if missing < 1 then
            null
          else
            {
              family = 6;
              parts = left ++ genList (_: 0) missing ++ right;
            };

  parseIP =
    s:
    if !isString s || s == "" then
      null
    else if lib.hasInfix ":" s then
      parseIPv6 s
    else
      parseIPv4 s;

  parseCIDR =
    s:
    if !isString s then
      { error = "expected CIDR string `<ip>/<prefix>`"; }
    else
      let
        sl = str.singleLine s;
        pieces = splitString "/" s;
      in
      if sl.error != null then
        { error = sl.error; }
      else if length pieces != 2 then
        { error = "invalid CIDR `${str.show s}`: expected `<ip>/<prefix>`"; }
      else
        let
          ipStr = elemAt pieces 0;
          pfxStr = elemAt pieces 1;
          ip = parseIP ipStr;
          pfx = parseUint pfxStr;
        in
        if ip == null then
          { error = "invalid IP address `${str.show ipStr}` in CIDR `${str.show s}`"; }
        else if pfx == null then
          { error = "invalid prefix length `${str.show pfxStr}` in CIDR `${str.show s}`"; }
        else if ip.family == 4 && pfx > 32 then
          { error = "IPv4 prefix length `/${pfxStr}` out of range (0..32) in `${str.show s}`"; }
        else if ip.family == 6 && pfx > 128 then
          { error = "IPv6 prefix length `/${pfxStr}` out of range (0..128) in `${str.show s}`"; }
        else
          {
            error = null;
            raw = s;
            inherit (ip) family parts;
            prefix = pfx;
          };

  # Mask an IP's parts list to `prefix` bits.
  maskParts =
    family: parts: prefix:
    let
      bitsPerPart = if family == 4 then 8 else 16;
      fullMask = elemAt pow2 bitsPerPart - 1;
    in
    lib.imap0 (
      idx: part:
      let
        startBit = idx * bitsPerPart;
        endBit = startBit + bitsPerPart;
      in
      if prefix >= endBit then
        part
      else if prefix <= startBit then
        0
      else
        let
          keepBits = prefix - startBit;
          dropBits = bitsPerPart - keepBits;
          mask = fullMask - (elemAt pow2 dropBits - 1);
        in
        bitAnd part mask
    ) parts;

  # True if a parsed CIDR has non-zero host bits (e.g. 10.0.0.1/24).
  cidrHasHostBits =
    c:
    let
      masked = maskParts c.family c.parts c.prefix;
    in
    masked != c.parts;

  # Compare two parsed CIDRs for overlap:
  # returns null (disjoint), "exact" (identical network+prefix), or "contains" (one contains the other).
  cidrsOverlap =
    a: b:
    if a.family != b.family then
      null
    else
      let
        minPfx = if a.prefix < b.prefix then a.prefix else b.prefix;
        ma = maskParts a.family a.parts minPfx;
        mb = maskParts b.family b.parts minPfx;
      in
      if ma != mb then
        null
      else if a.prefix == b.prefix then
        "exact"
      else
        "contains";

  # Normalize a string or list of strings (splitting comma-separated entries).
  normalizeCsvList =
    v:
    if isString v then
      let
        sl = str.singleLine v;
      in
      if sl.error != null then
        {
          items = null;
          error = sl.error;
        }
      else
        {
          items = filter (x: x != "") (map lib.strings.trim (splitString "," v));
          error = null;
        }
    else if isList v then
      if !lib.all isString v then
        {
          items = null;
          error = "expected a string or list of strings";
        }
      else
        let
          bad = filter (s: (str.singleLine s).error != null) v;
        in
        if bad != [ ] then
          {
            items = null;
            error = (str.singleLine (elemAt bad 0)).error;
          }
        else
          {
            items = filter (x: x != "") (lib.concatMap (s: map lib.strings.trim (splitString "," s)) v);
            error = null;
          }
    else
      {
        items = null;
        error = "expected a string or list of strings";
      };

  # --- Port (`ListenPort`) ---

  checkPort =
    v:
    let
      n =
        if isInt v then
          v
        else if isString v then
          parseUint v
        else
          null;
    in
    if n == null then
      {
        value = null;
        error = "expected port integer in range ${toString schema.constraints.portMin}..${toString schema.constraints.portMax}";
      }
    else if n < schema.constraints.portMin || n > schema.constraints.portMax then
      {
        value = null;
        error = "port ${toString n} out of range (${toString schema.constraints.portMin}..${toString schema.constraints.portMax})";
      }
    else
      {
        value = n;
        error = null;
      };

  # --- MTU ---

  checkMTU =
    v:
    let
      n =
        if isInt v then
          v
        else if isString v then
          parseUint v
        else
          null;
    in
    if n == null then
      {
        value = null;
        error = "expected MTU integer in range ${toString schema.constraints.mtuMinValid}..${toString schema.constraints.mtuMax}";
        warning = null;
      }
    else if n < schema.constraints.mtuMinValid || n > schema.constraints.mtuMax then
      {
        value = null;
        error = "MTU ${toString n} out of range (${toString schema.constraints.mtuMinValid}..${toString schema.constraints.mtuMax})";
        warning = null;
      }
    else if n < schema.constraints.mtuMinIpv6 then
      {
        value = n;
        error = null;
        warning = "MTU ${toString n} is below the IPv6 minimum MTU of ${toString schema.constraints.mtuMinIpv6} bytes";
      }
    else if n > schema.constraints.mtuRecommendedMaxEthernet then
      {
        value = n;
        error = null;
        warning = "MTU ${toString n} exceeds ${toString schema.constraints.mtuRecommendedMaxEthernet} bytes (standard 1500-byte Ethernet minus 80-byte WireGuard overhead); may cause fragmentation unless jumbo frames are used";
      }
    else
      {
        value = n;
        error = null;
        warning = null;
      };

  # --- PersistentKeepalive ---

  checkKeepalive =
    v:
    if isString v && toLower v == "off" then
      {
        value = 0;
        raw = "off";
        error = null;
      }
    else
      let
        n =
          if isInt v then
            v
          else if isString v then
            parseUint v
          else
            null;
      in
      if n == null then
        {
          value = null;
          raw = null;
          error = "expected integer in range 0..65535 or `off`";
        }
      else if n < schema.constraints.keepaliveMin || n > schema.constraints.keepaliveMax then
        {
          value = null;
          raw = null;
          error = "keepalive ${toString n} out of range (0..65535 or `off`)";
        }
      else
        {
          value = n;
          raw = toString n;
          error = null;
        };

  # --- Endpoint ---

  checkEndpoint =
    v:
    if !isString v then
      {
        value = null;
        isLiteralIP = false;
        error = "expected `host:port` or `[ipv6]:port` string";
      }
    else
      let
        sl = str.singleLine v;
      in
      if sl.error != null then
        {
          value = null;
          isLiteralIP = false;
          error = sl.error;
        }
      else if v == "" then
        {
          value = null;
          isLiteralIP = false;
          error = "endpoint cannot be empty";
        }
      else if hasPrefix "[" v then
        let
          rest = substring 1 (stringLength v - 1) v;
          pieces = splitString "]:" rest;
        in
        if length pieces != 2 then
          {
            value = null;
            isLiteralIP = false;
            error = "invalid bracketed endpoint `${str.show v}`: expected `[ipv6]:port`";
          }
        else
          let
            host = elemAt pieces 0;
            portStr = elemAt pieces 1;
            ip6 = parseIPv6 host;
            portRes = checkPort portStr;
          in
          if ip6 == null then
            {
              value = null;
              isLiteralIP = false;
              error = "invalid IPv6 address `${str.show host}` in endpoint `${str.show v}`";
            }
          else if portRes.error != null then
            {
              value = null;
              isLiteralIP = false;
              error = "invalid port in endpoint `${str.show v}`: ${portRes.error}";
            }
          else
            {
              value = v;
              isLiteralIP = true;
              error = null;
            }
      else
        let
          parts = splitString ":" v;
          n = length parts;
        in
        if n < 2 then
          {
            value = null;
            isLiteralIP = false;
            error = "endpoint `${str.show v}` is missing `:port`";
          }
        else if n > 2 then
          {
            value = null;
            isLiteralIP = false;
            error = "endpoint `${str.show v}` has multiple colons; wrap IPv6 addresses in brackets like `[2001:db8::1]:51820`";
          }
        else
          let
            host = elemAt parts 0;
            portStr = elemAt parts 1;
            portRes = checkPort portStr;
            v4 = parseIPv4 host;
            isHost = v4 != null || isValidHostname host;
          in
          if host == "" then
            {
              value = null;
              isLiteralIP = false;
              error = "endpoint `${str.show v}` has an empty host";
            }
          else if !isHost then
            {
              value = null;
              isLiteralIP = false;
              error = "invalid host `${str.show host}` in endpoint `${str.show v}`";
            }
          else if portRes.error != null then
            {
              value = null;
              isLiteralIP = false;
              error = "invalid port in endpoint `${str.show v}`: ${portRes.error}";
            }
          else
            {
              value = v;
              isLiteralIP = v4 != null;
              error = null;
            };

  # --- Table ---

  checkTable =
    v:
    if isInt v then
      if v < 0 || v > schema.constraints.tableIdMax then
        {
          value = null;
          error = "routing table ID ${toString v} out of range (0..${toString schema.constraints.tableIdMax})";
        }
      else
        {
          value = toString v;
          error = null;
        }
    else if isString v then
      let
        sl = str.singleLine v;
      in
      if sl.error != null then
        {
          value = null;
          error = sl.error;
        }
      else if v == "off" || v == "auto" then
        {
          value = v;
          error = null;
        }
      else
        let
          num = parseUint v;
        in
        if num != null then
          if num > schema.constraints.tableIdMax then
            {
              value = null;
              error = "routing table ID ${v} out of range (0..${toString schema.constraints.tableIdMax})";
            }
          else
            {
              value = v;
              error = null;
            }
        else if match "[A-Za-z][A-Za-z0-9_.-]*" v != null then
          {
            value = v;
            error = null;
          }
        else
          {
            value = null;
            error = "invalid routing table `${str.show v}`: expected `auto`, `off`, uint32, or table name";
          }
    else
      {
        value = null;
        error = "expected `auto`, `off`, uint32, or table name";
      };

  # --- FwMark ---

  checkFwMark =
    v:
    if isInt v then
      if v < 0 || v > schema.constraints.fwMarkMax then
        {
          value = null;
          error = "FwMark ${toString v} out of range (0..${toString schema.constraints.fwMarkMax})";
        }
      else
        {
          value = toString v;
          error = null;
        }
    else if isString v then
      let
        sl = str.singleLine v;
      in
      if sl.error != null then
        {
          value = null;
          error = sl.error;
        }
      else if toLower v == "off" then
        {
          value = "off";
          error = null;
        }
      else if hasPrefix "0x" v then
        let
          hexPart = substring 2 (stringLength v - 2) v;
          parsed = parseHex hexPart;
        in
        if hexPart == "" || stringLength hexPart > 8 || parsed == null then
          {
            value = null;
            error = "invalid hex FwMark `${str.show v}`: expected `0x0`..`0xffffffff`";
          }
        else
          {
            value = v;
            error = null;
          }
      else
        let
          num = parseUint v;
        in
        if num != null && num <= schema.constraints.fwMarkMax then
          {
            value = v;
            error = null;
          }
        else
          {
            value = null;
            error = "invalid FwMark `${str.show v}`: expected `off`, 0..4294967295, or `0x0`..`0xffffffff`";
          }
    else
      {
        value = null;
        error = "expected `off`, uint32, or `0x` hex string";
      };

  # --- DNS ---

  checkDNSList =
    v:
    let
      norm = normalizeCsvList v;
    in
    if norm.error != null then
      {
        items = null;
        errors = [ norm.error ];
      }
    else
      let
        checkOne =
          item:
          if parseIP item != null || isValidHostname item then
            null
          else
            "invalid DNS server IP or search domain `${str.show item}`";
        errs = filter (e: e != null) (map checkOne norm.items);
      in
      {
        items = norm.items;
        errors = errs;
      };

  # --- SaveConfig ---

  checkBool =
    v:
    if isBool v then
      {
        value = v;
        raw = if v then "true" else "false";
        error = null;
      }
    else if
      isString v
      && elem v [
        "true"
        "false"
      ]
    then
      {
        value = v == "true";
        raw = v;
        error = null;
      }
    else
      {
        value = null;
        raw = null;
        error = "expected boolean (`true` or `false`)";
      };

  # --- Hooks (PreUp, PostUp, PreDown, PostDown) ---

  checkHooks =
    v:
    let
      rawList =
        if isString v then
          [ v ]
        else if isList v then
          v
        else
          null;
    in
    if rawList == null then
      {
        items = null;
        errors = [ "expected a single-line shell command string or list of strings" ];
      }
    else
      let
        checkOne =
          item:
          if !isString item then
            "hook command must be a string"
          else if lib.strings.trim item == "" then
            "hook command cannot be empty"
          else
            (str.singleLine item).error;
        errs = filter (e: e != null) (map checkOne rawList);
      in
      {
        items = rawList;
        errors = errs;
      };

  # --- FilePath (PrivateKeyFile, PresharedKeyFile) ---

  checkFilePath =
    v:
    let
      s =
        if isString v then
          v
        else if isPath v || (builtins.isAttrs v && v ? outPath) then
          "${v}"
        else
          null;
    in
    if s == null then
      {
        value = null;
        error = "expected an absolute file path string";
      }
    else
      let
        sl = str.singleLine s;
      in
      if sl.error != null then
        {
          value = null;
          error = sl.error;
        }
      else if s == "" || !hasPrefix "/" s then
        {
          value = null;
          error = "key file path `${str.show s}` must be an absolute path starting with `/`";
        }
      else
        {
          value = s;
          error = null;
        };
in
{
  inherit
    checkInterfaceName
    checkBase64Key
    parseIPv4
    parseIPv6
    parseIP
    parseCIDR
    cidrHasHostBits
    cidrsOverlap
    normalizeCsvList
    checkPort
    checkMTU
    checkKeepalive
    checkEndpoint
    checkTable
    checkFwMark
    checkDNSList
    checkBool
    checkHooks
    checkFilePath
    isValidHostname
    ;
}
