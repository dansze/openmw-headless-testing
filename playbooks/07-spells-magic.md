# Playbook 07 — Spells & magic

## Giving the player a spell

A fresh character only knows race/class spells. `setSelectedSpell` **throws if the
actor doesn't know the spell**, so grant it first with console pre-state
(playbook 02):

```sh
scripts/omwtest.sh --case case.lua --script-run spells.txt
# spells.txt:
#   mksp "fireball" 1        # learn spell by id (vanilla ids are lowercase, e.g. fireball)
#   modpccastcost 0          # optional: free casting for determinism
```

Or check what's known in-case before casting:

```lua
local types = ctx.types
for id, sp in pairs(types.Actor.spells(ctx.player)) do print(id) end
```

## Casting

```lua
ctx.cast('fireball')      -- selects the spell, one cast attempt, resets stance
ctx.wait(30)

assert(ctx.isSpellActive('fireball'), 'spell active on player')
local eff = ctx.activeEffect('FireDamage')    -- fireball deals FireDamage (see MGEF ids below)
print('mag:', eff and eff.magnitude)
```

`ctx.cast(id)` runs in the player script: `setSelectedSpell` → Spell stance → one
frame of `controls.use` (exactly one cast attempt). Casting costs magicka — assert
the drop with `ctx.magicka()` if relevant.

- Targeted spells need a target in range; self/area spells work anywhere.
- A failed cast (not enough magicka) simply doesn't apply effects — check
  `ctx.isSpellActive(id)` and treat absence as the failure signal.

## Asserting effects

```lua
-- one effect by id
local eff = ctx.activeEffect('FortifyHealth')
assert(eff and eff.magnitude > 0, 'fortify active')

-- note: getEffect returns an EMPTY effect (magnitude 0), never nil — assert on
-- .magnitude, not truthiness of the object.

-- effects that target an attribute/skill need the second arg:
ae:getEffect('FortifyAttribute', 'strength')   -- case-insensitive

-- all active spells on the player
local types = ctx.types
for id, params in pairs(types.Actor.activeSpells(ctx.player)) do
  print('active spell:', id)
end
assert(types.Actor.activeSpells(ctx.player):isSpellActive('fireball'))
```

**Effect ids** are MGEF *record* ids — CamelCase in the data (`FortifyHealth`,
`FireDamage`, `ResistFire`, `SpellAbsorption`, …). Lookup is **case-insensitive
but exact otherwise**: no spaces, no underscores. There is no generic
"spell damage" effect — damage spells use `FireDamage`/`FrostDamage`/
`ShockDamage`. Dump the full list for your data set:
```sh
esmtool dump -t MGEF <file.esm> | grep 'Index:'
```
Note: iterating `pairs(activeEffects)` prints *display names* ("Fortify Health")
via `tostring` — those are NOT valid ids for `getEffect`.

The `applyMagicEffects` event (forwarded when effects are applied to the player)
is useful for timing-sensitive mods:

```lua
local ev = ctx.waitForEvent('applyMagicEffects', 60)
assert(ev, 'magic effects were applied')
```

## Testing mod magic hooks

If your mod adds spells or hooks spell use:

1. Grant/learn via `mksp` (console) — the spell must exist in a loaded ESM/ESP.
2. Cast with `ctx.cast(id)`.
3. Assert on: active effects, magicka delta, globals set by the mod's script,
   or the `applyMagicEffects` event payload.

For enchantments on items: equip/use the item (playbook 03) and assert the
enchant effect appears while it's in use (`isSpellActive` covers enchantments too).
