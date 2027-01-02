# A prebuilt XDP program at the driver hook

## Introduction

**Where this starts.** `ebpf-primer` told how eBPF grew from a packet filter into programs the kernel runs at its hooks, and the three labs before this one read, traced and counted programs other people loaded. eXpress Data Path (XDP) is the earliest of those hooks on the receive path, at the network driver. In this lab you attach a program there yourself.

**The problem XDP solves.** Kernel Newbies' summary of Linux 4.8, the release that added XDP, gives the reasoning: much of its speed comes from handling packets straight out of the driver's receive ring, before metadata structures such as the socket buffer are allocated, and it is not kernel bypass but a fast path that works in concert with the stack ([Kernel Newbies: Linux 4.8](https://kernelnewbies.org/Linux_4.8)).

Its designers' paper names inline protection against denial-of-service attacks on servers among the deployment scenarios it enables, the job this lab's program does in miniature ([Høiland-Jørgensen et al., 2018](https://github.com/tohojo/xdp-paper/blob/master/xdp-the-express-data-path.pdf)). The price is the one you see in Part 3: what XDP drops, nothing above it counts.

**Where it came from.** XDP arrived with Linux 4.8 in October 2016; `ebpf-primer` tells who designed it and when they described it.

**Where it's used today.** Cilium's documentation describes a prefilter object that runs an XDP program and drops traffic, for example to an address that is not a valid endpoint, before the stack processes it ([Cilium: eBPF datapath introduction](https://docs.cilium.io/en/stable/network/ebpf/intro/)).

**Where this lab fits.** This is the last of four labs in the series *eBPF on a Cilium node*, after `ebpf-observe-read`, `ebpf-observe-pwru` and `ebpf-observe-bpftrace`, on the same node. Here you read a verifier refusal, attach a prebuilt program, compare its drops with nftables', trace both XDP modes with pwru and keep its counters across a reload. `ebpf-troubleshooting` follows and closes the module.

## Before you start

- `ebpf-primer` placed XDP on the receive path, at the driver, listed its verdicts, showed the verifier refusing an unchecked map lookup, and named what keeps a program alive.
- `ebpf-observe-pwru` read drop reasons with pwru; you use it again here, in Parts 4 and 6.
- Reading one nftables rule: what it matches, its packet counter and its verdict.

This lab explains again everything it uses.

## Scenario

A flood of User Datagram Protocol (UDP) datagrams to port 9999 should never reach n1's stack. A program for it was compiled when the lab image was built: `/opt/pyite/ebpf/xdp_drop_9999.o`, with its C source next to it for reading, and so was a first draft of a counter, `xdp_bad.o`, that the verifier refuses.

In this lab you read that refusal, attach the good program to n1's eth1 at the XDP hook, send the flood and a second one that nftables drops instead, and compare where each was counted. Then you trace a drop with pwru in native and in generic mode, and pin the program's map so its counters survive a reload.

| Node | Role | Address |
|---|---|---|
| `n1` | k3s with Cilium; nftables rules `udp-9998` (drop) and `udp-9999-seen` (count, accept) | `192.168.10.10/24` eth1 |
| `lab` | sends the two floods | `192.168.10.20/24` eth1 |

## Concepts for this lab

**The program.** Read it before you attach it:

```bash on:n1
cat /opt/pyite/ebpf/xdp_drop_9999.c
```

It reads the Ethernet, IPv4 and UDP headers, each time checking that the header ends before the frame does (the verifier refuses the program without those checks), and returns `XDP_DROP` for UDP to port 9999 and `XDP_PASS` for everything else.

Before returning it adds one to a counter in the map `xdp_stats`: key 0 for passed, key 1 for dropped. The map is a **per-CPU array**: each processor has its own copy of each counter, so the program never waits for a lock, and you add the copies up to read a total.

**Loading with bpftool, attaching with ip link.** Two steps: load the program into the kernel, then attach it to an interface.

| Command | Meaning |
|---|---|
| `bpftool prog load <file> /sys/fs/bpf/<name> type xdp` | load the program from section `xdp` of the Executable and Linkable Format (ELF) object with libbpf, create its maps, have the verifier check it, and pin it: keep it as a file in the Berkeley Packet Filter (BPF) file system |
| `bpftool -d prog load …` | the same, printing libbpf's and the verifier's log |
| `ip link set dev eth1 xdpdrv pinned /sys/fs/bpf/<name>` | attach the pinned program in native (driver) mode |
| `xdpgeneric` instead of `xdpdrv` | attach it in generic mode (`xdp` lets the kernel pick) |
| `ip link set dev eth1 xdp off` | detach it; on a veth, which has a native driver, `xdp off` detaches the native-mode program, so use `xdpgeneric off` for one attached in generic mode. The pin still holds the program until you remove the file |

libbpf is the kernel project's library for loading eBPF objects, and bpftool uses it. `ip link` can load an object itself (`xdp obj <file> sec xdp`), but only an iproute2 built with libbpf can read an object like this one, whose map is described in the BPF Type Format (BTF).

This image's iproute2 6.9.0 is linked with libelf alone: in this lab's run, `ip link set dev eth1 xdp obj /opt/pyite/ebpf/xdp_drop_9999.o sec xdp verbose` printed `BTF debug data section '.BTF' rejected: Invalid argument (22)!`, and `ip link set dev eth1 xdpgeneric obj /opt/pyite/ebpf/xdp_drop_9999.o sec xdp` printed `Prog section 'xdp' rejected: Permission denied (13)!`. Loading with bpftool and attaching the pinned program works with any iproute2.

**Native and generic.** In native mode the driver itself runs the program. On a physical network interface card's driver that happens before any `sk_buff` is allocated.

A veth, like every link in this lab, has native XDP support too, but what arrives on a veth was sent by its peer as an `sk_buff` already: the veth driver queues the sender's `sk_buff` for its own receive loop, where it copies the frame into an `sk_buff` with room for XDP when needed and runs the program on it (`veth_xdp_rcv_skb` in `drivers/net/veth.c`); an `XDP_DROP` frees that `sk_buff` with `kfree_skb()`. Part 4 traces it.

Generic mode runs the same program later, in the kernel's common receive code (`do_xdp_generic` in `net/core/dev.c`), so any driver can run it; `ip-link`'s manual calls it the "slower, driver-independent" variant. Both modes still skip tc, Internet Protocol (IP) routing and netfilter for what they drop.

A veth runs native XDP only when its peer's MTU (maximum transmission unit) fits in one memory page: at containerlab's default of 9500 bytes, attaching on eth1 failed in this lab's run with `veth: Peer MTU is too large to set XDP.` The lab's local area network (LAN) on sw1 runs at 1500 for that reason.

**Why generic mode exists.** Native XDP needs every driver to add the hook itself. The XDP paper says support was being added driver by driver, and that generic XDP lets a program run, at reduced performance, even when the driver lacks it, by moving the run into the core networking stack (§6.3). That is the trade you choose with generic mode: the same program and the same verdicts, but the kernel has already built a socket buffer by the time the program runs, as Part 6 traces.

**The verifier's log.** Every load goes through the verifier, inside the `bpf()` call. With `-d`, bpftool prints libbpf's messages and the verifier's log; on a refusal the log ends with the instruction it couldn't prove safe and the reason, and the load fails with nothing loaded, pinned or attached. On success its last line counts the instructions it processed across all paths, against its limit of 1 million.

The verifier is cautious on purpose. The XDP paper says it takes a conservative approach and rejects any program it can't prove safe, so a safe program is sometimes refused too, and that friendlier error messages were added so authors can see what to change (§6.1). In Part 1 the change is one missing check; the log points at the instruction that needs it.

**Pins and a reload.** A map lives as long as something holds it: the program that uses it, a file descriptor, or a pin. Load the program again and libbpf creates a new, empty map, unless you tell it to use one that already exists:

| Command | Meaning |
|---|---|
| `bpftool map pin name <map> /sys/fs/bpf/<file>` | pin a loaded map, found by its name, as a file in the BPF file system |
| `bpftool prog load <file> <pin> type xdp map name <map> pinned /sys/fs/bpf/<file>` | load the program, but give its map `<map>` the pinned map instead of creating a new one |
| `bpftool prog loadall <file> <dir> pinmaps <dir>/maps` | load every program in the object and pin each under `<dir>`, and pin every map under `<dir>/maps` |
| `bpftool link show` | list every BPF link: an attachment that is a kernel object of its own, with its own id and holders |

## Part 1 — The verifier says no

**Why.** The verifier is the reason a program can run in the kernel at all. Read a refusal once, so the log is familiar when your own load fails.

```bash on:n1
cat /opt/pyite/ebpf/xdp_bad.c
```

`xdp_bad.c` counts frames in a per-CPU hash map, `xdp_bad_stats`. It looks up key 0 and adds one to the value the lookup returned, with no test that the lookup found anything.

**Predict.** Which line of `xdp_bad.c` will the verifier refuse, and what happens to eth1 meanwhile?

**Task 1.** Try to load `xdp_bad.o`, keep the verifier's log in `/root/ebpf/verifier-bad.txt`, and confirm that nothing was loaded.

```bash on:n1
bpftool -d prog load /opt/pyite/ebpf/xdp_bad.o /sys/fs/bpf/xdp_bad type xdp 2>&1 | tee /root/ebpf/verifier-bad.txt | tail -12
ls /sys/fs/bpf; bpftool prog show name xdp_bad
```

`2>&1` sends bpftool's messages, which go to its error output, into the pipe, and `tee` writes a copy to the file while `tail -12` shows the last lines.

```show
title: xdp_bad meets the verifier
text: Step through the verifier checking xdp_bad's one path, the lookup and the write through its result.
simplifies: The program in words, not instructions; libbpf's work on the object is one step.
scene:
  type: ladder
  from: "/opt/pyite/ebpf/xdp_bad.c; the kernel's eBPF verifier documentation"
  parties: [{bt: "bpftool prog load"}, {ver: verifier}, {fs: "/sys/fs/bpf"}]
simulate:
  - caption: bpftool reads section xdp of xdp_bad.o, creates the map xdp_bad_stats, and hands the program to the kernel.
    send: [{from: bt, to: ver, label: "load section xdp"}]
  - caption: The verifier follows bpf_map_lookup_elem. A hash map's key may be missing, so it types r0, the result, as a map value or null.
    mark: {ver: {text: "r0: value or null", tone: warn}}
  - caption: The next instruction reads through r0 with no test. On the path where the key is missing that is a null pointer, so the verifier refuses the whole program.
    send: [{from: ver, to: bt, label: "refused, log"}]
    mark: {ver: {text: "refused", tone: bad}}
  - caption: The load fails, so bpftool pins nothing and there is nothing to attach. eth1 carries on as before.
    mark: {fs: {text: "no xdp_bad", tone: muted}}
```

For example, from one run, the end of the log, then `ls` and `prog show`:

```text
; __u64 *n = bpf_map_lookup_elem(&xdp_bad_stats, &key);
4: (18) r1 = 0xffff8e1621d8c000       ; R1_w=map_ptr(map=xdp_bad_stats,ks=4,vs=8)
6: (85) call bpf_map_lookup_elem#1    ; R0_w=map_value_or_null(id=1,map=xdp_bad_stats,ks=4,vs=8)
; *n += 1; /* the bug: n may be NULL here, and the verifier can't prove it isn't */
7: (79) r1 = *(u64 *)(r0 +0)
R0 invalid mem access 'map_value_or_null'
verification time 101 usec
stack depth 8
processed 7 insns (limit 1000000) max_states_per_insn 0 total_states 0 peak_states 0 mark_read 0
-- END PROG LOAD LOG --
libbpf: prog 'xdp_bad': failed to load: -EACCES
libbpf: failed to load object '/opt/pyite/ebpf/xdp_bad.o'
Error: failed to load object file
```

```text
cilium
tc
```

`bpftool prog show name xdp_bad` printed nothing and exited with status 255: there is no such program.

### What happened

Read the log from the bottom up. The last three lines are libbpf and bpftool giving up: the kernel answered the load with `EACCES`, permission denied, which is how the verifier says no. Above them, the verifier's summary line: it processed 7 instructions, far under its limit of 1,000,000, so the program is refused for what it does, not for its size.

The lines above are the path it walked, one instruction per line, with the C source line before the instructions it became (bpftool shows them because the object carries debug information). After `call bpf_map_lookup_elem`, the comment after `;` gives r0's type: `map_value_or_null`. Instruction 7 is the first half of `*n += 1`, a read from the address in r0, and the verifier stops there: `R0 invalid mem access 'map_value_or_null'`. It never got to the add or the write.

Nothing was loaded, so nothing was pinned and nothing can be attached: `/sys/fs/bpf` holds only Cilium's directories. The program in Part 2, `xdp_drop_9999`, does the same lookup but tests the result first (`if (n) *n += 1;`); after that test the verifier knows r0 is a map value on the one branch and null on the other, and accepts both.

```quiz
question: "The log says processed 7 insns (limit 1000000). What does that tell you about the refusal?"
choices:
  - text: "The program is far under the size and complexity limit; it is refused because of what one instruction does"
    correct: true
    why: "The error line above names the instruction and the reason: a read through a pointer that may be null."
  - text: "The verifier gave up after 7 instructions because the program is too complex"
    why: "A complexity refusal says so, with the processed count at the limit; 7 is nowhere near 1,000,000."
  - text: "Only 7 of the program's instructions were valid"
    why: "It is the number the verifier walked before it stopped, not a count of valid ones."
```

## Part 2 — Attach the program

**Why.** Loading is where the verifier checks the program for this kernel, and attaching is what makes it run. Read the verifier's verdict before you trust the program.

**Predict.** Will `bpftool net` say `driver` or `generic` for this attachment on eth1?

**Task 2.** Load the good object, attach it to n1's eth1 and read it back.

```bash on:n1
bpftool -d prog load /opt/pyite/ebpf/xdp_drop_9999.o /sys/fs/bpf/xdp_drop_9999 type xdp 2>&1 | tail -4
ip link set dev eth1 xdpdrv pinned /sys/fs/bpf/xdp_drop_9999
ip -d link show dev eth1
bpftool net show dev eth1
bpftool prog show name xdp_drop_9999
```

For example, from one run, the end of the load log, `ip -d link` and `bpftool net`:

```text
verification time 507 usec
stack depth 8
processed 91 insns (limit 1000000) max_states_per_insn 0 total_states 8 peak_states 8 mark_read 1
-- END PROG LOAD LOG --
```

```text
10431: eth1@if10432: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 xdp qdisc noqueue state UP mode DEFAULT group default 
    link/ether aa:c1:ab:43:74:1f brd ff:ff:ff:ff:ff:ff link-netnsid 1 promiscuity 0 allmulti 0 minmtu 68 maxmtu 65535 
    veth addrgenmode eui64 numtxqueues 4 numrxqueues 4 gso_max_size 65536 gso_max_segs 65535 tso_max_size 524280 tso_max_segs 65535 gro_max_size 65536 gso_ipv4_max_size 65536 gro_ipv4_max_size 65536 
    prog/xdp id 47963 name xdp_drop_9999 tag 832bd9ebd5b320d0 jited load_time 54348861200892 created_by_uid 0 btf_id 39577 
    altname clab-o-9c40bf7566dd9751
```

```text
xdp:
eth1(10431) driver id 47963

tc:
eth1(10431) tcx/ingress cil_from_netdev prog_id 44370 link_id 2330 
eth1(10431) tcx/egress cil_to_netdev prog_id 44366 link_id 2331 

flow_dissector:

netfilter:
```

### What happened

The verifier log ends with the number of instructions it processed, 91 in this run, and the load succeeded; `ls /sys/fs/bpf` shows the pin, `xdp_drop_9999`, beside Cilium's `cilium` and `tc` folders. `ip -d link` shows `xdp` among eth1's flags and `prog/xdp id 47963 name xdp_drop_9999`; `bpftool net` lists the same id under `xdp:` in `driver` mode, ahead of Cilium's tcx programs on the same interface. lab's ping still works: the program passes everything but UDP 9999.

```show
title: Attaching xdp_drop_9999 to eth1
text: Step through what bpftool and ip link do with the object file.
simplifies: The ELF parsing and the JIT are one step each.
scene:
  type: ladder
  from: "bpftool-prog(8), ip-link(8), libbpf; the verifier log from run 20261224-234704-build-k8s-w4"
  parties: [{bt: bpftool}, {ver: verifier}, {ip: "ip link"}, {eth1: "eth1 (veth)"}]
simulate:
  - caption: bpftool reads section xdp of xdp_drop_9999.o with libbpf, creates the map xdp_stats, and hands the program to the kernel.
    send: [{from: bt, to: ver, label: "load section xdp"}]
  - caption: The verifier walks every path, including each header bounds check, and accepts it. With -d, bpftool prints its log.
    send: [{from: ver, to: bt, label: "accepted, log"}]
    mark: {ver: {text: "safe", tone: ok}}
  - caption: bpftool pins the program as /sys/fs/bpf/xdp_drop_9999, so it outlives the bpftool command.
    mark: {bt: {text: "pinned", tone: info}}
  - caption: ip link attaches the pinned program to eth1. The veth driver supports XDP at this MTU, so it runs in native (driver) mode.
    send: [{from: ip, to: eth1, label: "attach, native"}]
    mark: {eth1: {text: "xdp: driver", tone: info}}
```


## Part 3 — XDP against nftables

**Why.** Both floods end up dropped. The difference is how much of the stack each packet used first, and which counter says so.

**Task 3.** Send both floods from lab (the series test **UDP 9999 and 9998 from lab** does the same), then read the counters on n1.

```bash on:lab
python3 -c 'import socket; s=socket.socket(socket.AF_INET, socket.SOCK_DGRAM); [s.sendto(b"x" * 100, ("192.168.10.10", p)) for p in (9999, 9998) for _ in range(1000)]'
```

```bash on:n1
bpftool map dump name xdp_stats
nft list chain inet lab input
ethtool -S eth1 | grep -i xdp
```

`bpftool map dump name xdp_stats` prints each key with one value per processor; the map has BTF, so keys and values print as numbers. `ethtool -S` prints the veth driver's own statistics, including its XDP counters.

For example, from one run:

```text
[{
        "key": 0,
        "values": [{
                "cpu": 0,
                "value": 1003
            },{
                "cpu": 1,
                "value": 4
            },{
                "cpu": 2,
                "value": 1
            },{
                "cpu": 3,
                "value": 2
            }
        ]
    },{
        "key": 1,
        "values": [{
                "cpu": 0,
                "value": 1000
            },{
                "cpu": 1,
                "value": 0
            },{
                "cpu": 2,
                "value": 0
            },{
                "cpu": 3,
                "value": 0
            }
        ]
    }
]
```

```text
table inet lab {
	chain input {
		type filter hook input priority filter; policy accept;
		ip saddr 192.168.10.20 tcp dport 8081 counter packets 6 bytes 360 drop comment "web-8081"
		udp dport 9997 counter packets 600 bytes 76800 drop comment "udp-9997"
		udp dport 9998 counter packets 1000 bytes 128000 drop comment "udp-9998"
		udp dport 9999 counter packets 0 bytes 0 accept comment "udp-9999-seen"
	}
}
```

```text
     rx_queue_0_xdp_packets: 2017
     rx_queue_0_xdp_bytes: 258542
     rx_queue_0_xdp_redirect: 0
     rx_queue_0_xdp_drops: 1000
     rx_queue_0_xdp_tx: 0
     rx_queue_0_xdp_tx_errors: 0
     tx_queue_0_xdp_xmit: 0
     tx_queue_0_xdp_xmit_errors: 0
```

```show
title: Two floods, two places they die
text: Step through the UDP 9999 and 9998 floods arriving at n1 with the XDP program attached.
simulate:
  - caption: lab sends 1000 datagrams to UDP 9999 through sw1.
    send: [{path: [lab, sw1, n1], label: "UDP 9999"}]
  - caption: On n1 the veth driver runs the XDP program on each frame and it returns XDP_DROP. The driver frees the sk_buff the sender built; tc, IP and netfilter never see them.
    ports: {n1:eth1: {text: "XDP_DROP 9999", tone: bad}}
  - caption: lab sends 1000 datagrams to UDP 9998. The XDP program returns XDP_PASS for them.
    send: [{path: [lab, sw1, n1], label: "UDP 9998"}]
    ports: {n1:eth1: {text: "XDP_PASS 9998", tone: ok}}
  - caption: The veth driver hands each sk_buff on. Cilium's tc program and IP routing pass it, and nftables rule udp-9998 at the input hook drops it.
    ports: {n1:eth1: {text: "nft drop 9998", tone: warn}}
```

### What happened

Key 1 of `xdp_stats`, summed across processors, holds the 1000 datagrams to 9999; in this run all of them were counted on processor 0. Key 0 holds 1010 passed frames: the 1000 datagrams to 9998 and 10 other frames that arrived on eth1 since the attach.

The rule `udp-9999-seen` counted none of the 9999 datagrams: they never reached netfilter. The rule `udp-9998` counted 1000: those datagrams went through the driver, the `sk_buff`, Cilium's tc program and routing before being dropped.

The veth driver's own counter agrees with the map: `rx_queue_0_xdp_drops: 1000`. (The `udp-9997` and `web-8081` counters are from the earlier labs of the series.)

```quiz
question: "Both floods were dropped. Why would you drop a flood with XDP rather than nftables?"
choices:
  - text: "XDP drops each frame at the driver's hook, before tc, IP routing and netfilter spend any work on it"
    correct: true
    why: "The 9999 datagrams never reached netfilter; the 9998 ones used the whole path up to the input hook first."
  - text: "nftables can't drop UDP"
    why: "Rule udp-9998 drops UDP; the difference is where, not whether."
  - text: "XDP drops are logged and nftables drops are not"
    why: "Neither logs unless told to; both have counters you read."
```

## Part 4 — A native drop, traced

**Why.** The counters say XDP dropped the 9999 datagrams. pwru shows where in the kernel, and what the veth driver did with each one.

**Task 4.** Trace UDP 9999 on n1 with pwru, with the caller shown, into `/root/ebpf/pwru-native.txt`, and send a few datagrams from lab.

```bash on:n1
pwru --output-tuple --output-caller 'udp dst port 9999' | tee /root/ebpf/pwru-native.txt
```

Wait until pwru prints `Listening for events..`, then:

```bash on:lab
python3 -c 'import socket; s=socket.socket(socket.AF_INET, socket.SOCK_DGRAM); [s.sendto(b"x" * 100, ("192.168.10.10", 9999)) for _ in range(3)]'
```

Stop pwru with Ctrl-C. The trace is long: it holds every function the datagrams passed on lab and sw1 too, since the nodes share one kernel. Count n1's lines by function and caller, n1's lines being those whose `NETNS` column is n1's network namespace:

```bash on:n1
ns=$(stat -L -c %i /proc/self/ns/net); f=/root/ebpf/pwru-native.txt; tr '\r' '\n' < $f | awk -v ns="$ns" '$4 == ns && /9999\(udp\)/ {print $(NF-1), $NF}' | sort | uniq -c | sort -rn
```

| Piece | Does |
|---|---|
| `stat -L -c %i /proc/self/ns/net` | the inode number of n1's network namespace, what pwru prints in its `NETNS` column |
| `tr '\r' '\n'` | splits pwru's progress bar, which it redraws on one line, from the lines around it |
| `awk … {print $(NF-1), $NF}` | keeps n1's UDP 9999 lines and prints each one's last two columns, the function and its caller |
| `sort \| uniq -c \| sort -rn` | counts each pair, most frequent first |

```show
title: A native drop on a veth, function by function
text: Step through what the veth driver does with a UDP 9999 frame lab sends, with xdp_drop_9999 attached in native mode on n1's eth1.
simplifies: One frame; sw1's bridge is one hop. Function names are from Linux 6.8's drivers/net/veth.c.
scene:
  type: ladder
  from: "Linux v6.8 drivers/net/veth.c (veth_xmit, veth_xdp_rx, veth_xdp_rcv_skb)"
  parties: [{lab: "lab: ip_send_skb"}, {sw: "sw1 port (veth peer)"}, {drv: "n1 eth1: veth driver"}, {prog: xdp_drop_9999}]
simulate:
  - caption: lab sends the datagram as an sk_buff; sw1's bridge forwards it out of the port whose veth peer is n1's eth1.
    send: [{from: lab, to: sw, label: "sk_buff"}, {from: sw, to: drv, label: "veth_xmit"}]
  - caption: With XDP on eth1, veth_xmit doesn't hand the sk_buff to the stack; veth_xdp_rx puts it on eth1's ring for the driver's own receive loop.
    mark: {drv: {text: "xdp ring", tone: info}}
  - caption: In its receive loop the driver copies the frame into a new sk_buff it can run XDP on (veth_convert_skb_to_xdp_buff) and frees the original with consume_skb().
    mark: {drv: {text: "copy, consume_skb", tone: info}}
  - caption: veth_xdp_rcv_skb runs the program on the copy, and the program returns XDP_DROP.
    send: [{from: drv, to: prog, label: "run"}, {from: prog, to: drv, label: "XDP_DROP"}]
  - caption: The driver counts it (xdp_drops) and frees the copy with kfree_skb(), reason NOT_SPECIFIED. Nothing above the driver sees it.
    mark: {drv: {text: "kfree_skb", tone: bad}}
```

For example, from one run, with 3 datagrams a second for a while:

```text
     18 skb_free_head skb_release_data
      9 skb_release_head_state kfree_skb_reason
      9 skb_release_head_state consume_skb
      9 skb_release_data kfree_skb_reason
      9 skb_release_data consume_skb
      9 kfree_skbmem kfree_skb_reason
      9 kfree_skbmem consume_skb
      9 kfree_skb_reason(SKB_DROP_REASON_NOT_SPECIFIED) veth_xdp_rcv_skb[veth]
      9 consume_skb veth_convert_skb_to_xdp_buff[veth]
```

and the first lines one datagram left in n1's namespace, after the lines of its way through lab and sw1:

```text
0xffff8e1692ef3800 1   <empty>:2865355  4026532534 0             20561       0x0800 1500  142   192.168.10.20:43640->192.168.10.10:9999(udp) eth_type_trans                 __dev_forward_skb2
0xffff8e1692ef3800 1   <empty>:2865355  4026534539 0           eth1:20560    0x0800 1500  142   192.168.10.20:43640->192.168.10.10:9999(udp) consume_skb                    veth_convert_skb_to_xdp_buff[veth]
0xffff8e1692ef3800 1   <empty>:2865355  4026534539 0           eth1:20560    0x0800 1500  142   192.168.10.20:43640->192.168.10.10:9999(udp) skb_release_head_state         consume_skb
0xffff8e1692ef3800 1   <empty>:2865355  4026534539 0           eth1:20560    0x0800 1500  142   192.168.10.20:43640->192.168.10.10:9999(udp) skb_release_data               consume_skb
0xffff8e1692ef3800 1   <empty>:2865355  4026534539 0           eth1:20560    0x0800 1500  142   192.168.10.20:43640->192.168.10.10:9999(udp) skb_free_head                  skb_release_data
0xffff8e1692ef3800 1   <empty>:2865355  4026534539 0           eth1:20560    0x0800 1500  142   192.168.10.20:43640->192.168.10.10:9999(udp) kfree_skbmem                   consume_skb
```

### What happened

Every datagram the program dropped left two sets of lines in n1's namespace, all called from the veth driver (`[veth]`), and no others. First `consume_skb`, called by `veth_convert_skb_to_xdp_buff`: the driver copied the frame into a new `sk_buff` with the room XDP needs in front of the packet and freed the sender's one. `consume_skb` is the kernel's call for freeing an `sk_buff` that was used, not dropped.

Then `kfree_skb_reason(SKB_DROP_REASON_NOT_SPECIFIED)`, called by `veth_xdp_rcv_skb`, the function that ran the program: the copy, freed as a drop after `XDP_DROP`. The lines under each (`skb_release_head_state`, `skb_release_data`, `skb_free_head`, `kfree_skbmem`) are the freeing itself.

So native XDP on a veth does work on `sk_buff`s: a veth has no hardware ring, and the frames it receives already are `sk_buff`s, built by the sender's kernel. What native mode saves here is the rest of the receive path: none of n1's lines is `__netif_rx`, `__netif_receive_skb`, tc or netfilter. On a physical NIC whose driver supports XDP, the program runs on the receive buffer before any `sk_buff` exists, and that allocation is saved too.

```quiz
question: "In the native trace, consume_skb and then kfree_skb_reason run for each dropped datagram. Why two frees?"
choices:
  - text: "The veth driver copied the frame into a new sk_buff for XDP and freed the original as used; then it freed the copy as a drop"
    correct: true
    why: "consume_skb's caller is veth_convert_skb_to_xdp_buff, kfree_skb_reason's is veth_xdp_rcv_skb."
  - text: "The datagram was dropped twice, once by XDP and once by nftables"
    why: "No n1 line comes from netfilter; both callers are in the veth driver."
  - text: "pwru prints every free twice"
    why: "The two lines have different functions and callers."
```

## Part 5 — Generic mode

**Why.** Generic mode runs where any driver can. Moving the program shows what changes when the kernel's common receive code runs it instead of the driver.

**Task 5.** Detach the program, remove its pin, and load and attach the same object in generic mode.

```bash on:n1
ip link set dev eth1 xdp off
rm /sys/fs/bpf/xdp_drop_9999
bpftool prog load /opt/pyite/ebpf/xdp_drop_9999.o /sys/fs/bpf/xdp_drop_9999 type xdp
ip link set dev eth1 xdpgeneric pinned /sys/fs/bpf/xdp_drop_9999
bpftool net show dev eth1
```

For example, from one run:

```text
xdp:
eth1(10431) generic id 48630

tc:
eth1(10431) tcx/ingress cil_from_netdev prog_id 44370 link_id 2330 
eth1(10431) tcx/egress cil_to_netdev prog_id 44366 link_id 2331 

flow_dissector:

netfilter:
```

### What happened

`bpftool net` now says `generic`. The program and its verdicts are the same; it was loaded again, so it has a new id, 48630 in place of 47963 in this run, and a new, empty `xdp_stats` map.

```show
title: Detach, reattach, and the map that went away
text: Step through what happens to the program and its map when you switch modes.
simplifies: One program and one map; nothing else holds either.
scene:
  type: ladder
  from: "ip-link(8), bpftool-prog(8); Cilium's BPF reference guide (object lifetime and pinning)"
  parties: [{ip: "ip link, bpftool"}, {k: kernel}, {eth1: eth1}]
simulate:
  - caption: xdp off detaches the program, and rm removes its pin. That pin was the last thing holding it, so the kernel frees the program and, with it, xdp_stats.
    send: [{from: ip, to: eth1, label: "xdp off"}, {from: ip, to: k, label: "rm pin"}]
    mark: {k: {text: "old map freed", tone: warn}}
  - caption: bpftool loads the object again and ip link attaches it with xdpgeneric. The kernel makes a new program with a new id and a new map whose counters start at zero.
    send: [{from: ip, to: k, label: "load again"}, {from: ip, to: eth1, label: "attach, generic"}]
    mark: {k: {text: "new id, empty map", tone: info}, eth1: {text: "xdp: generic", tone: info}}
```

```quiz
question: "Right after Task 5, xdp_stats shows 0 for key 1, though you dropped 1000 datagrams in Task 3. Why?"
choices:
  - text: "Detaching freed the old program and its map; the new load made a new map"
    correct: true
    why: "Nothing held the old map once the program was detached and its pin removed, so the kernel freed both."
  - text: "Generic mode doesn't count drops"
    why: "The program counts in both modes; it is the same code."
  - text: "The counters reset every minute"
    why: "Map values stay until a program or a user changes them."
```

## Part 6 — The drop in generic mode

**Why.** Generic mode runs the program in the kernel's common receive code. Trace the same drop again, and compare where it happens.

**Task 6.** Trace UDP 9999 with pwru into `/root/ebpf/pwru-generic.txt`, send the 9999 flood again from lab, and write the drop reason from your trace to `/root/ebpf/xdp-generic-reason`.

```bash on:n1
pwru --output-tuple 'udp dst port 9999' | tee /root/ebpf/pwru-generic.txt
```

```bash on:lab
python3 -c 'import socket; s=socket.socket(socket.AF_INET, socket.SOCK_DGRAM); [s.sendto(b"x" * 100, ("192.168.10.10", 9999)) for _ in range(1000)]'
```

For example, from one run, the header and n1's lines for the last datagram pwru traced:

```text
SKB                CPU PROCESS          NETNS      MARK/x        IFACE       PROTO  MTU   LEN   TUPLE FUNC
…
0xffff8e160c57b600 2   <empty>:3419197  4026532898 0           eth1:10431    0x0800 1500  128   192.168.10.20:48398->192.168.10.10:9999(udp) __netif_rx
0xffff8e160c57b600 2   <empty>:3419197  4026532898 0           eth1:10431    0x0800 1500  128   192.168.10.20:48398->192.168.10.10:9999(udp) netif_rx_internal
0xffff8e160c57b600 2   <empty>:3419197  4026532898 0           eth1:10431    0x0800 1500  128   192.168.10.20:48398->192.168.10.10:9999(udp) enqueue_to_backlog
0xffff8e160c57b600 2   <empty>:3419197  4026532898 0           eth1:10431    0x0800 1500  128   192.168.10.20:48398->192.168.10.10:9999(udp) __netif_receive_skb
0xffff8e160c57b600 2   <empty>:3419197  4026532898 0           eth1:10431    0x0800 1500  128   192.168.10.20:48398->192.168.10.10:9999(udp) __netif_receive_skb_one_core
0xffff8e160c57b600 2   <empty>:3419197  4026532898 0           eth1:10431    0x0800 1500  128   192.168.10.20:48398->192.168.10.10:9999(udp) do_xdp_generic
0xffff8e160c57b600 2   <empty>:3419197  4026532898 0           eth1:10431    0x0800 1500  128   192.168.10.20:48398->192.168.10.10:9999(udp) netif_receive_generic_xdp
0xffff8e160c57b600 2   <empty>:3419197  4026532898 0           eth1:10431    0x0800 1500  128   192.168.10.20:48398->192.168.10.10:9999(udp) pskb_expand_head
0xffff8e160c57b600 2   <empty>:3419197  4026532898 0           eth1:10431    0x0800 1500  128   192.168.10.20:48398->192.168.10.10:9999(udp) skb_free_head
0xffff8e160c57b600 2   <empty>:3419197  4026532898 0           eth1:10431    0x0800 1500  128   192.168.10.20:48398->192.168.10.10:9999(udp) bpf_prog_run_generic_xdp
0xffff8e160c57b600 2   <empty>:3419197  4026532898 0           eth1:10431    0x0800 1500  128   192.168.10.20:48398->192.168.10.10:9999(udp) kfree_skb_reason(SKB_DROP_REASON_NOT_SPECIFIED)
0xffff8e160c57b600 2   <empty>:3419197  4026532898 0           eth1:10431    0x0800 1500  128   192.168.10.20:48398->192.168.10.10:9999(udp) skb_release_head_state
0xffff8e160c57b600 2   <empty>:3419197  4026532898 0           eth1:10431    0x0800 1500  128   192.168.10.20:48398->192.168.10.10:9999(udp) skb_release_data
0xffff8e160c57b600 2   <empty>:3419197  4026532898 0           eth1:10431    0x0800 1500  128   192.168.10.20:48398->192.168.10.10:9999(udp) skb_free_head
0xffff8e160c57b600 2   <empty>:3419197  4026532898 0           eth1:10431    0x0800 1500  128   192.168.10.20:48398->192.168.10.10:9999(udp) kfree_skbmem
2026/12/25 08:39:46 INFO Received signal, exiting program..
2026/12/25 08:39:46 INFO Detaching kprobes...
```

### What happened

On n1 the datagram goes from `__netif_receive_skb_one_core` to `do_xdp_generic`, `netif_receive_generic_xdp` and `bpf_prog_run_generic_xdp`, where the program runs, and is freed on the next line with `kfree_skb_reason`.

In native mode (Part 4) n1's lines were the veth driver's own, `veth_convert_skb_to_xdp_buff` and `veth_xdp_rcv_skb`; here the driver hands the `sk_buff` on as it would with no XDP at all, through `__netif_rx` and the backlog queue, and the program runs in the receive code every interface shares. The drop reason is the same in both modes, and the frames dropped still never reach tc, IP or netfilter.

The reason the kernel recorded is `SKB_DROP_REASON_NOT_SPECIFIED`. On this run's kernel, Linux 6.8, `netif_receive_generic_xdp` frees an `sk_buff` the program dropped with plain `kfree_skb()`, which records no specific reason. The kernel's list of reasons does have `SKB_DROP_REASON_XDP`, "dropped by XDP in input path", but in Linux 6.8 `do_xdp_generic` records it only when an `XDP_REDIRECT` fails, so no line of this run carried it. Read the reason from your own trace: it is what the kernel you run recorded.

```show
title: Native and generic XDP, side by side
text: Step through where the same program runs in each mode.
simplifies: One frame; the driver's receive ring and the generic receive code are each one stage.
stage:
  nodes:
    wire: {at: [40, 140], kind: host, label: "sw1 → eth1"}
    drv: {at: [300, 140], kind: host, label: "veth driver (native)"}
    skb: {at: [560, 140], kind: host, label: "receive code (generic)"}
    up: {at: [820, 140], kind: host, label: "tc, IP, netfilter"}
  links: [wire-drv, drv-skb, skb-up]
simulate:
  - caption: In native mode the veth driver runs the program in its own receive loop, on a copy of the sk_buff. XDP_DROP ends the frame there, and the driver frees it.
    send: [{from: wire, to: drv, label: "UDP 9999", drop: "native XDP_DROP"}]
    ports: {drv:wire: {text: "veth_xdp_rcv_skb", tone: ok}}
  - caption: In generic mode the driver hands the sk_buff on to the kernel's common receive code first.
    send: [{path: [wire, drv, skb], label: "UDP 9999"}]
    ports: {drv:wire: null}
  - caption: The program runs on the sk_buff and returns XDP_DROP; the kernel frees the sk_buff, with the reason NOT_SPECIFIED on Linux 6.8.
    ports: {skb:drv: {text: "kfree_skb_reason", tone: warn}}
```

## Part 7 — Keep the counters: pins and links

**Why.** Every reload in this lab started `xdp_stats` from zero, because the map belonged to the program and went with it. Counters you rely on for evidence should outlive the program that writes them.

**Task 7.** Pin `xdp_stats` as `/sys/fs/bpf/xdp_stats`, then reload the program in generic mode so that it uses the pinned map, and check that the counters carried over.

```bash on:n1
bpftool map show name xdp_stats
bpftool map pin name xdp_stats /sys/fs/bpf/xdp_stats
ip link set dev eth1 xdpgeneric off
rm /sys/fs/bpf/xdp_drop_9999
bpftool map show pinned /sys/fs/bpf/xdp_stats
bpftool prog load /opt/pyite/ebpf/xdp_drop_9999.o /sys/fs/bpf/xdp_drop_9999 type xdp map name xdp_stats pinned /sys/fs/bpf/xdp_stats
ip link set dev eth1 xdpgeneric pinned /sys/fs/bpf/xdp_drop_9999
bpftool prog show name xdp_drop_9999
bpftool map dump pinned /sys/fs/bpf/xdp_stats | jq -c '.[] | {key, total: ([.values[].value] | add)}'
```

| Piece | Does |
|---|---|
| `map pin name xdp_stats /sys/fs/bpf/xdp_stats` | gives the map a file name: a pin, a holder of its own |
| `xdpgeneric off`, `rm` | detach the program and remove its pin, so nothing holds the program any more; the kernel frees it, but not the map, which the new pin still holds |
| `map name xdp_stats pinned /sys/fs/bpf/xdp_stats` | when libbpf creates the object's maps, use the pinned map for the one named `xdp_stats` instead of making a new one |
| `jq -c '.[] \| {key, total: …}'` | adds up each key's per-processor values, one line per key |

For example, from one run, before the reload (`map show`, then the totals), after it, and after 100 more datagrams to 9999 from lab:

```text
94295: percpu_array  name xdp_stats  flags 0x0
	key 4B  value 8B  max_entries 2  memlock 592B
	btf_id 218109
```

```text
{"key":0,"total":6}
{"key":1,"total":1000}
```

```text
235397: xdp  name xdp_drop_9999  tag 832bd9ebd5b320d0  gpl
	loaded_at 2026-12-25T22:34:58+0000  uid 0
	xlated 624B  jited 584B  memlock 4096B  map_ids 94295
	btf_id 218169
```

```text
{"key":0,"total":8}
{"key":1,"total":1100}
```

### What happened

The program is new: id 235397, loaded at 22:34:58, after the old one was freed. Its map is not: `map_ids 94295` is the id `map show` printed before the reload, and the drop counter went on from 1000 to 1100 instead of starting at 0. The pin kept the map alive while no program used it, and `map name … pinned …` handed that same map to the new load.

`bpftool prog loadall` does the pinning in one step for an object's every program and map: in the same run, `bpftool prog loadall /opt/pyite/ebpf/xdp_drop_9999.o /sys/fs/bpf/trial pinmaps /sys/fs/bpf/trial/maps` left `/sys/fs/bpf/trial/xdp_drop_9999` and `/sys/fs/bpf/trial/maps/xdp_stats`, each program and map pinned under its own name. The port filters of `ebpf-troubleshooting` are loaded that way.

The XDP program here is held by its netlink attachment and its pin. Cilium's programs on the same eth1 are held differently: `bpftool net show` prints `link_id` beside each, and `bpftool link show` lists those links (`ebpf-observe-read`, Part 2). Each is a BPF link, pinned by Cilium under `/sys/fs/bpf/cilium/devices/eth1/links`; the link holds the program on the hook, and the pin holds the link.

```show
title: A reload that keeps the map
text: Step through pinning xdp_stats, reloading the program, and the map the new program gets.
simplifies: One program and one map; the per-processor copies are one value.
scene:
  type: ladder
  from: "bpftool-map(8), bpftool-prog(8); this lab's run 20261225-123949-cur-k8s-ebpf"
  parties: [{bt: "bpftool, ip link"}, {k: kernel}, {fs: "/sys/fs/bpf"}]
simulate:
  - caption: bpftool pins map 94295 as /sys/fs/bpf/xdp_stats. The map now has two holders, the program and the pin.
    send: [{from: bt, to: fs, label: "pin xdp_stats"}]
    mark: {fs: {text: "xdp_stats pinned", tone: info}}
  - caption: Detaching the program and removing its pin free the old program. The map stays, held by its pin, with key 1 at 1000.
    send: [{from: bt, to: k, label: "xdp off, rm pin"}]
    mark: {k: {text: "map 94295 kept", tone: ok}}
  - caption: The new load names the pinned map for xdp_stats, so libbpf creates no new map. The new program, 235397, uses map 94295.
    send: [{from: bt, to: k, label: "load, map … pinned"}]
    mark: {k: {text: "prog 235397, map 94295", tone: ok}}
  - caption: 100 more datagrams to 9999 raise key 1 to 1100. The counters outlived the program that wrote them.
    mark: {k: {text: "1000 → 1100", tone: ok}}
```

```quiz
question: "After the reload in Task 7, which bpftool line proves the new program writes to the old map?"
choices:
  - text: "map_ids in bpftool prog show for the new program, which names the id the pinned map had before the reload"
    correct: true
    why: "A new map would have a new id; map_ids 94295 is the pinned map's id, and the counter went on from 1000."
  - text: "The program's new id"
    why: "The program id changes on every load, whatever map it gets."
  - text: "The tag, which is the same as before"
    why: "The tag is a hash of the instructions; the same object always has the same tag, with any map."
```

## Security lens

- An XDP program sees and can drop or rewrite every frame on its interface before any firewall. Notice it: `bpftool net show` and `ip -d link` list XDP programs. Stop it: only root can attach one; keep root off nodes.
- A program with a bug in its bounds checks would not load: the verifier refuses it. A program with wrong logic loads fine. Notice it: read the source and the counters before trusting it. Stop it: review XDP programs like firewall rules.
- Detaching a program nothing else holds frees it and its map: an attacker who detaches and reattaches resets your counters. Notice it: a program id that changed in `bpftool net`. Stop it: pin maps you rely on for evidence, as in Part 7, and watch the pin's map id.

## Summary

- You read a verifier refusal from the bottom up. A program that reads through a map lookup's result without testing it is refused, and nothing is loaded, pinned or attached.
- Loading puts the program in the kernel. Attaching it to eth1 makes it run on every received frame.
- You sent two floods. The one XDP dropped never reached nftables; the other went through the driver, Cilium's tc program and routing before nftables dropped it.
- A per-processor map keeps one value for each processor, so a total is the sum of the copies.
- On a veth, native XDP works on a packet structure the sender's kernel already built, or on a copy of it. What it saves there is the rest of the receive path.
- Generic mode runs the same program later, in the receive code every interface shares, so any driver can use it. What it drops still never reaches tc, routing or netfilter.
- A new load makes a new, empty map unless you give it an existing one. You pinned the map, and its counters survived the reload.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Native mode | The network driver itself runs the XDP program | Concepts for this lab |
| Generic mode | The kernel's common receive code runs the XDP program, slower but with any driver | Concepts for this lab |
| Per-CPU array | A map with a separate copy of each value for each processor | Concepts for this lab |
| Verifier log | The verifier's path through the program, ending in the refusal's reason or the count of instructions processed | Concepts for this lab |
| Pin | A file in the BPF file system that holds a program or map | Concepts for this lab |
| libbpf | The kernel project's library for loading eBPF objects | Concepts for this lab |
| Map value or null | The type the verifier gives a lookup's result until the program tests it | Part 1 — The verifier says no |
| Driver counters | The veth driver's own statistics, which count XDP packets and drops | Part 3 — XDP against nftables |

## Verify

```console
labctl check ebpf-observe-xdp
```

## Further consideration

1. The program drops one fixed port. How would you make the port list changeable without loading the program again?
2. XDP sees only received frames. Where would you put a program that limits what n1 itself sends?

## Reference

- [ip-link(8)](https://man7.org/linux/man-pages/man8/ip-link.8.html): `xdp`, `xdpgeneric`, `xdpdrv`, `pinned`, `object`, `section`, `off` (Concepts, Parts 2, 5, 7)
- [bpftool-prog(8)](https://github.com/libbpf/bpftool/blob/main/docs/bpftool-prog.rst): `prog load` with a pin path and `type`, `-d` for libbpf's and the verifier's log (Concepts, Parts 1, 2, 5, 7)
- [Cilium: program types (BPF reference guide)](https://docs.cilium.io/en/stable/reference-guides/bpf/progtypes/): XDP before the `sk_buff`, its verdicts, native, offloaded and generic modes (Concepts, Parts 3–6)
- [bpftool-net(8)](https://github.com/libbpf/bpftool/blob/main/docs/bpftool-net.rst) and [bpftool-map(8)](https://github.com/libbpf/bpftool/blob/main/docs/bpftool-map.rst): `net show`, `map dump` (Parts 2, 3, 5, 7)
- [Linux kernel: BPF_MAP_TYPE_ARRAY and BPF_MAP_TYPE_PERCPU_ARRAY](https://docs.kernel.org/bpf/map_array.html): one value per processor, summed by the reader (Concepts)
- [Linux v6.8 `drivers/net/veth.c`](https://github.com/torvalds/linux/blob/v6.8/drivers/net/veth.c): veth's native XDP and its XDP statistics (Concepts, Parts 3, 4)
- [Linux v6.8 `include/net/dropreason-core.h`](https://github.com/torvalds/linux/blob/v6.8/include/net/dropreason-core.h): `SKB_DROP_REASON_NOT_SPECIFIED` and `SKB_DROP_REASON_XDP`, "dropped by XDP in input path" (Parts 4, 6)
- [Linux v6.8 `net/core/dev.c`](https://github.com/torvalds/linux/blob/v6.8/net/core/dev.c): `do_xdp_generic`, `netif_receive_generic_xdp` and `bpf_prog_run_generic_xdp`, the generic XDP path; `XDP_DROP` ends in `kfree_skb()`, `SKB_DROP_REASON_XDP` only after a failed redirect (Part 6)
- [Kernel Newbies: Linux 4.8](https://kernelnewbies.org/Linux_4.8), §1.2: XDP released 2 October 2016; processing before socket-buffer allocation; not kernel bypass (Introduction)
- Toke Høiland-Jørgensen, Jesper Dangaard Brouer, Daniel Borkmann, John Fastabend, Tom Herbert, David Ahern and David Miller, [The eXpress Data Path: Fast Programmable Packet Processing in the Operating System Kernel](https://github.com/tohojo/xdp-paper/blob/master/xdp-the-express-data-path.pdf), CoNEXT '18, December 2018, [doi:10.1145/3281411.3281443](https://doi.org/10.1145/3281411.3281443): §1 inline denial-of-service protection as a deployment scenario; §6.1 the conservative verifier and its error messages; §6.3 driver support and generic XDP (Introduction, Concepts)
- [Cilium: eBPF datapath introduction](https://docs.cilium.io/en/stable/network/ebpf/intro/): the prefilter object, an XDP program with address-range maps that drops or passes traffic early (Introduction)
- [ethtool(8)](https://man7.org/linux/man-pages/man8/ethtool.8.html): `-S` (Part 3)
