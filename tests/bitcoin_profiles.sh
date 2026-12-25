#!/usr/bin/env bash
# Dry-run checks for all 16 Bitcoin Core profiles + end-to-end mock tests for
# cross-* and fuzz-coverage. Self-contained (uses a temp mock Bitcoin tree).
set -u
cd "$(dirname "$0")/.." || exit 1
port="${PORT:-18085}"
TMP="$(mktemp -d)"
CAPTURE="$TMP/capture"
mkdir -p "$CAPTURE"
python3 tests/fake_cdash.py "$port" "$CAPTURE" & server=$!
trap 'kill $server 2>/dev/null || true; rm -rf "$TMP"' EXIT
sleep 0.5
failures=0
passed=0

ok()   { echo "ok    $1"; passed=$((passed + 1)); }
fail() { echo "FAIL  $1"; failures=$((failures + 1)); }

# Self-contained mock Bitcoin Core tree (read-only safe, no real Bitcoin build needed)
BTC="$TMP/bitcoin"
mkdir -p "$BTC/src" "$BTC/test/sanitizer_suppressions"
cat > "$BTC/CMakeLists.txt" <<'EOF'
cmake_minimum_required(VERSION 3.25)
project(bitcoin_mock CXX)
enable_testing()
add_executable(dummy src/main.cpp)
add_test(NAME dummy_test COMMAND dummy)
EOF
cat > "$BTC/src/main.cpp" <<'EOF'
int main() { return 0; }
EOF
for s in lsan ubsan tsan valgrind.supp; do
  echo "# mock suppression" > "$BTC/test/sanitizer_suppressions/$s"
done

OS=$(uname -s | tr '[:upper:]' '[:lower:]')
ARCH=$(uname -m)

# 1. Dry-run all 16 profiles and assert key settings
check_dry() {
  local profile="$1" exp_comp="$2" exp_name="$3" exp_opt="$4"; shift 4
  local out
  out=$(BITCOIN_SOURCE_DIR="$BTC" ctest -S core/cdash.cmake -V     -DCDASH_CONFIG=projects/bitcoin -DCDASH_PROFILE="$profile"     -DCDASH_DRY_RUN=ON "$@" 2>&1)
  local rc=$?
  if [ "$rc" -eq 0 ]     && echo "$out" | grep -q "CDASH_COMPILER: $exp_comp"     && echo "$out" | grep -q "CTEST_BUILD_NAME: $exp_name"     && echo "$out" | grep -q -- "$exp_opt"; then
    ok "dry-run $profile ($exp_name)"
  else
    fail "dry-run $profile (rc=$rc)"
    echo "$out" | tail -25
  fi
}

check_dry unit                clang     "${OS}-${ARCH}-clang-unit-ninja"                "-DENABLE_WALLET=ON"
check_dry unit-nowallet       clang     "${OS}-${ARCH}-clang-unit-nowallet-ninja"       "-DENABLE_WALLET=OFF"
check_dry unit-gcc            gcc       "${OS}-${ARCH}-gcc-unit-gcc-ninja"              "-DCMAKE_C_COMPILER=gcc"
check_dry unit-asan           clang     "${OS}-${ARCH}-clang-unit-asan-ninja"           "-DSANITIZERS=address"
check_dry unit-ubsan          clang     "${OS}-${ARCH}-clang-unit-ubsan-ninja"          "-DSANITIZERS=undefined,integer,float-divide-by-zero"
check_dry unit-tsan           clang     "${OS}-${ARCH}-clang-unit-tsan-ninja"           "-DSANITIZERS=thread"
check_dry unit-valgrind       clang     "${OS}-${ARCH}-clang-unit-valgrind-ninja"       "CDASH_TEST_RUNNER: memcheck"
check_dry unit-coverage       clang     "${OS}-${ARCH}-clang-unit-coverage-ninja"       "-DAPPEND_CFLAGS=-fprofile-instr-generate -fcoverage-mapping"
check_dry functional          clang     "${OS}-${ARCH}-clang-functional-ninja"          "-DBUILD_FUNCTIONAL_TESTS=ON"
check_dry functional-asan     clang     "${OS}-${ARCH}-clang-functional-asan-ninja"     "-DSANITIZERS=address"
check_dry functional-ubsan    clang     "${OS}-${ARCH}-clang-functional-ubsan-ninja"    "-DSANITIZERS=undefined,integer,float-divide-by-zero"
check_dry functional-coverage clang     "${OS}-${ARCH}-clang-functional-coverage-ninja" "-DBUILD_FUNCTIONAL_TESTS=ON"
check_dry fuzz-coverage       clang     "${OS}-${ARCH}-clang-fuzz-coverage-ninja"       "-DBUILD_FOR_FUZZING=ON"
check_dry cross-aarch64       toolchain "${OS}-aarch64-gcc-cross-ninja"                  "-DCMAKE_TOOLCHAIN_FILE=$BTC/depends/aarch64-linux-gnu/toolchain.cmake"
check_dry cross-arm           toolchain "${OS}-arm-gcc-cross-ninja"                        "-DCMAKE_CXX_FLAGS=-Wno-psabi"
check_dry cross-win64         toolchain "${OS}-win64-gcc-cross-ninja"                      "-DREDUCE_EXPORTS=ON"

# Verify empty CDASH_PROFILE defaults to unit for Bitcoin
out=$(BITCOIN_SOURCE_DIR="$BTC" ctest -S core/cdash.cmake -V   -DCDASH_CONFIG=projects/bitcoin -DCDASH_DRY_RUN=ON 2>&1)
echo "$out" | grep -q "CDASH_PROFILE: unit"   && ok "default Bitcoin profile: empty CDASH_PROFILE -> unit"   || fail "default Bitcoin profile did not resolve to unit"

# Verify cross profiles do NOT emit host -DCMAKE_C_COMPILER
out=$(BITCOIN_SOURCE_DIR="$BTC" ctest -S core/cdash.cmake -V   -DCDASH_CONFIG=projects/bitcoin -DCDASH_PROFILE=cross-aarch64   -DCDASH_CROSS_EMULATOR=/bin/true -DCDASH_CROSS_TIMEOUT=777 -DCDASH_DRY_RUN=ON 2>&1)
if ! echo "$out" | grep -q -- "-DCMAKE_C_COMPILER="   && echo "$out" | grep -q "CTEST_TEST_TIMEOUT: 777"   && echo "$out" | grep -q -- "-DCMAKE_CROSSCOMPILING_EMULATOR=/bin/true"; then
  ok "cross-aarch64: toolchain mode (no host compiler), CDASH_CROSS_TIMEOUT=777 wired"
else
  fail "cross-aarch64 toolchain/timeout check failed"
  echo "$out"
fi

# 2. End-to-end cross-aarch64 with mock toolchain + CDASH_CROSS_TEST=OFF -> skipped test, exit 0
cat > "$TMP/mock-tc.cmake" <<'EOF'
set(CMAKE_C_COMPILER /usr/bin/gcc)
set(CMAKE_CXX_COMPILER /usr/bin/g++)
EOF
rm -rf "$BTC/build-cross-aarch64"
BITCOIN_SOURCE_DIR="$BTC" ctest -S core/cdash.cmake -V   -DCDASH_CONFIG=projects/bitcoin -DCDASH_PROFILE=cross-aarch64   -DCDASH_CROSS_TOOLCHAIN="$TMP/mock-tc.cmake"   -DCDASH_CROSS_TEST=OFF -DCDASH_SUBMIT=OFF > "$TMP/cross1.log" 2>&1
rc=$?
st=$(python3 -c 'import json; d=json.load(open("'"$BTC"'/build-cross-aarch64/cdash-result.json")); print(d["category"], d["test"]["status"])' 2>/dev/null)
[ "$rc" -eq 0 ] && [ "$st" = "success skipped" ]   && ok "cross-aarch64 end-to-end (CDASH_CROSS_TEST=OFF): skipped test, exit 0"   || fail "cross-aarch64 skip test failed (rc=$rc, st='$st')"

# 3. End-to-end cross-win64 with mock toolchain + mock wine emulator (verifies wineboot --init)
cat > "$TMP/mock-wine" <<'EOF'
#!/usr/bin/env bash
echo "wine $*" >> "$WINE_LOG"
if [ "$1" = "wineboot" ]; then exit 0; fi
exec "$@"
EOF
chmod +x "$TMP/mock-wine"
export WINE_LOG="$TMP/wine.log"
: > "$WINE_LOG"
rm -rf "$BTC/build-cross-win64"
BITCOIN_SOURCE_DIR="$BTC" ctest -S core/cdash.cmake -V   -DCDASH_CONFIG=projects/bitcoin -DCDASH_PROFILE=cross-win64   -DCDASH_CROSS_TOOLCHAIN="$TMP/mock-tc.cmake"   -DCDASH_CROSS_EMULATOR="$TMP/mock-wine"   -DCDASH_SUBMIT=OFF > "$TMP/cross2.log" 2>&1
rc=$?
if [ "$rc" -eq 0 ] && grep -q "wine wineboot --init" "$WINE_LOG"; then
  ok "cross-win64 end-to-end (mock wine): wineboot --init ran, tests passed, exit 0"
else
  fail "cross-win64 mock wine test failed (rc=$rc)"
  tail -20 "$TMP/cross2.log"
fi

# 4. End-to-end fuzz-coverage with mock bin/fuzz, fake corpus, stub llvm-profdata/llvm-cov, fake_cdash
mkdir -p "$TMP/stubbin"
cat > "$TMP/stubbin/clang" <<'EOF'
#!/usr/bin/env bash
args=()
for a in "$@"; do
  case "$a" in
    -fprofile-instr-generate|-fcoverage-mapping) ;;
    *) args+=("$a") ;;
  esac
done
exec /usr/bin/gcc "${args[@]}"
EOF
cat > "$TMP/stubbin/clang++" <<'EOF'
#!/usr/bin/env bash
args=()
for a in "$@"; do
  case "$a" in
    -fprofile-instr-generate|-fcoverage-mapping) ;;
    *) args+=("$a") ;;
  esac
done
exec /usr/bin/g++ "${args[@]}"
EOF
cat > "$TMP/stubbin/llvm-profdata" <<'EOF'
#!/usr/bin/env bash
out=""
prev=""
for a in "$@"; do
  if [ "$prev" = "-o" ]; then out="$a"; fi
  prev="$a"
done
[ -n "$out" ] && echo "merged" > "$out"
exit 0
EOF
cat > "$TMP/stubbin/llvm-cov" <<'EOF'
#!/usr/bin/env bash
sub="$1"
if [ "$sub" = "show" ]; then
  for a in "$@"; do
    case "$a" in
      -output-dir=*)
        d="${a#-output-dir=}"
        mkdir -p "$d"
        echo "<html>ok</html>" > "$d/index.html"
        ;;
    esac
  done
elif [ "$sub" = "export" ]; then
  echo "SF:$FUZZ_SRC_FILE"
  echo "DA:1,1"
  echo "end_of_record"
elif [ "$sub" = "report" ]; then
  echo "Filename Regions Missed Cover"
  echo "TOTAL 10 2 80.00%"
fi
exit 0
EOF
chmod +x "$TMP/stubbin/"*

FUZZ_BTC="$TMP/fuzz_btc"
mkdir -p "$FUZZ_BTC/src" "$TMP/qa-assets/fuzz_corpora/alpha"
echo "seed1" > "$TMP/qa-assets/fuzz_corpora/alpha/001"
echo "seed2" > "$TMP/qa-assets/fuzz_corpora/alpha/002"
cat > "$FUZZ_BTC/src/fuzz.cpp" <<'EOF'
#include <cstdlib>
#include <fstream>
#include <iostream>
int main() {
  if (std::getenv("PRINT_ALL_FUZZ_TARGETS_AND_ABORT")) {
    std::cout << "alpha\nbeta\nskipme\n";
    return 1;
  }
  const char* p = std::getenv("LLVM_PROFILE_FILE");
  if (p && *p) {
    std::ofstream f(p);
    f << "profraw";
  }
  return 0;
}
EOF
cat > "$FUZZ_BTC/CMakeLists.txt" <<'EOF'
cmake_minimum_required(VERSION 3.25)
project(bitcoin_fuzz_mock CXX)
enable_testing()
set(CMAKE_RUNTIME_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/bin")
add_executable(fuzz src/fuzz.cpp)
EOF

export FUZZ_SRC_FILE="$FUZZ_BTC/src/fuzz.cpp"
rm -rf "$CAPTURE/files/"*
PATH="$TMP/stubbin:$PATH" BITCOIN_SOURCE_DIR="$FUZZ_BTC" ctest -S core/cdash.cmake -V   -DCDASH_CONFIG=projects/bitcoin -DCDASH_PROFILE=fuzz-coverage   -DCDASH_FUZZ_TARGETS=ALL   -DCDASH_FUZZ_EXCLUDE_TARGETS=skipme   -DCDASH_FUZZ_CORPUS_DIR="$TMP/qa-assets"   -DCTEST_SUBMIT_URL="http://127.0.0.1:$port/submit.php?project=fuzz" > "$TMP/fuzz.log" 2>&1
rc=$?
FB="$FUZZ_BTC/build-fuzz-coverage"
if [ "$rc" -eq 0 ]   && [ -f "$FB/coverage_summary_alpha.txt" ]   && [ -f "$FB/coverage_summary_beta.txt" ]   && [ ! -f "$FB/coverage_summary_skipme.txt" ]   && [ -f "$FB/fuzz_coverage_notes.txt" ]   && grep -q "alpha: .*qa-assets/fuzz_corpora/alpha (2 of the files)" "$FB/fuzz_coverage_notes.txt"   && grep -q "beta: synthetic (32 generated files)" "$FB/fuzz_coverage_notes.txt"   && ls "$CAPTURE/files/"*Coverage*.xml >/dev/null 2>&1   && ls "$CAPTURE/files/"*Notes*.xml >/dev/null 2>&1; then
  ok "fuzz-coverage end-to-end (mock bin/fuzz + stub llvm-cov): ALL discovery, exclude, corpus+synthetic, per-target, Coverage+Notes submit"
else
  fail "fuzz-coverage end-to-end test failed (rc=$rc)"
  tail -30 "$TMP/fuzz.log"
fi

echo "Summary: $passed passed, $failures failed"
[ "$failures" -eq 0 ]
