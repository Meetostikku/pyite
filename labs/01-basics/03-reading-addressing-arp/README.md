# IPv4 addressing, subnetting and ARP

Before a host can send a single IPv4 packet, it has to answer two questions: *is the destination on
my own subnet or behind a router?* and *what hardware address do I put on the Ethernet frame?* This
lesson covers the whole mechanism behind both answers: Classless Inter-Domain Routing (CIDR)
prefixes, subnetting by hand, host routing decisions, Media Access Control (MAC) anatomy, and the
Address Resolution Protocol (ARP) with its cache state machine.

## IPv4 addresses, prefixes and masks

An Internet Protocol version 4 (IPv4) address is a 32-bit number written as four 8-bit **octets**
in decimal (`0` to `255`), separated by dots. Every address has two parts: a **network prefix** on
the left that identifies the subnet, and a **host identifier** on the right that identifies one
interface on that subnet.

Under Classless Inter-Domain Routing (CIDR, Request for Comments, RFC, 4632), the boundary can sit
at any bit from `/0` to `/32`. The **prefix length** (such as `/26`) counts how many leading bits
belong to the network. Written as a **subnet mask**, those same bits are `1`s followed by `0`s for
the host bits.

```mermaid
block-beta
  columns 4
  O1["192<br/>11000000"] O2["168<br/>10101000"] O3["30<br/>00011110"] O4["70<br/>01000110"]
  N["network prefix: 26 bits"]:3 H["host: 6 bits"]:1
```

To find the **network address** of any host, the operating system performs a **bitwise AND** between
the IP address and the subnet mask (keeping every bit where the mask is `1` and zeroing every bit
where the mask is `0`):

```text
IP address:   192.168.30.70   = 11000000.10101000.00011110.01|000110
Mask (/26):   255.255.255.192 = 11111111.11111111.11111111.11|000000
---------------------------------------------------------------------
Bitwise AND:  192.168.30.64   = 11000000.10101000.00011110.01|000000  (network)
All-1s host:  192.168.30.127  = 11000000.10101000.00011110.01|111111  (broadcast)
```

In every ordinary subnet, two addresses are reserved: the all-zeros host address names the
**network** itself, and the all-ones host address is the **directed broadcast** address ("every host
on this subnet"). Everything in between is usable. So a subnet with $h = 32 - p$ host bits holds
$2^h$ total addresses and $2^h - 2$ usable host addresses.

| Prefix | Dotted mask | Host bits ($h$) | Block size ($2^h$) | Usable hosts ($2^h - 2$) | Typical use |
|---|---|---|---|---|---|
| `/24` | `255.255.255.0` | 8 | 256 | 254 | Standard office local area network (LAN) |
| `/25` | `255.255.255.128` | 7 | 128 | 126 | Medium LAN |
| `/26` | `255.255.255.192` | 6 | 64 | 62 | Small office or floor |
| `/27` | `255.255.255.224` | 5 | 32 | 30 | Server or management Virtual LAN (VLAN) |
| `/28` | `255.255.255.240` | 4 | 16 | 14 | Small Demilitarized Zone (DMZ) |
| `/30` | `255.255.255.252` | 2 | 4 | 2 | Classic router-to-router link |
| `/31` | `255.255.255.254` | 1 | 2 | 2 (RFC 3021) | Modern point-to-point router link |
| `/32` | `255.255.255.255` | 0 | 1 | 1 | Host route or router loopback |

Why does a `/31` have 2 usable addresses instead of 0? On a point-to-point link between two routers,
there is no multi-access LAN and no need for a subnet broadcast address, so RFC 3021 lets both
addresses (for example `10.0.0.0` and `10.0.0.1`) be assigned to the two ends, cutting link address
usage in half.

### Subnetting by hand: the four-step method

Suppose you are given `172.16.4.140/26` and asked for its subnet, broadcast and usable range:

1. **Find the block size:** $32 - 26 = 6$ host bits, so $2^6 = 64$ addresses per block.
2. **List block boundaries** in the interesting octet (the fourth octet for `/24`–`/32`): `.0`, `.64`,
   `.128`, `.192`.
3. **Locate the address:** `140` falls between `128` and `192`, so the network address is
   `172.16.4.128/26`.
4. **Find broadcast and usable range:** The broadcast is one less than the next block (`192 − 1 =
   191`), so `172.16.4.191`. Usable hosts run from `172.16.4.129` through `172.16.4.190`.

When planning several subnets of different sizes from one block — **Variable-Length Subnet Masking
(VLSM)** — allocate the **largest** subnet first. Because every subnet must start on a multiple of
its own block size, placing large blocks first guarantees they align cleanly without leaving
fragmented gaps.

### Private vs public addresses

RFC 1918 reserves three blocks for private internal networks: `10.0.0.0/8`, `172.16.0.0/12`
(`172.16.0.0`–`172.31.255.255`) and `192.168.0.0/16`. Anyone can reuse them inside an office or home
without coordinating with a registry, and Internet routers refuse to carry them. Documentation
examples use RFC 5737 blocks (`192.0.2.0/24`, `198.51.100.0/24`, `203.0.113.0/24`), and
`169.254.0.0/16` (RFC 3927) is link-local, used when automatic addressing fails.

## Near or far: how a host routes a packet

Every host keeps a small routing table (RFC 1122 §3.3.1). Configuring an IP address and prefix on an
interface automatically installs a **connected** (on-link) route for that subnet. Configuring a
**default gateway** installs a `0.0.0.0/0` catch-all route pointing at a router on that same subnet.

When the host sends a packet, it looks up the destination IP using **longest-prefix match**:

```mermaid
flowchart TD
  P["Destination IP"] --> M{"Matches connected<br/>subnet prefix?"}
  M -- "yes (near)" --> N["Next hop = Destination IP<br/>resolve destination's MAC via ARP"]
  M -- "no (far)" --> D{"Default gateway<br/>configured?"}
  D -- "yes" --> G["Next hop = Gateway IP<br/>resolve gateway's MAC via ARP"]
  D -- "no" --> E["Drop: Network is unreachable"]
```

Notice two crucial consequences. First, **the default gateway must be on the host's own subnet**: if
it were not, the host would have no way to ARP for it. Second, **the host's own prefix length drives
the decision**. If a host is accidentally configured with `/16` instead of `/24` on `192.168.10.12`,
it believes `192.168.20.10` is on its own LAN and broadcasts ARP for `192.168.20.10` instead of
handing the packet to its gateway. The router ignores an ARP request for another interface's subnet
(unless proxy ARP is enabled), so traffic dies silently.

## MAC addresses and the Ethernet LAN

Once the host knows the next-hop IP address (either the destination itself or the gateway), it needs
that interface's 48-bit **MAC address** to fill in the Ethernet Destination MAC field.

A MAC address is written as six hexadecimal bytes (`aa:c1:ab:d7:f6:9b`). The first three bytes are
the **Organizationally Unique Identifier (OUI)** assigned by the Institute of Electrical and
Electronics Engineers (IEEE) to the hardware vendor; the last three are a vendor-assigned serial
number. Two bits in the very first byte have special meaning (RFC 9542 §2):

- **Bit 0 (least significant bit) — Individual/Group (I/G):** `0` means **unicast** (one interface);
  `1` means **multicast** (a group of interfaces). All-ones `ff:ff:ff:ff:ff:ff` is the **broadcast**
  address, accepted by every interface on the LAN.
- **Bit 1 — Universal/Local (U/L):** `0` means burned-in globally unique (from a vendor's OUI); `1`
  means **locally administered** (chosen by software, virtual machines, containers or Wi-Fi privacy
  randomisation).

For example, in `aa:c1:ab:d7:f6:9b`, the first byte `0xaa` is `10101010` in binary: bit 0 is `0`
(unicast) and bit 1 is `1` (locally administered).

## Address Resolution Protocol (ARP)

**ARP** (RFC 826) maps a known IPv4 address to an unknown MAC address on the same LAN. An ARP
message rides directly inside an Ethernet frame with EtherType `0x0806` (no IP header!) and is
exactly **28 bytes** long for IPv4 over Ethernet:

```figure
type: header
title: ARP message for IPv4 over Ethernet (RFC 826)
fields:
  - {name: Hardware Type, short: HTYPE, bits: 16, value: 1, about: "Kind of link: 1 is Ethernet"}
  - {name: Protocol Type, short: PTYPE, bits: 16, value: "0x0800", about: "Protocol being resolved: 0x0800 is IPv4"}
  - {name: Hardware Address Length, short: HLEN, bits: 8, value: 6, about: "MAC address size in bytes"}
  - {name: Protocol Address Length, short: PLEN, bits: 8, value: 4, about: "IPv4 address size in bytes"}
  - {name: Operation, short: OPER, bits: 16, highlight: true, about: "1 is a Request, 2 is a Reply"}
  - {name: Sender Hardware Address, short: SHA, bits: 48, about: "MAC address of the sender"}
  - {name: Sender Protocol Address, short: SPA, bits: 32, about: "IPv4 address of the sender"}
  - {name: Target Hardware Address, short: THA, bits: 48, about: "MAC address being asked for: all zeros in a Request"}
  - {name: Target Protocol Address, short: TPA, bits: 32, highlight: true, about: "IPv4 address being resolved"}
```

| Field | Size | Value for IPv4/Ethernet | Meaning |
|---|---|---|---|
| `HTYPE` (Hardware Type) | 2 bytes | `1` | Ethernet |
| `PTYPE` (Protocol Type) | 2 bytes | `0x0800` | IPv4 |
| `HLEN` / `PLEN` | 1 + 1 bytes | `6` / `4` | Byte lengths of MAC (6) and IPv4 (4) addresses |
| `OPER` (Operation) | 2 bytes | `1` = Request, `2` = Reply | Question or answer |
| `SHA` (Sender Hardware Address) | 6 bytes | Asker's MAC | Who sent this ARP message |
| `SPA` (Sender Protocol Address) | 4 bytes | Asker's IP | Sender's IPv4 address |
| `THA` (Target Hardware Address) | 6 bytes | `00:00:00:00:00:00` in Request | Filled in by the responder in the Reply |
| `TPA` (Target Protocol Address) | 4 bytes | Desired IP | The IPv4 address being resolved |

The exchange takes two frames:

1. **ARP Request (broadcast):** Sent to Ethernet destination `ff:ff:ff:ff:ff:ff`. The switch floods
   it out every port, so every host on the LAN receives it. Any host whose own IP does not match
   `TPA` discards it. The owner of `TPA` also learns the asker's `(SPA, SHA)` mapping from the
   request itself so it does not have to ask back.
2. **ARP Reply (unicast):** The owner fills in its own MAC as `SHA` and sends `OPER = 2` directly to
   the asker's MAC. Because the switch already learned the asker's port from the request, only the
   asker receives the reply.

## The ARP cache and neighbour state machine

Broadcasting before every packet would flood the LAN. Every host caches resolved mappings in its
**ARP cache** (on Linux, the neighbour table). Entries cannot live forever — hardware gets replaced
or addresses move — so Linux drives each dynamic entry through a **Neighbor Unreachability
Detection (NUD)** state machine:

```mermaid
stateDiagram-v2
  [*] --> INCOMPLETE: ARP Request sent
  INCOMPLETE --> REACHABLE: ARP Reply received
  INCOMPLETE --> FAILED: retries exhausted
  REACHABLE --> STALE: 15–45 s without confirmation
  STALE --> DELAY: packet sent using entry
  DELAY --> PROBE: 5 s, no upper-layer confirmation
  PROBE --> REACHABLE: unicast ARP Reply
  PROBE --> FAILED: no answer after probes
```

- **`REACHABLE`:** Confirmed recently. Linux picks a random reachable time between 0.5× and 1.5×
  `base_reachable_time_ms` (30 s default → **15–45 seconds**) so hosts do not all re-probe in sync.
- **`STALE`:** Timer expired. Still usable immediately, but the next packet sent moves it to `DELAY`.
- **`DELAY` / `PROBE`:** After 5 seconds (`delay_first_probe_time`) without confirmation, Linux
  sends up to 3 **unicast** ARP requests directly to the cached MAC — polite to the rest of the LAN.
- **`FAILED`:** No answer. The entry is unusable; the next packet starts a fresh broadcast ARP.
- **`PERMANENT`:** Configured statically by an administrator. Never ages, never probes, and survives
  cache flushes — which stops ARP spoofing for that entry, but breaks connectivity if the target's
  hardware MAC changes.

Routers typically age dynamic ARP entries far more slowly than hosts (SR Linux defaults to **14,400
seconds**, four hours) because a router serves hundreds of hosts and re-ARPing every 30 seconds
would waste control-plane work.

## Duplicate IPs, Gratuitous ARP and Address Conflict Detection

ARP has no authentication: it trusts whoever answers. If two hosts are accidentally assigned the
same IPv4 address, **both** reply to every ARP request for that IP. Other hosts overwrite their
cache with whichever reply arrived last, causing intermittent, mystifying drops.

RFC 5227 defines two special ARP messages that both detect and clean up conflicts:

- **ARP Probe (Address Conflict Detection):** Before using a new IP, a host broadcasts an ARP
  Request with `SPA = 0.0.0.0` and `TPA = <candidate IP>`. Using `0.0.0.0` as the sender IP ensures
  it does not pollute other hosts' ARP caches. If anyone replies, the address is already taken.
- **ARP Announcement (Gratuitous ARP):** Once a host claims an IP (or takes over after a failover),
  it broadcasts an ARP Request with `SPA = TPA = <its own IP>` and `THA = 00:00:00:00:00:00`. Every
  host that already has an entry for that IP updates its cache immediately to the new MAC.

## What goes wrong

- **Wrong default gateway:** Local LAN neighbours work (direct delivery), but every remote subnet
  fails. A capture shows repeated broadcast ARP requests for the nonexistent gateway IP, and the
  neighbour entry stays `INCOMPLETE` or `FAILED`.
- **Mask too short (e.g., `/16` instead of `/24`):** The host treats remote subnets inside the
  wider block as local and broadcasts ARP requests for the remote server's IP instead of its
  gateway. Nobody on the LAN answers.
- **Duplicate IP address:** Two different MACs answer ARP requests for the same IP; traffic flaps
  between the two machines.
- **ARP spoofing:** Because ARP is unauthenticated, a malicious host can send forged gratuitous ARPs
  claiming the gateway's IP and intercept LAN traffic — a threat countered by Dynamic ARP Inspection
  on switches in the switching module.

## Check your understanding

1. A host is configured with `10.40.12.75/26`. What are its network address, broadcast address and
   usable host range?

   <details class="deeper"><summary>Answer</summary>

   A `/26` has 6 host bits, so the block size is 64 (`.0`, `.64`, `.128`, `.192`). `75` lies in the
   second block: network `10.40.12.64/26`, broadcast `10.40.12.127`, usable hosts `10.40.12.65` to
   `10.40.12.126`.

   </details>

2. Host A (`192.168.10.11/24`) can ping Host B (`192.168.10.12/24`) but cannot ping Server
   (`192.168.20.10/24`). A capture on Host A's link shows ARP requests asking "who has
   `192.168.20.10`?". Which setting on Host A is wrong?

   <details class="deeper"><summary>Answer</summary>

   Host A's subnet mask is too short (for example `/16` instead of `/24`). Because it thinks
   `192.168.20.10` is on its own subnet, it ARPs for the server directly instead of sending the
   packet to its default gateway.

   </details>

3. Why does an ARP Probe (RFC 5227) put `0.0.0.0` in the Sender Protocol Address (`SPA`) field?

   <details class="deeper"><summary>Answer</summary>

   Because the host has not yet confirmed the candidate IP is free. Putting the candidate IP in
   `SPA` would cause other hosts on the LAN to overwrite their ARP cache entry for the legitimate
   owner if a conflict exists.

   </details>

4. Why does a Linux host send a *unicast* ARP request when an entry moves from `DELAY` to `PROBE`
   instead of broadcasting?

   <details class="deeper"><summary>Answer</summary>

   It already knows the neighbour's last MAC address. Asking that single MAC by unicast confirms the
   neighbour is still alive without waking up every other host on the LAN with a broadcast.

   </details>

## Where you'll see this

- `basics-ipv4-addressing`: configure host addresses, diagnose a wrong gateway and a wrong mask
  from ARP captures, and calculate a `/26` subnet by hand.
- `basics-ethernet-arp`: decode Ethernet headers and MAC bits, compare broadcast vs unicast ARP,
  watch Linux neighbour states age, pin a `PERMANENT` entry, and fix a duplicate IP conflict.
- `basics-troubleshooting`: the module's troubleshooting capstone, where you find faults with these tools yourself.
