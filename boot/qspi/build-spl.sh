#!/usr/bin/env bash
# build-spl.sh -- the DE25-Nano HPS first-stage loader (U-Boot SPL) from Terasic's public U-Boot tag, reproducibly.
#
#   ./build-spl.sh [--out <dir>] [--toolchain <dir>] [--terasic-clock]
#       -> <dir>/build/spl/u-boot-spl-dtb.hex  (the file quartus_pfg merges into the .sof: -o hps_path=...)
#
#   source    https://github.com/terasic/u-boot-socfpga  tag de25_nano_revA_v1.0 = d0f8813fd6bf (GPL-2.0+)
#   config    socfpga_agilex5_de25_nano_defconfig (in that tree), unchanged
#   compiler  Arm GNU 11.2-2022.02 x86_64 aarch64-none-linux-gnu (Terasic's), in an amd64 debian:bookworm container;
#             --toolchain names an unpacked copy, otherwise it is downloaded into <dir>/tc (URL in ../vendor.lock)
#   banner    "U-Boot SPL 2025.01-gd0f8813fd6bf (<date>)"
# With --terasic-clock the build clock is pinned to the time in Terasic's banner (Jun 27 2025 09:44:12 +0800) and the
# result is byte-identical to the u-boot-spl-dtb.hex in Terasic's DE25-Nano package (sha256 096f53ea...f72f823).
# Without it the only difference is the banner's date (SOURCE_DATE_EPOCH = the tag's commit time).
# Misterio-DE25, Ruben Aparicio (@raparici). GPL-3.0-or-later.
set -uo pipefail
OUT="$PWD/spl-build"; TC=""; TCLOCK=0
while [ $# -gt 0 ]; do
    case "$1" in
        --out) OUT="$2"; shift ;;
        --toolchain) TC="$2"; shift ;;
        --terasic-clock) TCLOCK=1 ;;
        -h|--help) sed -n 2,18p "$0"; exit 0 ;;
        *) echo "unknown argument $1"; exit 3 ;;
    esac
    shift
done
TAG="de25_nano_revA_v1.0"; COMMIT="d0f8813fd6bf8191d49c8b8d2035ffd2ae10c413"
TC_DIR="gcc-arm-11.2-2022.02-x86_64-aarch64-none-linux-gnu"
TC_URL="https://developer.arm.com/-/media/Files/downloads/gnu/11.2-2022.02/binrel/$TC_DIR.tar.xz"
TERASIC_SHA="096f53ea0bb0ba6e7449b2acf012eae734840dbcdd2943b506567bad2f72f823"
docker info > /dev/null 2>&1 || { echo "docker is not running"; exit 3; }
mkdir -p "$OUT"; OUT="$(cd "$OUT" && pwd -P)"; cd "$OUT" || exit 3
if [ -z "$TC" ]; then
    TC="$OUT/tc"
    if [ ! -x "$TC/$TC_DIR/bin/aarch64-none-linux-gnu-gcc" ]; then
        mkdir -p "$TC"; echo "== downloading $TC_URL"
        curl -fsSL "$TC_URL" | tar -xJ -C "$TC" || { echo "toolchain download failed"; exit 1; }
    fi
fi
[ -x "$TC/$TC_DIR/bin/aarch64-none-linux-gnu-gcc" ] || { echo "no toolchain at $TC/$TC_DIR"; exit 3; }
if [ ! -d u-boot-socfpga/.git ]; then
    git clone -q -b "$TAG" https://github.com/terasic/u-boot-socfpga u-boot-socfpga || { echo "clone failed"; exit 1; }
fi
HEAD="$(git -C u-boot-socfpga rev-parse HEAD)"
[ "$HEAD" = "$COMMIT" ] || { echo "$TAG is $HEAD, expected $COMMIT"; exit 1; }
[ -z "$(git -C u-boot-socfpga status --porcelain)" ] || { echo "the source tree is modified (the banner would say -dirty)"; exit 1; }
rm -rf build; mkdir -p build/fakebin
CLOCKENV="SOURCE_DATE_EPOCH=$(git -C u-boot-socfpga log -1 --format=%ct)"
if [ "$TCLOCK" = 1 ]; then
    printf '#!/bin/sh\nexec /bin/date -d "2025-06-27 09:44:12 +0800" "$@"\n' > build/fakebin/date; chmod +x build/fakebin/date
    CLOCKENV="TZ=Asia/Taipei"
fi
cat > build/inner.sh <<EOF
export DEBIAN_FRONTEND=noninteractive
apt-get -qq update >/dev/null 2>&1 && apt-get -qq install -y --no-install-recommends tzdata make bison flex python3-dev \
  python3-setuptools python3-pyelftools libssl-dev swig bc gcc libc6-dev libgnutls28-dev uuid-dev git ca-certificates \
  >/dev/null 2>&1 || { echo 'apt failed'; exit 9; }
git config --global --add safe.directory /src
export PATH=/out/build/fakebin:/tc/$TC_DIR/bin:\$PATH ARCH=arm64 CROSS_COMPILE=aarch64-none-linux-gnu- $CLOCKENV
cd /src && make O=/out/build socfpga_agilex5_de25_nano_defconfig && make O=/out/build -j8 spl/u-boot-spl-dtb.hex
EOF
echo "== SPL: terasic/u-boot-socfpga @ $TAG ($COMMIT), clock: $CLOCKENV, log $OUT/build.log"
docker run --rm --platform linux/amd64 -v "$OUT/u-boot-socfpga":/src -v "$TC":/tc:ro -v "$OUT":/out \
    debian:bookworm sh /out/build/inner.sh > "$OUT/build.log" 2>&1
HEX="$OUT/build/spl/u-boot-spl-dtb.hex"
[ -s "$HEX" ] || { echo "FAILED: $(tail -5 "$OUT/build.log" | tr '\n' '|')"; exit 1; }
SHA="$( (sha256sum "$HEX" 2>/dev/null || shasum -a 256 "$HEX") | cut -d' ' -f1)"
echo "== OK: $HEX sha256 $SHA"
if [ "$SHA" = "$TERASIC_SHA" ]; then echo "   = the u-boot-spl-dtb.hex of Terasic's DE25-Nano package, byte for byte"
elif [ "$TCLOCK" = 1 ]; then echo "   differs from Terasic's ($TERASIC_SHA) with the Terasic clock: the recipe no longer reproduces"; exit 2
else echo "   (differs from Terasic's only in the banner's date; --terasic-clock proves identity)"; fi
