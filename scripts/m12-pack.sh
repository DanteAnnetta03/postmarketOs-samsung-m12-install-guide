#!/bin/sh
# Package a `pmbootstrap export` of the Galaxy M12 into Odin4 archives:
#
#   m12-boot.tar.md5      boot.img + dtbo.img + vbmeta.img (small, flash first)
#   m12-userdata.tar.md5  userdata.img.lz4: the rootfs as an LZ4-compressed
#                         Android sparse image, written to USERDATA
#
# Usage: m12-pack.sh <export-dir> [out-dir]
# Needs: avbtool (or AVBTOOL="python3 /path/avbtool.py"), lz4, tar, md5sum
set -eu

EXPORT_DIR=${1:?usage: m12-pack.sh <export-dir> [out-dir]}
OUT_DIR=${2:-.}
AVBTOOL=${AVBTOOL:-avbtool}
DEVICE=samsung-m12

# Partition sizes from the device's PIT (heimdall print-pit)
BOOT_SIZE=$((44 * 1024 * 1024))

die() { echo "error: $*" >&2; exit 1; }

for f in boot.img dtbo.img "$DEVICE.img"; do
	[ -r "$EXPORT_DIR/$f" ] || die "$EXPORT_DIR/$f not found (run: pmbootstrap export $EXPORT_DIR)"
done
command -v lz4 >/dev/null || die "lz4 not installed"
# AVBTOOL may be a command with arguments ("python3 /path/avbtool.py")
command -v "${AVBTOOL%% *}" >/dev/null ||
	die "avbtool not found; install it or set AVBTOOL=\"python3 /path/to/avbtool.py\""

boot_size=$(stat -L -c %s "$EXPORT_DIR/boot.img")
[ "$boot_size" -le "$BOOT_SIZE" ] ||
	die "boot.img is $boot_size bytes, BOOT partition only holds $BOOT_SIZE"
echo "boot.img: $boot_size / $BOOT_SIZE bytes ($((boot_size * 100 / BOOT_SIZE))% of BOOT)"

# Android sparse image magic is 0xed26ff3a (little endian: 3a ff 26 ed).
# pmbootstrap only produces it with deviceinfo_flash_sparse="true".
magic=$(od -An -tx1 -N4 "$EXPORT_DIR/$DEVICE.img" | tr -d ' ')
[ "$magic" = "3aff26ed" ] ||
	die "$DEVICE.img is not a sparse image; set deviceinfo_flash_sparse=\"true\" and reinstall"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

cp -L "$EXPORT_DIR/boot.img" "$EXPORT_DIR/dtbo.img" "$work/"

# The kernel is not signed with Samsung's keys, so disable AVB verification.
# Named vbmeta.img, Odin matches it to the VBMETA partition via the PIT.
$AVBTOOL make_vbmeta_image --flags 2 --padding_size 4096 --output "$work/vbmeta.img"

# odin4's compressed download needs: content size in the header, independent
# blocks and blocks of at most 1 MiB (-B6), the same layout Samsung uses.
echo "Compressing rootfs (this takes a while)..."
lz4 -B6 --content-size -f "$EXPORT_DIR/$DEVICE.img" "$work/userdata.img.lz4"

# Odin wants a plain ustar archive with an md5sum line appended, and that line
# must name the archive by its short relative name, so run md5sum in place.
make_tar_md5() {
	name=$1
	shift
	(cd "$work" && tar -H ustar -cf "$name.tar" "$@" && md5sum -t "$name.tar" >> "$name.tar")
	mv "$work/$name.tar" "$OUT_DIR/$name.tar.md5"
	echo " * $OUT_DIR/$name.tar.md5 ($(du -h "$OUT_DIR/$name.tar.md5" | cut -f1))"
}

mkdir -p "$OUT_DIR"
make_tar_md5 m12-boot boot.img dtbo.img vbmeta.img
make_tar_md5 m12-userdata userdata.img.lz4

cat <<EOF

Validate without writing anything, then flash (phone in Download Mode):
  odin4 --check-only -a $OUT_DIR/m12-boot.tar.md5 -s $OUT_DIR/m12-userdata.tar.md5
  odin4 -a $OUT_DIR/m12-boot.tar.md5 -s $OUT_DIR/m12-userdata.tar.md5 --reboot
EOF
