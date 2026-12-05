# AI cluster fabric design

## Before you start

- `ai-primer`: why training jobs wait for their slowest transfer, and the roles of rails and collectives.
- `ai-reading-collectives-and-rails`: ring all-reduce step by step, scale-up vs scale-out, rail geometry, and Request for Comments (RFC) 7938 eBGP Clos design.
- `dc-leaf-spine-underlay`: leaf-spine topologies, External Border Gateway Protocol (eBGP) underlays, and Equal-Cost Multi-Path (ECMP).

## Scenario

You are bringing up a two-server Artificial Intelligence (AI) training cluster. Each server (`srv1` and `srv2`) carries two Graphics Processing Units (GPUs) — modelled here by two dedicated back-end interfaces — plus a separate front-end interface for management and loading training datasets from `storage`.

Right now the front-end network (`fe1`) works: `srv1` and `srv2` can reach `storage`. On the back-end fabric, all cables and Internet Protocol (IP) addresses are in place, `spine1`, `spine2` and `leaf2` run Border Gateway Protocol (BGP) across their Autonomous Systems (ASes), and `leaf1` only peers with `spine1` without advertising its GPU subnets. Your job is to isolate GPU traffic onto the back-end rails, bring up cross-rail eBGP across both spines, and enable ECMP so the fabric is non-blocking.

| Node | Role | Loopback | Interfaces |
|---|---|---|---|
| `storage` | Dataset server (host) | — | eth1 `192.168.10.10/24` → `fe1` |
| `fe1` | Front-end router (AS 65200) | `10.255.0.200/32` | eth1 `192.168.10.1/24` → `storage`; eth2 `192.168.11.1/24` → `srv1`; eth3 `192.168.12.1/24` → `srv2` |
| `spine1` | Back-end spine (AS 65100) | `10.255.0.101/32` | eth1 `10.0.1.1/31` → `leaf1`; eth2 `10.0.3.1/31` → `leaf2` |
| `spine2` | Back-end spine (AS 65100) | `10.255.0.102/32` | eth1 `10.0.2.1/31` → `leaf1`; eth2 `10.0.4.1/31` → `leaf2` |
| `leaf1` | Rail 0 leaf (AS 65001) | `10.255.0.1/32` | eth1 `10.0.1.0/31` → `spine1`; eth2 `10.0.2.0/31` → `spine2`; eth3 `192.168.1.1/24` → `srv1` GPU 0; eth4 `192.168.2.1/24` → `srv2` GPU 0 |
| `leaf2` | Rail 1 leaf (AS 65002) | `10.255.0.2/32` | eth1 `10.0.3.0/31` → `spine1`; eth2 `10.0.4.0/31` → `spine2`; eth3 `192.168.3.1/24` → `srv1` GPU 1; eth4 `192.168.4.1/24` → `srv2` GPU 1 |
| `srv1` | GPU server 1 (host) | — | eth1 `192.168.11.10/24` (front end); eth2 `192.168.1.10/24` (GPU 0, Rail 0); eth3 `192.168.3.10/24` (GPU 1, Rail 1) |
| `srv2` | GPU server 2 (host) | — | eth1 `192.168.12.10/24` (front end); eth2 `192.168.2.10/24` (GPU 0, Rail 0); eth3 `192.168.4.10/24` (GPU 1, Rail 1) |

## Concepts for this lab

This section teaches every mechanism the tasks use so you can complete the lab even if you skipped the reading lessons. For deeper background on collectives and fabric geometry, see `ai-reading-collectives-and-rails`.

**Why training jobs stall on one slow link (all-reduce collectives).** In distributed Machine Learning (ML) training, every GPU computes gradients on its share of the data and then participates in a synchronized **collective** — most commonly a **ring all-reduce** — so every GPU ends the step with the exact same summed weights. A ring all-reduce splits each GPU's data into *N* slices and passes them around a ring in two phases (scatter-reduce, then all-gather). Because no GPU can start the next step until every transfer finishes, one congested link stalls the entire cluster.

**Front-end vs back-end separation and Linux Policy-Based Routing (PBR).** A GPU server connects to two physically separate networks: the **front-end network** (`fe1`) for management, job scheduling, and dataset reads from `storage`, and the **back-end network** (scale-out fabric) with one dedicated Network Interface Card (NIC) per GPU. Keeping them physically separate prevents a 100-gigabyte dataset copy from adding queuing delay to a synchronized collective.

On Linux, every host starts with one `main` routing table and one default gateway (`192.168.11.1` via `eth1` to `fe1`). The kernel selects which routing table to consult using its **Routing Policy Database (RPDB)** (`ip rule`), evaluated from lowest priority number to highest:

| Priority | Rule | Meaning |
|---|---|---|
| `0` | `from all lookup local` | Local interface and broadcast addresses (kernel-managed). |
| `32764` | `from 192.168.3.10 lookup 101` | Custom rule: packets sourced from GPU 1 consult table `101` (`eth3` → `leaf2`). |
| `32765` | `from 192.168.1.10 lookup 100` | Custom rule: packets sourced from GPU 0 consult table `100` (`eth2` → `leaf1`). |
| `32766` | `from all lookup main` | Standard routing table; default route sends front-end traffic out `eth1` to `fe1`. |
| `32767` | `from all lookup default` | Empty fallback table. |

Without rules `32764` and `32765`, a packet sourced from `192.168.1.10` (GPU 0) heading to `192.168.2.10` falls through to `main` and exits `eth1` toward `fe1` — the wrong fabric.

**Rail-optimized topology.** In a standard data center, all ports of a server plug into one top-of-rack switch. In a **rail-optimized** AI fabric, GPU 0 of every server plugs into `leaf1` (**Rail 0**), GPU 1 of every server plugs into `leaf2` (**Rail 1**), and so on. Because collectives pair same-rank GPUs across servers, `srv1` GPU 0 (`192.168.1.10`) reaches `srv2` GPU 0 (`192.168.2.10`) in **one switch hop** through `leaf1`, never climbing to a spine. Only cross-rail traffic (such as GPU 0 talking to GPU 1 on another server, or all-to-all exchanges) crosses the spine tier (3 switch hops: leaf → spine → leaf).

**eBGP Clos underlay (RFC 7938) and non-blocking ECMP.** Request for Comments (RFC) 7938 §5.2 assigns every leaf a unique Autonomous System Number (ASN) (`65001` on `leaf1`, `65002` on `leaf2`) and gives all spines one shared ASN (`65100`). Sharing AS `65100` on both spines accomplishes two things at once: BGP's `AS_PATH` loop check stops a route learned from `spine1` from bouncing back up to `spine2`, and each leaf receives two routes to a remote rail with identical `AS_PATH` (`65100 65002`).

The **oversubscription ratio** is a leaf's total downlink capacity divided by its total active uplink capacity. Enterprise fabrics often run 3:1 or 4:1 oversubscribed because servers rarely burst together. Because all-reduce makes every GPU transmit simultaneously, AI fabrics are built **1:1 non-blocking**: a leaf with two GPU downlinks needs two active spine uplinks. By default in RFC 4271 §9.1, BGP installs only one best path into the Forwarding Information Base (FIB); raising `maximum-paths 2` installs both spines so cross-rail traffic uses 100% of uplink capacity.

```mermaid
flowchart TB
  subgraph BE["Back-end GPU fabric: eBGP Clos (RFC 7938)"]
    S1["spine1 · AS65100"]
    S2["spine2 · AS65100"]
    L1["leaf1 · AS65001 · Rail 0"]
    L2["leaf2 · AS65002 · Rail 1"]
    L1 --- S1
    L1 --- S2
    L2 --- S1
    L2 --- S2
  end
  subgraph FE["Front-end network"]
    FE1["fe1 · AS65200"]
    ST["storage · datasets"]
    FE1 --- ST
  end
  SRV1["srv1 · GPU 0 and GPU 1"]
  SRV2["srv2 · GPU 0 and GPU 1"]
  L1 ---|"GPU 0"| SRV1
  L1 ---|"GPU 0"| SRV2
  L2 ---|"GPU 1"| SRV1
  L2 ---|"GPU 1"| SRV2
  FE1 --- SRV1
  FE1 --- SRV2
```

<details class="deeper"><summary>Going deeper: scale-up vs scale-out and RDMA</summary>

Inside a single GPU server, GPUs talk to each other over a high-speed internal interconnect (such as NVLink or UALink), called the **scale-up** domain. The Ethernet leaf-spine fabric you build in this lab is the **scale-out** domain connecting GPUs across different servers. In production AI clusters, scale-out traffic uses Remote Direct Memory Access (RDMA) over Converged Ethernet (RoCE) so NICs write straight into remote GPU memory; here we use Transmission Control Protocol (TCP) and Internet Control Message Protocol (ICMP) flows over Linux to observe the exact same routing, rail locality, and ECMP behaviour.

</details>

## Part 1 — Separating front-end and back-end traffic

### Why one default route breaks a multi-NIC GPU server

A Linux host has one `main` routing table and one default gateway. On `srv1`, the default gateway is `fe1` (`192.168.11.1` on `eth1`), which lets `srv1` reach `storage` (`192.168.10.10`). When GPU 0 (`192.168.1.10` on `eth2`) sends a packet to `srv2` GPU 0 (`192.168.2.10`), the kernel looks up `192.168.2.10` in the `main` table, finds no specific route, and sends the packet out `eth1` to `fe1` — the wrong network. `fe1` has no route to `192.168.2.0/24` (nor any route back to `192.168.1.0/24`) and drops it silently.

To keep each GPU pinned to its own rail NIC, real GPU servers install a separate routing table per back-end NIC and match outbound packets by **source IP address** (`ip rule add from <gpu-ip> table <N>`). Table `100` sends GPU 0 out `eth2` to `leaf1`; table `101` sends GPU 1 out `eth3` to `leaf2`; traffic from `eth1` (or without a GPU source address) still uses the `main` table via `fe1`.

```mermaid
flowchart TD
  P["Packet leaves srv1"] --> R{"Source IP?"}
  R -->|"192.168.1.10 (GPU 0)"| T100["table 100 → eth2 (leaf1)"]
  R -->|"192.168.3.10 (GPU 1)"| T101["table 101 → eth3 (leaf2)"]
  R -->|"192.168.11.10 (front end)"| M["main table → eth1 (fe1)"]
```

```show
title: Front-end vs Rail 0 traffic paths
text: Simulated. Front-end dataset traffic uses fe1; Rail 0 GPU traffic crosses only leaf1.
start:
  ports:
    leaf1:eth3: {text: "Rail 0 · GPU 0", tone: info}
    fe1:eth2: {text: "front end", tone: muted}
simulate:
  - caption: srv1 fetches a dataset from storage using its front-end NIC (eth1) through fe1.
    send:
      - {path: [srv1, fe1, storage], label: "dataset read", color: "#1c7ed6"}
  - caption: At the same time, srv1 GPU 0 sends to srv2 GPU 0 on Rail 0 via table 100.
    send:
      - {path: [srv1, leaf1, srv2], label: "Rail 0 · 1 hop", color: "#2b8a3e"}
    ports:
      leaf1:eth3: {text: "1-hop local", tone: ok}
  - caption: Neither spines nor fe1 see the Rail 0 collective traffic.
    send:
      - {path: [srv2, leaf1, srv1], label: "Rail 0 reply", color: "#c2255c"}
```

Run **Front-end trace: srv1 → storage** in **Tests** to confirm front-end reachability works. Then try pinging `srv2` GPU 0 from `srv1` GPU 0 before making any changes:

```bash on:srv1
ping -c2 -W1 -I 192.168.1.10 192.168.2.10
```

**Predict:** Which router receives that ping right now, why does `ping` time out with `100% packet loss`, and how many hops will `traceroute -n -s 192.168.1.10 192.168.2.10` take once table 100 is configured on both servers?

**Task 1.** Configure source-based routing tables `100` (Rail 0) and `101` (Rail 1) on `srv1` and `srv2` so each GPU NIC routes through its own rail leaf.

```bash on:srv1
ip route replace default via 192.168.1.1 dev eth2 table 100
ip route replace default via 192.168.3.1 dev eth3 table 101
ip rule add from 192.168.1.10 table 100
ip rule add from 192.168.3.10 table 101
ip rule show
```

```bash on:srv2
ip route replace default via 192.168.2.1 dev eth2 table 100
ip route replace default via 192.168.4.1 dev eth3 table 101
ip rule add from 192.168.2.10 table 100
ip rule add from 192.168.4.10 table 101
ip rule show
```

On `srv1`, `ip rule show` prints the RPDB in priority order:

```text
0:	from all lookup local
32764:	from 192.168.3.10 lookup 101
32765:	from 192.168.1.10 lookup 100
32766:	from all lookup main
32767:	from all lookup default
```

Every rule you add without an explicit priority gets the next free number below `32766` (`32765`, then `32764`), so both GPU rules are evaluated **before** `main`. Now run **Rail 0 trace: srv1 GPU 0 → srv2 GPU 0** in **Tests**, and verify Rail 1 directly:

```bash on:srv1
traceroute -n -q1 -w1 -s 192.168.1.10 192.168.2.10
ping -c3 -W1 -I 192.168.3.10 192.168.4.10
```

Expected traceroute on Rail 0:

```text
traceroute to 192.168.2.10 (192.168.2.10), 30 hops max, 60 byte packets
 1  192.168.1.1  0.062 ms
 2  192.168.2.10  0.059 ms
```

### What happened

Before Task 1, `192.168.1.10` followed `srv1`'s `main` default route out `eth1` to `fe1`. Because `fe1` knows nothing about `192.168.2.0/24` — and also has no return route to `192.168.1.0/24` to deliver an ICMP unreachable back — `ping` timed out with `100% packet loss`. Once `ip rule` matched each GPU's source address to table `100` or `101`, `srv1` sent Rail 0 packets out `eth2` to `leaf1` (`192.168.1.1`) and `leaf1` forwarded them straight out `eth4` to `srv2` (`192.168.2.10`) in a single router hop. Neither `spine1` nor `spine2` saw a single packet — that is the payoff of rail-optimized cabling. Meanwhile, **Front-end trace: srv1 → storage** still goes strictly via `fe1`.

> **Think about it:** What would happen if `srv1` had `net.ipv4.conf.all.rp_filter=1` (strict reverse-path filtering) enabled without table 100?

## Part 2 — Cross-rail routing with eBGP

### Why a rail-optimized fabric still needs spines

Rail-local collectives stay inside `leaf1` or `leaf2`, but not every GPU flow stays on one rail. All-to-all exchanges (common in Mixture-of-Experts models) and traffic rerouted around a failed rail link must cross from Rail 0 (`leaf1`) to Rail 1 (`leaf2`) through the spine tier.

Following RFC 7938 §5.2, each leaf runs eBGP in its own ASN (`leaf1` = AS `65001`, `leaf2` = AS `65002`) and peers with every spine in a shared spine ASN (`65100`). Right now, `leaf2` peers with both spines and advertises `192.168.3.0/24` and `192.168.4.0/24`, so `leaf1` learns Rail 1 routes from `spine1`. Check `leaf1`'s BGP summary and routing table:

```on:leaf1
show bgp ipv4 unicast summary
show bgp ipv4 unicast
```

```vendors
ios-xe:
  cmd: show bgp ipv4 unicast summary
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/irg-cr-chap05-show_ip.html
junos:
  cmd: show bgp summary
  doc: https://www.juniper.net/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
eos:
  cmd: show bgp ipv4 unicast summary
  doc: https://www.arista.com/en/um-eos/eos-border-gateway-protocol-bgp
```

Before Task 2, `leaf1` prints:

```text
Neighbor        V         AS   MsgRcvd   MsgSent   TblVer  InQ OutQ  Up/Down State/PfxRcd   PfxSnt Desc
10.0.1.1        4      65100         4         5        2    0    0 00:00:18            2        2 N/A
```

```text
     Network          Next Hop            Metric LocPrf Weight Path
 *>  192.168.3.0/24   10.0.1.1                               0 65100 65002 i
 *>  192.168.4.0/24   10.0.1.1                               0 65100 65002 i
```

Reading the fields:
- `Neighbor` / `AS`: `10.0.1.1` (`spine1`) in AS `65100`; `spine2` (`10.0.2.1`) is missing completely.
- `State/PfxRcd`: a number (`2`) instead of a state name (`Active`/`Connect`) means the session is **Established** and has received 2 prefixes (`192.168.3.0/24` and `192.168.4.0/24`).
- `*>`: `*` means the route is **valid** (nexthop reachable) and `>` means BGP selected it as the **best path**.
- `Path`: `65100 65002 i` shows the `AS_PATH` (originated in `leaf2` AS `65002`, transited `spine1` AS `65100`) and origin code `i` (advertised via a `network` statement).

```show
title: eBGP advertisement across both spines
text: Simulated. Once leaf1 peers with spine2 and advertises Rail 0, leaf2 learns two equal-length paths.
start:
  ports:
    leaf1:eth2: {text: "no BGP peer", tone: warn}
simulate:
  - caption: leaf1 brings up eBGP with spine2 (AS 65100) and advertises Rail 0 prefixes to both spines.
    send:
      - {from: leaf1, to: spine1, label: "UPDATE 192.168.1.0/24", color: "#1c7ed6"}
      - {from: leaf1, to: spine2, label: "UPDATE 192.168.1.0/24", color: "#1c7ed6"}
    ports:
      leaf1:eth2: {text: "Established", tone: ok}
  - caption: Both spines re-advertise Rail 0 to leaf2 with identical AS_PATH 65100 65001.
    send:
      - {from: spine1, to: leaf2, label: "AS 65100 65001", color: "#2b8a3e"}
      - {from: spine2, to: leaf2, label: "AS 65100 65001", color: "#2b8a3e"}
  - caption: Cross-rail traffic from srv1 GPU 0 can now reach srv2 GPU 1 through the spine tier.
    send:
      - {path: [srv1, leaf1, spine1, leaf2, srv2], label: "cross-rail", color: "#e8590c"}
```

**Predict:** `leaf1` already sees `192.168.4.0/24` in its Routing Information Base (RIB) from `spine1`. Why does `ping -I 192.168.1.10 192.168.4.10` still fail before Task 2?

**Task 2.** On `leaf1`, peer with `spine2` (`10.0.2.1`, AS `65100`) and advertise the Rail 0 subnets (`192.168.1.0/24` and `192.168.2.0/24`) into BGP.

```on:leaf1
configure terminal
router bgp 65001
 neighbor 10.0.2.1 remote-as 65100
 address-family ipv4 unicast
  network 192.168.1.0/24
  network 192.168.2.0/24
 exit-address-family
end
show bgp ipv4 unicast summary
```

```vendors
ios-xe:
  cmd: |
    router bgp 65001
     neighbor 10.0.2.1 remote-as 65100
     address-family ipv4 unicast
      network 192.168.1.0 mask 255.255.255.0
      network 192.168.2.0 mask 255.255.255.0
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/configuration/xe-16-9/irg-xe-16-9-book/irg-neighbor-options.html
eos:
  cmd: |
    router bgp 65001
     neighbor 10.0.2.1 remote-as 65100
     network 192.168.1.0/24
     network 192.168.2.0/24
  doc: https://www.arista.com/en/um-eos/eos-border-gateway-protocol-bgp
```

Run **Cross-rail trace: srv1 GPU 0 → srv2 GPU 1** in **Tests** and verify with `show bgp ipv4 unicast 192.168.4.0/24` on `leaf1`.

### What happened

Before Task 2, `leaf1` could forward packets toward `192.168.4.10`, but `leaf2` had no route back to `192.168.1.0/24` because `leaf1` had never advertised Rail 0 — an asymmetric black hole. Advertising `192.168.1.0/24` and `192.168.2.0/24` gave both spines and `leaf2` the return paths, and adding `10.0.2.1` brought up the second spine uplink. Notice that `show bgp ipv4 unicast 192.168.4.0/24` on `leaf1` now shows **two** valid paths (`10.0.1.1` via `spine1` and `10.0.2.1` via `spine2`), both with `AS_PATH 65100 65002`.

> **Think about it:** Why did `spine1` and `spine2` both use AS `65100` instead of two different ASNs? What extra BGP knob would `leaf1` need if `spine1` were AS `65101` and `spine2` were AS `65102`?

## Part 3 — Non-blocking capacity and all-reduce traffic

### Why one active spine cuts uplink capacity in half

Inspect `leaf1`'s FIB for `192.168.4.0/24`:

```on:leaf1
show ip route 192.168.4.0/24
```

Even though BGP knows two equal paths through `spine1` and `spine2`, only **one** nexthop is installed in the FIB (`*>` in BGP, one `*` entry in `show ip route`) because `maximum-paths 1` is configured on both leaves. That turns a 2-downlink, 2-uplink leaf (1:1 non-blocking) into a 2:1 oversubscribed leaf: when `srv1` GPU 0 and `srv2` GPU 0 both send off-rail at once, both streams collide on a single spine uplink while the second spine sits completely idle.

```mermaid
flowchart LR
  subgraph L1["leaf1 (Rail 0)"]
    D1["eth3: srv1 GPU 0"]
    D2["eth4: srv2 GPU 0"]
    U1["eth1 → spine1"]
    U2["eth2 → spine2"]
  end
  D1 --> U1
  D2 --> U1
  D2 -. "Task 3: ECMP" .-> U2
```

```show
title: Non-blocking ECMP across both spines
text: Simulated. With maximum-paths 2, both spines carry cross-rail traffic at 1:1 capacity.
start:
  ports:
    leaf1:eth1: {text: "active", tone: ok}
    leaf1:eth2: {text: "idle (max-paths 1)", tone: warn}
simulate:
  - caption: With maximum-paths 1, both cross-rail flows from leaf1 are forced onto spine1 while spine2 sits idle.
    send:
      - {path: [srv1, leaf1, spine1, leaf2, srv2], label: "flow 1", color: "#e8590c"}
      - {path: [srv2, leaf1, spine1, leaf2, srv1], label: "flow 2", color: "#c92a2a", at: 0.2}
  - caption: Raising maximum-paths to 2 installs both spine1 and spine2 in the FIB.
    ports:
      leaf1:eth2: {text: "active (ECMP)", tone: ok}
    send:
      - {path: [srv1, leaf1, spine1, leaf2, srv2], label: "flow 1 → spine1", color: "#2b8a3e"}
      - {path: [srv2, leaf1, spine2, leaf2, srv1], label: "flow 2 → spine2", color: "#1c7ed6", at: 0.2}
```

**Predict:** After raising `maximum-paths` to `2` on `leaf1` and `leaf2`, how many active nexthops will `show ip route 192.168.4.0/24` display on `leaf1`, and will Rail 0 intra-rail traffic (`srv1` GPU 0 → `srv2` GPU 0) start using the spines?

**Task 3.** Enable ECMP (`maximum-paths 2`) under `address-family ipv4 unicast` on both `leaf1` and `leaf2`.

```on:leaf1
configure terminal
router bgp 65001
 address-family ipv4 unicast
  maximum-paths 2
 exit-address-family
end
show ip route 192.168.4.0/24
```

```on:leaf2
configure terminal
router bgp 65002
 address-family ipv4 unicast
  maximum-paths 2
 exit-address-family
end
show ip route 192.168.1.0/24
```

```vendors
ios-xe:
  cmd: |
    router bgp 65001
     address-family ipv4 unicast
      maximum-paths 2
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/configuration/xe-16-9/irg-xe-16-9-book/irg-neighbor-options.html
eos:
  cmd: |
    router bgp 65001
     maximum-paths 2
  doc: https://www.arista.com/en/um-eos/eos-border-gateway-protocol-bgp
```

`show ip route 192.168.4.0/24` on `leaf1` now prints:

```text
Routing entry for 192.168.4.0/24
  Known via "bgp", distance 20, metric 0, best
  Last update 00:00:41 ago
  * 10.0.1.1, via eth1, weight 1
  * 10.0.2.1, via eth2, weight 1
```

Reading the fields:
- `distance 20`: standard eBGP administrative distance in FRRouting (beats Open Shortest Path First (OSPF) `110` and Internal Border Gateway Protocol (iBGP) `200`).
- `* 10.0.1.1, via eth1, weight 1` and `* 10.0.2.1, via eth2, weight 1`: the leading `*` on **both** lines confirms both nexthops are active in the FIB with equal ECMP weight (`1`).

Now run **Synchronised all-reduce burst (6 s)** and **Dataset copy on front end (6 s)** together in **Tests**, and inspect the Linux kernel FIB on `leaf1`:

```bash on:leaf1
ip route show 192.168.4.0/24
```

Expected kernel FIB output:

```text
192.168.4.0/24 nhid 33 proto bgp metric 20 
	nexthop via 10.0.1.1 dev eth1 weight 1 
	nexthop via 10.0.2.1 dev eth2 weight 1 
```

Here `nhid` is the Linux kernel nexthop group ID programmed by FRR's `zebra` daemon, binding both spine uplinks into one equal-weight multipath group.

### What happened

`show ip route 192.168.4.0/24` on `leaf1` (and `192.168.1.0/24` on `leaf2`) now lists two active equal-cost nexthops: `10.0.1.1` via `eth1` (`spine1`) and `10.0.2.1` via `eth2` (`spine2`). In the kernel FIB, `ip route show` prints a `nexthop` group with both uplinks. Both uplinks now match the two GPU downlinks, giving a 1:1 non-blocking ratio for cross-rail traffic. Meanwhile, the synchronized all-reduce burst stayed completely on Rail 0 (`leaf1`) and Rail 1 (`leaf2`) at 1 hop, untouched by the concurrent front-end dataset transfer on `fe1`.

## Implementation notes

- **FRR eBGP policy default (RFC 8212).** FRRouting 10.4 enables `bgp ebgp-requires-policy` by default, which drops all eBGP updates unless a route-map is attached. The starting configs include `no bgp ebgp-requires-policy` so you can focus on Clos fabric design rather than policy boilerplate.
- **FRR `maximum-paths` default.** FRRouting's default `maximum-paths` is determined at compile time (commonly `64` or `128`, unlike Cisco IOS-XE and Juniper Junos, which default to `1`). This lab explicitly sets `maximum-paths 1` in the starting leaf configs to demonstrate the single-uplink bottleneck before Task 3.
- **Shared spine ASN vs unique spine ASNs.** Because `spine1` and `spine2` share AS `65100`, both paths have identical `AS_PATH` and require only `maximum-paths 2`. If each spine used its own ASN, BGP would also require `bgp bestpath as-path multipath-relax` (RFC 7938 §5.2.3).
- **Hardware vs container data plane.** Real AI clusters run RoCE over 400-gigabit NICs with hardware-offloaded RDMA queues; this lab uses Linux TCP/ICMP flows to make the same rail locality, front-end isolation, and ECMP FIB state observable.

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check ai-cluster-fabrics
```

## Further consideration

1. Suppose `srv1` and `srv2` each had 8 GPUs instead of 2. How many rail leaves would a single-tier rail-optimized pod require, and how many spine uplinks would each leaf need to remain 1:1 non-blocking with 32 servers?
2. If `spine2` fails in a 2-spine non-blocking fabric, the fabric suddenly becomes 2:1 oversubscribed. How does adding more spines (say, 8 spines instead of 2) change the capacity loss from a single spine failure?
3. Why do AI training clusters still pay for a full spine tier if rail-optimized collectives keep most traffic inside a single leaf? Name two traffic patterns that require the spines.
4. In Part 1, you configured `ip rule` per GPU NIC on the host. What happens if a training framework forgets to bind its socket to a specific GPU IP address and lets the kernel pick the source address?

## Reference

- [RFC 7938 §5.2](https://www.rfc-editor.org/rfc/rfc7938#section-5.2): ASN allocation and multipath requirements in large-scale BGP Clos data centers (Parts 2–3)
- [RFC 4271 §9.1](https://www.rfc-editor.org/rfc/rfc4271#section-9.1): BGP decision process and why a single best path is chosen without multipath (Part 3)
- [RFC 8212](https://www.rfc-editor.org/rfc/rfc8212): Default eBGP route propagation behavior without policies (Implementation notes)
- [FRRouting BGP documentation](https://docs.frrouting.org/en/latest/bgp.html): `maximum-paths` and `bgp ebgp-requires-policy` (Parts 2–3)
- [Cisco IOS-XE BGP Command Reference](https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/irg-cr-chap05-show_ip.html): `show bgp ipv4 unicast summary` (Part 2)
- [Juniper Junos BGP Documentation](https://www.juniper.net/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html): `show bgp summary` (Part 2)
- [Arista EOS BGP User Manual](https://www.arista.com/en/um-eos/eos-border-gateway-protocol-bgp): `show bgp ipv4 unicast summary`, `maximum-paths` (Parts 2–3)
