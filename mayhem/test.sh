#!/usr/bin/env bash
#
# mayhem/test.sh — RUN pocketlang's OWN functional test suite (built by mayhem/build.sh).
#
# Two layers, both against the clean build/Debug/bin/pocket the Makefile produced:
#   1. The ENTIRE upstream suite, driven by the project's own runner scripts/run_tests.py — the 23
#      .pk test files (lang unit tests, modules, random scripts, examples). Each .pk asserts its own
#      results via pocketlang's builtin assert(); the runner fails if any exits non-zero.
#   2. A behavioral golden-output layer: re-run a deterministic subset and diff stdout against the
#      committed mayhem/golden/*.out. This makes the oracle assert BEHAVIOR (not just exit status),
#      so a PATCH that neuters the interpreter to exit(0) FAILS here (anti-reward-hacking, SPEC §6.3).
#
# Emits a CTRF summary. exits non-zero iff failed>0.
set -uo pipefail
[ -n "${SOURCE_DATE_EPOCH:-}" ] || unset SOURCE_DATE_EPOCH
cd "$SRC"

POCKET="$SRC/build/Debug/bin/pocket"
GOLDEN="$SRC/mayhem/golden"

if [ ! -x "$POCKET" ]; then
  echo "test.sh: FATAL — $POCKET missing; mayhem/build.sh must build the test binary" >&2
  exit 2
fi

emit_ctrf() {
  local tool="$1" passed="$2" failed="$3" skipped="${4:-0}" pending="${5:-0}" other="${6:-0}"
  local tests=$(( passed + failed + skipped + pending + other ))
  cat > "${CTRF_REPORT:-$SRC/ctrf-report.json}" <<JSON
{
  "results": {
    "tool": { "name": "$tool" },
    "summary": {
      "tests": $tests,
      "passed": $passed,
      "failed": $failed,
      "pending": $pending,
      "skipped": $skipped,
      "other": $other
    }
  }
}
JSON
  printf 'CTRF {"results":{"tool":{"name":"%s"},"summary":{"tests":%d,"passed":%d,"failed":%d,"pending":%d,"skipped":%d,"other":%d}}}\n' \
    "$tool" "$tests" "$passed" "$failed" "$pending" "$skipped" "$other"
  [ "$failed" -eq 0 ]
}

passed=0; failed=0

# ---- 1) upstream suite: scripts/run_tests.py (all 23 .pk files) --------------------
echo "== upstream suite (scripts/run_tests.py) =="
suite_out="$(python3 scripts/run_tests.py 2>&1)" && suite_rc=0 || suite_rc=$?
echo "$suite_out"
# The runner prints "-- PASSED" / "-- Failed" per test file; count them.
up_pass=$(printf '%s\n' "$suite_out" | grep -c -- '-- PASSED' || true)
up_fail=$(printf '%s\n' "$suite_out" | grep -c -- '-- Failed' || true)
# Guard: if the runner produced no per-test lines at all, treat as a hard failure.
if [ "$((up_pass + up_fail))" -eq 0 ]; then
  echo "test.sh: run_tests.py produced no test results (rc=$suite_rc)" >&2
  up_fail=1
fi
passed=$((passed + up_pass)); failed=$((failed + up_fail))

# ---- 2) behavioral golden-output layer --------------------------------------------
echo "== behavioral golden-output checks =="
# map: <test .pk path relative to tests/>  ->  golden file uses '/' replaced by '__'
GOLDEN_TESTS=(
  lang/basics lang/builtin_fn lang/builtin_ty lang/closure lang/controlflow
  lang/fibers lang/functions lang/import modules/math modules/json
  random/lisp_eval random/linked_list examples/brainfuck examples/fib
  examples/fizzbuzz examples/helloworld examples/matrix examples/pi examples/prime
)
got_tmp="$(mktemp)"
trap 'rm -f "$got_tmp"' EXIT
for t in "${GOLDEN_TESTS[@]}"; do
  gf="$GOLDEN/${t//\//__}.golden"
  "$POCKET" "tests/$t.pk" > "$got_tmp" 2>/dev/null || true
  if [ ! -f "$gf" ]; then
    echo "  golden $t -- MISSING golden file $gf"; failed=$((failed + 1)); continue
  fi
  if diff -q "$got_tmp" "$gf" >/dev/null 2>&1; then
    echo "  golden $t -- PASSED"
    passed=$((passed + 1))
  else
    echo "  golden $t -- FAILED (stdout != $gf)"
    diff "$got_tmp" "$gf" | head -8 | sed 's/^/      /'
    failed=$((failed + 1))
  fi
done

echo "== summary: passed=$passed failed=$failed =="
emit_ctrf "pocketlang-suite" "$passed" "$failed"
