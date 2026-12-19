# Licenses of the runtime DLLs

This Perl comes from Strawberry Perl, built with the
MinGW-w64 GCC toolchain. Besides Perl itself (see `perl/`), it may contain
these DLLs from that toolchain:

- `libgcc_s_seh-1.dll`, `libstdc++-6.dll`: GCC runtime libraries, GPL-3
  with the GCC Runtime Library Exception, which allows distributing them
  with programs under any license.
  https://www.gnu.org/licenses/gcc-exception-3.1.html
- `libwinpthread-1.dll`: the MinGW-w64 winpthreads library, MIT and BSD
  style licenses.
  https://github.com/mingw-w64/mingw-w64/blob/master/mingw-w64-libraries/winpthreads/COPYING
