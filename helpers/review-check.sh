#!/usr/bin/env bash
#
# review-check.sh -- batch pre-flight for the orchestrator (HANDOVER step 2).
#
# For each queued MR it prints, without showing any branch content (safe before
# Phase 0 -- only counts and the existence probe):
#   KIND      NEW, or RE-REVIEW when reviews/prNN.md already exists
#   BRANCH    OK / MISSING (rtb rev prNN; a missing branch is an operator problem --
#             leave that MR out of the batch and flag it)
#   (base = SRC_grub_REF from .rtbrc, default origin/master; shown as origin/master below)
#   COMMITS   rtb log --ref origin/master..prNN (one line per commit)
#   2DOT/3DOT diff line counts origin/master..prNN vs origin/master...prNN
#   NOTE      NOT-REBASED when the two-dot and three-dot diffs differ at all (content
#             compared in memory, never printed): on a
#             branch rebased onto origin/master they are identical, otherwise the
#             two-dot diff also reverts master's newer changes (pr218: 39,344 vs 245;
#             pr343: 3,267 vs 1,376, missed by an older "far larger" heuristic).
#             Review the merge-base diff and add the one-line note (FACTS
#             "Un-rebased branch check")
#
# Usage:
#   helpers/review-check.sh                 # MRs from data/new.txt
#   helpers/review-check.sh 343 pr344 ...   # MR numbers or prNN ids
#
# Exit status: 0 if every branch exists, 1 if any is missing, 2 on usage error.

set -u

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
RTB="$REPO_ROOT/helpers/rtb"
# base = the grub source ref from the calling repo's .rtbrc (origin/master here; security/master in a
# checkout that reaches this script through a helpers/ symlink, e.g. vuln-embargo)
BASE=$(sed -n 's/^SRC_grub_REF=//p' "$REPO_ROOT/.rtbrc" 2>/dev/null); BASE=${BASE:-origin/master}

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
    d2=$("$RTB" diff --ref "$BASE..$b" 2>/dev/null)
    d3=$("$RTB" diff --ref "$BASE...$b" 2>/dev/null)
    two=$(printf '%s' "$d2" | grep -c '')
    three=$(printf '%s' "$d3" | grep -c '')
    note=""
    [ "$c" -eq 0 ] && note="NO-COMMITS"
    # rebased => identical; any difference = not rebased on current master
    [ "$d2" != "$d3" ] && note="NOT-REBASED"
  else
    br=MISSING; c=-; two=-; three=-; note="leave out of batch, flag to operator"; rc=1
  fi
  printf '%-7s %-10s %-8s %-8s %-8s %-8s %s\n' "$b" "$kind" "$br" "$c" "$two" "$three" "$note"
done
exit "$rc"
