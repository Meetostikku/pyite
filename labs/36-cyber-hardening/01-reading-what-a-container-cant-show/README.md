# What a container can't show: the kernel, boot and disk rules

## Before you start

- `baseline-primer`: rules, profiles, Open Vulnerability and Assessment Language (OVAL) checks, Common Platform Enumeration (CPE) platforms, and the result types—especially `notapplicable`.
- The Linux modules' lessons on the kernel and on namespaces help, but are not required.

## The problem: a whole-computer checklist on a container

`srv1`, the server in this module's labs, is a **container**. A container is a group of processes that gets its own filesystem, network, and process list, while still sharing the operating system kernel of the host machine.

For most rules in a Security Technical Implementation Guide (STIG), that difference does not matter. Secure Shell (SSH), passwords, user accounts, file permissions, and installed packages all belong to `srv1` alone.

However, a hardening baseline is written for a complete computer—one that boots, owns its kernel, and has its own disks. About a third of the STIG profile checks those layers. On `srv1`, the scanner either skips those rules or reports findings that describe the host rather than `srv1`.

This lesson walks through each of those rule families: what it checks on a real server, why `srv1` cannot satisfy it, and how both the scanner and you can tell. Every measurement below comes from `srv1` with `scap-security-guide` 0.1.82 and `oscap` 1.4.6, running on the lab's virtual machine (VM).

## What a container shares, and what it owns

The Linux kernel isolates containers using **namespaces**, which give processes separate views of specific resources. The `namespaces(7)` manual page lists eight types:

- `cgroup` (control groups, for resource limits)
- inter-process communication (IPC)
- `network` (interfaces, routes, and sockets)
- `mount` (filesystem mount points)
- Process Identifier (PID)
- `time` (system clocks)
- `user` (user and group IDs)
- Unix Time-Sharing (UTS, which holds the host name)

Anything outside those eight namespaces is shared with the host and with every other container on it.

```mermaid
flowchart TD
  K["One Linux kernel: the VM's"] --> H["The VM itself"]
  K --> S["srv1 (container)"]
  K --> W["ws1 (container)"]
  K --> O["Every other lab's containers"]
  S --> N1["Its own: files, processes, users, network namespace"]
  K --> G["Shared by all: kernel parameters, boot options, loaded modules, SELinux, audit, devices"]
```

On a normal server, three things always match: the kernel currently running in memory, the kernel driver files installed under `/lib/modules`, and the boot options the kernel exposes in the virtual file `/proc/cmdline`. On `srv1`, those three come from two different computers—the host VM's kernel is running, while `srv1`'s filesystem holds an AlmaLinux `kernel-core` package that never boots.

Running these three inspection commands on `srv1` makes that split visible right away:

```bash
uname -r
ls /lib/modules
cat /proc/cmdline
```

- `uname -r`: prints the release version of the kernel currently running (`-r` means kernel release).
- `ls /lib/modules`: lists the directories of loadable kernel drivers installed inside `srv1`'s filesystem.
- `cat /proc/cmdline`: prints the exact command line passed to the running kernel when it booted.

Here is the captured output from `srv1`:

```text
6.8.0-151-generic
6.12.0-264.25.1.el10_3.aarch64
BOOT_IMAGE=/vmlinuz-6.8.0-151-generic root=UUID=da3ec87b-… ro console=tty1 console=ttyAMA0
```

Look at what each line reveals:

- `6.8.0-151-generic` is the lab VM's Ubuntu kernel, not AlmaLinux.
- `6.12.0-264.25.1.el10_3.aarch64` is the AlmaLinux kernel from `srv1`'s `kernel-core` package, which is never booted.
- `BOOT_IMAGE=/vmlinuz-6.8.0-151-generic …` is the lab VM's own boot command line (pointing to the VM's root disk Universally Unique Identifier (UUID) and consoles).

Many STIG rules read these exact locations. On `srv1`, those checks end up inspecting the wrong computer.

```show
title: "Two kernels on srv1"
text: "Step through which kernel each kind of rule reads."
simplifies: "Shown for the lab's virtual machine; on a laptop running Docker Desktop the host kernel is a different one again."
stage:
  nodes:
    pkg: {at: [60, 50], icon: "📦", label: "kernel-core (files)"}
    run: {at: [60, 240], icon: "⚙", label: "running kernel (VM)"}
    scan: {at: [300, 140], icon: "🔍", label: "oscap on srv1"}
    res: {at: [500, 140], icon: "🧾", label: "results"}
  links:
    - pkg-scan
    - run-scan
    - scan-res
simulate:
  - caption: "Package and file rules read the image's files: the kernel-core package, /etc/modprobe.d, /etc/default/grub."
    send: [{from: pkg, to: scan, label: "files", color: "#1c7ed6"}]
  - caption: "Kernel parameter rules read /proc/sys, which shows the running kernel: the VM's, shared with every container."
    send: [{from: run, to: scan, label: "/proc/sys", color: "#c92a2a"}]
  - caption: "Both end up in srv1's results, side by side. Only the first kind describes srv1."
    send: [{from: scan, to: res, label: "mixed", color: "#868e96"}]
```

## How the content knows

The Security Content Automation Protocol (SCAP) Security Guide (SSG) tags rule groups with CPE platforms—small OVAL checks of their own (see `baseline-primer`). When a platform does not match, the scanner marks the rule `notapplicable`.

Here are the platforms that matter on `srv1`, read directly from the data stream:

| Platform | True when | Used for |
|---|---|---|
| `system_with_kernel` | a kernel package is installed | the audit and boot loader groups |
| `not_bootc_and_not_container` | the system isn't a container and isn't a bootable container image (bootc) | the partition group |
| `machine` | the system is a physical or virtual machine, not a container | rules that need hardware or boot |
| `package_audit`, `grub2`, `package_gdm` | that package is installed | audit rules, boot loader rules, desktop rules |

To detect a container, SSG looks for the marker files container engines create: `/.dockerenv` for Docker, and `/run/.containerenv` for Podman. `srv1` has `/.dockerenv`.

Measured on `srv1`, the 186 `notapplicable` results from a full STIG scan break down like this:

| Family | Rules | Why it doesn't apply on `srv1` |
|---|---|---|
| audit rules and `auditd` settings | 86 | the `audit` package isn't installed (and see below) |
| partitions and mount options | 33 | `srv1` is a container |
| desktop settings (`dconf`) | 17 | no graphical login installed |
| boot loader (GRand Unified Bootloader (GRUB) 2) | 9 | no boot loader installed: a container doesn't boot |
| others | 41 | each for its own reason: no wireless, no smart cards, no Trivial File Transfer Protocol (TFTP) server… |

An honest `notapplicable`—like desktop rules on a headless server—is good news. A `notapplicable` caused by a missing required package, like the audit rules, is a warning sign. On a real server, the STIG requires the `audit` package, so all 86 rules would be evaluated.

## Kernel parameters: two kinds

The Linux kernel exposes tunable settings as files under `/proc/sys`, managed with `sysctl`. The STIG profile checks dozens of them. On `srv1`, 30 failed in the first scan: 22 under `net.`, 7 under `kernel.`, and 1 under `crypto.`.

Not all kernel parameters behave the same way inside a container:

- **Network parameters (`net.*`)** are isolated per network namespace (`network_namespaces(7)` specifically isolates files under `/proc/sys/net`). Changing `net.ipv4.conf.all.accept_redirects` affects `srv1` alone.
- **Global kernel parameters (`kernel.*`)** have one shared value for the entire host kernel. Examples that failed on `srv1` include `kernel.dmesg_restrict`, `kernel.kexec_load_disabled`, `kernel.perf_event_paranoid`, `kernel.randomize_va_space`, `kernel.unprivileged_bpf_disabled`, and `kernel.yama.ptrace_scope`. Changing one from `srv1` would alter the VM and every container on it.

To prevent that, the lab mounts `/proc/sys` read-only on `srv1`, except for `/proc/sys/net`. Running `sysctl -w kernel.…` (where `-w` writes a new value to a live kernel parameter) fails on `srv1` with "permission denied", while network parameters work normally. The `kernel.` values `srv1` reads belong to the host VM and vary by machine, so this module never grades on them.

On a real server, a kernel parameter rule usually checks two places: the live running value and a config file in `/etc/sysctl.d` that re-applies it at boot. Both matter. A file without the live value waits until the next reboot, while a live value without the file disappears on the next reboot.

```show
title: "Which kernel parameters belong to srv1?"
text: "Step through two sysctl writes from srv1. Each line shows what a write from srv1 would reach."
simplifies: "The read-only /proc/sys (all but /proc/sys/net) is this lab's own guard; a default container engine setup may be stricter or looser."
stage:
  nodes:
    srv1: {at: [60, 140], icon: "🖥", label: "srv1"}
    netns: {at: [300, 40], icon: "🌐", label: "srv1's network namespace"}
    kern: {at: [300, 240], icon: "⚙", label: "the VM's kernel"}
    others: {at: [540, 240], icon: "📦", label: "VM and all containers"}
  links:
    - srv1-netns
    - srv1-kern
    - kern-others
simulate:
  - caption: "net.ipv4.conf.all.accept_redirects=0 is a net.* parameter. Each network namespace has its own copy, so the write lands in srv1's namespace only. Allowed, and it changes srv1 alone."
    send: [{from: srv1, to: netns, label: "net.* write", color: "#2b8a3e"}]
    ports: {netns:srv1: {text: "srv1 only", tone: ok}}
  - caption: "kernel.dmesg_restrict=1 is a kernel.* parameter. There is only one copy, in the one kernel that the VM and every container run on."
    ports: {kern:others: {text: "one shared value", tone: warn}}
  - caption: "A write from srv1 would change it for all of them, so the lab mounts /proc/sys read-only except /proc/sys/net. sysctl -w fails with permission denied."
    send: [{from: srv1, to: kern, label: "kernel.* write", color: "#c92a2a", drop: "permission denied"}]
  - caption: "So on srv1 the net.* rules are srv1's own to fix and to score, while kernel.* values belong to the VM and are never graded here. On a real server, which owns its kernel, both kinds would be that server's, and both would be fixed there."
```

## Boot options and the boot loader

When a physical or virtual server powers on, its **boot loader** (such as GRUB 2) loads the Linux kernel into memory and passes it a line of startup options. Some hardening settings must take effect from that very first instruction. Six of the STIG profile's nine boot-loader rules check kernel command-line arguments:

- `audit=1` (start auditing at boot, buffering events until the audit daemon starts) and `audit_backlog_limit`
- `page_poison` and `init_on_free` (wipe freed memory pages)
- `pti=on` and `vsyscall=none` (kernel memory isolation)

The remaining boot-loader rules require a boot-loader password so nobody at the console can alter those options. On a real server, the scanner checks both the boot loader's configuration files and the live command line in `/proc/cmdline`.

A container never boots. The container engine starts its first process on a host kernel that already booted with the host's options. Because `srv1` has no boot-loader package, all nine rules come back `notapplicable`.

## FIPS mode

The **Federal Information Processing Standards (FIPS)**—specifically FIPS 140-3—define how cryptographic modules are tested and validated. A server in FIPS mode restricts its cryptography to validated modules and approved algorithms.

The STIG rule `sysctl_crypto_fips_enabled` (`RHEL-10-000500`, high) reads `/proc/sys/crypto/fips_enabled`. The kernel sets that file when booted with `fips=1` on its command line (documented in the kernel's parameter guide). The system crypto policy tool, `update-crypto-policies`, then aligns user-space libraries to match.

On `srv1`, `/proc/sys/crypto/fips_enabled` does not exist. The lab VM's kernel was built without FIPS mode, so it has no `/proc/sys/crypto` directory either. Even on a host that supports FIPS, it is enabled at kernel boot, so only the host can turn it on.

That is why lab `baseline-scan-deviations` records `sysctl_crypto_fips_enabled` as a deviation. By contrast, `configure_crypto_policy` only edits files that `srv1` owns, so you can fix it inside the container.

## SELinux

**Security-Enhanced Linux (SELinux)** is a **Linux Security Module (LSM)**. It loads a security policy into the kernel that controls what every process may touch, on top of standard file permissions.

The STIG requires SELinux in enforcing mode with the targeted policy (`selinux_state`, `RHEL-10-700420`, high, and `selinux_policytype`). Those rules check `/etc/selinux/config` and the kernel's live state in `/sys/fs/selinux`.

Because the policy lives in the kernel, there is only one per host. `/sys/fs/selinux` does not exist on `srv1`. The lab VM's kernel has SELinux compiled in but does not activate it: `/sys/kernel/security/lsm` lists `lockdown,capability,landlock,yama,apparmor`, meaning Ubuntu uses AppArmor instead. On a Red Hat-family host running SELinux, the host's policy labels each container's processes, and a container still cannot load a policy of its own.

## The audit system

The Linux audit system logs security-relevant events—logins, privilege changes, and edits to sensitive files—along with who performed them. The rules live in the kernel: `auditctl(8)` configures kernel auditing options and loads rules, while the `auditd` daemon writes the kernel's event stream to `/var/log/audit/audit.log`.

The STIG profile contains dozens of audit rules. They cover the audit package, the service, the list of events to record, and daemon settings such as what to do when the disk fills or where to forward logs.

On `srv1`, the `audit` package is not installed, so 86 rules are `notapplicable` and `package_audit_installed` fails. Installing the package would not help. Kernel audit rules belong to the shared host kernel, and in this course's container trials (module 35), `auditctl` returns "Operation not permitted" even in a privileged container. On a real server, however, this family is a centerpiece of any STIG review, because the audit log proves the other controls were respected.

## Kernel modules

A **kernel module** is a piece of driver or protocol code that the Linux kernel can load on demand without rebooting. The STIG disables optional modules a server does not need. Five failed on `srv1`:

- Bluetooth
- Controller Area Network (CAN) bus
- Stream Control Transmission Protocol (SCTP)
- Transparent Inter-Process Communication (TIPC)
- Universal Serial Bus (USB) storage

Each rule checks `/etc/modprobe.d` for two lines: `install NAME /bin/false` (run `/bin/false` instead of loading the module) and `blacklist NAME` (prevent automatic loading).

This rule family is a trap in a container, because you can make it **pass**. On `srv1`, adding those two lines for `sctp` turns `kernel_module_sctp_disabled` green. Yet modules are loaded by the host's kernel, which never reads `srv1`'s `/etc/modprobe.d`. A `pass` only proves the file says what the check expects; you still have to know whether the running system actually reads that file.

## Partitions and mount options

The STIG requires separate filesystems for six directories: `/home`, `/tmp`, `/var`, `/var/log`, `/var/log/audit`, and `/var/tmp`. Separating them keeps a full log directory from halting the whole server and lets you apply tighter mount options to each one.

For example, mounting `/tmp` with `nodev` (no device files), `nosuid` (no set-user-ID programs), and `noexec` (no running executables) makes it much harder for an attacker to drop and run a tool there. The six partition rules and their mount-option rules inspect `/etc/fstab` and `/proc/self/mounts`.

A container's root filesystem (`/`) is different: it is a stack of image layers assembled by the container engine. On `srv1`, running `findmnt /` (where `findmnt` lists mounted filesystems and `/` asks specifically for the root mount) shows an `overlay` filesystem made of Docker layers, and `/tmp` has no separate mount. Because whoever launches the container controls its mounts, SSG marks these rules `notapplicable`. Containers achieve the same protection another way—through read-only root filesystems and volumes mounted with explicit options in the container definition.

## Devices and USB

USBGuard maintains an allow list of USB devices so an unknown flash drive is not trusted automatically (`package_usbguard_installed`, `RHEL-10-200560`). Physical USB ports belong to the host hardware, so USBGuard must run on the host. On `srv1`, the rule fails because the package is not installed, and a container is the wrong place to install it.

```show
title: "Why a rule misses on srv1"
text: "Step through where the STIG profile's rules end up on srv1, a container. Each line means 'ends up as'. Three of the four outcomes say nothing true about srv1."
simplifies: "Each outcome is shown with one or two example rules; the counts are from srv1's first scan, and a rule family can also hold rules that land elsewhere."
stage:
  nodes:
    rules: {at: [60, 150], icon: "📋", label: "STIG profile rules"}
    real: {at: [360, 30], icon: "🔵", label: "a real result for srv1"}
    na: {at: [360, 110], icon: "⚪", label: "skipped: notapplicable"}
    host: {at: [360, 190], icon: "🔴", label: "the host's value"}
    empty: {at: [360, 270], icon: "🟢", label: "passes, changes nothing"}
  links:
    - rules-real
    - rules-na
    - rules-host
    - rules-empty
tables:
  "on srv1's first scan":
    columns: [outcome, "example rules", "how many"]
    rows: []
simulate:
  - caption: "Most rules check what srv1 owns: SSH, accounts, files, packages, and net.* parameters in its own network namespace. Their pass or fail is really about srv1, and fixing them helps."
    send: [{from: rules, to: real, label: "srv1's own", color: "#1c7ed6"}]
    tables: {"on srv1's first scan": {set: [["a real result", "net.* parameters, configure_crypto_policy", "22 net.* failures, among many others"]]}}
  - caption: "The content's platforms skip rules for things a container doesn't have, such as audit, partitions and a boot loader. The scanner marks them notapplicable, which says nothing about whether the host is safe."
    send: [{from: rules, to: na, label: "skipped", color: "#868e96"}]
    tables: {"on srv1's first scan": {set: [["notapplicable", "audit (86), partitions (33), boot loader (9)", "186 in all"]]}}
  - caption: "Some rules read the shared kernel, so their result is the host VM's, not srv1's: kernel.* parameters, FIPS mode (validated cryptography only) and SELinux."
    send: [{from: rules, to: host, label: "host's value", color: "#c92a2a"}]
    tables: {"on srv1's first scan": {set: [["the host's value", "kernel.dmesg_restrict, sysctl_crypto_fips_enabled, selinux_state", "7 kernel.* failures, plus FIPS and SELinux"]]}}
  - caption: "Some can be made to pass by editing files that nothing on srv1 reads. Kernel module rules check /etc/modprobe.d, but modules are loaded by the host's kernel, which never reads srv1's copy."
    send: [{from: rules, to: empty, label: "files only", color: "#2b8a3e"}]
    tables: {"on srv1's first scan": {set: [["can pass, changes nothing", "kernel_module_sctp_disabled", "5 module rules failed"]]}}
  - caption: "Only the first outcome describes srv1. For the other three, the honest answer is to scan the host with the full STIG, and to record what can't be fixed inside a container as a deviation, with this lesson's evidence. Lab baseline-scan-deviations records four of them."
```

## Scanning the real thing

The rules above are designed for full machines, and OpenSCAP includes tools for scanning each target type. All of them ship in the `openscap-scanner` and `openscap-utils` packages on `srv1`:

| Tool | Scans |
|---|---|
| `oscap` | the system it runs on |
| `oscap-ssh` | a remote host over SSH, keeping content and results on your machine |
| `oscap-vm` | a virtual machine's disk image, or a running VM domain |
| `oscap-chroot` | a mounted filesystem, such as an offline disk |
| `oscap-podman` | a container image or running container, from the host |

For containerized workloads, an honest audit takes two scans:

- **Scan the image** from the host to check the packages, files, and settings shipped inside it.
- **Scan the host** with the full STIG to check the kernel, boot options, disks, and security modules that all containers share.

For platforms that run containers at scale, the Defense Information Systems Agency (DISA) also publishes a Container Platform Security Requirements Guide (SRG) and a Kubernetes STIG. Those cover the container engine, the orchestrator, and how containers are launched.

## Check your understanding

1. A container passes a network kernel-parameter check (a `net.*` setting under `/proc/sys/net`) after you change it inside the container. Does that change protect the host VM, the other containers, or only that container? Why?
2. A colleague says, "The container scan is green for kernel-module blacklisting, so SCTP is disabled." What would you check before agreeing?
3. Why does the content mark disk-partition rules `notapplicable` on a container, while it lets an SELinux enforcement rule run and fail?
4. FIPS mode cannot be enabled inside a container. Which part of a production environment would you scan to prove FIPS mode when running containerized workloads?
5. 86 audit rules are `notapplicable` because a package is missing. On a real server, what does that `notapplicable` hide?

## Where you'll see this

- `baseline-scan-first-scan`: the 186 `notapplicable` results and the `system_with_kernel` platform in a real scan.
- `baseline-scan-deviations`: four of these rules recorded as deviations, with the evidence from this lesson.
- `baseline-scan-remediate`: the playbook's `when: "kernel-core" in ansible_facts.packages`, using the same platform as a condition.
- `baseline-network-devices`: devices whose baseline is mostly about management access, not kernels.
- 39-cyber-logging: the audit trail as evidence, on systems that can keep one.

## Reference

- [namespaces(7)](https://man7.org/linux/man-pages/man7/namespaces.7.html): the eight namespace types (what a container shares).
- [network_namespaces(7)](https://man7.org/linux/man-pages/man7/network_namespaces.7.html): what a network namespace isolates, including files under `/proc/sys/net` (kernel parameters).
- [The Linux kernel's command-line parameters](https://docs.kernel.org/admin-guide/kernel-parameters.html): `audit=`, `fips=`, `init_on_free=`, `page_poison=`, `pti=`, `vsyscall=` (boot options, FIPS).
- [The Linux kernel's sysctl documentation for /proc/sys/kernel](https://docs.kernel.org/admin-guide/sysctl/kernel.html): `dmesg_restrict`, `kexec_load_disabled`, `perf_event_paranoid`, `randomize_va_space` (kernel parameters).
- [NIST FIPS 140-3](https://csrc.nist.gov/pubs/fips/140-3/final): security requirements for cryptographic modules (FIPS mode).
- [The Linux kernel's Linux Security Module documentation](https://docs.kernel.org/admin-guide/LSM/index.html): SELinux as a security module (SELinux).
- [auditctl(8)](https://man7.org/linux/man-pages/man8/auditctl.8.html) and [auditd(8)](https://man7.org/linux/man-pages/man8/auditd.8.html): kernel audit rules and the audit daemon (audit).
- [modprobe.d(5)](https://man7.org/linux/man-pages/man5/modprobe.d.5.html): `install` and `blacklist` (kernel modules).
- [mount(8)](https://man7.org/linux/man-pages/man8/mount.8.html): `nodev`, `nosuid`, `noexec` (partitions).
- [USBGuard](https://usbguard.github.io/): the device allow list (USB).
- [OpenSCAP User Manual](https://static.open-scap.org/openscap-1.3/oscap_user_manual.html): `oscap-ssh`, `oscap-vm`, `oscap-chroot`, and scanning containers (scanning the real thing).
- DISA, RHEL 10 STIG, Container Platform SRG, and Kubernetes STIG: the operating system baseline and container-platform baselines (scanning the real thing).
- SCAP Security Guide 0.1.82, `ssg-almalinux10-ds.xml` on `srv1`: the platforms, STIG IDs and severities, and every count and output above, measured on `srv1` (all sections).
