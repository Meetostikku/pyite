# Changelog

All notable changes to PYITE are written down here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow
[Semantic Versioning](https://semver.org/spec/v2.0.0.html). While the version starts with 0, the labs,
the workbooks and the UI can still change between releases.

## [Unreleased]

### Added

- **Telephony:** 17 reading lessons on the phone network (23-pstn) and IP telephony (24-ip-telephony),
  and the first telephony hands-on lab, "SIP registration and a first call": two phones register with an
  Asterisk PBX, then a call is followed from INVITE to BYE, its SDP and RTP, with direct media on and off.
  A new lab image, `pyite/voip` (Asterisk, Kamailio, SIPp, sngrep, pjsua), and SIP and Voice capture
  presets.
- **Telephony labs:** "Voice quality: RTCP, loss, jitter and packet size" (netem on the path, RTCP
  reports, fraction lost, interarrival jitter, ptime 20 vs 40) and "A SIP proxy: Kamailio between the
  phones" (registrar, Via and Max-Forwards, Record-Route on and off, handing numbers to the PBX), and
  "A SIP trunk between two PBXs" (dial-plan routes per office, three dialogs for one call, digest
  authentication on the trunk).
- **Labs menu:** subjects (Networking, Cybersecurity, Telephony) fold; only the open lab's subject starts
  expanded.
- **Nightly builds:** a rolling GitHub pre-release, "Nightly build", refreshed each night from the newest
  version whose tests passed. Tagged releases stay the tested ones.
- **Lab start-up:** starting a series at a later step waits for LDP before applying the earlier steps'
  solutions, so MPLS label numbers come out the same every run. After a start, the CLI and the web UI
  say "BGP still converging" until every BGP session is up.
- **Checks** can wait (`wait:`), for protocols that settle slowly, such as FRR's IS-IS routes (~35 s).
- **labctl:** `exec --shell/--file/--stdin/--timeout`, `start --json`, container names on start and
  status, and `capture --after <task>` to save a packet capture after a task's solution.
- **Figures:** empty fields (`bytes: 0`), label stacks, addresses with prefix brackets, and hex dumps.
- **Glossary:** one term can have several meanings in the same subject (CE, DF, RS, NS and others).
- **Authoring checks:** `labctl validate --strict`, a warning when an SR Linux lab and its FRR version
  drift apart, list items now count toward a step's word budget, a weekly link checker, and a UI test
  that no labels overlap on any reading-lesson card.
- iptables in the FRR lab image, for fault drills.

### Changed

- Linux and Windows installs are now called **experimental** (they were "previews").
- Topology chips step off port names on short links.
- Workbooks that read counters (`nstat`, `tc -s`) reset them first; measured values updated.
- Juniper documentation links point to their new home on networkingdocs.hpe.com.

### Fixed

- `labctl solve <series>` acted on the series' first lab instead of the step that is running.
- A failed SR Linux command left its half-made changes in the shared candidate configuration.
- Files under `.run` written by labctl needed sudo to clean up on Linux installs.
- The IS-IS capture preset missed jumbo IS-IS frames.
- Two MPLS VPN workbooks now say which label order you see depending on how you reached the step.

## [0.1.0] - 2026-12-11 (public beta)

The first public release. PYITE works end to end: install it, pick a lab, run real router software in
a VM on your own computer, watch the protocol on the wire, and check your work against the network.
A friendlier summary for learners is in [docs/RELEASE_NOTES_0.1.0.md](docs/RELEASE_NOTES_0.1.0.md).

### Added

#### The course

23 modules with **97 reading lessons, 305 hands-on labs and 115 FRR versions** (all-FRR copies of
SR Linux labs), plus one demo lab (`demo-triangle`). The counts come from the `lab.yaml` files under
`labs/`.

| Module | Reading lessons | Hands-on labs | FRR versions |
|---|---|---|---|
| 00 Before the first lab | 4 | 0 | 0 |
| 01 How networks move data | 4 | 14 | 6 |
| 02 Ethernet switching | 5 | 19 | 7 |
| 03 Routing fundamentals | 5 | 11 | 8 |
| 04 IP services and security | 4 | 6 | 4 |
| 05 TCP in depth | 3 | 23 | 0 |
| 06 OSPF in depth | 6 | 21 | 21 |
| 07 IS-IS in depth | 6 | 20 | 20 |
| 08 BGP | 5 | 23 | 20 |
| 09 BGP security and the Internet edge | 4 | 12 | 5 |
| 10 IP multicast | 4 | 5 | 0 |
| 11 Quality of service | 3 | 4 | 0 |
| 12 MPLS and L3VPN | 9 | 28 | 0 |
| 13 Segment routing (MPLS) | 4 | 13 | 0 |
| 14 SRv6 | 4 | 13 | 0 |
| 15 Data center fabrics | 5 | 20 | 20 |
| 16 AI/ML cluster networking | 4 | 5 | 0 |
| 17 Model-driven operations and telemetry | 4 | 16 | 4 |
| 18 Troubleshooting methodology | 4 | 4 | 0 |
| 19 Big labs: the life of a packet | 0 | 3 | 0 |
| 20 OS and platform networking | 5 | 18 | 0 |
| 21 WAN and VPNs | 3 | 12 | 0 |
| 22 Network security | 2 | 15 | 0 |
| **Total** | **97** | **305** | **115** |

- **Series:** 83 series (60 in the original labs, 23 in their FRR versions): short labs that share
  one network, each starting where the last ended. **Next lab ▶** moves on without a redeploy.
- **Check-ins** for 11 modules: a few questions that let you mark a module you already know as
  skipped.
- **Big labs** (module 19): the Internet from a CDN to you (70 FRR routers), an AI data center (80) and
  three data centers across the Internet (78). Some flows have **Try a fault** buttons to watch the
  traffic reroute.

#### Two kinds of router: SR Linux and FRR

- Labs run [Nokia SR Linux](https://learn.srlinux.dev/) and [FRRouting (FRR)](https://frrouting.org/)
  in containers under [containerlab](https://containerlab.dev/).
- 115 of the 116 labs that need SR Linux have an **FRR version**: the same lab, built from FRR routers
  only. The one without is the demo lab.
- **Aa ▸ Lab versions** switches between *Mixed* (SR Linux and FRR) and *FRR only*. The installer can
  leave SR Linux out altogether, for smaller machines and a fully open-source setup.

#### Workbooks

- Each lab opens with *Concepts for this lab*, then each part goes: why, how, a **Predict** question,
  your task, what to observe, and what happened.
- Command blocks with a **⇥ paste** button and the expected output; vendor tabs showing the same step
  on other vendors' gear (marked "not run in this lab").
- **Show cards:** simulated, step-by-step animations and live animations of the packets captured in
  your lab. Stage cards draw protocol steps in reading lessons.
- Interactive cards in some reading lessons: an **SPF sandbox** (OSPF and IS-IS: step through the
  shortest-path tree, change a cost, fail a link) and a **BGP best-path waterfall** (step rule by rule,
  ask "what if this path had…").
- Packet-header and encapsulation figures, **Check your understanding** questions that explain every
  choice, glossary hovers (642 terms), **Going deeper** folds, and a **Reference** list of the RFCs and
  vendor documents each lab relies on.

#### The web UI

- The course module by module, with progress per learner (**Who's learning**: names only, no
  passwords) and **Continue where you left off**.
- **Start**, **Stop**, **Reset**, **Start solved** and **Apply solution**; a resource meter for the VM.
- **Topology** with live layers: traffic flows, link load, VLANs, and peering state for OSPF, OSPFv3,
  BGP, IS-IS, LDP, MSDP, PIM, BFD and LACP, among others. Right-click a link to pull the cable.
- **Terminals** on every router (SR Linux `sr_cli`, FRR `vtysh`, or a Linux shell).
- **Flows:** decoded packets live, a history you can replay, and pcap download.
- **Captures** on any link with a filter or preset, saved as `.pcap` or opened live in Wireshark
  through [Edgeshark](https://edgeshark.siemens.io/).
- **Tests** (pings, traceroutes, your own; attacks in the security labs) and **Checks**, which grade
  what the routers actually do.
- Layouts (*Learn*, *Troubleshoot*, *Focus*, and your own), movable and pop-out panels, themes and
  text size.
- **▶ Play lab:** a narrated demo of a lab that applies each task's solution and runs its checks.
- **Lab builder** (**+ New lab**) and **lab packs**: export a lab or series as one `.pyite.tgz` file
  and import shared ones, with a review before anything is installed.

#### The viewer

- **⛶ Open the viewer** follows one flow at a time, hop by hop. At each hop: the packet's headers as
  it arrived and as it left, the router's lookups (run live on the router, one tab per layer) and
  **What happened here**, step by step.
- Pick the lab's own flows or one the capture sees right now; **● Live** walks real packets. A
  start-up checklist while the network converges, a history replay, and the **Real path** the packets
  took.

#### Experiments: levers, runs and ladders

- **Runs:** in 8 labs, an **Experiments** view sets levers, then **▶ Run** measures what happens;
  **Pin this run** keeps a run to compare the next one with.
  - **Convergence runs** in 5 labs: OSPF with BFD, OSPF SPF and LSA throttling, IS-IS with BFD, VRRP,
    and TI-LFA with BFD in segment routing. A run breaks something (a silent failure, a pulled cable
    or a hung router), probes the traffic and draws an event strip from the fault to traffic back:
    when the failure was detected, when each router heard about it, when routes changed and how many
    probes were lost.
  - **QoS runs** in 2 labs (policing and shaping; queuing and active queue management): one row per
    traffic class with data delivered, queue delay, drops and ECN marks.
  - **TCP under network conditions:** set a WAN link's delay, jitter, loss and rate, then read the
    upload as a **Ladder** of segments and as **Results** charts.
- **Protocol ladders** in 11 more labs: a protocol's messages between the nodes, each node's state
  beside its lane, and the full decode of every message. ARP, ping and traceroute, DHCP and DNS in
  module 01 (and the FRR versions of the first three), and BGP sessions and timers in module 08 (and
  their FRR versions).

#### Troubleshooting labs

- 32 troubleshooting labs (23 originals and 9 FRR versions): most modules end with one, and module 18
  is built around them.
- They start broken and give you **tickets** written as a user would report them. Hints point at where
  to look, never at the answer, and nothing in the UI gives the fault away. **Checks** confirm the fix.

#### Documentation

- [docs/INSTALL.md](docs/INSTALL.md): requirements, the install on each system, FRR only, sizes,
  updates, remote use and the command line.
- [docs/USER_GUIDE.md](docs/USER_GUIDE.md): the learner's guide: the course, a first lab step by step,
  the workbook, the web UI and the viewer, experiments, troubleshooting labs, progress, the command
  line, sizes and memory, and fixing common problems. It replaces the earlier UI guide.
- [docs/H1_REVIEW.md](docs/H1_REVIEW.md): how to review labs and report findings.

#### Command line

- `labctl`, inside the VM, does everything the UI does: list, start (`--solved`, series steps), next,
  stop, reset, check, solve, connect, exec, capture, pull a link down, flows and traffic, export and
  import, and the UI itself.
- For lab authors: `labctl validate` (lint every lab), `render`, `new` and `prompt`. Every lab has an
  acceptance test (`scripts/test-labs.sh`): each check must fail on the starting configs and pass after
  the reference solution.
- `labctl --version` prints the release.

#### Install

- One Ubuntu 24.04 VM per computer, so nothing in a lab touches your own network, and no security
  feature has to be turned off. Each VM runs with SR Linux and FRR, or FRR only.
- **macOS** (the supported host): Lima with Apple's Virtualization framework, through `./vm/up.sh`.
- **Linux** (x86_64 or arm64), **preview**: Lima on QEMU/KVM, through the same `./vm/up.sh`.
- **Windows 11** (Home or Pro), **preview**: Multipass on Windows' own hypervisor, through `vm\up.ps1`.
- VM sizes S (8 GB) to XXL (64 GB). The installer picks M, or S on a computer with less than 24 GB, and
  each lab shows the size it needs.

### Requirements

- A Mac running macOS (the supported host), with hardware virtualization turned on. Linux on x86_64
  or arm64 and Windows 11 (Home or Pro) work as **previews**.
- **Memory:** 11 GB or more for the smallest VM (size S); 24 GB or more for the default size M. With
  less memory, choose *FRR only*.
- **Disk:** room for the VM's 60 GB virtual disk.
- **Network:** an Internet connection for the install (a few GB) and for the web UI, which loads its
  libraries from public CDNs (pinned versions with integrity hashes).

See [docs/INSTALL.md](docs/INSTALL.md) for the full requirements and the install on each system, and
[docs/MACHINE_SIZES.md](docs/MACHINE_SIZES.md) for VM sizes.

### Known issues and limitations

- **Linux and Windows installers are previews; Intel Macs are untested.** The Linux installer has
  been tested in an arm64 Ubuntu VM, not yet on x86_64 Linux hardware. Windows 11 has been tested on
  one x86-64 laptop. Intel Macs haven't been tested yet. Reports from your machine are very welcome.
- **Release testing focused on modules 00 to 18.** Modules 20 to 22 (OS and platform networking, WAN
  and VPNs, network security) are included and have had less testing.
- **Big labs are informational.** They start healthy, with nothing to fix; their challenges come in a
  later release.
- **Troubleshooting labs are guided.** Each has a fixed set of faults, the same every run, and no
  timer. Quizzes aren't recorded; a check-in keeps only its last score, to show on the home page.
  Scoring, timers and exams are later work.
- **Experiments are in 8 labs and protocol ladders in 11 so far.** More are planned.
- **Single-user and local.** Profiles keep progress apart, but there's no sign-in and no per-user lab
  isolation, and the UI is meant for your own computer only (see [docs/SECURITY.md](docs/SECURITY.md)).
- **SR Linux** runs under Nokia's terms without a licence file, which limits its data path to 1000
  packets per second ([docs/THIRD_PARTY.md](docs/THIRD_PARTY.md)). The labs use small traffic.
- **Convergence runs:** the measured downtime can read a little short, and a run's probe can stop
  early when it gets an ICMP error back.
- **`mcast-anycast-rp-msdp`:** after Task 3 the baseline check "h1 still gets channel 1" was once seen
  to fail; it hasn't been reproduced since. If you see it, please report it.
- **Viewer charts:** the y-axis labels can be clipped at the left edge.

### Thanks, and how to give feedback

Thank you for trying PYITE, and thanks to the open-source projects it stands on (listed in
[docs/THIRD_PARTY.md](docs/THIRD_PARTY.md#thank-you)).

Found something wrong, confusing or broken? Open a
[GitHub issue](https://github.com/Meetostikku/pyite/issues). Reviewing a lab? Use the **H1 finding**
form; [docs/H1_REVIEW.md](docs/H1_REVIEW.md) explains how to review a lab and what to put in a report.
Give the lab id, the version (`git log -1 --format=%h` in your clone), what you did, what you expected
and what happened. In a troubleshooting lab, say *where* a fault leaks, not what it is. Security
problems in the platform go privately, as [CONTRIBUTING.md](CONTRIBUTING.md#security-problems)
describes.
