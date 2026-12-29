# Whole-config and semantic checks for typed-gitconfig.nix.
{ lib }:
let
  inherit (builtins)
    concatLists
    elem
    filter
    ;
  inherit (lib)
    optional
    toLower
    ;

  isFalseVal =
    v:
    elem (toLower v) [
      "false"
      "no"
      "off"
      "0"
    ];

  # Check a single validated entry for deprecation and security/footgun warnings.
  checkEntryWarnings =
    entry:
    let
      secLower = toLower entry.section;
      keyLower = toLower entry.key;
      displayKey =
        if entry.subsection == null then
          "${entry.section}.${entry.key}"
        else
          "${entry.section}.\"${entry.subsection}\".${entry.key}";

      depWarn = optional (entry.meta ? deprecated) {
        path = entry.path;
        message = "`${displayKey}` is deprecated: ${entry.meta.deprecated}";
      };

      sslVerifyWarn = optional (secLower == "http" && keyLower == "sslverify" && isFalseVal entry.value) {
        path = entry.path;
        message = "`${displayKey} = false` disables TLS certificate verification";
      };

      pushMatchingWarn =
        optional
          (
            secLower == "push"
            && entry.subsection == null
            && keyLower == "default"
            && toLower entry.value == "matching"
          )
          {
            path = entry.path;
            message = "`push.default = matching` is legacy Git 1.x behavior and may push unintended branches; prefer `simple` or `current`";
          };
    in
    depWarn ++ sslVerifyWarn ++ pushMatchingWarn;

  # Detect duplicate sections or keys that differ only by case.
  checkCaseDuplicates =
    sections: entries:
    let
      # Duplicate top-level sections differing only by case (e.g. `core` and `Core`).
      secGroups = lib.groupBy toLower sections;
      secDupErrors = concatLists (
        lib.mapAttrsToList (
          _: names:
          if builtins.length names > 1 then
            [
              {
                scope = "settings";
                path = [ (lib.head names) ];
                message = "duplicate section names differing only by case: ${
                  lib.concatStringsSep ", " (map (n: "`${n}`") names)
                }";
              }
            ]
          else
            [ ]
        ) secGroups
      );

      # Duplicate keys within the same `(section, subsection)` differing only by case.
      # Group by (lower section, exact subsection, lower key), then check distinct original key names.
      entryGroups = lib.groupBy (
        e:
        "${toLower e.section}\0${
          if e.subsection == null then "" else "1:${e.subsection}"
        }\0${toLower e.key}"
      ) entries;

      keyDupErrors = concatLists (
        lib.mapAttrsToList (
          _: group:
          let
            distinctKeys = lib.unique (map (e: e.key) group);
            first = lib.head group;
            secDisplay =
              if first.subsection == null then first.section else "${first.section}.\"${first.subsection}\"";
          in
          if builtins.length distinctKeys > 1 then
            [
              {
                scope = "settings";
                path = first.path;
                message = "duplicate keys in `${secDisplay}` differing only by case: ${
                  lib.concatStringsSep ", " (map (k: "`${k}`") distinctKeys)
                }";
              }
            ]
          else
            [ ]
        ) entryGroups
      );
    in
    secDupErrors ++ keyDupErrors;
in
{
  sections,
  entries,
}:
{
  errors = checkCaseDuplicates sections entries;
  warnings = concatLists (map checkEntryWarnings entries);
}
