# Reading Copperleaf's NetBox as a newcomer: owners, services and what they depend on

## Introduction

**Where the module stands.** `docs-primer` told why operations runs on documents, and why Copperleaf keeps
one reference, NetBox, from which the other documents are generated. `docs-reading-discovery` explained how
that reference is checked against the running network. This lab is the first with a network to work on.

**What this lab is about.** A newcomer's first questions are rarely about cables. They are: who owns this,
what runs on it, what does it need in order to work, and why is it built this way? NetBox can hold those
answers next to the devices and cables, in objects that `sot-nb` never used: contacts with a role,
application services, a custom field for dependencies, journal entries and circuits. The problem they solve
is the one the primer started with: an answer that lives only in one person's head is gone when that
person is asleep, on leave or has left.

**Where it came from.** Two of those objects came years after NetBox itself. Journaling arrived in
NetBox v2.11.0, on 16 April 2021, as "a collection of human-generated notes and comments about an object",
meant to supplement the change log with why changes were made; unlike change records, which typically
expire, journal entries "persist for the life of the associated object" ([NetBox v2.11 release
notes](https://netboxlabs.com/docs/netbox/release-notes/version-2.11/)). Contacts followed in v3.1.0, on
6 December 2021: a contact is assigned to an object with a role such as "billing" or "technical", with no
limit on how many contacts an object has or how many objects a contact is assigned to ([NetBox v3.1
release notes](https://netboxlabs.com/docs/netbox/release-notes/version-3.1/)). NetBox's own origin is in
`docs-primer`.

**Where it's used today.** NetBox's README describes one interface and set of application programming
interfaces (APIs) "for everything from cable maps to device configurations", making NetBox "the central
source of truth for the modern network". It also calls NetBox the heart of the NetBox Labs platform,
beside products for network discovery, assurance and observability ([NetBox
README](https://github.com/netbox-community/netbox/blob/main/README.md)).

**Where this lab fits.** This is the first of the five `docs-asbuilt` labs, which share one network: you
read Copperleaf's NetBox here and record the shop's owner and dependencies. `docs-asbuilt-discover` then
asks the network what it is connected to, `docs-asbuilt-reconcile` fixes each difference on the side that
is wrong, `docs-asbuilt-generate` draws the service pages from what you record today, and
`docs-asbuilt-pipeline` rebuilds the documents on every change.

## Before you start

- `docs-primer`: why operations runs on documents, Copperleaf Outfitters and its people, NetBox as the one reference.
- `sot-nb-model`: NetBox's objects (site, device, interface, Internet Protocol (IP) address), its web interface and its application programming interface (API), pynetbox and tokens. Not taught again here.
- `sot-reading-ipam`: prefixes and addresses in NetBox's IP Address Management (IPAM).

Part 3 also assumes you know what a default route is, and that a routing protocol can move traffic to another path when a router fails.

## Scenario

You have just joined Copperleaf Outfitters' network team. lee, the IT operations manager, opened ticket `ops/tracker#2`: check NetBox against the network, and publish the documentation from it. The ticket also passes on a request from priya, who owns the shop: its records should say who owns it and everything it depends on. Before you compare anything, read what NetBox holds, as anyone new would, and fill in priya's part.

Copperleaf is Autonomous System (AS) 64500 with two providers. Every Copperleaf node also sits on the ops local area network (LAN), `192.168.0.0/24`, which carries logins only: it is not routed and not in Open Shortest Path First (OSPF).

| Node | Site | Role | Ops LAN `eth1` | Data plane |
|---|---|---|---|---|
| `edge1` | Harbor Street | edge router, AS 64500 | `192.168.0.1` | lo `10.255.0.1`; `eth2` isp1 `100.64.1.1/31`; `eth3` core1 `10.0.0.0/31`; `eth4` edge2 `10.0.0.6/31` |
| `edge2` | Millbrook | edge router, AS 64500 | `192.168.0.2` | lo `10.255.0.2`; `eth2` isp2 `100.64.2.1/31`; `eth3` core2 `10.0.0.2/31`; `eth4` edge1 `10.0.0.7/31` |
| `core1` | Harbor Street | core router | `192.168.0.3` | lo `10.255.0.3`; `eth2` edge1 `10.0.0.1/31`; `eth3` core2 `10.0.0.4/31`; `eth4` shop LAN `198.51.100.1/26` |
| `core2` | Millbrook | core router | `192.168.0.4` | lo `10.255.0.4`; `eth2` edge2 `10.0.0.3/31`; `eth3` core1 `10.0.0.5/31`; `eth4` shop LAN `198.51.100.65/26` |
| `isp1`, `isp2` | the providers | AS 64511, AS 64512 | none | `isp1` `100.64.1.0`, `isp2` `100.64.2.0`; `100.64.0.0/31` between them |
| `web1`, `web2` | Harbor Street, Millbrook | the shop (nginx) | `.31`, `.32` | `198.51.100.10/26` via core1, `198.51.100.74/26` via core2 |
| `ctl` | Harbor Street | your workstation | `192.168.0.10` | none |
| `git` | Harbor Street | Gitea: `netops/network`, `netops/docs`, `ops/tracker` | `192.168.0.11` | none |
| `netbox`, `pg`, `valkey` | Harbor Street | NetBox 4.7, its database and its cache | `.20`, `.21`, `.22` | none |
| `sw1` | Harbor Street | the ops LAN switch (a Linux bridge) | bridge | none |

Work on `ctl` as `root`. Every shell there reads `/root/docs/env`, which sets `NETBOX_URL` and `NETBOX_TOKEN` (a lab-only test token). [Open NetBox](web:netbox:80) in the browser and log in as `admin` with the test password `netbox-lab-pw`. NetBox is loaded with Copperleaf's data a few minutes after the lab starts (one test run took 159 s); `nb-wait` returns once it is.

## Concepts for this lab

NetBox holds more than the network's devices and cables. Five of its features answer the questions a newcomer asks first, and `sot-nb` used none of them.

**Contacts: who to ask.** A contact "represents an individual or group that has been associated with an object in NetBox for administrative reasons" (NetBox documentation, "Contacts").

A contact is made once (name, title, phone, email) and then *assigned* to any number of objects. Each **contact assignment** joins three things: the object, the contact and a **contact role**, which says how the person relates to that object. Copperleaf's roles are `Owner` (decides what it is for and approves changes), `Operator` (runs it day to day) and `Provider NOC` (the provider's network operations center, NOC).

Think of the roles as the labels on a building's notice board: the same person can be "key holder" for one door and "cleaner" for another.

**Application services: what runs on a device.** An application service "represents a layer seven application available on a device or virtual machine" (NetBox documentation, "Application Services"). It has a name, ports and a *parent*, the device it runs on. Copperleaf records the shop as two services named `shop`, one on `web1` and one on `web2`, Transmission Control Protocol (TCP) port 80. NetBox lists them under **IPAM → Application Services**.

**Custom fields: what NetBox doesn't model.** A custom field stores an attribute NetBox's own schema lacks. Its type can be text, a number, a date, and so on, or "Multiple object: one or more NetBox objects of the type defined by `object_type`" (NetBox documentation, "Custom Fields"). Copperleaf added one, `depends_on`, on services, pointing at devices: the devices the service's traffic needs. Through the REST API (Representational State Transfer), a custom field's value travels inside the object's `custom_fields` key.

**Journal entries: why things are as they are.** "A journal is a collection of human-generated notes and comments about an object" (NetBox documentation, "Journaling"). Each entry has a kind (info, success, warning or danger) and a comment, and NetBox records its time and author. The **change log** records *what* changed, automatically; a journal entry says *why*, in a person's words.

The two also last for different times. Change records are deleted after a retention period, `CHANGELOG_RETENTION`, which is 90 days unless the administrator sets another number; `0` keeps them for ever ("The number of days to retain logged changes", NetBox documentation, "Miscellaneous" configuration). Journal entries "persist for the life of their associated object" (NetBox documentation, "Journaling").

**Circuits: what the company buys from its providers.** "A circuit represents a physical point-to-point data connection, typically used to interconnect sites" (NetBox documentation, "Circuits"). The circuit itself is not Copperleaf's equipment. It is a service bought from a **provider**, "any entity which provides some form of connectivity" (NetBox documentation, "Providers"), and when it fails only the provider can repair it. So a circuit's record carries what that call needs (NetBox documentation, "Circuits", "Circuit Terminations"):

- its **circuit ID**, "unique to the assigned provider", which the provider's NOC asks for first;
- its **commit rate**, "the committed rate (throughput) of the circuit, in kilobits per second";
- its **type** and **status**;
- up to two **terminations**, "designated A and Z", each tied to a site.

Circuits take contacts as devices and services do, which is where the provider's NOC belongs (NetBox documentation, "Contacts", which lists `circuits.Circuit`).

## Part 1 — The network as NetBox records it

### The idea

A newcomer's first question is "what is there, and where?". NetBox answers it with sites, devices, interfaces, cables and prefixes, the objects `sot-nb-model` created by hand. Here they already exist: read them twice, in the web interface for a person and through the API for a program. The program's view is the one every later lab uses.

```show
title: "core1 as NetBox records it"
text: "Step from the device to its site, its interfaces and the cables on them."
simplifies: "Three of NetBox's tables and four of core1's six interfaces; addresses, ids and the contacts are left out."
scene:
  type: table
  refs: {devices: {site: sites}, interfaces: {device: devices}}
  from: "docs-asbuilt configs/copperleaf-netbox.yml, the fixture nb-seed loads into NetBox"
tables:
  sites:
    columns: [name, description]
    rows:
      - [Harbor Street, "head office, server room 1"]
      - [Millbrook, second server room]
  devices:
    columns: [name, site, role]
    rows:
      - [core1, Harbor Street, Core router]
      - [core2, Millbrook, Core router]
  interfaces:
    columns: [name, device, description, cable to]
    rows:
      - [core1 eth2, core1, edge1, edge1 eth3]
      - [core1 eth3, core1, "", ""]
      - [core1 eth4, core1, shop LAN (web1), web1 eth2]
      - [core1 eth5, core1, core2, core2 eth5]
simulate:
  - caption: "Two sites, Harbor Street and Millbrook: the two server rooms, 12 km apart."
    mark: {sites: {Harbor Street: info, Millbrook: info}}
  - caption: "Each device points at the site it stands in. core1 is in Harbor Street, core2 in Millbrook."
    mark: {devices: {core1: ok, core2: info}}
  - caption: "Each interface belongs to one device, and a cable joins two interfaces: core1's eth2 to edge1's eth3."
    mark: {interfaces: {core1 eth2: ok}}
  - caption: "NetBox records the link to core2 on eth5 at both ends; eth3 has no cable. Keep that in mind for Part 3."
    mark: {interfaces: {core1 eth5: warn, core1 eth3: muted}}
```

**In the browser.** Open **Devices → Devices**, then `core1`. The device page shows its site, role and primary IPv4 address; its **Interfaces** tab lists each port with its description and the cable's far end. **IPAM → Prefixes** lists Copperleaf's address plan.

**Through the API.** The same device, read with curl:

```bash on:ctl
curl -s -H "Authorization: Bearer $NETBOX_TOKEN" "$NETBOX_URL/api/dcim/devices/?name=core1" | jq '.results[0] | {name, site: .site.name, role: .role.name, primary_ip4: .primary_ip4.address}'
```

- `-H "Authorization: Bearer $NETBOX_TOKEN"`: the token in the header NetBox 4.7's v2 tokens use (`sot-nb-model`).
- `"$NETBOX_URL/api/dcim/devices/?name=core1"`: the device list, filtered by name.
- `jq '.results[0] | {…}'`: the first match, cut to four fields; `.site.name` follows the brief site object NetBox nests in the device.

<!-- CAPTURED: ctl: curl -s -H "Authorization: Bearer $NETBOX_TOKEN" "$NETBOX_URL/api/dcim/devices/?name=core1" | jq '.results[0] | {name, site: .site.name, role: .role.name, primary_ip4: .primary_ip4.address}' -->
```text
{
  "name": "core1",
  "site": "Harbor Street",
  "role": "Core router",
  "primary_ip4": "192.168.0.3/24"
}
```

Then core1's interfaces, each with the far end of its cable:

```bash on:ctl
curl -s -H "Authorization: Bearer $NETBOX_TOKEN" "$NETBOX_URL/api/dcim/interfaces/?device=core1" | jq -r '.results[] | "\(.name)\t\(.description)\t\(.link_peers[0].device.name // "-") \(.link_peers[0].name // "")"'
```

- `?device=core1`: interfaces of the device named core1.
- `.link_peers[0]`: the interface at the other end of the cable, as NetBox stores it; `// "-"` prints a dash where there is no cable.
- `-r` and `\t`: plain text, one line per interface, fields split by tabs.

<!-- CAPTURED: ctl: curl -s -H "Authorization: Bearer $NETBOX_TOKEN" "$NETBOX_URL/api/dcim/interfaces/?device=core1" | jq -r '.results[] | "\(.name)\t\(.description)\t\(.link_peers[0].device.name // "-") \(.link_peers[0].name // "")"' -->
```text
eth1	ops LAN (sw1)	sw1 eth5
eth2	edge1	edge1 eth3
eth3		- 
eth4	shop LAN (web1)	web1 eth2
eth5	core2	core2 eth5
lo		- 
```

### What happened

The web page and the API answered from the same database. The API's answer is what a script can act on: the names it returns (`core1`, `eth2`, `Harbor Street`) are the names every later document is generated from. Notice what you have *not* checked: whether any of it matches the running network. NetBox says what Copperleaf *recorded*. Comparing it with what runs is `docs-asbuilt-discover` and `docs-asbuilt-reconcile`.

```quiz
question: "NetBox shows a cable from core1 eth2 to edge1 eth3. What does that prove about the network?"
choices:
  - text: "Only that someone recorded it; whether the cable is really there is a question for the running network"
    correct: true
    why: "NetBox holds intended and recorded state. Discovery asks the routers themselves, which is the next lab."
  - text: "That the link is up, because NetBox reads the routers"
    why: "NetBox reads nothing from the routers here: every object came from the team's records."
  - text: "That OSPF runs on the link"
    why: "A cable record says nothing about routing; OSPF lives in the routers' configuration."
```

## Part 2 — Who owns the shop

### The idea

At 3 a.m. the shop is down. Who do you call, and who must agree before you restart something? A device list doesn't say; contact assignments do. Start by reading who is recorded, and where:

```bash on:ctl
curl -s -H "Authorization: Bearer $NETBOX_TOKEN" "$NETBOX_URL/api/tenancy/contact-assignments/?object_type=ipam.service" | jq -r '.results[] | "\(.object.name) (service \(.object_id))\t\(.contact.name)\t\(.role.name)"'
```

- `/api/tenancy/contact-assignments/`: the assignments, the joins between object, contact and role.
- `?object_type=ipam.service`: only those on application services (`dcim.device` would list the devices').
- `.object`, `.contact`, `.role`: brief objects nested in each assignment. A service's brief object names the service but not its device, so the line shows the service's id (`.object_id`): open `/api/ipam/services/<id>/` to see which web server it is on.

<!-- CAPTURED: ctl: curl -s -H "Authorization: Bearer $NETBOX_TOKEN" "$NETBOX_URL/api/tenancy/contact-assignments/?object_type=ipam.service" | jq -r '.results[] | "\(.object.name) (service \(.object_id))\t\(.contact.name)\t\(.role.name)"' -->
```text
gitea (service 4)	lee	Owner
shop (service 1)	sam	Operator
shop (service 2)	sam	Operator
gitea (service 4)	sam	Operator
netbox (service 3)	sam	Owner
```

sam is the shop's `Operator` on both services, and nobody is its `Owner`. priya exists as a contact (**Organization → Contacts**, title "Shop service owner"), but she is assigned to nothing.

```show
title: "priya becomes the shop's owner"
text: "One contact, one role, two assignments: one per shop service."
simplifies: "Three of NetBox's tables, cut to the columns that matter; ids, priorities and the two other services are left out."
scene:
  type: table
  refs: {assignments: {contact: contacts, role: roles}}
  from: "docs-asbuilt configs/copperleaf-netbox.yml (as nb-seed loads it) and solution/task1"
tables:
  contacts:
    columns: [name, title]
    rows:
      - [sam, Network engineer]
      - [priya, Shop service owner]
  roles:
    columns: [name, meaning]
    rows:
      - [Owner, approves changes]
      - [Operator, runs it day to day]
  assignments:
    columns: [object, contact, role]
    rows:
      - [shop on web1 · sam, sam, Operator]
      - [shop on web2 · sam, sam, Operator]
simulate:
  - caption: "Today each shop service has one contact: sam, as Operator. Nobody approves changes to the shop."
    mark: {assignments: {shop on web1 · sam: info, shop on web2 · sam: info}}
  - caption: "priya and the role Owner already exist. Task 1 only joins them to the services."
    mark: {contacts: {priya: ok}, roles: {Owner: ok}}
  - caption: "Two new assignments, one per service: the shop runs in two places, and each place is its own object."
    tables: {assignments: {set: [[shop on web1 · priya, priya, Owner], [shop on web2 · priya, priya, Owner]]}}
    mark: {assignments: {shop on web1 · priya: ok, shop on web2 · priya: ok}}
```

**Task 1.** Make priya the `Owner` of the shop, on both shop services. In the web interface: **IPAM → Application Services**, open `shop` on `web1`, its **Contacts** tab, **Add a contact**, contact priya, role Owner; then the same for `shop` on `web2`. Or through the API, with pynetbox:

```bash on:ctl
cat > /root/docs/shop-owner.py <<'EOF'
import os
import pynetbox

nb = pynetbox.api(os.environ["NETBOX_URL"], token=os.environ["NETBOX_TOKEN"])   # from /root/docs/env
priya = nb.tenancy.contacts.get(name="priya")
owner = nb.tenancy.contact_roles.get(name="Owner")
for s in nb.ipam.services.filter(name="shop"):
    if not list(nb.tenancy.contact_assignments.filter(object_type="ipam.service", object_id=s.id,
                                                      contact_id=priya.id, role_id=owner.id)):
        nb.tenancy.contact_assignments.create({"object_type": "ipam.service", "object_id": s.id,
                                               "contact": priya.id, "role": owner.id, "priority": "primary",
                                               "changelog_message": "ops/tracker#2: priya owns the shop"})
    print(f"shop on {s.parent.name}: owner priya")
EOF
python3 /root/docs/shop-owner.py
```

| Line | What it does |
|---|---|
| `contacts.get(name="priya")`, `contact_roles.get(name="Owner")` | finds the two existing objects by name; the assignment needs their ids, which the script takes from them |
| `services.filter(name="shop")` | both shop services, one per web server |
| `contact_assignments.filter(…)` | looks first: if the assignment exists, a second run creates nothing (`sot-nb-model`, Part 3) |
| `object_type`, `object_id` | what the assignment is on: an application service, by its id |
| `priority: primary` | priya is the first person to ask in her role |
| `changelog_message` | a reason stored with the change record, naming the ticket |

<!-- CAPTURED: ctl: python3 /root/docs/shop-owner.py   (after writing it with the block above) -->
```text
shop on web1: owner priya
shop on web2: owner priya
```

### What happened

Run the read from the start of this Part again: each service now lists priya as Owner beside sam as Operator. Nothing was copied: the shop pages that `docs-asbuilt-generate` writes will name priya because both assignments point at her one contact. Change her phone number once, and every page that names her changes with it.

```quiz
question: "priya also owns the shop's payment service, which runs on web1. How do you record that?"
choices:
  - text: "A third assignment: the payment service, contact priya, role Owner"
    correct: true
    why: "An assignment joins one object to one contact in one role. The contact is reused, never copied."
  - text: "A second contact called priya, for the payment service"
    why: "Two contacts for one person drift apart: update one phone number and the other is wrong."
  - text: "Nothing: priya owns the shop on web1, so she owns everything on web1"
    why: "Assignments belong to one object. Owning one service on a server says nothing about the others."
```

## Part 3 — What the shop depends on

### The idea

Before anyone reboots a router, they should know which services feel it. That is what `depends_on` records: the devices the service's traffic needs. Read what each shop service lists now:

```bash on:ctl
curl -s -H "Authorization: Bearer $NETBOX_TOKEN" "$NETBOX_URL/api/ipam/services/?name=shop" | jq -r '.results[] | "shop on \(.parent.name): \([.custom_fields.depends_on[].name] | join(", "))"'
```

- `/api/ipam/services/?name=shop`: the application services named shop.
- `.parent.name`: the device the service runs on.
- `.custom_fields.depends_on[].name`: the custom field, a list of devices, cut to their names.

<!-- CAPTURED: ctl: curl -s -H "Authorization: Bearer $NETBOX_TOKEN" "$NETBOX_URL/api/ipam/services/?name=shop" | jq -r '.results[] | "shop on \(.parent.name): \([.custom_fields.depends_on[].name] | join(", "))"' -->
```text
shop on web1: core1, edge1, edge2
shop on web2: core1, core2, edge2
```

Each list is one router short. The question is not "which routers does the shop use on a quiet day" but "which routers can its traffic cross". Each edge sends a default route into OSPF (`default-information originate always` in `edge1.conf` and `edge2.conf`), so each core follows the nearest edge, and when that edge fails, the other one.

```show
title: "The shop's traffic when edge1 fails"
text: "Follow web1's answers to a customer, before and after edge1 is lost."
simplifies: "The return path only, and one failure; OSPF's reaction time and BGP's are not shown."
simulate:
  - caption: "On a quiet day, web1's answers go to core1, then to the nearest edge, edge1, then to isp1."
    send:
      - {path: [web1, core1, edge1, isp1], label: shop answer, color: "#c2255c"}
  - caption: "edge1 fails. core1's default route now points at edge2, and the only way there is through core2."
    links: {edge1:eth3: down, edge1:eth2: down, edge1:eth4: down}
    send:
      - {path: [web1, core1, core2, edge2, isp2], label: shop answer, color: "#c2255c"}
  - caption: "So the shop on web1 needs core2 too, a router in the other server room. The same reasoning from web2 adds edge1."
    ports: {core2:eth3: {text: needed by web1, tone: warn}}
```

**Predict.** If edge2 fails instead, which routers does the shop on web2 cross to reach a provider?

**Task 2.** Set `depends_on` on each shop service to all four Copperleaf routers: `core1`, `core2`, `edge1` and `edge2`. The custom field holds devices, so the API wants their ids:

```bash on:ctl
cat > /root/docs/shop-deps.py <<'EOF'
import os
import pynetbox

nb = pynetbox.api(os.environ["NETBOX_URL"], token=os.environ["NETBOX_TOKEN"])   # from /root/docs/env
ids = [nb.dcim.devices.get(name=n).id for n in ("core1", "core2", "edge1", "edge2")]
for s in nb.ipam.services.filter(name="shop"):
    s.update({"custom_fields": {"depends_on": ids},
              "changelog_message": "ops/tracker#2: the shop's traffic can cross all four routers"})
    print(f"shop on {s.parent.name}: depends on core1, core2, edge1, edge2")
EOF
python3 /root/docs/shop-deps.py
```

- `devices.get(name=n).id`: each router's id, the value a multiple-object field stores.
- `s.update({...})`: one `PATCH` per service with only these keys; the value replaces the whole list, so running it twice gives the same list.
- `custom_fields: {depends_on: ids}`: custom field values go inside `custom_fields`, by the field's name.

<!-- CAPTURED: ctl: python3 /root/docs/shop-deps.py   (after writing it with the block above) -->
```text
shop on web1: depends on core1, core2, edge1, edge2
shop on web2: depends on core1, core2, edge1, edge2
```

### What happened

The Predict: web2's answers go to core2, then over core2–core1 to core1, then to edge1. Each shop service can cross both cores and both edges, so both list all four. `sw1` and the ops LAN stay out: they carry logins, never shop traffic. Run the read from the start of this Part again to see both lists.

The field now answers the question a change request asks first, the blast radius: list the services whose `depends_on` names `core2`, and those are the owners to tell before `core2` is touched (`ops-change` does exactly that).

```show
title: "The shop's dependencies after Task 2"
text: "One service, two places, four routers each."
simplifies: "The two shop services only; the netbox and gitea services have their own lists."
scene:
  type: tree
  from: "docs-asbuilt solution/task2: depends_on on both shop services"
  nodes:
    - {id: shop, label: the shop}
    - {id: w1, label: shop on web1, parent: shop}
    - {id: w1c1, label: core1, parent: w1}
    - {id: w1c2, label: core2, parent: w1}
    - {id: w1e1, label: edge1, parent: w1}
    - {id: w1e2, label: edge2, parent: w1}
    - {id: w2, label: shop on web2, parent: shop}
    - {id: w2c1, label: core1, parent: w2}
    - {id: w2c2, label: core2, parent: w2}
    - {id: w2e1, label: edge1, parent: w2}
    - {id: w2e2, label: edge2, parent: w2}
simulate:
  - caption: "Before Task 2, web1's service missed core2 and web2's missed edge1."
    mark: {w1c2: {text: was missing, tone: warn}, w2e1: {text: was missing, tone: warn}}
  - caption: "A change to core2 touches both branches: the shop on web1 and the shop on web2 both list it."
    mark: {w1c2: {text: affected, tone: bad}, w2c2: {text: affected, tone: bad}}
```

```quiz
question: "Why does the shop on web1 depend on core2, when web1 is cabled to core1?"
choices:
  - text: "If edge1 fails, web1's traffic reaches edge2 only through core2"
    correct: true
    why: "core1's links go to edge1 and core2. With edge1 gone, the default route points at edge2, two hops away through core2."
  - text: "Because core2 is web1's default gateway"
    why: "web1's gateway is core1 (198.51.100.1). core2 matters only on the failure path."
  - text: "Because every service depends on every device"
    why: "The ops LAN's sw1 carries no shop traffic, so it is not a dependency; depends_on is about the traffic's paths."
```

## Part 4 — Why it changed: the journal

### The idea

The change log already shows that you changed both services, when, and the `changelog_message` you gave. Open **Operations → Change Log** to see it. What it can't show is the reasoning a colleague needs a year from now: who confirmed priya, and why four routers rather than two. That is a journal entry. Copperleaf's team already writes them; read core1's:

```bash on:ctl
curl -s -H "Authorization: Bearer $NETBOX_TOKEN" "$NETBOX_URL/api/extras/journal-entries/?assigned_object_type=dcim.device" | jq -r '.results[] | "\(.assigned_object.name // .assigned_object_id) [\(.kind.value // .kind)] \(.comments)"'
```

- `/api/extras/journal-entries/`: every journal entry; `?assigned_object_type=dcim.device` keeps those on devices.
- `.assigned_object`: the object the entry belongs to; `.kind`: info, success, warning or danger.

<!-- CAPTURED: ctl: curl -s -H "Authorization: Bearer $NETBOX_TOKEN" "$NETBOX_URL/api/extras/journal-entries/?assigned_object_type=dcim.device" | jq -r '.results[] | "\(.assigned_object.name // .assigned_object_id) [\(.kind.value // .kind)] \(.comments)"' -->
```text
edge1 [info] isp1 circuit id CL-ISP1-0042; their NOC is in the contacts. — lee
core1 [success] CHG-0931 done: the core1-core2 link runs on eth3 at both ends, OSPF up. — sam
core1 [warning] eth5's optic logs errors (CRC). CHG-0931 moves the core1-core2 link to eth3 at both ends. — sam
```

```show
title: "core1's journal, and the entry Task 3 adds"
text: "A journal entry belongs to one object and says why, in a person's words."
simplifies: "Comments shortened; times and authors left out (NetBox records both)."
scene:
  type: table
  from: "docs-asbuilt configs/copperleaf-netbox.yml (journal) and solution/task3"
tables:
  journal:
    columns: [object, kind, says]
    rows:
      - [core1 (1), warning, "eth5's optic logs errors"]
      - [core1 (2), success, "change done: link on eth3"]
      - [edge1, info, isp1 circuit id]
simulate:
  - caption: "sam warned that core1's eth5 optic logs errors, and planned a change to move the core1–core2 link."
    mark: {journal: {core1 (1): warn}}
  - caption: "Then he wrote that the change was done. The journal says what the change log can't: why the link moved."
    mark: {journal: {core1 (2): ok}}
  - caption: "Task 3 adds one entry per shop service, each naming lee's ticket."
    tables: {journal: {set: [[shop on web1, info, "ops/tracker#2: owner, deps"], [shop on web2, info, "ops/tracker#2: owner, deps"]]}}
    mark: {journal: {shop on web1: ok, shop on web2: ok}}
```

> **Think about it:** core1's journal says the core1–core2 link was moved in `CHG-0931` (closed as `ops/tracker#1`). Compare that with the interfaces you read in Part 1. Which is right, the journal or the cable record? Don't fix anything yet: `docs-asbuilt-reconcile` asks the network.

**Task 3.** Add a journal entry to each shop service that says what you changed and why, and names `ops/tracker#2`. In the web interface: open each service, its **Journal** tab, write the comment, kind Info. Or:

```bash on:ctl
cat > /root/docs/shop-journal.py <<'EOF'
import os
import pynetbox

nb = pynetbox.api(os.environ["NETBOX_URL"], token=os.environ["NETBOX_TOKEN"])   # from /root/docs/env
note = ("ops/tracker#2: owner priya recorded (she confirmed); depends_on now lists core1, core2, edge1 and edge2: "
        "either core can carry the shop's traffic to either edge.")
for s in nb.ipam.services.filter(name="shop"):
    old = [j for j in nb.extras.journal_entries.filter(assigned_object_type="ipam.service", assigned_object_id=s.id)
           if "ops/tracker#2" in j.comments]
    if not old:
        nb.extras.journal_entries.create({"assigned_object_type": "ipam.service", "assigned_object_id": s.id,
                                          "kind": "info", "comments": note})
    print(f"shop on {s.parent.name}: journal entry")
EOF
python3 /root/docs/shop-journal.py
```

- `assigned_object_type`, `assigned_object_id`: the object the entry belongs to, one shop service.
- `kind: info`: a plain note; `warning` and `danger` are for problems.
- `comments`: the note itself, which NetBox renders as Markdown; the ticket id makes it searchable.
- The look-first filter keeps a second run from adding a second entry.

<!-- CAPTURED: ctl: python3 /root/docs/shop-journal.py   (after writing it with the block above) -->
```text
shop on web1: journal entry
shop on web2: journal entry
```

### What happened

Each service's **Journal** tab now shows your entry, with your user and the time, beside the change records of Tasks 1 and 2. The three together are a complete answer to "who changed this and why": the change log gives what changed and the ticket, the journal gives the reasoning, and the ticket gives the request.

```quiz
question: "A year from now the change log for the shop's depends_on has been purged. What is still there?"
choices:
  - text: "The journal entries, which last as long as the services do"
    correct: true
    why: "NetBox removes change records after a retention period; journal entries persist for the life of their object."
  - text: "Nothing: the journal is part of the change log"
    why: "They are separate: the change log is automatic, the journal is written by people and kept."
  - text: "Only the field's value, with its history"
    why: "The value stays, but its history went with the change records."
```

## Part 5 — The circuits, and whom to call when one fails

### The idea

At 3 a.m. edge2's link to isp2 goes dark. The routers are Copperleaf's, but the circuit behind edge2 eth2 is isp2's, and only isp2 can repair it. The person on call needs three things within a minute: which circuit it is, whose it is, and the number of the provider's NOC, with the circuit ID they will ask for. NetBox can hold all three, if somebody recorded them. Read what it holds:

```bash on:ctl
curl -s -H "Authorization: Bearer $NETBOX_TOKEN" "$NETBOX_URL/api/circuits/circuits/" | jq -r '.results[] | "\(.cid)\t\(.provider.name)\t\(.type.name)\t\(.status.value)\t\(.commit_rate) kbit/s"'
curl -s -H "Authorization: Bearer $NETBOX_TOKEN" "$NETBOX_URL/api/tenancy/contact-assignments/?object_type=circuits.circuit" | jq -r '.results[] | "\(.object.cid // .object.display) (circuit \(.object_id))\t\(.contact.name)\t\(.role.name)"'
```

- `/api/circuits/circuits/`: every circuit, with its provider and type as brief objects; `.cid` is the circuit ID.
- `.status.value`: the status's stored value (`active`), not its label; `.commit_rate` is in kilobits per second.
- `?object_type=circuits.circuit`: only the contact assignments on circuits, the same join of object, contact and role as in Part 2.

<!-- CAPTURED: ctl: the two curl reads above (before Task 4) -->
```text
CL-ISP1-0042	isp1	Internet transit	active	1000000 kbit/s
ISP2-MB-7731	isp2	Internet transit	active	500000 kbit/s
CL-ISP1-0042 (circuit 1)	isp1 NOC	Provider NOC
```

Two circuits, one per provider, and one contact assignment: isp1's NOC on isp1's circuit. isp2's circuit has nobody. The contact `isp2 NOC` exists (**Organization → Contacts**), and the provider router `isp2` names it, but the circuit, the object the on-call engineer opens when edge2 eth2 goes down, doesn't. The gap looks small beside the other circuit, and that is how gaps like it survive: whoever checked looked at isp1's record and saw a NOC.

```show
title: "Copperleaf's two circuits, and the NOC each names"
text: "Step from the circuits to their contacts, then the assignment Task 4 adds."
simplifies: "Two of NetBox's tables, cut to the columns that matter; terminations, ids and priorities are left out."
scene:
  type: table
  refs: {assignments: {circuit: circuits}}
  from: "docs-asbuilt configs/copperleaf-netbox.yml (circuits, as nb-seed loads them) and tour solution/task4"
tables:
  circuits:
    columns: [circuit, provider, commit rate, ends at]
    rows:
      - [CL-ISP1-0042, isp1, 1 Gbit/s, "Harbor Street, edge1 eth2"]
      - [ISP2-MB-7731, isp2, 500 Mbit/s, "Millbrook, edge2 eth2"]
  assignments:
    columns: [assignment, circuit, contact, role]
    rows:
      - [isp1 NOC on isp1, CL-ISP1-0042, isp1 NOC, Provider NOC]
simulate:
  - caption: "Two circuits, one per provider. Each ends at one site, behind the edge router's eth2."
    mark: {circuits: {CL-ISP1-0042: info, ISP2-MB-7731: info}}
  - caption: "isp1's circuit names isp1's NOC. isp2's circuit names nobody: at 3 a.m. there is no number to call."
    mark: {assignments: {isp1 NOC on isp1: ok}, circuits: {ISP2-MB-7731: warn}}
  - caption: "Task 4 adds one assignment: isp2's NOC, in the role Provider NOC, on isp2's own circuit."
    tables: {assignments: {set: [[isp2 NOC on isp2, ISP2-MB-7731, isp2 NOC, Provider NOC]]}}
    mark: {assignments: {isp2 NOC on isp2: ok}, circuits: {ISP2-MB-7731: ok}}
```

**Predict.** Suppose the fix gave `isp1 NOC` to both circuits instead. What would go wrong, and who would notice first?

**Task 4.** Give each circuit its own provider's NOC, in the role `Provider NOC`, then generate the pages into `/root/docs/tour` and read the circuits page. In the web interface: **Circuits → Circuits**, open `ISP2-MB-7731`, its **Contacts** tab, **Add a contact**, contact `isp2 NOC`, role `Provider NOC`. Or through the API:

```bash on:ctl
cat > /root/docs/circuit-noc.py <<'EOF'
import os
import pynetbox

nb = pynetbox.api(os.environ["NETBOX_URL"], token=os.environ["NETBOX_TOKEN"])   # from /root/docs/env
noc = nb.tenancy.contact_roles.get(name="Provider NOC")
for c in nb.circuits.circuits.all():
    contact = nb.tenancy.contacts.get(name=f"{c.provider.name} NOC")
    if not list(nb.tenancy.contact_assignments.filter(object_type="circuits.circuit", object_id=c.id,
                                                      contact_id=contact.id, role_id=noc.id)):
        nb.tenancy.contact_assignments.create({"object_type": "circuits.circuit", "object_id": c.id,
                                               "contact": contact.id, "role": noc.id, "priority": "primary",
                                               "changelog_message": "ops/tracker#2: whom to call when the circuit fails"})
    print(f"circuit {c.cid}: Provider NOC {contact.name}")
EOF
python3 /root/docs/circuit-noc.py
docs-generate -o /root/docs/tour
cat /root/docs/tour/circuits.md
```

| Line | What it does |
|---|---|
| `circuits.circuits.all()` | every circuit; each carries its provider as a brief object, so `c.provider.name` is `isp1` or `isp2` |
| `contacts.get(name=f"{c.provider.name} NOC")` | the NOC contact of *that circuit's* provider: Copperleaf names them `isp1 NOC` and `isp2 NOC`, so each circuit's own provider picks the number |
| `contact_assignments.filter(…)`, then `create(…)` | look first, then assign, as in Task 1; `object_type: circuits.circuit` puts the assignment on the circuit |
| `docs-generate -o /root/docs/tour` | writes every page from NetBox into a scratch folder (`docs-asbuilt-generate` takes the tool apart); today you read only `circuits.md` |

<!-- CAPTURED: ctl: docs-generate -o /root/docs/tour && cat /root/docs/tour/circuits.md (after Task 4) -->
```text
docs-generate: 11 files from NetBox http://netbox -> /root/docs/tour/
# Circuits

From NetBox http://netbox. What Copperleaf buys from its providers, and whom to call when one fails: the provider's network operations center (NOC), with the circuit ID they will ask for.

| Circuit ID | Provider | Type | Status | Commit rate | Ends at | Provider NOC | NOC phone | NOC email |
|---|---|---|---|---|---|---|---|---|
| CL-ISP1-0042 | isp1 | Internet transit | active | 1 Gbit/s | Harbor Street, edge1 eth2 | isp1 NOC | +1 555 0191 | noc@isp1.example |
| ISP2-MB-7731 | isp2 | Internet transit | active | 500 Mbit/s | Millbrook, edge2 eth2 | isp2 NOC | +1 555 0192 | noc@isp2.example |
```

The circuit assignments again, read with the second `curl` above:

<!-- CAPTURED: ctl: curl … contact-assignments/?object_type=circuits.circuit (after Task 4) -->
```text
CL-ISP1-0042 (circuit 1)	isp1 NOC	Provider NOC
ISP2-MB-7731 (circuit 2)	isp2 NOC	Provider NOC
```

### What happened

Each circuit now names the NOC of the provider that sells it, and the page says so in one row: circuit ID, provider, rate, where the circuit ends, and the NOC's phone and email. That row is the first minute of a circuit outage, and nobody typed it: the ID and the rate come from the circuit, the phone number from the one contact `isp2 NOC`. When isp2 changes its number, one edit in **Organization → Contacts** fixes every page that names it.

The Predict: with `isp1 NOC` on both circuits, the page would print isp1's number beside isp2's circuit. The first to notice would be the on-call engineer at 3 a.m., when isp1's NOC answers that it has no circuit `ISP2-MB-7731`. A wrong record costs more than a missing one, because nobody goes looking for a number they already have. That is why the script takes the NOC from each circuit's own provider rather than from a fixed name, and why the check refuses a circuit that names another provider's NOC.

```quiz
question: "isp2 moves its NOC to a new phone number. Where do you change it so that circuits.md and contacts.md both follow?"
choices:
  - text: "On the contact isp2 NOC, once; the next generation writes the new number into every page"
    correct: true
    why: "Both pages read the number from the one contact the assignments point at. Nothing else holds a copy."
  - text: "On the circuit ISP2-MB-7731, in its description"
    why: "A number in a description is a copy: the contacts page, and every other object that names isp2's NOC, would still show the old one."
  - text: "In circuits.md, then commit it"
    why: "The page is generated: the next run of docs-generate writes the old number back from NetBox."
```

```quiz
question: "Why record the NOC on the circuit, when the provider router isp2 already names isp2 NOC?"
choices:
  - text: "A fault on edge2 eth2 leads to the circuit that ends there, and the provider finds its fault by the circuit ID"
    correct: true
    why: "The circuit is what the on-call engineer looks up and what the provider's NOC asks about; a router name means nothing to them."
  - text: "Contacts on devices are deleted after the change log's retention period"
    why: "Retention removes change records only; a contact assignment lasts until someone removes it."
  - text: "NetBox lets a contact be assigned only once"
    why: "A contact can be assigned to any number of objects; that is the point of assignments (Part 2)."
```

## Summary

- You read core1 in the web interface and through the API: both answer from one database, and that database holds what the team recorded, not what the routers run.
- Contact assignments say who to ask. You made priya the Owner of the shop on both of its services, and reused her one contact instead of copying it.
- A dependency list names every router the traffic can cross, also after a failure, so each shop service depends on both cores and both edges.
- The change log records what changed, automatically and for a limited time. A journal entry says why, and lasts as long as the object.
- A circuit is repaired by its provider, so its record needs the circuit ID and the provider's NOC. You gave isp2's circuit the contact it lacked.
- A wrong contact costs more than a missing one, because nobody looks for a number they already have.
- A generated page follows its source: change the one contact in NetBox, and the next generation corrects every page that names it.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Contact assignment | a join of three things: an object, a contact and a role | Concepts for this lab |
| Owner | the contact role that decides what an object is for and approves changes to it | Concepts for this lab |
| Operator | the contact role that runs an object day to day | Concepts for this lab |
| Application service | an application on a device, with a name, ports and the device as its parent | Concepts for this lab |
| Custom field | an attribute the team adds because NetBox's own model lacks it | Concepts for this lab |
| Blast radius | the services, and so the owners, that a change to one device can touch | Part 3 — What the shop depends on |
| Change log | NetBox's automatic record of what changed, deleted after a retention period | Part 4 — Why it changed: the journal |
| Journal entry | a person's note on one object that says why, kept as long as the object | Part 4 — Why it changed: the journal |
| Circuit ID | the provider's name for a circuit, unique within that provider | Part 5 — The circuits, and whom to call when one fails |
| Provider NOC | the provider's network operations center, recorded as a contact role on each circuit | Part 5 — The circuits, and whom to call when one fails |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check docs-asbuilt-tour
```

## Security lens

- A contact's phone and email are personal data: anyone with read access to NetBox sees them. Give read access only to the people who need it (NetBox's permissions), and record a team's address rather than a person's where that works.
- `depends_on` is a map of what to attack to take the shop down. It is as sensitive as the diagram; keep NetBox off networks the public can reach, as the ops LAN does here.
- A change with a forged `changelog_message` names a ticket that doesn't approve it. Check the change log against the tracker: list one user's recent changes in **Operations → Change Log** and match each message with an open, approved ticket.
- The lab's token belongs to the superuser. A script that only reads (Part 1) should use a read-only token, so a mistake or a stolen copy can't write.

## Further consideration

1. `depends_on` lists devices. Would the shop's dependency on isp1 and isp2, or on the Domain Name System (DNS), belong in the same field, another field, or nowhere in NetBox?
2. Two shop services, or one service with two parents? What would each choice make easier for a change request, and for a monitoring tool?
3. Copperleaf records the NOC on each circuit. NetBox could hold it on the provider instead, once for all of that provider's circuits. Which would you choose for a company with forty circuits from three providers, and what does each choice risk when one circuit is sold on to a reseller with its own NOC?

## Reference

- [NetBox documentation: Contacts (feature)](https://netboxlabs.com/docs/netbox/features/contacts/): contacts assigned to objects in a role, reused across objects, tracking ownership (Concepts, Part 2)
- [NetBox documentation: Contact](https://netboxlabs.com/docs/netbox/models/tenancy/contact/) and [Contact role](https://netboxlabs.com/docs/netbox/models/tenancy/contactrole/): "an individual or group … associated with an object … for administrative reasons"; roles by function (Concepts, Part 2)
- [NetBox documentation: Application services](https://netboxlabs.com/docs/netbox/models/ipam/service/): "a layer seven application available on a device", its parent object (Concepts, Part 3)
- [NetBox documentation: Custom fields](https://netboxlabs.com/docs/netbox/customization/custom-fields/) and [the custom field model](https://netboxlabs.com/docs/netbox/models/extras/customfield/): the multiple object type, related object type, values in `custom_fields` (Concepts, Part 3)
- [NetBox documentation: Journaling](https://netboxlabs.com/docs/netbox/features/journaling/) and [Journal entry](https://netboxlabs.com/docs/netbox/models/extras/journalentry/): kinds, time and user recorded, persistence, Markdown comments (Concepts, Part 4)
- [NetBox documentation: Miscellaneous configuration](https://netboxlabs.com/docs/netbox/configuration/miscellaneous/): `CHANGELOG_RETENTION`, default 90 days, `0` to keep changes indefinitely (Concepts)
- [NetBox documentation: Change logging](https://netboxlabs.com/docs/netbox/features/change-logging/): before and after copies, time and user, request id (Concepts, Part 4)
- [NetBox documentation: REST API overview](https://netboxlabs.com/docs/netbox/integrations/rest-api/): v2 tokens and the Bearer header, brief objects, `changelog_message` in the object representation (Parts 1–4)
- [NetBox documentation: Circuits](https://netboxlabs.com/docs/netbox/models/circuits/circuit/), [Providers](https://netboxlabs.com/docs/netbox/models/circuits/provider/) and [Circuit terminations](https://netboxlabs.com/docs/netbox/models/circuits/circuittermination/): "a physical point-to-point data connection", the circuit ID "unique to the assigned provider", the commit rate in kilobits per second, terminations A and Z on a site (Concepts, Part 5)
- [NetBox navigation menu (source)](https://github.com/netbox-community/netbox/blob/main/netbox/netbox/navigation/menu.py): the menu labels Application Services, Contacts, Journal Entries, Change Log (Parts 1–4)
- `labs/ops-docs/asbuilt/configs/copperleaf-netbox.yml`, `edge1.conf`, `edge2.conf` (this repository): Copperleaf's records, and the default route each edge sends into OSPF (Scenario, Part 3)
- [NetBox v2.11 release notes](https://netboxlabs.com/docs/netbox/release-notes/version-2.11/): v2.11.0 (2021-04-16), Journaling Support (#151): human-generated notes, a supplement to the change log on why changes were made, persisting for the object's life (Introduction)
- [NetBox v3.1 release notes](https://netboxlabs.com/docs/netbox/release-notes/version-3.1/): v3.1.0 (2021-12-06), Contact Objects (#1344): roles such as billing or technical, no limit on assignments (Introduction)
- [NetBox README](https://github.com/netbox-community/netbox/blob/main/README.md): "from cable maps to device configurations", "the central source of truth for the modern network", the NetBox Labs platform with discovery, assurance and observability (Introduction)
