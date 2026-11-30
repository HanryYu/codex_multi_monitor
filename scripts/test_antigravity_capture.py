"""Exercise the actual capture entry point without network or credential access."""

import json
import os
import subprocess
import sys
import tempfile
from pathlib import Path


def main():
    binary = str(Path(sys.argv[1]).resolve())
    user_home = Path.home()
    private_paths = [user_home / ".gemini", user_home / ".codex",
                     user_home / "Library/Keychains", user_home / "Library/Application Support/Antigravity"]
    denied_paths = " ".join("(subpath " + json.dumps(str(path)) + ")" for path in private_paths)
    profile = "(version 1)(allow default)(deny network*)(deny file-read* " + denied_paths + ")"
    with tempfile.TemporaryDirectory(prefix="codex-monitor-passive-quota-") as directory:
        environment = os.environ.copy()
        environment["CFFIXED_USER_HOME"] = directory
        payload = json.dumps({
            "quota": {"gemini-5h": {"remaining_fraction": 0.5}, "3p-weekly": {"remaining_amount": 12}},
            "access_token": "TEST_DO_NOT_PERSIST", "conversation_title": "TEST_PRIVATE_TITLE",
        }).encode()
        workers = []
        try:
            for _ in range(20):
                workers.append(subprocess.Popen(
                    ["/usr/bin/sandbox-exec", "-p", profile, binary, "--capture-agy-quota"],
                    stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, env=environment,
                ))
                workers[-1].stdin.write(payload)
                workers[-1].stdin.close()
                workers[-1].stdin = None
            for worker in workers:
                _, error = worker.communicate(timeout=5)
                assert worker.returncode == 0, (worker.returncode, error.decode())
        finally:
            for worker in workers:
                if worker.poll() is None:
                    worker.kill()
                worker.wait()
        cache = Path(directory) / "Library/Application Support/CodexMonitor/antigravity-quota.json"
        raw = cache.read_bytes()
        assert len(json.loads(raw)["buckets"]) == 2
        assert b"TEST_DO_NOT_PERSIST" not in raw and b"TEST_PRIVATE_TITLE" not in raw
        assert cache.stat().st_mode & 0o777 == 0o600
        assert not (cache.parent / "instance.lock").exists(), "Capture entered the GUI launch path"
    print("Antigravity capture: 20 processes passed with network and credential access denied; private isolated cache; no GUI launch")


if __name__ == "__main__":
    main()
