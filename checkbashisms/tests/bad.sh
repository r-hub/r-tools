#!/bin/sh
# Bashisms that checkbashisms must report.
function greet {
    echo -e "hello\tworld"
}
if [[ -n "$HOME" ]]; then
    greet
fi
n=$RANDOM
source ./other.sh
