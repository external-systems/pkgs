# Canonical fleet-uniform Cilium profile (SPEC §5.4, D1, D26). Rendered into
# manifests/cilium/<chartVersion>.yaml at update time; consumers merge
# per-cluster variation on top via kubenix module merging — cluster name/id,
# k8sServiceHost/Port, devices, MTU, nodeIPAM, CiliumPodIPPool CIDRs, and
# clustermesh peers are all layer-2 and deliberately absent here.
{
  kubeProxyReplacement = true;

  routingMode = "native";
  autoDirectNodeRoutes = false;
  extraConfig = {
    install-iptables-rules = false;
    # Policies from files on the node (disk-based policies): the agent
    # loads every CiliumNetworkPolicy and CiliumClusterwideNetworkPolicy
    # in this directory and watches it. A guard kept there holds with no
    # API object, so nobody deletes it through the API. The consumer owns
    # the directory (lib.cilium.staticPolicyPath) on EVERY node.
    static-cnp-path = "/var/lib/clan-cnp";
  };
  # The host directory, read-only. Type `Directory`: on a node without it
  # the agent pod does not start, so a node never runs pods without its
  # policy files (closed, not open). Files must be real files there, not
  # links out of the directory: the agent sees this mount only.
  extraVolumes = [
    {
      name = "static-cnp";
      hostPath = {
        path = "/var/lib/clan-cnp";
        type = "Directory";
      };
    }
  ];
  extraVolumeMounts = [
    {
      name = "static-cnp";
      mountPath = "/var/lib/clan-cnp";
      readOnly = true;
    }
  ];
  ipv4NativeRoutingCIDR = "10.0.0.0/8";
  ipv6NativeRoutingCIDR = "fd10::/16";

  ipam.mode = "multi-pool";

  # Dual-stack inside, always (invariant 2).
  ipv4.enabled = true;
  ipv6.enabled = true;
  enableIPv4Masquerade = true;
  enableIPv6Masquerade = true;

  bpf = {
    masquerade = true;
    # BPF TPROXY does not work with netkit: the L7 proxy (Envoy) uses the
    # iptables TPROXY path instead.
    tproxy = false;
    # BPF host routing, stated so the chart's default never decides it:
    # forwarded packets skip the host stack (no iptables, no conntrack)
    # between the device and the pod.
    hostLegacyRouting = false;
    # netkit pod devices instead of veth: the pod's traffic enters BPF
    # without a hop through the host's backlog queue. Needs kernel >= 6.7.
    datapathMode = "netkit";
    # A ClusterIP answers a sender from outside the cluster that has a
    # route to the Service range (a fabric admin). Who may send is the
    # consumer's firewall and route policy, not this switch.
    lbExternalClusterIP = true;
  };

  # The BPF ip-masq-agent: pods keep their own address toward the ranges
  # of ConfigMap kube-system/ip-masq-agent (key `config`,
  # `nonMasqueradeCIDRs`), and are masqueraded toward everything else.
  # The chart mounts that ConfigMap at /etc/config (optional); the agent
  # exits when the option is on without the mount. No `config` here: the
  # ranges are per cluster, so the consumer renders the ConfigMap.
  ipMasqAgent.enabled = true;

  cni = {
    chainingMode = "none";
    exclusive = true;
  };

  operator.replicas = 1;

  # D1: Cilium is networking-only, permanently.
  gatewayAPI.enabled = false;
  ingressController.enabled = false;

  # Socket LB, stated: kube-proxy replacement turns it on anyway, so the
  # rendered `bpf-lb-sock` says what the agent runs. A pod's connect() to a
  # Service picks the backend at the socket, before any packet exists.
  socketLB.enabled = true;

  # The bandwidth manager (EDT pacing, `kubernetes.io/egress-bandwidth`)
  # and BBR congestion control for pods. BBR needs kernel >= 5.18 (the
  # skb timestamps survive the netns switch).
  bandwidthManager = {
    enabled = true;
    bbr = true;
  };

  loadBalancer.algorithm = "maglev";
  pmtuDiscovery.enabled = true;

  # §5.5: every eligible cluster runs clustermesh-apiserver from first boot;
  # maxConnectedClusters is a fleet-uniform invariant (D26). Peers and the
  # per-cluster name/id are layer-2.
  clustermesh = {
    useAPIServer = true;
    # Chart-validated choices are 255 (upstream default) or 511.
    maxConnectedClusters = 511;
    # The consumer supplies the four clustermesh-apiserver-*-cert Secrets
    # from its own PKI (clanServices: clan vars). With auto generation off
    # the chart renders no CA, no keys and no Secrets, so a render is
    # deterministic and no private key is committed.
    apiserver.tls.auto.enabled = false;
  };

  # D1: networking only, so Hubble is off. With Hubble on, the chart either
  # generates its CA and server keys (non-deterministic, committed keys) or
  # demands certs as values. Enable it day-2 with its own certificate owner.
  hubble.enabled = false;

  # Metrics on (owner, 2026-12-03): the agent (9962), the operator (9963)
  # and Envoy (9964) serve Prometheus metrics on the node's own address.
  # No ServiceMonitor is rendered, so no Prometheus Operator CRD is needed:
  # a scraper finds the ports through the prometheus.io annotations or a
  # static list. The node firewall decides who reaches them.
  prometheus.enabled = true;
  operator.prometheus.enabled = true;
}
