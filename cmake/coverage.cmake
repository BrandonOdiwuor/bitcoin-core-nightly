# LLVM source-based coverage for unit-coverage and functional-coverage profiles.
#
# Included by cdash.cmake. Follows doc/developer-notes.md in Bitcoin Core
# ("Compiling for test coverage" -> "Using LLVM/Clang toolchain"):
# build with -fprofile-instr-generate -fcoverage-mapping, run tests with
# LLVM_PROFILE_FILE set, merge with llvm-profdata and report with llvm-cov.

# Captured at file scope: inside a function CMAKE_CURRENT_LIST_DIR is the
# directory of the calling script, not of this file.
set(_cdash_coverage_dir "${CMAKE_CURRENT_LIST_DIR}")

# Configure options for the unit-coverage profile, appended to <out_var>.
function(unit_coverage_configure_options out_var)
  set(_cov_flags "-fprofile-instr-generate -fcoverage-mapping")
  set(_opts ${${out_var}})
  list(APPEND _opts
    "-DBUILD_TESTS=ON"
    "-DENABLE_WALLET=ON"
    "-DCMAKE_C_COMPILER=clang"
    "-DCMAKE_CXX_COMPILER=clang++"
    "\"-DAPPEND_CFLAGS=${_cov_flags}\""
    "\"-DAPPEND_CXXFLAGS=${_cov_flags}\""
    "-DAPPEND_LDFLAGS=-fprofile-instr-generate"
  )
  set(${out_var} "${_opts}" PARENT_SCOPE)
endfunction()

# Configure options for the functional-coverage profile, appended to <out_var>.
function(functional_coverage_configure_options out_var)
  set(_cov_flags "-fprofile-instr-generate -fcoverage-mapping")
  set(_opts ${${out_var}})
  list(APPEND _opts
    "-DBUILD_TESTS=OFF"
    "-DBUILD_FUNCTIONAL_TESTS=ON"
    "-DENABLE_WALLET=ON"
    "-DBUILD_DAEMON=ON"
    "-DBUILD_BENCH=ON"
    "-DBUILD_TX=ON"
    "-DBUILD_UTIL=ON"
    "-DBUILD_UTIL_CHAINSTATE=ON"
    "-DBUILD_WALLET_TOOL=ON"
    "-DWITH_ZMQ=ON"
    "-DENABLE_IPC=ON"
    "-DBUILD_CLI=ON"
    "-DCMAKE_C_COMPILER=clang"
    "-DCMAKE_CXX_COMPILER=clang++"
    "\"-DAPPEND_CFLAGS=${_cov_flags}\""
    "\"-DAPPEND_CXXFLAGS=${_cov_flags}\""
    "-DAPPEND_LDFLAGS=-fprofile-instr-generate"
  )
  set(${out_var} "${_opts}" PARENT_SCOPE)
endfunction()

# Shared: merge profraw files, generate reports, optionally submit Cobertura.
# Expects _objects to be set in the caller (list of instrumented binaries).
# Sets coverage_result in the caller's scope.
function(_coverage_report_and_submit)
  if(NOT DEFINED CDASH_COVERAGE_SUBMIT)
    set(CDASH_COVERAGE_SUBMIT ON)
  endif()

  set(coverage_result 1 PARENT_SCOPE)

  find_program(_clang clang)
  set(_llvm_hints "")
  if(_clang)
    get_filename_component(_clang_real "${_clang}" REALPATH)
    get_filename_component(_llvm_bin "${_clang_real}" DIRECTORY)
    list(APPEND _llvm_hints "${_llvm_bin}")
  endif()
  find_program(LLVM_PROFDATA NAMES llvm-profdata HINTS ${_llvm_hints} REQUIRED)
  find_program(LLVM_COV NAMES llvm-cov HINTS ${_llvm_hints} REQUIRED)
  if(CDASH_COVERAGE_SUBMIT)
    find_program(PYTHON3 NAMES python3 REQUIRED)
  endif()

  set(_cov_dir "${CTEST_BINARY_DIRECTORY}/raw_profile_data")
  file(GLOB_RECURSE _profraw "${_cov_dir}/*.profraw")
  list(LENGTH _profraw _nprofraw)
  message(STATUS "Coverage: ${_nprofraw} .profraw files in ${_cov_dir}")
  if(_nprofraw EQUAL 0)
    return()
  endif()

  if(NOT _objects)
    message(WARNING "Coverage: no instrumented binaries given")
    return()
  endif()

  # llvm-cov takes the first program as an argument and the others with -object.
  set(_cov_objects "")
  foreach(_object IN LISTS _objects)
    if(_cov_objects)
      list(APPEND _cov_objects -object)
    endif()
    list(APPEND _cov_objects "${_object}")
  endforeach()

  string(REPLACE ";" "\n" _profraw_txt "${_profraw}")
  file(WRITE "${CTEST_BINARY_DIRECTORY}/raw_profile_data_files.txt" "${_profraw_txt}\n")
  set(_profdata "${CTEST_BINARY_DIRECTORY}/coverage.profmerged")
  execute_process(
    COMMAND "${LLVM_PROFDATA}" merge -sparse
            -f "${CTEST_BINARY_DIRECTORY}/raw_profile_data_files.txt"
            -o "${_profdata}"
    RESULT_VARIABLE _merge_rc)

  set(_ignore "src/crc32c/|src/leveldb/|src/minisketch/|src/secp256k1/|src/test/")
  set(_cov_sources "${CTEST_SOURCE_DIRECTORY}/src")
  set(_html "${CTEST_BINARY_DIRECTORY}/coverage_html")
  file(REMOVE_RECURSE "${_html}")

  set(_show_rc 1)
  set(_export_rc 1)
  set(_cob_rc "skipped")
  if(_merge_rc EQUAL 0)
    execute_process(
      COMMAND "${LLVM_COV}" show ${_cov_objects}
              -instr-profile=${_profdata}
              -ignore-filename-regex=${_ignore}
              ${_cov_sources}
              -format=html -show-line-counts-or-regions -show-branches=count
              -show-expansions -output-dir=${_html}
      RESULT_VARIABLE _show_rc)
    execute_process(
      COMMAND "${LLVM_COV}" export ${_cov_objects}
              -instr-profile=${_profdata}
              -ignore-filename-regex=${_ignore}
              ${_cov_sources}
              -format=lcov
      OUTPUT_FILE "${CTEST_BINARY_DIRECTORY}/coverage.lcov"
      RESULT_VARIABLE _export_rc)
    execute_process(
      COMMAND "${LLVM_COV}" report ${_cov_objects}
              -instr-profile=${_profdata}
              -ignore-filename-regex=${_ignore}
              ${_cov_sources}
              -summary-only
      OUTPUT_FILE "${CTEST_BINARY_DIRECTORY}/coverage_summary.txt")
    if(CDASH_COVERAGE_SUBMIT AND _export_rc EQUAL 0)
      execute_process(
        COMMAND "${PYTHON3}" "${_cdash_coverage_dir}/llvm_cov_to_cobertura.py"
                "${CTEST_BINARY_DIRECTORY}/coverage.lcov"
                "${CTEST_BINARY_DIRECTORY}/coverage.xml"
                "${CTEST_SOURCE_DIRECTORY}"
        RESULT_VARIABLE _cob_rc)
    endif()
  endif()

  message(STATUS "Coverage: merge=${_merge_rc} html=${_show_rc} lcov=${_export_rc} cobertura=${_cob_rc}")
  message(STATUS "Coverage HTML: ${_html}/index.html")

  if(NOT (_merge_rc EQUAL 0 AND _show_rc EQUAL 0))
    return()
  endif()
  if(NOT CDASH_COVERAGE_SUBMIT)
    message(STATUS "Coverage: CDASH_COVERAGE_SUBMIT=OFF, skipping Cobertura/ctest_coverage/submit")
    set(coverage_result 0 PARENT_SCOPE)
    return()
  endif()
  if(_cob_rc EQUAL 0)
    unset(ENV{COBERTURADIR})
    ctest_coverage(RETURN_VALUE _coverage_result)
    set(coverage_result "${_coverage_result}" PARENT_SCOPE)
    cdash_submit_part(Coverage)
  endif()
endfunction()

# Runs the unit tests with profiling enabled, produces the coverage reports
# and (with CDASH_COVERAGE_SUBMIT) submits Cobertura coverage to CDash.
# Sets test_result and coverage_result in the caller's scope.
function(run_unit_coverage)
  if(NOT DEFINED CDASH_COVERAGE_SUBMIT)
    set(CDASH_COVERAGE_SUBMIT ON)
  endif()

  set(_cov_dir "${CTEST_BINARY_DIRECTORY}/raw_profile_data")
  file(REMOVE_RECURSE "${_cov_dir}")
  file(MAKE_DIRECTORY "${_cov_dir}")
  set(ENV{LLVM_PROFILE_FILE} "${_cov_dir}/%m_%p.profraw")
  ctest_test(PARALLEL_LEVEL ${CDASH_JOBS} RETURN_VALUE _test_result)
  set(test_result "${_test_result}" PARENT_SCOPE)
  cdash_submit_part(Test)
  unset(ENV{LLVM_PROFILE_FILE})

  set(_objects "${CTEST_BINARY_DIRECTORY}/bin/test_bitcoin")
  _coverage_report_and_submit()
  set(coverage_result "${coverage_result}" PARENT_SCOPE)
endfunction()

# Runs the functional tests with profiling enabled.
# Sets test_result and coverage_result in the caller's scope.
function(run_functional_coverage)
  if(NOT DEFINED CDASH_COVERAGE_SUBMIT)
    set(CDASH_COVERAGE_SUBMIT ON)
  endif()

  set(_cov_dir "${CTEST_BINARY_DIRECTORY}/raw_profile_data")
  file(REMOVE_RECURSE "${_cov_dir}")
  file(MAKE_DIRECTORY "${_cov_dir}")
  set(ENV{LLVM_PROFILE_FILE} "${_cov_dir}/%m_%p.profraw")
  ctest_test(
    INCLUDE_LABEL "functional"
    EXCLUDE_LABEL "extended"
    PARALLEL_LEVEL ${CDASH_JOBS}
    RETURN_VALUE _test_result
  )
  set(test_result "${_test_result}" PARENT_SCOPE)
  cdash_submit_part(Test)
  unset(ENV{LLVM_PROFILE_FILE})

  set(_objects
    "${CTEST_BINARY_DIRECTORY}/bin/bitcoind"
    "${CTEST_BINARY_DIRECTORY}/bin/bitcoin-cli"
    "${CTEST_BINARY_DIRECTORY}/bin/bitcoin-tx"
    "${CTEST_BINARY_DIRECTORY}/bin/bitcoin-util"
    "${CTEST_BINARY_DIRECTORY}/bin/bitcoin-wallet"
  )
  _coverage_report_and_submit()
  set(coverage_result "${coverage_result}" PARENT_SCOPE)
endfunction()

# Configure options for the fuzz-coverage profile, appended to <out_var>.
# BUILD_FOR_FUZZING=ON builds only bin/fuzz (and defines
# FUZZING_BUILD_MODE_UNSAFE_FOR_PRODUCTION). No -fsanitize=fuzzer: the plain
# fuzz binary runs each file of the corpus directories given as arguments
# once, which is the coverage method in doc/developer-notes.md.
function(fuzz_coverage_configure_options out_var)
  set(_cov_flags "-fprofile-instr-generate -fcoverage-mapping")
  set(_opts ${${out_var}})
  list(APPEND _opts
    "-DBUILD_FOR_FUZZING=ON"
    "-DENABLE_WALLET=OFF"
    "-DCMAKE_C_COMPILER=clang"
    "-DCMAKE_CXX_COMPILER=clang++"
    "\"-DAPPEND_CFLAGS=${_cov_flags}\""
    "\"-DAPPEND_CXXFLAGS=${_cov_flags}\""
    "-DAPPEND_LDFLAGS=-fprofile-instr-generate"
  )
  set(${out_var} "${_opts}" PARENT_SCOPE)
endfunction()

# Copies at most CDASH_FUZZ_MAX_INPUTS files (sorted by name, so the selection
# is stable; 0 means the whole corpus) of <corpus_root>/<target> into <dest>.
# Falls back to a small synthetic corpus when no corpus is available.
function(_fuzz_prepare_corpus target corpus_root dest source_var)
  file(REMOVE_RECURSE "${dest}")
  file(MAKE_DIRECTORY "${dest}")
  set(_files "")
  if(corpus_root AND IS_DIRECTORY "${corpus_root}/${target}")
    file(GLOB _files LIST_DIRECTORIES false "${corpus_root}/${target}/*")
    list(SORT _files)
  endif()
  list(LENGTH _files _n)
  if(_n GREATER 0)
    if(CDASH_FUZZ_MAX_INPUTS GREATER 0 AND _n GREATER CDASH_FUZZ_MAX_INPUTS)
      list(SUBLIST _files 0 ${CDASH_FUZZ_MAX_INPUTS} _files)
    endif()
    file(COPY ${_files} DESTINATION "${dest}")
    list(LENGTH _files _n)
    set(${source_var} "${corpus_root}/${target} (${_n} of the files)" PARENT_SCOPE)
  else()
    set(_n 32)
    foreach(_i RANGE 1 ${_n})
      math(EXPR _len "${_i} * 16")
      string(RANDOM LENGTH ${_len} RANDOM_SEED ${_i} _data)
      file(WRITE "${dest}/synthetic_${_i}" "${_data}")
    endforeach()
    set(${source_var} "synthetic (${_n} generated files)" PARENT_SCOPE)
  endif()
endfunction()

function(run_fuzz_coverage)
  if(NOT DEFINED CDASH_COVERAGE_SUBMIT)
    set(CDASH_COVERAGE_SUBMIT ON)
  endif()
  if(NOT CDASH_FUZZ_TARGETS)
    set(CDASH_FUZZ_TARGETS "tx_pool;script")
  endif()
  string(REPLACE "," ";" CDASH_FUZZ_TARGETS "${CDASH_FUZZ_TARGETS}")
  # 0 means "use the whole corpus".
  if(NOT DEFINED CDASH_FUZZ_MAX_INPUTS OR CDASH_FUZZ_MAX_INPUTS STREQUAL "")
    set(CDASH_FUZZ_MAX_INPUTS 200)
  endif()
  if(CDASH_FUZZ_MAX_INPUTS EQUAL 0)
    set(_max_inputs_txt "unlimited")
  else()
    set(_max_inputs_txt "${CDASH_FUZZ_MAX_INPUTS}")
  endif()
  if(NOT CDASH_FUZZ_CORPUS_DIR AND DEFINED ENV{CDASH_FUZZ_CORPUS_DIR})
    set(CDASH_FUZZ_CORPUS_DIR "$ENV{CDASH_FUZZ_CORPUS_DIR}")
  endif()
  if(CDASH_FUZZ_CORPUS_DIR AND IS_DIRECTORY "${CDASH_FUZZ_CORPUS_DIR}/fuzz_corpora")
    set(CDASH_FUZZ_CORPUS_DIR "${CDASH_FUZZ_CORPUS_DIR}/fuzz_corpora")
  endif()

  set(test_result 1 PARENT_SCOPE)
  set(coverage_result 1 PARENT_SCOPE)

  set(_fuzz "${CTEST_BINARY_DIRECTORY}/bin/fuzz")
  if(NOT EXISTS "${_fuzz}")
    message(WARNING "Fuzz coverage: ${_fuzz} was not built")
    return()
  endif()

  # CDASH_FUZZ_TARGETS=ALL: every target compiled into bin/fuzz.
  string(TOUPPER "${CDASH_FUZZ_TARGETS}" _targets_upper)
  if(_targets_upper STREQUAL "ALL")
    execute_process(
      COMMAND "${CMAKE_COMMAND}" -E env PRINT_ALL_FUZZ_TARGETS_AND_ABORT=1
              "LLVM_PROFILE_FILE=${CTEST_BINARY_DIRECTORY}/fuzz_list_targets.profraw"
              "${_fuzz}"
      OUTPUT_VARIABLE _all_targets
      ERROR_QUIET)
    file(REMOVE "${CTEST_BINARY_DIRECTORY}/fuzz_list_targets.profraw")
    string(REGEX MATCHALL "[A-Za-z0-9_]+" CDASH_FUZZ_TARGETS "${_all_targets}")
    list(LENGTH CDASH_FUZZ_TARGETS _n_all)
    message(STATUS "Fuzz coverage: ALL = ${_n_all} targets in bin/fuzz")
    if(_n_all EQUAL 0)
      message(WARNING "Fuzz coverage: bin/fuzz printed no targets")
      return()
    endif()
  endif()
  if(CDASH_FUZZ_EXCLUDE_TARGETS)
    string(REPLACE "," ";" _exclude "${CDASH_FUZZ_EXCLUDE_TARGETS}")
    list(REMOVE_ITEM CDASH_FUZZ_TARGETS ${_exclude})
    message(STATUS "Fuzz coverage: excluded ${_exclude}")
  endif()
  list(LENGTH CDASH_FUZZ_TARGETS _n_targets)

  if(NOT DEFINED CDASH_FUZZ_PER_TARGET_REPORT)
    if(_n_targets GREATER 16)
      set(CDASH_FUZZ_PER_TARGET_REPORT OFF)
    else()
      set(CDASH_FUZZ_PER_TARGET_REPORT ON)
    endif()
  endif()
  if(NOT CDASH_FUZZ_TIMEOUT)
    if(_n_targets GREATER 16)
      set(CDASH_FUZZ_TIMEOUT 120)
    else()
      set(CDASH_FUZZ_TIMEOUT 900)
    endif()
  endif()

  set(_cov_dir "${CTEST_BINARY_DIRECTORY}/raw_profile_data")
  set(_corpus_dir "${CTEST_BINARY_DIRECTORY}/fuzz_corpus")
  set(_tests_dir "${CTEST_BINARY_DIRECTORY}/fuzz_coverage_tests")
  file(REMOVE_RECURSE "${_cov_dir}" "${_tests_dir}")
  file(MAKE_DIRECTORY "${_cov_dir}" "${_tests_dir}")

  set(_sc ";")
  set(_testfile "# Generated by cdash.cmake (fuzz-coverage profile)\n")
  set(_corpus_notes "")
  set(_n_real 0)
  set(_n_synthetic 0)
  set(_n_inputs 0)
  file(REMOVE_RECURSE "${_corpus_dir}")
  foreach(_t IN LISTS CDASH_FUZZ_TARGETS)
    _fuzz_prepare_corpus("${_t}" "${CDASH_FUZZ_CORPUS_DIR}" "${_corpus_dir}/${_t}" _src)
    file(GLOB _inputs LIST_DIRECTORIES false "${_corpus_dir}/${_t}/*")
    list(LENGTH _inputs _ni)
    math(EXPR _n_inputs "${_n_inputs} + ${_ni}")
    if(_src MATCHES "^synthetic")
      math(EXPR _n_synthetic "${_n_synthetic} + 1")
    else()
      math(EXPR _n_real "${_n_real} + 1")
    endif()
    if(CDASH_FUZZ_PER_TARGET_REPORT)
      message(STATUS "Fuzz coverage: ${_t}: corpus ${_src}")
      string(APPEND _corpus_notes "  ${_t}: ${_src}\n")
      file(MAKE_DIRECTORY "${_cov_dir}/${_t}")
      set(_profile "${_cov_dir}/${_t}/%m_%p.profraw")
    else()
      if(_src MATCHES "^synthetic")
        string(APPEND _corpus_notes "  ${_t}: ${_src}\n")
      endif()
      set(_profile "${_cov_dir}/pool/fuzz_%8m.profraw")
    endif()
    string(APPEND _testfile
      "add_test(fuzz_${_t} \"${_fuzz}\" \"${_corpus_dir}/${_t}\")\n"
      "set_tests_properties(fuzz_${_t} PROPERTIES"
      " ENVIRONMENT \"FUZZ=${_t}${_sc}LLVM_PROFILE_FILE=${_profile}\""
      " TIMEOUT ${CDASH_FUZZ_TIMEOUT} LABELS fuzz)\n")
  endforeach()
  if(NOT CDASH_FUZZ_PER_TARGET_REPORT)
    file(MAKE_DIRECTORY "${_cov_dir}/pool")
    set(_corpus_notes "  ${_n_real} targets with a corpus, ${_n_synthetic} synthetic, ${_n_inputs} inputs in total\n${_corpus_notes}")
    message(STATUS "Fuzz coverage: ${_n_targets} targets, ${_n_real} with a corpus, ${_n_synthetic} synthetic, ${_n_inputs} inputs")
  endif()
  file(WRITE "${_tests_dir}/CTestTestfile.cmake" "${_testfile}")

  file(GLOB _stale_failed "${CTEST_BINARY_DIRECTORY}/Testing/Temporary/LastTestsFailed*.log")
  if(_stale_failed)
    file(REMOVE ${_stale_failed})
  endif()
  ctest_test(BUILD "${_tests_dir}" PARALLEL_LEVEL ${CDASH_JOBS} RETURN_VALUE _test_result)
  set(_test_result_txt "all passed")
  file(GLOB _failed_logs "${CTEST_BINARY_DIRECTORY}/Testing/Temporary/LastTestsFailed*.log")
  if(NOT _test_result EQUAL 0 AND _failed_logs)
    list(SORT _failed_logs)
    list(GET _failed_logs -1 _failed_log)
    file(STRINGS "${_failed_log}" _failed)
    list(TRANSFORM _failed REPLACE "^[0-9]+:" "")
    list(LENGTH _failed _n_failed)
    list(JOIN _failed ", " _failed)
    set(_test_result_txt "${_n_failed} failed: ${_failed}")
  endif()
  set(test_result "${_test_result}" PARENT_SCOPE)
  cdash_submit_part(Test)

  find_program(_clang clang)
  set(_llvm_hints "")
  if(_clang)
    get_filename_component(_clang_real "${_clang}" REALPATH)
    get_filename_component(_llvm_bin "${_clang_real}" DIRECTORY)
    list(APPEND _llvm_hints "${_llvm_bin}")
  endif()
  find_program(LLVM_PROFDATA NAMES llvm-profdata HINTS ${_llvm_hints} REQUIRED)
  find_program(LLVM_COV NAMES llvm-cov HINTS ${_llvm_hints} REQUIRED)
  set(_ignore "src/secp256k1/|src/leveldb/|src/crc32c/|src/minisketch/|src/test/")

  set(_per_target "")
  set(_per_target_ok TRUE)
  set(_report_targets "")
  if(CDASH_FUZZ_PER_TARGET_REPORT)
    set(_report_targets ${CDASH_FUZZ_TARGETS})
  else()
    set(_per_target "  (skipped for ${_n_targets} targets; CDASH_FUZZ_PER_TARGET_REPORT=OFF)\n")
  endif()
  foreach(_t IN LISTS _report_targets)
    file(GLOB _raw "${_cov_dir}/${_t}/*.profraw")
    if(NOT _raw)
      message(WARNING "Fuzz coverage: no .profraw files for ${_t}")
      set(_per_target_ok FALSE)
      continue()
    endif()
    set(_pd "${CTEST_BINARY_DIRECTORY}/coverage_${_t}.profmerged")
    execute_process(COMMAND "${LLVM_PROFDATA}" merge -sparse ${_raw} -o "${_pd}"
      RESULT_VARIABLE _rc)
    if(NOT _rc EQUAL 0)
      set(_per_target_ok FALSE)
      continue()
    endif()
    execute_process(
      COMMAND "${LLVM_COV}" report "${_fuzz}" -instr-profile=${_pd}
              -ignore-filename-regex=${_ignore} -summary-only
      OUTPUT_FILE "${CTEST_BINARY_DIRECTORY}/coverage_summary_${_t}.txt"
      RESULT_VARIABLE _rc)
    file(STRINGS "${CTEST_BINARY_DIRECTORY}/coverage_summary_${_t}.txt" _total REGEX "^TOTAL")
    if(NOT _rc EQUAL 0 OR NOT _total)
      set(_per_target_ok FALSE)
      continue()
    endif()
    message(STATUS "Fuzz coverage: ${_t}: ${_total}")
    string(APPEND _per_target "  ${_t}: ${_total}\n")
  endforeach()

  # All targets together: HTML, lcov, summary and (optionally) Cobertura.
  set(_objects "${_fuzz}")
  _coverage_report_and_submit()

  set(_summary "${CTEST_BINARY_DIRECTORY}/coverage_summary.txt")
  set(_total "")
  if(EXISTS "${_summary}")
    file(STRINGS "${_summary}" _total REGEX "^TOTAL")
    file(READ "${_summary}" _summary_txt)
  endif()
  if(NOT _total)
    message(WARNING "Fuzz coverage: no llvm-cov TOTAL line")
    set(coverage_result 1 PARENT_SCOPE)
    return()
  endif()
  message(STATUS "Fuzz coverage: all targets: ${_total}")

  file(GLOB _hdr_src "${CTEST_BINARY_DIRECTORY}/coverage_summary_*.txt")
  set(_header "")
  if(_hdr_src)
    list(GET _hdr_src 0 _hdr_src)
    file(STRINGS "${_hdr_src}" _header REGEX "^Filename")
  endif()
  list(JOIN CDASH_FUZZ_TARGETS ", " _targets_txt)
  set(_notes "${CTEST_BINARY_DIRECTORY}/fuzz_coverage_notes.txt")
  file(WRITE "${_notes}"
    "Fuzz coverage (LLVM source-based, bin/fuzz without libFuzzer)\n"
    "Targets (${_n_targets}): ${_targets_txt}\n"
    "Tests: ${_test_result_txt}\n"
    "Timeout per target: ${CDASH_FUZZ_TIMEOUT}s\n"
    "Max inputs per target: ${_max_inputs_txt}\n"
    "Corpus:\n${_corpus_notes}"
    "Ignored: ${_ignore}\n\n"
    "llvm-cov TOTAL, all targets merged:\n  ${_header}\n  ${_total}\n\n"
    "llvm-cov TOTAL, per target:\n${_per_target}\n"
    "Full llvm-cov report (all targets):\n${_summary_txt}")
  set(CTEST_NOTES_FILES "${_notes}")
  cdash_submit_part(Notes)

  if(NOT _per_target_ok)
    set(coverage_result 1 PARENT_SCOPE)
  else()
    set(coverage_result "${coverage_result}" PARENT_SCOPE)
  endif()
endfunction()