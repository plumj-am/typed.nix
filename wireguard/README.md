# typed-wireguard.nix

Eval-time validator and config generator for WireGuard (`wg`, `wg-quick`, `networking.wg-quick`, and
`networking.wireguard`).

## What it checks

- **Schema keys**: `[Interface]` (`PrivateKey`, `PrivateKeyFile`, `Address`, `ListenPort`, `FwMark`,
  `DNS`, `MTU`, `Table`, `PreUp`, `PostUp`, `PreDown`, `PostDown`, `SaveConfig`) and `[Peer]`
  (`PublicKey`, `PresharedKey`, `PresharedKeyFile`, `AllowedIPs`, `Endpoint`,
  `PersistentKeepalive`), extracted from upstream `wireguard-tools` (`src/config.c` and
  `src/wg-quick/linux.bash`), with typo suggestions.
- **Strict value validation**:
   - 32-byte base64 keys (44 chars ending in `=`, valid base64 charset, zero trailing padding bits
     matching `wg`'s `key_from_base64`).
   - IPv4 and IPv6 CIDR validation for `Address` and `AllowedIPs`, with warnings for non-zero host
     bits in `AllowedIPs`.
   - `ListenPort` (`1..65535`), `MTU` (`68..65535`, warnings if `< 1280` or `> 1420`),
     `PersistentKeepalive` (`0..65535` or `"off"`), `Endpoint` (`host:port` or `[ipv6]:port`),
     `Table` (`auto`, `off`, uint32, or table name), `FwMark` (`off`, uint32, or `0x` hex), and
     Linux interface names (`IFNAMSIZ <= 15`).
- **Cross-checks & warnings**:
   - Duplicate `PublicKey` across peers on the same interface (error).
   - Exact duplicate `AllowedIPs` across peers on the same interface (error), and strict CIDR
     containment overlap across peers (warning).
   - Inline `PrivateKey` / `PresharedKey` literal warning (recommends `PrivateKeyFile` /
     `PresharedKeyFile` to keep secrets out of `/nix/store`).
   - `ListenPort` conflicts across multiple interfaces on the same host (error).
   - Peer missing `AllowedIPs` (warning).
- **Build-time verification**: `buildConfig` renders a `wg-quick` `.conf` file and verifies it with
  `wg-quick strip` and `wg setconf` parsing.

## NixOS usage

```nix
{
  imports = [ inputs.typed.nixosModules.wireguard ];

  typed.wireguard.interfaces.wg0 = {
    backend = "wg-quick"; # or "wireguard"
    interface = {
      PrivateKeyFile = "/run/secrets/wireguard/wg0.key";
      Address = [ "10.100.0.1/24" "fd00:100::1/64" ];
      ListenPort = 51820;
      MTU = 1420;
    };
    peers = [
      {
        PublicKey = "cO2+c1c7l3J5a1x2b3c4d5e6f7g8h9i0j1k2l3m4n5o=";
        PresharedKeyFile = "/run/secrets/wireguard/peer.psk";
        AllowedIPs = [ "10.100.0.2/32" "fd00:100::2/128" ];
        PersistentKeepalive = 25;
      }
    ];
  };
}
```

## Standalone library

```nix
let
  wg = inputs.typed.lib.wireguard;
in
wg.buildConfig {
  inherit pkgs;
  config = import ./wireguard/examples/server.nix;
}
```

## Updating the schema

```sh
nu wireguard/schema/update.nu
```
