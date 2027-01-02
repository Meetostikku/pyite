# Count with prepared bpftrace scripts

## Introduction

**Where this starts.** `ebpf-primer` told how eBPF grew from a packet filter into programs the kernel runs at its hooks, and `ebpf-observe-pwru` used tracing hooks to follow one packet at a time. On a busy node the questions are about many events at once. This lab uses a tool that turns a few lines of script into eBPF programs that count them.

**The problem bpftrace solves.** Brendan Gregg described why bpftrace was needed: the BPF Compiler Collection (BPF being the Berkeley Packet Filter), the front end he had used to rewrite his tracing tools, is powerful but laborious to program, and bpftrace adds a high-level language for one-liners and short scripts ([Gregg, 2018](https://www.brendangregg.com/blog/2018-10-08/dtrace-for-linux-2018.html)).

Its README names its models: awk, C, and the earlier tracers DTrace and SystemTap ([bpftrace README](https://github.com/bpftrace/bpftrace)). It shows in a script's shape, as in awk: where to run, an optional filter, an action in braces.

**Where it came from.** Alastair Robertson made bpftrace's first commit on 11 December 2016 ([bpftrace's first commit](https://github.com/bpftrace/bpftrace/commit/aaf4acf2fd68d9439db6c31b3c4ff2ffc1bef8c3)). Its repository went public in October 2018, when Brendan Gregg wrote the account this lab cites ([Gregg, 2018](https://www.brendangregg.com/blog/2018-10-08/dtrace-for-linux-2018.html)).

**Where this lab fits.** This is the third of four labs in the series *eBPF on a Cilium node*, after `ebpf-observe-read` and `ebpf-observe-pwru`, on the same node. Here you read and run prepared scripts that count drops by reason, count retransmits and time a kernel function, and check each number against a counter you already trust. Next, `ebpf-observe-xdp` attaches a program of your own at the driver hook.

## Before you start

- `ebpf-observe-pwru` traced single packets to their drop reasons. This lab counts events over time instead, and uses the same drop reasons.
- `tcp-primer` (recommended) explains retransmission; this lab only counts retransmits.

This lab explains again everything it uses.

## Scenario

pwru answers "where did this packet go?". The next questions on a busy node are about many packets: how many drops, for which reasons, which connections retransmit, how long a kernel function takes. bpftrace answers them with short scripts. Three are prepared in `/root/bt/` on n1 and lab. In this lab you read each script, run it against traffic you know, and check its numbers against counters you already trust.

| Node | Role | Address |
|---|---|---|
| `n1` | k3s with Cilium; iperf3 server on Transmission Control Protocol (TCP) port 5201; nftables rule `udp-9997` drops User Datagram Protocol (UDP) port 9997 | `192.168.10.10/24` eth1 |
| `lab` | traffic source | `192.168.10.20/24` eth1 |

## Concepts for this lab

**bpftrace.** A tracing language for eBPF (Apache-2.0; the v0.27.1 release binary here). You write a few lines; bpftrace compiles them into eBPF programs inside its own process, loads them, attaches them, reads their maps and prints the result when it exits. Nothing is compiled by you: the scripts are prepared, and you read them.

**Why count in the kernel.** Gregg's example is a leak hunt: with DTrace this required dumping all stacks to a file and post-processing them, with much higher overhead, while bpftrace saves the stack on allocation and deletes it on free, all in the kernel, which filters out the potentially millions of objects allocated and freed quickly.

The count and histogram functions in this lab work the same way: the kernel keeps a running total, and bpftrace prints only the summary at the end. The trade-off is that you see the summary, not each event, so a question about one particular packet is a job for pwru instead.

**A script's parts.** Each block is `probe /filter/ { action }`:

| Part | Here | Meaning |
|---|---|---|
| probe | `tracepoint:skb:kfree_skb`, `kprobe:tcp_sendmsg`, `interval:s:10` | where the block runs: a tracepoint the kernel declares, a kernel function's entry (`kprobe`) or return (`kretprobe`), or a timer |
| filter | `/comm == "iperf3"/` | run the action only when this is true |
| `args->…` | `args->reason`, `args->daddr` | a tracepoint's fields, by name |
| maps | `@drops[…] = count()` | a bpftrace map, kept in an eBPF map: `count()` adds one per event, `hist()` builds a power-of-two histogram; all maps print when the script exits |
| built-ins | `comm`, `curtask`, `nsecs`, `ntop()` | the calling program's name, the kernel's record of the calling thread, a timestamp in nanoseconds, an address as text |

**Why tracepoints first.** A tracepoint is a stable, named point the kernel developers placed on purpose, with named fields. A kprobe attaches to whatever function exists in this kernel build; it works, but a function can be renamed or inlined in another version.

## Part 1 — Drops by reason

**Why.** A node drops packets for many reasons all the time. Counting them by reason shows which reason is growing.

```bash on:n1
cat /root/bt/drops.bt
```

The script counts every `skb:kfree_skb` event into `@drops`, keyed by the drop reason, and exits after 10 seconds.

**Predict.** lab will send exactly 200 datagrams to UDP 9997. Which reason's count will be at least 200?

**Task 1.** Run the script, saving what it prints, while lab sends the burst.

```bash on:n1
bpftrace /root/bt/drops.bt | tee /root/ebpf/drops.txt
```

```bash on:lab
python3 -c 'import socket; s=socket.socket(socket.AF_INET, socket.SOCK_DGRAM); [s.sendto(b"x" * 100, ("192.168.10.10", 9997)) for _ in range(200)]'
```

The one-liner opens a UDP socket and sends 200 datagrams of 100 bytes to 192.168.10.10 port 9997; the **Test** button "Burst" does the same. Then compare with the nftables counter:

```bash on:n1
nft list chain inet lab input
```

For example, from one run, what drops.bt printed and the chain after it:

```text
Attached 2 probes


@drops[SKB_DROP_REASON_TCP_OLD_SEQUENCE]: 1
@drops[SKB_DROP_REASON_NEIGH_FAILED]: 2
@drops[SKB_DROP_REASON_SOCKET_CLOSE]: 4
@drops[SKB_DROP_REASON_UNHANDLED_PROTO]: 5
@drops[SKB_DROP_REASON_QDISC_DROP]: 12
@drops[SKB_DROP_REASON_NETFILTER_DROP]: 200
@drops[SKB_DROP_REASON_NOT_SPECIFIED]: 323
@drops[SKB_DROP_REASON_QUEUE_PURGE]: 348
```

```text
table inet lab {
	chain input {
		type filter hook input priority filter; policy accept;
		ip saddr 192.168.10.20 tcp dport 8081 counter packets 4 bytes 240 drop comment "web-8081"
		udp dport 9997 counter packets 200 bytes 25600 drop comment "udp-9997"
		udp dport 9998 counter packets 0 bytes 0 drop comment "udp-9998"
		udp dport 9999 counter packets 0 bytes 0 accept comment "udp-9999-seen"
	}
}
```

### What happened

The key `SKB_DROP_REASON_NETFILTER_DROP` holds at least 200: the burst, plus any other netfilter drops in those ten seconds. In this run it held exactly 200, and the counter of rule `udp-9997` rose from 0 to 200.

bpftrace printed the reasons by name; if it prints one as a number, the kernel's type information names it: `bpftool btf dump file /sys/kernel/btf/vmlinux | grep NETFILTER_DROP` prints each name with its value (`val=11` on the lab's kernel).

The other keys are background drops, and not only n1's: the tracepoint fires for every network namespace on the kernel the lab's nodes share, so `SKB_DROP_REASON_QUEUE_PURGE` (348) and `SKB_DROP_REASON_NOT_SPECIFIED` (323) count the whole machine.

```show
title: drops.bt counts the burst
text: Step through the 200 datagrams reaching n1 and the script counting each drop.
simulate:
  - caption: lab sends 200 UDP datagrams to n1 port 9997 through sw1.
    send: [{path: [lab, sw1, n1], label: "200 × UDP 9997"}]
  - caption: On n1, nftables rule udp-9997 drops each one, and the kernel frees it with SKB_DROP_REASON_NETFILTER_DROP. The skb:kfree_skb tracepoint fires 200 times, and drops.bt adds each to its count for that reason.
    ports: {n1:eth1: {text: "NETFILTER_DROP ≥ 200", tone: warn}}
```

```quiz
question: "drops.bt shows NETFILTER_DROP at 230 while the nftables rule's counter rose by 200. Is one of them wrong?"
choices:
  - text: "No: the tracepoint counts every netfilter drop on the node in those 10 seconds, the rule only its own"
    correct: true
    why: "The script keys by reason, not by rule, so drops by other rules or chains add to the same key."
  - text: "Yes: bpftrace counts each packet twice"
    why: "kfree_skb fires once per freed packet."
  - text: "Yes: the nftables counter misses packets"
    why: "The rule's counter counts every packet the rule matched."
```

## Part 2 — Retransmits per destination

**Why.** Retransmits are the first sign of loss on a path. Counting them per destination says which peer the problem is with.

```bash on:lab
cat /root/bt/retrans.bt
```

The `tcp:tcp_retransmit_skb` tracepoint fires each time TCP sends a segment again; the script keys the count by destination address and port. Retransmits happen on the sender, so it runs on lab, which sends.

**Task 2.** On lab, drop 10% of eth1's outgoing packets, count retransmits during a 5-second upload to n1's iperf3, then remove the loss.

```bash on:lab
nstat -az TcpRetransSegs
tc qdisc add dev eth1 root netem loss 10%
bpftrace /root/bt/retrans.bt | tee /root/ebpf/retrans.txt &
sleep 3; iperf3 -c 192.168.10.10 -b 20M -t 5; wait
nstat -az TcpRetransSegs
tc qdisc del dev eth1 root
```

| Piece | Does |
|---|---|
| `tc qdisc add dev eth1 root netem loss 10%` | puts netem, the network emulator queuing discipline, on eth1's transmit side, losing each packet with a 10% chance |
| `… &`, `wait` | runs the script in the background and waits for it to exit |
| `iperf3 -c 192.168.10.10 -b 20M -t 5` | uploads to n1's iperf3 server for 5 seconds at 20 Mbit/s (`-b`) |
| `nstat -az TcpRetransSegs` | lab's own count of retransmitted segments, as an absolute value (`-a`) rather than the change since nstat last ran, zeros shown (`-z`); once before and once after |
| `tc qdisc del dev eth1 root` | takes netem away |

For example, from one run:

```text
Attached 2 probes
#kernel
TcpRetransSegs                  3                  0.0
Connecting to host 192.168.10.10, port 5201
[  5] local 192.168.10.20 port 47660 connected to 192.168.10.10 port 5201
[ ID] Interval           Transfer     Bitrate         Retr  Cwnd
[  5]   0.00-1.00   sec  2.00 MBytes  16.8 Mbits/sec   68   1.41 KBytes       
[  5]   1.00-2.00   sec  1.38 MBytes  11.5 Mbits/sec  139   1.41 KBytes       
[  5]   2.00-3.00   sec  1.88 MBytes  15.7 Mbits/sec  195   1.41 KBytes       
[  5]   3.00-4.00   sec  2.00 MBytes  16.8 Mbits/sec  155   1.41 KBytes       
[  5]   4.00-5.00   sec  1.25 MBytes  10.5 Mbits/sec   69   1.41 KBytes       
- - - - - - - - - - - - - - - - - - - - - - - - -
[ ID] Interval           Transfer     Bitrate         Retr
[  5]   0.00-5.00   sec  8.50 MBytes  14.3 Mbits/sec  626             sender
[  5]   0.00-5.01   sec  8.25 MBytes  13.8 Mbits/sec                  receiver

iperf Done.


@retrans[10.42.0.171, 4240]: 1
@retrans[10.42.1.186, 4240]: 1
@retrans[192.168.10.10, 5201]: 263
#kernel
TcpRetransSegs                  630                0.0
```

### What happened

`@retrans[192.168.10.10, 5201]` holds the upload's retransmits: 263 in this run. Over the same time `TcpRetransSegs` rose from 3 to 630, and iperf3's own `Retr` column says 626.

The numbers differ because they count different things: the kernel adds a retransmitted `sk_buff`'s number of segments to `TcpRetransSegs`, while the tracepoint fires once per `sk_buff`, and one `sk_buff` can carry several segments. The script adds what the counter can't: which destination.

The two other keys, port 4240, are retransmits from other network namespaces: the tracepoint fires for every namespace on the kernel the lab's nodes share, as pwru's kprobes did. Without the loss, the same run shows few or none.

```show
title: A lost segment and its retransmit
text: Step through one segment netem drops on lab and TCP sending it again.
simplifies: One lost segment; the segments after it and the timer are left out.
scene:
  type: ladder
  from: "ebpf-observe-bpftrace, lab → n1 iperf3 with netem loss 10%: 20261224-234704-build-k8s-w4"
  parties: [{lab: "lab (sender)"}, {n1: "n1 iperf3"}]
simulate:
  - caption: lab sends a segment; netem on lab's eth1 drops it before it leaves, so n1 never sees it.
    mark: {lab: {text: "lost", tone: bad}}
  - caption: n1 receives the next segments and acknowledges only up to the gap.
    send: [{from: n1, to: lab, label: "ACK (gap)"}]
  - caption: lab sends the missing segment again. The tcp:tcp_retransmit_skb tracepoint fires, and retrans.bt counts one for 192.168.10.10, 5201.
    send: [{from: lab, to: n1, label: "retransmit"}]
    mark: {lab: {text: "+1 @retrans", tone: warn}}
```

## Part 3 — How long a function takes

**Why.** Sometimes the question is not whether, but how long. A kprobe and a kretprobe on the same function measure each call.

```bash on:n1
cat /root/bt/sendmsg_lat.bt
```

At `kprobe:tcp_sendmsg` the script stores the time in `@start` when the calling program is iperf3 (`comm`, the program's name), keyed by `curtask`, the address of the kernel's record for the calling thread; at `kretprobe:tcp_sendmsg` it adds the elapsed microseconds to a histogram, `@usecs`, and deletes the start time.

The filter matters on a lab node: a kprobe fires for every process on the kernel the nodes share, so without it the histogram would mix in other containers' calls. It filters by name, so another iperf3 on the same kernel would be counted too.

**Task 3.** Run it on n1 while n1 sends: iperf3 with `-R` makes the server, n1, the sender.

```bash on:n1
bpftrace /root/bt/sendmsg_lat.bt | tee /root/ebpf/lat.txt
```

```bash on:lab
iperf3 -c 192.168.10.10 -b 20M -R -t 5
```

For example, from one run:

```text
/root/bt/sendmsg_lat.bt:15:25-30: WARNING: Expression of type: uint64 being cast to type: int64. This may cause unexpected results. Use an explicit cast to suppress this warning.
    @usecs = hist((uint64)(nsecs - @start[(uint64)curtask]) / 1000);
                           ~~~~~
/root/bt/sendmsg_lat.bt:15:33-56: WARNING: Expression of type: uint64 being cast to type: int64. This may cause unexpected results. Use an explicit cast to suppress this warning.
    @usecs = hist((uint64)(nsecs - @start[(uint64)curtask]) / 1000);
                                   ~~~~~~~~~~~~~~~~~~~~~~~
/root/bt/sendmsg_lat.bt:16:2-33: WARNING: Return value discarded.
    delete(@start, (uint64)curtask);
    ~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
Attached 3 probes


@usecs:
[16, 32)               2 |@@                                                  |
[32, 64)               3 |@@@                                                 |
[64, 128)              8 |@@@@@@@@@                                           |
[128, 256)             3 |@@@                                                 |
[256, 512)             0 |                                                    |
[512, 1K)             11 |@@@@@@@@@@@@@                                       |
[1K, 2K)              43 |@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@|
[2K, 4K)              26 |@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@                     |
[4K, 8K)              10 |@@@@@@@@@@@@                                        |
[8K, 16K)              3 |@@@                                                 |
[16K, 32K)             2 |@@                                                  |
```

### What happened

Each histogram row is a power-of-two range of microseconds, `[a, b)`, with the number of calls in it and a bar. In this run iperf3 made 111 calls in the 10 seconds; most fall in a few neighboring rows, from 512 to 4K microseconds (about 4 milliseconds), with the most in `[1K, 2K)`, and a few slow calls show as rows further down, up to `[16K, 32K)`. A smaller group sits between 16 and 256 microseconds.

These are this run's numbers on this machine, not a figure for TCP in general.

Read the time as wall-clock time inside the call, not as work. The kretprobe fires when `tcp_sendmsg` returns, and the clock runs while the thread sleeps inside it: when the socket's send buffer is full, `tcp_sendmsg_locked` in `net/ipv4/tcp.c` calls `sk_stream_wait_memory()` and the thread waits there until acknowledgments free space.

So a call of a few milliseconds may be mostly waiting, not processor time; this histogram alone can't tell the two apart. A histogram of time on the processor would need a different tool, such as an off-CPU profile.

Before the histogram, bpftrace printed three warnings about the script itself, and they don't stop it: two about the signed and unsigned types on line 15, and one saying the script does not use the value `delete()` returns. While it runs it prints nothing, until the `interval` probe ends it and bpftrace prints `@usecs`.

```show
title: One call to tcp_sendmsg, timed
text: Step through how the kprobe and the kretprobe measure one call.
simplifies: One thread and one call; the histogram's other rows are left out.
scene:
  type: ladder
  from: "/root/bt/sendmsg_lat.bt (this lab's script)"
  parties: [{iperf: "iperf3 on n1"}, {k: tcp_sendmsg}, {bt: bpftrace maps}]
simulate:
  - caption: iperf3 writes to its socket, and the kernel enters tcp_sendmsg. The program is iperf3, so the kprobe stores the time in @start, keyed by this thread's task (curtask).
    send: [{from: iperf, to: k, label: "write() → tcp_sendmsg"}, {from: k, to: bt, label: "@start[curtask] = nsecs"}]
  - caption: tcp_sendmsg returns. The kretprobe finds this thread's start time, and adds the difference in microseconds to the @usecs histogram.
    send: [{from: k, to: iperf, label: "return"}, {from: k, to: bt, label: "hist(now − start)"}]
    mark: {bt: {text: "+1 in one row", tone: ok}}
  - caption: It deletes @start for this thread, so the next call starts clean. When the script exits, bpftrace prints @usecs.
    mark: {bt: {text: "printed at exit", tone: info}}
```

```quiz
question: "Why does sendmsg_lat.bt key @start by the calling thread (curtask), not keep one global start time?"
choices:
  - text: "Several threads can be inside tcp_sendmsg at once; each return must be matched with its own entry"
    correct: true
    why: "Keyed by the thread's task, a return finds the start time of the same call; one global value would be overwritten by the next entry."
  - text: "bpftrace maps need a key"
    why: "bpftrace allows maps with no key; the key is about matching calls."
  - text: "curtask is the socket's identifier"
    why: "curtask is the kernel's record of the running thread; a socket is not a thread."
```

## Security lens

- bpftrace can read kernel memory and arguments of any function: on a shared node it can read other tenants' data. Notice it: `bpftool prog show` lists its kprobe and tracepoint programs while it runs. Stop it: only administrators get root or `CAP_BPF` and `CAP_PERFMON` on nodes.
- A script left running adds work to every event. Notice it: `ps aux | grep bpftrace`. Stop it: give scripts an `interval` exit, as these do.

## Summary

- bpftrace turns a few lines into eBPF programs, attaches them, and prints their maps when the script exits.
- A script says where to run, an optional filter, and an action. The kernel keeps the running total, so you see a summary and not each event.
- You counted drops by reason and matched the count to a burst of 200 datagrams and to an nftables counter.
- A tracepoint or a kprobe fires for every network namespace on the shared kernel, so a script's totals can hold other nodes' events too.
- You counted retransmits per destination on the sender. Two counters can differ because one counts segments and the other counts packet structures, which can carry several segments.
- You timed a kernel function from its entry and its return. The result is wall-clock time, which includes any time the thread spent waiting.
- Tracepoints are placed and named on purpose. A kprobe attaches to a function that another kernel version may rename or inline.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Probe | Where a script's block runs: a tracepoint, a function's entry or return, or a timer | Concepts for this lab |
| Filter | A condition that must be true for the action to run | Concepts for this lab |
| Tracepoint | A stable, named point the kernel developers placed on purpose, with named fields | Concepts for this lab |
| kprobe and kretprobe | Probes on a kernel function's entry and on its return | Concepts for this lab |
| bpftrace map | A count or histogram kept in an eBPF map and printed when the script exits | Concepts for this lab |
| Drop reason | The kernel's record of why it freed a packet, here the key of the count | Part 1 — Drops by reason |
| netem | The network emulator queuing discipline, used here to lose packets on purpose | Part 2 — Retransmits per destination |
| Power-of-two histogram | Counts of calls in ranges that double in width from row to row | Part 3 — How long a function takes |

## Verify

```console
labctl check ebpf-observe-bpftrace
```

## Further consideration

1. `drops.bt` keys by reason only. What would you add to the key to tell which interface or which namespace dropped the most?
2. A kprobe on `tcp_sendmsg` may not attach on another kernel version. What would you check, and why are tracepoints safer for scripts you keep?

## Reference

- [bpftrace v0.27.1](https://github.com/bpftrace/bpftrace/tree/v0.27.1) and its [manual](https://github.com/bpftrace/bpftrace/blob/v0.27.1/man/adoc/bpftrace.adoc): probes (`tracepoint`, `kprobe`, `kretprobe`, `interval`), filters, `args`, maps, `count()`, `hist()`, `comm`, `curtask`, `nsecs`, `ntop()`, `clear()`, `delete()`, `exit()`; Apache-2.0 (Concepts, Parts 1–3)
- [Linux v6.8 `include/trace/events/skb.h`](https://github.com/torvalds/linux/blob/v6.8/include/trace/events/skb.h): `kfree_skb` and its `reason` field (Part 1)
- [Linux v6.8 `include/trace/events/tcp.h`](https://github.com/torvalds/linux/blob/v6.8/include/trace/events/tcp.h): `tcp_retransmit_skb` and its `daddr` and `dport` fields (Part 2)
- [Linux v6.8 `net/ipv4/tcp.c`](https://github.com/torvalds/linux/blob/v6.8/net/ipv4/tcp.c): `tcp_sendmsg`, `tcp_sendmsg_locked` and its wait in `sk_stream_wait_memory()` (Part 3)
- [Linux v6.8 `net/ipv4/tcp_output.c`](https://github.com/torvalds/linux/blob/v6.8/net/ipv4/tcp_output.c): `__tcp_retransmit_skb` adds `tcp_skb_pcount(skb)` to `TCP_MIB_RETRANSSEGS` and calls `trace_tcp_retransmit_skb` once (Part 2)
- [Linux v6.8 `include/net/dropreason-core.h`](https://github.com/torvalds/linux/blob/v6.8/include/net/dropreason-core.h): the drop reasons (Part 1)
- [Linux kernel: tracepoints](https://docs.kernel.org/trace/tracepoints.html) and [kprobes](https://docs.kernel.org/trace/kprobes.html): what each attaches to (Concepts)
- Brendan Gregg, [bpftrace (DTrace 2.0) for Linux 2018](https://www.brendangregg.com/blog/2018-10-08/dtrace-for-linux-2018.html), October 2018: created by Alastair Robertson; the repository made public; bcc laborious to program; in-kernel aggregation against DTrace's dump-and-post-process (Introduction, Concepts); [bpftrace's first commit](https://github.com/bpftrace/bpftrace/commit/aaf4acf2fd68d9439db6c31b3c4ff2ffc1bef8c3), 11 December 2016 (Introduction); [bpftrace README](https://github.com/bpftrace/bpftrace): the language is inspired by awk, C, DTrace and SystemTap (Introduction)
- [tc-netem(8)](https://man7.org/linux/man-pages/man8/tc-netem.8.html): `loss` (Part 2); [nstat(8)](https://man7.org/linux/man-pages/man8/nstat.8.html): `-a`, `-z` (Part 2); [iperf3](https://software.es.net/iperf/invoking.html): `-c`, `-t`, `-R` (Parts 2, 3)
