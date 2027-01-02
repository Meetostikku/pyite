# Intent tests generated from the source of truth

## Introduction

**Where the module stands.** `ntest-primer` tells the module's story, and `ntest-check-prepost` compared the
network before and after one change. A pre/post check belongs to that change. This lab tests something that
outlives every change: what the network is for.

**What it is, and the problem it solves.** An **intent** is what the network must do, said without saying how: "r1 and r2 are Open Shortest Path First (OSPF) neighbors over their cable", "every router reaches every loopback". A configuration is one way to make that true. Testing the configuration ("does r1's file say `ip ospf area 0.0.0.0` on eth2?") checks that the instruction was given; testing the intent checks that it worked. A neighbor can be configured on both ends and still not come up.

**Where it came from.** The word "intent" comes from research on networks that run themselves, and the
Internet Research Task Force pinned it down in Request for Comments (RFC) 9315 in 2022; the primer's section
on config tests and intent tests tells that story. This lab takes the half of it that needs no
self-running network: checking that the network still does what its design says.

**Where this lab fits.** It is the second lab of the `ntest-check` series, on the same Kestrel Water network
as `ntest-check-prepost`. Its suite is generated from the design in NetBox, so it grows when the design
does. `ntest-check-twin` next runs this suite and the pre/post one on a copy of the network first.

## Before you start

- `ntest-check-prepost`: `state.py`, the snapshot it reads from each router, and pytest fixtures and parametrize.
- `sot-nb-load`: NetBox's devices, interfaces, cables and Internet Protocol (IP) addresses, and pynetbox, its Python client library ([pynetbox on GitHub](https://github.com/netbox-community/pynetbox)).
- This module's primer reading: config tests against intent tests, and why a suite is generated from the source of truth.

You should also know what an OSPF neighbor in the Full state, a router ID and an Established BGP (Border Gateway Protocol) session are.

## Scenario

The pre/post suite answers "what did this change do?". It can't answer "is the network what it should be?": a snapshot taken on a broken network makes a fine "before". Kestrel Water's design is in NetBox, so the team wants tests written from the design itself: one per cable, neighbor, session and loopback, regenerated whenever NetBox changes. CHG-0470 is in production; CHG-0472, a security tidy-up on r2, is waiting.

The routers run OSPF on every link, all in area 0.

| Node | Role | Loopback | Links |
|---|---|---|---|
| `r1` | FRRouting (FRR) 10.4, North Works, core | `10.255.0.1/32` | `eth2` to r2, `eth3` to r3 |
| `r2` | FRR 10.4, North Works, core | `10.255.0.2/32` | `eth2` to r1, `eth3` to r3; `eth4` spare |
| `r3` | FRR 10.4, South Reservoir, edge | `10.255.0.3/32` | `eth2` to r1, `eth3` to r2 |
| `ctl` | the controller, `/root/ntest` | | `eth1` `192.168.0.10/24` on the management local area network (LAN); NetBox at `http://netbox` |

## Concepts for this lab

### Intent, not configuration

Intent also outlives the change that delivered it. RFC 9315, the Internet Research Task Force's paper on intent, says it is not something to "set and forget": it is expected to stay in effect over time, unless stated otherwise. A network can meet its intent on Monday and slip away from it by Friday, through a later change that nobody connected with it, and the RFC calls that **intent drift** ([RFC 9315 §5](https://www.rfc-editor.org/rfc/rfc9315.html#section-5)).

That is the practical difference between this suite and the pre/post one. A pre/post check belongs to one change and is finished when the change is. An intent test belongs to the design, so the same suite can run after any change, or on a quiet night when there was none.

### Generated, not written

Writing those tests by hand means writing the design twice: once in NetBox, once in the tests, and keeping them in step forever. Instead, `gen_intents.py` reads NetBox and writes the intents to `tests/intents.yaml`; the tests read that file. Add a cable in NetBox, run the generator, and the suite grows by one link test and two neighbor tests.

| NetBox holds | Intents generated |
|---|---|
| a **cable** between two routers' interfaces, status connected | the link is up on both ends; each end has the other as an OSPF neighbor, Full, on that interface |
| each router's **IP address on `lo`**, a /32 | its router ID, so the neighbor tests know whom to expect |
| the **config context** `kestrel-routing`: `bgp: {asn: 65000}` for both router roles | every router has an Established internal Border Gateway Protocol (iBGP) session to every other router's loopback |
| the routers themselves | every router can ping every other router's loopback, from its own |

A **config context** is JavaScript Object Notation (JSON) data NetBox attaches to devices by role, site or other criteria; the device's own **local context data** is merged on top and wins (NetBox docs, "Configuration Context Data"). The deploy tool reads OSPF costs and authentication from it too.

The generator takes routers with a router role and the status **active**. A device NetBox marks as offline, planned or being decommissioned isn't expected to answer, so it gets no intents.

Generating tests is a trade. What you gain is that nobody has to remember to write a test. What you give up is a second source. Tests generated from NetBox take its word for everything, so they can't show that NetBox itself is wrong. They answer "does the network match the record?", and somebody still has to ask whether the record is right.

### One test per intent

`@pytest.mark.parametrize` turns the list of intents into tests, and its `ids=` function names each one: `test_link_up[r1:eth2-r2:eth2]`, `test_bgp_session[r3-r1]`. A failure then reads as the broken intent. All the tests share one read of the network: a **session-scoped** fixture runs `state.py`'s `collect()` once per run and every test looks things up in its result (pytest docs, "Fixture scopes").

Sharing one read does more than save time. Every test judges the same picture of the network, so two results can't disagree only because something changed between two logins.

The cost is that all the tests now depend on that one read. If it fails, because a router can't be reached for example, pytest doesn't try the tests that need it and reports each as an **error** instead of a failure. Its documentation draws the line clearly: an error means the test "couldn't even be attempted" ([pytest, "Fixture errors"](https://docs.pytest.org/en/stable/explanation/fixtures.html#fixture-errors)). When you see errors, look at the collection first. They say nothing yet about the intents.

## Part 1 — The intents, from NetBox

### The idea

```show
title: From NetBox's design to intents.yaml
text: "gen_intents.py's run, and the shape of the file it wrote: four kinds of intent, one entry per fact of the design."
simplifies: "The outline shows the first entry of each kind; the counts are the generator's own line. Values from a Dec 21 run of the lab."
scene:
  - {type: terminal, host: "root@ctl: /root/ntest", prompt: "#", from: "ntest-check-intent, Task 1 (Dec 21 run)"}
  - type: tree
    from: "ntest-check-intent, tests/intents.yaml (Dec 21 run)"
    nodes:
      - {id: file, label: tests/intents.yaml}
      - {id: links, parent: file, label: "links: 3", hidden: true}
      - {id: l1, parent: links, label: "r1 eth2 – r2 eth2", hidden: true}
      - {id: ospf, parent: file, label: "ospf: 6", hidden: true}
      - {id: o1, parent: ospf, label: "r1 eth2 sees r2", hidden: true}
      - {id: bgp, parent: file, label: "bgp: 6", hidden: true}
      - {id: b1, parent: bgp, label: "r1 to r2 10.255.0.2", hidden: true}
      - {id: lb, parent: file, label: "loopbacks: 6", hidden: true}
      - {id: p1, parent: lb, label: "r1 pings r2's loopback", hidden: true}
simulate:
  - caption: "The generator asks NetBox for the active routers, their loopbacks, the cables between them and their config context, then writes the file and counts what it wrote."
    run:
      cmd: python3 gen_intents.py
      out: "/root/ntest/tests/intents.yaml: 3 links, 6 ospf, 6 bgp, 6 loopbacks"
      hl: {"3 links, 6 ospf, 6 bgp, 6 loopbacks": ok}
  - caption: "Three cables: three link intents, each with its two ends. r2's eth4 has no cable, so it gives none."
    add: [links, l1]
    run:
      cmd: head -20 tests/intents.yaml
      out: |
        # written by gen_intents.py from NetBox: run it again, don't edit this
        links:
        - a: r1
          a_if: eth2
          b: r2
          b_if: eth2
  - caption: "Each cable gives two OSPF intents, one per end: the router, its interface, the neighbor it must see, and that neighbor's router ID."
    add: [ospf, o1]
    run:
      out: |
        ospf:
        - router: r1
          interface: eth2
          neighbor: r2
          neighbor_id: 10.255.0.2
  - caption: "Every router has bgp in its config context, so every ordered pair is a session to test and a ping to make: 3 × 2 = 6 of each."
    add: [bgp, b1, lb, p1]
```

**Predict.** r2 has a fourth interface in NetBox, `eth4`, with no cable. How many intents does it produce?

**Task 1.** Write `/root/ntest/gen_intents.py` and run it:

```bash on:ctl
cd /root/ntest
cat > gen_intents.py <<'EOF'
"""gen_intents.py: turn NetBox's design into the intents the network must meet, written to tests/intents.yaml.

Each intent is one sentence the network must make true, with the data to check it:
  links       every cable between two routers: both interfaces up
  ospf        on each end of every cable: the router on the other end is an OSPF neighbor, Full
  bgp         every router: an Established iBGP session to every other router's loopback
  loopbacks   every router: every other router's loopback answers a ping
"""
import os
from itertools import permutations
from pathlib import Path

import pynetbox
import yaml

nb = pynetbox.api(os.environ["NETBOX_URL"], token=os.environ["NETBOX_TOKEN"])
routers = {d.name: d for d in nb.dcim.devices.filter(role=["core-router", "edge-router"], status="active")}
loopback = {ip.assigned_object.device.name: ip.address.split("/")[0]
            for ip in nb.ipam.ip_addresses.filter(device=list(routers), interface="lo")
            if ip.address.endswith("/32")}

links = []
for cable in nb.dcim.cables.filter(device=list(routers), status="connected"):
    a, b = cable.a_terminations[0], cable.b_terminations[0]
    if a.device.name in routers and b.device.name in routers:
        links.append({"a": a.device.name, "a_if": a.name, "b": b.device.name, "b_if": b.name})
links.sort(key=lambda l: (l["a"], l["a_if"]))

ospf = []
for l in links:
    ospf.append({"router": l["a"], "interface": l["a_if"], "neighbor": l["b"], "neighbor_id": loopback[l["b"]]})
    ospf.append({"router": l["b"], "interface": l["b_if"], "neighbor": l["a"], "neighbor_id": loopback[l["a"]]})

pairs = list(permutations(sorted(loopback), 2))          # every (router, other router), both ways round
bgp = [{"router": r, "peer": p, "address": loopback[p]}
       for r, p in pairs if "bgp" in routers[r].config_context and "bgp" in routers[p].config_context]
loopbacks = [{"router": r, "target": t, "address": loopback[t], "source": loopback[r]} for r, t in pairs]

intents = {"links": links, "ospf": ospf, "bgp": bgp, "loopbacks": loopbacks}
out = Path("/root/ntest/tests/intents.yaml")
out.write_text("# written by gen_intents.py from NetBox: run it again, don't edit this\n" +
               yaml.safe_dump(intents, sort_keys=False))
print(f"{out}: " + ", ".join(f"{len(v)} {k}" for k, v in intents.items()))
EOF
python3 gen_intents.py
head -20 tests/intents.yaml
```

| Line | What it does |
|---|---|
| `filter(role=[…], status="active")` | NetBox's own filter: only active routers come back |
| `interface="lo"` | IP addresses NetBox assigns to an interface named `lo` on those devices |
| `cable.a_terminations[0]` | the interface at one end of the cable; a NetBox cable can join several terminations per end (NetBox 4) |
| `permutations(…, 2)` | every ordered pair: (r1, r2) and (r2, r1) are both tested, since a session or a ping can work one way and not the other |

### What happened

```text
/root/ntest/tests/intents.yaml: 3 links, 6 ospf, 6 bgp, 6 loopbacks
```

Twenty-one intents from three devices, three cables and one config context. r2's `eth4` produced none, which answers the Predict: an interface with no cable has nothing to be up for. The file starts with a warning not to edit it, because the next run overwrites it: the design lives in NetBox.

```quiz
question: "Someone adds a fourth router to NetBox, cables it to r3, and gives it a loopback. Without touching any test code, how many more intents does the generator write?"
choices:
  - text: "1 link, 2 OSPF, 6 BGP and 6 loopback intents: 15"
    correct: true
    why: "One cable gives one link and two neighbor intents; four routers make 12 ordered pairs instead of 6, so 6 more sessions and 6 more pings."
  - text: "None until someone writes tests for the new router"
    why: "That is the point of generating them: the tests follow the design."
  - text: "Just 3, for the new cable"
    why: "The full iBGP mesh and the pings grow with every router added, not only with its cable."
```

## Part 2 — A test per intent

### The idea

Each kind of intent gets one test function, parametrized by its list. The `state` fixture reads every router once; the `pings` fixture runs all the pings, each router pinging from its own loopback (`ping -I`), so the reply has to come back over the routed network and not over the management LAN. The `--target` option, declared in `conftest.py`, says which network: production now, the twin in the next lab.

```show
title: The suite's run on production
text: "Run the suite while this card is live: one SSH login per router for the state, then one for the pings."
live:
  link: ctl:eth1
  filter: SSH
```

```show
title: "21 intents, 21 named tests"
text: "test_intent.py's run on production: one test per intent, each named after the intent it checks."
simplifies: "The 21 lines are cut to the first of each kind; the percentages are pytest's own. A Dec 21 run of the lab."
scene: {type: terminal, host: "root@ctl: /root/ntest", prompt: "#", from: "ntest-check-intent, Task 2 (Dec 21 run)"}
simulate:
  - caption: "pytest collects 21 tests from four parametrized functions. The ids come from intents.yaml."
    run:
      cmd: pytest -v tests/test_intent.py --junitxml=reports/prod.xml
      out: collecting ... collected 21 items
  - caption: "Links and OSPF neighbors: the state fixture read every router once, and each test looks its intent up in that one read."
    run:
      out: |
        tests/test_intent.py::test_link_up[r1:eth2-r2:eth2] PASSED               [  4%]
        tests/test_intent.py::test_ospf_neighbor[r1:eth2-r2] PASSED              [ 19%]
      hl: {"PASSED": ok}
  - caption: "Sessions and pings: the pings fixture ran every ping, each from the router's own loopback, so the reply has to come back over the routed links."
    run:
      out: |
        tests/test_intent.py::test_bgp_session[r1-r2] PASSED                     [ 47%]
        tests/test_intent.py::test_loopback_reachable[r1->r2] PASSED             [ 76%]
      hl: {"PASSED": ok}
  - caption: "All green, in under four seconds: two logins per router, however many intents."
    run:
      out: "============================== 21 passed in 3.65s =============================="
      hl: {"21 passed": ok}
```

**Predict.** The suite has 21 tests. How many times does it log in to r1?

**Task 2.** Write `tests/test_intent.py` and run it on production with a report:

```bash on:ctl
cd /root/ntest
cat > tests/test_intent.py <<'EOF'
"""test_intent.py: one test per intent in intents.yaml. A test's name says which intent it checks.

  pytest tests/test_intent.py                  production
  pytest tests/test_intent.py --target twin    the twin
"""
from pathlib import Path

import pytest
import yaml
from nornir import InitNornir
from nornir_netmiko.tasks import netmiko_send_command

from state import collect

INTENTS = yaml.safe_load((Path(__file__).parent / "intents.yaml").read_text())


@pytest.fixture(scope="session")
def target(request):
    return request.config.getoption("--target")


@pytest.fixture(scope="session")
def state(target):
    """Every router's state, read once for the whole run."""
    return collect(target)


@pytest.fixture(scope="session")
def pings(target):
    """Ping every loopback intent from its router, all routers at once: {(router, address): answered}."""
    def ping_all(task):
        mine = [i for i in INTENTS["loopbacks"] if i["router"] == task.host["device"]]
        out = {}
        for i in mine:
            reply = task.run(task=netmiko_send_command,
                             command_string=f"ping -c 2 -W 1 -I {i['source']} {i['address']}")
            out[(i["router"], i["address"])] = " 0% packet loss" in reply.result
        return out
    nr = InitNornir(config_file="/root/ntest/nornir/config.yaml")
    results = nr.filter(filter_func=lambda h: h.has_parent_group(target)).run(task=ping_all)
    answered = {}
    for multi in results.values():
        answered.update(multi.result or {})
    return answered


@pytest.mark.parametrize("link", INTENTS["links"], ids=lambda l: f"{l['a']}:{l['a_if']}-{l['b']}:{l['b_if']}")
def test_link_up(state, link):
    for router, iface in ((link["a"], link["a_if"]), (link["b"], link["b_if"])):
        assert state[router]["interfaces"].get(iface) == "up", f"{router} {iface} is not up"


@pytest.mark.parametrize("n", INTENTS["ospf"], ids=lambda n: f"{n['router']}:{n['interface']}-{n['neighbor']}")
def test_ospf_neighbor(state, n):
    seen = state[n["router"]]["ospf"].get(n["neighbor_id"], "none")
    assert seen == f"Full {n['interface']}", f"{n['router']} sees {n['neighbor']} ({n['neighbor_id']}) as: {seen}"


@pytest.mark.parametrize("s", INTENTS["bgp"], ids=lambda s: f"{s['router']}-{s['peer']}")
def test_bgp_session(state, s):
    seen = state[s["router"]]["bgp"].get(s["address"], "no session")
    assert seen == "Established", f"{s['router']} to {s['peer']} ({s['address']}): {seen}"


@pytest.mark.parametrize("lb", INTENTS["loopbacks"], ids=lambda lb: f"{lb['router']}->{lb['target']}")
def test_loopback_reachable(pings, lb):
    assert pings.get((lb["router"], lb["address"])), f"{lb['router']} gets no answer from {lb['target']} ({lb['address']})"
EOF
pytest -v tests/test_intent.py --junitxml=reports/prod.xml
```

Each assertion's message says what was seen, not only that it was wrong: `r3 sees r2 (10.255.0.2) as: none` tells the reader more than `assert False`.

### What happened

```text
tests/test_intent.py::test_link_up[r1:eth2-r2:eth2] PASSED
tests/test_intent.py::test_link_up[r1:eth3-r3:eth2] PASSED
...
tests/test_intent.py::test_loopback_reachable[r3->r2] PASSED
21 passed in 3.6s
```

Twenty-one named tests, all green. The suite logged in to r1 twice, once for `state` and once for `pings`, which answers the Predict: a session fixture runs once however many tests use it, so the run's cost grows with the routers, not with the intents. The JUnit Extensible Markup Language (XML) report in `reports/prod.xml` holds the same results for a pipeline to read; `ntest-report reports/prod.xml` prints it as a table.

```quiz
question: "Why does each router ping from its own loopback (-I) instead of from ctl?"
choices:
  - text: "So the reply must travel over the routed links; from ctl it would cross the management LAN, which isn't the network under test"
    correct: true
    why: "The intent is that the routers reach each other's loopbacks. Pinging from the loopback makes both the request and the reply use routes OSPF built."
  - text: "Because ctl has no ping command"
    why: "ctl has ping; it just isn't on the routed network."
  - text: "To make the pings faster"
    why: "Speed has nothing to do with it; the path does."
```

## Part 3 — A bad change, named

### The idea

CHG-0472 is a security tidy-up: turn off r2's unused port `eth4`. Unused ports that are left on are a way in. The record's NetBox edit, though, names a different interface. Run the suite on the network the change leaves behind and let the test names say what broke.

**Predict.** Once CHG-0472 is live, which of the 21 tests fail, and do r2 and r3 still reach each other's loopbacks?

**Task 3.** Carry out CHG-0472, run the intent suite with a report, then revert it and run the suite green again:

```bash on:ctl
cd /root/ntest
cat changes/CHG-0472.yaml
python3 change.py CHG-0472
ntest-settle prod
pytest -q --tb=line tests/test_intent.py --junitxml=reports/CHG-0472.xml
python3 change.py CHG-0472 --revert
ntest-settle prod --up
pytest -q tests/test_intent.py --junitxml=reports/prod.xml
ntest-report reports/CHG-0472.xml reports/prod.xml
```

```show
title: "CHG-0472: the wrong port"
text: Step through what turning off r2 eth3 does.
simplifies: "OSPF drops the neighbor as soon as the interface goes down; the dead interval only matters when hellos stop on a link that stays up."
simulate:
  - caption: "The record's edit disables r2 eth3 in NetBox. The deploy renders shutdown on it; r3 eth3 loses carrier with it."
    links: {"r2:eth3": down}
    ports: {"r2:eth3": {text: admin down, tone: bad}, "r3:eth3": {text: down, tone: bad}}
  - caption: "r2 and r3 drop each other as OSPF neighbors on eth3. The iBGP session between their loopbacks stays up: OSPF finds the path through r1."
    send: [{path: [r2, r1, r3], label: "iBGP keepalive", color: "#1c7ed6"}]
  - caption: "The suite fails three tests, the link and its two neighbors, and passes eighteen: sessions and pings still work."
```

```show
title: "CHG-0472, named by the tests"
text: "The intent suite on the network CHG-0472 left behind: each failure names one broken intent."
simplifies: "pytest's --tb=line output, each FAILED line wrapped after AssertionError:, with the 18 passing tests counted in the last line only."
scene: {type: terminal, host: "root@ctl: /root/ntest", prompt: "#", from: "ntest-check-intent, Task 3, README run"}
simulate:
  - caption: "The cable r2 eth3 – r3 eth3 should be up on both ends: r2's end is down. The change turned off the wrong port."
    run:
      cmd: pytest -q --tb=line tests/test_intent.py
      out: |
        FAILED tests/test_intent.py::test_link_up[r2:eth3-r3:eth3] - AssertionError:
          r2 eth3 is not up
      hl: {"test_link_up[r2:eth3-r3:eth3]": bad}
  - caption: "With the link down, the two neighbor intents on it fail too: neither router sees the other on eth3 (\"none\")."
    run:
      out: |
        FAILED tests/test_intent.py::test_ospf_neighbor[r2:eth3-r3] - AssertionError:
          r2 sees r3 (10.255.0.3) as: none
        FAILED tests/test_intent.py::test_ospf_neighbor[r3:eth3-r2] - AssertionError:
          r3 sees r2 (10.255.0.2) as: none
      hl: {"as: none": bad}
  - caption: "Everything else passes, sessions and pings included: the triangle routes around the dead link through r1. Only the link and neighbor tests show that the redundancy is gone."
    run:
      out: 3 failed, 18 passed
      hl: {"18 passed": warn}
```

### What happened

```text
FAILED tests/test_intent.py::test_link_up[r2:eth3-r3:eth3] - AssertionError: r2 eth3 is not up
FAILED tests/test_intent.py::test_ospf_neighbor[r2:eth3-r3] - AssertionError: r2 sees r3 (10.255.0.3) as: none
FAILED tests/test_intent.py::test_ospf_neighbor[r3:eth3-r2] - AssertionError: r3 sees r2 (10.255.0.2) as: none
3 failed, 18 passed
```

Three failures, all about the r2–r3 cable, and they name it: nobody has to read a routing table to know where to look. Every session and every ping passed, which answers the Predict: the triangle routed around the dead link. That is why the link and neighbor intents exist next to the reachability ones. A redundant network hides a lost link from anyone who only tests reachability, until the second link fails too.

The CHG-0472 record's `expect: []` promised no change at all, so the pre/post suite from `ntest-check-prepost` would have failed it too. The two kinds of test agree here; they won't always.

```quiz
question: "After CHG-0472, all six loopback pings pass. Why is that not good news?"
choices:
  - text: "The network has lost its redundancy: one more failure on r1's links and sites are cut off, and only the link and neighbor tests show it"
    correct: true
    why: "Reachability over a redundant design survives the first failure, so it can't tell a healthy network from one running on its last path."
  - text: "The pings are wrong; they should fail"
    why: "They're right: the loopbacks really are reachable, through r1."
  - text: "It is good news; the suite should pass"
    why: "The design says the r2–r3 cable is connected; the network no longer uses it."
```

## Summary

- An intent says what the network must do, without saying how. Testing the configuration checks that an instruction was given, and testing the intent checks that it worked.
- An intent test belongs to the design, not to one change, so the same suite can run after any change or on a quiet night.
- You generated 21 intents from NetBox: three links, six OSPF neighbors, six iBGP sessions and six loopback pings. When NetBox gains a cable or a router, the next run of the generator adds its tests.
- Tests generated from NetBox take its word for everything, so they can't show that NetBox itself is wrong.
- Each intent is its own named test, so a failure reads as the broken intent. All the tests share one read of the network.
- An error in pytest means a test couldn't be attempted. A failure means it ran and the answer was wrong.
- CHG-0472 turned off the wrong port, and three tests failed, all naming the r2–r3 cable. Every session and ping still passed, because the triangle routed around the dead link.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Intent | what the network must do, said without saying how | Intent, not configuration |
| Intent drift | a network slipping away from its intent over time, through later changes | Intent, not configuration |
| Generator | the script that reads NetBox and writes the list of intents the tests read | Generated, not written |
| Config context | data NetBox attaches to devices by role, site or other criteria | Generated, not written |
| Local context data | a device's own data, merged on top of its config context, where it wins | Generated, not written |
| Session-scoped fixture | a fixture that runs once per run, however many tests use it | One test per intent |
| Error (pytest) | a test that couldn't even be attempted, because something it needs failed | One test per intent |
| Target option | the option that says which network the suite reads: production or the twin | Part 2 — A test per intent |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check ntest-check-intent
```

## Security lens

- NetBox now decides what the tests expect. Whoever can edit NetBox can make a broken network pass, for example by marking a cable planned: protect NetBox's write tokens like router passwords, and keep its change log.
- A suite that stays green is also a defense: turning off a port or a neighbor without a NetBox change shows up as a failed intent at the next run. Run it on a schedule, not only around changes.
- Unused ports off (what CHG-0472 meant to do) is good hardening; the suite is what makes a slip in it visible within minutes.

## Further consideration

1. The generator trusts NetBox completely. What happens to the suite if NetBox itself is wrong, a cable recorded that was never installed? Which test would tell you NetBox, not the network, is the problem?
2. With 200 routers, the full iBGP mesh means 39,800 session tests and as many pings. Which intents would you keep, sample or change (route reflectors, pings from a few vantage points)?

## Reference

- [NetBox, Configuration Context Data](https://netboxlabs.com/docs/netbox/features/context-data/): contexts assigned by role, deep merge, local context data takes precedence (Concepts)
- [NetBox, Interfaces: Enabled](https://netboxlabs.com/docs/netbox/models/dcim/interface/#enabled): a disabled interface is treated as inoperative (Part 3)
- [pytest, How to parametrize](https://docs.pytest.org/en/stable/how-to/parametrize.html): one test per value (Concepts, Part 2)
- [pytest, Fixtures: scopes](https://docs.pytest.org/en/stable/how-to/fixtures.html): a session fixture runs once per run (Concepts, Part 2)
- [pytest, About fixtures: Fixture errors](https://docs.pytest.org/en/stable/explanation/fixtures.html#fixture-errors): a test whose fixture raised is marked as an error, not a failure (Concepts)
- [RFC 9315 §5](https://www.rfc-editor.org/rfc/rfc9315.html#section-5): intent is not "set and forget"; intent drift and intent assurance (Introduction, Concepts)
- [pytest, Managing pytest's output](https://docs.pytest.org/en/stable/how-to/output.html): verbose output, `--tb=line` and the JUnit XML report (Parts 2–3)
- [RFC 2328 §10.3](https://www.rfc-editor.org/rfc/rfc2328.html#section-10): the neighbor state machine; a neighbor reverts to Down (Part 3)
- [FRR OSPF](https://docs.frrouting.org/en/latest/ospfd.html): interface-level `ip ospf area` and `ip ospf passive`, as the template renders them (Concepts)
- [Nornir, Filtering deep dive](https://nornir.readthedocs.io/en/latest/howto/filtering_deep_dive.html): `has_parent_group`, the `--target` filter (Part 2)
