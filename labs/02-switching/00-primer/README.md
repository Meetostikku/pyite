# Switching basics

A switch is the box that joins the hosts in one room, floor or rack into a local area network
(LAN). It looks simple: frames in, frames out. This module opens it up. You'll watch a switch learn,
cut it into several LANs, join those LANs with a router, stop cables from forming loops, bundle
cables together and defend it against hosts that lie. This lesson gives you the ideas first, with
no commands.

## How a switch learns

A switch has a **MAC table**, also called its forwarding database: a list of which Media Access
Control (MAC) address lives behind which port. Nobody types it in. The switch fills it by reading
the **source** address of every frame that arrives. A frame from `aa:00:00:00:00:01` on port
`eth1` means that host is down `eth1`.

To forward, the switch looks up the **destination** address. If it's in the table, the frame goes
out of that one port and no other. It's like a new receptionist who learns where everybody sits by
noticing which corridor each person walks in from.

| MAC address | Port | Age |
|---|---|---|
| `aa:00:00:00:00:01` | `eth1` | 12 s |
| `aa:00:00:00:00:02` | `eth2` | 40 s |
| `aa:00:00:00:00:03` | `eth3` | 3 s |

```mermaid
flowchart TD
  A["frame arrives on a port"] --> B["learn: source MAC<br/>is behind this port"]
  B --> C{"destination<br/>in the table?"}
  C -- yes --> D["send out of<br/>that port only"]
  C -- "no, or broadcast" --> E["flood: send out of<br/>every other port"]
```

## Flooding and forgetting

When the destination isn't in the table yet, the switch can't know where it is, so it **floods**:
it sends the frame out of every port except the one it came in on. A **broadcast**, sent to
`ff:ff:ff:ff:ff:ff`, is always flooded, because it's meant for everyone. The reply then teaches the
switch where the other host is, and the next frame goes out of one port only.

The set of hosts a broadcast reaches is the **broadcast domain**, and it's exactly one LAN. Every
Address Resolution Protocol (ARP) question and every address request from a new laptop is heard by
all of it.

Entries also expire. If a switch hears nothing from an address for a while, often 300 seconds, it
**ages** the entry out. That keeps the table small and lets a laptop move to another port without
being sent to the wrong one for ever. A host that never talks is never learned, so frames for it
are flooded every time.

## VLANs: one switch, many LANs

Sales and Engineering share one switch, but you'd rather they didn't share a LAN: their broadcasts
reach each other, and a curious PC can see the other team's traffic. Buying a second switch for
every team doesn't scale.

A **Virtual LAN (VLAN)** cuts one switch into several LANs in software. Each port is given a VLAN
number, and the switch keeps a separate MAC table for each one. A frame from a port in VLAN 10 can
only leave by other ports in VLAN 10; broadcasts stay inside it too. It's like one office building
with several companies on separate floors, sharing the lifts but not the post room.

A port that belongs to one VLAN and leads to one host is an **access port**. The host has no idea
VLANs exist: it sends ordinary frames, and the switch knows which VLAN they belong to from the port.

| Port | Leads to | VLAN |
|---|---|---|
| `eth1` | `pc1`, Sales | 10 |
| `eth2` | `pc2`, Engineering | 20 |
| `eth3` | `sw2` | trunk: 10 and 20 |

## Trunks: many VLANs on one cable

Two switches each carry VLANs 10 and 20. One cable per VLAN between them would run out of ports
fast. A **trunk** carries every VLAN over one cable, and marks each frame with its VLAN as it goes.
The standard for the mark is 802.1Q: a 4-byte **tag** slipped into the Ethernet header, after the
source address, holding a 12-bit VLAN number (1 to 4094).

```mermaid
block-beta
  columns 5
  D["destination<br/>MAC"] S["source<br/>MAC"] T["802.1Q tag<br/>VLAN 10"] Y["type"] P["packet"]
```

The receiving switch reads the tag, removes it and sends the frame on in that VLAN. One VLAN on a
trunk may travel **untagged**: the **native VLAN**. Both ends must agree which one it is. If they
don't, frames sent untagged in VLAN 1 at one end land in VLAN 99 at the other, and two LANs leak
into each other.

## Between VLANs: a router

VLANs are separate LANs, so a host in VLAN 10 sending to VLAN 20 finds the destination is **far**,
and hands the Internet Protocol (IP)
packet to its gateway, exactly as in the basics module. Something has to be that
gateway, with one address in each VLAN.

Two common ways. **Router on a stick**: one router port on a trunk, split into a logical
**subinterface** per VLAN, each with its VLAN's gateway address. Or route inside the switch itself:
a virtual router port per VLAN, called Integrated Routing and Bridging (IRB) on some vendors and a
Switched Virtual Interface (SVI) on others. Both do the same job; the second avoids sending every
packet up and down one cable.

```mermaid
flowchart TD
  P1["pc1, VLAN 10<br/>192.168.10.11"] --> SW["switch"]
  P2["pc2, VLAN 20<br/>192.168.20.12"] --> SW
  SW -->|"trunk: 10, 20"| R["router<br/>.10.1 and .20.1"]
```

## Loops, and why they melt a LAN

People add a second cable between switches so one failure doesn't cut the network. But two paths
make a **loop**, and Ethernet has no defence against one. A frame carries no counter that runs out,
so a broadcast that goes round the loop is copied at every switch and keeps circling, faster and
faster, until the links are full. That's a **broadcast storm**, and it takes the whole LAN down in
seconds. MAC tables thrash too, as the same source appears on two ports at once.

```mermaid
flowchart TD
  S1["sw1"] --- S2["sw2"]
  S2 --- S3["sw3"]
  S3 --- S1
```

## Spanning tree: agree on a tree

The Spanning Tree Protocol (STP) keeps the spare cables but switches them off until they're needed.
The switches exchange messages called Bridge Protocol Data Units (BPDUs) and agree on a tree: one
path between any two switches, with every extra link **blocked**.

1. **Elect a root.** Each switch has a **bridge ID**: a priority (32768 by default), then its MAC
   address. The lowest wins and becomes the **root bridge**, the trunk of the tree.
2. **Pick each switch's best way to the root.** That port is its **root port**. The cost of a path
   adds up per link, and faster links cost less.
3. **Pick one sender per link.** On each link, the end closer to the root is the **designated
   port**. Any port left over is an **alternate**, and blocks.

The original standard, 802.1D, waits about 30 seconds before a port forwards, to be sure no loop
forms. The Rapid Spanning Tree Protocol (RSTP) settles in a second or two by having neighbours
agree directly. Ports that lead to a single PC are marked **edge ports**: a PC can't make a loop,
so they forward at once. **BPDU guard** shuts an edge port if a switch appears on it; **root guard**
stops a port's neighbour from becoming the root.

## Two cables, one link: LACP

Spanning tree keeps a second cable idle, which wastes it. A **Link Aggregation Group (LAG)** bundles
several cables into one logical link, so both carry traffic, and spanning tree sees a single link
and blocks nothing. The two ends agree on the bundle with the Link Aggregation Control Protocol
(LACP), which also notices when a cable in it fails.

A LAG doesn't split one conversation across its cables, because that would reorder packets. It
**hashes** each flow, from its addresses and ports, onto one member. Many flows spread out; one big
download still uses one cable. It's like a supermarket with four tills: more customers get served,
but each customer still queues at one till.

Next to it in the labs is the Link Layer Discovery Protocol (LLDP): each device tells its neighbours
its name and the port they're plugged into. It's how you check a cable goes where the diagram says.

## Layer 2 security: hosts that lie

A switch trusts what hosts tell it: their source MAC, their Dynamic Host Configuration Protocol
(DHCP) answers, their ARP replies. An attacker on any access port can abuse that trust. Each attack
has a defence the switch can enforce:

| Attack | What the attacker does | Defence |
|---|---|---|
| MAC flooding | sends frames from thousands of made-up MACs until the table is full and the switch floods everything | **port security**: a limit on MACs per port |
| Rogue DHCP | answers new laptops' DHCP requests with itself as the gateway | **DHCP snooping**: only trusted ports may answer |
| ARP spoofing | tells a host "the gateway's IP address is at my MAC" | **ARP inspection**: replies must match a known binding |
| Broadcast storm | floods broadcasts, on purpose or by a loop | **storm control**: a rate limit per port |

Several of these need a hardware switch, not the Linux bridges in the labs, so the labs simulate
them step by step on the topology.

## Check your understanding

1. A switch has just been powered on. `pc1` sends a frame to `pc2`. What does the switch learn, and
   where does the frame go?

   <details class="deeper"><summary>Answer</summary>

   It learns `pc1`'s MAC address on the port the frame came in on. `pc2` isn't in the table yet, so
   the frame is flooded out of every other port. `pc2`'s reply teaches the switch where `pc2` is.

   </details>

2. `pc1` is in VLAN 10 and `pc2` in VLAN 20, on the same switch. Does an ARP broadcast from `pc1`
   reach `pc2`?

   <details class="deeper"><summary>Answer</summary>

   No. Each VLAN is its own broadcast domain. To reach `pc2`, `pc1` sends to its gateway, a router
   with an address in both VLANs.

   </details>

3. Three switches are cabled in a triangle, all with priority 32768. Which becomes the root, and how
   many links end up blocked?

   <details class="deeper"><summary>Answer</summary>

   The one with the lowest MAC address, because the priorities tie. One link is blocked at one end:
   a triangle has three links and a tree joining three switches needs two.

   </details>

4. Two 1-gigabit cables form a LAG. Can one file copy reach 2 gigabits per second?

   <details class="deeper"><summary>Answer</summary>

   Usually not. The whole flow hashes onto one member, so it's limited to that cable. Many flows
   together can use both.

   </details>

## Where you'll see this

- `switching-reading-ethernet-vlans`: deep dive on Ethernet frames, FDB learning/flooding/ageing,
  802.1Q tags, native VLANs and inter-VLAN routing.
- `switching-mac-learning`, `switching-mac-flooding`, `switching-mac-ageing`: the MAC table, flooding
  and ageing.
- `switching-vlans-access`, `switching-vlans-trunks`, `switching-vlans-native`: access ports,
  802.1Q tags and the native VLAN.
- `switching-inter-vlan-routing-gateway`, `switching-inter-vlan-routing-router-on-a-stick`,
  `switching-inter-vlan-routing-irb`: a gateway per VLAN, subinterfaces and IRB.
- `switching-reading-spanning-tree`: deep dive on broadcast storms, BPDU fields, STP tie-breakers,
  RSTP sync and spanning tree guards.
- `switching-spanning-tree-root`, `switching-spanning-tree-costs`, `switching-spanning-tree-guards`:
  root election, port roles, RSTP and the guards.
- `switching-reading-lacp-lldp`: deep dive on LACP negotiation, state flags, per-flow hashing and
  LLDP fields.
- `switching-lacp-lldp-lag`, `switching-lacp-lldp-hashing`, `switching-lacp-lldp-lldp`: LAGs,
  hashing and LLDP.
- `switching-reading-l2-security`: deep dive on MAC flooding, rogue DHCP, ARP spoofing, RA-Guard
  and storm control.
- `switching-l2-security-port-security`, `switching-l2-security-dhcp-snooping`,
  `switching-l2-security-arp-inspection`: the attacks and their defences.
- `switching-troubleshooting`: the module's troubleshooting capstone, where you find faults with these tools yourself.
