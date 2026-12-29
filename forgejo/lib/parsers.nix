# Value parsers for Forgejo `app.ini` schema types.
{ lib, schema }:
let
  str = import ../../lib/strings.nix { inherit lib; };
  inherit (builtins)
    elem
    ;
  inherit (lib)
    hasInfix
    hasPrefix
    toLower
    ;

  ok = value: {
    inherit value;
    error = null;
  };
  bad = error: {
    value = null;
    inherit error;
  };

  parseBool =
    _spec: raw:
    let
      low = toLower raw;
    in
    if low == "true" || low == "false" then
      ok low
    else
      bad "expected boolean (`true` or `false`), got `${str.show raw}`";

  parseInt =
    _spec: raw:
    if str.matches "-?[0-9]+" raw then ok raw else bad "expected integer, got `${str.show raw}`";

  parseFloat =
    _spec: raw:
    if str.matches "-?[0-9]+(\\.[0-9]+)?" raw then
      ok raw
    else
      bad "expected number, got `${str.show raw}`";

  # Go time.ParseDuration syntax (e.g. 5s, 30s, 10m, 3h, 1h30m, -1s, 500ms) or 0 / -1.
  parseDuration =
    _spec: raw:
    if raw == "" || raw == "0" || raw == "-1" then
      ok raw
    else if str.matches "-?([0-9]+(\\.[0-9]+)?(ns|us|µs|ms|s|m|h))+" raw then
      ok raw
    else
      bad "expected Go duration (e.g. `30s`, `10m`, `24h`, `0`), got `${str.show raw}`";

  # Human-readable byte size (dustin/go-humanize.ParseBytes) or `-1` (unlimited).
  parseSize =
    _spec: raw:
    if raw == "-1" || str.matches "[0-9]+" raw then
      ok raw
    else if str.matches "[0-9]+(\\.[0-9]+)?[ \t]*([kKmMgGtTpP][iI]?[bB]?|[bB])" raw then
      ok raw
    else
      bad "expected byte size (e.g. `-1`, `1000`, `100 MB`, `4 GiB`), got `${str.show raw}`";

  # URL / URI (supports empty, Forgejo `%(VAR)s` interpolation, `file:...`, or `scheme://...`).
  parseUrl =
    _spec: raw:
    let
      sl = str.singleLine raw;
    in
    if sl.error != null then
      bad sl.error
    else if raw == "" then
      ok raw
    else if hasInfix "%(" raw && hasInfix ")s" raw then
      ok raw
    else if hasPrefix "file:" raw && !str.matches ".*[ \t].*" raw then
      ok raw
    else if str.matches "[A-Za-z][A-Za-z0-9+.-]*://[^ \t]+" raw then
      ok raw
    else
      bad "expected URL (e.g. `https://git.example.com/` or `file:/path`), got `${str.show raw}`";

  parseEnum =
    spec: raw:
    let
      allowed = spec.values or [ ];
      ci = spec.caseInsensitive or false;
      matched =
        if ci then
          lib.findFirst (v: toLower v == toLower raw) null allowed
        else if elem raw allowed then
          raw
        else
          null;
    in
    if matched != null then
      ok raw
    else
      let
        displayAllowed = map (v: if v == "" then "\"\"" else v) allowed;
      in
      bad "expected one of ${str.oneOf displayAllowed}, got `${str.show raw}`${str.didYouMean allowed raw}";

  parsePath =
    _spec: raw:
    let
      sl = str.singleLine raw;
    in
    if sl.error != null then bad sl.error else ok raw;

  parseString =
    _spec: raw:
    let
      sl = str.singleLine raw;
    in
    if sl.error != null then bad sl.error else ok raw;

  valueTypes = {
    bool = parseBool;
    int = parseInt;
    float = parseFloat;
    duration = parseDuration;
    size = parseSize;
    url = parseUrl;
    enum = parseEnum;
    path = parsePath;
    string = parseString;
  };

  validate =
    spec: raw:
    let
      fn = valueTypes.${spec.type} or null;
    in
    if fn == null then bad "no parser registered for schema type `${spec.type}`" else fn spec raw;
in
{
  inherit
    valueTypes
    validate
    ;
}
