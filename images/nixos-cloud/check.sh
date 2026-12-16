# shellcheck shell=bash
# What `packages.nixos-image-hcloud-check` asserts about the built image, without booting
# it: the partition table, the boot code for both firmware kinds, and
# that the root filesystem holds the Nix store and nothing else (no
# /etc, so no SSH host keys and no machine-id; no /root, so no user
# keys). Environment: image (the compressed file), efiFile, rootType,
# bios (true on x86), maxBytes.

: "${image:?}" "${efiFile:?}" "${rootType:?}" "${bios:?}" "${maxBytes:?}" "${out:?}"

fail() {
  echo "FAIL: $1" >&2
  exit 1
}

zstd --decompress --quiet "$image" -o disk.raw
compressed=$(stat --format=%s "$image")
raw=$(stat --format=%s disk.raw)
[ "$compressed" -le "$maxBytes" ] || fail "the compressed image is $compressed bytes, over $maxBytes"

sfdisk --json disk.raw >table.json
part() {
  jq --raw-output ".partitiontable.partitions[$1].$2" table.json
}
[ "$(jq --raw-output .partitiontable.label table.json)" = gpt ] || fail "not a GPT disk"
[ "$(jq '.partitiontable.partitions | length' table.json)" = 3 ] || fail "expected 3 partitions"
expect() {
  [ "$(part "$1" name)" = "$2" ] || fail "partition $1 is named $(part "$1" name), expected $2"
  [ "$(part "$1" type)" = "$3" ] || fail "partition $2 has type $(part "$1" type), expected $3"
}
expect 0 bios 21686148-6449-6E6F-744E-656564454649
expect 1 ESP C12A7328-F81F-11D2-BA4B-00A0C93EC93B
expect 2 nixos "$rootType"
# The root partition can only grow when nothing comes after it.
[ "$(part 2 start)" -gt "$(part 1 start)" ] || fail "the root partition is not the last one"

extract() {
  dd if=disk.raw of="$2" bs=512 skip="$(part "$1" start)" count="$(part "$1" size)" status=none
}

extract 1 esp.img
mdir -i esp.img -/ -b :: | sed 's|^::/||' | grep -v '/$' | sort >esp.list
[ "$(cat esp.list)" = "EFI/BOOT/$efiFile" ] || fail "the ESP holds: $(tr '\n' ' ' <esp.list), expected only EFI/BOOT/$efiFile"

if [ "$bios" = true ]; then
  head --bytes=440 disk.raw | grep --text GRUB >/dev/null || fail "no GRUB boot code in the first sector"
  extract 0 bios.img
  [ "$(tr -d '\0' <bios.img | wc --bytes)" -gt 10000 ] || fail "the BIOS boot partition is empty"
fi

extract 2 root.img
[ "$(e2label root.img)" = nixos ] || fail "the root filesystem is labelled $(e2label root.img)"
names() {
  debugfs -R "ls -p $1" root.img 2>/dev/null | cut --delimiter=/ --fields=6 | grep -v -E '^(\.|\.\.|)$' | sort | tr '\n' ' '
}
[ "$(names /)" = "lost+found nix nix-path-registration " ] || fail "the root filesystem holds: $(names /)"
[ "$(names /nix)" = "store " ] || fail "/nix holds: $(names /nix)"
for path in /etc/machine-id /etc/ssh /root /var /home; do
  if debugfs -R "stat $path" root.img 2>&1 | grep 'Inode:' >/dev/null; then
    fail "$path is in the image"
  fi
done

{
  echo "compressed: $compressed bytes"
  echo "raw: $raw bytes"
  echo "root filesystem: $(names /)"
  cat table.json
} >"$out"
cat "$out"
