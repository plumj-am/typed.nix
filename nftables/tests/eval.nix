# Pure-Nix evaluation test suite for typed-nftables.nix.
# Returns `[]` on success, or a list of failure descriptions on error.
{
  lib,
  pkgs ? null,
}:
let
  nft = import ../lib { inherit lib; };
  inherit (builtins) any elem length;
  inherit (lib) hasInfix;

  hasErr = substr: cfg: any (hasInfix substr) (nft.checkConfig cfg).errors;
  hasWarn = substr: cfg: any (hasInfix substr) (nft.checkConfig cfg).warnings;
  isOk = cfg: (nft.checkConfig cfg).errors == [ ];
  isClean =
    cfg:
    let
      r = nft.checkConfig cfg;
    in
    r.errors == [ ] && r.warnings == [ ];

  # Helper for minimal clean inet filter table.
  mkBaseTable = extra: {
    tables.filter = {
      family = "inet";
      chains.input = {
        type = "filter";
        hook = "input";
        priority = "filter";
        policy = "drop";
        rules = [
          "iifname \"lo\" accept"
          "ct state established,related accept"
        ];
      };
    }
    // extra;
  };

  tests = {
    # --- Valid configurations ---
    example-server-clean = isClean (import ../examples/server.nix);
    example-router-clean = isClean (import ../examples/router.nix);

    rendered-flush-ruleset =
      let
        r = nft.checkConfig (import ../examples/server.nix);
      in
      lib.hasPrefix "flush ruleset\n\n" r.text && !lib.hasPrefix "flush ruleset" r.tablesText;

    valid-netdev-ingress = isClean {
      tables.ingress_drop = {
        family = "netdev";
        chains.in0 = {
          type = "filter";
          hook = "ingress";
          device = "eth0";
          priority = "filter";
          policy = "accept";
          rules = [ "tcp dport 23 drop" ];
        };
      };
    };

    valid-netdev-multi-devices = isClean {
      tables.ingress_multi = {
        family = "netdev";
        chains.in_all = {
          type = "filter";
          hook = "egress";
          devices = [
            "eth0"
            "eth1"
          ];
          priority = 0;
          rules = [ "counter" ];
        };
      };
    };

    valid-inet-ingress = isClean {
      tables.early = {
        family = "inet";
        chains.ing = {
          type = "filter";
          hook = "ingress";
          device = "lo";
          priority = "filter";
          rules = [ "counter" ];
        };
      };
    };

    valid-route-chain = isClean {
      tables.mangle = {
        family = "inet";
        chains.out = {
          type = "route";
          hook = "output";
          priority = "mangle - 5";
          rules = [ "tcp dport 443 meta mark set 0x1" ];
        };
      };
    };

    valid-bridge-chain = isClean {
      tables.br = {
        family = "bridge";
        chains.out = {
          type = "filter";
          hook = "output";
          priority = "out + 10";
          rules = [ "counter" ];
        };
      };
    };

    valid-arp-chain = isClean {
      tables.arpfilter = {
        family = "arp";
        chains.in0 = {
          type = "filter";
          hook = "input";
          priority = "filter";
          rules = [ "counter" ];
        };
      };
    };

    valid-concat-set = isClean (mkBaseTable {
      sets.v4_port = {
        type = "ipv4_addr . inet_service";
        elements = [
          "10.0.0.1 . 22"
          "192.168.1.5 . 443"
        ];
      };
    });

    valid-ether-and-mark-sets = isClean (mkBaseTable {
      sets = {
        macs = {
          type = "ether_addr";
          elements = [ "aa:bb:cc:dd:ee:ff" ];
        };
        marks = {
          type = "mark";
          flags = [ "interval" ];
          elements = [
            "0x1"
            "0x10-0x20"
          ];
        };
        ifaces = {
          type = "ifname";
          elements = [
            "\"eth0\""
            "\"wg0\""
          ];
        };
      };
    });

    valid-priority-offsets = isClean {
      tables.nat = {
        family = "ip";
        chains.pre = {
          type = "nat";
          hook = "prerouting";
          priority = "dstnat - 10";
          rules = [ ];
        };
      };
    };

    # --- Family / chain type / hook compatibility ---
    reject-unknown-family = hasErr "unknown family" {
      tables.bad = {
        family = "ipv4";
        chains = { };
      };
    };

    reject-nat-in-bridge = hasErr "not supported for family `bridge`" {
      tables.bad = {
        family = "bridge";
        chains.pre = {
          type = "nat";
          hook = "prerouting";
          priority = "dstnat";
        };
      };
    };

    reject-nat-in-arp = hasErr "not supported for family `arp`" {
      tables.bad = {
        family = "arp";
        chains.in0 = {
          type = "nat";
          hook = "input";
          priority = 0;
        };
      };
    };

    reject-nat-forward-hook = hasErr "hook `forward` is not valid" {
      tables.bad = {
        family = "inet";
        chains.fwd = {
          type = "nat";
          hook = "forward";
          priority = 0;
        };
      };
    };

    reject-route-input-hook = hasErr "hook `input` is not valid" {
      tables.bad = {
        family = "ip";
        chains.in0 = {
          type = "route";
          hook = "input";
          priority = "mangle";
        };
      };
    };

    reject-egress-in-inet = hasErr "hook `egress` is not valid" {
      tables.bad = {
        family = "inet";
        chains.eg = {
          type = "filter";
          hook = "egress";
          device = "eth0";
          priority = "filter";
        };
      };
    };

    reject-ingress-in-ip = hasErr "hook `ingress` is not valid" {
      tables.bad = {
        family = "ip";
        chains.ing = {
          type = "filter";
          hook = "ingress";
          device = "eth0";
          priority = "filter";
        };
      };
    };

    reject-netdev-missing-device = hasErr "requires `device` or `devices`" {
      tables.bad = {
        family = "netdev";
        chains.ing = {
          type = "filter";
          hook = "ingress";
          priority = "filter";
        };
      };
    };

    reject-inet-ingress-missing-device = hasErr "requires `device` or `devices`" {
      tables.bad = {
        family = "inet";
        chains.ing = {
          type = "filter";
          hook = "ingress";
          priority = "filter";
        };
      };
    };

    reject-device-on-non-ingress = hasErr "only valid for `netdev` hooks or `inet` `ingress`" {
      tables.bad = {
        family = "inet";
        chains.in0 = {
          type = "filter";
          hook = "input";
          device = "eth0";
          priority = "filter";
        };
      };
    };

    reject-partial-base-chain = hasErr "base chain requires `priority`" {
      tables.bad = {
        family = "inet";
        chains.in0 = {
          type = "filter";
          hook = "input";
        };
      };
    };

    # --- Priority and policy validation ---
    reject-nat-priority-too-low = hasErr "require priority > -200" {
      tables.bad = {
        family = "ip";
        chains.pre = {
          type = "nat";
          hook = "prerouting";
          priority = -200;
        };
      };
    };

    reject-dstnat-priority-on-input = hasErr "priority `dstnat` is not valid for hook `input`" {
      tables.bad = {
        family = "inet";
        chains.in0 = {
          type = "filter";
          hook = "input";
          priority = "dstnat";
        };
      };
    };

    reject-bridge-raw-priority = hasErr "unknown priority name `raw` for family `bridge`" {
      tables.bad = {
        family = "bridge";
        chains.in0 = {
          type = "filter";
          hook = "input";
          priority = "raw";
        };
      };
    };

    reject-invalid-policy = hasErr "invalid policy `reject`" {
      tables.bad = {
        family = "inet";
        chains.in0 = {
          type = "filter";
          hook = "input";
          priority = "filter";
          policy = "reject";
        };
      };
    };

    # --- Set & map validation ---
    reject-unknown-datatype = hasErr "unknown nftables datatype `ipv4`" (mkBaseTable {
      sets.s = {
        type = "ipv4";
      };
    });

    reject-verdict-in-set = hasErr "unknown nftables datatype `verdict`" (mkBaseTable {
      sets.s = {
        type = "verdict";
      };
    });

    reject-constant-and-dynamic = hasErr "mutually exclusive" (mkBaseTable {
      sets.s = {
        type = "ipv4_addr";
        flags = [
          "constant"
          "dynamic"
        ];
      };
    });

    reject-automerge-without-interval = hasErr "requires the `interval` flag" (mkBaseTable {
      sets.s = {
        type = "ipv4_addr";
        flags = [ "auto-merge" ];
      };
    });

    reject-cidr-without-interval = hasErr "requires `flags = [ \"interval\" ]`" (mkBaseTable {
      sets.s = {
        type = "ipv4_addr";
        elements = [ "10.0.0.0/8" ];
      };
    });

    reject-invalid-ipv4 = hasErr "invalid `ipv4_addr` element" (mkBaseTable {
      sets.s = {
        type = "ipv4_addr";
        elements = [ "999.0.0.1" ];
      };
    });

    reject-invalid-ipv6 = hasErr "invalid `ipv6_addr` element" (mkBaseTable {
      sets.s = {
        type = "ipv6_addr";
        elements = [ "2001::db8::1" ];
      };
    });

    reject-invalid-port = hasErr "invalid `inet_service` element" (mkBaseTable {
      sets.s = {
        type = "inet_service";
        elements = [ 70000 ];
      };
    });

    reject-reversed-port-range = hasErr "has start (443) > end (80)" (mkBaseTable {
      sets.s = {
        type = "inet_service";
        flags = [ "interval" ];
        elements = [ "443-80" ];
      };
    });

    reject-invalid-ether = hasErr "invalid `ether_addr` element" (mkBaseTable {
      sets.s = {
        type = "ether_addr";
        elements = [ "aa:bb:cc:dd:ee" ];
      };
    });

    # --- Identifier & injection safety ---
    reject-reserved-table-name = hasErr "reserved nftables keyword" {
      tables.chain = {
        family = "inet";
      };
    };

    reject-newline-in-rule = hasErr "contains a newline" {
      tables.t = {
        family = "inet";
        chains.c = {
          rules = [ "accept\n} table inet evil {" ];
        };
      };
    };

    reject-unmatched-brace-in-rule = hasErr "unmatched `}`" {
      tables.t = {
        family = "inet";
        chains.c = {
          rules = [ "accept } table inet evil {" ];
        };
      };
    };

    reject-brace-in-table-name = hasErr "contains `{` or `}`" {
      tables."foo{bar}" = {
        family = "inet";
      };
    };

    # --- Cross-checks ---
    reject-undeclared-set-ref = hasErr "references undeclared set/map `@missing_ports`" (mkBaseTable {
      chains.input = {
        type = "filter";
        hook = "input";
        priority = "filter";
        policy = "drop";
        rules = [
          "iifname \"lo\" accept"
          "ct state established,related accept"
          "tcp dport @missing_ports accept"
        ];
      };
    });

    ignore-refs-inside-quoted-comment = isClean (mkBaseTable {
      chains.input = {
        type = "filter";
        hook = "input";
        priority = "filter";
        policy = "drop";
        rules = [
          "iifname \"lo\" accept"
          "ct state { related, established } accept"
          "tcp dport 22 counter accept comment \"see @not_a_set and jump not_a_chain here\""
        ];
      };
    });

    valid-element-multi-unit-timeout = isClean (mkBaseTable {
      sets.temp_allow = {
        type = "ipv4_addr";
        flags = [ "timeout" ];
        timeout = "1h30m";
        elements = [
          "10.0.0.1 timeout 1h30m"
          "10.0.0.2 timeout 5m comment \"temp host\""
        ];
      };
    });

    reject-reserved-keyword-fwd = hasErr "reserved nftables keyword" (mkBaseTable {
      maps.fwd = {
        keyType = "ipv4_addr";
        valueType = "ipv4_addr";
      };
    });

    reject-quote-in-comment = hasErr "must not contain double quotes" {
      tables.filter = {
        family = "inet";
        comment = "bad \"quote\" here";
      };
    };

    reject-undeclared-jump-chain = hasErr "jumps/gotos undeclared chain `no_such_chain`" (mkBaseTable {
      chains.input = {
        type = "filter";
        hook = "input";
        priority = "filter";
        policy = "drop";
        rules = [
          "iifname \"lo\" accept"
          "ct state established,related accept"
          "tcp dport 22 jump no_such_chain"
        ];
      };
    });

    reject-undeclared-vmap-chain = hasErr "references undeclared chain `ghost`" (mkBaseTable {
      maps.m = {
        keyType = "inet_service";
        valueType = "verdict";
        elements = {
          "22" = "jump ghost";
        };
      };
    });

    reject-dup-set-and-map-name = hasErr "declared as both a set and a map" (mkBaseTable {
      sets.shared = {
        type = "inet_service";
      };
      maps.shared = {
        keyType = "inet_service";
        valueType = "verdict";
      };
    });

    # --- Warnings ---
    warn-input-drop-no-established = hasWarn "ct state established,related" {
      tables.filter = {
        family = "inet";
        chains.input = {
          type = "filter";
          hook = "input";
          priority = "filter";
          policy = "drop";
          rules = [ "iifname \"lo\" accept" ];
        };
      };
    };

    warn-input-drop-no-loopback = hasWarn "iifname \"lo\" accept" {
      tables.filter = {
        family = "inet";
        chains.input = {
          type = "filter";
          hook = "input";
          priority = "filter";
          policy = "drop";
          rules = [ "ct state established,related accept" ];
        };
      };
    };

    warn-nat-policy-drop = hasWarn "`nat` chain has `policy = \"drop\"`" {
      tables.nat = {
        family = "ip";
        chains.pre = {
          type = "nat";
          hook = "prerouting";
          priority = "dstnat";
          policy = "drop";
          rules = [ ];
        };
      };
    };

    warn-unreachable-chain =
      hasWarn "never referenced by any `jump`, `goto`, or verdict map"
        (mkBaseTable {
          chains = {
            input = {
              type = "filter";
              hook = "input";
              priority = "filter";
              policy = "drop";
              rules = [
                "iifname \"lo\" accept"
                "ct state established,related accept"
              ];
            };
            orphan = {
              rules = [ "drop" ];
            };
          };
        });

    # --- Module system ---
    eval-config-module =
      let
        ev = nft.evalConfig {
          modules = [
            {
              flushRuleset = true;
              tables.filter = {
                family = "inet";
                chains.input = {
                  type = "filter";
                  hook = "input";
                  priority = "filter";
                  policy = "drop";
                  rules = [
                    "iifname \"lo\" accept"
                    "ct state established,related accept"
                  ];
                };
              };
            }
          ];
        };
      in
      ev.warnings == [ ] && hasInfix "table inet filter" ev.text;

    eval-config-assertion-fails =
      let
        ev = lib.evalModules {
          modules = [
            nft.module
            {
              tables.filter = {
                family = "inet";
              };
              assertions = [
                {
                  assertion = false;
                  message = "custom nftables invariant failed";
                }
              ];
            }
          ];
        };
      in
      ev.config.problems.assertions == [ "custom nftables invariant failed" ];
  };

  failures = lib.filter (name: !tests.${name}) (builtins.attrNames tests);
in
failures
