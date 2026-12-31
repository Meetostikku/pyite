# PYITE lab format

A lab is one directory in the course tree under `labs/` (or in a pack under `packs/`; see
[packs/README.md](../packs/README.md)):

```
labs/internet-edge/        module, with module.yaml (title, uid, track: inet, labs: [...])
  multihoming-te/             lab; id inet-multihoming-te (track + folder name)
  ├── lab.yaml                # metadata (title, uid), checks, tests  (required)
  ├── inet-multihoming-te.clab.yml                    # the topology: a containerlab file (required)
  ├── inet-multihoming-te.clab.yml.annotations.json   # node positions, canvas buttons
  ├── inet-multihoming-te.clab.md                     # the workbook as a VS Code lab guide (generated)
  ├── README.md               # the workbook the learner follows     (required)
  ├── configs/                # starting config per node             (optional)
  │   ├── r1.cli              #   SR Linux: `set /` CLI commands
  │   ├── r2.conf             #   FRR: frr.conf
  │   └── h1.sh               #   host: shell script run at boot
  └── solution/               # reference answer, applied on top of the running config by `labctl solve`
      └── task1/r1.cli
```

**Order comes from lists**: `labs/areas.yaml` lists
each area's `modules:`, a module's `module.yaml` lists its `labs:` (a series is listed like a lab), and a
series' `series.yaml` lists its `steps:` (and may set `next: redeploy`, so Next lab starts each step
from the reference state instead of on the learner's work). Entries are folder names. Adding a lab is a folder and one list
line (`labctl new <module>/<slug>` writes both; `labctl new <module>/<series>/<slug>` adds a step to a series, and with `--series` makes a new series with that first step); `labctl validate` fails a folder that isn't listed, an
entry with no folder, and a folder still named `NN-<slug>` (run `scripts/dev/migrate-uids.py --apply`).

**Every lab, series and module has a `uid:`**, a generated id (a ULID) written once and never edited.
Progress, check-in results and imports are kept under it, so a lab can be renamed: rename the folder and
its list line, and keep the old name in `aliases:`. The readable id still comes from the path (track plus
folder name) and is what `labctl`, links and container names use. A module's old key (`06-ospf`) stays
in its `aliases:`, so check-ins, links and `test-labs.sh` arguments that use it still work.

**Moving a lesson keeps its id.** `labctl move <lab or series> <module>` moves the folder and everything
that names it (module lists, check-in questions, the CURRICULUM row, `labs/…` paths, the lab guides).
When the new module's track would give another id, it writes `id: <old id>` in lab.yaml (a series: in
series.yaml), and nothing else that names the lesson has to change. `--rename` takes the new id instead
and puts every old id in `aliases:`. `--dry-run` prints the impact table and changes nothing.
`labctl move <module> <area>` moves a module to another area. An `id:` is allowed only on a lesson or
series in a listed module, never on a step; an FRR version's ends with `-frr`
(decided 2026-12-23).

**`lab_sequence:`** in module.yaml says how the list is meant: `yes` (the default) means the labs are done
in that order, and the drawer and the VS Code tree number them with a "Do these in order" note; `no`
means the list is only a suggested order ("Any order"), as for the big labs, where each lab stands on its
own. A series is always done in order: each step starts with the steps before it solved.

An FRR version of a module that uses SR Linux (MACHINE_SIZES decision 6) is its own module next to the
original, e.g. `labs/ospf-frr/` with `track: ospf` and `id_suffix: frr` in its module.yaml: every id
in it is the original id plus `-frr` (`ospf-adjacencies-hellos-frr`). The FRR version is listed in the
original's module, and the learner's lab-versions mode (Mixed or FRR only, MACHINE_SIZES decision 7)
picks which of the two shows; they share progress.

**One workbook for both versions.** An FRR version has its own `lab.yaml`, configs, solution and `.clab.yml`,
but no README of its own: its workbook is the original's `README.md`, where text only one version shows sits
in a version block (`labctl/pyite/vblocks.py`):

```markdown
Shared text.

<!-- only: srl -->
`r1` and `r3` run Nokia SR Linux; `r2` and `r4` run FRR.
<!-- /only -->
<!-- only: frr -->
All four routers run FRR.
<!-- /only -->
```

`srl` is the original version (which may mix FRR nodes), `frr` the FRR version. Each marker sits alone on its
line, blocks don't nest, and a block never starts or ends inside a fenced block (copy a card that differs
whole into each block). The markers are HTML comments, so Markdown viewers show nothing; labctl renders each
version's workbook (`Lab.workbook()`) for the UI, the lab guide, search and every lint, and `labctl validate`
points a message about an FRR version at the line of the original's README. Write shared text once; the
blocks left are the two versions' differences.

**A lite browser copy.** A lab too big to run in the browser as written can have a lite copy beside its
topology (user, 2026-12-29; `labctl/pyite/lite.py`). The full lab stays the source of truth:

- `<name>.browser.yml` sits next to `<name>.clab.yml`, in containerlab format, with
  `pyite: {lite_of: <name>.clab.yml, parent_sha: <sha256>}` at the top. It isn't named `*.clab.yml`, so labctl
  and the containerlab tools never take it for the lab's topology.
- Its nodes are some of the parent's, with the same names, kinds and addresses. It slims down by dropping
  nodes, rate-limiting traffic, carrying fewer routes and using lighter tools, never by teaching less.
- The README stays one file: what only the browser copy says sits in `<!-- only: browser -->` blocks, what only
  the full lab says in `<!-- only: vm -->`. Same rules as the version blocks above. A browser block is allowed
  only in a lab with a lite copy.
- The checks stay one list. A check that only makes sense on the full lab gets `vm-only: <reason>`, and the
  browser copy skips it.
- When the parent changes, `labctl validate` warns until someone has looked at the lite copy and run
  `scripts/dev/lite-sha.py <name>.browser.yml`, which records the parent's new hash.
- The browser build calls `lite.use("browser")` before it loads labs. A lab with a lite copy then loads its
  lite topology, renders its browser blocks and drops its vm-only checks. Everything else (labctl, the UI, the
  lab tests) loads the full lab.

How to write the README as a workbook (structure, code blocks, `show` animations and step cards, checks,
addressing conventions, and the protocol for AI-generated labs) is specified in
[WORKBOOK_ICD.md](WORKBOOK_ICD.md); `labctl validate` lints the README against it. It warns about
acronyms missing from `labctl/ui/glossary.yaml`, and fails a workbook that uses an acronym before
spelling it out (ICD §1.2).

**The topology is a containerlab file**:
`<lab-id>.clab.yml` next to lab.yaml (a series: `<series-id>.clab.yml` next to series.yaml). Any
containerlab tool deploys it as it is: labctl, the containerlab VS Code extension, or `containerlab
deploy -t`. Don't write it by hand: describe the nodes and links, then let labctl write the file
(see [The topology](#the-topology-idclabyml) below). `labctl validate` fails a course lab whose file
isn't what labctl writes, or that still has a `topology:` in lab.yaml.

Scaffold one with `labctl new internet-edge/ixp-route-servers --kind srl --routers 3` (a course
lab: the folder, and its line at the end of the module's `labs:` list), or `labctl new my-lab` for your own lab in `packs/my/`. Lint everything with `labctl validate`.
Or have an LLM write it: `labctl prompt "a lab on BGP communities with three ISPs"` (add `--gemini`
to send it to the Gemini CLI).

## lab.yaml

```yaml
# no module: or order: here: they come from the folders; id: only when labctl move kept it
title: eBGP fundamentals on SR Linux
aliases: [bgp-01-ebgp-fundamentals]   # optional: earlier ids, so old links and saved progress still work
level: foundation                # foundation | intermediate | advanced | expert
duration: 45                     # minutes
tags: [bgp, ebgp, policy]
summary: One line for the lab list.
objectives:
  - Bring up an eBGP session between two autonomous systems
  - Explain why SR Linux drops eBGP routes without a policy

checks:
  - name: eBGP session to r2 is established
    node: r1
    cmd: show network-instance default protocols bgp neighbor 10.0.12.1 | as json
    jq: '.["network-instance"][0]["protocols"]["bgp"]["neighbor"][0]["session-state"]'
    equals: established
    hint: Check the peer-as and that the peer group is enabled.
```

The top-level keys a lab.yaml may set: `title`, `uid`, `aliases`, `level`, `duration`, `tags`, `summary`,
`objectives`, `type`, `checks`, `tests`, `troubleshooting`, `requires`, `variant_of`, `views`, `node_views`, `layers`, `web`,
`names`, `ipam`, `daemons`, `flows`, `groups`, `video`, `builder`; `id` only when `labctl move` kept it, and `topology`
only in the old inline form. `labctl validate` fails on any other key (`core.LAB_KEYS`), since labctl would
ignore it: a typo such as `summery:` or `prereqs:` (the key is `requires:`) does nothing.

## The topology (`<id>.clab.yml`)

A containerlab topology, written by labctl. Each PYITE kind is a containerlab group, and each node
says which group it is in, its start file and its labels:

```yaml
# eBGP fundamentals on SR Linux: containerlab topology. PYITE reads it too; lab.yaml holds the rest.
name: bgp-ebgp-fundamentals
prefix: nf
topology:
  groups:
    srl:  {kind: nokia_srlinux, image: ghcr.io/nokia/srlinux:25.10.1, type: ixr-d2l, labels: {nf-kind: srl}}
    host: {kind: linux, image: pyite/host:latest, labels: {nf-kind: host}, exec: [nf-links, ...]}
  nodes:
    r1:
      group: srl
      labels: {graph-level: 1, pyite-label: AS65001}
      startup-config: configs/r1.cli
    h1:
      group: host
      labels: {graph-level: 1}
      binds: [configs/h1.sh:/pyite-init.sh:ro]
      exec: [bash /pyite-init.sh]
  links:
    - endpoints: [r1:e1-1, r2:e1-1]
    - endpoints: [r1:e1-2, h1:eth1]
```

Node positions are in `<id>.clab.yml.annotations.json`, where the containerlab extension keeps them
(drag a node in its TopoViewer and the new position is saved there).

**Changing a topology.** Edit the file (add a node or a link, as you would any containerlab file,
in the extension's TopoViewer or by hand), keeping PYITE's conventions below, then run
`labctl clab <lab> --write`: it writes the file again from what labctl read, with the derived parts
up to date (the FRR daemons each node runs, the kind defaults), and the lab guide with it. Run it too
after changing a config or the workbook, since the daemons come from them. `labctl clab <lab>` prints
what it would write; `labctl clab <lab> --check` says what differs. A lab.yaml with a `topology:`
(your own lab from before 0.2.0) moves to a file with `labctl clab <lab> --migrate`.

### Node fields

What labctl reads from each node (and writes back). The table names the PYITE field; the second
column is where it lives in the .clab.yml.

| field | in the .clab.yml | meaning |
|-------|------------------|---------|
| `kind`    | `group: <kind>` (the group's `labels: {nf-kind: <kind>}`) | a key from `images.yaml` (`srl`, `frr`, `host`, or one you add) |
| `config`  | FRR: bind `configs/<f>:/etc/pyite/start.conf:ro`; host: bind `configs/<f>:/pyite-init.sh:ro` and `exec: bash /pyite-init.sh` (on the systemd images `pyite/linux*`: `exec: pyite-init`, the image's wrapper, which first leaves the container's top cgroup for `init.scope` and waits for systemd; Gitea #852); SR Linux: `startup-config: configs/<f>` | file in `configs/` used as the starting config. FRR copies it into place once per container, so a "write memory" never changes the lab (#41) |
| `label`   | `labels: {pyite-label: ...}` | second line shown under the node name in the UI |
| `level`   | `labels: {graph-level: N}` | the node's level in big labs' layered view (1 = always shown) |
| `pos`     | the annotations file | `[x, y]` position in the UI graph. Give every node a position or none (auto layout) |
| `init`    | bind `configs/<f>:/pyite-init.sh:ro` and `exec: sh /pyite-init.sh` | non-host nodes only: a shell script in `configs/` run once the node is up, after any `exec:` lines (Linux services on an FRR node: sshd, snmpd, chrony; `labs/ip-services-frr/device-management`). `exec:` lines run without a shell, so pipes and heredocs belong here |
| `role`    | `labels: {nf-role: tester}` and a bind of `security/defense-tests` | `tester` on a `host` node: red in the topology, the defense tests at `/opt/defense-tests` (WORKBOOK_ICD §8.10) |
| `mgmt_default` | group `host-mgmt` (`labels: {pyite-mgmt: default}`) | the node keeps its management default route (Kubernetes nodes pulling images) |
| `daemons` | `labels: {pyite-daemons: ...}` | FRR nodes only: daemons to run besides the ones labctl finds (a list, such as `[bfdd]`), or `all` (see below) |
| `radios`  | `labels: {pyite-radios: wlan0 mon0}` | host nodes only: the node's simulated Wi-Fi radios, one interface name each (see Radios below) |
| `radio_init` | bind `configs/<f>:/pyite-radios.sh:ro` | host nodes with radios: a script in `configs/` labctl runs once the node's radios are in (see Radios below) |
| `image`, `env`, `exec`, `sysctls`, `memory`, `cpu`, `startup-delay` | the same containerlab fields | passed straight to containerlab |

Interface names: SR Linux uses `e1-1`, `e1-2`, ...; FRR and hosts use `eth1`, `eth2`, ... (`eth0` is management).

| field     | meaning |
|-----------|---------|
| `kind`    | a key from `images.yaml` (`srl`, `frr`, `host`, or one you add) |
| `config`  | file in `configs/` used as the starting config |
| `label`   | second line shown under the node name in the UI |
| `pos`     | `[x, y]` position in the UI graph. Give every node a position or none (auto layout) |
| `init`    | non-host nodes only: a shell script in `configs/` run once the node is up, after any `exec:` lines (Linux services on an FRR node: sshd, snmpd, chrony; `labs/ip-services-frr/device-management`). `exec:` lines run without a shell, so pipes and heredocs belong here |
| `role`    | `tester` on a `host` node: red in the topology, the defense tests at `/opt/defense-tests` (WORKBOOK_ICD §8.10) |
| `daemons` | FRR nodes only: daemons to run besides the ones labctl finds (a list, such as `[bfdd]`), or `all` (see below) |
| others    | `image`, `env`, `binds`, `exec`, `ports`, `cmd`, `sysctls`, `memory`, `cpu`, ... are passed straight to containerlab |

Interface names: SR Linux uses `e1-1`, `e1-2`, ...; FRR and hosts use `eth1`, `eth2`, ... (`eth0` is management).

**Which FRR daemons run (#61).** Every FRR daemon wakes on its own timers, and in a 70-router lab
that idle cost adds up. So an FRR node in a lab under `labs/` runs only the daemons its lab uses:
zebra, mgmtd, staticd and watchfrr always, plus each protocol daemon that something aimed at that
node mentions in lower case: its startup config and `init` script, its file in every solution step
(a series counts all its labs, since they share containers), its `exec:` lines, the checks and tests
that run on it, and the workbook's `on:<node>` blocks. A command in a README's prose (`show ip pim
neighbor`) turns its daemon on for every node; prose written in capitals ("BFD", "OSPF") counts for
nothing. The patterns are `FRR_DAEMONS` in `labctl/pyite/core.py`; the result is each FRR node's
`env: PYITE_FRR_DAEMONS` in the .clab.yml, which the image's `pyite-start.sh` turns into
/etc/frr/daemons (so a changed workbook means `labctl clab <lab> --write`). When a lab needs a daemon its files don't show (a free exploration
task), say so: `daemons: [bfdd]` at the top of lab.yaml (or series.yaml) adds it on every FRR node,
on one node (`pyite-daemons` label) it adds it there, and `daemons: all` runs every daemon. Labs outside `labs/` (packs and
your own labs) run every daemon unless they say `daemons: auto`.

### Node names (`names:`)

Every FRR and host node resolves the lab's node names to their **lab** addresses, taken from the
lab's `ipam:` plan when labctl writes the .clab.yml (Gitea #865). Without this, containerlab maps
each node name to its management address and Docker's DNS answers node names of every running lab,
so `ssh srv1` would leave through eth0 and skip the lab's own links, firewalls and faults.

- A node's name goes to its loopback (an `ipam:` host on `lo`, `loN` or `systemN`, or in a
  `use: loopback` prefix), else to its first address in the plan. `name: true` on an `ipam:` host
  entry picks that address instead (a host whose first address is an in-lab management port). An
  address two nodes share (anycast, a VRRP address) names neither of them.
- Every address also answers to `<node>-<iface>`: `r1-eth2`, `r1-lo`, `h1-eth1-100` (dots and slashes
  become dashes). IPv6 addresses get the same names as IPv4 ones.
- A node missing from `ipam:` gets no name (on itself, its own name stays on 127.0.1.1).
- Docker's DNS server (`nameserver 127.0.0.11`) is removed from `/etc/resolv.conf`, so a name the lab
  doesn't define fails instead of reaching another lab's node.
- SR Linux nodes are left as they are, and so are `mgmt_default` nodes (k3s needs Docker's DNS to
  pull images). Both still have names on the other nodes.

In the .clab.yml the names are one `env:` entry under `topology.defaults`, `PYITE_NAMES`, one
`address name...` line each, and a command in each Linux group's `exec:` writes them into the node's
`/etc/hosts`. Group commands run before the node's own, so a lab's init script already sees the names.
When a node restarts, Docker writes its own `/etc/hosts` back; `labctl agent` writes the names again
(only into a file Docker wrote, never one the lab or the learner edited).

A lab that teaches name resolution (its own DNS server, or `/etc/hosts`, `resolv.conf` and
`nsswitch.conf` as the subject) turns this off and writes what it teaches in its configs:

```yaml
names: off          # lab.yaml, or series.yaml for a series (its labs share one topology)
```

### Radios (`radios:`, simulated Wi-Fi)

Wireless labs get simulated 802.11 radios from the kernel's `mac80211_hwsim` (ADR-0018): real frames from the
real Linux wireless stack (hostapd, wpa_supplicant, monitor mode, injection), but no RF: every radio of the lab
hears every other on its channel at the same signal (about −30 dBm), with no distance. They are not containerlab
links: a host node lists its radios in its `pyite-radios` label, one interface name each.

```yaml
    ap1:
      group: host
      labels: {graph-level: 1, pyite-radios: wlan0}
      binds: [configs/ap1-radios.sh:/pyite-radios.sh:ro]   # radio_init: ap1-radios.sh
    sensor:
      group: host
      labels: {graph-level: 1, pyite-radios: mon0}
```

- **Names.** `wlanN` is a station interface, created down; hostapd turns it into an access point
  (`interface=wlan0`, `driver=nl80211`), wpa_supplicant uses it as a client. `monN` is a monitor interface
  (other-BSS and control frames), up, on channel 6 (2437 MHz): `tcpdump -i mon0` sees the lab's air at once. At
  most 8 radios on a node. In a lab.yaml-shaped topology the field is `radios: [wlan0, mon0]` (or a count).
- **When.** After the deploy, labctl makes all of the lab's radios together, so they hear each other and no other
  lab's, even on the same channel and SSID, then moves each into its node. The node's own start script
  (`/pyite-init.sh`) runs during the deploy, before the radios exist, so whatever needs a radio (hostapd -B,
  wpa_supplicant -B) goes in `radio_init:`, a script in `configs/` that labctl runs in the node once its radios are
  in (60 s at most, output in `/var/log/pyite-radios.log`). Start daemons in the background there.
- **Addresses.** `02:<3 bytes from the lab's containerlab name>:<node number>:<radio number>`: the same at each
  start of this lab, different for another copy (another prefix). Checks read a BSSID
  (`cat /sys/class/net/wlan0/address`), they never hard-code it.
- **Capture.** `labctl capture <lab> sensor:mon0` (radiotap + 802.11 headers); the web UI lists a node's radios in
  its right-click capture menu; a live show card may watch one: `live: {link: sensor:mon0, filter: ...}` (packets
  in the card, no moving dot: the air is not a drawn link). Capture the air from a monitor radio in its own node,
  not from the access point's own interface.
- **Stop.** The radios go with their nodes; labctl's stop says so if one is left. A node restarted on its own
  loses its radios: restart the lab.
- **Kernel.** labctl loads `mac80211_hwsim` with `radios=0` when a lab with radios starts (the module is in
  Ubuntu's `linux-modules-extra`, like MPLS and VRF). `scripts/install.sh` installs `/etc/modprobe.d/pyite.conf`
  so that no load ever creates radios in the VM's own namespace.
- **Time limits.** Put `timeout N` on every `wpa_cli`, `iw ... scan`, tcpdump and aircrack-ng in checks and
  scripts; nothing may wait for input.

### Web pages (`web:`)

Pages served by lab nodes (Grafana, Prometheus, a load balancer's stats page, a learner's own web
server) open in a new browser tab, from the node window's **Web pages** row and from workbook links
(WORKBOOK_ICD §5.5). A lab declares each page; nothing undeclared is reachable:

```yaml
web:                                   # in lab.yaml, or in series.yaml for every lab of a series
  - {node: monitor, port: 3000, label: Grafana}
  - {node: monitor, port: 9090, label: Prometheus, path: /targets}   # path: where the button opens (default /)
```

| field   | meaning |
|---------|---------|
| `node`  | a node of the topology |
| `port`  | the TCP port the service listens on inside the node, 1–65535 |
| `label` | the button's name |
| `path`  | optional: the page the button opens, starting with `/` (default `/`) |
| `service` | optional: a Kubernetes Service, `namespace/name`, that serves the page (below) |
| `tls`   | optional: the page speaks HTTPS with a certificate from the lab's own CA (below) |

`labctl ui` serves each page through its own proxy on port 8081 (`labctl/pyite/webproxy.py`), at
`http://<lab>--<node>--<port>.localhost:8081/` (for a series, `<lab>` is the series id). Every
page gets its own origin, so a lab page can't call the PYITE UI's API, and pages don't share cookies
or storage. The proxy connects inside the node's network namespace to `127.0.0.1:<port>` (else
`[::1]:<port>`), so a service bound to the node's loopback needs no change; a service bound only to
another address isn't reachable. Pages are served only while the lab runs. HTTP/1.1 streams and
WebSockets (Grafana Live) pass through; apps run at `/`, with no path rewriting. `labctl validate`
checks the node, the port, the label, the path and that the host name is usable (lowercase letters,
digits and single dashes in lab and node names).

**A Kubernetes Service (`service:`).** Pages that run in pods behind a Service (Hubble UI, Calico
Whisker) aren't on the node's loopback. Name the Service and the port it serves, and `node:` the k3s
node that can reach it (the one with `kubectl`, usually `cp`):

```yaml
web:
  - {node: cp, service: kube-system/hubble-ui, port: 80, label: Hubble UI}
  - {node: cp, service: calico-system/whisker, port: 8081, label: Whisker}
```

labctl keeps `kubectl port-forward --address 127.0.0.1 -n <namespace> svc/<name> <loopback>:<port>`
running inside the node, on a loopback port of its own (42000–43999, from a hash of the Service and
port), and starts it again whenever it exits (a pod restarted, the Service isn't there yet). It starts
when the lab starts and when the page is opened, and it lives in the node, so it stops with the lab;
lab scripts carry no port-forward loop. The page is named after the Service,
`http://<lab>--hubble-ui--80.localhost:8081/`, and a workbook links it the same way,
`[Open Hubble UI](web:hubble-ui:80)`. The node window lists it under the node. If the forward isn't up,
the page says what `kubectl` said. `labctl validate` checks the name and that no two Services of a node
get the same loopback port.

**HTTPS pages (`tls:`).** A page that speaks only HTTPS (the OpenSearch security plugin, a step-ca
certificate on an SD-WAN controller) declares the lab CA that signs its certificate:

```yaml
web:
  - {node: search, port: 9200, label: OpenSearch, tls: {ca: /etc/lab-ca/ca.crt}}
  - {node: pomerium, port: 443, label: App, tls: {ca: /etc/step/certs/root_ca.crt, ca_node: ctl, server_name: app.lab}}
```

| `tls` field   | meaning |
|---------------|---------|
| `ca`          | the lab CA's certificate (PEM), a file inside a node; made at lab start, read when the page is opened |
| `ca_node`     | optional: the node that holds `ca` (default the page's node) |
| `server_name` | optional: the name the certificate must carry (default the node's name; for a Service page `<name>.<namespace>.svc`) |

The proxy speaks TLS 1.2 or later to the page and trusts that CA only, never the system's list, with
the name checked. There is no switch that turns checking off: a certificate the lab CA didn't sign, or
one for another name, is a 502 that says so, which is what the lab should fix. The browser still opens
the page at its own `http://…localhost:8081` origin; only the hop inside the VM is HTTPS. The check is
Python's strict one (`VERIFY_X509_STRICT`, Python 3.13 and later), so the lab CA must make proper
certificates, as step-ca does: the CA with `basicConstraints=critical,CA:TRUE` and `keyUsage`, the page's
certificate with the name in `subjectAltName` and an `authorityKeyIdentifier`. `service:`
and `tls:` work together.

**The same address on every OS.** `*.localhost` always means the browser's own computer, so on
Windows `vm/up.ps1` installs `vm/localhost.ps1`: a small relay that listens on this computer's loopback
address only (127.0.0.1 and [::1], ports 8080 and 8081), runs as the user from sign-in, needs no
administrator rights, and carries both ports to the VM. The UI is then at `http://localhost:8080` and
each page at `http://<lab>--<node>--<port>.localhost:8081/`, the same address as on macOS and Linux,
so an OpenID Connect issuer such as `http://<lab>--idp--8080.localhost:8081/realms/harbor` is fixed.

**A page's origin, for the lab (Gitea #1565).** When labctl starts a lab it gives `containerlab deploy`
one variable per declared page, `PYITE_WEB_ORIGIN_<NODE>_<PORT>`: the node (or the Service's name for a
Service page) in upper case, every other character an underscore, then the port. `idp` port 8080 is
`PYITE_WEB_ORIGIN_IDP_8080`, and its value is the page's origin, `http://<topology>--idp--8080.localhost:8081`,
on every OS. Use it in the `.clab.yml` with the same origin as its default, so a lab started without
labctl (the VS Code extension, `containerlab deploy`) gets the same value:

```yaml
    idp:
      env:
        KC_HOSTNAME: ${PYITE_WEB_ORIGIN_IDP_8080:=http://sso-web--idp--8080.localhost:8081}
```

containerlab fills in `${…}` only in the topology file; a node's own config file gets the value from that
environment variable. A page whose variable the `.clab.yml` uses gets no page port: the UI always opens it
at that origin, even when the UI was opened by the VM's name, so on Windows such a lab needs the localhost
relay (the default; not `-NoLocalhost`).

**Opened by the VM's own name (the fallback).** When the UI is opened at `pyite.mshome.net:8080`
(no relay, `up.ps1 -NoLocalhost`, or a second VM), that name has no wildcard subdomains. With
`PYITE_UI_HOSTS` set (vm/up.ps1 sets it), `labctl ui` also listens on **page ports** 8101–8999
(`PYITE_WEB_PAGE_PORTS=8101-8999`, or `off`), and each page of a running lab gets one:
`http://pyite.mshome.net:8101/`. The UI uses that form whenever it was opened by a name other than
localhost. A page port answers only to the `PYITE_UI_HOSTS` names (and localhost, for tunnels) and only
for the page it was given; the guard is otherwise the same. Ports are separate origins, so scripts and
storage stay apart, but browsers share cookies across the ports of one name: lab pages on page ports
can see each other's cookies that aren't HttpOnly. PYITE itself uses no cookies. A page keeps its page
port: labctl works it out from the page's name and records it in `.run/web/page-ports.json`, so it stays
the same after the UI or the VM restarts, and a reinstalled VM gives the same port again unless another
page took it first (two pages that want one port: the second gets the next free one, recorded too).
labctl listens only on the page ports it has given out. Sign-in labs still use the localhost address
(their variable, above), which never depends on what else ran.

### The map's layers (`layers:`)

The topology's **Layers ▾** menu starts with what the learner chose last. A lab that teaches one thing can
open with the layers that show it instead; **↺ Lab defaults** in the menu puts them back, and the learner's
own changes in that lab are kept for it:

```yaml
layers: {areas: true}                 # an OSPF multi-area lab: each port's area by its name
layers: {peering: [ospf], ips: true}  # only OSPF chips (the other peering protocols start off), and addresses
```

Keys: `links` (`flows`, `load`, `vlans` or `off`), `peering` (the protocols left on; the Layers menu's
names in lower case: `ospf`, `ospf6`, `bgp`, `isis`, `ldp`, `msdp`, `pim`, `bfd`, `lacp`, `igmp`, `mld`, `lldp`,
`rpki`, `bmp`, `stp`, `vrrp`, `ptp`, `ntp`), and `cp`, `ifnames`, `ips`, `areas` (true or false). A key the
lab leaves out keeps PYITE's default. `labctl validate` checks them.

### Node window views (`node_views:`)

Clicking a router opens its node window. Its view buttons (images.yaml `kinds.<kind>.views`) are in one row:

```
[CLI] [Shell] [Flows] | <focus views> | Interfaces  Routes  LLDP  Config  ▾more
```

- **Focus views** come first: the protocols the lab teaches, then the protocols this node's own startup config and
  solution files configure. labctl picks the protocols the lab teaches from its module's track: OSPF for `ospf`,
  IS-IS for `isis`, BGP for `bgp`, `dc` and `inet`, MPLS, LDP and BGP for `mpls`, MPLS for `srmpls`, PIM and MSDP
  for `mcast`. A lab in another track gets them from words in its id (`ospf`, `isis`, `bgp`, `ldp`, `pim`, `bfd`, …).
  A protocol view is shown here only on a node whose files configure that protocol (a CE router in an MPLS lab gets
  BGP but not LDP). A node with no files of its own gets every focus view.
- **Interfaces, Routes, LLDP and Config** always follow, in every lab.
- **▾more** holds the kind's other views (Kernel, or IS-IS in a lab without IS-IS), so nothing is lost.

Hosts and other kinds without a Routes view keep their own list, in its order, with any focus view of theirs first.

A lab that teaches something else sets the focus views itself with `node_views:`, most important first:

```yaml
node_views: [BFD, OSPF]
```

Each name must be a view some kind has in images.yaml (`labctl validate` checks it). On FRR the views are Config,
LLDP, Interfaces, Routes, OSPF, OSPFv3, BGP, IS-IS, MPLS, LDP, PIM, MSDP, BFD and Kernel; on SR Linux, Config, LLDP,
Interfaces, Routes, OSPF, BGP, IS-IS and ARP/ND. A node whose kind has no view of that name skips it. `node_views:`
is separate from `views:`, which sets the viewer's tabs (timelines, runs).

### Check fields

Every check runs one command on one node and tests the output.

| field          | meaning |
|----------------|---------|
| `name`         | what is being verified, phrased as the expected state |
| `node`         | node to run on |
| `cmd`          | the command; runs in the node CLI (`sr_cli` / `vtysh`) |
| `via: sh`      | run `cmd` in a Linux shell instead (ping, ip, lldpcli, ...) |
| `contains`     | pass if the output contains this text |
| `not_contains` | pass if it does not |
| `regex`        | pass if this multiline regex matches |
| `jq` + `equals`| run the jq expression on the output (JSON) and compare to `equals` (default `true`) |
| `hint`         | shown when the check fails |
| `baseline`     | `true`: meant to pass from the start (a fact the learner observes); a name starting `Baseline:` means the same |
| `defense_test` | the name of a test with `defense_test: true`: run it first, then this check (security labs, WORKBOOK_ICD §8.10; the old name `attack:` still loads) |
| `pause`        | seconds to wait after the attack before the check runs (default 2, at most 30) |
| `wait`         | seconds to keep retrying this check while it fails (at most 90), every time it runs: in the web UI, `labctl check` and the test scripts |

Tests combine: a check passes only when all the tests on it pass. `labctl check <lab> --wait 60` retries
failing checks while protocols converge.

`wait` is for a check whose end state is slow to arrive by design, so a learner who checks straight
after configuring still gets a pass. FRR IS-IS is the example: a router rebuilds its LSP at most once per
`lsp-gen-interval` (30 s by default), so routes through a new adjacency appear about 30 s after the
configuration. Its route checks carry `wait: 45`. The check is tried again every 3 seconds; one that
passes stops at once, so `wait` only costs time when the answer is still wrong. While any failing
check still has wait left, every failing check of the lab is read again, so a quicker one (an
adjacency a few seconds behind) passes too; once none has wait left, the failures stand.

### Solutions

`solution/<node>.<ext>` is applied to a running node by `labctl solve <lab>` (or the UI button):

* SR Linux: piped to `sr_cli -ec` (candidate mode, commit at end), so write `set /` / `delete /` lines.
* FRR: applied with `vtysh -f`, so write frr.conf stanzas (use `no ...` lines to remove things).
* host: run as a bash script.
* `<node>.sh` on a router: run as a script in the router's Linux shell (`sh` on FRR, `bash` on SR
  Linux), for what the router CLI can't do: tunnel devices (`ip link add gre1 type gre …`), sysctls
  such as `rp_filter`. A node's `.sh` file runs before its config file in the same task, so the config
  can use what the script creates. Keep it safe to run twice (`ip link add … 2>/dev/null || true`).

**Per-task steps (preferred for new labs).** Instead of one file per node, put each task's delta in
its own folder: `solution/task1/<node>.<ext>`, `solution/task2/<node>.<ext>`, matching the
workbook's **Task 1.**, **Task 2.** `labctl solve <lab>` applies the folders in task order, and
`labctl solve <lab> --task 2` applies one step (the UI's solve endpoint takes `{"task": 2}`). This is
what lets a learner reveal one step at a time, and a future "Play lab" mode run the lab task by
task. Within one task, files are applied in node-name order, so make each step tolerate that (e.g.
a DHCP client that retries). A lab uses flat files or task folders, never both.
`labs/basics/03-dhcp/solution/` is the example.

A good lab fails all its checks after `labctl start` (baseline checks aside) and passes them all after
`labctl solve`. `scripts/test-labs.sh [id | series | module]` verifies exactly that.

**Check the workbook's packet values against a capture.** Numbers a workbook quotes from the wire
(timers, sequence numbers, flags, TLVs, lengths) are best checked on a real capture taken at the point
the workbook describes. `labctl capture <lab> <node:if> --after <task>` applies the solution up to and
including that task (each per-task step in order, or `--after all` for the whole solution), then
captures on the interface and saves a pcap under `.run/<lab>/captures/` (or `-o file.pcap`).
`--during` starts the capture before the steps are applied, so the packets the task itself causes
(the adjacency forming, the first Update) are in it. It stops after `--seconds N` (30 if neither
`--seconds` nor `--count` is given), counted once the steps are applied, and prints how many packets
it saved; none is an error. Read the pcap with `tshark -r` or open it in Wireshark:

```
sudo labctl capture isis-troubleshooting-frr r1:eth1 isis --after 1 --during --seconds 15
tshark -r .run/isis-troubleshooting-frr/captures/r1_eth1_after1_during_*.pcap -V | less
```

### Lab builder and IPAM

Labs made in the lab builder (`builder.html`, or **+ New lab** in the lab list) are ordinary lab
directories with two extra keys:

```yaml
builder: {starter: ebgp}          # blank | addressed | isis | ebgp - what generated configs/
ipam:                             # every prefix the starter allocated, shown in the IPAM panel
  - prefix: 10.0.1.0/31
    use: p2p                      # p2p | lan | loopback
    description: r1 ↔ r2          # edit freely; note: true keeps your text when the lab is re-saved
    hosts: [{ip: 10.0.1.0, node: r1, iface: e1-1}, {ip: 10.0.1.1, node: r2, iface: eth1}]
```

Addressing plan: router-router links get `10.0.<n>.0/31`, router-host links `192.168.<n>.0/24`
(router `.1`, host `.10`), router loopbacks `10.255.0.<n>/32`; eBGP uses AS `65000+n`.
Any lab may carry an `ipam:` list. While a lab runs, the IPAM panel also shows addresses found on
the nodes, flagging ones that are not in the plan (*unplanned*) or planned but missing.

Curriculum labs are never overwritten from the builder: opening one there makes a `-copy`.

### Reading lessons

`type: reading` makes a lab a plain-English lesson with no lab behind it (module `start-here`):

```yaml
type: reading                    # lab (the default) | reading
title: What a network is
level: foundation
duration: 10
summary: Hosts, links, switches and routers, explained without a single command.
objectives:
  - Say what a switch and a router each do
```

It has no `topology`, `checks`, `tests` or `solution/`, and `labctl start` refuses it. The README
rules (diagram, "Check your understanding", "Where you'll see this", 2500 words) are in
[WORKBOOK_ICD.md §2.2](WORKBOOK_ICD.md#22-reading-lessons-plain-english-no-lab).

## Adding a new kind of node

Add an entry to `images.yaml`. For example, to add a GoBGP route server:

```yaml
  gobgp:
    description: GoBGP route server
    clab_kind: linux
    image: jauderho/gobgp:latest
    run: [gobgp, "{cmd}"]
    views:
      Neighbors: neighbor
      RIB: global rib
```

Any containerlab-supported image works (Arista cEOS, Juniper cRPD, Cisco XRd, ...) if you have
the image; PYITE ships only freely available ones.

## Platform gotchas

Things that surprised lab authors; check here before you blame your config.

**Linux sysctls on FRR nodes**

- `rp_filter` starts at 0 (off) in every node, and since 2026-11-25 `images/frr/pyite-links.sh` no
  longer resets it, so a lab's `sysctls:` or `exec:` uRPF setting stays. The kernel uses the larger of
  `all` and the interface's value. Per interface in `exec:` is clearest
  (`exec: ["sysctl -w net.ipv4.conf.eth2.rp_filter=2"]`; `labs/internet-edge/09-ddos-rtbh` does this).
- A solution step that changes a sysctl (uRPF, forwarding) goes in a `<node>.sh` file (see
  Solutions); the `.conf` file goes through `vtysh`, which can't.
- Linux loose `rp_filter` (2) treats a blackhole route as "no route", which is what makes
  source-based RTBH work.

**Management default route on eth0**

- Hosts and FRR nodes get a default route on the management interface `eth0` (IPv4 on FRR, IPv6
  on hosts). An FRR `ip route 0.0.0.0/0 …` loses to it in the kernel, so traffic (a tunnel's outer
  packets, say) leaves through eth0. Delete it in `exec:` (`ip route del default dev eth0`), or
  route a block such as `10.0.0.0/8` as "the Internet" (`labs/routing/09-tunnels`).
- In IPv6 labs the host's eth0 default competes with the RA-learned default; delete it in the
  host's script (`labs/routing/03-ipv6-nd`).

**Linux kernel behavior**

- `ip token set ::10 dev eth1` gives a SLAAC host a predictable address (`2001:db8:N::10`).
- The PMTU cache lasts 10 minutes. A DF or packet-size check must run `ip route flush cache`
  first, or the run before the solution poisons the run after it.
- `tc qdisc add dev eth1 clsact` plus `tc filter … flower ip_proto icmpv6 type N action drop` is a
  host stand-in for a firewall; `tc -s filter show` gives the drop counters.
- Tunnel recursion shows up as TX `errors`/`collsns` on the tunnel interface (`ip -s link`).

**FRR 10.4**

- `enforce-first-as` is on by default. Clients of a route server need
  `no neighbor X enforce-first-as` and a soft clear.
- An eBGP route whose next hop is rewritten to a discard address needs `disable-connected-check`.
- Statics without an interface can resolve through the management default route on eth0.
- `distance ospf external` only applies to routes installed afterwards; run `clear ip ospf
  process`. A `<node>.sh` solution file can run `vtysh -c` for exec commands like this.
- vrrpd needs a macvlan per group, made in `exec:` (see `labs/routing/05-vrrp`). Give the VIP a
  /32 (a /24 adds a linkdown connected route that wins), create it with protodown on, and set
  `arp_ignore=1` on the parent, or the backup answers ARP for the VIP with its own MAC. Protodown
  keeps IFF_UP, so a backup still forwards flooded frames and failover looks lossless.
- pbrd (enabled in `images/frr/daemons`) installs src, dst and ip-protocol rules. It drops the
  port from the kernel rule (`dst-port 80` becomes `ipproto tcp` in `ip rule`), skips DSCP-only
  rules, and doesn't install a protocol-only rule until it also has `src-ip`.
- No iptables in the images, and Linux doesn't rate-limit ICMP frag-needed. To make a PMTUD black
  hole, drop it with `tc … flower ip_proto icmp type 3 code 4 action drop`.
- EVPN-VXLAN lives in the kernel: build the bridge, VXLAN device, bond (multihoming) and tenant VRF in
  `exec:`, then point FRR at them (`advertise-all-vni`, `vrf X / vni N`, `evpn mh es-id` on the bond).
  The P08 trial lab is the worked example; trials aren't kept in the tree, so read it from git:
  `git show 82a8876:scripts/dev/packs/frrtrial/01-dc/01-evpn-mh/lab.yaml` (and its `configs/`).
- Anycast gateway: give the bridge itself the shared MAC and the gateway IP on every leaf. With a
  macvlan gateway (the Cumulus style) hosts are learned on the macvlan, so no MAC+IP routes are sent
  and IRB falls back to the subnet route. Have each host ping its gateway at boot; until a host is
  learned, a remote leaf can't reach it through the anycast gateway.
- EVPN multihoming on a stock kernel needs `images/frr/pyite-evpn-mh.sh` (built into the image, idle
  without VXLAN): it applies FRR's DF election and split horizon with tc, and installs the remote-ES
  MAC entries and synced neighbors that the kernel rejects from zebra. Without it, flooded and unicast
  traffic to a dual-homed host arrives twice and routed replies through the non-learning leaf are lost.
- A static PIM RP (`rp <addr> ...` under `router pim`) can lose zebra's next-hop tracking while FRR
  10.4 starts: rp-info shows OIF Unknown and (*,G) stays NotJoined. Every FRR node runs
  `images/frr/pyite-rp-nht.sh` (the frr kind's `exec:`, Gitea #346), which re-applies the startup
  config's static RPs when `show ip nht` lacks them, so a lab needs no workaround of its own. IPv4,
  default VRF; it exits at once on a node without a static RP.
- pim6d can't add an interface whose index is above 65535 as an IPv6 multicast interface (the kernel's
  `struct mif6ctl` holds the index in 16 bits), and a VM that has made many labs numbers every new veth
  above that. Every FRR node runs `images/frr/pyite-ifindex.sh` before FRR starts (the frr kind's
  `cmd:` and first `exec:`, Gitea #555), which gives such interfaces a low index. A lab that sets its
  own `cmd:` on an FRR node loses this.

**SR Linux 25.10**

- Container ACLs do filter, but their per-entry counters stay at 0, so don't build a check on them.
- An input ACL also filters traffic to the router itself. Allow the link addresses, or BGP drops.
- No uRPF and no FlowSpec address family in its models.
- CPM filters (`acl acl-filter cpm`, the control-plane filter) match, drop and count (their
  `statistics` do move), but a `system-cpu-policer` isn't enforced: at `peak-rate-pps 20` every echo
  request of a 200/s burst is still answered. Police on an FRR node (`labs/ip-services/router-protection`).
- In-band `system ssh-server` entries run `sshd -f /etc/ssh/sshd_config_<name>` with `MaxStartups 20`.
- No VRRP in its models.
- PBR: `policy-forwarding policy X` defaults to `vrf-selection-policy`; `action next-hop` needs
  `type pbr-policy`. Even then the container datapath drops every matched packet (even pings to
  the router itself), so build PBR labs on FRR.

**Tests panel**

- Tests-panel commands run in the node's Linux shell, so router commands need `vtysh -c "…"`.

**Checks**

- A check that expects loss (`100% packet loss`) can pass while the lab is still converging, so it
  may pass before the solution by accident (`scripts/test-labs.sh` reports it as `PASSED-BEFORE`).
  Make such a check prove the path works first, for example
  `ping web >/dev/null && ping mail`, where `web` must answer and `mail` must not.
