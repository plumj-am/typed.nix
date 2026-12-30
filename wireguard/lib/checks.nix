# Cross-setting and cross-interface WireGuard checks.
{ lib, parsers }:
let
  inherit (builtins)
    attrNames
    elemAt
    length
    ;
  inherit (lib)
    concatLists
    concatMap
    filter
    foldl'
    imap0
    optional
    ;

  # Check cross-setting invariants within a single validated interface.
  checkSingleInterface =
    {
      name ? null,
      interface,
      peers,
    }:
    let
      prefix = if name == null then "" else "interface `${name}`: ";

      # 1. Mutual exclusion: PrivateKey vs PrivateKeyFile.
      keyMutexErr = optional (
        interface.PrivateKey != null && interface.PrivateKeyFile != null
      ) "${prefix}`PrivateKey` and `PrivateKeyFile` cannot both be set";

      # 2. Inline PrivateKey warning.
      inlinePrivWarn =
        optional (interface.PrivateKey != null)
          "${prefix}inline `PrivateKey` will be stored in the world-readable Nix store; prefer `PrivateKeyFile`";

      # 3. Per-peer checks: missing PublicKey, PresharedKey mutex, inline PSK, missing AllowedIPs, nonzero host bits.
      peerChecks = imap0 (
        idx: peer:
        let
          pPrefix = "${prefix}peer #${toString (idx + 1)}: ";
          missingPub = optional (peer.PublicKey == null) "${pPrefix}missing required `PublicKey`";
          pskMutex = optional (
            peer.PresharedKey != null && peer.PresharedKeyFile != null
          ) "${pPrefix}`PresharedKey` and `PresharedKeyFile` cannot both be set";
          inlinePskWarn =
            optional (peer.PresharedKey != null)
              "${pPrefix}inline `PresharedKey` will be stored in the world-readable Nix store; prefer `PresharedKeyFile`";
          missingAllowedWarn = optional (
            peer.AllowedIPs == [ ]
          ) "${pPrefix}has no `AllowedIPs`; no traffic will be routed to or accepted from this peer";
          hostBitWarns = concatMap (
            c:
            optional (parsers.cidrHasHostBits c) "${pPrefix}`AllowedIPs` entry `${c.raw}` has non-zero host bits"
          ) peer.parsedAllowedIPs;
        in
        {
          errors = missingPub ++ pskMutex;
          warnings = inlinePskWarn ++ missingAllowedWarn ++ hostBitWarns;
        }
      ) peers;

      # 4. Duplicate PublicKey across peers in the same interface (error).
      dupPubErrors =
        (foldl'
          (
            acc: entry:
            let
              pk = entry.peer.PublicKey;
            in
            if pk == null then
              acc
            else if acc.seen ? ${pk} then
              {
                inherit (acc) seen;
                errors = acc.errors ++ [
                  "${prefix}duplicate `PublicKey` `${pk}` on peer #${toString (entry.idx + 1)} (already used by peer #${toString (acc.seen.${pk} + 1)})"
                ];
              }
            else
              {
                seen = acc.seen // {
                  ${pk} = entry.idx;
                };
                inherit (acc) errors;
              }
          )
          {
            seen = { };
            errors = [ ];
          }
          (imap0 (idx: peer: { inherit idx peer; }) peers)
        ).errors;

      # 5. Overlapping AllowedIPs across peers in the same interface.
      #    Exact duplicate CIDR -> error (WireGuard silently steals the route from the earlier peer).
      #    Strict subnet containment -> warning (valid for more-specific routing overrides, but often unintentional).
      allPeerCidrs = concatLists (
        imap0 (
          idx: peer:
          map (cidr: {
            peerIdx = idx;
            inherit cidr;
          }) peer.parsedAllowedIPs
        ) peers
      );

      nCidrs = length allPeerCidrs;
      overlapResults =
        if nCidrs < 2 then
          {
            errors = [ ];
            warnings = [ ];
          }
        else
          foldl'
            (
              acc: i:
              let
                a = elemAt allPeerCidrs i;
                laterIndices = lib.range (i + 1) (nCidrs - 1);
              in
              foldl' (
                acc2: j:
                let
                  b = elemAt allPeerCidrs j;
                in
                if a.peerIdx == b.peerIdx then
                  acc2
                else
                  let
                    rel = parsers.cidrsOverlap a.cidr b.cidr;
                  in
                  if rel == "exact" then
                    acc2
                    // {
                      errors = acc2.errors ++ [
                        "${prefix}duplicate `AllowedIPs` `${a.cidr.raw}` on peer #${toString (a.peerIdx + 1)} and peer #${toString (b.peerIdx + 1)} (WireGuard routes each prefix to only one peer)"
                      ];
                    }
                  else if rel == "contains" then
                    acc2
                    // {
                      warnings = acc2.warnings ++ [
                        "${prefix}overlapping `AllowedIPs`: `${a.cidr.raw}` (peer #${toString (a.peerIdx + 1)}) and `${b.cidr.raw}` (peer #${toString (b.peerIdx + 1)})"
                      ];
                    }
                  else
                    acc2
              ) acc laterIndices
            )
            {
              errors = [ ];
              warnings = [ ];
            }
            (lib.range 0 (nCidrs - 2));
    in
    {
      errors = keyMutexErr ++ concatMap (r: r.errors) peerChecks ++ dupPubErrors ++ overlapResults.errors;
      warnings = inlinePrivWarn ++ concatMap (r: r.warnings) peerChecks ++ overlapResults.warnings;
    };

  # Check cross-interface invariants across all interfaces on the same host.
  # `interfaces` is `{ <name> = { interface = ...; peers = ...; }; }`.
  checkHostInterfaces =
    interfaces:
    let
      names = lib.sort (a: b: a < b) (attrNames interfaces);
      portConflicts =
        (foldl'
          (
            acc: name:
            let
              port = interfaces.${name}.interface.ListenPort;
            in
            if port == null then
              acc
            else
              let
                key = toString port;
              in
              if acc.seen ? ${key} then
                {
                  inherit (acc) seen;
                  errors = acc.errors ++ [
                    "interfaces `${acc.seen.${key}}` and `${name}` both declare `ListenPort = ${key}`"
                  ];
                }
              else
                {
                  seen = acc.seen // {
                    ${key} = name;
                  };
                  inherit (acc) errors;
                }
          )
          {
            seen = { };
            errors = [ ];
          }
          names
        ).errors;
    in
    {
      errors = portConflicts;
      warnings = [ ];
    };
in
{
  inherit
    checkSingleInterface
    checkHostInterfaces
    ;
}
