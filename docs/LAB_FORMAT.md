# PYITE lab format

A lab is one directory in the course tree under `labs/` (or in a pack under `packs/`; see
[ADR-0013](adr/0013-lab-layout-and-packs.md) and [packs/README.md](../packs/README.md)):

```
labs/09-internet-edge/        module: NN-<module>, with module.yaml (title, track: inet)
  06-multihoming-te/          lab: NN-<slug>; id inet-multihoming-te (track + slug, no numbers)
  ├── lab.yaml                # metadata, topology, checks          (required)
  ├── README.md               # the workbook the learner follows     (required)
  ├── configs/                # starting config per node             (optional)
  │   ├── r1.cli              #   SR Linux: `set /` CLI commands
  │   ├── r2.conf             #   FRR: frr.conf
  │   └── h1.sh               #   host: shell script run at boot
  └── solution/               # reference answer, applied on top of the running config by `labctl solve`
      └── task1/r1.cli
```

The two-digit folder numbers are the course order (module, then lab or series, then series step);
gaps are fine. The id comes from the path and has no numbers in it, so renumbering a folder never
renames the lab. A series is a folder with `series.yaml` and numbered step folders
([SERIES_DESIGN.md](SERIES_DESIGN.md)).

An FRR version of a module that uses SR Linux (MACHINE_SIZES decision 6) is its own module next to the
original, e.g. `labs/06-ospf-frr/` with `track: ospf` and `id_suffix: frr` in its module.yaml: every id
in it is the original id plus `-frr` (`ospf-adjacencies-hellos-frr`). The FRR version is listed in the
original's module, and the learner's lab-versions mode (Mixed or FRR only, MACHINE_SIZES decision 7)
picks which of the two shows; they share progress.

How to write the README as a workbook (structure, code blocks, `show` animations and step cards, checks,
addressing conventions, and the protocol for AI-generated labs) is specified in
[WORKBOOK_ICD.md](WORKBOOK_ICD.md); `labctl validate` lints the README against it, and warns (without failing) about acronyms missing from `labctl/ui/glossary.yaml` or not spelled out near first use.

Scaffold one with `labctl new 09-internet-edge/ixp-route-servers --kind srl --routers 3` (a course
lab; the next free number is used), or `labctl new my-lab` for your own lab in `packs/my/`. Lint everything with `labctl validate`.
Or have an LLM write it: `labctl prompt "a lab on BGP communities with three ISPs"` (add `--gemini`
to send it to the Gemini CLI).

## lab.yaml

```yaml
# no id:, module: or order: here: they come from the folders (ADR-0013)
title: eBGP fundamentals on SR Linux
aliases: [bgp-01-ebgp-fundamentals]   # optional: earlier ids, so old links and saved progress still work
level: foundation                # foundation | intermediate | advanced | expert
duration: 45                     # minutes
tags: [bgp, ebgp, policy]
summary: One line for the lab list.
objectives:
  - Bring up an eBGP session between two autonomous systems
  - Explain why SR Linux drops eBGP routes without a policy

topology:
  defaults: {kind: srl}          # merged into every node
  nodes:
    r1: {config: r1.cli, label: AS65001, pos: [100, 100]}
    r2: {config: r2.cli, label: AS65002, pos: [350, 100]}
    h1: {kind: host, config: h1.sh, pos: [100, 250]}
  links:
    - r1:e1-1 -- r2:e1-1         # "node:iface -- node:iface"
    - r1:e1-2 -- h1:eth1

checks:
  - name: eBGP session to r2 is established
    node: r1
    cmd: show network-instance default protocols bgp neighbor 10.0.12.1 | as json
    jq: '.["network-instance"][0]["protocols"]["bgp"]["neighbor"][0]["session-state"]'
    equals: established
    hint: Check the peer-as and that the peer group is enabled.
```

### Node fields

| field     | meaning |
|-----------|---------|
| `kind`    | a key from `images.yaml` (`srl`, `frr`, `host`, or one you add) |
| `config`  | file in `configs/` used as the starting config |
| `label`   | second line shown under the node name in the UI |
| `pos`     | `[x, y]` position in the UI graph. Give every node a position or none (auto layout) |
| `init`    | non-host nodes only: a shell script in `configs/` run once the node is up, after any `exec:` lines (Linux services on an FRR node: sshd, snmpd, chrony; `labs/04-ip-services-frr/06-device-management`). `exec:` lines run without a shell, so pipes and heredocs belong here |
| `role`    | `attacker` on a `host` node: red in the topology, attack scripts at `/opt/attacks` (WORKBOOK_ICD §8.10) |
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
nothing. The patterns are `FRR_DAEMONS` in `labctl/pyite/core.py`; `labctl render <lab>` writes the
files to `.run/<lab>/daemons/`. When a lab needs a daemon its files don't show (a free exploration
task), say so: `daemons: [bfdd]` at the top of lab.yaml (or series.yaml) adds it on every FRR node,
on one node it adds it there, and `daemons: all` runs every daemon. Labs outside `labs/` (packs and
your own labs) run every daemon unless they say `daemons: auto`.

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

`labctl ui` serves each page through its own proxy on port 8081 (`labctl/pyite/webproxy.py`), at
`http://<lab>--<node>--<port>.localhost:8081/` (for a series, `<lab>` is the series id). Every
page gets its own origin, so a lab page can't call the PYITE UI's API, and pages don't share cookies
or storage. The proxy connects inside the node's network namespace to `127.0.0.1:<port>` (else
`[::1]:<port>`), so a service bound to the node's loopback needs no change; a service bound only to
another address isn't reachable. Pages are served only while the lab runs. HTTP/1.1 streams and
WebSockets (Grafana Live) pass through; apps run at `/`, with no path rewriting. `labctl validate`
checks the node, the port, the label, the path and that the host name is usable (lowercase letters,
digits and single dashes in lab and node names).

**Windows (and any UI opened by the VM's own name).** `*.localhost` always means the browser's own
computer, so it can't reach a Multipass VM at `pyite.mshome.net`, and that name has no wildcard
subdomains. When `PYITE_UI_HOSTS` is set (vm/up.ps1 sets it), `labctl ui` also listens on **page
ports** 8101–8124 (`PYITE_WEB_PAGE_PORTS=8101-8124`, or `off`), and each page of a running lab gets
one: `http://pyite.mshome.net:8101/`. The UI uses that form whenever it was opened by a name other than
localhost. A page port answers only to the `PYITE_UI_HOSTS` names (and localhost, for tunnels) and only
for the page it was given; the guard is otherwise the same. Ports are separate origins, so scripts and
storage stay apart, but browsers share cookies across the ports of one name: lab pages on page ports
can see each other's cookies that aren't HttpOnly. PYITE itself uses no cookies.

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
| `attack`       | the name of a test with `attack: true`: run it first, then this check (security labs, WORKBOOK_ICD §8.10) |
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
`labs/01-basics/03-dhcp/solution/` is the example.

A good lab fails all its checks after `labctl start` (baseline checks aside) and passes them all after
`labctl solve`. `scripts/test-labs.sh [id | series | NN-module]` verifies exactly that.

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

`type: reading` makes a lab a plain-English lesson with no lab behind it (module `00-start-here`):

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
  (`exec: ["sysctl -w net.ipv4.conf.eth2.rp_filter=2"]`; `labs/09-internet-edge/09-ddos-rtbh` does this).
- A solution step that changes a sysctl (uRPF, forwarding) goes in a `<node>.sh` file (see
  Solutions); the `.conf` file goes through `vtysh`, which can't.
- Linux loose `rp_filter` (2) treats a blackhole route as "no route", which is what makes
  source-based RTBH work.

**Management default route on eth0**

- Hosts and FRR nodes get a default route on the management interface `eth0` (IPv4 on FRR, IPv6
  on hosts). An FRR `ip route 0.0.0.0/0 …` loses to it in the kernel, so traffic (a tunnel's outer
  packets, say) leaves through eth0. Delete it in `exec:` (`ip route del default dev eth0`), or
  route a block such as `10.0.0.0/8` as "the Internet" (`labs/03-routing/09-tunnels`).
- In IPv6 labs the host's eth0 default competes with the RA-learned default; delete it in the
  host's script (`labs/03-routing/03-ipv6-nd`).

**Linux kernel behaviour**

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
- vrrpd needs a macvlan per group, made in `exec:` (see `labs/03-routing/05-vrrp`). Give the VIP a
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
