# Whole-config semantic checks and warnings for typed-limits.nix.
{
  lib,
  schema,
}:
let
  inherit (builtins)
    attrValues
    elem
    foldl'
    ;
  inherit (lib)
    concatMap
    optional
    ;

  # Typical Linux default `/proc/sys/fs/nr_open`.
  typicalNrOpen = 1048576;

  # Items whose soft/hard limits are independent rlimits enforced by setrlimit(2).
  rlimitItems = [
    "as"
    "core"
    "cpu"
    "data"
    "fsize"
    "locks"
    "memlock"
    "msgqueue"
    "nice"
    "nofile"
    "nproc"
    "rss"
    "rtprio"
    "rttime"
    "sigpending"
    "stack"
  ];

  # Returns true when `soft` exceeds `hard` for `item`.
  softExceedsHard =
    item: soft: hard:
    if item == "nice" then
      # In pam_limits, rlim = 20 - nice, so a lower nice value is a higher limit.
      soft.numericValue < hard.numericValue
    else if soft.isUnlimited && !hard.isUnlimited then
      true
    else if !soft.isUnlimited && !hard.isUnlimited then
      soft.numericValue > hard.numericValue
    else
      false;

  # Input: list of validated entries:
  #   { idx, domain, domainMeta, type, item, value, isUnlimited, numericValue }
  # Output: { errors, warnings }
  checkWhole =
    entries:
    let
      # 1. `%`, `%group`, `%:<gid>` domains are only valid for `maxlogins`.
      percentErrors = concatMap (
        e:
        optional (
          e.domainMeta.isPercent && e.item != "maxlogins"
        ) "limits[${toString e.idx}]: `${e.domain}` domain is only valid for `maxlogins`, not `${e.item}`"
      ) entries;

      # 2. Duplicate `(domain, type, item)` entries.
      dupRes =
        foldl'
          (
            st: e:
            let
              key = "${e.domain}\t${e.type}\t${e.item}";
            in
            if st.seen ? ${key} then
              let
                prev = st.seen.${key};
              in
              st
              // {
                seen = st.seen // {
                  ${key} = e;
                };
                warnings = st.warnings ++ [
                  "limits[${toString e.idx}]: duplicate entry for (${e.domain}, ${e.type}, ${e.item}); previously set at limits[${toString prev.idx}] to `${prev.value}` (later entry overrides earlier)"
                ];
              }
            else
              st
              // {
                seen = st.seen // {
                  ${key} = e;
                };
              }
          )
          {
            seen = { };
            warnings = [ ];
          }
          entries;

      # 3. Soft limit > hard limit for the same `(domain, item)`.
      effectiveByPair = foldl' (
        acc: e:
        if !(elem e.item rlimitItems) then
          acc
        else
          let
            key = "${e.domain}\t${e.item}";
            cur =
              acc.${key} or {
                inherit (e) domain item;
                soft = null;
                hard = null;
              };
            next =
              if e.type == "-" then
                cur
                // {
                  soft = e;
                  hard = e;
                }
              else if e.type == "soft" then
                cur // { soft = e; }
              else
                cur // { hard = e; };
          in
          acc // { ${key} = next; }
      ) { } entries;

      softHardErrors = concatMap (
        pair:
        optional (pair.soft != null && pair.hard != null && softExceedsHard pair.item pair.soft pair.hard) (
          if pair.item == "nice" then
            "(${pair.domain}, nice): soft limit (${pair.soft.value}) exceeds hard limit (${pair.hard.value}); lower nice values grant higher priority"
          else
            "(${pair.domain}, ${pair.item}): soft limit (${pair.soft.value}) exceeds hard limit (${pair.hard.value})"
        )
      ) (attrValues effectiveByPair);

      # 4. `nofile` exceeding typical `fs.nr_open` (1048576).
      nofileWarnings = concatMap (
        e:
        optional
          (e.item == "nofile" && !e.isUnlimited && e.numericValue != null && e.numericValue > typicalNrOpen)
          "limits[${toString e.idx}]: `nofile` (${e.value}) exceeds typical Linux default `fs.nr_open` (${toString typicalNrOpen}); ensure `fs.nr_open` is raised accordingly"
      ) entries;

      # 5. `memlock = unlimited` (or `infinity` / `-1`) with wildcard `*` domain.
      memlockWarnings = concatMap (
        e:
        optional (e.domain == "*" && e.item == "memlock" && e.isUnlimited)
          "limits[${toString e.idx}]: `memlock = ${e.value}` for wildcard `*` domain allows any user to lock unlimited memory"
      ) entries;
    in
    {
      errors = percentErrors ++ softHardErrors;
      warnings = dupRes.warnings ++ nofileWarnings ++ memlockWarnings;
    };
in
{
  inherit
    checkWhole
    typicalNrOpen
    ;
}
