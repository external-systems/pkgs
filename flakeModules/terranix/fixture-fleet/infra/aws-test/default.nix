# The fixture fleet's AWS machines.
_: {
  infra = {
    aws = {
      enable = true;
      region = "eu-west-3";
      firewall.extraRules = [
        {
          protocol = "udp";
          port = "10000-29999";
          description = "WireGuard";
        }
      ];
    };
    dns.cloudflare.enable = true;
  };
}
