# Top talkers by AS: a collector that knows BGP

## Introduction

**Recap.** A flow record names the two ends of a conversation by their Internet Protocol (IP) addresses. `flow-primer` tells the story of flow export, and the first three steps of this series got records flowing from `edge`, cut them into time slices and sampled them. This lab adds the one thing an address doesn't say: which network it belongs to.

**The problem.** Between networks, the unit is the autonomous system (AS), and the routes that say which AS an address sits in come from the Border Gateway Protocol (BGP). A question like "how much of our traffic goes to each provider's customers?" needs every record's addresses looked up in those routes.

**Where it came from.** The export formats have room for AS numbers. NetFlow version 5's fixed record has a source and a destination AS field of 16 bits each ([softflowd netflow5.c](https://github.com/irino/softflowd/blob/softflowd-v1.1.0/netflow5.c)); NetFlow version 9's AS fields can be 2 or 4 bytes (Request for Comments (RFC) [3954](https://www.rfc-editor.org/rfc/rfc3954.html) §8); and IP Flow Information Export (IPFIX) has `bgpSourceAsNumber` and its partners in the Internet Assigned Numbers Authority (IANA) registry ([IANA IPFIX registry](https://www.iana.org/assignments/ipfix/ipfix.xhtml)). Only an exporter with a BGP table can fill them in. softflowd has none, so here the collector does it, from a BGP session of its own, the way pmacct's guide suggests ([pmacct 1.7.8, quick start guide](https://github.com/pmacct/pmacct/blob/1.7.8/QUICKSTART)).

**Where this lab fits.** The last of four steps in the `flow-edge` series, after `flow-edge-export`, `flow-edge-timeouts` and `flow-edge-sampling`. `flow-troubleshooting` follows, on this series' network.

## Before you start

- `flow-edge-sampling`: two exporters on `edge`, eth3 metering every packet and eth4 one in ten. This step starts where it ended.
- `bgp-primer` and the `bgp` module: the Border Gateway Protocol (BGP), autonomous systems, the AS path, local preference, and internal BGP (iBGP) with a route reflector.

## Scenario

The site's records answer "which host sent how much to which address". The network team's questions are one level up: how much of the site's traffic goes to each provider's customers, through which provider it leaves, and whose traffic moved when the routing changed. An Internet Protocol (IP) address doesn't say which autonomous system (AS) it belongs to, and nothing softflowd exports says it either. The router that forwarded the traffic knows, from BGP. Your job: give the collector the same routes, and ask the records in AS terms.

| Node | Role in this step |
|---|---|
| collector | nfcapd as before, plus **nfacctd** (pmacct 1.7.8), a second collector that reads BGP |
| core | reflects `edge`'s BGP routes to nfacctd |
| edge | the two exporters, and the routing policy you change in Part 3 |
| cli1, cli2 | customer A and customer B, each sending one transfer |

## Concepts for this lab

**A collector with a BGP session.** pmacct's nfacctd receives NetFlow and IP Flow Information Export (IPFIX) like nfcapd. With `bgp_daemon: true` it also runs a small BGP speaker. It never opens a session itself: it waits for a router to connect, and with no `bgp_daemon_as` it copies the AS number from the router's first message, its `OPEN`, so the session is iBGP ([pmacct 1.7.8, its configuration keys](https://github.com/pmacct/pmacct/blob/1.7.8/CONFIG-KEYS), `bgp_daemon`, `bgp_daemon_as`). This step sets 65000, the site's AS, to make that plain.

pmacct's guide suggests peering the collector as a route-reflector client ([quick start guide](https://github.com/pmacct/pmacct/blob/1.7.8/QUICKSTART), its BGP section). A route reflector passes the routes it learns from one iBGP peer on to its clients (Request for Comments (RFC) [4456](https://www.rfc-editor.org/rfc/rfc4456.html) §6), so `core` hands nfacctd every best route `edge` sends it, with its AS path.

**Whose routes?** For each record, nfacctd looks up the source and destination addresses in the routes of the BGP peer that matches the exporter (`nfacctd_as: bgp`, `nfacctd_net: bgp`, in the same keys). Here the exporter is `edge`, which sends from 10.0.0.0, and the BGP peer is `core`, router ID 10.255.0.2. A **`bgp_agent_map`** file joins the two: `bgp_ip=10.255.0.2 ip=10.0.0.0` says "for records from 10.0.0.0, use the routes of the peer 10.255.0.2".

`core`'s routes are `edge`'s routes, reflected, so the lookup gives the answer `edge` itself would.

**What a record gains.** With the routes, each record gets:

| Field | Meaning | Example |
|---|---|---|
| `dst_as` | the AS at the end of the destination's AS path: where the address lives | 65101 for srv1 |
| `peer_dst_as` | the first AS in the path: the neighbor the traffic leaves through | 65101 through isp1, 65102 through isp2 |
| `as_path` | the whole path | `65102_65101` |
| `dst_net`, `dst_mask` | the BGP prefix the destination matched | 203.0.113.0/24 |

Addresses the site owns have no AS path at all: nfacctd writes AS 0 for them.

**Two collectors, one stream.** softflowd 1.1.0 sends each message to one destination unless you list several, and a second exporter process per interface would double the work on `edge`. nfcapd can pass every datagram it receives on to another address and port (`-R`), and with `-A` keep the exporter's own source address on the copy ([nfcapd(1), nfdump 1.7.10](https://github.com/phaag/nfdump/blob/v1.7.10/man/nfcapd.1)). nfacctd then sees `edge`'s address, which is what `bgp_agent_map` matches.

**Templates again.** A collector that starts or restarts has no templates, and can't read a data set until a template for it arrives ([RFC 7011](https://www.rfc-editor.org/rfc/rfc7011.html) §8.4: an exporter over the User Datagram Protocol (UDP) must resend them "at regular intervals"). softflowd sends them in its first message and then once every 16 messages ([softflowd 1.1.0 ipfix.c](https://raw.githubusercontent.com/irino/softflowd/softflowd-v1.1.0/ipfix.c), `IPFIX_DEFAULT_TEMPLATE_INTERVAL`). On a quiet exporter that can be many minutes. `softflowctl send-template` makes the next message carry them ([softflowctl(8)](https://raw.githubusercontent.com/irino/softflowd/softflowd-v1.1.0/softflowctl.8)).

## Part 1 — nfacctd and its BGP session

**Task 1.** On `collector`, write nfacctd's configuration and the agent map, and start it:

```bash on:collector
cat > /etc/pmacct/nfacctd.conf <<'CONF'
daemonize: true
pidfile: /run/nfacctd.pid
logfile: /var/log/nfacctd.log
nfacctd_ip: 192.168.50.10
nfacctd_port: 2100
nfacctd_renormalize: true
nfacctd_as: bgp
nfacctd_net: bgp
bgp_daemon: true
bgp_daemon_ip: 192.168.50.10
bgp_daemon_as: 65000
bgp_daemon_max_peers: 2
bgp_agent_map: /etc/pmacct/agent.map
plugins: print[talkers]
aggregate[talkers]: peer_src_ip, src_host, dst_host, dst_net, dst_mask, src_as, dst_as, peer_dst_as, as_path, proto, dst_port
print_refresh_time[talkers]: 10
print_output[talkers]: csv
print_output_file[talkers]: /var/lib/pmacct/talkers.csv
print_output_file_append[talkers]: true
CONF
echo 'bgp_ip=10.255.0.2 ip=10.0.0.0' > /etc/pmacct/agent.map
nfacctd -f /etc/pmacct/nfacctd.conf
```

| Key | Meaning |
|---|---|
| `nfacctd_ip`, `nfacctd_port` | where records arrive: UDP port 2100, so nfcapd keeps 4739 |
| `nfacctd_renormalize` | scale sampled counts up by the rate the exporter announces, as nfdump does (eth4 samples 1 in 10) |
| `nfacctd_as`, `nfacctd_net: bgp` | take AS numbers and prefixes from BGP, not from the records |
| `bgp_daemon_*` | the BGP speaker: its address, its AS, at most 2 peers |
| `plugins: print[talkers]` | one output, named `talkers`, that prints its counters to a file |
| `aggregate[talkers]` | the key: records with the same values here are added together |
| `print_refresh_time`, `print_output_file_append` | every 10 s, append what was added up since the last time to the Comma-Separated Values (CSV) file |

Then on `core`, add nfacctd as a route-reflector client:

```frr on:core
configure terminal
router bgp 65000
 neighbor 192.168.50.10 remote-as 65000
 neighbor 192.168.50.10 description collector (nfacctd)
 address-family ipv4 unicast
  neighbor 192.168.50.10 route-reflector-client
end
show bgp summary
show bgp neighbor 192.168.50.10 advertised-routes
```

```text
...
Neighbor         V         AS   MsgRcvd   MsgSent   TblVer  InQ OutQ  Up/Down State/PfxRcd   PfxSnt Desc
edge(10.255.0.1) 4      65000       100        98        5    0    0 00:04:46            4        1 edge
192.168.50.10    4      65000        74        78        5    0    0 00:03:37            0        5 collector (nfacctd)
```

nfacctd sends no routes (PfxRcd 0) and receives five: `edge`'s four and `core`'s own 192.168.50.0/24. nfacctd's log shows the session from its side:

```bash on:collector
grep BGP /var/log/nfacctd.log | head -8
```

```text
2026-12-25T02:07:15Z INFO ( default/core/BGP ): maximum BGP peers allowed: 2
2026-12-25T02:07:15Z INFO ( default/core/BGP ): waiting for BGP data on 192.168.50.10:179
2026-12-25T02:07:17Z INFO ( default/core/BGP ): [192.168.50.1] BGP peers usage: 1/2
2026-12-25T02:07:17Z INFO ( default/core/BGP ): [10.255.0.2] Capability: MultiProtocol [1] AFI [1] SAFI [1]
2026-12-25T02:07:17Z INFO ( default/core/BGP ): [10.255.0.2] Capability: 4-bytes AS [65] ASN [65000]
2026-12-25T02:07:17Z INFO ( default/core/BGP ): [10.255.0.2] Capability: ADD-PATHs [69] AFI [1] SAFI [1] SEND_RECEIVE [1]
2026-12-25T02:07:17Z INFO ( default/core/BGP ): [10.255.0.2] BGP_OPEN: Local AS: 65000 Remote AS: 65000 HoldTime: 9
```

The connection comes from 192.168.50.1, `core`'s address on the collector's local area network (LAN), and nfacctd names the peer by its router ID, 10.255.0.2: the name `bgp_agent_map` uses.

```show
title: "One record, before and after the lookup"
text: "Step through what nfacctd adds to one of cli1's records, from the routes core reflects."
simplifies: "One record from the capture; the fields are nfacctd's CSV columns."
scene: {type: table, from: "flow-edge-analysis capture, Dec 25 (dispatch 20261224-182301-build-obs-flows)"}
tables:
  "cli1 to srv1, TCP 5201":
    columns: [field, from softflowd, after nfacctd]
    rows:
      - ["exporter", "10.0.0.0", "10.0.0.0"]
      - ["source, destination", "192.168.11.10, 203.0.113.10", "192.168.11.10, 203.0.113.10"]
      - ["dst_net", "-", "203.0.113.0/24"]
      - ["dst_as", "-", "65101"]
      - ["peer_dst_as, as_path", "-", "65101, 65101"]
      - ["src_as", "-", "0 (the site's own)"]
simulate:
  - caption: "The record arrives from 10.0.0.0, edge. bgp_agent_map says: look it up in the routes of 10.255.0.2, core."
    mark: {"cli1 to srv1, TCP 5201": {"exporter": {after nfacctd: info}}}
  - caption: "203.0.113.10 matches 203.0.113.0/24, which core learned from edge with the path 65101."
    mark: {"cli1 to srv1, TCP 5201": {"dst_net": {after nfacctd: ok}, "dst_as": {after nfacctd: ok}}}
  - caption: "The path has one AS, so the neighbor it leaves through and the AS it ends in are the same: isp1."
    mark: {"cli1 to srv1, TCP 5201": {"peer_dst_as, as_path": {after nfacctd: ok}}}
  - caption: "192.168.11.10 is the site's own: no AS path, so nfacctd writes AS 0."
    mark: {"cli1 to srv1, TCP 5201": {"src_as": {after nfacctd: warn}}}
```

```quiz
question: "Records reach nfacctd from `edge`'s address, 10.0.0.0, but its BGP peer is `core`, named 10.255.0.2. What makes nfacctd use `core`'s routes for those records?"
choices:
  - text: "The `bgp_agent_map` line `bgp_ip=10.255.0.2 ip=10.0.0.0`"
    correct: true
    why: "The map joins an exporter's address to a BGP peer's router ID, so records from `edge` are looked up in the routes `core` reflects."
  - text: "nfacctd matches them by address on its own, since `core` connects from that address"
    why: "`core` connects from 192.168.50.1 and is named by its router ID, 10.255.0.2. Neither is 10.0.0.0, the address the records come from, so the map has to join them."
  - text: "`core` sends the records itself, so they come with its routes"
    why: "`core` only sends routes. The records come from softflowd on `edge`, which is why the map is needed."
```

```quiz
question: "Why does `core` make nfacctd a route-reflector client, instead of a plain internal BGP neighbor?"
choices:
  - text: "So that `core` passes on the routes it learned from `edge`, another iBGP peer"
    correct: true
    why: "A route reflector passes routes learned from one iBGP peer on to its clients (RFC 4456). As a client, nfacctd gets `edge`'s best routes, with their AS paths."
  - text: "So that nfacctd can send its own routes back to `core`"
    why: "nfacctd sends no routes: `show bgp summary` shows PfxRcd 0 from it."
  - text: "Because nfacctd's session would otherwise be external BGP"
    why: "The session is iBGP either way: `bgp_daemon_as` is 65000, the site's own AS."
```

## Part 2 — Feed it, and rank the traffic

nfacctd listens, but nothing sends to UDP 2100 yet.

**Task 2.** On `collector`, start nfcapd again, now repeating every datagram to nfacctd with `edge`'s own source address:

```bash on:collector
kill $(cat /run/nfcapd.pid); sleep 1
nfcapd -D -w /var/lib/flows -p 4739 -t 10 -P /run/nfcapd.pid -R 192.168.50.10/2100 -A -4
pgrep -a nfcapd
```

`-4` keeps nfcapd on IPv4. nfdump 1.7.10 otherwise listens on IPv4 and IPv6 with one socket, where `edge`'s
IPv4 address arrives in IPv6 form, and `-A` copies only IPv4 source addresses: in this lab's trial nfcapd logged
`Note: packet spoofing only works for IPv4 addresses` and repeated nothing.

Both collectors now start with no templates: nfcapd because it restarted, nfacctd because it is new. On `edge`, ask both exporters to send theirs with the next message:

```bash on:edge
softflowctl -c /run/softflowd-eth3.ctl send-template
softflowctl -c /run/softflowd-eth4.ctl send-template
```

```text
softflowd[190]: Template will be sent at next flow export
softflowd[200]: Template will be sent at next flow export
```

One line from each exporter (each `softflowd` names its own process ID).

Without this, the collectors can't read the data sets that arrive: a data set's ID (256 and above) names the template that describes it, and templates travel in sets of their own, set ID 2 ([RFC 7011](https://www.rfc-editor.org/rfc/rfc7011.html) §3.3.2). A collector that has just started holds none until the exporter sends them again.

Then one transfer from each customer: on `cli1` to srv1, in `isp1`'s network, and on `cli2` to 198.51.100.1, in `isp2`'s:

```bash on:cli1
iperf3 -c 203.0.113.10 -b 20M -t 10
```

```bash on:cli2
iperf3 -c 198.51.100.1 -b 10M -t 10
```

Give the records a minute or so: a transfer's record leaves `edge` up to 45 seconds after it ends on eth3, while eth4's exporter, started in `flow-edge-sampling` without `tcp.fin`, sends a connection's record at its 60-second active timeout; and nfacctd writes every 10 seconds. The CSV file holds one line per key and 10-second interval:

```bash on:collector
head -1 /var/lib/pmacct/talkers.csv
grep ',5201,' /var/lib/pmacct/talkers.csv
```

```text
SRC_AS,DST_AS,AS_PATH,PEER_DST_AS,PEER_SRC_IP,SRC_IP,DST_IP,DST_NET,DST_MASK,DST_PORT,PROTOCOL,PACKETS,BYTES
0,65101,65101,65101,10.0.0.0,192.168.11.10,203.0.113.10,203.0.113.0,24,5201,tcp,2684,25154889
0,65102,65102,65102,10.0.0.0,192.168.12.10,198.51.100.1,198.51.100.0,24,5201,tcp,1290,12052520
0,65102,65102,65102,10.0.0.0,192.168.12.10,198.51.100.1,198.51.100.0,24,5201,tcp,30,96080
0,65101,65101,65101,10.0.0.0,192.168.11.10,203.0.113.10,203.0.113.0,24,5201,tcp,120,375470
```

Each transfer is more than one line: its records reached nfacctd in different 10-second intervals. Every line already carries what softflowd never sent: the destination prefix, the AS path, the neighbor AS.

`flowtop`, a small script on `collector`, adds the file's lines up by any of its columns, biggest first. By destination AS:

```bash on:collector
flowtop dst_as
flowtop src_ip,dst_as dst_port=5201
flowtop dst_net,dst_mask
flowtop dst_port
```

The first of them, in this capture:

```text
DST_AS    PACKETS        BYTES
65101        2804     25530359
65102        1320     12148600
0            3353       207034
```

Each command answers one of the team's questions: which provider's customers receive the most, which of our customers sends where, which prefixes and which services.

In this capture, cli1's 10-second transfer came out as 2,804 packets and 25,530,359 bytes under AS 65101. iperf3 reports less, 20 to 24 megabytes (MB, iperf3's MBytes) in this lab's captures, because it counts only the data it sends, while a flow record counts every packet's IP and Transmission Control Protocol (TCP) headers too.

cli2's transfer crosses eth4, metered 1 packet in 10: nfacctd's numbers for it are already scaled by `nfacctd_renormalize`. Without that key, nfacctd adds up only the packets the exporter sampled, here a tenth of the real count. `flow-troubleshooting` is the lab for tracing numbers that look wrong.

```show
title: "What flowtop dst_as adds up"
text: "Step through the ranking: whose traffic, to which AS, and what AS 0 means."
simplifies: "The three lines from the capture; your byte counts differ a little."
scene: {type: table, from: "flow-edge-analysis capture, Dec 25 (dispatch 20261224-182301-build-obs-flows)"}
tables:
  "bytes by destination AS":
    columns: [DST_AS, what it is]
    rows:
      - ["65101", "isp1's customers: srv1"]
      - ["65102", "isp2's customers: 198.51.100.1"]
      - ["0", "the site: replies, BGP"]
simulate:
  - caption: "cli1's transfer to srv1 is most of AS 65101: 25.5 MB in 10 seconds."
    mark: {"bytes by destination AS": {"65101": {what it is: ok}}}
  - caption: "cli2's transfer to isp2's host, sampled 1 in 10 and scaled back up."
    mark: {"bytes by destination AS": {"65102": {what it is: ok}}}
  - caption: "Traffic to the site's own addresses has no AS path: the replies, and BGP between edge and its neighbors."
    mark: {"bytes by destination AS": {"0": {what it is: warn}}}
```

```quiz
question: "nfacctd shows srv1's replies to cli1 with SRC_AS 65101 and DST_AS 0. Why 0?"
choices:
  - text: "192.168.11.10 is the site's own address: there is no AS path to it, so nfacctd writes AS 0"
    correct: true
    why: "edge originates 192.168.11.0/24 itself. Its route has an empty AS path, and nfacctd has no AS to give."
  - text: "nfacctd couldn't reach core for that lookup"
    why: "The same lookup gave 65101 for srv1's address in the same records. A missing BGP session would leave both sides 0."
  - text: "The reply crossed eth4, which is sampled"
    why: "Sampling changes counts, not AS numbers. The replies came back over eth3 from isp1."
```

```quiz
question: "nfcapd has just restarted with `-R`, and nfacctd is new. Why run `softflowctl send-template` on `edge`?"
choices:
  - text: "Neither collector holds templates yet, and softflowd sends them again only every 16 messages, so their data sets would go unread until then"
    correct: true
    why: "A data set names the template that describes it, and a collector can't read it without that template. `send-template` puts them in the next message."
  - text: "softflowd stops exporting when its collector restarts, and this starts it again"
    why: "IPFIX here runs over UDP, which has no connection: softflowd doesn't know the collector restarted, and keeps sending."
  - text: "To add the AS fields to softflowd's templates"
    why: "softflowd exports no AS numbers. nfacctd adds them itself, from the routes `core` reflects."
```

## Part 3 — A policy change, seen in the records

The team agrees a better price with `isp2` for traffic to `isp1`'s customers. On `edge`, prefer `isp2`'s route to 203.0.113.0/24, with a local preference of 200 (the default is 100; the higher wins, before the AS path is compared):

**Task 3.** On `edge`:

```frr on:edge
configure terminal
ip prefix-list SRV1 seq 5 permit 203.0.113.0/24
route-map FROM-ISP2 permit 10
 match ip address prefix-list SRV1
 set local-preference 200
exit
route-map FROM-ISP2 permit 20
exit
router bgp 65000
 address-family ipv4 unicast
  neighbor 10.0.2.1 route-map FROM-ISP2 in
end
show ip bgp 203.0.113.0/24
```

```text
  65102 65101
    10.0.2.1(isp2) from isp2(10.0.2.1) (10.255.2.1)
      Origin IGP, localpref 200, valid, external, bestpath-from-AS 65102, best (Local Pref)
  65101
    10.0.1.1(isp1) from isp1(10.0.1.1) (10.255.1.1)
      Origin IGP, metric 0, valid, external, bestpath-from-AS 65101
```

The path through `isp2` is longer, and wins on local preference. `edge` sends the new best route to `core`, and `core` reflects it to nfacctd. Now send cli1's transfer again:

```bash on:cli1
iperf3 -c 203.0.113.10 -b 20M -t 10
```

```show
title: "cli1's transfer on edge's link to isp2"
text: "During Task 3's transfer, cli1's packets to srv1 leave on eth4 now."
live:
  link: edge:eth4
  filter: host 203.0.113.10
  label: cli1 to srv1
  color: "#e8590c"
```

Which customer's traffic moved? Ask the records, not the routers:

```bash on:collector
flowtop src_ip,peer_dst_as,as_path dst_ip=203.0.113.10 dst_port=5201
```

```text
SRC_IP         PEER_DST_AS  AS_PATH        PACKETS        BYTES
192.168.11.10  65102        65102_65101       5397     50536063
192.168.11.10  65101        65101             2804     25530359
```

In this capture the new path holds two transfers, about 50 MB: the solution sends Task 2's transfer again along with Task 3's, both after the policy. With your one transfer, the 65102 line is about the size of the 65101 one.

Customer A's traffic to srv1: the same destination AS, 65101, before and after; only the neighbor AS and the path changed. Customer B's traffic didn't move, because it goes to 198.51.100.0/24, which the policy doesn't match. The interface counters would have shown eth4 getting busier; only the records say whose traffic it is. And after the change, cli1's transfer crosses eth4, metered 1 in 10: its numbers are estimates now, scaled up, where before they were exact.

The Runs tab has the same change as a lever, "edge's exit for 203.0.113.0/24": each run sends an 8-second transfer from cli1 and adds up only that run's records by the neighbor AS. Pin a run with isp1, run again with isp2, and compare the bars.

```show
title: "Before and after the policy, in the records"
text: "Step through cli1's two transfers to srv1 as nfacctd recorded them."
simplifies: "Byte counts from the capture, rounded."
scene:
  type: lanes
  lanes: [edge, nfacctd]
  slots: [{before: "Task 2"}, {change: "Task 3, the policy"}, {after: "Task 3, the transfer"}]
  from: "flow-edge-analysis capture, Dec 25 (dispatch 20261224-182301-build-obs-flows)"
simulate:
  - caption: "Before: cli1's 25.5 MB to srv1 leave on eth3, to isp1. nfacctd: peer AS 65101, path 65101."
    pins: {now: before}
    mark: {edge.before: {text: "eth3, isp1", tone: info}, nfacctd.before: {text: "peer 65101", tone: ok}}
  - caption: "The route-map gives isp2's path local preference 200. edge's best route changes, and core reflects it to nfacctd."
    pins: {now: change}
    mark: {edge.change: {text: "best: 65102 65101", tone: warn}, nfacctd.change: {text: "route updated", tone: info}}
  - caption: "After: cli1's transfers leave on eth4 (in the capture two of them, 50.5 MB). nfacctd: destination AS still 65101, peer AS 65102, path 65102 65101."
    pins: {now: after}
    mark: {edge.after: {text: "eth4, isp2", tone: info}, nfacctd.after: {text: "peer 65102", tone: ok}}
```

```quiz
question: "After the local-preference change, which of nfacctd's fields changed for cli1's traffic to srv1?"
choices:
  - text: "`peer_dst_as` and `as_path`, to 65102 and `65102_65101`; `dst_as` stays 65101"
    correct: true
    why: "srv1 still lives in AS 65101, at the end of the path. Only the neighbor the traffic leaves through, and so the path, changed."
  - text: "`dst_as`, to 65102"
    why: "`dst_as` is the last AS in the path, where the address lives. The path is now 65102 65101, so it still ends in 65101."
  - text: "None: nfacctd keeps the routes it learned first"
    why: "`edge` sends its new best route to `core`, and `core` reflects it to nfacctd, which looks records up in the current routes."
```

```quiz
question: "Did customer B's traffic to 198.51.100.1 move after Task 3?"
choices:
  - text: "No: the route-map raises local preference only for 203.0.113.0/24, the prefix list SRV1"
    correct: true
    why: "198.51.100.0/24 doesn't match SRV1. Its route and its exit, eth4 to `isp2`, stay as before."
  - text: "Yes: everything now prefers `isp2`"
    why: "Entry 10 sets local preference 200 only for routes that match SRV1. Other routes keep the default, 100."
  - text: "Yes: it was dropped, since it doesn't match the route-map"
    why: "Entry 20, `permit 20` with no match line, lets every other route through unchanged, 198.51.100.0/24 included."
```

## Summary

- You gave a second collector the site's BGP routes, ranked traffic by AS, prefix and port, and found whose traffic moved after a policy change.
- An IP address doesn't say which AS it belongs to, and softflowd doesn't export it, so the collector looks it up in BGP routes.
- The routes must be the exporter's own view. Here the route reflector passes on the edge router's best routes, and the agent map ties the exporter's address to that BGP peer.
- The destination AS says where the traffic ends up, and the peer AS says which neighbor it leaves through. A policy change can move the second and leave the first alone.
- Addresses the site owns have no AS path, so they show up as AS 0.
- One exporter can feed two collectors: nfcapd repeats each datagram and keeps the exporter's source address on the copy.
- A collector that has just started can't read data until it has the templates, and softflowd can be told to send them with its next message.
- Interface counters show that a link got busier. The records show whose traffic made it so.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| nfacctd | pmacct's collector, which can also hold a BGP session | Concepts for this lab |
| Route reflector | A router that passes routes from one iBGP peer on to its clients | Concepts for this lab |
| Agent map | A file that says which BGP peer's routes to use for which exporter | Concepts for this lab |
| Destination AS | The last AS in the path: where the address lives | Concepts for this lab |
| Peer AS | The first AS in the path: the neighbor the traffic leaves through | Concepts for this lab |
| AS 0 | What nfacctd writes for the site's own addresses, which have no AS path | Concepts for this lab |
| Repeater | nfcapd passing every datagram on to another collector | Concepts for this lab |
| Aggregation key | The fields whose values must match for records to be added together | Part 1 — nfacctd and its BGP session |
| Renormalizing | Scaling sampled counts up by the rate the exporter announces | Part 1 — nfacctd and its BGP session |
| Local preference | The BGP value compared before the AS path; the higher wins | Part 3 — A policy change, seen in the records |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check flow-edge-analysis
```

## Security lens

- **The collector's BGP session is a route feed.** nfacctd only listens and sends no routes, but `core` still trusts the session's address. Keep it on the management network, and filter what `core` sends to it if the routes themselves are sensitive.
- **Records with AS numbers show who you talk to.** A report by destination AS shows partners, providers and customers at a glance. Treat it as sensitive as the records themselves.
- **How you'd use this:** a sudden new destination AS, or a host whose traffic suddenly leaves through a different neighbor, is worth a look: a route leak or a hijack moves traffic before anyone opens a ticket.

## Further consideration

1. nfacctd looked addresses up in `core`'s routes, which are `edge`'s best routes. What would go wrong if the site had two edge routers with different best paths, and nfacctd peered only with one of them?
2. After Task 3, cli1's traffic is sampled 1 in 10. Would a ranking by neighbor AS still be trustworthy? What would you check?
3. nfacctd added up by 11 fields every 10 seconds. What happens to the file's size if you add `src_port`, and why?

## Reference

- [pmacct 1.7.8, configuration keys](https://github.com/pmacct/pmacct/blob/1.7.8/CONFIG-KEYS): `bgp_daemon`, `bgp_daemon_as`, `bgp_agent_map`, `nfacctd_as`, `nfacctd_net`, `nfacctd_renormalize`, the print plugin (Concepts, Part 1).
- [pmacct 1.7.8, quick start guide](https://github.com/pmacct/pmacct/blob/1.7.8/QUICKSTART): the BGP daemon and peering a collector as a route-reflector client (Concepts, Introduction).
- [RFC 3954, NetFlow version 9](https://www.rfc-editor.org/rfc/rfc3954.html): §8, `SRC_AS` and `DST_AS` of 2 or 4 bytes (Introduction).
- [softflowd 1.1.0, netflow5.c](https://github.com/irino/softflowd/blob/softflowd-v1.1.0/netflow5.c): NetFlow version 5's 16-bit AS fields (Introduction).
- [IANA IPFIX registry](https://www.iana.org/assignments/ipfix/ipfix.xhtml): `bgpSourceAsNumber` (16) and the other BGP elements (Introduction).
- [RFC 4456, BGP Route Reflection](https://www.rfc-editor.org/rfc/rfc4456.html): §6, what a reflector passes to its clients (Concepts).
- [RFC 7011, IPFIX](https://www.rfc-editor.org/rfc/rfc7011.html): §8.4, template retransmission over UDP (Concepts, Part 2).
- [nfcapd(1), nfdump 1.7.10](https://github.com/phaag/nfdump/blob/v1.7.10/man/nfcapd.1): `-R`, the repeater, `-A`, its source address, and `-4`, IPv4 only (Concepts, Part 2).
- [softflowd 1.1.0, ipfix.c](https://raw.githubusercontent.com/irino/softflowd/softflowd-v1.1.0/ipfix.c) and [softflowctl(8)](https://raw.githubusercontent.com/irino/softflowd/softflowd-v1.1.0/softflowctl.8): the 16-message template interval and `send-template` (Concepts, Part 2).
