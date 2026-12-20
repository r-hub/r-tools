#!/bin/sh
# Print the upstream release tag of a Ghostscript version:
# 10.08.1 -> gs10081.
#
# Usage: sh ghostscript/tag.sh <version>

set -eu

VERSION="${1:?usage: tag.sh <version>}"
case "$VERSION" in
    [0-9]*.[0-9][0-9].[0-9]) ;;
    *) echo "error: not a Ghostscript version: $VERSION" >&2; exit 1 ;;
esac
echo "gs$(echo "$VERSION" | tr -d .)"
