# kubernetes-sigs/gateway-api v1.7.1, the standard channel: ten CRDs and
# upstream's `safe-upgrades` admission policy. Traefik 3.8 is built
# against v1.7.0; v1.7.1 differs in the bundle-version annotation only.
{
  files = [
    {
      url = "https://github.com/kubernetes-sigs/gateway-api/releases/download/v1.7.1/standard-install.yaml";
      hash = "sha256-z56iodU67Gi6zGzEeYXN2BQ7b7IX725pRGk1Vay2f1Q=";
    }
  ];
  images = [];
}
