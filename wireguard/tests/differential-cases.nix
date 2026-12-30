# Differential test cases comparing typed-wireguard.nix against real
# `wg-quick strip` + `wg setconf` parsing.
# Note: Only IP-literal endpoints are used here so `wg setconf` can resolve
# them offline inside the Nix build sandbox without DNS.
{ lib }:
let
  wg = import ../lib { inherit lib; };

  key1 = "cO2+c1c7l3J5a1x2b3c4d5e6f7g8h9i0j1k2l3m4n5o=";
  key2 = "dP3+d2d8m4K6b2y3c4d5e6f7g8h9i0j1k2l3m4n5p6o=";
  psk1 = "fR5+f4f0o6M8d4a5e6f7g8h9i0j1k2l3m4n5o6p7q80=";

  mkCase =
    name: config: rawText:
    let
      r = wg.checkConfig config;
    in
    {
      inherit name;
      interfaceName = config.name or "wg0";
      text = if rawText != null then rawText else r.text;
      ourValid = r.errors == [ ];
      ourErrors = r.errors;
    };
in
[
  # --- Valid cases ---
  (mkCase "valid-minimal" {
    name = "wg0";
    interface = {
      PrivateKey = key1;
      ListenPort = 51820;
    };
    peers = [
      {
        PublicKey = key2;
        AllowedIPs = [ "10.0.0.2/32" ];
      }
    ];
  } null)

  (mkCase "valid-full-wg-quick" {
    name = "wg-full";
    interface = {
      PrivateKey = key1;
      Address = [
        "10.10.0.1/24"
        "fd00:10::1/64"
      ];
      ListenPort = 51821;
      FwMark = "0x1234";
      DNS = [
        "1.1.1.1"
        "2606:4700:4700::1111"
      ];
      MTU = 1420;
      Table = "auto";
      SaveConfig = true;
      PreUp = "echo up";
      PostDown = "echo down";
    };
    peers = [
      {
        PublicKey = key2;
        PresharedKey = psk1;
        AllowedIPs = [
          "10.10.0.2/32"
          "fd00:10::2/128"
        ];
        Endpoint = "198.51.100.1:51820";
        PersistentKeepalive = 25;
      }
    ];
  } null)

  (mkCase "valid-ipv6-endpoint" {
    name = "wg6";
    interface = {
      PrivateKey = key1;
      FwMark = "off";
    };
    peers = [
      {
        PublicKey = key2;
        AllowedIPs = [ "::/0" ];
        Endpoint = "[2001:db8::1]:51820";
        PersistentKeepalive = "off";
      }
    ];
  } null)

  (mkCase "valid-keyfile-hooks" {
    name = "wg-files";
    interface = {
      PrivateKeyFile = "/run/secrets/wg.key";
      Address = [ "10.20.0.1/24" ];
      ListenPort = 51822;
    };
    peers = [
      {
        PublicKey = key2;
        PresharedKeyFile = "/run/secrets/peer.psk";
        AllowedIPs = [ "10.20.0.2/32" ];
        Endpoint = "203.0.113.5:51820";
      }
    ];
  } null)

  # --- Invalid cases (must be rejected by BOTH us and wg/wg-quick) ---
  (mkCase "invalid-private-key-len"
    {
      name = "wg0";
      interface.PrivateKey = "not-a-valid-key";
    }
    ''
      [Interface]
      PrivateKey = not-a-valid-key
    ''
  )

  (mkCase "invalid-key-trailing-bits"
    {
      name = "wg0";
      interface.PrivateKey = "cO2+c1c7l3J5a1x2b3c4d5e6f7g8h9i0j1k2l3m4n5p=";
    }
    ''
      [Interface]
      PrivateKey = cO2+c1c7l3J5a1x2b3c4d5e6f7g8h9i0j1k2l3m4n5p=
    ''
  )

  (mkCase "invalid-public-key"
    {
      name = "wg0";
      interface.PrivateKey = key1;
      peers = [
        {
          PublicKey = "badpubkey";
          AllowedIPs = [ "10.0.0.2/32" ];
        }
      ];
    }
    ''
      [Interface]
      PrivateKey = ${key1}

      [Peer]
      PublicKey = badpubkey
      AllowedIPs = 10.0.0.2/32
    ''
  )

  (mkCase "invalid-missing-public-key"
    {
      name = "wg0";
      interface.PrivateKey = key1;
      peers = [
        {
          AllowedIPs = [ "10.0.0.2/32" ];
        }
      ];
    }
    ''
      [Interface]
      PrivateKey = ${key1}

      [Peer]
      AllowedIPs = 10.0.0.2/32
    ''
  )

  (mkCase "invalid-allowed-ips-cidr-v4"
    {
      name = "wg0";
      interface.PrivateKey = key1;
      peers = [
        {
          PublicKey = key2;
          AllowedIPs = [ "10.0.0.2/33" ];
        }
      ];
    }
    ''
      [Interface]
      PrivateKey = ${key1}

      [Peer]
      PublicKey = ${key2}
      AllowedIPs = 10.0.0.2/33
    ''
  )

  (mkCase "invalid-allowed-ips-cidr-v6"
    {
      name = "wg0";
      interface.PrivateKey = key1;
      peers = [
        {
          PublicKey = key2;
          AllowedIPs = [ "2001:db8::1/129" ];
        }
      ];
    }
    ''
      [Interface]
      PrivateKey = ${key1}

      [Peer]
      PublicKey = ${key2}
      AllowedIPs = 2001:db8::1/129
    ''
  )

  (mkCase "invalid-listen-port-nonnumeric"
    {
      name = "wg0";
      interface = {
        PrivateKey = key1;
        ListenPort = "notaport";
      };
    }
    ''
      [Interface]
      PrivateKey = ${key1}
      ListenPort = notaport
    ''
  )

  (mkCase "invalid-keepalive-high"
    {
      name = "wg0";
      interface.PrivateKey = key1;
      peers = [
        {
          PublicKey = key2;
          AllowedIPs = [ "10.0.0.2/32" ];
          PersistentKeepalive = 70000;
        }
      ];
    }
    ''
      [Interface]
      PrivateKey = ${key1}

      [Peer]
      PublicKey = ${key2}
      AllowedIPs = 10.0.0.2/32
      PersistentKeepalive = 70000
    ''
  )

  (mkCase "invalid-fwmark"
    {
      name = "wg0";
      interface = {
        PrivateKey = key1;
        FwMark = "0x100000000";
      };
    }
    ''
      [Interface]
      PrivateKey = ${key1}
      FwMark = 0x100000000
    ''
  )

  (mkCase "invalid-save-config"
    {
      name = "wg0";
      interface = {
        PrivateKey = key1;
        SaveConfig = "maybe";
      };
    }
    ''
      [Interface]
      PrivateKey = ${key1}
      SaveConfig = maybe
    ''
  )

  (mkCase "invalid-unknown-key"
    {
      name = "wg0";
      interface = {
        PrivateKey = key1;
        BogusKey = "123";
      };
    }
    ''
      [Interface]
      PrivateKey = ${key1}
      BogusKey = 123
    ''
  )

  (mkCase "invalid-endpoint-missing-port"
    {
      name = "wg0";
      interface.PrivateKey = key1;
      peers = [
        {
          PublicKey = key2;
          AllowedIPs = [ "10.0.0.2/32" ];
          Endpoint = "198.51.100.1";
        }
      ];
    }
    ''
      [Interface]
      PrivateKey = ${key1}

      [Peer]
      PublicKey = ${key2}
      AllowedIPs = 10.0.0.2/32
      Endpoint = 198.51.100.1
    ''
  )

  (mkCase "invalid-iface-name-too-long"
    {
      name = "abcdefghijklmnop";
      interface.PrivateKey = key1;
    }
    ''
      [Interface]
      PrivateKey = ${key1}
    ''
  )
]
