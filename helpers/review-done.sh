#!/usr/bin/env bash
#
# review-done.sh -- final "batch is done" check for the orchestrator (HANDOVER step 5).
#
# Prints one summary line per review (issue count, commit-list length, companion
# files), then runs helpers/lint-reviews.sh on the same ids (width, github links,
# e-mail addresses, header, companions, house structure). Replaces the ad-hoc
# for-loop sweep over data/new.txt.
#
# Usage:
#   helpers/review-done.sh                  # ids from data/new.txt
#   helpers/review-done.sh 343 pr344 ...    # MR numbers or prNN ids
#
# Exit status: the linter's (0 = PASS, 1 = FAIL), 2 on usage error.

set -u

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
REVIEWS="$REPO_ROOT/reviews"

ids=()
if [ $# -gt 0 ]; then
  for a in "$@"; do a="${a%.md}"; [[ $a =~ ^[0-9]+$ ]] && a="pr$a"; ids+=("$a"); done
elif [ -s "$REPO_ROOT/data/new.txt" ]; then
  while read -r n; do [[ $n =~ ^[0-9]+$ ]] && ids+=("pr$n"); done < "$REPO_ROOT/data/new.txt"
fi
if [ ${#ids[@]} -eq 0 ]; then
  echo "usage: $0 [<MR number|prNN> ...]   (default: data/new.txt, which is empty or missing)" >&2
  exit 2
fi

printf '%-14s %-8s %-8s %-6s %s\n' REVIEW ISSUES COMMITS FILES VERDICT
for id in "${ids[@]}"; do
  md="$REVIEWS/$id.md"
  if [ ! -f "$md" ]; then
    printf '%-14s %s\n' "$id" "MISSING reviews/$id.md"
    continue
  fi
  # every '### ' heading under '## Issues Found' (both '### Issue N:' and '### N.' styles)
  issues=$(awk '/^## Issues Found/{p=1; next} /^## /{p=0} p && /^### /' "$md" | wc -l)
  commits=$(awk '/^\*\*Commits:\*\*/{p=1; next} /^## /{p=0} p && /^[0-9]+\. /' "$md" | wc -l)
  files=""
  [ -f "$REVIEWS/${id}_reasoning.txt" ] && files+="R"
  [ -f "$REVIEWS/${id}_investigation.txt" ] && files+="I"
  if grep -qiE '^[[:space:]]*No issues found\.?[[:space:]]*$' "$md"; then
    verdict=CLEAN
    [ "$issues" -gt 0 ] && verdict="CLEAN?? ($issues issue headings)"
  else
    verdict="ISSUES($issues)"
  fi
  printf '%-14s %-8s %-8s %-6s %s\n' "$id" "$issues" "$commits" "${files:--}" "$verdict"
done
echo

"$REPO_ROOT/helpers/lint-reviews.sh" "${ids[@]}"
