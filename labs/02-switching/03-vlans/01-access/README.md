# One switch, many LANs: access ports

## Scenario

The office from the last series has grown into two departments, Sales and Engineering, with people
from both in each room. They share the same two switches, but they shouldn't share a local area
network (LAN). You'll split them in software with **virtual LANs (VLANs)**. sw1 in room A is already
set up; your job is sw2.

| Node | Department | VLAN | IP address | Plugged into |
|---|---|---|---|---|
| `pc1` | Sales, room A | 10 | `192.168.10.11/24` | sw1 eth1 |
| `pc2` | Engineering, room A | 20 | `192.168.20.12/24` | sw1 eth2 |
| `pc3` | Sales, room B | 10 | `192.168.10.13/24` | sw2 eth1 |
| `pc4` | Engineering, room B | 20 | `192.168.20.14/24` | sw2 eth2 |
| `sw1`, `sw2` | switches | | | joined by sw1 eth3 – sw2 eth3 |

Each department has its own Internet Protocol (IP) subnet: one VLAN, one subnet. Getting *between*
them needs a router, which is a later lab.

## Concepts for this lab

Before configuring ports, understand how a VLAN-aware switch separates traffic internally. For the
full background on Ethernet forwarding and 802.1Q tagging, see `switching-reading-ethernet-vlans`.

**Broadcast domains and why one LAN isn't enough.** On a plain switch, every port sits in one
**broadcast domain**: every Address Resolution Protocol (ARP) request, Dynamic Host Configuration
Protocol (DHCP) discover, and unknown-unicast flood reaches every host. Putting Sales and
Engineering in the same broadcast domain means they share broadcast noise and can sniff each
other's flooded frames or spoof each other's gateways.

**What a VLAN actually does inside the switch.** An Institute of Electrical and Electronics
Engineers (IEEE) 802.1Q **Virtual LAN (VLAN)** partitions one physical switch into multiple
independent logical switches. Internally, the switch assigns a 12-bit VLAN Identifier (VID, `1` to
`4094`) to every frame and maintains a separate Media Access Control (MAC) address table — called
a forwarding database (FDB) — for each VLAN (Independent VLAN Learning, IEEE 802.1Q §8.8.10). A
frame classified into VLAN 10 can *only* be forwarded or flooded to other ports that belong to VLAN
10; broadcasts stop completely at the VLAN boundary.

**Access ports, PVID and Egress Untagged.** A PC or printer does not understand VLAN tags; it sends
and expects ordinary untagged Ethernet frames. A switch port facing an end host is therefore an
**access port** belonging to a single VLAN. Two per-port rules make that invisible to the host:

- **Ingress (`PVID`, Port VLAN ID):** when an untagged frame arrives from the PC, the switch stamps
  it internally with this port's PVID so it is switched inside that VLAN.
- **Egress (`Egress Untagged`):** when a frame in this VLAN leaves the port toward the PC, the
  switch strips any internal VLAN tag so the PC receives a standard Ethernet frame.

**One VLAN, one IP subnet.** Because hosts in different VLANs cannot reach each other directly at
Layer 2, each VLAN maps 1-to-1 to its own IP subnet (here, VLAN 10 = `192.168.10.0/24` for Sales,
VLAN 20 = `192.168.20.0/24` for Engineering).

**Why VLAN 1 must be removed from access ports.** A brand-new VLAN-aware bridge places every port
in default **VLAN 1** (`1 PVID Egress Untagged`). Adding VLAN 10 as `pvid untagged` replaces the
PVID, but unless you explicitly delete VLAN 1 from the port, the port remains a member of VLAN 1
and can still receive VLAN 1 broadcasts. Always remove VLAN 1 when assigning an access port.

## Before you start

- `switching-mac-learning` and `switching-mac-flooding`: learning, flooding and broadcast
  domains.

Open both switches' **Switch** views. The **VLANs** column shows what each port carries. `eth0` is
the lab's management network: ignore it.

## Access ports

A VLAN splits one switch into several separate switches. You give each port a VLAN number, and the
switch only forwards a frame between ports in the same VLAN. Broadcasts, flooding and Media Access
Control (MAC) learning all stay inside it. It's like a building divided into flats: they share the
walls and wiring, but you can't walk from one flat into the next.

A port for an ordinary machine is an **access port**: it belongs to exactly one VLAN. Frames from
the PC arrive unmarked, the switch puts them in the port's VLAN, and the PC never sees a VLAN number.
Linux shows this with two words in `bridge vlan show`:

| Linux says | Meaning | On an access port |
|---|---|---|
| `PVID` (port VLAN ID) | the VLAN an *unmarked* frame arriving here goes into | the port's VLAN |
| `Egress Untagged` | frames of this VLAN leave this port unmarked | the port's VLAN |

Here is sw1, already done (the **VLANs on sw1's ports** test):

```text
port              vlan-id
eth1              10 PVID Egress Untagged      ← pc1, Sales
eth2              20 PVID Egress Untagged      ← pc2, Engineering
eth3              1 PVID Egress Untagged       ← the cable to sw2 (next lab)
                  10
                  20
```

Read `bridge vlan show` one column at a time: `port` is the bridge interface name; `vlan-id` lists
every VLAN allowed on that port (multiple lines for a trunk like `eth3`); `PVID` marks the single
VLAN assigned to incoming untagged frames; and `Egress Untagged` means outgoing frames in that VLAN
leave without an 802.1Q tag (VLANs listed *without* `Egress Untagged`, like `10` and `20` on
`eth3`, leave tagged).

**Predict.** sw2 is straight out of the box: every port is in the default VLAN 1. Once pc3 is in VLAN
10 and pc4 in VLAN 20, will pc1 be able to reach pc3? Will pc2 hear pc1's broadcasts?

**Task 1.** Make sw2's eth1 (pc3) an access port in VLAN 10, and eth2 (pc4) an access port in VLAN
20. Each port gets its new VLAN and leaves VLAN 1.

```bash on:sw2
bridge vlan add dev eth1 vid 10 pvid untagged
bridge vlan del dev eth1 vid 1
bridge vlan add dev eth2 vid 20 pvid untagged
bridge vlan del dev eth2 vid 1
bridge vlan show
```

```vendors
ios-xe:
  cmd: |
    interface GigabitEthernet1/0/1
     switchport mode access
     switchport access vlan 10
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/c9000/lyr2-fwd/vlan/vlan-configuration-guide/configure-vlan.html
junos:
  cmd: |
    set vlans sales vlan-id 10
    set interfaces ge-0/0/1 unit 0 family ethernet-switching interface-mode access vlan members sales
  doc: https://www.juniper.net/documentation/en_US/junos/topics/task/configuration/bridging-vlans-ex-series-cli-els.html
eos:
  cmd: |
    interface Ethernet1
     switchport mode access
     switchport access vlan 10
  doc: https://www.arista.com/en/um-eos/eos-virtual-lans-vlans
```

Run **pc1 pings pc3 (Sales)**. Then open **Capture** on the pc2–sw1 link and run **pc1 sends an ARP
broadcast** (an Address Resolution Protocol request, which goes to everyone).

### What happened

pc2's capture stays empty. pc1 and pc2 share a switch, but pc1's broadcast never reached pc2: VLAN 10
and VLAN 20 are separate broadcast domains.

The ping fails, and that's expected. sw1 sends pc1's frames to sw2 over eth3, but on sw2's side that
cable only carries VLAN 1, so sw2 drops them. Every port a VLAN must cross has to be in that VLAN,
including the ones between switches. That's the next lab.

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check switching-vlans-access
```

## Security lens

- A VLAN is only as separate as the port settings. Anyone who can change a port's VLAN can drop a
  machine into another department's LAN, and nothing on the wire says it happened.
- Notice it: compare `bridge vlan show` with what the port should be, and alert on any change.
- Stop it: control who may change switch config, and use port authentication (IEEE 802.1X, from the
  Institute of Electrical and Electronics Engineers) to give each port its VLAN by who plugs in.

## Further consideration

1. VLANs separate broadcast domains, but every VLAN still crosses the same switches. What can one
   VLAN still do to another (loops, floods, a busy switch processor), and when do you need separate
   hardware?
2. Who should be allowed to change a port's VLAN, and how would you notice a port quietly moved into
   the finance VLAN?

## Reference

- [IEEE 802.1Q-2022](https://standards.ieee.org/ieee/802.1Q/10323/): VLANs and VLAN-aware bridging
- [bridge(8)](https://man7.org/linux/man-pages/man8/bridge.8.html): `bridge vlan add/del/show`,
  `pvid` and `untagged`
- [Linux bridge documentation](https://docs.kernel.org/networking/bridge.html): VLAN filtering
