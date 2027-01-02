# eBPF: programs the kernel runs at its own hooks

## Introduction

**What it is, and the problem it solves.** Picture a big sorting office for parcels. The conveyor belts, the scanners and the chutes were built years ago, and changing them means stopping the building. But the office lets you clip a small, checked rule card onto a few marked points along the belt: "parcels for this street go down chute 4", "count every parcel from this sender". An inspector reads every card before it goes up, to make sure it can't jam the belt.

The Linux kernel is that sorting office. Its network code is large, shared by every program on the machine, and changing it means writing a kernel module or waiting years for a new release. **eBPF**, the extended Berkeley Packet Filter, is the rule card: a small program the kernel runs when a packet, or another event, passes a marked point, called a **hook**. The **verifier** is the inspector.

**Where it came from.** The first BPF, designed by Steven McCanne and Van Jacobson, had exactly the sorting office's problem ([McCanne and Jacobson, 1993](https://www.tcpdump.org/papers/bpf-usenix93.pdf)). Network monitors such as tcpdump run as ordinary processes, so every packet they look at must be copied out of the kernel, and copying packets the monitor will only throw away is wasted work. Their answer was a small filter program that the process hands to the kernel, which runs it on each packet where the driver left it and copies only what it accepts.

McCanne and Jacobson, both of Lawrence Berkeley Laboratory, described the BSD Packet Filter in a paper dated December 19, 1992, for the Winter 1993 Usenix conference in San Diego ([McCanne and Jacobson, 1993](https://www.tcpdump.org/papers/bpf-usenix93.pdf)).

One of their design rules is the one eBPF still lives by: the filter knows no protocols, a packet is just an array of bytes, so supporting a new protocol never means changing the kernel.

**Why a register machine, even then.** The filter is a program for a small virtual processor, and McCanne and Jacobson redesigned that processor for the hardware of their day. The Carnegie Mellon and Stanford packet filter (CSPF), completed in 1980, evaluated filters on a memory stack, a design the paper calls entirely appropriate for a 64 KB PDP-11 but a poor match for modern processors limited by memory traffic. BPF used an accumulator and an index register instead, and together with a simpler buffering model the paper measured it at 1.5 to 20 times faster than CSPF on the same hardware and traffic ([McCanne and Jacobson, 1993, §1](https://www.tcpdump.org/papers/bpf-usenix93.pdf)).

**From a packet filter to eBPF.** Linux adopted BPF for socket filters. LWN credits Jay Schulist with adding it in the 2.5 development kernel, Eric Dumazet with a just-in-time compiler for it in Linux 3.0, and Linux 3.4 with reusing it to filter system calls, the secure computing (seccomp) mode.

Alexei Starovoitov then reworked the machine itself: from Linux 3.15 the kernel ran an internal format with ten registers instead of two, which compilers could target more easily ([LWN: BPF, the universal in-kernel virtual machine, May 2014](https://lwn.net/Articles/599755/)). Linux 3.18, released on 7 December 2014, added the bpf() system call, which lets user space load such programs and attach them to events ([Kernel Newbies: Linux 3.18](https://kernelnewbies.org/Linux_3.18)). Brendan Gregg writes that Starovoitov created eBPF while at PLUMgrid, as a generic in-kernel virtual machine whose primary use case was software-defined networking ([Gregg, 2018](https://www.brendangregg.com/blog/2018-10-08/dtrace-for-linux-2018.html)).

**What the name means now.** eBPF does so much more than filter packets that ebpf.io calls it a standalone term that no longer stands for anything, and the Internet Engineering Task Force (IETF) standard for its instruction set, RFC 9669, published in October 2024, opens by saying the same ([RFC 9669, Abstract](https://www.rfc-editor.org/rfc/rfc9669.html)). The Linux source and most tools still say BPF, the two names are used for the same thing, and the original is called classic BPF (cBPF).

**Where it's used today.** A network engineer meets eBPF in three places: in a Kubernetes network plugin such as Cilium, in tools that trace one packet through the kernel, and in filters that drop traffic before the rest of the stack sees it. The best known of those plugins, Cilium, graduated at the Cloud Native Computing Foundation (CNCF) on 11 October 2023. The announcement said it powers some of the largest Kubernetes clusters in the world, with 46 public case studies, among them Bell Canada, Bloomberg and The New York Times, and well over 100 organizations in its users file ([CNCF announcement](https://www.cncf.io/announcements/2023/10/11/cloud-native-computing-foundation-announces-cilium-graduation/)).

**Where this lesson fits.** This is the first lesson of the module *Inside the kernel: eBPF for network engineers*, which comes after the Kubernetes Services lessons. This lesson takes the machine apart so that, in the labs, you can read what is loaded on a node, follow a packet through it and attach a prepared program yourself. You read and observe; you never compile anything. The labs that follow are `ebpf-observe-read`, `ebpf-observe-pwru`, `ebpf-observe-bpftrace` and `ebpf-observe-xdp`, then `ebpf-troubleshooting`; Where you'll see this, at the end, says what each one does.

## Before you start

- `hostnet-linux-stack` (required): the path of a packet through the Linux kernel, from the socket down to the network interface card (NIC) and back up: the `sk_buff`, the queuing discipline, the receive polling loop. This lesson pins eBPF's hooks onto that same path.
- `cni-primer` (required): what a Container Network Interface (CNI) plugin does when a pod starts. The last part of this lesson shows a CNI that builds its data plane from eBPF programs.
- `platform-kubernetes-services` (recommended): how kube-proxy turns a Service address into a pod address with iptables rules. eBPF does the same job another way.

## The problem: changing what the kernel does with a packet, without changing the kernel

The Introduction named the problem. There are three ways to make the kernel treat a packet differently, and they cost very different things.

```show
title: Three ways to change what the kernel does with a packet
text: Step through the three ways to make the kernel treat a packet differently, and what each costs.
simplifies: The three in outline; ebpf.io's introduction compares them in more depth.
scene:
  type: table
  from: "ebpf.io, What is eBPF? (the kernel, kernel modules and eBPF compared)"
tables:
  ways in:
    columns: [way, reaches the kernel, if it has a bug]
    rows:
      - [change the source, "new release, then reboot", "a kernel bug until fixed"]
      - [a kernel module, "at once, full kernel rights", "can crash the machine"]
      - [an eBPF program, "at once, after the verifier", "refused unless proved safe"]
simulate:
  - caption: Changing the kernel's own code means getting it accepted upstream and waiting for distributions to ship it; on a running fleet that takes years.
    mark: {ways in: {"new release, then reboot": warn}}
  - caption: A kernel module loads at once, but it runs with no checks at all. A mistake in it is a mistake in the kernel.
    mark: {ways in: {"can crash the machine": bad}}
  - caption: An eBPF program also loads at once, at a hook, and the verifier checks it first. Its power is limited to what the hook and the kernel's helpers allow.
    mark: {ways in: {"refused unless proved safe": ok}}
```

```quiz
question: "Why does a network plugin such as Cilium build its data plane from eBPF programs rather than from its own kernel module?"
choices:
  - text: "Programs load into the running kernel at once, and the verifier checks each one first, so a mistake can't crash the node the way a module's can"
    correct: true
    why: "A module runs with full kernel rights and no checks; an eBPF program is proved safe at load time and can only use what its hook and the helpers allow."
  - text: "Kernel modules can't see network packets"
    why: "Modules can do anything in the kernel, packets included; that power, unchecked, is the risk."
  - text: "eBPF programs run in user space, outside the kernel"
    why: "They run inside the kernel, at its hooks; user space only loads them and reads their maps."
```

## Concepts for this lesson

- **Program**: a short sequence of eBPF instructions, loaded into the kernel and run at a hook. It ends by returning a number, which at a network hook is a verdict: pass, drop, redirect.
- **Hook**: a fixed place in the kernel where programs may be attached. Network hooks are on the packet's path; tracing hooks are on kernel functions and tracepoints.
- **Verifier**: the part of the kernel that checks every program before it may run, and refuses it if it can't prove the program is safe.
- **Just-in-time (JIT) compiler**: turns the checked eBPF instructions into the processor's own machine code, so the processor runs the program directly instead of interpreting it.
- **Map**: a table that lives in the kernel. Programs and ordinary user-space programs both read and write it.
- **Helper**: a function the kernel offers to programs, such as "look up a key in a map". A program can call only helpers, never arbitrary kernel code.
- **BPF Type Format (BTF)**: a compact description of data types, such as which fields a kernel structure has and where.
- **Compile Once – Run Everywhere (CO-RE)**: using BTF so one compiled program loads on many kernel versions.
- **bpffs**: a small file system, mounted at `/sys/fs/bpf` in the labs, where a program or map can be **pinned** under a file name so it outlives the process that made it.

## A program's life: load, verify, compile, attach

**The plain idea.** Before a rule card goes on the belt, it travels: written, handed in at the front desk, checked by the inspector, printed in the office's own format, then clipped onto one marked point. A program's life has the same stations.

**The stations.**

1. **Written and compiled elsewhere.** A program is written in a restricted form of C (or another language) and compiled by a compiler such as Clang into eBPF instructions, stored in an Executable and Linkable Format (ELF) object file, the `.o` you will see in the labs. The labs' eXpress Data Path (XDP) object, a program for the earliest receive hook, was compiled when the image was built; no lab runs a compiler.
2. **Loaded.** A loader, a user-space program such as `ip`, `tc`, `bpftool` or a library called libbpf, reads the object and hands the instructions to the kernel with the `bpf()` system call.
3. **Verified.** The kernel's verifier checks the program (next section). If the check fails, the load fails, and nothing runs.
4. **Compiled again, to machine code.** The JIT compiler translates the generic eBPF instructions into the machine's own instruction set. Cilium's reference guide notes that JIT compilers "speed up execution of the BPF program significantly" compared with interpreting the instructions one by one.
5. **Attached.** The loader attaches the program to a hook: a network interface's receive path, a control group (cgroup, a kernel grouping of processes), a kernel function. From then on, every event at that hook runs it.

**The machine it runs on.** An eBPF program runs on a small virtual processor with eleven 64-bit registers, `r0` to `r10`, and a 512-byte stack. The kernel's application binary interface fixes their roles: `r1` to `r5` carry a function call's arguments, `r0` carries its return value and the program's exit value, `r6` to `r9` survive calls, and `r10` is a read-only pointer to the stack. When a network program starts, `r1` points to its **context**: the packet, as that hook sees it.

**Why this machine.** Classic BPF's two 32-bit registers had been left behind, LWN observed, as processors moved to 64-bit registers and gained new instructions for multiprocessor systems, such as atomic exchange-and-add ([LWN: A thorough introduction to eBPF, 2017](https://lwn.net/Articles/740157/)). The kernel's documentation says eBPF was designed to be compiled with a one-to-one mapping onto real processors, and that explains the odd-looking numbers above ([Linux kernel: Classic BPF vs eBPF](https://docs.kernel.org/bpf/classic_vs_extended.html)).

The documentation says that, since 64-bit processors pass arguments to functions in registers, eBPF limits a call to five arguments and uses one register for the return value; natively, x86-64 passes six. Every eBPF register then maps one to one onto a hardware register on x86-64 and 64-bit Arm. A call to a kernel helper then compiles to one real call instruction, with no shuffling of values.

**What that buys, and costs.** Registers are 64 bits wide because kernel pointers are; the same document says 32-bit registers would have needed register pairs for every call, which it calls complex, bug prone and slow, and it adds a second reason, atomic 64-bit counters.

LWN reports that the original eBPF patch measured it at up to four times faster than classic BPF on x86-64 for some network filter benchmarks, and most were 1.5 times faster. The cost lands on 32-bit processors, which run 64-bit eBPF programs in the interpreter and whose compilers may translate only the programs that use 32-bit registers alone.

```mermaid
flowchart LR
  SRC["C source<br/>(written elsewhere)"] -->|"Clang"| OBJ["ELF object .o<br/>(eBPF instructions, maps, BTF)"]
  OBJ -->|"loader: ip, tc, bpftool, libbpf"| SYS["bpf() system call"]
  SYS --> VER["verifier"]
  VER -->|"proved safe"| JIT["JIT: machine code"]
  VER -->|"not proved"| REJ["load refused,<br/>verifier log"]
  JIT --> HOOK["attached to a hook"]
  HOOK -->|"every event"| RUN["program runs,<br/>returns a verdict"]
```

```show
title: From an object file to a running program
text: Step through what happens when a loader such as ip link loads a prebuilt XDP object onto an interface.
simplifies: One program and no maps; the verifier's work and the JIT are each shown as one step, and the attach is shown for a network hook only.
scene:
  type: ladder
  from: "the libbpf overview and Cilium's BPF reference guide (docs.kernel.org, docs.cilium.io)"
  parties: [{loader: "loader (ip link)"}, {sys: "bpf() syscall"}, {ver: verifier}, {jit: JIT}, {hook: "hook (XDP, eth1)"}]
simulate:
  - caption: The loader reads the ELF object, finds the program's section and its instructions, and passes them to the kernel with the bpf() system call.
    send: [{from: loader, to: sys, label: "load: program type XDP"}]
  - caption: Before the kernel keeps anything, it hands the instructions to the verifier, which walks every path through the program.
    send: [{from: sys, to: ver, label: "check every path"}]
  - caption: The verifier proved the program safe. The JIT now turns the generic eBPF instructions into this machine's own machine code.
    send: [{from: ver, to: jit, label: "accepted"}]
    mark: {ver: {text: "safe", tone: ok}}
  - caption: The kernel answers the loader with a file descriptor, a handle on the loaded program. Nothing runs yet; the program is loaded but not attached.
    send: [{from: jit, to: loader, label: "file descriptor"}]
    mark: {jit: "machine code"}
  - caption: The loader attaches the program to the hook. From now on every frame received on eth1 runs it, and its return value decides the frame's fate.
    send: [{from: loader, to: hook, label: "attach to eth1"}]
    mark: {hook: {text: "runs per frame", tone: info}}
```

```quiz
question: "A load succeeds and the loader gets a file descriptor back, but no traffic on eth1 is affected. Which station of the program's life hasn't happened yet?"
choices:
  - text: "The attach: a loaded program runs only once it is attached to a hook"
    correct: true
    why: "Loading puts the verified, compiled program in the kernel; only attaching it to a hook makes events run it."
  - text: "The verifier: it runs after the first packet"
    why: "The verifier runs inside the load; a program with a file descriptor has already passed it."
  - text: "The JIT: the program is interpreted until it is pinned"
    why: "The JIT compiles at load time, after the verifier; pinning only gives the program a file name."
```

## The verifier: proof before the first run

**The plain idea.** The inspector at the sorting office doesn't trust the card's author. It reads the card as if every parcel could arrive: a parcel with no address, a parcel too short to have one. Only if no parcel at all could make the card jam the belt does it go up.

**What it checks.** ebpf.io lists what the verifier must establish: that the process loading the program holds the required privileges, that the program "always runs to completion" (loops are allowed only when the verifier can confirm they end), that it uses no uninitialized variable and never reads or writes memory out of bounds, that it fits the size limits, and that it has a finite complexity.

**Two limits.** They are easy to mix up. The first is the program's size: in Linux 6.8 a load may hold at most 4,096 instructions (`BPF_MAXINSNS`) without the `CAP_BPF` capability, and 1 million with it.

The second is the verifier's work: across all the paths it explores, it stops after processing 1 million instructions (`BPF_COMPLEXITY_LIMIT_INSNS`) and refuses the program as too large. Cilium's reference guide tells the story as the 4,096 limit being lifted to 1 million after Linux 5.1; for unprivileged loads the size limit still stands. The last line of a verifier log reports the second number: `processed 91 insns (limit 1000000)` in `ebpf-observe-xdp`.

**How it checks.** The kernel's verifier documentation describes two steps. The first looks at the program's control flow and rejects instructions that can never be reached.

The second "starts from the first insn and descends all possible paths", simulating each instruction while tracking what each register holds: nothing yet, a plain number, or a pointer of a known kind, such as a pointer to the packet, to the stack, or to a map value. A pointer to the packet can be read only after the program has compared it with the packet's end, so a short packet can never make it read past the data.

**What a refusal looks like.** A map lookup returns either a pointer to the value or nothing (a null pointer), so the verifier types its result as "map value or null". A program that reads through it without first testing for null is refused with the documented message `R0 invalid mem access 'map_value_or_null'`. The fix is one `if`: test the pointer, and the verifier knows that on the branch after the test it is a real map value.

Note what this is not: ebpf.io says the verifier "is not a security tool inspecting what the programs are doing". It proves the program can't crash or hang the kernel; it doesn't judge whether dropping a packet is wise.

**Why a proof, and not trust.** An eBPF program comes from user space, yet it runs in the kernel's own address space. The XDP paper by Toke Høiland-Jørgensen and colleagues spells out the consequence: such code could read or corrupt any kernel memory, so the kernel funnels every load through one entry point, the bpf() system call, and analyzes the program there before it ever runs ([Høiland-Jørgensen et al., 2018, §3.4](https://github.com/tohojo/xdp-paper/blob/master/xdp-the-express-data-path.pdf)).

Running to completion matters for the same reason: LWN notes that a program that doesn't finish in bounded time could be used for a denial-of-service attack on the machine ([LWN: Bounded loops in BPF for the 5.3 kernel, 2019](https://lwn.net/Articles/794934/)).

**Why the program checks its own bounds.** The verifier can't know a packet's length or whether a map holds a key, because those change at every run. So, the same paper explains, it doesn't try to: it demands that the program test the packet's end before reading and test a lookup's result for null before using it. That leaves the author in charge of what happens on the error path, drop or pass, and it is why the fix for the refusal above is a test the author writes, not a setting.

**What the proof costs.** The verifier is conservative by design: the paper says it rejects any program it can't prove safe, so some safe programs are refused too, and it calls reducing those false refusals an ongoing effort ([Høiland-Jørgensen et al., 2018, §6.1](https://github.com/tohojo/xdp-paper/blob/master/xdp-the-express-data-path.pdf)). In practice that means a working idea sometimes has to be rewritten into a shape the verifier can follow, and a refusal's log is the first thing to read.

<details class="deeper"><summary>Going deeper: how the verifier's limits grew</summary>

- Early eBPF had no loops at all. The 2018 XDP paper describes the verifier checking that the control flow is acyclic, and LWN reports that developers worked around it by unrolling loops by hand or with a compiler directive ([LWN, 2019](https://lwn.net/Articles/794934/)).
- Work on the verifier's speed raised the limit on what a program may execute from 4,096 instructions to one million in Linux 5.2 (the commit raised both the verifier's complexity limit and the maximum program size for privileged programs), and Alexei Starovoitov's patch set for Linux 5.3 then allowed loops the verifier can show end, by simulating their iterations rather than analyzing the loop itself ([LWN, 2019](https://lwn.net/Articles/794934/)).
- The verifier also prunes: when it reaches a state equivalent to one it has already proved safe, it stops exploring that path, which keeps the work down for a program with many branches ([LWN: A thorough introduction to eBPF, 2017](https://lwn.net/Articles/740157/)).

</details>

```show
title: A program refused, then accepted
text: Step through the verifier checking a program that looks up a key in a map and reads the value it got back.
simplifies: The program is described in words, not instructions, and only the one path that matters is shown. The error text is the kernel documentation's.
scene:
  type: ladder
  from: "the kernel's eBPF verifier documentation (docs.kernel.org/bpf/verifier.html)"
  parties: [{loader: loader}, {ver: verifier}]
simulate:
  - caption: The loader hands in a program that calls the map lookup helper and then reads a field of the value it returned.
    send: [{from: loader, to: ver, label: "lookup, then read the value"}]
  - caption: The verifier follows the call. After it, register r0 holds the helper's result, which the verifier types as a map value or null, because the key may be missing.
    mark: {ver: {text: "r0: value or null", tone: warn}}
  - caption: The next instruction reads memory through r0 with no test. On the path where the key is missing, that is a read through a null pointer, so the verifier refuses the whole program.
    send: [{from: ver, to: loader, label: "R0 invalid mem access"}]
    mark: {ver: {text: "refused", tone: bad}}
  - caption: The author adds one test, if the pointer is null then return. The loader hands in the new program.
    send: [{from: loader, to: ver, label: "lookup, test for null, read"}]
    mark: {ver: null}
  - caption: On the branch after the test, the verifier knows r0 is a real map value, so the read is in bounds on every path. The program is accepted and goes on to the JIT.
    send: [{from: ver, to: loader, label: "accepted"}]
    mark: {ver: {text: "every path safe", tone: ok}}
```

```quiz
question: "A colleague says the verifier stops harmful eBPF programs, so any program it accepts is fine to run on a production router. What is wrong with that?"
choices:
  - text: "The verifier proves the program can't crash or hang the kernel, not that what it does is right; a program that drops every packet passes it"
    correct: true
    why: "The verifier checks safety: termination, bounds, initialized registers, typed pointers. ebpf.io says it is not a tool that inspects what programs are doing."
  - text: "The verifier only checks programs written in C, not prebuilt objects"
    why: "The verifier sees eBPF instructions, whatever produced them; a prebuilt object goes through the same check at load time."
  - text: "The verifier runs only once, when the kernel boots"
    why: "It runs at every load, inside the bpf() system call, before the program is kept."
```

```quiz
question: "A verifier log ends with \"processed 91 insns (limit 1000000)\". What does the 91 count?"
choices:
  - text: "The instructions the verifier simulated across all the paths it explored, which it caps at 1 million"
    correct: true
    why: "BPF_COMPLEXITY_LIMIT_INSNS caps the verifier's work; a program with many branches can process far more instructions than it holds."
  - text: "The program's size, which may never exceed 1 million instructions"
    why: "The size limit is checked separately when the program is loaded: 4,096 without CAP_BPF, 1 million with it."
  - text: "The packets the program processed during the check"
    why: "The verifier never runs the program on packets; it simulates every path before the first one."
```

## Maps and helpers: state, and the kernel's own functions

**The plain idea.** A rule card is tiny and forgets everything between parcels. So the office gives each card a ledger on the wall: the card can write "one more parcel from this sender" and read "chute for this street", and the office staff can read and change the same ledger from their desks. In eBPF the ledger is a **map**, and the desk is user space.

**Maps.** A map is a key and value store in the kernel. Programs reach it through helpers; user-space programs reach it through the `bpf()` system call, with a file descriptor.

ebpf.io lists the common types: hash tables, arrays, least recently used (LRU) tables that evict old entries when full, ring buffers, stack traces, and longest prefix match (LPM) tables, the kind a route lookup needs. Most come in a shared form and a per-CPU form, where each processor has its own copy and no locking is needed.

Every map is made with a fixed maximum number of entries, which matters when one fills up. Cilium's reference guide adds that one program can use up to 64 maps directly, and that programs of different types may share a map.

**Why state lives outside the program.** Each run of a program starts from the same empty state, with no memory of the run before. The XDP paper names three jobs maps do instead ([Høiland-Jørgensen et al., 2018, §3.3](https://github.com/tohojo/xdp-paper/blob/master/xdp-the-express-data-path.pdf)):

- a store that persists between runs of one program;
- a coordination point where a program in one part of the kernel changes how another behaves (the paper's own example: one program watches processor load and tells an XDP program to start dropping when it climbs);
- the channel between user space and the kernel, like the link between a router's control plane and its data plane.

The price is the fixed size: a full hash map refuses new keys and a full LRU map evicts old ones, so a data plane that keeps one entry per connection or per Service must be sized for its worst day.

**Helpers.** A program can't call arbitrary kernel functions. Instead it calls helpers, "a well-known and stable API offered by the kernel", in ebpf.io's words: look up, update or delete a map entry, read the time, get a random number, change bytes in a packet, redirect a packet to another interface.

Which helpers a program may call depends on its program type: a tracing program can't redirect a packet. Newer kernels also let programs call selected kernel functions marked for it, called kfuncs, which the kernel's documentation says "do not have a stable interface and can change from one kernel release to another".

**Why only helpers.** A fixed menu of functions is something the verifier can check calls against: the kernel's verifier documentation says it checks that the registers match each helper's argument constraints, and that socket filters may call one set of functions while tracing programs may call a completely different set ([Linux kernel: eBPF verifier](https://docs.kernel.org/bpf/verifier.html)). LWN adds that the program type decides which helpers the verifier allows and which kernel data the program may reach ([LWN: A thorough introduction to eBPF, 2017](https://lwn.net/Articles/740157/)).

The register convention above keeps the menu cheap, since a helper call compiles to one native call. The trade-off is reach: a program can do only what some helper offers, and a job no helper or kfunc covers can't be done from a program at all.

**Calling other programs.** A program may call functions of its own, and it may make a **tail call**: jump into another program and never come back, like `execve()` replacing a process. The jump goes through a special map, a program array, and the chain is limited to 33 calls. Large data planes, such as Cilium's, are split into many programs joined by tail calls.

```show
title: A Service lookup through a map
text: Step through a user-space agent writing a Service into a map and a program at the connect() hook reading it.
simplifies: One Service, one backend, IPv4 only; the real Cilium maps split the Service and its backends across two maps, which the caption names. No addresses are shown because none come from a run yet.
scene:
  type: ladder
  from: "Cilium v1.20.6 sources: bpf/lib/lb.h (maps) and bpf/bpf_sock.c (cil_sock4_connect)"
  parties: [{agent: "cilium-agent"}, {map: "LB maps (hash)"}, {prog: "cil_sock4_connect"}, {app: "app in a pod"}]
simulate:
  - caption: The agent, an ordinary user-space program, learns of a Service from the Kubernetes API and writes it into the maps with the bpf() system call. In Cilium 1.20 the Service goes into cilium_lb4_services_v2 and its pods into cilium_lb4_backends_v3, both hash maps.
    send: [{from: agent, to: map, label: "update: Service → backends"}]
    mark: {map: "1 Service, 1 backend"}
  - caption: An application in a pod calls connect() to the Service's address. Before any packet exists, the program attached at the cgroup connect4 hook runs.
    send: [{from: app, to: prog, label: "connect(Service address)"}]
  - caption: The program calls the map lookup helper with the Service's address and port as the key.
    send: [{from: prog, to: map, label: "lookup(address, port)"}]
  - caption: The map returns the entry. Had the key been missing, the helper would return null, and the verifier made sure the program tests for that.
    send: [{from: map, to: prog, label: "value: backend pod"}]
  - caption: The program rewrites the socket's destination to the backend pod's address and returns. The socket now talks straight to the pod, so no packet ever carries the Service's address.
    send: [{from: prog, to: app, label: "connect proceeds to the pod"}]
    mark: {prog: {text: "destination rewritten", tone: ok}}
```

```quiz
question: "You must count packets per source address at a node's interface and read the counts from a script. Where do the counts live?"
choices:
  - text: "In a map, such as a hash map or a per-CPU hash, which stays in the kernel between runs and which the script reads with the bpf() system call"
    correct: true
    why: "A program keeps nothing from one run to the next; a map persists, and user space reads it through bpf(), for example with bpftool map dump."
  - text: "In the program's 512-byte stack"
    why: "The stack exists only while one run of the program lasts."
  - text: "In the kernel log, through a helper"
    why: "A log is for messages, not for counters a script can read back and add up."
```

```quiz
question: "A program's hash map was created with max_entries 16 and holds 16 keys. A tool adds a 17th. What happens?"
choices:
  - text: "The kernel refuses the update with an error and the map stays as it was; the program's lookups for the new key find nothing"
    correct: true
    why: "Every map has a fixed maximum; bpf(2) lists E2BIG for an update to a full map. Only an LRU map would evict an old entry instead."
  - text: "The kernel grows the map to 32 entries"
    why: "max_entries is fixed when the map is created."
  - text: "The oldest key is replaced"
    why: "That is what an LRU hash does; a plain hash map refuses the new key."
```

## BTF and CO-RE: one object for many kernels

**The plain idea.** A rule card says "read the street name on the label". But each sorting office prints its labels a little differently: the street is on line 3 here, line 4 there. Instead of a card per office, you write "the street line", and each office's front desk fills in the line number from its own label layout before the card goes up.

**The problem.** Tracing and many networking programs read fields of kernel structures, such as the length of an `sk_buff`. Where that field sits inside the structure can move between kernel versions and builds. A program compiled with one kernel's offsets reads the wrong bytes on another.

**BTF.** The kernel's BTF documentation describes it as a metadata format that encodes the types a program or map uses, and later also functions and source lines. It is what lets `bpftool map dump` print a map's keys and values field by field instead of raw bytes. A kernel built with BTF describes all its own types: libbpf's documentation says the kernel exposes this "self-describing authoritative BTF information" through sysfs, at `/sys/kernel/btf/vmlinux`. The PYITE virtual machine's kernel has it.

**CO-RE.** The compiler records, next to each field access, which field of which type was meant: a **relocation**. At load time libbpf matches those records against the running kernel's BTF and fixes the offsets. libbpf's overview puts it this way: CO-RE "brings together BTF type information, libbpf, and the compiler" so that one binary works across kernel versions, with no compiling on the target machine.

That is why the labs can ship prebuilt objects and tools: the `pwru` and `bpftrace` tools in the labs read the kernel's BTF the same way.

**What came before, and why it changed.** Andrii Nakryiko describes how portable tracing programs were built before CO-RE: with the BPF Compiler Collection, which ships the program as C source, then compiles it on each target machine at startup with an embedded Clang compiler against that machine's kernel headers ([Nakryiko, BPF CO-RE](https://nakryiko.com/posts/bpf-portability-and-co-re/)).

He lists the drawbacks:

- large binaries that carry a compiler;
- a compile heavy enough to upset a busy production host;
- a bet that the right kernel headers are installed;
- even trivial errors that only show at run time.

CO-RE moves the compiling back to the build machine and leaves only the offset fix-up for load time.

**Why a new type format.** That fix-up needs every kernel to describe its own types, all the time. Nakryiko writes that BTF was created as a compact alternative to the more generic and verbose standard debugging information, and that its deduplication shrinks the kernel's type data enough, up to 100 times, to make it practical to build every kernel with BTF embedded. The consequence for you: a tool that relies on CO-RE needs a kernel built with BTF, and pwru's requirements list exactly that kernel option ([pwru README](https://github.com/cilium/pwru)).

<details class="deeper"><summary>Going deeper: where the CO-RE account comes from</summary>

Andrii Nakryiko's account of CO-RE is dated February 19, 2020, and was first published on Facebook's BPF blog ([Nakryiko, BPF CO-RE](https://nakryiko.com/posts/bpf-portability-and-co-re/)).

</details>

```show
title: One object, fixed up for the kernel it lands on
text: Step through a program that reads a field of a kernel structure, built on one machine and loaded on another.
simplifies: One field and one relocation; libbpf's other load work (maps, sections) is left out.
scene:
  type: ladder
  from: "libbpf overview and the kernel BTF documentation (docs.kernel.org/bpf)"
  parties: [{cc: "Clang (build time)"}, {lib: "libbpf (load time)"}, {k: "running kernel"}]
simulate:
  - caption: At build time, Clang compiles the program and writes a relocation record for the field access, naming the structure and the field rather than trusting one offset.
    mark: {cc: "needs sk_buff.len"}
  - caption: The object travels to another machine, here the lab node. Its kernel version differs from the build machine's.
    send: [{from: cc, to: lib, label: "ELF object with BTF"}]
  - caption: libbpf reads the running kernel's own type description from /sys/kernel/btf/vmlinux.
    send: [{from: k, to: lib, label: "BTF from /sys/kernel/btf"}]
  - caption: libbpf finds where that field sits in this kernel, patches the instruction's offset, and only then loads the program, which the verifier checks as usual.
    send: [{from: lib, to: k, label: "load, offsets fixed"}]
    mark: {lib: {text: "relocations applied", tone: ok}}
```

```quiz
question: "A tool built on a machine with kernel 6.1 loads on the lab's kernel 6.8 and reads sk_buff fields correctly, though the structure's layout differs. What made that work?"
choices:
  - text: "CO-RE: relocation records in the object, fixed by libbpf at load time from the running kernel's BTF in /sys/kernel/btf/vmlinux"
    correct: true
    why: "The compiler records which field each access means; libbpf matches the records against the kernel's own BTF and patches the offsets."
  - text: "The JIT recompiles the C source for each kernel"
    why: "The JIT translates eBPF instructions to machine code; it never sees the C source."
  - text: "Every kernel keeps sk_buff's fields at the same offsets"
    why: "They move between versions and builds; that is the problem CO-RE solves."
```

## What keeps a program alive: file descriptors, attachments, links and pins

**The plain idea.** A rule card stays on the belt as long as somebody still needs it: the person holding it, the clip on the belt, or a copy filed in the office's cabinet. Take away the last of those, and the card goes in the bin.

**The holders.** When a loader loads a program or makes a map, the kernel gives it a file descriptor, and Cilium's reference guide notes that file descriptors "are limited to a processes' lifetime". Other things can hold an object: an **attachment** made the older way (a program attached to an interface's XDP hook with `ip link`, or to the traffic control (tc) hook with `tc filter`, stays there after the command exits), a **BPF link**, and a **pin**, a file name for the object in bpffs, made with the `BPF_OBJ_PIN` command and opened again later with `BPF_OBJ_GET`. While any holder remains, the program or map stays in the kernel.

**Links are held too.** Newer hooks attach through a **BPF link**, a kernel object of its own that ties one program to one hook. A link is itself held by file descriptors and pins, like a program.

When its last holder goes, the kernel releases the link, and releasing it detaches the program from the hook (`bpf_link_free` calls the link's release function; for tcx, the newer way to attach tc programs that the section on network hooks explains, `tcx_link_release` takes the program off the interface). So a loader that attaches through a link and exits without pinning the link takes its program off the hook as it goes. `bpftool net show` prints a `link_id` beside a program attached through a link, and `bpftool link show` lists the links; `ebpf-observe-read` reads Cilium's.

**Why a network engineer cares.** Pins let a data plane's state outlive the process that made it: Cilium's map definitions ask libbpf to pin each map by name (`LIBBPF_PIN_BY_NAME`), so the maps stay in bpffs while the agent process restarts.

The other side of that coin is the leftover: uninstall a tool that pinned a program or attached one to an interface, and if its cleanup didn't run, the program is still there, still dropping or redirecting packets, with no process anywhere to show for it. `bpftool prog`, `bpftool net` and a look in `/sys/fs/bpf` find it.

**Why pins came first.** When Linux 3.18 introduced the bpf() system call, Kernel Newbies described its programs as loaded by a user process and unloaded automatically when that process exits ([Kernel Newbies: Linux 3.18](https://kernelnewbies.org/Linux_3.18)). That doesn't fit tc, whose programs must keep classifying packets after the tc command has exited. LWN's 2017 overview notes that pinning objects to files, so they aren't destroyed when the loading process ends, is what the tc classifier code uses so its programs persist without a process staying alive ([LWN: A thorough introduction to eBPF](https://lwn.net/Articles/740157/)).

**Why links came next.** The opposite problem followed: attachments that outlive everyone's intention. The patch that introduced the pinnable BPF link, in Linux 5.7, describes a link as owning the attachment of one program to one hook, detached by default when the process holding it exits unless it is pinned ([Linux commit 70ed506c3bbc](https://github.com/torvalds/linux/commit/70ed506c3bbcfa846d4636b23051ca79fa4781f7)). Kernel Newbies' summary of that release puts the gain plainly: no abandoned program left attached when a process suddenly exits or forgets to clean up ([Kernel Newbies: Linux 5.7](https://kernelnewbies.org/Linux_5.7)).

**Why tc got links last, as tcx.** The tcx patch, merged for Linux 6.6, gives two field reports as its motivation ([Linux commit e420bed02507](https://github.com/torvalds/linux/commit/e420bed025071a623d2720a92bc2245c84757ecb)):

- Meta wrote that a fleet-wide tool which crashes unnoticed leaves its program running, draining resources or dropping packets, and that it had outages from such permanent attachments.
- Cilium reported a user's staging cluster where another application attached a tc program at the same priority and handle, wiping Cilium's programs from under it.

The patch's ownership rules answer both: a link can't be replaced by another link or by an attachment made the older way, so a tool that knows nothing of links can't wipe Cilium's programs by accident. Adding links to classic tc itself had been tried; the patch calls that intrusive, and adds instead a lightweight entry point for tc programs on each direction, with no queuing discipline.

```show
title: A program outlives the process that loaded it
text: Step through the holders of one program, from its load to the moment the kernel frees it.
simplifies: One program, one pin and one attachment; maps follow the same rules.
scene:
  type: ladder
  from: "Cilium's BPF reference guide (object pinning) and ip-link(8)"
  parties: [{loader: loader}, {k: kernel}, {fs: "bpffs /sys/fs/bpf"}, {hook: "hook on eth1"}]
simulate:
  - caption: The loader loads the program and gets a file descriptor. That descriptor is the program's only holder.
    send: [{from: k, to: loader, label: "file descriptor"}]
    mark: {k: "holders: fd"}
  - caption: The loader attaches the program to eth1's hook. The attachment is a second holder.
    send: [{from: loader, to: hook, label: "attach"}]
    mark: {k: "holders: fd, attach"}
  - caption: The loader pins the program under a file name in bpffs. That is a third holder.
    send: [{from: loader, to: fs, label: "pin as a file"}]
    mark: {k: "holders: fd, attach, pin"}
  - caption: The loader exits and its file descriptor closes. The program keeps running on eth1; no process shows it, but bpftool prog and bpftool net do.
    mark: {loader: {text: "exited", tone: muted}, k: "holders: attach, pin"}
  - caption: Detaching it from eth1 and removing the pin's file takes the last two holders away, so the kernel frees the program.
    send: [{from: loader, to: hook, label: "detach"}, {from: loader, to: fs, label: "remove the pin"}]
    mark: {k: {text: "freed", tone: ok}}
```

<details class="deeper"><summary>Going deeper: attachments made through a link, and how an agent keeps them</summary>

- A link-based attachment is made with the `BPF_LINK_CREATE` command of `bpf()`. The kernel answers with a file descriptor for the link, not just a success code. In Linux 6.8's `link_create`, tcx (`BPF_TCX_INGRESS`, `BPF_TCX_EGRESS`), netkit, XDP, netfilter, cgroup hooks and tracing hooks can all be attached this way.
- tcx accepts both kinds. Attached with `BPF_PROG_ATTACH` (what `bpftool net attach tcx_ingress` uses), the attachment holds the program until someone detaches it. Attached through a link, it lasts as long as the link does.
- The link is the holder, so it is the link that must outlive the process. `bpftool link pin id <n> <file>` pins it; libbpf has `bpf_link__pin()`. An agent that pins its links can exit and start again without its programs leaving the hook, and it can replace the program behind a link with the `BPF_LINK_UPDATE` command instead of detaching and attaching again.
- `bpftool link detach id <n>` forces a link off its hook even while it is held. In bpftool's words, the link "will transition into a defunct state until last open file descriptor for that link is closed".
- Read it on a node with `bpftool link show` (the link id, its type, the program id, and for tcx the interface and direction) and `bpftool -f link show`, which adds the file names of pinned links.

- Andrii Nakryiko also wrote the patch that introduced the pinnable BPF link ([Linux commit 70ed506c3bbc](https://github.com/torvalds/linux/commit/70ed506c3bbcfa846d4636b23051ca79fa4781f7)). It shipped in Linux 5.7, released on 31 May 2020 ([Kernel Newbies: Linux 5.7](https://kernelnewbies.org/Linux_5.7)).

</details>

```quiz
question: "A tool attaches its tc program to eth1 through a tcx link, prints \"attached\" and exits. A moment later bpftool net show lists nothing on eth1. What happened?"
choices:
  - text: "The link's only holder was the tool's file descriptor; when it closed, the kernel released the link and detached the program"
    correct: true
    why: "A link lives while a file descriptor or a pin holds it, and releasing it detaches its program. Pinning the link would have kept it."
  - text: "tcx programs only run while bpftool is open"
    why: "tcx attachments made with BPF_PROG_ATTACH, or through a pinned link, stay with no process at all."
  - text: "The verifier removed the program after its first packet"
    why: "The verifier runs once, at load time; it never removes a loaded program."
```

```quiz
question: "After uninstalling a network tool, traffic to one port still disappears on a node, and no process of the tool runs. How can its program still be there?"
choices:
  - text: "Something other than a process holds it: an attachment to a hook, a pinned link or a pin in /sys/fs/bpf"
    correct: true
    why: "The kernel keeps a program while any holder remains; bpftool net, bpftool link, bpftool prog and /sys/fs/bpf find it."
  - text: "The JIT cached its machine code until the next reboot"
    why: "The JIT's code is freed with the program; nothing is cached once the last holder goes."
  - text: "The kernel keeps every program it has accepted"
    why: "A program with no holders is freed at once."
```

## The network hooks, on the Linux stack

**The plain idea.** The sorting office's marked points are at fixed places: one at the loading dock before a parcel is even unpacked, one just inside the door, one at each desk where a parcel's address is written. Where a card sits decides what it can see and how early it can act.

**XDP, at the driver.** eXpress Data Path (XDP) runs a program on each received frame at "the earliest point possible in the networking driver", in Cilium's words, before the kernel has allocated an `sk_buff` for it. The program reads and can change the raw frame and returns a verdict:

- `XDP_PASS`: hand it on to the normal stack;
- `XDP_DROP`: drop it in the driver;
- `XDP_TX`: send it back out the interface it came in on;
- `XDP_REDIRECT`: send it out another interface;
- `XDP_ABORTED`: drop it and raise a trace event, for errors.

XDP sees received traffic only. A driver without XDP support still runs it in **generic** mode, later in the stack, which `ip-link`'s manual calls the "slower, driver-independent" fallback.

**XDP on a veth.** "Before the `sk_buff`" holds for a physical NIC's driver. A veth is different: what arrives on it was sent by its peer, already as an `sk_buff`, so the veth driver's native XDP runs on a frame the sender's `sk_buff` already carries (`veth_xdp_rcv_skb` in `drivers/net/veth.c`), and an `XDP_DROP` there frees that `sk_buff`. `ebpf-observe-xdp` traces both modes on a veth.

**Why XDP was built.** Software that must handle very high packet rates had turned increasingly to special-purpose toolkits. Kernel-bypass toolkits such as the Data Plane Development Kit hand the network card straight to one application, which then re-implements routing and the rest of the stack itself, and, as the XDP paper puts it, the operating system's isolation and security mechanisms are bypassed with it, and its familiar tools stop working ([Høiland-Jørgensen et al., 2018, §1](https://github.com/tohojo/xdp-paper/blob/master/xdp-the-express-data-path.pdf)).

XDP is the opposite bet: a programmable fast path inside the kernel that runs before the expensive per-packet work, and hands what it doesn't handle to the normal stack. It was described at its release as not kernel bypass but an integrated fast path that works in concert with the stack ([Kernel Newbies: Linux 4.8](https://kernelnewbies.org/Linux_4.8)).

**What XDP buys, and gives up.** The same paper lists what staying in the kernel buys:

- any network adapter with a Linux driver can be supported (existing drivers need only add the hook);
- the kernel's routing table and TCP stack stay usable;
- programs can be replaced with no interruption to traffic;
- no processor core has to be set aside for packet work.

It also says plainly that XDP doesn't quite reach the Data Plane Development Kit's top speed on the same hardware, and that each driver must add the hook itself, which is why generic mode exists as a slower fallback.

**tc, ingress and egress.** The traffic control (tc) hook runs a program once the packet is an `sk_buff`, on the way in and on the way out, attached through the `clsact` queuing discipline or, on newer kernels, through **tcx**, which `bpftool net` lists separately. The program returns a tc verdict: `TC_ACT_OK` (carry on), `TC_ACT_SHOT` (drop) or `TC_ACT_REDIRECT` (send to another device's ingress or egress). Having both directions, and the `sk_buff`'s metadata, is why a CNI puts most of its work here.

**Cgroup socket hooks.** These run not on packets but on socket operations, for every process in a control group (cgroup), a kernel grouping of processes. The `connect4` and `connect6` hooks run when a program calls `connect()`, and `sendmsg` and `recvmsg` hooks for unconnected UDP. A program there can rewrite the destination address before any packet exists: that is how socket load balancing works.

**Socket operations (sockops).** A `sock_ops` program, also attached to a cgroup, runs on TCP events such as a connection reaching ESTABLISHED. Cilium's documentation describes using it to notice connections between two local sockets and then attach a program that passes messages straight from one socket to the other.

<details class="deeper"><summary>Going deeper: tracing hooks, where pwru and bpftrace attach</summary>

- Tracing programs attach to kernel functions (kprobes), to tracepoints the kernel declares, and to user-space functions (uprobes). They observe; they don't change a packet's fate.
- `pwru`, which you run in `ebpf-observe-pwru`, attaches tracing programs (kprobes) to the kernel functions that handle packets and prints the ones your packet passes through, filtered with a pcap expression. It needs a kernel of 5.3 or later with BTF.
- When the kernel frees a packet it couldn't deliver, the `skb:kfree_skb` tracepoint carries a **drop reason**, such as `SKB_DROP_REASON_NETFILTER_DROP` ("dropped by netfilter") or `SKB_DROP_REASON_TC_INGRESS`. The list is in the kernel source, `include/net/dropreason-core.h`.
- Drop reasons are young. The patch that added the reason field to that tracepoint, first released in Linux 5.17, did it so that drop-monitoring tools and eBPF programs could see why an abnormal packet was freed, not only that it was ([Linux commit c504e5c2f964](https://github.com/torvalds/linux/commit/c504e5c2f9648a1e5c2be01e8c3f59d394192bd3)). On an older kernel the tracepoint carries no reason at all.
- Menglong Dong's patch of January 2022 added them ([Linux commit c504e5c2f964](https://github.com/torvalds/linux/commit/c504e5c2f9648a1e5c2be01e8c3f59d394192bd3)).
- Alastair Robertson made bpftrace's first commit on 11 December 2016 ([bpftrace commit history](https://github.com/bpftrace/bpftrace/commit/aaf4acf2fd68d9439db6c31b3c4ff2ffc1bef8c3)). Brendan Gregg announced in October 2018 that its repository had been made public, as a high-level tracing front end built on eBPF ([Gregg, 2018](https://www.brendangregg.com/blog/2018-10-08/dtrace-for-linux-2018.html)). pwru's first commit, by Martynas Pumputis with Aditi Ghag, is dated 13 May 2021 ([pwru commit history](https://github.com/cilium/pwru/commit/bfc95e6e6355dc18064c984839144abc1d098cd3)).

</details>

<details class="deeper"><summary>Going deeper: who built XDP and tcx</summary>

Linux 4.8, released on 2 October 2016, added XDP ([Kernel Newbies: Linux 4.8](https://kernelnewbies.org/Linux_4.8)). The XDP paper was presented at CoNEXT in December 2018 by Høiland-Jørgensen, Jesper Dangaard Brouer, Daniel Borkmann, John Fastabend, Tom Herbert, David Ahern and David Miller ([Høiland-Jørgensen et al., 2018](https://github.com/tohojo/xdp-paper/blob/master/xdp-the-express-data-path.pdf)). Borkmann also wrote the tcx patch, merged for Linux 6.6 ([Linux commit e420bed02507](https://github.com/torvalds/linux/commit/e420bed025071a623d2720a92bc2245c84757ecb)).

</details>

```mermaid
flowchart BT
  NIC["NIC driver, eth0"] -->|"XDP: raw frame, receive only"| SKB["sk_buff allocated"]
  SKB -->|"tc ingress"| IP["IP, netfilter (nftables)"]
  IP --> SOCK["socket"]
  SOCK --> APP["application"]
  APP -->|"connect(), sendmsg(): cgroup socket hooks"| SOCK2["socket"]
  SOCK2 -->|"TCP events: sockops"| IP2["IP, netfilter"]
  IP2 -->|"tc egress"| NIC2["NIC driver, eth0"]
```

The receive and send paths are the ones you followed stage by stage in `hostnet-linux-stack`; the hooks above sit on them.

```show
title: Where each network hook sits
text: Step through one frame arriving and one connection leaving, and see which hook runs at each stage.
simplifies: One host, one interface; the qdisc, GRO and routing details from hostnet-linux-stack are folded into the IP stage, and tracing hooks are left out.
stage:
  nodes:
    nic: {at: [40, 140], kind: host, label: "eth0 driver"}
    xdp: {at: [220, 250], kind: host, label: "XDP"}
    tci: {at: [420, 250], kind: host, label: "tc ingress"}
    tce: {at: [420, 30], kind: host, label: "tc egress"}
    ip: {at: [600, 140], kind: host, label: "IP, netfilter"}
    sk: {at: [780, 140], kind: host, label: "socket, cgroup hooks"}
    app: {at: [960, 140], icon: server, label: "application"}
  links: [nic-xdp, xdp-tci, tci-ip, ip-sk, sk-app, ip-tce, tce-nic]
simulate:
  - caption: A frame arrives at eth0. The XDP program runs on it in the driver, before any sk_buff exists, and returns XDP_PASS.
    send: [{from: nic, to: xdp, label: "raw frame"}]
    ports: {xdp:nic: {text: "XDP_PASS", tone: ok}}
  - caption: The kernel builds an sk_buff. The tc ingress program sees it with its metadata and returns TC_ACT_OK.
    send: [{from: xdp, to: tci, label: "sk_buff"}]
    ports: {tci:xdp: {text: "TC_ACT_OK", tone: ok}}
  - caption: IP routing and netfilter, the nftables hooks you know, decide it is for this host, and the socket's receive queue takes it for the application.
    send: [{path: [tci, ip, sk, app], label: "to the socket"}]
  - caption: A second frame from an unwanted source arrives. The same XDP program returns XDP_DROP. The frame never becomes an sk_buff, and nothing above the driver sees it.
    send: [{from: nic, to: xdp, label: "unwanted frame", drop: "XDP_DROP"}]
    ports: {xdp:nic: {text: "XDP_DROP", tone: bad}}
  - caption: Now the application calls connect(). The cgroup connect4 hook runs on the system call, before any packet exists, and may rewrite the destination.
    send: [{from: app, to: sk, label: "connect()"}]
    ports: {sk:app: {text: "connect4 hook", tone: info}}
  - caption: The packets of that connection go down through IP and netfilter, and the tc egress program sees each one on its way out to the driver.
    send: [{path: [sk, ip, tce, nic], label: "outgoing packet"}]
    ports: {tce:ip: {text: "tc egress", tone: info}}
```

```quiz
question: "You want to drop a flood of packets from one source address as early as possible, before the kernel spends work on them. Which hook fits, and what does it give up?"
choices:
  - text: "XDP: it runs in the driver before an sk_buff exists, but it sees received traffic only"
    correct: true
    why: "XDP is the earliest software hook on receive; Cilium's guide notes tc programs can also run on egress, unlike XDP."
  - text: "tc egress: it runs last, so it can see everything"
    why: "tc egress sees packets this host sends, not the flood arriving at it."
  - text: "The cgroup connect4 hook: it runs before any packet exists"
    why: "That hook runs on connect() calls by local processes; it never sees packets arriving from the network."
```

```quiz
question: "Which hook fits each job: checking policy on traffic a pod sends and receives, and sending a pod's Service connection straight to a backend?"
choices:
  - text: "tc on the pod's host-side veth for policy, in both directions; the cgroup connect hooks for the Service"
    correct: true
    why: "tc runs on the sk_buff on ingress and egress; connect4 and connect6 rewrite a socket's destination before any packet exists."
  - text: "XDP for both"
    why: "XDP sees received frames only, and runs before the socket exists, so it can't rewrite a connect() call."
  - text: "sockops for policy, tc egress for the Service"
    why: "sockops runs on TCP socket events, not on each packet; a Service rewrite at tc would have to translate every packet."
```

## Reading what is attached: bpftool

**The plain idea.** Before you change anything on a router, you read its configuration. On a node full of eBPF programs, `bpftool` is that read: it asks the kernel what is loaded and what is attached where.

**The commands you use in the labs.**

| Command | What it lists |
|---|---|
| `bpftool prog show` | every loaded program: its id, type, name, tag, when it was loaded and the maps it uses |
| `bpftool net show` | programs attached to network devices: XDP, then tcx and netkit, then tc, then the flow dissector and netfilter |
| `bpftool cgroup tree` | programs attached to cgroups: the socket hooks and sockops |
| `bpftool map show`, `bpftool map dump id <id>` | the maps, and one map's entries, printed field by field when it has BTF |

`net show` takes `dev <name>` to show one interface, and every command takes `-j` (JSON) and `-p` (pretty-printed). For the cgroup hooks, the manual says to use `bpftool cgroup`, because `net show` lists only programs attached to network devices. Netkit, the flow dissector and netfilter are further attachment points the command knows; this module doesn't use them.

```show
title: bpftool net, read line by line
text: Step through the bpftool-net manual's own example output, one attachment at a time.
simplifies: The manual's example, trimmed to one XDP and three tc lines. Your node's output, with Cilium's programs, is in ebpf-observe-read.
scene: {type: terminal, host: "root@node", prompt: "#", from: "bpftool-net(8) EXAMPLES, bpftool v7.8.1 documentation"}
simulate:
  - caption: The output starts with XDP attachments. On eth0, interface index 2, a program with id 198 is attached in driver (native) mode.
    run:
      cmd: bpftool net
      out: |
        xdp:
        eth0(2) driver id 198

        tc:
        eth0(2) clsact/ingress fbflow_icmp id 130246 act []
        eth0(2) clsact/egress cls_fg_dscp id 108619 act []
        eth0(2) clsact/egress fbflow_egress id 130245
      hl: {"eth0(2) driver id 198": info}
  - caption: Next come tc attachments. fbflow_icmp, id 130246, is on the clsact qdisc's ingress hook, so it sees packets eth0 receives.
    run: {hl: {"eth0(2) clsact/ingress fbflow_icmp id 130246": ok}}
  - caption: Two programs are on the egress hook of the same interface. Both run on packets eth0 sends; the id is what you pass to bpftool prog show id to read one of them.
    run: {hl: {"clsact/egress cls_fg_dscp id 108619": warn, "clsact/egress fbflow_egress id 130245": warn}}
```

```quiz
question: "bpftool net show lists nothing that could translate Services on a Cilium node, yet Services work with no kube-proxy. Where do you look next?"
choices:
  - text: "bpftool cgroup tree: socket load balancing runs in cgroup programs, which net show doesn't list"
    correct: true
    why: "bpftool-net's manual says programs attached to cgroups are listed with bpftool cgroup, not net show."
  - text: "iptables -t nat -L"
    why: "With kube-proxy replacement there are no Service rules in iptables to find."
  - text: "bpftool map show, since Services are maps, not programs"
    why: "The maps hold the Services, but a program reads them; the question is where that program is attached."
```

## Why a CNI uses them: Cilium's data plane

**The plain idea.** kube-proxy and iptables are like a long list of rules that every parcel is checked against, line by line. An eBPF data plane is like giving each door of the building its own clerk with a ledger: the clerk at the pod's door already knows the policy and the destination, and hands the parcel straight on.

**Programs at each pod's door.** Cilium attaches programs to the host side of each pod's veth pair, at the tc hook, where it "can monitor and enforce policy on all traffic exiting or entering the container", per its documentation. In Cilium 1.20's source, `bpf_lxc.c` defines `cil_from_container` for what the pod sends (the host side's ingress) and `cil_to_container` for what it receives.

On this course's cluster only `cil_from_container` is attached to a pod's veth, at tcx ingress: a packet for a pod on the same node is redirected from there straight into that pod's `eth0`, as `ebpf-observe-read` and `ebpf-observe-pwru` show. Other programs sit on the node's own interfaces (`cil_from_netdev`, `cil_to_netdev`) and on the overlay device (`cil_from_overlay`). Cilium 1.20 attaches them through tcx where the kernel supports it (Helm value `bpf.enableTCX`, default `true`).

**Programs at the cgroup root.** For Services, Cilium's kube-proxy replacement attaches cgroup programs, such as `cil_sock4_connect` at `connect4`, so that a pod's `connect()` to a Service goes straight to a backend: in Cilium's documentation, "no additional lower layer NAT is required". Its maps hold the Services and their backends, among much else. XDP is optional: Cilium's documentation describes a prefilter that uses an XDP program with maps of address ranges to drop or allow traffic early.

**Why at the socket, and not on every packet.** Translating a Service at the tc hook means rewriting every packet of a connection, both ways. Cilium's documentation explains what the connect hook saves: the program picks a backend when the application calls connect() (or sendmsg() and recvmsg() for UDP), so the kernel socket is connected to the backend itself, and the lower layers have no address left to translate ([Cilium: kube-proxy replacement](https://docs.cilium.io/en/stable/network/kubernetes/kubeproxy-free/)).

The same page lists the cost: some workloads, such as KubeVirt and Kata Containers, defeat socket rewriting, so Cilium can bypass it in pods and fall back to translating at the veth's tc program.

**What it means for you.** On such a node, `iptables` and `nft` tell only part of the story. The rest is in `bpftool net`, `bpftool cgroup tree` and the maps. That is the reading you do in `ebpf-observe-read`.

<details class="deeper"><summary>Going deeper: where Cilium comes from</summary>

Cilium's first commit, by Thomas Graf, is dated 16 December 2015 ([Cilium's first commit](https://github.com/cilium/cilium/commit/7fa3c60eb7dbe7a5a4caea3aab0396f75a8b10c7)). Cilium's own list of talks includes one at ContainerCon North America in Toronto in August 2016, titled fast IPv6 container networking with BPF and XDP ([Cilium README, talks](https://github.com/cilium/cilium/blob/v1.0/README.rst)). Cloud Native Now's history names Thomas Graf, Daniel Borkmann, André Martins and Madhu Challa as working together on it from 2015 ([The Cilium Story So Far](https://cloudnativenow.com/features/the-cilium-story-so-far/)).

The CNCF's graduation announcement describes it as initially created by Isovalent ([CNCF announcement](https://www.cncf.io/announcements/2023/10/11/cloud-native-computing-foundation-announces-cilium-graduation/)). Borkmann also co-authored the XDP paper and wrote the tcx patch: the plugin and the kernel hooks it uses were built in part by the same people.

</details>

```show
title: A pod connects to a Service on a Cilium node
text: Step through a connection from a pod to a Service on one Cilium node, with the program that runs at each stage.
simplifies: One node, both pods local, policy allows the traffic; Cilium's tail calls and connection tracking are folded into one step per program; the path is the one `ebpf-observe-pwru` traces in its lab run. Program names are from the Cilium 1.20.6 sources.
stage:
  nodes:
    pa: {at: [40, 140], kind: host, label: "pod A eth0"}
    va: {at: [340, 140], kind: host, label: "host veth of A"}
    vb: {at: [700, 40], kind: host, label: "host veth of B"}
    pb: {at: [980, 140], kind: host, label: "pod B eth0"}
  links: [pa-va, va-pb, vb-pb]
simulate:
  - caption: An application in pod A calls connect() to a Service address. cil_sock4_connect, at the cgroup connect4 hook, looks the Service up in the LB maps and rewrites the destination to pod B, a backend.
    ports: {pa:va: {text: "connect4: → pod B", tone: info}}
  - caption: The first packet leaves pod A's eth0 already addressed to pod B. It arrives on the host side of A's veth, whose tc ingress runs cil_from_container.
    send: [{from: pa, to: va, label: "to pod B"}]
    ports: {va:pa: {text: "cil_from_container", tone: info}}
  - caption: cil_from_container checks policy for pod A's identity and finds pod B on this node. Instead of passing the packet to the node's routing, it redirects it (skb_do_redirect) straight into pod B's eth0, past B's host veth.
    send: [{from: va, to: pb, label: "redirect to pod B"}]
    ports: {va:pb: {text: "skb_do_redirect", tone: ok}}
  - caption: Pod B receives the packet. No packet on the way carried the Service's address, so no iptables rule rewrote anything.
    ports: {pb:va: {text: "delivered", tone: ok}}
```

```quiz
question: "On a Cilium node with kube-proxy replacement, a capture on a pod's veth shows a connection to a Service going straight to a pod address, and iptables has no rule for the Service. Where was the address changed?"
choices:
  - text: "In a cgroup program at connect(), which rewrote the destination before any packet existed"
    correct: true
    why: "Cilium's socket load balancing attaches cgroup programs to connect, sendmsg and recvmsg, so the socket talks to the backend and no lower-layer NAT is needed."
  - text: "In the tc program on the veth, which rewrote every packet"
    why: "A tc program can translate packets, but then a capture before it would still show the Service address; here none does."
  - text: "In CoreDNS, which returned the pod address instead of the Service address"
    why: "For a normal Service, DNS returns the ClusterIP; the change to a pod address happens in the kernel."
```

## Summary

- An eBPF program is written and compiled elsewhere, loaded with one system call, proved safe by the verifier, translated to machine code by the just-in-time compiler, and attached to a hook. Only the attach makes it run.
- The verifier proves that a program ends and never reads or writes out of bounds, on every path. It doesn't judge whether what the program does is wise.
- A program keeps nothing between runs. Its state lives in maps, which user space reads and writes too, and every map has a fixed maximum number of entries.
- A program calls only the helpers its type allows, and newer kernels add selected kernel functions.
- The kernel's own type description and the relocation records in an object let one compiled program load on many kernel versions.
- A program or map stays in the kernel while a file descriptor, an attachment, a link or a pin holds it, so it can outlive the tool that loaded it.
- XDP is the earliest receive hook, tc sees each packet in both directions, and the cgroup hooks act on socket calls before any packet exists.
- Cilium puts a program at each pod's door for policy and programs at the cgroup root for Services, so iptables tells only part of the story on its nodes.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Hook | A fixed place in the kernel where programs may be attached | Concepts for this lesson |
| Verifier | The part of the kernel that checks every program before it may run and refuses what it can't prove safe | The verifier: proof before the first run |
| Just-in-time compiler | Turns the checked instructions into the processor's own machine code | A program's life: load, verify, compile, attach |
| Map | A key and value store in the kernel, shared by programs and user space | Maps and helpers: state, and the kernel's own functions |
| Helper | A function with a stable interface that the kernel offers to programs | Maps and helpers: state, and the kernel's own functions |
| Tail call | A jump into another program that never comes back | Maps and helpers: state, and the kernel's own functions |
| BTF | The compact description of data types that a kernel, a program or a map carries | BTF and CO-RE: one object for many kernels |
| CO-RE | Fixing a program's field offsets at load time from the running kernel's BTF | BTF and CO-RE: one object for many kernels |
| Pin | A file name in bpffs that keeps a program, map or link in the kernel | What keeps a program alive: file descriptors, attachments, links and pins |
| BPF link | A kernel object that ties one program to one hook, and detaches it when the link's last holder goes | What keeps a program alive: file descriptors, attachments, links and pins |
| XDP | The hook in the network driver, on received frames only | The network hooks, on the Linux stack |
| tcx | The newer way to attach tc programs, with no queuing discipline | The network hooks, on the Linux stack |

## Check your understanding

```quiz
question: "A loader reports that the verifier refused its program. Has any of its code run in the kernel, and what do you read to find out why?"
choices:
  - text: "None has run: the verifier works inside the load, before the program is kept or attached. Its log names the instruction that failed and why"
    correct: true
    why: "A refused program is never kept, compiled or attached. The log ends with the failing instruction and a message such as R0 invalid mem access 'map_value_or_null'."
  - text: "It ran once on a test packet, which is how the verifier found the fault"
    why: "The verifier simulates every path; it never runs the program on real data."
  - text: "It runs in the interpreter until the author fixes it"
    why: "A refused program isn't loaded at all; there is nothing to run."
```

```quiz
question: "Which pairing of job and hook is right?"
choices:
  - text: "Drop a flood before most of the stack works on it: XDP. Policy on what a pod sends: tc ingress on its host-side veth. A Service connection straight to a backend: the cgroup connect hooks"
    correct: true
    why: "XDP is the earliest receive hook; the host side's ingress sees what the pod sends; connect4 rewrites the destination before any packet exists."
  - text: "Drop a flood: tc egress. Pod policy: XDP. Services: sockops"
    why: "tc egress sees what the host sends, XDP sees received frames only, and sockops runs on TCP events, not on connect()'s destination."
  - text: "All three on XDP, the fastest hook"
    why: "XDP sees received frames only, with no socket and no sk_buff metadata; it can't do a pod's egress policy or a connect() rewrite."
```

## Where you'll see this

The labs of this module run on a small topology built around two nodes: `n1`, a one-node k3s cluster running Cilium so there are real programs to read, and `lab`, a bare node for the tools.

- `ebpf-observe-read`: `bpftool prog`, `bpftool net` and `bpftool cgroup tree` on `n1`; find the program on one pod's veth and at n1's cgroup connect4 hook; dump the Service maps and match an entry to a Service.
- `ebpf-observe-pwru`: trace one packet through the kernel with `pwru` and read where it was dropped and the drop reason.
- `ebpf-observe-bpftrace`: run prepared `bpftrace` scripts that count drops by reason, count retransmits and time a kernel function.
- `ebpf-observe-xdp`: read the verifier refusing a prebuilt object, load a good one with bpftool and attach it with `ip link`, drop a test flow at the driver hook, compare its counters with an nftables drop of another flow, trace both XDP modes with pwru, and pin its map so the counters survive a reload.
- `ebpf-troubleshooting`: three tickets about eBPF programs on `n1` and `lab`, diagnosed with what this module taught.
- Earlier lessons the ideas come from: `hostnet-linux-stack` (the receive and send paths), `platform-kubernetes-services` (kube-proxy's iptables Service rules) and `cni-primer` (what a CNI plugin is). The Cilium module that follows builds on this one.

## Reference

- [ebpf.io: What is eBPF?](https://ebpf.io/what-is-ebpf/): event-driven programs at hooks (system calls, function entry and exit, tracepoints, network events, kprobes and uprobes); loading with the bpf system call; the verifier's requirements (privileges, running to completion with bounded loops, no uninitialized variables or out-of-bounds access, size and complexity limits) and that it "is not a security tool"; the JIT; maps (hash tables, arrays, LRU, ring buffer, stack trace, LPM; shared and per-CPU); helper calls; function calls and tail calls.
- [Linux kernel: eBPF verifier](https://docs.kernel.org/bpf/verifier.html): the control-flow check and the simulation of every path, register types (`SCALAR_VALUE`, `PTR_TO_CTX`, `PTR_TO_PACKET`, `PTR_TO_STACK`, map values), `R10` read-only, and the error `R0 invalid mem access 'map_value_or_null'`.
- [Linux kernel: BPF ABI recommended conventions](https://docs.kernel.org/bpf/standardization/abi.html): `R0` return value, `R1`–`R5` arguments, `R6`–`R9` callee-saved, `R10` the read-only frame pointer.
- [Linux kernel: BPF kernel functions (kfuncs)](https://docs.kernel.org/bpf/kfuncs.html): kernel functions callable from programs, with no stable interface.
- [Linux kernel: BPF Type Format (BTF)](https://docs.kernel.org/bpf/btf.html): types, function and line information; pretty-printing map keys and values.
- [Linux kernel: libbpf overview](https://docs.kernel.org/bpf/libbpf/libbpf_overview.html): BTF in sysfs at `/sys/kernel/btf/vmlinux`, CO-RE and its relocations, `vmlinux.h`, the open, load, attach and tear-down phases.
- [Linux v6.8 `kernel/bpf/syscall.c`](https://github.com/torvalds/linux/blob/v6.8/kernel/bpf/syscall.c): the size check in `bpf_prog_load` (`BPF_MAXINSNS` without `CAP_BPF`, `BPF_COMPLEXITY_LIMIT_INSNS` with it); `bpf_link_free`, which calls the link's release function and detaches its program; [`kernel/bpf/verifier.c`](https://github.com/torvalds/linux/blob/v6.8/kernel/bpf/verifier.c): `insn_processed` against `BPF_COMPLEXITY_LIMIT_INSNS` and the `processed … insns (limit …)` line; [`kernel/bpf/tcx.c`](https://github.com/torvalds/linux/blob/v6.8/kernel/bpf/tcx.c): `tcx_link_release`.
- [bpftool-link(8), bpftool v7.8.1](https://github.com/libbpf/bpftool/blob/v7.8.1/docs/bpftool-link.rst): `link show`, `link pin`, `link detach` and its "defunct state", `-f` for pinned links' file names.
- [Linux v6.8 `drivers/net/veth.c`](https://github.com/torvalds/linux/blob/v6.8/drivers/net/veth.c): native XDP on a veth runs in `veth_xdp_rcv_skb` on the sender's `sk_buff`, and `XDP_DROP` ends in `kfree_skb()`.
- [Cilium: BPF architecture (reference guide)](https://docs.cilium.io/en/stable/reference-guides/bpf/architecture/): eleven 64-bit registers and a 512-byte stack; the 4,096-instruction limit lifted to 1 million after 5.1; maps, up to 64 per program, shared across program types; helpers in the core kernel; tail calls through a program array, at most 33; object pinning with `BPF_OBJ_PIN` and `BPF_OBJ_GET`; the JIT and hardening.
- [Cilium: program types (reference guide)](https://docs.cilium.io/en/stable/reference-guides/bpf/progtypes/): XDP before the `sk_buff`, its verdicts and native, offloaded and generic modes; tc programs on the `sk_buff`, ingress and egress, `clsact`, direct action, and the verdicts `TC_ACT_OK`, `TC_ACT_SHOT`, `TC_ACT_STOLEN`, `TC_ACT_REDIRECT`, `TC_ACT_UNSPEC`.
- [Cilium: eBPF datapath introduction](https://docs.cilium.io/en/stable/network/ebpf/intro/): XDP, tc ingress and egress on the host side of each veth, socket operations at the root cgroup, socket send and receive.
- [Cilium: kube-proxy replacement](https://docs.cilium.io/en/stable/network/kubernetes/kubeproxy-free/): socket load balancing on `connect`, `sendmsg` and `recvmsg`, cgroup programs, "no additional lower layer NAT", `socketLB.hostNamespaceOnly`; "Socket LoadBalancer Bypass in Pod Namespace": the fallback to the tc load balancer at the veth for workloads such as KubeVirt and Kata Containers.
- [Cilium v1.20.6 source](https://github.com/cilium/cilium/tree/v1.20.6/bpf): `bpf_lxc.c` (`cil_from_container`, `cil_to_container`), `bpf_host.c` (`cil_from_netdev`, `cil_to_netdev`), `bpf_overlay.c`, `bpf_sock.c` (`cgroup/connect4`, `cil_sock4_connect`), `lib/lb.h` (`cilium_lb4_services_v2`, `cilium_lb4_backends_v3`, hash maps); [Helm values](https://github.com/cilium/cilium/blob/v1.20.6/install/kubernetes/cilium/values.yaml): `bpf.enableTCX` (default `true`).
- [ip-link(8)](https://man7.org/linux/man-pages/man8/ip-link.8.html): `xdp`, `xdpgeneric`, `xdpdrv`, `xdpoffload`, `object FILE`, `section NAME`, `verbose`, `pinned FILE`, `off`.
- [tc-bpf(8)](https://man7.org/linux/man-pages/man8/tc-bpf.8.html): eBPF classifiers and actions on ingress and egress, direct-action mode, `obj` and `sec`, the verdicts.
- [bpftool-net(8), bpftool v7.8.1](https://github.com/libbpf/bpftool/blob/v7.8.1/docs/bpftool-net.rst): what `net show` lists and in what order, `bpftool cgroup` for cgroup programs, attach types including `tcx_ingress` and `tcx_egress`, the example output.
- [Linux v6.8 `include/uapi/linux/bpf.h`](https://github.com/torvalds/linux/blob/v6.8/include/uapi/linux/bpf.h): program types `BPF_PROG_TYPE_XDP`, `BPF_PROG_TYPE_SCHED_CLS`, `BPF_PROG_TYPE_SOCK_OPS`, `BPF_PROG_TYPE_CGROUP_SOCK_ADDR`; attach types `BPF_CGROUP_INET4_CONNECT`, `BPF_CGROUP_UDP4_SENDMSG`, `BPF_CGROUP_SOCK_OPS`, `BPF_TCX_INGRESS`.
- [Linux v6.8 `include/net/dropreason-core.h`](https://github.com/torvalds/linux/blob/v6.8/include/net/dropreason-core.h) and [`include/trace/events/skb.h`](https://github.com/torvalds/linux/blob/v6.8/include/trace/events/skb.h): the drop reasons and the `kfree_skb` tracepoint that carries them.
- [pwru](https://github.com/cilium/pwru): kernel 5.3 or later, BTF and the kernel options it needs, its pcap filter and flags; Apache-2.0.
- Steven McCanne and Van Jacobson, [The BSD Packet Filter: A New Architecture for User-level Packet Capture](https://www.tcpdump.org/papers/bpf-usenix93.pdf), Winter USENIX Conference, San Diego, January 1993 (preprint dated December 19, 1992), Lawrence Berkeley Laboratory: §1 the copying problem, CSPF (1980) and its stack machine, the register-based machine and the 1.5 to 20 times speed-up; §3.2.2 the design constraints, protocol independence first (Introduction).
- Jonathan Corbet, [BPF: the universal in-kernel virtual machine](https://lwn.net/Articles/599755/), LWN, May 21, 2014: Jay Schulist (2.5), Eric Dumazet's JIT (3.0), seccomp (3.4), Alexei Starovoitov's internal BPF with ten registers (3.15) (Introduction).
- [Kernel Newbies: Linux 3.18](https://kernelnewbies.org/Linux_3.18), §1.3: released 7 December 2014; the bpf() system call; programs unloaded when the loading process exits (Introduction, What keeps a program alive).
- Brendan Gregg, [bpftrace (DTrace 2.0) for Linux 2018](https://www.brendangregg.com/blog/2018-10-08/dtrace-for-linux-2018.html), October 2018: eBPF created by Alexei Starovoitov at PLUMgrid with software-defined networking as the primary use case; bpftrace created by Alastair Robertson, its repository made public (Introduction, tracing fold).
- [RFC 9669: BPF Instruction Set Architecture (ISA)](https://www.rfc-editor.org/rfc/rfc9669.html), D. Thaler (editor), IETF, October 2024, Abstract: eBPF "no longer an acronym for anything" (Introduction).
- [Linux kernel: Classic BPF vs eBPF](https://docs.kernel.org/bpf/classic_vs_extended.html): designed to be JITed one to one; five arguments in registers, the x86-64 and arm64 mapping; 64-bit registers and the register-pair alternative; atomic 64-bit counters; 32-bit processors and the interpreter (A program's life).
- Matt Fleming, [A thorough introduction to eBPF](https://lwn.net/Articles/740157/), LWN, December 2, 2017: classic BPF's design left behind by 64-bit processors; up to four times faster in the 3.15 patch; the verifier's checks, pruning, and program types restricting helpers; pinning used by tc so programs outlive the loader (A program's life, The verifier, Helpers, What keeps a program alive).
- Toke Høiland-Jørgensen, Jesper Dangaard Brouer, Daniel Borkmann, John Fastabend, Tom Herbert, David Ahern and David Miller, [The eXpress Data Path: Fast Programmable Packet Processing in the Operating System Kernel](https://github.com/tohojo/xdp-paper/blob/master/xdp-the-express-data-path.pdf), CoNEXT '18, Heraklion, December 2018, [doi:10.1145/3281411.3281443](https://doi.org/10.1145/3281411.3281443): §1 kernel bypass and its costs, XDP's advantages; §3.2 the CPU-load example; §3.3 the three jobs of maps; §3.4 the verifier's single entry point and bounds checks left to the program; §6.1 the conservative verifier; §6.3 driver support and generic XDP (The verifier, Maps, The network hooks and its XDP and tcx fold).
- Marta Rybczyńska, [Bounded loops in BPF for the 5.3 kernel](https://lwn.net/Articles/794934/), LWN, July 31, 2019: termination and denial of service; loop unrolling; the one-million limit in 5.2; Starovoitov's bounded loops in 5.3 (The verifier).
- Andrii Nakryiko, [BPF CO-RE (Compile Once – Run Everywhere)](https://nakryiko.com/posts/bpf-portability-and-co-re/), February 19, 2020: BCC's run-time compilation and its drawbacks; BTF as a compact alternative to standard debugging information, up to 100 times smaller (BTF and CO-RE, and its CO-RE fold).
- [Linux commit 70ed506c3bbc, "bpf: Introduce pinnable bpf_link abstraction"](https://github.com/torvalds/linux/commit/70ed506c3bbcfa846d4636b23051ca79fa4781f7), Andrii Nakryiko, March 2020, and [Kernel Newbies: Linux 5.7](https://kernelnewbies.org/Linux_5.7) (released 31 May 2020): links own an attachment, detach on process exit unless pinned, no abandoned programs (What keeps a program alive, and its links fold).
- [Linux commit e420bed02507, "bpf: Add fd-based tcx multi-prog infra with link support"](https://github.com/torvalds/linux/commit/e420bed025071a623d2720a92bc2245c84757ecb), Daniel Borkmann, July 2023, in Linux 6.6 ([Kernel Newbies: Linux 6.6](https://kernelnewbies.org/Linux_6.6)): Meta's and Cilium's motivations, the replacement rules, the earlier intrusive attempt, a qdisc-less entry point (What keeps a program alive; XDP and tcx fold).
- [Kernel Newbies: Linux 4.8](https://kernelnewbies.org/Linux_4.8), §1.2: released 2 October 2016 with XDP, "not kernel bypass" (The network hooks and its XDP and tcx fold).
- [Linux commit c504e5c2f964, "net: skb: introduce kfree_skb_reason()"](https://github.com/torvalds/linux/commit/c504e5c2f9648a1e5c2be01e8c3f59d394192bd3), Menglong Dong, January 2022, first in Linux 5.17: the reason field of the kfree_skb tracepoint (tracing fold).
- [bpftrace's first commit](https://github.com/bpftrace/bpftrace/commit/aaf4acf2fd68d9439db6c31b3c4ff2ffc1bef8c3), Alastair Robertson, 11 December 2016, and [pwru's first commit](https://github.com/cilium/pwru/commit/bfc95e6e6355dc18064c984839144abc1d098cd3), Martynas Pumputis and Aditi Ghag, 13 May 2021 (tracing fold).
- [Cilium's first commit](https://github.com/cilium/cilium/commit/7fa3c60eb7dbe7a5a4caea3aab0396f75a8b10c7), Thomas Graf, 16 December 2015; [Cilium README (v1.0), talks](https://github.com/cilium/cilium/blob/v1.0/README.rst): ContainerCon NA, Toronto, August 2016; Cloud Native Now, [The Cilium Story So Far](https://cloudnativenow.com/features/the-cilium-story-so-far/): Graf, Borkmann, Martins and Challa working together in 2015; [CNCF: Cilium graduation](https://www.cncf.io/announcements/2023/10/11/cloud-native-computing-foundation-announces-cilium-graduation/), 11 October 2023: graduation, initially created by Isovalent, some of the largest Kubernetes clusters, 46 public case studies (Bell Canada, Bloomberg, The New York Times among them), well over 100 organizations in its users file (Introduction, Cilium fold).
- [Linux kernel: eBPF verifier](https://docs.kernel.org/bpf/verifier.html): argument constraints checked on helper calls; allowed functions differ by program type (Helpers).
- [Linux commit c04c0d2b968a, "bpf: increase complexity limit and maximum program size"](https://github.com/torvalds/linux/commit/c04c0d2b968ac45d6ef020316808ef6c82325a82), Alexei Starovoitov, April 2019, in Linux 5.2: the verifier's complexity limit and the program size limit raised from 4,096 to 1 million instructions (The verifier).
