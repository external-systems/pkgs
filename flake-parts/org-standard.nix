# pkgs dogfoods the org standard it exports: treefmt, docs and slides,
# VM tests, lock-sync and their checks. By path, not
# self.flakeModules.default: reading self here would recurse.
{inputs, ...}: {
  imports = [
    (import ../flakeModules/dev.nix {orgInputs = inputs;})
    ../documentation/flake-module.nix
  ];

  # pkgs owns the vm-test runner: test it with stub tests (no VM).
  vmTests.runnerSelfTest.enable = true;

  # flakeModules.python's builder on a one-CLI fixture workspace: the
  # shipped set stamps the commit count into the store name and the wheel
  # metadata; the check set keeps the pyproject version.
  perSystem = {
    lib,
    pkgs,
    ...
  }: let
    ws = inputs.self.lib.python.mkWorkspace {
      inherit pkgs;
      root = ../flakeModules/python/fixture;
      revCount = 7;
    };
    # flakeModules.terranix's builder on a one-resource fixture stack.
    mkFixture = name: module: test: teardownChecks:
      inputs.self.lib.terranix.mkStack {
        inherit pkgs name module test teardownChecks;
        # Only the test stack has an environment.
        environment =
          if test
          then "test"
          else null;
        state = {
          backend = "s3";
          bucket = "fixture-tfstate";
          region = "eu-central-1";
          prefix = "fixture-repo";
          endpoint = null;
          encryption = true;
        };
        envSchemaDir = "infra";
      };
    stack = mkFixture "fixture" ../flakeModules/terranix/fixture false {};
    # The same module as a test stack: the branch lock, up/down, and
    # teardown checks (one finds nothing, one finds a leftover).
    testStack = mkFixture "fixture-test" ../flakeModules/terranix/fixture true {
      clean = "true";
      leftover = "echo a-server";
    };
    # The AWS provider must not fall back to the state backend's
    # AWS_ACCESS_KEY_ID: a stack that leaves it keyless fails to evaluate.
    awsStack = provider:
      (mkFixture "aws" {
          terraform.required_providers.aws.source = "hashicorp/aws";
          inherit provider;
        }
        false {}).configuration.drvPath;
    # The fleet path: schema (with a repo field), join, provider modules.
    fixtureFleet = ../flakeModules/terranix/fixture-fleet;
    tl = inputs.self.lib.terranix;
    fleet =
      (lib.evalModules {
        modules = [
          tl.fleetSchema
          {
            # How a repo adds a field and turns it into a label.
            options.machines = lib.mkOption {
              type = lib.types.attrsOf (lib.types.submodule ({config, ...}: {
                options.role = lib.mkOption {type = lib.types.str;};
                config.labels.role = config.role;
              }));
            };
          }
          (import "${fixtureFleet}/fleet.nix")
        ];
      })
      .config;
    join = tl.mkJoin {
      inherit lib fleet;
      root = "${fixtureFleet}/infra";
    };
    localState = {
      backend = null;
      bucket = null;
      region = null;
      prefix = null;
      endpoint = null;
      encryption = true;
    };
    fleetStackOf = name: test:
      tl.mkStack {
        inherit pkgs name test;
        module = "${fixtureFleet}/infra/${name}";
        state = localState;
        envSchemaDir = "infra";
        dependsOn = (join.ofStack name).needs;
        extraArgs = {
          inherit fleet;
          infra = join;
        };
      };
    fleetStack = fleetStackOf "fleet-test" true;
    addressStack = fleetStackOf "prod-addresses" false;
    serverStack = fleetStackOf "prod-servers" false;
    awsFleetStack = fleetStackOf "aws-test" true;
    staticStack = fleetStackOf "prod-static" false;
    # DNS without a zone fails with the module's own message.
    noZone =
      builtins.tryEval
      (tl.mkStack {
        inherit pkgs;
        name = "no-zone";
        module = {infra.dns.cloudflare.enable = true;};
        state = {
          backend = null;
          bucket = null;
          region = null;
          prefix = null;
          endpoint = null;
          encryption = true;
        };
        envSchemaDir = "infra";
        extraArgs = {
          fleet = fleet // {dns = fleet.dns // {zone = null;};};
          infra = join;
        };
      })
      .configuration
      .drvPath;
    # Records alone: no fleet, no machine, no `enable`.
    recordsOf = name:
      tl.mkStack {
        inherit pkgs;
        name = "names";
        module.infra.dns.cloudflare.records = {
          vpn-a = {
            zone = "example.org";
            inherit name;
            type = "A";
            content = "192.0.2.10";
          };
          www = {
            zone = "example.net";
            name = "example.net";
            type = "AAAA";
            content = "2001:db8::10";
            proxied = true;
          };
        };
        state = localState;
        envSchemaDir = "infra";
      };
    recordsStack = recordsOf "vpn.example.org";
    recordOutside = builtins.tryEval (recordsOf "vpn.badexample.org").configuration.drvPath;
    # deleteProtection on a test stack, and a machine that joins a
    # firewall its stack lacks, fail with the module's message.
    evalStatic = name: test: fleet': module:
      builtins.tryEval
      (tl.mkStack {
        inherit pkgs name test module;
        state = localState;
        envSchemaDir = "infra";
        extraArgs = {
          fleet = fleet';
          infra = tl.mkJoin {
            inherit lib;
            fleet = fleet';
            root = "${fixtureFleet}/infra";
          };
        };
      })
      .configuration
      .drvPath;
    protectedTest = evalStatic "prod-static" true fleet {
      infra.hcloud = {
        enable = true;
        deleteProtection.enable = true;
      };
    };
    unknownGroup = evalStatic "fleet-test" true (lib.recursiveUpdate fleet {machines.fx-m0.firewalls = ["nope"];}) {
      infra.hcloud.enable = true;
    };
    # What a stack refuses with the module's message: a label that
    # would take a server out of its firewalls, an object no module
    # creates (a provider typo, a kind nothing makes, the module left
    # off), a range that is no /16, a stale `except`.
    reservedLabel = evalStatic "fleet-test" true (lib.recursiveUpdate fleet {machines.fx-m0.labels.stack = "other";}) {
      infra.hcloud.enable = true;
    };
    providerTypo = evalStatic "prod-static" false (lib.recursiveUpdate fleet {storageBoxes.backup.provider = "hclod";}) {
      infra.hcloud.enable = true;
    };
    routedEntry = evalStatic "prod-static" false (lib.recursiveUpdate fleet {entries.static4.kind = "routed";}) {
      infra.hcloud.enable = true;
    };
    moduleOff = evalStatic "prod-static" false fleet {};
    smallRange = evalStatic "prod-static" false fleet {
      infra.hcloud = {
        enable = true;
        privateNetwork = {
          enable = true;
          range = "172.22.0.0/20";
        };
      };
    };
    staleExcept = evalStatic "prod-static" false fleet {
      infra.hcloud = {
        enable = true;
        deleteProtection.except = ["gone"];
      };
    };
    # The admins' key from the repo's file: a literal, no variable.
    keyedStack = tl.mkStack {
      inherit pkgs;
      name = "prod-static";
      module = {infra.hcloud.enable = true;};
      state = localState;
      envSchemaDir = "infra";
      extraArgs = {
        inherit fleet;
        infra = join;
        adminSshPublicKey = "ssh-ed25519 AAAAfixture admin";
      };
    };
    # One object named in `except` loses both protections; the rest keep them.
    exceptStack = tl.mkStack {
      inherit pkgs;
      name = "prod-static";
      module = {
        infra.hcloud = {
          enable = true;
          deleteProtection = {
            enable = true;
            except = ["fx-s1" "static4"];
          };
        };
      };
      state = localState;
      envSchemaDir = "infra";
      extraArgs = {
        inherit fleet;
        infra = join;
      };
    };
    awsKeyless = builtins.tryEval (awsStack {aws.region = "eu-central-1";});
    awsKeyed = builtins.tryEval (awsStack {
      aws = {
        region = "eu-central-1";
        access_key = "\${var.aws_access_key_id}";
        secret_key = "\${var.aws_secret_access_key}";
      };
    });
  in {
    # Generated config: the state module, encryption and the facts
    # output are there; the inferred provider validates offline.
    checks.terranix-module = pkgs.runCommand "terranix-module" {nativeBuildInputs = [pkgs.jq];} ''
      c=${stack.configuration}
      jq -e '.terraform.backend.s3.key == "fixture-repo/fixture/terraform.tfstate"' $c
      jq -e '.terraform.backend.s3.workspace_key_prefix == "fixture-repo/env:"' $c
      jq -e '.terraform.backend.s3.use_lockfile == true' $c
      jq -e '.terraform.backend.s3 | has("endpoints") or has("use_path_style") | not' $c
      jq -e '.terraform.encryption.state.enforced == true' $c
      jq -e '.output.facts.sensitive == false and .output.facts.value.keyId != null' $c
      jq -e '.resource.hcloud_ssh_key.admin.name == "fixture-admin"' $c
      test ${toString (builtins.length (stack.providers pkgs.terraform-providers))} = 1
      ls ${stack.validate} >/dev/null
      ls ${stack.noPreventDestroy} >/dev/null
      # Wrappers build (shellcheck on tofu-stack.sh and tofu-run.sh) and
      # carry the settings the shell reads.
      jq -e '. == {test: false, hasFacts: true, environment: null, dependsOn: [], cli: [], imageArchs: []}' ${stack.wrapper}/share/terranix/settings.json
      jq -e '.test == true and .environment == "test"' ${testStack.wrapper}/share/terranix/settings.json
      test -x ${stack.wrapper}/bin/tofu-fixture
      # Only a test stack records the branch that applied it.
      jq -e '.resource | has("terraform_data") | not' $c
      t=${testStack.configuration}
      jq -e '.terraform.backend.s3.key == "fixture-repo/test/fixture-test/terraform.tfstate"' $t
      jq -e '.terraform.backend.s3.workspace_key_prefix == "fixture-repo/test/env:"' $t
      jq -e '.resource.terraform_data.test_branch.input == "''${var.test_branch}"' $t
      jq -e '.variable.test_branch.default == ""' $t
      ls ${testStack.validate} >/dev/null
      # Teardown checks: silent is clean, any output is a leftover.
      ${stack.teardownChecks}
      if ${testStack.teardownChecks} >out 2>err; then exit 1; fi
      grep -qx 'clean: none' out
      grep -qx 'leftover: left' err
      grep -qx '  a-server' err
      # Fleet: the join over four stacks, no errors; facts are missing
      # only where no facts.json exists yet.
      test ${toString (builtins.length join.errors)} = 0
      test ${lib.escapeShellArg (toString join.missing)} = "machines.fx-a0 machines.fx-a1 machines.fx-w0 entries.aws-edge entries.aws-edge4"
      test ${lib.escapeShellArg (toString (join.ofStack "prod-servers").needs)} = prod-addresses
      test ${lib.escapeShellArg join.machines.fx-p0.facts.ipv4} = 192.0.2.20

      # One lifecycle on hcloud: servers with assigned addresses, the
      # org image per architecture, facts without ids.
      f=${fleetStack.configuration}
      jq -e '.resource.hcloud_server["fx-m0"].labels == {clan: "fixture", stack: "fleet-test", machine: "fx-m0", role: "server"}' $f
      jq -e '.resource.hcloud_server["fx-w0"].public_net == {ipv4_enabled: false, ipv6_enabled: true}' $f
      jq -e '.resource.hcloud_server["fx-w0"].image == "''${data.hcloud_image.nixos-aarch64.id}"' $f
      jq -e '.data.hcloud_image["nixos-aarch64"] == {with_selector: "org-image=nixos", with_architecture: "arm", most_recent: true}' $f
      jq -e '.resource | has("hcloud_primary_ip") | not' $f
      jq -e '[.resource.hcloud_firewall.nodes.rule[].description] == ["ICMP and ICMPv6 (NDP, PMTU)", "SSH from the admins", "WireGuard", "public TCP"]' $f
      jq -e '.resource.hcloud_firewall["fx-m0"].rule[0].port == "3478"' $f
      # Firewalls select their servers by label; servers name none.
      jq -e '.resource.hcloud_firewall.nodes.apply_to == [{label_selector: "clan=fixture,stack=fleet-test"}]' $f
      jq -e '.resource.hcloud_firewall["fx-m0"].apply_to == [{label_selector: "clan=fixture,machine=fx-m0,stack=fleet-test"}]' $f
      jq -e '.resource.hcloud_server["fx-m0"] | (has("firewall_ids") | not) and .depends_on == ["hcloud_firewall.nodes", "hcloud_firewall.fx-m0"]' $f
      jq -e '.resource.hcloud_server["fx-m0"] | (has("placement_group_id") or has("delete_protection")) | not' $f
      jq -e '.resource.hcloud_firewall | has("fx-w0") | not' $f
      jq -e '.resource.cloudflare_dns_record | keys == ["fx-m0-a", "fx-m0-aaaa", "fx-w0-aaaa", "www-a", "www-aaaa"]' $f
      jq -e '.resource.cloudflare_dns_record["www-a"].name == "www.infra.example.org"' $f
      jq -e '.resource.hcloud_floating_ip.edge | .type == "ipv6" and (.lifecycle | has("prevent_destroy") | not)' $f
      jq -e '.output.facts.value.machines["fx-w0"] | has("ipv4") | not' $f
      # The one id in the facts: where floating-ip moves an address to.
      jq -e '.output.facts.value.machines["fx-w0"].serverId == "''${hcloud_server.fx-w0.id}"' $f
      jq -e '.output.facts.value.machines | keys == ["fx-m0", "fx-w0"]' $f
      # The site's private network: one network, the servers' subnet,
      # an attachment per server and its address as a fact.
      jq -e '.resource.hcloud_network.main.ip_range == "172.20.0.0/16"' $f
      jq -e '.resource.hcloud_network_subnet.nodes | .network_zone == "eu-central" and .type == "cloud"' $f
      jq -e '.resource.hcloud_server_network | keys == ["fx-m0", "fx-w0"]' $f
      jq -e '.output.facts.value.machines["fx-w0"].privateIpv4 == "''${hcloud_server_network.fx-w0.ip}"' $f
      grep -q 'hcloud network list -o noheader -l stack=fleet-test' ${fleetStack.teardownChecks}
      jq -e '.output.facts.value.entries.edge.prefix == "''${hcloud_floating_ip.edge.ip_network}"' $f
      jq -e 'has("infra") | not' $f
      ls ${fleetStack.validate} ${fleetStack.noPreventDestroy} >/dev/null
      grep -q 'hcloud server list -o noheader -l stack=fleet-test' ${fleetStack.teardownChecks}
      # The DNS check names only this stack's records.
      grep -q "(fx-m0|fx-w0|www)" ${fleetStack.teardownChecks}
      test ${toString (builtins.length (fleetStack.providers pkgs.terraform-providers))} = 2
      test -x ${fleetStack.wrapper}/bin/tofu-fleet-test
      jq -e '.cli == ["flarectl", "hcloud"] and .dependsOn == [] and .imageArchs == ["x86_64", "aarch64"]' ${fleetStack.wrapper}/share/terranix/settings.json
      grep -q "hcloud) exec /nix/store/.*-hcloud-.*/bin/hcloud \"\$@\"" ${fleetStack.cli}
      grep -q "flarectl) exec /nix/store/.*/bin/env CF_API_TOKEN=" ${fleetStack.cli}

      # Free records: their zones are read, a proxied one has the
      # automatic TTL, and a name outside its zone is refused.
      n=${recordsStack.configuration}
      jq -e '.resource.cloudflare_dns_record["vpn-a"] | .name == "vpn.example.org" and .content == "192.0.2.10" and .proxied == false and .ttl == 300 and .zone_id == "''${data.cloudflare_zone.records-example-org.zone_id}"' $n
      jq -e '.resource.cloudflare_dns_record.www | .proxied == true and .ttl == 1' $n
      jq -e '.data.cloudflare_zone | keys == ["records-example-net", "records-example-org"]' $n
      jq -e '(.resource | keys) == ["cloudflare_dns_record"]' $n
      grep -q 'vpn' ${recordsStack.teardownChecks}
      test ${lib.boolToString recordOutside.success} = false
      ls ${recordsStack.validate} >/dev/null

      # Two lifecycles: the address stack keeps protected primary IPs,
      # their names and the facts; it has no server, key or firewall.
      a=${addressStack.configuration}
      jq -e '.resource.hcloud_primary_ip | keys == ["fx-p0-v4", "fx-p0-v6"]' $a
      jq -e '.resource.hcloud_primary_ip["fx-p0-v6"] | .auto_delete == false and .lifecycle.prevent_destroy == true and .location == "fsn1"' $a
      # Hetzner's own protection on every address outside a test stack:
      # prevent_destroy is gone once the object leaves the fleet.
      jq -e '.resource.hcloud_primary_ip["fx-p0-v6"].delete_protection == true and .resource.hcloud_floating_ip.front.delete_protection == true' $a
      jq -e '.resource.hcloud_floating_ip.edge | has("delete_protection") | not' $f
      jq -e '.resource.hcloud_floating_ip.front.lifecycle.prevent_destroy == true' $a
      jq -e '.resource | (has("hcloud_server") or has("hcloud_ssh_key") or has("hcloud_firewall")) | not' $a
      jq -e '.variable | has("admin_cidrs") | not' $a
      jq -e '.output.facts.value.machines["fx-p0"].ipv6 == "''${cidrhost(hcloud_primary_ip.fx-p0-v6.ip_network, 1)}"' $a
      jq -e '.resource.cloudflare_dns_record | keys == ["fx-p0-a", "fx-p0-aaaa"]' $a
      ls ${addressStack.validate} >/dev/null
      # The server stack attaches them by name and has no facts.
      v=${serverStack.configuration}
      jq -e '.resource.hcloud_server["fx-p0"].public_net.ipv4 == "''${data.hcloud_primary_ip.fx-p0-v4.id}"' $v
      jq -e '.data.hcloud_primary_ip["fx-p0-v6"].name == "fx-p0-v6"' $v
      jq -e 'has("output") | not' $v
      jq -e '.dependsOn == ["prod-addresses"] and .hasFacts == false' ${serverStack.wrapper}/share/terranix/settings.json
      ls ${serverStack.validate} >/dev/null

      # One protected stack: own primary IPs beside the private
      # network, a spread group, a named firewall, protection on every
      # object, a storage box whose passwords are variables.
      p=${staticStack.configuration}
      jq -e '.resource.hcloud_primary_ip | keys == ["fx-s0-v4", "fx-s0-v6", "fx-s1-v4", "fx-s1-v6"]' $p
      jq -e '.resource.hcloud_primary_ip["fx-s0-v4"] | .delete_protection == true and .auto_delete == false and .lifecycle.prevent_destroy == true' $p
      jq -e '.resource.hcloud_server["fx-s0"].public_net.ipv4 == "''${hcloud_primary_ip.fx-s0-v4.id}"' $p
      jq -e '.data | has("hcloud_primary_ip") | not' $p
      jq -e '.resource.hcloud_server["fx-s0"] | .delete_protection == true and .rebuild_protection == true and .lifecycle.prevent_destroy == true and .placement_group_id == "''${hcloud_placement_group.main.id}"' $p
      jq -e '.resource.hcloud_placement_group.main | .type == "spread" and .name == "fixture-prod-static"' $p
      jq -e '.resource.hcloud_server["fx-s0"].labels["fw-web"] == "true" and (.resource.hcloud_server["fx-s1"].labels | has("fw-web") | not)' $p
      jq -e '.resource.hcloud_firewall["group-web"] | .name == "fixture-prod-static-web" and .apply_to == [{label_selector: "clan=fixture,fw-web=true,stack=prod-static"}]' $p
      jq -e '[.resource.hcloud_firewall["group-web"].rule[] | "\(.protocol)/\(.port)"] == ["tcp/80", "tcp/443", "udp/443"]' $p
      jq -e '.resource.hcloud_server["fx-s0"].depends_on == ["hcloud_firewall.nodes", "hcloud_firewall.group-web"]' $p
      jq -e '.resource.hcloud_network.main.delete_protection == true and .resource.hcloud_floating_ip.static4.delete_protection == true' $p
      jq -e '.output.facts.value.machines["fx-s0"] | .privateIpv4 == "''${hcloud_server_network.fx-s0.ip}" and .ipv4 == "''${hcloud_primary_ip.fx-s0-v4.ip_address}"' $p
      jq -e '.resource.hcloud_storage_box.backup | .storage_box_type == "bx11" and .location == "fsn1" and .password == "''${var.storage_box_backup_password}" and .delete_protection == true and .lifecycle.prevent_destroy == true' $p
      jq -e '.resource.hcloud_storage_box.backup.access_settings == {ssh_enabled: true, samba_enabled: false, webdav_enabled: false, reachable_externally: false}' $p
      jq -e '.resource.hcloud_storage_box.backup.snapshot_plan == {hour: 3, minute: 0, max_snapshots: 10}' $p
      jq -e '.resource.hcloud_storage_box.backup | has("ssh_keys") | not' $p
      jq -e '.resource.hcloud_storage_box_subaccount["backup-k8s"] | .home_directory == "k8s" and .password == "''${var.storage_box_backup_k8s_password}" and .access_settings.samba_enabled == true and .access_settings.readonly == false' $p
      jq -e '.variable.storage_box_backup_k8s_password.sensitive == true and .variable.storage_box_backup_password.sensitive == true' $p
      jq -e '.output.facts.value.storageBoxes.backup | .username == "''${hcloud_storage_box.backup.username}" and .subaccounts.k8s.server == "''${hcloud_storage_box_subaccount.backup-k8s.server}"' $p
      grep -q 'hcloud storage-box list -o noheader -l stack=prod-static' ${staticStack.teardownChecks}
      ls ${staticStack.validate} >/dev/null
      test ${lib.escapeShellArg join.storageBoxes.backup.facts.subaccounts.k8s.username} = u1-sub1
      test ${lib.escapeShellArg (toString (lib.attrNames (join.ofStack "prod-static").storageBoxes))} = backup
      # A private address, once a fact, is pinned; before that Hetzner picks.
      jq -e '.resource.hcloud_server_network["fx-s0"].ip == "172.22.0.2"' $p
      jq -e '.resource.hcloud_server_network["fx-m0"] | has("ip") | not' $f
      # Protection never reaches a test stack.
      test ${lib.boolToString protectedTest.success} = false
      test ${lib.boolToString unknownGroup.success} = false
      test ${lib.boolToString reservedLabel.success} = false
      test ${lib.boolToString providerTypo.success} = false
      test ${lib.boolToString routedEntry.success} = false
      test ${lib.boolToString moduleOff.success} = false
      test ${lib.boolToString smallRange.success} = false
      test ${lib.boolToString staleExcept.success} = false
      e=${exceptStack.configuration}
      jq -e '.resource.hcloud_server["fx-s1"] | (has("delete_protection") or (.lifecycle | has("prevent_destroy"))) | not' $e
      jq -e '.resource.hcloud_primary_ip["fx-s1-v4"] | (has("delete_protection") or (.lifecycle | has("prevent_destroy"))) | not' $e
      jq -e '.resource.hcloud_floating_ip.static4 | (has("delete_protection") or (.lifecycle | has("prevent_destroy"))) | not' $e
      jq -e '.resource.hcloud_server["fx-s0"] | .delete_protection == true and .lifecycle.prevent_destroy == true' $e
      k=${keyedStack.configuration}
      jq -e '.locals.admin_ssh_public_key == "ssh-ed25519 AAAAfixture admin" and (.variable | has("admin_ssh_public_key") | not)' $k
      jq -e '.resource.hcloud_ssh_key.admin.public_key == "''${local.admin_ssh_public_key}"' $k
      jq -e '.locals.admin_ssh_public_key == "''${var.admin_ssh_public_key}" and (.variable | has("admin_ssh_public_key"))' $p
      ls ${keyedStack.validate} >/dev/null
      # What a run needs from the stack's .env.schema, and what a
      # resize must not do to two servers at once.
      test ${lib.escapeShellArg (toString staticStack.requiredEnv)} = "TF_VAR_admin_cidrs TF_VAR_admin_ssh_public_key TF_VAR_state_passphrase TF_VAR_storage_box_backup_k8s_password TF_VAR_storage_box_backup_password HCLOUD_TOKEN"
      test ${lib.escapeShellArg (toString stack.requiredEnv)} = "TF_VAR_state_passphrase AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY"

      # AWS: spot instances on the NixOS AMI, its own key, facts
      # without a prefix.
      w=${awsFleetStack.configuration}
      jq -e '.provider.aws | .region == "eu-west-3" and .access_key == "''${var.aws_access_key_id}"' $w
      jq -e '.resource.aws_subnet | keys == ["eu-west-3a", "eu-west-3b"]' $w
      jq -e '.resource.aws_instance["fx-a0"] | .instance_market_options.market_type == "spot" and .associate_public_ip_address == true and .credit_specification.cpu_credits == "standard" and .tags.role == "agent"' $w
      jq -e '.resource.aws_instance["fx-a1"].associate_public_ip_address == false' $w
      jq -e '.data.aws_ami["nixos-aarch64"].filter[1].values == ["arm64"]' $w
      jq -e '[.resource.aws_security_group.nodes.ingress[].description] == ["ICMP (PMTU)", "ICMPv6 (NDP, PMTU)", "SSH from the admins", "WireGuard"]' $w
      jq -e '.resource.aws_security_group.nodes.ingress[3] | .from_port == 10000 and .to_port == 29999' $w
      jq -e '.resource.aws_security_group["fx-a0"].ingress[0].from_port == 8443' $w
      jq -e '.output.facts.value.machines["fx-a1"] | (has("ipv4") or has("ipv6Prefix") or has("serverId")) | not' $w
      jq -e '.output.facts.value.machines["fx-a0"].location == "eu-west-3b"' $w
      jq -e '.output.facts.value.machines["fx-a1"].privateIpv4 == "''${aws_instance.fx-a1.private_ip}"' $w
      jq -e '.resource.aws_vpc.main.cidr_block == "172.21.0.0/16"' $w
      # Borders forward; the entry is a reserved /80 and an address
      # that floating-ip, not tofu, assigns.
      jq -e '.resource.aws_instance["fx-a0"].source_dest_check == false and .resource.aws_instance["fx-a1"].source_dest_check == true' $w
      jq -e '.resource.aws_ec2_subnet_cidr_reservation["aws-edge"] | .reservation_type == "prefix" and .cidr_block == "''${cidrsubnet(aws_subnet.eu-west-3b.ipv6_cidr_block, 16, 65280)}"' $w
      jq -e '.output.facts.value.entries["aws-edge"].prefix == "''${cidrsubnet(aws_subnet.eu-west-3b.ipv6_cidr_block, 16, 65280)}"' $w
      jq -e '.output.facts.value.entries["aws-edge4"].prefix == "''${aws_eip.aws-edge4.public_ip}/32"' $w
      ls ${awsFleetStack.validate} >/dev/null
      grep -q 'describe-instances --filters Name=tag:stack,Values=aws-test' ${awsFleetStack.teardownChecks}
      jq -e '.cli == ["aws", "flarectl"]' ${awsFleetStack.wrapper}/share/terranix/settings.json
      test ${lib.boolToString noZone.success} = false
      test ${lib.boolToString awsKeyless.success} = false
      test ${lib.boolToString awsKeyed.success} = true
      touch $out
    '';

    # The apply gates, run against a tofu that prints canned plans.
    checks.terranix-gates =
      pkgs.runCommand "terranix-gates" {
        nativeBuildInputs = [pkgs.git pkgs.jq pkgs.gnused];
        SCRIPTS = ../flakeModules/terranix;
      } ''
        export HOME="$TMPDIR"
        bash ${../flakeModules/terranix/fixture-gates/test.sh}
        touch $out
      '';

    checks.python-module = pkgs.runCommand "python-module" {} ''
      test "${ws.shipSet.fixture.version}" = 0.1.7
      test "${ws.pythonSet.fixture.version}" = 0.1.0
      test "$(${ws.venv}/bin/fixture)" = "fixture 0.1.7"
      touch $out
    '';
  };
}
