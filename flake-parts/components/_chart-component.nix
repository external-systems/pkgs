# One pinned chart component, the Cilium way (flake-parts/components/cilium.nix),
# for TopoLVM and Hetzner's cloud controller manager and CSI driver:
# pinned charts -> committed base manifests (SPEC D26), plus the airgap
# image sets, every image a committed manifest references as a
# digest-pinned docker-archive tarball.
#
# Not a module itself (import-tree skips `_` files): a component file
# calls it with its name and gets the flake-parts module back. The pins
# live in pkgs/<name>/versions.nix (`releases` keyed by chart version,
# `default`, `k8sMinors`), the profile in pkgs/<name>/values.nix, a
# function of `{images, placeholders}`: unlike Cilium's, these charts name
# their images by tag, so the profile writes each pinned `tag@digest`.
#
# Outputs per release, suffixed with the version (dots -> underscores):
#   packages.manifest-<name>-<v>, packages.image-<name>-<image>-<v>,
#   packages.<name>-airgap-images-<v>,
#   checks.manifest-<name>-freshness-<v>, checks.<name>-airgap-completeness-<v>,
#   checks.<name>-placeholders-<v> (only with placeholders).
# The unsuffixed packages and lib.<name>.{manifest,imagePackageNames,
# airgapPackageName,render} mean the default release. The committed files
# are manifests/<name>/<version>.yaml (`nix run .#update-manifests`).
#
# Placeholders: a per-cluster fact the chart writes into the manifest (a
# cluster CIDR, a Secret name) is rendered as a sentinel string, never as
# a default that looks real. `lib.<name>.render {...}` returns the
# manifest text with every sentinel replaced (pure: the committed file is
# source, so no build at the consumer's eval); a manifest applied
# unrendered does not start, it never runs with a wrong value.
{
  name,
  namespace,
  releaseName ? name,
  # render argument -> sentinel string in the committed manifest
  placeholders ? {},
  # render arguments the consumer may leave out
  renderDefaults ? {},
  # render arguments of the placeholder check's sample render
  renderExample ? {},
  # more lib.<name> attributes (static facts of the profile)
  extraLib ? {},
}: {
  self,
  lib,
  ...
}: let
  dir = ../../pkgs + "/${name}";
  versions = import (dir + "/versions.nix");
  inherit (versions) releases;
  hasPlaceholders = placeholders != {};
  suffix = version: builtins.replaceStrings ["."] ["_"] version;
  committed = version: self + "/manifests/${name}/${version}.yaml";
  imagePackageNamesOf = version: map (img: "image-${name}-${img.name}-${suffix version}") releases.${version}.images;

  # The profile of one release: its images by name, each with the
  # `tag@digest` the chart values take.
  valuesOf = release:
    import (dir + "/values.nix") {
      inherit placeholders;
      images = builtins.listToAttrs (map (img: {
          inherit (img) name;
          value = img // {pinnedTag = "${img.tag}@${img.digest}";};
        })
        release.images);
    };

  # A sentinel that is a whole plain scalar (`name: SENTINEL`) becomes a
  # double-quoted string, so a port or a numeric network id stays a string
  # (an env value must be one); inside a longer string (`--cluster-cidr=`)
  # it becomes the bare value. replaceStrings takes the first pattern
  # that matches at a position, and the scalar form starts one character
  # earlier. Values are limited to characters that need no escaping.
  renderOf = version: args: let
    given = lib.mapAttrs (_: toString) (renderDefaults // args);
    names = builtins.attrNames placeholders;
    missing = builtins.filter (argument: !(given ? ${argument})) names;
    unknown = builtins.filter (argument: !(placeholders ? ${argument})) (builtins.attrNames args);
    unsafe = builtins.filter (argument: builtins.match "[A-Za-z0-9._:/,-]+" given.${argument} == null) names;
  in
    if missing != []
    then throw "pkgs: lib.${name}.render needs ${lib.concatStringsSep ", " missing}"
    else if unknown != []
    then throw "pkgs: lib.${name}.render does not know ${lib.concatStringsSep ", " unknown}; it takes ${lib.concatStringsSep ", " names}"
    else if unsafe != []
    then throw "pkgs: lib.${name}.render: ${lib.concatStringsSep ", " unsafe} must be letters, digits and . _ : / , - only"
    else
      builtins.replaceStrings
      (map (argument: " ${placeholders.${argument}}\n") names ++ map (argument: placeholders.${argument}) names)
      (map (argument: " \"${given.${argument}}\"\n") names ++ map (argument: given.${argument}) names)
      (builtins.readFile (committed version));

  releaseLib = version:
    {
      inherit version;
      manifest = committed version;
      imagePackageNames = imagePackageNamesOf version;
      airgapPackageName = "${name}-airgap-images-${suffix version}";
    }
    // lib.optionalAttrs hasPlaceholders {render = renderOf version;};
in {
  flake.lib = {
    manifestArtifacts = lib.mapAttrs' (version: _:
      lib.nameValuePair "${name}-${suffix version}" {
        package = "manifest-${name}-${suffix version}";
        path = "${name}/${version}.yaml";
      })
    releases;
    ${name} =
      {
        inherit (versions) default;
        inherit namespace;
        versions = builtins.attrNames releases;
        # The outputs of one release: release "<version>" -> { version,
        # manifest, imagePackageNames, airgapPackageName } and, with
        # placeholders, render.
        release = version:
          if releases ? ${version}
          then releaseLib version
          else throw "pkgs: no ${name} release ${version}; shipped: ${lib.concatStringsSep ", " (builtins.attrNames releases)}";
      }
      # The default release, flat.
      // removeAttrs (releaseLib versions.default) ["version"]
      // lib.optionalAttrs hasPlaceholders {inherit placeholders renderDefaults;}
      // extraLib;
  };

  perSystem = {pkgs, ...}: let
    arch =
      if pkgs.stdenv.hostPlatform.isx86_64
      then "amd64"
      else if pkgs.stdenv.hostPlatform.isAarch64
      then "arm64"
      else throw "unsupported ${name} airgap system ${pkgs.stdenv.hostPlatform.system}";

    perRelease = version: release: let
      s = suffix version;
      chart = pkgs.fetchurl {
        url = release.chartUrl;
        hash = release.chartHash;
      };
      rendered = self.lib.renderChart pkgs {
        inherit name namespace releaseName chart;
        values = valuesOf release;
        kubeVersion = self.lib.versions.kubernetes;
        # These charts copy upstream RBAC files written in flow style.
        blockStyle = true;
      };
      imageTarballs = builtins.listToAttrs (map (img: {
          name = "image-${name}-${img.name}-${s}";
          value = pkgs.dockerTools.pullImage {
            sha256 = img.sha256.${arch};
            imageName = img.repo;
            imageDigest = img.digest;
            finalImageName = img.repo;
            finalImageTag = img.tag;
            os = "linux";
            inherit arch;
          };
        })
        release.images);
    in {
      packages =
        {
          "manifest-${name}-${s}" = rendered;
          "${name}-airgap-images-${s}" = pkgs.runCommand "${name}-airgap-images-${s}" {} ''
            mkdir -p $out
            ${builtins.concatStringsSep "\n" (map (img: "ln -s ${imageTarballs."image-${name}-${img.name}-${s}"} $out/${name}-${img.name}-${img.tag}.tar") release.images)}
          '';
        }
        // imageTarballs;
      checks =
        {
          # No chart-generated certificate or random value in these
          # profiles: a render is deterministic and the committed manifest
          # must match a fresh one byte for byte.
          "manifest-${name}-freshness-${s}" = self.lib.manifestFreshnessCheck pkgs {
            name = "manifest-${name}-${s}";
            committed = committed version;
            inherit rendered;
          };
          # Every image reference in the committed manifest must be
          # digest-pinned and in the pinned airgap set, and the reverse.
          "${name}-airgap-completeness-${s}" = pkgs.runCommand "${name}-airgap-completeness-${s}" {} ''
            grep -oE '^[[:space:]-]*image:[[:space:]]*"?[^"[:space:]]+' ${committed version} \
              | sed -E 's/^[[:space:]-]*image:[[:space:]]*"?//' | sort -u > manifest-images
            if grep -v '@sha256:' manifest-images; then
              echo "the committed manifest of ${name} ${version} references images without a digest (above)" >&2
              exit 1
            fi
            cat > pinned-images <<EOF
            ${builtins.concatStringsSep "\n" (map (img: "${img.repo}:${img.tag}@${img.digest}") release.images)}
            EOF
            sort -u -o pinned-images pinned-images
            if ! diff -u manifest-images pinned-images; then
              echo "pkgs/${name}/releases/${version}.nix images do not match the committed manifest's image references" >&2
              exit 1
            fi
            touch $out
          '';
        }
        // lib.optionalAttrs hasPlaceholders {
          # The committed manifest holds exactly the declared sentinels,
          # and a render leaves none and is still YAML.
          "${name}-placeholders-${s}" =
            pkgs.runCommand "${name}-placeholders-${s}" {
              nativeBuildInputs = [pkgs.yq-go];
              sample = pkgs.writeText "${name}-${s}-sample.yaml" (renderOf version renderExample);
            } ''
              grep -oE 'ORG_PKGS_PLACEHOLDER_[A-Z_]+' ${committed version} | sort -u > found
              cat > declared <<EOF
              ${builtins.concatStringsSep "\n" (builtins.attrValues placeholders)}
              EOF
              sort -u -o declared declared
              if ! diff -u found declared; then
                echo "the sentinels in the committed manifest of ${name} ${version} are not the declared placeholders" >&2
                exit 1
              fi
              if grep -n 'ORG_PKGS_PLACEHOLDER' "$sample"; then
                echo "lib.${name}.render left a sentinel (above)" >&2
                exit 1
              fi
              yq eval -N '.kind' "$sample" > /dev/null
              touch $out
            '';
        };
    };

    all = lib.mapAttrsToList perRelease releases;
    defaultSuffix = suffix versions.default;
    merged = {
      packages = lib.mergeAttrsList (map (r: r.packages) all);
      checks = lib.mergeAttrsList (map (r: r.checks) all);
    };
  in {
    # The unsuffixed outputs alias the default release.
    packages =
      merged.packages
      // {
        "manifest-${name}" = merged.packages."manifest-${name}-${defaultSuffix}";
        "${name}-airgap-images" = merged.packages."${name}-airgap-images-${defaultSuffix}";
      }
      // builtins.listToAttrs (map (img: {
          name = "image-${name}-${img.name}";
          value = merged.packages."image-${name}-${img.name}-${defaultSuffix}";
        })
        releases.${versions.default}.images);
    inherit (merged) checks;
  };
}
