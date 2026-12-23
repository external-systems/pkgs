# hcloud-csi-driver 2.25.0: chart pin and airgap image set. The chart
# names every image by tag only; values.nix writes `tag@digest` (the
# multi-arch index digest). The sidecar tags are the chart's own
# (values.yaml of 2.25.0): copy them from there on a bump, never guess.
# `sha256` pins the dockerTools.pullImage output; refresh via the
# fake-hash build when adding a release.
{
  chartUrl = "https://charts.hetzner.cloud/hcloud-csi-2.25.0.tgz";
  chartHash = "sha256-k9xg5IfBEPCPlaGHK+0JA7YYRiFpGKgGXD1DcXEPKZ8=";

  images = [
    {
      name = "driver";
      repo = "docker.io/hetznercloud/hcloud-csi-driver";
      tag = "v2.25.0";
      digest = "sha256:feecb2cbead3cb0cc82ce7a046ddd7a1aa574319dce17edc71c5f74273fdd3b1";
      sha256 = {
        amd64 = "sha256-tzHhlgPhLBEjghfzkFsdlyoIZz1UhQI1iTDQ+0V/TRA=";
        arm64 = "sha256-Ge7F/RwVBmtHBc9msq3emYZHHatty4S4ZXtrBqekfHc=";
      };
    }
    {
      name = "attacher";
      repo = "registry.k8s.io/sig-storage/csi-attacher";
      tag = "v4.13.1";
      digest = "sha256:b398d0f5a30202b5261412023b24057bc5a493d8b2b5dad25ebf5c89966e1559";
      sha256 = {
        amd64 = "sha256-fDTdvDZPNS9dxZbsHKE5MO7DU8dZ0Ka4TbgIj0aCuNs=";
        arm64 = "sha256-rBFDu01KssP2YEBwFlHIUX5WEAGeMrdxgBdMzPEvUiM=";
      };
    }
    {
      name = "resizer";
      repo = "registry.k8s.io/sig-storage/csi-resizer";
      tag = "v2.3.1";
      digest = "sha256:d5b040c2f6ffb25127169feeb845aaf1fa3279e510d71fbebe386b5becc625cc";
      sha256 = {
        amd64 = "sha256-ZbMeAv9xk48kSt/qxBpzOkf0rYU/ElPn0wJ7d67DeO4=";
        arm64 = "sha256-b00V7RvqBTNitIeHc0mjMtkOvSOfTJHn309aoc2QoZ0=";
      };
    }
    {
      name = "provisioner";
      repo = "registry.k8s.io/sig-storage/csi-provisioner";
      tag = "v6.4.1";
      digest = "sha256:9e76a2c599ffd7a66f08feeb62ddec61e3545eaa442f8f8f6a495569c0b06829";
      sha256 = {
        amd64 = "sha256-HE+aHolKL6wlvfhNzW4I/uAhuj8BHlIbsuV9GP3Jbvw=";
        arm64 = "sha256-49S/yTkVDTTsR1S8ZnqVO7CUhD86sa2O0ErRLd33kzo=";
      };
    }
    {
      name = "livenessprobe";
      repo = "registry.k8s.io/sig-storage/livenessprobe";
      tag = "v2.20.1";
      digest = "sha256:d06ac4f9242654f278d9c8a4e343b0516542bfc614218d469959c6428765e97f";
      sha256 = {
        amd64 = "sha256-cuxwL00DoKF9czjh5oNeg3RcyTI5Vw2AUWfKfI62Jok=";
        arm64 = "sha256-b1f8WY9I4F10F9LaQTjLZVJZlNeRDQp7RsYVL46hQfQ=";
      };
    }
    {
      name = "node-driver-registrar";
      repo = "registry.k8s.io/sig-storage/csi-node-driver-registrar";
      tag = "v2.18.1";
      digest = "sha256:f847fb218cdf1d0f0fa79772ca6f46e11d25635eb49c06efb5dccd00b5245ef5";
      sha256 = {
        amd64 = "sha256-I6RFevtYHysVn3V4UnWUS/KKJ8oWB1oVwX2T+NH1MHM=";
        arm64 = "sha256-y8PsfkxfZI6F+VxyTK374eijBzyrn6sZnx0ZkU+TUiE=";
      };
    }
  ];
}
