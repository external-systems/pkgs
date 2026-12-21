# shellcheck shell=bash
# deploy [--switch] <machine>...: the org's way a clan machine changes,
# one machine at a time, in the order given. Per machine:
#   1. build its system here (attic as cache); a failure stops before
#      anything changes
#   2. default: clan vars upload, nixos-rebuild boot (built here), reboot,
#      wait for a new boot. --switch: clan machines update
#      --build-host localhost (vars upload and switch, no reboot)
#   3. check it runs the system just built, or stop before the next
# Never `clan machines install` (it formats the disk). The machine's
# address and SSH options come from its clan deploy address, where the
# clan CLI reads it (the inventory's deploy.targetHost, else the
# machine's clan.core.networking.targetHost; user@host?Option=value&...),
# so the key it names is the one ssh offers.
# The devenv script puts nix, jq, nixos-rebuild, ssh and `clan` on PATH.
set -euo pipefail

mode=boot
if [ "${1:-}" = --switch ]; then
  mode=switch
  shift
fi
if [ $# -eq 0 ]; then
  echo "usage: deploy [--switch] <machine>... (one at a time, in the order given)" >&2
  exit 2
fi
cd "$DEVENV_ROOT"

for m in "$@"; do
  echo "== $m: build"
  built="$(nix build --no-link --print-out-paths ".#nixosConfigurations.$m.config.system.build.toplevel")"

  address="$(nix eval --raw ".#clan.inventory.machines.$m.deploy.targetHost" 2>/dev/null || true)"
  if [ -z "$address" ]; then
    address="$(nix eval --raw ".#nixosConfigurations.$m.config.clan.core.networking.targetHost" 2>/dev/null || true)"
  fi
  if [ -z "$address" ]; then
    echo "deploy: $m has no deploy address (inventory deploy.targetHost or clan.core.networking.targetHost)" >&2
    exit 1
  fi
  target="${address%%\?*}"
  sshopts=(-o ConnectTimeout=10)
  if [ "$target" != "$address" ]; then
    IFS='&' read -ra pairs <<<"${address#*\?}"
    for pair in "${pairs[@]}"; do
      sshopts+=(-o "$pair")
    done
  fi
  export NIX_SSHOPTS="${sshopts[*]}"
  # The remote command is meant to be built here: fixed words only.
  # shellcheck disable=SC2029
  remote() { ssh "${sshopts[@]}" "$target" "$@"; }

  if [ "$mode" = switch ]; then
    echo "== $m: clan machines update (switch)"
    clan machines update "$m" --build-host localhost
    running="$(remote readlink /run/current-system)"
  else
    # A reboot of the machine this runs on would end the deploy halfway.
    if [ "$(remote cat /etc/machine-id)" = "$(cat /etc/machine-id 2>/dev/null)" ]; then
      echo "deploy: $m is this machine; use --switch, or boot it yourself" >&2
      exit 1
    fi
    echo "== $m: clan vars upload"
    clan vars upload "$m"
    echo "== $m: nixos-rebuild boot"
    nixos-rebuild boot --flake ".#$m" --target-host "$target"
    echo "== $m: reboot"
    boot="$(remote cat /proc/sys/kernel/random/boot_id)"
    remote systemctl reboot || true
    # Wait until it booted again (a new boot id), at most 10 minutes.
    running=""
    for _ in $(seq 60); do
      sleep 10
      now="$(remote cat /proc/sys/kernel/random/boot_id 2>/dev/null)" || continue
      if [ "$now" != "$boot" ]; then
        running="$(remote readlink /run/current-system)"
        break
      fi
    done
  fi

  if [ "$running" != "$built" ]; then
    echo "deploy: $m runs ${running:-nothing reachable}, expected $built; stopping before the next machine" >&2
    exit 1
  fi
  echo "== $m: runs $built"
done
