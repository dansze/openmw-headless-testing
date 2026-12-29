# Playbook 02 — World state & test setup

## Teleporting

```lua
ctx.teleport('Ald-ruhn, Temple')         -- player to interior (origin, on-ground)
ctx.teleport(cellObj, 100, 200, 0)       -- explicit position

-- any object (global context): obj:teleport(cellOrName, pos, opts?)
local npc = ctx.npc('bandit_01')
npc:teleport(ctx.player.cell, util.vector3(200, 0, 0), { onGround = true })
```

- `obj.cell` → current cell object; `obj.position` → x/y/z vector.
- Cells resolve by name string or cell object. Interior names look like
  `'Ald-ruhn, Temple'`; verified safe interiors: `Ald-ruhn, Temple`,
  `Balmora, Temple`, `Vivec, Guild of Mages`.
- **Pitfall**: a name that is not a real interior record silently resolves to the
  *exterior* at position origin (no error). If location matters, assert
  `ctx.player.cell.name` after teleporting.
- Teleporting is queued — wait ≥ 2 frames before asserting position.

## Time

```lua
ctx.advanceTime(1)    -- one hour
ctx.advanceTime(24)   -- one day: merchant restocks, resawns, daily scripts
```

`world.advanceTime(hours)` jumps game time instantly (no waiting). After it, wait a
few frames before asserting time-gated effects.

## Items & inventory

```lua
ctx.addItem('p_fortify_health_s', 2)     -- create + move into player inventory
ctx.countItem('p_fortify_health_s')      -- stacked count
ctx.findItem('p_fortify_health_s')       -- one instance object (or nil)
ctx.removeItem('p_fortify_health_s', 1)

local inv = ctx.inventory()              -- Inventory object
inv:countOf(id); inv:find(id); inv:findAll(id); inv:getAll(type?)
```

- Vanilla potion ids use the `p_` prefix (e.g. `p_fortify_health_s` = Standard
  Fortify Health Potion). Find ids for your data files by scanning ALCH records in
  the ESM (first NAME subrecord of each ALCH record is the id).
- Objects not yet loaded (unloaded cells) are invisible to `ctx.objects()` —
  teleport them near the player or load their cell first.

## MWScript globals

```lua
local g = ctx.globals()        -- live table: world.mwscript.globals
assert(g.gMyQuestStage == 10)
g.gMyCounter = (g.gMyCounter or 0) + 1
```

This is the main way to assert that mod scripts ran their MWScript side effects
(dialogue result scripts, quest stages, global flags).

## Disposition & gold

No Lua binding exists for disposition — change it via console pre-state
(`--script-run` file: `ModDisposition 20`) or through in-game actions (crime,
dialogue). Merchant/player gold IS scriptable:

```lua
local types = ctx.types
types.Actor.getBarterGold(ctx.player)     -- current gold pool
types.Actor.setBarterGold(ctx.player, 5000)
```

## Making NPCs act (no UI involved)

The harness ships `omwtest/ai_helper.lua` (registered as CUSTOM). Attach it to any
NPC/creature from a case:

```lua
local npc = ctx.npc('bandit_01')
npc:teleport(ctx.player.cell, util.vector3(300, 0, 0), { onGround = true })
ctx.wait(2)
npc:addScript('omwtest/ai_helper.lua', { target = ctx.player, action = 'combat' })
-- or action = 'pursue'
```

The helper runs in the NPC's local context and calls `_startAiCombat(target)` /
`_startAiPursue(target)`. The NPC then walks up and attacks on its own. Verify with
the player `hit` event (playbook 06).

For more exotic AI (follow, escort, travel), write your own helper the same way:
a CUSTOM-tagged script that calls `self._startAiFollow(...)` etc. in `onInit`.

## Pre-state via console commands

For things with no Lua API (disposition, faction rank, spell known flags), pass a
console file:

```sh
scripts/omwtest.sh --case case.lua --script-run prestate.txt
# prestate.txt — one console command per line:
#   modpcgold 5000
#   set gMyQuestStage = 10
#   mksp "Fireball" 1
```
