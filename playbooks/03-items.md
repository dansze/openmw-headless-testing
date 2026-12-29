# Playbook 03 — Items: use, equip, drop

## Using consumables (potions, food, ingredients)

```lua
ctx.addItem('p_fortify_health_s', 1)
local potion = ctx.findItem('p_fortify_health_s')
assert(potion, 'in inventory')

ctx.useItem(potion)      -- standard use action (same as double-click in inventory)
ctx.wait(30)             -- effects are queued; give them frames to land

local eff = ctx.activeEffect('fortifyhealth')
assert(eff and eff.magnitude > 0, 'fortify health active')
```

- `ctx.useItem(obj)` is `world._runStandardUseAction(obj, player, force=false)`.
  For the player this routes through the real `useItem` window-manager path — the
  exact code a UI double-click would run.
- Assert on **state**, not animation: active effects (`ctx.activeEffect(id)`),
  stats (`ctx.health()` etc.), or inventory counts (consumables decrement).
- Ingredient/alchemical effects show up as active effects with ids like
  `fortifyhealth`, `restoredamage` — check the EFTS/ENAM data of your item if an
  id is surprising.

## Equipping weapons & armor

No equip/unequip binding exists in OpenMW ≤ 0.52 — **equipping IS the standard use
action**:

```lua
local sword = ctx.findItem('sword_iron_short')   -- vanilla-ish id; verify for your data
ctx.useItem(sword)                               -- equips it (CarriedRight if free)
ctx.wait(10)

local types = ctx.types
assert(types.Actor.hasEquipped(ctx.player, sword), 'sword equipped')
-- or inspect slots:
local eq = types.Actor.getEquipment(ctx.player)          -- all equipped items
local inHand = types.Actor.getEquipment(ctx.player, 'CarriedRight')
```

`EQUIPMENT_SLOT` names (from `types.Actor.EQUIPMENT_SLOT`): `CarriedRight`,
`CarriedLeft`, `Ammunition`, `Helmet`, `Cuirass`, `Greaves`, `Boots`, `Shirt`,
`Pants`, `Skirt`, `Robe`, `LeftRing`, `RightRing`, `Amulet`, `Belt`, gauntlets.

- Equipping an occupied slot swaps the item (old one returns to inventory).
- After equipping a weapon, `ctx.attack()` will swing it (playbook 06).

## Drop & place

There is **no Lua binding to drop/place items** — those happen through gameplay
(inventory UI drag, container interaction). The harness still logs the events so
vision-driven tests can assert on them:

- event `dropped {obj}` — fires when an item is dropped (global handler `onDropped`)
- event `placed {obj}` — fires when an item is placed in a container (`onPlaced`)

```lua
-- after driving the inventory UI via vision (playbook 09) to drop an item:
local ev = ctx.waitForEvent('dropped', 120)
assert(ev, 'item was dropped')
```

For pure-Lua tests of mod code that handles drops/places, call the mod's own
functions directly if it exposes them; otherwise use the vision loop.

## Containers

Containers (chests, cabinets) open a UI window when activated — scripting their
contents is done through the Inventory API instead:

```lua
local chest = ctx.objects('chest_01')[1]   -- find by record id in the loaded world
local cInv  = ctx.types.Actor.inventory(chest)
print(#cInv:getAll(), 'items inside')
-- move an item into/out of it (global context):
local item = ctx.findItem('gold_001') or ctx.addItem('gold_001', 5)
item:moveInto(cInv)
ctx.wait(2)
assert(cInv:countOf('gold_001') == 5)
```

`obj:moveInto(dest)` and `obj:remove(count?)` work on any object in the global
context. Note: moving items programmatically does NOT fire `onPlaced`/`onDropped`.
