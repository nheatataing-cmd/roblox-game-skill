# Skybreak

A squad battle royale hero shooter for Roblox. Three-player squads drop from a
ship onto an island, loot gear, fight other squads and stay inside a shrinking
ring until one squad is left.

It plays in the same genre as Apex Legends, and it's built from scratch:
original legends, weapons, items, map and UI. No names, characters, art or
layouts are taken from any existing game. That matters on Roblox, because
straight copies get taken down.

## Status, honestly

- **Never run in real Roblox Studio.** It was written in a Linux container
  that can't run Studio. What has been checked: every file type-checks in
  strict mode against the full Roblox API, Selene lints are clean, client and
  server agree on every remote, event, FX kind and attribute
  (tools/check-wiring.py), and 35 unit tests of the game math and map builder
  pass. On top of that, a headless playtest (below) runs the real server and
  client code in a fake engine through full matches: lobby, legend select,
  drop, looting, fights, abilities, healing, knockdowns, revives, banners,
  respawn beacons, the ring, the end screen and back to the lobby. It found
  and fixed a real crash in the drop ship. What it can't tell you: how the
  game feels, whether physics, animation and UI layout look right, and
  anything about performance on real devices. Run the Studio checklist below
  before you trust it.
- **Placeholder audio.** Sounds are the stock `rbxasset://` sounds that ship
  with Roblox, so nothing needs uploading. They sound like it. Swap the ids in
  `src/client/Controllers/Sounds.luau`.
- **Placeholder animation.** Characters use the default Roblox animations
  plus procedural poses for crouch, slide, skydive and downed (in
  `WorldVisuals.luau`). No custom animation assets.
- **Keyboard and mouse only.** No touch or gamepad controls yet.
- **Movement is client authoritative**, as Roblox characters are by default.
  Shooting, damage, loot and abilities are checked on the server, but nothing
  stops a speed hack. If this goes public, add server-side movement checks.
- **No party system.** Squads are formed automatically, and two or more humans
  are always split across at least two squads. Bots fill the empty slots.

## Open it

### Quickest: the prebuilt place

1. Open `Skybreak.rbxl` in Roblox Studio.
2. Optional, for saved progress: publish the place, then Game Settings >
   Security > Enable Studio Access to API Services. Without it the game still
   runs. It prints one warning and progress isn't saved.
3. Press **Play**. In Studio one player is enough to start a match: the lobby
   counts down for 10 seconds, bots fill the other squads, and you're in.
4. To test with more people: Test tab > Clients and Servers > 3 players.

`Skybreak.rbxl` is a build output. After changing code, rebuild it (below)
or sync live with Rojo.

### With Rojo (for editing the code)

```bash
rojo serve
```

Then connect from the Rojo plugin in Studio. Or build a fresh place file:

```bash
bash tools/build.sh
```

`tools/build.sh` runs `rojo build` and then bakes the map into the place with
Lune, so the world shows up in edit mode. Without Lune the map is still built
by the server when the game starts.

### Publishing

Publish from Studio, then in Game Settings set Max Players to 18 to match the
default of 6 squads (`BOT_TARGET_SQUADS` in `Config.luau`). More players just
means more squads and fewer bots.

## What's in it

**Match flow.** Lobby with a firing range, countdown, legend select (each
legend once per squad), drop ship with a jumpmaster, squad skydive in
formation, six ring rounds, last squad standing, then a summary screen with
XP. Matches take around 9 minutes.

**Legends**

| Legend | Role | Passive | Tactical (Q) | Ultimate (Z) |
|---|---|---|---|---|
| VOLT | Skirmisher | Static Step: sprint 8% faster | Arc Dash: short dash | Storm Pylon: zaps enemies nearby for 10s |
| HEX | Recon | Hunter's Mark: enemies you hit are revealed for 3s | Sonar Pulse: reveals enemies in a cone to the squad | Deadeye: see enemies through walls within 140 studs, move 15% faster |
| PATCH | Support | Field Medic: revive 2x faster, heal 25% faster | Heal Drone: heals nearby allies | Supply Drop: care package with high-tier gear |
| BASTION | Anchor | Fortified: take 15% less damage | Barricade: 250 HP cover wall | Aegis Dome: blocks all incoming fire for 14s |
| KESTREL | Scout | Updraft: hold Jump while falling to glide | Jet Burst: blast up and forward | Launch Pad: launches the squad into a redeploy skydive |

**Weapons:** Wasp SMG, Ranger AR, Comet LMG, Mauler Shotgun, Pike DMR, Talon
Sniper, Viper Pistol, Hammer Revolver. Five ammo types, four rarities
(Common, Rare, Epic, Legendary) that improve mag size, reload speed and
recoil, damage falloff, and head and limb multipliers.

**Survival:** armor from 50 to 125 shield by rarity, shield cells and
batteries, syringes and medkits, phoenix kits, frag grenades, ult
accelerants, backpacks.

**Knockdowns and respawns:** downed players crawl and bleed out after 60
seconds unless revived. Dead players drop a death box with their loot and
banner. Teammates have 90 seconds to grab the banner and bring it to a
respawn beacon.

**Movement:** sprint, crouch, slide with downhill momentum, mantling, ziplines,
jump towers that launch you into a redeploy skydive.

**Comms:** smart ping (enemy, loot or location; double tap for danger),
minimap, full map you can click to ping, compass, kill feed.

**Bots** fill empty squad slots. They drop with a random loadout, open supply
bins, fight, revive teammates and move with the ring. They don't pick up
floor loot. Bot accuracy and reaction time are in `Config.luau`.

**Persistence:** level, XP, wins, kills and matches played, saved with
DataStores. Saves are skipped if loading failed, so a DataStore outage can't
wipe anyone's progress.

## Controls

| Key | Action |
|---|---|
| WASD, Space | Move, jump. Hold Space at a ledge to mantle |
| Shift (hold) | Sprint |
| C / Left Ctrl | Crouch toggle / hold. Crouch while sprinting to slide |
| Left mouse / Right mouse | Fire / aim down sights |
| R | Reload |
| 1, 2, mouse wheel | Switch weapons |
| 3 | Holster |
| 4 | Shield cell, or syringe if shields are full |
| 5 | Shield battery, or medkit if shields are full |
| 6 / 7 | Phoenix kit / ult accelerant |
| G | Throw a frag |
| F | Melee |
| X | Cancel healing. On the ship or in a skydive: leave formation |
| Q / Z | Tactical / ultimate |
| E | Interact: loot, open bins and boxes, revive, beacons, ride ziplines |
| T or middle mouse | Ping (double tap for danger) |
| M | Map (click to ping a location) |
| Tab | Inventory |
| Space on the ship | Jump (the jumpmaster drops the whole squad) |
| L | Back to the lobby after you're eliminated |
| H | Hide the lobby controls card |
| F2 | Dev panel (Studio, or the place owner) |

## Integration test checklist

Run these in Studio after any big change. Each line is something that can't
be checked offline.

1. **Boot:** Play. Output shows `[Skybreak] server ready` and no red errors.
2. **Lobby:** you spawn in the lobby, the banner counts down, the controls
   card shows.
3. **Firing range:** grab guns from the racks, shoot the dummies, see damage
   numbers and hit markers. The legend kiosk lets you try abilities.
4. **Legend select:** cards show up, you can pick, bots take the others.
5. **Drop ship:** the camera follows the ship, doors open, Space drops you. In
   a squad with another human, the jumpmaster drops everyone, and X breaks
   formation.
6. **Skydive:** looking down dives faster, looking ahead glides, and you land
   on your feet.
7. **Loot:** E picks up items, supply bins open, armor and backpacks equip,
   Tab shows the inventory, dropping works.
8. **Combat:** shoot bots. Check hit markers, shield-colored damage numbers,
   headshots, reloads, weapon swaps, ADS zoom, sniper scopes, recoil.
9. **Healing:** 4 and 5 heal, X cancels, the progress bar shows.
10. **Abilities:** Q and Z for each legend (use the kiosk or the F2 panel for
    ult charge).
11. **Knockdown:** get downed (F2 > down) and crawl. A bot teammate should
    come revive you.
12. **Banners:** with 3 players in Clients and Servers (two end up on one
    squad), kill one, have the teammate take the banner from the death box
    and use a beacon. The dead player sees the countdown and drops back in.
13. **Ring:** it shrinks on schedule, the wall is visible, and standing
    outside tints the screen and hurts.
14. **Movement:** slide downhill keeps speed, mantle onto ledges, ride a
    zipline, use a jump tower.
15. **End of match:** last squad standing wins, the summary shows XP, and
    "Back to lobby" works. Leave and rejoin to check that XP saved (needs API
    access).

## Code layout

```
src/
  shared/            ReplicatedStorage.Shared
    Config.luau      every tuning number in one place
    Defs/            weapons, items, legends, rarity
    Logic/           pure math: damage, ring, inventory, loot tables
    Map/             map layout data and the builder that makes the parts
    Net.luau         list of every remote; asking for an unknown one errors
    Util/            Signal, Trove, RateLimiter, Validate
  server/            ServerScriptService.Server
    Main.server.luau boots the services in order
    Services/        21 services: Match, Squads, Combatants, Weapons, Damage,
                     Knockdown, Respawn, Loot, Inventory, Ring, DropShip,
                     Abilities, Bots, PlayerData, Lobby, Pings, ...
  client/            StarterPlayerScripts.Client
    Controllers/     state, camera, movement, weapons, abilities, effects,
                     interaction, world visuals, sounds
    UI/              HUD, map, menus (all built in code)
  character/         empty Health script that turns off default regen
tests/run.luau       unit tests (Lune)
tests/sim/           headless playtest: a fake Roblox engine that runs the
                     real scripts (see "Headless playtest")
tools/               build, checks, map baking
```

The server is authoritative for everything except character movement. The
client predicts hitscan shots for responsiveness, and the server re-checks fire
rate, ammo, muzzle position, range, line of sight and whether the hit is
plausible before applying damage. Every client request goes through a rate
limiter and type validation.

The ring and drop ship are never replicated as parts. The server publishes
their parameters as attributes on `ReplicatedStorage.MatchState`, and each
client draws them from the shared server clock.

## Checks

```bash
bash tools/check.sh
```

This runs, in order: luau-lsp type checking and lints, Selene, the
cross-service call check, the server/client wiring check, the unit tests and
two headless playtests (a solo match and the respawn scenario). It takes
about 40 seconds. It needs `rojo`, `luau-lsp` and the Roblox definitions file
(`globalTypes.None.d.luau` from the luau-lsp repo, passed in `ROBLOX_DEFS`).
Selene and Lune are optional and get skipped if they're missing; `SIM=0`
skips the playtests. Selene downloads the Roblox API on its first run to make
`roblox.yml`.

## Headless playtest

`tests/sim/` is a small fake Roblox engine written for Lune. It loads the
place Rojo builds, starts the server Script, adds players whose LocalScripts
run in their own context, and plays a match with a scripted player that only
uses what a real player has: keys, mouse movement and clicks on visible
buttons. Time is virtual, so a 10 minute match takes under two minutes and
every run with the same seed plays out the same way.

```bash
rojo build default.project.json -o build/sim.rbxl
rojo sourcemap default.project.json -o build/sourcemap.json
lune run tests/sim/run.luau build/sim.rbxl --sourcemap build/sourcemap.json
```

Useful options: `--matches 3` plays several matches back to back,
`--scenario respawn` adds human teammates who revive you, carry your banner
and use a beacon, `--live` behaves like a live server instead of Studio,
`--puppets 3 --leave-at 90` adds players and has one quit mid-match,
`--immediate` switches signals from deferred to immediate, `--seed`,
`--trace 5`, `--net Skydive`, `--profile`, `--echo`. The full list is at the
top of `tests/sim/run.luau`.

It reports what Studio would print in red, plus things Studio stays quiet
about:

- script errors, with the game file and line
- remote payloads Roblox would mangle: mixed or sparse tables, functions,
  Instances the other side can't see
- infinite `WaitForChild` yields
- Heartbeat or RenderStepped handlers that yield (the next frame re-enters
  them while they're suspended; this is how the drop ship crash was found)
- values data stores can't save
- engine API misuse: `SetNetworkOwner` on anchored parts, `LoadAnimation`
  before the character is in the game, `RenderStepped` on the server, and so on

What it is not: Roblox. Physics is crude (humanoids walk, fall, jump and land;
there are no real collisions or joints), nothing renders, attribute and
property changes reach clients instantly while remote events take 50 ms, and
GUI layout is a rough estimate. So it finds crashes and broken flows, not
"this feels bad" or "this button is off screen". Anything it reports as a
simulator gap is a missing piece of the fake engine, not a game bug.

## Tuning

Almost every number is in `src/shared/Config.luau`. Weapon stats are in
`src/shared/Defs/Weapons.luau`, legends in `Defs/Legends.luau`, the map in
`Map/MapLayout.luau`. Set `TIME_SCALE` below 1 to speed up every match timer
while testing.
