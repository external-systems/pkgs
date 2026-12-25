# Host packages of an entry machine (clanServices specs/ingress.md): the
# ones nixpkgs ships too old or not at all. CrowdSec, its firewall
# bouncer and Jool come from the pinned nixpkgs as they are.
final: prev: {
  # nixpkgs 3.8.0 has seven high-severity advisories fixed in 3.8.1 and
  # 3.8.3. Drop this once the pinned nixpkgs ships 3.8.3 or newer.
  traefik = final.callPackage ../pkgs/traefik/package.nix {inherit (prev) traefik;};
  crowdsec-rules = final.callPackage ../pkgs/crowdsec-rules/package.nix {};
  traefik-plugin-crowdsec-bouncer = final.callPackage ../pkgs/traefik-plugin-crowdsec-bouncer/package.nix {};
}
