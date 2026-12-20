# r-tools

Build scripts for tools that [rig](https://github.com/r-lib/rig) installs,
for platforms where upstream does not ship builds. The builds are
self-contained and relocatable, and run on GitHub Actions.

## Tools

| Tool          | Platform                           | Architectures   |
|---------------|------------------------------------|-----------------|
| air           | Linux, static musl                 | x86_64, aarch64 |
| checkbashisms | Any, script only (needs Perl)      | any             |
| deno          | Linux, static musl                 | x86_64, aarch64 |
| ghostscript   | Linux, static musl                 | x86_64, aarch64 |
| ghostscript   | macOS, only system libraries       | x86_64, aarch64 |
| ghostscript   | Windows (from upstream installer)  | x86_64          |
| perl          | Linux, static musl                 | x86_64, aarch64 |
| perl          | Windows (from Strawberry Perl)     | x86_64          |
| qpdf          | Linux, static musl                 | x86_64, aarch64 |
| quarto        | Linux, musl (needs bash and which) | x86_64, aarch64 |

* quarto needs `bash` and `which` on the system, like the upstream
quarto builds. Alpine has no bash by default (`apk add bash`), and minimal
Fedora containers have no `which` (`dnf install which`).
* checkbashisms is a Perl script from Debian's devscripts. It runs with
the first `perl` on the PATH. macOS has Perl, on Linux and Windows
without Perl use the portable perl builds.
* ghostscript is a single binary, `bin/gs`, that runs from any directory:
the init files, ICC profiles and the base 35 fonts are compiled into it.
The Linux and macOS builds are built from source, with the libraries that
come with the Ghostscript sources. The macOS builds run on macOS 11 and
later. The Windows builds repackage the upstream installer: `bin/gswin64c.exe`
(and the same program as `bin/gs.exe`) with `gsdll64.dll` and the Visual
C++ runtime DLLs it needs. Ghostscript is AGPL licensed.
* perl is Perl with the core modules only, and runs from any directory.
The Linux builds are static and built from source, the Windows builds
come from the Strawberry Perl portable edition, without its C toolchain
and extra CPAN modules. The default version is the newest one Strawberry
Perl has, so every version has both builds.
