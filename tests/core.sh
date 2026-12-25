#!/usr/bin/env bash
# Runs the example project and unit/integration checks through core/.
# Needs CMake, Ninja, GCC, Valgrind and python3. Set COMPILER to use another
# compiler for the sanitizers.
set -u
cd "$(dirname "$0")/.." || exit 1
compiler="${COMPILER:-gcc}"
port="${PORT:-18080}"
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

# Before CMake 4.1, ctest -S can't choose its exit code: every failure is 255.
exits() {
  [ "$1" -eq "$2" ] || { [ "$old_cmake" = 1 ] && [ "$2" -ne 0 ] && [ "$1" -eq 255 ]; }
}
old_cmake=0
[ "$(printf '4.1\n%s\n' "$(ctest --version | awk 'NR==1{print $3}')" | sort -V | head -1)" = 4.1 ] || old_cmake=1

# check <expected category> <expected exit_code> <profile> [ctest -S options...]
check() {
  local want="$1" want_rc="$2" profile="$3"; shift 3
  rm -rf "example/build-$profile"
  ctest -S core/cdash.cmake -V -DCDASH_CONFIG=example/ci -DCDASH_PROFILE="$profile" \
    -DCDASH_COMPILER="$compiler" "$@" > "$TMP/core-test.log" 2>&1
  local rc=$?
  local got
  got=$(python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print(d["category"], d["exit_code"])' \
    "example/build-$profile/cdash-result.json" 2>/dev/null || echo "MISSING -1")
  if [ "$got" = "$want $want_rc" ] && exits "$rc" "$want_rc"; then
    ok "$profile $* -> $want (exit $rc)"
  else
    fail "$profile $* -> '$got' (actual exit $rc), expected '$want $want_rc'"
    tail -20 "$TMP/core-test.log"
  fi
}

off=-DCDASH_SUBMIT=OFF
for profile in default asan ubsan tsan valgrind; do
  check success 0 "$profile" $off
done

# Real problems must fail the right stage with exact exit codes.
check configure 10 default $off "-DCDASH_CONFIGURE_OPTIONS=-DCMAKE_TOOLCHAIN_FILE=/missing"
check build     11 default $off "-DCDASH_CONFIGURE_OPTIONS=-DBREAK_BUILD=ON"
check test      12 default $off "-DCDASH_CONFIGURE_OPTIONS=-DBUG=3"
check test      12 asan    $off "-DCDASH_CONFIGURE_OPTIONS=-DBUG=1"
check test      12 ubsan   $off "-DCDASH_CONFIGURE_OPTIONS=-DBUG=2"
check test      12 valgrind $off "-DCDASH_CONFIGURE_OPTIONS=-DBUG=1"
check test      12 default $off "-DCDASH_TEST_ARGS=INCLUDE_LABEL;nothing-has-this-label"

# Submission modes: valid build ID, missing build ID, HTTP 500, connection refused.
check success   0  default "-DCTEST_SUBMIT_URL=http://127.0.0.1:$port/submit.php?project=x"
bid=$(python3 -c 'import json; print(json.load(open("example/build-default/cdash-result.json"))["cdash_build_id"])')
[ "$bid" = "7" ] && ok "cdash_build_id recorded in cdash-result.json ($bid)" || fail "expected cdash_build_id=7, got '$bid'"

check submit    22 default "-DCTEST_SUBMIT_URL=http://127.0.0.1:$port/wrong.php?project=x"
check submit    22 default "-DCTEST_SUBMIT_URL=http://127.0.0.1:$port/reject.php?project=x" -DCDASH_SUBMIT_RETRY_COUNT=1 -DCDASH_SUBMIT_RETRY_DELAY=0
check submit    22 default "-DCTEST_SUBMIT_URL=http://127.0.0.1:1/submit.php?project=x" -DCDASH_SUBMIT_RETRY_COUNT=1 -DCDASH_SUBMIT_RETRY_DELAY=0

# --- Mock-tool LLVM coverage tests (stub clang/llvm-profdata/llvm-cov) ---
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
echo "llvm-profdata $*" >> "$STUB_LOG"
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
echo "llvm-cov $*" >> "$STUB_LOG"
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
  if [ "${STUB_FAIL_EXPORT:-0}" = "1" ]; then exit 2; fi
  echo "SF:$STUB_SRC_FILE"
  echo "DA:1,1"
  echo "end_of_record"
elif [ "$sub" = "report" ]; then
  echo "Filename Regions Missed Cover"
  echo "TOTAL 1 0 100.00%"
fi
exit 0
EOF
chmod +x "$TMP/stubbin/"*

# Build a small mock project for coverage + toolchain + hooks + overrides tests
MOCK_PROJ="$TMP/mockproj"
mkdir -p "$MOCK_PROJ/src" "$MOCK_PROJ/ci/profiles" "$MOCK_PROJ/ci/features"
cat > "$MOCK_PROJ/src/main.cpp" <<'EOF'
int main() { return 0; }
EOF
cat > "$MOCK_PROJ/CMakeLists.txt" <<'EOF'
cmake_minimum_required(VERSION 3.25)
project(mockproj CXX)
enable_testing()
add_executable(app src/main.cpp)
add_test(NAME t_nested_profraw COMMAND bash -c "mkdir -p \"\$(dirname \"\$LLVM_PROFILE_FILE\")/nested\" && touch \"\$(dirname \"\$LLVM_PROFILE_FILE\")/nested/sub.profraw\"")
set_tests_properties(t_nested_profraw PROPERTIES LABELS "unit")
add_test(NAME t_other COMMAND app)
set_tests_properties(t_other PROPERTIES LABELS "other")
EOF
cat > "$MOCK_PROJ/ci/project.cmake" <<EOF
set(CTEST_SOURCE_DIRECTORY "$MOCK_PROJ")
set(CDASH_DEFAULT_PROFILE unit)
set(CDASH_COVERAGE_SOURCES src)
EOF
cat > "$MOCK_PROJ/ci/profiles/unit.cmake" <<'EOF'
cdash_compiler(gcc)
cdash_tests(INCLUDE_LABEL unit)
EOF
cat > "$MOCK_PROJ/ci/profiles/cov-multi.cmake" <<'EOF'
cdash_use(coverage)
set(CDASH_COVERAGE_BINARIES bin1 bin2 bin3)
EOF
cat > "$MOCK_PROJ/ci/profiles/toolchain-skip.cmake" <<'EOF'
cdash_compiler(toolchain)
cdash_build_name(custom-cross-build)
cdash_configure("-DCMAKE_TOOLCHAIN_FILE=${CTEST_SOURCE_DIRECTORY}/tc.cmake")
cdash_hook(BEFORE_CONFIGURE hook_before_cfg)
cdash_hook(BEFORE_BUILD hook_before_bld)
set(CDASH_SKIP_TEST ON)
set(CDASH_SKIP_TEST_REASON "intentionally skipped")
function(hook_before_cfg)
  file(WRITE "${CTEST_BINARY_DIRECTORY}/hook_cfg.txt" "ran")
endfunction()
function(hook_before_bld)
  file(WRITE "${CTEST_BINARY_DIRECTORY}/hook_bld.txt" "ran")
endfunction()
EOF
cat > "$MOCK_PROJ/ci/profiles/custom-stage-fail.cmake" <<'EOF'
cdash_compiler(gcc)
cdash_hook(AFTER_TEST fail_custom_stage)
function(fail_custom_stage)
  cdash_stage(lint failed DETAIL "lint found issue")
endfunction()
EOF
cat > "$MOCK_PROJ/tc.cmake" <<'EOF'
set(CMAKE_C_COMPILER /usr/bin/gcc)
set(CMAKE_CXX_COMPILER /usr/bin/g++)
EOF

# Mock coverage: GLOB_RECURSE + multi-binary -object + Cobertura submit to fake_cdash
export STUB_LOG="$TMP/cov-submit.log"
export STUB_SRC_FILE="$MOCK_PROJ/src/main.cpp"
: > "$STUB_LOG"
rm -rf "$MOCK_PROJ/build-cov-multi" "$CAPTURE/files/"*
PATH="$TMP/stubbin:$PATH" ctest -S core/cdash.cmake -V   -DCDASH_CONFIG="$MOCK_PROJ/ci" -DCDASH_PROFILE=cov-multi   -DCTEST_SUBMIT_URL="http://127.0.0.1:$port/submit.php?project=cov" > "$TMP/cov1.log" 2>&1
rc=$?
B="$MOCK_PROJ/build-cov-multi"
EXP_OBJ="$B/bin1 -object $B/bin2 -object $B/bin3"
if [ "$rc" -eq 0 ]   && grep -q "nested/sub.profraw" "$B/raw_profile_data_files.txt"   && grep -q "llvm-cov show $EXP_OBJ -instr-profile=" "$STUB_LOG"   && grep -q "llvm-cov export $EXP_OBJ -instr-profile=" "$STUB_LOG"   && grep -q "llvm-cov report $EXP_OBJ -instr-profile=" "$STUB_LOG"   && [ -f "$B/coverage.xml" ]   && ls "$CAPTURE/files/"*Coverage*.xml >/dev/null 2>&1; then
  ok "mock coverage: GLOB_RECURSE + 3-binary -object + Cobertura submit"
else
  fail "mock coverage submit test failed (rc=$rc)"
  cat "$STUB_LOG"
  tail -20 "$TMP/cov1.log"
fi

# Mock coverage: CDASH_COVERAGE_SUBMIT=OFF skips submit and exits 0
rm -rf "$MOCK_PROJ/build-cov-multi"
PATH="$TMP/stubbin:$PATH" ctest -S core/cdash.cmake -V   -DCDASH_CONFIG="$MOCK_PROJ/ci" -DCDASH_PROFILE=cov-multi   -DCDASH_SUBMIT=OFF -DCDASH_COVERAGE_SUBMIT=OFF > "$TMP/cov2.log" 2>&1
rc=$?
[ "$rc" -eq 0 ] && [ ! -f "$MOCK_PROJ/build-cov-multi/coverage.xml" ]   && ok "mock coverage: CDASH_COVERAGE_SUBMIT=OFF exits 0 without coverage.xml"   || fail "mock coverage CDASH_COVERAGE_SUBMIT=OFF failed (rc=$rc)"

# Mock coverage: llvm-cov export failure with CDASH_COVERAGE_SUBMIT=ON exits 14
rm -rf "$MOCK_PROJ/build-cov-multi"
rc=0
STUB_FAIL_EXPORT=1 PATH="$TMP/stubbin:$PATH" ctest -S core/cdash.cmake -V   -DCDASH_CONFIG="$MOCK_PROJ/ci" -DCDASH_PROFILE=cov-multi   -DCDASH_SUBMIT=OFF -DCDASH_COVERAGE_SUBMIT=ON > "$TMP/cov3.log" 2>&1 || rc=$?
got_cat=$(python3 -c 'import json; print(json.load(open("'"$MOCK_PROJ"'/build-cov-multi/cdash-result.json"))["category"])' 2>/dev/null)
exits "$rc" 14 && [ "$got_cat" = "coverage" ]   && ok "mock coverage: llvm-cov export failure exits 14 (category=coverage)"   || fail "mock coverage export failure expected rc=14/coverage, got rc=$rc/$got_cat"

# Default profile (empty CDASH_PROFILE -> CDASH_DEFAULT_PROFILE=unit)
rm -rf "$MOCK_PROJ/build-unit"
ctest -S core/cdash.cmake -V -DCDASH_CONFIG="$MOCK_PROJ/ci" -DCDASH_SUBMIT=OFF > "$TMP/defprof.log" 2>&1
rc=$?
got_prof=$(python3 -c 'import json; print(json.load(open("'"$MOCK_PROJ"'/build-unit/cdash-result.json"))["profile"])' 2>/dev/null)
[ "$rc" -eq 0 ] && [ "$got_prof" = "unit" ]   && ok "default profile: empty CDASH_PROFILE falls back to CDASH_DEFAULT_PROFILE (unit)"   || fail "default profile fallback failed (rc=$rc, profile=$got_prof)"

# CLI overrides: -DCDASH_TEST_ARGS replaces profile args; -DCMAKE_C_COMPILER appended last; -DCTEST_BUILD_NAME wins
dry=$(ctest -S core/cdash.cmake -V -DCDASH_CONFIG="$MOCK_PROJ/ci" -DCDASH_PROFILE=unit   -DCDASH_TEST_ARGS="INCLUDE_LABEL;other"   -DCMAKE_C_COMPILER=/usr/bin/gcc   -DCTEST_BUILD_NAME=cli-custom-name   -DCDASH_DRY_RUN=ON 2>&1)
if echo "$dry" | grep -q "CDASH_TEST_ARGS: INCLUDE_LABEL;other"   && ! echo "$dry" | grep -q "INCLUDE_LABEL;unit"   && echo "$dry" | grep -q "CTEST_BUILD_NAME: cli-custom-name"   && echo "$dry" | grep -q "configure: -DCMAKE_C_COMPILER=/usr/bin/gcc"; then
  ok "CLI overrides: CDASH_TEST_ARGS replaces, CTEST_BUILD_NAME & CMAKE_C_COMPILER override"
else
  fail "CLI overrides check failed"
  echo "$dry"
fi

# Toolchain mode + cdash_build_name + BEFORE_CONFIGURE + BEFORE_BUILD + CDASH_SKIP_TEST=ON
dry_tc=$(ctest -S core/cdash.cmake -V -DCDASH_CONFIG="$MOCK_PROJ/ci" -DCDASH_PROFILE=toolchain-skip   -DCDASH_DRY_RUN=ON 2>&1)
if echo "$dry_tc" | grep -q "CDASH_COMPILER: toolchain"   && echo "$dry_tc" | grep -q "CTEST_BUILD_NAME: custom-cross-build"   && ! echo "$dry_tc" | grep -q -- "-DCMAKE_C_COMPILER="; then
  ok "toolchain mode dry run: no host compiler flags, cdash_build_name applied"
else
  fail "toolchain mode dry run failed"
  echo "$dry_tc"
fi

rm -rf "$MOCK_PROJ/build-toolchain-skip"
ctest -S core/cdash.cmake -V -DCDASH_CONFIG="$MOCK_PROJ/ci" -DCDASH_PROFILE=toolchain-skip   -DCDASH_SUBMIT=OFF > "$TMP/tc.log" 2>&1
rc=$?
tc_status=$(python3 -c 'import json; d=json.load(open("'"$MOCK_PROJ"'/build-toolchain-skip/cdash-result.json")); print(d["category"], d["test"]["status"])' 2>/dev/null)
if [ "$rc" -eq 0 ] && [ "$tc_status" = "success skipped" ]   && [ -f "$MOCK_PROJ/build-toolchain-skip/hook_cfg.txt" ]   && [ -f "$MOCK_PROJ/build-toolchain-skip/hook_bld.txt" ]; then
  ok "toolchain mode + hooks (BEFORE_CONFIGURE/BEFORE_BUILD) + CDASH_SKIP_TEST=ON exits 0"
else
  fail "toolchain/hooks/skip test failed (rc=$rc, status='$tc_status')"
  tail -20 "$TMP/tc.log"
fi

# Custom feature stage failure exits 20
rm -rf "$MOCK_PROJ/build-custom-stage-fail"
rc=0
ctest -S core/cdash.cmake -V -DCDASH_CONFIG="$MOCK_PROJ/ci" -DCDASH_PROFILE=custom-stage-fail   -DCDASH_SUBMIT=OFF > "$TMP/cust.log" 2>&1 || rc=$?
exits "$rc" 20 && ok "custom feature stage failure exits 20" || fail "expected exit 20 for custom stage, got $rc"

# --- core/action.yml shell logic validation ---
mkdir -p "$TMP/actbin"
cat > "$TMP/actbin/ctest" <<'EOF'
#!/usr/bin/env bash
printf '%s
' "$@" > "$ACT_ARGS_FILE"
EOF
chmod +x "$TMP/actbin/ctest"

python3 - "$TMP/action_run.sh" <<'PY'
import re, sys
text = open("core/action.yml", encoding="utf-8").read()
m = re.search(r"run: \|\n((?:        .*\n)+)", text)
assert m, "could not extract run block from core/action.yml"
script = "\n".join(line[8:] for line in m.group(1).splitlines())
open(sys.argv[1], "w", encoding="utf-8").write(script + "\n")
PY

run_action() {
  PATH="$TMP/actbin:$PATH" GITHUB_ACTION_PATH="/fake/core" ACT_ARGS_FILE="$TMP/act_args.txt"     CONFIG="projects/bitcoin" PROFILE="unit" SOURCE="bitcoin-src" CDASH_JOBS=""     "$@" bash "$TMP/action_run.sh"
}

# 1. submit=true + empty submit-url -> fails non-zero
rc=0
run_action env SUBMIT=true SUBMIT_URL="" INPUT_MODEL="" DEFAULT_MODEL=Experimental BUILD_NAME="" CONTINUE_ON_FAILURE=false EXTRA_ARGS="" >"$TMP/act1.log" 2>&1 || rc=$?
[ "$rc" -ne 0 ] && grep -q "submit-url is empty" "$TMP/act1.log"   && ok "action.yml: submit=true with empty submit-url fails loudly"   || fail "action.yml: expected failure on empty submit-url (rc=$rc)"

# 2. submit=false + empty submit-url -> passes -DCDASH_SUBMIT=OFF
run_action env SUBMIT=false SUBMIT_URL="" INPUT_MODEL="" DEFAULT_MODEL=Nightly BUILD_NAME="" CONTINUE_ON_FAILURE=false EXTRA_ARGS="" >"$TMP/act2.log" 2>&1
grep -qx -- "-DCDASH_SUBMIT=OFF" "$TMP/act_args.txt" && grep -qx -- "-DCDASH_MODEL=Nightly" "$TMP/act_args.txt"   && ok "action.yml: submit=false passes -DCDASH_SUBMIT=OFF and default Nightly model"   || fail "action.yml: submit=false args mismatch: $(cat "$TMP/act_args.txt")"

# 3. submit=true + valid URL + explicit model + build-name + continue-on-failure + extra-args
run_action env SUBMIT=true SUBMIT_URL="http://cdash/submit.php?project=core" INPUT_MODEL=Experimental DEFAULT_MODEL=Nightly   BUILD_NAME="my-build" CONTINUE_ON_FAILURE=true EXTRA_ARGS=$'-DFOO=1
-DBAR=2' >"$TMP/act3.log" 2>&1
if grep -qx -- "-DCDASH_SUBMIT=ON" "$TMP/act_args.txt"   && grep -qx -- "-DCTEST_SUBMIT_URL=http://cdash/submit.php?project=core" "$TMP/act_args.txt"   && grep -qx -- "-DCDASH_MODEL=Experimental" "$TMP/act_args.txt"   && grep -qx -- "-DCTEST_BUILD_NAME=my-build" "$TMP/act_args.txt"   && grep -qx -- "-DCDASH_CONTINUE_ON_FAILURE=ON" "$TMP/act_args.txt"   && grep -qx -- "-DFOO=1" "$TMP/act_args.txt"   && grep -qx -- "-DBAR=2" "$TMP/act_args.txt"; then
  ok "action.yml: submit=true + model override + build-name + continue-on-failure + extra-args"
else
  fail "action.yml: full args mismatch: $(cat "$TMP/act_args.txt")"
fi

echo "Summary: $passed passed, $failures failed"
[ "$failures" -eq 0 ]
