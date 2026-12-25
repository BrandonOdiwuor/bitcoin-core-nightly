# Bitcoin Core Nightly

[![cdash](https://github.com/BrandonOdiwuor/bitcoin-core-nightly/actions/workflows/cdash.yml/badge.svg?branch=master&event=schedule)](https://github.com/BrandonOdiwuor/bitcoin-core-nightly/actions/workflows/cdash.yml)

Nightly builds and tests of [Bitcoin Core](https://github.com/bitcoin/bitcoin), reported to CDash.

**[View the latest results on CDash →](https://my.cdash.org/index.php?project=core-ci)**

Each night, 16 profiles build Bitcoin Core and run its unit, functional and fuzz tests with:

- Clang and GCC
- AddressSanitizer, UndefinedBehaviorSanitizer, ThreadSanitizer and Valgrind
- LLVM source-based coverage
- cross-compiled ARM and Windows builds, tested under QEMU and Wine

Many of these jobs are too slow to run on every pull request (see the discussion in [bitcoin/bitcoin#33668](https://github.com/bitcoin/bitcoin/issues/33668)). Reporting to CDash makes it possible to compare runs: when a test started failing, whether it fails intermittently, and how coverage and build times change.

**Contents:** [Quick start](#quick-start) · [Profiles](#profiles) · [Reading the results](#reading-the-results) · [Running other profiles](#running-other-profiles) · [Submitting to CDash](#submitting-to-cdash) · [Options](#options) · [How it works](#how-it-works) · [Adding a profile](#adding-a-profile)

## Quick start

Run the default `unit` profile locally, without submitting anything. On Ubuntu 26.04:

```sh
sudo apt-get install --no-install-recommends \
  build-essential cmake ninja-build clang git pkg-config python3 \
  libevent-dev libboost-dev libsqlite3-dev libzmq3-dev capnproto libcapnp-dev

git clone https://github.com/bitcoin/bitcoin.git
git clone https://github.com/BrandonOdiwuor/bitcoin-core-nightly.git
cd bitcoin-core-nightly

export BITCOIN_SOURCE_DIR="$PWD/../bitcoin"
ctest -S core/cdash.cmake -V -DCDASH_CONFIG=projects/bitcoin -DCDASH_PROFILE=unit -DCDASH_SUBMIT=OFF
```

The last lines of the log give the outcome (`CDash result: ...`). The build is in `../bitcoin/build-unit`, with a summary in `cdash-result.json`. To see the settings without building anything, add `-DCDASH_DRY_RUN=ON`.

> [!NOTE]
> `CDASH_SUBMIT` defaults to `ON`. Without `-DCDASH_SUBMIT=OFF` or a submit URL, the driver submits to `http://127.0.0.1:8080`, and the run fails with a submission error if no CDash is listening there.

## Profiles

A profile is one combination of compiler, build options and test suite.

### Unit tests

| Profile | Compiler | What it checks |
|---|---|---|
| `unit` | Clang | Baseline, wallet enabled |
| `unit-nowallet` | Clang | Build without the wallet (`ENABLE_WALLET=OFF`) |
| `unit-gcc` | GCC | Baseline, wallet enabled |
| `unit-asan` | Clang | Memory errors and leaks (`SANITIZERS=address`) |
| `unit-ubsan` | Clang | Undefined behavior (`SANITIZERS=undefined,integer,float-divide-by-zero`) |
| `unit-tsan` | Clang | Data races and deadlocks (`SANITIZERS=thread`) |
| `unit-valgrind` | Clang | Memory errors and definite leaks, under Valgrind |
| `unit-coverage` | Clang | Coverage of the unit tests |

### Functional tests

| Profile | Compiler | What it checks |
|---|---|---|
| `functional` | Clang | Functional tests, except those labelled `extended` |
| `functional-asan` | Clang | The same tests with AddressSanitizer |
| `functional-ubsan` | Clang | The same tests with UndefinedBehaviorSanitizer |
| `functional-coverage` | Clang | Coverage of the functional tests |

> [!IMPORTANT]
> These profiles test a **different source tree** from the others. They depend on [bitcoin/bitcoin#35762](https://github.com/bitcoin/bitcoin/pull/35762), which registers each functional test with CTest and is not merged yet, so they check out that pull request instead of `master`. Compare the revision column on CDash before comparing them with other profiles.

### Fuzzing

| Profile | Compiler | What it checks |
|---|---|---|
| `fuzz-coverage` | Clang | Coverage from replaying the [qa-assets](https://github.com/bitcoin-core/qa-assets) corpus through every fuzz target. It does not search for new inputs. |

### Cross-compiled

These run the unit tests on an `x86_64` host, with dependencies built by Bitcoin Core's `depends` system.

| Profile | Target | Tests run under |
|---|---|---|
| `cross-aarch64` | `aarch64-linux-gnu` | QEMU user mode |
| `cross-arm` | `arm-linux-gnueabihf` | QEMU user mode |
| `cross-win64` | `x86_64-w64-mingw32ucrt` | Wine |

There is also a manual workflow, [`tysan-smoke.yml`](.github/workflows/tysan-smoke.yml), that builds `test_bitcoin` with TypeSanitizer and runs one test suite. It does not submit to CDash.

## Reading the results

On the [dashboard](https://my.cdash.org/index.php?project=core-ci), scheduled runs are in the **Nightly** group. Runs started by a push or by hand are in **Experimental**. Sanitizer and Valgrind defects from the unit profiles are under **Dynamic Analysis**, and coverage has its own section.

| Profile | Build name on CDash |
|---|---|
| Native | `linux-x86_64-<compiler>-<profile>-ninja`, for example `linux-x86_64-clang-unit-asan-ninja` |
| `cross-aarch64` | `linux-aarch64-gcc-cross-ninja` |
| `cross-arm` | `linux-arm-gcc-cross-ninja` |
| `cross-win64` | `linux-win64-gcc-cross-ninja` |

A test listed as **Not Run** was usually skipped because it doesn't apply to that build.

How far back you can look depends on how long the CDash server keeps builds.

### Schedule

The [workflow](.github/workflows/cdash.yml) is scheduled daily at 02:00 UTC, but GitHub often starts it hours later. It also runs on pushes to `master` that change `core/`, `projects/bitcoin/` or the workflow itself, and can be started by hand.

A push cancels an earlier push run that is still in progress, but never the nightly.

## Running other profiles

The commands below assume you are in `bitcoin-core-nightly` with `BITCOIN_SOURCE_DIR` exported, as in [Quick start](#quick-start). For the packages each profile needs, see its job in [`cdash.yml`](.github/workflows/cdash.yml).

| To use | You need CMake |
|---|---|
| The driver | 3.25 or newer |
| Build timing data on CDash | 4.0 or newer |
| Specific [exit codes](#exit-codes) | 4.1 or newer |
| Functional profiles | 4.4 or newer |

Each profile builds in `<bitcoin>/build-<profile>`, and later runs reuse that directory. Delete it for a clean build.

### Sanitizers and Valgrind

No extra setup beyond the packages:

```sh
ctest -S core/cdash.cmake -V -DCDASH_CONFIG=projects/bitcoin -DCDASH_PROFILE=unit-asan -DCDASH_SUBMIT=OFF
```

ThreadSanitizer and Valgrind runs are heavy, so CI limits them with `-DCDASH_JOBS=2` and `-DCDASH_JOBS=1`.

### Unit test coverage

```sh
ctest -S core/cdash.cmake -V -DCDASH_CONFIG=projects/bitcoin -DCDASH_PROFILE=unit-coverage -DCDASH_SUBMIT=OFF
```

Open `../bitcoin/build-unit-coverage/coverage_html/index.html` for the report.

### Functional tests

These need the pull request branch, the previous-release binaries, and the Python packages `pyzmq` and `pycapnp`:

```sh
git -C "$BITCOIN_SOURCE_DIR" fetch origin pull/35762/head:pr-35762
git -C "$BITCOIN_SOURCE_DIR" checkout pr-35762

export PREVIOUS_RELEASES_DIR="$BITCOIN_SOURCE_DIR/releases"
(cd "$BITCOIN_SOURCE_DIR" && python3 test/get_previous_releases.py -t "$PREVIOUS_RELEASES_DIR")

ctest -S core/cdash.cmake -V -DCDASH_CONFIG=projects/bitcoin -DCDASH_PROFILE=functional -DCDASH_SUBMIT=OFF
```

### Fuzz coverage

The corpus is several gigabytes:

```sh
git clone --depth=1 --filter=blob:none --sparse \
  https://github.com/bitcoin-core/qa-assets.git ../qa-assets
git -C ../qa-assets sparse-checkout set fuzz_corpora

ctest -S core/cdash.cmake -V -DCDASH_CONFIG=projects/bitcoin \
  -DCDASH_PROFILE=fuzz-coverage -DCDASH_SUBMIT=OFF \
  -DCDASH_FUZZ_CORPUS_DIR="$PWD/../qa-assets" \
  -DCDASH_FUZZ_TARGETS=ALL -DCDASH_FUZZ_MAX_INPUTS=0 -DCDASH_FUZZ_TIMEOUT=600
```

These are the CI settings. For a quick run, leave out the last line: that covers two targets with up to 200 inputs each. A target with no corpus uses a small generated one, which lowers its coverage.

### Cross-compiled

Build the dependencies first, then run the profile:

```sh
make -C "$BITCOIN_SOURCE_DIR/depends" HOST=aarch64-linux-gnu NO_QT=1 -j"$(nproc)"
ctest -S core/cdash.cmake -V -DCDASH_CONFIG=projects/bitcoin -DCDASH_PROFILE=cross-aarch64 -DCDASH_SUBMIT=OFF
```

Use the `HOST` from the [target column](#cross-compiled) for the other profiles.

- If no emulator is found, the build still runs and the tests are skipped.
- Under QEMU, `system_tests` is excluded when no `binfmt_misc` handler is registered.
- For `cross-win64`, use Debian 13 (Ubuntu 26.04 has no UCRT MinGW toolchain) and set `LANG=C.UTF-8`, or tests that use non-ASCII paths fail.

## Submitting to CDash

Pass the submit URL of a CDash project, including `?project=<name>`:

```sh
ctest -S core/cdash.cmake -V -DCDASH_CONFIG=projects/bitcoin -DCDASH_PROFILE=unit \
  -DCTEST_SUBMIT_URL='https://cdash.example.org/submit.php?project=my-project'
```

The URL must be passed with `-D`; the driver does not read it from the environment. Keep the default `Experimental` model for local runs, so they stay separate from the scheduled nightlies.

In GitHub Actions, the URL comes from the repository variable `CTEST_SUBMIT_URL`. Set that variable if you run the workflow in a fork.

<details>
<summary><strong>Running in Docker against a local CDash</strong></summary>

This assumes a CDash on port 8080 of the host with a project named `core`, and both repositories checked out in `~/bitcoin`:

```yaml
services:
  cdash-runner:
    image: ubuntu:26.04 # debian:trixie for cross-win64
    command: sleep infinity
    working_dir: /work/bitcoin-core-nightly
    volumes:
      - ${HOME}/bitcoin:/work
    extra_hosts:
      - host.docker.internal:host-gateway
    environment:
      BITCOIN_SOURCE_DIR: /work/bitcoin
```

Start it with `docker compose up -d`, open a shell with `docker compose exec cdash-runner bash`, and install the packages for your profile. Then:

```sh
# The mounted checkout belongs to another user, which git rejects by default.
git config --global --add safe.directory '*'

ctest -S core/cdash.cmake -V -DCDASH_CONFIG=projects/bitcoin -DCDASH_PROFILE=unit \
  -DCTEST_SUBMIT_URL='http://host.docker.internal:8080/submit.php?project=core'
```

</details>

## Options

Pass options to `ctest -S` with `-D`. Those marked † can also be set as environment variables. The Bitcoin Core tree is set with the environment variable `BITCOIN_SOURCE_DIR` or with `-DCTEST_SOURCE_DIRECTORY`.

| Option | Default | Description |
|---|---|---|
| `CDASH_CONFIG` | none, required | Directory with the project settings and profiles: `projects/bitcoin` |
| `CDASH_PROFILE` | `unit` | [Profile](#profiles) to run |
| `CDASH_SUBMIT` | `ON` | Submit results to CDash |
| `CTEST_SUBMIT_URL` | `http://127.0.0.1:8080/submit.php?project=core` | Where to submit |
| `CDASH_MODEL` | `Experimental` | `Experimental` or `Nightly` |
| `CTEST_BUILD_NAME` | set by the profile | [Build name](#reading-the-results) on CDash |
| `CDASH_JOBS` † | number of processors | Parallel build and test jobs |
| `CDASH_COMPILER` | set by the profile | `clang` or `gcc`, optionally with a version, such as `clang-21` |
| `CDASH_CONFIGURE_OPTIONS` | none | Extra CMake options, separated by semicolons. They override the profile's. |
| `CDASH_DRY_RUN` | `OFF` | Print the settings and stop |
| `CDASH_CONTINUE_ON_FAILURE` | `OFF` | Run the tests even if the build failed, for debugging |
| `CDASH_INSTRUMENTATION` | `ON` | Send build timing data (CMake 4.0 or newer) |

<details>
<summary><strong>Coverage, fuzzing and cross-compiling options</strong></summary>

| Option | Default | Description |
|---|---|---|
| `CDASH_COVERAGE_SUBMIT` | `ON` | Convert and submit coverage. `OFF` only writes the local reports. |
| `CDASH_FUZZ_TARGETS` | `tx_pool;script` | Targets separated by commas or semicolons, or `ALL` |
| `CDASH_FUZZ_EXCLUDE_TARGETS` | none | Targets to leave out |
| `CDASH_FUZZ_CORPUS_DIR` † | none | A qa-assets checkout, or its `fuzz_corpora` directory |
| `CDASH_FUZZ_MAX_INPUTS` | `200` | Maximum inputs per target. `0` means no limit. |
| `CDASH_FUZZ_TIMEOUT` | `900`, or `120` with more than 16 targets | Seconds allowed per target |
| `CDASH_FUZZ_PER_TARGET_REPORT` | `ON`, or `OFF` with more than 16 targets | Also report coverage for each target |
| `CDASH_CROSS_TOOLCHAIN` † | `<bitcoin>/depends/<host>/toolchain.cmake` | CMake toolchain file |
| `CDASH_CROSS_EMULATOR` | detected | QEMU or Wine executable |
| `CDASH_CROSS_TEST` | `ON` | `OFF` builds without running the tests |

</details>

## How it works

The code has two parts:

- **[`core/`](core)** builds, tests and submits any CMake project. Nothing in it is specific to Bitcoin Core, so other projects can use it too: see [its README](core/README.md).
- **[`projects/bitcoin/`](projects/bitcoin)** holds the Bitcoin Core settings, with one file per profile.

Every profile runs the same script, [`core/cdash.cmake`](core/cdash.cmake):

1. **Update:** record the Bitcoin Core revision being tested.
2. **Configure:** run CMake with the profile's options. If this fails, the remaining stages are skipped.
3. **Build:** build with Ninja. If this fails, the tests are skipped.
4. **Test:** run the tests, under a memory checker or with profiling where the profile calls for it.
5. **Coverage:** for coverage profiles, merge the raw profile data, write HTML, LCOV and text reports, and convert the LCOV to Cobertura XML, which CTest can submit.

Each stage is submitted as it finishes, including one that failed, so CDash shows how far a run got.

| Path | Purpose |
|---|---|
| [`core/cdash.cmake`](core/cdash.cmake) | Runs the stages above |
| [`core/features/`](core/features) | Sanitizers, Valgrind and coverage |
| [`core/action.yml`](core/action.yml) | GitHub action that runs one profile |
| [`projects/bitcoin/project.cmake`](projects/bitcoin/project.cmake) | Settings shared by every profile |
| [`projects/bitcoin/profiles/`](projects/bitcoin/profiles) | One file per profile |
| [`projects/bitcoin/features/`](projects/bitcoin/features) | Cross-compiling and fuzz coverage |
| [`example/`](example), [`tests/`](tests) | A small project, and the tests that use it |
| [`.github/workflows/cdash.yml`](.github/workflows/cdash.yml) | The nightly workflow |

### Exit codes

| Code | Meaning |
|---|---|
| 0 | Success |
| 10 | Configure failed |
| 11 | Build failed |
| 12 | Tests failed, no tests ran, or a memory checker found defects |
| 14 | Coverage processing failed |
| 20 | A stage added by a feature failed |
| 22 | Submission failed, or CDash returned no build ID (for example, because the project doesn't exist) |

The first failed stage sets the code, so a test failure is never hidden by a submission failure. Before CMake 4.1, every failure exits with 255.

The same information is in `build-<profile>/cdash-result.json`. On GitHub Actions, it also appears as error annotations and in the job summary.

## Adding a profile

1. Create `projects/bitcoin/profiles/<name>.cmake`. The file name is the profile name. For example, unit tests with GCC and AddressSanitizer:

   ```cmake
   cdash_extends(unit)
   cdash_compiler(gcc)
   cdash_use(asan)
   ```

   The [core README](core/README.md#add-a-profile) lists the other commands.
2. Check the settings with `-DCDASH_DRY_RUN=ON`, then run it with `-DCDASH_SUBMIT=OFF`.
3. Add the name to a matrix in [`cdash.yml`](.github/workflows/cdash.yml), or add a job if it needs its own setup steps.
4. Add a line for it to [`tests/bitcoin_profiles.sh`](tests/bitcoin_profiles.sh), and run that script.
5. Add it to [Profiles](#profiles).

To stop running a profile, remove it from `cdash.yml`.

## Related projects

- [Bitcoin Core's own CDash dashboard](https://cdash.fish.foo/index.php?project=bitcoin-core), which receives results from the project's CI.