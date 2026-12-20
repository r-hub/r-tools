#!/bin/sh
# Print the latest HTML Tidy version, e.g. 5.8.0, from the newest release
# (not pre-release) of htacg/tidy-html5.
#
# Usage: sh tidy/latest-version.sh

set -eu

REPO=htacg/tidy-html5

if command -v gh >/dev/null 2>&1 && gh auth status >/dev/null 2>&1; then
    tag="$(gh release view -R "$REPO" --json tagName -q .tagName)"
else
    tag="$(curl -fsSL "https://api.github.com/repos/$REPO/releases/latest" |
        sed -n 's/^ *"tag_name": *"\([^"]*\)".*/\1/p')"
fi
# Old tags were v5.6.0, newer ones are 5.8.0.
version="${tag#v}"
case "$version" in
    [0-9]*.[0-9]*.[0-9]*) ;;
    *) echo "error: could not find the latest HTML Tidy version" >&2; exit 1 ;;
esac
echo "$version"
