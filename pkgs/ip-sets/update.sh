# shellcheck shell=bash
# Rewrite pkgs/ip-sets/cloudflare.json from Cloudflare's published list.
# Run from the repo root; review the diff: a range that goes away locks
# out what still uses it, a range that comes in is let through.
target=pkgs/ip-sets/cloudflare.json
[ -f "$target" ] || {
  echo "update-ip-sets: run from the pkgs repo root" >&2
  exit 1
}
new=$(mktemp)
trap 'rm -f "$new"' EXIT
curl --fail --silent --show-error --max-time 30 https://api.cloudflare.com/client/v4/ips \
  | jq --exit-status 'select(.success) | .result
      | select((.ipv4_cidrs | length) > 0 and (.ipv6_cidrs | length) > 0)
      | {ipv4: (.ipv4_cidrs | sort), ipv6: (.ipv6_cidrs | sort)}' > "$new"
cat "$new" > "$target"
echo "done: review with git diff $target"
