# hcloud-cloud-controller-manager component: the pinned chart with the
# node, node-lifecycle and route controllers on Hetzner private networks
# (pkgs/hcloud-ccm/values.nix) as a committed manifest, plus its airgap
# image. The per-cluster facts are placeholders: lib.hcloud-ccm.render.
import ./_chart-component.nix {
  name = "hcloud-ccm";
  releaseName = "hcloud-cloud-controller-manager";
  namespace = "kube-system";
  placeholders = import ../../pkgs/hcloud-ccm/placeholders.nix;
  renderDefaults = {
    # Upstream's Secret name; the CSI driver's default too.
    tokenSecretName = "hcloud";
    apiServerPort = 6443;
  };
  # Documentation ranges and names only.
  renderExample = {
    clusterCIDR = "10.244.0.0/16";
    network = "example-network";
    apiServerHost = "192.0.2.10";
  };
  # The flags clanServices builds on: exactly these controllers (an
  # allow-list, so no Service controller and none upstream adds later),
  # no load balancers, routes and host network on.
  contract = {
    lines = [
      "--controllers=cloud-node-controller,cloud-node-lifecycle-controller,node-route-controller"
      "--allocate-node-cidrs=true"
      "hostNetwork: true"
    ];
    once = ["--controllers" "HCLOUD_LOAD_BALANCERS_ENABLED" "HCLOUD_NETWORK_ROUTES_ENABLED"];
  };
  extraLib = {
    # The controllers the manifest starts, by their upstream names.
    controllers = ["cloud-node-controller" "cloud-node-lifecycle-controller" "node-route-controller"];
    # The key of the token in the Secret `tokenSecretName`.
    tokenSecretKey = "token";
    # The node port the controller serves metrics on (host network).
    metricsPort = 8233;
    # The object and container a consumer patches for anything else
    # (more env such as HCLOUD_INSTANCES_ADDRESS_FAMILY, replicas).
    workload = {
      kind = "Deployment";
      name = "hcloud-cloud-controller-manager";
      container = "hcloud-cloud-controller-manager";
    };
  };
}
