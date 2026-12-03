#!/usr/bin/env bash
# Validates the project with a real Godot 4.7 in a throw-away copy (safe to run in parallel).
#
#   tools/validate.sh                         # compile-check every script/scene in the project
#   tools/validate.sh res://world res://ai    # only these folders (still compiles their deps)
#   tools/validate.sh --run res://game/game.tscn 600   # also run a scene headless for N frames
#
# Exit code 0 = clean. Prints only relevant error lines (full logs kept in $WORK).
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
GODOT="${GODOT:-$(command -v godot || true)}"
if [ -z "$GODOT" ]; then
  "$ROOT/tools/get_godot.sh" >/dev/null && GODOT="$(command -v godot)"
fi
RUN_SCENE=""
RUN_FRAMES=300
ARGS=()
while [ $# -gt 0 ]; do
  case "$1" in
    --run) RUN_SCENE="$2"; RUN_FRAMES="${3:-300}"; shift 3 || shift $#;;
    *) ARGS+=("$1"); shift;;
  esac
done

WORK="$(mktemp -d "${TMPDIR:-/tmp}/ta_validate.XXXXXX")"
tar -C "$ROOT" --exclude=./.git --exclude=./.godot -cf - . | tar -C "$WORK" -xf -
cd "$WORK"
FILTER='SCRIPT ERROR|Parse Error|CHECK_FAIL|ERROR:|WARNING:|SHADER ERROR|^ +at: .*res://|^ +\[[0-9]+\] '
IGNORE='ALSA|audio_driver_alsa|All audio drivers failed|dummy driver|Condition "status < 0"|init_output_device|RenderingDevice|vulkan|Vulkan|Unable to initialize|PulseAudio|pulse'

timeout 600 "$GODOT" --headless --path . --import >"$WORK/import.log" 2>&1
timeout 600 "$GODOT" --headless --path . --script res://tools/check_scripts.gd -- "${ARGS[@]}" >"$WORK/check.log" 2>&1
STATUS=$?
grep -E "$FILTER" "$WORK/import.log" "$WORK/check.log" | grep -Ev "$IGNORE" | awk '!seen[$0]++' | head -150
grep -h "CHECK_SUMMARY" "$WORK/check.log"

if [ -n "$RUN_SCENE" ]; then
  echo "---- running $RUN_SCENE for $RUN_FRAMES frames (headless) ----"
  timeout 900 "$GODOT" --headless --path . --quit-after "$RUN_FRAMES" "$RUN_SCENE" >"$WORK/run.log" 2>&1
  RS=$?
  grep -E "$FILTER|RUN_LOG" "$WORK/run.log" | grep -Ev "$IGNORE" | awk '!seen[$0]++' | head -150
  echo "run exit code: $RS"
  [ $RS -ne 0 ] && STATUS=$RS
  if grep -qE "SCRIPT ERROR|ERROR:" "$WORK/run.log"; then STATUS=1; fi
fi
echo "logs: $WORK"
exit $STATUS
