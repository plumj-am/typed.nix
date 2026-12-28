# Eval-time validators for Linux sysctl values and kernel command-line params.
{
  lib,
  schema,
}:
let
  str = import ./strings.nix { inherit lib; };
  inherit (builtins)
    elem
    elemAt
    foldl'
    length
    ;
  inherit (lib)
    concatStringsSep
    ;

  checkEnum =
    values: s:
    if elem s values then
      null
    else
      "expected one of ${str.oneOf values}${str.didYouMean values s}";

  checkIntTuple =
    spec: s:
    let
      ws = str.words s;
      minCount = spec.minCount or spec.count;
      maxCount = spec.count;
      lo = spec.min or null;
      hi = spec.max or null;
      ordered = spec.ordered or false;
      nums = map str.toSignedInt ws;
      badIdx = foldl' (
        acc: i:
        if acc != null then
          acc
        else
          let
            n = elemAt nums i;
          in
          if n == null || (lo != null && n < lo) || (hi != null && n > hi) then
            i
          else
            null
      ) null (lib.genList lib.id (length nums));
      orderErr =
        if !ordered || length nums < 2 then
          null
        else
          foldl' (
            acc: i:
            if acc != null then
              acc
            else
              let
                a = elemAt nums i;
                b = elemAt nums (i + 1);
              in
              if a > b then
                "values must be non-decreasing (${toString a} > ${toString b})"
              else
                null
          ) null (lib.genList lib.id (length nums - 1));
    in
    if length ws < minCount || length ws > maxCount then
      if minCount == maxCount then
        "expected ${toString maxCount} whitespace-separated integers (got ${toString (length ws)})"
      else
        "expected ${toString minCount} to ${toString maxCount} whitespace-separated integers (got ${toString (length ws)})"
    else if badIdx != null then
      let
        raw = elemAt ws badIdx;
        rangeMsg =
          if lo != null && hi != null then
            "between ${toString lo} and ${toString hi}"
          else if lo != null then
            ">= ${toString lo}"
          else if hi != null then
            "<= ${toString hi}"
          else
            "valid";
      in
      "element #${toString (badIdx + 1)} (`${raw}`) must be an integer ${rangeMsg}"
    else
      orderErr;

  sysctl = {
    bool01 =
      _spec: s:
      if s == "0" || s == "1" then
        null
      else
        "expected 0 or 1 (or a Nix boolean)";

    int =
      spec: s:
      str.intBetween (spec.min or null) (spec.max or null) s;

    bitmask =
      spec: s:
      str.intBetween (spec.min or 0) (spec.max or null) s;

    port_range =
      _spec: s:
      let
        ws = str.words s;
      in
      if length ws != 2 then
        "expected two whitespace-separated port numbers (`low high`)"
      else
        let
          lo = str.toSignedInt (elemAt ws 0);
          hi = str.toSignedInt (elemAt ws 1);
        in
        if lo == null || lo < 1 || lo > 65535 then
          "low port `${elemAt ws 0}` must be an integer from 1 to 65535"
        else if hi == null || hi < 1 || hi > 65535 then
          "high port `${elemAt ws 1}` must be an integer from 1 to 65535"
        else if lo > hi then
          "low port (${toString lo}) must be <= high port (${toString hi})"
        else
          null;

    int_tuple = checkIntTuple;

    congestion_control = _spec: checkEnum schema.enums.congestion_control;

    qdisc = _spec: checkEnum schema.enums.qdisc;

    string = _spec: _s: null;
  };

  requireValue =
    fn: spec: arg:
    if !arg.hasValue then
      "requires a value (`<param>=<value>`)"
    else
      fn spec arg.value;

  kernelParams = {
    flag =
      _spec: arg:
      if arg.hasValue then
        "is a boolean flag and does not take a value (`=${arg.value}`)"
      else
        null;

    flag_or_enum =
      spec: arg:
      if !arg.hasValue then
        null
      else
        checkEnum spec.values arg.value;

    flag_or_nonempty =
      _spec: arg:
      if !arg.hasValue then
        null
      else if arg.value == "" then
        "value after `=` must not be empty"
      else
        null;

    bool01 = requireValue (
      _spec: v:
      if v == "0" || v == "1" then
        null
      else
        "expected `0` or `1`"
    );

    bool01_or_flag =
      _spec: arg:
      if !arg.hasValue then
        null
      else if arg.value == "0" || arg.value == "1" then
        null
      else
        "expected bare flag, `0`, or `1`";

    bool01_or_on_off = requireValue (
      _spec: v:
      if elem v [ "0" "1" "on" "off" ] then
        null
      else
        "expected one of 0, 1, on, off"
    );

    on_off = requireValue (
      _spec: v:
      if v == "on" || v == "off" then
        null
      else
        "expected `on` or `off`"
    );

    enum = requireValue (spec: checkEnum spec.values);

    int = requireValue (
      spec: v:
      str.intBetween (spec.min or null) (spec.max or null) v
    );

    lsm_list = requireValue (
      _spec: v:
      if v == "" then
        "expected a comma-separated list of LSM names"
      else
        let
          items = lib.splitString "," v;
          validLsms = schema.enums.lsm;
          checkState = foldl' (
            st: item:
            if st.error != null then
              st
            else if item == "" then
              st // { error = "contains an empty LSM entry"; }
            else if !(elem item validLsms) then
              st // { error = "unknown LSM `${item}`${str.didYouMean validLsms item}"; }
            else if elem item st.seen then
              st // { error = "duplicate LSM `${item}` in list"; }
            else
              st // { seen = st.seen ++ [ item ]; }
          ) { seen = [ ]; error = null; } items;
        in
        checkState.error
    );

    zswap_compressor = requireValue (_spec: checkEnum schema.enums.zswap_compressor);

    zswap_zpool = requireValue (_spec: checkEnum schema.enums.zswap_zpool);

    nonempty = requireValue (
      _spec: v:
      if v == "" then
        "value after `=` must not be empty"
      else
        null
    );
  };
in
{
  inherit sysctl kernelParams;
}
