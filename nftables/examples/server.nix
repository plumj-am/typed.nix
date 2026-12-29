# Hardened dual-stack server firewall using an `inet` table with named sets,
# a verdict map, and a helper chain.
{
  flushRuleset = true;
  tables.filter = {
    family = "inet";
    comment = "Dual-stack host firewall";

    sets = {
      allowed_tcp_ports = {
        type = "inet_service";
        elements = [
          22
          80
          443
        ];
      };
      trusted_v4 = {
        type = "ipv4_addr";
        flags = [
          "interval"
          "auto-merge"
        ];
        elements = [
          "10.0.0.0/8"
          "192.168.1.0/24"
        ];
      };
      trusted_v6 = {
        type = "ipv6_addr";
        flags = [ "interval" ];
        elements = [
          "fd00::/8"
        ];
      };
    };

    maps.service_dispatch = {
      keyType = "inet_service";
      valueType = "verdict";
      elements = {
        "22" = "jump ssh_limit";
        "80" = "accept";
        "443" = "accept";
      };
    };

    chains = {
      ssh_limit = {
        rules = [
          "ip saddr @trusted_v4 accept"
          "ip6 saddr @trusted_v6 accept"
          "limit rate 10/minute burst 5 packets accept"
          "drop"
        ];
      };

      input = {
        type = "filter";
        hook = "input";
        priority = "filter";
        policy = "drop";
        rules = [
          "iifname \"lo\" accept"
          "ct state invalid drop"
          "ct state established,related accept"
          "ip protocol icmp icmp type { destination-unreachable, time-exceeded, parameter-problem, echo-request } accept"
          "ip6 nexthdr icmpv6 icmpv6 type { destination-unreachable, packet-too-big, time-exceeded, parameter-problem, nd-router-advert, nd-neighbor-solicit, nd-neighbor-advert, echo-request } accept"
          "tcp dport vmap @service_dispatch"
          "tcp dport @allowed_tcp_ports accept"
        ];
      };

      forward = {
        type = "filter";
        hook = "forward";
        priority = "filter";
        policy = "drop";
        rules = [
          "counter drop"
        ];
      };

      output = {
        type = "filter";
        hook = "output";
        priority = "filter";
        policy = "accept";
        rules = [ ];
      };
    };
  };
}
