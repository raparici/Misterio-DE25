#!/usr/bin/env bash
# build-kmods.sh <kmod source dir> <out dir> -- bigmig_amp.ko and mister_audio_de25.ko against the 6.18 tree that
# build.sh configured and built in the Docker volume ($KVOL:/build). The source dir is the Main repo's de25/kmod
# directory; it is copied, never built in place. Writes the two .ko, KMOD-SHA256SUMS, KMOD-BUILDINFO.
# Ruben Aparicio (@raparici). GPL-2.0.
set -euo pipefail
SRC="$(cd "${1:?kmod source dir}" && pwd -P)"; OUT="${2:?out dir}"; mkdir -p "$OUT"; OUT="$(cd "$OUT" && pwd -P)"
KVOL="${KVOL:-de25-kernel-618}"; IMG="${KIMG:-de25-kernel-build:bookworm-ca}"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
cp "$SRC"/bigmig_amp.c "$SRC"/bigmig_amp.h "$SRC"/mister_audio_de25.c "$SRC"/Makefile "$T/"
docker run --rm -v "$KVOL":/src -v "$T":/kmod "$IMG" bash -euc '
    make -C /src/build ARCH=arm64 M=/kmod W=1 modules > /kmod/build.log 2>&1 || { tail -30 /kmod/build.log; exit 1; }
    for k in bigmig_amp mister_audio_de25; do echo "$k vermagic $(modinfo -F vermagic /kmod/$k.ko)"; done > /kmod/vm'
cp "$T"/bigmig_amp.ko "$T"/mister_audio_de25.ko "$OUT/"; cp "$T"/build.log "$OUT/kmod-build.log"
(cd "$OUT" && shasum -a 256 bigmig_amp.ko mister_audio_de25.ko > KMOD-SHA256SUMS)
{ cat "$T/vm"; echo "warnings $(grep -c 'warning:' "$T/build.log" || true) (W=1)"
  echo "source $SRC"; git -C "$SRC" log -1 --format='commit %H %s' -- . 2>/dev/null || true
  echo "dirty $(git -C "$SRC" status --porcelain -- . 2>/dev/null | wc -l | tr -d ' ')"; } > "$OUT/KMOD-BUILDINFO"
cat "$OUT/KMOD-BUILDINFO" "$OUT/KMOD-SHA256SUMS"
