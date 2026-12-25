# The smallest useful project file.
cdash_default(CTEST_SOURCE_DIRECTORY "${CDASH_CONFIG}/..")
cdash_configure(-DCMAKE_BUILD_TYPE=RelWithDebInfo)
