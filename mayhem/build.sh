#!/usr/bin/env bash
#
# mayhem/build.sh — build pocketlang's fuzz target + its own test suite.
#
# pocketlang is a small embeddable scripting language written in C. The Mayhem target is an
# in-process libFuzzer harness (mayhem/fuzz_pocket.c) that feeds the fuzz bytes as a pocketlang
# source string to pkRunString() — the exact code path the `pocket` CLI drives (lex -> compile ->
# VM). We use libFuzzer rather than the raw `pocket @@` CLI because the sanitized CLI, though it
# runs, produced a 0-edge / "Run Failed" under Mayhem's binary-only coverage tracer (run #20 ended
# edges=0). The in-process harness gets coverage from SanitizerCoverage source instrumentation, so
# edges are recorded directly. The historical target NAME `pocket` (project pocketlang) is kept.
#
# Builds:
#   (a) /mayhem/pocket        — the libFuzzer harness + whole interpreter, built with
#                               $SANITIZER_FLAGS + -fsanitize=fuzzer + $DEBUG_FLAGS.
#   (b) build/Debug/bin/pocket — a clean (unsanitized) debug build produced by the project's own
#                               Makefile, so mayhem/test.sh can run the upstream suite
#                               (scripts/run_tests.py) against the binary it expects.
set -euo pipefail

# clang rejects SOURCE_DATE_EPOCH='' (empty) — it must be unset or a valid integer.
[ -n "${SOURCE_DATE_EPOCH:-}" ] || unset SOURCE_DATE_EPOCH

: "${SANITIZER_FLAGS=-fsanitize=address,undefined -fno-sanitize-recover=all -fno-omit-frame-pointer}"
: "${LIB_FUZZING_ENGINE:=-fsanitize=fuzzer}"
: "${DEBUG_FLAGS:=-g -gdwarf-3}"
: "${CC:=clang}"
: "${MAYHEM_JOBS:=$(nproc)}"
: "${COVERAGE_FLAGS=}"
export SANITIZER_FLAGS LIB_FUZZING_ENGINE DEBUG_FLAGS CC MAYHEM_JOBS COVERAGE_FLAGS

cd "$SRC"

# Source layout: mirror the upstream Makefile's LIBRARY/CORE source list — core + libs (NOT cli,
# whose main.c owns `main`; libFuzzer supplies its own). The vendored cJSON/cwalk are NOT compiled
# separately: std_json.c / std_path.c amalgamate them via an inline `#include "...c"`, so listing
# thirdparty here too would multiply-define their symbols.
#
# The SANITIZED build swaps libs.c + std_term.c for mayhem/pocket_libs_no_term.c: the embedded
# term-module source (src/libs/gen/ext_term.pk.h) is not NUL-terminated, so under ASan pkNewVM()
# aborts with a global-buffer-overflow at VM init, before any fuzzed input is read (real upstream
# bug, but input-independent). See mayhem/pocket_libs_no_term.c for details. The unsanitized test
# build below still uses the stock Makefile sources, term module included.
SRCS=(src/core/*.c mayhem/pocket_libs_no_term.c mayhem/fuzz_pocket.c)
for f in src/libs/*.c; do
  case "$f" in src/libs/libs.c|src/libs/std_term.c) ;; *) SRCS+=("$f");; esac
done

# (a) libFuzzer target. Build the WHOLE interpreter with $SANITIZER_FLAGS + $LIB_FUZZING_ENGINE so
#     the fuzzed code (lexer/compiler/VM) is instrumented for coverage, and $DEBUG_FLAGS AFTER so
#     -gdwarf-3 wins. -fno-sanitize=null relaxes ONE benign, ubiquitous UBSan check: the GC marks
#     fibers via `&fiber->caller->_super` (value.c) where `_super` is the first field (offset 0), so
#     when caller/native/error is NULL this is a no-op null+0 that UBSan flags as "member access
#     within null pointer" on ~every GC — it would swamp the run with one benign finding and stall
#     exploration. ASan and all other UBSan checks stay ON and halting, so real memory/UB defects in
#     the interpreter are still caught. -Wl,--wrap=exit lets the harness trap the exit() builtin.
$CC $SANITIZER_FLAGS $LIB_FUZZING_ENGINE -fno-sanitize=null $DEBUG_FLAGS -fPIC -I src/include \
    "${SRCS[@]}" -lm -ldl -Wl,--wrap=exit -o /mayhem/pocket

# (b) Upstream test build (project's normal flags, no sanitizer) via its own Makefile, so
#     scripts/run_tests.py finds build/Debug/bin/pocket. $COVERAGE_FLAGS (empty by default) is
#     appended to CFLAGS so an optional coverage build instruments this suite only.
make -j"$MAYHEM_JOBS" CC="$CC" CFLAGS="-fPIC ${COVERAGE_FLAGS}" debug

test -x /mayhem/pocket
test -x build/Debug/bin/pocket
echo "build.sh: OK — /mayhem/pocket (sanitized) + build/Debug/bin/pocket (test build)"
