#!/usr/bin/env python3
"""The rail has to make sense before anyone opens it.

Five faults, each of which has actually happened here:

  * two pages with the same name -- there were two called Misc, and the
    mark table quietly kept only the second one's icon
  * a page with no group, which puts a loose row above the headings
  * a page with no mark, so it falls back to a bare dot while its
    neighbours have icons
  * a group holding one page, which spends a row saying nothing
  * a group holding so many pages the heading stops helping

None of these stops the hub loading, which is why none of them was caught.
"""
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
MAIN = ROOT / 'main.lua'
COMPAT = ROOT / 'ui' / 'Compat.lua'

MAX_PER_GROUP = 6

# A page that is deliberately alone under its own heading, with the reason.
ALLOWED_LONE = {
    'UI Settings': 'its own heading at the foot of the rail, by design',
}

ADD_TAB = re.compile(
    r"Window:AddTab\(\s*'([^']+)'\s*(?:,\s*([A-Za-z_][A-Za-z0-9_]*|'[^']*')\s*)?\)")


def main() -> int:
    main_src = MAIN.read_text(encoding='utf-8', errors='replace')
    compat_src = COMPAT.read_text(encoding='utf-8', errors='replace')
    problems = []

    # Which group each variable resolves to, for the two that main.lua sets
    # from the place id.  A nil group means a flat list, which is correct
    # for a game that has no groups at all.
    variables = {}
    for match in re.finditer(
            r"(UNIVERSAL_GROUP|TOOLS_GROUP)\s*=\s*'([^']+)'", main_src):
        variables[match.group(1)] = match.group(2)

    marks = set()
    mark_block = re.search(r'local MARK_FOR = \{(.*?)\n    \}', compat_src, re.S)
    if not mark_block:
        print('FAIL ui/Compat.lua :: MARK_FOR could not be found')
        return 1
    for match in re.finditer(r"\[?'?([A-Za-z][A-Za-z0-9 &]*?)'?\]?\s*=\s*'",
                             mark_block.group(1)):
        marks.add(match.group(1).strip())

    pages = []
    for match in ADD_TAB.finditer(main_src):
        name, group = match.group(1), match.group(2)
        if group is None:
            resolved = None
        elif group.startswith("'"):
            resolved = group.strip("'")
        else:
            resolved = variables.get(group)
        pages.append((name, resolved))

    # ── 1. a name used twice in one session ───────────────────────
    #
    # A name declared in two different place branches is fine: only one place
    # runs.  blair is declared for two place ids that way.  What is not fine
    # is two pages with one name in the rail at the same time, which is what
    # the two called Misc were.
    place_of = {}
    for match in re.finditer(r'placeId == (\d+)', main_src):
        place_of[match.start()] = match.group(1)

    def branch_at(position):
        best = None
        for start, place in place_of.items():
            if start < position and (best is None or start > best[0]):
                best = (start, place)
        return best[1] if best else 'always'

    seen = {}
    for match in ADD_TAB.finditer(main_src):
        name = match.group(1)
        seen.setdefault(name, set()).add(branch_at(match.start()))
    for name, branches in sorted(seen.items()):
        for branch in branches:
            count = sum(
                1 for m in ADD_TAB.finditer(main_src)
                if m.group(1) == name and branch_at(m.start()) == branch)
            if count > 1:
                problems.append(
                    "the name '%s' is used by %d pages in the same session" % (name, count))
                break

    # ── 2. a Bloodlines page with no group ────────────────────────
    # Every page declared while the place is Bloodlines names a group, or
    # resolves to one through a variable that Bloodlines sets.
    bl_start = main_src.find("Window:SetGameName('Bloodlines')")
    bl_end = main_src.find('Tabs.bloodlines   = Tabs.blHome')
    if bl_start == -1 or bl_end == -1:
        problems.append('main.lua :: the Bloodlines branch could not be found')
    else:
        for match in ADD_TAB.finditer(main_src[bl_start:bl_end]):
            if match.group(2) is None:
                problems.append(
                    "page '%s' is declared for Bloodlines with no group" % match.group(1))

    # ── 3. a grouped page with no mark ────────────────────────────
    #
    # A game's single tab (MM2, GPO, Volleyball) keeps the plain dot, which
    # is what every tab had before marks existed. A page inside a group sits
    # next to pages that have one, so a missing mark shows.
    for name, group in pages:
        if group is not None and name not in marks:
            problems.append("page '%s' is in group '%s' but has no entry in MARK_FOR"
                            % (name, group))

    # ── 4 and 5. group sizes ──────────────────────────────────────
    groups = {}
    for name, group in pages:
        if group is None:
            continue
        groups.setdefault(group, []).append(name)
    for group, held in sorted(groups.items()):
        if len(held) == 1 and held[0] not in ALLOWED_LONE:
            problems.append("group '%s' holds one page, %s" % (group, held[0]))
        if len(held) > MAX_PER_GROUP:
            problems.append("group '%s' holds %d pages, more than %d"
                            % (group, len(held), MAX_PER_GROUP))

    for line in problems:
        print('FAIL ' + line)
    if problems:
        print('rail sweep: %d problem(s)' % len(problems))
        return 1
    print('rail sweep clean (%d pages, %d groups)' % (len(pages), len(groups)))
    for group, held in groups.items():
        print('  %-10s %s' % (group, ' · '.join(held)))
    return 0


if __name__ == '__main__':
    sys.exit(main())
