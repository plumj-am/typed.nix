# Shared NixOS-style module helpers used by all typed.nix sub-libraries.
{ lib }:
let
  inherit (lib)
    concatMap
    concatMapStrings
    concatStringsSep
    filter
    foldl'
    isAttrs
    mkOption
    optional
    optionals
    types
    unique
    ;
in
rec {
  # Discharge mkIf, mkMerge, mkOrder, and mkOverride wrappers to locate
  # defining files.
  dischargeProperties =
    v:
    let
      t = v._type or null;
    in
    if !isAttrs v then
      [ v ]
    else if t == "merge" then
      concatMap dischargeProperties v.contents
    else if t == "if" then
      optionals v.condition (dischargeProperties v.content)
    else if t == "order" then
      dischargeProperties v.content
    else
      [ v ];

  # Collect the files that defined a value at `path` within `option`.
  filesFor =
    option: path:
    let
      discharge =
        defs:
        lib.filterOverrides (
          concatMap (
            d:
            map (value: {
              inherit (d) file;
              inherit value;
            }) (dischargeProperties d.value)
          ) defs
        );
      descend =
        defs: name:
        concatMap (
          d:
          optional (isAttrs d.value && d.value ? ${name}) {
            inherit (d) file;
            value = d.value.${name};
          }
        ) (discharge defs);
    in
    filter (f: f != (lib.modules.unknownModule or "<unknown-file>")) (
      unique (map (d: toString d.file) (discharge (foldl' descend option.definitionsWithLocations path)))
    );

  assertionsOption = mkOption {
    type = types.listOf (
      types.submodule {
        options = {
          assertion = mkOption { type = types.bool; };
          message = mkOption { type = types.str; };
        };
      }
    );
    default = [ ];
    description = "Conditions that must hold, each with the message to fail with if it doesn't.";
  };

  warningsOption = mkOption {
    type = types.listOf types.str;
    default = [ ];
    description = "Messages to emit during evaluation.";
  };

  formatReport =
    errors: failedAssertions:
    concatMapStrings (
      e:
      "  - ${e.message}\n"
      + lib.optionalString (e.files != [ ]) "    set in ${concatStringsSep ", " e.files}\n"
    ) errors
    + lib.optionalString (failedAssertions != [ ]) (
      "\nfailed assertions:\n" + concatMapStrings (m: "  - ${m}\n") failedAssertions
    );
}
