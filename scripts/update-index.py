#!/usr/bin/env python3
"""Add a published release to index/<tool>.json and push the change to main.

Usage: scripts/update-index.py <tool> <version> [out-dir]

  out-dir  Build output, with the meta/ folder that the build scripts
           write, one JSON file per asset. Default: out.

First checks that every asset in meta/*.json is published in the
<tool>-<version> release, with the right sha256. Then adds the assets to
the index, commits and pushes to main. If main moved in the meantime, it
starts again from the new main, so there is never a conflict to resolve.

Assets of the same version and platform (os, variant, arch) are replaced,
other assets and versions are kept.

The work happens in a temporary git worktree, so your checkout and any
changes in it are not touched. The repository is $GITHUB_REPOSITORY, or
the one gh finds for the current directory.
"""

import hashlib
import json
import os
import pathlib
import re
import subprocess
import sys
import tempfile
import time
import urllib.request

ROOT = pathlib.Path(__file__).resolve().parent.parent


def git(*args, cwd, check=True):
    return subprocess.run(["git", *args], cwd=cwd, check=check)


def repo_name():
    repo = os.environ.get("GITHUB_REPOSITORY")
    if repo:
        return repo
    return subprocess.run(
        ["gh", "repo", "view", "--json", "nameWithOwner", "-q", ".nameWithOwner"],
        cwd=ROOT, check=True, capture_output=True, text=True,
    ).stdout.strip()


def read_metas(meta_dir, tool, version):
    metas = [
        json.loads(path.read_text())
        for path in sorted(meta_dir.glob("*.json"))
    ]
    if not metas:
        sys.exit(f"error: no metadata files in {meta_dir}")
    for m in metas:
        if m["tool"] != tool or m["version"] != version:
            sys.exit(
                f"error: {m['file']} is for {m['tool']} {m['version']}, "
                f"not {tool} {version}"
            )
    return metas


def download_sha256(url, tries=5):
    for attempt in range(1, tries + 1):
        try:
            digest = hashlib.sha256()
            with urllib.request.urlopen(url, timeout=60) as resp:
                while chunk := resp.read(1 << 20):
                    digest.update(chunk)
            return digest.hexdigest()
        except OSError as err:
            if attempt == tries:
                sys.exit(f"error: could not download {url}: {err}")
            time.sleep(attempt * 5)


def check_assets(metas, base_url):
    for m in metas:
        got = download_sha256(f"{base_url}/{m['file']}")
        print(f"{m['file']}: {got}")
        if got != m["sha256"]:
            sys.exit(f"error: {m['file']}: sha256 is {got}, expected {m['sha256']}")


def version_key(version):
    # Numeric parts compare as numbers, others as strings.
    return [
        (0, int(part)) if part.isdigit() else (1, part)
        for part in re.split(r"[.\-+]", version)
    ]


def platform(asset):
    return (asset["os"], asset["variant"], asset["arch"])


def update_index(index_file, tool, version, tag, metas, base_url):
    if index_file.exists():
        index = json.loads(index_file.read_text())
    else:
        index = {"tool": tool, "versions": []}

    entry = next((v for v in index["versions"] if v["version"] == version), None)
    if entry is None:
        entry = {"version": version, "tag": tag, "assets": []}
        index["versions"].append(entry)
    entry["tag"] = tag

    new_assets = [
        {
            "os": m["os"],
            "variant": m["variant"],
            "arch": m["arch"],
            "file": m["file"],
            "url": f"{base_url}/{m['file']}",
            "sha256": m["sha256"],
        }
        for m in metas
    ]
    replaced = {platform(a) for a in new_assets}
    entry["assets"] = [a for a in entry["assets"] if platform(a) not in replaced]
    entry["assets"].extend(new_assets)
    entry["assets"].sort(key=platform)

    index["versions"].sort(key=lambda v: version_key(v["version"]), reverse=True)

    index_file.parent.mkdir(exist_ok=True)
    index_file.write_text(json.dumps(index, indent=2) + "\n")
    print(f"updated {index_file.name}: {tool} {version}, {len(new_assets)} assets")


def commit_and_push(wt, tool, version, tag, metas, base_url):
    if os.environ.get("GITHUB_ACTIONS"):
        git("config", "user.name", "github-actions[bot]", cwd=wt)
        git("config", "user.email",
            "41898282+github-actions[bot]@users.noreply.github.com", cwd=wt)

    for attempt in range(1, 6):
        git("fetch", "origin", "main", cwd=wt)
        git("reset", "--hard", "origin/main", cwd=wt)
        update_index(wt / "index" / f"{tool}.json", tool, version, tag, metas, base_url)
        git("add", "index", cwd=wt)
        if git("diff", "--cached", "--quiet", cwd=wt, check=False).returncode == 0:
            print("index is already up to date")
            return
        git("commit", "-m", f"Update {tool} index: {version}", cwd=wt)
        if git("push", "origin", "HEAD:main", cwd=wt, check=False).returncode == 0:
            return
        time.sleep(attempt * 5)
    sys.exit("error: could not push index update")


def main():
    args = sys.argv[1:]
    if args and args[0] in ("-h", "--help"):
        print(__doc__.strip())
        return
    if not 2 <= len(args) <= 3:
        sys.exit(__doc__.strip())
    tool, version = args[:2]
    out = pathlib.Path(args[2] if len(args) == 3 else "out").resolve()

    tag = f"{tool}-{version}"
    base_url = f"https://github.com/{repo_name()}/releases/download/{tag}"

    metas = read_metas(out / "meta", tool, version)
    check_assets(metas, base_url)

    git("fetch", "origin", "main", cwd=ROOT)
    wt = pathlib.Path(tempfile.mkdtemp()) / "index"
    git("worktree", "add", "--detach", str(wt), "origin/main", cwd=ROOT)
    try:
        commit_and_push(wt, tool, version, tag, metas, base_url)
    finally:
        git("worktree", "remove", "--force", str(wt), cwd=ROOT, check=False)


if __name__ == "__main__":
    main()
