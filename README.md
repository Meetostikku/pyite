# PYITE

**Protocols You Investigate Through Emulation.** Hands-on network protocol labs that run on your own
computer. Each lab builds a small network of real router software, shows the protocol on the wire,
and checks your work against the network itself.

![A lab in the PYITE web UI: the workbook on the left, the live topology top right, and the lab's tests below](docs/img/ui-lab-mpls.png)

> **Status: v0.1.0, public beta.** PYITE works end to end: install it, pick a lab, run real routers,
> watch the packets and check your work. The labs, the workbooks and the user interface (UI) still
> change often, and some pieces are still to come (see [What's in 0.1.0](#whats-in-010)). Feedback is
> welcome: report problems and ideas in the
> [GitHub issues](https://github.com/Meetostikku/pyite/issues).

## Why PYITE

- **Protocols, not vendors.** You configure a few routers, watch the packets that make a protocol work
  (or fail), and see why. What you learn is the protocol, so it carries over to any vendor's gear.
- **Real router software, on your machine.** The routers are [Nokia SR Linux](https://learn.srlinux.dev/)
  and [FRRouting (FRR)](https://frrouting.org/), running in containers under
  [containerlab](https://containerlab.dev/), inside a Linux virtual machine (VM) of their own. Nothing in
  a lab touches your computer's own network, and you never turn off a security feature to run it.
- **Workbooks that teach in depth.** Each lab explains the idea in plain English before it asks you to
  do anything, then has you predict, do and observe. Facts about how a protocol works are grounded in a
  source (the Request for Comments (RFC) section or the vendor documentation), and workbooks list their
  sources under **Reference**.
- **Live and simulated views.** Animated cards replay a protocol step by step (simulated), or play the
  real packets captured in your lab (live). A separate viewer follows a packet hop by hop and shows,
  at each router, the headers and the lookup that chose the path.
- **Checks against the real network.** **Checks** grade what the routers actually do (a neighbor that
  came up, a route in the table, a ping that gets through), not what you typed.

## Contents

- [The course](#the-course)
- [What you can do in the UI](#what-you-can-do-in-the-ui)
- [Requirements](#requirements)
- [Install](#install)
- [Command line](#command-line)
- [What's in 0.1.0](#whats-in-010)
- [Roadmap](#roadmap)
- [Writing labs](#writing-labs)
- [Repository layout](#repository-layout)
- [Project docs](#project-docs)
- [Reporting problems and contributing](#reporting-problems-and-contributing)
- [Acknowledgements and third-party software](#acknowledgements-and-third-party-software)
- [Licences](#licences)

## The course

The course has 23 modules, from plain-English start-here lessons to big labs with 70 to 80 routers.
Modules mix three kinds of item:

- **Reading lessons:** a concept in plain English, with diagrams and figures. Nothing to start; a
  **Mark as read** button and **Next ▶** move you on.
- **Hands-on labs:** a network you start, a workbook to follow, and checks.
- **FRR versions:** the same lab built from FRR routers only (more on these [below](#two-ways-to-run-it-mixed-or-frr-only)).

In the table, *Reading* counts reading lessons, *Labs* counts hands-on labs, and *FRR versions* counts
the all-FRR copies of the module's SR Linux labs. The counts come from the `lab.yaml` files under
`labs/` in this release.

### Foundations

| Module | Reading | Labs | FRR versions | What it covers |
|---|---|---|---|---|
| 00 Before the first lab | 4 | 0 | 0 | What a network is, layers, bits, binary and hex, subnetting by hand |
| 01 How networks move data | 4 | 14 | 6 | Linux for network labs, encapsulation and MTU (maximum transmission unit), IPv4 and ARP, ping and traceroute, DHCP and DNS |
| 02 Ethernet switching | 5 | 19 | 7 | MAC learning, VLANs and trunks, inter-VLAN routing, spanning tree, link aggregation and LLDP, layer 2 security |
| 03 Routing fundamentals | 5 | 11 | 8 | Forwarding and static routes, BFD, IPv6 and neighbor discovery, VRRP, redistribution, VRF-lite, tunnels, policy-based routing |
| 04 IP services and security | 4 | 6 | 4 | NAT, access control lists, secure device access, NTP and PTP, syslog and SNMP |
| 05 TCP in depth | 3 | 23 | 0 | Connections, retransmission, flow control, congestion control (Reno, CUBIC, BBR), bufferbloat and ECN, latency, loss and jitter |

### Routing protocols and traffic

| Module | Reading | Labs | FRR versions | What it covers |
|---|---|---|---|---|
| 06 OSPF in depth | 6 | 21 | 21 | Open Shortest Path First: adjacencies, LSAs and SPF, areas, stub areas and NSSA, OSPFv3, convergence |
| 07 IS-IS in depth | 6 | 20 | 20 | Intermediate System to Intermediate System: adjacencies, the DIS, levels and leaking, multi-topology IPv6, convergence |
| 08 BGP | 5 | 23 | 20 | Border Gateway Protocol: sessions, iBGP and route reflection, best-path selection, policy and communities, MP-BGP |
| 09 BGP security and the Internet edge | 4 | 12 | 5 | RPKI, route leaks, session hardening, BMP, multihoming, IXP route servers, BCP 38 and uRPF, blackholing, ASPA |
| 10 IP multicast | 4 | 5 | 0 | IGMP and MLD, PIM sparse mode, source-specific multicast, anycast RP and MSDP |
| 11 Quality of service | 3 | 4 | 0 | DiffServ marking, policing and shaping, queuing, scheduling and active queue management |

### Service provider, data center and platform

| Module | Reading | Labs | FRR versions | What it covers |
|---|---|---|---|---|
| 12 MPLS and L3VPN | 9 | 27 | 0 | Multiprotocol Label Switching with LDP, L3VPN, VPN topologies, inter-AS options, remote LFA |
| 13 Segment routing (MPLS) | 4 | 13 | 0 | SIDs and IS-IS extensions, TI-LFA fast reroute, SR traffic engineering, Flexible Algorithm |
| 14 SRv6 | 4 | 13 | 0 | Segment routing over IPv6: locators and SIDs, steering from hosts, L3VPN over SRv6, micro-SIDs |
| 15 Data center fabrics | 5 | 20 | 20 | Leaf-spine with an eBGP underlay, EVPN-VXLAN, symmetric IRB, multihoming, border leaves |
| 16 AI/ML cluster networking | 4 | 5 | 0 | Collectives and rail-optimized fabrics, ECMP and elephant flows, ECN for congestion signalling |
| 17 Model-driven operations and telemetry | 4 | 16 | 4 | YANG, gNMI get and set, streaming telemetry, configuration as code, Ansible and OpenTofu, Prometheus and Grafana |
| 20 OS and platform networking | 5 | 18 | 0 | Linux namespaces, veth and bridges, Docker and Kubernetes networking, a cloud VPC built by hand, connecting VPCs; readings on Windows, macOS, VMware, OpenShift and the public clouds |
| 21 WAN and VPNs | 3 | 12 | 0 | IPsec with IKEv2, WireGuard, DMVPN-style hub and spoke with NHRP, SD-WAN built by hand |

### Capstones

| Module | Reading | Labs | FRR versions | What it covers |
|---|---|---|---|---|
| 18 Troubleshooting methodology | 4 | 4 | 0 | A method, evidence and captures, MTU black holes, ECMP and asymmetric paths, a multi-protocol incident |
| 19 Big labs: the life of a packet | 0 | 3 | 0 | The Internet from CDN to you (70 FRR routers), an AI data center (80), three data centers across the Internet (78) |

### Cybersecurity

| Module | Reading | Labs | FRR versions | What it covers |
|---|---|---|---|---|
| 22 Network security | 2 | 15 | 0 | Firewalls with nftables, segmentation, 802.1X and MACsec, an intrusion detection system and central logging |

**In all: 97 reading lessons, 304 hands-on labs and 115 FRR versions**, plus one demo lab
(`demo-triangle`, in *Demos and your own labs*). The Cybersecurity group's attacks run inside your lab
only. Acronyms in the table are explained in the workbooks, where each one is spelled out at first
use and has a hover card.

### Series

Many topics come as a **series**: several short labs that share one network, each starting where the
last one ended. **Next lab ▶** moves the running network on to the next lab without a redeploy. There
are 83 series in this release. On the home page a series is one row with a dot per lab.

### Two ways to run it: Mixed or FRR only

Most SR Linux labs pair one or two SR Linux routers with FRR, so you see two implementations agree. 115 of the
116 labs that need SR Linux have an **FRR version**: the same lab, built from FRR routers only. FRR is
fully open source and much lighter on memory, so the course also works on a smaller machine.
**Aa ▸ Lab versions** picks **Mixed** (SR Linux and FRR) or **FRR only**; in FRR only, the FRR
versions replace their SR Linux originals in the lists. You can also leave SR Linux out of the
install altogether ([FRR only, sizes and updates](#frr-only-sizes-and-updates)).

### Troubleshooting labs

32 labs are troubleshooting labs: most modules end with one, and module 18 is built around them. They
start broken. The workbook gives you tickets, written as a user would report them ("my new laptop
says it has no network"), and never gives the fault away: not in the workbook, a hint, a check name
or a file you can see from the UI. You find the fault with the routers' own commands and captures,
fix it, and **Checks** confirms the fix. In this release the faults are the same each time you run a
lab (see [What's in 0.1.0](#whats-in-010)).

### Big labs

The three big labs in module 19 are showcases of real traffic at scale, all on FRR and Linux hosts.
In this release they are **informational**: they start healthy, and you watch and explore the flows
in the viewer. Some flows have **Try a fault** buttons, which pull a cable or power off or hang a
router so you can watch the traffic reroute; **Restore all** puts things back. Their challenges come in a later release
([docs/BIG_LABS.md](docs/BIG_LABS.md)).

## What you can do in the UI

![The home page: the course module by module, with progress, series rows and reading lessons](docs/img/ui-home.png)

### Pick a lab and track progress

- **☰ Labs** opens the course, module by module, with a filter and your progress on each lab. The home
  page (click **PYITE**) shows **Continue where you left off** and each module's progress.
- **Who's learning** (top right) keeps each learner's progress apart: add yourself first. Profiles are
  names only, with no passwords, stored in `.run/progress/` in the PYITE folder.
- A lab counts as done when all its tasks' checks have passed once; **Mark lab as done** in the
  Checks panel does it by hand.
- **Check-ins:** for modules that have one, **Know this already? Check-in** on the home page asks a
  few questions. Pass, and the module is marked skipped (with an undo). Eleven modules have a
  check-in in this release (`labs/_checkins/`).

### Run the network

- **Start** deploys the lab's routers in the VM; **Stop** takes them down. **Reset** redeploys the lab
  and puts it back where it began.
- **Start solved** deploys the lab with its reference solution applied, and **Apply solution** applies
  it to a running lab: both show you the finished network when you're stuck.
- Labs above size S show their size (see [Requirements](#requirements)). A lab bigger than your VM
  asks first, and **Start anyway** still tries.
- The **resource meter** in the header shows the VM's processor (CPU) and memory
  use; click it for details per lab.

### Work through the workbook

- **Concepts first.** Labs open with *Concepts for this lab*, which teaches what the tasks use. Then
  each part goes: why, how, a **Predict** question, your task, what to observe, and what happened.
- **Command blocks** name the router they belong to and have a **⇥ paste** button that types the
  command into that router's terminal; you press Enter. Expected output sits under the command,
  so you can compare.
- **Vendor tabs.** Many command blocks have tabs with the same step on other vendors' gear (IOS-XE,
  IOS-XR, Junos, SR OS, EOS), marked "not run in this lab", with a link to that vendor's docs.
- **Show cards** animate the protocol on the topology: **▶ Simulate** plays a scripted, step-by-step
  animation (labelled as simulated), and **▶ Live** animates real packets captured on a link of your
  lab. **⛶ Open large** opens a card in its own window.
- **Figures** draw packet headers and encapsulation stacks bit by bit, and diagrams show topologies
  and message exchanges.
- **Check your understanding** cards close a part with a multiple-choice question. Every choice
  explains why it's right or wrong. There's no score; they're for you.
- **Glossary hovers:** underlined terms show a plain-English card (635 terms in
  `labctl/ui/glossary.yaml`).
- **Going deeper** folds hold detail you can skip, and **Reference** lists the RFCs and vendor
  documents the lab relies on. Many labs also end with a **Security lens**: what an attacker could
  do with what you just built, and how you'd stop it.

### See the network

- **Topology:** the routers and links, with live traffic on each link. **Layers ▾** chooses what the
  links show (traffic flows, link load, VLANs) and adds live peering state (OSPF, OSPFv3, BGP, IS-IS,
  LDP, MSDP, PIM, BFD, LACP), redundancy and timing (VRRP, PTP, NTP), interface names and a legend.
  Click a node for its page and command line; right-click a node or link for more, such as
  **Take link down (pull the cable)**.
- **Terminals:** one per router, on its own command-line interface (CLI: SR Linux's `sr_cli` or FRR's
  `vtysh`) or a Linux shell. FRR routers also carry the management-plane tools the IP services labs configure: SSH with PAM and
  RADIUS, SNMP and NTP.
- **Flows:** the packets that crossed the network, decoded. **● Live** shows them as they happen;
  **◷ History** replays what was recorded, and **⤓ pcap** downloads it for Wireshark.
- **Captures:** capture on any link with a filter or a preset (BGP, BFD, IS-IS, OSPF, LLDP, MPLS,
  SRv6, VXLAN, RPKI-RTR, BMP, ICMP, Everything), save a **.pcap**, or open the capture live in
  Wireshark through [Edgeshark](https://edgeshark.siemens.io/) (Wireshark needs the Edgeshark
  plugin).
- **Tests:** ready-made pings and traceroutes for the lab, plus your own. In the security labs some
  tests are attacks, with a **Run attack** button.
- **Web pages:** labs that run a web service on a node (a Grafana dashboard, for example) give it a
  button that opens it in a new tab.

**Layout ▾** switches between *Learn* (workbook, topology, tools), *Troubleshoot* (topology and flows
first) and *Focus* (topology and one terminal), and saves your own layouts. **Panels ▾** opens any
panel; you can drag panels anywhere or pop them out. **Aa** sets the theme, the text size and the lab
versions.

### The viewer

![The viewer: a flow walked hop by hop, with the packet's headers, the router's lookups and what happened at this hop](docs/img/ui-viewer.png)

**⛶ Open the viewer** opens a lab in its own window. It shows the whole map and follows one flow at a
time, hop by hop:

- **Flows** picks a flow: the lab's own, or one the capture sees right now (**Seen right now**).
  **● Live** captures that flow's real packets and walks them; the arrow buttons step back and forth.
- At each hop, three panels under the map: the packet as it arrived and as it left (its headers,
  layer by layer), the lookups on that router (tabs by layer, run live on the router), and **What
  happened here**, step by step, in terms of source and destination address and ingress and egress
  interface.
- **Start-up** is a checklist while the network converges; **History** replays recorded traffic.
- **Real path** shows the links where the capture saw the flow's real packets.

**Experiments.** Six labs add an **Experiments** view next to **Packet walk**: a strip of levers (for
example BFD and timer settings, SPF waits, a policer and shaper, a queue, or a link's delay,
jitter, loss and rate),
then **Apply**, **Reset** and **▶ Run**. A run breaks a link or sends the lab's traffic and measures
what happened. **Pin this run** keeps a run to compare the next one with. In the TCP lab, each
connection is also drawn as a **Ladder** of segments, with its **Results**. The six are OSPF with BFD
and SPF throttling, IS-IS with BFD, QoS policing and shaping, QoS queuing, and TCP under network
conditions.

**TCP, segment by segment.** In `tcp-network-conditions`, set the WAN link's delay, jitter, loss and
rate, press **▶ Run**, and the viewer draws the upload's connection as a **Ladder**: every segment
between client and server, with its flags, sequence and acknowledgment numbers, window, and each
side's TCP state. Click a segment to see its fields and what it does. Badges above the ladder count
the connection's retransmissions and duplicate acknowledgments.

![The TCP ladder: an 8-second upload over a 20 ms, 10 Mbit/s WAN, every segment between client and server, with the SYN's fields and what it does on the right](docs/img/ui-tcp-ladder.png)

**Results** turns the same connection into numbers and charts: data delivered, round trip, jitter and
segments sent again, then data delivered per second, round trip over time, and data in flight against
the receiver's window, with each retransmission and duplicate acknowledgment marked on the time axis.
**Pin this run**, change a lever and run again to compare the two.

![TCP Results for the same upload: 9.1 Mbit/s delivered, round trip climbing from 40 ms to 263 ms as the queue fills, and two rounds of drops in the full queue, where data in flight falls back](docs/img/ui-tcp-results.png)

### Play lab

**▶ Play lab** walks through a lab on its own as a demo: it reads each step aloud with your browser's
built-in voice (captions stay on screen if you mute it), highlights the nodes in play, applies each
task's solution, runs the checks and plays the show cards. It ends with "Reset and try it yourself".

### Build and share labs

- **+ New lab** (in **☰ Labs**) opens the **lab builder**: draw routers and links on a canvas, or edit
  the `lab.yaml` beside it; both stay in sync. A starter fills in addresses and configs (Blank,
  Addressed, IS-IS underlay or eBGP per node). **Save & Start** saves the lab in your own pack
  (`packs/my/`) and opens it like any other.
- **Panels ▾ ▸ Export this lab** (or **Export this series**) saves a lab as one `.pyite.tgz` file.
- **☰ Labs ▸ Import labs** adds a shared file, or its web address. You see the labs, any problems
  `labctl validate` finds and what they ask for before anything is installed. A lab runs its own
  scripts on its nodes, so import labs only from people you trust ([packs/README.md](packs/README.md)).

## Requirements

| | |
|---|---|
| **OS** | macOS; Windows 11 (Home or Pro); or Linux on x86_64 or arm64 |
| **Memory** | 11 GB or more for the smallest VM (size S, 8 GB); 24 GB or more for the default size M (16 GB) |
| **Disk** | room for the VM's 60 GB virtual disk |
| **Virtualization** | turned on in the BIOS/UEFI (it usually is). On Linux, KVM; on Windows, the *Virtual Machine Platform* feature |
| **Network** | an Internet connection for the install, which downloads a few GB |

PYITE runs in its own Linux VM on every system (Ubuntu 24.04), so nothing in the labs touches your
computer's own network or kernel.

The VM comes in sizes ([docs/MACHINE_SIZES.md](docs/MACHINE_SIZES.md)):

| Size | VM memory | VM CPUs |
|---|---|---|
| S | 8 GB | 4 |
| M | 16 GB | 8 |
| L | 24 GB | 12 |
| XL | 48 GB | 24 |
| XXL | 64 GB | 32 |

The installer picks M, or S on a computer with less than 24 GB, and says if yours could take more. It
refuses a size that would leave your computer less than a quarter of its memory, and never gives the
VM more than three quarters of your CPUs.

Each lab shows its size, worked out from its nodes. An SR Linux router needs far more memory than an
FRR router: the size planner counts about 2.5 GB for each SR Linux node and under 200 MB for each FRR
router. In this release:

- **Mixed:** 241 labs fit size S, 63 need M (the three big labs among them), and one
  (`dc-troubleshooting`) needs L.
- **FRR only:** every lab fits size S except the three big labs, which need M.

## Install

Each guide ends with the PYITE web UI open in your browser. The first install downloads a few GB and
takes 10–20 minutes.

### macOS

1. Install [Homebrew](https://brew.sh/) if you don't have it, then [Lima](https://lima-vm.io/), which
   runs the VM with Apple's Virtualization framework:
   ```bash
   brew install lima
   ```
2. Get PYITE and create the VM:
   ```bash
   git clone https://github.com/Meetostikku/pyite.git ~/pyite
   cd ~/pyite
   ./vm/up.sh
   ```
3. Open <http://localhost:8080>. The web UI runs as a service in the VM (`pyite-ui`) and starts
   whenever the VM does (`limactl start pyite` after a restart of your computer).

### Linux

Tested in an arm64 Ubuntu VM; tell us how it goes on your machine.

1. Get PYITE and create the VM. `vm/up.sh` checks that hardware virtualization (KVM) is on and that
   your user can use it, and says how to fix it if not. On Ubuntu and Debian it installs what it needs
   (QEMU, its UEFI firmware, and Lima) with `sudo`; on other distributions it lists the packages to
   install first (Fedora, Arch and openSUSE names included).
   ```bash
   git clone https://github.com/Meetostikku/pyite.git ~/pyite
   cd ~/pyite
   ./vm/up.sh
   ```
2. Open <http://localhost:8080>. The web UI runs as a service in the VM (`pyite-ui`) and starts
   whenever the VM does (`limactl start pyite` after a restart of your computer).

### Windows 11

PYITE runs in an Ubuntu VM made by [Multipass](https://canonical.com/multipass), on Windows' own
hypervisor. It works on Windows 11 Home and Pro, and needs one Windows feature turned on (no security
setting changes).

1. Install [Multipass](https://canonical.com/multipass/install) for Windows.
2. In **PowerShell as Administrator**, download the installer and run it:
   ```powershell
   Invoke-WebRequest https://raw.githubusercontent.com/Meetostikku/pyite/main/vm/up.ps1 -OutFile up.ps1
   ```
   ```powershell
   powershell -ExecutionPolicy Bypass -File .\up.ps1
   ```
   It checks Windows, turns on *Virtual Machine Platform* if it is off (then asks you to restart Windows
   and run it again), points Multipass at Windows' own hypervisor, creates the VM (size M, or S on a
   computer with less than 24 GB), installs PYITE in it from GitHub, and starts the web UI as a
   service. Options: `-Size S|M|L|XL|XXL`, `-NoSrLinux` (FRR only), `-Name` (another VM), `-Source`
   (install from a git bundle or another git URL).
3. Open <http://pyite.mshome.net:8080> in your Windows browser. The name always points at the VM, even
   when its address changes. The VM's network is private to your computer: nothing else on your network
   can reach the UI.

Run the installer again the same way any time to update PYITE. `multipass stop pyite` frees the VM's memory;
`multipass start pyite` brings it, and the UI, back.

#### By hand

If the installer doesn't work for you, these steps do the same in about 15 minutes.

1. In **PowerShell as Administrator**, turn on *Virtual Machine Platform*, then restart Windows:
   ```powershell
   Enable-WindowsOptionalFeature -Online -FeatureName VirtualMachinePlatform -All
   ```
2. Install [Multipass](https://canonical.com/multipass/install) for Windows, then tell it to use
   Windows' hypervisor (HCS) and create the VM:
   ```powershell
   multipass set local.driver=hcs
   ```
   ```powershell
   multipass launch 24.04 --name pyite --cpus 8 --memory 16G --disk 60G
   ```
3. Open a shell in the VM:
   ```powershell
   multipass shell pyite
   ```
   and install PYITE inside it:
   ```bash
   sudo timedatectl set-ntp true
   sudo git clone https://github.com/Meetostikku/pyite.git /pyite
   sudo bash /pyite/scripts/install.sh
   ```
4. The installer starts the web UI as a service (`pyite-ui`) that listens only inside the VM. Let
   Windows reach it (still in the VM's shell):
   ```bash
   sudo mkdir -p /etc/systemd/system/pyite-ui.service.d
   printf '[Service]\nEnvironment=PYITE_UI_HOSTS=pyite.mshome.net:8080\nExecStart=\nExecStart=/usr/local/bin/labctl ui --host 0.0.0.0\n' | sudo tee /etc/systemd/system/pyite-ui.service.d/windows.conf
   sudo systemctl daemon-reload && sudo systemctl restart pyite-ui
   ```
   Then open <http://pyite.mshome.net:8080> in your Windows browser. The UI starts with the VM from now on.

Later, `multipass start pyite` and `multipass shell pyite` get you back in; `multipass stop pyite` frees
its memory.

### FRR only, sizes and updates

SR Linux is downloaded from Nokia's public registry under Nokia's terms for learning use; see
[docs/THIRD_PARTY.md](docs/THIRD_PARTY.md). To leave it out and run FRR only (fully open source, no
SR Linux download; labs are listed in their FRR versions, and the one lab without an FRR version is
hidden):

- macOS and Linux: create the VM with `PYITE_NO_SRLINUX=1 ./vm/up.sh`.
- Windows: `powershell -ExecutionPolicy Bypass -File .\up.ps1 -NoSrLinux`.
- An existing install: `sudo bash /pyite/scripts/install.sh --no-srlinux` inside the VM
  (`--with-srlinux` puts it back).

The choice is kept in `/etc/pyite/settings.yaml` in the VM, so a plain re-run doesn't change it.

On macOS and Linux, `vm/up.sh` mounts the PYITE folder at `/pyite` in the VM (read-only, except `labs/`,
`packs/`, `reviews/` and `.run/`) and runs [scripts/install.sh](scripts/install.sh): Docker,
containerlab, tshark, Edgeshark, the PYITE images and the router images. Pick a size with
`./vm/up.sh --size L` (or `PYITE_SIZE=L`). Running it again with another size resizes the VM (it
restarts; labs and progress are kept). On Windows, pass `-Size` when you create the VM; to resize one,
`up.ps1 -Size` prints the `multipass` commands to run. By hand, pick the size with `--cpus` and
`--memory` when you create the VM (S: 4 and 8G, M: 8 and 16G, L: 12 and 24G).

To update on macOS and Linux, `git pull` in the PYITE folder, then run `./vm/up.sh` again. On Windows,
run `up.ps1` again (by hand: `sudo git -C /pyite pull`, then `sudo bash /pyite/scripts/install.sh`
in the VM).

### Use it from another computer

The UI has no login of its own and runs lab commands as root, so it never listens on your network. To use
it from another computer, tunnel to it over SSH from that computer (the PYITE computer needs an SSH
server: built into macOS and Linux, *OpenSSH Server* in Windows' optional features):

```bash
ssh -N -L 8081:localhost:8080 you@pyite-computer
```

Then open <http://localhost:8081>. For a Windows PYITE computer, tunnel to the VM's name instead:
`-L 8081:pyite.mshome.net:8080`. [docs/SECURITY.md](docs/SECURITY.md) describes the security model.

## Command line

Everything in the UI also works from `labctl`, inside the VM (`limactl shell pyite` on macOS and
Linux, `multipass shell pyite` on Windows). Commands that change a lab ask for `sudo` themselves. It's
handy for scripting and for lab authors:

| Command | Does |
|---|---|
| `labctl list` · `show <lab>` · `status` | list labs, print a lab's workbook, show running labs |
| `labctl start <lab>` · `next` · `stop` · `reset` | run labs and series (`start --solved`, `--at N` for a series, `--keep` to keep other labs running) |
| `labctl check <lab>` · `solve <lab>` | run the lab's checks, apply the reference solution |
| `labctl connect <lab> <node>` · `exec <lab> <node> <cmd>` | open a router's CLI, or run one command (`--lines` for a block) |
| `labctl capture <lab> <node> <if>` · `link <lab> <node:if> down` | capture packets (or `-w file.pcap`), pull a cable (`up` puts it back) |
| `labctl flows` · `traffic` | flows the capture sees (and write one into `lab.yaml` for the viewer), crafted traffic |
| `labctl validate` · `render` · `new` · `prompt` | lint labs, print the generated containerlab topology, scaffold a lab, print a prompt that has an LLM draft one |
| `labctl export <lab or pack>` · `import <file or URL>` · `packs` | share labs as one file, add shared ones, list or remove packs |
| `labctl ui` | the web UI |

`labctl --help` lists everything, `labctl <command> --help` the options, and `labctl --version` prints the release.

## What's in 0.1.0

The first public release. In it:

- **The course:** 23 modules with 97 reading lessons, 304 hands-on labs (83 series and 32
  troubleshooting labs among them) and 115 FRR versions, as [above](#the-course).
- **Workbooks** with concepts first, Predict questions, show cards (simulated and live), figures,
  quizzes, vendor tabs, a 635-term glossary and a Reference list.
- **The web UI:** topology with live layers, terminals, flows and flow history, captures with
  Wireshark through Edgeshark, tests, checks, check-ins, learner profiles and progress, layouts.
- **The viewer:** flows hop by hop with headers, live lookups and "What happened here"; experiments
  with levers and compared runs in six labs.
- **Play lab, the lab builder, and packs** with export and import.
- **An installer for each OS:** macOS and Linux with Lima, Windows 11 with Multipass, in sizes S to
  XXL, with SR Linux or FRR only.

Known limits:

- **Linux and Intel Macs are less tested.** The Linux installer was tested in an arm64 Ubuntu VM;
  x86_64 Linux hardware and Intel Macs haven't been tested yet. Windows 11 has been tested on an
  x86-64 laptop.
- **Big labs are informational.** They start healthy, with nothing to fix; their challenges come later.
- **Troubleshooting labs are guided.** Each has a fixed set of faults, the same every run, and no
  timer. Quizzes and check-ins aren't scored or recorded as a test; a test engine is later work.
- **Experiments** (levers and runs) are in six labs so far.
- **Single-user and local.** Profiles keep progress apart, but there's no sign-in and no per-user lab
  isolation, and the UI is for your own computer only ([docs/SECURITY.md](docs/SECURITY.md)).
- **The web UI loads its libraries from public CDNs** (pinned versions with integrity hashes), so the
  browser needs Internet access.
- **SR Linux** runs under Nokia's terms, without a licence file: its data path is limited to 1000
  packets per second ([docs/THIRD_PARTY.md](docs/THIRD_PARTY.md)). The labs use small traffic.

## Roadmap

The headline items below come from the project's roadmap.

- **Challenges for the big labs:** faults to find and fix in the three big labs, on top of today's
  informational release ([docs/BIG_LABS.md](docs/BIG_LABS.md)).
- **VoIP training, mostly SIP:** registration, call setup and teardown, SDP and RTP, NAT traversal and
  SIP security, with open-source proxies, PBXs and scripted phones in containers.
- **More simulations in every lab:** a simulated show card in each part where messages or state move
  between nodes, with a live twin where the traffic crosses a link in the lab.

## Writing labs

- [docs/LAB_FORMAT.md](docs/LAB_FORMAT.md): the files a lab is made of.
- [docs/WORKBOOK_ICD.md](docs/WORKBOOK_ICD.md): how a workbook is written (the rules every lab follows).
- [docs/SERIES_DESIGN.md](docs/SERIES_DESIGN.md): series and steps.
- [ADR-0013](docs/adr/0013-lab-layout-and-packs.md): folder names, lab order and ids, and packs.
- Start in the UI's lab builder, or with `labctl new <NN-module>/<slug>`; `labctl prompt` prints a
  prompt that has an LLM draft a lab.

Every lab has an acceptance test: each of its checks must **fail** on the starting configs (except
guard checks marked `baseline: true` or named `Baseline: …`) and **pass** after the reference solution.
Run it with `sudo scripts/test-labs.sh <lab>` inside the VM. `labctl validate` lints every lab: its
files, its figures and quizzes, and terms that aren't spelled out or aren't in the glossary.

To send a lab or a fix, see [CONTRIBUTING.md](CONTRIBUTING.md).

## Repository layout

| Path | What |
|---|---|
| `labs/` | the course, in order: `NN-module/NN-lab` (or `NN-series/NN-step`), each with `lab.yaml`, the `README.md` workbook, `configs/` and `solution/`; FRR versions in `NN-module-frr/`; check-ins in `labs/_checkins/`; subject areas in `labs/areas.yaml` |
| `packs/` | your own labs (`packs/my/`) and labs you import from others ([packs/README.md](packs/README.md)) |
| `labctl/` | the controller: the `labctl` CLI, the `pyite/` Python package (core, UI server, collectors), the `ui/` web UI and viewer, and `tests/` |
| `images/`, `images.yaml` | the PYITE images (`frr`, `host`, `docker`, `kube`) and the list of node kinds |
| `vm/` | the Lima VM definition, `up.sh` (macOS, Linux) and `up.ps1` (Windows) |
| `scripts/` | the installer, lab test runners, review tools, the big-lab generator (`labgen/`) and the UI tests (`ui-tests/`) |
| `security/` | the attack scripts the security labs run inside a lab |
| `docs/` | design docs, decision records, screenshots |

## Project docs

| Doc | About |
|---|---|
| [Decision records](docs/adr/README.md) | why PYITE is built the way it is |
| [LAB_FORMAT](docs/LAB_FORMAT.md) · [WORKBOOK_ICD](docs/WORKBOOK_ICD.md) · [SERIES_DESIGN](docs/SERIES_DESIGN.md) | writing labs, workbooks and series |
| [BIG_LABS](docs/BIG_LABS.md) | the big labs and the viewer |
| [CHECKIN_DESIGN](docs/CHECKIN_DESIGN.md) | module check-ins |
| [SECURITY](docs/SECURITY.md) · [SECURITY_TRACK](docs/SECURITY_TRACK.md) | the security model, and the security curriculum track |
| [MACHINE_SIZES](docs/MACHINE_SIZES.md) | VM sizes and which labs fit |
| [H1_REVIEW](docs/H1_REVIEW.md) | reviewing the course with us: install, pick a pack, report findings |
| [THIRD_PARTY](docs/THIRD_PARTY.md) | third-party software, licences, SR Linux terms |

## Reporting problems and contributing

- **Problems and ideas:** open an issue in the
  [GitHub issues](https://github.com/Meetostikku/pyite/issues). Give the lab id (shown on the lab
  page), the version (`git log -1 --format=%h` in your clone), what you did, what you expected and what
  happened. Reviewing a lab? The **H1 finding** form and [docs/H1_REVIEW.md](docs/H1_REVIEW.md) guide
  you.
- **Troubleshooting labs:** if something gives a fault away, say *where* it leaks, not what the fault
  is, so others aren't spoiled.
- **Security problems** in the platform: don't open a public issue; see
  [CONTRIBUTING.md](CONTRIBUTING.md#security-problems).
- **Pull requests** are welcome: [CONTRIBUTING.md](CONTRIBUTING.md) covers what to send, the checks to
  run and the sign-off (DCO) every commit needs.

## Acknowledgements and third-party software

PYITE stands on open-source work. Thank you to the people behind:

- [FRRouting](https://frrouting.org/): the open-source routing suite in every lab.
- [Nokia SR Linux](https://learn.srlinux.dev/): free to use for learning (not open source), pulled
  from Nokia's registry under Nokia's terms.
- [containerlab](https://containerlab.dev/), [Docker](https://www.docker.com/) and the Linux kernel:
  the networks themselves.
- [Lima](https://lima-vm.io/) (with [QEMU](https://www.qemu.org/) on Linux) and
  [Multipass](https://canonical.com/multipass): the VM on each OS, running
  [Ubuntu](https://ubuntu.com/).
- [Edgeshark](https://edgeshark.siemens.io/), [Wireshark and tshark](https://www.wireshark.org/) and
  tcpdump: captures and decoding.
- [Alpine Linux](https://alpinelinux.org/) and its packages in the lab images, including iperf3, scapy,
  nftables, FreeRADIUS, Net-SNMP, chrony, linuxptp, strongSwan, WireGuard tools, dnsmasq, Unbound, NSD,
  Suricata, hostapd, Prometheus, Grafana, Ansible, OpenTofu, k3s, MetalLB, Traefik, HAProxy, gNMIc
  and StayRTR.
- The web UI's libraries: xterm.js, dockview, Cytoscape.js, Mermaid, marked and js-yaml.

[docs/THIRD_PARTY.md](docs/THIRD_PARTY.md) lists each component with its version and licence.

## Licences

- **Code** (`labctl`, UI, scripts, images, VM): [Apache License 2.0](LICENSE). See [NOTICE](NOTICE).
- **Learning content** (labs, workbooks, docs, glossary): [CC BY-SA 4.0](LICENSE-CONTENT.md).
- **Third-party software** keeps its own licence (FRR is GPL; SR Linux is under Nokia's terms):
  [docs/THIRD_PARTY.md](docs/THIRD_PARTY.md).
