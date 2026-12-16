# Canonical fleet-uniform Cilium profile (SPEC §5.4, D1, D26): the single
# source of every static value. Rendered into manifests/cilium/<version>.yaml
# at update time; consumers merge only per-cluster facts on top — cluster
# name/id, k8sServiceHost/Port, devices, direct routing device, NodePort
# addresses, MTU, native-routing CIDRs, operator replicas, the mesh size,
# CiliumPodIPPool CIDRs and clustermesh peers.
{
  kubeProxyReplacement = true;

  routingMode = "native";
  autoDirectNodeRoutes = false;
  extraConfig = {
    # Cilium's datapath rules (iptables-nft: nftables tables in the
    # kernel, no legacy x_tables). Cilium 1.20 does not start without them
    # under kube-proxy replacement or BPF masquerade, and the L7 proxy
    # needs their TPROXY rules: netkit refuses BPF TPROXY, so this is the
    # only L7 path. A string: extraConfig goes into the cilium-config
    # ConfigMap as written, and ConfigMap data holds strings only (a
    # boolean renders `true` unquoted, which `kubectl apply` refuses).
    install-iptables-rules = "true";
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

  # Every LoadBalancer address comes from an LB-IPAM pool: no Node IPAM (a
  # Service on a node address takes the node's own ports past its
  # firewall). A Service that names no pool gets no address.
  defaultLBServiceIPAM = "lbipam";
  nodeIPAM.enabled = false;
  # The BGP v2 control plane: explicit pools allocate under the BGP class
  # and the consumer renders the BGP resources.
  bgpControlPlane.enabled = true;

  # Dual-stack inside, always (invariant 2).
  ipv4.enabled = true;
  ipv6.enabled = true;
  enableIPv4Masquerade = true;
  enableIPv6Masquerade = true;

  # The connection-tracking clock: jiffies when the kernel's BPF offers
  # them (the CT map needs no nanoseconds; cheaper per packet). Set at
  # cluster creation only: a switch on a running node reads the old
  # ktime stamps as jiffies (Cilium tuning guide).
  bpfClockProbe = true;

  bpf = {
    masquerade = true;
    # Per-CPU pools for the CT and NAT maps: no shared LRU lock under a
    # flood of new connections (an edge backend tracks every client
    # connection). The maps are sized from 1 % of the node's memory (about
    # 330 MiB on 32 GiB; Cilium's minimum sizes on small nodes); the
    # chart's 0.25 % would leave each CPU's pool small. Upstream supports
    # the per-CPU pools only with dynamic sizing. Set at cluster creation:
    # switching recreates the maps.
    distributedLRU.enabled = true;
    mapDynamicSizeRatio = 0.01;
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
    # A Service's `loadBalancerSourceRanges` guard every front of it, its
    # NodePort included (Cilium's default guards the LoadBalancer address
    # only). The chart value, not extraConfig: the ConfigMap holds the key
    # once.
    lbSourceRangeAllTypes = true;
  };

  # CPU and memory requests (no CPU limits): a container without a request
  # gets the smallest CPU weight, and on a busy node the agent then misses
  # its BGP keepalives to FRR (3 s, hold 9 s) and the node's routes leave
  # the fabric. The agent also runs as system-node-critical (the chart's
  # default, read back by the consumer). Sizes from the upstream examples
  # and the probe runs.
  resources.requests = {
    cpu = "100m";
    memory = "512Mi";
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

  operator = {
    replicas = 1;
    # Metrics on 9963 (see `prometheus` below).
    prometheus.enabled = true;
    resources.requests = {
      cpu = "50m";
      memory = "128Mi";
    };
  };

  # The agent rolls one node at a time: the datapath forwards while an
  # agent restarts, and a second node down at once would cost capacity.
  updateStrategy = {
    type = "RollingUpdate";
    rollingUpdate.maxUnavailable = 1;
  };

  # The L7 proxy stays on (HTTP and DNS policy rules, L7 visibility):
  # Envoy runs as its own DaemonSet (`external-envoy-proxy`). North-south
  # L7 is never Cilium's (D1). One node at a time, a pod counts as ready
  # after 10 s, and Envoy gets time to drain on stop (chart default 1 s).
  # Measured RSS about 50 MB: a memory limit, no CPU limit.
  envoy = {
    updateStrategy = {
      type = "RollingUpdate";
      rollingUpdate.maxUnavailable = 1;
    };
    minReadySeconds = 10;
    terminationGracePeriodSeconds = 15;
    resources = {
      requests = {
        cpu = "50m";
        memory = "64Mi";
      };
      limits.memory = "512Mi";
    };
  };

  # The DNS proxy (DNS policy rules) on a fixed port, not one the OS picks
  # at each start: a listener the node firewall and the docs can name.
  dnsProxy.proxyPort = 10094;

  # D1: no north-south L7 in Cilium, permanently. Gateway API and Ingress
  # belong to Envoy Gateway (day 2); no CiliumEnvoyConfig.
  gatewayAPI.enabled = false;
  ingressController.enabled = false;
  envoyConfig.enabled = false;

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

  loadBalancer = {
    algorithm = "maglev";
    # No XDP acceleration, stated so the chart's default never decides it
    # (clanServices D99, probe 2026-12-07). With WireGuard links in
    # `devices`, `native` makes every agent fatal (WireGuard has no driver
    # XDP); `best-effort` translates a ClusterIP at the driver, ahead of
    # the consumer's tcx destination guard, and redirects a remote
    # backend's packet into WireGuard, where it is dropped. A Service with
    # `externalTrafficPolicy: Local` is handed to tc anyway.
    acceleration = "disabled";
    # D1: no L7 Service load balancing through Envoy.
    l7.backend = "disabled";
  };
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
    apiserver = {
      tls.auto.enabled = false;
      resources.requests = {
        cpu = "50m";
        memory = "64Mi";
      };
      etcd.resources.requests = {
        cpu = "50m";
        memory = "64Mi";
      };
      kvstoremesh.resources.requests = {
        cpu = "25m";
        memory = "64Mi";
      };
    };
  };

  # Hubble, Relay and UI: always on (owner, 2026-12-06). No chart-made
  # certificates: the consumer supplies the Secrets `hubble-server-certs`
  # (the agent's server certificate, SAN `*.<cluster>.hubble-grpc.cilium.io`)
  # and `hubble-relay-client-certs`, so a render stays deterministic and no
  # key is committed. The agent serves the peer service on 4244 and
  # metrics on 9965; the node firewall decides who reaches them. The UI
  # has no auth: it stays a ClusterIP Service.
  #
  # Relay serves the flows of the whole mesh, so it serves TLS and asks
  # every client for a certificate of the Hubble CA (mutual TLS): a pod
  # without one reads nothing. The consumer supplies the Secrets
  # `hubble-relay-server-certs` (SAN `*.hubble-relay.cilium.io`) and
  # `hubble-ui-client-certs` (the UI's client certificate); each holds
  # `ca.crt`, the Hubble CA.
  hubble = {
    enabled = true;
    tls = {
      enabled = true;
      auto.enabled = false;
      server.existingSecret = "hubble-server-certs";
    };
    # Workload labels only, no IP labels: cardinality stays bounded
    # (probe 2026-12-06: 277 series against 370 with IP labels).
    metrics = {
      enableOpenMetrics = true;
      enabled = [
        "dns"
        "drop"
        "tcp"
        "flow"
        "icmp"
        "httpV2:exemplars=true;labelsContext=source_namespace,source_workload,destination_namespace,destination_workload,traffic_direction"
      ];
    };
    # Flows keep no credentials: no URL query, no user info, no
    # Authorization or Cookie header.
    redact = {
      enabled = true;
      http = {
        urlQuery = true;
        userInfo = true;
        headers.deny = [
          "Authorization"
          "Cookie"
        ];
      };
    };
    relay = {
      enabled = true;
      replicas = 1;
      tls = {
        client.existingSecret = "hubble-relay-client-certs";
        server = {
          enabled = true;
          mtls = true;
          existingSecret = "hubble-relay-server-certs";
        };
      };
      resources.requests = {
        cpu = "50m";
        memory = "64Mi";
      };
    };
    ui = {
      enabled = true;
      replicas = 1;
      tls.client.existingSecret = "hubble-ui-client-certs";
      backend.resources.requests = {
        cpu = "10m";
        memory = "32Mi";
      };
      frontend.resources.requests = {
        cpu = "10m";
        memory = "32Mi";
      };
    };
  };

  # Metrics on (owner, 2026-12-03): the agent (9962), the operator (9963)
  # and Envoy (9964) serve Prometheus metrics on the node's own address.
  # No ServiceMonitor is rendered, so no Prometheus Operator CRD is needed:
  # a scraper finds the ports through the prometheus.io annotations or a
  # static list. The node firewall decides who reaches them.
  prometheus.enabled = true;
}
