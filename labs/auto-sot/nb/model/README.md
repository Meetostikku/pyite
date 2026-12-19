# Recording a router in NetBox, in the web interface and through the API

## Before you start

- `sot-primer`: intended state and actual state, and what NetBox models. This lab puts that model to work.
- `py-net-api`: a Hypertext Transfer Protocol (HTTP) request and its answer, JavaScript Object Notation (JSON), and calling an application programming interface (API) from Python with requests.

## Scenario

Kestrel Water is building a small routed network between its North Works treatment plant and its South Reservoir. Three FRRouting (FRR) routers are racked and cabled, and they run nothing yet but a hostname. Before anyone configures them, the team wants the design recorded in one place, NetBox, so that every later tool reads it from there. In this lab you record the first router, r1, twice over: by hand in NetBox's web interface, then through its API.

Every node has an Internet Protocol (IP) address on the lab's local area network (LAN):

| Node | Platform | Role | Lab LAN address |
|---|---|---|---|
| `ctl` | Debian 13, Python 3.13 with pynetbox, Ansible | the controller you work on | `eth1` `192.168.0.10/24` |
| `netbox` | NetBox 4.7.7 | the source of truth: web interface and API on port 80 | `eth1` `192.168.0.20/24` |
| `pg` | PostgreSQL 18 | NetBox's database | `eth1` `192.168.0.21/24` |
| `valkey` | Valkey 9.1 | NetBox's cache | `eth1` `192.168.0.22/24` |
| `r1` | FRR 10.4, North Works, core | router, loopback `10.255.0.1/32` | `eth1` `192.168.0.1/24` |
| `r2` | FRR 10.4, North Works, core | router, loopback `10.255.0.2/32` | `eth1` `192.168.0.2/24` |
| `r3` | FRR 10.4, South Reservoir, edge | router, loopback `10.255.0.3/32` | `eth1` `192.168.0.3/24` |

The routers' `eth1` ports are their management ports, on the lab LAN through `sw1`. Their router links, `r1–r2`, `r1–r3` and `r2–r3`, are cabled but carry no addresses yet. Open a terminal on `ctl`: you are `root`, your files are under `/root/sot`, and `/root/sot/netbox.env` holds NetBox's address and an API token (every new shell on `ctl` reads it). The web login is `admin` with the test password `netbox-lab-pw`.

**What's real here.** NetBox, PostgreSQL and Valkey are the projects' own container images, with NetBox's calls to the Internet switched off. The database starts already prepared, so NetBox is ready about 15 seconds after the lab starts.

## Concepts for this lab

### What NetBox stores

NetBox describes a network as linked objects, each answering one question (the `sot-primer` walks through them). The ones this lab creates for r1:

| Object | Question | r1's value |
|---|---|---|
| site | where is it? | `North Works` (slug `north-works`) |
| manufacturer | who makes it? | `FRRouting` |
| device type | which make and model? | `FRR router` (slug `frr-router`) |
| device role | what job does it do? | `Core router` (slug `core-router`) |
| platform | which software runs on it? | `FRR` (slug `frr`) |
| device | this one box | `r1`, status active |
| interface | one port of the device | `lo`, `eth1`, `eth2`, `eth3` |
| IP address | which address is on which interface? | `192.168.0.1/24` on `eth1`, `10.255.0.1/32` on `lo` |

A **slug** is a short, URL-friendly name: lower case, digits and dashes, unique among objects of its kind. Tools find objects by slug, so it matters more than the display name. NetBox's web form fills it in from the name as you type.

Objects point at each other, so the order matters: a device needs its site, type, role and platform to exist first, and an address can only be assigned to an interface that exists (NetBox documentation, "Planning Your Move").

### Two doors into the same data

The **web interface** is for people: forms, tables, a change log. The **REST API** (Representational State Transfer) is for programs: every object type has a web address, a Uniform Resource Locator (URL), such as `/api/dcim/devices/`, and the HTTP method says what to do: `GET` reads, `POST` creates, `PATCH` changes some fields, `DELETE` removes. Both doors lead to the same database, with the same checks: what the form refuses, the API refuses too (NetBox documentation, "REST API Overview").

The API wants a **token**, a secret tied to a user. NetBox 4.7's v2 tokens look like `nbt_<key>.<secret>` and travel in the header `Authorization: Bearer nbt_<key>.<secret>`. The lab's token is the superuser's, which may write; `sot-troubleshooting` deals with a token that stopped working.

### pynetbox

pynetbox is NetBox's Python client library. It turns each endpoint into an object, so `nb.dcim.devices.get(name="r1")` sends `GET /api/dcim/devices/?name=r1` and hands back the one match (or `None`), and `.create(...)` sends a `POST` with your fields as JSON. When NetBox refuses a request, pynetbox raises `pynetbox.RequestError` with NetBox's own message (pynetbox documentation).

## Part 1 — r1 by hand, in the web interface

### The idea

Entering one router by hand teaches you NetBox's model faster than any diagram: each form asks for the objects it points at, and refuses until they exist.

```mermaid
flowchart LR
  S["site<br/>North Works"] --> D["device r1"]
  M["manufacturer<br/>FRRouting"] --> T["device type<br/>FRR router"] --> D
  R["role<br/>Core router"] --> D
  P["platform<br/>FRR"] --> D
  M --> P
```

```show
title: The web interface saves r1
text: "Do Task 1 while this card is live: each dot is a packet of your browser's requests, carried to netbox, and NetBox's own queries to pg."
live:
  link: netbox:eth1
  filter: tcp port 5432
```

**Predict.** You open **Devices → Devices → Add** before creating the role. What will the form let you do?

**Task 1.** [Open NetBox](web:netbox:80), log in as `admin` with the password `netbox-lab-pw`, and create, in this order:

1. **Organization → Sites → Add**: name `North Works`, slug `north-works`, status Active.
2. **Devices → Device Types → Manufacturers → Add**: name `FRRouting`, slug `frrouting`.
3. **Devices → Device Types → Device Types → Add**: manufacturer FRRouting, model `FRR router`, slug `frr-router`.
4. **Devices → Devices → Device Roles → Add**: name `Core router`, slug `core-router`.
5. **Devices → Devices → Platforms → Add**: name `FRR`, slug `frr`, manufacturer FRRouting.
6. **Devices → Devices → Add**: name `r1`, role Core router, device type FRR router, platform FRR, site North Works, status Active.

### What happened

The Predict: the device form can't be saved without a role. Its **Device role** list is empty until a role exists, and the field is required, so NetBox makes you create the role first. That is the dependency order from the Concepts, enforced by the form.

Behind each **Create** button, your browser sent the form to `netbox`, and NetBox wrote rows into PostgreSQL on `pg`: the live card showed those queries on `netbox`'s port. Each save was also written to NetBox's change log: open **Operations → Change Log** to see six entries with your user name. Nothing on the real r1 changed. NetBox now holds an *intended* r1; the router itself is untouched until a later lab configures it from this record.

```quiz
question: "You create r2 next week with the same form. Which of the six objects do you need to create again?"
choices:
  - text: "Only the device r2: the site, manufacturer, type, role and platform already exist and are chosen from lists"
    correct: true
    why: "Those objects are shared. A device points at them; it doesn't own them."
  - text: "All six, because each device has its own copy"
    why: "Then a change to the role would have to be made on every device; NetBox stores the role once and every device refers to it."
  - text: "The device and its device type, because a type belongs to one device"
    why: "A device type is a catalogue entry for a make and model; any number of devices are made from it."
```

## Part 2 — The same objects, through the API

### The idea

Interfaces and addresses are where typing by hand becomes slow and error-prone: four interfaces per router, two to four addresses each. A program does it the same way every time. Start by reading what you just made, with nothing but curl:

```bash on:ctl
curl -s -H "Authorization: Bearer $NETBOX_TOKEN" "$NETBOX_URL/api/dcim/devices/?name=r1" | jq '.count, .results[0].role'
```

- `-H "Authorization: Bearer $NETBOX_TOKEN"`: the token from `/root/sot/netbox.env`, in the header.
- `"$NETBOX_URL/api/dcim/devices/?name=r1"`: the device list, filtered by name.
- `jq '.count, .results[0].role'`: how many matched, and the role of the first one.

```text
1
{
  "id": 1,
  "url": "http://netbox/api/dcim/device-roles/1/",
  "display": "Core router",
  "name": "Core router",
  "slug": "core-router",
  "description": ""
}
```

The role comes back as a short "brief" object, with its `id`, so a program can follow it or point at it without another request.

```show
title: "add_r1.py: one request per object"
text: Step through what the script sends.
simplifies: "Four interfaces and two addresses drawn as one request each; the TCP connection and HTTP headers are left out."
simulate:
  - caption: "pynetbox asks for r1 by name: GET /api/dcim/devices/?name=r1. NetBox answers with r1, id included."
    send:
      - {path: [ctl, sw1, netbox], label: "GET devices?name=r1", color: "#1c7ed6", pdu: {proto: HTTP request, Method: GET, Path: "/api/dcim/devices/?name=r1", Authorization: "Bearer nbt_…"}, tag: [Method, Path]}
      - {path: [netbox, sw1, ctl], label: "200 r1", color: "#c2255c", at: 1.2}
  - caption: "For each interface, a POST to /api/dcim/interfaces/ with the device's id, the name and the type. NetBox answers 201 Created with the new interface."
    send:
      - {path: [ctl, sw1, netbox], label: "POST interfaces", color: "#e8590c", pdu: {proto: HTTP request, Method: POST, Path: /api/dcim/interfaces/, Body: "device 1, name lo, virtual"}, tag: [Method, Body]}
      - {path: [netbox, sw1, ctl], label: "201 Created", color: "#2b8a3e", at: 1.2}
  - caption: "For each address, a POST to /api/ipam/ip-addresses/ naming the interface it belongs to."
    send:
      - {path: [ctl, sw1, netbox], label: "POST ip-addresses", color: "#e8590c", pdu: {proto: HTTP request, Method: POST, Path: /api/ipam/ip-addresses/, Body: "192.168.0.1/24 on eth1"}, tag: [Body]}
      - {path: [netbox, sw1, ctl], label: "201 Created", color: "#2b8a3e", at: 1.2}
  - caption: "Last, a PATCH to r1 sets its primary IPv4 address: the address tools use to manage it."
    send:
      - {path: [ctl, sw1, netbox], label: "PATCH r1", color: "#e8590c", pdu: {proto: HTTP request, Method: PATCH, Path: /api/dcim/devices/1/, Body: "primary_ip4: <id>"}, tag: [Method, Body]}
      - {path: [netbox, sw1, ctl], label: "200 OK", color: "#2b8a3e", at: 1.2}
```

**Predict.** How many writes, `POST` or `PATCH`, will `add_r1.py` send to NetBox?

**Task 2.** Write `/root/sot/model/add_r1.py` and run it:

```bash on:ctl
cd /root/sot/model
cat > add_r1.py <<'EOF'
#!/usr/bin/env python3
"""add_r1.py: give r1 its interfaces and its two addresses in NetBox, through the REST API."""
import os

import pynetbox

nb = pynetbox.api(os.environ["NETBOX_URL"], token=os.environ["NETBOX_TOKEN"])
r1 = nb.dcim.devices.get(name="r1")

INTERFACES = [
    {"name": "lo", "type": "virtual", "description": "loopback, OSPF router ID"},
    {"name": "eth1", "type": "1000base-t", "mgmt_only": True, "description": "management, to sw1"},
    {"name": "eth2", "type": "1000base-t"},
    {"name": "eth3", "type": "1000base-t"},
]
ADDRESSES = [("eth1", "192.168.0.1/24"), ("lo", "10.255.0.1/32")]

for i in INTERFACES:
    nb.dcim.interfaces.create(device=r1.id, **i)
    print("created interface", i["name"])

for ifname, address in ADDRESSES:
    iface = nb.dcim.interfaces.get(device_id=r1.id, name=ifname)
    ip = nb.ipam.ip_addresses.create(address=address, status="active",
                                     assigned_object_type="dcim.interface", assigned_object_id=iface.id)
    print("created address", address, "on", ifname)
    if ifname == "eth1":
        r1.primary_ip4 = ip.id
        r1.save()
        print("primary IPv4 of r1:", address)
EOF
python3 add_r1.py
```

| Line | What it does |
|---|---|
| `pynetbox.api(url, token=...)` | the connection: every call below goes to this NetBox with this token |
| `nb.dcim.devices.get(name="r1")` | one `GET`, with a filter; returns the device object |
| `nb.dcim.interfaces.create(device=r1.id, **i)` | one `POST` per interface; `**i` passes the dictionary's keys as fields |
| `type` | NetBox's interface type: `virtual` for a loopback, `1000base-t` for a copper Ethernet port |
| `mgmt_only` | marks the management port, so tools can leave it out of routing |
| `assigned_object_type`, `assigned_object_id` | what the address belongs to: a device interface, by its id |
| `r1.primary_ip4 = ip.id` then `r1.save()` | a `PATCH` of just that field |

### What happened

```text
created interface lo
created interface eth1
created interface eth2
created interface eth3
created address 192.168.0.1/24 on eth1
created address 10.255.0.1/32 on lo
primary IPv4 of r1: 192.168.0.1/24
```

The Predict: seven writes, one per object or change, each the same `POST` or `PATCH` the web forms make. Open r1 in NetBox: its **Interfaces** tab lists the four ports, and the device page shows **Primary IPv4** `192.168.0.1/24`. Under **IPAM → IP Addresses** (IP Address Management) both addresses are listed, each with its interface. The **NetBox object counts** test on the **Tests** panel shows the totals.

The primary IP is what makes r1 reachable for automation: `sot-nb-inventory` turns it into the address Ansible logs in to. An address is only data until something like that reads it.

```quiz
question: "Why does add_r1.py look up eth1 by name before creating its address, instead of sending the name eth1?"
choices:
  - text: "An address is assigned to one interface object, by its id; eth1 alone doesn't say which device's eth1"
    correct: true
    why: "Every router has an eth1. The id names exactly one interface, r1's."
  - text: "Because NetBox has no interface names"
    why: "It does: the script reads one. The address needs the interface's id because names repeat across devices."
  - text: "Because the API is case-sensitive"
    why: "Case has nothing to do with it; the problem is that a name alone is ambiguous."
```

## Part 3 — Run it again

### The idea

A script you run once is a lucky accident. A script you can run again after a timeout, a typo or a colleague's change, and get the same result, is a tool. That property is **idempotence**: running it twice leaves the data as running it once did.

**Predict.** NetBox now holds r1's interfaces and addresses. What happens if you run `python3 add_r1.py` again?

```bash on:ctl
python3 add_r1.py
```

```text
Traceback (most recent call last):
  ...
pynetbox.core.query.RequestError: The request failed with code 400 Bad Request: {'__all__': ['Interface with this Device and Name already exists.']}
```

The second run stops at the first create. An interface name must be unique on its device (NetBox documentation, "Interfaces"), so the second `lo` is refused. Had it got that far, the addresses would fail too, with `Duplicate IP address found in global table: 10.255.0.1/32`: NetBox refuses a second copy of an address in the global table (`ENFORCE_GLOBAL_UNIQUE`, on by default, `sot-reading-ipam`). NetBox protected the data; the script is what's broken.

```show
title: Create blindly, or look first
text: The first version's second run, then the fixed version's second run.
simplifies: One interface stands for all four; the TCP connection and HTTP headers are left out.
simulate:
  - caption: "The first version sends POST for lo again. NetBox checks its rule, one name per device, and answers 400 Bad Request. The script stops with a traceback."
    send:
      - {path: [ctl, sw1, netbox], label: "POST interfaces lo", color: "#e8590c", pdu: {proto: HTTP request, Method: POST, Path: /api/dcim/interfaces/, Body: "device 1, name lo"}, tag: [Body]}
      - {path: [netbox, sw1, ctl], label: "400 Bad Request", color: "#c92a2a", at: 1.2}
  - caption: "The fixed version first asks GET /api/dcim/interfaces/?device_id=1&name=lo. NetBox answers with the interface, so the script prints exists and sends nothing more."
    send:
      - {path: [ctl, sw1, netbox], label: "GET interfaces?name=lo", color: "#1c7ed6", pdu: {proto: HTTP request, Method: GET, Path: "/api/dcim/interfaces/?name=lo"}, tag: [Method, Path]}
      - {path: [netbox, sw1, ctl], label: "200 lo", color: "#c2255c", at: 1.2}
  - caption: "Only when the answer is empty does it POST. A second run sends only reads, so NetBox's data, and its change log, stay as they were."
    send:
      - {path: [ctl, sw1, netbox], label: "GET only", color: "#1c7ed6"}
```

**Task 3.** Make `add_r1.py` look before it creates: for each interface, `nb.dcim.interfaces.get(device_id=r1.id, name=...)` and create only if that returns `None`; for each address, `nb.ipam.ip_addresses.get(address=address)` likewise; set the primary IPv4 only when it isn't set already. Print `exists` for what it finds and `created` for what it makes. Run it twice:

```bash on:ctl
python3 add_r1.py && python3 add_r1.py
```

### What happened

```text
exists  interface lo
exists  interface eth1
exists  interface eth2
exists  interface eth3
exists  address 192.168.0.1/24
exists  address 10.255.0.1/32
```

Both runs end without an error, and neither writes anything, because every object is found first. This is the **get-or-create** pattern, and it is exactly what the `netbox.netbox` Ansible modules do for you, for every field of every object: the next lab, `sot-nb-load`, loads the whole design with them and proves a second run changes nothing.

Look-then-create still has a gap: if two scripts look at the same moment, both see nothing and both create. NetBox's uniqueness rules catch the duplicate, which is one reason to keep them on.

```quiz
question: "Your idempotent add_r1.py finds that r1's eth2 exists but has a different type than the script says. What does it do?"
choices:
  - text: "Nothing: it only checks that the interface exists, so the difference stays until someone compares the fields too"
    correct: true
    why: "get-or-create by name ignores the other fields. Updating them is the next step up, which the netbox.netbox modules take for every field."
  - text: "It changes the type, because the script is idempotent"
    why: "Idempotent means a second run changes nothing; it doesn't mean the script corrects every field."
  - text: "It fails with a 400 error"
    why: "It never sends a create for eth2, so NetBox has nothing to refuse."
```

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check sot-nb-model
```

## Security lens

- The token in `/root/sot/netbox.env` is the superuser's and may write everything. Give each tool its own token, read-only where it only reads (`sot-nb-inventory`), and keep it out of scripts and Git, as `netbox.env` does.
- The lab serves NetBox over plain HTTP, so the token crosses the LAN readable: choose the **HTTP** preset in **Capture** on the `ctl–sw1` link while running `add_r1.py` and the `Authorization` header is there. Real deployments serve NetBox over HTTP Secure (HTTPS), which encrypts it.
- Every write is in **Operations → Change Log**, with the user and a request id. A change made with a shared token shows only that token's user, which is another reason for one token per tool.
- `admin` / `netbox-lab-pw` is a test login for this lab only; a real NetBox gets named users with only the permissions they need.

## Further consideration

1. The web interface and the API reach the same data. In your team, which changes should only ever come through code (and review), and which may a person make by hand in the form?
2. get-or-create by name treats "a different description" as "exists, fine". When is that the right choice, and when must a loader compare and update every field?

## Reference

- [NetBox documentation: Planning Your Move](https://netboxlabs.com/docs/netbox/getting-started/planning/): the order objects are created in (Concepts, Part 1)
- [NetBox documentation: Devices](https://netboxlabs.com/docs/netbox/models/dcim/device/), [Device types](https://netboxlabs.com/docs/netbox/models/dcim/devicetype/), [Device roles](https://netboxlabs.com/docs/netbox/models/dcim/devicerole/), [Platforms](https://netboxlabs.com/docs/netbox/models/dcim/platform/), [Sites](https://netboxlabs.com/docs/netbox/models/dcim/site/): the objects of Part 1, the primary IP (Part 2)
- [NetBox documentation: Interfaces](https://netboxlabs.com/docs/netbox/models/dcim/interface/): names unique per device, interface types, management-only (Parts 2 and 3)
- [NetBox documentation: IP addresses](https://netboxlabs.com/docs/netbox/models/ipam/ipaddress/) and [Miscellaneous parameters, ENFORCE_GLOBAL_UNIQUE](https://netboxlabs.com/docs/netbox/configuration/miscellaneous/): assigning an address to an interface; duplicates refused in the global table (Parts 2 and 3)
- [NetBox documentation: REST API Overview](https://netboxlabs.com/docs/netbox/integrations/rest-api/): endpoints and methods, filtering, brief objects, v2 tokens and the Bearer header (Concepts, Part 2)
- [NetBox documentation: Change logging](https://netboxlabs.com/docs/netbox/features/change-logging/): every change recorded with its user (Part 1, Security lens)
- [pynetbox](https://github.com/netbox-community/pynetbox) and [pynetbox documentation](https://netboxlabs.com/docs/sdks/pynetbox/): `api()`, `get()`, `create()`, `save()`, `RequestError` (Concepts, Parts 2 and 3)
