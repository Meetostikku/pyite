# Installing PYITE

PYITE runs in a Linux virtual machine (VM) of its own on your computer. **macOS is the supported
host** in 0.3.0. The **Linux** and **Windows 11** installers are **experimental**: they work, but have
had far less testing (see the notes under each). This page covers the requirements, the install on
each system, FRR-only installs, VM sizes, updates, using PYITE from another computer, uninstalling it,
and the `labctl` command line. When an install fails, see
[the FAQ](USER_GUIDE.md#when-the-install-fails).

## Requirements

| | |
|---|---|
| **OS** | macOS (supported). Experimental: Linux on x86_64 or arm64, and Windows 11 (Home or Pro) |
| **Memory** | 11 GB or more for the smallest VM (size S, 8 GB); 24 GB or more for the default size M (16 GB) |
| **Disk** | room for the VM's 60 GB virtual disk |
| **Virtualization** | turned on in the BIOS/UEFI (it usually is). On Linux, KVM; on Windows, the *Virtual Machine Platform* feature |
| **Network** | an Internet connection for the install, which downloads a few GB; none after it, except to stream the [lesson videos](USER_GUIDE.md#lesson-videos) (or download them once) |
| **Guest-VM labs** | fastest on an Apple M3 or later with macOS 15 or later (KVM inside the VM); see [Guest VMs](#guest-vms) |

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

Each lab shows its size: its measured peak from PYITE's lab test runs or, until it's measured, an
estimate from its nodes' images. An SR Linux router needs far more memory than an
FRR router: the size planner counts about 2.5 GB for each SR Linux node and under 200 MB for each FRR
router. In this release, by the planner's estimate:

- **Mixed:** almost every lab fits size S. The SR Linux data center labs (`datacenter`), three IS-IS
  levels labs and the three big labs need M.
- **FRR only:** every lab fits size S except the three big labs, which need M.

Most labs outside Networking use no SR Linux, so they are the same in both modes. A few do and have no
FRR version (most in Automation, Observability and Identity, plus `baseline-network-devices`):
*FRR only* hides them.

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
   It asks four questions and shows a summary to confirm ([the installer's questions](#the-installers-questions)).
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
   It asks the same four questions as on macOS ([the installer's questions](#the-installers-questions)).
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
   and run it again), points Multipass at Windows' own hypervisor, asks the same four questions as on
   macOS ([the installer's questions](#the-installers-questions)), creates the VM, installs PYITE in it
   from GitHub, and starts the web UI as a service. Options: `-Size S|M|L|XL|XXL`, `-NoSrLinux` (FRR
   only) or `-WithSrLinux`, `-Areas` / `-AddAreas` / `-DropAreas` ([image sets](#image-sets-areas)), `-VsCode` or `-NoVsCode`, `-Yes` (every default, no questions), `-DryRun`,
   `-Name` (another VM), `-Source` (install from a git bundle or another git URL). The VS Code extension
   is built inside the VM (in a Node.js container), so Windows needs no Node.js.
3. Open <http://localhost:8080> in your Windows browser, the same address as on macOS and Linux. The
   installer sets up a small relay, `vm\localhost.ps1`, that carries this computer's own ports 8080
   (the UI) and 8081 (lab web pages) to the VM; it listens only on the loopback address, starts when you
   sign in, and needs no administrator rights (`-NoLocalhost` skips it). The VM's own address,
   <http://pyite.mshome.net:8080>, works too. The VM's network is private to your computer: nothing
   else on your network can reach the UI.

#### With the Windows installer (.exe)

From the next release on, each [GitHub release](https://github.com/Meetostikku/pyite/releases) carries
`PYITE-Setup-<version>.exe`, which replaces step 2 above (Multipass is still step 1). It needs no
administrator rights: it puts the `pyite` command in your own folder (`%LOCALAPPDATA%\PYITE`) and on your
PATH, adds *PYITE* to the Start menu, and at the end opens a PowerShell window that runs the same setup
and asks the same questions. Later, `pyite update` updates PYITE, `pyite stop` and `pyite start` stop
and start the VM, and *Apps → Installed apps → PYITE → Uninstall* removes the command (the VM, with your
labs, stays until you delete it).

The installer isn't code-signed, so when you open it Windows may show a blue box, **Windows protected
your PC**, that names an unknown publisher. That is Windows' SmartScreen warning for any download it
doesn't know yet, not a problem found in the file. To go on, click **More info**, check that the file
name is `PYITE-Setup-<version>.exe`, then click **Run anyway**. To check the file first, compare its
SHA-256 (`Get-FileHash .\PYITE-Setup-<version>.exe` in PowerShell) with the `.sha256` file on the same
release page.

Run `up.ps1` again the same way any time to update PYITE (or `pyite update` with the .exe). `multipass stop pyite` frees the VM's memory;
`multipass start pyite` brings it, and the UI, back.

**Before you restart Windows, stop the VM:** `multipass stop pyite`. If Windows restarts while the VM is
running, Windows saves the VM's memory to a file, and Multipass (1.17.2) then can't start the VM. Its service
stops again at once, and every `multipass` command says `cannot connect to the multipass socket` (#1502). If
that happens, run the installer again: it deletes the saved file and starts Multipass, or prints the one
command to run as Administrator when it may not. The VM starts fresh, with its files kept, as after a power
cut. Or do it yourself in PowerShell as Administrator:
`Remove-Item C:\ProgramData\Multipass\data\hcs\vault\instances\pyite\*.SavedState.vmrs; Start-Service Multipass`.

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
5. Optional, for the same addresses as on macOS (lab web pages, sign-in labs): in Windows PowerShell
   (not as Administrator), get the relay from the VM and install it:
   ```powershell
   multipass transfer pyite:/pyite/vm/localhost.ps1 $env:TEMP\localhost.ps1
   ```
   ```powershell
   powershell -ExecutionPolicy Bypass -File $env:TEMP\localhost.ps1 -Install
   ```
   Then open <http://localhost:8080>. `-Uninstall` removes it.

Later, `multipass start pyite` and `multipass shell pyite` get you back in; `multipass stop pyite` frees
its memory.

### The installer's questions

`./vm/up.sh` (and `up.ps1` on Windows) asks four questions, each with a default you take with Enter:

```
PYITE setup

1. Machine size  [detected: 36 GB, 14 CPUs]
     S (8 GB)  M (16 GB)  L (24 GB)    (Enter = M):

2. Lab versions
     1) Mixed: FRR + Nokia SR Linux   (downloads about 0.7 GB, 2.3 GB on disk)
     2) FRR only: smaller. Labs run in their FRR versions; the labs without one are hidden
   Choose [1]:

3. VS Code extension
   VS Code found. Install the PYITE extension? [Y/n]

4. Areas: which lab images to install
         networking      2.8 GB  FRR routers and Linux hosts (every Networking lab) (always)
   *  1) linux           1.6 GB  Debian and AlmaLinux hosts (the Linux area, and the Linux nodes other areas use)
   *  2) automation      1.6 GB  Automation tools and NetBox (the Automation area)
   *  3) cybersecurity   0.3 GB  The web security labs' target application (the Cybersecurity area)
   *  4) telephony       0.1 GB  SIP phones and servers (the Telephony area)
   *  5) containers      0.7 GB  Docker Engine and Kubernetes (k3s) nodes
   *  6) vmguest         1.4 GB  Guest-VM nodes, a full AlmaLinux VM in a node (ADR-0019; its build downloads 0.5 GB)
   *  7) observability   0.4 GB  FRR with SNMP and the OpenTelemetry tracing tools (the Observability area)
   *  8) sase            0.5 GB  Squid, ClamAV, OpenZiti and Pomerium at a point of presence (the SD-WAN and SASE area's SSE labs)
      9) opensearch      3.4 GB  OpenSearch and its Dashboards (the hands-on OpenSearch log lab)
   * 10) identity        0.9 GB  Directory, Kerberos and single sign-on servers (the Identity area)
   Numbers to install, e.g. 1,3 (all = everything; Enter = everything except opensearch (3.4 GB, add with --areas/--add-areas opensearch)):

Summary: size M, Mixed, VS Code extension, areas: all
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
4. **Areas:** the [image sets](#image-sets-areas) to install. `*` marks the ones the VM has (a new VM: all
   but the optional `opensearch`, which you add by typing its number, or `all`).
   Type the numbers you want, separated by commas; Enter keeps the ones marked (a new VM: everything). SR Linux
   is question 2, so it isn't listed here.

5. **Lesson videos**, asked once the VM is ready and only while some reading lessons have videos: which
   areas' videos to download for offline use, each with its size. Enter downloads none; the videos then
   stream from the internet when you play them. Change it later with `pyite videos` ([below](#the-pyite-command)).

Run it again on an existing VM and the defaults are the VM's current choices: press Enter four times
and nothing changes. A new size resizes the VM (it restarts; your labs and progress are kept).

Every answer can also be given as an option, and the installer asks nothing when options answer every
question, when you pass `--yes` (every default), or when it doesn't run in a terminal:

| Option (macOS, Linux) | Windows | |
|---|---|---|
| `--size S\|M\|L\|XL\|XXL` (or `PYITE_SIZE=L`) | `-Size L` | the VM's size |
| `--no-srlinux` (or `PYITE_NO_SRLINUX=1`) | `-NoSrLinux` | FRR only |
| `--with-srlinux` | `-WithSrLinux` | Mixed: put SR Linux back |
| `--areas linux,automation` (or `PYITE_AREAS`) | `-Areas linux,automation` | only these [image sets](#image-sets-areas); default: all |
| `--add-areas containers` | `-AddAreas containers` | add image sets to an existing VM (no questions) |
| `--drop-areas telephony` | `-DropAreas telephony` | leave image sets out |
| `--vscode` / `--no-vscode` | `-VsCode` / `-NoVsCode` | the VS Code extension, or not |
| `--only-areas` | `-OnlyAreas` | an existing VM: ask question 4 alone; size, lab versions and VS Code stay as they are (`pyite areas`) |
| `--videos linux,automation` (`all`, `none`) | `-Videos linux,automation` | after the install, download these areas' lesson videos (question 5) |
| `--yes` | `-Yes` | every default, no questions (no video downloads) |
| `--dry-run` | `-DryRun` | ask as usual, show what it would do, change nothing |
| `--no-vmguest` (or `PYITE_VMGUEST=0`) / `--vmguest` | — | leave out the [guest-VM](#guest-vms) lab nodes, or put them back |
| `--no-nested` (or `PYITE_NO_NESTED=1`) | — | keep guest-VM nodes but never turn on nested virtualization |
| — | `-NoLocalhost` | don't set up the localhost relay; the UI is then at <http://pyite.mshome.net:8080> |

Without a terminal and without `--yes`, a missing size takes the default, SR Linux stays as it is, and the
VS Code extension is left alone.

### FRR only, sizes and updates

SR Linux is downloaded from Nokia's public registry under Nokia's terms for learning use; see
[THIRD_PARTY.md](THIRD_PARTY.md). To leave it out and run FRR only (fully open source, no
SR Linux download; labs are listed in their FRR versions, and the labs without an FRR version are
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
containerlab, tshark, Edgeshark, the PYITE images of the [image sets](#image-sets-areas) you chose, and the SR Linux image. Pick a size with
`./vm/up.sh --size L` (or `PYITE_SIZE=L`). Running it again with another size resizes the VM (it
restarts; labs and progress are kept). On Windows, pass `-Size` when you create the VM; to resize one,
`up.ps1 -Size` prints the `multipass` commands to run. By hand, pick the size with `--cpus` and
`--memory` when you create the VM (S: 4 and 8G, M: 8 and 16G, L: 12 and 24G).

To update on macOS and Linux, `git pull` in the PYITE folder, then run `./vm/up.sh` again. On Windows,
run `up.ps1` again (by hand: `sudo git -C /pyite pull`, then `sudo bash /pyite/scripts/install.sh`
in the VM).

Each release pins what goes into the lab images (base images by digest, packages at the versions the
release was tested with, downloads by checksum), so a build installs the same software every time. A
tagged release that lists its tested images in [prebuilt.yaml](../prebuilt.yaml) installs those instead
of building them: the installer, `pyite update` and `up.sh` / `up.ps1` pull each image from
`ghcr.io/meetostikku/pyite` by its digest, then check that it was built from the same files as your copy
of PYITE. The installer builds an image in the VM, as before, only when the image can't be pulled (no
internet, or the registry doesn't have it), when your copy's files differ from the release's (a git
checkout newer than the tag), or when you set `PYITE_BUILD_IMAGES=1`. No release lists prebuilt images
yet, so for now every install builds them. Each image's build ends with a check against its
`images/<name>/lock.txt`. If a build stops with
`pyite-lockcheck: ... differs from its lock file`, a package source changed after the release: please
report it as a [GitHub issue](https://github.com/Meetostikku/pyite/issues) with the lines it printed,
rather than editing the lock file.

### Image sets (areas)

The lab images come in sets, one or two per subject area (`sets:` in [images.yaml](../images.yaml)). The
install builds and downloads every set but the optional `opensearch` unless you choose; then it builds only the sets you name, so a smaller
disk or a slow connection doesn't have to carry areas you won't use. The sizes are the disk each set's own
images take (measured Dec 23, 2026):

| Set | For | Disk |
|---|---|---|
| `networking` | FRR routers and Linux hosts: every Networking lab. Always installed | 2.8 GB |
| `srlinux` | Nokia SR Linux routers (leaving it out is [FRR only](#frr-only-sizes-and-updates)) | 2.3 GB |
| `linux` | Debian and AlmaLinux hosts: the Linux area, and Linux nodes in other areas | 1.6 GB |
| `automation` | Automation tools and NetBox (brings in `linux`) | 1.6 GB |
| `cybersecurity` | The web security labs' target application (brings in `linux`) | 0.3 GB |
| `telephony` | SIP phones and servers | 0.1 GB |
| `containers` | Docker Engine and Kubernetes (k3s) nodes | 0.7 GB |
| `vmguest` | [Guest VMs](#guest-vms) | 1.4 GB |
| `observability` | FRR with SNMP, for the Observability area's SNMP labs, and the OpenTelemetry tracing tools (`pyite/otel`) for its tracing labs | 0.4 GB |
| `sase` | Squid, ClamAV (EICAR test signature only), OpenZiti and Pomerium, for the SD-WAN and SASE area's security service edge labs (brings in `linux`, and `identity` for the Keycloak identity provider of `sse-pop-ztna-proxy`) | 0.5 GB |
| `identity` | Directory, Kerberos and single sign-on servers (OpenLDAP, Samba, Keycloak), for the Identity area (brings in `linux`) | 0.9 GB |
| `opensearch` | OpenSearch and OpenSearch Dashboards, for the hands-on OpenSearch log lab. **Optional:** left out unless you add it (`--add-areas opensearch`); its lab is greyed until then | 3.4 GB |

- **Choose at install:** `./vm/up.sh --areas linux,automation` (Windows: `up.ps1 -Areas linux,automation`;
  in the VM by hand: `sudo bash /pyite/scripts/install.sh --areas linux,automation`). `networking` is always
  in, and a set brings in the sets it needs. `--areas all` is everything, `opensearch` included. Some area ids work
  too (`infrastructure` for `linux`, `voip` for `telephony`, `kubernetes` for `containers`, `sdwan` for
  `sase`). Two areas have no set of their own: Cloud networking uses `automation`, and IT operations uses
  `automation` and `linux`.
- **Add a set later:** `./vm/up.sh --add-areas containers` (Windows: `-AddAreas containers`). It asks
  nothing and only builds or downloads the new images; the VM, your labs and progress stay as they are.
- **Choose again, with the questions:** `pyite areas` ([the pyite command](#the-pyite-command)) asks question 4
  alone (`./vm/up.sh --only-areas`).
- **Leave a set out:** `./vm/up.sh --drop-areas telephony`. Its images stay on disk until you remove them
  (`limactl shell pyite docker image rm pyite/voip:latest`).

The choice is kept in `/etc/pyite/settings.yaml` (`sets_off:`, and `sets_on:` for an optional set you added), so a plain re-run or an update doesn't change
it; `sudo python3 /pyite/scripts/pyite-settings.py /etc/pyite/settings.yaml` shows it. SR Linux and guest VMs
keep their own options too: `--no-srlinux` is `--drop-areas srlinux`, and `--no-vmguest` is
`--drop-areas vmguest`.

A lab that needs a set this install leaves out is still listed, greyed, and its workbook can be read; it
doesn't start, and it says which set it needs and the command that adds it. `labctl list` marks it
`[not installed: telephony]`.

### Guest VMs

A few labs run a full Linux virtual machine inside a lab node (node kind `vm`, image `pyite/vmguest`,
ADR-0019): an AlmaLinux 9.9 server with its own kernel, for SELinux and other
things a container on the VM's kernel can't show. The install builds the image and downloads AlmaLinux's
cloud image for it once (about 0.5 GB, checked by its sha256); labs never download anything. To leave them
out, run `./vm/up.sh --no-vmguest` (or `PYITE_VMGUEST=0`; in the VM by hand:
`sudo bash /pyite/scripts/install.sh --no-vmguest`): the image isn't built, nested virtualization isn't
touched, and labs with a `vm` node are greyed: listed with *not installed*, readable, not startable.
`./vm/up.sh --vmguest` (in the VM: `install.sh --with-vmguest`) puts them back. This is the `vmguest`
[image set](#image-sets-areas): `--drop-areas vmguest` and `--add-areas vmguest` do the same.

The guest boots fastest with KVM inside the PYITE VM, which needs Lima's *nested virtualization*. Lima has it
on Apple M3 or later with macOS 15 or later, and `vm/up.sh` turns it on there:

- A **new VM** gets it when it is created.
- An **existing VM** needs one restart to get it. `up.sh` does that and says so: "Turning on guest VMs (nested
  virtualization) in pyite: the VM restarts and running labs stop." Labs and progress are kept. In a terminal
  the summary lists it first, so you can say no. `--no-nested` (or `PYITE_NO_NESTED=1`) never turns it on.
- If the VM doesn't start with it, `up.sh` takes it out again and starts the VM without it.

Everywhere else (Apple M1 and M2, Intel Macs, Linux arm64 hosts, Windows) the guest runs in QEMU's
software emulation: it boots in about 1–2 minutes instead of about 25 s, and uses more CPU and memory. The
labs still work; the lab start says so ("booting the guest in software emulation"), and the node's **Guest**
view shows `accelerator: tcg`. On a Linux x86_64 host whose KVM module has nested virtualization on (the
default on recent kernels), the VM already has KVM.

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
`http://localhost:8080` (`http://pyite.mshome.net:8080` with `-NoLocalhost`). The user guide shows each task in the browser and in VS Code:
[Working in VS Code](USER_GUIDE.md#working-in-vs-code); the details are in [VSCODE.md](VSCODE.md).

Every lab is also a plain containerlab file, so the containerlab extension, connected to the VM over
*Remote - SSH*, can deploy and draw it too: [VSCODE.md](VSCODE.md#set-it-up).

## Uninstall

Everything PYITE runs lives in its VM, so removing PYITE is removing the VM and, on macOS and Linux, the
PYITE folder. Your progress goes with them: it's kept in the PYITE folder's `.run/` (macOS, Linux) or in
the VM (Windows). Nothing else on your computer was changed, apart from the tools listed below.

**macOS**

1. Delete the VM and its disk: `limactl stop pyite`, then `limactl delete pyite`.
2. Delete the PYITE folder: `rm -rf ~/pyite` (or wherever you cloned it).
3. If you installed the VS Code extension: `code --uninstall-extension pyite.pyite`.
4. Only if nothing else uses it: `brew uninstall lima`.

**Linux**

1. Delete the VM and its disk: `limactl stop pyite`, then `limactl delete pyite`.
2. Delete the PYITE folder: `rm -rf ~/pyite`.
3. If you installed the VS Code extension: `code --uninstall-extension pyite.pyite`.
4. Only if nothing else uses them: the installer added QEMU with `apt` (remove it with `apt` as usual) and,
   if Lima was missing, unpacked Lima's release archive into `/usr/local` (`limactl` and its companions in
   `/usr/local/bin`, and `/usr/local/share/lima`). If you added yourself to the group that owns
   `/dev/kvm` for PYITE, that is harmless to keep.

**Windows 11**

1. Delete the VM: `multipass delete pyite`, then `multipass purge` (this frees its disk).
2. If you installed the VS Code extension: `code --uninstall-extension pyite.pyite`, and delete
   `pyite.vsix` from your temporary folder (`%TEMP%`).
3. Delete the `up.ps1` you downloaded.
4. Only if nothing else uses them: uninstall Multipass from **Settings ▸ Apps**. The installer turned on
   *Virtual Machine Platform* and set Multipass to Windows' hypervisor (`multipass set local.driver=hcs`);
   other software (WSL 2, Windows Sandbox) uses that feature too, so leave it on unless you know nothing
   needs it.

To start again later, install as at the top of this page: a new VM starts with no labs running and no
learners.

### The pyite command

`packaging/pyite` wraps `vm/up.sh` on macOS and Linux in a few short commands. From a git checkout, link it
onto your `PATH` once (`ln -s ~/pyite/packaging/pyite ~/.local/bin/pyite`, or type `./packaging/pyite`):

| Command | Does |
|---|---|
| `pyite up` | set up the VM, or start it and re-run the installer (takes every `vm/up.sh` option: `pyite up --size L`) |
| `pyite start` · `pyite stop` | start the VM as it is, or stop it to free its memory (labs and progress are kept) |
| `pyite update` | `git pull`, then `pyite up` |
| `pyite areas` | choose the [image sets](#image-sets-areas) again, with question 4 alone; `pyite areas add linux` and `pyite areas drop telephony` ask nothing |
| `pyite videos` | the lesson videos by area, with their sizes and what is downloaded; it asks which areas to download. `pyite videos get linux` (or `all`) downloads them, `pyite videos rm linux` deletes them |
| `pyite open` · `status` · `version` | open the web UI, show the VM, print the release |

Downloaded videos are checked by their sha256 and kept in `.run/videos/` in the PYITE folder; they play with
no internet. In the VM, `labctl videos` does the same (`labctl videos list`, `get <area>`, `rm <area>`).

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
| `labctl move <lab> <module>` · `move <module> <area>` | move a lesson or series to another module (it keeps its id; `--rename` takes the new one), or a module to another area, with everything that names it; `--dry-run` prints what would change |
| `labctl videos` · `videos get <area>` · `videos rm <area>` | lesson videos by area: list them with their sizes, download them for offline use (checked by sha256), delete them |
| `labctl export <lab or pack>` · `import <file or URL>` · `packs` | share labs as one file, add shared ones, list or remove packs |
| `labctl ui` | the web UI |

`labctl --help` lists everything, `labctl <command> --help` the options, and `labctl --version` prints the release and the commit.

