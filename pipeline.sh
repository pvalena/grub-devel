#!/usr/bin/env zsh
#
#       (specify in alphabetical order; can't be joined)
#
#   -c      Continue from AI-breakpoint; expect everything is prepared
#   -l      Run in a loop
#   -n      Dry run (doesn't execute anything)
#   -s      Skip confirmations for non-essential steps
#   -v      Verbosity
#   -w      Wait before next loop iteration (default: 1h)
#

set -e
zsh -n "$0"


## FUNC
con () {
    [[ "$1" == '-s' && -n "$SKI" ]] || {

        [[ "$1" == '-s' ]] && shift ||:

        local s

        [[ -n "$1" ]] && s="$1" || s='Continue'

        read -q "?--> $s (y/N)? " || exit 2
    }

    echo ; echo
}

run () {
    local m
    m="$@"
    echo "> ${m}"

    m="${PRE}${DEBUG}$m"

    zsh -n -c "$m"

    [[ -z "$DRY" ]] && zsh -c "$m"
    echo

    con -s
}

# Get numbers of reviews (inlined) from the staged files in reviews/
reviews () {
    git diff --stat HEAD -- reviews/*.md \
        | cut '-d ' -f2 \
        | grep ^reviews/ \
        | cut -d'/' -f2 |cut -d'.' -f1 \
        | grep ^pr | cut -c3- \
        | xargs -ri echo -n "{} "

    echo
}

remote () {
    (
        set -e
        cd grub
        git checkout -q "$BRANCH" &>/dev/null
        git rev-parse --abbrev-ref '@{u}'
    )

    return $?
}


## OPTS
[[ "${1}" == '-b' ]] && { B="${2}"; shift 2||:; } || B=
[[ "${1}" == '-c' ]] && { CON="${1}"; shift||:; } || CON=
[[ "${1}" == '-d' ]] && { D="${1}"; set -x; shift||:; } || DEBUG=
[[ "${1}" == '-d' ]] && { DEBUG="echo "; shift||:; } || DEBUG=
[[ "${1}" == '-l' ]] && { LOP="${1}"; shift||:; } || LOP=
[[ "${1}" == '-n' ]] && { DRY="${1}"; shift||:; } || DRY=
[[ "${1}" == '-s' ]] && { SKI="${1}"; shift||:; } || SKI=
[[ "${1}" == '-v' || -n "${DRY}${D}" ]] && { V='set -x; '; } || V=
[[ "${1}" == '-v' ]] && { shift||:; }
[[ "${1}" == '-w' ]] && { W="$2"; shift 2||:; } || W=

[[ -z "${1}" ]]

# Defaults
[[ -n "${V}" ]] && { PRE="${V}"; V="-v"; } || PRE=
[[ -n "${W}" ]] || W='1h'

## INIT
cd "$(dirname "$0")"
# the variable is used as suffix in gitlab-lib.sh
[[ -n "${B}" && "$B" != 'master' ]] && {
    export BRANCH="$B"
    export REMOTE="$(remote)"

    PRE="${PRE}export BRANCH='${BRANCH}'; export REMOTE='${REMOTE}'; "
}
# sanity/consistency checks
[[ -r .rtbrc ]] && {
    [[ "${REMOTE:-origin/master}" \
    == "$(grep '^SRC_grub_REF=' .rtbrc | cut -d'=' -f2-)" ]]
}
[[ -n "$BRANCH" ]] && {
    [[ -n "$REMOTE" ]]
}

H='helpers/'
[[ -d "${H}" ]]


## MAIN
F=y
while :; do

    [[ -z "$F" ]] && {

        # Default path
        [[ -z "$LOP" ]] && break

        run "sleep $W"

        con 'Again'
    }
    F=

    [[ -z "${CON}" ]] && {

        run "${H}watch-label.sh"

        # Fails on no new MRs
        run "${H}mr-status-new.sh" || continue

        # If it doesn't fail
        [[ -r data/new.txt ]] || continue

        run "${H}checkout-new.sh"

        run "${H}rebase-new.sh"

        run "${H}view-new.sh"

        echo -e "\n>>> TODO: Run some Magic AI review here (e.g.: 'claude ...')\n" >&2

        ## WIP ##
        [[ -z "$LOP" ]] || [[ "$W" != '0' ]] || {

            echo "!!! NYI !!!" >&2
            exit 3
        }

    } || CON=

    con "Is the AI review done"
    run "./submit-review.sh ${D} -n ${V}"

    con "Really submit the reviews"
    run "./submit-review.sh ${D} ${V}"


    # Let's handle git as well

    run "git add reviews/*.(md|txt)"
    run "git add data/*.txt"

    R="$(reviews)"
    [[ -n "$R" && "$R" != ' ' ]]
    run "git commit -m 'Add review(s): $R'"

    git show --stat -p
    con "Push the reviews to git"
    run "git push"
    run "${H}cleanup-new.sh"

    run "cd grub && git checkout main && ./sync.sh"
    ( cd grub && git show --stat -p )
    con "Push the reviews to git (gitlab)"
    run "cd grub && git push && git checkout master"
done

echo '=> DONE'
