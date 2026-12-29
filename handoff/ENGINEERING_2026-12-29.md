# Bloodlines hub — engineering handoff, 2026-12-29

Written by the bench thread that did the live work on rin's client today.
This is a supplement to `HANDOFF.md` (2026-12-28), not a replacement: that
file covers the shape of the project, this one covers what was learned
against the running game and what is still unproven.

Everything here is either measured on rin's client (and says which build
measured it) or read out of the decompile (and gives the line). Nothing is
inferred and presented as fact. Where something is a guess it is marked.

---

## 0. READ THIS BEFORE YOU COPY ANYTHING ANYWHERE

Some of the files in this bench carry rin's account identifiers and a live
API key. They are deliberately **not** in the git repo and must not go into
one, or into a paste, a gist or a Discord message:

| path | what is in it |
|---|---|
| `data/sessions/2026-12-28_hyuga_session.md` | Roblox account id, player name, a Discord id, a jobId, Zero Hub `X-Hub-Key` |
| `data/sessions/2026-12-28_attack_tables.md` | account identifiers, Zero Hub endpoint keys |
| `data/zerohub_workspace/**` | account ids in filenames and contents, `seen_players.json`, `webhook_session_*.json`, `whitelist.txt` |
| `data/world/world_save_*.json`, `game_icons.*` | paths contain the player name in every entry |

The Discord webhook baked into the repo is rin's own and he put it there
knowingly. Treat it as his to change, not yours.

Tables **derived** from these dumps with names and ids stripped are fine to
commit, and several already are (`features/bloodlines_data.lua` holds the
icon table, the staff ids, the boss reward spots).

---

## 1. How to reach the running game

The hub is loaded in Wave 1.6.6_RC6_2, **running as administrator**, which
matters more than it sounds: its window cannot be captured or clicked by any
automation, so you cannot press its Execute button. Everything below works
around that.

### The trigger protocol

The hub polls a folder for files and acts on them. Write a trigger file,
wait ~11s for the network mount to settle, then copy it to the device at
`C:\Users\<user>\AppData\Local\Wave\Workspace\Yazu\`.

| trigger | what it does | how long |
|---|---|---|
| `run_reload.txt` | re-fetches `main.lua` from raw and reloads the hub | ~70s to settle |
| `run_feature_check.txt` | the whole self-check sweep, writes `feature_check.txt` | ~9 minutes |
| `run_icon_show.txt` | draws named items with their icons, on screen and in the drop list | seconds |
| `run_open_page.txt` | opens a named page of the hub | seconds |
| `run_icon_dump.txt` | dumps the live GUI icon tree | seconds |
| `run_unload.txt` | unloads the hub | seconds |
| `run_hop.txt` | hops server | ~30s |

Reports come back in the same folder and are read by staging them off the
device.

**Three rules learned the hard way:**

1. A trigger may name the build it wants: `check <timestamp> want=d39`. A run
   that is not that build leaves the file alone instead of eating it.
2. `want=` only separates runs **while they are different builds**. Several
   hub instances can be alive in the VM at once. So each run also claims the
   triggers by writing its id to `Yazu/hub_owner.txt` on load, last writer
   wins, and only the holder answers. The report header names the run.
3. Always `curl raw.githubusercontent.com` and confirm the new `DRIVE_BUILD`
   is being served **before** writing `run_reload.txt`. The CDN cache lagged
   by several minutes at least once today, and a reload then silently gives
   you the previous build. Always read the build stamp on line 1 of
   `feature_check.txt`.

### Seeing the screen

Roblox Player itself *can* be captured and is the way to show someone a
result. The hub's panel is a Roblox canvas, so background clicks and scrolls
are refused — that is why `run_open_page.txt` exists, and why the icon proof
draws its own corner panel rather than relying on anyone scrolling to a card.

---

## 2. The bench, and how to not fool yourself with it

```
cp features/*.lua /mnt/project-files/Yazu_BL/features/ \
  && cp ui/*.lua /mnt/project-files/Yazu_BL/ui/ \
  && cp ui/widgets/*.lua /mnt/project-files/Yazu_BL/ui/widgets/ \
  && cp main.lua /mnt/project-files/Yazu_BL/ && sleep 11
```

**The build scripts read the bench mirror, not the repo.** Skip that copy and
you get a false green. The `sleep 11` is not superstition: it is a network
mount and a shorter wait reads the old file.

Then:

```
for f in $(git ls-files '*.lua'); do /tmp/luaubin/luau-compile --binary "$f" >/dev/null || echo "FAIL $f"; done
for s in check_cards check_text check_wiring check_sense check_rail; do python3 -I tests/$s.py; done
cp tests/*.luau /tmp/blh/ ; python3 -I tests/build.py ; python3 -I tests/build_ui.py
for r in /tmp/blh/run*.luau; do /tmp/luaubin/luau "$r" >/dev/null || echo "FAIL $r"; done
```

- **Check exit codes, not the last stdout line.** A suite printed a cheerful
  final line while failing for a full day because the sweep read the output
  instead of `$?`.
- `tests/build.py` does **not** regenerate `run_ui.luau`; `build_ui.py` does.
- `luau-compile --binary` writes bytecode to stdout. Redirect it.
- `features/bloodlines.lua` sits **on Luau's 200-local-register ceiling at
  chunk scope**. Adding a file-level local throws
  `CompileError: Out of local registers ... exceeded limit 200`. Put the
  local inside a function, or a field on the existing `rt` table. This has
  bitten twice.

### What the python sweeps are for

They are not linters, they are traps for fault classes that have actually
happened here:

- `check_wiring` — a `State.X` published that nothing reads. Caught a dead
  publisher inside the very diff that added it.
- `check_sense` — a table published and never read; a counter read and never
  written; a Multi dropdown read as a set. Each was a real bug first.
- `check_cards`, `check_text`, `check_rail` — UI density, label length, page
  structure.

**The allow-lists are dangerous.** `StaffIds` was allow-listed with the
reason "read through `D.isStaff`" — and `D.isStaff` had no callers either, so
the check that existed to catch the missing staff watch was the thing hiding
it for a day. `check_sense` now *proves* the hop instead of accepting a
written reason. Keep it that way: if you add an allow-list entry, the reason
must be a fact about the code that you verified, not a restatement of the
name.

---

## 3. Game facts, confirmed

Line numbers are into the decompile (`/tmp/bl_source.txt`, 18,207,404 bytes,
1,399 scripts). Rebuild it with the dumper if you need it.

| fact | where |
|---|---|
| Bloodlines PlaceId `10266164381`, lobby `5571328985` | — |
| Pickups are a **click**, not a remote: `ItemDetector` ClickDetector, MaxActivationDistance 12 | L7607 |
| Hotbar path: `PlayerGui.ClientGui.Mainframe.Loadout.Slot<N>` | L440935 |
| **Bag** path: `Loadout.Inventory.InventoryScroll.Frame.InvSlot<N>` | L440935-6, L444268 |
| Stack size is `ItemNumber.Number.Text` as `"xN"`; game reads `tonumber(Text:sub(2))` | L455581 |
| `LoadInventory` repopulates bag slots **only when the bag is opened** | L444261 |
| `UpdateItems(inv, loadout)` **replaces** `v.Inventory` with a fresh table | L446934 |
| Life force HUD: `Loadout.HUD.LifeForce.Value` | L440946 |
| Shop entries carry `Price` and `PriceType` | L458662-90 |
| `PriceType == "Ryo"` is read **only** for `EventCollectionShopItems` | L458667 |
| Boss floor parts fire `DataEvent:FireServer("activate<Boss>")`, each with an `Activated` StringValue one-shot gate | L457745-92 |
| `SpawnNPC(name, pos, …)` always takes its position from the caller | L454086-113 |
| `MaxDistanceFromSpawn = 450` on Barbarit, Samurai, Lavarossa — a leash radius, **not** a location | — |
| Barbarit has a second spawn path, `Barbarit Summoning`, 55 chakra, 180s cooldown, spawns at the caster | — |

**There is no boss position table in the client.** A subagent read all 18 MB:
292 `Vector3.new` literals, every one relative or a size. Do not go looking
for it again.

### Boss floor parts, measured on rin's client

| part | measured | build |
|---|---|---|
| `MandaFloor` | 1531.7, -538.5, 679.8 | d26 |
| `BarbaritFloor` | -1033.1, 257.3, -1629.0 | d28 |
| `LavarossaFloor` | -558.7, -316.5, -192.5 | d28 |
| `SamuraiFloor` | **not measured** | — |
| `LavaSnakeFloor` | **not measured** | — |

Readings persist in `Yazu/boss_floors.txt` and accumulate across runs, because
Roblox streams in only what is near him and one run can never see all five.

The two missing ones do **not** need rin to walk anywhere. His Zero Hub dump
(`data/zerohub_workspace/room_spots.json`) has a reward spot per boss, and
against the three floors above the matching spot is 47.8, 58.5 and 215.2
studs away with Y inside three studs. The check travels to the spot and reads
the floor there. Those spots are in `D.BossRewardSpots`, and the spot is
**never** reported as the boss's position.

### Confirmed working on rin's client

- The bank round trip: `insertToBank` then `removeFromBank`, verified d26 and
  repeatedly since. `insertToBank` answers `false` on refusal, which is a
  refusal (bank full / not held), not a failure.
- The boss farm: finisher called, grip fired, the game confirmed it, the
  target left the world, counted as a kill (d19, d21).
- The harvest: objects clicked and verified gone from the world (d22-d33).
- Sitting at a chakra point grants a force field (d17, measured before/after).
- Staff detection by friends and by server followers (d17).
- The idle shelter engages on *stillness*, not on toggles (d18).

---

## 4. The fault list

Twenty-six found and fixed. The first thirteen are in `FINDINGS_2026-12-28.md`.
Fourteen onward are today's:

14. The idle shelter stood down for any farm toggle, so it never engaged
    overnight. Now judged by movement (`STILL_STUDS = 8`).
15. The boss farm looked like it never killed anything — resolved into 16, 17.
16. The grip block's settings lookup covered two of four homes.
17. `dropSession.bosses` was published, webhooked, reported, and **never
    written**. Every run said 0 kills whatever happened.
18. The session item tally lived behind the Discord feed toggle. Counting an
    item is not a notification feature.
19. The tally read `_G.v.Inventory`, which is empty on this build.
20. `weaponNames`, `loadoutItems` and `clickInventorySlot` read that same
    empty table — **the farm had never equipped a weapon**.
21. GPO `chosenSkills` indexed the ticked array by name; only one skill was
    ever cast.
22. GPO Auto Stats sent integer indexes where the remote wants stat names.
23. The feature check's boss-filter readout said "any boss" however many were
    ticked.
24. The item tally counted **slots**, not stack sizes.
25. It read the hotbar and never the bag.
26. The new cards were drawing on the **Boss Farm** page: both files asked for
    `Tabs.blItems`, which does not exist, and fell through a fallback chain
    onto `Tabs.blFarm`. A fallback chain hides a misspelling by working.

### The one that cost him the slot

Worth its own section, because it is the most expensive thing that happened
and the shape of it will recur.

On 2026-12-29 rin's character slot wiped. Life force went under 20 against a
floor of 25 with the guard switched on. Three things stacked:

1. `openGates()` in the driver set `BL_AutoSafety` (the low-health retreat)
   to **false for the whole run**, because retreat refuses every other mover
   and the travel checks need to move him. Then the run farmed bosses for 120
   seconds with it off.
2. He held no restoring fruit, so the guard's eat-at-the-floor path had
   nothing to work with.
3. The guard's hold stopped the farm **swinging** and did nothing else. It did
   not put the retreat back, drop the farm toggles or move him. He stood in
   front of a boss and died until the life force was gone.

The gate was also read once before the farms and never again during them.

Fixed: the retreat goes back up before any farming, life force is re-read
every five seconds mid-run and ends the watch at the floor, and at the floor
the farm toggles go down, the retreat goes up and he is sheltered. **The test
for this is written but parked**, in `tests/lifeguard_checks.luau`, because
`run.luau`'s harness does not load `bloodlines_guard.lua`. It needs a
`tests/build_lifeguard.py` in the shape of `build_watch.py`. rin asked for
that card last; it is the first thing to pick up.

---

## 5. The item tally: the long one, and where it actually stands

This took eight builds and is the best worked example of the ground-truth
discipline in this project, so it is written out in full.

Symptom: harvests landed, objects verified gone, and the session tally stayed
at zero.

1. d22 — the tally sat behind `BL_DropFeed`. Moved out. Still zero.
2. d25 — it read `_G.v.Inventory`, empty on this build. Fell back to the
   Loadout GUI. Read 8 items. Still zero gained.
3. d29 — the GUI read counted slots, not stacks, so picking up something he
   already held moved nothing. Read the stack label the way the game does.
   Now 147 units across 9 names. Still zero gained.
4. d30 — a barren detector, measuring which objects grant nothing, flagged
   **Candy Cane**, which is real. That was the tell.
5. d31 — the bag is a child of the hotbar, two frames down. Added. Still 147.
6. d32 — read the bag correctly: 10 names, 148 units, `Candy Cane x136`. Then
   harvested two Candy Canes, both verified gone, and it stayed x136.
   **`LoadInventory` only repopulates on open.** The GUI is a photograph.
7. d33 — found the real client state table on the heap by shape (`getgc`).
8. d34 — **asked the bank**: deposit a known item, watch the count. The server
   confirmed the deposit and the count did not move. So the heap hit was the
   server's data *payload*, not the module's `v`: both carry `Inventory` and
   `Loadout`, and L442458 does `v.Inventory = Value.Inventory` with the
   payload. A payload is written once.
9. The shape test now also requires `InventorySlotCount` or `SelectedSlot`,
   which the state table carries (L441111-2) and a payload does not.

**Status: unproven.** The tightened search has not been run against the live
client. The experiment to run is the one that settled it last time — deposit
a known item and watch the unit count move and come back. It is already in
the feature check under `== Bank, a real deposit ==` and prints `THE READER
IS LIVE` or `THE READER IS NOT LIVE` outright.

Every harvest conclusion from d29 onward is void until that passes, the
Training Bells included. The barren detector is disarmed by its own gate
(`rt.sawAnyGain`) and will not judge anything until the reader has been seen
to notice a real gain. Leave that gate alone.

---

## 6. Still open

| item | why it is not done |
|---|---|
| Prove the inventory reader is live | needs one run; see §5 |
| Prove a purchase | **no event shop prices anything in Ryo on this build.** All five read on d31: Event collection 83 items, Halloween 44, Xmas 35, Wipe 24, Valentine 12, every one priced, none in Ryo. The client has the branch, no current stock uses it. His Ryo has no target in these shops; look at village merchants next |
| Prove a sale | `State.BloodlinesSellRun` finds the merchant by its `Village` attribute; no run has had him standing at one |
| Prove the drop scanner end to end | six runs found nothing in the world. The server itself answers "says none" for both fruits and trinkets. Hop servers until one has drops out |
| `SamuraiFloor`, `LavaSnakeFloor` | see §3 — the travel is written, just not run |
| Stale hub runs | several instances alive in the VM. The owner claim makes the newest answer, but the old ones still hold Heartbeat loops. Clearing them needs rin to close the game or re-execute, which cannot be done from here because Wave runs as administrator |
| `tests/build_lifeguard.py` | see §4 |
| `BL_SmoothFollow` default | rin was offered the choice and has not answered |
| Three YouTube links | rin sent them earlier; they could not be read from here |

Low priority, no live consequence: the autoload gate in `main.lua:609-632` is
inert because `Config:apply` calls lower-case `setValue`, not the Compat
wrapper's `SetValue` — the real protection is the ignore list; `main.lua:676`
has a condition whose arms both yield `AUTO_CONFIG`; `Config:runAutoload` has
no caller in shipped code; a comment at `bloodlines.lua:10124` documents a
`SaveManager:LoadAutoloadConfig()` call that does not exist.

**`main.lua` and `ui/` belong to a sibling thread** doing the page status
strip. Coordinate before touching them.

---

## 7. Conventions worth keeping

- Three tiers, never promoted by wish: **confirmed** (measured or read from
  the decompile, with the line), **derived** (computed from something
  confirmed, and says so), **unknown** (shipped behind a gate that compiles
  and a runtime check that disables exactly one feature).
- Every build-dependent value carries a provenance comment naming where it
  came from and when.
- A diagnostic that throws while describing the screen is worse than one that
  prints `nil`. `tostring` everything in a report.
- When a reading disagrees with another reading, **both are usually true and
  you are looking at two different things**. That was the stale hub run, and
  it was the payload versus the state table. Find the second thing before
  changing code.
- Do not hard-code a list you cannot keep current. Measure it, and publish
  what was measured so a wrong measurement is visible.
