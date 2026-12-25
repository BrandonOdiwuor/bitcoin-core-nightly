# Shared Bitcoin Core cross-compilation setup (depends toolchain + QEMU/Wine).
# Profiles set before cdash_use(cross):
#   CDASH_CROSS_LABEL              e.g. aarch64, arm, win64
#   CDASH_CROSS_HOST               e.g. aarch64-linux-gnu, x86_64-w64-mingw32ucrt
#   CDASH_CROSS_EMU_KIND           qemu (default) or wine
#   CDASH_CROSS_EMU_NAMES          list of emulator binary names to search
#   CDASH_CROSS_BINFMT             optional binfmt_misc handler prefix (e.g. qemu-aarch64)
#   CDASH_CROSS_SYSROOT            optional sysroot for QEMU_LD_PREFIX
#   CDASH_CROSS_LOADER             optional dynamic loader path under sysroot
#   CDASH_CROSS_CXX_FLAGS          optional extra CMAKE_CXX_FLAGS (e.g. -Wno-psabi)
#   CDASH_CROSS_CONFIGURE_OPTIONS  optional extra -D... options

cdash_compiler(toolchain)
string(TOLOWER "${CMAKE_HOST_SYSTEM_NAME}" _cross_os)
cdash_build_name("${_cross_os}-${CDASH_CROSS_LABEL}-gcc-cross-ninja")

cdash_default(CDASH_CROSS_EMU_KIND "qemu")
cdash_default(CDASH_CROSS_TEST ON)
cdash_default(CDASH_CROSS_TIMEOUT 600)
cdash_default(CDASH_CROSS_TOOLCHAIN
  "$ENV{CDASH_CROSS_TOOLCHAIN}"
  "${CTEST_SOURCE_DIRECTORY}/depends/${CDASH_CROSS_HOST}/toolchain.cmake")

# Checked here, before anything is submitted. A dry run doesn't need it.
if(NOT CDASH_DRY_RUN AND NOT EXISTS "${CDASH_CROSS_TOOLCHAIN}")
  message(FATAL_ERROR
    "${CDASH_PROFILE}: toolchain not found: ${CDASH_CROSS_TOOLCHAIN}\n"
    "Run: make -C ${CTEST_SOURCE_DIRECTORY}/depends HOST=${CDASH_CROSS_HOST} NO_QT=1 -j${CDASH_JOBS}")
endif()

set(_cross_emu "")
if(CDASH_CROSS_TEST)
  if(CDASH_CROSS_EMULATOR)
    set(_cross_emu "${CDASH_CROSS_EMULATOR}")
  else()
    find_program(_cross_emu_found NAMES ${CDASH_CROSS_EMU_NAMES})
    if(_cross_emu_found)
      set(_cross_emu "${_cross_emu_found}")
    endif()
  endif()
endif()
set(CDASH_CROSS_RESOLVED_EMULATOR "${_cross_emu}")

if(CDASH_CROSS_CXX_FLAGS)
  cdash_configure("-DCMAKE_CXX_FLAGS=${CDASH_CROSS_CXX_FLAGS}")
endif()
cdash_configure(
  "-DCMAKE_TOOLCHAIN_FILE=${CDASH_CROSS_TOOLCHAIN}"
  -DBUILD_GUI=OFF
  -DBUILD_TESTS=ON
  -DENABLE_WALLET=ON
  ${CDASH_CROSS_CONFIGURE_OPTIONS}
)

if(_cross_emu)
  cdash_configure("-DCMAKE_CROSSCOMPILING_EMULATOR=${_cross_emu}")
  cdash_tests(TIMEOUT "${CDASH_CROSS_TIMEOUT}")
  if(CDASH_CROSS_BINFMT)
    file(GLOB _binfmt "/proc/sys/fs/binfmt_misc/${CDASH_CROSS_BINFMT}*")
    if(NOT _binfmt)
      message(WARNING "${CDASH_PROFILE}: no ${CDASH_CROSS_BINFMT} binfmt_misc handler; excluding system_tests")
      cdash_tests(EXCLUDE "^system_tests$")
    endif()
  endif()
else()
  set(CDASH_SKIP_TEST ON)
  if(NOT CDASH_CROSS_TEST)
    set(CDASH_SKIP_TEST_REASON "CDASH_CROSS_TEST is OFF")
  else()
    set(CDASH_SKIP_TEST_REASON "no emulator found (${CDASH_CROSS_EMU_NAMES})")
  endif()
endif()

cdash_hook(BEFORE_TEST cross_before_test)

function(cross_before_test)
  if(CDASH_SKIP_TEST OR NOT CDASH_CROSS_RESOLVED_EMULATOR)
    return()
  endif()
  if(CDASH_CROSS_EMU_KIND STREQUAL "wine")
    if(NOT DEFINED ENV{WINEPREFIX})
      set(ENV{WINEPREFIX} "${CTEST_BINARY_DIRECTORY}/wineprefix")
    endif()
    set(ENV{WINEDEBUG} "-all")
    set(ENV{WINEDLLOVERRIDES} "mscoree,mshtml=")
    execute_process(COMMAND "${CDASH_CROSS_RESOLVED_EMULATOR}" wineboot --init
      RESULT_VARIABLE _wineboot_rc OUTPUT_QUIET ERROR_QUIET)
    message(STATUS "wineboot --init: ${_wineboot_rc} (WINEPREFIX=$ENV{WINEPREFIX})")
  elseif(CDASH_CROSS_SYSROOT AND CDASH_CROSS_LOADER
         AND EXISTS "${CDASH_CROSS_SYSROOT}/${CDASH_CROSS_LOADER}")
    set(ENV{QEMU_LD_PREFIX} "${CDASH_CROSS_SYSROOT}")
  endif()
endfunction()
