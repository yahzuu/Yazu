#!/usr/bin/env python3
"""Guard on how much text the Bloodlines UI puts on screen.

rin could not find the auto farm in a hub with 379 controls and 2,588 words
of tooltip. The names and the text were cut down; this stops them growing
back, because the next person adding a toggle will not remember the rule.

Limits, taken from what Zero Hub actually does:
  * a control label is at most LABEL_MAX words, with no brackets
  * a tooltip is at most TIP_MAX words

A long explanation is not lost when it will not fit -- it goes in a comment
above the control, which is where provenance belongs anyway.
"""
import re, sys, pathlib, glob

LABEL_MAX = 6
TIP_MAX = 22

root = pathlib.Path(__file__).resolve().parent.parent
LABEL = re.compile(r"Text\s*=\s*'((?:[^'\\]|\\.)*)'")
TIP = re.compile(r"Tooltip\s*=\s*'((?:[^'\\]|\\.)*)'")

bad = []
labels = tips = tipwords = 0

for path in sorted(glob.glob(str(root / 'features' / 'bloodlines*.lua'))):
    name = pathlib.Path(path).name
    for n, line in enumerate(pathlib.Path(path).read_text().split('\n'), 1):
        for m in LABEL.finditer(line):
            labels += 1
            words = len(m.group(1).split())
            if words > LABEL_MAX:
                bad.append('%s:%d  label is %d words: %s' % (name, n, words, m.group(1)))
        for m in TIP.finditer(line):
            tips += 1
            words = len(m.group(1).split())
            tipwords += words
            if words > TIP_MAX:
                bad.append('%s:%d  tooltip is %d words: %s'
                           % (name, n, words, m.group(1)[:60] + '...'))

print('labels   %d, none over %d words' % (labels, LABEL_MAX))
print('tooltips %d, %d words, average %.1f, none over %d'
      % (tips, tipwords, tipwords / max(tips, 1), TIP_MAX))

if bad:
    print('\n%d over the limit:' % len(bad))
    for line in bad:
        print('  ' + line)
    sys.exit(1)

print('text sweep clean')
