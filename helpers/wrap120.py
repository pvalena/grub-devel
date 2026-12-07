#!/usr/bin/env python3
"""wrap120.py -- split over-long lines of review artifacts / docs to the width limit.

Use it when helpers/lint-reviews.sh (or check_format.sh) reports lines over 120 chars:

    helpers/wrap120.py -n reviews/prNN.md reviews/prNN_reasoning.txt   # dry run: show diff
    helpers/wrap120.py reviews/prNN.md reviews/prNN_reasoning.txt      # rewrite in place

Only lines longer than the limit are touched; each is split at spaces into several lines,
nothing is joined, so the diff stays minimal. Continuation lines keep the line's indentation
plus its list/quote marker width ("- ", "* ", "12. ", "> " is repeated). Left alone: fenced code
blocks, indented code (4+ spaces after a blank line in .md), tables, headings, and the
"For more details, see [..](URL)" line (exempt from the width rule). A single word longer than
the limit (e.g. a URL) is kept whole and reported.

Exit status: 0 = every remaining line fits, 1 = something could not be wrapped, 2 = usage error.
"""
import argparse
import difflib
import re
import sys
import textwrap

MARKER = re.compile(r'^(\s*)((?:[-*+]|\d+[.)])\s+|>\s?)?')


def wrap_line(line, width):
    m = MARKER.match(line)
    indent, marker = m.group(1), m.group(2) or ''
    first = indent + marker
    if marker.startswith('>'):
        rest = indent + marker            # blockquote: repeat the marker
    else:
        rest = indent + ' ' * len(marker)  # list item / plain: hang under the text
    body = line[len(first):]
    out = textwrap.wrap(body, width=width, initial_indent=first, subsequent_indent=rest,
                        break_long_words=False, break_on_hyphens=False)
    return out or [line]


def process(text, path, width):
    lines = text.split('\n')
    out, bad = [], []
    fence = False
    md = path.endswith('.md')
    prev_blank = True
    for no, line in enumerate(lines, 1):
        stripped = line.strip()
        if stripped.startswith('```') or stripped.startswith('~~~'):
            fence = not fence
        skip = (fence or stripped.startswith('```') or stripped.startswith('|')
                or stripped.startswith('#') or line.startswith('For more details')
                or (md and prev_blank and line.startswith('    ')))
        if len(line) > width and not skip:
            new = wrap_line(line, width)
            out.extend(new)
            if any(len(x) > width for x in new):
                bad.append(no)
        else:
            out.append(line)
            if len(line) > width and not line.startswith('For more details'):
                bad.append(no)
        prev_blank = not stripped
    return '\n'.join(out), bad


def main():
    ap = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    ap.add_argument('files', nargs='+')
    ap.add_argument('-n', '--dry-run', action='store_true', help='print a diff, change nothing')
    ap.add_argument('-w', '--width', type=int, default=120)
    a = ap.parse_args()
    rc = 0
    for path in a.files:
        try:
            with open(path, encoding='utf-8') as f:
                old = f.read()
        except OSError as e:
            print(f'wrap120: {e}', file=sys.stderr)
            return 2
        new, bad = process(old, path, a.width)
        if new != old:
            if a.dry_run:
                sys.stdout.writelines(difflib.unified_diff(
                    old.splitlines(True), new.splitlines(True), path, path + ' (wrapped)'))
            else:
                with open(path, 'w', encoding='utf-8') as f:
                    f.write(new)
                print(f'{path}: wrapped')
        for no in bad:
            print(f'{path}: input line {no} still over {a.width} chars (code/table/heading or one long word) '
                  '-- fix by hand', file=sys.stderr)
            rc = 1
    return rc


if __name__ == '__main__':
    sys.exit(main())
