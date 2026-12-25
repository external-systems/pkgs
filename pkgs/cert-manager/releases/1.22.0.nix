# cert-manager chart v1.22.0: chart pin and airgap image set. `sha256`
# pins the dockerTools.pullImage output.
{
  appVersion = "1.22.0";
  chartUrl = "https://charts.jetstack.io/charts/cert-manager-v1.22.0.tgz";
  chartHash = "sha256-Migqd3rWpXGZYNyXkod1IL+iCd1TROJ/ZChg8ovRkwE=";

  images = [
    {
      name = "controller";
      repo = "quay.io/jetstack/cert-manager-controller";
      tag = "v1.22.0";
      digest = "sha256:cf1702d844d598bb53e8a4dd4effe4f841b3794859283f82fb8f450dd0e46802";
      sha256 = {
        amd64 = "sha256-VQ/IPqTYKRvt36NUlLZ1w6cdXht2R6O6P54MlmA7+Zw=";
        arm64 = "sha256-jJQXm6LJsEF5/Y38YSPmXcfutxE+p/W4HnVENEPZhj8=";
      };
    }
    {
      name = "webhook";
      repo = "quay.io/jetstack/cert-manager-webhook";
      tag = "v1.22.0";
      digest = "sha256:22153db422d5069ee492b77d62891e4b8b9ab9dd11f18eaee0ff24d4af89ee5b";
      sha256 = {
        amd64 = "sha256-u6JW2gHtAxaaT7rgy8l4oYIHg1SUpVKFIwXiYkXYw88=";
        arm64 = "sha256-0MLp3ejm8wzbLykVyv+TlwsJpmbLFt+4TGg1QXA3TIY=";
      };
    }
    {
      name = "cainjector";
      repo = "quay.io/jetstack/cert-manager-cainjector";
      tag = "v1.22.0";
      digest = "sha256:bdadc8b553f396f148ad62586b573f8faf47a1e4fc4891114374e1ac387aa7ca";
      sha256 = {
        amd64 = "sha256-cyYTl30sCmplEZzoKLKAGoWT2YR0finhJ7z6rmQ3cgg=";
        arm64 = "sha256-4LMs8HGUcmrUC6Bf14fmtfG4FcefrF9Oj/MegBkLO2A=";
      };
    }
    # not in the manifest as a container: the controller starts it for a
    # challenge over HTTP
    {
      name = "acmesolver";
      repo = "quay.io/jetstack/cert-manager-acmesolver";
      tag = "v1.22.0";
      digest = "sha256:e2ee200a9dbff9adc03965c64177513412deae42f7a5b838f75567b58c5b9cbb";
      sha256 = {
        amd64 = "sha256-Ycthe6008IXAIQwftmCthjvlUrjKswL0rK61xxxqnuY=";
        arm64 = "sha256-Z6Wng8ZHUuL27T2BVcsOBTI+eKvEpB2eQIMHsI5r87E=";
      };
    }
  ];
}
