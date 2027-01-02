# Watching packets with tcpdump

## Introduction

**What tcpdump is.** A capture program asks the Linux kernel for a copy of every frame that
crosses an interface. On a real server there is no Capture panel, but there is `tcpdump`, the
command-line capture tool that PYITE's panel is itself built on. It prints one line per packet, or saves the raw bytes to a file for later. The module's
first lesson, `basics-primer`, described the packets a host sends; `tcpdump` is how you see them.

**Where it came from.** tcpdump's original authors were Van Jacobson, Craig Leres and Steven McCanne, all of the Lawrence Berkeley National Laboratory, University of California, Berkeley. The Tcpdump Group maintains it today ([tcpdump(1)](https://www.tcpdump.org/manpages/tcpdump.1.html)).

**Where this lab fits.** This is the second lab of the series "Linux network tools for labs". It
follows `basics-linux-network-commands`, and `basics-linux-socat` uses `tcpdump` to watch every
conversation it starts.

## Before you start

- `basics-linux-network-commands`: interfaces, routes and `ss`; `h1`'s `eth2` is up.
- `basics-packets` explains the headers you will read: Ethernet, Internet Protocol (IP) and Transmission Control Protocol (TCP), with ports and the time to live (TTL). This lab is about the tool.

## Scenario

The PYITE **Capture** panel shows you packets on any link with a click. On a real server there is no panel: there is `tcpdump`, the command-line packet capture tool that the panel itself is built on. In this lab you run `tcpdump` on `h1` and `h2`, narrow what it shows with filters, read the Ethernet and Internet Protocol (IP) headers, and save a capture to a file you could open later in Wireshark or hand to a colleague.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `h1` | Linux host (Alpine) | your machine | `eth1` `192.168.1.10/24`, gateway `192.168.1.1`; `eth2` `192.168.3.10/24` |
| `r1` | FRRouting (FRR) router | joins the networks | `eth1` `192.168.1.1/24`, `eth2` `192.168.2.1/24`, `eth3` `192.168.3.1/24` |
| `h2` | Linux host (Alpine) | a small server | `eth1` `192.168.2.10/24`, gateway `192.168.2.1` |

## Concepts for this lab

### What a capture is

Every frame that crosses an interface passes through the Linux kernel. A capture program asks the kernel for a copy of each one, with the exact time it was seen, without changing or delaying the original. `tcpdump` decodes each copy and prints one line per packet, or writes the raw bytes into a **pcap** (packet capture) file.

```mermaid
flowchart LR
  W["the wire<br/>(eth1)"] --> K["Linux kernel"]
  K --> A["the program<br/>it was meant for"]
  K -- "a copy, if it passes<br/>the filter" --> T["tcpdump"]
  T --> S["screen: one line<br/>per packet"]
  T --> F["-w file.pcap"]
```

### Capture filters

A busy link carries far more than you want to read. A **capture filter** tells the kernel which packets to copy, so you see only those. Filters are small expressions in the same language everywhere: `tcpdump`, Wireshark's capture box, and the presets in PYITE's **Capture** panel and `show` cards.

Step through `tcpdump -i eth1 -n icmp` on `h1` and watch the kernel test each frame against the filter:

```show
title: "The kernel copies matching frames to tcpdump"
text: "tcpdump -i eth1 -n icmp on h1 while h1 pings h2 twice. The kernel tests every frame against the filter and copies only the ones that match."
simplifies: "Packets and counters from the lab's own run in See it below. Each step shows one request and its reply; the second ping's pair is the same."
scene:
  type: ladder
  parties: [{nic: "eth1 (h1's card)"}, {bpf: "kernel filter: icmp"}, {td: tcpdump}]
  from: "basics-linux-tcpdump: tcpdump -i eth1 -n icmp on h1, ping -c2 192.168.2.10"
simulate:
  - caption: Any frame that isn't ICMP, an ARP request for example, fails the test. tcpdump is never told about it, and the original frame goes on as normal.
    send: [{from: nic, to: bpf, label: "a frame that isn't ICMP"}, {from: bpf, to: td, label: not copied, drop: "doesn't match icmp", at: 0.8}]
  - caption: "h1's echo request, seq 1, matches. The kernel hands tcpdump a copy stamped with the time it saw it, 03:42:41.688312."
    send:
      - {from: nic, to: bpf, label: "echo request, seq 1"}
      - {from: bpf, to: td, label: "copy at 03:42:41.688312", at: 0.8, pdu: {proto: ICMP echo request, Source IP: 192.168.1.10, Destination IP: 192.168.2.10, id: "281", seq: "1"}, tag: [seq]}
    mark: {td: {text: 1 line, tone: ok}}
  - caption: "h2's reply arrives 43 microseconds later. It matches too, so tcpdump prints a second line with the same id and seq."
    send:
      - {from: nic, to: bpf, label: "echo reply, seq 1"}
      - {from: bpf, to: td, label: "copy at 03:42:41.688355", at: 0.8, pdu: {proto: ICMP echo reply, Source IP: 192.168.2.10, Destination IP: 192.168.1.10, id: "281", seq: "1"}, tag: [seq]}
    mark: {td: {text: 2 lines, tone: ok}}
  - caption: "After the second ping, Ctrl+C prints the counters: 4 captured, 4 received by filter, 0 dropped by kernel. Zero dropped means nothing was missed."
    mark: {td: {text: 0 dropped, tone: ok}, bpf: {text: 4 matched, tone: info}}
```

| Filter | Keeps |
|---|---|
| `icmp` | ping and its error messages |
| `arp` | Address Resolution Protocol (ARP) requests and replies |
| `host 192.168.2.10` | packets with that address as source or destination |
| `tcp port 80` | Transmission Control Protocol (TCP) packets with port 80 as source or destination port |
| `udp port 53` | Domain Name System (DNS) over User Datagram Protocol (UDP) |
| `proto 89` | IP protocol 89, Open Shortest Path First (OSPF) |
| `icmp and host 192.168.2.10` | both must match; `or` and `not` work too |

Put a filter with spaces in quotes, so the shell passes it to `tcpdump` as one piece.

<details class="deeper"><summary>Going deeper: how a filter runs in the kernel, and filtering on any byte</summary>

`tcpdump` doesn't test packets itself. It hands the filter to the `libpcap` library, which compiles
it into a tiny program for the kernel's packet-filter machine, called the Berkeley Packet Filter
(BPF). The kernel runs that program on every frame and copies only the ones it accepts.
`tcpdump -d icmp` prints the compiled program instead of capturing, if you're curious: a handful of
"load this byte, compare it with that value" steps.

Because it works on bytes, the filter language can test any header field by its position, with
`proto[offset]` or `proto[offset:size]`:

| Filter | Tests | Keeps |
|---|---|---|
| `ip[8] < 5` | byte 8 of the IPv4 header, the Time to Live (TTL) | packets with a low TTL: traceroute probes, or packets near the end of their life |
| `icmp[icmptype] == icmp-echo` | the Type byte of the Internet Control Message Protocol (ICMP) header | only echo requests, not replies |
| `tcp[tcpflags] & tcp-rst != 0` | the TCP flags byte, RST bit | connection resets |
| `ether[0] & 1 = 1` | the lowest bit of the first byte of the destination Media Access Control (MAC) address | broadcast and multicast frames |
| `vlan and arp` | a Virtual LAN (VLAN) tag, then the protocol inside it | ARP on tagged trunks |

The names `icmptype`, `tcpflags`, `icmp-echo` and `tcp-rst` are built-in shortcuts for the offsets
and values. The last example uses a VLAN tag, which the switching module explains.

</details>

### The options you will use every time

| Option | Means |
|---|---|
| `-i eth1` | capture on this interface (`-i any` for all of them) |
| `-n` | don't turn addresses and ports into names; faster, and shows what is really in the packet |
| `-c 4` | stop after 4 packets |
| `-e` | also print the Ethernet header: source and destination Media Access Control (MAC) addresses |
| `-v` | more detail: the IP header's Time to Live (TTL), ID, flags and length |
| `-w FILE` | write raw packets into a pcap file instead of printing them |
| `-r FILE` | read a pcap file instead of an interface |

Capturing needs root, because a capture sees everybody's traffic.

### How this relates to the Capture panel

When you open **Capture** on a link, PYITE runs the same kind of capture inside that node, with the same filter language, decodes it with `tshark` (Wireshark's command-line twin) and streams it to your browser. The **pcap** download runs `tcpdump -nn -w`. So every filter you learn here works there, and what you see in the panel is what `tcpdump` would show on that interface.

## Part 1 — A first capture, and filters

### The idea

You will often need two terminals: one watching, one making traffic. Open `h1`'s terminal twice (click `h1` again), or run the traffic from the **Tests** panel. Start the capture first: `tcpdump` only sees packets that arrive while it runs.

```show
title: "h1's ping as it crosses h1–r1"
text: "Live mode shows real ICMP on h1:eth1 while you ping h2. Each echo request gets an echo reply."
live: {link: "h1:eth1", filter: "icmp or icmp6", match: "request|reply", label: "ICMP", color: "#e8590c"}
simulate:
  - caption: "tcpdump -i eth1 -n icmp is waiting in one terminal; in the other you ping h2. The echo request leaves h1's eth1, so tcpdump prints a line for it: 192.168.1.10 > 192.168.2.10, ICMP echo request."
    send:
      - path: [h1, r1, h2]
        label: "echo request"
        color: "#e8590c"
        pdu: {proto: ICMP Echo Request, Source IP: 192.168.1.10, Destination IP: 192.168.2.10, Seq: 1}
        tag: [Source IP, Destination IP]
  - caption: "h2's echo reply comes back through r1 and arrives on eth1. tcpdump prints a second line with the source and destination addresses swapped: ICMP echo reply."
    send:
      - path: [h2, r1, h1]
        label: "echo reply"
        color: "#c2255c"
        pdu: {proto: ICMP Echo Reply, Source IP: 192.168.2.10, Destination IP: 192.168.1.10, Seq: 1}
        tag: [Source IP, Destination IP]
```

### See it

In the first terminal on `h1`:

```bash on:h1
tcpdump -i eth1 -n icmp
```

In the second terminal, or with **Ping h2 three times** in **Tests**:

```bash on:h1
ping -c2 192.168.2.10
```

Then press **Ctrl+C** in the first terminal. You will see something like:

```text
tcpdump: verbose output suppressed, use -v[v]... for full protocol decode
listening on eth1, link-type EN10MB (Ethernet), snapshot length 262144 bytes
03:42:41.688312 IP 192.168.1.10 > 192.168.2.10: ICMP echo request, id 281, seq 1, length 64
03:42:41.688355 IP 192.168.2.10 > 192.168.1.10: ICMP echo reply, id 281, seq 1, length 64
03:42:42.729870 IP 192.168.1.10 > 192.168.2.10: ICMP echo request, id 281, seq 2, length 64
03:42:42.729912 IP 192.168.2.10 > 192.168.1.10: ICMP echo reply, id 281, seq 2, length 64
4 packets captured
4 packets received by filter
0 packets dropped by kernel
```

Each line reads: the time the kernel saw the packet, the protocol (`IP`, the Internet Protocol), **source address `>` destination address**, then what is inside. `id` and `seq` let you pair each reply with its request. The last three lines are counters: `dropped by kernel` above zero means `tcpdump` fell behind and missed packets, so the capture is incomplete.

**Predict.** Without `-n`, `tcpdump` tries to look up a name for every address it prints. In a lab where those lookups get no answer, what do you expect to happen?

Without `-n`, on this lab, a capture of the same two pings caught only the first request before a six-second limit ran out: each line waited on a name lookup first. That is why the course always writes `-n`.

Now a TCP conversation. Capture port 80 and fetch `h2`'s web page:

```bash on:h1
tcpdump -i eth1 -n -c 12 'tcp port 80'
```

```bash on:h1
curl http://192.168.2.10/
```

```text
03:43:02.440127 IP 192.168.1.10.38670 > 192.168.2.10.80: Flags [S], seq 973315113, win 64240, options [mss 1460,sackOK,TS val 1688551455 ecr 0,nop,wscale 7], length 0
03:43:02.440205 IP 192.168.2.10.80 > 192.168.1.10.38670: Flags [S.], seq 2207353564, ack 973315114, win 65160, options [mss 1460,sackOK,TS val 631449702 ecr 1688551455,nop,wscale 7], length 0
03:43:02.440227 IP 192.168.1.10.38670 > 192.168.2.10.80: Flags [.], ack 1, win 502, options [nop,nop,TS val 1688551455 ecr 631449702], length 0
03:43:02.440328 IP 192.168.1.10.38670 > 192.168.2.10.80: Flags [P.], seq 1:77, ack 1, win 502, options [nop,nop,TS val 1688551455 ecr 631449702], length 76: HTTP: GET / HTTP/1.1
```

For TCP, the port follows the address after a dot: `192.168.1.10.38670` is source port 38670, a temporary port `h1` picked, and `192.168.2.10.80` is destination port 80. `Flags` are the TCP flags: `[S]` synchronize (SYN), `[S.]` SYN plus acknowledgment (ACK), where the `.` means ACK, `[.]` a plain ACK, `[P.]` data pushed, `[F.]` finish.

The first three lines are the TCP three-way handshake; the fourth carries the Hypertext Transfer Protocol (HTTP) request. `basics-packets` and the TCP module explain every field.

<details class="deeper"><summary>Going deeper: reading the rest of a TCP line</summary>

Every number on those four lines means something; here they are, taken from the capture above.

- **`seq 973315113`** on the SYN is `h1`'s random initial sequence number. The SYN-ACK's
  `ack 973315114` is that plus one: the SYN itself counts as one byte. After the handshake
  `tcpdump` switches to **relative** numbers to save space, so the data segment says `seq 1:77`,
  meaning bytes 1 to 76 of this connection (`length 76`). `-S` prints the absolute numbers instead.
- **`win 64240`** is the receive window: how many bytes `h1` can accept before it must be
  acknowledged. 64,240 is exactly 44 × 1,460, a whole number of full segments.
- **`options [...]`** only appear in full on the SYN and SYN-ACK, because that's where they are
  agreed: `mss 1460` (the largest segment each side accepts: 1,500 − 20 − 20), `sackOK` (selective
  acknowledgments allowed), `TS val … ecr …` (timestamps, used to measure round-trip time; `ecr`
  echoes the other side's last value), `nop` (one byte of padding), and `wscale 7`.
- **`wscale 7`** is the window scale: from now on, the window field is multiplied by 2⁷ = 128.
  That's why the third line says `win 502`: 502 × 128 = 64,256 bytes, not 502.
- **`length`** is the TCP payload, not the packet. The handshake carries no data, so `length 0`.

</details>

### What happened

The filter ran inside the kernel, so `tcpdump` never even received the packets you didn't ask for; that is why captures stay light on a busy server. `-c` stopped the capture by itself after the count, which is kinder to a shared machine than one you forget to stop.

```quiz
question: "Why does the course always run tcpdump with -n?"
choices:
  - text: "Without it, tcpdump looks up a name for every address, and in the lab those lookups stall the output"
    correct: true
    why: "-n prints numbers only, so each line appears as the packet does."
  - text: "-n captures more packets"
    why: "It changes only how addresses are printed, not what's captured."
  - text: "-n hides the management network"
    why: "The filter and interface choose what's captured; -n only skips name lookups."
```

```quiz
question: "In 192.168.1.10.38670 > 192.168.2.10.80: Flags [S], which is the destination port?"
choices:
  - text: "80, after the last dot of the address on the right of >"
    correct: true
    why: "tcpdump prints source > destination, with the port after the address's last dot."
  - text: "38670"
    why: "That's h1's temporary source port, on the left of >."
  - text: "10"
    why: "That's part of the address; the port is the fifth number."
```

```quiz
question: "Where does tcpdump's filter, such as tcp port 80, run?"
choices:
  - text: "In the kernel, so tcpdump never receives packets you didn't ask for"
    correct: true
    why: "That keeps captures light on a busy server."
  - text: "In tcpdump, after it has received every packet"
    why: "The filter is compiled and handed to the kernel."
  - text: "On the switch"
    why: "Nothing outside the host takes part in a capture."
```

## Part 2 — More detail: `-e` and `-v`

### The idea

The one-line summary hides the outer headers. Two of them answer common questions: the Ethernet header (which device sent this frame on this link, by its MAC address?) and the IP header's TTL (how many routers has it crossed?).

**Predict.** `h1`'s ping arrives on `h2`'s `eth1`. Will the Ethernet source MAC address on that frame be `h1`'s, or someone else's?

On `h2`, capture with `-e`, and ping `h2` from `h1`:

```bash on:h2
tcpdump -i eth1 -n -e -c 2 icmp
```

```bash on:h1
ping -c1 192.168.2.10
```

```text
03:42:54.282438 aa:c1:ab:f9:84:ae > aa:c1:ab:4a:95:de, ethertype IPv4 (0x0800), length 98: 192.168.1.10 > 192.168.2.10: ICMP echo request, id 283, seq 1, length 64
03:42:54.282456 aa:c1:ab:4a:95:de > aa:c1:ab:f9:84:ae, ethertype IPv4 (0x0800), length 98: 192.168.2.10 > 192.168.1.10: ICMP echo reply, id 283, seq 1, length 64
```

```figure
type: header
title: "Ethernet II header, the part tcpdump -e prints"
note: "Layout from IEEE 802.3."
fields:
  - {name: Destination MAC, bytes: 6, about: "Who on this link should take the frame; printed after the >"}
  - {name: Source MAC, bytes: 6, highlight: true, about: "Which interface on this link sent it; printed first"}
  - {name: EtherType, bytes: 2, value: "0x0800", about: "What is inside: 0x0800 IPv4, 0x0806 ARP"}
```

On the wire the destination comes first, but `tcpdump` prints **source `>` destination**, so you read it the same way as the IP addresses.

With `-e` each line starts with **source MAC `>` destination MAC**, the EtherType (`0x0800` is IPv4) and the frame length, then the usual IP summary. Your MAC addresses will differ.

**Task 1.** On `h2`, write the source MAC address of the echo request as it arrives on `h2` into `/root/answers/src-mac` on `h2`. Then find whose MAC address it is:

```bash on:h2
mkdir -p /root/answers
echo YOUR-ANSWER > /root/answers/src-mac
ip neigh
```

`-v` opens the IP header:

```bash on:h2
tcpdump -i eth1 -n -v -c 2 icmp
```

```text
03:42:59.634491 IP (tos 0x0, ttl 63, id 3155, offset 0, flags [DF], proto ICMP (1), length 84)
    192.168.1.10 > 192.168.2.10: ICMP echo request, id 284, seq 1, length 64
03:42:59.634503 IP (tos 0x0, ttl 64, id 15359, offset 0, flags [none], proto ICMP (1), length 84)
    192.168.2.10 > 192.168.1.10: ICMP echo reply, id 284, seq 1, length 64
```

```figure
type: stack
title: "h1's echo request, hop by hop"
layers:
  - {name: Ethernet, bytes: 14}
  - {name: IPv4, bytes: 20}
  - {name: ICMP, bytes: 8}
hops:
  - {at: "h1 → r1", values: {Ethernet: "h1 eth1 → r1 eth1", IPv4: "TTL 64", ICMP: "echo request"}}
  - {at: "r1 → h2", values: {Ethernet: "r1 eth2 → h2 eth1", IPv4: "TTL 63", ICMP: "echo request"}}
```

### What happened

The IP addresses say the request is `h1`'s, but the frame's source MAC address is `r1`'s `eth2`: `ip neigh` on `h2` lists it against `192.168.2.1`. MAC addresses only describe one link; `r1` received the packet on its ingress interface `eth1`, then built a new Ethernet header for the egress interface `eth2`.

The same hop shows in `-v`: the request arrives with `ttl 63` because `r1` took one off `h1`'s 64, while `h2`'s reply, seen before any router, still has 64.

<details class="deeper"><summary>Going deeper: every field in the -v line</summary>

`-v` prints the IPv4 header in brackets, in the order the fields appear on the wire:

| Printed | Field | In the request above |
|---|---|---|
| `tos 0x0` | the old Type of Service byte, now a Differentiated Services Code Point (DSCP) priority mark and two Explicit Congestion Notification (ECN) bits | 0: ordinary, best-effort traffic |
| `ttl 63` | Time to Live on arrival | one router passed |
| `id 3155` | Identification, used to reassemble fragments | any number; each new packet from `h1` gets its own |
| `offset 0` | Fragment Offset | 0: this is a whole packet, or the first fragment |
| `flags [DF]` | Don't Fragment set (`[+]` would mean More Fragments) | set on `h1`'s request, not on h2's reply |
| `proto ICMP (1)` | Protocol | 1 is ICMP |
| `length 84` | Total Length, header included | 20 (IPv4) + 8 (ICMP) + 56 (ping's data) |

Both DSCP and ECN are covered in the quality of service module. Notice the reply says `flags [none]`: `h2`'s kernel builds the echo
reply itself and doesn't set DF on it, a difference you can only see with `-v`. `-vv` decodes still
more, including checksums.

</details>

```show
title: One ping, two frames
text: "Simulated. h1's echo request crosses r1; the IP header stays almost the same, the Ethernet header is rewritten."
simulate:
  - caption: "On the h1–r1 link the frame goes from h1's MAC to r1 eth1's MAC, because r1 is h1's gateway. TTL starts at 64."
    send:
      - path: [h1, r1]
        label: "echo request"
        color: "#e8590c"
        pdu: {proto: Ethernet + IPv4 ICMP echo, Source MAC: h1 eth1, Dest MAC: r1 eth1, Source IP: 192.168.1.10, Destination IP: 192.168.2.10, TTL: "64"}
        tag: [Source MAC, TTL]
  - caption: "r1 routes it out its egress interface eth2. It writes a new Ethernet header, source r1 eth2's MAC and destination h2's, and lowers the TTL to 63. The IP addresses don't change."
    send:
      - path: [r1, h2]
        label: "echo request"
        color: "#e8590c"
        pdu: {proto: Ethernet + IPv4 ICMP echo, Source MAC: r1 eth2, Dest MAC: h2 eth1, Source IP: 192.168.1.10, Destination IP: 192.168.2.10, TTL: "63"}
        new: [Source MAC, Dest MAC, TTL]
        tag: [Source MAC, TTL]
```

```quiz
question: "On h2, the echo request from h1 has a source MAC address that belongs to which device?"
choices:
  - text: "r1, its eth2: the last device that sent the frame on that link"
    correct: true
    why: "MAC addresses describe one link. r1 rewrote the Ethernet header when it routed the packet."
  - text: "h1, because h1 sent the ping"
    why: "h1's MAC appears only on the h1–r1 link; the IP source still says h1."
  - text: "h2, because the frame is for h2"
    why: "h2's MAC is the destination MAC on that link, not the source."
```

```quiz
question: "tcpdump -v on h2 shows the request with ttl 63. What does that tell you?"
choices:
  - text: "One router passed it on: h1 sent it with TTL 64"
    correct: true
    why: "Each router lowers the TTL by one; that's how traceroute works."
  - text: "63 links lie between h1 and h2"
    why: "TTL counts down from the start value; 64 − 63 = 1 router."
  - text: "The packet was fragmented 63 times"
    why: "TTL has nothing to do with fragmentation."
```

## Part 3 — Saving a capture

### The idea

A capture on screen is gone once it scrolls away. A pcap file keeps every byte, so you can filter it again later, open it in Wireshark on your own computer, or attach it to a ticket. You can start a capture into a file, reproduce the problem, stop, and only then read.

```mermaid
sequenceDiagram
  participant T as tcpdump -w (h1)
  participant C as curl (h1)
  participant W as web server (h2)
  Note over T: start first, waiting
  C->>W: SYN
  W->>C: SYN-ACK
  C->>W: ACK
  Note over T: -c 3 reached: file closed
```

```show
title: "tcpdump -c 3 -w web.pcap during curl"
text: "Live mode animates your real port 80 traffic on h1–r1. Simulate shows which packets end up in the file."
live: {link: "h1:eth1", filter: "tcp port 80", label: "TCP :80", color: "#1c7ed6"}
tables:
  "h1: /root/answers/web.pcap":
    columns: ["#", packet]
    rows: []
simulate:
  - caption: tcpdump starts first and waits, writing nothing yet. Then curl opens a connection with a SYN.
    send:
      - {path: [h1, r1, h2], label: "SYN", color: "#1c7ed6"}
    tables: {"h1: /root/answers/web.pcap": {set: [["1", "SYN"]]}}
  - caption: h2 answers SYN-ACK. tcpdump saw it on eth1 as it arrived, and writes it as packet 2.
    send:
      - {path: [h2, r1, h1], label: "SYN-ACK", color: "#1c7ed6"}
    tables: {"h1: /root/answers/web.pcap": {set: [["2", "SYN-ACK"]]}}
  - caption: h1's ACK completes the handshake. That is the third packet, so -c 3 closes the file and tcpdump exits.
    send:
      - {path: [h1, r1, h2], label: "ACK", color: "#1c7ed6"}
    tables: {"h1: /root/answers/web.pcap": {set: [["3", "ACK"]]}}
  - caption: The request and the page still cross the link, but they are not in the file. tcpdump -r replays the three it kept.
    send:
      - {path: [h1, r1, h2], label: "GET /", color: "#e8590c"}
      - {path: [h2, r1, h1], label: "200 OK", color: "#c2255c", at: 0.9}
```

```show
title: Reading web.pcap back
text: tcpdump -r replays the file through the same decoder. A filter on -r works as it does live.
simplifies: Output from the lab's own run; the TCP options are cut from each line.
scene: {type: terminal, host: "root@h1", prompt: "#", from: "basics-linux-tcpdump, tcpdump on pyite/host"}
simulate:
  - caption: The file is 286 bytes. It holds raw packets, not text.
    run:
      cmd: ls -l /root/answers/web.pcap
      out: "-rw-r--r--    1 root     root           286 Dec  7 03:43 /root/answers/web.pcap"
      hl: {"286": info}
  - caption: "-c 3 kept the three handshake packets: SYN, SYN-ACK, ACK. The GET and the page came after, so they aren't in the file."
    run:
      cmd: tcpdump -n -r /root/answers/web.pcap
      out: |
        reading from file /root/answers/web.pcap, link-type EN10MB (Ethernet), snapshot length 262144
        03:43:05.183547 IP 192.168.1.10.38684 > 192.168.2.10.80: Flags [S], seq 1409193475, win 64240
        03:43:05.183586 IP 192.168.2.10.80 > 192.168.1.10.38684: Flags [S.], seq 70141239, ack 1409193476
        03:43:05.183597 IP 192.168.1.10.38684 > 192.168.2.10.80: Flags [.], ack 1, win 502
      hl: {"Flags [S]": ok, "Flags [S.]": ok, "Flags [.]": ok}
  - caption: A new filter on the same file keeps one packet, h1's SYN. The SYN-ACK has the SYN bit too, but its destination port is 38684.
    run:
      cmd: "tcpdump -n -r /root/answers/web.pcap 'tcp[tcpflags] & tcp-syn != 0 and dst port 80'"
      out: |
        reading from file /root/answers/web.pcap, link-type EN10MB (Ethernet), snapshot length 262144
        03:43:05.183547 IP 192.168.1.10.38684 > 192.168.2.10.80: Flags [S], seq 1409193475, win 64240
      hl: {"192.168.2.10.80: Flags [S]": ok}
```

**Predict.** `-w` writes raw packets, not text. What will appear on the screen while it runs?

**Task 2.** Capture the start of a web request into `/root/answers/web.pcap` on `h1`. Start the capture in one terminal:

```bash on:h1
tcpdump -i eth1 -n -c 3 -w /root/answers/web.pcap 'tcp port 80'
```

```vendors
ios-xe:
  cmd: |
    monitor capture CAP interface GigabitEthernet0/0/1 both match ipv4 any any
    monitor capture CAP start
    monitor capture CAP export flash:web.pcap
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst9500/software/release/16-12/command_reference/b_1612_9500_cr/network_management_commands.html
```

Fetch the page in the other terminal:

```bash on:h1
curl http://192.168.2.10/
```

The capture stops by itself after three packets. Then read the file back, and filter it again: `tcp[tcpflags] & tcp-syn != 0` keeps only packets with the SYN flag set.

```bash on:h1
ls -l /root/answers/web.pcap
tcpdump -n -r /root/answers/web.pcap
tcpdump -n -r /root/answers/web.pcap 'tcp[tcpflags] & tcp-syn != 0 and dst port 80'
```

```text
-rw-r--r--    1 root     root           286 Dec  7 03:43 /root/answers/web.pcap
reading from file /root/answers/web.pcap, link-type EN10MB (Ethernet), snapshot length 262144
03:43:05.183547 IP 192.168.1.10.38684 > 192.168.2.10.80: Flags [S], seq 1409193475, win 64240, options [mss 1460,sackOK,TS val 4017430126 ecr 0,nop,wscale 7], length 0
03:43:05.183586 IP 192.168.2.10.80 > 192.168.1.10.38684: Flags [S.], seq 70141239, ack 1409193476, win 65160, options [mss 1460,sackOK,TS val 559549984 ecr 4017430126,nop,wscale 7], length 0
03:43:05.183597 IP 192.168.1.10.38684 > 192.168.2.10.80: Flags [.], ack 1, win 502, options [nop,nop,TS val 4017430126 ecr 559549984], length 0
reading from file /root/answers/web.pcap, link-type EN10MB (Ethernet), snapshot length 262144
03:43:05.183547 IP 192.168.1.10.38684 > 192.168.2.10.80: Flags [S], seq 1409193475, win 64240, options [mss 1460,sackOK,TS val 4017430126 ecr 0,nop,wscale 7], length 0
```

### What happened

While `-w` ran, the screen only showed `listening on eth1`, then the counters: the packets went into the file as raw bytes. `-r` replayed them through the same decoder, and a filter on `-r` works exactly as it does live. The SYN filter kept one packet: `h1`'s SYN. The SYN-ACK also has the SYN bit, but its destination port is `h1`'s temporary port, not 80.

You can download a pcap of any lab link from the **Capture** panel and read it with `tcpdump -r` the same way.

<details class="deeper"><summary>Going deeper: where on the path a capture sits, and when it lies</summary>

A capture taps the interface at the edge of the kernel, and that position decides what you see:

- **Position.** The capture taps the interface at the edge of the kernel: outbound packets are
  captured before they are sent to the network adapter (Wireshark wiki). Seeing a packet arrive
  proves the network delivered it to the host, not that the host accepted it.

- **Offloads** can make a capture look wrong. A network card that reassembles received traffic makes
  the capture show packets larger than the link's Maximum Transmission Unit (MTU), and because the
  adapter fills in the checksum after the tap, outgoing packets can show a wrong checksum, which `-vv` may report (Wireshark
  wiki, Offloading). Neither is a fault on the wire.

- **Loss in the capture itself.** The kernel keeps captured packets in a buffer until `tcpdump`
  reads them. If `tcpdump` is too slow (for example because it's printing to a slow terminal, or looking
  up names without `-n`), the buffer overflows and `dropped by kernel` goes up. Writing with `-w`
  and a tight filter keeps up far better than printing.

- **Snapshot length.** `snapshot length 262144` means up to 256 KiB of each packet is kept, so
  everything. `-s 96` keeps only the first 96 bytes (the headers), which makes huge captures
  smaller and leaves the private data out.

</details>

> **Think about it:** A capture on `h1`'s `eth1` and one on `h2`'s `eth1` show the same ping with different MAC addresses and different TTLs. If you could capture on only one interface to debug a problem, how would you choose which?

```quiz
question: "tcpdump -w web.pcap runs. What appears on the screen?"
choices:
  - text: "Only 'listening on eth1' and, at the end, the packet counts: the packets go into the file"
    correct: true
    why: "-w writes raw bytes; -r reads them back through the same decoder."
  - text: "Each packet's one-line summary, as usual"
    why: "With -w the summaries aren't printed; read the file with -r to see them."
  - text: "The raw bytes in hex"
    why: "Those go into the file, not the screen."
```

```quiz
question: "Can you filter a saved pcap again with a different expression?"
choices:
  - text: "Yes: tcpdump -r file with a filter works exactly as it does live"
    correct: true
    why: "The file keeps every byte, so you can ask new questions of it later or in Wireshark."
  - text: "No, only the filter used during capture applies"
    why: "That filter limited what was saved; you can still narrow it further when reading."
  - text: "Only in Wireshark"
    why: "tcpdump -r reads and filters pcap files too."
```

## Summary

- A capture gives you a copy of each frame that crosses an interface, without changing or delaying the original.
- A capture filter runs in the kernel, so tcpdump receives only the packets you asked for. The same filter language works in Wireshark and in the Capture panel.
- Start the capture before the traffic, and turn off name lookups, because each lookup delays the output.
- Each printed line gives the time, the protocol, the source, the destination, and what is inside. For TCP, the port follows the address after a dot.
- Printing the Ethernet header showed you that the request reached h2 with the router's MAC address as its source, not h1's.
- The IP header's TTL shows how many routers a packet has crossed: h1's request arrived with 63.
- A pcap file keeps the raw packets. You saved a web request to one, then read it back and filtered it again.
- A capture shows everything that is not encrypted, so it needs root, and its files need the same care as the data in them.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Capture | A copy of the frames that cross an interface, each with the time it was seen | What a capture is |
| pcap file | A file of raw captured packets | What a capture is |
| Capture filter | An expression that tells the kernel which packets to copy | Capture filters |
| BPF (Berkeley Packet Filter) | The kernel's packet-filter machine, which runs the compiled filter on every frame | Capture filters |
| TCP flags | The letters that say what a TCP packet does: S for SYN, a dot for ACK, F for finish | Part 1 — A first capture, and filters |
| Dropped by kernel | A counter of packets tcpdump missed because it fell behind | Part 1 — A first capture, and filters |
| Source MAC address | The address of the device that sent the frame on this link | Part 2 — More detail: -e and -v |
| Snapshot length | How much of each packet a capture keeps | Part 3 — Saving a capture |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check basics-linux-tcpdump
```

## Security lens

- A capture shows everything unencrypted: the HTTP request above is readable text, and so would be a password sent over plain HTTP or Telnet.
- That is why only root may capture; an attacker who becomes root on a server, or on a router in the path, can read its traffic the same way.
- pcap files keep that content: treat them like the data inside them, and trim them (`-c`, filters) to what you need before sharing.
- Notice it: `ps` shows a running `tcpdump` like any other process (`shell-first-steps-users-processes`); `ip link` shows `PROMISC` on an interface put into promiscuous mode.
- Stop it: encrypt (HTTP Secure, HTTPS; Secure Shell, SSH), and keep root for administrators.

## Further consideration

1. Why does it matter that the filter runs in the kernel and not in `tcpdump` itself, on a server handling a million packets a second?
2. The PYITE **Capture** panel captures inside the node from outside it. What is gained, and what is lost, compared with running `tcpdump` in the node's own terminal?

## Reference

- [tcpdump(1)](https://www.tcpdump.org/manpages/tcpdump.1.html): options and output format (Parts 1 to 3)
- [pcap-filter(7)](https://www.tcpdump.org/manpages/pcap-filter.7.html): the capture filter language, including `tcp[tcpflags]` (Parts 1 and 3)
- [RFC 9293 §3.1](https://www.rfc-editor.org/rfc/rfc9293.html#section-3.1): the TCP header and flags shown in the output (Part 1)
- [RFC 791 §3.1](https://www.rfc-editor.org/rfc/rfc791.html#section-3.1): the IPv4 header fields `-v` prints (Part 2)
- [RFC 3168 §5](https://www.rfc-editor.org/rfc/rfc3168.html#section-5): the old TOS octet is now the DS field plus two ECN bits (Part 2 fold)
- [RFC 7323](https://www.rfc-editor.org/rfc/rfc7323.html): TCP window scale (§2) and timestamps (§3) (`wscale`, `TS val`/`ecr`); [RFC 2018](https://www.rfc-editor.org/rfc/rfc2018.html): selective acknowledgment (`sackOK`)
- [The BSD Packet Filter (McCanne and Jacobson, 1993)](https://www.tcpdump.org/papers/bpf-usenix93.pdf): how capture filters run in the kernel (filter fold)
- [tcpdump(1)](https://www.tcpdump.org/manpages/tcpdump.1.html): `-d` dumps the compiled filter, the 262144-byte default snapshot length, packets "dropped by kernel" (filter and capture-position folds)
- [Wireshark wiki, Offloading](https://wiki.wireshark.org/CaptureSetup/Offloading): checksum and segmentation offload make outgoing captures show oversized packets and wrong checksums (capture-position fold)
- [tcpdump(1)](https://www.tcpdump.org/manpages/tcpdump.1.html), AUTHORS: Van Jacobson, Craig Leres and Steven McCanne of the Lawrence Berkeley National Laboratory; maintained by The Tcpdump Group (Introduction)
