#!/usr/bin/env bash
# Renders a scene with real Vulkan (lavapipe software GPU under Xvfb) and saves a PNG.
#
#   tools/screenshot.sh res://ui/main_menu/main_menu.tscn /abs/path/out.png [frames=90] [renderer=mobile|forward_plus] [WxH=1280x720] [-- extra user args]
#
# The capture itself is done by GameState (autoload) when it sees `--screenshot=<path>` and
# `--frames=<n>` in the user args, so any scene can be captured. Extra user args after `--`
# are forwarded (e.g. `--phase=3` to jump the disaster timeline, see GameState).
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SCENE="$1"; OUT="$2"; FRAMES="${3:-90}"; RENDERER="${4:-mobile}"; RES="${5:-1280x720}"
shift $(( $# < 5 ? $# : 5 ))
[ "${1:-}" = "--" ] && shift
GODOT="${GODOT:-$(command -v godot)}"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/ta_shot.XXXXXX")"
tar -C "$ROOT" --exclude=./.git --exclude=./.godot -cf - . | tar -C "$WORK" -xf -
cd "$WORK"
timeout 600 "$GODOT" --headless --path . --import >"$WORK/import.log" 2>&1
unset VK_DRIVER_FILES
export VK_ICD_FILENAMES=/opt/lavapipe/lvp_icd.json LP_PERF=no_rast_linear GALLIVM_PERF=no_aos_sampling
timeout 900 xvfb-run -a -s "-screen 0 ${RES}x24" "$GODOT" --path . --rendering-driver vulkan --rendering-method "$RENDERER" \
  --resolution "$RES" "$SCENE" -- --screenshot="$OUT" --frames="$FRAMES" "$@" >"$WORK/shot.log" 2>&1
grep -E "SCRIPT ERROR|SHADER ERROR|ERROR:|screenshot" "$WORK/shot.log" | grep -Ev "ALSA|audio|alsa" | head -60
[ -f "$OUT" ] && echo "saved: $OUT" || { echo "no screenshot produced; log: $WORK/shot.log"; exit 1; }
