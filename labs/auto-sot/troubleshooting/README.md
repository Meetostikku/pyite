# NetBox source-of-truth troubleshooting

## Introduction

**What this lab is about.** In the `sot-nb` series you built a network that is configured from its
source of truth: NetBox holds the design, Ansible reads it as its inventory, templates turn it into
router configuration, and nobody edits a router by hand. `sot-primer`, the first lesson of this module,
explains why teams work that way. Such a network has a way of failing that a hand-configured one doesn't:
the data travels through several steps before it reaches a router, so a fault can show up far from where
it was made. This lab is practice in following the data, step by step, to the first place it goes wrong,
and fixing it there.

**Where this lab fits.** This is the last lesson of the module "NetBox as the source of truth", after the
five `sot-nb` labs (`sot-nb-model` to `sot-nb-reconcile`) and the reading `sot-reading-ipam`. It uses the
same network, the same NetBox and the same nightly job, and hands you three tickets to work.

## Before you start

- The `sot-nb` series: NetBox's objects and its application programming interface (API) tokens, NetBox as Ansible's inventory, templates per role, next-free allocation.
- `sot-reading-ipam`: how NetBox records prefixes and addresses.

You also need the basics of OSPF (Open Shortest Path First), and to be at home on an FRR router's command line.

## Scenario

Kestrel Water's routers are configured every night by one job on `ctl`: `ansible-playbook site.yml` in `/root/sot/ansible`, with NetBox as the inventory. Nobody edits a router by hand. It is Monday morning, and three tickets are waiting. Each is about one fault, and in this network a fault in the routers usually starts as a fault in the data.

Work each ticket with the same five steps:

1. Reproduce it: run what the user ran, or look where the user looked.
2. Follow the data: NetBox's record, then what the inventory made of it, then what the template made of that, then the router.
3. Find the first place where it differs from what the change records say.
4. Fix it there, with the smallest change, and let the normal job carry the fix to the network.
5. Confirm on the routers themselves.

The nodes, with their Internet Protocol (IP) addresses on the lab's local area network (LAN):

| Node | Platform | Role | Lab LAN address |
|---|---|---|---|
| `ctl` | Debian 13: Ansible with netbox.netbox, pynetbox | runs the nightly job; you work here | `eth1` `192.168.0.10/24` |
| `netbox` | NetBox 4.7.7 (with `pg` and `valkey` behind it) | the source of truth | `eth1` `192.168.0.20/24` |
| `r1`, `r2` | FRR 10.4, North Works | core routers | `eth1` `192.168.0.1`, `.2` |
| `r3` | FRR 10.4, South Reservoir | the site's uplink | `eth1` `192.168.0.3` |

The links: `r1–r2` `10.0.0.0/31`, `r1–r3` `10.0.0.2/31`, `r2–r3` `10.0.0.4/31`, all in OSPF area 0.

| Ticket | From | What they wrote |
|---|---|---|
| 1 | the night operator | "The nightly configuration job failed this morning, before it touched any router. It ran fine last week." |
| 2 | North Works operations | "Since the weekend, nothing at North Works reaches anything beyond our own routers. r1 and r2 have no way out." |
| 3 | the network team | "The r2–r3 link went in on Friday, CHG-0460. It shows up and cabled, but OSPF never came up over it." |

The change records are in `/root/sot/changes.txt`. NetBox's web login, a test login for this lab, is in `/root/sot/web-login.txt` (user, then password). The **Tests** panel runs the nightly job now, and shows NetBox next to the routers.

**What's real here.** NetBox, the inventory plugin, the templates and FRR are the same as in the `sot-nb` series. The routers start from the configuration the last successful nightly run left on them; NetBox starts with the records it had then. Both take about half a minute after the lab starts to be ready.

## Concepts for this lab

### Where a fault can sit

Data travels a long way here before it becomes a router's configuration, and each step can change it:

```mermaid
flowchart LR
  N["NetBox record<br/>(role, interface, address)"] --> T["API answer<br/>(token, permission)"]
  T --> I["inventory<br/>(hosts, groups, host vars)"]
  I --> P["play<br/>(hosts: a group)"]
  P --> J["template<br/>(lines per field)"]
  J --> R["router<br/>(frr-reload)"]
```

Ask the same question at each step: "is this what the change records say it should be?". The first step where the answer is no is where the fault is, and the place to fix it. A fix later in the chain, on a router or in a rendered file, is undone at the next nightly run.

The chain has a price and a reward. The price is that a fault can show up several steps away from where it was made. The reward is that every step can be read on its own, so you never have to guess. The shape is not new either: when network operators listed their needs at a workshop in 2002, they described configurations "stored in central master databases and transformed into formats that can be pushed to devices" ([RFC 3535 (Request for Comments) §3](https://www.rfc-editor.org/rfc/rfc3535.html#section-3)).

### Reading NetBox's answers

NetBox's API says why it refuses. An HTTP (Hypertext Transfer Protocol) status 403 (Forbidden) with `{"detail": "..."}` comes with a reason: a missing token, a token NetBox doesn't know, an expired one, or a token whose user may not do this. A 400 (Bad Request) names the field it didn't accept. Read the `detail` before guessing.

The habit rests on HTTP itself. A status that starts with 4 means that "the client seems to have erred", and the specification asks the server to send an explanation along with it ([RFC 9110 §15.5](https://www.rfc-editor.org/rfc/rfc9110.html#section-15.5)). The number tells you which side to look at; the text tells you why.

### Two tools for looking

- `ansible-inventory --graph` and `ansible-inventory --host <router>` show exactly what Ansible got from NetBox: the groups, and every host variable.
- `ansible-playbook site.yml --check --diff` shows what the templates would write, line by line, without touching a router.

Neither command changes anything, so you can run them as often as you like, before and after a fix. Ansible's documentation is plain about the limit of the second: "Check mode is just a simulation" ([Ansible: check mode](https://docs.ansible.com/projects/ansible/latest/playbook_guide/playbooks_checkmode.html)). It shows what would be written. Only the routers can show what is true.

## Part 1 — Ticket 1: the nightly job fails

### Where to look

The job failed before touching a router, so look at the first thing it does: ask NetBox for the inventory. Reproduce it exactly as the job runs:

```bash on:ctl
cd /root/sot/ansible
ansible-playbook site.yml
```

Read the first warning, the inventory's, to the end. It doesn't quote NetBox: it names `netbox-version`, a field the plugin expected in NetBox's first answer and didn't find, so that answer was something else. Ask NetBox directly with the same token, so nothing stands between you and the answer:

```bash on:ctl
curl -s -H "Authorization: Bearer $NETBOX_TOKEN" "$NETBOX_URL/api/dcim/devices/?limit=1"
cat /root/sot/changes.txt
```

- The first command sends one request with the job's token, from `/root/sot/netbox.env`, and prints NetBox's answer.
- The second shows what changed recently. A change that coincides with "ran fine last week" is worth reading twice.

```show
title: One request, one reason
text: Step through what NetBox checks before it answers an API request.
simplifies: "NetBox's other checks (allowed IPs, write permission) are drawn as one step."
simulate:
  - caption: "The request carries a v2 token: nbt_, then the token's key, a dot, and its secret. NetBox looks the key up first."
    send:
      - {path: [ctl, sw1, netbox], label: "GET devices + Bearer nbt_…", color: "#1c7ed6", pdu: {proto: HTTP request, Method: GET, Path: "/api/dcim/devices/", Authorization: "Bearer nbt_<key>.<secret>"}, tag: [Authorization]}
  - caption: "If the key exists, NetBox checks the secret against its stored checksum, then the expiry date, then the token's permissions."
  - caption: "The first check that fails decides the answer: 403, with a detail saying which. Only when all of them pass does the device list come back."
    send:
      - {path: [netbox, sw1, ctl], label: "403, or the list", color: "#c2255c"}
```

**Predict.** Before you look at the answer: which of NetBox's checks would a token fail if the user's password changed, but nothing else did?

**Task 1.** Make the nightly job reach NetBox again, with the smallest change that agrees with the change records, and keep the token out of every playbook. Test it with **The nightly job, run now**: the job should get past the inventory (it may still find other problems).

**What the check confirms.** It reads `/root/sot/netbox.env` as the job does, sends one request with its token and expects NetBox to answer it, then runs `ansible-inventory` and expects r1, r2 and r3.

## Part 2 — Ticket 2: North Works has no way out

### Where to look

The way out of North Works is the default route that r3, the uplink, announces into OSPF. Start on a router, then follow the data back:

```bash on:r1
show ip route
show ip ospf neighbor
```

- The first shows r1's routes and where each came from: is there a default route among them?
- The second shows whether OSPF itself is up: if r1's neighbors are `Full`, the routers talk, and the question is what r3 tells them.

Then look at what r3 was told to do, and why:

```bash on:ctl
cd /root/sot/ansible
ansible-inventory --graph
ansible-inventory --host r3 | jq '{device_roles, sites}'
grep -n 'hosts:\|src:' site.yml
```

- `--graph`: which groups each router is in.
- `--host r3`: r3's own variables from NetBox.
- `grep` on `site.yml`: which group each play configures, and with which template.

```show
title: Which play configures r3?
text: "Step through how a router finds its play, on a healthy run: sot-nb-inventory's site.yml and inventory, before any ticket."
simplifies: "From sot-nb-inventory, not this lab's ticket. The tree leaves out the site groups and ungrouped; the grep is the one this Part asks for, run on that lab's site.yml, with the two template lines cut after src."
scene:
  - {type: terminal, host: "root@ctl: /root/sot/ansible", prompt: "#", from: "sot-nb-inventory, grep -n on its site.yml (Task 3)"}
  - type: tree
    from: "sot-nb-inventory, ansible-inventory -i netbox.yml --graph (What happened, Part 1)"
    nodes:
      - {id: all, label: all}
      - {id: core, parent: all, label: device_roles_core_router}
      - {id: core_r1, parent: core, label: r1, hidden: true}
      - {id: core_r2, parent: core, label: r2, hidden: true}
      - {id: edge, parent: all, label: device_roles_edge_router}
      - {id: edge_r3, parent: edge, label: r3, hidden: true}
simulate:
  - caption: "Each play names one group in its hosts line, and one template. The group is the play's only link to the routers."
    run:
      cmd: "grep -n 'hosts:\\|src:' site.yml"
      out: |
        3:  hosts: device_roles_core_router
        7:      ansible.builtin.template: {src: templates/core.j2, …}
        14:  hosts: device_roles_edge_router
        18:      ansible.builtin.template: {src: templates/edge.j2, …}
      hl: {"device_roles_core_router": info, "device_roles_edge_router": info, "templates/edge.j2": info}
    mark: {core: {text: "play 1: core.j2", tone: info}, edge: {text: "play 2: edge.j2", tone: info}}
  - caption: "The inventory fills each group from the role each device has in NetBox (group_by: device_roles): r1 and r2 are core routers."
    add: [core_r1, core_r2]
  - caption: "r3's role in NetBox is Edge router, so it lands in device_roles_edge_router, and only the edge play, with edge.j2, configures it."
    add: [edge_r3]
    mark: {edge_r3: {text: edge.j2, tone: ok}}
  - caption: "So a router's configuration follows its group, and its group follows its record in NetBox. A router in neither group is configured by neither play, and no error says so."
```

**Predict.** If a router is listed under the wrong group, will the `PLAY RECAP` show a failure?

**Task 2.** Give North Works its way out again, as CHG-0461 describes, fixing it where the fault starts, and let the nightly job carry it to the routers. Confirm on r1.

**What the check confirms.** It reads r3's record in NetBox and compares it with CHG-0461, then checks on r1 that the default route is there and learned through OSPF.

## Part 3 — Ticket 3: the new link never came up

### Where to look

The link is cabled and both interfaces are up, so start with what each end has, then with where it came from:

```bash on:r2
show interface eth3
show ip ospf interface eth3
```

(`-n` stops `ssh` from reading the rest of the block as its input.)

```bash on:ctl
ssh -n 192.168.0.3 ip -4 addr show dev eth3
curl -s -H "Authorization: Bearer $NETBOX_TOKEN" "$NETBOX_URL/api/ipam/ip-addresses/?parent=10.0.0.4/31" | jq '.results[] | {address, vrf: .vrf.name, role: .role.value, interface: .assigned_object.name, device: .assigned_object.device.name}'
```

- `show interface eth3` and `show ip ospf interface eth3` on r2: its address on the link, and what OSPF does there.
- `ssh 192.168.0.3 ip -4 addr show dev eth3`: r3's address on the same link, read from ctl.
- The `curl` line: every address NetBox records inside the link's prefix, with its VRF (Virtual Routing and Forwarding table), its role and where it is assigned. `parent=` filters addresses by the prefix they fall in.

Compare all three with CHG-0460. If NetBox holds something it normally refuses, ask which rule let it in: `sot-reading-ipam` explains where NetBox enforces unique addresses and where it doesn't.

```show
title: Two ends, one link
text: Step through what a point-to-point OSPF link needs from its two ends.
simplifies: OSPF's Hello fields other than the source address are left out.
simulate:
  - caption: "Each end of a /31 needs one of its two addresses, and they must differ: the two ends are two different hosts on the link."
    send:
      - {from: r2, to: r3, label: "Hello from r2's address", color: "#1c7ed6"}
  - caption: "Each router reads the source address of the other's Hellos as its neighbor's address. Where the two ends' addresses aren't one each of the pair, the adjacency doesn't form the way it should."
    send:
      - {from: r3, to: r2, label: "Hello from r3's address", color: "#1c7ed6"}
  - caption: "So check the pair, in NetBox and on both routers: two addresses, one per end, both inside the link's /31."
```

**Predict.** NetBox's global table normally refuses a second copy of an address. Name one kind of address it lets through anyway.

**Task 3.** Bring the r2–r3 link up as CHG-0460 describes, fixing it where the fault starts, and let the nightly job carry it to the routers. Confirm on r2.

**What the check confirms.** It lists the addresses NetBox records in `10.0.0.4/31` and compares them with CHG-0460, then checks on r2 that r3 is a `Full` OSPF neighbor over eth3.

## Summary

- The routers are configured by one nightly job that reads NetBox, so a fault on a router usually starts as a fault in the data.
- Data passes through several steps before it becomes a router's configuration, and each step can change it. Every step can be read on its own, so you never have to guess.
- Ask the same question at each step: is this what the change records say it should be? The first step where the answer is no is the place to fix.
- A fix made later in the chain, on a router or in a rendered file, is undone at the next nightly run.
- Read a tool's answer to the end before you guess; it often says why.
- Listing the inventory and running the playbook in check mode change nothing, so you can use both before and after a fix.
- Check mode is a simulation. Only the routers show what is true, so every fix is confirmed there.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Nightly job | the one playbook run that configures the routers, with NetBox as its inventory | Scenario |
| Change records | what each step of the data is compared with | Where a fault can sit |
| Reproduce | run what the user ran, or look where the user looked | Scenario |
| First wrong step | the first place where the data differs from the change records, and the place to fix it | Where a fault can sit |
| Inventory listing | what Ansible got from NetBox: the groups and every host variable | Two tools for looking |
| Check mode | a simulation that shows what the templates would write, without touching a router | Two tools for looking |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check sot-troubleshooting
```

Each check reads NetBox's records and the routers' own state; none of them reads the rendered files, so a fix on a router alone doesn't pass.

## Security lens

- A rotated token is a security control working: old tokens stop. Give each job its own token, named for it, so a rotation tells you exactly which jobs need a new one, and keep tokens in one file (`netbox.env`) rather than in playbooks.
- The web login can make tokens for its own user, through the API too. Protect it like any credential that can create other credentials.
- Anyone who may edit a device's role or an address in NetBox decides what the nightly job does to the network. NetBox's permissions, and its change log, are part of the network's change control.

## Further consideration

1. Two of these faults gave no error at all: the job "succeeded". Which checks would you add after the nightly run, so the job itself notices a router that no play configured, or a link with no OSPF neighbor?
2. NetBox accepted data that broke the network. Where would you add a rule that refuses it before it is saved: in NetBox (custom validation), in the design as code, or in the job?

## Reference

- [NetBox documentation: REST API Overview](https://netboxlabs.com/docs/netbox/integrations/rest-api/): v2 tokens, the `Bearer` header, expiry and allowed IPs, the 403 answer, provisioning a token (Concepts, Part 1)
- [NetBox documentation: Devices](https://netboxlabs.com/docs/netbox/models/dcim/device/) and [Device roles](https://netboxlabs.com/docs/netbox/models/dcim/devicerole/) (Part 2)
- [NetBox documentation: IP addresses](https://netboxlabs.com/docs/netbox/models/ipam/ipaddress/) and [Miscellaneous parameters, ENFORCE_GLOBAL_UNIQUE](https://netboxlabs.com/docs/netbox/configuration/miscellaneous/): roles, uniqueness in the global table (Part 3)
- [NetBox documentation: Custom validation](https://netboxlabs.com/docs/netbox/customization/custom-validation/) (Further consideration)
- [netbox.netbox.nb_inventory](https://docs.ansible.com/projects/ansible/latest/collections/netbox/netbox/nb_inventory_inventory.html) (collection 3.24.0): `group_by`, the token from `NETBOX_TOKEN` (Parts 1 and 2)
- [Ansible: Patterns, targeting hosts and groups](https://docs.ansible.com/projects/ansible/latest/inventory_guide/intro_patterns.html) (Part 2)
- [FRR documentation: OSPFv2](https://docs.frrouting.org/en/latest/ospfd.html): `default-information originate`, neighbors, point-to-point interfaces (Parts 2 and 3)
- [RFC 3021: Using 31-Bit Prefixes on IPv4 Point-to-Point Links](https://www.rfc-editor.org/rfc/rfc3021.html) (Part 3)
- J. Schoenwaelder, ["RFC 3535: Overview of the 2002 IAB Network Management Workshop"](https://www.rfc-editor.org/rfc/rfc3535.html), May 2003: operator requirement 9 (§3) (Concepts)
- R. Fielding, M. Nottingham, J. Reschke (eds.), ["RFC 9110: HTTP Semantics"](https://www.rfc-editor.org/rfc/rfc9110.html), June 2022: client errors and their explanation (§15.5) (Concepts)
- [Ansible: Validating tasks, check mode and diff mode](https://docs.ansible.com/projects/ansible/latest/playbook_guide/playbooks_checkmode.html): check mode is a simulation (Concepts)
