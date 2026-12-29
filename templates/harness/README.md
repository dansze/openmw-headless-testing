# OMWTest harness — test case API

A **test case** is a plain Lua file passed to `scripts/omwtest.sh --case FILE`.
It returns a table:

```lua
return {
  name = 'optional human-readable case name',
  setup = function(ctx) ... end,   -- optional; runs once before tests (same frame budget as a test)
  tests = {
    { name = 'short description', run = function(ctx) ... end },
    { name = 'another',           run = function(ctx) ... end },
  },
}
```

- A test **passes** if `run` returns without error. Use plain `assert(cond, "msg")`.
- Every test runs in a fresh coroutine with a frame budget (~900 frames ≈ 15 s at 60 fps).
  Exceeding it fails the test. Long waits need repeated smaller `ctx.wait(n)`.
- Tests must call `ctx.wait(n)` to yield frames — pure-Lua busy loops hang the run.
- The harness enables **god mode** before setup (fresh new games spawn in an unsafe
  cell). Call `ctx.godMode(false)` at the top of a test that needs real damage.

## ctx reference

| Call | Returns / does |
|------|----------------|
| `ctx.wait(n)` | yield `n` frames (default 1) — always wait after actions before asserting |
| `ctx.player` | player object (`GameObject`) |
| `ctx.world`, `ctx.types`, `ctx.core`, `ctx.util`, `ctx.vfs`, `ctx.async` | engine packages (global context) |
| `ctx.events` | table of `{type, frame, data}` — harness event log (see below) |
| `ctx.globals()` | live MWScript global variables table (`world.mwscript.globals`); read `g[id]`, write `g[id] = v` |
| `ctx.objects(recordId)` | loaded world objects with that record id |
| `ctx.npc(recordId)` | first loaded NPC with that record id, or nil |
| `ctx.inventory()` | player Inventory: `:getAll(type?)`, `:countOf(id)`, `:find(id)`, `:findAll(id)` |
| `ctx.countItem(recordId)` | count in player inventory |
| `ctx.findItem(recordId)` | one inventory instance object, or nil |
| `ctx.addItem(recordId, count=1)` | create + move into inventory; returns the object |
| `ctx.removeItem(recordId, count=1)` | remove up to `count` instances |
| `ctx.teleport(cellName, x=0, y=0, z=0)` | teleport player (onGround); position optional for interiors |
| `ctx.waitForEvent(type, timeoutFrames?)` | wait until a logged event of `type` appears; returns its `data` or nil |
| `ctx.advanceTime(hours)` | advance game time |
| `ctx.activate(obj)` | standard activation action (same as pressing E on the object) |
| `ctx.useItem(obj, force=false)` | standard use action (drink potion, eat, equip weapon/armor…) |
| `ctx.equip(obj)` | alias of `useItem` for equipment |
| `ctx.attack(frames=30)` | player swings weapon ~N frames (needs weapon equipped + stance handled) |
| `ctx.applyDamage(health, fatigue?, source?)` | deterministic self-damage via `_onHit` — no combat physics; tests damage/onHit pipelines (`source`: `melee`/`ranged`/`magic`) |
| `ctx.cast(spellId)` | one cast attempt of the given spell (selects it, casts, resets stance) |
| `ctx.godMode(on=true)` | toggle god mode on/off |
| `ctx.screenshot()` | trigger screenshot → `<workdir>/userdata/screenshots/*.png` |
| `ctx.uiMode()` | top UI mode name (`""`, `"Dialogue"`, `"Inventory"`, …) — 1-frame latency |
| `ctx.health() / ctx.magicka() / ctx.fatigue()` | current dynamic stat values |
| `ctx.activeEffect(effectId, arg?)` | active magic effect (`.magnitude`, `.id`, `.name`) — empty (magnitude 0) when absent, never nil. `effectId` = MGEF record id (`FortifyHealth`, `FireDamage`, …): case-insensitive but exact spelling (no spaces); attribute/skill-targeting effects take the name as `arg` |
| `ctx.isSpellActive(spellId)` | bool |
| `ctx.dialogueRecord(npcIdOrObj)` | the ESM::Dialogue **topic** record for that NPC: `.id`, `.name`, `.infos[]` (each DialInfo has `.id`, `.text`, `.resultScript?`, `.conditions[]`); nil if none. Other types: `ctx.core.dialogue.{journal,greeting,persuasion,voice}.records[id]` |

Raw engine access is always available through `ctx.world` / `ctx.types` / `ctx.core`
(e.g. `world._runStandardActivationAction(obj, ctx.player)`), when the helpers are not enough.

## Event log (`ctx.events`)

Entries `{type=..., frame=..., data=...}`:

- Global engine events: `newGame`, `ready`, `activate {obj, actor}`,
  `useItem {obj, actor, force}`, `dropped {obj}`, `placed {obj}`.
- Player-side (forwarded from the player script): `hit` (attacker/weapon/damage/successful),
  `dialogueResponse` (actor/type/infoId/recordId), `applyMagicEffects`, `died`.

Example — assert an NPC hit landed:

```lua
ctx.attack(40)
local hit = ctx.waitForEvent('hit', 120)
assert(hit and hit.successful == true, 'expected a successful hit')
```

(`waitForEvent` returns the event's `data` table directly; the full log stays in
`ctx.events` for post-mortem inspection.)

## Notes & gotchas

- Effects of `activate`/`useItem` apply **next frame** (actions are queued) — wait ≥ 2 frames.
- There is no Lua API for selecting dialogue responses; see playbooks 05 and 09
  (xdotool/vision loop). You *can* inspect topics/conditions via `ctx.core.dialogue`.
- No equip/unequip bindings exist in OpenMW ≤ 0.52 — equipping is the standard use action.
- To make an NPC act (attack/pursue) without UI: attach the bundled helper from a
case — `npc:addScript('omwtest/ai_helper.lua', { target = ctx.player, action = 'combat' })`
(it is registered as CUSTOM in the generated harness.omwscripts; see playbook 03).
- Inventory `:find(id)` returns one instance; use `:countOf(id)` for stacked counts.
- `util.loadCode` compiles your case with the global script's environment, so
  `require('openmw.*')` works inside cases too (but prefer the ctx fields).
