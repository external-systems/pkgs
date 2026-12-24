# hcloud-cloud-controller-manager 1.39.3: chart pin and airgap image set.
# The chart names its image by tag only; values.nix writes `tag@digest`
# (the multi-arch index digest). `sha256` pins the dockerTools.pullImage
# output; refresh via the fake-hash build when adding a release.
{
  chartUrl = "https://charts.hetzner.cloud/hcloud-cloud-controller-manager-1.39.3.tgz";
  chartHash = "sha256-2LZc+L8FgxTt4zou1m/wCz/lj213350AEg6+zEheUXY=";

  images = [
    {
      name = "controller";
      repo = "docker.io/hetznercloud/hcloud-cloud-controller-manager";
      tag = "v1.39.3";
      digest = "sha256:9d739ba54a13f1de79d6dbb93cbda5a2ed4a5bdb9bf2936e2687e24fa9ccfaf7";
      sha256 = {
        amd64 = "sha256-II7/V6TYKstH0xFl78uRO6xfJQcIzXdzSGu/pbUP9gE=";
        arm64 = "sha256-lBx5W0OBWE9JORipHO944FHN3il052isvCAUBOvgRwM=";
      };
    }
  ];
}
