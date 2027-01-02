# Drift: comparing NetBox with the live network, and fixing the right side

## Introduction

**What this lab is about.** `sot-primer`, the first lesson of this module, drew the line this lab works
on: NetBox holds the intended state, the routers hold the actual state, and a difference between them is
drift. NetBox never reads the network, so finding drift is a separate job: read both sides and compare.
This lab builds that comparison for one kind of fact, the addresses on each router, and then asks the
harder question for each difference it finds: which side is wrong?

**Where it came from.** Comparing the two states is an old request, and a Request for Comments (RFC)
records it. At a workshop the Internet Architecture Board held in June 2002, network operators' list of requirements included being able to fetch configuration data and operational state separately from devices, "and to be able to compare these between devices" ([RFC 3535 §3](https://www.rfc-editor.org/rfc/rfc3535.html#section-3)). They also wanted a clear line between the two, because some devices made it "very hard to determine which parameters were administratively configured". The workshop's report is RFC
3535, and `sot-primer` tells its story. RFC 8342, which defines how network devices should present the two states, was published in March 2018 ([RFC 8342](https://www.rfc-editor.org/rfc/rfc8342.html)).

**Where this lab fits.** This is the last of five labs on Kestrel Water's network in the module "NetBox as
the source of truth". It settles the two loopback addresses that showed up at the end of
`sot-nb-inventory`, and uses the design file and loader from `sot-nb-load` to fix the NetBox side.
`sot-troubleshooting` follows with tickets.

## Before you start

- `sot-primer`: intended state and actual state.
- `sot-nb-inventory` and `sot-nb-ipam`: the routers are configured from NetBox, and OSPF (Open Shortest Path First) runs on all three links.

Part 3 also uses the design file and the loader from the lab that loads the design into NetBox.

## Scenario

At the end of `sot-nb-inventory` you saw two loopback addresses in r1's routing table that nobody designed: `10.255.1.53/32` on r1 and `10.255.0.99/32` behind r3. They were on the routers before NetBox was, and OSPF now carries them to every router. Today you find every such difference systematically and settle each one. The question for each is not only "what differs?" but "which side is wrong?".

The nodes, with their Internet Protocol (IP) addresses on the lab's local area network (LAN):

| Node | Platform | Role | Lab LAN address |
|---|---|---|---|
| `ctl` | Debian 13: pynetbox, Ansible | runs the drift report | `eth1` `192.168.0.10/24` |
| `netbox` | NetBox 4.7.7 | intended state | `eth1` `192.168.0.20/24` |
| `r1`, `r2`, `r3` | FRR 10.4 | actual state, read over the Secure Shell protocol (SSH) | `eth1` `192.168.0.1`, `.2`, `.3` |

The team's change records are in `/root/sot/reconcile/changes.txt` on `ctl`.

## Concepts for this lab

### Drift

**Drift** is any difference between the intended state (what NetBox says) and the actual state (what the network has). NetBox's own documentation is clear that it describes "the desired state of a network versus its operational state", and it doesn't read the network. Finding drift is a separate job: read both sides and compare.

Network operators asked for the means to do this years before NetBox; the Introduction says what they wanted.

Not every difference is somebody's mistake. RFC (Request for Comments) 8342, which defines how network devices should present the two states, says the configured value and the value in use can differ for several reasons, including "simply the time it takes to propagate a configuration change" through the system ([RFC 8342 §2](https://www.rfc-editor.org/rfc/rfc8342.html#section-2)). So a report made in the middle of a change can show drift that is gone a minute later. Run it again before you act on it.

This lab compares one kind of fact, the IPv4 addresses on each router's interfaces, which is where the two mystery addresses live. The same method works for anything both sides hold: interfaces that exist, their descriptions, cables seen by LLDP (the Link Layer Discovery Protocol), software versions.

### Which side is wrong

A difference can be fixed in two directions, and only one is right:

| The difference is... | Then... | Fix |
|---|---|---|
| a change on the network that was never approved | the network is wrong | put the network back to what NetBox says |
| an approved change that nobody recorded | NetBox is wrong | record it in the design, so NetBox gets it |
| a planned change not made yet | neither: it is pending | make the change, or wait |

The change records decide. "Fix" never means "copy the network into NetBox": that would approve every unreviewed change by accident, and NetBox would stop being the intended state (NetBox documentation, "Introduction": "automated import of live network state is strongly discouraged").

Why not let the script fix what it finds? It could: it knows both values. What it can't know is whether the change was approved, because neither side of the comparison says. Putting the router back automatically would undo an emergency fix as readily as a mistake. Updating NetBox automatically would approve a mistake as readily as a fix. So the script does the part that is mechanical, and leaves a short list for the part that needs a person.

### Reading the actual state

`ip -j addr show` prints a router's addresses as JSON (JavaScript Object Notation), one object per interface with an `addr_info` list. Asking the kernel, rather than FRR's configuration, catches addresses configured any way at all, including by hand with `ip addr add`, which FRR's configuration never shows. Two kinds are left out because NetBox doesn't describe them: `eth0`, the lab platform's own management network, and `127.0.0.0/8` on `lo`.

## Part 1 — The drift report

### The idea

`drift.py` builds two sets of `(interface, address)` pairs per router, one from NetBox and one from the router, and prints the differences each way: Python's set difference `have - want` is what the router has and NetBox doesn't.

```show
title: Two reads, one comparison
text: Step through drift.py for r3.
simplifies: One router is drawn; the script does the same for each active router in NetBox.
tables:
  "r3":
    columns: [address, NetBox, router]
    rows: []
simulate:
  - caption: "drift.py asks NetBox for r3's addresses: the intended state."
    send:
      - {path: [ctl, sw1, netbox], label: "GET ip-addresses?device=r3", color: "#1c7ed6"}
      - {path: [netbox, sw1, ctl], label: "200: 4 addresses", color: "#c2255c", at: 1.2}
    tables: {"r3": {set: [[10.255.0.3/32, yes, "?"], [10.0.0.3/31, yes, "?"], [10.0.0.5/31, yes, "?"], [192.168.0.3/24, yes, "?"]]}}
  - caption: "It logs in to r3 over SSH and runs ip -j addr show: the actual state."
    send:
      - {path: [ctl, sw1, r3], label: "ssh: ip -j addr show", color: "#e8590c"}
      - {path: [r3, sw1, ctl], label: "JSON: 5 addresses", color: "#c2255c", at: 1.2}
    tables: {"r3": {set: [[10.255.0.3/32, yes, yes], [10.0.0.3/31, yes, yes], [10.0.0.5/31, yes, yes], [192.168.0.3/24, yes, yes], [10.255.0.99/32, "no", yes]]}}
  - caption: "The difference: 10.255.0.99/32 is on the router and not in NetBox. That is one line of the report."
    tables: {"r3": {set: [[10.255.0.3/32, yes, yes], [10.0.0.3/31, yes, yes], [10.0.0.5/31, yes, yes], [192.168.0.3/24, yes, yes], [10.255.0.99/32, "no", "yes: drift"]]}}
```

**Predict.** The routers were configured from NetBox in `sot-nb-inventory`. How many differences will the report list?

**Task 1.** Write `/root/sot/reconcile/drift.py`, run it, and keep its report:

```bash on:ctl
cd /root/sot/reconcile
cat > drift.py <<'EOF'
#!/usr/bin/env python3
"""drift.py: for every active router in NetBox, compare the IPv4 addresses NetBox records with the ones the router has."""
import json
import os
import subprocess

import pynetbox

nb = pynetbox.api(os.environ["NETBOX_URL"], token=os.environ["NETBOX_TOKEN"])


def intended(device):
    """{(interface, address)} recorded in NetBox for this device."""
    return {(ip.assigned_object.name, ip.address) for ip in nb.ipam.ip_addresses.filter(device=device.name)}


def actual(host):
    """{(interface, address)} configured on the router, read over SSH."""
    out = subprocess.run(["ssh", host, "ip", "-j", "addr", "show"], capture_output=True, text=True, timeout=30,
                         check=True).stdout
    found = set()
    for link in json.loads(out):
        if link["ifname"] == "eth0":
            continue
        for a in link.get("addr_info", []):
            if a["family"] == "inet" and not a["local"].startswith("127."):
                found.add((link["ifname"], f"{a['local']}/{a['prefixlen']}"))
    return found


drift = 0
for device in nb.dcim.devices.filter(status="active", has_primary_ip=True):
    host = device.primary_ip4.address.split("/")[0]
    want, have = intended(device), actual(host)
    for ifname, address in sorted(have - want):
        print(f"{device.name} {ifname} {address}: on the router, not in NetBox")
        drift += 1
    for ifname, address in sorted(want - have):
        print(f"{device.name} {ifname} {address}: in NetBox, not on the router")
        drift += 1
print(f"{drift} difference(s)" if drift else "no drift: NetBox and the routers agree")
EOF
python3 drift.py | tee report-1.txt
```

| Line | What it does |
|---|---|
| `nb.ipam.ip_addresses.filter(device=...)` | every address NetBox assigns to that device's interfaces; pynetbox fetches all pages |
| `ssh host ip -j addr show` | the router's addresses as JSON, through the same key Ansible uses |
| `a["family"] == "inet"` | IPv4 only |
| `have - want`, `want - have` | set differences, one for each direction |
| `tee report-1.txt` | prints the report and saves it |

### What happened

```text
r1 lo 10.255.1.53/32: on the router, not in NetBox
r3 lo 10.255.0.99/32: on the router, not in NetBox
2 difference(s)
```

The Predict: two. Every other address agrees, as it should: the routers were configured from NetBox. The two differences are on the loopbacks, and nothing in FRR's configuration shows them: `show running-config` on r1 has only `10.255.0.1/32` under `interface lo`. They were added in the kernel, by hand, before automation arrived.

The **NetBox next to the routers** test on the **Tests** panel shows the same comparison side by side, for a quick look.

```show
title: "r3, read twice: what NetBox records and what the router has"
text: "Step through drift.py's two sets for r3, as Task 1's report and the earlier labs' runs give them."
simplifies: "One router; r1 gets the same treatment. The router column is read off the report: it lists only differences, so every address it doesn't name is on both sides. eth0 and 127.0.0.1 are left out, as drift.py leaves them out."
scene:
  type: table
  from: "sot-nb-reconcile, drift.py report-1.txt; NetBox's r3 addresses from sot-nb-load and sot-nb-ipam"
tables:
  "r3's IPv4 addresses":
    columns: [interface and address, in NetBox (intended), on r3 (actual)]
    rows:
      - [eth1 192.168.0.3/24, "", ""]
      - [eth2 10.0.0.3/31, "", ""]
      - [eth3 10.0.0.5/31, "", ""]
      - [lo 10.255.0.3/32, "", ""]
simulate:
  - caption: "First read: the intended state. NetBox records four addresses on r3: management, the two links and the loopback."
    tables: {"r3's IPv4 addresses": {set: [[eth1 192.168.0.3/24, "yes", ""], [eth2 10.0.0.3/31, "yes", ""], [eth3 10.0.0.5/31, "yes", ""], [lo 10.255.0.3/32, "yes", ""]]}}
  - caption: "Second read: the actual state, from ip -j addr show over SSH. r3 has the same four, and one more on its loopback."
    tables: {"r3's IPv4 addresses": {set: [[eth1 192.168.0.3/24, "yes", "yes"], [eth2 10.0.0.3/31, "yes", "yes"], [eth3 10.0.0.5/31, "yes", "yes"], [lo 10.255.0.3/32, "yes", "yes"], [lo 10.255.0.99/32, "no", "yes"]]}}
  - caption: "The comparison: the pair on r3 and not in NetBox (have minus want) becomes one line of the report. Nothing is in NetBox and missing from r3."
    mark: {"r3's IPv4 addresses": {lo 10.255.0.99/32: bad}}
```

```quiz
question: "Why does drift.py read the router's kernel with ip -j addr instead of FRR's running configuration?"
choices:
  - text: "An address added by hand with ip addr add is in the kernel but not in FRR's configuration, and it still routes"
    correct: true
    why: "Both mystery addresses are exactly that kind. Reading the configuration alone would have missed them."
  - text: "FRR has no command to show addresses"
    why: "show interface does; but a configuration file only shows what FRR was told, not everything the router has."
  - text: "JSON is faster than text"
    why: "JSON is easier to parse reliably; that is not why the kernel is the better source here."
```

## Part 2 — The network is wrong

### The idea

Read the change records:

```bash on:ctl
cat /root/sot/reconcile/changes.txt
```

`10.255.0.99/32` appears in none of them, and not in the design either. It is an unapproved change on r3, and OSPF advertises it to r1 and r2, so packets for it reach r3. The design is right and the network is wrong: remove it from r3. Because it was added in the kernel and not through FRR, `frr-reload.py` would never remove it; it has to go the same way it came.

```show
title: The stray address leaves the network
text: "Live: OSPF on the r1–r3 link. When the address goes, r3 tells its neighbors in a link-state update."
live:
  link: r1:eth3
  filter: proto 89
simulate:
  - caption: "On r3, ip addr del removes 10.255.0.99/32 from lo. FRR's zebra sees the address go, and OSPF drops it from r3's router LSA (link-state advertisement)."
    send:
      - {path: [ctl, sw1, r3], label: "(on r3) ip addr del", color: "#e8590c"}
  - caption: "r3 floods its new router LSA to r1 and r2; both remove 10.255.0.99/32 from their routing tables."
    send:
      - {from: r3, to: r1, label: "LS Update", color: "#2b8a3e"}
      - {from: r3, to: r2, label: "LS Update", color: "#2b8a3e"}
```

**Predict.** Once the address is gone from r3, what will `show ip route 10.255.0.99` on r1 show?

**Task 2.** On `r3`, remove the address:

```bash on:r3
ip addr del 10.255.0.99/32 dev lo
ip -4 addr show dev lo
```

- `ip addr del 10.255.0.99/32 dev lo`: removes exactly that address from the loopback; `10.255.0.3/32`, the designed one, stays.

### What happened

r3's loopback now has `127.0.0.1/8` and `10.255.0.3/32` only. On r1, `show ip route 10.255.0.99` falls back to the default route through r3, because no OSPF route covers it any more: the Predict. Run `python3 drift.py` on `ctl`: one difference left, r1's.

```quiz
question: "Instead of removing 10.255.0.99/32 from r3, a colleague suggests adding it to NetBox, 'so the report is clean'. What is wrong with that?"
choices:
  - text: "It approves an unreviewed change after the fact; NetBox would then describe what happened, not what was intended"
    correct: true
    why: "The report would be clean and the network would still carry an address nobody can explain."
  - text: "NetBox refuses addresses that are already on a router"
    why: "NetBox doesn't know what is on the routers; it would accept it."
  - text: "Nothing: either direction removes the drift"
    why: "Either removes the difference; only one keeps NetBox meaning 'intended'."
```

## Part 3 — NetBox is wrong

### The idea

`10.255.1.53/32` on r1 is CHG-0457: approved, done on 12 December, "NetBox: not recorded yet". The network is right; the design is missing a fact. Recording it goes where every fact goes: into the design as code, then into NetBox through the loader. Adding it by hand in NetBox would work today, but the design would no longer describe NetBox.

```show
title: The design catches up
text: "Step through recording CHG-0457: the design, the loader, and the comparison again."
simplifies: "Each command's output trimmed to its last line, with the recap's column padding removed; the loader's task lines are left out."
scene: {type: terminal, host: "root@ctl: /root/sot", prompt: "#", from: "sot-nb-reconcile, NetBox 4.7.7, netbox.netbox 3.24.0 on ctl"}
simulate:
  - caption: "gen_design.py now has the service prefix and the resolver's address on r1 lo. Its checks pass, and the counts grow by one prefix and one address."
    run:
      cmd: cd /root/sot/design && python3 gen_design.py
      out: "/root/sot/design/network.yml: 3 devices, 12 interfaces, 3 cables, 6 prefixes, 11 IP addresses"
      hl: {6 prefixes: ok, 11 IP addresses: ok}
  - caption: "The loader changes two tasks: Prefixes creates 10.255.1.0/24, and IP addresses creates 10.255.1.53/32 on r1 lo. Everything else is ok."
    run:
      cmd: cd /root/sot/ansible && ansible-playbook load.yml
      out: "localhost : ok=11 changed=2 unreachable=0 failed=0 skipped=0 rescued=0 ignored=0"
      hl: {changed=2: warn}
  - caption: "drift.py reads NetBox and the routers again. Both differences are gone, each fixed on the side that was wrong."
    run:
      cmd: cd /root/sot/reconcile && python3 drift.py
      out: "no drift: NetBox and the routers agree"
      hl: {"no drift": ok}
```

**Predict.** You add only the address to the design, not a prefix for it. What will `gen_design.py` do?

**Task 3.** In `/root/sot/design/gen_design.py`, add the resolver's address to `EXTRA_ADDRESSES`, with the change in its description:

```python
EXTRA_ADDRESSES = [  # (device, interface, address, description): addresses outside the router design
    ("r1", "lo", "10.255.1.53/32", "DNS resolver (CHG-0457)"),
]
```

Run `python3 gen_design.py`. The Predict: it stops, `10.255.1.53/32 is in no prefix of the plan`. The design check from `sot-nb-load` is doing its job: Kestrel Water's plan has no prefix for service addresses yet. Add one to `EXTRA_PREFIXES`:

```python
EXTRA_PREFIXES = [  # prefixes outside the router links and loopbacks: {"prefix": ..., "status": ..., "description": ...}
    {"prefix": "10.255.1.0/24", "status": "active", "description": "service addresses"},
]
```

Then write the design, load it, and compare again:

```bash on:ctl
cd /root/sot/design && python3 gen_design.py
cd /root/sot/ansible && ansible-playbook load.yml
cd /root/sot/reconcile && python3 drift.py
```

### What happened

```text
/root/sot/design/network.yml: 3 devices, 12 interfaces, 3 cables, 6 prefixes, 11 IP addresses
...
localhost                  : ok=11   changed=2    unreachable=0    failed=0    skipped=0    rescued=0    ignored=0
no drift: NetBox and the routers agree
```

Two tasks changed: `Prefixes` created `10.255.1.0/24` and `IP addresses` created the resolver's address on r1 lo. NetBox now records it, with the change that approved it, and the report is clean. The next run of `site.yml` will also write `10.255.1.53/32` under `interface lo` in r1's FRR configuration, so the address no longer depends on a hand command: it is managed like every other address.

Intended and actual state agree again, each difference fixed on the side that was wrong. Run `drift.py` on a schedule and a new difference shows up the day it appears, not months later.

```quiz
question: "Next week drift.py reports 'r2 eth3 10.0.0.4/31: in NetBox, not on the router'. What is the first thing to find out?"
choices:
  - text: "Whether a change removed it on purpose (the change records), or something went wrong on r2"
    correct: true
    why: "The direction of the fix depends on that answer, as it did for both addresses in this lab."
  - text: "Nothing: run site.yml, NetBox is always right"
    why: "Usually that is the fix, but an approved change that removed the link would make NetBox the wrong side."
  - text: "Delete the address from NetBox so the report is clean"
    why: "That would make NetBox follow the network without knowing why the address went."
```

## Summary

- Drift is any difference between what NetBox says and what the network has. NetBox doesn't read the network, so finding drift is a separate job: read both sides and compare.
- Your script compared the IPv4 addresses on each router with NetBox's, in both directions, and found two that NetBox didn't have.
- It read the router's kernel, not FRR's configuration, because an address added there by hand never shows in the configuration.
- A difference doesn't say which side is wrong. The change records do, and a person reads them.
- An unapproved change is fixed on the network. You removed the stray address from r3 the same way it had been added.
- An approved change that nobody recorded is fixed in the design. You added the address and its prefix there, and the loader carried them into NetBox.
- Your last report found no drift. A report made in the middle of a change can show a difference that is gone a minute later, so run it again before you act.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Drift | any difference between the intended state and the actual state | Drift |
| Intended state | what NetBox says the network should be | Drift |
| Actual state | what the network has | Drift |
| Pending change | a planned change not made yet, so neither side is wrong | Which side is wrong |
| Change records | the team's list of changes, which decides which side of a difference is wrong | Which side is wrong |
| Kernel addresses | every address the router has, however it was configured | Reading the actual state |
| Set difference | what one set has and the other doesn't, taken once in each direction | Part 1 — The drift report |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check sot-nb-reconcile
```

## Security lens

- An address on a router that nobody can explain is a security finding, not only a data error: it can be a leftover test, a misconfiguration, or something placed there deliberately. Drift reports find what reviews of configuration files miss.
- `drift.py` logs in to every router. Give its account read-only rights on the routers where the platform allows it, and a read-only NetBox token: a report should never change anything.
- The fix for an unapproved change was a change too. In a real team it gets its own change record, so the next reader of `changes.txt` knows why `10.255.0.99/32` went.

## Further consideration

1. `drift.py` compares addresses only. Which other facts would you compare next, and where would you read each on the router: interfaces, cable neighbors through LLDP, OSPF neighbors?
2. When should a drift report fix differences by itself, and when should it only report them? Think about the two directions in this lab.

## Reference

- [NetBox documentation: Introduction](https://netboxlabs.com/docs/netbox/introduction/): desired state versus operational state; automated import of live state discouraged (Concepts)
- [NetBox documentation: Planning Your Move](https://netboxlabs.com/docs/netbox/getting-started/planning/): a source of truth is only as good as the data it holds (Concepts)
- [pynetbox documentation](https://netboxlabs.com/docs/sdks/pynetbox/): `filter()` and paging (Part 1)
- [ip-address(8)](https://man7.org/linux/man-pages/man8/ip-address.8.html) and [ip(8)](https://man7.org/linux/man-pages/man8/ip.8.html): `ip -j addr show`, `ip addr del` (Concepts, Parts 1 and 2)
- [Python documentation: set types](https://docs.python.org/3/library/stdtypes.html#set-types-set-frozenset): set difference (Part 1)
- [FRR documentation: OSPFv2](https://docs.frrouting.org/en/latest/ospfd.html) and [zebra](https://docs.frrouting.org/en/latest/zebra.html): interface addresses learned from the kernel, the router LSA (Part 2)
- J. Schoenwaelder, ["RFC 3535: Overview of the 2002 IAB Network Management Workshop"](https://www.rfc-editor.org/rfc/rfc3535.html), May 2003: operator requirements 2 and 3, telling configuration from operational state and comparing them (§3) (Introduction)
- M. Bjorklund, J. Schoenwaelder, P. Shafer, K. Watsen, R. Wilton, ["RFC 8342: Network Management Datastore Architecture (NMDA)"](https://www.rfc-editor.org/rfc/rfc8342.html), March 2018: why configured and operational values can differ (§2) (Introduction, Concepts)
