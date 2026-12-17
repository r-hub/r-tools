#!/bin/sh
# Build quarto for Linux (musl). Runs inside an Alpine container, on the
# architecture being built (x86_64 or aarch64).
# Do not call this directly, use build.sh, which starts the container.
#
# Usage: sh quarto/linux/musl/build-in-docker.sh <version>
# Environment: DENO_TARBALL, DENO_SHA256, DENO_VERSION, DARTSASS_VERSION
# and TYPST_GATHER_VERSION, from build.sh.
# Output: out/quarto-<version>-linux-musl-<amd64|arm64>.tar.gz and .sha256
#
# The upstream Linux tarball has these tools in bin/tools/<arch>:
#   pandoc, typst, esbuild   static already, kept as they are
#   deno                     replaced with our static musl build
#   deno_dom/libplugin.so    removed, quarto falls back to its WASM parser
#   typst-gather             built here, static
#   dart-sass                replaced with the upstream musl build, run
#                            through a bundled musl dynamic loader

set -eu

VERSION="${1:?usage: build-in-docker.sh <quarto-version>}"
: "${DENO_TARBALL:?}" "${DENO_SHA256:?}" "${DENO_VERSION:?}"
: "${DARTSASS_VERSION:?}" "${TYPST_GATHER_VERSION:?}"
ARCH="$(uname -m)"
TARGET="${ARCH}-unknown-linux-musl"
case "$ARCH" in
    x86_64) QARCH=amd64; SASS_ARCH=x64 ;;
    aarch64) QARCH=arm64; SASS_ARCH=arm64 ;;
    *) echo "error: unsupported architecture: $ARCH" >&2; exit 1 ;;
esac
NAME="quarto-${VERSION}-linux-musl-${QARCH}"

ROOT="$(pwd)"
OUT="${ROOT}/out"
WORK="$(mktemp -d)"

# bash: the quarto launcher. openssl: typst-gather downloads packages.
apk add --no-cache build-base bash curl file pkgconf \
    openssl-dev openssl-libs-static

# ---------------------------------------------------------------------------
# Upstream quarto

cd "$WORK"
URL="https://github.com/quarto-dev/quarto-cli/releases/download/v${VERSION}"
UPSTREAM="quarto-${VERSION}-linux-${QARCH}.tar.gz"
curl -sSfLO "${URL}/${UPSTREAM}"
curl -sSfLO "${URL}/quarto-${VERSION}-checksums.txt"
grep "  ${UPSTREAM}\$" "quarto-${VERSION}-checksums.txt" > upstream.sha256
if [ ! -s upstream.sha256 ]; then
    echo "error: ${UPSTREAM} is not in quarto-${VERSION}-checksums.txt" >&2
    exit 1
fi
sha256sum -c upstream.sha256
mkdir pkg
tar xzf "$UPSTREAM" -C pkg
QUARTO="$WORK/pkg/quarto-${VERSION}"
TOOLS="$QUARTO/bin/tools/$ARCH"
if [ ! -x "$TOOLS/deno" ]; then
    echo "error: no deno in the upstream tarball, at $TOOLS" >&2
    exit 1
fi

# ---------------------------------------------------------------------------
# deno

echo "${DENO_SHA256}  ${DENO_TARBALL}" | sha256sum -c
mkdir deno
tar xzf "$DENO_TARBALL" -C deno
cp deno/*/deno "$TOOLS/deno"

# A static binary cannot load the native deno-dom plugin. Without it
# quarto uses the WASM build of deno-dom, which is in quarto.js.
rm -rf "$TOOLS/deno_dom"

# ---------------------------------------------------------------------------
# typst-gather, static, with Alpine's static OpenSSL. Its OPENSSLDIR is
# /etc/ssl, where Debian, Ubuntu and Fedora also have CA certificates.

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
# typst-gather does not pin a toolchain.
rustup toolchain install stable --profile minimal
flock -u 9
exec 9>&-

curl -sSfL "https://github.com/quarto-dev/typst-gather/archive/refs/tags/v${TYPST_GATHER_VERSION}.tar.gz" |
    tar xzf -
cd "typst-gather-${TYPST_GATHER_VERSION}"
# OpenSSL calls compiler helpers from libgcc (__aarch64_ldadd4_sync etc.
# on aarch64), and Rust does not link libgcc into static musl binaries.
OPENSSL_STATIC=1 \
RUSTFLAGS="-C target-feature=+crt-static -C link-arg=-lgcc" \
    cargo +stable build --release --locked --target "$TARGET"
BIN="target/${TARGET}/release/typst-gather"
strip "$BIN"
cp "$BIN" "$TOOLS/typst-gather"
cd "$WORK"

# ---------------------------------------------------------------------------
# dart-sass. Upstream's musl build is a dynamically linked dart runtime
# that needs only musl's libc, which is also musl's dynamic loader. Ship
# the loader and run dart through it, so it works on glibc systems, from
# any folder.

SASS="dart-sass-${DARTSASS_VERSION}-linux-${SASS_ARCH}-musl.tar.gz"
curl -sSfLO "https://github.com/sass/dart-sass/releases/download/${DARTSASS_VERSION}/${SASS}"
rm -rf "$TOOLS/dart-sass"
tar xzf "$SASS" -C "$TOOLS"
LOADER="ld-musl-${ARCH}.so.1"
cp "/lib/$LOADER" "$TOOLS/dart-sass/src/$LOADER"
# musl's license (MIT), from musl 1.2.6. A copy in the repository,
# because git.musl-libc.org is not always reachable.
cp "$ROOT/quarto/linux/musl/musl-COPYRIGHT" "$TOOLS/dart-sass/src/musl-COPYRIGHT"
SASS_SH="$TOOLS/dart-sass/sass"
OLD='exec "$path/src/dart" '
NEW="exec \"\$path/src/${LOADER}\" \"\$path/src/dart\" "
if [ "$(grep -cF "$OLD" "$SASS_SH")" != 1 ]; then
    echo "error: unexpected dart-sass launcher, update build-in-docker.sh:" >&2
    cat "$SASS_SH" >&2
    exit 1
fi
awk -v old="$OLD" -v new="$NEW" '{
    i = index($0, old)
    if (i) $0 = substr($0, 1, i - 1) new substr($0, i + length(old))
    print
}' "$SASS_SH" > "$WORK/sass.new"
cat "$WORK/sass.new" > "$SASS_SH"
grep -F "$NEW" "$SASS_SH"

# ---------------------------------------------------------------------------
# Checks

# Every program in bin/tools is static, except dart, which runs through
# the bundled loader.
find "$TOOLS" -type f | sort | while read -r f; do
    info="$(file -b "$f")"
    case "$info" in
        ELF*) ;;
        *) continue ;;
    esac
    case "$f" in
        */dart-sass/src/dart|*/dart-sass/src/sass.snapshot|*/dart-sass/src/$LOADER)
            echo "ok (dart-sass): ${f#"$QUARTO"/}"
            continue ;;
    esac
    echo "$info" | grep -Eq 'static(ally|-pie) linked' || {
        echo "error: ${f#"$QUARTO"/} is not statically linked: $info" >&2
        exit 1
    }
    echo "ok (static): ${f#"$QUARTO"/}"
done

export DENO_NO_UPDATE_CHECK=1
"$TOOLS/deno" --version
"$TOOLS/deno" --version | head -n 1 | grep -q "^deno ${DENO_VERSION} " || {
    echo "error: deno does not report version ${DENO_VERSION}" >&2
    exit 1
}
"$TOOLS/typst-gather" --version
"$TOOLS/dart-sass/sass" --version | grep -qx "$DARTSASS_VERSION" || {
    echo "error: sass does not report version ${DARTSASS_VERSION}" >&2
    exit 1
}
echo 'a { b { color: red } }' > "$WORK/test.scss"
"$TOOLS/dart-sass/sass" "$WORK/test.scss" | grep -q 'a b'

"$QUARTO/bin/quarto" --version
if [ "$("$QUARTO/bin/quarto" --version)" != "$VERSION" ]; then
    echo "error: quarto --version does not report ${VERSION}" >&2
    exit 1
fi
# html uses deno, pandoc, sass and deno-dom; typst uses typst.
mkdir "$WORK/doc"
cd "$WORK/doc"
printf '%s\n' '---' 'title: Test' '---' '' '## Hello' '' 'Some *text*.' > test.qmd
QUARTO_LOG_LEVEL=DEBUG "$QUARTO/bin/quarto" render test.qmd --to html 2>&1 |
    tee render.log
grep -q 'Hello' test.html
grep -q 'Error loading deno-dom-native' render.log || {
    echo "warning: no deno-dom-native message in the render log" >&2
}
"$QUARTO/bin/quarto" render test.qmd --to typst
test -s test.pdf
cd "$WORK"

# ---------------------------------------------------------------------------
# Package

mkdir -p "$OUT"
cd "$WORK/pkg"
tar czf "$OUT/${NAME}.tar.gz" "quarto-${VERSION}"
cd "$OUT"
sha256sum "${NAME}.tar.gz" > "${NAME}.tar.gz.sha256"
cat "${NAME}.tar.gz.sha256"

# Metadata for the release index. Not uploaded as a release asset.
mkdir -p "$OUT/meta"
cat > "$OUT/meta/${NAME}.tar.gz.json" <<EOF
{
  "tool": "quarto",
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
