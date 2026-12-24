# The hcloud-cloud-controller-manager profile (owner, 2026-12-23): the
# node, node-lifecycle and route controllers with Hetzner private
# networks; no load balancers. Rendered into
# manifests/hcloud-ccm/<version>.yaml; keys checked against chart 1.39.3.
#
# Per-cluster facts are sentinels (placeholders.nix), replaced by
# lib.hcloud-ccm.render: the chart writes them into args and env, and no
# default would be right for two clusters.
{
  images,
  placeholders,
  ...
}: {
  image = {
    repository = images.controller.repo;
    tag = images.controller.pinnedTag;
  };

  # Private networks on: the node controller reports each node's address
  # in the network as its InternalIP, and the route controller keeps one
  # route per node's pod CIDR in the network (the CNI routes natively).
  # The chart then also sets `hostNetwork: true`, `--allocate-node-cidrs`
  # and `--cluster-cidr`.
  networking = {
    enabled = true;
    inherit (placeholders) clusterCIDR;
    # A plain value, not the chart's Secret key: the network name is no
    # secret. null drops the chart's `valueFrom` (helm merges maps).
    network = {
      value = placeholders.network;
      valueFrom = null;
    };
  };

  # The chart's own args (cloud-provider, route reconciliation on node
  # events, no webhook port) stay. The controllers are an allow-list of
  # exactly the three decided ones, by their k8s.io/cloud-provider v0.37
  # names (names/controller_names.go; hccm 1.39.3 builds on v0.37.2): no
  # `*`, so a controller upstream adds later never starts by itself, and
  # service-lb-controller is not in it. checks.hcloud-ccm-contract-*
  # pins the rendered flag.
  args.controllers = "cloud-node-controller,cloud-node-lifecycle-controller,node-route-controller";

  env = {
    HCLOUD_TOKEN.valueFrom.secretKeyRef = {
      name = placeholders.tokenSecretName;
      key = "token";
    };
    # No Hetzner Robot servers.
    ROBOT_USER = null;
    ROBOT_PASSWORD = null;
    # The Service controller is off twice: not in `controllers`, and the
    # provider reports no load balancer support. A Service of type
    # LoadBalancer never creates a Hetzner Load Balancer.
    HCLOUD_LOAD_BALANCERS_ENABLED.value = "false";
    # Stated so upstream's default never decides it.
    HCLOUD_NETWORK_ROUTES_ENABLED.value = "true";
    # The pod runs on the host network before the CNI does (a node is
    # tainted `uninitialized` until this controller has seen it, and the
    # CNI waits for that): the in-cluster Service address does not answer
    # yet, so the API server is named.
    KUBERNETES_SERVICE_HOST.value = placeholders.apiServerHost;
    KUBERNETES_SERVICE_PORT.value = placeholders.apiServerPort;
  };

  # Every taint: it starts on a node that is not ready, not initialised
  # and has no network yet, and it is what initialises the others.
  additionalTolerations = [{operator = "Exists";}];

  # One replica, so no leader election (the chart's `--leader-elect=false`).
  replicaCount = 1;

  # Metrics on the node's port 8233 (host network); no PodMonitor, so no
  # Prometheus Operator CRD is needed. The node firewall decides who
  # reaches it.
  monitoring = {
    enabled = true;
    podMonitor.enabled = false;
  };

  robot.enabled = false;
}
