# Browser labs (preview)

Networking labs that run entirely in the learner's browser. There's no VM, no Docker and no server-side code.
A real Linux kernel runs under [v86](https://github.com/copy/v86), an x86 emulator compiled to WebAssembly. Each lab
node is a Linux network namespace, links are veth pairs, and the routers run real FRR. The page is the normal PYITE lab
UI (`labctl/ui`). A small shim, `web/backend.js`, answers its `/api/` calls from the in-browser VM.

**Preview.** This doesn't go on the public site, and the local UI doesn't change, until the maintainer says yes.

It's growing toward a CCNA-level set, and then CCNP depth (module G onward), one module at a time (the plan is in the main session's notes):

| Module | Lab | Path |
|---|---|---|
| A. Fundamentals | How a LAN delivers frames: Ethernet and ARP | `labs/basics-frr/ethernet-arp` |
| | IPv4 addresses, subnets and gateways | `labs/basics-frr/ipv4-addressing` |
| | Ping, traceroute and ICMP | `labs/basics-frr/ping-traceroute` |
| | What's inside a packet | `labs/basics-frr/packets` |
| | Getting an address: DHCP | `labs/basics-frr/dhcp` |
| | Names to addresses: DNS | `labs/basics/dns` |
| | Client connectivity troubleshooting | `labs/basics-frr/troubleshooting` |
| B. Switching | One switch, many LANs: access ports | `labs/switching/vlans/access` |
| | Many VLANs on one cable: 802.1Q trunks | `labs/switching/vlans/trunks` |
| | The native VLAN | `labs/switching/vlans/native` |
| | Learning from source addresses | `labs/switching/mac/learning` |
| | Flooding, and a machine that never talks | `labs/switching/mac/flooding` |
| | Forgetting: MAC aging | `labs/switching/mac/ageing` |
| | Electing the root bridge | `labs/switching/spanning-tree/root` |
| | Port roles, path cost and convergence | `labs/switching/spanning-tree/costs` |
| | Edge ports, BPDU guard and root guard | `labs/switching/spanning-tree/guards` |
| | A gateway for each VLAN | `labs/switching-frr/inter-vlan-routing/gateway` |
| | Router on a stick | `labs/switching-frr/inter-vlan-routing/router-on-a-stick` |
| | Routing inside the switch: IRB | `labs/switching-frr/inter-vlan-routing/irb` |
| | Two cables, one link: LACP | `labs/switching-frr/lacp-lldp/lag` |
| | Sharing traffic across a LAG | `labs/switching-frr/lacp-lldp/hashing` |
| | Who is on the other end? LLDP | `labs/switching-frr/lacp-lldp/lldp` |
| | MAC flooding and port security | `labs/switching/l2-security/port-security` |
| | Rogue DHCP and DHCP snooping | `labs/switching/l2-security/dhcp-snooping` |
| | ARP spoofing, ARP inspection and storm control | `labs/switching/l2-security/arp-inspection` |
| | Switching troubleshooting | `labs/switching-frr/troubleshooting` |
| C. Routing | IP forwarding, ARP/ND and static routes | `labs/routing-frr/static` |
|  | Route selection: the same prefix from three sources | `labs/routing-frr/route-selection` |
|  | IPv6 addressing and neighbor discovery | `labs/routing-frr/ipv6-nd` |
|  | First-hop redundancy with VRRP | `labs/routing/vrrp` |
|  | Hello packets and the neighbor state machine | `labs/ospf-frr/adjacencies/hellos` |
|  | Broadcast networks, DR/BDR election, and 2-Way state | `labs/ospf-frr/adjacencies/dr-bdr` |
|  | Point-to-point network type on transit links | `labs/ospf-frr/adjacencies/p2p` |
|  | Interface MTU mismatch in ExStart | `labs/ospf-frr/adjacencies/mtu-exstart` |
|  | Reference bandwidth and Dijkstra's SPF by hand | `labs/ospf-frr/lsdb-spf/spf-costs` |
|  | Equal-Cost Multi-Path (ECMP) and maximum-paths | `labs/ospf-frr/lsdb-spf/ecmp` |
| D. IP services and security | Watching devices: syslog and SNMP | `labs/ip-services-frr/logging-snmp` |
|  | Filtering traffic: ACLs | `labs/ip-services-frr/acls` |
|  | Sharing addresses: NAT and PAT | `labs/ip-services/nat` |
|  | NAT and the firewall (its series' earlier steps' solutions applied first) | `labs/security/firewalls/nat` |
| E. Putting it together | LSA headers, Router/Network LSAs, and reliable flooding | `labs/ospf-frr/lsdb-spf/lsa-flooding` |
|  | OSPF troubleshooting | `labs/ospf-frr/troubleshooting` |
|  | Routing troubleshooting | `labs/routing-frr/troubleshooting` |
|  | Zones and default deny | `labs/security/firewalls/zones` |
|  | Stateless rules and connection tracking | `labs/security/firewalls/stateful` |
|  | Logging what the firewall drops | `labs/security/firewalls/logging` |
|  | DiffServ classification and marking | `labs/qos/diffserv` |
|  | Policing and shaping | `labs/qos/policing-shaping` |
| F. Areas, eBGP, VPNs and SRv6 | Why areas exist, ABRs, and Type 3 Summary-LSAs | `labs/ospf-frr/multi-area/abr-summary` |
|  | Inter-area summarization and blackhole aggregates | `labs/ospf-frr/multi-area/summarization` |
|  | The Backbone Rule and Virtual Links | `labs/ospf-frr/multi-area/virtual-links` |
|  | ASBR redistribution, Type 4/5 LSAs, and E1 vs E2 metrics | `labs/ospf-frr/external-stub-nssa/asbr-external` |
|  | Stub and Totally Stubby areas | `labs/ospf-frr/external-stub-nssa/totally-stubby` |
|  | Not-So-Stubby Area (NSSA) and Type 7 translation (RFC 3101) | `labs/ospf-frr/external-stub-nssa/nssa` |
|  | Link-local adjacencies and OSPFv3 redesign | `labs/ospf-frr/ospfv3/link-local` |
|  | Proving topology-prefix decoupling | `labs/ospf-frr/ospfv3/prefix-decoupling` |
|  | Instance IDs and broadcast segments | `labs/ospf-frr/ospfv3/instance-id` |
|  | The BGP finite-state machine and session establishment | `labs/bgp-frr/ebgp-fundamentals/fsm-session` |
|  | Keepalives, hold-time negotiation, and liveness | `labs/bgp-frr/ebgp-fundamentals/timers-liveness` |
|  | Exporting prefixes and the BGP RIB model | `labs/bgp-frr/ebgp-fundamentals/export-rib` |
|  | Inbound policy, RFC 8212 default-deny, and forwarding | `labs/bgp-frr/ebgp-fundamentals/import-rfc8212` |
|  | The decision process, Weight vs LOCAL_PREF, and eBGP over iBGP | `labs/bgp-frr/best-path/decision-localpref` |
|  | AS_PATH length, prepending, and ORIGIN | `labs/bgp-frr/best-path/as-path-prepending` |
|  | MED and the always-compare-med rule | `labs/bgp-frr/best-path/med-comparison` |
|  | BGP multipath (ECMP) across multiple autonomous systems | `labs/bgp-frr/best-path/multipath-ecmp` |
|  | A WireGuard point-to-point tunnel | `labs/wan-vpn/wireguard/point-to-point` |
|  | A hub for a traveling laptop: AllowedIPs as routing | `labs/wan-vpn/wireguard/hub-allowed-ips` |
|  | Roaming: the laptop changes networks | `labs/wan-vpn/wireguard/roaming` |
|  | The SRv6 locator: encoding instructions in IPv6 | `labs/srv6/locators-sids/locator` |
|  | Advertising locators, End, and End.X SIDs in IS-IS | `labs/srv6/locators-sids/isis-sids` |
|  | Inside the SRH: watching Segments Left count down | `labs/srv6/locators-sids/srh-forwarding` |
|  | Why 128-bit SIDs are costly, and how F3216 NEXT-C-SID packs them | `labs/srv6/usid/f3216-locator` |
|  | Programming a uDT6 decapsulation micro-SID on r5 | `labs/srv6/usid/udt6-decap` |
|  | Shift-and-forward on the wire: zero SRH, 56 bytes saved | `labs/srv6/usid/shift-and-forward` |
|  | MP-BGP over IPv6 and binding BGP to an SRv6 locator | `labs/srv6/l3vpn/mpbgp-locator` |
|  | Per-address-family service SIDs: End.DT4 and End.DT6 | `labs/srv6/l3vpn/end-dt4-dt6` |
|  | Consolidating with End.DT46: one SID per dual-stack VRF | `labs/srv6/l3vpn/end-dt46` |
|  | H.Insert: inline SRH steering for native IPv6 | `labs/srv6/host-steering/h-insert` |
|  | H.Encaps and End.DT6: carrying unrouted IPv6 subnets | `labs/srv6/host-steering/h-encaps-dt6` |
|  | H.Encaps and End.DX4: IPv4 across an IPv6-only core | `labs/srv6/host-steering/h-encaps-dx4` |
|  | SRv6 troubleshooting | `labs/srv6/troubleshooting` |
| G. Advanced routing: IS-IS | Running below IP, router names, and the three-way handshake | `labs/isis-frr/fundamentals/below-ip-three-way` |
|  | Hello padding, MTU, and timers | `labs/isis-frr/fundamentals/interop-padding-timers` |
|  | LSPs, TLVs, flooding, and Shortest Path First (SPF) | `labs/isis-frr/fundamentals/lsps-flooding-spf` |
|  | Wide metrics and symmetric path steering | `labs/isis-frr/fundamentals/wide-metrics-steering` |
|  | Why a shared LAN needs a DIS and a pseudonode | `labs/isis-frr/broadcast-dis/lan-dis-pseudonode` |
|  | Deterministic DIS election and pre-emption | `labs/isis-frr/broadcast-dis/dis-election-preemption` |
|  | How the DIS keeps the LAN in sync with CSNPs | `labs/isis-frr/broadcast-dis/dis-csnp-sync` |
|  | Why point-to-point beats broadcast on two-router links | `labs/isis-frr/broadcast-dis/p2p-over-lan` |
|  | Hierarchical levels, the ATT bit, and suboptimal exits | `labs/isis-frr/levels/levels-and-att-bit` |
|  | Steering the area's exit with cost-aware default routes | `labs/isis-frr/levels/route-leaking` |
|  | Advertising the area into Level 2 with a discard summary | `labs/isis-frr/levels/area-summarization` |
|  | Single-topology IPv6 IS-IS (RFC 5308) and the broken return path | `labs/isis-frr/ipv6-multi-topology/single-topology-blackhole` |
|  | Multi-Topology IS-IS (RFC 5120) on FRR | `labs/isis-frr/ipv6-multi-topology/multi-topology-mt2` |
|  | One link metric, two topologies (MT-ID 0 and MT-ID 2) | `labs/isis-frr/ipv6-multi-topology/independent-ipv6-metrics` |
|  | Maintenance and reload safety: the Overload Bit (OL) | `labs/isis-frr/operations-convergence/overload-bit` |
|  | LSP lifetime, refresh, purges, and RFC 6232 POI | `labs/isis-frr/operations-convergence/lsp-lifetime-poi` |
|  | Convergence tuning: RFC 8405 SPF backoff and LSP throttling | `labs/isis-frr/operations-convergence/spf-backoff-throttling` |
|  | Sub-second failure detection: BFD for IS-IS (RFC 6213) | `labs/isis-frr/operations-convergence/bfd-for-isis` |
|  | Cryptographic authentication with HMAC-MD5 (RFC 5304) | `labs/isis-frr/operations-convergence/hmac-md5-auth` |

The lab list lives in `modules/`, one file per module (`a.json`, `b.json`, …: `{"title", "labs": [paths]}`).
`modules.py` reads them in file-name order and prints the paths, one per line. Each module's session adds its labs
to its own file only, so parallel modules don't conflict. A new module is a new file.

## Build

```bash
.venv/bin/python browser/build.py            # image + page → browser/dist
.venv/bin/python browser/build.py --no-image # page and labs only (fast)
.venv/bin/python browser/build.py --relock   # re-resolve Alpine packages into apk.lock
PYITE_DOCKER='limactl shell pyite -- docker' .venv/bin/python browser/build.py --kernel   # rebuild the kernel
```

The kernel is Linux 6.12.120 built from kernel.org's tarball with Alpine 3.21's `linux-virt` config, plus
`kernel/config-fragment`: SRv6 (`IPV6_SEG6_LWTUNNEL`, `IPV6_SEG6_HMAC`), the ETS qdisc and `mac80211_hwsim`.
HZ stays at Alpine's 100. `build.py --kernel` cross-compiles it in a Debian container pinned by digest, with packages
from snapshot.debian.org at a pinned date. The inputs reach the container on stdin and the kernel comes back on stdout,
so any Docker works, the Mac's PYITE VM included. It runs `nice -n 19` on `PYITE_KERNEL_CPUS` CPUs (6 by default).
`pins.json` holds the sha256 of the inputs and of the kernel tar. A normal build takes the tar from the cache and
stops if the inputs changed, so the kernel is rebuilt only when they do. The tar is in `~/.cache/pyite-browser/dl`,
so copying the cache to another machine (the CI laptop) lets it build the image without Docker.
The image carries `KERNEL-SOURCE.txt` and `kernel-config.txt` for the kernel's GPL source.

Measured against Alpine's own kernel on 2026-12-29, on the M-series Mac, with the PYITE VM building it on 6 CPUs at
`nice 19`: about 10 minutes, paused once while the Mac's load was high.
- Boot: 2.9 s on both kernels, and the first visit downloads the same: 12.9 MB by boot and 21.8 MB once the ARP lab
  is up (two runs each, load average about 5).
- Modules A to E (48 labs): all pass in Chromium in one run (start times 741 s in all, against 753 s on Alpine's
  kernel). In WebKit they ran in three shards of 16 labs: 47 passed, and route-selection's start was killed at the
  300 s limit at load 12 to 18 (#2793). It passed on its own at load 3. Start times climbed late in two shards (#2823).
- `switching/mac/ageing` reads 6000 (HZ 100). The lts kernel tried earlier reads 5999 (HZ 300).
- Module F (Dec 29, Mac at load 8 to 42, measured busy): Chromium 81/81 (A to F, 4 shards of about 20). WebKit 81/81
  in 6 shards of 14: 75 in the shards, and 6 starts killed at 300 s late in a shard (#2823) that passed again in a
  fresh page, starting in 25 to 62 s.
- SRv6 works: `srv6/locators-sids/locator` and `srv6/l3vpn/end-dt4-dt6` (End.DT4 and End.DT6 into VRFs) pass in
  both engines; module F has the whole SRv6 series. The ETS qdisc and `mac80211_hwsim radios=2` load too.

Every download is pinned by sha256 in `pins.json` and `apk.lock`, and cached in `~/.cache/pyite-browser`. The image is
an i386 Alpine userland (3.23) with the Alpine 3.21 `linux-virt` kernel. It's served as a 9p root: `fs.json` plus
zstd-compressed, content-addressed files in `image/flat/`.

## Test

```bash
node browser/tests/serve.mjs browser/dist 8795 /try/   # static server on 127.0.0.1, bundle under /try/
node browser/tests/verify.mjs                    # strict test, Playwright Chromium
node browser/tests/ui.mjs                        # walks the real UI for each lab
```

The tests serve the bundle under `/try/`, as the site does, so a page that reaches above its own folder fails
here as well (#2780).

The strict test follows test-labs:

1. Every non-baseline check fails on the fresh lab.
2. The solution is applied.
3. Every check passes.

Baselines are recognised the way labctl recognises them: `baseline: true`, or a name starting with "Baseline:".

For Safari or any other browser, open `http://127.0.0.1:8795/try/selftest.html?report=1`. The result is written to
`tests/results/<browser>-<time>.json`.

Results on 2026-12-29 (M-series Mac, Chromium via Playwright, one run of all 40 labs, load average about 12): all
40 pass. The VM boots in 3.3 s. Lab start times depend on how busy the computer is: earlier runs at load average 15
to 24 took up to 46 s per lab in Chromium and up to 131 s in WebKit.

In WebKit 27.2 (Playwright), all 40 passed in one run on 2026-12-29 (boot 3.2 s, load average about 7), and so did
Chromium again after the acls lite copy. An earlier WebKit run at load average 17 to 24 hit #2793 after 25 labs.
Real Safari: the maintainer opened a lab on staging in Safari, and it worked. Playwright can't drive Safari itself.

Module E on 2026-12-29 (load average 6 to 17): its 8 labs pass in Chromium and WebKit, and so does firewalls/nat
again with the defense tests in place. Chromium starts took 11 to 72 s (the two troubleshooting labs are the
slowest, with 9 and 10 nodes). In WebKit, starts climbed to 117 to 205 s after the fifth lab in one page (#2823).

Module G's IS-IS labs on 2026-12-29 (load average 14 to 28): all 19 pass in Chromium (one run) and in WebKit
(two shards of 10 and 9). Chromium starts took 22 to 58 s, WebKit 23 to 85 s. They run as written, with no lite
copies. Their workbooks' FRR output (`show isis neighbor`, `show isis database`) hasn't been compared with 10.5.3
yet.

| Lab | Start | Checks |
|---|---|---|
| ethernet-arp | 25.9 s | 7/7 |
| ipv4-addressing | 37.1 s | 8/8 |
| ping-traceroute | 17.2 s | 5/5 |
| packets | 13.4 s | 5/5 |
| dhcp | 22.4 s | 4/4 |
| dns | 14.6 s | 4/4 |
| troubleshooting (A) | 27.4 s | 5/5 |
| vlans/access | 15.5 s | 2/2 |
| vlans/trunks | 15.9 s | 2/2 |
| vlans/native | 16.3 s | 2/2 |
| mac/learning | 14.6 s | 2/2 |
| mac/flooding | 16.1 s | 1/1 |
| mac/ageing | 16.8 s | 1/1 |
| spanning-tree/root | 12.4 s | 3/3 |
| spanning-tree/costs | 12.8 s | 3/3 |
| spanning-tree/guards | 13.8 s | 3/3 |
| inter-vlan-routing/gateway | 11.6 s | 3/3 |
| inter-vlan-routing/router-on-a-stick | 11.7 s | 4/4 |
| inter-vlan-routing/irb | 12.1 s | 4/4 |
| lacp-lldp/lag | 10.9 s | 3/3 |
| lacp-lldp/hashing | 11.7 s | 1/1 |
| lacp-lldp/lldp | 14.2 s | 2/2 |
| l2-security/port-security | 8.2 s | 1/1 |
| l2-security/dhcp-snooping | 9.8 s | 2/2 |
| l2-security/arp-inspection | 10.7 s | 2/2 |
| troubleshooting (B) | 17.2 s | 4/4 |
| routing static | 19.4 s | 9/9 |
| route-selection | 23.1 s | 4/4 |
| ipv6-nd | 10.7 s | 8/8 |
| vrrp | 19.5 s | 8/8 |
| ospf hellos | 18.4 s | 2/2 |
| ospf dr-bdr | 19.2 s | 3/3 |
| ospf p2p | 20.4 s | 2/2 |
| ospf mtu-exstart | 18.5 s | 2/2 |
| ospf spf-costs | 17.1 s | 7/7 |
| ospf ecmp | 18.9 s | 3/3 |
| logging-snmp | 11.2 s | 4/4 |
| acls | 12.6 s | 4/4 |
| nat | 22.7 s | 5/5 |
| firewalls/nat | 16.3 s | 3/3 |

After the solution the self-test retries failing checks for up to 180 s, as `scripts/test-labs.py` does (`WAIT`).
The IRB lab needs it: pc1 keeps r1's MAC for its gateway until the old ARP entry goes stale.

The three preview labs also passed in real Safari before module A's runtime changes: boot 3.3 s, starts 6.4, 3.6
and 10.9 s.

The first visit downloads about 21 MB (measured: 21.0 MB to start the ARP lab). After the lab is ready, the service worker
(`web/sw.js`) caches the rest of the image in the background (54.8 MB zstd in all, with module E and the own kernel) so later visits work offline.

## How it fits together

- `labbundle.py` turns each lab into an `up.sh` that `/usr/local/lib/pyite/lib.sh` runs in the guest. It also writes
  a JSON file of the lab's checks and solution steps for the page.
- A lab with a lite copy (`<name>.browser.yml` beside its topology; docs/LAB_FORMAT.md, `labctl/pyite/lite.py`) is
  built from that copy: `labbundle.py` calls `lite.use("browser")` before it loads any lab. The bundle, the API
  answers and the workbook (its `<!-- only: browser -->` blocks) then all see the lite lab, and its `vm-only`
  checks are left out.
- `apisnap.py` records the read-only API answers (`api.json`) by calling the real `ui_server` routes in-process at
  build time.
- Each node is a small container made by hand (`guest/usr/local/lib/pyite/lib.sh`, `nodeinit`, `bin/nx`):
  - its own network, PID, mount and hostname namespaces, held open by a PID 1 (`tini`);
  - its own `/etc`, `/root`, `/var/log`, `/var/lib/misc`, `/tmp`, `/run` and `/srv`;
  - the environment its PYITE image and the lab give it.

  Host nodes start the host image's own `nf-services`, as their container would. `build.py` adds the system users
  the packages' install scripts would add.
- What a container would do at start is done for each node as well:
  - FRR nodes start `lldpd`, as `images/frr/pyite-start.sh` does.
  - Each FRR node runs the daemons labctl picks for it: a committed topology's `PYITE_FRR_DAEMONS`, otherwise
    `core.frr_daemons` (OSPF, BGP and VRRP labs get `ospfd`, `bgpd` and `vrrpd`).
  - A non-host node's own `init:` script runs once its config is loaded, as in `core.clab_topology`.
  - The lab's kernel modules are loaded first (`core.kernel_needs`).
  - A lab later in a series starts with the earlier labs' solutions applied, as `labctl`'s series start does.
- `web/vm.js` boots the emulator and owns the serial ports:
  - Serial 0 is a framed command channel (`pyite-do`).
    Each command runs in its own session, writes to a pipe rather than the serial tty (so `jq` and `ip` don't
    colour their output), and is killed when the page's time limit runs out.
  - Serials 1 and 2 are learner terminals.
- `web/backend.js` handles everything the lab makes live: start, reset, stop, solve, checks, exec, the views, link
  counters, runs, live capture and pcap download. It fakes the terminal WebSocket.

## Known limits

- Two terminals can be open at once. A third takes over the one used least recently.
- The topology viewer, Play, search, profiles, history, pcapng export and the Wireshark button are hidden.
- FRR is 10.5.3 (Alpine). The container labs pin 10.4. Every lab's checks pass on 10.5.3. The FRR output the
  module A workbooks show (`show ip neigh`) has the same columns on 10.5.3. Their `show ip route` explanation
  matches too. 10.5.3 also prints `weight 1` on connected routes, which the workbooks don't mention.
  The module B workbooks name FRR commands (`show interface description`, `show running-config`) but show no
  FRR output, so there's nothing to compare.
  The module C workbooks' FRR output matches 10.5.3 as shown: the `show ip route` lines in the static lab
  (`S>* 192.168.2.0/24 [1/0] via 10.0.1.1, eth1, weight 1, …`), the `show ip ospf neighbor` columns and the `Full/DR` row
  in the OSPF lab, and `Status (v4)` and `Master Down Interval (v4) 3600 ms` in `show vrrp`.
- Module D runs Alpine 3.23's nftables 1.1.5, conntrack-tools 1.4.8 and Net-SNMP 5.9.5.2. Its checks pass, but
  its workbooks' sample output hasn't been compared with these versions yet.
- scapy is Alpine's 2.6.1 (the lab images pin 2.8.0). It works, but its import is slow under v86: 17–22 s, or 43 s
  the first time. So acls runs from its lite copy (`services-acls-frr.browser.yml`), the first one: the same
  nodes and addresses, but srv's `fake-ack` builds its TCP packet by hand on a raw socket (about 2 s, same output).
  The lab's Task 3 check runs it, and with scapy the 30 s check limit could kill it on a busy computer (#2794).
- In WebKit, lab starts can get slower and slower across labs started in one page (#2823). Reloading the page gives
  a fresh VM.
- After a lab start runs past its 300 s limit (a very busy computer), the next start in the same VM can fail too
  (#2793). Reloading the page gives a fresh VM.
- Doesn't fit yet: `ip-services-frr/device-management` and `ip-services-frr/troubleshooting`: their central login
  needs `pam_radius_auth.so`, which the frr image builds from source and Alpine doesn't package.
- Doesn't fit yet (module G):
  - `isis-frr/troubleshooting`: its Ticket 4 fault needs the 9500-byte link MTU containerlab gives. The browser's
    veth links are 1500, so the adjacency comes up with the fault in place (#2847).
  - `wan-vpn/dmvpn`, `wan-vpn/ipsec` and `wan-vpn/troubleshooting`: strongSwan (and `wg`, for troubleshooting)
    isn't in the browser image.
- A tester node (`role: tester`) has the defense tests at `/opt/defense-tests`, as in the container lab. The
  security-firewalls tests there use scapy, so `browser/defense-tests/defense-test-security` takes the script's
  place in the image: it builds the same packets by hand on a raw socket, with the same output, and runs the full
  script (`defense-test-security.vm`) for every other test (#2821).
- The QoS labs run iperf3 at the workbooks' rates (6 and 10 Mbit/s), and their checks pass at those rates.
- v86 0.5.530 answers a 9p flush before the read it flushes, which crashed the guest kernel now and then (#2771).
  `web/vm.js` holds the flush reply until the read has replied.
- A running lab uses about 1 to 1.5 GB of the computer's memory, so the index page asks for a desktop browser.
- Branded Google Chrome wasn't on the test Mac. Chromium (Playwright) stands in for it.

Third-party components are listed in `docs/THIRD_PARTY.md`.
