#!/usr/bin/env bash
# omwtest.sh — run an OpenMW Lua test case headlessly and report TAP on stdout.
#
# Exit codes: 0 = all tests passed, 1 = at least one failure, 2 = timeout/crash/setup error.
#
# Usage:
#   omwtest.sh --case FILE [--mod DIR]... [--dep DIR]... [--data DIR]...
#              [--content NAME]... [--esm NAME] [--save FILE] [--script-run FILE]
#              [--seed N] [--timeout SECS] [--display N] [--openmw BIN] [--keep]
set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TEMPLATES="$SCRIPT_DIR/../templates/harness"

CASE="" ESM="Morrowind.esm" SAVE="" SCRIPT_RUN="" SEED="" TIMEOUT=180 DISPLAY_N="${OMW_DISPLAY:-99}" OPENMW_BIN="${OPENMW_BIN:-}" KEEP=0
# default start cell: small peaceful interior (fast scene build under llvmpipe).
# NOTE: must be an exact interior cell name from the ESM — unknown names silently
# fall back to an exterior at position origin. Verified in vanilla Morrowind.esm:
# 'Ald-ruhn, Temple', 'Balmora, Temple', 'Vivec, Guild of Mages'.
START_CELL="Ald-ruhn, Temple"
DEPS=() MODS=() DATAS=() CONTENTS=() DEP_CONTENTS=() MOD_CONTENTS=() EXTRA_DATA=()

usage() { sed -n '2,9p' "$0" | sed 's/^# \{0,1\}//'; exit 2; }

while [ $# -gt 0 ]; do
  case "$1" in
    --case) CASE="$2"; shift 2;;
    --mod) MODS+=("$2"); shift 2;;
    --dep) DEPS+=("$2"); shift 2;;
    --data) DATAS+=("$2"); shift 2;;
    --content) CONTENTS+=("$2"); shift 2;;
    --esm) ESM="$2"; shift 2;;
    --save) SAVE="$2"; shift 2;;
    --script-run) SCRIPT_RUN="$2"; shift 2;;
    --seed) SEED="$2"; shift 2;;
    --timeout) TIMEOUT="$2"; shift 2;;
    --display) DISPLAY_N="$2"; shift 2;;
    --start) START_CELL="$2"; shift 2;;
    --openmw) OPENMW_BIN="$2"; shift 2;;
    --keep) KEEP=1; shift;;
    -h|--help) usage;;
    *) echo "omwtest: unknown option $1" >&2; usage;;
  esac
done

[ -n "$CASE" ] || { echo "omwtest: --case FILE is required" >&2; usage; }
[ -f "$CASE" ] || { echo "omwtest: case file not found: $CASE" >&2; exit 2; }
[ -d "$TEMPLATES" ] || { echo "omwtest: missing templates dir: $TEMPLATES" >&2; exit 2; }

# --- dependency checks (fail fast with install hints; never auto-install) ----
if ! command -v Xvfb >/dev/null 2>&1; then
  echo "omwtest: ERROR: Xvfb not found. OpenMW has no headless video driver and needs a display." >&2
  echo "omwtest: install it (Arch/CachyOS):  sudo pacman -S --needed xvfb" >&2
  exit 2
fi
if [ -z "$OPENMW_BIN" ]; then
  OPENMW_BIN="$(command -v openmw 2>/dev/null || true)"
  [ -n "$OPENMW_BIN" ] || OPENMW_BIN="/mnt/nvme1/OMW/openmw"
fi
if [ ! -x "$OPENMW_BIN" ]; then
  echo "omwtest: ERROR: OpenMW binary not found. Set OPENMW_BIN=/path/to/openmw." >&2
  exit 2
fi
command -v xdotool >/dev/null 2>&1 || \
  echo "omwtest: NOTE: xdotool not found — UI/vision playbooks (05/08/09) will not work. Install: sudo pacman -S --needed xdotool" >&2

# data dirs: explicit --data, else $OMW_DATA, else error
if [ ${#DATAS[@]} -eq 0 ]; then
  if [ -n "${OMW_DATA:-}" ] && [ -d "$OMW_DATA" ]; then
    DATAS=("$OMW_DATA")
  else
    echo "omwtest: ERROR: no game data dir. Pass --data DIR or set OMW_DATA (dir containing $ESM + BSAs)." >&2
    exit 2
  fi
fi

# --- scratch workspace -------------------------------------------------------
S="$(mktemp -d /tmp/omwtest.XXXXXX)"
mkdir -p "$S/config" "$S/data" "$S/userdata/saves" "$S/harness/omwtest"
echo "omwtest: work dir: $S (use --keep to inspect after run)" >&2

# persistent navmesh cache — rebuilding it per run costs minutes under llvmpipe
CACHE_DIR="${OMWTEST_CACHE:-${XDG_CACHE_HOME:-$HOME/.cache}/omwtest}"
mkdir -p "$CACHE_DIR"
[ -f "$CACHE_DIR/navmesh.db" ] && cp "$CACHE_DIR/navmesh.db" "$S/userdata/navmesh.db"

# harness mod = own data-local dir so its VFS paths are stable and high-priority
cp "$TEMPLATES/global.lua"    "$S/harness/omwtest/global.lua"
cp "$TEMPLATES/player.lua"    "$S/harness/omwtest/player.lua"
cp "$TEMPLATES/ai_helper.lua" "$S/harness/omwtest/ai_helper.lua"
cp "$CASE"                    "$S/harness/omwtest/case.lua"
# manifest MUST sit at the data-local root: --content takes top-level names only
# (subdirectory paths in --content segfault the engine)
cat > "$S/harness/harness.omwscripts" <<'EOF'
GLOBAL: omwtest/global.lua
PLAYER: omwtest/player.lua
CUSTOM: omwtest/ai_helper.lua
EOF

# register a dep/mod dir: its tree as --data, its top-level *.omwscripts/*.esp
# as content files. NOTE: every --data must come BEFORE any --content — this
# OpenMW build loads content files while parsing options and segfaults when a
# data dir is added after one of its own content files was already loaded.
register_dir() { # $1 = label, $2 = dir, $3 = name of the contents array to fill
  local label="$1" d="$2" f rel
  local -n cdest="$3"
  [ -d "$d" ] || { echo "omwtest: ERROR: $label not found: $d" >&2; exit 2; }
  # absolutize: OpenMW resolves relative --data against ITS cwd (the game dir),
  # not the caller's — a relative path silently points at the wrong tree
  d="$(cd "$d" && pwd)"
  EXTRA_DATA+=(--data "$d")
  # top-level files only: --content takes top-level names (subdir paths segfault),
  # matching how the OpenMW launcher discovers .omwscripts files and .esp content
  while IFS= read -r f; do
    rel="${f#"$d"/}"
    cdest+=("$rel")
  done < <(find "$d" -maxdepth 1 \( -name '*.omwscripts' -o -name '*.esp' \) | sort)
}
for d in ${DEPS[@]+"${DEPS[@]}"}; do register_dir "dep dir" "$d" DEP_CONTENTS; done
for m in ${MODS[@]+"${MODS[@]}"}; do register_dir "mod dir" "$m" MOD_CONTENTS; done

# optional console script at startup
SR_ARG=()
if [ -n "$SCRIPT_RUN" ]; then
  cp "$SCRIPT_RUN" "$S/harness/omwtest/setup.console"
  SR_ARG=(--script-run "omwtest/setup.console")
fi

# save mode: copy into isolated userdata/saves, load instead of new game
SAVE_ARG=() SKIP_MENU=(--skip-menu)
if [ -n "$SAVE" ]; then
  [ -f "$SAVE" ] || { echo "omwtest: ERROR: save file not found: $SAVE" >&2; exit 2; }
  cp "$SAVE" "$S/userdata/saves/omwtest_load.ess"
  SAVE_ARG=(--load-savegame "$S/userdata/saves/omwtest_load.ess")
  SKIP_MENU=()
fi

# seed: default fixed for reproducibility
[ -n "$SEED" ] || SEED=20240101
SEED_ARG=(--random-seed "$SEED")

DATA_ARGS=()
for d in "${DATAS[@]}"; do DATA_ARGS+=(--data "$d"); done

# BSAs are NOT auto-indexed from data dirs — pass them via --fallback-archive.
# Vanilla expansions first (later = higher priority), then any other *.bsa.
ARCHIVE_ARGS=()
add_bsa() { [ -f "$1" ] && ARCHIVE_ARGS+=(--fallback-archive "$(basename "$1")"); }
for d in "${DATAS[@]}"; do
  for name in Morrowind.bsa Tribunal.bsa Bloodmoon.bsa; do add_bsa "$d/$name"; done
done
for d in "${DATAS[@]}"; do
  for bsa in $(ls "$d"/*.bsa 2>/dev/null | sort); do
    base="$(basename "$bsa")"
    case "$base" in Morrowind.bsa|Tribunal.bsa|Bloodmoon.bsa) ;; *) add_bsa "$bsa";; esac
  done
done
# --- test-managed load order (rebuilt every run; user profile never touched) ---
# 1. main ESM -> 2. first-party expansion ESMs -> 3. deps -> 4. mods under
# test -> extra --content entries -> 5. harness manifest LAST (highest
# priority: its player script must win the per-frame controls.use takeover
# over any mod's player script).
CONTENT_ARGS=() CONTENT_NAMES=() EXPANSIONS=()
add_content() { # $1 = top-level VFS name; dedupe by basename (case-insensitive)
  local n="${1##*/}" e
  for e in ${CONTENT_NAMES[@]+"${CONTENT_NAMES[@]}"}; do
    [ "$(printf '%s' "$e" | tr '[:upper:]' '[:lower:]')" = \
      "$(printf '%s' "$n" | tr '[:upper:]' '[:lower:]')" ] && return 0
  done
  CONTENT_ARGS+=(--content "$n")
  CONTENT_NAMES+=("$n")
}
add_content "$ESM"
# first-party expansion ESMs: no current version of the game ships without
# them, so auto-load whatever the data dirs carry (their BSAs already are).
for name in Tribunal.esm Bloodmoon.esm; do
  found=""
  for d in "${DATAS[@]}"; do
    found="$(find "$d" -maxdepth 1 -iname "$name" 2>/dev/null | head -n1)"
    [ -n "$found" ] && break
  done
  if [ -n "$found" ]; then
    add_content "$found"
    EXPANSIONS+=("${found##*/}")
  else
    for d in "${DATAS[@]}"; do
      if [ -n "$(find "$d" -maxdepth 1 -iname "${name%.esm}.bsa" 2>/dev/null | head -n1)" ]; then
        echo "omwtest: WARNING: $d has ${name%.esm}.bsa but no $name — expansion ESM missing from data dir" >&2
      fi
    done
  fi
done
for c in ${DEP_CONTENTS[@]+"${DEP_CONTENTS[@]}"}; do add_content "$c"; done
for c in ${MOD_CONTENTS[@]+"${MOD_CONTENTS[@]}"}; do add_content "$c"; done
for c in ${CONTENTS[@]+"${CONTENTS[@]}"}; do add_content "$c"; done   # user --content extras
add_content "harness.omwscripts"   # LAST: highest priority (see note above)

# self-documenting run: print the final test-managed load order
LO=""
for n in "$ESM" ${EXPANSIONS[@]+"${EXPANSIONS[@]}"}; do LO="${LO:+$LO, }$n"; done
for c in ${DEP_CONTENTS[@]+"${DEP_CONTENTS[@]}"}; do LO="${LO:+$LO, }[dep] $c"; done
for c in ${MOD_CONTENTS[@]+"${MOD_CONTENTS[@]}"}; do LO="${LO:+$LO, }[mod] $c"; done
for c in ${CONTENTS[@]+"${CONTENTS[@]}"}; do LO="${LO:+$LO, }[extra] $c"; done
echo "omwtest: load order: $LO, [harness] harness.omwscripts" >&2

# start cell: small interior => fast scene build under llvmpipe + safe spawn.
# new-game mode only (a loaded save carries its own position).
START_ARG=()
if [ -z "$SAVE" ] && [ -n "$START_CELL" ]; then START_ARG=(--start "$START_CELL"); fi

# --- Xvfb ---------------------------------------------------------------------
# A socket file can outlive a dead server (e.g. after we killed our own Xvfb),
# so probe the server, not just the socket.
display_alive() {
  if command -v xdotool >/dev/null 2>&1; then
    DISPLAY=":$DISPLAY_N" xdotool getdisplaygeometry >/dev/null 2>&1
  else
    [ -e "/tmp/.X11-unix/X$DISPLAY_N" ]
  fi
}
XVFB_PID=""
if ! display_alive; then
  rm -f "/tmp/.X11-unix/X$DISPLAY_N"   # stale socket from a dead server
  Xvfb ":$DISPLAY_N" -screen 0 1280x720x24 -nolisten tcp >/dev/null 2>&1 &
  XVFB_PID=$!
  for _ in $(seq 1 50); do display_alive && break; sleep 0.1; done
  display_alive || { echo "omwtest: ERROR: Xvfb failed to start on :$DISPLAY_N" >&2; kill "$XVFB_PID" 2>/dev/null; exit 2; }
fi

# --- launch -------------------------------------------------------------------
OUT="$S/openmw.out"
OPENMW_PID=""
cleanup() {
  [ -n "$OPENMW_PID" ] && kill -TERM "$OPENMW_PID" 2>/dev/null
  wait "$OPENMW_PID" 2>/dev/null
  [ -f "$S/userdata/navmesh.db" ] && cp "$S/userdata/navmesh.db" "$CACHE_DIR/navmesh.db"
  [ -n "$XVFB_PID" ] && kill "$XVFB_PID" 2>/dev/null
  if [ "$KEEP" -eq 0 ]; then rm -rf "$S"; else echo "omwtest: kept work dir: $S" >&2; fi
}
trap cleanup EXIT

env XDG_CONFIG_HOME="$S/config" XDG_DATA_HOME="$S/data" \
    LIBGL_ALWAYS_SOFTWARE=1 DISPLAY=":$DISPLAY_N" \
    "$OPENMW_BIN" \
      --user-data "$S/userdata" \
      --no-sound \
      "${DATA_ARGS[@]}" \
      ${ARCHIVE_ARGS[@]+"${ARCHIVE_ARGS[@]}"} \
      --data-local "$S/harness" \
      "${EXTRA_DATA[@]}" \
      "${CONTENT_ARGS[@]}" \
      "${SAVE_ARG[@]}" \
      ${SKIP_MENU[@]+"${SKIP_MENU[@]}"} \
      ${SR_ARG[@]+"${SR_ARG[@]}"} \
      "${SEED_ARG[@]}" \
      ${START_ARG[@]+"${START_ARG[@]}"} \
    >"$OUT" 2>&1 &
OPENMW_PID=$!

LOG="$S/config/openmw.log"
echo "omwtest: openmw pid $OPENMW_PID, display :$DISPLAY_N, timeout ${TIMEOUT}s" >&2

# --- monitor markers -----------------------------------------------------------
# Lua print() lines land in openmw.log as:  [HH:MM:SS.mmm I] L@0x..[file]: <text>
# Markers we look for (text part): [OMWTEST] plan|ok|not ok|diag|done ...
SEEN=0; DONE=0; FAILS=0; PLANNED=""
START=$(date +%s)
markers() { # print marker payloads in order of appearance (dedupe log+stdout overlap)
  { [ -f "$LOG" ] && cat "$LOG"; cat "$OUT"; } 2>/dev/null \
    | grep -aF '[OMWTEST] ' | sed 's/.*\[OMWTEST\] //' | awk '!seen[$0]++'
}

while :; do
  kill -0 "$OPENMW_PID" 2>/dev/null || break
  NOW=$(date +%s)
  if [ $((NOW - START)) -ge "$TIMEOUT" ]; then
    echo "TAP version 13"
    [ -n "$PLANNED" ] && echo "1..$PLANNED"
    markers | sed -n '1,10p'
    echo "Bail out! timeout after ${TIMEOUT}s — openmw still running (killed)" >&2
    kill -TERM "$OPENMW_PID" 2>/dev/null; sleep 5; kill -KILL "$OPENMW_PID" 2>/dev/null
    exit 2
  fi
  N=$(markers | wc -l)
  if [ "$N" -gt "$SEEN" ]; then
    while IFS= read -r line; do
      case "$line" in
        "done") DONE=1;;
        plan\ *) PLANNED="${line#plan }";;
        "not ok"*) FAILS=$((FAILS + 1));;
      esac
      echo "$line" >&2   # live progress on stderr
    done < <(markers | tail -n $((N - SEEN)))
    SEEN=$N
  fi
  [ "$DONE" -eq 1 ] && sleep 1   # let log flush before the process exits
  sleep 0.2
done

kill -0 "$OPENMW_PID" 2>/dev/null && { kill -TERM "$OPENMW_PID" 2>/dev/null; sleep 5; kill -KILL "$OPENMW_PID" 2>/dev/null; }
wait "$OPENMW_PID" 2>/dev/null; OPENMW_RC=$?

# --- emit TAP ------------------------------------------------------------------
echo "TAP version 13"
M="$(markers)"
if [ -z "$M" ]; then
  echo "Bail out! no [OMWTEST] markers found — harness never ran. See run output:" >&2
  tail -n 40 "$OUT" >&2
  [ -f "$LOG" ] && tail -n 40 "$LOG" >&2
  exit 2
fi
# plan line = declared plan, else number of result lines
RES_COUNT=$(echo "$M" | grep -acE '^(ok|not ok) ')
[ -n "$PLANNED" ] || PLANNED="$RES_COUNT"
echo "1..$PLANNED"

cur="" DIAGS="" PREV=""
while IFS= read -r line; do
  case "$line" in
    plan\ *|done) continue;;
    diag\ *)
      n="${line#diag }"; n="${n%%:*}"
      msg="${line#*: }"
      if [ "$n" = "$cur" ]; then DIAGS="$DIAGS; $msg"; else DIAGS="$msg"; fi
      ;;
    ok\ *|not\ ok\ *)
      # flush diag of previous test
      if [ -n "$DIAGS" ] && [ -n "$PREV" ]; then echo "  ---"; echo "  message: $DIAGS"; echo "  ..."; fi
      PREV="$line"; cur="${line#* }"; cur="${cur%% *}"
      DIAGS=""
      echo "$line"
      ;;
    *) echo "$line";;
  esac
done <<< "$M"
if [ -n "$DIAGS" ] && [ -n "$PREV" ]; then echo "  ---"; echo "  message: $DIAGS"; echo "  ..."; fi

[ "$DONE" -eq 1 ] || { echo "Bail out! process exited without done marker (crash?). Tail of output:" >&2; tail -n 30 "$OUT" >&2; exit 2; }
if [ "$FAILS" -gt 0 ]; then exit 1; else exit 0; fi
