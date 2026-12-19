# NetBox as Ansible's inventory: configuring the routers from NetBox

## Before you start

- `sot-nb-load`: the design is in NetBox, loaded with netbox.netbox modules.
- `auto-iac`: a Jinja2 template, `ansible.builtin.template`, and `frr-reload.py --reload`.

## Scenario

NetBox now holds Kestrel Water's whole design, but the three routers still run nothing but a hostname. Today NetBox stops being documentation and starts driving the network: Ansible asks NetBox which routers exist and what each one should have, and configures them from the answer. Nobody writes a hosts file, and no address appears anywhere but in NetBox.

The nodes, with their Internet Protocol (IP) addresses on the lab's local area network (LAN):

| Node | Platform | Role in NetBox | Lab LAN address |
|---|---|---|---|
| `ctl` | Debian 13, Ansible with the netbox.netbox collection | runs the playbooks | `eth1` `192.168.0.10/24` |
| `netbox` | NetBox 4.7.7 | the source of truth | `eth1` `192.168.0.20/24` |
| `r1`, `r2` | FRR 10.4 | Core router, North Works | `eth1` `192.168.0.1`, `.2` |
| `r3` | FRR 10.4 | Edge router, South Reservoir: it will announce the default route | `eth1` `192.168.0.3` |

`ctl` logs in to each router over the Secure Shell protocol (SSH) as the automation account `netops`, with the key in `/root/.ssh`. Work in `/root/sot/ansible` on `ctl`.

## Concepts for this lab

### A dynamic inventory

Ansible's **inventory** is its list of hosts, their groups and their variables. A static inventory is a file someone keeps up to date. A **dynamic inventory** is a plugin that builds the list fresh at every run, from another system. `netbox.netbox.nb_inventory` builds it from NetBox:

- **Hosts**: one per NetBox device that matches `query_filters`. Here only devices whose status is active and that have a primary IP: a planned router, or one without a management address, is left out.
- **`ansible_host`**: the device's primary IPv4 address, without its mask. That is the address Ansible connects to.
- **Groups**: one per value of each `group_by` choice. `device_roles` makes `device_roles_core-router` and `device_roles_edge-router`, `sites` makes `sites_north-works` and `sites_south-reservoir`. Ansible group names may not contain dashes, and this lab's `ansible.cfg` sets `force_valid_group_names = always`, so they become `device_roles_core_router` and so on, with a warning saying so.
- **Host variables**: the device's fields (`sites`, `device_roles`, `platforms`, `primary_ip4` and more) and, with `interfaces: true`, its interfaces, each with its `ip_addresses`.

The plugin reads the token from the `NETBOX_TOKEN` environment variable, so `netbox.yml` holds no secret (collection 3.24.0 documentation).

### Role decides the play

A playbook picks its hosts by group: `hosts: device_roles_edge_router`. So the role a device has in NetBox decides which play configures it, and so what configuration it gets. Moving a router from one role to another in NetBox moves it from one play to the other at the next run. `sot-troubleshooting` has a router with the wrong role.

### One base, small differences

Core and edge routers share almost everything: interfaces, addresses, OSPF (Open Shortest Path First). Jinja2's **template inheritance** keeps the shared part in one file: `base.j2` holds the whole configuration with an empty named **block**, and `edge.j2` says `{% extends "base.j2" %}` and fills that block with what only an edge router has, here `default-information originate always`. That line makes r3 announce a default route (0.0.0.0/0) into OSPF even though it has none itself (FRR documentation, OSPF): it stands for the uplink a real edge router would carry. `core.j2` extends the base and adds nothing.

## Part 1 — Ansible asks NetBox

### The idea

```show
title: One inventory run, three questions
text: Step through what ansible-inventory asks NetBox before any play runs.
simplifies: Each list is one request here; the plugin pages through longer lists and asks for a few more kinds of object.
simulate:
  - caption: "The plugin asks for the devices that match query_filters: active, with a primary IP. Three come back."
    send:
      - {path: [ctl, sw1, netbox], label: "GET devices?status=active", color: "#1c7ed6", pdu: {proto: HTTP request, Method: GET, Path: "/api/dcim/devices/?…", Authorization: "Bearer nbt_…"}, tag: [Path]}
      - {path: [netbox, sw1, ctl], label: "200: r1, r2, r3", color: "#c2255c", at: 1.2}
  - caption: "With interfaces true, it asks for their interfaces and their IP addresses."
    send:
      - {path: [ctl, sw1, netbox], label: "GET interfaces, ip-addresses", color: "#1c7ed6"}
      - {path: [netbox, sw1, ctl], label: "200: 12 interfaces, 10 addresses", color: "#c2255c", at: 1.2}
  - caption: "On ctl, it builds the groups from each device's role and site, and sets ansible_host from the primary IPv4. Only now does Ansible know r1, r2 and r3 exist."
    send:
      - {path: [ctl, sw1, netbox], label: "no more requests", color: "#2b8a3e"}
```

**Predict.** `r3` will appear in two groups. Which?

**Task 1.** In `/root/sot/ansible`, write `netbox.yml`:

```yaml
# Ansible's inventory, read from NetBox at every run. The token comes from NETBOX_TOKEN (/root/sot/netbox.env).
plugin: netbox.netbox.nb_inventory
api_endpoint: http://netbox
group_by:
  - device_roles
  - sites
query_filters:
  - status: active
  - has_primary_ip: "true"
interfaces: true
```

- `plugin`: which inventory plugin reads this file. The file name must end in `netbox.yml` or `nb.yml` for this plugin.
- `api_endpoint`: NetBox's address.
- `group_by`: which fields become groups.
- `query_filters`: NetBox filters sent with the device request, so NetBox does the filtering.
- `interfaces: true`: add each device's interfaces and addresses to its host variables.

Then look at what Ansible sees:

```bash on:ctl
cd /root/sot/ansible
ansible-inventory -i netbox.yml --graph
ansible-inventory -i netbox.yml --host r3 | jq '{ansible_host, device_roles, sites}'
```

### What happened

```text
[WARNING]: Invalid characters were found in group names and automatically replaced, use -vvvv to see details
@all:
  |--@ungrouped:
  |--@sites_north_works:
  |  |--r1
  |  |--r2
  |--@sites_south_reservoir:
  |  |--r3
  |--@device_roles_core_router:
  |  |--r1
  |  |--r2
  |--@device_roles_edge_router:
  |  |--r3
{
  "ansible_host": "192.168.0.3",
  "device_roles": ["edge-router"],
  "sites": ["south-reservoir"]
}
```

The Predict: r3 is in `sites_south_reservoir` and `device_roles_edge_router`. Every name and address here came from NetBox a second ago; nothing was typed into an inventory file. You may also see warnings that `serial` and `tags` are reserved names: NetBox fields that share a name with Ansible keywords, harmless here.

Run `ansible-inventory -i netbox.yml --host r1 | jq '.interfaces[] | {name, mgmt_only, ip_addresses: [.ip_addresses[].address]}'` to see what the templates will read: each interface, whether it is management-only, and its addresses.

```quiz
question: "A new router r4 is added in NetBox with status Planned and no primary IP. What does the next ansible-inventory run do with it?"
choices:
  - text: "Leaves it out: the query filters ask only for active devices with a primary IP"
    correct: true
    why: "The filters are sent to NetBox with the request, so r4 never reaches Ansible."
  - text: "Adds it, ungrouped"
    why: "It would be grouped by its role and site if it matched; it doesn't match the filters."
  - text: "Fails, because r4 has no address to connect to"
    why: "Without the has_primary_ip filter it would be listed, and fail only when a play tried to reach it."
```

## Part 2 — Templates that read NetBox

### The idea

The template turns each host's NetBox data into FRR configuration. The loop skips management interfaces (`mgmt_only`), writes each interface's addresses, puts every addressed interface into OSPF area 0, and takes the router ID from the loopback's address:

| NetBox data (host variable) | FRR line it becomes |
|---|---|
| interface `eth2`, description `to r2` | `interface eth2`, ` description to r2` |
| its address `10.0.0.0/31` | ` ip address 10.0.0.0/31` |
| an addressed link interface | ` ip ospf area 0`, ` ip ospf network point-to-point` |
| `lo` with `10.255.0.1/32` | ` ip ospf area 0`, ` ip ospf passive`, and `ospf router-id 10.255.0.1` |
| role Edge router (the play) | ` default-information originate always` |

```show
title: From NetBox fields to FRR lines
text: Step through how r3's configuration is built.
simplifies: The template runs on ctl; nothing is sent to the routers in this Part.
tables:
  "build/r3.conf":
    columns: [from, line]
    rows: []
simulate:
  - caption: "base.j2 loops over r3's interfaces, skipping eth1 (management only). eth2 has 10.0.0.3/31, so it gets the address and OSPF."
    tables: {"build/r3.conf": {set: [["interface eth2", " ip address 10.0.0.3/31"], ["interface eth2", " ip ospf area 0"]]}}
  - caption: "eth3 has no address yet in NetBox: just its interface stanza, no OSPF. lo gets its /32 and becomes the router ID."
    tables: {"build/r3.conf": {set: [["interface eth2", " ip address 10.0.0.3/31"], ["interface eth3", "(no lines)"], ["interface lo", " ip address 10.255.0.3/32"], ["router ospf", " ospf router-id 10.255.0.3"]]}}
  - caption: "r3 is in the edge play, so edge.j2 renders it, and its block adds the default route line. r1 and r2, in the core play, get the same base with an empty block."
    tables: {"build/r3.conf": {set: [["interface eth2", " ip address 10.0.0.3/31"], ["interface eth3", "(no lines)"], ["interface lo", " ip address 10.255.0.3/32"], ["router ospf", " ospf router-id 10.255.0.3"], ["edge.j2 block", " default-information originate always"]]}}
```

**Predict.** r3's eth3 is cabled in NetBox but has no address. What will `build/r3.conf` contain for it?

**Task 2.** Write the three templates in `/root/sot/ansible/templates`:

```bash on:ctl
cd /root/sot/ansible && mkdir -p templates build
cat > templates/base.j2 <<'J2'
! {{ ansible_managed }}
frr version 10.4
frr defaults traditional
hostname {{ inventory_hostname }}
service integrated-vtysh-config
!
{% for intf in interfaces | rejectattr('mgmt_only') | sort(attribute='name') %}
interface {{ intf.name }}
{% if intf.description %}
 description {{ intf.description }}
{% endif %}
{% for ip in intf.ip_addresses %}
 ip address {{ ip.address }}
{% endfor %}
{% if intf.ip_addresses and intf.name == 'lo' %}
 ip ospf area 0
 ip ospf passive
{% elif intf.ip_addresses %}
 ip ospf area 0
 ip ospf network point-to-point
{% endif %}
exit
!
{% endfor %}
router ospf
 ospf router-id {{ (interfaces | selectattr('name', 'equalto', 'lo') | first).ip_addresses[0].address.split('/')[0] }}
{% block ospf_extra %}{% endblock %}
exit
!
J2
printf '{%% extends "base.j2" %%}\n' > templates/core.j2
printf '{%% extends "base.j2" %%}\n{%% block ospf_extra %%}\n default-information originate always\n{%% endblock %%}\n' > templates/edge.j2
```

- `interfaces | rejectattr('mgmt_only')`: every interface whose `mgmt_only` is false; `sort(attribute='name')` keeps the order stable, so the file only changes when the data does.
- `selectattr('name', 'equalto', 'lo') | first`: the loopback; `.ip_addresses[0].address.split('/')[0]` is its address without the mask.
- `{% block ospf_extra %}{% endblock %}`: the empty place a child template may fill.
- The `printf` lines double each `%` because `printf` treats one as the start of a format.

Then a playbook that renders on `ctl` only, one play per role, into `build/`:

```bash on:ctl
cat > render.yml <<'YAML'
- name: Render the core routers
  hosts: device_roles_core_router
  gather_facts: false
  tasks:
    - name: Render templates/core.j2
      ansible.builtin.template: {src: templates/core.j2, dest: "build/{{ inventory_hostname }}.conf"}
      delegate_to: localhost

- name: Render the edge routers
  hosts: device_roles_edge_router
  gather_facts: false
  tasks:
    - name: Render templates/edge.j2
      ansible.builtin.template: {src: templates/edge.j2, dest: "build/{{ inventory_hostname }}.conf"}
      delegate_to: localhost
YAML
ansible-playbook -i netbox.yml render.yml
cat build/r3.conf
```

`delegate_to: localhost` runs the task on `ctl` for each router, so the file lands in `build/` without touching any router.

### What happened

```text
interface eth2
 description to r1
 ip address 10.0.0.3/31
 ip ospf area 0
 ip ospf network point-to-point
exit
!
interface eth3
exit
!
interface lo
 description loopback, OSPF router ID
 ip address 10.255.0.3/32
 ip ospf area 0
 ip ospf passive
exit
!
router ospf
 ospf router-id 10.255.0.3
 default-information originate always
exit
```

Every address in that file is one you loaded into NetBox in `sot-nb-load`; the template only arranges them. `diff build/r1.conf build/r3.conf` shows the differences: names, addresses, descriptions, and the one line from `edge.j2`. The Predict: eth3 has an empty stanza, `interface eth3` and `exit`, because the r2–r3 cable exists in NetBox but no addresses do yet: that is `sot-nb-ipam`.

```quiz
question: "Kestrel Water wants every router to log to a new syslog server. Where does that line go?"
choices:
  - text: "base.j2: every router gets it, through both child templates"
    correct: true
    why: "What all routers share belongs in the base; the children hold only differences."
  - text: "core.j2 and edge.j2, once each"
    why: "That works, but every shared line kept twice is a chance for the two copies to drift apart."
  - text: "NetBox, as a new interface"
    why: "A syslog server is a setting, not an interface; NetBox could hold it as data (config contexts), but not as an interface."
```

## Part 3 — Push and watch OSPF come up

### The idea

`site.yml` is `render.yml` pointed at the routers: the template task writes the rendered file to `/etc/frr/intended/frr.conf` on each router, and when the file changed, `frr-reload.py --reload` makes FRR's running configuration match it, adding and removing only the lines that differ. `register: conf` and `when: conf.changed` skip the reload when nothing changed, so a second run touches nothing.

```show
title: OSPF from NetBox's addresses
text: "Live: OSPF on the r1–r3 link (protocol 89, carried directly in IP). Run Task 3 and watch Hellos start."
live:
  link: r1:eth3
  filter: proto 89
  match: Hello
  label: "OSPF Hello"
  color: "#1c7ed6"
simulate:
  - caption: "site.yml writes each router's file and reloads FRR. Each router starts sending OSPF Hellos on its addressed links."
    send:
      - {from: r1, to: r2, label: "Hello", color: "#1c7ed6"}
      - {from: r1, to: r3, label: "Hello", color: "#1c7ed6"}
  - caption: "Neighbors exchange their link-state databases and reach Full. r3's database includes the default route it originates."
    send:
      - {from: r3, to: r1, label: "LS Update: 0.0.0.0/0", color: "#2b8a3e"}
      - {from: r1, to: r2, label: "LS Update", color: "#2b8a3e"}
```

**Predict.** r2 and r3 are cabled on eth3, both ends in NetBox. Will they become OSPF neighbors over it?

**Task 3.** Write `site.yml` and run it:

```bash on:ctl
cat > site.yml <<'YAML'
- name: Configure the core routers
  hosts: device_roles_core_router
  gather_facts: false
  tasks:
    - name: Put the rendered configuration on the router
      ansible.builtin.template: {src: templates/core.j2, dest: /etc/frr/intended/frr.conf, mode: "0640"}
      register: conf
    - name: Make FRR's running configuration match the file
      ansible.builtin.command: /usr/lib/frr/frr-reload.py --reload /etc/frr/intended/frr.conf
      when: conf.changed

- name: Configure the edge routers
  hosts: device_roles_edge_router
  gather_facts: false
  tasks:
    - name: Put the rendered configuration on the router
      ansible.builtin.template: {src: templates/edge.j2, dest: /etc/frr/intended/frr.conf, mode: "0640"}
      register: conf
    - name: Make FRR's running configuration match the file
      ansible.builtin.command: /usr/lib/frr/frr-reload.py --reload /etc/frr/intended/frr.conf
      when: conf.changed
YAML
ansible-playbook -i netbox.yml site.yml
```

### What happened

```text
PLAY RECAP *********************************************************************
r1                         : ok=2    changed=2    unreachable=0    failed=0    skipped=0    rescued=0    ignored=0
r2                         : ok=2    changed=2    unreachable=0    failed=0    skipped=0    rescued=0    ignored=0
r3                         : ok=2    changed=2    unreachable=0    failed=0    skipped=0    rescued=0    ignored=0
```

On `r1`:

```console on:r1
show ip ospf neighbor
show ip route 0.0.0.0/0
```

r1 has two neighbors, r2 (10.255.0.2) and r3 (10.255.0.3), both `Full`. Its default route is `O>* 0.0.0.0/0 [110/1] via 10.0.0.3, eth3`: learned through OSPF from r3, because NetBox says r3 is an edge router. The Predict: r2 and r3 are not neighbors over eth3; it has no addresses in NetBox, so the template gave it none and no OSPF. Run `site.yml` again: every task reports `ok` and the reloads are skipped.

Look at r1's routes once more: there are also two loopback addresses nobody designed, `10.255.1.53/32` on r1 and `10.255.0.99/32` behind r3. They were on the routers before today, and OSPF now carries them network-wide. NetBox doesn't know them; `sot-nb-reconcile` finds out why.

```quiz
question: "Someone types an extra ip address line on r2 by hand in vtysh. What happens at the next site.yml run?"
choices:
  - text: "Nothing: the rendered file didn't change, so the template reports ok and frr-reload is skipped"
    correct: true
    why: "when: conf.changed only notices changes in NetBox's data. A hand change on the router stays until something compares the router with NetBox."
  - text: "frr-reload removes it, because FRR must match the file"
    why: "frr-reload only runs when the file changed, and it didn't."
  - text: "The template task fails"
    why: "The task compares its rendered file with the file on disk, not with FRR's running configuration."
```

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check sot-nb-inventory
```

## Security lens

- The inventory only reads NetBox. Give it its own read-only token, one without write enabled: a leaked inventory token then can't change the design.
- NetBox now decides what runs on the routers. Who may change a device's role, or an address, in NetBox, may change the network at the next run: NetBox's permissions are now part of the network's change control.
- `netops` logs in with a key, not a password, and FRR's `frrvty` group is all it needs to reload FRR. It has no other rights on the routers.

## Further consideration

1. `query_filters` left planned devices out. What else could NetBox's status or tags decide about which routers a run may touch, for example a router under maintenance?
2. site.yml skips the reload when the file didn't change, which leaves hand changes on the router in place (the last quiz). Would you rather always reload, or compare the router with NetBox separately? What does each choice cost?

## Reference

- [netbox.netbox.nb_inventory](https://docs.ansible.com/projects/ansible/latest/collections/netbox/netbox/nb_inventory_inventory.html) (collection 3.24.0): `api_endpoint`, `NETBOX_TOKEN`, `group_by` choices, `query_filters`, `has_primary_ip`, `interfaces`, the file name ending (Concepts, Part 1)
- [Ansible configuration settings: TRANSFORM_INVALID_GROUP_CHARS](https://docs.ansible.com/projects/ansible/latest/reference_appendices/config.html#transform-invalid-group-chars): `force_valid_group_names` (Concepts, Part 1)
- [Ansible: How to build your inventory](https://docs.ansible.com/projects/ansible/latest/inventory_guide/intro_inventory.html) and [Working with dynamic inventory](https://docs.ansible.com/projects/ansible/latest/inventory_guide/intro_dynamic_inventory.html) (Concepts)
- [Ansible: Controlling where tasks run, delegate_to](https://docs.ansible.com/projects/ansible/latest/playbook_guide/playbooks_delegation.html) (Part 2)
- [Jinja: Template Inheritance](https://jinja.palletsprojects.com/en/stable/templates/#template-inheritance) and [List of Builtin Filters](https://jinja.palletsprojects.com/en/stable/templates/#list-of-builtin-filters): `extends`, `block`, `rejectattr`, `selectattr`, `sort` (Concepts, Part 2)
- [FRR documentation: OSPFv2](https://docs.frrouting.org/en/latest/ospfd.html): `ip ospf area`, `ip ospf network point-to-point`, `ip ospf passive`, `ospf router-id`, `default-information originate always` (Concepts, Parts 2 and 3)
- [FRR documentation: frr-reload.py](https://docs.frrouting.org/en/latest/frr-reload.html) (Part 3)
- [NetBox documentation: Devices](https://netboxlabs.com/docs/netbox/models/dcim/device/): role, status, primary IP (Concepts)
