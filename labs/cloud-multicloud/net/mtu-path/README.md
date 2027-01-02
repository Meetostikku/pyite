# Packet size between clouds: the transfer that hangs

## Introduction

**What goes wrong.** Every link has a maximum transmission unit (MTU), the largest packet it carries. An
Internet Protocol Security (IPsec) tunnel wraps each packet in extra headers, so the tunnel carries less
than the links around it. A sender can learn the smallest MTU on its path by Path MTU Discovery (PMTUD):
a router that must drop a packet too big for its next link sends back an Internet Control Message Protocol
(ICMP) message saying so. When that message never arrives, small packets still cross and large ones
vanish without an error: pings work, a connection opens, and a large transfer hangs. That is a **PMTUD
black hole**, and the fix this lab applies is to clamp the Transmission Control Protocol (TCP) maximum
segment size (MSS) on the path so no segment is too big to begin with.

**Where it came from.** `cloud-hybrid-primer`, in a fold in Part 2, tells the story: how PMTUD replaced the old
576-byte practice in 1990, and how Request for Comments (RFC) 2923 described its black hole in 2000.
One detail belongs to this lab: RFC 1191's authors, J. Mogul and S. Deering, credit Geof Cooper with first
suggesting the idea, in "two short paragraphs" ([RFC 1191 §1](https://www.rfc-editor.org/rfc/rfc1191.html#section-1)).

**Where it's used today.** Managed cloud Virtual Private Network (VPN) gateways clamp TCP's MSS themselves: Azure's in both directions
(Microsoft Learn, *About VPN devices for connections*), and Google Cloud VPN too (Google Cloud, *MTU
considerations*).

**Where this lab fits.** This is the second of four labs in the `cloud-multicloud-net` series, in the Cloud
area's last module. It starts from `cloud-multicloud-net-cloud-to-cloud`'s tunnels and Border Gateway
Protocol (BGP) sessions between Amazon Web Services (AWS) and Azure, with an Azure gateway you built by
hand that doesn't clamp, as a gateway you run yourself might not. After it, `cloud-multicloud-net-as-code` turns the AWS side into OpenTofu modules.

## Before you start

You should know how a TCP connection opens (a synchronize (SYN) packet, an acknowledgment (ACK), and the SYN-ACK that is both) and what an IPsec tunnel does to a packet. The lessons this lab builds on:

- `cloud-multicloud-net-cloud-to-cloud`: the series' first step; this lab starts with its solution applied, both tunnels and both BGP sessions up.
- `cloud-multicloud-primer`, Part 3: each cloud's packet sizes and why black holes appear between clouds.
- `tcp-segments-latency-pmtud` and `tcp-segments-latency-mss-clamping`: Path MTU Discovery and clamping on their own, between two routers, if they are new to you.

## Scenario

Kestrel Water's two clouds are joined. In `cloud-multicloud-net-cloud-to-cloud` you built the Azure end of two Internet Protocol Security (IPsec) tunnels between `vnet-hub`'s virtual private network (VPN) gateway and the transit gateway in Amazon Web Services (AWS), and Border Gateway Protocol (BGP) carries each side's prefixes over them. `azvm`, a virtual machine (VM) in Azure, gets the small page `hello from app1` from `app1` in the Virtual Private Cloud (VPC) `vpc-app`.

Then the reporting team tried the real job: `azvm` downloads a 2 megabyte (MB) report, `report.bin`, from `app1` every hour. The connection opens, then nothing arrives until `curl` gives up. Pings work, BGP is up. Your job: find out why only the large transfer hangs, measure how big a packet the tunnels really carry (their maximum transmission unit, MTU), and fix it the way Azure's own VPN gateway would, by clamping the Transmission Control Protocol (TCP) segment size on `azgw`.

| Node | Role | Addresses |
|---|---|---|
| `app1` | the VM in `vpc-app` (`10.20.0.0/16`) that serves `report.bin` on port 80 | `10.20.1.10`, gateway `10.20.1.1`; MTU 9001 |
| `vrouter` | `vpc-app`'s VPC router, run by the cloud; it also enforces `app1`'s security group | `eth1` `10.20.1.1` toward `app1`, `eth2` `10.255.1.0` the transit gateway attachment, `eth3` `10.250.0.21` |
| `hub` | the transit gateway `tgw` (autonomous system, AS, 64512) and the AWS end of every VPN tunnel; its route table `tgw-rt` is a Virtual Routing and Forwarding (VRF) table | `eth1` `10.255.1.1` (the attachment), `eth2` the tunnels' outside addresses `203.0.113.11`, `.13`, `.21`, `.23`, `eth3` `10.250.0.23` |
| `inet` | the Internet between the two clouds and the data center | `203.0.113.1`, `198.51.100.0`, `192.0.2.0` |
| `azgw` | **built by hand**: instance 0 of `vnet-hub`'s VPN gateway (AS 65515) and the virtual network's routing | `lo` `192.0.2.10` (public), `eth1` `192.0.2.1`, `eth2` `10.30.1.1`; tunnels `aws1` `169.254.21.2`, `aws2` `169.254.22.2` |
| `azvm` | the VM in `vnet-hub`'s subnet `workload` (`10.30.1.0/24`) that fetches the report | `10.30.1.10`, gateway `10.30.1.1`; MTU 1500 |
| `onprem1`, `lan1` | the data center's router and a host on its local area network (LAN), behind its own VPN to AWS | `198.51.100.10` (customer gateway), `192.168.10.10` |
| `ctl` | you: OpenTofu, `cloud-show` and `vpn-config`; Task 1's answer goes here | `10.250.0.10` |
| `api`, `ctrl` | the mock AWS application programming interface (API), moto, and the provider's control network | `10.250.0.5` |

## Concepts for this lab

**Maximum transmission unit (MTU).** The largest packet a link carries, Internet Protocol (IP) header included, Ethernet header not; usually 1500. Inside a VPC, AWS lets current Elastic Compute Cloud (EC2) instance types use **jumbo frames** of 9001 bytes; traffic over an internet gateway or a VPN connection is limited to 1500 (AWS, *Network MTU for your EC2 instance*). An Azure VM's default MTU is 1500 (Microsoft Learn, *TCP/IP performance tuning for Azure VMs*). The **path MTU** is the smallest MTU of all the links a packet crosses; each host knows only its own link's.

**Maximum segment size (MSS).** Each side of a TCP connection tells the other in its first packet, the SYN (synchronize), the largest segment it will receive: the MSS option, its own MTU minus 20 bytes of IP header and 20 of TCP header. `azvm`, with an MTU of 1500, offers 1460 (Microsoft Learn, *TCP/IP performance tuning*); `app1`, with 9001, offers 8961. Each side then sends segments no larger than the MSS the *other* side offered. Two things follow:

- The MSS is agreed once, in the handshake, and only TCP has one. A ping, a Domain Name System (DNS) query over the User Datagram Protocol (UDP) or a video stream has no MSS.
- Neither MSS knows anything about the path. `app1` will send 1460-byte segments to `azvm`, in 1500-byte packets, because `azvm` asked for them and `app1`'s own link carries 9001.

**Don't Fragment.** A router can split a packet too large for the next link into fragments, unless the sender set the **Don't Fragment (DF)** bit in the IP header. Linux sets DF on every TCP packet: it would rather discover the path MTU than be fragmented.

**Path MTU Discovery (Request for Comments, RFC, 1191).** The sender sends with DF set. A router that can't forward a packet that large drops it and returns an Internet Control Message Protocol (ICMP) Destination Unreachable, type 3, code 4, **"fragmentation needed and DF set"**, carrying its next hop's MTU. The sender stores that MTU for the destination and sends smaller packets.

AWS notes the message reaches an instance only if its security group allows inbound ICMP (AWS, *Network MTU for your EC2 instance*). Filter it anywhere on its way back and the sender "remains unaware" (Microsoft Learn, *TCP/IP performance tuning*), resending the same large packet: a **PMTUD black hole**. Small packets cross, large ones vanish, and nothing reports an error.

**Why the design leans on one ICMP message, and where it broke.** The authors of Path MTU Discovery wanted a simple mechanism "that works before all hosts and routers are modified". Their technique uses the DF bit and the existing ICMP "fragmentation needed and DF set" message ([RFC 1191 §1, §2](https://www.rfc-editor.org/rfc/rfc1191.html#section-1)).

The cost was a dependency on that message coming back. RFC 2923 describes the failure this lab builds: "pings and some interactive TCP connections" work, and "Bulk transfers fail with the first large packet and the connection eventually times out" ([RFC 2923 §2.1](https://www.rfc-editor.org/rfc/rfc2923.html#section-2)). The Introduction has the dates and names.

**IPsec overhead.** A route-based IPsec tunnel in tunnel mode wraps every packet in a new one. With the tunnels' proposal here, `aes256-sha256` for the Encapsulating Security Payload (ESP), each inner packet gets:

| Part | Bytes | Why |
|---|---|---|
| outer IP header | 20 | the tunnel endpoints' addresses, `203.0.113.21` and `192.0.2.10` |
| ESP header | 8 | the security parameter index (SPI), which says which tunnel, and a sequence number |
| initialization vector | 16 | one Advanced Encryption Standard (AES) block, random for each packet (Cipher Block Chaining, CBC) |
| the inner packet, padded | inner + 2, rounded up to 16 | AES encrypts in 16-byte blocks; the 2 bytes are the pad length and the next header |
| integrity check value | 16 | the SHA-256 checksum, cut to 128 bits |

**Why there is padding at all.** ESP's specification (RFC 4303, December 2005) gives two reasons. A block cipher needs its input to be a multiple of its block size, and the encrypted part must end on a 4-byte boundary so that the check value after it is aligned ([RFC 4303 §2.4](https://www.rfc-editor.org/rfc/rfc4303.html#section-2.4)). The price is that the overhead isn't one fixed number: it changes with the size of the inner packet, which is why you work out the largest inner packet instead of subtracting a constant.

The outer packet must fit the Internet's 1500, so the largest inner packet leaves room for 20 + 8 + 16 + 16 = 60 bytes and, plus 2, is a multiple of 16. You will measure it in Task 1 and check this arithmetic. AWS tabulates the result by encryption, hash, and whether network address translation (NAT) traversal adds 8 bytes of UDP (AWS, *Best practices for your customer gateway device*).

**MSS clamping.** A router that knows the tunnel is smaller than the hosts think can rewrite the MSS option in every SYN and SYN-ACK that crosses it. Both hosts then send segments that fit from the first byte, with no ICMP and no change on either host: the standard defense on tunnel ends, for TCP only. Microsoft's VPN gateway does it by itself: "MSS clamping is done bidirectionally on the Azure VPN Gateway", to 1360 bytes for IPv4 over the Internet (Microsoft Learn, *About VPN devices*).

<details class="deeper"><summary>Going deeper: what a clamp can't do, and the alternative</summary>

**Why both directions.** RFC 879 describes the MSS as an announcement from receiver to sender, "often mistakenly called a negotiation", and says each direction of data can use a different size ([RFC 879 §3](https://www.rfc-editor.org/rfc/rfc879.html)). azvm's SYN tells app1 what to send, and app1's SYN-ACK tells azvm. A clamp on only one of them protects only one direction.

**Why it's a workaround.** RFC 4459 calls MSS clamping a "hack", notes it "does not work for UDP or other protocols that have no MSS", and says it assumes all the traffic goes through tunnel endpoints that clamp ([RFC 4459 §3.2](https://www.rfc-editor.org/rfc/rfc4459.html)).

Packetization Layer Path MTU Discovery (PLPMTUD, RFC 4821) takes the other road: TCP starts small and probes with "successively larger packets", so it finds the right size even when no ICMP message arrives ([RFC 4821 §1](https://www.rfc-editor.org/rfc/rfc4821.html#section-1)). It is a change on the hosts, where a clamp is a change on one router in the middle. RFC 8900 notes that a fixed, hand-set MSS "prevents TCP from taking advantage of larger link MTUs" ([RFC 8900 §4.1](https://www.rfc-editor.org/rfc/rfc8900.html#section-4.1)). A clamp shares that cost: its 1360 holds even on a path that could carry more.

</details>

<details class="deeper"><summary>What the lab simplifies</summary>

The transit gateway on `hub` is Linux, and its tunnels are transform (XFRM) interfaces, the kernel's IPsec engine. Linux, unlike AWS's VPN attachments, does send "fragmentation needed" back for a packet that won't fit the tunnel. To give you AWS's black hole anyway, `vrouter` drops that message on its way to `app1`, as `app1`'s security group would if it had no rule allowing it: the nftables table `no-pmtud`, built by hand, not by cloudsync.

A real transit gateway clamps the MSS itself (AWS, *Transit gateway quotas*); `hub` doesn't, which is why the hang shows at all. `azgw` is built by hand and clamps nothing until Task 2, where a real Azure gateway always would.

</details>

## Part 1 — Small works, large hangs

**Why.** Before changing anything, pin the symptom down. "The VPN is broken" and "large transfers hang" lead to very different places, and the second one points straight at packet size.

**How.** Two fetches from `azvm` over the same path: the page, which fits in one small packet, and the 2 MB report, which fills packets to the full MSS. Then read each link's MTU, from `app1` to `azvm`.

```show
title: The same connection, two sizes
text: Step through azvm's two fetches from app1 before any change.
simplifies: The tunnel is drawn as one link between hub and azgw (there are two, and BGP balances over them); the TCP handshake and the ACKs are left out after the first step.
stage:
  nodes:
    app1: {at: [40, 160], kind: server, label: "app1, MTU 9001"}
    vrouter: {at: [230, 160], kind: router, label: "VPC router"}
    hub: {at: [430, 160], kind: router, label: "transit gateway"}
    azgw: {at: [700, 160], kind: gateway, label: "azgw"}
    azvm: {at: [920, 160], kind: host, label: "azvm, MTU 1500"}
  links: [app1-vrouter, {vrouter-hub: "8500"}, {hub-azgw: "IPsec, 1500"}, azgw-azvm]
tables:
  "the connection":
    columns: [field, value]
    rows: []
simulate:
  - caption: "azvm opens a TCP connection to app1. Its SYN offers MSS 1460, from its MTU of 1500; app1's SYN-ACK offers 8961, from its 9001."
    send:
      - {path: [azvm, azgw, hub, vrouter, app1], label: "SYN MSS 1460", color: "#1c7ed6"}
      - {path: [app1, vrouter, hub, azgw, azvm], label: "SYN-ACK MSS 8961", color: "#1c7ed6", at: 0.8}
    tables: {"the connection": {set: [["app1 may send up to", "1460 B of data"]]}}
  - caption: "GET / : the page is a few bytes. Request and reply fit in small packets and cross the tunnel."
    send:
      - {path: [azvm, azgw, hub, vrouter, app1], label: "GET /", color: "#e8590c"}
      - {path: [app1, vrouter, hub, azgw, azvm], label: "hello from app1", color: "#c2255c", at: 0.8}
  - caption: "GET /report.bin: app1 fills each segment to azvm's MSS of 1460 (1448 bytes of data and 12 of timestamps), a 1500-byte packet with DF set. Its own link and the attachment carry it."
    send: [{path: [app1, vrouter, hub], label: "1500 B, DF", color: "#c2255c"}]
  - caption: "hub must add ESP to it, and the outer packet would no longer fit 1500. It drops the packet and sends ICMP fragmentation needed back to app1."
    send: [{from: hub, to: vrouter, label: "ICMP frag needed", color: "#c92a2a"}]
  - caption: "vrouter drops the ICMP message, as a security group without the rule would. app1 never learns, and resends the same 1500 bytes, again and again."
    send: [{from: vrouter, to: app1, label: "ICMP frag needed", color: "#c92a2a", drop: "security group"}]
    tables: {"the connection": {set: [["app1 may send up to", "1460 B of data"], ["arrives at azvm", "the headers, no data"]]}}
```

**Predict.** `curl` in the next step stops after 10 seconds. How many of the 2,000,000 bytes do you expect to arrive: none, a few kilobytes, or about half? What decides it?

Fetch both from `azvm`. `-s` keeps `curl` quiet, `-o /dev/null` throws the body away, `-m 10` gives up after 10 seconds, and `-w` prints what arrived (`%{size_download}`) and how long it took (`%{time_total}`):

```bash on:azvm
curl -s -m 3 http://10.20.1.10/
curl -s -o /dev/null -m 10 -w 'got %{size_download} of 2000000 bytes in %{time_total} s\n' http://10.20.1.10/report.bin
```

The same fetch is the test **azvm fetches app1's 2 MB report** in **Tests**. Then read the MTU of every link on the way, from `app1` to `azvm`. `ip link show <interface>` prints the interface's flags and `mtu`; `ip -d` (details) adds what kind of interface it is, here `xfrm` with its `if_id`, the number that ties it to an IPsec security association:

```bash on:app1
ip link show eth1
```

```bash on:vrouter
ip link show eth1 | head -1; ip link show eth2 | head -1
```

```bash on:hub
ip link show eth1 | head -1; ip link show eth2 | head -1
ip -d link show type xfrm
```

```bash on:azgw
ip link show eth1 | head -1; ip -d link show aws1
```

```bash on:azvm
ip link show eth1
```

```show
title: The handshake crosses, the full-size segments don't
text: Live, before Task 1. Run the test azvm fetches app1's 2 MB report while the card is active; on azvm's link you see app1's SYN-ACK and its 206-byte header segment arrive, then nothing more from port 80.
live:
  link: azvm:eth1
  filter: tcp src port 80
  color: "#e8590c"
  after: 0
```

Last, watch what `app1` sends during a fetch. On `azvm`, capture what comes from port 80 in the background (`-c 12` stops after 12 packets, `timeout 8` after 8 seconds), fetch with a 5-second limit, and print the capture:

```bash on:azvm
(timeout 8 tcpdump -lni eth1 -c 12 'tcp src port 80' > /tmp/seg.txt 2>&1 &); sleep 1
curl -s -o /dev/null -m 5 http://10.20.1.10/report.bin; sleep 1; cat /tmp/seg.txt
```

```text
hello from app1
got 0 of 2000000 bytes in 10.002247 s
2839: eth1@if2840: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 9001 qdisc noqueue state UP mode DEFAULT group default
2840: eth1@if2839: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 9001 qdisc noqueue state UP mode DEFAULT group default
2844: eth2@if2843: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 8500 qdisc noqueue state UP mode DEFAULT group default
2843: eth1@if2844: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 8500 qdisc noqueue master tgw-rt state UP mode DEFAULT group default
2833: eth2@if2834: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue state UP mode DEFAULT group default
12: vpn1t1@eth2: <NOARP,UP,LOWER_UP> mtu 1500 qdisc noqueue master tgw-rt state UNKNOWN mode DEFAULT group default qlen 1000
    xfrm if_id 0x6f
13: vpn1t2@eth2: <NOARP,UP,LOWER_UP> mtu 1500 qdisc noqueue master tgw-rt state UNKNOWN mode DEFAULT group default qlen 1000
    xfrm if_id 0x70
2832: eth1@if2831: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue state UP mode DEFAULT group default
2: aws1@eth1: <NOARP,UP,LOWER_UP> mtu 1500 qdisc noqueue state UNKNOWN mode DEFAULT group default qlen 1000
    xfrm if_id 0x33 ...
2826: eth1@if2825: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue state UP mode DEFAULT group default
IP 10.20.1.10.80 > 10.30.1.10.55620: Flags [S.], seq 2431686109, ack 1688534899, win 62643, options [mss 8961,sackOK,TS val 2711462669 ecr 1931696328,nop,wscale 7], length 0
IP 10.20.1.10.80 > 10.30.1.10.55620: Flags [.], ack 85, win 489, options [nop,nop,TS val 2711462672 ecr 1931696332], length 0
IP 10.20.1.10.80 > 10.30.1.10.55620: Flags [P.], seq 1:207, ack 85, win 489, options [nop,nop,TS val 2711462733 ecr 1931696332], length 206: HTTP: HTTP/1.0 200 OK
IP 10.20.1.10.80 > 10.30.1.10.55620: Flags [.], ack 86, win 489, options [nop,nop,TS val 2711467713 ecr 1931701333], length 0
```

### What happened

The Predict: none. `curl` waited its full 10 seconds and counted 0 bytes of the report. The capture shows why it isn't "none at all": the handshake crossed, with `app1` offering MSS 8961, and so did the 206-byte segment of Hypertext Transfer Protocol (HTTP) headers, `200 OK`. Every later segment carried 1448 bytes (1500-byte packets), and not one reached `azvm`. What decides it is packet size, not the amount of data.

Every link's MTU looks fine on its own: 9001 in the VPC, 8500 on the attachment, 1500 from there to `azvm`.

<details class="deeper"><summary>Going deeper: what each MTU says</summary>

The MTUs follow the cloud defaults: 9001 on `app1` and the VPC router's port, 8500 on the attachment (`vrouter` `eth2`, `hub` `eth1`), 1500 from `hub`'s Internet side to `azvm`. The tunnel interfaces, `vpn1t1` and `vpn1t2` on `hub` (the Azure VPN; `vpn0t…` are the data center's) and `aws1` on `azgw`, also say 1500. That number is the interface's own limit, before ESP is added; no link here says how much room is left once it is. Each node's MTU looks fine on its own, which is why reading MTUs alone doesn't find this problem.

</details>

```quiz
question: "azvm's page fetch works and its report fetch hangs, over the same tunnels and the same TCP port. What does that rule out?"
choices:
  - text: "Routing, BGP, the tunnels' keys and the security group's port 80 rule: all of those would break the small fetch too"
    correct: true
    why: "Only something that depends on packet size treats the two fetches differently."
  - text: "Nothing: the report is just slow"
    why: "Two megabytes take well under a second on this path once packets fit; a stall to the time limit is not slowness."
  - text: "Packet size, since the page also needs a TCP connection"
    why: "The page fits in small packets. Packet size is exactly what differs between the two fetches."
```

## Part 2 — Measure the tunnel

**Why.** "It's the MTU" is a guess until you have a number. The number tells you what the tunnel really carries, whether the arithmetic in Concepts is right, and what a clamp would have to be.

**How.** `ping` can send one exact size with DF set, and so does a manual version of PMTUD. On Alpine's `ping` (iputils):

| Argument | Means |
|---|---|
| `-M do` | set DF and never fragment locally ("do" PMTU discovery); a packet too big for the path is dropped, not split |
| `-s <size>` | the ICMP payload in bytes; the packet is 28 bytes more: 20 of IP header and 8 of ICMP header |
| `-c 2` | send two requests and stop |
| `-W 1` | wait at most one second for each reply |

So `-s 1472` is a 1500-byte packet. Halve the gap between a size that fits and one that doesn't until they meet, pinging from `app1`, the report's direction.

`tracepath` does the same search for you, hop by hop, but it learns sizes only from "fragmentation needed" messages, so it is a good probe of whether they reach you. `-n` prints addresses without names, `-m 8` stops after 8 hops.

```show
title: Halving the gap
text: Step through a search for the largest packet from app1 that crosses the tunnel with DF set.
simplifies: Each probe is drawn once; ping sends two. The search's middle steps are cut short, and the exact limit is left for you to find.
stage:
  nodes:
    app1: {at: [40, 160], kind: server, label: "app1"}
    vrouter: {at: [230, 160], kind: router, label: "VPC router"}
    hub: {at: [430, 160], kind: router, label: "transit gateway"}
    azgw: {at: [700, 160], kind: gateway, label: "azgw"}
    azvm: {at: [920, 160], kind: host, label: "azvm"}
  links: [app1-vrouter, vrouter-hub, {hub-azgw: "IPsec"}, azgw-azvm]
tables:
  "the search":
    columns: [packet size, result]
    rows: []
simulate:
  - caption: "-s 1472: a 1500-byte packet with DF. It reaches hub, which can't add ESP to it; the ICMP message back is dropped at vrouter. No reply."
    send: [{path: [app1, vrouter, hub], label: "1500 B", color: "#e8590c", drop: "too big for the tunnel"}]
    tables: {"the search": {set: [["1500", "no reply"]]}}
  - caption: "-s 1172: 1200 bytes. It fits, crosses both tunnel ends, and azvm answers."
    send:
      - {path: [app1, vrouter, hub, azgw, azvm], label: "1200 B", color: "#e8590c"}
      - {path: [azvm, azgw, hub, vrouter, app1], label: "reply", color: "#c2255c", at: 1}
    tables: {"the search": {set: [["1500", "no reply"], ["1200", "reply"]]}}
  - caption: "The limit is between 1200 and 1500. Try the middle, 1350, then the middle of whichever half is left, until two sizes one byte apart give different answers."
    tables: {"the search": {set: [["1500", "no reply"], ["1200", "reply"], ["1350", "?"]]}}
```

**Predict.** From the table in Concepts, which packet size do you expect to be the largest that crosses? Will `tracepath` from `app1` report it, and will `tracepath` from `azvm` toward `app1`?

**Task 1.** Find the largest packet, in bytes and headers included, that crosses from `app1` to `azvm` with DF set, and write that number on `ctl` in `/root/answers/tunnel-mtu`.

Start with two probes far apart, then search between them:

```bash on:app1
ping -M do -c 2 -W 1 -s 8000 10.30.1.10
ping -M do -c 2 -W 1 -s 1472 10.30.1.10
ping -c 2 -W 1 -s 1472 10.30.1.10
```

When you have it, write the packet size (the `-s` value plus 28) on `ctl`:

```bash on:ctl
mkdir -p /root/answers && echo <bytes> > /root/answers/tunnel-mtu
```

Then run `tracepath` both ways, and count the lost ICMP messages at both ends:

| Command | Prints |
|---|---|
| `nft list table inet no-pmtud` on `vrouter` | the filter, with its `counter`: packets and bytes it dropped |
| `nstat -az …` on `hub` | the kernel's ICMP counters; `-a` totals since start (not since the last call), `-z` zero counters too |

```bash on:app1
timeout 25 tracepath -n -m 8 10.30.1.10
```

```bash on:azvm
timeout 25 tracepath -n -m 8 10.20.1.10
```

```bash on:vrouter
nft list table inet no-pmtud
```

```bash on:hub
nstat -az IcmpOutDestUnreachs IcmpOutMsgs
```

```text
PING 10.30.1.10 (10.30.1.10) 8000(8028) bytes of data.
2 packets transmitted, 0 received, 100% packet loss, time 1069ms
PING 10.30.1.10 (10.30.1.10) 1472(1500) bytes of data.
2 packets transmitted, 0 received, 100% packet loss, time 1014ms
PING 10.30.1.10 (10.30.1.10) 1472(1500) bytes of data.
2 packets transmitted, 0 received, 100% packet loss, time 1018ms
 1?: [LOCALHOST]                      pmtu 9001
 1:  10.20.1.1                                             0.562ms
 1:  10.20.1.1                                             0.130ms
 2:  10.20.1.1                                             0.100ms pmtu 8500
 2:  10.255.1.1                                            0.860ms
 3:  no reply
...
     Too many hops: pmtu 8500
     Resume: pmtu 8500
 1?: [LOCALHOST]                      pmtu 1500
 1:  10.30.1.1                                             1.147ms
 1:  10.30.1.1                                             0.378ms
 2:  10.30.1.1                                             1.245ms pmtu 1438
 2:  169.254.21.1                                          0.908ms
 3:  no reply
...
     Too many hops: pmtu 1438
     Resume: pmtu 1438
		oifname "eth1" icmp type destination-unreachable icmp code frag-needed counter packets 46 bytes 26496 drop comment "app1's security group: no ICMP fragmentation-needed rule"
IcmpOutMsgs                     64                 0.0
IcmpOutDestUnreachs             62                 0.0
```

### What happened

The search ends at 1438: `-s 1410` (a 1438-byte packet) gets replies, `-s 1411` (1439) doesn't. That is Concepts' arithmetic: 1438 + 2 = 1440, a multiple of 16, and 1440 + 60 = 1500 exactly; one byte more needs 16 more of padding. It is also the figure in AWS's table for AES-CBC with SHA2-256 and no NAT traversal.

<details class="deeper"><summary>The search's last two probes</summary>

```text
PING 10.30.1.10 (10.30.1.10) 1411(1439) bytes of data.
2 packets transmitted, 0 received, 100% packet loss, time 1066ms
PING 10.30.1.10 (10.30.1.10) 1410(1438) bytes of data.
1418 bytes from 10.30.1.10: icmp_seq=1 ttl=61 time=2.91 ms
1418 bytes from 10.30.1.10: icmp_seq=2 ttl=61 time=3.49 ms
2 packets transmitted, 2 received, 0% packet loss, time 1008ms
```

The reply is 1418 bytes because `ping` counts the ICMP message without the IP header: 1410 + 8.

</details>

`tracepath` from `azvm` finds 1438, because `azgw`'s message reaches it; from `app1` it stops at 8500, because `hub`'s message is dropped, which `vrouter`'s counter confirms.

<details class="deeper"><summary>Going deeper: the two tracepaths, hop by hop</summary>

The two `tracepath` runs differ. From `azvm`, `azgw` (`10.30.1.1`) answers with "fragmentation needed", MTU 1438, at hop 2. From `app1`, `vrouter` reports its own 8500 (a message it sends itself, which its forward filter doesn't see), then nothing: `hub`'s message with 1438 passes through `vrouter` and is dropped, and every later 8500-byte probe dies at the tunnel. `hub` counted 62 Destination Unreachable messages sent (since it started, the data center's included); the filter dropped 46 of them on their way to `app1`.

</details>

```quiz
question: "Without -M do, the 1500-byte ping from app1 still gets no reply. Why didn't Linux fragment it?"
choices:
  - text: "Linux's default is to set DF and fragment only for a path MTU it has learned; app1 never learned one, because the ICMP message was dropped"
    correct: true
    why: "ping's default, like TCP's, is to discover the path MTU rather than fragment. With PMTUD broken, app1 still believes its own 9001."
  - text: "ping without -M do sends smaller packets"
    why: "-s 1472 asks for the same 1500-byte packet either way; the output says 1472(1500)."
  - text: "hub refuses all fragments"
    why: "No fragment was ever sent; app1 sent whole 1500-byte packets with DF."
```

```quiz
question: "tracepath from azvm toward app1 finds the tunnel's size, and tracepath from app1 toward azvm doesn't. What explains the difference?"
choices:
  - text: "azgw's ICMP message reaches azvm; hub's message toward app1 is dropped by vrouter's filter"
    correct: true
    why: "Both tunnel ends send fragmentation needed. Only the AWS side has a security group that drops it on the way to the VM."
  - text: "The tunnels are smaller in one direction"
    why: "Both directions use the same proposal and the same Internet MTU."
  - text: "tracepath works only toward a lower MTU"
    why: "It works toward any MTU, as long as the ICMP messages come back."
```

## Part 3 — Clamp TCP's segment size at Azure's gateway

**Why.** Letting the ICMP message through `app1`'s security group would work (Part 4 tries it), but every filter on the way back would need the same rule, forever, and AWS's VPN attachments don't send the message at all. A clamp at the tunnel's end acts before the first large packet is sent, whatever happens to ICMP. Azure's gateway clamps by itself; `azgw` stands in for it.

**How.** nftables can rewrite TCP's MSS option. One table and one chain on `azgw`, and two rules: one for handshake packets that *enter* by a tunnel (the SYN-ACK from `app1`, and any SYN from the AWS side), one for those that *leave* by a tunnel (`azvm`'s SYN). That is the "bidirectional" in Microsoft's description: both hosts must learn the smaller size, so each direction's handshake packet is clamped.

| Piece | Means |
|---|---|
| `nft add table inet azure-mss` | a table of the `inet` family, which sees IPv4 and IPv6 alike; the name is yours |
| `type filter hook forward` | the chain sees packets `azgw` routes from one interface to another, not packets for `azgw` itself |
| `priority mangle` | -150: it runs before ordinary filter chains (priority 0), the conventional place to change packets |
| `policy accept` | the chain only rewrites; it lets everything through |
| `iifname '{ "aws1", "aws2" }'` / `oifname …` | the packet came in by, or goes out by, either tunnel interface (an anonymous set of names) |
| `tcp flags syn` | TCP packets with the SYN flag set: the SYN and the SYN-ACK, the only ones that carry an MSS |
| `tcp option maxseg size set 1360` | rewrite the MSS option's value to 1360, Microsoft's figure for IPv4 over the Internet; the TCP checksum is fixed up |

<details class="deeper"><summary>Going deeper: why 1360 and not the exact limit</summary>

Why 1360 and not the tunnel's exact limit? A clamp should leave room: 1360 + 40 bytes of headers is a 1400-byte packet, under the limit you measured, with space left for the 8 bytes of NAT traversal, a second encapsulation or a different algorithm after a change. Microsoft's figure is the same for every gateway, whatever the peer negotiates.

</details>

```show
title: The handshake, clamped both ways
text: Step through azvm's connection to app1 after Task 2.
simplifies: The tunnel is drawn as one link; the data segments are drawn once, not 1,500 times.
stage:
  nodes:
    app1: {at: [40, 160], kind: server, label: "app1"}
    vrouter: {at: [230, 160], kind: router, label: "VPC router"}
    hub: {at: [430, 160], kind: router, label: "transit gateway"}
    azgw: {at: [700, 160], kind: gateway, label: "azgw, clamps"}
    azvm: {at: [920, 160], kind: host, label: "azvm"}
  links: [app1-vrouter, vrouter-hub, {hub-azgw: "IPsec"}, azgw-azvm]
tables:
  "the connection":
    columns: [field, value]
    rows: []
simulate:
  - caption: "azvm's SYN offers MSS 1460. It leaves azgw by aws1: the oifname rule rewrites the option to 1360."
    send:
      - {from: azvm, to: azgw, label: "SYN MSS 1460", color: "#1c7ed6"}
      - {path: [azgw, hub, vrouter, app1], label: "SYN MSS 1360", color: "#2b8a3e", at: 0.5}
    tables: {"the connection": {set: [["app1 may send up to", "1360 B of data"]]}}
  - caption: "app1's SYN-ACK offers 8961. It enters azgw by aws1: the iifname rule rewrites it to 1360 as well."
    send:
      - {path: [app1, vrouter, hub, azgw], label: "SYN-ACK MSS 8961", color: "#1c7ed6"}
      - {from: azgw, to: azvm, label: "SYN-ACK MSS 1360", color: "#2b8a3e", at: 1}
    tables: {"the connection": {set: [["app1 may send up to", "1360 B of data"], ["azvm may send up to", "1360 B of data"]]}}
  - caption: "app1 sends the report in 1400-byte packets: 1348 bytes of data, 12 of TCP timestamps, 40 of headers. They fit the tunnel, and no ICMP message is needed."
    send: [{path: [app1, vrouter, hub, azgw, azvm], label: "1400 B", color: "#c2255c"}]
```

```show
title: SYN and SYN-ACK on azvm's link, clamped
text: Live, after Task 2. Run the test azvm fetches app1's 2 MB report while the card is active; each handshake packet on azvm's link carries its MSS option, 1460 going out and 1360 coming back.
live:
  link: azvm:eth1
  filter: "tcp port 80 and tcp[tcpflags] & tcp-syn != 0"
  color: "#1c7ed6"
  after: 2
```

**Predict.** After Task 2, which MSS does `app1` see in `azvm`'s SYN, and which does `azvm` see in `app1`'s SYN-ACK? Will the large ping from Part 2 (`ping -M do -s 1472`) work now?

**Task 2.** On `azgw`, clamp TCP's MSS to 1360 on SYNs entering and leaving by both tunnels.

```bash on:azgw
nft add table inet azure-mss
nft 'add chain inet azure-mss forward { type filter hook forward priority mangle; policy accept; }'
nft add rule inet azure-mss forward iifname '{ "aws1", "aws2" }' tcp flags syn tcp option maxseg size set 1360
nft add rule inet azure-mss forward oifname '{ "aws1", "aws2" }' tcp flags syn tcp option maxseg size set 1360
nft list table inet azure-mss
```

Now watch a handshake cross `azgw`. Start a capture on all of `azgw`'s interfaces (`-i any`) for the SYN and SYN-ACK only, `-c 6` packets at most, `-l` printing each line as it comes, `-n` without names; the filter `tcp[tcpflags] & tcp-syn != 0` reads the TCP flags byte and keeps packets with SYN set:

```bash on:azgw
timeout 20 tcpdump -lni any -c 6 'tcp port 80 and tcp[tcpflags] & tcp-syn != 0'
```

Within 20 seconds, fetch the report from `azvm`:

```bash on:azvm
curl -s -o /dev/null -m 10 -w 'got %{size_download} of 2000000 bytes in %{time_total} s\n' http://10.20.1.10/report.bin
```

Then look at the data segments themselves, as in Part 1, this time only those over 1000 bytes (`greater 1000`):

```bash on:azvm
(timeout 8 tcpdump -lni eth1 -c 6 'tcp src port 80 and greater 1000' > /tmp/seg.txt 2>&1 &); sleep 1
curl -s -o /dev/null -m 5 http://10.20.1.10/report.bin; sleep 1; cat /tmp/seg.txt
```

```text
table inet azure-mss {
	chain forward {
		type filter hook forward priority mangle; policy accept;
		iifname { "aws1", "aws2" } tcp flags syn tcp option maxseg size set 1360
		oifname { "aws1", "aws2" } tcp flags syn tcp option maxseg size set 1360
	}
}
eth2  In  IP 10.30.1.10.33662 > 10.20.1.10.80: Flags [S], seq 2243451222, win 64240, options [mss 1460,sackOK,TS val 1477417365 ecr 0,nop,wscale 7], length 0
aws1  Out IP 10.30.1.10.33662 > 10.20.1.10.80: Flags [S], seq 2243451222, win 64240, options [mss 1360,sackOK,TS val 1477417365 ecr 0,nop,wscale 7], length 0
aws1  In  IP 10.20.1.10.80 > 10.30.1.10.33662: Flags [S.], seq 1030056775, ack 2243451223, win 62643, options [mss 8961,sackOK,TS val 3035664113 ecr 1477417365,nop,wscale 7], length 0
eth2  Out IP 10.20.1.10.80 > 10.30.1.10.33662: Flags [S.], seq 1030056775, ack 2243451223, win 62643, options [mss 1360,sackOK,TS val 3035664113 ecr 1477417365,nop,wscale 7], length 0
got 2000000 of 2000000 bytes in 0.095885 s
IP 10.20.1.10.80 > 10.30.1.10.38050: Flags [.], seq 412854434:412855782, ack 1907441241, win 489, options [nop,nop,TS val 3043772037 ecr 438892493], length 1348: HTTP
IP 10.20.1.10.80 > 10.30.1.10.38050: Flags [.], seq 1348:2696, ack 1, win 489, options [nop,nop,TS val 3043772037 ecr 438892493], length 1348: HTTP
IP 10.20.1.10.80 > 10.30.1.10.38050: Flags [.], seq 2696:4044, ack 1, win 489, options [nop,nop,TS val 3043772037 ecr 438892493], length 1348: HTTP
```

To see how often the rules fire, give them a `counter`: an nftables statement that counts the packets and bytes a rule matched. Replace the two rules with counting ones, fetch again, and list the table:

```bash on:azgw
nft flush chain inet azure-mss forward
nft add rule inet azure-mss forward iifname '{ "aws1", "aws2" }' tcp flags syn counter tcp option maxseg size set 1360
nft add rule inet azure-mss forward oifname '{ "aws1", "aws2" }' tcp flags syn counter tcp option maxseg size set 1360
```

```bash on:azvm
curl -s -o /dev/null -m 10 -w 'got %{size_download} of 2000000 bytes in %{time_total} s\n' http://10.20.1.10/report.bin
```

```bash on:azgw
nft list table inet azure-mss
```

```text
got 2000000 of 2000000 bytes in 0.124293 s
table inet azure-mss {
	chain forward {
		type filter hook forward priority mangle; policy accept;
		iifname { "aws1", "aws2" } tcp flags syn counter packets 1 bytes 60 tcp option maxseg size set 1360
		oifname { "aws1", "aws2" } tcp flags syn counter packets 1 bytes 60 tcp option maxseg size set 1360
	}
}
```

### What happened

The Predict, from the capture: `azvm`'s SYN arrives on `eth2` with MSS 1460 and leaves by `aws1` with 1360; `app1`'s SYN-ACK arrives by `aws1` with 8961 and leaves on `eth2` with 1360. Each host only ever sees the clamped value from the other, and neither changed a setting.

`app1` now sends 1348 bytes of data per segment: the MSS of 1360 less the 12 bytes of TCP timestamp options (`TS val`) that every segment carries, so each packet is 1348 + 12 + 40 = 1400 bytes, 38 under the tunnel's 1438. The whole report arrives in about a tenth of a second instead of nothing in 10.

<details class="deeper"><summary>Going deeper: what the counters say</summary>

The counters show the clamp's cost: one packet each per connection, the SYN on the way out and the SYN-ACK on the way in, 60 bytes each. Everything after the handshake passes the chain untouched. And the large ping still fails: `-s 1411` from `app1` gets no reply after Task 2, because ICMP has no MSS to clamp.

</details>

```quiz
question: "Why does the clamp need a rule for packets leaving by the tunnels as well as one for packets entering?"
choices:
  - text: "Each host sends according to the MSS in the other's handshake packet: app1 learns from azvm's SYN (leaving azgw by a tunnel), azvm from app1's SYN-ACK (entering)"
    correct: true
    why: "Clamping only the SYN-ACK would protect uploads from azvm, not the report app1 sends. Microsoft clamps bidirectionally for that reason."
  - text: "nftables can't match a packet in both directions with one rule"
    why: "A rule could match both with a set of conditions; the point is that both handshake packets must be clamped, not how many rules it takes."
  - text: "The second rule is for IPv6"
    why: "Both rules are in an inet table and see IPv4 and IPv6 alike; they differ in direction."
```

```quiz
question: "After Task 2, ping -M do -s 1472 from app1 to azvm still gets no reply. Why?"
choices:
  - text: "ICMP has no MSS: the clamp changes only TCP handshakes, and the 1500-byte ping still doesn't fit the tunnel"
    correct: true
    why: "Clamping fixes TCP. UDP and ICMP still depend on PMTUD, or on applications that send small packets."
  - text: "The clamp is applied only to azvm's traffic"
    why: "It applies to every TCP handshake crossing the tunnels; the ping is not TCP."
  - text: "app1 cached the old path MTU"
    why: "app1 never learned a path MTU: the ICMP message is still dropped."
```

## Part 4 — Compare runs: clamp or ICMP

**Why.** There are two ways out of a black hole: make the hosts send small enough segments from the start (the clamp), or let the "too big" message through so the sender can learn (PMTUD). Seeing each one alone, and both together, shows which one rescued the transfer and what each costs.

**How.** Open **Experiments → Runs**. It has two levers, and each run fetches the report once from `azvm` after `app1` forgets any path MTU it learned (`ip route flush cache`):

| Lever | Choices | What it changes |
|---|---|---|
| **MSS clamp on azgw** | `1360, as Azure` (Task 2's rules) or `Off` (the table `azure-mss` deleted) | whether the handshake tells `app1` to send small segments |
| **ICMP fragmentation needed to app1** | `Filtered` (the table `no-pmtud`) or `Passes` (the table deleted) | whether `hub`'s "too big" message reaches `app1` |

Each run shows **Delivered** (the megabytes that reached `azvm`) and **Time** (curl's total time; 10 s means it hit its limit). **Reset** puts back the clamp and the filter as Task 2 left them.

```show
title: Two ways out of the black hole
text: Step through a fetch with the clamp off and the ICMP message passing.
simplifies: The data segments are drawn as one packet before and one after app1 learns; the retransmission timer is not drawn to scale.
stage:
  nodes:
    app1: {at: [40, 160], kind: server, label: "app1"}
    vrouter: {at: [230, 160], kind: router, label: "VPC router"}
    hub: {at: [430, 160], kind: router, label: "transit gateway"}
    azgw: {at: [700, 160], kind: gateway, label: "azgw, no clamp"}
    azvm: {at: [920, 160], kind: host, label: "azvm"}
  links: [app1-vrouter, vrouter-hub, {hub-azgw: "IPsec"}, azgw-azvm]
tables:
  "app1: route cache for 10.30.1.10":
    columns: [field, value]
    rows: [["mtu", "(none)"]]
simulate:
  - caption: "No clamp: app1 sends 1460-byte segments, as azvm asked. hub can't fit the first one into the tunnel."
    send: [{path: [app1, vrouter, hub], label: "1500 B, DF", color: "#c2255c", drop: "too big for the tunnel"}]
  - caption: "hub's fragmentation needed carries the size that fits. With the filter off, vrouter delivers it to app1."
    send: [{path: [hub, vrouter, app1], label: "ICMP frag needed", color: "#c92a2a"}]
    tables: {"app1: route cache for 10.30.1.10": {set: [["mtu", "the tunnel's limit"]]}}
  - caption: "app1 stores the path MTU for azvm, cuts its segments to fit, and resends. The rest of the report flows."
    send: [{path: [app1, vrouter, hub, azgw, azvm], label: "smaller segments", color: "#c2255c"}]
```

**Predict.** Of the four combinations, which ones deliver the whole report? With the clamp off and ICMP passing, do you expect the fetch to take noticeably longer than with the clamp on?

Run all four combinations and pin each result. Then look at the one that uses PMTUD by hand: turn the clamp off and let the ICMP message through, fetch, and read what `app1` learned. `ip route get 10.30.1.10` prints the route `app1` would use for `azvm` and, once PMTUD has worked, the path MTU it stored for it (`mtu`, with an `expires` time):

```bash on:azgw
nft delete table inet azure-mss
```

```bash on:vrouter
nft delete table inet no-pmtud
```

```bash on:app1
ip route flush cache; ip route get 10.30.1.10
```

```bash on:azvm
curl -s -o /dev/null -m 10 -w 'got %{size_download} of 2000000 bytes in %{time_total} s\n' http://10.20.1.10/report.bin
```

```bash on:app1
ip route get 10.30.1.10
timeout 25 tracepath -n -m 8 10.30.1.10
```

```text
10.30.1.10 via 10.20.1.1 dev eth1 src 10.20.1.10 uid 0
    cache
got 2000000 of 2000000 bytes in 0.097268 s
10.30.1.10 via 10.20.1.1 dev eth1 src 10.20.1.10 uid 0
    cache expires 595sec mtu 1438
 1?: [LOCALHOST]                      pmtu 9001
 1:  10.20.1.1                                             0.154ms
 1:  10.20.1.1                                             0.036ms
 2:  10.20.1.1                                             0.143ms pmtu 8500
 2:  10.255.1.1                                            0.141ms
 3:  10.255.1.1                                            0.053ms pmtu 1500
 3:  10.255.1.1                                            0.068ms pmtu 1438
 3:  169.254.21.2                                          0.234ms
 4:  10.30.1.10                                            0.167ms reached
     Resume: pmtu 1438 hops 4 back 4
```

When you are done, press **Reset** in **Runs**: it puts back both the clamp and the filter. (Task 2's commands on `azgw` alone also bring back the clamp, which is all **Verify** needs.)

### What happened

The clamp with the filter (Task 2) delivered the report, and so did no clamp with the message passing; no clamp with the filter, the lab's start, left `azvm` with 0 bytes. The fourth run, clamp and message both, needs no ICMP at all, so it delivers like Task 2. With PMTUD alone the report took 0.097 s here, against 0.096 s with the clamp: the first too-big segment and the ICMP message's round trip cost nothing you can see on a path this short.

`app1` now holds a cached path MTU of 1438 for `azvm`, learned from `hub`'s message, and `tracepath` reaches `azvm`.

<details class="deeper"><summary>Going deeper: what app1 learned</summary>

`ip route get` shows what PMTUD left behind on `app1`: a cached `mtu 1438` for `10.30.1.10`, the number from Task 1, learned from `hub`'s message, and it `expires` in about 10 minutes, after which `app1` tries the full size again. `tracepath` now walks the whole path: `hub` (`10.255.1.1`) reports 1500 for the tunnel interface, then 1438 once ESP is counted, and the next hop is `169.254.21.2`, `azgw`'s end of tunnel 1. The fix works, but only as long as every filter between `hub` and `app1` lets that message through; the clamp doesn't depend on any of them.

</details>

```quiz
question: "With the clamp off and ICMP passing, the report arrives. Why does Kestrel still want the clamp?"
choices:
  - text: "PMTUD depends on every firewall and security group on the way back letting the message through, now and after every change; the clamp works whatever happens to ICMP"
    correct: true
    why: "One forgotten rule anywhere in the path brings the black hole back. Azure clamps by itself for that reason, and a gateway you build should too."
  - text: "PMTUD is slower in every case"
    why: "It costs one lost packet and a round trip, then runs at full speed; the reason is reliability, not speed."
  - text: "PMTUD doesn't work over IPsec"
    why: "It just worked: hub sent the message, and app1 learned from it."
```

## The real cloud against what we built

| | Real AWS and Azure | This lab |
|---|---|---|
| MTU inside the AWS VPC | jumbo frames, 9001, on current instance types | `app1` and `vrouter`'s `eth1` at 9001 |
| Transit gateway attachment | 8500 between VPCs; 1500 for VPN traffic | `vrouter`–`hub` at 8500 |
| AWS tunnel's inner MTU | from AWS's table by algorithm: 1438 for AES-CBC with SHA2-256 without NAT traversal | whatever the kernel leaves after ESP; measured in Task 1 |
| AWS sends "fragmentation needed" | not on VPN attachments: no PMTUD there | `hub` sends it, `vrouter`'s `no-pmtud` drops it before `app1` |
| AWS clamps the MSS | the transit gateway "enforces … MSS clamping for all packets" (no value stated) | `hub` doesn't clamp |
| Azure clamps the MSS | always, both ways: 1360 IPv4, 1340 IPv6 over the Internet | your two rules on `azgw`, IPv4 1360 only |
| Azure VM MTU | 1500 by default; larger only inside the virtual network | `azvm` at 1500 |

**Each provider's own figures.** All from the pages in **Reference**; a dash means the page gives none.

| | AWS | Azure | Google Cloud |
|---|---|---|---|
| default MTU inside the network | 9001 jumbo frames for supported instances; all types support 1500 | 1500 | 1460 (settable from 1300 to 8896) |
| larger MTU | inside the VPC; 8500 over a transit gateway between VPCs | only inside the virtual network, up to 9000 on Azure's own network adapter (3900 on Mellanox); not through gateways | up to 8896 inside the network; Cloud VPN carries no jumbo frames |
| VPN traffic | 1500 over VPN connections | — | gateway MTU 1460 for the encapsulated packet |
| inside the tunnel | at most MTU 1446 and MSS 1406, less by algorithm (table from 1406 to 1446) | — | payload MTU 1406 for IPv4 with Authenticated Encryption with Associated Data (AEAD) ciphers (1398 with NAT traversal) |
| MSS clamping | by the transit gateway, no value stated; set MTU and MSS on your device from AWS's table | by the gateway, both ways: 1360 IPv4, 1340 IPv6 over the Internet, 1250 over ExpressRoute; Microsoft suggests a device clamp of 1350 and a tunnel MTU of 1400 | by Cloud VPN, no separate value stated |
| "fragmentation needed" | no PMTUD on Site-to-Site VPN connections | — | sent by the gateway when DF is set |
| fragmentation | fragment before encryption on your device | — | not after encapsulation; prefragment on the peer |

## Summary

- Every link on the path had a reasonable MTU on its own, and the large transfer still hung, because no link's MTU shows how much room is left once ESP is added.
- A small page and a large report used the same path and port. Only packet size differed, which ruled out routing, BGP, the keys and the port 80 rule.
- You measured the tunnel with DF pings: 1438 bytes cross and 1439 don't. The arithmetic agrees, since 1438 + 2 is a multiple of 16, and 1440 + 60 = 1500.
- Path MTU Discovery depends on one ICMP message coming back. When a filter drops it, the sender keeps resending the same large packet: a PMTUD black hole.
- Each host sends segments no larger than the MSS the other one announced, so a clamp must rewrite both the SYN and the SYN-ACK.
- With the clamp at 1360 the whole report arrived in about a tenth of a second, in 1400-byte packets, and neither host changed a setting.
- Letting the ICMP message through rescued the transfer too, but only for as long as every filter on the way back allows it. The clamp doesn't depend on ICMP, and it helps TCP only.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| MTU | the largest packet a link carries, IP header included | Concepts for this lab |
| Path MTU | the smallest MTU of all the links a packet crosses | Concepts for this lab |
| Jumbo frames | the 9001-byte packets AWS allows inside a VPC | Concepts for this lab |
| MSS | the largest TCP segment a host will receive, announced in its SYN: its MTU minus 40 bytes | Concepts for this lab |
| Don't Fragment (DF) | the IP header bit that forbids routers to split the packet | Concepts for this lab |
| Path MTU Discovery (PMTUD) | a sender learns the path MTU from the ICMP message a router returns when it drops a DF packet | Concepts for this lab |
| PMTUD black hole | small packets cross, large ones vanish, and nothing reports an error | Concepts for this lab |
| ESP padding | bytes added so that the encrypted part is a multiple of the cipher's block size | Concepts for this lab |
| MSS clamping | a router rewrites the MSS option in every SYN and SYN-ACK that crosses it | Concepts for this lab |

## Verify

```console
labctl check cloud-multicloud-net-mtu-path
```

## Security lens

- **Don't block all ICMP.** "Fragmentation needed" is an error message the network needs, not noise. AWS notes an instance receives it only if its security group allows inbound ICMP, and a network access control list (ACL) that blocks ICMP breaks PMTUD the same way. Allow type 3 code 4 (and ICMPv6 Packet Too Big) inbound; you lose nothing by letting a router tell you a packet was too big.
- **A clamp you build is a rule you own.** On a managed gateway the clamp is the provider's, always on. On a gateway built on a VM or an appliance, it is one more rule that a rebuild, a new tunnel interface or a renamed interface can silently drop. Test with a large transfer after every change, not a ping.

## Further consideration

1. The tunnels here don't use NAT traversal. If `azgw` sat behind a NAT, ESP would travel inside UDP port 4500, 8 bytes more. Would the 1360 clamp still fit? What would Task 1's answer become? (AWS's table has a row for each.)
2. The clamp is IPv4 only, with 1360. Microsoft clamps IPv6 to 1340. Why does IPv6 need 20 bytes less, and what would you change in Task 2's rules to do the same in the `inet` table?
3. A UDP-based application (a video stream, or DNS answers larger than the path) crosses the same tunnels. The clamp doesn't help it. What would, and which side would have to change?
4. `hub` stands in for a transit gateway that doesn't clamp. AWS says its transit gateway clamps all packets. Would Kestrel have seen this problem at all with real AWS and real Azure gateways at both ends, and where in a real network would it come back?

## Reference

- [RFC 1191](https://www.rfc-editor.org/rfc/rfc1191.html) (J. Mogul, S. Deering, November 1990): Path MTU Discovery, the DF bit, the "fragmentation needed and DF set" message carrying the next hop's MTU; §1, the 576-byte practice before it, the goal of a simple mechanism, and Geof Cooper's first suggestion (Introduction, Concepts, Parts 2 and 4)
- [RFC 2923 §2.1](https://www.rfc-editor.org/rfc/rfc2923.html#section-2) (K. Lahey, September 2000): the PMTUD black hole and its symptoms (Introduction, Concepts)
- [RFC 879](https://www.rfc-editor.org/rfc/rfc879.html) (J. Postel, November 1983), §3: the MSS as an announcement, independent in each direction (Concepts)
- [RFC 4459](https://www.rfc-editor.org/rfc/rfc4459.html) (P. Savola, April 2006), §3.2: MSS clamping as a workaround and its limits (Concepts)
- [RFC 4821](https://www.rfc-editor.org/rfc/rfc4821.html) (M. Mathis, J. Heffner, March 2007), §1: PLPMTUD, probing without ICMP (Concepts)
- [RFC 8900 §4.1](https://www.rfc-editor.org/rfc/rfc8900.html#section-4.1) (R. Bonica et al., September 2020): TCP without fragmentation, the cost of a fixed MSS (Concepts)
- [RFC 792](https://www.rfc-editor.org/rfc/rfc792.html): ICMP Destination Unreachable, type 3, code 4 (Concepts)
- [RFC 9293 §3.7.1](https://www.rfc-editor.org/rfc/rfc9293.html#section-3.7.1): TCP's maximum segment size option, sent in the SYN (Concepts, Part 3)
- [RFC 4303](https://www.rfc-editor.org/rfc/rfc4303.html): ESP's header, initialization vector, padding, pad length, next header and integrity check value; §2.4, why there is padding (Concepts, Part 2)
- [AWS, *Network maximum transmission unit (MTU) for your EC2 instance*](https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/network_mtu.html): jumbo frames (9001), 1500 over internet gateways and VPN connections, the ICMP message, security groups and network ACLs (Concepts, comparison, Security lens)
- [AWS, *AWS Site-to-Site VPN quotas*](https://docs.aws.amazon.com/vpn/latest/s2svpn/vpn-limits.html): MTU 1446 and MSS 1406 at most, less with some algorithms, no Path MTU Discovery (comparison)
- [AWS, *Best practices for an AWS Site-to-Site VPN customer gateway device*](https://docs.aws.amazon.com/vpn/latest/s2svpn/cgw-best-practice.html): the MTU and MSS table by algorithm, the DF flag, fragmenting before encryption (Concepts, comparison, Further consideration)
- [AWS, *AWS Transit Gateway quotas*](https://docs.aws.amazon.com/vpc/latest/tgw/transit-gateway-quotas.html): 8500 between VPCs, 1500 over VPN, MSS clamping for all packets, PMTUD only on VPC and Connect attachments (Concepts, comparison)
- [Microsoft Learn, *About VPN devices for connections*](https://learn.microsoft.com/en-us/azure/vpn-gateway/vpn-gateway-about-vpn-devices): the bidirectional MSS clamp, 1360 and 1340 over the Internet, 1250 over ExpressRoute (Introduction, Concepts, Part 3, comparison)
- [Microsoft Learn, *TCP/IP performance tuning for Azure VMs*](https://learn.microsoft.com/en-us/azure/virtual-network/virtual-network-tcpip-performance-tuning): default MTU 1500 and MSS 1460, blocked ICMP leaves the sender unaware, the suggested 1350 clamp and 1400 tunnel MTU (Concepts, comparison)
- [Microsoft Learn, *Configure MTU for virtual machines in Azure*](https://learn.microsoft.com/en-us/azure/virtual-network/how-to-virtual-machine-mtu): larger MTUs only inside the virtual network, by adapter, not through gateways (comparison)
- [Google Cloud, *MTU considerations*](https://docs.cloud.google.com/network-connectivity/docs/vpn/concepts/mtu-considerations): Cloud VPN's gateway MTU 1460, payload MTUs, MSS clamping, ICMP when DF is set, prefragmentation (Introduction, comparison)
- [Google Cloud, *Maximum transmission unit*](https://docs.cloud.google.com/vpc/docs/mtu): default 1460, 1300 to 8896, no jumbo frames over Cloud VPN (comparison)
