#!/usr/bin/env bash
# build.sh -- the DE25-Nano Linux kernel of BigMig-DE25: Altera's linux-socfpga 6.18.37 LTS + patches/ +
# bm25_de25_nano_defconfig.
#
#   ./build.sh <out dir> [altera linux-socfpga clone]
#
# Produces in <out dir>: Image, socfpga_agilex5_de25_nano.dtb, modules-<rel>.tar.gz (/lib/modules/<rel>),
# Module.symvers, config, BUILDINFO, SHA256SUMS. The kernel release is the tree's plain version ("6.18.37", no git
# suffix): the board's modules directory and the out-of-tree modules (bigmig_amp.ko, mister_audio_de25.ko) are built
# against it.
#
# The sources go into a named Docker volume ($KVOL, default de25-kernel-618) as a plain tree: on macOS a bind mount
# would fold the tree's case-colliding file names. With a local clone of altera-fpga/linux-socfpga the tree is a
# git archive of the pinned commit (checked); without one the container fetches the pinned commit itself.
# Native arm64 build (Apple silicon or an arm64 Linux host). Ruben Aparicio (@raparici). GPL-2.0.
# (The 6.12.11 kit, ./6.12/, built the previous board kernel and stays for rollback.)
set -euo pipefail
KIT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
OUT="${1:?usage: build.sh <out dir> [altera clone]}"; CLONE="${2:-}"
KVOL="${KVOL:-de25-kernel-618}"; IMG="${KIMG:-de25-kernel-build:bookworm-ca}"; JOBS="${JOBS:-10}"
read -r URL BRANCH COMMIT < <(grep -v '^#' "$KIT/vendor.lock" | grep linux-socfpga)
mkdir -p "$OUT"; OUT="$(cd "$OUT" && pwd -P)"

docker image inspect "$IMG" > /dev/null 2>&1 || docker build -t "$IMG" "$KIT"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
if [ -n "$CLONE" ]; then
    [ "$(git -C "$CLONE" rev-parse "$COMMIT^{commit}")" = "$COMMIT" ] || { echo "the clone lacks $COMMIT"; exit 1; }
    git -C "$CLONE" archive --format=tar "$COMMIT" > "$T/base.tar"
fi

echo "=== sources -> volume $KVOL:/build (base $COMMIT)"
docker volume create "$KVOL" > /dev/null
docker run --rm -v "$KVOL":/src -v "$T":/in:ro -v "$KIT":/kit:ro "$IMG" bash -euc '
    rm -rf /src/build; mkdir -p /src/build; cd /src/build
    if [ -s /in/base.tar ]; then tar xf /in/base.tar
    else git init -q . && git fetch -q --depth 1 '"$URL"' '"$COMMIT"' && git checkout -q FETCH_HEAD && rm -rf .git; fi
    n=$(ls include/uapi/linux/netfilter/ | grep -ci "^xt_connmark.h$"); [ "$n" = 2 ] || { echo "case-folded tree ($n)"; exit 1; }
    for p in /kit/patches/*.patch; do echo "  $(basename "$p")"; patch -p1 -s --no-backup-if-mismatch < "$p"; done
    cp /kit/bm25_de25_nano_defconfig arch/arm64/configs/bm25_de25_nano_defconfig
    make -s ARCH=arm64 bm25_de25_nano_defconfig'

echo "=== build (Image, dtbs, modules; -j$JOBS)"
docker run --rm -v "$KVOL":/src -v "$OUT":/out \
    -e KBUILD_BUILD_TIMESTAMP="${KBUILD_BUILD_TIMESTAMP:-Thu Nov 19 00:00:00 UTC 2026}" \
    -e KBUILD_BUILD_USER=bigmig -e KBUILD_BUILD_HOST=de25 "$IMG" bash -euc '
    cd /src/build
    make -s ARCH=arm64 -j'"$JOBS"' Image dtbs modules > /out/build.log 2>&1 || { tail -40 /out/build.log; exit 1; }
    rel=$(make -s ARCH=arm64 kernelrelease); case "$rel" in 6.18.37) ;; *) echo "release is $rel, not 6.18.37"; exit 1;; esac
    rm -rf /tmp/mod; make -s ARCH=arm64 INSTALL_MOD_PATH=/tmp/mod INSTALL_MOD_STRIP=1 modules_install
    rm -f /tmp/mod/lib/modules/$rel/build /tmp/mod/lib/modules/$rel/source
    # deterministic: every entry stamped with the build timestamp, owner 0, sorted; gzip without name or time
    sde=$(date -d "$KBUILD_BUILD_TIMESTAMP" +%s)
    tar -C /tmp/mod/lib/modules --owner=0 --group=0 --numeric-owner --sort=name --mtime="@$sde" -cf - $rel \
        | gzip -n > /out/modules-$rel.tar.gz
    cp arch/arm64/boot/Image /out/Image
    cp arch/arm64/boot/dts/intel/socfpga_agilex5_de25_nano.dtb /out/
    cp Module.symvers /out/; cp .config /out/config
    echo "release $rel; vermagic $(modinfo -F vermagic /tmp/mod/lib/modules/$rel/kernel/drivers/hid/hid-sony.ko 2>/dev/null)" > /out/BUILDINFO'
{ echo "base $URL $BRANCH $COMMIT"; for p in "$KIT"/patches/*.patch; do echo "patch $(basename "$p") $(shasum -a 256 "$p" | cut -c1-16)"; done
  echo "defconfig $(shasum -a 256 "$KIT/bm25_de25_nano_defconfig" | cut -c1-16)"; echo "built $(date -u +%FT%TZ) in $IMG"; } >> "$OUT/BUILDINFO"
(cd "$OUT" && shasum -a 256 Image socfpga_agilex5_de25_nano.dtb modules-6.18.37.tar.gz Module.symvers config > SHA256SUMS)
cat "$OUT/BUILDINFO"; cat "$OUT/SHA256SUMS"
