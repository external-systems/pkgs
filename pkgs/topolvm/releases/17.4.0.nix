# TopoLVM chart 17.4.0 (app 0.43.0): chart pin and airgap image set. The
# chart runs every container (controller, node, the CSI sidecars, the
# liveness probe) from the one topolvm-with-sidecar image, pinned by
# digest in the chart itself. `sha256` pins the dockerTools.pullImage
# output; refresh via the fake-hash build when adding a release.
{
  appVersion = "0.43.0";
  chartUrl = "https://github.com/topolvm/topolvm/releases/download/topolvm-chart-v17.4.0/topolvm-17.4.0.tgz";
  chartHash = "sha256-lOWwOb3D1KYfknSb+0aDo0AKOcx8RruY44nTByPYEgI=";

  images = [
    {
      name = "topolvm";
      repo = "ghcr.io/topolvm/topolvm-with-sidecar";
      tag = "0.43.0";
      digest = "sha256:a64761f0f070d9f2f4f20358c7e2b2eb59cbfbdc02815fb6398dd4393a940984";
      sha256 = {
        amd64 = "sha256-wLZS+/8m8S99DiyEk15TDpRdb7oDgnKeM2H8/YaOO4s=";
        arm64 = "sha256-xcT4NiE+N5WO1mqBtqvb5NMcu3IJgyat0UL7zhA/dkc=";
      };
    }
  ];
}
