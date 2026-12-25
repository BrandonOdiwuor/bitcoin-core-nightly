# CTest nightly runner core

Builds and tests any CMake project with a set of profiles, and submits the
results to CDash. Nothing here is specific to one project.

## Use it in your project

Add a directory, for example `ci/`, with one project file and one file per
profile:

```
ci/project.cmake            settings shared by every profile
ci/profiles/default.cmake   may be empty: Clang, every test
ci/profiles/asan.cmake      cdash_use(asan)
ci/profiles/gcc.cmake       cdash_compiler(gcc)
```

Optionally set `set(CDASH_DEFAULT_PROFILE default)` in `project.cmake` so
callers can omit `-DCDASH_PROFILE`.

Then list the profiles you want in a workflow:

```yaml
jobs:
  nightly:
    runs-on: ubuntu-latest
    strategy:
      fail-fast: false
      matrix:
        profile: [default, asan, gcc]
    steps:
      - uses: actions/checkout@v4
      - run: sudo apt-get update && sudo apt-get install -y clang ninja-build
      - uses: BrandonOdiwuor/bitcoin-core-nightly/core@master # better: a tag
        with:
          config: ci
          profile: ${{ matrix.profile }}
          submit: "true"
          submit-url: ${{ vars.CTEST_SUBMIT_URL }}
```

`submit` defaults to `"true"` and fails fast if `submit-url` is empty, so a
missing repository variable never silently passes without submitting. Pass
`submit: "false"` for local or dry-run CI jobs. Additional optional action
inputs: `model` (defaults to `Nightly` on `schedule`, `Experimental`
otherwise), `build-name`, `jobs`, `continue-on-failure`, and `extra-args`
(newline-separated `-D...` arguments).

Or run one locally:

```sh
ctest -S core/cdash.cmake -V -DCDASH_CONFIG=ci -DCDASH_PROFILE=asan \
  -DCTEST_SOURCE_DIRECTORY="$PWD" -DCDASH_SUBMIT=OFF
```

Add `-DCDASH_DRY_RUN=ON` to print the resolved settings without building.
[`example/`](../example) is a complete small project.

## Add a profile

Create `profiles/<name>.cmake`. The file name is the profile name.

```cmake
cdash_extends(unit)                    # start from another profile
cdash_use(asan)                        # turn on a feature
cdash_compiler(gcc)                    # clang, gcc, clang-N, gcc-N, or toolchain
cdash_build_name(my-custom-name)       # profile default for CTEST_BUILD_NAME
cdash_configure(-DENABLE_WALLET=OFF)   # add CMake options; later ones win
cdash_tests(EXCLUDE_LABEL slow)        # arguments for ctest_test()
```

### CLI overrides

- `-DCTEST_BUILD_NAME=...` overrides `cdash_build_name()`.
- `-DCDASH_COMPILER=...` overrides `cdash_compiler()`.
- `-DCDASH_CONFIGURE_OPTIONS=...` and `-DCMAKE_C_COMPILER=...` /
  `-DCMAKE_CXX_COMPILER=...` are appended last so they win over profile defaults.
- `-DCDASH_TEST_ARGS=...` replaces profile `cdash_tests()` filter arguments.

### Toolchain mode

Profiles using a CMake toolchain file (such as cross-compilation) call
`cdash_compiler(toolchain)` so `core/` does not append host
`-DCMAKE_C_COMPILER` / `-DCMAKE_CXX_COMPILER` flags over the toolchain.

## Features and hooks

| Feature | Notes |
|---|---|
| `asan`, `ubsan`, `tsan` | `CDASH_UBSAN_CHECKS` chooses the UBSan checks |
| `valgrind` | |
| `coverage` | Clang only. Set `CDASH_COVERAGE_BINARIES` and `CDASH_COVERAGE_SOURCES`. |

To add one, create `features/<name>.cmake` here, or in your own config
directory if only your project needs it. A feature uses the same commands as a
profile, plus:

- `cdash_flags(<flags> LINK <flags>)` for compiler and linker flags
- `cdash_hook(BEFORE_CONFIGURE|BEFORE_BUILD|BEFORE_TEST|AFTER_TEST <function>)`
- `cdash_stage(<name> ok|failed|skipped DETAIL <text>)` to report a stage result
- `CDASH_SKIP_TEST=ON` + `CDASH_SKIP_TEST_REASON` to intentionally skip tests
  without triggering the zero-tests failure check
- `CDASH_TEST_DIR` (or `cdash_tests(BUILD <dir>)`) to run CTest in a custom
  directory, and `cdash_tests(TIMEOUT <sec>)` to set `CTEST_TEST_TIMEOUT`

If your project has its own options for sanitizers or extra flags, name them in
`project.cmake`; see [`projects/bitcoin/project.cmake`](../projects/bitcoin/project.cmake).

## `cdash-result.json`

Each run writes `<build-dir>/cdash-result.json` containing `profile`, `model`,
`build_name`, `category`, `exit_code`, `cdash_build_id`, `cdash_url`, and one
object per stage (`configure`, `build`, `test`, `coverage`, `submit`) with
`status` (`ok`, `failed`, or `skipped`) and `detail`. Exit codes: `0` success,
`10` configure, `11` build, `12` test (including zero matching tests), `14`
coverage, `20` custom feature stage, `22` submit.
