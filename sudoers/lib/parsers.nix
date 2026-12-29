# Value parsers and renderers for sudoers Defaults options.
{
  lib,
  schema,
  str,
}:
let
  inherit (builtins)
    elem
    isAttrs
    isBool
    isFloat
    isInt
    isList
    isPath
    isString
    typeOf
    ;
  inherit (lib)
    concatStringsSep
    hasPrefix
    ;

  coerceString =
    v:
    if isString v then
      {
        value = v;
        error = null;
      }
    else if isPath v || (isAttrs v && v ? outPath) then
      {
        value = "${v}";
        error = null;
      }
    else
      {
        value = null;
        error = "expected a string (got ${typeOf v})";
      };

  checkPath =
    pathKind: val:
    if pathKind == "path" then
      if !hasPrefix "/" val then "must be an absolute path starting with `/`" else null
    else if pathKind == "chpath" then
      if !hasPrefix "/" val && !hasPrefix "~" val && val != "*" then
        "must start with `/`, `~`, or be `*`"
      else
        null
    else
      null;

  # Validate a single Defaults entry `{ name, op, value }` where:
  #   op in [ "set" "negate" "add" "remove" ]
  # Returns `{ error, rendered }`.
  checkDefault =
    {
      name,
      op,
      value,
    }:
    if !(schema.defaults ? ${name}) then
      {
        error = "unknown Defaults option `${str.show name}`${str.didYouMean schema.defaultNames name}";
        rendered = null;
      }
    else
      let
        spec = schema.defaults.${name};
        ty = spec.type;
      in
      if op == "negate" then
        if !spec.negatable then
          {
            error = "Defaults option `${name}` (type `${ty}`) cannot be negated with `!`";
            rendered = null;
          }
        else
          {
            error = null;
            rendered = "!${name}";
          }
      else if (op == "add" || op == "remove") && ty != "list" then
        {
          error = "operator `${
            if op == "add" then "+=" else "-="
          }` is only valid for list Defaults options, not `${name}` (type `${ty}`)";
          rendered = null;
        }
      else if ty == "flag" then
        if isBool value then
          {
            error = null;
            rendered = if value then name else "!${name}";
          }
        else
          {
            error = "flag option `${name}` expects a boolean (`true` or `false`), got ${typeOf value}";
            rendered = null;
          }
      else if isBool value then
        if !value then
          if spec.negatable then
            {
              error = null;
              rendered = "!${name}";
            }
          else
            {
              error = "Defaults option `${name}` (type `${ty}`) cannot be disabled with `false`";
              rendered = null;
            }
        else if spec.bareAllowed then
          {
            error = null;
            rendered = name;
          }
        else
          {
            error = "Defaults option `${name}` (type `${ty}`) requires a value and cannot be set to `true`";
            rendered = null;
          }
      else if ty == "int" then
        let
          s =
            if isInt value then
              toString value
            else if isString value then
              value
            else
              null;
        in
        if s == null then
          {
            error = "option `${name}` expects a 32-bit signed integer (got ${typeOf value})";
            rendered = null;
          }
        else if (str.singleLine s).error != null then
          {
            error = "option `${name}` ${(str.singleLine s).error}";
            rendered = null;
          }
        else if !str.isInt32 s then
          {
            error = "invalid 32-bit signed integer `${str.show s}` for `${name}`";
            rendered = null;
          }
        else
          {
            error = null;
            rendered = "${name}=${s}";
          }
      else if ty == "uint" then
        let
          s =
            if isInt value then
              toString value
            else if isString value then
              value
            else
              null;
        in
        if s == null then
          {
            error = "option `${name}` expects a 32-bit unsigned integer (got ${typeOf value})";
            rendered = null;
          }
        else if (str.singleLine s).error != null then
          {
            error = "option `${name}` ${(str.singleLine s).error}";
            rendered = null;
          }
        else if !str.isUint32 s then
          {
            error = "invalid 32-bit unsigned integer `${str.show s}` for `${name}`";
            rendered = null;
          }
        else
          {
            error = null;
            rendered = "${name}=${s}";
          }
      else if ty == "mode" then
        let
          c = coerceString value;
        in
        if c.error != null then
          {
            error = "option `${name}` expects an octal mode string (${c.error})";
            rendered = null;
          }
        else if (str.singleLine c.value).error != null then
          {
            error = "option `${name}` ${(str.singleLine c.value).error}";
            rendered = null;
          }
        else if !str.isOctalMode c.value then
          {
            error = "invalid octal mode `${str.show c.value}` for `${name}` (expected e.g. `0022` or `0600`)";
            rendered = null;
          }
        else
          {
            error = null;
            rendered = "${name}=${c.value}";
          }
      else if ty == "logfac" then
        if !isString value then
          {
            error = "option `${name}` expects a syslog facility string or boolean (got ${typeOf value})";
            rendered = null;
          }
        else if (str.singleLine value).error != null then
          {
            error = "option `${name}` ${(str.singleLine value).error}";
            rendered = null;
          }
        else if !elem value schema.enums.syslog_facility then
          {
            error = "invalid syslog facility `${str.show value}` for `${name}` (expected one of: ${str.oneOf schema.enums.syslog_facility})${str.didYouMean schema.enums.syslog_facility value}";
            rendered = null;
          }
        else
          {
            error = null;
            rendered = "${name}=${value}";
          }
      else if ty == "logpri" then
        if !isString value then
          {
            error = "option `${name}` expects a syslog priority string (got ${typeOf value})";
            rendered = null;
          }
        else if (str.singleLine value).error != null then
          {
            error = "option `${name}` ${(str.singleLine value).error}";
            rendered = null;
          }
        else if !elem value schema.enums.syslog_priority then
          {
            error = "invalid syslog priority `${str.show value}` for `${name}` (expected one of: ${str.oneOf schema.enums.syslog_priority})${str.didYouMean schema.enums.syslog_priority value}";
            rendered = null;
          }
        else
          {
            error = null;
            rendered = "${name}=${value}";
          }
      else if ty == "tuple" then
        let
          allowed = spec.values;
        in
        if !isString value then
          {
            error = "option `${name}` expects one of: ${str.oneOf allowed} (got ${typeOf value})";
            rendered = null;
          }
        else if (str.singleLine value).error != null then
          {
            error = "option `${name}` ${(str.singleLine value).error}";
            rendered = null;
          }
        else if !elem value allowed then
          {
            error = "invalid value `${str.show value}` for `${name}` (expected one of: ${str.oneOf allowed})${str.didYouMean allowed value}";
            rendered = null;
          }
        else
          {
            error = null;
            rendered = "${name}=${value}";
          }
      else if ty == "timespec" then
        let
          s =
            if isInt value || isFloat value then
              toString value
            else if isString value then
              value
            else
              null;
        in
        if s == null then
          {
            error = "option `${name}` expects a number of minutes (got ${typeOf value})";
            rendered = null;
          }
        else if (str.singleLine s).error != null then
          {
            error = "option `${name}` ${(str.singleLine s).error}";
            rendered = null;
          }
        else if !str.isTimespec s then
          {
            error = "invalid timespec `${str.show s}` for `${name}` (expected minutes, e.g. `0`, `15`, `-1`, `0.5`)";
            rendered = null;
          }
        else
          {
            error = null;
            rendered = "${name}=${s}";
          }
      else if ty == "timeout" then
        let
          s =
            if isInt value then
              toString value
            else if isString value then
              value
            else
              null;
        in
        if s == null then
          {
            error = "option `${name}` expects a timeout duration or integer seconds (got ${typeOf value})";
            rendered = null;
          }
        else if (str.singleLine s).error != null then
          {
            error = "option `${name}` ${(str.singleLine s).error}";
            rendered = null;
          }
        else if !str.isTimeout s then
          {
            error = "invalid timeout `${str.show s}` for `${name}` (expected e.g. `300`, `5m`, `1h30m`)";
            rendered = null;
          }
        else
          {
            error = null;
            rendered = "${name}=${s}";
          }
      else if ty == "rlimit" then
        let
          s =
            if isInt value then
              toString value
            else if isString value then
              value
            else
              null;
        in
        if s == null then
          {
            error = "option `${name}` expects an rlimit string or integer (got ${typeOf value})";
            rendered = null;
          }
        else if (str.singleLine s).error != null then
          {
            error = "option `${name}` ${(str.singleLine s).error}";
            rendered = null;
          }
        else if !str.isRlimit s then
          {
            error = "invalid rlimit `${str.show s}` for `${name}` (expected `user`, `default`, `<n|infinity>`, or `<soft>,<hard>`)";
            rendered = null;
          }
        else
          {
            error = null;
            rendered = "${name}=${str.formatDefaultsValue s}";
          }
      else if ty == "list" then
        let
          opStr =
            if op == "add" then
              "+="
            else if op == "remove" then
              "-="
            else
              "=";
          itemsRes =
            if isString value then
              if (str.singleLine value).error != null then
                {
                  error = "option `${name}` ${(str.singleLine value).error}";
                  joined = null;
                }
              else if value == "" then
                {
                  error = "option `${name}` value must not be empty (use `false` to clear `${name}`)";
                  joined = null;
                }
              else
                {
                  error = null;
                  joined = value;
                }
            else if isList value then
              if value == [ ] then
                {
                  error = "option `${name}` list must not be empty (use `false` to clear `${name}`)";
                  joined = null;
                }
              else if !lib.all isString value then
                {
                  error = "option `${name}` list elements must all be strings";
                  joined = null;
                }
              else
                let
                  badLine = lib.findFirst (s: (str.singleLine s).error != null) null value;
                  emptyElem = lib.findFirst (s: s == "") null value;
                in
                if badLine != null then
                  {
                    error = "option `${name}` element ${(str.singleLine badLine).error}";
                    joined = null;
                  }
                else if emptyElem != null then
                  {
                    error = "option `${name}` list must not contain empty strings";
                    joined = null;
                  }
                else
                  {
                    error = null;
                    joined = concatStringsSep " " value;
                  }
            else
              {
                error = "list option `${name}` expects a string, list of strings, or `{ set?, add?, remove? }` (got ${typeOf value})";
                joined = null;
              };
        in
        if itemsRes.error != null then
          {
            error = itemsRes.error;
            rendered = null;
          }
        else
          {
            error = null;
            rendered = "${name}${opStr}${str.quoteValue itemsRes.joined}";
          }
      else
        # str (and plugin)
        let
          c = coerceString value;
        in
        if c.error != null then
          {
            error = "option `${name}` ${c.error}";
            rendered = null;
          }
        else if (str.singleLine c.value).error != null then
          {
            error = "option `${name}` ${(str.singleLine c.value).error}";
            rendered = null;
          }
        else if c.value == "" then
          {
            error = "option `${name}` must not be an empty string${lib.optionalString spec.negatable " (use `false` to unset)"}";
            rendered = null;
          }
        else
          let
            pathErr = if spec ? path then checkPath spec.path c.value else null;
          in
          if pathErr != null then
            {
              error = "option `${name}` ${pathErr} (got `${str.show c.value}`)";
              rendered = null;
            }
          else
            {
              error = null;
              rendered = "${name}=${str.formatDefaultsValue c.value}";
            };
in
{
  inherit checkDefault;
}
