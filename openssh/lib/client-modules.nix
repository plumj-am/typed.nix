# Module system for OpenSSH client (`ssh_config`): declares `settings`, `hosts`,
# `matches`, `version`, `assertions`, and `warnings`, tracks file locations via
# `definitionsWithLocations`, and produces one consolidated error report.
{
  opensshLib,
  defaultVersion ? null,
}:
{
  lib,
  config,
  options,
  ...
}:
let
  inherit (lib)
    filter
    foldl'
    isAttrs
    mkOption
    types
    unique
    ;

  shared = import ../../lib/modules.nix { inherit lib; };
  inherit (shared) filesFor;

  effectiveLib =
    if config.version != null then
      opensshLib.forVersion config.version
    else if defaultVersion != null then
      opensshLib.forVersion defaultVersion
    else
      opensshLib;

  checked = effectiveLib.validateClient {
    inherit (config) settings hosts matches;
  };

  attachFiles =
    p:
    let
      files =
        if p.scope == "settings" then
          filesFor options.settings p.path
        else if p.scope == "hosts" then
          filesFor options.hosts [ ]
        else if p.scope == "matches" then
          filesFor options.matches [ ]
        else
          [ ];
    in
    p // { inherit files; };

  errors = map attachFiles checked.problems;
  failedAssertions = map (a: a.message) (filter (a: !a.assertion) config.assertions);
  warnings = checked.warnings ++ config.warnings;

  report = shared.formatReport errors failedAssertions;

  isPlainAttrs = v: isAttrs v && !(v ? outPath);

  settingValueType = lib.mkOptionType {
    name = "opensshClientSettingValue";
    description = "ssh_config directive value (bool, int, string, path, list, or attrset)";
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

  hostBlockType = types.submodule {
    options = {
      host = mkOption {
        type = types.oneOf [
          types.str
          (types.listOf types.str)
        ];
        example = "git.example.com";
        description = ''
          Host pattern(s) as either a space-separated string (e.g.
          `"builder1 builder2"` or `"*"`) or a list of strings.
        '';
      };

      settings = mkOption {
        type = types.attrsOf settingValueType;
        default = { };
        example = {
          User = "git";
          IdentityFile = "~/.ssh/id_ed25519";
        };
        description = "Directives applied when this Host block matches.";
      };
    };
  };

  matchBlockType = types.submodule {
    options = {
      match = mkOption {
        type = types.oneOf [
          types.str
          (types.attrsOf types.anything)
        ];
        example = "host *.internal !host bastion.internal";
        description = ''
          Client Match condition as either an OpenSSH condition string (e.g.
          `"host *.internal user admin"`, `"canonical host *.corp"`, `"final all"`)
          or an attribute set (e.g. `{ host = "*.internal"; user = "admin"; }`).
        '';
      };

      settings = mkOption {
        type = types.attrsOf settingValueType;
        default = { };
        example = {
          ProxyJump = "bastion.internal";
        };
        description = "Directives applied when this Match block matches.";
      };
    };
  };
in
{
  options = {
    version = mkOption {
      type = types.nullOr types.str;
      default = null;
      example = "10.6";
      description = ''
        OpenSSH schema version to validate against (e.g. `"9.6"`, `"10.6"`).
        When `null`, defaults to the version derived from the system's OpenSSH
        package (or the newest supported schema).
      '';
    };

    settings = mkOption {
      type = types.attrsOf settingValueType;
      default = { };
      example = {
        StrictHostKeyChecking = "accept-new";
        IdentitiesOnly = true;
      };
      description = ''
        Global `ssh_config` directives emitted before all `Host` and `Match`
        blocks.
      '';
    };

    hosts = mkOption {
      type = types.listOf hostBlockType;
      default = [ ];
      example = [
        {
          host = "gerrit";
          settings = {
            HostName = "gerrit.example.com";
            Port = 29418;
          };
        }
      ];
      description = ''
        Ordered list of `Host` blocks (OpenSSH `ssh_config` uses first-match-wins).
      '';
    };

    matches = mkOption {
      type = types.listOf matchBlockType;
      default = [ ];
      example = [
        {
          match = "localnetwork 10.0.0.0/8";
          settings.ForwardAgent = true;
        }
      ];
      description = ''
        Ordered list of client `Match` blocks emitted after `Host` blocks.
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
      description = "The validated ssh_config: { text, globalText, blocksText, settings, hosts, matches, warnings }.";
    };
  };

  config = {
    _module.args.openssh = effectiveLib;

    problems = {
      inherit errors warnings;
      assertions = failedAssertions;
    };

    result =
      if errors != [ ] || failedAssertions != [ ] then
        throw "typed-openssh.nix: invalid ssh_config (checked against OpenSSH ${effectiveLib.version}):\n${report}"
      else
        lib.foldr (w: lib.warn "typed-openssh.nix: ${w}") {
          inherit (config) settings hosts matches;
          inherit (checked) text globalText blocksText;
          inherit warnings;
        } warnings;
  };
}
