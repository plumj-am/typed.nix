# Public library for typed-wireguard.nix. See README.md for usage and examples.
{ lib }:
let
  schema = import ./schema.nix { inherit lib; };
  str = import ../../lib/strings.nix { inherit lib; };
  parsers = import ./parsers.nix { inherit lib schema; };
  checks = import ./checks.nix { inherit lib parsers; };
  buildFile = import ./build.nix { inherit lib; };

  inherit (builtins)
    attrNames
    elem
    filter
    isAttrs
    isList
    typeOf
    ;
  inherit (lib)
    concatMap
    concatMapStrings
    concatStringsSep
    imap0
    mapAttrs
    optional
    optionalString
    optionals
    toLower
    ;

  # Case-insensitive key lookup maps for [Interface] and [Peer].
  ifaceByLower = lib.mapAttrs' (k: _: lib.nameValuePair (toLower k) k) schema.interfaceKeys;
  peerByLower = lib.mapAttrs' (k: _: lib.nameValuePair (toLower k) k) schema.peerKeys;

  knownIfaceKeys = attrNames schema.interfaceKeys;
  knownPeerKeys = attrNames schema.peerKeys;

  # Validate and normalize a single [Interface] attribute set.
  checkInterfaceSection =
    prefix: rawIface:
    if !isAttrs rawIface then
      {
        value = null;
        errors = [ "${prefix}`interface` must be an attribute set (got ${typeOf rawIface})" ];
        warnings = [ ];
      }
    else
      let
        rawKeys = lib.sort (a: b: a < b) (attrNames rawIface);

        # Detect unknown keys and case-insensitive duplicates.
        init = {
          canonical = { };
          errors = [ ];
          warnings = [ ];
        };
        resolved = lib.foldl' (
          acc: k:
          let
            v = rawIface.${k};
          in
          if v == null then
            acc
          else
            let
              canon = ifaceByLower.${toLower k} or null;
            in
            if canon == null then
              acc
              // {
                errors = acc.errors ++ [
                  "${prefix}[Interface]: unknown key `${str.show k}`${str.didYouMean knownIfaceKeys k}"
                ];
              }
            else if acc.canonical ? ${canon} then
              acc
              // {
                errors = acc.errors ++ [
                  "${prefix}[Interface]: duplicate key `${canon}` (set via both `${acc.canonical.${canon}.rawKey}` and `${k}`)"
                ];
              }
            else
              acc
              // {
                canonical = acc.canonical // {
                  ${canon} = {
                    rawKey = k;
                    value = v;
                  };
                };
              }
        ) init rawKeys;

        getVal = k: if resolved.canonical ? ${k} then resolved.canonical.${k}.value else null;

        # Validate each present key.
        privKey = getVal "PrivateKey";
        privKeyRes =
          if privKey == null then
            {
              error = null;
              warning = null;
            }
          else
            parsers.checkBase64Key privKey;

        privKeyFile = getVal "PrivateKeyFile";
        privKeyFileRes =
          if privKeyFile == null then
            {
              value = null;
              error = null;
            }
          else
            parsers.checkFilePath privKeyFile;

        listenPort = getVal "ListenPort";
        listenPortRes =
          if listenPort == null then
            {
              value = null;
              error = null;
            }
          else
            parsers.checkPort listenPort;

        fwMark = getVal "FwMark";
        fwMarkRes =
          if fwMark == null then
            {
              value = null;
              error = null;
            }
          else
            parsers.checkFwMark fwMark;

        address = getVal "Address";
        addressRes =
          if address == null then
            {
              items = [ ];
              parsed = [ ];
              errors = [ ];
            }
          else
            let
              norm = parsers.normalizeCsvList address;
            in
            if norm.error != null then
              {
                items = [ ];
                parsed = [ ];
                errors = [ "${prefix}[Interface].Address: ${norm.error}" ];
              }
            else
              let
                parsedAll = map parsers.parseCIDR norm.items;
                errs = concatMap (
                  p: optional (p.error != null) "${prefix}[Interface].Address: ${p.error}"
                ) parsedAll;
              in
              {
                items = norm.items;
                parsed = filter (p: p.error == null) parsedAll;
                errors = errs;
              };

        dns = getVal "DNS";
        dnsRes =
          if dns == null then
            {
              items = [ ];
              errors = [ ];
            }
          else
            let
              r = parsers.checkDNSList dns;
            in
            {
              items = if r.items == null then [ ] else r.items;
              errors = map (e: "${prefix}[Interface].DNS: ${e}") r.errors;
            };

        mtu = getVal "MTU";
        mtuRes =
          if mtu == null then
            {
              value = null;
              error = null;
              warning = null;
            }
          else
            parsers.checkMTU mtu;

        table = getVal "Table";
        tableRes =
          if table == null then
            {
              value = null;
              error = null;
            }
          else
            parsers.checkTable table;

        saveConfig = getVal "SaveConfig";
        saveConfigRes =
          if saveConfig == null then
            {
              value = null;
              raw = null;
              error = null;
            }
          else
            parsers.checkBool saveConfig;

        checkHookField =
          field:
          let
            v = getVal field;
          in
          if v == null then
            {
              items = [ ];
              errors = [ ];
            }
          else
            let
              r = parsers.checkHooks v;
            in
            {
              items = if r.items == null then [ ] else r.items;
              errors = map (e: "${prefix}[Interface].${field}: ${e}") r.errors;
            };

        preUpRes = checkHookField "PreUp";
        postUpRes = checkHookField "PostUp";
        preDownRes = checkHookField "PreDown";
        postDownRes = checkHookField "PostDown";

        errors =
          resolved.errors
          ++ optional (privKeyRes.error != null) "${prefix}[Interface].PrivateKey: ${privKeyRes.error}"
          ++ optional (
            privKeyFileRes.error != null
          ) "${prefix}[Interface].PrivateKeyFile: ${privKeyFileRes.error}"
          ++ optional (listenPortRes.error != null) "${prefix}[Interface].ListenPort: ${listenPortRes.error}"
          ++ optional (fwMarkRes.error != null) "${prefix}[Interface].FwMark: ${fwMarkRes.error}"
          ++ addressRes.errors
          ++ dnsRes.errors
          ++ optional (mtuRes.error != null) "${prefix}[Interface].MTU: ${mtuRes.error}"
          ++ optional (tableRes.error != null) "${prefix}[Interface].Table: ${tableRes.error}"
          ++ optional (saveConfigRes.error != null) "${prefix}[Interface].SaveConfig: ${saveConfigRes.error}"
          ++ preUpRes.errors
          ++ postUpRes.errors
          ++ preDownRes.errors
          ++ postDownRes.errors;

        warnings =
          resolved.warnings
          ++ optional (privKeyRes.warning != null) "${prefix}[Interface].PrivateKey: ${privKeyRes.warning}"
          ++ optional (mtuRes.warning != null) "${prefix}[Interface].MTU: ${mtuRes.warning}";
      in
      {
        value = {
          PrivateKey = if privKey != null && privKeyRes.error == null then privKey else null;
          PrivateKeyFile = privKeyFileRes.value;
          ListenPort = listenPortRes.value;
          FwMark = fwMarkRes.value;
          Address = addressRes.items;
          parsedAddress = addressRes.parsed;
          DNS = dnsRes.items;
          MTU = mtuRes.value;
          Table = tableRes.value;
          SaveConfig = saveConfigRes.value;
          PreUp = preUpRes.items;
          PostUp = postUpRes.items;
          PreDown = preDownRes.items;
          PostDown = postDownRes.items;
        };
        inherit errors warnings;
      };

  # Validate and normalize a single [Peer] attribute set.
  checkPeerSection =
    prefix: idx: rawPeer:
    let
      pPrefix = "${prefix}[Peer] #${toString (idx + 1)}: ";
    in
    if !isAttrs rawPeer then
      {
        value = null;
        errors = [ "${pPrefix}peer must be an attribute set (got ${typeOf rawPeer})" ];
        warnings = [ ];
      }
    else
      let
        rawKeys = lib.sort (a: b: a < b) (attrNames rawPeer);
        resolved =
          lib.foldl'
            (
              acc: k:
              let
                v = rawPeer.${k};
              in
              if v == null then
                acc
              else
                let
                  canon = peerByLower.${toLower k} or null;
                in
                if canon == null then
                  acc
                  // {
                    errors = acc.errors ++ [
                      "${pPrefix}unknown key `${str.show k}`${str.didYouMean knownPeerKeys k}"
                    ];
                  }
                else if acc.canonical ? ${canon} then
                  acc
                  // {
                    errors = acc.errors ++ [
                      "${pPrefix}duplicate key `${canon}` (set via both `${acc.canonical.${canon}.rawKey}` and `${k}`)"
                    ];
                  }
                else
                  acc
                  // {
                    canonical = acc.canonical // {
                      ${canon} = {
                        rawKey = k;
                        value = v;
                      };
                    };
                  }
            )
            {
              canonical = { };
              errors = [ ];
              warnings = [ ];
            }
            rawKeys;

        getVal = k: if resolved.canonical ? ${k} then resolved.canonical.${k}.value else null;

        pubKey = getVal "PublicKey";
        pubKeyRes =
          if pubKey == null then
            {
              error = null;
              warning = null;
            }
          else
            parsers.checkBase64Key pubKey;

        psk = getVal "PresharedKey";
        pskRes =
          if psk == null then
            {
              error = null;
              warning = null;
            }
          else
            parsers.checkBase64Key psk;

        pskFile = getVal "PresharedKeyFile";
        pskFileRes =
          if pskFile == null then
            {
              value = null;
              error = null;
            }
          else
            parsers.checkFilePath pskFile;

        allowedIPs = getVal "AllowedIPs";
        allowedIPsRes =
          if allowedIPs == null then
            {
              items = [ ];
              parsed = [ ];
              errors = [ ];
            }
          else
            let
              norm = parsers.normalizeCsvList allowedIPs;
            in
            if norm.error != null then
              {
                items = [ ];
                parsed = [ ];
                errors = [ "${pPrefix}AllowedIPs: ${norm.error}" ];
              }
            else
              let
                parsedAll = map parsers.parseCIDR norm.items;
                errs = concatMap (p: optional (p.error != null) "${pPrefix}AllowedIPs: ${p.error}") parsedAll;
              in
              {
                items = norm.items;
                parsed = filter (p: p.error == null) parsedAll;
                errors = errs;
              };

        endpoint = getVal "Endpoint";
        endpointRes =
          if endpoint == null then
            {
              value = null;
              isLiteralIP = false;
              error = null;
            }
          else
            parsers.checkEndpoint endpoint;

        keepalive = getVal "PersistentKeepalive";
        keepaliveRes =
          if keepalive == null then
            {
              value = null;
              raw = null;
              error = null;
            }
          else
            parsers.checkKeepalive keepalive;

        errors =
          resolved.errors
          ++ optional (pubKeyRes.error != null) "${pPrefix}PublicKey: ${pubKeyRes.error}"
          ++ optional (pskRes.error != null) "${pPrefix}PresharedKey: ${pskRes.error}"
          ++ optional (pskFileRes.error != null) "${pPrefix}PresharedKeyFile: ${pskFileRes.error}"
          ++ allowedIPsRes.errors
          ++ optional (endpointRes.error != null) "${pPrefix}Endpoint: ${endpointRes.error}"
          ++ optional (keepaliveRes.error != null) "${pPrefix}PersistentKeepalive: ${keepaliveRes.error}";

        warnings =
          resolved.warnings
          ++ optional (pubKeyRes.warning != null) "${pPrefix}PublicKey: ${pubKeyRes.warning}"
          ++ optional (pskRes.warning != null) "${pPrefix}PresharedKey: ${pskRes.warning}";
      in
      {
        value = {
          PublicKey = if pubKey != null && pubKeyRes.error == null then pubKey else null;
          PresharedKey = if psk != null && pskRes.error == null then psk else null;
          PresharedKeyFile = pskFileRes.value;
          AllowedIPs = allowedIPsRes.items;
          parsedAllowedIPs = allowedIPsRes.parsed;
          Endpoint = endpointRes.value;
          PersistentKeepalive = keepaliveRes.value;
          PersistentKeepaliveRaw = keepaliveRes.raw;
        };
        inherit errors warnings;
      };

  # Render a validated `{ interface, peers }` into a `wg-quick` `.conf` string.
  renderConfig =
    { interface, peers }:
    let
      # If PrivateKeyFile or PresharedKeyFile is used, emit PostUp `wg set` hooks so
      # the generated wg-quick .conf works natively with `wg-quick up` and `wg-quick strip`.
      keyPostUps =
        optional (interface.PrivateKeyFile != null) "wg set %i private-key ${interface.PrivateKeyFile}"
        ++ concatMap (
          p:
          optional (
            p.PresharedKeyFile != null && p.PublicKey != null
          ) "wg set %i peer ${p.PublicKey} preshared-key ${p.PresharedKeyFile}"
        ) peers;

      ifaceLines = [
        "[Interface]"
      ]
      ++ optional (interface.PrivateKey != null) "PrivateKey = ${interface.PrivateKey}"
      ++ map (a: "Address = ${a}") interface.Address
      ++ optional (interface.ListenPort != null) "ListenPort = ${toString interface.ListenPort}"
      ++ optional (interface.FwMark != null) "FwMark = ${interface.FwMark}"
      ++ optional (interface.DNS != [ ]) "DNS = ${concatStringsSep ", " interface.DNS}"
      ++ optional (interface.MTU != null) "MTU = ${toString interface.MTU}"
      ++ optional (interface.Table != null) "Table = ${interface.Table}"
      ++
        optional (interface.SaveConfig != null)
          "SaveConfig = ${if interface.SaveConfig then "true" else "false"}"
      ++ map (h: "PreUp = ${h}") interface.PreUp
      ++ map (h: "PostUp = ${h}") (keyPostUps ++ interface.PostUp)
      ++ map (h: "PreDown = ${h}") interface.PreDown
      ++ map (h: "PostDown = ${h}") interface.PostDown;

      renderPeer =
        p:
        concatStringsSep "\n" (
          [ "[Peer]" ]
          ++ optional (p.PublicKey != null) "PublicKey = ${p.PublicKey}"
          ++ optional (p.PresharedKey != null) "PresharedKey = ${p.PresharedKey}"
          ++ optional (p.AllowedIPs != [ ]) "AllowedIPs = ${concatStringsSep ", " p.AllowedIPs}"
          ++ optional (p.Endpoint != null) "Endpoint = ${p.Endpoint}"
          ++ optional (p.PersistentKeepaliveRaw != null) "PersistentKeepalive = ${p.PersistentKeepaliveRaw}"
        );

      peerBlocks = map renderPeer peers;
    in
    concatStringsSep "\n\n" ([ (concatStringsSep "\n" ifaceLines) ] ++ peerBlocks) + "\n";

  # Validate a single WireGuard interface config without throwing.
  checkConfig =
    {
      name ? null,
      interface ? { },
      peers ? [ ],
    }:
    let
      prefix = if name == null then "" else "interface `${name}`: ";
      nameErr =
        if name == null then
          [ ]
        else
          let
            e = parsers.checkInterfaceName name;
          in
          optional (e != null) e;

      ifaceRes = checkInterfaceSection prefix interface;

      peersListErr = optional (!isList peers) "${prefix}`peers` must be a list (got ${typeOf peers})";
      peerResults = if isList peers then imap0 (checkPeerSection prefix) peers else [ ];

      fieldErrors = nameErr ++ ifaceRes.errors ++ peersListErr ++ concatMap (r: r.errors) peerResults;
      fieldWarnings = ifaceRes.warnings ++ concatMap (r: r.warnings) peerResults;

      normalizedPeers = filter (p: p != null) (map (r: r.value) peerResults);

      crossRes =
        if ifaceRes.value != null then
          checks.checkSingleInterface {
            inherit name;
            interface = ifaceRes.value;
            peers = normalizedPeers;
          }
        else
          {
            errors = [ ];
            warnings = [ ];
          };

      errors = fieldErrors ++ crossRes.errors;
      warnings = fieldWarnings ++ crossRes.warnings;
      text =
        if errors == [ ] && ifaceRes.value != null then
          renderConfig {
            interface = ifaceRes.value;
            peers = normalizedPeers;
          }
        else
          "";
    in
    {
      inherit errors warnings text;
      interface = ifaceRes.value;
      peers = normalizedPeers;
    };

  # Validate a map of interfaces `{ wg0 = { interface = ...; peers = ...; }; ... }`
  # including cross-interface checks (e.g. ListenPort conflicts).
  checkInterfaces =
    rawInterfaces:
    if !isAttrs rawInterfaces then
      {
        errors = [ "`interfaces` must be an attribute set (got ${typeOf rawInterfaces})" ];
        warnings = [ ];
        interfaces = { };
      }
    else
      let
        names = lib.sort (a: b: a < b) (attrNames rawInterfaces);
        perIface = mapAttrs (
          name: cfg:
          checkConfig {
            inherit name;
            interface = cfg.interface or { };
            peers = cfg.peers or [ ];
          }
        ) rawInterfaces;

        perIfaceErrors = concatMap (n: perIface.${n}.errors) names;
        perIfaceWarnings = concatMap (n: perIface.${n}.warnings) names;

        validIfaces = lib.filterAttrs (_: r: r.interface != null) perIface;
        hostRes = checks.checkHostInterfaces validIfaces;
      in
      {
        errors = perIfaceErrors ++ hostRes.errors;
        warnings = perIfaceWarnings ++ hostRes.warnings;
        interfaces = perIface;
      };

  report =
    errors:
    "typed-wireguard.nix: invalid WireGuard configuration:\n"
    + concatMapStrings (e: "  - ${e}\n") errors;

  mkConfig =
    args:
    let
      r = checkConfig args;
      warned = lib.foldr (w: lib.warn "typed-wireguard.nix: ${w}");
    in
    if r.errors != [ ] then
      throw (report r.errors)
    else
      warned {
        inherit (r)
          interface
          peers
          text
          warnings
          ;
      } r.warnings;

  buildConfig =
    {
      pkgs,
      config,
      interfaceName ? config.name or "wg0",
      wireguard-tools ? pkgs.wireguard-tools,
      verify ? true,
      name ? "wireguard-${interfaceName}",
    }:
    let
      evaluated = mkConfig (
        config
        // {
          name = interfaceName;
        }
      );
    in
    buildFile {
      inherit
        pkgs
        interfaceName
        wireguard-tools
        verify
        name
        ;
      inherit (evaluated) text;
      passthru = evaluated;
    };
in
{
  inherit
    mkConfig
    checkConfig
    checkInterfaces
    buildConfig
    schema
    ;

  internal = {
    inherit
      parsers
      checks
      renderConfig
      report
      buildFile
      ;
  };
}
