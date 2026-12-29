#!/usr/bin/env python3
"""No card may grow back into a wall of controls.

rin, on the dumper: "it looks a little messy, not gonna lie... maybe it has
too many drop downs."  It was eighteen buttons down three stacked cards, one
per service, with ReplicatedStorage listed twice.  It is one card now.

LIMIT is where a card stops being readable.  BASELINE is the cards that are
already over it, with the count they carry today.  A card in the baseline may
shrink, never grow, and a card that is not in it may not go over the limit at
all.  Collapse one and lower its number here; take one to the limit and drop
its line entirely.  The list is the work that is left, written down.
"""

import pathlib
import re
import sys

LIMIT = 14
ROOT = pathlib.Path(__file__).resolve().parent.parent

BASELINE = {
    ('bloodlines.lua', 'Advanced'): 28,
    ('bloodlines_record.lua', 'Recorder'): 19,
    ('bloodlines.lua', 'Harvest'): 26,
    ('aimbot.lua', 'Config'): 24,
    ('aimbot.lua', 'Aimbot'): 22,
    ('volleyball_legends.lua', 'Auto'): 20,
    ('bloodlines_esp.lua', 'Player Box ESP'): 20,
    ('aot.lua', 'Gear, speeds, grabs (client state)'): 18,
    ('aimbot.lua', 'Checks'): 17,
    ('bloodlines_dodge.lua', 'Boss Dodging'): 16,
    ('misc.lua', 'Misc'): 15,
    ('esp.lua', 'ESP'): 15,
}

# `local Name = ...:AddLeftGroupbox('Title')`, and the table-field form
# `name = ...:AddLeftGroupbox('Title')` a file uses when it has run out of
# local registers.
BOX = re.compile(
    r"(?:local\s+)?(\w+)\s*=\s*[^\n]*?Add(?:Left|Right)Groupbox\(\s*'([^']*)'")
ADD = re.compile(
    r"\b((?:\w+\.)?\w+):Add(Toggle|Slider|Dropdown|Input|Button|Label|Divider|ColorPicker)\b")


def counts():
    found = {}
    for path in sorted((ROOT / 'features').glob('*.lua')):
        text = path.read_text(encoding='utf-8', errors='replace')
        titles = {match.group(1): match.group(2) for match in BOX.finditer(text)}
        tally = {}
        for match in ADD.finditer(text):
            name = match.group(1)
            # `ParryBox.tune:AddToggle` is the card declared as `tune = ...`
            key = name.split('.')[-1]
            if key in titles and match.group(2) not in ('Label', 'Divider'):
                tally[key] = tally.get(key, 0) + 1
        for name, count in tally.items():
            found[(path.name, titles[name])] = count
    return found


def main() -> int:
    found = counts()
    problems = []
    for key, count in sorted(found.items(), key=lambda item: -item[1]):
        allowed = BASELINE.get(key)
        if allowed is None:
            if count > LIMIT:
                problems.append(f'{key[0]} :: {key[1]} has {count} controls, limit {LIMIT}')
        elif count > allowed:
            problems.append(f'{key[0]} :: {key[1]} grew to {count}, was {allowed}')

    shrunk = [(key, BASELINE[key], found.get(key, 0))
              for key in BASELINE if found.get(key, 0) < BASELINE[key]]
    for key, was, now in shrunk:
        print(f'  {key[0]} :: {key[1]} is down to {now} from {was} -- lower it in BASELINE')

    if problems:
        print()
        for line in problems:
            print('FAIL ' + line)
        return 1

    over = len(BASELINE)
    print(f'card sweep clean (limit {LIMIT}, {over} cards still over it and held at their count)')
    return 0


if __name__ == '__main__':
    sys.exit(main())
