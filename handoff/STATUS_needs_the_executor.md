# What needs the executor, in one pass

Rewritten 2026-12-29 after the overnight session on rin's own client. The old
version of this file listed fourteen unproven things. Most of them have now
been run. What follows separates **proven on his client** from **still
unproven**, because a list that mixes the two is worse than no list.

## Proven on rin's running client

Each line is a reading taken off his machine, with the build that produced it.

| what | the reading | build |
|---|---|---|
| Reload in place | Unloads and restarts in the same Roblox session, no relaunch, nothing clicked in Wave. | PR 51 onward |
| Self-check | `features loaded: 22, failed: 0`, 25 pages, 802 controls, no empty pages. | d16 |
| Substitution cooldown | `Settings folder found: true`, 48 children, `SubCooldown value present: true`, `seconds left: 0`. The sum the dodge leans on evaluates. | d12 |
| Server age | `ServerAge: 905 seconds`, `ServerName: Fantastic Sense`, region New York. The game publishes it; the hub reads it. | d16 |
| Boss Farm moving | **21,254 studs over 120 s**, and it fought: Frostarossa taken 194 → 33 HP. | d16 |
| Item Farm moving | **24,221 studs over 120 s**, walking between remembered spots. | d16 |
| Item teleport | Moved 1,501 studs and landed within 20 of the target. | d16 |
| Webhook delivery | `HTTP 204`, and **rin confirmed a session report arrived in his channel**. | d16 |
| Game icons | 4,462 images at 530 distinct asset ids swept off the live GUI. | d16 |
| Boss census | 10 bosses with raw HP, state and how long down. Redraws from the watch. | d16 |
| Life force | Reads **45** off `HUD.LifeForce.Value`. Guard on, floor 25. | d16 |
| Bank | **8 inventory items readable** by the name `insertToBank` wants. | d16 |
| Shops | The picked shop lists **44 items** out of GameManager. | d16 |
| Sell price | Chakra Fruit prices at 100 unmodified, with the reason stated. | d16 |
| Staff watch | 119 ids loaded, 3 players present, nobody flagged. | d16 |
| Force field | **`carrying a force field right now: true`** — the read works and is the game's own test. | d16 |
| Feature cleanups | `cleanups held: 3, swept from a previous run: 0`; 503 per-frame connections counted. | d16 |
| Staff friends and followers | `staff friends: true, server followers: true`, 7 players checked, 3 friend lookups failed and were reported as failed. | d17 |
| The chakra sit remote | Travelled 7,913 studs, `sit true`, root anchored, `result: sat`. The refusals happen when he is already anchored at the point. | d17 |
| Idle shelter engaging | `a test is running: false (BL_FruitRoam)` with the toggle on, `he has not moved for 101s`, and a force field held with 0 losses. | d18 |
| The finisher chain | `finisher called 2, grip tried 1, Grip fired 3, the game confirmed 1`, and `Settings.Gripping` reads `None`. Every link verified. | d21 |
| The item tally | `the inventory snapshot holds 8 distinct item(s)`, read through the Loadout GUI, matching the bank's eight. | d25 |
| What the harvest collects | `collect attempts: 2 succeeded, 0 failed`, objects verified gone, inventory unchanged: those objects grant no inventory item. | d25 |
| Boss kills counted | `bosses killed: 1`, `targets that left the world: 1, counted as kills: 1`, after taking The Frosted Barbarian 307 HP to 5. | d21 |

## Corrected

- **Sitting at a chakra point and the force field.** The 2026-12-29 note here
  said sitting does not grant one, on the strength of a d16 reading. That
  reading was taken on a sit the server had refused (`sit false`), so it
  measured nothing. On d17, the one run where the sit went through, he went
  from no field to carrying one. rin was probably right. It has not been
  measured cleanly yet, because every run since has found him already
  protected, which is the good problem to have.

## Still unproven, and why

| what | how to tell | why it is unproven |
|---|---|---|
| A clean force-field measurement | A sit taken while he is unprotected. | Every run since d17 has found him already carrying one. |
| Drop scanner finding a drop | A fruit or trinket in the server, then `reachable` above zero and a `taken`. | d16 swept 22,063 instances and found none, and the server answered `says none` for fruits. Nothing to find is not the same as not finding. |
| How far "Nearby" reaches | The furthest-find figure on the drop card, after a night. | Nothing in the client states the radius, so it has to be measured. |
| A harvest that yields an item | A collect of something that is actually loot, not a training object. | Every object the farm has reached -- Training Bells, Sealing Bells, Gloweed, Seaweed, Ghostly Bracelet -- grants nothing to the inventory. |
| Bank deposit and withdraw | A deposit that answers with a bank figure rather than `false`. | The slots read; no deposit has been sent. |
| A sale | `SellTrinket` answering true at a merchant. | Needs him standing at a merchant, which no run has done. |
| A purchase | An item appearing after `buy<Shop>ShopItem`. | The remote answers nothing, so only his inventory can confirm it. |
| Eating a fruit | Life force rising after `Consumed`. | He held none on d16: `0 Chakra Fruit, 0 Life Up Fruit`. |
| Five boss coordinates | The village surveys. | Barbarit The Rose, Frostarossa, Lava Snake, Lavarossa, The Ringed Samurai. Roblox streams in only what is near. |
| Arkoromo Shadow, The Scarlet Slowcoach | Their live positions. | Both measured at Y = 10000 exactly, which is where a game parks a template. |
| Card placement | Eyes on the pages. | Card counts are checked on the bench; which column they land in is not. |

## Solved since the last version of this file

- **Zone icons.** The old note said no name-to-picture table exists for zones.
  It does: `GameManager.TeleportLocations[<name>].ID`, found by walking the
  live GUI to `TravelFrame.LocationImage` and reading the assignment back into
  the decompile. All 24 destinations plus four village crests (PR 70).
- **Boss Farm and Item Farm moving.** Both were "has never been seen to move
  the character". Both now move tens of thousands of studs.
- **Webhook delivery.** Confirmed by rin in his own channel.

## Faults 14 to 17, found overnight on 2026-12-29

14. The idle shelter read "any farm toggle is on" as "a test is running" and
    stood down. He sleeps with Fruit Roam on, so it never engaged. It judges
    by whether anything is actually moving him now.
15. The boss farm looked like it never killed anything. It does; see 16 and 17.
16. The grip block kept its own settings lookup with two of the four homes,
    which is fault 6 in a second place.
17. `dropSession.bosses` was declared, published, carried into the webhook and
    printed by the check, and nothing ever wrote to it. Then the first rule
    written for it -- health at or below zero -- turned out never to happen on
    this build, because a dead model is removed from the world with its last
    replicated health still showing.

## Faults 18 and 19, found the same night

18. The session item tally lived inside `dropTick`, behind `BL_DropFeed`,
    which is the Discord notification toggle. With the feed off nothing was
    ever counted however much was collected.
19. Once counting, the tally read `_G.v.Inventory` and `_G.v.Loadout`, which
    exist on this build and carry nothing, while the bank read eight items off
    the Loadout GUI in the same run. Two readers of one thing; one of them
    worked. It falls through to the working door now and says which door it
    used.

Also deleted `tests/run_repro.luau`, a scratch file from 2026-12-28 generated
by no script here, which had been failing on a missing `Fire` method the whole
time: the sweep printed its last line of output and never read its exit code.
That was a hole in how the results were being read, not in the hub.

## The thirteen faults found on 2026-12-29

Kept because the pattern matters more than the list: twelve of the thirteen
were the same shape, wired and compiling and doing nothing.

1. `BL_AvoidPlayers` on by default parked the farm on the first passer-by.
2. The lift dodge wrote a position once with nothing holding it; gravity undid
   it inside a second of a 1.5 second hold.
3. `BLD_ReturnAfter` returned to the exact spot the attack was aimed at.
4. Fruit roam read only self-learned spots while 175 surveyed trees sat unread.
5. The game's own Substitution was unknown to the hub.
6. `getSettings` has two halves and the hub checked one.
7. The staff watch did not exist. `D.isStaff` had no callers.
8. `check_sense.py` allow-listed `StaffIds` with a reason that was true of the
   name and false of the fact, which hid fault 7.
9. `BUILD.TrinketsFunction` was declared and never called -- the schematics
   and eyes rin asked for.
10. Every feature's cleanup function was thrown away by `safeLoad`, which is
    the 2 FPS.
11. The bank, selling and the shops were never built.
12. A multi dropdown's set-shaped default selected nothing, twice.
13. `SessionStats.bosses` is a tally, not a count, and subtracting one from
    another threw mid-run.

Each class now has a check that bites, and each check was run against a
planted fault before it was trusted.
