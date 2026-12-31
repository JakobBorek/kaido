#!/bin/bash
# The gate for every merge: format, architecture, secrets, build, tests.
#   scripts/check.sh                      everything
#   scripts/check.sh --module Perception  one module, much faster
source "$(dirname "$0")/lib.sh"
parse_common "$@"
cd "$ROOT"

module_path() {
  case "$1" in
    ClaudeProvider|LocalProvider) echo "Sources/Providers/$1" ;;
    Wingsuit) echo Sources/WingsuitApp ;;
    wingsuit-bench) echo Sources/Bench ;;
    wingsuit-gallery) echo Sources/Gallery ;;
    *) echo "Sources/$1" ;;
  esac
}

paths=()
if [[ -n "$MODULE" ]]; then
  for name in ${MODULE//,/ }; do
    paths+=("$(module_path "$name")")
    [[ -d "Tests/${name}Tests" ]] && paths+=("Tests/${name}Tests")
  done
else
  paths=(Package.swift Sources Tests)
fi

say "Format (fix with: scripts/format.sh ${paths[*]})"
swift format lint --strict --parallel --recursive "${paths[@]}"

say "Architecture: feature modules import only WingsuitCore"
features='Perception|Watcher|Actuation|OverlayA|OverlayB|Overlay|Voice|SpeculationA|SpeculationB|Speculation|InstantLayer|Reach|Crew|ClaudeProvider|LocalProvider|Agent|AgentTools|Safety|Learning|ShellUI|SetupUI|FixtureKit|PracticeKit|BenchKit|WingsuitMocks|SnapshotKit|AppCore'
# Indented imports count too: they hide inside `#if canImport`.
bad="$(grep -rnE "^[[:space:]]*((@testable|@preconcurrency|public|package|internal|private|fileprivate) )*import ($features)([[:space:]]|\$)" \
  Sources --include='*.swift' |
  grep -vE '^Sources/(WingsuitApp|Bench|BenchKit|PracticeKit|WingsuitFixture|Gallery|FilmSet)/' |
  grep -vE '^Sources/AppCore/.*import ShellUI$' || true)"
[[ -z "$bad" ]] || fail "these imports break the module boundaries:"$'\n'"$bad"

say "Secrets and clean-room names"
if git rev-parse --git-dir >/dev/null 2>&1; then
  # Test keys are written sk-ant-test…, so anything else that looks like a key is a real one.
  leaked="$(git grep -nIE 'sk-ant-[A-Za-z0-9_-]{12,}' -- . | grep -v 'sk-ant-test' || true)"
  [[ -z "$leaked" ]] || fail "possible API key in:"$'\n'"$(cut -d: -f1,2 <<<"$leaked")"
fi
# "Continue with ChatGPT" has to say so, but only in the files that are about signing in. Two more are about what the user calls things: the page
# where a plan's limits are shown, and names the recognizer gets wrong.
named="$({
  grep -rni 'skydive' Sources assets Support
  grep -rni 'chatgpt' Sources assets Support | grep -vE \
    '/(PlanAccount|ChatGPTAccount|ResponsesShape|ChatModelProvider|PlanModel|PlanFields|ModelWish|SetupServices|Settings|ModelsPane|ModelSections|SettingsGallery|SettingsPane|AISource|PrivacyPane|EndpointModel|AppDelegate|LiveTalk|TaskRunner\+Steering|StepPage|StepButtons|CodingPane|Workshop|KnownPages|Mishearing)\.swift:'
} 2>/dev/null | cut -c1-160 || true)"
[[ -z "$named" ]] || fail "names that must not ship:"$'\n'"$named"

say "Shell scripts"
for script in scripts/*.sh; do bash -n "$script"; done

# Runs a command in a group of its own and ends all of it after so many seconds.
limited() {
  /usr/bin/perl -e '
    my $limit = shift; my $child = fork; die unless defined $child;
    if (!$child) { setpgrp; exec @ARGV; exit 127 }
    local $SIG{ALRM} = sub { print "error: no end after $limit seconds\n"; kill "TERM", -$child; sleep 1; kill "KILL", -$child; waitpid $child, 0; exit 124 };
    alarm $limit; waitpid $child, 0; exit($? >> 8 || ($? & 127 ? 1 : 0));' "$@"
}

say "Build"
scripts/build.sh ${MODULE:+--module "$MODULE"}

say "Tests"
if [[ -n "$MODULE" || ${#REST[@]} -gt 0 ]]; then
  scripts/test.sh ${MODULE:+--module "$MODULE"} ${REST[@]+"${REST[@]}"}
else
  # One process per module: some tests open real windows or end an app's run loop, and in one process they get in
  # the way of the timing of everybody else's.
  # `swift build` alone leaves the tests as they were, and --skip-build would then run an old copy.
  flags=()
  while IFS= read -r flag; do flags+=("$flag"); done < <(testing_flags)
  scripts/build.sh --build-tests --disable-xctest --enable-swift-testing ${flags[@]+"${flags[@]}"}
  failed=()
  # Trying real menu shortcuts stops the main loop now and then, and with it the whole process: half the runs ended
  # with code 0 before the other tests were done. So those tests get a process of their own.
  for name in ActuationTests.AppKitTests $(cd Tests && ls -d ./*Tests | cut -c3-); do
    others=()
    [[ "$name" == ActuationTests ]] && others=(--skip AppKitTests)
    log="$(mktemp "${TMPDIR:-/tmp}/wingsuit-check.XXXXXX")"
    # Seen once in dozens of runs: a test that waited forever. A module normally takes seconds.
    if limited 180 scripts/test.sh --skip-build --filter "^${name/./\\.}(\\.|/)" ${others[@]+"${others[@]}"} \
      >"$log" 2>&1; then
      printf '%-28s %s\n' "$name" "$(grep -oE 'Test run with .*' "$log" | tail -1)"
    else
      printf '%-28s FAILED\n' "$name"
      grep -E 'recorded an issue|error:' "$log" | grep -v ' | ' | sort -u | cut -c1-300 || true
      failed+=("$name")
    fi
    rm -f "$log"
  done
  [[ ${#failed[@]} -eq 0 ]] || fail "failed: ${failed[*]}"
fi

say "All checks passed"
