# Module system for typed-openssh.nix: declares `settings`, `matchBlocks`,
# `assertions`, and `warnings`, tracks file locations via
# `definitionsWithLocations`, and produces one consolidated error report.
{
  checkConfig',
  version,
  opensshLib,
}:
{
  lib,
  config,
  options,
  ...
}:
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

  checked = checkConfig' {
    inherit (config) settings matchBlocks;
  };

  attachFiles =
    p:
    let
      files =
        if p.scope == "settings" then
          filesFor options.settings p.path
        else if p.scope == "matchBlocks" then
          filesFor options.matchBlocks [ ]
        else
          [ ];
    in
    p // { inherit files; };

  errors = map attachFiles checked.problems;
  failedAssertions = map (a: a.message) (filter (a: !a.assertion) config.assertions);
  warnings = checked.warnings ++ config.warnings;

  report =
    concatMapStrings (
      e:
      "  - ${e.message}\n"
      + lib.optionalString (e.files != [ ]) "    set in ${concatStringsSep ", " e.files}\n"
    ) errors
    + lib.optionalString (failedAssertions != [ ]) (
      "\nfailed assertions:\n" + concatMapStrings (m: "  - ${m}\n") failedAssertions
    );

  isPlainAttrs = v: isAttrs v && !(v ? outPath);

  settingValueType = lib.mkOptionType {
    name = "opensshSettingValue";
    description = "sshd_config directive value (bool, int, string, path, list, or attrset)";
    check =
      v:
      v == null
      || lib.isBool v
      || lib.isInt v
      || lib.isString v
      || lib.isPath v
      || (isAttrs v && v ? outPath)
      || lib.isList v
      || isPlainAttrs v;
    merge =
      loc: defs:
      let
        vals = map (d: d.value) defs;
      in
      if lib.all lib.isList vals then
        unique (lib.concatLists vals)
      else if lib.all isPlainAttrs vals then
        foldl' (acc: x: acc // x) { } vals
      else
        lib.mergeEqualOption loc defs;
  };

  matchBlockType = types.submodule {
    options = {
      match = mkOption {
        type = types.oneOf [
          types.str
          (types.attrsOf types.anything)
        ];
        example = "User alice Address 10.0.0.0/8";
        description = ''
          Match condition as either an OpenSSH condition string (e.g.
          `"User alice,bob Address 10.0.0.0/8"`, `"All"`, `"Invalid-User"`)
          or an attribute set (e.g. `{ User = [ "alice" "bob" ]; Address = "10.0.0.0/8"; }`).
        '';
      };

      settings = mkOption {
        type = types.attrsOf settingValueType;
        default = { };
        example = {
          AllowTcpForwarding = false;
          X11Forwarding = false;
        };
        description = "Directives applied when this Match block matches.";
      };
    };
  };
in
{
  options = {
    settings = mkOption {
      type = types.attrsOf settingValueType;
      default = { };
      example = {
        Port = 22;
        PermitRootLogin = "no";
        PasswordAuthentication = false;
      };
      description = ''
        Global `sshd_config` directives. Always emitted before all `Match`
        blocks so Match scoping can never accidentally capture global settings.
      '';
    };

    matchBlocks = mkOption {
      type = types.listOf matchBlockType;
      default = [ ];
      example = [
        {
          match = "Group sftp-only";
          settings = {
            ChrootDirectory = "/srv/sftp/%u";
            ForceCommand = "internal-sftp";
            AllowTcpForwarding = false;
          };
        }
      ];
      description = ''
        Ordered list of `Match` blocks emitted after all global directives.
      '';
    };

    assertions = mkOption {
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

    warnings = mkOption {
      type = types.listOf types.str;
      default = [ ];
      description = "Messages to emit during evaluation.";
    };

    problems = mkOption {
      type = types.raw;
      readOnly = true;
      internal = true;
      description = "What `result` reports: { errors, assertions, warnings }.";
    };

    result = mkOption {
      type = types.raw;
      readOnly = true;
      internal = true;
      description = "The validated sshd_config: { text, settings, matchBlocks }.";
    };
  };

  config = {
    _module.args.openssh = opensshLib;

    problems = {
      inherit errors warnings;
      assertions = failedAssertions;
    };

    result =
      if errors != [ ] || failedAssertions != [ ] then
        throw "typed-openssh.nix: invalid sshd_config (checked against OpenSSH ${version}):\n${report}"
      else
        lib.foldr (w: lib.warn "typed-openssh.nix: ${w}") {
          inherit (config) settings matchBlocks;
          inherit (checked) text globalText blocksText;
          inherit warnings;
        } warnings;
  };
}
