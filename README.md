# r-tools

Build scripts for tools that [rig](https://github.com/r-lib/rig) installs,
for platforms where upstream does not ship builds. The builds are
self-contained and relocatable, and run on GitHub Actions.

## Tools

| Tool   | Platform                           | Architectures   |
|--------|------------------------------------|-----------------|
| air    | Linux, static musl                 | x86_64, aarch64 |
| deno   | Linux, static musl                 | x86_64, aarch64 |
| qpdf   | Linux, static musl                 | x86_64, aarch64 |
| quarto | Linux, musl (needs bash and which) | x86_64, aarch64 |

* quarto needs `bash` and `which` on the system, like the upstream
quarto builds. Alpine has no bash by default (`apk add bash`), and minimal
Fedora containers have no `which` (`dnf install which`).
