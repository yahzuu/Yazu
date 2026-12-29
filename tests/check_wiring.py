#!/usr/bin/env python3
"""Every control the hub draws should do something.

The dodge table taught this one: BLD_Enabled was declared, drawn, saved and
loaded, and the engine read it faithfully -- and the feature still did
nothing, because the table it drove started empty.  That particular fault
needed a human to see.  The three below do not:

  * a toggle or slider nothing ever reads
  * a dropdown with no values and no code that fills them
  * a function published on State that nothing calls

None of them is proof a feature works.  Each is proof one does not.
"""
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
SOURCES = sorted(
    list((ROOT / 'features').glob('*.lua'))
    + list((ROOT / 'ui').glob('*.lua'))
    + list((ROOT / 'ui' / 'widgets').glob('*.lua'))
    + [ROOT / 'main.lua']
)

DECLARE = re.compile(
    r":Add(Toggle|Slider|Dropdown|Input|ColorPicker|KeyPicker)\(\s*'([A-Za-z0-9_]+)'")
PUBLISH = re.compile(r"\bState\.([A-Za-z0-9_]+)\s*=")
DROPDOWN_VALUES = re.compile(r"Values\s*=")

# A control whose only job is to be saved into the config, or that another
# hub's page reads, is not dead.  Named here with the reason, because an
# exemption without one becomes a place to hide things.
ALLOWED_UNREAD = {
    # Written by the config and read back by the library itself, never by us.
    'MenuKeybind': 'the library opens the window with it',
}

# Published for a sibling feature file, or for rin at the console, where the
# caller is a string lookup this script cannot follow.
ALLOWED_UNCALLED = {
    'BloodlinesData': 'the data table itself, read by name across files',
}

# Published so rin can call it from the executor console, or so a trigger
# file can reach it.  There is no caller in the source by design: the caller
# is a person at a prompt.  Each one is a button on a card as well, so none
# of these is the only way in.
CONSOLE_HANDLES = {
    'YazuReload': 'Yazu/run_reload.txt and the console',
    'YazuSaveWorld': 'Yazu/run_save_world.txt and the Dumper card',
    'YazuSelfCheck': 'the Home card button and the console',
    'BloodlinesFeatureCheck': 'Yazu/run_feature_check.txt',
    'BloodlinesChakraSit': 'the Teleport card button calls chakraRest, which calls this',
    'BloodlinesChakraRestNow': 'the Rest Now button and the console',
    'BloodlinesReleasePosture': 'the console, to stand the character up by hand',
    'BloodlinesPostureHeld': 'the console and the Reports page',
    'BloodlinesRiskyIds': 'read by name when the risky gate names what it covers',
}

# A Pure block a test file keeps its own copy of.  The copy is checked
# against the source below, so the export line is the anchor that makes
# that check possible.
PURE_COPIES = {
    'BloodlinesCombatPure': ('features/bloodlines_combat.lua', 'tests/combat_pure_checks.luau'),
    'BloodlinesSniperPure': ('features/bloodlines_sniper.lua', 'tests/sniper_pure_checks.luau'),
}


def pure_body(text, fn):
    """The text of one Pure function, by line scan.

    A lazy regex across a file this size backtracks for minutes, which is
    how this check first got written and then timed out.  Lines are cheap.
    """
    open_line = 'function Pure.%s(' % fn
    lines = text.split('\n')
    for index, line in enumerate(lines):
        if open_line not in line:
            continue
        indent = len(line) - len(line.lstrip())
        out = [line.strip()]
        for rest in lines[index + 1:]:
            stripped = rest.strip()
            out.append(stripped)
            if stripped == 'end' and (len(rest) - len(rest.lstrip())) == indent:
                break
        joined = ' '.join(part for part in out if not part.startswith('--'))
        return re.sub(r'\s+', ' ', joined).strip()
    return None


def read_all():
    text = {}
    for path in SOURCES:
        text[path.name] = path.read_text(encoding='utf-8', errors='replace')
    return text


def main() -> int:
    text = read_all()
    whole = '\n'.join(text.values())
    problems = []

    # One pass, not one pass per control.  896 controls against 2.6 MB was
    # 4,500 scans of the whole corpus and took minutes; this takes no time
    # and answers the same question.
    # A file may alias the tables -- gpo.lua uses `local T = getgenv().Toggles`
    # and then reads T.GAPartyAccept.  Without the aliases those read as dead.
    aliases = set()
    for match in re.finditer(
            r'local\s+([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(?:getgenv\(\)\.)?(?:Toggles|Options)\b',
            whole):
        aliases.add(match.group(1))
    tables = '|'.join(sorted(['Toggles', 'Options'] + sorted(aliases), key=len, reverse=True))

    read_counts = {}
    pattern = (
        r"\b(?:%s)\.([A-Za-z0-9_]+)\b"
        r"|\b(?:%s)\[\s*'([A-Za-z0-9_]+)'\s*\]"
        r"|'([A-Za-z0-9_]+)'\s*[,})]" % (tables, tables))
    for match in re.finditer(pattern, whole):
        flag = match.group(1) or match.group(2) or match.group(3)
        read_counts[flag] = read_counts.get(flag, 0) + 1

    declared = {}
    for body in text.values():
        for match in DECLARE.finditer(body):
            flag = match.group(2)
            declared[flag] = declared.get(flag, 0) + 1

    state_counts = {}
    for match in re.finditer(
            r"\bState\.([A-Za-z0-9_]+)\b|\bState\[\s*'([A-Za-z0-9_]+)'\s*\]", whole):
        key = match.group(1) or match.group(2)
        state_counts[key] = state_counts.get(key, 0) + 1

    # ── 1. a control nothing reads ────────────────────────────────
    #
    # Three ways a control is wired, and the first one caught this script
    # out on its first run: a Callback inside the declaration IS the wiring,
    # and most of the window's own controls are built that way.  Reporting
    # 50 of those as dead would have been worse than not looking.
    for name, body in text.items():
        for match in DECLARE.finditer(body):
            kind, flag = match.group(1), match.group(2)
            if flag in ALLOWED_UNREAD:
                continue
            # (a) a Callback in its own declaration
            tail = body[match.end():match.end() + 700]
            cut = tail.find(':Add')
            if cut != -1:
                tail = tail[:cut]
            if 'Callback' in tail or 'Func' in tail:
                continue
            # SyncToggleState hands the key's state to the toggle beside it,
            # so the library is the reader.
            if 'SyncToggleState' in tail:
                continue
            # (b) read by name anywhere, including another file
            # (c) named as a string: a list the hub walks, or a helper such
            #     as on('BB_AutoLayup') and opt('MM2_Player')
            # The declaration itself matches rule (c), because it is written
            # AddToggle('Name', { ... -- so take the declarations back off.
            # Without this the check passed a toggle planted to break it.
            reads = read_counts.get(flag, 0) - declared.get(flag, 0)
            if reads <= 0:
                problems.append('%s :: %s %s is drawn but never read' % (name, kind, flag))

    set_values = set()
    for match in re.finditer(
            r"Options\.([A-Za-z0-9_]+):SetValues"
            r"|Options\[\s*'([A-Za-z0-9_]+)'\s*\]:SetValues", whole):
        set_values.add(match.group(1) or match.group(2))

    # ── 2. a dropdown with nowhere to get its values ──────────────
    for name, body in text.items():
        for match in re.finditer(r":AddDropdown\(\s*'([A-Za-z0-9_]+)'\s*,\s*\{", body):
            flag = match.group(1)
            tail = body[match.end():match.end() + 600]
            if DROPDOWN_VALUES.search(tail):
                continue
            # SpecialType = 'Player' / 'Team' is the library filling it for us.
            if re.search(r"SpecialType\s*=", tail):
                continue
            if flag not in set_values:
                problems.append(
                    '%s :: dropdown %s has no Values and nothing calls SetValues on it'
                    % (name, flag))

    # ── 3. something published on State that nothing calls ────────
    published = {}
    for name, body in text.items():
        for match in PUBLISH.finditer(body):
            published.setdefault(match.group(1), name)
    # The bench reads some of these: a Pure table is published so a test can
    # run the maths without the game, which is a caller like any other.
    bench = ''
    for extra in sorted((ROOT / 'tests').glob('*.py')) + sorted((ROOT / 'tests').glob('*.luau')):
        if extra.name == 'check_wiring.py':
            continue
        bench += extra.read_text(encoding='utf-8', errors='replace')
    for key, name in sorted(published.items()):
        if key in ALLOWED_UNCALLED or key in CONSOLE_HANDLES or key in PURE_COPIES:
            continue
        uses = state_counts.get(key, 0)
        uses += bench.count(key)
        if uses <= 1:
            problems.append('%s :: State.%s is published but nothing reads it' % (name, key))

    # ── 4. a test's copy of a Pure block that has drifted ─────────
    #
    # combat_pure_checks and sniper_pure_checks keep their own copy of the
    # Pure block so they can run the maths with no game around them.  A copy
    # proves nothing about the shipped code once it drifts, and it drifts
    # quietly, so this compares the two every run.
    for key, (source_rel, test_rel) in sorted(PURE_COPIES.items()):
        source_path, test_path = ROOT / source_rel, ROOT / test_rel
        if not source_path.exists() or not test_path.exists():
            problems.append('%s :: %s or %s is missing' % (key, source_rel, test_rel))
            continue
        source = source_path.read_text(encoding='utf-8', errors='replace')
        probe = test_path.read_text(encoding='utf-8', errors='replace')
        anchor = 'State.%s = Pure' % key
        if anchor not in source:
            problems.append('%s :: %s no longer publishes it, so the copy has no anchor'
                            % (key, source_rel))
            continue
        shipped = set(re.findall(r'function Pure\.(\w+)', source[:source.index(anchor)]))
        copied = set(re.findall(r'function Pure\.(\w+)', probe))
        missing = sorted(shipped - copied)
        extra = sorted(copied - shipped)
        if missing:
            problems.append('%s :: %s is missing Pure.%s'
                            % (key, test_rel, ', Pure.'.join(missing)))
        if extra:
            problems.append('%s :: %s tests Pure.%s, which the source does not have'
                            % (key, test_rel, ', Pure.'.join(extra)))
        for fn in sorted(shipped & copied):
            if pure_body(source, fn) != pure_body(probe, fn):
                problems.append('%s :: %s has drifted from the source in Pure.%s'
                                % (key, test_rel, fn))

    for line in problems:
        print('FAIL ' + line)
    if problems:
        print('wiring sweep: %d problem(s)' % len(problems))
        return 1
    print('wiring sweep clean (%d files)' % len(SOURCES))
    return 0


if __name__ == '__main__':
    sys.exit(main())
