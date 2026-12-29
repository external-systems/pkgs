# The tailnet of a clan (clanServices specs/tailnet-services.md). Tailscale
# and FRR come from the pinned nixpkgs as they are.
final: _prev: {
  headscale_0_30 = final.callPackage ../pkgs/headscale_0_30/package.nix {};
}
