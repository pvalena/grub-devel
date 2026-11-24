#!/usr/bin/env zsh

set -xe
zsh -n "$0"

[[ "$(basename "$PWD")" == 'grub' ]] || cd grub

B="${BRANCH:-master}"
R="${REMOTE:-origin/master}"

gitc "$B"

gitb | grep -E '^\s*202' | grep -vE '\-(duplicate|skip)$' \
  | xargs -i zsh -c "echo; echo '>{}<'; gitc '{}' || exit 255; git rebase $R || { echo 'gitea: {}' >> ../fail.log; gitea; : }"

gitc "$B"
