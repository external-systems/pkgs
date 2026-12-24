# The per-cluster facts of the hcloud-cloud-controller-manager manifest:
# render argument -> the sentinel the committed manifest holds in its
# place. lib.hcloud-ccm.render replaces them; values.nix writes them.
{
  # The pod range the route controller makes Hetzner network routes for
  # (`--cluster-cidr`): the cluster's IPv4 pod CIDR, inside the network's
  # range. Hetzner networks carry IPv4 only.
  clusterCIDR = "ORG_PKGS_PLACEHOLDER_CLUSTER_CIDR";
  # The Hetzner private network, by name or id (`HCLOUD_NETWORK`).
  network = "ORG_PKGS_PLACEHOLDER_NETWORK";
  # The API server as the node reaches it without the CNI
  # (`KUBERNETES_SERVICE_HOST`, `KUBERNETES_SERVICE_PORT`).
  apiServerHost = "ORG_PKGS_PLACEHOLDER_API_SERVER_HOST";
  apiServerPort = "ORG_PKGS_PLACEHOLDER_API_SERVER_PORT";
  # The Secret (the manifest's namespace, key `token`) with the Hetzner
  # Cloud API token.
  tokenSecretName = "ORG_PKGS_PLACEHOLDER_TOKEN_SECRET";
}
