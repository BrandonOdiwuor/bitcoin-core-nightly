cdash_extends(functional)
cdash_use(asan)
# The test framework starts bitcoind itself, so CTest can't collect its logs.
cdash_tests(RUNNER plain)
# Unlike unit-asan, without the initialization order checks.
set(CDASH_SANITIZER_OPTIONS "detect_leaks=1:abort_on_error=1:detect_stack_use_after_return=1")
