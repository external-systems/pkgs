# Cilium 1.20.4: chart pin and airgap image set. Every container image the
# committed manifest (manifests/cilium/1.20.4.yaml) references, digest-pinned
# exactly as rendered there (checks.cilium-airgap-completeness-* enforces
# coverage). `sha256` pins the dockerTools.pullImage output; refresh via
# the placeholder-hash build dance when adding a release.
{
  chartUrl = "https://helm.cilium.io/cilium-1.20.4.tgz";
  chartHash = "sha256-UFq/+DhYEd8alJd2/ELp8QaXmJozKsyG1uiTPvy4Ve0=";

  images = [
    {
      name = "agent";
      repo = "quay.io/cilium/cilium";
      tag = "v1.20.4";
      digest = "sha256:20fe92e4c86641233a450098c158d2d29085f3419931ab6bf681d2485dedf16e";
      sha256 = {
        amd64 = "sha256-M06MP/wfhwGKQ8jT4yRtcOOc8zogFPs5S9tXR25qbiw=";
        arm64 = "sha256-Enp5re2S+Xdgjf+QD/2BzC8eSqaoWZL1/zaNhJaQJP4=";
      };
    }
    {
      name = "envoy";
      repo = "quay.io/cilium/cilium-envoy";
      tag = "v1.39.5-1792733054-8c73b2816bc8239e27f1fd53b271884688137459";
      digest = "sha256:547ab45f6092f681d9f54f3be9fa8fb1e705c9c5dc2df388efe3a52aa6965629";
      sha256 = {
        amd64 = "sha256-+g73hu9c6S3V1pUO1XJXhN3U+4bpvnpkFuRpAdHYwK8=";
        arm64 = "sha256-H0U9dj3CZU+jRq21tRa7gbWeDXwJunMggfD7fKn426g=";
      };
    }
    {
      name = "operator";
      repo = "quay.io/cilium/operator-generic";
      tag = "v1.20.4";
      digest = "sha256:7a7a3489dc66ad67e420d285c8a8d2e169b0957ad15e120f593d27081bf38d82";
      sha256 = {
        amd64 = "sha256-bgn2f6qNHAtH0g3Cfq1Wvz+ZZAlgx9TwbMTQBDu/YjA=";
        arm64 = "sha256-jFJ3mHibOtqUcCXJ/BOvL8rqOnGG4eUireq95+h/wS8=";
      };
    }
    {
      name = "clustermesh-apiserver";
      repo = "quay.io/cilium/clustermesh-apiserver";
      tag = "v1.20.4";
      digest = "sha256:aeac78ae77d166b86630310f2eb53fbc92014eda36ada8e6b2d7f2b8f2dadbfa";
      sha256 = {
        amd64 = "sha256-vBuMcRRwT/7J9M+1Hl6DaytLiniBZN1ik3ax5EAKvw0=";
        arm64 = "sha256-3xtCsPHTiuB257SUeLfLvg1yCFOrltreru+HhdNRoYU=";
      };
    }
    {
      name = "hubble-relay";
      repo = "quay.io/cilium/hubble-relay";
      tag = "v1.20.4";
      digest = "sha256:cb23408209697ed30d2bc462e1f01eb622ea4423a891458f78bc88d7255bbfc1";
      sha256 = {
        amd64 = "sha256-mfqe3O9llPm9XWMKjbM252/RRwd9ZIdHhgysy3HBF0g=";
        arm64 = "sha256-gAKRdcKefcyOpwlYAFiTUkDwvvHs0LFu2+zBmrI23XI=";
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
