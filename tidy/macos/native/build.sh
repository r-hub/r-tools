#!/usr/bin/env bash
# Build a portable HTML Tidy binary for macOS, for the host's architecture
# (arm64 or x86_64). Runs on the host, not in a container. Needs the Xcode
# command line tools, cmake and curl.
#
# Usage: tidy/macos/native/build.sh [--no-test] [version]
#
#   version    HTML Tidy version, e.g. 5.8.0. Default: latest.
#   --no-test  Do not run the tests.
#
# Output: out/tidy-<version>-<arch>-apple-darwin.tar.gz, .sha256 and
# out/meta/*.json, at the root of the repository.
#
# The binary links only to macOS system libraries.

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
    VERSION="$(sh tidy/latest-version.sh)"
fi
NAME="tidy-${VERSION}-${ARCH}-apple-darwin"
echo "HTML Tidy version: $VERSION, architecture: $ARCH"

CMAKE="$(command -v cmake || true)"
if [ -z "$CMAKE" ]; then
    echo "error: needs cmake" >&2
    exit 1
fi

OUT="$ROOT/out"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/tidy-macos.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
PKG="$WORK/pkg/$NAME"

group "Get the sources"
sh tidy/get-source.sh "$VERSION" "$WORK"
endgroup

group "Build $NAME"
cd "$WORK/tidy-html5-${VERSION}"
# Tidy has no dependencies. Still, nothing from Homebrew or MacPorts must
# get in: only the system's include and library paths.
# CMAKE_POLICY_VERSION_MINIMUM: CMake 4 refuses tidy's
# cmake_minimum_required(2.8.12) otherwise.
env -u CPATH -u C_INCLUDE_PATH -u LIBRARY_PATH -u CPPFLAGS -u LDFLAGS -u CFLAGS \
    PATH="/usr/bin:/bin:/usr/sbin:/sbin" \
    "$CMAKE" -S . -B build -Wno-dev \
        -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_POLICY_VERSION_MINIMUM=3.5 \
        -DCMAKE_OSX_DEPLOYMENT_TARGET="$MACOSX_DEPLOYMENT_TARGET" \
        -DCMAKE_IGNORE_PREFIX_PATH="/opt/homebrew;/usr/local;/opt/local" \
        -DBUILD_SHARED_LIB=OFF
env PATH="/usr/bin:/bin:/usr/sbin:/sbin" \
    "$CMAKE" --build build --target tidy -j"$(sysctl -n hw.ncpu)"

BIN=build/tidy
strip "$BIN"
# strip invalidates the linker's ad hoc signature, and arm64 Macs do not
# run unsigned binaries.
codesign -s - -f "$BIN"
file "$BIN"
otool -L "$BIN"
BAD="$(otool -L "$BIN" | tail -n +2 | awk '{print $1}' |
    grep -vE '^(/usr/lib/|/System/Library/)' || true)"
if [ -n "$BAD" ]; then
    echo "error: tidy links to libraries that are not part of macOS:" >&2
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
cp "$BIN" "$PKG/bin/tidy"
cp README/LICENSE.md "$PKG/"
cat > "$PKG/README.md" <<EOF2
# HTML Tidy ${VERSION}

HTML Tidy ${VERSION} for macOS ${ARCH} (macOS ${MACOSX_DEPLOYMENT_TARGET} or
later), built from the upstream sources. It links only to macOS system
libraries, and runs from any directory: \`bin/tidy\`.

HTML Tidy is licensed under the W3C license, see \`LICENSE.md\`.
EOF2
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
  "tool": "tidy",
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
    sh "$ROOT/tidy/tests/run.sh" "$VERSION" "$WORK/test/$NAME/bin/tidy"
    endgroup
fi

echo "Done: out/${NAME}.tar.gz"
