# Eval-time validators for PostgreSQL GUC types and pg_hba.conf rules.
{ lib, schema }:
let
  str = import ./strings.nix { inherit lib; };
  inherit (builtins)
    attrNames
    elem
    filter
    isAttrs
    isBool
    isInt
    isList
    isString
    ;
  inherit (lib)
    concatMap
    concatStringsSep
    mapAttrsToList
    optional
    toLower
    ;

  # --- GUC value validators -------------------------------------------------

  boolValues = [
    "on"
    "off"
    "true"
    "false"
    "yes"
    "no"
    "1"
    "0"
  ];

  checkBool =
    _spec: s:
    let
      low = toLower (str.trim s);
    in
    if elem low boolValues then null else "expected a boolean (${str.oneOf boolValues})";

  checkInteger =
    spec: s:
    let
      unit = spec.unit or null;
      minV = if spec ? minVal && spec.minVal != null then str.toInt spec.minVal else null;
      maxV = if spec ? maxVal && spec.maxVal != null then str.toInt spec.maxVal else null;
      parsed =
        if str.isMemoryBaseUnit unit then
          str.parseMemoryValue unit s
        else if str.isTimeBaseUnit unit then
          str.parseTimeValue {
            baseUnit = unit;
            isReal = false;
          } s
        else
          let
            n = str.toInt s;
          in
          if n == null then
            {
              value = null;
              error = "expected an integer";
            }
          else
            {
              value = n;
              error = null;
            };
      unitSuffix = if unit != null then " ${unit}" else "";
    in
    if parsed.error != null then
      parsed.error
    else if minV != null && parsed.value < minV then
      "${toString parsed.value}${unitSuffix} is below minimum ${toString minV}${unitSuffix}"
    else if maxV != null && parsed.value > maxV then
      "${toString parsed.value}${unitSuffix} exceeds maximum ${toString maxV}${unitSuffix}"
    else
      null;

  checkReal =
    spec: s:
    let
      unit = spec.unit or null;
      minV = if spec ? minVal && spec.minVal != null then str.toFloat spec.minVal else null;
      maxV = if spec ? maxVal && spec.maxVal != null then str.toFloat spec.maxVal else null;
      parsed =
        if str.isTimeBaseUnit unit then
          str.parseTimeValue {
            baseUnit = unit;
            isReal = true;
          } s
        else
          let
            f = str.toFloat s;
          in
          if f == null then
            {
              value = null;
              error = "expected a floating-point number";
            }
          else
            {
              value = f;
              error = null;
            };
      unitSuffix = if unit != null then " ${unit}" else "";
    in
    if parsed.error != null then
      parsed.error
    else if minV != null && parsed.value < minV then
      "${toString parsed.value}${unitSuffix} is below minimum ${toString minV}${unitSuffix}"
    else if maxV != null && parsed.value > maxV then
      "${toString parsed.value}${unitSuffix} exceeds maximum ${toString maxV}${unitSuffix}"
    else
      null;

  checkEnum =
    spec: s:
    let
      vals = spec.enumVals or [ ];
      low = toLower (str.trim s);
      lowVals = map toLower vals;
    in
    if elem low lowVals then null else "expected one of ${str.oneOf vals}${str.didYouMean vals s}";

  # Special string GUC validators.
  checkListenAddresses =
    s:
    let
      t = str.trim s;
    in
    if t == "" || t == "*" then
      null
    else
      let
        items = map str.trim (lib.splitString "," t);
        checkItem =
          item:
          if item == "" then
            "contains an empty address in comma-separated list"
          else if item == "*" || str.isIPv4 item || str.isIPv6 item || str.isHostname item then
            null
          else
            "invalid listen address `${item}` (expected `*`, IPv4, IPv6, or hostname)";
        errs = filter (e: e != null) (map checkItem items);
      in
      if errs == [ ] then null else lib.head errs;

  validLogDestinations = [
    "stderr"
    "csvlog"
    "jsonlog"
    "syslog"
    "eventlog"
  ];

  checkLogDestination =
    s:
    let
      t = str.trim s;
    in
    if t == "" then
      "must specify at least one log destination (${str.oneOf validLogDestinations})"
    else
      let
        items = map (x: toLower (str.trim x)) (lib.splitString "," t);
        bad = filter (x: !(elem x validLogDestinations)) items;
      in
      if bad == [ ] then
        null
      else
        "invalid log destination `${lib.head bad}` (valid: ${str.oneOf validLogDestinations})${str.didYouMean validLogDestinations (lib.head bad)}";

  checkPreloadLibraries =
    s:
    let
      t = str.trim s;
    in
    if t == "" then
      null
    else
      let
        items = map str.trim (lib.splitString "," t);
        bad = filter (x: x == "") items;
      in
      if bad != [ ] then "contains an empty library entry" else null;

  specialStringValidators = {
    listen_addresses = checkListenAddresses;
    log_destination = checkLogDestination;
    shared_preload_libraries = checkPreloadLibraries;
    local_preload_libraries = checkPreloadLibraries;
    session_preload_libraries = checkPreloadLibraries;
  };

  checkString =
    spec: s:
    let
      canon = spec.canonical or "";
    in
    if specialStringValidators ? ${canon} then specialStringValidators.${canon} s else null;

  # Per-GUC warnings.
  warnGuc =
    spec: s:
    let
      canon = spec.canonical or "";
    in
    if canon == "password_encryption" && toLower (str.trim s) == "md5" then
      "md5 password encryption is deprecated; prefer `scram-sha-256`"
    else
      null;

  gucTypes = {
    bool = {
      check = checkBool;
      warn = warnGuc;
    };
    integer = {
      check = checkInteger;
      warn = warnGuc;
    };
    real = {
      check = checkReal;
      warn = warnGuc;
    };
    enum = {
      check = checkEnum;
      warn = warnGuc;
    };
    string = {
      check = checkString;
      warn = warnGuc;
    };
  };

  # --- pg_hba.conf rule validator & renderer --------------------------------

  hbaTypes = [
    "local"
    "host"
    "hostssl"
    "hostnossl"
    "hostgssenc"
    "hostnogssenc"
  ];

  hbaMethods = [
    "trust"
    "reject"
    "scram-sha-256"
    "md5"
    "password"
    "peer"
    "ident"
    "cert"
    "ldap"
    "pam"
    "gss"
    "sspi"
    "bsd"
    "radius"
  ];

  checkHbaAddress =
    addr:
    let
      a = str.trim addr;
    in
    if a == "" then
      "address must not be empty"
    else if
      elem (toLower a) [
        "all"
        "samehost"
        "samenet"
      ]
    then
      null
    else if str.isCIDR a || str.isIPv4 a || str.isIPv6 a || str.isHbaHostname a then
      null
    else
      "invalid pg_hba address `${a}` (expected CIDR, IPv4, IPv6, hostname, `all`, `samehost`, or `samenet`)";

  encodeHbaListField =
    fieldName: v:
    if isString v then
      let
        l = str.singleLine v;
      in
      if l.error != null then
        {
          value = null;
          error = "`${fieldName}`: ${l.error}";
        }
      else if str.trim v == "" then
        {
          value = null;
          error = "`${fieldName}` must not be empty";
        }
      else
        {
          value = str.hbaQuote (str.trim v);
          error = null;
        }
    else if isList v then
      if v == [ ] then
        {
          value = null;
          error = "`${fieldName}` list must not be empty";
        }
      else
        let
          nonStrings = filter (x: !isString x) v;
        in
        if nonStrings != [ ] then
          {
            value = null;
            error = "`${fieldName}` list elements must be strings";
          }
        else
          let
            lineErrs = filter (x: (str.singleLine x).error != null) v;
            emptyErrs = filter (x: str.trim x == "") v;
          in
          if lineErrs != [ ] then
            {
              value = null;
              error = "`${fieldName}`: ${(str.singleLine (lib.head lineErrs)).error}";
            }
          else if emptyErrs != [ ] then
            {
              value = null;
              error = "`${fieldName}` list must not contain empty strings";
            }
          else
            {
              value = concatStringsSep "," (map (x: str.hbaQuote (str.trim x)) v);
              error = null;
            }
    else
      {
        value = null;
        error = "`${fieldName}` must be a string or list of strings";
      };

  encodeHbaOptions =
    opts:
    if opts == null || opts == { } then
      {
        rendered = "";
        errors = [ ];
      }
    else if !isAttrs opts then
      {
        rendered = "";
        errors = [ "`options` must be an attribute set of key = value pairs" ];
      }
    else
      let
        items = mapAttrsToList (
          k: v:
          let
            kLine = str.singleLine k;
            vStr =
              if isString v then
                v
              else if isBool v then
                if v then "1" else "0"
              else if isInt v then
                toString v
              else
                null;
          in
          if kLine.error != null then
            {
              part = null;
              error = "option `${k}`: ${kLine.error}";
            }
          else if !(str.matches "[A-Za-z_][A-Za-z0-9_-]*" k) then
            {
              part = null;
              error = "invalid auth option name `${k}`";
            }
          else if vStr == null then
            {
              part = null;
              error = "option `${k}` value must be a string, int, or bool";
            }
          else
            let
              vLine = str.singleLine vStr;
            in
            if vLine.error != null then
              {
                part = null;
                error = "option `${k}`: ${vLine.error}";
              }
            else
              {
                part = "${k}=${str.hbaQuote vStr}";
                error = null;
              }
        ) opts;
        errs = concatMap (i: optional (i.error != null) i.error) items;
        parts = concatMap (i: optional (i.part != null) i.part) items;
      in
      {
        rendered = concatStringsSep " " parts;
        errors = errs;
      };

  checkHbaRule =
    rule:
    if !isAttrs rule then
      {
        line = null;
        normalized = null;
        errors = [ "rule must be an attribute set `{ type, database, user, address?, method, options? }`" ];
        warnings = [ ];
      }
    else
      let
        allowedKeys = [
          "type"
          "database"
          "user"
          "address"
          "method"
          "options"
        ];
        unknownKeys = filter (k: !(elem k allowedKeys)) (attrNames rule);
        unknownErrs = map (
          k: "unknown pg_hba rule attribute `${k}`${str.didYouMean allowedKeys k}"
        ) unknownKeys;

        rType = rule.type or null;
        typeErrs =
          if rType == null then
            [ "missing required attribute `type`" ]
          else if !isString rType then
            [ "`type` must be a string" ]
          else if !(elem rType hbaTypes) then
            [
              "invalid connection type `${rType}` (expected one of ${str.oneOf hbaTypes})${str.didYouMean hbaTypes rType}"
            ]
          else
            [ ];

        dbRes =
          if !(rule ? database) || rule.database == null then
            {
              value = null;
              error = "missing required attribute `database`";
            }
          else
            encodeHbaListField "database" rule.database;

        userRes =
          if !(rule ? user) || rule.user == null then
            {
              value = null;
              error = "missing required attribute `user`";
            }
          else
            encodeHbaListField "user" rule.user;

        rawAddr = rule.address or null;
        addrErrs =
          if typeErrs != [ ] then
            [ ]
          else if rType == "local" then
            optional (
              rawAddr != null
            ) "`address` is not allowed on `local` rules (Unix domain sockets have no IP address)"
          else if rawAddr == null then
            [ "missing required attribute `address` for `${rType}` rule" ]
          else if !isString rawAddr then
            [ "`address` must be a string" ]
          else
            let
              l = str.singleLine rawAddr;
            in
            if l.error != null then
              [ "`address`: ${l.error}" ]
            else
              let
                e = checkHbaAddress rawAddr;
              in
              optional (e != null) e;

        rMethod = rule.method or null;
        methodErrs =
          if rMethod == null then
            [ "missing required attribute `method`" ]
          else if !isString rMethod then
            [ "`method` must be a string" ]
          else if !(elem rMethod hbaMethods) then
            [
              "invalid auth method `${rMethod}` (expected one of ${str.oneOf hbaMethods})${str.didYouMean hbaMethods rMethod}"
            ]
          else
            optional (
              typeErrs == [ ] && rMethod == "peer" && rType != "local"
            ) "`peer` authentication is only valid for `local` connections, not `${rType}`"
            ++ optional (
              typeErrs == [ ] && rMethod == "cert" && rType != "hostssl"
            ) "`cert` authentication is only valid for `hostssl` connections, not `${rType}`";

        optsRes = encodeHbaOptions (rule.options or null);

        errors =
          unknownErrs
          ++ typeErrs
          ++ optional (dbRes.error != null) dbRes.error
          ++ optional (userRes.error != null) userRes.error
          ++ addrErrs
          ++ methodErrs
          ++ optsRes.errors;

        warnings =
          optional (rMethod == "md5") "`md5` authentication is deprecated; prefer `scram-sha-256`"
          ++ optional (
            typeErrs == [ ] && rMethod == "ident" && rType == "local"
          ) "`ident` on `local` connections is treated as `peer` by PostgreSQL; prefer `peer` explicitly"
          ++ optional (
            rMethod == "trust"
            && rType != "local"
            && rawAddr != null
            && isString rawAddr
            && !str.isLoopbackAddress rawAddr
          ) "`trust` authentication on non-loopback address `${rawAddr}` allows passwordless access";

        addrPart = if rType == "local" then "" else " ${str.trim rawAddr}";
        optPart = if optsRes.rendered == "" then "" else " ${optsRes.rendered}";
        line =
          if errors == [ ] then
            "${rType} ${dbRes.value} ${userRes.value}${addrPart} ${rMethod}${optPart}"
          else
            null;
      in
      {
        inherit line errors warnings;
        normalized =
          if errors == [ ] then
            {
              type = rType;
              database = dbRes.value;
              user = userRes.value;
              address = if rType == "local" then null else str.trim rawAddr;
              method = rMethod;
            }
          else
            null;
      };
in
{
  inherit
    gucTypes
    hbaTypes
    hbaMethods
    checkHbaRule
    ;
}
