# NixOS integration: Forgejo `app.ini` settings declared under `typed.forgejo`
# are validated at eval time against the version of `config.services.forgejo.package`,
# then forwarded to `services.forgejo.settings`.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  forgejoLib = (import ../lib { inherit lib; }).forForgejo config.services.forgejo.package;
  cfg = config.typed.forgejo;
  hasSettings = cfg.settings != { };
  hasConfig = hasSettings || cfg.assertions != [ ] || cfg.warnings != [ ];
in
{
  options.typed.forgejo = lib.mkOption {
    type = lib.types.submoduleWith {
      modules = [
        forgejoLib.module
        { _module.args.pkgs = pkgs; }
      ];
    };
    default = { };
    description = ''
      Forgejo `app.ini` settings, validated at evaluation time against
      `services.forgejo.package` and forwarded to `services.forgejo.settings`.
    '';
  };

  config = lib.mkIf hasConfig {
    # Force evaluation of `cfg.result` via NixOS assertions so eval-time
    # validation errors, assertions, and warnings fire even when only
    # `assertions` or `warnings` are declared.
    assertions = [
      {
        assertion = builtins.seq cfg.result true;
        message = "typed.forgejo validation";
      }
    ];

    # Priority 90 overrides NixOS's un-defaulted `services.forgejo.settings`
    # values (priority 100) while still yielding to `mkForce` (50).
    services.forgejo.settings = lib.mkIf hasSettings (
      lib.mapAttrs (_: lib.mapAttrs (_: lib.mkOverride 90)) cfg.result.nixosSettings
    );
  };
}
