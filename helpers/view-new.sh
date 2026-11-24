#!/usr/bin/env zsh

set -e

zsh -n "$0"

N='../data/new.txt'

[[ "$(basename "$PWD")" == 'grub' ]] || cd grub

N="$(cat "$N" 2>/dev/null)"
B="${BRANCH:-master}"
R="${REMOTE:-origin/master}"

[[ -n "$N" ]]

for mr in `echo $N`; do

    echo ">> $mr"

    w="${R}..pr${mr}"

    git log --stat -p "$w" ||:

    echo
done
