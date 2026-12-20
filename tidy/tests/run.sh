#!/bin/sh
# Test a portable HTML Tidy build. Used on Linux, macOS and Windows
# (Git Bash).
#
# Usage: sh tidy/tests/run.sh <version> <tidy>
#
#   version  The version it must report, e.g. 5.8.0.
#   tidy     Path to the tidy executable (tidy.exe on Windows).
#
# Runs in a new temporary directory with a space in its path, and uses
# relative file names only, so that Git Bash does not rewrite them.

set -eu

VERSION="${1:?usage: run.sh <version> <tidy>}"
TIDY="${2:?usage: run.sh <version> <tidy>}"

# Settings of the user must not get in the way. HOME is also where tidy
# looks for ~/.tidyrc.
unset HTML_TIDY
HOME="$(mktemp -d "${TMPDIR:-/tmp}/tidy-home.XXXXXX")"
export HOME

fail() {
    echo "FAIL: $*" >&2
    exit 1
}

# An absolute path, because the tests run in another directory.
TIDY="$(cd "$(dirname "$TIDY")" && pwd)/$(basename "$TIDY")"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/tidy-test.XXXXXX")"
trap 'rm -rf "$WORK" "$HOME"' EXIT
mkdir "$WORK/test dir"
cd "$WORK/test dir"

# Runs tidy, prints its stderr and stdout, without \r, and sets $status.
run() {
    status=0
    "$TIDY" "$@" > stdout.txt 2> stderr.txt || status=$?
    tr -d '\r' < stderr.txt > stderr
    tr -d '\r' < stdout.txt > stdout
    cat stderr stdout
    echo "exit status: $status"
}

echo "==> version"
run -v
grep -q "^HTML Tidy for .* version ${VERSION}\$" stdout ||
    fail "tidy does not report version ${VERSION}"

cat > good.html <<'EOF2'
<!DOCTYPE html>
<html lang="en">
<head>
<title>Test</title>
</head>
<body>
<p>Hello</p>
</body>
</html>
EOF2
sed 's|<p>Hello</p>|<p>Hello <b>world</p>|' good.html > warn.html
sed 's|<p>Hello</p>|<p>Hello</p><foo>x</foo>|' good.html > error.html

# As in R CMD check, for the HTML help pages.
echo "==> R CMD check: no problems"
run -language en -qe --drop-empty-elements no good.html
[ "$status" = 0 ] || fail "exit status is $status, expected 0"
[ ! -s stderr ] || fail "unexpected output"

echo "==> R CMD check: warning"
run -language en -qe --drop-empty-elements no warn.html
[ "$status" = 1 ] || fail "exit status is $status, expected 1"
grep -q '^line 7 column 10 - Warning: missing </b> before </p>$' stderr ||
    fail "no warning"

echo "==> R CMD check: error"
run -language en -qe --drop-empty-elements no error.html
[ "$status" = 2 ] || fail "exit status is $status, expected 2"
grep -q '^line 7 column 13 - Error: <foo> is not recognized!$' stderr ||
    fail "no error"

echo "==> output file"
run -q -o out.html warn.html
[ "$status" = 1 ] || fail "exit status is $status, expected 1"
grep -q '<p>Hello <b>world</b></p>' out.html || fail "out.html is not fixed"

echo "==> modify in place"
cp warn.html modify.html
run -q -m modify.html
[ "$status" = 1 ] || fail "exit status is $status, expected 1"
grep -q '<p>Hello <b>world</b></p>' modify.html || fail "modify.html is not fixed"

echo "==> config file"
cat > tidy.conf <<'EOF2'
show-body-only: yes
show-warnings: no
EOF2
run -q -config tidy.conf warn.html
[ "$(cat stdout)" = "<p>Hello <b>world</b></p>" ] ||
    fail "the config file is not used"

echo "==> localization"
run -language fr -qe warn.html
grep -q 'Avertissement' stderr || fail "no French messages"

echo "All tests passed."
