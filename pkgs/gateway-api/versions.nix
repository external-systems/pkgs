let
  releases."1.7.1" = import ./releases/1.7.1.nix;
  default = "1.7.1";
in
  {
    inherit releases default;
  }
  // releases.${default}
