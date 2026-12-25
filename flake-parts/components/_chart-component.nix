# One pinned manifest component, the Cilium way
# (flake-parts/components/cilium.nix), for TopoLVM, the snapshot
# controller and Hetzner's cloud controller manager and CSI driver:
# pinned charts -> committed base manifests (SPEC D26), plus the airgap
# image sets, every image a committed manifest references as a
# digest-pinned docker-archive tarball.
#
# Not a module itself (import-tree skips `_` files): a component file
# calls it with its name and gets the flake-parts module back. The pins
# live in pkgs/<name>/versions.nix (`releases` keyed by version,
# `default`), the profile in pkgs/<name>/values.nix, a function of
# `{images, placeholders, features}`: unlike Cilium's, these charts name
# their images by tag, so the profile writes each pinned `tag@digest`.
#
# Outputs per release, suffixed with the version (dots -> underscores):
#   packages.manifest-<name>-<v>, packages.image-<name>-<image>-<v>,
#   packages.<name>-airgap-images-<v>,
#   checks.manifest-<name>-freshness-<v>, checks.<name>-airgap-completeness-<v>,
#   checks.<name>-placeholders-<v> (with placeholders),
#   checks.<name>-contract-<v> (with a contract).
# The unsuffixed packages and lib.<name>.{manifest,imagePackageNames,
# airgapPackageName,render} mean the default release. The committed files
# are manifests/<name>/<version>.yaml (`nix run .#update-manifests`).
# A release with `images = []` (CRDs: _crds.nix) has no airgap outputs.
#
# Features: a part of the chart one cluster wants and another does not
# (`features = ["scheduler" "snapshots"]`). Helm changes lines inside
# shared objects for them, so nothing is filtered out of one file: every
# combination is rendered and committed as a variant,
# manifests/<name>/<version>[-<feature>...].yaml (the plain file has
# none on), each with its own package (manifest-<name>-<feature>...-<v>)
# and its own checks (<name>-<feature>...-<check>-<v>).
# `lib.<name>.render { <feature> = true; }` picks the file.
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
  # feature names; values.nix gets `features`, one boolean per name
  features ? [],
  # render argument -> sentinel string in the committed manifest; an
  # attrset, or a function of `features` when a feature adds some
  placeholders ? {},
  # render arguments the consumer may leave out
  renderDefaults ? {},
  # render arguments of the placeholder check's sample render
  renderExample ? {},
  # A render that is not a chart: `{pkgs, release, images}` -> the
  # manifest derivation (the release then needs no chartUrl).
  renderManifest ? null,
  # The profile's contract with the consumer: `contract.lines` are lines
  # every committed variant must hold (whole line, leading spaces and a
  # list dash aside); of every `contract.once` text, exactly one line
  # may hold it. checks.<name>-contract-<v>.
  contract ? {},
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
  suffix = version: builtins.replaceStrings ["."] ["_"] version;
  imagePackageNamesOf = version: map (img: "image-${name}-${img.name}-${suffix version}") releases.${version}.images;

  # Every combination of features: { flags = {<feature> = bool;}; tag =
  # "" or "<feature>-<feature>" (the names in order); }.
  variants =
    map (flags: {
      inherit flags;
      tag = lib.concatStringsSep "-" (builtins.filter (feature: flags.${feature}) (builtins.attrNames flags));
    })
    (lib.cartesianProduct (lib.genAttrs features (_: [false true])));
  dash = tag: lib.optionalString (tag != "") "-${tag}";
  variantOf = flags: lib.findFirst (variant: variant.flags == flags) (throw "pkgs: ${name}: no such variant") variants;
  committed = version: tag: self + "/manifests/${name}/${version}${dash tag}.yaml";
  placeholdersOf = flags:
    if builtins.isFunction placeholders
    then placeholders flags
    else placeholders;
  allPlaceholders = lib.mergeAttrsList (map (variant: placeholdersOf variant.flags) variants);
  hasPlaceholders = allPlaceholders != {};

  # The images of one release by name, each with the `tag@digest` the
  # chart values take.
  imagesOf = release:
    builtins.listToAttrs (map (img: {
        inherit (img) name;
        value = img // {pinnedTag = "${img.tag}@${img.digest}";};
      })
      release.images);

  # A sentinel that is a whole plain scalar (`name: SENTINEL`) becomes a
  # double-quoted string, so a port or a numeric network id stays a string
  # (an env value must be one); inside a longer string (`--cluster-cidr=`)
  # it becomes the bare value. replaceStrings takes the first pattern
  # that matches at a position, and the scalar form starts one character
  # earlier. Values are limited to characters that need no escaping
  # (base64 included).
  renderOf = version: args: let
    flags = lib.genAttrs features (feature: args.${feature} or false);
    wanted = placeholdersOf flags;
    given = lib.mapAttrs (_: toString) (lib.filterAttrs (argument: _: wanted ? ${argument}) renderDefaults // removeAttrs args features);
    names = builtins.attrNames wanted;
    missing = builtins.filter (argument: !(given ? ${argument})) names;
    unknown = builtins.filter (argument: !(wanted ? ${argument})) (builtins.attrNames given);
    notBool = builtins.filter (feature: !(builtins.isBool flags.${feature})) features;
    unsafe = builtins.filter (argument: builtins.match "[A-Za-z0-9._:/,+=-]+" given.${argument} == null) names;
  in
    if notBool != []
    then throw "pkgs: lib.${name}.render: ${lib.concatStringsSep ", " notBool} must be true or false"
    else if missing != []
    then throw "pkgs: lib.${name}.render needs ${lib.concatStringsSep ", " missing}"
    else if unknown != []
    then throw "pkgs: lib.${name}.render does not take ${lib.concatStringsSep ", " unknown} here; with these features it takes ${lib.concatStringsSep ", " (features ++ names)}"
    else if unsafe != []
    then throw "pkgs: lib.${name}.render: ${lib.concatStringsSep ", " unsafe} must be letters, digits and . _ : / , + = - only"
    else
      builtins.replaceStrings
      (map (argument: " ${wanted.${argument}}\n") names ++ map (argument: wanted.${argument}) names)
      (map (argument: " \"${given.${argument}}\"\n") names ++ map (argument: given.${argument}) names)
      (builtins.readFile (committed version (variantOf flags).tag));

  releaseLib = version:
    {
      inherit version;
      # the plain variant (no feature on)
      manifest = committed version "";
      imagePackageNames = imagePackageNamesOf version;
    }
    // lib.optionalAttrs (releases.${version}.images != []) {
      airgapPackageName = "${name}-airgap-images-${suffix version}";
    }
    // lib.optionalAttrs (hasPlaceholders || features != []) {render = renderOf version;};
in {
  flake.lib = {
    manifestArtifacts = builtins.listToAttrs (lib.concatMap (version:
      map (variant:
        lib.nameValuePair "${name}${dash variant.tag}-${suffix version}" {
          package = "manifest-${name}${dash variant.tag}-${suffix version}";
          path = "${name}/${version}${dash variant.tag}.yaml";
        })
      variants) (builtins.attrNames releases));
    ${name} =
      {
        inherit (versions) default;
        inherit namespace;
        versions = builtins.attrNames releases;
        # The outputs of one release: release "<version>" -> { version,
        # manifest, imagePackageNames, airgapPackageName } and, with
        # placeholders or features, render.
        release = version:
          if releases ? ${version}
          then releaseLib version
          else throw "pkgs: no ${name} release ${version}; shipped: ${lib.concatStringsSep ", " (builtins.attrNames releases)}";
      }
      # The default release, flat.
      // removeAttrs (releaseLib versions.default) ["version"]
      // lib.optionalAttrs hasPlaceholders {
        placeholders = allPlaceholders;
        inherit renderDefaults;
      }
      // lib.optionalAttrs (features != []) {inherit features;}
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
      renderedOf = flags:
        if renderManifest != null
        then
          renderManifest {
            inherit pkgs release;
            images = imagesOf release;
          }
        else
          self.lib.renderChart pkgs {
            inherit name namespace releaseName;
            chart = pkgs.fetchurl {
              url = release.chartUrl;
              hash = release.chartHash;
            };
            values = import (dir + "/values.nix") {
              placeholders = placeholdersOf flags;
              features = flags;
              images = imagesOf release;
            };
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

      checksOf = variant: let
        inherit (variant) tag;
        file = committed version tag;
        label = "${name}${dash tag} ${version}";
        wanted = placeholdersOf variant.flags;
      in
        {
          # No chart-generated certificate or random value in these
          # profiles: a render is deterministic and the committed manifest
          # must match a fresh one byte for byte.
          "manifest-${name}${dash tag}-freshness-${s}" = self.lib.manifestFreshnessCheck pkgs {
            name = "manifest-${name}${dash tag}-${s}";
            committed = file;
            rendered = renderedOf variant.flags;
          };
        }
        // lib.optionalAttrs (release.images != []) {
          # Every image reference in the committed manifest must be
          # digest-pinned and in the pinned airgap set, and the reverse.
          "${name}${dash tag}-airgap-completeness-${s}" = pkgs.runCommand "${name}${dash tag}-airgap-completeness-${s}" {} ''
            # a controller may take an image it starts itself as an argument
            {
              grep -oE '^[[:space:]-]*image:[[:space:]]*"?[^"[:space:]]+' ${file} \
                | sed -E 's/^[[:space:]-]*image:[[:space:]]*"?//'
              grep -oE -- '--[a-z0-9-]+-image=[^"[:space:]]+' ${file} | sed 's/^[^=]*=//' || true
            } | sort -u > manifest-images
            if grep -v '@sha256:' manifest-images; then
              echo "the committed manifest of ${label} references images without a digest (above)" >&2
              exit 1
            fi
            cat > pinned-images <<EOF
            ${builtins.concatStringsSep "\n" (map (img: "${img.repo}:${img.tag}@${img.digest}") release.images)}
            EOF
            sort -u -o pinned-images pinned-images
            if ! diff -u manifest-images pinned-images; then
              echo "pkgs/${name}/releases/${version}.nix images do not match the image references of ${label}" >&2
              exit 1
            fi
            touch $out
          '';
        }
        // lib.optionalAttrs (contract != {}) {
          "${name}${dash tag}-contract-${s}" =
            pkgs.runCommand "${name}${dash tag}-contract-${s}" {
              lines = pkgs.writeText "${name}-contract-lines" (lib.concatLines (contract.lines or []));
              once = pkgs.writeText "${name}-contract-once" (lib.concatLines (contract.once or []));
            } ''
              sed -E 's/^[[:space:]]*(- )?//' ${file} > stripped
              bad=0
              while IFS= read -r line; do
                if ! grep -qxF -- "$line" stripped; then
                  echo "the committed manifest of ${label} lacks the line: $line" >&2
                  bad=1
                fi
              done < "$lines"
              while IFS= read -r text; do
                count="$(grep -cF -- "$text" stripped || true)"
                if [ "$count" != 1 ]; then
                  echo "the committed manifest of ${label} holds '$text' $count times, not once" >&2
                  bad=1
                fi
              done < "$once"
              [ "$bad" = 0 ]
              touch $out
            '';
        }
        // lib.optionalAttrs hasPlaceholders {
          # The committed manifest holds exactly the sentinels declared
          # for its variant, and a render leaves none and is still YAML.
          "${name}${dash tag}-placeholders-${s}" =
            pkgs.runCommand "${name}${dash tag}-placeholders-${s}" {
              nativeBuildInputs = [pkgs.yq-go];
              sample = pkgs.writeText "${name}${dash tag}-${s}-sample.yaml" (renderOf version (variant.flags // lib.filterAttrs (argument: _: wanted ? ${argument}) renderExample));
              declared = pkgs.writeText "${name}${dash tag}-${s}-declared" (lib.concatLines (lib.sort builtins.lessThan (lib.unique (builtins.attrValues wanted))));
            } ''
              { grep -oE 'ORG_PKGS_PLACEHOLDER_[A-Z_]+' ${file} || true; } | sort -u > found
              if ! diff -u found "$declared"; then
                echo "the sentinels in the committed manifest of ${label} are not the declared placeholders" >&2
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
    in {
      packages =
        lib.optionalAttrs (release.images != []) {
          "${name}-airgap-images-${s}" = pkgs.runCommand "${name}-airgap-images-${s}" {} ''
            mkdir -p $out
            ${builtins.concatStringsSep "\n" (map (img: "ln -s ${imageTarballs."image-${name}-${img.name}-${s}"} $out/${name}-${img.name}-${img.tag}.tar") release.images)}
          '';
        }
        // imageTarballs
        // builtins.listToAttrs (map (variant: lib.nameValuePair "manifest-${name}${dash variant.tag}-${s}" (renderedOf variant.flags)) variants);
      checks = lib.mergeAttrsList (map checksOf variants);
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
      // lib.optionalAttrs (releases.${versions.default}.images != []) {
        "${name}-airgap-images" = merged.packages."${name}-airgap-images-${defaultSuffix}";
      }
      // builtins.listToAttrs (map (variant: lib.nameValuePair "manifest-${name}${dash variant.tag}" merged.packages."manifest-${name}${dash variant.tag}-${defaultSuffix}") variants)
      // builtins.listToAttrs (map (img: {
          name = "image-${name}-${img.name}";
          value = merged.packages."image-${name}-${img.name}-${defaultSuffix}";
        })
        releases.${versions.default}.images);
    inherit (merged) checks;
  };
}
