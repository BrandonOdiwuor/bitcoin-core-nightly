# ThreadSanitizer.
cdash_sanitizer(thread ThreadSanitizer TSAN_OPTIONS "halt_on_error=1:second_deadlock_stack=1")
cdash_suppressions(_file tsan)
if(_file)
  string(APPEND CDASH_SANITIZER_OPTIONS ":suppressions=${_file}")
endif()
