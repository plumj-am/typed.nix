# nix-darwin integration:
#   - `typed.openssh` validates `sshd_config` at eval time and wires it into
#     `services.openssh.extraConfig`.
#   - `typed.openssh.client` validates `ssh_config` at eval time and wires it
#     into `programs.ssh.extraConfig`.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  opensshLib = (import ../lib { inherit lib; }).forOpenSSH pkgs.openssh;
  cfg = config.typed.openssh;
  clientCfg = cfg.client;
  hasConfig = cfg.settings != { } || cfg.matchBlocks != [ ];
  hasClientConfig = clientCfg.settings != { } || clientCfg.hosts != [ ] || clientCfg.matches != [ ];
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
                opensshLib.clientModule
                { _module.args.pkgs = pkgs; }
              ];
            };
            default = { };
            description = ''
              OpenSSH client `ssh_config` settings, `Host` blocks, and `Match`
              blocks, validated at evaluation time against `pkgs.openssh` (or
              `typed.openssh.client.version`).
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
      services.openssh.extraConfig = lib.mkMerge [
        (lib.mkIf (cfg.result.globalText != "") (lib.mkBefore cfg.result.globalText))
        (lib.mkIf (cfg.result.blocksText != "") (lib.mkAfter cfg.result.blocksText))
      ];
    })

    (lib.mkIf hasClientConfig {
      programs.ssh.extraConfig = clientCfg.result.text;
    })
  ];
}
