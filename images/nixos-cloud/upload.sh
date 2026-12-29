# shellcheck shell=bash
# Uploads a built image to Hetzner Cloud as a snapshot, or prunes old
# ones. Builds nothing. The wrapper sets defaultRelease and defaultRev.

name=nixos

usage() {
  cat <<'USAGE'
nixos-image-hcloud-upload: the org's NixOS image as a Hetzner Cloud snapshot.

  nixos-image-hcloud-upload [--name N] [--release R] [--rev REV] <image> <x86|arm> [-- <hcloud-upload-image flags>]
  nixos-image-hcloud-upload --prune [--name N] [--keep N] <x86|arm>

  <image>      the image file, or the directory `nix build .#nixos-image-hcloud` made
  --name N     which image this is, the label `org-image` (default: nixos,
               the base image, which stacks look for). Give any other
               image its own: --prune only sees images of one name.
  --release R  NixOS release for the label `release` (default: this flake's)
  --rev REV    commit for the label `rev` (default: this flake's, none on a dirty tree)
  --prune      delete this architecture's images, keeping the newest N
  --keep N     images to keep (default 3)

Needs HCLOUD_TOKEN in the environment: run it inside the stack's
credentials (`varlock run -- nixos-image-hcloud-upload ...`). The upload
goes through a temporary server (hcloud-upload-image), which costs a
little. Prints the id of the new image on stdout.

Labels: org-image=<N>, arch=<x86|arm>, release=<R>, rev=<REV>.
USAGE
}

fail() {
  echo "nixos-image-hcloud-upload: $1" >&2
  exit 1
}

release=${defaultRelease?}
rev=${defaultRev?}
prune=false
keep=3
positional=()
while [ $# -gt 0 ]; do
  case $1 in
    --help | -h)
      usage
      exit 0
      ;;
    --name)
      name=${2:?--name needs a value}
      shift 2
      ;;
    --release)
      release=${2:?--release needs a value}
      shift 2
      ;;
    --rev)
      rev=${2:?--rev needs a value}
      shift 2
      ;;
    --keep)
      keep=${2:?--keep needs a value}
      shift 2
      ;;
    --prune)
      prune=true
      shift
      ;;
    --)
      shift
      break
      ;;
    -*) fail "unknown flag $1 (see --help)" ;;
    *)
      positional+=("$1")
      shift
      ;;
  esac
done

case $name in
  *[!A-Za-z0-9._-]*) fail "'$name' is not a valid label value" ;;
esac
selector=org-image=$name

images() {
  hcloud image list --type snapshot --selector "$selector,arch=$1" \
    --sort created:desc --output noheader --output columns=id
}

checkArch() {
  case $1 in
    x86 | arm) ;;
    *) fail "architecture must be x86 or arm, got '$1'" ;;
  esac
}

needToken() {
  [ -n "${HCLOUD_TOKEN:-}" ] || fail "HCLOUD_TOKEN is not set: run inside \`varlock run --\`"
}

if $prune; then
  [ ${#positional[@]} -eq 1 ] || fail "--prune takes one architecture (see --help)"
  arch=${positional[0]}
  checkArch "$arch"
  case $keep in
    '' | *[!0-9]* | 0) fail "--keep must be a number, 1 or more" ;;
  esac
  needToken
  mapfile -t ids < <(images "$arch")
  old=("${ids[@]:keep}")
  echo "$arch: ${#ids[@]} image(s), keeping $keep, deleting ${#old[@]}" >&2
  for id in "${old[@]}"; do
    hcloud image delete "$id" >&2
    echo "$id"
  done
  exit 0
fi

[ ${#positional[@]} -eq 2 ] || fail "expected <image> <x86|arm> (see --help)"
image=${positional[0]}
arch=${positional[1]}
checkArch "$arch"

if [ -d "$image" ]; then
  mapfile -t found < <(find -L "$image" -maxdepth 1 -type f -name '*.raw.*')
  [ ${#found[@]} -eq 1 ] || fail "expected one *.raw.<compression> file in $image, found ${#found[@]}"
  image=${found[0]}
fi
[ -f "$image" ] || fail "no image file at $image"
case $image in
  *.zst) compression=zstd ;;
  *.xz) compression=xz ;;
  *.bz2) compression=bz2 ;;
  *) fail "cannot tell the compression of $image (expected .zst, .xz or .bz2)" ;;
esac

# A label value: letters, digits, dot, dash, underscore.
for value in "$release" "$rev"; do
  case $value in
    *[!A-Za-z0-9._-]*) fail "'$value' is not a valid label value" ;;
  esac
done
labels="$selector,arch=$arch"
description="NixOS"
[ "$name" = nixos ] || description+=" $name"
if [ -n "$release" ]; then
  labels+=",release=$release"
  description+=" $release"
fi
description+=" $arch"
if [ -n "$rev" ]; then
  labels+=",rev=$rev"
  description+=" ($rev)"
fi

needToken
echo "uploading $image as $arch with labels $labels" >&2
hcloud-upload-image upload --image-path "$image" --architecture "$arch" \
  --compression "$compression" --labels "$labels" --description "$description" "$@" >&2

# hcloud-upload-image only logs the id; ask for the newest image with
# our labels.
mapfile -t ids < <(images "$arch")
id=${ids[0]:-}
[ -n "$id" ] || fail "the upload ended but no image with the labels $selector,arch=$arch exists"
echo "$id"
