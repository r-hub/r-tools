#!/usr/bin/env bash
# Build a portable HTML Tidy binary for Windows (x86_64), with MSVC and
# the static C runtime, so tidy.exe needs only Windows system DLLs. Runs on
# Windows, in Git Bash, and needs cmake and Visual Studio with the C++
# tools, like on GitHub's Windows runners.
#
# Usage: tidy/windows/msvc/build.sh [--no-test] [version]
#
#   version    HTML Tidy version, e.g. 5.8.0. Default: latest.
#   --no-test  Do not run the tests.
#
# Output: out/tidy-<version>-x86_64-pc-windows.zip, .sha256 and
# out/meta/*.json, at the root of the repository.

set -euo pipefail

usage() {
    sed -n '7,10p' "$0" | sed 's/^# \{0,1\}//'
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

case "$(uname -s)" in
    MINGW*|MSYS*) ;;
    *) echo "error: this script runs on Windows (Git Bash) only" >&2; exit 1 ;;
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
ARCH=x86_64
NAME="tidy-${VERSION}-${ARCH}-pc-windows"
echo "HTML Tidy version: $VERSION, architecture: $ARCH"

OUT="$ROOT/out"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/tidy-windows.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
PKG="$WORK/pkg/$NAME"

group "Get the sources"
sh tidy/get-source.sh "$VERSION" "$WORK"
endgroup

group "Build $NAME"
cd "$WORK/tidy-html5-${VERSION}"
# The default generator is the newest Visual Studio. The static C runtime
# (/MT): tidy's own USE_STATIC_RUNTIME, and CMake's way too, in case a
# newer tidy uses that. CMAKE_POLICY_VERSION_MINIMUM: CMake 4 refuses
# tidy's cmake_minimum_required(2.8.12) otherwise.
cmake -S . -B build -A x64 -Wno-dev \
    -DCMAKE_POLICY_VERSION_MINIMUM=3.5 \
    -DCMAKE_POLICY_DEFAULT_CMP0091=NEW \
    -DCMAKE_MSVC_RUNTIME_LIBRARY=MultiThreaded \
    -DUSE_STATIC_RUNTIME=ON \
    -DBUILD_SHARED_LIB=OFF
cmake --build build --config Release --target tidy -- -m

BIN=build/Release/tidy.exe
ls -l "$BIN"
# The DLLs that tidy.exe imports, from the names in the binary. None of
# them may be a C runtime DLL, which Windows may not have.
DLLS="$(LC_ALL=C grep -aoE '[A-Za-z0-9_.-]+\.[dD][lL][lL]' "$BIN" | sort -uf)"
echo "DLLs: $(echo "$DLLS" | tr '\n' ' ')"
BAD="$(echo "$DLLS" | grep -iE '^(vcruntime|msvcp|msvcr|ucrtbase|api-ms-win-crt)' || true)"
if [ -n "$BAD" ]; then
    echo "error: tidy.exe needs C runtime DLLs:" >&2
    echo "$BAD" >&2
    exit 1
fi

mkdir -p "$PKG/bin"
cp "$BIN" "$PKG/bin/tidy.exe"
cp README/LICENSE.md "$PKG/"
cat > "$PKG/README.md" <<EOF2
# HTML Tidy ${VERSION}

HTML Tidy ${VERSION} for Windows ${ARCH}, built from the upstream sources
with Visual C++ and its static runtime. It needs no other DLLs, and runs
from any directory: \`bin\\tidy.exe\`.

HTML Tidy is licensed under the W3C license, see \`LICENSE.md\`.
EOF2
endgroup

group "Package $NAME"
mkdir -p "$OUT"
rm -f "$OUT/${NAME}.zip"
# Git Bash has no zip, but GitHub's Windows runners have 7z.
if command -v zip >/dev/null 2>&1; then
    (cd "$WORK/pkg" && zip -qr -X "$OUT/${NAME}.zip" "$NAME")
else
    (cd "$WORK/pkg" && 7z a -tzip -bd "$OUT/${NAME}.zip" "$NAME" > /dev/null)
fi
cd "$OUT"
sha256sum "${NAME}.zip" > "${NAME}.zip.sha256"
cat "${NAME}.zip.sha256"

# Metadata for the release index. Not uploaded as a release asset.
mkdir -p "$OUT/meta"
cat > "$OUT/meta/${NAME}.zip.json" <<EOT
{
  "tool": "tidy",
  "version": "${VERSION}",
  "os": "windows",
  "variant": "msvc",
  "arch": "${ARCH}",
  "file": "${NAME}.zip",
  "sha256": "$(cut -d' ' -f1 "${NAME}.zip.sha256")"
}
EOT
cat "$OUT/meta/${NAME}.zip.json"
endgroup

if $TEST; then
    group "Test"
    # From the zip, unpacked in a directory with a space in its path, and
    # with nothing but Git Bash and Windows on the PATH.
    TEST_DIR="$WORK/test dir"
    mkdir -p "$TEST_DIR"
    if command -v unzip >/dev/null 2>&1; then
        unzip -q "$OUT/${NAME}.zip" -d "$TEST_DIR"
    else
        7z x -y -bd -o"$TEST_DIR" "$OUT/${NAME}.zip" > /dev/null
    fi
    PATH="/usr/bin:/c/Windows/system32:/c/Windows" \
        sh "$ROOT/tidy/tests/run.sh" "$VERSION" "$TEST_DIR/$NAME/bin/tidy.exe"
    endgroup
fi

echo "Done: out/${NAME}.zip"
