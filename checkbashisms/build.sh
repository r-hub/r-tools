#!/usr/bin/env bash
# Build checkbashisms: the script only, for any OS that has Perl. On
# Linux and Windows without Perl, install the portable perl from this
# repository first (see perl/).
#
# Usage: checkbashisms/build.sh [--no-test] [version]
#
#   version    devscripts version, e.g. 2.26.18. Default: the version in
#              Debian unstable.
#   --no-test  Do not run the tests. They need perl on the PATH.
#
# Output: out/checkbashisms-<version>.tar.gz, .sha256 and out/meta/*.json,
# at the root of the repository.

set -euo pipefail

usage() {
    sed -n '6,11p' "$0" | sed 's/^# \{0,1\}//'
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

sha256() {
    if command -v sha256sum >/dev/null 2>&1; then
        sha256sum "$1" | cut -d' ' -f1
    else
        shasum -a 256 "$1" | cut -d' ' -f1
    fi
}

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

if [ -z "$VERSION" ]; then
    VERSION="$(sh checkbashisms/latest-version.sh)"
fi
NAME="checkbashisms-${VERSION}"
echo "checkbashisms version: $VERSION"

OUT="$ROOT/out"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/checkbashisms.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
PKG="$WORK/pkg/$NAME"

sh checkbashisms/get-checkbashisms.sh "$VERSION" "$WORK/cb"
mkdir -p "$PKG/bin" "$PKG/licenses/checkbashisms"
# The first perl on the PATH: the system's, or the portable one.
sed '1s|^#!.*perl.*$|#!/usr/bin/env perl|' "$WORK/cb/checkbashisms" > "$PKG/bin/checkbashisms"
if [ "$(head -n 1 "$PKG/bin/checkbashisms")" != "#!/usr/bin/env perl" ]; then
    echo "error: unexpected first line in checkbashisms.pl" >&2
    exit 1
fi
chmod 755 "$PKG/bin/checkbashisms"
# For Windows, which ignores the #! line.
sed 's/$/\r/' > "$PKG/bin/checkbashisms.bat" <<'EOF'
@echo off
rem Run checkbashisms with the first perl on the PATH.
setlocal
set ERRORLEVEL=
perl "%~dp0checkbashisms" %*
exit /b %ERRORLEVEL%
EOF
cp "$WORK/cb/COPYING" "$PKG/licenses/checkbashisms/COPYING"

cat > "$PKG/README.md" <<EOF
# checkbashisms ${VERSION}

checkbashisms from Debian's devscripts ${VERSION}. It needs Perl on the
PATH. Run \`bin/checkbashisms\`, or \`bin\\checkbashisms.bat\` on Windows.

checkbashisms is GPL-2+, see \`licenses/checkbashisms/COPYING\`.
EOF

mkdir -p "$OUT"
(cd "$WORK/pkg" && tar czf "$OUT/${NAME}.tar.gz" "$NAME")
cd "$OUT"
echo "$(sha256 "${NAME}.tar.gz")  ${NAME}.tar.gz" > "${NAME}.tar.gz.sha256"
cat "${NAME}.tar.gz.sha256"

# Metadata for the release index. Not uploaded as a release asset.
mkdir -p "$OUT/meta"
cat > "$OUT/meta/${NAME}.tar.gz.json" <<EOT
{
  "tool": "checkbashisms",
  "version": "${VERSION}",
  "os": "any",
  "variant": "script",
  "arch": "any",
  "file": "${NAME}.tar.gz",
  "sha256": "$(sha256 "${NAME}.tar.gz")"
}
EOT
cat "$OUT/meta/${NAME}.tar.gz.json"

if $TEST; then
    TEST_DIR="$WORK/test dir"
    mkdir -p "$TEST_DIR"
    tar xzf "$OUT/${NAME}.tar.gz" -C "$TEST_DIR"
    case "$(uname -s)" in
        MINGW*|MSYS*|CYGWIN*)
            sh "$ROOT/checkbashisms/tests/run.sh" "$VERSION" \
                "$TEST_DIR/$NAME/bin/checkbashisms.bat"
            ;;
        *)
            # Through a symlink, as rig may install it.
            ln -s "$TEST_DIR/$NAME/bin/checkbashisms" "$WORK/checkbashisms-link"
            sh "$ROOT/checkbashisms/tests/run.sh" "$VERSION" "$WORK/checkbashisms-link"
            ;;
    esac
fi

echo "Done: out/${NAME}.tar.gz"
