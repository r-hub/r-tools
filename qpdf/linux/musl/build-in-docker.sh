#!/bin/sh
# Build static qpdf binaries for Linux (musl). Runs inside an Alpine
# container, on the architecture being built (x86_64 or aarch64).
# Do not call this directly, use build.sh, which starts the container.
#
# Usage: sh qpdf/linux/musl/build-in-docker.sh <version>
# Output: out/qpdf-<version>-bin-linux-musl-<arch>.tar.gz and .sha256

set -eu

VERSION="${1:?usage: build-in-docker.sh <qpdf-version>}"
ARCH="$(uname -m)"
NAME="qpdf-${VERSION}-bin-linux-musl-${ARCH}"
PROGRAMS="qpdf fix-qdf zlib-flate"

ROOT="$(pwd)"
OUT="${ROOT}/out"
WORK="$(mktemp -d)"

apk add --no-cache build-base cmake samurai pkgconf curl file \
    zlib-dev zlib-static libjpeg-turbo-dev libjpeg-turbo-static

cd "$WORK"
URL="https://github.com/qpdf/qpdf/releases/download/v${VERSION}"
curl -sSfLO "${URL}/qpdf-${VERSION}.tar.gz"
curl -sSfLO "${URL}/qpdf-${VERSION}.sha256"
# The .sha256 file is PGP clearsigned and lists all upstream assets.
grep "  qpdf-${VERSION}.tar.gz\$" "qpdf-${VERSION}.sha256" > source.sha256
if [ ! -s source.sha256 ]; then
    echo "error: qpdf-${VERSION}.tar.gz is not in qpdf-${VERSION}.sha256" >&2
    exit 1
fi
sha256sum -c source.sha256
tar xzf "qpdf-${VERSION}.tar.gz"
cd "qpdf-${VERSION}"

# Native crypto only, so there is no OpenSSL or GnuTLS to link.
# zlib and libjpeg are linked from Alpine's static libraries.
cmake -S . -B build -G Ninja \
    -DCMAKE_BUILD_TYPE=Release \
    -DBUILD_SHARED_LIBS=OFF \
    -DBUILD_STATIC_LIBS=ON \
    -DUSE_IMPLICIT_CRYPTO=OFF \
    -DREQUIRE_CRYPTO_NATIVE=ON \
    -DSTATIC_JPEG=ON \
    -DBUILD_DOC=OFF \
    -DCMAKE_EXE_LINKER_FLAGS="-static"
# Only the programs, not the tests and examples.
# shellcheck disable=SC2086
cmake --build build --target $PROGRAMS

mkdir -p "$WORK/pkg/$NAME/bin"
for prog in $PROGRAMS; do
    BIN="$(find build -type f -name "$prog" -perm -u+x | head -n 1)"
    if [ -z "$BIN" ]; then
        echo "error: could not find the $prog binary" >&2
        exit 1
    fi
    strip "$BIN"
    file "$BIN"
    if ! file "$BIN" | grep -Eq 'static(ally|-pie) linked'; then
        echo "error: $prog binary is not statically linked" >&2
        exit 1
    fi
    cp "$BIN" "$WORK/pkg/$NAME/bin/$prog"
done

# Checks: runs, reports the right version, uses native crypto, works.
QPDF="$WORK/pkg/$NAME/bin/qpdf"
"$QPDF" --version
if ! "$QPDF" --version | grep -q "qpdf version ${VERSION}\$"; then
    echo "error: qpdf --version does not report ${VERSION}" >&2
    exit 1
fi
"$QPDF" --show-crypto
if [ "$("$QPDF" --show-crypto)" != "native" ]; then
    echo "error: qpdf does not use native crypto" >&2
    exit 1
fi
"$QPDF" --empty --encrypt --user-password=u --owner-password=o \
    --bits=256 -- "$WORK/enc.pdf"
"$QPDF" --requires-password "$WORK/enc.pdf"
"$QPDF" --password=u --decrypt "$WORK/enc.pdf" "$WORK/dec.pdf"
# --is-encrypted exits with 2 for files that are not encrypted.
rc=0; "$QPDF" --is-encrypted "$WORK/dec.pdf" || rc=$?
if [ "$rc" != 2 ]; then
    echo "error: qpdf could not decrypt a file" >&2
    exit 1
fi
"$QPDF" --object-streams=generate "$WORK/dec.pdf" "$WORK/obj.pdf"
"$QPDF" --show-npages "$WORK/obj.pdf"
echo hello | "$WORK/pkg/$NAME/bin/zlib-flate" -compress |
    "$WORK/pkg/$NAME/bin/zlib-flate" -uncompress | grep -qx hello

for f in LICENSE.txt NOTICE.md Artistic-2.0; do
    if [ ! -f "$f" ]; then
        echo "error: $f is missing from the qpdf sources" >&2
        exit 1
    fi
    cp "$f" "$WORK/pkg/$NAME/"
done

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
  "tool": "qpdf",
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
