# Playbook 05 — Dialogue

## What Lua can and cannot do

- **Inspect** dialogue records fully (topics, responses, conditions, result scripts).
- **Open** a dialogue: `ctx.activate(npc)`.
- **Observe** the chosen response: player-side `dialogueResponse` event.
- **NOT possible**: programmatically *select* a response. Clicking happens in the
  UI — use xdotool/vision (playbook 09).

So dialogue tests split into two halves: record/logic checks (pure Lua) and
response-driven flows (Lua + vision loop).

## Inspecting records (no UI needed)

```lua
local rec = ctx.dialogueRecord('mrs_ash')   -- topic dialogue for that NPC id
assert(rec, 'topic dialogue exists')
for i, info in ipairs(rec.infos) do
  print(i, info.id, '-', info.text)
  if info.resultScript then print('   script:', info.resultScript) end
end
```

- `ctx.dialogueRecord(idOrObj)` → the **topic** record (or nil). Other types live at
  `ctx.core.dialogue.{journal,greeting,persuasion,voice}.records[id]`.
- Stores are also iterable: `for i, rec in ipairs(ctx.core.dialogue.topic.records) do ... end`.
- DialInfo fields: `.id`, `.text`, `.resultScript?`, `.conditions[]` (plus journal
  extras `.questStage`, `.isQuestFinished`).
- Condition fields: `.type` (int), `.operator` (int), `.value`, and contextually
  `.recordId` / `.variableName` / `.cellName`. Decode ints with the lookup tables:
  ```lua
  local CT = ctx.core.dialogue.CONDITION_TYPE      -- e.g. CT.PcLevel, CT.Global, CT.Item
  local CO = ctx.core.dialogue.CONDITION_OPERATOR  -- Equal, NotEqual, Greater...
  for _, c in ipairs(info.conditions) do
    print(CT[c.type], CO[c.operator], tostring(c.value))
  end
  ```

Asserting "the mod registered the right topic/conditions" is a pure-Lua test — no
engine interaction required beyond loading.

## Opening dialogue & observing a response

```lua
local npc = ctx.npc('mrs_ash')
npc:teleport(ctx.player.cell, util.vector3(200, 0, 0), { onGround = true })
ctx.wait(5)

ctx.activate(npc)
ctx.wait(10)
assert(ctx.uiMode() == 'Dialogue', 'dialogue window open, got ' .. ctx.uiMode())

-- from here the AGENT (outside the game) clicks a response via vision/xdotool —
-- see playbook 09. The case just waits for the engine to report the choice:
local resp = ctx.waitForEvent('dialogueResponse', 3600)  -- up to ~1 min of frames
assert(resp, 'a dialogue response was selected')
print('picked:', resp.infoId, 'of record', resp.recordId, '(' .. resp.type .. ')')

-- then assert the downstream effects of that response's resultScript:
ctx.wait(5)
local g = ctx.globals()
assert(g.gMyQuestStage == 10, 'result script ran, stage=' .. tostring(g.gMyQuestStage))
```

`dialogueResponse` event data: `{ actor, type, infoId, recordId }` where `type` is
one of `greeting | journal | persuasion | topic | voice`. Match `infoId` against
`rec.infos[i].id` to know exactly which response was taken.

## Downstream assertions (the important part)

Whatever the response does, its *effects* are scriptable:

- MWScript globals / quest stages → `ctx.globals()`
- Gold changes → `types.Actor.getBarterGold(ctx.player)`
- Item grants/removals → `ctx.countItem(id)`
- Faction/disposition — no Lua getter; use a console pre-state + mod-side global
  as the observable, or vision-check the dialogue text.

## Gotchas

- The NPC must be **loaded** (same cell / near player) before `activate`.
- Greeting vs topic: first activation opens greeting; topics come from the topic
  list UI. For most tests the exact entry point doesn't matter — assert on the
  response you clicked and its effects.
- If the mod's dialogue is driven by a Lua script (not ESM records), inspect that
  script's own state (globals, storage sections) instead of `core.dialogue`.
