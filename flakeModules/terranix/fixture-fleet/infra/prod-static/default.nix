# One protected production stack: servers that keep their own primary
# IPs, a spread placement group, the private network, a named firewall
# and a storage box.
_: {
  infra.hcloud = {
    enable = true;
    orgImage = true;
    placementGroup.enable = true;
    deleteProtection.enable = true;
    privateNetwork = {
      enable = true;
      range = "172.22.0.0/16";
    };
  };
}
