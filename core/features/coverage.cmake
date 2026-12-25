# LLVM source-based coverage. Set in the profile or project:
#   CDASH_COVERAGE_BINARIES  instrumented programs, relative to the build tree
#   CDASH_COVERAGE_SOURCES   directories to report, relative to the source tree
#   CDASH_COVERAGE_IGNORE    regex of file names to leave out
#   CDASH_COVERAGE_SUBMIT    OFF writes only the local reports
set(CDASH_REQUIRES_COMPILER clang)
cdash_default(CDASH_COVERAGE_SUBMIT ON)
cdash_flags(-fprofile-instr-generate -fcoverage-mapping LINK -fprofile-instr-generate)
if(NOT CDASH_COVERAGE_CUSTOM_HOOKS)
  cdash_hook(BEFORE_TEST coverage_before_test)
  cdash_hook(AFTER_TEST coverage_after_test)
endif()

function(coverage_before_test)
  set(_cov_dir "${CTEST_BINARY_DIRECTORY}/raw_profile_data")
  file(REMOVE_RECURSE "${_cov_dir}")
  file(MAKE_DIRECTORY "${_cov_dir}")
  set(ENV{LLVM_PROFILE_FILE} "${_cov_dir}/%m_%p.profraw")
endfunction()

function(coverage_after_test)
  unset(ENV{LLVM_PROFILE_FILE})
  coverage_report(_error)
  if(_error)
    cdash_stage(coverage failed DETAIL "${_error}")
  else()
    cdash_stage(coverage ok)
  endif()
endfunction()

# Runs one command; sets err_var to an error string on non-zero exit, else "".
function(coverage_exec err_var what)
  execute_process(COMMAND ${ARGN} RESULT_VARIABLE _rc)
  if(NOT _rc EQUAL 0)
    set(${err_var} "${what} failed (${_rc})" PARENT_SCOPE)
  else()
    set(${err_var} "" PARENT_SCOPE)
  endif()
endfunction()

# Helper to locate llvm-profdata and llvm-cov matching CDASH_COMPILER.
function(coverage_find_llvm_tools profdata_var cov_var)
  find_program(_clang "${CDASH_COMPILER}" REQUIRED)
  file(REAL_PATH "${_clang}" _clang)
  get_filename_component(_llvm "${_clang}" DIRECTORY)
  find_program(_profdata llvm-profdata HINTS "${_llvm}" REQUIRED)
  find_program(_cov llvm-cov HINTS "${_llvm}" REQUIRED)
  set(${profdata_var} "${_profdata}" PARENT_SCOPE)
  set(${cov_var} "${_cov}" PARENT_SCOPE)
endfunction()

function(coverage_report error_var)
  set(${error_var} "" PARENT_SCOPE)
  set(_build "${CTEST_BINARY_DIRECTORY}")

  coverage_find_llvm_tools(LLVM_PROFDATA LLVM_COV)

  file(GLOB_RECURSE _raw "${_build}/raw_profile_data/*.profraw")
  if(NOT _raw)
    set(${error_var} "the tests wrote no profile data" PARENT_SCOPE)
    return()
  endif()
  list(SORT _raw)
  list(JOIN _raw "\n" _raw_txt)
  file(WRITE "${_build}/raw_profile_data_files.txt" "${_raw_txt}\n")
  coverage_exec(_err "llvm-profdata merge" "${LLVM_PROFDATA}" merge -sparse
    -f "${_build}/raw_profile_data_files.txt" -o "${_build}/coverage.profmerged")
  if(_err)
    set(${error_var} "${_err}" PARENT_SCOPE)
    return()
  endif()

  if(NOT CDASH_COVERAGE_BINARIES)
    set(${error_var} "CDASH_COVERAGE_BINARIES is empty" PARENT_SCOPE)
    return()
  endif()

  # llvm-cov takes the first program as an argument and the others with -object.
  set(_args "")
  foreach(_binary IN LISTS CDASH_COVERAGE_BINARIES)
    if(_args)
      list(APPEND _args -object)
    endif()
    list(APPEND _args "${_build}/${_binary}")
  endforeach()
  list(APPEND _args "-instr-profile=${_build}/coverage.profmerged")
  if(CDASH_COVERAGE_IGNORE)
    list(APPEND _args "-ignore-filename-regex=${CDASH_COVERAGE_IGNORE}")
  endif()
  foreach(_dir IN LISTS CDASH_COVERAGE_SOURCES)
    list(APPEND _args "${CTEST_SOURCE_DIRECTORY}/${_dir}")
  endforeach()

  file(REMOVE_RECURSE "${_build}/coverage_html")
  coverage_exec(_err "llvm-cov show" "${LLVM_COV}" show ${_args} -format=html
    -show-line-counts-or-regions -show-branches=count -show-expansions
    "-output-dir=${_build}/coverage_html")
  if(_err)
    set(${error_var} "${_err}" PARENT_SCOPE)
    return()
  endif()

  coverage_exec(_report_err "llvm-cov report" "${LLVM_COV}" report ${_args} -summary-only
    OUTPUT_FILE "${_build}/coverage_summary.txt")
  coverage_exec(_export_err "llvm-cov export" "${LLVM_COV}" export ${_args} -format=lcov
    OUTPUT_FILE "${_build}/coverage.lcov")
  foreach(_err IN LISTS _report_err _export_err)
    set(${error_var} "${_err}" PARENT_SCOPE)
    return()
  endforeach()

  if(CDASH_COVERAGE_SUBMIT)
    find_program(PYTHON3 python3 REQUIRED)
    coverage_exec(_err "Cobertura conversion" "${PYTHON3}" "${CDASH_CORE_DIR}/llvm_cov_to_cobertura.py"
      "${_build}/coverage.lcov" "${_build}/coverage.xml" "${CTEST_SOURCE_DIRECTORY}")
    if(_err)
      set(${error_var} "${_err}" PARENT_SCOPE)
      return()
    endif()
    unset(ENV{COBERTURADIR})
    ctest_coverage(RETURN_VALUE _rc CAPTURE_CMAKE_ERROR _cerr)
    if(NOT _rc EQUAL 0 OR NOT _cerr EQUAL 0)
      set(${error_var} "ctest_coverage failed (${_rc})" PARENT_SCOPE)
      return()
    endif()
    cdash_submit(Coverage)
  endif()
endfunction()
