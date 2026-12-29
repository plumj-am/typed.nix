# Whole-config semantic checks:
#   - Setting both `<name>` and `extra-<name>` in the same config
#   - Setting both an alias and its canonical name (or two aliases of the same setting)
#   - Using a setting gated on an experimental feature not enabled in
#     `experimental-features` / `extra-experimental-features`
#   - Security warnings (e.g. `sandbox = false`, `require-sigs = false`,
#     `allow-unsafe-native-code-during-evaluation = true`, `trusted-users` containing `*`)
{ lib, schema }:
let
  str = import ./strings.nix { inherit lib; };
  inherit (builtins)
    concatLists
    elem
    filter
    head
    length
    ;
  inherit (lib)
    mapAttrsToList
    optional
    optionals
    ;
in
# `entries` is a list of validated setting entries:
#   { name, canonical, isExtra, isAlias, meta, value }
entries:
let
  # Collect all enabled experimental features from experimental-features / extra-experimental-features.
  enabledFeatures = concatLists (
    map (e: str.words e.value) (filter (e: e.canonical == "experimental-features") entries)
  );

  byCanonical = lib.groupBy (e: e.canonical) entries;

  # 1. Alias / canonical conflicts (same isExtra polarity, different written names).
  aliasConflicts = concatLists (
    mapAttrsToList (
      canonical: group:
      let
        baseGroup = filter (e: !e.isExtra) group;
        extraGroup = filter (e: e.isExtra) group;
        checkGroup =
          g:
          optionals (length g > 1) [
            {
              setting = canonical;
              message = "conflicting settings ${
                str.oneOf (map (e: "`${e.name}`") g)
              } all configure `${canonical}`";
            }
          ];
      in
      checkGroup baseGroup ++ checkGroup extraGroup
    ) byCanonical
  );

  # 2. Setting both `<name>` and `extra-<name>` with overlapping values (warning).
  # Note: setting `substituters` (e.g. NixOS default cache) alongside non-overlapping
  # `extra-substituters` is standard in NixOS, so we only warn when entries overlap.
  extraBothWarnings = concatLists (
    mapAttrsToList (
      canonical: group:
      let
        baseWords = concatLists (map (e: str.words e.value) (filter (e: !e.isExtra) group));
        extraWords = concatLists (map (e: str.words e.value) (filter (e: e.isExtra) group));
        overlap = lib.unique (filter (w: elem w baseWords) extraWords);
      in
      optional (overlap != [ ]) {
        setting = canonical;
        message = "`${canonical}` and `extra-${canonical}` contain duplicate entries: ${lib.concatStringsSep ", " overlap}";
      }
    ) byCanonical
  );

  # 3. Missing experimental feature gate (error).
  # Only flag when the setting is actively set to a non-empty / non-false value
  # (or any value for non-bool settings when gated).
  missingFeatureErrors = concatLists (
    map (
      e:
      let
        req = e.meta.experimentalFeature or null;
        isInert = (e.meta.parser == "bool" && e.value == "false") || e.value == "";
      in
      optional (req != null && !isInert && !elem req enabledFeatures) {
        setting = e.name;
        message = "`${e.name}` requires experimental feature `${req}`, which is not enabled in `experimental-features` or `extra-experimental-features`";
      }
    ) entries
  );

  # 4. Security warnings.
  securityWarnings = concatLists (
    map (
      e:
      optional (e.canonical == "sandbox" && e.value == "false") {
        setting = e.name;
        message = "`sandbox = false` disables build sandboxing; builds can access the host filesystem and network";
      }
      ++ optional (e.canonical == "require-sigs" && e.value == "false") {
        setting = e.name;
        message = "`require-sigs = false` disables binary cache signature verification";
      }
      ++ optional (e.canonical == "allow-unsafe-native-code-during-evaluation" && e.value == "true") {
        setting = e.name;
        message = "`allow-unsafe-native-code-during-evaluation = true` allows Nix evaluation to load arbitrary native plugins";
      }
      ++ optional (e.canonical == "trusted-users" && elem "*" (str.words e.value)) {
        setting = e.name;
        message = "`${e.name}` contains `*`, granting root-equivalent Nix daemon access to all local users";
      }
    ) entries
  );

  # 5. Deprecation / alias hints (informational warnings? Keep aliases valid without warning unless conflicting,
  #    or only warn on conflict; keeping aliases clean so existing configs don't get noisy).
in
{
  errors = aliasConflicts ++ missingFeatureErrors;
  warnings = extraBothWarnings ++ securityWarnings;
}
