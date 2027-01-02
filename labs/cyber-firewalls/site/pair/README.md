# The edge as a pair: VRRP and state sync

## Introduction

**What the problem is.** One edge firewall is one box whose failure cuts the site off. Two
firewalls fix that only if the second can take over both things the first was holding: the gateway
addresses every neighbor sends to, and its memory of every running connection. Without the second,
each session in progress is a stranger to the new firewall.

**Where it came from.** The Virtual Router Redundancy Protocol (VRRP) exists because hosts are simple. Many are given one default gateway address and nothing else, which Request for Comments (RFC) 2338 calls quite popular because it minimizes configuration. But it leaves a single point of failure: lose that router and every host behind it is cut off. VRRP leaves the hosts alone and moves the address instead ([RFC 2338 §1](https://www.rfc-editor.org/rfc/rfc2338.html#section-1)).

In April 1998 engineers from five companies, among them Microsoft, Nokia and Digital Equipment
Corporation, published that protocol ([RFC 2338 §1](https://www.rfc-editor.org/rfc/rfc2338.html#section-1)). The RFC notes that Cisco's Hot Standby Router Protocol and a protocol from Digital provide a similar function, but each was proprietary.

**Where this lab fits.** This is the second lab of the `site` series. It starts from the edge rule
set that `firewall-site-edge` built on `fw-a`, gives `fw-b` the same rules, moves the gateway
addresses with VRRP and copies the connection table between the two. The next lab,
`firewall-site-internal`, builds the zones behind the edge.

## Before you start

- `firewall-site-edge`: the previous lab of this series. `fw-a` now runs the site's edge rule set.
- `routing-vrrp`: the Virtual Router Redundancy Protocol (VRRP) between two routers. This lab adds what a pair of *stateful* firewalls needs on top.

## Scenario

`fw-a` is the whole Internet edge: if it fails, the site is cut off. The plan says "if fw-a fails, fw-b carries on with the same rules and the same sessions". `fw-b` is cabled to the same three segments. It has addresses of its own (`.3` where `fw-a` has `.2`) but only a placeholder rule set, and it isn't anyone's gateway.

A fourth cable, `eth9`, joins the two firewalls directly: `10.0.9.1` on `fw-a`, `10.0.9.2` on `fw-b`. It is the pair link.

Today the gateway addresses `203.0.113.1`, `172.16.20.1`, `10.0.0.1` and their IPv6 twins (`::1` in each segment) are configured by hand on `fw-a`. `inet`, the demilitarized zone (DMZ) servers and `fw-core` route through them.

> **What's real here.** keepalived 2.2.8 sends real VRRP advertisements and moves the addresses; conntrackd 1.4.8 copies the kernel's real connection table. The failure is simulated by stopping keepalived on `fw-a`, which is gentler than pulling a cable: `fw-a`'s keepalived says goodbye on the way out, so `fw-b` takes over at once instead of waiting for missed advertisements.

## Concepts for this lab

### Two problems, two daemons

A pair of stateful firewalls has to move two things when one fails:

1. **The addresses.** Every neighbor sends to a gateway address. VRRP gives that address to one firewall at a time, the master, and moves it when the master goes quiet. In the Internet Protocol (IP) it is a **Virtual IP (VIP)** address: it belongs to the pair, not to a box.
2. **The connections.** `fw-a`'s forward chain accepts a packet in the middle of a session only because `ct state established` says so. That knowledge lives in `fw-a`'s kernel. If `fw-b` takes over without it, the next packet of a running session is, for `fw-b`, a packet of no known connection.

keepalived handles the first problem and conntrackd the second.

For routers, moving the address was enough. A router has no memory of a conversation, so the new master can forward the very next packet. A stateful firewall needs the second half of the job, and VRRP doesn't do it: it moves only the address.

### What fw-b does with a packet it has never seen

Linux connection tracking has a switch for this, `nf_conntrack_tcp_loose`. Its default is on: the kernel picks up a Transmission Control Protocol (TCP) connection from the middle and treats it as established. That keeps sessions alive, but it also means `fw-b` accepts any mid-stream TCP segment, including one that no firewall ever allowed at its start. Set to `0`, it disables "picking up already established connections" (kernel documentation), and an unknown segment is `invalid`, which the rule set drops.

The plan wants both: strict tracking, and sessions that survive. Only a copy of the connection table gives both.

### conntrackd and FTFW

**conntrackd** listens to the kernel's connection events and sends each new, changed or closed connection to its peer over the pair link, in User Datagram Protocol (UDP) messages.

Its mode **FTFW** (spelled with a hyphen in the manual) is, in the manual's words, "based on a reliable protocol that performs message tracking": lost messages are resent.

Why resend messages by hand over UDP, when TCP does that already? The manual, by Pablo Neira Ayuso, discourages TCP here. It says TCP's congestion control adds latency, and that when messages are lost its first-in-first-out delivery becomes a problem too, because the backup firewall quickly gets out of sync ([conntrack-tools manual](https://conntrack-tools.netfilter.org/manual.html)).

The copy is still made after the fact. The manual calls the synchronization modes asynchronous replication aimed at negligible impact on latency and bandwidth: fw-a forwards a packet without waiting for fw-b to confirm. A connection opened in the last instant before a crash can therefore be missing on the peer. The effect is that a few new connections may be lost, in exchange for not delaying every packet.

The peer keeps what it receives in an *external cache*, outside its kernel. On takeover, the new master must **commit** that cache into its kernel, `conntrackd -c`; until then the kernel knows nothing.

keepalived runs a script on every change of state, and that script does it. The manual calls a dedicated link "mandatory for security reasons", since the sync messages are the firewall's whole state in clear.

## Part 1 — VRRP for the three gateway addresses

### The idea

One VRRP instance per segment: `OUTSIDE` (group 11 on `eth1`), `DMZ` (12 on `eth2`), `TRANSIT` (13 on `eth3`). They go in one **sync group**, `EDGE`, so they move together. If only the outside address moved, the Internet would send to `fw-b` and the DMZ's replies would go to `fw-a`; each firewall would see half of every connection.

`fw-a` gets priority 150, `fw-b` 100: the higher one is master. IPv4 VIPs go in `virtual_ipaddress`. The IPv6 ones go in `virtual_ipaddress_excluded`, which keepalived configures but leaves out of the advertisement: keepalived speaks VRRP version 2 by default, and version 2 is for IPv4 only (RFC 3768).

Who may claim to be master? Anyone on the segment, as far as VRRP is concerned. The earlier specification had authentication. The revision removed it, because experience showed that it gave no real security and only led to several masters at once ([RFC 3768 §5.3.6](https://www.rfc-editor.org/rfc/rfc3768.html#section-5.3.6)). What remains is a check that an advertisement comes from the local segment (a Time to Live (TTL) of 255, set on sending and checked on receipt, [RFC 3768 §10](https://www.rfc-editor.org/rfc/rfc3768.html#section-10)).

That is why Task 1 accepts VRRP only from the two firewalls' own addresses: the rule set supplies a limit the protocol doesn't. It stops accidents and careless neighbors, not someone who forges those addresses on the same segment.

```show
title: "Three addresses, one group"
text: "Live: VRRP advertisements on the outside segment, once Task 1 runs keepalived. Each dot is one advertisement from the master."
live:
  link: inet:eth1
  filter: VRRP
  label: "VRRP advert"
  color: "#1c7ed6"
simulate:
  - caption: "fw-a, priority 150, sends one advertisement per second on each segment to 224.0.0.18: 'I hold 203.0.113.1'."
    send: [{path: [fw-a, sw-out, inet], label: "VRRP vrid 11 prio 150", color: "#1c7ed6"}]
    ports: {fw-a:eth1: {text: "master", tone: ok}}
  - caption: "fw-b hears priority 150, higher than its 100, and stays backup for all three instances."
    send: [{path: [fw-a, sw-out, fw-b], label: "VRRP vrid 11 prio 150", color: "#1c7ed6"}]
    ports: {fw-b:eth1: {text: backup, tone: info}}
  - caption: "If fw-a stops, its keepalived sends priority 0 on the way out. fw-b becomes master of the whole group, adds the six addresses and announces them."
    send: [{path: [fw-b, sw-out, inet], label: "VRRP vrid 11 prio 100", color: "#2b8a3e"}]
    ports: {fw-b:eth1: {text: master, tone: ok}, fw-a:eth1: {text: down, tone: bad}}
```

**Predict.** Before Task 1, which firewall answers `ping 10.0.0.1` from `fw-core`?

**Task 1.** Accept VRRP from the two firewalls, hand the gateway addresses to keepalived, and start it on `fw-a`:

```bash on:fw-a
cat > /etc/fw/site.d/40-pair.nft <<'NFT'
# The pair: VRRP advertisements (IP protocol 112) from the two firewalls' own addresses only
table inet site {
  chain input {
    iifname "eth1" ip saddr { 203.0.113.2, 203.0.113.3 } ip protocol 112 accept
    iifname "eth2" ip saddr { 172.16.20.2, 172.16.20.3 } ip protocol 112 accept
    iifname "eth3" ip saddr { 10.0.0.2, 10.0.0.3 } ip protocol 112 accept
  }
}
NFT
nft -f /etc/fw/site.nft
# The gateway addresses now belong to VRRP: fw-a stops owning them by hand (only before keepalived runs)
if ! pgrep -x keepalived >/dev/null; then
  for a in 203.0.113.1/24:eth1 172.16.20.1/24:eth2 10.0.0.1/24:eth3 2001:db8:ff::1/64:eth1 2001:db8:1:20::1/64:eth2 2001:db8:1::1/64:eth3; do
    ip addr del "${a%:*}" dev "${a##*:}" 2>/dev/null
  done
fi
mkdir -p /etc/keepalived
cat > /etc/keepalived/keepalived.conf <<'KA'
global_defs {
  router_id fw-a
  script_user root
  enable_script_security
}
# One group: the three gateway addresses move together, so traffic never crosses both firewalls
vrrp_sync_group EDGE {
  group {
    OUTSIDE
    DMZ
    TRANSIT
  }
}
vrrp_instance OUTSIDE {
  state BACKUP
  interface eth1
  virtual_router_id 11
  priority 150
  advert_int 1
  virtual_ipaddress {
    203.0.113.1/24
  }
  virtual_ipaddress_excluded {
    2001:db8:ff::1/64
  }
}
vrrp_instance DMZ {
  state BACKUP
  interface eth2
  virtual_router_id 12
  priority 150
  advert_int 1
  virtual_ipaddress {
    172.16.20.1/24
  }
  virtual_ipaddress_excluded {
    2001:db8:1:20::1/64
  }
}
vrrp_instance TRANSIT {
  state BACKUP
  interface eth3
  virtual_router_id 13
  priority 150
  advert_int 1
  virtual_ipaddress {
    10.0.0.1/24
  }
  virtual_ipaddress_excluded {
    2001:db8:1::1/64
  }
}
KA
if pgrep -x keepalived >/dev/null; then kill -HUP $(cat /run/keepalived/keepalived.pid); else keepalived -D; fi
```

| Piece | Meaning |
|---|---|
| `ip protocol 112` | VRRP is IP protocol 112, not TCP or UDP; nft doesn't know the name `vrrp`, so the number is written |
| `vrrp_sync_group EDGE { group { … } }` | the three instances change state together |
| `state BACKUP` on both | each starts as backup; priority decides who becomes master |
| `virtual_router_id 11` | the VRRP group number on that segment, the same on both firewalls |
| `advert_int 1` | one advertisement per second |
| `enable_script_security`, `script_user root` | keepalived refuses to run scripts unless told who runs them (used in Task 2) |
| `keepalived -D` | start, logging details; `kill -HUP` makes a running keepalived reread its file |

`fw-b` needs the same rule set: copy every file of `/etc/fw` from `fw-a`, here as one block. It ends with `fw-b`'s keepalived, priority 100:

```bash on:fw-b
mkdir -p /etc/fw/site.d
cat > /etc/fw/site.nft <<'NFT'
#!/usr/sbin/nft -f
# The site's edge rule set: fw-a, and from firewall-site-pair the same files on fw-b.
# Each table is created, deleted and built again from the parts in site.d (in name order),
# so loading this file twice gives the same result.
table inet staging
delete table inet staging
table ip quicknat
delete table ip quicknat
table inet site
delete table inet site
table ip site_nat
delete table ip site_nat
include "/etc/fw/site.d/*.nft"
NFT
cat > /etc/fw/site.d/10-zones.nft <<'NFT'
# Zones by interface: eth1 outside, eth2 dmz, eth3 transit (to fw-core and the inside zones)
table inet site {
  # What reaches fw-a itself
  chain input {
    type filter hook input priority filter; policy drop;
    iif "lo" accept
    ct state established,related accept
    ct state invalid drop
    meta l4proto ipv6-icmp accept
    iifname { "eth2", "eth3" } icmp type echo-request accept
  }

  # What fw-a forwards: one chain per pair of zones, every other pair dropped
  chain forward {
    type filter hook forward priority filter; policy drop;
    ct state established,related accept
    ct state invalid drop
    icmpv6 type { destination-unreachable, packet-too-big, time-exceeded, parameter-problem } accept
    iifname . oifname vmap {
      "eth1" . "eth2" : jump outside_to_dmz,
      "eth3" . "eth2" : jump inside_to_dmz,
      "eth2" . "eth1" : jump dmz_to_outside
    }
  }

  # The Internet reaches the published services only
  chain outside_to_dmz {
    ip daddr 172.16.20.10 tcp dport { 80, 443 } accept
    ip6 daddr 2001:db8:1:20::10 tcp dport { 80, 443 } accept
    ip daddr 172.16.20.11 meta l4proto { tcp, udp } th dport 53 accept
    ip6 daddr 2001:db8:1:20::11 meta l4proto { tcp, udp } th dport 53 accept
  }

  # The inside reaches the DMZ for the planned services only
  chain inside_to_dmz {
    ip saddr { 10.1.10.0/24, 10.1.20.0/24 } ip daddr 172.16.20.12 tcp dport 3128 accept
    ip6 saddr { 2001:db8:1:110::/64, 2001:db8:1:120::/64 } ip6 daddr 2001:db8:1:20::12 tcp dport 3128 accept
    ip saddr 10.1.10.0/24 ip daddr 172.16.20.10 tcp dport { 80, 443 } accept
    ip6 saddr 2001:db8:1:110::/64 ip6 daddr 2001:db8:1:20::10 tcp dport { 80, 443 } accept
    ip saddr 10.1.10.0/24 ip daddr 172.16.20.11 meta l4proto { tcp, udp } th dport 53 accept
    ip6 saddr 2001:db8:1:110::/64 ip6 daddr 2001:db8:1:20::11 meta l4proto { tcp, udp } th dport 53 accept
    ip saddr 10.9.10.10 tcp dport 22 accept
    ip6 saddr 2001:db8:1:910::10 tcp dport 22 accept
  }

  # The DMZ's own way out: nothing yet
  chain dmz_to_outside {
  }
}

# Destination NAT: the site's public addresses lead to the DMZ servers
table ip site_nat {
  chain prerouting {
    type nat hook prerouting priority dstnat; policy accept;
    iifname "eth1" ip daddr 192.0.2.80 tcp dport { 80, 443 } dnat to 172.16.20.10
    iifname "eth1" ip daddr 192.0.2.53 meta l4proto { tcp, udp } th dport 53 dnat to 172.16.20.11
  }
  chain postrouting {
    type nat hook postrouting priority srcnat; policy accept;
  }
}
NFT
cat > /etc/fw/site.d/15-mgmt.nft <<'NFT'
# Management of the firewall itself: from the transit side only (narrowed to admin1 in firewall-site-internal)
table inet site {
  chain input {
    iifname "eth3" tcp dport 22 accept
  }
}
NFT
cat > /etc/fw/site.d/20-egress.nft <<'NFT'
# The DMZ's way out: dns1 for DNS, proxy1 for the web. Nothing else leaves the site.
table inet site {
  chain dmz_to_outside {
    ip saddr 172.16.20.11 meta l4proto { tcp, udp } th dport 53 accept
    ip6 saddr 2001:db8:1:20::11 meta l4proto { tcp, udp } th dport 53 accept
    ip saddr 172.16.20.12 tcp dport { 80, 443 } accept
    ip6 saddr 2001:db8:1:20::12 tcp dport { 80, 443 } accept
  }
}
table ip site_nat {
  chain postrouting {
    oifname "eth1" ip saddr 172.16.20.0/24 snat to 192.0.2.1
  }
}
NFT
cat > /etc/fw/site.d/30-antispoof.nft <<'NFT'
# Ingress filtering on the outside interface, before connection tracking sees the packet
table inet site {
  set bogons4 {
    type ipv4_addr; flags interval
    elements = { 0.0.0.0/8, 10.0.0.0/8, 127.0.0.0/8, 169.254.0.0/16, 172.16.0.0/12, 192.0.2.0/24, 192.168.0.0/16 }
  }
  set bogons6 {
    type ipv6_addr; flags interval
    elements = { ::1/128, 2001:db8:1::/48, fc00::/7 }
  }
  chain antispoof {
    type filter hook prerouting priority raw; policy accept;
    iifname "eth1" ip saddr @bogons4 counter drop
    iifname "eth1" ip6 saddr @bogons6 counter drop
  }
}
NFT
cat > /etc/fw/site.d/40-pair.nft <<'NFT'
# The pair: VRRP advertisements (IP protocol 112) from the two firewalls' own addresses only
table inet site {
  chain input {
    iifname "eth1" ip saddr { 203.0.113.2, 203.0.113.3 } ip protocol 112 accept
    iifname "eth2" ip saddr { 172.16.20.2, 172.16.20.3 } ip protocol 112 accept
    iifname "eth3" ip saddr { 10.0.0.2, 10.0.0.3 } ip protocol 112 accept
  }
}
NFT
nft -f /etc/fw/site.nft
mkdir -p /etc/keepalived
cat > /etc/keepalived/keepalived.conf <<'KA'
global_defs {
  router_id fw-b
  script_user root
  enable_script_security
}
# One group: the three gateway addresses move together, so traffic never crosses both firewalls
vrrp_sync_group EDGE {
  group {
    OUTSIDE
    DMZ
    TRANSIT
  }
}
vrrp_instance OUTSIDE {
  state BACKUP
  interface eth1
  virtual_router_id 11
  priority 100
  advert_int 1
  virtual_ipaddress {
    203.0.113.1/24
  }
  virtual_ipaddress_excluded {
    2001:db8:ff::1/64
  }
}
vrrp_instance DMZ {
  state BACKUP
  interface eth2
  virtual_router_id 12
  priority 100
  advert_int 1
  virtual_ipaddress {
    172.16.20.1/24
  }
  virtual_ipaddress_excluded {
    2001:db8:1:20::1/64
  }
}
vrrp_instance TRANSIT {
  state BACKUP
  interface eth3
  virtual_router_id 13
  priority 100
  advert_int 1
  virtual_ipaddress {
    10.0.0.1/24
  }
  virtual_ipaddress_excluded {
    2001:db8:1::1/64
  }
}
KA
if pgrep -x keepalived >/dev/null; then kill -HUP $(cat /run/keepalived/keepalived.pid); else keepalived -D; fi
```

### What happened

On `inet`, choose the **VRRP** preset in **Capture**, or run `tcpdump -nni eth1 ip proto 112`: one line per second, `203.0.113.2 > 224.0.0.18: VRRPv2, Advertisement, vrid 11, prio 150`. On `fw-b`, `kill -USR1 $(cat /run/keepalived/keepalived.pid)` writes keepalived's state to `/tmp/keepalived.data`: `State = BACKUP` for each instance.

The answer to the prediction: before, `fw-a`, because the address was configured there by hand. Now still `fw-a`, as VRRP master.

```quiz
question: "Why are the three VRRP instances in one sync group?"
choices:
  - text: "So the outside, DMZ and transit gateways always sit on the same firewall, and both halves of a connection cross the same box"
    correct: true
    why: "A stateful firewall that sees only one direction of a session drops the other as invalid."
  - text: "Because VRRP can only carry one address"
    why: "One instance can carry several addresses; the group is about moving together."
  - text: "So fw-b can share the load"
    why: "This pair is active and backup: one firewall carries everything."
```

## Part 2 — The connection table on both firewalls

### The idea

conntrackd on each firewall sends its connections to the other over `eth9`, UDP port 3780. A small script, `ha-notify`, runs at each change of state:

| State | What the script does | conntrackd option |
|---|---|---|
| becomes master (`primary`) | commit the external cache into the kernel, flush both caches, reread the kernel's table, send it all to the peer | `-c`, `-f`, `-R`, `-B` |
| becomes backup | ask the master for its whole table | `-n` |
| fault | reset the kernel's timeouts so stale entries age out | `-t` |

The script follows `primary-backup.sh`, the one conntrack-tools ships for keepalived.

```show
title: "One connection, two tables"
text: "Live: the pair link while traffic crosses fw-a. Each dot is one conntrackd message."
live:
  link: fw-a:eth9
  filter: conntrackd sync
  label: "state update"
  color: "#2b8a3e"
simulate:
  - caption: "admin1 opens a session to web1 through fw-a. fw-a's kernel creates the connection and tells conntrackd."
    send: [{path: [admin1, fw-core, sw-tr, fw-a, sw-dmz, web1], label: "SYN tcp/22", color: "#e8590c"}]
  - caption: "conntrackd on fw-a sends the new connection to fw-b over eth9. fw-b keeps it in its external cache, not yet in its kernel."
    send: [{from: fw-a, to: fw-b, label: "new: 10.9.10.10 → 172.16.20.10:22", color: "#2b8a3e"}]
    ports: {fw-b:eth9: {text: "external cache", tone: info}}
  - caption: "fw-b answers with an acknowledgment: FTFW tracks every message and resends the lost ones."
    send: [{from: fw-b, to: fw-a, label: "ack", color: "#2b8a3e"}]
  - caption: "When fw-b becomes master, ha-notify runs conntrackd -c: the connection enters fw-b's kernel, and the next packet of the session is established there too."
    ports: {fw-b:eth9: {text: "committed", tone: ok}}
```

```show
title: "One connection, two tables, in a real run"
text: "After Task 2: one TCP session from admin1 (10.9.10.10) to web1 (172.16.20.10) port 22, through fw-a, and what each firewall's tables held seconds later."
simplifies: "The reply direction and the timeouts are cut from the entries; addresses are shown as host names."
scene:
  type: table
  from: "throwaway run of firewall-site-pair, Task 2: conntrack -L, conntrackd -i -e -s on fw-a, fw-b"
tables:
  "fw-a":
    columns: [table, connection, state]
    rows: []
  "fw-b":
    columns: [table, connection, state]
    rows: []
simulate:
  - caption: "admin1 opens a session to web1 on TCP 22. fw-a's kernel tracks it: ESTABLISHED, admin1 port 51742 to web1 port 22."
    tables: {"fw-a": {set: [["kernel (conntrack -L)", "admin1:51742 → web1:22", ESTABLISHED]]}}
  - caption: "conntrackd on fw-a hears of it from the kernel and keeps it in its own (internal) cache."
    tables: {"fw-a": {set: [["conntrackd internal cache", "admin1:51742 → web1:22", ESTABLISHED]]}}
  - caption: "It sends the entry to fw-b over eth9. fw-b's conntrackd keeps it in its external cache: the connections the peer carries. No messages were lost on the way."
    tables: {"fw-b": {set: [["conntrackd external cache", "admin1:51742 → web1:22", ESTABLISHED]]}}
    mark: {"fw-b": {"conntrackd external cache": ok}}
  - caption: "fw-b's kernel has no entry: 0 flow entries. Synced isn't committed. Only when fw-b becomes master does ha-notify run conntrackd -c and move the entry into its kernel."
    tables: {"fw-b": {set: [["kernel (conntrack -L)", "(none)", 0 entries]]}}
    mark: {"fw-b": {"kernel (conntrack -L)": warn}}
```

**Task 2.** Start conntrackd and the notify script on `fw-a`, with strict TCP tracking:

```bash on:fw-a
sysctl -qw net.netfilter.nf_conntrack_tcp_loose=0
cat > /etc/fw/site.d/45-sync.nft <<'NFT'
# The pair link carries the state sync (conntrackd, UDP 3780) and nothing else
table inet site {
  chain input {
    iifname "eth9" ip saddr { 10.0.9.1, 10.0.9.2 } udp dport 3780 accept
  }
}
NFT
nft -f /etc/fw/site.nft
mkdir -p /etc/conntrackd
cat > /etc/conntrackd/conntrackd.conf <<'CTD'
# conntrackd: copy the connection-tracking table to the other firewall over the pair link (eth9)
Sync {
  Mode FTFW {
  }
  UDP {
    IPv4_address 10.0.9.1
    IPv4_Destination_Address 10.0.9.2
    Port 3780
    Interface eth9
    Checksum on
  }
}
General {
  HashSize 8192
  HashLimit 65535
  LogFile /var/log/conntrackd.log
  LockFile /var/lock/conntrackd.lock
  UNIX {
    Path /var/run/conntrackd.ctl
  }
  NetlinkBufferSize 2097152
  NetlinkBufferSizeMaxGrowth 8388608
  # Copy only what the pair forwards: not the firewalls' own traffic, not the pair link itself
  Filter From Userspace {
    Protocol Accept {
      TCP
      UDP
    }
    Address Ignore {
      IPv4_address 127.0.0.1
      IPv4_address 10.0.9.0/30
      IPv4_address 203.0.113.1
      IPv4_address 203.0.113.2
      IPv4_address 203.0.113.3
      IPv4_address 172.16.20.1
      IPv4_address 172.16.20.2
      IPv4_address 172.16.20.3
      IPv4_address 10.0.0.1
      IPv4_address 10.0.0.2
      IPv4_address 10.0.0.3
      IPv6_address ::1
      IPv6_address 2001:db8:ff::1
      IPv6_address 2001:db8:ff::2
      IPv6_address 2001:db8:ff::3
      IPv6_address 2001:db8:1:20::1
      IPv6_address 2001:db8:1:20::2
      IPv6_address 2001:db8:1:20::3
      IPv6_address 2001:db8:1::1
      IPv6_address 2001:db8:1::2
      IPv6_address 2001:db8:1::3
    }
  }
}
CTD
cat > /usr/local/bin/ha-notify <<'SH'
#!/bin/sh
# ha-notify primary|backup|fault: keepalived runs it when the pair changes state
# (after conntrack-tools' doc/sync/primary-backup.sh)
echo "$(date '+%F %T') $1" >> /var/log/ha-events
echo "$1" > /run/ha-state
c="conntrackd -C /etc/conntrackd/conntrackd.conf"
[ -S /var/run/conntrackd.ctl ] || exit 0
case "$1" in
  primary) $c -c; $c -f; $c -R; $c -B ;;   # commit the peer's connections to the kernel, then resync
  backup)  $c -n ;;                        # ask the primary for a full copy of its table
  fault)   $c -t ;;                        # reset the kernel table's timeouts (PurgeTimeout), so stale entries age out
esac >> /var/log/ha-notify.log 2>&1
SH
chmod 755 /usr/local/bin/ha-notify
pgrep -x conntrackd >/dev/null || { rm -f /var/lock/conntrackd.lock /var/run/conntrackd.ctl; conntrackd -C /etc/conntrackd/conntrackd.conf -d; }
# keepalived runs the notify script on every change of state of the group
cat > /etc/keepalived/keepalived.conf <<'KA'
global_defs {
  router_id fw-a
  script_user root
  enable_script_security
}
# One group: the three gateway addresses move together, so traffic never crosses both firewalls
vrrp_sync_group EDGE {
  group {
    OUTSIDE
    DMZ
    TRANSIT
  }
  notify_master "/usr/local/bin/ha-notify primary"
  notify_backup "/usr/local/bin/ha-notify backup"
  notify_fault "/usr/local/bin/ha-notify fault"
}
vrrp_instance OUTSIDE {
  state BACKUP
  interface eth1
  virtual_router_id 11
  priority 150
  advert_int 1
  virtual_ipaddress {
    203.0.113.1/24
  }
  virtual_ipaddress_excluded {
    2001:db8:ff::1/64
  }
}
vrrp_instance DMZ {
  state BACKUP
  interface eth2
  virtual_router_id 12
  priority 150
  advert_int 1
  virtual_ipaddress {
    172.16.20.1/24
  }
  virtual_ipaddress_excluded {
    2001:db8:1:20::1/64
  }
}
vrrp_instance TRANSIT {
  state BACKUP
  interface eth3
  virtual_router_id 13
  priority 150
  advert_int 1
  virtual_ipaddress {
    10.0.0.1/24
  }
  virtual_ipaddress_excluded {
    2001:db8:1::1/64
  }
}
KA
kill -HUP $(cat /run/keepalived/keepalived.pid)
```

The same on `fw-b`, with the pair link's addresses the other way round and priority 100:

```bash on:fw-b
sysctl -qw net.netfilter.nf_conntrack_tcp_loose=0
cat > /etc/fw/site.d/45-sync.nft <<'NFT'
# The pair link carries the state sync (conntrackd, UDP 3780) and nothing else
table inet site {
  chain input {
    iifname "eth9" ip saddr { 10.0.9.1, 10.0.9.2 } udp dport 3780 accept
  }
}
NFT
nft -f /etc/fw/site.nft
mkdir -p /etc/conntrackd
cat > /etc/conntrackd/conntrackd.conf <<'CTD'
# conntrackd: copy the connection-tracking table to the other firewall over the pair link (eth9)
Sync {
  Mode FTFW {
  }
  UDP {
    IPv4_address 10.0.9.2
    IPv4_Destination_Address 10.0.9.1
    Port 3780
    Interface eth9
    Checksum on
  }
}
General {
  HashSize 8192
  HashLimit 65535
  LogFile /var/log/conntrackd.log
  LockFile /var/lock/conntrackd.lock
  UNIX {
    Path /var/run/conntrackd.ctl
  }
  NetlinkBufferSize 2097152
  NetlinkBufferSizeMaxGrowth 8388608
  # Copy only what the pair forwards: not the firewalls' own traffic, not the pair link itself
  Filter From Userspace {
    Protocol Accept {
      TCP
      UDP
    }
    Address Ignore {
      IPv4_address 127.0.0.1
      IPv4_address 10.0.9.0/30
      IPv4_address 203.0.113.1
      IPv4_address 203.0.113.2
      IPv4_address 203.0.113.3
      IPv4_address 172.16.20.1
      IPv4_address 172.16.20.2
      IPv4_address 172.16.20.3
      IPv4_address 10.0.0.1
      IPv4_address 10.0.0.2
      IPv4_address 10.0.0.3
      IPv6_address ::1
      IPv6_address 2001:db8:ff::1
      IPv6_address 2001:db8:ff::2
      IPv6_address 2001:db8:ff::3
      IPv6_address 2001:db8:1:20::1
      IPv6_address 2001:db8:1:20::2
      IPv6_address 2001:db8:1:20::3
      IPv6_address 2001:db8:1::1
      IPv6_address 2001:db8:1::2
      IPv6_address 2001:db8:1::3
    }
  }
}
CTD
cat > /usr/local/bin/ha-notify <<'SH'
#!/bin/sh
# ha-notify primary|backup|fault: keepalived runs it when the pair changes state
# (after conntrack-tools' doc/sync/primary-backup.sh)
echo "$(date '+%F %T') $1" >> /var/log/ha-events
echo "$1" > /run/ha-state
c="conntrackd -C /etc/conntrackd/conntrackd.conf"
[ -S /var/run/conntrackd.ctl ] || exit 0
case "$1" in
  primary) $c -c; $c -f; $c -R; $c -B ;;   # commit the peer's connections to the kernel, then resync
  backup)  $c -n ;;                        # ask the primary for a full copy of its table
  fault)   $c -t ;;                        # reset the kernel table's timeouts (PurgeTimeout), so stale entries age out
esac >> /var/log/ha-notify.log 2>&1
SH
chmod 755 /usr/local/bin/ha-notify
pgrep -x conntrackd >/dev/null || { rm -f /var/lock/conntrackd.lock /var/run/conntrackd.ctl; conntrackd -C /etc/conntrackd/conntrackd.conf -d; }
# keepalived runs the notify script on every change of state of the group
cat > /etc/keepalived/keepalived.conf <<'KA'
global_defs {
  router_id fw-b
  script_user root
  enable_script_security
}
# One group: the three gateway addresses move together, so traffic never crosses both firewalls
vrrp_sync_group EDGE {
  group {
    OUTSIDE
    DMZ
    TRANSIT
  }
  notify_master "/usr/local/bin/ha-notify primary"
  notify_backup "/usr/local/bin/ha-notify backup"
  notify_fault "/usr/local/bin/ha-notify fault"
}
vrrp_instance OUTSIDE {
  state BACKUP
  interface eth1
  virtual_router_id 11
  priority 100
  advert_int 1
  virtual_ipaddress {
    203.0.113.1/24
  }
  virtual_ipaddress_excluded {
    2001:db8:ff::1/64
  }
}
vrrp_instance DMZ {
  state BACKUP
  interface eth2
  virtual_router_id 12
  priority 100
  advert_int 1
  virtual_ipaddress {
    172.16.20.1/24
  }
  virtual_ipaddress_excluded {
    2001:db8:1:20::1/64
  }
}
vrrp_instance TRANSIT {
  state BACKUP
  interface eth3
  virtual_router_id 13
  priority 100
  advert_int 1
  virtual_ipaddress {
    10.0.0.1/24
  }
  virtual_ipaddress_excluded {
    2001:db8:1::1/64
  }
}
KA
kill -HUP $(cat /run/keepalived/keepalived.pid)
```

| Piece | Meaning |
|---|---|
| `nf_conntrack_tcp_loose=0` | no mid-stream pickup: an unknown TCP segment is `invalid` |
| `45-sync.nft` | the pair link accepts conntrackd's UDP 3780 from the two pair addresses, nothing else |
| `Mode FTFW` | the reliable sync protocol |
| `UDP { IPv4_address … IPv4_Destination_Address … Port 3780 Interface eth9 }` | send to the peer, from this firewall's own pair address, on the dedicated link |
| `Filter From Userspace` | what is copied: `Protocol Accept` TCP and UDP; `Address Ignore` the firewalls' own addresses and VIPs, since their own sessions don't move |
| `conntrackd -C … -d` | start as a daemon; started before keepalived's reload so the first notify finds it |
| `notify_master`, `notify_backup`, `notify_fault` | keepalived runs these on each change of the group's state |

### What happened

`conntrackd -s network` on `fw-b` counts the messages received; `conntrackd -e` lists the external cache: the connections `fw-a` carries now. On `fw-a`, `conntrackd -i` lists its own (internal) cache.

Watch `fw-a`–`fw-b` in **Capture** with the **conntrackd sync** preset while you run a grid: a burst of updates for each burst of connections. No other IP traffic crosses `eth9`.

```quiz
question: "fw-b's external cache holds the session, but ha-notify never runs conntrackd -c. fw-a fails. What happens to the session?"
choices:
  - text: "It dies: fw-b's kernel never learned the connection, so with tcp_loose at 0 the next segment is invalid and dropped"
    correct: true
    why: "Synced is not committed: the cache lives in conntrackd, the rule set asks the kernel."
  - text: "It survives, because conntrackd has it"
    why: "conntrackd doesn't filter packets; the kernel does."
  - text: "fw-b refuses to become master"
    why: "VRRP doesn't know about conntrackd at all."
```

## Part 3 — Fail fw-a in the middle of a session

### The idea

The test that counts is a session's: a high availability (HA) test. `assess hatest` on `admin1` opens one TCP session to `web1`'s echo service through the pair. It sends a probe every 0.2 s for 30 s and waits for each echo. Meanwhile it asks every 0.3 s who answers on the VIP `10.0.0.1:22`: each firewall's banner names it.

It passes when the address moved, the session never broke, at most 3 seconds were spent waiting for a late echo, and a grid from `admin1` to the DMZ and the Internet, run while `fw-b` held the address, matched the plan.

```show
title: "The gateway moves, the session stays"
text: "Step through the HA test while fw-a fails."
simulate:
  - caption: "admin1's session to web1 runs through fw-a, master of 10.0.0.1 and 172.16.20.1. Every probe is echoed."
    send: [{path: [admin1, fw-core, sw-tr, fw-a, sw-dmz, web1], label: "probe", color: "#e8590c"}, {path: [web1, sw-dmz, fw-a, sw-tr, fw-core, admin1], label: "echo", color: "#c2255c", at: 0.5}]
    ports: {fw-a:eth3: {text: "master", tone: ok}}
  - caption: "keepalived stops on fw-a. fw-b becomes master, ha-notify commits the synced connections, and the addresses move to fw-b."
    ports: {fw-a:eth3: {text: down, tone: bad}, fw-b:eth3: {text: "master", tone: ok}}
  - caption: "The next probe reaches fw-b. Its kernel knows the connection, so ct state established accepts it."
    send: [{path: [admin1, fw-core, sw-tr, fw-b, sw-dmz, web1], label: "probe", color: "#e8590c"}, {path: [web1, sw-dmz, fw-b, sw-tr, fw-core, admin1], label: "echo", color: "#c2255c", at: 0.5}]
```

```show
title: "Who held the address, and when"
text: "The HA test's own timeline from our run: who answered on the gateway address, and what admin1's one session saw."
simplifies: "The test polls every 0.3 s, so each time is when admin1 first saw the change; the slots are events, not to scale."
scene:
  type: lanes
  from: "firewall-site-pair, Task 3: assess hatest on admin1 (this README)"
  lanes: [{fwa: fw-a}, {fwb: fw-b}, {sess: "admin1's session"}]
  slots: [{t0: "+0.0 s"}, {t4: "+4.6 s"}, {t17: "+17.5 s"}, {end: "end of the 30 s"}]
simulate:
  - caption: "At the start fw-a is master and answers on the gateway address 10.0.0.1. admin1's session to web1's echo service runs through it."
    pins: {now: t0}
    mark: {fwa.t0: {text: holds the address, tone: ok}, fwb.t0: {text: backup, tone: muted}, sess.t0: {text: probes echoed, tone: ok}}
  - caption: "keepalived is stopped on fw-a. By +4.6 s fw-b answers on the address: it became master, and ha-notify put the synced connections into its kernel."
    pins: {now: t4}
    mark: {fwa.t4: {text: keepalived stopped, tone: bad}, fwb.t4: {text: holds the address, tone: ok}, sess.t4: {text: still echoed, tone: ok}}
  - caption: "While fw-b held the address, the test ran a grid from admin1 to the DMZ and the Internet: 26 probes, 26 as planned. fw-b carried the traffic under the plan, not just carried it."
    mark: {fwb.t4: {text: "grid: 26/26 as planned", tone: ok}}
  - caption: "keepalived starts again on fw-a. With the higher priority it takes the address back (VRRP preemption) at +17.5 s, and the session survives that move too."
    pins: {now: t17}
    mark: {fwa.t17: {text: takes it back, tone: ok}, fwb.t17: {text: backup again, tone: muted}, sess.t17: {text: still echoed, tone: ok}}
  - caption: "The result: 132 probes, 0 seconds spent waiting for a late echo, and the session alive at the end. PASS."
    pins: {now: end}
    mark: {sess.end: {text: "alive, 0 s late", tone: ok}}
```

**Predict.** If conntrackd weren't running, which would happen with `tcp_loose` at `0`: the session dies, or it pauses and recovers?

**Task 3.** Run **HA test from admin1 (30 s)** in **Tests**. It saves its result. While it runs, fail `fw-a`, and bring it back after about 10 s:

```bash on:fw-a
for i in $(seq 150); do conntrack -L -p tcp --orig-dst 172.16.20.10 --dport 22 --state ESTABLISHED 2>/dev/null | grep -q . && break; sleep 0.2; done
pkill -x keepalived
for i in $(seq 50); do ip -4 addr show | grep -q ' 172.16.20.1/' || break; sleep 0.2; done
sleep 10      # fw-b holds the addresses while the test runs its grid
keepalived -D
for i in $(seq 100); do ip -4 addr show | grep -q ' 172.16.20.1/' && break; sleep 0.2; done
```

The first loop waits, for up to 30 seconds, until `fw-a`'s connection tracking table (`conntrack -L`) holds the test's session to `web1`: then the test is running, and the failure lands inside it.

`pkill -x keepalived` stops keepalived, which removes the addresses from `fw-a`; the next loop waits, for up to 10 seconds, until they are gone. `keepalived -D` starts it again; with the higher priority `fw-a` takes the addresses back (VRRP **preemption**), the last loop waits for that, and the session survives that move too.

### What happened

The test prints who held the address, and when:

```text
who held the virtual address:
  +  3.2 s  fw-a
  +  4.6 s  fw-b
  + 17.5 s  fw-a
probes sent 132; seconds spent waiting for an echo that was late: 0
session: alive at the end
grid from admin1 to the DMZ and the Internet while fw-b held the address: 26 probes, 26 as planned
result: PASS: the address moved and the session survived
```

**Compare.** These runs of the same test were measured while building this lab, with conntrackd stopped on both firewalls:

| conntrackd | `tcp_loose` | Late seconds | Session |
|---|---|---|---|
| running | `0` | 0 | alive |
| stopped | `1` (the default) | 6 | alive, picked up mid-stream after a stall |
| stopped | `0` | 9, then no answer for 10 s | dead |

The answer to the prediction: it dies. With pickup on it survives, but `fw-b` would then accept any mid-stream segment, allowed or not. The third row is the plan's strict tracking without the shared table.

```quiz
question: "Which part of the HA test shows that fw-b doesn't just carry traffic, but carries it under the plan?"
choices:
  - text: "The grid it runs while fw-b holds the address"
    correct: true
    why: "A backup with an old or empty rule set would pass the session test and fail the grid."
  - text: "The list of who held the address"
    why: "That only shows the address moved."
  - text: "The late seconds"
    why: "Those measure the session, not the rules."
```

## Summary

- A pair of stateful firewalls must move two things when one fails: the addresses and the connections. VRRP moves the first, and conntrackd copies the second.
- The three gateway addresses move together in one sync group. If only one moved, each firewall would see half of every connection.
- With strict tracking, a firewall drops a segment that belongs to no connection it knows. Sessions then survive only if the other firewall already has a copy of them.
- conntrackd sends each change over a cable between the two firewalls. On takeover, the new master commits its copy into its kernel.
- You failed the first firewall in the middle of a session and brought it back. The session survived both moves.
- Without the copy, the same test ended with a dead session under strict tracking, or a stall under the default setting, which accepts any mid-stream segment.
- The copy is made after the fact, so a connection opened in the last instant before a crash can be lost. And one wrong rule set fails on both firewalls together.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Virtual IP address | A gateway address that belongs to the pair, not to one box | Two problems, two daemons |
| Master and backup | The firewall that holds the addresses now, and the one that waits | Two problems, two daemons |
| Strict tracking | No mid-stream pickup: an unknown TCP segment is invalid and dropped | What fw-b does with a packet it has never seen |
| conntrackd | The daemon that copies connection state to the peer | conntrackd and FTFW |
| FTFW | conntrackd's reliable mode: it tracks its messages and resends lost ones | conntrackd and FTFW |
| External cache | The peer's connections, kept outside this firewall's kernel until takeover | conntrackd and FTFW |
| Commit | Loading the external cache into the kernel on takeover | conntrackd and FTFW |
| Sync group | VRRP instances that change state together | Part 1 — VRRP for the three gateway addresses |
| Priority | The number that decides which firewall becomes master; the higher one wins | Part 1 — VRRP for the three gateway addresses |
| Advertisement | The message a master sends every second to show it is alive | Part 1 — VRRP for the three gateway addresses |
| Preemption | The higher-priority firewall takes the addresses back when it returns | Part 3 — Fail fw-a in the middle of a session |

## Verify

```console
labctl check firewall-site-pair
```

## Security lens

- The pair link carries every connection the site has, in clear. Anyone on it could read or forge state, which is why it is a cable between the two boxes, and why `45-sync.nft` accepts only UDP 3780 from the two pair addresses.
- VRRP version 2 as configured here has no authentication: a host on the outside segment that sends advertisements with priority 255 becomes the site's gateway. `40-pair.nft` accepts VRRP only from the firewalls' own addresses, but a forged source address on a shared segment isn't stopped by that. Keep these segments to the firewalls and their neighbors.
- Two firewalls with one rule set fail together if the rule set is wrong. The pair protects against a broken box, not against a broken rule.

## Further consideration

1. `fw-a` takes the addresses back as soon as it returns. When would you rather it waited (`nopreempt`), and what does that cost?
2. The test stopped keepalived, so `fw-a` announced its departure. What would change if `fw-a` lost power instead?

## Reference

- [conntrack-tools user manual](https://conntrack-tools.netfilter.org/manual.html): state synchronization, FT-FW, the dedicated link, port 3780 in its examples, the keepalived integration and its `primary-backup.sh` script, which ha-notify follows (Concepts, Part 2)
- conntrackd's own help (`conntrackd -h`, version 1.4.8): `-c`, `-f`, `-R`, `-B`, `-n`, `-t` (Part 2)
- [Linux kernel: Netfilter Conntrack Sysfs variables](https://docs.kernel.org/networking/nf_conntrack-sysctl.html): `nf_conntrack_tcp_loose` (Concepts)
- [keepalived](https://www.keepalived.org/) and its [configuration documentation](https://github.com/acassen/keepalived/tree/master/doc): `vrrp_sync_group`, `virtual_ipaddress_excluded`, `notify_master`, `enable_script_security` (Parts 1 and 2)
- [RFC 3768](https://www.rfc-editor.org/rfc/rfc3768.html): VRRP version 2, IPv4 only, the version keepalived sends here (Part 1)
- [RFC 5798](https://www.rfc-editor.org/rfc/rfc5798.html): VRRP version 3, priority 0 on shutdown, preemption, 224.0.0.18 (Parts 1 and 3)
- [Firewall SRG V-206696](https://stigviewer.com/stigs/firewall_security_requirements_guide/2026-05-23/finding/V-206696): "The firewall must fail to a secure state upon the failure of the following: system initialization, shutdown, or system abort." (the checklist row this lab answers)
- [RFC 2338 §1](https://www.rfc-editor.org/rfc/rfc2338.html#section-1), April 1998: the original VRRP specification, the single point of failure it removes, and its proprietary relatives (Introduction)
- [RFC 3768 §5.3.6 and §10](https://www.rfc-editor.org/rfc/rfc3768.html#section-5.3.6), April 2004: why VRRP's authentication types were removed, and the TTL check that remains (Part 1)
