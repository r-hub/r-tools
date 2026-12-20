#!/bin/sh
# Build a static HTML Tidy binary for Linux (musl). Runs inside an Alpine
# container, on the architecture being built (x86_64 or aarch64).
# Do not call this directly, use build.sh, which starts the container.
#
# Usage: sh tidy/linux/musl/build-in-docker.sh <version>
# Output: out/tidy-<version>-<arch>-unknown-linux-musl.tar.gz and .sha256

set -eu

VERSION="${1:?usage: build-in-docker.sh <tidy-version>}"
ARCH="$(uname -m)"
NAME="tidy-${VERSION}-${ARCH}-unknown-linux-musl"

ROOT="$(pwd)"
OUT="${ROOT}/out"
WORK="$(mktemp -d)"

apk add --no-cache build-base cmake samurai curl file

sh "$ROOT/tidy/get-source.sh" "$VERSION" "$WORK"
cd "$WORK/tidy-html5-${VERSION}"

# Tidy has no dependencies, so the binary only needs musl, linked
# statically. CMAKE_POLICY_VERSION_MINIMUM: CMake 4 refuses tidy's
# cmake_minimum_required(2.8.12) otherwise.
cmake -S . -B build -G Ninja -Wno-dev \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_POLICY_VERSION_MINIMUM=3.5 \
    -DBUILD_SHARED_LIB=OFF \
    -DCMAKE_EXE_LINKER_FLAGS="-static"
cmake --build build --target tidy

BIN=build/tidy
strip "$BIN"
file "$BIN"
if ! file "$BIN" | grep -Eq 'static(ally|-pie) linked'; then
    echo "error: tidy is not statically linked" >&2
    exit 1
fi

PKG="$WORK/pkg/$NAME"
mkdir -p "$PKG/bin"
cp "$BIN" "$PKG/bin/tidy"
cp README/LICENSE.md "$PKG/"

sh "$ROOT/tidy/tests/run.sh" "$VERSION" "$PKG/bin/tidy"

cat > "$PKG/README.md" <<EOF2
# HTML Tidy ${VERSION}

HTML Tidy ${VERSION} for Linux ${ARCH}, built from the upstream sources,
statically linked with musl. It runs from any directory, on any Linux
distribution: \`bin/tidy\`.

HTML Tidy is licensed under the W3C license, see \`LICENSE.md\`.
EOF2

mkdir -p "$OUT"
cd "$WORK/pkg"
tar czf "$OUT/${NAME}.tar.gz" "$NAME"
cd "$OUT"
sha256sum "${NAME}.tar.gz" > "${NAME}.tar.gz.sha256"
cat "${NAME}.tar.gz.sha256"

# Metadata for the release index. Not uploaded as a release asset.
mkdir -p "$OUT/meta"
cat > "$OUT/meta/${NAME}.tar.gz.json" <<EOT
{
  "tool": "tidy",
  "version": "${VERSION}",
  "os": "linux",
  "variant": "musl",
  "arch": "${ARCH}",
  "file": "${NAME}.tar.gz",
  "sha256": "$(cut -d' ' -f1 "${NAME}.tar.gz.sha256")"
}
EOT
cat "$OUT/meta/${NAME}.tar.gz.json"

# The container runs as root. Give the output to the user who started
# the build, so they can delete it without sudo.
if [ -n "${HOST_UID:-}" ]; then
    chown -R "${HOST_UID}:${HOST_GID:-$HOST_UID}" "$OUT"
fi

rm -rf "$WORK"
