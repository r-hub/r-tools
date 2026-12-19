#!/usr/bin/env python3
"""Find the Strawberry Perl portable zip for a Perl version.

Usage: perl/windows/strawberry/find-release.py <perl-version | latest>

Prints one line, tab separated: Perl version, Strawberry version, download
URL, sha256 (from GitHub's digest of the release asset). For a Perl version
with more than one Strawberry build (5.42.3.1, 5.42.3.2, ...), the last one.
"latest" is the newest Perl version that Strawberry has a build for.

Uses $GH_TOKEN or $GITHUB_TOKEN if set, for the GitHub API rate limit.
"""

import json
import os
import re
import sys
import urllib.request

API = "https://api.github.com/repos/StrawberryPerl/Perl-Dist-Strawberry/releases?per_page=100"
ZIP = re.compile(r"^strawberry-perl-(\d+\.\d+\.\d+)\.(\d+)-64bit-portable\.zip$")


def releases():
    req = urllib.request.Request(API, headers={"Accept": "application/vnd.github+json"})
    token = os.environ.get("GH_TOKEN") or os.environ.get("GITHUB_TOKEN")
    if token:
        req.add_header("Authorization", f"Bearer {token}")
    with urllib.request.urlopen(req, timeout=60) as resp:
        return json.load(resp)


def key(perl, build):
    return [int(x) for x in perl.split(".")] + [int(build)]


def main():
    if len(sys.argv) != 2:
        sys.exit(__doc__.strip().splitlines()[2])
    wanted = sys.argv[1]
    found = []
    for rel in releases():
        if rel.get("draft") or rel.get("prerelease"):
            continue
        for asset in rel["assets"]:
            m = ZIP.match(asset["name"])
            if not m:
                continue
            perl, build = m.groups()
            if wanted != "latest" and perl != wanted:
                continue
            found.append((key(perl, build), perl, f"{perl}.{build}",
                          asset["browser_download_url"], asset.get("digest") or ""))
    if not found:
        sys.exit(f"error: no Strawberry Perl portable zip for Perl {wanted}")
    _, perl, strawberry, url, digest = max(found)
    # Older releases, before GitHub computed digests, have none.
    if not digest.startswith("sha256:"):
        sys.exit(f"error: no sha256 digest for Strawberry Perl {strawberry}")
    print(f"{perl}\t{strawberry}\t{url}\t{digest[len('sha256:'):]}")


if __name__ == "__main__":
    main()
