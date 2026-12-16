#!/usr/bin/env bash
# Publish the build output of one tool version as a GitHub release, tagged
# <tool>-<version>. Creates the release, or adds to it if it exists, and
# replaces assets of the same name.
#
# Usage: scripts/publish-release.sh [--notes <text>] <tool> <version> [out-dir]
#
#   out-dir  Build output, with the meta/ folder that the build scripts
#            write. Default: out. Each file listed in meta/*.json and its
#            .sha256 file are uploaded.
#
# Needs gh, logged in. The repository is $GITHUB_REPOSITORY, or the one
# gh finds for the current directory.

set -euo pipefail

usage() {
    sed -n '6,13p' "$0" | sed 's/^# \{0,1\}//'
    exit "${1:-0}"
}

NOTES=""
ARGS=()
while [ $# -gt 0 ]; do
    case "$1" in
        --notes) NOTES="${2?--notes needs a value}"; shift 2 ;;
        -h|--help) usage ;;
        -*) echo "error: unknown option: $1" >&2; usage 1 >&2 ;;
        *) ARGS+=("$1"); shift ;;
    esac
done
if [ "${#ARGS[@]}" -lt 2 ] || [ "${#ARGS[@]}" -gt 3 ]; then
    usage 1 >&2
fi
TOOL="${ARGS[0]}"
VERSION="${ARGS[1]}"
OUT="${ARGS[2]:-out}"

REPO="${GITHUB_REPOSITORY:-$(gh repo view --json nameWithOwner -q .nameWithOwner)}"
TAG="${TOOL}-${VERSION}"

FILES=()
for meta in "$OUT"/meta/*.json; do
    [ -e "$meta" ] || { echo "error: no metadata files in $OUT/meta" >&2; exit 1; }
    file="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["file"])' "$meta")"
    FILES+=("$OUT/$file" "$OUT/$file.sha256")
done
ls -l "${FILES[@]}"

if gh release view "$TAG" -R "$REPO" >/dev/null 2>&1; then
    gh release upload "$TAG" "${FILES[@]}" --clobber -R "$REPO"
else
    gh release create "$TAG" "${FILES[@]}" -R "$REPO" \
        --title "${TOOL} ${VERSION}" --notes "$NOTES"
fi
echo "Published https://github.com/${REPO}/releases/tag/${TAG}"
