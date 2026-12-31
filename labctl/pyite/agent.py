"""labctl agent: keep PYITE's lab state right whoever deploys or destroys a lab.

The containerlab VS Code extension (or `containerlab deploy -t <lab>.clab.yml` in a shell) deploys and
destroys labs without labctl. This agent follows `containerlab events --format json` and, for every
PYITE lab of this session (unprefixed, or PYITE_LAB_PREFIX's), runs the same steps labctl runs itself:

- once all of a lab's containers run: core.post_deploy (nodes ready, start time, history, traffic);
  it does nothing when labctl already did it for this deploy;
- a node of a running lab that started again (docker restart): its lab names, which Docker's own
  /etc/hosts and resolv.conf replaced (names.py, #865);
- once none of them runs any more: core.post_destroy (step, start time, levers, readings, VM clock).

What it can't do for a deploy it only sees afterwards: the kernel-module preflight and labctl's deploy
lock (#192). It prints those problems instead of stopping the deploy.

Run it as root, like labctl: `sudo labctl agent` (the prototype runs it by hand; a systemd unit in the VM
would start it at boot).
"""
from __future__ import annotations

import json
import subprocess
import sys
import threading
import time
from pathlib import Path

from . import core, priv

SETTLE = 3.0   # seconds without another container event before acting on a lab


def _labs_by_clab() -> dict[str, core.Lab]:
    out: dict[str, core.Lab] = {}
    for lab in core.all_labs():
        if lab.reading:
            continue
        out.setdefault(lab.clab_name, lab)   # a series: its first lab stands for the shared topology
    return out


def _mine(attrs: dict) -> bool:
    """A lab of this session: same pyite-prefix label as PYITE_LAB_PREFIX (none for learners)."""
    return attrs.get(core.PREFIX_LABEL, "") == core.lab_prefix()


def _log(msg: str) -> None:
    print(time.strftime("%H:%M:%S"), msg, flush=True)


class Agent:
    def __init__(self) -> None:
        self.timers: dict[str, threading.Timer] = {}
        self.topo: dict[str, str] = {}   # lab -> the topology file its containers were deployed from
        self.started: dict[str, set] = {}   # lab -> containers that started since the agent last looked
        self.busy: set[str] = set()
        self.lock = threading.Lock()

    def seen(self, clab: str, topo: str | None = None, started: str | None = None) -> None:
        with self.lock:
            if topo:
                self.topo[clab] = topo
            if started:
                self.started.setdefault(clab, set()).add(started)
            t = self.timers.pop(clab, None)
            if t:
                t.cancel()
            t = threading.Timer(SETTLE, self.settle, args=(clab,))
            t.daemon = True
            self.timers[clab] = t
            t.start()

    def settle(self, clab: str) -> None:
        with self.lock:
            self.timers.pop(clab, None)
            if clab in self.busy:          # still busy with the last change: look again afterwards
                self.seen(clab)
                return
            self.busy.add(clab)
            started = self.started.pop(clab, set())
        try:
            lab = _labs_by_clab().get(clab)
            if lab is None:
                return
            topo = self.topo.get(clab)
            from . import topopolicy
            if topo and Path(topo).resolve() not in (lab.topo_file.resolve(), topopolicy.staged_topo(lab).resolve()):
                return   # same name, deployed from another checkout's file: not this agent's lab
            states = core._lab_containers(lab)
            running = [n for n in lab.nodes if states.get(lab.container(n)) == "running"]
            if core.labctl_deploying(lab):
                return   # labctl start/reset: it runs the post-deploy steps itself
            if len(running) == len(lab.nodes):
                missing = [m for m in core.kernel_needs(lab) if not core._module_ok(m)]
                if missing:
                    _log(f"{clab}: kernel modules missing: {', '.join(missing)} (labctl start would have refused)")
                if core.post_deploy(lab):
                    _log(f"{clab}: deployed outside labctl: nodes ready, history and traffic started")
                elif started:   # containerlab's exec ran at deploy only: a restarted node needs its names again
                    from . import names
                    back = [n for n in lab.nodes if lab.container(n) in started]
                    again = names.apply(lab, back)
                    if again:
                        _log(f"{clab}: restarted, lab names written again: {', '.join(again)}")
                    if core.seal(lab, back):   # a restart binds the setup scripts back (#1854)
                        _log(f"{clab}: restarted, setup scripts still readable on a node")
            elif not running and not states:
                if (lab.run_dir / "started").exists():
                    core.post_destroy(lab)
                    _log(f"{clab}: destroyed outside labctl: lab state cleared")
        except Exception as e:   # one lab's trouble must not stop the agent
            _log(f"{clab}: {type(e).__name__}: {e}")
        finally:
            with self.lock:
                self.busy.discard(clab)


def run() -> int:
    agent = Agent()
    _log(f"labctl agent: following containerlab events for {'prefix ' + core.lab_prefix() if core.lab_prefix() else 'unprefixed labs'}")
    # labs already running when the agent starts get the same look
    for clab in core.running_labs():
        r = priv.docker_read(["ps", "--filter", f"label=containerlab={clab}", "--format", "{{.Label \"clab-topo-file\"}}"])
        agent.seen(clab, (r.stdout.split() or [None])[0])
    while True:
        p = priv.clab_events()
        assert p.stdout is not None
        for line in p.stdout:
            try:
                ev = json.loads(line)
            except ValueError:
                continue
            if ev.get("type") != "container":
                continue
            attrs = ev.get("attributes") or {}
            clab = attrs.get("containerlab")
            if clab and _mine(attrs) and ev.get("action") in ("start", "die", "destroy", "stop", "kill", "running"):
                agent.seen(clab, attrs.get("clab-topo-file"), attrs.get("name") if ev.get("action") == "start" else None)
        p.wait()
        _log(f"containerlab events ended (exit {p.returncode}); again in 5 s")
        time.sleep(5)


if __name__ == "__main__":
    sys.exit(run())
