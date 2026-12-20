#!/bin/sh
# Build a static Ghostscript binary for Linux (musl). Runs inside an
# Alpine container, on the architecture being built (x86_64 or aarch64).
# Do not call this directly, use build.sh, which starts the container.
#
# Usage: sh ghostscript/linux/musl/build-in-docker.sh <version>
# Output: out/ghostscript-<version>-<arch>-unknown-linux-musl.tar.gz and
# .sha256

set -eu

VERSION="${1:?usage: build-in-docker.sh <ghostscript-version>}"
ARCH="$(uname -m)"
NAME="ghostscript-${VERSION}-${ARCH}-unknown-linux-musl"

ROOT="$(pwd)"
OUT="${ROOT}/out"
WORK="$(mktemp -d)"
TAG="$(sh "$ROOT/ghostscript/tag.sh" "$VERSION")"

apk add --no-cache build-base pkgconf curl file xz

cd "$WORK"
URL="https://github.com/ArtifexSoftware/ghostpdl-downloads/releases/download/${TAG}"
SRC="ghostscript-${VERSION}.tar.xz"
curl -sSfLO "${URL}/${SRC}"
curl -sSfLO "${URL}/SHA512SUMS"
grep "  ${SRC}\$" SHA512SUMS > source.sha512
if [ ! -s source.sha512 ]; then
    echo "error: ${SRC} is not in SHA512SUMS" >&2
    exit 1
fi
sha512sum -c source.sha512
tar xJf "$SRC"
cd "ghostscript-${VERSION}"

# Remove the system library sources that we do not use, so configure
# cannot pick them up by accident. The rest (zlib, libpng, libjpeg, lcms2,
# openjpeg, freetype, jbig2dec, libtiff, ...) are built from the bundled
# sources, and linked statically.
rm -rf tesseract leptonica

# The init files, the ICC profiles and the base 35 fonts are compiled into
# the binary (the default), so it needs no other files.
# Alpine's gcc sets _FORTIFY_SOURCE, and then its fortify headers
# #undef sprintf, which breaks Ghostscript's own sprintf guard in
# base/stdio_.h (mkromfs.c fails to compile). So no fortify headers.
./configure \
    --without-x \
    --disable-cups \
    --without-pdftoraster \
    --disable-gtk \
    --disable-fontconfig \
    --disable-dbus \
    --without-libidn \
    --without-libpaper \
    --without-tesseract \
    --without-ijs \
    --enable-mkromfs-quiet \
    CC="gcc -U_FORTIFY_SOURCE" \
    LDFLAGS="-static"
make -j"$(nproc)" gs

BIN=bin/gs
strip "$BIN"
file "$BIN"
if ! file "$BIN" | grep -Eq 'static(ally|-pie) linked'; then
    echo "error: gs is not statically linked" >&2
    exit 1
fi

PKG="$WORK/pkg/$NAME"
mkdir -p "$PKG/bin"
cp "$BIN" "$PKG/bin/gs"
cp LICENSE doc/COPYING "$PKG/"

sh "$ROOT/ghostscript/tests/run.sh" "$VERSION" "$PKG/bin/gs"

cat > "$PKG/README.md" <<EOF
# Ghostscript ${VERSION}

Ghostscript ${VERSION} for Linux ${ARCH}, built from the upstream sources,
statically linked with musl. It runs from any directory, on any Linux
distribution: \`bin/gs\`. The init files, ICC profiles and the base 35
fonts are compiled into the binary.

Ghostscript is licensed under the GNU Affero General Public License,
version 3 or later, see \`LICENSE\` and \`COPYING\`.
EOF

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
  "tool": "ghostscript",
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
