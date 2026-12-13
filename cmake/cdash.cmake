# Profiles: unit | unit-nowallet | unit-asan | unit-ubsan | unit-tsan | unit-valgrind | unit-gcc | unit-coverage | functional | functional-asan | functional-ubsan | functional-coverage | fuzz-coverage | cross-aarch64 | cross-arm | cross-win64
cmake_minimum_required(VERSION 3.25)

if(NOT CTEST_SOURCE_DIRECTORY)
  set(CTEST_SOURCE_DIRECTORY "$ENV{BITCOIN_SOURCE_DIR}")
endif()
get_filename_component(CTEST_SOURCE_DIRECTORY "${CTEST_SOURCE_DIRECTORY}" ABSOLUTE)

if(NOT EXISTS "${CTEST_SOURCE_DIRECTORY}/CMakeLists.txt")
  message(FATAL_ERROR "Set BITCOIN_SOURCE_DIR to a Bitcoin Core tree")
endif()

if(NOT CDASH_PROFILE)
  set(CDASH_PROFILE "unit")
endif()
if(NOT CDASH_MODEL)
  set(CDASH_MODEL "Experimental")
endif()
if(NOT DEFINED CDASH_SUBMIT)
  set(CDASH_SUBMIT ON)
endif()
if(NOT DEFINED CDASH_COVERAGE_SUBMIT)
  set(CDASH_COVERAGE_SUBMIT ON)
endif()

if(NOT DEFINED CDASH_INSTRUMENTATION)
  set(CDASH_INSTRUMENTATION ON)
endif()

set(_instrumentation "OFF")
if(CDASH_INSTRUMENTATION)
  if(CMAKE_VERSION VERSION_LESS 3.30)
    message(STATUS "Instrumentation: skipped, needs CMake >= 3.30 (have ${CMAKE_VERSION})")
  elseif(CMAKE_VERSION VERSION_LESS 4.0)
    message(STATUS "Instrumentation: skipped, CMake ${CMAKE_VERSION} has no instrumentation support (added experimentally in 4.0)")
  else()
    if(CMAKE_VERSION VERSION_LESS 4.2)
      set(ENV{CTEST_EXPERIMENTAL_INSTRUMENTATION} "a37d1069-1972-4901-b9c9-f194aaf2b6e0")
    elseif(CMAKE_VERSION VERSION_LESS 4.3)
      set(ENV{CTEST_EXPERIMENTAL_INSTRUMENTATION} "ec7aa2dc-b87f-45a3-8022-fe01c5f59984")
    endif()
    set(CTEST_USE_INSTRUMENTATION ON)
    set(ENV{CTEST_USE_INSTRUMENTATION} "1")
    set(_instrumentation "ON")
  endif()
endif()

set(_profile_ok FALSE)
foreach(_p unit unit-nowallet unit-asan unit-ubsan unit-tsan unit-valgrind unit-gcc unit-coverage functional functional-asan functional-ubsan functional-coverage fuzz-coverage cross-aarch64 cross-arm cross-win64)
  if(CDASH_PROFILE STREQUAL _p)
    set(_profile_ok TRUE)
  endif()
endforeach()
if(NOT _profile_ok)
  message(FATAL_ERROR "CDASH_PROFILE must be unit, unit-nowallet, unit-asan, unit-ubsan, unit-tsan, unit-valgrind, unit-gcc, unit-coverage, functional, functional-asan, functional-ubsan, functional-coverage, fuzz-coverage, cross-aarch64, cross-arm or cross-win64")
endif()

# Shared cross-compile setup
set(_is_cross FALSE)
set(_cross_emu_kind "qemu")
set(_cross_binfmt "")
set(_cross_sysroot "")
set(_cross_loader "")
set(_cross_cxx_flags "")
set(_cross_opts "")
if(CDASH_PROFILE STREQUAL "cross-aarch64")
  set(_is_cross TRUE)
  set(_cross_label "aarch64")
  set(_cross_host "aarch64-linux-gnu")
  set(_cross_emu_names qemu-aarch64-static qemu-aarch64)
  set(_cross_binfmt "qemu-aarch64")
  set(_cross_sysroot "/usr/aarch64-linux-gnu")
  set(_cross_loader "lib/ld-linux-aarch64.so.1")
elseif(CDASH_PROFILE STREQUAL "cross-arm")
  set(_is_cross TRUE)
  set(_cross_label "arm")
  set(_cross_host "arm-linux-gnueabihf")
  set(_cross_emu_names qemu-arm-static qemu-arm)
  set(_cross_binfmt "qemu-arm")
  set(_cross_sysroot "/usr/arm-linux-gnueabihf")
  set(_cross_loader "lib/ld-linux-armhf.so.3")
  set(_cross_cxx_flags "-Wno-psabi")   # silence GCC psabi notes on 32-bit ARM
elseif(CDASH_PROFILE STREQUAL "cross-win64")
  set(_is_cross TRUE)
  set(_cross_label "win64")
  set(_cross_host "x86_64-w64-mingw32ucrt")   # UCRT, as Bitcoin Core's depends/CI use
  set(_cross_emu_kind "wine")
  set(_cross_emu_names wine64 wine)
  set(_cross_opts "-DENABLE_IPC=OFF" "-DWITH_USDT=OFF" "-DREDUCE_EXPORTS=ON")
endif()

if(NOT CDASH_MODEL STREQUAL "Experimental" AND NOT CDASH_MODEL STREQUAL "Nightly")
  message(FATAL_ERROR "CDASH_MODEL must be Experimental or Nightly")
endif()

if(NOT CDASH_JOBS AND DEFINED ENV{CDASH_JOBS})
  set(CDASH_JOBS "$ENV{CDASH_JOBS}")
endif()
if(NOT CDASH_JOBS)
  include(ProcessorCount)
  ProcessorCount(CDASH_JOBS)
endif()
if(NOT CDASH_JOBS OR CDASH_JOBS EQUAL 0)
  set(CDASH_JOBS 1)
endif()

set(CTEST_BINARY_DIRECTORY "${CTEST_SOURCE_DIRECTORY}/build-${CDASH_PROFILE}")
set(CTEST_CMAKE_GENERATOR "Ninja")
set(CTEST_USE_LAUNCHERS ON)
set(CTEST_UPDATE_VERSION_ONLY ON)
find_program(CTEST_UPDATE_COMMAND git)
site_name(CTEST_SITE)

if(NOT CTEST_BUILD_NAME)
  string(TOLOWER "${CMAKE_HOST_SYSTEM_NAME}" _os)

  if(CDASH_PROFILE STREQUAL "unit-gcc" OR _is_cross)
    set(_compiler "gcc")
  else()
    set(_compiler "clang")
  endif()

  set(CTEST_BUILD_NAME "${_os}-${CMAKE_HOST_SYSTEM_PROCESSOR}-${_compiler}-${CDASH_PROFILE}-ninja")
endif()

set(_submit_url "${CTEST_SUBMIT_URL}")
if(NOT _submit_url)
  set(_submit_url "http://127.0.0.1:8080/submit.php?project=core")
endif()

function(cdash_submit_part part)
  if(NOT CDASH_SUBMIT)
    return()
  endif()
  ctest_submit(PARTS ${part} RETRY_COUNT 3 RETRY_DELAY 5)
endfunction()

get_filename_component(_launchers "${CMAKE_CURRENT_LIST_DIR}/enable_launchers.cmake" ABSOLUTE)
include("${CMAKE_CURRENT_LIST_DIR}/coverage.cmake")

set(_opts
  "-DCMAKE_BUILD_TYPE=RelWithDebInfo"
  "-DBUILD_GUI=OFF"
  "-DBUILD_GUI_TESTS=OFF"
  "-DBUILD_BENCH=OFF"
  "-DBUILD_FUZZ_BINARY=OFF"
  "-DENABLE_IPC=OFF"
  "-DCTEST_USE_LAUNCHERS=ON"
  "-DCMAKE_PROJECT_TOP_LEVEL_INCLUDES=${_launchers}"
)

if(CDASH_PROFILE STREQUAL "unit")
  list(APPEND _opts
    "-DBUILD_TESTS=ON"
    "-DENABLE_WALLET=ON"
    "-DCMAKE_C_COMPILER=clang"
    "-DCMAKE_CXX_COMPILER=clang++"
  )
elseif(CDASH_PROFILE STREQUAL "unit-nowallet")
  list(APPEND _opts
    "-DBUILD_TESTS=ON"
    "-DENABLE_WALLET=OFF"
    "-DCMAKE_C_COMPILER=clang"
    "-DCMAKE_CXX_COMPILER=clang++"
  )
elseif(CDASH_PROFILE STREQUAL "unit-asan")
  list(APPEND _opts
    "-DCMAKE_C_COMPILER=clang"
    "-DCMAKE_CXX_COMPILER=clang++"
    "-DSANITIZERS=address"
    "-DBUILD_TESTS=ON"
    "-DENABLE_WALLET=ON"
  )
elseif(CDASH_PROFILE STREQUAL "unit-ubsan")
  list(APPEND _opts
    "-DCMAKE_C_COMPILER=clang"
    "-DCMAKE_CXX_COMPILER=clang++"
    "-DSANITIZERS=undefined,integer,float-divide-by-zero"
    "-DBUILD_TESTS=ON"
    "-DENABLE_WALLET=ON"
  )
elseif(CDASH_PROFILE STREQUAL "unit-tsan")
  list(APPEND _opts
    "-DCMAKE_C_COMPILER=clang"
    "-DCMAKE_CXX_COMPILER=clang++"
    "-DSANITIZERS=thread"
    "-DBUILD_TESTS=ON"
    "-DENABLE_WALLET=ON"
    "-DBUILD_GUI=OFF"
  )
elseif(CDASH_PROFILE STREQUAL "unit-valgrind")
  list(APPEND _opts
    "-DCMAKE_C_COMPILER=clang"
    "-DCMAKE_CXX_COMPILER=clang++"
    "-DBUILD_TESTS=ON"
    "-DENABLE_WALLET=ON"
    "-DBUILD_GUI=OFF"
  )
elseif(CDASH_PROFILE STREQUAL "unit-gcc")
  list(APPEND _opts
    "-DBUILD_TESTS=ON"
    "-DENABLE_WALLET=ON"
    "-DCMAKE_C_COMPILER=gcc"
    "-DCMAKE_CXX_COMPILER=g++"
  )
elseif(CDASH_PROFILE STREQUAL "unit-coverage")
  unit_coverage_configure_options(_opts)
elseif(CDASH_PROFILE STREQUAL "functional")
  list(APPEND _opts
    "-DBUILD_TESTS=OFF"
    "-DBUILD_FUNCTIONAL_TESTS=ON"
    "-DENABLE_WALLET=ON"
    "-DBUILD_DAEMON=ON"
    "-DBUILD_BENCH=ON"
    "-DBUILD_UTIL=ON"
    "-DBUILD_UTIL_CHAINSTATE=ON"
    "-DBUILD_WALLET_TOOL=ON"
    "-DWITH_ZMQ=ON"
    "-DENABLE_IPC=ON"
    "-DBUILD_CLI=ON"
    "-DCMAKE_C_COMPILER=clang"
    "-DCMAKE_CXX_COMPILER=clang++"
  )
elseif(CDASH_PROFILE STREQUAL "functional-asan")
  list(APPEND _opts
    "-DCMAKE_C_COMPILER=clang"
    "-DCMAKE_CXX_COMPILER=clang++"
    "-DSANITIZERS=address"
    "-DBUILD_TESTS=OFF"
    "-DBUILD_FUNCTIONAL_TESTS=ON"
    "-DENABLE_WALLET=ON"
    "-DBUILD_DAEMON=ON"
    "-DBUILD_BENCH=ON"
    "-DBUILD_UTIL=ON"
    "-DBUILD_UTIL_CHAINSTATE=ON"
    "-DBUILD_WALLET_TOOL=ON"
    "-DWITH_ZMQ=ON"
    "-DENABLE_IPC=ON"
    "-DBUILD_CLI=ON"
  )
elseif(CDASH_PROFILE STREQUAL "functional-ubsan")
  list(APPEND _opts
    "-DCMAKE_C_COMPILER=clang"
    "-DCMAKE_CXX_COMPILER=clang++"
    "-DSANITIZERS=undefined,integer,float-divide-by-zero"
    "-DBUILD_TESTS=OFF"
    "-DBUILD_FUNCTIONAL_TESTS=ON"
    "-DENABLE_WALLET=ON"
    "-DBUILD_DAEMON=ON"
    "-DBUILD_BENCH=ON"
    "-DBUILD_UTIL=ON"
    "-DBUILD_UTIL_CHAINSTATE=ON"
    "-DBUILD_WALLET_TOOL=ON"
    "-DWITH_ZMQ=ON"
    "-DENABLE_IPC=ON"
    "-DBUILD_CLI=ON"
  )
elseif(CDASH_PROFILE STREQUAL "functional-coverage")
  functional_coverage_configure_options(_opts)
elseif(CDASH_PROFILE STREQUAL "fuzz-coverage")
  fuzz_coverage_configure_options(_opts)
elseif(_is_cross)
  if(NOT CDASH_CROSS_TOOLCHAIN AND DEFINED ENV{CDASH_CROSS_TOOLCHAIN})
    set(CDASH_CROSS_TOOLCHAIN "$ENV{CDASH_CROSS_TOOLCHAIN}")
  endif()
  if(NOT CDASH_CROSS_TOOLCHAIN)
    set(CDASH_CROSS_TOOLCHAIN "${CTEST_SOURCE_DIRECTORY}/depends/${_cross_host}/toolchain.cmake")
  endif()
  if(NOT EXISTS "${CDASH_CROSS_TOOLCHAIN}")
    message(FATAL_ERROR
      "${CDASH_PROFILE}: toolchain not found: ${CDASH_CROSS_TOOLCHAIN}\n"
      "Run: make -C ${CTEST_SOURCE_DIRECTORY}/depends HOST=${_cross_host} NO_QT=1 -j${CDASH_JOBS}")
  endif()

  set(_cross_emu "")
  if(NOT DEFINED CDASH_CROSS_TEST OR CDASH_CROSS_TEST)
    if(CDASH_CROSS_EMULATOR)
      set(_cross_emu "${CDASH_CROSS_EMULATOR}")
    else()
      find_program(_cross_emu_found NAMES ${_cross_emu_names})
      if(_cross_emu_found)
        set(_cross_emu "${_cross_emu_found}")
      endif()
    endif()
  endif()
  set(_cross_run_tests FALSE)
  if(_cross_emu)
    set(_cross_run_tests TRUE)
  endif()

  if(_cross_cxx_flags)
    list(APPEND _opts "\"-DCMAKE_CXX_FLAGS=${_cross_cxx_flags}\"")
  endif()
  list(APPEND _opts
    "\"-DCMAKE_TOOLCHAIN_FILE=${CDASH_CROSS_TOOLCHAIN}\""
    "-DBUILD_GUI=OFF"
    "-DBUILD_TESTS=ON"
    "-DENABLE_WALLET=ON"
    ${_cross_opts}
  )
  if(_cross_run_tests)
    list(APPEND _opts "\"-DCMAKE_CROSSCOMPILING_EMULATOR=${_cross_emu}\"")
    if(_cross_emu_kind STREQUAL "wine")
      # Private Wine prefix in the build tree, no debug output, no Mono/Gecko prompts.
      if(NOT DEFINED ENV{WINEPREFIX})
        set(ENV{WINEPREFIX} "${CTEST_BINARY_DIRECTORY}/wineprefix")
      endif()
      set(ENV{WINEDEBUG} "-all")
      set(ENV{WINEDLLOVERRIDES} "mscoree,mshtml=")
    elseif(EXISTS "${_cross_sysroot}/${_cross_loader}")
      set(ENV{QEMU_LD_PREFIX} "${_cross_sysroot}")
    endif()
  endif()

  set(_cross_exclude "")
  if(_cross_run_tests AND _cross_binfmt)
    file(GLOB _binfmt "/proc/sys/fs/binfmt_misc/${_cross_binfmt}*")
    if(NOT _binfmt)
      message(WARNING "${CDASH_PROFILE}: no ${_cross_binfmt} binfmt_misc handler; excluding system_tests")
      set(_cross_exclude "^system_tests$")
    endif()
  endif()
endif()

set(CTEST_CONFIGURE_COMMAND "${CMAKE_COMMAND} -S ${CTEST_SOURCE_DIRECTORY} -B ${CTEST_BINARY_DIRECTORY} -G Ninja")
foreach(_o IN LISTS _opts)
  string(APPEND CTEST_CONFIGURE_COMMAND " ${_o}")
endforeach()

message(STATUS "Model  : ${CDASH_MODEL}")
message(STATUS "Profile: ${CDASH_PROFILE}")
message(STATUS "Jobs   : ${CDASH_JOBS}")
message(STATUS "Source : ${CTEST_SOURCE_DIRECTORY}")
message(STATUS "Binary : ${CTEST_BINARY_DIRECTORY}")
message(STATUS "Name   : ${CTEST_BUILD_NAME}")
message(STATUS "Instrumentation: ${_instrumentation}")
if(CDASH_PROFILE MATCHES "coverage$")
  message(STATUS "Coverage submit: ${CDASH_COVERAGE_SUBMIT}")
endif()
message(STATUS "Submit : ${_submit_url}")

file(MAKE_DIRECTORY "${CTEST_BINARY_DIRECTORY}")

ctest_start(${CDASH_MODEL})
set(CTEST_SUBMIT_URL "${_submit_url}")
cdash_submit_part(Start)

if(CTEST_UPDATE_COMMAND)
  ctest_update()
  cdash_submit_part(Update)
endif()

ctest_configure(RETURN_VALUE configure_result)
cdash_submit_part(Configure)

ctest_build(
  PARALLEL_LEVEL ${CDASH_JOBS}
  NUMBER_ERRORS build_errors
  NUMBER_WARNINGS build_warnings
  RETURN_VALUE build_result
)
cdash_submit_part(Build)

if(CDASH_PROFILE STREQUAL "unit-asan")
  set(CTEST_MEMORYCHECK_TYPE "AddressSanitizer")
  set(CTEST_MEMORYCHECK_SANITIZER_OPTIONS
    "verbosity=1:symbolize=1:detect_leaks=1:detect_stack_use_after_return=1:check_initialization_order=1:strict_init_order=1:abort_on_error=1")
  if(EXISTS "${CTEST_SOURCE_DIRECTORY}/test/sanitizer_suppressions/lsan")
    set(ENV{LSAN_OPTIONS}
      "suppressions=${CTEST_SOURCE_DIRECTORY}/test/sanitizer_suppressions/lsan")
  endif()
  ctest_memcheck(PARALLEL_LEVEL ${CDASH_JOBS} RETURN_VALUE test_result)
  cdash_submit_part(MemCheck)
elseif(CDASH_PROFILE STREQUAL "unit-ubsan")
  set(CTEST_MEMORYCHECK_TYPE "UndefinedBehaviorSanitizer")
  set(_ubsan_opts "verbosity=1:print_stacktrace=1:halt_on_error=1:report_error_type=1")
  if(EXISTS "${CTEST_SOURCE_DIRECTORY}/test/sanitizer_suppressions/ubsan")
    string(APPEND _ubsan_opts
      ":suppressions=${CTEST_SOURCE_DIRECTORY}/test/sanitizer_suppressions/ubsan")
  endif()
  set(CTEST_MEMORYCHECK_SANITIZER_OPTIONS "${_ubsan_opts}")
  ctest_memcheck(PARALLEL_LEVEL ${CDASH_JOBS} RETURN_VALUE test_result)
  cdash_submit_part(MemCheck)
elseif(CDASH_PROFILE STREQUAL "unit-tsan")
  set(CTEST_MEMORYCHECK_TYPE "ThreadSanitizer")
  set(_tsan_opts "halt_on_error=1:second_deadlock_stack=1")
  if(EXISTS "${CTEST_SOURCE_DIRECTORY}/test/sanitizer_suppressions/tsan")
    string(APPEND _tsan_opts
      ":suppressions=${CTEST_SOURCE_DIRECTORY}/test/sanitizer_suppressions/tsan")
  endif()
  set(CTEST_MEMORYCHECK_SANITIZER_OPTIONS "${_tsan_opts}")
  ctest_memcheck(PARALLEL_LEVEL ${CDASH_JOBS} RETURN_VALUE test_result)
  cdash_submit_part(MemCheck)
elseif(CDASH_PROFILE STREQUAL "unit-valgrind")
  find_program(CTEST_MEMORYCHECK_COMMAND valgrind REQUIRED)
  set(CTEST_MEMORYCHECK_TYPE "Valgrind")
  set(CTEST_MEMORYCHECK_COMMAND_OPTIONS
    "--error-exitcode=1 --leak-check=full --show-leak-kinds=definite --errors-for-leak-kinds=definite --track-origins=yes --error-limit=no --child-silent-after-fork=yes")
  set(CTEST_TEST_TIMEOUT 7200)
  if(EXISTS "${CTEST_SOURCE_DIRECTORY}/test/sanitizer_suppressions/valgrind.supp")
    set(CTEST_MEMORYCHECK_SUPPRESSIONS_FILE
      "${CTEST_SOURCE_DIRECTORY}/test/sanitizer_suppressions/valgrind.supp")
  endif()
  ctest_memcheck(PARALLEL_LEVEL ${CDASH_JOBS} RETURN_VALUE test_result)
  cdash_submit_part(MemCheck)
elseif(CDASH_PROFILE STREQUAL "unit-coverage")
  run_unit_coverage()
elseif(CDASH_PROFILE STREQUAL "functional-coverage")
  run_functional_coverage()
elseif(CDASH_PROFILE STREQUAL "fuzz-coverage")
  run_fuzz_coverage()
elseif(CDASH_PROFILE STREQUAL "functional" OR CDASH_PROFILE STREQUAL "functional-asan" OR CDASH_PROFILE STREQUAL "functional-ubsan")
  if(CDASH_PROFILE STREQUAL "functional-asan")
    set(ENV{ASAN_OPTIONS}
      "detect_leaks=1:abort_on_error=1:detect_stack_use_after_return=1")
    if(EXISTS "${CTEST_SOURCE_DIRECTORY}/test/sanitizer_suppressions/lsan")
      set(ENV{LSAN_OPTIONS}
        "suppressions=${CTEST_SOURCE_DIRECTORY}/test/sanitizer_suppressions/lsan")
    endif()
  elseif(CDASH_PROFILE STREQUAL "functional-ubsan")
    set(_ubsan_opts "print_suppressions=0:print_stacktrace=1:halt_on_error=1:report_error_type=1")
    if(EXISTS "${CTEST_SOURCE_DIRECTORY}/test/sanitizer_suppressions/ubsan")
      string(APPEND _ubsan_opts
        ":suppressions=${CTEST_SOURCE_DIRECTORY}/test/sanitizer_suppressions/ubsan")
    endif()
    set(ENV{UBSAN_OPTIONS} "${_ubsan_opts}")
  endif()
  ctest_test(
    INCLUDE_LABEL "functional"
    EXCLUDE_LABEL "extended"
    PARALLEL_LEVEL ${CDASH_JOBS}
    RETURN_VALUE test_result
  )
  cdash_submit_part(Test)
elseif(CDASH_PROFILE STREQUAL "cross-aarch64")
  if(_cross_run_tests)
    set(CTEST_TEST_TIMEOUT 600)
    if(_cross_exclude)
      ctest_test(PARALLEL_LEVEL ${CDASH_JOBS} EXCLUDE "${_cross_exclude}" RETURN_VALUE test_result)
    else()
      ctest_test(PARALLEL_LEVEL ${CDASH_JOBS} RETURN_VALUE test_result)
    endif()
    cdash_submit_part(Test)
  else()
    message(STATUS "cross-aarch64: no emulator, skipping tests")
  endif()
elseif(_is_cross)
  if(_cross_run_tests)
    if(_cross_emu_kind STREQUAL "wine")
      # Create the Wine prefix up front so parallel tests don't race to do it.
      execute_process(COMMAND "${_cross_emu}" wineboot --init
        RESULT_VARIABLE _wineboot_rc OUTPUT_QUIET ERROR_QUIET)
      message(STATUS "wineboot --init: ${_wineboot_rc} (WINEPREFIX=$ENV{WINEPREFIX})")
    endif()
    set(CTEST_TEST_TIMEOUT 600)
    if(_cross_exclude)
      ctest_test(PARALLEL_LEVEL ${CDASH_JOBS} EXCLUDE "${_cross_exclude}" RETURN_VALUE test_result)
    else()
      ctest_test(PARALLEL_LEVEL ${CDASH_JOBS} RETURN_VALUE test_result)
    endif()
    cdash_submit_part(Test)
  else()
    message(STATUS "${CDASH_PROFILE}: no emulator, skipping tests")
  endif()
else()
  ctest_test(PARALLEL_LEVEL ${CDASH_JOBS} RETURN_VALUE test_result)
  cdash_submit_part(Test)
endif()

cdash_submit_part(Done)

if(NOT CDASH_SUBMIT)
  message(STATUS "Skipping submit")
endif()

message(STATUS "configure=${configure_result} build=${build_result} "
               "errors=${build_errors} warnings=${build_warnings} "
               "test=${test_result} coverage=${coverage_result}")

if(configure_result OR build_result OR test_result OR coverage_result)
  message(FATAL_ERROR "Dashboard failed")
endif()