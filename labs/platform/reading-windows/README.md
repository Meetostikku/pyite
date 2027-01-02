# Windows networking

## Introduction

**What it is.** In `hostnet-linux-stack` you followed a packet down a Linux host: socket, Transmission Control Protocol (TCP), Internet Protocol (IP), neighbor table, queueing discipline, driver ring and back up through interrupts and softirq. A Windows host does the same job with different names on every box, a different philosophy about tools, and a hypervisor switch built in.

**Why you need it.** Most enterprise laptops and a large share of servers run Windows, so sooner or later you will troubleshoot one: an application that can't reach a server, a virtual machine (VM) with no network, or a Linux distribution inside Windows Subsystem for Linux (WSL) that can't see the office Virtual Private Network (VPN). StatCounter, which measures the operating systems of visitors to the websites it tracks, put Windows's share of desktop operating systems worldwide at 75.77% in December 2026 ([StatCounter](https://gs.statcounter.com/os-market-share/desktop/worldwide)).

**Where it came from.** Winsock, the Windows sockets interface, began with a proposal, not a product. Martin Hall suggested a common Windows sockets interface at a Birds of a Feather session of the Fall Interop conference in San Jose in September 1991, and around 40 member companies met in Seattle that December to settle its foundations ([Hall, 1993](https://ftp.acc.umu.se/mirror/archive/ftp.sunet.se/pub/pc/windows/winsock-indstate/faq+txt/WsGuide.txt)). Hyper-V, Microsoft's hypervisor, arrived in June 2008, a few months after Windows Server 2008 ([Computerworld, 2008](https://www.computerworld.com/article/1320089/it-s-official-microsoft-hyper-v-now-available.html)). Why the stack is built from stable interfaces between separate companies' code is the subject of the first section below.

**Where this reading fits.** This reading maps each layer of the Windows stack onto the Linux one you already know, then gives you the PowerShell and `netsh` commands that answer the questions you asked with `ip`, `ss`, `ethtool`, `nstat` and `tcpdump`. PYITE can't run Windows inside its Linux VM, so nothing here is a lab; the facts come from Microsoft Learn documentation, which is named in the Reference list, and command output is described rather than pasted. It is the first of three readings in the module "OS and platform networking", followed by `platform-reading-vmware` (a hypervisor's switch) and `platform-reading-macos` (the Mac's stack).

## Before you start

This lesson assumes these ideas from earlier ones:

- The lesson on the inside of a Linux host: the path from socket to network card, interrupts and softirq, offloads, and how received packets are spread over processor cores.
- The lesson on Linux namespaces and bridges: a software switch, a separate network stack, and source address translation.
- The reading on Netfilter: hooks where filters act on a packet, and connection tracking.

## Concepts for this lesson

Five names carry most of the lesson. Each one has a Linux counterpart.

- **Winsock** is the Windows sockets programming interface. A program calls `socket()`, `connect()` and `send()` much as on Linux; the calls land in a kernel driver called `afd.sys`, which plays the role of Linux's socket layer.
- **`tcpip.sys`** is the kernel driver that implements TCP, User Datagram Protocol (UDP), IP version 4 and version 6 in one dual-stack driver, along with routing, the neighbor cache and Internet Control Message Protocol (ICMP). Since Windows Vista it is the "Next Generation TCP/IP stack" (Microsoft's [Windows Server 2008 core networking deck](https://download.microsoft.com/download/9/a/1/9a1bd19d-f612-4444-8c25-0fa3978dda2a/may08/mo080528_ws08core.pdf) shows the Next Generation stack, tcpip.sys, beneath the AFD socket driver).
- **Windows Filtering Platform (WFP)** is a set of hook points ("layers") inside `tcpip.sys` where filters can inspect, allow, block or modify traffic. Windows Firewall is built on it, and Microsoft names firewalls, intrusion detection and antivirus programs as products that use it ([Microsoft Learn, *Windows Filtering Platform*](https://learn.microsoft.com/en-us/windows/win32/fwp/windows-filtering-platform-start-page)). It is Windows' Netfilter.
- **Network Driver Interface Specification (NDIS)** is the framework every network driver plugs into. NDIS is roughly Linux's `net_device` layer plus the queueing discipline (qdisc) hook point, as one formal contract. It defines four kinds of driver, and the first three matter here:
  - **Protocol drivers** sit on top (`tcpip.sys` is one).
  - **Miniport drivers** sit at the bottom, one per Network Interface Card (NIC) model.
  - **Filter drivers** sit in between and see every packet.
  - **Intermediate drivers** act as a miniport to the drivers above them and as a protocol to those below.
- **`NET_BUFFER_LIST`** is the structure that carries packets through NDIS, the counterpart of the `sk_buff` you met in `hostnet-linux-stack`. A `NET_BUFFER_LIST` holds one or more `NET_BUFFER` structures, each describing one packet's data in memory.

An analogy for NDIS: it is a standard shipping container. The protocol driver packs it, any number of filter drivers can open the doors and look inside, and the miniport driver loads it onto the truck. Because the container is standard, a firewall vendor can write one filter driver that works with every NIC.

## Why Windows networking is built from interfaces

Each of those five names is a contract between two groups of people who don't share code. Linux promises no stable interface inside the kernel: when one changes, every driver in the source tree is updated with it ([Kroah-Hartman, *The Linux Kernel Driver Interface*](https://docs.kernel.org/process/stable-api-nonsense.html)). Windows can't work that way: its network cards and firewall products come from other companies, as finished drivers. This lesson's own reasoning is that stable, documented interfaces are therefore the price of admission. Three of them show what such a contract buys and what it costs.

**Winsock** lets a program use the network without knowing whose TCP/IP code is underneath. The interface follows the sockets of Berkeley Unix, with extensions for Windows' message-driven programs ([Hall, 1993](https://ftp.acc.umu.se/mirror/archive/ftp.sunet.se/pub/pc/windows/winsock-indstate/faq+txt/WsGuide.txt)). That shared ancestor is why the calls look so familiar from Linux.

**NDIS** separates the hardware from everything above it. NDIS abstracts the network hardware from the drivers above it and defines a standard interface between layered drivers, so a card's driver and a protocol driver can be written separately ([Microsoft Learn, *Overview of NDIS Driver Types*](https://learn.microsoft.com/en-us/windows-hardware/drivers/network/ndis-drivers)). The cost, in this lesson's reasoning, is layers. Every filter in the path is more code for each packet to pass through, and one faulty filter can break a network whose card and cable are perfectly healthy.

**WFP** replaced several separate filtering interfaces that older Windows releases had. One filtering engine now decides, and settles disagreements when products from different vendors want different things ([Microsoft Learn, *About Windows Filtering Platform*](https://learn.microsoft.com/en-us/windows/win32/fwp/about-windows-filtering-platform)). In this lesson's reasoning, the gain is a defined outcome when two security products meet, and the cost, as you'll see in the firewall section, is that no single product's rule list tells you the whole decision.

## The path of a packet through Windows

```mermaid
flowchart TB
  APP["application<br/>(Winsock)"] --> AFD["afd.sys<br/>socket layer"]
  AFD --> TCPIP["tcpip.sys<br/>TCP · UDP · IP · routing"]
  TCPIP --- WFP["WFP layers<br/>firewall, VPN, antivirus"]
  TCPIP --> NDIS["NDIS"]
  NDIS --> LWF["filter drivers<br/>(Hyper-V switch, QoS, capture)"]
  LWF --> MP["miniport driver<br/>(NIC model)"]
  MP --> NIC["NIC queues"]
```

**Transmit.** The application's `send()` copies data into the socket's send buffer in `afd.sys`. `tcpip.sys` segments it (or, with Large Send Offload, hands the NIC one large buffer to segment, exactly like TCP Segmentation Offload (TSO) on Linux), looks up the route and the neighbor entry, and passes a `NET_BUFFER_LIST` down through NDIS.

On the way down, WFP callouts (filters that run a driver's own code) at the outbound transport and network layers get to veto it, and NDIS filter drivers can inspect or queue it. The miniport driver maps the buffers for Direct Memory Access (DMA) and puts descriptors on the NIC's transmit ring.

**Receive.** The NIC writes a frame into memory and raises an interrupt. The miniport's interrupt service routine does almost nothing; it schedules a **Deferred Procedure Call (DPC)**, which runs soon after at a lower priority and does the real work: it collects the completed receive descriptors and indicates them up through NDIS as a chain of `NET_BUFFER_LIST` structures.

That is the same split you saw on Linux, where the hard interrupt only schedules the softirq and New API (NAPI) polling does the work. Newer Windows releases also offer an NDIS poll mode for drivers, which is Microsoft's closest equivalent to NAPI polling.

Why split the work at all, and why wasn't the split enough? An interrupt routine runs at a very high priority, so anything it does holds up the rest of the machine; it should do as little as possible. The DPC fixed that but left another problem. A driver in a DPC doesn't know how much the system can absorb, so it hands up everything waiting in the queue, and under heavy load that can overwhelm the system.

Poll mode, available from NDIS 6.85, moves the decision to NDIS, which tells the driver how many packets it may deliver in each round and when to turn interrupts back on ([Microsoft Learn, *NDIS Poll Mode*](https://learn.microsoft.com/en-us/windows-hardware/drivers/network/ndis-poll-mode)).

| Stage | Linux name (`hostnet-linux-stack`) | Windows name |
|---|---|---|
| Socket layer | socket, `struct sock` | Winsock, `afd.sys` |
| Packet structure | `sk_buff` | `NET_BUFFER_LIST` / `NET_BUFFER` |
| Transport and IP | `net/ipv4`, `net/ipv6` | `tcpip.sys` (one dual-stack driver) |
| Packet filter hooks | Netfilter, `nftables` | WFP layers and callouts |
| Device layer | `net_device`, qdisc | NDIS, filter drivers |
| Driver | NIC driver with NAPI poll | NDIS miniport driver |
| Deferred receive work | softirq (`NET_RX`) | DPC |
| Isolated stack | network namespace | network compartment |

Windows differs from Linux in some defaults you can see on the wire:
- **Time to Live (TTL).** Windows has long sent IP packets with a TTL of 128, where Linux and macOS use 64. That is a quick way to guess the operating system behind a reply in a capture. The value is configurable. (Microsoft's [TCP/IP parameter reference](https://learn.microsoft.com/en-us/troubleshoot/windows-client/networking/tcpip-and-nbt-configuration-parameters) gives 128 for Windows XP; [Linux ip-sysctl](https://docs.kernel.org/networking/ip-sysctl.html); [XNU ip.h](https://github.com/apple-oss-distributions/xnu/blob/main/bsd/netinet/ip.h).)
- **Ephemeral source ports.** Windows uses 49152–65535, the range the Internet Assigned Numbers Authority sets aside for dynamic use. Linux defaults to 32768–60999. ([RFC 6335 §6](https://www.rfc-editor.org/rfc/rfc6335.html#section-6); [Microsoft Learn](https://learn.microsoft.com/en-us/troubleshoot/windows-server/networking/default-dynamic-port-range-tcpip-chang) gives the Windows default.)
- **Congestion control.** Recent Windows 10 releases and Windows Server 2019 use CUBIC by default, the same algorithm Linux uses by default. Windows Server 2016 does not. ([Microsoft Networking Blog, 2018](https://techcommunity.microsoft.com/t5/Networking-Blog/Windows-Transport-converges-on-two-Congestion-Providers-Cubic/ba-p/339819).)
- **Receive window.** It grows automatically ("Receive Window Auto-Tuning"), much like Linux `tcp_rmem` autotuning.

The move to CUBIC has a reason. The classic algorithm, Reno, opens its sending window slowly after each loss, so on a fast link over a long distance it spends much of its time using only part of the capacity. CUBIC grows the window along a cubic curve instead: quickly at first, cautiously near the level where the last loss happened, then quickly again. Its specification says the Linux, Windows and Apple stacks have all adopted it as their default ([Request for Comments (RFC) 9438 §1 and §3](https://www.rfc-editor.org/rfc/rfc9438.html#section-1)).

So on this point the three systems you meet most often behave alike.

Windows groups its TCP defaults into named **settings** (templates) rather than one global set of `sysctl` values. `Get-NetTCPSetting` lists them, among them `Internet`, `Datacenter`, `InternetCustom` and `DatacenterCustom`, each with its own congestion provider, initial congestion window (in multiples of the Maximum Segment Size), minimum retransmission timeout, delayed acknowledgment timer and auto-tuning level.

A **transport filter** (`New-NetTransportFilter`) applies a setting to a port number or a destination address range, so a server can use one set of timers towards its own data center and another towards the internet. Which parameters you may change depends on the release: Microsoft lists several as read-only on Windows 10.

When a Windows host's TCP behaves differently from a Linux host on the same path, compare the setting it actually uses, not just one value.

<details class="deeper"><summary>Going deeper: the neighbor cache and its states</summary>

Windows runs Neighbor Unreachability Detection, the state machine Request for Comments (RFC) 4861 defines for IPv6 Neighbor Discovery (ND), for IPv4 too: Microsoft's `Get-NetNeighbor` documentation calls the IPv4 neighbor cache the Address Resolution Protocol (ARP) cache and lists the same states for both families. `Get-NetNeighbor` shows them in its `State` column:

| State | Meaning | What happens next |
|---|---|---|
| `Incomplete` | a request has been sent, no answer yet | after the retries run out the entry fails and packets queued for it are dropped |
| `Reachable` | known to have been reachable recently | stays usable for the reachable time, then goes `Stale` |
| `Stale` | not confirmed lately, still used | the next packet sent through it starts a short `Delay` (to give TCP a chance to confirm it), then a check (`Probe`) |
| `Probe` | unicast Neighbor Solicitation probes are being sent | `Reachable` on an answer, `Unreachable` if none |
| `Permanent` | static entry (`New-NetNeighbor`) | never ages |
| `Unreachable` | the address is unreachable | |

RFC 4861 §10 sets the base reachable time at 30,000 milliseconds, and §6.3.4 has each host randomize its actual reachable time between 0.5 and 1.5 times the base, so neighbors don't all expire at once. Linux implements the same state machine (`ip neigh` shows `REACHABLE`, `STALE`, `DELAY`, `PROBE`), so the two behave alike on the wire: no ARP traffic while an entry is `Reachable`, unicast probes when it is checked after going `Stale`.

</details>

```show
title: A received frame climbs the Windows stack
text: A frame arrives at a Windows server's NIC and reaches an application's socket.
simplifies: The stack is drawn as a chain of boxes; filter drivers and RSS are left out.
stage:
  nodes:
    nic: {at: [100, 340], kind: switch, label: NIC + miniport}
    ndis: {at: [300, 200], kind: switch, label: NDIS}
    tcpip: {at: [520, 200], kind: switch, label: tcpip.sys + WFP}
    afd: {at: [740, 200], kind: switch, label: afd.sys (Winsock)}
    app: {at: [920, 60], kind: host, label: application}
  links: [nic-ndis, ndis-tcpip, tcpip-afd, afd-app]
simulate:
  - caption: The NIC writes the frame into memory and raises an interrupt. The interrupt routine only schedules a Deferred Procedure Call, the Windows cousin of Linux's softirq.
    ports: {nic:ndis: {text: "interrupt → DPC", tone: info}}
  - caption: The DPC collects the frames and indicates them up through NDIS as NET_BUFFER_LISTs, the Windows sk_buff.
    send: [{path: [nic, ndis, tcpip], label: NET_BUFFER_LIST, color: "#e8590c"}]
  - caption: tcpip.sys handles IP and TCP, and the Windows Filtering Platform's layers apply firewall rules, as Netfilter does on Linux.
    send: [{path: [tcpip, afd], label: TCP payload, color: "#e8590c"}]
  - caption: afd.sys queues the data on the socket, and the application's recv() reads it.
    send: [{path: [afd, app], label: recv(), color: "#2b8a3e"}]
```

```quiz
question: "A reply in a capture arrives with TTL 127 after one router hop. Which operating system most likely sent it?"
choices:
  - text: "Windows, which starts at TTL 128"
    correct: true
    why: "Linux and macOS start at 64."
  - text: "Linux"
    why: "Linux starts at 64, so it would arrive as 63."
  - text: "You can't tell anything from TTL"
    why: "Starting TTLs differ by OS, which makes a quick guess possible."
```

```quiz
question: "What is the Windows equivalent of a Linux network namespace?"
choices:
  - text: "A network compartment"
    correct: true
    why: "Compartments give separate stacks, listed with Get-NetCompartment."
  - text: "A Hyper-V switch"
    why: "That's the equivalent of a Linux bridge."
  - text: "A WFP callout"
    why: "WFP is the filtering layer, like Netfilter."
```

## Receive Side Scaling, Receive Segment Coalescing and Large Send Offload

A single central processing unit (CPU) core can only process so many packets per second. On Linux you met Receive Side Scaling (RSS), which spreads incoming flows across cores. Microsoft documents RSS as part of NDIS, and it works the same way on Windows: the NIC hashes each packet's source and destination addresses and ports with the Toeplitz hash, looks the hash up in an **indirection table**, and places the packet in the receive queue whose interrupt and DPC run on the chosen core.

Every packet of one TCP connection hashes to the same core, so there's no reordering.

Why not simply give each packet to whichever core is free? Because the cores would then fight over the same connection. Microsoft lists what keeping a connection on one core avoids: cores waiting on each other's locks, data being reloaded from one core's cache into another's, and packets of one connection arriving out of order.

The hash is keyed with a secret so that a remote attacker can't choose addresses and ports that all land on one core ([Microsoft Learn, *Introduction to Receive Side Scaling*](https://learn.microsoft.com/en-us/windows-hardware/drivers/network/introduction-to-receive-side-scaling)). The trade-off is that RSS spreads connections, not packets. One very large transfer still has only one core to work with, however many are idle.

<details class="deeper"><summary>Going deeper: what goes into the RSS hash</summary>

The hash takes two inputs: a 40-byte (320-bit) secret key, which the overlying driver gives the NIC, and the header fields chosen by the configured **hash type**. NDIS defines hash types for IPv4 and IPv6 addresses only, for addresses plus TCP ports and for addresses plus User Datagram Protocol (UDP) ports. A NIC must support at least one IPv4 combination; the others are optional.

If a packet doesn't fit the configured type (a UDP packet when only TCP hashing is set, or an IP fragment, which is hashed on addresses only), the NIC computes no hash, or the address-only one, and the packet takes the non-RSS path.

The low-order bits of the hash index the **indirection table**; each entry names a processor. Microsoft's example uses 6 bits and a 64-entry table, and notes that the table is typically two to eight times the number of processors. Rewriting the table, not the hash, is how Windows rebalances: if core 2 is overloaded, some entries move to other cores. Microsoft warns that for a short time after a change, packets can be processed on the wrong processor, a normal transient condition.

Two practical results. First, whether UDP flows between two hosts spread over cores depends on whether UDP hashing is enabled and supported: with address-only hashing they all land on one core. Second, every flow inside a tunnel shares the same outer addresses, so with address-based hashing the whole tunnel lands on one core.

</details>

```mermaid
flowchart LR
  PKT["incoming packet"] --> H["Toeplitz hash<br/>of src/dst IP + ports"]
  H --> IT["indirection table<br/>(hash bits → queue)"]
  IT --> Q0["queue 0 → CPU 0 DPC"]
  IT --> Q1["queue 1 → CPU 2 DPC"]
  IT --> Q2["queue 2 → CPU 4 DPC"]
```

Two offloads complete the picture:

- **Receive Segment Coalescing (RSC)** merges consecutive TCP segments of one flow into one large packet before the stack sees it, so `tcpip.sys` processes one 64-kilobyte (KB) packet instead of forty-five small ones. It is the Windows name for what Linux calls Generic Receive Offload (GRO), done in NIC hardware, or in software inside the Hyper-V switch.
- **Large Send Offload (LSO)** is the transmit side: the stack hands the NIC up to 64 KB and the NIC cuts it into segments no larger than the Maximum Segment Size (MSS). Linux calls the same feature TSO.

Both offloads attack the same cost. Much of the work of handling a packet is the same whether it carries 100 bytes or 60,000: every layer reads the headers and makes its decisions once per packet. Merging a run of segments means the stack examines one header for the whole run.

Microsoft's design sets a limit on how clever this may be: merging must not disturb TCP's congestion and flow control or throw away information TCP uses ([Microsoft Learn, *Overview of Receive Segment Coalescing*](https://learn.microsoft.com/en-us/windows-hardware/drivers/network/overview-of-receive-segment-coalescing)). The price you pay is in captures. What a capture tool on the host sees is no longer what was on the wire, as the last section of this lesson shows.

You inspect and change all three per adapter: `Get-NetAdapterRss -Name Ethernet` lists whether RSS is enabled, the base processor, the maximum number of processors and the number of receive queues and the indirection table. `Get-NetAdapterRsc` and `Get-NetAdapterLso` show the other two. When a Windows server shows one core pinned at 100% under network load while the others idle, the first suspect is RSS disabled or limited to one processor, the same diagnosis you'd make with `/proc/interrupts` on Linux.

```show
title: RSS spreads flows over cores; RSC merges segments
text: Two TCP flows arrive at a Windows server's NIC with RSS and RSC on.
simplifies: Two cores and two flows; the indirection table is shown as the result.
stage:
  nodes:
    wire: {at: [100, 200], kind: host, label: network}
    nic: {at: [400, 200], kind: switch, label: NIC (RSS hash)}
    cpu0: {at: [800, 80], kind: host, label: core 0}
    cpu1: {at: [800, 320], kind: host, label: core 1}
  links: [wire-nic, nic-cpu0, nic-cpu1]
simulate:
  - caption: The NIC hashes each packet's addresses and ports. Flow A's hash maps to queue 0, flow B's to queue 1, through the indirection table.
    send: [{from: wire, to: nic, label: flow A, color: "#e8590c"}, {from: wire, to: nic, label: flow B, color: "#c2255c", at: 0.2}]
  - caption: Each queue interrupts its own core, so two cores share the work and each flow stays in order on one core.
    send: [{from: nic, to: cpu0, label: flow A, color: "#e8590c"}, {from: nic, to: cpu1, label: flow B, color: "#c2255c"}]
  - caption: RSC merges flow A's back-to-back segments into one large packet before tcpip.sys sees it, much as GRO does on Linux.
    send: [{from: nic, to: cpu0, label: "1 × 64 KB (was 45)", color: "#e8590c"}]
```

```quiz
question: "A Windows server shows one core at 100% during a transfer while the others idle. What do you check first?"
choices:
  - text: "Get-NetAdapterRss, in case RSS is disabled or limited to one processor"
    correct: true
    why: "Without RSS every receive lands on one core."
  - text: "Get-NetAdapterLso"
    why: "LSO is the transmit offload; the symptom points at receive spreading."
  - text: "The Windows Firewall rules"
    why: "Firewall rules don't pin traffic to one core."
```

## The Linux tools you know, in PowerShell and `netsh`

Windows has three generations of tools side by side. The oldest (`ipconfig`, `route`, `arp`, `netstat`, `tracert`) come from the 1990s and still work. `netsh` is a command shell with contexts (`netsh interface`, `netsh advfirewall`, `netsh trace`). The modern tools are PowerShell cmdlets in the `NetTCPIP`, `NetAdapter` and `NetSecurity` modules, which return objects you can filter: `Get-NetTCPConnection -State Established | Where-Object RemotePort -eq 443`. Microsoft documents the cmdlets as the preferred interface, and some `netsh` contexts are marked deprecated.

| Question | Linux (the two host labs) | Windows |
|---|---|---|
| Interfaces and link state | `ip -br link` | `Get-NetAdapter` |
| Addresses | `ip -br addr` | `Get-NetIPAddress`, `Get-NetIPConfiguration`, `ipconfig /all` |
| Interface Maximum Transmission Unit (MTU), metric, forwarding | `ip link`, `sysctl net.ipv4.ip_forward` | `Get-NetIPInterface`; `Set-NetIPInterface -Forwarding Enabled` |
| Routing table | `ip route` | `Get-NetRoute`, `route print` |
| Which route for this destination? | `ip route get 10.1.1.1` | `Find-NetRoute -RemoteIPAddress 10.1.1.1` |
| Add a route | `ip route add` | `New-NetRoute`, `route add -p` |
| Neighbor cache: Address Resolution Protocol (ARP) and Neighbor Discovery (ND) | `ip neigh` | `Get-NetNeighbor`, `arp -a` |
| TCP sockets with owning process | `ss -tanp` | `Get-NetTCPConnection` (has `OwningProcess`), `netstat -ano` |
| UDP sockets | `ss -uanp` | `Get-NetUDPEndpoint` |
| TCP settings | `sysctl net.ipv4.tcp_*` | `Get-NetTCPSetting`, `netsh interface tcp show global` |
| Protocol counters | `nstat`, `netstat -s` | `netstat -s`, `Get-NetAdapterStatistics` |
| NIC drops | `ip -s link`, `ethtool -S` | `Get-NetAdapterStatistics`, performance counter `Packets Received Discarded` |
| Offloads and ring sizes | `ethtool -k`, `ethtool -g` | `Get-NetAdapterLso`, `Get-NetAdapterRsc`, `Get-NetAdapterChecksumOffload`, `Get-NetAdapterAdvancedProperty` |
| RSS queues | `ethtool -l`, `ethtool -x` | `Get-NetAdapterRss` |
| Reachability and path | `ping`, `traceroute`, `nc -z host 443` | `ping`, `tracert`, `pathping`, `Test-NetConnection host -Port 443 -TraceRoute` |
| Domain Name System (DNS) lookup | `dig`, `resolvectl query` | `Resolve-DnsName`; `Get-DnsClientServerAddress`, `Clear-DnsClientCache` |
| Firewall rules | `nft list ruleset` | `Get-NetFirewallRule`, `netsh advfirewall`; `netsh wfp show filters` for the raw WFP view |
| Marking and rate limits | `tc`, `nft` Differentiated Services Code Point (DSCP) rules | `New-NetQosPolicy` (DSCP marking, throttle rate) |
| Packet capture | `tcpdump -i eth1 -w f.pcap` | `pktmon start --capture`, `pktmon stop`, `pktmon etl2pcap`; `netsh trace start capture=yes` |
| Isolated stacks | `ip netns` | network compartments: `Get-NetCompartment` |

<details class="deeper"><summary>Capturing packets on Windows: pktmon and netsh trace</summary>

Windows has no built-in `tcpdump`, but it has two built-in capture tools.

**Packet Monitor** (`pktmon`, in Windows 10 version 1809 and later) captures at several points along the NDIS path, so it can tell you *which component* dropped a packet: a filter driver, the Hyper-V switch, or the miniport. It writes an event trace file (`.etl`); `pktmon etl2pcap` converts it into a pcapng file Wireshark opens. `netsh trace start capture=yes tracefile=c:\trace.etl` is the older tool; it also writes `.etl`, which needs conversion before Wireshark can read it.

Many people simply install Wireshark with its Npcap capture driver, which uses the NDIS Light-Weight Filter API ([Npcap](https://npcap.com/)).

</details>

```quiz
question: "Which Windows tool can tell you which component along the NDIS path dropped a packet?"
choices:
  - text: "pktmon"
    correct: true
    why: "Packet Monitor captures at several points and reports drop reasons."
  - text: "ipconfig /all"
    why: "It shows addresses and configuration, not drops."
  - text: "route print"
    why: "That's the routing table."
```

```quiz
question: "What is the Windows counterpart of ip route get 10.1.1.1?"
choices:
  - text: "Find-NetRoute -RemoteIPAddress 10.1.1.1"
    correct: true
    why: "It shows which route and source address Windows would use."
  - text: "Get-NetNeighbor"
    why: "That's the ARP and ND cache, like ip neigh."
  - text: "Test-NetConnection"
    why: "That tests reachability; it doesn't show the route chosen."
```

## The Hyper-V virtual switch

Every Windows Server with the Hyper-V role, and every Windows 10 or 11 machine running Hyper-V, has a **Hyper-V virtual switch**. It is a Layer 2 switch implemented in software, like the Linux bridge from `hostnet-linux-namespaces`. Microsoft describes built-in support for NDIS filter drivers and WFP callout drivers, so independent vendors can add *extensions* for monitoring, security and forwarding ([Microsoft Learn, *Hyper-V Virtual Switch*](https://learn.microsoft.com/en-us/windows-server/virtualization/hyper-v/virtual-switch)).

Hyper-V's structure explains the switch's place. The hypervisor sits directly on the hardware and divides the machine into **partitions**, which are isolated from each other. The first, called the root, runs Windows and has direct access to the devices. Every VM is a child partition that sees only virtual devices, and its requests travel to the root over an internal channel called the VMBus ([Microsoft Learn, *Hyper-V Architecture*](https://learn.microsoft.com/en-us/windows-server/virtualization/hyper-v/architecture)).

So the Windows you log in to on such a machine is itself a partition, though a privileged one, and the virtual switch in it connects both the VMs and Windows to the network. In this lesson's reasoning, the gain is that hardware vendors' ordinary Windows drivers serve every VM, and the cost is dependence: VM traffic normally passes through the root, so a problem there affects every guest.

A Hyper-V switch is one of three types:

| Type | What it connects | Linux bridge equivalent |
|---|---|---|
| **External** | VMs, the host, and a physical NIC | a bridge with the physical NIC enslaved (`ip link set eth0 master br0`) |
| **Internal** | VMs and the host, no physical NIC | a bridge with an IP address on the host and no uplink |
| **Private** | VMs only | a bridge with no host address and no uplink |

The type names come from Microsoft's [switch-creation guide](https://learn.microsoft.com/en-us/windows-server/virtualization/hyper-v/get-started/create-a-virtual-switch-for-hyper-v-virtual-machines); the explanation that follows is this lesson's own reasoning. The three types are three answers to one question: who should be able to reach this VM? External suits a server that others must use. Internal suits a test machine that only you need. Private suits experiments that must not touch any real network. Choosing the wrong one produces a VM that is healthy but unreachable, or one that is exposed when you meant it not to be.

When you create an external switch, Windows moves the host's IP configuration off the physical NIC onto a new virtual adapter named `vEthernet (<switch name>)`. That's the same thing you do on Linux when you enslave `eth0` to a bridge and move its address to `br0`, and it's why a host briefly loses connectivity when you create the switch.

```mermaid
flowchart TB
  VM1["VM 1<br/>vNIC (VLAN 10)"] --> SW["Hyper-V switch<br/>(external)"]
  VM2["VM 2<br/>vNIC (VLAN 20)"] --> SW
  HOST["host OS<br/>vEthernet adapter"] --> SW
  SW --> TEAM["NIC team<br/>(Switch Embedded Teaming)"]
  TEAM --> N1["NIC 1"]
  TEAM --> N2["NIC 2"]
```

Several features give the switch hardware help or production policy:

- **VLANs per virtual NIC.** `Set-VMNetworkAdapterVlan -VMName web -Access -VlanId 10` puts a VM's adapter in access mode on Virtual LAN (VLAN) 10; the switch adds and removes the Institute of Electrical and Electronics Engineers (IEEE) 802.1Q tag on the uplink. Trunk mode is available for VMs that tag their own traffic.
- **Port access control lists.** `Add-VMNetworkAdapterAcl` allows or denies traffic on one VM's switch port by address, a simple firewall outside the guest.
- **Guards against impersonation.** Three more adapter settings (`Set-VMNetworkAdapter`) stop a VM from posing as another machine:
  - **MAC address spoofing** `Off` lets the VM send only with its assigned Media Access Control (MAC) address.
  - **DHCP guard** drops Dynamic Host Configuration Protocol (DHCP) server messages from the VM.
  - **Router guard** drops its Router Advertisement and Redirect messages.
- **Virtual Machine Queue (VMQ).** The NIC sorts incoming frames by destination MAC address into a separate hardware queue per VM, which spreads the processing for different VMs over several processors ([Microsoft Learn, *Introduction to NDIS VMQ*](https://learn.microsoft.com/en-us/windows-hardware/drivers/network/introduction-to-ndis-virtual-machine-queue--vmq-)). Newer variants, Virtual Machine Multi-Queue (VMMQ) and Dynamic VMMQ, build on it.
- **Switch Embedded Teaming (SET).** Teams up to eight physical NICs inside the switch itself for bandwidth and failover. It supports only switch-independent configuration, so the physical switch needs no Link Aggregation Control Protocol (LACP) setup and its ports stay independent ([Microsoft Learn, *Host network requirements*](https://learn.microsoft.com/en-us/azure/azure-local/concepts/host-network-requirements)), and traffic is spread by Hyper-V port or by a dynamic flow-based method. Microsoft's [removed-features list](https://learn.microsoft.com/en-us/windows-server/get-started/removed-deprecated-features-windows-server) says the Hyper-V switch can no longer be bound to the older standalone teaming feature, Load Balancing and Failover (LBFO), only to SET.

In this lesson's reasoning, the guards in this list exist because a VM may belong to someone you don't trust. On a physical network, a rogue DHCP server needs someone to walk in and plug it in; on a shared host, any tenant with a VM could start one and direct its neighbors' traffic to itself. Microsoft describes DHCP guard as protection against exactly that attack ([Microsoft Learn, *Hyper-V Virtual Switch*](https://learn.microsoft.com/en-us/windows-server/virtualization/hyper-v/virtual-switch)).

VMQ and SET address performance and compatibility. Microsoft describes VMQ as moving receive filtering into the adapter, which sorts frames by MAC address into per-VM queues and uses DMA to write them straight into VM memory, avoiding a copy.

SET came after the older teaming: Microsoft's networking team calls the older teaming incompatible with several advanced features, and notes that only SET can team cards that use Remote Direct Memory Access, a way to move data between machines' memory with little processor work ([Cuomo, 2020](https://techcommunity.microsoft.com/blog/networkingblog/teaming-in-azure-stack-hci/1070642)). The cost is that SET requires symmetric (identical) adapters ([Microsoft Learn](https://learn.microsoft.com/en-us/azure/azure-local/concepts/host-network-requirements)).

```show
title: Creating an external switch moves the host's address
text: A Hyper-V host with one physical NIC creates an external switch.
simplifies: One VM and one NIC; VMQ and SET left out.
stage:
  nodes:
    lan: {at: [100, 200], kind: switch, label: physical LAN}
    nic: {at: [350, 200], kind: switch, label: physical NIC}
    vsw: {at: [600, 200], kind: switch, label: Hyper-V switch}
    host: {at: [850, 80], kind: host, label: vEthernet (host)}
    vm: {at: [850, 320], kind: host, label: VM web · VLAN 10}
  links: [lan-nic, nic-vsw, vsw-host, vsw-vm]
simulate:
  - caption: The host's IP configuration moves off the physical NIC onto a new virtual adapter, vEthernet, just as enslaving eth0 to br0 moves its address on Linux. The host blips offline during the move.
    ports: {vsw:host: {text: host IP moved here, tone: warn}}
  - caption: The VM's adapter is in access mode, VLAN 10. Its frame leaves untagged and the switch adds the 802.1Q tag on the uplink.
    send:
      - path: [vm, vsw, nic, lan]
        label: frame
        color: "#e8590c"
        pdu: {proto: Ethernet + 802.1Q, VLAN: "10", Src MAC: VM web}
  - caption: Returning frames are sorted by destination MAC into the VM's own hardware queue (VMQ), so receive work for different VMs can be spread over several processors.
    send: [{path: [lan, nic, vsw, vm], label: "dst MAC web", color: "#c2255c"}]
```

```quiz
question: "Which Hyper-V switch type connects VMs and the host but no physical NIC?"
choices:
  - text: "Internal"
    correct: true
    why: "Like a Linux bridge with a host address and no uplink."
  - text: "External"
    why: "External includes a physical NIC."
  - text: "Private"
    why: "Private connects VMs only, with no host address."
```

```quiz
question: "Why does Switch Embedded Teaming need no special configuration on the physical switch?"
choices:
  - text: "It's switch-independent and doesn't use LACP"
    correct: true
    why: "Each physical port stays independent; Hyper-V spreads traffic itself."
  - text: "It uses one NIC at a time"
    why: "It teams up to eight NICs for bandwidth and failover."
  - text: "The physical switch learns it from CDP"
    why: "No discovery protocol is involved; it simply doesn't need LACP."
```

## Windows Subsystem for Linux networking

WSL lets a Linux distribution run on Windows, and its networking changed completely between versions:

- **WSL 1** had no Linux kernel. It translated Linux system calls into Windows ones, so a Linux program's sockets *were* Windows sockets. Linux and Windows shared one IP address and one set of ports, which is why an app in WSL 1 could be reached on the Local Area Network (LAN) like any Windows app ([Microsoft Learn, *Accessing network applications with WSL*](https://learn.microsoft.com/en-us/windows/wsl/networking)).
- **WSL 2** runs a real Linux kernel in a lightweight Hyper-V utility VM. The Linux side has its own `eth0`, its own routing table and its own Netfilter. Everything you learned in `hostnet-linux-namespaces` applies inside it.

Why start over? WSL 1 was an elegant idea: keep one kernel and translate. Windows NT had been designed from the start to host several programming interfaces, and WSL 1 built on that with drivers that answered Linux system calls using Windows ones, with no Linux code inside ([Microsoft, *Windows Subsystem for Linux Overview*, 2016](https://learn.microsoft.com/en-us/archive/blogs/wsl/windows-subsystem-for-linux-overview)). But Linux has hundreds of system calls, and some programs, Docker among them, need ones that were never translated. Microsoft built WSL 2 around the two requests users made most: faster file access and support for more programs ([Loewen, 2019](https://devblogs.microsoft.com/commandline/announcing-wsl-2/)).

A real kernel answered both, but networking paid for it. In WSL 1 there was only one network stack, so there was nothing to connect. In WSL 2 there are two, one for each kernel, and the modes below are two ways to join them.

WSL 2 has two main networking modes, chosen in the user's `.wslconfig` file under `[wsl2]`:

| | Network Address Translation (NAT) mode (the default) | Mirrored mode (`networkingMode=mirrored`) |
|---|---|---|
| Linux `eth0` address | a private address on an internal Hyper-V switch, different from the Windows address | the same addresses as the Windows interfaces, mirrored into Linux |
| Packets leaving the PC | Windows translates the source address to its own address: NAT | sent with the Windows address directly; no NAT |
| Windows apps reaching a Linux service | through `localhost` forwarding | through `localhost` |
| Other machines reaching a Linux service | needs a port proxy rule on Windows | works like a Windows service, subject to the Hyper-V firewall |
| IPv6, multicast, VPN friendliness | limited | better: Linux sees the Windows interfaces and VPN routes |
| Availability | all WSL 2 versions | Windows 11 version 22H2 and later |

In NAT mode, the Linux side's default gateway is the Windows host's address on the internal switch, and, in many setups, the Windows side shows an adapter named `vEthernet (WSL)` or similar (seen in practice, not from the cited pages). This is exactly the structure of the Docker bridge network you meet in `platform-docker`: a private subnet behind a bridge, a gateway address on the host, and source NAT on the way out.

The classic support call ("my company VPN works in Windows but not in WSL") comes from this NAT layer and from DNS: the VPN client changes Windows routes and DNS servers that the Linux side doesn't see. Mirrored mode and the `dnsTunneling` option exist to fix those two problems.

In this lesson's reasoning, NAT is a sensible default, because it works on any network the PC joins and asks nothing of that network. What it can't do is make Linux look like part of the PC. Mirrored mode takes the other approach: it copies the Windows interfaces into Linux instead of hiding Linux behind them.

DNS tunneling came with it for a related reason. A Linux lookup used to travel as a packet to the Windows host, where a firewall or VPN could block it; the tunnel passes the question to Windows without using a network packet ([Loewen, 2023](https://devblogs.microsoft.com/commandline/windows-subsystem-for-linux-september-2023-update/)). The cost of mirroring is exposure: Microsoft's documentation lets a Linux service be reached directly from the LAN and tells you to configure the Hyper-V firewall for inbound connections.

<details class="deeper"><summary>Going deeper: when WSL 2 and mirrored mode arrived</summary>

**WSL 2 and mirrored mode.** Craig Loewen announced WSL 2 in May 2019 ([Loewen, 2019](https://devblogs.microsoft.com/commandline/announcing-wsl-2/)). Mirrored mode was announced in September 2023 and described as a complete overhaul of the earlier networking design ([Loewen, 2023](https://devblogs.microsoft.com/commandline/windows-subsystem-for-linux-september-2023-update/)).

</details>

```show
title: WSL 2 in NAT mode and in mirrored mode
text: Linux in WSL 2 reaches a server behind the company VPN.
simplifies: The VPN is one route on Windows; DNS tunneling is left out.
stage:
  nodes:
    linux: {at: [100, 200], kind: host, label: WSL 2 Linux}
    win: {at: [450, 200], kind: router, label: Windows host}
    vpn: {at: [800, 80], kind: router, label: company VPN}
    srv: {at: [800, 320], kind: host, label: internal server}
  links: [linux-win, win-vpn, vpn-srv]
simulate:
  - caption: "NAT mode: Linux has its own private eth0 behind an internal Hyper-V switch, with Windows as gateway. It doesn't see the VPN's routes or DNS."
    send: [{from: linux, to: win, label: "src private · dst server", color: "#e8590c", drop: "VPN route not visible"}]
  - caption: "Mirrored mode: Linux sees the Windows interfaces, addresses and VPN routes directly, with no NAT."
    send: [{path: [linux, win, vpn, srv], label: "src Windows address", color: "#e8590c"}]
```

```quiz
question: "Linux in WSL 2 can't reach hosts behind the company VPN, though Windows can. What is the likely fix?"
choices:
  - text: "Switch .wslconfig to networkingMode=mirrored, so Linux sees the VPN routes and DNS"
    correct: true
    why: "In NAT mode Linux sits behind a private switch and misses the VPN's routes."
  - text: "Go back to WSL 1"
    why: "That would work too, but loses the real Linux kernel; mirrored mode is the modern fix."
  - text: "Add an RSS queue"
    why: "RSS is about CPU spreading, not reachability."
```

## Windows Defender Firewall on the Windows Filtering Platform

The firewall is the part of Windows networking that most often explains "it works from here but not from there", so it is worth knowing how WFP decides. Windows Firewall and Windows Defender Firewall mean the same firewall in this lesson.

**Profiles.** Windows Firewall has three network profiles, and rules are assigned to profiles. **Domain** is applied automatically to a device joined to an Active Directory domain when it detects a domain controller; it can't be set by hand. **Private** is meant for trusted networks such as a home network and can be set by an administrator. **Public** is for untrusted networks and is the default for unidentified networks.

The firewall uses Network Location Awareness to decide which profile applies, and `Get-NetConnectionProfile` shows the active category per network. So a server whose rule allows port 443 only on the Domain profile stops answering if it no longer detects a domain controller and its network falls back to the Private or Public profile. By default the firewall blocks incoming traffic unless solicited or matching a rule, and allows outgoing traffic unless a rule matches.

**Decisions per connection, not per packet.** WFP's Application Layer Enforcement (ALE) layers do the stateful filtering. Traffic there is classified per connection or per socket operation (a connect, an accept, a `listen()`), while the other layers classify per packet. ALE layers are also the only WFP layers that can filter by application (its file name) and by user. That is why a firewall rule can name a program (`-Program C:\app\server.exe`), which a Linux packet filter can't do directly.

Deciding per connection is a performance choice as well as a convenience. Microsoft points out that filtering at the ALE layers has little effect on network performance because only the first packet of a connection is processed there ([Microsoft Learn, *About Windows Filtering Platform*](https://learn.microsoft.com/en-us/windows/win32/fwp/about-windows-filtering-platform)).

In this lesson's reasoning, the start of a connection is also the moment when Windows knows which program and which user are asking, something a single packet doesn't carry, and the trade-off is that such a rule sees the start of a conversation and not its content; inspecting every packet needs a filter at another layer, and costs accordingly.

<details class="deeper"><summary>Going deeper: how WFP arbitrates between several products' filters</summary>

Several products can add filters at the same layer: the Defender firewall, a VPN client, an endpoint security agent. Microsoft's *Filter Arbitration* page describes how WFP combines them. Each layer is divided into **sublayers** ordered by priority (weight), and the filters inside a sublayer are ordered by weight too.

1. Within one sublayer, matching filters are evaluated from highest weight to lowest until one returns Permit or Block (a filter can also return Continue); that is the sublayer's answer.
2. Every sublayer is evaluated, highest priority first, even after one has decided to block.
3. Across sublayers, Block overrides Permit. Whether a decision can be overridden depends on its *override right*: a plain filter's Permit is a **soft permit** (another sublayer can block it), a plain filter's Block is a **hard block** (nothing can permit it again). A **hard permit** can be overridden only by a callout's **Veto**, which also raises an audit event and a notification.
4. A **callout** is a filter that runs a driver's code instead of returning a fixed answer, which is how, for example, an intrusion detection product inspects traffic.

The practical result: allowing a port in the Defender firewall does not help if another product's sublayer blocks it. Security audit event 5152 ("The Windows Filtering Platform blocked a packet", enabled by the *Audit Filtering Platform Packet Drop* subcategory) records the run-time ID of the filter that blocked it; `netsh wfp show filters` writes `filters.xml`, where you look that ID up, and `netsh wfp show state` writes `wfpstate.xml` with the layers.

</details>

## What goes wrong and how you'd see it

The likely causes below are this lesson's own troubleshooting reasoning, built from the mechanisms above, not a Microsoft checklist.

| Symptom | Likely cause | What to check |
|---|---|---|
| One CPU core at 100% during a transfer, others idle | RSS disabled, or limited to one processor | `Get-NetAdapterRss` |
| Host loses network the moment a Hyper-V switch is created | IP configuration moved to the `vEthernet` adapter | `Get-NetIPConfiguration` on the new adapter |
| Ping works, TCP service unreachable | Windows Defender Firewall inbound rule missing (ICMP has its own rules) | `Get-NetFirewallRule`, `Test-NetConnection -Port` |
| Service reachable yesterday, blocked today, no rule changed | the interface fell back from the Domain profile to Private or Public | `Get-NetConnectionProfile` |
| Linux in WSL can't reach hosts behind the company VPN | NAT mode: Linux doesn't see VPN routes or DNS | `.wslconfig` networking mode, `dnsTunneling` |
| Packets reach the VM host but not the VM | VLAN mismatch on the VM adapter, or a port ACL | `Get-VMNetworkAdapterVlan`, `Get-VMNetworkAdapterAcl`, `pktmon` drop reasons |

```quiz
question: "Ping to a Windows server works, but its TCP service doesn't answer. What do you check?"
choices:
  - text: "The Windows Defender Firewall inbound rules, with Get-NetFirewallRule and Test-NetConnection -Port"
    correct: true
    why: "ICMP has its own rules, so ping can pass while the service port is blocked."
  - text: "Get-NetAdapterRss"
    why: "RSS doesn't block traffic."
  - text: "The VM's VLAN"
    why: "Ping already works, so the VLAN is right."
```

## Seen in a running lab

Large Send Offload is the Windows name for what Linux calls TCP Segmentation Offload, and
`hostnet-linux-stack` shows its effect (Task 2). With the offloads turned on for `client`'s `eth1`, a
capture on `client` sees the large buffers its TCP layer hands down, while a capture on r1's link
towards the server sees ordinary segments. Each list counts the TCP payload lengths during a short
upload (one upload for each capture), most frequent first:

```text
client# ethtool -k eth1 | grep -E "^(tx-checksumming|tcp-segmentation-offload|generic-segmentation-offload):"
tx-checksumming: on
tcp-segmentation-offload: on
generic-segmentation-offload: on
client# timeout 4 tcpdump -l -n -i eth1 "tcp dst port 5201 and greater 200" 2>/dev/null | grep -o "length [0-9]*" | sort | uniq -c | sort -rn | head -5
    103 length 27512
     71 length 10136
     25 length 16416
     21 length 26064
     19 length 2896
r1# timeout 4 tcpdump -l -n -i eth2 "tcp dst port 5201 and greater 200" 2>/dev/null | grep -o "length [0-9]*" | sort | uniq -c | sort -rn | head -5
   2608 length 1448
     28 length 568
     27 length 184
      2 length 752
      1 length 880
```

On `client`, tcpdump sees the buffer before it is cut up, so the "packets" carry up to 27,512 bytes of
payload, far more than a 1,500-byte link can carry. On r1's egress interface the same upload appears
as ordinary segments of at most one MSS, 1,448 bytes. The capture point on the sender sits above the
step that cuts the buffer into segments. Wireshark's documentation warns of the same effect on Linux
and Windows hosts with segmentation offload: captured packets larger than the link's MTU.

## Summary

- A packet on Windows passes Winsock, the TCP/IP driver and NDIS on its way to the card, and each layer has a Linux counterpart.
- The interrupt routine only schedules a Deferred Procedure Call, which does the receive work, much as softirq does on Linux.
- Receive Side Scaling spreads connections over cores, not packets, so one very large transfer still uses one core.
- Segment coalescing and Large Send Offload let the stack handle one large buffer instead of many segments, so a capture on the host differs from the wire.
- An external Hyper-V switch joins VMs, the host and a physical card, an internal one joins VMs and the host, and a private one joins only VMs.
- Creating an external switch moves the host's address onto a new virtual adapter, so the host briefly loses its connection.
- WSL 2 in NAT mode hides Linux behind a private address. Mirrored mode gives Linux the Windows interfaces, addresses and VPN routes.
- Windows Firewall rules depend on the active network profile, and allowing a port there doesn't help if another product's filter blocks it.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Winsock | the Windows sockets programming interface | Concepts for this lesson |
| Windows Filtering Platform (WFP) | the hook points in the TCP/IP driver where filters inspect, allow, block or modify traffic | Concepts for this lesson |
| NDIS | the framework every network driver plugs into, with a standard interface between layers | Concepts for this lesson |
| Deferred Procedure Call (DPC) | receive work that an interrupt routine schedules to run soon after at a lower priority | The path of a packet through Windows |
| Receive Side Scaling (RSS) | hashing each flow to one receive queue and core, so that flows spread over cores | Receive Side Scaling, Receive Segment Coalescing and Large Send Offload |
| Receive Segment Coalescing (RSC) | merging consecutive TCP segments of one flow before the stack sees them | Receive Side Scaling, Receive Segment Coalescing and Large Send Offload |
| Hyper-V virtual switch | a Layer 2 switch in software that connects VMs, the host and physical cards | The Hyper-V virtual switch |
| Virtual Machine Queue (VMQ) | a separate hardware receive queue per VM, chosen by destination MAC address | The Hyper-V virtual switch |
| Switch Embedded Teaming (SET) | teaming of physical cards inside the Hyper-V switch, with no setup on the physical switch | The Hyper-V virtual switch |
| Mirrored mode | the WSL 2 mode that copies the Windows interfaces into Linux instead of using NAT | Windows Subsystem for Linux networking |
| Network profile | Domain, Private or Public: the category that decides which firewall rules apply | Windows Defender Firewall on the Windows Filtering Platform |
| Application Layer Enforcement (ALE) | the WFP layers that filter per connection and can match the program and the user | Windows Defender Firewall on the Windows Filtering Platform |

## Check your understanding

1. You see a reply in a capture with TTL 125. What operating system most likely sent it, and how many routers did it cross?

   <details class="deeper"><summary>Answer</summary>

   Probably Windows, whose default initial TTL is 128. 128 − 125 = 3 routers. (A Linux or macOS host would start at 64.)

   </details>

2. Which Windows mechanism plays the role of Linux's softirq and NAPI poll, and why does the interrupt handler defer its work?

   <details class="deeper"><summary>Answer</summary>

   The Deferred Procedure Call (DPC), and on newer systems NDIS poll mode. The interrupt service routine runs at high priority with other interrupts blocked, so it does the minimum and leaves descriptor processing to the DPC, which runs at lower priority on the same core.

   </details>

3. You want the Windows equivalent of `ss -tanp | grep :443`. Write the PowerShell pipeline.

   <details class="deeper"><summary>Answer</summary>

   `Get-NetTCPConnection | Where-Object { $_.LocalPort -eq 443 -or $_.RemotePort -eq 443 }`, and add `OwningProcess` (a process ID) to the output; `Get-Process -Id <pid>` gives the name. `netstat -ano | findstr :443` also works.

   </details>

4. A VM must be reachable by other machines on the office Local Area Network (LAN) with its own address. Which Hyper-V switch type do you use, and what Linux construction is it equivalent to?

   <details class="deeper"><summary>Answer</summary>

   An external switch, bound to a physical NIC. It is equivalent to a Linux bridge with the physical NIC as a bridge port and the host's address moved onto the bridge.

   </details>

5. A developer's Linux web server in WSL 2 (NAT mode) works with `curl localhost:8080` in Windows, but a colleague's laptop can't reach it. Why, and what are two fixes?

   <details class="deeper"><summary>Answer</summary>

   In NAT mode, the Linux address is on a private internal switch that the LAN can't reach; `localhost` forwarding only serves the same PC. Fixes: switch to mirrored mode (and allow the port in the Hyper-V firewall), or add a port proxy on Windows (`netsh interface portproxy add v4tov4`) plus a firewall rule.

   </details>

## Where you'll see this

- `hostnet-linux-stack`: the Linux transmit and receive path, RSS, GRO, TSO and drop counters this reading maps onto Windows.
- `hostnet-linux-namespaces`: bridges and namespaces, the Linux equivalents of the Hyper-V switch and network compartments.
- `platform-docker`: the bridge-plus-NAT design that WSL 2 NAT mode copies.
- `platform-reading-vmware`: another hypervisor switch, with port groups instead of per-VM VLAN settings.
- `services-reading-netfilter-conntrack`: Netfilter, the Linux counterpart of WFP.

## Reference

- StatCounter Global Stats, Desktop Operating System Market Share Worldwide, December 2026 (Windows 75.77%) (Introduction): https://gs.statcounter.com/os-market-share/desktop/worldwide
- Greg Kroah-Hartman, [*The Linux Kernel Driver Interface*](https://docs.kernel.org/process/stable-api-nonsense.html), Linux kernel documentation: why Linux has no stable in-kernel interface
- [Wireshark wiki: Offloading](https://wiki.wireshark.org/CaptureSetup/Offloading): segmentation offload shows up in captures as packets larger than the MTU, on Linux and Windows (Seen in a running lab)
- [Microsoft Learn: NDIS driver types and architecture](https://learn.microsoft.com/en-us/windows-hardware/drivers/network/): miniport, protocol and filter drivers; `NET_BUFFER_LIST`; DPCs and NDIS poll mode
- Microsoft Learn, *Windows Filtering Platform*: layers, filters and callouts; the firewall built on WFP
- Microsoft Learn, *Introduction to Receive Side Scaling* and *Receive Segment Coalescing*: Toeplitz hash, indirection table, RSC
- Microsoft Learn, *NetTCPIP*, *NetAdapter* and *NetSecurity* PowerShell module references: every cmdlet in the comparison table
- Microsoft Learn, *Packet Monitor (Pktmon)*: capture points, drop reporting, `etl2pcap`
- Microsoft Learn, *Hyper-V virtual switch overview*, *Switch Embedded Teaming*, *Virtual Machine Queue*: switch types, extensions, SET, VMQ
- Microsoft Learn, *Accessing network applications with WSL* and *Advanced settings configuration in WSL*: NAT and mirrored modes, `.wslconfig`, `dnsTunneling`
- Microsoft Networking Blog, [*Windows Transport converges on two Congestion Providers: Cubic and LEDBAT*](https://techcommunity.microsoft.com/t5/Networking-Blog/Windows-Transport-converges-on-two-Congestion-Providers-Cubic/ba-p/339819), 2018: CUBIC by default on current Windows 10 clients and Windows Server 2019, not Server 2016 (the exact release that made it the default is not stated, so the text does not name one)
- Microsoft, [*Windows Server 2008 core networking deck*](https://download.microsoft.com/download/9/a/1/9a1bd19d-f612-4444-8c25-0fa3978dda2a/may08/mo080528_ws08core.pdf), 2008: Next Generation TCP/IP stack as tcpip.sys with the AFD driver above it
- Microsoft Learn, [*Windows Filtering Platform*](https://learn.microsoft.com/en-us/windows/win32/fwp/windows-filtering-platform-start-page): Windows Firewall implemented with WFP; products built on it
- Microsoft Learn, [*RSS Hashing Functions*](https://learn.microsoft.com/en-us/windows-hardware/drivers/network/rss-hashing-functions): Toeplitz as the hashing function
- Microsoft Learn, [*TCP/IP and NBT configuration parameters*](https://learn.microsoft.com/en-us/troubleshoot/windows-client/networking/tcpip-and-nbt-configuration-parameters) (DefaultTTL 128 for Windows XP), [*Default dynamic port range*](https://learn.microsoft.com/en-us/troubleshoot/windows-server/networking/default-dynamic-port-range-tcpip-chang) (49152 to 65535), [RFC 6335 §6](https://www.rfc-editor.org/rfc/rfc6335.html#section-6), Linux [ip-sysctl](https://docs.kernel.org/networking/ip-sysctl.html) (TTL 64, ports 32768 to 60999) and Apple XNU [ip.h](https://github.com/apple-oss-distributions/xnu/blob/main/bsd/netinet/ip.h) (IPDEFTTL 64)
- Microsoft Learn, [*Host network requirements for Azure Local*](https://learn.microsoft.com/en-us/azure/azure-local/concepts/host-network-requirements) (SET: up to eight adapters, switch-independent, identical adapters), [*Features removed or no longer developed in Windows Server*](https://learn.microsoft.com/en-us/windows-server/get-started/removed-deprecated-features-windows-server) (Hyper-V switch and LBFO) and [*Create a virtual switch for Hyper-V*](https://learn.microsoft.com/en-us/windows-server/virtualization/hyper-v/get-started/create-a-virtual-switch-for-hyper-v-virtual-machines) (switch types)
- Microsoft Learn, [*Accessing network applications with WSL*](https://learn.microsoft.com/en-us/windows/wsl/networking) and [*Advanced settings configuration in WSL*](https://learn.microsoft.com/en-us/windows/wsl/wsl-config): NAT default, mirrored mode on Windows 11 22H2 and later, DNS tunneling
- [Npcap](https://npcap.com/): uses the NDIS Light-Weight Filter API
- [Microsoft Learn, *Filter Arbitration*](https://learn.microsoft.com/en-us/windows/win32/fwp/filter-arbitration): sublayers and weights, soft and hard permits and blocks, Veto
- [Microsoft Learn, *Application Layer Enforcement (ALE)*](https://learn.microsoft.com/en-us/windows/win32/fwp/application-layer-enforcement--ale-): stateful, per-connection classification; application and user identity
- [Microsoft Learn, *Windows Firewall*](https://learn.microsoft.com/en-us/windows/security/operating-system-security/network-security/windows-firewall/): default behavior, Domain, Private and Public profiles, Network Location Awareness, `Get-NetConnectionProfile`
- [Microsoft Learn, *5152(F) The Windows Filtering Platform blocked a packet*](https://learn.microsoft.com/en-us/previous-versions/windows/it-pro/windows-10/security/threat-protection/auditing/event-5152): audit subcategory, filter run-time ID, `netsh wfp show filters` and `show state`
- [Microsoft Learn, *RSS Hashing Types*](https://learn.microsoft.com/en-us/windows-hardware/drivers/network/rss-hashing-types) and [*RSS Configuration*](https://learn.microsoft.com/en-us/windows-hardware/drivers/network/rss-configuration): hash types and fallbacks, 40-byte key, indirection table size and rebalancing
- [Microsoft Learn, *Set-NetTCPSetting*](https://learn.microsoft.com/en-us/powershell/module/nettcpip/set-nettcpsetting): TCP settings, parameters, transport filters, read-only parameters on Windows 10
- [Microsoft Learn, *Get-NetNeighbor*](https://learn.microsoft.com/en-us/powershell/module/nettcpip/get-netneighbor): neighbor cache states; IPv4 cache as the ARP cache
- [Microsoft Learn, *Set-VMNetworkAdapter*](https://learn.microsoft.com/en-us/powershell/module/hyper-v/set-vmnetworkadapter): `MacAddressSpoofing`, `DhcpGuard`, `RouterGuard`
- [RFC 4861](https://www.rfc-editor.org/rfc/rfc4861.html) §6.3.2, §6.3.4, §7.3.2, §7.3.3 and §10: what each state does next, reachable-time randomization (0.5 to 1.5 times the base), neighbor cache states, `REACHABLE_TIME` 30,000 ms
- Microsoft Learn, [*Overview of NDIS Driver Types*](https://learn.microsoft.com/en-us/windows-hardware/drivers/network/ndis-drivers) and [*NDIS Driver Stack*](https://learn.microsoft.com/en-us/windows-hardware/drivers/network/ndis-driver-stack): the four driver types, hardware abstracted from protocols, where an intermediate driver sits
- Martin Hall, [*A Guide to Windows Sockets*](https://ftp.acc.umu.se/mirror/archive/ftp.sunet.se/pub/pc/windows/winsock-indstate/faq+txt/WsGuide.txt), June 1993: the 1991 proposal, the Seattle meeting, the Berkeley model
- Microsoft Learn, [*About Windows Filtering Platform*](https://learn.microsoft.com/en-us/windows/win32/fwp/about-windows-filtering-platform): what it replaced, arbitration, ALE processing only a connection's first packet
- Microsoft Learn, [*NDIS Poll Mode*](https://learn.microsoft.com/en-us/windows-hardware/drivers/network/ndis-poll-mode): problems with the DPC model, work limits, NDIS 6.85
- [RFC 9438](https://www.rfc-editor.org/rfc/rfc9438.html#section-1), *CUBIC for Fast and Long-Distance Networks*, 2023: Reno's low utilization, the default in the Linux, Windows and Apple stacks
- Microsoft Learn, [*Introduction to Receive Side Scaling*](https://learn.microsoft.com/en-us/windows-hardware/drivers/network/introduction-to-receive-side-scaling) and [*Overview of Receive Segment Coalescing*](https://learn.microsoft.com/en-us/windows-hardware/drivers/network/overview-of-receive-segment-coalescing): locks, caches, order and the secure hash; one header per merged run
- Computerworld, [*It's official: Microsoft Hyper-V now available*](https://www.computerworld.com/article/1320089/it-s-official-microsoft-hyper-v-now-available.html), June 27, 2008: Hyper-V's release
- Microsoft Learn, [*Hyper-V Architecture*](https://learn.microsoft.com/en-us/windows-server/virtualization/hyper-v/architecture), [*Hyper-V Virtual Switch*](https://learn.microsoft.com/en-us/windows-server/virtualization/hyper-v/virtual-switch) and [*Introduction to NDIS Virtual Machine Queue*](https://learn.microsoft.com/en-us/windows-hardware/drivers/network/introduction-to-ndis-virtual-machine-queue--vmq-): partitions and the VMBus, DHCP guard, sorting and direct writes into VM memory
- Dan Cuomo, [*Teaming in Azure Stack HCI*](https://techcommunity.microsoft.com/blog/networkingblog/teaming-in-azure-stack-hci/1070642), Microsoft Networking Blog, 2020 (HCI is hyperconverged infrastructure): why SET replaced the older teaming, identical cards
- Microsoft, [*Windows Subsystem for Linux Overview*](https://learn.microsoft.com/en-us/archive/blogs/wsl/windows-subsystem-for-linux-overview), 2016: how WSL 1 translated system calls
- Craig Loewen, [*Announcing WSL 2*](https://devblogs.microsoft.com/commandline/announcing-wsl-2/), May 2019, and [*Windows Subsystem for Linux September 2023 update*](https://devblogs.microsoft.com/commandline/windows-subsystem-for-linux-september-2023-update/), Windows Command Line blog: reasons for WSL 2, mirrored mode and DNS tunneling
