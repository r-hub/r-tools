#!/bin/sh
# Build a static air binary for Linux (musl). Runs inside an Alpine
# container, on the architecture being built (x86_64 or aarch64).
# Do not call this directly, use build.sh, which starts the container.
#
# Usage: sh air/linux/musl/build-in-docker.sh <version>
# Output: out/air-<version>-<arch>-unknown-linux-musl.tar.gz and .sha256

set -eu

VERSION="${1:?usage: build-in-docker.sh <air-version>}"
ARCH="$(uname -m)"
TARGET="${ARCH}-unknown-linux-musl"
# Upstream file names have no version, ours do.
NAME="air-${VERSION}-${TARGET}"

ROOT="$(pwd)"
OUT="${ROOT}/out"
WORK="$(mktemp -d)"

apk add --no-cache build-base curl file

# Use rustup, not Alpine's rust package: rustup's musl toolchain links
# static binaries by default. ~/.cargo may be a cache volume that already
# has rustup in it.
CARGO_HOME="${CARGO_HOME:-$HOME/.cargo}"

# Builds running at the same time share the cache volumes. Cargo locks its
# package cache itself, rustup does not: hold a lock for the rustup steps.
mkdir -p "$CARGO_HOME"
exec 9>"$CARGO_HOME/.r-tools-rustup.lock"
flock 9

if [ ! -x "$CARGO_HOME/bin/rustup" ]; then
    curl -sSfL https://sh.rustup.rs |
        sh -s -- -y --profile minimal --default-toolchain none
fi
. "$CARGO_HOME/env"

cd "$WORK"
curl -sSfL "https://github.com/posit-dev/air/archive/refs/tags/${VERSION}.tar.gz" |
    tar xzf -
cd "air-${VERSION}"

# Installs the toolchain pinned in air's rust-toolchain.toml.
rustup toolchain install --profile minimal
rustup target add "$TARGET"

flock -u 9
exec 9>&-

# musl's malloc is slow, especially with many threads, and air does not
# set a global allocator. Use mimalloc instead. `cargo add` only adds
# new packages to Cargo.lock, so --locked below still works.
MIMALLOC_VERSION=0.1.52
cargo add --package air "mimalloc@=${MIMALLOC_VERSION}"
cat >> crates/air/src/main.rs <<'EOF'

#[global_allocator]
static GLOBAL: mimalloc::MiMalloc = mimalloc::MiMalloc;
EOF
if ! grep -q mimalloc crates/air/Cargo.toml; then
    echo "error: could not add mimalloc to air" >&2
    exit 1
fi

RUSTFLAGS="-C target-feature=+crt-static" \
    cargo build --release --locked --bin air --target "$TARGET"

BIN="target/${TARGET}/release/air"
strip "$BIN"

# Checks: static, runs, reports the right version.
file "$BIN"
if ! file "$BIN" | grep -Eq 'static(ally|-pie) linked'; then
    echo "error: air binary is not statically linked" >&2
    exit 1
fi
if ! grep -aq mimalloc "$BIN"; then
    echo "error: air binary does not contain mimalloc" >&2
    exit 1
fi
"$BIN" --version
if ! "$BIN" --version | grep -q "$VERSION"; then
    echo "error: air --version does not report ${VERSION}" >&2
    exit 1
fi

# Same layout as upstream release tarballs: <name>/air
mkdir -p "$OUT" "$WORK/pkg/$NAME"
cp "$BIN" "$WORK/pkg/$NAME/air"
cd "$WORK/pkg"
tar czf "$OUT/${NAME}.tar.gz" "$NAME"
cd "$OUT"
sha256sum "${NAME}.tar.gz" > "${NAME}.tar.gz.sha256"
cat "${NAME}.tar.gz.sha256"

# Metadata for the release index. Not uploaded as a release asset.
mkdir -p "$OUT/meta"
cat > "$OUT/meta/${NAME}.tar.gz.json" <<EOF
{
  "tool": "air",
  "version": "${VERSION}",
  "os": "linux",
  "variant": "musl",
  "arch": "${ARCH}",
  "file": "${NAME}.tar.gz",
  "sha256": "$(cut -d' ' -f1 "${NAME}.tar.gz.sha256")"
}
EOF
cat "$OUT/meta/${NAME}.tar.gz.json"

# The container runs as root. Give the output to the user who started
# the build, so they can delete it without sudo.
if [ -n "${HOST_UID:-}" ]; then
    chown -R "${HOST_UID}:${HOST_GID:-$HOST_UID}" "$OUT"
fi

rm -rf "$WORK"
