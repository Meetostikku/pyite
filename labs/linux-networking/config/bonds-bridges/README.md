# A bond and a bridge

## Before you start

- `hostnet-config-netplan-networkd`: `srv1`'s netplan file and networkd; this lab adds a second file.
- `switching-mac-learning`: how a switch learns Media Access Control (MAC) addresses, which a Linux bridge does too.
- `switching-lacp-lldp-lag`: link aggregation from the switch's side.

## Scenario

`srv1` is going to host virtual machines. It has two spare ports, `eth3` and `eth4`, both cabled to the switch
`sw1`. The virtual machines' network, `192.168.4.0/24`, lives behind those ports, with `r1` as its router.

The plan is the usual one for a virtualization host, in three layers:

1. Join the two ports into a **bond**, so that one cable or switch port can fail without cutting `srv1` off.
2. Put a **bridge** on top of the bond, so that virtual machines have a switch to plug into.
3. Give `srv1` its own address on that bridge.

You build the bond and the bridge in netplan, test the failover, then plug in a stand-in virtual machine.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (Debian 13, systemd-networkd) | the host you configure | `br0` (over `bond0` = `eth3` + `eth4`) `192.168.4.10/24` |
| `vm1` | a network namespace on `srv1` | the stand-in virtual machine | `eth0` `192.168.4.20/24` |
| `sw1` | Linux bridge | the switch `eth3` and `eth4` are cabled to | (no addresses) |
| `r1` | FRRouting (FRR) | the router of the virtual machines' network | `eth3` `192.168.4.1/24` |

> **What's real here.** The bonding driver, the bridge, netplan and networkd are the real Linux pieces, and the
> frames you send are real. Four things are stand-ins:
>
> - **The cables are virtual.** Every node is a container on the lab's virtual machine, and each "cable" is a
>   virtual Ethernet (veth) pair: two interfaces joined back to back. It has no physical speed, so the
>   `Speed: 10000 Mbps` in the bond's report is just what the driver reports.
> - **You can't pull a cable,** so you take `sw1`'s port down with `ip link set eth1 down`. The bond sees the
>   same thing it would see from a pulled cable: the carrier is gone.
> - **`sw1` is a Linux bridge** standing in for a hardware switch. It learns MAC addresses the same way.
> - **`vm1` is not a virtual machine.** It is a network namespace on `srv1`: its own interfaces and routes, but no
>   operating system of its own. To the bridge, it looks exactly like a virtual machine's network card.
>
> `srv1` runs on the virtual machine's kernel, not a Debian kernel of its own. That is why the bond's report names
> a `6.8.0` kernel. On a real server, the bond and the bridge behave the same; only failure detection is slower
> (see Part 2).

## Concepts for this lab

### A bond: two ports, one interface

Picture two cables to the same switch that the host treats as one. If one cable fails, traffic carries on over
the other, and nothing above the bond notices.

The Linux **bonding** driver builds this. It joins several ports into one interface, here `bond0`. The bond has
one MAC address and one set of Internet Protocol (IP) addresses, whatever ports are under it. The member
ports are often called **slaves** in the kernel's output; netplan calls them `interfaces`. Both mean the same.

How the bond uses its ports is its **mode** (Linux kernel documentation, "Linux Ethernet Bonding Driver"):

| Mode | What it does | Needs from the switch |
|---|---|---|
| `active-backup` | one port carries everything; another takes over when it fails | nothing |
| `802.3ad` | all ports carry traffic, negotiated with the Link Aggregation Control Protocol (LACP) | LACP on the matching ports |
| `balance-alb` | all ports carry traffic, balanced by answering Address Resolution Protocol (ARP) requests with different MACs | nothing |

This lab uses `active-backup`. It is the safe default because the switch sees an ordinary host: the bond's MAC
address shows up on one switch port at a time. `802.3ad` needs the switch ports configured as one aggregate,
which is a conversation with the network team; `switching-lacp-lldp-lag` covers that side.

### How the bond notices a failure

A network card knows whether its cable has a signal, called the **carrier**. The bond has to ask for it.
**Media Independent Interface (MII) monitoring** does that: every `miimon` milliseconds, the bond checks each
port's carrier, the link state the network card reports.

With `miimon` at `0`, the default, the bond never checks, so it never notices a failure at all. With
`primary: eth3`, `eth3` is used whenever it's up, and `eth4` only while `eth3` is down.

### A bridge: a switch inside the host

A Linux **bridge** is a software switch. Its ports are interfaces: here the bond and each virtual machine's
interface. Like `sw1`, it forwards frames by MAC address, and it learns which MAC is behind which port from the
frames it receives.

The host's own address goes on the bridge, not on a port. Once an interface is a bridge port, the bridge
receives all of its frames. An address left on the port itself would never see them.

```text
     vm1 ── vm1-port ─┐
                      br0 (192.168.4.10)  ── bond0 ─┬─ eth3 ── sw1 ── r1
                                                    └─ eth4 ── sw1
```

netplan describes both in its YAML Ain't Markup Language (YAML) files, in `bonds:` and `bridges:` sections beside
`ethernets:`. Each has `interfaces:` (its members) and `parameters:` (netplan documentation, "YAML
configuration"). The member ports get an empty entry (`eth3: {}`) so that netplan knows they exist.

## Part 1 — An active-backup bond

### The idea

A bond is a new interface made of others. In netplan you list its members and its parameters. When you apply
the file, networkd creates `bond0` and attaches each port to it.

You then check the result where the kernel reports it, in the file `/proc/net/bonding/bond0`. Finally you
"pull a cable" (take a port down on `sw1`) and watch the bond move to the other port.

**Predict.** When `eth3` fails, does `srv1`'s MAC address change? What would the switch have to do if it did?
Think about it before stepping through the card.

```show
title: "active-backup: one port at a time"
text: "Step through normal traffic, a failure, and the return of the primary."
simplifies: "The MII checks every 100 ms are not drawn."
tables:
  "srv1: /proc/net/bonding/bond0":
    columns: [port, MII status, active]
    rows:
      - [eth3, up, "yes (primary)"]
      - [eth4, up, "no"]
simulate:
  - caption: "Everything leaves through eth3, the primary. eth4 is up but idle: the backup."
    ports: {srv1:eth3: {text: "active", tone: ok}, srv1:eth4: {text: "backup", tone: info}}
    send: [{from: srv1, to: sw1, label: "frames", color: "#1971c2"}]
  - caption: "sw1's port to eth3 goes down. The next MII check sees no carrier on eth3, so the bond marks it down."
    ports: {srv1:eth3: {text: "MII down", tone: bad}}
    tables: {"srv1: /proc/net/bonding/bond0": {set: [[eth3, down, "no"], [eth4, up, "yes"]]}}
  - caption: "eth4 becomes active, with the same MAC. sw1 learns the MAC on its new port from the first frame eth4 sends."
    ports: {srv1:eth4: {text: "active", tone: ok}}
    send: [{from: srv1, to: sw1, label: "frames", color: "#e8590c"}]
  - caption: "eth3 comes back. primary_reselect is always, so the bond returns to eth3. In the end srv1 kept its MAC and its addresses throughout, and sw1 needed no configuration."
    ports: {srv1:eth3: {text: "active", tone: ok}, srv1:eth4: {text: "backup", tone: info}}
    tables: {"srv1: /proc/net/bonding/bond0": {set: [[eth3, up, "yes (primary)"], [eth4, up, "no"]]}}
```

**Task 1.** Write `/etc/netplan/60-bond.yaml` with `bond0` over `eth3` and `eth4`, apply it, and read the bond's
state:

```bash on:srv1
cat > /etc/netplan/60-bond.yaml <<'EOF'
network:
  version: 2
  renderer: networkd
  ethernets:
    eth3: {}
    eth4: {}
  bonds:
    bond0:
      interfaces: [eth3, eth4]
      parameters:
        mode: active-backup
        primary: eth3
        mii-monitor-interval: 100ms
EOF
chmod 600 /etc/netplan/60-bond.yaml
netplan apply
cat /proc/net/bonding/bond0
ip -br link show eth3
ip -br link show eth4
```

What each part does:

- `cat > FILE <<'EOF' … EOF` writes the lines between the two `EOF` markers into the file.
- `renderer: networkd`: systemd-networkd, not NetworkManager, sets up these interfaces.
- `eth3: {}` and `eth4: {}`: the ports exist, with no settings of their own.
- `interfaces: [eth3, eth4]`: the bond's members.
- `mode: active-backup`: one port at a time, as in the Concepts table.
- `primary: eth3`: use `eth3` whenever it is up.
- `mii-monitor-interval: 100ms`: check each port's carrier every 100 milliseconds (`miimon` in the kernel).
- `chmod 600`: only root may read the file; netplan warns about files others can read
  (`hostnet-config-netplan-networkd` explains why).
- `netplan apply`: turn the YAML into networkd files and apply them now.
- `ip -br link show eth3`: one line (`-br` is "brief") about the port's link state and MAC.

```text
Ethernet Channel Bonding Driver: v6.8.0-151-generic

Bonding Mode: fault-tolerance (active-backup)
Primary Slave: eth3 (primary_reselect always)
Currently Active Slave: eth3
MII Status: up
MII Polling Interval (ms): 100
Up Delay (ms): 0
Down Delay (ms): 0
Peer Notification Delay (ms): 0

Slave Interface: eth3
MII Status: up
Speed: 10000 Mbps
Duplex: full
Link Failure Count: 0
Permanent HW addr: aa:c1:ab:1c:65:2b
Slave queue ID: 0

Slave Interface: eth4
MII Status: up
Speed: 10000 Mbps
Duplex: full
Link Failure Count: 0
Permanent HW addr: aa:c1:ab:34:75:c6
Slave queue ID: 0
eth3@if115972    UP             72:29:aa:1b:c9:b0 <BROADCAST,MULTICAST,SLAVE,UP,LOWER_UP>
eth4@if115976    UP             72:29:aa:1b:c9:b0 <BROADCAST,MULTICAST,SLAVE,UP,LOWER_UP>
```

How to read it. The top block is the bond as a whole; then comes one block per port:

| Line | Meaning |
|---|---|
| `Bonding Mode: fault-tolerance (active-backup)` | the mode you set |
| `Primary Slave: eth3 (primary_reselect always)` | the preferred port, and when to go back to it: always, as soon as it is up |
| `Currently Active Slave: eth3` | the port carrying traffic right now |
| `MII Status: up` (top block) | the bond as a whole has a working port |
| `MII Polling Interval (ms): 100` | your `mii-monitor-interval` |
| `Slave Interface: eth3` … `MII Status: up` | this port has carrier |
| `Link Failure Count: 0` | how many times this port has gone down since the bond was made |
| `Permanent HW addr` | the port's own MAC address, kept aside while it is in the bond |

The last two lines are `ip -br link`: name, state, the MAC address in use, and flags. `SLAVE` means "member of a
bond". `LOWER_UP` means the cable underneath has carrier (netdevice(7)). The `@if115972` after the name is the
interface number of the other end of the virtual cable, on `sw1`.

<details class="deeper"><summary>Going deeper: the other lines in the bond's report</summary>

`Up Delay` and `Down Delay` are how long the bond waits after a port's carrier comes back or goes away before it
acts on it (`updelay`, `downdelay`); 0 means at once. `Peer Notification Delay` spaces out the announcements the
bond sends after a failover (`peer_notif_delay`). `Speed` and `Duplex` are what the port's driver reports; on a
virtual cable they are not a measured rate. `Slave queue ID` is for steering traffic to a particular port, which
this lab doesn't use. All of these are in the kernel's bonding documentation.

</details>

Now take `sw1`'s port to `eth3` down, look again, and bring it back. `sw1`'s `eth1` is the far end of the cable
from `srv1`'s `eth3`, so taking it down is the lab's way of pulling that cable:

```bash on:sw1
ip link set eth1 down
```

The `grep -E` keeps only the lines that match one of the patterns between the `|` signs:

```bash on:srv1
grep -E "Currently Active|^Slave Interface|MII Status|Link Failure" /proc/net/bonding/bond0
```

```text
Currently Active Slave: eth4
MII Status: up
Slave Interface: eth3
MII Status: down
Link Failure Count: 1
Slave Interface: eth4
MII Status: up
Link Failure Count: 0
```

```bash on:sw1
ip link set eth1 up
```

Run the `grep` once more: `Currently Active Slave` is `eth3` again, and its `Link Failure Count` stays at 1.

### What happened

**What netplan made.** netplan wrote a `.netdev` file that creates `bond0` (`Kind=bond`, `Mode=active-backup`,
`MIIMonitorSec=100ms`). It also wrote a `.network` file per port with `Bond=bond0`; `eth3`'s has
`PrimarySlave=true` as well.

**One MAC for the bond.** Both ports now carry the bond's MAC address, `72:29:aa:1b:c9:b0`, and the `SLAVE` flag.
Their own addresses are kept as `Permanent HW addr`. That answers the prediction: the MAC stays the same through a
failover. So the switch needs no configuration. It simply moves the MAC to the new port when frames arrive there,
as any switch does when a host moves.

**The failover.** When `sw1`'s port went down, the next MII check found no carrier on `eth3`. The bond marked it
`down`, counted one link failure and made `eth4` active. When the port came back, `primary_reselect always` sent
the bond straight back to `eth3`. The failure count stays at 1: it is a history, not a current state.

A bond with addresses of its own also announces them after a failover, with gratuitous ARPs: ARP replies nobody
asked for, which tell the switch and neighbors where the address now is (`num_grat_arp`, 1 here; bonding
documentation).

```show
title: "What the bond reports, before and after the cable is pulled"
text: "Step through Task 1's checks on srv1: the bond's own status file, the ports' MAC addresses, and the same file after sw1's port goes down."
simplifies: "Output from this lab's run, trimmed: the driver line, the bond's own MII line, the delays, speeds, queue IDs and blank lines of /proc/net/bonding/bond0 are left out."
scene: {type: terminal, host: "root@srv1: ~", prompt: "#", from: "hostnet-config-bonds-bridges Task 1 on srv1 (this lab's run)"}
simulate:
  - caption: "The kernel's status file for bond0: the mode is active-backup, eth3 is the primary port and also the one in use (Currently Active Slave). The bond checks each port's carrier every 100 ms (MII polling)."
    run:
      cmd: cat /proc/net/bonding/bond0
      out: |
        Bonding Mode: fault-tolerance (active-backup)
        Primary Slave: eth3 (primary_reselect always)
        Currently Active Slave: eth3
        MII Polling Interval (ms): 100
        Slave Interface: eth3
        MII Status: up
        Link Failure Count: 0
        Permanent HW addr: aa:c1:ab:1c:65:2b
        Slave Interface: eth4
        MII Status: up
        Link Failure Count: 0
        Permanent HW addr: aa:c1:ab:34:75:c6
      hl: {"Currently Active Slave: eth3": ok}
  - caption: "Both ports now carry the bond's MAC address, 72:29:aa:1b:c9:b0, and the SLAVE flag. Their own MACs are kept as Permanent HW addr. So the switch sees one MAC, whichever port is in use."
    run:
      cmd: ip -br link show eth3; ip -br link show eth4
      out: |
        eth3@if115972    UP             72:29:aa:1b:c9:b0 <BROADCAST,MULTICAST,SLAVE,UP,LOWER_UP>
        eth4@if115976    UP             72:29:aa:1b:c9:b0 <BROADCAST,MULTICAST,SLAVE,UP,LOWER_UP>
      hl: {"72:29:aa:1b:c9:b0": info}
  - caption: "After sw1's port to eth3 goes down: the next carrier check found eth3 down, the bond counted one link failure and made eth4 the active port. srv1 keeps its MAC and addresses throughout."
    run:
      cmd: grep -E "Currently Active|^Slave Interface|MII Status|Link Failure" /proc/net/bonding/bond0
      out: |
        Currently Active Slave: eth4
        MII Status: up
        Slave Interface: eth3
        MII Status: down
        Link Failure Count: 1
        Slave Interface: eth4
        MII Status: up
        Link Failure Count: 0
      hl: {"Currently Active Slave: eth4": warn, "MII Status: down": bad, "Link Failure Count: 1": bad}
```

```quiz
question: "You build the same bond but forget mii-monitor-interval, so miimon is 0. What happens when sw1's port to eth3 goes down?"
choices:
  - text: "Nothing: the bond never checks, keeps sending on eth3, and the traffic is lost"
    correct: true
    why: "The bonding documentation: with miimon 0 (and no ARP monitoring), link failures are not detected."
  - text: "The bond switches to eth4 as soon as the carrier drops"
    why: "Only if something watches the carrier; that is what miimon does."
  - text: "sw1 tells srv1 to switch ports"
    why: "In active-backup the switch takes no part; it doesn't even know there's a bond."
```

## Part 2 — A bridge with the host's address

### The idea

Virtual machines need a switch to plug into, and the bond is the cable from that switch to the outside world. So
the bond becomes a port of a new bridge, `br0`. The address `srv1` uses on this network goes on `br0`.

One more setting: `stp: false` turns off the Spanning Tree Protocol (STP) on the bridge. STP finds and blocks
loops between switches. With one uplink there is no loop to find, and STP would hold each new port silent for a
while before letting it forward.

```show
title: "Who owns 192.168.4.10"
text: "Step through the change from a bond to a bridge over the bond."
simplifies: "The IPv6 link-local address the bridge also gets is left out."
tables:
  "srv1: ip -br addr, 192.168.4.0/24":
    columns: [interface, role, address]
    rows:
      - [bond0, "the uplink", "(none)"]
simulate:
  - caption: "netplan apply creates br0 and makes bond0 its port. bond0 keeps no address of its own."
    tables: {"srv1: ip -br addr, 192.168.4.0/24": {set: [[bond0, "port of br0", "(none)"], [br0, "bridge", "192.168.4.10/24"]]}}
  - caption: "srv1 pings r1 from br0. br0 sends the frame out of its only port, bond0, and the bond sends it on eth3."
    send: [{path: [srv1, sw1, r1], label: "echo request", color: "#e8590c"}]
    ports: {srv1:eth3: {text: "active", tone: ok}}
  - caption: "r1 answers to br0's MAC address. sw1 delivers it to eth3, the bond hands it to br0, and br0 keeps it because it's addressed to the bridge itself. So the address works on br0, with the bond underneath as its cable."
    send: [{path: [r1, sw1, srv1], label: "echo reply", color: "#c2255c"}]
```

**Predict.** Once `bond0` is a port of `br0`, what would happen to an address left on `bond0`?

**Task 2.** Add `br0` to the same file, over `bond0`, with `srv1`'s address, apply it, and reach `r1`:

```bash on:srv1
cat > /etc/netplan/60-bond.yaml <<'EOF'
network:
  version: 2
  renderer: networkd
  ethernets:
    eth3: {}
    eth4: {}
  bonds:
    bond0:
      interfaces: [eth3, eth4]
      parameters:
        mode: active-backup
        primary: eth3
        mii-monitor-interval: 100ms
  bridges:
    br0:
      interfaces: [bond0]
      addresses: [192.168.4.10/24]
      parameters:
        stp: false
EOF
netplan apply
ip -br addr show bond0
ip -br addr show br0
bridge link show
networkctl | grep -E "bond0|br0|eth3|eth4"
ping -c2 -W1 -I br0 192.168.4.1
```

What is new:

- `bridges: br0:` with `interfaces: [bond0]`: the bond is the bridge's only port for now.
- `addresses: [192.168.4.10/24]`: `srv1`'s address, on the bridge.
- `stp: false`: no spanning tree, as explained above.
- `ip -br addr show`: one line per interface with its addresses.
- `bridge link show`: every bridge port, which bridge it belongs to, and its state.
- `networkctl`: networkd's list of links; `grep -E` keeps the four this lab is about.
- `ping -c2 -W1 -I br0 192.168.4.1`: send 2 echo requests (`-c2`), wait at most 1 second for each reply
  (`-W1`), and send from `br0` (`-I br0`) (ping(8)).

The file is rewritten whole, so its mode from Task 1's `chmod` stays.

```text
bond0            UP
br0              UP             192.168.4.10/24 fe80::881:58ff:fe9a:d3a3/64
2: bond0: <BROADCAST,MULTICAST,MASTER,UP,LOWER_UP> mtu 1500 master br0 state forwarding priority 32 cost 2
     2 bond0 bond     enslaved    configured
     3 br0   bridge   routable    configured
115971 eth3  ether    enslaved    configured
115975 eth4  ether    enslaved    configured
2 packets transmitted, 2 received, 0% packet loss, time 1034ms
```

How to read it:

- **`ip -br addr`:** `bond0` is `UP` with no address; `br0` has `192.168.4.10/24` and an IPv6 link-local
  address (`fe80::…`) that the bridge gets automatically.
- **`bridge link`:** `bond0` is a port with `master br0`, in `state forwarding`. `MASTER` in its flags is the
  bond's own role: it is the master of `eth3` and `eth4`. `priority` and `cost` are values spanning tree would
  use; with STP off they don't matter (bridge(8)).
- **`networkctl`:** the columns are index, name, type, operational state and setup state. `configured` means
  networkd has finished setting the link up.
- **`ping`:** 2 sent, 2 received, nothing lost.

Now test the failover under traffic. Start a fast ping in one terminal, and while it runs, take `sw1`'s port to
`eth3` down in another. `-i 0.2` sends a request every 0.2 seconds, so 20 requests take about 4 seconds;
`tail -2` keeps only the summary:

```bash on:srv1
ping -i 0.2 -c 20 -W1 192.168.4.1 | tail -2
```

The `sw1` line takes the port down, waits 3 seconds and brings it back:

```bash on:sw1
ip link set eth1 down; sleep 3; ip link set eth1 up
```

```text
20 packets transmitted, 20 received, 0% packet loss, time 3951ms
rtt min/avg/max/mdev = 0.040/0.063/0.100/0.015 ms
```

The second line is the round-trip time in milliseconds: the fastest, the average, the slowest, and how much they
varied (`mdev`).

### What happened

**The layers.** `networkctl` shows the stack from the bottom up. `eth3` and `eth4` are `enslaved` to `bond0`,
`bond0` is `enslaved` to `br0`, and only `br0` is `routable`, because only `br0` has an address that reaches
beyond the link. The route for `192.168.4.0/24` now points at `br0`.

**No waiting.** `bridge link` shows the bridge's port in `state forwarding` straight away. With STP on, a new
port would pass through listening and learning first.

**The failover under load.** All 20 pings came back while a port went down and up. In this run nothing was lost:
a check every 100 ms on a virtual cable is fast, and the switch moved `srv1`'s MAC with the first frames on
`eth4`. On real hardware, carrier loss takes longer to see, and losing a packet or two is normal.

```quiz
question: "Why does 192.168.4.10 go on br0 and not on bond0?"
choices:
  - text: "A bridge port hands every frame it receives to the bridge, so an address on the port never sees its traffic"
    correct: true
    why: "Once bond0 is a port of br0, frames for srv1 arrive at br0; the host's address must be there."
  - text: "Bonds can't carry IP addresses"
    why: "They can: in Part 1, bond0 could have had the address. It's being a bridge port that changes it."
  - text: "netplan refuses addresses on bonds"
    why: "netplan accepts addresses on bonds; this is about where the kernel delivers frames."
```

## Part 3 — Plugging in a virtual machine

### The idea

A hypervisor such as the Kernel-based Virtual Machine (KVM) gives each virtual machine a virtual network card.
The host side of that card is an interface on `srv1`, and the hypervisor plugs it into the bridge.

Here two Linux features stand in for that:

- A **network namespace** is a separate copy of the network stack: its own interfaces, addresses and routes.
  `vm1` is one.
- A **veth pair** is a virtual cable with two ends. Here `vm1-port` is the end on `srv1`, and `eth0` is the end
  inside `vm1`.

The bridge doesn't know or care that `vm1` isn't a real virtual machine.

```show
title: "vm1's frames through srv1"
text: "Step through vm1 pinging its router."
simplifies: "vm1 is inside srv1 and has no node of its own on the map; its frames appear at srv1."
tables:
  "srv1: bridge fdb (learned)":
    columns: [MAC, port]
    rows:
      - ["r1 eth3", bond0]
simulate:
  - caption: "vm1 sends its echo request to r1's MAC. It leaves eth0 and arrives at br0 on vm1-port; br0 learns vm1's MAC there."
    tables: {"srv1: bridge fdb (learned)": {set: [["vm1 eth0", vm1-port]]}}
  - caption: "br0 knows r1's MAC is behind bond0, so it forwards the frame there; the bond sends it on eth3."
    send: [{path: [srv1, sw1, r1], label: "vm1: echo request", color: "#e8590c"}]
    ports: {srv1:eth3: {text: "vm1's frames too", tone: info}}
  - caption: "r1's reply comes back to bond0; br0 looks up vm1's MAC and sends it out of vm1-port, never to srv1 itself. vm1 has reached its router through srv1's bridge, as one more host on the network."
    send: [{path: [r1, sw1, srv1], label: "echo reply → vm1", color: "#c2255c"}]
```

The table is the bridge's forwarding database (fdb): which MAC address it has seen behind which port.

**Predict.** In `r1`'s neighbor table, which MAC address will `192.168.4.20` have: `vm1`'s own, or
`srv1`'s?

**Task 3.** Create `vm1`, cable it to `br0`, give it its address and route, and ping `r1` from inside it:

```bash on:srv1
ip netns add vm1
ip link add vm1-port type veth peer name eth0 netns vm1
ip link set vm1-port master br0
ip link set vm1-port up
ip netns exec vm1 ip link set lo up
ip netns exec vm1 ip link set eth0 up
ip netns exec vm1 ip addr add 192.168.4.20/24 dev eth0
ip netns exec vm1 ip route add default via 192.168.4.1
ip netns exec vm1 ping -c2 -W1 192.168.4.1
bridge link show
ip netns exec vm1 ip -br link show eth0
bridge fdb show br br0 | grep -v permanent
```

Line by line:

| Command | What it does |
|---|---|
| `ip netns add vm1` | creates the namespace `vm1` |
| `ip link add vm1-port type veth peer name eth0 netns vm1` | creates the virtual cable: `vm1-port` on `srv1`, and its other end `eth0`, placed inside `vm1` |
| `ip link set vm1-port master br0` | plugs `vm1-port` into the bridge |
| `ip link set vm1-port up` | switches that end on |
| `ip netns exec vm1 …` | runs the rest of the line inside `vm1` (ip-netns(8)) |
| `ip link set lo up`, `ip link set eth0 up` | switches on `vm1`'s loopback and its network card |
| `ip addr add 192.168.4.20/24 dev eth0` | gives `vm1` its address |
| `ip route add default via 192.168.4.1` | makes `r1` its default gateway |
| `bridge fdb show br br0 \| grep -v permanent` | lists the MACs `br0` has learned; `grep -v` hides the bridge's own fixed entries |

```text
2 packets transmitted, 2 received, 0% packet loss, time 1064ms
2: bond0: <BROADCAST,MULTICAST,MASTER,UP,LOWER_UP> mtu 1500 master br0 state forwarding priority 32 cost 2
4: vm1-port@bond0: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 master br0 state forwarding priority 32 cost 2
eth0@if4         UP             96:db:bd:30:b3:44 <BROADCAST,MULTICAST,UP,LOWER_UP>
aa:c1:ab:45:2d:83 dev bond0 master br0
aa:c1:ab:ee:04:eb dev bond0 master br0
aa:c1:ab:c8:0a:63 dev bond0 master br0
96:db:bd:30:b3:44 dev vm1-port master br0
```

Reading it: the ping from inside `vm1` worked. `br0` now has two ports, `bond0` and `vm1-port`, both forwarding.
`vm1`'s `eth0` has the MAC `96:db:bd:30:b3:44`. In the fdb, three MACs were learned behind `bond0` and one, that
same `96:db:…:44`, behind `vm1-port`.

And on `r1`, its neighbor table for the virtual machines' network:

```bash on:r1
ip neigh show dev eth3
```

```text
192.168.4.20 lladdr 96:db:bd:30:b3:44 DELAY
192.168.4.10 lladdr 0a:81:58:9a:d3:a3 REACHABLE
```

Each line is an IP address, its MAC (`lladdr`, the link-layer address) and the entry's state. `REACHABLE` is
recently confirmed; `DELAY` is about to be checked again (ip-neighbour(8)).

### What happened

**vm1 kept its own MAC.** `r1` sees `192.168.4.20` at `96:db:bd:30:b3:44`, `vm1`'s `eth0`, and `srv1` at `br0`'s
own MAC. That answers the prediction. A bridge forwards frames unchanged, so on the wire `vm1` is just another
host behind `sw1`.

**The bridge learned.** `bridge fdb` shows one MAC behind `vm1-port` and the MACs of `r1` and `sw1`'s neighbors
behind `bond0`, just as in the card.

**One line that looks wrong and isn't:** `vm1-port@bond0`. After the `@`, `bridge link` shows the veth's peer by
its interface number. The peer is `eth0` inside `vm1`, interface 2 there. But `bridge link` turned 2 into the
name of `srv1`'s own interface 2, which is `bond0`. `ip link show vm1-port` prints it properly as
`vm1-port@if2 ... link-netns vm1`.

**It won't survive a reboot.** The namespace and veth are not in netplan, so they vanish at reboot. A real
hypervisor recreates its interfaces when it starts each machine.

```quiz
question: "You take vm1-port out of the bridge with ip link set vm1-port nomaster. Can vm1 still reach r1?"
choices:
  - text: "No: vm1's frames arrive at vm1-port on srv1 and go no further, because nothing bridges them to bond0"
    correct: true
    why: "Without the bridge, vm1-port is an interface of srv1 with no address; its frames are not switched anywhere."
  - text: "Yes: srv1 routes them, since it has an address on 192.168.4.0/24"
    why: "srv1's address is on br0, and vm1's gateway is r1; vm1's ARP request for 192.168.4.1 never gets past vm1-port."
  - text: "Yes: the veth pair connects vm1 to sw1 directly"
    why: "A veth pair joins its two ends only: vm1's eth0 and srv1's vm1-port."
```

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check hostnet-config-bonds-bridges
```

## Security lens

- Every virtual machine on `br0` is on the same layer-2 network as `srv1` and `r1`: it can answer ARP for
  addresses that aren't its own. `bridge fdb show` and `ip neigh` on the router are where a stolen address
  shows up as an unexpected MAC.
- A virtual machine can change its own MAC; a bridge learns whatever it sends. An nftables rule in the
  `bridge` family can drop frames from `vm1-port` whose `ether saddr` isn't `vm1`'s (nft(8), bridge address
  family); `hostnet-firewall-nftables` introduces nftables.
- A bond's failover is invisible to monitoring that only checks `srv1` answers ping. Watch `Link Failure Count`
  in `/proc/net/bonding/bond0` or the `MII Status` of each port. Otherwise a dead backup cable is only found when
  the primary fails.

## Further consideration

1. The network team offers to configure `sw1`'s two ports as an LACP aggregate. What would you change in
   `60-bond.yaml`, what would you gain, and what happens to traffic if one side has LACP and the other doesn't?
2. `vm1` disappears at a reboot because it isn't in netplan. Which pieces of this lab would you keep in
   netplan, and which belong to the hypervisor?

## Reference

- [Linux kernel documentation, Linux Ethernet Bonding Driver](https://docs.kernel.org/networking/bonding.html): modes, `miimon`, `primary`, `primary_reselect`, `updelay`, `downdelay`, `peer_notif_delay`, `num_grat_arp`, `/proc/net/bonding` (Concepts, Parts 1, 2)
- [netplan documentation, YAML configuration](https://netplan.readthedocs.io/en/stable/netplan-yaml/): `bonds`, `bridges`, `parameters`, `mii-monitor-interval`, `stp` (Concepts, Parts 1, 2)
- [systemd.netdev(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.netdev.html): `Kind=bond`, `[Bond]` settings (Part 1)
- [systemd.network(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.network.html): `Bond=`, `Bridge=`, `PrimarySlave=` (Parts 1, 2)
- [networkctl(1)](https://www.freedesktop.org/software/systemd/man/latest/networkctl.html): `enslaved`, `routable`, `configured` (Part 2)
- [netdevice(7)](https://man7.org/linux/man-pages/man7/netdevice.7.html): the `LOWER_UP` flag (Part 1)
- [ping(8)](https://man7.org/linux/man-pages/man8/ping.8.html): `-c`, `-W`, `-I`, `-i` (Parts 2, 3)
- [bridge(8)](https://man7.org/linux/man-pages/man8/bridge.8.html): `bridge link`, `bridge fdb`, port `priority` and `cost` (Parts 2, 3)
- [ip-neighbour(8)](https://man7.org/linux/man-pages/man8/ip-neighbour.8.html): neighbor entries and their states (Part 3)
- [nft(8)](https://www.netfilter.org/projects/nftables/manpage.html): the bridge address family, `ether saddr` (Security lens)
- [ip-netns(8)](https://man7.org/linux/man-pages/man8/ip-netns.8.html) and [veth(4)](https://man7.org/linux/man-pages/man4/veth.4.html): the stand-in virtual machine (Part 3)
