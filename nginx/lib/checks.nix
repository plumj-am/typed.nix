# Cross-directive and structural checks for nginx configurations.
{ lib }:
let
  str = import ../../lib/strings.nix { inherit lib; };
  parsers = import ./parsers.nix { inherit lib; };

  inherit (builtins)
    elem
    elemAt
    filter
    foldl'
    length
    match
    ;
  inherit (lib)
    any
    concatMap
    hasInfix
    hasPrefix
    optional
    optionals
    toLower
    ;

  # Extract bare upstream name from an HTTP `proxy_pass` URL, or null when the
  # target is an IP, domain, host:port, unix socket, or nginx variable.
  extractHttpUpstream =
    val:
    let
      toks = (parsers.tokenizeArgs val).tokens;
      url = if toks == [ ] then "" else elemAt toks 0;
      m = match "https?://([^/:?]+)(/.*)?" url;
    in
    if m == null then
      null
    else
      let
        host = elemAt m 0;
      in
      if
        host == "localhost"
        || hasPrefix "$" host
        || hasPrefix "unix:" host
        || hasInfix "." host
        || hasInfix ":" host
        || hasInfix "$" host
      then
        null
      else
        host;

  # Extract bare upstream name from a `stream` `proxy_pass` target, or null.
  extractStreamUpstream =
    val:
    let
      toks = (parsers.tokenizeArgs val).tokens;
      target = if toks == [ ] then "" else elemAt toks 0;
    in
    if
      target == ""
      || target == "localhost"
      || hasPrefix "$" target
      || hasPrefix "unix:" target
      || hasInfix "." target
      || hasInfix ":" target
      || hasInfix "$" target
    then
      null
    else
      target;

  listenHasSsl =
    lines:
    any (
      l:
      let
        toks = (parsers.tokenizeArgs l).tokens;
      in
      length toks >= 2 && elem "ssl" (lib.tail toks)
    ) lines;

  listenDefaultAddrs =
    lines:
    concatMap (
      l:
      let
        toks = (parsers.tokenizeArgs l).tokens;
      in
      optional (
        length toks >= 2 && (elem "default_server" (lib.tail toks) || elem "default" (lib.tail toks))
      ) (elemAt toks 0)
    ) lines;

  hasRejectHandshake =
    byName:
    any (
      l:
      let
        toks = (parsers.tokenizeArgs l).tokens;
      in
      length toks == 1 && toLower (elemAt toks 0) == "on"
    ) (byName.ssl_reject_handshake or [ ]);

  checkWhole =
    {
      http ? { },
      upstreams ? [ ],
      servers ? [ ],
      stream ? { },
      streamUpstreams ? [ ],
      streamServers ? [ ],
    }:
    let
      httpHasCert = (http.ssl_certificate or [ ]) != [ ];
      httpHasKey = (http.ssl_certificate_key or [ ]) != [ ];

      # 1. HTTP servers: SSL listen requires ssl_certificate + ssl_certificate_key
      httpSslErrors = concatMap (
        srv:
        let
          d = srv.byName;
          hasSsl = listenHasSsl (d.listen or [ ]);
          reject = hasRejectHandshake d;
          hasCert = httpHasCert || (d.ssl_certificate or [ ]) != [ ];
          hasKey = httpHasKey || (d.ssl_certificate_key or [ ]) != [ ];
        in
        optionals (hasSsl && !reject) (
          optional (
            !hasCert
          ) "${srv.label}: `listen ... ssl` requires `ssl_certificate` (in server or http context)"
          ++ optional (
            !hasKey
          ) "${srv.label}: `listen ... ssl` requires `ssl_certificate_key` (in server or http context)"
        )
      ) servers;

      # 2. HTTP servers: duplicate default_server on the same listen address
      dupDefaultErrors =
        (foldl'
          (
            st: srv:
            let
              addrs = listenDefaultAddrs (srv.byName.listen or [ ]);
            in
            foldl' (
              st2: addr:
              if st2.seen ? ${addr} then
                st2
                // {
                  errors = st2.errors ++ [
                    "${srv.label}: duplicate `default_server` on `${addr}` (already set in ${st2.seen.${addr}})"
                  ];
                }
              else
                st2
                // {
                  seen = st2.seen // {
                    ${addr} = srv.label;
                  };
                }
            ) st addrs
          )
          {
            seen = { };
            errors = [ ];
          }
          servers
        ).errors;

      # 3. HTTP proxy_pass referencing undefined upstream when upstreams are declared
      httpUpstreamErrors = optionals (upstreams != [ ]) (
        concatMap (
          srv:
          concatMap (
            loc:
            concatMap (
              val:
              let
                ups = extractHttpUpstream val;
              in
              optional (ups != null && !elem ups upstreams) (
                "${srv.label} location `${loc.path}`: `proxy_pass` references undefined upstream `${ups}`${str.didYouMean upstreams ups}"
              )
            ) (loc.byName.proxy_pass or [ ])
          ) srv.locations
        ) servers
      );

      # 4. Stream servers: SSL listen requires ssl_certificate + ssl_certificate_key
      streamHasCert = (stream.ssl_certificate or [ ]) != [ ];
      streamHasKey = (stream.ssl_certificate_key or [ ]) != [ ];

      streamSslErrors = concatMap (
        srv:
        let
          d = srv.byName;
          hasSsl = listenHasSsl (d.listen or [ ]);
          hasCert = streamHasCert || (d.ssl_certificate or [ ]) != [ ];
          hasKey = streamHasKey || (d.ssl_certificate_key or [ ]) != [ ];
        in
        optionals hasSsl (
          optional (
            !hasCert
          ) "${srv.label}: `listen ... ssl` requires `ssl_certificate` (in stream or server context)"
          ++ optional (
            !hasKey
          ) "${srv.label}: `listen ... ssl` requires `ssl_certificate_key` (in stream or server context)"
        )
      ) streamServers;

      # 5. Stream proxy_pass referencing undefined upstream when stream upstreams are declared
      streamUpstreamErrors = optionals (streamUpstreams != [ ]) (
        concatMap (
          srv:
          concatMap (
            val:
            let
              ups = extractStreamUpstream val;
            in
            optional (ups != null && !elem ups streamUpstreams) (
              "${srv.label}: `proxy_pass` references undefined stream upstream `${ups}`${str.didYouMean streamUpstreams ups}"
            )
          ) (srv.byName.proxy_pass or [ ])
        ) streamServers
      );
    in
    {
      errors =
        httpSslErrors ++ dupDefaultErrors ++ httpUpstreamErrors ++ streamSslErrors ++ streamUpstreamErrors;
      warnings = [ ];
    };
in
{
  inherit
    checkWhole
    extractHttpUpstream
    extractStreamUpstream
    ;
}
