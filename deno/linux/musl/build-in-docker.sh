#!/bin/sh
# Build a static deno binary for Linux (musl). Runs inside an Alpine
# container, on the architecture being built (x86_64 or aarch64).
# Do not call this directly, use build.sh, which starts the container.
#
# Usage: sh deno/linux/musl/build-in-docker.sh <version>
# Output: out/deno-<version>-<arch>-unknown-linux-musl.tar.gz and .sha256

set -eu

VERSION="${1:?usage: build-in-docker.sh <deno-version>}"
ARCH="$(uname -m)"
TARGET="${ARCH}-unknown-linux-musl"
NAME="deno-${VERSION}-${TARGET}"

ROOT="$(pwd)"
OUT="${ROOT}/out"
WORK="$(mktemp -d)"

# clang-libclang: bindgen, used by libsqlite3-sys and others.
apk add --no-cache build-base clang clang-libclang lld cmake perl python3 \
    protobuf-dev linux-headers patch curl file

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
# The source tarball includes the git submodules, the GitHub archive
# does not.
curl -sSfL "https://github.com/denoland/deno/releases/download/v${VERSION}/deno_src.tar.gz" |
    tar xzf -
cd deno

# musl fixes, from Alpine's deno package (aports, community/deno).
# A patch that no longer applies fails the build: update it from aports.
for p in "$ROOT"/deno/linux/musl/patches/*.patch; do
    echo "Applying $(basename "$p")"
    patch -p1 --forward < "$p"
done

# Installs the toolchain pinned in deno's rust-toolchain.toml.
rustup toolchain install --profile minimal
rustup target add "$TARGET"

flock -u 9
exec 9>&-

# musl's malloc is slow, especially with many threads, and deno does not
# set a global allocator. Use mimalloc instead. `cargo add` only adds
# new packages to Cargo.lock, so --locked below still works.
MIMALLOC_VERSION=0.1.52
cargo add --package deno "mimalloc@=${MIMALLOC_VERSION}"
cat >> cli/main.rs <<'EOF'

#[global_allocator]
static GLOBAL: mimalloc::MiMalloc = mimalloc::MiMalloc;
EOF
if ! grep -q mimalloc cli/Cargo.toml; then
    echo "error: could not add mimalloc to deno" >&2
    exit 1
fi

# Host and target are the same musl triple, and Rust links musl binaries
# statically by default, build scripts too. Several build scripts run
# bindgen, which loads libclang.so with dlopen, and a static binary
# cannot do that. Link host code (build scripts, proc macros) dynamically
# instead. Cargo passes --target only when it compiles for the target, so
# a rustc wrapper can tell the two apart.
cat > "$WORK/rustc-wrapper" <<'EOF'
#!/bin/sh
rustc="$1"; shift
case " $* " in
    *" --target "*) exec "$rustc" "$@" ;;
    *" --crate-name "*) exec "$rustc" "$@" -C target-feature=-crt-static ;;
    *) exec "$rustc" "$@" ;;
esac
EOF
chmod +x "$WORK/rustc-wrapper"
export RUSTC_WRAPPER="$WORK/rustc-wrapper"

# The v8 crate downloads a prebuilt static V8 library for the target
# (librusty_v8_*_<target>.a.gz), and rusty_v8 publishes musl ones.
# No debug info, to save time and disk space.
export CARGO_PROFILE_RELEASE_DEBUG=0
export CARGO_PROFILE_RELEASE_SPLIT_DEBUGINFO=off
# C and C++ code in libffi, libdbus and V8 calls compiler helpers from
# libgcc (__clear_cache, and __aarch64_ldadd4_sync etc. on aarch64), and
# Rust does not link libgcc into static musl binaries. Link arguments go
# at the end of the link line, after the libraries that need them.
RUSTFLAGS="-C target-feature=+crt-static -C link-arg=-lgcc" \
    cargo build --release --locked -p deno --bin deno --target "$TARGET"

BIN="target/${TARGET}/release/deno"
strip "$BIN"
ls -l "$BIN"

# Checks: static, runs, reports the right version.
file "$BIN"
if ! file "$BIN" | grep -Eq 'static(ally|-pie) linked'; then
    echo "error: deno binary is not statically linked" >&2
    exit 1
fi
if ! grep -aq mimalloc "$BIN"; then
    echo "error: deno binary does not contain mimalloc" >&2
    exit 1
fi
export DENO_NO_UPDATE_CHECK=1
"$BIN" --version
if ! "$BIN" --version | head -n 1 | grep -q "^deno ${VERSION} "; then
    echo "error: deno --version does not report ${VERSION}" >&2
    exit 1
fi
"$BIN" eval 'const x: number = 6 * 7; console.log(x)' | grep -qx 42
# quarto loads an optional plugin with Deno.dlopen and falls back to WASM
# if that throws. A static binary cannot load libraries, so dlopen must
# throw, and not crash.
"$BIN" eval --unstable-ffi '
  try {
    Deno.dlopen("/nonexistent/libplugin.so", {});
    console.log("loaded");
  } catch (e) {
    console.log("failed: " + e.message);
  }' | tee "$WORK/dlopen.txt"
grep -q '^failed: ' "$WORK/dlopen.txt"

# Same layout as air and other tools here: <name>/deno, plus the license.
mkdir -p "$OUT" "$WORK/pkg/$NAME"
cp "$BIN" "$WORK/pkg/$NAME/deno"
cp LICENSE.md "$WORK/pkg/$NAME/"
cd "$WORK/pkg"
tar czf "$OUT/${NAME}.tar.gz" "$NAME"
cd "$OUT"
sha256sum "${NAME}.tar.gz" > "${NAME}.tar.gz.sha256"
cat "${NAME}.tar.gz.sha256"

# Metadata for the release index. Not uploaded as a release asset.
mkdir -p "$OUT/meta"
cat > "$OUT/meta/${NAME}.tar.gz.json" <<EOF
{
  "tool": "deno",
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
