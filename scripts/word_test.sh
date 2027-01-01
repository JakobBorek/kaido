#!/bin/bash
# How long after the word itself something is seen: the box after "dictate", the app after "Spotify", the red microphone after "mute". Computer
# voices through the real recognizer at the speed they speak, so it takes a minute. Nothing goes online, and nothing is opened.
#   ONLY=WhatsApp READINGS=1 scripts/word_test.sh   some of the sentences, with everything the recognizer made of them
source "$(dirname "$0")/lib.sh"
cd "$ROOT"
parse_common
models="$HOME/Library/Application Support/Wingsuit/models"
[[ -d "$models/parakeet-v3" ]] || fail "The speech recognizer isn't on this Mac. Choose Parakeet in Settings, Voice."
flags=(); while IFS= read -r flag; do flags+=("$flag"); done < <(testing_flags)
[[ -n "${WINGSUIT_VOICE_BUILT:-}" ]] ||
  scripts/build.sh --build-tests --disable-xctest --enable-swift-testing ${flags[@]+"${flags[@]}"} >/dev/null
home="$(mktemp -d "${TMPDIR:-/tmp}/kaido-word.XXXXXX")"
trap 'rm -rf "$home"' EXIT
# Always at the same place, see hear_test.sh.
mine="$HOME/Library/Caches/dev.wingsuit.build/voice-home"
mkdir -p "$mine/models"
[[ -d "$mine/models/parakeet-v3" ]] || cp -Rc "$models/parakeet-v3" "$mine/models/parakeet-v3"
parts="${PARTS:-4}"
[[ -z "${ONLY:-}" ]] || export WINGSUIT_WORD_ONLY="$ONLY"
export WINGSUIT_HOME="$mine" WINGSUIT_WORD_TEST=1 WINGSUIT_WORD_PARTS="$parts"
tools=/Library/Developer/CommandLineTools
[[ ! -d "$tools/Library/Developer/Frameworks" ]] ||
  export DYLD_FRAMEWORK_PATH="$tools/Library/Developer/Frameworks" DYLD_LIBRARY_PATH="$tools/Library/Developer/usr/lib"
bundle="$(ls -d "$SCRATCH"/*/debug/WingsuitPackageTests.xctest/Contents/MacOS/WingsuitPackageTests | head -1)"
helper="$(ls "$tools"/usr/libexec/swift/pm/swiftpm-testing-helper "$(xcode-select -p)"/Toolchains/XcodeDefault.xctoolchain/usr/libexec/swift/pm/swiftpm-testing-helper 2>/dev/null | head -1 || true)"
for ((part = 0; part < parts; part++)); do
  WINGSUIT_WORD_PART=$part "$helper" --test-bundle-path "$bundle" "$bundle" --testing-library swift-testing \
    --filter AtTheWord >"$home/$part.log" 2>&1 &
done
wait || true
python3 - "$parts" "$home" "${READINGS:-}" <<'PY'
import pathlib, statistics, sys
parts, home, readings = int(sys.argv[1]), pathlib.Path(sys.argv[2]), sys.argv[3]
rows, bad = [], []
for part in range(parts):
    text = (home / f"{part}.log").read_text(errors="replace")
    for line in text.splitlines():
        cells = line.split("\t")
        if len(cells) == 6 and cells[0] != "voice": rows.append(cells)
    if "passed" not in text.split("Test run with")[-1]: bad.append(text[-1500:])
names = {"box": "the box after “dictate”", "app": "the app after its name", "mute": "the red microphone after “mute”"}
for wish, name in names.items():
    some = [r for r in rows if r[1] == wish]
    print(f"\n{name}: seconds after the end of the word\n  before    now")
    for voice, _, before, now, sentence, heard in some:
        print(f"  {before:>6} {now:>6}  {sentence}  ({voice})")
        if readings or now == "-": print("       " + heard)
    was = [float(r[2]) for r in some if r[2] != "-"]; now = [float(r[3]) for r in some if r[3] != "-"]
    if was and now: print(f"  median {statistics.median(was):.2f} -> {statistics.median(now):.2f}, slowest {max(was):.2f} -> {max(now):.2f}")
wrong = [r for r in rows if r[1] == "nothing" and r[3] != "-"]
print(f"\nSentences where nothing should happen early: {sum(r[1] == 'nothing' for r in rows)}, and it did {len(wrong)} times")
for r in wrong: print("  " + r[4] + "\n     " + r[5])
for text in bad: print("A part didn't finish:\n" + text)
sys.exit(1 if bad else 0)
PY
