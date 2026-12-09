# The in-process C backend (JIT mode)

<details>
<summary>Table of contents</summary>

- [What it is](#what-it-is)
- [How it is built](#how-it-is-built)
- [Testing](#testing)
- [Threads](#threads)
- [Follow-up work](#follow-up-work)

</details>

This note describes how the TinyCC backend works and its remaining
limitations.

## What it is

The compiler's normal output is C, written to a file for another compiler to
build. The compiler also embeds TinyCC. Without `-o`, it compiles that same C
into its own process and calls the program's `main` there. No file is written
and no C toolchain has to be installed.

    goose 01_tour.goose            # compiled and run in one process
    goose -o tour.c 01_tour.goose  # the C file, as before
    goose --jit prog.goose         # the same, asked for explicitly

A program whose only C is a shared library bound by name (an
`extern "SDL2" { ... }` block, spec §7.10) needs no toolchain either: the
runtime opens the library when the program starts, under this backend as in
a built program. Only a package or program with C of its own to compile
needs one.

Both backends use the same generated functions. JIT and default `-o` output
declare most of the runtime extern, keeping the inline helpers in the
generated unit. AOT links the runtime object produced by `--emit-runtime`
(`docs/implementation.md` §7); JIT binds those functions to the runtime built
into Goose. `--standalone` still writes the whole runtime into an AOT unit.
`-D` writes a define into the generated C source. `--` passes the remaining
arguments to the program.

The program shares the process: its exit status becomes the compiler's, its
output goes to the same streams, and the compiler's own progress lines move
to stderr so that stdout carries only the program's output. It does not
share the compiler's stack: the compile runs on a thread of its own with a
64 MB stack, and so does TinyCC's compile of the C, whose parser recurses as
deep as the C nests; the program runs on the main thread. On Windows and
macOS the compiler is linked to
reserve 64 MB for the main thread's stack, as much as the compile gets,
whereas an executable built from the same C starts with 1 MB on Windows and
8 MB on macOS. On Linux both raise the soft RLIMIT_STACK to that same
64 MB at process start, when the hard limit allows it and the limit is not
already higher.

## How it is built

TinyCC's sources are vendored under `third_party/tinycc`, whose `README.md`
records the upstream commit; every build of the compiler includes them.
TinyCC has a configure script and a makefile, and CMake can use neither of
them on all three platforms, so `cmake/libtcc.cmake` produces what they would
have produced:

* a `config.h` with the version and paths within the bundled directory;
* the library itself, as the single translation unit TinyCC's `ONE_SOURCE`
  build uses;
* the `tcc` driver, which is used here only to build the next item, because
  parts of the support library are written in TinyCC assembly, which only
  TinyCC can assemble;
* `libtcc1.a`, the compiler support routines every TinyCC-compiled program
  links against, built by that driver from TinyCC's own per-target object
  list, leaving out the pieces that only a standalone executable or DLL
  needs.

These, TinyCC's runtime headers and, on Windows, its import definitions are
staged into one directory. Packagers can set `GOOSE_TCC_LIB_PATH` in CMake
to their installation directory. `GOOSE_TCCLIB` overrides it at run time,
and a `tcclib` directory beside the compiler binary takes precedence over
the configured path. Ordinary JIT programs use only the bundled `tccdefs.h` and
`libtcc1.a`; their small C declaration surface is embedded. Explicitly
included C can use the additional staged headers.

`RunJit` disables default include and library paths, registers the host
runtime's symbols, explicitly loads the bundled support archive, relocates
the generated unit, and calls its entry point through the hosted runtime.
System headers, SDKs, and the platform's dynamic-loading interfaces are
resolved when Goose itself is built. Runtime startup supplies the program's
arguments and resource root; teardown releases its regions and restores the
host's fault handlers.

## Testing

`test/run_tests.py` and `samples/run_samples.py` run every program a second
time, through this backend, and compare its output against the same expected
output. The benchmark harness also measures every Goose row through this
backend and reports those results in a table of their own. See
`docs/testing.md`.

TinyCC provides a third C implementation for testing the generated code. It can
expose accidental dependencies on another compiler or C library. The first run
found two runtime bugs. The wall clock used C11's `timespec_get`, which
TinyCC's Windows C library does not have and which glibc hides from a
compiler that announces C99. And floats printed as `1e+016` under the older
Microsoft C runtime that TinyCC links against, whereas C99 asks for two
exponent digits. Both bugs made a Goose value's text representation depend on
the backend, contrary to the language's requirements.

## Threads

Sunbit uses the native runtime already linked into `bit` for in-process
workers. The CLI runs the same §11.2 program with
`bit run` and `bit build`, including contained aborts, worker-local globals
and process exit with workers still alive.

1. Expose the generated code's stack block, stack count, globals pointer and
   export-entry state through one host function returning native thread-local
   storage. Keep fault handling, alternate stacks and the executor's TLS in
   their existing native implementations. Leave the single-thread code path
   and the AOT TLS representation intact.
2. Store a threaded JIT program's typed long-distance return channels in the
   current globals instance. Initialize workers with zeroed channels and copy
   only the language globals selected by the existing spawn analysis.
3. On normal completion with joined workers, release queues, stack storage
   and runtime thread records before unloading the generated code. An explicit
   process exit, an uncontained abort in a threaded program, or a main return
   with live workers ends the CLI process with the guest's status. Both JIT
   and native executables flush stdout and stderr on exit with live workers.
   A worker blocked in `read_line` can hold the stdin lock indefinitely. A
   global stdio flush can acquire that lock, as in [glibc 2.39](https://github.com/bminor/glibc/blob/glibc-2.39/libio/genops.c#L680-L710).
   Native libraries using other buffered streams should flush them before
   ending a process that still has workers.
   With `--diagnostics json`, the driver prepares its diagnostic array before
   starting workers. The thread ending the process writes that array once
   after the guest output. When the run returns, the driver writes it as usual.
4. Compare both optimization levels against native execution. Exercise real
   queues, snapshots, nested workers, contained failures, fatal worker exits,
   a worker left blocked at main return, and a project with no external C
   compiler available.

The vendored [TinyCC 0fb54300 loader](https://github.com/TinyCC/tinycc/blob/0fb54300b56512754221d80adda85ddb9815bceb/tccrun.c#L388-L389)
rejects nonempty TLS sections in memory. [LLVM compiler-rt 20.1.8](https://github.com/llvm/llvm-project/blob/llvmorg-20.1.8/compiler-rt/lib/builtins/emutls.c)
implements per-thread access behind an ordinary function call for arbitrary
variables. Sunbit controls the generated fields and their lifetimes, so one
fixed host context and the existing globals block suffice. No general TLS
loader or new dependency is required.

To exercise this path, run `bit run samples/23_mandelbrot_threads.goose`.
The sample compares its parallel result with a serial render. The
[return-channel regression](../../test/threads/thread_return_channels.goose)
forces two workers to overlap while returning from the same function, and
the [main-exit regression](../../test/threads/thread_main_leaves_worker.goose)
leaves one worker waiting on an empty queue. The [project CLI test](../../test/project_test_cli.py)
runs the same thread program through `bit test --jit` with an empty tool
search path and a missing C compiler. The [baseline suite](../testing.md)
also races the main thread and eight workers calling `exit(7)`.

On 2026-12-08, nine thread fixtures were compared with their native builds
at `-O0` and `-O2` on Windows x64 (MSVC), Linux x64 (Ubuntu under WSL),
macOS arm64, and macOS x64 (Rosetta, with both binaries verified as x86_64).
All 18 comparisons per target agreed on output and exit status. Debug runs
also checked a worker's fatal diagnostic and a successful nonlocal return.
The pure Sunbit JIT runs used an unavailable `GOOSE_CC` and an empty tool
search path. On each target the project CLI checks passed, and all 20 JIT
and 20 native concurrent exits returned 7. The full macOS arm64 baseline
passed 6,856 checks in 19 groups, including 1,173 TinyCC runs. The
threaded Mandelbrot and worker-snapshot samples both ran in JIT mode.

## Follow-up work

Remaining limitations and possible improvements, roughly ordered by their
impact on the project.

### Included C

The hosted runtime calls the relocated entry point directly. Included C
constructor/destructor and `atexit` hooks still need integration with this
entry/exit path. Its staged standard-header aliases expose only the C
declarations used by Goose, so arbitrary C depending on additional libc
functions or SDK headers needs an explicit interface.

### Native math

The embedded JIT binds math functions from the host C runtime, including
`log2` on Windows. `test/stdlib/stdlib_math.goose` allows small rounding
differences in transcendental results across platforms and runs on both
native and JIT backends without a `no-jit` marker.

### The sanitizer profile

On Linux, `SUNBIT_SANITIZE_HOST` builds both the C++ driver and
`src/jit_runtime.c` with ASan and UBSan. TinyCC still emits uninstrumented
machine code. Its calls into the hosted runtime exercise instrumented C and
the sanitizer's allocator. Checks on individual loads and stores in guest
code require the existing native sanitizer profile.

The [host test](../../test/jit_host_sanitize.py) uses a test-only `atexit`
callback to distinguish a normal return after all joins from immediate exit
with a live worker, even when both return status zero. LeakSanitizer can check
unreachable allocations at normal exit. The threaded `_Exit` path skips exit
handlers, so its tests cover output, status and bounded termination. They
make no claim about leak detection at that boundary. See the [Linux build
commands](../testing.md#checking-threaded-jit-host-cleanup) and
[SUNB-6](https://multica.ai/sunbit/issues/01a25588-be76-7555-903f-08e19d4aeb60).

The checks follow [LLVM 18.1.8's Linux leak checker](https://github.com/llvm/llvm-project/blob/llvmorg-18.1.8/compiler-rt/lib/lsan/lsan_common_linux.cpp)
and the [vendored TinyCC loader](https://github.com/TinyCC/tinycc/blob/0fb54300b56512754221d80adda85ddb9815bceb/tccrun.c).
Only the host target needs extra compiler flags. The test adds no dependency to a shipped toolchain.

On Ubuntu 22.04 x86-64 (WSL), Clang 18.1.8 passed three consecutive host
runs. Two joined workers returned 22 and 14. Of 300 contained workers, 200
returned and 100 reported an abort. Four producers delivered 800 messages
with a sum of 79,600 and left four more queued at shutdown. The corresponding
native executables produced the same output and exit codes. In a separate
run the complete native sanitizer profile passed with its normal no-GPU skips.

### Backtraces and bounds checking

`config.h` turns off TinyCC's bounds checking, because the support objects
behind it need the full Windows SDK headers, which TinyCC does not ship. A
crash inside generated code therefore takes the compiler process down with
no symbolic stack, except under `goose run -g`. There `config.h` turns
TinyCC's backtraces on, and `src/jit.h` asks for a line table (`-bt64
-g1dwarf`), which the C's `#line` directives make a table of Goose lines. A
crash reaches TinyCC's signal handler, or on Windows its vectored exception
handler (behind the runtime's own, which passes on the faults that are not
its data stacks'), which walks the frame pointers and hands each frame to
`JitFrame`; an abort walks the same way from the runtime (`gs_jit_trace`).
On Windows, where MSVC keeps no frame pointers, the abort's walk starts in
the program's innermost frame instead, to which the runtime's frames are
unwound by their unwind data (`RtlVirtualUnwind`). Both print the frames
with a `.goose` line, innermost first:

```
goose runtime error: index 3 out of bounds (length 3) (deep.goose:5)
  at leaf (deep.goose:5)
  at middle (deep.goose:9)
  at outer (deep.goose:16)
  at main (deep.goose:23)
```

A crash exits 255 (TinyCC's `rt_exit`) where it would have died by the
signal, or on Windows with the exception's status, and TinyCC's handlers
stay installed in the compiler after the run. On Windows only the system's
error statuses are taken for a crash: an exception raised to be handled,
such as a C++ throw in a package's library, goes on to its handler. A
native stack overflow is still the runtime's: its message, status 1 and no
frames. The walk stops after 64 frames (`-bt64`), so a deep recursion shows
its innermost 64. A fault inside a leaf C function of the host's, such as
`memcpy`, loses the innermost Goose frame: its return address is in a
register, not in a frame record. On Windows, where the host's C keeps no
frame pointers, a fault in any of it can lose the frames after it.

### Compilation is not cached

Every JIT run recompiles the generated program and inline runtime helpers.
The rest of the runtime is already compiled into Goose. TinyCC has no
serialized form for an in-memory result, so caching would require
substantial work.
