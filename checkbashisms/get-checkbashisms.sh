#!/bin/sh
# Download devscripts from Debian and prepare checkbashisms from it.
# Used by all checkbashisms build scripts. Works on Alpine, Debian, Ubuntu
# and macOS: needs curl, tar with xz support, and sha256sum or shasum.
#
# Usage: sh checkbashisms/get-checkbashisms.sh <version> <dest-dir>
#
#   version   devscripts version, e.g. 2.26.18.
#   dest-dir  Created if needed. Gets `checkbashisms` (the script, with the
#             version filled in, not executable) and `COPYING` (GPL-2+).
#
# The source tarball is checked against the sha256 in the package's .dsc.
# Current versions come from deb.debian.org, older ones from
# snapshot.debian.org.

set -eu

VERSION="${1:?usage: get-checkbashisms.sh <version> <dest-dir>}"
DEST="${2:?usage: get-checkbashisms.sh <version> <dest-dir>}"

POOL="https://deb.debian.org/debian/pool/main/d/devscripts"
DSC="devscripts_${VERSION}.dsc"

sha256() {
    if command -v sha256sum >/dev/null 2>&1; then
        sha256sum "$1" | cut -d' ' -f1
    else
        shasum -a 256 "$1" | cut -d' ' -f1
    fi
}

TMP="$(mktemp -d "${TMPDIR:-/tmp}/get-checkbashisms.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
cd "$TMP"

if curl -fsL -o "$DSC" "${POOL}/${DSC}"; then
    BASE="$POOL"
else
    echo "devscripts ${VERSION} is not in the Debian pool, trying snapshot.debian.org"
    curl -fsSL -o srcfiles.json \
        "https://snapshot.debian.org/mr/package/devscripts/${VERSION}/srcfiles?fileinfo=1"
    # The first time snapshot.debian.org saw the .dsc, the archive state
    # that has all files of this version.
    SEEN="$(tr '{}' '\n\n' < srcfiles.json |
        sed -n "s/.*\"first_seen\":\"\([0-9TZ]*\)\",\"name\":\"devscripts_${VERSION}.dsc\".*/\1/p" |
        head -n 1)"
    if [ -z "$SEEN" ]; then
        echo "error: could not find devscripts ${VERSION} on snapshot.debian.org" >&2
        exit 1
    fi
    BASE="https://snapshot.debian.org/archive/debian/${SEEN}/pool/main/d/devscripts"
    curl -fsSL -o "$DSC" "${BASE}/${DSC}"
fi

# The source tarball and its sha256, from the Checksums-Sha256 field.
LINE="$(sed -n '/^Checksums-Sha256:/,/^[^ ]/p' "$DSC" |
    grep " devscripts_${VERSION}\.tar\.[a-z0-9]*\$" | head -n 1)"
SUM="$(echo "$LINE" | awk '{print $1}')"
TARBALL="$(echo "$LINE" | awk '{print $3}')"
if [ -z "$SUM" ] || [ -z "$TARBALL" ]; then
    echo "error: no source tarball in ${DSC}" >&2
    exit 1
fi
curl -fsSL -o "$TARBALL" "${BASE}/${TARBALL}"
GOT="$(sha256 "$TARBALL")"
if [ "$GOT" != "$SUM" ]; then
    echo "error: ${TARBALL}: sha256 is ${GOT}, expected ${SUM}" >&2
    exit 1
fi
echo "${TARBALL}: sha256 ${GOT}, OK"

mkdir src
tar xf "$TARBALL" -C src
SCRIPT="$(find src -path '*/scripts/checkbashisms.pl' | head -n 1)"
if [ -z "$SCRIPT" ]; then
    echo "error: no scripts/checkbashisms.pl in ${TARBALL}" >&2
    exit 1
fi
TOP="${SCRIPT%/scripts/checkbashisms.pl}"

cd - >/dev/null
mkdir -p "$DEST"
# devscripts' Makefile fills in the version the same way.
sed "s/###VERSION###/${VERSION}/" "$TMP/$SCRIPT" > "$DEST/checkbashisms"
cp "$TMP/$TOP/COPYING" "$DEST/COPYING"
