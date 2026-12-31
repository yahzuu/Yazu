# Yazu hub — full handoff

Written 2026-12-29 for whoever takes the Bloodlines hub over from rin
(handle "yazu", GitHub `yahzuu`). This is the one document to read first. It
replaces nothing — `handoff/HANDOFF.md`, `handoff/FINDINGS_2026-12-28.md` and
`handoff/ENGINEERING_2026-12-29.md` are still the sources it was assembled
from, and where it is terse they are longer — but if you read only one file,
read this one.

Three tiers run through the whole document and are never promoted by wish:

- **CONFIRMED** — read out of the decompile (with the line number) or measured
  on rin's running client (with the build that measured it).
- **DERIVED** — computed from something confirmed, and says so.
- **UNKNOWN** — shipped behind a gate that compiles and a runtime check that
  disables exactly one feature. Never guessed into a constant.

Nothing in this hub has been compiled by Roblox or run in-game by anyone but
rin. Where this document says something works, it names the run that showed it.

### What this document does not cover

Said plainly so nobody goes looking:

- **The other games.** `bloxburg.lua`, `blair.lua`, `basketball.lua`, `mm2.lua`,
  the two football files, `aot.lua`, `volleyball_legends.lua` and the ~547 KB
  `gpo.lua` are in the repo and load by PlaceId, but only their place in the
  loader is documented here. The only GPO work described is faults 21 and 22.
  Nothing about them is known to be broken; nothing about them has been checked
  either.
- **The UI library internals.** `ui/` is 13 files and ~250 KB. What is here is
  the Linoria surface it exposes, the tab-name trap and the icon pipeline. How
  Aurora draws is not documented; read `ui/Window.lua` if you need it.
- **The other projects in the shared folder.** `YazuMouse` (a separate Python
  tool), `HideNSeekMorphs` (a Roblox place) and `Yazu_VBL` have nothing to do
  with this hub.
- **Anything server-side.** No client can see it, and nothing in here guesses at
  it.

---

## 0. BEFORE YOU COPY ANYTHING ANYWHERE

Some files on the bench carry rin's account identifiers and a live third-party
API key. They are deliberately **not** in git and must not go into a repo, a
paste, a gist or a Discord message.

| path | what is in it |
|---|---|
| `data/sessions/2026-12-28_hyuga_session.md` | Roblox account id, player name, a Discord id, a jobId, Zero Hub `X-Hub-Key` |
| `data/sessions/2026-12-28_attack_tables.md` | account identifiers, Zero Hub endpoint keys |
| `data/zerohub_workspace/**` | account ids in filenames and contents, `seen_players.json`, `webhook_session_*.json`, `whitelist.txt` |
| `data/world/world_save_*.json`, `game_icons.*` | the player name in every instance path |
| the recorder captures under `dumps/captures/` | player name, jobIds, full traffic |
| the spy archives under `dumps/spy/` | HTTP bodies, chunks, Zero Hub keys |

Tables **derived** from those dumps with names and ids stripped are fine to
commit, and several already are: `features/bloodlines_data.lua` holds the icon
table, the staff ids and the boss reward spots.

**The webhook, and what happened to it.** A Discord webhook URL used to be
hard-coded in `features/bloodlines.lua`, `features/bloodlines_sniper.lua` and
`features/gpo.lua`. On 2026-12-30 a scraper bot found it in the public
repository — within two days of the push — posted to the channel it pointed at
and @everyone'd rin's server. The alert named the file and the commit.

A webhook URL is a password. `raw.githubusercontent.com` serves these files to
the whole internet, which is the entire delivery mechanism of this hub, so
anything secret in them is public the moment it is pushed. The three files now
read the URL from `Yazu/webhook.txt` in the executor's own workspace, which
never leaves the machine that uses it. The sniper's box writes that file; the
drop feed reads it; GPO keeps its own `GPO_webhook.txt`. An empty file means
the feed stays off rather than posting nowhere.

**The old URL is still in git history** and in the handoff's own earlier
commits. Deleting a webhook in Discord is what actually revokes it; removing it
from history does not, and history is public anyway. Rule going in: nothing
secret goes in a file this repo serves, ever.

---

## 1. What this is, and how it runs

A multi-game Roblox executor script hub. Users run ONE loadstring:

```lua
loadstring(game:HttpGet('https://raw.githubusercontent.com/yahzuu/Yazu/main/main.lua'))()
```

`main.lua` pulls every other file from `raw.githubusercontent.com/yahzuu/Yazu/main/`.

- Repo: **`yahzuu/Yazu`**. 494 commits, 103 merged pull requests, trunk is
  `main`.
- **Nothing is live until it is on `main`.** A feature branch does nothing; the
  loadstring reads `main` only.
- The CDN caches raw files for minutes after a push, and an edge near the player
  can hold the old copy longer. `main.lua:15` appends a random query string to
  every fetch (`cacheBust`) so the hub itself always pulls what was last pushed —
  but the fetch of `main.lua` itself is the user's loadstring and is **not**
  cache-busted. Before telling anyone to reload, `curl` the raw URL and confirm
  the new build stamp is being served.
- Executors rin uses: **Wave 1.6.6_RC6_2** and **Potassium**. They expose
  `request` through `getgenv()`, not as a plain global — `rawget(getfenv(),
  'request')` wrongly reports it missing. Look every executor global up through
  `getgenv()` / `_G` inside a pcall. This was fault-fixed in PR #25 and is easy
  to reintroduce.
- Current version string: `Yazu 0.0135` (`main.lua`, `Subtitle`). The Bloodlines
  driver carries its own build stamp, `DRIVE_BUILD`, currently **d39**. Line 1
  of every `feature_check.txt` names the build that answered — read it before
  believing anything else in the file.

### The bench

`/mnt/project-files/Yazu_BL/` is a working mirror of the repo plus everything
that is not in git: dumps, captures, notes, icons, triggers, proofs. **The test
build scripts read the bench mirror, not the repo clone.** Edit in a clone, copy
to the bench, test, push. Skipping the copy gives a false green. `/mnt/project-files`
is a network mount: put a trailing slash on its paths and wait ~10 seconds after
writing before reading back.

`/mnt/project-files/Yazu_VBL/` is a separate, smaller tree (Volleyball Legends
work) and is not part of this hub.

---

## 2. File and module layout

### Repo root

```
main.lua                 the only file a user executes; loader, window, self-check
core/services.lua        cached game:GetService handles
core/state.lua           the shared State table every feature reads and writes
ui/                      Aurora, the UI library, written in this repo
ui/widgets/              list, row and panel widgets
features/                every feature file
tests/                   luau harnesses and python sweeps
data/                    committed, name-stripped reference data
assets/icons/            tab mark PNGs, written into the executor workspace at load
handoff/                 this document and its sources
```

### How a feature file is shaped

Every feature file ends with:

```lua
return function(State, Tabs, Services, Library)
    ...
    return function() --[[ disconnect everything ]] end
end
```

The outer function builds; **the function it returns is the cleanup and
`main.lua` keeps it** (`keepCleanup`, `main.lua:338`). Returning nothing from a
feature is the 2 FPS fault (§5, fault 10) — orphaned Heartbeat connections
stack on every reload.

Files that need pure-function tests put everything testable above the
`return function(State, Tabs, Services, Library)` line; `tests/build*.py` slices
the file at exactly that string to build the pure-half runner. Keep the line
byte-identical.

### Load order, from `main.lua`

Always, any game: `features/aimbot.lua`, `esp.lua`, `misc.lua`, `dumper.lua`,
`game_dumper.lua`, `universal_dumper.lua`, `spy.lua`.

Then by PlaceId. For Bloodlines (`10266164381`), in this order, and the order
matters:

| # | file | what it is |
|---|---|---|
| 1 | `bloodlines_data.lua` | world data and pure lookups. **Data only**, must load first; `bloodlines.lua` reads `State.BloodlinesData` for the fruit roam seed |
| 2 | `bloodlines.lua` | the big one, ~7,900 lines. Farms, parry, travel, harvest, config |
| 3 | `bloodlines_combat.lua` | visualizer, state HUD, hitboxes, aim, opponent book, skill reach, timings, probe |
| 4 | `bloodlines_sniper.lua` | tailed beast sniper: find, join, webhook, reward-room sweep |
| 5 | `bloodlines_record.lua` | the recorder (loaded with `safeLoadRetry`, 3 tries) |
| 6 | `bloodlines_dump.lua` | Full Dump button |
| 7 | `bloodlines_recovery.lua` | park the reward room, come back for the drops |
| 8 | `bloodlines_dodge.lua` | watch boss animations, move out of the way, come back |
| 9 | `bloodlines_guard.lua` | the life force floor and the staff watch — both of which **stop** a run |
| 10 | `bloodlines_drops.lua` | drop scanner: ask the server for fruits and trinkets, go to them |
| 11 | `bloodlines_trade.lua` | bank, selling, the five event shops |
| 12 | `bloodlines_watch.lua` | Session Watch: hookless recorder, safe beside another hub |
| 13 | `bloodlines_autoplay.lua` | Return To Lobby; presses Play in the lobby |
| 14 | `bloodlines_drive.lua` | the feature check: drives each farm from a trigger file and writes down what it did |
| 15 | `bloodlines_esp.lua` | ESP player box: brackets, edge bars, side text |

Other games: `bloxburg.lua` (185655149), `blair.lua` (6137321701, 6348640020),
`basketball.lua`, `mm2.lua`, `ragdoll_football.lua`, `ultimate_football.lua`,
`gpo.lua` + `gpo_record.lua`, `aot.lua`, `volleyball_legends.lua`. These are not
part of the Bloodlines work and only `gpo.lua` has been touched recently
(faults 21 and 22).

### Why `bloodlines_guard.lua` is a separate file

`features/bloodlines.lua` sits **on Luau's ceiling of 200 local registers at
chunk scope**. Adding a file-level local to it throws:

```
CompileError: Out of local registers when trying to allocate player: exceeded limit 200
```

Wrapping a block in a called closure does not save it. A separate feature file
is a function body with its own 200 and is the answer, not a workaround. This
has bitten twice. If you need state in `bloodlines.lua`, put it inside a
function or as a field on the existing `rt` table.

### The UI

Aurora, written from scratch in this repo under `ui/` (PR #2). `ui/Compat.lua`
puts the old Linoria surface on top of it — `AddTab`, `AddLeftTabbox`,
`AddLeftGroupbox`, `AddToggle`, `AddSlider`, `AddDropdown`, `AddInput`,
`AddLabel(text, true)` for wrapping, `AddButton({Text=, Func=})`, and the
globals `Toggles` / `Options` — so every feature file kept working unchanged
when the library was replaced and only `main.lua` moved.
`Toggle:OnChanged(fn)` fires immediately with the current value.

The rail is 8 groups over ~25 pages, modelled on Zero Hub's two-level shape
(`data/sessions/2026-12-29_rail_map.md` has the whole map, and
`2026-12-29_zerohub_structure.md` records what it was measured against).

**Tab name trap.** The Item Farm tab is `Tabs.blItemFarm`. It is not
`Tabs.blItems`, and asking for `blItems` silently falls through a fallback
chain onto `Tabs.blFarm`, which is the **Boss Farm** page. That cost a day
(fault 26). A fallback chain hides a misspelling by working.

---

## 3. The game: Bloodlines, PlaceId 10266164381

Lobby is a separate place in the same universe, `5571328985`, gameId
`1946714362`.

Builds matter. The hub was written against **placeVersion 1695**; rin's captures
from 2026-12-28 onward are **1696**. Every line number in this document is into
the 1695/1696 decompile (`bl_source.txt`, 18,207,404 bytes, 1,399 scripts) and
the four `BanMe` call sites were identical across both dumps, so the line
numbers held. They will not hold forever.

### Remotes — the whole surface

Three remotes only: `ReplicatedStorage.Events.DataEvent`, `.DataFunction` and
`.UnreliableRemoteEvent`. Everything is multiplexed by a leading action string.

**CONFIRMED signatures.** Every one of these is from the decompile with its line,
or from a live capture, and none is a guessed argument order.

| call | remote | line / evidence |
|---|---|---|
| `Block(<number>)` → true | DataFunction | live capture 2026-12-28, `["Block", 3]` from `ClientGui.LocalScript` |
| `EndBlock()` → true | DataFunction | L1927, L12706, and the same capture |
| `PickUp(<id>, 2)` | DataEvent | live capture, two samples |
| `CheckMeleeHit(nil, "NormalAttack", v.Running, 4)` | DataEvent | L7869 |
| `CheckMeleeHit("Ground", "HeavyAttack", nil, 4)` | DataEvent | L4718 |
| `openBank()` / `closeBank()` | DataEvent | L449463 / L456021 |
| `insertToBank(<item name>)` | DataFunction | L455109; **argument settled by live capture**, see below |
| `removeFromBank(<item name>)` → the whole save table | DataFunction | L459674 + live capture |
| `depositRyo(<amount>)` / `withdrawRyo(<amount>)` | DataFunction | L459725 / L459760 |
| `SellTrinket(<item>, <price>, nil, <merchant part>)` | DataFunction | decompile |
| `SellFood(<item>, <price>, nil, <merchant part>)` | DataFunction | decompile |
| `buy<Name>ShopItem(<item key>)` | DataEvent | L458492 |
| `open<Name>Shop()` | DataEvent | decompile |
| `Consumed(<item name>, 1)` | DataEvent | `bloodlines_guard.lua:185` |
| `NearbyFruitsPlease()` / `NearbyTrinketsPlease()` | DataFunction | L456085 / L456141 |
| `activate<Boss>()` | DataEvent | L457745-92 |
| `SpawnNPC(name, pos, …)` | — | L454086-113, position always from the caller |
| lobby: `SelectSlot("Slot"..N)`, `UnlockSlot()`, `Play()`, `MenuV2Teleport()`, `ServerTeleport(<name>, 3)` | both | L1891, L1986, L2240, L1767, L979 |

**`insertToBank` takes the item's NAME, not a slot index.** The decompile shows
it invoked with `Value50.SlotText.Text`, which reads like a slot number. rin's
own captured traffic settles it:

```
insertToBank("Life Up Fruit")     InvokeServer -> false
removeFromBank("Life Up Fruit")   InvokeServer -> the whole save table
withdrawRyo("200")                InvokeServer -> the whole save table
Notification("Bank is full!")     incoming
```

So `SlotText.Text` holds the name, and the capture beats the reading of the
decompile because it is the call the server actually received. A `false` answer
is the **documented refusal** (bank full, or not held), not a failure.

**The bank is gated** on `Value.InDanger == false` client-side; whether the
server also refuses with the bank closed is **UNKNOWN**, so the hub opens it
first and reports the server's answer rather than assuming.

**The sell price is computed by the client and sent.** The game does not let the
server price the item:

```
V = GameManager:getPrice(v.Selected)
V = GameManager:getModifiedPrice(V, getVillageRelationship(Value.Village,
        dialogPart:GetAttribute("Village")),
        getEconomy(dialogPart:GetAttribute("Village")), "Sell")
```

with `PriceModifiers` CONFIRMED at L3334: Own/Allied/Neutral/War against
Booming/Average/Struggling. Own booming village pays 1.2x; a village at war with
yours pays 0.5x. The hub reproduces all of it, because a price the server did not
expect is a sale the server refuses. The fourth argument is the merchant's own
part, which the game holds as `v.dialogPart` — client state the hub cannot read,
so it finds a part carrying a `Village` attribute instead. **Selling only works
standing at a merchant.** That is the game's constraint, not the hub's.

**The shops.** There is no shop called "candy" or "reanimated" anywhere in the
client. There are five, each with one open and one buy remote: `Xmas`,
`Halloween`, `Wipe`, `Valentine`, `EventCollection`. Halloween trades in Candy,
so "candy shop" is taken to mean that one. "Reanimated" is UNKNOWN — the only
Reanimated in the game is a flag on the life force bar after a revive. All five
are wired because they share one remote shape.

### The remote vocabulary seen live

34 distinct outgoing actions and 62 incoming were captured on 2026-12-28. The
loudest outgoing is `UpdateMousePosition` on the UnreliableRemoteEvent (1,309
calls); the loudest incoming is `stopAnimation` (312). The ones worth building
on, none of which the hub fully uses yet:

- `NearbyFruitsPlease` / `NearbyTrinketsPlease` — **the server will tell you
  where the drops are.** The fruit farm does not need hard-coded tree
  coordinates. The game's own client polls both about once a second.
- `getRole` / `AmITester` / `AmIModerator` — staff detection from the server
  instead of the 119-entry id list.
- `InDanger()` / `OutOfDanger()` — the game's own danger signal. A Safety page
  should hang off this, not a distance poll.
- `Stun(num)` / `EndStun()` — authoritative stun state.
- `FinishedAttack(str)` — fires with the attack's name when a swing completes.
- `UpdateData(table)` / `UpdateDataKey` / `UpdateDataKeys` / `UpdateMainDataKey`
  — live player-data pushes. A drop feed listening here is exact where polling
  totals is not.
- `deleteFruit(num)` / `deleteTrinket(num)` — fires with the id when a fruit or
  trinket is taken.
- `Notification(str)` — the game's own toast text.
- `CreateVelocity({x,y,z}, num, num, str)` — server-driven knockback.

### The parry

`GameManager` is a plain ModuleScript at `ReplicatedStorage.GameManager` and is
`require`-able. Its `Combat` and `Skills` combo steps carry
`{Animation, ActionTime, Point1, Point2, Cooldown}` across **172 moves**. That is
the authoritative parry timing: read it live and subtract measured ping, rather
than learning per-animation the way Zero Hub does (their `parry_moves.json` is a
cross-check, not a dependency).

Block timings from `GameManager.Settings` (L410443-47, this build):

```
BlockCooldown        = 0.5
BlockBreakStunTime   = 2
PerfectBlockWindow   = 0.25
PerfectBlockCooldown = 0.6
PerfectBlockStunTime = 2
```

Constraints read out of the decompiled end-block path (L2308-40): blocking
requires `v.WeaponEquipped == true` — **with no weapon held, nothing raises
guard**; the end path is gated on `Settings.Blocking == true` and
`Settings.Stunned == false`; after ending, the client waits `BlockCooldown` and
holds its own flag across that window.

Two UNKNOWNs remain. The decompiler refused the `OnKeyDown` handler in both
dumps (`error("irreducible bytecode cannot be decompiled safely")`, L12835),
which is why an earlier note said the string `"Block"` appears nowhere in the
1,381 scripts — it is inside exactly the bytecode that would not decompile. The
recorder caught the call anyway, through the namecall hook. And the meaning of
the `3` in `Block(3)` is **not established**: one sample only, the character held
`Silver Zabunagi` at the time. Candidates in confidence order: the weapon's block
class, the loadout slot, a block-type enum. To settle it, block once with each of
three weapons and read the three `out` lines.

The F key is the game's own block bind (`Data4.Block = Enum.KeyCode.F`, L3100;
`Input.KeyCode == Enum.KeyCode.F`, L12532). The `VirtualInputManager` key-press
ladder is kept as the fallback behind the direct `Block` call.

### Anti-cheat

All four are `DataEvent:FireServer("BanMe", "Offense …")` and all four are
CONFIRMED from the decompile:

| offense | line | trips on |
|---|---|---|
| 1C | L15659 | WalkSpeed ≥ 110 |
| 1E | L17064 | any BodyVelocity / BodyPosition / BodyGyro / LinearVelocity parented to the HumanoidRootPart |
| 2E | L17282 | Y rising with **no part belonging to anyone else** in a region ~4-8 studs below, for 5 seconds |
| 1J | L19470 | anything added to the Backpack |

The ban remote **does not latch** — one capture fired `Offense 2E` 25 times in
0.27 s. The game re-fires it every frame once the check trips.

The seat/sit farm trick works because a seat has no body movers (dodges 1E) and
is something under you (dodges 2E). The hub spawns an invisible anchored part
(`Workspace.YazuSafe`) instead. **Whether that defuses 2E is UNKNOWN.** Across 16
captures, every session with `YazuSafe` recorded zero 2E bans and the only
session with 2E bans had no `YazuSafe` — which is the absence of a counterexample
across a small sample and nothing more. To settle it: float with the platform on
for 60 continuous seconds and read the capture. No `1C`, `1E` or `1J` appears in
any capture.

### Inventory, the hotbar and the bag — the paths that matter

| fact | line |
|---|---|
| Hotbar: `PlayerGui.ClientGui.Mainframe.Loadout.Slot<N>` | L440935 |
| **Bag: `Loadout.Inventory.InventoryScroll.Frame.InvSlot<N>`** — a child of the hotbar, two frames down | L440935-6, L444268 |
| Stack size is `ItemNumber.Number.Text` as `"xN"`; the game reads `tonumber(Text:sub(2))` | L455581 |
| `LoadInventory` repopulates the bag slots **only when the bag is opened** — the GUI is a photograph, not a live view | L444261 |
| `UpdateItems(inv, loadout)` **replaces** `v.Inventory` with a fresh table, so a live reader must hold the outer table and re-read the field | L446934 |
| `v.Inventory = Value.Inventory` with the server's data payload — a payload is written once and never again | L442458 |
| The state table carries `InventorySlotCount` and `SelectedSlot`; a payload does not | L441111-2 |
| Life force HUD: `Loadout.HUD.LifeForce.Value` | L440946 |
| Shop entries carry `Price` and `PriceType`; `PriceType == "Ryo"` is read **only** for `EventCollectionShopItems` | L458662-90, L458667 |
| Pickups are a **click**, not a remote: a `ClickDetector` named `ItemDetector`, MaxActivationDistance 12 | L7607 |

`_G.v` is meant to be the client's whole state table (`v = PerfectGuard; _G.v = v`,
L525, 165 fields) — but `rawget` on `_G` finds a **different** table with the same
name and no contents. On this build `_G.v.Inventory` and `_G.v.Loadout` are
empty. That single fact is the root of faults 19, 20, 24, 25 and the whole of §6.

### Other confirmed game facts

- **There is no boss position table in the client.** A subagent read all 18 MB:
  292 `Vector3.new` literals, every one relative or a size. Do not look again.
  What exists is the floor part each boss is activated by (L457745-92), and a
  part has a position.
- `MaxDistanceFromSpawn = 450` on Barbarit, Samurai and Lavarossa is a **leash
  radius, not a location**.
- Barbarit has a second spawn path, `Barbarit Summoning`, 55 chakra, 180 s
  cooldown, spawning at the caster.
- Tailed beasts: `GameManager.NPC[name].TailedBeast == true`. Exactly four —
  Shukaku, Shukaku2, Matatabi, Isobu. They carry `GripImmunity` while Combat says
  `CanBeGripped` is true. **Read both** or a grip farm grips nothing forever.
- No ProximityPrompts anywhere in the game.
- The in-game server browser lives in the **lobby** only:
  `ReplicatedStorage.ServerList`, one child per server, attributes
  `ServerName, ServerRegion, CountryCode, Players, ServerAge, CurrentServer`
  (L944-70). Join with `ServerTeleport(<child.Name>, 3)` (L979). Servers cap at
  20. This replaces the Roblox web API in the sniper's find/join path — no HTTP,
  no rate limit, no executor `request` dependency. The web path stays as the
  fallback for scanning from inside the main game, since `ServerList` does not
  exist there.
- NPC stat sheet, live from `GameManager.NPC[name]`: MaxHealth, NPCType,
  AcumenReward, DropItem + DropChance, and a Combat table with AggroRange,
  AttackRange, MaxDistanceFromSpawn, OriginSpeed, and each named attack's Damage
  and Blockable. Lava Snake 1700 hp, AttackRange 60, acumen 45, grippable;
  Shukaku 3500 hp, GripImmunity, AcumenReward 200, DieAfter 15.

---

## 4. Features: what is proven, what is built but unproven, what is gated

### Proven on rin's running client

Each line is a reading taken off his machine, with the build that produced it.

| feature | the reading | build |
|---|---|---|
| Reload in place | unloads and restarts in the same Roblox session, nothing clicked in Wave | PR 51 on |
| Self-check | `features loaded: 22, failed: 0`, 25 pages, 802 controls, no empty pages | d16 |
| Substitution cooldown | Settings folder found, 48 children, `SubCooldown` present, 0 s left | d12 |
| Server age watch | `ServerAge: 905 seconds`, `ServerName: Fantastic Sense`, region New York | d16 |
| Boss Farm moving | **21,254 studs over 120 s**, and it fought: Frostarossa 194 → 33 HP | d16 |
| Item Farm moving | **24,221 studs over 120 s**, walking between remembered spots | d16 |
| Item teleport | moved 1,501 studs, landed within 20 of the target | d16 |
| Webhook delivery | `HTTP 204`, and rin confirmed a session report arrived in his channel | d16 |
| Game icons swept | 4,462 images at 530 distinct asset ids off the live GUI | d16 |
| Boss census | 10 bosses with raw HP, state, how long down; redraws from the watch | d16 |
| Life force read | reads **45** off `HUD.LifeForce.Value`, guard on, floor 25 | d16 |
| Staff watch | 119 ids loaded, 3 players present, nobody flagged | d16 |
| Staff friends / followers | `staff friends: true, server followers: true`, 7 checked, 3 lookups failed and were **reported as failed** | d17 |
| Force field read | `carrying a force field right now: true` — the game's own test | d16 |
| Feature cleanups | `cleanups held: 3, swept from a previous run: 0`, 503 per-frame connections counted | d16 |
| The chakra sit | travelled 7,913 studs, `sit true`, root anchored, `result: sat`; sitting **grants a force field** (measured either side) | d17 |
| Idle shelter | engages on stillness: `he has not moved for 101s`, field held, 0 losses | d18 |
| The finisher chain | `finisher called 2, grip tried 1, Grip fired 3, the game confirmed 1`, `Settings.Gripping` reads `None` | d21 |
| Boss kills counted | `bosses killed: 1`, `targets that left the world: 1, counted as kills: 1`, after taking The Frosted Barbarian 307 → 5 HP | d21 |
| Harvest clicks | objects clicked and verified gone from the world | d22-d33 |
| Bank round trip | `insertToBank` then `removeFromBank`, Candy Cane deposited and withdrawn, nothing lost | d26, repeatedly since |
| Shop stock reads | all five event shops read: Event collection 83 items, Halloween 44, Xmas 35, Wipe 24, Valentine 12, every one priced | d31 |
| Icon resolver on screen | items drawn with their own pictures at 40 px in a corner panel, with the unresolved ones named in red | d37 |

A kill on this build is **a model leaving the world**, not health reaching zero.
A dead model is removed with its last replicated health still showing, so the
first kill rule (health ≤ 0) never fired (fault 17).

### Built, wired, compiling — and unproven

| feature | how you will know | why it is still unproven |
|---|---|---|
| **The session item tally** | the feature check prints `THE READER IS LIVE` or `THE READER IS NOT LIVE` outright | see §6. The tightened heap search has not been run live. **Every harvest conclusion from d29 onward is void until it passes.** |
| A purchase | an item appearing after `buy<Shop>ShopItem` | **no event shop prices anything in Ryo on this build.** All five read on d31, none in Ryo. The client has the branch, no current stock uses it. His Ryo has no target here; village merchants are the next place to look |
| A sale | `SellTrinket` answering true at a merchant | needs him standing at a merchant; no run has |
| The drop scanner end to end | `reachable` above zero and a `taken` | six runs found nothing. The server itself answers "says none" for both fruits and trinkets. Hop servers until one has drops out. Nothing to find is not the same as not finding |
| How far "Nearby" reaches | the furthest-find figure on the drop card, after a night | **nothing in the client states the radius.** It is measured, not claimed |
| A harvest that yields an item | a collect of something that is actually loot | every object reached so far — Training Bells, Sealing Bells, Gloweed, Seaweed, Ghostly Bracelet — appeared to grant nothing, and that reading is void with the tally (§6) |
| Eating a fruit | life force rising after `Consumed` | he held none on d16 |
| Auto parry actually blocking | a parry against the direct `Block` call | testable now; the F ladder was the only path before |
| The 2E platform | float 60 s continuous with it on, read the capture | absence of a counterexample across 16 captures, no deliberate test |
| The drop feed posting | Discord-side confirmation | — |
| Card placement | eyes on the pages | card counts are checked on the bench; which column they land in is not |

### Gated, with the reason

| gated thing | the gate | reason |
|---|---|---|
| `clickInventorySlot` | says it needs the bag's slot keys rather than guessing a path | the keys are not proven; guessing a path is how fault 20's family started |
| The barren-target detector | `rt.sawAnyGain` — refuses to judge anything until the reader has been seen to notice a real gain | a detector that has never measured a gain is measuring itself. **Leave this gate alone** |
| `SamuraiFloor`, `LavaSnakeFloor` | reported as "not streamed in here", never as a position | Roblox streams in only what is near |
| Boss reward spots | always "a place to stand in the boss's region", never reported as the boss's position | DERIVED, see §7 |
| Every unresolved icon | the list widget draws the name's first letter; the proof panel says so in red | a wrong id reads as a letter, so a blank must be a finding and not a mystery |

### Unresolved coordinates

`Arkoromo Shadow` and `The Scarlet Slowcoach` both measure at **Y = 10000
exactly**, which is where a game parks a template. Their live positions are
UNKNOWN. Five boss coordinates are still missing for the same streaming reason:
Barbarit The Rose, Frostarossa, Lava Snake, Lavarossa, The Ringed Samurai.

---

## 5. The fault list — 26 found and fixed, and the class they belong to

**Twenty of the twenty-six are the same shape: wired, compiling, and doing
nothing.** That is the thing to internalise. A hub that loads, draws every
control, saves and loads its config and passes every sweep can still have a
feature that has never once acted. Each class below now has a check that bites,
and each check was run against a planted fault before it was trusted.

### 1-13, found 2026-12-29 (the first sweep)

1. `BL_AvoidPlayers` on by default parked the farm on the first passer-by.
   → `check_sense` now flags a feature that is on by default and can hold every
   other feature.
2. The lift dodge wrote a position once with nothing holding it; gravity undid it
   inside a second of a 1.5 second hold.
3. `BLD_ReturnAfter` returned to the exact spot the attack was aimed at.
4. Fruit roam read only self-learned spots while 175 surveyed trees sat unread.
   → `check_sense`: a survey table published for callers that do not exist.
5. The game's own Substitution was unknown to the hub.
6. `getSettings` has two halves and the hub checked one. (Then again in a second
   place — fault 16.)
7. **The staff watch did not exist.** `D.isStaff` had no callers.
8. `check_sense` allow-listed `StaffIds` with a reason that was true of the name
   and false of the fact, which **hid fault 7 for a day**. → the check now
   *proves* an accessor has a caller elsewhere instead of accepting a written
   reason.
9. `BUILD.TrinketsFunction` was declared and never called — the schematics and
   eyes rin had asked for.
10. **Every feature's cleanup function was thrown away by `safeLoad`. That is the
    2 FPS.** Seven runs were alive in rin's VM with hundreds of orphaned
    per-frame callbacks. He guessed it himself: "maybe you forgot to unload the
    previous scripts."
11. The bank, selling and the shops were never built. Not broken — absent.
12. A multi dropdown's set-shaped default selected nothing, twice.
13. `SessionStats.bosses` is a tally, not a count, and subtracting one from
    another threw mid-run.

### 14-19, found overnight 2026-12-29

14. The idle shelter read "any farm toggle is on" as "a test is running" and
    stood down. He sleeps with Fruit Roam on, so it never engaged. Now judged by
    whether anything is actually moving him (`STILL_STUDS = 8`).
15. The boss farm looked like it never killed anything — resolved into 16 and 17.
16. The grip block kept its own settings lookup with two of the four homes. Fault
    6 in a second place.
17. `dropSession.bosses` was declared, published, carried into the webhook and
    printed by the check, and **nothing ever wrote to it**. Then the first rule
    written for it — health at or below zero — turned out never to happen on this
    build.
18. The session item tally lived inside `dropTick`, behind `BL_DropFeed`, which
    is the **Discord notification** toggle. With the feed off nothing was counted
    however much was collected.
19. Once counting, it read `_G.v.Inventory` and `_G.v.Loadout`, which exist on
    this build and carry nothing, while the bank read eight items off the Loadout
    GUI in the same run. Two readers of one thing, one of them working. It falls
    through to the working door now and **says which door it used**.

### 20-26, found 2026-12-29 in the audit and after

20. **`weaponNames`, `loadoutItems` and `clickInventorySlot` all read those same
    empty tables with no fallback — so the weapon dropdown has always been empty
    and `equipPreferred` has always answered "none of those weapons are on you".
    The farm has never equipped a weapon.** The header above `weaponNames`
    asserted both tables were confirmed "because the equip ladder above walks
    them" — and the equip ladder was reading the same empty tables. One
    unverified reader vouching for another is not a confirmation.
21. GPO `chosenSkills` indexed the ticked **array** by skill name, so nothing the
    user picked was ever cast and a fallback cast Missile Shower forever.
22. GPO Auto Stats walked the array with `pairs` and trusted the key, firing the
    stats remote with an integer where the stat name belongs. **Not inert — it
    sent junk.**
23. The feature check's own boss-filter readout, set-shaped, reported "any boss"
    however many were ticked. Three sibling files had been patched for both
    shapes and this reader was missed.
    → faults 12, 21, 22 and 23 are one class, and there is now a check for it:
    *a Multi dropdown whose value is read as a set*. Proven against the fault —
    with the GPO read put back it answers `gpo.lua:2973 :: GPOSkills is a Multi
    dropdown and this reads its value as a set`.
24. The item tally counted **slots**, not stack sizes, so picking up something he
    already held moved nothing. The game reads `ItemNumber.Number.Text` as `xN`
    (L455581); so does the hub now, and it reports units beside distinct names
    and whether any stack over one was seen, so the next zero can be read.
25. It read the hotbar and never the bag. The bag is a **child** of the hotbar,
    two frames below (L440935-6, L444268). `147` stayed `147` through seventeen
    verified harvests.
26. **The new cards were drawing on the Boss Farm page.** Both
    `bloodlines_drops.lua` and `bloodlines_trade.lua` opened with
    `local Tab = Tabs.blItems or Tabs.blFarm or ...`. `Tabs.blItems` does not
    exist; `main.lua:119` calls that tab `blItemFarm`; `main.lua:150` aliases
    `blFarm` to **Boss** Farm. The drop scanner, the This Session card, the bank
    and the shops had all been drawing on the wrong page. Both now name
    `blItemFarm` first with a comment saying the chain behind it is not a safety
    net.

### Two more, caught by the bench rather than by a person

`checkPurchase` read `listShop`'s second return as the stock table, so every
`Price` was nil and d26 reported "nothing in this shop carries a price" when the
shop was fine. And rewording `clickInventorySlot`'s failure message broke
`equipPreferred`'s fall-through, which **matched on the string**. It returns a
flag now. A flag cannot be reworded.

### And the one that cost him the character slot

On 2026-12-29 rin's slot wiped. Life force went under 20 against a floor of 25
**with the guard switched on**. Three things stacked:

1. `openGates()` in the driver set `BL_AutoSafety` — the low-health retreat — to
   `false` for the whole run, because retreat refuses every other mover and the
   travel checks need to move him. Then the run farmed bosses for 120 seconds
   with it off.
2. He held no restoring fruit, so the guard's eat-at-the-floor path had nothing
   to work with.
3. The guard's hold stopped the farm **swinging** and did nothing else. It did
   not put the retreat back, drop the farm toggles or move him. He stood in front
   of a boss and died until the life force was gone.

The gate was also read once before the farms and never again during them.

Fixed: the retreat goes back up before any farming, life force is re-read every
five seconds mid-run and ends the watch at the floor, and at the floor the farm
toggles go down, the retreat goes up and he is sheltered. **The test for it is
written but parked**, in `tests/lifeguard_checks.luau`, because `run.luau`'s
harness does not load `bloodlines_guard.lua`. It needs a
`tests/build_lifeguard.py` in the shape of `build_watch.py`. rin asked for that
card last; it is the first thing to pick up.

---

## 6. The item tally: the worked example

Eight builds, and the best illustration of the discipline in this project. Read
it before you trust any inventory reading.

Symptom: harvests landed, objects verified gone from the world, and the session
tally stayed at zero.

1. **d22** — the tally sat behind `BL_DropFeed`, the Discord toggle. Moved out.
   Still zero.
2. **d25** — it read `_G.v.Inventory`, empty on this build. Fell back to the
   Loadout GUI, read 8 items. Still zero gained.
3. **d29** — the GUI read counted slots, not stacks. Read the stack label the way
   the game does. Now 147 units across 9 names. Still zero gained.
4. **d30** — a barren detector, measuring which objects grant nothing, flagged
   **Candy Cane**, which is a real item the bank round-trips. That was the tell:
   the detector was wrong, and finding out why found a worse fault underneath.
5. **d31** — the bag is a child of the hotbar. Added `Loadout.Inventory`. Still
   147. Right file, wrong depth.
6. **d32** — the bag's slots are two frames below that, named `InvSlot<N>`. Read
   correctly for the first time: 10 names, 148 units, `Candy Cane x136`. Then
   harvested two Candy Canes, both verified gone, and it stayed at x136.
   **`LoadInventory` only repopulates when the bag is opened. The GUI is a
   photograph.**
7. **d33** — found a client state table on the heap by shape (`getgc`): a match
   carries `Inventory` and `Loadout` keyed by number-strings whose entries carry
   an `Item` field. Read 148 units off it.
8. **d34** — **asked the bank.** A deposit is a known inventory change,
   reversible, with a server answer attached:

   ```
   depositing: Candy Cane (units held right now: 148)
   insertToBank answered: true (stored)
   units after the deposit: 148
   THE READER IS NOT LIVE.
   ```

   The shape test was too loose. `Inventory` and `Loadout` as sibling tables is
   not unique to the state table — **the server's data payload carries both**,
   and L442458 does `v.Inventory = Value.Inventory` with it. A payload is written
   once and never again, which is exactly what 148 three times in a row looks
   like. `UpdateItems` at L446934 then *replaces* `v.Inventory` on every change,
   so a live reader has to hold the outer table and read the field each time. It
   does. It was holding the wrong outer table.
9. The shape test now also requires `InventorySlotCount` or `SelectedSlot`,
   fields the real state table carries (L441111-2) and a payload does not.

**Status: UNPROVEN.** The tightened search has not been run against the live
client. The experiment is already in the feature check under
`== Bank, a real deposit ==` and prints its verdict outright. Until it passes,
every harvest conclusion from d29 onward is void — **the Training Bells
included**. They were never proven barren; 147 stood through ten harvests on a
reader that could not see the bag.

---

## 7. Data: every dump and file, and what came from where

### Dumps (bench only, not in git — these are the big hand-over)

**Everything below was checked on 2026-12-29 and is present**, staged under real
names in `/mnt/project-files/Yazu_BL/dumps/`. The one exception is noted at the
end. Nothing here is reconstructible except by running the Full Dump or the
recorder again against the live game.

#### Decompiles — `dumps/`

| file | place | placeVersion | generated | size |
|---|---|---|---|---|
| `Universal_10266164381_pv1696_2026-12-29T0548Z.txt` | Bloodlines | **1696** | 2026-12-29 05:48Z | 23.1 MB |
| `Universal_10266164381_pv1695_2026-12-28T1254Z.txt` | Bloodlines | 1695 | 2026-12-28 12:54Z | 22.9 MB |
| `Universal_10266164381_pv1695_2026-12-28T0245Z.txt` | Bloodlines | 1695 | 2026-12-28 02:45Z | 23.6 MB |
| `Universal_LOBBY_5571328985_pv8618_2026-12-28T1229Z.txt` | lobby | 8618 | 2026-12-28 12:29Z | 20.2 MB |
| `Universal_73956553001240_pv4166_othergame.txt` | **not Bloodlines** | 4166 | — | 35.9 MB, Potassium, 4,510 parts |

**Which one the line numbers in this document are into.** Every `L…` reference
here is into the **1695** pair, and the two 1695 dumps are line-for-line
identical where it matters: the four `BanMe` call sites sit at 15659 / 17064 /
17282 / 19470 in both. The `bl_source.txt` the engineering note cites
(18,207,404 bytes, 1,399 scripts) is the 12:54Z file unpacked.

The **1696** decompile is newer than every line number quoted here and was taken
after most of this work. Before trusting an offset against a current build,
re-find it in the 1696 file — the hub's own captures have been 1696 since
2026-12-28 evening, so 1696 is what is actually running.

#### Recorder captures — `dumps/captures/` with `INDEX.md`

18 captures, 230 MB total, every one from Bloodlines, all Wave. `INDEX.md` gives
each one's placeVersion, line count, size and jobId.

- Four big 1696 runs: 115,133 / 90,739 / 58,626 / 47,518 / 28,907 lines. These
  are the ones the attack tables, the Hyuga session and the live remote
  signatures were read from.
- Thirteen 1695 runs, 505 to 11,369 lines. These are the set the block remote,
  `PickUp`, and the 2E anti-cheat findings came from.

#### Spy archives — `dumps/spy/`

Five sessions, all 2026-12-28: `17-12`, `18-45`, `19-24`, `19-41`, `20-19`. Each
is a `YazuSpy` folder with `events.jsonl` (split into `events_2`, `events_3`
where it rolled over), `chunks/`, `http/`, `files/`. 410 to 1,155 entries each.
The `17-12` and `18-45` sessions are the two the committed session notes were
written from; neither has a `report.md`, because the Write report button was
never pressed.

#### Genuinely gone

`world_1798534348.rbxlx` — the Durana Village world save, 2,477 models, which the
NPC cross-check was read from. The **conclusions survive** in
`data/sessions/2026-12-29_npc_crosscheck.md` (ten NPC coordinates confirmed to
0.1 studs, and the two parked at Y = 10000), and `data/world/npc_positions.json`
holds the measured-versus-recorded table. The file itself is not here. Retaking
it costs one Save World run from inside the village.


### Committed data (`data/`, name-stripped, safe)

| file | contents | provenance |
|---|---|---|
| `data/world/item_icons.json` | 385 item name → asset id | swept off the live GUI, d16 |
| `data/world/image_assets.json` | 490 distinct assets with use counts | same sweep, 4,462 images at 530 ids |
| `data/world/animation_ids.json` | 738 animation names → ids | GameManager, live |
| `data/world/npc_table.json` | 57 NPCs with full stat sheets | GameManager, live |
| `data/world/boss_attacks.json` | 62 attacks | GameManager + captures |
| `data/world/teleport_locations.json` | 24 destinations with their picture ids | `GameManager.TeleportLocations[<name>].ID`, found by walking the live GUI to `TravelFrame.LocationImage` and reading the assignment back into the decompile (PR #70). Plus four village crests |
| `data/world/npc_positions.json` | 12 NPCs, measured against recorded | the world save; ten match the handed-over coordinates to 0.1 studs |
| `data/world/chakra_points.json` | the sit points | measured |
| `data/world/consumables.json` | **empty** | nothing has filled it |
| `data/world/world_save_2026-12-29.json` | index of the world save | derived |
| `data/zerohub_extract.json` | the Zero Hub extraction | rin's own Zero Hub workspace folder |

### Zero Hub data — all of it DERIVED, none confirmed against this build

Supplied by rin 2026-12-28 from Zero Hub's own workspace folder. **Treat every
coordinate as a hint**: the runtime travels near it and then finds the real
Instance, and uses the Instance. A coordinate alone never triggers an action.

- 14 reward rooms, including ShukakuRewards / IsobuRewards / MatatabiRewards,
  which is where beast drops land.
- A 229-kill drop table over 10 bosses. Rates under about 20 kills are noise and
  are **marked thin**. Wooden Golem at 14.5 items/kill is the best solid sample.
- 137 NPC spots, 175 fruit trees, 76 shops, merchants, 5 mission boards, reach
  heights, 119 staff ids (which also flags Testers by rank).
- `NpcSpots`, `ShopSpots`, `Merchants`, `HostageSpots` and `MissionBoards` are
  **surveys waiting for a caller** — no feature reads them yet.
- Zero Hub's parry is *learned per animation*; the hub uses the game's own
  `ActionTime` instead, so their file is a cross-check, not a dependency.
- Zero Hub's `BlHookUrl` is the same webhook rin gave us.

### Boss floors and reward spots

The floor parts are CONFIRMED (L457745-92) and each fires `activate<Boss>` with
an `Activated` StringValue one-shot gate. Readings accumulate in
`Yazu/boss_floors.txt` across runs, because one run can never see all five.

| part | measured on rin's client | build |
|---|---|---|
| `MandaFloor` | 1531.7, -538.5, 679.8 | d26 |
| `BarbaritFloor` | -1033.1, 257.3, -1629.0 | d28 |
| `LavarossaFloor` | -558.7, -316.5, -192.5 | d28 |
| `SamuraiFloor` | **not measured** | — |
| `LavaSnakeFloor` | **not measured** | — |

The reward spots, from `room_spots.json`, are the Zero Hub dump's own values and
are **not measured here**:

```
MandaFloor      1527.234, -536.895,    727.320
BarbaritFloor  -1032.608,  259.857,  -1413.803
LavarossaFloor  -500.180, -314.966,   -192.990
SamuraiFloor    4609.623,   11.741, -10094.311
LavaSnakeFloor  2396.200, -549.900, -13982.200
```

DERIVED, and this is the whole reason they are useful: against the three floors
measured on rin's client, the matching spot sits **47.8, 58.5 and 215.2 studs
away with Y inside three studs each time**. Same region, well inside the
streaming radius. So the check travels to the spot for any floor that is not
loaded and reads the floor there — the two missing floors do not need rin to walk
anywhere. The spot is **never** reported as the boss's position.

### The icon resolver

One lookup for the whole hub, `D.icon(name)` in `features/bloodlines_data.lua`
(PR #102). Before that, the drop scanner, the boss census, the shop list and the
bank list each had their own copy with their own cache, their own `GameManager`
require and their own fallback — four places for the next asset change to be
half-fixed.

- It requires `GameManager` on first use and keeps it, caches each answer
  **including the misses**, and returns `nil` for a name the game has no picture
  for.
- `nil` is the right answer: the list widget draws the name's first letter
  instead, and inventing a picture would be worse than a letter.
- `D.forgetIcons()` drops the lot, so an asset change does not need a rejoin.
- The shipped table (`data/world/item_icons.json`, 385 names) is the fallback;
  the live `GameManager` read is preferred, and the readout says which door each
  id came through.
- Because an unresolved icon reads as a letter, a passing UI sweep proves the
  widget and says nothing about the ids. That is what
  `State.BloodlinesIconShow` and `Yazu/run_icon_show.txt` are for: they draw
  named items at 40 px in a corner panel for forty seconds and say in **red**
  which ones did not resolve. `proof/item_icons_on_screen.jpg` on the bench is
  that panel photographed.
- Icons draw in four places in the UI: shop stock (with price and currency, click
  to pick), the bank list (click to fill the slot box), Item Farm's **This
  Session** card (redrawn every five seconds), and the boss census (rows click
  through to that boss's room).
- Tab marks are separate: PNGs in `assets/icons/`, written into the executor's
  own workspace once and handed to Roblox as a content id from there. No Roblox
  upload, no moderation wait. It runs off the main thread and every tab draws a
  Glyph until its mark lands, so a blocked CDN or a missing `getcustomasset`
  costs nothing but a console line.

---

## 8. The spy and the recorder

Three separate instruments. They answer different questions and two of them
install hooks.

### `features/spy.lua` — watching *another* script (any game, Spy tab)

Press Start, execute the other script, read what it did. Output to
`workspace/YazuSpy/<place>_<time>/`:

```
events.jsonl   one JSON object per line (t, n, cat, name, origin, args, ret, caller, trace, extra)
chunks/        every loadstring source it ran (layered loaders unwrap themselves), secrets redacted
http/          every HTTP request and response body
files/         copies of what it wrote with writefile / appendfile (optional)
report.md      capabilities, counts, every remote with sample args and shapes, URLs,
               chunks, hooks, new event connections, new executor closures with their
               string constants, GUI texts
```

Each category has its own switch: `remote` (FireServer/InvokeServer plus the
server's answer, via a `__namecall` hook), `bindable`, `incoming`, `instance`,
`prop` (via `__newindex`), `connect`, `http`, `file`, `load`, `hook`, `fire`,
`inspect`, `misc`, `gui` (new ScreenGuis and every text on them — which is the
other script's feature list).

Forensic buttons: Snapshot connections, Scan closures, Snapshot GUIs.

**Honest limits**, which are in the file's own header and should stay there: it
sees what crosses an API boundary, not pure Lua logic. An obfuscated script shows
its remotes, HTTP, chunks and hooks but not its inner logic. A script that hooks
*before* Start, or caches the originals before Start, is partly missed — **Start,
then execute**. Each feature needs the executor to expose the function, and the
report lists what was missing. Hooks cannot be removed safely, so Stop makes them
pass-through and they stay loaded.

### `features/bloodlines_record.lua` — recording *our own* client

Bloodlines tab → Safety → Recorder. One switch; play normally. Output to
`workspace/Yazu/bloodlines_records/<name>.jsonl`, one JSON object per line,
`{i, t, k, d}` — index, seconds since start, kind, data.

| kind | what it holds |
|---|---|
| `meta` | placeId, placeVersion, gameId, jobId, player, executor, which hooks exist, **what the recorder cannot see** |
| `tree` | workspace / ReplicatedStorage / remote inventory at start, full paths |
| `out` | **our** outgoing calls: src (via `getcallingscript`), method, class, remote, args, argc, and for InvokeServer **the values the server returned** |
| `in` | every RemoteEvent the server sends us — includes other players' effects |
| `anim` | animation starts: id, anim, who, len, loop, speed, prio |
| `kf` | animation keyframes as reached — attack hit frames show up here |
| `world` | instances added or removed |
| `gui` | GUI text changes: dialogue, quests, notifications, chat |
| `value` | ValueBase and attribute changes on us and our character |
| `snap` | periodic: me, players (every value and attribute under them — clan and life force live there), nearby NPCs with their Settings flags |
| `track` | humanoid state, position, velocity, hp, four times a second |
| `duel` | ten times a second while a living hostile is within 150 studs: which one, both positions, both velocities, horizontal distance, how far **above** it we are, whether it is turned toward us |
| `field` | four times a second: nearest 8 players and 6 NPCs within 300 studs |
| `hp` | every health change, ours and theirs |
| `alert` | written the moment the game's own script sends `BanMe`, with `lastTrack` and the toggle list |
| `key`, `click`, `prompt`, `mark` | input and marked moments |
| `stop` | end of capture: lines, dropped, top signatures by volume |

**Two traps when reading a capture.** `args` drops `nil` arguments — compare
against `argc` before trusting an argument list (this is why `CheckMeleeHit`
shows one argument with `argc 5`, which *agrees* with the decompile rather than
contradicting it). And the recorder's `expectedPlaceVersion` was pinned at 1669
while the live build was 1695; it is 1696 now and matches, but check the `meta`
line of any older capture.

Limits: other players' own remote calls never reach our client, so `out` is only
us. `RemoteFunction.OnClientInvoke` is not observable from here.

### `features/bloodlines_watch.lua` — Session Watch

A hookless recorder. The point of it is that it is safe to run **beside another
hub** (rin runs Zero Hub), where installing a `__namecall` hook is not.

### `features/bloodlines_dump.lua` — the Full Dump

Bloodlines tab → Safety → Reports → "Full Dump". One button, writes everything
static a Lua client can read into `YazuDumper/BL_Full_<time>/`: `index.txt`,
`meta.txt`, `remotes.txt`, `handlers.txt` (needs `getconnections`), `scripts/`
(needs `decompile`), `modules/` (every loaded module's returned table, walked —
this is where GameManager comes from), `world.txt`, `animations.txt`, `gui.txt`,
`values.txt`. Steps needing an executor function it does not have are skipped and
listed in `index.txt`. Reads only.

This is how you rebuild `bl_source.txt` when the game updates and the line
numbers in this document stop matching.

### Where the captures are

Bench: `/mnt/project-files/bl_*.jsonl` and the paths in §7. They are staged off
rin's device by hand. Two session notes read from them —
`data/sessions/2026-12-28_attack_tables.md` and `2026-12-28_hyuga_session.md` —
and **both carry account identifiers and keys and are marked not for the
repository**.

---

## 9. Reaching the running game

Wave runs **as administrator**, which matters more than it sounds: its window
cannot be captured or clicked by any automation, so its Execute button cannot be
pressed from outside. Everything below works around that.

### The trigger protocol

The hub polls a folder for files and acts on them. Write the trigger, wait ~11 s
for the network mount to settle, then copy it to the device at
`C:\Users\<user>\AppData\Local\Wave\Workspace\Yazu\`.

| trigger | what it does | how long |
|---|---|---|
| `run_reload.txt` | re-fetches `main.lua` from raw and reloads the hub in place | ~70 s to settle |
| `run_feature_check.txt` | the whole self-check sweep, writes `feature_check.txt` | ~9 minutes |
| `run_icon_show.txt` | draws named items with their icons, on screen and in the drop list | seconds |
| `run_open_page.txt` | opens a named page of the hub | seconds |
| `run_icon_dump.txt` | dumps the live GUI icon tree | seconds |
| `run_unload.txt` | unloads the hub | seconds |
| `run_hop.txt` | hops server | ~30 s |

Reports come back in the same folder. Other files the hub writes there:
`selfcheck.txt`, `boss_floors.txt`, `hub_owner.txt`, `game_icons.json`,
`bloodlines_methods.txt`, `bloodlines_keydown_constants.txt`.

**Three rules learned the hard way:**

1. A trigger may name the build it wants: `check <timestamp> want=d39`. A run
   that is not that build leaves the file alone instead of eating it.
2. **`want=` only separates runs while they are different builds.** Several hub
   instances can be alive in the VM at once; once they are all d27 it separates
   nothing, and a stale answer looks fresher than it is. So each run also claims
   the triggers on load by writing its id to `Yazu/hub_owner.txt`, last writer
   wins, and only the holder answers. An unreadable or missing owner file answers
   true, so a file that never got written cannot silence every run at once. A
   non-owner **leaves the trigger alone** rather than eating it. The report
   header names the run that answered.
3. Always `curl raw.githubusercontent.com` and confirm the new `DRIVE_BUILD` is
   being served **before** writing `run_reload.txt`. The CDN lagged by several
   minutes at least once; a reload then silently gives you the previous build.
   Read the build stamp on line 1 of `feature_check.txt`.

### Seeing the screen

Roblox Player itself *can* be captured and is the way to show someone a result.
The hub's panel is a Roblox canvas, so background clicks and scrolls are refused
— that is why `run_open_page.txt` exists at all, and why the icon proof draws its
own corner panel rather than relying on anyone scrolling to a card.

### The loop

Build → rin runs → rin pastes back. Nothing in this chat can run the game, the
compiler, Discord or Roblox, and no tool reaches Wave or Potassium. The recorder
shortens the loop more than anything else. `roblox.com` and `discord.com` are not
reachable from the container.

---

## 10. The test harness

Nothing here proves a feature works. Each sweep is a trap for a fault class that
has actually happened in this project, and **each was run against a planted fault
before it was trusted**.

### Setup

```
/tmp/luaubin/{luau, luau-compile, luau-analyze}
```

Copy the tree to the bench first — **the build scripts read the bench mirror, not
the repo clone**:

```
cp features/*.lua /mnt/project-files/Yazu_BL/features/ \
  && cp ui/*.lua /mnt/project-files/Yazu_BL/ui/ \
  && cp ui/widgets/*.lua /mnt/project-files/Yazu_BL/ui/widgets/ \
  && cp main.lua /mnt/project-files/Yazu_BL/ && sleep 11
```

The `sleep 11` is not superstition: it is a network mount and a shorter wait
reads the old file.

### Running everything

```
for f in $(git ls-files '*.lua'); do /tmp/luaubin/luau-compile --binary "$f" >/dev/null || echo "FAIL $f"; done
for s in check_cards check_text check_wiring check_sense check_rail; do python3 -I tests/$s.py; done
cp tests/*.luau /tmp/blh/ ; python3 -I tests/build.py ; python3 -I tests/build_ui.py
for r in /tmp/blh/run*.luau; do /tmp/luaubin/luau "$r" >/dev/null || echo "FAIL $r"; done
```

Thirteen luau runners, five python sweeps.

### The stubs

`stub.luau` (Roblox stubs including a real JSON encoder, a filesystem,
`VirtualInputManager`, Stats ping, `getgenv().request` logging to `HTTP_LOG`, and
a controllable `STUBCLOCK`), `stub_game.luau` (GameManager with NPC / Items /
Combat / ActionTime, the four beasts, Lava Snake), `stub_ui.luau`,
`icon_stub.luau`. `build*.py` assemble the `run*.luau` runners by slicing each
feature file at `\nreturn function(State, Tabs, Services, Library)\n` — regenerate
after editing a pure half.

### The python sweeps

| sweep | the fault it traps |
|---|---|
| `check_wiring.py` | a toggle or slider nothing reads; a dropdown with no values and no filler; a `State.X` published that nothing calls. Caught a dead publisher **inside the diff that added it** |
| `check_sense.py` | a survey table published for callers that do not exist; a feature on by default that can hold every other feature; `ipairs` over a string-keyed table; a Multi dropdown read as a set |
| `check_cards.py` | no card may grow back into a wall of controls. `LIMIT` is where a card stops being readable; `BASELINE` lists cards already over it with today's count. A baselined card may shrink, never grow. **The list is the work that is left, written down** |
| `check_text.py` | a control label over `LABEL_MAX` words, a tooltip over `TIP_MAX`. rin could not find the auto farm in a hub with 379 controls and 2,588 words of tooltip |
| `check_rail.py` | two pages with the same name, a page with no group, a page with no mark, a group holding one page, a group holding too many |

**The allow-lists are the dangerous part.** `StaffIds` was allow-listed with the
reason "read through `D.isStaff`" — and `D.isStaff` had no callers either, so the
check that existed to catch the missing staff watch was the thing hiding it for a
day. `check_sense` now *proves* an accessor has a caller elsewhere instead of
accepting a written reason. Keep it that way: an allow-list entry's reason must be
a fact about the code that you verified, not a restatement of the name.

### Traps that give you a false green

- **Check exit codes, not the last line of stdout.** A suite printed a cheerful
  final line while failing for a full day. `tests/run_repro.luau` — a scratch file
  generated by no script here — had been failing on a missing `Fire` method the
  whole time because the sweep read output instead of `$?`. That was a hole in how
  results were read, not in the hub.
- `tests/build.py` does **not** regenerate `run_ui.luau`. `build_ui.py` does.
- `luau-compile --binary` writes bytecode to stdout. Redirect it.
- `luau-analyze` is strict-typed and gives up on the big file ("too complex to
  typecheck"). That noise is **not** real errors. Only LocalShadow, LocalUnused,
  FunctionUnused and unknown-symbol matter. Four benign pre-existing findings
  remain in `bloodlines.lua` (two `hum`, two `tick` shadows).
- A passing UI sweep proves the widget, not the data in it. See the icon
  resolver, §7.

### In-game self-check

`main.lua:752`, published as `State.YazuSelfCheck`, writes `Yazu/selfcheck.txt`.
It reports features loaded and failed with tracebacks, page and control counts,
empty pages, cleanups held and swept, and per-frame connection counts. The sweep
stops at what can be checked **without acting**, deliberately. `features/bloodlines_drive.lua`
is the half that acts: it turns each farm on, measures what it actually did —
studs moved, HP taken off a boss, items counted either side — and writes
`feature_check.txt`. A feature that could not be checked says so and says why; it
never reports a feature as working because its toggle flipped.

---

## 11. Still open, and what each is blocked on

| item | blocked on |
|---|---|
| **Prove the inventory reader is live** | one live run. §6. The check already prints the verdict. Everything about harvests from d29 on hangs off this |
| `tests/build_lifeguard.py` | nothing but the writing — `run.luau`'s harness does not load `bloodlines_guard.lua`, so the written test is parked. **rin asked for this card last; pick it up first** |
| Prove a purchase | no event shop prices anything in Ryo on this build. Look at village merchants |
| Prove a sale | rin standing at a merchant |
| Prove the drop scanner end to end | a server that actually has drops out. Hop until one does |
| How far "Nearby" reaches | a night of farming; the furthest-find figure is the answer |
| `SamuraiFloor`, `LavaSnakeFloor` | the travel is written, just not run |
| A clean force-field measurement | a sit taken while he is unprotected; every run since d17 has found him already carrying one |
| What the `3` in `Block(3)` means | three block samples with three different weapons |
| What the id in `PickUp(<id>, 2)` is | one pickup with the `out` line and the `world` line for that model |
| Whether the 2E platform defuses the check | 60 continuous seconds of float with it on |
| Which pickup method actually works | the Methods tab ledger, `Yazu/bloodlines_methods.txt` |
| Stale hub runs | several instances alive in the VM. The owner claim makes the newest answer, but the old ones still hold Heartbeat loops. Clearing them needs rin to close the game or re-execute, which cannot be done from here |
| `BL_SmoothFollow` default | rin was offered the choice and has not answered |
| Three YouTube links | rin sent them; they could not be read from the container |

### Offered and not built

- Importing the rest of the Zero Hub world datasets as farm targets: `npc_spots`,
  `fruit_trees`, `shop_spots`, boss loot as a farm picker.
- Rank-based staff detection from `staff_ids.json` — superseded in principle by
  the server's own `getRole` / `AmITester` / `AmIModerator`.
- `BlBeastSeal` (sealing a beast, not just finding one), `BlHopRules`
  server-shutdown hop, and parry gating on swing direction and facing — the three
  things in Zero Hub's `Auto.json` the hub lacks.
- A full seat-based mover; the hub uses CFrame writes plus the 2E platform.

### Low priority, no live consequence

The autoload gate in `main.lua:609-632` is inert because `Config:apply` calls
lower-case `setValue`, not the Compat wrapper's `SetValue` — the real protection
is the ignore list. `main.lua:676` has a condition whose arms both yield
`AUTO_CONFIG`. `Config:runAutoload` has no caller in shipped code. A comment at
`bloodlines.lua:10124` documents a `SaveManager:LoadAutoloadConfig()` call that
does not exist.

---

## 12. Conventions worth keeping

- **Three tiers, never promoted by wish.** Confirmed, derived, unknown. All three
  ship in the same build; an unknown value compiles, behind a gate that prints one
  line and disables exactly one feature while the rest of the hub runs.
- **Every build-dependent value carries provenance** naming where it came from and
  when, and whether it is a file offset, a path or a live read.
- **Never claim code is compiled, tested or working in-game.** rin reports that or
  it did not happen. A toggle flipping is not a feature working.
- **A diagnostic that throws while describing the screen is worse than one that
  prints `nil`.** `tostring` everything in a report. The button report
  concatenated `node.ClassName` raw and died on an object that does not carry one.
- **When two readings disagree, both are usually true and you are looking at two
  different things.** That was the stale hub run, and it was the payload versus
  the state table. Find the second thing before changing code.
- **Do not hard-code a list you cannot keep current.** Measure it, and publish what
  was measured so a wrong measurement is visible. The barren-target list is the
  model: it measures, it is gated on having ever measured a gain, and it reports
  what it is skipping and why.
- **A fallback chain hides a misspelling by working.** Name the real thing first
  and comment that the chain behind it is not a safety net.
- **One unverified reader vouching for another is not a confirmation.** That
  sentence is fault 20 in full.
- Never match on a string a human might reword. Return a flag. A flag cannot be
  reworded.
