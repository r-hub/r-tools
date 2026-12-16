# r-tools

Build scripts for tools that [rig](https://github.com/r-lib/rig) installs,
for platforms where upstream does not ship builds. The builds are
self-contained and relocatable, and run on GitHub Actions.

## Tools

| Tool | Platform           | Architectures     |
|------|--------------------|-------------------|
| air  | Linux, static musl | x86_64, aarch64   |

## Layout

Each build target has its own script at `<tool>/<os>/<variant>/build.sh`,
e.g. `air/linux/musl/build.sh`. This script runs the whole build, on a
developer machine or on GitHub Actions, starting containers as needed.
Scripts write their output to `out/` at the repository root. Each tool has
a workflow at `.github/workflows/<tool>.yml`, which calls the build scripts.

## Releases

Each version of each tool is a separate GitHub release, tagged
`<tool>-<version>`, e.g. `air-0.13.0`.

Asset names follow upstream naming where possible, but always include the
version, even if upstream names do not, e.g.
`air-0.13.0-x86_64-unknown-linux-musl.tar.gz`. A `.sha256` file is next to
each asset.

## Index

`index/<tool>.json` lists all published versions of a tool, newest first,
with the download URL and sha256 of each asset. Tools like rig can read it
from `https://raw.githubusercontent.com/<owner>/<repo>/main/index/air.json`
without using the GitHub API.

```json
{
  "tool": "air",
  "versions": [
    {
      "version": "0.13.0",
      "tag": "air-0.13.0",
      "assets": [
        {
          "os": "linux",
          "variant": "musl",
          "arch": "x86_64",
          "file": "air-0.13.0-x86_64-unknown-linux-musl.tar.gz",
          "url": "https://github.com/<owner>/<repo>/releases/download/air-0.13.0/air-0.13.0-x86_64-unknown-linux-musl.tar.gz",
          "sha256": "..."
        }
      ]
    }
  ]
}
```

The release workflow updates the index only after the release assets are
published and their sha256 matches. Each build script writes the metadata
for its asset to `out/meta/`, and `scripts/update-index.py` merges it into
the index.

The release and index jobs call scripts that you can also run locally,
with `gh` logged in:

```sh
scripts/publish-release.sh air 0.13.0 out --notes "..."
scripts/update-index.py air 0.13.0 out
```

`update-index.py` checks the sha256 of the published assets, then updates
the index, commits and pushes to `main`. It works in a temporary git
worktree, so it does not touch your checkout.

## Building locally

You need Docker, running, on Linux or macOS.

```sh
air/linux/musl/build.sh                  # latest version, host architecture
air/linux/musl/build.sh 0.13.0           # a specific version
air/linux/musl/build.sh --arch x86_64    # another architecture, emulated
air/linux/musl/build.sh --no-test        # skip tests on other distros
```

Rust toolchains and the cargo registry are kept in Docker volumes
(`r-tools-cargo-<arch>`, `r-tools-rustup-<arch>`), so later builds are
faster. Delete them with `docker volume rm`.

To build a new version on GitHub Actions:

```sh
gh workflow run air.yml -f version=0.13.0
```
