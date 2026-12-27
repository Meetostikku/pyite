# Namespaces, veth and bridges

## Before you start

Finish `hostnet-linux-stack` first. This lab builds on two things taught there: the kernel socket buffer (`sk_buff`), the structure that carries one packet through the kernel, and its path from a socket down to the Network Interface Card (NIC).

`switching-vlans`, `routing-vrf-lite` and `services-nat` help too, but you don't need them: every Linux mechanism this lab uses is explained here.

## Scenario

Every PYITE lab you have started is built from a handful of Linux kernel features. Containerlab, the tool that starts PYITE's labs, doesn't simulate hardware. It gives each node its own Linux network namespace, then joins the nodes with virtual cables (`veth` pairs), software switches (Linux bridges) and firewall rules (Netfilter). In this lab you build each of those by hand.

The network is small. `labhost` connects through an upstream router, `gw`, to an external server, `ext`. All of that already works: `labhost` can reach `ext` at `192.168.20.10`. Your work happens entirely inside `labhost`, and you never touch the PYITE Virtual Machine (VM) that runs the lab. Step by step you build:

1. two namespaces (Part 1), joined by a `veth` pair (Part 2);
2. a Linux bridge that separates its ports into Virtual LANs (VLANs) (Part 3);
3. a router namespace with policy routing and a Virtual Routing and Forwarding (VRF) device (Part 4);
4. Network Address Translation (NAT) with `nftables`, so a private namespace can reach `ext` (Part 5);
5. a two-node containerlab-style mini-lab, by hand (Part 6).

| Node | Role | Interfaces | Notes |
|---|---|---|---|
| `labhost` | Sandbox Linux host | `eth1` `192.168.10.10/24` → `gw` | IPv4 forwarding off at start; hosts all namespaces you build |
| `gw` | Upstream router (FRRouting, FRR) | `eth1` `192.168.10.1/24` → `labhost`, `eth2` `192.168.20.1/24` → `ext` | No route to private namespace subnets inside `labhost` |
| `ext` | External server | `eth1` `192.168.20.10/24` → `gw` | Target for NAT verification in Part 5 |

> **What's real here.** Everything you build in this lab is real. `labhost`, `gw` and `ext` are containers sharing the PYITE VM's one Linux kernel. So the namespaces, `veth` pairs, bridge, VRF and `nftables` rules you create inside `labhost` are the same kernel objects a Docker host or a Kubernetes node uses.
>
> Two nodes are stand-ins. `gw` is FRRouting in a container, playing the router your traffic leaves through. `ext` plays a server somewhere beyond it.
>
> Because `labhost` is itself a container, a few details differ from a bare Linux server, and the lab points them out where you meet them. A new namespace copies some defaults from the VM rather than from `labhost` (Part 1). PYITE's VM keeps some tunnel devices out of new namespaces (Part 1). `labhost` runs Alpine Linux, whose small tool set (BusyBox) changes some command syntax. Docker has already put a NAT table inside `labhost` (see **Implementation notes**). The `show` cards animate what the commands do; only Part 5's card can also show live traffic.

## Concepts for this lab

**One stack, many tenants.** A Linux machine normally has one network stack. That means one list of interfaces, one routing table and one Address Resolution Protocol (ARP) neighbor cache. It also means one set of firewall rules and one pool of Transmission Control Protocol (TCP) and User Datagram Protocol (UDP) ports.

Now try to run two separate routers, or twenty containers, on one Operating System (OS) kernel. Sharing that single stack breaks at once. Two processes can't both listen on TCP port 80 at the same Internet Protocol (IP) address. And one container's default route would take over everyone's traffic.

Linux solves this with five building blocks, which you combine like parts of a kit. Each Part of the lab builds one:

- **Network namespaces (`netns`)** give each container its own private copy of the whole network stack: interfaces, addresses, routes, neighbor tables, sockets, firewall rules and network settings. All copies share the one kernel. (Part 1)
- **Virtual Ethernet (`veth`) pairs** are a patch cable in software. A packet sent into one end comes out of the other end, which can sit in another namespace. (Part 2)
- **Linux bridges** are an Ethernet switch in software. Like a hardware switch, a bridge learns where each Media Access Control (MAC) address lives, in its Forwarding Database (FDB). It can also keep ports apart in VLANs, using the Institute of Electrical and Electronics Engineers (IEEE) 802.1Q standard. (Part 3)
- **Policy routing (`ip rule`) and VRF devices** let one namespace hold several separate routing tables. Rules pick the table, by source address or by the interface a packet came in on. (Part 4)
- **Netfilter and `nftables`** check and rewrite packets at five fixed points on their way through the kernel. Connection tracking (`conntrack`) remembers each conversation, which is what makes NAT work. (Part 5)

The diagram shows most of what you will build inside `labhost` (the router namespace of Part 4 and the mini-lab of Part 6 are left out). Each box outside `labhost (root netns)` is a namespace you create, and each line between a namespace and something else is a `veth` pair. The last arrow, from the `nftables` rule to `eth1`, is the path out to `gw`.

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

In `hostnet-linux-stack` you followed an `sk_buff` from a socket down to a NIC. Every tool in this lab changes where those `sk_buff`s travel inside one Linux kernel. They cross from namespace to namespace without ever touching a real cable.

## Part 1 — Network namespaces

**Why it exists.** Before namespaces, keeping two network stacks apart meant two servers, or two full VMs. Each one paid the memory and start-up time of its own kernel. A network namespace (`network_namespaces(7)`) copies only the networking part, inside one running kernel. So a host can create hundreds of separate stacks in milliseconds.

**How it works.** Think of a namespace as a separate room. A process standing in one room sees only that room's interfaces, routes and ports. Every Linux process stands in exactly one network namespace.

You can see which one. `/proc/<pid>/ns/net` is a link whose target names the namespace by a number, for example `net:[4026533295]`; PID is the Process Identifier. Two processes with the same number share a stack.

`ip netns add ns1` creates a new room. The kernel builds an empty network stack, holding only the loopback interface `lo`, switched off. `ip` then pins the new namespace to the file `/var/run/netns/ns1` (with a bind mount), so it stays alive even when no process is inside it (`ip-netns(8)`).

Each network namespace has its own:

- **Interfaces and addresses** (`ip link`, `ip addr`): a new namespace starts with only `lo`, in state `DOWN`.
- **Routing and neighbor tables** (`ip route`, `ip neigh`): empty until interfaces come up.
- **Sockets and ports** (`ss -lntu`): two namespaces can both listen on TCP port 80 on `0.0.0.0` without colliding.
- **Firewall rules and connection tracking** (`nft list ruleset`, `conntrack -L`): each namespace has its own.
- **Network settings (`sysctl`)**: the kernel's tunable settings are called sysctls. The networking ones live under `/proc/sys/net/ipv4/` and `/proc/sys/net/ipv6/`, for example `net.ipv4.ip_forward` and `net.ipv4.ip_default_ttl`. Each applies only in the namespace where you set it. Settings outside networking, such as `kernel.pid_max` or `vm.swappiness`, stay shared by every namespace.

An example: `net.ipv4.ip_default_ttl` is the starting Time to Live (TTL) of IPv4 packets this stack sends. Set it to `42` inside `ns1`, and only packets sent from `ns1` start at 42. `labhost` and `ns2` still send with TTL 64.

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

**Stepping into a namespace.** There are two common ways to run a command inside a namespace:

- `ip netns exec ns1 <cmd>` moves into the namespace pinned at `/var/run/netns/ns1`, then runs `<cmd>` there.
- `nsenter` (`nsenter(1)`) is lower level. It enters any namespace file, including a running container's `/proc/<pid>/ns/net`. Operators use it to debug containers that don't have the `ip` tools installed: the tools run from the host, inside the container's network.

To list namespaces, full Linux distributions have `lsns -t net` (from the `util-linux` package), which shows every network namespace and a PID inside it. `labhost` runs Alpine, which doesn't ship `lsns`; there, `ip netns list` and `ls -l /var/run/netns` show the named namespaces.

**Predict.** Picture `ns1` straight after `ip netns add ns1`, before `lo` is brought up. What would happen if you ran `ip netns exec ns1 ping -c1 127.0.0.1`? And would `labhost`'s `eth1` interface be visible inside `ns1`?

**Task 1.** On `labhost`, create two network namespaces named `ns1` and `ns2`, and bring up the loopback interface `lo` inside both.

```bash on:labhost
ip netns add ns1
ip netns add ns2
ip -n ns1 link set lo up
ip -n ns2 link set lo up
```

| Part of the command | What it does |
|---|---|
| `ip netns add ns1` | Creates namespace `ns1` and pins it at `/var/run/netns/ns1` |
| `ip -n ns1 …` | Runs this `ip` command inside `ns1`; short for `ip netns exec ns1 ip …` (`ip(8)`) |
| `link set lo up` | Switches the interface `lo` on (administratively up) |

Now check the result three ways. First list the namespaces. Then look inside `ns1` with `nsenter`. Last, change a sysctl in `ns1` and read the same sysctl in `ns2`, to see whether the change leaks across:

```bash on:labhost
ip netns list
ls -la /var/run/netns
nsenter -n/var/run/netns/ns1 ip -br link
ip netns exec ns1 sysctl -w net.ipv4.ip_default_ttl=42
ip netns exec ns2 sysctl net.ipv4.ip_default_ttl
ip netns exec ns1 sysctl -w net.ipv4.ip_default_ttl=64
```

| Command | What it does |
|---|---|
| `ip netns list` | Lists the named namespaces in `/var/run/netns` |
| `ls -la /var/run/netns` | Shows the files that pin them, one per namespace |
| `nsenter -n/var/run/netns/ns1 ip -br link` | `-n` plus a file enters that network namespace (BusyBox writes the file straight after `-n`); then runs `ip -br link`, a one-line-per-interface (`-br`, brief) list |
| `sysctl -w name=value` | Writes (`-w`) a sysctl; run under `ip netns exec ns1`, it writes `ns1`'s copy |
| `sysctl name` | Reads a sysctl; here `ns2`'s copy |

The last line puts `ns1` back to the default of 64.

Expected output (trimmed):

```text
ns2
ns1
lo               UNKNOWN        00:00:00:00:00:00 <LOOPBACK,UP,LOWER_UP>
net.ipv4.ip_default_ttl = 42
net.ipv4.ip_default_ttl = 64
```

Read it line by line:

- `ns2`, `ns1`: both namespaces exist.
- `lo  UNKNOWN  00:00:00:00:00:00 <LOOPBACK,UP,LOWER_UP>`: the brief list shows the name, the operational state, the MAC address and the flags. `UP` means switched on; `LOWER_UP` means it has a working link underneath.
- `net.ipv4.ip_default_ttl = 42`: `ns1` accepted the new value.
- `net.ipv4.ip_default_ttl = 64`: `ns2` still has the default.

### What happened

**One interface, nothing else.** `ns1` sees only `lo`. `labhost`'s `eth0` and `eth1` are in another room, so they don't appear at all. The state `UNKNOWN` is normal for loopback: there is no cable whose carrier the kernel could report, but the flags say it is up.

**Before `lo` came up.** You brought `lo` up in the same block that created `ns1`, so you didn't see the in-between state. In that moment `ns1` had no working interface and no routes, so even a ping to `127.0.0.1` would have failed. The card below steps through it.

**Settings are per namespace.** `ns1` took TTL 42 while `ns2` stayed at 64. Each namespace has its own copy of the settings under `/proc/sys/net/ipv4/`.

**Why no tunnel devices.** On an ordinary Linux host, a new namespace may also show `gre0`, `gretap0` and `erspan0`, all `DOWN`. These are fallback devices for Generic Routing Encapsulation (GRE) tunnels. Once the GRE module is loaded, the kernel adds them to every new namespace, because the setting `net.core.fb_tunnels_only_for_init_net` is `0` by default. PYITE's VM sets it to `1`, which keeps them in the VM's own first (initial) namespace only. So `ns1` shows just `lo`.

<details class="deeper"><summary>Going deeper: why a newly created netns can start with ip_forward=1</summary>

When the kernel creates a new network namespace, it fills in several IPv4 sysctls, `net.ipv4.ip_forward` among them, with starting values. It copies them from the VM's first namespace (`init_net`), not from the namespace of the process that ran `ip netns add`.

That matters here because `labhost` is a container. Containerlab and Docker turn on `ip_forward=1` in the VM's `init_net`. So a fresh namespace created inside `labhost` may start with `ip_forward=1`, even though `labhost` itself has `ip_forward=0`. On a bare Linux server, `ip netns add` usually runs in `init_net` itself, so the copy matches the host. The lesson: always set `net.ipv4.ip_forward` yourself in any namespace whose forwarding matters.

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
text: "Step through a fresh ns1 on labhost: what it holds the moment it is made, and what bringing lo up adds."
simplifies: "From a run of this lab; the namespace is made on its own here, where Task 1 brings lo up in the same block. Processes and the other kinds of namespace are left out."
scene: {type: terminal, host: "root@labhost: ~", prompt: "#", from: "hostnet-linux-namespaces on labhost: ip netns add ns1, then each check (lab run)"}
simulate:
  - caption: "ip netns add ns1 makes a new, empty network stack. Its only interface is lo, the loopback, and lo is DOWN: the flags list LOOPBACK but not UP."
    run:
      cmd: ip netns add ns1; ip -n ns1 -br link
      out: "lo               DOWN           00:00:00:00:00:00 <LOOPBACK>"
      hl: {"DOWN": bad}
  - caption: "With no interface up, ns1 has no routes at all: even its table of local addresses doesn't exist yet. So a ping to 127.0.0.1 fails at once."
    run:
      cmd: ip -n ns1 route show table local; ip netns exec ns1 ping -c1 -W1 127.0.0.1
      out: |
        Error: ipv4: FIB table does not exist.
        Dump terminated
        ping: connect: Network unreachable
      hl: {"FIB table does not exist": bad, "Network unreachable": bad}
  - caption: "labhost's eth1 is not in ns1 at all: it belongs to labhost's own stack. Each namespace sees only its own interfaces."
    run:
      cmd: ip netns exec ns1 ip link show eth1
      out: Device "eth1" does not exist.
      hl: {"does not exist": info}
  - caption: "Bringing lo up gives it 127.0.0.1/8 and ::1, and the kernel adds the local routes for them."
    run:
      cmd: ip -n ns1 link set lo up; ip -n ns1 -br addr; ip -n ns1 route show table local
      out: |
        lo               UNKNOWN        127.0.0.1/8 ::1/128
        local 127.0.0.0/8 dev lo proto kernel scope host src 127.0.0.1
        local 127.0.0.1 dev lo proto kernel scope host src 127.0.0.1
        broadcast 127.255.255.255 dev lo proto kernel scope link src 127.0.0.1
      hl: {"127.0.0.1/8": ok, "local 127.0.0.0/8": ok}
  - caption: "The same ping now gets its reply. ns1 is a working stack of its own, and nothing connects it to labhost or ns2 until Part 2 adds a cable."
    run:
      cmd: ip netns exec ns1 ping -c1 -W1 127.0.0.1 | tail -2
      out: |
        1 packets transmitted, 1 received, 0% packet loss, time 0ms
        rtt min/avg/max/mdev = 0.420/0.420/0.420/0.000 ms
      hl: {"1 received": ok}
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

**Why it exists.** A namespace with only `lo` can't talk to anything else. To connect two namespaces, or a namespace and the host, you need a link that crosses from one room to the other.

**How it works.** A virtual Ethernet (`veth`) device always comes as a pair of interfaces (`veth(4)`). Think of an Ethernet patch cable whose two plugs are network interfaces. What goes in one plug comes out of the other.

There is no real wire, though. Nothing is turned into electrical signals and no hardware interrupt fires. When `ns1` sends an `sk_buff` out of `veth-ns1`, the `veth` driver's send function (`veth_xmit`) hands that same `sk_buff` to the receive path of the other end, `veth-ns2`. The sequence diagram shows the round trip of a ping.

<details class="deeper"><summary>Going deeper: which receive path the handover uses</summary>

The handover goes one of two ways. Usually `netif_rx()` puts the `sk_buff` on the per-processor backlog queue. When the receiving end has Generic Receive Offload (GRO) turned on, it goes through that end's own New API (NAPI) poll instead. `hostnet-linux-stack` covers both.

</details>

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

**Moving the plugs.** Both ends start in the namespace that created the pair. `ip link set <dev> netns <ns>` moves one end into another namespace, and the pair stays connected.

**Finding the other end.** Every interface has a number, its `ifindex`, unique within its own namespace. A `veth` end also records its peer's number, called `iflink`. `ip link` prints the two together as `<ifindex>: <name>@if<peer's ifindex>`.

An example: say `veth-b1` in `labhost` has `ifindex` 6, and its peer `eth-br` in `ns1` has `ifindex` 5. Then `labhost` prints `6: veth-b1@if5`, and `ns1` prints `5: eth-br@if6`. With `ip -d link` (details), `labhost` also shows `link-netns ns1`: the peer's namespace. This is how you find which host-side `veth` belongs to which container in Docker or containerlab.

**Predict.** Suppose you move `veth-ns1` into `ns1`, give it `10.10.0.1/24` and bring it up, but leave `veth-ns2` down in `ns2`. Which link state will `veth-ns1` report: `UP`, or `LOWERLAYERDOWN`/`NO-CARRIER`? Why?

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

| Part of the command | What it does |
|---|---|
| `ip link add veth-ns1 type veth peer name veth-ns2` | Creates the pair: one end named `veth-ns1`, its peer named `veth-ns2`, both in `labhost` (`ip-link(8)`) |
| `ip link set veth-ns1 netns ns1` | Moves that end into `ns1`; it disappears from `labhost` |
| `ip -n ns1 addr add 10.10.0.1/24 dev veth-ns1` | Inside `ns1`, gives `veth-ns1` the address `10.10.0.1` in a `/24` subnet |
| `ip -n ns1 link set veth-ns1 up` | Inside `ns1`, switches the interface on |

Now check three things: that each end knows its peer, that a ping crosses the pair, and that ARP ran over it:

```bash on:labhost
ip -n ns1 -d link show veth-ns1
ip netns exec ns1 ping -c 3 -W 1 10.10.0.2
ip -n ns1 neigh show
```

| Option | What it does |
|---|---|
| `-d` | Details: adds the device type (`veth`) and the peer's namespace |
| `ping -c 3` | Sends 3 echo requests, then stops (`ping(8)`) |
| `-W 1` | Waits at most 1 second for each reply |
| `neigh show` | Lists the neighbor (ARP) table: which MAC address belongs to which IP address |

Expected output (trimmed):

```text
3: veth-ns1@if2: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue state UP ...
    link/ether ae:cc:da:06:75:ed brd ff:ff:ff:ff:ff:ff link-netns ns2 ...
    veth ...
3 packets transmitted, 3 received, 0% packet loss
10.10.0.2 dev veth-ns1 lladdr ... REACHABLE
```

Read it field by field:

| Field | Meaning |
|---|---|
| `3: veth-ns1@if2` | This end has `ifindex` 3 in `ns1`; its peer has `ifindex` 2 in its own namespace |
| `UP,LOWER_UP` | Switched on (`UP`) and has a working link underneath (`LOWER_UP`), which needs the peer up too |
| `mtu 1500` | Largest packet it sends, in bytes |
| `qdisc noqueue` | No transmit queue: the packet goes straight to the peer |
| `link/ether ae:cc:… brd ff:ff:…` | This end's MAC address, and the broadcast address |
| `link-netns ns2` | The peer lives in `ns2` |
| `veth` | The device type |
| `3 packets transmitted, 3 received, 0% packet loss` | All three pings got a reply |
| `10.10.0.2 dev veth-ns1 lladdr … REACHABLE` | `ns1` learned `ns2`'s MAC address (`lladdr`, link-layer address) on `veth-ns1`, and confirmed it recently |

### What happened

**Carrier needs both ends.** A `veth` end shows `LOWER_UP` (carrier) only when both ends are switched on. A real cable behaves the same way when its far end is plugged into a switched-off port. That's why the task brings up both ends.

**The numbers point at each other.** `3: veth-ns1@if2` pairs local `ifindex` 3 with peer `ifindex` 2, in `link-netns ns2`. Your numbers may differ: they depend on what else each namespace holds. In an earlier run, on a VM where Task 1's fallback tunnels appeared in every namespace, the line was `6: veth-ns1@if5`.

**No queue, but still Ethernet.** `qdisc noqueue` shows that `veth` hands each packet straight to its peer, with no hardware transmit ring to queue for. Yet `ns1` behaved exactly as on a real Ethernet link. It ran ARP over the pair and filled its own neighbor table before sending the Internet Control Message Protocol (ICMP) echo requests. Three requests, three replies: the two namespaces are now connected.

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
  - caption: veth-ns1 is up, but its peer veth-ns2 is still down. A veth end only has carrier when both ends are up, so veth-ns1 reports LOWERLAYERDOWN (the layer below it is down), like a cable plugged into a switched-off port.
    ports: {ns1:veth-ns1: {text: LOWERLAYERDOWN, tone: warn}, ns2:veth-ns2: {text: DOWN, tone: muted}}
  - caption: Both ends up. ns1 sends an echo request with destination 10.10.0.2; veth_xmit hands the same sk_buff straight to veth-ns2's receive path.
    ports: {ns1:veth-ns1: {text: UP, tone: ok}, ns2:veth-ns2: {text: UP, tone: ok}}
    send: [{from: ns1, to: ns2, label: "echo request · dst 10.10.0.2", color: "#e8590c"}]
  - caption: ns2 sends the echo reply back the same way. The outcome is a working cable between two namespaces. Each end records its peer's ifindex, which ip link prints as veth-ns1@ifN, so you can always find the other end.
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

**Why it exists.** A `veth` pair connects only two ends. To put three or more namespaces on one shared Local Area Network (LAN), you need a switch. Linux has one built into the kernel: the `bridge` device (`bridge(8)`).

**How it works.** You create a bridge, `br0`, with `ip link add br0 type bridge`. Then you plug `veth` ends into it as ports, with `ip link set veth-b1 master br0`. From then on, `br0` behaves like the Ethernet switches of `switching-mac` and `switching-vlans`. Three of its habits matter in this lab.

**It learns where each MAC address lives.** Each time a frame enters a port, the bridge writes down the frame's source MAC address, the port it came in on and its VLAN. That list is the Forwarding Database (FDB), shown by `bridge fdb show`. An entry is forgotten after `ageing_time` without traffic: by default `30000` centiseconds, which is 300 seconds. A frame for an address not yet in the list, or a broadcast, is flooded: copied out of every other port in the same VLAN.

**Spanning Tree Protocol (STP) is off by default.** STP stops frames looping forever between switches that are cabled in a circle. Linux creates bridges with `stp_state 0` (off). A host's containers hang off one bridge, so there is no loop to break. Leaving STP off avoids its 30-second wait (802.1D listening, then learning) before a new port forwards. The multi-switch networks of `switching-spanning-tree` need it; this one doesn't.

**VLAN filtering is off by default.** With `vlan_filtering 1`, the bridge splits its ports into VLANs, using IEEE 802.1Q. Each VLAN acts as a separate switch. You give each port its VLAN with `bridge vlan add`.

An example: `bridge vlan add dev veth-b1 vid 10 pvid untagged` makes `veth-b1` an access port in VLAN 10.

- `vid 10`: the port is a member of VLAN 10.
- `pvid`: the Port VLAN ID (PVID). A frame that arrives without a VLAN tag (as frames from `ns1` do) is counted as VLAN 10.
- `untagged`: frames leaving this port in VLAN 10 have their tag removed, so `ns1` never sees one.

So frames from `ns1` join VLAN 10, go only to other VLAN 10 ports, and leave without a tag.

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

**Predict.** You will plug `ns1` (`10.20.0.1/24`) and `ns2` (`10.20.0.2/24`) into `br0` in VLAN 10, and `ns3` (`10.20.0.3/24`) in VLAN 20. All three share the IP subnet `10.20.0.0/24`. What happens when `ns1` pings `10.20.0.2`? And when `ns1` pings `10.20.0.3`?

**Task 3.** Create namespace `ns3` (with `lo` up) and VLAN-filtering bridge `br0` (`stp_state 0`, `vlan_filtering 1`). Connect `ns1`, `ns2` and `ns3` to `br0` via `veth-b1`, `veth-b2` and `veth-b3` (named `eth-br` inside each namespace), addressed `10.20.0.1/24`, `10.20.0.2/24` and `10.20.0.3/24`. Put `veth-b1` and `veth-b2` in VLAN 10 (`pvid untagged`) and `veth-b3` in VLAN 20 (`pvid untagged`), removing default VLAN 1 from all three ports.

The block first creates `ns3` and the bridge, then runs one loop three times, once per namespace. Each pass creates a `veth` pair, plugs one end into `br0` and puts the other end in the namespace.

The namespace end is created as `tmp-b1` (or `-b2`, `-b3`) and renamed `eth-br` only after it has moved. All three namespace ends end up called `eth-br`, and three interfaces with the same name can't exist side by side in `labhost`. Inside each namespace, the name is free.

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

| Part of the command | What it does |
|---|---|
| `ip link add br0 type bridge vlan_filtering 1 stp_state 0` | Creates bridge `br0` with VLAN filtering on and STP off (`ip-link(8)`) |
| `for pair in "1:ns1:10.20.0.1/24:10" …` | Loops over three strings, one per namespace: number, namespace, address, VLAN |
| `IFS=: read -r idx ns addr vid <<<"$pair"` | Splits the string at each colon into four variables; `<<<` feeds the string to `read` (a bash "here string") |
| `ip link add "veth-b${idx}" type veth peer name "tmp-b${idx}"` | Creates the pair: `veth-b1` stays in `labhost`, `tmp-b1` will move |
| `ip -n "$ns" link set "tmp-b${idx}" name eth-br` | Inside the namespace, renames the moved end to `eth-br` |
| `ip link set "veth-b${idx}" master br0` | Plugs `veth-b1` into `br0` as a port |
| `bridge vlan del dev "veth-b${idx}" vid 1` | Removes VLAN 1, which every new port gets by default |
| `bridge vlan add dev "veth-b${idx}" vid "$vid" pvid untagged` | Makes the port an access port in VLAN 10 or 20 (see the example above) |

Now check the result. List each port's VLAN. Ping `ns2` (same VLAN), then try the "what if": ping `ns3` (other VLAN, same subnet). Then read the FDB, and the two numbers that tie `veth-b1` to its peer:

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

| Option or output | Meaning |
|---|---|
| `\|\| true` | The second ping is expected to fail; this makes the line report success anyway |
| `bridge fdb show br br0` | Lists `br0`'s forwarding database |
| `grep -v permanent` | Hides entries marked `permanent`: addresses that are the host's own (`bridge(8)`), not learned from traffic |
| `/sys/class/net/veth-b1/ifindex`, `iflink` | `veth-b1`'s own number, then its peer's number (the `eth-br` in `ns1`); not shown in the trimmed output |
| `veth-b1  10 PVID Egress Untagged` | Port `veth-b1` is in VLAN 10; untagged arrivals count as VLAN 10 (`PVID`); the tag is removed on the way out (`Egress Untagged`) |
| `br0  1 PVID Egress Untagged` | The bridge's own interface, towards `labhost`'s stack, keeps the default VLAN 1 |
| `2 received, 0% packet loss` | `ns1` → `ns2` worked |
| `0 received, 100% packet loss` | `ns1` → `ns3` failed |
| `b6:b8:… dev veth-b1 vlan 10 master br0` | `br0` learned this MAC address on port `veth-b1`, in VLAN 10 |

### What happened

**Same VLAN: it works.** `ns1` reached `ns2` at once. While it did, `br0` learned both MAC addresses, each on its own port, under `vlan 10`.

**Same subnet, other VLAN: it fails.** `ns3`'s address is in the same `10.20.0.0/24` subnet. So `ns1` treated it as a neighbor on the LAN and sent an ARP broadcast: "who has `10.20.0.3`?" That broadcast entered `br0` on `veth-b1`, in VLAN 10. `br0` floods only to ports in the same VLAN, and `veth-b3` is in VLAN 20. So `ns3` never heard the question, never answered, and all 2 pings were lost. The lesson: the VLAN, not the subnet, decides who can hear whom.

**Tracing the peer.** The two numbers from `/sys/class/net/veth-b1/` are `veth-b1`'s own `ifindex` and its peer's. The second one matches the number `ns1` shows for its `eth-br`. That's how you find which host-side `veth` belongs to which container.

<details class="deeper"><summary>Going deeper: inside the Linux bridge, and the 802.1Q tag</summary>

When an interface joins a bridge, the kernel registers a receive handler on it (`br_handle_frame`), so every frame arriving on that port goes to the bridge instead of the port's own IP stack.

**Per-frame steps.** For each frame the bridge:

1. works out the VLAN: the 802.1Q tag if there is one, otherwise the port's PVID. It drops the frame if the port isn't a member of that VLAN;
2. learns the source MAC address, port and VLAN into the FDB;
3. looks up the destination MAC address in that VLAN. A hit forwards out one port. A miss, a broadcast or a multicast floods every other port that is a member of the VLAN;
4. on egress, lets the port's `untagged` flag decide whether the tag is removed.

**The tag.** An 802.1Q tag is 4 bytes inserted after the source MAC address. It holds a 16-bit Tag Protocol Identifier (`0x8100`), then 3 bits of priority (the Priority Code Point, PCP), 1 Drop Eligible Indicator bit and a 12-bit VLAN ID. VLAN IDs 1–4094 are usable; 0 and 4095 are reserved. Inside Linux the tag usually travels as metadata on the `sk_buff` (`skb->vlan_tci`), not in the packet bytes, so `tcpdump` on a bridge port may show it differently from the wire.

**Per-port switches.** `bridge link set dev veth-b1` accepts `learning off`, `flood off`, `hairpin on` (send frames back out the port they came in, used by some container networks) and `isolated on` (isolated ports can talk only to non-isolated ones, like a private VLAN).

**A common surprise.** If the `br_netfilter` module is loaded (container platforms often load it), and `net.bridge.bridge-nf-call-iptables` is 1, bridged IPv4 frames also pass through the IP firewall hooks. A host firewall rule can then drop traffic between two containers on the same bridge.

</details>

```show
title: One bridge, two VLANs, one subnet
text: Simulated. Task 3's br0 with vlan_filtering on. All three namespaces use 10.20.0.0/24.
simplifies: ARP and the echo are shown as single frames. The table is br0's forwarding database (FDB), with each namespace's MAC address written as "ns1 MAC" instead of the real hex. Lines are veth pairs, each plugged into a br0 port.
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
  - caption: ns1 wants to ping 10.20.0.2, so it first broadcasts an ARP request to find that address's MAC. br0 notes the sender, ns1's MAC on port veth-b1 in VLAN 10 (first table row), and floods the broadcast to the other VLAN 10 port only.
    send: [{path: [ns1, br0, ns2], label: "ARP · who has .2", color: "#1c7ed6"}]
    tables: {"br0: bridge fdb": {set: [[ns1 MAC, veth-b1, "10"]]}}
  - caption: ns2 answers with its MAC address. br0 learns that too (second row), and now knows both ports, so the echo request goes straight to veth-b2 and the ping works.
    send: [{path: [ns2, br0, ns1], label: ARP reply, color: "#1c7ed6"}, {path: [ns1, br0, ns2], label: echo request, color: "#e8590c", at: 0.5}]
    tables: {"br0: bridge fdb": {set: [[ns2 MAC, veth-b2, "10"]]}}
  - caption: ns1's ARP for 10.20.0.3 floods VLAN 10 only. ns3's port is in VLAN 20, so ns3 never hears the question and the ping fails, though the IP subnet is the same. The outcome is two separate LANs on one bridge, and the VLAN decides who can hear whom.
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

**Why it exists.** A bridge keeps traffic inside one LAN (one broadcast domain). To move packets between subnets you need a router, which works at layer 3, on IP addresses. And sometimes one router must keep several customers' networks apart, even when their addresses overlap. That takes policy routing and VRFs.

**A namespace becomes a router.** One sysctl, set per namespace, turns any namespace into a router: `net.ipv4.ip_forward=1` (`ip-sysctl.html`). With it on, a packet that arrives for someone else's address is passed on instead of dropped.

**Rules pick the table.** Linux can hold many routing tables. Before it looks up a route, it reads an ordered list of rules, the Routing Policy Database (RPDB, `ip-rule(8)`). Each rule says "for packets like this, look in that table". The kernel tries the rules from the lowest priority number up. If the chosen table has no route for the packet, it goes on to the next rule.

Every namespace starts with three rules:

| Priority | Rule | Purpose |
|---|---|---|
| `0` | `from all lookup local` | Local interface addresses and broadcasts (highest priority) |
| `32766` | `from all lookup main` | The normal Forwarding Information Base (FIB) shown by `ip route` |
| `32767` | `from all lookup default` | Empty fallback table |

You can add your own rules with lower numbers, for example `pref 200`. A rule can match a packet's source prefix, the interface it came in on, or a firewall mark, and send it to a numbered table of your own, such as table `100`. This is the mechanism behind Policy-Based Routing (PBR) in `routing-pbr`. The flowchart shows the rules `rtr` will have after Task 4, in the order the kernel tries them.

```mermaid
flowchart TD
  PKT["Packet enters rtr (ip_forward=1)"] --> R0["Rule 0: lookup local"]
  R0 -->|"not local"| R200["Rule 200: from 10.30.1.0/24 lookup 100"]
  R200 -->|"match"| T100["Table 100: 10.30.2.0/24 dev rtr-b"]
  R200 -->|"no match"| R1000["Rule 1000: lookup l3mdev-table"]
  R1000 -->|"iface in vrf-red"| T200["Table 200 (vrf-red): 10.99.0.0/24"]
  R1000 -->|"no VRF"| RMAIN["Rule 32766: lookup main"]
```

**A VRF does this for you.** A Linux VRF device (`vrf.html`) packages the same idea for keeping tenants (customers, departments) apart, as in `routing-vrf-lite` and `mpls-l3vpn`. You create one tied to a table, with `ip link add vrf-red type vrf table 200`. Then you attach interfaces to it with `ip link set dum-red master vrf-red`; Linux calls this enslaving them.

Two things follow. Creating the first VRF adds the rule `1000: from all lookup [l3mdev-table]`. And each enslaved interface's connected routes go into table `200` instead of `main`. Packets arriving on that interface are looked up only in table `200`.

**Predict.** Task 4's ping from `ns1` to `ns3` crosses `rtr` twice. The echo request has source `10.30.1.2`; the reply has source `10.30.2.2`. Using the flowchart, which rule picks the table for the request, and which for the reply?

**Task 4.** Create namespace `rtr` with `net.ipv4.ip_forward=1`, connect `ns1` (`ns1-rtr`, `10.30.1.2/24`) and `ns3` (`ns3-rtr`, `10.30.2.2/24`) through `rtr` (`rtr-a` `10.30.1.1/24` and `rtr-b` `10.30.2.1/24`) with static routes so `ns1` reaches `ns3`. In `rtr`, add policy routing table `100` (`10.30.2.0/24 dev rtr-b`) with rule `from 10.30.1.0/24 lookup 100 pref 200`, and create VRF `vrf-red` (table `200`) with dummy interface `dum-red` (`10.99.0.1/24`) enslaved to it.

The block has five groups. It creates `rtr` and turns forwarding on, then cables `rtr` to `ns1` and to `ns3` with two `veth` pairs. It addresses `rtr`'s ends, then gives `ns1` and `ns3` addresses and a route to each other's subnet through `rtr`. Last it adds the policy rule with its table, and the VRF.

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

| Part of the command | What it does |
|---|---|
| `ip netns exec rtr sysctl -w net.ipv4.ip_forward=1` | Turns forwarding on in `rtr` only |
| `ip -n ns1 route add 10.30.2.0/24 via 10.30.1.1 dev ns1-rtr` | In `ns1`: to reach `10.30.2.0/24`, send to `rtr` at `10.30.1.1`, out of `ns1-rtr` (`ip-route(8)`) |
| `ip -n rtr route add 10.30.2.0/24 dev rtr-b table 100` | Puts a route in table `100`, not `main`: `10.30.2.0/24` is directly on `rtr-b` |
| `ip -n rtr rule add from 10.30.1.0/24 lookup 100 pref 200` | Adds a rule at priority `200`: packets with a source in `10.30.1.0/24` look in table `100` (`ip-rule(8)`) |
| `ip -n rtr link add vrf-red type vrf table 200` | Creates VRF device `vrf-red`, tied to table `200` |
| `ip -n rtr link add dum-red type dummy` | Creates a dummy interface: a stand-in interface with no cable, handy for holding an address |
| `ip -n rtr link set dum-red master vrf-red` | Enslaves `dum-red` to `vrf-red` |

Now check: the ping across `rtr`, `rtr`'s rules, table `100`, and the VRF's table:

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

Read it in three pieces:

- **The ping:** 3 sent, 3 replies. `ns1` reaches `ns3` through `rtr`.
- **The rules** (`ip rule show`): each line is `priority: selector lookup table`. Your rule `200` sits between `local` (0) and `main` (32766). Rule `1000` appeared on its own when you created `vrf-red`.
- **The tables:** table `100` holds the one route you added (`scope link`: directly on `rtr-b`, no gateway). The VRF's table holds `10.99.0.0/24`, added by the kernel (`proto kernel`) when `dum-red` got its address, with `dum-red`'s own address `10.99.0.1` as the source (`src`).

### What happened

**Two directions, two rules.** The echo request has source `10.30.1.2`. On `rtr`, rule 0 found nothing local, then rule `200` matched the source, and table `100` sent it out of `rtr-b`. The `main` table was never read for it. The reply has source `10.30.2.2`, which no custom rule matches, and it didn't arrive on a VRF interface, so it fell through to rule `32766` and the `main` table. There, `10.30.1.0/24` is a connected route on `rtr-a`.

**The VRF keeps its routes to itself.** Creating `vrf-red` added rule `1000: from all lookup [l3mdev-table]`. Enslaving `dum-red` put `10.99.0.0/24` in table `200`. `ip -n rtr route show vrf vrf-red` lists it; plain `ip -n rtr route show`, which reads `main`, would not.

**Why it matters.** This is the kernel machinery FRR uses whenever you configure a `vrf` in a routing lab.

<details class="deeper"><summary>Going deeper: how a VRF changes lookups, sockets and the local table</summary>

A Linux VRF is a network device that acts as a **layer 3 master** (`l3mdev`) for the interfaces enslaved to it. The rule at priority 1000 asks one question: does this packet's ingress interface, or the socket's bound device, belong to a VRF? If yes, the lookup uses that VRF's table and stops there.

**Outgoing traffic.** A process inside a namespace with VRFs must say which VRF it means. `ip vrf exec vrf-red ping 10.99.0.5` runs the command in a control group (cgroup v2) with a small Berkeley Packet Filter (BPF) program. Every socket the command creates is then bound to `vrf-red`, the same effect as the `SO_BINDTODEVICE` socket option. Without that, the process uses the `main` table and never sees routes in table 200.

**Incoming connections.** By default, a TCP or UDP socket listening outside any VRF does not accept connections that arrive on VRF interfaces. `net.ipv4.tcp_l3mdev_accept=1` (and `udp_l3mdev_accept`) lets one listener serve every VRF, which is how a single `sshd` can be reached in several VRFs.

**Local addresses.** When an interface joins a VRF, the kernel moves its local and connected routes into the VRF's table, so `ip route show table 200` lists them. The `local` table (rule priority 0) holds only addresses outside any VRF.

**Inside a table.** Each table is a compressed prefix tree (an LC-trie, `fib_trie`). The lookup returns the longest matching prefix; among equal prefixes it prefers the lower metric. `ip route get 10.30.2.2 from 10.30.1.2 iif rtr-a` asks the kernel exactly which rule and route a packet would use, without sending one.

</details>

```show
title: "rtr checks its rules before its tables"
text: "Step through Task 4's checks in the rtr namespace: the rule list, read in priority order, and the two tables it leads to."
simplifies: "Output from this lab's run; the local, main and default tables' own routes are not printed, so only their names appear."
scene:
  type: table
  refs: {"rtr: ip rule show": {lookup: "rtr: route tables"}}
  from: "hostnet-linux-namespaces Task 4 on labhost: ip -n rtr rule, route show table 100, vrf vrf-red"
tables:
  "rtr: ip rule show":
    columns: [priority, packets it picks, lookup]
    rows:
      - ["0", from all, local]
      - ["200", from 10.30.1.0/24, "100"]
      - ["1000", from all, "[l3mdev-table]"]
      - ["32766", from all, main]
      - ["32767", from all, default]
  "rtr: route tables":
    columns: [table, destination, how]
    rows:
      - ["100", 10.30.2.0/24, "dev rtr-b, scope link"]
      - ["200 (vrf-red)", 10.99.0.0/24, "dev dum-red, src 10.99.0.1"]
simulate:
  - caption: "ns1 pings ns3, 3 of 3 replies. rtr reads its rules from the lowest priority number up. Rule 0 reads the local table, rtr's own addresses; 10.30.2.2 isn't one of them, so the next rule is read."
    mark: {"rtr: ip rule show": {"0": muted}}
  - caption: "Rule 200 is the one Task 4 added: packets from 10.30.1.0/24, ns1's network, look in table 100. Its one route sends them out of rtr-b, straight to ns3 (scope link: no gateway). The main table is never read for them."
    mark: {"rtr: ip rule show": {"200": ok}, "rtr: route tables": {"100": ok}}
  - caption: "The reply comes from 10.30.2.2. No custom rule matches it, and it didn't arrive on a VRF interface, so it falls through to rule 32766 and the main table."
    mark: {"rtr: ip rule show": {"200": null, "32766": info}, "rtr: route tables": {"100": null}}
  - caption: "Rule 1000 appeared by itself when vrf-red was created: a packet that belongs to a VRF looks only in that VRF's table. dum-red's 10.99.0.0/24 lives in table 200, so ip route show vrf vrf-red lists it, and the main table never does."
    mark: {"rtr: ip rule show": {"32766": null, "1000": info}, "rtr: route tables": {"200 (vrf-red)": info}}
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

**Why it exists.** Containers on a host almost always get private IP addresses, such as `10.50.0.2/24` or Docker's `172.17.0.2/16`. The routers beyond the host, like `gw`, know nothing about those subnets. NAT solves that: on the way out, the host swaps the container's address for its own, which the outside world can answer.

**Where the kernel can touch a packet.** Netfilter is the part of the kernel that lets firewall rules see packets. It offers five fixed checkpoints, called hooks, along a packet's path (`nft(8)`, the nftables wiki's "Netfilter hooks" page). Each packet passes some of them, depending on where it is going:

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

- **`prerouting`:** every arriving packet, before the routing decision. Used for Destination NAT (DNAT), such as port forwarding.
- **`input`:** packets addressed to a program on this host.
- **`forward`:** packets passing through, from one interface to another. Only reached when `net.ipv4.ip_forward=1`.
- **`output`:** packets a program on this host sends.
- **`postrouting`:** every leaving packet, after the routing decision, just before it goes out. Used for Source NAT (SNAT) and `masquerade`.

**Masquerade, step by step.** Follow a ping from `ns-nat` (`10.50.0.2`) to `ext` (`192.168.20.10`). To `labhost`, the packet is passing through, so it walks `prerouting` → `forward` → `postrouting`.

1. In `postrouting`, a `masquerade` rule matches packets leaving by `eth1`. It rewrites the source address to `eth1`'s own address, `192.168.10.10`.
2. Connection tracking (`conntrack(8)`) writes the swap down in a table: this conversation's replies belong to `10.50.0.2`.
3. `ext` answers `192.168.10.10`, an address `gw` can reach.
4. When the reply arrives, `conntrack` recognizes it in `prerouting` and puts back the destination `10.50.0.2`. `labhost` routes it to `ns-nat`.

Docker's default bridge network lets containers reach outside networks in exactly this way; you'll meet it again in `platform-docker`. The figure shows the one field that changes, and the card replays the round trip.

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
simplifies: ns-nat isn't on the lab's topology, so its part of the trip (across veth-nat and through labhost's hooks) is told in the captions and as chips on labhost eth1. ARP is left out.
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
  - caption: "In prerouting, conntrack matches the reply to the entry it made for the request and restores destination address 10.50.0.2. labhost routes it down veth-nat, and ns-nat gets its reply without ever knowing its address was changed. The outcome: a private namespace reaches ext, and gw never needs a route to 10.50.0.0/24."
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

**Predict.** Picture the moment before the masquerade rule exists, with `net.ipv4.ip_forward=1` already on in `labhost`. `ns-nat` (`10.50.0.2`) pings `192.168.20.10`. Does the request get as far as `gw`? Does a reply come back to `ns-nat`, and if not, where is it lost?

**Task 5.** Create namespace `ns-nat` (`nat-eth0`, `10.50.0.2/24`, default route via `10.50.0.1`) connected to `veth-nat` (`10.50.0.1/24`) in `labhost`. Enable IPv4 forwarding on `labhost`, test a ping to `192.168.20.10` (expecting failure), then add an `nftables` table `ip lab_nat` with a `postrouting` chain that runs `oifname "eth1" masquerade` so `ns-nat` reaches `ext`.

The block has three groups: build `ns-nat` and cable it to `labhost`; turn on forwarding and try the ping (the "what if" without NAT); add the NAT rule. Unlike Part 4's `rtr`, the router this time is `labhost` itself, so `veth-nat` and the `sysctl` stay in `labhost`'s own namespace.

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

| Part of the command | What it does |
|---|---|
| `ip -n ns-nat route add default via 10.50.0.1 dev nat-eth0` | `ns-nat`'s default route: everything not local goes to `labhost` at `10.50.0.1` |
| `sysctl -w net.ipv4.ip_forward=1` | Turns forwarding on in `labhost` (no `ip netns exec`, so it is `labhost`'s own setting) |
| `\|\| true` | This ping is expected to fail; the line reports success anyway |
| `nft add table ip lab_nat` | Creates a table named `lab_nat` for IPv4 (`ip`) rules (`nft(8)`) |
| `type nat hook postrouting` | The new chain does address translation and is attached to the `postrouting` hook |
| `priority srcnat` | Its place among chains on the same hook: the standard slot for source NAT |
| `policy accept` | Packets that match no rule in the chain go on unchanged |
| `oifname "eth1" masquerade` | Matches packets whose outgoing interface name is `eth1`, and rewrites their source to `eth1`'s address |

The chain line is in single quotes because the shell would otherwise treat `{`, `}` and `;` as its own syntax.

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

`conntrack -L -p icmp` lists (`-L`) the connection tracking table, only the ICMP (`-p icmp`) entries. The rule prints back as you wrote it. The `conntrack` line is the interesting one; read it left to right:

| Field | Meaning |
|---|---|
| `icmp 1` | Protocol name and number (ICMP is protocol 1) |
| `29` | Seconds until this entry expires if no more packets come (ICMP entries start at 30) |
| `src=10.50.0.2 dst=192.168.20.10 type=8 code=0 id=715` | The original direction: `ns-nat` sends an echo request (type 8) to `ext`; `id` is the ping's identifier |
| `src=192.168.20.10 dst=192.168.10.10 type=0 code=0 id=715` | The reply `labhost` expects: an echo reply (type 0) from `ext`, addressed to `labhost`'s `eth1` |
| `mark=0 use=1` | Bookkeeping fields you can ignore here |

### What happened

**Without NAT, the reply had nowhere to go.** Forwarding was on, so `labhost` passed the echo request to `gw` with its private source `10.50.0.2`. `gw` delivered it to `ext`, and `ext` sent its reply back to `gw` (its start-up script routes `10.0.0.0/8` via `gw`). But `gw` has no route to `10.50.0.0/24`, so the reply died there.

**With NAT, one entry does all the work.** Once the `masquerade` rule rewrote packets leaving by `eth1`, `conntrack` recorded both directions in one entry. Going out: source `10.50.0.2`, destination `192.168.20.10`. Coming back: source `192.168.20.10`, destination `192.168.10.10`. Compare the two halves and you can see the swap. That single entry is how `labhost` knew to change each reply's destination back to `10.50.0.2` and send it down `veth-nat`.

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

**Why it exists.** Containerlab stops looking like magic once you have built its pieces yourself. Every node in a PYITE lab is a container with its own network namespace. Every link is a `veth` pair. Containerlab moves the two ends into the two nodes' namespaces and renames them, to names like `eth1`, `eth2` or `e1-1` (containerlab networking manual).

**How it works.** When this lab started (`labctl start hostnet-linux-namespaces`), containerlab did the same steps you practiced in Parts 1 and 2. The links come from the lab's topology file, `hostnet-linux-namespaces.clab.yml`:

1. Start each node container (`labhost`, `gw`, `ext`), which gives each one its own network namespace.
2. For each link in the topology file (such as `labhost:eth1` to `gw:eth1`), create a `veth` pair in the VM's root namespace.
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

**Predict.** In your hand-built mini-lab, the interfaces in `clab-r1` and `clab-h1` will both be named `eth1`, and `labhost` already has an `eth1` of its own. Will the third `eth1` clash with the others? Why or why not?

**Task 6.** Inside `labhost`, build a two-node containerlab-style mini-lab. Create namespaces `clab-r1` and `clab-h1` (with `lo` up), and join them with a `veth` pair whose ends are renamed to `eth1` inside each namespace. Configure `192.168.60.1/24` on `clab-r1` and `192.168.60.10/24` (with default route via `192.168.60.1`) on `clab-h1`, and verify `clab-h1` reaches `clab-r1`.

Every command here is one you have used before; only the names are new. The pair is created as `clab-veth0` and `clab-veth1` and renamed `eth1` after the move, for the same reason as Part 3's `tmp-b` names. `clab-r1` plays a router and `clab-h1` a host, which is why only `clab-h1` gets a default route.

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

Each brief line shows the interface name (with `@if` and the peer's `ifindex`), its state and its addresses. `fe80::…` is an IPv6 link-local address, which the kernel adds by itself when an interface comes up. The ping shows 3 sent, 3 replies.

Now compare what you just built with the real PYITE lab you are sitting inside. This command runs on the PYITE VM itself, not in a lab node: open a shell there (`limactl shell pyite` on macOS and Linux) and run it read-only, changing nothing:

```console
sudo containerlab inspect --name hostnet-linux-namespaces
```

Sample output from the running lab:

```text
│                 Name                 │     Kind/Image    │  State  │   IPv4/6 Address  │
├──────────────────────────────────────┼───────────────────┼─────────┼───────────────────┤
│ nf-hostnet-linux-namespaces-ext     │ linux             │ running │ 172.20.20.2       │
│                                      │ pyite/host:latest │         │ 3fff:172:20:20::2 │
├──────────────────────────────────────┼───────────────────┼─────────┼───────────────────┤
│ nf-hostnet-linux-namespaces-gw      │ linux             │ running │ 172.20.20.3       │
│                                      │ pyite/frr:latest  │         │ 3fff:172:20:20::3 │
├──────────────────────────────────────┼───────────────────┼─────────┼───────────────────┤
│ nf-hostnet-linux-namespaces-labhost │ linux             │ running │ 172.20.20.4       │
│                                      │ pyite/host:latest │         │ 3fff:172:20:20::4 │
```

Each node is one row. **Name** is the container's name: the lab's prefix `nf`, the lab name, then the node. **Kind/Image** says it is a plain Linux container and which image it runs. **IPv4/6 Address** is the node's management address on `eth0`, not its lab links.

### What happened

**Names belong to a namespace.** `clab-r1` and `clab-h1` both hold an interface named `eth1`, and so does `labhost`, with no clash. Each namespace has its own list of interfaces, so a name only has to be unique inside one.

**The numbers prove the cable.** `clab-r1`'s `eth1@if17` points at interface 17 in the other namespace: `clab-h1`'s `eth1`. `clab-h1`'s `eth1@if18` points back at `clab-r1`.

**It's what containerlab built.** This is the same wiring containerlab put together for `nf-hostnet-linux-namespaces-labhost`, `gw` and `ext`. The one addition is a management `eth0` on each node, on `172.20.20.0/24`, attached to a Docker bridge; `platform-docker` takes that apart next.

> **Think about it:** Containerlab connects every node's `eth0` to a shared management bridge (`172.20.20.0/24`), while its data-plane links (`eth1`, `eth2`) are point-to-point `veth` pairs directly between containers. Why doesn't a broadcast storm on `eth1` ever take down `eth0`?

```show
title: What containerlab does for every link
text: Simulated. Task 6's mini-lab, built the way containerlab builds labhost–gw.
simplifies: Two namespaces and one link. The line between clab-r1 and clab-h1 is drawn from the start, though in step 1 both ends are still in labhost. Containerlab also starts containers and runs startup configs.
stage:
  nodes:
    root: {at: [500, 60], kind: router, label: labhost namespace}
    r1: {at: [200, 300], kind: router, label: clab-r1}
    h1: {at: [800, 300], kind: host, label: clab-h1}
  links:
    - {a: r1, b: h1, a_if: eth1, b_if: eth1}
simulate:
  - caption: A veth pair is created in labhost's namespace, with two temporary names (clab-veth0 and clab-veth1), because labhost already has an eth1.
  - caption: One end moves into clab-r1 and the other into clab-h1, and each is renamed eth1. Names are per namespace, so neither clashes with the other or with labhost's own eth1.
    ports: {r1:eth1: {text: eth1, tone: ok}, h1:eth1: {text: eth1, tone: ok}}
  - caption: Addresses and a default route go on, and clab-h1 reaches clab-r1 at 192.168.60.1. The outcome is a two-node lab built by hand, wired exactly the way containerlab wired labhost and gw.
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
question: "For each link in a lab's topology file, what does containerlab create?"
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
- **Docker's pre-existing `table ip nat`:** Inside `labhost`, `nft list ruleset` already shows a `table ip nat`, managed by `iptables-nft`. Its `DOCKER_OUTPUT` and `DOCKER_POSTROUTING` rules redirect `127.0.0.11`, the address of Docker's built-in Domain Name System (DNS) resolver. Creating a separate `table ip lab_nat` avoids colliding with `iptables-nft`.
- **Linux bridge defaults:** Unlike managed hardware switches, `ip link add br0 type bridge` starts with `stp_state 0` and `vlan_filtering 0`. Forgetting `vlan_filtering 1` causes the bridge to ignore `bridge vlan` assignments and forward all frames in one flat domain.
- **Per-namespace `ip_forward` inheritance:** New namespaces created with `ip netns add` inherit their initial `net.ipv4.ip_forward` value from the host's `init_net` rather than the caller's container namespace, so always set `ip_forward` explicitly.

## Verify

Run all checks from the **Checks** panel, or in a terminal:

```console
labctl check hostnet-linux-namespaces
```

## Further consideration

1. **VRF vs network namespace:** Both a Linux VRF device (`type vrf`) and a network namespace (`ip netns`) let one Linux kernel hold overlapping IP prefixes in separate routing tables. What can a network namespace isolate that a VRF cannot (think of listening sockets on `0.0.0.0`, `nftables` rulesets, and `sysctl` parameters), and when is a VRF preferable inside a router like FRR?
2. **Container Network Interface (CNI) plugins:** Kubernetes pods and Docker containers are wired up with the exact `netns` + `veth` + `bridge` + `nftables` primitives you built here. What happens to host Central Processing Unit (CPU) and FDB scale when a single server hosts 200 containers on one Linux bridge, and why do some CNI plugins replace the bridge with routed `veth` pairs or `ipvlan`? You run the reference bridge plugin by hand, and write a routed one yourself, in `cni-plugins-by-hand` and `cni-plugins-write-a-plugin`.
3. **Debugging a stripped container:** Production container images often omit `ip`, `ss`, `tcpdump` and even a shell. Using only `nsenter -t <pid> -n` from the host, how would you capture packets and inspect routes inside a running container without modifying its image?
4. **Hairpinning and `conntrack`:** In Part 5, `masquerade` used `conntrack` to remember every translated flow. What happens when a NAT gateway's `conntrack` table fills up under a flood of short-lived connections, and which `sysctl` (`net.netfilter.nf_conntrack_max`) and counter would reveal the drops?

## Reference

- [ip-netns(8)](https://man7.org/linux/man-pages/man8/ip-netns.8.html): creating, listing and executing commands inside named network namespaces (Part 1).
- [ip(8)](https://man7.org/linux/man-pages/man8/ip.8.html): the `-n`, `-d` and `-br` options (all Parts).
- [ip-link(8)](https://man7.org/linux/man-pages/man8/ip-link.8.html): creating `veth`, `bridge`, `vrf` and `dummy` devices; `netns`, `name` and `master` (Parts 2 to 6).
- [ping(8)](https://man7.org/linux/man-pages/man8/ping.8.html): the `-c` and `-W` options (all Parts).
- [ip-vrf(8)](https://man7.org/linux/man-pages/man8/ip-vrf.8.html): `ip vrf exec` needs cgroup v2 and loads a BPF program (Going deeper).
- [Linux kernel documentation: Netfilter conntrack sysctls](https://docs.kernel.org/networking/nf_conntrack-sysctl.html): ICMP 30 s, UDP 30 s / 120 s, TCP established 432,000 s (Going deeper).
- [network_namespaces(7)](https://man7.org/linux/man-pages/man7/network_namespaces.7.html): exact list of kernel networking resources isolated per network namespace (Part 1).
- [nsenter(1)](https://man7.org/linux/man-pages/man1/nsenter.1.html): entering an existing namespace by PID or `/var/run/netns` path (Part 1).
- [veth(4)](https://man7.org/linux/man-pages/man4/veth.4.html): virtual Ethernet device pairs, namespace traversal and peer `ifindex`/`iflink` semantics (Part 2).
- [bridge(8)](https://man7.org/linux/man-pages/man8/bridge.8.html): Linux bridge FDB (`bridge fdb`) and 802.1Q VLAN filtering (`bridge vlan`) (Part 3).
- [ip-rule(8)](https://man7.org/linux/man-pages/man8/ip-rule.8.html): Routing Policy Database rules, default priorities and custom routing tables (Part 4).
- [Linux kernel documentation: Virtual Routing and Forwarding (VRF)](https://docs.kernel.org/networking/vrf.html): layer 3 master device (`l3mdev`) design, the rule at priority 1000, local and connected routes moved to the VRF table, `SO_BINDTODEVICE`, `tcp_l3mdev_accept`/`udp_l3mdev_accept` (Part 4 and its Going deeper).
- [ip-route(8)](https://man7.org/linux/man-pages/man8/ip-route.8.html): adding routes with `via`, `dev` and `table` (Part 4).
- [Linux Kernel IP Sysctl documentation](https://docs.kernel.org/networking/ip-sysctl.html): `net.ipv4.ip_forward` and `net.ipv4.ip_default_ttl` per-namespace behavior (Parts 1 and 4).
- [Linux kernel documentation: /proc/sys/net](https://docs.kernel.org/admin-guide/sysctl/net.html): `fb_tunnels_only_for_init_net`: `0` (default) creates fallback tunnels such as `gre0` in every namespace, `1` only in the initial namespace (PYITE's setting), `2` in none (Parts 1 and 2).
- [nft(8)](https://www.netfilter.org/projects/nftables/manpage.html) and [nftables Netfilter hooks](https://wiki.nftables.org/wiki-nftables/index.php/Netfilter_hooks): the five Netfilter hooks, chain priorities and `masquerade` NAT (Part 5).
- [conntrack(8)](https://manpages.debian.org/stable/conntrack/conntrack.8.en.html): inspecting stateful Netfilter connection tracking entries (Part 5).
- [Containerlab networking manual](https://containerlab.dev/manual/network/): how containerlab creates namespaces and wires `veth` pairs between nodes (Part 6).
