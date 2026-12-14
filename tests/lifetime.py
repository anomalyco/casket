"""Exercise ownership barriers through the CLI, with pipe EOF as worker witness."""
import json
import os
from pathlib import Path
import select
import subprocess as sp
import sys
import tempfile


PAYLOAD = r"""
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
int main(int argc, char **argv) {
    if (argc != 3) return 1;
    FILE *file = fopen(argv[2], "w");
    if (!file) return 2;
    fputs("private\n", file);
    fclose(file);
    if (!strcmp(argv[1], "logs")) {
        for (int i = 0; i < 32768; i++) {
            fputs("127\n", stdout);
            fputs("exec failed\n", stderr);
        }
        return 0;
    }
    int p[2];
    if (pipe(p) != 0) return 3;
    int child = fork();
    if (child < 0) return 4;
    if (!child) {
        close(p[0]);
#ifdef __linux__
        if (setsid() < 0) _exit(5);
#endif
        if (write(p[1], "W", 1) != 1) _exit(6);
        close(p[1]);
        sleep(7);
        puts("survived");
        return 0;
    }
    close(p[1]);
    char c;
    if (read(p[0], &c, 1) != 1) return 7;
    close(p[0]);
    puts("ready");
    fflush(stdout);
    if (!strcmp(argv[1], "orphan")) sleep(7);
    return 0;
}
"""


def run(binary, work, mode):
    action = {
        "roots": [
            {"name": "tool", "kind": "read", "source": str(work / "tool")},
            {"name": "tmp", "kind": "empty"},
            {"name": "out", "kind": "output"},
        ],
        "argv": [{"root": "tool"}, {"text": mode}, {"root": "out", "suffix": "part"}],
        "cwd": {"root": "tmp"},
        "env": [],
    }
    request = work / (mode + ".json")
    request.write_text(json.dumps(action))
    dest = work / mode
    command = [binary, "run", request, dest]
    with sp.Popen(command, stdout=sp.PIPE, stderr=sp.PIPE) as child:
        try:
            if mode == "orphan":
                assert select.select([child.stdout], [], [], 4)[0], "no worker"
                assert child.stdout.readline() == b"ready\n", child.stderr.read()
                assert not dest.exists(), "handed off outputs while running"
                child.kill()
            # The worker holds both pipes. Returning a zero status without
            # actually stopping it would hang here until it printed 'survived'.
            out, err = child.communicate(timeout=4)
        finally:
            if child.poll() is None:
                child.kill()
        if mode == "orphan":
            assert child.returncode == -9 and not dest.exists() and not out, (out, err)
        else:
            assert child.returncode == 0, (child.returncode, err[:500])
            assert (dest / "out/part").read_bytes() == b"private\n"
            if mode == "logs":
                assert out == b"127\n" * 32768 and err == b"exec failed\n" * 32768
            else:
                assert out == b"ready\n", (out, err)
            other = sp.run(command, capture_output=True, timeout=4)
            assert other.returncode == 125 and (dest / "out/part").read_bytes() == b"private\n"


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="casket-life-") as tmp:
        root = Path(tmp).resolve()
        compiler = ["cc"] + (["-static"] if sys.platform.startswith("linux") else [])
        sp.run(compiler + ["-x", "c", "-", "-o", root / "tool"], input=PAYLOAD,
               text=True, check=True)
        for case in ("logs", "success", "orphan"):
            run(Path(sys.argv[1]).resolve(), root, case)
        print("PASS: log pressure, worker cleanup, owner loss, no replacement")