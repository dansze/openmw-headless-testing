# Plan: test-managed load order for the mod under test

## Context

Today `omwtest.sh` builds its content list ad hoc: ESM → harness manifest → every
top-level `*.omwscripts`/`*.esp` found in each `--mod` dir (alphabetical within a
dir). Problems:

- No notion of **dependencies**: a mod like `follower-utils` needs UIToolkit loaded;
  the agent's only lever is extra `--mod` flags, and nothing separates "hard dep"
  from "mod under test". To get a realistic environment an agent would be tempted
  to copy/modify the user's existing load order (their profile has ~14k content
  entries in `~/.config/openmw/launcher.cfg`) — exactly what we must NOT do.
- Content order is accidental (flag order + alphabetical), not defined.
- Expansion ESMs (`Tribunal.esm`, `Bloodmoon.esm`) are never auto-loaded even
  though their BSAs are — a mod ESP with an expansion master fails confusingly.

## Decisions (user)

1. **First-party content always loaded**: `Morrowind.esm` + `Tribunal.esm` +
   `Bloodmoon.esm` are in the default load order, auto-detected from data dirs.
   No current version of the game ships without them.
2. **Deps explicit** (`--dep DIR`, repeatable). The runner never reads the user's
   profile; the *agent* may consult it (read-only) to locate a dep on disk during
   initial setup — that's faster than asking.
3. **Integration order**: defined by the depending mod — the API-providing mod
   loads earlier, the depending mod later. For compat testing, several orders may
   need to be tried to find one that works (reorder `--mod` flags and re-run).

## The load order (test-only, rebuilt every run)

```
1. Morrowind.esm            (--esm, default)
2. Tribunal.esm, Bloodmoon.esm   (auto-detected in data dirs; warn if BSA w/o ESM)
3. hard deps                (--dep DIR..., flag order; alphabetical within dir)
4. mods under test / integration mods  (--mod DIR..., flag order; alphabetical within dir)
5. harness.omwscripts       (LAST — highest priority: its player script must win the
                             per-frame controls.use takeover over any mod's player script)
```

- Default run = 1+2 + hard deps + one `--mod`. Nothing else.
- Integration/compat run = extra mods via additional `--mod` flags, ordered by the
  API-provider-first rule; try multiple orders when hunting compat issues.
- Isolation: config/data live in a fresh temp dir per run (`XDG_CONFIG_HOME`/
  `XDG_DATA_HOME` overrides already in place). The user's profile is never read by
  the runner and never written — the load order exists only inside the test launch.
- All `--data` args (vanilla + deps + mods) still precede all `--content` args
  (known segfault in this OpenMW build when violated).

## Files to modify

- `scripts/omwtest.sh`
  - new repeatable `--dep DIR` flag (same validation as `--mod`)
  - factor the mod-dir registration loop into one helper used for deps and mods
    (absolutize → `--data`, top-level `*.omwscripts`/`*.esp` → content list)
  - rebuild `CONTENT_ARGS`: main ESM → expansion ESMs (case-insensitive scan of
    data dirs, dedupe) → dep contents → mod contents → harness manifest last
    (currently before mods — intentional change, see above)
  - warn on stderr if an expansion BSA is present without its ESM
  - print the final load order on stderr (`omwtest: load order: ...`) so runs are
    self-documenting and `--keep` debugging shows what was loaded
- `playbooks/00-setup.md`
  - runner options table: add `--dep DIR...` row
  - new "Load order (test-managed)" section: the 5-tier order, default vs
    integration vs compat modes, API-provider-first rule, "try multiple orders"
    guidance, dep discovery tip (read user's `launcher.cfg` data dirs read-only to
    locate a dep on disk), isolation guarantee
- `SKILL.md` — workflow step 3: add `--dep` to the run example + one-line load-order
  summary and "never touches your profile" note
- `README.md` — quick start: one `--dep` example line
- `playbooks/01-headless-run.md` — update runner mechanics step 3 (deps, ordered
  content, harness last); triage row: engine "master not found" → add the missing
  ESM/mod via `--dep` in dependency order and re-run

Not touched: `scripts/_dbg_omwtest.sh` (stale debug copy of an older runner — left
as-is; candidate for deletion separately).

## Reuse

- Existing mod-dir registration loop in `omwtest.sh` (`find -maxdepth 1`,
  absolutize, top-level-only rule) → generalized helper for deps and mods.
- Existing BSA auto-detection scan (`add_bsa`) over data dirs → extend the same
  scan to collect expansion `.esm`s.
- Existing isolation mechanism (temp `XDG_*` dirs) — unchanged; it already
  guarantees the test load order can't leak into the user's config.

## Steps

- [x] Runner: `--dep` flag + shared dir-registration helper
- [x] Runner: ordered `CONTENT_ARGS` build (ESMs → expansions → deps → mods →
      harness last) + expansion-ESM auto-detect + BSA-without-ESM warning
- [x] Runner: stderr load-order line
- [x] Docs: playbook 00 (options table + Load order section), SKILL.md, README,
      playbook 01 (mechanics + triage row)
- [x] Verify (below)

## Verification

1. **Vanilla smoke**: re-run the potion case with no mods → same TAP as before
   (expansion ESMs now auto-load; asserts are expansion-agnostic).
2. **Mod + dep**: run a mod that needs UIToolkit (e.g. `follower-utils` or
   `alchemy-helper`) with `--dep /mnt/nvme1/OMW/momw-mods/expanded-vanilla/ModdingResources/OpenMWUIToolkit/UIToolkit`
   → TAP passes; stderr load order shows ESMs → UIToolkit → mod → harness.
3. **Order is the lever**: cross-mod run with two `--mod` flags → stderr order
   matches flag order; swap flags, re-run → order swaps (the compat "try both
   orders" workflow).
4. **Isolation**: `stat` + checksum of `~/.config/openmw/launcher.cfg` and
   `settings.cfg` before/after a run → unchanged.
5. **Missing-master triage** (if cheap to stage): load an ESP whose master isn't
   in the order → engine error surfaces in log/TAP bail, matches new triage row.
