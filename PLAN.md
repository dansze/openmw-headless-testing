# Plan: `openmw-test` skill — headless OpenMW Lua-mod testing for agents

## Context

User writes OpenMW Lua mods (alchemy-helper, follower-utils, productive-enterprise in
`/home/dsze/code/mods/openmw`). Current testing = standalone unit tests with faked
`openmw.storage` run under plain `lua` (see `alchemy-helper/test_interface.lua`).

Gap: no way to test **in-game interactions** (dialogue, NPC/object activation, item use,
combat) — those need a running engine. Goal: a pi skill that lets an agent run OpenMW
**headlessly and silently** and follow playbooks for common interaction tests, without
bothering the user.

## Environment facts (verified on this machine)

- OpenMW **0.52.0** binary: `/mnt/nvme1/OMW/openmw` (install dir `/mnt/nvme1/OMW`)
- Vanilla data: `/mnt/nvme1/SteamLibrary/steamapps/common/Morrowind/Data Files`
  (Morrowind/Tribunal/Bloodmoon .esm + .bsa)
- Shipped Lua API docs: `/mnt/nvme1/OMW/resources/lua_api/openmw/*.lua` (LDT-style, match install)
- User's existing API reference: `/home/dsze/code/mods/openmw/docs/openmw-lua-api-reference.md`
- OS: CachyOS (pacman). `lua` + `luajit` present. **Xvfb NOT installed**, **xdotool NOT
  installed**; Mesa llvmpipe (`/usr/lib/dri/swrast_dri.so`) present → software GL under Xvfb
  will work.
- Hard deps (documented in README, runner fails with pacman install hint if missing):
  `xvfb`, `mesa` (llvmpipe), `xdotool` (vision loop + dialogue clicking).
- OpenMW uses SDL/OSG: **no null video driver exists** (checked source) → needs a display.
  CI itself uses Xvfb.

## Verified mechanics (from OpenMW master source, /tmp/omw-src)

### Headless launch
- Linux paths honor `XDG_CONFIG_HOME` / `XDG_DATA_HOME` (`components/files/linuxpath.cpp`)
  → full config/saves isolation per run: `XDG_CONFIG_HOME=$T/config XDG_DATA_HOME=$T/data`.
- CLI (from `openmw --help`): `--data`, `--data-local`, `--content` (**required**; esm/esp or
  omwscripts), `--user-data`, `--skip-menu`, `--new-game`, `--load-savegame <file>`,
  `--script-run <file>` (console commands executed at startup, only when state is Running),
  `--start <cell>`, `--random-seed <n>` (determinism!), `--no-sound`.
- **Char-gen bypass**: with `--skip-menu` and *without* `--new-game`, engine calls
  `StateManager::newGame(bypass=true)` → new game with default character, no blocking UI.
  (`apps/openmw/engine.cpp` ~line 1061: `mStateManager->newGame(!mNewGame)`)
- Video under Xvfb: `LIBGL_ALWAYS_SOFTWARE=1 xvfb-run -a openmw ...` (llvmpipe).
- Log channel: `print()` and `ui.printToConsole()` → `openmw.log` in config dir + stdout.
- Runner manages its own Xvfb on a fixed display (e.g. `Xvfb :99 -screen 0 1280x720x24`) so
  xdotool can target it deterministically (`DISPLAY=:99 xdotool ...`), and kills it on exit.
- **Vision loop**: player script calls `openmw.debug.takeScreenshot()` (same path as F12) →
  PNG written to `<userdata>/screenshots/<timestamp>.png`, exact path logged. Agent with vision
  reads the PNG, decides a UI action, sends it via xdotool (mouse move/click, keys), repeats.
- **Spawn safety**: fresh new game drops player in an unsafe location. Harness default:
  `debug.toggleGodMode()` on start (player context; `tgm` console equivalent) and/or teleport
  to a safe cell before running cases.

### Driving interactions from Lua (test harness mod)
- `world._runStandardActivationAction(obj, actor)` — private binding; runs the object's
  standard activation (NPC dialogue, containers, doors). `mwlua/worldbindings.cpp:301`.
- `world._runStandardUseAction(obj, actor, force)` — private binding; uses an item
  (potion/ingredient/weapon/spell) via `WindowManager::useItem` when actor is player.
  `mwlua/worldbindings.cpp:312`.
- Attack/cast: local/player scripts own `self.controls.use = self.ATTACK_TYPE.Any` for the
  frame; built-in `playercontrols.lua` writes it first (load order), so a **later-loaded**
  player script's `onUpdate` overrides it → real weapon swing / spell cast at target in front.
  Requires stance set (`types.Actor.setStance`) + equipped item + facing (teleport w/ rotation).
- Teleport: `obj:teleport(cellOrName, pos, {rotation=..., onGround=...})`.
- Items: `world.createObject(id, count)` + `GameObject:moveInto(inventory)`; inventory read via
  `types.Actor.inventory(actor):getAll()/countOf()`.
- NPC→player combat: AI interface `StartAIPackage` / console `startcombat <npc>`; observe hits.
- Time: `world.advanceTime(hours)`, `world.setGameTimeScale/setSimulationTimeScale`.
- MWScript state: `world.mwscript.getGlobalVariables()` (read/write),
  `getLocalScript(obj).variables` — mod flags, dispositions via console `moddisposition`.

### Observing (engine events → assertions)
- Global handlers: onActivate, onUseItem, onConsume, onDropped, onPlaced, onTeleported,
  onNewExterior, onSkillUse, onSkillLevelUp, onQuestUpdate, onProjectileHit, ...
- Local/player handlers: onHit (attacker/victim/weapon/damage), onDialogueResponse
  (0.51+; type + info record — already used by follower-utils), onSpellCast, onEquip/Unequip,
  onObjectAdded/Removed, onLevelUp, onKeyPressed...
- Dialogue inspection: `core.dialogue.{topic,greeting,persuasion,journal,voice}.records`
  incl. per-info `conditions` (type/operator/value) → evaluate topic gating *without clicking*.
  UI state: `ui._getUiModeStack()` shows `"Dialogue"` when window open.
- **No API to select a dialogue response** (dialoguebindings are read-only records). Response
  selection headlessly = xdotool key injection under Xvfb (advanced option) or observing
  user-driven responses; mod logic downstream of dialogue is testable by setting the MWScript
  globals/topics the NPC script writes (`TalkedToPc` etc.).

### Ending a run
- `core.quit()` (global/menu context) → clean exit ("Quitting peacefully").
- Runner: wait for DONE marker in log, or timeout → SIGTERM.
- Saves: `openmw.menu.saveGame/loadGame/getSaves` (MENU context) if a baseline save is ever
  needed; console has no `save` command in this build.

## Results format — TAP (user decision)

Harness emits marker lines to log; runner re-emits as TAP on stdout:
```
TAP version 13
1..5
ok 1 - potion use applies Fortify Health effect
not ok 2 - employment topic visible at disposition 70
  ---
  message: topic not in NPC's available topics; conditions: [Disposition Ge 70 -> false]
  ...
ok 3 - door opens on activation
```
- Marker protocol (log): `[OMWTEST] ok <n> - <desc>` / `[OMWTEST] not ok <n> - <desc>` /
  `[OMWTEST] diag <n>: <detail>` / `[OMWTEST] plan <n>` / `[OMWTEST] done`.
- Runner: exit 0 all-pass, 1 any-fail, 2 timeout/crash (emits `Bail out!`).

## Proposed skill layout (new files in this repo)

```
README.md                    # hard dependencies (xvfb/mesa/xdotool + pacman hints), quick start
SKILL.md                     # entry point: when to use, workflow, runner usage, TAP contract
scripts/omwtest.sh           # headless runner: dep check (fail + install hint), own Xvfb on
                             #   fixed display, env isolation, log capture → TAP stdout,
                             #   exit code 0/1/2, timeout, screenshot dir passthrough
playbooks/
  00-setup.md                # deps, OpenMW/data discovery, runner usage, spawn safety
                             #   (god mode / safe teleport), determinism seed
  01-headless-run.md         # launch modes (fresh new game vs save), --script-run setup,
                             #   console command cheat-sheet, timeout/crash handling
  02-state-and-setup.md      # teleport, time control, items in/out of inventory,
                             #   globals/disposition, AI packages
  03-items.md                # use potion/ingredient (use action), equip, drop/place
  04-activation.md           # doors (incl. lock/unlock console + lockpick minigame via vision),
                             #   containers, activators via _runStandardActivationAction
  05-dialogue.md             # open dialogue, assert UI mode, evaluate topic conditions,
                             #   onDialogueResponse observation, response clicking via xdotool/vision
  06-combat.md               # player→NPC (controls.use), NPC→player (AI/startcombat),
                             #   onHit assertions, health checks
  07-spells-magic.md         # cast via stance+use, active effects/spells assertions
  08-barter-trade.md         # merchant inventory/gold APIs (getBarterGold/setBarterGold,
                             #   restock lists), opening trade window via vision loop
  09-ui-vision-loop.md       # general protocol for tests not coverable in pure Lua:
                             #   screenshot → agent decides → xdotool input → repeat;
                             #   covers barter UI, lockpick minigame, alchemy menu, inventory
templates/
  harness.omwscripts         # manifest for the test-harness mod
  harness/global.lua         # GLOBAL: test runner loop, TAP markers, quit
  harness/player.lua         # PLAYER: god-mode/safety init, per-frame drivers (attack/cast),
                             #   event capture, screenshot trigger
```

Harness design: a minimal "test driver" mod registered via `--content harness.omwscripts`
(+ `--data <mod-under-test>`). Test cases = Lua files the agent writes in a scratch dir,
or inline via `--script-run` for console-only checks. Results as `[OMWTEST]` TAP marker
lines (above); runner exits non-zero on FAIL/timeout/crash.

## Reuse

- Existing unit-test pattern: `mods/openmw/alchemy-helper/test_interface.lua` (preload fakes) —
  keep for pure-logic tests; skill should say "unit first, headless only when engine needed".
- API reference doc in mods repo (above) + shipped `lua_api` docs as the API source of truth.
- follower-utils already demonstrates onDialogueResponse capture + MWScript global gating.

## User decisions (round 1)

1. Scope: add barter, lockpick, etc. → playbooks 04 (lockpick), 08 (barter) added; plus a
   general **vision-loop** playbook (09) for UI tests not coverable in pure Lua.
2. Missing deps: runner **fails with pacman install hint** (no auto-install); hard deps
   documented in README.md.
3. Results: **TAP** format.
4. Fresh new game per run; harness handles unsafe default spawn via **god mode and/or
   teleport to safe cell** on startup.
5. Symlink repo into `~/.agents/skills/` when done (final step).

## Steps

- [x] README.md (hard deps + quick start)
- [x] SKILL.md (frontmatter + workflow overview)
- [x] scripts/omwtest.sh runner (dep check → fail+hint; own Xvfb :99; TAP emit; exit 0/1/2)
- [x] templates/ harness mod (omwscripts + global.lua + player.lua, god-mode safety init)
- [x] playbooks 00–09
- [x] Symlink repo → ~/.agents/skills/openmw-test
- [x] End-to-end smoke test: trivial harness that teleports, adds a potion, uses it, asserts
      effect, prints PASS, quits — run under Xvfb on this machine

## Verification

1. Smoke: trivial harness (teleport to safe cell, god mode on, add potion, use it, assert
   active effect, quit) → TAP `ok`, exit 0.
2. Negative test: false assertion → `not ok` line + diag, exit 1.
3. Timeout test: harness never emits done → runner kills after N s, `Bail out!`, exit 2.
4. Dep check: with Xvfb uninstalled (it is) → immediate fail with exact pacman hint, no game start.
5. Vision loop: harness opens dialogue + takes screenshot; agent reads PNG; xdotool clicks a
   response; onDialogueResponse captured in log.
6. Run one real mod check headlessly (e.g. follower-utils topic gate or alchemy-helper init).
