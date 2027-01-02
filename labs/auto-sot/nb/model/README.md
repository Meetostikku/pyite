# Recording a router in NetBox, in the web interface and through the API

## Introduction

**What this lab is about.** `sot-primer`, the first lesson of this module, set out NetBox's job: to hold
the intended state of a network, the design that people agreed, so that every tool reads it from one place
instead of from a spreadsheet or from the routers. This lab is where you first put a router into it. NetBox
stores a router as linked objects, a site, a device type, a role, a platform, interfaces and addresses, and
each one must exist before another can point at it. You record one router twice: by hand in the web
interface, where each form shows you what it needs, and then through the Representational State Transfer
(REST) application programming interface (API), the door every later lab's tools use.

**Where it came from.** NetBox was built to automate a company's network provisioning, so programs, not
people, would read the record; `sot-primer` tells that story and the history of REST. The web interface
and the API lead to the same data, with the same checks, which is why entering r1 by hand first teaches
you what a script must send.

**Where it's used today.** NetBox's documentation says that thousands of organizations around the world use
it as their central network source of truth (NetBox documentation, Introduction). The Python client this
lab uses, pynetbox, is NetBox's "Python API client library", kept in the same netbox-community project on
GitHub ([pynetbox](https://github.com/netbox-community/pynetbox)).

**Where this lab fits.** This is the first hands-on lab of the module "NetBox as the source of truth", and
the first of five labs on one network, Kestrel Water's three routers. The next labs keep the same NetBox:
`sot-nb-load` loads the whole design from a file, `sot-nb-inventory` configures the routers from NetBox,
`sot-nb-ipam` gives a new link its addresses, and `sot-nb-reconcile` compares NetBox with the routers.

## Before you start

- `sot-primer`: intended state and actual state, and what NetBox models. This lab puts that model to work.
- `py-net-api`: a Hypertext Transfer Protocol (HTTP) request and its answer, JavaScript Object Notation (JSON), and calling an application programming interface (API) from Python with requests.

You also need to be at home in a Linux shell: running a command and editing a file.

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

A **slug** is a short, URL-friendly name: lower case, digits and dashes, unique among objects of its kind. Tools find objects by slug, so it matters more than the display name. NetBox's web form fills it in from the name as you type. A name in a file also reads better than a number: anyone can tell what a core-router slug means, while the role's id is only a number NetBox gave it.

<details class="deeper"><summary>Going deeper: where the word slug comes from</summary>

NetBox is built on Django, a Python web framework (NetBox documentation, "Introduction"), and Django has a slug field of its own. Its documentation calls a slug "a short label for something, containing only letters, numbers, underscores or hyphens", generally used in web addresses, and notes that "Slug is a newspaper term" ([Django documentation, SlugField](https://docs.djangoproject.com/en/5.2/ref/models/fields/#slugfield)).

</details>

Objects point at each other, so the order matters: a device needs its site, type, role and platform to exist first, and an address can only be assigned to an interface that exists (NetBox documentation, "Planning Your Move").

### Two doors into the same data

The **web interface** is for people: forms, tables, a change log. The **REST API** (Representational State Transfer) is for programs: every object type has a web address, a Uniform Resource Locator (URL), such as `/api/dcim/devices/`, and the HTTP method says what to do: `GET` reads, `POST` creates, `PATCH` changes some fields, `DELETE` removes. Both doors lead to the same database, with the same checks: what the form refuses, the API refuses too (NetBox documentation, "REST API Overview").

The methods are HTTP's own, and the difference between them is a promise. HTTP calls a method **safe** when it is "essentially read-only": the client doesn't ask for any change and doesn't expect one ([RFC 9110 (Request for Comments) §9.2.1](https://www.rfc-editor.org/rfc/rfc9110.html#section-9.2.1)). A read is safe, so you can explore NetBox with reads all day and change nothing. Creating, changing and deleting are not. NetBox's tokens follow the same line: a token without write access can read and do nothing else.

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
text: "Do Task 1 while this card is live: each dot is a packet between NetBox and its database on pg, the queries that each Create button sets off."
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

The Predict: the device form can't be saved without a role. NetBox 4.7 says so at the top of the form, "Before you can add a device you must first create a device role", the **Device role** list is empty, and the field is required. (The **+** button beside the field opens a small form to create one on the spot; it is still a role created first.) That is the dependency order from the Concepts, enforced by the form.

Behind each **Create** button, your browser sent the form to `netbox`, and NetBox wrote rows into PostgreSQL on `pg`: the live card showed those queries on `netbox`'s port. Each save was also written to NetBox's change log: open **Operations → Change Log** to see six entries with your user name.

Nothing on the real r1 changed. NetBox now holds an *intended* r1; the router itself is untouched until a later lab configures it from this record.

```show
title: "r1 and what it points at"
text: "Step through Task 1's six objects as NetBox stores them: each row of a later table names a row of an earlier one."
simplifies: "Three of NetBox's tables, three columns each; the manufacturer and platform appear only as names, and ids, colors and the change log are left out. role id 1 is from Part 2's curl."
scene:
  type: table
  refs: {devices: {site: sites, role: device roles}}
  from: "sot-nb-model, Task 1's objects in NetBox 4.7.7; the role read back by curl in Part 2"
tables:
  sites:
    columns: [name, slug, status]
    rows: []
  device roles:
    columns: [name, slug, id]
    rows: []
  devices:
    columns: [name, site, role]
    rows: []
simulate:
  - caption: "First the place: the site North Works. It points at nothing, so it can be made first."
    tables: {sites: {set: [[North Works, north-works, Active]]}}
    mark: {sites: {North Works: ok}}
  - caption: "Then the catalog: the maker FRRouting (a manufacturer), the model FRR router (a device type) and the software FRR (a platform). Each names its maker."
  - caption: "Then the job: Core router, a device role. NetBox gives it id 1, the number other objects use to point at it."
    tables: {device roles: {set: [[Core router, core-router, "1"]]}}
    mark: {device roles: {Core router: ok}}
  - caption: "Last, the router itself: r1 points at the site and the role by choosing them from lists. That is why the form could not be saved before the role existed."
    tables: {devices: {set: [[r1, North Works, Core router]]}}
    mark: {devices: {r1: ok}}
```

```quiz
question: "You create r2 next week with the same form. Which of the six objects do you need to create again?"
choices:
  - text: "Only the device r2: the site, manufacturer, type, role and platform already exist and are chosen from lists"
    correct: true
    why: "Those objects are shared. A device points at them; it doesn't own them."
  - text: "All six, because each device has its own copy"
    why: "Then a change to the role would have to be made on every device; NetBox stores the role once and every device refers to it."
  - text: "The device and its device type, because a type belongs to one device"
    why: "A device type is a catalog entry for a make and model; any number of devices are made from it."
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
  "description": "",
  "device_count": 0,
  "virtualmachine_count": 0,
  "_depth": 0
}
```

The role comes back as a short "brief" object, with its `id`, so a program can follow it or point at it without another request. NetBox 4.7 adds two counts and `_depth`, the role's level in its tree of roles (0, a role with no parent).

```show
title: "add_r1.py: one request per object"
text: Step through what the script asks NetBox, in the order its output prints.
simplifies: "The requests in the order ctl sent them; the TCP connection and the HTTP headers are left out. The token is shortened, and the address's two assigned_object fields are shown as one \"assigned to\"."
scene:
  type: ladder
  parties: [{script: add_r1.py on ctl}, {netbox: NetBox API}]
  from: "sot-nb-model, Task 2's add_r1.py, requests seen on ctl's eth1 (Dec 21)"
simulate:
  - caption: "First a read: find r1 by name (GET). NetBox answers with r1 and its id, which every later request uses."
    send:
      - {from: script, to: netbox, label: "GET /api/dcim/devices/?name=r1", pdu: {proto: HTTP GET, Path: "/api/dcim/devices/?name=r1", Authorization: "Bearer nbt_…"}}
      - {from: netbox, to: script, label: "200 OK: r1, id 1", at: 0.8}
  - caption: "One write per interface: create lo, eth1, eth2 and eth3 on r1 (a POST each). The script prints created interface for each."
    send:
      - {from: script, to: netbox, label: "POST /api/dcim/interfaces/ (lo)", pdu: {proto: HTTP POST, Path: /api/dcim/interfaces/, name: lo, type: virtual}}
      - {from: script, to: netbox, label: "POST /api/dcim/interfaces/ (eth1)"}
      - {from: script, to: netbox, label: "POST /api/dcim/interfaces/ (eth2)"}
      - {from: script, to: netbox, label: "POST /api/dcim/interfaces/ (eth3)"}
      - {from: netbox, to: script, label: "201 Created, four times", at: 0.8}
    mark: {script: "4 × created interface"}
  - caption: "An address belongs to one interface, so the script first finds r1's eth1 (GET), then creates 192.168.0.1/24 on it (POST)."
    send:
      - {from: script, to: netbox, label: "GET …/interfaces/?device_id=1&name=eth1"}
      - {from: script, to: netbox, label: "POST /api/ipam/ip-addresses/", pdu: {proto: HTTP POST, Path: /api/ipam/ip-addresses/, address: 192.168.0.1/24, status: active, assigned to: r1 eth1}}
      - {from: netbox, to: script, label: "201 Created", at: 0.8}
    mark: {script: "created: eth1 address"}
  - caption: "r1.save() sends only the changed field: r1's management address becomes its primary IPv4 (a PATCH)."
    send:
      - {from: script, to: netbox, label: "PATCH /api/dcim/devices/1/", pdu: {proto: HTTP PATCH, Body: "primary_ip4: <the new address's id>"}}
      - {from: netbox, to: script, label: "200 OK", at: 0.8}
    mark: {script: "primary IPv4 of r1"}
  - caption: "The loopback the same way: find lo, create 10.255.0.1/32 on it. Seven writes in all: four interfaces, two addresses, one PATCH."
    send:
      - {from: script, to: netbox, label: "GET …/interfaces/?device_id=1&name=lo"}
      - {from: script, to: netbox, label: "POST /api/ipam/ip-addresses/ (lo)"}
      - {from: netbox, to: script, label: "201 Created", at: 0.8}
    mark: {script: "created: lo address"}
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
primary IPv4 of r1: 192.168.0.1/24
created address 10.255.0.1/32 on lo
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

The second run stops at the first create. An interface name must be unique on its device (NetBox documentation, "Interfaces"), so the second `lo` is refused. Had it got that far, the addresses would fail too, with `Duplicate IP address found in global table: 10.255.0.1/32`: NetBox refuses a second copy of an address in the global table, the one for addresses that belong to no separate routing table (`ENFORCE_GLOBAL_UNIQUE`, on by default, `sot-reading-ipam`).

NetBox protected the data; the script is what's broken.

HTTP uses the same word, about requests: a method is idempotent when sending the same request several times has the same intended effect as sending it once. The specification lists PUT, DELETE and the read-only methods as idempotent, and says a client should not automatically retry any other kind unless it knows that repeating is harmless or can tell that the first request was never applied ([RFC 9110 §9.2.2](https://www.rfc-editor.org/rfc/rfc9110.html#section-9.2.2)).

Creating is a POST, and POST is not on the list. Picture a script whose connection drops just after it asks for an interface: it can't tell whether NetBox created the interface or never heard the request. Looking first answers that question, which is what the next task does.

```show
title: Create blindly, or look first
text: The first version's second run, then the fixed version run twice.
simplifies: "The traceback is cut to its last line, broken in two; the fixed script's two runs print the same six lines, shown once."
scene: {type: terminal, host: "root@ctl: /root/sot/model", prompt: "#", from: "sot-nb-model, pynetbox with NetBox 4.7.7"}
simulate:
  - caption: "The first version asks NetBox to create lo again (a POST). NetBox checks its rule, one interface name per device, answers 400 Bad Request, and pynetbox raises RequestError with NetBox's own message."
    run:
      cmd: python3 add_r1.py
      out: |
        Traceback (most recent call last):
          ...
        pynetbox.core.query.RequestError: The request failed with code 400 Bad Request:
         {'__all__': ['Interface with this Device and Name already exists.']}
      hl: {"400 Bad Request": bad, "Interface with this Device and Name already exists.": bad}
  - caption: "The fixed version looks first: a read (GET) for each interface and address. Everything is found, so it prints exists and creates nothing, on both runs."
    run:
      cmd: python3 add_r1.py && python3 add_r1.py
      out: |
        exists  interface lo
        exists  interface eth1
        exists  interface eth2
        exists  interface eth3
        exists  address 192.168.0.1/24
        exists  address 10.255.0.1/32
      hl: {exists: ok}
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

## Summary

- You recorded r1 in NetBox twice over: its site, catalog and device by hand in the web interface, then its interfaces and addresses through the API.
- Objects point at each other, so the order matters. The device form couldn't be saved before a device role existed.
- The web interface and the REST API are two doors into the same data, with the same checks.
- Each HTTP method says what to do: read, create, change some fields or delete. Reading is safe; writing needs a token that may write.
- An address is assigned to one interface object by its id, because a name such as eth1 repeats on every router. The primary IPv4 address is the one automation will log in to.
- Your first script failed on its second run, because NetBox refuses a second interface with the same name on one device. After you made it look before it creates, it ran twice and wrote nothing.
- Nothing changed on the real r1. NetBox holds an intended r1 until a later lab configures the router from it.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Slug | a short, URL-friendly name, unique among objects of its kind, that tools use to find an object | What NetBox stores |
| Device type | the make and model of a device; any number of devices are made from it | What NetBox stores |
| Device role | the job a device does in the network | What NetBox stores |
| REST API | NetBox's interface for programs: a web address per object type, and an HTTP method that says what to do | Two doors into the same data |
| Safe method | an HTTP method that is essentially read-only: the client asks for no change | Two doors into the same data |
| Token | a secret tied to a NetBox user, sent in a request's header | Two doors into the same data |
| pynetbox | NetBox's Python client library, which turns each endpoint into an object | pynetbox |
| Primary IPv4 | the address that makes a device reachable for automation | Part 2 — The same objects, through the API |
| Idempotence | running a script twice leaves the data as running it once did | Part 3 — Run it again |
| Get-or-create | look an object up first, and create it only if it isn't there | Part 3 — Run it again |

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
- [NetBox documentation: Introduction](https://netboxlabs.com/docs/netbox/introduction/): thousands of organizations use NetBox as their central network source of truth (Introduction)
- [NetBox documentation: Change logging](https://netboxlabs.com/docs/netbox/features/change-logging/): every change recorded with its user (Part 1, Security lens)
- [pynetbox](https://github.com/netbox-community/pynetbox) and [pynetbox documentation](https://netboxlabs.com/docs/sdks/pynetbox/): `api()`, `get()`, `create()`, `save()`, `RequestError` (Concepts, Parts 2 and 3)
- [Django documentation: SlugField](https://docs.djangoproject.com/en/5.2/ref/models/fields/#slugfield) and [NetBox documentation: Introduction](https://netboxlabs.com/docs/netbox/introduction/): what a slug is, "Slug is a newspaper term"; NetBox is built on Django (Concepts, Going deeper: where the word slug comes from)
- R. Fielding, M. Nottingham, J. Reschke (eds.), ["RFC 9110: HTTP Semantics"](https://www.rfc-editor.org/rfc/rfc9110.html), June 2022: safe methods (§9.2.1), idempotent methods and automatic retries (§9.2.2) (Concepts, Part 3)
