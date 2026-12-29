# Pure Nix value parsers and validators for Docker `daemon.json` options.
{ lib }:
let
  str = import ../../lib/strings.nix { inherit lib; };

  inherit (builtins)
    all
    attrNames
    elem
    elemAt
    filter
    foldl'
    isAttrs
    isBool
    isInt
    isList
    isPath
    isString
    length
    listToAttrs
    match
    stringLength
    typeOf
    ;
  inherit (lib)
    concatMap
    hasInfix
    hasPrefix
    imap0
    mapAttrs
    mapAttrsToList
    optional
    splitString
    toLower
    ;

  isPathLike = v: isPath v || (isAttrs v && v ? outPath);
  isPlainAttrs = v: isAttrs v && !(v ? outPath);

  asString =
    v:
    if isString v then
      v
    else if isPathLike v then
      "${v}"
    else
      null;

  ok = value: {
    inherit value;
    errors = [ ];
    warnings = [ ];
  };

  okWarn = value: warnings: {
    inherit value warnings;
    errors = [ ];
  };

  err = message: {
    value = null;
    errors = [ message ];
    warnings = [ ];
  };

  typeName =
    v:
    if v == null then
      "null"
    else if isPlainAttrs v then
      "attribute set"
    else if isPathLike v then
      "path"
    else
      typeOf v;

  # --- IPv4 / IPv6 / CIDR helpers -------------------------------------------

  isValidOctet =
    s:
    let
      m = match "([0-9]+)" s;
    in
    if m == null then
      false
    else if stringLength s > 1 && hasPrefix "0" s then
      false
    else if stringLength s > 3 then
      false
    else
      let
        n = builtins.fromJSON s;
      in
      n >= 0 && n <= 255;

  isValidIpv4 =
    s:
    let
      parts = splitString "." s;
    in
    length parts == 4 && all isValidOctet parts;

  isHexGroup = s: match "[0-9a-fA-F]{1,4}" s != null;

  isValidIpv6 =
    s:
    if s == "" || hasInfix ":::" s then
      false
    else
      let
        halves = splitString "::" s;
      in
      if length halves > 2 then
        false
      else
        let
          hasCompression = length halves == 2;
          parseSide = part: if part == "" then [ ] else splitString ":" part;
          left = parseSide (elemAt halves 0);
          right = if hasCompression then parseSide (elemAt halves 1) else [ ];
          # Handle IPv4-mapped trailing group (e.g. ::ffff:192.0.2.1).
          lastIsV4 =
            let
              tailList =
                if right != [ ] then
                  right
                else if !hasCompression && left != [ ] then
                  left
                else
                  [ ];
            in
            tailList != [ ] && isValidIpv4 (lib.last tailList);
          checkGroups =
            gs: allowTailV4:
            if gs == [ ] then
              true
            else if allowTailV4 then
              all isHexGroup (lib.init gs) && isValidIpv4 (lib.last gs)
            else
              all isHexGroup gs;
          leftOk = checkGroups left (!hasCompression && lastIsV4);
          rightOk = checkGroups right (hasCompression && lastIsV4);
          groupCount = length left + length right + (if lastIsV4 then 1 else 0);
        in
        leftOk && rightOk && (if hasCompression then groupCount <= 7 else groupCount == 8);

  isValidIp = s: isValidIpv4 s || isValidIpv6 s;

  parseCidr =
    s:
    let
      parts = splitString "/" s;
    in
    if length parts != 2 then
      {
        ok = false;
        family = null;
        prefix = null;
        error = "expected CIDR notation `address/prefix`";
      }
    else
      let
        addr = elemAt parts 0;
        pStr = elemAt parts 1;
        pMatch = match "([0-9]+)" pStr;
      in
      if pMatch == null || (stringLength pStr > 1 && hasPrefix "0" pStr) || stringLength pStr > 3 then
        {
          ok = false;
          family = null;
          prefix = null;
          error = "invalid CIDR prefix length `${pStr}`";
        }
      else
        let
          prefix = builtins.fromJSON pStr;
        in
        if isValidIpv4 addr then
          if prefix >= 0 && prefix <= 32 then
            {
              ok = true;
              family = "ipv4";
              inherit prefix;
              error = null;
            }
          else
            {
              ok = false;
              family = "ipv4";
              inherit prefix;
              error = "IPv4 CIDR prefix length ${toString prefix} must be between 0 and 32";
            }
        else if isValidIpv6 addr then
          if prefix >= 0 && prefix <= 128 then
            {
              ok = true;
              family = "ipv6";
              inherit prefix;
              error = null;
            }
          else
            {
              ok = false;
              family = "ipv6";
              inherit prefix;
              error = "IPv6 CIDR prefix length ${toString prefix} must be between 0 and 128";
            }
        else
          {
            ok = false;
            family = null;
            prefix = null;
            error = "invalid IP address `${addr}` in CIDR";
          };

  isValidPortStr =
    s:
    let
      m = match "([0-9]+)" s;
    in
    if m == null || stringLength s > 5 || (stringLength s > 1 && hasPrefix "0" s) then
      false
    else
      let
        n = builtins.fromJSON s;
      in
      n >= 1 && n <= 65535;

  isValidHostname =
    s:
    s != ""
    && stringLength s <= 253
    && (
      let
        labels = splitString "." (lib.removeSuffix "." s);
      in
      all (l: match "[a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?" l != null) labels
    );

  # Validate host:port, [ipv6]:port, or :port (when allowEmptyHost is true).
  checkHostPort =
    allowEmptyHost: s:
    let
      v6Match = match "\\[([0-9a-fA-F:.]+)]:([0-9]+)" s;
    in
    if v6Match != null then
      let
        host = elemAt v6Match 0;
        port = elemAt v6Match 1;
      in
      if !isValidIpv6 host then
        "invalid IPv6 address `${host}`"
      else if !isValidPortStr port then
        "invalid port `${port}` (must be 1..65535)"
      else
        null
    else
      let
        parts = splitString ":" s;
      in
      if length parts != 2 then
        "expected `host:port` or `[ipv6]:port`"
      else
        let
          host = elemAt parts 0;
          port = elemAt parts 1;
        in
        if host == "" && !allowEmptyHost then
          "host must not be empty"
        else if host != "" && !isValidIpv4 host && !isValidHostname host then
          "invalid host `${host}`"
        else if !isValidPortStr port then
          "invalid port `${port}` (must be 1..65535)"
        else
          null;

  # --- Primitive & specialized parsers --------------------------------------

  checkBool = _spec: v: if isBool v then ok v else err "expected a boolean, got ${typeName v}";

  checkInt = _spec: v: if isInt v then ok v else err "expected an integer, got ${typeName v}";

  checkNonNegInt =
    _spec: v:
    if !isInt v then
      err "expected a non-negative integer, got ${typeName v}"
    else if v < 0 then
      err "${toString v}: must be >= 0"
    else
      ok v;

  checkPort =
    _spec: v:
    if !isInt v then
      err "expected a port integer (0..65535), got ${typeName v}"
    else if v < 0 || v > 65535 then
      err "${toString v}: port must be between 0 and 65535"
    else
      ok v;

  checkOomScoreAdjust =
    _spec: v:
    if !isInt v then
      err "expected an integer (-1000..1000), got ${typeName v}"
    else if v < -1000 || v > 1000 then
      err "${toString v}: must be between -1000 and 1000"
    else
      ok v;

  checkString =
    _spec: v:
    let
      s = asString v;
    in
    if s == null then err "expected a string, got ${typeName v}" else ok s;

  checkAbsPath =
    _spec: v:
    let
      s = asString v;
    in
    if s == null then
      err "expected an absolute path string, got ${typeName v}"
    else if s == "" then
      err "path must not be empty"
    else if !hasPrefix "/" s then
      err "`${str.show s}`: must be an absolute path starting with `/`"
    else
      ok s;

  checkAbsPathList =
    _spec: v:
    if !isList v then
      err "expected a list of absolute paths, got ${typeName v}"
    else
      let
        checked = imap0 (
          i: elemVal:
          let
            r = checkAbsPath { } elemVal;
          in
          r
          // {
            errors = map (e: "element #${toString (i + 1)}: ${e}") r.errors;
          }
        ) v;
        errs = concatMap (r: r.errors) checked;
      in
      if errs != [ ] then
        {
          value = null;
          errors = errs;
          warnings = [ ];
        }
      else
        ok (map (r: r.value) checked);

  checkStringList =
    _spec: v:
    if !isList v then
      err "expected a list of strings, got ${typeName v}"
    else
      let
        checked = imap0 (
          i: elemVal:
          let
            s = asString elemVal;
          in
          if s == null then
            err "element #${toString (i + 1)}: expected a string, got ${typeName elemVal}"
          else
            ok s
        ) v;
        errs = concatMap (r: r.errors) checked;
      in
      if errs != [ ] then
        {
          value = null;
          errors = errs;
          warnings = [ ];
        }
      else
        ok (map (r: r.value) checked);

  checkStringMap =
    _spec: v:
    if !isPlainAttrs v then
      err "expected an attribute set of strings, got ${typeName v}"
    else
      let
        entries = mapAttrsToList (
          k: val:
          let
            s = asString val;
          in
          if s == null then
            {
              name = k;
              value = null;
              errors = [ "`${k}`: expected a string, got ${typeName val}" ];
            }
          else
            {
              name = k;
              value = s;
              errors = [ ];
            }
        ) v;
        errs = concatMap (e: e.errors) entries;
      in
      if errs != [ ] then
        {
          value = null;
          errors = errs;
          warnings = [ ];
        }
      else
        ok (
          listToAttrs (
            map (e: {
              inherit (e) name value;
            }) entries
          )
        );

  checkBoolMap =
    _spec: v:
    if !isPlainAttrs v then
      err "expected an attribute set of booleans, got ${typeName v}"
    else
      let
        errs = concatMap (
          k:
          let
            val = v.${k};
          in
          optional (!isBool val) "`${k}`: expected a boolean, got ${typeName val}"
        ) (attrNames v);
      in
      if errs != [ ] then
        {
          value = null;
          errors = errs;
          warnings = [ ];
        }
      else
        ok v;

  checkNestedStringMap =
    _spec: v:
    if !isPlainAttrs v then
      err "expected an attribute set of string maps, got ${typeName v}"
    else
      let
        entries = mapAttrsToList (
          k: val:
          let
            r = checkStringMap { } val;
          in
          {
            name = k;
            inherit (r) value;
            errors = map (e: "`${k}`: ${e}") r.errors;
          }
        ) v;
        errs = concatMap (e: e.errors) entries;
      in
      if errs != [ ] then
        {
          value = null;
          errors = errs;
          warnings = [ ];
        }
      else
        ok (
          listToAttrs (
            map (e: {
              inherit (e) name value;
            }) entries
          )
        );

  checkEnum =
    spec: v:
    if !isString v then
      err "expected a string (${str.oneOf spec.values}), got ${typeName v}"
    else
      let
        ci = (spec.key or "") == "log-level";
        norm = if ci then toLower v else v;
      in
      if elem norm spec.values then
        ok v
      else
        err "`${str.show v}`: expected one of ${str.oneOf spec.values}${str.didYouMean spec.values norm}";

  deprecatedStorageDrivers = [
    "aufs"
    "devicemapper"
    "overlay"
  ];

  checkStorageDriver =
    spec: v:
    if !isString v then
      err "expected a storage driver string, got ${typeName v}"
    else if elem v spec.values then
      if elem v deprecatedStorageDrivers then
        okWarn v [ "`${v}` storage driver is deprecated; prefer `overlay2`" ]
      else
        ok v
    else
      err "`${str.show v}`: unknown storage driver (expected one of ${str.oneOf spec.values}${str.didYouMean spec.values v})";

  checkLogDriver =
    spec: v:
    if !isString v then
      err "expected a log driver string, got ${typeName v}"
    else if v == "" then
      err "log-driver must not be empty"
    else if elem v spec.values then
      ok v
    else if hasInfix ":" v || hasInfix "/" v then
      # Docker allows logging driver plugins referenced as image/plugin names.
      ok v
    else
      err "`${str.show v}`: unknown log driver (expected one of ${str.oneOf spec.values} or a plugin name${str.didYouMean spec.values v})";

  checkIp =
    _spec: v:
    if !isString v then
      err "expected an IP address string, got ${typeName v}"
    else if !isValidIp v then
      err "`${str.show v}`: invalid IP address"
    else
      ok v;

  checkIpv4 =
    _spec: v:
    if !isString v then
      err "expected an IPv4 address string, got ${typeName v}"
    else if !isValidIpv4 v then
      err "`${str.show v}`: invalid IPv4 address"
    else
      ok v;

  checkIpv6 =
    _spec: v:
    if !isString v then
      err "expected an IPv6 address string, got ${typeName v}"
    else if !isValidIpv6 v then
      err "`${str.show v}`: invalid IPv6 address"
    else
      ok v;

  checkIpList =
    _spec: v:
    if !isList v then
      err "expected a list of IP addresses, got ${typeName v}"
    else
      let
        errs = concatMap (
          pair:
          let
            i = pair.i;
            x = pair.x;
          in
          if !isString x then
            [ "element #${toString (i + 1)}: expected an IP address string, got ${typeName x}" ]
          else if !isValidIp x then
            [ "element #${toString (i + 1)}: `${str.show x}` is not a valid IP address" ]
          else
            [ ]
        ) (imap0 (i: x: { inherit i x; }) v);
      in
      if errs != [ ] then
        {
          value = null;
          errors = errs;
          warnings = [ ];
        }
      else
        ok v;

  checkCidrV4 =
    _spec: v:
    if !isString v then
      err "expected an IPv4 CIDR string, got ${typeName v}"
    else
      let
        r = parseCidr v;
      in
      if !r.ok then
        err "`${str.show v}`: ${r.error}"
      else if r.family != "ipv4" then
        err "`${str.show v}`: expected an IPv4 CIDR, got IPv6"
      else
        ok v;

  checkCidrV6 =
    _spec: v:
    if !isString v then
      err "expected an IPv6 CIDR string, got ${typeName v}"
    else
      let
        r = parseCidr v;
      in
      if !r.ok then
        err "`${str.show v}`: ${r.error}"
      else if r.family != "ipv6" then
        err "`${str.show v}`: expected an IPv6 CIDR, got IPv4"
      else
        ok v;

  checkHost =
    h:
    if !isString h then
      "expected a string, got ${typeName h}"
    else if h == "" then
      "host must not be empty"
    else if hasInfix "://" h then
      let
        m = match "([a-zA-Z0-9]+)://(.*)" h;
      in
      if m == null then
        "`${str.show h}`: malformed host URI"
      else
        let
          proto = toLower (elemAt m 0);
          addr = elemAt m 1;
        in
        if proto == "unix" then
          null
        else if proto == "fd" then
          null
        else if proto == "tcp" then
          if addr == "" then
            "`${str.show h}`: tcp host address must not be empty"
          else
            let
              e = checkHostPort true addr;
            in
            if e != null then "`${str.show h}`: ${e}" else null
        else if proto == "npipe" then
          null
        else
          "`${str.show h}`: unsupported protocol `${proto}` (expected `unix`, `tcp`, `fd`, or `npipe`)"
    else
      let
        e = checkHostPort true h;
      in
      if e != null then "`${str.show h}`: ${e}" else null;

  checkHostList =
    _spec: v:
    if !isList v then
      err "expected a list of daemon host URIs, got ${typeName v}"
    else
      let
        errs = concatMap (
          pair:
          let
            e = checkHost pair.x;
          in
          optional (e != null) "element #${toString (pair.i + 1)}: ${e}"
        ) (imap0 (i: x: { inherit i x; }) v);
      in
      if errs != [ ] then
        {
          value = null;
          errors = errs;
          warnings = [ ];
        }
      else
        ok v;

  checkMetricsAddr =
    _spec: v:
    if !isString v then
      err "expected a `host:port` string, got ${typeName v}"
    else if v == "" then
      ok v
    else
      let
        e = checkHostPort true v;
      in
      if e != null then err "`${str.show v}`: ${e}" else ok v;

  checkMirrorList =
    _spec: v:
    if !isList v then
      err "expected a list of mirror URLs, got ${typeName v}"
    else
      let
        checkOne =
          i: x:
          if !isString x then
            [ "element #${toString (i + 1)}: expected a URL string, got ${typeName x}" ]
          else if !(hasPrefix "http://" x || hasPrefix "https://" x) then
            [ "element #${toString (i + 1)}: `${str.show x}` must use `http://` or `https://`" ]
          else if hasInfix "?" x || hasInfix "#" x then
            [ "element #${toString (i + 1)}: `${str.show x}` must not contain query or fragment" ]
          else
            let
              m = match "https?://([^/]+)(/.*)?" x;
            in
            if m == null || elemAt m 0 == "" then
              [ "element #${toString (i + 1)}: `${str.show x}` has an empty host" ]
            else
              [ ];
        errs = concatMap (p: checkOne p.i p.x) (imap0 (i: x: { inherit i x; }) v);
      in
      if errs != [ ] then
        {
          value = null;
          errors = errs;
          warnings = [ ];
        }
      else
        ok v;

  checkInsecureRegistryList =
    _spec: v:
    if !isList v then
      err "expected a list of host/CIDR strings, got ${typeName v}"
    else
      let
        checkOne =
          i: x:
          if !isString x then
            [ "element #${toString (i + 1)}: expected a string, got ${typeName x}" ]
          else if x == "" then
            [ "element #${toString (i + 1)}: must not be empty" ]
          else if hasPrefix "http://" x || hasPrefix "https://" x then
            [
              "element #${toString (i + 1)}: `${str.show x}` should be a host[:port] or CIDR without a URL scheme"
            ]
          else if hasInfix "/" x then
            let
              r = parseCidr x;
            in
            optional (!r.ok) "element #${toString (i + 1)}: `${str.show x}`: ${r.error}"
          else if hasInfix ":" x then
            let
              e = checkHostPort false x;
            in
            optional (e != null) "element #${toString (i + 1)}: `${str.show x}`: ${e}"
          else if !isValidIpv4 x && !isValidHostname x then
            [ "element #${toString (i + 1)}: `${str.show x}` is not a valid hostname, IP, or CIDR" ]
          else
            [ ];
        errs = concatMap (p: checkOne p.i p.x) (imap0 (i: x: { inherit i x; }) v);
      in
      if errs != [ ] then
        {
          value = null;
          errors = errs;
          warnings = [ ];
        }
      else
        ok v;

  checkDnsSearchList =
    _spec: v:
    if !isList v then
      err "expected a list of DNS search domains, got ${typeName v}"
    else
      let
        checkOne =
          i: x:
          if !isString x then
            [ "element #${toString (i + 1)}: expected a string, got ${typeName x}" ]
          else if x == "." || isValidHostname x then
            [ ]
          else
            [ "element #${toString (i + 1)}: `${str.show x}` is not a valid DNS search domain" ];
        errs = concatMap (p: checkOne p.i p.x) (imap0 (i: x: { inherit i x; }) v);
      in
      if errs != [ ] then
        {
          value = null;
          errors = errs;
          warnings = [ ];
        }
      else
        ok v;

  checkExecOpts =
    _spec: v:
    if !isList v then
      err "expected a list of `key=value` strings, got ${typeName v}"
    else
      let
        checkOne =
          i: x:
          if !isString x then
            {
              errors = [ "element #${toString (i + 1)}: expected a string, got ${typeName x}" ];
              warnings = [ ];
            }
          else
            let
              m = match "([^=]+)=(.+)" x;
            in
            if m == null then
              {
                errors = [ "element #${toString (i + 1)}: `${str.show x}` must be formatted as `opt=value`" ];
                warnings = [ ];
              }
            else
              let
                k = toLower (lib.strings.trim (elemAt m 0));
                val = lib.strings.trim (elemAt m 1);
              in
              if k == "" || val == "" then
                {
                  errors = [ "element #${toString (i + 1)}: `${str.show x}` must be formatted as `opt=value`" ];
                  warnings = [ ];
                }
              else if k == "native.cgroupdriver" then
                if
                  elem val [
                    "cgroupfs"
                    "systemd"
                  ]
                then
                  {
                    errors = [ ];
                    warnings = [ ];
                  }
                else
                  {
                    errors = [
                      "element #${toString (i + 1)}: `native.cgroupdriver` must be `cgroupfs` or `systemd`, got `${val}`"
                    ];
                    warnings = [ ];
                  }
              else if k == "isolation" then
                {
                  errors = [ "element #${toString (i + 1)}: option `isolation` is only supported on Windows" ];
                  warnings = [ ];
                }
              else
                {
                  errors = [
                    "element #${toString (i + 1)}: unknown Linux exec-opt `${k}` (supported: `native.cgroupdriver`)"
                  ];
                  warnings = [ ];
                };
        results = imap0 checkOne v;
        errs = concatMap (r: r.errors) results;
        warns = concatMap (r: r.warnings) results;
      in
      if errs != [ ] then
        {
          value = null;
          errors = errs;
          warnings = [ ];
        }
      else
        okWarn v warns;

  checkLabelList =
    _spec: v:
    if !isList v then
      err "expected a list of `key=value` strings, got ${typeName v}"
    else
      let
        st =
          foldl'
            (
              acc: pair:
              let
                i = pair.i;
                x = pair.x;
              in
              if !isString x then
                acc
                // {
                  errors = acc.errors ++ [ "element #${toString (i + 1)}: expected a string, got ${typeName x}" ];
                }
              else
                let
                  m = match "([^=]+)=(.*)" x;
                in
                if m == null then
                  acc
                  // {
                    errors = acc.errors ++ [ "element #${toString (i + 1)}: `${str.show x}` must be `key=value`" ];
                  }
                else
                  let
                    k = elemAt m 0;
                    val = elemAt m 1;
                  in
                  if acc.seen ? ${k} && acc.seen.${k} != val then
                    acc
                    // {
                      errors = acc.errors ++ [
                        "conflicting values for key `${k}`: `${acc.seen.${k}}` vs `${val}`"
                      ];
                    }
                  else
                    acc
                    // {
                      seen = acc.seen // {
                        ${k} = val;
                      };
                    }
            )
            {
              seen = { };
              errors = [ ];
            }
            (imap0 (i: x: { inherit i x; }) v);
      in
      if st.errors != [ ] then
        {
          value = null;
          errors = st.errors;
          warnings = [ ];
        }
      else
        ok v;

  isUint32Literal =
    s:
    match "0[xX][0-9a-fA-F]{1,8}" s != null
    || (match "[0-9]+" s != null && stringLength s <= 10 && (stringLength s < 10 || s <= "4294967295"));

  checkFwmark =
    _spec: v:
    if !isString v then
      err "expected a firewall mark string (`<mark>` or `<mark>/<mask>`), got ${typeName v}"
    else if v == "" then
      ok v
    else
      let
        parts = splitString "/" v;
      in
      if length parts > 2 then
        err "`${str.show v}`: expected `<mark>` or `<mark>/<mask>`"
      else if !isUint32Literal (elemAt parts 0) then
        err "`${str.show v}`: invalid 32-bit unsigned mark `${elemAt parts 0}`"
      else if length parts == 2 && !isUint32Literal (elemAt parts 1) then
        err "`${str.show v}`: invalid 32-bit unsigned mask `${elemAt parts 1}`"
      else
        ok v;

  checkApiVersion =
    _spec: v:
    if !isString v then
      err "expected an API version string (e.g. `1.40`), got ${typeName v}"
    else if hasPrefix "v" (toLower v) then
      err "`${str.show v}`: API version must not have a `v` prefix"
    else if match "[0-9]+[.][0-9]+" v == null then
      err "`${str.show v}`: expected `<major>.<minor>` (e.g. `1.40`)"
    else if lib.versionOlder v "1.24" then
      err "`${str.show v}`: minimum supported API version is `1.24`"
    else
      ok v;

  checkSeccompProfile =
    _spec: v:
    let
      s = asString v;
    in
    if s == null then
      err "expected `builtin`, `unconfined`, or an absolute path, got ${typeName v}"
    else if
      elem s [
        "builtin"
        "unconfined"
      ]
      || hasPrefix "/" s
    then
      ok s
    else
      err "`${str.show s}`: must be `builtin`, `unconfined`, or an absolute path";

  checkMemBytes =
    _spec: v:
    if !isString v then
      err "expected a byte-size string (e.g. `64M`, `128m`, `1g`), got ${typeName v} (Docker rejects bare integers for `default-shm-size`)"
    else if match "[0-9]+([.][0-9]+)?([kKmMgGtTpP][iI]?[bB]?|[bB])?" v == null then
      err "`${str.show v}`: invalid byte size (expected e.g. `64M`, `128MiB`, `1g`)"
    else
      ok v;

  # --- Nested structured parsers --------------------------------------------

  checkAddressPools =
    _spec: v:
    if !isList v then
      err "expected a list of `{ base, size }` pool objects, got ${typeName v}"
    else
      let
        poolKeys = [
          "base"
          "size"
        ];
        checkPool =
          i: pool:
          let
            pfx = "pool #${toString (i + 1)}: ";
          in
          if !isPlainAttrs pool then
            [ "${pfx}expected an attribute set `{ base, size }`, got ${typeName pool}" ]
          else
            let
              unknown = filter (k: !elem k poolKeys) (attrNames pool);
              unknownErrs = map (k: "${pfx}unknown key `${k}`${str.didYouMean poolKeys k}") unknown;
              baseErrs =
                if !(pool ? base) then
                  [ "${pfx}missing required key `base`" ]
                else if !isString pool.base then
                  [ "${pfx}`base`: expected a CIDR string, got ${typeName pool.base}" ]
                else
                  let
                    c = parseCidr pool.base;
                  in
                  optional (!c.ok) "${pfx}`base`: `${str.show pool.base}`: ${c.error}";
              sizeErrs =
                if !(pool ? size) then
                  [ "${pfx}missing required key `size`" ]
                else if !isInt pool.size then
                  [ "${pfx}`size`: expected an integer prefix length, got ${typeName pool.size}" ]
                else if pool ? base && isString pool.base && (parseCidr pool.base).ok then
                  let
                    c = parseCidr pool.base;
                    maxBits = if c.family == "ipv4" then 32 else 128;
                  in
                  if pool.size < c.prefix || pool.size > maxBits then
                    [
                      "${pfx}`size` (${toString pool.size}) must be between base prefix (${toString c.prefix}) and ${toString maxBits}"
                    ]
                  else
                    [ ]
                else if pool.size < 1 || pool.size > 128 then
                  [ "${pfx}`size` (${toString pool.size}) must be between 1 and 128" ]
                else
                  [ ];
            in
            unknownErrs ++ baseErrs ++ sizeErrs;
        errs = concatMap (p: checkPool p.i p.x) (imap0 (i: x: { inherit i x; }) v);
      in
      if errs != [ ] then
        {
          value = null;
          errors = errs;
          warnings = [ ];
        }
      else
        ok v;

  runtimeKeys = [
    "path"
    "runtimeArgs"
    "runtimeType"
    "options"
  ];

  checkRuntimes =
    _spec: v:
    if !isPlainAttrs v then
      err "expected an attribute set mapping runtime names to runtime configs, got ${typeName v}"
    else
      let
        checkOne =
          rName: cfg:
          let
            pfx = "runtime `${rName}`: ";
          in
          if rName == "" then
            {
              value = null;
              errors = [ "runtime name must not be empty" ];
            }
          else if rName == "runc" then
            {
              value = null;
              errors = [ "${pfx}cannot override the built-in `runc` runtime" ];
            }
          else if !isPlainAttrs cfg then
            {
              value = null;
              errors = [ "${pfx}expected an attribute set, got ${typeName cfg}" ];
            }
          else
            let
              unknown = filter (k: !elem k runtimeKeys) (attrNames cfg);
              unknownErrs = map (k: "${pfx}unknown key `${k}`${str.didYouMean runtimeKeys k}") unknown;

              hasPath = cfg ? path && cfg.path != null;
              hasArgs = cfg ? runtimeArgs && cfg.runtimeArgs != null;
              hasType = cfg ? runtimeType && cfg.runtimeType != null;
              hasOpts = cfg ? options && cfg.options != null;

              mixErrs =
                optional (
                  (hasPath || hasArgs) && (hasType || hasOpts)
                ) "${pfx}`path`/`runtimeArgs` cannot be combined with `runtimeType`/`options`"
                ++ optional (!hasPath && !hasType) "${pfx}must specify either `path` or `runtimeType`";

              pathStr = if hasPath then asString cfg.path else null;
              pathErrs =
                if !hasPath then
                  [ ]
                else if pathStr == null then
                  [ "${pfx}`path`: expected a string or path, got ${typeName cfg.path}" ]
                else if pathStr == "" then
                  [ "${pfx}`path`: must not be empty" ]
                else
                  [ ];

              argsRes = if hasArgs then checkStringList { } cfg.runtimeArgs else ok null;
              argsErrs = map (e: "${pfx}`runtimeArgs`: ${e}") argsRes.errors;

              typeErrs =
                if !hasType then
                  [ ]
                else if !isString cfg.runtimeType then
                  [ "${pfx}`runtimeType`: expected a string, got ${typeName cfg.runtimeType}" ]
                else if cfg.runtimeType == "" then
                  [ "${pfx}`runtimeType`: must not be empty" ]
                else
                  [ ];

              optsErrs =
                if !hasOpts then
                  [ ]
                else if !isPlainAttrs cfg.options then
                  [ "${pfx}`options`: expected an attribute set, got ${typeName cfg.options}" ]
                else
                  [ ];

              allErrs = unknownErrs ++ mixErrs ++ pathErrs ++ argsErrs ++ typeErrs ++ optsErrs;
              normalized =
                lib.optionalAttrs hasPath { path = pathStr; }
                // lib.optionalAttrs hasArgs { runtimeArgs = argsRes.value; }
                // lib.optionalAttrs hasType { inherit (cfg) runtimeType; }
                // lib.optionalAttrs hasOpts { inherit (cfg) options; };
            in
            {
              value = if allErrs == [ ] then normalized else null;
              errors = allErrs;
            };

        checked = mapAttrs checkOne v;
        errs = concatMap (k: checked.${k}.errors) (attrNames checked);
      in
      if errs != [ ] then
        {
          value = null;
          errors = errs;
          warnings = [ ];
        }
      else
        ok (mapAttrs (_: r: r.value) checked);

  ulimitKeys = [
    "Name"
    "Hard"
    "Soft"
  ];
  ulimitKeysLower = map toLower ulimitKeys;

  checkUlimits =
    _spec: v:
    if !isPlainAttrs v then
      err "expected an attribute set mapping ulimit names to `{ Name, Hard, Soft }`, got ${typeName v}"
    else
      let
        checkOne =
          uName: cfg:
          let
            pfx = "ulimit `${uName}`: ";
          in
          if !isPlainAttrs cfg then
            [ "${pfx}expected an attribute set `{ Name, Hard, Soft }`, got ${typeName cfg}" ]
          else
            let
              byLower = listToAttrs (
                map (k: {
                  name = toLower k;
                  value = cfg.${k};
                }) (attrNames cfg)
              );
              unknown = filter (k: !elem (toLower k) ulimitKeysLower) (attrNames cfg);
              unknownErrs = map (k: "${pfx}unknown key `${k}`${str.didYouMean ulimitKeys k}") unknown;
              nameErrs =
                if byLower ? name && !isString byLower.name then
                  [ "${pfx}`Name`: expected a string, got ${typeName byLower.name}" ]
                else
                  [ ];
              hardErrs =
                if !(byLower ? hard) then
                  [ "${pfx}missing required key `Hard`" ]
                else if !isInt byLower.hard then
                  [ "${pfx}`Hard`: expected an integer, got ${typeName byLower.hard}" ]
                else if byLower.hard < -1 then
                  [ "${pfx}`Hard`: must be >= -1" ]
                else
                  [ ];
              softErrs =
                if !(byLower ? soft) then
                  [ "${pfx}missing required key `Soft`" ]
                else if !isInt byLower.soft then
                  [ "${pfx}`Soft`: expected an integer, got ${typeName byLower.soft}" ]
                else if byLower.soft < -1 then
                  [ "${pfx}`Soft`: must be >= -1" ]
                else
                  [ ];
              orderErrs = optional (
                byLower ? hard
                && byLower ? soft
                && isInt byLower.hard
                && isInt byLower.soft
                && byLower.hard >= 0
                && byLower.soft > byLower.hard
              ) "${pfx}`Soft` (${toString byLower.soft}) must not exceed `Hard` (${toString byLower.hard})";
            in
            unknownErrs ++ nameErrs ++ hardErrs ++ softErrs ++ orderErrs;
        errs = concatMap (k: checkOne k v.${k}) (attrNames v);
      in
      if errs != [ ] then
        {
          value = null;
          errors = errs;
          warnings = [ ];
        }
      else
        ok v;

  proxyKeys = [
    "http-proxy"
    "https-proxy"
    "no-proxy"
  ];

  checkProxies =
    _spec: v:
    if !isPlainAttrs v then
      err "expected an attribute set (`http-proxy`, `https-proxy`, `no-proxy`), got ${typeName v}"
    else
      let
        unknown = filter (k: !elem k proxyKeys) (attrNames v);
        unknownErrs = map (k: "unknown proxy key `${k}`${str.didYouMean proxyKeys k}") unknown;
        typeErrs = concatMap (
          k:
          optional (elem k proxyKeys && !isString v.${k}) "`${k}`: expected a string, got ${typeName v.${k}}"
        ) (attrNames v);
        errs = unknownErrs ++ typeErrs;
      in
      if errs != [ ] then
        {
          value = null;
          errors = errs;
          warnings = [ ];
        }
      else
        ok v;

  nriKeys = [
    "enable"
    "plugin-path"
    "plugin-config-path"
    "socket-path"
  ];

  checkNriOpts =
    _spec: v:
    if !isPlainAttrs v then
      err "expected an attribute set (`enable`, `plugin-path`, `plugin-config-path`, `socket-path`), got ${typeName v}"
    else
      let
        unknown = filter (k: !elem k nriKeys) (attrNames v);
        unknownErrs = map (k: "unknown key `${k}`${str.didYouMean nriKeys k}") unknown;
        enableErrs = optional (
          v ? enable && !isBool v.enable
        ) "`enable`: expected a boolean, got ${typeName v.enable}";
        pathFields = [
          "plugin-path"
          "plugin-config-path"
          "socket-path"
        ];
        pathErrs = concatMap (
          k: if v ? ${k} then map (e: "`${k}`: ${e}") (checkAbsPath { } v.${k}).errors else [ ]
        ) pathFields;
        errs = unknownErrs ++ enableErrs ++ pathErrs;
        normalized = mapAttrs (k: val: if elem k pathFields then asString val else val) v;
      in
      if errs != [ ] then
        {
          value = null;
          errors = errs;
          warnings = [ ];
        }
      else
        ok normalized;

  extKeys = [
    "enable"
    "disable"
    "dirs"
    "configs"
  ];

  isValidExtensionId =
    s: isString s && match "[a-z0-9]+(-[a-z0-9]+)*([.][a-z0-9]+(-[a-z0-9]+)*)+[.]v[0-9]+" s != null;

  checkExtensions =
    _spec: v:
    if !isPlainAttrs v then
      err "expected an attribute set (`enable`, `disable`, `dirs`, `configs`), got ${typeName v}"
    else
      let
        unknown = filter (k: !elem k extKeys) (attrNames v);
        unknownErrs = map (k: "unknown key `${k}`${str.didYouMean extKeys k}") unknown;
        enableRes = if v ? enable then checkStringList { } v.enable else ok [ ];
        disableRes = if v ? disable then checkStringList { } v.disable else ok [ ];
        dirsRes = if v ? dirs then checkAbsPathList { } v.dirs else ok [ ];
        checkIdList =
          field: ids:
          concatMap (
            id:
            optional (!isValidExtensionId id)
              "`${field}`: invalid extension id `${str.show id}` (expected versioned reverse-DNS name like `org.example.myext.v1`)"
          ) ids;
        enableIdErrs = if enableRes.errors == [ ] then checkIdList "enable" enableRes.value else [ ];
        disableIdErrs = if disableRes.errors == [ ] then checkIdList "disable" disableRes.value else [ ];
        overlapErrs =
          if enableRes.errors == [ ] && disableRes.errors == [ ] then
            concatMap (
              id: optional (elem id disableRes.value) "extension `${id}` cannot be in both `enable` and `disable`"
            ) enableRes.value
          else
            [ ];
        configsErrs =
          if !(v ? configs) then
            [ ]
          else if !isPlainAttrs v.configs then
            [ "`configs`: expected an attribute set of extension configs, got ${typeName v.configs}" ]
          else
            concatMap (
              id:
              optional (!isValidExtensionId id)
                "`configs`: invalid extension id `${str.show id}` (expected versioned reverse-DNS name like `org.example.myext.v1`)"
              ++ optional (
                !isPlainAttrs v.configs.${id}
              ) "`configs.${id}`: expected an attribute set, got ${typeName v.configs.${id}}"
            ) (attrNames v.configs);
        errs =
          unknownErrs
          ++ map (e: "`enable`: ${e}") enableRes.errors
          ++ enableIdErrs
          ++ map (e: "`disable`: ${e}") disableRes.errors
          ++ disableIdErrs
          ++ map (e: "`dirs`: ${e}") dirsRes.errors
          ++ overlapErrs
          ++ configsErrs;
        normalized =
          lib.optionalAttrs (v ? enable) { enable = enableRes.value; }
          // lib.optionalAttrs (v ? disable) { disable = disableRes.value; }
          // lib.optionalAttrs (v ? dirs) { dirs = dirsRes.value; }
          // lib.optionalAttrs (v ? configs) { inherit (v) configs; };
      in
      if errs != [ ] then
        {
          value = null;
          errors = errs;
          warnings = [ ];
        }
      else
        ok normalized;

  builderKeys = [
    "gc"
    "entitlements"
    "history"
  ];
  gcKeys = [
    "enabled"
    "policy"
    "defaultkeepstorage"
    "defaultreservedspace"
    "defaultmaxusedspace"
    "defaultminfreespace"
  ];
  gcRuleKeys = [
    "all"
    "filter"
    "keepstorage"
    "reservedspace"
    "maxusedspace"
    "minfreespace"
  ];
  entitlementKeys = [
    "network-host"
    "security-insecure"
    "device"
  ];
  historyKeys = [
    "maxage"
    "maxentries"
  ];

  checkBuilder =
    _spec: v:
    if !isPlainAttrs v then
      err "expected an attribute set (`gc`, `entitlements`, `history`), got ${typeName v}"
    else
      let
        unknownTop = filter (k: !elem (toLower k) builderKeys) (attrNames v);
        topErrs = map (k: "unknown key `${k}`${str.didYouMean builderKeys (toLower k)}") unknownTop;

        byLower = listToAttrs (
          map (k: {
            name = toLower k;
            value = v.${k};
          }) (attrNames v)
        );

        gcErrs =
          if !(byLower ? gc) then
            [ ]
          else if !isPlainAttrs byLower.gc then
            [ "`gc`: expected an attribute set, got ${typeName byLower.gc}" ]
          else
            let
              gc = byLower.gc;
              uGc = filter (k: !elem (toLower k) gcKeys) (attrNames gc);
              gcByLower = listToAttrs (
                map (k: {
                  name = toLower k;
                  value = gc.${k};
                }) (attrNames gc)
              );
              strFields = [
                "defaultkeepstorage"
                "defaultreservedspace"
                "defaultmaxusedspace"
                "defaultminfreespace"
              ];
              policyErrs =
                if !(gcByLower ? policy) then
                  [ ]
                else if !isList gcByLower.policy then
                  [ "`gc.policy`: expected a list of GC rule objects, got ${typeName gcByLower.policy}" ]
                else
                  concatMap (
                    pair:
                    let
                      pfx = "`gc.policy[${toString pair.i}]`: ";
                      rule = pair.x;
                    in
                    if !isPlainAttrs rule then
                      [ "${pfx}expected an attribute set, got ${typeName rule}" ]
                    else
                      let
                        uRule = filter (k: !elem (toLower k) gcRuleKeys) (attrNames rule);
                        rLower = listToAttrs (
                          map (k: {
                            name = toLower k;
                            value = rule.${k};
                          }) (attrNames rule)
                        );
                      in
                      map (k: "${pfx}unknown key `${k}`") uRule
                      ++ optional (rLower ? all && !isBool rLower.all) "${pfx}`all`: expected a boolean"
                      ++ optional (
                        rLower ? filter && !(isList rLower.filter || isPlainAttrs rLower.filter)
                      ) "${pfx}`filter`: expected a list of strings"
                      ++
                        concatMap
                          (fk: optional (rLower ? ${fk} && !isString rLower.${fk}) "${pfx}`${fk}`: expected a string")
                          [
                            "keepstorage"
                            "reservedspace"
                            "maxusedspace"
                            "minfreespace"
                          ]
                  ) (imap0 (i: x: { inherit i x; }) gcByLower.policy);
            in
            map (k: "`gc`: unknown key `${k}`") uGc
            ++ optional (gcByLower ? enabled && !isBool gcByLower.enabled) "`gc.enabled`: expected a boolean"
            ++ concatMap (
              fk: optional (gcByLower ? ${fk} && !isString gcByLower.${fk}) "`gc.${fk}`: expected a string"
            ) strFields
            ++ policyErrs;

        entErrs =
          if !(byLower ? entitlements) then
            [ ]
          else if !isPlainAttrs byLower.entitlements then
            [ "`entitlements`: expected an attribute set, got ${typeName byLower.entitlements}" ]
          else
            let
              ent = byLower.entitlements;
              uEnt = filter (k: !elem k entitlementKeys) (attrNames ent);
            in
            map (k: "`entitlements`: unknown key `${k}`${str.didYouMean entitlementKeys k}") uEnt
            ++ concatMap (
              k: optional (elem k entitlementKeys && !isBool ent.${k}) "`entitlements.${k}`: expected a boolean"
            ) (attrNames ent);

        histErrs =
          if !(byLower ? history) then
            [ ]
          else if !isPlainAttrs byLower.history then
            [ "`history`: expected an attribute set, got ${typeName byLower.history}" ]
          else
            let
              h = byLower.history;
              uH = filter (k: !elem (toLower k) historyKeys) (attrNames h);
              hLower = listToAttrs (
                map (k: {
                  name = toLower k;
                  value = h.${k};
                }) (attrNames h)
              );
            in
            map (k: "`history`: unknown key `${k}`") uH
            ++ optional (
              hLower ? maxage && !(isInt hLower.maxage || isString hLower.maxage)
            ) "`history.maxAge`: expected an integer or duration string"
            ++ optional (
              hLower ? maxentries && !isInt hLower.maxentries
            ) "`history.maxEntries`: expected an integer";

        errs = topErrs ++ gcErrs ++ entErrs ++ histErrs;
      in
      if errs != [ ] then
        {
          value = null;
          errors = errs;
          warnings = [ ];
        }
      else
        ok v;

  byType = {
    "bool" = checkBool;
    "int" = checkInt;
    "uint" = checkNonNegInt;
    "non-neg-int" = checkNonNegInt;
    "port" = checkPort;
    "oom-score-adjust" = checkOomScoreAdjust;
    "string" = checkString;
    "abs-path" = checkAbsPath;
    "abs-path-list" = checkAbsPathList;
    "string-list" = checkStringList;
    "string-map" = checkStringMap;
    "bool-map" = checkBoolMap;
    "nested-string-map" = checkNestedStringMap;
    "enum" = checkEnum;
    "storage-driver" = checkStorageDriver;
    "log-driver" = checkLogDriver;
    "ip" = checkIp;
    "ipv4" = checkIpv4;
    "ipv6" = checkIpv6;
    "ip-list" = checkIpList;
    "cidr-v4" = checkCidrV4;
    "cidr-v6" = checkCidrV6;
    "host-list" = checkHostList;
    "metrics-addr" = checkMetricsAddr;
    "mirror-list" = checkMirrorList;
    "insecure-registry-list" = checkInsecureRegistryList;
    "dns-search-list" = checkDnsSearchList;
    "exec-opts" = checkExecOpts;
    "label-list" = checkLabelList;
    "fwmark" = checkFwmark;
    "api-version" = checkApiVersion;
    "seccomp-profile" = checkSeccompProfile;
    "mem-bytes" = checkMemBytes;
    "address-pools" = checkAddressPools;
    "runtimes" = checkRuntimes;
    "ulimits" = checkUlimits;
    "proxies" = checkProxies;
    "nri-opts" = checkNriOpts;
    "extensions" = checkExtensions;
    "builder" = checkBuilder;
  };
in
{
  inherit
    byType
    isValidIp
    isValidIpv4
    isValidIpv6
    parseCidr
    ;
}
