"""cloudsync: make the lab's nodes do what the cloud's API (moto) says.

    cloudsync run            reconcile every few seconds and serve each node its state on :5001 (cloudsync.service)
    cloudsync now            one pass: print what changed for each node
    cloudsync show [NODE]    what each node must hold, item by item, with the AWS object each comes from
    cloudsync warnings       what the API holds that this lab can't build (unmapped objects, unmodeled targets)
    cloudsync flowlogs [ID]  VPC flow log records received (by flow log id or Name tag; none: the list)  (sync2:inspect)
    cloudsync flowlogs-rules ID  the same records with the rule that decided each (JSON lines; flowlogs.py)
    cloudsync querylogs [ID] Resolver query log records received (by config id, Name or log group; none: the list)
    cloudsync config VPN-ID  a VPN connection's configuration for the customer side (also /files/VPN-ID.txt)
    cloudsync export         which AWS object lives where, as JSON, for the viewer's cloud tabs (export.py)

Nodes fetch http://<api node>:5001/state/<node>.json with pyite-cloudsync-agent and apply the difference."""
from __future__ import annotations

import hashlib
import http.server
import json
import os
import sys
import threading
import time

from . import aws, events, lab
from .reconcile import plan
from .world import Numbers

STATE = os.environ.get("CLOUDSYNC_STATE", "/var/lib/cloudsync")
PORT = int(os.environ.get("CLOUDSYNC_PORT", "5001"))
INTERVAL = float(os.environ.get("CLOUDSYNC_INTERVAL", "2"))


class Store:
    """The served documents: one per node, its generation bumped only when its items change."""

    def __init__(self) -> None:
        self.lock = threading.Lock()
        self.docs: dict[str, dict] = {}
        self.digest: dict[str, str] = {}
        self.warnings: list[str] = []
        self.files: dict[str, str] = {}
        self.error = ""
        self.fetched: dict[str, float] = {}     # sync2:inspect: when each node's agent last fetched its state
        self.since: dict[str, float] = {}

    def update(self, p, warnings: list[str]) -> list[str]:
        changed = []
        with self.lock:
            self.warnings, self.files, self.error = warnings, dict(p.files), ""
            for node in sorted(set(p.nodes) | set(self.docs)):
                items = [i.as_dict() for i in p.nodes.get(node, {}).values()]
                d = hashlib.sha256(json.dumps(items, sort_keys=True).encode()).hexdigest()
                if self.digest.get(node) != d:
                    gen = self.docs.get(node, {}).get("generation", 0) + 1
                    self.docs[node] = {"node": node, "generation": gen, "items": items}
                    self.digest[node] = d
                    changed.append(node)
        return changed

    def unfetched(self, now: float | None = None, grace: float = 60) -> list[str]:
        """sync2:inspect: nodes with items that no agent has fetched (a node without pyite-cloudsync-agent never gets
        them, and nothing else would say so)."""
        now = time.time() if now is None else now
        out = []
        for node, d in sorted(self.docs.items()):
            if d["items"]:
                self.since.setdefault(node, now)
                if node not in self.fetched and now - self.since[node] > grace:
                    out.append(f"{node}: {len(d['items'])} items that no agent has fetched (does {node} run "
                               "pyite-cloudsync-agent?): " + ", ".join(i["id"] for i in d["items"][:4]))
        return out

    def get(self, path: str) -> tuple[int, dict | list | str]:
        with self.lock:
            if path.startswith("/files/") and path[len("/files/"):] in self.files:
                return 200, self.files[path[len("/files/"):]]
            if path.startswith("/state/") and path.endswith(".json"):
                node = path[len("/state/"):-len(".json")]
                self.fetched[node] = time.time()
                doc = self.docs.get(node, {"node": node, "generation": 0, "items": []})
                events.fetched(node, doc["generation"])     # the viewer's API to data plane tab (events.py)
                return 200, doc
            if path == "/events":
                return events.get()
            if path == "/warnings":
                return 200, self.warnings + self.unfetched()
            if path == "/health":
                return (500 if self.error else 200), {"error": self.error, "nodes": sorted(self.docs)}
        if path.startswith("/flowlogs"):        # sync2:inspect: flow log records (flowlogs.py keeps them)
            from . import flowlogs
            return flowlogs.get(path)
        if path.startswith("/querylogs"):       # sync2:dns: Resolver query log records (querylog.py keeps them)
            from . import querylog
            return querylog.get(path)
        return 404, {"error": "not found"}


def serve(store: Store) -> None:
    class H(http.server.BaseHTTPRequestHandler):
        def do_GET(self):
            code, body = store.get(self.path.split("?")[0])
            text = isinstance(body, str)
            data = (body if text else json.dumps(body, indent=1)).encode()
            self.send_response(code)
            self.send_header("Content-Type", "text/plain; charset=utf-8" if text else "application/json")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)

        def do_POST(self):                  # a VPC router's flow log reader, a resolver's query log reader
            from . import flowlogs, querylog
            n = int(self.headers.get("Content-Length") or 0)
            got = {"/flowlogs": flowlogs.receive, "/querylogs": querylog.receive}.get(self.path.split("?")[0])
            ok = got is not None
            data = json.dumps({"records": got(self.rfile.read(n))} if got else {"error": "not found"})
            self.send_response(200 if ok else 404)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data.encode())

        def log_message(self, *a):
            pass
    http.server.ThreadingHTTPServer(("0.0.0.0", PORT), H).serve_forever()


def once(numbers: Numbers):
    m = lab.load()
    return plan(aws.snapshot_regions(m["regions"]), m, numbers)      # sync2:net: every region the map lists


def log(msg: str) -> None:
    print(time.strftime("%H:%M:%S"), msg, flush=True)


def run() -> None:
    os.makedirs(STATE, exist_ok=True)
    store, numbers = Store(), Numbers(os.path.join(STATE, "tables.json"))
    threading.Thread(target=serve, args=(store,), daemon=True).start()
    log(f"serving node state on :{PORT}, reading {aws.ENDPOINT} every {INTERVAL:g} s")
    seen: list[str] = []
    while True:
        try:
            t0 = time.time()
            p, warnings = once(numbers)
            old = dict(store.docs)
            changed = store.update(p, warnings)
            events.passed(t0, old, store.docs, changed)     # the viewer's API to data plane tab (events.py)
            for node in changed:
                log(f"{node}: generation {store.docs[node]['generation']}, {len(store.docs[node]['items'])} items")
            for wn in warnings:
                if wn not in seen:
                    log(f"warning: {wn}")
            seen = warnings
        except Exception as e:      # moto not up yet, a map typo: keep serving the last good state
            msg = f"{type(e).__name__}: {e}"
            if store.error != msg:
                log(f"error: {msg}")
            store.error = msg
        time.sleep(INTERVAL)


def show(node: str | None) -> None:
    p, warnings = once(Numbers(os.path.join(STATE, "tables.json")))
    for n in sorted(p.nodes):
        if node and n != node:
            continue
        print(f"== {n}")
        for i in p.nodes[n].values():
            print(f"  {i.id:<40} {i.why}")
            if node:
                for c in i.apply:
                    print("      " + c.replace("\n", "\n      "))
    for wn in warnings:
        print(f"warning: {wn}")


def main(argv: list[str]) -> int:
    cmd = argv[0] if argv else "show"
    if cmd == "run":
        run()
    elif cmd == "show":
        show(argv[1] if len(argv) > 1 else None)
    elif cmd == "now":
        store = Store()
        p, warnings = once(Numbers(os.path.join(STATE, "tables.json")))
        for n in store.update(p, warnings):
            print(f"{n}: {len(store.docs[n]['items'])} items")
        for wn in warnings:
            print(f"warning: {wn}")
    elif cmd == "config" and len(argv) > 1:
        files = once(Numbers(os.path.join(STATE, "tables.json")))[0].files
        if f"{argv[1]}.txt" not in files:
            print(f"no VPN connection {argv[1]} in the lab's map; known: {', '.join(sorted(files)) or 'none'}")
            return 1
        print(files[f"{argv[1]}.txt"])
    elif cmd in ("flowlogs", "flowlogs-rules", "querylogs"):  # sync2:inspect, sync2:dns: what the running cloudsync received
        import urllib.error
        import urllib.request
        try:
            with urllib.request.urlopen(f"http://127.0.0.1:{PORT}/{cmd}/{argv[1] if len(argv) > 1 else ''}") as r:
                print(r.read().decode().rstrip())
        except urllib.error.HTTPError as e:
            print(e.read().decode().rstrip())
            return 1
    elif cmd == "export":                   # the viewer's cloud tabs (export.py, ADR-0020)
        from . import export
        return export.main()
    elif cmd == "warnings":
        print("\n".join(once(Numbers(os.path.join(STATE, "tables.json")))[1]) or "none")
    else:
        print(__doc__)
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
