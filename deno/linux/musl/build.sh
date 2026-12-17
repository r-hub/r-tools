#!/usr/bin/env bash
# Build a static deno binary for Linux (musl), in Docker. Works on Linux
# and macOS.
#
# Usage: deno/linux/musl/build.sh [--arch x86_64|aarch64] [--no-test] [version]
#
#   version    deno version, e.g. 2.9.8 (or the upstream tag, v2.9.8).
#              Default: latest.
#   --arch     Architecture to build. Default: the host's. Building for
#              another architecture uses emulation, and is very slow.
#   --no-test  Do not test the binary on other distros.
#
# Output: out/deno-<version>-<arch>-unknown-linux-musl.tar.gz, .sha256 and
# out/meta/*.json, at the root of the repository.

set -euo pipefail

ALPINE_IMAGE="alpine:3.25"
TEST_IMAGES="alpine:latest debian:stable-slim ubuntu:latest fedora:latest"

usage() {
    sed -n '4,11p' "$0" | sed 's/^# \{0,1\}//'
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

latest_version() {
    if command -v gh >/dev/null 2>&1 && gh auth status >/dev/null 2>&1; then
        gh release view -R denoland/deno --json tagName -q .tagName
    else
        curl -fsSL https://api.github.com/repos/denoland/deno/releases/latest |
            sed -n 's/^ *"tag_name": *"\([^"]*\)".*/\1/p'
    fi
}

ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
cd "$ROOT"

if [ -z "$VERSION" ]; then
    VERSION="$(latest_version)"
    if [ -z "$VERSION" ]; then
        echo "error: could not find the latest deno version" >&2
        exit 1
    fi
fi
# Upstream tags are v<version>, our versions have no v.
VERSION="${VERSION#v}"
NAME="deno-${VERSION}-${ARCH}-unknown-linux-musl"
echo "deno version: $VERSION, architecture: $ARCH"

group "Build $NAME"
# Named volumes keep rustup, toolchains and the cargo registry between
# local builds. One set per architecture, shared with the other tools.
docker run --rm --platform "$PLATFORM" \
    -v "$ROOT:/work" -w /work \
    -v "r-tools-cargo-${ARCH}:/root/.cargo" \
    -v "r-tools-rustup-${ARCH}:/root/.rustup" \
    -e HOST_UID="$(id -u)" -e HOST_GID="$(id -g)" \
    "$ALPINE_IMAGE" \
    sh deno/linux/musl/build-in-docker.sh "$VERSION"
endgroup

if $TEST; then
    TEST_DIR="$(mktemp -d)"
    trap 'rm -rf "$TEST_DIR"' EXIT
    tar xzf "out/${NAME}.tar.gz" -C "$TEST_DIR"
    for image in $TEST_IMAGES; do
        group "Test on $image"
        # HTTPS with the system CA store, as quarto runs deno.
        docker run --rm --platform "$PLATFORM" -v "$TEST_DIR:/test" "$image" \
            sh -ec "
                deno=/test/${NAME}/deno
                export DENO_NO_UPDATE_CHECK=1
                \$deno --version
                \$deno eval 'const x: number = 6 * 7; console.log(x)' | grep -qx 42
                DENO_TLS_CA_STORE=system,mozilla \$deno eval \
                    'const r = await fetch(\"https://github.com\"); console.log(r.status)'
            "
        endgroup
    done
fi

echo "Done: out/${NAME}.tar.gz"
