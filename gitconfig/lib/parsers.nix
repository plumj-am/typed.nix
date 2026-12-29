# Value and syntax parsers for Git configuration files.
# Each parser returns `null` when valid, or an error string when invalid.
{ lib }:
let
  str = import ./strings.nix { inherit lib; };
  inherit (builtins)
    elem
    elemAt
    filter
    length
    match
    stringLength
    ;
  inherit (lib)
    hasPrefix
    removePrefix
    toLower
    ;

  # Git boolean values accepted by `git_config_bool`.
  boolValues = [
    "true"
    "false"
    "yes"
    "no"
    "on"
    "off"
    "1"
    "0"
    ""
  ];

  isBoolStr = s: elem (toLower s) boolValues;

  # Parse a Git integer (with optional `k`, `m`, `g` suffix, case-insensitive).
  # Returns `{ ok = true; value = <int>; }` or `{ ok = false; }`.
  parseGitInt =
    s:
    let
      m = match "([+-]?[0-9]+)([kKmMgG]?)" s;
    in
    if m == null then
      { ok = false; }
    else
      let
        numStr = elemAt m 0;
        suffix = toLower (elemAt m 1);
        isNeg = hasPrefix "-" numStr;
        digits =
          if isNeg then
            removePrefix "-" numStr
          else if hasPrefix "+" numStr then
            removePrefix "+" numStr
          else
            numStr;
        # Strip leading zeros safely so lib.toIntBase10 doesn't choke on "00".
        stripped =
          let
            nz = match "0*([0-9]+)" digits;
          in
          if nz == null then "0" else elemAt nz 0;
        base = lib.toIntBase10 stripped;
        mult =
          if suffix == "k" then
            1024
          else if suffix == "m" then
            1048576
          else if suffix == "g" then
            1073741824
          else
            1;
        signed = if isNeg then -(base * mult) else base * mult;
      in
      {
        ok = true;
        value = signed;
      };

  checkIntBounds =
    meta: val:
    if meta ? min && val < meta.min then
      "value ${toString val} is below minimum ${toString meta.min}"
    else if meta ? max && val > meta.max then
      "value ${toString val} exceeds maximum ${toString meta.max}"
    else
      null;

  # Git color names and attributes (matching `color.c:color_parse_mem`).
  namedColors = [
    "normal"
    "default"
    "black"
    "red"
    "green"
    "yellow"
    "blue"
    "magenta"
    "cyan"
    "white"
    "brightblack"
    "brightred"
    "brightgreen"
    "brightyellow"
    "brightblue"
    "brightmagenta"
    "brightcyan"
    "brightwhite"
  ];

  colorAttrs = [
    "bold"
    "dim"
    "ul"
    "blink"
    "reverse"
    "italic"
    "strike"
  ];

  isColorAttr =
    tok:
    let
      t = toLower tok;
    in
    elem t colorAttrs
    || (hasPrefix "no-" t && elem (removePrefix "no-" t) colorAttrs)
    || (hasPrefix "no" t && elem (removePrefix "no" t) colorAttrs);

  isColorValue =
    tok:
    let
      t = toLower tok;
    in
    elem t namedColors
    || str.matches "#[0-9a-f]{6}" t
    || (
      let
        m = match "(-1|[0-9]+)" t;
      in
      if m == null then
        false
      else
        let
          n = if t == "-1" then -1 else lib.toIntBase10 t;
        in
        n >= -1 && n <= 255
    );

  checkColor =
    _: s:
    let
      toks = str.words s;
      classify =
        tok:
        let
          t = toLower tok;
        in
        if t == "reset" then
          "reset"
        else if isColorAttr tok then
          "attr"
        else if isColorValue tok then
          "color"
        else
          "bad";
      classified = map (tok: {
        inherit tok;
        kind = classify tok;
      }) toks;
      badToks = filter (x: x.kind == "bad") classified;
      colorToks = filter (x: x.kind == "color") classified;
    in
    if badToks != [ ] then
      let
        firstBad = (lib.head badToks).tok;
      in
      "invalid color token `${firstBad}`${
        str.didYouMean (namedColors ++ colorAttrs ++ [ "reset" ]) firstBad
      }"
    else if length colorToks > 2 then
      "color specification may have at most 2 colors (foreground and background), got ${toString (length colorToks)}"
    else
      null;

  # Validate Git `includeIf.<condition>.path` conditions.
  validIncludeIfPrefixes = [
    "gitdir:"
    "gitdir/i:"
    "onbranch:"
    "hasconfig:remote.*.url:"
    "worktree:"
    "worktree/i:"
  ];

  checkIncludeIfCondition =
    cond:
    let
      matched = lib.findFirst (p: hasPrefix p cond) null validIncludeIfPrefixes;
    in
    if cond == "" then
      "includeIf condition must not be empty"
    else if matched == null then
      "invalid includeIf condition `${str.show cond}`; expected a prefix of ${str.oneOf validIncludeIfPrefixes}"
    else if removePrefix matched cond == "" then
      "includeIf condition `${str.show cond}` has an empty pattern after `${matched}`"
    else
      null;

  # Validate Git section name (`[a-zA-Z0-9-]+`) and key name (`[a-zA-Z][a-zA-Z0-9-]*`).
  checkSectionName =
    s:
    if s == "" then
      "section name must not be empty"
    else if !str.matches "[a-zA-Z0-9-]+" s then
      "invalid section name `${s}`; Git section names may only contain ASCII alphanumerics and `-`"
    else
      null;

  checkKeyName =
    k:
    if k == "" then
      "key name must not be empty"
    else if !str.matches "[a-zA-Z][a-zA-Z0-9-]*" k then
      "invalid key name `${k}`; Git variable names must start with an ASCII letter and contain only ASCII alphanumerics and `-`"
    else
      null;

  checkEnum =
    meta: s:
    let
      vals = meta.values or [ ];
      lowerVals = map toLower vals;
    in
    if elem (toLower s) lowerVals then
      null
    else
      "expected one of ${str.oneOf vals}${str.didYouMean vals s}";

  checkBool =
    _: s:
    if isBoolStr s then
      null
    else
      "expected a boolean (`true`, `false`, `yes`, `no`, `on`, `off`, `1`, `0`)";

  checkInt =
    meta: s:
    let
      parsed = parseGitInt s;
    in
    if !parsed.ok then
      "expected an integer (optionally with `k`, `m`, or `g` suffix)"
    else
      checkIntBounds meta parsed.value;

  checkSize =
    meta: s:
    let
      parsed = parseGitInt s;
    in
    if !parsed.ok then
      "expected a non-negative size/integer (optionally with `k`, `m`, or `g` suffix)"
    else if parsed.value < 0 then
      "size must not be negative (got `${s}`)"
    else
      checkIntBounds meta parsed.value;

  checkBoolOrEnum =
    meta: s:
    let
      vals = meta.values or [ ];
      lowerVals = map toLower vals;
    in
    if isBoolStr s || elem (toLower s) lowerVals then
      null
    else
      "expected a boolean or one of ${str.oneOf vals}${
        str.didYouMean (
          vals
          ++ [
            "true"
            "false"
          ]
        ) s
      }";

  checkBoolOrInt =
    meta: s:
    if isBoolStr s then
      null
    else
      let
        parsed = parseGitInt s;
      in
      if !parsed.ok then "expected a boolean or integer" else checkIntBounds meta parsed.value;

  checkPath = _: s: if stringLength s == 0 then "path must not be empty" else null;

  checkString = _: _: null;
in
{
  bool = checkBool;
  int = checkInt;
  size = checkSize;
  enum = checkEnum;
  "bool-or-enum" = checkBoolOrEnum;
  "bool-or-int" = checkBoolOrInt;
  "bool-or-string" = checkString;
  color = checkColor;
  path = checkPath;
  command = checkString;
  string = checkString;

  # Helper checks exposed for default.nix / checks.nix.
  _helpers = {
    inherit
      isBoolStr
      parseGitInt
      checkSectionName
      checkKeyName
      checkIncludeIfCondition
      ;
  };
}
