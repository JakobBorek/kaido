#!/bin/bash
# The voice test: sentences as people say them, through the real recognizer and the real engine. Prints what was lost, what was cut in
# pieces and when the app began to act.
#   scripts/hear_test.sh                     computer voices, and your own recordings if there are any
#   scripts/hear_test.sh --only click,steps  only the sentences with that in their name
#   scripts/hear_test.sh --off near,doubt    without a part of the listening, to find the one that loses words
#   scripts/hear_test.sh --taught            as if you had taught it your voice in Settings (from your other recordings)
#   scripts/hear_test.sh --music             as if the Mac were playing something, which changes how sure it has to be of a voice
#   scripts/hear_test.sh --words             only the recognizer, not the engine
#   scripts/hear_test.sh --trace             with everything that became of each sentence, as in developer mode
#   scripts/hear_test.sh --short             without the minutes of dictation
#   scripts/hear_test.sh --record            opens a window to read ten sentences into the real microphone
#   scripts/hear_test.sh --forget            deletes those recordings
# Recordings stay outside the project. Nothing goes online.
source "$(dirname "$0")/lib.sh"
cd "$ROOT"
parse_common
own="$HOME/Library/Application Support/Kaido Build/voice-test"
parts=3; out=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --only) export WINGSUIT_VOICE_ONLY="$2"; shift ;;
    --off) export WINGSUIT_VOICE_OFF="$2"; shift ;;
    --lead) export WINGSUIT_VOICE_LEAD="$2"; shift ;;
    --words) export WINGSUIT_VOICE_TASKS=0 ;;
    --taught) export WINGSUIT_VOICE_TAUGHT=1 ;;
    --music) export WINGSUIT_VOICE_MUSIC=1 ;;
    --trace) export WINGSUIT_VOICE_TRACE=1 ;;
    --short) export WINGSUIT_VOICE_SHORT=1 ;;
    --own-only) export WINGSUIT_VOICE_OWN_ONLY=1 ;;
    --parts) parts="$2"; shift ;;
    --out) out="$2"; shift ;;
    --record)
      app="${WINGSUIT_APP:-$APP}"
      [[ -d "$app" ]] || fail "no app at $app: run scripts/build_app.sh --debug first"
      open -n "$app" --args --record-voice "$own"; exit 0 ;;
    --forget) rm -rf "$own"; say "The recordings are gone."; exit 0 ;;
    *) fail "unknown: $1" ;;
  esac
  shift
done
models="$HOME/Library/Application Support/Wingsuit/models"
[[ -d "$models/parakeet-v3" ]] || fail "The speech recognizer isn't on this Mac. Choose Parakeet in Settings, Voice."
flags=(); while IFS= read -r flag; do flags+=("$flag"); done < <(testing_flags)
[[ -n "${WINGSUIT_VOICE_BUILT:-}" ]] ||
  scripts/build.sh --build-tests --disable-xctest --enable-swift-testing ${flags[@]+"${flags[@]}"} >/dev/null
# A home of its own: the models are only looked at, and nothing of the user's is touched.
home="$(mktemp -d "${TMPDIR:-/tmp}/kaido-hear.XXXXXX")"
trap 'rm -rf "$home"' EXIT
# Always at the same place: macOS prepares a model anew for every place it's at, and that takes longer than the test.
mine="$HOME/Library/Caches/dev.wingsuit.build/voice-home"
mkdir -p "$mine/models"
for model in parakeet-v3 campplus-v2; do
  [[ ! -d "$models/$model" || -d "$mine/models/$model" ]] || cp -Rc "$models/$model" "$mine/models/$model"
done
export WINGSUIT_HOME="$mine" WINGSUIT_VOICE_TEST=1 WINGSUIT_VOICE_PARTS="$parts"
[[ ! -d "$own" ]] || export WINGSUIT_VOICE_OWN="$own"
tools=/Library/Developer/CommandLineTools
[[ ! -d "$tools/Library/Developer/Frameworks" ]] ||
  export DYLD_FRAMEWORK_PATH="$tools/Library/Developer/Frameworks" DYLD_LIBRARY_PATH="$tools/Library/Developer/usr/lib"
bundle="$(ls -d "$SCRATCH"/*/debug/WingsuitPackageTests.xctest/Contents/MacOS/WingsuitPackageTests | head -1)"
helper="$(ls "$tools"/usr/libexec/swift/pm/swiftpm-testing-helper "$(xcode-select -p)"/Toolchains/XcodeDefault.xctoolchain/usr/libexec/swift/pm/swiftpm-testing-helper 2>/dev/null | head -1 || true)"
# Side by side: the recognizer has time left over while one of them compares words.
for ((part = 0; part < parts; part++)); do
  WINGSUIT_VOICE_PART=$part "$helper" --test-bundle-path "$bundle" "$bundle" --testing-library swift-testing \
    --filter VoiceTest/everyWordArrives >"$home/$part.log" 2>&1 &
done
wait || true
python3 - "$parts" "$home" "$out" <<'PY'
import pathlib, re, sys
parts, home, out = int(sys.argv[1]), pathlib.Path(sys.argv[2]), sys.argv[3]
heard, orders, bad = [], [], []
for part in range(parts):
    kind = None
    text = (home / f"{part}.log").read_text(errors="replace")
    for line in text.splitlines():
        if line.startswith("name\twords"): kind = heard; continue
        if line.startswith("name\tasked tasks"): kind = orders; continue
        if line.startswith("TRACE"): print(line[6:])
        cells = line.split("\t")
        if kind is not None and len(cells) >= 5: kind.append(cells)
    if "Test run with" not in text or "failed" in text.split("Test run with")[-1]: bad.append(text[-1500:])
heard.sort(); orders.sort()
rows = []
def show(line): rows.append(line)
if heard:
    show(f"{'':20} words lost wrong added first  pieces  over")
    for n, words, lost, wrong, added, first, pieces, over, text in heard:
        flag = "" if lost == "0" and first == "kept" and pieces == "1" else "  <"
        show(f"{n:20} {words:>5} {lost:>4} {wrong:>5} {added:>5} {first:>5} {pieces:>6} {over:>6}{flag}   {text[:230]}")
if orders:
    show(""); show(f"{'':20} tasks  asked  acted opened  whole")
    for n, tasks, asked, acted, opened, whole, text in orders: show(f"{n:20} {tasks:>5} {asked:>6} {acted:>6} {opened:>6} {whole:>6}   {text[:230]}")
show("")
def group(n): return "room" if "room-" in n else "own" if n.startswith("own-") else "computer"
for title, own in (("Computer voices", "computer"), ("Your voice", "own"), ("With somebody else in the room", "room")):
    some = [r for r in heard if group(r[0]) == own]
    if not some: continue
    words = sum(int(r[1]) for r in some); lost = sum(int(r[2]) for r in some); wrong = sum(int(r[3]) for r in some)
    print_first = sum(r[5] == "kept" for r in some)
    show(f"{title}: {len(some)} sentences, {words} words. First word kept {print_first} of {len(some)}. Lost {lost} ({100*lost/words:.1f} %), misheard {wrong} ({100*wrong/words:.1f} %), {sum(int(r[4]) for r in some)} that nobody said.")
names = {r[0] for r in orders}
def is_long(n): return any(k in n for k in ("anna-", "own-anna", "steps", "hotel", "slides", "meeting", "dark", "steuern", "termin", "schritte"))
long = [r for r in orders if is_long(r[0])]
if long:
    show(f"Instructions with pauses that stay one task with the full text: {sum(r[5] == 'yes' for r in long)} of {len(long)}. Something else than opening an app was done before they were through: {sum(r[3].startswith('-') and len(r[3]) > 1 for r in long)} times.")
    rest = [r for r in orders if not is_long(r[0])]
    if rest: show(f"Other sentences that are at most one task: {sum(int(r[1]) <= 1 for r in rest)} of {len(rest)}.")
print("\n".join(rows))
if out: pathlib.Path(out).write_text("\n".join(rows) + "\n")
for text in bad: print("A part didn't finish:\n" + text)
sys.exit(1 if bad else 0)
PY
