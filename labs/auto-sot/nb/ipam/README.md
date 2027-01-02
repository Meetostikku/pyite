# Next free prefix, next free address: NetBox as the IP plan

## Introduction

**What this lab is about.** `sot-reading-ipam` explained why the address plan must be one record, and how
NetBox can hand out the next free prefix or address on request. This lab uses that hand-out for real. A
new link between r2 and r3 is cabled but has no addresses, and the rule is that nobody picks them by eye:
NetBox's IP Address Management (IPAM) chooses and records them in one step, so two people can never take
the same ones. You then push them with the playbook you already have, and reserve one more /31 for later
by declaring it in a file.

**Where it came from.** `sot-reading-ipam` tells the story of duplicate addresses and of the /31 link. The
rule that lets both addresses of a /31 be used is Request for Comments (RFC) 3021, which has four authors and dates from December
2000 ([RFC 3021](https://www.rfc-editor.org/rfc/rfc3021.html)). The tool in Part 3 is younger. The Linux Foundation announced OpenTofu on September 20, 2023, as an open source alternative to Terraform, in response to Terraform's license change from the Mozilla Public License to the Business Source License ([Linux Foundation](https://www.linuxfoundation.org/press/announcing-opentofu)).

**Where this lab fits.** This is the fourth of five labs on Kestrel Water's network in the module "NetBox
as the source of truth". It builds on `sot-nb-inventory`, whose playbook configures the routers from
NetBox, and the last lab, `sot-nb-reconcile`, compares NetBox with the routers once all three links run
Open Shortest Path First (OSPF).

## Before you start

- `sot-reading-ipam`: containers, /31 links, the global table, and asking NetBox for the next free prefix or address.
- `sot-nb-inventory`: `site.yml` configures the routers from NetBox.

You also need two ideas from the earlier labs: idempotence, which means that a second run changes nothing, and an OSPF (Open Shortest Path First) neighbor in the Full state. You need no OpenTofu experience; the Concepts introduce it.

## Scenario

r2 and r3 are cabled on eth3, and NetBox knows the cable, but the link has no addresses, so OSPF doesn't use it. Kestrel Water's rule is that nobody picks an address by eye: NetBox's IP Address Management (IPAM) hands out the next free one, and records it in the same step, so two people can never choose the same address. You take the link's /31 from NetBox, push it with the playbook you already have, and then reserve the next /31 for an uplink r3 will get next month.

The nodes, with their Internet Protocol (IP) addresses on the lab's local area network (LAN):

| Node | Platform | Role | Lab LAN address |
|---|---|---|---|
| `ctl` | Debian 13: pynetbox, Ansible, OpenTofu 1.13 with the netbox provider | you work here | `eth1` `192.168.0.10/24` |
| `netbox` | NetBox 4.7.7 | the IP plan | `eth1` `192.168.0.20/24` |
| `r1`, `r2` | FRR 10.4, core routers | OSPF on their addressed links | `eth1` `192.168.0.1`, `.2` |
| `r3` | FRR 10.4, edge router | OSPF, announces the default route | `eth1` `192.168.0.3` |

The link plan, all in NetBox's global table:

| Prefix | Status | What |
|---|---|---|
| `10.0.0.0/24` | container | router links, one /31 each |
| `10.0.0.0/31` | active | r1–r2 |
| `10.0.0.2/31` | active | r1–r3 |
| ? | | r2–r3, this lab |

## Concepts for this lab

### Asking NetBox for free space

Every prefix in NetBox has two extra endpoints under it, both in NetBox's REST API (Representational State Transfer application programming interface):

- `GET /api/ipam/prefixes/<id>/available-prefixes/` lists the free blocks inside it, as large as each can be. `POST` to it with a `prefix_length` creates the first free child prefix of that length.
- `GET /api/ipam/prefixes/<id>/available-ips/` lists the free addresses inside it. `POST` creates the first free one, with whatever fields you send, such as the interface it belongs to.

The `POST` is where the safety is. NetBox finds the free space and creates the object in one step, while holding a database lock, so two clients asking at the same moment get different answers (NetBox source, `ipam/api/views.py`). A script that reads the free list and then creates "the first one" in a second request has a gap between the two in which someone else can take it.

Why should a tool choose, when the free list is there for anyone to read? Because choosing and recording are two acts when a person does them, and the mistake lives in between. NetBox's planning guide describes the result: operators "using any (presumed) available IP from a subnet without ever recording its usage" ([NetBox documentation, Planning Your Move](https://netboxlabs.com/docs/netbox/getting-started/planning/)). Joining the two acts removes the gap.

What you give up is the choice itself. You get the first block that fits, not one you like the look of, so anything the numbers used to tell you (which link this is, which site) has to go in the description instead.

In pynetbox, a prefix object has `available_prefixes` and `available_ips`, each with `.list()` and `.create(...)` (pynetbox documentation, IPAM).

### A /31 for a point-to-point link

A link between two routers needs exactly two addresses. In a /31 there are only two, and RFC 3021 (Request for Comments) lets both be used, with no network or broadcast address. The RFC points to the saving: a network with 500 such links saves 1000 addresses, because each link uses "two addresses instead of four" ([RFC 3021 §1](https://www.rfc-editor.org/rfc/rfc3021.html#section-1)). The cost is that both ends must support it.

NetBox treats every address of an IPv4 /31 as usable, so `available-ips` on a /31 offers both. The address it returns carries the prefix's own mask, `10.0.0.4/31`, not `/32`, as Task 1 shows (pynetbox documentation, IPAM). Since NetBox 4.5.1 the request may ask for a different prefix length instead (NetBox v4.5 release notes, #21144); this lab doesn't need it.

### Idempotent allocation

"Take the next free one" is the opposite of idempotent: run it twice and you get two. A script that allocates must first look for what it allocated last time and reuse it. `new_link.py` looks for a prefix whose description is `r2-r3 link`, and for an address of that prefix on each interface. It takes a new one only when there is none.

The Hypertext Transfer Protocol (HTTP) draws the same line. Its specification lists the idempotent methods, the ones a client may repeat without a second effect, and POST is not among them ([RFC 9110 §9.2.2](https://www.rfc-editor.org/rfc/rfc9110.html#section-9.2.2)).

That matters most when something goes wrong halfway. If the connection drops after NetBox has allocated the prefix but before the answer arrives, the script doesn't know whether it got one. The specification says a client should not retry such a request automatically unless it can tell that the first one was never applied.

A script that simply tries again may take a second block, leaving the first in NetBox. A script that looks for its own description first finds the block and carries on. The description is doing real work here: it is how the script recognizes what is already its own.

### Declaring it instead: OpenTofu

OpenTofu describes objects in files and makes the real thing match. It is an open source alternative to Terraform; the Introduction says how it began.

It answers "is this one already mine?" in its own way, with a **state** file that maps each resource in your files to a real object. The documentation says the early prototypes had no such file and relied on tags on the objects themselves, and that the first major problem was a simple one: "not all resources support tags" ([OpenTofu: Purpose of State](https://opentofu.org/docs/language/state/purpose/)).

That is the same choice you face here. The script above marks the object, with a description; OpenTofu keeps a record beside it. The documentation calls state "a necessary requirement for OpenTofu to function".

The e-breuninger `netbox` provider's `netbox_available_prefix` resource takes the next free child prefix when it is created, then keeps it as an ordinary object; a second `tofu apply` finds it in OpenTofu's state and changes nothing. The provider's documentation lists the NetBox versions it was tested with, up to 4.6.10. This lab's NetBox is 4.7.7, and the provider says so with a warning. The lab uses only the prefix resource, and that works here; treat anything else as untested.

## Part 1 — The next free /31, from a script

### The idea

Ask NetBox what is free in the links container. `10.0.0.0/24` has the id 2 in this lab's NetBox:

```bash on:ctl
curl -s -H "Authorization: Bearer $NETBOX_TOKEN" "$NETBOX_URL/api/ipam/prefixes/?prefix=10.0.0.0/24" | jq '.results[0].id'
curl -s -H "Authorization: Bearer $NETBOX_TOKEN" "$NETBOX_URL/api/ipam/prefixes/2/available-prefixes/" | jq -r '.[].prefix'
```

```text
2
10.0.0.4/30
10.0.0.8/29
10.0.0.16/28
10.0.0.32/27
10.0.0.64/26
10.0.0.128/25
```

The two link /31s fill `10.0.0.0/30`; everything from `10.0.0.4` up is free, listed as the largest aligned blocks. The next /31 will be `10.0.0.4/31`, the start of the first block.

```show
title: One POST, one /31, both ends
text: Step through what NetBox offers, then new_link.py's two runs.
simplifies: "Two of NetBox's tables, three columns each; the first command's prefix-id lookup is left out, and curl's token header is shortened to \"…\". The two existing /31s are labeled with the design's link, from gen_design.py."
scene:
  - {type: terminal, host: "root@ctl: /root/sot/ipam", prompt: "#", from: "sot-nb-ipam, NetBox 4.7.7 and pynetbox on ctl"}
  - type: table
tables:
  "children of 10.0.0.0/24":
    columns: [prefix, link, status]
    rows:
      - [10.0.0.0/31, r1–r2, active]
      - [10.0.0.2/31, r1–r3, active]
  "addresses on eth3":
    columns: [address, device, interface]
    rows: []
simulate:
  - caption: "The two link /31s fill 10.0.0.0/30. NetBox lists what is free as the largest aligned blocks, from 10.0.0.4 up."
    run:
      cmd: curl -s -H "…" "$NETBOX_URL/api/ipam/prefixes/2/available-prefixes/" | jq -r '.[].prefix'
      out: |
        10.0.0.4/30
        10.0.0.8/29
        10.0.0.16/28
        10.0.0.32/27
        10.0.0.64/26
        10.0.0.128/25
      hl: {10.0.0.4/30: ok}
  - caption: "new_link.py finds no prefix described r2-r3 link, so it asks NetBox for the next free /31 (a POST to available-prefixes, prefix_length 31). NetBox takes the start of the first free block."
    run:
      cmd: python3 new_link.py
      out: created prefix 10.0.0.4/31
      hl: {10.0.0.4/31: ok}
    tables: {"children of 10.0.0.0/24": {set: [[10.0.0.4/31, "r2-r3 link", active]]}}
    mark: {"children of 10.0.0.0/24": {10.0.0.4/31: ok}}
  - caption: "Then one request per end for the next free address in the new /31 (a POST to its available-ips). In a /31 both addresses are usable, and each keeps the prefix's mask."
    run:
      out: |
        created address 10.0.0.4/31 on r2 eth3
        created address 10.0.0.5/31 on r3 eth3
      hl: {"10.0.0.4/31 on r2 eth3": ok, "10.0.0.5/31 on r3 eth3": ok}
    tables: {"addresses on eth3": {set: [[10.0.0.4/31, r2, eth3], [10.0.0.5/31, r3, eth3]]}}
  - caption: "The second run finds the prefix by its description and each address by its interface. It creates nothing, and 10.0.0.6/31 stays free."
    run:
      cmd: python3 new_link.py
      out: |
        exists  prefix 10.0.0.4/31
        exists  address 10.0.0.4/31 on r2 eth3
        exists  address 10.0.0.5/31 on r3 eth3
      hl: {exists: info}
```

**Predict.** You run the finished script a second time. Which requests does it send, and does `10.0.0.6/31` get used?

**Task 1.** Write `/root/sot/ipam/new_link.py` and run it twice:

```bash on:ctl
cd /root/sot/ipam
cat > new_link.py <<'EOF'
#!/usr/bin/env python3
"""new_link.py: give the r2–r3 link its /31 and both its addresses, all chosen by NetBox. Safe to run again."""
import os

import pynetbox

nb = pynetbox.api(os.environ["NETBOX_URL"], token=os.environ["NETBOX_TOKEN"])
LINK = "r2-r3 link"
ENDS = [("r2", "eth3"), ("r3", "eth3")]

# 1. the link's prefix: the one already recorded for it, or the next free /31 in the links container
link = nb.ipam.prefixes.get(description=LINK)
if link:
    print("exists  prefix", link.prefix)
else:
    container = nb.ipam.prefixes.get(prefix="10.0.0.0/24")
    link = container.available_prefixes.create({"prefix_length": 31, "status": "active", "description": LINK})
    print("created prefix", link.prefix)

# 2. each end: its address in that prefix, or the next free one
for device, ifname in ENDS:
    iface = nb.dcim.interfaces.get(device=device, name=ifname)
    have = nb.ipam.ip_addresses.get(interface_id=iface.id, parent=link.prefix)
    if have:
        print("exists  address", have.address, "on", device, ifname)
    else:
        ip = link.available_ips.create({"status": "active", "assigned_object_type": "dcim.interface",
                                        "assigned_object_id": iface.id})
        print("created address", ip.address, "on", device, ifname)
EOF
python3 new_link.py
python3 new_link.py
```

| Line | What it does |
|---|---|
| `nb.ipam.prefixes.get(description=LINK)` | the lookup that makes it idempotent: a prefix described `r2-r3 link`, or `None` |
| `container.available_prefixes.create({"prefix_length": 31, ...})` | the `POST` to `available-prefixes`; the other fields go on the new prefix |
| `nb.dcim.interfaces.get(device=device, name=ifname)` | the interface, by device name and interface name |
| `ip_addresses.get(interface_id=..., parent=link.prefix)` | an address on that interface, inside the link's prefix |
| `link.available_ips.create({...})` | the `POST` to `available-ips`, assigned to the interface |

### What happened

```text
created prefix 10.0.0.4/31
created address 10.0.0.4/31 on r2 eth3
created address 10.0.0.5/31 on r3 eth3
exists  prefix 10.0.0.4/31
exists  address 10.0.0.4/31 on r2 eth3
exists  address 10.0.0.5/31 on r3 eth3
```

The Predict: the second run sends only lookups. It finds the prefix by its description and each address by its interface, and creates nothing, so `10.0.0.6/31` stays free.

Without the lookups it would have taken `10.0.0.6/31` and two more addresses, with nothing on the network to show for it. In [NetBox](web:netbox:80), open **IPAM → Prefixes** (IP Address Management) → `10.0.0.0/24` → **Child Prefixes**: three /31s now.

```quiz
question: "Why does new_link.py POST to available-prefixes instead of reading the free list and then creating 10.0.0.4/31 itself?"
choices:
  - text: "The POST finds and creates in one locked step, so another client asking at the same moment can't get the same /31"
    correct: true
    why: "Read-then-create leaves a gap between the two requests; NetBox's allocation endpoint closes it."
  - text: "Creating a prefix by its address is not allowed"
    why: "It is, with POST /api/ipam/prefixes/; it just doesn't protect you from a second client."
  - text: "The free list doesn't show /31s"
    why: "It shows the largest free blocks; a /31 is the first half of the first one."
```

## Part 2 — The same playbook, new addresses

### The idea

Nothing about the templates or `site.yml` has to change. The inventory reads r2's and r3's eth3 again, now with an address each; `base.j2` writes `ip address` and the OSPF lines for any interface with an address. Changing the network is changing NetBox, then running the same playbook.

```show
title: OSPF on the new link
text: "Live: OSPF on r2's eth3 (protocol 89). Run Task 2 and watch the Hellos start."
live:
  link: r2:eth3
  filter: proto 89
  match: Hello
  label: "OSPF Hello"
  color: "#1c7ed6"
simulate:
  - caption: "site.yml renders r2's and r3's files again; eth3 now has an address and OSPF. Their files changed, so frr-reload runs on both; r1's file didn't, so its reload is skipped."
    send:
      - {path: [ctl, sw1, r2], label: "new frr.conf", color: "#e8590c"}
      - {path: [ctl, sw1, r3], label: "new frr.conf", color: "#e8590c"}
  - caption: "r2 and r3 send Hellos on eth3 and become Full neighbors."
    send:
      - {from: r2, to: r3, label: "Hello", color: "#1c7ed6"}
      - {from: r3, to: r2, label: "Hello", color: "#1c7ed6"}
```

**Predict.** Which of the three routers will report `changed`?

**Task 2.** Run the playbook:

```bash on:ctl
cd /root/sot/ansible && ansible-playbook -i netbox.yml site.yml
```

### What happened

```text
PLAY RECAP *********************************************************************
r1                         : ok=1    changed=0    unreachable=0    failed=0    skipped=1    rescued=0    ignored=0
r2                         : ok=2    changed=2    unreachable=0    failed=0    skipped=0    rescued=0    ignored=0
r3                         : ok=2    changed=2    unreachable=0    failed=0    skipped=0    rescued=0    ignored=0
```

The Predict: only r2 and r3 changed; r1's file came out the same, so its reload was skipped. On `r2`, `show ip ospf neighbor` now lists r3 (10.255.0.3) over `eth3:10.0.0.4` as `Full`, next to r1. The three routers form a triangle, and traffic between r2 and r3 no longer goes through r1.

```quiz
question: "A colleague configures 10.0.0.6/31 on r1 eth4 by hand, without NetBox. What can go wrong next?"
choices:
  - text: "NetBox still lists 10.0.0.6/31 as free (or reserved for something else), so the next allocation can hand it out a second time"
    correct: true
    why: "NetBox only knows what is recorded in it; an address used but not recorded is invisible to the IP plan."
  - text: "NetBox notices and marks it used"
    why: "NetBox doesn't read the network; comparing it with the network is sot-nb-reconcile."
  - text: "The playbook removes it at the next run"
    why: "eth4 isn't in NetBox, so the template writes nothing for it, and frr-reload runs only when the file changed."
```

## Part 3 — Reserving the next /31 with OpenTofu

### The idea

r3 will get a second uplink next month. Reserve its /31 now, so nobody else takes it, and record that as a file rather than a script run. The Terraform-language file below declares one resource; `tofu apply` creates it with the first free /31, and from then on OpenTofu remembers which prefix it is, in its state file `terraform.tfstate`.

```show
title: plan, apply, plan
text: Step through OpenTofu's answers after tofu init.
simplifies: "Output trimmed to the result lines: the plan tofu apply shows, the yes it asks for and the provider's version warning are left out."
scene: {type: terminal, host: "root@ctl: /root/sot/ipam/tofu", prompt: "#", from: "sot-nb-ipam, OpenTofu with e-breuninger/netbox 6.0.1 on ctl"}
simulate:
  - caption: "tofu apply reads the container 10.0.0.0/24, finds no r3_uplink2 in its state, and creates it: the next free /31, asked for with a POST to available-prefixes."
    run:
      cmd: tofu apply
      out: |
        Apply complete! Resources: 1 added, 0 changed, 0 destroyed.

        Outputs:

        r3_uplink2 = "10.0.0.6/31"
      hl: {"1 added": ok, "10.0.0.6/31": ok}
  - caption: "OpenTofu's state file (terraform.tfstate) now holds the prefix's id. tofu plan reads that prefix from NetBox, compares it with main.tf and finds them equal."
    run:
      cmd: tofu plan
      out: No changes. Your infrastructure matches the configuration.
      hl: {"No changes.": ok}
```

**Predict.** After the first `tofu apply`, you run it again. Will it take `10.0.0.8/31` as well?

**Task 3.** In `/root/sot/ipam/tofu`, write `main.tf`:

```hcl
terraform {
  required_providers {
    netbox = {
      source  = "e-breuninger/netbox"
      version = "6.0.1"
    }
  }
}

# server_url and api_token come from NETBOX_SERVER_URL and NETBOX_API_TOKEN (/root/sot/netbox.env)
provider "netbox" {}

# the container the link /31s are taken from
data "netbox_prefix" "links" {
  prefix = "10.0.0.0/24"
}

# the next free /31 in it, reserved for r3's second uplink (planned, not cabled yet)
resource "netbox_available_prefix" "r3_uplink2" {
  parent_prefix_id = data.netbox_prefix.links.id
  prefix_length    = 31
  status           = "reserved"
  description      = "reserved: r3 second uplink"
}

output "r3_uplink2" {
  value = netbox_available_prefix.r3_uplink2.prefix
}
```

- `required_providers`: the provider and its exact version. `ctl` has only that version, in a local mirror, so `tofu init` works with no Internet.
- `data "netbox_prefix"`: reads an existing object; here, to get the container's id.
- `resource "netbox_available_prefix"`: the object OpenTofu owns: the first free `/31` under `parent_prefix_id`, with the status and description given.
- `output`: what to print after apply.

Then:

```bash on:ctl
cd /root/sot/ipam/tofu
tofu init
tofu apply
tofu plan
```

- `tofu init`: installs the provider from the mirror.
- `tofu apply`: shows the plan, asks you to type `yes`, then creates the prefix.
- `tofu plan`: what OpenTofu would change now.

### What happened

```text
Apply complete! Resources: 1 added, 0 changed, 0 destroyed.

Outputs:

r3_uplink2 = "10.0.0.6/31"
...
No changes. Your infrastructure matches the configuration.
```

Each command also prints `Warning: Possibly unsupported Netbox version`: the provider was tested with NetBox up to 4.6.10 and this is 4.7.7. The prefix resource worked here; before relying on other resources with NetBox 4.7, test them, or wait for a provider release that lists it.

`10.0.0.6/31` is in NetBox as **Reserved**, so `available-prefixes` skips it: the next link would get `10.0.0.8/31`. The Predict: no, the second apply and the plan both say no changes, because the state remembers which prefix this resource is. Delete `terraform.tfstate` and apply again, and OpenTofu would take yet another /31: the state is what makes the declaration idempotent, as the description lookup did for `new_link.py`.

```quiz
question: "new_link.py and main.tf both allocate idempotently. What does each use to recognize what it allocated before?"
choices:
  - text: "new_link.py finds the prefix in NetBox by its description; OpenTofu keeps the prefix's id in its own state file"
    correct: true
    why: "Lose the description (or the state) and both would allocate again."
  - text: "Both ask NetBox for the free list and compare"
    why: "The free list says what is free, not what you took last time."
  - text: "NetBox refuses a second allocation from the same client"
    why: "NetBox will hand out as many free prefixes as you ask for."
```

## Summary

- NetBox finds a free prefix or address and records it in one step, under a lock. Two clients that ask at the same moment get different answers.
- What you give up is the choice. You get the first block that fits, so the description has to say what the prefix is for.
- Both addresses of a /31 can be used on a point-to-point link, one for each end.
- Taking the next free one is not idempotent by itself. Your script looks for what it took last time, by its description, and its second run created nothing.
- You gave the r2–r3 link its prefix and both its addresses, then ran the playbook unchanged. Only r2 and r3 changed, and they became OSPF neighbors over the link.
- You reserved the next /31 with OpenTofu. Its state file remembers which prefix the resource is, so a second apply changes nothing.
- An address used on a router but not recorded in NetBox is invisible to the IP plan, and can be handed out again.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Container | the prefix that holds the router links, one /31 each | Scenario |
| Available prefixes | the endpoint that lists a prefix's free blocks, or creates the first free one of a given length | Asking NetBox for free space |
| Available IPs | the endpoint that lists a prefix's free addresses, or creates the first free one | Asking NetBox for free space |
| Point-to-point /31 | a prefix with only two addresses, both usable, one for each end of the link | A /31 for a point-to-point link |
| Idempotent allocation | looking for what was allocated last time, and taking a new block only when there is none | Idempotent allocation |
| OpenTofu | a tool that describes objects in files and makes the real thing match | Declaring it instead: OpenTofu |
| State file | OpenTofu's record that maps each resource in your files to a real object | Declaring it instead: OpenTofu |
| Reserved | the status of a prefix recorded now for later use, so nobody else takes it | Part 3 — Reserving the next /31 with OpenTofu |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check sot-nb-ipam
```

## Security lens

- Allocation writes to NetBox, so it needs a write-enabled token. Scope its user to IP Address Management objects; it has no business changing devices.
- `terraform.tfstate` holds every attribute of the objects OpenTofu manages. Here that is one prefix; with other resources it can hold secrets. Keep state files out of Git, and protect them where they are stored.
- Taking addresses only from NetBox is a control in itself: an address nobody recorded can't be handed out twice, and every allocation is in the change log with its user.

## Further consideration

1. `new_link.py` recognizes its prefix by a description. What happens if someone edits that description in NetBox? What would be a sturdier key: a tag, a custom field, the cable itself?
2. You used three ways to allocate in this module: a script, OpenTofu, and (in `sot-reading-ipam`) Ansible's `netbox_prefix` with `first_available`. Which would you give a team that adds links every week, and why?

## Reference

- [NetBox documentation: IP Address Management](https://netboxlabs.com/docs/netbox/features/ipam/): containers, child prefixes, utilization (Scenario, Part 1)
- [NetBox documentation: Prefixes](https://netboxlabs.com/docs/netbox/models/ipam/prefix/): status, container, reserved (Parts 1 and 3)
- [NetBox source: ipam/api/views.py](https://github.com/netbox-community/netbox/blob/main/netbox/ipam/api/views.py): available-prefixes and available-ips, the advisory lock (Concepts)
- [NetBox source: ipam/models/ip.py](https://github.com/netbox-community/netbox/blob/main/netbox/ipam/models/ip.py): /31 and /32 fully usable (Concepts)
- [NetBox v4.5 release notes](https://netboxlabs.com/docs/netbox/release-notes/version-4.5/): #21144, a prefix length for addresses from available-ips, since 4.5.1 (Concepts)
- [RFC 3021: Using 31-Bit Prefixes on IPv4 Point-to-Point Links](https://www.rfc-editor.org/rfc/rfc3021.html) (Introduction, Concepts)
- [pynetbox: IPAM](https://netboxlabs.com/docs/sdks/pynetbox/ipam/): `available_prefixes`, `available_ips`, `.list()`, `.create()` (Concepts, Part 1)
- [e-breuninger/netbox provider: netbox_available_prefix](https://github.com/e-breuninger/terraform-provider-netbox/blob/master/docs/resources/available_prefix.md) and [the provider's README](https://github.com/e-breuninger/terraform-provider-netbox): the resource, `NETBOX_SERVER_URL` and `NETBOX_API_TOKEN`, the tested NetBox versions (Concepts, Part 3)
- [OpenTofu documentation: State](https://opentofu.org/docs/language/state/) and [tofu plan](https://opentofu.org/docs/cli/commands/plan/) (Part 3)
- [NetBox documentation: Planning Your Move](https://netboxlabs.com/docs/netbox/getting-started/planning/): addresses taken "without ever recording its usage" (Concepts)
- R. Fielding, M. Nottingham, J. Reschke (eds.), ["RFC 9110: HTTP Semantics"](https://www.rfc-editor.org/rfc/rfc9110.html), June 2022: idempotent methods (§9.2.2) (Concepts)
- [Linux Foundation Launches OpenTofu](https://www.linuxfoundation.org/press/announcing-opentofu), Linux Foundation, September 20, 2023: the origin of OpenTofu and the license change (Introduction)
- [OpenTofu documentation: Purpose of State](https://opentofu.org/docs/language/state/purpose/): mapping to the real world, the early prototypes without state (Concepts)
