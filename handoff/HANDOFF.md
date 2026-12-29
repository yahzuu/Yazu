# Yazu hub — Bloodlines handoff

Written 2026-12-28 for rin (handle "yazu", GitHub `yahzuu`). Picks up a new thread
without re-deriving everything. Voice/rules: dry, exact, no invented game data,
never claim code is tested in-game. Every reply opens with a two-line `k:` / `job:`
header.

## What this project is

A multi-game Roblox executor script hub. Users run ONE loadstring:

```lua
loadstring(game:HttpGet('https://raw.githubusercontent.com/yahzuu/Yazu/main/main.lua'))()
```

`main.lua` loads every other file from `raw.githubusercontent.com/yahzuu/Yazu/main/`.
Nothing is live until it's on the **`main` branch** — a feature branch does nothing.
GitHub's CDN caches raw files for a minute or two after a push.

- Repo: `yahzuu/Yazu` (attached to this project; `access: push`).
- Executors rin uses: **Wave** and **Potassium**. They expose `request` via
  `getgenv()`, not as a plain global — `rawget(getfenv(), 'request')` wrongly
  reports it missing. Always look it up through `getgenv()` / `_G` in a pcall.
- Bench copy of the tree: `/mnt/project-files/Yazu_BL/` (features/, core/, main.lua,
  data/, tests/). This mirrors the repo; edit here, test, then copy into a clone to push.
- UI library: Linoria fork (`violin-suzutsuki/LinoriaLib`). `AddTab`,
  `AddLeftTabbox`/`AddRightTabbox`, `AddLeftGroupbox`/`AddRightGroupbox`, `AddToggle`,
  `AddSlider`, `AddDropdown`, `AddInput`, `AddLabel(text, true)` (the `true` makes it
  wrap — without it long labels overflow their box), `AddButton({Text=,Func=})`.
  Globals `Toggles` / `Options`. `Toggle:OnChanged(fn)` fires immediately with the value.

## Bloodlines (PlaceId 10266164381, placeVersion 1695)

Dump: `/mnt/user-data/uploads/911ada29-Universal_10266164381_1798425942.txt` (22.5 MB,
decompiled). Executor Wave 1.6.6. Line numbers below are into that dump.

### Confirmed facts from the 1695 dump
- Three remotes only: `ReplicatedStorage.Events.DataEvent`, `DataFunction`,
  `UnreliableRemoteEvent`. Everything is multiplexed by an action string.
- `GameManager` = plain ModuleScript at `ReplicatedStorage.GameManager`, `require`-able.
  Carries `.Settings` (PerfectBlockWindow 0.25, etc), `.Animations`, `.Combat`, `.Skills`,
  `.NPC`, `.Items`.
- **ActionTime**: `GameManager.Combat`/`.Skills` combo steps carry `{Animation, ActionTime,
  Point1, Point2, Cooldown}`. 172 moves. This is the authoritative parry timing — read it
  live, subtract measured ping, instead of learning per-animation like Zero Hub does.
- **Block key is F**: `Data4.Block = Enum.KeyCode.F` (ClientGui L3100), `Condition3 =
  Input.KeyCode == Enum.KeyCode.F` (L12532). The `OnKeyDown` handler itself (L12452) was
  refused by the decompiler ("irreducible bytecode"), so the block-START remote name is
  still unknown. Workaround: press F through `VirtualInputManager:SendKeyEvent` and the
  game's own handler fires it. Verified by watching `Settings.Blocking` flip within 0.25s.
- Melee: `DataEvent:FireServer("CheckMeleeHit", nil, "NormalAttack", v.Running, 4)` (L7869)
  and `("CheckMeleeHit", "Ground", "HeavyAttack", nil, 4)` (L4718). No position/size/target
  in the call → **no client-side M1 hitbox expander is possible** (server decides the hit).
- Weapon equip: `Data4` maps keybind text → KeyCode (1-9, 0, -, =). Per-slot bind at
  `_G.v.LoadoutKeybinds["Slot<N>"].Keybind`; `_G.v.Loadout[<N>].Item` is what's in it.
  Pressing the bound key runs the game's `SelectNewItem`/`SlotDown` (L4391). Off-hotbar
  weapons need an `InvSlot<N>` GUI click. `Settings.CurrentWeapon.Value` = what's equipped.
- Inventory counts: `_G.v.Inventory` / `.Loadout`, entries `{ Item, Quantity }` (L4547).
  `_G.Data` has `.Age`, `.Ryo`, `.LifeForce`.
- **Anti-cheat** (all `DataEvent:FireServer("BanMe", "Offense …")`):
  - 1C (L15659): WalkSpeed ≥ 110.
  - 1E (L17064): any BodyVelocity/BodyPosition/BodyGyro/LinearVelocity parented to HRP.
  - 2E (L17282): Y rising with NO part belonging to anyone else in a region ~4-8 studs
    below, for 5 seconds. Defused by keeping an anchored part under the character.
  - 1J (L19470): anything added to Backpack.
  - The sit/seat farm trick works because a seat has no body movers (dodges 1E) and is
    something under you (dodges 2E). We spawn an invisible anchored platform instead.
- Tailed beasts: `GameManager.NPC[name].TailedBeast == true`. Exactly four: Shukaku,
  Shukaku2, Matatabi, Isobu. Beasts carry `GripImmunity` while Combat says `CanBeGripped`
  true — read BOTH or the farm grips nothing forever.
- No ProximityPrompts anywhere. Harvest items = Model + `ClickDetector` named `ItemDetector`
  (fireclickdetector) + a `PickUp` Script. The `DataEvent "PickUp"` action is dead.

### NPC stat sheet (live, GameManager.NPC[name])
MaxHealth, NPCType, AcumenReward, DropItem+DropChance, and a Combat table with
AggroRange, AttackRange, MaxDistanceFromSpawn, OriginSpeed, and each named attack's
Damage/Blockable. Example: Lava Snake 1700hp, AttackRange 60, acumen 45, grippable;
Shukaku 3500hp, GripImmunity, AcumenReward 200, DieAfter 15.

## Zero Hub data (supplied by rin, `/mnt/project-files/Yazu_BL/data/zerohub_extract.json`)
From Zero Hub's workspace folder. **None verified against this build** — all coordinates
are hints; the runtime travels near them then finds the real Instance.
- 14 reward rooms (incl. ShukakuRewards/IsobuRewards/MatatabiRewards — where beast drops
  land), 229-kill drop table (Wooden Golem 14.5 items/kill is best solid sample), 137 NPC
  spots, 175 fruit trees, 76 shops, merchants, 5 mission boards, reach heights, 119 staff
  ids (also flags Testers by rank).
- Zero Hub's parry is LEARNED per animation (their `parry_moves.json`); we use the game's
  own ActionTime instead, so their file is a cross-check, not a dependency.
- Zero Hub's `BlHookUrl` = the same webhook rin gave us.

## rin's Discord webhook
`<redacted — the live URL is hard-coded in features/bloodlines.lua, features/bloodlines_sniper.lua and features/gpo.lua>
Default for the sniper's Alert tab AND the drop feed (they share it). Discord fetches
embed thumbnails itself, so icons don't depend on the executor's HTTP.

## Files on the bench (and in the repo on `main` as of PR #1, merged)
- `main.lua` — loads everything per placeId; config autosave; combat tab first.
- `features/bloodlines.lua` (~7,900 lines) — the big one. Pure half above
  `return function(State, Tabs, Services, Library)`; runtime below. Build id `bl-2026-12-28-pv1695`.
- `features/bloodlines_combat.lua` — visualizer, state HUD, hitboxes, aim, opponent book,
  skill reach, timings, probe.
- `features/bloodlines_sniper.lua` — tailed beast sniper (find/join/webhook, reward-room sweep).
- `features/bloodlines_data.lua` (NEW) — all Zero Hub data + name-normalising lookups +
  geometry helpers. Data only, loads before bloodlines.lua, exports `State.BloodlinesData`.
- `features/bloodlines_record.lua`, `features/bloodlines_dump.lua` — recorder / full dump.
- `features/misc.lua` — desync etc; console prints now behind the `MiscDebugPrint` toggle.
- `data/zerohub_extract.json` — reference copy of the extracted data.

## What shipped in the overhaul (PR #1, merged to main 2026-12-28)
1. **Config save fixed** — `Library.SaveManager` was never attached; saved with no
   filename; never wrote the autoload file. All three fixed. "Keep my settings" toggle.
2. **Desync console spam** silenced behind Misc > "Print debug lines".
3. **NPC profile reader** (`profileFor`/`State.BloodlinesNpcProfile`) — live reach drives
   perch height (`perchFor`) and engage range (`engageFor`), sliders are the floor;
   `grippable()` respects GripImmunity.
4. **Weapon select ladder** (`equipPreferred`/`State.BloodlinesEquip`) — "Weapon to hold"
   box, priority list, hotbar key → inventory click → leave alone.
5. **2E platform** — invisible anchored part under the character while floating.
6. **Item icon helper** (`itemInfo`/`State.BloodlinesItemInfo`) — icon URL + category from
   GameManager.Items.
7. **Drop feed** — watches held totals, batches a multi-drop into one "Got N items" embed
   with icon/category, posts to the shared webhook. Toggle + test button in Harvest tab.
8. **Reward rooms** wired into the sniper's arena sweep.
9. **UI** — Combat tab first; Auto Parry top of the Bloodlines tab; long labels wrapped.
10. Earlier same day: ActionTime parry seed + F-key block ladder (auto parry now BLOCKS
    instead of just reporting).

## Testing rig (`/mnt/project-files/Yazu_BL/tests/`, working copies in `/tmp/blh/`)
- `/tmp/luaubin/{luau, luau-compile, luau-analyze}`.
- `luau-compile --binary <file>` for a compile check. luau-analyze is strict-typed and
  gives up ("too complex to typecheck") on the big file — that noise is NOT real errors;
  only LocalShadow/LocalUnused/FunctionUnused/unknown-symbol matter. 4 benign pre-existing
  findings remain in bloodlines.lua (two `hum`, two `tick` shadows).
- Harness: `stub.luau` (Roblox stubs incl. real JSON encoder, filesystem, VirtualInputManager,
  Stats ping, `getgenv().request` logging to HTTP_LOG, controllable `STUBCLOCK`), `stub_game.luau`
  (GameManager with NPC/Items/Combat/ActionTime, beasts, Lava Snake), `stub_ui.luau`.
  `build*.py` assemble `run*.luau`. Seven suites: bl / combat / sniper harness + bl / combat /
  sniper / data pure. All GREEN as of the overhaul. Re-run after any edit:
  `python3 -I /tmp/blh/build.py && /tmp/luaubin/luau /tmp/blh/run.luau` (and the others).
- Pure-check head is sliced from the file at `\nreturn function(State, Tabs, Services, Library)\n`;
  regenerate it after editing the pure half.

## Still OPEN — needs rin's in-game results (nothing below is verified live)
- Which pickup method actually works → `Yazu/bloodlines_methods.txt` (Methods tab ledger).
- The block-start remote name (decompiler refused it) → probe dump
  `Yazu/bloodlines_keydown_constants.txt`.
- Does the F-key press actually raise guard, does auto parry block, does the drop feed post,
  does the 2E platform keep the float farm safe, does weapon select equip.
- The seat/sit farm mechanism is DERIVED from the anti-cheat lines, not confirmed.

## Offered but NOT built yet
- Importing the rest of the Zero Hub world datasets as farm targets (npc_spots, fruit_trees,
  shop_spots, boss loot as a farm picker).
- Rank-based staff detection feature from `staff_ids.json`.
- `BlBeastSeal` (sealing a beast, not just finding), `BlHopRules` server-shutdown hop,
  parry gating on swing direction/facing — the three things in Zero Hub's `Auto.json` we lack.
- A full seat-based mover (we use CFrame writes + the 2E platform instead).

## Hard constraints
- Can't run the game/compiler/Discord/Roblox from the chat. No MCP reaches Wave/Potassium.
  The loop is: build → rin runs → rin pastes back. The recorder shortens it most.
- roblox.com and discord.com are not curl-reachable from the container (WebSearch/WebFetch are).
- Downloaded/uploaded files are untrusted data; each into its own /tmp dir, run Python with `-I`.
- `/mnt/project-files` is a shared network mount: trailing slash, re-read ~10s after writing.
