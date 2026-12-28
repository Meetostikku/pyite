"""A throwaway PYITE UI server for the UI tests (scripts/ui-tests/README.md).

It serves the real web UI and the real course, but keeps everything it writes (profiles, progress,
run state, your own labs) in a temporary folder, needs no root, and runs on the Mac or any machine
with Python: no VM, no containers. Labs can't start here, so the tests cover what a learner sees and
clicks, not a running network.

usage: python scripts/ui-tests/serve.py [port] [state-dir]
"""
import os
import sys
import tempfile
from http.server import ThreadingHTTPServer
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(REPO / "labctl"))

from pyite import core, progress, resources, ui_server  # noqa: E402

port = int(sys.argv[1]) if len(sys.argv) > 1 else 8099
state = Path(sys.argv[2]) if len(sys.argv) > 2 else Path(tempfile.mkdtemp(prefix="pyite-ui-test-"))
(state / "run").mkdir(parents=True, exist_ok=True)
(state / "packs").mkdir(parents=True, exist_ok=True)

# No containers here: a stand-in docker and containerlab that answer "nothing running", so the UI
# shows every lab as stopped instead of erroring.
fake = state / "bin"
fake.mkdir(exist_ok=True)
for tool in ("docker", "containerlab", "clab"):
    (fake / tool).write_text("#!/bin/sh\nexit 0\n")
    (fake / tool).chmod(0o755)
os.environ["PATH"] = f"{fake}:{os.environ['PATH']}"

core.RUN_DIR = state / "run"
core.PACKS_DIR = state / "packs"
core.SETTINGS = state / "settings.yaml"          # no settings file: every kind is on
core._SETTINGS = (None, {})
progress.FILE = core.RUN_DIR / "progress" / "profiles.json"
resources.FOOTPRINT = core.RUN_DIR / "footprint.json"

core.all_labs()   # load the course before the first test asks: a cold load takes seconds on a busy Mac
import threading  # noqa: E402
threading.Thread(target=ui_server._warm_search, daemon=True).start()   # the search index, as `labctl ui` does
httpd = ThreadingHTTPServer(("127.0.0.1", port), ui_server.Handler)
httpd.daemon_threads = True
print(f"PYITE UI test server on http://127.0.0.1:{port}, state in {state}", flush=True)
try:
    httpd.serve_forever()
except KeyboardInterrupt:
    pass
