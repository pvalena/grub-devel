#!/usr/bin/env zsh

set -xe
zsh -n "$0"

[[ "$(basename "$PWD")" == 'grub' ]] || cd grub

B="${BRANCH:-master}"
R="${REMOTE:-origin/master}"

gitb | grep -vE '\-(duplicate|skip)$' \
| while read z; do

    [[ -n "$z" ]]

    giths ${R}..${z} -p ||:

  done
