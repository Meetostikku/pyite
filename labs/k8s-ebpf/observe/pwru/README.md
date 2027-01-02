# Trace one packet with pwru

## Introduction

**Where this starts.** `ebpf-primer` told how eBPF grew from a packet filter into programs the kernel runs at its hooks, and `ebpf-observe-read` read the ones Cilium attached on a node. Some of those hooks are tracing hooks: they watch the kernel's own functions and change nothing. This lab uses a tool built on them.

**The problem pwru solves.** A capture tool such as tcpdump shows a packet where it is captured, so a packet that vanishes inside the kernel simply stops appearing, with no word of where or why. pwru's own description is the answer to that: tracing network packets in the Linux kernel, with fine-grained introspection of kernel state to help debug connectivity problems ([pwru README](https://github.com/cilium/pwru)). The cost is volume, which is why the filter matters.

**Where it came from.** pwru comes from the Cilium project. pwru's GitHub repository was created on 12 October 2021, and its initial commit, by Martynas Pumputis and signed off by Aditi Ghag, carries an author date of 13 May 2021 ([pwru's first commit](https://github.com/cilium/pwru/commit/bfc95e6e6355dc18064c984839144abc1d098cd3)).

**Where this lab fits.** This is the second of four labs in the series *eBPF on a Cilium node*, after `ebpf-observe-read`, on the same node. Here you follow single packets through n1's kernel, read where each one ended, and then follow a pod's request across Cilium's programs. Next, `ebpf-observe-bpftrace` counts events, such as drops by reason, across all traffic instead of one packet, and `ebpf-observe-xdp` attaches a program of your own.

## Before you start

- `ebpf-observe-read` showed the programs Cilium attached on n1; this lab traces packets through them and through the rest of the kernel.
- `hostnet-linux-stack` followed the receive path stage by stage and read drop counters layer by layer. pwru shows the same path one function at a time.
- Reading one nftables rule: what it matches, its packet counter and its verdict.

This lab explains again everything it uses.

## Scenario

Two connections from `lab` to `n1` die on n1, and nothing on the wire says why: a capture would only show packets going in and nothing coming back. Drops have been planted on n1 for you to find. In this lab you trace each packet through n1's kernel with pwru, read where it was freed and the reason the kernel recorded, and then follow a pod's request across Cilium's tc programs.

| Node | Role | Address |
|---|---|---|
| `n1` | k3s with Cilium; a web page on Transmission Control Protocol (TCP) port 8081 | `192.168.10.10/24` eth1 |
| `lab` | the client for both connections | `192.168.10.20/24` eth1 |

## Concepts for this lab

**pwru.** "packet, where are you?" is an open-source tool from the Cilium project (Apache-2.0, v1.0.12 here). It attaches small tracing programs, kprobes, to the kernel functions that take a packet's `sk_buff`, and prints a line each time a packet that matches your filter enters one. It needs kernel 5.3 or later with BPF Type Format (BTF), which the lab's kernel has. It only observes: no packet is changed.

| Option or argument | Meaning |
|---|---|
| a pcap filter, such as `'src host 192.168.10.20 and tcp dst port 8081'` | which packets to trace, in tcpdump's filter language (`man 7 pcap-filter`) |
| `--output-tuple` | print each packet's addresses and ports (on by default) |
| `--output-caller` | print the function that called the traced one |
| `--filter-track-skb` | keep following a packet once it matched, even after its addresses change (network address translation (NAT), a tunnel) |
| `--filter-trace-tc` | also trace tc eBPF programs, printing each one the packet runs |
| `--filter-netns`, `--filter-ifname` | trace only one network namespace, or one interface in it |

**Drop reasons.** When the kernel drops a packet it frees its `sk_buff` with `kfree_skb_reason()` and records why, as one value of `enum skb_drop_reason` from `include/net/dropreason-core.h`. The `skb:kfree_skb` tracepoint, a named point the kernel's developers placed for tracing tools, carries it, and pwru prints it on the line where the packet is freed.

That record is recent. The patch that introduced the reason, first released in Linux 5.17, added it to the tracepoint so that drop-monitoring tools and eBPF programs could tell why an abnormal packet was freed, not only that it was ([Linux commit c504e5c2f964](https://github.com/torvalds/linux/commit/c504e5c2f9648a1e5c2be01e8c3f59d394192bd3)). On an older kernel the tracepoint carries no reason. Two reasons you meet here:

| Reason | Its comment in the kernel source |
|---|---|
| `SKB_DROP_REASON_NETFILTER_DROP` | "dropped by netfilter" |
| `SKB_DROP_REASON_IP_RPFILTER` | "IP rpfilter validate failed", IP being the Internet Protocol (see `rp_filter` in ip-sysctl) |

<details class="deeper"><summary>Going deeper: who added drop reasons</summary>

Menglong Dong wrote the patch that introduced them, in January 2022 ([Linux commit c504e5c2f964](https://github.com/torvalds/linux/commit/c504e5c2f9648a1e5c2be01e8c3f59d394192bd3)).

</details>

**Reverse-path filtering.** With `rp_filter` set to 1 (strict) on an interface, the kernel checks each arriving packet's source address: would it route a reply to that source out of the same interface? If not, the packet is dropped. Request for Comments (RFC) 3704 describes the idea as a defense against spoofed source addresses.

**Why strict mode can bite.** RFC 3704 calls strict reverse-path forwarding a simple, cheap, fast and dynamic filter in front of an edge network, then names its catch: the test only works where routing is symmetric, where traffic and its replies follow the same path ([RFC 3704 §2.2](https://www.rfc-editor.org/rfc/rfc3704.html#section-2.2)). Where they don't, the check can drop legitimate packets.

Loose mode, the RFC's §2.4, only asks that some route to the source exists, which keeps unrouted sources out but no longer checks the interface.

<details class="deeper"><summary>Going deeper: where RFC 3704 comes from</summary>

RFC 3704 is by Fred Baker and Pekka Savola, and dates from March 2004 ([RFC 3704](https://www.rfc-editor.org/rfc/rfc3704.html)).

</details>

## Part 1 — Read pwru's output

**Why.** pwru prints many lines per packet. Read one simple packet first.

```bash on:n1
pwru --output-tuple 'src host 192.168.10.20 and icmp'
```

Leave it running and ping n1 once from lab:

```bash on:lab
ping -c1 192.168.10.10
```

Stop pwru with Ctrl-C.

For example, from one run (most lines left out; it printed 144 lines of events):

```text
2026/12/25 08:00:45 INFO Listening for events..
SKB                CPU PROCESS          NETNS      MARK/x        IFACE       PROTO  MTU   LEN   TUPLE FUNC
0xffff8e1735a7f800 1   <empty>:3312261  4026532983 0               0         0x0000 1500  84    192.168.10.20:0->192.168.10.10:0(icmp) __ip_local_out
0xffff8e1735a7f800 1   <empty>:3312261  4026532983 0               0         0x0800 1500  84    192.168.10.20:0->192.168.10.10:0(icmp) nf_hook_slow
0xffff8e1735a7f800 1   <empty>:3312261  4026532983 0               0         0x0800 1500  84    192.168.10.20:0->192.168.10.10:0(icmp) ip_output
…
0xffff8e1735a7f800 1   <empty>:3312261  4026532983 0             10433       0x0800 1500  98    192.168.10.20:0->192.168.10.10:0(icmp) dev_hard_start_xmit
0xffff8e1735a7f800 1   <empty>:3312261  4026532983 0             10433       0x0800 1500  98    192.168.10.20:0->192.168.10.10:0(icmp) __dev_forward_skb
0xffff8e1735a7f800 1   <empty>:3312261  4026532983 0             10433       0x0800 1500  98    192.168.10.20:0->192.168.10.10:0(icmp) __dev_forward_skb2
0xffff8e1735a7f800 1   <empty>:3312261  4026532983 0             10433       0x0800 1500  98    192.168.10.20:0->192.168.10.10:0(icmp) skb_scrub_packet
0xffff8e1735a7f800 1   <empty>:3312261  4026532983 0             10433       0x0800 1500  98    192.168.10.20:0->192.168.10.10:0(icmp) eth_type_trans
…
0xffff8e1735a7f800 1   <empty>:3312261  4026532743 0             10434       0x0800 1500  84    192.168.10.20:0->192.168.10.10:0(icmp) __netif_rx
0xffff8e1735a7f800 1   <empty>:3312261  4026532743 0             10434       0x0800 1500  84    192.168.10.20:0->192.168.10.10:0(icmp) netif_rx_internal
0xffff8e1735a7f800 1   <empty>:3312261  4026532743 0             10434       0x0800 1500  84    192.168.10.20:0->192.168.10.10:0(icmp) enqueue_to_backlog
0xffff8e1735a7f800 1   <empty>:3312261  4026532743 0             10434       0x0800 1500  84    192.168.10.20:0->192.168.10.10:0(icmp) __netif_receive_skb
…
0xffff8e1735a7f800 1   <empty>:3312261  4026532898 0           eth1:10431    0x0800 1500  84    192.168.10.20:0->192.168.10.10:0(icmp) __netif_rx
0xffff8e1735a7f800 1   <empty>:3312261  4026532898 0           eth1:10431    0x0800 1500  84    192.168.10.20:0->192.168.10.10:0(icmp) netif_rx_internal
0xffff8e1735a7f800 1   <empty>:3312261  4026532898 0           eth1:10431    0x0800 1500  84    192.168.10.20:0->192.168.10.10:0(icmp) enqueue_to_backlog
0xffff8e1735a7f800 1   <empty>:3312261  4026532898 0           eth1:10431    0x0800 1500  84    192.168.10.20:0->192.168.10.10:0(icmp) __netif_receive_skb
0xffff8e1735a7f800 1   <empty>:3312261  4026532898 0           eth1:10431    0x0800 1500  84    192.168.10.20:0->192.168.10.10:0(icmp) __netif_receive_skb_one_core
0xffff8e1735a7f800 1   <empty>:3312261  4026532898 0           eth1:10431    0x0800 1500  84    192.168.10.20:0->192.168.10.10:0(icmp) packet_rcv
0xffff8e1735a7f800 1   <empty>:3312261  4026532898 0           eth1:10431    0x0800 1500  84    192.168.10.20:0->192.168.10.10:0(icmp) skb_push
0xffff8e1735a7f800 1   <empty>:3312261  4026532898 0           eth1:10431    0x0800 1500  84    192.168.10.20:0->192.168.10.10:0(icmp) kfree_skb_reason(SKB_CONSUMED)
0xffff8e1735a7f800 1   <empty>:3312261  4026532898 0           eth1:10431    0x0800 1500  98    192.168.10.20:0->192.168.10.10:0(icmp) skb_ensure_writable
0xffff8e1735a7f800 1   <empty>:3312261  4026532898 0           eth1:10431    0x0800 1500  98    192.168.10.20:0->192.168.10.10:0(icmp) pskb_expand_head
0xffff8e1735a7f800 1   <empty>:3312261  4026532898 0           eth1:10431    0x0800 1500  98    192.168.10.20:0->192.168.10.10:0(icmp) skb_release_data
0xffff8e1735a7f800 1   <empty>:3312261  4026532898 0           eth1:10431    0x0800 1500  98    192.168.10.20:0->192.168.10.10:0(icmp) skb_headers_offset_update
0xffff8e1735a7f800 1   <empty>:3312261  4026532898 0           eth1:10431    0x0800 1500  84    192.168.10.20:0->192.168.10.10:0(icmp) ip_rcv
0xffff8e1735a7f800 1   <empty>:3312261  4026532898 0           eth1:10431    0x0800 1500  84    192.168.10.20:0->192.168.10.10:0(icmp) ip_rcv_core
0xffff8e1735a7f800 1   <empty>:3312261  4026532898 0           eth1:10431    0x0800 1500  84    192.168.10.20:0->192.168.10.10:0(icmp) nf_hook_slow
0xffff8e1735a7f800 1   <empty>:3312261  4026532898 0           eth1:10431    0x0800 1500  84    192.168.10.20:0->192.168.10.10:0(icmp) nf_ip_checksum
0xffff8e1735a7f800 1   <empty>:3312261  4026532898 0           eth1:10431    0x0800 1500  84    192.168.10.20:0->192.168.10.10:0(icmp) __skb_checksum_complete
0xffff8e1735a7f800 1   <empty>:3312261  4026532898 0           eth1:10431    0x0800 1500  84    192.168.10.20:0->192.168.10.10:0(icmp) ip_route_input_noref
0xffff8e1735a7f800 1   <empty>:3312261  4026532898 0           eth1:10431    0x0800 1500  84    192.168.10.20:0->192.168.10.10:0(icmp) ip_route_input_slow
0xffff8e1735a7f800 1   <empty>:3312261  4026532898 0           eth1:10431    0x0800 1500  84    192.168.10.20:0->192.168.10.10:0(icmp) fib_validate_source
0xffff8e1735a7f800 1   <empty>:3312261  4026532898 0           eth1:10431    0x0800 1500  84    192.168.10.20:0->192.168.10.10:0(icmp) __fib_validate_source
0xffff8e1735a7f800 1   <empty>:3312261  4026532898 0           eth1:10431    0x0800 65536 84    192.168.10.20:0->192.168.10.10:0(icmp) ip_local_deliver
0xffff8e1735a7f800 1   <empty>:3312261  4026532898 0           eth1:10431    0x0800 65536 84    192.168.10.20:0->192.168.10.10:0(icmp) nf_hook_slow
0xffff8e1735a7f800 1   <empty>:3312261  4026532898 0           eth1:10431    0x0800 65536 84    192.168.10.20:0->192.168.10.10:0(icmp) ip_local_deliver_finish
0xffff8e1735a7f800 1   <empty>:3312261  4026532898 0           eth1:10431    0x0800 65536 64    192.168.10.20:0->192.168.10.10:0(icmp) ip_protocol_deliver_rcu
0xffff8e1735a7f800 1   <empty>:3312261  4026532898 0           eth1:10431    0x0800 65536 64    192.168.10.20:0->192.168.10.10:0(icmp) raw_local_deliver
0xffff8e1735a7f800 1   <empty>:3312261  4026532898 0           eth1:10431    0x0800 65536 64    192.168.10.20:0->192.168.10.10:0(icmp) raw_v4_input
0xffff8e1735a7f800 1   <empty>:3312261  4026532898 0           eth1:10431    0x0800 65536 64    192.168.10.20:0->192.168.10.10:0(icmp) icmp_rcv
0xffff8e1735a7f800 1   <empty>:3312261  4026532898 0           eth1:10431    0x0800 65536 56    192.168.10.20:0->192.168.10.10:0(icmp) icmp_echo
0xffff8e1735a7f800 1   <empty>:3312261  4026532898 0           eth1:10431    0x0800 65536 56    192.168.10.20:0->192.168.10.10:0(icmp) icmp_reply
0xffff8e1735a7f800 1   <empty>:3312261  4026532898 0           eth1:10431    0x0800 65536 56    192.168.10.20:0->192.168.10.10:0(icmp) __ip_options_echo
0xffff8e1735a7f800 1   <empty>:3312261  4026532898 0           eth1:10431    0x0800 65536 56    192.168.10.20:0->192.168.10.10:0(icmp) fib_compute_spec_dst
0xffff8e1735a7f800 1   <empty>:3312261  4026532898 0           eth1:10431    0x0800 65536 56    192.168.10.20:0->192.168.10.10:0(icmp) security_skb_classify_flow
0xffff8e1735a7f800 1   <empty>:3312261  4026532898 0           eth1:10431    0x0800 65536 56    192.168.10.20:0->192.168.10.10:0(icmp) consume_skb
0xffff8e1735a7f800 1   <empty>:3312261  4026532898 0           eth1:10431    0x0800 65536 56    192.168.10.20:0->192.168.10.10:0(icmp) skb_release_head_state
0xffff8e1735a7f800 1   <empty>:3312261  4026532898 0           eth1:10431    0x0800 1500  56    192.168.10.20:0->192.168.10.10:0(icmp) skb_release_data
0xffff8e1735a7f800 1   <empty>:3312261  4026532898 0           eth1:10431    0x0800 1500  56    192.168.10.20:0->192.168.10.10:0(icmp) skb_free_head
0xffff8e1735a7f800 1   <empty>:3312261  4026532898 0           eth1:10431    0x0800 1500  56    192.168.10.20:0->192.168.10.10:0(icmp) kfree_skbmem
…
2026/12/25 08:01:29 INFO Received signal, exiting program..
2026/12/25 08:01:29 INFO Detaching kprobes...
```

### What happened

Each line is one kernel function the echo request entered, in order. The columns name the `sk_buff`'s address, the processor, the process that was running, the network namespace, the packet mark, the interface, the protocol, the Maximum Transmission Unit (MTU), the length, the tuple and the function.

The trace doesn't start on n1. The lab's nodes are containers on one kernel, and pwru's kprobes see every network namespace in it, so the first lines are lab sending the request: `__ip_local_out`, `ip_output`, `dev_hard_start_xmit`, in namespace 4026532983 in this run. Then sw1's namespace (4026532743) receives it on one port of its bridge and sends it out of another.

Only the lines with `eth1:10431` in the `IFACE` column are on n1, in namespace 4026532898: pwru prints an interface's name only for its own namespace, and an index alone for the others.

The `sk_buff` address, `0xffff8e1735a7f800`, is the same in all three, because a veth hands the same `sk_buff` to its peer. Lines with another address belong to other `sk_buff`s, such as the copy `arp_solicit` used and the clones that packet sockets received.

On n1, read it as the receive path from `hostnet-linux-stack`: `__netif_rx` and `__netif_receive_skb` take the packet from the veth, then `ip_rcv` (IP receive), routing (`ip_route_input_slow`, `fib_validate_source`), local delivery with netfilter's input hook (`nf_hook_slow` after `ip_local_deliver`), and the Internet Control Message Protocol (ICMP) handler: `icmp_rcv`, `icmp_echo`, `icmp_reply`.

The request ends in `consume_skb`, a normal end, not a drop. Cilium's program at eth1's tcx ingress runs before `ip_rcv` too, but pwru prints tc programs only with `--filter-trace-tc` (Part 4). `--filter-netns` would keep n1's lines only.

```show
title: One packet's path through n1, as pwru lists it
text: Step through the stages pwru's lines fall into for lab's echo request.
simplifies: n1's lines only, grouped by stage; lab's and sw1's lines come first in the capture.
scene:
  type: lanes
  from: "pwru v1.0.12 on n1, lab pings 192.168.10.10 once: 20261224-234704-build-k8s-w4"
  lanes: [{pkt: echo request}]
  slots: [{rx: veth receive}, {tc: "tc / tcx ingress"}, {ip: "ip_rcv, routing"}, {nf: netfilter input}, {loc: "local delivery"}]
simulate:
  - caption: The frame arrives from sw1 on eth1, a veth. The veth hands n1 the same sk_buff lab built, now in n1's namespace.
    pins: {now: rx}
    mark: {pkt.rx: {text: "__netif_receive_skb", tone: info}}
  - caption: Cilium's program on eth1's tcx ingress sees it and passes it on. pwru names it only with --filter-trace-tc; bpftool net show dev eth1 lists it (ebpf-observe-xdp, Part 2).
    pins: {now: tc}
    mark: {pkt.tc: {text: "cil_from_netdev", tone: info}}
  - caption: IP receives it and routes it to this host.
    pins: {now: ip}
    mark: {pkt.ip: {text: "ip_rcv", tone: info}}
  - caption: netfilter's input hook runs nftables; no rule drops ICMP.
    pins: {now: nf}
    mark: {pkt.nf: {text: "nf_hook_slow", tone: ok}}
  - caption: The packet is delivered locally, and ICMP answers it.
    pins: {now: loc}
    mark: {pkt.loc: {text: "icmp_rcv", tone: ok}}
```

```quiz
question: "pwru prints about 140 lines for one ping, and the first column holds more than one address. How do you follow the echo request itself?"
choices:
  - text: "By the sk_buff address column: every line of one packet carries the same address"
    correct: true
    why: "The sk_buff is the packet's structure in the kernel, so its address identifies one packet through the functions it passes; the other addresses are copies and clones."
  - text: "By the CPU column"
    why: "A packet can stay on one processor, and two packets can share it; the processor doesn't identify a packet."
  - text: "By the function name"
    why: "Many packets pass the same functions; the name says where, not which packet."
```

## Part 2 — Where a connection dies

**Why.** lab can't open n1's page on TCP 8081, while lab's ping works. Find where the connection's first packet ends.

**Predict.** Which kernel function will be the last one lab's synchronize (SYN) segment, the connection's first packet, reaches on n1?

**Task 1.** Trace lab's connection to TCP 8081 with the caller shown, keeping the trace in `/root/ebpf/pwru-8081.txt`, open it from lab, and write the drop reason from n1's `kfree_skb_reason` line to `/root/ebpf/drop-reason-8081` and the caller on that line to `/root/ebpf/drop-caller-8081`. The check reads your trace.

```bash on:n1
pwru --output-tuple --output-caller 'src host 192.168.10.20 and tcp dst port 8081' | tee /root/ebpf/pwru-8081.txt
```

`tee` prints what pwru prints and writes a copy to the file, so you can read the trace again with `grep` after you stop pwru.

```bash on:lab
nc -z -w2 192.168.10.10 8081
```

`nc -z` (zero input/output) only opens the connection and closes it; `-w2` gives up after two seconds.

For example, from one run, n1's lines for the first SYN and the end of its retry:

```text
SKB                CPU PROCESS          NETNS      MARK/x        IFACE       PROTO  MTU   LEN   TUPLE FUNC CALLER
…
0xffff8e1603e278e8 1   <empty>:3315305  4026532898 0           eth1:10431    0x0800 1500  60    192.168.10.20:39443->192.168.10.10:8081(tcp) ip_rcv                         __netif_receive_skb_one_core
0xffff8e1603e278e8 1   <empty>:3315305  4026532898 0           eth1:10431    0x0800 1500  60    192.168.10.20:39443->192.168.10.10:8081(tcp) ip_rcv_core                    ip_rcv
0xffff8e1603e278e8 1   <empty>:3315305  4026532898 0           eth1:10431    0x0800 1500  60    192.168.10.20:39443->192.168.10.10:8081(tcp) nf_hook_slow                   ip_rcv
0xffff8e1603e278e8 1   <empty>:3315305  4026532898 0           eth1:10431    0x0800 1500  60    192.168.10.20:39443->192.168.10.10:8081(tcp) nf_checksum                    nf_conntrack_tcp_packet[nf_conntrack]
0xffff8e1603e278e8 1   <empty>:3315305  4026532898 0           eth1:10431    0x0800 1500  60    192.168.10.20:39443->192.168.10.10:8081(tcp) nf_ip_checksum                 nf_checksum
0xffff8e1603e278e8 1   <empty>:3315305  4026532898 0           eth1:10431    0x0800 1500  60    192.168.10.20:39443->192.168.10.10:8081(tcp) __skb_checksum_complete        nf_ip_checksum
0xffff8e1603e278e8 1   <empty>:3315305  4026532898 0           eth1:10431    0x0800 1500  60    192.168.10.20:39443->192.168.10.10:8081(tcp) __inet_lookup_listener         nf_sk_lookup_slow_v4[nf_socket_ipv4]
0xffff8e1603e278e8 1   <empty>:3315305  4026532898 0           eth1:10431    0x0800 1500  60    192.168.10.20:39443->192.168.10.10:8081(tcp) inet_lhash2_lookup             __inet_lookup_listener
0xffff8e1603e278e8 1   <empty>:3315305  4026532898 0           eth1:10431    0x0800 1500  60    192.168.10.20:39443->192.168.10.10:8081(tcp) inet_lhash2_lookup             __inet_lookup_listener
0xffff8e1603e278e8 1   <empty>:3315305  4026532898 0           eth1:10431    0x0800 1500  60    192.168.10.20:39443->192.168.10.10:8081(tcp) tcp_v4_early_demux             ip_rcv_finish_core.isra.0
0xffff8e1603e278e8 1   <empty>:3315305  4026532898 0           eth1:10431    0x0800 1500  60    192.168.10.20:39443->192.168.10.10:8081(tcp) ip_route_input_noref           ip_rcv_finish_core.isra.0
0xffff8e1603e278e8 1   <empty>:3315305  4026532898 0           eth1:10431    0x0800 1500  60    192.168.10.20:39443->192.168.10.10:8081(tcp) ip_route_input_slow            ip_route_input_noref
0xffff8e1603e278e8 1   <empty>:3315305  4026532898 0           eth1:10431    0x0800 1500  60    192.168.10.20:39443->192.168.10.10:8081(tcp) fib_validate_source            ip_route_input_slow
0xffff8e1603e278e8 1   <empty>:3315305  4026532898 0           eth1:10431    0x0800 1500  60    192.168.10.20:39443->192.168.10.10:8081(tcp) __fib_validate_source          fib_validate_source
0xffff8e1603e278e8 1   <empty>:3315305  4026532898 0           eth1:10431    0x0800 65536 60    192.168.10.20:39443->192.168.10.10:8081(tcp) ip_local_deliver               ip_rcv
0xffff8e1603e278e8 1   <empty>:3315305  4026532898 0           eth1:10431    0x0800 65536 60    192.168.10.20:39443->192.168.10.10:8081(tcp) nf_hook_slow                   ip_local_deliver
0xffff8e1603e278e8 1   <empty>:3315305  4026532898 0           eth1:10431    0x0800 65536 60    192.168.10.20:39443->192.168.10.10:8081(tcp) kfree_skb_reason(SKB_DROP_REASON_NETFILTER_DROP) nft_do_chain[nf_tables]
0xffff8e1603e278e8 1   <empty>:3315305  4026532898 0           eth1:10431    0x0800 65536 60    192.168.10.20:39443->192.168.10.10:8081(tcp) skb_release_head_state                           kfree_skb_reason
0xffff8e1603e278e8 1   <empty>:3315305  4026532898 0           eth1:10431    0x0800 1500  60    192.168.10.20:39443->192.168.10.10:8081(tcp) skb_release_data                                 kfree_skb_reason
0xffff8e1603e278e8 1   <empty>:3315305  4026532898 0           eth1:10431    0x0800 1500  60    192.168.10.20:39443->192.168.10.10:8081(tcp) kfree_skbmem                                     kfree_skb_reason
…
0xffff8e1603e278e8 1   <empty>:25       4026532898 0           eth1:10431    0x0800 65536 60    192.168.10.20:39443->192.168.10.10:8081(tcp) ip_local_deliver                                 ip_rcv
0xffff8e1603e278e8 1   <empty>:25       4026532898 0           eth1:10431    0x0800 65536 60    192.168.10.20:39443->192.168.10.10:8081(tcp) nf_hook_slow                                     ip_local_deliver
0xffff8e1603e278e8 1   <empty>:25       4026532898 0           eth1:10431    0x0800 65536 60    192.168.10.20:39443->192.168.10.10:8081(tcp) kfree_skb_reason(SKB_DROP_REASON_NETFILTER_DROP) nft_do_chain[nf_tables]
0xffff8e1603e278e8 1   <empty>:25       4026532898 0           eth1:10431    0x0800 65536 60    192.168.10.20:39443->192.168.10.10:8081(tcp) skb_release_head_state                           kfree_skb_reason
0xffff8e1603e278e8 1   <empty>:25       4026532898 0           eth1:10431    0x0800 1500  60    192.168.10.20:39443->192.168.10.10:8081(tcp) skb_release_data                                 kfree_skb_reason
0xffff8e1603e278e8 1   <empty>:25       4026532898 0           eth1:10431    0x0800 1500  60    192.168.10.20:39443->192.168.10.10:8081(tcp) kfree_skbmem                                     kfree_skb_reason
2026/12/25 08:02:34 INFO Received signal, exiting program..
2026/12/25 08:02:34 INFO Detaching kprobes...
```

### What happened

The SYN goes the same way as the ping until netfilter's input hook, `nf_hook_slow` called from `ip_local_deliver`. On the next line the packet is freed with `kfree_skb_reason`, reason `SKB_DROP_REASON_NETFILTER_DROP`, and the caller column names `nft_do_chain[nf_tables]`: `nft_do_chain`, the function that runs an nftables chain's rules, in the kernel module `nf_tables`. lab sends the SYN again, and the retry ends the same way. Now you know where to look: the nftables rules on n1.

```bash on:n1
nft list chain inet lab input
```

```text
table inet lab {
	chain input {
		type filter hook input priority filter; policy accept;
		ip saddr 192.168.10.20 tcp dport 8081 counter packets 2 bytes 120 drop comment "web-8081"
		udp dport 9997 counter packets 0 bytes 0 drop comment "udp-9997"
		udp dport 9998 counter packets 0 bytes 0 drop comment "udp-9998"
		udp dport 9999 counter packets 0 bytes 0 accept comment "udp-9999-seen"
	}
}
```

The rule `web-8081` drops TCP 8081 from 192.168.10.20, and its counter shows lab's attempts in this run: 2 packets, the first SYN and one retry before `nc` gave up after two seconds.

```show
title: lab's SYN to TCP 8081 dies at netfilter's input hook
text: Step through lab's first packet of the connection, on the lab's own links.
simulate:
  - caption: lab sends a SYN to 192.168.10.10, TCP 8081, through sw1.
    send: [{path: [lab, sw1, n1], label: "SYN :8081"}]
  - caption: On n1 the SYN passes Cilium's tc program on eth1 and IP routing, and reaches netfilter's input hook, where rule web-8081 drops it. The kernel records SKB_DROP_REASON_NETFILTER_DROP.
    ports: {n1:eth1: {text: "NETFILTER_DROP", tone: bad}}
  - caption: lab hears nothing back and sends the SYN again, which ends the same way.
    send: [{path: [lab, sw1, n1], label: "SYN retry", drop: "nftables web-8081"}]
```

## Part 3 — A drop that isn't a firewall

**Why.** Not every drop is a rule someone wrote. Give lab a second address that n1 doesn't route back through eth1, and ping from it.

**Task 2.** Ping n1 from 10.99.0.1, trace it on n1 into `/root/ebpf/pwru-rp.txt`, and write the drop reason from your trace to `/root/ebpf/drop-reason-rp`.

```bash on:lab
ip addr add 10.99.0.1/32 dev eth1
ping -c3 -W1 -I 10.99.0.1 192.168.10.10
```

`-I 10.99.0.1` makes ping use that source address.

```bash on:n1
pwru --output-tuple 'src host 10.99.0.1' | tee /root/ebpf/pwru-rp.txt
ip route get 10.99.0.1
sysctl net.ipv4.conf.eth1.rp_filter net.ipv4.conf.all.rp_filter
```

`ip route get` shows the route n1 would use toward that address; `sysctl` prints both rp_filter values (the kernel uses the larger of `all` and the interface's).

For example, from one run, n1's lines for the first echo request:

```text
SKB                CPU PROCESS          NETNS      MARK/x        IFACE       PROTO  MTU   LEN   TUPLE FUNC
…
0xffff8e173bca4300 3   <empty>:3332681  4026532898 0           eth1:10431    0x0800 1500  84    10.99.0.1:0->192.168.10.10:0(icmp) __netif_rx
0xffff8e173bca4300 3   <empty>:3332681  4026532898 0           eth1:10431    0x0800 1500  84    10.99.0.1:0->192.168.10.10:0(icmp) netif_rx_internal
0xffff8e173bca4300 3   <empty>:3332681  4026532898 0           eth1:10431    0x0800 1500  84    10.99.0.1:0->192.168.10.10:0(icmp) enqueue_to_backlog
0xffff8e173bca4300 3   <empty>:3332681  4026532898 0           eth1:10431    0x0800 1500  84    10.99.0.1:0->192.168.10.10:0(icmp) __netif_receive_skb
0xffff8e173bca4300 3   <empty>:3332681  4026532898 0           eth1:10431    0x0800 1500  84    10.99.0.1:0->192.168.10.10:0(icmp) __netif_receive_skb_one_core
0xffff8e173bca4300 3   <empty>:3332681  4026532898 0           eth1:10431    0x0800 1500  84    10.99.0.1:0->192.168.10.10:0(icmp) packet_rcv
0xffff8e173bca4300 3   <empty>:3332681  4026532898 0           eth1:10431    0x0800 1500  84    10.99.0.1:0->192.168.10.10:0(icmp) skb_push
0xffff8e173bca4300 3   <empty>:3332681  4026532898 0           eth1:10431    0x0800 1500  84    10.99.0.1:0->192.168.10.10:0(icmp) kfree_skb_reason(SKB_CONSUMED)
0xffff8e173bca4300 3   <empty>:3332681  4026532898 0           eth1:10431    0x0800 1500  98    10.99.0.1:0->192.168.10.10:0(icmp) skb_ensure_writable
0xffff8e173bca4300 3   <empty>:3332681  4026532898 0           eth1:10431    0x0800 1500  98    10.99.0.1:0->192.168.10.10:0(icmp) pskb_expand_head
0xffff8e173bca4300 3   <empty>:3332681  4026532898 0           eth1:10431    0x0800 1500  98    10.99.0.1:0->192.168.10.10:0(icmp) skb_release_data
0xffff8e173bca4300 3   <empty>:3332681  4026532898 0           eth1:10431    0x0800 1500  98    10.99.0.1:0->192.168.10.10:0(icmp) skb_headers_offset_update
0xffff8e173bca4300 3   <empty>:3332681  4026532898 0           eth1:10431    0x0800 1500  84    10.99.0.1:0->192.168.10.10:0(icmp) ip_rcv
0xffff8e173bca4300 3   <empty>:3332681  4026532898 0           eth1:10431    0x0800 1500  84    10.99.0.1:0->192.168.10.10:0(icmp) ip_rcv_core
0xffff8e173bca4300 3   <empty>:3332681  4026532898 0           eth1:10431    0x0800 1500  84    10.99.0.1:0->192.168.10.10:0(icmp) nf_hook_slow
0xffff8e173bca4300 3   <empty>:3332681  4026532898 0           eth1:10431    0x0800 1500  84    10.99.0.1:0->192.168.10.10:0(icmp) nf_ip_checksum
0xffff8e173bca4300 3   <empty>:3332681  4026532898 0           eth1:10431    0x0800 1500  84    10.99.0.1:0->192.168.10.10:0(icmp) __skb_checksum_complete
0xffff8e173bca4300 3   <empty>:3332681  4026532898 0           eth1:10431    0x0800 1500  84    10.99.0.1:0->192.168.10.10:0(icmp) ip_route_input_noref
0xffff8e173bca4300 3   <empty>:3332681  4026532898 0           eth1:10431    0x0800 1500  84    10.99.0.1:0->192.168.10.10:0(icmp) ip_route_input_slow
0xffff8e173bca4300 3   <empty>:3332681  4026532898 0           eth1:10431    0x0800 1500  84    10.99.0.1:0->192.168.10.10:0(icmp) fib_validate_source
0xffff8e173bca4300 3   <empty>:3332681  4026532898 0           eth1:10431    0x0800 1500  84    10.99.0.1:0->192.168.10.10:0(icmp) __fib_validate_source
0xffff8e173bca4300 3   <empty>:3332681  4026532898 0           eth1:10431    0x0800 1500  84    10.99.0.1:0->192.168.10.10:0(icmp) ip_handle_martian_source
0xffff8e173bca4300 3   <empty>:3332681  4026532898 0           eth1:10431    0x0800 1500  84    10.99.0.1:0->192.168.10.10:0(icmp) kfree_skb_reason(SKB_DROP_REASON_IP_RPFILTER)
0xffff8e173bca4300 3   <empty>:3332681  4026532898 0           eth1:10431    0x0800 1500  84    10.99.0.1:0->192.168.10.10:0(icmp) skb_release_head_state
0xffff8e173bca4300 3   <empty>:3332681  4026532898 0           eth1:10431    0x0800 1500  84    10.99.0.1:0->192.168.10.10:0(icmp) skb_release_data
0xffff8e173bca4300 3   <empty>:3332681  4026532898 0           eth1:10431    0x0800 1500  84    10.99.0.1:0->192.168.10.10:0(icmp) skb_free_head
0xffff8e173bca4300 3   <empty>:3332681  4026532898 0           eth1:10431    0x0800 1500  84    10.99.0.1:0->192.168.10.10:0(icmp) kfree_skbmem
…
2026/12/25 08:07:39 INFO Received signal, exiting program..
2026/12/25 08:07:39 INFO Detaching kprobes...
```

```text
10.99.0.1 via 172.20.20.1 dev eth0 src 172.20.20.3 uid 0 
    cache 
```

```text
net.ipv4.conf.eth1.rp_filter = 1
net.ipv4.conf.all.rp_filter = 0
```

### What happened

n1 has no route to 10.99.0.1 through eth1; its route to that address is its default route, `via 172.20.20.1 dev eth0`, the management link. `rp_filter` is 1 on eth1 and 0 for `all`, so the kernel uses 1, strict.

During routing (`ip_route_input_slow`, `fib_validate_source`) the packet fails the check: the kernel treats it as a martian source (`ip_handle_martian_source`) and frees it with `SKB_DROP_REASON_IP_RPFILTER`, before netfilter's input hook, so no nftables counter rises.

Each of the three pings ends the same way, and lab's `ping` reports 100% packet loss. The two drop reasons send you to two different places: a ruleset, or a routing table and a sysctl.

```show
title: A ping from 10.99.0.1 fails n1's reverse-path check
text: Step through the spoofed-source ping arriving on eth1 and the check n1 makes.
simulate:
  - caption: lab sends an echo request from 10.99.0.1, an address it added to eth1, to n1.
    send: [{path: [lab, sw1, n1], label: "from 10.99.0.1"}]
  - caption: n1 asks which interface it would use to reply to 10.99.0.1. Its answer is its default route, out of eth0, not eth1, where the packet came in.
    ports: {n1:eth1: {text: "reply via eth0?", tone: warn}}
  - caption: With rp_filter 1 on eth1 the check fails, and the kernel frees the packet with SKB_DROP_REASON_IP_RPFILTER, before netfilter's input hook.
    ports: {n1:eth1: {text: "IP_RPFILTER", tone: bad}}
```

```quiz
question: "A ping from 10.99.0.1 is dropped on n1 with SKB_DROP_REASON_IP_RPFILTER. Which change makes it answer, without touching nftables?"
choices:
  - text: "A route on n1 to 10.99.0.1 through eth1, or rp_filter 2 (loose) on eth1"
    correct: true
    why: "Strict mode wants the reply route on the arrival interface; a route via eth1 satisfies it, and loose mode only asks that some route exists."
  - text: "An nftables rule that accepts ICMP from 10.99.0.1"
    why: "The packet is dropped by the reverse-path check before netfilter's input hook, so no rule there sees it."
  - text: "A larger MTU on eth1"
    why: "The reason names the reverse-path check, not the packet's size."
```

## Part 4 — A pod's request across Cilium

**Why.** On a Cilium node, pod traffic runs through Cilium's eBPF programs before it reaches anything you know from iptables. pwru can print those programs too.

**Task 3.** Trace client's request to Service web with tc tracing on, into `/root/ebpf/pwru-tc.txt`, and write the name of the first Cilium program it meets to `/root/ebpf/first-tc-prog`.

```bash on:n1
ip=$(kubectl -n web get pod client -o jsonpath='{.status.podIP}'); echo "$ip"
pwru --filter-trace-tc --filter-track-skb --output-tuple "host $ip and tcp port 8080" | tee /root/ebpf/pwru-tc.txt
```

Wait until pwru prints `Listening for events..`: it first attaches to every tc program and to about 1,600 kernel functions, which took 24 seconds in one run. Then, in a second terminal on n1:

```bash on:n1
kubectl -n web exec client -- wget -qO- -T 3 http://web.web/
```

The filter names port 8080, not 80: Cilium's connect4 program already rewrote the destination to a pod's port 8080 before the first packet existed (`ebpf-observe-read`).

For example, from one run, where client was 10.42.0.246 and the request went to the web pod 10.42.0.126 (most lines left out):

```text
2026/12/25 08:48:31 INFO Listening for events..
SKB                CPU PROCESS          NETNS      MARK/x        IFACE       PROTO  MTU   LEN   __sk_buff->cb[]                                          TUPLE FUNC
0xffff8e16206f66e8 3   <empty>:3446122  4026534720 0               0         0x0000 1450  60    [0x00000000,0x00000000,0x00000000,0x00000000,0x00000000] 10.42.0.246:43976->10.42.0.126:8080(tcp) ip_local_out
…
0xffff8e16206f66e8 3   <empty>:3446122  4026534720 0            eth0:13      0x0800 1500  74    [0x00000000,0x00000000,0x00000000,0x00000000,0x00000000] 10.42.0.246:43976->10.42.0.126:8080(tcp) eth_type_trans
0xffff8e16206f66e8 3   <empty>:3446122  4026533238 0        ~099c0a4ede51:14 0x0800 1500  60    [0x00000000,0x00000000,0x00000000,0x00000000,0x00000000] 10.42.0.246:43976->10.42.0.126:8080(tcp) __netif_rx
…
0xffff8e16206f66e8 3   <empty>:3446122  4026533238 0        ~099c0a4ede51:14 0x0800 1500  60    [0x00000000,0x00000000,0x00000000,0x00000000,0x00000000] 10.42.0.246:43976->10.42.0.126:8080(tcp) kfree_skb_reason(SKB_CONSUMED)
0xffff8e16206f66e8 3   <empty>:3446122  4026533238 0        ~099c0a4ede51:14 0x0800 1500  74    [0x00000000,0x00000000,0x00000000,0x00000000,0x00000000] 10.42.0.246:43976->10.42.0.126:8080(tcp) bpf_prog_7e8052a537465089_cil_from_container[bpf](tc)
0xffff8e16206f66e8 3   <empty>:3446122  4026533238 35100f00 ~099c0a4ede51:14 0x0800 1500  74    [0x00000000,0x00000009,0x00000000,0x00000000,0x00000000] 10.42.0.246:43976->10.42.0.126:8080(tcp) skb_do_redirect
0xffff8e16206f66e8 3   <empty>:3446122  4026534866 35100f00     eth0:11      0x0800 1500  74    [0x00000000,0x00000009,0x00000000,0x00000000,0x00000000] 10.42.0.246:43976->10.42.0.126:8080(tcp) skb_scrub_packet
0xffff8e16206f66e8 3   <empty>:3446122  4026534866 35100f00     eth0:11      0x0800 1500  60    [0x00000000,0x00000009,0x00000000,0x00000000,0x00000000] 10.42.0.246:43976->10.42.0.126:8080(tcp) ip_rcv
…
0xffff8e16206f66e8 3   <empty>:3446122  4026534866 35100f00     eth0:11      0x0800 65536 40    [0x00000000,0x00000000,0x00000000,0x00000000,0x00000000] 10.42.0.246:43976->10.42.0.126:8080(tcp) tcp_v4_rcv
…
0xffff8e1607dab700 3   <empty>:3446122  4026533238 0        ~368e45a97afb:12 0x0800 1500  60    [0x00000000,0x00000012,0x00000000,0x00000000,0x00000000] 10.42.0.126:8080->10.42.0.246:43976(tcp) kfree_skb_reason(SKB_CONSUMED)
0xffff8e1607dab700 3   <empty>:3446122  4026533238 0        ~368e45a97afb:12 0x0800 1500  74    [0x00000000,0x00000012,0x00000000,0x00000000,0x00000000] 10.42.0.126:8080->10.42.0.246:43976(tcp) bpf_prog_7e8052a537465089_cil_from_container[bpf](tc)
0xffff8e1607dab700 3   <empty>:3446122  4026533238 9f630f00 ~368e45a97afb:12 0x0800 1500  74    [0x00000000,0x00000009,0x00000000,0x00000000,0x00000000] 10.42.0.126:8080->10.42.0.246:43976(tcp) skb_do_redirect
0xffff8e1607dab700 3   <empty>:3446122  4026534720 9f630f00     eth0:13      0x0800 1500  74    [0x00000000,0x00000009,0x00000000,0x00000000,0x00000000] 10.42.0.126:8080->10.42.0.246:43976(tcp) skb_scrub_packet
0xffff8e1607dab700 3   <empty>:3446122  4026534720 9f630f00     eth0:13      0x0800 1500  60    [0x00000000,0x00000009,0x00000000,0x00000000,0x00000000] 10.42.0.126:8080->10.42.0.246:43976(tcp) ip_rcv
…
```

### What happened

The request leaves client's eth0 already addressed to a web pod, 10.42.0.126 port 8080. On n1 it arrives on client's lxc interface (pwru prints the end of its name, `~099c0a4ede51`), and its first tc program is `cil_from_container`: the line names the program by its tag, `7e8052a537465089`, the tag `ebpf-observe-read` read for the same program.

The program ends with `skb_do_redirect`, and the next line is already in the web pod's namespace, on its `eth0`: `ip_rcv`, then `tcp_v4_rcv`. The packet never passes n1's routing or the web pod's lxc interface, and no other Cilium program runs on it.

The web pod's answer, the SYN-ACK, takes the same way back through `cil_from_container` on the web pod's lxc interface. No line shows the ClusterIP.

```show
title: client's request through Cilium's tc programs
text: Step through the tc programs pwru lists for one request from client to a web pod.
simplifies: One request packet; the reply and tail calls inside the program are left out.
stage:
  nodes:
    cl: {at: [40, 140], kind: host, label: "client eth0"}
    la: {at: [430, 140], kind: host, label: "client's lxc…"}
    wb: {at: [820, 140], kind: host, label: "web pod eth0"}
  links: [cl-la, la-wb]
simulate:
  - caption: The request leaves client already addressed to a web pod, port 8080.
    send: [{from: cl, to: la, label: "to pod:8080"}]
  - caption: tcx ingress on client's lxc interface runs cil_from_container, the first Cilium program pwru prints.
    ports: {la:cl: {text: "cil_from_container", tone: ok}}
  - caption: cil_from_container redirects the packet (skb_do_redirect) straight into the web pod's namespace, where ip_rcv on its eth0 takes it. No program runs on the web pod's lxc end.
    send: [{from: la, to: wb, label: "to pod:8080"}]
    ports: {wb:la: {text: "ip_rcv", tone: info}}
```

## Security lens

- pwru and bpftrace need root and attach to many kernel functions: on a production node they are powerful and add work to every packet they match. Notice it: `bpftool prog show` lists their kprobe programs while they run. Stop it: run them only for a fault, with a narrow filter, and stop them after.
- Spoofed sources are what rp_filter is for. Notice it: `nstat -az TcpExtIPReversePathFilter` counts them. Stop it: keep strict mode where routing is symmetric.
- A drop with no log is hard to see from outside. Notice it: drop reasons are counted whether or not a rule logs; a short `bpftrace` on `skb:kfree_skb` (next lab) counts them by reason.

## Summary

- pwru prints one line for each kernel function a matching packet enters. The packet's address in the first column tells one packet from another.
- The lab's nodes share one kernel, so a trace also holds the functions a packet passed on other nodes. The namespace and interface columns tell the nodes apart.
- The line where a dropped packet is freed names the reason the kernel recorded, and its caller column names the code that dropped it.
- You traced lab's first packet to n1's web page through routing to netfilter's input hook, where an nftables rule dropped it.
- You traced a ping from an address n1 doesn't route back through eth1. The reverse-path check dropped it during routing, before netfilter's input hook, so no rule's counter rose.
- The reason tells you where to look next: a ruleset for one, a routing table and a kernel setting for the other.
- You followed a pod's request through one Cilium program, which redirected it straight into the web pod's namespace, past the node's routing.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| kprobe | A small tracing program attached to a kernel function | Concepts for this lab |
| Pcap filter | tcpdump's filter language, here choosing which packets to trace | Concepts for this lab |
| Drop reason | The kernel's record of why it freed a packet | Concepts for this lab |
| Tracepoint | A named point the kernel's developers placed for tracing tools | Concepts for this lab |
| Reverse-path filtering | Checking whether a reply to a packet's source would leave by the interface it came in on | Concepts for this lab |
| Strict mode | The reply route must use the arrival interface | Concepts for this lab |
| Loose mode | Some route to the source must exist, on any interface | Concepts for this lab |
| Caller | The function that called the traced one; on a drop's line, the code that dropped the packet | Part 2 — Where a connection dies |
| Redirect | A tc program sending a packet straight to another device, here the web pod's own interface | Part 4 — A pod's request across Cilium |

## Verify

```console
labctl check ebpf-observe-pwru
```

## Further consideration

1. pwru told you where the SYN died in a few seconds. Which counters from `hostnet-linux-stack` would have shown the same drop, and what would they not have told you?
2. On a node with many connections, a broad pcap filter makes pwru print thousands of lines a second. How would you narrow a trace for one failing pod?

## Reference

- [pwru v1.0.12](https://github.com/cilium/pwru/tree/v1.0.12): what it traces, kernel 5.3 or later with BTF, the pcap filter and `--output-tuple`, `--output-caller`, `--filter-track-skb`, `--filter-trace-tc`, `--filter-netns`, `--filter-ifname`; Apache-2.0 (Concepts, Parts 1–4)
- [Linux v6.8 `include/net/dropreason-core.h`](https://github.com/torvalds/linux/blob/v6.8/include/net/dropreason-core.h): `SKB_DROP_REASON_NETFILTER_DROP`, `SKB_DROP_REASON_IP_RPFILTER` and their comments (Concepts, Parts 2, 3)
- [Linux v6.8 `include/trace/events/skb.h`](https://github.com/torvalds/linux/blob/v6.8/include/trace/events/skb.h): the `kfree_skb` tracepoint and its `reason` field (Concepts)
- [Linux kernel: IP sysctl](https://docs.kernel.org/networking/ip-sysctl.html): `rp_filter` 0, 1 (strict) and 2 (loose), and the maximum of `all` and the interface's value (Concepts, Part 3)
- F. Baker and P. Savola, [RFC 3704: Ingress Filtering for Multihomed Networks](https://www.rfc-editor.org/rfc/rfc3704.html), BCP 84, March 2004: ingress filtering and reverse-path checks; §2.2 strict RPF and its need for symmetric routing; §2.4 loose RPF (Concepts and its RFC 3704 fold)
- [pwru README](https://github.com/cilium/pwru) and [pwru's first commit](https://github.com/cilium/pwru/commit/bfc95e6e6355dc18064c984839144abc1d098cd3), Martynas Pumputis, signed off by Aditi Ghag, author date 13 May 2021; repository created 12 October 2021: what pwru is for, and when it began (Introduction)
- [Linux commit c504e5c2f964, "net: skb: introduce kfree_skb_reason()"](https://github.com/torvalds/linux/commit/c504e5c2f9648a1e5c2be01e8c3f59d394192bd3), Menglong Dong, January 2022, first in Linux 5.17: the reason field and why it was added (Concepts and its drop-reasons fold)
- [pcap-filter(7)](https://www.tcpdump.org/manpages/pcap-filter.7.html): the filter language (Concepts)
- [Linux v6.8 `net/netfilter/nf_tables_core.c`](https://github.com/torvalds/linux/blob/v6.8/net/netfilter/nf_tables_core.c): `nft_do_chain`, which runs a chain's rules (Part 2)
- [Cilium v1.20.6 source](https://github.com/cilium/cilium/tree/v1.20.6/bpf): `cil_from_container`, `cil_from_netdev` (Parts 1, 4)
