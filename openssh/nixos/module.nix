# NixOS integration: `sshd_config` declared under `typed.openssh` is validated
# at eval time against the version of `config.services.openssh.package`, then
# wired into `services.openssh.settings` (global directives, so they override
# NixOS defaults under OpenSSH's first-match-wins semantics) and
# `services.openssh.extraConfig` (attrset/multi-line directives and Match blocks).
{
  config,
  lib,
  pkgs,
  ...
}:
let
  opensshLib = (import ../lib { inherit lib; }).forOpenSSH config.services.openssh.package;
  cfg = config.typed.openssh;
  hasConfig = cfg.settings != { } || cfg.matchBlocks != [ ];

  # Values that NixOS's `services.openssh.settings` accepts directly.
  isNixosSettingValue =
    v:
    v == null
    || lib.isBool v
    || lib.isInt v
    || lib.isString v
    || (lib.isList v && lib.all lib.isString v);

  # Canonicalize directive names when forwarding to `services.openssh.settings`
  # so case-insensitive keys like `passwordauthentication` still override NixOS's
  # `PasswordAuthentication` default.
  byLower = lib.mapAttrs' (k: _: lib.nameValuePair (lib.toLower k) k) opensshLib.schema.directives;
  canonicalName = name: byLower.${lib.toLower name} or name;

  validatedSettings = cfg.result.settings;
  nixosSettings = lib.mapAttrs' (n: v: lib.nameValuePair (canonicalName n) v) (
    lib.filterAttrs (_: isNixosSettingValue) validatedSettings
  );
  extraGlobalSettings = lib.filterAttrs (_: v: !isNixosSettingValue v) validatedSettings;
  extraGlobalText =
    if extraGlobalSettings == { } then
      ""
    else
      (opensshLib.mkConfig { settings = extraGlobalSettings; }).text;
in
{
  options.typed.openssh = lib.mkOption {
    type = lib.types.submoduleWith {
      modules = [
        opensshLib.module
        { _module.args.pkgs = pkgs; }
      ];
    };
    default = { };
    description = ''
      OpenSSH `sshd_config` settings and `Match` blocks, validated at evaluation
      time against `services.openssh.package`.
    '';
  };

  config = lib.mkIf hasConfig {
    # Force evaluation of `cfg.result` so eval-time validation errors and
    # assertions fire before building the system configuration.
    services.openssh.settings = lib.mkIf (nixosSettings != { }) nixosSettings;

    # Non-primitive global directives (e.g. `Subsystem` attrsets or multi-Port
    # lists) are emitted before other `extraConfig` snippets; `Match` blocks are
    # emitted after all global directives.
    services.openssh.extraConfig = lib.mkMerge [
      (lib.mkIf (extraGlobalText != "") (lib.mkBefore extraGlobalText))
      (lib.mkIf (cfg.result.blocksText != "") (lib.mkAfter cfg.result.blocksText))
    ];
  };
}
