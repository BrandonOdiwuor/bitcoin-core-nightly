# Valgrind memcheck.
find_program(CTEST_MEMORYCHECK_COMMAND valgrind REQUIRED)
set(CTEST_MEMORYCHECK_TYPE "Valgrind")
set(CTEST_MEMORYCHECK_COMMAND_OPTIONS "--error-exitcode=1 --leak-check=full --show-leak-kinds=definite --errors-for-leak-kinds=definite --track-origins=yes --error-limit=no --child-silent-after-fork=yes")
cdash_suppressions(CTEST_MEMORYCHECK_SUPPRESSIONS_FILE valgrind.supp)
set(CTEST_TEST_TIMEOUT 7200)
cdash_tests(RUNNER memcheck)
