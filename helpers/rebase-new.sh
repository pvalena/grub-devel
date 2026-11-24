#!/usr/bin/env zsh

set -xe
zsh -n "$0"

[[ "$(basename "$PWD")" == 'grub' ]] || cd grub

B="${BRANCH:-master}"
R="${REMOTE:-origin/master}"

N="$(grep -E '^[0-9]*$' ../data/new.txt)"

[[ -n "$N" ]]

git checkout "$B"

echo "$N" \
  | xargs -ri zsh -c "
        echo; echo -e '\n>>> {}'; set -x

        git checkout 'pr{}' || exit 255

        git rebase ${R} || {
            echo 'ERROR: git rebase onto ${R} failed for pr{}' >&2
            git rebase --abort
        }
    "

git checkout "$B"
