# From power on to a login prompt

## Before you start

Read `systemd-primer` first, where you met process 1, units, `default.target`, and how targets replace runlevels. This lesson starts earlier, at the power button, and hands off where that primer began.

This is a reading, not a lab. PYITE's lab containers share the kernel of the PYITE virtual machine (VM): they have no firmware, no boot loader, and no initial random access memory (RAM) file system of their own. Inside a container, systemd simply starts in a running environment, so the commands and outputs here are shown and explained rather than run.

## The big picture

You press the power button on a server, and a minute later a login prompt appears. When the server hangs or drops to an unfamiliar prompt instead, the first troubleshooting question is always the same: **which stage stopped?**

Starting a Linux machine is a five-stage relay race. Five programs run one after another, and each stage's main job is to find, load, and hand control to the next:

1. **Firmware** wakes up the hardware and starts the boot loader.
2. **The boot loader** loads the kernel and a temporary helper archive into memory.
3. **The kernel** starts and unpacks that helper archive.
4. **The temporary root file system** loads storage drivers and mounts the real root disk.
5. **systemd** takes over as process 1 and brings up the rest of the system.

## Concepts for this lesson

- **Firmware**: the program stored on the motherboard that runs first. It checks the hardware and loads a boot loader from disk. Two kinds exist: the older Basic Input/Output System (BIOS) and the Unified Extensible Firmware Interface (UEFI).
- **Boot loader**: a small program that loads the Linux kernel into RAM and passes it its startup settings. On most Linux servers this is the GRand Unified Bootloader (GRUB) version 2, or GRUB 2.
- **Kernel command line**: a single line of text the boot loader hands to the kernel, such as `root=... ro quiet`. You can edit it for one boot from the boot loader's menu to reach recovery shells.
- **Initial RAM file system (initramfs)**: a small archive of drivers and tools that the kernel unpacks into memory and runs first. Its job is to find and mount the real root file system.
- **Default target**: the systemd target (`default.target`) that the system boots into normally, covered in `systemd-primer`.

```mermaid
flowchart TD
  FW["firmware<br/>BIOS or UEFI"] --> BL["boot loader<br/>GRUB 2"]
  BL --> K["kernel<br/>+ command line"]
  K --> IR["initramfs<br/>finds the root"]
  IR --> SR["switch root<br/>to the real /"]
  SR --> SD["systemd<br/>process 1"]
  SD --> DT["default.target<br/>login prompt"]
```

```show
title: One boot, stage by stage
text: Step through a server's boot, from the firmware to the default target. Each stage loads the next and steps aside.
simplifies: One disk, one kernel and no encryption, with the root at /sysroot as dracut mounts it; the hardware checks, the GRUB menu wait and systemd's parallel start-up are left out.
stage:
  nodes:
    fw: {at: [60, 60], icon: "⚙", label: firmware}
    grub: {at: [330, 60], icon: "☰", label: GRUB 2}
    kernel: {at: [600, 60], icon: "🐧", label: kernel}
    initrd: {at: [870, 60], icon: "📦", label: initramfs}
    root: {at: [870, 260], icon: "💽", label: real root /sysroot}
    systemd: {at: [600, 260], kind: server, label: systemd}
    target: {at: [330, 260], icon: "⌨", label: default.target}
  links: [fw-grub, grub-kernel, kernel-initrd, initrd-root, root-systemd, systemd-target]
simulate:
  - caption: Power on. The firmware sets up the hardware and picks a boot entry, from its BootOrder list on UEFI or the disk's first sector on BIOS.
    ports: {fw:grub: {text: boot entry, tone: info}}
  - caption: The firmware loads GRUB 2 from the disk and runs it. GRUB shows its menu and waits a few seconds for a key.
    send: [{from: fw, to: grub, label: loads GRUB, color: "#1c7ed6"}]
    ports: {fw:grub: null, grub:kernel: {text: menu entry, tone: info}}
  - caption: GRUB loads the kernel and the initramfs into memory and starts the kernel with the entry's command line.
    send: [{from: grub, to: kernel, label: "root=… ro quiet", color: "#1c7ed6"}]
    ports: {grub:kernel: null, kernel:initrd: {text: unpack /init, tone: info}}
  - caption: The kernel unpacks the initramfs into a RAM file system and runs its /init as process 1.
    send: [{from: kernel, to: initrd, label: runs /init, color: "#1c7ed6"}]
  - caption: The initramfs loads the disk drivers, finds the root device named by root= and mounts it at /sysroot, read-only because the command line says ro.
    send: [{from: initrd, to: root, label: mount /sysroot, color: "#2b8a3e"}]
    ports: {kernel:initrd: null, initrd:root: {text: "ro", tone: warn}}
  - caption: The initramfs switches the root to /sysroot and runs the real systemd from the disk as process 1.
    send: [{from: root, to: systemd, label: switch root, color: "#2b8a3e"}]
    ports: {initrd:root: null, root:systemd: {text: process 1, tone: ok}}
  - caption: systemd applies the root's mount options from /etc/fstab, starts every unit default.target pulls in, and a login prompt appears. Each stage only found, loaded and handed over to the next one, so when a boot stalls, the question is which of these hand-overs was the last to happen.
    send: [{from: systemd, to: target, label: default.target, color: "#2b8a3e"}]
    ports: {systemd:target: {text: reached, tone: ok}}
```

## Firmware: BIOS and UEFI

**The plain idea.** Before the machine can read any disk, some code has to run from a chip on the motherboard. That code is the firmware. It knows nothing about Linux; its only job is to find the first program on a disk and jump into it.

**BIOS, the older way.** A BIOS reads the very first sector of the boot disk, called the **Master Boot Record (MBR)**, and runs the tiny piece of code stored there. Because that space is far too small for a full boot loader, GRUB stores the rest of itself elsewhere on the disk:

- On a disk with an MBR partition table, GRUB uses the empty gap between the MBR and the first partition.
- On a disk with the newer **GUID Partition Table (GPT)** — where GUID stands for Globally Unique Identifier — GRUB uses a small dedicated partition. GRUB's manual calls it the **BIOS Boot Partition**, and it must be at least 1 mebibyte.

**UEFI, the current way.** Unlike BIOS, UEFI firmware can read a file system directly. It looks for a small partition formatted with File Allocation Table (FAT) 32, called the **EFI System Partition** (where EFI stands for Extensible Firmware Interface). Boot loaders live there as ordinary files inside an `EFI` directory.

Which boot loader to start is stored inside the firmware's own **non-volatile random access memory (NVRAM)** — memory on the motherboard that keeps its contents when power is off. The UEFI specification calls this boot manager "a firmware policy engine". It tracks several named variables, which Linux administrators inspect and edit with `efibootmgr`:

| Variable | What it holds |
|---|---|
| `Boot0000`, `Boot0001`, … | Individual boot entries, each naming a disk (or network target) and a boot loader file |
| `BootOrder` | The ordered list of entry numbers to try, such as `0004,0000,0001,0002,0003` |
| `BootCurrent` | The entry number that booted the currently running system |
| `BootNext` | A one-time override for the next boot only; the firmware deletes it before using it so a broken choice cannot loop |

Running `efibootmgr` with no options prints the current NVRAM boot state. Here is the example output from the `efibootmgr(8)` manual:

```text
BootCurrent: 0004
BootOrder: 0004,0000,0001,0002,0003
Boot0002* Hard Drive(Device:80)/HD(Part1,Sig00112233)
Boot0003* PXE Boot: MAC(00D0B7C15D91)
Boot0004* Linux
```

Reading this output line by line:

- `BootCurrent: 0004` shows that the machine booted from entry `0004` (`Linux`).
- `BootOrder: 0004,0000,0001,0002,0003` lists the order UEFI tries entries on the next boot, starting with `0004`.
- The `*` after `Boot0002`, `Boot0003`, and `Boot0004` marks each entry as active. Entry `0002` points to a local disk partition, `0003` is a network boot entry using Preboot Execution Environment (PXE) and a Media Access Control (MAC) address, and `0004` is the installed Linux loader.

When a disk has no matching NVRAM entry — for example, a fresh removable drive — UEFI falls back to a fixed file path on the EFI System Partition: `\EFI\BOOT\BOOTX64.EFI` on 64-bit x86 machines.

An analogy: BIOS is a guard who always opens the first door in the corridor. UEFI is a receptionist with a written list of rooms to try in order. The analogy stops at where the list lives: UEFI stores its list in motherboard NVRAM, not on the disk. If you move a disk to another UEFI machine, that machine has no entry for it and can only boot it through the fallback path.

<details class="deeper"><summary>Going deeper: Secure Boot and firmware setup</summary>

With Secure Boot turned on, UEFI firmware only starts boot loaders that carry a valid cryptographic signature, as the Debian Administrator's Handbook explains. To enter the firmware's own setup screen without catching a brief keypress during startup, you can ask systemd to request it on the next reboot (where the firmware supports it):

```text
systemctl reboot --firmware-setup
```

- `reboot` shuts the system down and restarts it cleanly.
- `--firmware-setup` sets a firmware flag asking the motherboard to open its UEFI setup menu instead of booting an operating system.

</details>

```quiz
question: "A UEFI server boots from the wrong disk after you swapped two drives. Where is the choice of what to boot stored?"
choices:
  - text: "In the firmware's NVRAM variables, BootOrder and the Boot#### entries"
    correct: true
    why: "UEFI keeps its boot entries in its own memory; efibootmgr shows and changes them."
  - text: "In the first sector of each disk, the MBR"
    why: "That is how a BIOS finds its boot code. UEFI reads a file from the EFI System Partition instead."
  - text: "In GRUB's configuration file"
    why: "GRUB's file is read after the firmware has already chosen and started GRUB."
```

## The boot loader: GRUB 2

**The plain idea.** GRUB 2 lets you choose which kernel to boot, loads that kernel and its initramfs into memory, and starts the kernel with a command line. Everything GRUB does for one Linux menu entry comes down to two commands, as the GRUB manual shows:

```text
linux  /vmlinuz root=/dev/sda1
initrd /initrd
```

- `linux` loads the kernel file (`/vmlinuz`) and hands it everything after the file name (`root=/dev/sda1`) as its kernel command line.
- `initrd` loads the matching initramfs archive file (`/initrd`) into memory alongside the kernel.

Both lines are simplified examples; a real entry names the installed kernel's versioned files.

**Using the GRUB menu.** Use the arrow keys to pick an entry and Enter to boot it; pressing any key stops the countdown timer. Press `e` to edit the selected entry as plain text, then press Ctrl-x to boot the edited version (or Esc to discard your changes). As Red Hat's recovery guide notes, menu edits are temporary and apply to that single boot only.

Press `c` to open GRUB's own interactive command line. If the menu is hidden during startup, pressing Esc or F4, or holding Shift during the timeout, reveals it.

**Configuration on Debian and Ubuntu.** You do not edit GRUB's generated configuration file (`/boot/grub/grub.cfg`) by hand. Instead, you edit `/etc/default/grub` — a file of shell variables — and regenerate the configuration file:

```text
update-grub
grub-mkconfig -o /boot/grub/grub.cfg
```

- `update-grub` is Debian's wrapper script; the `update-grub(8)` manual describes it as a stub for the second command.
- `grub-mkconfig` reads `/etc/default/grub` and runs the helper scripts in `/etc/grub.d` to detect installed kernels and generate one menu entry each.
- `-o /boot/grub/grub.cfg` sets the output file path where `grub-mkconfig` writes the generated configuration.

Your own custom entries belong in `/etc/grub.d/40_custom`. The most important variables in `/etc/default/grub` are:

| Variable | What it sets | Example |
|---|---|---|
| `GRUB_DEFAULT` | Which entry boots by default: a number from 0, an entry's title or identifier, or `saved` | `GRUB_DEFAULT=0` (default) |
| `GRUB_TIMEOUT` | Seconds before the default boots; `0` boots at once, `-1` waits forever | `GRUB_TIMEOUT=5` (default) |
| `GRUB_TIMEOUT_STYLE` | `menu` shows the menu during the wait; `countdown` or `hidden` hide it | `GRUB_TIMEOUT_STYLE=menu` |
| `GRUB_CMDLINE_LINUX` | Kernel arguments added to every Linux entry | `GRUB_CMDLINE_LINUX="console=ttyS0"` |
| `GRUB_CMDLINE_LINUX_DEFAULT` | Kernel arguments added only to normal entries, not recovery ones | `GRUB_CMDLINE_LINUX_DEFAULT="quiet"` |

Recovery entries receive `GRUB_CMDLINE_LINUX_RECOVERY` instead, which defaults to `single`. As you will see below, systemd interprets `single` as rescue mode. If you forget to regenerate `grub.cfg` after editing `/etc/default/grub`, nothing changes at the next boot because GRUB still reads the old file.

**Configuration on Red Hat Enterprise Linux (RHEL).** RHEL and Fedora also use GRUB 2 (reading `/boot/grub2/grub.cfg`), but each kernel's menu entry lives in its own small file under `/boot/loader/entries`. Those files follow the **Boot Loader Specification (BLS)**, using simple key-value lines. Here is the specification's own example (shortened):

```text
title    Fedora 19 (Rawhide)
version  3.8.0-2.fc19.x86_64
options  root=UUID=6d3376e4-fc93-4509-95ec-a21d68011da2 quiet
linux    /6a9857a393724b7a981ebb5b8495b9ea/3.8.0-2.fc19.x86_64/linux
initrd   /6a9857a393724b7a981ebb5b8495b9ea/3.8.0-2.fc19.x86_64/initrd
```

| Key | Purpose | What the example sets |
|---|---|---|
| `title` | Human-readable menu name | `Fedora 19 (Rawhide)` |
| `version` | Kernel version string | `3.8.0-2.fc19.x86_64` |
| `options` | Kernel command line (here naming root by Universally Unique Identifier (UUID)) | `root=UUID=6d3376e4-... quiet` |
| `linux` | Path to the kernel image | `/.../linux` |
| `initrd` | Path to the initramfs image | `/.../initrd` |

Because each kernel has its own file, installing or removing a kernel adds or removes one file instead of rebuilding one large configuration file. On RHEL and Fedora, the `grubby` tool reads and updates these entries:

```text
grubby --default-kernel
grubby --info=ALL
grubby --set-default=/boot/vmlinuz-<version>
grubby --update-kernel=ALL --args="console=ttyS0"
grubby --update-kernel=ALL --remove-args="quiet"
```

| Option | What it does |
|---|---|
| `--default-kernel` (or `--default-index`) | Prints the file path (or menu index number) of the kernel that boots by default |
| `--info=ALL` | Displays the full details (`index`, `kernel`, `args`, `initrd`, `title`) of every boot entry |
| `--set-default=/boot/vmlinuz-<version>` | Makes the named kernel file the new default boot entry |
| `--update-kernel=ALL --args="console=ttyS0"` | Appends the given kernel argument(s) to every entry (`ALL`) |
| `--update-kernel=ALL --remove-args="quiet"` | Removes the named kernel argument(s) from every entry |

When you pass `--update-kernel=ALL`, `grubby` also updates `GRUB_CMDLINE_LINUX` in `/etc/default/grub` so kernels installed later inherit the same settings. Linux certifications reflect both families: the Linux Professional Institute (LPI) Certification level 1 (LPIC-1) objective 102.2 covers `grub-install`, `grub-mkconfig`, and `grub.cfg`, while the Red Hat Certified System Administrator (RHCSA) objectives include "Modify the system bootloader".

```mermaid
flowchart TD
  subgraph Debian
    DG["/etc/default/grub"] --> UG["update-grub"]
    UG --> GC["/boot/grub/grub.cfg"]
  end
  subgraph RHEL
    GB["grubby"] --> LE["/boot/loader/entries/*.conf"]
    GB -.-> DG2["/etc/default/grub"]
  end
```

```quiz
question: "On a Debian server you add console=ttyS0 to GRUB_CMDLINE_LINUX in /etc/default/grub and reboot. The kernel command line hasn't changed. Why?"
choices:
  - text: "update-grub wasn't run, so /boot/grub/grub.cfg still has the old entries"
    correct: true
    why: "GRUB reads grub.cfg, not /etc/default/grub; update-grub (grub-mkconfig) writes grub.cfg from it."
  - text: "GRUB_CMDLINE_LINUX only applies to recovery entries"
    why: "It applies to every Linux entry; GRUB_CMDLINE_LINUX_DEFAULT is the one that leaves recovery entries out."
  - text: "Debian needs grubby to change kernel arguments"
    why: "grubby is the Red Hat tool for Boot Loader Specification entries; Debian generates grub.cfg with update-grub."
```

## The kernel and its command line

**The plain idea.** When the kernel starts, it has no mounted file systems at all. Everything it knows about where to find the real system comes from the command line GRUB passed it. On any running Linux machine, you can read that exact line in `/proc/cmdline`.

The kernel handles every parameter it recognizes and passes the rest along. According to the kernel documentation, any unrecognized parameter without a dot in its name goes to the init process. If it contains `=`, init receives it as an environment variable; otherwise, it arrives as a command-line argument. Parameters that contain a dot — such as `systemd.unit=rescue.target` — stay readable in `/proc/cmdline` for programs like systemd to inspect.

The parameters you will meet most often are:

| Parameter | Meaning | Who reads it |
|---|---|---|
| `root=` | The root file system, usually by `UUID=` or label | The initramfs |
| `ro` / `rw` | Mount the root read-only or read-write initially | The kernel, the initramfs |
| `quiet` | Print fewer boot messages | The kernel |
| `init=` | Run this program instead of `/sbin/init` | The kernel, the initramfs |
| `systemd.unit=` | Boot into this unit instead of `default.target` | systemd |
| `rd.break` | Stop inside the initramfs and open a shell | `dracut` (Red Hat's initramfs) |

Starting with the root mounted read-only (`ro`) is temporary. Early in boot, `systemd-remount-fs.service` remounts the root using the options listed in `/etc/fstab`.

## The initial RAM file system

**The problem.** To mount the root file system, the kernel may need a disk controller driver. It may also need tools to assemble a Redundant Array of Independent Disks (RAID), unlock an encrypted disk, or activate a Logical Volume Manager (LVM) volume. Those drivers and tools live on the root file system — which is not mounted yet. As the kernel documentation puts it, finding and mounting the real root device is complex and is better handled outside the kernel.

**The fix.** The boot loader loads a second file alongside the kernel: the **initramfs**, a compressed `cpio` archive (a simple archive format, similar to a tar file). The kernel unpacks it into a temporary file system in RAM and, if it contains a file named `/init`, runs it as process 1.

That temporary `/init` loads the needed storage drivers, locates the device named by `root=`, and mounts it. Then it performs a **switch root**: the real root file system becomes `/`, and the real init program (systemd) takes over as process 1.

An analogy: the initramfs is the small toolbox a mechanic brings to a locked car. It holds just enough tools to get the door open; once inside, the mechanic uses the car's own tools. Where the analogy stops being true: the toolbox must be rebuilt whenever the car changes. A new kernel, storage driver, or encryption setup requires a matching initramfs.

Debian/Ubuntu and RHEL build and debug the initramfs with different toolsets:

| | Debian and Ubuntu | Red Hat Enterprise Linux |
|---|---|---|
| Tool | `initramfs-tools` | `dracut` |
| Rebuild one image | `update-initramfs -u` (updates the newest installed kernel) | `dracut --force` (rebuilds the running kernel's image) |
| Rebuild every installed kernel | `update-initramfs -u -k all` | `dracut --regenerate-all` |
| Stop and get a shell | `break=` (default: before mounting the root) | `rd.break` (just before switching the root) |
| Where the real root is mounted | Handed to the real init after the `init-bottom` scripts | `/sysroot` |

What the rebuild flags mean:

- In `update-initramfs -u -k all`: `-u` updates an existing initramfs image (rather than creating a new one from scratch), and `-k all` applies the update to every installed kernel version instead of only the newest one.
- In `dracut --force`: `--force` overwrites the existing initramfs file for the currently running kernel (without `--force`, `dracut` refuses to overwrite an existing file).
- In `dracut --regenerate-all`: `--regenerate-all` rebuilds the initramfs images for all installed kernels at once.

`dracut` can run systemd inside the initramfs itself, as its `dracut.bootup(7)` chart shows. The systemd `bootup(7)` manual describes that phase in units: `initrd.target`, mounting the root at `/sysroot` (`initrd-root-fs.target`), and finally `initrd-switch-root.service`, which switches the root to `/sysroot`.

You can see how long each boot stage took with `systemd-analyze time`:

```text
systemd-analyze time
Startup finished in 2.584s (kernel) + 19.176s (initrd) + 47.847s (userspace) = 1min 9.608s
```

In that example from the `systemd-analyze(1)` manual, the three numbers separate time spent in the **kernel**, in the **initrd** (the initramfs stage), and in **userspace** (systemd starting services). Inside a container, `systemd-analyze time` reports userspace only, because there was no kernel boot and no initramfs.

<details class="deeper"><summary>Going deeper: dracut's breakpoints</summary>

Plain `rd.break` stops at the very end, just before switching the root; `dracut.cmdline(7)` describes this as dropping to a shell at the end. Adding a hook name (`rd.break=<hook>`) stops before an earlier stage instead: `cmdline`, `pre-udev`, `pre-trigger`, `initqueue`, `pre-mount`, `mount`, `pre-pivot`, or `cleanup`.

`rd.shell` lets `dracut` drop to a shell if mounting the root fails. `rd.debug` traces `dracut`'s scripts into the boot journal, which you can read with `journalctl -ab` (`-a` shows all fields including long lines, and `-b` limits output to the current boot). On Debian, `initramfs-tools` accepts `break=` with `top`, `modules`, `premount`, `mount`, `mountroot`, `bottom`, or `init`; its manual warns that if `panic=` is also set, the system reboots instead of opening a shell.

</details>

```quiz
question: "A server's root file system is on an encrypted disk. After a kernel update the new kernel can't find its root, but the old kernel still boots. What is the most likely cause?"
choices:
  - text: "The new kernel's initramfs lacks what it needs to unlock or find the disk"
    correct: true
    why: "Each kernel has its own initramfs; rebuilding it (update-initramfs or dracut) gives the new kernel the drivers and tools again."
  - text: "The firmware's BootOrder points at the old kernel"
    why: "The firmware starts the boot loader, not a kernel; GRUB picks the kernel."
  - text: "systemd's default target is wrong"
    why: "systemd from the real root never starts if the initramfs can't mount that root."
```

## systemd takes over: the default target

**The plain idea.** Once the real systemd becomes process 1, the boot continues as described in `systemd-primer`: systemd activates `default.target` and starts every unit it pulls in. `default.target` is an alias, usually pointing to `graphical.target` or `multi-user.target`.

On the lab containers, `systemctl get-default` prints `graphical.target`, even though `/etc/systemd/system/default.target` does not exist there because no local override has been set. You check or change the default target with `systemctl`:

```text
systemctl get-default
systemctl set-default multi-user.target
```

- `get-default` prints the target that `default.target` currently points to.
- `set-default multi-user.target` updates the `default.target` alias to `multi-user.target` for future boots.

If `default.target` fails to start, systemd falls back to `rescue.target`. You run these target commands on a live host in `systemd-units-targets`.

After boot finishes, two tools help you inspect what happened — the systemd journal (`journalctl`) for boot messages, and `systemd-analyze` for startup timing:

```text
journalctl -b
journalctl -b -1
journalctl --list-boots
journalctl -k
systemd-analyze blame
systemd-analyze critical-chain
```

| Command | What it does |
|---|---|
| `journalctl -b` | Shows log messages from the current boot (`-b` means "this boot") |
| `journalctl -b -1` | Shows log messages from the boot immediately before this one (`-1` counts back one boot) |
| `journalctl --list-boots` | Lists all boots recorded in the journal with their boot numbers and timestamps |
| `journalctl -k` | Shows only kernel messages from the current boot (similar to `dmesg`) |
| `systemd-analyze blame` | Lists started units sorted from slowest to fastest |
| `systemd-analyze critical-chain` | Shows the chain of dependent units that held up reaching `default.target` |

You use `journalctl -b` and inspect earlier boots in `logs-journal`.

## Booting into another target

**For one boot, from the GRUB menu.** Press `e` on a menu entry, find the line starting with `linux`, append a parameter at the end, and press Ctrl-x. Nothing is written to disk, so the next boot returns to normal. The `systemd(1)` manual lists the options systemd recognizes:

| Add to the `linux` line | Equivalent target | What you get |
|---|---|---|
| `systemd.unit=multi-user.target` or `3` | `multi-user.target` | A text-only system with all normal services |
| `systemd.unit=rescue.target`, `rescue`, `single`, or `1` | `rescue.target` | All local file systems mounted, minimal base services, and a root shell |
| `systemd.unit=emergency.target` or `emergency` | `emergency.target` | Almost nothing: process 1 and a shell; the root may still be read-only |
| `rd.systemd.unit=…` | *(initramfs only)* | Honoured only by systemd running inside the initramfs |

Rescue mode and emergency mode differ in how much of the system is running. According to `systemd.special(7)`, `rescue.target` starts the base system and mounts all local file systems, while `emergency.target` pulls in no other services or mounts.

Use rescue mode when a broken service prevents a normal boot. Emergency mode is what systemd falls back to when mounting local file systems fails (`local-fs.target` sets `OnFailure=emergency.target`), such as after a typo in `/etc/fstab`. To repair `/etc/fstab` in emergency mode, you may first need to remount `/` read-write:

```text
mount -o remount,rw /
```

- `mount` attaches or adjusts a mounted file system.
- `-o remount,rw` passes two mount options: `remount` changes options on an already-mounted file system without unmounting it, and `rw` switches it to read-write.
- `/` is the root file system mount point.

**Both modes ask for the root password.** `rescue.service` and `emergency.service` invoke `systemd-sulogin-shell`, which runs `sulogin`. Its manual shows the prompt: *"Give root password for system maintenance (or type Control-D for normal startup)"*. That protects the console, and it also means a lost root password requires an earlier way in.

**For every boot, or on a running system.** `systemctl set-default` changes the target for every future boot. On a running system, isolating a target switches immediately and stops every unit the new target does not pull in:

```text
systemctl isolate rescue.target
systemctl rescue
```

- `systemctl isolate rescue.target` activates `rescue.target` now and stops all other units not pulled in by it.
- `systemctl rescue` is a shorthand that does the same thing (with a wall message warning logged-in users).

You practice both `set-default` and `isolate` on a lab host in `systemd-units-targets`.

```show
title: Two ways off the normal boot path
text: The same GRUB entry on a RHEL server, edited two ways. First systemd.unit=rescue.target, then rd.break to reset a lost root password.
simplifies: One disk and no encryption, on RHEL, where dracut builds the initramfs. The SELinux relabel on the next boot is folded into one step.
stage:
  nodes:
    grub: {at: [60, 60], icon: "☰", label: "GRUB, e to edit"}
    kernel: {at: [330, 60], icon: "🐧", label: kernel}
    initrd: {at: [600, 60], icon: "📦", label: initramfs (dracut)}
    shell: {at: [870, 60], icon: "#", label: "switch_root:/#"}
    root: {at: [600, 260], icon: "💽", label: /sysroot}
    systemd: {at: [330, 260], kind: server, label: systemd}
    rescue: {at: [60, 260], icon: "🛟", label: rescue.target}
  links: [grub-kernel, kernel-initrd, initrd-shell, initrd-root, root-systemd, systemd-rescue]
simulate:
  - caption: At the GRUB menu, e opens the entry. You add systemd.unit=rescue.target at the end of the linux line and press Ctrl-x. The change lasts for this boot only.
    send: [{from: grub, to: kernel, label: "+ systemd.unit=…", color: "#1c7ed6"}]
    ports: {grub:kernel: {text: this boot only, tone: info}}
  - caption: The boot runs as usual through the initramfs, which mounts the root and switches to it. systemd reads systemd.unit= from the kernel command line.
    send: [{path: [kernel, initrd, root, systemd], label: normal boot, color: "#2b8a3e"}]
  - caption: Instead of default.target, systemd starts rescue.target. sulogin asks for the root password. If it's lost, this is as far as you get.
    send: [{from: systemd, to: rescue, label: "root password?", color: "#c92a2a", drop: password lost}]
    ports: {systemd:rescue: {text: sulogin, tone: bad}}
  - caption: Reboot and edit again, this time adding rd.break. dracut stops just before switching the root, with the real root mounted read-only at /sysroot.
    send: [{from: grub, to: kernel, label: "+ rd.break", color: "#1c7ed6"}, {from: kernel, to: initrd, label: runs /init, color: "#1c7ed6"}]
    ports: {systemd:rescue: null, initrd:root: {text: "ro", tone: warn}}
  - caption: dracut opens a root shell with the prompt switch_root:/#, and no password is asked. The real system on /sysroot hasn't started yet.
    send: [{from: initrd, to: shell, label: shell, color: "#e8590c"}]
    ports: {shell:initrd: {text: root shell, tone: ok}}
  - caption: You remount /sysroot read-write and chroot into it, so that / means the real disk rather than the initramfs in RAM. Then passwd sets the new root password, and touch /.autorelabel asks SELinux to fix file labels on the next boot, because it wasn't running when /etc/shadow was rewritten.
    send: [{path: [shell, initrd, root], label: "remount, chroot, passwd", color: "#e8590c"}]
    ports: {initrd:root: {text: "rw", tone: ok}}
  - caption: You exit the chroot and reboot without editing the entry. The system relabels its files, which can take a while, and boots normally to its default target, where the new root password works. Anyone at the console could have done the same, which is why the console and GRUB need protecting.
    send: [{path: [grub, kernel, initrd, root, systemd], label: normal boot, color: "#2b8a3e"}]
    ports: {shell:initrd: null, initrd:root: null, root:systemd: {text: new password, tone: ok}}
```

## Resetting a lost root password

**The plain idea.** If nobody knows the root password, rescue mode cannot help because `sulogin` asks for it. You need a shell that starts *before* the real operating system does. On RHEL, `dracut` provides that hook: `rd.break` pauses boot inside the initramfs, after the real root is mounted at `/sysroot` but before the real system starts.

**Red Hat's recovery workflow.** An article by Glen Newell on Red Hat's blog (2020) outlines the procedure for RHEL 7 and later. You need console access — a physical keyboard and screen, or a VM's remote console — so you can interact with the GRUB menu. Here is the complete sequence (shown here for reference, not run in a container):

```text
1. Reboot; at the GRUB menu press an arrow key to stop the countdown.
2. Select the kernel and press e.
3. Go to the line starting with linux and add rd.break at its end.
4. Press Ctrl-x.                        prompt: switch_root:/#
5. mount -o remount,rw /sysroot
6. chroot /sysroot
7. passwd
8. touch /.autorelabel
9. exit   (leaves the chroot)
10. reboot
```

Each command in that sequence has a specific job:

- `mount -o remount,rw /sysroot`: because the kernel command line includes `ro`, the real root at `/sysroot` starts read-only. `-o remount,rw` remounts `/sysroot` read-write so you can change files on it.
- `chroot /sysroot`: changes the apparent root directory (`/`) for the shell and following commands to `/sysroot`. Without this, `passwd` would edit the temporary initramfs copy in RAM instead of the real `/etc/shadow` on disk.
- `passwd`: sets a new password for the `root` account inside the chroot environment.
- `touch /.autorelabel`: creates an empty marker file at the root of the disk (the SELinux command `fixfiles onboot` does the same thing). This is required for **Security-Enhanced Linux (SELinux)**, the access-control layer covered in module 32. Because SELinux was not active while `/etc/shadow` was rewritten, the marker tells SELinux on the next boot to relabel files — a step that can take a while.
- `exit` and `reboot`: `exit` leaves the `chroot` shell and returns to the initramfs shell; `reboot` restarts into the normal system.

The RHCSA objective calls this "Interrupt the boot process in order to gain access to a system". Because the exam is now on RHEL 10 and the Red Hat blog post was written for RHEL 7 and 8, always check your release's official documentation for any changes.

**On Debian.** The Debian Administrator's Handbook notes the same idea from a security angle. Passing `init=/bin/sh` on the kernel command line drops straight to a root shell with no password, because the shell replaces systemd as process 1. Debian documents this as a physical-access risk rather than a recommended recovery procedure.

**What this means for security.** Anyone with console access can interrupt the boot. The Debian Reference lists the defences: restrict physical access to the disk, lock firmware settings, disable booting from removable media, and set a GRUB password. With a GRUB password set, the menu only lets someone pick an existing entry until they authenticate.

```quiz
question: "At the switch_root:/# prompt you remount /sysroot read-write and run passwd straight away, without chroot. Does the server's root password change?"
choices:
  - text: "No: passwd changed the initramfs's files, not the real system's on /sysroot"
    correct: true
    why: "Until you chroot, / is still the initramfs in RAM. chroot /sysroot makes the real root your / so passwd writes the real password file."
  - text: "Yes, because /sysroot is now read-write"
    why: "Read-write only lets you write to /sysroot; passwd still works on whatever / is, and that is the initramfs."
  - text: "Yes, but only until the SELinux relabel"
    why: "The relabel fixes security labels on files; it doesn't decide which password file was written."
```

## Tuning profiles with tuned

**The plain idea.** The same Linux kernel runs on a laptop, a busy database server, and a virtual machine, and each workload wants different trade-offs: save battery, push maximum throughput, or respond with low latency. `tuned` is a "dynamic adaptive system tuning daemon" that applies a named collection of settings — a **profile** — to the running system.

A few profiles from `tuned-profiles(7)` show the range of goals:

| Profile | Goal |
|---|---|
| `balanced` | Default profile; balances power saving against performance |
| `powersave` | Saves as much power as possible |
| `throughput-performance` | Disables power saving and tunes disk and network parameters for high throughput |
| `latency-performance` / `network-latency` | Minimizes response time |
| `virtual-guest` | Builds on `throughput-performance` and lowers `vm.swappiness` (how eagerly the kernel moves inactive memory to swap versus reclaiming file cache) |

Its administration command is `tuned-adm`:

```text
tuned-adm list
tuned-adm active
tuned-adm recommend
tuned-adm profile virtual-guest
tuned-adm profile throughput-performance optimize-serial-console
tuned-adm verify
tuned-adm off
```

| Command | What it does |
|---|---|
| `tuned-adm list` | Lists every profile available on the system |
| `tuned-adm active` | Prints which profile is currently active |
| `tuned-adm recommend` | Suggests the best-fitting profile for this machine using `recommend.conf` |
| `tuned-adm profile virtual-guest` | Switches the running system to the `virtual-guest` profile |
| `tuned-adm profile throughput-performance optimize-serial-console` | Combines two profiles at once; if both set the same parameter, the last profile listed wins |
| `tuned-adm verify` | Checks whether live system settings still match the active profile |
| `tuned-adm off` | Disables `tuned` tuning and restores default settings |

When you run `tuned-adm recommend`, `tuned` follows rules in `recommend.conf`. It suggests `virtual-guest` inside a virtual machine, `throughput-performance` on a physical machine whose `/etc/system-release-cpe` identifies a server, and `balanced` otherwise.

Built-in profiles live under `/usr/lib/tuned`. To customize one so your changes survive package updates, copy it to `/etc/tuned`, where a profile with the same name takes precedence.

Many of the settings a profile adjusts are the same kernel parameters you configure with `sysctl` in `systemd-processes-proc-sysctl`. `tuned` simply bundles them into named sets. The RHCSA objective calls this "Manage tuning profiles".

## The module and the certifications

This reading maps to objectives from two Linux certifications:

- **LPIC-1, exam 101 (version 5.0):**
  - **101.2 "Boot the system"**: the boot sequence from BIOS/UEFI to boot completion, boot loader commands, kernel options, and boot events in logs.
  - **101.3**: setting the default boot target and switching to single-user mode.
  - **102.2 "Install a boot manager"**: basic GRUB 2 configuration and interacting with the boot loader.
- **RHCSA (exam EX200, RHEL 10):** booting systems into different targets manually, interrupting the boot process to gain access, configuring a default boot target, modifying the system bootloader, and managing tuning profiles.

## Check your understanding

1. A server stops at a GRUB prompt and never shows a kernel message. Which stage failed, and which stages had already worked?

   <details class="deeper"><summary>Answer</summary>

   The boot loader stage: GRUB started, so the firmware worked, but GRUB couldn't find or load its configuration or the kernel. The kernel and initramfs never ran, so there is nothing about them in any log.

   </details>

2. Why can't the kernel just mount an encrypted LVM root file system itself, and what solves it?

   <details class="deeper"><summary>Answer</summary>

   The tools and drivers to unlock the disk and find the volume are on the root file system that isn't mounted yet. The initramfs, loaded by the boot loader next to the kernel, carries them, mounts the root and then switches to it.

   </details>

3. You want one boot into a text-only system, and every boot after that to be normal. What do you change, and where?

   <details class="deeper"><summary>Answer</summary>

   Edit the entry in the GRUB menu (`e`), add `systemd.unit=multi-user.target` (or `3`) to the `linux` line and boot with Ctrl-x. The edit isn't saved. `systemctl set-default` would change every boot.

   </details>

4. A colleague wants to reset the root password by booting with `systemd.unit=rescue.target`. Why won't it work, and why does `rd.break` work?

   <details class="deeper"><summary>Answer</summary>

   `rescue.target` is started by systemd from the real root, and its `rescue.service` runs `sulogin`, which asks for the root password. `rd.break` stops inside the initramfs, before the real system starts, and Red Hat's procedure gets a shell there; you then remount `/sysroot` read-write and `chroot` into it to run `passwd`.

   </details>

5. On a RHEL server you add an argument to every boot entry with `grubby --update-kernel=ALL --args=...`. Why does a kernel installed next month get that argument too?

   <details class="deeper"><summary>Answer</summary>

   With `--update-kernel=ALL`, `grubby` also updates `GRUB_CMDLINE_LINUX` in `/etc/default/grub`, which is where new kernels' entries take their arguments from.

   </details>

## Where you'll see this

- `systemd-primer`: process 1, units and dependencies, and targets against runlevels, where this reading hands over.
- `systemd-units-targets`: `systemctl get-default`, `set-default`, and `isolate` on a running lab host.
- `systemd-units-services`: the services `default.target` pulls in, started, stopped, and enabled.
- `systemd-processes-proc-sysctl`: live kernel parameters with `sysctl`, and persistent boot settings through `/etc/sysctl.d` and `systemd-sysctl.service` — the same parameters `tuned` profiles adjust.
- `logs-journal`: `journalctl -b` and the journal of earlier boots.

## Reference

- [UEFI Specification 2.10, chapter 3 "Boot Manager"](https://uefi.org/specs/UEFI/2.10/03_Boot_Manager.html): the boot manager as "a firmware policy engine", `Boot####`, `BootOrder`, `BootNext` deleted before use, the default file name `\EFI\BOOT\BOOTX64.EFI`
- [UEFI Specification 2.10, chapter 13 "Protocols — Media Access"](https://uefi.org/specs/UEFI/2.10/13_Protocols_Media_Access.html): FAT32 for the system partition, OS loaders under the `EFI` directory
- [efibootmgr(8), Debian 13](https://manpages.debian.org/trixie/efibootmgr/efibootmgr.8.en.html): what efibootmgr changes, `BootCurrent`, `BootNext`, the example output
- [GNU GRUB Manual 2.16](https://www.gnu.org/software/grub/manual/grub/grub.html): `grub-mkconfig`, `/etc/default/grub` variables and their defaults, `GRUB_CMDLINE_LINUX_RECOVERY` defaulting to `single`, `40_custom`, the `linux` and `initrd` commands, Esc, F4 or Shift to show a hidden menu, the MBR gap and the BIOS Boot Partition
- [GNU GRUB Manual, "The simple menu interface"](https://www.gnu.org/software/grub/manual/grub/html_node/Menu-interface.html) and ["Editing a menu entry"](https://www.gnu.org/software/grub/manual/grub/html_node/Menu-entry-editor.html): arrow keys and Enter, `e`, `c`, Ctrl-x, Esc discards changes, a password-protected menu
- [update-grub(8), Debian 13](https://manpages.debian.org/trixie/grub2-common/update-grub.8.en.html): a stub for `grub-mkconfig -o /boot/grub/grub.cfg`
- [grubby(8), Fedora's grubby package](https://src.fedoraproject.org/rpms/grubby/blob/rawhide/f/grubby.8): `/boot/grub2/grub.cfg`, entries in `/boot/loader/entries`, `--info`, `--default-kernel`, `--set-default`, `--update-kernel=ALL` with `--args` and `--remove-args` updating `GRUB_CMDLINE_LINUX`
- [UAPI Group, Boot Loader Specification](https://uapi-group.org/specifications/specs/boot_loader_specification/): entry files in `/loader/entries`, the keys, the example entry
- [Linux kernel documentation, "The kernel's command-line parameters"](https://docs.kernel.org/admin-guide/kernel-parameters.html): unknown parameters passed to init, `/proc/cmdline`, `root=`, `ro`, `rw`, `quiet`, `init=`
- [Linux kernel documentation, "Ramfs, rootfs and initramfs"](https://docs.kernel.org/filesystems/ramfs-rootfs-initramfs.html): initramfs as a compressed cpio archive, `/init` run as process 1, why finding the root is left to early userspace, switching root
- [Debian Administrator's Handbook, section 9.1 "System Boot"](https://www.debian.org/doc/manuals/debian-handbook/unix-services.en.html): BIOS and the MBR, UEFI and the EFI System Partition, Secure Boot signatures, the initramfs for RAID, encryption and LVM, the `init=/bin/sh` security note
- [Debian Reference, section 4.6.4 "Securing the root password"](https://www.debian.org/doc/manuals/debian-reference/ch04.en.html): resetting with physical access, and the defences (firmware lock, GRUB password, locked menu editing)
- [update-initramfs(8), Debian 13](https://manpages.debian.org/trixie/initramfs-tools/update-initramfs.8.en.html): `-u`, `-c`, `-k all`
- [initramfs-tools(7), Debian 13](https://manpages.debian.org/trixie/initramfs-tools-core/initramfs-tools.7.en.html): `root=`, `init=`, `break=` and its phases with `premount` as the default, `panic=` disabling the shell
- [dracut.cmdline(7)](https://github.com/dracut-ng/dracut/blob/main/man/dracut.cmdline.7.adoc): `rd.break`, `rd.break=<hook>`, `rd.shell`, `rd.debug`, `ro` and `rw`
- [dracut.bootup(7)](https://github.com/dracut-ng/dracut/blob/main/man/dracut.bootup.7.adoc): the initramfs units in order, `sysroot.mount`, `initrd-switch-root.service`
- [dracut source, dracut-pre-pivot.sh](https://github.com/dracut-ng/dracut/blob/main/modules.d/77dracut-systemd/dracut-pre-pivot.sh): plain `rd.break` breaks before the root switch with the shell named `switch_root`
- [dracut(8)](https://github.com/dracut-ng/dracut/blob/main/man/dracut.8.adoc): `--force` and `--regenerate-all`
- [bootup(7)](https://www.freedesktop.org/software/systemd/man/latest/bootup.html): the boot sequence from firmware to `default.target`, the initrd units, switching root to `/sysroot`
- [systemd(1), "Kernel command line"](https://www.freedesktop.org/software/systemd/man/latest/systemd.html): `systemd.unit=`, `rd.systemd.unit=`, `rescue`, `single`, `1`, `emergency`, `3` and `5`
- [systemd-remount-fs.service(8)](https://www.freedesktop.org/software/systemd/man/latest/systemd-remount-fs.service.html): applies `/etc/fstab`'s mount options to the already-mounted root
- [systemd local-fs.target unit](https://github.com/systemd/systemd/blob/main/units/local-fs.target): `OnFailure=emergency.target`
- [systemd.special(7)](https://www.freedesktop.org/software/systemd/man/latest/systemd.special.html): `default.target` and its fallback to `rescue.target`, what `rescue.target` and `emergency.target` start
- [kernel-command-line(7)](https://www.freedesktop.org/software/systemd/man/latest/kernel-command-line.html): which parameters systemd and its tools read
- [systemd rescue.service and emergency.service units](https://github.com/systemd/systemd/tree/main/units): both run `systemd-sulogin-shell`
- [sulogin(8), util-linux](https://github.com/util-linux/util-linux/blob/master/login-utils/sulogin.8.adoc): the root password prompt
- [systemctl(1)](https://www.freedesktop.org/software/systemd/man/latest/systemctl.html): `get-default`, `set-default`, `isolate`, `rescue`, `emergency`, `--firmware-setup`
- [systemd-analyze(1)](https://www.freedesktop.org/software/systemd/man/latest/systemd-analyze.html): `time` with its kernel, initrd and userspace example and the container example, `blame`, `critical-chain`
- [journalctl(1)](https://www.freedesktop.org/software/systemd/man/latest/journalctl.html): `-b`, `-b -1`, `--list-boots`, `-k`
- [Red Hat blog, recovering the root password with rd.break (Glen Newell, 2020)](https://www.redhat.com/en/blog/recover-root-passwd): the `rd.break` procedure for RHEL 7 and later, console access, the `switch_root:/#` prompt, why `/.autorelabel`
- [SELinux userspace, fixfiles(8)](https://github.com/SELinuxProject/selinux/blob/main/policycoreutils/scripts/fixfiles.8): `fixfiles onboot` sets up a relabel at the next boot by creating `/.autorelabel`
- [tuned-adm(8)](https://github.com/redhat-performance/tuned/blob/master/man/tuned-adm.8): `list`, `active`, `profile` with merged profiles, `recommend`, `verify`, `off`, profile locations and precedence
- [tuned-profiles(7)](https://github.com/redhat-performance/tuned/blob/master/man/tuned-profiles.7) and [tuned(8)](https://github.com/redhat-performance/tuned/blob/master/man/tuned.8): the profiles described, tuned as a dynamic tuning daemon
- [Linux kernel documentation, sysctl vm, "swappiness"](https://docs.kernel.org/admin-guide/sysctl/vm.html): what `vm.swappiness` controls
- [tuned recommend.conf](https://github.com/redhat-performance/tuned/blob/master/recommend.conf): the rules behind `tuned-adm recommend`
- [Red Hat, EX200 RHCSA exam objectives](https://www.redhat.com/en/services/training/ex200-red-hat-certified-system-administrator-rhcsa-exam): the objectives quoted, exam based on RHEL 10
- [LPI, LPIC-1 exam 101 objectives, version 5.0](https://www.lpi.org/our-certifications/exam-101-objectives/): objectives 101.2, 101.3 and 102.2
- Measured on the lab image (Debian 13, systemd 257.13): `systemctl get-default` prints `graphical.target` with no `/etc/systemd/system/default.target` link
