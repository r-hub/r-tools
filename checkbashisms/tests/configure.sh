#! /bin/sh
# Like an autoconf configure script: no bashisms, with the usual
# re-exec boilerplate, so the -f code path runs.
if test "x$CONFIG_SHELL" = x; then
  CONFIG_SHELL=/bin/sh
  export CONFIG_SHELL
  exec $CONFIG_SHELL "$0" ${1+"$@"}
fi
case $1 in
  --help) echo "usage: configure" ;;
esac
