# Linux router firewall with `inet` filtering and IPv4 `nat` masquerading.
{
  flushRuleset = true;
  tables = {
    filter = {
      family = "inet";
      sets = {
        lan_v4 = {
          type = "ipv4_addr";
          flags = [
            "interval"
            "auto-merge"
          ];
          elements = [
            "10.10.0.0/16"
            "192.168.10.0/24"
          ];
        };
        high_ports = {
          type = "inet_service";
          flags = [ "interval" ];
          elements = [
            "8000-8080"
            "9000-9090"
          ];
        };
      };
      chains = {
        input = {
          type = "filter";
          hook = "input";
          priority = "filter";
          policy = "drop";
          rules = [
            "iifname \"lo\" accept"
            "ct state established,related accept"
            "ip saddr @lan_v4 tcp dport { 22, 53 } accept"
            "ip saddr @lan_v4 udp dport 53 accept"
          ];
        };
        forward = {
          type = "filter";
          hook = "forward";
          priority = "filter";
          policy = "drop";
          rules = [
            "ct state established,related accept"
            "ip saddr @lan_v4 accept"
            "tcp dport @high_ports accept"
          ];
        };
      };
    };

    nat = {
      family = "ip";
      chains = {
        prerouting = {
          type = "nat";
          hook = "prerouting";
          priority = "dstnat";
          policy = "accept";
          rules = [
            "tcp dport 8080 dnat to 192.168.10.20:80"
          ];
        };
        postrouting = {
          type = "nat";
          hook = "postrouting";
          priority = "srcnat";
          policy = "accept";
          rules = [
            "ip saddr 192.168.10.0/24 masquerade"
          ];
        };
      };
    };
  };
}
