# cert-manager component pins: the chart and its images. The profile is
# values.nix. `releases` is keyed by version without the chart's `v`,
# `default` names the newest; the flat attributes are the default release.
let
  releases."1.22.0" = import ./releases/1.22.0.nix;
  default = "1.22.0";
in
  {
    inherit releases default;
    chartVersion = default;
  }
  // releases.${default}
