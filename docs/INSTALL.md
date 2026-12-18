# Installing PYITE

PYITE runs in a Linux virtual machine (VM) of its own on your computer. **macOS is the supported
host** in 0.2.0. The **Linux** and **Windows 11** installers are **experimental**: they work, but have
had far less testing (see the notes under each). This page covers the requirements, the install on
each system, FRR-only installs, VM sizes, updates, using PYITE from another computer, and the
`labctl` command line.

## Requirements

| | |
|---|---|
| **OS** | macOS (supported). Experimental: Linux on x86_64 or arm64, and Windows 11 (Home or Pro) |
| **Memory** | 11 GB or more for the smallest VM (size S, 8 GB); 24 GB or more for the default size M (16 GB) |
| **Disk** | room for the VM's 60 GB virtual disk |
| **Virtualization** | turned on in the BIOS/UEFI (it usually is). On Linux, KVM; on Windows, the *Virtual Machine Platform* feature |
| **Network** | an Internet connection for the install, which downloads a few GB; none after it |

PYITE runs in its own Linux VM on every system (Ubuntu 24.04), so nothing in the labs touches your
computer's own network or kernel.

The VM comes in sizes ([MACHINE_SIZES.md](MACHINE_SIZES.md)):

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
router. In this release, by the planner's estimate:

- **Mixed:** almost every lab fits size S. The SR Linux data center labs (15-datacenter), three IS-IS
  levels labs and the three big labs need M.
- **FRR only:** every lab fits size S except the three big labs, which need M.

The Linux, cybersecurity and telephony labs use no SR Linux, so they are the same in both modes, with
one exception: `baseline-network-devices` holds an SR Linux router to a baseline, and is the one lab
*FRR only* hides.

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
   It asks three questions and shows a summary to confirm ([the installer's questions](#the-installers-questions)).
3. Open <http://localhost:8080>. The web UI runs as a service in the VM (`pyite-ui`) and starts
   whenever the VM does (`limactl start pyite` after a restart of your computer).

### Linux

**Experimental.** Tested in an arm64 Ubuntu VM, not yet on x86_64 Linux hardware; tell us how it
goes on your machine.

1. Get PYITE and create the VM. `vm/up.sh` checks that hardware virtualization (KVM) is on and that
   your user can use it, and says how to fix it if not. On Ubuntu and Debian it installs what it needs
   (QEMU, its UEFI firmware, and Lima) with `sudo`; on other distributions it lists the packages to
   install first (Fedora, Arch and openSUSE names included).
   ```bash
   git clone https://github.com/Meetostikku/pyite.git ~/pyite
   cd ~/pyite
   ./vm/up.sh
   ```
   It asks the same three questions as on macOS ([the installer's questions](#the-installers-questions)).
2. Open <http://localhost:8080>. The web UI runs as a service in the VM (`pyite-ui`) and starts
   whenever the VM does (`limactl start pyite` after a restart of your computer).

### Windows 11

**Experimental.** Tested on one x86-64 laptop with Windows 11; tell us how it goes on your machine.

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
   and run it again), points Multipass at Windows' own hypervisor, asks the same three questions as on
   macOS ([the installer's questions](#the-installers-questions)), creates the VM, installs PYITE in it
   from GitHub, and starts the web UI as a service. Options: `-Size S|M|L|XL|XXL`, `-NoSrLinux` (FRR
   only) or `-WithSrLinux`, `-VsCode` or `-NoVsCode`, `-Yes` (every default, no questions), `-DryRun`,
   `-Name` (another VM), `-Source` (install from a git bundle or another git URL). The VS Code extension
   is built inside the VM (in a Node.js container), so Windows needs no Node.js.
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

### The installer's questions

`./vm/up.sh` (and `up.ps1` on Windows) asks three questions, each with a default you take with Enter:

```
PYITE setup

1. Machine size  [detected: 36 GB, 14 CPUs]
     S (8 GB)  M (16 GB)  L (24 GB)    (Enter = M):

2. Lab versions
     1) Mixed: FRR + Nokia SR Linux   (downloads about 0.7 GB, 2.3 GB on disk)
     2) FRR only: smaller. Labs run in their FRR versions; the one lab without one is hidden
   Choose [1]:

3. VS Code extension
   VS Code found. Install the PYITE extension? [Y/n]

Summary: size M, Mixed, VS Code extension
Continue? [Y/n]
```

1. **Machine size** offers only the sizes your computer can spare ([VM sizes](#requirements)).
2. **Lab versions:** *FRR only* leaves the SR Linux image out ([below](#frr-only-sizes-and-updates)).
3. **VS Code extension:** asked only when VS Code's `code` command is found (on your `PATH`, or in
   `/Applications` on a Mac). Yes builds the extension from your copy of PYITE (`vscode/`: `npm ci`, then
   `npm run compile` and `npm run package`) and installs it with `code --install-extension`. Building it
   needs [Node.js](https://nodejs.org) 20 or newer, with npm (`brew install node` on a Mac); without them
   the installer says what is missing and carries on without the extension. npm downloads the build
   tools during the install only: the extension needs nothing from the Internet afterwards. Without
   VS Code, the installer says so and skips the question; install VS Code later, then run
   `./vm/up.sh --vscode`.

Run it again on an existing VM and the defaults are the VM's current choices: press Enter three times
and nothing changes. A new size resizes the VM (it restarts; your labs and progress are kept).

Every answer can also be given as an option, and the installer asks nothing when options answer every
question, when you pass `--yes` (every default), or when it doesn't run in a terminal:

| Option (macOS, Linux) | Windows | |
|---|---|---|
| `--size S\|M\|L\|XL\|XXL` (or `PYITE_SIZE=L`) | `-Size L` | the VM's size |
| `--no-srlinux` (or `PYITE_NO_SRLINUX=1`) | `-NoSrLinux` | FRR only |
| `--with-srlinux` | `-WithSrLinux` | Mixed: put SR Linux back |
| `--vscode` / `--no-vscode` | `-VsCode` / `-NoVsCode` | the VS Code extension, or not |
| `--yes` | `-Yes` | every default, no questions |
| `--dry-run` | `-DryRun` | ask as usual, show what it would do, change nothing |

Without a terminal and without `--yes`, a missing size takes the default, SR Linux stays as it is, and the
VS Code extension is left alone.

### FRR only, sizes and updates

SR Linux is downloaded from Nokia's public registry under Nokia's terms for learning use; see
[THIRD_PARTY.md](THIRD_PARTY.md). To leave it out and run FRR only (fully open source, no
SR Linux download; labs are listed in their FRR versions, and the one lab without an FRR version is
hidden):

- Answer **2) FRR only** to the installer's *Lab versions* question, or pass `--no-srlinux`
  (`PYITE_NO_SRLINUX=1 ./vm/up.sh` works too; on Windows, `-NoSrLinux`).
- An existing install made without the installer: `sudo bash /pyite/scripts/install.sh --no-srlinux`
  inside the VM (`--with-srlinux` puts it back).

The choice is kept in `/etc/pyite/settings.yaml` in the VM, so a plain re-run doesn't change it. On an
FRR-only install, **Aa ▸ Lab versions** in the web UI shows *FRR only* 🔒 with the exact command that
puts SR Linux back: run the installer again (for example `cd ~/pyite && ./vm/up.sh`) and choose
**1) Mixed**, which downloads the SR Linux image. Switching an existing VM to FRR only leaves the image
in the VM; the installer prints the `docker image rm` command that frees its 2.3 GB.

On macOS and Linux, `vm/up.sh` mounts the PYITE folder at `/pyite` in the VM (read-only, except `labs/`,
`packs/`, `reviews/` and `.run/`) and runs [scripts/install.sh](../scripts/install.sh): Docker,
containerlab, tshark, Edgeshark, the PYITE images (FRR, hosts, Linux servers on Debian and AlmaLinux,
telephony, Docker and Kubernetes nodes) and the SR Linux image. Pick a size with
`./vm/up.sh --size L` (or `PYITE_SIZE=L`). Running it again with another size resizes the VM (it
restarts; labs and progress are kept). On Windows, pass `-Size` when you create the VM; to resize one,
`up.ps1 -Size` prints the `multipass` commands to run. By hand, pick the size with `--cpus` and
`--memory` when you create the VM (S: 4 and 8G, M: 8 and 16G, L: 12 and 24G).

To update on macOS and Linux, `git pull` in the PYITE folder, then run `./vm/up.sh` again. On Windows,
run `up.ps1` again (by hand: `sudo git -C /pyite pull`, then `sudo bash /pyite/scripts/install.sh`
in the VM).

Each release pins what goes into the lab images (base images by digest, packages at the versions the
release was tested with, downloads by checksum), so a build installs the same software every time. Each
image's build ends with a check against its `images/<name>/lock.txt`. If a build stops with
`pyite-lockcheck: ... differs from its lock file`, a package source changed after the release: please
report it as a [GitHub issue](https://github.com/Meetostikku/pyite/issues) with the lines it printed,
rather than editing the lock file.

### Use it from another computer

The UI has no login of its own and runs lab commands as root, so it never listens on your network. To use
it from another computer, tunnel to it over SSH from that computer (the PYITE computer needs an SSH
server: built into macOS and Linux, *OpenSSH Server* in Windows' optional features):

```bash
ssh -N -L 8081:localhost:8080 you@pyite-computer
```

Then open <http://localhost:8081>. For a Windows PYITE computer, tunnel to the VM's name instead:
`-L 8081:pyite.mshome.net:8080`. [SECURITY.md](SECURITY.md) describes the security model.

### Use it from VS Code

Install PYITE's own VS Code extension: download `pyite.vsix` from the
[Nightly build](https://github.com/Meetostikku/pyite/releases/tag/nightly) and run
`code --install-extension pyite.vsix`. In VS Code, open the PYITE view, **Discover servers** (it finds the
Lima VM, `lima-pyite`), **Connect**, and click a lab: its topology, workbook, checks, captures, tests and
node terminals open in VS Code, on the same server as the web UI. On Windows, add the server by its URL,
`http://pyite.mshome.net:8080`. The user guide shows each task in the browser and in VS Code:
[Working in VS Code](USER_GUIDE.md#working-in-vs-code); the details are in [VSCODE.md](VSCODE.md).

Every lab is also a plain containerlab file, so the containerlab extension, connected to the VM over
*Remote - SSH*, can deploy and draw it too: [VSCODE.md](VSCODE.md#set-it-up).

## Command line

Everything in the UI also works from `labctl`, inside the VM (`limactl shell pyite` on macOS and
Linux, `multipass shell pyite` on Windows). Commands that change a lab ask for `sudo` themselves. It's
handy for scripting and for lab authors:

| Command | Does |
|---|---|
| `labctl list` · `show <lab>` · `status` | list labs, print a lab's workbook, show running labs and their container names |
| `labctl start <lab>` · `next` · `stop` · `reset` | run labs and series (`start --solved`, `--at N` for a series). Other running labs keep running; when the VM is short of memory, `start` names the labs it would stop and asks (`--stop-others` stops them, `--keep-others` starts anyway; `--exclusive` stops every other lab first). `start` ends with a `containers: nf-…-{r1,r2,…}` line; `start --json` prints one JSON line for scripts (`lab`, `containers`, `ready`, `bgp_converging`) and exits 0 only when the deploy succeeded |
| `labctl check <lab>` · `solve <lab>` | run the lab's checks, apply the reference solution |
| `labctl connect <lab> <node>` · `exec <lab> <node> <cmd>` | open a router's CLI, or run one command (`--shell` in the node's Linux shell, for `tcpdump` or `tc`; `--file <path>` or `--stdin` sends a multi-line block, such as SR Linux config, through one CLI session; `--lines` takes each argument as one line; `--timeout N`, default 60 s) |
| `labctl capture <lab> <node> <if>` · `link <lab> <node:if> down` | capture packets (or `-o file.pcap`; `--after <task>` applies the solution up to that task first and saves a pcap, `--during` captures while it's applied), pull a cable (`up` puts it back) |
| `labctl flows` · `traffic` | flows the capture sees (and write one into `lab.yaml` for the viewer), crafted traffic |
| `labctl validate` · `render` · `new` · `prompt` | lint labs, print the containerlab topology a start deploys, scaffold a lab, print a prompt that has an LLM draft one |
| `labctl clab <lab>` · `--write` · `--check` · `--migrate` | a lab's containerlab file (`<lab>.clab.yml`): print what labctl writes, write it again with its VS Code lab guide after you change configs or the workbook, say what differs, or move an old `topology:` out of lab.yaml |
| `labctl guide <lab>` | print a lab's workbook as a containerlab lab guide (`.clab.md`); `--write` writes it, with the canvas buttons, next to the lab's `.clab.yml` |
| `labctl agent` | keep PYITE's state right when labs are deployed or destroyed outside labctl (the VS Code extension, `containerlab deploy`) |
| `labctl export <lab or pack>` · `import <file or URL>` · `packs` | share labs as one file, add shared ones, list or remove packs |
| `labctl ui` | the web UI |

`labctl --help` lists everything, `labctl <command> --help` the options, and `labctl --version` prints the release.

