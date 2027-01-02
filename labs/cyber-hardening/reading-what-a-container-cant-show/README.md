# What a container can't show: the kernel, boot and disk rules

## Introduction

**What this lesson is about.** Lesson `baseline-primer` tells how the Security Content Automation Protocol (SCAP) came about: a hardening baseline is published once, as a machine-readable checklist, so that every scanner runs the same test. Those checklists are written for a whole computer, one that boots, owns its kernel and has its own disks. This lesson is about what happens when the system you scan is a **container** instead, as the server in this module's labs is.

**Where containers came from.** A **namespace** is the kernel feature that gives a group of processes its own view of one resource. Before namespaces, many things in Linux existed exactly once per machine: one list of processes, one set of mount points, one host name, one set of user IDs. To run several isolated groups of programs on one machine without a separate kernel for each, the kernel developers had to give each group its own copy of those global things. They did it one resource at a time, over about a decade, and one of the overall goals was to support containers ([Kerrisk, Namespaces in operation, part 1](https://lwn.net/Articles/531114/)). The next paragraph gives the order, and a card in "What a container shares, and what it owns" steps through it.

As Michael Kerrisk tells it in a 2013 article series, mount namespaces came first, in Linux 2.4.19 in 2002. Unix Time-Sharing (UTS, the host name) and inter-process communication (IPC) namespaces followed in 2.6.19, process IDs in 2.6.24, and network namespaces were largely complete by about 2.6.29. User namespaces took about five years, from 2.6.23 until they were completed in Linux 3.8. One of the overall goals, in his words, was to support the implementation of containers.

**The decision: isolate a container by wrapping chosen resources in namespaces, one type at a time, and keep a single shared kernel underneath.** That choice is exactly why this lesson exists. Whatever no namespace wraps is still one per machine, so a rule that reads it from inside a container reads the host.

**Where this lesson fits.** This is the second lesson of the module "Hardening to a baseline in practice", after `baseline-primer` and before the scan series that starts with `baseline-scan-first-scan`. It goes through each family of kernel, boot and disk rules: what the rule checks on a real server, why a container can't meet it, and how the scanner and you can tell. Lab `baseline-scan-deviations` later records four of these rules as deviations, with the evidence from this lesson.

## Before you start

- `baseline-primer`: rules, profiles, Open Vulnerability and Assessment Language (OVAL) checks, Common Platform Enumeration (CPE) platforms, and the result types—especially `notapplicable`.
- What a Security Technical Implementation Guide (STIG) is, from the compliance module: a published list of settings, each rule with an ID and a severity.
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
- `time` (the boot-time and monotonic clocks; the date itself is not separate)
- `user` (user and group IDs)
- Unix Time-Sharing (UTS, which holds the host name)

Anything outside those eight namespaces is shared with the host and with every other container on it.

<details class="deeper"><summary>Going deeper: namespaces, one resource at a time</summary>

The Introduction gives the order in which the namespace types arrived, from Michael Kerrisk's article series. The card steps through it.

```show
title: Linux namespaces, one resource at a time
text: Step through the kernel releases that gave containers their own copy of one global resource after another.
simplifies: "Six of today's eight namespace types; the cgroup and time namespaces came later and are left out. Kernel versions only, since the source gives a year for the first one alone."
stage:
  nodes:
    mnt: {at: [60, 20], icon: "📁", label: mount}
    uts: {at: [60, 150], icon: "🏷", label: host name (UTS)}
    ipc: {at: [60, 280], icon: "✉", label: IPC}
    pid: {at: [900, 20], icon: "#", label: process IDs}
    net: {at: [900, 150], icon: "🌐", label: network}
    user: {at: [900, 280], icon: "👤", label: user IDs}
    box: {at: [480, 150], kind: host, label: a container's processes}
    kernel: {at: [480, 320], kind: server, label: one kernel per machine}
  links: [mnt-box, uts-box, ipc-box, pid-box, net-box, user-box, {box-kernel: shared}]
start:
  links: {mnt:box: down, uts:box: down, ipc:box: down, pid:box: down, net:box: down, user:box: down}
tables:
  "namespace types":
    columns: [namespace, kernel]
    rows: []
simulate:
  - caption: "2002, Linux 2.4.19: mount namespaces are the first. A group of processes can have its own set of mount points (Kerrisk, LWN 2013)."
    links: {mnt:box: up}
    ports: {mnt:box: {text: "2.4.19 (2002)", tone: ok}}
    tables: {"namespace types": {set: [[mount, "2.4.19 (2002), the first"]]}}
  - caption: "Linux 2.6.19: the host name and inter-process communication each get a namespace (Kerrisk, LWN 2013)."
    links: {uts:box: up, ipc:box: up}
    ports: {uts:box: {text: "2.6.19", tone: ok}, ipc:box: {text: "2.6.19", tone: ok}}
    tables: {"namespace types": {set: [[host name (UTS), "2.6.19"], [IPC, "2.6.19"]]}}
  - caption: "Linux 2.6.24: process IDs. Network namespaces start here and are largely complete by about 2.6.29 (Kerrisk, LWN 2013)."
    links: {pid:box: up, net:box: up}
    ports: {pid:box: {text: "2.6.24", tone: ok}, net:box: {text: "2.6.24 → ~2.6.29", tone: ok}}
    tables: {"namespace types": {set: [[process IDs, "2.6.24"], [network, "2.6.24, largely done ~2.6.29"]]}}
  - caption: "User namespaces, started in 2.6.23, are completed in Linux 3.8. One goal of all this work was to support containers (Kerrisk, LWN 2013)."
    links: {user:box: up}
    ports: {user:box: {text: "2.6.23 → 3.8", tone: ok}}
    tables: {"namespace types": {set: [[user IDs, "2.6.23 to 3.8, about five years"]]}}
  - caption: "Every type wraps one resource. The kernel itself stays one per machine, so anything no namespace wraps is shared by every container on it (Kerrisk, LWN 2013)."
    ports: {kernel:box: {text: shared by all, tone: warn}}
```

</details>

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

```show
title: "srv1's 186 notapplicable results, one family at a time"
text: Step through why each family is skipped, and which skips are good news.
simplifies: "Family totals from the measured scan above; the 41 others are grouped."
scene:
  type: table
  from: "throwaway run of baseline-scan-first-scan on srv1, OpenSCAP 1.4.6, SSG 0.1.82"
tables:
  "notapplicable on srv1":
    columns: [family, rules, verdict]
    rows: []
simulate:
  - caption: "Desktop (dconf) rules: srv1 has no graphical login, which is also true of a real headless server. An honest skip."
    tables: {"notapplicable on srv1": {set: [["desktop (dconf)", "17", "honest"]]}}
    mark: {"notapplicable on srv1": {"desktop (dconf)": ok}}
  - caption: "Boot loader rules: a container never boots, so there is no GRUB to check. The host still has one."
    tables: {"notapplicable on srv1": {set: [["boot loader", "9", "check the host"]]}}
    mark: {"notapplicable on srv1": {"boot loader": warn}}
  - caption: "Partitions and mount options: the container engine decides srv1's mounts."
    tables: {"notapplicable on srv1": {set: [["partitions, mounts", "33", "check the host"]]}}
    mark: {"notapplicable on srv1": {"partitions, mounts": warn}}
  - caption: "Audit rules: skipped because the audit package is missing, a package a real server must have. This skip is a warning sign, not good news."
    tables: {"notapplicable on srv1": {set: [["audit, auditd", "86", "warning sign"]]}}
    mark: {"notapplicable on srv1": {"audit, auditd": bad}}
  - caption: "The other 41 each have their own reason, such as no wireless, no smart cards, no TFTP server. Each still deserves a look before a report calls it fine."
    tables: {"notapplicable on srv1": {set: [["others", "41", "one by one"]]}}
```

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

```show
title: "Why boot options are out of a container's reach"
text: Step through a server's boot and a container's start, and see where the STIG's boot options are read.
simplifies: "Two of the six command-line options are named; a boot-loader password protects them on a real server."
scene:
  type: lanes
  from: "SSG 0.1.82 boot-loader rules; /proc/cmdline as captured on srv1"
  lanes: [{server: a real server}, {srv1: srv1}]
  slots: [{power: power on}, {grub: boot loader}, {kernel: kernel starts}, {proc: /proc/cmdline}]
simulate:
  - caption: "A real server powers on, and GRUB 2 passes the kernel its options, such as audit=1 and pti=on. The scanner checks GRUB's files and the live /proc/cmdline."
    pins: {now: grub}
    mark: {server.power: ok, server.grub: {text: "audit=1 pti=on", tone: info}, server.kernel: ok, server.proc: {text: "its own options", tone: ok}}
  - caption: "srv1 never powers on or boots. The engine starts its first process on the VM's kernel, which booted long before with the VM's options."
    pins: {now: kernel}
    mark: {srv1.power: {text: never, tone: muted}, srv1.grub: {text: "no GRUB", tone: muted}, srv1.kernel: {text: "the VM's", tone: warn}}
  - caption: "So srv1's /proc/cmdline shows the VM's boot line, and with no boot-loader package all nine rules come back notapplicable."
    pins: {now: proc}
    mark: {srv1.proc: {text: "the VM's line", tone: bad}}
```

## FIPS mode

The **Federal Information Processing Standards (FIPS)**—specifically FIPS 140-3—define how cryptographic modules are tested and validated. A server in FIPS mode restricts its cryptography to validated modules and approved algorithms.

The STIG rule `sysctl_crypto_fips_enabled` (`RHEL-10-000500`, high) reads `/proc/sys/crypto/fips_enabled`. The kernel sets that file when booted with `fips=1` on its command line (documented in the kernel's parameter guide). The system crypto policy tool, `update-crypto-policies`, then aligns user-space libraries to match.

Why does this one setting carry so much weight? It comes from how agencies buy cryptography. The Cryptographic Module Validation Program, run jointly by NIST and the Canadian Centre for Cyber Security, gives agencies a security metric for buying equipment that contains validated modules ([NIST, Cryptographic Module Validation Program](https://csrc.nist.gov/projects/cryptographic-module-validation-program)). FIPS mode is the system setting for using those validated modules.

Auditors also ask which edition a module was validated to. The program's page says agencies can accept modules validated to the older FIPS 140-2 through September 21, 2026, after which it places them on its historical list, for existing systems only. The fold below has the dates of the change to FIPS 140-3.

<details class="deeper"><summary>Going deeper: when FIPS 140-3 replaced FIPS 140-2</summary>

FIPS 140-3 was approved on March 22, 2019, became effective on September 22, 2019, and supersedes FIPS 140-2. It references two existing international standards, ISO/IEC 19790 and ISO/IEC 24759, from the International Organization for Standardization and the International Electrotechnical Commission ([NIST, Announcing FIPS 140-3](https://www.nist.gov/news-events/news/2019/05/announcing-approval-and-issuance-fips-140-3-security-requirements)).

</details>

On `srv1`, `/proc/sys/crypto/fips_enabled` does not exist. The lab VM's kernel was built without FIPS mode, so it has no `/proc/sys/crypto` directory either. Even on a host that supports FIPS, it is enabled at kernel boot, so only the host can turn it on.

That is why lab `baseline-scan-deviations` records `sysctl_crypto_fips_enabled` as a deviation. By contrast, `configure_crypto_policy` only edits files that `srv1` owns, so you can fix it inside the container.

```show
title: "Two crypto rules on srv1: one srv1 can fix, one it can't"
text: Step through where each FIPS-related rule reads, and who can change it.
simplifies: "Two rules; the crypto policy's own sub-policies are left out."
scene:
  type: table
  from: "throwaway run of baseline-scan-first-scan on srv1; kernel parameter guide (fips=1)"
tables:
  "FIPS-related rules on srv1":
    columns: [rule, reads, "srv1 can fix?"]
    rows: []
simulate:
  - caption: "sysctl_crypto_fips_enabled reads /proc/sys/crypto/fips_enabled, which the kernel sets when it boots with fips=1. On srv1 the file doesn't exist: the VM's kernel has no FIPS mode."
    tables: {"FIPS-related rules on srv1": {set: [[sysctl_crypto_fips_enabled, "/proc/sys/crypto", "no: a deviation"]]}}
    mark: {"FIPS-related rules on srv1": {sysctl_crypto_fips_enabled: bad}}
  - caption: "configure_crypto_policy only edits files srv1 owns, so it can be fixed inside the container."
    tables: {"FIPS-related rules on srv1": {set: [[configure_crypto_policy, "srv1's own files", "yes"]]}}
    mark: {"FIPS-related rules on srv1": {configure_crypto_policy: ok}}
```

## SELinux

**Security-Enhanced Linux (SELinux)** is a **Linux Security Module (LSM)**. It loads a security policy into the kernel that controls what every process may touch, on top of standard file permissions.

The STIG requires SELinux in enforcing mode with the targeted policy (`selinux_state`, `RHEL-10-700420`, high, and `selinux_policytype`). Those rules check `/etc/selinux/config` and the kernel's live state in `/sys/fs/selinux`.

The way the kernel took SELinux in explains why a container can't bring its own policy. The National Security Agency (NSA) presented SELinux to the kernel's developers in 2001. Linus Torvalds answered by describing a general framework he would consider instead: security hooks that control operations on kernel objects, and security fields in kernel data structures, so that loadable modules could implement any security model ([Smalley, Fraser and Vance, Linux Security Modules](https://docs.kernel.org/security/lsm.html), Introduction). The fold below tells the rest.

**The decision: put the hooks and the security labels inside the kernel's own objects, and let loadable security modules decide on them.** The checks happen inside the one kernel every container shares, which is why the policy belongs to the kernel and not to a container.

<details class="deeper"><summary>Going deeper: how SELinux came into the kernel</summary>

The National Security Agency (NSA) announced a prototype of SELinux on the Linux kernel mailing list on 22 December 2000, under the GNU General Public License. It said it chose Linux because its growing success and open development environment were an excellent opportunity to show that this functionality could succeed in a mainstream operating system ([Loscocco, NSA, on the Linux kernel mailing list, 22 December 2000](https://ratatoskr.run/lkml/2000/12/359859)).

It began as a kernel patch of its own, and several other access-control projects each maintained a separate patch too.

In March 2001 the NSA presented SELinux at the 2.5 Linux Kernel Summit. Linus Torvalds answered by describing a framework he would be willing to consider instead: a set of security hooks that control operations on kernel objects, and opaque security fields in kernel data structures to hold security attributes, so that loadable modules could implement any security model. The Linux Security Modules (LSM) project, started by WireX with SELinux, Immunix and other projects, built it, and it entered the mainline kernel in December 2003 ([Smalley, Fraser and Vance, Linux Security Modules](https://docs.kernel.org/security/lsm.html), Introduction).

</details>

Because the policy lives in the kernel, there is only one per host. `/sys/fs/selinux` does not exist on `srv1`. The lab VM's kernel has SELinux compiled in but does not activate it: `/sys/kernel/security/lsm` lists `lockdown,capability,landlock,yama,apparmor`, meaning Ubuntu uses AppArmor, another security module, instead. On a Red Hat-family host running SELinux, the host's policy labels each container's processes, and a container still cannot load a policy of its own.

```show
title: "One security policy per kernel"
text: Step through why srv1 can't have SELinux of its own.
simplifies: "The lab VM's case; on a Red Hat-family host running SELinux, the host's policy labels each container instead."
stage:
  nodes:
    kern: {at: [300, 40], icon: "⚙", label: "the VM's kernel"}
    lsm: {at: [560, 40], icon: "🛡", label: "LSMs loaded"}
    srv1: {at: [160, 220], icon: "🖥", label: "srv1"}
    ws1: {at: [440, 220], icon: "🖥", label: "ws1"}
  links:
    - kern-lsm
    - kern-srv1
    - kern-ws1
simulate:
  - caption: "A Linux Security Module lives in the kernel. On the lab VM, /sys/kernel/security/lsm lists AppArmor, not SELinux: Ubuntu's choice."
    ports: {lsm:kern: {text: "apparmor", tone: info}}
  - caption: "srv1 and ws1 run on that one kernel. There is no /sys/fs/selinux on srv1, so the STIG's SELinux rules read nothing of srv1's own."
    ports: {srv1:kern: {text: "no SELinux", tone: bad}}
  - caption: "Even on a host running SELinux, a container can't load a policy of its own. selinux_state is a rule for the host."
    ports: {ws1:kern: {text: "host's policy", tone: warn}}
```

## The audit system

The Linux audit system logs security-relevant events—logins, privilege changes, and edits to sensitive files—along with who performed them. The rules live in the kernel: `auditctl(8)` configures kernel auditing options and loads rules, while the `auditd` daemon writes the kernel's event stream to `/var/log/audit/audit.log`.

The STIG profile contains dozens of audit rules. They cover the audit package, the service, the list of events to record, and daemon settings such as what to do when the disk fills or where to forward logs.

On `srv1`, the `audit` package is not installed, so 86 rules are `notapplicable` and `package_audit_installed` fails. Installing the package would not help. Kernel audit rules belong to the shared host kernel, and in this course's container trials (module 35), `auditctl` returns "Operation not permitted" even in a privileged container. On a real server, however, this family is a centerpiece of any STIG review, because the audit log proves the other controls were respected.

```show
title: "Audit rules belong to the kernel"
text: Step through where audit rules live, and why installing the package in srv1 doesn't help.
simplifies: "The module 35 container trial's result; the daemon's own settings are left out."
stage:
  nodes:
    srv1: {at: [80, 140], icon: "🖥", label: "srv1"}
    kern: {at: [340, 140], icon: "⚙", label: "the VM's kernel"}
    log: {at: [580, 140], icon: "🧾", label: "audit.log"}
  links:
    - srv1-kern
    - kern-log
simulate:
  - caption: "On a real server, auditctl loads rules into the kernel, and auditd writes the kernel's event stream to /var/log/audit/audit.log."
    send: [{from: kern, to: log, label: "events", color: "#1c7ed6"}]
  - caption: "On srv1 the audit package isn't installed: 86 rules notapplicable, package_audit_installed fails."
    ports: {srv1:kern: {text: "no audit package", tone: warn}}
  - caption: "Installing it wouldn't help. In this course's trial, auditctl in a container, even a privileged one, got Operation not permitted: the rules belong to the shared kernel."
    send: [{from: srv1, to: kern, label: "auditctl", color: "#c92a2a", drop: "not permitted"}]
```

## Kernel modules

A **kernel module** is a piece of driver or protocol code that the Linux kernel can load on demand without rebooting. The STIG disables optional modules a server does not need. Five failed on `srv1`:

- Bluetooth
- Controller Area Network (CAN) bus
- Stream Control Transmission Protocol (SCTP)
- Transparent Inter-Process Communication (TIPC)
- Universal Serial Bus (USB) storage

Each rule checks `/etc/modprobe.d` for two lines: `install NAME /bin/false` (run `/bin/false` instead of loading the module) and `blacklist NAME` (prevent automatic loading).

Why two lines for one job? Each closes a different door.

A module carries its own aliases, usually naming the devices it supports, and the blacklist keyword tells the module loader to ignore those aliases, so the module isn't loaded automatically for a device.

The manual page warns that blacklist doesn't stop the module from loading when someone asks for it by name. The install keyword covers that case: it runs a command of your choosing instead of inserting the module, and a command that just fails means the module never loads ([modprobe.d(5)](https://man7.org/linux/man-pages/man5/modprobe.d.5.html)).

The content's own reason for a rule like the SCTP one is short: disabling the module protects the system against any flaws in its implementation ([ComplianceAsCode, kernel_module_sctp_disabled](https://github.com/ComplianceAsCode/content/blob/v0.1.82/linux_os/guide/system/network/network-uncommon/kernel_module_sctp_disabled/rule.yml)). Code that never loads can't be attacked. The cost is that a server which really needs the protocol has to say so, with a deviation.

This rule family is a trap in a container, because you can make it **pass**. On `srv1`, adding those two lines for `sctp` turns `kernel_module_sctp_disabled` green. Yet modules are loaded by the host's kernel, which never reads `srv1`'s `/etc/modprobe.d`. A `pass` only proves the file says what the check expects; you still have to know whether the running system actually reads that file.

```show
title: "A module rule that passes and changes nothing"
text: Step through making kernel_module_sctp_disabled pass on srv1.
simplifies: "One module, sctp; the other four behave the same."
stage:
  nodes:
    conf: {at: [80, 60], icon: "📄", label: "srv1 /etc/modprobe.d"}
    scan: {at: [80, 230], icon: "🔍", label: "oscap on srv1"}
    kern: {at: [440, 140], icon: "⚙", label: "the VM's kernel"}
  links:
    - conf-scan
    - conf-kern
simulate:
  - caption: "Add install sctp /bin/false and blacklist sctp to srv1's /etc/modprobe.d."
    ports: {conf:scan: {text: "two lines added", tone: info}}
  - caption: "The scanner reads that file, finds both lines, and reports pass."
    send: [{from: conf, to: scan, label: "pass", color: "#2b8a3e"}]
  - caption: "But modules are loaded by the VM's kernel, which never reads srv1's copy. The pass proves what the file says, not what the system does."
    send: [{from: conf, to: kern, label: "never read", color: "#c92a2a", drop: "not read"}]
```

## Partitions and mount options

The STIG requires separate filesystems for six directories: `/home`, `/tmp`, `/var`, `/var/log`, `/var/log/audit`, and `/var/tmp`. Separating them keeps a full log directory from halting the whole server and lets you apply tighter mount options to each one.

For example, mounting `/tmp` with `nodev` (no device files), `nosuid` (no set-user-ID programs), and `noexec` (no running executables) makes it much harder for an attacker to drop and run a tool there. The six partition rules and their mount-option rules inspect `/etc/fstab` and `/proc/self/mounts`.

A container's root filesystem (`/`) is different: it is a stack of image layers assembled by the container engine. On `srv1`, running `findmnt /` (where `findmnt` lists mounted filesystems and `/` asks specifically for the root mount) shows an `overlay` filesystem made of Docker layers, and `/tmp` has no separate mount. Because whoever launches the container controls its mounts, SSG marks these rules `notapplicable`. Containers achieve the same protection another way—through read-only root filesystems and volumes mounted with explicit options in the container definition.

```show
title: "Who decides /tmp's mount options"
text: Step through the same STIG requirement on a real server and on srv1.
simplifies: "One directory, /tmp; the other five work the same way."
scene:
  type: table
  from: "throwaway run of baseline-scan-first-scan on srv1 (findmnt /)"
tables:
  "/tmp, nodev nosuid noexec":
    columns: [system, "/tmp is", decided by]
    rows: []
simulate:
  - caption: "A real server: /tmp is its own filesystem in /etc/fstab, mounted nodev, nosuid, noexec. The scanner checks /etc/fstab and /proc/self/mounts."
    tables: {"/tmp, nodev nosuid noexec": {set: [[a real server, "own mount", "/etc/fstab"]]}}
    mark: {"/tmp, nodev nosuid noexec": {a real server: ok}}
  - caption: "srv1: findmnt / shows an overlay of Docker layers, and /tmp has no mount of its own. Whoever launches the container sets its mounts, so SSG marks these rules notapplicable."
    tables: {"/tmp, nodev nosuid noexec": {set: [[srv1, "part of overlay", "the container definition"]]}}
    mark: {"/tmp, nodev nosuid noexec": {srv1: warn}}
```

## Devices and USB

USBGuard maintains an allow list of USB devices so an unknown flash drive is not trusted automatically (`package_usbguard_installed`, `RHEL-10-200560`). Physical USB ports belong to the host hardware, so USBGuard must run on the host. On `srv1`, the rule fails because the package is not installed, and a container is the wrong place to install it.

The project describes its job as protecting a computer against rogue USB devices, the attack class known as BadUSB, with allow and block rules based on device attributes. To enforce them it relies on the USB device authorization feature the Linux kernel has had since 2007 ([USBGuard](https://usbguard.github.io/)). The enforcement point is in the kernel, which, as with SELinux and audit above, a container shares with its host.

```show
title: "Why a rule misses on srv1"
text: "Step through where the STIG profile's rules end up on srv1, a container. Three of the four outcomes say nothing true about srv1."
simplifies: "One example rule per outcome; the counts are from a first scan of srv1, grouped by rule-name prefix (audit_ and auditd_, partition_ and mount_option_, grub2_)."
scene: {type: table, from: "throwaway run of baseline-scan-first-scan on srv1, OpenSCAP 1.4.6, SSG 0.1.82"}
tables:
  "where the STIG's rules land on srv1":
    columns: [outcome, "example rule", result, "how many"]
    rows: []
simulate:
  - caption: "Most rules check what srv1 owns: SSH, accounts, files, packages, and net.* parameters in its own network namespace. Their pass or fail is really about srv1, and fixing them helps."
    tables: {"where the STIG's rules land on srv1": {set: [["a real result", configure_crypto_policy, fail, "22 net.* fails, among others"]]}}
    mark: {"where the STIG's rules land on srv1": {"a real result": ok}}
  - caption: "The content's platforms skip rules for things a container doesn't have: the audit daemon, partitions, a boot loader. notapplicable says nothing about whether the host is safe."
    tables: {"where the STIG's rules land on srv1": {set: [["skipped", grub2_password, notapplicable, "186: audit 86, disk 33, boot 9"]]}}
    mark: {"where the STIG's rules land on srv1": {skipped: muted}}
  - caption: "Some rules read the shared kernel, so their result is the host VM's, not srv1's: kernel.* parameters, FIPS mode and SELinux."
    tables: {"where the STIG's rules land on srv1": {set: [["the host's value", sysctl_kernel_dmesg_restrict, fail, "7 kernel.* fails, FIPS, SELinux"]]}}
    mark: {"where the STIG's rules land on srv1": {"the host's value": bad}}
  - caption: "Some can be made to pass by editing files nothing on srv1 reads. Module rules check /etc/modprobe.d, but the host's kernel loads modules and never reads srv1's copy."
    tables: {"where the STIG's rules land on srv1": {set: [["passes, changes nothing", kernel_module_sctp_disabled, fail, "5 module rules fail"]]}}
    mark: {"where the STIG's rules land on srv1": {"passes, changes nothing": warn}}
  - caption: "Only the first row describes srv1. For the other three, scan the host with the full STIG, and record what a container can't fix as a deviation. Lab baseline-scan-deviations records four of them."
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

```show
title: "An honest audit of a containerized server: two scans"
text: Step through which tool checks which layer.
simplifies: "Two of the five OpenSCAP tools; oscap-vm and oscap-chroot scan disk images and offline filesystems."
scene:
  type: lanes
  from: "openscap-scanner and openscap-utils on srv1 (oscap, oscap-ssh, oscap-podman, oscap-vm, oscap-chroot)"
  lanes: [{image: the image}, {host: the host}]
  slots: [{tool: tool}, {checks: checks}]
simulate:
  - caption: "Scan the image from the host with oscap-podman: the packages, files and settings shipped inside it."
    mark: {image.tool: {text: oscap-podman, tone: info}, image.checks: {text: "packages, files", tone: ok}}
  - caption: "Scan the host itself with the full STIG, with oscap or remotely with oscap-ssh: the kernel, boot options, disks and security modules every container shares."
    mark: {host.tool: {text: "oscap / oscap-ssh", tone: info}, host.checks: {text: "kernel, boot, disks", tone: ok}}
```

## Summary

- A container has its own files, processes, users and network, but it runs on its host's kernel. Whatever no namespace wraps is one per machine.
- The content skips many rules on a container by testing platforms first. A skip is good news only when the rule truly has nothing to check: skipped audit rules are a warning sign.
- Network kernel parameters belong to the container's own network namespace. Other kernel parameters have one value for the whole host.
- Boot options, FIPS mode, SELinux and audit rules are settled in the running kernel, so only the host can meet those rules.
- A kernel module rule can be made to pass inside a container by editing files that the host's kernel never reads. A pass proves what the file says, not what the system does.
- Partitions and mount options are decided by whoever launches the container, and USB ports belong to the host's hardware.
- An honest audit of containerized servers takes two scans: one of the image, and one of the host with the full STIG.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Container | A group of processes with its own files, network and process list, sharing the host's kernel | The problem: a whole-computer checklist on a container |
| Namespace | A kernel feature that gives processes their own view of one resource | What a container shares, and what it owns |
| Kernel parameter | A tunable kernel setting, shown as a file and changed with a system tool | Kernel parameters: two kinds |
| Boot loader | The program that loads the kernel and passes it its startup options | Boot options and the boot loader |
| FIPS mode | A system setting that limits cryptography to validated modules and approved algorithms | FIPS mode |
| Linux Security Module | A security module in the kernel, such as SELinux or AppArmor, that decides what processes may touch | SELinux |
| Audit system | Kernel rules and a daemon that record security-relevant events and who caused them | The audit system |
| Kernel module | Driver or protocol code the kernel can load on demand | Kernel modules |
| USBGuard | A tool that keeps an allow list of USB devices, enforced in the kernel | Devices and USB |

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

- [M. Kerrisk, Namespaces in operation, part 1: namespaces overview, LWN.net (4 January 2013)](https://lwn.net/Articles/531114/): each namespace wraps a global system resource; mount namespaces first, in 2002 (Linux 2.4.19); UTS and IPC in 2.6.19; PID in 2.6.24; network largely completed by about 2.6.29; user namespaces from 2.6.23 to 3.8; supporting containers as one overall goal (Introduction, what a container shares).
- [namespaces(7)](https://man7.org/linux/man-pages/man7/namespaces.7.html): the eight namespace types, and what each isolates (what a container shares).
- [network_namespaces(7)](https://man7.org/linux/man-pages/man7/network_namespaces.7.html): what a network namespace isolates, including files under `/proc/sys/net` (kernel parameters).
- [The Linux kernel's command-line parameters](https://docs.kernel.org/admin-guide/kernel-parameters.html): `audit=`, `fips=`, `init_on_free=`, `page_poison=`, `pti=`, `vsyscall=` (boot options, FIPS).
- [The Linux kernel's sysctl documentation for /proc/sys/kernel](https://docs.kernel.org/admin-guide/sysctl/kernel.html): `dmesg_restrict`, `kexec_load_disabled`, `perf_event_paranoid`, `randomize_va_space` (kernel parameters).
- [NIST FIPS 140-3](https://csrc.nist.gov/pubs/fips/140-3/final): security requirements for cryptographic modules (FIPS mode).
- [NIST, Announcing Approval and Issuance of FIPS 140-3 (1 May 2019)](https://www.nist.gov/news-events/news/2019/05/announcing-approval-and-issuance-fips-140-3-security-requirements): approved March 22, 2019, effective September 22, 2019, supersedes FIPS 140-2, references ISO/IEC 19790:2012 and ISO/IEC 24759:2017 (FIPS mode).
- [NIST, Cryptographic Module Validation Program](https://csrc.nist.gov/projects/cryptographic-module-validation-program): run jointly with the Canadian Centre for Cyber Security; a security metric for procurement; FIPS 140-2 modules accepted through September 21, 2026, then moved to the historical list (FIPS mode).
- [The Linux kernel's Linux Security Module documentation](https://docs.kernel.org/admin-guide/LSM/index.html): SELinux as a security module (SELinux).
- [S. Smalley, T. Fraser and C. Vance, Linux Security Modules: General Security Hooks for Linux](https://docs.kernel.org/security/lsm.html), Introduction: the NSA's SELinux presentation at the 2.5 Linux Kernel Summit in March 2001, Torvalds's hooks-and-fields framework, the LSM project started by WireX, mainline in December 2003 (SELinux).
- [P. Loscocco (NSA), Security-enhanced Linux available at NSA site, Linux kernel mailing list, 22 December 2000 (archive copy)](https://ratatoskr.run/lkml/2000/12/359859): the prototype released under the GNU General Public License, and why NSA chose Linux (SELinux). [LWN, 28 December 2000](https://lwn.net/2000/1228/bigpage.php3) reported the release the same week.
- [ComplianceAsCode, kernel_module_sctp_disabled rule.yml](https://github.com/ComplianceAsCode/content/blob/v0.1.82/linux_os/guide/system/network/network-uncommon/kernel_module_sctp_disabled/rule.yml): the rule's rationale (kernel modules).
- [auditctl(8)](https://man7.org/linux/man-pages/man8/auditctl.8.html) and [auditd(8)](https://man7.org/linux/man-pages/man8/auditd.8.html): kernel audit rules and the audit daemon (audit).
- [modprobe.d(5)](https://man7.org/linux/man-pages/man5/modprobe.d.5.html): `install` and `blacklist`; blacklist ignores a module's internal aliases but doesn't stop loading by name (kernel modules).
- [mount(8)](https://man7.org/linux/man-pages/man8/mount.8.html): `nodev`, `nosuid`, `noexec` (partitions).
- [USBGuard](https://usbguard.github.io/): the device allow list; rogue USB devices (BadUSB); the kernel's USB device authorization feature, in Linux since 2007 (USB).
- [OpenSCAP User Manual](https://static.open-scap.org/openscap-1.3/oscap_user_manual.html): `oscap-ssh`, `oscap-vm`, `oscap-chroot`, and scanning containers (scanning the real thing).
- DISA, RHEL 10 STIG, Container Platform SRG, and Kubernetes STIG: the operating system baseline and container-platform baselines (scanning the real thing).
- SCAP Security Guide 0.1.82, `ssg-almalinux10-ds.xml` on `srv1`: the platforms, STIG IDs and severities, and every count and output above, measured on `srv1` (all sections).
