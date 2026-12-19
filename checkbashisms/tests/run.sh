#!/bin/sh
# Test a checkbashisms build. Used on Linux, macOS, and Windows (Git Bash).
#
# Usage: sh checkbashisms/tests/run.sh <version> <command> [args...]
#
#   version  The devscripts version that --version must report.
#   command  How to run checkbashisms, e.g. /path/bin/checkbashisms or
#            /path/bin/checkbashisms.bat.

set -eu

VERSION="${1:?usage: run.sh <version> <command> [args...]}"
shift
if [ $# -eq 0 ]; then
    echo "usage: run.sh <version> <command> [args...]" >&2
    exit 1
fi

TESTS="$(cd "$(dirname "$0")" && pwd)"
cd "$TESTS"
OUTPUT="$(mktemp "${TMPDIR:-/tmp}/checkbashisms-test.XXXXXX")"
trap 'rm -f "$OUTPUT" "$OUTPUT.tmp"' EXIT

fail() {
    echo "FAIL: $*" >&2
    echo "--- output:" >&2
    cat "$OUTPUT" >&2
    exit 1
}

# Perl on Windows writes CRLF line endings.
strip_cr() {
    tr -d '\r' < "$OUTPUT" > "$OUTPUT.tmp"
    mv "$OUTPUT.tmp" "$OUTPUT"
}

# run <expected-status> <args...>: run checkbashisms, check the exit status.
run() {
    expected="$1"
    shift
    echo "==> $*"
    status=0
    "$@" > "$OUTPUT" 2>&1 || status=$?
    strip_cr
    cat "$OUTPUT"
    if [ "$status" != "$expected" ]; then
        fail "exit status $status, expected $expected"
    fi
}

contains() {
    grep -q -- "$1" "$OUTPUT" || fail "output does not contain '$1'"
}

run 0 "$@" --version
contains "version ${VERSION}\$"

run 0 "$@" --help
contains "Usage:"

run 0 "$@" good.sh
run 0 "$@" -f configure.sh
run 0 "$@" -n -p -x good.sh

run 1 "$@" bad.sh
contains "function"
contains "\[\["
contains "echo -e"
contains "RANDOM"
contains "source"

run 1 "$@" -x -p -e bad.sh
contains "function"

# Standard input goes through a temporary file (File::Temp).
echo "==> checkbashisms < bad.sh"
status=0
"$@" < bad.sh > "$OUTPUT" 2>&1 || status=$?
strip_cr
cat "$OUTPUT"
[ "$status" = 1 ] || fail "exit status $status, expected 1"
contains "(stdin)"

echo "All tests passed."
