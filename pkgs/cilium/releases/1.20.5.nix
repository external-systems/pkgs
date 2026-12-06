# Cilium 1.20.5: chart pin and airgap image set. Every container image the
# committed manifest (manifests/cilium/1.20.5.yaml) references, digest-pinned
# exactly as rendered there (checks.cilium-airgap-completeness-* enforces
# coverage). `sha256` pins the dockerTools.pullImage output; refresh via
# the placeholder-hash build dance when adding a release.
{
  chartUrl = "https://helm.cilium.io/cilium-1.20.5.tgz";
  chartHash = "sha256-DHWS63UXns9G3T7CIUWRbwFkxEASFOoVr7WyMLHRGiE=";

  images = [
    {
      name = "agent";
      repo = "quay.io/cilium/cilium";
      tag = "v1.20.5";
      digest = "sha256:aa72499f075ad729947ea91b026218aceba24f1a8e4534bf36b8368c7c561526";
      sha256 = {
        amd64 = "sha256-A6Aa21CXZW3FJVXcwoTo7+Sz6onXRN0ZVdP9koI5Y7M=";
        arm64 = "sha256-Ai4o3dw1ckru+ck6xWx+zIfbXUn/xxhl+8moNVh74ZM=";
      };
    }
    {
      name = "envoy";
      repo = "quay.io/cilium/cilium-envoy";
      tag = "v1.39.6-1794557904-dee711ff0e84b106edd0abcdd71961af1b870359";
      digest = "sha256:bdef13043ebaa7b9dcd8e3a86be41080bb5369e017cd759a12daf89e2b8fafe7";
      sha256 = {
        amd64 = "sha256-nySTpzQPliTtN7uHyfuD9sQl6eAofyZNiJz6YNfrRao=";
        arm64 = "sha256-n9pwzNlc8eBGIIfm3zrgjqyOZSfWhzQA6RxIOe6PX9g=";
      };
    }
    {
      name = "operator";
      repo = "quay.io/cilium/operator-generic";
      tag = "v1.20.5";
      digest = "sha256:c6e7de6665aa9701db86c4fe46828a75a0d167afe084a9ffb5bce34b2c4fa8c4";
      sha256 = {
        amd64 = "sha256-HAZ45JFJyrkY4oZmKFoemjZ/RSHAKxQiBii3cfHJdK0=";
        arm64 = "sha256-JwgiT1LAC6uzwZucsSEdJOHnXlD1rmQMmgkM1MgPBQA=";
      };
    }
    {
      name = "clustermesh-apiserver";
      repo = "quay.io/cilium/clustermesh-apiserver";
      tag = "v1.20.5";
      digest = "sha256:2c56909601bee74abaa5398916f6be6d6f7b9a0f8472a37d1a7a9853d3f1cc69";
      sha256 = {
        amd64 = "sha256-lmPs12jRO4uw1QxSZknaFaSV+YZou1LVZsBXD4hkZ30=";
        arm64 = "sha256-s3V55DoNpvWVTCxFq0ddA6fHX2iQENLljMOkVvjoj48=";
      };
    }
    {
      name = "hubble-relay";
      repo = "quay.io/cilium/hubble-relay";
      tag = "v1.20.5";
      digest = "sha256:d0b3f5b944adc4a79f82ac51bcdc2d723b734c2c97872d8551626ad48b3c5538";
      sha256 = {
        amd64 = "sha256-uQ0IfiPXllAsYstNd52cw/yoS2YENFrdfWM/sqwjzyk=";
        arm64 = "sha256-MRGLPCiqPohDv0kQmb82kgwrQBrdQk0DOvB940/zCoU=";
      };
    }
    {
      name = "hubble-ui-backend";
      repo = "quay.io/cilium/hubble-ui-backend";
      tag = "v0.13.6";
      digest = "sha256:83b3fc763f3d49948c306bf49b08277383e195904b9ca5c0c0022b2112628787";
      sha256 = {
        amd64 = "sha256-uStaFRhhxie+j7vhKA+meSWiX/p7FPMe5IxDfVMZmVU=";
        arm64 = "sha256-mnc05B00kn7rJI4sO0vCMzguAdRfozMTd0Qx44evDgc=";
      };
    }
    {
      name = "hubble-ui";
      repo = "quay.io/cilium/hubble-ui";
      tag = "v0.13.6";
      digest = "sha256:049a80a03585c043d0c3121bdc518c72b0fd42bae07e4bcce0fdb8f1e88041d0";
      sha256 = {
        amd64 = "sha256-Q+YA34Kj/eJoA8I+Xm0ng7jgo6mEWsPP/54dZw1kJnU=";
        arm64 = "sha256-kG2cW6hcdu8h+4B5YpT+twy4XFrtsT8AXpWop/Tn8UU=";
      };
    }
  ];
}
