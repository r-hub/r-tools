#!/bin/sh
# Print the latest Ghostscript version, e.g. 10.08.1, from the newest
# release of ArtifexSoftware/ghostpdl-downloads (tagged gs10081).
#
# Usage: sh ghostscript/latest-version.sh

set -eu

REPO=ArtifexSoftware/ghostpdl-downloads

if command -v gh >/dev/null 2>&1 && gh auth status >/dev/null 2>&1; then
    assets="$(gh release view -R "$REPO" --json assets -q '.assets[].name')"
else
    assets="$(curl -fsSL "https://api.github.com/repos/$REPO/releases/latest" |
        sed -n 's/^ *"name": *"\([^"]*\)".*/\1/p')"
fi
version="$(echo "$assets" |
    sed -n 's/^ghostscript-\([0-9][0-9.]*[0-9]\)\.tar\.xz$/\1/p' | head -n 1)"
if [ -z "$version" ]; then
    echo "error: could not find the latest Ghostscript version" >&2
    exit 1
fi
echo "$version"
