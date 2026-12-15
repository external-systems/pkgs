# shellcheck shell=bash
# Installs GRUB's BIOS boot code into a GPT disk image, as grub-bios-setup
# does on a real disk:
#   1. boot.img goes into the first 440 bytes of the disk (the rest of
#      that sector is the partition table), told where core.img starts;
#   2. core.img goes into the BIOS boot partition (the first partition);
#   3. core.img's first sector is told where its remaining sectors are.
# Usage: bios-boot.sh <image.raw> <dir with boot.img and core.img>
set -euo pipefail

image=$1
loader=$2

# A number as little-endian bytes: le <value> <byte count>.
le() {
  local value=$1 count=$2 i
  for ((i = 0; i < count; i++)); do
    # shellcheck disable=SC2059 # the format string is the byte itself
    printf "\\x$(printf '%02x' $(((value >> (8 * i)) & 255)))"
  done
}
patch() {
  dd of="$1" bs=1 seek="$2" conv=notrunc status=none
}
bytes() {
  od --address-radix=n --format=x1 --skip-bytes="$2" --read-bytes="$3" "$1" | tr -d ' \n'
}

cp "$loader/boot.img" "$loader/core.img" .
chmod +w boot.img core.img

start=$(partx --show --noheadings --output START --nr 1 "$image" | tr -d ' ')
size=$(partx --show --noheadings --output SECTORS --nr 1 "$image" | tr -d ' ')
sectors=$((($(stat --format=%s core.img) + 511) / 512))
if [ "$sectors" -gt "$size" ]; then
  echo "core.img ($sectors sectors) does not fit the BIOS boot partition ($size)" >&2
  exit 1
fi

# The offsets are GRUB's (include/grub/i386/pc/boot.h, diskboot.S).
# Check what is there before writing, so a GRUB that moved them fails
# the build instead of the boot.
if [ "$(bytes boot.img $((0x5c)) 8)" != 0100000000000000 ] \
  || [ "$(bytes boot.img $((0x66)) 1)" != eb ] \
  || [ "$(bytes core.img $((0x1f4)) 8)" != 0200000000000000 ] \
  || [ "$(bytes core.img $((0x1fe)) 2)" != 2008 ]; then
  echo "boot.img or core.img do not look like the GRUB this script knows" >&2
  exit 1
fi

# boot.img: the sector core.img starts at.
le "$start" 8 | patch boot.img $((0x5c))
# boot.img: trust no BIOS that reports a wrong boot drive (grub-bios-setup
# replaces this jump for every hard disk).
printf '\x90\x90' | patch boot.img $((0x66))
# core.img: its first sector loads the others, from the next sector on.
le $((start + 1)) 8 | patch core.img $((0x1f4))
le $((sectors - 1)) 2 | patch core.img $((0x1fc))

dd if=boot.img of="$image" bs=440 count=1 conv=notrunc status=none
dd if=core.img of="$image" bs=512 seek="$start" conv=notrunc status=none
echo "GRUB BIOS boot code: core.img at sector $start, $sectors sectors"
