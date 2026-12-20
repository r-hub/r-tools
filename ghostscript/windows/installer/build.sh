#!/usr/bin/env bash
# Build a portable Ghostscript for Windows (x86_64), from the upstream
# installer, with the Visual C++ runtime DLLs it needs next to it. Only
# repackages files, so it runs on Linux, macOS and Windows (Git Bash).
# Needs curl, 7z (or 7zz), zip and python3.
#
# Usage: ghostscript/windows/installer/build.sh [--no-test] [version]
#
#   version    Ghostscript version, e.g. 10.08.1. Default: latest.
#   --no-test  Do not run the tests. They run only on Windows anyway.
#
# Output: out/ghostscript-<version>-x86_64-pc-windows.zip, .sha256 and
# out/meta/*.json, at the root of the repository.
#
# The installer is kept in ${XDG_CACHE_HOME:-~/.cache}/r-tools, for the
# next build.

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

group() {
    if [ -n "${GITHUB_ACTIONS:-}" ]; then echo "::group::$*"; else echo "==> $*"; fi
}
endgroup() {
    if [ -n "${GITHUB_ACTIONS:-}" ]; then echo "::endgroup::"; fi
}
sha256() {
    if command -v sha256sum >/dev/null 2>&1; then
        sha256sum "$1" | cut -d' ' -f1
    else
        shasum -a 256 "$1" | cut -d' ' -f1
    fi
}
sha512() {
    if command -v sha512sum >/dev/null 2>&1; then
        sha512sum "$1" | cut -d' ' -f1
    else
        shasum -a 512 "$1" | cut -d' ' -f1
    fi
}
if command -v 7z >/dev/null 2>&1; then
    SEVENZIP=7z
elif command -v 7zz >/dev/null 2>&1; then
    SEVENZIP=7zz
else
    echo "error: needs 7z or 7zz" >&2
    exit 1
fi

ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
cd "$ROOT"

if [ -z "$VERSION" ]; then
    VERSION="$(sh ghostscript/latest-version.sh)"
fi
TAG="$(sh ghostscript/tag.sh "$VERSION")"
ARCH=x86_64
NAME="ghostscript-${VERSION}-${ARCH}-pc-windows"
echo "Ghostscript version: $VERSION"

OUT="$ROOT/out"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/ghostscript-windows.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
PKG="$WORK/pkg/$NAME"

group "Get the Ghostscript installer"
URL="https://github.com/ArtifexSoftware/ghostpdl-downloads/releases/download/${TAG}"
EXE="${TAG}w64.exe"
curl -sSfL -o "$WORK/SHA512SUMS" "${URL}/SHA512SUMS"
EXPECTED="$(awk -v f="$EXE" '$2 == f {print $1}' "$WORK/SHA512SUMS")"
if [ -z "$EXPECTED" ]; then
    echo "error: $EXE is not in SHA512SUMS" >&2
    exit 1
fi
CACHE="${XDG_CACHE_HOME:-$HOME/.cache}/r-tools"
mkdir -p "$CACHE"
if [ ! -f "$CACHE/$EXE" ] || [ "$(sha512 "$CACHE/$EXE")" != "$EXPECTED" ]; then
    curl -fSL -o "$CACHE/$EXE.tmp" "${URL}/${EXE}"
    mv "$CACHE/$EXE.tmp" "$CACHE/$EXE"
fi
GOT="$(sha512 "$CACHE/$EXE")"
if [ "$GOT" != "$EXPECTED" ]; then
    echo "error: $EXE: sha512 is $GOT, expected $EXPECTED" >&2
    exit 1
fi
echo "$EXE: sha512 OK"
# An NSIS installer, 7-Zip can unpack it. Only what we need: not the
# Resource, lib, doc and examples folders. The init files, ICC profiles
# and the base 35 fonts are compiled into gsdll64.dll.
"$SEVENZIP" x -y -bd -o"$WORK/inst" "$CACHE/$EXE" \
    bin/gswin64c.exe bin/gswin64.exe bin/gsdll64.dll doc/COPYING \
    vcredist_x64.exe > /dev/null
endgroup

group "Package $NAME"
mkdir -p "$PKG/bin"
cp "$WORK/inst/bin/gswin64c.exe" "$WORK/inst/bin/gswin64.exe" \
    "$WORK/inst/bin/gsdll64.dll" "$PKG/bin/"
# gs.exe, like on other systems. It loads gsdll64.dll from its folder.
cp "$PKG/bin/gswin64c.exe" "$PKG/bin/gs.exe"

# The installer runs vcredist_x64.exe to install the Visual C++ runtime.
# Instead, put the runtime DLLs that Ghostscript needs next to it. The
# Universal C runtime (api-ms-win-crt-*.dll) is part of Windows 10 and
# later.
CRT="$(LC_ALL=C grep -aohiE '(vcruntime|msvcp|concrt)[0-9a-z_]*\.dll' \
    "$PKG"/bin/*.exe "$PKG"/bin/*.dll | tr '[:upper:]' '[:lower:]' | sort -u)"
echo "Visual C++ runtime DLLs: $(echo "$CRT" | tr "\n" " ")"
# shellcheck disable=SC2086
python3 -I "$ROOT/ghostscript/windows/installer/extract-crt.py" \
    "$WORK/inst/vcredist_x64.exe" "$PKG/bin" $CRT
echo "Files in bin:"
ls -l "$PKG/bin"

cp "$WORK/inst/doc/COPYING" "$PKG/COPYING"
cat > "$PKG/README.md" <<EOF
# Ghostscript ${VERSION}

Ghostscript ${VERSION} for Windows x86_64, from the upstream installer
(\`${EXE}\`), with the Visual C++ runtime DLLs it needs. It runs from any
directory, without installation: \`bin\\gswin64c.exe\` (or \`bin\\gs.exe\`,
the same program) on the command line, \`bin\\gswin64.exe\` with a window.
The init files, ICC profiles and the base 35 fonts are compiled into
\`bin\\gsdll64.dll\`. Needs Windows 10 or later.

- Ghostscript is licensed under the GNU Affero General Public License,
  version 3 or later, see \`COPYING\`.
- The Visual C++ runtime DLLs (\`vcruntime140*.dll\`, \`msvcp140.dll\`) are
  from the Microsoft Visual C++ Redistributable that the upstream
  installer includes, and are redistributed under its license terms.
EOF

mkdir -p "$OUT"
rm -f "$OUT/${NAME}.zip"
(cd "$WORK/pkg" && zip -qr -X "$OUT/${NAME}.zip" "$NAME")
cd "$OUT"
echo "$(sha256 "${NAME}.zip")  ${NAME}.zip" > "${NAME}.zip.sha256"
cat "${NAME}.zip.sha256"
ls -l "${NAME}.zip"

# Metadata for the release index. Not uploaded as a release asset.
mkdir -p "$OUT/meta"
cat > "$OUT/meta/${NAME}.zip.json" <<EOT
{
  "tool": "ghostscript",
  "version": "${VERSION}",
  "os": "windows",
  "variant": "installer",
  "arch": "${ARCH}",
  "file": "${NAME}.zip",
  "sha256": "$(sha256 "${NAME}.zip")"
}
EOT
cat "$OUT/meta/${NAME}.zip.json"
endgroup

if $TEST; then
    case "$(uname -s)" in
        MINGW*|MSYS*|CYGWIN*)
            group "Test"
            TEST_DIR="$WORK/test dir"
            mkdir -p "$TEST_DIR"
            "$SEVENZIP" x -y -bd -o"$TEST_DIR" "$OUT/${NAME}.zip" > /dev/null
            sh "$ROOT/ghostscript/tests/run.sh" "$VERSION" "$TEST_DIR/$NAME/bin/gswin64c.exe"
            sh "$ROOT/ghostscript/tests/run.sh" "$VERSION" "$TEST_DIR/$NAME/bin/gs.exe"
            endgroup
            ;;
        *)
            echo "Not on Windows, tests skipped."
            ;;
    esac
fi

echo "Done: out/${NAME}.zip"
