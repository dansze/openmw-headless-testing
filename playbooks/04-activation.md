# Playbook 04 — Activation: doors, locks, activators

## Basic activation

`ctx.activate(obj)` runs `world._runStandardActivationAction(obj, player)` — the
exact code path as pressing the activate key on the object. The harness also logs
an `activate {obj, actor}` event.

```lua
local door = ctx.objects('door_wooden')[1]   -- record id of the door in your data
assert(door, 'door loaded')
ctx.activate(door)
ctx.wait(20)
-- assert whatever changed: cell switch, script globals, trap effects...
```

Activation results are **state changes** — assert on those (position/cell, MWScript
globals set by the door's script, items granted), not on animation frames.

## Doors & locks

Lockable API (works on any lockable object; `lock`/`unlock` need global context):

```lua
door.isLocked()          -- bool
door.getLockLevel()      -- int (0 = unlocked)
door.getKeyRecord()      -- ESM::Miscellaneous with .id, or nil if no key exists
door.unlock()            -- force-unlock (global context)
door.lock(30)            -- lock at given level; door.lock() re-locks at stored level
door.setTrapSpell('spell_id')   -- attach a trap spell; setTrapSpell(nil) clears
```

### Unlocked door

Just `ctx.activate(door)` — it opens. If the door leads to another cell, wait for
the transition and assert `ctx.player.cell` / position.

### Locked door — three ways to open

1. **Key item** (pure Lua): put the key in inventory, activate the door — the
   engine uses the matching key automatically:
   ```lua
   local key = door.getKeyRecord()
   assert(key and key.id, 'door has a key')
   ctx.addItem(key.id, 1)
   ctx.activate(door)
   ctx.wait(30)
   assert(not door.isLocked(), 'door opened with key')
   ```
2. **Force unlock** (pure Lua, tests the "after unlocked" state only):
   `door.unlock()` then activate. This does NOT exercise lockpicking.
3. **Lockpicking minigame** (UI — vision loop, playbook 09): the minigame window
   opens on activating a locked door without a key; drive it with xdotool/vision
   and assert `door.isLocked()` afterwards.

### Traps

```lua
door.setTrapSpell('p_restore_health_b')  -- any spell id, or use a damaging one
ctx.activate(door)                        -- entering/activating triggers the trap
ctx.wait(30)
-- assert the trap spell's effect on the player (activeEffect / health drop)
```

## Other activators

Levers, buttons, teleporters, and mod-added activators all respond to
`ctx.activate(obj)`. For mod-specific activator behavior, find the object by its
record id (`ctx.objects(id)`) and assert the state your mod's script should change
(globals, item grants, cell changes).

If an activator only has a UI effect (opens a window), verify with `ctx.uiMode()`
(1-frame latency) or the vision loop:

```lua
ctx.activate(obj)
ctx.wait(5)
assert(ctx.uiMode() == 'Inventory', 'expected inventory window, got ' .. ctx.uiMode())
```
