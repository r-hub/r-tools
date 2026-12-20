#!/bin/sh
# Test a portable Ghostscript build. Used on Linux, macOS and Windows
# (Git Bash).
#
# Usage: sh ghostscript/tests/run.sh <version> <gs>
#
#   version  The version it must report, e.g. 10.08.1.
#   gs       Path to the gs executable (gswin64c.exe on Windows).
#
# Runs in a new temporary directory with a space in its path, and uses
# relative file names only, so that Git Bash does not rewrite them.

set -eu

VERSION="${1:?usage: run.sh <version> <gs>}"
GS="${2:?usage: run.sh <version> <gs>}"

# Git Bash rewrites arguments that look like paths, e.g. /Helvetica or
# -dPDFSETTINGS=/ebook, when it runs a Windows program. Turn that off.
export MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*'

# Settings of another Ghostscript must not get in the way.
unset GS_LIB GS_OPTIONS GS_FONTPATH

fail() {
    echo "FAIL: $*" >&2
    exit 1
}

# An absolute path, because the tests run in another directory.
GS="$(cd "$(dirname "$GS")" && pwd)/$(basename "$GS")"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/gs-test.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
mkdir "$WORK/test dir"
cd "$WORK/test dir"

gs() {
    "$GS" -q -dBATCH -dNOPAUSE "$@"
}

echo "==> version"
got="$("$GS" --version | tr -d '\r')"
echo "$got"
[ "$got" = "$VERSION" ] || fail "gs reports $got, expected $VERSION"

echo "==> search path"
# The init files and fonts are compiled into the binary.
"$GS" -h | tr -d '\r' | sed -n '/Search path:/,$p'
"$GS" -h | grep -q '%rom%' || fail "the search path has no %rom%"

cat > test.ps <<'EOF'
%!PS
/Helvetica findfont 24 scalefont setfont
72 720 moveto (Hello from Ghostscript) show
/Times-Bold findfont 18 scalefont setfont
72 680 moveto (Times-Bold works too) show
0.2 0.4 0.8 setrgbcolor
72 400 200 200 rectfill
showpage
EOF

echo "==> fonts"
# The base 35 fonts come from the binary. From a file, not with -c,
# because Git Bash would rewrite an argument that starts with / as a path.
cat > fonts.ps <<'EOF'
/Helvetica findfont /FontInfo get /FullName get ==
/Times-Bold findfont /FontInfo get /FullName get ==
EOF
got="$("$GS" -q -dBATCH -dNODISPLAY fonts.ps | tr -d '\r' | tr '\n' ' ')"
echo "$got"
[ "$got" = "(Nimbus Sans) (Nimbus Roman Bold) " ] ||
    fail "the base 35 fonts are not available"

echo "==> PostScript to PDF"
gs -sDEVICE=pdfwrite -sOutputFile=test.pdf test.ps
[ -s test.pdf ] || fail "no PDF output"
head -c 5 test.pdf | grep -q '^%PDF-' || fail "test.pdf is not a PDF"

echo "==> PDF to text"
gs -sDEVICE=txtwrite -sOutputFile=test.txt test.pdf
cat test.txt
grep -q 'Hello from Ghostscript' test.txt || fail "text not found in the PDF"

echo "==> PDF to PNG"
gs -sDEVICE=png16m -r72 -sOutputFile=test.png test.pdf
[ "$(od -An -c -j1 -N3 test.png | tr -d ' ')" = "PNG" ] ||
    fail "test.png is not a PNG"

echo "==> bounding box"
"$GS" -q -dBATCH -dNOPAUSE -sDEVICE=bbox test.pdf 2>&1 | tr -d '\r' |
    tee bbox.txt
grep -q '^%%BoundingBox: ' bbox.txt || fail "no bounding box"

echo "==> compact PDF"
# Like tools::compactPDF() in R.
gs -sDEVICE=pdfwrite -dAutoRotatePages=/None -dPDFSETTINGS=/ebook \
    -sOutputFile=compact.pdf test.pdf
gs -sDEVICE=txtwrite -sOutputFile=compact.txt compact.pdf
grep -q 'Hello from Ghostscript' compact.txt || fail "compact PDF is broken"

echo "==> EPS"
gs -sDEVICE=eps2write -sOutputFile=test.eps test.ps
head -n 1 test.eps | grep -q '^%!PS-Adobe-3.0 EPSF' || fail "test.eps is not EPS"

echo "All tests passed."
