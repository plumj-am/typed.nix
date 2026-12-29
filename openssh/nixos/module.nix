# NixOS integration:
#   - `typed.openssh` validates `sshd_config` at eval time against
#     `config.services.openssh.package` and wires it into
#     `services.openssh.settings` and `services.openssh.extraConfig`.
#   - `typed.openssh.client` validates `ssh_config` at eval time against
#     `config.programs.ssh.package` (or `typed.openssh.client.version`) and
#     wires it into `programs.ssh.extraConfig`.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  baseLib = import ../lib { inherit lib; };
  opensshLib = baseLib.forOpenSSH config.services.openssh.package;
  clientLib = baseLib.forOpenSSH (config.programs.ssh.package or pkgs.openssh);
  cfg = config.typed.openssh;
  clientCfg = cfg.client;
  hasConfig = cfg.settings != { } || cfg.matchBlocks != [ ];
  hasClientConfig = clientCfg.settings != { } || clientCfg.hosts != [ ] || clientCfg.matches != [ ];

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
        {
          options.client = lib.mkOption {
            type = lib.types.submoduleWith {
              modules = [
                clientLib.clientModule
                { _module.args.pkgs = pkgs; }
              ];
            };
            default = { };
            description = ''
              OpenSSH client `ssh_config` settings, `Host` blocks, and `Match`
              blocks, validated at evaluation time against `programs.ssh.package`
              (or `typed.openssh.client.version`).
            '';
          };
        }
        { _module.args.pkgs = pkgs; }
      ];
    };
    default = { };
    description = ''
      OpenSSH `sshd_config` and `ssh_config` settings, validated at evaluation
      time.
    '';
  };

  config = lib.mkMerge [
    (lib.mkIf hasConfig {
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
    })

    (lib.mkIf hasClientConfig {
      programs.ssh.extraConfig = clientCfg.result.text;
    })
  ];
}
