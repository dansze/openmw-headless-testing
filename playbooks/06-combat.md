# Playbook 06 — Combat

## God mode first

The harness starts every run with god mode ON. Any test that asserts on damage or
death must start with:

```lua
ctx.godMode(false)
ctx.wait(2)
```

and restore it afterwards if later tests need safety (`ctx.godMode(true)`).

## Player → NPC (real melee)

```lua
ctx.godMode(false)
local sword = ctx.findItem('sword_iron_short') or ctx.addItem('sword_iron_short', 1)
ctx.useItem(sword)                 -- equip, see playbook 03
ctx.wait(5)

local npc = ctx.npc('bandit_01')
npc:teleport(ctx.player.cell, util.vector3(200, 0, 0), { onGround = true })
ctx.wait(5)                        -- let the NPC load/settle

local function nhealth() return types.Actor.stats.dynamic.health(npc).current end
local h0 = nhealth()
ctx.attack(60)                     -- ~1 s of swinging
ctx.wait(30)
local h1 = nhealth()
assert(h1 < h0, 'npc took damage: %s -> %s', h0, h1)
```

Notes:
- Melee needs **range and roughly facing** the target. If no damage lands, nudge
  the NPC's position (try `util.vector3(150, 0, 0)` … `(250, 0, 0)`) or re-face the
  player with a rotation teleport:
  ```lua
  ctx.player:teleport(cell, pos, { onGround = true, rotation = { x = 0, y = 90, z = 0 } })
  ```
- Stats are accessor functions on the Actor usertype taking the object:
  `types.Actor.stats.dynamic.health(npc).current` (any loaded actor).
  Death: `ctx.types.Actor.isDead(npc)`.
- Attacks are physical swings — a few frames of `controls.use` per swing; pass more
  frames for multi-hit tests.

## NPC → player (AI-driven)

Make the NPC attack on its own with the bundled helper (see playbook 02):

```lua
ctx.godMode(false)
local npc = ctx.npc('bandit_01')
npc:teleport(ctx.player.cell, util.vector3(300, 0, 0), { onGround = true })
ctx.wait(5)
npc:addScript('omwtest/ai_helper.lua', { target = ctx.player, action = 'combat' })

local hit = ctx.waitForEvent('hit', 1800)   -- up to ~30 s for approach + swing
assert(hit, 'player was hit')
assert(hit.successful == true, 'hit connected')
print('damage:', hit.damage.health or hit.damage.fatigue, 'from', hit.sourceType)
```

`hit` event data (player as victim): `{ attacker, weapon?, ammo?, type, strength,
windUp, damage = {health=X} or {fatigue=X}, hitPos, successful, sourceType }`.
Only hits **on the player** are forwarded — for NPC-side damage read their stats.

## Deterministic damage (no physics)

For tests of damage pipelines, armor mitigation, magic absorption, or mods that
hook `Hit`/`onHit`, skip combat entirely:

```lua
ctx.godMode(false)
local h0 = ctx.health()
ctx.applyDamage(15)                -- 15 health, source 'magic' (default)
ctx.wait(10)
local h1 = ctx.health()
assert(h0 - h1 <= 15 and h0 - h1 > 0, 'took some damage: %s -> %s', h0, h1)
-- with armor/absorption the delta is < 15; without it (and no god mode) == 15
```

`ctx.applyDamage(health, fatigue?, source?)` routes through `self._onHit` in the
player script — the same engine path a real hit uses, minus aim/range.

## Death & respawn assertions

```lua
assert(ctx.types.Actor.isDead(npc), 'npc dead')
ctx.wait(30)
assert(ctx.types.Actor.isDeathFinished(npc), 'corpse settled')
```

Player death in tests is usually a bug — if you must test it, expect the
`died` event (forwarded) and the respawn screen; prefer testing NPC death.
