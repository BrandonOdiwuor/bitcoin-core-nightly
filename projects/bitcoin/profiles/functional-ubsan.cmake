cdash_extends(functional)
cdash_use(ubsan)
# The test framework starts bitcoind itself, so CTest can't collect its logs.
cdash_tests(RUNNER plain)
# Tests check stderr, so keep the sanitizer quiet unless it finds an error.
string(REPLACE "verbosity=1" "print_suppressions=0" CDASH_SANITIZER_OPTIONS "${CDASH_SANITIZER_OPTIONS}")
