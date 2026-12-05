# PYITE

**Protocols You Investigate Through Emulation.** Hands-on network protocol labs that run on your own
computer. Each lab builds a small network of real router software, shows the protocol on the wire,
and checks your work.

PYITE teaches **protocols, not vendors**. You configure a few routers, watch the packets that make it
work (or fail), and see why. The routers are [Nokia SR Linux](https://learn.srlinux.dev/) and
[FRRouting](https://frrouting.org/), running in containers under [containerlab](https://containerlab.dev/).

![A lab in the PYITE web UI: the workbook on the left, the live topology top right, and tests below](docs/img/ui-lab.png)

> Status: early development (v0.x). Labs and the platform change often.

## What's in it

- **A course:** 19 modules, from plain-English start-here lessons, basics and switching through OSPF,
  IS-IS, BGP, the Internet edge, MPLS, segment routing, SRv6, data center fabrics and troubleshooting. Topics come as
  **series**: several short steps on one network, so the next step doesn't restart anything.
- **Two ways to run it:** most labs come in an SR Linux version and an all-FRR version. The FRR versions
  are fully open source and far lighter (a lab that needs about 5 GB on SR Linux runs in about half a GB
  on FRR), so the course works on a smaller machine too. **Aa ▸ Lab versions** picks *Mixed* or
  *FRR only*.
- **Workbooks that teach, not just test:** each lab opens with the concepts it uses, in plain English,
  with generated diagrams of the packets and headers involved. Many command steps show the same thing on
  other vendors' gear in tabs, so what you learn carries over.
- **A web UI** where you do everything: read the workbook, run the network, type into the routers, watch
  the packets, and check your work. It's described below.
- **Your own labs:** draw a topology in the lab builder, or share labs with others as a pack.

## Requirements

| | Minimum | Comfortable |
|---|---|---|
| Machine | 8 CPU cores, 16 GB RAM | 12+ cores, 32 GB+ RAM |
| OS | macOS 13+ (Apple silicon or Intel), Windows 11 (Home or Pro), or Linux (x86_64 or arm64) | |
| Disk | 40 GB free | 60 GB+ |
| Virtualization | turned on in the BIOS/UEFI (it usually is) | |

PYITE runs in its own Linux virtual machine on every system, so nothing in the labs touches your computer's
own network or kernel. You never need to turn off a security feature to run it.

The VM comes in sizes S, M, L, XL and XXL ([docs/MACHINE_SIZES.md](docs/MACHINE_SIZES.md)); the default is
M: 8 CPUs and 16 GB, enough for every current lab. Each lab shows its size, worked out from its nodes
(SR Linux nodes use about 2.5 GB each, FRR under 200 MB), and Start always works, even above the VM's size.
With *FRR only* chosen, size S is plenty.

## Install

Each guide ends with the PYITE web UI open in your browser. The first install downloads a few GB and takes
10–20 minutes.

### macOS

1. Install [Homebrew](https://brew.sh/) if you don't have it, then [Lima](https://lima-vm.io/), which runs
   the VM:
   ```bash
   brew install lima
   ```
2. Get PYITE and create the VM:
   ```bash
   git clone <this repository> ~/Workspace/pyite
   cd ~/Workspace/pyite
   ./vm/up.sh
   ```
3. Start the UI, then open <http://localhost:8080>:
   ```bash
   limactl shell pyite -- sudo labctl ui
   ```

### Linux

New and still being tested; tell us how it goes.

1. Get PYITE and create the VM. On Ubuntu and Debian, `vm/up.sh` installs what it needs (QEMU and
   Lima) with `sudo`; on other distributions it lists the packages to install first. It checks that
   hardware virtualization (KVM) is on, and says how to turn it on if not.
   ```bash
   git clone <this repository> ~/pyite
   cd ~/pyite
   ./vm/up.sh
   ```
2. Start the UI, then open <http://localhost:8080>:
   ```bash
   limactl shell pyite -- sudo labctl ui
   ```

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
   computer with less than 24 GB), installs PYITE in it, and starts the web UI as a service. Options:
   `-Size S|M|L|XL|XXL`, `-NoSrLinux` (FRR only), `-Name` (another VM).
3. Open <http://pyite.mshome.net:8080> in your Windows browser. The name always points at the VM, even
   when its address changes. The VM's network is private to your computer: nothing else on your network
   can reach the UI.

Run `.\up.ps1` again any time to update PYITE. `multipass stop pyite` frees the VM's memory;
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
   sudo git clone <this repository> /pyite
   sudo bash /pyite/scripts/install.sh
   ```
4. Start the UI (still in the VM's shell):
   ```bash
   cd /pyite && sudo PYITE_UI_HOSTS=pyite.mshome.net:8080 labctl ui --host 0.0.0.0
   ```
   Then open <http://pyite.mshome.net:8080> in your Windows browser. The name always points at the VM,
   even when its address changes. The VM's network is private to your computer: nothing else on your
   network can reach the UI.

Later, `multipass start pyite` and `multipass shell pyite` get you back in; `multipass stop pyite` frees
its memory.

### FRR only, sizes and updates

SR Linux is downloaded from Nokia's public registry under Nokia's terms for learning use; see
[docs/THIRD_PARTY.md](docs/THIRD_PARTY.md). To leave it out and run FRR only (fully open source, no
SR Linux download; labs are listed in their FRR versions, labs without one yet are hidden), create the VM
with `PYITE_NO_SRLINUX=1 ./vm/up.sh`, or on an existing install run `sudo scripts/install.sh --no-srlinux`
inside the VM (`--with-srlinux` puts it back). The choice is kept in `/etc/pyite/settings.yaml`.

On macOS and Linux, `vm/up.sh` mounts the PYITE folder at `/pyite` in the VM (read-only, except `labs/`,
`packs/`, `reviews/` and `.run/`) and runs [scripts/install.sh](scripts/install.sh): Docker, containerlab,
tshark, the PYITE images and the router images. Pick a size with `./vm/up.sh --size L` (or
`PYITE_SIZE=L`): without one it uses M, or S on a machine that can't spare 16 GB, and says if yours could
take more. Running it again with another size resizes the VM (it restarts; labs and progress are kept). A
size that would leave the host less than a quarter of its memory is refused. On Windows, pick the size
with `--cpus` and `--memory` when you create the VM (S: 4 and 8G, M: 8 and 16G, L: 12 and 24G).

To update, `git pull` in the PYITE folder (on Windows, `sudo git -C /pyite pull` in the VM), then run the
installer again: `./vm/up.sh`, or `sudo bash /pyite/scripts/install.sh` in the Windows VM.

### Use it from another computer

The UI has no login of its own and runs lab commands as root, so it never listens on your network. To use
it from another computer, tunnel to it over SSH from that computer (the PYITE computer needs an SSH
server: built into macOS and Linux, *OpenSSH Server* in Windows' optional features):

```bash
ssh -N -L 8081:localhost:8080 you@pyite-computer
```

Then open <http://localhost:8081>. For a Windows PYITE computer, tunnel to the VM's name instead:
`-L 8081:pyite.mshome.net:8080`.

## Using PYITE

![The home page: the course module by module, with progress and reading lessons](docs/img/ui-home.png)

**Pick a lab.** **☰ Labs** opens the course, module by module, with your progress on each lab.
**Who's learning** (top right) keeps each learner's progress apart: add yourself first. The first
module, *Before the first lab*, is reading lessons: a concept in plain English with diagrams, a
**Mark as read** button and **Next ▶**. No lab to start.

**Run it.** **Start** deploys the lab's routers in the VM; **Stop** takes them down (the button shows
"stopping…" until they're gone). **Reset** puts the lab back where it began. In a series, **Next lab ▶**
moves on without a redeploy. **Start solved** and **Apply solution** show you the finished network when
you're stuck.

**Work through the workbook.** The workbook explains the idea, asks you to **predict** what will happen,
then gives you tasks. Every command block names the router it belongs to (*on r4*) and has a
**⇥ paste** button that types it into that router's terminal for you; press Enter to run it. Output
the workbook expects sits right under the command, marked **OUTPUT**, so you can compare. Hover an
underlined acronym for a plain-English explanation. **Show in action** cards animate the protocol on the
topology, live or simulated.

**See the network.**

- **Topology:** the routers and links, with live traffic on each link. **Layers ▾** chooses what it
  shows (VLANs, flooding, paths and more). Right-click a node or link for its options, such as pulling a
  cable.
- **Terminals:** one tab per router, on its own CLI (SR Linux or FRR) or a Linux shell. FRR routers
  also carry the usual management-plane tools (SSH with PAM and RADIUS, SNMP, syslog, NTP), so the
  IP services labs configure the real thing.
- **Flows:** the packets that crossed the network, decoded, with a history you can replay. Download it
  as a pcap, or capture live with presets (BGP, OSPF, IS-IS, BFD, MPLS, SRv6, VXLAN…) and open the
  capture in Wireshark.
- **Tests:** ready-made pings and traceroutes for the lab, plus your own.

**Check your work.** **Checks** runs the lab's grading against the real network (not your typing) and
ticks off each task as it passes. Between modules, a short **check-in** asks what you learned.

**Make it yours.** **Layout ▾** switches between *Learn* (workbook, topology, one work area),
*Troubleshoot* (topology, captures, flows) and *Focus* (topology and one terminal). **Panels ▾** opens
any panel, and you can drag panels anywhere or pop them out. **Aa** sets the theme and text size. The
**resource meter** shows how full the VM is, and whether the next lab will fit before you start it.

**▶ Play lab** walks through a whole lab on its own, step by step, as a narrated demo.

**Build your own.** **+ New lab** on the home page opens the lab builder: draw routers and links, and it
fills in addresses and saves the lab in your own pack (`packs/my/`). It's in the lab list like any other.

**Share labs.** **Panels ▾ ▸ Export this lab** saves a lab (or its whole series) as one `.pyite.tgz`
file. Whoever you send it to adds it with **☰ Labs ▸ Import labs** (a file or a web address): they see
the labs and what they ask for before anything is installed. A lab runs its own scripts on its
nodes, so import labs only from people you trust ([packs/README.md](packs/README.md)).

## Command line

Everything in the UI also works from `labctl`, inside the VM (`limactl shell pyite`, then
`sudo labctl …`). It's handy for scripting and for lab authors:

| Command | Does |
|---|---|
| `labctl list` · `start <lab>` · `next` · `stop` · `reset` | run labs and series |
| `labctl check <lab>` | run the lab's checks |
| `labctl connect <lab> <node>` · `exec <lab> <node> <cmd>` | open a router's CLI, or run one command (`--lines` for a block) |
| `labctl capture <lab> <node> <if>` · `link <lab> <node:if> down` | capture packets, pull a cable |
| `labctl validate` · `new` · `prompt` | lint labs, scaffold a lab, print a prompt that has an LLM draft one |
| `labctl export <lab or pack>` · `import <file or URL>` · `packs` | share labs as one file, add shared ones, list or remove packs |

`labctl --help` lists everything.

## Repository layout

| Path | What |
|---|---|
| `labs/` | the course, in order: `NN-module/NN-lab` (or `NN-series/NN-step`), each with `lab.yaml`, the `README.md` workbook, `configs/` and `solution/`; check-ins in `labs/_checkins/` |
| `packs/` | your own labs (`packs/my/`) and labs you import from others ([packs/README.md](packs/README.md)) |
| `labctl/` | the controller: `labctl` CLI, `pyite/` Python package (core, UI server, collectors), `ui/` web UI |
| `images/`, `images.yaml` | the PYITE FRR and host images and the list of node kinds |
| `vm/` | the Lima VM definition and `up.sh` |
| `scripts/` | installer, lab test runners, review tools |
| `curriculum/` | curriculum source material |
| `docs/` | design docs, decisions, roadmap |

## Writing labs

- [docs/LAB_FORMAT.md](docs/LAB_FORMAT.md): the files a lab is made of.
- [docs/WORKBOOK_ICD.md](docs/WORKBOOK_ICD.md): how a workbook is written (the rules every lab follows).
- [docs/SERIES_DESIGN.md](docs/SERIES_DESIGN.md): series and steps.
- Start in the UI's lab builder, or with `labctl new <NN-module>/<slug>`; `labctl prompt` prints a prompt
  that has an LLM draft a lab.
- [ADR-0013](docs/adr/0013-lab-layout-and-packs.md): folder names, lab order and ids, and packs.

Every lab has an acceptance test: each of its checks must **fail** on the starting configs (except
guard checks marked `baseline: true` or named `Baseline: …`) and **pass** after the reference solution. Run it with
`sudo scripts/test-labs.sh <lab>` inside the VM.

To send a lab or a fix, see [CONTRIBUTING.md](CONTRIBUTING.md).

## Project docs

| Doc | About |
|---|---|
| [Decision records](docs/adr/README.md) | why PYITE is built the way it is |
| [SECURITY](docs/SECURITY.md) · [SECURITY_TRACK](docs/SECURITY_TRACK.md) | the security model, and the security curriculum track |
| [MACHINE_SIZES](docs/MACHINE_SIZES.md) | VM sizes and which labs fit |
| [H1_REVIEW](docs/H1_REVIEW.md) | reviewing the course with us: install, pick a pack, report findings |
| [THIRD_PARTY](docs/THIRD_PARTY.md) | third-party software, licences, SR Linux terms |

## Licences

- **Code** (`labctl`, UI, scripts, images): [Apache License 2.0](LICENSE). See [NOTICE](NOTICE).
- **Learning content** (labs, workbooks, curriculum, docs): [CC BY-SA 4.0](LICENSE-CONTENT.md).
- **Third-party software** keeps its own licence (FRR is GPL; SR Linux is under Nokia's terms):
  [docs/THIRD_PARTY.md](docs/THIRD_PARTY.md).
