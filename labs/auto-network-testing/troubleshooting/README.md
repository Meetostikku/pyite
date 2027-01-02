# Network testing troubleshooting: the change that passed

## Introduction

**Where the module stands.** `ntest-primer` tells the module's story, and the `ntest-check` series built the
tools: snapshots and a pre/post suite, intent tests generated from NetBox, and a twin. This lab asks what
happens when those tests pass and users still report a problem.

**What it is, and the problem it solves.** A test suite only ever speaks about what it tests. When it is
green and something is still wrong, the fault is in two places at once: on the network, and in the suite
that didn't notice. This lab practices both repairs, in an order that proves the new test works: write the
test, see it fail on the fault, fix the fault, and see the test pass.

**Where it came from.** Software teams have worked this way for a long time. The Concepts below quote Martin
Fowler's advice to repeat a bug in a small test before fixing it, and the primer's section on testing the
tests explains why a test that has never failed proves nothing.

**Where this lab fits.** It is the last lesson of the network testing module and of the Automation subject,
on the same kind of network as `ntest-check-prepost`, `ntest-check-intent` and `ntest-check-twin`.

## Before you start

- The `ntest-check` series: `state.py`, the pre/post suite, the intent suite generated from NetBox, and the twin.
- `sot-nb-inventory`: configurations rendered from NetBox and loaded with `frr-reload.py`.

You should be comfortable reading routes, OSPF (Open Shortest Path First) neighbors and BGP (Border Gateway Protocol) sessions on the FRRouting (FRR) command line, and writing a short parametrized pytest test.

## Scenario

Kestrel Water's network team tests every change now: the intent suite runs after each one, and the pipeline keeps every report in `/root/ntest/reports`. It is Thursday. Every change this week passed, and two tickets are waiting anyway. The twin's routers are on loan to another project this week, so production is all there is.

The nodes, with their addresses on the lab's management local area network (LAN):

| Node | Platform | Role | Management address |
|---|---|---|---|
| `ctl` | Debian 13: Nornir, pytest, pynetbox | the team's tools and suites in `/root/ntest`; you work here | `eth1` `192.168.0.10/24` |
| `netbox` | NetBox 4.7.7 (with `pg` and `valkey`) | the source of truth | `eth1` `192.168.0.20/24` |
| `r1` | FRR 10.4, North Works | loopback `10.255.0.1/32`, plant LAN `172.16.1.0/24` | `eth1` `192.168.0.1/24` |
| `r2` | FRR 10.4, North Works | loopback `10.255.0.2/32`, control LAN `172.16.2.0/24` | `eth1` `192.168.0.2/24` |
| `r3` | FRR 10.4, South Reservoir | loopback `10.255.0.3/32`, telemetry LAN `172.16.3.0/24` | `eth1` `192.168.0.3/24` |

The links are r1–r2 `10.0.0.0/31`, r1–r3 `10.0.0.2/31` and r2–r3 `10.0.0.4/31`, all in OSPF area 0, with internal BGP (iBGP) sessions between the loopbacks carrying the site LANs.

| Ticket | From | What they wrote |
|---|---|---|
| 1 | North Works operations | "Since Wednesday, the plant control servers on 172.16.2.0/24 get no answer from the reservoir's telemetry collectors. Your change log says every change passed its tests." |
| 2 | the security auditor | "This week's test reports are all green. They are also much shorter than last week's. Is the suite still testing the whole network?" |

The change records are in `/root/ntest/changes` (`LOG.txt` lists them, newest first). The **Tests** panel runs the intent suite, compares the last two reports and shows r2's BGP routes. NetBox's web login, a test login for this lab, is `admin` / `netbox-lab-pw`. NetBox takes about half a minute after the lab starts to hold the design (`ntest-wait` waits for it).<!-- leak-ok: ntest-wait -->

## Concepts for this lab

### A green suite is a claim about what it tests

A passing suite says: every intent it checked holds. It says nothing about intents it never checked. Each ticket here is a failure no test covered, so for each one the order is:

1. **Reproduce** the symptom on the network, as the ticket's author would see it.
2. **Name the intent** the ticket says was broken, in one sentence a test could check.
3. **Find the gap**: is that intent in `tests/intents.yaml`? If not, why didn't the generator write it?
4. **Write the test** that checks it, generated from NetBox like the others, and **run it before fixing anything**. It must fail, and its report is the proof that the test sees the fault.
5. **Fix** the fault where it starts, in NetBox, with a change record, and let the deploy tool carry it to the routers.
6. **Run the new test again**: it must pass. Then it stays in the suite, so the gap stays closed.

A test written after the fix, and only ever seen passing, proves nothing: it might pass on the broken network too.

Software teams work in the same order. Martin Fowler advises that before fixing a bug that a test of the whole system has exposed, you should first repeat the bug in a small test of its own, which then "ensures the bug stays dead" ([Fowler, "Test Pyramid"](https://martinfowler.com/bliki/TestPyramid.html)). It takes discipline, because someone is waiting for the repair. What it buys is that the next person to make the same mistake hears about it from the suite, and not from a ticket.

### Where the routers' configuration comes from

```mermaid
flowchart LR
  N["NetBox<br/>devices, status, interfaces,<br/>addresses, context data"] --> R["render.py + frr.j2<br/>one file per router"]
  R --> D["deploy.py<br/>frr-reload.py on each<br/>active router"]
  N --> G["gen_intents.py<br/>intents.yaml"]
  G --> T["tests/<br/>one test per intent"]
```

Both the configuration and the tests come from NetBox. A fault in NetBox can therefore reach the routers and the tests at once. A test generated from the same wrong record agrees with the wrong network.

## Part 1 — Ticket 1: no answer from the reservoir

### Where to look

Start from the symptom, then the suite. On r2 (the control LAN's router), look for a route to the telemetry LAN, and run the suite the change log says passed:

(`-n` stops `ssh` from reading the rest of the block as its input.)

```bash on:ctl
ssh -n 192.168.0.2 "vtysh -c 'show ip route 172.16.3.0/24'"
cd /root/ntest
pytest -q tests/test_intent.py
grep -c . tests/intents.yaml; grep -E "^[a-z]+:" tests/intents.yaml
```

If the suite is green while the route is missing, the intent the ticket needs isn't one the suite checks. Write it as a sentence first.

```show
title: How a site LAN reaches the other routers
text: Step through how r3's telemetry LAN should reach r2, and where each step can be checked.
simplifies: "The iBGP session runs over OSPF routes between the loopbacks; only the UPDATE for the LAN is drawn."
simulate:
  - caption: "r3 has 172.16.3.0/24 connected on lan0, because NetBox gives lan0 that address. Check: show ip route on r3."
  - caption: "r3's BGP configuration says which networks it announces and to whom. Check: show bgp ipv4 unicast neighbors 10.255.0.2 advertised-routes on r3."
    send: [{from: r3, to: r2, label: "UPDATE 172.16.3.0/24", color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 172.16.3.0/24, NEXT_HOP: 10.255.0.3}, tag: [NLRI]}]
  - caption: "r2 installs the route with r3's loopback as next hop. Check: show ip route 172.16.3.0/24 on r2. A test can check exactly this, for every router and every LAN."
```

**Predict.** Of the steps the card shows, which ones does the intent suite check today?

**Task 1.** Close the gap, then fix the fault.

1. Extend `gen_intents.py` with a new kind of intent, `lans`: for every router, every other router's site LAN (the networks NetBox puts on its `lan0`), which it must reach through BGP via that router's loopback. Write `tests/test_lans.py` with one test per `lans` intent, named after the router and the network, like `r2->172.16.3.0/24`. Use `state.py`'s `collect()`, as `test_intent.py` does. <!-- leak-ok: lans lan0 test_lans -->
2. Run `gen_intents.py`, then the new test on the network as it is, with `--junitxml=reports/ticket1-before.xml`. It must fail, and its failure should say what the router sees instead.
3. Follow the failing intent back: from r2 to r3's BGP announcements, from r3's running configuration to what `render.py` gave it, from there to NetBox. The change records say what each value should be.
4. Fix it in NetBox with a new change record (`changes/CHG-0481.yaml`, carried out with `change.py`), keeping every protection the network has today. Wait for the routers to settle, and run the test again with `--junitxml=reports/ticket1-after.xml`.

**What the check confirms.** That `ticket1-before.xml` has a failing test for `172.16.3.0/24` and `ticket1-after.xml` has none; that r1 and r2 reach the telemetry LAN through BGP; and that the protections r3 had before are still in its configuration.

## Part 2 — Ticket 2: shorter reports

### Where to look

The auditor's question is about the suite itself: what does it cover? Compare a report from last week with this week's:

```bash on:ctl
cd /root/ntest
ntest-report reports/CHG-0476.xml reports/CHG-0480.xml
python3 gen_intents.py && grep -c "router:" tests/intents.yaml
```

A test that isn't generated never fails, so a router the generator leaves out is a router no test can catch. The intent here is about the suite: every router ctl manages, every router in `nornir/hosts.yaml`, has intents.

```show
title: Two reports, one week apart
text: "The two JUnit reports the pipeline kept, as ntest-report prints them, counted by kind of intent."
simplifies: "Only the counts by kind are shown; ntest-report lists every test by name, and that list is the first thing to read in this ticket."
scene: {type: table, from: "ntest-troubleshooting, ntest-report reports/CHG-0476.xml reports/CHG-0480.xml (Dec 21 run)"}
tables:
  "intent suite":
    columns: [kind, after CHG-0476, after CHG-0480]
    rows:
      - [links, "3", "?"]
      - [OSPF neighbors, "6", "?"]
      - [BGP sessions, "6", "?"]
      - [loopbacks, "6", "?"]
      - [in all, "21 passed", "?"]
simulate:
  - caption: "After CHG-0476 the suite ran 21 tests, all passed: three links, six neighbors, six sessions, six pings."
    mark: {"intent suite": {in all: ok}}
  - caption: "After CHG-0480 it ran 7, all passed: fewer of every kind. A report with no failures can still be a report that tests less."
    tables: {"intent suite": {set: [[links, "3", "1"], [OSPF neighbors, "6", "2"], [BGP sessions, "6", "2"], [loopbacks, "6", "2"], [in all, "21 passed", "7 passed"]]}}
    mark: {"intent suite": {in all: warn}}
  - caption: "Nobody changed the tests between the two runs: the tests are generated from NetBox, so the generator wrote fewer intents."
```

**Predict.** Between the two reports, which changes could make the generator write fewer intents without anyone editing it?

**Task 2.** Close the gap, then fix the fault.

1. Write `tests/test_coverage.py`: one test per router in `nornir/hosts.yaml`, failing when `intents.yaml` has no links, OSPF, BGP or loopback intents for it. <!-- leak-ok: test_coverage -->
2. Run it on the network as it is, with `--junitxml=reports/ticket2-before.xml`. It must fail, and say which router.
3. Find out why the generator skips that router: what does it ask NetBox for, and what do the change records say should have happened since?
4. Fix it in NetBox with a change record (`changes/CHG-0482.yaml`), deploy, regenerate the intents, and run the whole suite, `test_coverage.py`, `test_intent.py` and `test_lans.py`, with `--junitxml=reports/ticket2-after.xml`.

**What the check confirms.** That `ticket2-before.xml` failed on the router the intents leave out and `ticket2-after.xml` passed every test, at least 30 of them; and that the generated intents cover all three routers again.

## Summary

- A passing suite says that every intent it checked holds. It says nothing about intents it never checked.
- Start from the symptom: reproduce it as the ticket's author would see it, then name the broken intent in one sentence a test could check.
- Find the gap before the fix: is that intent in the suite, and if not, why wasn't it generated?
- Write the missing test and run it before fixing anything. It must fail, and its report is the proof that the test sees the fault.
- Fix the fault where it starts, with a change record, and let the deploy tool carry the fix to the routers.
- Run the new test again. Once it passes, it stays in the suite, so the gap stays closed.
- A test written after the fix, and only ever seen passing, proves nothing. In this lab you kept a failing report and a passing one for each ticket.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Green suite | a run in which every intent the suite checked holds | A green suite is a claim about what it tests |
| Reproduce | see the symptom on the network, as the ticket's author would | A green suite is a claim about what it tests |
| Intent | what the network must do, in one sentence a test could check | A green suite is a claim about what it tests |
| Gap | an intent the network must meet that no test in the suite checks | A green suite is a claim about what it tests |
| Render | turn NetBox's records into one configuration file per router | Where the routers' configuration comes from |
| Deploy | load each router's rendered file onto the router | Where the routers' configuration comes from |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check ntest-troubleshooting
```

## Security lens

- Fixing a fault must not weaken a protection the network already has. A fix that removes a defense closes a ticket and reopens the risk.
- Test coverage is a control, like a log: a suite that quietly stops looking at part of the network lets that part drift, by mistake or on purpose, without a failure. A coverage test is how the gap shows.
- NetBox drives both the deploy and the tests, so a wrong record can be wrong everywhere at once. Protect who can edit device status and context data, and read NetBox's change log when a fault starts in the data.

## Further consideration

1. The pre/post suite from `ntest-check-prepost` was not run for either change this week. Would it have caught ticket 1? Ticket 2?
2. The coverage test compares the generated intents with Nornir's inventory. What should it compare with instead if the inventory itself came from NetBox?

## Reference

- Martin Fowler, ["Test Pyramid"](https://martinfowler.com/bliki/TestPyramid.html), 2012: repeat a bug in a unit test before fixing it (Introduction, Concepts)
- [FRR BGP, neighbor prefix-list](https://docs.frrouting.org/en/latest/bgp.html#clicmd-neighbor-PEER-prefix-list-NAME-in-out): filtering what a router announces to one neighbor (Part 1)
- [FRR BGP, neighbor update-source](https://docs.frrouting.org/en/latest/bgp.html#clicmd-neighbor-PEER-update-source-IFNAME-ADDRESS): iBGP sessions between loopbacks (Scenario)
- [NetBox, Configuration Context Data](https://netboxlabs.com/docs/netbox/features/context-data/): local context data merged over the role's context (Part 1)
- [NetBox, Devices](https://netboxlabs.com/docs/netbox/models/dcim/device/): what NetBox records about each device (Part 2)
- [pytest, How to parametrize](https://docs.pytest.org/en/stable/how-to/parametrize.html): one test per intent, with its own name (Parts 1–2)
- [pytest, Managing pytest's output](https://docs.pytest.org/en/stable/how-to/output.html): the JUnit XML report the checks read (Parts 1–2)
