# Loading the design into NetBox with Ansible

## Introduction

**What this lab is about.** In `sot-nb-model` you entered one router into NetBox, by hand and with a
script. A real design is bigger, and it changes: typing it into web forms, or writing one more script for
each change, doesn't keep up. This lab treats the design as code. One program holds the network's facts
and checks that they hold together, writes them out as one data file, and an Ansible playbook loads that
file into NetBox. Run it again and nothing changes, which is how you know the loader can be trusted with
every later change. `sot-primer`, the first lesson of this module, explains why the design lives in one
place and why it is reviewed before it goes in.

**Where it came from.** The data file is YAML (YAML Ain't Markup Language), a format designed to be read
by people as well as programs. Clark Evans, Oren Ben-Kiki and Ingy döt Net published YAML 1.0 in early 2004, after three years of design work on a mailing list ([YAML 1.2.2, §1.2](https://yaml.org/spec/1.2.2/#12-yaml-history)).

**Where this lab fits.** This is the second of five labs on Kestrel Water's network in the module "NetBox
as the source of truth". It follows `sot-nb-model` and fills NetBox with the whole design. The next lab,
`sot-nb-inventory`, reads that design back out to configure the routers, and `sot-nb-reconcile` uses this
lab's design file and loader again.

## Before you start

- `sot-nb-model`: NetBox's objects, the order they depend on each other, and get-or-create.
- `auto-iac` and the `ans-play` labs: a playbook, a task, a loop, and the `PLAY RECAP` line.

Part 2 also uses two terms from this module's reading on prefixes and addresses: a container, which is a prefix that exists only to hold smaller prefixes, and utilization, which is how full a prefix is.

## Scenario

r1 is in NetBox, entered by hand and by a script. Kestrel Water's three routers have twelve interfaces, three cables and ten addresses between them, and the team will add more. Rather than more one-off scripts, the whole design now lives as code under `/root/sot/design`, and an Ansible playbook loads it into NetBox, as often as it changes.

The nodes, with their Internet Protocol (IP) addresses on the lab's local area network (LAN):

| Node | Platform | Role | Lab LAN address |
|---|---|---|---|
| `ctl` | Debian 13, Ansible with the netbox.netbox collection | runs the loader | `eth1` `192.168.0.10/24` |
| `netbox` | NetBox 4.7.7 | the source of truth (`pg` and `valkey` behind it) | `eth1` `192.168.0.20/24` |
| `r1`, `r2` | FRR 10.4, North Works, core routers | not touched in this lab | `eth1` `192.168.0.1`, `.2` |
| `r3` | FRR 10.4, South Reservoir, edge router | not touched in this lab | `eth1` `192.168.0.3` |

The files are on `ctl`: `/root/sot/design/gen_design.py` (the design) and `/root/sot/ansible/load.yml` (the loader, first half written). Every shell on `ctl` reads `/root/sot/netbox.env`, which sets `NETBOX_URL` and `NETBOX_TOKEN`.

## Concepts for this lab

### Design as code

A design written as code is a program that holds the network's facts as data and **checks them** before anyone uses them. `gen_design.py` lists Kestrel Water's sites, roles, routers, links and prefixes in a few Python lists, builds every interface, cable and address from them, then refuses to write anything if the design doesn't hold together:

- every cable joins two interfaces that exist in the design;
- every address sits inside one of the plan's prefixes;
- no address is used twice.

Only when all three hold does it write `network.yml`, the YAML (YAML Ain't Markup Language) file the loader reads. A mistake stops at your desk, not in NetBox. This is the method of PYITE's own NetBox test network: one generator, one generated data file, one loader.

NetBox checks what it is given as well: it "validates every object prior to it being written to the database", including that references to related objects are valid ([NetBox documentation, Custom Validation](https://netboxlabs.com/docs/netbox/customization/custom-validation/)). So why check twice?

Because the two look at different things. The loader sends NetBox one object at a time, so a mistake in the last address is found after everything before it is already in the database. The design check sees the whole plan at once, before the first object is sent. The price is a second set of rules that you have to keep up to date yourself.

The file in the middle has two kinds of reader: the loader, and people. YAML suits the second. The first of YAML's design goals, in decreasing priority, is that it "should be easily readable by humans" ([YAML 1.2.2](https://yaml.org/spec/1.2.2/), §1.1). A readable file is one a colleague can review as a diff in Git, line by line, before it reaches NetBox.

### The netbox.netbox modules

The netbox.netbox collection gives Ansible one module per kind of NetBox object: `netbox_site`, `netbox_device`, `netbox_device_interface`, `netbox_cable`, `netbox_prefix`, `netbox_ip_address` and many more (collection 3.24.0). Each takes:

- `data`: the object's fields, using **names** for what it points at (`site: North Works`), not ids; the module looks the ids up for you.
- `state: present`: make it exist with these fields. The module looks the object up, creates it if missing, changes only the fields that differ, and reports `changed` only when it wrote. `state: absent` deletes it.
- `netbox_url`, `netbox_token`: where NetBox is and the token; `load.yml` sets them once for the whole group of modules with `module_defaults`.

That is `sot-nb-model`'s get-or-create, done for every field of every object, which is why a second run of a correct loader reports `changed=0` everywhere. That number, `changed=0` on a re-run, is how you prove a loader is **idempotent**.

Ansible's glossary defines the word: an operation is idempotent "if the result of performing it once is exactly the same as the result of performing it repeatedly without any intervening actions" ([Ansible glossary](https://docs.ansible.com/projects/ansible/latest/reference_appendices/glossary.html)). The last four words matter here.

If somebody edits a device in NetBox's web form between two runs, that is an intervening action, and the second run reports a change because it puts the design's value back. So a run that should have changed nothing, and didn't, tells you two things: the loader is sound, and nobody has touched those fields since.

### What the loader talks to

The modules run on `ctl` (the play's host is `localhost`) and talk only to NetBox's API (application programming interface) over the Hypertext Transfer Protocol (HTTP). No router is contacted: the design goes into NetBox as **intended** state. Configuring the routers from it is `sot-nb-inventory`.

## Part 1 — Places, catalog, devices and cables

### The idea

```bash on:ctl
sed -n '/^ROUTERS/,/^]/p;/^LINKS/,/^]/p' /root/sot/design/gen_design.py
```

```text
ROUTERS = {  # name: (site, role, loopback)
    "r1": ("North Works", "Core router", "10.255.0.1/32"),
    "r2": ("North Works", "Core router", "10.255.0.2/32"),
    "r3": ("South Reservoir", "Edge router", "10.255.0.3/32"),
}
LINKS = [  # (a, a interface, b, b interface, the link's /31)
    ("r1", "eth2", "r2", "eth2", "10.0.0.0/31"),
    ("r1", "eth3", "r3", "eth2", "10.0.0.2/31"),
]
```

Three lines of `ROUTERS` become three devices, twelve interfaces and six addresses; two lines of `LINKS` become two cables, two prefixes and four more addresses. The loader's tasks run in the dependency order from `sot-nb-model`: sites and catalog first, then devices, then interfaces, then cables.

```show
title: The loader asks before it writes
text: "Do Task 1 while this card is live: each dot is one of the loader's HTTP requests to netbox, or NetBox's answer."
live:
  link: ctl:eth1
  filter: tcp port 80
```

**Predict.** r1 and its four interfaces are in NetBox already from `sot-nb-model`. On this first run, will the `Devices` task report `changed` for r1?

**Task 1.** Write the design out and run the loader:

```bash on:ctl
cd /root/sot/design && python3 gen_design.py
cd /root/sot/ansible && ansible-playbook load.yml
```

- `python3 gen_design.py`: checks the design and writes `network.yml` next to it.
- `ansible-playbook load.yml`: runs the play; `ansible.cfg` in the folder points it at `localhost.yml`, an inventory of only `localhost`.

### What happened

```text
/root/sot/design/network.yml: 3 devices, 12 interfaces, 2 cables, 5 prefixes, 10 IP addresses
...
TASK [Devices] *****************************************************************
ok: [localhost] => (item=r1)
changed: [localhost] => (item=r2)
changed: [localhost] => (item=r3)

TASK [Interfaces] **************************************************************
ok: [localhost] => (item=r1 lo)
ok: [localhost] => (item=r1 eth1)
changed: [localhost] => (item=r1 eth2)
changed: [localhost] => (item=r1 eth3)
changed: [localhost] => (item=r2 lo)
...
PLAY RECAP *********************************************************************
localhost                  : ok=8    changed=5    unreachable=0    failed=0    skipped=0    rescued=0    ignored=0
```

The Predict: r1 reports `ok`. The module found r1 with the same site, role, type, platform and status, and wrote nothing; r2 and r3 are new.

The `PLAY RECAP` counts **tasks**, not items: five of the eight tasks changed at least one object. Look at what changed among things that existed. North Works changed, because the design gives it a description you didn't type. r1's eth2 and eth3 changed too, because the design describes them `to r2` and `to r3`. The design now wins over what was entered by hand, field by field.

Each task is a loop, one item per object. Each item costs one lookup and at most one write, which the live card showed as a burst of requests. Open **Devices → Devices** in [NetBox](web:netbox:80): there are three routers. Open r1's **Interfaces** tab: eth2 now shows a cable to r2.

```show
title: "Eight tasks, in the order things point at each other"
text: "Step through Task 1's run, task by task: ok means NetBox already matched the design, changed means the loader wrote."
simplifies: "One row for the whole play. A task reports changed when any of its items changed; the per-item lines are shortened into the captions."
scene:
  type: lanes
  lanes: [{load: load.yml}]
  slots: [{sites: Sites}, {mf: Manufacturers}, {types: Device types}, {roles: Device roles}, {plat: Platforms}, {dev: Devices}, {intf: Interfaces}, {cab: Cables}]
  from: "sot-nb-load, Task 1's ansible-playbook load.yml per-task lines, NetBox 4.7.7 (Dec 21)"
simulate:
  - caption: "Places first. North Works gets the description the design gives it, and South Reservoir is new, so Sites reports changed."
    pins: {now: sites}
    mark: {load.sites: {text: changed, tone: warn}}
  - caption: "The catalog: the maker FRRouting and the model FRR router (a manufacturer and a device type) match what you typed in sot-nb-model, so nothing is written."
    pins: {now: types}
    mark: {load.mf: ok, load.types: ok}
  - caption: "Device roles reports changed: Edge router, r3's role, didn't exist yet; Core router did. The FRR platform matches: ok."
    pins: {now: plat}
    mark: {load.roles: {text: changed (Edge router), tone: warn}, load.plat: ok}
  - caption: "Devices: r1 is ok, with the same site, role, type, platform and status; r2 and r3 are created."
    pins: {now: dev}
    mark: {load.dev: {text: "changed: r2, r3", tone: warn}}
  - caption: "Interfaces: r1's lo and eth1 are ok; r1's eth2 and eth3 get their descriptions, to r2 and to r3; r2's and r3's are new."
    pins: {now: intf}
    mark: {load.intf: {text: changed, tone: warn}}
  - caption: "Cables last, because a cable joins two interfaces that must exist. Both are new. PLAY RECAP: ok=8 changed=5, counted in tasks, not items."
    pins: {now: cab}
    mark: {load.cab: {text: "changed: 2 cables", tone: warn}}
```

```quiz
question: "Someone edits network.yml by hand to add a fourth router, then runs gen_design.py. What happens to the edit?"
choices:
  - text: "It is lost: gen_design.py writes network.yml from its own lists every time"
    correct: true
    why: "network.yml is generated; its first line says so. The design lives in gen_design.py."
  - text: "It is kept and merged with the generated data"
    why: "The generator doesn't read network.yml at all; it overwrites it."
  - text: "gen_design.py refuses to run until the edit is removed"
    why: "It checks its own data, not the file it is about to replace."
```

## Part 2 — The IP plan

### The idea

The design's prefixes and addresses are already in `network.yml` (three lists: `prefixes`, `ip_addresses`, `primary_ips`); the loader doesn't load them yet. Addresses come last because each is **assigned to an interface**, and in `data` that is written as the interface's device and name:

```yaml
- address: 192.168.0.2/24
  status: active
  assigned_object: {device: r2, name: eth1}
```

The module turns `{device: r2, name: eth1}` into that interface's id. A device's **primary IPv4** can only be one of its own addresses, so it is set after them.

```show
title: One address, four requests
text: "Step through what netbox_ip_address sends NetBox for r2's eth1 address, as ctl's network card saw it."
simplifies: "The task ran on its own, with the same data as load.yml's address task, so only its requests are shown; the module's opening GET /api/ and /api/status/ checks, TCP and the headers are left out. The paths are cut short."
simulate:
  - caption: "To find the interface, the module first needs r2's id: it looks the device up by name."
    send:
      - {path: [ctl, sw1, netbox], label: "GET devices r2", color: "#1c7ed6", pdu: {proto: HTTP request, Method: GET, Path: "/api/dcim/devices/?name=r2&limit=0"}, tag: [Path]}
      - {path: [netbox, sw1, ctl], label: "200 OK", color: "#c2255c", at: 1.2}
  - caption: "Then r2's eth1, by name and r2's device id, 2. Its id is 6."
    send:
      - {path: [ctl, sw1, netbox], label: "GET interfaces eth1", color: "#1c7ed6", pdu: {proto: HTTP request, Method: GET, Path: "…/interfaces/?name=eth1&device_id=2"}, tag: [Path]}
      - {path: [netbox, sw1, ctl], label: "200 OK (id 6)", color: "#c2255c", at: 1.2}
  - caption: "It looks for the address itself, on interface 6. NetBox has none yet."
    send:
      - {path: [ctl, sw1, netbox], label: "GET ip-addresses", color: "#1c7ed6", pdu: {proto: HTTP request, Method: GET, Path: "…/ip-addresses/?…&interface_id=6"}, tag: [Path]}
      - {path: [netbox, sw1, ctl], label: "200 OK", color: "#c2255c", at: 1.2}
  - caption: "So it creates it, assigned to interface 6, and the task reports changed. Run again, the same three lookups find the address, no POST is sent, and the task reports ok."
    send:
      - {path: [ctl, sw1, netbox], label: "POST ip-addresses", color: "#e8590c", pdu: {proto: HTTP request, Method: POST, Path: /api/ipam/ip-addresses/, Body: "192.168.0.2/24 on 6"}, tag: [Method, Body]}
      - {path: [netbox, sw1, ctl], label: "201 Created", color: "#2b8a3e", at: 1.2}
```

**Predict.** r1's two addresses are in NetBox already, from `sot-nb-model`. What will the new address task report for them?

**Task 2.** Add three tasks to the end of `load.yml`, after the comment `# ---- IPAM`, with the same shape as the tasks above them, then run it:

```yaml
    - name: Prefixes
      netbox.netbox.netbox_prefix: {data: "{{ item }}", state: present}
      loop: "{{ prefixes }}"
      loop_control: {label: "{{ item.prefix }}"}
    - name: IP addresses, each on its interface
      netbox.netbox.netbox_ip_address: {data: "{{ item }}", state: present}
      loop: "{{ ip_addresses }}"
      loop_control: {label: "{{ item.assigned_object.device }} {{ item.assigned_object.name }} {{ item.address }}"}
    - name: Primary IPv4 of each device
      netbox.netbox.netbox_device: {data: "{{ item }}", state: present}
      loop: "{{ primary_ips }}"
      loop_control: {label: "{{ item.name }} {{ item.primary_ip4 }}"}
```

- `loop: "{{ prefixes }}"`: one item per entry of that list in `network.yml`, which `vars_files` read in.
- `loop_control: {label: ...}`: what the output prints for each item, instead of the whole dictionary.
- The last task reuses `netbox_device`: `data` holds only `name` and `primary_ip4`, so only that field is compared and set.

```bash on:ctl
ansible-playbook load.yml
```

### What happened

Every task above the new ones reports `ok`: nothing in them changed. The prefixes are created, then the addresses. The Predict: r1's two report `ok`, since `sot-nb-model` made them, and the other eight are created. Last, r2 and r3 get their primary IPv4; r1 has had its own since `sot-nb-model`. The recap reads `ok=11 changed=3`, the three new tasks.

In **IPAM → Prefixes** (IP Address Management), `10.0.0.0/24` is a container with the two link /31s under it, and its utilization counts them. Nothing in the design says which prefix sits inside which, or which prefix an address belongs to: NetBox works that tree out itself from the prefixes and addresses.

The **NetBox object counts** test on the **Tests** panel now shows 5 prefixes and 10 IP addresses.

```quiz
question: "Why does each address name its interface by device and name, {device: r2, name: eth1}, rather than by interface id?"
choices:
  - text: "The design must not depend on ids, which only exist once NetBox has created the objects, and differ between NetBox servers"
    correct: true
    why: "Names are the design's own facts; the module turns them into this NetBox's ids at run time."
  - text: "NetBox's API refuses ids"
    why: "The API itself works with ids, which is what the module sends after looking them up."
  - text: "Names make the playbook faster"
    why: "They make it slower, by one lookup each; they make it portable and readable."
```

## Part 3 — Change one fact, run twice

### The idea

r2's eth3 and r3's eth3 are cabled on site, but the design doesn't know yet. Recording it is a change of one line in the design, and a correct loader then changes exactly one object in NetBox and nothing else. The next run must change nothing at all.

```show
title: changed, then ok
text: Two runs of the loader after the design gained one cable.
simplifies: "Each run trimmed to its PLAY RECAP, with the column padding removed; the eleven tasks' item lines are left out."
scene: {type: terminal, host: "root@ctl: /root/sot/ansible", prompt: "#", from: "sot-nb-load, netbox.netbox 3.24.0 with NetBox 4.7.7"}
simulate:
  - caption: "First run. Every lookup for sites, devices, interfaces and addresses finds them as the design says. Only the Cables task finds no r2–r3 cable and creates it: one task changed (changed=1)."
    run:
      cmd: ansible-playbook load.yml && ansible-playbook load.yml
      out: |
        PLAY RECAP *********************************************************************
        localhost : ok=11 changed=1 unreachable=0 failed=0 skipped=0 rescued=0 ignored=0
      hl: {changed=1: warn}
  - caption: "Second run. Every lookup finds what the design says, the new cable too, so nothing is written: changed=0 is the proof that NetBox matches the design."
    run:
      out: |
        PLAY RECAP *********************************************************************
        localhost : ok=11 changed=0 unreachable=0 failed=0 skipped=0 rescued=0 ignored=0
      hl: {changed=0: ok}
```

**Predict.** After you add the cable, how many items will report `changed` in the first run, and in the second?

**Task 3.** In `/root/sot/design/gen_design.py`, add the cable to `CABLES_ONLY` (cabled, but no addresses planned yet: that is `sot-nb-ipam`):

```python
CABLES_ONLY = [  # (a, a interface, b, b interface): cabled, but no addresses planned yet
    ("r2", "eth3", "r3", "eth3"),
]
```

Then write the design again and run the loader twice:

```bash on:ctl
cd /root/sot/design && python3 gen_design.py
cd /root/sot/ansible && ansible-playbook load.yml && ansible-playbook load.yml
```

### What happened

```text
PLAY RECAP *********************************************************************
localhost                  : ok=11   changed=1    unreachable=0    failed=0    skipped=0    rescued=0    ignored=0
...
PLAY RECAP *********************************************************************
localhost                  : ok=11   changed=0    unreachable=0    failed=0    skipped=0    rescued=0    ignored=0
```

The first run changed one task, `Cables`, for one item, `r2-r3`; the second changed nothing. That pair of lines is your evidence that NetBox now matches the design exactly, and that the loader can run after every change, from a pipeline or by hand, without side effects. NetBox's change log (**Operations → Change Log**) shows one new entry, the cable.

Try a mistake to see the design check work: change the cable's `"eth3"` on r3 to `"eth9"` and run `python3 gen_design.py`. It stops with `cable r2-r3: r3 eth9 is not an interface of the design` and leaves `network.yml` as it was. Put it back before you go on.

```quiz
question: "A colleague changes r2's eth2 description in NetBox's web interface. What does the next run of load.yml do?"
choices:
  - text: "Sets it back to the design's description, and reports changed for that one interface"
    correct: true
    why: "state: present makes NetBox match data, field by field, for every field data names."
  - text: "Nothing: the interface exists"
    why: "That was add_r1.py's get-or-create; the netbox.netbox modules compare every field they are given."
  - text: "Fails, because two sources disagree"
    why: "The module doesn't know where a change came from; it only makes the object match its data."
```

## Summary

- The design is a program that holds the network's facts and checks them as a whole. It writes the data file only when every cable, address and prefix holds together.
- NetBox validates each object it is given, one at a time. The design check sees the whole plan before the first object is sent.
- The netbox.netbox modules take names, look up the ids, and write only the fields that differ, so the design wins over what was entered by hand.
- Objects load in dependency order: sites and catalog, devices, interfaces, cables, then prefixes and addresses, and last each device's primary IPv4.
- You loaded Kestrel Water's three routers, then their IP plan, and NetBox worked out by itself which prefix each address belongs to.
- You recorded one new cable by changing one line of the design. The first run changed that one object, and the second changed nothing.
- No router was contacted. The loader writes intended state into NetBox and nothing else.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Design as code | a program that holds the network's facts as data and checks them before anyone uses them | Design as code |
| YAML | the format of the generated data file, chosen because people can read and review it | Design as code |
| netbox.netbox collection | the Ansible collection with one module per kind of NetBox object | The netbox.netbox modules |
| State present | make an object exist with these fields, writing only what differs | The netbox.netbox modules |
| Module defaults | settings given once for a whole group of modules, here NetBox's address and token | The netbox.netbox modules |
| Idempotent | performing an operation repeatedly gives the same result as performing it once, with no intervening actions | The netbox.netbox modules |
| Assigned object | the interface an address belongs to, written as a device and a name | Part 2 — The IP plan |
| Primary IPv4 | one of the device's own addresses, set after they are loaded | Part 2 — The IP plan |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check sot-nb-load
```

## Security lens

- The loader needs a token that may write, but only to the objects it manages. In NetBox, give the loader's user permissions on device, cable and IP Address Management (IPAM) objects only, so a mistake in a playbook can't delete users or change settings.
- The token comes from the environment (`NETBOX_TOKEN`), never from `load.yml`, so the playbook can live in Git and be reviewed without exposing it.
- A loader that overwrites hand edits (the last quiz) is a control as well as a risk: unreviewed changes in the web interface don't survive, so the reviewed design in Git stays the source.

## Further consideration

1. The design check refuses duplicates and dangling cables. Which other mistakes in a network design could a check like that catch before NetBox sees it: a /31 that two links share, a loopback outside its container, a router without a role?
2. `state: present` never deletes what the design dropped. If r3 left the design, it would stay in NetBox. How would you make the loader remove objects that are no longer designed, and how would you keep that from deleting something by accident?

## Reference

- [netbox.netbox collection index](https://docs.ansible.com/projects/ansible/latest/collections/netbox/netbox/index.html) (collection 3.24.0): the modules, `data`, `state`, `netbox_url` and `netbox_token` (Concepts, Parts 1–3)
- [netbox.netbox.netbox_ip_address](https://docs.ansible.com/projects/ansible/latest/collections/netbox/netbox/netbox_ip_address_module.html) and [netbox_cable](https://docs.ansible.com/projects/ansible/latest/collections/netbox/netbox/netbox_cable_module.html): `assigned_object`, the cable's terminations (Parts 2 and 3)
- [Ansible: module defaults](https://docs.ansible.com/projects/ansible/latest/playbook_guide/playbooks_module_defaults.html): `module_defaults` and module groups (Concepts)
- [Ansible: loops](https://docs.ansible.com/projects/ansible/latest/playbook_guide/playbooks_loops.html): `loop`, `loop_control` and `label` (Part 2)
- [NetBox documentation: Planning Your Move](https://netboxlabs.com/docs/netbox/getting-started/planning/): the order objects are created in (Part 1)
- [NetBox documentation: IP Address Management](https://netboxlabs.com/docs/netbox/features/ipam/): the prefix tree built from addresses, utilization (Part 2)
- [NetBox documentation: Change logging](https://netboxlabs.com/docs/netbox/features/change-logging/) (Part 3)
- [NetBox documentation: Permissions](https://netboxlabs.com/docs/netbox/administration/permissions/): object permissions per user (Security lens)
- [NetBox documentation: Custom Validation](https://netboxlabs.com/docs/netbox/customization/custom-validation/): NetBox validates every object before it is written (Concepts)
- [YAML Ain't Markup Language (YAML) version 1.2, revision 1.2.2](https://yaml.org/spec/1.2.2/): design goals (§1.1), history and authors (§1.2) (Concepts, Introduction)
- [Ansible glossary](https://docs.ansible.com/projects/ansible/latest/reference_appendices/glossary.html): idempotency (Concepts)
