"""Exercise the same declared action and real native payload on both hosts."""
import json
import os
from pathlib import Path
import select
import socket
import subprocess as sp
import sys
import tempfile

from toolchain import directory, path, read


def exercise(cli, base, listener):
    tool = base / "tool dir"
    tool.mkdir()
    fixture = Path(__file__).with_name("fixture.c")
    flags = ["-static"] if sys.platform.startswith("linux") else []
    sp.run(["cc", "-Wall", "-Wextra", *flags, fixture, "-o", tool / "fixture"], check=True)
    source, header, hidden = base / "source", base / "data.h", base / "hidden"
    (source / "dir").mkdir(parents=True)
    data = source / "dir/data file"
    for f in (data, header, hidden, source / "helper"):
        f.write_text("input")
    (source / "helper").chmod(0o555)
    (source / "link").symlink_to("dir/data file")
    data.chmod(0o444)
    (source / "dir").chmod(0o555)
    header.chmod(0o644)  # Writable on host, denied by the sandbox.
    roots = [
        read("tool", tool), read("src", source), read("file", header),
        {"name": "work", "kind": "copy", "source": "src"},
        directory("home"), directory("tmp"), directory("out", "output"), directory("dev", "output"),
    ]
    argv = [
        path("tool", "fixture"), {"text": "check"}, path("out"), path("dev"),
        path("out", "api.c"), path("tool", "fixture"), path("work"),
        {"text": "literal $HOME ${X} *"}, {"text": ""}, path("dev", "api.h", "--header="),
        path("home"), path("tmp"), path("src", "dir/data file"), path("file"),
        {"text": str(hidden)}, {"text": str(listener.getsockname()[1])},
    ]
    env = {"HOME": path("home"), "TMPDIR": path("tmp"), "HEADER": path("dev", "api.h"),
           "LITERAL": {"text": "$HOME"}}
    action = {"roots": roots, "argv": argv, "cwd": path("work"), "network": "off",
              "env": [{"name": k, "value": v} for k, v in env.items()]}

    def start(name, mode="check", change=None):
        dest = base / name
        request = base / (name + ".json")
        doc = {**action, "argv": [argv[0], {"text": mode}, *argv[2:]]}
        if change:
            doc.update(change)
        request.write_text(json.dumps(doc))
        process = sp.Popen([cli, "run", request, dest], env=dict(os.environ, LEAK="host"),
                           stdout=sp.PIPE, stderr=sp.PIPE)
        return process, dest

    try:
        attempts = [start("one"), start("two")]
        for proc, dest in attempts:
            logs, errors = proc.communicate(timeout=15)
            assert proc.returncode == 0 and logs == b"done\n", (proc.returncode, logs, errors)
            assert sorted(p.name for p in dest.iterdir()) == ["dev", "out"]
            assert (dest / "out/api.c").read_text() == "first"
            assert (dest / "dev/api.h").read_text() == "second"
        assert not select.select([listener], [], [], 0)[0], "host listener was reached"
        proc, dest = start("offline", "connect")
        logs, errors = proc.communicate(timeout=10)
        assert proc.returncode == 9 and not dest.exists(), (logs, errors)
        assert not select.select([listener], [], [], 0)[0], "host listener was reached"
        proc, dest = start("online", "connect", {"network": "host"})
        logs, errors = proc.communicate(timeout=10)
        assert proc.returncode == 0 and dest.exists(), (logs, errors)
        assert select.select([listener], [], [], 5)[0], "host network was unreachable"
        listener.accept()[0].close()
        for code in (7, 127):
            proc, dest = start(f"fail-{code}", str(code))
            logs, errors = proc.communicate(timeout=10)
            assert proc.returncode == code and not dest.exists(), (logs, errors)
        for i, change in enumerate([
            {"network": "on"}, {"argv": [path("tool", "missing")]}, {"argv": [path("file")]},
            {"roots": [*roots, read("gone", base / "missing")]},
        ]):
            proc, dest = start(f"invalid-{i}", change=change)
            logs, errors = proc.communicate(timeout=10)
            assert proc.returncode == 125 and errors and not dest.exists(), (logs, errors)

        proc, dest = start("cancelled", "cancel")
        try:
            assert select.select([proc.stdout], [], [], 10)[0]
            assert proc.stdout.readline() == b"ready\n"
            proc.terminate()
            logs, errors = proc.communicate(timeout=5)
            assert proc.returncode == 130 and not logs and not dest.exists(), (logs, errors)
        finally:
            if proc.poll() is None:
                proc.kill()
                proc.wait()
        assert not list(base.glob("*.casket-*"))
        assert data.read_text() == header.read_text() == "input"
        assert data.stat().st_mode & 0o777 == 0o444
        assert (source / "dir").stat().st_mode & 0o777 == 0o555
        assert not (source / "dir/generated").exists()
        print("PASS: isolation, concurrent runs, two outputs, exit vs setup, cancellation")
    finally:
        (source / "dir").chmod(0o755)


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="casket integration ") as tmp, socket.socket() as listener:
        listener.bind(("127.0.0.1", 0))
        listener.listen()
        exercise(Path(sys.argv[1]).resolve(), Path(tmp).resolve(), listener)