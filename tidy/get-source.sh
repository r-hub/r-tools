#!/bin/sh
# Download the HTML Tidy sources of a version, check them and unpack them.
# Upstream publishes no checksums, so the sha256 of each version's source
# tarball is kept in tidy/sources.sha256. To build a new version, add its
# line there.
#
# Usage: sh tidy/get-source.sh <version> <dir>
# Output: <dir>/tidy-html5-<version>

set -eu

VERSION="${1:?usage: get-source.sh <version> <dir>}"
DIR="${2:?usage: get-source.sh <version> <dir>}"
SUMS="$(cd "$(dirname "$0")" && pwd)/sources.sha256"
SRC="tidy-html5-${VERSION}.tar.gz"

grep "  ${SRC}\$" "$SUMS" > "$DIR/source.sha256" || true
if [ ! -s "$DIR/source.sha256" ]; then
    echo "error: ${SRC} is not in tidy/sources.sha256, add its sha256 there" >&2
    exit 1
fi

cd "$DIR"
# Upstream tags are 5.8.0, older ones v5.6.0.
curl -sSfL -o "$SRC" \
    "https://github.com/htacg/tidy-html5/archive/refs/tags/${VERSION}.tar.gz" ||
    curl -sSfL -o "$SRC" \
        "https://github.com/htacg/tidy-html5/archive/refs/tags/v${VERSION}.tar.gz"
if command -v sha256sum >/dev/null 2>&1; then
    sha256sum -c source.sha256
else
    shasum -a 256 -c source.sha256
fi
tar xzf "$SRC"
if [ ! -d "tidy-html5-${VERSION}" ]; then
    echo "error: ${SRC} has no tidy-html5-${VERSION} directory" >&2
    exit 1
fi
