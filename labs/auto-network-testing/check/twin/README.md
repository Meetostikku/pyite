# A twin: try the change and the tests there first

## Introduction

**Where the module stands.** `ntest-primer` tells the module's story. `ntest-check-prepost` and
`ntest-check-intent` built two suites that test production. This lab gives a change somewhere else to
fail first.

**What it is, and the problem it solves.** A **network digital twin** is a copy of a network kept for trying things out: a draft from the Internet Research Task Force's network management research group defines it as a digital representation used in networking ("Network Digital Twin: Concepts and Reference Architecture", an Internet-Draft).

**Where it came from.** The idea is older than networking: the primer's section on twins traces it to a
replica kept on Earth during the Apollo program, and tells how Microsoft built a copy of its cloud network
in 2017 for the same reason this lab builds one.

**Where this lab fits.** It is the third and last lab of the `ntest-check` series, on the same Kestrel Water
network. It reuses the pre/post suite from `ntest-check-prepost` and the intent suite from
`ntest-check-intent`, run against the twin instead of production. `ntest-troubleshooting` comes next, and
ends the module.

## Before you start

- `ntest-check-prepost`: `state.py`, `diff.py` and the pre/post suite `test_change.py`.
- `ntest-check-intent`: the intent suite generated from NetBox, and its `--target` option.
- This module's primer reading: what a twin can and can't prove about the real network.

You should also know how OSPF (Open Shortest Path First) routers find each other: Hellos, an adjacency in the Full state, and the interface settings that both ends of a link must agree on.

## Scenario

Both suites so far run on production, so they find a bad change only after production has it. Kestrel Water has three spare routers, t1–t3, cabled like r1–r3. In this lab you make them a **twin** of production, built by the same deploy tool from the same NetBox design, and send CHG-0475, OSPF authentication on the r1–r3 radio link, to the twin first.

| Production | Twin | Management address (prod / twin) | Loopback (both) |
|---|---|---|---|
| `r1` North Works | `t1` | `192.168.0.1` / `192.168.0.11` | `10.255.0.1/32` |
| `r2` North Works | `t2` | `192.168.0.2` / `192.168.0.12` | `10.255.0.2/32` |
| `r3` South Reservoir | `t3` | `192.168.0.3` / `192.168.0.13` | `10.255.0.3/32` |

The twin's links carry the same addresses as production's (`10.0.0.0/31`, `10.0.0.2/31`, `10.0.0.4/31`): they are separate cables, so nothing clashes. Only the management local area network (LAN) joins the two, and no routing protocol runs on it.

## Concepts for this lab

### What a twin is

In this lab the twin is the simplest kind: the same software (FRR 10.4), the same topology, and the same configuration, rendered from the same NetBox records. The only differences are each router's hostname and management address, set in `nornir/hosts.yaml`, where each twin router names the NetBox device it copies (`t1: data: {device: r1}`).

A twin is only as good as the proof that it matches. `test_twin.py` reads each pair's running configuration and fails on any line that differs, apart from the hostname. If a twin drifts, every result from it is a guess.

The word can promise more than this. The same draft keeps "digital twin" for a copy that exchanges data with the real network in both directions, and says that a "digital model" or "digital shadow" is usually synchronized by hand ([draft, §3.1](https://datatracker.ietf.org/doc/html/draft-irtf-nmrg-network-digital-twin-arch-13#section-3.1)). By that measure t1–t3 are nearer to a digital model: nothing tells them when production changes. For trying out one change that is enough, as long as you check that the two match just before you rely on it. That is why the lab compares them first.

### What a twin can't copy

| Copied | Not copied |
|---|---|
| configuration, software version, topology, addresses | real traffic and its load |
| protocol behavior: OSPF timers, Border Gateway Protocol (BGP) sessions | hardware: line cards, optics, a radio link's real loss |
| the design's mistakes | anything changed by hand in production and not in NetBox |

A change that is green on the twin is known to be correct as configuration on this design. It is not known to be safe under load, or on hardware the twin doesn't have.

### Twin first, then production

The order: snapshot the twin, run the change there (NetBox edit, deploy to `--target twin`), wait for it to settle, snapshot again, run the pre/post and intent suites with `--target twin`. Only when both are green does production get the deploy. If the twin fails, the change record is fixed and tried on the twin again. Production never sees the broken version.

One catch: NetBox has no separate copy for the twin here. Once `change.py` edits NetBox, the **next** production deploy ships the change, tested or not. Between "edit NetBox" and "twin green", nobody deploys production. Larger setups give each change its own branch of NetBox data, merged only after testing (NetBox Branching plugin).

### Why OSPF authentication is worth rehearsing

CHG-0475 can break a link that works. Without authentication, OSPF has no way to tell a genuine router from an impostor on the link. The specification calls this null authentication: the packet's checksum is still verified, but it is there to detect data corruption (Request for Comments (RFC) 2328, [Appendix D.1](https://www.rfc-editor.org/rfc/rfc2328.html#appendix-D)).

With cryptographic authentication, both routers hold the same secret key. Each packet carries a digest computed from the packet and the key, and the key itself is never sent, so listening on the link doesn't show it. A sequence number that never goes down protects against replay, which means recording a genuine packet and sending it again. The specification admits a gap: a packet can still be replayed until the number changes ([RFC 2328 Appendix D.3](https://www.rfc-editor.org/rfc/rfc2328.html#appendix-D)).

The specification also plans for changing keys. An interface may have several keys active at once, so a new key can come in while the old one still works. That overlap is between keys. The authentication type is set per interface ([RFC 2328 Appendix D](https://www.rfc-editor.org/rfc/rfc2328.html#appendix-D)), and turning authentication on changes that setting, so it is the kind of step to try on a twin first.

## Part 1 — Building the twin, and proving it

### The idea

`deploy.py --target twin` renders r1's configuration with t1's hostname and loads it on t1, and so on. Then `test_twin.py` compares each twin router's running configuration with its production router's.

```show
title: One design, two networks
text: Step through the twin being built from NetBox.
simplifies: "Each router's render and reload is drawn as one message."
simulate:
  - caption: "deploy.py reads r1–r3 from NetBox, and for each twin host renders its device's configuration with the twin's hostname."
    send: [{path: [ctl, sw1, netbox], label: "r1, r2, r3", color: "#1c7ed6"}]
  - caption: "t1 gets r1's configuration, t2 r2's, t3 r3's, each loaded with frr-reload.py."
    send:
      - {path: [ctl, sw1, t1], label: "r1's frr.conf", color: "#1c7ed6"}
      - {path: [ctl, sw1, t2], label: "r2's frr.conf", color: "#1c7ed6"}
      - {path: [ctl, sw1, t3], label: "r3's frr.conf", color: "#1c7ed6"}
  - caption: "The twin's routers form OSPF adjacencies and iBGP sessions among themselves, over their own cables, exactly as production did."
    send:
      - {from: t1, to: t2, label: "OSPF Hello", color: "#2b8a3e"}
      - {from: t1, to: t3, label: "OSPF Hello", color: "#2b8a3e"}
      - {from: t2, to: t3, label: "OSPF Hello", color: "#2b8a3e"}
```

**Predict.** t1's running configuration says `neighbor 10.255.0.2 description r2`. Is that a fault in the twin?

**Task 1.** Build the twin, write `tests/test_twin.py`, and run it and the intent suite on the twin:

```bash on:ctl
cd /root/ntest
python3 deploy/deploy.py --target twin
ntest-settle twin --up
cat > tests/test_twin.py <<'EOF'
"""test_twin.py: the twin is a copy of production: each twin router runs exactly its production router's
running configuration, apart from its hostname.

  pytest tests/test_twin.py
"""
import difflib
import subprocess

import pytest
import yaml

HOSTS = yaml.safe_load(open("/root/ntest/nornir/hosts.yaml"))
PAIRS = [(h, v["data"]["device"]) for h, v in HOSTS.items() if "twin" in v["groups"]]


def running(host):
    """A router's running configuration as FRR prints it, without the hostname line."""
    out = subprocess.run(["ssh", HOSTS[host]["hostname"], "vtysh -c 'show running-config'"],
                         stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=30).stdout
    return [line for line in out.splitlines() if not line.startswith("hostname ")]


@pytest.mark.parametrize("twin,prod", PAIRS, ids=[f"{t}-copies-{p}" for t, p in PAIRS])
def test_twin_runs_production_config(twin, prod):
    t, p = running(twin), running(prod)
    assert p, f"could not read {prod}'s configuration"
    diff = "\n".join(difflib.unified_diff(p, t, prod, twin, lineterm="", n=0))
    assert t == p, f"{twin} differs from {prod}:\n{diff}"
EOF
pytest -v tests/test_twin.py --junitxml=reports/twin-copy.xml
pytest -q tests/test_intent.py --target twin --junitxml=reports/twin.xml
ntest-report reports/twin.xml reports/prod.xml
```

| Line | What it does |
|---|---|
| `--target twin` (deploy) | the hosts of group `twin` in `nornir/hosts.yaml`, each rendered from the NetBox device it names |
| `difflib.unified_diff(…)` | Python's line diff, as `diff -u` prints it, so a failure shows the differing lines |
| `--target twin` (pytest) | `collect()` and the pings read t1–t3; results are keyed by NetBox device, so the same intents apply |

### What happened

```text
tests/test_twin.py::test_twin_runs_production_config[t1-copies-r1] PASSED
tests/test_twin.py::test_twin_runs_production_config[t2-copies-r2] PASSED
tests/test_twin.py::test_twin_runs_production_config[t3-copies-r3] PASSED
21 passed
reports/twin.xml: 21 passed, 0 failed, 21 in all
reports/prod.xml: 21 passed, 0 failed, 21 in all
```

The twin runs production's configuration line for line, and the same 21 intents pass on it. The Predict: `description r2` is right, because the twin copies the design, and in the design that neighbor is r2. Only the hostname is the twin's own. The intent tests didn't change at all to run on the twin: they speak in NetBox's device names, and the inventory maps those to whichever network is under test.

```quiz
question: "Someone fixes a typo in r2's interface description by hand on r2 (not in NetBox). What does the next test_twin.py run say?"
choices:
  - text: "test_twin_runs_production_config[t2-copies-r2] fails, showing the description line: production has drifted from the design the twin copies"
    correct: true
    why: "The twin is rebuilt from NetBox; r2's hand edit isn't there. The failure is about production, not the twin."
  - text: "It passes: descriptions don't matter"
    why: "The test compares every line; it can't know which lines matter, which is why it compares them all."
  - text: "t2 fails to deploy"
    why: "The deploy reads NetBox only; it never looks at r2."
```

## Part 2 — CHG-0475 on the twin

### The idea

CHG-0475 turns on OSPF authentication with a Message Digest 5 (MD5) key on the r1–r3 radio link, so a device plugged into that link can't inject routes. With it, each OSPF packet carries a keyed digest, and a packet that fails the check is discarded (RFC 2328, Appendix D.5). The key itself is in `deploy/secrets.yaml`, kept out of NetBox and out of the change record. The record, though, has one edit.

```bash on:ctl
cat /root/ntest/changes/CHG-0475.yaml
```

OSPF keeps a neighbor only while it hears that neighbor's Hellos. If none is accepted for the **dead interval**, 40 seconds by default in FRR, the neighbor reverts to Down (RFC 2328 §10.3; FRR docs, `ip ospf dead-interval`). The change's effect, good or bad, takes that long to show.

The wait is built into the protocol. The specification says the dead interval should be some multiple of the time between Hellos, "say 4" ([RFC 2328 Appendix C.3](https://www.rfc-editor.org/rfc/rfc2328.html#appendix-C)). The neighbor is declared down only after that much time passes with no Hello, so a broken link looks healthy for a while. Test too early and a bad change passes, which is why the routine waits out the interval before it takes the second snapshot.

```show
title: "CHG-0475 as written: one end authenticates"
text: Step through the Hellos on t1–t3 after the first deploy to the twin.
simplifies: "Only the t1–t3 link is drawn; the dead interval is shortened to one step."
simulate:
  - caption: "t3 now sends Hellos with an MD5 digest; t1 still sends plain ones. Each end checks every packet against its own interface's setting, and neither matches."
    send:
      - {from: t3, to: t1, label: "Hello + MD5", color: "#e8590c", drop: "t1 expects none", pdu: {proto: OSPF Hello, AuType: "2 (cryptographic)", Router ID: 10.255.0.3}, tag: [AuType]}
      - {from: t1, to: t3, label: "Hello, no auth", color: "#1c7ed6", drop: "t3 expects MD5", pdu: {proto: OSPF Hello, AuType: "0 (none)", Router ID: 10.255.0.1}, tag: [AuType]}
  - caption: "So each discards the other's Hellos on receipt: the packets arrive, and count for nothing."
    ports: {"t1:eth3": {text: discards, tone: bad}, "t3:eth2": {text: discards, tone: bad}}
  - caption: "40 seconds with no accepted Hello: each declares the other Down. Traffic between t1 and t3 now goes through t2."
    links: {"t1:eth3": down}
```

```show
title: Hellos on the twin's t1–t3 link
text: "Watch while CHG-0475 runs on the twin: Hellos still cross t1–t3 in both directions. What changes is whether the receiver accepts them."
live:
  link: t3:eth2
  filter: OSPF
  match: Hello
  label: OSPF Hello
```

**Predict.** After the first deploy to the twin, t3 sends authenticated Hellos and t1 doesn't. What will each of them do with the other's Hellos, and what will the suite say 45 seconds later?

**Task 2.** Snapshot the twin, run CHG-0475 there, wait out the dead interval, and test:

```bash on:ctl
cd /root/ntest
python3 state.py twin-before --target twin
python3 change.py CHG-0475 --target twin
sleep 45
python3 state.py twin-after --target twin
pytest -q --tb=line tests/test_intent.py --target twin --junitxml=reports/twin-CHG-0475-first.xml
python3 diff.py twin-before twin-after
```

Now fix the record: authentication has to be on both ends of the link, r1's `eth3` as well as r3's `eth2`. Add the second edit, run the change on the twin again, and repeat the tests:

```bash on:ctl
cd /root/ntest
cat > changes/CHG-0475.yaml <<'EOF'
id: CHG-0475
title: "r1-r3: authenticate OSPF on the radio link"
requested_by: security review (routing protocol authentication)
netbox:          # the key itself is in deploy/secrets.yaml, never in NetBox or in a change record
  - {device: r3, context: ospf.auth.eth2, value: md5}
  - {device: r1, context: ospf.auth.eth3, value: md5}
expect: []
EOF
python3 change.py CHG-0475 --target twin
ntest-settle twin --up
python3 state.py twin-after --target twin
pytest -q tests/test_change.py --change CHG-0475 --before twin-before --after twin-after --junitxml=reports/twin-CHG-0475-change.xml
pytest -q tests/test_intent.py --target twin --junitxml=reports/twin-CHG-0475.xml
```

### What happened

```text
FAILED tests/test_intent.py::test_ospf_neighbor[r1:eth3-r3] - AssertionError: r1 sees r3 (10.255.0.3) as: none
FAILED tests/test_intent.py::test_ospf_neighbor[r3:eth2-r1] - AssertionError: r3 sees r1 (10.255.0.1) as: none
2 failed, 19 passed
```

Each end discarded the other's Hellos: t3 dropped t1's for carrying no digest, and t1 dropped t3's for carrying one it didn't expect. After 40 seconds both declared the other Down. The live card showed Hellos crossing the whole time: the packets arrived, and were thrown away on receipt. The suite named exactly the two neighbor intents on that cable, and `diff.py` showed the routes moving onto r2. That answers the Predict. Sessions and pings passed, through t2.

With both ends authenticated, the neighbors came back, `test_change.py` passed against `expect: []` (the routes are back where they were), and the intent suite is green: `reports/twin-CHG-0475.xml` has 21 passed. Production still runs without authentication, and never ran the one-ended version.

```quiz
question: "The first run of CHG-0475 was made on production instead. What would the radio link have done?"
choices:
  - text: "Lost its OSPF adjacency about 40 seconds later, with traffic between r1 and r3 moving through r2 until the record was fixed"
    correct: true
    why: "That is exactly what the twin showed; the twin made the outage happen where it cost nothing."
  - text: "Nothing: OSPF ignores authentication until both ends have it"
    why: "Each end checks every packet it receives against its own interface's settings and discards those that don't match."
  - text: "Dropped at once"
    why: "Hellos keep arriving; the neighbor is only dropped when the dead interval passes with none accepted."
```

## Part 3 — Production, and the two reports

### The idea

The twin passed with the fixed record, so production gets it: the same routine, this time on r1–r3. NetBox already holds both edits; what's left is the deploy, the snapshots and the tests.

```show
title: "CHG-0475: twin and production compared"
text: "The intent results on the r1–r3 cable, run by run: the first record on the twin, the fixed record on the twin, then production."
simplifies: "Only the two intents on the r1–r3 cable are rows; the other 19 passed in every run."
scene: {type: table, from: "ntest-check-twin, Tasks 2 and 3, README run (its three CHG-0475 reports)"}
tables:
  "intent results":
    columns: [intent, "twin, first record", "twin, fixed", production]
    rows:
      - ["OSPF r1 eth3 sees r3", "-", "-", "-"]
      - ["OSPF r3 eth2 sees r1", "-", "-", "-"]
      - ["all 21 intents", "-", "-", "-"]
simulate:
  - caption: "First record, on the twin only: only r3's end authenticates. 45 seconds later both neighbor intents on the radio link fail. Production is not touched."
    tables: {"intent results": {set: [["OSPF r1 eth3 sees r3", "FAILED: none", "-", "not run"], ["OSPF r3 eth2 sees r1", "FAILED: none", "-", "not run"], ["all 21 intents", "2 failed, 19 passed", "-", "not run"]]}}
    mark: {"intent results": {"OSPF r1 eth3 sees r3": bad, "OSPF r3 eth2 sees r1": bad}}
  - caption: "Fixed record, both ends authenticated, on the twin: the neighbors come back and the whole suite passes. Now production may have it."
    tables: {"intent results": {set: [["OSPF r1 eth3 sees r3", "FAILED: none", passed, "not run"], ["OSPF r3 eth2 sees r1", "FAILED: none", passed, "not run"], ["all 21 intents", "2 failed, 19 passed", "21 passed", "not run"]]}}
    mark: {"intent results": {"OSPF r1 eth3 sees r3": ok, "OSPF r3 eth2 sees r1": ok}}
  - caption: "Production: the deploy loads r1 and r3 only, and the same 21 tests pass. The two reports agree intent for intent."
    tables: {"intent results": {set: [["OSPF r1 eth3 sees r3", "FAILED: none", passed, passed], ["OSPF r3 eth2 sees r1", "FAILED: none", passed, passed], ["all 21 intents", "2 failed, 19 passed", "21 passed", "21 passed"]]}}
    mark: {"intent results": {"all 21 intents": ok}}
```

**Predict.** r1 and r3 get their new configurations within a second of each other. Will the r1–r3 adjacency drop during the deploy?

**Task 3.** Give production CHG-0475 with the pre/post routine, run both suites on it, and put the two networks' reports side by side:

```bash on:ctl
cd /root/ntest
python3 state.py prod-before
python3 deploy/deploy.py
ntest-settle prod --up
python3 state.py prod-after
pytest -q tests/test_change.py --change CHG-0475 --before prod-before --after prod-after --junitxml=reports/prod-CHG-0475-change.xml
pytest -q tests/test_intent.py --junitxml=reports/prod-CHG-0475.xml
ntest-report reports/twin-CHG-0475.xml reports/prod-CHG-0475.xml
```

### What happened

```text
r1: loaded
r2: unchanged
r3: loaded
6 passed
21 passed
reports/twin-CHG-0475.xml: 21 passed, 0 failed, 21 in all
reports/prod-CHG-0475.xml: 21 passed, 0 failed, 21 in all
```

The deploy loaded only r1 and r3, the two routers whose files changed. The adjacency stayed Full, which answers the Predict: for the second or so between the two reloads each end discarded the other's Hellos, but a neighbor is only dropped after 40 seconds without one. The pre/post suite found no change at all, as `expect: []` promised, and the two reports agree intent for intent. That agreement is the twin's whole claim: what passed there passes here, for everything the twin copies.

```quiz
question: "The twin and production reports agree. A week later a change is green on the twin and fails on production. Where do you look first?"
choices:
  - text: "At what the twin doesn't copy: a hand change in production not in NetBox, hardware, or load; test_twin.py on the pair tells you about the first"
    correct: true
    why: "The twin runs the design. A difference in outcome means production isn't only the design, or depends on something the twin can't model."
  - text: "At the twin's tests: they must be wrong"
    why: "They are the same tests; running the same code on two networks is the point."
  - text: "At pytest's version"
    why: "Both runs use the same pytest on ctl."
```

## Summary

- A twin here is the same software, topology and configuration as production, built by the same deploy tool from the same NetBox records.
- A twin is only as good as the proof that it matches. You wrote a test that compares each pair's running configuration and fails on any line that differs apart from the hostname.
- A twin doesn't copy real traffic, hardware, or anything changed by hand in production and not in NetBox.
- The order is twin first: snapshot, change, settle, snapshot, both suites. Production gets the deploy only when both are green on the twin.
- OSPF authentication has to be on both ends of a link. With one end authenticated, each router discards the other's Hellos, and the neighbors go Down when the dead interval ends.
- Test only after the dead interval has passed. Too early, a broken link still looks healthy and a bad change passes.
- You ran CHG-0475 on the twin, saw two neighbor intents fail, fixed the record and saw the suite pass. Production then got the fixed version, and the two reports agreed intent for intent.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Network digital twin | a copy of a network kept for trying things out | What a twin is |
| Digital model | a copy that is usually synchronized by hand, which is what t1–t3 are closer to | What a twin is |
| Twin first | running the change and both suites on the twin before production gets the deploy | Twin first, then production |
| Null authentication | OSPF with no authentication: the checksum detects corruption, not an impostor | Why OSPF authentication is worth rehearsing |
| Cryptographic authentication | both routers hold a secret key, and each packet carries a digest computed from the packet and the key | Why OSPF authentication is worth rehearsing |
| Replay | recording a genuine packet and sending it again | Why OSPF authentication is worth rehearsing |
| Dead interval | how long OSPF keeps a neighbor with no accepted Hello: 40 seconds by default in FRR | Part 2 — CHG-0475 on the twin |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check ntest-check-twin
```

## Security lens

- The twin runs production's configuration, keys included: `deploy/secrets.yaml` reaches t1–t3 too. Protect the twin's access like production's, or give it its own test keys. The digital twin draft gives the same warning: synchronizing data between the real network and its twin may increase the risk of leaking sensitive information ([draft, §13](https://datatracker.ietf.org/doc/html/draft-irtf-nmrg-network-digital-twin-arch-13#section-13)).
- OSPF authentication (CHG-0475) stops a device on the radio link from forming an adjacency and injecting routes; `show ip ospf interface eth3` shows it in force. MD5 is old: RFC 5709 defines OSPFv2 authentication with the Secure Hash Algorithm (SHA) family; use it where the platform supports it.
- A twin is also where to try defensive changes safely: filters, authentication, ports turned off, before they can lock you out of production.

## Further consideration

1. The twin needs as many routers as production. For a network of 500 routers, what would you copy: one site, one of each role, or a model rather than a copy (configuration analysis, as `ntest-reading-batfish` describes)?
2. NetBox here holds one version of the design, so an edit made for the twin reaches production at its next deploy. How would you keep a change out of production until the twin passes: a NetBox branch, a separate design file per change, or a deploy gate in the pipeline?

## Reference

- [Internet Research Task Force draft, Network Digital Twin: Concepts and Reference Architecture](https://datatracker.ietf.org/doc/draft-irtf-nmrg-network-digital-twin-arch/): what a network digital twin is; §3.1 digital twin, digital model and digital shadow; §13 the risk of leaking data through synchronization (an Internet-Draft, not an RFC; version 13) (Introduction, Concepts, Security lens)
- [RFC 2328 Appendix D.5](https://www.rfc-editor.org/rfc/rfc2328.html#appendix-D): OSPF packets that fail authentication are discarded (Part 2)
- [RFC 2328 §10.3](https://www.rfc-editor.org/rfc/rfc2328.html#section-10): the neighbor state machine; the inactivity timer brings a neighbor Down (Part 2)
- [FRR OSPF, ip ospf authentication message-digest](https://docs.frrouting.org/en/latest/ospfd.html#clicmd-ip-ospf-authentication-message-digest) and [ip ospf message-digest-key](https://docs.frrouting.org/en/latest/ospfd.html#clicmd-ip-ospf-message-digest-key-KEYID-md5-KEY): what the template renders (Part 2)
- [FRR OSPF, ip ospf dead-interval](https://docs.frrouting.org/en/latest/ospfd.html#clicmd-ip-ospf-dead-interval-minimal-hello-multiplier-2-20): 40 seconds by default (Part 2)
- [RFC 2328 Appendix D](https://www.rfc-editor.org/rfc/rfc2328.html#appendix-D): D.1 null authentication, D.3 cryptographic authentication, its sequence number and several active keys (Concepts)
- [RFC 2328 Appendix C.3](https://www.rfc-editor.org/rfc/rfc2328.html#appendix-C): the dead interval as a multiple of the Hello interval (Part 2)
- [RFC 5709](https://www.rfc-editor.org/rfc/rfc5709.html): OSPFv2 HMAC-SHA cryptographic authentication (Security lens)
- [NetBox Branching](https://github.com/netboxlabs/netbox-branching): a branch of NetBox's data, changed on its own and merged back later (Concepts)
- [Python, difflib](https://docs.python.org/3/library/difflib.html): `unified_diff` (Part 1)
- [pytest reference, pytest_addoption](https://docs.pytest.org/en/stable/reference/reference.html#pytest.hookspec.pytest_addoption): the `--target` option (Part 1)
