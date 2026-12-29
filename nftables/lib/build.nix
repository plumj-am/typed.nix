# Write a validated nftables ruleset to `$out/etc/nftables.conf` and optionally
# verify it at build time with `nft --check --file` inside Linux Kernel Library
# (`lklWithFirewall`) so kernel netlink checks work in the Nix build sandbox.
{ lib }:
{
  pkgs,
  text,
  nftables ? pkgs.nftables,
  verify ? pkgs.stdenv.hostPlatform.isLinux,
  fileName ? "nftables.conf",
  name ? "nftables-ruleset",
  passthru ? { },
}:
pkgs.runCommand name
  {
    preferLocalBuild = true;
    inherit text passthru;
    passAsFile = [ "text" ];
    nativeBuildInputs = lib.optionals verify [ nftables ];
  }
  (
    ''
      mkdir -p "$out/etc"
      cp "$textPath" "$out/etc/${fileName}"
    ''
    + lib.optionalString verify ''
      export NIX_REDIRECTS="/etc/protocols=${pkgs.iana-etc}/etc/protocols:/etc/services=${pkgs.iana-etc}/etc/services"
      if ! out_log=$(LD_PRELOAD="${pkgs.libredirect}/lib/libredirect.so ${pkgs.lklWithFirewall.lib}/lib/liblkl-hijack.so" nft --check --file "$out/etc/${fileName}" 2>&1); then
        echo "nft --check rejected the generated ruleset:" >&2
        echo "$out_log" >&2
        exit 1
      fi
    ''
  )
