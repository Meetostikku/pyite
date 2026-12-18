# PYITE

**Protocols You Investigate Through Emulation.** Hands-on IT labs that run on your own computer:
networking, Linux, cybersecurity and telephony. Each lab builds a small network of real router,
server and phone software, shows you what happens on the wire, and checks your work against the
running systems themselves.

![A lab in the PYITE web UI: the workbook on the left, the live topology top right, and the lab's tests below](docs/img/ui-lab-mpls.png)

> **Status: public beta, release 0.2.0.** PYITE works end to end, and the labs, workbooks and user
> interface (UI) still change often. The [release notes](docs/RELEASE_NOTES_0.2.0.md) say what's new and
> what's known not to work yet; report problems in the [GitHub issues](https://github.com/Meetostikku/pyite/issues).

## What PYITE is

- **Four subjects, one course.** 37 modules with 136 reading lessons and 435 hands-on labs:
  - **Networking** (modules 00–21): from "what is a network?" through switching, routing, TCP, OSPF,
    IS-IS, BGP, the Internet edge, multicast, QoS, MPLS, segment routing, SRv6, data center and AI
    fabrics, automation, platform networking and VPNs;
  - **Linux** (modules 25–34): the shell, users and permissions, systemd, packages, storage, host
    networking, logs, SSH and hardening, Bash scripting, containers;
  - **Cybersecurity** (modules 22, 35 and 36): network security, security frameworks and compliance,
    and hardening to a baseline (module 32, SSH and hardening, sits with Linux and is linked from here);
  - **Telephony** (modules 23 and 24): the telephone network, and IP telephony with SIP.
- **Work in the browser or in VS Code.** The PYITE web UI runs everything for you. The new
  **PYITE extension for VS Code** puts the same labs in VS Code: the topology, the full workbook, checks,
  live captures, tests and the server's resources ([docs/VSCODE.md](docs/VSCODE.md)).
- **Runs offline once installed.** The install downloads what it needs; after that PYITE reaches nothing
  on the Internet, so it works on a plane or on a closed training network.

## Why PYITE

- **Protocols and systems, not vendors.** Configure a few routers or servers, watch the packets and log
  lines that make something work (or fail), and see why. What you learn carries over to any vendor's
  gear.
- **Real software, on your machine.** Routers are [Nokia SR Linux](https://learn.srlinux.dev/) and
  [FRRouting (FRR)](https://frrouting.org/); servers are Debian and AlmaLinux with systemd; phones and
  PBXs are Asterisk, Kamailio and scripted SIP phones. All of it runs in containers inside a Linux
  virtual machine (VM) of its own. Nothing in a lab touches your own network, and you never turn off a
  security feature.
- **Workbooks that teach first.** Plain English, then predict, do and observe; every lab lists its
  sources (RFCs, standards and vendor documents).
- **Checks against the real system:** a neighbor that came up, a route in the table, a service that
  answers, a ping that gets through, not what you typed.

## Requirements

| | |
|---|---|
| **macOS** | **Supported.** With [Homebrew](https://brew.sh/); the VM runs on Lima with Apple's Virtualization framework. Tested on Apple silicon; Intel Macs haven't been tested yet |
| **Linux** | **Experimental.** x86_64 or arm64 with KVM turned on; the installer sets up QEMU and Lima (on Ubuntu and Debian it installs them for you). Tested in an arm64 Ubuntu VM |
| **Windows 11** | **Experimental.** Home or Pro, with [Multipass](https://canonical.com/multipass) on Windows' own hypervisor and the *Virtual Machine Platform* feature. Tested on one x86-64 laptop |
| **Memory** | 11 GB or more for the smallest VM; 24 GB or more for the default size. With less memory, choose *FRR only* |
| **Disk** | room for the VM's 60 GB virtual disk |
| **Network** | an Internet connection for the install only: PYITE runs offline after that |

Details, VM sizes and what each system needs: [docs/INSTALL.md](docs/INSTALL.md#requirements).

## Install

On macOS:

```bash
brew install lima
git clone https://github.com/Meetostikku/pyite.git ~/pyite
cd ~/pyite
./vm/up.sh
```

On Linux, the same `git clone` and `./vm/up.sh` (it checks KVM and installs what it needs). On
Windows 11, run `vm/up.ps1` in PowerShell as Administrator. The installer asks three questions, each with
a default you take with Enter, then shows a summary to confirm:

1. **Machine size:** S, M, L or XL, from your computer's memory (Enter takes the one it suggests).
2. **Lab versions:** *Mixed* (FRR and Nokia SR Linux routers, a 0.7 GB download) or *FRR only* (smaller,
   fully open source; one lab has no FRR version and is hidden).
3. **VS Code extension:** if VS Code is installed, it builds the PYITE extension from your copy of PYITE
   and installs it.

`./vm/up.sh --yes` takes every default without asking. The first install downloads a few GB and takes
10–20 minutes. Every system step by step, the installer's options, VM sizes and updates:
[docs/INSTALL.md](docs/INSTALL.md).

## Your first lab

1. Open the web UI: <http://localhost:8080> on macOS and Linux, <http://pyite.mshome.net:8080> on Windows.
2. Add yourself under **Who's learning**, so your progress is kept.
3. Open **☰ Labs** and pick a subject. New to networking? Start with *Before the first lab*. New to
   Linux? *Shell, files and text*. Already know the basics? Many modules have a **Check-in**: answer a
   few questions and skip what you know.
4. Press **Start**, follow the workbook, and press **Run checks** after each task.

Prefer VS Code? Answer yes to the installer's VS Code question (or run `./vm/up.sh --vscode` later),
open the PYITE view, **Discover** your server, **Connect**, and click a lab
([docs/USER_GUIDE.md](docs/USER_GUIDE.md#working-in-vs-code)). A ready-built `pyite.vsix` is also on the
[Nightly build](https://github.com/Meetostikku/pyite/releases/tag/nightly).

![A lab in VS Code with the PYITE extension: the labs by module on the left, the live topology in the middle, and the workbook on the right](docs/img/vscode-lab.png)

## The course

37 modules: **136 reading lessons, 435 hands-on labs and 115 FRR versions** (the same lab built from
FRR routers only, for smaller machines and a fully open-source setup), 38 of them troubleshooting labs.
Levels run from *foundation* to *expert*.

| Module | Reading | Labs | FRR versions | Level |
|---|---|---|---|---|
| **Networking** | **95** | **288** | **115** | |
| 00 Before the first lab | 4 | 0 | 0 | foundation |
| 01 How networks move data | 4 | 11 | 6 | foundation |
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
| 12 MPLS and L3VPN | 9 | 31 | 0 | intermediate – expert |
| 13 Segment routing (MPLS) | 4 | 13 | 0 | intermediate – expert |
| 14 SRv6 | 4 | 13 | 0 | intermediate – expert |
| 15 Data center fabrics | 5 | 20 | 20 | intermediate – expert |
| 16 AI/ML cluster networking | 4 | 5 | 0 | intermediate – expert |
| 17 Model-driven operations and telemetry | 4 | 16 | 4 | intermediate – advanced |
| 18 Troubleshooting methodology | 4 | 4 | 0 | advanced – expert |
| 19 Big labs: the life of a packet | 0 | 3 | 0 | expert |
| 20 OS and platform networking | 5 | 16 | 0 | intermediate – expert |
| 21 WAN and VPNs | 3 | 12 | 0 | intermediate – advanced |
| **Linux** | **15** | **94** | | |
| 25 Shell, files and text | 1 | 16 | 0 | foundation – intermediate |
| 26 Users, groups and permissions | 2 | 9 | 0 | foundation – intermediate |
| 27 Processes, services and systemd | 2 | 10 | 0 | foundation – intermediate |
| 28 Installing software | 2 | 8 | 0 | foundation – intermediate |
| 29 Disks, file systems and mounts | 1 | 11 | 0 | foundation – intermediate |
| 30 Networking on a Linux host | 1 | 13 | 0 | intermediate – expert |
| 31 Logs, performance and troubleshooting | 1 | 8 | 0 | foundation – advanced |
| 32 SSH and hardening | 2 | 7 | 0 | intermediate – advanced |
| 33 Bash scripting | 1 | 7 | 0 | foundation – intermediate |
| 34 Containers and virtual machines | 2 | 5 | 0 | foundation – intermediate |
| **Cybersecurity** | **9** | **29** | | |
| 22 Network security | 2 | 15 | 0 | intermediate – advanced |
| 35 Security frameworks and compliance | 5 | 6 | 0 | foundation – advanced |
| 36 Hardening to a baseline in practice | 2 | 8 | 0 | intermediate – advanced |
| **Telephony** | **17** | **24** | | |
| 23 The telephone network (PSTN) | 8 | 0 | 0 | foundation |
| 24 IP telephony (SIP) | 9 | 24 | 0 | foundation – expert |

Counts come from the `lab.yaml` files under `labs/`; *Labs* counts each step of a series. Every module
and lab, with what it teaches, is listed under **☰ Labs** in the web UI.

## What you can do

- **Follow a workbook:** concepts first, Predict questions, command blocks that paste into the right
  router or server, animated show cards (simulated or from your lab's real packets), figures, quizzes
  and a 926-term glossary.
- **Run and see the network:** start, reset or start solved; a live topology with peering state and
  traffic, a terminal on every node, decoded flows, and captures with a one-click filter for every
  protocol the course teaches, which you can export or watch live in Wireshark.
- **Follow a packet hop by hop** in the viewer: its headers at each router, the lookup that chose the
  path, and what happened there.
- **See the routing decisions:** the viewer's Routing tab draws a router's live SPF tree (OSPF, IS-IS)
  and walks the BGP best-path rules for a prefix.
- **Experiment:** right-click any link for **Impair this link** (delay, jitter, loss, rate, corruption)
  or pull its cable; in some labs, change a lever (BFD, SPF timers, a queue), run, and compare with your
  last run; other labs draw a protocol's messages as a ladder.
- **Fix broken systems:** 38 troubleshooting labs give you tickets, never the fault. Three big labs
  (70 to 80 routers each) let you watch traffic at scale.
- **Build and share labs** with the lab builder and one-file lab packs; everything also works from the
  `labctl` command line.

![The home page: progress tiles, the lab to continue, and the course folded by subject (Networking, Cybersecurity, Linux, Telephony) with each module's progress and Check-in](docs/img/ui-home.png)

![The viewer: a flow walked hop by hop, with the packet's headers, the router's lookups and what happened at this hop](docs/img/ui-viewer.png)

## PYITE in VS Code

The PYITE extension (in [`vscode/`](vscode/README.md)) talks to the same PYITE server as the web UI,
so you can use both at once:

- a **Labs** view by subject and module, with Start, or Check and Stop, on each lab's row;
- the lab's live **topology** in the main window, with its **workbook** (figures, show cards, quizzes,
  Checks panel) in a window of its own or beside it;
- a VS Code **terminal on any node**, and the workbook's paste buttons type into it;
- **live captures** below the topology, saved as `.pcap` or watched live in Wireshark on your computer;
- **Tests**, Flows and node windows below the lesson, and the server's CPU and memory in the status bar.

Every lab is also a plain [containerlab](https://containerlab.dev/) file, so the containerlab extension
can deploy, draw, capture and impair it too. Install, set-up and the details: [docs/VSCODE.md](docs/VSCODE.md);
task by task, the browser way and the VS Code way: [the user guide](docs/USER_GUIDE.md#working-in-vs-code).

## Where to go next

- [Install](docs/INSTALL.md): every system, FRR only, sizes, updates, remote use and the command line
- [User guide](docs/USER_GUIDE.md): the course, your first lab, the workbook, the web UI, the viewer,
  experiments, troubleshooting labs, working in VS Code, the command line and fixing common problems
- [PYITE in VS Code](docs/VSCODE.md): the PYITE and containerlab extensions, set-up and known gaps
- [Writing labs](CONTRIBUTING.md#writing-a-lab): lab format, workbook rules and the repository layout
- [Release notes 0.2.0](docs/RELEASE_NOTES_0.2.0.md), [0.1.0](docs/RELEASE_NOTES_0.1.0.md) and the
  [changelog](CHANGELOG.md)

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

- **Code** (`labctl`, UI, VS Code extension, scripts, images, VM): [Apache License 2.0](LICENSE). See [NOTICE](NOTICE).
- **Learning content** (labs, workbooks, docs, glossary): [CC BY-SA 4.0](LICENSE-CONTENT.md).
- **Third-party software** keeps its own licence (FRR is GPL; SR Linux is free for learning under
  Nokia's terms, not open source). PYITE stands on FRRouting, containerlab, Docker, Lima, Multipass,
  Ubuntu, Debian, AlmaLinux, Alpine, Asterisk, Kamailio, Wireshark, Edgeshark and more: thank you.
  [docs/THIRD_PARTY.md](docs/THIRD_PARTY.md#thank-you) lists them all, with versions and licences.
