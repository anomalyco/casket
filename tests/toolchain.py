"""Compile a shared library, build its consumer and run in a fresh view.

On Darwin explicitly grant a Command Line Tools installation. On Linux point
CASKET_GCC at an already installed Nix gcc-wrapper store path. The harness
asks nix-store to enumerate paths; Casket has no Nix integration.
"""
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile


def path(root, suffix="", text=""):
    return {"root": root, "suffix": suffix, "text": text}


def read(name, source, at=""):
    return {"name": name, "kind": "read", "source": str(source), "at": at}


def directory(name, kind="empty"):
    return {"name": name, "kind": kind, "source": "", "at": ""}


def run(dest, inputs, argv, env, outputs=()):
    action = {
        "roots": inputs + [directory(name) for name in ("build", "home", "tmp")]
            + [directory(name, "output") for name in outputs],
        "cwd": path("build"),
        "argv": [path("", text=x) if isinstance(x, str) else x for x in argv],
        "env": [{"name": key, "value": value} for key, value in env.items()],
        "network": "off",
    }
    request = dest.with_suffix(".json")
    request.write_text(json.dumps(action))
    return subprocess.check_output([exe, "run", request, dest], timeout=60)


def command_line_tools(base):
    clt = Path("/Library/Developer/CommandLineTools")
    env = {
        "PATH": path("clt", "usr/bin"),
        "SDKROOT": path("clt", "SDKs/MacOSX.sdk"),
        "DEVELOPER_DIR": path("clt"),
        "HOME": path("home"),
        "TMPDIR": path("tmp"),
    }
    script = r"""
set -eu
printf '%s\n' '#include <stdio.h>' 'int main(void) { puts("C"); }' > hello.c
clang hello.c -o hello
./hello
printf '%s\n' 'int answer(void) { return 42; }' > answer.c
printf '%s\n' '#include <iostream>' 'extern "C" int answer(void);' \
    'int main() { std::cout << answer() << std::endl; }' > main.cc
printf '%s\n' 'all:' > Makefile
printf '\t%s\n' 'cc -c answer.c' 'ar rc libanswer.a answer.o' 'ranlib libanswer.a' \
    'c++ main.cc libanswer.a -o app' './app' >> Makefile
make -s
python3 -c 'import sys; print(sys.version_info.major)'
"""
    inputs = [read("clt", clt), read("shell", "/bin/sh"), read("bash", "/bin/bash")]
    got = run(base / "clt-build", inputs, [path("shell"), "-c", script], env)
    assert got == b"C\n42\n3\n", got
    print("PASS: offline Apple CLT clang, make, cc, ar, ranlib, C++ and python3")


def exercise(base):
    src = base / "source files"
    src.mkdir()
    (src / "msg.c").write_text('const char *msg(void){return "casket";}\n')
    (src / "main.c").write_text(
        '#include <stdio.h>\nextern const char *msg(void);\n'
        'int main(void){puts(msg());}\n'
    )
    source = read("src", src)
    env = {"HOME": path("home"), "TMPDIR": path("tmp"), "LANG": path("", text="C")}
    runtime = []
    if sys.platform == "darwin":
        tool = Path(subprocess.check_output(["xcode-select", "-p"], text=True).strip()).resolve()
        clang = Path(subprocess.check_output(["xcrun", "-f", "clang"], text=True).strip())
        sdk = Path(subprocess.check_output(["xcrun", "--show-sdk-path"], text=True).strip())
        tools = [read("tools", tool)]
        cc = [path("tools", str(clang.relative_to(tool))), "-isysroot",
              path("tools", str(sdk.relative_to(tool)))]
        env["PATH"] = path("tools", str(clang.parent.relative_to(tool)))
        library = "libmsg.dylib"
        shared = ["-dynamiclib", "-install_name", "@rpath/" + library]
        rpath = "-Wl,-rpath,@loader_path/../../lib"
    else:
        cc_root = Path(os.environ["CASKET_GCC"]).resolve()
        closure = subprocess.check_output(["nix-store", "-qR", cc_root], text=True).splitlines()
        tools = [read("tools" if p == str(cc_root) else f"dep{i}", p, p)
                 for i, p in enumerate(closure)]
        runtime = [m for m in tools if (Path(m["source"]) / "lib/libc.so.6").exists()]
        assert runtime
        env["PATH"] = path("", text=":".join(p + "/bin" for p in closure
                                           if any(k in p for k in ("-wrapper-", "-coreutils-"))))
        cc = [path("tools", "bin/cc")]
        library = "libmsg.so"
        shared = ["-shared", "-fPIC", "-Wl,-soname," + library]
        rpath = "-Wl,-rpath,$ORIGIN/../../lib"

    lib, app = base / "library", base / "application"
    run(lib, tools + [source], cc + shared + [path("src", "msg.c"), "-o",
        path("out", library)], env, ["out"])
    run(app, tools + [source, read("lib", lib / "out")],
        cc + [path("src", "main.c"), path("lib", text="-L"), "-lmsg", rpath,
              "-o", path("out", "hello")], env, ["out"])
    # Relocate the two trees together, without tools or prior writable roots.
    bundle = base / "moved"
    (bundle / "app/bin").mkdir(parents=True)
    (app / "out/hello").rename(bundle / "app/bin/hello")
    (lib / "out").rename(bundle / "lib")
    got = run(base / "consume", runtime + [read("bundle", bundle)],
              [path("bundle", "app/bin/hello")], {})
    assert got == b"casket\n", got
    print("PASS: linked library and consumed relocated program without toolchain")


if __name__ == "__main__":
    exe = Path(sys.argv[1]).resolve()
    with tempfile.TemporaryDirectory(prefix="casket-cc-") as folder:
        exercise(Path(folder).resolve())
        if sys.platform == "darwin":
            command_line_tools(Path(folder).resolve())
