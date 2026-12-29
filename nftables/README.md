# typed-nftables.nix

Eval-time validator and generator for Linux `nftables` rulesets (`networking.nftables.ruleset`).

## What it checks

- **Families, chain types, and hooks**: validates `ip`, `ip6`, `inet`, `arp`, `bridge`, and `netdev`
  tables against kernel-supported chain types (`filter`, `nat`, `route`), valid hooks per
  family/type, and `device`/`devices` requirements for `netdev` and `inet` `ingress` chains.
- **Priorities & policies**: validates integer and named hook priorities (`raw`, `mangle`, `dstnat`,
  `filter`, `security`, `srcnat`, `out`) with optional `+ N` / `- N` offsets, enforces the `nat`
  priority `> -200` limit, and checks `accept` / `drop` policies.
- **Sets & maps**: validates datatypes (including concatenated types like `ipv4_addr . inet_service`
  and `verdict` maps), set flag compatibility (`constant`/`dynamic`, `constant`/`timeout`,
  `auto-merge` requiring `interval`), and element syntax (IPv4/IPv6/CIDR, ports/ranges, MAC
  addresses, marks, interface names).
- **Cross-checks & safety warnings**: rejects `@setname` references to undeclared sets/maps and
  `jump`/`goto` targets to undeclared chains; warns on `input` chains with `policy = "drop"` missing
  `ct state established,related` or `iifname "lo" accept`, `nat` chains with `policy = "drop"`, and
  unreachable non-base chains.
- **Injection safety**: rejects newlines, carriage returns, unbalanced braces, and reserved keywords
  in identifiers and rules.
- **Build-time verification**: `buildConfig` verifies the generated ruleset with
  `nft --check --file` inside Linux Kernel Library (`lklWithFirewall`).

## NixOS usage

```nix
{
  imports = [ inputs.typed.nixosModules.nftables ];

  typed.nftables = {
    flushRuleset = true;
    tables.filter = {
      family = "inet";
      sets.allowed_tcp = {
        type = "inet_service";
        elements = [ 22 80 443 ];
      };
      chains.input = {
        type = "filter";
        hook = "input";
        priority = "filter";
        policy = "drop";
        rules = [
          ''iifname "lo" accept''
          "ct state established,related accept"
          "tcp dport @allowed_tcp accept"
        ];
      };
    };
  };
}
```

## Standalone library

```nix
let
  nft = inputs.typed.lib.nftables;
in
{
  # Pure-Nix validation: { problems, errors, warnings, text, tablesText, tables }
  checked = nft.checkConfig (import ./examples/server.nix);

  # Build & verify with `nft --check`
  drv = nft.buildConfig {
    inherit pkgs;
    config = import ./examples/server.nix;
  };
}
```

## Schema updates

```sh
nu nftables/schema/update.nu --dry-run
nu nftables/schema/update.nu
```
