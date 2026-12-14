"""Negative controls for resolution errors that must precede execution."""
import json
import subprocess
import sys
from pathlib import Path
from tempfile import TemporaryDirectory


def exercise(exe, folder):
    tool = folder / "fixture"
    tool.write_bytes(b"not an executable")
    config = folder / "action.json"
    result = folder / "result"
    base = {
        "roots": [
            {"kind": "read", "name": "tool", "source": str(tool)},
            {"kind": "empty", "name": "work"},
            {"kind": "output", "name": "out"},
        ],
        "argv": [{"root": "tool"}],
        "cwd": {"root": "work"},
        "env": [],
    }

    def reject(action, message):
        config.write_text(json.dumps(action))
        r = subprocess.run([exe, "run", config, result], capture_output=True, timeout=5)
        assert r.returncode == 125 and message in r.stderr.decode(), (message, r)
        assert not result.exists()
        assert not list(folder.glob("*.casket-*"))

    reject({**base, "cwd": {"root": "unknown"}}, "unknown root")
    reject({**base, "cwd": {"root": "work", "suffix": "../out"}}, "invalid suffix")
    reject({**base, "argv": [{"text": "/bin/sh"}]}, "rooted path")
    reject({**base, "argv": base["argv"] + [{"text": "a\0b"}]}, "NUL")
    reject({**base, "argv": [{"root": "tool", "suffix": "nested"}]}, "invalid suffix")
    reject({**base, "env": [{"name": "X", "value": {"text": "1"}}] * 2}, "duplicate")
    reject({**base, "roots": base["roots"] + [base["roots"][0]]}, "duplicate")
    reject({**base, "roots": base["roots"] + [
        {"kind": "copy", "name": "source", "source": "work"}]}, "copy must reference")
    extra = {"name": "extra", "kind": "output"}
    if sys.platform == "darwin":
        exact = folder / "exact"
        reject({**base, "roots": base["roots"] + [{**extra, "at": str(exact)}]},
               "unsupported")
        assert not exact.exists()
    else:
        reject({**base, "roots": base["roots"] + [{**extra, "at": "/casket/work/nested"}]},
               "overlapping")
        reject({**base, "roots": base["roots"] + [{**extra, "at": "/proc/test"}]},
               "reserved")
    print("PASS: invalid actions rejected without starting the payload")


if __name__ == "__main__":
    with TemporaryDirectory(prefix="casket-errors-") as tmp:
        exercise(Path(sys.argv[1]).resolve(), Path(tmp).resolve())