# Playbook 08 — Barter & trade

## What's scriptable vs UI

- **Scriptable**: merchant inventory, gold pools (player + merchant), restocks via
  time.
- **UI only**: the trade window (browsing, buying, selling) — open it with
  `ctx.activate(merchant)` and drive it with the vision loop (playbook 09).

## Finding a merchant

Merchants are NPCs whose **class** offers barter services (verified in vanilla
data): `Pawnbroker` (buys/sells everything), `Trader Service`, `Bookseller`,
`Clothier`, `Smith`, `Publican`, plus `*Service` classes (alchemist, healer, …).

Verified vanilla merchant ids include: `allding` (pawnbroker), `galtis guvron`
(pawnbroker), `athor belden`… pick one near your test cell or teleport it in:

```lua
local m = ctx.npc('allding')          -- pawnbroker: full barter
assert(m, 'merchant loaded — teleport a merchant into the player cell if nil')
```

(There is no Lua getter for "services offered" — use known ids, or check that the
NPC's class record has service bits via your data files.)

## Gold & inventory state

```lua
local types = ctx.types

types.Actor.getBarterGold(ctx.player)        -- player gold
types.Actor.setBarterGold(ctx.player, 1000)  -- fund the test

local mInv = types.Actor.inventory(m)        -- merchant's stock
print(#mInv:getAll(), 'items in stock')
assert(mInv:countOf('p_restore_health_b') > 0, 'merchant sells health potions')
```

## Test pattern: buy via vision, assert via state

```lua
-- setup: fund player, position merchant
types.Actor.setBarterGold(ctx.player, 1000)
m:teleport(ctx.player.cell, util.vector3(250, 0, 0), { onGround = true })
ctx.wait(5)

-- open the trade window (activating a merchant opens dialogue; the agent then
-- picks the Barter topic via vision — playbook 09)
ctx.activate(m)
ctx.wait(10)
assert(ctx.uiMode() == 'Dialogue', 'dialogue with merchant open')

-- AGENT: screenshot, click "Barter" topic, pick an item, confirm purchase.
-- The case waits for the trade window to close and asserts the result:
ctx.waitForEvent('dialogueResponse', 3600)   -- or wait until uiMode leaves Trade
ctx.wait(10)

local gold = types.Actor.getBarterGold(ctx.player)
assert(gold < 1000, 'player paid for the item, gold=' .. gold)
assert(ctx.countItem('p_restore_health_b') >= 1, 'item received')
```

## Restock & daily mechanics

```lua
ctx.advanceTime(24)
ctx.wait(5)
-- merchant stock/gold resets per game rules; assert restocked items if relevant
```

## Gotchas

- Trade prices depend on mercantile skill and disposition — don't assert exact
  prices unless you fix both (disposition via `--script-run` console pre-state).
- The player must be able to **see** the merchant for dialogue; keep them in the
  same cell within a few hundred units.
- Selling works symmetrically: put items in the player inventory first, then drive
  the sell side of the trade window and assert `ctx.countItem(id)` decreased and
  gold increased.
