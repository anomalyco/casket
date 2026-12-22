# Casket

Run one cooperative build in a fresh native workspace. Casket is a Blood library and one executable for Linux, macOS and Windows x64. No daemon, image, Docker or Bubblewrap. This is a prototype for isolating build dependencies, not a security boundary for hostile programs.

## Build

For native Windows builds, requirements and tests see [Windows](WINDOWS.md). The instructions below build on a POSIX host.

Use Blood 0.0.18 with its bundled `std-store` beside the executable and Clang 16+.
With `blood` on PATH, run `make test`. Otherwise pass
`make test BLOOD=/absolute/path/to/blood`. Unset `BLOOD_STD_STORE` if it
points at an older compiler's store.

The tests need Python 3 and a C compiler (including static libc on Linux). All launcher code is Blood. `make mac-ir` emits arm64 Darwin LLVM shards; link on a Mac with `clang -Wno-override-module build/mac-ir/*.ll -o build/casket`.

## Run

```sh
build/casket run action.json "$PWD/result"
```

Use an absent destination with an existing parent outside the input trees. On success, `result/` contains all named output directories. Casket stages on the same filesystem and uses a no-replace rename. Programs inherit stdout and stderr, have null stdin and get only the specified environment. Tool exit codes pass through. Runner errors print a diagnostic and exit 125, cancellation exits 130, signals map to 128 + signal. Use the library to distinguish a tool exiting 125 from a setup failure.

Example `action.json` (static Linux generator; substitute your own absolute paths):

```json
{
  "roots": [
    {"name":"generator", "kind":"read", "source":"/absolute/path/to/generator"},
    {"name":"src", "kind":"read", "source":"/absolute/path/to/source"},
    {"name":"work", "kind":"copy", "source":"src"},
    {"name":"tmp", "kind":"empty"},
    {"name":"home", "kind":"empty"},
    {"name":"out", "kind":"output"},
    {"name":"dev", "kind":"output"}
  ],
  "cwd": {"root":"work"},
  "argv": [
    {"root":"generator"},
    {"text":"schema with spaces.idl"},
    {"text":"--header=", "root":"dev", "suffix":"api.h"},
    {"root":"out", "suffix":"api.c"}
  ],
  "env": [
    {"name":"TMPDIR", "value":{"root":"tmp"}},
    {"name":"HOME", "value":{"root":"home"}},
    {"name":"out", "value":{"root":"out"}}
  ],
  "network":"off"
}
```

- `read`: an existing immutable directory or file. The caller must keep it stable and available through completion. A live checkout is not a snapshot.
- `copy`: a private writable directory copied from a named `read` tree. Files and directories become owner-writable, executable intent is preserved, modification times are set to the Unix epoch and on POSIX symlinks retain their text. Windows rejects reparse points. Contents are copied, not hardlinked.
- `empty`: disposable writable directory.
- `output`: writable directory retained as `result/<name>` only on success. Output environment variables are explicit.
- `text` is a literal. With a `root`, append its resolved location and optionally `/suffix` to `text`, all in a single argument. No shell, PATH search or interpolation. `argv[0]` and `cwd` must be rooted, with no prefix. Provide a pinned shell and utilities like any other inputs.
- On Linux, roots appear at `/casket/<name>` or the optional absolute `at` path. Declare ELF interpreters, shared libraries, headers, interpreters in shebangs and supporting tools. On Darwin read roots keep their canonical host paths; writable roots use unique private paths. Requests for exact writable paths on Darwin are rejected. Avoid embedding transient paths in results.
- Windows uses a per-run AppContainer, private staged copies, and a kill-on-close Job Object. Use absolute drive paths and omit `at`. See [native paths and compatibility](WINDOWS.md#same-action-native-paths).
- `network` is `"off"` (the default) or `"host"`. `off` gives the workload a private network namespace with no interfaces up, so not even the host's loopback is reachable. `host` keeps the host's network namespace on Linux, and on Darwin allows sockets and the system name resolver (mDNSResponder, `/etc/hosts`, resolver and trust configuration). It is for fetch steps that download pinned dependencies; the filesystem view is unchanged, so provide resolver files such as `/etc/resolv.conf` and a CA bundle as `read` roots. Windows supports only `off`. There is no fallback to a host process when setup fails.

## Library

The [CLI](cli/main.blood) is a separate Blood package exercising the public API. Give the direct dependency `allow_ffi: true` and opt the executable into FFI. Pass the absolute path of the built Casket executable to `casket.run(executable, action, destination, cancel)`; the library uses that executable as its single-use helper. No special entry-point dispatch is needed in your application. Use `Cancel.Never` or `Cancel.Readable { fd }` (readability or closure requests cancellation). On POSIX `Cancel.PendingSignals` is for a CLI that has already blocked HUP, INT and TERM. Windows uses its native console watcher. The caller owns the signal policy.

In an application entry point, provide `casket.Native`, `casket.CopySys`, `casket.DarwinSys`, `std.sys.ProcSys`, `std.sys.SystemProcess`, `std.sys.Signals.Live`, `std.sys.SystemFs`, `std.sys.SystemStdio` and `std.mem.Arena`. Include `std.sys.Signals` in the `needs` of functions calling `casket.run` on every platform. The application can construct the same action directly instead of parsing a file:

```blood
let action: casket.Action = casket.Action {
    roots: [casket.read("tool", tool), casket.empty("work"), casket.output("out")],
    cwd: casket.path("work", "", ""),
    argv: [casket.path("tool", "", ""), casket.literal("literal arg")],
    env: [casket.Variable { name: "out", value: casket.path("out", "", "") }],
}
let outcome = casket.run(binary, action, destination, casket.Cancel.Never)?
```

`Outcome.Exited { code: 0 }` transfers the entire destination. `Exited` with another code, `Signaled` and `Cancelled` do not. `Unsettled` preserves private staging for inspection when cleanup could not be confirmed. Setup errors travel separately from target status. Attempt paths may also remain if the client itself is killed. Do not release a store pin on uncertain cleanup until the attempt has been reconciled.

## Host contract

Linux needs unprivileged user, mount, network, UTS, IPC and PID namespaces, permission to mount procfs/tmpfs, and a recent glibc. A private root includes minimal devices and procfs. The workload runs beneath a dedicated PID 1. macOS uses Apple's private sandbox profile API, including the system's dyld rules; support is OS-version dependent. System runtime paths remain visible. Child lifetime on macOS is cooperative: builds must join their workers and not detach services. A process that leaves the group may outlive the run.

No package store, dependency resolution, cache policy, CPU/time virtualization or guarantee of reproducible bytes. Input retention, SDK selection and shipping a valid runtime closure belong to the caller.

## Apple Command Line Tools on macOS

Opt in with ordinary `read` roots. This fragment runs a shell in a writable
build directory with the standalone Apple Command Line Tools (CLT), offline:

```json
{
  "roots": [
    {"name":"clt","kind":"read","source":"/Library/Developer/CommandLineTools"},
    {"name":"shell","kind":"read","source":"/bin/sh"},
    {"name":"bash","kind":"read","source":"/bin/bash"},
    {"name":"build","kind":"empty"},
    {"name":"home","kind":"empty"},
    {"name":"tmp","kind":"empty"}
  ],
  "cwd":{"root":"build"},
  "argv":[{"root":"shell"},{"text":"-c"},{"text":"clang --version && python3 -V"}],
  "env":[
    {"name":"PATH","value":{"root":"clt","suffix":"usr/bin"}},
    {"name":"SDKROOT","value":{"root":"clt","suffix":"SDKs/MacOSX.sdk"}},
    {"name":"DEVELOPER_DIR","value":{"root":"clt"}},
    {"name":"HOME","value":{"root":"home"}},
    {"name":"TMPDIR","value":{"root":"tmp"}}
  ],
  "network":"off"
}
```

Use the whole CLT tree for its SDK, libraries and Python framework. Put
`/Library/Developer/CommandLineTools/usr/bin` first on `PATH`, followed by
your declared utility directories. For example, use `{"text":"/Library/Developer/CommandLineTools/usr/bin:","root":"tools","suffix":"bin"}`
for a separate `tools` input. This avoids the `/usr/bin` developer shims,
`xcrun` and Xcode.app. Make recipes use `/bin/sh`, which on the tested Mac
executes `/bin/bash`; grant both. Use a `copy` root instead of `empty` for
an existing source tree. Include the CLT and SDK versions in build cache keys.
See `tests/toolchain.py` for a complete offline compile, link and run.

## Compiler smoke test

`python3 tests/toolchain.py "$PWD/build/casket"` builds a library and consumer, removes the build views, relocates the runtime and executes it without the compiler. On macOS this explicitly grants Command Line Tools. On Linux set `CASKET_GCC` to the absolute store path of an existing Nix GCC wrapper; the fixture enumerates its closure with `nix-store` outside Casket.
On Linux x86-64 with a static Go SDK, `python3 tests/cross.py "$PWD/build/casket"` runs a native generator and checks the ELF architecture of an ARM64 cross build. Set `GOROOT` if your SDK is not at `/usr/lib/go`.

## Releases

See [Releasing Casket](RELEASING.md) for the build, signing, npm, AUR and Homebrew workflow.
