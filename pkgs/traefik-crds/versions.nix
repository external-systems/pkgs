let
  releases."3.8.3" = import ./releases/3.8.3.nix;
  default = "3.8.3";
in
  {
    inherit releases default;
  }
  // releases.${default}
