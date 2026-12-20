#!/usr/bin/env bash
# Build a static Ghostscript binary for Linux (musl), in Docker. Works on
# Linux and macOS.
#
# Usage: ghostscript/linux/musl/build.sh [--arch x86_64|aarch64] [--no-test] [version]
#
#   version    Ghostscript version, e.g. 10.08.1. Default: latest.
#   --arch     Architecture to build. Default: the host's. Building for
#              another architecture uses emulation, and is slow.
#   --no-test  Do not test the binary on other distros.
#
# Output: out/ghostscript-<version>-<arch>-unknown-linux-musl.tar.gz,
# .sha256 and out/meta/*.json, at the root of the repository.

set -euo pipefail

ALPINE_IMAGE="alpine:3.25"
TEST_IMAGES="alpine:latest debian:stable-slim ubuntu:latest fedora:latest"

usage() {
    sed -n '4,10p' "$0" | sed 's/^# \{0,1\}//'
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
    x86_64|amd64) ARCH=x86_64; PLATFORM=linux/amd64 ;;
    aarch64|arm64) ARCH=aarch64; PLATFORM=linux/arm64 ;;
    *) echo "error: unsupported architecture: $ARCH" >&2; exit 1 ;;
esac

group() {
    if [ -n "${GITHUB_ACTIONS:-}" ]; then echo "::group::$*"; else echo "==> $*"; fi
}
endgroup() {
    if [ -n "${GITHUB_ACTIONS:-}" ]; then echo "::endgroup::"; fi
}

ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
cd "$ROOT"

if [ -z "$VERSION" ]; then
    VERSION="$(sh ghostscript/latest-version.sh)"
fi
NAME="ghostscript-${VERSION}-${ARCH}-unknown-linux-musl"
echo "Ghostscript version: $VERSION, architecture: $ARCH"

group "Build $NAME"
docker run --rm --platform "$PLATFORM" \
    -v "$ROOT:/work" -w /work \
    -e HOST_UID="$(id -u)" -e HOST_GID="$(id -g)" \
    "$ALPINE_IMAGE" \
    sh ghostscript/linux/musl/build-in-docker.sh "$VERSION"
endgroup

if $TEST; then
    TEST_DIR="$(mktemp -d)"
    trap 'rm -rf "$TEST_DIR"' EXIT
    tar xzf "out/${NAME}.tar.gz" -C "$TEST_DIR"
    for image in $TEST_IMAGES; do
        group "Test on $image"
        docker run --rm --platform "$PLATFORM" \
            -v "$TEST_DIR:/test:ro" -v "$ROOT/ghostscript/tests:/tests:ro" \
            "$image" \
            sh /tests/run.sh "$VERSION" "/test/${NAME}/bin/gs"
        endgroup
    done
fi

echo "Done: out/${NAME}.tar.gz"
