#!/usr/bin/env bash
# build-qspi-jic.sh -- the DE25-Nano QSPI image (.jic) from an HPS-first .sof of the D921CDF7 group and an SPL .hex.
#
#   ./build-qspi-jic.sh <design.sof> <u-boot-spl-dtb.hex> <out dir> [<reference.jic>]
#       -> <out dir>/output_files/qspi.hps.sof, qspi.hps.jic, and <out dir>/report.txt
#
# The two quartus_pfg steps of Terasic's sof_with_hps.bat and sof_to_jic.bat, with one change: flash_loader
# A5EB013BB23BR1 (the board's silicon revision; the Programmer refuses A5EB013BB23B on R1 boards). Then the hash, by
# quartus_pfg -i and by hpsio-hash.py, and, given a reference image, a section-by-section comparison (jic-sections.py).
# The result is refused (exit 2) unless its HPS IO hash is D921CDF7CADFEECA...EEC3D07A: an image of another group stops
# the board on every core of this platform. It never flashes anything.
#   QUARTUS_PFG  the quartus_pfg command (default: quartus_pfg on PATH; Quartus Prime Pro 26.1.1)
# Misterio-DE25, Ruben Aparicio (@raparici). GPL-3.0-or-later.
set -uo pipefail
HERE="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
SOF="${1:?usage: $0 <design.sof> <spl.hex> <out dir> [reference.jic]}"; SPL="${2:?spl.hex}"; OUT="${3:?out dir}"; REF="${4:-}"
PFG="${QUARTUS_PFG:-quartus_pfg}"
WANT="D921CDF7CADFEECA11572B24600BFD337FFD119E47601CA5075AA911EEC3D07A"
[ -s "$SOF" ] && [ -s "$SPL" ] || { echo "missing input"; exit 3; }
mkdir -p "$OUT/software/u-boot/spl" "$OUT/output_files"
cp "$SOF" "$OUT/output_files/design.sof"; cp "$SPL" "$OUT/software/u-boot/spl/u-boot-spl-dtb.hex"
cd "$OUT" || exit 3
{
echo "== quartus_pfg (sof_with_hps)"
$PFG -c output_files/design.sof output_files/qspi.hps.sof -o hps_path=software/u-boot/spl/u-boot-spl-dtb.hex 2>&1 | tail -4
echo "== quartus_pfg (sof_to_jic, flash_loader=A5EB013BB23BR1)"
$PFG -c output_files/qspi.hps.sof output_files/qspi.hps.jic -o device=MT25QU128 -o flash_loader=A5EB013BB23BR1 -o mode=ASX4 2>&1 | tail -4
echo "== quartus_pfg -i"
$PFG -i output_files/qspi.hps.jic 2>&1 | grep -i -E "hash|device|version" | head -8
echo "== hpsio-hash.py"
python3 -I "$HERE/hpsio-hash.py" output_files/qspi.hps.jic
[ -n "$REF" ] && { echo "== sections vs $REF"; python3 -I "$HERE/jic-sections.py" "$REF" output_files/qspi.hps.jic; }
} 2>&1 | tee report.txt
[ -s output_files/qspi.hps.jic ] || { echo "FAILED: no .jic"; exit 1; }
python3 -I "$HERE/hpsio-hash.py" output_files/qspi.hps.jic | grep -q "$WANT" \
    || { echo "the HPS IO hash is NOT D921CDF7: never flash this image on a Misterio-DE25 board"; exit 2; }
echo "== OK: $OUT/output_files/qspi.hps.jic, HPS IO hash D921CDF7 (not flashed)"
