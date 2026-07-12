/*
 * mayhem/fuzz_pocket.c — in-process libFuzzer harness for the pocketlang interpreter.
 *
 * WHY libFuzzer (not the raw `pocket @@` CLI): the historical target fuzzed the CLI binary as a
 * black-box file-input target. Rebuilt with ASan+UBSan it still RUNS, but Mayhem's binary-only
 * coverage tracer recorded 0 edges for it (the first sanitized run, #20, ended with edges=0 while
 * still finding defects) — a 0-edge / "Run Failed" per SPEC §6.2/PORTING.md, i.e. an unfuzzable raw
 * CLI. Per the porting guidance we convert it to an in-process libFuzzer harness driving the SAME
 * code path (pkRunString -> lex -> compile -> VM), so coverage comes from SanitizerCoverage source
 * instrumentation and edges are recorded directly. Target NAME stays "pocket" (run-history parity).
 *
 * The harness feeds the raw fuzz bytes as a pocketlang source string to a fresh VM each iteration.
 * pkRunString() lexes, compiles and runs it — exactly what `pocket <file>` does. A per-iteration VM
 * keeps inputs independent.
 */
#include <setjmp.h>
#include <stddef.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#include "pocketlang.h"

/* Disable ASan's exit-time leak report: pocketlang is garbage-collected and an input that errors
 * out (or calls the exit() builtin, see below) can leave the GC heap unreclaimed — a benign,
 * input-shaped "leak" that would otherwise mask real use-after-free/overflow defects. */
const char *__asan_default_options(void) { return "detect_leaks=0"; }

/* pocketlang's core `exit()` builtin calls C exit() directly (src/core/core.c: coreExit), which
 * would tear down the whole fuzzer process on any input that happens to call it. We link with
 * -Wl,--wrap=exit and, while a script is running, longjmp back out instead so the iteration simply
 * ends. Outside a run (e.g. libFuzzer's own teardown) we defer to the real exit(). */
static jmp_buf g_exit_env;
static int g_in_run = 0;
extern void __real_exit(int status) __attribute__((noreturn));
void __wrap_exit(int status) {
  if (g_in_run) { g_in_run = 0; longjmp(g_exit_env, (status == 0) ? 1 : status); }
  __real_exit(status);
}

/* Silence interpreter stdout/stderr so fuzzing isn't dominated by I/O. */
static void nop_write(PKVM *vm, const char *text) { (void)vm; (void)text; }
/* Block filesystem-backed imports: unknown module paths resolve to NULL (a clean compile error)
 * instead of touching the disk. Builtin modules (math/io/json/…) still import — they live in the
 * VM's module map and never reach these callbacks. */
static char *no_resolve(PKVM *vm, const char *from, const char *path) {
  (void)vm; (void)from; (void)path; return NULL;
}
static char *no_load(PKVM *vm, const char *path) { (void)vm; (void)path; return NULL; }

int LLVMFuzzerTestOneInput(const uint8_t *data, size_t size) {
  char *src = (char *)malloc(size + 1);
  if (!src) return 0;
  if (size) memcpy(src, data, size);
  src[size] = '\0';

  PkConfiguration cfg = pkNewConfiguration();
  cfg.stdout_write = nop_write;
  cfg.stderr_write = nop_write;
  cfg.resolve_path_fn = no_resolve;
  cfg.load_script_fn = no_load;

  PKVM *vm = pkNewVM(&cfg);
  g_in_run = 1;
  if (setjmp(g_exit_env) == 0) {
    pkRunString(vm, src);
  }
  g_in_run = 0;
  pkFreeVM(vm);

  free(src);
  return 0;
}
