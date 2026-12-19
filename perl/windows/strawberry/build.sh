#!/usr/bin/env bash
# Build a portable Perl for Windows (x86_64), from the Strawberry Perl
# portable edition, without its C toolchain and extra CPAN modules. Only
# repackages files, so it runs on Linux, macOS and Windows (Git Bash).
# Needs curl, unzip, zip and python3.
#
# Usage: perl/windows/strawberry/build.sh [--no-test] [version]
#
#   version    Perl version, e.g. 5.42.3. Default: the newest version that
#              Strawberry Perl has a build for.
#   --no-test  Do not run the tests. They run only on Windows anyway.
#
# Output: out/perl-<version>-x86_64-pc-windows.zip, .sha256 and
# out/meta/*.json, at the root of the repository.
#
# The Strawberry Perl zip (about 300 MB) is kept in
# ${XDG_CACHE_HOME:-~/.cache}/r-tools, for the next build.

set -euo pipefail

usage() {
    sed -n '7,12p' "$0" | sed 's/^# \{0,1\}//'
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

ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
cd "$ROOT"

# Perl version, Strawberry version, URL and sha256 of the portable zip.
RELEASE="$(python3 perl/windows/strawberry/find-release.py "${VERSION:-latest}")"
IFS=$'\t' read -r VERSION STRAWBERRY_VERSION STRAWBERRY_URL STRAWBERRY_SHA256 <<<"$RELEASE"
ARCH=x86_64
NAME="perl-${VERSION}-${ARCH}-pc-windows"
echo "Perl version: $VERSION, Strawberry Perl: $STRAWBERRY_VERSION"

OUT="$ROOT/out"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/perl-windows.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
PKG="$WORK/pkg/$NAME"

group "Get Strawberry Perl $STRAWBERRY_VERSION"
CACHE="${XDG_CACHE_HOME:-$HOME/.cache}/r-tools"
ZIP="${STRAWBERRY_URL##*/}"
mkdir -p "$CACHE"
if [ ! -f "$CACHE/$ZIP" ] || [ "$(sha256 "$CACHE/$ZIP")" != "$STRAWBERRY_SHA256" ]; then
    curl -fSL -o "$CACHE/$ZIP.tmp" "$STRAWBERRY_URL"
    mv "$CACHE/$ZIP.tmp" "$CACHE/$ZIP"
fi
GOT="$(sha256 "$CACHE/$ZIP")"
if [ "$GOT" != "$STRAWBERRY_SHA256" ]; then
    echo "error: $ZIP: sha256 is $GOT, expected $STRAWBERRY_SHA256" >&2
    exit 1
fi
echo "$ZIP: sha256 $GOT, OK"
# Only what we need: not the gcc toolchain (c/). perl/vendor is needed for
# the core modules that Strawberry upgraded there, see below.
unzip -q "$CACHE/$ZIP" -d "$WORK/sp" \
    'perl/bin/perl.exe' 'perl/bin/*.dll' 'perl/lib/*' 'perl/vendor/lib/*' \
    'licenses/perl/*' 'c/bin/*.dll'
endgroup

group "Package $NAME"
SP="$WORK/sp"
mkdir -p "$PKG/bin"

# Core modules, without documentation and files for building extensions.
# Windows Perl finds them relative to perl5xx.dll, in ../lib.
cp -R "$SP/perl/lib" "$PKG/lib"
# Some files in the zip are read-only, and some are replaced below.
chmod -R u+w "$PKG/lib"

# Strawberry upgrades some core modules in perl/vendor, and then the core
# copy in perl/lib can be incomplete: e.g. perl/lib has Socket.pm, but
# Socket.xs.dll is only in perl/vendor. For every module installed in both
# places, copy the files of the vendor version, from its .packlist.
for packlist in $(cd "$SP/perl/vendor/lib/auto" && find . -name .packlist); do
    dist="$(dirname "$packlist")"
    [ -f "$SP/perl/lib/auto/$dist/.packlist" ] || continue
    echo "Upgraded in perl/vendor: ${dist#./}"
    tr -d '\r' < "$SP/perl/vendor/lib/auto/$packlist" | tr '\\' / |
        sed -n 's|^.*/perl/vendor/lib/||p' |
        while read -r file; do
            mkdir -p "$PKG/lib/$(dirname "$file")"
            cp "$SP/perl/vendor/lib/$file" "$PKG/lib/$file"
        done
done

# perl.exe, and the DLLs it and the core XS modules need, found from the
# DLL names in the binaries. Names that are not in perl/bin or c/bin are
# Windows system DLLs.
dll_names() {
    LC_ALL=C grep -aoE '[A-Za-z0-9_.+-]+\.[dD][lL][lL]' "$@" | sed 's/.*://' | sort -u
}
cp "$SP/perl/bin/perl.exe" "$PKG/bin/"
TODO="$SP/perl/bin/perl.exe $(find "$PKG/lib" -name '*.dll' | tr '\n' ' ')"
while [ -n "$TODO" ]; do
    # shellcheck disable=SC2086
    NAMES="$(dll_names $TODO)"
    TODO=""
    for dll in $NAMES; do
        [ -f "$PKG/bin/$dll" ] && continue
        for dir in "$SP/perl/bin" "$SP/c/bin"; do
            if [ -f "$dir/$dll" ]; then
                cp "$dir/$dll" "$PKG/bin/$dll"
                TODO="$TODO $dir/$dll"
                break
            fi
        done
    done
done
echo "Files in bin:"
ls -l "$PKG/bin"

# Remove documentation and files for building extensions.
find "$PKG/lib" -type d \( -name pod -o -name CORE \) -prune -exec rm -rf {} +
find "$PKG/lib" -type f \( -name '*.pod' -o -name '*.a' -o -name '*.h' \
    -o -name '.packlist' -o -name '*.e2x' -o -name 'extralibs.*' \) -delete
find "$PKG/lib" -type d -empty -delete

mkdir -p "$PKG/licenses/perl"
cp "$SP"/licenses/perl/* "$PKG/licenses/perl/"
cp "$ROOT/perl/windows/strawberry/RUNTIME-LICENSES.md" "$PKG/licenses/"

cat > "$PKG/README.md" <<EOF
# Perl ${VERSION}

Perl ${VERSION} for Windows x86_64, from Strawberry Perl
${STRAWBERRY_VERSION} (portable edition), with the core modules only, and
without the C toolchain. It runs from any directory: \`bin\\perl.exe\`.

- Perl: GPL-1+ or Artistic License, see \`licenses/perl/\`.
- GCC runtime DLLs: see \`licenses/RUNTIME-LICENSES.md\`.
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
  "tool": "perl",
  "version": "${VERSION}",
  "os": "windows",
  "variant": "strawberry",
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
            # From a copy in another directory, with a space in its path.
            TEST_DIR="$WORK/test dir"
            mkdir -p "$TEST_DIR"
            # Git Bash has no unzip, but GitHub's Windows runners have 7z.
            if command -v unzip >/dev/null 2>&1; then
                unzip -q "$OUT/${NAME}.zip" -d "$TEST_DIR"
            else
                7z x -y -bd -o"$TEST_DIR" "$OUT/${NAME}.zip" > /dev/null
            fi
            sh "$ROOT/perl/tests/run.sh" "$VERSION" "$TEST_DIR/$NAME/bin/perl.exe"
            endgroup
            ;;
        *)
            echo "Not on Windows, tests skipped."
            ;;
    esac
fi

echo "Done: out/${NAME}.zip"
