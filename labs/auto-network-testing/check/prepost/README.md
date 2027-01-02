# Pre and post checks: snapshots, a diff, and a test that fails on surprises

## Introduction

**Where the series starts.** `ntest-primer` tells this module's story: why a change the router accepted can
still break the network, where testing came from, and what snapshots, intent tests and twins are. This is
the first hands-on lab, and its topic is the simplest check of all: compare the network before and after.

**What it is, and the problem it solves.** A **pre/post check** answers one question: what did this change do? You record the network's state just before the change (the **pre** snapshot), make the change, record it again (the **post** snapshot), and compare. Every difference is either something the change was meant to do, or a surprise.

**Where it came from.** Operators asked for this kind of comparison long before networks had test suites:
the primer's Introduction describes their 2002 request for consistency checks over time, and for text tools
such as diff (Request for Comments (RFC) 3535).

**Where it's used today.** Vendors ship tools built on the same idea. Juniper's JSNAPy (Junos Snapshot
Administrator in Python) captures snapshots of a device's runtime state and runs test cases against the pre
and post snapshots ([JSNAPy on GitHub](https://github.com/Juniper/jsnapy)).

**Where this lab fits.** It opens the `ntest-check` series, whose three labs share one network: Kestrel
Water's three FRRouting (FRR) routers, NetBox as the source of truth, and a controller that holds the tools
and tests. `ntest-check-intent` then writes tests from NetBox's design instead of from a snapshot, and
`ntest-check-twin` tries each change on a copy first. `ntest-troubleshooting` ends the module.

## Before you start

- `py-net-scale`: Nornir's inventory, a task run on every host at once, and its results.
- `sot-nb-inventory`: configurations rendered from NetBox and loaded with `frr-reload.py`. This lab's deploy tool works the same way.
- This module's primer reading: pre-checks and post-checks, snapshots, and pytest's fixtures, parametrize and exit status. The Concepts here go over them again briefly.

You should also know the routing the snapshots record: OSPF (Open Shortest Path First) neighbors in the Full state, OSPF costs, BGP (Border Gateway Protocol) sessions in the Established state, and how to read a routing table.

## Scenario

Kestrel Water's three FRRouting (FRR) routers run OSPF between them and internal BGP (iBGP) sessions between their loopbacks. NetBox is the source of truth: a change is an edit in NetBox, and `change.py` makes the edit and then deploys every router from NetBox. Two changes are waiting. Before either goes in, the team wants proof of what each one did, and a test that fails when a change does more than it promised.

Each node's management address is on the lab's local area network (LAN), `192.168.0.0/24`.

| Node | Platform | Role | Management address |
|---|---|---|---|
| `ctl` | Debian 13, Python 3.13, Nornir 3.6, pytest 8.3, pynetbox | the controller: tools and tests in `/root/ntest` | `eth1` `192.168.0.10/24` |
| `netbox` | NetBox 4.7.7 (with `pg` and `valkey`) | the source of truth | `eth1` `192.168.0.20/24` |
| `r1` | FRR 10.4, North Works | loopback `10.255.0.1/32`, plant LAN `172.16.1.0/24` on `lan0` | `eth1` `192.168.0.1/24` |
| `r2` | FRR 10.4, North Works | loopback `10.255.0.2/32`, `lan0` not yet routed | `eth1` `192.168.0.2/24` |
| `r3` | FRR 10.4, South Reservoir | loopback `10.255.0.3/32`, telemetry LAN `172.16.3.0/24` on `lan0` | `eth1` `192.168.0.3/24` |
| `t1`–`t3` | FRR 10.4 | the twin, empty until `ntest-check-twin` | `192.168.0.11`–`13` |

The links are r1–r2 `10.0.0.0/31`, r1–r3 `10.0.0.2/31` and r2–r3 `10.0.0.4/31`, each a /31 (two addresses, both usable: Request for Comments (RFC) 3021). `lan0` is a dummy interface that stands in for each site's own network.

## Concepts for this lab

### Pre and post checks

The comparison only works if a snapshot holds **state that should change only on purpose**: which interfaces are up, which OSPF neighbors are Full, which BGP sessions are Established, and where each route points. It must leave out what changes on its own: uptimes, counters, timers. A snapshot with a session's uptime in it differs every time you take it, and a diff full of noise is a diff nobody reads.

Why compare state, when comparing the configuration before and after would be simpler? Because a configuration diff shows what you typed, and you already know that. The surprise is in what the routers worked out from it, together. One edited line on one router can move a route on another, where nobody typed anything, and only that router's state shows it.

The price is that a snapshot is blind to whatever it leaves out. Every field you drop to keep the diff quiet is a kind of change you have decided not to see, so the choice deserves the same care as the tests. It is also a picture of one moment: a session that dropped and came back between the two snapshots leaves no trace.

### Why the promise is written first

A change record here lists, before the change runs, every difference it should cause. Written first, the list is a prediction, and the network either agrees with it or doesn't. A list written after the change would only describe what happened.

If you can't say which routes will move, you have found that out before touching a router. The list has to be kept right: a promise that is too narrow fails a good change, and one that is too wide lets a bad change through.

### Where the state comes from

FRR prints most of its `show` commands as JavaScript Object Notation (JSON) when you add `json`. This lab reads four of them on each router, over Secure Shell (SSH), with Nornir:

| Command | What the snapshot keeps from it |
|---|---|
| `show interface json` | each interface: `up`, `down` (no carrier) or `admin down` (shut down in the configuration) |
| `show ip ospf neighbor json` | each OSPF neighbor's router ID: its state and the interface it is on (`Full eth2`) |
| `show bgp ipv4 unicast summary json` | each BGP peer's address: its session state (`Established`) |
| `show ip route json` | each prefix's selected route: how it was learned and where it points (`ospf 10.0.0.1 eth2`) |

The management ports (`eth0`, `eth1`) are left out: they are not part of the network under test.

### pytest

pytest runs every function whose name starts with `test_` in files named `test_*.py`, and a test fails when an `assert` in it is false; pytest then shows the values in the failing expression (pytest docs, "How to write and report assertions"). The run's **exit status** is 0 when every test passed and 1 when some failed, so a pipeline can act on it (pytest docs, "Exit codes").

A **fixture** is a function a test asks for by naming it as an argument; pytest runs it and hands the result in (pytest docs, "Fixtures"). `@pytest.mark.parametrize` runs one test once per value in a list, each as its own test with its own name, so a failure says which value failed (pytest docs, "How to parametrize"). The suite's command-line options (`--change`, `--before`, `--after`) are declared in `/root/ntest/conftest.py` with `pytest_addoption`, and a fixture reads them with `request.config.getoption()` (pytest reference, `pytest_addoption`).

Why one test per value, when a loop inside a single test would check the same things? A false assert ends the test function at that point, so a loop stops at the first bad router and says nothing about the ones after it. As separate tests, all of them run, and the report shows whether one router is wrong or every one of them. For someone deciding whether to roll back, that is a different message.

## Part 1 — A snapshot of every router

### The idea

Reading four commands on three routers is twelve SSH commands. Nornir runs them on all three at once, as `py-net-scale` did, and `state.py` keeps only what the table above says, keyed by router.

```show
title: One snapshot, three routers at once
text: Step through state.py reading the routers.
simplifies: "Each router's four show commands are drawn as one request and one reply."
simulate:
  - caption: "state.py asks Nornir to run read() on every host in group prod. The threaded runner starts all three together."
    send:
      - {path: [ctl, sw1, r1], label: "4 × vtysh … json", color: "#1c7ed6"}
      - {path: [ctl, sw1, r2], label: "4 × vtysh … json", color: "#1c7ed6"}
      - {path: [ctl, sw1, r3], label: "4 × vtysh … json", color: "#1c7ed6"}
  - caption: "Each router answers with JSON. read() throws away uptimes and counters and keeps the state."
    send:
      - {path: [r1, sw1, ctl], label: "JSON", color: "#2b8a3e"}
      - {path: [r2, sw1, ctl], label: "JSON", color: "#2b8a3e"}
      - {path: [r3, sw1, ctl], label: "JSON", color: "#2b8a3e"}
  - caption: "collect() files each router's state under its NetBox device name, and state.py writes snapshots/before.json."
```

**Predict.** r1 reaches the r2–r3 link `10.0.0.4/31` through r2 and through r3 at the same OSPF cost. What will its route look like in the snapshot?

**Task 1.** Write `/root/ntest/state.py` and take the snapshot from before any change:

```bash on:ctl
cd /root/ntest
cat > state.py <<'EOF'
"""state.py: what each router is doing right now, read over SSH with Nornir, as plain data a test can compare.

  python3 state.py before                 production's state, saved as snapshots/before.json
  python3 state.py before --target twin   the twin's, keyed by the NetBox device each twin router copies
"""
import argparse
import json
from pathlib import Path

from nornir import InitNornir
from nornir_netmiko.tasks import netmiko_send_command

MGMT = ("eth0", "eth1")      # management ports: not part of the network under test
SHOW = {                      # one FRR command per kind of state, each with JSON output
    "interfaces": "show interface json",
    "ospf": "show ip ospf neighbor json",
    "bgp": "show bgp ipv4 unicast summary json",
    "routes": "show ip route json",
}


def route_text(route):
    """One route as a short line: how it was learned, and where it points (BGP: the BGP next hop)."""
    hops = sorted((h.get("ip", "") + " " + h.get("interfaceName", "")).strip()
                  for h in route["nexthops"] if not h.get("resolver"))
    return route["protocol"] + " " + ", ".join(hops)


def link_state(iface):
    """up, down (no carrier), or admin down (shut down in the configuration)."""
    if iface.get("administrativeStatus") == "down":
        return "admin down"
    return iface.get("operationalStatus", "down")


def read(task):
    """Nornir task: run the four show commands on one router and keep only what describes its state."""
    raw = {}
    for name, command in SHOW.items():
        reply = task.run(task=netmiko_send_command, command_string=f"vtysh -c '{command}'")
        raw[name] = json.loads(reply.result)
    return {
        "interfaces": {name: link_state(i) for name, i in raw["interfaces"].items() if name not in MGMT},
        "ospf": {rid: n[0]["nbrState"].split("/")[0] + " " + n[0]["ifaceName"].split(":")[0]
                 for rid, n in raw["ospf"]["neighbors"].items()},
        "bgp": {peer: p["state"] for peer, p in raw["bgp"].get("peers", {}).items()},
        "routes": {prefix: route_text(r) for prefix, routes in raw["routes"].items() for r in routes
                   if r.get("selected") and r["protocol"] not in ("local", "kernel")
                   and not any(h.get("interfaceName") in MGMT for h in r["nexthops"])},
    }


def collect(target="prod"):
    """Every router of one network (prod or twin), keyed by the NetBox device it is or copies."""
    nr = InitNornir(config_file="/root/ntest/nornir/config.yaml")
    routers = nr.filter(filter_func=lambda h: h.has_parent_group(target))
    results = routers.run(task=read)
    if results.failed:
        raise RuntimeError("could not read " + ", ".join(f"{h} ({m.exception!r})" for h, m in results.failed_hosts.items()))
    return {nr.inventory.hosts[h]["device"]: multi.result for h, multi in sorted(results.items())}


if __name__ == "__main__":
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("name", help="the snapshot's name: snapshots/NAME.json")
    ap.add_argument("--target", choices=["prod", "twin"], default="prod")
    a = ap.parse_args()
    path = Path("/root/ntest/snapshots") / f"{a.name}.json"
    path.write_text(json.dumps(collect(a.target), indent=2, sort_keys=True) + "\n")
    print(f"{path}: " + ", ".join(f"{r} {len(s['routes'])} routes" for r, s in json.loads(path.read_text()).items()))
EOF
ntest-settle prod --up
python3 state.py before
python3 -m json.tool snapshots/before.json | head -30
```

| Line | What it does |
|---|---|
| `ntest-settle prod --up` | waits until every OSPF neighbor is Full, every session Established, and nothing has changed for a few seconds: a snapshot taken while the network converges records the convergence |
| `filter_func=lambda h: h.has_parent_group(target)` | only the hosts in group `prod` (or `twin`), from `nornir/hosts.yaml` (Nornir docs, filtering) |
| `if not h.get("resolver")` | a BGP route's JSON lists its BGP next hop and then the OSPF next hops that reach it; the snapshot keeps only the first, so an interior gateway protocol (IGP) change, such as an OSPF cost, doesn't touch every BGP route |
| `host["device"]` | the NetBox device this host is: `r1` for r1 now, and `r1` for t1 in the twin lab |
| `sort_keys=True` | the same state always gives the same file, so two snapshots can be compared line by line |

### What happened

```text
/root/ntest/snapshots/before.json: r1 8 routes, r2 8 routes, r3 8 routes
```

r1's entry has its four interfaces `up`, its two OSPF neighbors `Full eth2` and `Full eth3`, its two sessions `Established`, and eight routes. The Predict: `"10.0.0.4/31": "ospf 10.0.0.1 eth2, 10.0.0.3 eth3"`, two next hops at equal cost (equal-cost multipath, ECMP), sorted so the order never differs between snapshots. `172.16.3.0/24` reads `bgp 10.255.0.3`: r3's loopback, wherever OSPF sends packets to it.

```quiz
question: "A colleague wants each BGP session's uptime in the snapshot too, \"to see if it flapped\". What happens to the diff?"
choices:
  - text: "Every session shows as changed in every diff, so real changes drown in noise"
    correct: true
    why: "Uptime grows on its own. A pre/post diff only works on state that changes on purpose; a flap is better caught by the session's state, or a counter compared against a limit."
  - text: "Nothing: the diff ignores numbers"
    why: "The diff compares values, numbers included; that's how it sees a route's next hop change."
  - text: "The diff gets more accurate, because more is compared"
    why: "More fields is only better when each one is stable unless something really happened."
```

## Part 2 — The change, and the diff

### The idea

CHG-0470 adds the address `172.16.2.1/24` to r2's `lan0` in NetBox. This is North Works' control network; the record's title shortens its full name, supervisory control and data acquisition ([National Institute of Standards and Technology (NIST) glossary, "supervisory control and data acquisition"](https://csrc.nist.gov/glossary/term/supervisory_control_and_data_acquisition)). The template announces every `lan0` network in iBGP, so after the deploy r1 and r3 should learn `172.16.2.0/24` from r2. The change record says so, in its `expect:` list, in the form `router section key`:

```bash on:ctl
cat /root/ntest/changes/CHG-0470.yaml
```

`diff.py` walks both snapshots and prints every key whose value differs, as `router section key: before -> after`, with `-` for "not there".

```show
title: "CHG-0470: the new route reaches everyone"
text: Step through the deploy and the UPDATE r2 sends.
simplifies: "Only the iBGP UPDATE for 172.16.2.0/24 is drawn; the sessions run over OSPF routes, not straight across."
simulate:
  - caption: "change.py adds 172.16.2.1/24 to r2 lan0 in NetBox, renders r1–r3 and loads them. Only r2's configuration gains anything."
    send: [{path: [ctl, sw1, r2], label: "frr.conf for r2", color: "#1c7ed6"}]
  - caption: "r2's network statement finds 172.16.2.0/24 connected on lan0, and r2 announces it to both iBGP peers."
    send:
      - {from: r2, to: r1, label: "UPDATE 172.16.2.0/24", color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 172.16.2.0/24, NEXT_HOP: 10.255.0.2, LOCAL_PREF: 100}, tag: [NLRI, NEXT_HOP]}
      - {from: r2, to: r3, label: "UPDATE 172.16.2.0/24", color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 172.16.2.0/24, NEXT_HOP: 10.255.0.2, LOCAL_PREF: 100}, tag: [NLRI, NEXT_HOP]}
  - caption: "The post snapshot has one more route on each router. Everything else is as it was."
```

```show
title: "CHG-0470, read from the two snapshots"
text: "What diff.py printed after CHG-0470, router by router: the route to 172.16.2.0/24 before and after the change."
simplifies: "Only the keys that changed are rows; the other 8 routes per router, the interfaces, neighbors and sessions were the same in both snapshots."
scene:
  - {type: terminal, host: "root@ctl: /root/ntest", prompt: "#", from: "ntest-check-prepost, Task 2, README run"}
  - {type: table}
tables:
  "172.16.2.0/24 in each router's routes":
    columns: [router, before, after]
    rows:
      - [r1, "-", "?"]
      - [r2, "-", "?"]
      - [r3, "-", "?"]
simulate:
  - caption: "Before the change no router has the new LAN: the before snapshot has no such key, which diff.py prints as -."
  - caption: "change.py adds 172.16.2.1/24 to r2 lan0 in NetBox and loads the three rendered files."
    run:
      cmd: python3 change.py CHG-0470
      out: |
        CHG-0470: r2: route North Works' new SCADA LAN, 172.16.2.0/24
          NetBox: r2 lan0 172.16.2.1/24: added
        r1: loaded
        r2: loaded
        r3: loaded
  - caption: "After settling, the diff has three lines, one per router: r2 has the network on its LAN port (connected), r1 and r3 learned it over iBGP from r2's loopback. Nothing else moved."
    run:
      cmd: python3 diff.py before after
      out: |
        r1 routes 172.16.2.0/24: - -> bgp 10.255.0.2
        r2 routes 172.16.2.0/24: - -> connected lan0
        r3 routes 172.16.2.0/24: - -> bgp 10.255.0.2
      hl: {"connected lan0": ok, "bgp 10.255.0.2": ok}
    tables:
      "172.16.2.0/24 in each router's routes":
        set: [[r1, "-", "bgp via 10.255.0.2"], [r2, "-", "connected on lan0"], [r3, "-", "bgp via 10.255.0.2"]]
    mark: {"172.16.2.0/24 in each router's routes": {r1: ok, r2: ok, r3: ok}}
```

**Predict.** How many lines will `diff.py before after` print, and on which routers?

**Task 2.** Write `diff.py`, carry out CHG-0470, and take the post snapshot once the routers have settled:

```bash on:ctl
cd /root/ntest
cat > diff.py <<'EOF'
"""diff.py: what changed between two snapshots, one line per changed piece of state.

  python3 diff.py before after
"""
import json
import sys
from pathlib import Path


def load(name):
    return json.loads((Path("/root/ntest/snapshots") / f"{name}.json").read_text())


def differences(before, after):
    """Every (router, section, key) whose value differs, with the value before and after (None: not there)."""
    out = []
    for router in sorted(set(before) | set(after)):
        for section in sorted(set(before.get(router, {})) | set(after.get(router, {}))):
            old, new = before.get(router, {}).get(section, {}), after.get(router, {}).get(section, {})
            for key in sorted(set(old) | set(new)):
                if old.get(key) != new.get(key):
                    out.append((router, section, key, old.get(key), new.get(key)))
    return out


if __name__ == "__main__":
    for router, section, key, old, new in differences(load(sys.argv[1]), load(sys.argv[2])):
        print(f"{router} {section} {key}: {old or '-'} -> {new or '-'}")
EOF
python3 change.py CHG-0470
ntest-settle prod --up
python3 state.py after
python3 diff.py before after
```

`set(before) | set(after)` is the union of the two key sets: a key only one snapshot has (a route that appeared or vanished) is compared too.

### What happened

```text
CHG-0470: r2: route North Works' new SCADA LAN, 172.16.2.0/24
  NetBox: r2 lan0 172.16.2.1/24: added
r1: loaded
r2: loaded
r3: loaded
/root/ntest/snapshots/after.json: r1 9 routes, r2 9 routes, r3 9 routes
r1 routes 172.16.2.0/24: - -> bgp 10.255.0.2
r2 routes 172.16.2.0/24: - -> connected lan0
r3 routes 172.16.2.0/24: - -> bgp 10.255.0.2
```

Three lines, one per router, which answers the Predict. r2 has the network connected; r1 and r3 learned it from r2's loopback. No interface, neighbor or session moved, and no other route.

The deploy rendered all three routers and, this first time, loaded all three: no router had a file from `deploy.py` yet. Loading is safe even so, because `frr-reload.py` applies only the lines that differ from what FRR was running (FRR docs, "Reloading"), and on r1 and r3 nothing the snapshot sees moved. From now on a router whose rendered file is the same as last time is left alone: CHG-0471's deploy in Part 3 prints `r1: unchanged` and `r2: unchanged`.

```quiz
question: "You took the post snapshot one second after change.py returned, and the diff shows only r2's new route. What is the likeliest reason?"
choices:
  - text: "r1 and r3 hadn't received r2's UPDATE yet: the snapshot caught the network mid-change"
    correct: true
    why: "A post snapshot is only meaningful once the routers have settled; ntest-settle waits for that."
  - text: "The change only applies to r2"
    why: "The record itself promises a route on all three routers."
  - text: "diff.py skips BGP routes"
    why: "It compares every route the snapshot holds, BGP ones included."
```

## Part 3 — A test that fails on surprises

### The idea

Reading a diff by eye works for three lines. A suite does it every time: each changed key must be in the record's `expect:` list (**nothing unexpected**), and each promised key must have changed (**promise kept**). Parametrizing by router makes a failure say where.

CHG-0471 is next: route the reservoir's new camera LAN, `172.16.4.0/24`, on r3. Its work order was copied from a template for radio links, and the copy brought a second edit along: an OSPF cost of 100 on r3's `eth3`. OSPF sends traffic along the path whose interface costs add up lowest (RFC 2328 §16.1); every link here has cost 10, as `show ip ospf interface` on any router shows.

**Predict.** With r3–r2 at cost 100 out of r3, how does r3 reach r2's loopback now? Does r1 notice anything?

**Task 3.** Write `tests/test_change.py`, check CHG-0470 with it, then put CHG-0471 through the same pre/post routine, run the suite on it, and roll it back:

```bash on:ctl
cd /root/ntest
cat > tests/test_change.py <<'EOF'
"""test_change.py: a change may change what its record promises (expect:), and nothing else.

  pytest tests/test_change.py --change CHG-0470 --before before --after after
"""
from pathlib import Path

import pytest
import yaml

from diff import differences, load

ROUTERS = ["r1", "r2", "r3"]


@pytest.fixture(scope="module")
def changed(request):
    """The keys ("r1 routes 172.16.2.0/24") that differ between the two snapshots."""
    before, after = load(request.config.getoption("--before")), load(request.config.getoption("--after"))
    return {f"{r} {s} {k}": (old, new) for r, s, k, old, new in differences(before, after)}


@pytest.fixture(scope="module")
def promised(request):
    """The keys the change record says will change."""
    name = request.config.getoption("--change")
    record = yaml.safe_load((Path("/root/ntest/changes") / f"{name}.yaml").read_text())
    return set(record["expect"])


@pytest.mark.parametrize("router", ROUTERS)
def test_nothing_unexpected(router, changed, promised):
    surprises = {k: v for k, v in changed.items() if k.startswith(router + " ") and k not in promised}
    assert not surprises, f"{router} changed where the record promised nothing: {surprises}"


@pytest.mark.parametrize("router", ROUTERS)
def test_promise_kept(router, changed, promised):
    missing = {k for k in promised if k.startswith(router + " ") and k not in changed}
    assert not missing, f"{router} did not change as the record promised: {sorted(missing)}"
EOF
pytest -v tests/test_change.py --change CHG-0470 --junitxml=reports/CHG-0470.xml
python3 state.py before-0471
python3 change.py CHG-0471
ntest-settle prod --up
python3 state.py after-0471
pytest -q --tb=line tests/test_change.py --change CHG-0471 --before before-0471 --after after-0471 --junitxml=reports/CHG-0471.xml
python3 change.py CHG-0471 --revert
ntest-settle prod --up
```

| Line | What it does |
|---|---|
| `scope="module"` | each fixture runs once for the file, not once per test (pytest docs, "Fixture scopes") |
| `pythonpath = .` in `pytest.ini` | lets the test import `diff` from `/root/ntest` |
| `--tb=line` | one line per failure instead of the whole traceback (pytest docs, "Managing pytest's output") |
| `--junitxml=…` | also writes the results as a JUnit Extensible Markup Language (XML) report, the format continuous integration (CI) systems read |
| `--revert` | undoes the record's NetBox edits and deploys again |

```show
title: "CHG-0471: the cost nobody asked for"
text: Step through what the copied cost does to r3's choice.
simplifies: "Costs are OSPF's out of each router; only r3's path to r2's loopback is drawn."
start:
  ports: {"r3:eth3": {text: cost 10, tone: ok}, "r3:eth2": {text: cost 10, tone: ok}}
simulate:
  - caption: "Before: r3 reaches r2 straight over r2–r3, total cost 10."
    send: [{path: [r3, r2], label: "to 10.255.0.2", color: "#e8590c"}]
  - caption: "CHG-0471 sets cost 100 on r3 eth3. Straight across now costs 100; through r1 costs 10 + 10 = 20."
    ports: {"r3:eth3": {text: cost 100, tone: warn}}
  - caption: "r3 now sends to r2 through r1. The camera LAN works, every link and session is up, and a path changed that nobody asked to change."
    send: [{path: [r3, r1, r2], label: "to 10.255.0.2", color: "#e8590c"}]
```

```show
title: "CHG-0471: what the test says"
text: "The pre/post suite on CHG-0470, then on CHG-0471, as pytest printed it."
simplifies: "The two long FAILED lines are wrapped after each colon and comma, and r3's dictionary is cut as pytest's own output cut it."
scene: {type: terminal, host: "root@ctl: /root/ntest", prompt: "#", from: "ntest-check-prepost, Task 3, README run"}
simulate:
  - caption: "CHG-0470 changed exactly what its record promised, on each router: six tests, six passes."
    run:
      cmd: pytest -v tests/test_change.py --change CHG-0470
      out: 6 passed in 0.01s
      hl: {"6 passed": ok}
  - caption: "CHG-0471 kept its promise, the camera LAN on all three routers, and still fails on r1: r1 lost one of its two equal paths to the r2–r3 link (10.0.0.4/31), which nobody asked for."
    run:
      cmd: pytest -q --tb=line tests/test_change.py --change CHG-0471 --before before-0471 --after after-0471
      out: |
        FAILED tests/test_change.py::test_nothing_unexpected[r1] - AssertionError:
          r1 changed where the record promised nothing:
            {'r1 routes 10.0.0.4/31': ('ospf 10.0.0.1 eth2, 10.0.0.3 eth3', 'ospf 10.0.0.1 eth2')}
      hl: {"test_nothing_unexpected[r1]": bad}
  - caption: "And on r3: its route to r2's loopback now goes out eth2, through r1, instead of straight out eth3. Every link and session is up; only the question \"did anything change that wasn't promised?\" catches it."
    run:
      out: |
        FAILED tests/test_change.py::test_nothing_unexpected[r3] - AssertionError:
          r3 changed where the record promised nothing:
            {'r3 routes 10.0.0.0/31': ...,
             'r3 routes 10.255.0.2/32': ('ospf 10.0.0.4 eth3', 'ospf 10.0.0.2 eth2')}
        2 failed, 4 passed
      hl: {"test_nothing_unexpected[r3]": bad, "2 failed, 4 passed": warn}
```

### What happened

```text
6 passed in 0.01s
...
FAILED tests/test_change.py::test_nothing_unexpected[r1] - AssertionError: r1 changed where the record promised nothing: {'r1 routes 10.0.0.4/31': ('ospf 10.0.0.1 eth2, 10.0.0.3 eth3', 'ospf 10.0.0.1 eth2')}
FAILED tests/test_change.py::test_nothing_unexpected[r3] - AssertionError: r3 changed where the record promised nothing: {'r3 routes 10.0.0.0/31': ..., 'r3 routes 10.255.0.2/32': ('ospf 10.0.0.4 eth3', 'ospf 10.0.0.2 eth2')}
2 failed, 4 passed
```

CHG-0470 passed all six tests. CHG-0471 kept its promise (the camera LAN reached all three routers) and failed anyway, on r1 and r3: r3 now reaches r2 through r1, and r1 lost one of its two equal paths to the r2–r3 link, because going through r3 now adds r3's cost of 100. That answers the Predict.

Nothing is down, so a test that only asked "is everything up?" would have passed. The pre/post suite failed because it asks a different question: did anything change that the record didn't promise? After `--revert`, `diff.py before-0471` against a fresh snapshot is empty again.

```quiz
question: "CHG-0471's author says: just add the two r3 route changes and r1's to expect:, and the test passes. What is wrong with that?"
choices:
  - text: "The cost change was never wanted; listing it makes the test bless a mistake instead of catching it"
    correct: true
    why: "expect: is the author's statement of intent. Adding what happened, after the fact, turns a test of the change into a record of it."
  - text: "Nothing: expect: should always match the diff"
    why: "The diff is what happened; expect: is what should happen. The test exists for the moments they differ."
  - text: "pytest can't read more than three expected keys"
    why: "The list can be any length; the problem is what goes in it."
```

## Summary

- A pre/post check records the network's state before and after a change and compares the two. Every difference is something the change was meant to do, or a surprise.
- A snapshot holds only state that should change on purpose. Uptimes, counters and timers stay out, and the snapshot is blind to whatever you leave out.
- Comparing state shows what the routers worked out together, which a configuration diff can't: one edited line on one router can move a route on another.
- The change record lists what should change before the change runs, so the list is a prediction. Adding differences afterward makes the test bless a mistake.
- A post snapshot means something only once the routers have settled.
- You built a snapshot tool, a diff tool and a test suite with two tests per router: nothing unexpected changed, and every promise was kept.
- CHG-0470 passed all six tests. CHG-0471 kept its promise and still failed, because a copied OSPF cost moved paths nobody asked to move, while every link and session stayed up.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Pre snapshot and post snapshot | the network's state recorded just before a change and just after it | Pre and post checks |
| Diff | every piece of state whose value differs between two snapshots, one line each | Part 2 — The change, and the diff |
| Change record | the file that holds a change's edits in NetBox and the differences it should cause | Why the promise is written first |
| Expect list | the differences a change promises, written before the change runs | Why the promise is written first |
| Settled | every neighbor Full, every session Established, and nothing changed for a few seconds | Part 1 — A snapshot of every router |
| Fixture | a function a test asks for by naming it as an argument; pytest runs it and hands the result in | pytest |
| Parametrize | running one test once per value in a list, each with its own name | pytest |
| Exit status | 0 when every test passed, 1 when some failed, so a pipeline can act on it | pytest |
| Nothing unexpected | the test that every changed key is in the change's expect list | Part 3 — A test that fails on surprises |
| Promise kept | the test that every promised key did change | Part 3 — A test that fails on surprises |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check ntest-check-prepost
```

## Security lens

- The snapshot tool logs in to every router with ctl's key. Whoever can change `state.py`, or what Nornir runs, can run any command there: keep the test code under the same review as the configuration.
- Read-only checks deserve a read-only account; `netops` here can also load configurations. A separate account limited to `show` commands would make a compromised test harmless.
- A surprise in the diff can be an intruder's change as well as a mistake: comparing snapshots on a schedule, not only around changes, notices both.

## Further consideration

1. The snapshot keeps the BGP next hop, not the IGP path to it. Which failures does that hide, and how would you catch them without making every IGP change touch every BGP route?
2. A large network has thousands of routes, and a change in one region legitimately moves routes everywhere. How would you write `expect:` so it stays readable: prefixes, patterns, or limits ("no route lost, at most N moved")?

## Reference

- [pytest, How to write and report assertions](https://docs.pytest.org/en/stable/how-to/assert.html): plain `assert` and assertion introspection (Concepts)
- [NIST glossary: supervisory control and data acquisition](https://csrc.nist.gov/glossary/term/supervisory_control_and_data_acquisition): the full name of SCADA (Part 2)
- [pytest, Exit codes](https://docs.pytest.org/en/stable/reference/exit-codes.html): 0 all passed, 1 some failed (Concepts)
- [pytest, Fixtures](https://docs.pytest.org/en/stable/how-to/fixtures.html): requesting fixtures, fixture scopes (Concepts, Part 3)
- [pytest, How to parametrize](https://docs.pytest.org/en/stable/how-to/parametrize.html): one test per value (Part 3)
- [pytest reference, pytest_addoption](https://docs.pytest.org/en/stable/reference/reference.html#pytest.hookspec.pytest_addoption): the suite's own options and `config.getoption` (Concepts)
- [pytest, Managing pytest's output](https://docs.pytest.org/en/stable/how-to/output.html): `--tb=line` and the JUnit XML report (Part 3)
- [Nornir, Filtering deep dive](https://nornir.readthedocs.io/en/latest/howto/filtering_deep_dive.html): `has_parent_group` and filter functions (Part 1)
- [FRR, Reloading](https://docs.frrouting.org/en/latest/frr-reload.html): frr-reload.py applies the delta between running and intended configuration (Part 2)
- [RFC 2328 §16.1](https://www.rfc-editor.org/rfc/rfc2328.html#section-16): OSPF's shortest-path calculation, costs added along the path (Part 3)
- [FRR OSPF, ip ospf cost](https://docs.frrouting.org/en/latest/ospfd.html#clicmd-ip-ospf-cost-1-65535): the interface cost the copied edit set (Part 3)
- [JSNAPy on GitHub](https://github.com/Juniper/jsnapy): Junos Snapshot Administrator in Python; runtime snapshots, and test cases run against pre and post snapshots (Introduction)
- [RFC 3535 §3](https://www.rfc-editor.org/rfc/rfc3535.html#section-3): operator requirements 8 and 10, consistency checks over time and text tools such as diff (Introduction)
- [RFC 3021](https://www.rfc-editor.org/rfc/rfc3021.html): /31 prefixes on point-to-point links (Scenario)
