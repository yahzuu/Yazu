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
        if readers == 0 and name not in ALLOWED_UNREAD_TABLES:
            failures.append(
                'bloodlines_data.lua :: D.%s is published but no file reads it' % name)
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

    for line in failures:
        print('FAIL ' + line)
    print('sense sweep: %d published table(s), %d retreating loop(s), %d keyed table(s), '
          'over %d file(s)' % (tables, vetoes, maps, len(sources)))
    if failures:
        print('%d failure(s)' % len(failures))
        return 1
    print('clean')
    return 0


if __name__ == '__main__':
    sys.exit(main())
