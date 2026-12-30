# Type, enum, and format validators for containers.conf, storage.conf, and registries.conf.
{ lib }:
let
  str = import ../../lib/strings.nix { inherit lib; };
  inherit (builtins)
    attrNames
    elem
    elemAt
    filter
    isAttrs
    isBool
    isInt
    isList
    isPath
    isString
    match
    typeOf
    ;
  inherit (lib)
    concatMap
    hasPrefix
    imap0
    optional
    ;

  ok = {
    errors = [ ];
    warnings = [ ];
  };
  err = m: {
    errors = [ m ];
    warnings = [ ];
  };
  warn = m: {
    errors = [ ];
    warnings = [ m ];
  };

  isPathLike = v: isPath v || (isAttrs v && v ? outPath);
  asString = v: if isPathLike v then "${v}" else v;

  # Validate IPv4 (basic 4-octet range check) or IPv6 (hex/colon syntax).
  isValidIPv4 =
    s:
    let
      m = match "([0-9]+)\\.([0-9]+)\\.([0-9]+)\\.([0-9]+)" s;
      inByte = x: x >= 0 && x <= 255;
    in
    if m == null then
      false
    else
      let
        octets = map (o: lib.toIntBase10 o) m;
      in
      lib.all inByte octets;

  isValidIPv6 = s: str.matches "[0-9A-Fa-f:]+:[0-9A-Fa-f:]*" s;

  isValidIP = s: isValidIPv4 s || isValidIPv6 s;

  # Validate IPv4 or IPv6 CIDR (e.g. 10.88.0.0/16 or fd00::/64).
  parseCidr =
    s:
    let
      m = match "([^/]+)/([0-9]+)" s;
    in
    if m == null then
      null
    else
      let
        ip = elemAt m 0;
        prefix = lib.toIntBase10 (elemAt m 1);
      in
      if isValidIPv4 ip && prefix >= 0 && prefix <= 32 then
        {
          family = 4;
          inherit ip prefix;
        }
      else if isValidIPv6 ip && prefix >= 0 && prefix <= 128 then
        {
          family = 6;
          inherit ip prefix;
        }
      else
        null;

  # Check a single string value against format/values constraints in `spec`.
  checkStringFormat =
    spec: raw:
    let
      s = asString raw;
      line = str.singleLine s;
      fmt = spec.format or null;
      vals = spec.values or null;
    in
    if line.error != null then
      err "`${str.show s}`: ${line.error}"
    else if fmt == "namespace" then
      let
        allowed = vals != null && elem s vals;
        prefixed =
          hasPrefix "ns:" s
          || hasPrefix "container:" s
          || hasPrefix "auto:" s
          || hasPrefix "keep-id:" s
          || hasPrefix "pasta:" s;
      in
      if allowed || prefixed then
        ok
      else
        err "`${str.show s}`: expected one of ${str.oneOf vals} (or a `ns:`/`container:` prefix)${str.didYouMean vals s}"
    else if vals != null && !(elem s vals) then
      err "`${str.show s}`: expected one of ${str.oneOf vals}${str.didYouMean vals s}"
    else if fmt == "cidr" then
      if parseCidr s != null then
        ok
      else
        err "`${str.show s}`: expected a valid IPv4/IPv6 CIDR (e.g. `10.88.0.0/16`)"
    else if fmt == "size" then
      if s == "" || str.matches "[0-9]+([kKmMgGtTpPeE][iI]?[bB]?|[bB])?" s then
        ok
      else
        err "`${str.show s}`: expected a byte size (e.g. `64m`, `10g`, `1048576`)"
    else if fmt == "umask" then
      if str.matches "0?[0-7]{3}" s then
        ok
      else
        err "`${str.show s}`: expected a 3- or 4-digit octal umask (e.g. `0022`)"
    else if fmt == "octal" then
      if s == "private" || s == "shared" || str.matches "0?[0-7]{3,4}" s then
        ok
      else
        err "`${str.show s}`: expected an octal mode (e.g. `0755`), `private`, or `shared`"
    else if fmt == "boolString" then
      if s == "true" || s == "false" then
        ok
      else
        err "`${str.show s}`: expected `\"true\"` or `\"false\"`${str.didYouMean [ "true" "false" ] s}"
    else if fmt == "duration" then
      if s == "" || str.matches "([0-9]+(\\.[0-9]+)?(ns|us|µs|ms|s|m|h))+" s then
        ok
      else
        err "`${str.show s}`: expected a Go duration (e.g. `2s`, `500ms`, `1m30s`)"
    else if fmt == "tz" then
      if
        s == "" || s == "local" || s == "UTC" || str.matches "[A-Za-z0-9_+.-]+(/[A-Za-z0-9_+.-]+)*" s
      then
        ok
      else
        err "`${str.show s}`: expected `local`, `UTC`, or an IANA timezone (e.g. `America/New_York`)"
    else if fmt == "path" then
      if s == "" then
        err "path must not be empty"
      else if !(hasPrefix "/" s) && !(hasPrefix "$" s) then
        warn "`${str.show s}`: expected an absolute path"
      else
        ok
    else
      ok;

  checkListItem =
    spec: item:
    if !(isString item || isPathLike item) then
      err "list elements must be strings (got ${typeOf item})"
    else
      let
        s = asString item;
        line = str.singleLine s;
        itemFmt = spec.itemFormat or null;
        itemVals = spec.itemValues or null;
      in
      if line.error != null then
        err "`${str.show s}`: ${line.error}"
      else if itemVals != null && !(elem s itemVals) then
        err "`${str.show s}`: expected one of ${str.oneOf itemVals}${str.didYouMean itemVals s}"
      else if itemFmt == "ulimit" then
        if str.matches "[a-z]+=[0-9]+(:[0-9]+)?" s then
          ok
        else
          err "`${str.show s}`: expected `<type>=<soft>[:<hard>]` (e.g. `nofile=1024:2048`)"
      else if itemFmt == "ip" then
        if s == "none" || isValidIP s then
          ok
        else
          err "`${str.show s}`: expected an IPv4/IPv6 address or `none`"
      else
        ok;

  checkIntBounds =
    spec: v:
    let
      min = spec.min or null;
      max = spec.max or null;
      fmt = spec.format or null;
    in
    if fmt == "log_size_max" then
      if v >= 0 && v < 8192 then
        err "${toString v}: must be negative (unlimited) or >= 8192 bytes"
      else
        ok
    else if min != null && v < min then
      err "${toString v}: must be >= ${toString min}"
    else if max != null && v > max then
      err "${toString v}: must be <= ${toString max}"
    else
      ok;

  # Validate a table (attrset) against a field map `fieldsSpec`.
  checkTable =
    {
      context,
      fieldsSpec,
      value,
      subtables ? { },
    }:
    if !isAttrs value then
      {
        errors = [ "${context}: must be an attribute set (got ${typeOf value})" ];
        warnings = [ ];
      }
    else
      let
        known = attrNames fieldsSpec;
        results = map (
          k:
          let
            v = value.${k};
          in
          if v == null then
            ok
          else if !(fieldsSpec ? ${k}) then
            err "${context}.${k}: unknown key${str.didYouMean known k}"
          else
            let
              spec = fieldsSpec.${k};
              res = checkValue {
                path = "${context}.${k}";
                inherit spec subtables;
                value = v;
              };
              depWarn = optional (spec.deprecated or false) "${context}.${k}: option is deprecated in Podman";
            in
            {
              errors = res.errors;
              warnings = res.warnings ++ depWarn;
            }
        ) (attrNames value);
      in
      {
        errors = concatMap (r: r.errors) results;
        warnings = concatMap (r: r.warnings) results;
      };

  # Validate a single field value against `spec`.
  checkValue =
    {
      path,
      spec,
      value,
      subtables ? { },
    }:
    let
      t = spec.type;
      prefixErrs = r: {
        errors = map (m: "${path}: ${m}") r.errors;
        warnings = map (m: "${path}: ${m}") r.warnings;
      };
    in
    if value == null then
      ok
    else if t == "string" then
      if !(isString value || isPathLike value) then
        err "${path}: expected a string (got ${typeOf value})"
      else
        prefixErrs (checkStringFormat spec value)
    else if t == "cidr" then
      if !isString value then
        err "${path}: expected a CIDR string (got ${typeOf value})"
      else
        prefixErrs (checkStringFormat (spec // { format = "cidr"; }) value)
    else if t == "bool" then
      if !isBool value then err "${path}: expected a boolean (got ${typeOf value})" else ok
    else if t == "int" then
      if !isInt value then
        err "${path}: expected an integer (got ${typeOf value})"
      else
        prefixErrs (checkIntBounds spec value)
    else if t == "uint" then
      if !isInt value then
        err "${path}: expected a non-negative integer (got ${typeOf value})"
      else if value < 0 then
        err "${path}: ${toString value}: must be >= 0"
      else
        prefixErrs (checkIntBounds spec value)
    else if t == "octalMode" then
      if isInt value then
        if value < 0 then err "${path}: ${toString value}: must be >= 0" else ok
      else if isString value then
        prefixErrs (checkStringFormat (spec // { format = "octal"; }) value)
      else
        err "${path}: expected an integer or octal mode string (got ${typeOf value})"
    else if t == "stringList" then
      if !isList value then
        err "${path}: expected a list of strings (got ${typeOf value})"
      else
        let
          itemRes = map (checkListItem spec) value;
        in
        prefixErrs {
          errors = concatMap (r: r.errors) itemRes;
          warnings = concatMap (r: r.warnings) itemRes;
        }
    else if t == "stringMap" then
      if !isAttrs value then
        err "${path}: expected an attribute set of strings (got ${typeOf value})"
      else
        let
          badKeys = filter (k: !(isString value.${k} || isPathLike value.${k})) (attrNames value);
        in
        if badKeys != [ ] then
          err "${path}.${lib.head badKeys}: expected a string (got ${typeOf value.${lib.head badKeys}})"
        else
          ok
    else if t == "stringListMap" then
      if !isAttrs value then
        err "${path}: expected an attribute set of string lists (got ${typeOf value})"
      else
        let
          itemRes = map (
            k:
            let
              v = value.${k};
            in
            if !isList v then
              err "${path}.${k}: expected a list of strings (got ${typeOf v})"
            else
              let
                badItems = filter (x: !(isString x || isPathLike x)) v;
              in
              if badItems != [ ] then
                err "${path}.${k}: list elements must be strings (got ${typeOf (lib.head badItems)})"
              else
                ok
          ) (attrNames value);
        in
        {
          errors = concatMap (r: r.errors) itemRes;
          warnings = concatMap (r: r.warnings) itemRes;
        }
    else if t == "destinationMap" then
      if !isAttrs value then
        err "${path}: expected an attribute set of service destinations (got ${typeOf value})"
      else
        let
          destSpec = subtables."engine.service_destinations" or { };
          res = map (
            k:
            checkTable {
              context = "${path}.${k}";
              fieldsSpec = destSpec;
              value = value.${k};
            }
          ) (attrNames value);
        in
        {
          errors = concatMap (r: r.errors) res;
          warnings = concatMap (r: r.warnings) res;
        }
    else if t == "subnetPoolList" then
      if !isList value then
        err "${path}: expected a list of subnet pool attribute sets (got ${typeOf value})"
      else
        let
          poolSpec = subtables."network.default_subnet_pools" or { };
          res = imap0 (
            idx: item:
            checkTable {
              context = "${path}[${toString idx}]";
              fieldsSpec = poolSpec;
              value = item;
            }
          ) value;
        in
        {
          errors = concatMap (r: r.errors) res;
          warnings = concatMap (r: r.warnings) res;
        }
    else
      ok;
in
{
  inherit
    asString
    checkTable
    checkValue
    isPathLike
    isValidIP
    parseCidr
    ;
}
