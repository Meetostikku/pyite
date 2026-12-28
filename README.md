# PYITE

**Protocols You Investigate Through Emulation.** Hands-on IT labs that run on your own computer:
networking, cybersecurity, Linux, automation, observability, Kubernetes, telephony, identity, cloud
networking, SD-WAN and IT operations. Each lab builds a small network of real router, server and phone
software, shows you what happens on the wire, and checks your work against the running systems
themselves.

![A lab in the PYITE web UI: the workbook on the left, the live topology top right, and the lab's tests below](docs/img/ui-lab-mpls.png)

> **Status: public beta, release 0.3.0.** PYITE works end to end, and the labs, workbooks and user
> interface (UI) still change often. The [release notes](docs/RELEASE_NOTES_0.3.1.md) say what's new and
> what's known not to work yet; report problems in the [GitHub issues](https://github.com/Meetostikku/pyite/issues).

## What PYITE is

- **Eleven subjects, one course:**
  - **Networking:** from "what is a network?" through switching, routing, TCP, OSPF, IS-IS, BGP, the
    Internet edge, multicast, QoS, MPLS, segment routing, SRv6, data center and AI fabrics, platform
    networking and VPNs;
  - **Cybersecurity:** network security, security frameworks and compliance, hardening to a baseline,
    detection and response, firewalls, DNS and email security, web security and wireless security;
  - **Linux:** the shell, users and permissions, systemd, packages, storage, host networking, logs,
    SSH and hardening, Bash scripting, containers;
  - **Automation:** Python, Git and review, Ansible, OpenTofu, NetBox as the source of truth,
    pipelines, testing a change before it ships, and model-driven configuration and telemetry;
  - **Observability:** SNMP, logs, flow records, streaming telemetry, Prometheus and Grafana, alerting
    on service levels, tracing with OpenTelemetry, and one outage seen through every signal;
  - **Kubernetes and container networking:** Kubernetes basics, CNI, Calico and BGP, Service data
    planes, eBPF, Cilium, network policy, Gateway API, and a packet walk across clusters;
  - **Telephony:** the telephone network, and IP telephony with SIP;
  - **Identity:** LDAP directories, Kerberos, Active Directory on Samba, single sign-on with OpenID
    Connect and SAML, RADIUS and TACACS+, and identity operations;
  - **Cloud networking:** VPCs, cloud network design, inspection, transit, VPN and private circuits,
    hybrid DNS and multicloud, against a cloud API that runs inside the lab (no cloud account);
  - **SD-WAN and SASE:** overlays, path measurement and steering, application rules and local breakout,
    secure web gateways and zero-trust access, and running an SD-WAN;
  - **IT operations:** documentation from the running network, runbooks, change management, on-call,
    running an incident and blameless postmortems.
- **Search every workbook** (🔍 or Ctrl+K), offline, and see what each lesson builds on before you
  start it.
- **Work in the browser or in VS Code.** The PYITE web UI runs everything for you. The new
  **PYITE extension for VS Code** puts the same labs in VS Code: the topology, the full workbook, checks,
  live captures, tests and the server's resources ([docs/VSCODE.md](docs/VSCODE.md)).
- **Runs offline once installed.** The install downloads what it needs; after that the labs, workbooks
  and tools reach nothing on the Internet, so they work on a plane or on a closed training network. The
  one exception is the narrated lesson videos: they stream from videos.pyite.network unless you
  download them while you're online ([lesson videos](docs/USER_GUIDE.md#lesson-videos)).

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
| **Network** | an Internet connection for the install; after that PYITE runs offline, except the lesson videos, which stream |
| **Guest-VM labs** | labs with a full Linux VM inside (SELinux on AlmaLinux) boot it in about 25 s on an Apple M3 or later with macOS 15 or later, and in about 1–2 minutes elsewhere (software emulation) |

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
Windows 11, run `vm/up.ps1` in PowerShell as Administrator. The installer asks four questions, each with
a default you take with Enter, then shows a summary to confirm:

1. **Machine size:** S, M, L or XL, from your computer's memory (Enter takes the one it suggests).
2. **Lab versions:** *Mixed* (FRR and Nokia SR Linux routers, a 0.7 GB download) or *FRR only* (smaller,
   fully open source; one lab has no FRR version and is hidden).
3. **VS Code extension:** if VS Code is installed, it builds the PYITE extension from your copy of PYITE
   and installs it.
4. **Areas:** which lab images to install (Linux, Automation, Kubernetes, Identity and more); Enter
   installs them all except the large optional OpenSearch set. A lab whose images you left out is listed
   greyed, with the command that adds them later (`./vm/up.sh --add-areas <area>`).

`./vm/up.sh --yes` takes every default without asking. The first install downloads a few GB and takes
10–20 minutes. Every system step by step, the installer's options, VM sizes and updates:
[docs/INSTALL.md](docs/INSTALL.md).

## Your first lab

1. Open the web UI: <http://localhost:8080> (on Windows too; with `-NoLocalhost`,
   <http://pyite.mshome.net:8080>).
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

Levels run from *foundation* to *expert*, and many labs also come in an FRR version (the same lab built
from FRR routers only, for smaller machines and a fully open-source setup). Every module and lab, with
what it teaches, is listed under **☰ Labs** in the web UI.

## What you can do

- **Follow a workbook:** concepts first, Predict questions, command blocks that paste into the right
  router or server, animated show cards (simulated or from your lab's real packets), figures, quizzes
  and a glossary.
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
- **Fix broken systems:** Troubleshooting labs give you tickets, never the fault. Three big labs
  (70 to 80 routers each) let you watch traffic at scale.
- **Build and share labs** with the lab builder and one-file lab packs; everything also works from the
  `labctl` command line.

![The home page: progress tiles, the lab to continue, and the course folded by subject with each module's progress and Check-in](docs/img/ui-home.png)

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
- [Writing labs](CONTRIBUTING.md#writing-a-lab): lab format, workbook rules and the repository layout;
  [the author quickstart](docs/AUTHOR_QUICKSTART.md) walks one lab to a pull request
- [All the docs](docs/README.md), by reader
- [Release notes 0.3.1](docs/RELEASE_NOTES_0.3.1.md), [0.3.0](docs/RELEASE_NOTES_0.3.0.md),
  [0.2.0](docs/RELEASE_NOTES_0.2.0.md), [0.1.0](docs/RELEASE_NOTES_0.1.0.md) and the
  [changelog](CHANGELOG.md)

## Feedback & contributing

- **Problems and ideas:** open a [GitHub issue](https://github.com/Meetostikku/pyite/issues) with the
  lab id, your version (`limactl shell pyite labctl --version` on macOS and Linux, `multipass exec pyite -- labctl --version` on Windows),
  what you did, what you expected and what happened.
- **Reviewing labs:** use the **H1 finding** form; [docs/H1_REVIEW.md](docs/H1_REVIEW.md) shows how.
  In a troubleshooting lab, say *where* a fault leaks, not what it is.
- **Security problems:** report them privately, as
  [CONTRIBUTING.md](CONTRIBUTING.md#security-problems) describes.
- **Pull requests** are welcome: [CONTRIBUTING.md](CONTRIBUTING.md) covers what to send, the checks to
  run and the sign-off (DCO) every commit needs.

## Licenses & third-party

- **Code** (`labctl`, UI, VS Code extension, scripts, images, VM): [Apache License 2.0](LICENSE). See [NOTICE](NOTICE).
- **Learning content** (labs, workbooks, docs, glossary): [CC BY-SA 4.0](LICENSE-CONTENT.md).
- **Third-party software** keeps its own license (FRR is GPL; SR Linux is free for learning under
  Nokia's terms, not open source). PYITE stands on FRRouting, containerlab, Docker, Lima, Multipass,
  Ubuntu, Debian, AlmaLinux, Alpine, Asterisk, Kamailio, Wireshark, Edgeshark and more: thank you.
  [docs/THIRD_PARTY.md](docs/THIRD_PARTY.md#thank-you) lists them all, with versions and licenses.
