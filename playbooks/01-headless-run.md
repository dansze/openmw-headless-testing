# Playbook 01 — Headless run mechanics & failure triage

## What the runner does (in order)

1. Checks deps: `Xvfb` (hard), OpenMW binary (hard), `xdotool` (warn only).
2. Creates a scratch dir `/tmp/omwtest.XXXXXX`:
   - `config/` → `XDG_CONFIG_HOME` (OpenMW writes `openmw.log` here)
   - `data/` → `XDG_DATA_HOME`
   - `userdata/` → `--user-data` (saves, screenshots in `screenshots/`)
   - `harness/omwtest/` → harness scripts + your case, as a `--data-local` dir
     (highest VFS priority; paths like `omwtest/case.lua` are stable)
3. Builds the test-managed load order (playbook 00): expansion ESMs auto-loaded,
   then each `--dep` dir and each `--mod` dir registered as `--data` with their
   top-level `*.omwscripts`/`*.esp` added to `--content` in flag order; the
   harness manifest goes last (highest priority). Resolved order printed on stderr.
4. Starts `Xvfb :99` (1280x720x24) if no live server answers on that display
   (probed with xdotool; a stale socket from a dead server is cleaned up first);
   reuses an existing one.
5. Launches OpenMW with `LIBGL_ALWAYS_SOFTWARE=1 --no-sound`, fixed seed, the
   auto-detected `.bsa` archives, `--start` cell, and the launch-mode flags
   (playbook 00).
6. Polls `openmw.log` + stdout for `[OMWTEST]` markers, prints them live on stderr,
   converts to TAP on stdout when the process exits or `done` is seen.

## Reading results

- **TAP on stdout**: `1..N`, then `ok N - desc` / `not ok N - desc` with
  `--- message:` diagnostics from failed tests.
- **Exit codes**: `0` all pass · `1` failures · `2` timeout/crash/setup error
  (with `Bail out!`).
- Live progress lines go to stderr — safe to pipe stdout to a TAP consumer.

## Failure triage

| Symptom | First move |
|---------|-----------|
| `Bail out! no [OMWTEST] markers` | Harness never ran. Read the tail printed by the runner: Lua syntax error in your case, missing data dir, or engine crash at load. |
| `not ok 1 - setup: ...` | Setup coroutine errored (message in diag) — usually a bad cell name, missing object id, or mod script that errors at new-game. |
| `Bail out! timeout` | A test never finished its frame budget AND the process hung past `--timeout`. Check `openmw.log` for repeating Lua errors; bump `--timeout` only if the case legitimately needs more time. |
| `Bail out! process exited without done marker` | Engine crashed mid-run. Tail of `openmw.out` is printed; with `--keep`, inspect `$S/config/openmw.log` and any screenshot in `$S/userdata/screenshots/`. |
| Passes locally, flakes in CI | Check seed (`--seed`), FPS variance (assert on state, not frame counts), and Xvfb display reuse (`--display`). |
| Engine log: content file fails to load / `master ... not found` | A mod ESP's master isn't in the test load order. Add the missing ESM/mod via `--dep` (dependency first) and re-run; check the printed `omwtest: load order:` line. |

## Keeping the scene for debugging

Run with `--keep` — the scratch dir survives and its path is printed. Then:

```sh
# last frames of the engine log (Lua errors print here)
tail -n 100 $S/config/openmw.log
# final screenshot(s) taken by ctx.screenshot() or before crash
ls $S/userdata/screenshots/
```

A screenshot at failure time is often the fastest way to see *why* a UI-driven
test failed (wrong window open, dialog dismissed early, etc.).
