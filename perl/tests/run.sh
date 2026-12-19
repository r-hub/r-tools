#!/bin/sh
# Test a portable perl build. Used on Linux and on Windows (Git Bash).
#
# Usage: sh perl/tests/run.sh <version> <perl>
#
#   version  The Perl version it must report, e.g. 5.42.3.
#   perl     Path to the perl executable.

set -eu

VERSION="${1:?usage: run.sh <version> <perl>}"
PERL="${2:?usage: run.sh <version> <perl>}"

# Modules of another Perl must not get in the way.
unset PERL5LIB PERLLIB PERL5OPT

fail() {
    echo "FAIL: $*" >&2
    exit 1
}

echo "==> version"
got="$("$PERL" -e 'printf "%vd", $^V')"
echo "$got"
[ "$got" = "$VERSION" ] || fail "perl reports $got, expected $VERSION"

echo "==> @INC"
"$PERL" -e 'print "$_\n" for @INC'
# Every @INC directory must be next to this perl, not where it was built.
"$PERL" -MCwd=abs_path -MFile::Basename=dirname -e '
    my $root = abs_path(dirname(abs_path($^X)) . "/..");
    # For a directory that does not exist (an empty site_perl), check the
    # closest parent that does.
    sub existing { my $d = shift; $d = dirname($d) until -d $d; abs_path($d) }
    my @bad = grep { index(existing($_), $root) != 0 } @INC;
    if (@bad) { print STDERR "outside $root: @bad\n"; exit 1 }
' || fail "@INC is not relative to perl"

echo "==> from the PATH, in another directory"
# As plain `perl`, it must still find its modules.
bindir="$(cd "$(dirname "$PERL")" && pwd)"
(cd / && PATH="$bindir:$PATH" perl -Mstrict -MGetopt::Long -e 'print "$^X\n"') ||
    fail "perl from the PATH cannot find its modules"

echo "==> core modules"
# Pure Perl and XS modules.
"$PERL" -e '
    use strict; use warnings;
    use Getopt::Long; use File::Temp qw(tempfile); use File::Spec;
    use File::Path; use File::Find; use Cwd; use POSIX ();
    use List::Util qw(sum); use Scalar::Util; use Data::Dumper;
    use Storable qw(dclone); use Digest::SHA qw(sha256_hex);
    use Digest::MD5 qw(md5_hex); use Encode qw(encode decode);
    use Time::HiRes; use IO::Handle; use Fcntl; use Socket;
    use JSON::PP; use MIME::Base64; use Compress::Zlib;
    use Unicode::Normalize;
    sum(1, 2, 3) == 6 or die "List::Util";
    sha256_hex("abc") eq "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad" or die "Digest::SHA";
    md5_hex("abc") eq "900150983cd24fb0d6963f7d28e17f72" or die "Digest::MD5";
    decode("UTF-8", encode("UTF-8", "\x{e1}rv\x{ed}zt\x{171}r\x{151}")) eq "\x{e1}rv\x{ed}zt\x{171}r\x{151}" or die "Encode";
    dclone({a => [1]})->{a}[0] == 1 or die "Storable";
    JSON::PP->new->canonical->encode({b => 1, a => [2]}) eq q({"a":[2],"b":1}) or die "JSON::PP";
    Compress::Zlib::memGunzip(Compress::Zlib::memGzip("hello")) eq "hello" or die "Compress::Zlib";
    "\x{e9}" =~ /\p{Letter}/ or die "unicode properties";
    lc("\x{100}") eq "\x{101}" or die "lc";
    my ($fh, $file) = tempfile(UNLINK => 1);
    print $fh "hello\n"; close $fh;
    open my $in, "<", $file or die "open: $!"; my $line = <$in>; close $in;
    $line eq "hello\n" or die "temp file";
    print "OK\n";
' || fail "core modules"

echo "==> all compiled core modules"
# Every XS extension that Perl was built with must load: on Windows each
# has its own DLL, on Linux they are linked into perl.
"$PERL" -MConfig -e '
    my @ext = split " ", "$Config{static_ext} $Config{dynamic_ext}";
    my @failed;
    for my $ext (@ext) {
        next if $ext =~ m{^XS/};   # test modules, not installed
        next if $ext =~ m{^threads} && !$Config{useithreads};
        (my $mod = $ext) =~ s{/}{::}g;
        eval "require $mod; 1" or push @failed, "$mod: $@";
    }
    print STDERR @failed;
    print scalar(@ext), " compiled modules\n";
    exit(@failed ? 1 : 0);
' || fail "compiled core modules"

echo "==> script from standard input, exit status"
status=0
echo 'exit 3' | "$PERL" - || status=$?
[ "$status" = 3 ] || fail "exit status $status, expected 3"

echo "All tests passed."
