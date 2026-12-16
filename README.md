# r-tools

Build scripts for tools that [rig](https://github.com/r-lib/rig) installs,
for platforms where upstream does not ship builds. The builds are
self-contained and relocatable, and run on GitHub Actions.

## Tools

| Tool | Platform           | Architectures     |
|------|--------------------|-------------------|
| air  | Linux, static musl | x86_64, aarch64   |

The air builds use mimalloc instead of musl's malloc, which is slow. With
mimalloc, air on musl is about as fast as the upstream glibc build.
