#!/usr/bin/env bash
# build-bl31.sh -- BL31 (TF-A, plat agilex5) for the DE25-Nano: Terasic's public TF-A tag + atf/patches/, reproducibly.
#
#   ./build-bl31.sh [--out <dir>] [--toolchain <dir>] [--build-string <s>] [--timestamp "<HH:MM:SS, Mon DD YYYY>"]
#       -> <dir>/build/agilex5/release/bl31.bin
#
#   source    https://github.com/terasic/arm-trusted-firmware  tag de25_nano_revA_v1.0 (vendor.lock) + atf/patches/*.patch
#   compiler  Arm GNU 11.2-2022.02 x86_64 aarch64-none-linux-gnu (Terasic's), in an amd64 debian:bookworm container;
#             --toolchain names an unpacked copy, otherwise it is downloaded into <dir>/tc
#   banner    "BL31: v2.12.0(release):<build string>" and "Built : <timestamp>"; both are the only inputs besides the
#             source, so the same two values give the same bl31.bin byte for byte
# The release's bl31.bin is not installed as a file: bigmig_update.sh splices it into the board's own u-boot.itb
# (Terasic's U-Boot is never redistributed) and checks the result against the release's hash.
# Misterio-DE25, Ruben Aparicio (@raparici). GPL-3.0-or-later (the script); TF-A and the patches are BSD-3-Clause.
set -uo pipefail
HERE="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
OUT="$PWD/bl31-build"; TC=""; BS=""; TS=""
while [ $# -gt 0 ]; do
    case "$1" in
        --out) OUT="$2"; shift ;;
        --toolchain) TC="$2"; shift ;;
        --build-string) BS="$2"; shift ;;
        --timestamp) TS="$2"; shift ;;
        -h|--help) sed -n 2,16p "$0"; exit 0 ;;
        *) echo "unknown argument $1"; exit 3 ;;
    esac
    shift
done
read -r URL REF COMMIT < <(grep arm-trusted-firmware "$HERE/vendor.lock")
TC_DIR="gcc-arm-11.2-2022.02-x86_64-aarch64-none-linux-gnu"
TC_URL="$(grep -o 'https://developer.arm.com[^ ]*' "$HERE/vendor.lock")"
docker info > /dev/null 2>&1 || { echo "docker is not running"; exit 3; }
mkdir -p "$OUT"; OUT="$(cd "$OUT" && pwd -P)"; cd "$OUT" || exit 3
if [ -z "$TC" ]; then
    TC="$OUT/tc"
    [ -x "$TC/$TC_DIR/bin/aarch64-none-linux-gnu-gcc" ] || { mkdir -p "$TC"; curl -fsSL "$TC_URL" | tar -xJ -C "$TC"; }
fi
[ -x "$TC/$TC_DIR/bin/aarch64-none-linux-gnu-gcc" ] || { echo "no toolchain at $TC/$TC_DIR"; exit 3; }
rm -rf atf; git clone -q -b "$REF" "$URL" atf || { echo "clone failed"; exit 1; }
git -C atf rev-parse HEAD | grep -q "^$COMMIT" || { echo "$REF is not $COMMIT"; exit 1; }
git -C atf -c user.name=build -c user.email=build@localhost am -q "$HERE"/atf/patches/*.patch || { echo "a patch did not apply"; exit 1; }
[ -n "$BS" ] || BS="${REF}+misterio-$(git -C atf rev-parse --short=9 HEAD)"
[ -n "$TS" ] || TS="$(TZ=UTC git -C atf log -1 --format='%ad' --date=format-local:'%H:%M:%S, %b %d %Y')"
INNER="export DEBIAN_FRONTEND=noninteractive; apt-get -qq update >/dev/null 2>&1 && apt-get -qq install -y --no-install-recommends make >/dev/null 2>&1 || { echo 'apt failed'; exit 9; }
cd /src && make PLAT=agilex5 bl31 BUILD_BASE=/out/build CROSS_COMPILE=/tc/$TC_DIR/bin/aarch64-none-linux-gnu- BUILD_STRING=$BS BUILD_MESSAGE_TIMESTAMP='\"$TS\"'"
echo "== BL31: $URL $REF + $(ls "$HERE"/atf/patches/*.patch | wc -l | tr -d ' ') patches; BUILD_STRING=$BS; timestamp \"$TS\""
docker run --rm --platform linux/amd64 -v "$OUT/atf":/src -v "$TC":/tc:ro -v "$OUT":/out debian:bookworm sh -c "$INNER" \
    > "$OUT/build.log" 2>&1
BIN="$OUT/build/agilex5/release/bl31.bin"
[ -s "$BIN" ] || { echo "FAILED: $(tail -5 "$OUT/build.log" | tr '\n' '|')"; exit 1; }
echo "== OK: $BIN sha256 $( (sha256sum "$BIN" 2>/dev/null || shasum -a 256 "$BIN") | cut -d' ' -f1)"
