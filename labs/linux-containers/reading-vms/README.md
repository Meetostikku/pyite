# Virtual machines with KVM and libvirt

## Introduction

**The problem: when a shared kernel isn't enough.** Containers are fast and light because they all share the host's Linux kernel. Sometimes, though, sharing a kernel isn't what you want. You may need to run a different operating system, test a different Linux kernel version, or put a stronger boundary between untrusted workloads on one physical server.

A **virtual machine (VM)** solves that by simulating an entire computer in software. Each VM gets its own virtual processors, memory, disks, network cards and firmware, and it boots its own kernel.

`containers-primer` told how containers came about and set them side by side with virtual machines. This reading tells the virtual machine's own story and then takes the Linux tools apart.

**What virtual machines were first for.** In the mid-1960s a group at the Cambridge, Massachusetts, center of International Business Machines (IBM) wanted many people to use one computer at the same time, each as if it were their own. Their Control Program (CP) didn't divide the machine into accounts. It simulated several copies of the whole machine, and each copy ran its own small operating system for one person.

The first version, CP-40, was working in 1966, and its descendant VM/370 became an IBM product in 1972 ([Creasy](https://pages.cs.wisc.edu/~stjones/proj/vm_reading/ibmrd2505M.pdf)). The benefit R. J. Creasy describes is the one you still get today: a virtual machine can't be harmed by what another one does, and it can run a system or a feature that the real machine doesn't have.

**Where KVM came from.** Avi Kivity and colleagues at Qumranet described the Kernel-based Virtual Machine (KVM) in 2007 ([Kivity and others](https://www.kernel.org/doc/ols/2007/ols2007v1-pages-225-230.pdf)). Linux merged it in version 2.6.20, released on 5 February 2007 ([kernelnewbies, Linux 2.6.20](https://kernelnewbies.org/Linux_2_6_20)).

**Where this lesson fits.** It is the reading after the hands-on `containers-podman` series in the Containers and virtual machines module, and `containers-reading-provisioning` builds on its cloud images next. On a Linux server, three pieces divide the work of running a virtual machine, and this reading takes each in turn:

- **KVM**: a module inside the Linux kernel that lets a guest run its instructions directly on the real processor.
- **Quick Emulator (QEMU)**: a user-space program that pretends to be the VM's hardware—its memory layout, disk controllers, network cards and serial ports.
- **libvirt**: a management layer (with tools like `virsh` and `virt-install`) that starts and stops QEMU processes, manages disks and virtual networks, and remembers VM definitions across reboots.

## Before you start

- `containers-primer`: what a container is, and how its shared kernel differs from a virtual machine's own kernel.
- `systemd-reading-boot` (optional): the boot sequence from firmware to login prompt that a virtual machine runs through.
- Basic networking: IP addresses, a subnet and a default gateway, for the section on the default network.

This lesson is a reading, not a lab. PYITE's lab nodes are containers inside the PYITE VM, and that VM doesn't pass hardware virtualization down to them. Because a lab node has no `/dev/kvm`, it can't start a KVM guest—the final section shows that, with output captured on a lab node.

So the commands in this lesson are shown and explained, not run. Each one comes from the `virsh` or `virt-install` manual, or from Debian's wiki, all listed under Reference. A line after `#` in a command block is a comment that explains it; the shell ignores it.

## Concepts for this lesson

- **Hypervisor**: the software that runs virtual machines, gives each one virtual processors and memory, and keeps them isolated from the host and from each other. QEMU's documentation calls the hypervisors it can use **accelerators**.
- **Host and guest**: the **host** is the machine running the hypervisor; a **guest** is an operating system running inside a virtual machine.
- **KVM**: the hypervisor built into the Linux kernel. Programs talk to it through a single device file, `/dev/kvm`.
- **QEMU**: the user-space program that models a whole machine's processors, memory and devices. Paired with KVM, the guest's instructions run directly on the real processor.
- **libvirt**: a toolkit and background daemon that manages virtual machines for you. libvirt calls a virtual machine a **domain**, defined in an **Extensible Markup Language (XML)** file.
- **Storage pool and volume**: a **storage pool** is storage set aside for virtual machines (such as a directory). It is divided into **volumes**, which become the guests' virtual disks.

```mermaid
flowchart TD
  T["virsh, virt-install<br/>(your commands)"] --> D["libvirt daemon<br/>qemu:///system"]
  D --> Q1["QEMU process<br/>domain vm1"]
  D --> Q2["QEMU process<br/>domain vm2"]
  Q1 --> K["/dev/kvm<br/>KVM in the host kernel"]
  Q2 --> K
  K --> CPU["the processor's<br/>virtualization extensions"]
```

## What a hypervisor does

**The plain idea.** A guest operating system expects to own a whole computer. It expects to manage memory freely, talk directly to disk controllers and network cards, and run its kernel with full control of the processor. A hypervisor lets several guests believe that at the same time on one host. It hands each guest virtual hardware and intercepts any attempt to touch real hardware.

Think of a hypervisor as a theater's stage manager. Each guest is an actor who believes the set is a real house. The actor handles almost everything alone, but when they pick up the prop telephone, the stage manager makes it ring. Where the analogy stops: a guest really can't tell a well-made virtual disk from a real one, and it can boot, crash and reboot without disturbing the host.

**Emulation versus hardware acceleration.** A hypervisor can run guest code in two ways:

- **Software emulation**: translate every guest instruction into host instructions in software. This lets you run any processor type on any host, but translating every instruction is slow.
- **Hardware virtualization extensions**: use built-in processor features that run guest code directly on the real chip. The processor pauses the guest—called a **trap**—and hands control to the hypervisor only when the guest tries something privileged or touches a virtual device.

**Why the processor had to help.** IBM already ran virtual machines on its own computers in the 1960s (see the Introduction). The PC's x86 processor was another matter. The authors of KVM call x86 hardware notoriously difficult to virtualize.

Picture a guest kernel that runs an instruction which reads privileged processor state. A hypervisor relies on such an instruction trapping, so that it can step in. On x86, some of these instructions, such as `popf`, simply ran in user mode without trapping, so a hypervisor never saw them. VMware's software-only hypervisor and the open-source Xen hypervisor, which began with a technique called paravirtualization (explained in the fold at the end of this section), worked around the gap in software.

Then Intel and AMD added virtualization extensions to x86. They gave the processor a new **guest mode** in which the hypervisor chooses which instructions trap, switch the processor's state on entry and exit, and report why the guest stopped.

KVM's design decision was to **use those extensions to turn Linux itself into the hypervisor, so each virtual machine is an ordinary Linux process**. Because a guest is a process, its virtual processors are scheduled by Linux's own scheduler, and `top` and `kill` work on it.

```show
title: "Making x86 virtualizable"
text: "Step through how a guest's privileged instruction was handled before and after the processor's virtualization extensions."
simplifies: "One instruction and three moments from the KVM paper's background; VMware's and Xen's techniques, nested paging and AMD's and Intel's differences are left out."
stage:
  nodes:
    guest: {at: [40, 130], kind: host, label: a guest kernel}
    cpu: {at: [280, 130], kind: server, label: the x86 processor}
    hyp: {at: [520, 130], kind: server, label: the hypervisor}
  links: [guest-cpu, cpu-hyp]
tables:
  "a guest runs popf":
    columns: [host, what happens, the catch]
    rows: []
simulate:
  - caption: "Plain x86: the guest kernel's popf, which touches privileged state, runs without trapping. A hypervisor never gets to see it (Kivity et al., 2007)."
    send:
      - {from: guest, to: cpu, label: popf}
      - {from: cpu, to: hyp, label: "trap?", color: "#c92a2a", drop: no trap, at: 0.8}
    ports: {hyp:cpu: {text: never sees it, tone: bad}}
    tables: {"a guest runs popf": {set: [[plain x86, runs without trapping, hypervisor can't see it]]}}
  - caption: "Software hypervisors such as VMware's and Xen work around the gap with tricks of their own, in software."
    ports: {hyp:cpu: {text: software tricks, tone: warn}}
    tables: {"a guest runs popf": {set: [["VMware, Xen", handled in software, extra work around the gap]]}}
  - caption: "Intel's and AMD's extensions add a guest mode: the hypervisor picks which instructions trap, and the processor reports why the guest stopped."
    send:
      - {from: guest, to: cpu, label: popf}
      - {from: cpu, to: hyp, label: "exit + reason", color: "#2b8a3e", at: 0.8}
    ports: {cpu:guest: {text: guest mode, tone: ok}, hyp:cpu: {text: chose this trap, tone: ok}}
    tables: {"a guest runs popf": {set: [[x86 + extensions, traps if the hypervisor asks, "-"]]}}
  - caption: "In the end KVM (Linux 2.6.20, February 2007, kernelnewbies) uses guest mode to make Linux the hypervisor: each virtual machine is a normal Linux process."
    ports: {hyp:cpu: {text: Linux with KVM, tone: ok}}
    tables: {"a guest runs popf": {set: [[Linux with KVM, traps to KVM in the kernel, a VM is just a process]]}}
```

QEMU supports both approaches. Its documentation lists hardware-accelerated hypervisors alongside its built-in **Tiny Code Generator (TCG)**, which it calls purely emulated:

| QEMU accelerator | Host | How the guest's code runs |
|---|---|---|
| KVM | Linux | on the real processor, through `/dev/kvm` |
| Apple's **Hypervisor Framework (HVF)**, accelerator `hvf` | macOS | on the real processor, through macOS's hypervisor interface |
| TCG, accelerator `tcg` | Linux, macOS, Windows and other Portable Operating System Interface (POSIX) systems | translated by QEMU in software |

**Why QEMU has a translator at all.** QEMU is older than KVM. Fabrice Bellard wrote it to run one operating system on top of another, and programs built for one kind of processor on a different kind ([Bellard](https://www.usenix.org/legacy/event/usenix05/tech/freenix/full_papers/bellard/bellard.pdf)). It doesn't look up each guest instruction every time it comes round. It translates a stretch of guest code once, keeps the result in a cache, and runs it from there the next time. This is still much more work than running the guest's code directly, which is why KVM is preferred when it is available.

Speed isn't the only difference. QEMU's security documentation aims to keep a hostile guest contained only when it runs with a hardware hypervisor such as KVM, on one of the machine types it lists. For translated guests it makes no such promise, because much of that code wasn't written with hostile guests in mind ([QEMU security](https://www.qemu.org/docs/master/system/security.html)). So treat a TCG guest as a tool for testing and for foreign processors, not as a boundary.

<details class="deeper"><summary>Going deeper: what makes a processor easy to virtualize</summary>

In 1974 Gerald Popek and Robert Goldberg wrote down when this works.

Call an instruction **sensitive** if letting a guest run it directly would interfere with the state of the hypervisor or host. Call it **privileged** if it causes a trap when it is run without the most privileged processor mode.

A hypervisor can be built in the simple way when every sensitive instruction is also privileged ([Robin and Irvine](https://www.usenix.org/legacy/events/sec2000/full_papers/robin/robin.pdf), who summarize the 1974 paper in their section 2). The guest's kernel then runs without full control, everything harmless runs at full speed, and everything that matters traps, so the hypervisor can act it out. This method is called **trap and emulate**.

In 2000 John Scott Robin and Cynthia Irvine went through the Intel Pentium's instructions one at a time and found seventeen that break the rule ([Robin and Irvine](https://www.usenix.org/legacy/events/sec2000/full_papers/robin/robin.pdf)). They are sensitive, but they don't trap. The popf instruction above is one of them.

That left two ways out in software. One is to rewrite the guest's code while it runs, replacing the problem instructions. The other is to change the guest. Xen did the second, which it called **paravirtualization**: the guest kernel is modified to ask the hypervisor directly, and its applications need no changes.

The authors considered this necessary for good performance and isolation on x86 ([Barham and others](https://www.cl.cam.ac.uk/research/srg/netos/papers/2003-xensosp.pdf)). The cost is that you can only run systems that somebody has modified. Guest mode in the processor removed the choice: an unmodified guest can run, and the right instructions trap.

</details>

## KVM and QEMU: two halves of one virtual machine

**KVM, the kernel half.** The KVM project describes KVM as a core loadable kernel module (`kvm.ko`) plus a processor-specific module (`kvm-intel.ko` or `kvm-amd.ko` on x86 machines). Each virtual machine gets private virtualized hardware.

The kernel's KVM documentation lays out how a program uses it:

1. Open `/dev/kvm`.
2. Ask KVM to create a virtual machine (`KVM_CREATE_VM`) and one or more virtual processors (`KVM_CREATE_VCPU`). Each becomes a file descriptor (a numeric handle the kernel gives the program).
3. Hand KVM a region of the program's own ordinary memory to serve as the guest's physical memory.
4. Start a thread that calls `KVM_RUN`, which runs the guest's virtual processor directly on the real chip.

**QEMU, the user-space half.** QEMU's documentation describes system emulation as a virtual model of a machine: its **Central Processing Unit (CPU)**, memory map, disk controllers, network cards and serial ports.

Hardware devices expose control registers at specific memory addresses, so a guest talks to a device by reading and writing those addresses—a technique called **memory-mapped input/output (MMIO)**. When a guest writes to a virtual disk controller's registers, KVM can't satisfy the write itself. `KVM_RUN` stops and returns to QEMU with the exit reason `KVM_EXIT_MMIO` and the data the guest wrote. QEMU's software model of the disk controller writes that block to the disk image file on the host, then calls `KVM_RUN` again.

On a KVM host, every running virtual machine is simply one QEMU process. You can see it in the host's process list like any other program. Its threads are the guest's virtual processors, and its memory is the guest's memory.

**Why split the work in two?** The part that needs the processor's special mode has to be in the kernel. The part that pretends to be a disk controller doesn't. KVM's authors describe the result as three loops, one inside another. Guest code runs until something stops it. The kernel deals with what it can and goes straight back in. Only device access or a signal goes all the way out to user space ([Kivity and others](https://www.kernel.org/doc/ols/2007/ols2007v1-pages-225-230.pdf)).

The gain is that a large amount of device code stays out of the kernel. A bug in QEMU's model of a network card is a bug in one ordinary process, which can run as an unprivileged user. The cost is the trip itself: every access to an emulated device stops the guest, and a busy disk or network card means many stops.

<details class="deeper"><summary>Going deeper: virtio, devices that know they are virtual</summary>

A model of a real network card has to behave like the hardware, register by register, and each register write can stop the guest. When KVM arrived, in late 2006, the limits of that were becoming clear. Linux also supported at least eight virtualization systems, and each one had its own network, disk and console drivers, few of them well tuned. Rusty Russell's answer was **virtio**, one common set of drivers for devices that exist only in virtual machines ([Russell](https://www.ozlabs.org/~rusty/virtio-spec/virtio-paper.pdf)).

A virtio driver doesn't poke registers for every packet. Guest and host share an area of memory laid out as a ring of buffers. The guest can add many requests and then notify the host once, which matters because a notification usually means an expensive stop. Russell was open about the design being ordinary. He wanted other developers to look at the ring and find nothing to dislike, so that every hypervisor could adopt it.

The price is that the guest needs a driver for hardware that was never sold in a shop. The paper describes such drivers for Linux. An installer for another system may not have one, and then, in this lesson's own reasoning, it can't see its own disk until you give it the driver.

</details>

```show
title: One device write, from the guest to the disk image
text: Step through what happens when a guest writes to its virtual disk. The guest's own code runs on the processor until it touches a device; then KVM hands the job to QEMU.
simplifies: One virtual processor and one emulated disk controller. The devices KVM handles itself, and the interrupt that tells the guest the write is done, are left out.
stage:
  nodes:
    guest: {at: [60, 60], icon: "🖥", label: guest kernel}
    kvm: {at: [400, 60], icon: "⚙", label: KVM in the host kernel}
    qemu: {at: [400, 260], kind: server, label: QEMU process}
    disk: {at: [740, 260], icon: "💽", label: disk image file}
  links: [guest-kvm, kvm-qemu, qemu-disk]
simulate:
  - caption: QEMU, started by libvirt, opens /dev/kvm, creates a virtual machine and one virtual processor, and gives KVM a block of its own memory as the guest's memory.
    send: [{from: qemu, to: kvm, label: KVM_CREATE_VM, color: "#1c7ed6"}]
    ports: {kvm:qemu: {text: /dev/kvm, tone: info}}
  - caption: One of QEMU's threads calls KVM_RUN. The guest kernel's instructions now run directly on the real processor.
    send: [{from: kvm, to: guest, label: KVM_RUN, color: "#2b8a3e"}]
    ports: {guest:kvm: {text: running, tone: ok}}
  - caption: The guest writes to the registers of its virtual disk controller. There is no such hardware, so the processor stops the guest and returns to KVM.
    send: [{from: guest, to: kvm, label: MMIO write, color: "#e8590c"}]
    ports: {guest:kvm: {text: trapped, tone: warn}}
  - caption: KVM can't satisfy this write itself. KVM_RUN returns to QEMU with the exit reason KVM_EXIT_MMIO and the data the guest wrote.
    send: [{from: kvm, to: qemu, label: KVM_EXIT_MMIO, color: "#e8590c"}]
  - caption: QEMU's model of the disk controller does what a real one would, here by writing the block into the guest's disk image file on the host.
    send: [{from: qemu, to: disk, label: write block, color: "#1c7ed6"}]
    ports: {qemu:disk: {text: done, tone: ok}}
  - caption: QEMU calls KVM_RUN again, and the guest carries on from the next instruction as if the hardware had answered.
    send: [{path: [qemu, kvm, guest], label: KVM_RUN, color: "#2b8a3e"}]
    ports: {guest:kvm: {text: running, tone: ok}}
```

**Can this host run KVM?** Three things must be true:

1. **The processor has virtualization extensions enabled.** How you see that depends on the processor:
   - On x86 machines, `/proc/cpuinfo` lists `vmx` ("Hardware virtualization") or `svm` ("Secure Virtual Machine"), one for each of the two main x86 vendors. Remember that `/proc/cpuinfo` shows what the kernel has enabled and supports, not every raw feature of the chip.
   - On 64-bit Arm machines there is no such flag. Instead, Arm processors use privilege tiers called **exception levels**, from `EL0` (user programs) up to `EL3` (firmware). Linux's Arm boot documentation says starting the kernel at `EL2` is "RECOMMENDED in order to have access to the virtualization extensions"; started at `EL1`, it has none.
2. **`/dev/kvm` exists.** The kernel creates this device file when KVM loads and finds usable hardware support.
3. **Your user has permission to open `/dev/kvm`.**

Two short commands check the first two points:

```text
grep -c -E 'vmx|svm' /proc/cpuinfo     # x86: more than 0 means the extensions are there
ls -l /dev/kvm                         # the device KVM offers to QEMU
```

- `grep` searches a file for lines that match a pattern. `-E 'vmx|svm'` makes the pattern "either `vmx` or `svm`" (`-E` allows the `|` for "or"). `-c` prints only the number of matching lines instead of the lines. `/proc/cpuinfo` has one block per processor, so on an x86 host with the extensions you get a count above 0; with none, `0`.
- `ls -l /dev/kvm` lists the device file in long form. If it exists, you see it with its owner, group and permissions, which answer the third point: may your user open it? If it doesn't exist, `ls` reports "No such file or directory", and there is no KVM to use.

The last section of this lesson shows both commands' real output on a lab node.

```quiz
question: "A Linux host has qemu-system installed, but /dev/kvm doesn't exist. What can QEMU still do?"
choices:
  - text: "Run guests with its TCG emulator, translating every instruction in software"
    correct: true
    why: "QEMU's documentation lists TCG as a purely emulated accelerator that needs no hypervisor; KVM needs /dev/kvm."
  - text: "Nothing: QEMU can only run guests through KVM"
    why: "QEMU supports several accelerators, and TCG works without any hardware support."
  - text: "Run guests through KVM anyway, because kvm.ko is part of the kernel"
    why: "Without /dev/kvm there is no handle to open; a program reaches KVM only through that device file."
```

## libvirt: one manager for many virtual machines

**The plain idea.** You could launch every QEMU process by hand, spelling out every virtual disk and network card every time. `libvirt` handles that for you. You describe a virtual machine once as an XML **domain**, and `libvirt` starts, stops and monitors QEMU, wires up storage and networks, and remembers the VM across reboots. `virsh` is its main command-line interface.

**The daemons.** Historically, `libvirt` ran as one monolithic daemon called `libvirtd`. Newer releases also support modular daemons—one per subsystem—such as `virtqemud` for QEMU guests, `virtnetworkd` for virtual networks and `virtstoraged` for storage. Distributions differ on which setup they ship, but the management interface is identical.

**Why put a layer in between?** Each hypervisor has its own way of being started and controlled. The project states its goal as a common and stable layer, enough to manage the virtual machines on one host securely, possibly from another machine ([libvirt goals](https://libvirt.org/goals.html)). Tools such as virt-install can then be written once against libvirt instead of once per hypervisor.

The same page also says what libvirt isn't. Its functions act on a single host. You can connect to several hosts at once, but deciding which host a virtual machine should run on, or moving everything off a failed host, is a job for software built on top of it.

**System and session connections.** Every `libvirt` client connects to a daemon using a **Uniform Resource Identifier (URI)**. For QEMU and KVM guests, there are two local URIs and a remote one:

| URI | The daemon runs as | The QEMU processes run as | Meant for |
|---|---|---|---|
| `qemu:///system` | root | root, or the user set in `/etc/libvirt/qemu.conf` | servers: guests that need host devices, bridges and the default network |
| `qemu:///session` | you | you | desktops: guests whose disk images live in your home directory |
| `qemu+ssh://root@example.com/system` | root, on another host | as on that host | managing a remote host over a **Secure Shell (SSH)** tunnel |

The privilege gap is huge. `libvirt`'s documentation notes that session guests share only your own user's privileges, while a read-write connection to the system daemon "typically implies privileges equivalent to having a root shell". On Debian, adding a user to the `libvirt` group grants access to the system daemon, so treat membership in `libvirt` as equivalent to root.

**Which connection you get by default.** If you don't specify a URI, `libvirt` checks the `LIBVIRT_DEFAULT_URI` environment variable, then `uri_default` in `libvirt.conf`, and finally probes for a hypervisor. As Debian's wiki warns, `virsh` run as a normal user defaults to `qemu:///session`. That is the most common reason a normal user sees an empty guest list while root sees all of the server's VMs. Either of these fixes it:

```text
virsh --connect qemu:///system list --all
export LIBVIRT_DEFAULT_URI='qemu:///system'
```

- The first line connects this one `virsh` command to the system daemon. `--connect` takes the URI to use; `list --all` lists every domain, running or not.
- The second line sets the environment variable that libvirt checks first, so every later `virsh` in that shell uses `qemu:///system` without being told.

**A domain is XML.** A domain file's root element is `<domain>`, whose `type` attribute names the hypervisor (`kvm` or `qemu`). Domains come in two lifetimes:

- **Persistent**: registered with `virsh define file.xml`, where `file.xml` is the domain's XML file. `libvirt` keeps its XML definition even while the guest is shut off.
- **Transient**: started with `virsh create file.xml` without defining it first. As the manual puts it, a transient domain will "vanish once destroyed".

`virsh dumpxml vm1` prints the XML of the domain named `vm1`, and `virsh edit vm1` opens it in a text editor. The manual says such an edit "will affect the next boot of the guest", not the running one.

```quiz
question: "As a normal user in the libvirt group, you list all domains with virsh and see nothing, while root sees three guests. Why?"
choices:
  - text: "Your virsh connected to qemu:///session, your own daemon, which has no guests"
    correct: true
    why: "Run as a normal user, virsh defaults to qemu:///session. Connect to qemu:///system or set LIBVIRT_DEFAULT_URI."
  - text: "The libvirt group can only see running guests"
    why: "Listing all domains includes inactive ones; the group grants access to the system connection, but you still have to ask for it."
  - text: "The three guests are transient"
    why: "Transient guests are listed while they run; the problem is which daemon you asked."
```

## Managing domains with virsh

**The plain idea.** Day-to-day VM management comes down to a small set of `virsh` operations. Each one is `virsh`, then the operation, then the domain. The domain can be given by its name, its **universally unique identifier (UUID)** or—while it is running—its numeric ID. In the table the domain is named `vm1`.

| Task | Command | What it does (per the `virsh` manual) |
|---|---|---|
| List guests | `virsh list --all` | without options, running domains only; `--all` adds inactive ones |
| Start one | `virsh start vm1` | starts a defined, inactive domain |
| Shut it down | `virsh shutdown vm1` | asks the guest operating system to shut down gracefully, with "no guarantee that it will succeed" |
| Force it off | `virsh destroy vm1` | ends the guest immediately, "the equivalent of ripping the power cord out"; disks and definition stay |
| Reboot it | `virsh reboot vm1` | sends a reboot request and returns right away, often before the guest restarts |
| Pause and resume | `virsh suspend vm1`, `virsh resume vm1` | keeps the guest in memory but stops scheduling it until resumed |
| Start at host boot | `virsh autostart vm1` (add `--disable` to stop) | marks the domain to start automatically whenever the host boots |
| Basic facts | `virsh dominfo vm1` | prints basic information about the domain |
| Serial console | `virsh console vm1` | attaches to the guest's virtual serial port; `Ctrl+]` detaches |
| Remove it | `virsh undefine vm1` | removes an inactive domain's definition; disks stay unless you add `--remove-all-storage` |

`virsh list` shows three columns: ID, name and state. The `virsh` manual defines seven states: `running`, `idle`, `paused`, `in shutdown`, `shut off`, `crashed` and `pmsuspended` (put to sleep by the guest's own power management). An inactive (`shut off`) domain has no numeric ID.

**Shutdown or destroy?** `shutdown` politely asks the guest to power off, and returns at once. While the guest stops its services, `virsh` may say `in shutdown`, or still `running`, as in the run below. A hung guest can ignore it. `destroy` does not ask: despite its scary name, it simply kills the QEMU process like pulling the power cord. A persistent domain's definition and disks remain intact so you can start it again, though its file system may need the same recovery a power cut would require.

**The serial console.** `virsh` `console` connects to the guest's first virtual serial port. It only shows text if the guest's kernel is configured to write to that serial port—which `virt-install`'s manual notes is usually required when you install a guest with no graphical display (`--graphics none`). It says such a guest will "likely need to have a text console configured on the first serial port", and that `virsh console NAME` then reaches it, with `NAME` the domain's name.

```show
title: A domain's life, command by command
text: "One persistent domain, from its XML file to running and back, with the virsh command that moves it each time, run for real."
simplifies: "The guest is AlmaLinux 9.9 under KVM inside a PYITE node; vm1.xml is short (no network). The QEMU command line is cut at 90 characters."
scene: {type: terminal, host: "root@vmguest: /root", prompt: "#", from: "pyite/vmguest dev build: libvirt 11.3.0, KVM, an AlmaLinux 9.9 guest (Dec 22 run)"}
simulate:
  - caption: "vm1.xml describes one guest: 1 virtual CPU, 1 GiB of memory, Unified Extensible Firmware Interface (UEFI) firmware and one disk. virsh define registers it, and libvirt keeps the definition."
    run:
      cmd: virsh define vm1.xml
      out: Domain 'vm1' defined from vm1.xml
  - caption: "Nothing runs yet. virsh list --all shows the domain as shut off, with no Id."
    run:
      cmd: virsh list --all
      out: |2
           Id   Name   State
          -----------------------
           -    vm1    shut off
      hl: {"shut off": info}
  - caption: "virsh start makes libvirt start a QEMU process for it, and the guest boots its own firmware and kernel."
    run:
      cmd: virsh start vm1
      out: Domain 'vm1' started
  - caption: "Now it has an Id, 1, and is running."
    run:
      cmd: virsh list --all
      out: |2
           Id   Name   State
          ----------------------
           1    vm1    running
      hl: {"running": ok}
  - caption: "The running guest is one ordinary process on the host: QEMU, started by libvirt, named after the domain."
    run:
      cmd: ps -o pid,etime,args -C qemu-system-aarch64,qemu-system-x86_64 | cut -c1-90
      out: |2
              PID     ELAPSED COMMAND
               85       00:00 /usr/bin/qemu-system-aarch64 -name guest=vm1,debug-threads=on -S -obje
      hl: {"qemu-system-aarch64": info}
  - caption: "The guest booted (its login prompt came 138 seconds after start). virsh suspend stops scheduling it, and it keeps its memory."
    run:
      cmd: virsh suspend vm1
      out: Domain 'vm1' suspended
  - caption: "The state is paused. The QEMU process is still there; its virtual CPU just doesn't run."
    run:
      cmd: virsh list --all
      out: |2
           Id   Name   State
          ---------------------
           1    vm1    paused
      hl: {"paused": warn}
  - caption: "virsh resume carries on from the same instruction."
    run:
      cmd: virsh resume vm1
      out: Domain 'vm1' resumed
  - caption: "virsh shutdown only asks: it returns at once, and the guest's own operating system stops its services and powers off."
    run:
      cmd: virsh shutdown vm1
      out: Domain 'vm1' is being shutdown
      hl: {"is being shutdown": info}
  - caption: "14 seconds later it is shut off, the QEMU process has ended, and the Id is gone. In this run virsh said running until then, never in shutdown. The definition stays."
    run:
      cmd: virsh list --all
      out: |2
           Id   Name   State
          -----------------------
           -    vm1    shut off
      hl: {"shut off": ok}
  - caption: "virsh undefine removes the definition of the inactive domain; --nvram also removes its UEFI variables file."
    run:
      cmd: virsh undefine --nvram vm1
      out: Domain 'vm1' has been undefined
  - caption: "The disk image stays: undefine deletes storage only when you ask for it. The overlay has grown to 63 MB with what the guest wrote while it ran."
    run:
      cmd: ls -l /var/lib/libvirt/images/
      out: |
        total 61704
        -rw-r--r-- 1 root root 63242240 Dec 22 17:38 vm1.qcow2
      hl: {"vm1.qcow2": ok}
```

```quiz
question: "A guest has hung and ignores a graceful shutdown. You force it off with virsh destroy. What happens to the guest's disk image?"
choices:
  - text: "It stays; only the running QEMU process is ended, like pulling a power cord"
    correct: true
    why: "The manual says destroy doesn't delete any storage volumes, and a persistent domain can be started again."
  - text: "It is deleted along with the domain"
    why: "That is undefine with storage removal, and only for an inactive domain."
  - text: "It is rolled back to the last snapshot"
    why: "Only snapshot-revert goes back to a snapshot."
```

## Storage pools and volumes

**The plain idea.** A guest's virtual disk is usually just a file on the host. `libvirt`'s storage guide defines a **pool** as a quantity of storage set aside by an administrator, split into **volumes** that guests see as block devices.

The simplest pool type is `dir`: an ordinary directory whose files are the volumes. Volumes can be raw disk files or images in `qcow2` (QEMU's copy-on-write format). Copy-on-write means the file starts small, grows only as the guest writes data, and can layer changes on top of a read-only base image. Other pool types back onto a network file share, a logical volume group or an **Internet Small Computer Systems Interface (iSCSI)** target.

<details class="deeper"><summary>Going deeper: how a qcow2 file finds a block</summary>

A raw image is simple: byte 1,000,000 of the disk is byte 1,000,000 of the file. That leaves no room for growing on demand or for snapshots. A qcow2 image adds a map ([qcow2 format](https://www.qemu.org/docs/master/interop/qcow2.html)).

The disk is cut into **clusters**, pieces of equal size. To find one, QEMU looks in a first table, which points to a second table, which points to the cluster's place in the file. The two levels mean that only the parts of the map that are in use have to exist. Three features follow from the map:

- **Growing on demand.** A cluster that was never written has no entry, so it takes no space.
- **A base image.** The file's header can name a **backing file**. When a cluster has no entry, QEMU reads it from there. Writes always go to the new file, so many guests can share one base.
- **Internal snapshots.** Each cluster has a count of how many maps use it. Taking a snapshot saves a copy of the map and raises the counts. A cluster that is used twice is copied before it is changed.

There are two costs, which are this lesson's own reasoning and not the specification's. Finding a block can take extra reads, and the overlay is useless without its base. If someone changes or moves the backing file, every image built on it breaks. Compare this with container layers in the primer: the same idea, applied to disk clusters instead of files.

</details>

Three `virsh` commands cover the everyday storage jobs:

```text
virsh pool-list --all                          # the pools and whether they're active
virsh vol-list default                         # the volumes in a pool named default
virsh vol-create-as default vm2.qcow2 20G --format qcow2
```

- `pool-list` lists the storage pools; `--all` includes inactive ones too.
- `vol-list default` lists the volumes (disk files, for a `dir` pool) in the pool named `default`.
- `vol-create-as` creates a new volume. Its arguments, in order: the pool (`default`), the new volume's name (`vm2.qcow2`) and its size (`20G`, 20 gibibytes). `--format qcow2` makes it a copy-on-write image rather than a raw file.

Watch out for one misleading name: `libvirt`'s documentation admits that stopping a pool is "somewhat unfortunately" called `pool-destroy`. For a network share, it only unmounts the share—it never touches the data inside.

## Networks: the default NAT network

**The plain idea.** A guest needs a virtual network card and something to plug it into. `libvirt` builds virtual networks on the host using a software bridge, handing out addresses and forwarding traffic to the real network.

Out of the box, `libvirt` ships one network named `default`. Its XML definition is ten lines long:

```xml
<network>
  <name>default</name>
  <bridge name='virbr0'/>
  <forward/>
  <ip address='192.168.122.1' netmask='255.255.255.0'>
    <dhcp>
      <range start='192.168.122.2' end='192.168.122.254'/>
    </dhcp>
  </ip>
</network>
```

Read it top to bottom:

- **Bridge**: `virbr0` on the host, where the host itself holds `192.168.122.1/24` as the guests' default gateway.
- **Addresses**: guests receive **Internet Protocol (IP)** addresses via the **Dynamic Host Configuration Protocol (DHCP)** from `192.168.122.2` through `192.168.122.254`.
- **Forwarding**: `<forward/>` with no mode defaults to **Network Address Translation (NAT)**. Traffic heading out to the physical network leaves with the guest's IP address translated to the host's own address.

`libvirt`'s network documentation spells out the consequence: inbound connections from other networks on your **Local Area Network (LAN)** are all prohibited, while guests and the host can reach each other freely. A guest on `default` can reach the internet, but a laptop on the host's LAN can't initiate a connection to the guest. To let the LAN reach a guest directly, you attach the guest to a host bridge that holds the host's physical network card instead (`--network bridge=br0` in `virt-install`, where `br0` is the bridge's name).

**Why NAT is the default.** The libvirt networking page says that a virtual switch runs in NAT mode by default and that a new installation comes with such a switch ([libvirt, Virtual Networking](https://wiki.libvirt.org/VirtualNetworking.html)). It gives no reason. What follows is this lesson's own reasoning, not libvirt's.

NAT works wherever the host itself has a connection: nobody has to reserve addresses on the LAN, and the host's network card needs no changes. It also keeps a freshly installed guest out of reach of the LAN. The price is the one above, that nobody outside can start a connection to it.

A bridge turns this round. The guest is a full member of the LAN, with an address from the LAN's own range and with everything on the LAN able to reach it.

Four `virsh` commands manage the virtual networks:

```text
virsh net-list --all                 # the networks and whether they start at boot
virsh net-start default              # start it now
virsh net-autostart default          # start it at every boot
virsh net-dhcp-leases default        # which guest got which address
```

- `net-list --all` lists every virtual network, active or not, and whether each starts at boot.
- `net-start default` starts the network named `default` now; `net-autostart default` marks it to start at every boot.
- `net-dhcp-leases default` shows the addresses the network's DHCP service has handed out, so you can find which guest got which address.

On Debian, `default` is not started automatically and is available only for `qemu:///system` domains. Because `virtnetworkd` is system-only, `qemu:///session` guests typically use QEMU's user-mode networking instead (`--network user` in `virt-install`), which `virt-install`'s manual calls "a very limited form of NAT".

```show
title: A guest on the default network
text: Step through a new guest getting an address on virbr0, reaching the internet through the host, and a connection from the LAN that doesn't get in.
simplifies: One guest and one outbound connection; the host's firewall rules and the name server on virbr0 are left out. The guest's address and the LAN address are examples.
stage:
  nodes:
    vm1: {at: [60, 60], kind: server, label: guest vm1}
    br: {at: [380, 60], kind: switch, label: virbr0 192.168.122.1}
    host: {at: [380, 260], icon: "🐧", label: KVM host}
    lan: {at: [720, 260], kind: cloud, label: LAN and internet}
  links: [vm1-br, br-host, host-lan]
simulate:
  - caption: vm1 boots and asks for an address with DHCP. Its virtual network card is plugged into the bridge virbr0.
    send: [{from: vm1, to: br, label: DHCP request, color: "#1c7ed6"}]
  - caption: libvirt's DHCP service on the default network answers from its range, giving vm1 192.168.122.10 and the gateway 192.168.122.1.
    send: [{from: br, to: vm1, label: 192.168.122.10, color: "#2b8a3e"}]
    ports: {vm1:br: {text: 192.168.122.10, tone: ok}}
  - caption: vm1 opens a connection to a server on the internet. It goes to the gateway, which is the host itself.
    send: [{path: [vm1, br, host], label: to the internet, color: "#1c7ed6"}]
  - caption: The host translates vm1's address into its own and forwards the packet out of its real network card. The reply comes back to the host and is translated back to vm1.
    send: [{from: host, to: lan, label: from the host's address, color: "#1c7ed6"}, {path: [lan, host, br, vm1], label: reply, color: "#2b8a3e"}]
    ports: {host:lan: {text: NAT, tone: info}}
  - caption: A machine on the LAN tries to open a connection to vm1. NAT mode prohibits inbound connections from other networks, so it is dropped at the host.
    send: [{from: lan, to: host, label: new connection, color: "#c92a2a", drop: inbound blocked}]
    ports: {host:lan: {text: inbound blocked, tone: bad}}
  - caption: On the default network, vm1 can reach out and get replies, and the host and guests reach each other freely, but nothing on the LAN can start a connection to it. To make a guest reachable from the LAN, attach it to a host bridge that holds the host's physical network card instead.
```

## Creating a virtual machine with virt-install

**The plain idea.** Rather than writing domain XML by hand, administrators use `virt-install`. You pass a few high-level choices, and `virt-install` generates the XML, creates the disk image and starts the guest.

Its manual lists three minimum ingredients: memory, storage and an installation method (unless you specify or auto-detect an operating system profile, which fills in sensible defaults). Since 2022, `virt-install` refuses to proceed if it can't tell which operating system you are installing. It names systems from a built-in operating system (OS) database (such as `debian12` or `debian13`); `virt-install --osinfo list` shows the names it knows.

**Installing from an installer image.** The classic route attaches a distribution's installer ISO (a disk image of an installer). This is Debian's wiki example: a Debian 12 network installer on the host, 1024 mebibytes of memory and a new 10 gibibyte disk.

```text
virt-install --virt-type kvm --name bookworm-amd64 \
  --cdrom ~/iso/Debian/debian-12.0.0-amd64-netinst.iso \
  --os-variant debian12 \
  --disk size=10 --memory 1024
```

The `\` at the end of a line continues the same command on the next line.

| Option | What it means |
|---|---|
| `--virt-type kvm` | use KVM acceleration |
| `--name bookworm-amd64` | the new domain's name |
| `--cdrom …netinst.iso` | attach this installer image as a Compact Disc Read-Only Memory (CD-ROM) and boot from it |
| `--os-variant debian12` | the operating system being installed; `--os-variant` is the older name of `--osinfo` |
| `--disk size=10` | create a new 10 gibibyte disk "in the default image location for the hypervisor", in `qcow2` unless you say otherwise |
| `--memory 1024` | give the guest 1024 mebibytes of memory |

There is no `--network` option, so the guest gets one network card: on a host bridge with a physical card if there is one, otherwise on `default`. The installer then opens in a graphical window; `--graphics none` with a serial console runs it as plain text instead.

**Booting from a cloud image.** Modern Linux distributions also publish pre-installed cloud disk images, such as `debian-13-genericcloud-amd64.qcow2` from `cloud.debian.org`. There is no installer to step through: you import the disk directly.

A common pattern creates a new 20 GiB disk using the downloaded cloud image as its `backing_store`. Just like container layers, the base cloud image is never modified and can back many guests at once.

**Why a finished image instead of an installer?** This is the lesson's own reasoning. An installer asks questions and copies packages, for every machine, every time. With an image that work is done once by whoever built it, and each new guest starts from the same known state. What can't be in the image is anything that must differ between guests, such as the host name, the users and the keys. That gap is the reason cloud-init exists. The reading on provisioning, containers-reading-provisioning, takes it from there.

Because cloud images ship with locked login accounts by default, you also need a way to get in. `virt-install`'s `--cloud-init` option builds a tiny `cloud-init` configuration disk attached for the first boot only—for example, placing your SSH public key into root's account. Here is the whole command:

```text
virt-install --connect qemu:///system --name vm1 \
  --memory 2048 --vcpus 2 --osinfo debian13 \
  --disk size=20,backing_store=/var/lib/libvirt/images/debian-13-genericcloud-amd64.qcow2 \
  --import --cloud-init root-ssh-key=/root/.ssh/id_ed25519.pub \
  --network network=default --graphics none --noautoconsole
```

| Option | What it means |
|---|---|
| `--connect qemu:///system` | talk to the system daemon, so the guest is a server guest |
| `--name vm1` | the new domain's name |
| `--memory 2048 --vcpus 2` | 2048 mebibytes of memory and two virtual processors |
| `--osinfo debian13` | the operating system on the disk, from the OS database |
| `--disk size=20,backing_store=…qcow2` | a new 20 gibibyte disk that reads through to the downloaded cloud image, which itself stays unchanged |
| `--import` | skip the installation and boot straight from that disk |
| `--cloud-init root-ssh-key=…id_ed25519.pub` | build the first-boot `cloud-init` disk; `root-ssh-key=` puts this public key in root's account |
| `--network network=default` | plug the guest's network card into the libvirt network named `default` |
| `--graphics none` | no graphical display; use the serial console |
| `--noautoconsole` | return at once instead of attaching to the guest's console |

Once the guest boots, `virsh domifaddr vm1` (the domain's interface addresses) or `virsh net-dhcp-leases default` gives its IP address, and you connect with `ssh`. The **Linux Professional Institute Certification level 1 (LPIC-1)** exam specifically expects awareness of `cloud-init`.

```quiz
question: "You import a cloud image as a new guest with virt-install without configuring any logins. Why might you be unable to log in on its console?"
choices:
  - text: "Cloud images ship with locked accounts; cloud-init is the way to set a password or an SSH key"
    correct: true
    why: "virt-install's manual says distro cloud images have locked login accounts by default, and cloud-init initializes them."
  - text: "Importing skips the boot, so the guest never starts"
    why: "Importing skips only the installation; the guest boots from the disk you gave."
  - text: "Guests on the default network can't have a console"
    why: "The console is a serial port, not a network connection; the network makes no difference to it."
```

## Snapshots

**The plain idea.** A snapshot captures a guest's state at a point in time—say, right before a kernel upgrade—so you can roll back if something breaks.

`libvirt`'s snapshot documentation describes three kinds:

- **Disk snapshot**: saves the virtual disks only.
- **Memory snapshot**: saves the guest's running memory state.
- **Full system snapshot**: saves both disk and memory, letting the guest resume "with symptoms similar to hibernation".

Disk snapshots can be **internal** (a format like `qcow2` stores the snapshot and all later changes inside the same file) or **external** (the snapshot stays in one file while new writes go into a separate file).

**What each kind costs.** This is the lesson's own reasoning.

- **Internal.** An internal snapshot is one tidy file, but it needs a format that supports it, and it shares the fate of that file.
- **External.** An external snapshot works with any format underneath, because the old file just stops changing. In return you get a chain. The newest file holds only the changes, so it needs every file before it, and deleting one from the middle by hand destroys the disk.
- **With memory.** Including memory means saving the guest's memory too, but it is the only kind that lets the guest carry on without a restart.

Three `virsh` commands take, list and go back to a snapshot:

```text
virsh snapshot-create-as vm1 before-upgrade "before the kernel update"
virsh snapshot-list vm1
virsh snapshot-revert vm1 before-upgrade
```

- `snapshot-create-as` takes a snapshot of the domain `vm1`. The next argument is the snapshot's name, `before-upgrade`, and the quoted text is a description for people to read.
- `snapshot-list vm1` lists the domain's snapshots.
- `snapshot-revert vm1 before-upgrade` puts the domain back to that snapshot.

Keep three warnings in mind:

1. A disk-only snapshot of a running guest is "likely to be only crash-consistent": the disk looks as if the power cord were suddenly pulled.
2. Reverting a snapshot (`snapshot-revert`) is destructive: everything written or changed since the snapshot is lost.
3. A snapshot is not a backup. An internal snapshot lives inside the very same disk file it is meant to protect.

## A virtual machine against a container

Both technologies isolate workloads, and both start from an image. Everything else flows from one difference: the kernel.

**Why the boundary is stronger.** This comparison is the lesson's own reasoning. Compare what stands between two workloads. A container's processes ask the host's kernel for everything, through the full set of system calls. A guest does that with its own kernel, and reaches the host only through the narrow gap of trapped instructions and virtual devices. Less code to attack isn't the same as none, though. QEMU's own documentation lists the guest among the things it must not trust, and treats a way out of a guest as a security bug ([QEMU security](https://www.qemu.org/docs/master/system/security.html)).

The bill for that gap is a second kernel, a boot and a block of memory per guest. Much recent work tries to shrink it. Firecracker, built at Amazon for its Lambda and Fargate services, keeps KVM but replaces QEMU with a new, specialized virtual machine monitor ([Agache and others](https://www.usenix.org/system/files/nsdi20-paper-agache.pdf)).

| | Virtual machine | Container |
|---|---|---|
| Kernel | its own, booted inside the guest | the host's, shared with every container |
| Boot | firmware, boot loader, kernel, initial RAM file system (`initramfs`), init | no boot: the container's first process starts on the running kernel |
| Hardware | virtual processors, memory, disks and network cards from QEMU | none of its own; namespaces limit what its processes see |
| Seen from the host | one QEMU process, with its threads as virtual processors | the container's own processes |
| Other operating systems | yes, any system the virtual hardware can boot | only programs built for the host's kernel |

You can see that shared kernel on any PYITE lab node. Even though the node runs Debian 13 user space, `uname -r` (which prints the running kernel's release) shows the PYITE VM's Ubuntu kernel, `6.8.0-151-generic` when this was written. A real VM would report its own kernel. `systemd-reading-boot` walks through the full boot process a VM goes through and a container skips. LPIC-1 objective 102.6, "Linux as a virtualization guest", asks you to understand "the general concept of virtual machines and containers".

## Why the labs can't run a virtual machine

**The plain idea.** Running a virtual machine inside another virtual machine is called **nested virtualization**. The Linux KVM documentation names three layers:

- **L0**: the physical bare-metal host.
- **L1**: a virtual machine that can itself act as a "guest hypervisor" and run KVM.
- **L2**: the "nested guest" running inside L1.

For a PYITE lab node to start a KVM guest, the PYITE VM would have to be an L1 guest hypervisor. It isn't.

<details class="deeper"><summary>Going deeper: how nesting works when the processor doesn't help</summary>

Why would anyone want this? The authors of the Turtles Project gave two reasons in 2010. Ordinary operating systems were gaining hypervisors of their own; Windows 7 already ran an older Windows version in a virtual machine. And customers renting virtual machines might want to run a hypervisor of their choice inside them ([Ben-Yehuda and others](https://www.usenix.org/legacy/event/osdi10/tech/full_papers/Ben-Yehuda.pdf)).

The x86 processor had no support for it: it knew one hypervisor and its guests, not a hypervisor inside a guest. So the outermost hypervisor, L0, has to play a trick. When L1 believes it is starting its guest L2, that instruction traps to L0. L0 combines L1's wishes with its own and starts L2 itself, as if L2 were its own guest. When L2 stops, control goes to L0 first, which decides whether to handle the stop or to pass it on to L1.

One stop of the inner guest can therefore turn into many, since every privileged thing L1 does while handling it traps as well. The paper is largely about removing such stops. It also shows why nesting is something the outer layer must offer. L1 can't add it alone, which is the position the PYITE VM is in.

</details>

**What a lab node shows.** On macOS, PYITE runs its VM with Lima using Apple's `Virtualization.framework` (Lima's `vz` type) on a 64-bit Arm processor. This output was captured on a throwaway lab node (hostname `srv1`), as root:

```console
root@srv1:~# uname -m
aarch64
root@srv1:~# ls -l /dev/kvm
ls: cannot access '/dev/kvm': No such file or directory
root@srv1:~# grep -c -E 'vmx|svm' /proc/cpuinfo
0
root@srv1:~# ls /sys/module/kvm/parameters
halt_poll_ns
halt_poll_ns_grow
halt_poll_ns_grow_start
halt_poll_ns_shrink
root@srv1:~# systemd-detect-virt
docker
root@srv1:~# systemd-detect-virt --vm
apple
```

| Command | Result | What it means |
|---|---|---|
| `uname -m` (the machine's hardware type) | `aarch64` | a 64-bit Arm processor |
| `ls -l /dev/kvm` | no such file | QEMU has no KVM device to open |
| `grep -c -E 'vmx\|svm' /proc/cpuinfo` | `0` | says nothing here: `vmx` and `svm` are x86 flags, and this is an Arm processor |
| `ls /sys/module/kvm/parameters` | four settings | the `kvm` module is in the kernel (the VM's kernel is built with `CONFIG_KVM=y`), but it has no hardware support to use; the setting names themselves don't matter here |
| `systemd-detect-virt` | `docker` | it names the innermost layer it finds: the node is a container |
| `systemd-detect-virt --vm` | `apple` | `--vm` asks only about virtual machines: underneath is Apple's virtualization framework |

**Why `/dev/kvm` is missing.** The PYITE VM's kernel log, from its last boot, explains it in two lines. (It was read on the PYITE VM itself, since the nodes share its kernel.)

```text
lima-pyite kernel: CPU: All CPU(s) started at EL1
lima-pyite kernel: kvm [1]: HYP mode not available
```

Each line starts with the VM's hostname (`lima-pyite`) and `kernel:`, meaning the kernel wrote it. The first says every processor started at `EL1`. The second is KVM reporting that hypervisor mode, `EL2`, isn't there.

Because the VM's kernel booted at exception level `EL1` rather than `EL2` (which the kernel calls hypervisor mode), KVM's Arm start-up code finds no hypervisor mode and exits with "no such device" (`-ENODEV`). `/dev/kvm` is never created. Because every lab node shares that same kernel, none of them has `/dev/kvm` either.

**Could nesting be turned on?** Lima does have a `nestedVirtualization` option, which is off by default. Its documentation notes that with `vz`, nesting requires Apple M3 or later hardware on macOS 15 or later, and the guest's QEMU needs `-cpu host`. PYITE's VM definition (`vm/pyite.yaml`) leaves it off because PYITE also runs on older chips. That is why the hands-on labs use containers and this lesson shows the KVM and `libvirt` commands instead of having you run them.

```show
title: Four layers, and where KVM stops
text: Step down from the Mac to a lab node and see where the virtualization extensions stop being handed on.
simplifies: The layers as PYITE runs them on macOS with Lima's vz type; other hosts run the VM differently, and a VM with nesting turned on would pass EL2 down.
stage:
  nodes:
    mac: {at: [60, 60], icon: "💻", label: "L0: macOS host"}
    vm: {at: [380, 60], icon: "🐧", label: "L1: PYITE VM kernel"}
    node: {at: [380, 260], kind: server, label: lab node srv1}
    l2: {at: [720, 260], icon: "🖥", label: "L2: a guest"}
  links: [mac-vm, vm-node, node-l2]
simulate:
  - caption: macOS owns the processor's hypervisor level and runs the PYITE VM through Apple's Virtualization.framework. The VM is an L1 guest.
    send: [{from: mac, to: vm, label: runs the VM, color: "#1c7ed6"}]
    ports: {vm:mac: {text: nesting off, tone: muted}}
  - caption: The VM's kernel starts at EL1, not EL2. KVM finds no hypervisor mode, logs HYP mode not available, and creates no /dev/kvm.
    ports: {vm:mac: {text: started at EL1, tone: warn}}
  - caption: The lab node is a container on that same kernel. It sees what the kernel offers, so it has no /dev/kvm either.
    send: [{from: vm, to: node, label: shared kernel, color: "#2b8a3e"}]
    ports: {node:vm: {text: no /dev/kvm, tone: warn}}
  - caption: A KVM guest started in the node would need /dev/kvm. QEMU could only fall back to TCG emulation, translating every instruction in software; the labs don't try either.
    send: [{from: node, to: l2, label: KVM guest, color: "#c92a2a", drop: no /dev/kvm}]
    ports: {node:l2: {text: not possible, tone: bad}}
  - caption: The hypervisor level stops at the PYITE VM, so no lab node can run a KVM guest. That is why this lesson is a reading, with captured output, rather than a lab.
```

## The module and the certifications

The **Linux Foundation Certified System Administrator (LFCS)** exam's "Operations Deployment" domain (25% of the exam) lists "Manage Virtual Machines (libvirt)" right next to "Configure container engines, create and manage containers". This reading covers the first; the Podman labs cover the second. LPIC-1 objective 102.6 tests the concepts: virtual machines and containers, deployment images and `cloud-init`. The current **Red Hat Certified System Administrator (RHCSA)** objectives for **Red Hat Enterprise Linux (RHEL)** 10 do not include virtual machines.

## Summary

- A hypervisor gives each guest virtual hardware and steps in when the guest does something privileged or touches a device.
- KVM, in the kernel, runs the guest's instructions on the real processor. QEMU, an ordinary process, models the devices. Each running virtual machine is one QEMU process.
- Without the KVM device file, QEMU can still run guests by translating every instruction, which is slower and which its documentation doesn't treat as a security boundary.
- libvirt manages domains, storage and networks. The system connection is for server guests and amounts to root; the session connection is your own.
- Shutdown asks the guest to stop. Destroy cuts its power, but leaves its disks and its definition in place.
- On the default NAT network, guests reach out and the host reaches them, but the LAN can't start a connection to them. A bridge changes that.
- A cloud image skips the installer. Its accounts are locked, so cloud-init has to provide the way in.
- A snapshot is not a backup, and reverting one loses everything written since.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Host and guest | The machine that runs the hypervisor, and an operating system inside a virtual machine | Concepts for this lesson |
| Trap | The processor pausing the guest and handing control to the hypervisor | What a hypervisor does |
| TCG | QEMU's Tiny Code Generator, which translates guest code in software | What a hypervisor does |
| KVM | The hypervisor built into the Linux kernel | KVM and QEMU: two halves of one virtual machine |
| MMIO | Memory-mapped input/output: talking to a device by reading and writing memory addresses | KVM and QEMU: two halves of one virtual machine |
| Domain | libvirt's name for a virtual machine, described in XML | libvirt: one manager for many virtual machines |
| Persistent, transient | A domain whose definition libvirt keeps, and one that vanishes when it stops | libvirt: one manager for many virtual machines |
| Storage pool, volume | Storage set aside for virtual machines, and one piece of it used as a virtual disk | Storage pools and volumes |
| qcow2 | QEMU's copy-on-write disk format, which grows as the guest writes and can sit on a read-only base | Storage pools and volumes |
| Cloud image | A disk image with the system already installed, imported instead of installed | Creating a virtual machine with virt-install |
| Crash-consistent | A disk state like the one after a sudden power cut | Snapshots |
| Nested virtualization | Running a virtual machine inside another virtual machine | Why the labs can't run a virtual machine |

## Check your understanding

1. A colleague says "KVM is the hypervisor, so we don't need QEMU". What does each one do while a guest writes to its disk?

   <details class="deeper"><summary>Answer</summary>

   KVM runs the guest's instructions on the real processor and stops it when it touches a device KVM can't handle. QEMU, in user space, models the disk controller: it receives the `KVM_EXIT_MMIO` exit, writes the block to the host's disk image file and lets KVM resume the guest. Without QEMU (or a similar user-space program), there is no virtual hardware.

   </details>

2. On a new server, `ls -l /dev/kvm` reports that the file doesn't exist. Name two reasons it might be missing: one for a physical x86 server and one for a guest that is itself a virtual machine.

   <details class="deeper"><summary>Answer</summary>

   On a physical x86 server, the processor may lack virtualization extensions or have them turned off in firmware (no `vmx` or `svm` in `/proc/cpuinfo`), or the `kvm-intel` or `kvm-amd` kernel module isn't loaded. Inside a virtual machine, the host may not pass virtualization extensions down (no nested virtualization), as in the PYITE VM, whose Arm kernel started at `EL1` and logged `HYP mode not available`.

   </details>

3. Why is membership of the `libvirt` group treated like root access?

   <details class="deeper"><summary>Answer</summary>

   It grants a read-write connection to `qemu:///system`, which `libvirt`'s documentation says typically equals a root shell: the system daemon runs as root and can attach the host's disks and devices to guests.

   </details>

4. A guest on the `default` network runs a web server. You can reach it from the host, but not from your laptop on the same LAN. Why, and what would you change?

   <details class="deeper"><summary>Answer</summary>

   The `default` network uses NAT, which prohibits inbound connections from other networks while letting the host and guests reach each other freely. Attach the guest to a host bridge that holds the host's physical network card instead (in `virt-install`, `--network bridge=...` with the bridge's name).

   </details>

5. You take a disk-only snapshot of a running database guest, upgrade it, and the upgrade fails. What do you lose when you revert the snapshot, and why might the database still need repair afterwards?

   <details class="deeper"><summary>Answer</summary>

   You lose everything written since the snapshot. A disk-only snapshot of a running guest is only crash-consistent, like a sudden power cut, so the database may need to recover its journal on boot. A full system snapshot (disk plus memory) resumes the guest right where it was.

   </details>

## Where you'll see this

- `containers-primer`: a container as a process with namespaces and control groups, images and layers, and how a virtual machine's own kernel differs.
- `containers-podman`: the hands-on series on running containers with Podman, the "container engines" half of the LFCS objective:
  - `containers-podman-run`: starting, listing, inspecting and stopping containers with `podman run`, `ps`, `logs`, `exec` and `stop`.
  - `containers-podman-images`: pulling images from a registry and building from a Containerfile.
- `systemd-reading-boot`: the boot sequence from firmware to a login prompt, which every virtual machine goes through and a container skips.

## Reference

- Avi Kivity, Yaniv Kamay, Dor Laor, Uri Lublin and Anthony Liguori, ["kvm: the Linux Virtual Machine Monitor"](https://www.kernel.org/doc/ols/2007/ols2007v1-pages-225-230.pdf), Proceedings of the Linux Symposium 2007, Ottawa: IBM's VM system, VMware's software-only monitor and Xen's paravirtualization (1 Background), x86 notoriously difficult to virtualize, `popf`, guest mode, state switch and exit reason reporting (2 x86 Hardware Virtualization Extensions), virtual machines as normal Linux processes (Abstract), reusing the scheduler, `top` and `kill` (6 Linux Integration)
- [Kernelnewbies, Linux 2.6.20](https://kernelnewbies.org/Linux_2_6_20): released 5 February 2007, KVM merged as a driver for Intel's and AMD's hardware virtualization extensions
- [Linux kernel documentation, "The Definitive KVM API Documentation"](https://docs.kernel.org/virt/kvm/api.html): `/dev/kvm`, system, VM and vcpu ioctls, `KVM_CREATE_VM`, `KVM_CREATE_VCPU`, `KVM_SET_USER_MEMORY_REGION` with `userspace_addr`, `KVM_RUN`, `KVM_EXIT_MMIO`
- [Linux kernel documentation, "Running nested guests with KVM"](https://docs.kernel.org/virt/kvm/x86/running-nested-guests.html): the L0, L1 and L2 terms
- [Linux kernel documentation, "Booting AArch64 Linux"](https://docs.kernel.org/arch/arm64/booting.html): exception levels, entry at EL2 recommended for the virtualization extensions, or EL1
- [Linux kernel documentation, "x86 Feature Flags"](https://docs.kernel.org/arch/x86/cpuinfo.html): `/proc/cpuinfo` shows features the kernel has enabled and supports
- [Linux kernel source, arch/x86/include/asm/cpufeatures.h](https://github.com/torvalds/linux/blob/master/arch/x86/include/asm/cpufeatures.h): `vmx` "Hardware virtualization", `svm` "Secure Virtual Machine"
- [Linux kernel source, arch/arm64/kvm/arm.c](https://github.com/torvalds/linux/blob/master/arch/arm64/kvm/arm.c) and [arch/arm64/kernel/smp.c](https://github.com/torvalds/linux/blob/master/arch/arm64/kernel/smp.c): "HYP mode not available" returning `-ENODEV`, "All CPU(s) started at EL1"
- [KVM project main page](https://linux-kvm.org/page/Main_Page): `kvm.ko`, `kvm-intel.ko`, `kvm-amd.ko`, private virtualized hardware per virtual machine
- [QEMU documentation, "Introduction" to system emulation](https://www.qemu.org/docs/master/system/introduction.html): the virtual model of a machine, the accelerators table (KVM, HVF, TCG and others), TCG purely emulated
- [libvirt, Connection URIs](https://libvirt.org/uri.html): `qemu:///system`, `qemu:///session`, the default URI order (`LIBVIRT_DEFAULT_URI`, `uri_default`, probing)
- [libvirt, QEMU/KVM/HVF hypervisor driver](https://libvirt.org/drvqemu.html): the remote URI forms, system against session privileges, QEMU's user and group in `qemu.conf`
- [libvirt, Daemons](https://libvirt.org/daemons.html): `libvirtd` against modular daemons (`virtqemud`, `virtnetworkd` system-only, `virtstoraged`), system mode equal to a root shell
- [libvirt, Domain XML format](https://libvirt.org/formatdomain.html): the `domain` element, its `type`, inactive machines without an id
- [libvirt, Network XML format](https://libvirt.org/formatnetwork.html): `<forward>` defaulting to `nat`, NAT's translation, inbound connections prohibited
- [libvirt source, the default network definition](https://gitlab.com/libvirt/libvirt/-/blob/master/src/network/default.xml.in): `virbr0`, `192.168.122.1`, the DHCP range
- [libvirt, Storage Management](https://libvirt.org/storage.html): pools and volumes, the `dir` pool, `pool-destroy` only stopping a pool
- [libvirt, Snapshot XML format](https://libvirt.org/formatsnapshot.html): disk, memory and full system snapshots, internal and external, crash-consistent
- [virsh(1)](https://libvirt.org/manpages/virsh.html): `list` and its states, `start`, `shutdown`, `destroy`, `reboot`, `suspend`, `autostart`, `dominfo`, `console` and `^]`, `define`, `create`, `undefine`, `dumpxml`, `edit`, `pool-list`, `vol-list`, `vol-create-as`, `net-list`, `net-dhcp-leases`, `domifaddr`, `snapshot-create-as`, `snapshot-list`, `snapshot-revert`
- [virt-install(1)](https://github.com/virt-manager/virt-manager/blob/main/man/virt-install.rst): `--connect`, `--osinfo` and its 2022 requirement, `--disk` with `size` and `backing_store`, `--cdrom`, `--import`, `--network`, `--graphics none`, `--noautoconsole`, `--cloud-init`, the examples
- [Debian Wiki, KVM](https://wiki.debian.org/KVM): `qemu-system libvirt-daemon-system`, the `libvirt` group, the session default for normal users, `LIBVIRT_DEFAULT_URI`, the default network not started automatically and system-only, the virt-install example
- [Debian cloud images](https://cloud.debian.org/images/cloud/): `debian-13-genericcloud-amd64.qcow2`
- [libosinfo database, Debian 13](https://gitlab.com/libosinfo/osinfo-db/-/blob/main/data/os/debian.org/debian-13.xml.in): the short id `debian13`
- [Lima, default.yaml template](https://github.com/lima-vm/lima/blob/master/templates/default.yaml): `nestedVirtualization` (default off, `vz` on Apple M3 or later with macOS 15 or later, `-cpu host`), `vmType` defaulting to `vz`
- [systemd-detect-virt(1)](https://www.freedesktop.org/software/systemd/man/latest/systemd-detect-virt.html): `docker`, `apple` (Apple virtualization framework), `--vm`, innermost detection
- [Linux Foundation, LFCS](https://training.linuxfoundation.org/certification/linux-foundation-certified-sysadmin-lfcs/): "Operations Deployment" 25 %, "Manage Virtual Machines (libvirt)"
- [Linux Professional Institute (LPI), LPIC-1 exam 101 objectives, version 5.0](https://www.lpi.org/our-certifications/exam-101-objectives/): objective 102.6 "Linux as a virtualization guest"
- [Red Hat, EX200 RHCSA exam objectives](https://www.redhat.com/en/services/training/ex200-red-hat-certified-system-administrator-rhcsa-exam): based on RHEL 10, no virtual machine objectives
- PYITE `vm/pyite.yaml`: `vmType: vz`, no `nestedVirtualization`
- R. J. Creasy, ["The Origin of the VM/370 Time-Sharing System"](https://pages.cs.wisc.edu/~stjones/proj/vm_reading/ibmrd2505M.pdf), IBM Journal of Research and Development, volume 25, number 5, 1981: the Cambridge group, CP-40 in 1966, VM/370 in 1972
- Gerald Popek and Robert Goldberg, "Formal Requirements for Virtualizable Third Generation Architectures", Communications of the ACM, volume 17, number 7, 1974, pages 412 to 421: the original paper, which this lesson reads through the Robin and Irvine summary below (it could not be opened directly)
- John Scott Robin and Cynthia E. Irvine, ["Analysis of the Intel Pentium's Ability to Support a Secure Virtual Machine Monitor"](https://www.usenix.org/legacy/events/sec2000/full_papers/robin/robin.pdf), USENIX Security Symposium, 2000: sensitive and privileged instructions, trap and emulate, the seventeen problem instructions
- Paul Barham and others, ["Xen and the Art of Virtualization"](https://www.cl.cam.ac.uk/research/srg/netos/papers/2003-xensosp.pdf), Symposium on Operating Systems Principles (SOSP), 2003: paravirtualization, and why on x86
- Fabrice Bellard, ["QEMU, a Fast and Portable Dynamic Translator"](https://www.usenix.org/legacy/event/usenix05/tech/freenix/full_papers/bellard/bellard.pdf), USENIX Annual Technical Conference, FREENIX Track, 2005: what QEMU was for, the translation cache
- [QEMU documentation, "Security"](https://www.qemu.org/docs/master/system/security.html): the guest as untrusted, and no such guarantee for translated guests
- Rusty Russell, ["virtio: Towards a De-Facto Standard For Virtual I/O Devices"](https://www.ozlabs.org/~rusty/virtio-spec/virtio-paper.pdf), IBM OzLabs: eight virtualization systems with their own drivers, the ring of buffers, batching notifications
- [libvirt, "Goals"](https://libvirt.org/goals.html): a common and stable layer, single-host operations
- [libvirt, "Virtual Networking"](https://wiki.libvirt.org/VirtualNetworking.html): the default virtual switch is in NAT mode (no reason given)
- [QEMU documentation, "Qcow2 Image File Format"](https://www.qemu.org/docs/master/interop/qcow2.html): clusters, the two tables, reference counts, the backing file name, snapshots
- Alexandru Agache and others, ["Firecracker: Lightweight Virtualization for Serverless Applications"](https://www.usenix.org/system/files/nsdi20-paper-agache.pdf), Symposium on Networked Systems Design and Implementation (NSDI), 2020: a smaller program on top of KVM, for Lambda and Fargate
- Muli Ben-Yehuda and others, ["The Turtles Project: Design and Implementation of Nested Virtualization"](https://www.usenix.org/legacy/event/osdi10/tech/full_papers/Ben-Yehuda.pdf), Symposium on Operating Systems Design and Implementation (OSDI), 2010: why nesting is wanted, and how L0 runs L2 for L1
- Measured 2026-12-15 on a throwaway lab node (image `pyite/linux:lc-test`, Debian 13) in the PYITE VM (Lima 2.3.0, `vz`, aarch64, kernel 6.8.0-151-generic): no `/dev/kvm`, `vmx|svm` count 0, `/sys/module/kvm/parameters`, `systemd-detect-virt` `docker` and `--vm` `apple`, `CONFIG_KVM=y`; the VM's kernel log `CPU: All CPU(s) started at EL1` and `kvm [1]: HYP mode not available`
