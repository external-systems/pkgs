# Odoo built in this repo:
#
# - odoo20: Odoo 20.0 from Odoo's nightly source (pkgs/odoo/odoo20.nix);
#   nixpkgs has no odoo20 yet.
# - odoo19: nixpkgs' odoo19, fixed where it does not evaluate or build
#   (pkgs/odoo/odoo19.nix). Replaces the nixpkgs attribute, so a consumer
#   that applies overlays.default needs no rename.
final: prev: {
  odoo20 = final.callPackage ../pkgs/odoo/odoo20.nix {};
  odoo19 = final.callPackage ../pkgs/odoo/odoo19.nix {inherit (prev) odoo19;};
}
