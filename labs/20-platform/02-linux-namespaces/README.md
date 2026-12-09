# Namespaces, veth and bridges

## Before you start

Finish `platform-linux-stack` first: this lab builds on the kernel socket buffer (`sk_buff`) and the socket-to-Network Interface Card (NIC) path taught there. Familiarity with `switching-vlans`, `routing-vrf-lite` and `services-nat` helps, though every Linux mechanism you need is explained below.

## Scenario

Every PYITE lab you have ever started is built out of a handful of Linux kernel primitives. Containerlab does not run a hardware simulator: it creates one Linux network namespace per node and joins nodes with virtual Ethernet (`veth`) pairs, Linux bridges and Netfilter rules.

In this lab, `labhost` is connected through an upstream router (`gw`) to an external server (`ext`). Everything outside `labhost` already works: `labhost` can reach `ext` at `192.168.20.10`. Your job is to take container networking apart inside `labhost`—without touching the host Virtual Machine (VM)—by building namespaces, `veth` pairs, a Virtual LAN (VLAN)-filtering bridge, a router namespace with policy routing and a Virtual Routing and Forwarding (VRF) device, Network Address Translation (NAT) with `nftables`, and finally a two-node containerlab-style mini-lab by hand.

| Node | Role | Interfaces | Notes |
|---|---|---|---|
| `labhost` | Sandbox Linux host | `eth1` `192.168.10.10/24` → `gw` | IPv4 forwarding off at start; hosts all namespaces you build |
| `gw` | Upstream router (FRR) | `eth1` `192.168.10.1/24` → `labhost`, `eth2` `192.168.20.1/24` → `ext` | No route to private namespace subnets inside `labhost` |
| `ext` | External server | `eth1` `192.168.20.10/24` → `gw` | Target for NAT verification in Part 5 |

## Concepts for this lab

A Linux machine normally has one network stack: one list of interfaces, one routing table, one Address Resolution Protocol (ARP) neighbour cache, one set of firewall rules and one pool of Transmission Control Protocol (TCP) and User Datagram Protocol (UDP) ports. If you want to run two isolated routers or twenty containers on one Operating System (OS) kernel, sharing that single stack breaks immediately—two processes cannot both bind TCP port 80 on the same Internet Protocol (IP) address, and one container's default route would hijack another's traffic.

Linux solves this with five composable building blocks in the kernel:

- **Network namespaces (`netns`)** give each container or virtual node its own isolated copy of the entire network stack—interfaces, IP addresses, routes, neighbour tables, sockets, `nftables` rulesets and per-namespace `sysctl` knobs—while sharing the same kernel.
- **Virtual Ethernet (`veth`) pairs** act like a software patch cable between two network namespaces. A packet transmitted into one end appears immediately on the peer's receive path inside the other namespace.
- **Linux bridges (`bridge`)** act like a layer 2 Ethernet switch in software, learning Media Access Control (MAC) addresses in a Forwarding Database (FDB) and optionally enforcing Institute of Electrical and Electronics Engineers (IEEE) 802.1Q VLAN tags.
- **Policy routing (`ip rule`) and VRF devices (`type vrf`)** let a single namespace hold multiple independent routing tables, selecting a table by source address, ingress interface or VRF master device.
- **Netfilter hooks and `nftables`** inspect, filter and rewrite packets at five fixed points in the kernel forwarding path, backed by connection tracking (`conntrack`) for stateful NAT.

```mermaid
flowchart TD
  subgraph host["labhost (root netns)"]
    BR["br0 (Linux bridge)"]
    NFT["nftables postrouting (masquerade)"]
    ETH1["eth1 192.168.10.10/24"]
  end
  NS1["ns1 (netns)"] <-->|"veth pair"| NS2["ns2 (netns)"]
  NS1 <-->|"veth-b1"| BR
  NS2 <-->|"veth-b2"| BR
  NS3["ns3 (netns)"] <-->|"veth-b3"| BR
  NSNAT["ns-nat (netns)"] <-->|"veth-nat"| NFT
  NFT --> ETH1
```

In `platform-linux-stack`, you followed an `sk_buff` from a socket down to a NIC driver ring. Every tool in this lab rearranges where those `sk_buff` structures travel inside a single Linux kernel—moving them across namespace boundaries without ever touching physical copper or fibre.

## Part 1 — Network namespaces

**Why it exists.** Before namespaces, isolating two network stacks meant running two separate servers or two full VMs, each paying the memory and boot-time cost of its own kernel. A network namespace (`network_namespaces(7)`) virtualises only the networking data structures inside one running kernel, so a host can create hundreds of isolated stacks in milliseconds.

**How it works.** Every Linux process belongs to a network namespace, visible as a symbolic link at `/proc/<pid>/ns/net` carrying a unique inode number (for example `net:[4026533295]`). When you run `ip netns add ns1`, the kernel creates a brand-new, empty network stack containing only a down loopback interface (`lo`) and bind-mounts its handle at `/var/run/netns/ns1` so the namespace stays alive even when no process is running inside it (`ip-netns(8)`).

Each network namespace isolates:

- **Interfaces and addresses** (`ip link`, `ip addr`): a new namespace starts with only `lo` in state `DOWN`.
- **Routing and neighbour tables** (`ip route`, `ip neigh`): completely empty until interfaces come up.
- **Sockets and ports** (`ss -lntu`): two namespaces can both listen on TCP port 80 on `0.0.0.0` without colliding.
- **Firewall rules and connection tracking** (`nft list ruleset`, `conntrack -L`): each namespace runs its own Netfilter state.
- **Per-namespace `sysctl` settings**: knobs under `/proc/sys/net/ipv4/` and `/proc/sys/net/ipv6/`—such as `net.ipv4.ip_forward` and `net.ipv4.ip_default_ttl`—apply only to the namespace where you write them. Host-wide kernel settings outside the network stack (such as `kernel.pid_max` or `vm.swappiness`) are shared across all network namespaces.

For example, setting `net.ipv4.ip_default_ttl=42` inside `ns1` changes the default IPv4 Time to Live (TTL) only for packets originated in `ns1`; `labhost` and `ns2` still send with TTL 64.

```mermaid
flowchart LR
  subgraph K["One Linux Kernel"]
    subgraph R["labhost netns"]
      R1["lo, eth0, eth1"]
      R2["Routes & ARP"]
      R3["nftables & sockets"]
    end
    subgraph N1["ns1 (/var/run/netns/ns1)"]
      A1["lo (starts DOWN)"]
      A2["Empty routes & ARP"]
      A3["Own nftables & sockets"]
    end
    subgraph N2["ns2 (/var/run/netns/ns2)"]
      B1["lo (starts DOWN)"]
      B2["Empty routes & ARP"]
      B3["Own nftables & sockets"]
    end
  end
```

You enter a namespace in two common ways. `ip netns exec ns1 <cmd>` switches the process's network namespace to `/var/run/netns/ns1` and runs `<cmd>`. The lower-level `nsenter` utility (`nsenter(1)`) enters any namespace file directly—including a container's `/proc/<pid>/ns/net`—which is how operators debug containers that do not have `iproute2` installed. On full distributions, `lsns -t net` from `util-linux` lists every network namespace and its Process Identifier (PID); on Alpine (which ships BusyBox), `ip netns list` and `ls -l /var/run/netns` show the named namespaces.

**Predict.** After you create `ns1` with `ip netns add ns1`—before bringing `lo` up—what happens if you run `ip netns exec ns1 ping -c1 127.0.0.1`? Will `labhost`'s `eth1` interface be visible inside `ns1`?

**Task 1.** On `labhost`, create two network namespaces named `ns1` and `ns2`, and bring up the loopback interface `lo` inside both.

```bash on:labhost
ip netns add ns1
ip netns add ns2
ip -n ns1 link set lo up
ip -n ns2 link set lo up
```

Verify the namespaces, inspect `ns1` with both `ip netns exec` and `nsenter`, and confirm that per-namespace `sysctl` changes stay isolated:

```bash on:labhost
ip netns list
ls -la /var/run/netns
nsenter -n/var/run/netns/ns1 ip -br link
ip netns exec ns1 sysctl -w net.ipv4.ip_default_ttl=42
ip netns exec ns2 sysctl net.ipv4.ip_default_ttl
ip netns exec ns1 sysctl -w net.ipv4.ip_default_ttl=64
```

Expected output (trimmed):

```text
ns2
ns1
lo               UNKNOWN        00:00:00:00:00:00 <LOOPBACK,UP,LOWER_UP>
net.ipv4.ip_default_ttl = 42
net.ipv4.ip_default_ttl = 64
```

**What you just saw.** `ns1` sees only `lo`—not `labhost`'s `eth0` or `eth1`—and shows `UNKNOWN` operational state (normal for loopback, which has no physical carrier) with flags `LOOPBACK,UP,LOWER_UP`. Before `lo` was brought up, even `127.0.0.1` was unreachable inside `ns1`. On a stock Linux host you might also see `gre0`, `gretap0` and `erspan0`, all `DOWN`: once the Generic Routing Encapsulation (GRE) module is loaded, the kernel creates these fallback tunnel devices in every new namespace, because `net.core.fb_tunnels_only_for_init_net` is `0` by default. PYITE's VM sets it to `1`, which keeps them in the VM's own (initial) namespace only, so `ns1` shows just `lo`. When you changed `net.ipv4.ip_default_ttl` to `42` in `ns1`, `ns2` stayed at `64`, proving that `/proc/sys/net/ipv4/*` is instantiated per network namespace.

<details class="deeper"><summary>Going deeper: why a newly created netns can start with ip_forward=1</summary>

When the kernel allocates a new network namespace, it copies default values for several IPv4 sysctls—including `net.ipv4.ip_forward`—from the host's initial network namespace (`init_net`), not from the container namespace that called `ip netns add`. Because containerlab and Docker enable `ip_forward=1` in the VM's `init_net`, a fresh namespace created inside `labhost` may start with `ip_forward=1` even though `labhost` itself has `ip_forward=0`. Always set `net.ipv4.ip_forward` explicitly inside any namespace whose forwarding behaviour matters.

</details>

<details class="deeper"><summary>Going deeper: how a namespace is created, entered and destroyed</summary>

A namespace is a kernel object that lives as long as something refers to it. `ip netns` is a thin wrapper around three system calls and a bind mount.

| Step | System call | What `ip netns` does |
|---|---|---|
| Create | `unshare(CLONE_NEWNET)` or `clone(CLONE_NEWNET)` | `ip netns add` calls `unshare()`, which gives the calling process a new, empty stack |
| Keep alive | `mount --bind /proc/self/ns/net /var/run/netns/<name>` | The bind mount holds a reference, so the namespace survives when the process exits |
| Enter | `setns(fd, CLONE_NEWNET)` | `ip netns exec` opens `/var/run/netns/<name>` and calls `setns()` before running the command |
| Delete | `umount` + `unlink` | `ip netns delete` removes the bind mount; the namespace is freed once no process, mount or open file refers to it |

**What happens to interfaces when a namespace dies.** The kernel walks the namespace's devices. Virtual devices such as `veth`, `dummy`, `bridge` and `vrf` are destroyed, and destroying one end of a `veth` pair destroys its peer too, wherever it lives. Physical devices (and anything marked as able to move) go back to the initial namespace instead of disappearing. That is why deleting a container also removes the host-side `veth` that connected it.

**Namespace ids.** When a device's peer lives in another namespace, the kernel gives that namespace a local number, the **nsid**. `ip -d link` prints it as `link-netnsid 0`, or by name (`link-netns ns2`) when `ip` can map the number back to a file in `/var/run/netns`. `ip netns list-id` shows the mapping.

</details>

```show
title: A new namespace starts empty, with lo down
text: Simulated. Inside labhost, Task 1 creates ns1 and ns2.
simplifies: Three network stacks inside one kernel; processes and other namespace types are left out.
stage:
  nodes:
    labhost: {at: [500, 60], kind: router, label: "labhost: lo, eth1"}
    ns1: {at: [250, 300], kind: host, label: "ns1: lo"}
    ns2: {at: [750, 300], kind: host, label: "ns2: lo"}
  links: []
tables:
  "ns1":
    columns: [lo, "ping 127.0.0.1", "sees eth1"]
    rows: []
simulate:
  - caption: ip netns add ns1 gives ns1 its own empty stack, with only lo, and lo is down. No route exists, not even for 127.0.0.1.
    tables: {"ns1": {set: [[DOWN, "-", "no"]]}}
  - caption: A ping to 127.0.0.1 inside ns1 fails at once with Network is unreachable. labhost's eth1 isn't visible in ns1 at all.
    tables: {"ns1": {set: [[DOWN, Network is unreachable, "no"]]}}
  - caption: Bringing lo up adds the local routes, and the same ping answers. ns2, labhost and ns1 each keep their own interfaces, routes, sockets, firewall and sysctls.
    tables: {"ns1": {set: [[UP, "reply", "no"]]}}
```

```quiz
question: "You set net.ipv4.ip_default_ttl=42 inside ns1. Which packets leave with TTL 42?"
choices:
  - text: "Only packets originated in ns1; labhost and ns2 still use 64"
    correct: true
    why: "Network sysctls are per namespace."
  - text: "Every packet on labhost, because there is one kernel"
    why: "One kernel, but networking settings are copied per namespace."
  - text: "None, because sysctls can't be set inside a namespace"
    why: "Network sysctls can be set per namespace; that is how ns1 can forward while labhost doesn't."
```

```quiz
question: "Can two namespaces both listen on TCP port 80 on 0.0.0.0?"
choices:
  - text: "Yes; each namespace has its own sockets and ports"
    correct: true
    why: "Sockets are isolated per namespace, so there is no collision."
  - text: "No; ports are shared across the kernel"
    why: "Ports belong to a network namespace, not the whole kernel."
  - text: "Only if they use different IP addresses"
    why: "Even 0.0.0.0 in both works, because the stacks are separate."
```

## Part 2 — veth pairs: an Ethernet cable in software

**Why it exists.** An isolated namespace with only `lo` cannot talk to anything else. To connect two namespaces—or a namespace and the host—you need a link that crosses the namespace boundary.

**How it works.** A virtual Ethernet (`veth`) device is always created as a linked pair (`veth(4)`): `ip link add veth-ns1 type veth peer name veth-ns2`. Think of it as an Ethernet patch cable whose two plugs are kernel network interfaces. There is no physical wire, no serialisation onto copper, and no hardware interrupt: when `ns1` transmits an `sk_buff` out `veth-ns1`, the driver's transmit function (`veth_xmit`) hands that same `sk_buff` directly into `veth-ns2`'s receive path (through `netif_rx()` onto the per-processor backlog queue, or, when the peer has Generic Receive Offload turned on, through the peer's own New API (NAPI) poll, as covered in `platform-linux-stack`).

```mermaid
sequenceDiagram
  participant NS1 as ns1 (veth-ns1)
  participant KERNEL as Kernel veth driver
  participant NS2 as ns2 (veth-ns2)
  NS1->>KERNEL: xmit sk_buff (10.10.0.1 -> 10.10.0.2)
  Note over KERNEL: No wire, no hardware IRQ
  KERNEL->>NS2: enqueue on peer rx path (netif_rx)
  NS2->>KERNEL: xmit ICMP echo reply
  KERNEL->>NS1: enqueue on peer rx path
```

Once created, you move either or both ends into other namespaces with `ip link set <dev> netns <ns>`. Each interface has an integer `ifindex` unique within its own namespace, and a `veth` interface also exposes its peer's `ifindex` as `iflink`—printed by `ip link` as `<name>@if<peer-index>`. For example, if `veth-b1` in `labhost` has `ifindex` 6 and `eth-br` in `ns1` has `ifindex` 5, `labhost` prints `6: veth-b1@if5` and `ns1` prints `5: eth-br@if6`, with `link-netns ns1` in `ip -d link`. This `ifindex`/`iflink` match is how you trace which host-side `veth` belongs to which container in Docker or containerlab.

**Predict.** If you move `veth-ns1` into `ns1`, assign `10.10.0.1/24` and bring `veth-ns1` up, while leaving `veth-ns2` down in `ns2`, what link state (`UP` or `LOWERLAYERDOWN`/`NO-CARRIER`) will `veth-ns1` report?

**Task 2.** Create a `veth` pair `veth-ns1` and `veth-ns2`, move `veth-ns1` into `ns1` and `veth-ns2` into `ns2`, assign `10.10.0.1/24` to `veth-ns1` and `10.10.0.2/24` to `veth-ns2`, bring both up, and ping across the pair.

```bash on:labhost
ip link add veth-ns1 type veth peer name veth-ns2
ip link set veth-ns1 netns ns1
ip link set veth-ns2 netns ns2
ip -n ns1 addr add 10.10.0.1/24 dev veth-ns1
ip -n ns2 addr add 10.10.0.2/24 dev veth-ns2
ip -n ns1 link set veth-ns1 up
ip -n ns2 link set veth-ns2 up
```

Verify the peer index, ARP neighbour entry and reachability:

```bash on:labhost
ip -n ns1 -d link show veth-ns1
ip netns exec ns1 ping -c 3 -W 1 10.10.0.2
ip -n ns1 neigh show
```

Expected output (trimmed):

```text
3: veth-ns1@if2: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue state UP ...
    link/ether ae:cc:da:06:75:ed brd ff:ff:ff:ff:ff:ff link-netns ns2 ...
    veth ...
3 packets transmitted, 3 received, 0% packet loss
10.10.0.2 dev veth-ns1 lladdr ... REACHABLE
```

**What you just saw.** Both ends of a `veth` pair must be administratively `UP` before carrier (`LOWER_UP`) appears—just like a physical cable plugged into a powered-off switch port. In `ip -d link`, `3: veth-ns1@if2` shows local `ifindex` 3 paired with peer `ifindex` 2 in `link-netns ns2` (the numbers depend on what else each namespace holds: in an earlier run, on a VM where the fallback tunnels of Task 1 appeared in every namespace, it was `6: veth-ns1@if5`), and `qdisc noqueue` reflects that `veth` hands packets straight to the peer without a hardware transmit ring. Even though no wire exists, `ns1` still ran ARP over the `veth` pair and populated its own `ip neigh` table before sending the Internet Control Message Protocol (ICMP) echo requests.

```show
title: A veth pair is a cable with two plugs
text: Simulated. Task 2's pair, veth-ns1 in ns1 and veth-ns2 in ns2.
simplifies: The kernel's handover of the sk_buff is drawn as a frame crossing a link; there is no wire and no interrupt.
stage:
  nodes:
    ns1: {at: [200, 200], kind: host, label: "ns1: 10.10.0.1"}
    ns2: {at: [800, 200], kind: host, label: "ns2: 10.10.0.2"}
  links:
    - {a: ns1, b: ns2, label: veth pair, a_if: veth-ns1, b_if: veth-ns2}
simulate:
  - caption: veth-ns1 is up, but its peer veth-ns2 is still down, so veth-ns1 reports LOWERLAYERDOWN, like a cable plugged into a switched-off port.
    ports: {ns1:veth-ns1: {text: LOWERLAYERDOWN, tone: warn}, ns2:veth-ns2: {text: DOWN, tone: muted}}
  - caption: Both ends up. ns1 sends an echo request with destination 10.10.0.2; veth_xmit hands the same sk_buff straight to veth-ns2's receive path.
    ports: {ns1:veth-ns1: {text: UP, tone: ok}, ns2:veth-ns2: {text: UP, tone: ok}}
    send: [{from: ns1, to: ns2, label: "echo request · dst 10.10.0.2", color: "#e8590c"}]
  - caption: The reply comes back the same way. Each end shows its peer's ifindex, as veth-ns1@ifN.
    send: [{from: ns2, to: ns1, label: echo reply, color: "#c2255c"}]
```

```quiz
question: "veth-ns1 is up in ns1 but veth-ns2 is down in ns2. What does veth-ns1 report?"
choices:
  - text: "LOWERLAYERDOWN, because its peer end is down"
    correct: true
    why: "A veth end has carrier only when both ends are up."
  - text: "UP, because it was brought up"
    why: "Admin up isn't enough; the link needs its peer."
  - text: "It disappears from ns1"
    why: "It stays; only its operational state changes."
```

```quiz
question: "What does ip link mean by 6: veth-b1@if5?"
choices:
  - text: "veth-b1 has ifindex 6 here, and its peer has ifindex 5 in its own namespace"
    correct: true
    why: "@ifN shows the peer's index, which is only unique inside the peer's namespace."
  - text: "veth-b1 is in VLAN 5"
    why: "VLANs are shown by bridge vlan, not in the interface name."
  - text: "veth-b1 is the fifth interface on the bridge"
    why: "The number after @if is the peer's ifindex."
```

## Part 3 — A Linux bridge

**Why it exists.** A `veth` pair connects only two endpoints. Connecting three or more namespaces on one shared Local Area Network (LAN) requires a layer 2 switch—and Linux includes one in the kernel: the `bridge` device (`bridge(8)`).

**How it works.** When you create `br0` with `ip link add br0 type bridge` and attach `veth` interfaces to it (`ip link set veth-b1 master br0`), `br0` behaves like the Ethernet switches you studied in `switching-mac` and `switching-vlans`:

- **MAC learning and ageing:** Every time a frame enters a bridge port, the kernel records the source MAC address, ingress port and VLAN in the Forwarding Database (`bridge fdb show`). Entries age out after `ageing_time` (default `30000` centiseconds = 300 seconds). Unknown unicast and broadcast frames are flooded out all other ports in the same VLAN.
- **Spanning Tree Protocol (STP) is off by default:** Linux creates bridges with `stp_state 0` (off). Because a tree of containers on one host has no L2 loops, turning STP off avoids the 30-second 802.1D listening/learning delay—unlike the multi-switch topologies in `switching-spanning-tree`.
- **VLAN filtering is off by default:** Setting `vlan_filtering 1` turns the bridge into an IEEE 802.1Q VLAN-aware switch. Each port then gets VLAN memberships with `bridge vlan add`, where `pvid untagged` sets the Port VLAN ID (PVID) for untagged access-port frames and strips the 802.1Q tag on egress.

For example, `bridge vlan add dev veth-b1 vid 10 pvid untagged` makes `veth-b1` an access port in VLAN 10: frames arriving from `ns1` are tagged internally with VLAN 10, forwarded only to other VLAN 10 ports, and sent out untagged.

```mermaid
flowchart TD
  subgraph BR["br0 (vlan_filtering=1, stp_state=0)"]
    P1["veth-b1 · VLAN 10"]
    P2["veth-b2 · VLAN 10"]
    P3["veth-b3 · VLAN 20"]
  end
  N1["ns1 · eth-br 10.20.0.1/24"] <--> P1
  N2["ns2 · eth-br 10.20.0.2/24"] <--> P2
  N3["ns3 · eth-br 10.20.0.3/24"] <--> P3
```

**Predict.** You will attach `ns1` (`10.20.0.1/24`) and `ns2` (`10.20.0.2/24`) to `br0` in VLAN 10, and `ns3` (`10.20.0.3/24`) to `br0` in VLAN 20—even though all three share the `10.20.0.0/24` IP subnet. What happens when `ns1` pings `10.20.0.2`, and what happens when `ns1` pings `10.20.0.3`?

**Task 3.** Create namespace `ns3` (with `lo` up) and VLAN-filtering bridge `br0` (`stp_state 0`, `vlan_filtering 1`). Connect `ns1`, `ns2` and `ns3` to `br0` via `veth-b1`, `veth-b2` and `veth-b3` (named `eth-br` inside each namespace), addressed `10.20.0.1/24`, `10.20.0.2/24` and `10.20.0.3/24`. Put `veth-b1` and `veth-b2` in VLAN 10 (`pvid untagged`) and `veth-b3` in VLAN 20 (`pvid untagged`), removing default VLAN 1 from all three ports.

```bash on:labhost
ip netns add ns3
ip -n ns3 link set lo up

ip link add br0 type bridge vlan_filtering 1 stp_state 0
ip link set br0 up

for pair in "1:ns1:10.20.0.1/24:10" "2:ns2:10.20.0.2/24:10" "3:ns3:10.20.0.3/24:20"; do
  IFS=: read -r idx ns addr vid <<<"$pair"
  ip link add "veth-b${idx}" type veth peer name "tmp-b${idx}"
  ip link set "tmp-b${idx}" netns "$ns"
  ip -n "$ns" link set "tmp-b${idx}" name eth-br
  ip link set "veth-b${idx}" master br0
  ip link set "veth-b${idx}" up
  bridge vlan del dev "veth-b${idx}" vid 1
  bridge vlan add dev "veth-b${idx}" vid "$vid" pvid untagged
  ip -n "$ns" addr add "$addr" dev eth-br
  ip -n "$ns" link set eth-br up
done
```

Verify VLAN assignments, test `ns1` → `ns2` (same VLAN) and the "what if" test `ns1` → `ns3` (different VLAN), then inspect the FDB and `ifindex`/`iflink` mapping on `veth-b1`:

```bash on:labhost
bridge vlan show
ip netns exec ns1 ping -c 2 -W 1 10.20.0.2
ip netns exec ns1 ping -c 2 -W 1 10.20.0.3 || true
bridge fdb show br br0 | grep -v permanent
cat /sys/class/net/veth-b1/ifindex /sys/class/net/veth-b1/iflink
```

Expected output (trimmed):

```text
port              vlan-id
br0               1 PVID Egress Untagged
veth-b1           10 PVID Egress Untagged
veth-b2           10 PVID Egress Untagged
veth-b3           20 PVID Egress Untagged
2 packets transmitted, 2 received, 0% packet loss
2 packets transmitted, 0 received, 100% packet loss
b6:b8:38:6a:a2:d4 dev veth-b1 vlan 10 master br0
46:b5:e8:7b:1f:f2 dev veth-b2 vlan 10 master br0
```

**What you just saw.** `ns1` reached `ns2` immediately and `br0` learned both MAC addresses under `vlan 10` in the FDB. Even though `ns3` has an IP in the same `10.20.0.0/24` subnet, `ns1`'s ARP broadcast entered `veth-b1` in VLAN 10 and `br0` refused to flood it out `veth-b3` (VLAN 20), so the ping suffered 100% loss. Checking `/sys/class/net/veth-b1/ifindex` and `iflink` also showed how the host side identifies the exact peer interface inside `ns1`—the same kernel mechanism you use to find which host-side `veth` belongs to which container.

<details class="deeper"><summary>Going deeper: inside the Linux bridge, and the 802.1Q tag</summary>

When an interface joins a bridge, the kernel registers a receive handler on it (`br_handle_frame`), so every frame arriving on that port goes to the bridge instead of the port's own IP stack.

**Per-frame steps.** For each frame the bridge (1) works out the VLAN: the 802.1Q tag if there is one, otherwise the port's PVID, and drops the frame if the port isn't a member of that VLAN; (2) learns the source MAC address, port and VLAN into the FDB; (3) looks up the destination MAC address in that VLAN. A hit forwards out one port. A miss, a broadcast or a multicast floods every other port that is a member of the VLAN. (4) On egress, the port's `untagged` flag decides whether the tag is removed.

**The tag.** An 802.1Q tag is 4 bytes inserted after the source MAC address: a 16-bit Tag Protocol Identifier (`0x8100`), then 3 bits of priority (the Priority Code Point, PCP), 1 Drop Eligible Indicator bit and a 12-bit VLAN ID (1–4094 usable; 0 and 4095 are reserved). Inside Linux the tag usually travels as metadata on the `sk_buff` (`skb->vlan_tci`), not in the packet bytes, so `tcpdump` on a bridge port may show it differently from the wire.

**Per-port switches.** `bridge link set dev veth-b1` accepts `learning off`, `flood off`, `hairpin on` (send frames back out the port they came in, used by some container networks) and `isolated on` (isolated ports can talk only to non-isolated ones, like a private VLAN).

**A common surprise.** If the `br_netfilter` module is loaded (container platforms often load it), and `net.bridge.bridge-nf-call-iptables` is 1, bridged IPv4 frames also pass through the IP firewall hooks. A host firewall rule can then drop traffic between two containers on the same bridge.

</details>

```show
title: One bridge, two VLANs, one subnet
text: Simulated. Task 3's br0 with vlan_filtering on. All three namespaces use 10.20.0.0/24.
simplifies: ARP and the echo are shown as single frames; the forwarding database is the table.
stage:
  nodes:
    br0: {at: [500, 80], kind: switch}
    ns1: {at: [200, 320], kind: host, label: "ns1 · VLAN 10"}
    ns2: {at: [500, 320], kind: host, label: "ns2 · VLAN 10"}
    ns3: {at: [800, 320], kind: host, label: "ns3 · VLAN 20"}
  links:
    - {a: br0, b: ns1, a_if: veth-b1, b_if: eth-br}
    - {a: br0, b: ns2, a_if: veth-b2, b_if: eth-br}
    - {a: br0, b: ns3, a_if: veth-b3, b_if: eth-br}
tables:
  "br0: bridge fdb":
    columns: [MAC, port, VLAN]
    rows: []
simulate:
  - caption: ns1 broadcasts an ARP request for 10.20.0.2. br0 learns ns1's MAC on veth-b1 in VLAN 10 and floods only VLAN 10 ports.
    send: [{path: [ns1, br0, ns2], label: "ARP · who has .2", color: "#1c7ed6"}]
    tables: {"br0: bridge fdb": {set: [[ns1 MAC, veth-b1, "10"]]}}
  - caption: ns2 answers, br0 learns its MAC, and the ping works.
    send: [{path: [ns2, br0, ns1], label: ARP reply, color: "#1c7ed6"}, {path: [ns1, br0, ns2], label: echo request, color: "#e8590c", at: 0.5}]
    tables: {"br0: bridge fdb": {set: [[ns2 MAC, veth-b2, "10"]]}}
  - caption: ns1's ARP for 10.20.0.3 floods VLAN 10 only. ns3 is in VLAN 20, never hears it, and the ping fails, though the IP subnet is the same.
    send: [{from: ns1, to: br0, label: "ARP · who has .3", color: "#1c7ed6"}, {from: br0, to: ns3, label: ARP, color: "#1c7ed6", drop: "veth-b3 is VLAN 20"}]
```

```quiz
question: "ns1 (VLAN 10) pings ns3 (VLAN 20), both in 10.20.0.0/24. What happens?"
choices:
  - text: "It fails: ns1's ARP request is flooded only to VLAN 10 ports, so ns3 never answers"
    correct: true
    why: "VLAN filtering separates broadcast domains even when the IP subnet is shared."
  - text: "It works, because they share a subnet"
    why: "A shared subnet means nothing if the frames can't reach each other at layer 2."
  - text: "br0 routes it between VLANs"
    why: "br0 is a layer 2 switch; it has no address in either VLAN and doesn't route."
```

```quiz
question: "Why are Linux bridges created with STP off?"
choices:
  - text: "A host's bridge of containers has no layer 2 loops, and STP would add a 30-second listening and learning delay"
    correct: true
    why: "With no loops to break, STP only costs time."
  - text: "Linux doesn't support STP"
    why: "It does; stp_state 1 turns it on."
  - text: "VLAN filtering replaces STP"
    why: "VLANs separate domains; they don't prevent loops."
```

## Part 4 — Routing between namespaces, policy routing and VRFs

**Why it exists.** Layer 2 bridges keep traffic inside one broadcast domain; moving packets between subnets—or isolating overlapping subnets inside one router—requires layer 3 forwarding, policy routing and VRFs.

**How it works.** Turning any Linux namespace into a router takes one per-namespace sysctl: `net.ipv4.ip_forward=1` (`ip-sysctl.html`). When a packet arrives whose destination IP is not local, the kernel consults the Routing Policy Database (RPDB, `ip-rule(8)`) before reading a routing table.

By default, every namespace has three RPDB rules evaluated in ascending priority order:

| Priority | Rule | Purpose |
|---|---|---|
| `0` | `from all lookup local` | Local interface addresses and broadcasts (highest priority) |
| `32766` | `from all lookup main` | The normal Forwarding Information Base (FIB) shown by `ip route` |
| `32767` | `from all lookup default` | Empty fallback table |

You can insert custom rules at lower priority numbers (for example `pref 200`) to steer traffic based on source prefix, ingress interface or firewall mark into a separate numbered routing table (such as table `100`)—exactly the mechanism behind Policy-Based Routing (PBR) in `routing-pbr`.

```mermaid
flowchart TD
  PKT["Packet enters rtr (ip_forward=1)"] --> R0["Rule 0: lookup local"]
  R0 -->|"not local"| R200["Rule 200: from 10.30.1.0/24 lookup 100"]
  R200 -->|"match"| T100["Table 100: 10.30.2.0/24 dev rtr-b"]
  R200 -->|"no match"| R1000["Rule 1000: lookup l3mdev-table"]
  R1000 -->|"iface in vrf-red"| T200["Table 200 (vrf-red): 10.99.0.0/24"]
  R1000 -->|"no VRF"| RMAIN["Rule 32766: lookup main"]
```

A Linux VRF device (`ip link add vrf-red type vrf table 200`) automates this pattern for tenant isolation (`vrf.html`, linking back to `routing-vrf-lite` and `mpls-l3vpn`). Creating the first VRF automatically installs rule `1000: from all lookup [l3mdev-table]`. Any interface enslaved to `vrf-red` (`ip link set dum-red master vrf-red`) has its connected routes placed into table `200` instead of `main`, and packets arriving on it are looked up only in table `200`.

**Predict.** After you enslave `dum-red` (`10.99.0.1/24`) to `vrf-red` (table `200`) inside `rtr`, will `10.99.0.0/24` appear in `ip -n rtr route show` (the `main` table), or only in `ip -n rtr route show vrf vrf-red`?

**Task 4.** Create namespace `rtr` with `net.ipv4.ip_forward=1`, connect `ns1` (`ns1-rtr`, `10.30.1.2/24`) and `ns3` (`ns3-rtr`, `10.30.2.2/24`) through `rtr` (`rtr-a` `10.30.1.1/24` and `rtr-b` `10.30.2.1/24`) with static routes so `ns1` reaches `ns3`. In `rtr`, add policy routing table `100` (`10.30.2.0/24 dev rtr-b`) with rule `from 10.30.1.0/24 lookup 100 pref 200`, and create VRF `vrf-red` (table `200`) with dummy interface `dum-red` (`10.99.0.1/24`) enslaved to it.

```bash on:labhost
ip netns add rtr
ip -n rtr link set lo up
ip netns exec rtr sysctl -w net.ipv4.ip_forward=1

ip link add rtr-a type veth peer name ns1-rtr
ip link set rtr-a netns rtr
ip link set ns1-rtr netns ns1
ip link add rtr-b type veth peer name ns3-rtr
ip link set rtr-b netns rtr
ip link set ns3-rtr netns ns3

ip -n rtr addr add 10.30.1.1/24 dev rtr-a
ip -n rtr link set rtr-a up
ip -n rtr addr add 10.30.2.1/24 dev rtr-b
ip -n rtr link set rtr-b up

ip -n ns1 addr add 10.30.1.2/24 dev ns1-rtr
ip -n ns1 link set ns1-rtr up
ip -n ns1 route add 10.30.2.0/24 via 10.30.1.1 dev ns1-rtr

ip -n ns3 addr add 10.30.2.2/24 dev ns3-rtr
ip -n ns3 link set ns3-rtr up
ip -n ns3 route add 10.30.1.0/24 via 10.30.2.1 dev ns3-rtr

ip -n rtr route add 10.30.2.0/24 dev rtr-b table 100
ip -n rtr rule add from 10.30.1.0/24 lookup 100 pref 200

ip -n rtr link add vrf-red type vrf table 200
ip -n rtr link set vrf-red up
ip -n rtr link add dum-red type dummy
ip -n rtr link set dum-red master vrf-red
ip -n rtr addr add 10.99.0.1/24 dev dum-red
ip -n rtr link set dum-red up
```

Verify forwarding, the RPDB rules, table `100`, and VRF `vrf-red`:

```bash on:labhost
ip netns exec ns1 ping -c 3 -W 1 10.30.2.2
ip -n rtr rule show
ip -n rtr route show table 100
ip -n rtr route show vrf vrf-red
```

Expected output:

```text
3 packets transmitted, 3 received, 0% packet loss
0:	from all lookup local
200:	from 10.30.1.0/24 lookup 100
1000:	from all lookup [l3mdev-table]
32766:	from all lookup main
32767:	from all lookup default
10.30.2.0/24 dev rtr-b scope link
10.99.0.0/24 dev dum-red proto kernel scope link src 10.99.0.1
```

**What you just saw.** `rtr` forwarded packets between `ns1` and `ns3` using rule `200` and table `100` before ever reaching `main`. Creating `vrf-red` automatically inserted rule `1000: from all lookup [l3mdev-table]`, and enslaving `dum-red` isolated `10.99.0.0/24` inside table `200`—completely invisible to `ip -n rtr route show` (`main`). This is the exact kernel machinery FRR uses under the hood whenever you configure `vrf` in a routing lab.

<details class="deeper"><summary>Going deeper: how a VRF changes lookups, sockets and the local table</summary>

A Linux VRF is a network device that acts as a **layer 3 master** (`l3mdev`) for the interfaces enslaved to it. The rule at priority 1000 asks one question: does this packet's ingress interface, or the socket's bound device, belong to a VRF? If yes, the lookup uses that VRF's table and stops there.

**Outgoing traffic.** A process inside a namespace with VRFs must say which VRF it means. `ip vrf exec vrf-red ping 10.99.0.5` runs the command in a control group (cgroup v2) with a small Berkeley Packet Filter (BPF) program, so every socket it creates is bound to `vrf-red`, the same effect as the `SO_BINDTODEVICE` socket option. Without that, the process uses the `main` table and never sees routes in table 200.

**Incoming connections.** By default, a TCP or UDP socket listening outside any VRF does not accept connections that arrive on VRF interfaces. `net.ipv4.tcp_l3mdev_accept=1` (and `udp_l3mdev_accept`) lets one listener serve every VRF, which is how a single `sshd` can be reached in several VRFs.

**Local addresses.** When an interface joins a VRF, the kernel moves its local and connected routes into the VRF's table, so `ip route show table 200` lists them, and the `local` table (rule priority 0) holds only addresses outside any VRF.

**Inside a table.** Each table is a compressed prefix tree (an LC-trie, `fib_trie`). The lookup returns the longest matching prefix; among equal prefixes it prefers the lower metric. `ip route get 10.30.2.2 from 10.30.1.2 iif rtr-a` asks the kernel exactly which rule and route a packet would use, without sending one.

</details>

```show
title: rtr checks its rules before its tables
text: Simulated. Task 4's rtr namespace forwards ns1's packet with destination ns3, and holds a VRF.
simplifies: rtr's three interfaces and two tables only; the local table and ARP are not shown.
stage:
  nodes:
    ns1: {at: [100, 200], kind: host, label: "ns1: 10.30.1.2"}
    rtr: {at: [500, 200], kind: router, label: "rtr · ip_forward=1"}
    ns3: {at: [900, 200], kind: host, label: "ns3: 10.30.2.2"}
    dum: {at: [500, 380], kind: host, label: "dum-red · vrf-red"}
  links:
    - {a: ns1, b: rtr, b_if: rtr-a}
    - {a: rtr, b: ns3, a_if: rtr-b}
    - {a: rtr, b: dum}
tables:
  "rtr: lookup":
    columns: [step, result]
    rows: []
simulate:
  - caption: ns1 sends to destination 10.30.2.2. It isn't local to rtr, so rule 0 (local) doesn't match.
    send: [{from: ns1, to: rtr, label: "src 10.30.1.2 · dst 10.30.2.2", color: "#e8590c"}]
    tables: {"rtr: lookup": {set: [[rule 0 local, no match]]}}
  - caption: Rule 200 matches the source 10.30.1.0/24, so rtr reads table 100, which sends it out egress interface rtr-b. The main table is never read.
    tables: {"rtr: lookup": {set: [[rule 200 → table 100, "10.30.2.0/24 dev rtr-b"]]}}
    send: [{from: rtr, to: ns3, label: forwarded, color: "#e8590c"}]
  - caption: dum-red's 10.99.0.0/24 lives only in table 200, vrf-red's table. ip route show (main) doesn't list it; ip route show vrf vrf-red does.
    tables: {"rtr: lookup": {set: [["main table", "no 10.99.0.0/24"], ["table 200 (vrf-red)", "10.99.0.0/24 dev dum-red"]]}}
```

```quiz
question: "After enslaving dum-red to vrf-red (table 200), where does 10.99.0.0/24 appear?"
choices:
  - text: "Only in ip route show vrf vrf-red, not in the main table"
    correct: true
    why: "Enslaving moves an interface's connected routes into the VRF's table."
  - text: "In both tables"
    why: "The routes move; they aren't copied."
  - text: "Only in the main table"
    why: "That's where they'd be before enslaving."
```

```quiz
question: "A packet with source 10.30.1.2 arrives at rtr. Why is table 100 consulted before main?"
choices:
  - text: "Rule 200 matches its source and has a lower priority number than main's rule 32766"
    correct: true
    why: "The routing policy database is read in ascending priority order."
  - text: "Table 100 has a more specific route"
    why: "Longest prefix match happens inside a table; which table comes first is decided by the rules."
  - text: "Numbered tables always come first"
    why: "Only rules decide the order; a table with no rule is never read."
```

## Part 5 — NAT and filtering in the path

**Why it exists.** Containers on a host almost always receive private IP addresses (such as `10.50.0.2/24` or Docker's `172.17.0.2/16`) that upstream routers (`gw`) know nothing about. Without NAT, packets from a container can leave the host, but replies are dropped upstream because `gw` has no return route to the private namespace subnet.

**How it works.** Every packet traversing the Linux IP stack passes through a subset of five Netfilter hooks (`nft(8)`, Netfilter hooks reference):

```mermaid
flowchart LR
  IN["Ingress iface"] --> PRE["prerouting (DNAT)"]
  PRE --> RD1{"Routing decision"}
  RD1 -->|"local dest"| INPUT["input"]
  INPUT --> LOC["Local process"]
  LOC --> RD2{"Routing decision"}
  RD2 --> OUTPUT["output"]
  OUTPUT --> POST["postrouting (SNAT / masquerade)"]
  RD1 -->|"forwarded"| FWD["forward"]
  FWD --> POST
  POST --> OUT["Egress iface"]
```

- **`prerouting`:** runs before the routing lookup; used for Destination NAT (DNAT) and port forwarding.
- **`input`:** runs for packets destined to a local socket on the host.
- **`forward`:** runs for packets routed from one interface to another (only reached when `net.ipv4.ip_forward=1`).
- **`output`:** runs for locally originated packets.
- **`postrouting`:** runs after the routing decision, right before the packet leaves the egress interface; used for Source NAT (SNAT) and `masquerade`.

When `labhost` forwards a packet from `ns-nat` (`10.50.0.2`) toward `ext` (`192.168.20.10`), the packet walks `prerouting` → `forward` → `postrouting`. A `masquerade` rule in `postrouting` matching egress interface `eth1` rewrites the source address to `eth1`'s own IP (`192.168.10.10`) and records the translation in the kernel connection tracking table (`conntrack(8)`). When `ext`'s reply returns to `192.168.10.10`, `conntrack` matches the reverse tuple in `prerouting` and restores destination address `10.50.0.2` automatically. This is **exactly** how Docker's default bridge network lets containers reach external networks—you will see it again in `platform-docker`.

```figure
type: stack
title: ICMP echo request from ns-nat to ext, before and after masquerade
layers:
  - {name: Ethernet, bytes: 14}
  - {name: IPv4 src, bytes: 4, highlight: true}
  - {name: IPv4 dst, bytes: 4}
  - {name: ICMP, bytes: 8}
hops:
  - {at: "ns-nat → labhost", values: {Ethernet: "nat-eth0 → veth-nat", IPv4 src: "10.50.0.2", IPv4 dst: "192.168.20.10", ICMP: "Echo req"}}
  - {at: "labhost → gw", values: {Ethernet: "labhost → gw", IPv4 src: "192.168.10.10", IPv4 dst: "192.168.20.10", ICMP: "Echo req"}}
  - {at: "gw → ext", values: {Ethernet: "gw → ext", IPv4 src: "192.168.10.10", IPv4 dst: "192.168.20.10", ICMP: "Echo req"}}
```

```show
title: Masqueraded ping crossing labhost–gw–ext
text: Simulate shows the rewritten source address; Live captures real ICMP on labhost:eth1 after Task 5.
live:
  link: labhost:eth1
  filter: icmp
  label: ICMP
  color: "#e8590c"
simulate:
  - caption: "Inside labhost, ns-nat sends an echo request with source address 10.50.0.2 and destination address 192.168.20.10. It crosses veth-nat into labhost's own stack, which routes it: prerouting, then forward, then postrouting, with egress interface eth1."
    ports: {labhost:eth1: {text: "postrouting", tone: info}}
  - caption: The masquerade rule in postrouting matches egress interface eth1 and rewrites the source address to eth1's own 192.168.10.10. conntrack records the translation. gw routes the request on to ext.
    send:
      - path: [labhost, gw, ext]
        label: "Echo req src=192.168.10.10"
        color: "#e8590c"
        pdu: {proto: ICMP echo request, Src IP: 192.168.10.10, Dst IP: 192.168.20.10, Was: "src 10.50.0.2"}
        tag: [Src IP]
    ports: {labhost:eth1: {text: "masquerade", tone: ok}}
  - caption: ext replies with destination address 192.168.10.10, labhost's own address on the gw link, so gw knows exactly where to send it.
    send:
      - path: [ext, gw, labhost]
        label: "Echo reply dst=192.168.10.10"
        color: "#c2255c"
        pdu: {proto: ICMP echo reply, Src IP: 192.168.20.10, Dst IP: 192.168.10.10}
        tag: [Dst IP]
  - caption: "In prerouting, conntrack matches the reply to the entry it made for the request and restores destination address 10.50.0.2. labhost routes it down veth-nat, and ns-nat gets its reply without ever knowing its address was changed."
    ports: {labhost:eth1: {text: "conntrack · un-NAT", tone: ok}}
```

<details class="deeper"><summary>Going deeper: how conntrack and NAT keep state</summary>

Connection tracking groups packets into **connections**, each identified by two tuples: the original direction (source and destination address, protocol, and ports or ICMP id) and the expected reply direction.

**NAT is decided once.** The `nat` chains run only for the first packet of a new connection. The masquerade decision is stored in the conntrack entry by rewriting its reply tuple (`dst=192.168.10.10` in Task 5's output). Every later packet in either direction is translated from that entry without reading the chain again. That is why a new NAT rule does not affect connections that already exist.

**Keeping tuples unique.** If two inside hosts use the same source port to the same server, masquerade changes one of the source ports (or ICMP ids) so the reply tuples differ.

**States.** Each packet gets a state that firewall rules can match with `ct state`: `new` (first packet), `established` (seen in both directions), `related` (an ICMP error or a helper-opened data connection belonging to an existing one) and `invalid` (doesn't fit any entry).

**Timeouts.** Entries expire if idle. Linux defaults include 30 s for ICMP (`nf_conntrack_icmp_timeout`), 30 s for one-way UDP and 120 s once replies are seen (`nf_conntrack_udp_timeout`, `_stream`), and 432,000 s (5 days) for an established TCP connection.

**Chain priorities.** In `nftables`, `priority srcnat` is 100 and `dstnat` is -100. `masquerade` differs from `snat to 192.168.10.10` in two ways: it looks up the egress interface's address for each new connection, and it deletes its entries when that interface goes down.

</details>

**Predict.** Before you add the `nftables` masquerade rule—with `net.ipv4.ip_forward=1` already turned on—what happens when `ns-nat` (`10.50.0.2`) pings `192.168.20.10`? Does the request reach `gw`, and why does `ns-nat` get no reply?

**Task 5.** Create namespace `ns-nat` (`nat-eth0`, `10.50.0.2/24`, default route via `10.50.0.1`) connected to `veth-nat` (`10.50.0.1/24`) in `labhost`. Enable IPv4 forwarding on `labhost`, test a ping to `192.168.20.10` (expecting failure), then add an `nftables` table `ip lab_nat` with a `postrouting` chain that runs `oifname "eth1" masquerade` so `ns-nat` reaches `ext`.

```bash on:labhost
ip netns add ns-nat
ip -n ns-nat link set lo up
ip link add veth-nat type veth peer name nat-eth0
ip link set nat-eth0 netns ns-nat
ip addr add 10.50.0.1/24 dev veth-nat
ip link set veth-nat up
ip -n ns-nat addr add 10.50.0.2/24 dev nat-eth0
ip -n ns-nat link set nat-eth0 up
ip -n ns-nat route add default via 10.50.0.1 dev nat-eth0

sysctl -w net.ipv4.ip_forward=1
ip netns exec ns-nat ping -c 2 -W 1 192.168.20.10 || true

nft add table ip lab_nat
nft 'add chain ip lab_nat postrouting { type nat hook postrouting priority srcnat; policy accept; }'
nft add rule ip lab_nat postrouting oifname "eth1" masquerade
```

Verify with a ping (or click **Ping ext from ns-nat with masquerade (Part 5)** in **Tests** and inspect **Flows → History**), then read the `nftables` ruleset and `conntrack` table:

```bash on:labhost
ip netns exec ns-nat ping -c 3 -W 1 192.168.20.10
nft list table ip lab_nat
conntrack -L -p icmp
```

Expected output (trimmed):

```text
3 packets transmitted, 3 received, 0% packet loss
table ip lab_nat {
	chain postrouting {
		type nat hook postrouting priority srcnat; policy accept;
		oifname "eth1" masquerade
	}
}
icmp     1 29 src=10.50.0.2 dst=192.168.20.10 type=8 code=0 id=715 src=192.168.20.10 dst=192.168.10.10 type=0 code=0 id=715 mark=0 use=1
```

**What you just saw.** Without the `masquerade` rule, `labhost` forwarded the echo request to `gw` with source address `10.50.0.2`; `gw` had no route back to `10.50.0.0/24`, so the reply never returned. Once `postrouting` masqueraded egress traffic on `eth1`, `conntrack -L` recorded both directions in one entry: original source `10.50.0.2` → destination `192.168.20.10`, and expected reply source `192.168.20.10` → destination `192.168.10.10`. That single stateful entry is how `labhost` knew to translate the returning reply back to `10.50.0.2` and deliver it down `veth-nat`.

```quiz
question: "Before the masquerade rule, ns-nat (10.50.0.2) pings 192.168.20.10. Why is there no reply?"
choices:
  - text: "The request reaches ext with source 10.50.0.2, and gw has no route back to 10.50.0.0/24"
    correct: true
    why: "Forwarding works outbound; the reply has nowhere to go."
  - text: "labhost drops it because forwarding is off"
    why: "ip_forward is already on, so the request leaves labhost."
  - text: "ext's firewall blocks ICMP"
    why: "Nothing blocks ICMP; the missing piece is a return route or NAT."
```

```quiz
question: "At which Netfilter hook does masquerade rewrite the source address?"
choices:
  - text: "postrouting, after the routing decision has chosen eth1 as egress interface"
    correct: true
    why: "Source NAT needs to know the egress interface, and therefore its address."
  - text: "prerouting"
    why: "prerouting is for destination NAT, before the routing decision."
  - text: "input"
    why: "input is for packets addressed to labhost itself; forwarded packets never pass it."
```

## Part 6 — Put it together: a mini containerlab by hand

**Why it exists.** Containerlab's magic disappears once you have built its pieces yourself. Every node in a PYITE lab is simply a container with its own network namespace, and every link in `lab.yaml` is a `veth` pair whose ends containerlab moves into the two node namespaces and renames to `eth1`, `eth2`, or `e1-1` (containerlab networking manual).

**How it works.** When you ran `labctl start platform-linux-namespaces`, containerlab performed the exact sequence you have practised in Parts 1 and 2:

1. Start each node container (`labhost`, `gw`, `ext`), which gives each one its own network namespace.
2. For each link in `lab.yaml` (such as `labhost:eth1 -- gw:eth1`), create a `veth` pair in the VM's root namespace.
3. Move one end into `labhost`'s network namespace and rename it `eth1`; move the other end into `gw`'s network namespace and rename it `eth1`.
4. Bring both ends up and run each node's startup config.

```mermaid
flowchart LR
  subgraph MINI["Your mini-lab inside labhost"]
    R1["clab-r1 (netns)<br/>eth1: 192.168.60.1/24"] <-->|"veth pair"| H1["clab-h1 (netns)<br/>eth1: 192.168.60.10/24"]
  end
  subgraph REAL["Real PYITE lab in the VM"]
    LH["labhost (container netns)<br/>eth1: 192.168.10.10/24"] <-->|"veth pair"| GW["gw (container netns)<br/>eth1: 192.168.10.1/24"]
  end
```

**Predict.** Inside your hand-built `clab-r1` and `clab-h1` namespaces, both interfaces will be named `eth1`—yet neither collides with the other or with `labhost`'s own `eth1`. Why?

**Task 6.** Inside `labhost`, build a two-node containerlab-style mini-lab: create namespaces `clab-r1` and `clab-h1` (with `lo` up), join them with a `veth` pair whose ends are renamed to `eth1` inside each namespace, configure `192.168.60.1/24` on `clab-r1` and `192.168.60.10/24` (with default route via `192.168.60.1`) on `clab-h1`, and verify `clab-h1` reaches `clab-r1`.

```bash on:labhost
ip netns add clab-r1
ip netns add clab-h1
ip -n clab-r1 link set lo up
ip -n clab-h1 link set lo up

ip link add clab-veth0 type veth peer name clab-veth1
ip link set clab-veth0 netns clab-r1
ip link set clab-veth1 netns clab-h1
ip -n clab-r1 link set clab-veth0 name eth1
ip -n clab-h1 link set clab-veth1 name eth1

ip -n clab-r1 addr add 192.168.60.1/24 dev eth1
ip -n clab-r1 link set eth1 up
ip -n clab-h1 addr add 192.168.60.10/24 dev eth1
ip -n clab-h1 link set eth1 up
ip -n clab-h1 route add default via 192.168.60.1 dev eth1
```

Verify your mini-lab inside `labhost`:

```bash on:labhost
ip -n clab-r1 -br addr
ip -n clab-h1 -br addr
ip netns exec clab-h1 ping -c 3 -W 1 192.168.60.1
```

Expected output:

```text
lo               UNKNOWN        127.0.0.1/8 ::1/128
eth1@if17        UP             192.168.60.1/24 fe80::...
lo               UNKNOWN        127.0.0.1/8 ::1/128
eth1@if18        UP             192.168.60.10/24 fe80::...
3 packets transmitted, 3 received, 0% packet loss
```

Now compare what you just built with the real PYITE lab you are sitting inside. This command runs on the PYITE VM itself, not in a lab node: open a shell there (`limactl shell pyite` on macOS and Linux) and run it read-only, changing nothing:

```console
sudo containerlab inspect --name platform-linux-namespaces
```

Sample output from the running lab:

```text
│                 Name                 │     Kind/Image    │  State  │   IPv4/6 Address  │
├──────────────────────────────────────┼───────────────────┼─────────┼───────────────────┤
│ nf-platform-linux-namespaces-ext     │ linux             │ running │ 172.20.20.2       │
│                                      │ pyite/host:latest │         │ 3fff:172:20:20::2 │
├──────────────────────────────────────┼───────────────────┼─────────┼───────────────────┤
│ nf-platform-linux-namespaces-gw      │ linux             │ running │ 172.20.20.3       │
│                                      │ pyite/frr:latest  │         │ 3fff:172:20:20::3 │
├──────────────────────────────────────┼───────────────────┼─────────┼───────────────────┤
│ nf-platform-linux-namespaces-labhost │ linux             │ running │ 172.20.20.4       │
│                                      │ pyite/host:latest │         │ 3fff:172:20:20::4 │
```

**What you just saw.** Both `clab-r1` and `clab-h1` hold an interface named `eth1` with zero naming conflict because interface names are scoped to each network namespace. Look at the `@ifN` numbers in `ip -br addr`: `clab-r1`'s `eth1@if17` points straight to `clab-h1`'s `eth1`, and `clab-h1`'s `eth1@if18` points straight back to `clab-r1`. That is the exact same topology containerlab assembled for `nf-platform-linux-namespaces-labhost`, `gw` and `ext`—plus a management `eth0` (`172.20.20.0/24`) attached to a Docker bridge, which you will dissect next in `platform-docker`.

> **Think about it:** Containerlab connects every node's `eth0` to a shared management bridge (`172.20.20.0/24`), while its data-plane links (`eth1`, `eth2`) are point-to-point `veth` pairs directly between containers. Why doesn't a broadcast storm on `eth1` ever take down `eth0`?

```show
title: What containerlab does for every link
text: Simulated. Task 6's mini-lab, built the way containerlab builds labhost–gw.
simplifies: Two namespaces and one link; containerlab also starts containers and runs startup configs.
stage:
  nodes:
    root: {at: [500, 60], kind: router, label: labhost namespace}
    r1: {at: [200, 300], kind: router, label: clab-r1}
    h1: {at: [800, 300], kind: host, label: clab-h1}
  links:
    - {a: r1, b: h1, a_if: eth1, b_if: eth1}
simulate:
  - caption: A veth pair is created in labhost's namespace, with two temporary names.
  - caption: One end moves into clab-r1 and the other into clab-h1, and each is renamed eth1. Names are per namespace, so neither clashes with the other or with labhost's own eth1.
    ports: {r1:eth1: {text: eth1, tone: ok}, h1:eth1: {text: eth1, tone: ok}}
  - caption: Addresses and a default route go on, and clab-h1 reaches clab-r1 at 192.168.60.1.
    send: [{from: h1, to: r1, label: "echo request · dst 192.168.60.1", color: "#e8590c"}, {from: r1, to: h1, label: echo reply, color: "#c2255c", at: 0.5}]
```

```quiz
question: "Why can clab-r1, clab-h1 and labhost all have an interface called eth1?"
choices:
  - text: "Interface names are unique only within a network namespace"
    correct: true
    why: "Each namespace has its own list of interfaces, so names can repeat across namespaces."
  - text: "The kernel renames duplicates automatically"
    why: "Nothing is renamed; the names really are all eth1."
  - text: "They share one eth1 device"
    why: "Each is a separate veth end in its own namespace."
```

```quiz
question: "For each link in lab.yaml, what does containerlab create?"
choices:
  - text: "A veth pair whose ends are moved into the two nodes' namespaces and renamed"
    correct: true
    why: "That's exactly what you did by hand in Task 6."
  - text: "A Linux bridge shared by both nodes"
    why: "Point-to-point links are plain veth pairs; no bridge is involved."
  - text: "A VXLAN tunnel"
    why: "Nodes on one host are joined with veth; tunnels are only needed across hosts."
```

## Implementation notes

- **BusyBox `nsenter` vs `util-linux` `lsns`:** `pyite/host` is Alpine Linux with BusyBox `nsenter` (which uses `-n/var/run/netns/<name>` rather than `--net=`) and does not ship `lsns`. Use `ip netns list`, `ls -la /var/run/netns`, and `readlink /proc/self/ns/net` on Alpine.
- **Docker's pre-existing `table ip nat`:** Inside `labhost`, `nft list ruleset` already shows a `table ip nat` managed by `iptables-nft` with `DOCKER_OUTPUT` and `DOCKER_POSTROUTING` rules redirecting `127.0.0.11` for Docker's embedded Domain Name System (DNS) resolver. Creating a separate `table ip lab_nat` avoids colliding with `iptables-nft`.
- **Linux bridge defaults:** Unlike managed hardware switches, `ip link add br0 type bridge` starts with `stp_state 0` and `vlan_filtering 0`. Forgetting `vlan_filtering 1` causes the bridge to ignore `bridge vlan` assignments and forward all frames in one flat domain.
- **Per-namespace `ip_forward` inheritance:** New namespaces created with `ip netns add` inherit their initial `net.ipv4.ip_forward` value from the host's `init_net` rather than the caller's container namespace, so always set `ip_forward` explicitly.

## Verify

Run all checks from the **Checks** panel, or in a terminal:

```console
labctl check platform-linux-namespaces
```

## Further consideration

1. **VRF vs network namespace:** Both a Linux VRF device (`type vrf`) and a network namespace (`ip netns`) let one Linux kernel hold overlapping IP prefixes in separate routing tables. What can a network namespace isolate that a VRF cannot (think of listening sockets on `0.0.0.0`, `nftables` rulesets, and `sysctl` parameters), and when is a VRF preferable inside a router like FRR?
2. **Container Network Interface (CNI) plugins:** Kubernetes pods and Docker containers are wired up with the exact `netns` + `veth` + `bridge` + `nftables` primitives you built here. What happens to host Central Processing Unit (CPU) and FDB scale when a single server hosts 200 containers on one Linux bridge, and why do some CNI plugins replace the bridge with routed `veth` pairs or `ipvlan`?
3. **Debugging a stripped container:** Production container images often omit `ip`, `ss`, `tcpdump` and even a shell. Using only `nsenter -t <pid> -n` from the host, how would you capture packets and inspect routes inside a running container without modifying its image?
4. **Hairpinning and `conntrack`:** In Part 5, `masquerade` used `conntrack` to remember every translated flow. What happens when a NAT gateway's `conntrack` table fills up under a flood of short-lived connections, and which `sysctl` (`net.netfilter.nf_conntrack_max`) and counter would reveal the drops?

## Reference

- [ip-netns(8)](https://man7.org/linux/man-pages/man8/ip-netns.8.html): creating, listing and executing commands inside named network namespaces (Part 1).
- [Linux kernel documentation: Virtual Routing and Forwarding (VRF)](https://docs.kernel.org/networking/vrf.html): l3mdev rule at preference 1000, local and connected routes moved to the VRF table, `SO_BINDTODEVICE`, `tcp_l3mdev_accept`/`udp_l3mdev_accept` (Going deeper).
- [ip-vrf(8)](https://man7.org/linux/man-pages/man8/ip-vrf.8.html): `ip vrf exec` needs cgroup v2 and loads a BPF program (Going deeper).
- [Linux kernel documentation: Netfilter conntrack sysctls](https://docs.kernel.org/networking/nf_conntrack-sysctl.html): ICMP 30 s, UDP 30 s / 120 s, TCP established 432,000 s (Going deeper).
- [network_namespaces(7)](https://man7.org/linux/man-pages/man7/network_namespaces.7.html): exact list of kernel networking resources isolated per network namespace (Part 1).
- [nsenter(1)](https://man7.org/linux/man-pages/man1/nsenter.1.html): entering an existing namespace by PID or `/var/run/netns` path (Part 1).
- [veth(4)](https://man7.org/linux/man-pages/man4/veth.4.html): virtual Ethernet device pairs, namespace traversal and peer `ifindex`/`iflink` semantics (Part 2).
- [bridge(8)](https://man7.org/linux/man-pages/man8/bridge.8.html): Linux bridge FDB (`bridge fdb`) and 802.1Q VLAN filtering (`bridge vlan`) (Part 3).
- [ip-rule(8)](https://man7.org/linux/man-pages/man8/ip-rule.8.html): Routing Policy Database rules, default priorities and custom routing tables (Part 4).
- [Linux Kernel VRF documentation](https://docs.kernel.org/networking/vrf.html): L3 master device (`l3mdev`) design, rule priority 1000 and per-VRF routing tables (Part 4).
- [Linux Kernel IP Sysctl documentation](https://docs.kernel.org/networking/ip-sysctl.html): `net.ipv4.ip_forward` and `net.ipv4.ip_default_ttl` per-namespace behaviour (Parts 1 and 4).
- [Linux kernel documentation: /proc/sys/net](https://docs.kernel.org/admin-guide/sysctl/net.html): `fb_tunnels_only_for_init_net`: `0` (default) creates fallback tunnels such as `gre0` in every namespace, `1` only in the initial namespace (PYITE's setting), `2` in none (Parts 1 and 2).
- [nft(8)](https://man7.org/linux/man-pages/man8/nft.8.html) and [nftables Netfilter hooks](https://wiki.nftables.org/wiki-nftables/index.php/Netfilter_hooks): the five Netfilter hooks, chain priorities and `masquerade` NAT (Part 5).
- [conntrack(8)](https://man7.org/linux/man-pages/man8/conntrack.8.html): inspecting stateful Netfilter connection tracking entries (Part 5).
- [Containerlab networking manual](https://containerlab.dev/manual/network/): how containerlab creates namespaces and wires `veth` pairs between nodes (Part 6).
