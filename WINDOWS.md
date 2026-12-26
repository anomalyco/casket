# Native Windows x64 builds

Casket runs a Windows `.exe` directly, without WSL, a daemon, admin rights or Developer Mode. This backend is for cooperative offline builds. It is not a VM, a POSIX filesystem emulator or a hostile-code boundary. It needs a normal user profile, working Windows AppContainer isolation and local fixed volumes with persistent ACLs. The tested system is Windows Server 2025 Desktop Experience, x64 build 26100.32230, NTFS, standard user.

## Build and test

From an x64 Visual Studio developer PowerShell with Blood 0.0.23 (and its bundled standard store), Windows SDK, MSVC CRT, LLVM `clang`, `clang-cl` and `lld-link`:

```powershell
.\scripts\build-windows.ps1 -Test
```

Alternatively run `make windows-ir` where Blood is installed and pass the resulting directory to `.\scripts\build-windows.ps1 -IrDirectory .\build\windows-ir -Test`. No compiler is needed on the machine that runs the finished application. The test fixture is C; the runner and Win32 bindings are Blood.

On a Linux development machine with LLVM and an existing [xwin](https://github.com/Jake-Shadle/xwin) x64 SDK/CRT splat:

```sh
XWIN=/path/to/xwin make windows-test-bin
# make windows builds just build/casket.exe
```

`XWIN` defaults to `~/.cache/cargo-xwin/xwin`. Both link scripts use the static CRT. Copy `build/casket.exe`, `build/fixture.exe` and `tests/windows.ps1` to Windows and run from a console:

```powershell
.\tests\windows.ps1 -Casket .\build\casket.exe -Fixture .\build\fixture.exe
```

The test exercises literal arguments, Unicode, clean environment, copied source, access denials, TCP/UDP, invalid roots, junctions, output races, Ctrl-Break, worker cleanup after success and failure, and forced owner death. Use a disposable test account for the forced-death case: killing the parent intentionally prevents running its normal profile and scratch cleanup.

For a real build with an already extracted LLVM toolchain:

```powershell
.\tests\windows-toolchain.ps1 -Casket .\build\casket.exe -Toolchain C:\tools\llvm\bin
```

The native smoke test was run with `-Compiler clang-23.exe -Linker ld.lld.exe` from llvm-mingw 20261215 (x64 UCRT). The directory needs the DLLs for both programs. It builds a freestanding C object, links it in a second action and runs the relocated binary **without any compiler input** in a third action, checking exit 42.

## Same action, native paths

```powershell
.\build\casket.exe run .\action.json "$PWD\result"
```

Example `action.json` using an installed LLVM directory and a source directory containing `simple.c`:

```json
{
  "roots": [
    {"name":"cc","kind":"read","source":"C:/tools/llvm/bin"},
    {"name":"src","kind":"read","source":"C:/project/src"},
    {"name":"work","kind":"copy","source":"src"},
    {"name":"tmp","kind":"empty"},
    {"name":"out","kind":"output"}
  ],
  "argv": [
    {"root":"cc","suffix":"clang.exe"},
    {"text":"--target=x86_64-pc-windows-msvc"},
    {"text":"-ffreestanding"}, {"text":"-c"}, {"text":"simple.c"},
    {"text":"-o"}, {"root":"out","suffix":"simple.obj"}
  ],
  "cwd":{"root":"work"},
  "env":[
    {"name":"TEMP","value":{"root":"tmp"}},
    {"name":"TMP","value":{"root":"tmp"}}
  ],
  "network":"off"
}
```

- Use UTF-8 JSON without BOM. Input and destination paths are absolute drive paths. Use a **directory** input for an executable with sibling DLLs or data. A single-file input supplies only that file. Use rooted references in arguments and environment values: a literal host path is not remapped.
- Exact `at` placements, UNC, device paths, alternate stream names, DOS device names, trailing spaces/dots, traversal, junctions and symlinks are rejected. Windows name comparisons are case insensitive. There is no host executable search or script interpreter selection. Use a native executable and Microsoft-style command line quoting. Invalid/missing executables fail setup.
- A unique LPAC (Less Privileged AppContainer) SID is granted read/execute on staged inputs and modify access on private writable roots. Original input ACLs are never changed. Windows can still expose system runtime files and registry data. `registryRead` is the only requested capability; there are no network capabilities. This relies on Windows' network isolation policy. It does not mediate arbitrary IPC or prove every possible protocol is isolated.
- Windows rewrites `LOCALAPPDATA`, `TEMP` and `TMP` when entering an AppContainer. The helper enters first and starts the actual tool inside it with a fresh, explicit Unicode environment and a standard-handle allowlist. Tools needing `SystemRoot`, temporary directories or user profile paths must declare them.
- Casket prefers a short private staging directory on the output drive. This lets `GetLongPathNameW` inspect executable ancestors without granting access to host directories. If volume-root creation is denied it uses a private sibling of the destination with the same isolation. Some tools, notably LLVM, may fail there. Use short paths: not all Windows tools support long paths.
- The helper is created suspended in a non-inheritable kill-on-close Job Object. On completion or cancellation, Casket terminates remaining members and checks that the job is empty. Only success copies the output set into a fresh sibling tree and does a no-replace `MoveFileW`. This keeps package-specific ACLs and low integrity labels out of accepted files. `Unsettled` means no handoff. Forced parent death kills the job but may leave a `casket-<nonce>` directory and `Casket.Build.<nonce>` profile.
- Windows stages real copies, not mounts. File entries are copied independently; `copy` trees receive epoch modification times. Read inputs are not a live view. Input staging and output collection scale with the size of the trees.
- Windows can deny reopening `NUL` from an AppContainer even though inherited null stdin works. In the tested VM the stock Go 1.26.12 driver failed to start its compiler (`open NUL: Access is denied`). TinyCC 0.9.27 also failed to launch (Win32 623). Casket does not change system device permissions or retry unisolated.

## Thorn integration

1. Update the Casket revision staged by Thorn's `build.sh` or the Windows build equivalent. Include **all** `lib/*.blood` and the package manifest. Link the Windows import libraries in `scripts/build-windows.ps1`, in particular `advapi32`, `userenv` and `bcrypt`. `casket.run` and the `--casket-helper` dispatch keep their existing signatures. The helper is copied, so the embedding executable must be runnable standalone with system DLLs; alternatively pass a standalone `casket.exe` to `run`.
2. In `src/runner.blood`, select a Windows execution platform, leave `at` empty, and use `.exe` tool references. Pass `TEMP`, `TMP`, `HOME`/`USERPROFILE`, and any other required variables explicitly. A literal `PATH` built from host store addresses will not point at the staged tools. Start with direct argv, not Bash recipes, POSIX sysroots or bat/cmd files.
3. Remove POSIX signal masking around the Windows call. `Cancel.PendingSignals` uses Blood's Windows console watcher. Keep host process launching, logs, scheduling, locks and randomness separate from POSIX-only calls such as `fork`, `arc4random` and `chmod`. `Cancel.Readable` expects a Blood Windows pipe descriptor, not a raw HANDLE.
4. Bind inputs as immutable trees, ingest the returned `output_<slot>` directories together, and give this backend its own store policy identity. The Windows host, archive/bootstrap code, package catalog and native dependency ports are independent of Casket. Running Casket successfully is not an end-to-end Thorn build.
