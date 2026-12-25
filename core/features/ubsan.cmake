# UndefinedBehaviorSanitizer. A project can choose the checks with
# CDASH_UBSAN_CHECKS.
cdash_default(CDASH_UBSAN_CHECKS undefined)
cdash_sanitizer("${CDASH_UBSAN_CHECKS}" UndefinedBehaviorSanitizer UBSAN_OPTIONS
  "verbosity=1:print_stacktrace=1:halt_on_error=1:report_error_type=1")
cdash_suppressions(_file ubsan)
if(_file)
  string(APPEND CDASH_SANITIZER_OPTIONS ":suppressions=${_file}")
endif()
