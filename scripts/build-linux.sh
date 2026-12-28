#!/usr/bin/env bash
# Builds the Linux `prbar` command in Docker, into ./build/linux-<arch>/prbar. It needs nothing installed
# where it runs, only glibc 2.35 or newer (Ubuntu 22.04, Debian 12), so it also runs inside WSL.
# Pass arm64 for ARM machines; the default is amd64.
set -euo pipefail
cd "$(dirname "$0")/.."

ARCH="${1:-amd64}"
OUT="build/linux-$ARCH"
mkdir -p "$OUT"
docker run --rm --platform "linux/$ARCH" -v "$PWD":/src:ro -v "$PWD/$OUT":/out swift:6.3-jammy bash -euc '
  apt-get update -qq
  apt-get install -y -qq libsqlite3-dev rsync >/dev/null 2>&1
  # Without the shared library to link to, the linker takes the static one.
  rm "$(dpkg -L libsqlite3-dev | grep "/libsqlite3.so$")"
  rsync -a --exclude .build --exclude build --exclude .git /src/ /work/
  cd /work
  swift build -c release --static-swift-stdlib
  strip -o /out/prbar .build/release/prbar
'
echo "Built $OUT/prbar"
