# Value validators for tmux option types and keybindings.
{
  lib,
  schema,
}:
let
  str = import ../../lib/strings.nix { inherit lib; };
  inherit (builtins)
    elem
    elemAt
    listToAttrs
    match
    stringLength
    substring
    ;
  inherit (lib)
    concatLists
    hasPrefix
    toIntBase10
    toLower
    ;

  namedColourSet = listToAttrs (
    map (c: {
      name = toLower c;
      value = true;
    }) schema.namedColours
  );

  checkInt =
    min: max: s:
    if !str.matches "-?[0-9]+" s then
      "expected an integer (got `${str.show s}`)"
    else
      let
        # Guard against Nix 64-bit overflow on absurdly long digit strings.
        digits = if hasPrefix "-" s then substring 1 (stringLength s - 1) s else s;
      in
      if stringLength digits > 18 then
        "integer out of range (expected ${toString min}..${toString max})"
      else
        let
          n = toIntBase10 s;
        in
        if n < min || n > max then
          "expected an integer from ${toString min} to ${toString max} (got ${toString n})"
        else
          null;

  checkColour =
    allowEmpty: s:
    let
      low = toLower s;
      hexMatch = match "#([0-9a-fA-F]{6})" s;
      c256Match = match "(colour|color)([0-9]+)" low;
      numMatch = match "([0-9]+)" s;
    in
    if s == "" then
      if allowEmpty then null else "must not be empty; expected a tmux colour"
    else if hexMatch != null then
      null
    else if c256Match != null then
      let
        nStr = elemAt c256Match 1;
      in
      if stringLength nStr > 3 then
        "invalid 256-colour index `${s}` (expected colour0..colour255)"
      else
        let
          n = toIntBase10 nStr;
        in
        if n >= 0 && n <= 255 then null else "invalid 256-colour index `${s}` (expected colour0..colour255)"
    else if numMatch != null then
      let
        nStr = elemAt numMatch 0;
      in
      if stringLength nStr > 3 then
        "invalid colour number `${s}` (expected 0..7 or 90..97)"
      else
        let
          n = toIntBase10 nStr;
        in
        if (n >= 0 && n <= 7) || (n >= 90 && n <= 97) then
          null
        else
          "invalid colour number `${s}` (expected 0..7 or 90..97)"
    else if namedColourSet ? ${low} then
      null
    else
      "invalid colour `${str.show s}` (expected `default`, `colour0`..`colour255`, `#rrggbb`, or a named colour)${str.didYouMean schema.namedColours low}";

  # Key names from tmux's `key-string.c`.
  baseKeyNames = [
    "f1"
    "f2"
    "f3"
    "f4"
    "f5"
    "f6"
    "f7"
    "f8"
    "f9"
    "f10"
    "f11"
    "f12"
    "ic"
    "insert"
    "dc"
    "delete"
    "home"
    "end"
    "npage"
    "pagedown"
    "pgdn"
    "ppage"
    "pageup"
    "pgup"
    "btab"
    "space"
    "bspace"
    "tab"
    "enter"
    "escape"
    "up"
    "down"
    "left"
    "right"
    "kp/"
    "kp*"
    "kp-"
    "kp7"
    "kp8"
    "kp9"
    "kp+"
    "kp4"
    "kp5"
    "kp6"
    "kp1"
    "kp2"
    "kp3"
    "kpenter"
    "kp0"
    "kp."
  ];

  mousePrefixes = [
    "mousedown1"
    "mousedown2"
    "mousedown3"
    "mousedown6"
    "mousedown7"
    "mousedown8"
    "mousedown9"
    "mousedown10"
    "mousedown11"
    "mouseup1"
    "mouseup2"
    "mouseup3"
    "mouseup6"
    "mouseup7"
    "mouseup8"
    "mouseup9"
    "mouseup10"
    "mouseup11"
    "mousedrag1"
    "mousedrag2"
    "mousedrag3"
    "mousedrag6"
    "mousedrag7"
    "mousedrag8"
    "mousedrag9"
    "mousedrag10"
    "mousedrag11"
    "mousedragend1"
    "mousedragend2"
    "mousedragend3"
    "mousedragend6"
    "mousedragend7"
    "mousedragend8"
    "mousedragend9"
    "mousedragend10"
    "mousedragend11"
    "wheelup"
    "wheeldown"
    "secondclick1"
    "secondclick2"
    "secondclick3"
    "secondclick6"
    "secondclick7"
    "secondclick8"
    "secondclick9"
    "secondclick10"
    "secondclick11"
    "doubleclick1"
    "doubleclick2"
    "doubleclick3"
    "doubleclick6"
    "doubleclick7"
    "doubleclick8"
    "doubleclick9"
    "doubleclick10"
    "doubleclick11"
    "tripleclick1"
    "tripleclick2"
    "tripleclick3"
    "tripleclick6"
    "tripleclick7"
    "tripleclick8"
    "tripleclick9"
    "tripleclick10"
    "tripleclick11"
  ];

  mouseLocations = [
    "pane"
    "status"
    "statusleft"
    "statusright"
    "statusdefault"
    "scrollbarup"
    "scrollbarslider"
    "scrollbardown"
    "empty"
    "border"
    "control0"
    "control1"
    "control2"
    "control3"
    "control4"
    "control5"
    "control6"
    "control7"
    "control8"
    "control9"
  ];

  namedKeySet = listToAttrs (
    map (k: {
      name = k;
      value = true;
    }) (baseKeyNames ++ concatLists (map (p: map (loc: "${p}${loc}") mouseLocations) mousePrefixes))
  );

  stripModifiers =
    s:
    if
      stringLength s >= 2
      && substring 1 1 s == "-"
      && elem (toLower (substring 0 1 s)) [
        "c"
        "m"
        "s"
      ]
    then
      stripModifiers (substring 2 (stringLength s - 2) s)
    else
      s;

  checkKey =
    s:
    let
      low = toLower s;
    in
    if s == "" then
      "key must not be empty"
    else if low == "none" || low == "any" then
      null
    else if str.matches "0x[0-9a-fA-F]+" s then
      null
    else if hasPrefix "^" s && stringLength s == 2 then
      null
    else
      let
        afterCaret =
          if hasPrefix "^" s && stringLength s > 2 then substring 1 (stringLength s - 1) s else s;
        base = stripModifiers afterCaret;
        baseLow = toLower base;
        userMatch = match "User([0-9]+)" base;
      in
      if base == "" then
        "invalid key `${str.show s}`: missing key after modifier prefix"
      else if stringLength base == 1 then
        # Single printable ASCII character (space through ~)
        if str.matches "[ -~]" base then null else "invalid key `${str.show s}`: non-printable character"
      else if namedKeySet ? ${baseLow} then
        null
      else if userMatch != null then
        let
          uStr = elemAt userMatch 0;
        in
        if stringLength uStr <= 4 && toIntBase10 uStr <= 1000 then
          null
        else
          "invalid user key `${str.show s}` (expected User0..User1000)"
      else
        "unknown key `${str.show s}`${str.didYouMean baseKeyNames baseLow}";
in
{
  inherit checkColour checkKey;

  string = {
    check = spec: s: if spec.isColour or false then checkColour true s else null;
    warn = _: _: null;
  };

  number = {
    check =
      spec: s:
      let
        min = spec.minimum or 0;
        max = spec.maximum or 2147483647;
      in
      checkInt min max s;
    warn = _: _: null;
  };

  flag = {
    check =
      _: s:
      if
        elem s [
          "on"
          "off"
          "1"
          "0"
        ]
      then
        null
      else
        "expected `on`, `off`, `1`, or `0` (or a boolean)";
    warn = _: _: null;
  };

  choice = {
    check =
      spec: s:
      let
        choices = spec.choices or [ ];
      in
      if elem s choices then null else "expected one of ${str.oneOf choices}${str.didYouMean choices s}";
    warn = _: _: null;
  };

  colour = {
    check = _: s: checkColour false s;
    warn = _: _: null;
  };

  key = {
    check = _: checkKey;
    warn = _: _: null;
  };

  command = {
    check = spec: s: if s == "" && !(spec.isHook or false) then "command must not be empty" else null;
    warn = _: _: null;
  };
}
