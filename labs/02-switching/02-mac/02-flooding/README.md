# Flooding, and a machine that never talks

## Scenario

Every machine has a Media Access Control (MAC) address and an Internet Protocol (IP) address on one
local area network (LAN). The switches have learned pc1 and pc3 from the last lab's ping. pc4 is a log recorder: pc3 sends it
log lines, and it never sends anything back. In this lab you find out where those log lines go, and
stop them leaking to the whole office.

| Node | Role | MAC address | IP address | Plugged into |
|---|---|---|---|---|
| `pc1`, `pc2` | PCs, room A | `…:11`, `…:12` | `192.168.1.11`, `.12` | sw1 eth1, eth2 |
| `pc3` | PC, room B | `02:00:00:00:00:13` | `192.168.1.13/24` | sw2 eth1 |
| `pc4` | log recorder, room B | `02:00:00:00:00:14` | `192.168.1.14/24` | sw2 eth2 |

## Concepts for this lab

In `switching-mac-learning`, you saw a switch learn source Media Access Control (MAC) addresses
into its forwarding database (FDB) and forward known unicast frames out of one port (see
`switching-reading-ethernet-vlans` for the full walkthrough). This lab focuses on what happens when
the switch has *no* entry for the destination — and how static entries override learning.

**Broadcast vs unknown unicast vs known unicast.** A switch treats Ethernet destinations in three
distinct ways (Institute of Electrical and Electronics Engineers (IEEE) 802.1Q §8.6):

- **Broadcast (`ff:ff:ff:ff:ff:ff`):** always flooded out of every port except the ingress port.
  The set of ports that receive a broadcast defines one **broadcast domain** — here, all four PCs
  across both `sw1` and `sw2`.
- **Unknown unicast:** a normal unicast destination MAC that is not currently in the FDB. The
  switch cannot drop it (the host may simply not have spoken recently), so it floods the frame out
  of every other port just like a broadcast.
- **Known unicast:** a destination MAC present in the FDB. The switch forwards the frame out of
  that single egress port only.

**Why quiet hosts leak traffic.** Because a switch only learns from *source* MAC addresses, a
receive-only host — such as a User Datagram Protocol (UDP) syslog collector, a passive monitoring
appliance, or a one-way backup receiver — never transmits frames. Its MAC never enters the FDB, so
every unicast frame addressed to it is flooded as unknown unicast across the entire broadcast
domain. Other hosts' network cards discard frames not addressed to them in normal mode, but any
host running a packet capture (promiscuous mode) can read the flooded frames right off its own wire.

**Static FDB entries.** To stop unknown unicast flooding without making a quiet device speak, an
operator can install a **static** FDB entry pinning `MAC -> port` by hand. A static entry never
ages out and is never overwritten by dynamic learning — which stops the leak immediately, at the
cost of manual maintenance if the device ever moves to another port.

## Before you start

- `switching-mac-learning`: how a switch learns from source addresses.

Keep both **Switch** views open.

## When a switch doesn't know

When a switch doesn't know where a destination is, it can't drop the frame: the machine might be out
there. So it sends a copy out of **every port except the one the frame came in on**. That's called
flooding. It always gets the frame there, at the cost of sending it everywhere else too.

| The destination is… | Example | What the switch does |
|---|---|---|
| broadcast (`ff:ff:ff:ff:ff:ff`) | pc1's "who has .13?" Address Resolution Protocol (ARP) request | always floods |
| a MAC it hasn't learned (unknown unicast) | the first frame to a quiet machine | floods, until the machine sends something |
| a MAC it has learned | pc1's ping to pc3 after the ARP | sends it out of one port only |

All the machines a broadcast reaches make up one **broadcast domain**. Here that's all four, across
both switches. (Splitting one switch into several broadcast domains is what virtual LANs do: the
next series.)

pc3 sends pc4 its logs over syslog, on User Datagram Protocol (UDP) port 514. UDP needs no replies,
and pc3 already knows pc4's MAC, so pc4 sends nothing at all.

**Predict.** Which links carry pc3's log lines? Will pc1 see them?

```show
title: A frame for a machine nobody has heard from
text: Neither switch has ever seen a frame from pc4, so every log line is flooded to the whole LAN.
simulate:
  - {path: [pc3, sw2, pc4], label: "syslog → ...:14", color: "#e8590c"}
  - {path: [pc3, sw2, sw1, pc1], label: "syslog → ...:14", color: "#e8590c"}
  - {path: [pc3, sw2, sw1, pc2], label: "syslog → ...:14", color: "#e8590c"}
```

Open **Capture** on the pc1–sw1 link with the filter `udp port 514`, then run the test **pc3 sends
five log lines to the recorder**.

```text
1 0.000000000 192.168.1.13 → 192.168.1.14 Syslog 62 USER.INFO: pc3: log line 1
2 1.006545725 192.168.1.13 → 192.168.1.14 Syslog 62 USER.INFO: pc3: log line 2
```

Look at the fields in that capture line: `192.168.1.13 → 192.168.1.14` confirms the IP destination
is `pc4`, not `pc1` and not a broadcast; `Syslog` is UDP port 514; `62` is the captured frame length
in bytes; and `USER.INFO: pc3: log line 1` is the cleartext syslog message payload.

pc1 receives logs addressed to pc4 (pick a packet to see its Ethernet header). pc1's network card
throws them away, but they crossed pc1's cable, so anyone capturing there can read them. Real
networks hit this with backup servers and monitoring tools that only receive.

**Task 1.** Tell sw2 where pc4 is, with a **static** entry: one you add by hand, which the switch
never learns over and never ages out.

```bash on:sw2
bridge fdb replace 02:00:00:00:00:14 dev eth2 master static
```

```vendors
ios-xe:
  cmd: mac address-table static 0200.0000.0014 vlan 1 interface GigabitEthernet1/0/2
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/c9000/lyr2-fwd/cdp-lldp-mac-udld/cdp-lldp-mac-udld-configuration-guide/c-configure-mac.html
eos:
  cmd: mac address-table static 0200.0000.0014 vlan 1 interface Ethernet2
  doc: https://www.arista.com/en/um-eos/eos-data-transfer
```

Run the log test again with the capture still open, then **What the recorder received**.

### What happened

The capture stays empty, and the recorder still got all ten lines. sw2 now finds
`02:00:00:00:00:14` on eth2 and sends each frame out of that one port. sw1 never sees them.

The fix has a cost: if someone moves pc4 to another port, sw2 keeps sending its logs to the old one.
The other fix is to make the quiet machine speak now and then, so the switches learn it.

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check switching-mac-flooding
```

## Security lens

- Flooding hands traffic to every port. Anyone who can capture on one can read what others send to
  a quiet machine, as you just did.
- Notice it: capture on an access port with `not ether host <its own MAC> and not broadcast`; there
  should be almost nothing.
- Stop it: static entries for machines that only receive, or block unknown-unicast flooding to
  ports that don't need it (`bridge link set dev eth1 flood off` on Linux).

## Further consideration

1. Unknown unicast flooding is invisible until someone captures on the wrong port. How would you
   detect it across a large campus without capturing everywhere?
2. Static entries fix a silent host but go stale when it moves. When is that trade worth it, and how
   would you keep them correct for years?

## Reference

- [IEEE 802.1Q-2022](https://standards.ieee.org/ieee/802.1Q/10323/): §8.8 the filtering database,
  static entries
- [bridge(8)](https://man7.org/linux/man-pages/man8/bridge.8.html): `bridge fdb add … static`,
  `bridge link set … flood`
