"""A native generator followed by a different target architecture, no shell."""
import os
from pathlib import Path
import sys
from tempfile import TemporaryDirectory

import toolchain as g


def exercise(base, sdk):
    source = base / "source"
    source.mkdir()
    (source / "gen.go").write_text(
        'package main\nimport ("runtime"; "os")\n'
        'func main(){if _,err:=os.Stat("/bin/sh");err==nil{panic("ambient shell")};'
        'if err:=os.WriteFile(os.Getenv("DEST")+"/generated.go",'
        '[]byte("package main\\nconst builtBy = \\""+runtime.GOARCH+"\\"\\n"),0644);'
        'err!=nil{panic(err)}}\n'
    )
    (source / "app.go").write_text(
        'package main\nimport "runtime"\nfunc main(){println(builtBy,runtime.GOARCH)}\n'
    )
    roots = [g.read("sdk", sdk), g.read("src", source)]
    env = {
        "HOME": g.path("home"), "TMPDIR": g.path("tmp"), "GOROOT": g.path("sdk"),
        **{key: g.path("", text=value) for key, value in {
            "GOENV": "off", "GOTOOLCHAIN": "local", "GOPROXY": "off",
            "CGO_ENABLED": "0", "GOMAXPROCS": "4",
        }.items()},
    }
    go = g.path("sdk", "bin/go")
    g.run(base / "gen", roots, [go, "run", g.path("src", "gen.go")],
          {**env, "DEST": g.path("out")}, ["out"])
    generated = base / "gen/out"
    assert 'builtBy = "amd64"' in (generated / "generated.go").read_text()
    # Go requires files named on a single command line to share a directory.
    combined = base / "combined"
    combined.mkdir()
    for item in (source / "app.go", generated / "generated.go"):
        (combined / item.name).write_bytes(item.read_bytes())
    roots = [g.read("sdk", sdk), g.read("src", combined)]
    g.run(base / "arm", roots,
          [go, "build", "-trimpath", "-o", g.path("out", "hello"),
           g.path("src", "app.go"), g.path("src", "generated.go")],
          {**env, "GOARCH": g.path("", text="arm64"), "GOOS": g.path("", text="linux")},
          ["out"])
    with (base / "arm/out/hello").open("rb") as binary:
        header = binary.read(20)
    assert header[:4] == b"\x7fELF" and header[18:20] == b"\xb7\x00"
    print("PASS: native amd64 generator, Linux ARM64 ELF (not executed)")


if __name__ == "__main__":
    g.exe = Path(sys.argv[1]).resolve()
    with TemporaryDirectory(dir=Path.home() / ".cache") as folder:
        exercise(Path(folder), Path(os.environ.get("GOROOT", "/usr/lib/go")))