#!/usr/bin/env zsh

set -e

zsh -n "$0"

N='../data/new.txt'

[[ "$(basename "$PWD")" == 'grub' ]] || cd grub

B="${BRANCH:-master}"
R="${REMOTE:-origin/master}"
O="$(cut -d'/' -f1 <<< "$R")"

N="$(cat "$N" 2>/dev/null)"

[[ -n "$N" ]]
[[ -n "$O" ]]

git checkout ${B}
git pull

for mr in `echo $N`; do

    echo ">> $mr"

    git checkout "pr${mr}" || \
        git fetch "$O" "refs/merge-requests/$mr/head:pr$mr"

    git checkout "pr${mr}"

    gits

    echo
done

git checkout ${B}
