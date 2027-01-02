# ICE, STUN and TURN: audio through a relay

## Introduction

**Where we are.** This series, *A phone behind NAT*, follows alice, whose phone sits behind her
home router's Network Address Translation (NAT). So far the Private Branch Exchange (PBX) fixed
everything from the office side (`voip-nat-signalling`, `voip-nat-one-way-audio`,
`voip-nat-keepalive`). This lab puts a firewall in the way of the voice and lets the phone find a
path on its own.

**The problem.** A phone behind NAT doesn't know the address the outside world sees, and some
paths can't be opened from either end at all. Three protocols answer that: Session Traversal
Utilities for NAT (STUN) tells the phone its outside address; Traversal Using Relays around NAT
(TURN) rents it an address on a relay; Interactive Connectivity Establishment (ICE) tries the
candidate paths and keeps one that works.

**Where it came from: NAT behavior.** F. Audet and C. Jennings wrote RFC 4787 (Request for
Comments 4787) in January 2007. NAT vendors, they report, would rather build predictable NATs but
didn't know how best to, or how to describe their behavior
([RFC 4787 §2](https://www.rfc-editor.org/rfc/rfc4787.html#section-2)).

**Classic STUN.** The first STUN, RFC 3489 (Rosenberg, Weinberger, Huitema and Mahy, March 2003), set
out to solve NAT traversal on its own: find out whether there is a NAT and of which type, learn the
outside address and port, and write them into protocols such as the Session Initiation Protocol
(SIP). Classic STUN had no way to tell when the learned address would work. Its classification of
NAT types was also faulty, because many NATs fit none of its types.

**STUN as a tool.** So RFC 5389 (October 2008) recast STUN as one tool inside complete solutions
([RFC 5389 §2](https://www.rfc-editor.org/rfc/rfc5389.html#section-2)). RFC 8489, the version used here,
replaced RFC 5389 in February 2020 ([RFC 8489](https://www.rfc-editor.org/rfc/rfc8489.html)).

**Where this lab fits.** It is the last of four labs in the nat series of the Internet Protocol
(IP) telephony module, after `voip-nat-keepalive`. The qos series comes next, from
`voip-qos-marking`. The reading `voip-reading-nat-traversal` covers STUN, TURN and ICE in depth.

## Before you start

This lab assumes you know how a router's translation table lets replies in, what address a phone
names for its voice, and how the office phone system answers audio at its source. These lessons cover that:

- `voip-nat-keepalive`: the previous lab. alice can be called at any time, and calls have sound
  both ways.
- `voip-nat-one-way-audio`: the Session Description Protocol (SDP) address and symmetric Real-time Transport Protocol (RTP).
- `voip-reading-nat-traversal`: Network Address Translation (NAT) traversal with Session Traversal
  Utilities for NAT (STUN), Traversal Using Relays around NAT (TURN) and Interactive Connectivity
  Establishment (ICE), explained in more depth.

## Scenario

The head office's security team puts a firewall on r1. From the Internet it now lets in only two
things: Session Initiation Protocol (SIP) to the Private Branch Exchange (PBX), and one port on a
new server at the edge of the office network. Calls to and from alice still ring and connect, but
nobody hears anything.

In this lab you see why, then let alice's phone find a path for its audio on its own: first by
learning its outside address, then by renting an address on the edge server that relays her audio.

| Node | Interface | Address | Role |
|---|---|---|---|
| `alice` | eth1 | `192.168.1.10/24` | phone 1001, behind nat1 |
| `nat1` | eth1 / eth2 | `192.168.1.1/24` / `203.0.113.2/24` | home router, masquerade with random ports |
| `r1` | eth1 / eth2 / eth3 / eth4 | `203.0.113.1/24` / `10.0.10.1/24` / `10.0.2.1/24` / `10.0.20.1/24` | the Internet, the head office, and now its firewall |
| `pbx` | eth1 | `10.0.10.10/24` | Asterisk, RTP ports 10000–10099 |
| `bob` | eth1 | `10.0.2.12/24` | phone 1002 |
| `turn` | eth1 | `10.0.20.10/24` | coturn: a STUN and TURN server on User Datagram Protocol (UDP) port 3478 |

**What's real here, and what stands in.** The PBX (Asterisk 20), the phones (pjsua 2.14), nat1 and
the TURN server (coturn 4.6) are real software, and every STUN, TURN and RTP packet quoted here
comes from a run of this lab. Some things stand in:

- **r1 plays both the Internet and the office firewall.** A real office has a separate firewall at
  its edge; here r1's nftables rules do that job.
- **The head office's addresses are private** (`10.0.x.x`). A real office would put its PBX and TURN
  server on public addresses; here r1 routes to them directly, so only the firewall is in the way.
- **Only the lab interfaces take part.** Each node also has a management interface (`eth0`) that
  isn't part of the story. alice's phone binds to her home Local Area Network (LAN) address, and the PBX is told to offer
  only `10.0.10.10` in ICE (`ice_deny` and `ice_permit` in its `rtp.conf`), so neither of them sends
  media that way.
- **The phones have no microphone or speaker.** Each plays a tone as G.711 audio, PCM mu-law (PCMU); "alice hears bob" means her phone
  receives his RTP packets. `phone quality 6 1002` calls bob, waits 6 seconds, prints the packet
  counts and hangs up.

## Concepts for this lab

Until now the PBX solved alice's NAT problems on its own side: it rewrote her Contact, sent her
audio back to where it came from, and kept her pinhole open. All of that needed the PBX to receive
her packets. Once a firewall stops them, the phone has to find a working path itself. Three
standards do that together.

### What kind of NAT nat1 is

**The plain idea.** Some NATs give a phone one outside address and port and use it for everything
the phone sends. Others give it a new outside port for each place it talks to, and let in only the
replies from that one place. The second kind is the hard one.

The Request for Comments (RFC) 4787 names the two behaviors separately:

| Behavior | RFC 4787 term | What nat1 does |
|---|---|---|
| Mapping: which outside port a flow gets | Endpoint-Independent Mapping, or Address and Port-Dependent Mapping (§4.1) | a new random port for each destination (`masquerade random`): address and port-dependent |
| Filtering: what may come in on that port | Endpoint-Independent Filtering, or Address and Port-Dependent Filtering (§5) | only replies from the exact address and port it sent to (its `ct state` rules): address and port-dependent |

The older RFC 3489 called a NAT that maps this way "symmetric" (§5). RFC 4787 REQ-1 asks every NAT
for endpoint-independent mapping, because tools like STUN need it. Many routers don't do it.

**Why this lab uses RFC 4787's words.** NATs differ so widely in how they handle traffic that it is
very hard to predict how any protocol will behave through one. So the RFC gives both a shared
vocabulary and a set of requirements
([RFC 4787 §2](https://www.rfc-editor.org/rfc/rfc4787.html#section-2)).

Its reason for REQ-1 is the cost of failing it: without endpoint-independent mapping, address-learning methods
such as STUN stop working, and the application is pushed onto a UDP relay, which it calls "very
often impractical" ([RFC 4787 §4.1](https://www.rfc-editor.org/rfc/rfc4787.html#section-4.1)).

Filtering is a real trade-off, and the RFC says so. Endpoint-independent filtering lets the most
applications work, but it is less secure: an unwanted packet can get in through a port that happens
to be open. So REQ-8 recommends it only where application transparency matters most, and
address-dependent filtering where stricter filtering matters more
([RFC 4787 §5](https://www.rfc-editor.org/rfc/rfc4787.html#section-5)). nat1 is stricter than either.

### STUN: "what address do you see?"

Session Traversal Utilities for NAT (STUN, RFC 8489) is a small request and answer. The phone sends
a **Binding request** to a STUN server, UDP port 3478 by default (§8.1). The server copies the source
address and port it saw into an attribute, disguised with an exclusive or (XOR), and sends it
back (§2). The attribute is called **XOR-MAPPED-ADDRESS**.

The "XOR" is a disguise. The port is XORed with the top 16 bits of the fixed magic cookie
`0x2112A442`, and an IPv4 address with the whole cookie (§14.2). Some NATs rewrite any 4 bytes that
look like their own public address, and the disguise stops them (§14.2).

**Why STUN became a tool, not a solution.** The first STUN set out to solve NAT traversal on its own.
Experience showed that the learned address sometimes worked with a peer and sometimes didn't, and STUN
had no way to tell which, and no remedy when it failed. So STUN is now one tool inside complete
solutions such as Interactive Connectivity Establishment, below
([RFC 5389 §2](https://www.rfc-editor.org/rfc/rfc5389.html#section-2)).

### TURN: renting an address on a relay

Traversal Using Relays around NAT (TURN, RFC 8656) goes further. The phone asks the server for an
**allocation**: an address and port on the server, the **relayed transport address** (§2), that
forwards to the phone whatever arrives there.

- TURN needs a username and password: the long-term credential mechanism (§5). The first Allocate is
  refused with a 401 that carries a realm and a nonce; the second carries the username and a
  message integrity code.
- An allocation lasts 600 seconds unless refreshed (§6).
- A **permission** names a peer's Internet Protocol (IP) address. The server drops data from any address without one,
  comparing addresses only, not ports (§9). A permission lasts 300 seconds.
- Data travels either inside Send and Data indications, or in **ChannelData** messages with a
  4-byte header in place of STUN's 20 (§3.4, §3.5).

Relaying costs the server's owner bandwidth, so RFC 8656 says to use it only when no direct path can
be found (§1).

### ICE: try every path, keep one that works

Interactive Connectivity Establishment (ICE, RFC 8445) puts it together. Each side gathers
**candidates**, the addresses it might be reached at (§4):

| Type | `typ` in the SDP | Where it comes from | Recommended type preference (§5.1.2.2) |
|---|---|---|---|
| host | `host` | an address on the phone itself | 126 |
| server-reflexive | `srflx` | the NAT's outside address, learned with STUN | 100 |
| relayed | `relay` | an allocation on a TURN server | 0 |
| peer-reflexive | `prflx` | learned during the checks | 110 |

Each candidate is an `a=candidate:` line in the Session Description Protocol (SDP): a foundation, a
component (1 for RTP, 2 for the RTP Control Protocol, RTCP), `UDP`, a priority, the address and port, `typ`, and for every type
but host the related address, `raddr` and `rport` (RFC 8839 §5.1). The `c=` and `m=` lines carry the
**default candidate**, the one a phone without ICE would use (RFC 8839 §4.2.1.2).

Then both sides pair their candidates and send a STUN Binding request on each pair: a
**connectivity check** (RFC 8445 §4). A pair whose check is answered is valid, and media goes on the
best valid pair.

## Part 1 — A firewall that lets in no media

**Why.** The security team won't open the PBX's 100 RTP ports to the whole Internet. It opens SIP to
the PBX and one UDP port, 3478, to the new edge server, `turn`. Everything else new from the
Internet is dropped.

**Task 1.** Load the head office firewall on r1:

```bash on:r1
nft -f - <<'NFT'
table ip office
delete table ip office
table ip office {
  chain forward {
    type filter hook forward priority filter; policy accept;
    ct state established,related accept
    iifname "eth1" ip daddr 10.0.10.10 udp dport 5060 accept comment "SIP to the PBX"
    iifname "eth1" ip daddr 10.0.20.10 udp dport 3478 accept comment "STUN and TURN to the edge server"
    iifname "eth1" counter drop comment "anything else new from the Internet: dropped"
  }
}
NFT
```

Read it top to bottom:

- `chain forward` sees every packet r1 routes; `policy accept` lets through what no rule drops, so
  the office can still send anything out.
- `ct state established,related accept`: replies to flows the office started come back in.
- The two `iifname "eth1"` accepts: from the Internet side, only SIP (UDP 5060) to the PBX and STUN
  and TURN (UDP 3478) to `turn`.
- The last rule counts and drops every other new flow from the Internet.

**Predict.** The SIP still gets through. What happens to alice's RTP to `10.0.10.10:100xx`?

```show
title: "Task 1: SIP gets in, alice's audio doesn't"
text: Simulated. The firewall on r1 lets in SIP to the PBX; alice's RTP is a new flow to another port.
simplifies: One RTP packet each way is drawn; a call sends 50 a second in each direction.
simulate:
  - caption: alice calls bob. Her INVITE to the PBX's port 5060 matches the firewall's first accept rule, and the call is answered.
    send:
      - {path: [alice, nat1, r1, pbx], label: INVITE, color: "#1c7ed6"}
  - caption: alice's phone sends RTP to the PBX's media port. To r1 that is a new flow from the Internet to a port it doesn't allow, so the last rule drops it.
    send:
      - {path: [alice, nat1, r1], label: RTP, color: "#c92a2a", drop: "firewall: dropped",
         pdu: {proto: RTP over UDP, Source IP: 203.0.113.2, Destination IP: 10.0.10.10, Destination port: "10066"}}
  - caption: The PBX never hears alice, so symmetric RTP has nothing to answer. Its only other address for her is the c= line of her SDP, 192.168.1.10, which r1 can't route.
    send:
      - {path: [pbx, r1], label: RTP, color: "#c92a2a", drop: "no route to 192.168.1.10"}
```

Run **alice calls bob, then counts the RTP** in **Tests**:

```text
  [CONFIRMED] To: sip:1002@10.0.10.10;tag=BaGvqqShbB7u2sdDwXjmkzkOyKjbkxe1
    #0 audio PCMU @8kHz, sendrecv, peer=-
 RX pt=0, last update:00h:00m:03.096s ago
    total 0pkt 0B (0B +IP hdr) @avg=0bps/0bps
 TX pt=0, ptime=20, last update:never
    total 399pkt 63.8KB (79.8KB +IP hdr) @avg=63.9Kbps/79.9Kbps
```

(Trimmed to the call line and the packet totals.) The call is `[CONFIRMED]`, but alice received 0
packets while sending 399. Then read r1's counter:

```bash on:r1
nft list chain ip office forward
```

```text
		iifname "eth1" counter packets 7021 bytes 1395264 drop comment "anything else new from the Internet: dropped"
```

### What happened

The signaling was let in by name; the media wasn't. alice's RTP arrived at r1 as a new flow to a
port no rule allows, and was counted and dropped: thousands of packets for a few calls.

Nothing on the PBX side can fix this now. Symmetric RTP and rewriting only help once the PBX
receives something. alice has to find an address the PBX can send to, and that the firewall allows.

```quiz
question: "After Task 1, why does a call with alice connect but stay silent both ways?"
choices:
  - text: "r1 lets in only SIP to the PBX and UDP 3478 to turn; her RTP is a new flow to the PBX's media port, so r1 drops it, and the PBX has no reachable address to send her audio to"
    correct: true
    why: "The INVITE matches the SIP rule; the RTP matches only the final drop rule, and its counter rises. Symmetric RTP needs a received packet to learn her address."
  - text: "nat1 drops the INVITE"
    why: "The call is [CONFIRMED]: the signaling got through both nat1 and r1."
  - text: "The codecs don't match after the firewall change"
    why: "The firewall reads addresses and ports, not the SDP; both phones still offer PCMU."
```

## Part 2 — STUN: alice learns her outside address

**Why.** If alice knew which outside address nat1 gave her, she could offer it in her SDP. STUN tells
her, and ICE tests whether the PBX can really reach it.

**Task 2.** Turn on ICE at both ends, with STUN on alice's phone.

On alice, edit `/etc/pyite/phone.cfg`: delete the line `--disable-stun`, add three lines, and
restart the phone:

```bash on:alice
sed -i -e '/^--disable-stun$/d' -e '/^--bound-addr /d' -e '/^--stun-srv /d' -e '/^--use-ice$/d' /etc/pyite/phone.cfg
cat >> /etc/pyite/phone.cfg <<'CFG'
--bound-addr 192.168.1.10
--stun-srv 10.0.20.10:3478
--use-ice
CFG
phone restart
```

- `sed -i -e '/…/d'` deletes matching lines in place, so running the block twice adds nothing twice.
- `--bound-addr 192.168.1.10`: use only the home LAN address for SIP and media, so it is alice's only
  host candidate.
- `--stun-srv 10.0.20.10:3478`: the STUN server, `turn`.
- `--use-ice`: gather candidates, put them in the SDP and run connectivity checks.

On the PBX, add `ice_support=yes` to alice's endpoint (the `[1001](phone)` section) and reload:

```bash on:pbx
python3 - <<'PY'
p = "/etc/asterisk/pjsip.conf"
s = open(p).read()
if "ice_support=yes" not in s:
    s = s.replace("[1001](phone)\n", "[1001](phone)\nice_support=yes\n")
    open(p, "w").write(s)
PY
asterisk -rx "module reload res_pjsip.so"
```

With it, Asterisk puts its own candidates in its SDP for alice and answers her checks (Asterisk 20
res_pjsip, `ice_support`).

**Predict.** STUN gives alice nat1's outside address. Will the PBX be able to send to it?

```show
title: "STUN, then the checks"
text: The Binding request and response of this lab's run, then alice's connectivity check and the PBX's.
simplifies: "One of the two components (RTP) is drawn; RTCP does the same on the next port. Retransmissions are left out."
scene:
  type: ladder
  parties: [{alice: "alice · 192.168.1.10"}, {pbx: "pbx · 10.0.10.10"}, {nat1: nat1}, {turn: "turn · STUN"}]
  from: "this lab's run: pjsua 2.14.1 log on alice, coturn 4.6.2, Asterisk 20.9"
simulate:
  - caption: alice's phone sends a Binding request from 192.168.1.10:4029 to the STUN server. nat1 gives the flow a new outside port, 25252.
    send:
      - {from: alice, to: nat1, label: "Binding request", color: "#1c7ed6"}
      - {from: nat1, to: turn, label: "from 203.0.113.2:25252", color: "#1c7ed6", at: 0.5}
  - caption: The server answers with the address it saw, disguised in XOR-MAPPED-ADDRESS. alice's server-reflexive candidate is 203.0.113.2:25252.
    send:
      - {from: turn, to: alice, label: "Binding success", color: "#2b8a3e",
         pdu: {proto: STUN Binding success, XOR-MAPPED-ADDR: "203.0.113.2:25252", SOFTWARE: "Coturn-4.6.2"}, new: [XOR-MAPPED-ADDR]}
    mark: {alice: "srflx 203.0.113.2:25252"}
  - caption: alice offers host 192.168.1.10:4029 and srflx 203.0.113.2:25252; the PBX answers with host 10.0.10.10:10066. alice checks her pair to the PBX. r1 drops it like any new flow from the Internet.
    send:
      - {from: alice, to: pbx, label: "check → 10.0.10.10:10066", color: "#c92a2a", drop: r1 firewall}
  - caption: The PBX checks 203.0.113.2:25252. nat1 opened that port toward the STUN server only, so a packet from the PBX matches no row and is dropped. After 7.9 s every check has failed.
    send:
      - {from: pbx, to: nat1, label: "check → 203.0.113.2:25252", color: "#c92a2a", drop: no row for the PBX}
    mark: {alice: {text: ICE failed, tone: bad}}
```

Make a call with **alice calls bob, then counts the RTP**, then read alice's offer and the PBX's
answer in her phone's log, with **alice's ICE candidates** or:

```bash on:alice
grep -E "^a=candidate:|^c=IN|^m=audio" /var/log/phone.log | tail -n 8
```

```text
m=audio 25252 RTP/AVP 0 96 97 98 3 99 8 9 120 121 122
c=IN IP4 203.0.113.2
a=candidate:Sc0a8010a 1 UDP 1862270975 203.0.113.2 25252 typ srflx raddr 192.168.1.10 rport 4029
a=candidate:Hc0a8010a 1 UDP 1694498815 192.168.1.10 4029 typ host
c=IN IP4 10.0.10.10
m=audio 10066 RTP/AVP 0 120
a=candidate:Ha000a0a 1 UDP 2130706431 10.0.10.10 10066 typ host
```

(Trimmed to component 1, the RTP.) alice's default candidate in `c=` and `m=` is now nat1's address
and port. Her srflx line says where it came from: `raddr 192.168.1.10 rport 4029`, the host
candidate behind it. The PBX offers one host candidate, `10.0.10.10:10066`.

Notice that alice's srflx line has a higher priority than her host line. A priority is
(2^24) x type preference + (2^8) x local preference + (256 - component ID)
([RFC 8445 §5.1.2.1](https://www.rfc-editor.org/rfc/rfc8445.html#section-5.1.2.1)). Decoded, her srflx
priority has type preference 110 and her host priority has 100, while the PBX's host priority has 126.
That is the opposite order from the recommended values in the Concepts table, but the RFC only
recommends them: an agent SHOULD use the formula and the guidelines, and may weigh latency, cost or
topology when it picks type preferences
([RFC 8445 §5.1.2.2](https://www.rfc-editor.org/rfc/rfc8445.html#section-5.1.2.2)). The order does not
change the result here, because every pair fails. The offer in Part 3 uses the recommended values
for host and srflx (126 and 100).

The STUN answer itself is in the log too; pjsua notes what it learned:

```text
00:44:28.787   stuntp0x77bc700570f0  .STUN mapped address found/changed: 203.0.113.2:25252
00:44:28.787                icetp00  .Comp 1: Binding discovery complete, srflx address is 203.0.113.2:25252
```

And the end of the checks:

```text
00:44:36.734   icetp00  .Check 0: [1] 192.168.1.10:4029-->10.0.10.10:10066 (nominated): connectivity check FAILED: STUN transaction has timed out (PJNATH_ESTUNTIMEDOUT)
00:44:36.771   icetp00  ..ICE process complete, status=All ICE checklists failed (PJNATH_EICEFAILED)
```

`phone quality` shows `ICE role: Controlling, state: Negotiation Failed` and `total 0pkt` again.

### What happened

STUN worked: alice learned `203.0.113.2:25252`. But that mapping belongs to the flow from her port
4029 to the STUN server. nat1 maps by destination and filters by source, so the PBX can't use it.
Her own checks toward the PBX meet r1's firewall. Every pair fails, and the call is as silent as in
Part 1.

STUN alone works behind a NAT with endpoint-independent mapping and filtering, which is why RFC 4787
asks for it. Behind nat1, and with r1 closed to media, alice needs an address that isn't on nat1 at
all.

```quiz
question: "alice learned 203.0.113.2:25252 from STUN. Why can't the PBX send her audio there?"
choices:
  - text: "nat1 opened that port for the flow to the STUN server; it drops packets to it from any other address, and the PBX is another address"
    correct: true
    why: "Address and port-dependent filtering (RFC 4787 §5): only the exact peer the phone sent to may answer. nat1's rules drop new flows from outside."
  - text: "The XOR-MAPPED-ADDRESS is encrypted, and the PBX can't read it"
    why: "XOR only disguises it from NATs that rewrite addresses (RFC 8489 §14.2); alice decodes it and writes it in plain text in her SDP."
  - text: "The PBX doesn't support ICE"
    why: "With ice_support=yes the PBX offers a host candidate and sends checks; they are dropped on the way."
```

## Part 3 — TURN: an address on the relay

**Why.** The firewall lets alice reach `turn` on UDP 3478, and `turn` can reach the PBX inside the
office. If `turn` lends alice an address and forwards for her, both directions only cross holes that
are already open.

**Task 3.** Give alice's phone the TURN server and its credentials, then restart it:

```bash on:alice
sed -i -e '/^--use-turn$/d' -e '/^--turn-srv /d' -e '/^--turn-user /d' -e '/^--turn-passwd /d' /etc/pyite/phone.cfg
cat >> /etc/pyite/phone.cfg <<'CFG'
--use-turn
--turn-srv 10.0.20.10:3478
--turn-user alice
--turn-passwd turn-secret
CFG
phone restart
```

- `--use-turn` asks for a relayed candidate as well; `--turn-srv` is the server, `turn`, port 3478.
- `--turn-user` and `--turn-passwd` are alice's long-term credential. On `turn` they are the
  `user=alice:turn-secret` line of `/etc/coturn/turnserver.conf`, next to `lt-cred-mech` and
  `realm=pyite.lab`; `relay-ip`, `min-port` and `max-port` say which addresses it lends.

```show
title: "An allocation, a permission and a channel"
text: The TURN exchange of this lab's run, then the check that succeeds.
simplifies: "One component (RTP) is drawn; RTCP gets its own allocation. nat1 is left out of the ladder: every message from alice crosses it to turn:3478."
scene:
  type: ladder
  parties: [{alice: "alice · via nat1"}, {turn: "turn · 10.0.20.10"}, {pbx: "pbx · 10.0.10.10"}]
  from: "this lab's run: pjsua 2.14.1 log on alice, /var/log/turnserver.log on turn (coturn 4.6.2)"
simulate:
  - caption: alice asks for an allocation. The first Allocate has no credentials, and coturn refuses it with 401 Unauthorized, giving its realm and a nonce.
    send:
      - {from: alice, to: turn, label: Allocate, color: "#1c7ed6"}
      - {from: turn, to: alice, label: "401 Unauthorized", color: "#c92a2a", at: 0.5}
  - caption: The second Allocate carries USERNAME alice and a message integrity code. coturn creates the allocation, lifetime 600 s, and answers with the relayed address.
    send:
      - {from: alice, to: turn, label: "Allocate (USERNAME alice)", color: "#1c7ed6"}
      - {from: turn, to: alice, label: "Allocate success", color: "#2b8a3e", at: 0.5,
         pdu: {proto: TURN Allocate success, XOR-RELAYED-ADDR: "10.0.20.10:49163", lifetime: 600 s}, new: [XOR-RELAYED-ADDR]}
    mark: {alice: "relay 10.0.20.10:49163"}
  - caption: alice's INVITE offers host, srflx and relay. With the PBX's answer she installs a permission for its address, 10.0.10.10 (300 s), and binds a channel to it.
    send:
      - {from: alice, to: turn, label: "CreatePermission 10.0.10.10", color: "#1c7ed6"}
      - {from: alice, to: turn, label: ChannelBind, color: "#1c7ed6"}
  - caption: alice checks from her relayed candidate. coturn sends the check from 10.0.20.10:49163 to 10.0.10.10:10082, inside the office, and relays the answer back. The pair is valid; ICE succeeds.
    send:
      - {from: alice, to: turn, label: check (relayed), color: "#2b8a3e"}
      - {from: turn, to: pbx, label: "from 10.0.20.10:49163", color: "#2b8a3e", at: 0.4}
      - {from: pbx, to: turn, label: Binding success, color: "#2b8a3e", at: 0.7}
    mark: {pbx: {text: valid pair, tone: ok}}
```

Run **alice calls bob, then counts the RTP**:

```text
  [CONFIRMED] To: sip:1002@10.0.10.10;tag=mMyHJA5UFrqjuKp9Cd.xhErTmoKTYDAI
    #0 audio PCMU @8kHz, sendrecv, peer=10.0.10.10:10082
 ICE role: Controlling, state: Negotiation Success, comp_cnt: 2
    [0]: L:10.0.20.10:49163 (r) --> R:10.0.10.10:10082 (h)
    [1]: L:10.0.20.10:49165 (r) --> R:10.0.10.10:10083 (h)
 RX pt=0, last update:00h:00m:00.917s ago
    total 498pkt 79.6KB (99.6KB +IP hdr) @avg=63.9Kbps/79.9Kbps
 TX pt=0, ptime=20, last update:00h:00m:04.959s ago
    total 499pkt 79.8KB (99.8KB +IP hdr) @avg=64.0Kbps/80.1Kbps
```

(Trimmed.) `Negotiation Success`, and one pair per component: local `10.0.20.10:49163 (r)`, relayed,
to remote `10.0.10.10:10082 (h)`, the PBX's host candidate. alice received 498 packets. Her offer
in the log now reads:

```text
m=audio 49163 RTP/AVP 0 96 97 98 3 99 8 9 120 121 122
c=IN IP4 10.0.20.10
a=candidate:Sc0a8010a 1 UDP 1694498815 203.0.113.2 19531 typ srflx raddr 192.168.1.10 rport 4036
a=candidate:Hc0a8010a 1 UDP 2130706431 192.168.1.10 4036 typ host
a=candidate:Ra00140a 1 UDP 16777215 10.0.20.10 49163 typ relay raddr 203.0.113.2 rport 36762
```

- The default candidate in `c=` and `m=` is the relay, `10.0.20.10:49163`.
- `typ relay raddr 203.0.113.2 rport 36762`: the related address of a relayed candidate is the
  mapped address from the Allocate response (RFC 8445 §4). That is nat1's port for the flow to the
  TURN server, 36762, not the STUN flow's 19531: another destination, another mapping.
- The priority `16777215` is `0x00FFFFFF`: type preference 0 in the top byte, the lowest of all, as
  RFC 8445 recommends for relayed candidates (§5.1.2.1, §5.1.2.2).

On `turn`, run **turn: the server's log**:

```text
966: (68): INFO: session 001000000000000011: realm <pyite.lab> user <>: incoming packet message processed, error 401: Unauthorized
966: (68): INFO: IPv4. Local relay addr: 10.0.20.10:49163
966: (68): INFO: session 001000000000000011: new, realm=<pyite.lab>, username=<alice>, lifetime=600
966: (68): INFO: session 001000000000000011: peer 10.0.10.10 lifetime updated: 300
966: (68): INFO: session 001000000000000011: realm <pyite.lab> user <alice>: incoming packet CREATE_PERMISSION processed, success
966: (68): INFO: session 001000000000000011: realm <pyite.lab> user <alice>: incoming packet CHANNEL_BIND processed, success
```

(Trimmed to one of the two sessions.) The 401, the allocation of `10.0.20.10:49163` for 600 s, the
permission for the PBX's address for 300 s, and the channel.

### What happened

alice's phone now offers three kinds of candidate. ICE checked the pairs, and only those from the
relay to the PBX were answered: they cross r1 only as alice's packets to `turn:3478`, which the
firewall allows, and as `turn`'s packets to the PBX, which stay inside the office. ICE chose that
pair, and the call has sound.

The relay only forwards from addresses alice gave a permission. A stranger who learns
`10.0.20.10:49163` can't send her anything through it (RFC 8656 §9).

```quiz
question: "Why is alice's relayed candidate the last one ICE would choose, and the one it chose here?"
choices:
  - text: "Relayed candidates get type preference 0, the lowest; ICE uses the best valid pair, and here only the relayed pairs passed their checks"
    correct: true
    why: "RFC 8445 §5.1.2.2 recommends 0 for relayed candidates; the host and srflx pairs failed in Part 2 and fail again, so the relayed pair is the only valid one."
  - text: "TURN candidates always have the highest priority"
    why: "Their priority is 16777215 (0x00FFFFFF), far below host and srflx: relaying costs the server's owner bandwidth (RFC 8656 §1)."
  - text: "pjsua turns ICE off when TURN is configured"
    why: "phone quality shows ICE role Controlling and Negotiation Success: ICE ran and nominated the relayed pair."
```

## Part 4 — Proving where the audio flows

**Why.** "It works" isn't proof that the audio goes the way you think. Read it on the wire at both
ends: alice should talk only to `turn:3478`, and the PBX should hear her from the relay address.

On the PBX, run **The PBX's RTP during a call**: the PBX rings alice and captures its RTP port range.

```text
00:50:21.367307 IP 10.0.20.10.49174 > 10.0.10.10.10006: UDP, length 172
00:50:21.388108 IP 10.0.20.10.49174 > 10.0.10.10.10006: UDP, length 172
00:50:21.414139 IP 10.0.20.10.49174 > 10.0.10.10.10006: UDP, length 172
```

alice's audio reaches the PBX from `10.0.20.10`, the relay, never from nat1's `203.0.113.2`.
`length 172` is an RTP packet: a 12-byte RTP header and 160 bytes of G.711, 20 ms of sound. (This
call got another allocation, port 49174: each call gets its own.)

On alice, during a call, her end of the same stream:

```bash on:alice
tcpdump -lni eth1 -c 4 -X udp port 3478
```

```text
00:51:39.434037 IP 10.0.20.10.3478 > 192.168.1.10.4004: UDP, length 176
	0x0010:  c0a8 010a 0d96 0fa4 00b8 da4f 4000 00ac  ...........O@...
	0x0020:  8000 3dbc 0000 7580 45e6 573a 96a6 3e1c  ..=...u.E.W:..>.
00:51:39.447559 IP 192.168.1.10.4004 > 10.0.20.10.3478: UDP, length 176
```

(Trimmed to the first packet's UDP header and the start of its payload.) Her audio goes to
`turn:3478` and comes back from it, both directions on one flow. Each UDP payload is 176 bytes: the
same 172-byte RTP packet behind a 4-byte **ChannelData** header, `4000 00ac`. `0x4000` is the
channel number from her ChannelBind, `0x00ac` (172) the length of the data. Then `8000` starts the
RTP header: version 2, payload type 0 (PCMU).

```show
title: "The media path through the relay"
text: Simulated, with the addresses of this lab's run. alice's RTP goes to the relay in a channel; the relay sends it on to the PBX from its own address.
simplifies: "One packet each way; a call sends 50 a second each way. The ChannelData header is 4 bytes, so the 172-byte RTP packet travels as 176 bytes."
simulate:
  - caption: alice sends RTP inside ChannelData to turn:3478. nat1 translates it to 203.0.113.2, and r1 lets it through to the edge server's open port.
    send:
      - path: [alice, nat1, r1, turn]
        label: ChannelData 0x4000
        color: "#2b8a3e"
        pdu: {proto: TURN ChannelData, Channel: "0x4000", Length: "172 (RTP)", Destination: "10.0.20.10:3478"}
  - caption: turn strips the 4-byte header and sends the RTP from its relayed address to the PBX, inside the office.
    send:
      - {path: [turn, r1, pbx], label: RTP, color: "#2b8a3e", pdu: {proto: RTP over UDP, Source: "10.0.20.10:49174", Destination: "10.0.10.10:10006", Length: "172"}}
  - caption: The PBX answers to where the RTP came from, the relay. turn has a permission for 10.0.10.10, so it wraps the RTP in ChannelData and sends it down alice's flow, which nat1 and r1 see as a reply.
    send:
      - {path: [pbx, r1, turn], label: RTP, color: "#1c7ed6"}
      - {path: [turn, r1, nat1, alice], label: ChannelData, color: "#1c7ed6", at: 0.5}
```

### What happened

Every one of alice's media packets went to one place, `turn:3478`, on a flow nat1 already had a row
for and r1 already allowed. The relay turned them into ordinary RTP from `10.0.20.10:49174`, and
the PBX's answers took the same path back. nat1 never had to accept anything new from outside, and
the firewall stayed closed to media.

The price: every packet crosses r1 twice and passes through `turn`. coturn's usage line counted it,
607 packets received and 607 sent for one 10-second call on one session. That is why ICE puts relayed
candidates last.

```quiz
question: "What is the 4-byte 4000 00ac in front of each RTP packet between alice and turn?"
choices:
  - text: "A TURN ChannelData header: channel number 0x4000 and a data length of 172 bytes"
    correct: true
    why: "ChannelData replaces the 20-byte STUN header with 4 bytes once a channel is bound (RFC 8656 §3.5); 172 is the RTP packet behind it."
  - text: "A STUN Binding request"
    why: "A STUN message starts with its type and length, then the magic cookie 0x2112A442; ChannelData carries no cookie."
  - text: "nat1's translation header"
    why: "NAT rewrites the IP and UDP headers; it adds nothing to the payload."
```

## Security lens

- A TURN server is an open relay to anywhere its users can reach. Give each user a credential (here
  `lt-cred-mech`), and limit who it may relay to with coturn's `denied-peer-ip`/`allowed-peer-ip`.
- The relay sits inside the firewall: one stolen TURN password lets its holder reach every office
  address the server can. Watch `/var/log/turnserver.log` for `ALLOCATE processed, success` from
  unknown users or addresses.
- Static credentials in a phone's config file are easy to copy. Many services hand out short-lived
  TURN credentials instead.
- The relay sees every media packet. Encrypt the media (the `voip-secure` series) so it only
  forwards what it can't read.

## Summary

- NATs differ in two ways: which outside port they give a flow (mapping), and what they let in on that port (filtering). The router in this lab is strict in both.
- A firewall that lets in only SIP to the PBX, and STUN and TURN to the edge server, silences the call: fixes on the PBX help only once the PBX receives something.
- STUN tells a phone its outside address. Behind this router that address belongs only to the flow to the STUN server, so every connectivity check failed.
- TURN lends the phone an address on a relay. With it, ICE found a working pair of addresses and the call had sound.
- ICE gathers candidates, checks pairs of them, and uses the best pair that is answered. Relayed candidates rank last because relaying costs bandwidth.
- You proved the path on the wire: alice's audio went only to the relay, and the PBX heard her from the relay's address.
- A TURN server can reach what its users should not, so it needs credentials and limits on where it may relay.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Mapping | How a NAT picks the outside port for a flow | What kind of NAT nat1 is |
| Filtering | Which incoming packets a NAT lets through on that port | What kind of NAT nat1 is |
| Symmetric NAT | The older name for a NAT that uses a new outside port for each destination | What kind of NAT nat1 is |
| STUN | A request and answer that tells a phone its outside address and port | STUN: what address do you see? |
| XOR-MAPPED-ADDRESS | The attribute that carries the outside address, disguised so that NATs don't rewrite it | STUN: what address do you see? |
| TURN allocation | An address and port on a relay, lent to a phone for a limited time | TURN: renting an address on a relay |
| Permission | The rule that names a peer address the relay accepts data from | TURN: renting an address on a relay |
| ChannelData | A TURN message that carries media behind a 4-byte header | TURN: renting an address on a relay; Part 4 |
| Candidate | One address at which a phone might be reached | ICE: try every path, keep one that works |
| Server-reflexive candidate | The NAT's outside address, learned with STUN | ICE: try every path, keep one that works |
| Connectivity check | A STUN request sent on a pair of candidates to see whether it works | ICE: try every path, keep one that works |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check voip-nat-ice-turn
```

## Further consideration

1. alice's NAT had endpoint-independent mapping and filtering. Which candidate pair would ICE have
   picked, and would the firewall on r1 still matter?
2. 500 home workers each make two calls at once through `turn`. How much of r1's bandwidth does the
   relay take, compared with opening the PBX's RTP ports to the Internet?

## Reference

- [RFC 4787 §4.1, §5, REQ-1](https://www.rfc-editor.org/rfc/rfc4787.html): NAT mapping and filtering behavior (Concepts)
- F. Audet and C. Jennings, ["Network Address Translation (NAT) Behavioral Requirements for Unicast UDP", RFC 4787](https://www.rfc-editor.org/rfc/rfc4787.html), January 2007: §2 why it was written, §4.1 the justification for REQ-1, §5 REQ-8 and the filtering trade-off (Concepts, Introduction)
- [RFC 3489 §5](https://www.rfc-editor.org/rfc/rfc3489.html#section-5): the older "symmetric NAT" term (Concepts); J. Rosenberg, J. Weinberger, C. Huitema and R. Mahy, March 2003 (Introduction)
- J. Rosenberg, R. Mahy, P. Matthews and D. Wing, ["Session Traversal Utilities for NAT (STUN)", RFC 5389](https://www.rfc-editor.org/rfc/rfc5389.html), October 2008: §2 evolution from RFC 3489, why classic STUN was not a deployable solution (Concepts, Introduction)
- [RFC 8489 §2, §5, §8.1, §14.2](https://www.rfc-editor.org/rfc/rfc8489.html): STUN Binding, port 3478, the magic cookie, XOR-MAPPED-ADDRESS (Concepts, Part 2); February 2020, obsoletes RFC 5389 (Introduction)
- [RFC 8656 §1, §2, §3.4, §3.5, §5, §6, §9](https://www.rfc-editor.org/rfc/rfc8656.html): TURN allocations, credentials, lifetimes, permissions, ChannelData (Concepts, Parts 3–4)
- [RFC 8445 §4, §5.1.2](https://www.rfc-editor.org/rfc/rfc8445.html): ICE candidates, related address, priorities and type preferences, checks (Concepts, Parts 2–3)
- [RFC 8839 §4.2.1.2, §5.1](https://www.rfc-editor.org/rfc/rfc8839.html): the `a=candidate` attribute and the default candidate (Concepts, Part 2)
- [Asterisk 20: res_pjsip configuration](https://docs.asterisk.org/Asterisk_20_Documentation/API_Documentation/Module_Configuration/res_pjsip/): `ice_support` (Part 2)
- [Asterisk 20.9.3 rtp.conf.sample](https://github.com/asterisk/asterisk/blob/20.9.3/configs/samples/rtp.conf.sample): `icesupport`, `ice_deny`, `ice_permit` (Scenario)
- [pjsua 2.14.1 options (pjsua_app_config.c)](https://github.com/pjsip/pjproject/blob/2.14.1/pjsip-apps/src/pjsua/pjsua_app_config.c): `--bound-addr`, `--stun-srv`, `--use-ice`, `--use-turn`, `--turn-srv`, `--turn-user`, `--turn-passwd` (Parts 2–3)
- [coturn 4.6.2 turnserver.conf example](https://github.com/coturn/coturn/blob/4.6.2/examples/etc/turnserver.conf): `listening-ip`, `relay-ip`, `min-port`, `max-port`, `lt-cred-mech`, `user`, `realm`, `denied-peer-ip` (Part 3, Security lens)
- [RFC 3550 §5.1](https://www.rfc-editor.org/rfc/rfc3550.html#section-5.1): the 12-byte RTP header, version 2 (Part 4)
