"""Boot the standalone host with fake credentials in a disposable home."""
import json
import os
from pathlib import Path
import signal
import socket
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.request

package = Path(sys.argv[1])
with tempfile.TemporaryDirectory(prefix="paradev-host-check-") as directory:
    home = Path(directory)
    with socket.socket() as listener:
        listener.bind(("127.0.0.1", 0))
        port = listener.getsockname()[1]
    environment = os.environ | {
        "HOME": str(home),
        "SUPERSET_HOME_DIR": str(home / ".paradev"),
        "ORGANIZATION_ID": "00000000-0000-4000-8000-0000000000aa",
        "AUTH_TOKEN": "nix-smoke-token",
        "SUPERSET_API_URL": "http://127.0.0.1:1",
        "PORT": str(port),
        "HOST_SERVICE_PORT": str(port),
        "HOST_SERVICE_SECRET": "nix-smoke-secret",
        "HOST_DB_PATH": str(home / "host.db"),
        "HOST_MIGRATIONS_FOLDER": str(package / "share/migrations"),
    }
    with (home / "host.log").open("w+") as log:
        process = subprocess.Popen(
            [str(package / "bin/superset-host")],
            env=environment, cwd=home, stdout=log, stderr=log,
            start_new_session=True,
        )
        try:
            base = f"http://127.0.0.1:{port}"
            for attempt in range(120):
                try:
                    with urllib.request.urlopen(base + "/trpc/health.check", timeout=1) as response:
                        assert response.status == 200
                    break
                except (OSError, urllib.error.URLError):
                    if process.poll() is not None:
                        raise RuntimeError(f"Host exited with {process.returncode}")
                    time.sleep(0.25)
            else:
                raise RuntimeError("Host did not become healthy within 30 seconds")
            request = urllib.request.Request(
                base + "/chat-v3/trpc/listSessions?input=%7B%7D",
                headers={"Authorization": "Bearer nix-smoke-secret"},
            )
            with urllib.request.urlopen(request, timeout=10) as response:
                assert response.status == 200
                json.load(response)
            assert (home / "host.db").exists(), "Host database was not created"
            print("Headless host health, migrations, and chat database passed")
        except Exception:
            log.flush()
            print((home / "host.log").read_text(), file=sys.stderr)
            raise
        finally:
            try:
                os.killpg(process.pid, signal.SIGTERM)
                process.wait(timeout=10)
            except subprocess.TimeoutExpired:
                os.killpg(process.pid, signal.SIGKILL)
                process.wait()
            except ProcessLookupError:
                process.wait()
