# PYITE

**Protocols You Investigate Through Emulation.** Hands-on network protocol labs that run on your own
computer: each lab builds a small network of real router software, shows the protocol on the wire,
and checks your work against the network itself.

![A lab in the PYITE web UI: the workbook on the left, the live topology top right, and the lab's tests below](docs/img/ui-lab-mpls.png)

> **Status: v0.1.0, public beta.** PYITE works end to end, and the labs, workbooks and user interface
> (UI) still change often. See the [CHANGELOG](CHANGELOG.md) for what's in this release and its known
> limits, and report problems in the [GitHub issues](https://github.com/Meetostikku/pyite/issues).

## Why PYITE

- **Protocols, not vendors.** Configure a few routers, watch the packets that make a protocol work (or
  fail), and see why. What you learn carries over to any vendor's gear.
- **Real router software, on your machine.** [Nokia SR Linux](https://learn.srlinux.dev/) and
  [FRRouting (FRR)](https://frrouting.org/) in containers, inside a Linux virtual machine (VM) of
  their own. Nothing in a lab touches your own network, and you never turn off a security feature.
- **Workbooks that teach first.** Plain English, then predict, do and observe; every lab lists its
  sources (RFCs and vendor documents).
- **Checks against the real network:** a neighbor that came up, a route in the table, a ping that gets
  through, not what you typed.

## Quick start

On macOS, with [Homebrew](https://brew.sh/):

```bash
brew install lima
git clone https://github.com/Meetostikku/pyite.git ~/pyite
cd ~/pyite
./vm/up.sh
```

Then open <http://localhost:8080> and add yourself under **Who's learning**. The first install
downloads a few GB and takes 10–20 minutes. Linux and Windows (both **experimental**), FRR only, VM
sizes and updates: [docs/INSTALL.md](docs/INSTALL.md).

## Requirements

| | |
|---|---|
| **Host** | **macOS** (supported). **Linux** (x86_64 or arm64) and **Windows 11** (Home or Pro) are **experimental**: the installers work but have had little testing, and reports are welcome |
| **Memory** | 11 GB or more for the smallest VM; 24 GB or more for the default size. With less memory, choose *FRR only* |
| **Disk** | room for the VM's 60 GB virtual disk |
| **Network** | an Internet connection for the install and for the web UI's libraries |

Details, VM sizes and what each system needs: [docs/INSTALL.md](docs/INSTALL.md#requirements).

## The course

23 modules: **97 reading lessons, 305 hands-on labs and 115 FRR versions** (the same lab built from
FRR routers only, for smaller machines and a fully open-source setup). Levels run from *foundation*
to *expert*.

| Module | Reading | Labs | FRR versions | Level |
|---|---|---|---|---|
| 00 Before the first lab | 4 | 0 | 0 | foundation |
| 01 How networks move data | 4 | 14 | 6 | foundation |
| 02 Ethernet switching | 5 | 19 | 7 | foundation – intermediate |
| 03 Routing fundamentals | 5 | 11 | 8 | foundation – advanced |
| 04 IP services and security | 4 | 6 | 4 | foundation – intermediate |
| 05 TCP in depth | 3 | 23 | 0 | intermediate – expert |
| 06 OSPF in depth | 6 | 21 | 21 | foundation – expert |
| 07 IS-IS in depth | 6 | 20 | 20 | intermediate – expert |
| 08 BGP | 5 | 23 | 20 | foundation – expert |
| 09 BGP security and the Internet edge | 4 | 12 | 5 | intermediate – expert |
| 10 IP multicast | 4 | 5 | 0 | intermediate – expert |
| 11 Quality of service | 3 | 4 | 0 | intermediate – expert |
| 12 MPLS and L3VPN | 9 | 28 | 0 | intermediate – expert |
| 13 Segment routing (MPLS) | 4 | 13 | 0 | intermediate – expert |
| 14 SRv6 | 4 | 13 | 0 | intermediate – expert |
| 15 Data center fabrics | 5 | 20 | 20 | intermediate – expert |
| 16 AI/ML cluster networking | 4 | 5 | 0 | intermediate – expert |
| 17 Model-driven operations and telemetry | 4 | 16 | 4 | intermediate – advanced |
| 18 Troubleshooting methodology | 4 | 4 | 0 | advanced – expert |
| 19 Big labs: the life of a packet | 0 | 3 | 0 | expert |
| 20 OS and platform networking | 5 | 18 | 0 | intermediate – expert |
| 21 WAN and VPNs | 3 | 12 | 0 | intermediate – advanced |
| 22 Network security | 2 | 15 | 0 | intermediate – advanced |

Counts come from the `lab.yaml` files under `labs/`; *Labs* counts each step of a series.

## What you can do

- **Follow a workbook:** concepts first, Predict questions, command blocks that paste into the right
  router, animated show cards (simulated or from your lab's real packets), figures, quizzes and a
  635-term glossary.
- **Run and see the network:** start, reset or start solved; a live topology with peering state and
  traffic, a terminal on every router, decoded flows, and captures you can open in Wireshark.
- **Follow a packet hop by hop** in the viewer: its headers at each router, the lookup that chose the
  path, and what happened there.
- **Experiment:** in some labs, change a lever (BFD, SPF timers, a queue, a link's delay or loss), run,
  and compare with your last run; other labs draw a protocol's messages as a ladder.
- **Fix broken networks:** 32 troubleshooting labs give you tickets, never the fault. Three big labs
  (70 to 80 routers) let you watch traffic at scale.
- **Build and share labs** with the lab builder and one-file lab packs; everything also works from the
  `labctl` command line.

![The home page: the course module by module, with progress, series rows and reading lessons](docs/img/ui-home.png)

![The viewer: a flow walked hop by hop, with the packet's headers, the router's lookups and what happened at this hop](docs/img/ui-viewer.png)

The full tour: the [user guide](docs/USER_GUIDE.md).

## Docs

- [Install](docs/INSTALL.md): every system, FRR only, sizes, updates, remote use and the command line
- [User guide](docs/USER_GUIDE.md): the course, your first lab, the workbook, the web UI, the viewer,
  experiments, troubleshooting labs, the command line and fixing common problems
- [Writing labs](CONTRIBUTING.md#writing-a-lab): lab format, workbook rules and the repository layout
- [Roadmap: what comes next](docs/RELEASE_NOTES_0.1.0.md#what-comes-next) and the
  [release notes](docs/RELEASE_NOTES_0.1.0.md)
- [Changelog](CHANGELOG.md)

## Feedback & contributing

- **Problems and ideas:** open a [GitHub issue](https://github.com/Meetostikku/pyite/issues) with the
  lab id, your version (`git log -1 --format=%h`), what you did, what you expected and what happened.
- **Reviewing labs:** use the **H1 finding** form; [docs/H1_REVIEW.md](docs/H1_REVIEW.md) shows how.
  In a troubleshooting lab, say *where* a fault leaks, not what it is.
- **Security problems:** report them privately, as
  [CONTRIBUTING.md](CONTRIBUTING.md#security-problems) describes.
- **Pull requests** are welcome: [CONTRIBUTING.md](CONTRIBUTING.md) covers what to send, the checks to
  run and the sign-off (DCO) every commit needs.

## Licences & third-party

- **Code** (`labctl`, UI, scripts, images, VM): [Apache License 2.0](LICENSE). See [NOTICE](NOTICE).
- **Learning content** (labs, workbooks, docs, glossary): [CC BY-SA 4.0](LICENSE-CONTENT.md).
- **Third-party software** keeps its own licence (FRR is GPL; SR Linux is free for learning under
  Nokia's terms, not open source). PYITE stands on FRRouting, containerlab, Docker, Lima, Multipass,
  Ubuntu, Alpine, Wireshark, Edgeshark and more: thank you.
  [docs/THIRD_PARTY.md](docs/THIRD_PARTY.md#thank-you) lists them all, with versions and licences.
