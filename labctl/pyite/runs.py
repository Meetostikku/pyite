"""Test runs launched from the UI: owned by the server so they survive the browser and can be stopped.

A run executes in a node through `docker exec`. Closing that client does not stop the command inside the
container, so each run records its shell's pid in the container and stop() kills that whole process tree.
"""
from __future__ import annotations

import itertools
import subprocess
import threading
import time

from . import core

MAX_OUT = 512 * 1024     # keep the tail of very chatty runs
MAX_SECONDS = 15 * 60    # nothing launched from the UI runs forever
KEEP = 30                # finished runs kept per lab

RUNS: dict[str, dict] = {}
_ids = itertools.count(1)
_lock = threading.Lock()

# Collect the run's process tree (from its recorded pid) first, then signal it all at once: killing the
# parent first would orphan the children, killing children first lets `a; b` start b.
KILL = r'''
root=$(cat /tmp/nf-run-{rid}.pid 2>/dev/null) || exit 0
tree=$root; frontier=$root
while [ -n "$frontier" ]; do
  next=""
  for p in $frontier; do
    next="$next $(awk -v p="$p" '$4==p {{print $1}}' /proc/[0-9]*/stat 2>/dev/null)"
  done
  frontier=$(echo $next); tree="$tree $frontier"
done
kill -TERM $tree 2>/dev/null; sleep 1; kill -KILL $tree 2>/dev/null
rm -f /tmp/nf-run-{rid}.pid
'''


def _public(r: dict, with_out: int | None = None) -> dict:
    d = {k: r[k] for k in ("id", "node", "cmd", "name", "trace", "state", "rc", "started", "ended")}
    d["elapsed"] = round((r["ended"] or time.time()) - r["started"], 1)
    d["size"] = r["base"] + len(r["out"])
    if with_out is not None:
        start = max(with_out - r["base"], 0)
        d["out"] = r["out"][start:].decode(errors="replace")
        d["from"] = r["base"] + start
    return d


def start(lab: core.Lab, node: str, cmd: str, name: str = "", trace: bool = False) -> dict:
    if node not in lab.nodes:
        raise core.LabError(f"lab {lab.id} has no node '{node}'")
    rid = f"{lab.id}.{next(_ids)}"
    sh_bin = "sh" if core.is_frr(lab.nodes[node]["kind"]) else "bash"
    # the wrapper records its pid, then becomes the command's shell, so that pid is the root of the tree
    wrapper = f'echo $$ > /tmp/nf-run-{rid}.pid; exec {sh_bin} -c "$1"'
    argv = ["docker", "exec", lab.container(node), sh_bin, "-c", wrapper, "nf-run", cmd]
    proc = subprocess.Popen(argv, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    r = {"id": rid, "lab": lab.id, "node": node, "cmd": cmd, "name": name, "trace": trace, "state": "running",
         "rc": None, "started": time.time(), "ended": None, "out": bytearray(), "base": 0, "proc": proc, "labobj": lab}
    with _lock:
        RUNS[rid] = r
        done = [x for x in RUNS.values() if x["lab"] == lab.id and x["state"] != "running"]
        for x in sorted(done, key=lambda x: x["started"])[:-KEEP]:
            RUNS.pop(x["id"], None)
    threading.Thread(target=_pump, args=(r,), daemon=True).start()
    threading.Timer(MAX_SECONDS, lambda: r["state"] == "running" and stop(rid, reason="time limit")).start()
    return _public(r)


def _pump(r: dict):
    proc = r["proc"]
    while True:
        chunk = proc.stdout.read1(65536)
        if not chunk:
            break
        r["out"] += chunk
        if len(r["out"]) > MAX_OUT:
            cut = len(r["out"]) - MAX_OUT
            del r["out"][:cut]
            r["base"] += cut
    rc = proc.wait()
    if r["state"] == "running":
        r["state"], r["rc"] = "done", rc
    r["ended"] = r["ended"] or time.time()


def stop(rid: str, reason: str = "stopped") -> dict:
    r = RUNS.get(rid)
    if not r:
        raise core.LabError(f"no run {rid}")
    if r["state"] == "running":
        r["state"] = "stopped"
        lab, node = r["labobj"], r["node"]
        core.sh(["docker", "exec", lab.container(node), "sh", "-c", KILL.format(rid=rid)], timeout=15)
        # nf-traffic mix backgrounds its clients and exits, so they are no longer in the tree
        if "nf-traffic" in r["cmd"] and lab.nodes[node]["kind"] == "host":
            core.sh(["docker", "exec", lab.container(node), "nf-traffic", "stop"], timeout=10)
        r["proc"].terminate()
        r["out"] += f"\n[{reason}]\n".encode()
        r["ended"] = time.time()
    return _public(r)


def stop_lab(lab_id: str):
    for r in list(RUNS.values()):
        if r["lab"] == lab_id and r["state"] == "running":
            try:
                stop(r["id"], reason="lab stopped")
            except Exception:
                pass


def listing(lab_id: str) -> list[dict]:
    return [_public(r) for r in sorted(RUNS.values(), key=lambda r: -r["started"]) if r["lab"] == lab_id]


def get(rid: str, since: int = 0) -> dict:
    r = RUNS.get(rid)
    if not r:
        raise core.LabError(f"no run {rid}")
    return _public(r, with_out=since)
