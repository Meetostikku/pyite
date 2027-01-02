# One-way audio: the SDP behind NAT, and symmetric RTP

## Introduction

**Where we are.** This series, *A phone behind NAT*, follows alice, whose phone sits behind her
home router's Network Address Translation (NAT). In `voip-nat-signalling` the Private Branch
Exchange (PBX) learned to answer her through the router and to call her. Now her calls connect, but
the voice goes one way only.

**The problem.** The Session Initiation Protocol (SIP) sets the call up, but the voice travels
separately, in Real-time Transport Protocol (RTP) packets, to an address each phone writes in its
call description. alice's phone writes its private home address, which means nothing outside her
house. This is the oldest complaint about a phone behind NAT: one-way audio.

**Where it came from: symmetric RTP.** D. Wing's RFC 4961 (Request for Comments 4961, July 2007) points out that many
firewalls, NATs and RTP implementations already expected the same port both ways, and broke without
it, yet the term had never been defined. So it defined symmetric RTP and symmetric RTP Control
Protocol (RTCP) and made them a best current practice
([RFC 4961 §1](https://www.rfc-editor.org/rfc/rfc4961.html#section-1)).

**Latching.** Session Border Controllers (SBCs) began to latch before the standard tools for NAT
existed; `voip-reading-nat-traversal` tells that history from RFC 7362.

**Where this lab fits.** It is the second of four labs in the nat series of the Internet Protocol
(IP) telephony module, after `voip-nat-signalling` and before `voip-nat-keepalive` and
`voip-nat-ice-turn`.

## Before you start

This lab assumes you can read a router's translation table, and know that a phone names an address for
its voice when a call is set up. These lessons cover that:

- `voip-nat-signalling`: the previous lab. The Private Branch Exchange (PBX) now answers and calls
  alice through nat1.
- `voip-sip-registration-and-first-call`: the Session Description Protocol (SDP) offer and answer,
  and the Real-time Transport Protocol (RTP) packets they set up.
- `voip-reading-nat-traversal`: one-way audio and symmetric RTP, explained in more depth.

## Scenario

Calls between alice and bob now connect in both directions, and bob hears alice. alice hears
nothing. This is the oldest complaint about a phone behind Network Address Translation (NAT):
one-way audio.

In this lab you find the address that sends alice's audio nowhere. You make the PBX send it where
her audio really comes from. Then you see why the PBX stays in the middle of the call.

| Node | Interface | Address | Role |
|---|---|---|---|
| `alice` | eth1 | `192.168.1.10/24` | phone 1001, behind nat1, RTP from port 4000 up |
| `nat1` | eth1 / eth2 | `192.168.1.1/24` / `203.0.113.2/24` | home router, masquerade with random ports |
| `r1` | eth1 / eth2 / eth3 / eth4 | `203.0.113.1/24` / `10.0.10.1/24` / `10.0.2.1/24` / `10.0.20.1/24` | the Internet and the head office |
| `pbx` | eth1 | `10.0.10.10/24` | Asterisk, RTP ports 10000–10099 |
| `bob` | eth1 | `10.0.2.12/24` | phone 1002, RTP from port 4000 up |
| `turn` | eth1 | `10.0.20.10/24` | a relay for calls (coturn), used from the ice-turn step on |

**What's real here, and what stands in.** The PBX (Asterisk), the phones (pjsua) and nat1's
translation are real software, and the RTP packets you count and capture are real. Three things
stand in for the real world:

- **The phones have no microphone or speaker.** Each pjsua plays a tone file as its "voice" and
  answers calls by itself. "alice hears bob" here means her phone *receives* bob's RTP packets; you
  count them instead of listening. The lab's `phone` helper drives pjsua: `phone quality 6 1002`
  calls 1002, waits 6 seconds, prints the call's packet counts and hangs up.
- **r1 is "the Internet".** It routes the head office's `10.0.x.x` addresses directly. Those are
  private addresses too (Request for Comments, RFC, 1918); a real office would hide them behind its own edge. Here they are
  reachable from alice's side, so the only NAT in the way is alice's.
- **nat1 is a Linux container** set up to behave like a typical home router.

The `show` cards marked "Simulated" are animations, not real packets.

## Concepts for this lab

The reading `voip-reading-nat-traversal` covers one-way audio and its fixes in full. This lab uses
two ideas: the SDP carries an address too, and a server can answer media where it comes from.

### The SDP is an address too

**The plain idea.** A call has two parts. The Session Initiation Protocol (SIP) sets it up, like
two people agreeing on the phone where to meet. The voice itself then travels separately, to the
place each side named.

The voice travels as RTP: one small User Datagram Protocol (UDP) packet every 20 ms in each
direction. Each side names where it wants to receive them in its SDP, a short text block inside the
SIP message (RFC 8866). alice's looks like this:

```text
c=IN IP4 192.168.1.10
m=audio 4002 RTP/AVP 0 96 97 98 3 99 8 9 120 121 122
```

- `c=` is the connection address: "send my audio to `192.168.1.10`" (RFC 8866 §5.7). `IN IP4`
  means an Internet, IPv4 address.
- `m=audio` gives the port, `4002`, and the profile, `RTP/AVP`. The numbers after it are the
  payload types alice offers, one per codec (RFC 8866 §5.14). Type `0` is G.711 µ-law (RFC 3551), the one codec this lab's PBX allows.

alice's phone writes the only address it knows, her private one, exactly as it did in its Contact.
Nothing in the last lab changed that. `rewrite_contact` fixes SIP headers, not the SDP body.

### Two directions, two stories

A call's audio flows both ways, and the two directions meet NAT differently:

- **alice to the PBX.** alice sends RTP to the PBX's `10.0.10.10`, which r1 can route. nat1 writes
  a new row for that flow and rewrites the source to `203.0.113.2` and a random port. The PBX
  receives it, so bob hears alice.
- **The PBX to alice.** The PBX sends RTP to what her SDP says, `192.168.1.10:4002`. r1 has no
  route to a private network. Even if it had, nat1 would let in only packets that match a row.

### Symmetric RTP

**The plain idea.** If someone writes to you from an address you can't read, you can still reply to
the postmark. The PBX does the same with audio: it replies to where alice's packets come from.

This only works if the phone sends and receives its RTP on the same port. That habit is called
**symmetric RTP** (RFC 4961). Then the far end can ignore the SDP and send its RTP back to wherever
the phone's RTP comes from. That source is nat1's outside address and port, exactly the reply half
of nat1's row for alice's audio.

RFC 7362 calls this **latching**: the media server latches onto the first source it sees. Asterisk
turns it on per endpoint (its settings for one phone) with `rtp_symmetric=yes`; the default is no
(Asterisk `res_pjsip` configuration). pjsua sends and receives on one port, so alice qualifies.

**Why symmetric RTP had to be written down.** A Transmission Control Protocol (TCP) connection
always answers on the port it sent from. UDP makes no such promise, and RTP never said which port
a sender should use. Many devices already expected the same port both ways, so RFC 4961 defined the
term and made it a best current practice
([RFC 4961 §1](https://www.rfc-editor.org/rfc/rfc4961.html#section-1)).

**What latching risks.** The price is trust in the first packet: a media server can latch onto an
attacker. The common defense, restricted latching, accepts media only from the public address the
phone signals from. It doesn't help when the attacker sits behind the same NAT as the phone
([RFC 7362 §5](https://www.rfc-editor.org/rfc/rfc7362.html#section-5)).

<details class="deeper"><summary>Going deeper: why the phone doesn't just write nat1's address in its SDP</summary>

It could, if it knew it. pjsua has `allow_sdp_nat_rewrite` (default off), which puts the address
learned from the `received` parameter in the SDP; Session Traversal Utilities for NAT (STUN) asks a
server on the Internet "which address and port do you see?" for each media port.

Both depend on the NAT keeping the same outside port for the same inside port towards every destination. nat1 picks a
random port per new flow, so the port STUN saw would not be the port the PBX sees. Latching at the
far end works whatever port the NAT picks.
</details>

## Part 1 — Where alice's audio goes

**Why start here.** "One-way audio" says *that* something is lost, not *where*. Find which
direction fails and the address it was sent to, and the fix follows. Step through the first packets
of a call. On the card's table, `state` says whether nat1 has seen any reply on that row yet.

```show
title: The call's RTP, before the fix
text: Simulated. The SDP names alice's private address; her own RTP still gets out.
simplifies: One packet stands for each stream of 50 a second; the PBX's SDP answer and bob's side of the call setup are left out.
tables:
  "nat1: NAT table":
    columns: [inside, outside, peer, state]
    rows:
      - ["192.168.1.10:5060", "203.0.113.2:29985", "pbx:5060", replied]
simulate:
  - caption: alice's INVITE carries her SDP, c=IN IP4 192.168.1.10, m=audio 4002. The PBX answers with its own, 10.0.10.10 port 10036.
    send:
      - path: [alice, nat1, r1, pbx]
        label: INVITE + SDP
        color: "#1c7ed6"
        pdu: {proto: SDP offer, c=: "IN IP4 192.168.1.10", m=audio: "4002 RTP/AVP 0 …"}
  - caption: alice sends RTP from 192.168.1.10:4002. nat1 writes a new row with a random outside port, and the PBX receives it. bob hears alice.
    send:
      - path: [alice, nat1, r1, pbx]
        label: RTP
        color: "#e8590c"
        pdu: {proto: RTP, Source IP: 203.0.113.2, Source port: "49740", Destination port: "10036"}
      - {path: [pbx, r1, bob], label: RTP, color: "#e8590c", at: 1.6}
    tables: {"nat1: NAT table": {set: [["192.168.1.10:4002", "203.0.113.2:49740", "pbx:10036", unreplied]]}}
  - caption: The PBX sends bob's voice to what alice's SDP said, 192.168.1.10:4002. r1 has no route to it, so alice hears nothing, and nat1's row for her audio never sees a reply. One direction works, the other is lost at r1.
    send:
      - path: [pbx, r1]
        label: "RTP → 192.168.1.10"
        color: "#c92a2a"
        drop: no route
```

**Predict.** After a 6-second call from alice to bob, how many RTP packets will alice's phone have
received, and about how many sent?

**Task 1.** Run **alice calls bob, then counts the RTP** in **Tests** (or `phone quality 6 1002` on
alice). Read the totals for received (RX) and transmitted (TX) packets:

```text
 RX pt=0, last update:00h:00m:02.341s ago
    total 0pkt 0B (0B +IP hdr) @avg=0bps/0bps
 TX pt=0, ptime=20, last update:never
    total 350pkt 56.0KB (70.0KB +IP hdr) @avg=64.0Kbps/80.0Kbps
```

Read it block by block:

- `RX` is what alice's phone received, `TX` what it sent. `pt=0` is payload type 0, G.711 µ-law.
  `ptime=20` means 20 ms of sound per packet. The `last update` times are pjsua's own bookkeeping;
  the totals are what matter here.
- `total 350pkt 56.0KB` is the count of packets and bytes of voice. `(70.0KB +IP hdr)` counts the
  same packets with their headers.
- `@avg=64.0Kbps/80.0Kbps` is the average rate, voice alone and with headers. 64 kbit/s is 160 bytes
  of voice, 50 times a second.

So alice sent 350 packets and received none.

Then find where the PBX sends alice's audio. In **Capture**, choose the link `nat1–r1` and the
**SIP** preset, call bob, and open alice's INVITE: read the `c=` line of its SDP. Or on alice:

```bash on:alice
grep -E '^(c=|m=audio)' /var/log/phone.log | tail -4
```

`grep -E '^(c=|m=audio)'` keeps the SDP's connection and media lines from alice's log, and
`tail -4` the last four: those of the latest call.

```text
m=audio 4002 RTP/AVP 0 96 97 98 3 99 8 9 120 121 122
c=IN IP4 192.168.1.10
c=IN IP4 10.0.10.10
m=audio 10036 RTP/AVP 0 120
```

The first two lines are alice's offer: "send to `192.168.1.10`, port `4002`". The last two are the
PBX's answer: "send to `10.0.10.10`, port `10036`". Each side sends its audio to the address in the
*other* side's SDP. So the address the PBX sends alice's RTP to is the `c=` in alice's own SDP.
Write it:

```bash on:alice
echo 192.168.1.10 > /root/answers/rtp-to
```

Confirm it on the PBX during a call (**alice calls bob for 5 seconds**):

```bash on:pbx
timeout 6 tcpdump -l -nn -c 6 -i eth1 'udp and not port 5060'
```

- `timeout 6` stops after 6 seconds; `-c 6` stops after 6 packets, whichever comes first.
- `-l` prints each line at once; `-nn` shows numbers, not names; `-i eth1` is the PBX's interface.
- `'udp and not port 5060'` keeps UDP that isn't SIP: the call's media.

Two of the lines:

```text
03:35:00.637831 IP 203.0.113.2.22445 > 10.0.10.10.10037: UDP, length 60
03:35:00.638191 IP 10.0.10.10.10036 > 192.168.1.10.4002: UDP, length 172
```

The second line is the PBX sending bob's voice: from its port `10036` to `192.168.1.10.4002`, the
address in alice's SDP.

### What happened

The PBX did what the SDP asked: `10.0.10.10.10036 > 192.168.1.10.4002`. Each packet is 172 bytes: a
12-byte RTP header and 160 bytes of G.711, which is 20 ms of sound at 8000 samples a second.

That address can't be reached from the head office, so every packet died at r1. That is why alice's
RX total stayed at 0.

Her own 350 packets, about 50 a second for the call and the 2 s around it, left through nat1 with a
translated source. The first capture line, from `203.0.113.2.22445`, shows that too. It is her RTP
Control Protocol (RTCP) report, sent on the port just above her audio port; nat1 translated it the
same way.

nat1's table confirms the picture. Its rows for her media say `[UNREPLIED]`: nothing ever came back.

```bash on:nat1
conntrack -L -p udp
```

```vendors
ios-xe:
  cmd: show ip nat translations
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-addressing/b-ip-addressing/m_iadnat-addr-consv-xe.html
junos:
  cmd: show security nat source summary
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/nat/nat.pdf
```

`conntrack -L -p udp` lists nat1's UDP rows. The row for alice's audio:

```text
udp      17 26 src=192.168.1.10 dst=10.0.10.10 sport=4002 dport=10036 [UNREPLIED] src=10.0.10.10 dst=203.0.113.2 sport=10036 dport=49740 mark=0 use=1
```

- `26` is the seconds left before the row is deleted.
- The first half is alice's audio as she sent it: `192.168.1.10:4002` to the PBX's `10036`.
- `[UNREPLIED]`: no packet has come back on this flow.
- The second half is what a reply would have to look like: from the PBX's `10036` to
  `203.0.113.2:49740`. Remember that address and port for Part 2. (`mark` and `use` are not used
  here.)

```quiz
question: "Why does bob hear alice although alice's SDP names a private address?"
choices:
  - text: "bob's audio direction doesn't use alice's SDP: alice sends to the PBX's routable address, and nat1 translates her source on the way out"
    correct: true
    why: "Her SDP only tells the others where to send to her. Her own packets go to 10.0.10.10, which r1 can route, with nat1's address as their source."
  - text: "The PBX rewrites alice's SDP because of rewrite_contact"
    why: "rewrite_contact changes the Contact header only; the PBX still sent RTP to 192.168.1.10, as the capture shows."
  - text: "nat1 forwards RTP from the PBX because of the SIP row"
    why: "A row matches one flow, five values exactly. The SIP row is for port 5060; the RTP went to 192.168.1.10, not to nat1 at all."
```

## Part 2 — Send it back where it comes from

**Why this fix.** The PBX already receives alice's audio, from nat1's address and the port nat1
picked. If it answers to that source instead of the SDP, its packets match the reply half of the
row you just read.

**Predict.** With symmetric RTP on, which address and port will the PBX send alice's audio to, and
which row of nat1's table will it match?

**Task 2.** Turn on symmetric RTP for every phone, in the `[phone]` template on the PBX (the section
both phones take their settings from):

```bash on:pbx
sed -i 's/^rtp_symmetric=no$/rtp_symmetric=yes/' /etc/asterisk/pjsip.conf
asterisk -rx "module reload res_pjsip.so"
asterisk -rx "pjsip show endpoint 1001" | grep -E "^ rtp_symmetric "
```

- `sed -i 's/^rtp_symmetric=no$/rtp_symmetric=yes/'` replaces the line `rtp_symmetric=no` with
  `rtp_symmetric=yes`, in place.
- `asterisk -rx "module reload res_pjsip.so"` makes the running Asterisk read `pjsip.conf` again.
- The last line prints alice's `rtp_symmetric` setting; it should end `: true`.

```show
title: Latching onto alice's RTP
text: Simulated. The PBX waits for alice's first packet and answers its source.
simplifies: One packet stands for each stream; bob's side of the call is left out.
tables:
  "nat1: NAT table":
    columns: [inside, outside, peer, state]
    rows: []
simulate:
  - caption: alice's first RTP packet leaves from 192.168.1.10:4006. nat1 gives it 203.0.113.2:5991, a new random port, and writes a row.
    send:
      - path: [alice, nat1, r1, pbx]
        label: RTP
        color: "#e8590c"
        pdu: {proto: RTP, Source IP: 203.0.113.2, Source port: "5991", Destination port: "10000"}
    tables: {"nat1: NAT table": {set: [["192.168.1.10:4006", "203.0.113.2:5991", "pbx:10000", unreplied]]}}
  - caption: The PBX latches onto that source and sends bob's voice to 203.0.113.2:5991, not to the SDP's address.
    send:
      - path: [pbx, r1, nat1]
        label: RTP
        color: "#c2255c"
        pdu: {proto: RTP, Destination IP: 203.0.113.2, Destination port: "5991"}
    tables: {"nat1: NAT table": {set: [["192.168.1.10:4006", "203.0.113.2:5991", "pbx:10000", replied]]}}
  - caption: To nat1 it is the reply to alice's flow, so the row sends it on to 192.168.1.10:4006. alice hears bob, and the call has audio both ways.
    send:
      - {path: [nat1, alice], label: RTP, color: "#c2255c"}
```

```show
title: Where the PBX sends alice's audio, before and after the fix
text: Two calls side by side. Each arrow goes from the address the PBX sent to, back to where it learned it.
simplifies: "The second call's SDP isn't printed; it still named 192.168.1.10. The first call's RTP source is the reply half of nat1's conntrack row; the second's is from tcpdump on the PBX."
scene:
  type: table
  refs: {"pbx sends alice's audio to": {from SDP: "alice's SDP says", from source: "RTP arrives from"}}
  from: "this lab's run: alice's phone.log, conntrack -L -p udp on nat1, tcpdump and pjsua counts"
tables:
  "alice's SDP says":
    columns: [line, value]
    rows: [["c=", "IN IP4 192.168.1.10"], ["m=audio", "4002 RTP/AVP 0 …"]]
  "RTP arrives from":
    columns: [call, source]
    rows: []
  "pbx sends alice's audio to":
    columns: [call, destination, from SDP, from source, alice hears]
    rows: []
simulate:
  - caption: "alice's offer (SDP) says: send my audio to 192.168.1.10, port 4002. That is her private address, the only one her phone knows."
    mark: {"alice's SDP says": {"c=": warn, "m=audio": info}}
  - caption: "In the first call her own audio reaches the PBX fine, translated by nat1 to 203.0.113.2, port 49740. bob hears alice."
    tables: {"RTP arrives from": {set: [["before the fix", "203.0.113.2:49740"]]}}
  - caption: "But the PBX sends bob's voice where the SDP said, 192.168.1.10:4002. r1 has no route to a private address, so every packet dies there: alice's receive count stays at 0."
    tables: {"pbx sends alice's audio to": {set: [["before the fix", "192.168.1.10:4002", "c=", "", "nothing (RX 0)"]]}}
    mark: {"pbx sends alice's audio to": {"before the fix": bad}}
  - caption: "With rtp_symmetric=yes the PBX waits for alice's first packet instead. In the second call it arrives from 203.0.113.2, port 5991."
    tables: {"RTP arrives from": {set: [["after the fix", "203.0.113.2:5991"]]}}
  - caption: "The PBX answers that source, 203.0.113.2:5991, not the SDP's address (symmetric RTP, latching). nat1 sees a reply and passes it in. alice receives 296 packets: audio both ways."
    tables: {"pbx sends alice's audio to": {set: [["after the fix", "203.0.113.2:5991", "", "after the fix", "bob (RX 296 pkt)"]]}}
    mark: {"pbx sends alice's audio to": {"after the fix": ok}}
```

Run **alice calls bob, then counts the RTP** again:

```text
 RX pt=0, last update:00h:00m:01.313s ago
    total 296pkt 47.3KB (59.2KB +IP hdr) @avg=63.1Kbps/78.9Kbps
 TX pt=0, ptime=20, last update:00h:00m:00.913s ago
    total 300pkt 48.0KB (60.0KB +IP hdr) @avg=64.0Kbps/80.0Kbps
```

RX is no longer 0: alice received 296 packets and sent 300.

And on the PBX during a call (the same `tcpdump` as in Task 1):

```text
03:35:44.665457 IP 203.0.113.2.5991 > 10.0.10.10.10000: UDP, length 172
03:35:44.684793 IP 203.0.113.2.5991 > 10.0.10.10.10000: UDP, length 172
03:35:44.758091 IP 10.0.10.10.10000 > 203.0.113.2.5991: UDP, length 172
```

The first two lines are alice's audio arriving from `203.0.113.2.5991`. The third is the PBX
answering: to `203.0.113.2.5991`, not to `192.168.1.10`.

### What happened

The SDP still said `192.168.1.10`. But with `rtp_symmetric=yes` the PBX sent to the source of the
RTP it received, `203.0.113.2:5991`. That packet matched the reply half of nat1's row for alice's
media, so nat1 delivered it.

In this capture the PBX's first packet came about 90 ms after alice's first. It waits to see where
her audio comes from before it can answer it. alice received 296 packets of the 300 the PBX would
send in that time.

The fix relies on the phone too. A phone that sent from one port and listened on another would
break it, because the PBX would answer the wrong port. That is why symmetric RTP is something the
phone must do as well (RFC 4961).

```quiz
question: "With rtp_symmetric=yes, how does the PBX learn where to send alice's audio?"
choices:
  - text: "From the source address and port of the RTP packets it receives from alice"
    correct: true
    why: "It latches onto that source, nat1's 203.0.113.2 and the port nat1 picked, and sends its RTP there, where nat1's row matches it as a reply."
  - text: "From the received parameter in alice's Via header"
    why: "That is the SIP flow's address and port (5060's row). The media flow has its own row and its own random outside port."
  - text: "From alice's SDP, which the PBX now rewrites"
    why: "The SDP still names 192.168.1.10. The PBX ignores it for sending once it has seen her packets."
```

## Part 3 — Why the PBX stays in the media path

### The idea

**The plain idea.** Today every call's audio goes through the PBX, like letters forwarded by a
mail room. Direct media would let the phones post to each other instead. That saves the PBX work,
but the mail room is also what fixed alice's address problem.

`direct_media=no` in the `[phone]` template keeps every call's RTP flowing through the PBX: alice to
PBX, PBX to bob.

With direct media on, the PBX sends each phone a **re-INVITE** after the answer: an INVITE inside
the call that changes where its media goes (RFC 3261 §14). Each phone gets the other's SDP, so they
send RTP straight to each other. bob would then get alice's SDP, `192.168.1.10`, and the PBX could
no longer fix it: it isn't in the path. Asterisk's NAT guide sets `direct_media=no` for its phone
behind NAT.

```show
title: Direct media with alice behind NAT
text: Simulated. After the re-INVITEs the PBX steps out of the media path.
simplifies: The responses to the re-INVITEs are left out, and one packet stands for each stream.
simulate:
  - caption: The PBX re-INVITEs alice with bob's SDP (10.0.2.12) and bob with alice's (192.168.1.10).
    send:
      - {path: [pbx, r1, nat1, alice], label: "re-INVITE: c=10.0.2.12", color: "#1c7ed6"}
      - {path: [pbx, r1, bob], label: "re-INVITE: c=192.168.1.10", color: "#1c7ed6"}
  - caption: alice sends RTP to bob's 10.0.2.12, which r1 can route. nat1 translates it, so it arrives from 203.0.113.2.
    send:
      - {path: [alice, nat1, r1, bob], label: RTP, color: "#e8590c"}
  - caption: bob sends to 192.168.1.10, which r1 drops, unless bob's own phone latches onto alice's source as the PBX did. Whether alice hears bob now depends on bob's phone; Task 3 shows what pjsua does.
    send:
      - {path: [bob, r1], label: "RTP → 192.168.1.10", color: "#c92a2a", drop: no route}
```

**Predict.** pjsua is bob's phone too. Will bob send to `192.168.1.10` for the whole call?

**Task 3.** Try one call with direct media, then put the PBX back in the path. Turn it on:

```bash on:pbx
sed -i 's/^direct_media=no$/direct_media=yes/' /etc/asterisk/pjsip.conf
asterisk -rx "module reload res_pjsip.so"
```

The `sed` replaces the line `direct_media=no` in the template with `direct_media=yes`, and the
reload applies it. Run **bob calls alice, then counts the RTP**, then read bob's log:

```bash on:bob
grep -E 'Remote RTC?P address switched' /var/log/phone.log | tail -2
```

`'Remote RTC?P address switched'` matches both `RTP` and `RTCP` (the `C?` means "a C, or not"):
pjsua's message when it changes where it sends a stream. `tail -2` keeps the last two.

```text
03:36:34.685      udp0xf87ff5d89b30  Remote RTP address switched to 203.0.113.2:63698
03:36:40.065      udp0xf87ff5d89b30 !Remote RTCP address switched to 203.0.113.2:19736
```

bob's phone switched its audio (`RTP`) and its reports (`RTCP`) to nat1's address, each with a port
nat1 picked.

On r1, during such a call, `tcpdump -nn -i eth3 'udp and not port 5060'` shows RTP straight between
`10.0.2.12.4008` and `203.0.113.2.63698`, both ways. The PBX is no longer in the path. Now turn
direct media off again:

```bash on:pbx
sed -i 's/^direct_media=yes$/direct_media=no/' /etc/asterisk/pjsip.conf
asterisk -rx "module reload res_pjsip.so"
```

### What happened

The PBX's log shows the bridge switching to `native_rtp`, Asterisk's name for media that bypasses
it. bob got alice's SDP and started sending to `192.168.1.10`. But pjsua checks where RTP really
comes from. After a few packets from `203.0.113.2:63698` it switched its destination there. That is
latching in the phone, not in the PBX, and it is why the call had sound both ways.

Most desk phones don't do this, and the PBX can't know which do. So it keeps phones behind NAT on
`direct_media=no`, where its own `rtp_symmetric` makes the call work whatever the phones do. The
cost is that every packet crosses the PBX twice.

```quiz
question: "Why does the PBX anchor the media of a phone behind NAT (direct_media=no)?"
choices:
  - text: "So the RTP goes through the PBX, which can latch onto the NAT's address, instead of the other phone getting a private address it may not handle"
    correct: true
    why: "With direct media the far phone gets the private SDP address; the call only works if that phone latches by itself, as pjsua happens to."
  - text: "Because direct media is impossible across a router"
    why: "Direct media crosses routers fine; bob and alice exchanged RTP through r1 and nat1 in Task 3."
  - text: "Because RTP needs the PBX to translate the codec"
    why: "Both phones use G.711 µ-law; nothing was translated, the PBX only relays the packets."
```

## Security lens

- Latching trusts the first source it sees. An attacker who guesses a PBX's RTP port (10000–10099
  here) and sends first can receive the call's audio. Asterisk's `strictrtp` (on by default in
  `rtp.conf`) learns the source when a stream starts, then drops RTP from any other source.
- RTP here is plain G.711: anyone on the path can record it (`tcpdump -w`). Secure RTP (SRTP)
  encrypts it; this lab doesn't turn it on (the secure voice series does).
- Anchoring the media is also a control point: a PBX or Session Border Controller (SBC) in the path
  can see, limit and log every call's media (`rtp set debug on` in the Asterisk console).

## Summary

- A call's voice goes to the address and port each side writes in its own SDP. Fixing the SIP headers does not change the SDP.
- alice's SDP named her private address. Her own audio reached the PBX, but the PBX's audio to her had nowhere to go, which is one-way audio.
- You found the failing direction from the packet totals on alice's phone, and the wrong address from a capture on the PBX.
- With symmetric RTP turned on, the PBX sends audio back to the address and port alice's audio comes from. That matches the reply half of her row in the router's table.
- This works only if the phone sends and receives its audio on the same port.
- Latching trusts the first source it hears, so an attacker who sends first can receive the audio.
- The PBX stays in the media path of a phone behind NAT because it cannot know which phones latch by themselves. The cost is that every packet crosses the PBX twice.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| One-way audio | A call where only one of the two directions of voice arrives | Scenario; Part 1 |
| SDP connection address | The address, in the c= line, where a side wants its audio sent | The SDP is an address too |
| Media port | The port, in the m= line, where a side wants its audio sent | The SDP is an address too |
| Unreplied row | A row in the router's table on which nothing has come back | Part 1 |
| Symmetric RTP | Sending and receiving RTP on the same port (RFC 4961) | Symmetric RTP |
| Latching | Sending media to the first source it is received from, instead of the SDP's address | Symmetric RTP |
| Restricted latching | Latching only onto the public address the phone signals from | Symmetric RTP |
| Direct media | Voice sent straight between the phones, bypassing the PBX | Part 3 |
| RTCP | RTP Control Protocol, the reports about a call's audio, sent on the next port up | Part 1 |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check voip-nat-one-way-audio
```

## Further consideration

1. Two phones behind two different NATs call each other through this PBX. Does `rtp_symmetric` on
   the PBX still give audio in both directions? What if both NATs are the same carrier's?
2. Media through the PBX costs bandwidth at the head office. When would you accept direct media for
   some calls, and how would you decide which?

## Reference

- [RFC 8866 §5.7, §5.14](https://www.rfc-editor.org/rfc/rfc8866.html#section-5.7): the SDP `c=` and `m=` lines (Concepts, Part 1)
- [RFC 4961](https://www.rfc-editor.org/rfc/rfc4961.html): symmetric RTP and RTCP (Concepts, Part 2); D. Wing, July 2007, §1 why it was defined: UDP and RTP don't require one port, and devices expected it (Concepts, Introduction)
- [RFC 7362](https://www.rfc-editor.org/rfc/rfc7362.html): latching for media through NAT (Concepts, Parts 2–3); §5 latching to an attacker and restricted latching (Concepts)
- [RFC 3551 §6](https://www.rfc-editor.org/rfc/rfc3551.html#section-6): payload type 0 is PCMU, G.711 µ-law (Concepts, Part 1)
- [RFC 3261 §14](https://www.rfc-editor.org/rfc/rfc3261.html#section-14): re-INVITE, changing an existing session (Part 3)
- [RFC 1918](https://www.rfc-editor.org/rfc/rfc1918.html): the private ranges (Scenario)
- [tcpdump(1)](https://www.tcpdump.org/manpages/tcpdump.1.html): `-l`, `-nn`, `-c` and `-i` (Part 1)
- [Asterisk 20: res_pjsip configuration](https://docs.asterisk.org/Asterisk_20_Documentation/API_Documentation/Module_Configuration/res_pjsip/): `rtp_symmetric`, `direct_media` and their defaults (Parts 2–3)
- [Asterisk: Configuring res_pjsip to work through NAT](https://docs.asterisk.org/Configuration/Channel-Drivers/SIP/Configuring-res_pjsip/Configuring-res_pjsip-to-work-through-NAT/): `direct_media=no` for phones behind NAT (Part 3)
- [Asterisk 20 rtp.conf.sample](https://github.com/asterisk/asterisk/blob/20/configs/samples/rtp.conf.sample): `strictrtp` (Security lens)
- [pjsua account configuration](https://docs.pjsip.org/en/latest/api/generated/pjsip/group/group__PJSUA__LIB__ACC.html): `allow_sdp_nat_rewrite` (Concepts fold)
