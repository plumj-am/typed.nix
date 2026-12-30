# Example WireGuard VPN server configuration (dual-stack, key files).
{
  name = "wg0";
  interface = {
    PrivateKeyFile = "/run/secrets/wireguard/wg0-private.key";
    Address = [
      "10.100.0.1/24"
      "fd00:100::1/64"
    ];
    ListenPort = 51820;
    MTU = 1420;
    PostUp = [
      "iptables -A FORWARD -i %i -j ACCEPT"
      "iptables -t nat -A POSTROUTING -o eth0 -j MASQUERADE"
    ];
    PostDown = [
      "iptables -D FORWARD -i %i -j ACCEPT"
      "iptables -t nat -D POSTROUTING -o eth0 -j MASQUERADE"
    ];
  };
  peers = [
    {
      PublicKey = "cO2+c1c7l3J5a1x2b3c4d5e6f7g8h9i0j1k2l3m4n5o=";
      PresharedKeyFile = "/run/secrets/wireguard/peer-laptop.psk";
      AllowedIPs = [
        "10.100.0.2/32"
        "fd00:100::2/128"
      ];
    }
    {
      PublicKey = "dP3+d2d8m4K6b2y3c4d5e6f7g8h9i0j1k2l3m4n5p6o=";
      AllowedIPs = [
        "10.100.0.3/32"
        "fd00:100::3/128"
      ];
    }
  ];
}
