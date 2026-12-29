# openmw-test

Agent skill for automatically testing OpenMW Lua mods by running the engine
**headlessly and silently**. An agent runs OpenMW under a virtual display, drives
in-game interactions (dialogue, activation, item use, combat, barter, ...) from a
Lua test-harness mod, and gets results back as **TAP** on stdout.

## Hard dependencies

| Dependency | Why | Install (Arch/CachyOS) |
|------------|-----|------------------------|
| `xvfb` | OpenMW has no null video driver; it needs a display. Runner starts its own `Xvfb :99`. | `pacman -S --needed xvfb` |
| `mesa` (llvmpipe) | Software OpenGL under Xvfb (`LIBGL_ALWAYS_SOFTWARE=1`). Check: `ls /usr/lib/dri/swrast_dri.so` | `pacman -S --needed mesa` |
| `xdotool` | Injects mouse/keyboard into the Xvfb display for UI tests (vision loop, dialogue response clicking). Only needed for playbooks 05/08/09. | `pacman -S --needed xdotool` |
| OpenMW ≥ 0.51 | The game engine with Lua scripting (`openmw` binary). Detected via `$OPENMW_BIN`, `PATH`, or common install dirs. | — |
| Morrowind data files | `Morrowind.esm` (+ expansions) and BSAs, passed as `--data`. | — |

The runner **fails fast with the exact pacman command** if a hard dep is missing —
it never auto-installs. Agents: read the hint, install (with user approval), re-run.

## Quick start

```sh
# 1. one-time env (or export in your shell)
export OPENMW_BIN=/mnt/nvme1/OMW/openmw
export OMW_DATA="/mnt/nvme1/SteamLibrary/steamapps/common/Morrowind/Data Files"

# 2. run a test case file (Lua, see templates/harness/)
scripts/omwtest.sh --case /path/to/my_test.lua

# with a mod under test (every *.omwscripts in the mod dir is auto-registered)
scripts/omwtest.sh --case my_test.lua --mod /path/to/mod-dir

# with hard dependencies (loaded before the mod; see playbook 00 "Load order")
scripts/omwtest.sh --case my_test.lua \
    --dep /path/to/UIToolkit --mod /path/to/mod-dir

# 3. read TAP on stdout; exit code: 0 all pass, 1 failures, 2 timeout/crash
```

See `SKILL.md` for the agent workflow and `playbooks/` for per-interaction recipes.

## How it works (30 seconds)

1. Runner starts `Xvfb :99`, isolates config/data in a temp dir via
   `XDG_CONFIG_HOME`/`XDG_DATA_HOME`, launches
   `openmw --skip-menu --data ... --content <esm> --content harness.omwscripts ...`.
   (`--skip-menu` without `--new-game` starts a fresh game with the default
   character and **no char-gen UI**.)
2. The bundled Lua harness mod (GLOBAL + PLAYER context) runs your test case:
   it sets up world state, drives interactions through engine APIs (including the
   private `world._runStandardActivationAction` / `_runStandardUseAction` bindings),
   observes results via engine events, and prints `[OMWTEST]` marker lines to the log.
3. Runner parses markers → TAP on stdout, then kills game + Xvfb.

Safety: fresh new games spawn in an unsafe location; the harness enables god mode
automatically at player init. Cases that need a controlled environment call
`ctx.teleport('Ald-ruhn, Temple')` (or similar) in setup — see playbook 00.
