#!/usr/bin/env bash
# Build quarto for Linux (musl), in Docker. Works on Linux and macOS.
# Starts from the upstream glibc tarball and replaces the tools in it that
# need glibc: deno, typst-gather and dart-sass.
#
# Usage: quarto/linux/musl/build.sh [--arch x86_64|aarch64] [--no-test] [version]
#
#   version    quarto version, e.g. 1.11.9 (or the upstream tag, v1.11.9).
#              Default: latest.
#   --arch     Architecture to build. Default: the host's. Building for
#              another architecture uses emulation, and is slow.
#   --no-test  Do not test quarto on other distros.
#
# Needs the static musl deno build of the deno version that quarto pins,
# from index/deno.json, or in out/ if it is not published yet.
#
# Output: out/quarto-<version>-linux-musl-<amd64|arm64>.tar.gz, .sha256 and
# out/meta/*.json, at the root of the repository.

set -euo pipefail

ALPINE_IMAGE="alpine:3.25"
TEST_IMAGES="alpine:latest debian:stable-slim ubuntu:latest fedora:latest"

usage() {
    sed -n '6,13p' "$0" | sed 's/^# \{0,1\}//'
    exit "${1:-0}"
}

VERSION=""
ARCH=""
TEST=true
while [ $# -gt 0 ]; do
    case "$1" in
        --arch) ARCH="${2:?--arch needs a value}"; shift 2 ;;
        --arch=*) ARCH="${1#--arch=}"; shift ;;
        --no-test) TEST=false; shift ;;
        -h|--help) usage ;;
        -*) echo "error: unknown option: $1" >&2; usage 1 >&2 ;;
        *) VERSION="$1"; shift ;;
    esac
done

if [ -z "$ARCH" ]; then
    ARCH="$(uname -m)"
fi
case "$ARCH" in
    x86_64|amd64) ARCH=x86_64; QARCH=amd64; PLATFORM=linux/amd64 ;;
    aarch64|arm64) ARCH=aarch64; QARCH=arm64; PLATFORM=linux/arm64 ;;
    *) echo "error: unsupported architecture: $ARCH" >&2; exit 1 ;;
esac

group() {
    if [ -n "${GITHUB_ACTIONS:-}" ]; then echo "::group::$*"; else echo "==> $*"; fi
}
endgroup() {
    if [ -n "${GITHUB_ACTIONS:-}" ]; then echo "::endgroup::"; fi
}

latest_version() {
    if command -v gh >/dev/null 2>&1 && gh auth status >/dev/null 2>&1; then
        gh release view -R quarto-dev/quarto-cli --json tagName -q .tagName
    else
        curl -fsSL https://api.github.com/repos/quarto-dev/quarto-cli/releases/latest |
            sed -n 's/^ *"tag_name": *"\([^"]*\)".*/\1/p'
    fi
}

ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
cd "$ROOT"

if [ -z "$VERSION" ]; then
    VERSION="$(latest_version)"
    if [ -z "$VERSION" ]; then
        echo "error: could not find the latest quarto version" >&2
        exit 1
    fi
fi
# Upstream tags are v<version>, our versions have no v.
VERSION="${VERSION#v}"
NAME="quarto-${VERSION}-linux-musl-${QARCH}"
echo "quarto version: $VERSION, architecture: $ARCH"

# Versions of the bundled tools, from quarto's configuration file.
CONFIG="$(curl -sSfL "https://raw.githubusercontent.com/quarto-dev/quarto-cli/v${VERSION}/configuration")"
config_value() {
    local value
    value="$(printf '%s\n' "$CONFIG" | sed -n "s/^export $1=\(.*\)\$/\1/p")"
    if [ -z "$value" ]; then
        echo "error: no $1 in quarto's configuration file" >&2
        exit 1
    fi
    echo "${value#v}"
}
DENO_VERSION="$(config_value DENO)"
DARTSASS_VERSION="$(config_value DARTSASS)"
TYPST_GATHER_VERSION="$(config_value TYPST_GATHER)"
echo "deno: $DENO_VERSION, dart-sass: $DARTSASS_VERSION, typst-gather: $TYPST_GATHER_VERSION"

DEPS="$(mktemp -d)"
TEST_DIR=""
trap 'rm -rf "$DEPS" ${TEST_DIR:+"$TEST_DIR"}' EXIT

# Our static deno: the published one if the index has it, else a local
# build in out/. It goes to a temporary folder, not out/, so it is not
# uploaded with quarto.
DENO_FILE="deno-${DENO_VERSION}-${ARCH}-unknown-linux-musl.tar.gz"
DENO_ASSET="$(python3 -c '
import json, sys
index, version, file = sys.argv[1:]
try:
    data = json.load(open(index))
except FileNotFoundError:
    sys.exit(0)
for v in data["versions"]:
    if v["version"] == version:
        for a in v["assets"]:
            if a["file"] == file:
                print(a["url"], a["sha256"])
' index/deno.json "$DENO_VERSION" "$DENO_FILE")"
if [ -n "$DENO_ASSET" ]; then
    echo "deno: ${DENO_ASSET% *}"
    curl -sSfL -o "$DEPS/$DENO_FILE" "${DENO_ASSET% *}"
    DENO_SHA256="${DENO_ASSET#* }"
elif [ -f "out/$DENO_FILE" ]; then
    echo "deno: out/$DENO_FILE"
    cp "out/$DENO_FILE" "$DEPS/"
    DENO_SHA256="$(cut -d' ' -f1 "out/$DENO_FILE.sha256")"
else
    echo "error: no static deno ${DENO_VERSION} for ${ARCH}, build deno first:" >&2
    echo "  deno/linux/musl/build.sh --arch ${ARCH} ${DENO_VERSION}" >&2
    exit 1
fi

group "Build $NAME"
# Named volumes keep rustup, toolchains and the cargo registry between
# local builds. One set per architecture, shared with the other tools.
docker run --rm --platform "$PLATFORM" \
    -v "$ROOT:/work" -w /work \
    -v "$DEPS:/deps:ro" \
    -v "r-tools-cargo-${ARCH}:/root/.cargo" \
    -v "r-tools-rustup-${ARCH}:/root/.rustup" \
    -e HOST_UID="$(id -u)" -e HOST_GID="$(id -g)" \
    -e DENO_TARBALL="/deps/$DENO_FILE" -e DENO_SHA256="$DENO_SHA256" \
    -e DENO_VERSION="$DENO_VERSION" -e DARTSASS_VERSION="$DARTSASS_VERSION" \
    -e TYPST_GATHER_VERSION="$TYPST_GATHER_VERSION" \
    "$ALPINE_IMAGE" \
    sh quarto/linux/musl/build-in-docker.sh "$VERSION"
endgroup

if $TEST; then
    TEST_DIR="$(mktemp -d)"
    tar xzf "out/${NAME}.tar.gz" -C "$TEST_DIR"
    for image in $TEST_IMAGES; do
        group "Test on $image"
        # The quarto launcher is a bash script, Alpine has no bash. quarto
        # also runs `which`, and the Fedora image does not have it. Real
        # systems have both, so install them, as upstream quarto needs
        # them too.
        docker run --rm --platform "$PLATFORM" -v "$TEST_DIR:/test" "$image" \
            sh -ec "
                if command -v apk >/dev/null; then apk add --no-cache -q bash; fi
                if command -v dnf >/dev/null; then dnf install -y -q which; fi
                quarto=/test/quarto-${VERSION}/bin/quarto
                \$quarto --version
                mkdir /tmp/doc && cd /tmp/doc
                printf '%s\n' '---' 'title: Test' '---' '' '## Hello' '' 'Some *text*.' > test.qmd
                \$quarto render test.qmd --to html
                grep -q 'Hello' test.html
                \$quarto render test.qmd --to typst
                test -s test.pdf
            "
        endgroup
    done
fi

echo "Done: out/${NAME}.tar.gz"
