# NixOS integration: WireGuard interfaces declared under
# `typed.wireguard.interfaces.<name>` are validated at eval time (including
# cross-interface `ListenPort` checks) and forwarded to either
# `networking.wg-quick.interfaces.<name>` or `networking.wireguard.interfaces.<name>`.
{
  config,
  lib,
  options,
  ...
}:
let
  wireguardLib = import ../lib { inherit lib; };
  sharedModules = import ../../lib/modules.nix { inherit lib; };

  cfg = config.typed.wireguard;
  hasInterfaces = cfg.interfaces != { };

  interfaceSubmodule =
    { name, ... }:
    {
      options = {
        backend = lib.mkOption {
          type = lib.types.enum [
            "wg-quick"
            "wireguard"
          ];
          default = "wg-quick";
          description = ''
            NixOS backend to forward this interface to:
            - `"wg-quick"`: `networking.wg-quick.interfaces.<name>`
            - `"wireguard"`: `networking.wireguard.interfaces.<name>`
          '';
        };

        interface = lib.mkOption {
          type = lib.types.attrsOf lib.types.anything;
          default = { };
          description = ''
            WireGuard `[Interface]` settings (`PrivateKey`, `PrivateKeyFile`,
            `Address`, `ListenPort`, `FwMark`, `DNS`, `MTU`, `Table`, `PreUp`,
            `PostUp`, `PreDown`, `PostDown`, `SaveConfig`).
          '';
        };

        peers = lib.mkOption {
          type = lib.types.listOf (lib.types.attrsOf lib.types.anything);
          default = [ ];
          description = ''
            List of WireGuard `[Peer]` attribute sets (`PublicKey`,
            `PresharedKey`, `PresharedKeyFile`, `AllowedIPs`, `Endpoint`,
            `PersistentKeepalive`).
          '';
        };

        assertions = sharedModules.assertionsOption;
        warnings = sharedModules.warningsOption;
      };
    };

  # Run full validation across all declared interfaces.
  checked = wireguardLib.checkInterfaces (
    lib.mapAttrs (_: icfg: {
      inherit (icfg) interface peers;
    }) cfg.interfaces
  );

  # Backend-specific compatibility checks.
  backendErrors = lib.concatLists (
    lib.mapAttrsToList (
      name: icfg:
      let
        res = checked.interfaces.${name};
        iface = res.interface;
      in
      if iface == null then
        [ ]
      else if icfg.backend == "wg-quick" then
        lib.optional (
          iface.PrivateKey == null && iface.PrivateKeyFile == null
        ) "interface `${name}` (backend `wg-quick`): requires either `PrivateKey` or `PrivateKeyFile`"
      else
        lib.optional (iface.DNS != [ ])
          "interface `${name}` (backend `wireguard`): `networking.wireguard` does not support `DNS`; use `backend = \"wg-quick\"` or configure DNS in `PostUp`"
        ++
          lib.optional (iface.SaveConfig != null)
            "interface `${name}` (backend `wireguard`): `networking.wireguard` does not support `SaveConfig`; use `backend = \"wg-quick\"`"
    ) cfg.interfaces
  );

  allErrors = map (message: {
    inherit message;
    files = [ ];
  }) (checked.errors ++ backendErrors);

  failedAssertions =
    map (a: a.message) (lib.filter (a: !a.assertion) cfg.assertions)
    ++ lib.concatLists (
      lib.mapAttrsToList (
        name: icfg:
        map (a: "interface `${name}`: ${a.message}") (lib.filter (a: !a.assertion) icfg.assertions)
      ) cfg.interfaces
    );

  allWarnings =
    map (w: "typed.wireguard: ${w}") checked.warnings
    ++ map (w: "typed.wireguard: ${w}") cfg.warnings
    ++ lib.concatLists (
      lib.mapAttrsToList (
        name: icfg: map (w: "typed.wireguard (${name}): ${w}") icfg.warnings
      ) cfg.interfaces
    );

  # Force eval-time validation before emitting NixOS config.
  validated =
    if allErrors != [ ] || failedAssertions != [ ] then
      throw (
        "typed.wireguard: invalid WireGuard configuration:\n"
        + sharedModules.formatReport allErrors failedAssertions
      )
    else
      checked.interfaces;

  toCommonPeer = p: {
    publicKey = p.PublicKey;
    presharedKey = p.PresharedKey;
    presharedKeyFile = p.PresharedKeyFile;
    allowedIPs = p.AllowedIPs;
    endpoint = p.Endpoint;
    persistentKeepalive = if p.PersistentKeepaliveRaw == "off" then null else p.PersistentKeepalive;
  };

  toWgQuickInterface =
    name:
    let
      res = validated.${name};
      iface = res.interface;
      extraOptions =
        lib.optionalAttrs (iface.FwMark != null) { FwMark = iface.FwMark; }
        // lib.optionalAttrs (iface.SaveConfig != null) {
          SaveConfig = if iface.SaveConfig then "true" else "false";
        };
    in
    {
      address = iface.Address;
      dns = iface.DNS;
      privateKey = iface.PrivateKey;
      privateKeyFile = iface.PrivateKeyFile;
      listenPort = iface.ListenPort;
      mtu = iface.MTU;
      table = iface.Table;
      preUp = lib.concatStringsSep "\n" iface.PreUp;
      postUp = lib.concatStringsSep "\n" iface.PostUp;
      preDown = lib.concatStringsSep "\n" iface.PreDown;
      postDown = lib.concatStringsSep "\n" iface.PostDown;
      peers = map toCommonPeer res.peers;
    }
    // lib.optionalAttrs (extraOptions != { }) { inherit extraOptions; };

  toWireguardInterface =
    name:
    let
      res = validated.${name};
      iface = res.interface;
    in
    {
      ips = iface.Address;
      privateKey = iface.PrivateKey;
      privateKeyFile = iface.PrivateKeyFile;
      listenPort = iface.ListenPort;
      mtu = iface.MTU;
      fwMark = iface.FwMark;
      preSetup = lib.concatStringsSep "\n" iface.PreUp;
      postSetup = lib.concatStringsSep "\n" iface.PostUp;
      preShutdown = lib.concatStringsSep "\n" iface.PreDown;
      postShutdown = lib.concatStringsSep "\n" iface.PostDown;
      peers = map toCommonPeer res.peers;
    }
    // lib.optionalAttrs (iface.Table == "off") {
      allowedIPsAsRoutes = false;
    }
    // lib.optionalAttrs (iface.Table != null && iface.Table != "auto" && iface.Table != "off") {
      table = iface.Table;
    };

  wgQuickNames = lib.attrNames (lib.filterAttrs (_: icfg: icfg.backend == "wg-quick") cfg.interfaces);
  wireguardNames = lib.attrNames (
    lib.filterAttrs (_: icfg: icfg.backend == "wireguard") cfg.interfaces
  );
in
{
  options.typed.wireguard = {
    interfaces = lib.mkOption {
      type = lib.types.attrsOf (lib.types.submodule interfaceSubmodule);
      default = { };
      description = ''
        WireGuard interfaces validated at evaluation time and forwarded to
        `networking.wg-quick.interfaces` or `networking.wireguard.interfaces`.
      '';
    };

    assertions = sharedModules.assertionsOption;
    warnings = sharedModules.warningsOption;
  };

  config = lib.mkIf hasInterfaces {
    networking.wg-quick.interfaces = lib.mkIf (wgQuickNames != [ ]) (
      lib.genAttrs wgQuickNames toWgQuickInterface
    );

    networking.wireguard.interfaces = lib.mkIf (wireguardNames != [ ]) (
      lib.genAttrs wireguardNames toWireguardInterface
    );

    warnings = allWarnings;
  };
}
