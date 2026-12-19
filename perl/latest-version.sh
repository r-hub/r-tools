#!/bin/sh
# Print the default Perl version to build: the newest one that Strawberry
# Perl has a Windows build for, so that every perl release has both Linux
# and Windows builds.
#
# Usage: sh perl/latest-version.sh

set -eu

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
python3 "$ROOT/perl/windows/strawberry/find-release.py" latest | cut -f1
