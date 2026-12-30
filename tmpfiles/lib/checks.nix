# Cross-rule and semantic checks for systemd `tmpfiles.d(5)` configurations.
{ lib, schema }:
let
  inherit (builtins)
    elem
    foldl'
    ;
  inherit (lib)
    concatStringsSep
    hasPrefix
    optional
    ;

  # Normalize a path for comparison (strip trailing slashes except for `/`).
  # Discard string context so paths containing store-path interpolations can
  # safely be used as attrset keys in cross-rule checks.
  normalizePath =
    rawPath:
    let
      p = builtins.unsafeDiscardStringContext rawPath;
      stripped = lib.removeSuffix "/" p;
    in
    if p == "/" then
      "/"
    else if stripped == "" then
      "/"
    else if stripped != p then
      normalizePath stripped
    else
      p;

  criticalPaths = [
    "/etc"
    "/usr"
    "/var"
    "/boot"
    "/home"
    "/root"
    "/nix"
    "/nix/store"
    "/proc"
    "/sys"
    "/dev"
    "/bin"
    "/sbin"
    "/lib"
  ];

  # Per-rule semantic checks and warnings (after syntax/field parsing succeeds).
  checkRuleSemantics =
    prefix: rule:
    let
      spec = schema.types.${rule.code};
      normPath = normalizePath rule.path;

      deprecatedWarnings = optional (spec ? deprecated) "${prefix}${spec.deprecated}";

      modeWarnings = optional (
        rule.mode != null && !spec.supportsMode
      ) "${prefix}mode `${rule.mode}` has no effect for type `${rule.code}`";

      userWarnings = optional (
        rule.user != null && !spec.supportsOwner
      ) "${prefix}user `${rule.user}` has no effect for type `${rule.code}`";

      groupWarnings = optional (
        rule.group != null && !spec.supportsOwner
      ) "${prefix}group `${rule.group}` has no effect for type `${rule.code}`";

      ageWarnings = optional (
        rule.age != null && !spec.supportsAge
      ) "${prefix}age `${rule.age}` has no effect for type `${rule.code}`";

      # Destructive types D/R on `/` or critical system roots.
      isDestructive = elem rule.code [
        "D"
        "R"
      ];
      rootErrors = optional (
        isDestructive && (normPath == "/" || normPath == "/*")
      ) "${prefix}refusing destructive `${rule.code}` rule on root path `${rule.path}`";

      criticalWarnings = optional (
        isDestructive && elem normPath criticalPaths
      ) "${prefix}destructive `${rule.code}` rule targets critical system path `${rule.path}`";
    in
    {
      errors = rootErrors;
      warnings =
        deprecatedWarnings
        ++ modeWarnings
        ++ userWarnings
        ++ groupWarnings
        ++ ageWarnings
        ++ criticalWarnings;
    };

  # Canonical key to detect exact duplicate rules.
  ruleSignature =
    r:
    concatStringsSep "\t" [
      r.code
      (concatStringsSep "" (lib.sort (a: b: a < b) r.modifiers))
      (normalizePath r.path)
      (if r.mode == null then "-" else r.mode)
      (if r.user == null then "-" else r.user)
      (if r.group == null then "-" else r.group)
      (if r.age == null then "-" else r.age)
      (if r.argument == null then "-" else r.argument)
    ];

  # Inode kind created by creation types.
  createdInodeKind =
    code:
    if
      elem code [
        "f"
        "F"
      ]
    then
      "file"
    else if
      elem code [
        "d"
        "D"
        "v"
        "q"
        "Q"
      ]
    then
      "directory"
    else if code == "L" then
      "symlink"
    else if code == "p" then
      "fifo"
    else if code == "c" then
      "char-device"
    else if code == "b" then
      "block-device"
    else if code == "C" then
      "copy"
    else
      null;

  # Whole-config cross-rule checks (conflicts, duplicates).
  checkWhole =
    rules:
    let
      step =
        acc: r:
        let
          normPath = normalizePath r.path;
          sig = ruleSignature r;
          prior = acc.byPath.${normPath} or [ ];
          isBootOnly = elem "!" r.modifiers;
          isWriteAppend = r.code == "w" && elem "+" r.modifiers;

          dupWarns = optional (elem sig acc.sigs && !isWriteAppend) (
            "duplicate identical rule for path `${r.path}` (${r.code})"
          );

          # Check against all prior rules on the same normalized path.
          checkAgainst =
            prev:
            let
              prevBootOnly = elem "!" prev.modifiers;
              prevSpec = schema.types.${prev.code};
              curSpec = schema.types.${r.code};
              prevKind = createdInodeKind prev.code;
              curKind = createdInodeKind r.code;
            in
            if ruleSignature prev == sig then
              [ ]
            else if
              prevKind != null
              && curKind != null
              && prevKind != curKind
              && prevKind != "copy"
              && curKind != "copy"
            then
              [
                "conflicting rules on path `${r.path}`: `${prev.code}` creates a ${prevKind} while `${r.code}` creates a ${curKind}"
              ]
            else if
              prevBootOnly == isBootOnly
              && (
                (prevSpec.category == "create" && curSpec.category == "remove")
                || (prevSpec.category == "remove" && curSpec.category == "create")
              )
            then
              [
                "conflicting rules on path `${r.path}`: `${prev.code}` (${prevSpec.category}) conflicts with `${r.code}` (${curSpec.category})"
              ]
            else
              [ ];

          conflictErrs = lib.concatMap checkAgainst prior;
        in
        {
          errors = acc.errors ++ conflictErrs;
          warnings = acc.warnings ++ dupWarns;
          sigs = acc.sigs ++ [ sig ];
          byPath = acc.byPath // {
            ${normPath} = prior ++ [ r ];
          };
        };

      res = foldl' step {
        errors = [ ];
        warnings = [ ];
        sigs = [ ];
        byPath = { };
      } rules;
    in
    {
      inherit (res) errors warnings;
    };
in
{
  inherit
    normalizePath
    checkRuleSemantics
    checkWhole
    ;
}
