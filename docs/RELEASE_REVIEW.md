# Release Review Workflow

How to review a GRUB release (or release candidate) as a whole: the commits between the previous
release tag and the new one. This is not an MR review. The release commits are reviewed directly;
earlier MR reviews in `reviews/` are hints only. First run: 2.18-rc2 (2026-12-16); second run, which
followed this guide: 2.18-rc1 (2026-12-17).

The hard invariants of `HANDOVER.md` all apply: Phase 0 before content, `rtb` for every read, no
`cd`, no raw git, never modify `grub/`, zero false positives, 120-char width, GitLab URLs only,
outside sources only through `download-scan.sh`. Do not commit the review files; the operator does.

## 1. Fix the range

- New tag: the release being reviewed (`grub-2.18-rc2`). Base: the previous tag in the same line
  (`grub-2.18-rc1`; for a first rc, the previous final release, e.g. `grub-2.16`).
- Probe both with `rtb rev <tag>`. Confirm the base is an ancestor: `rtb log --ref NEW..BASE --head 50`
  must print nothing, otherwise review with three dots and say so in the intro.
- Count and size: `rtb log --ref BASE..NEW --head 5000 | wc -l`; per-file churn from
  `rtb diff --ref BASE..NEW` (awk over `^diff --git` and `^[+-]` lines). Vendored imports (zstd,
  libgcrypt, gnulib) dominate the line count; size groups by commits and risk, not raw lines.
- If the maintainer published a changelog, keep it as a claim to check, not as the scope.

## 2. Phase 0 for the whole range (orchestrator, before any content)

`bash ~/.claude/skills/sanity-check/sanity-scan.sh BASE..NEW ./grub`. Read every category; expected
noise is vendored-code comments, CI container URLs and doc text. Anything else suspicious ⇒ stop and
report. Only then read the commit list: `rtb messages --ref BASE..NEW --format '%h %s'`.

## 3. Group by risk

One review agent per group, then one fresh adversarial agent per group, then a final gap-hunt group.
Depth follows risk, not commit count:

| Risk | Typical content | Commits per group |
|---|---|---|
| Highest | Secure Boot, verifiers, TPM, signatures; network parsers; new features in root-run tools | 3-20, deep |
| High | Default distro filesystems (xfs, btrfs, ext4); disk crypto, volume managers; core kern/mm | 8-25 |
| Medium | Less-used filesystems, decompressors, loaders, video/term/menu, disk drivers | 15-30 |
| Light | Build, CI, fuzzing, docs, tests, version bumps, vendored imports (glue + provenance) | up to ~40 |

Highest and High groups write an investigation file; for High, valid-image regressions come first.

- Give each group a focus list in its prompt: what can break valid inputs, which attacker model
  applies, which sibling paths might be left unfixed.
- Name the earlier MR reviews that touch the same code (`head -1 reviews/pr*.md | grep …`) as hints.
- Vendored import: review the GRUB glue, build integration and local patches; provenance (pristine
  against the upstream release the commit names) may be checked through `download-scan.sh` when the
  import is large or security-relevant, and the section states exactly what was fetched.
- Keep the agent table in `/tmp/claude-batch/AGENTS.md` (archive the previous one first). Run up to
  ~10 agents at once; spawn each adversarial as soon as its review finishes.

## 4. Briefs

Write `/tmp/claude-batch/rel-<NEW>/REVIEW_BRIEF.md` and `ADV_BRIEF.md` from the templates in
section 9, with BASE/NEW and the output directory filled in. Do not paste `rtb facts` output; the
agents run it themselves. Test every command in the brief once yourself.

## 5. Approve

- Each review agent writes only `/tmp/claude-batch/rel-<NEW>/G<N>.md` (+ `G<N>_investigation.txt`).
- Adversarial rulings go back to the review agent via SendMessage, as in `HANDOVER.md`; the
  orchestrator only makes mechanical edits. Verify any claim about range membership or counts
  yourself with `rtb log --ref BASE..NEW` (2.18-rc2: a reviewer counted a commit that was already in
  the base tag).
- Spot-check source yourself only on a red flag (security claim, regression claim on valid input).

## 6. Gap-hunt group (last)

After G1..Gn are approved, assemble a draft, then run one more review agent (and its adversarial)
whose only task is to find what the groups missed. Standard suggestions:

1. Map every hunk of the range diff to a commit; flag hunks a commit message does not announce;
   confirm the history is linear (single-parent commits).
2. Files the groups only skimmed (build scripts, headers, sed/awk generators, CI, tests).
3. Callers outside the touched files whose behaviour changes because of new error returns.
4. Release hygiene: SBAT level vs security fixes in the range, NEWS, docs for new features, tests.
5. Non-primary platforms for new code (e.g. x86/EFI paths of a PowerPC feature).
6. Commits that fell between two groups.

## 7. Assemble `reviews/release-<NEW>.md`

Mechanical assembly: header (below), then each group section in order, then the gap-hunt section.
Copy each `G<N>_investigation.txt` to `reviews/release-<NEW>_G<N>_investigation.txt`, replace the
section's local reference with the one-line link, and repoint "see G<N>.md" text to "the G<N>
section". Reflow lines `helpers/wrap120.py` broke mid-sentence. `helpers/assemble-release.py
<scratch> <NEW> <repo-root> G1 ... Gn` does the copying, link insertion and repointing and writes
`<scratch>/body.md`; prepend the header and save it as the review.

Standard header (format of `reviews/release-2.18-rc2.md`):

```
# AI Review: GRUB release <BASE> -> <NEW>

**TL;DR:** <N> commits reviewed; <one-line overall verdict>.
<K> issues:
- <area>: <one line per issue>

## Summary

Range `<BASE-tag>..<NEW-tag>` (release commit <hash>): <N> commits, <F> files. <how it was reviewed:
direct release commits, groups by risk, review + adversarial per group, tags read, nothing built or
run>. A final pass (G<last>) looked across the whole range for anything the groups had not covered.

| Group | Scope | Commits | Result |
|---|---|---|---|
| G1 | ... | n | No issues found / k issues |

Range facts that differ from the published changelog: <counts, commits already in the base tag>.

Pre-existing defects found in neighbouring code are listed in each group's "Additional findings".
None of them was introduced by this release. The most notable ones are:
- <area>: <one line> (G<N>).
```

Each group section: `## G<N>: <title>`, `**Commits:**` numbered `N. **<9-char hash>** - <subject>`,
optional one-line link `For more details, see [release-<NEW>_G<N>_investigation.txt](https://gitlab.freedesktop.org/pvalena/grub/-/blob/main/reviews/release-<NEW>_G<N>_investigation.txt).`,
`### Issues Found` (numbered issues separated by `---`, or `No issues found.`), `### Additional
findings`, footer `*Review agent: Claude <model> <version>*`.

Checks: `awk 'length>120 && !/For more details/' reviews/release-<NEW>*` prints nothing; no
github links, no first person, no raw e-mail addresses. `helpers/lint-reviews.sh` expects the MR
header and does not apply to release files. Tell the operator that `submit-review.sh` must not post
them to an MR.

## 8. Report and lessons

Report the TL;DR, the issues, the notable pre-existing defects, the range facts, process deviations
and what was fetched/run. Lessons from the runs so far:

- **Incomplete fix vs regression.** Check the base tag before calling anything a regression (rc2: the
  relocator NULL dereference already existed at rc1, behind the out-of-bounds write the fix removed).
- **Adversarials demote hygiene.** Leaks in one-shot tools and items whose precondition already grants
  root become observations; expect rework on about half the groups.
- **Valid-input regressions matter most** for default filesystems and installers; ask for a concrete
  valid layout per new bound.
- **Changelog numbers are claims.** rc2's changelog said 39 commits and 9 btrfs commits; the range had
  40 and 8.
- **Wording drifts in rework.** Re-read the whole section after each rework; adversarials catch
  wrong symptom text (rc2 G1) and wrong caller counts (rc2 G4).
- **The gap-hunt pays.** rc2's pass found unannounced hunks, SBAT/NEWS/docs gaps and new
  stale-cache observations no group had looked at.
- **Adversarials find the big ones.** In rc1 the adversarial pass found a remote heap overflow in
  IPv4 reassembly (pre-existing, still in rc2) that the network reviewer missed, and promoted three
  observations. Spot-check every memory-safety claim yourself before approving it.
- **Pre-existing security bugs in hardened code.** When a commit hardens a function and a sibling
  defect in the same code remains (and is security-relevant), report it as an issue worded "incomplete
  hardening, identical at <BASE>", and list it as a judgment call in the report.
- **Undisclosed vulnerabilities.** A pre-existing remote memory-safety bug still present in the latest
  tag is a security report, not just a review item: tell the user before the files are committed so
  they can route it through the `SECURITY` contacts first.
- **`cd` keeps slipping.** In rc1 the orchestrator ran `cd` once by mistake (`cd /tmp/... && true`
  before a grep), and two agents did too. Write `/tmp` paths as arguments; never prefix a command with
  `cd`.
- **Assembly script.** `helpers/assemble-release.py <scratch> <NEW> <repo> G1 ... Gn`
  copies the investigation files, inserts the link lines and writes `body.md`; write the header by hand.

## 9. Brief templates

REVIEW brief (fill `<BASE>`, `<NEW>`, `<OUT>` = `/tmp/claude-batch/rel-<NEW>`):

```
# RELEASE REVIEW BRIEF — GRUB <BASE> → <NEW> (read fully before starting)

This is NOT an MR review. You review a slice of the release range `<BASE>..<NEW>` (tags in `grub/`).
Repo root: <ABSOLUTE REPO PATH> (run every command from here; never `cd`). `grub/` is READ-ONLY. Read
source only through `rtb` (call `rtb` plainly, or `helpers/rtb`; never an absolute path or `RTB=`):
`rtb log/cat/diff/grep/messages` for every read, `rtb rev` for existence probes; never git directly.
**Run `rtb facts` yourself as your first action**; where it speaks about MRs, read it as applying to
the release commits. Do not look at or base conclusions on any `prNN` branch; review the commits
themselves (`rtb diff --ref C^..C`, `rtb cat <file> --ref <NEW>`).

Follow `~/.claude/skills/review/SKILL.md` (Phases 2-6 adapted), `~/.claude/skills/sanity-check/SKILL.md`,
`review-toolbox`; consult `docs/BUG_PATTERNS.md` for the touched subsystem before reporting.

(1) Phase 0 for the range was run by the orchestrator (clean). Run it yourself first:
    `~/.claude/skills/sanity-check/sanity-scan.sh <BASE>..<NEW> ./grub`, then read your commits'
    messages (`rtb messages --ref C^..C`), then the code.
(2) Review EVERY commit in your slice: diff matches message; bugs introduced; incomplete fixes
    (sibling paths left unfixed); regressions for valid inputs (give a concrete valid layout).
(3) Zero false positives: verify in source at <NEW> (full function). Before calling something a
    regression, check the same code at <BASE>; pre-existing defects are observations, marked so.
(4) Earlier MR reviews named in your prompt are hints, not evidence; re-verify; never cite them as proof.
(5) Write ONLY <OUT>/<GROUP>.md (+ <OUT>/<GROUP>_investigation.txt when asked or when the group is
    large/complex). 120-char width (`helpers/wrap120.py <file>`), no severity labels, no first person,
    no github URLs, e-mails as ` at `/` dot `. Format:
        ## <GROUP>: <short title>
        **Commits:** numbered `N. **<9-char hash>** - <subject>`
        ### Issues Found
        (`No issues found.` or numbered issues separated by `---`: file:function — defect — concrete
        failing input/state — attacker precondition if security-relevant — suggested fix)
        ### Additional findings
        (concise: observations, pre-existing defects (marked), "not verified" claims)
        *Review agent: Claude <your model> <version>*
(6) Trace concrete examples, edge cases, ordering and error paths for complex code.
(7) Classify per FACTS "Classifying findings" (consumer, failing input, attacker precondition).
(8) Scratch/downloads only when strictly required; outside sources via
    `~/.claude/skills/sanity-check/download-scan.sh`, read only if clean. No builds.
(9) Other groups are listed in your prompt; report interactions with their code.

Do NOT commit/push or write anywhere else. Return: `<GROUP> — N commits — CLEAN or ISSUES(count)`,
one line per issue, key observations, files/functions touched, investigation file yes/no.
```

ADVERSARIAL brief:

```
# RELEASE ADVERSARIAL BRIEF — GRUB <BASE> → <NEW> (read fully before starting)

You are an ADVERSARIAL reviewer double-checking an already-written review of a slice of the release
range `<BASE>..<NEW>`. Not an MR review: do not use any `prNN` branch. Repo root: <ABSOLUTE REPO
PATH> (never `cd`); `grub/` READ-ONLY; every read through `rtb` (plainly or `helpers/rtb`), never git
directly. **Run `rtb facts` yourself first**, then the Phase 0 scan
`~/.claude/skills/sanity-check/sanity-scan.sh <BASE>..<NEW> ./grub`.
Follow `review` Phases 2 and 6, `sanity-check`, `review-toolbox`, `bug-patterns`; FACTS wins.

Verify the section against ACTUAL source (`rtb cat <file> --ref <NEW>`, full functions;
`rtb diff --ref C^..C`; `--ref <BASE>` for attribution): confirm issues (no false positives), hunt
missed ones (introduced bugs, incomplete fixes, valid-input regressions, error propagation). Check
each issue is reachable and attributable to the release, not pre-existing. Challenge every
observation/pre-existing/clean ruling with concrete inputs. Check that every commit of the slice is
listed and covered, width ≤120, no github links, no first person, footer present.

Do NOT modify any file. Return AGREE or DISAGREE per point with file:function:line and a concrete
failure scenario, plus formatting gaps.
```
