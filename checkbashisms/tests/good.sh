#!/bin/sh
# POSIX shell, checkbashisms must not report anything.
greet() {
    printf 'hello\tworld\n'
}
if [ -n "$HOME" ]; then
    greet
fi
. ./other.sh
