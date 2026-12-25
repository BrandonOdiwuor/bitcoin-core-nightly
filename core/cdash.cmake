# Runs one profile: configure, build, test, and submit each stage to CDash.
#
#   ctest -S core/cdash.cmake -V -DCDASH_CONFIG=<dir> [-DCDASH_PROFILE=<name>]
#
# <dir> holds project.cmake (settings shared by every profile) and
# profiles/<name>.cmake. Nothing in core/ is specific to one project.
cmake_minimum_required(VERSION 3.25)

set(CDASH_CORE_DIR "${CMAKE_CURRENT_LIST_DIR}")
include("${CDASH_CORE_DIR}/profile.cmake")
include("${CDASH_CORE_DIR}/report.cmake")

# --- Settings ---------------------------------------------------------------

cdash_default(CDASH_MODEL "Experimental")
cdash_default(CDASH_SUBMIT ON)
cdash_default(CDASH_CONTINUE_ON_FAILURE OFF)
cdash_default(CDASH_DRY_RUN OFF)
cdash_default(CTEST_SUBMIT_URL "http://127.0.0.1:8080/submit.php?project=core")
set(_submit_url "${CTEST_SUBMIT_URL}") # ctest_start() may replace CTEST_SUBMIT_URL
if(NOT CDASH_MODEL MATCHES "^(Experimental|Nightly)$")
  message(FATAL_ERROR "CDASH_MODEL must be Experimental or Nightly")
endif()

# Compute JOBS before loading the profile so project/profile messages can use it.
include(ProcessorCount)
ProcessorCount(_processors)
cdash_default(CDASH_JOBS "$ENV{CDASH_JOBS}" "${_processors}")
if(CDASH_JOBS LESS 1)
  set(CDASH_JOBS 1)
endif()

cdash_load_profile("${CDASH_CONFIG}" "${CDASH_PROFILE}")

cdash_default(CTEST_BINARY_DIRECTORY "${CTEST_SOURCE_DIRECTORY}/build-${CDASH_PROFILE}")
string(TOLOWER "${CMAKE_HOST_SYSTEM_NAME}" _os)
cdash_default(CTEST_BUILD_NAME
  "${CDASH_PROFILE_BUILD_NAME}"
  "${_os}-${CMAKE_HOST_SYSTEM_PROCESSOR}-${CDASH_COMPILER}-${CDASH_PROFILE}-ninja")
site_name(CTEST_SITE)
set(CTEST_CMAKE_GENERATOR "Ninja")
set(CTEST_USE_LAUNCHERS ON)
set(CTEST_UPDATE_VERSION_ONLY ON)
find_program(CTEST_UPDATE_COMMAND git)
include("${CDASH_CORE_DIR}/instrumentation.cmake")

cdash_print_settings()
if(CDASH_DRY_RUN)
  set(CTEST_RUN_CURRENT_SCRIPT OFF)
  return()
endif()

# --- Stages -----------------------------------------------------------------
# Each stage records its result with cdash_stage() and is submitted even when
# it fails. CAPTURE_CMAKE_ERROR stops an internal CTest error from ending the
# script before the result is reported.

file(MAKE_DIRECTORY "${CTEST_BINARY_DIRECTORY}")
ctest_start(${CDASH_MODEL})
set(CTEST_SUBMIT_URL "${_submit_url}")
cdash_submit(Start)

if(CTEST_UPDATE_COMMAND)
  ctest_update(CAPTURE_CMAKE_ERROR _err)
  cdash_submit(Update)
endif()

# Configure
cdash_run_hooks(BEFORE_CONFIGURE)
ctest_configure(OPTIONS "${CDASH_CONFIGURE_OPTIONS}" RETURN_VALUE _rc CAPTURE_CMAKE_ERROR _err)
cdash_submit(Configure)
if(_rc EQUAL 0 AND _err EQUAL 0)
  cdash_stage(configure ok FIELDS rc "${_rc}")
else()
  cdash_stage(configure failed DETAIL "rc ${_rc}" FIELDS rc "${_rc}")
  set(_skip "configure failed")
endif()

# Build. Errors seen by the launchers fail it even if the tool exited 0.
if(_skip)
  cdash_stage(build skipped DETAIL "${_skip}")
else()
  cdash_run_hooks(BEFORE_BUILD)
  ctest_build(PARALLEL_LEVEL ${CDASH_JOBS} RETURN_VALUE _rc CAPTURE_CMAKE_ERROR _err
    NUMBER_ERRORS _errors NUMBER_WARNINGS _warnings)
  cdash_submit(Build)
  set(_detail DETAIL "${_errors} errors, ${_warnings} warnings"
    FIELDS rc "${_rc}" errors "${_errors}" warnings "${_warnings}")
  if(_rc EQUAL 0 AND _err EQUAL 0 AND _errors EQUAL 0)
    cdash_stage(build ok ${_detail})
  else()
    cdash_stage(build failed ${_detail})
    if(NOT CDASH_CONTINUE_ON_FAILURE)
      set(_skip "build failed")
    endif()
  endif()
endif()

# Test
if(_skip)
  cdash_stage(test skipped DETAIL "${_skip}")
else()
  cdash_run_hooks(BEFORE_TEST)
  if(CDASH_TEST_FAILED_REASON)
    cdash_stage(test failed DETAIL "${CDASH_TEST_FAILED_REASON}" FIELDS rc "1" defects "0")
  elseif(CDASH_SKIP_TEST)
    cdash_default(CDASH_SKIP_TEST_REASON "skipped by profile")
    cdash_stage(test skipped DETAIL "${CDASH_SKIP_TEST_REASON}")
  else()
    set(_args ${CDASH_TEST_ARGS})
    if(CDASH_TEST_DIR)
      list(APPEND _args BUILD "${CDASH_TEST_DIR}")
    endif()
    list(APPEND _args PARALLEL_LEVEL ${CDASH_JOBS}
      RETURN_VALUE _rc CAPTURE_CMAKE_ERROR _err)
    set(_defects 0)
    if(CDASH_TEST_RUNNER STREQUAL "memcheck")
      ctest_memcheck(${_args} DEFECT_COUNT _defects)
      cdash_submit(MemCheck)
    else()
      ctest_test(${_args})
      cdash_submit(Test)
    endif()
    cdash_test_detail(_detail _ran "${_rc}" "${_defects}")
    if(_rc EQUAL 0 AND _err EQUAL 0 AND _defects EQUAL 0 AND _ran)
      cdash_stage(test ok DETAIL "${_detail}" FIELDS rc "${_rc}" defects "${_defects}")
    else()
      cdash_stage(test failed DETAIL "${_detail}" FIELDS rc "${_rc}" defects "${_defects}")
    endif()
    cdash_run_hooks(AFTER_TEST)
  endif()
endif()

cdash_submit(Done)
cdash_finish()
