# Playbook 00 — Setup, environment, spawn safety

## Prerequisites

Hard dependencies (the runner checks each and fails with the exact pacman command):

| Package | Why |
|---------|-----|
| `xvfb` (`Xvfb`) | OpenMW has no null video driver; it runs on a virtual display |
| `mesa` (llvmpipe) | software GL rendering for the virtual display |
| `xdotool` | only needed for UI/vision tests (playbook 09) |

OpenMW itself: `$OPENMW_BIN` or `openmw` on PATH. Data files: `$OMW_DATA` or the
default Steam path. The runner never installs anything — surface its error to the
user, get approval, install, re-run.

## Environment variables

| Var | Meaning | Default |
|-----|---------|---------|
| `OPENMW_BIN` | OpenMW binary | `openmw` on PATH, else `/mnt/nvme1/OMW/openmw` |
| `OMW_DATA` | Morrowind data dir (contains `Morrowind.esm` + BSAs) | error if unset |
| `OMW_DISPLAY` | Xvfb display number | `99` |
| `OMWTEST_CACHE` | navmesh cache dir | `~/.cache/omwtest` |

## Runner options

```sh
scripts/omwtest.sh --case /tmp/case.lua \
    [--mod DIR]...         # repeatable; mod dir(s) under test (auto-registered)
    [--dep DIR]...         # repeatable; hard dependencies of the mod(s), loaded
                           # before them (see "Load order" below)
    [--data DIR]...        # extra data dirs (vanilla data comes from $OMW_DATA)
    [--content NAME]...    # extra --content entries (ESM/ESP/LST paths in VFS)
    [--esm NAME]           # main ESM (default Morrowind.esm)
    [--save FILE]          # load a save file instead of a fresh new game
    [--script-run FILE]    # console command file executed at startup
    [--seed N]             # random seed (default 20240101 — always fixed)
    [--timeout SECS]       # wall-clock kill (default 180)
    [--display N]          # Xvfb display number (default $OMW_DISPLAY or 99)
    [--start NAME]         # start cell for new games (default 'Ald-ruhn, Temple';
                           # '' disables). Must be an exact interior cell name.
    [--openmw BIN]         # OpenMW binary (default $OPENMW_BIN or PATH)
    [--keep]               # keep the scratch dir (prints its path)
```

Every run is isolated in a temp dir: `XDG_CONFIG_HOME`/`XDG_DATA_HOME` overrides,
own screenshots dir. The user's real profile and screen are never touched.

Data dirs must contain the game's `.bsa` archives — the runner auto-detects them
and passes them as `--fallback-archive` (vanilla expansions first, then others;
OpenMW does NOT index BSAs found in data dirs on its own).

Navmesh cache: OpenMW rebuilds a navmesh DB per userdata dir (minutes under
llvmpipe). The runner keeps one at `$OMWTEST_CACHE/navmesh.db`
(default `~/.cache/omwtest/navmesh.db`) and shares it across runs — the first
run of a new data set is slow, later ones are fast.

## Load order (test-managed)

Every run assembles its own load order from scratch inside the temp workspace —
the runner never reads or writes the user's OpenMW profile, so a test run can't
affect (or inherit) the user's normal mod configuration. Fixed tiers, in order:

1. main ESM (`--esm`, default `Morrowind.esm`)
2. first-party expansion ESMs — `Tribunal.esm`, `Bloodmoon.esm` auto-detected in
   the data dirs (no current version of the game ships without them)
3. hard deps — `--dep DIR...`, flag order (alphabetical within a dir)
4. mods under test / integration mods — `--mod DIR...`, flag order (alphabetical
   within a dir)
5. harness manifest — always last, highest priority (its player script must win
   the per-frame `controls.use` takeover over any mod's player script)

The runner prints the resolved order on stderr: `omwtest: load order: ...`.

- **Default run** = ESMs + hard deps + one `--mod`. Nothing else — no other mods
  from the user's profile leak in.
- **Integration tests**: pass every involved mod as `--mod`, ordered by the
  depending side — the API-providing mod loads earlier, the mod that depends on
  it later (e.g. testing follower-utils against Follower Detection Util:
  `--mod .../FollowerDetectionUtilOpenMW --mod .../follower-utils`).
- **Compat tests**: the working order is often unknown — try both orders by
  reordering the `--mod` flags and re-running; compare TAP + `openmw.log`.

**Finding a dep's path**: read the mod's manifest header / README for declared
dependencies, then locate it on disk. The user's profile data dirs (the
`.../data=` lines in `~/.config/openmw/launcher.cfg`) are a fast read-only
reference — never modify that file; pass what you find via `--dep`.

## Launch modes

- **Default**: `--skip-menu --new-game` → default character, no char-gen UI, fresh world.
- `--save FILE` → copies the save into isolated userdata and uses `--load-savegame`
  (no new game, no skip-menu).
- `--script-run FILE` → file of **console commands** (in-game console syntax, one
  per line), executed once when the game starts running. Useful for pre-state:
  ```
  tcl                 ; god mode (harness also does this)
  modpcgold 5000      ; give gold
  set gMyQuestStage = 10
  ```

## Spawn safety

A fresh game spawns on the main road outside Vivec — bandits and ambient damage
are possible. The harness defends automatically:

1. **God mode ON** at player init (`debug.toggleGodMode()`). Tests needing real
   damage call `ctx.godMode(false)` first (playbook 06).
2. **Safe start cell**: the runner passes `--start "Ald-ruhn, Temple"` by default
   (override with `--start NAME`, disable with `--start ''`). A small peaceful
   interior means fast scene build under llvmpipe and no spawn-cell hazards.
3. **Teleport** to other cells in setup — verified peaceful interiors:
   ```lua
   ctx.teleport('Ald-ruhn, Temple')
   ctx.teleport('Balmora, Temple')
   ctx.teleport('Vivec, Guild of Mages')
   ```
   **Pitfall**: a cell name that does not exist as an interior record silently
   falls back to the *exterior* at position origin (no error). After teleporting,
   assert `ctx.player.cell.name` if location matters.

To find valid cell names for custom data files: dump CELL records from the ESM
(`esmtool dump -t CELL file.esm | grep -B1 Interior`) and use the exact `Name:`.
Watch for near-misses: 'Vivec, Temple' does NOT exist — Vivec's Mages Guild
cell is 'Vivec, Guild of Mages'.

## Determinism

- The runner always passes `--random-seed` (default `20240101`), so runs are
  reproducible by default; override with `--seed N`.
- Frame-based waits (`ctx.wait`) are deterministic at a fixed FPS; wall-clock
  timing is not. Assert on game state, never on real time.
