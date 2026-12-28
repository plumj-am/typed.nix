# Eval-time validators for nix.conf setting value types.
#
# Each parser is:
#   check   :: string -> null | errorMessage
#   warn    :: string -> null | warningMessage
#   empty   :: bool   (is an empty value accepted?)
#   list    :: bool   (is this a whitespace-separated list/set/map?)
{
  lib,
  schema,
  featureAvailableIn ? (_: [ ]),
}:
let
  str = import ./strings.nix { inherit lib; };
  inherit (builtins)
    elem
    elemAt
    filter
    foldl'
    match
    ;
  inherit (str) matches words didYouMean;

  defaults = {
    check = _: null;
    warn = _: null;
    empty = true;
    list = false;
  };

  firstError =
    checks:
    foldl' (acc: e: if acc != null then acc else e) null checks;

  eachWord =
    checkWord: s:
    let
      ws = words s;
    in
    firstError (map checkWord ws);

  checkUri =
    s:
    if
      matches
        "(https?|file|s3|ssh|ssh-ng|ftp|ftps|github|gitlab|sourcehut|tarball\\+https?|git\\+https?|git\\+ssh|git\\+file)://[^ \t]+"
        s
      || matches "path:/[^ \t]*" s
      || matches "/[^ \t]*" s
    then
      null
    else
      "expected a valid URI (e.g. `https://...`, `file://...`, `s3://...`, `ssh-ng://...`)";

  checkStoreUri =
    s:
    if
      elem s [
        "auto"
        "daemon"
        "local"
        "dummy"
      ]
      || matches "(local|daemon|dummy)\\?[^ \t]+" s
      || matches "(https?|file|s3|ssh|ssh-ng|unix)://[^ \t]+" s
      || matches "/[^ \t]*" s
    then
      null
    else
      "expected a store URI (`auto`, `daemon`, `local`, an absolute path, or a URL like `https://...`, `ssh-ng://...`, `s3://...`)";

  # Validate `<name>:<base64>` where `<base64>` decodes to a 32-byte Ed25519 public key.
  checkPublicKey =
    tok:
    let
      m = match "([^: \t]+):([^ \t]+)" tok;
    in
    if m == null then
      "public key `${tok}` must have the format `<name>:<base64>`"
    else
      let
        keyName = elemAt m 0;
        b64 = elemAt m 1;
        decodedLen = str.base64DecodedLen b64;
      in
      if keyName == "" then
        "public key `${tok}` has an empty key name"
      else if decodedLen == null then
        "public key `${tok}` has invalid base64 encoding"
      else if decodedLen != 32 then
        "public key `${tok}` decodes to ${toString decodedLen} bytes; expected a 32-byte Ed25519 key (44 base64 characters)"
      else
        null;

  knownFeatures = schema.experimentalFeatures;

  checkExperimentalFeature =
    feat:
    if elem feat knownFeatures then
      null
    else
      let
        elsewhere = featureAvailableIn feat;
        hint =
          if elsewhere != [ ] then
            "; available in ${str.oneOf elsewhere}"
          else
            didYouMean knownFeatures feat;
      in
      "unknown experimental feature `${feat}` for ${schema.implementation} ${schema.version}${hint}";

  checkSystemFeature =
    tok:
    if matches "[A-Za-z0-9._+-]+" tok then
      null
    else
      "invalid system feature `${tok}` (expected alphanumeric characters, `.`, `_`, `+`, or `-`)";

  checkAccessToken =
    tok:
    let
      m = match "([^= \t]+)=(.+)" tok;
    in
    if m == null then
      "access token `${tok}` must have the format `<host>=<token>`"
    else
      null;

  checkEnvEntry =
    tok:
    let
      m = match "([A-Za-z_][A-Za-z0-9_]*)=(.*)" tok;
    in
    if m == null then
      "environment entry `${tok}` must have the format `NAME=VALUE` with a valid variable name"
    else
      null;

  checkKeyValue =
    tok:
    if matches "[^= \t]+=.+" tok then
      null
    else
      "entry `${tok}` must have the format `key=value`";

  checkSandboxPath =
    tok:
    let
      m = match "(/[^= \t]+)(=([^ \t]+))?" tok;
    in
    if m == null then
      "sandbox path `${tok}` must be an absolute path or `dst=src` mapping"
    else
      null;

  checkSystemTuple =
    tok:
    if matches "[A-Za-z0-9_]+-[A-Za-z0-9_]+" tok then
      null
    else
      "invalid system tuple `${tok}` (expected `<arch>-<os>`, e.g. `x86_64-linux` or `aarch64-darwin`)";

  checkBuilderLine =
    line:
    let
      trimmed = lib.strings.trim line;
    in
    if trimmed == "" then
      null
    else if lib.hasPrefix "@" trimmed then
      if builtins.stringLength trimmed > 1 then
        null
      else
        "builder file reference `@` must be followed by a path"
    else
      let
        parts = words trimmed;
        uri = elemAt parts 0;
      in
      if builtins.length parts < 2 then
        "builder entry `${trimmed}` must specify at least `<store-uri> <systems>`"
      else if checkStoreUri uri != null then
        "builder `${uri}`: ${checkStoreUri uri}"
      else
        null;

  checkBuilders =
    s:
    let
      entries = filter (e: lib.strings.trim e != "") (lib.splitString ";" s);
    in
    firstError (map checkBuilderLine entries);

  raw = {
    bool = {
      empty = false;
      check =
        s:
        if
          elem s [
            "true"
            "false"
          ]
        then
          null
        else
          "expected `true` or `false`";
    };

    sandbox = {
      empty = false;
      check =
        s:
        if
          elem s [
            "true"
            "false"
            "relaxed"
          ]
        then
          null
        else
          "expected `true`, `false`, or `relaxed`";
    };

    "max-jobs" = {
      empty = false;
      check =
        s:
        if s == "auto" || str.isU64 s then
          null
        else
          "expected `auto` or a non-negative integer";
    };

    uint = {
      empty = false;
      check = s: if str.isU64 s then null else "expected a non-negative 64-bit integer";
    };

    int = {
      empty = false;
      check = s: if str.isI64 s then null else "expected a signed 64-bit integer";
    };

    "optional-int" = {
      empty = true;
      check = s: if s == "" || str.isI64 s then null else "expected an integer or empty value";
    };

    size = {
      empty = false;
      check =
        s:
        if str.isNixSize s then
          null
        else
          "expected a non-negative integer with optional unit suffix (`K`, `M`, `G`, `T`, `P`, `E`)";
    };

    "size-or-percent" = {
      empty = false;
      check =
        s:
        if str.isTmpfsSize s then
          null
        else
          "expected a tmpfs size (e.g. `50%`, `512M`, `2G`, or bytes)";
    };

    string = {
      empty = true;
      check = _: null;
    };

    "optional-string" = {
      empty = true;
      check = _: null;
    };

    path = {
      empty = false;
      check =
        s:
        if lib.hasPrefix "/" s then
          null
        else
          "expected an absolute path starting with `/`";
    };

    "optional-path" = {
      empty = true;
      check =
        s:
        if s == "" || lib.hasPrefix "/" s then
          null
        else
          "expected an absolute path starting with `/` (or empty)";
    };

    uri = {
      empty = false;
      check = checkUri;
    };

    "optional-uri" = {
      empty = true;
      check = s: if s == "" then null else checkUri s;
    };

    "store-uri" = {
      empty = false;
      check = checkStoreUri;
    };

    substituters = {
      empty = true;
      list = true;
      check = eachWord checkStoreUri;
    };

    "public-keys" = {
      empty = true;
      list = true;
      check = eachWord checkPublicKey;
    };

    "experimental-features" = {
      empty = true;
      list = true;
      check = eachWord checkExperimentalFeature;
    };

    "system-features" = {
      empty = true;
      list = true;
      check = eachWord checkSystemFeature;
    };

    "access-tokens" = {
      empty = true;
      list = true;
      check = eachWord checkAccessToken;
    };

    builders = {
      empty = true;
      check = checkBuilders;
    };

    "log-format" = {
      empty = false;
      check =
        s:
        let
          allowed = [
            "raw"
            "internal-json"
            "bar"
            "bar-with-logs"
            "multiline"
            "multiline-with-logs"
          ];
        in
        if elem s allowed then
          null
        else
          "expected one of ${str.oneOf allowed}${didYouMean allowed s}";
    };

    "eval-profiler" = {
      empty = false;
      check =
        s:
        let
          allowed = [
            "disabled"
            "flamegraph"
          ];
        in
        if elem s allowed then
          null
        else
          "expected one of ${str.oneOf allowed}${didYouMean allowed s}";
    };

    "lint-level" = {
      empty = false;
      check =
        s:
        let
          allowed = [
            "ignore"
            "warn"
            "fatal"
          ];
        in
        if elem s allowed then
          null
        else
          "expected one of ${str.oneOf allowed}${didYouMean allowed s}";
    };

    "sandbox-paths" = {
      empty = true;
      list = true;
      check = eachWord checkSandboxPath;
    };

    "env-map" = {
      empty = true;
      list = true;
      check = eachWord checkEnvEntry;
    };

    "string-list" = {
      empty = true;
      list = true;
      check = _: null;
    };

    "string-set" = {
      empty = true;
      list = true;
      check = _: null;
    };

    "string-map" = {
      empty = true;
      list = true;
      check = eachWord checkKeyValue;
    };

    "json-list" = {
      empty = true;
      check =
        s:
        let
          trimmed = lib.strings.trim s;
        in
        if trimmed == "" || (lib.hasPrefix "[" trimmed && lib.hasSuffix "]" trimmed) then
          null
        else
          "expected a JSON array (e.g. `[{\"systems\": [...], \"program\": \"/path/to/helper\"}]`)";
    };

    system = {
      empty = false;
      check = checkSystemTuple;
    };

    "optional-system" = {
      empty = true;
      check = s: if s == "" then null else checkSystemTuple s;
    };

    "system-list" = {
      empty = true;
      list = true;
      check = eachWord checkSystemTuple;
    };
  };
in
builtins.mapAttrs (_: p: defaults // p) raw
