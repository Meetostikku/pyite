# ADR-0015: Crafted traffic: a stdlib sender on lab hosts, with a flow id and sequence number in every payload

- Status: Accepted
- Date: 2026-12-01
- Issue: none (raised in a working session on the big-lab viewer, `docs/BIG_LABS.md`)

## Context

The big-lab viewer follows one packet across every link of a flow (commit f918e92). With real
applications (PostgreSQL, curl) it finds "the same packet" on each link by what no router changes:
the inner IP ID and addresses and the TCP sequence and acknowledgment (`flows.same_packet`). That
works, but:

- the traffic is not deterministic: its rate, size and timing come from the application, and a
  flow can go quiet (no orders written, a replica caught up);
- nothing says whether a packet was lost on a link, or arrived out of order: the IP ID wraps and
  TCP retransmits hide loss;
- later, imported topologies should replay what a real network carried (NetFlow, IPFIX, sFlow
  records), scaled down to fit the VM, with each link as busy as the others relative to the original.
  Real applications can't be told to do that.

So the user decided (2026-12-01) that crafted traffic is worth building next to the real apps.

## Decision

**1. One small sender per lab host, standard-library Python, not scapy.** `labctl/pyite/tgen.py`
is both a module labctl imports (the marker format) and the script that runs on hosts
(`pyite-traffic`). labctl copies it into each host it needs (`docker exec -i … cat >`), so a lab
that is already running gets it without rebuilding the host image, and the host always runs the
same version as labctl. One process per host sends all of that host's crafted flows from one
schedule loop; another (`pyite-traffic sink`) on each receiving host counts what arrives.

It builds whole IP packets itself (IPv4 or IPv6 header, then TCP, UDP or ICMP echo, then the
payload) and sends them on a raw IP socket with the header included (`IP_HDRINCL`; for IPv6,
`IPPROTO_RAW`). The kernel adds only the Ethernet header, after its normal route and ARP/ND lookup,
so a crafted packet leaves the host by the same path and gateway as the real apps' packets. Every
field is ours: the IPv4 ID is the sequence number's low 16 bits, the IPv6 flow label comes from the
flow id, TCP sequence numbers advance by the payload size, the source port is fixed so ECMP keeps
the flow on one path.

scapy is pre-approved and already in the host image, but it is the wrong tool for a sender that
runs all the time on every host: importing it takes 0.66 s and 69 MB per process, against 10 MB
for the running stdlib sender (measured on a Lab 3 host, 2026-12-01). scapy stays for one-off packets in labs and workbooks.

**2. The payload marker.** Every crafted payload starts with 24 bytes, network byte order:

| Offset | Size | Field |
|---|---|---|
| 0 | 4 | magic `PYTG` |
| 4 | 1 | version (1) |
| 5 | 1 | flags (0) |
| 6 | 2 | header length (24) |
| 8 | 4 | flow tag: CRC-32 of the flow's `id` in `lab.yaml` |
| 12 | 4 | sequence number, from 0, one per packet (wraps at 2³²) |
| 16 | 8 | send time, nanoseconds since the epoch |
| 24 | … | zero padding up to the flow's `size` |

Every container shares the VM's clock, so the receiver's one-way latency is exact.
`pktparse.layers` decodes the marker into its own layer ("PYITE marker: flow …, seq N"),
`flows.fingerprint` uses (tag, seq) when it is there, and the viewer names the packet it follows
by its sequence number. The marker sits right after the innermost L4 header: within the 256 bytes
of each frame that the capture keeps, even under VXLAN, MPLS and an SRv6 SRH.

**3. Schema: inside the flow** (user, 2026-12-01, chosen from two sketches). A narrated flow
that is crafted, not sent by a real app, says so with `traffic.generator`:

```yaml
flows:
  - id: replication-probe
    from: {node: dc1-db, ip: 10.1.10.12}
    to:   {node: dc2-db, ip: 10.2.10.12}
    traffic:
      proto: udp            # udp | tcp | icmp; the address family comes from the IPs
      port: 7001            # destination port (not for icmp)
      generator:            # absent = a real application sends this traffic
        pps: 5              # packets per second; at most 100 per flow and 300 per host
        size: 120           # payload bytes, marker included (24 to 1400)
        sport: 40001        # fixed source port: one ECMP path (default 40000 + the flow's index)
        schedule: [[0, 5], [30, 20], [60, 5]]   # optional, instead of pps: [seconds, pps] steps
        period: 90                              # the schedule repeats every this many seconds
    hops: [...]
```

`labctl validate` enforces the caps; the sender enforces them again. `schedule` is there so the
NetFlow step (below) can drive rates without changing the sender.

**4. Coexistence with the real apps.** Crafted flows are separate flows with their own ports
(7000 to 7999 by convention, never an app's port), so the real apps and their flows don't change.
Lab 3 keeps PostgreSQL and the web servers. The receiver doesn't answer crafted packets: the sink binds
the UDP port (no ICMP "port unreachable") and drops its own kernel's TCP resets to crafted segments
with one nftables rule (table `inet pyite_tgen`); ICMP echo is answered by the kernel as usual (the
reply carries the marker back, a flow of its own). Generators start with the lab (`labctl start`)
and are managed with `labctl traffic <lab> start|stop|status`.

**5. Following and counting in the capture.** The capture thread (`flows.py`) checks each data-plane
frame for the magic; a frame that has it is decoded (`pktparse.marker`) and its sequence number kept
per flow and link (the last 4,096). `/flows` then gives, per crafted flow, its flow id (`tg`) and
for each link over the last 10 s: the sequence range, how many were seen, lost and reordered. The
range is the same for every link of the flow (sequence numbers first seen anywhere between 10.5 and
0.5 s ago), so the first link that reports loss is where it happened. Loss counts what the capture
didn't see: a capture socket that drops under load shows up as loss, so the sink's end-to-end count
(`labctl traffic status`) is the check.

**6. Viewer (user, 2026-12-01: header, map and hop).** The header says "following seq N (crafted
flow X)"; the map puts a red label (`−3 · 6%`) only on links that lost or reordered packets; "At
this hop" gives the counts for the link in and the link out.

## Later: rates from NetFlow, IPFIX and sFlow (sketch only, not built)

An imported topology comes with flow records, decoded outside PYITE by an open-source collector
(goflow2, BSD-3; nfdump, BSD) into one JSON line per record:

```json
{"exporter": "10.0.0.1", "in_if": 3, "start": 1764590000, "end": 1764590060,
 "src": "10.1.10.12", "dst": "10.2.10.12", "proto": 17, "sport": 40001, "dport": 7001,
 "packets": 182000, "bytes": 210000000, "sampling": 1000}
```

The importer (later) maps exporters and interfaces to lab nodes and links, groups records into
streams (5-tuple, or aggregated by prefix pair when there are too many), turns each into a
`schedule` of pps per time bucket (`packets × sampling / bucket seconds`), and scales every stream
by one factor, `budget / peak`, where `budget` is what the VM can carry (by machine size, about 300
pps per host and 2,000 per lab) and `peak` is the busiest moment of the whole capture. One factor
for all keeps each link's utilization relative to the others; streams that scale below 0.2 pps are
merged into one per prefix pair or dropped, and the importer says how much it dropped. The streams
go in a top-level `background:` list with the same fields as `traffic.generator` plus `from`, `to`,
`proto` and ports, and no hops or story: the viewer shows them as load on the map, not as flows.

## Consequences

- Deterministic flows: a crafted flow always runs, at a known rate, and the viewer always has a
  packet to follow, with loss and reordering per link.
- Raw sockets need root in the host container; lab hosts run as root already.
- One more process per sending or receiving host, a few MB each; caps keep the CPU cost small
  (300 pps per host, at most).
- The marker is ours, not a standard; Wireshark shows it as data. `pktparse` is the decoder.
- Crafted TCP has no handshake: firewalls and stateful NAT in a lab drop it. Crafted flows through
  them should use UDP, or real apps.
