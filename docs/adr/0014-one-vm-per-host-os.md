# ADR-0014: One PYITE VM on every host OS, made with that OS's least-effort VM tool

- Status: Accepted
- Date: 2026-12-01

## Context
ADR-0003 puts labs in one Linux VM, but only macOS (Lima) was supported. Learners also use Windows and
Linux. Labs need a full Linux kernel (MPLS, VRF, SRv6, netem/cake, Open vSwitch), Docker and
containerlab. Testing on a Windows 11 Home laptop (P10, Nov 30 – Dec 1) turned up these facts:

- On a default Windows 11, Windows' own hypervisor is already running because Virtualization-Based
  Security (VBS) is on. VirtualBox then runs in a slow fallback mode, and Multipass 1.17 deprecated its
  VirtualBox driver.
- Multipass's `hcs` driver puts the VM on Windows' own hypervisor. It works on Windows 11 **Home** and
  Pro with VBS on, and needs one Windows feature (Virtual Machine Platform) plus one restart.
- The user's rule (Dec 1): PYITE must never ask learners to turn off a security feature.
- WSL2 runs Microsoft's kernel, which lacks modules PYITE loads (`linux-modules-extra` doesn't exist
  for it). It also shares one VM with every other WSL distro the user has.

## Decision
Every host OS runs PYITE in its own Ubuntu 24.04 VM, provisioned by the same `scripts/install.sh`. Each
OS uses the VM tool that asks the learner for the fewest steps:

| Host | VM tool | Learner's steps |
|---|---|---|
| macOS | Lima, `vz` | `brew install lima`, then `./vm/up.sh` |
| Linux | Lima, QEMU with KVM (the same `vm/pyite.yaml`) | `./vm/up.sh`: it installs QEMU and a checksummed Lima release if missing |
| Windows 11 Home or Pro | Multipass, `hcs` driver | Install Multipass, then run `vm\up.ps1` (it turns on Virtual Machine Platform if asked) |

- Linux uses a VM too, not a native install (user, Dec 1). The learner's machine stays untouched, and
  every OS gets the same isolation and the same tested environment.
- No security setting is changed on any OS. The setup tells the learner exactly what it turns on.
- No prebuilt VM image for the first release (user, Dec 1). A clone plus `install.sh` avoids
  redistributing SR Linux and keeps the download small.
- On Windows the UI is reached at `http://<vm>.mshome.net:8080`. The name is host-only (Hyper-V's
  Default Switch), and `PYITE_UI_HOSTS` adds it to the UI's request guard. Remote access from
  another computer is an SSH tunnel to the UI (README, "Use it from another computer").

## Alternatives considered
- **VirtualBox on Windows:** slow with VBS on, and deprecated in Multipass. Speed would mean asking
  learners to turn VBS off, which is ruled out.
- **WSL2:** missing kernel modules, a VM shared with the user's other distros, and global
  `.wslconfig` settings. It may be trialled later as an option, never as the default.
- **Native Linux install:** less isolation, and every distro becomes a support case.
- **Multipass on Linux:** its mounts can't be read-only, which breaks the read-only repo mount
  `vm/up.sh` relies on.

## Consequences
- Three entry scripts (`vm/up.sh` for macOS and Linux, `vm/up.ps1` for Windows) with one size table.
  `labctl/tests/test_sizes.py` checks both scripts against `resources.SIZES`.
- Measured on the Windows laptop: deploys run at Mac speed, and a 100-router FRR fabric fits in a 16 GB
  VM. The Linux path was tested Dec 6 in an Ubuntu 24.04 arm64 VM with nested KVM (on an Apple M3):
  from a clean copy, `./vm/up.sh` installed QEMU and Lima, made the VM (QEMU, 9p, read-only repo mount)
  and ran `install.sh` in about 9 minutes; every kernel item loaded, a FRR lab passed `test-labs.sh`,
  and the UI and Edgeshark answered on the host's localhost. Still to do in P13: a real x86_64 Linux
  machine, and a clean Windows install from GitHub.
- The VM clock on Windows starts in local time read as UTC, so `up.ps1` turns on NTP first.
- Supersedes the "Lima on macOS" scope of ADR-0003. The lab model itself is unchanged.
