# AWS EC2 for one stack: `infra.aws.enable = true;` with a `region`
# creates the infra.fleet machines of this stack with `provider =
# "aws"`, the network they need, and sets their facts, addresses,
# teardown checks and the `aws` CLI.
#   aws_vpc.main             one VPC with an Amazon IPv6 block, an
#                            internet gateway and one route table
#   aws_subnet.<zone>        dual-stack, one per availability zone in
#                            use (machine.location is the zone)
#   aws_security_group       `nodes` for every machine (ICMP, SSH from
#                            var.admin_cidrs, firewall.extraRules, the
#                            stack's publicPorts) and one per machine
#                            with publicPorts of its own
#   aws_key_pair.admin       the repo's infra.adminKeys file (else
#                            var.admin_ssh_public_key)
#   entries (floating)       ipv6: a /80 of the zone's subnet, set
#                            aside (aws_ec2_subnet_cidr_reservation) so
#                            floating-ip can assign it to the border
#                            that holds it; ipv4: an aws_eip. tofu
#                            never assigns either: floating-ip moves
#                            them at run time
#   aws_instance.<machine>   the official NixOS AMI of its
#                            architecture; `spot` machines run as
#                            one-time spot instances
# One lifecycle only (test stacks): addresses come and go with the
# instance. A machine without `ipv4` has no public IPv4. Every machine
# has a private address inside the VPC, the site's private network: the
# fact privateIpv4. AWS gives a machine single IPv6 addresses, not a
# prefix: its facts have no ipv6Prefix and no gateway6.
#
# Credentials (the stack's .env.schema): TF_VAR_aws_access_key_id and
# TF_VAR_aws_secret_access_key (the provider's own key: AWS_* belongs to
# the state backend), TF_VAR_admin_cidrs (and TF_VAR_admin_ssh_public_key
# in a repo without infra.adminKeys).
{
  config,
  lib,
  pkgs,
  stack,
  fleet,
  infra,
  ...
}: let
  inherit (lib) mkOption types;
  cfg = config.infra.aws;

  machines = lib.filterAttrs (_: m: m.provider == "aws") (infra.ofStack stack).machines;
  floating = lib.filterAttrs (_: e: e.provider == "aws" && e.kind == "floating") (infra.ofStack stack).entries;
  floating6 = lib.filterAttrs (_: e: e.family == "ipv6") floating;
  floating4 = lib.filterAttrs (_: e: e.family == "ipv4") floating;
  zones = lib.unique (lib.sort lib.lessThan (map (o: o.location) (lib.attrValues machines ++ lib.attrValues floating)));
  # An IPv6 entry is a /80 (what AWS delegates to a network interface)
  # from the top of its zone's /64, away from the addresses AWS hands
  # to instances.
  entryPrefix = lib.listToAttrs (lib.imap0 (i: name:
      lib.nameValuePair name "\${cidrsubnet(aws_subnet.${floating6.${name}.location}.ipv6_cidr_block, 16, ${toString (65280 + i)})}")
    (lib.attrNames floating6));
  archs = lib.unique (map (m: m.arch) (lib.attrValues machines));
  # AWS's names for the two architectures.
  awsArch = {
    x86_64 = "x86_64";
    aarch64 = "arm64";
  };

  publicPorts =
    fleet.stacks.${
      stack
    }.publicPorts or {
      tcp = [];
      udp = [];
    };
  tags = name: {
    Name = name;
    clan = fleet.meta.name;
    inherit stack;
  };

  ref = resource: attr: "\${${resource}.${attr}}";

  isV6 = lib.hasInfix ":";
  # An inline security group rule: in JSON every field must be there.
  rule = protocol: port: v4: v6: description: let
    # "80", "a-b", or "-1" (every ICMP type).
    range =
      if lib.hasPrefix "-" port
      then [port]
      else lib.splitString "-" port;
  in {
    inherit protocol description;
    from_port = lib.toInt (lib.head range);
    to_port = lib.toInt (lib.last range);
    cidr_blocks = v4;
    ipv6_cidr_blocks = v6;
    prefix_list_ids = [];
    security_groups = [];
    self = false;
  };
  toEveryone = protocol: port: rule protocol port ["0.0.0.0/0"] ["::/0"];

  publicRules = ports:
    map (port: toEveryone "tcp" port "public TCP") ports.tcp
    ++ map (port: toEveryone "udp" port "public UDP") ports.udp;

  withOwnPorts = lib.filterAttrs (_: m: m.publicPorts.tcp != [] || m.publicPorts.udp != []) machines;

  group = name: ingress: {
    name = "${fleet.meta.name}-${name}";
    description = "${fleet.meta.name} ${name}, managed by tofu";
    vpc_id = ref "aws_vpc.main" "id";
    inherit ingress;
    tags = tags "${fleet.meta.name}-${name}";
  };

  # The provider's key, never the state backend's AWS_* (stack.nix).
  aws = "${pkgs.coreutils}/bin/env AWS_ACCESS_KEY_ID=\"$TF_VAR_aws_access_key_id\" AWS_SECRET_ACCESS_KEY=\"$TF_VAR_aws_secret_access_key\" AWS_DEFAULT_REGION=${lib.escapeShellArg cfg.region} AWS_PAGER= ${pkgs.awscli2}/bin/aws";
  left = what: query: extra: "${aws} ec2 describe-${what} --filters Name=tag:stack,Values=${stack} ${extra} --query '${query}' --output text";
in {
  options.infra.aws = {
    enable = lib.mkEnableOption "AWS EC2 instances and their network for this stack's infra.fleet machines";

    region = mkOption {
      type = types.str;
      example = "eu-west-3";
      description = "The region of the stack. Each machine's `location` is one of its availability zones.";
    };

    vpcCidr = mkOption {
      type = types.str;
      default = "172.21.0.0/16";
      description = "The VPC's private IPv4 block, the site's private network; each zone in use gets a /24 of it, and each machine's address in it is the fact privateIpv4. Outside 10.0.0.0/8 (the clusters' own ranges).";
    };

    ami = {
      owner = mkOption {
        type = types.str;
        default = "427812963091";
        description = "The AWS account that publishes the official NixOS AMIs (https://nixos.github.io/amis/).";
      };
      release = mkOption {
        type = types.str;
        default = "26.11";
        description = "NixOS release of the AMI new instances boot (the newest `nixos/<release>*` image of the machine's architecture). Changes are no drift (ignore_changes): a running instance keeps its disk.";
      };
    };

    rootVolumeGb = mkOption {
      type = types.ints.positive;
      default = 20;
      description = "Size of each instance's root volume (gp3).";
    };

    cpuCredits = mkOption {
      type = types.enum ["standard" "unlimited"];
      default = "standard";
      description = "Burst mode of t-family instances. standard never bills extra credits; AWS defaults t3 and t4g to unlimited.";
    };

    firewall.extraRules = mkOption {
      default = [];
      description = "Inbound rules every machine of the stack gets, after ICMP and SSH and before the publicPorts (e.g. WireGuard ranges).";
      type = types.listOf (types.submodule {
        options = {
          protocol = mkOption {
            type = types.enum ["tcp" "udp"];
            description = "Protocol.";
          };
          port = mkOption {
            type = types.str;
            example = "10000-29999";
            description = "Port or `a-b` range.";
          };
          sourceIps = mkOption {
            type = types.listOf types.str;
            default = ["0.0.0.0/0" "::/0"];
            description = "Source CIDRs (default: everyone).";
          };
          description = mkOption {
            type = types.str;
            description = "Shown in the AWS console.";
          };
        };
      });
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = fleet != null;
        message = "stack ${stack}: infra.aws needs infra.fleet (its meta.name and machines)";
      }
      {
        assertion = lib.all (m: m.addressStack == null) (lib.attrValues machines);
        message = "stack ${stack}: infra.aws has one lifecycle only; its machines cannot set addressStack yet";
      }
      {
        # The teardown checks and the names find objects by these tags.
        assertion = lib.all (m: !lib.any (label: lib.elem label ["Name" "clan" "stack"]) (lib.attrNames m.labels)) (lib.attrValues machines);
        message = "stack ${stack}: a machine's labels cannot set the tags Name, clan or stack (infra.aws sets them)";
      }
    ];

    terraform.required_providers.aws = {
      source = "hashicorp/aws";
      version = "~> 6.0";
    };

    provider.aws = {
      inherit (cfg) region;
      access_key = "\${var.aws_access_key_id}";
      secret_key = "\${var.aws_secret_access_key}";
    };

    variable = {
      aws_access_key_id = {
        type = "string";
        sensitive = true;
        description = "Key id of the stack's own IAM user (TF_VAR_aws_access_key_id).";
      };
      aws_secret_access_key = {
        type = "string";
        sensitive = true;
        description = "Secret key of the stack's own IAM user (TF_VAR_aws_secret_access_key).";
      };
    };

    data.aws_ami = lib.listToAttrs (map (arch:
        lib.nameValuePair "nixos-${arch}" {
          owners = [cfg.ami.owner];
          most_recent = true;
          filter = [
            {
              name = "name";
              values = ["nixos/${cfg.ami.release}*"];
            }
            {
              name = "architecture";
              values = [awsArch.${arch}];
            }
          ];
        })
      archs);

    resource = {
      aws_vpc.main = {
        cidr_block = cfg.vpcCidr;
        assign_generated_ipv6_cidr_block = true;
        enable_dns_support = true;
        enable_dns_hostnames = true;
        tags = tags "${fleet.meta.name}-${stack}";
      };

      aws_internet_gateway.main = {
        vpc_id = ref "aws_vpc.main" "id";
        tags = tags "${fleet.meta.name}-${stack}";
      };

      aws_route_table.main = {
        vpc_id = ref "aws_vpc.main" "id";
        tags = tags "${fleet.meta.name}-${stack}";
      };

      aws_route = {
        ipv4 = {
          route_table_id = ref "aws_route_table.main" "id";
          destination_cidr_block = "0.0.0.0/0";
          gateway_id = ref "aws_internet_gateway.main" "id";
        };
        ipv6 = {
          route_table_id = ref "aws_route_table.main" "id";
          destination_ipv6_cidr_block = "::/0";
          gateway_id = ref "aws_internet_gateway.main" "id";
        };
      };

      aws_subnet = lib.listToAttrs (lib.imap0 (i: zone:
          lib.nameValuePair zone {
            vpc_id = ref "aws_vpc.main" "id";
            availability_zone = zone;
            cidr_block = "\${cidrsubnet(aws_vpc.main.cidr_block, 8, ${toString i})}";
            ipv6_cidr_block = "\${cidrsubnet(aws_vpc.main.ipv6_cidr_block, 8, ${toString i})}";
            assign_ipv6_address_on_creation = true;
            tags = tags "${fleet.meta.name}-${stack}-${zone}";
          })
        zones);

      aws_route_table_association = lib.genAttrs zones (zone: {
        subnet_id = ref "aws_subnet.${zone}" "id";
        route_table_id = ref "aws_route_table.main" "id";
      });

      aws_security_group =
        {
          nodes =
            group "${stack}-nodes" (
              [
                (rule "icmp" "-1" ["0.0.0.0/0"] [] "ICMP (PMTU)")
                (rule "icmpv6" "-1" [] ["::/0"] "ICMPv6 (NDP, PMTU)")
                (rule "tcp" "22" "\${local.admin_cidrs_v4}" "\${local.admin_cidrs_v6}" "SSH from the admins")
              ]
              ++ map (r: rule r.protocol r.port (lib.filter (c: !isV6 c) r.sourceIps) (lib.filter isV6 r.sourceIps) r.description) cfg.firewall.extraRules
              ++ publicRules publicPorts
            )
            // {
              egress = [(rule "-1" "0" ["0.0.0.0/0"] ["::/0"] "everything out")];
            };
        }
        // lib.mapAttrs (name: m: group name (publicRules m.publicPorts)) withOwnPorts;

      aws_ec2_subnet_cidr_reservation =
        lib.mapAttrs (name: e: {
          subnet_id = ref "aws_subnet.${e.location}" "id";
          cidr_block = entryPrefix.${name};
          # prefix: AWS keeps the range for prefixes assigned to network
          # interfaces and gives no instance an address from it.
          reservation_type = "prefix";
          description = "${fleet.meta.name} entry ${name}, moved by floating-ip";
        })
        floating6;

      aws_eip =
        lib.mapAttrs (name: _: {
          domain = "vpc";
          tags = tags name;
          # floating-ip associates it at run time; tofu never does.
          lifecycle.ignore_changes = ["instance" "network_interface" "associate_with_private_ip"];
        })
        floating4;

      aws_key_pair.admin = {
        key_name = "${fleet.meta.name}-${stack}-admin";
        public_key = "\${local.admin_ssh_public_key}";
        tags = tags "${fleet.meta.name}-${stack}-admin";
      };

      aws_instance =
        lib.mapAttrs (name: m:
          {
            ami = ref "data.aws_ami.nixos-${m.arch}" "id";
            instance_type = m.type;
            subnet_id = ref "aws_subnet.${m.location}" "id";
            key_name = ref "aws_key_pair.admin" "key_name";
            vpc_security_group_ids =
              [(ref "aws_security_group.nodes" "id")]
              ++ lib.optional (withOwnPorts ? ${name}) (ref "aws_security_group.${name}" "id");
            associate_public_ip_address = m.ipv4;
            # AWS drops packets an instance forwards unless told not to.
            source_dest_check = !m.forwards;
            ipv6_address_count = 1;
            root_block_device = {
              volume_size = cfg.rootVolumeGb;
              volume_type = "gp3";
              tags = tags name;
            };
            # IMDSv2 only: a request forged through a service cannot
            # read the metadata. Also on its IPv6 address (fd00:ec2::254),
            # which is off unless asked for.
            metadata_options = {
              http_tokens = "required";
              http_protocol_ipv6 = "enabled";
            };
            tags = tags name // m.labels;
            # The routes must be there before the first boot fetches
            # the SSH key and the machine is called up.
            depends_on = ["aws_route.ipv4" "aws_route.ipv6"];
            lifecycle.ignore_changes = ["ami" "user_data" "key_name"];
          }
          // lib.optionalAttrs m.spot {
            instance_market_options = {
              market_type = "spot";
              spot_options = {
                spot_instance_type = "one-time";
                instance_interruption_behavior = "terminate";
              };
            };
          }
          // lib.optionalAttrs (lib.hasPrefix "t" m.type) {
            credit_specification.cpu_credits = cfg.cpuCredits;
          })
        machines;
    };

    infra = {
      admin.enable = true;

      addresses =
        lib.mapAttrs (name: m: {
          ipv4 =
            if m.ipv4
            then ref "aws_instance.${name}" "public_ip"
            else null;
          ipv6 = "\${aws_instance.${name}.ipv6_addresses[0]}";
        })
        machines;

      facts = {
        machines =
          lib.mapAttrs (name: m: {
            provider = "aws";
            inherit (m) location;
            inherit (config.infra.addresses.${name}) ipv4 ipv6;
            privateIpv4 = ref "aws_instance.${name}" "private_ip";
          })
          machines;

        entries =
          lib.mapAttrs (name: e: {
            inherit (e) kind;
            provider = "aws";
            prefix =
              if e.family == "ipv6"
              then entryPrefix.${name}
              else "${ref "aws_eip.${name}" "public_ip"}/32";
            holder = null;
          })
          floating;
      };

      # Every object above carries the tag stack=<stack>.
      teardownChecks = {
        instance = left "instances" "Reservations[].Instances[].InstanceId" "Name=instance-state-name,Values=pending,running,stopping,stopped";
        vpc = left "vpcs" "Vpcs[].VpcId" "";
        subnet = left "subnets" "Subnets[].SubnetId" "";
        security-group = left "security-groups" "SecurityGroups[].GroupId" "";
        internet-gateway = left "internet-gateways" "InternetGateways[].InternetGatewayId" "";
        key-pair = left "key-pairs" "KeyPairs[].KeyName" "";
        address = left "addresses" "Addresses[].AllocationId" "";
        volume = left "volumes" "Volumes[].VolumeId" "";
      };

      cli.aws = aws;
      claimed = {
        machines = lib.attrNames machines;
        # One lifecycle: a machine's addresses are its instance's.
        addressed = lib.attrNames machines;
        entries = lib.attrNames floating;
      };
    };
  };
}
