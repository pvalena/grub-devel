#!/usr/bin/env bash
#
# review-check.sh -- batch pre-flight for the orchestrator (HANDOVER step 2).
#
# For each queued MR it prints, without showing any branch content (safe before
# Phase 0 -- only counts and the existence probe):
#   KIND      NEW, or RE-REVIEW when reviews/prNN.md already exists
#   BRANCH    OK / MISSING (rtb rev prNN; a missing branch is an operator problem --
#             leave that MR out of the batch and flag it)
#   COMMITS   rtb log --ref origin/master..prNN (one line per commit)
#   2DOT/3DOT diff line counts origin/master..prNN vs origin/master...prNN
#   NOTE      NOT-REBASED when the two-dot diff dwarfs the three-dot one (pr218:
#             39,344 vs 245): review the merge-base diff and add the one-line note
#             (FACTS "Un-rebased branch check")
#
# Usage:
#   helpers/review-check.sh                 # MRs from data/new.txt
#   helpers/review-check.sh 343 pr344 ...   # MR numbers or prNN ids
#
# Exit status: 0 if every branch exists, 1 if any is missing, 2 on usage error.

set -u

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
RTB="$REPO_ROOT/helpers/rtb"
BASE=origin/master

nums=()
if [ $# -gt 0 ]; then
  for a in "$@"; do a="${a%.md}"; a="${a#pr}"; [[ $a =~ ^[0-9]+$ ]] && nums+=("$a"); done
elif [ -s "$REPO_ROOT/data/new.txt" ]; then
  while read -r n; do [[ $n =~ ^[0-9]+$ ]] && nums+=("$n"); done < "$REPO_ROOT/data/new.txt"
fi
if [ ${#nums[@]} -eq 0 ]; then
  echo "usage: $0 [<MR number|prNN> ...]   (default: data/new.txt, which is empty or missing)" >&2
  exit 2
fi

rc=0
printf '%-7s %-10s %-8s %-8s %-8s %-8s %s\n' MR KIND BRANCH COMMITS 2DOT 3DOT NOTE
for n in "${nums[@]}"; do
  b="pr$n"
  kind=NEW; [ -f "$REPO_ROOT/reviews/$b.md" ] && kind=RE-REVIEW
  if "$RTB" rev "$b" >/dev/null 2>&1; then
    br=OK
    c=$("$RTB" log --ref "$BASE..$b" --head 1000 2>/dev/null | wc -l)
    two=$("$RTB" diff --ref "$BASE..$b" 2>/dev/null | wc -l)
    three=$("$RTB" diff --ref "$BASE...$b" 2>/dev/null | wc -l)
    note=""
    [ "$c" -eq 0 ] && note="NO-COMMITS"
    # far larger two-dot diff = branch not rebased on current master
    [ "$two" -gt $((3 * three + 500)) ] && note="NOT-REBASED"
  else
    br=MISSING; c=-; two=-; three=-; note="leave out of batch, flag to operator"; rc=1
  fi
  printf '%-7s %-10s %-8s %-8s %-8s %-8s %s\n' "$b" "$kind" "$br" "$c" "$two" "$three" "$note"
done
exit "$rc"
