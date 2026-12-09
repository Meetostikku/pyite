# Routing troubleshooting

## Before you start

Every fault here is one you've met in this module: gateways (`routing-vrrp`), route choice
(`routing-route-selection`), static routes and their next hops (`routing-static`), and tunnels and
packet size (`routing-tunnels`, `routing-ipv6-mtu`).

## Scenario

You look after the routers of a company with a head office and one branch. At the head office,
PCs such as `h1` sit on one Local Area Network (LAN) with two gateways, `r1` and `r2`, sharing the
address `192.168.1.1` with the Virtual Router Redundancy Protocol (VRRP). They connect to the core
router `r3`, which serves the server LAN (`h2`), and to the internet edge `r4`. The branch (`h3`,
behind `r6`) reaches the head office through a Generic Routing Encapsulation (GRE) tunnel from `r4`
to `r6`, across an Internet Service Provider (ISP) router, `r5`.

Inside the head office, the routers run Open Shortest Path First (OSPF). Four tickets are waiting:

1. **Ticket 1, the network monitor:** "Both head office gateways report themselves as master. The
   switch logs the gateway's Media Access Control (MAC) address moving between two ports."
2. **Ticket 2, head office users:** "Since last week's change, everything to the server has an
   extra hop in traceroute."
3. **Ticket 3, the branch manager:** "Since the internet edge router was replaced, nobody at the
   head office can reach us, and we can't reach them."
4. **Ticket 4, the branch manager, later:** "The server's home page loads, but downloading a file
   from it just hangs."

You manage `r1`, `r2`, `r3`, `r4` and `r6`. `r5` belongs to the ISP: you can read it, but the ISP
won't change it for you. One fault may hide another, so you may not see a ticket clearly until an
earlier one is fixed.

| Node | Role | Addresses |
|---|---|---|
| `h1` | head office PC | `192.168.1.10/24`, gateway `192.168.1.1` |
| `r1` | gateway A, FRRouting (FRR) | eth1 `192.168.1.2/24`, eth2 `10.0.13.0/31` → r3 |
| `r2` | gateway B, FRR | eth1 `192.168.1.3/24`, eth2 `10.0.23.0/31` → r3 |
| `r3` | core, Nokia SR Linux | e1-1 `10.0.13.1/31`, e1-2 `10.0.23.1/31`, e1-3 `10.0.34.0/31` → r4, e1-4 `192.168.2.1/24` |
| `h2` | server | `192.168.2.10/24`, a small home page and the file `/big` (200 kB) on port 80 |
| `r4` | internet edge, FRR | eth1 `10.0.34.1/31`, eth2 `10.0.45.0/31` (public), gre1 `10.0.100.0/31` |
| `r5` | ISP, FRR (not yours) | eth1 `10.0.45.1/31`, eth2 `10.0.56.0/31` |
| `r6` | branch router, FRR | eth1 `10.0.56.1/31` (public), eth2 `192.168.3.1/24`, gre1 `10.0.100.1/31` |
| `h3` | branch PC | `192.168.3.10/24`, gateway `.1` |

The design: `r1` is the preferred gateway (VRRP priority 200, `r2` 100). `r1` keeps a backup route
to the server LAN across the LAN through `r2`, for when its own uplink fails. `r4` reaches the
branch's public address through the ISP, and the branch LAN through the tunnel.

## Concepts for this lab

This final lab brings together the core routing mechanisms from this module. Rather than guessing from configuration files, apply the **follow-the-packet** method at every hop, separating control-plane state from data-plane forwarding.

### 1. Structured troubleshooting methodology

Configuration expresses operator intent; operational state (`show` output, kernel tables, and packet captures) reveals what the router is actually doing. A reliable diagnostic loop has five steps:

1. **Reproduce from the affected host:** confirm the exact symptom (`ping`, `traceroute`, `curl`) and note whether failures affect all packets or only specific sizes or directions.
2. **Verify Layer 2 and first-hop delivery:** confirm the host's default gateway and Address Resolution Protocol (ARP) cache (`ip neigh`) before inspecting upstream routers.
3. **Trace hop by hop through the Routing Information Base (RIB) and Forwarding Information Base (FIB):** at each router along the path, inspect which route is active (`best` and `*` in FRR, `Active: True` in SR Linux), not merely which lines exist in `show running-config`.
4. **Check both directions:** Internet Protocol (IP) routing is stateless and hop-by-hop; a working forward path still fails if the return path drops or detours replies.
5. **Change one variable and re-verify:** form a falsifiable hypothesis, apply one targeted change, and re-test from the host to confirm the symptom cleared.

<details class="deeper"><summary>Going deeper: how strong is each piece of evidence?</summary>

Not all evidence is equal. From weakest to strongest:

1. **Configuration** says what someone asked for. It can be correct and still not be in effect: the router may have rejected part of it, or be waiting for something it depends on.
2. **Control-plane state** (`show` commands) says what the router has decided: which neighbours it has, which routes it chose. It's what the routing software believes.
3. **Forwarding state** (`ip route`, `ip neigh`, the FIB) says what the forwarding plane will actually do with the next packet. On FRR this is the Linux kernel, and it usually agrees with `show ip route`, but not always.
4. **Packets** (`tcpdump`, counters) show what really happened on the wire. A capture on the ingress and egress interfaces of one router settles any argument about that router.

Two habits make the method faster. **Split the path in half**: if a test from the middle of the path works, the fault is in the other half, so a long path takes a few tests rather than one per hop. **Write down each test and its result** before changing anything: when one fault hides another, the log shows which symptom belonged to which fault. And after a fix, rerun the original test from the user's host, not only the check that led you to the fault.

</details>

### 2. First-hop redundancy with VRRP

End hosts hold a single default gateway IP and cache its Media Access Control (MAC) address via ARP. **Virtual Router Redundancy Protocol (VRRP)** (Request for Comments (RFC) 9568) lets two or more routers on a Local Area Network (LAN) share a virtual gateway IP and a deterministic virtual MAC (`00:00:5e:00:01:{VRID}` for IPv4, RFC 9568 §7.3).

One router—the **Master** (Active Router)—answers ARP for the virtual IP, forwards host traffic, and transmits periodic multicast advertisements (`224.0.0.18`, Internet Protocol (IP) protocol `112`, Time to Live (TTL) `255`). Peer routers remain in **Backup** state as long as they receive valid advertisements from a Master with equal or higher priority (`1–254`, default `100`). If the Master stops advertising for `Master_Down_Interval` (`3 × Master_Adver_Interval + Skew_Time`), a Backup transitions to Master and broadcasts a Gratuitous ARP so LAN switches move the virtual MAC to its port.

### 3. Route selection, RIB vs FIB, and next-hop tracking

Every router separates its **Routing Information Base (RIB)** (all candidate routes from connected interfaces, static configuration, and dynamic protocols) from its **Forwarding Information Base (FIB)** (only the winning, fully resolved routes programmed into the forwarding plane). When multiple routes cover a destination IP, the winner is chosen in this order (RFC 1812 §5.2.4.3 describes the longest match; §5.2.4.4 leaves the preference between routing sources to each vendor):

1. **Longest-Prefix Match (LPM):** the most specific mask length always wins, regardless of source.
2. **Administrative Distance (AD) / route preference:** breaks ties only between different sources for the **exact same prefix and mask** (lowest wins: on FRR, connected `0`, static `1`, external Border Gateway Protocol (eBGP) `20`, OSPF `110`, Intermediate System to Intermediate System (IS-IS) `115`, internal BGP (iBGP) `200`; on SR Linux, local `0`, static `5`, OSPF internal `10`, OSPF external `150`, BGP `170`).
3. **Protocol metric:** breaks ties within the same source; equal-cost ties install together as Equal-Cost Multi-Path (ECMP).

Before a static or dynamic route can enter the FIB, its next hop must resolve to a reachable path. FRR's `zebra` daemon tracks every configured next hop via **Next-Hop Tracking (NHT)** (`show ip nht`): if a next hop is unresolved, the route stays out of the RIB and FIB even though it appears in `show running-config`.

### 4. Encapsulated tunnels and Path MTU Discovery (PMTUD)

A **Generic Routing Encapsulation (GRE)** tunnel (RFC 2784) separates forwarding into two independent layers: the **overlay** (inner customer packets routed into the `gre` interface) and the **underlay** (outer IPv4 packets, protocol `47`, routed across the transit network between tunnel endpoints). Forwarding across a tunnel requires both layers to resolve—an overlay route into the tunnel and an underlay route to the remote endpoint's public address.

Encapsulation prepends **24 bytes** (20-byte outer IPv4 header + 4-byte GRE header) to every inner packet, shrinking the effective Maximum Transmission Unit (MTU) along the path. Under **Path MTU Discovery (PMTUD)** (RFC 1191), Transmission Control Protocol (TCP) senders set the Don't Fragment (DF) bit on full-size segments; any router whose outgoing link cannot fit a packet drops it and returns Internet Control Message Protocol (ICMP) Type 3 Code 4 (*Fragmentation Needed*) carrying the smaller MTU so the sender lowers its Maximum Segment Size (MSS). When that ICMP feedback fails to reach the sender, small packets (such as TCP handshakes and short replies) succeed while full-MTU data transfers stall—a **PMTUD black hole** (RFC 2923).

## How to work a ticket

Start where the user is and follow the packet one router at a time. At each router, ask what it
believes, not what it was told:

```mermaid
flowchart TD
  A["Does traffic leave the user's PC<br/>to the right gateway?"] -->|no| A1["gateway (VRRP)"]
  A -->|yes| B["At each router: is there<br/>a route, and is it the one in use?"]
  B -->|no route| B1["configured but not in the table?<br/>check its next hop"]
  B -->|wrong one| B2["compare distances"]
  B -->|yes| C["Do small packets work<br/>but large ones don't?"]
  C -->|yes| C1["packet size on the path"]
```

| Question | Command | Where |
|---|---|---|
| Who is the gateway, and do the gateways agree? | `show vrrp`, `show vrrp summary` | `r1`, `r2` |
| Which MAC answers for the gateway? | `ip neigh` | `h1` |
| Which route is used, and which are only known? | `show ip route <prefix>` | FRR routers |
| | `show network-instance default route-table ipv4-unicast prefix <prefix>` | `r3` |
| Is what I configured actually in the table? | `show running-config` against `show ip route` | FRR routers |
| Can the router reach each static route's next hop? | `show ip nht` | FRR routers |
| Where does the path stop? | `traceroute -n -q1 -w1 <address>` | any host |
| What's the biggest packet that gets through? | `ping -c2 -W1 -M do -s <size> <address>` | any host |
| What size is each link and tunnel? | `ip link show` | FRR routers, in their Linux shell |

### What healthy output looks like

You can only spot a bad answer if you know a good one. Here is a healthy VRRP pair on another LAN,
group 7:

```text
gw-a# show vrrp summary
 Interface   VRID   Priority   IPv4   IPv6   State (v4)   State (v6)
 eth1        7      150        1      0      Master       ...
gw-b# show vrrp summary
 eth1        7      100        1      0      Backup       ...
```

A route that is known but not used has no `best` and no `*`. FRR lists every source for a prefix,
and the lowest distance wins:

```text
Routing entry for 172.16.5.0/24
  Known via "ospf", distance 110, metric 20, best
  * 10.9.9.1, via eth2, weight 1
Routing entry for 172.16.5.0/24
  Known via "static", distance 200, metric 0
    10.9.8.1, via eth1, weight 1
```

And a healthy next-hop check, where every static route's next hop is reachable:

```text
r9# show ip nht
10.9.8.1
 resolved via connected, prefix 10.9.8.0/31
```

| You see | It means |
|---|---|
| both gateways `Master` for one group | each is missing the other's adverts: check what each one sends and receives |
| a route in `show running-config` that `show ip route` doesn't list | its next hop is unreachable, so it was never installed |
| `unresolved` in `show ip nht` | no route to that next hop |
| a backup route marked `best` while the main route is listed | compare the distance of every source for that prefix |
| `ping -s 500` works, `ping -M do -s 1400` gets no answer and no error | a large packet is dropped somewhere, and nobody says so |

Change one thing at a time, then test again from the user's PC.

## Part 1 — Ticket 1: two masters

```mermaid
flowchart TD
  H["h1"] --> S["sw1"]
  S --> A["r1: priority 200"]
  S --> B["r2: priority 100"]
```

```on:r1
show vrrp
```

```on:r2
show vrrp
```

```bash on:h1
ip neigh show 192.168.1.1
```

**Predict:** two routers in one VRRP group each send an advert every second. If both are master,
are their adverts reaching each other? If they are, why would a router ignore them?

**Task 1.** Make the head office have exactly one master gateway, as designed.

## Part 2 — Ticket 2: the extra hop

```mermaid
flowchart TD
  H["h1"] --> G["gateway 192.168.1.1"] --> C["r3 core"] --> S["h2 server"]
```

```bash on:h1
traceroute -n -q1 -w1 192.168.2.10
```

```on:r1
show ip route 192.168.2.0/24
```

**Predict:** hop 2 of the traceroute is a head office address. Which router is that, and why would
`r1` hand the packet to it instead of to the core?

**Task 2.** Make `r1` send traffic for the server straight to `r3`, while keeping its backup route
for when the uplink fails.

## Part 3 — Ticket 3: no way to the branch

```mermaid
flowchart TD
  H["h1"] --> C["r3"] --> E["r4"]
  E -->|"gre1, inside"| B["r6"]
  E -->|"eth2, outside"| I["r5 (ISP)"] --> B
  B --> P["h3"]
```

```bash on:h1
traceroute -n -q1 -w1 -m8 192.168.3.10
```

```on:r4
show ip route 192.168.3.0/24
show running-config
```

**Predict:** the traceroute stops at `r4`, and `r4` has a route to the branch LAN through the
tunnel. What does the tunnel itself need, outside the tunnel, to carry anything?

**Task 3.** Make `h1` reach `h3`.

## Part 4 — Ticket 4: small works, large hangs

```mermaid
flowchart TD
  S["h2 server"] --> C["r3"] --> E["r4: into the tunnel"] --> I["r5 (ISP)"] --> B["r6: out of the tunnel"] --> P["h3"]
```

Run **h3: small page from the server** and **h3: 200 kB download from the server** in the
**Tests** panel. Then find the largest packet that gets through, in each direction:

```bash on:h3
ping -c2 -W1 -M do -s 1300 192.168.2.10
ping -c2 -W1 -M do -s 1400 192.168.2.10
```

```bash on:h2
ping -c2 -W1 -M do -s 1300 192.168.3.10
ping -c2 -W1 -M do -s 1400 192.168.3.10
```

```bash on:r4
ip link show gre1
```

```bash on:r6
ip link show gre1
```

**Predict:** a download sends full-size packets from `h2` towards `h3`. Which router should tell
`h2` "that's too big", and does `h2` ever hear it?

**Task 4.** Make the branch able to download the whole file, using only the routers you manage.

**Close the tickets:** for each one, write a sentence for the user and a sentence for the team:
what was wrong, on which router, and what check would have caught it before a user did.

## Implementation notes

- `r1`, `r2`, `r4`, `r5` and `r6` are FRR: `configure terminal` … `end`. Their Linux shell (`bash
  on:` blocks, or `labctl exec --shell`) has `ip`, `ping` and `tcpdump`. `r3` is SR Linux:
  `enter candidate`, your changes, `commit now`.
- FRR's VRRP needs a macvlan interface per group (`vrrp4-1`), made when the lab starts, as in
  `routing-vrrp`.
- On the FRR routers, the management network's default route is removed at boot, so a route can
  only use the lab's own links.
- After a size change, a host may remember the old path size for a few minutes. If a test still
  fails after your fix, try again; `ip route flush cache` on the host clears its memory.

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check routing-troubleshooting
```

## Further consideration

1. Ticket 1 had no user complaint. Which alarm would catch two masters, and which would catch a
   gateway that is master but can't reach the core?
2. Ticket 3 came from a router replacement. Write the three checks you'd run on a replaced edge
   router before you hand it back to the users.
3. In Ticket 4 you fixed the size on your own router. What else could have fixed it, on the hosts
   or on the traffic itself, and which would you pick for a branch with a hundred PCs?
4. Which of these four faults would a monitoring system that only pings every router have caught?

## Reference

- [RFC 9568](https://www.rfc-editor.org/rfc/rfc9568): VRRPv3, advertisements, and master election
- [RFC 1812 §5.2.4.3–5.2.4.4](https://www.rfc-editor.org/rfc/rfc1812#section-5.2.4.3): longest match and pruning (§5.2.4.3); administrative preference between sources (§5.2.4.4)
- [FRR: static routes](https://docs.frrouting.org/en/latest/static.html): static routes, administrative distance, and next hops
- [FRR: zebra](https://docs.frrouting.org/en/latest/zebra.html): `show ip nht` and next-hop tracking
- [RFC 2784](https://www.rfc-editor.org/rfc/rfc2784): Generic Routing Encapsulation (GRE)
- [RFC 1191](https://www.rfc-editor.org/rfc/rfc1191): Path MTU Discovery and "fragmentation needed" messages
- [RFC 2923 §2.1](https://www.rfc-editor.org/rfc/rfc2923#section-2.1): PMTUD black-hole detection when "fragmentation needed" never arrives
