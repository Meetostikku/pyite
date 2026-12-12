# Installing PYITE

PYITE runs in a Linux virtual machine (VM) of its own on your computer. **macOS is the supported
host** in 0.1.0. The **Linux** and **Windows 11** installers are **experimental**: they work, but have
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
| **Network** | an Internet connection for the install, which downloads a few GB |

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
[THIRD_PARTY.md](THIRD_PARTY.md). To leave it out and run FRR only (fully open source, no
SR Linux download; labs are listed in their FRR versions, and the one lab without an FRR version is
hidden):

- macOS and Linux: create the VM with `PYITE_NO_SRLINUX=1 ./vm/up.sh`.
- Windows: `powershell -ExecutionPolicy Bypass -File .\up.ps1 -NoSrLinux`.
- An existing install: `sudo bash /pyite/scripts/install.sh --no-srlinux` inside the VM
  (`--with-srlinux` puts it back).

The choice is kept in `/etc/pyite/settings.yaml` in the VM, so a plain re-run doesn't change it.

On macOS and Linux, `vm/up.sh` mounts the PYITE folder at `/pyite` in the VM (read-only, except `labs/`,
`packs/`, `reviews/` and `.run/`) and runs [scripts/install.sh](../scripts/install.sh): Docker,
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
`-L 8081:pyite.mshome.net:8080`. [SECURITY.md](SECURITY.md) describes the security model.

## Command line

Everything in the UI also works from `labctl`, inside the VM (`limactl shell pyite` on macOS and
Linux, `multipass shell pyite` on Windows). Commands that change a lab ask for `sudo` themselves. It's
handy for scripting and for lab authors:

| Command | Does |
|---|---|
| `labctl list` · `show <lab>` · `status` | list labs, print a lab's workbook, show running labs and their container names |
| `labctl start <lab>` · `next` · `stop` · `reset` | run labs and series (`start --solved`, `--at N` for a series; other running labs keep running unless the VM is short of memory, when `start` stops some and names them; `--exclusive` stops them all). `start` ends with a `containers: nf-…-{r1,r2,…}` line; `start --json` prints one JSON line for scripts (`lab`, `containers`, `ready`, `bgp_converging`) and exits 0 only when the deploy succeeded |
| `labctl check <lab>` · `solve <lab>` | run the lab's checks, apply the reference solution |
| `labctl connect <lab> <node>` · `exec <lab> <node> <cmd>` | open a router's CLI, or run one command (`--shell` in the node's Linux shell, for `tcpdump` or `tc`; `--file <path>` or `--stdin` sends a multi-line block, such as SR Linux config, through one CLI session; `--lines` takes each argument as one line; `--timeout N`, default 60 s) |
| `labctl capture <lab> <node> <if>` · `link <lab> <node:if> down` | capture packets (or `-o file.pcap`; `--after <task>` applies the solution up to that task first and saves a pcap, `--during` captures while it's applied), pull a cable (`up` puts it back) |
| `labctl flows` · `traffic` | flows the capture sees (and write one into `lab.yaml` for the viewer), crafted traffic |
| `labctl validate` · `render` · `new` · `prompt` | lint labs, print the generated containerlab topology, scaffold a lab, print a prompt that has an LLM draft one |
| `labctl export <lab or pack>` · `import <file or URL>` · `packs` | share labs as one file, add shared ones, list or remove packs |
| `labctl ui` | the web UI |

`labctl --help` lists everything, `labctl <command> --help` the options, and `labctl --version` prints the release.

