#!/usr/bin/env python3
"""Mechanical assembly of release-review group sections (docs/RELEASE_REVIEW.md section 7).

usage: assemble_release.py <scratch-dir> <release-name> <repo-root> <groups...>
Writes <scratch>/body.md and copies investigation files to <repo>/reviews/.
"""
import os
import re
import sys

scratch, rel, repo = sys.argv[1:4]
groups = sys.argv[4:]
URL = "https://gitlab.freedesktop.org/pvalena/grub/-/blob/main/reviews/"
out = []
for g in groups:
    sec = open(os.path.join(scratch, f"{g}.md")).read().rstrip("\n") + "\n"
    inv = os.path.join(scratch, f"{g}_investigation.txt")
    if os.path.exists(inv):
        name = f"release-{rel}_{g}_investigation.txt"
        txt = open(inv).read()
        txt = re.sub(rf"\b{g}\.md\b", f"the {g} section", txt)
        for other in range(1, 30):
            txt = re.sub(rf"\bG{other}\.md\b", f"the G{other} section", txt)
        open(os.path.join(repo, "reviews", name), "w").write(txt)
        link = f"For more details, see [{name}]({URL}{name})."
        sec = re.sub(rf"`?{g}_investigation\.txt`?", "the investigation file (linked above)", sec)
        if "For more details" not in sec:
            sec = sec.replace("\n### Issues Found", f"\n{link}\n\n### Issues Found", 1)
    out.append(sec)
open(os.path.join(scratch, "body.md"), "w").write("\n".join(out))
print("ok", len(out), "sections")
