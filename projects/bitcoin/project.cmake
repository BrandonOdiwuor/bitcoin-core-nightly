# Settings shared by every Bitcoin Core profile.
cdash_default(CTEST_SOURCE_DIRECTORY "$ENV{BITCOIN_SOURCE_DIR}")
set(CDASH_DEFAULT_PROFILE unit)

cdash_configure(
  -DCMAKE_BUILD_TYPE=RelWithDebInfo
  -DBUILD_GUI=OFF
  -DBUILD_GUI_TESTS=OFF
  -DBUILD_BENCH=OFF
  -DBUILD_FUZZ_BINARY=OFF
  -DENABLE_IPC=OFF
)

# Bitcoin Core's own build options for sanitizers and extra flags.
set(CDASH_SANITIZER_OPTION SANITIZERS)
set(CDASH_UBSAN_CHECKS undefined,integer,float-divide-by-zero)
set(CDASH_SUPPRESSIONS_DIR test/sanitizer_suppressions)
set(CDASH_C_FLAGS_OPTION APPEND_CFLAGS)
set(CDASH_CXX_FLAGS_OPTION APPEND_CXXFLAGS)
set(CDASH_LINK_FLAGS_OPTION APPEND_LDFLAGS)

set(CDASH_COVERAGE_SOURCES src)
set(CDASH_COVERAGE_IGNORE "src/crc32c/|src/leveldb/|src/minisketch/|src/secp256k1/|src/test/")
