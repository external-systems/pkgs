# nixpkgs' Headscale at the 0.30 beta, beside `headscale` and never in
# its place: 0.30 migrates the database on its first start and cannot go
# back, so a machine must ask for it by name. Drop this once the pinned
# nixpkgs ships 0.30.
{
  buildGo127Module,
  fetchFromGitHub,
  fetchurl,
  go_1_27,
  headscale,
}: let
  source = import ./source.nix;
  # 0.30 needs Go 1.27.5 and the pinned nixpkgs has 1.27.4. Drop this
  # override once it has 1.27.5.
  go = go_1_27.overrideAttrs (finalAttrs: _: {
    version = "1.27.5";
    src = fetchurl {
      url = "https://go.dev/dl/go${finalAttrs.version}.src.tar.gz";
      hash = "sha256-cri6xmlmaxpycG8HA7q/iTbzFhg6/UzcR5rbKlmzR3k=";
    };
  });
in
  (headscale.override {
    buildGo127Module = buildGo127Module.override {inherit go;};
  })
  .overrideAttrs (finalAttrs: old: {
    inherit (source) version vendorHash;

    src = fetchFromGitHub {
      owner = "juanfont";
      repo = "headscale";
      tag = "v${finalAttrs.version}";
      inherit (source) hash;
    };

    # nixpkgs' test runs the 0.29 command line.
    passthru = removeAttrs old.passthru ["tests"];
  })
