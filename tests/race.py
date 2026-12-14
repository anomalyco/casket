"""A shared destination is accepted exactly once, without mixing sibling trees."""
import json
from pathlib import Path
import subprocess as sp
import sys
import tempfile

PAYLOAD = r"""
#include <stdio.h>
#include <unistd.h>

int main(int argc, char **argv) {
    for (int i = 2; i < argc; ++i) {
        FILE *f = fopen(argv[i], "w");
        if (!f) return 1;
        fprintf(f, "%s", argv[1]);
        if (fclose(f)) return 2;
    }
    return 0;
}
"""


def race(exe, base):
    tool = base / "tool"
    flags = ["-static"] if sys.platform.startswith("linux") else []
    sp.run(["cc", *flags, "-x", "c", "-", "-o", tool], input=PAYLOAD, text=True, check=True)
    dest = base / "claimed"
    attempts = []
    for i in range(4):
        action = {
            "roots": [
                {"kind": "read", "name": "tool", "source": str(tool)},
                {"kind": "output", "name": "out"},
                {"kind": "output", "name": "dev"},
            ],
            "argv": [{"root": "tool"}, {"text": str(i)},
                     {"root": "out", "suffix": "id"}, {"root": "dev", "suffix": "id"}],
            "cwd": {"root": "out"},
            "env": [],
        }
        request = base / f"{i}.json"
        request.write_text(json.dumps(action))
        attempts.append(sp.Popen([exe, "run", request, dest], stdout=sp.PIPE, stderr=sp.PIPE))
    for p in attempts:
        p.communicate(timeout=10)
    codes = [p.returncode for p in attempts]
    assert sorted(codes) == [0, 125, 125, 125], codes
    for name in ["out", "dev"]:
        assert (dest / name / "id").read_text() == str(codes.index(0))
    assert not list(base.glob("*.casket-*"))
    print("PASS: one winner, both outputs from that attempt")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="casket-race-") as tmp:
        race(Path(sys.argv[1]).resolve(), Path(tmp).resolve())