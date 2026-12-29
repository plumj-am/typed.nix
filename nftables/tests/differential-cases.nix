# Differential test cases comparing typed-nftables.nix verdicts against real
# `nft --check --file` (running inside lklWithFirewall).
# Each case specifies `{ name, config, rawText? }` where `rawText` is used when
# `config` fails our validation so we can still feed the equivalent nftables
# text to `nft --check` and confirm `nft` also rejects it!
{ lib }:
let
  nft = import ../lib { inherit lib; };

  mkCase =
    {
      name,
      config,
      rawText ? null,
    }:
    let
      r = nft.checkConfig config;
      ourValid = r.errors == [ ];
      text = if rawText != null then rawText else r.text;
    in
    {
      inherit
        name
        ourValid
        text
        ;
      ourErrors = r.errors;
    };
in
[
  # --- Valid cases (both typed-nftables and nft --check must accept) ---
  (mkCase {
    name = "valid-server-example";
    config = import ../examples/server.nix;
  })
  (mkCase {
    name = "valid-router-example";
    config = import ../examples/router.nix;
  })
  (mkCase {
    name = "valid-netdev-lo-ingress";
    config = {
      flushRuleset = true;
      tables.early = {
        family = "netdev";
        chains.ing = {
          type = "filter";
          hook = "ingress";
          device = "lo";
          priority = "filter";
          policy = "accept";
          rules = [ "counter" ];
        };
      };
    };
  })
  (mkCase {
    name = "valid-inet-lo-ingress";
    config = {
      flushRuleset = true;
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
  })
  (mkCase {
    name = "valid-bridge-filter";
    config = {
      flushRuleset = true;
      tables.br = {
        family = "bridge";
        chains.in0 = {
          type = "filter";
          hook = "input";
          priority = "filter";
          rules = [ "counter" ];
        };
      };
    };
  })
  (mkCase {
    name = "valid-arp-filter";
    config = {
      flushRuleset = true;
      tables.arpf = {
        family = "arp";
        chains.in0 = {
          type = "filter";
          hook = "input";
          priority = "filter";
          rules = [ "counter" ];
        };
      };
    };
  })
  (mkCase {
    name = "valid-route-output";
    config = {
      flushRuleset = true;
      tables.routing = {
        family = "inet";
        chains.out = {
          type = "route";
          hook = "output";
          priority = "mangle - 5";
          rules = [ "tcp dport 443 meta mark set 0x1" ];
        };
      };
    };
  })
  (mkCase {
    name = "valid-concat-set";
    config = {
      flushRuleset = true;
      tables.t = {
        family = "inet";
        sets.v4_port = {
          type = "ipv4_addr . inet_service";
          elements = [
            "10.0.0.1 . 22"
            "192.168.1.1 . 443"
          ];
        };
        chains.in0 = {
          type = "filter";
          hook = "input";
          priority = "filter";
          rules = [ "ip saddr . tcp dport @v4_port accept" ];
        };
      };
    };
  })
  (mkCase {
    name = "valid-element-multi-unit-timeout";
    config = {
      flushRuleset = true;
      tables.t = {
        family = "inet";
        sets.temp_allow = {
          type = "ipv4_addr";
          flags = [ "timeout" ];
          timeout = "1h30m";
          gcInterval = "5m";
          size = 1024;
          elements = [
            "10.0.0.1 timeout 1h30m"
            "10.0.0.2 timeout 5m comment \"temp host\""
          ];
        };
        chains.in0 = {
          type = "filter";
          hook = "input";
          priority = "filter";
          rules = [ "ip saddr @temp_allow accept" ];
        };
      };
    };
  })

  # --- Invalid cases (both typed-nftables and nft --check must reject) ---
  (mkCase {
    name = "invalid-unknown-family";
    config = {
      tables.bad = {
        family = "ipv4";
      };
    };
    rawText = ''
      table ipv4 bad {
      }
    '';
  })
  (mkCase {
    name = "invalid-nat-in-bridge";
    config = {
      tables.bad = {
        family = "bridge";
        chains.pre = {
          type = "nat";
          hook = "prerouting";
          priority = "dstnat";
        };
      };
    };
    rawText = ''
      table bridge bad {
        chain pre {
          type nat hook prerouting priority dstnat;
        }
      }
    '';
  })
  (mkCase {
    name = "invalid-nat-forward-hook";
    config = {
      tables.bad = {
        family = "inet";
        chains.fwd = {
          type = "nat";
          hook = "forward";
          priority = 0;
        };
      };
    };
    rawText = ''
      table inet bad {
        chain fwd {
          type nat hook forward priority 0;
        }
      }
    '';
  })
  (mkCase {
    name = "invalid-route-input-hook";
    config = {
      tables.bad = {
        family = "ip";
        chains.in0 = {
          type = "route";
          hook = "input";
          priority = "mangle";
        };
      };
    };
    rawText = ''
      table ip bad {
        chain in0 {
          type route hook input priority mangle;
        }
      }
    '';
  })
  (mkCase {
    name = "invalid-reserved-keyword-table";
    config = {
      tables.rt = {
        family = "inet";
      };
    };
    rawText = ''
      table inet rt {
      }
    '';
  })
  (mkCase {
    name = "invalid-nat-priority-too-low";
    config = {
      tables.bad = {
        family = "ip";
        chains.pre = {
          type = "nat";
          hook = "prerouting";
          priority = -200;
        };
      };
    };
    rawText = ''
      table ip bad {
        chain pre {
          type nat hook prerouting priority -200;
        }
      }
    '';
  })
  (mkCase {
    name = "invalid-dstnat-priority-on-input";
    config = {
      tables.bad = {
        family = "inet";
        chains.in0 = {
          type = "filter";
          hook = "input";
          priority = "dstnat";
        };
      };
    };
    rawText = ''
      table inet bad {
        chain in0 {
          type filter hook input priority dstnat;
        }
      }
    '';
  })
  (mkCase {
    name = "invalid-policy-reject";
    config = {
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
    rawText = ''
      table inet bad {
        chain in0 {
          type filter hook input priority filter; policy reject;
        }
      }
    '';
  })
  (mkCase {
    name = "invalid-undeclared-set";
    config = {
      tables.bad = {
        family = "inet";
        chains.in0 = {
          type = "filter";
          hook = "input";
          priority = "filter";
          rules = [ "tcp dport @nope accept" ];
        };
      };
    };
    rawText = ''
      table inet bad {
        chain in0 {
          type filter hook input priority filter;
          tcp dport @nope accept
        }
      }
    '';
  })
  (mkCase {
    name = "invalid-undeclared-jump";
    config = {
      tables.bad = {
        family = "inet";
        chains.in0 = {
          type = "filter";
          hook = "input";
          priority = "filter";
          rules = [ "jump nonexistent" ];
        };
      };
    };
    rawText = ''
      table inet bad {
        chain in0 {
          type filter hook input priority filter;
          jump nonexistent
        }
      }
    '';
  })
  (mkCase {
    name = "invalid-cidr-without-interval";
    config = {
      tables.bad = {
        family = "inet";
        sets.nets = {
          type = "ipv4_addr";
          elements = [ "10.0.0.0/8" ];
        };
      };
    };
    rawText = ''
      table inet bad {
        set nets {
          type ipv4_addr
          elements = { 10.0.0.0/8 }
        }
      }
    '';
  })
  (mkCase {
    name = "invalid-unknown-datatype";
    config = {
      tables.bad = {
        family = "inet";
        sets.s = {
          type = "ipv4";
        };
      };
    };
    rawText = ''
      table inet bad {
        set s {
          type ipv4
        }
      }
    '';
  })
]
