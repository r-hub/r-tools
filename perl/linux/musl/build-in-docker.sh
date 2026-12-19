#!/bin/sh
# Build a static, relocatable Perl for Linux (musl). Runs inside an Alpine
# container, on the architecture being built (x86_64 or aarch64).
# Do not call this directly, use build.sh, which starts the container.
#
# Usage: sh perl/linux/musl/build-in-docker.sh <version>
# Output: out/perl-<version>-<arch>-unknown-linux-musl.tar.gz and .sha256

set -eu

VERSION="${1:?usage: build-in-docker.sh <perl-version>}"
ARCH="$(uname -m)"
NAME="perl-${VERSION}-${ARCH}-unknown-linux-musl"

ROOT="$(pwd)"
OUT="${ROOT}/out"
WORK="$(mktemp -d)"
PKG="$WORK/pkg/$NAME"
# Perl is built for this prefix, then moved into the package. It finds
# its modules relative to its own location (-Duserelocatableinc).
PREFIX=/opt/perl

apk add --no-cache build-base curl file

cd "$WORK"
URL="https://www.cpan.org/src/5.0/perl-${VERSION}.tar.gz"
curl -sSfLO "$URL"
curl -sSfL -o perl.sha256 "${URL}.sha256.txt"
echo "$(cat perl.sha256)  perl-${VERSION}.tar.gz" | sha256sum -c
tar xzf "perl-${VERSION}.tar.gz"
cd "perl-${VERSION}"

# -Dprocselfexe: Configure does not find /proc/self/exe in the container.
# Perl needs it to find itself, and its modules, when it runs from the
# PATH, as plain `perl`.
# -Uusedl: no dynamic loading, all core XS modules are linked into the
# perl binary, so the binary and the .pm files are all it needs.
./Configure -des \
    -Dprefix="$PREFIX" \
    -Duserelocatableinc \
    -Dd_procselfexe \
    -Dprocselfexe='"/proc/self/exe"' \
    -Uusedl \
    -Dldflags=-static \
    -Dinc_version_list=none \
    -Uusesitecustomize \
    -Dman1dir=none \
    -Dman3dir=none \
    -Dperladmin=none \
    -Dcf_email=none
make -j"$(nproc)"
if ! ./perl -Ilib -V:d_procselfexe | grep -q "define"; then
    echo "error: perl does not use /proc/self/exe" >&2
    exit 1
fi
make install DESTDIR="$WORK/install"

PERL_BIN="$WORK/install$PREFIX/bin/perl"
strip "$PERL_BIN"
file "$PERL_BIN"
if ! file "$PERL_BIN" | grep -Eq 'static(ally|-pie) linked'; then
    echo "error: perl is not statically linked" >&2
    exit 1
fi

# Only the perl binary and the core modules. Not the other scripts in
# bin/: their #! lines point to the build prefix. No documentation, no
# headers and static libraries for building extensions.
mkdir -p "$PKG/bin"
cp "$PERL_BIN" "$PKG/bin/perl"
cp -R "$WORK/install$PREFIX/lib" "$PKG/lib"
find "$PKG/lib" -type d \( -name pod -o -name CORE \) -prune -exec rm -rf {} +
find "$PKG/lib" -type f \( -name '*.pod' -o -name '*.a' -o -name '*.h' \
    -o -name '.packlist' -o -name '*.e2x' -o -name 'extralibs.*' \) -delete
find "$PKG/lib" -type d -empty -delete

mkdir -p "$PKG/licenses/perl"
cp Artistic Copying README "$PKG/licenses/perl/"
cp "$ROOT/perl/linux/musl/musl-COPYRIGHT" "$PKG/licenses/musl-COPYRIGHT"

cat > "$PKG/README.md" <<EOF
# Perl ${VERSION}

A static, relocatable Perl ${VERSION} for Linux (musl), with the core
modules. It runs from any directory: \`bin/perl\`.

- Perl: GPL-1+ or Artistic License, see \`licenses/perl/\`.
- musl: MIT, see \`licenses/musl-COPYRIGHT\`.
EOF

# Test a copy in another directory, with a space in its path.
TEST="$WORK/test dir"
mkdir -p "$TEST"
cp -R "$PKG" "$TEST/"
sh "$ROOT/perl/tests/run.sh" "$VERSION" "$TEST/$NAME/bin/perl"

mkdir -p "$OUT"
cd "$WORK/pkg"
tar czf "$OUT/${NAME}.tar.gz" "$NAME"
cd "$OUT"
sha256sum "${NAME}.tar.gz" > "${NAME}.tar.gz.sha256"
cat "${NAME}.tar.gz.sha256"
ls -l "${NAME}.tar.gz"

# Metadata for the release index. Not uploaded as a release asset.
mkdir -p "$OUT/meta"
cat > "$OUT/meta/${NAME}.tar.gz.json" <<EOT
{
  "tool": "perl",
  "version": "${VERSION}",
  "os": "linux",
  "variant": "musl",
  "arch": "${ARCH}",
  "file": "${NAME}.tar.gz",
  "sha256": "$(cut -d' ' -f1 "${NAME}.tar.gz.sha256")"
}
EOT
cat "$OUT/meta/${NAME}.tar.gz.json"

# The container runs as root. Give the output to the user who started
# the build, so they can delete it without sudo.
if [ -n "${HOST_UID:-}" ]; then
    chown -R "${HOST_UID}:${HOST_GID:-$HOST_UID}" "$OUT"
fi

rm -rf "$WORK"
