#!/usr/bin/env zsh

set -e

zsh -n "$0"

myf="$(readlink -f "$0")"
my="$(dirname "$myf")"
[[ -d "$my" ]]

L="${my}/helpers/gitlab-lib.sh"
[[ -r "$L" ]]
 . "$L"


[[ "$1" == '-d' ]] && { DEB="$1"; set -x; shift||: ; } || DEB=
[[ "$1" == '-n' ]] && { DRY="$1"; shift||: ; } || DRY=
[[ "$1" == '-v' ]] && { V="$1"; shift||: ; } || V="$DRY"

[[ -z "$1" ]]


## MAIN
[[ -r "$N" && -n "$(cat "$N")" ]] && {

    # TODO: refactor into methods

    for m in $(cat $N); do

        [[ -n "$m" ]]
        b="pr${m}"

        F="${R}${b}.md"
        [[ -r "$F" ]] || continue #fail "Review does not exist: '$F'"

        # sanity checks

            g='^# AI Review: MR !'

            G="$(head -n 1 "$F" | grep "$g")" ||:

            [[ -n "$G" ]] || fail "Wrong review [$m] header: '$(head -n 1 "$F")' (expected '$g')"

            [[ "$m" == "$(echo "$G" | cut -d'!' -f2 | cut -d' ' -f1)" ]]

            grep -qE "^${m}$" "$D" && {
                echo -e "\n\n>> Warning: skipping already done MR: ${m}"
                continue
            }

            echo -e "\n\n>>> $b: $m\n"

            C="$(cat "$F")" || fail "Failed to cat: '$F'"
            [[ -n "$C" ]] || fail "File empty: '$F'"

        [[ -n "$V" ]] && {
            echo "$C"
            echo
        }

        grep -qE "^No issues found" "$F" >&2 \
            && {
                I="${BN}"
                J="${BF}"
                :
            } || {
                I="${BF}"
                J="${BN}"
                [[ -n "$V" ]] && echo ">> Issues FOUND" >&2
            }

        [[ -n "$DRY" ]] && continue

        # submit comment

            rglab mr note create "${m}" -m "${C}"

            # set/unset labels
            rglab mr update "${m}" -u "${B},${J}" -l "${I}"

            echo "$m" >> "$D"

        # update data/new.txt file

            Z="$(read_new "^${m}$")"

            echo "$Z" > "$N"

            Z="$(read_new "^\s*$")"

            [[ -z "$Z" || "$(wc -l <<< "$Z")" -eq 0 || "${Z}" == "${m}" ]] && rm "$N"

        sleep 5
    done

    exit 0
}

# LEGACY: Let's just go through all of them
fail "LEGACY"


for F in $(ls -d "${R}"*.md); do

    [[ -r "$F" ]]

    b="$(cut -d'/' -f3 <<< "$F" | cut -d'.' -f1)"
    m="$(head -n 1 "$F" | grep '^# AI Review: MR' | cut -d'!' -f2 | cut -d' ' -f1)"

    [[ -n "$b" ]]
    [[ -n "$m" ]]

    grep -qE "^${m}$" "$D" && continue

    echo -e "\n\n>>> $b: $m\n"

#    grep -qE "^${b}|${m}$" ../data/mrs.txt

    C="$(cat "$F")"
    [[ -n "$C" ]]

    echo "$C"
    echo

    [[ -n "$DRY" ]] && continue

    rglab mr comment "${m}" -m "${C}"

    echo "$m" >> "$D"

    sleep 5
done
