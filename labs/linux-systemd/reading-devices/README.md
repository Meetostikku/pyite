# Devices, drivers and kernel modules

## Introduction

**What it is, and the problem it solves.** You plug a webcam into a laptop's Universal Serial Bus (USB) port. A second later a program can open `/dev/video2`. Nobody typed a command. Behind that second, four parties worked together:

1. **The kernel** notices the new device on its bus and announces it with a message called a **uevent**.
2. **udev**, a service in user space (outside the kernel), reads the uevent and runs its rules.
3. One rule asks **modprobe's library** to load the driver that claims this hardware, found by a code called the **modalias**.
4. The **driver** binds to the device, the device node appears in `/dev`, and udev adds permissions and stable names.

When hardware "doesn't work" on Linux, the question is always which of these four steps didn't happen.

```mermaid
flowchart TD
  HW["new device<br/>on a bus"] --> K["kernel: uevent<br/>with MODALIAS"]
  K --> U["systemd-udevd<br/>runs the rules"]
  U --> M["kmod load<br/>by modalias"]
  M --> D["driver binds<br/>to the device"]
  D --> N["/dev node, symlinks,<br/>permissions"]
```

**Where it came from.** The pieces have histories of their own, and this lesson tells each one in the section that teaches the piece. sysfs, the kernel's folder of devices, started as a debugging aid while Patrick Mochel was writing a new driver model for the 2.5 development kernels ([Mochel, 2005](https://www.kernel.org/pub/linux/kernel/people/mochel/doc/papers/ols-2005/mochel.pdf)). The library behind today's modprobe, libkmod, dates from 2011 ([De Marchi, 2011](http://politreco.com/2011/12/announce-kmod-1/)).

**Where this lesson fits.** This is the third reading of the module. `systemd-reading-boot` ended with the kernel and its initial random access memory (RAM) file system, the initramfs; this lesson covers how the running kernel finds the rest of the hardware, and who loads its drivers. The storage labs, such as `storage-disks-partitions`, and `hostnet-config-networkmanager` build on the device names it explains.

## Before you start

Read `systemd-primer` first, where you met process 1 and units, and `systemd-reading-boot`, where the boot loader hands the kernel an initial random access memory (RAM) file system, the initramfs, with the drivers it needs to find the root disk. This lesson picks up there: once the kernel runs, how does it find the rest of the hardware, and who loads the drivers for it? `systemd-processes-proc-sysctl` showed `/proc`, the kernel's view of processes; here you meet its sister, `/sys`.

This is a reading, not a lab. PYITE's lab containers share the kernel of the PYITE virtual machine (VM). They have no hardware of their own, the kernel's modules belong to the VM, and the labs run without udev, the service this lesson spends half its time on (the storage labs, such as `storage-disks-partitions`, work around that). So every command here is shown and explained, not run. You can try the read-only ones, such as `lsmod`, `lspci -k` and `udevadm info`, on your own Debian or Red Hat Enterprise Linux (RHEL) machine.

## Concepts for this lesson

- **Driver**: kernel code that knows how to talk to one kind of hardware.
- **Kernel module**: a driver (or other kernel code) kept in a separate file ending in `.ko`, loaded into the running kernel when needed and removable again.
- **Built-in driver**: a driver compiled into the kernel image itself. It is always there and can't be unloaded.
- **sysfs**: the file system mounted at `/sys`, where the kernel shows its devices, buses, drivers and modules as folders and small files.
- **uevent**: the message the kernel sends to user space when a device is added, changed or removed.
- **Modalias**: a string that describes a device's identity in a fixed format, so that a module can say "I drive devices that look like this".
- **udev**: the device manager. Its daemon, `systemd-udevd`, receives uevents and acts on them with rules.
- **Device node**: a file in `/dev`, such as `/dev/sda`, that programs open to reach a device.

## Drivers: built in or loadable

**The plain idea.** The kernel can't carry code for every network card, disk controller and webcam ever made in its own image: it would be huge, and most of it would never run. So most drivers live in separate files, **kernel modules**, and the kernel loads only the ones the machine needs. The Arch Wiki puts it simply: modules "can be loaded and unloaded into the kernel upon demand" and "extend the functionality of the kernel without the need to reboot".

An analogy: the kernel is a phone, built-in drivers are its preinstalled apps, and modules are apps you install when you need them. The analogy stops at safety. A module isn't sandboxed like an app: once loaded, it runs as part of the kernel with full access to the machine, so a broken module can crash the whole system.

Because a module gets that much power, a kernel can be built to check who made it. With module signing turned on, it verifies a cryptographic signature as the module loads, and it can be set to refuse anything unsigned or signed with an invalid key. The check happens in the kernel itself, so no program outside it has to be trusted ([Linux kernel documentation, "Kernel module signing facility"](https://docs.kernel.org/admin-guide/module-signing.html)). In practice, a module you built yourself may load on one server and be refused on another.

**Built in or module is decided when the kernel is built.** In the kernel's configuration each driver is either built in or a module (marked `M`). The kernel's build also writes a file, `modules.builtin`, that lists the built-in ones. The kernel's build documentation says it exists so that modprobe does "not fail when trying to load something builtin". A built-in driver never shows up in `lsmod`, and it takes its settings only from the kernel command line.

**Where modules live.** Each kernel version has its own folder, `/lib/modules/$(uname -r)`, where `uname -r` prints the running kernel's release. Modules that ship with the kernel go under `kernel/`; modules built outside the kernel's source tree install under `updates/` by default. Next to them sit index files written by `depmod`, which you meet below. Because the folder is named after the kernel release, a new kernel brings its own modules, and modules built for one kernel don't load into another.

**Why a module is tied to one kernel.** Some operating systems keep their old driver interfaces alive for years, so an old driver keeps working. Linux deliberately doesn't promise that for drivers kept outside the kernel. Greg Kroah-Hartman, a long-time kernel developer, wrote down the reasons. The same source code produces different memory layouts depending on the compiler, the processor and the build options.

And the developers want to stay free to repair the kernel's internal interfaces, for security fixes in particular: when they change one, they fix every driver in the kernel's own source at the same time ([Kroah-Hartman, "The Linux Kernel Driver Interface"](https://docs.kernel.org/process/stable-api-nonsense.html)).

The gain is a kernel that doesn't have to carry every old, flawed interface forever. The cost falls on whoever ships a driver separately, and on you when you use one: it has to be rebuilt for each new kernel. If a graphics or storage card with a vendor's driver stops working right after a kernel update, this is the first thing to check.

```show
title: The module folder of one kernel
text: Step through /lib/modules/$(uname -r), the folder modprobe searches, from the module files to the indexes that make finding them fast.
simplifies: "Only the entries this lesson uses; a real folder holds many more index files and thousands of modules in a deep tree under kernel/."
scene:
  type: tree
  layout: outline
  from: "kernel docs kbuild/modules.rst and kbuild.rst; depmod(8); modprobe(8); Arch Wiki Modalias"
  nodes:
    - {id: root, label: "/lib/modules/<release>"}
    - {id: kernel, parent: root, label: "kernel/"}
    - {id: updates, parent: root, label: "updates/", hidden: true}
    - {id: builtin, parent: root, label: modules.builtin, hidden: true}
    - {id: dep, parent: root, label: modules.dep, hidden: true}
    - {id: depbin, parent: root, label: modules.dep.bin, hidden: true}
    - {id: alias, parent: root, label: modules.alias, hidden: true}
    - {id: symbols, parent: root, label: modules.symbols, hidden: true}
simulate:
  - caption: "One folder per kernel release, the text uname -r prints. Modules that ship with the kernel sit under kernel/, as .ko files."
    mark: {root: {text: "one per kernel", tone: info}, kernel: {text: ".ko files", tone: info}}
  - caption: "Modules built outside the kernel's source, such as a vendor's driver, install under updates/ by default."
    add: [updates]
    mark: {kernel: null, updates: {text: "external modules", tone: info}}
  - caption: "modules.builtin lists the drivers compiled into the kernel image, so modprobe doesn't fail on a name that has no file."
    add: [builtin]
    mark: {updates: null, builtin: {text: "built in, no file", tone: info}}
  - caption: "depmod reads every module and writes which modules each one needs: modules.dep, and a fast binary copy, modules.dep.bin, which modprobe reads."
    add: [dep, depbin]
    mark: {builtin: null, dep: {text: "who needs whom", tone: info}, depbin: {text: "modprobe reads this", tone: ok}}
  - caption: "depmod also gathers the aliases each module declares into modules.alias, and the symbols modules export into modules.symbols."
    add: [alias, symbols]
    mark: {dep: null, depbin: null, alias: {text: "hardware to module", tone: ok}, symbols: {text: "exported symbols", tone: muted}}
  - caption: "In the end, modprobe never searches the disk for a file. It looks a name or an alias up in these indexes, so they must be rebuilt (depmod) whenever modules are added."
    mark: {alias: null, symbols: null, root: {text: "indexed by depmod", tone: ok}}
```

**What is loaded now: `lsmod` and `/proc/modules`.** The `lsmod(8)` manual calls it "a trivial program which nicely formats the contents of the /proc/modules". You run it with no options:

```text
lsmod
```

Its first line, from kmod's source, is the header `Module                  Size  Used by`. Each line after it is one loaded module:

| Column | What it means |
|---|---|
| `Module` | the module's name, always with underscores (`snd_intel8x0m`, even if the file is `snd-intel8x0m.ko`) |
| `Size` | the memory the module takes in the kernel |
| `Used by` | first a count of users, then the names of the loaded modules that depend on it |

A count above zero means the module is in use. `/proc/modules` holds the same data with more fields. The kernel's source gives the format as `modulename size refcount deps address`, followed by the module's state: `Live`, `Loading` or `Unloading`. The address is printed as zeros unless your account may see kernel addresses, the same rule the kernel applies to `/proc/kallsyms`.

A lab container shows this well, because it has no kernel of its own. Its `/proc/modules` is the PYITE VM's list. The card below comes from a throwaway run of the lab image, which has no `lsmod` installed, so it reads the file directly.

```show
title: A container reads its host's modules
text: Step through /proc/modules inside a PYITE lab container. Every module listed belongs to the VM's kernel, which all the containers share.
simplifies: "Five of the 182 lines, and two of nf_tables's fifteen users. The run was read only: nothing was loaded."
scene:
  type: terminal
  host: "root@container: /"
  prompt: "#"
  from: "throwaway docker run --rm pyite/linux:latest (Debian 13), VM kernel 6.8.0-155-generic"
simulate:
  - caption: "uname -r prints the running kernel's release. Inside the container, that is the VM's Ubuntu kernel, not a Debian one: a container brings no kernel."
    run:
      cmd: uname -r
      out: 6.8.0-155-generic
      hl: {"6.8.0-155-generic": info}
  - caption: "The file has one line per loaded module: 182 of them, all loaded by the VM, none by the container."
    run:
      cmd: wc -l < /proc/modules
      out: "182"
      hl: {"182": info}
  - caption: "Each line reads name, size, use count, the modules that use it, state and address. overlay, the file system Docker stacks image layers with, has 3 users and is Live."
    run:
      cmd: grep -E "^(overlay|veth|raid1) " /proc/modules
      out: |
        veth 40960 0 - Live 0x0000000000000000
        overlay 204800 3 - Live 0x0000000000000000
        raid1 61440 0 - Live 0x0000000000000000
      hl: {"overlay 204800 3": ok, "0x0000000000000000": muted}
  - caption: "The address is all zeros: the container's root may not see kernel addresses. The third field is a count; the fourth names the modules that depend on this one."
    run:
      cmd: grep -E "^(bridge|nf_tables) " /proc/modules
      out: |
        bridge 405504 2 br_netfilter,nft_meta_bridge, Live 0x0000000000000000
        nf_tables 339968 249 nft_queue,nft_log,nft_limit,nft_nat,nft_masq,... Live 0x0000000000000000
      hl: {"br_netfilter,nft_meta_bridge,": info, "249": info}
  - caption: "In the end the container could read the list but not change it. Loading or removing a module would change the kernel every lab shares, which is why this lesson's commands are shown, not run in a lab."
    run:
      hl: {"Live": ok}
```

**What a module file says about itself: `modinfo`.** `modinfo` reads a module file and prints its fields as `fieldname : value`. The manual names the common ones: `filename`, `author`, `description`, `license`, `parm`, `depends` and `alias`. The Arch Wiki shows part of one, for a modem driver:

```text
$ modinfo snd_intel8x0m
   filename:       /lib/modules/2.6.14-ARCH/kernel/sound/pci/snd-intel8x0m.ko
   license:        GPL
   depends:        snd-ac97-codec,snd-pcm,snd-page-alloc,snd
   alias:          pci:v00008086d00002416sv*sd*bc*sc*i*
```

- `filename`: where the `.ko` file is, under the kernel release's folder (an old kernel here).
- `license`: the module's license.
- `depends`: the modules that must be loaded first.
- `alias`: a pattern of hardware this module drives. The real output lists fifteen. You'll read this pattern in "Automatic loading" below.

`modinfo -F alias snd_intel8x0m` prints only the named field (`-F`, field), one value a line, for scripts. `modinfo -p` prints only the parameters, and `-k <release>` reads a module of a kernel that isn't running yet.

```quiz
question: "A server's disk controller works fine, but lsmod shows no module for it. What is the most likely reason?"
choices:
  - text: "Its driver is built into the kernel image"
    correct: true
    why: "Built-in drivers are part of the kernel itself, so they never appear in lsmod; modules.builtin lists them."
  - text: "The module crashed and was unloaded"
    why: "Then the controller would stop working. A driver that's gone can't run the disk."
  - text: "lsmod shows only modules loaded by hand"
    why: "lsmod formats /proc/modules, which lists every loaded module, however it was loaded."
```

## Loading by hand: modprobe, dependencies and parameters

**The plain idea.** Many modules lean on others. A sound card driver uses the kernel's shared sound code, which is itself a module. Loading them in the right order by hand would be tedious, so `modprobe` does it for you.

`insmod` and `rmmod` are the bare tools. Their manuals call each one "a trivial program": `insmod` inserts the one file you name, `rmmod` removes the module you name, and neither looks at dependencies. Both manuals point you to `modprobe` instead, which "intelligently adds or removes a module". Given a module name, `modprobe` looks in `/lib/modules/$(uname -r)`, reads `modules.dep.bin` to find what that module needs, and loads those first. With `-r` it removes the module, and also the modules it depended on if nothing else uses them.

```text
modprobe snd_intel8x0m
modprobe -r snd_intel8x0m
modprobe -n -v snd_intel8x0m
modprobe --show-depends snd_intel8x0m
modprobe -c
```

| Command | What it does |
|---|---|
| `modprobe snd_intel8x0m` | loads the module and, first, every module it depends on |
| `modprobe -r snd_intel8x0m` | removes it, then its unused dependencies |
| `-n -v` | a dry run (`-n` does "everything but actually insert or delete"), with `-v` printing each step |
| `--show-depends` | lists the modules that would be loaded, one a line, without loading them |
| `-c` | prints the effective configuration from `/etc/modprobe.d` and the other configuration folders, then exits |

Dashes and underscores are the same to `modprobe`: it converts them, so `snd-intel8x0m` and `snd_intel8x0m` name one module. `modprobe` doesn't do the linking itself; the kernel resolves symbols and applies parameters.

**Dependencies come from `depmod`.** `depmod` "creates a list of module dependencies by reading each module" for one kernel and writes `modules.dep` and `modules.dep.bin`. If you copy a `.ko` file in by hand and skip `depmod`, `modprobe` can't find the new module by name.

**Why build an index at all?** Speed, at the moment it matters most. A distribution's kernel keeps most drivers as modules, so a starting machine asks "which module is this?" over and over. Launching a program for each question is slow, so the commands you use here are built on a library, libkmod, which opens the indexes once and answers from memory ([De Marchi, 2011](http://politreco.com/2011/12/announce-kmod-1/)). They belong to a project called kmod.

<details class="deeper"><summary>Going deeper: where kmod came from</summary>

In 2011 Lucas De Marchi and Gustavo Barbieri, at the company ProFUSION, pointed out that udev was launching the modprobe program hundreds of times during a boot, often only to learn that a driver was already there. They turned the job into a library, libkmod, and rebuilt the tools on top of it ([De Marchi, 2011](http://politreco.com/2011/12/announce-kmod-1/)).

</details>

**Module parameters.** A module may offer settings, called **parameters**, that you set when it loads. The kernel's documentation gives three ways, with its own example of the `usbcore` module and its `blinkenlights` parameter:

| Where | How you write it | Notes |
|---|---|---|
| `modprobe`'s command line | `modprobe usbcore blinkenlights=1` | this load only |
| a file in `/etc/modprobe.d` | `options usbcore blinkenlights=1` | every load from now on |
| the kernel command line | `usbcore.blinkenlights=1` | the only way for a built-in module; `modprobe` also reads it from `/proc/cmdline` |

Once a loadable module is in, the kernel's documentation says it reveals its parameters in `/sys/module/<name>/parameters/`. The `sys_module(5)` manual adds that there is one file for each parameter, holding its current value, and that some are writable, so you can change a setting without unloading the module. The Arch Wiki warns that all options for one module must sit on a single `options` line; a second `options` line for the same module replaces the first.

<details class="deeper"><summary>Going deeper: version checks</summary>

A module is built for one kernel. The Arch Wiki notes that the kernel won't load a module whose "vermagic" string doesn't match the running kernel. With module versioning on (`CONFIG_MODVERSIONS`), the kernel's documentation adds a second check: a checksum of each exported symbol's prototype, compared at load time. `modprobe --force-vermagic` skips the first check, and the Arch Wiki warns it can crash the kernel.

</details>

```quiz
question: "You copy a vendor's driver file into /lib/modules/$(uname -r)/updates/. modprobe says it can't find the module, though the file is plainly there. What did you skip?"
choices:
  - text: "Running depmod, so the module isn't in modules.dep yet"
    correct: true
    why: "modprobe looks names up in the index files depmod writes, not by searching the disk."
  - text: "Rebooting, so the kernel can see the new file"
    why: "The running kernel needs no reboot to load a module; modprobe needs an up-to-date index."
  - text: "Adding an options line for it in /etc/modprobe.d"
    why: "options lines set parameters. A module with no options loads fine."
```

## Keeping a driver out: /etc/modprobe.d

**The plain idea.** Sometimes you want a driver *not* to load: the hardware isn't needed, two drivers fight over the same device, or the driver crashes the machine. `modprobe` reads its standing orders from small files, and those files can say "don't".

**Where the files live.** `modprobe.d(5)` lists `/etc/modprobe.d`, `/run/modprobe.d`, `/usr/local/lib/modprobe.d` and `/lib/modprobe.d`, in that order of precedence. Every file ends in `.conf`. A file in a higher folder hides a file with the same name in a lower one. The Arch Wiki adds a useful check: `systemd-analyze cat-config modprobe.d` prints the effective files in order.

**`blacklist` is weaker than it sounds.** `modprobe.d(5)` says `blacklist <module>` makes modprobe ignore all of that module's internal aliases. Automatic loading works through aliases, so a blacklisted module no longer loads when its hardware appears. But the manual is explicit: it "will not prevent modulename from being loaded if requested directly by its name". The Arch Wiki adds that it still loads if another module depends on it. The wiki's example stops the personal computer (PC) speaker beeping:

```text
blacklist pcspkr
```

- `blacklist`: the command, ignore this module's aliases.
- `pcspkr`: the module's name.

The weakness makes sense once you know what the command is for. The manual describes two situations: two or more modules support the same device, or a module wrongly claims a device it can't drive ([modprobe.d(5)](https://man7.org/linux/man-pages/man5/modprobe.d.5.html)). Both are quarrels about *automatic* matching, so the command only switches off the matching, and an administrator who names the module still gets it. It's a "don't suggest this one" list, not a lock. Trouble starts when it's used as a security control, to make sure a driver can never run. That needs one of the stronger commands below.

**`install <module> /bin/false` blocks every path.** `install` tells modprobe to run a command instead of loading the module. When that command is `/bin/false`, which always fails, the Arch Wiki says this prevents the module "and any other that depends on it" from loading at all. The `modprobe.d(5)` manual calls this trick historical and recommends its `mask` command, which "prevents modulename from being loaded directly or through any of its aliases".

**From the boot loader.** If a module crashes the machine during boot, you can't edit files. Two kernel command line parameters help, and you add them for one boot as `systemd-reading-boot` showed. `module_blacklist=<a>,<b>` makes the kernel refuse to load those modules at all. `modprobe.blacklist=<a>,<b>` is read by modprobe and, as the Arch Wiki notes, only stops implicit loads.

```show
title: Three ways to keep pcspkr out
text: Step through what each method blocks, for the three ways a module gets loaded.
simplifies: "One module and three ways it gets loaded; mask and module_blacklist= are left out. Rows come from the manual and the Arch Wiki, not a run."
scene:
  type: table
  from: "modprobe.d(5), Arch Wiki Kernel module (Blacklisting)"
tables:
  "what each method stops":
    columns: [method, by its hardware alias, modprobe by name, as a dependency]
    rows: []
simulate:
  - caption: "With no configuration, pcspkr loads every way: udev asks for it by its hardware alias, you can modprobe it by name, and a module that needs it pulls it in."
    tables: {"what each method stops": {set: [[nothing set, loads, loads, loads]]}}
    mark: {"what each method stops": {nothing set: muted}}
  - caption: "blacklist pcspkr in a modprobe.d file: modprobe ignores the module's aliases, so the hardware no longer pulls it in. By name or as a dependency it still loads."
    tables: {"what each method stops": {set: [[blacklist pcspkr, blocked, loads, loads]]}}
    mark: {"what each method stops": {blacklist pcspkr: {by its hardware alias: ok, modprobe by name: warn, as a dependency: warn}}}
  - caption: "modprobe.blacklist=pcspkr on the kernel command line stops implicit loads only, like the file, for one boot."
    tables: {"what each method stops": {set: [[modprobe.blacklist=pcspkr, blocked, loads, loads]]}}
    mark: {"what each method stops": {modprobe.blacklist=pcspkr: {by its hardware alias: ok, modprobe by name: warn, as a dependency: warn}}}
  - caption: "install pcspkr /bin/false: modprobe runs a command that always fails instead of loading it, so every path fails, dependents included. That ends the beeping for good."
    tables: {"what each method stops": {set: [[install pcspkr /bin/false, blocked, blocked, blocked]]}}
    mark: {"what each method stops": {install pcspkr /bin/false: ok}}
```

**Why the initramfs needs rebuilding.** Some drivers load before the real root file system is mounted, from the initramfs that `systemd-reading-boot` described. Those early modules read the copy of `/etc/modprobe.d` inside the initramfs, not the one on disk. So after blacklisting a module that loads early, rebuild the initramfs so it gets your new file: `update-initramfs -u` on Debian, `dracut --force` on RHEL.

Debian's wiki gives the steps in that order: write the `blacklist` line, run `depmod -ae`, and run `update-initramfs -u`. It also warns that modules listed in `/etc/initramfs-tools/modules` are loaded regardless, so take them out of that list first.

```quiz
question: "You added blacklist nouveau to /etc/modprobe.d/nouveau.conf and rebooted, but lsmod still shows nouveau. Which check comes first?"
choices:
  - text: "Whether the module is loaded from the initramfs, which still holds the old configuration"
    correct: true
    why: "Early modules load from the initramfs's own copy of modprobe.d; rebuild it so the blacklist goes along."
  - text: "Whether the file name ends in .rules"
    why: "That's udev's suffix. modprobe.d files end in .conf, as this one does."
  - text: "Whether blacklist needs a reboot twice"
    why: "One boot is enough when the right copy of the file is read. The question is which copy was read."
```

## sysfs: the kernel's object tree

**The plain idea.** The kernel keeps a list of every device it knows, which bus each sits on, which driver controls it, and what class of thing it is. sysfs, mounted at `/sys`, shows that list as folders and files. The kernel's sysfs documentation describes it as a way "to export kernel data structures, their attributes, and the linkages between them to userspace".

An analogy: `/sys` is a building's directory board, with every room (device) listed by floor (where it physically hangs), and side boards by department (class) and corridor (bus) that point back to the rooms. The analogy stops in two places. The board is written live by the kernel, not by a person, and nothing in it is stored on disk. And some entries are switches: writing to a file changes the kernel.

**How it is laid out.** Devices hang off buses, such as the Peripheral Component Interconnect (PCI) bus that cards plug into, and USB. The kernel's documentation and its "rules on how to access information in sysfs" give the layout:

| Folder | What it holds |
|---|---|
| `/sys/devices` | the device tree itself, nested as the devices hang off each other. The rules call this the "only one valid place" to read the hierarchy |
| `/sys/bus/<bus>/devices`, `/drivers` | for each bus type: links to its devices, and a folder per loaded driver on that bus |
| `/sys/class/<class>` | devices grouped by what they are (`net`, `block`, `video4linux`), as links into `/sys/devices` |
| `/sys/dev/char`, `/sys/dev/block` | links named by device number (`major:minor`), to go from a `/dev` file to its sysfs folder |
| `/sys/module/<name>` | one folder per module, with `parameters/` |

Each file is one attribute. The documentation says attributes should be plain text files, "preferably with only one value per file". It also says this layout is an application binary interface (ABI) that must stay stable, which is why scripts and udev can rely on it. Inside a device's folder, two links answer the common questions: `subsystem` names its bus or class, and `driver` names the driver bound to it. In both, the rules say to use "only the last element of the target path".

**Why one value per file?** Look at a file that packs a table into text, and imagine writing a program to read it. Every program needs its own parser, and every parser can be wrong. Patrick Mochel, who wrote sysfs, gives the same reason from the kernel's side: text-parsing bugs spread as developers copy code they believe is correct, and a file holding one value needs almost no parsing ([Mochel, 2005](https://www.kernel.org/pub/linux/kernel/people/mochel/doc/papers/ols-2005/mochel.pdf), section 7).

<details class="deeper"><summary>Going deeper: where sysfs came from</summary>

sysfs started as a debugging aid. While Patrick Mochel was writing a new driver model for the 2.5 development kernels, he needed to see the device tree he was building, and first printed it through the existing process file system. Under what he calls "strict urging from Linus Torvalds" he moved it to a file system of its own. Other parts of the kernel found it useful, so it was made general and renamed ([Mochel, 2005](https://www.kernel.org/pub/linux/kernel/people/mochel/doc/papers/ols-2005/mochel.pdf)).

</details>

The cost is a great many tiny files, and a tool that wants the full picture of a device has to open a lot of them.

**Why there are rules for reading it.** The tree mirrors structures inside the kernel, and those are allowed to change. So the documentation asks programs to rely only on the parts that are meant to last, and to use an existing tool such as udev where they can ([Rules on how to access information in sysfs](https://docs.kernel.org/admin-guide/sysfs-rules.html)). A script with a long, fixed path to one device may work for years and then break after a kernel update or a move to another slot.

**Against `/proc`.** Both are pseudo-file systems the kernel writes on the spot. `/proc`, which you met in `systemd-processes-proc-sysctl`, is mostly about processes, plus kernel settings under `/proc/sys`, with many values in one file. `/sys` is the device model, one value per file, with links that join the tree together.

```show
title: One webcam, found four ways in /sys
text: Step through a slice of /sys for the USB webcam from the Arch Wiki's udev example, then the folder of one module's settings.
simplifies: "A handful of the thousands of entries; the folder names come from the Arch Wiki's example device, the usbcore parameter from the kernel's documentation."
scene:
  type: tree
  layout: outline
  from: "Arch Wiki udev (attribute-walk example); kernel docs sysfs.rst, sysfs-rules, kernel-parameters"
  nodes:
    - {id: sys, label: /sys}
    - {id: devices, parent: sys, label: "devices/"}
    - {id: pci, parent: devices, label: "pci0000:00/"}
    - {id: bridge, parent: pci, label: "0000:00:04.1/"}
    - {id: usb3, parent: bridge, label: "usb3/"}
    - {id: cam, parent: usb3, label: "3-2/"}
    - {id: intf, parent: cam, label: "3-2:1.0/"}
    - {id: video, parent: intf, label: "video4linux/video2/"}
    - {id: class, parent: sys, label: "class/"}
    - {id: classv, parent: class, label: "video4linux/video2 →"}
    - {id: bus, parent: sys, label: "bus/"}
    - {id: busd, parent: bus, label: "usb/devices/3-2 →"}
    - {id: module, parent: sys, label: "module/"}
    - {id: usbcore, parent: module, label: "usbcore/"}
    - {id: parm, parent: usbcore, label: "parameters/blinkenlights"}
simulate:
  - caption: "The real folders are under /sys/devices, nested the way the hardware hangs together: the PCI bus, a USB controller on it, then USB bus 3."
    mark: {devices: {text: the only hierarchy, tone: info}, usb3: {text: USB bus 3, tone: info}}
  - caption: "The camera is device 3-2 on that bus, with files such as idVendor (05a9) and idProduct (4519). Its interface 3-2:1.0 carries the video device, video2."
    mark: {usb3: null, cam: {text: "idVendor 05a9", tone: ok}, video: {text: "→ /dev/video2", tone: ok}}
  - caption: "/sys/class groups devices by what they are. class/video4linux/video2 is only a link back to the folder under devices/."
    mark: {cam: null, classv: {text: link, tone: info}, video: {text: same device, tone: info}}
  - caption: "/sys/bus/usb/devices lists every device on the USB bus type, again as links into devices/. A bus's drivers/ folder lists the drivers loaded for it."
    mark: {classv: null, video: null, busd: {text: link, tone: info}, cam: {text: same device, tone: info}}
  - caption: "/sys/module has one folder per module. A loadable module, once loaded, shows each parameter as a file holding its value."
    mark: {busd: null, cam: null, devices: null, parm: {text: "one value", tone: ok}}
  - caption: "Four doors, one device: the tree under devices/ is the real object; class/ and bus/ are indexes into it, and module/ holds the drivers' settings."
    mark: {parm: null, cam: {text: "the real object", tone: ok}, classv: muted, busd: muted}
```

```quiz
question: "A network card works but you don't know which driver runs it. Where in sysfs do you look?"
choices:
  - text: "The driver link inside the card's device folder, reading the last part of its target"
    correct: true
    why: "Each bound device has a driver link; sysfs's rules say its last path element is the driver's name."
  - text: "The parameters folder of every module in /sys/module"
    why: "That shows each module's settings, not which device it drives."
  - text: "/proc/modules, the line with the highest use count"
    why: "A use count says something depends on a module, not which device it drives."
```

## Automatic loading: uevents and modaliases

**The plain idea.** When the kernel finds a device, it doesn't know which module to load. But every module carries a list of the hardware it drives. All the kernel has to do is describe the device in the same format, and let user space look the description up.

**The description: the modalias.** The kernel writes it into a `modalias` file in the device's sysfs folder, and puts it in the uevent as `MODALIAS=`. The Arch Wiki's Modalias page reads one for a PCI (Peripheral Component Interconnect) device:

```text
pci:v00008086d000024DBsv0000103Csd0000006Abc01sc01i8A
```

| Part | Meaning |
|---|---|
| `pci:` | the bus type |
| `v00008086` | vendor identifier (ID): 8086, which `lspci` names as Intel |
| `d000024DB` | device ID, 24DB |
| `sv…`, `sd…` | subsystem vendor and device, which most drivers ignore |
| `bc01`, `sc01` | base class and subclass, the generic kind of device |
| `i8A` | programming interface, meaningful only for a few classes |

**The other half: aliases in modules.** A module declares patterns, such as `alias: pci:v00008086d00002416sv*sd*bc*sc*i*` in the `modinfo` output above, where `*` matches anything. `depmod` collects every module's patterns into `modules.alias`, one line each, such as `alias pci:v00008086d00002416sv*sd*bc*sc*i* snd_intel8x0m`. Nobody maintains this table by hand: it is rebuilt from the modules each time `depmod` runs.

**Who does the lookup.** systemd ships a rule file, `80-drivers.rules`, whose key line is:

```text
ENV{MODALIAS}=="?*", RUN{builtin}+="kmod load"
```

- `ENV{MODALIAS}=="?*"`: match any event whose `MODALIAS` property has at least one character.
- `RUN{builtin}+="kmod load"`: run udev's built-in `kmod` command (kmod is the library behind `modprobe`), which loads the modules whose aliases match.

The file starts with `ACTION!="add", GOTO="drivers_end"`, so this happens only for devices being added. Once the module is in, the kernel's driver core matches it to the device. The kernel's binding documentation says the bus compares the device's ID with the IDs the driver supports, then calls the driver's probe function. When probing succeeds, the device joins its class.

**The `/dev` node.** In the file system the kernel mounts at `/dev`, `devtmpfs`, its driver core maintains device nodes "with their default names and permissions". In the kernel's words, udev "runs on top, managing permissions and adding meaningful symlinks".

Two programs for one folder looks like duplication, and there is a reason for it. Before the kernel made the basic nodes itself, a machine had to get udev running before it had a usable device folder, which slowed the boot and made rescue shells fragile ([LWN, "The return of devfs"](https://lwn.net/Articles/331818/)).

<details class="deeper"><summary>Going deeper: who gave the kernel its device nodes</summary>

In 2009 Kay Sievers, Jan Blunck and Greg Kroah-Hartman proposed that the kernel create the basic nodes itself ([LWN, "The return of devfs"](https://lwn.net/Articles/331818/)).

</details>

The split keeps each side to what it knows. The kernel knows which devices exist, so it makes plain nodes that only root can use. Permissions, groups and friendly names are local policy, and stay with udev ([Linux commit 2b2af54a](https://github.com/torvalds/linux/commit/2b2af54a5bb6f7e80ccf78f20084b93c398c3a8b)).

```show
title: A webcam plugged in, event by event
text: Step through one hot-plug, from the kernel's first uevent to a stable name in /dev.
simplifies: "Device paths are the Arch Wiki's example, shortened to their tail. The driver isn't named, the hardware database and permission rules are left out, and only one uevent per device is shown."
scene:
  type: ladder
  from: "Arch Wiki udev and Modalias; systemd 80-drivers.rules; kernel Kconfig DEVTMPFS; driver binding doc"
  parties: [{kernel: kernel}, {udevd: systemd-udevd}, {rules: rule files}, {dev: /dev}]
simulate:
  - caption: "You plug the camera in. The kernel finds device 3-2 and sends a uevent: action add, its path under /sys/devices, subsystem usb, and a MODALIAS."
    send: [{from: kernel, to: udevd, label: "uevent add …/usb3/3-2 (usb)"}]
  - caption: "systemd-udevd runs every rule file in order against the event. 80-drivers.rules matches, because the event has a MODALIAS."
    send: [{from: udevd, to: rules, label: "match ENV{MODALIAS}"}]
    mark: {rules: "80-drivers.rules"}
  - caption: "The rule's RUN{builtin} asks kmod to load the modules whose aliases in modules.alias match the MODALIAS. kmod inserts the module into the kernel."
    send: [{from: udevd, to: kernel, label: "kmod load (by modalias)"}]
  - caption: "The bus matches the device's ID against the IDs the new driver supports and calls its probe. The driver binds and registers a video device, which raises its own uevent."
    mark: {kernel: "driver bound"}
    send: [{from: kernel, to: udevd, label: "uevent add …/video4linux/video2"}]
  - caption: "devtmpfs, maintained by the kernel, already has the node /dev/video2 with default permissions."
    send: [{from: kernel, to: dev, label: "devtmpfs: /dev/video2"}]
  - caption: "The admin's 83-webcam.rules matches vendor 05a9, product 4519 and adds SYMLINK video-cam."
    send: [{from: udevd, to: rules, label: "match idVendor 05a9, idProduct 4519"}]
    mark: {rules: "83-webcam.rules"}
  - caption: "udev creates /dev/video-cam pointing at video2. Programs open the stable name, whatever number the camera got this time."
    send: [{from: udevd, to: dev, label: "symlink /dev/video-cam → video2"}]
    mark: {dev: "video-cam ready"}
```

**At boot: coldplug.** Devices that were present before udev started sent their uevents into the void. systemd's `systemd-udev-trigger.service` ("Coldplug All udev Devices") fixes this: it runs `udevadm trigger --type=all --action=add`, which asks the kernel to replay an add event for every device, so the same rules run for them. The Arch Wiki sums it up: today all the module loading a machine needs is handled automatically by udev.

<details class="deeper"><summary>Going deeper: why /dev/sda can become /dev/sdb</summary>

The Arch Wiki notes that udev handles events concurrently, so module loading order isn't preserved across boots, and two disks can swap names between boots. `udev(7)` says the same of the kernel: it "usually just assigns unpredictable device names based on the order of discovery". That's why udev's `60-persistent-storage.rules` adds the `/dev/disk/by-id`, `by-uuid`, `by-label` and `by-path` links, and why `/etc/fstab` names disks by UUID (universally unique identifier), as the storage labs do.

</details>

```quiz
question: "A new card's module is installed and depmod has run, but plugging the card in loads nothing. modprobe by name works. Where do you look next?"
choices:
  - text: "Whether a modprobe.d file blacklists the module, since blacklist only stops loading by alias"
    correct: true
    why: "Automatic loading goes through the modalias, which is an alias; blacklist removes exactly that path."
  - text: "Whether the kernel was built with the driver built in"
    why: "Then there'd be no module to load by name. modprobe by name working says it's a module."
  - text: "Whether /proc/modules is writable"
    why: "/proc/modules is a read-only listing; nothing loads a module by writing to it."
```

## udev rules: matching and assigning

**The plain idea.** A udev rule is one line that says "for devices that look like this, do that". The "look like this" half is made of **match keys**; the "do that" half is made of **assignment keys**. udev checks every rule against every event.

**The problem udev was written for.** In the early 2000s, the device folder was filled at installation time with a node for every device the machine might ever have. Greg Kroah-Hartman, then at IBM, counted over 18 thousand entries on a Red Hat 9 system, and nothing told you which ones were real. Names moved, too. His example is two printers on USB: plug them in through a hub, the kernel finds them in a different order, and your print job comes out of the wrong one ([Kroah-Hartman, 2003](https://www.kernel.org/doc/ols/2003/ols2003-pages-249-257.pdf)).

**Why rules in user space, and not in the kernel?** There was already a kernel answer, called devfs, which showed only the devices that were present. Kroah-Hartman's objection was that it also fixed their names. Kernel developers prefer not to force such policies on users: "the kernel should not care what a user wants to call a device".

So udev split the work. The kernel reports facts, and a program you can configure decides names. The price is one more moving part: when a rule is wrong, the kernel sees the device perfectly well and the name you expected still isn't there.

**Where rules live, and which file wins.** `udev(7)` reads rules from `/usr/lib/udev/rules.d` (shipped by packages), `/usr/local/lib/udev/rules.d`, `/run/udev/rules.d` (made at runtime) and `/etc/udev/rules.d` (yours). Only files ending in `.rules` count. All the files are sorted together by name and read in that order, whatever folder they come from. That's why names start with a number. If two files have the same name, only one is read: the one in `/etc` beats `/run`, which beats `/usr`. A same-named link to `/dev/null` in `/etc` turns a shipped file off entirely.

```show
title: Rule files in the order udev reads them
text: Step through how udev sorts rule files from two folders into one list, and what a same-named file in /etc does.
simplifies: "Five of the rule files systemd ships and two admin files; real systems have dozens. The 60- override is an example of the rule, not a recommendation."
scene:
  type: table
  from: "udev(7); systemd rules.d (file names); Arch Wiki udev (83-webcam.rules)"
tables:
  "rules, in reading order":
    columns: [file, folder, does]
    rows:
      - [50-udev-default.rules, /usr/lib/udev/rules.d, defaults for many devices]
      - [60-persistent-storage.rules, /usr/lib/udev/rules.d, /dev/disk/by-* links]
      - [80-drivers.rules, /usr/lib/udev/rules.d, kmod load by modalias]
      - [80-net-setup-link.rules, /usr/lib/udev/rules.d, network interface names]
      - [99-systemd.rules, /usr/lib/udev/rules.d, tags devices for systemd]
simulate:
  - caption: "Files shipped with systemd sit in /usr/lib/udev/rules.d. udev reads them by name: 50 before 60 before 80 before 99."
    mark: {"rules, in reading order": {50-udev-default.rules: info}}
  - caption: "The admin adds 83-webcam.rules in /etc/udev/rules.d. It sorts in between by its name, not after them all because it is in /etc."
    tables: {"rules, in reading order": {set: [[83-webcam.rules, /etc/udev/rules.d, SYMLINK video-cam]]}}
    mark: {"rules, in reading order": {50-udev-default.rules: null, 83-webcam.rules: ok}}
  - caption: "So 80-drivers.rules has already loaded the camera's driver when 83-webcam.rules runs, and 99-systemd.rules comes after both."
    mark: {"rules, in reading order": {83-webcam.rules: null, 80-drivers.rules: info, 99-systemd.rules: info}}
  - caption: "The admin copies 60-persistent-storage.rules into /etc/udev/rules.d to change it. Same name, higher folder: the /etc copy is read and the shipped one is skipped."
    tables: {"rules, in reading order": {set: [[60-persistent-storage.rules, /etc/udev/rules.d, the admin's copy]]}}
    mark: {"rules, in reading order": {80-drivers.rules: null, 99-systemd.rules: null, 60-persistent-storage.rules: warn}}
  - caption: "In the end, one list sorted by name. The /etc copy now shadows the vendor file, so a fix systemd later ships in its own 60- file never runs until the copy is removed."
    mark: {"rules, in reading order": {60-persistent-storage.rules: bad}}
```

**Match keys and assignment keys.** In a rule, `==` and `!=` compare; `=`, `+=`, `-=` and `:=` assign. The keys you meet first:

| Kind | Key | Meaning |
|---|---|---|
| match, this device | `ACTION`, `KERNEL`, `SUBSYSTEM`, `DRIVER`, `ATTR{file}`, `ENV{prop}` | the event, the kernel's name, its subsystem, its driver, a sysfs attribute, a property |
| match, a parent | `KERNELS`, `SUBSYSTEMS`, `DRIVERS`, `ATTRS{file}` | the same, on any device above it; all must match the same parent |
| assign | `SYMLINK`, `OWNER`, `GROUP`, `MODE` | an extra name in `/dev`, the node's owner, group and permissions |
| assign | `NAME` | the name, for network interfaces only: udev can't rename device nodes |
| assign | `RUN{…}`, `ENV{prop}`, `TAG` | run a program, set a property, tag the device |

`udev(7)` warns that programs started by `RUN` must be "very short-running"; long jobs belong in a systemd service started with the `SYSTEMD_WANTS` property.

**Writing a symlink rule.** The Arch Wiki's example starts from a camera that is `/dev/video2` today and might be `/dev/video0` tomorrow. First, list what you can match on:

```text
udevadm info --attribute-walk --name=/dev/video2
```

- `info`: query udev's view of one device.
- `--attribute-walk` (`-a`): print the device's sysfs attributes, then each parent's, up to the top, "in the udev rules key format".
- `--name=/dev/video2` (`-n`): pick the device by its `/dev` name; `--path=` picks it by its `/sys` path instead.

The output, as the wiki shows it, starts with the device and climbs:

```text
looking at device '/devices/pci0000:00/0000:00:04.1/usb3/3-2/3-2:1.0/video4linux/video2':
  KERNEL=="video2"
  SUBSYSTEM=="video4linux"
looking at parent device '/devices/pci0000:00/0000:00:04.1/usb3/3-2':
  KERNELS=="3-2"
  SUBSYSTEMS=="usb"
  ATTRS{idVendor}=="05a9"
  ATTRS{idProduct}=="4519"
  ATTRS{product}=="USB Camera"
```

- The first block is the device itself, so its keys have no S: `KERNEL`, `SUBSYSTEM`.
- Each "parent device" block is one level up, so its keys end in S. The Universal Serial Bus (USB) device `3-2` carries the vendor and product IDs.
- A rule may combine the device's own keys with those of one single parent.

The wiki's rule, in `/etc/udev/rules.d/83-webcam.rules`:

```text
KERNEL=="video[0-9]*", SUBSYSTEM=="video4linux", SUBSYSTEMS=="usb", ATTRS{idVendor}=="05a9", ATTRS{idProduct}=="4519", SYMLINK+="video-cam"
```

The first five keys match: any `video` node, of class `video4linux`, under a USB parent with that vendor and product. `SYMLINK+=` adds `/dev/video-cam` alongside whatever name the kernel gave. The match is case sensitive, so `05A9` would not match.

**Testing and applying.** Four commands help:

- `udevadm test <sys-path>` simulates an event for a device and prints what the rules would do.
- `udevadm control --reload` makes udevd reread rule files, but the manual is clear that this "does not apply any changes to already existing devices".
- `udevadm trigger` replays events so they do; its default action is `change`, and `--subsystem-match=` (`-s`) limits it to one subsystem.
- `udevadm monitor` lets you watch events live. It prints each kernel uevent and each udev event after its rules ran (`--kernel` or `--udev` for one kind, `--property` for their properties).

The Arch Wiki shows lines from the monitor like:

```text
KERNEL[26652.638931] add      /devices/pci0000:00/0000:00:01.2/0000:02:00.0/0000:03:05.0/0000:05:00.0/usb1/1-3 (usb)
```

That is the source (`KERNEL`), a timestamp, the action (`add`), the device's path in `/sys`, and its subsystem.

```quiz
question: "You wrote a correct rule in /etc/udev/rules.d for a USB disk that is already plugged in. ls /dev shows no new link. What is the best next step?"
choices:
  - text: "Replay the device's events with udevadm trigger, or unplug and replug it"
    correct: true
    why: "Rules apply to new events. Reloading rereads the files, but only a new event runs them for an existing device."
  - text: "Move the rule to /usr/lib/udev/rules.d so it has priority"
    why: "/etc has the highest priority; /usr/lib is for packages and loses to /etc."
  - text: "Rename the rule's SYMLINK key to NAME"
    why: "udev can rename only network interfaces; a disk's node keeps the kernel's name."
```

## Interface names that stay put

**The plain idea.** On old systems, the first network card found was `eth0` and the next `eth1`. systemd's page on predictable names explains the problem: the kernel's probing order "is generally not fixed anymore", so adding a card could swap the names, and a firewall rule for `eth0` would suddenly guard the wrong network. The fix: name each card after something that doesn't change, such as where it sits.

**What was tried first.** The obvious fix is to remember each card by its Media Access Control (MAC) address, the number built into the card, and always give it the same number. udev did that for a while, and systemd's page lists why it was dropped:

- It had to write a file on the running system, which fails on a read-only one and changes an image meant to be identical everywhere.
- On many virtual machines the MAC address isn't fixed.
- Worst, udev was handing out names of the eth0 kind while the kernel was handing out the same ones, and the two raced.

The biosdevname tool showed another way, naming a card by its place on the mainboard, and systemd made a similar scheme the default in version 197 ([systemd, Predictable Network Interface Names](https://systemd.io/PREDICTABLE_INTERFACE_NAMES/)).

**What it costs.** The same page is honest about it: the names are harder to read, and on a machine with one card you can no longer assume what it's called. You have to look first. In exchange, a replaced card in the same slot keeps its name, and so do the firewall rules written for it.

**How the name is built.** `systemd.net-naming-scheme(7)` starts every name with two letters for the type: `en` Ethernet, `wl` wireless local area network (WLAN), `ww` wireless wide area network (WWAN). Then comes one of these:

| Kind | Built from | Example from the manual |
|---|---|---|
| `o<index>` | the firmware's index for an on-board port | `eno1` |
| `s<slot>` | the hot-plug slot number | `ens1` |
| `p<bus>s<slot>` | the PCI location | `enp5s0`, `wlp3s0` |
| `x<MAC>` | the Media Access Control (MAC) address | `enx000000000466` |

udev works these out as properties (`ID_NET_NAME_ONBOARD`, `ID_NET_NAME_SLOT`, `ID_NET_NAME_PATH`, `ID_NET_NAME_MAC`). Which one wins is set by a `.link` file. The shipped `99-default.link` holds `NamePolicy=keep kernel database onboard slot path`: try each source in order, and use the first that gives a name. `mac` isn't in the list, so MAC names are opt-in.

```show
title: Naming one Ethernet card
text: Step through NamePolicy from 99-default.link for the card in the manual's Example 3, a card in a hot-plug slot.
simplifies: "Assumes keep, kernel and database give no name for this card; the manual's example lists only the MAC, slot and path names."
scene:
  type: lanes
  from: "systemd.link(5) 99-default.link; systemd.net-naming-scheme(7) Example 3"
  lanes: [{card: "0000:05:00.0"}]
  slots: [{keep: keep}, {kernel: kernel}, {database: database}, {onboard: onboard}, {slot: slot}, {path: path}]
simulate:
  - caption: "The card appears at PCI address 0000:05:00.0. 80-net-setup-link.rules calls net_setup_link, which reads 99-default.link and tries the policies left to right."
    pins: {now: keep}
    mark: {card.keep: {text: no name yet, tone: muted}}
  - caption: "keep: no program gave it a name. kernel: the kernel's own name isn't marked predictable. database: no hardware database entry, in this example."
    pins: {now: database}
    mark: {card.kernel: {text: none, tone: muted}, card.database: {text: none, tone: muted}}
  - caption: "onboard: the firmware gives no on-board index for a card in a slot, so there is no eno name."
    pins: {now: onboard}
    mark: {card.onboard: {text: none, tone: muted}}
  - caption: "slot: the firmware reports hot-plug slot 1, so ID_NET_NAME_SLOT is ens1. It's the first policy with a name, so the card is named ens1."
    pins: {now: slot}
    mark: {card.slot: {text: ens1 (chosen), tone: ok}}
  - caption: "path would have given enp5s0, and the MAC name enx000000000466, but neither is consulted. The card is ens1 on every boot, however many cards are added."
    mark: {card.path: {text: enp5s0 (unused), tone: muted}}
```

**Your own names.** `systemd.link(5)` shows a file `/etc/systemd/network/10-dmz.link` that names the card with MAC `00:a0:de:63:7a:e6` `dmz0`:

```text
[Match]
MACAddress=00:a0:de:63:7a:e6

[Link]
Name=dmz0
```

- `[Match]` `MACAddress=`: which card this file is for.
- `[Link]` `Name=`: the name to give it.
- The `10-` prefix matters: the first matching `.link` file in name order wins, so it must sort before `99-default.link`.

The manual warns against names the kernel might use, such as `eth0`; pick a prefix of your own (`lan0`, `dmz0`). To turn predictable names off, pass `net.ifnames=0` on the kernel command line, or mask `99-default.link` with a link to `/dev/null` in `/etc/systemd/network`. The `systemd-reading-boot` lesson's example server booted with `net.ifnames=0`, so its cards keep the kernel's `eth` names. You'll configure interfaces by name in `hostnet-config-networkmanager`.

```quiz
question: "After adding a second network card to an old server, the firewall now protects the wrong network. The interfaces are called eth0 and eth1. What happened?"
choices:
  - text: "The kernel found the cards in a different order, so eth0 now names the other card"
    correct: true
    why: "Kernel names follow probing order, which isn't fixed; predictable names come from the slot or location instead."
  - text: "The new card's module was blacklisted"
    why: "Then it would have no interface at all, not a swapped name."
  - text: "udev renamed both cards to their MAC names"
    why: "MAC names are opt-in and start with enx; the names here are still eth0 and eth1."
```

## Listing the hardware

**The plain idea.** Each listing tool is a reader of one of the places you've met: sysfs, the udev database, or the kernel's log. Knowing which one tells you why a tool may show less than you expect.

| Tool | What it shows | Where it reads |
|---|---|---|
| `lspci -k` | PCI devices; `-k` adds the driver in use and the modules able to drive each | the PCI library (pcilib(7)) and the `pci.ids` name list |
| `lsusb -t` | USB buses and devices; `-t` as a tree of the physical layout | `/dev/bus/usb`, with names from udev's hardware database |
| `lscpu` | processor model, cores, threads, caches | sysfs and `/proc/cpuinfo` |
| `lsblk` | block devices as a tree, except RAM disks | sysfs and the udev database |
| `dmesg` | the kernel's message buffer, where drivers report | `/dev/kmsg` |

A few cautions from the manuals:

- `lspci` shows less to normal users, because some of a device's configuration space is root-only.
- `lscpu` in a VM describes the guest's virtual processors, and the manual says cores per socket "can be wrong" on virtual hardware.
- `lsblk` without the udev database reads labels and UUIDs from the disks itself, which needs root.
- `dmesg -T` prints readable times, which the manual warns "could be inaccurate", and `dmesg -w` waits for new messages.
- On some systems `dmesg` reports permission denied for normal users, because of the kernel's `dmesg_restrict` setting.

**Why a container can't help.** In a PYITE lab, `lspci` would list the VM's virtual hardware, `lsmod` the VM's modules, and `dmesg` the VM's kernel log, if the container may read them at all. Loading a module would change the one kernel that every container shares. And systemd ships `systemd-udevd.service` with `ConditionPathIsReadWrite=/sys`, so udev starts only where it may write to sysfs. That's why this lesson is a reading.

## What goes wrong and how you'd see it

**A missing firmware file.** Many devices need a firmware file the driver sends them at start. The kernel looks for it in `/lib/firmware/updates/<release>/`, `/lib/firmware/updates/`, `/lib/firmware/<release>/` and `/lib/firmware/`. If it isn't there, the kernel's firmware loader logs, with the file name and an error number filled in:

```text
Direct firmware load for <file> failed with error <number>
```

You'd see it in `dmesg` or `journalctl -k`, with the device's name in front. The driver is loaded, so `lsmod` looks fine, but the device doesn't work. The fix is to install the file where the kernel looks. If the driver is built in or loads from the initramfs, the kernel's documentation says the firmware must be in the initramfs too, or the driver asks for it before the root file system is there.

Why isn't the firmware simply part of the driver? Because they are different pieces of code with different homes. The driver runs inside the kernel; the firmware is loaded onto a small controller inside the device ([Linux kernel documentation, "Firmware API introduction"](https://docs.kernel.org/driver-api/firmware/introduction.html)). That is also why the two can go missing separately.

**A blacklisted driver.** `lspci -k` shows no driver handling the device, and `modprobe` by name loads it fine. Search every configuration folder, not just `/etc`: the Arch Wiki points out that a blacklist may sit in `/usr/lib/modprobe.d`, shipped by a package. `modprobe -c | grep <module>` shows the effective configuration, with every `blacklist` line.

**A renamed interface.** A network configuration names `eth0`, but the card is now `enp5s0` (or the reverse), so nothing comes up. Compare the interface names the system has with the ones the configuration expects, and look for `net.ifnames=` in `/proc/cmdline` and for `.link` files in `/etc/systemd/network`. A custom name like `eth0` set by a rule can collide with a name the kernel gives another card, which is why `systemd.link(5)` calls it "dangerous".

**A rule that does nothing.** The rule file doesn't end in `.rules`, a same-named file elsewhere shadows it, or the device was already present and no new event came. `udevadm test` on the device's `/sys` path shows which rules ran.

**A module that won't load after an update.** The Arch Wiki notes that after a kernel upgrade without a reboot, `modprobe` may fail with no message at all, because `/lib/modules/$(uname -r)` for the running kernel is gone. Reboot into the new kernel. A module built for another kernel fails its version check instead; `dmesg` usually says more than the tool, as the `insmod(8)` manual itself notes.

## Summary

- A driver is either built into the kernel or kept in a module file. A built-in driver never shows up in the list of loaded modules.
- A module is built for one kernel, so a driver from a vendor has to be rebuilt for each new one.
- modprobe loads a module together with everything it depends on, using an index that depmod writes.
- A blacklist line only stops automatic loading. Blocking a driver completely needs a stronger command.
- sysfs shows the kernel's devices, buses, classes and drivers as folders of small files, with one value in each.
- The kernel announces a new device with a uevent. udev looks up the device's modalias, and the matching module is loaded.
- udev rules match a device and then assign names, owners and permissions. When two files share a name, the one in /etc is read.
- Predictable interface names come from where a card sits, so they don't depend on the order in which cards are found.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Kernel module | Kernel code in a separate file, loaded when needed | Drivers: built in or loadable |
| Built-in driver | A driver compiled into the kernel image itself | Drivers: built in or loadable |
| Module parameter | A setting a module offers when it loads | Loading by hand |
| Blacklist | A line that makes modprobe ignore a module's own aliases | Keeping a driver out |
| sysfs | The file system at /sys that shows the kernel's devices and drivers | sysfs: the kernel's object tree |
| uevent | The message the kernel sends when a device is added, changed or removed | Automatic loading |
| Modalias | A string that describes a device's identity in a fixed format | Automatic loading |
| Coldplug | Replaying add events for devices that were there before udev started | Automatic loading |
| Device node | A file in /dev that programs open to reach a device | Concepts for this lesson |
| Match key and assignment key | The half of a udev rule that selects a device, and the half that acts | udev rules |
| Predictable interface name | A network card's name built from something that doesn't change | Interface names that stay put |
| Firmware file | Code the driver sends to a small controller inside the device | What goes wrong |

## Check your understanding

1. A USB network adapter shows up in `lsusb` but never gets an interface. Walk through the four parties of the Introduction, and name one command that tests each step.

   <details class="deeper"><summary>Answer</summary>

   The kernel saw the device, because `lsusb` lists it. Check udev saw the event with `udevadm monitor` while replugging. Check a module claims it: `modinfo -F alias` on the expected module shows the patterns it drives (for a PCI card, `lspci -k` lists the modules able to drive it). Check it isn't blacklisted with `modprobe -c`. Finally `dmesg` shows whether the driver bound or complained, for example about missing firmware.

   </details>

2. Why does `blacklist` stop a driver from loading at boot, yet `modprobe` by name still loads it?

   <details class="deeper"><summary>Answer</summary>

   At boot, drivers load through udev's `kmod load` by modalias, which is an alias lookup. `blacklist` makes modprobe ignore the module's internal aliases, so that path is closed. A load by name doesn't use an alias. To block every path, use `install <module> /bin/false` (or `mask` where available).

   </details>

3. You changed `/usr/lib/udev/rules.d/60-persistent-storage.rules` directly. After a package update your change is gone. What should you have done, and what is the catch?

   <details class="deeper"><summary>Answer</summary>

   Put your own rules in a file in `/etc/udev/rules.d`, which packages don't overwrite. A file with its own name runs alongside the shipped ones. A copy with the same name shadows the shipped file completely, so it also hides any fixes the package ships later.

   </details>

4. Two servers of the same model name their first card differently: `eno1` on one and `enp2s0` on the other. How can that happen with the same `99-default.link`?

   <details class="deeper"><summary>Answer</summary>

   `NamePolicy` tries `onboard` before `path`. If one server's firmware reports an on-board index for the port and the other's doesn't, the first gets `eno1` and the second falls through to the path name. `udevadm info` on each card shows the `ID_NET_NAME_*` properties.

   </details>

5. Why is `/sys/devices` the place to read a device's position, when `/sys/class/net` lists network cards more conveniently?

   <details class="deeper"><summary>Answer</summary>

   `/sys/class` and `/sys/bus` hold only links into `/sys/devices`, grouped by kind. The nesting, such as which controller and bus a device hangs off, exists only under `/sys/devices`. Following the link from `/sys/class/net/<name>` gets you there.

   </details>

## Where you'll see this

- `systemd-primer`: units and `sysinit.target`, where udev starts early in the boot.
- `systemd-reading-boot`: the initramfs that carries early drivers and their `modprobe.d` copy, and the kernel command line where `module_blacklist=` and `net.ifnames=0` go.
- `systemd-processes-proc-sysctl`: `/proc` and `sysctl`, the kernel's other pseudo-file system, for processes and kernel settings.
- `systemd-units-targets`: `systemd-udevd.service` running under `basic.target` on a lab host.
- `storage-disks-partitions`: `lsblk` reading `/sys/block`, and what changes when a lab has no udev to make device nodes.
- `storage-lvm-volumes`: logical volumes without udev, and the `/dev` links udev would make on a real server.
- `hostnet-config-networkmanager`: configuring interfaces by their names, the names this lesson explained.

## Reference

- [lsmod(8)](https://man7.org/linux/man-pages/man8/lsmod.8.html): lsmod formats `/proc/modules` (Drivers)
- [kmod source, tools/lsmod.c](https://github.com/kmod-project/kmod/blob/master/tools/lsmod.c): the header line and the Module, Size and Used by columns (Drivers)
- [Linux source, kernel/module/procfs.c](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/kernel/module/procfs.c): the `/proc/modules` format, the Live, Loading and Unloading states, addresses hidden as for `/proc/kallsyms` (Drivers)
- [modinfo(8)](https://man7.org/linux/man-pages/man8/modinfo.8.html): fields, `-F`, `-p`, `-k` (Drivers)
- [insmod(8)](https://man7.org/linux/man-pages/man8/insmod.8.html) and [rmmod(8)](https://man7.org/linux/man-pages/man8/rmmod.8.html): trivial tools, use modprobe instead, dmesg has more detail (Loading by hand, What goes wrong)
- [modprobe(8)](https://man7.org/linux/man-pages/man8/modprobe.8.html): the module directory, `modules.dep.bin`, `-r` with unused dependencies, `-n`, `-v`, `--show-depends`, `-c`, dash and underscore equivalence, the kernel does symbol resolution (Loading by hand)
- [depmod(8)](https://man7.org/linux/man-pages/man8/depmod.8.html): `modules.dep`, `modules.dep.bin`, `modules.symbols` (Drivers, Loading by hand)
- [modprobe.d(5)](https://man7.org/linux/man-pages/man5/modprobe.d.5.html): folders and precedence, `.conf`, `blacklist` and its limit, `install`, `options`, `mask` (Loading by hand, Keeping a driver out)
- [Linux kernel documentation, kernel parameters](https://docs.kernel.org/admin-guide/kernel-parameters.html): module parameters on the command line and with modprobe, `/sys/module/<name>/parameters/`, built-in modules, `module_blacklist=` (Loading by hand, Keeping a driver out)
- [Linux kernel documentation, Building external modules](https://docs.kernel.org/kbuild/modules.html) and [Kbuild, modules.builtin](https://docs.kernel.org/kbuild/kbuild.html): `kernel/` and `updates/`, `modules.builtin`, module versioning (Drivers)
- [sys_module(5)](https://man7.org/linux/man-pages/man5/sys_module.5.html): one parameter file each, some writable (Loading by hand)
- [Arch Wiki, Kernel module](https://wiki.archlinux.org/title/Kernel_module): modules on demand, the `M` configuration, `options` on one line, blacklist and dependencies, `install /bin/false`, `modprobe.blacklist=` against `module_blacklist=`, initramfs regeneration, `/usr/lib/modprobe.d`, vermagic, modprobe failing after an upgrade (Drivers, Keeping a driver out, What goes wrong)
- [Debian Wiki, KernelModuleBlacklisting](https://wiki.debian.org/KernelModuleBlacklisting): `blacklist`, `depmod -ae`, `update-initramfs -u`, `/etc/initramfs-tools/modules` (Keeping a driver out)
- [Arch Wiki, Modalias](https://wiki.archlinux.org/title/Modalias): the modalias read field by field, `modules.alias` built by depmod, the `snd_intel8x0m` `modinfo` excerpt (Drivers, Automatic loading)
- [sysfs(5)](https://man7.org/linux/man-pages/man5/sysfs.5.html), [Linux kernel documentation, sysfs](https://docs.kernel.org/filesystems/sysfs.html) and [Rules on how to access information in sysfs](https://docs.kernel.org/admin-guide/sysfs-rules.html): what sysfs exports, the layout, one value per file, the stable ABI, `/sys/devices` as the only hierarchy, the `subsystem` and `driver` links (sysfs)
- [Linux kernel documentation, Driver binding](https://docs.kernel.org/driver-api/driver-model/binding.html) and [Driver model overview](https://docs.kernel.org/driver-api/driver-model/overview.html): ID matching, probe, class registration (Automatic loading)
- [Linux source, drivers/base/Kconfig, DEVTMPFS](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/drivers/base/Kconfig): the kernel maintains `/dev` nodes, udev adds permissions and symlinks (Automatic loading)
- [systemd, rules.d](https://github.com/systemd/systemd/tree/main/rules.d): `80-drivers.rules` (`kmod load` by `MODALIAS`), `80-net-setup-link.rules`, `60-persistent-storage.rules`, the shipped file names (Automatic loading, udev rules)
- [systemd, units/systemd-udev-trigger.service](https://github.com/systemd/systemd/blob/main/units/systemd-udev-trigger.service) and [systemd-udevd.service.in](https://github.com/systemd/systemd/blob/main/units/systemd-udevd.service.in): coldplug with `udevadm trigger --action=add`, `ConditionPathIsReadWrite=/sys` (Automatic loading, Listing the hardware)
- [udev(7)](https://man7.org/linux/man-pages/man7/udev.7.html): rule folders, order and shadowing, `/dev/null` masking, operators, match and assignment keys, `NAME` for interfaces only, short `RUN` programs (udev rules, Automatic loading)
- [udevadm(8)](https://man7.org/linux/man-pages/man8/udevadm.8.html): `info -a`, `trigger` and its default `change`, `monitor`, `control --reload`, `test` (udev rules)
- [systemd-udevd.service(8)](https://man7.org/linux/man-pages/man8/systemd-udevd.service.8.html): listens to kernel uevents, `net.ifnames=` (Automatic loading, Interface names)
- [Arch Wiki, udev](https://wiki.archlinux.org/title/Udev): the webcam attribute walk and `83-webcam.rules`, case-sensitive matching, `udevadm monitor` output, rules not re-run on existing devices, concurrent events and swapped disk names (sysfs, Automatic loading, udev rules)
- [systemd, Predictable Network Interface Names](https://systemd.io/PREDICTABLE_INTERFACE_NAMES/): why `eth0` isn't fixed, the naming schemes, `net.ifnames=0`, masking `99-default.link` (Interface names)
- [systemd.net-naming-scheme(7)](https://man7.org/linux/man-pages/man7/systemd.net-naming-scheme.7.html): prefixes, `o`, `s`, `p`, `x` names, the `ID_NET_NAME_*` properties, Example 3 (Interface names)
- [systemd.link(5)](https://man7.org/linux/man-pages/man5/systemd.link.5.html): folders, first match wins, `99-default.link`, `NamePolicy` values, the `10-dmz.link` example, the `eth0` warning (Interface names, What goes wrong)
- [lspci(8)](https://man7.org/linux/man-pages/man8/lspci.8.html), [lsusb(8)](https://man7.org/linux/man-pages/man8/lsusb.8.html), [lscpu(1)](https://man7.org/linux/man-pages/man1/lscpu.1.html), [lsblk(8)](https://man7.org/linux/man-pages/man8/lsblk.8.html), [dmesg(1)](https://man7.org/linux/man-pages/man1/dmesg.1.html): what each lists, where it reads, the cautions quoted (Listing the hardware)
- [Linux kernel documentation, Firmware search paths](https://docs.kernel.org/driver-api/firmware/fw_search_path.html) and [Direct filesystem lookup](https://docs.kernel.org/driver-api/firmware/direct-fs-lookup.html): the `/lib/firmware` paths, firmware in the initramfs for early drivers (What goes wrong)
- [Linux source, drivers/base/firmware_loader/main.c](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/drivers/base/firmware_loader/main.c): the "Direct firmware load" message (What goes wrong)
- Greg Kroah-Hartman, ["The Linux Kernel Driver Interface"](https://docs.kernel.org/process/stable-api-nonsense.html), Linux kernel documentation: why there is no stable binary or source interface for drivers (Drivers)
- [Linux kernel documentation, "Kernel module signing facility"](https://docs.kernel.org/admin-guide/module-signing.html): what signing checks, and why in the kernel (Drivers)
- Lucas De Marchi, ["ANNOUNCE: kmod 1"](http://politreco.com/2011/12/announce-kmod-1/), 15 December 2011: hundreds of modprobe calls at boot, the libkmod library (Introduction, Loading by hand)
- Patrick Mochel, ["The sysfs Filesystem"](https://www.kernel.org/pub/linux/kernel/people/mochel/doc/papers/ols-2005/mochel.pdf), 2005: the history of sysfs (section 1, Introduction, sysfs), one value per file and parsing bugs (section 7) (sysfs)
- Greg Kroah-Hartman, ["udev: A Userspace Implementation of devfs"](https://www.kernel.org/doc/ols/2003/ols2003-pages-249-257.pdf), Linux Symposium 2003: 18 thousand entries, the two printers, devfs and naming policy (sections 2 and 3) (udev rules)
- Jake Edge, ["The return of devfs"](https://lwn.net/Articles/331818/), LWN.net, 6 May 2009: devtmpfs, its authors, boot speed and rescue shells (Automatic loading)
- Kay Sievers, [Linux commit 2b2af54a, "Driver Core: devtmpfs"](https://github.com/torvalds/linux/commit/2b2af54a5bb6f7e80ccf78f20084b93c398c3a8b), 2009: nodes owned by root, policy left to user space (Automatic loading)
- [Linux kernel documentation, "Firmware API introduction"](https://docs.kernel.org/driver-api/firmware/introduction.html): firmware loaded onto device microcontrollers (What goes wrong)
