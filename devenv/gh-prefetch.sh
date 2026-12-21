# shellcheck shell=bash
# gh-prefetch <source.drv>...: put a GitHub source into the Nix store
# when GitHub rate-limits its anonymous download (HTTP 429 in a build).
#
# A fixed-output source (fetchFromGitHub, fetchurl of a github.com URL)
# is downloaded by curl inside the build sandbox, with no token, so
# GitHub limits it per address. This downloads the same file with the
# token github-public-read (read-only, public repositories only), over
# the API for archives, and adds it with the exact hash the derivation
# expects: Nix refuses anything else, so the token cannot change what is
# built. The new path then reaches attic's dev cache by watch-store, and
# no machine downloads it again.
#
# The argument is the source .drv a failed build names
# ("Cannot build '/nix/store/...-source.drv'"). The token comes from
# 1Password through varlock (gh-prefetch.env.schema), for this command
# only. The devenv script sets GH_PREFETCH_SCHEMA and puts varlock, jq,
# curl and nix on PATH.
set -euo pipefail

if [ $# -eq 0 ]; then
  echo "usage: gh-prefetch <source.drv>... (the derivation a 429 build failure names)" >&2
  exit 2
fi

# Once, for every argument: the token exists only inside this run.
if [ -z "${GITHUB_PUBLIC_READ:-}" ]; then
  exec varlock run --path "$GH_PREFETCH_SCHEMA" -- bash "$0" "$@"
fi

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

for drv in "$@"; do
  echo "== $drv"
  json="$(nix derivation show "$drv" | jq '(.derivations // .) | to_entries[0].value')"
  attrs="$(jq '(.structuredAttrs // .env)' <<<"$json")"
  out="$(nix-store --query --outputs "$drv")"
  if nix path-info "$out" >/dev/null 2>&1; then
    echo "already in the store: $out"
    continue
  fi
  name="$(jq -r .name <<<"$attrs")"
  hash="$(jq -r .outputHash <<<"$attrs")"
  mode="$(jq -r '.outputHashMode // "flat"' <<<"$attrs")"
  url="$(jq -r '(.urls // [.url])[0] // empty' <<<"$attrs")"
  if [ -z "$url" ] || [ "$hash" = null ]; then
    echo "gh-prefetch: $drv is no fixed-output download" >&2
    exit 1
  fi
  case "$hash" in
    sha256-*) ;;
    *) hash="$(nix hash convert --hash-algo sha256 --to sri "$hash")" ;;
  esac

  # Archives over the API (its own, authenticated limit); other GitHub
  # files as they are, with the token. Nothing else gets the token.
  if [[ $url =~ ^https://github\.com/([^/]+)/([^/]+)/archive/(refs/(tags|heads)/)?(.+)\.(tar\.gz|zip)$ ]]; then
    kind=tarball
    if [ "${BASH_REMATCH[6]}" = zip ]; then kind=zipball; fi
    fetch="https://api.github.com/repos/${BASH_REMATCH[1]}/${BASH_REMATCH[2]}/$kind/${BASH_REMATCH[5]}"
  elif [[ $url =~ ^https://(github\.com|raw\.githubusercontent\.com|objects\.githubusercontent\.com)/ ]]; then
    fetch="$url"
  else
    echo "gh-prefetch: $url is not on GitHub; this tool only sends its token there" >&2
    exit 1
  fi

  file="$work/$name"
  echo "downloading $fetch"
  printf 'Authorization: Bearer %s\n' "$GITHUB_PUBLIC_READ" |
    curl -fsSL --retry 3 -H @- -o "$file" "$fetch"

  unpack=()
  if [ "$mode" = recursive ] || [ "$mode" = nar ]; then unpack=(--unpack); fi
  if ! nix store prefetch-file "${unpack[@]}" --name "$name" --expected-hash "$hash" "file://$file"; then
    echo "gh-prefetch: the download does not hash to $hash (a postFetch step, or another archive layout): nothing added" >&2
    exit 1
  fi
  nix path-info "$out" >/dev/null
  echo "added: $out"
done
