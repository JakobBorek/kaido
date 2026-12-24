#!/bin/bash
# Starts the built app several times and prints how long each step takes until its first window.
#   scripts/launch.sh [COUNT]  ten warm starts, after three cold ones (build it with build_app.sh first)
# Cold means a fresh copy that macOS has never seen: it checks the whole file before the app may run, and
# loads it from disk. That's the first start after an update, the slowest there is.
# Each start has its own data folder, ends by itself and never touches the running Wingsuit.
# It waits for a quiet Mac, because a build next to it doubles every number.
#   WINGSUIT_APP=PATH scripts/launch.sh  measures another copy
source "$(dirname "$0")/lib.sh"
count="${1:-10}"
APP="${WINGSUIT_APP:-$APP}"
[[ -d "$APP" ]] || fail "no app at $APP: run scripts/build_app.sh first"
if [[ -z "${WINGSUIT_IS_QUIET:-}" ]]; then
  export WINGSUIT_IS_QUIET=1
  with_quiet_machine "$0" "$@"
  exit
fi
work="$(mktemp -d "$OUTPUT_DIR/launch.XXXXXX")"
trap 'rm -rf "$work"' EXIT

start() {
  local kind="$1" index="$2" app="$3"
  mkdir -p "$work/home-$kind-$index"
  WINGSUIT_HOME="$work/home-$kind-$index" WINGSUIT_LAUNCH_TRACE=1 "$app/Contents/MacOS/Wingsuit" \
    2>/dev/null | sed "s/^launch/$kind-$index/" >>"$work/steps" || true
  sleep 0.3
}
for index in 1 2 3; do
  ditto "$APP" "$work/$index/$APP_NAME.app"
  start cold "$index" "$work/$index/$APP_NAME.app"
done
for ((index = 1; index <= count; index++)); do start warm "$index" "$work/3/$APP_NAME.app"; done

python3 -I - "$work/steps" <<'PYTHON'
import collections, statistics, sys

runs = collections.defaultdict(list)
for line in open(sys.argv[1]):
    run, time, step = line.rstrip("\n").split("\t")
    runs[run].append((step, float(time)))
if not runs:
    sys.exit("error: the app printed no steps")
cold = [steps for run, steps in runs.items() if run.startswith("cold")]
warm = [steps for run, steps in runs.items() if run.startswith("warm")]
print(f"{'':32}{'cold':>8}{'step':>8}   {'warm':>8}{'step':>8}   (ms, medians of {len(cold)} and {len(warm)})")
before = [0.0, 0.0]
for index, (step, _) in enumerate(warm[0] if warm else cold[0]):
    line = f"{step:32}"
    for column, group in enumerate((cold, warm)):
        times = [run[index][1] for run in group if index < len(run)]
        middle = statistics.median(times) if times else float("nan")
        line += f"{middle:8.0f}{middle - before[column]:8.0f}   "
        before[column] = middle
    print(line)
ends = sorted(run[-1][1] for run in warm)
if ends:
    print(f"first window, warm: best {ends[0]:.0f}, worst {ends[-1]:.0f}")
PYTHON
python3 -c 'import ctypes
cg = ctypes.CDLL("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics")
if cg.CGDisplayIsAsleep(cg.CGMainDisplayID()): print("The display was asleep.")'
