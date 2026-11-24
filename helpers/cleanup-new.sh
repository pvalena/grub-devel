#!/usr/bin/env zsh

set -e

zsh -n "$0"

B="${BRANCH:-master}"

[[ "$(basename "$PWD")" == 'grub' ]] || cd grub

git checkout "$B" &>/dev/null

git branch | grep -E '^\s*pr[0-9]*$' | xargs -rn1 git branch -D
