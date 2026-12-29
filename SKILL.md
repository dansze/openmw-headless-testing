---
name: openmw-test
description: >
  Test OpenMW Lua mods automatically by running the engine headlessly. Use when
  asked to test, verify, or debug an OpenMW mod that uses the Lua API — dialogue,
  NPC/object interaction, item use, combat, barter, magic — or to reproduce a
  reported in-game bug. Runs OpenMW silently under Xvfb (no user-facing window),
  drives interactions from a Lua harness, reports results as TAP.
---

# OpenMW Mod Testing (headless)

Automated testing for OpenMW Lua mods. The engine runs under a virtual display,
fully isolated (own config/data dirs in a temp folder), and never touches the
user's real game profile or screen.

## When to use

- Verifying a mod's in-game behavior after code changes (integration level).
- Reproducing a reported bug headlessly.
- Testing interactions: dialogue, activation, item use/equip, combat, spells, barter, doors/lockpicking.

**Unit first.** Pure Lua logic (databases, math, string shaping) belongs in plain
`lua` unit tests with faked `openmw.*` packages — no engine needed. Use this skill
only when the behavior depends on the running engine (events, world state, UI, AI).

## Workflow

1. **Locate prerequisites** (playbook 00): OpenMW binary (`$OPENMW_BIN` or PATH),
   Morrowind data dir (`$OMW_DATA`), deps `xvfb`/`mesa` (and `xdotool` for UI tests).
   If a dep is missing the runner fails with the exact pacman command — surface that
   to the user, get approval, install, re-run.
2. **Write a test case** (Lua file) using the harness API. Copy the structure from
   `templates/harness/README.md` examples. One case = one focused behavior.
3. **Run it**:
   ```sh
   scripts/omwtest.sh --case /tmp/my_case.lua [--mod /path/to/mod-dir] \
       [--dep /path/to/hard-dep-dir]... \
       [--data "$OMW_DATA"] [--esm Morrowind.esm] [--timeout 180]
   ```
   Load order is test-managed and rebuilt per run (ESMs → deps → mods → harness
   last); it never touches the user's OpenMW profile. Cross-mod tests: pass each
   involved mod as `--mod`, API provider first — playbook 00 "Load order".
4. **Read the TAP** on stdout. Exit codes: `0` all pass, `1` failures, `2` timeout/crash.
5. On failure: read `diag` details + the full run log (path printed by the runner),
   fix the mod or the case, re-run. For UI-level failures use the vision loop
   (playbook 09): screenshots land in `<scratch>/userdata/screenshots/`.

## Test case format

```lua
-- returns a table; see templates/harness/README.md for the full ctx API
return {
  name = 'potion smoke',
  setup = function(ctx)
    ctx.teleport('Ald-ruhn, Temple')          -- move to a safe interior
    ctx.addItem('p_fortify_health_s', 1)      -- Standard Fortify Health Potion (vanilla id)
  end,
  tests = {
    { name = 'using potion applies Fortify Health', run = function(ctx)
        local potion = ctx.inventory():find('p_fortify_health_s')
        assert(potion, 'potion in inventory')
        ctx.useItem(potion)
        ctx.wait(30)
        local eff = ctx.activeEffect('FortifyHealth')   -- MGEF record id (case-insensitive)
        assert(eff and eff.magnitude > 0,
               'fortify health active, got ' .. tostring(eff))
      end },
  },
}
```

- A test passes if `run` returns without error; use plain `assert(cond, msg)`.
- `ctx.wait(n)` yields n frames (coroutine-based) — always wait after actions before
  asserting; engine effects are deferred by one frame.
- The runner starts new games in a safe interior (`--start "Ald-ruhn, Temple"`
  default) and the harness enables **god mode** at init. Tests that need real
  damage must call `ctx.godMode(false)` first.

## Playbooks (read the one matching your interaction)

| File | Covers |
|------|--------|
| `playbooks/00-setup.md`     | deps, env vars, runner options, spawn safety, determinism |
| `playbooks/01-headless-run.md` | launch modes, `--script-run` console setup, crash/timeout handling |
| `playbooks/02-state-and-setup.md` | teleport, time, items, globals, disposition, AI packages |
| `playbooks/03-items.md`     | use/equip/drop/place potions, ingredients, weapons, armor |
| `playbooks/04-activation.md` | doors (incl. lockpicking), containers, activators |
| `playbooks/05-dialogue.md`  | open dialogue, topic/condition checks, response observation + clicking |
| `playbooks/06-combat.md`    | player→NPC and NPC→player attacks, `onHit`, health |
| `playbooks/07-spells-magic.md` | casting, active effects/spells assertions |
| `playbooks/08-barter-trade.md` | merchant inventory/gold, restock, trade window via vision |
| `playbooks/09-ui-vision-loop.md` | screenshot→decide→xdotool loop for any UI not scriptable in Lua |

## Key engine facts (verified against OpenMW 0.52 source)

- Fresh game without char-gen UI: `--skip-menu` **without** `--new-game`.
- Interactions are driven via private bindings `world._runStandardActivationAction(obj, actor)`
  and `world._runStandardUseAction(obj, actor, force)` — no input simulation needed.
- Attack/cast = player script writes `self.controls.use` in `onUpdate` (harness does this).
- Dialogue responses cannot be selected via Lua API — use xdotool/vision (playbook 05/09),
  or test the logic downstream of dialogue (MWScript globals, topic conditions).
- Results leave the game as `[OMWTEST]` marker lines in `openmw.log`; the runner converts
  them to TAP. There is no file I/O in the Lua sandbox — don't try to write result files.
