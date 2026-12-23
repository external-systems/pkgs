# The Kubernetes artifact overlay: downstream flakes apply this onto their
# own nixpkgs package set to get the pinned, source-built distro runtimes.
# The builder expressions come from the CONSUMER's nixpkgs (prev.path) — any
# nixpkgs recent enough to ship pkgs/applications/networking/cluster/rke2/builder.nix
# and pkgs/applications/networking/cluster/k3s/builder.nix works; the
# versions/hashes are pinned here (SPEC D34: last 3 k8s minors per distro,
# latest patch each).
final: prev: let
  # nixpkgs tops out at rke2 1_36 (and one patch behind on 1_35/1_36), so
  # every minor rides the local tables in pkgs/rke2/versions/. When nixpkgs
  # catches up a minor collapses to `inherit (prev) rke2_1_xx;`-style aliasing.
  mkRke2 = minor: let
    rke2Versions = import ../pkgs/rke2/versions/${minor}.nix;
    rke2Builder =
      import
      (prev.path + "/pkgs/applications/networking/cluster/rke2/builder.nix")
      final.lib
      rke2Versions;
  in
    (final.callPackage rke2Builder {}).overrideAttrs (old: {
      # Remove only nixpkgs' tests attr: it indexes nixosTests.rke2 package
      # attrs that do not exist for these minors. Preserve the airgap image
      # passthru consumed by clanServices, and re-attach buildGoModule's
      # canonical overrideModAttrs slot so strictifying eval does not warn
      # "passthru.overrideModAttrs missing after overrideAttrs".
      passthru =
        removeAttrs old.passthru ["tests"]
        // {
          updateScript = null;
          overrideModAttrs = old.passthru.overrideModAttrs or (_: _: {});
        };
    });
  mkK3s = minor: let
    k3sBuilder =
      import
      (prev.path + "/pkgs/applications/networking/cluster/k3s/builder.nix")
      final.lib
      (import ../pkgs/k3s/versions/${minor}/versions.nix);
  in
    (final.callPackage k3sBuilder {}).overrideAttrs (old: {
      # nixpkgs' tests attr indexes nixosTests.k3s by nixpkgs' own minors.
      passthru =
        removeAttrs old.passthru ["tests"]
        // {
          updateScript = null;
          overrideModAttrs = old.passthru.overrideModAttrs or (_: _: {});
        };
    });
in {
  rke2_1_35 = mkRke2 "1_35";
  rke2_1_36 = mkRke2 "1_36";
  rke2_1_37 = mkRke2 "1_37";
  # Distro default: latest pinned minor.
  rke2 = final.rke2_1_37;

  # k3s rides nixpkgs' builder with the local tables in pkgs/k3s/versions/
  # (copied from nixpkgs master): nixos-unstable lags the upstream patch
  # releases, and D34 wants the latest patch on the day pkgs bumps.
  k3s_1_35 = mkK3s "1_35";
  k3s_1_36 = mkK3s "1_36";
  k3s_1_37 = mkK3s "1_37";
  k3s = final.k3s_1_37;

  # TopoLVM's lvmd for hosts that run it as a systemd service (the
  # TopoLVM profile here has no lvmd pod). Same version as the pinned
  # chart's app (pkgs/topolvm).
  lvmd = final.callPackage ../pkgs/lvmd/package.nix {};
}
