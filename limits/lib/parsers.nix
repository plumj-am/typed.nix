# Field and value parsers for PAM limits.conf(5) entries.
{
  lib,
  schema,
}:
let
  str = import ./strings.nix { inherit lib; };
  inherit (builtins)
    attrNames
    elem
    elemAt
    isString
    match
    typeOf
    ;
  inherit (lib)
    hasPrefix
    optionalString
    substring
    toIntBase10
    toLower
    ;

  # Strip leading zeros from a digit-only string, preserving "0".
  stripZeros =
    digits:
    let
      m = match "0*([0-9]+)" digits;
    in
    if m == null then digits else elemAt m 0;

  # Parse a decimal integer string into a Nix 64-bit signed int, or null on overflow.
  maxInt64Str = "9223372036854775807";
  minInt64AbsStr = "9223372036854775808";
  maxUint32Str = "4294967295";

  fitsUnsignedBound =
    boundStr: digits:
    let
      norm = stripZeros digits;
      len = builtins.stringLength norm;
      boundLen = builtins.stringLength boundStr;
    in
    len < boundLen || (len == boundLen && norm <= boundStr);

  safeToInt =
    raw:
    let
      isNeg = hasPrefix "-" raw;
      digits = if isNeg then substring 1 (builtins.stringLength raw - 1) raw else raw;
      bound = if isNeg then minInt64AbsStr else maxInt64Str;
    in
    if fitsUnsignedBound bound digits then toIntBase10 raw else null;

  parseRange =
    {
      label,
      prefix,
      raw,
    }:
    let
      body = if prefix == "" then raw else substring 1 (builtins.stringLength raw - 1) raw;
      m = match "([0-9]*):([0-9]*)" body;
    in
    if m == null then
      {
        error = "invalid ${label} range `${str.show raw}` (expected ${prefix}<min>:<max>, ${prefix}<min>:, or ${prefix}:<max>)";
        meta = null;
      }
    else
      let
        minStr = elemAt m 0;
        maxStr = elemAt m 1;
        minOverflow = minStr != "" && !(fitsUnsignedBound maxUint32Str minStr);
        maxOverflow = maxStr != "" && !(fitsUnsignedBound maxUint32Str maxStr);
      in
      if minStr == "" && maxStr == "" then
        {
          error = "invalid ${label} range `${str.show raw}` (must specify at least a minimum or maximum)";
          meta = null;
        }
      else if minOverflow || maxOverflow then
        {
          error = "invalid ${label} range `${str.show raw}`: value exceeds maximum 32-bit ${label} (${maxUint32Str})";
          meta = null;
        }
      else if minStr != "" && maxStr != "" && toIntBase10 minStr > toIntBase10 maxStr then
        {
          error = "invalid ${label} range `${str.show raw}`: minimum (${minStr}) exceeds maximum (${maxStr})";
          meta = null;
        }
      else
        {
          error = null;
          meta = {
            kind = "${label}Range";
            isPercent = false;
          };
        };

  parseDomain =
    raw:
    if !isString raw then
      {
        error = "expected a string, got ${typeOf raw}";
        meta = null;
      }
    else
      let
        line = str.singleLine raw;
      in
      if line.error != null then
        {
          error = line.error;
          meta = null;
        }
      else if raw == "" then
        {
          error = "domain must not be empty";
          meta = null;
        }
      else if str.hasWhitespace raw then
        {
          error = "domain `${str.show raw}` must not contain whitespace";
          meta = null;
        }
      else if str.hasComment raw then
        {
          error = "domain `${str.show raw}` must not contain `#` (comment delimiter)";
          meta = null;
        }
      else if raw == "*" then
        {
          error = null;
          meta = {
            kind = "wildcard";
            isPercent = false;
          };
        }
      else if raw == "%" then
        {
          error = null;
          meta = {
            kind = "allLogins";
            isPercent = true;
          };
        }
      else if hasPrefix "%:" raw then
        if str.matches "%:[0-9]+" raw then
          {
            error = null;
            meta = {
              kind = "percentGid";
              isPercent = true;
            };
          }
        else
          {
            error = "invalid `%:<gid>` domain `${str.show raw}` (expected non-negative numeric gid)";
            meta = null;
          }
      else if hasPrefix "%" raw then
        if lib.hasInfix ":" raw then
          {
            error = "range syntax is not supported for `%group` domain `${str.show raw}` (use `%:<gid>` for a single gid)";
            meta = null;
          }
        else if str.matches "%[A-Za-z0-9._][A-Za-z0-9._-]*" raw then
          {
            error = null;
            meta = {
              kind = "percentGroup";
              isPercent = true;
            };
          }
        else
          {
            error = "invalid `%group` domain `${str.show raw}`";
            meta = null;
          }
      else if hasPrefix "@" raw then
        if lib.hasInfix ":" raw then
          parseRange {
            label = "gid";
            prefix = "@";
            inherit raw;
          }
        else if str.matches "@[0-9]+" raw then
          {
            error = null;
            meta = {
              kind = "gid";
              isPercent = false;
            };
          }
        else if str.matches "@[A-Za-z0-9._][A-Za-z0-9._-]*" raw then
          {
            error = null;
            meta = {
              kind = "group";
              isPercent = false;
            };
          }
        else
          {
            error = "invalid `@group`/`@gid` domain `${str.show raw}`";
            meta = null;
          }
      else if lib.hasInfix ":" raw then
        parseRange {
          label = "uid";
          prefix = "";
          inherit raw;
        }
      else if str.matches "[0-9]+" raw then
        {
          error = null;
          meta = {
            kind = "uid";
            isPercent = false;
          };
        }
      else if str.matches "[A-Za-z0-9._][A-Za-z0-9._-]*" raw then
        {
          error = null;
          meta = {
            kind = "user";
            isPercent = false;
          };
        }
      else
        {
          error = "invalid domain `${str.show raw}` (expected `*`, user, `@group`, `%group`, `%`, uid, `@gid`, or `min:max` range)";
          meta = null;
        };

  parseType =
    raw:
    if !isString raw then
      "expected a string, got ${typeOf raw}"
    else if elem raw schema.types then
      null
    else
      "unknown limit type `${str.show raw}` (expected one of: ${str.oneOf schema.types})${str.didYouMean schema.types raw}";

  parseItem =
    raw:
    if !isString raw then
      "expected a string, got ${typeOf raw}"
    else if schema.items ? ${raw} then
      null
    else
      "unknown limit item `${str.show raw}`${str.didYouMean (attrNames schema.items) raw}";

  unlimitedSet = schema.unlimitedKeywords;

  values = {
    rlimitUint =
      spec: raw:
      let
        lower = toLower raw;
        allowUnlim = spec.allowUnlimited or false;
      in
      if raw == "" then
        {
          error = "value must not be empty";
          isUnlimited = false;
          numericValue = null;
        }
      else if str.hasWhitespace raw then
        {
          error = "value `${str.show raw}` must not contain whitespace";
          isUnlimited = false;
          numericValue = null;
        }
      else if allowUnlim && elem lower unlimitedSet then
        {
          error = null;
          isUnlimited = true;
          numericValue = null;
        }
      else if str.matches "[0-9]+" raw then
        let
          n = safeToInt raw;
        in
        if n == null then
          {
            error = "value `${str.show raw}` exceeds maximum supported 64-bit integer";
            isUnlimited = false;
            numericValue = null;
          }
        else
          {
            error = null;
            isUnlimited = false;
            numericValue = n;
          }
      else if str.matches "-[0-9]+" raw then
        {
          error = "expected a non-negative integer${optionalString allowUnlim " (or one of: ${str.oneOf unlimitedSet})"}";
          isUnlimited = false;
          numericValue = null;
        }
      else
        {
          error = "expected a non-negative integer${optionalString allowUnlim " or one of: ${str.oneOf unlimitedSet}"}";
          isUnlimited = false;
          numericValue = null;
        };

    intRange =
      spec: raw:
      let
        lower = toLower raw;
        rangeStr = "[${toString spec.min}, ${toString spec.max}]";
      in
      if raw == "" then
        {
          error = "value must not be empty";
          isUnlimited = false;
          numericValue = null;
        }
      else if str.hasWhitespace raw then
        {
          error = "value `${str.show raw}` must not contain whitespace";
          isUnlimited = false;
          numericValue = null;
        }
      else if elem lower unlimitedSet && !(str.matches "-[0-9]+" raw) then
        {
          error = "`${raw}` is not allowed for this item (expected an integer in ${rangeStr})";
          isUnlimited = false;
          numericValue = null;
        }
      else if str.matches "-?[0-9]+" raw then
        let
          n = safeToInt raw;
        in
        if n == null || n < spec.min || n > spec.max then
          {
            error = "value ${raw} is out of range ${rangeStr}";
            isUnlimited = false;
            numericValue = null;
          }
        else
          {
            error = null;
            isUnlimited = false;
            numericValue = n;
          }
      else
        {
          error = "expected an integer in ${rangeStr}";
          isUnlimited = false;
          numericValue = null;
        };

    absPath =
      _spec: raw:
      let
        line = str.singleLine raw;
      in
      if line.error != null then
        {
          error = line.error;
          isUnlimited = false;
          numericValue = null;
        }
      else if raw == "" then
        {
          error = "path must not be empty";
          isUnlimited = false;
          numericValue = null;
        }
      else if str.hasWhitespace raw then
        {
          error = "path `${str.show raw}` must not contain whitespace";
          isUnlimited = false;
          numericValue = null;
        }
      else if str.hasComment raw then
        {
          error = "path `${str.show raw}` must not contain `#`";
          isUnlimited = false;
          numericValue = null;
        }
      else if !hasPrefix "/" raw then
        {
          error = "expected an absolute path starting with `/`";
          isUnlimited = false;
          numericValue = null;
        }
      else
        {
          error = null;
          isUnlimited = false;
          numericValue = null;
        };
  };
in
{
  inherit
    parseDomain
    parseType
    parseItem
    values
    ;
}
