# Field and line parsers for systemd `tmpfiles.d(5)` rules.
{ lib, schema }:
let
  str = import ../../lib/strings.nix { inherit lib; };

  inherit (builtins)
    attrNames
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
    optional
    stringToCharacters
    ;

  # Validate `%X` specifiers inside a string against `schema.specifiers`.
  checkSpecifiers =
    s:
    let
      chars = stringToCharacters s;
      len = length chars;
      step =
        idx:
        if idx >= len then
          null
        else if elemAt chars idx == "%" then
          if idx + 1 >= len then
            "trailing `%` without specifier character"
          else
            let
              next = elemAt chars (idx + 1);
            in
            if elem next schema.specifiers then step (idx + 2) else "unknown specifier `%${next}`"
        else
          step (idx + 1);
    in
    step 0;

  # Parse a raw `tmpfiles.d` line into up to 6 whitespace-separated fields
  # (respecting single/double quotes and backslash escapes) plus an optional
  # trailing argument string.
  parseLine =
    rawLine:
    let
      lineRes = str.singleLine rawLine;
    in
    if lineRes.error != null then
      {
        error = "rule line ${lineRes.error}";
      }
    else
      let
        chars = stringToCharacters rawLine;
        len = length chars;

        isWs = c: c == " " || c == "\t";

        skipWs = idx: if idx < len && isWs (elemAt chars idx) then skipWs (idx + 1) else idx;

        # Read one word starting at `start` (must not be whitespace).
        readWord =
          start:
          let
            go =
              idx: quote: acc: quoted:
              if idx >= len then
                if quote != null then
                  {
                    error = "unterminated `${quote}` quote";
                  }
                else
                  {
                    error = null;
                    word = acc;
                    next = idx;
                    inherit quoted;
                  }
              else
                let
                  c = elemAt chars idx;
                in
                if quote != null then
                  if c == "\\" && quote == "\"" then
                    if idx + 1 >= len then
                      {
                        error = "trailing backslash inside double quotes";
                      }
                    else
                      go (idx + 2) quote (acc + elemAt chars (idx + 1)) true
                  else if c == quote then
                    go (idx + 1) null acc true
                  else
                    go (idx + 1) quote (acc + c) true
                else if isWs c then
                  {
                    error = null;
                    word = acc;
                    next = idx;
                    inherit quoted;
                  }
                else if c == "\"" || c == "'" then
                  go (idx + 1) c acc true
                else if c == "\\" then
                  if idx + 1 >= len then
                    {
                      error = "trailing backslash at end of line";
                    }
                  else
                    go (idx + 2) null (acc + elemAt chars (idx + 1)) quoted
                else
                  go (idx + 1) null (acc + c) quoted;
          in
          go start null "" false;

        firstIdx = skipWs 0;
      in
      if firstIdx >= len then
        {
          error = null;
          kind = "blank";
        }
      else if elemAt chars firstIdx == "#" then
        {
          error = null;
          kind = "comment";
        }
      else
        let
          readFields =
            idx: count: acc:
            let
              i = skipWs idx;
            in
            if i >= len || count >= 6 then
              {
                error = null;
                fields = acc;
                restIdx = i;
              }
            else
              let
                w = readWord i;
              in
              if w.error != null then
                {
                  error = w.error;
                }
              else
                readFields w.next (count + 1) (
                  acc
                  ++ [
                    {
                      value = w.word;
                      inherit (w) quoted;
                    }
                  ]
                );

          res = readFields firstIdx 0 [ ];
        in
        if res.error != null then
          {
            error = res.error;
          }
        else if length res.fields < 2 then
          {
            error = "syntax error: expected at least Type and Path fields";
          }
        else
          let
            getField = n: if n < length res.fields then (elemAt res.fields n).value else null;
            restRaw = if res.restIdx < len then substring res.restIdx (len - res.restIdx) rawLine else "";
            # Trim trailing whitespace from argument.
            restTrimmed =
              let
                m = match "(.*[^ \t])[ \t]*" restRaw;
              in
              if restRaw == "" then
                null
              else if m != null then
                elemAt m 0
              else
                null;
            argVal = if restTrimmed == null || restTrimmed == "-" then null else restTrimmed;
            normDash = v: if v == null || v == "-" then null else v;
          in
          {
            error = null;
            kind = "rule";
            action = getField 0;
            path = getField 1;
            pathQuoted = (elemAt res.fields 1).quoted;
            mode = normDash (getField 2);
            user = normDash (getField 3);
            group = normDash (getField 4);
            age = normDash (getField 5);
            argument = argVal;
          };

  # Parse the action field (e.g. "d", "L+", "f!~") and optional boolean modifier
  # flags from a structured rule.
  parseAction =
    rawAction: extraMods:
    if rawAction == "" then
      {
        errors = [ "type must not be empty" ];
        code = null;
        modifiers = [ ];
        spec = null;
      }
    else
      let
        # Discard string context when inspecting action/modifier chars so raw
        # rules containing store-path interpolations (e.g. `L+ /foo - - - - ${drv}`)
        # can still be looked up as attribute names in `schema.types`.
        chars = stringToCharacters (builtins.unsafeDiscardStringContext rawAction);
        code = elemAt chars 0;
        rawMods = lib.tail chars;
        knownTypes = attrNames schema.types;
        knownMods = attrNames schema.modifiers;

        # Detect unknown or duplicate modifiers in the action string.
        modCheck =
          foldl'
            (
              acc: ch:
              if !elem ch knownMods then
                acc
                // {
                  errors = acc.errors ++ [
                    "unknown modifier `${ch}` in type `${rawAction}` (known modifiers: ${str.oneOf knownMods})"
                  ];
                }
              else if elem ch acc.seen then
                acc
                // {
                  errors = acc.errors ++ [ "duplicate modifier `${ch}` in type `${rawAction}`" ];
                }
              else
                acc // { seen = acc.seen ++ [ ch ]; }
            )
            {
              seen = [ ];
              errors = [ ];
            }
            rawMods;

        allMods = foldl' (acc: ch: if elem ch acc then acc else acc ++ [ ch ]) modCheck.seen extraMods;
      in
      if !(schema.types ? ${code}) then
        {
          errors = [
            "unknown tmpfiles type `${code}` (expected one of: ${str.oneOf knownTypes})"
          ];
          code = null;
          modifiers = [ ];
          spec = null;
        }
      else
        let
          spec = schema.types.${code};
          disallowedMods = filter (m: !elem m spec.allowedModifiers) allMods;
          disallowedErrors = map (
            m: "modifier `${m}` is not allowed for type `${code}` (allowed: ${str.oneOf spec.allowedModifiers})"
          ) disallowedMods;
        in
        {
          errors = modCheck.errors ++ disallowedErrors;
          inherit code spec;
          modifiers = allMods;
        };

  checkPath =
    p:
    let
      lineRes = str.singleLine p;
    in
    if lineRes.error != null then
      "path ${lineRes.error}"
    else if p == "" then
      "path must not be empty"
    else
      let
        startsWithSlash = hasPrefix "/" p;
        startsWithPathSpec =
          stringLength p >= 2 && substring 0 1 p == "%" && elem (substring 1 1 p) schema.pathSpecifiers;
      in
      if !startsWithSlash && !startsWithPathSpec then
        "path `${str.show p}` must be an absolute path starting with `/` or a directory specifier (${
          concatStringsSep ", " (map (s: "%${s}") schema.pathSpecifiers)
        })"
      else
        checkSpecifiers p;

  checkMode =
    m:
    if m == null || m == "-" then
      null
    else
      let
        lineRes = str.singleLine m;
      in
      if lineRes.error != null then
        "mode ${lineRes.error}"
      else if str.matches ".*[ \t].*" m then
        "mode `${str.show m}` must not contain whitespace"
      else
        let
          # Strip optional `~` and `:` prefixes (at most one of each).
          chars = stringToCharacters m;
          stripPrefixes =
            idx: seenTilde: seenColon:
            if idx >= length chars then
              {
                error = "mode `${str.show m}` is missing octal digits";
                rest = "";
              }
            else
              let
                c = elemAt chars idx;
              in
              if c == "~" then
                if seenTilde then
                  {
                    error = "duplicate `~` prefix in mode `${str.show m}`";
                    rest = "";
                  }
                else
                  stripPrefixes (idx + 1) true seenColon
              else if c == ":" then
                if seenColon then
                  {
                    error = "duplicate `:` prefix in mode `${str.show m}`";
                    rest = "";
                  }
                else
                  stripPrefixes (idx + 1) seenTilde true
              else
                {
                  error = null;
                  rest = substring idx (length chars - idx) m;
                };
          stripped = stripPrefixes 0 false false;
        in
        if stripped.error != null then
          stripped.error
        else if !str.matches "[0-7]{3,4}" stripped.rest then
          "invalid octal mode `${str.show m}` (expected 3 or 4 octal digits, optionally prefixed with `~` and/or `:`)"
        else
          null;

  checkUserOrGroup =
    kind: v:
    if v == null || v == "-" then
      null
    else
      let
        lineRes = str.singleLine v;
      in
      if lineRes.error != null then
        "${kind} ${lineRes.error}"
      else if v == "" then
        "${kind} must not be empty (use `-` or null to omit)"
      else if str.matches ".*[ \t].*" v then
        "${kind} `${str.show v}` must not contain whitespace"
      else
        let
          body = if hasPrefix ":" v then substring 1 (stringLength v - 1) v else v;
        in
        if body == "" then
          "${kind} `${str.show v}` is missing a name or numeric ID after `:`"
        else if
          elem body [
            "%u"
            "%g"
            "%U"
            "%G"
          ]
        then
          null
        else if str.matches "[0-9]+" body then
          null
        else if str.matches "[a-zA-Z_][a-zA-Z0-9._-]*\\$?" body then
          null
        else
          "invalid ${kind} `${str.show v}` (expected POSIX name, numeric ID, or `%u`/`%g`/`%U`/`%G`, optionally prefixed with `:` )";

  # Validate a systemd timespan (e.g. "0", "10d", "2w", "1h30m", "1h 30m", "500ms", "infinity").
  timespanUnitRe = "(us|usec|ms|msec|s|sec|second|seconds|m|min|minute|minutes|h|hr|hour|hours|d|day|days|w|week|weeks|M|month|months|y|year|years)";
  timespanRe = "0|infinity|[0-9]+(\\.[0-9]+)?|([0-9]+(\\.[0-9]+)?${timespanUnitRe}([ \t]*[0-9]+(\\.[0-9]+)?${timespanUnitRe})*)";

  checkAge =
    typeCode: a:
    if a == null || a == "-" then
      null
    else
      let
        lineRes = str.singleLine a;
      in
      if lineRes.error != null then
        "age ${lineRes.error}"
      else if a == "" then
        "age must not be empty (use `-` or null to omit)"
      else
        let
          hasTilde = hasPrefix "~" a;
          afterTilde = if hasTilde then substring 1 (stringLength a - 1) a else a;
        in
        if hasTilde && typeCode == "r" then
          "age modifier `~` is not supported for `r` lines"
        else if afterTilde == "" then
          "age `${str.show a}` is missing a timespan after `~`"
        else
          let
            colonMatch = match "([^:]+):(.*)" afterTilde;
            ageByPart = if colonMatch != null then elemAt colonMatch 0 else null;
            spanPart = if colonMatch != null then elemAt colonMatch 1 else afterTilde;
            validAgeByChars = schema.ageByFlags ++ map lib.toUpper schema.ageByFlags;
            ageByErr =
              if ageByPart == null then
                null
              else if ageByPart == "" then
                "age-by prefix before `:` must not be empty"
              else
                let
                  bad = filter (c: !elem c validAgeByChars) (stringToCharacters ageByPart);
                in
                if bad != [ ] then
                  "invalid age-by flag(s) `${concatStringsSep "" bad}` in `${str.show a}` (allowed: ${str.oneOf validAgeByChars})"
                else
                  null;
          in
          if ageByErr != null then
            ageByErr
          else if !str.matches timespanRe spanPart then
            "invalid age timespan `${str.show a}` (expected e.g. `0`, `10d`, `2w`, `1h30m`, optionally prefixed with `~` and/or `[abcmABCM]+:`)"
          else
            null;

  # Validate a base64-encoded argument (when `~` modifier is used).
  checkBase64 =
    s:
    let
      compact = lib.replaceStrings [ " " "\t" ] [ "" "" ] s;
      len = stringLength compact;
    in
    if compact == "" then
      "base64 argument must not be empty"
    else if !str.matches "[A-Za-z0-9+/]+={0,2}" compact then
      "invalid base64 data `${str.show s}`"
    else if (len - (len / 4) * 4) != 0 then
      "invalid base64 length (${toString len} is not a multiple of 4)"
    else
      null;

  # Validate a systemd credential name (when `^` modifier is used).
  checkCredentialName =
    s:
    if s == "" then
      "credential name must not be empty"
    else if s == "." || s == ".." || lib.hasInfix "/" s || str.matches ".*[ \t].*" s then
      "invalid credential name `${str.show s}`"
    else
      null;

  # Validate chattr attribute specification for `h`/`H`.
  checkChattr =
    s:
    if s == "" then
      "file attribute argument must not be empty"
    else if str.matches ".*[ \t].*" s then
      "file attribute `${str.show s}` must not contain whitespace"
    else
      let
        first = substring 0 1 s;
        hasOp = elem first [
          "+"
          "-"
          "="
        ];
        op = if hasOp then first else "+";
        flags = if hasOp then substring 1 (stringLength s - 1) s else s;
        flagChars = stringToCharacters flags;
        bad = filter (c: !elem c schema.chattrFlags) flagChars;
      in
      if flags == "" && op != "=" then
        "file attribute `${str.show s}` requires at least one attribute flag after `${op}`"
      else if bad != [ ] then
        "unknown file attribute flag(s) `${concatStringsSep "" bad}` (allowed: ${concatStringsSep "" schema.chattrFlags})"
      else
        null;

  # Validate extended attributes (`key=value` pairs) for `t`/`T`.
  checkXattrs =
    s:
    let
      # Split into space-separated tokens (respecting double quotes).
      chars = stringToCharacters s;
      len = length chars;
      isWs = c: c == " " || c == "\t";
      tokenize =
        idx: quote: cur: acc:
        if idx >= len then
          if quote != null then
            {
              error = "unterminated quote in xattr argument";
              tokens = [ ];
            }
          else
            {
              error = null;
              tokens = acc ++ optional (cur != "") cur;
            }
        else
          let
            c = elemAt chars idx;
          in
          if quote != null then
            if c == "\\" && idx + 1 < len then
              tokenize (idx + 2) quote (cur + elemAt chars (idx + 1)) acc
            else if c == quote then
              tokenize (idx + 1) null cur acc
            else
              tokenize (idx + 1) quote (cur + c) acc
          else if isWs c then
            tokenize (idx + 1) null "" (acc ++ optional (cur != "") cur)
          else if c == "\"" || c == "'" then
            tokenize (idx + 1) c cur acc
          else
            tokenize (idx + 1) null (cur + c) acc;

      res = tokenize 0 null "" [ ];
      checkOne =
        tok:
        let
          m = match "([^=]+)=(.+)" tok;
        in
        if m == null then
          "malformed extended attribute `${str.show tok}` (expected `name=value` with non-empty name and value)"
        else
          null;
    in
    if res.error != null then
      res.error
    else if res.tokens == [ ] then
      "extended attribute argument must contain at least one `name=value` pair"
    else
      let
        errs = filter (e: e != null) (map checkOne res.tokens);
      in
      if errs == [ ] then null else elemAt errs 0;

  # Validate POSIX ACL short-form specification for `a`/`A`.
  aclEntryRe = "(d:|default:)?((u|user|g|group):[^:]*:([rwxX-]{1,3}|[0-7])|(m|mask|o|other)::?([rwxX-]{1,3}|[0-7]))";

  checkAcl =
    s:
    let
      entries = lib.splitString "," s;
      checkOne =
        e:
        if e == "" then
          "empty ACL entry in `${str.show s}`"
        else if !str.matches aclEntryRe e then
          "invalid ACL entry `${str.show e}` (expected e.g. `u:alice:rwX`, `d:g:adm:r-x`, `m::rwx`)"
        else
          null;
    in
    if s == "" then
      "ACL argument must not be empty"
    else
      let
        errs = filter (e: e != null) (map checkOne entries);
      in
      if errs == [ ] then null else elemAt errs 0;

  checkArgument =
    {
      code,
      spec,
      modifiers,
      argument,
    }:
    let
      isBase64 = elem "~" modifiers;
      isCred = elem "^" modifiers;
    in
    if argument == null then
      if spec.argument == "required" then
        "type `${code}` requires an argument"
      else if isCred then
        "modifier `^` (credential) requires a credential name argument"
      else
        null
    else
      let
        lineRes = str.singleLine argument;
      in
      if lineRes.error != null then
        "argument ${lineRes.error}"
      else if spec.argument == "forbidden" then
        "type `${code}` does not take an argument (got `${str.show argument}`)"
      else if isCred then
        checkCredentialName argument
      else if isBase64 then
        checkBase64 argument
      else
        let
          specErr = checkSpecifiers argument;
          parserName = spec.argumentParser or "text";
        in
        if specErr != null then
          "argument: ${specErr}"
        else if parserName == "text" then
          null
        else if parserName == "symlinkTarget" then
          if argument == "" then "symlink target must not be empty" else null
        else if parserName == "devnum" then
          if !str.matches "[0-9]+:[0-9]+" argument then
            "invalid device major:minor `${str.show argument}` (expected `<major>:<minor>`, e.g. `1:3`)"
          else
            null
        else if parserName == "absPath" then
          checkPath argument
        else if parserName == "chattr" then
          checkChattr argument
        else if parserName == "xattrs" then
          checkXattrs argument
        else if parserName == "acl" then
          checkAcl argument
        else if parserName == "fcaps" then
          if argument == "" then "capabilities argument must not be empty" else null
        else
          null;
in
{
  inherit
    checkSpecifiers
    parseLine
    parseAction
    checkPath
    checkMode
    checkUserOrGroup
    checkAge
    checkBase64
    checkCredentialName
    checkChattr
    checkXattrs
    checkAcl
    checkArgument
    ;
}
