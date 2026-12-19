#!/bin/sh
# Print the devscripts version in Debian unstable, the latest
# checkbashisms version.
#
# Usage: sh checkbashisms/latest-version.sh

set -eu

VERSION="$(curl -fsSL https://sources.debian.org/api/src/devscripts/ |
    tr '{' '\n' | grep '"sid"' |
    sed -n 's/.*"version":"\([^"]*\)".*/\1/p' | head -n 1)"
if [ -z "$VERSION" ]; then
    echo "error: could not find the latest devscripts version" >&2
    exit 1
fi
echo "$VERSION"
