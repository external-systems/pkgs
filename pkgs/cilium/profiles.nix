# The Cilium profiles pkgs ships. A profile is a set of chart values;
# every profile is rendered for every release (versions.nix) into a
# committed manifest, and a cluster runs exactly one of them.
#
#   fabric  values.nix as it is: the routed fabric. Pods and LoadBalancer
#           addresses are announced to a node-local FRR, multi-pool IPAM,
#           no host firewall. The default: every accessor without a
#           profile in its name means this one.
#   native  A native site: the nodes of a site reach each other without a
#           tunnel and without a fabric, and something outside Cilium's
#           BGP carries the pod blocks (direct node routes on one L2, or
#           the provider's routes).
#
# `native` is `fabric` with the values below on top, so a value that is
# not named here is the same in both. Only what is the same for every
# native site is a value here. What differs between sites is a key the
# consumer sets on the rendered ConfigMap, like the cluster name
# (documentation/docs/cilium.md lists them).
{lib}: let
  fabric = import ./values.nix;
in {
  inherit fabric;

  native = lib.recursiveUpdate fabric {
    # Kubernetes IPAM: a node's pod blocks are the `spec.podCIDRs` of its
    # Node object, whoever writes them (the allocator, or the node
    # itself). Cilium's operator hands out nothing for pods. LoadBalancer
    # pools are LB-IPAM, another feature, and stay.
    ipam.mode = "kubernetes";
    # Both families, always: the agent waits until its Node has an IPv4
    # and an IPv6 block and takes exactly those. Without the pair it
    # would start with a block it made up for a missing family.
    k8s = {
      requireIPv4PodCIDR = true;
      requireIPv6PodCIDR = true;
    };

    # Host policies (CiliumClusterwideNetworkPolicy with a nodeSelector)
    # are enforced on the `devices` links. With no host policy on a node
    # everything is allowed, so this alone changes no verdict: the
    # consumer supplies the policies.
    hostFirewall.enabled = true;
    # Stated, so the rendered ConfigMap says it and a consumer can check
    # it: no agent-wide audit mode. That switch stops the enforcement of
    # EVERY policy on the node, pods included, not only the host's. An
    # audit phase for host policies is the consumer's, per host endpoint
    # (documentation/docs/cilium.md, "Auditing host policies").
    policyAuditMode = false;
  };
}
