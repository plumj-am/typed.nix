# Pure Nix eval test suite for typed-wireguard.nix.
# Returns `[]` on success, or a list of failure descriptions.
{
  lib,
  pkgs ? null,
}:
let
  wg = import ../lib { inherit lib; };

  # Valid 32-byte base64 keys (43rd char in [AEIMQUYcgkosw048]).
  key1 = "cO2+c1c7l3J5a1x2b3c4d5e6f7g8h9i0j1k2l3m4n5o=";
  key2 = "dP3+d2d8m4K6b2y3c4d5e6f7g8h9i0j1k2l3m4n5p6o=";
  key3 = "eQ4+e3e9n5L7c3z4d5e6f7g8h9i0j1k2l3m4n5o6p7w=";
  psk1 = "fR5+f4f0o6M8d4a5e6f7g8h9i0j1k2l3m4n5o6p7q80=";

  hasSubstr = sub: xs: lib.any (s: lib.hasInfix sub s) xs;

  tests = {
    # --- Valid configs ---
    valid-server-example =
      let
        r = wg.checkConfig (import ../examples/server.nix);
      in
      {
        expr = {
          errors = r.errors;
          warnings = r.warnings;
        };
        expected = {
          errors = [ ];
          warnings = [ ];
        };
      };

    valid-client-example =
      let
        r = wg.checkConfig (import ../examples/client.nix);
      in
      {
        expr = {
          errors = r.errors;
          warnings = r.warnings;
        };
        expected = {
          errors = [ ];
          warnings = [ ];
        };
      };

    valid-ipv6-endpoint-and-keepalive-off =
      let
        r = wg.checkConfig {
          name = "wg6";
          interface = {
            PrivateKeyFile = "/run/keys/wg6";
            Address = [ "fd00::1/64" ];
            ListenPort = "51820";
            FwMark = "off";
            Table = "off";
            SaveConfig = false;
          };
          peers = [
            {
              PublicKey = key1;
              AllowedIPs = [
                "::/0"
                "::ffff:192.0.2.0/120"
              ];
              Endpoint = "[2001:db8::1]:51820";
              PersistentKeepalive = "off";
            }
          ];
        };
      in
      {
        expr = {
          errors = r.errors;
          warnings = r.warnings;
        };
        expected = {
          errors = [ ];
          warnings = [ ];
        };
      };

    valid-table-numeric-and-named =
      let
        r1 = wg.checkConfig {
          interface = {
            PrivateKeyFile = "/run/keys/wg0";
            Table = 51820;
          };
        };
        r2 = wg.checkConfig {
          interface = {
            PrivateKeyFile = "/run/keys/wg0";
            Table = "main";
          };
        };
      in
      {
        expr = r1.errors ++ r2.errors;
        expected = [ ];
      };

    # --- Interface name validation ---
    invalid-iface-too-long =
      let
        r = wg.checkConfig {
          name = "abcdefghijklmnop"; # 16 chars > IFNAMSIZ-1 (15)
          interface.PrivateKeyFile = "/run/keys/wg";
        };
      in
      {
        expr = hasSubstr "IFNAMSIZ" r.errors;
        expected = true;
      };

    invalid-iface-chars =
      let
        r = wg.checkConfig {
          name = "wg/0";
          interface.PrivateKeyFile = "/run/keys/wg";
        };
      in
      {
        expr = hasSubstr "invalid characters" r.errors;
        expected = true;
      };

    # --- Base64 key validation ---
    invalid-key-length =
      let
        r = wg.checkConfig {
          interface.PrivateKey = "shortkey=";
        };
      in
      {
        expr = hasSubstr "expected 44 base64 characters" r.errors;
        expected = true;
      };

    invalid-key-missing-equals =
      let
        r = wg.checkConfig {
          interface.PrivateKey = "cO2+c1c7l3J5a1x2b3c4d5e6f7g8h9i0j1k2l3m4n5oA";
        };
      in
      {
        expr = hasSubstr "must end with `=`" r.errors;
        expected = true;
      };

    invalid-key-padding-bits =
      let
        # 43rd char 'p' has low 2 bits != 0 (rejected by wg's key_from_base64).
        r = wg.checkConfig {
          interface.PrivateKey = "cO2+c1c7l3J5a1x2b3c4d5e6f7g8h9i0j1k2l3m4n5p=";
        };
      in
      {
        expr = hasSubstr "non-zero trailing padding bits" r.errors;
        expected = true;
      };

    invalid-key-charset =
      let
        r = wg.checkConfig {
          interface.PrivateKey = "cO2_c1c7l3J5a1x2b3c4d5e6f7g8h9i0j1k2l3m4n5o=";
        };
      in
      {
        expr = hasSubstr "non-base64 characters" r.errors;
        expected = true;
      };

    # --- CIDR validation ---
    invalid-ipv4-cidr-prefix =
      let
        r = wg.checkConfig {
          interface = {
            PrivateKeyFile = "/run/keys/wg0";
            Address = [ "10.0.0.1/33" ];
          };
        };
      in
      {
        expr = hasSubstr "out of range (0..32)" r.errors;
        expected = true;
      };

    invalid-ipv4-octet =
      let
        r = wg.checkConfig {
          interface = {
            PrivateKeyFile = "/run/keys/wg0";
            Address = [ "10.0.0.256/24" ];
          };
        };
      in
      {
        expr = hasSubstr "invalid IP address" r.errors;
        expected = true;
      };

    invalid-ipv6-cidr-prefix =
      let
        r = wg.checkConfig {
          interface = {
            PrivateKeyFile = "/run/keys/wg0";
            Address = [ "2001:db8::1/129" ];
          };
        };
      in
      {
        expr = hasSubstr "out of range (0..128)" r.errors;
        expected = true;
      };

    invalid-ipv6-double-colon =
      let
        r = wg.checkConfig {
          interface = {
            PrivateKeyFile = "/run/keys/wg0";
            Address = [ "2001::db8::1/64" ];
          };
        };
      in
      {
        expr = hasSubstr "invalid IP address" r.errors;
        expected = true;
      };

    invalid-cidr-missing-prefix =
      let
        r = wg.checkConfig {
          interface = {
            PrivateKeyFile = "/run/keys/wg0";
            Address = [ "10.0.0.1" ];
          };
        };
      in
      {
        expr = hasSubstr "expected `<ip>/<prefix>`" r.errors;
        expected = true;
      };

    # --- ListenPort, MTU, PersistentKeepalive, Endpoint, Table, FwMark ---
    invalid-listen-port-zero =
      let
        r = wg.checkConfig {
          interface = {
            PrivateKeyFile = "/run/keys/wg0";
            ListenPort = 0;
          };
        };
      in
      {
        expr = hasSubstr "out of range (1..65535)" r.errors;
        expected = true;
      };

    invalid-listen-port-high =
      let
        r = wg.checkConfig {
          interface = {
            PrivateKeyFile = "/run/keys/wg0";
            ListenPort = 70000;
          };
        };
      in
      {
        expr = hasSubstr "out of range (1..65535)" r.errors;
        expected = true;
      };

    mtu-warning-low =
      let
        r = wg.checkConfig {
          interface = {
            PrivateKeyFile = "/run/keys/wg0";
            MTU = 1200;
          };
        };
      in
      {
        expr = r.errors == [ ] && hasSubstr "below the IPv6 minimum MTU" r.warnings;
        expected = true;
      };

    mtu-warning-high =
      let
        r = wg.checkConfig {
          interface = {
            PrivateKeyFile = "/run/keys/wg0";
            MTU = 1500;
          };
        };
      in
      {
        expr = r.errors == [ ] && hasSubstr "exceeds 1420" r.warnings;
        expected = true;
      };

    mtu-error-out-of-range =
      let
        r = wg.checkConfig {
          interface = {
            PrivateKeyFile = "/run/keys/wg0";
            MTU = 70000;
          };
        };
      in
      {
        expr = hasSubstr "out of range" r.errors;
        expected = true;
      };

    invalid-keepalive =
      let
        r = wg.checkConfig {
          interface.PrivateKeyFile = "/run/keys/wg0";
          peers = [
            {
              PublicKey = key1;
              AllowedIPs = [ "10.0.0.2/32" ];
              PersistentKeepalive = 70000;
            }
          ];
        };
      in
      {
        expr = hasSubstr "out of range" r.errors;
        expected = true;
      };

    invalid-endpoint-unbracketed-ipv6 =
      let
        r = wg.checkConfig {
          interface.PrivateKeyFile = "/run/keys/wg0";
          peers = [
            {
              PublicKey = key1;
              AllowedIPs = [ "10.0.0.2/32" ];
              Endpoint = "2001:db8::1:51820";
            }
          ];
        };
      in
      {
        expr = hasSubstr "wrap IPv6 addresses in brackets" r.errors;
        expected = true;
      };

    invalid-endpoint-missing-port =
      let
        r = wg.checkConfig {
          interface.PrivateKeyFile = "/run/keys/wg0";
          peers = [
            {
              PublicKey = key1;
              AllowedIPs = [ "10.0.0.2/32" ];
              Endpoint = "vpn.example.com";
            }
          ];
        };
      in
      {
        expr = hasSubstr "missing `:port`" r.errors;
        expected = true;
      };

    invalid-endpoint-bad-ipv4-not-hostname =
      let
        r = wg.checkConfig {
          interface.PrivateKeyFile = "/run/keys/wg0";
          peers = [
            {
              PublicKey = key1;
              AllowedIPs = [ "10.0.0.2/32" ];
              Endpoint = "999.999.999.999:51820";
            }
          ];
        };
      in
      {
        expr = hasSubstr "invalid host" r.errors;
        expected = true;
      };

    invalid-dns-bad-ipv4-not-domain =
      let
        r = wg.checkConfig {
          interface = {
            PrivateKeyFile = "/run/keys/wg0";
            DNS = [ "999.999.999.999" ];
          };
        };
      in
      {
        expr = hasSubstr "invalid DNS" r.errors;
        expected = true;
      };

    invalid-fwmark =
      let
        r = wg.checkConfig {
          interface = {
            PrivateKeyFile = "/run/keys/wg0";
            FwMark = "0x100000000";
          };
        };
      in
      {
        expr = hasSubstr "invalid hex FwMark" r.errors;
        expected = true;
      };

    invalid-table =
      let
        r = wg.checkConfig {
          interface = {
            PrivateKeyFile = "/run/keys/wg0";
            Table = "bad table!";
          };
        };
      in
      {
        expr = hasSubstr "invalid routing table" r.errors;
        expected = true;
      };

    unknown-key-suggestion =
      let
        r = wg.checkConfig {
          interface = {
            PrivateKeyFile = "/run/keys/wg0";
            ListenProt = 51820;
          };
        };
      in
      {
        expr = hasSubstr "did you mean `ListenPort`" r.errors;
        expected = true;
      };

    # --- Cross-checks & warnings ---
    duplicate-peer-public-key =
      let
        r = wg.checkConfig {
          interface.PrivateKeyFile = "/run/keys/wg0";
          peers = [
            {
              PublicKey = key1;
              AllowedIPs = [ "10.0.0.2/32" ];
            }
            {
              PublicKey = key1;
              AllowedIPs = [ "10.0.0.3/32" ];
            }
          ];
        };
      in
      {
        expr = hasSubstr "duplicate `PublicKey`" r.errors;
        expected = true;
      };

    exact-duplicate-allowed-ips =
      let
        r = wg.checkConfig {
          interface.PrivateKeyFile = "/run/keys/wg0";
          peers = [
            {
              PublicKey = key1;
              AllowedIPs = [ "10.0.0.0/24" ];
            }
            {
              PublicKey = key2;
              AllowedIPs = [ "10.0.0.0/24" ];
            }
          ];
        };
      in
      {
        expr = hasSubstr "duplicate `AllowedIPs`" r.errors;
        expected = true;
      };

    contained-overlapping-allowed-ips-warning =
      let
        r = wg.checkConfig {
          interface.PrivateKeyFile = "/run/keys/wg0";
          peers = [
            {
              PublicKey = key1;
              AllowedIPs = [ "10.0.0.0/24" ];
            }
            {
              PublicKey = key2;
              AllowedIPs = [ "10.0.0.42/32" ];
            }
          ];
        };
      in
      {
        expr = r.errors == [ ] && hasSubstr "overlapping `AllowedIPs`" r.warnings;
        expected = true;
      };

    ipv6-overlapping-allowed-ips-warning =
      let
        r = wg.checkConfig {
          interface.PrivateKeyFile = "/run/keys/wg0";
          peers = [
            {
              PublicKey = key1;
              AllowedIPs = [ "2001:db8:abcd::/48" ];
            }
            {
              PublicKey = key2;
              AllowedIPs = [ "2001:db8:abcd:1::/64" ];
            }
          ];
        };
      in
      {
        expr = r.errors == [ ] && hasSubstr "overlapping `AllowedIPs`" r.warnings;
        expected = true;
      };

    inline-secret-warnings =
      let
        r = wg.checkConfig {
          interface.PrivateKey = key1;
          peers = [
            {
              PublicKey = key2;
              PresharedKey = psk1;
              AllowedIPs = [ "10.0.0.2/32" ];
            }
          ];
        };
      in
      {
        expr =
          r.errors == [ ]
          && hasSubstr "prefer `PrivateKeyFile`" r.warnings
          && hasSubstr "prefer `PresharedKeyFile`" r.warnings;
        expected = true;
      };

    missing-allowed-ips-warning =
      let
        r = wg.checkConfig {
          interface.PrivateKeyFile = "/run/keys/wg0";
          peers = [
            {
              PublicKey = key1;
            }
          ];
        };
      in
      {
        expr = r.errors == [ ] && hasSubstr "has no `AllowedIPs`" r.warnings;
        expected = true;
      };

    nonzero-host-bits-warning =
      let
        r = wg.checkConfig {
          interface.PrivateKeyFile = "/run/keys/wg0";
          peers = [
            {
              PublicKey = key1;
              AllowedIPs = [ "10.0.0.5/24" ];
            }
          ];
        };
      in
      {
        expr = r.errors == [ ] && hasSubstr "non-zero host bits" r.warnings;
        expected = true;
      };

    key-and-keyfile-mutex =
      let
        r = wg.checkConfig {
          interface = {
            PrivateKey = key1;
            PrivateKeyFile = "/run/keys/wg0";
          };
        };
      in
      {
        expr = hasSubstr "`PrivateKey` and `PrivateKeyFile` cannot both be set" r.errors;
        expected = true;
      };

    # --- Cross-interface ListenPort conflict ---
    listen-port-conflict =
      let
        r = wg.checkInterfaces {
          wg0 = {
            interface = {
              PrivateKeyFile = "/run/keys/wg0";
              ListenPort = 51820;
            };
            peers = [
              {
                PublicKey = key1;
                AllowedIPs = [ "10.0.0.2/32" ];
              }
            ];
          };
          wg1 = {
            interface = {
              PrivateKeyFile = "/run/keys/wg1";
              ListenPort = 51820;
            };
            peers = [
              {
                PublicKey = key2;
                AllowedIPs = [ "10.0.1.2/32" ];
              }
            ];
          };
        };
      in
      {
        expr = hasSubstr "both declare `ListenPort = 51820`" r.errors;
        expected = true;
      };

    listen-port-no-conflict =
      let
        r = wg.checkInterfaces {
          wg0 = {
            interface = {
              PrivateKeyFile = "/run/keys/wg0";
              ListenPort = 51820;
            };
            peers = [
              {
                PublicKey = key1;
                AllowedIPs = [ "10.0.0.2/32" ];
              }
            ];
          };
          wg1 = {
            interface = {
              PrivateKeyFile = "/run/keys/wg1";
              ListenPort = 51821;
            };
            peers = [
              {
                PublicKey = key3;
                AllowedIPs = [ "10.0.1.2/32" ];
              }
            ];
          };
        };
      in
      {
        expr = r.errors;
        expected = [ ];
      };
  };

  failed = lib.runTests tests;
in
failed
