#!/usr/bin/env python3
"""Three faults that compile, pass every other sweep, and still mean the
feature does nothing.

The dodge shipped wired and useless because its table was empty and nothing
turned it on during a farm. Those two were caught by hand. These are the parts
of that class a script can see:

  1. a survey table published for callers that do not exist
  2. a feature that is on by default and can hold every other feature
  3. ipairs over a table that is filled by string key, which reads nothing

Three more were tried and thrown out rather than shipped:

  * a mode offered in a dropdown with no branch -- a two-value dropdown
    handles its second value in an else, so working controls read as broken
  * a field read off a row that nothing writes -- rows are built in one file
    and read in another
  * a capitalised global that nothing in the file defines. This one was
    written to catch a real fault: bloodlines_drive.lua reached for
    PlayersService.LocalPlayer in a file whose own binding is called Players,
    which compiles and then throws at the one moment the check was supposed to
    report. Four attempts could not separate a global from a member reached
    through something else, or from a name a parent scope passes in. The fault
    was caught by hand instead, and this is a note that a check for it is
    still owed.

A sweep that cries wolf is worse than no sweep; the wiring sweep taught that
the first time, when its first run accused fifty working controls.

Run from the repository root. Exit 1 on any failure.
"""

import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

# A survey kept on purpose for a caller that does not exist yet. The reason is
# the point: a bare name here would let the next dead table in behind it.
ALLOWED_UNREAD_TABLES = {
    'NpcSpots': 'village survey, 2026-12-28; the teleport page uses live workspace children instead',
    'ShopSpots': 'village survey; no shop feature exists yet',
    'Merchants': 'village survey; no shop feature exists yet',
    'HostageSpots': 'village survey; no hostage quest feature exists yet',
    'MissionBoards': 'village survey; Auto Quest reads the live Mission Boards folder, which streams',
    'ReachHeights': 'read through D.reachOk, not by name',
    'VillageCrests': 'read through D.zoneIcon, not by name; the four village crests '
                     'came off the live GUI tree and the travel icons came off '
                     'GameManager.TeleportLocations, so both back one lookup',
    # This reason was false until 2026-12-29 and hid a real fault: D.isStaff
    # existed but nothing called it either, so the allow-list excused a table
    # that genuinely reached nothing. bloodlines_guard.lua calls it now.
    'StaffIds': 'read through D.isStaff, which bloodlines_guard.lua calls',
    'ItemIcons': 'read through D.itemIcon, not by name',
    'RewardRooms': 'read through D.rewardRoomFor as well as by name',
    'BossLoot': 'read through D.lootFor as well as by name',
}

# A feature allowed to be on by default even though its retreat holds every
# other mover. Low health is the one case where stopping everything is the
# point; anything else on this list wants an argument.
DEFAULT_ON_VETOES = {
    'BL_AutoSafety': 'low health is the one reason to stop everything, and it '
                     'releases on its own once health comes back',
}


def lua_files():
    out = []
    for folder in ('features', 'ui', os.path.join('ui', 'widgets'), '.'):
        path = os.path.join(ROOT, folder)
        if not os.path.isdir(path):
            continue
        for name in sorted(os.listdir(path)):
            if name.endswith('.lua'):
                out.append(os.path.join(path, name))
    return out


def _function_body(body, name):
    """The text of `function D.<name>(` up to its matching `end` at column 0.

    Column-0 `end` is how every function in bloodlines_data.lua closes, so
    this does not need to count blocks.
    """
    start = re.search(r'^function D\.' + re.escape(name) + r'\(', body, re.M)
    if start is None:
        return ''
    rest = body[start.start():]
    stop = re.search(r'^end\b', rest[1:], re.M)
    return rest[:stop.end() + 1] if stop else rest


def check_unread_tables(sources, failures):
    """A D.<Name> = { published in bloodlines_data.lua that nothing reads.

    This is the fruit fault: 175 surveyed tree positions sat here while the
    roam that needed them read an empty table and said it knew no fruit.
    """
    data_path = os.path.join(ROOT, 'features', 'bloodlines_data.lua')
    if data_path not in sources:
        failures.append('bloodlines_data.lua is missing')
        return 0
    body = sources[data_path]
    names = re.findall(r'^D\.([A-Za-z][A-Za-z0-9_]*)\s*=\s*\{', body, re.M)
    checked = 0
    for name in names:
        checked += 1
        readers = 0
        for path, text in sources.items():
            if path == data_path:
                continue
            if re.search(r'\bBloodlinesData[^\n]{0,40}\.' + name + r'\b', text):
                readers += 1
            elif re.search(r'\b(?:Data|data|D)\.' + name + r'\b', text):
                readers += 1
        if readers == 0:
            # A table can be reached through an accessor in its own file
            # rather than by name. That is fine -- but only if the accessor
            # itself has a caller in another file. StaffIds was allow-listed
            # with exactly that excuse while D.isStaff had no callers either,
            # and the staff watch was missing for a day. So prove the hop
            # instead of asserting it.
            for accessor in re.findall(
                    r'^function D\.([A-Za-z][A-Za-z0-9_]*)\(', body, re.M):
                if not re.search(r'\bD\.' + name + r'\b',
                                 _function_body(body, accessor)):
                    continue
                for path, text in sources.items():
                    if path == data_path:
                        continue
                    if re.search(r'\.' + accessor + r'\b', text):
                        readers += 1
                        break
                if readers:
                    break
        if readers == 0 and name not in ALLOWED_UNREAD_TABLES:
            failures.append(
                'bloodlines_data.lua :: D.%s is published but no file reads it' % name)
    return checked


# A counter that is read and reported but never incremented. The reason each of
# these is allowed to have no writer has to be a fact about the code, not a
# restatement of the name: that is how the StaffIds allow-list hid the missing
# staff watch for a day.
ALLOWED_UNWRITTEN_COUNTERS = {
    # Set wholesale from a table built elsewhere in the same pass, never by
    # arithmetic, so there is no += to find.
    'itemsBy': 'assigned per key from the gained list at the pickup site',
    # Both of these are appended to through a local alias taken one line
    # earlier -- 'local recent = parry.recent' then 'recent[#recent + 1] = ...'
    # -- so the write is real and the table name is simply not on that line.
    # Checked by reading both sites, not by trusting the name.
    'recent': 'appended through the local alias at bloodlines.lua:6026',
    'trail': 'appended through the local alias at bloodlines.lua:1729',
}


def check_unwritten_counters(sources, failures):
    """A field of a session table that something reads and nothing ever writes.

    This is the dropSession.bosses fault: the boss kill tally was declared,
    published through BloodlinesSessionStats, carried into the webhook embed
    and printed by the feature check, and no line in any file ever incremented
    it. Every run reported 0 kills whatever happened in the game, including the
    run that took Frostarossa from 683 HP to 29.
    """
    checked = 0
    for path, text in sources.items():
        for table in re.findall(r'^local ([a-zA-Z][A-Za-z0-9_]*)\s*=\s*\{\s*$', text, re.M):
            block = text.split('local %s = {' % table, 1)[1]
            block = block.split('\n}', 1)[0]
            for field, _ in re.findall(
                    r'^\s{4}([a-zA-Z][A-Za-z0-9_]*)\s*=\s*(\{\}|0),', block, re.M):
                checked += 1
                if field in ALLOWED_UNWRITTEN_COUNTERS:
                    continue
                dotted = re.escape(table) + r'\.' + field
                writes = 0
                for other in sources.values():
                    # A reset at session start -- '= {}' or '= 0' -- restores
                    # the field rather than recording anything in it, so it is
                    # not a write for this purpose. That exclusion is the whole
                    # point: dropSession.bosses had exactly one assignment in
                    # the file, its reset, and counting it was what let a tally
                    # nothing ever incremented look wired.
                    for rhs in re.findall(dotted + r'\s*=\s*([^\n]*)', other):
                        if rhs.strip() not in ('{}', '0', '{},', '0,'):
                            writes += 1
                    writes += len(re.findall(dotted + r'\s*\[[^\]]+\]\s*=', other))
                reads = 0
                for other in sources.values():
                    reads += len(re.findall(dotted + r'\b', other))
                # The declaration itself is not a write, and one write is the
                # reset at session start, which restores a value rather than
                # recording anything. A field with reads and no real write is
                # the fault.
                if reads > 1 and writes == 0:
                    failures.append(
                        '%s :: %s.%s is read %d time(s) and never written'
                        % (os.path.basename(path), table, field, reads))
    return checked


# A multi dropdown's getValue returns an ARRAY of the ticked names, built by
# Dropdown.lua's _selectedList as out[#out + 1] = value. Code that indexes that
# value by name, or walks it with pairs and trusts the key, reads nothing or
# reads the index as the name. Each entry below is a reader that is allowed to
# look set-shaped, with the fact that makes it safe.
ALLOWED_SET_READS = {
    # Normalises both shapes itself before anything indexes it.
    'Pure.asFilter': 'turns either shape into a comma string',
    'asFilter': 'turns either shape into a comma string',
}


def check_multi_dropdown_reads(sources, failures):
    """A Multi dropdown whose .Value is read as a set.

    Four faults came from this one shape. A set-shaped default selected
    nothing, which silently switched off two staff-detection signals. The GPO
    skill picker indexed the array by skill name, so nothing a user ticked was
    ever cast and a fallback cast Missile Shower forever. GPO's auto-stats
    walked it with pairs and sent the integer index to the stats remote in
    place of the stat name. And the feature check's own boss-filter readout
    reported "any boss" however many were ticked.

    A reader is accepted when, inside the same function, it also tests for a
    numeric key, or hands the value to a normaliser. Anything else fails.
    """
    multi = set()
    for text in sources.values():
        for name in re.findall(
                r"Add(?:Dropdown|Combo)\(\s*'([A-Za-z_][A-Za-z0-9_]*)'[^\n]*Multi\s*=\s*true", text):
            multi.add(name)
        # Multi can also sit on the line after the flag.
        for block in re.findall(r"Add(?:Dropdown|Combo)\(\s*'([A-Za-z_][A-Za-z0-9_]*)'\s*,\s*\{(.{0,400}?)\}\)",
                                text, re.S):
            if re.search(r'Multi\s*=\s*true', block[1]):
                multi.add(block[0])
    checked = 0
    for path, text in sources.items():
        lines = text.split('\n')
        for index, line in enumerate(lines):
            hit = re.search(r'Options\.([A-Za-z_][A-Za-z0-9_]*)\.Value', line)
            if hit is None or hit.group(1) not in multi:
                continue
            checked += 1
            # The window is the twenty lines after the read, which is where any
            # walk of the value lives in this codebase.
            window = '\n'.join(lines[index:index + 20])
            if 'type(key) == \'number\'' in window or 'type(k) == \'number\'' in window:
                continue
            if any(allowed in line or allowed in window for allowed in ALLOWED_SET_READS):
                continue
            # A read that only passes the value along, or only type-checks it,
            # is not a set read.
            if not re.search(r'\bpairs\(|\[\s*(?:n|name|key|item|entry)\s*\]|\bpick\[', window):
                continue
            failures.append(
                '%s:%d :: %s is a Multi dropdown and this reads its value as a set'
                % (os.path.basename(path), index + 1, hit.group(1)))
    return checked


def check_default_on_vetoes(sources, failures):
    """Any feature that is on by default and can stop every other feature has
    to be declared here, with a reason.

    Avoid Players was on by default at 150 studs. Its retreat sets
    rt.safety.active, and placeRoot and tryMove refuse every owner but safety
    while that is up, so one passer-by parked the farm and held it there with
    the toggle still lit. A veto that wide is a decision, not a default, and a
    decision belongs in writing.

    The toggle is read through a local alias inside its own loop, so tracing
    the flag name to the retreat call misses it. The loop is the unit instead:
    every flag named inside a loop that can retreat is a flag that can hold
    everything.
    """
    path = os.path.join(ROOT, 'features', 'bloodlines.lua')
    if path not in sources:
        failures.append('bloodlines.lua is missing')
        return 0
    body = sources[path]

    if not re.search(r"rt\.safety\.active and owner ~= '[a-z]+'", body):
        failures.append(
            'bloodlines.lua :: no rt.safety.active guard found; this check has '
            'lost the thing it was watching and must be rewritten')
        return 0

    defaults = set()
    for m in re.finditer(r"AddToggle\('(BL_[A-Za-z0-9_]+)',\s*\{([^\n]*)", body):
        if 'Default = true' in m.group(2):
            defaults.add(m.group(1))

    # Each connect(...) body is its own chunk, bounded by the next connect.
    marks = [m.start() for m in re.finditer(r'\bconnect\(', body)]
    marks.append(len(body))
    checked = 0
    seen = set()
    for index in range(len(marks) - 1):
        chunk = body[marks[index]:marks[index + 1]]
        if 'retreat()' not in chunk:
            continue
        checked += 1
        for flag in sorted(set(re.findall(r'\b(BL_[A-Za-z0-9_]+)\b', chunk))):
            if flag not in defaults or flag in seen:
                continue
            seen.add(flag)
            if flag not in DEFAULT_ON_VETOES:
                failures.append(
                    'bloodlines.lua :: %s is on by default and is read in a loop '
                    'that can raise the retreat, which holds every other feature. '
                    'Declare it in DEFAULT_ON_VETOES with a reason, or turn its '
                    'default off.' % flag)
    if checked == 0:
        failures.append(
            'bloodlines.lua :: no loop that calls retreat() was found; this '
            'check has lost the thing it was watching and must be rewritten')
    return checked


def check_ipairs_over_maps(sources, failures):
    """ipairs over a table whose rows are stored by string key.

    rt.known.combat is keyed by cell and rt.fruitSpots by rounded position.
    An ipairs over either reads zero rows and raises nothing, so the loop
    around it simply never runs: the most expensive kind of mistake here,
    because it looks exactly like working code.
    """
    checked = 0
    for path, text in sources.items():
        name = os.path.basename(path)
        # Tables this file fills with a key that is not a number.
        keyed = set()
        for m in re.finditer(r'\b((?:rt|State|D)\.[A-Za-z_][A-Za-z0-9_.]*)\[\s*(?!\d)([A-Za-z_\'"])', text):
            table = m.group(1)
            if re.search(re.escape(table) + r'\[[^\]]+\]\s*=', text):
                keyed.add(table)
        for table in sorted(keyed):
            checked += 1
            if re.search(r'\bipairs\(\s*' + re.escape(table) + r'\s*\)', text):
                failures.append(
                    '%s :: ipairs(%s) reads nothing, because that table is '
                    'filled by key, not appended' % (name, table))
    return checked


def main():
    sources = {}
    for path in lua_files():
        with open(path, 'r', encoding='utf-8') as handle:
            sources[path] = handle.read()

    failures = []
    tables = check_unread_tables(sources, failures)
    vetoes = check_default_on_vetoes(sources, failures)
    maps = check_ipairs_over_maps(sources, failures)
    counters = check_unwritten_counters(sources, failures)
    multi = check_multi_dropdown_reads(sources, failures)

    for line in failures:
        print('FAIL ' + line)
    print('sense sweep: %d published table(s), %d retreating loop(s), %d keyed table(s), '
          '%d counter(s), %d multi read(s), over %d file(s)'
          % (tables, vetoes, maps, counters, multi, len(sources)))
    if failures:
        print('%d failure(s)' % len(failures))
        return 1
    print('clean')
    return 0


if __name__ == '__main__':
    sys.exit(main())
