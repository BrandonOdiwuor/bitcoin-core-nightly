# AddressSanitizer and LeakSanitizer.
cdash_sanitizer(address AddressSanitizer ASAN_OPTIONS
  "verbosity=1:symbolize=1:detect_leaks=1:detect_stack_use_after_return=1:check_initialization_order=1:strict_init_order=1:abort_on_error=1")
cdash_suppressions(_file lsan)
if(_file)
  set(ENV{LSAN_OPTIONS} "suppressions=${_file}")
endif()
