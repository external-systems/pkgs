# pkgs/traefik/secret-namespaces.patch against a real API server: a token
# that reads routes everywhere and Secrets in one namespace.
#
#   without the setting   Traefik never gets its Secrets and serves nothing
#   with it               routes of any namespace are served, also of one
#                         made while Traefik runs, with the certificate of
#                         the one namespace; a route that names a Secret
#                         elsewhere does not get it and harms no other
#
# k3s runs its API server only: no pods, no images.
{
  self,
  pkgs,
  ...
}: let
  inherit (pkgs) lib;
  json = name: value: pkgs.writeText "${name}.json" (builtins.toJSON value);
  list = name: items:
    json name {
      apiVersion = "v1";
      kind = "List";
      inherit items;
    };
  read = ["get" "list" "watch"];
  rule = apiGroups: resources: verbs: {inherit apiGroups resources verbs;};
  subjects = [
    {
      kind = "ServiceAccount";
      name = "traefik";
      namespace = "certs";
    }
  ];
  binding = kind: metadata: role: {
    apiVersion = "rbac.authorization.k8s.io/v1";
    inherit kind metadata subjects;
    roleRef = {
      apiGroup = "rbac.authorization.k8s.io";
      kind = role;
      name = "traefik";
    };
  };
  namespace = name: {
    apiVersion = "v1";
    kind = "Namespace";
    metadata = {inherit name;};
  };

  rights = list "rights" [
    (namespace "certs")
    {
      apiVersion = "v1";
      kind = "ServiceAccount";
      metadata = {
        name = "traefik";
        namespace = "certs";
      };
    }
    {
      apiVersion = "rbac.authorization.k8s.io/v1";
      kind = "ClusterRole";
      metadata.name = "traefik";
      rules = [
        (rule [""] ["services" "configmaps" "namespaces" "nodes"] read)
        (rule ["discovery.k8s.io"] ["endpointslices"] read)
        (rule ["networking.k8s.io"] ["ingressclasses"] read)
        (rule ["traefik.io"] ["*"] read)
        (rule ["gateway.networking.k8s.io"] ["*"] (read ++ ["update" "patch"]))
      ];
    }
    (binding "ClusterRoleBinding" {name = "traefik";} "ClusterRole")
    {
      apiVersion = "rbac.authorization.k8s.io/v1";
      kind = "Role";
      metadata = {
        name = "traefik";
        namespace = "certs";
      };
      rules = [(rule [""] ["secrets"] read)];
    }
    (binding "RoleBinding" {
      name = "traefik";
      namespace = "certs";
    } "Role")
  ];

  gateway = list "gateway" [
    {
      apiVersion = "gateway.networking.k8s.io/v1";
      kind = "GatewayClass";
      metadata.name = "traefik";
      spec.controllerName = "traefik.io/gateway-controller";
    }
    {
      apiVersion = "gateway.networking.k8s.io/v1";
      kind = "Gateway";
      metadata = {
        name = "edge";
        namespace = "certs";
      };
      spec = {
        gatewayClassName = "traefik";
        listeners = [
          {
            name = "https";
            protocol = "HTTPS";
            port = 8443;
            hostname = "*.example.test";
            tls.certificateRefs = [{name = "wildcard";}];
            allowedRoutes.namespaces.from = "All";
          }
        ];
      };
    }
  ];

  # A namespace with an app, an IngressRoute and an HTTPRoute to it.
  tenant = name: tls:
    list name [
      (namespace name)
      {
        apiVersion = "v1";
        kind = "Service";
        metadata = {
          name = "app";
          namespace = name;
        };
        spec.ports = [
          {
            name = "http";
            port = 80;
          }
        ];
      }
      {
        apiVersion = "discovery.k8s.io/v1";
        kind = "EndpointSlice";
        metadata = {
          name = "app";
          namespace = name;
          labels."kubernetes.io/service-name" = "app";
        };
        addressType = "IPv4";
        ports = [
          {
            name = "http";
            port = 8080;
          }
        ];
        endpoints = [
          {
            addresses = ["192.168.1.1"];
            conditions.ready = true;
          }
        ];
      }
      {
        apiVersion = "traefik.io/v1alpha1";
        kind = "IngressRoute";
        metadata = {
          name = "app";
          namespace = name;
        };
        spec = {
          entryPoints = ["websecure"];
          routes = [
            {
              kind = "Rule";
              match = "Host(`${name}-crd.example.test`)";
              services = [
                {
                  name = "app";
                  port = 80;
                }
              ];
            }
          ];
          inherit tls;
        };
      }
      {
        apiVersion = "gateway.networking.k8s.io/v1";
        kind = "HTTPRoute";
        metadata = {
          name = "app";
          namespace = name;
        };
        spec = {
          parentRefs = [
            {
              name = "edge";
              namespace = "certs";
            }
          ];
          hostnames = ["${name}-gw.example.test"];
          rules = [
            {
              backendRefs = [
                {
                  name = "app";
                  port = 80;
                }
              ];
            }
          ];
        };
      }
    ];
in {
  nodes.machine = {pkgs, ...}: {
    virtualisation = {
      memorySize = 2048;
      cores = 2;
    };
    networking.firewall.enable = false;
    environment.systemPackages = [pkgs.openssl self.packages.${pkgs.stdenv.hostPlatform.system}.traefik];
    services.k3s = {
      enable = true;
      role = "server";
      extraFlags = ["--disable-agent" "--disable=traefik,servicelb,metrics-server,local-storage,coredns" "--disable-cloud-controller" "--node-ip=192.168.1.1"];
    };
    systemd.services.app = {
      wantedBy = ["multi-user.target"];
      script = ''
        mkdir -p /run/app && cd /run/app && echo hello > index.html
        exec ${lib.getExe pkgs.python3} -m http.server 8080
      '';
    };
  };

  testScript = ''
    k = "k3s kubectl"
    curl = "curl -sk -m 3 --resolve {0}.example.test:8443:127.0.0.1 https://{0}.example.test:8443/"

    def traefik(*extra):
        providers = ["kubernetescrd", "kubernetesgateway"]
        flags = ["--entrypoints.websecure.address=:8443", "--log.level=INFO"]
        for p in providers:
            flags += [
                f"--providers.{p}.endpoint=https://127.0.0.1:6443",
                f"--providers.{p}.token=/run/token",
                f"--providers.{p}.certauthfilepath=/var/lib/rancher/k3s/server/tls/server-ca.crt",
            ] + [f"--providers.{p}.{e}" for e in extra]
        machine.succeed("systemd-run --unit=traefik traefik " + " ".join(flags))
        machine.wait_for_open_port(8443, timeout=30)

    def code(name):
        return machine.execute(curl.format(name) + " -o /dev/null -w '%{http_code}'")[1].strip()

    start_all()
    machine.wait_for_unit("k3s.service", timeout=180)
    machine.wait_until_succeeds(f"{k} get --raw /readyz", timeout=120)
    machine.succeed(f"{k} apply --server-side -f ${self.lib.gateway-api.manifest} -f ${self.lib.traefik-crds.manifest}")
    machine.succeed(f"{k} wait --for=condition=Established crd --all --timeout=60s")
    machine.succeed(f"{k} apply -f ${rights}")
    machine.succeed(
        "openssl req -x509 -newkey rsa:2048 -nodes -keyout /run/tls.key -out /run/tls.crt -days 2 "
        "-subj /CN=the-one-namespace -addext 'subjectAltName=DNS:*.example.test'",
        f"{k} -n certs create secret tls wildcard --cert=/run/tls.crt --key=/run/tls.key",
        f"{k} apply -f ${gateway} -f ${tenant "early" {}}",
        f"umask 077; {k} -n certs create token traefik --duration=1h > /run/token",
    )

    with subtest("the token reads Secrets in one namespace"):
        who = "--as=system:serviceaccount:certs:traefik"
        machine.fail(f"{k} auth can-i list secrets -A {who}")
        machine.fail(f"{k} auth can-i list secrets -n kube-system {who}")
        machine.succeed(f"{k} auth can-i list secrets -n certs {who}")

    with subtest("without the setting nothing is served"):
        traefik()
        machine.sleep(15)
        assert code("early-crd") == "404", code("early-crd")
        assert code("early-gw") == "404", code("early-gw")
        machine.succeed("journalctl -u traefik | grep -i 'secrets is forbidden' >/dev/null")
        machine.succeed("systemctl stop traefik")

    with subtest("with it both kinds of route are"):
        traefik("secretnamespaces=certs")
        for name in ["early-crd", "early-gw"]:
            machine.wait_until_succeeds(curl.format(name) + " | grep hello >/dev/null", timeout=40)
            machine.succeed(curl.format(name) + " -v 2>&1 | grep 'CN=the-one-namespace' >/dev/null")

    with subtest("a namespace made at run time is served, no restart"):
        pid = machine.succeed("systemctl show -P MainPID traefik")
        machine.succeed(f"{k} apply -f ${tenant "late" {}}")
        for name in ["late-crd", "late-gw"]:
            machine.wait_until_succeeds(curl.format(name) + " | grep hello >/dev/null", timeout=40)
        assert pid == machine.succeed("systemctl show -P MainPID traefik")

    with subtest("a Secret elsewhere is not read, and harms no other route"):
        machine.succeed(f"{k} apply -f ${tenant "own" {secretName = "own";}}")
        machine.succeed(f"{k} -n own create secret tls own --cert=/run/tls.crt --key=/run/tls.key")
        machine.wait_until_succeeds("journalctl -u traefik | grep 'own/own: namespace is not within the secret namespaces' >/dev/null", timeout=40)
        for name in ["early-crd", "early-gw", "late-crd", "own-gw"]:
            machine.wait_until_succeeds(curl.format(name) + " | grep hello >/dev/null", timeout=40)
        # its route is served, with the certificate that fits its name
        assert code("own-crd") == "200", code("own-crd")
        # this start of Traefik only: the one without the setting was refused
        this = machine.succeed("systemctl show -P InvocationID traefik").strip()
        machine.succeed(f"journalctl _SYSTEMD_INVOCATION_ID={this} | grep 'secret namespaces' >/dev/null")
        machine.fail(f"journalctl _SYSTEMD_INVOCATION_ID={this} | grep -i 'secrets is forbidden' >/dev/null")

  '';
}
