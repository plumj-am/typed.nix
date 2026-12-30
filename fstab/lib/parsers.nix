# Value parsers for Linux mount options (VFS, systemd, and per-filesystem).
# Each parser has signature: spec -> valueString -> null | errorString.
{ lib }:
let
  str = import ../../lib/strings.nix { inherit lib; };
  inherit (builtins)
    elem
    elemAt
    match
    ;
  inherit (lib)
    toLower
    ;

  # Systemd timespan (without spaces, which are disallowed in mount options), "0", or "infinity".
  isSystemdDuration =
    v:
    v == "infinity"
    || v == "0"
    || str.matches "[0-9]+" v
    || str.matches "([0-9]+(\\.[0-9]+)?(usec|us|msec|ms|seconds|second|sec|s|minutes|minute|min|m|hours|hour|hr|h|days|day|d|weeks|week|w|months|month|M|years|year|y))+" v;

  parseInt =
    v:
    let
      m = match "(-?)([0-9]+)" v;
    in
    if m == null then
      null
    else
      let
        sign = if elemAt m 0 == "-" then -1 else 1;
        n = lib.toIntBase10 (elemAt m 1);
      in
      sign * n;
in
{
  flag = _spec: _v: "option does not take a value";

  string = _spec: v: if v == "" then "value must not be empty" else null;

  stringEmpty = _spec: _v: null;

  bool =
    _spec: v:
    let
      vl = toLower v;
    in
    if
      elem vl [
        "0"
        "1"
        "true"
        "false"
        "yes"
        "no"
        "on"
        "off"
      ]
    then
      null
    else
      "expected a boolean (0, 1, true, false, yes, no, on, off), got `${str.show v}`";

  uint =
    _spec: v:
    if str.matches "([0-9]+|0[xX][0-9a-fA-F]+)" v then
      null
    else
      "expected an unsigned integer, got `${str.show v}`";

  int =
    _spec: v: if str.matches "-?[0-9]+" v then null else "expected an integer, got `${str.show v}`";

  octal =
    _spec: v:
    if str.matches "0?[0-7]{1,4}" v then
      null
    else
      "expected an octal mode/mask (e.g. `0077`, `0755`, `1777`), got `${str.show v}`";

  uidGid =
    _spec: v:
    if str.matches "([0-9]+|[a-zA-Z_][a-zA-Z0-9_.-]*\\$?)" v then
      null
    else
      "expected a numeric UID/GID or user/group name, got `${str.show v}`";

  path = _spec: v: if v == "" then "path must not be empty" else null;

  enum =
    spec: v:
    let
      vals = spec.values or [ ];
    in
    if elem v vals then
      null
    else
      "expected one of ${str.oneOf vals}, got `${str.show v}`${str.didYouMean vals v}";

  size =
    _spec: v:
    if str.matches "[0-9]+([kKmMgGtTpPeE]|%)?" v then
      null
    else
      "expected a byte size (e.g. `4G`, `512M`, `1024k`, `50%`, `0`), got `${str.show v}`";

  btrfsCompress =
    _spec: v:
    if
      elem v [
        "no"
        "none"
        "lzo"
        "zlib"
        "zstd"
      ]
    then
      null
    else
      let
        mzlib = match "zlib:([0-9]+)" v;
        mzstd = match "zstd:(-?[0-9]+)" v;
      in
      if mzlib != null then
        let
          lvl = lib.toIntBase10 (elemAt mzlib 0);
        in
        if lvl >= 1 && lvl <= 9 then null else "btrfs zlib compression level must be 1..9, got `${v}`"
      else if mzstd != null then
        let
          lvl = parseInt (elemAt mzstd 0);
        in
        if lvl != null && lvl >= -15 && lvl <= 15 then
          null
        else
          "btrfs zstd compression level must be -15..15, got `${v}`"
      else
        "expected `zlib[:1..9]`, `zstd[:-15..15]`, `lzo`, `no`, or `none`, got `${str.show v}`";

  btrfsSpaceCache =
    spec: v:
    let
      vals =
        spec.values or [
          "v1"
          "v2"
        ];
    in
    if elem v vals then
      null
    else
      "expected one of ${str.oneOf vals}, got `${str.show v}`${str.didYouMean vals v}";

  nfsVers =
    _spec: v:
    let
      vals = [
        "2"
        "3"
        "4"
        "4.0"
        "4.1"
        "4.2"
      ];
    in
    if elem v vals then
      null
    else
      "expected NFS version (${str.oneOf vals}), got `${str.show v}`${str.didYouMean vals v}";

  nfsProto =
    _spec: v:
    let
      vals = [
        "tcp"
        "udp"
        "rdma"
        "tcp6"
        "udp6"
        "rdma6"
      ];
    in
    if elem v vals then
      null
    else
      "expected NFS protocol (${str.oneOf vals}), got `${str.show v}`${str.didYouMean vals v}";

  procHidepid =
    _spec: v:
    let
      vals = [
        "0"
        "1"
        "2"
        "4"
        "off"
        "noaccess"
        "invisible"
        "ptraceable"
      ];
    in
    if elem v vals then
      null
    else
      "expected proc hidepid value (${str.oneOf vals}), got `${str.show v}`${str.didYouMean vals v}";

  cifsVers =
    _spec: v:
    let
      vals = [
        "1.0"
        "2.0"
        "2.1"
        "3"
        "3.0"
        "3.02"
        "3.1.1"
        "3.11"
        "default"
      ];
    in
    if elem v vals then
      null
    else
      "expected SMB/CIFS version (${str.oneOf vals}), got `${str.show v}`${str.didYouMean vals v}";

  xfsLogbufs =
    _spec: v:
    let
      n = parseInt v;
    in
    if n != null && n >= 2 && n <= 8 then
      null
    else
      "XFS `logbufs` must be an integer between 2 and 8, got `${str.show v}`";

  systemdDuration =
    _spec: v:
    if isSystemdDuration v then
      null
    else
      "expected a systemd duration (e.g. `30s`, `2min`, `500ms`, `0`, `infinity`), got `${str.show v}`";
}
