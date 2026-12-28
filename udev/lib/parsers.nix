# Eval-time attribute and value parsers for udev.nix.
{
  lib,
  enums,
}:
let
  str = import ./strings.nix { inherit lib; };

  inherit (builtins)
    attrNames
    elem
    elemAt
    filter
    head
    match
    ;
  inherit (lib)
    hasInfix
    ;

  mkParser =
    {
      check ? (_: null),
      warn ? (_: null),
    }:
    {
      inherit check warn;
    };

  enumParser =
    label: allowed:
    mkParser {
      check =
        s:
        if elem s allowed then
          null
        else
          "invalid ${label} `${str.show s}` (expected one of: ${str.oneOf allowed})${str.didYouMean allowed s}";
    };

  checkNoBracesOrQuotes =
    label: s:
    if s == "" then
      "${label} must not be empty"
    else if hasInfix "{" s || hasInfix "}" s then
      "${label} must not contain `{` or `}`"
    else if hasInfix "\"" s then
      "${label} must not contain `\"`"
    else
      null;

  hasGlob = s: hasInfix "*" s || hasInfix "?" s || hasInfix "[" s;

  checkAction =
    s:
    if s == "" then
      "ACTION value must not be empty"
    else if str.hasSubst s || hasGlob s then
      null
    else
      let
        parts = lib.splitString "|" s;
        badParts = filter (p: !elem p enums.actions) parts;
      in
      if badParts == [ ] then
        null
      else
        let
          first = head badParts;
        in
        "invalid ACTION `${str.show first}` (expected one of: ${str.oneOf enums.actions})${str.didYouMean enums.actions first}";

  checkOctalMode =
    s:
    if s == "" then
      "MODE must not be empty"
    else if str.hasSubst s then
      null
    else if str.isOctalMode s then
      null
    else
      "invalid octal MODE `${str.show s}` (expected 3-4 octal digits, e.g. `0660` or `0644`)";

  checkTestMode =
    s:
    if str.isOctalMode s then
      null
    else
      "invalid octal mode `${str.show s}` in TEST{...} (expected 3-4 octal digits, e.g. `0644`)";

  checkBuiltinCommand =
    s:
    if s == "" then
      "builtin command must not be empty"
    else if str.hasSubst s then
      null
    else
      let
        ws = str.words s;
        cmd = if ws == [ ] then "" else head ws;
      in
      if elem cmd enums.builtins then
        null
      else
        "unknown udev builtin `${str.show cmd}` (expected one of: ${str.oneOf enums.builtins})${str.didYouMean enums.builtins cmd}";

  checkOptions =
    s:
    let
      allKnown = enums.optionFlags ++ enums.optionKeys;
    in
    if s == "" then
      "OPTIONS value must not be empty"
    else if elem s enums.optionFlags then
      null
    else if enums.removedOptions ? ${s} then
      enums.removedOptions.${s}
    else
      let
        m = match "([^=]+)=(.*)" s;
      in
      if m == null then
        "unknown OPTIONS value `${str.show s}` (expected one of: ${str.oneOf allKnown})${str.didYouMean allKnown s}"
      else
        let
          k = elemAt m 0;
          v = elemAt m 1;
        in
        if enums.removedOptions ? ${k} then
          enums.removedOptions.${k}
        else if k == "link_priority" then
          if str.isSignedInt v then
            null
          else
            "OPTIONS `link_priority` expects a signed integer, got `${str.show v}`"
        else if k == "string_escape" then
          if elem v enums.stringEscapes then
            null
          else
            "OPTIONS `string_escape` expects one of: ${str.oneOf enums.stringEscapes}${str.didYouMean enums.stringEscapes v}"
        else if k == "static_node" then
          if v != "" then null else "OPTIONS `static_node` value must not be empty"
        else if k == "log_level" then
          if elem v enums.logLevels then
            null
          else
            "OPTIONS `log_level` expects one of: ${str.oneOf enums.logLevels}${str.didYouMean enums.logLevels v}"
        else
          "unknown OPTIONS key `${str.show k}` (expected one of: ${str.oneOf enums.optionKeys})${str.didYouMean allKnown k}";

  checkTag =
    s:
    if s == "" then
      "TAG value must not be empty"
    else if str.matches ".*[ \t,].*" s then
      "TAG value `${str.show s}` must not contain whitespace or commas"
    else
      null;

  warnTag =
    s:
    if enums.deprecatedTags ? ${s} then
      enums.deprecatedTags.${s}
    else
      null;
in
{
  # Attribute parsers (for `KEY{attr}`).
  attrParsers = {
    attr_name = mkParser {
      check = checkNoBracesOrQuotes "attribute name";
    };
    env_name = mkParser {
      check =
        s:
        let
          base = checkNoBracesOrQuotes "ENV variable name" s;
        in
        if base != null then
          base
        else if hasInfix "=" s || str.matches ".*[ \t].*" s then
          "ENV variable name `${str.show s}` must not contain `=` or whitespace"
        else
          null;
    };
    sysctl_name = mkParser {
      check = checkNoBracesOrQuotes "sysctl parameter name";
    };
    seclabel_name = mkParser {
      check = checkNoBracesOrQuotes "SECLABEL LSM name";
    };
    const_type = enumParser "CONST attribute" enums.constTypes;
    import_type = enumParser "IMPORT type" enums.importTypes;
    run_type = enumParser "RUN type" enums.runTypes;
    test_mode = mkParser {
      check = checkTestMode;
    };
  };

  # Value parsers (each takes `{ attr, value }`).
  valueParsers = {
    string = mkParser {
      check = _: null;
    };
    non_empty = mkParser {
      check =
        { value, ... }:
        if value == "" then "value must not be empty" else null;
    };
    action = mkParser {
      check = { value, ... }: checkAction value;
    };
    octal_mode = mkParser {
      check = { value, ... }: checkOctalMode value;
    };
    options = mkParser {
      check = { value, ... }: checkOptions value;
    };
    tag = mkParser {
      check = { value, ... }: checkTag value;
      warn = { value, ... }: warnTag value;
    };
    import_value = mkParser {
      check =
        { attr, value }:
        if value == "" then
          "IMPORT value must not be empty"
        else if attr == "builtin" then
          checkBuiltinCommand value
        else
          null;
    };
    run_value = mkParser {
      check =
        { attr, value }:
        if value == "" then
          "RUN value must not be empty"
        else if attr == "builtin" then
          checkBuiltinCommand value
        else
          null;
    };
  };
}
