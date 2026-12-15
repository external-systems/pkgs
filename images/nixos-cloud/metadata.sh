# shellcheck shell=bash
# Reads the server's metadata document once and applies three things:
# root's SSH keys (only when root has none), the static public IPv6 as a
# runtime networkd file, and the hostname. Runs at every boot: the IPv6
# address lives in /run.

path=/hetzner/v1/metadata
state=/run/hcloud-metadata
doc=$state/metadata.yaml
network=/run/systemd/network/90-hcloud-public.network
keys=/root/.ssh/authorized_keys

mkdir -p "$state"

# Real network cards (they have a device behind them), by name.
cards() {
  local dir
  for dir in /sys/class/net/*; do
    if [ -e "$dir/device" ]; then
      basename "$dir"
    fi
  done
}

get() {
  curl --fail --silent --show-error --max-time 5 --output "$doc.new" "$@" \
    && mv "$doc.new" "$doc"
}

# The addresses Hetzner's own cloud-init datasource asks, in its order:
# IPv6 link-local on each card, then IPv4. A server without public IPv4
# has no IPv4 route, so from the second round on (DHCP had its chance)
# the request borrows a link-local IPv4 address, which is what Hetzner's
# first cloud-init datasource did. $1 is the round.
fetch() {
  local card
  for card in $(cards); do
    if get --interface "$card" "http://[fe80::a9fe:a9fe%25$card]$path"; then
      echo "metadata from fe80::a9fe:a9fe on $card"
      return 0
    fi
  done
  if get "http://169.254.169.254$path"; then
    echo "metadata from 169.254.169.254"
    return 0
  fi
  if [ "$1" -ge 2 ]; then
    for card in $(cards); do
      ip address add 169.254.0.1/16 dev "$card" scope link 2>/dev/null || continue
      if get --interface "$card" "http://169.254.169.254$path"; then
        ip address del 169.254.0.1/16 dev "$card"
        echo "metadata from 169.254.169.254 on $card, link-local"
        return 0
      fi
      ip address del 169.254.0.1/16 dev "$card"
    done
  fi
  return 1
}

round=1
until fetch "$round" 2>"$state/error"; do
  round=$((round + 1))
  if [ "$round" -gt 20 ]; then
    echo "no answer from the metadata service:" >&2
    cat "$state/error" >&2
    exit 1
  fi
  sleep 3
done

# Never replace keys that are already there: after the first boot the
# file belongs to the admin (or to the machine's configuration).
if [ ! -s "$keys" ]; then
  yq '.["public-keys"] // [] | .[]' "$doc" | grep -E '^(ssh|ecdsa|sk)-' >"$state/keys" || true
  if [ -s "$state/keys" ]; then
    install -d -m 700 /root/.ssh
    install -m 600 "$state/keys" "$keys"
    echo "installed $(wc -l <"$state/keys") SSH key(s) for root"
  else
    echo "the server was created without an SSH key: no key for root" >&2
  fi
fi

# Hetzner routes a /64 to the server and announces nothing: no router
# advertisement, no DHCPv6. The address and gateway are in the metadata's
# network-config (cloud-init format, version 1).
public='.["network-config"].config[] | select(.type == "physical")'
static="$public | .subnets[] | select(.type == \"static\" and .ipv6 == true)"
# Only characters of a MAC or IP address reach the networkd file.
clean() {
  grep -E '^[0-9A-Fa-f:./]+$' || true
}
mac=$(yq "$public | .mac_address" "$doc" | clean | head -n 1)
if [ -n "$mac" ]; then
  {
    printf '[Match]\nMACAddress=%s\n\n[Network]\nDHCP=ipv4\n' "$mac"
    yq "$static | .address" "$doc" | clean | sed 's/^/Address=/'
    yq "$static | .gateway" "$doc" | clean | sed 's/^/Gateway=/'
    {
      yq "$static | .dns_nameservers // [] | .[]" "$doc"
      yq '.["network-config"].config[] | select(.type == "nameserver") | .address | .[]' "$doc"
    } | clean | sed 's/^/DNS=/'
  } >"$state/network"
  if ! cmp --silent "$state/network" "$network"; then
    install -D -m 644 "$state/network" "$network"
    networkctl reload
    echo "configured the public network card $mac"
  fi
fi

name=$(yq '.hostname // ""' "$doc" | grep -E '^[A-Za-z0-9.-]+$' || true)
if [ -n "$name" ]; then
  hostnamectl hostname --transient "$name" || true
fi
