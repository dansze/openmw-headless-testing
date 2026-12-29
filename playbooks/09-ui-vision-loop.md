# Playbook 09 — UI vision loop (screenshots + xdotool)

For any interaction with no Lua API — clicking dialogue responses, the trade
window, lockpicking minigame, inventory drag & drop — drive the real UI: take a
screenshot from inside the game, look at it, click with xdotool on the Xvfb
display.

## The loop

```
case (in-game)                 agent (outside)
─────────────────              ──────────────────────────────
ctx.activate(target)  ──────►  wait for new screenshot file
ctx.screenshot()               read the PNG, find the target element
ctx.waitForEvent(...)          xdotool mousemove + click (DISPLAY=:99)
   ...asserts...               repeat until done; case asserts final state
```

The case keeps the game alive while you work by waiting on an event/state with a
generous frame budget. Run the whole thing with a big `--timeout` (e.g. 600).

## Setup

1. **Work dir**: the runner prints `omwtest: work dir: /tmp/omwtest.XXXX` on stderr.
   Screenshots land in `<workdir>/userdata/screenshots/` as
   `screenshot000.png`, `screenshot001.png`, … (sequential, never reused).
2. **Display**: Xvfb runs on `:99` by default (`--display N` changes it). All
   xdotool calls need `DISPLAY=:99`.
3. **Window**: find the OpenMW window once:
   ```sh
   export DISPLAY=:99
   WID=$(xdotool search --name -i openmw | head -1)
   xdotool windowactivate "$WID"
   ```

## Screenshot protocol

In the case, at each decision point:

```lua
ctx.screenshot()      -- queued; file appears within a frame or two
ctx.wait(10)          -- let it flush to disk
```

On the agent side, grab the newest screenshot (or wait for one newer than the last):

```sh
ls -t <workdir>/userdata/screenshots/screenshot*.png | head -1
```

Look at the image (you are a vision-capable agent — read the PNG), identify the
element's pixel coordinates, and click:

```sh
xdotool mousemove --window "$WID" 640 400 click 1     # left-click at x,y in window coords
xdotool key --window "$WID" Escape                    # or send a key
```

## Worked example — pick a dialogue response

Case side (see playbook 05 for the full pattern):

```lua
ctx.activate(npc)
ctx.wait(10)
assert(ctx.uiMode() == 'Dialogue', 'dialogue open')
ctx.screenshot()                       -- capture the response list
local resp = ctx.waitForEvent('dialogueResponse', 3600)   -- wait while agent clicks
assert(resp, 'response was selected')
```

Agent side:

```sh
export DISPLAY=:99
WID=$(xdotool search --name -i openmw | head -1)
# 1. wait for the new screenshot, read it
SHOT=$(ls -t /tmp/omwtest.XXXX/userdata/screenshots/screenshot*.png | head -1)
# 2. you see the response list; e.g. "Yes" is at roughly (640, 300) in the image
xdotool mousemove --window "$WID" 640 300 click 1
```

The engine fires `DialogueResponse` → the case's `waitForEvent` returns and the
asserts run.

## Worked example — lockpicking (playbook 04)

1. Case: `ctx.activate(lockedDoor)`; assert `ctx.uiMode()` shows the minigame
   window; `ctx.screenshot()`.
2. Agent: read the screenshot, see the pick bar + needle position.
3. Agent: click/drag to align (or tap when the needle is in the green zone);
   repeat until success or failure.
4. Case: assert `not door.isLocked()` (success) — on failure the minigame closes
   and the door stays locked; decide whether to retry or fail the test.

## Worked example — trade window (playbook 08)

1. Case opens dialogue with merchant, screenshots.
2. Agent clicks the "Barter" topic → trade window opens; case asserts
   `ctx.uiMode()` changed (or waits and screenshots again).
3. Agent: screenshot the item list, click an item, enter count if needed, click
   buy/sell, confirm.
4. Case: assert gold + inventory deltas (scriptable state — always prefer this
   over pixel-asserting prices).

## Rules of thumb

- **Always assert on game state afterwards** (gold, inventory, globals, lock
  level), never on pixels — the screenshot is for *you* to aim, not for grading.
- One click per loop iteration; re-screenshot after each UI change before aiming
  again (windows animate and shift).
- If a window isn't where expected: `ctx.uiMode()` tells you which mode is open;
  Escape (`xdotool key Escape`) backs out one level.
- Keep clicks inside the 1280x720 screen — that's the Xvfb resolution.
- If xdotool is missing, the runner prints the pacman install line at start;
  get it installed before attempting any vision test.
