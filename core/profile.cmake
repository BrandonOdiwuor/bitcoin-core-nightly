# The commands that project.cmake and profiles/*.cmake are written with.
#
#   cdash_extends(<profile>)       start from another profile
#   cdash_use(<feature>)           turn on core/features/<feature>.cmake
#   cdash_compiler(<compiler>)     clang, gcc, clang-N, gcc-N, or toolchain
#   cdash_build_name(<name>)       profile default for CTEST_BUILD_NAME
#   cdash_configure(-D...)         add CMake options; later ones win
#   cdash_flags(<flags> [LINK <flags>])   add compiler and linker flags
#   cdash_tests([RUNNER plain|memcheck] [BUILD <dir>] [TIMEOUT <sec>] [<ctest_test arguments>])
#   cdash_hook(BEFORE_CONFIGURE|BEFORE_BUILD|BEFORE_TEST|AFTER_TEST <function>)
#   cdash_default(<var> <value>...)       set <var> unless it has a value
#
# These are macros, so that they set variables in the driver's scope.

# Uses the first non-empty value.
macro(cdash_default var)
  foreach(_value IN ITEMS ${ARGN})
    if("${${var}}" STREQUAL "")
      set(${var} "${_value}")
    endif()
  endforeach()
endmacro()

macro(cdash_extends profile)
  include("${CDASH_CONFIG}/profiles/${profile}.cmake")
endmacro()

# A project can add its own features, or replace one, in <config>/features/.
macro(cdash_use feature)
  if(EXISTS "${CDASH_CONFIG}/features/${feature}.cmake")
    include("${CDASH_CONFIG}/features/${feature}.cmake")
  else()
    include("${CDASH_CORE_DIR}/features/${feature}.cmake")
  endif()
endmacro()

macro(cdash_compiler compiler)
  if(NOT _cdash_cli_compiler)
    set(CDASH_COMPILER "${compiler}")
  endif()
endmacro()

macro(cdash_build_name name)
  set(CDASH_PROFILE_BUILD_NAME "${name}")
endmacro()

macro(cdash_configure)
  list(APPEND CDASH_CONFIGURE_OPTIONS ${ARGN})
endmacro()

macro(cdash_flags)
  cmake_parse_arguments(_flags "" "" "LINK" ${ARGN})
  list(APPEND _cdash_compile_flags ${_flags_UNPARSED_ARGUMENTS})
  list(APPEND _cdash_link_flags ${_flags_LINK})
endmacro()

macro(cdash_tests)
  cmake_parse_arguments(_tests "" "RUNNER;BUILD;TIMEOUT" "" ${ARGN})
  if(_tests_RUNNER)
    set(CDASH_TEST_RUNNER "${_tests_RUNNER}")
  endif()
  if(_tests_BUILD)
    set(CDASH_TEST_DIR "${_tests_BUILD}")
  endif()
  if(_tests_TIMEOUT)
    set(CTEST_TEST_TIMEOUT "${_tests_TIMEOUT}")
  endif()
  list(APPEND CDASH_TEST_ARGS ${_tests_UNPARSED_ARGUMENTS})
endmacro()

macro(cdash_hook when function)
  list(APPEND _cdash_hooks_${when} ${function})
endmacro()

macro(cdash_run_hooks when)
  foreach(_hook IN LISTS _cdash_hooks_${when})
    cmake_language(CALL ${_hook})
  endforeach()
endmacro()

# Shared by the sanitizer features. A project whose build has its own option
# for sanitizers names it in CDASH_SANITIZER_OPTION; otherwise the flags are
# passed directly.
macro(cdash_sanitizer checks type env_var options)
  if(CDASH_SANITIZER_OPTION)
    cdash_configure("-D${CDASH_SANITIZER_OPTION}=${checks}")
  else()
    cdash_flags(-fsanitize=${checks} -fno-omit-frame-pointer LINK -fsanitize=${checks})
  endif()
  set(CTEST_MEMORYCHECK_TYPE "${type}")
  set(CDASH_SANITIZER_ENV "${env_var}")
  set(CDASH_SANITIZER_OPTIONS "${options}")
  cdash_tests(RUNNER memcheck)
endmacro()

# Path of a file in CDASH_SUPPRESSIONS_DIR (relative to the source tree), or empty.
macro(cdash_suppressions out_var name)
  set(${out_var} "")
  set(_dir "${CTEST_SOURCE_DIRECTORY}/${CDASH_SUPPRESSIONS_DIR}")
  if(CDASH_SUPPRESSIONS_DIR AND EXISTS "${_dir}/${name}")
    set(${out_var} "${_dir}/${name}")
  endif()
endmacro()

# Reads the project and the profile, then turns them into CTest settings.
macro(cdash_load_profile config profile)
  get_filename_component(CDASH_CONFIG "${config}" ABSOLUTE)
  if(NOT EXISTS "${CDASH_CONFIG}/project.cmake")
    message(FATAL_ERROR "CDASH_CONFIG has no project.cmake: '${CDASH_CONFIG}'")
  endif()

  # Preserve CLI overrides before loading project.cmake and the profile.
  set(_cdash_cli_compiler "")
  if(DEFINED CDASH_COMPILER AND NOT "${CDASH_COMPILER}" STREQUAL "")
    set(_cdash_cli_compiler "${CDASH_COMPILER}")
  endif()
  set(_cdash_cli_configure_options "")
  if(DEFINED CDASH_CONFIGURE_OPTIONS AND NOT "${CDASH_CONFIGURE_OPTIONS}" STREQUAL "")
    set(_cdash_cli_configure_options ${CDASH_CONFIGURE_OPTIONS})
    set(CDASH_CONFIGURE_OPTIONS "")
  endif()
  set(_cdash_cli_test_args "")
  if(DEFINED CDASH_TEST_ARGS AND NOT "${CDASH_TEST_ARGS}" STREQUAL "")
    set(_cdash_cli_test_args ${CDASH_TEST_ARGS})
    set(CDASH_TEST_ARGS "")
  endif()

  set(CDASH_TEST_RUNNER plain)
  set(CDASH_SKIP_TEST OFF)
  set(CDASH_SKIP_TEST_REASON "")
  set(CDASH_TEST_FAILED_REASON "")
  set(CDASH_TEST_DIR "")
  set(CDASH_PROFILE_BUILD_NAME "")

  include("${CDASH_CONFIG}/project.cmake")
  get_filename_component(CTEST_SOURCE_DIRECTORY "${CTEST_SOURCE_DIRECTORY}" ABSOLUTE)
  if(NOT EXISTS "${CTEST_SOURCE_DIRECTORY}/CMakeLists.txt")
    message(FATAL_ERROR "CTEST_SOURCE_DIRECTORY is not a CMake project: '${CTEST_SOURCE_DIRECTORY}'")
  endif()

  # Allow project.cmake to define a default profile when CDASH_PROFILE is empty.
  set(_profile "${profile}")
  if("${_profile}" STREQUAL "" AND DEFINED CDASH_DEFAULT_PROFILE AND NOT "${CDASH_DEFAULT_PROFILE}" STREQUAL "")
    set(_profile "${CDASH_DEFAULT_PROFILE}")
    set(CDASH_PROFILE "${_profile}")
  endif()
  if("${_profile}" STREQUAL "" OR NOT EXISTS "${CDASH_CONFIG}/profiles/${_profile}.cmake")
    file(GLOB _names RELATIVE "${CDASH_CONFIG}/profiles" "${CDASH_CONFIG}/profiles/*.cmake")
    list(TRANSFORM _names REPLACE "\\.cmake$" "")
    list(SORT _names)
    list(JOIN _names ", " _names)
    message(FATAL_ERROR "Unknown CDASH_PROFILE '${_profile}'. Available: ${_names}")
  endif()

  include("${CDASH_CONFIG}/profiles/${_profile}.cmake")

  # Compiler: default to clang unless the CLI or profile chose one.
  cdash_default(CDASH_COMPILER "clang")
  if(CDASH_COMPILER STREQUAL "toolchain")
    if(CDASH_REQUIRES_COMPILER)
      message(FATAL_ERROR "Profile '${_profile}' needs ${CDASH_REQUIRES_COMPILER}, not toolchain")
    endif()
  else()
    if(NOT CDASH_COMPILER MATCHES "^(clang|gcc)(-[0-9]+)?$")
      message(FATAL_ERROR "CDASH_COMPILER must be clang, gcc (optionally with a version), or toolchain")
    endif()
    set(_family "${CMAKE_MATCH_1}")
    set(_version "${CMAKE_MATCH_2}")
    if(CDASH_REQUIRES_COMPILER AND NOT _family STREQUAL CDASH_REQUIRES_COMPILER)
      message(FATAL_ERROR "Profile '${_profile}' needs ${CDASH_REQUIRES_COMPILER}, not ${CDASH_COMPILER}")
    endif()
    if(_family STREQUAL "clang")
      set(_cxx "clang++${_version}")
    else()
      set(_cxx "g++${_version}")
    endif()
    cdash_configure("-DCMAKE_C_COMPILER=${CDASH_COMPILER}" "-DCMAKE_CXX_COMPILER=${_cxx}")
  endif()

  # Flags
  cdash_default(CDASH_C_FLAGS_OPTION CMAKE_C_FLAGS)
  cdash_default(CDASH_CXX_FLAGS_OPTION CMAKE_CXX_FLAGS)
  cdash_default(CDASH_LINK_FLAGS_OPTION CMAKE_EXE_LINKER_FLAGS)
  if(_cdash_compile_flags)
    list(JOIN _cdash_compile_flags " " _flags)
    cdash_configure("-D${CDASH_C_FLAGS_OPTION}=${_flags}" "-D${CDASH_CXX_FLAGS_OPTION}=${_flags}")
  endif()
  if(_cdash_link_flags)
    list(JOIN _cdash_link_flags " " _flags)
    cdash_configure("-D${CDASH_LINK_FLAGS_OPTION}=${_flags}")
  endif()

  # Launchers give CDash the output of each failed compile command.
  cdash_configure("-DCTEST_USE_LAUNCHERS=ON"
    "-DCMAKE_PROJECT_TOP_LEVEL_INCLUDES=${CDASH_CORE_DIR}/launchers.cmake")

  # Re-apply CLI overrides last so explicit caller flags always win.
  if(_cdash_cli_configure_options)
    cdash_configure(${_cdash_cli_configure_options})
  endif()
  if(DEFINED CMAKE_C_COMPILER AND NOT "${CMAKE_C_COMPILER}" STREQUAL "")
    cdash_configure("-DCMAKE_C_COMPILER=${CMAKE_C_COMPILER}")
  endif()
  if(DEFINED CMAKE_CXX_COMPILER AND NOT "${CMAKE_CXX_COMPILER}" STREQUAL "")
    cdash_configure("-DCMAKE_CXX_COMPILER=${CMAKE_CXX_COMPILER}")
  endif()
  if(_cdash_cli_test_args)
    set(CDASH_TEST_ARGS ${_cdash_cli_test_args})
  endif()

  # ctest_memcheck() passes the sanitizer options itself; a plain run needs
  # them in the environment.
  if(CDASH_SANITIZER_ENV)
    if(CDASH_TEST_RUNNER STREQUAL "memcheck")
      set(CTEST_MEMORYCHECK_SANITIZER_OPTIONS "${CDASH_SANITIZER_OPTIONS}")
    else()
      set(ENV{${CDASH_SANITIZER_ENV}} "${CDASH_SANITIZER_OPTIONS}")
    endif()
  endif()
endmacro()
