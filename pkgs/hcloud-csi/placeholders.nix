# The per-cluster fact of the hcloud-csi-driver manifest: render argument
# -> the sentinel the committed manifest holds in its place.
# lib.hcloud-csi.render replaces it; values.nix writes it.
{
  # The Secret (the manifest's namespace, key `token`) with the Hetzner
  # Cloud API token; the cloud controller manager reads the same one.
  tokenSecretName = "ORG_PKGS_PLACEHOLDER_TOKEN_SECRET";
}
