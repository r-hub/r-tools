# r-tools

Build scripts for tools that [rig](https://github.com/r-lib/rig) installs,
for platforms where upstream does not ship builds. Builds must be
self-contained and relocatable, and run on GitHub Actions.

When adding a tool or platform, update the Tools table in README.md.

## Layout

- Each build target has its own script at `<tool>/<os>/<variant>/build.sh`,
  e.g. `air/linux/musl/build.sh`. It runs the whole build, on a developer
  machine or on GitHub Actions, starting containers as needed.
  A build that must run on the target OS itself, e.g. for macOS, runs on
  the host, without containers, e.g. `ghostscript/macos/native/build.sh`.
  A tool whose build is the same for every OS, e.g. a script, has a single
  `<tool>/build.sh` instead, e.g. `checkbashisms/build.sh`.
- Scripts write output to `out/` at the repository root, and metadata for
  each asset to `out/meta/`.
- Each tool has a workflow at `.github/workflows/<tool>.yml` that calls the
  build scripts.
- Shared release and index scripts live in `scripts/`.

## Releases

- Each version of each tool is a separate GitHub release, tagged
  `<tool>-<version>`, e.g. `air-0.13.0`.
- Asset names follow upstream naming where possible, but always include the
  version, e.g. `air-0.13.0-x86_64-unknown-linux-musl.tar.gz`.
- A `.sha256` file sits next to each asset.

## Index

`index/<tool>.json` lists all published versions of a tool, newest first,
with the download URL and sha256 of each asset. rig reads it from
`https://raw.githubusercontent.com/<owner>/<repo>/main/index/<tool>.json`,
without the GitHub API.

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
published and their sha256 matches. `scripts/update-index.py` merges
`out/meta/` into the index.

Release and index scripts also run locally, with `gh` logged in:

```sh
scripts/publish-release.sh air 0.13.0 out --notes "..."
scripts/update-index.py air 0.13.0 out
```

`update-index.py` checks the sha256 of the published assets, updates the
index, commits and pushes to `main`. It works in a temporary git worktree,
so it does not touch the checkout.

## Building locally

Needs Docker running, on Linux or macOS.

```sh
air/linux/musl/build.sh                  # latest version, host architecture
air/linux/musl/build.sh 0.13.0           # a specific version
air/linux/musl/build.sh --arch x86_64    # another architecture, emulated
air/linux/musl/build.sh --no-test        # skip tests on other distros
```

Rust toolchains and the cargo registry are cached in Docker volumes
(`r-tools-cargo-<arch>`, `r-tools-rustup-<arch>`). Remove with
`docker volume rm`.

Build a new version on GitHub Actions:

```sh
gh workflow run air.yml -f version=0.13.0
```
