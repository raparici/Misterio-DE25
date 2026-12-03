# The DE25-Nano kernel build environment (native arm64: the build host is Apple silicon or any arm64 Linux, the
# target is aarch64, so no cross compiler and no emulation). Ruben Aparicio (@raparici).
# The kernel sources must live on a case-sensitive file system: on macOS that means a named Docker volume, never a
# bind mount of a checkout (the tree has file names that differ only in case, under include/uapi/linux/netfilter).
FROM --platform=linux/arm64 debian:bookworm
RUN apt-get update && apt-get install -y --no-install-recommends \
      build-essential bc bison flex libssl-dev libelf-dev \
      git make cpio kmod rsync python3 xz-utils ca-certificates \
 && rm -rf /var/lib/apt/lists/*
WORKDIR /src
