#!/usr/bin/env bash
# Build a portable Ghostscript binary for macOS, for the host's
# architecture (arm64 or x86_64). Runs on the host, not in a container.
# Needs the Xcode command line tools, curl and xz.
#
# Usage: ghostscript/macos/native/build.sh [--no-test] [version]
#
#   version    Ghostscript version, e.g. 10.08.1. Default: latest.
#   --no-test  Do not run the tests.
#
# Output: out/ghostscript-<version>-<arch>-apple-darwin.tar.gz, .sha256
# and out/meta/*.json, at the root of the repository.
#
# The binary links only to macOS system libraries. All other libraries
# are built from the sources bundled with Ghostscript, and linked
# statically.

set -euo pipefail

# The oldest macOS the binary runs on.
export MACOSX_DEPLOYMENT_TARGET=11.0

usage() {
    sed -n '6,9p' "$0" | sed 's/^# \{0,1\}//'
    exit "${1:-0}"
}

VERSION=""
TEST=true
while [ $# -gt 0 ]; do
    case "$1" in
        --no-test) TEST=false; shift ;;
        -h|--help) usage ;;
        -*) echo "error: unknown option: $1" >&2; usage 1 >&2 ;;
        *) VERSION="$1"; shift ;;
    esac
done

if [ "$(uname -s)" != Darwin ]; then
    echo "error: this script runs on macOS only" >&2
    exit 1
fi
case "$(uname -m)" in
    arm64) ARCH=aarch64 ;;
    x86_64) ARCH=x86_64 ;;
    *) echo "error: unsupported architecture: $(uname -m)" >&2; exit 1 ;;
esac

group() {
    if [ -n "${GITHUB_ACTIONS:-}" ]; then echo "::group::$*"; else echo "==> $*"; fi
}
endgroup() {
    if [ -n "${GITHUB_ACTIONS:-}" ]; then echo "::endgroup::"; fi
}

ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
cd "$ROOT"

if [ -z "$VERSION" ]; then
    VERSION="$(sh ghostscript/latest-version.sh)"
fi
TAG="$(sh ghostscript/tag.sh "$VERSION")"
NAME="ghostscript-${VERSION}-${ARCH}-apple-darwin"
echo "Ghostscript version: $VERSION, architecture: $ARCH"

OUT="$ROOT/out"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/ghostscript-macos.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
PKG="$WORK/pkg/$NAME"

group "Get the sources"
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
shasum -a 512 -c source.sha512
tar xJf "$SRC"
endgroup

group "Build $NAME"
cd "ghostscript-${VERSION}"
# See linux/musl/build-in-docker.sh.
rm -rf tesseract leptonica
# Libraries from Homebrew or MacPorts must not get in: no pkg-config, and
# only the system's include and library paths.
env -u CPATH -u C_INCLUDE_PATH -u LIBRARY_PATH -u CPPFLAGS -u LDFLAGS \
    PKG_CONFIG=false PKG_CONFIG_PATH= PKG_CONFIG_LIBDIR=/nonexistent \
    PATH="/usr/bin:/bin:/usr/sbin:/sbin" \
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
        --enable-mkromfs-quiet
env PATH="/usr/bin:/bin:/usr/sbin:/sbin" make -j"$(sysctl -n hw.ncpu)" gs

BIN=bin/gs
strip "$BIN"
# strip invalidates the linker's ad hoc signature, and arm64 Macs do not
# run unsigned binaries.
codesign -s - -f "$BIN"
file "$BIN"
otool -L "$BIN"
BAD="$(otool -L "$BIN" | tail -n +2 | awk '{print $1}' |
    grep -vE '^(/usr/lib/|/System/Library/)' || true)"
if [ -n "$BAD" ]; then
    echo "error: gs links to libraries that are not part of macOS:" >&2
    echo "$BAD" >&2
    exit 1
fi
MINOS="$(otool -l "$BIN" | awk '/LC_BUILD_VERSION/ {f=1} f && $1 == "minos" {print $2; exit}')"
echo "Minimum macOS version: $MINOS"
if [ "$MINOS" != "$MACOSX_DEPLOYMENT_TARGET" ]; then
    echo "error: minimum macOS version is $MINOS, expected $MACOSX_DEPLOYMENT_TARGET" >&2
    exit 1
fi

mkdir -p "$PKG/bin"
cp "$BIN" "$PKG/bin/gs"
cp LICENSE doc/COPYING "$PKG/"
cat > "$PKG/README.md" <<EOF
# Ghostscript ${VERSION}

Ghostscript ${VERSION} for macOS ${ARCH} (macOS ${MACOSX_DEPLOYMENT_TARGET} or
later), built from the upstream sources. It links only to macOS system
libraries, and runs from any directory: \`bin/gs\`. The init files, ICC
profiles and the base 35 fonts are compiled into the binary.

Ghostscript is licensed under the GNU Affero General Public License,
version 3 or later, see \`LICENSE\` and \`COPYING\`.
EOF
endgroup

group "Package $NAME"
mkdir -p "$OUT"
(cd "$WORK/pkg" && tar czf "$OUT/${NAME}.tar.gz" "$NAME")
cd "$OUT"
shasum -a 256 "${NAME}.tar.gz" > "${NAME}.tar.gz.sha256"
cat "${NAME}.tar.gz.sha256"

# Metadata for the release index. Not uploaded as a release asset.
mkdir -p "$OUT/meta"
cat > "$OUT/meta/${NAME}.tar.gz.json" <<EOT
{
  "tool": "ghostscript",
  "version": "${VERSION}",
  "os": "macos",
  "variant": "native",
  "arch": "${ARCH}",
  "file": "${NAME}.tar.gz",
  "sha256": "$(cut -d' ' -f1 "${NAME}.tar.gz.sha256")"
}
EOT
cat "$OUT/meta/${NAME}.tar.gz.json"
endgroup

if $TEST; then
    group "Test"
    # From the tarball, unpacked in another directory.
    mkdir "$WORK/test"
    tar xzf "$OUT/${NAME}.tar.gz" -C "$WORK/test"
    sh "$ROOT/ghostscript/tests/run.sh" "$VERSION" "$WORK/test/$NAME/bin/gs"
    endgroup
fi

echo "Done: out/${NAME}.tar.gz"
