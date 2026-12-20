#!/bin/bash
# RavCom Node – fresh SD card image for a release, without qemu/chroot:
# takes an existing node image and installs a node update package into it, exactly like an update on the
# node does it (replace /opt/lr2021, then install.sh with LR2021_ROOT). The RavCom Flasher always writes the
# newest image of the releases, so a freshly flashed card already has the newest node software.
# New Debian packages still need a real image build (build_image.sh); update packages with debs/ are refused.
#
# Usage (root): refresh_sd.sh BASE.img.gz UPDATE.tar.gz OUT.img.gz
set -euo pipefail
BASE=$1; PKG=$2; OUT=$3
W=$(mktemp -d -p "${TMPDIR:-/var/tmp}")
MNT=$W/mnt
LOOP=""
cleanup() {
  mountpoint -q "$MNT" 2>/dev/null && umount "$MNT"
  [ -n "$LOOP" ] && losetup -d "$LOOP" 2>/dev/null
  rm -rf "$W"
}
trap cleanup EXIT
mkdir -p "$MNT" "$W/pkg"

echo "== unpack update package"
tar -xzf "$PKG" -C "$W/pkg" --no-same-owner
test -f "$W/pkg/lr2021/lr2021d.py" || { echo "package without lr2021/lr2021d.py"; exit 1; }
test -f "$W/pkg/install.sh" || { echo "package without install.sh"; exit 1; }
if [ -d "$W/pkg/debs" ]; then echo "package contains debs/ – needs a real image build"; exit 1; fi
V=$(sed -n 's/^VERSION = "\(.*\)"/\1/p' "$W/pkg/lr2021/lr2021d.py")
echo "node software $V"

echo "== unpack base image"
gzip -dc "$BASE" > "$W/sd.img"
LOOP=$(losetup -fP --show "$W/sd.img")
PART=""
for p in "$LOOP"p*; do [ "$(blkid -o value -s TYPE "$p" 2>/dev/null)" = ext4 ] && PART=$p; done
[ -n "$PART" ] || { echo "no ext4 root partition"; exit 1; }
e2fsck -fy "$PART" >/dev/null || true
mount "$PART" "$MNT"
test -f "$MNT/etc/lr2021/node.json" || { echo "not a node image"; exit 1; }
echo "base: $(cat "$MNT/etc/lr2021/version" 2>/dev/null)"

echo "== install"
rm -rf "$MNT/opt/lr2021" "$MNT/opt/lr2021.alt" "$MNT/opt/lr2021.neu"
cp -a "$W/pkg/lr2021" "$MNT/opt/lr2021"
find "$MNT/opt/lr2021" -name __pycache__ -prune -exec rm -rf {} +
chown -R root:root "$MNT/opt/lr2021"
LR2021_ROOT=$MNT sh "$W/pkg/install.sh"

echo "== checks"
grep -q "^node-$V " "$MNT/etc/lr2021/version"
test -f "$MNT/opt/lr2021/postbox.py"
for f in "$MNT"/opt/lr2021/*.py; do python3 -c "import ast,sys; ast.parse(open(sys.argv[1],encoding='utf-8').read())" "$f"; done
# nothing personal in the image: no node ID, no mailbox, no keys
test ! -e "$MNT/etc/lr2021/node-id"
test ! -e "$MNT/var/lib/lr2021/mailbox"
cat "$MNT/etc/lr2021/version"

sync
umount "$MNT"
e2fsck -fn "$PART" >/dev/null
command -v zerofree >/dev/null && zerofree "$PART"    # free blocks to zero: smaller download
losetup -d "$LOOP"; LOOP=""

echo "== compress"
if command -v pigz >/dev/null; then pigz -9 -c "$W/sd.img" > "$OUT"; else gzip -9 -c "$W/sd.img" > "$OUT"; fi
( cd "$(dirname "$OUT")" && sha256sum "$(basename "$OUT")" > "$(basename "$OUT").sha256" && cat "$(basename "$OUT").sha256" )
ls -l "$OUT"
