# Example WireGuard road-warrior client configuration (full tunnel).
{
  name = "wg-vpn";
  interface = {
    PrivateKeyFile = "/run/secrets/wireguard/client-private.key";
    Address = [
      "10.100.0.2/32"
      "fd00:100::2/128"
    ];
    DNS = [
      "10.100.0.1"
      "fd00:100::1"
      "corp.internal"
    ];
    MTU = 1420;
    FwMark = "0xca6c";
    Table = "auto";
  };
  peers = [
    {
      PublicKey = "eQ4+e3e9n5L7c3z4d5e6f7g8h9i0j1k2l3m4n5o6p7w=";
      PresharedKeyFile = "/run/secrets/wireguard/peer-server.psk";
      AllowedIPs = [
        "0.0.0.0/0"
        "::/0"
      ];
      Endpoint = "vpn.example.com:51820";
      PersistentKeepalive = 25;
    }
  ];
}
