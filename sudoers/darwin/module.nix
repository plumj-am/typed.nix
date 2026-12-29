# nix-darwin integration: sudoers configuration declared under `typed.sudoers`
# is validated at eval time and wired into `security.sudo.extraConfig`.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  sudoersLib = import ../lib { inherit lib; };
  cfg = config.typed.sudoers;
  hasAliases =
    cfg.aliases.users != { }
    || cfg.aliases.runas != { }
    || cfg.aliases.hosts != { }
    || cfg.aliases.commands != { };
  hasConfig = cfg.defaults != { } || hasAliases || cfg.rules != [ ];
in
{
  options.typed.sudoers = lib.mkOption {
    type = lib.types.submoduleWith {
      modules = [
        sudoersLib.module
        { _module.args.pkgs = pkgs; }
      ];
    };
    default = { };
    description = ''
      Sudoers `Defaults`, aliases, and privilege rules validated at evaluation
      time and emitted into `security.sudo.extraConfig`.
    '';
  };

  config = lib.mkIf hasConfig {
    security.sudo.extraConfig = cfg.result.text;
  };
}
