# Cross-option invariants and high-signal warnings for Docker `daemon.json`.
{ lib, schema }:
let
  inherit (builtins)
    elem
    isBool
    isList
    isString
    ;
  inherit (lib)
    any
    hasPrefix
    optional
    ;

  isTrue = cfg: k: (cfg ? ${k}) && isBool cfg.${k} && cfg.${k};
  isSet = cfg: k: (cfg ? ${k}) && cfg.${k} != null && cfg.${k} != "" && cfg.${k} != [ ];

  swarmKeys = [
    "swarm-default-advertise-addr"
    "swarm-raft-heartbeat-tick"
    "swarm-raft-election-tick"
  ];

  # Built-in runtime names that do not need an entry in `runtimes`.
  builtinRuntimes = [
    "runc"
    "io.containerd.runc.v2"
  ];

  checkWhole =
    cfg:
    let
      # --- Hard errors (rejected by dockerd or broken at daemon start) ------

      embeddedCriErr = optional (
        (cfg ? features)
        && ((cfg.features."embedded-containerd" or false) == true)
        && isTrue cfg "cri-containerd"
      ) "`features.embedded-containerd` and `cri-containerd` cannot both be enabled";

      bothGatewayErr = optional (
        isSet cfg "host-gateway-ip" && isSet cfg "host-gateway-ips"
      ) "`host-gateway-ip` and `host-gateway-ips` must not both be specified";

      tlsVerifyErr =
        let
          tlsActive = isTrue cfg "tlsverify" || isTrue cfg "tls";
          missingCert = !(isSet cfg "tlscert");
          missingKey = !(isSet cfg "tlskey");
          missingCa = isTrue cfg "tlsverify" && !(isSet cfg "tlscacert");
        in
        optional (tlsActive && (missingCert || missingKey || missingCa)) (
          let
            flag = if isTrue cfg "tlsverify" then "tlsverify" else "tls";
            missing =
              optional missingCa "`tlscacert`"
              ++ optional missingCert "`tlscert`"
              ++ optional missingKey "`tlskey`";
          in
          "`${flag} = true` requires ${lib.concatStringsSep ", " missing} to be set"
        );

      fixedCidrV6Err = optional (
        isSet cfg "fixed-cidr-v6" && !(isTrue cfg "ipv6")
      ) "`fixed-cidr-v6` requires `ipv6 = true`";

      bip6Err = optional (isSet cfg "bip6" && !(isTrue cfg "ipv6")) "`bip6` requires `ipv6 = true`";

      defaultGatewayV6Err = optional (
        isSet cfg "default-gateway-v6" && !(isTrue cfg "ipv6")
      ) "`default-gateway-v6` requires `ipv6 = true`";

      defaultRuntimeErr =
        let
          dr = cfg."default-runtime" or null;
          defined = cfg.runtimes or { };
        in
        optional (
          dr != null && isString dr && dr != "" && !(elem dr builtinRuntimes) && !(defined ? ${dr})
        ) "`default-runtime` is set to `${dr}`, which is not defined in `runtimes`";

      errors =
        embeddedCriErr
        ++ bothGatewayErr
        ++ tlsVerifyErr
        ++ fixedCidrV6Err
        ++ bip6Err
        ++ defaultGatewayV6Err
        ++ defaultRuntimeErr;

      # --- Warnings (valid JSON/config, but hazardous or deprecated) --------

      liveRestoreUsernsWarn = optional (
        isTrue cfg "live-restore" && isSet cfg "userns-remap"
      ) "`live-restore` combined with `userns-remap` may cause container restore issues";

      liveRestoreSwarmWarn = optional (
        isTrue cfg "live-restore" && any (k: isSet cfg k) swarmKeys
      ) "`live-restore` is incompatible with Docker Swarm mode";

      insecureRegistriesWarn = optional (isSet cfg "insecure-registries") "`insecure-registries` disables TLS verification or allows plain HTTP for listed registries";

      experimentalWarn = optional (isTrue cfg "experimental") "`experimental = true` enables experimental daemon features";

      tlsWithoutVerifyWarn = optional (
        isTrue cfg "tls" && !(isTrue cfg "tlsverify")
      ) "`tls = true` without `tlsverify = true` encrypts traffic but does not authenticate clients";

      unencryptedTcpWarn =
        optional
          (
            (cfg ? hosts)
            && isList cfg.hosts
            && any (h: isString h && hasPrefix "tcp://" (lib.toLower h)) cfg.hosts
            && !(isTrue cfg "tls")
            && !(isTrue cfg "tlsverify")
          )
          "`hosts` includes a `tcp://` listener without `tls`/`tlsverify`; this exposes an unauthenticated remote Docker API";

      warnings =
        liveRestoreUsernsWarn
        ++ liveRestoreSwarmWarn
        ++ insecureRegistriesWarn
        ++ experimentalWarn
        ++ tlsWithoutVerifyWarn
        ++ unencryptedTcpWarn;
    in
    {
      inherit errors warnings;
    };
in
{
  inherit checkWhole;
}
