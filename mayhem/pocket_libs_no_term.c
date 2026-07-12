/*
 * Drop-in replacement for src/libs/libs.c used ONLY in the sanitized fuzz build of /mayhem/pocket
 * (the upstream Makefile / test build is untouched and uses the real libs.c).
 *
 * Why: upstream's embedded `term` module source (src/libs/gen/ext_term.pk.h) is a byte array with
 * NO trailing NUL, but registerModuleTerm() hands it to pkModuleAddSource(), whose lexer scans for
 * '\0'. Under AddressSanitizer this is a global-buffer-overflow that aborts inside pkNewVM() —
 * before the fuzzed input is ever read — making every input "crash" at VM init. That is a real
 * upstream bug (input-independent), not something the fuzzer should rediscover on every run, so
 * the fuzz build registers every standard module EXCEPT `term`. `import term` simply fails to
 * resolve at runtime; the lexer/compiler/VM and all other std libs stay fully fuzzable.
 */

typedef struct PKVM PKVM;

void registerModuleMath(PKVM* vm);
void registerModuleTypes(PKVM* vm);
void registerModuleTime(PKVM* vm);
void registerModuleIO(PKVM* vm);
void registerModulePath(PKVM* vm);
void registerModuleOS(PKVM* vm);
void registerModuleJson(PKVM* vm);
void registerModuleDummy(PKVM* vm);

void registerLibs(PKVM* vm) {
  registerModuleMath(vm);
  registerModuleTypes(vm);
  registerModuleTime(vm);
  registerModuleIO(vm);
  registerModulePath(vm);
  registerModuleOS(vm);
  registerModuleJson(vm);
  registerModuleDummy(vm);
}

void cleanupLibs(PKVM* vm) {
  (void)vm; /* only the term module needed cleanup; it is not registered here */
}
