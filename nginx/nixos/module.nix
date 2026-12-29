# NixOS integration: `nginx` directives declared under `typed.nginx` are
# validated at eval time against `config.services.nginx.package`, then
# forwarded to `services.nginx.{appendHttpConfig,upstreams,virtualHosts,streamConfig,eventsConfig}`.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  nginxLib = (import ../lib { inherit lib; }).forNginx config.services.nginx.package;
  cfg = config.typed.nginx;

  hasStream =
    cfg.stream.directives != { } || cfg.stream.upstreams != { } || cfg.stream.servers != [ ];
  hasConfig =
    cfg.main != { }
    || cfg.events != { }
    || cfg.http != { }
    || cfg.upstreams != { }
    || cfg.virtualHosts != { }
    || hasStream
    || cfg.assertions != [ ]
    || cfg.warnings != [ ];
in
{
  options.typed.nginx = lib.mkOption {
    type = lib.types.submoduleWith {
      modules = [
        nginxLib.module
        { _module.args.pkgs = pkgs; }
      ];
    };
    default = { };
    description = ''
      Nginx directives, upstreams, virtualHosts, and stream blocks, validated
      at evaluation time against `services.nginx.package`.
    '';
  };

  config = lib.mkIf hasConfig {
    # Force evaluation of `cfg.result` so eval-time validation errors and
    # assertions fire even when only assertions/warnings are declared.
    warnings = builtins.seq cfg.result.text [ ];

    services.nginx.eventsConfig = lib.mkIf (cfg.events != { }) (
      nginxLib.mkExtraConfig {
        context = "events";
        directives = cfg.events;
      }
    );

    services.nginx.appendHttpConfig = lib.mkIf (cfg.result.httpDirectivesText != "") (
      cfg.result.httpDirectivesText
    );

    services.nginx.upstreams = lib.mkIf (cfg.upstreams != { }) (
      lib.mapAttrs (
        name: ups:
        let
          frag = cfg.result.upstreamFragments.${name};
        in
        if builtins.isAttrs ups.servers then
          {
            inherit (ups) servers;
            extraConfig = lib.mkIf (frag.extraConfig != "") frag.extraConfig;
          }
        else
          {
            extraConfig = frag.allDirectivesText;
          }
      ) cfg.upstreams
    );

    services.nginx.virtualHosts = lib.mkIf (cfg.virtualHosts != { }) (
      lib.mapAttrs (
        name: _:
        let
          frag = cfg.result.vhostFragments.${name};
        in
        {
          extraConfig = lib.mkIf (frag.extraConfig != "") frag.extraConfig;
          locations = lib.mapAttrs (_: locText: { extraConfig = locText; }) frag.locations;
        }
      ) cfg.virtualHosts
    );

    services.nginx.streamConfig = lib.mkIf (cfg.result.streamInnerText != "") (
      cfg.result.streamInnerText
    );
  };
}
