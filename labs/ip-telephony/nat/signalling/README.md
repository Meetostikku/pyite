# Signaling through NAT: Via, Contact, received and rport

## Introduction

**What this series is about.** Most phones that work from home sit behind Network Address
Translation (NAT): a home router that gives every device inside one shared public address, and
lets in only replies to traffic that went out. The Session Initiation Protocol (SIP) and its voice
packets were designed for networks where every address reaches every other. This series, *A phone
behind NAT*, follows one home worker, alice, through the ways that breaks: a phone that can't be
called, a call with one-way audio, a phone that stops being reachable after a while, and a firewall
that lets in no audio at all.

**The problem in this lab.** SIP writes addresses inside its messages, not just in the packet's
header. The router rewrites the header and never reads the text inside, so the server at the other
end is told an address it cannot reach.

**Where it came from.** The clash was on record by 2001, and the `rport` fix this lab uses came in
RFC 3581 (Request for Comments 3581) in 2003; `voip-reading-nat-traversal` tells that story.

**Where this lab fits.** It is the first of four labs in the nat series of the Internet Protocol
(IP) telephony module, after the media series (`voip-media-dtmf`). Next come
`voip-nat-one-way-audio`, `voip-nat-keepalive` and `voip-nat-ice-turn`. The reading
`voip-reading-nat-traversal` explains the ideas in more depth.

## Before you start

This lab assumes you know how a phone registers and calls, and what a router does when it translates
addresses. These lessons cover that:

- `voip-sip-registration-and-first-call`: REGISTER, the 401 challenge, INVITE and the Session
  Description Protocol (SDP).
- `services-nat`: masquerade, and the connection tracking table that remembers each translation.
- `voip-reading-nat-traversal`: the ideas this series puts into practice, explained in more depth.

## Scenario

alice now works from home. Her Session Initiation Protocol (SIP) desk phone, number 1001, sits on
her home Local Area Network (LAN). Between that LAN and the Internet is `nat1`, her home router. The
phone registers with the head office's Private Branch Exchange (PBX), the company's phone system,
without trouble. alice can call bob. But when bob calls her, her phone never rings.

In this lab you find out what the PBX knows about alice, and what it doesn't. Then you fix it at the
PBX, without touching her phone or her router.

| Node | Interface | Address | Role |
|---|---|---|---|
| `alice` | eth1 | `192.168.1.10/24` | SIP phone 1001 (pjsua), at home |
| `nat1` | eth1 / eth2 | `192.168.1.1/24` / `203.0.113.2/24` | alice's home router: masquerade, replies only (FRR, nftables) |
| `r1` | eth1 / eth2 / eth3 / eth4 | `203.0.113.1/24` / `10.0.10.1/24` / `10.0.2.1/24` / `10.0.20.1/24` | the Internet and the head office router (FRR) |
| `pbx` | eth1 | `10.0.10.10/24` | Asterisk PBX |
| `bob` | eth1 | `10.0.2.12/24` | SIP phone 1002 (pjsua), at the head office |
| `turn` | eth1 | `10.0.20.10/24` | a relay for calls (coturn), used from the ice-turn step on |

`192.168.1.0/24` is a private range (Request for Comments, RFC, 1918). Private addresses are not
routed on the Internet, so `r1` has no route to it. Like the real Internet, r1 only knows
`203.0.113.0/24` (a documentation range, RFC 5737) and the head office.

**What's real here, and what stands in.** The PBX is real Asterisk, and both phones are pjsua, a
real SIP phone that runs as a program. nat1's Network Address Translation (NAT) is real Linux NAT (nftables masquerade),
and every SIP message you capture is real. Four things stand in for the real world:

- **r1 is "the Internet".** One router stands in for all the routers between alice's home and the
  office. The head office's `10.0.x.x` addresses are private too (RFC 1918). A real office would
  hide them behind its own edge router; here r1 routes them directly, so the only NAT in the way is
  alice's.
- **nat1 is a Linux container, not a boxed home router.** Its rules copy what a typical home router
  does: hide the LAN behind one public address, and let in only replies.
- **The phones have no microphone or speaker.** pjsua runs with a null sound device. It plays a tone
  file as its "voice" and answers every call by itself. You drive it with `phone`, this lab's small
  helper: `phone register`, `phone call 1001`, `phone status`, `phone hangup`.
- **alice's phone is told not to help.** pjsua can fix NAT by itself; this one is set not to, to
  behave like many desk phones (see Concepts).

The `show` cards marked "Simulated" are animations of what happens, not real packets. The "Live"
cards draw the real packets crossing a link.

## Concepts for this lab

The reading `voip-reading-nat-traversal` explains NAT traversal in full. This lab uses three ideas
from it: what the router does to each packet, where SIP writes addresses, and how a server answers
through the router anyway.

### What nat1 does to alice's packets

**The plain idea.** alice's home has one public address and several private ones. Every packet
that leaves home is relabeled with the public address, and the router keeps a note of each
relabeling so it can deliver the replies.

This is NAT in its commonest form, masquerade. Every packet that
leaves the home LAN by eth2 gets nat1's own Internet Protocol (IP) address, `203.0.113.2`, as its
source. It also gets a new source port, picked at random (`masquerade random` in nat1's rules).

nat1 writes each translation as one row of its connection tracking table, conntrack for short. Here
is the row for alice's SIP traffic:

```text
udp 17 108 src=192.168.1.10 dst=10.0.10.10 sport=5060 dport=5060 src=10.0.10.10 dst=203.0.113.2 sport=5060 dport=29985 [ASSURED]
```

Read it left to right:

| Part of the row | Means |
|---|---|
| `udp 17` | the protocol, User Datagram Protocol (UDP), and its IP protocol number, 17 |
| `108` | seconds left before nat1 deletes the row (the third lab is about this timer) |
| `src=192.168.1.10 dst=10.0.10.10 sport=5060 dport=5060` | the flow as alice sent it: from her private address and port to the PBX |
| `src=10.0.10.10 dst=203.0.113.2 sport=5060 dport=29985` | what a reply must look like: from the PBX to nat1's public address, port `29985` |
| `[ASSURED]` | nat1 has seen replies on this flow; the third lab explains exactly when a row earns this mark |

When a packet arrives that matches the reply half, nat1 turns it back and sends it on to
`192.168.1.10:5060`. Anything that arrives from outside and matches no row is dropped: nat1's filter
lets in replies only, as nearly every home router does.

A row is a **pinhole**: a small hole in the router that lets one conversation's replies in, and only
for as long as the row lives.

### Where SIP writes addresses

**The plain idea.** A letter has the address on the envelope, but the writer may also put a return
address inside the letter. The NAT changes the envelope (the IP header). It never opens the letter.

SIP writes addresses inside its messages, in two headers that do different jobs:

| Header | Answers the question | Used for |
|---|---|---|
| `Via` | "where do I send the *response* to this request?" | each response (RFC 3261 §18.2.2) |
| `Contact` | "where do I send *new requests* to this phone?" | the PBX stores it at REGISTER; every incoming call goes there (RFC 3261 §10.3) |

What the PBX stores at REGISTER is called a **binding**: "number 1001 can be reached at this
Contact". alice's phone knows only its own address, so it writes `192.168.1.10:5060` in both
headers. The NAT changes the IP header, not the SIP text inside.

### received and rport

**The plain idea.** The PBX can see the envelope's real sender. When the return address inside
doesn't match, it notes the real one and answers that.

In SIP terms: a SIP server compares the `Via` address with the packet's real source. If they
differ, it adds `received=<source address>` to the `Via` of its response (RFC 3261 §18.2.1).

RFC 3581 adds `rport` for the port. A phone that writes an empty `;rport` in its `Via` asks the
server two things: fill in the source *port* it saw, and send the response back to that address and
port, the way the request came (RFC 3581 §4). That is exactly the path through the pinhole.

**Why SIP took only half the address from the packet.** Over UDP, RFC 3261 sends a response to the
request's source IP address, but to the port written in the Via. RFC 3581 calls this a "hybrid"
and gives its reason: a server can then listen for requests and responses alike on a single
address and port, which helps it scale.

The cost shows up behind a NAT. The response goes to the Via's port, which matches no row in the
router, so it is dropped. The received parameter had already told the client its outside address, but
never its port. The rport parameter was added to fill that gap ([RFC 3581 §1](https://www.rfc-editor.org/rfc/rfc3581.html#section-1)).

RFC 3581 also weighs an attack. Someone in the middle who strips rport from a request stops a phone
behind NAT from getting service. The authors judge this minor: an attacker in that position could
just as easily drop the request ([RFC 3581 §7](https://www.rfc-editor.org/rfc/rfc3581.html#section-7)).

Asterisk's SIP module, `res_pjsip`, has two settings for phones behind NAT. Each phone's settings
are its **endpoint** in Asterisk's configuration.

- `force_rport` (default yes): answer to the source port even if the phone wrote no `;rport`.
- `rewrite_contact` (default no): store, and send requests to, the address and port the phone's
  messages came from, instead of the Contact it wrote.

This PBX was set up for phones on the company network, so both are switched off in its
`/etc/asterisk/pjsip.conf`.

### The phone is told not to help

Many phones fix NAT themselves. They learn their outside address from `received` and `rport` and
rewrite their own Contact. pjsua does that by default. Many desk phones don't.

This one is told not to (`--auto-update-nat 0` in `/etc/pyite/phone.cfg`). It also has no Session
Traversal Utilities for NAT (STUN) server, which a phone could ask for its outside address. So the
PBX sees the classic problem. Two pjsua habits remain: it still rewrites its `Via` from the first
response (it has no option to stop that), and it sends small keep-alive packets, which matter in the
third lab.

## Part 1 — What alice writes, and what nat1 changes

**Why look first.** Before fixing anything, see the mismatch with your own eyes: the IP header says
one address, the SIP text another. Step through alice's REGISTER crossing nat1. The table on the
card is nat1's NAT table: `inside` is alice's address and port, `outside` is what nat1 turned it
into, and `peer` is who she is talking to.

```show
title: alice's REGISTER through nat1
text: Simulated. Watch the IP header change and the SIP text stay the same.
simplifies: Only the first REGISTER and its 401 are shown; the retry with credentials and its 200 OK take the same path.
tables:
  "nat1: NAT table":
    columns: [inside, outside, peer]
    rows: []
simulate:
  - caption: alice sends REGISTER from 192.168.1.10:5060. Her Via and Contact both name that private address, with an empty rport asking the PBX to fill in her port.
    send:
      - from: alice
        to: nat1
        label: REGISTER
        color: "#1c7ed6"
        pdu: {proto: SIP REGISTER, Source IP: 192.168.1.10, Source port: "5060", Via: "192.168.1.10:5060;rport", Contact: "1001@192.168.1.10:5060"}
        tag: [Source IP, Via]
  - caption: nat1 writes a row and rewrites the IP header only. The packet leaves with source 203.0.113.2 and a random port; the SIP text still says 192.168.1.10.
    send:
      - path: [nat1, r1, pbx]
        label: REGISTER
        color: "#1c7ed6"
        pdu: {proto: SIP REGISTER, Source IP: 203.0.113.2, Source port: "29985", Via: "192.168.1.10:5060;rport", Contact: "1001@192.168.1.10:5060"}
        new: [Source IP, Source port]
        tag: [Source IP, Source port]
    tables: {"nat1: NAT table": {set: [["192.168.1.10:5060", "203.0.113.2:29985", "pbx:5060"]]}}
  - caption: The PBX sees the Via doesn't match the source. It adds received= and rport= to the Via of its 401 and sends it to the source address and port. That matches nat1's row, so the 401 reaches alice. The answer got through; what the PBX stores for alice is the next question.
    send:
      - path: [pbx, r1, nat1, alice]
        label: 401 Unauthorized
        color: "#c2255c"
        pdu: {proto: SIP 401, Destination IP: 203.0.113.2, Destination port: "29985", Via: "rport=29985;received=203.0.113.2"}
        new: [Via]
        tag: [Via]
```

```show
title: Two addresses for alice, side by side
text: The same REGISTER as three tables. Each arrow goes from a value the PBX used to where it came from.
simplifies: "The Via's branch= and the 401's other headers are left out. Addresses are cut to address:port; the conntrack row to its inside and outside halves."
scene:
  type: table
  refs: {"pbx: what it used": {from SIP text: "alice writes (SIP text)", from IP header: "nat1 rewrites (IP header)"}}
  from: "this lab's run: alice's phone.log, conntrack -L on nat1, pjsip show contacts on pbx"
tables:
  "alice writes (SIP text)":
    columns: [header, address]
    rows: [[Via, "192.168.1.10:5060;rport"], [Contact, "sip:1001@192.168.1.10:5060;ob"]]
  "nat1 rewrites (IP header)":
    columns: [alice's side, outside]
    rows: []
  "pbx: what it used":
    columns: [where, address, from SIP text, from IP header]
    rows: []
simulate:
  - caption: "alice writes her private address, 192.168.1.10:5060, twice in the SIP text: in the Via (where to answer) and in the Contact (where to call her). The empty ;rport asks the PBX to fill in her real port."
    mark: {"alice writes (SIP text)": {Via: info, Contact: info}}
  - caption: "nat1 rewrites only the IP header: the packet leaves as 203.0.113.2, port 29985 (picked at random), and nat1 notes the pair in a connection tracking row (conntrack). The SIP text is untouched."
    tables: {"nat1 rewrites (IP header)": {set: [["192.168.1.10:5060", "203.0.113.2:29985"]]}}
    mark: {"nat1 rewrites (IP header)": {"192.168.1.10:5060": {outside: warn}}}
  - caption: "The PBX answers to where the packet really came from. It writes that into its reply's Via as received= and rport=, so the 401 and 200 reach alice through nat1's row."
    tables: {"pbx: what it used": {set: [["reply's Via", "received=203.0.113.2;rport=29985", "", "192.168.1.10:5060"]]}}
    mark: {"pbx: what it used": {"reply's Via": ok}}
  - caption: "But for calls to alice it stores her Contact as she wrote it, the private address (pjsip show contacts). Nobody outside the home can reach 192.168.1.10: Part 2 shows what that does to bob's call."
    tables: {"pbx: what it used": {set: [["stored Contact", "sip:1001@192.168.1.10:5060;ob", Contact, ""]]}}
    mark: {"pbx: what it used": {"stored Contact": bad}}
```

```show
title: "Live: SIP on nat1's outside link"
text: "Run alice registers again in Tests. Each dot is a real SIP message between nat1 and r1."
live:
  link: nat1:eth2
  filter: SIP
```

**Predict.** The PBX answered alice's REGISTER, so alice is registered. Which of the two addresses
in the table above does the PBX store for her: `192.168.1.10:5060` or `203.0.113.2:29985`?

Run **Who is registered?** in **Tests**. It runs `pjsip show contacts` on the PBX, which lists each
stored binding:

```text
  Contact:  1001/sip:1001@192.168.1.10:5060;ob             6d0c0485a5 NonQual         nan
  Contact:  1002/sip:1002@10.0.2.12:5060;ob                7cdecc7b02 NonQual         nan
```

Each line is one phone:

- `1001/` is the number (Asterisk's address of record), and `sip:1001@192.168.1.10:5060;ob` the
  Contact the PBX will send that number's calls to. `;ob` is a parameter pjsua adds for SIP
  Outbound (RFC 5626); you can ignore it here.
- `6d0c0485a5` is an identifier Asterisk gives the contact.
- `NonQual` and `nan` say the PBX is not checking whether the phone answers, so it has no
  round-trip time. The third lab turns that checking on.

So the PBX stored the private address, from her Contact header.

**Task 1.** Find the address and port nat1 really gave alice. Two ways work:

- In **Capture**, choose the link `nat1–r1` and the **SIP** preset, run **alice registers again**,
  and open the PBX's `401` or `200` response. Read its `Via` header.
- Or read alice's own log. pjsua writes every message it sends and receives there (log level 5 in
  its configuration).

First, the headers alice wrote herself:

```bash on:alice
grep -E '^(Via|Contact):' /var/log/phone.log | head -4
```

- `grep -E` searches with an extended regular expression; `'^(Via|Contact):'` keeps lines that
  start with `Via:` or `Contact:`.
- `| head -4` keeps the first four matching lines, from the start of the log.

```text
Via: SIP/2.0/UDP 192.168.1.10:5060;rport;branch=z9hG4bKPjbf3c99af-ee3a-4ae9-bdaa-dfffe0c028da
Contact: "Alice" <sip:1001@192.168.1.10:5060;ob>
Via: SIP/2.0/UDP 192.168.1.10:5060;rport;branch=z9hG4bKPjbf3c99af-ee3a-4ae9-bdaa-dfffe0c028da
Contact: "Alice" <sip:1001@192.168.1.10:5060;ob>
```

Both name the private `192.168.1.10:5060`. The `Via` ends with an empty `;rport`, the request to
fill in her port. (`branch=` identifies the request's transaction, RFC 3261 §8.1.1.7; it is not used here.)

Now the PBX's answer, as alice received it:

```bash on:alice
grep -E '^Via:.*received' /var/log/phone.log | tail -1
```

`'^Via:.*received'` keeps `Via` lines that carry a `received` parameter, which only the PBX's
responses do. `| tail -1` keeps the latest.

```text
Via: SIP/2.0/UDP 203.0.113.2:29985;rport=29985;received=203.0.113.2;branch=z9hG4bKPj097a7513-53fc-4a42-b429-2db2830fd512
```

Read the parameters: `received=203.0.113.2` is the source address the PBX saw, and `rport=29985`
the source port. Your port is different: nat1 picks it at random. Write the address and port as
`address:port`, with your own values:

```bash on:alice
echo 203.0.113.2:29985 > /root/answers/nat-address
```

Compare it with nat1's own row (**nat1: the NAT table** in **Tests**, or the command below). The
reply half ends `dst=203.0.113.2 sport=5060 dport=29985`: the same address and port.

```bash on:nat1
conntrack -L -p udp --orig-port-src 5060
```

```vendors
ios-xe:
  cmd: show ip nat translations
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-addressing/b-ip-addressing/m_iadnat-addr-consv-xe.html
junos:
  cmd: show security nat source summary
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/nat/nat.pdf
```

- `-L` lists the connection tracking table.
- `-p udp` limits it to UDP rows.
- `--orig-port-src 5060` keeps rows whose original direction has source port 5060: alice's SIP flow.

### What happened

alice's first REGISTER carried `Via: 192.168.1.10:5060;rport`. The packet reached the PBX from
`203.0.113.2:29985`, because nat1 had relabeled it. The PBX noticed the difference. It added
`received=203.0.113.2`, filled in `rport=29985`, and sent its 401 to that address and port. That
matched the reply half of nat1's row, so nat1 passed it on to alice.

Every response works this way. That is why alice can register and make calls: responses follow the
`Via`, and the `Via` now names the pinhole.

Two details in the log are worth explaining. The later `Via` lines say `203.0.113.2:29985` from the
start, because pjsua rewrote its `Via` from that first answer. Her Contact stayed private, because
this phone is told not to rewrite it. And the Contact is what the PBX stores for incoming calls,
which is where Part 2 goes.

```quiz
question: "Why does alice's REGISTER get its 401 and 200 responses although her Via names 192.168.1.10?"
choices:
  - text: "The PBX sends each response to the source address and port the request came from (received and rport), which is nat1's row"
    correct: true
    why: "With rport the server answers the packet's real source, so the response arrives at 203.0.113.2:29985, and nat1's row sends it on to alice."
  - text: "r1 has a route to 192.168.1.0/24 through nat1"
    why: "It doesn't: 192.168.1.0/24 is private and r1 knows only 203.0.113.0/24 and the head office. A response sent to 192.168.1.10 would be dropped at r1."
  - text: "nat1 rewrites the Via header on its way through"
    why: "nat1 only changes the IP and UDP headers. The SIP text still says 192.168.1.10; the PBX's received= and rport= are what name the real source."
```

## Part 2 — Why bob can't call alice

### The problem

A response has an easy way home: it follows the `Via` and the packet's source. A new request has
no such help. bob's call to alice starts at the PBX, and the PBX has only what it stored at
REGISTER: `sip:1001@192.168.1.10:5060`.

```show
title: bob calls alice
text: Simulated. The INVITE for alice goes to the address in her stored Contact.
simplifies: One INVITE is drawn; the PBX really sends several, further and further apart, as the capture below shows.
start:
  ports:
    r1:eth1: {text: "no route 192.168.1", tone: warn}
simulate:
  - caption: bob dials 1001. His INVITE goes to the PBX as usual.
    send:
      - {path: [bob, r1, pbx], label: "INVITE 1001", color: "#1c7ed6"}
  - caption: The PBX looks up 1001 and finds sip:1001@192.168.1.10:5060. It sends the INVITE there, by its default route, to r1.
    send:
      - {path: [pbx, r1], label: "INVITE → 192.168.1.10", color: "#c92a2a", drop: "no route"}
  - caption: r1 has no route to a private network and answers with an ICMP net unreachable. The PBX keeps retransmitting until the dial plan gives up after 15 seconds. alice's phone never rings, and bob's call is never answered.
    send:
      - {from: r1, to: pbx, label: "ICMP net unreachable", color: "#c92a2a"}
```

**Predict.** Even if r1 did know a way to `192.168.1.10`, would nat1 let an INVITE from the PBX in?

Run **bob calls alice for 5 seconds**. bob's phone stays at `[CALLING]`, which means it sent the
INVITE and nobody has answered:

```text
Current call id=0 to sip:1001@10.0.10.10 [CALLING]
```

To see where the INVITE goes, capture on the PBX (**Capture** on `pbx–r1`, or this command):

```bash on:pbx
timeout 6 tcpdump -l -nn -i eth1 'host 192.168.1.10 or icmp'
```

- `timeout 6` stops the capture after 6 seconds.
- `-l` prints each line at once; `-nn` shows numbers, not names, for addresses and ports.
- `-i eth1` captures on the PBX's only interface.
- `'host 192.168.1.10 or icmp'` keeps packets to or from alice's private address, and Internet
  Control Message Protocol (ICMP) error messages.

Run **bob calls alice** again while it runs:

```text
03:34:25.624897 IP 10.0.10.10.5060 > 192.168.1.10.5060: SIP: INVITE sip:1001@192.168.1.10:5060;ob SIP/2.0
03:34:25.624930 IP 10.0.10.1 > 10.0.10.10: ICMP net 192.168.1.10 unreachable, length 556
03:34:26.125635 IP 10.0.10.10.5060 > 192.168.1.10.5060: SIP: INVITE sip:1001@192.168.1.10:5060;ob SIP/2.0
03:34:27.125704 IP 10.0.10.10.5060 > 192.168.1.10.5060: SIP: INVITE sip:1001@192.168.1.10:5060;ob SIP/2.0
03:34:29.126752 IP 10.0.10.10.5060 > 192.168.1.10.5060: SIP: INVITE sip:1001@192.168.1.10:5060;ob SIP/2.0
```

Read it line by line. The PBX (`10.0.10.10.5060`) sends the INVITE to alice's stored Contact,
`192.168.1.10.5060`. r1 (`10.0.10.1`) answers at once: it has no route to that network. The PBX
doesn't give up; it sends the INVITE again, three more times.

Look at the gaps between the INVITEs: 0.5 s, 1 s, 2 s. They double each time. That is SIP's
retransmission timer over UDP, which starts at T1 = 500 ms (RFC 3261 §17.1.1.2). UDP doesn't
guarantee delivery, so SIP resends on its own.

**Task 2.** Tell the PBX to trust what it sees over what phones write. In
`/etc/asterisk/pjsip.conf` on the PBX, the settings every phone shares sit in a template section,
`[phone](!)`; the `(!)` marks it as a template, and `[1001](phone)` and `[1002](phone)` take their
settings from it. Set both options there, then reload:

```bash on:pbx
sed -i -e 's/^force_rport=no$/force_rport=yes/' -e 's/^rewrite_contact=no$/rewrite_contact=yes/' /etc/asterisk/pjsip.conf
asterisk -rx "module reload res_pjsip.so"
asterisk -rx "pjsip show endpoint 1001" | grep -E "^ (force_rport|rewrite_contact) "
```

- `sed -i` edits the file in place. Each `-e 's/^old$/new/'` replaces a whole line that reads
  exactly `force_rport=no` (or `rewrite_contact=no`) with the `yes` version. Each line appears once,
  in the template.
- `asterisk -rx "…"` runs one command in the running Asterisk and prints the answer.
  `module reload res_pjsip.so` makes it read `pjsip.conf` again.
- `pjsip show endpoint 1001` prints alice's endpoint settings; the `grep` keeps the two lines you
  changed.

```text
 force_rport                        : true
 rewrite_contact                    : true
```

Both now read `true` for alice's endpoint, inherited from the template.

### What happened

Nothing changed yet for bob's call: **Who is registered?** still shows `192.168.1.10`. The PBX
rewrites a Contact when it *receives* one, so the binding it already stored stays until alice
registers again.

`force_rport` changes nothing you can see here, because alice already writes `;rport` herself. It is
the PBX's answer to phones that don't.

And the answer to the Predict: no. Even with a route, an INVITE from the PBX to `192.168.1.10`
would arrive at nat1 with no row to match, and nat1 drops new packets from outside. The only way in
is through the pinhole alice opened, `203.0.113.2:29985`.

```quiz
question: "Before Task 2, why did alice's outgoing calls work while incoming calls failed?"
choices:
  - text: "Her outgoing calls only need responses, which follow the Via and source; an incoming call is a new request sent to her stored, private Contact"
    correct: true
    why: "The PBX answers where a request came from, through the pinhole, but it starts a new request at the address it stored at REGISTER."
  - text: "nat1 blocks INVITE but allows REGISTER"
    why: "nat1 doesn't read SIP at all. It drops anything from outside that matches no row, whatever it is."
  - text: "The PBX's force_rport was off, so it couldn't answer her"
    why: "alice writes ;rport herself, so the PBX answered her source port even with force_rport off."
```

## Part 3 — The Contact the PBX saw

**Why register again.** The PBX now rewrites Contacts, but only in messages it receives from now on.
alice's next REGISTER gives it one to rewrite.

**Task 3.** Register alice again, then call her from bob:

```bash on:alice
phone register
```

`phone register` tells alice's phone to send a REGISTER now, instead of waiting for its next
renewal. Run **Who is registered?**:

```text
  Contact:  1001/sip:1001@203.0.113.2:29985;ob;x-ast-orig- 673a174f74 NonQual         nan
```

The Contact now names nat1's public address and the port from Task 1. The column is too narrow for
the whole Contact, so it is cut off after `x-ast-orig-`. The PBX's log (**The PBX's log** in
**Tests**) has the whole binding:

```text
res_pjsip_registrar.c: Added contact 'sip:1001@203.0.113.2:29985;ob;x-ast-orig-host=192.168.1.10:5060' to AOR '1001' with expiration of 60 seconds
```

- `Added contact 'sip:1001@203.0.113.2:29985…'`: the rewritten Contact, at nat1's address and port.
- `x-ast-orig-host=192.168.1.10:5060`: what alice wrote, kept by Asterisk for reference.
- `to AOR '1001'`: stored under number 1001, its Address of Record (AOR).
- `expiration of 60 seconds`: the binding lasts 60 s unless alice registers again (her phone asks
  for 60 s with `--reg-timeout 60`).

Now run **bob calls alice for 5 seconds**: `[CONFIRMED]`, meaning alice's phone answered.

```show
title: The INVITE through the pinhole
text: Simulated. With rewrite_contact the PBX sends alice's calls to nat1's row, not to her private address.
simplifies: Provisional responses and the ACK are left out; only the INVITE and the answer are drawn.
tables:
  "nat1: NAT table":
    columns: [inside, outside, peer]
    rows:
      - ["192.168.1.10:5060", "203.0.113.2:29985", "pbx:5060"]
simulate:
  - caption: bob calls 1001. The PBX's stored Contact for alice is now 203.0.113.2:29985, the source of her REGISTER.
    send:
      - {path: [bob, r1, pbx], label: "INVITE 1001", color: "#1c7ed6"}
  - caption: The INVITE goes from pbx:5060 to 203.0.113.2:29985. To nat1 it looks like a reply on alice's SIP flow, so the row sends it on to 192.168.1.10:5060.
    send:
      - path: [pbx, r1, nat1, alice]
        label: INVITE
        color: "#1c7ed6"
        pdu: {proto: SIP INVITE, Destination IP: 203.0.113.2, Destination port: "29985", Request-URI: "1001@203.0.113.2:29985"}
  - caption: alice answers. Her 200 OK leaves by the same flow and reaches the PBX, which connects bob. The call works because the PBX now sends to the pinhole alice opened herself.
    send:
      - {path: [alice, nat1, r1, pbx], label: 200 OK, color: "#2b8a3e"}
      - {path: [pbx, r1, bob], label: 200 OK, color: "#2b8a3e", at: 1.6}
```

### What happened

With `rewrite_contact=yes`, the PBX replaced the host and port of alice's Contact with the source of
her REGISTER, and kept what she wrote in `x-ast-orig-host`.

Its INVITE to `203.0.113.2:29985` came from `10.0.10.10:5060`. That is exactly the reply half of
nat1's row, so nat1 let it in and translated it back to `192.168.1.10:5060`. The pinhole alice
opened for her own REGISTER now carries the PBX's requests too.

This works only while that row exists. The third lab shows what happens when it doesn't. Before
that, the second lab looks at the call's audio, which travels on different ports and has the same
problem in another place.

```quiz
question: "After Task 2, why did bob's call still fail until alice registered again?"
choices:
  - text: "The PBX rewrites a Contact as it receives it, so the binding stored earlier kept the private address"
    correct: true
    why: "rewrite_contact acts on incoming messages. The old binding only changed when the next REGISTER arrived."
  - text: "Reloading PJSIP deletes all registrations"
    why: "The reload kept alice's binding: Who is registered? still showed 192.168.1.10 afterwards."
  - text: "nat1 needed a new row for the INVITE"
    why: "The existing row for alice's SIP flow was enough; the INVITE matched its reply half once the PBX sent to 203.0.113.2."
```

## Security lens

- `rewrite_contact` makes the PBX believe the packet's source over the message. Anyone who can
  register as 1001 can point alice's calls at any address. Strong, unique passwords per phone
  (`pjsip show auths` lists them) are what stops that, not the NAT.
- A phone reachable through a pinhole is reachable by whoever can send from the PBX's address and
  port. nat1 lets in only packets that match a row exactly; `conntrack -L -p udp` on a home router
  shows each one.
- The PBX's log names the inside address (`x-ast-orig-host=192.168.1.10:5060`), which tells anyone
  who can read it about alice's home network. Keep PBX logs on a need-to-know basis.

## Summary

- A home router that masquerades rewrites the address and port of every outgoing packet and keeps one row per flow, so that it can deliver the replies.
- NAT changes the IP header but not the SIP text inside, so a phone behind it writes its private address in both Via and Contact.
- Via decides where a response goes. The PBX adds received and rport, the address and port it really saw, and answers through the router.
- Contact decides where new requests go. The PBX stored alice's private address, which is why she could call bob but bob could not call her.
- You turned on two endpoint settings on the PBX: one answers to the source port, the other stores the address and port a phone's messages came from.
- The PBX rewrites a Contact only when it receives one, so the fix took effect after alice registered again.
- Calls to alice now travel through the pinhole her own REGISTER opened, and work only while that row exists.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Masquerade | NAT that gives every outgoing packet the router's own public address and a new source port | What nat1 does to alice's packets |
| Connection tracking table (conntrack) | The router's list of translations, one row per flow | What nat1 does to alice's packets |
| Reply half | The part of a row that says what a returning packet must look like | What nat1 does to alice's packets |
| Pinhole | A row that lets one conversation's replies in, for as long as it lives | What nat1 does to alice's packets |
| Via | The SIP header that says where to send the response to a request | Where SIP writes addresses |
| Contact | The SIP header that says where to send new requests to a phone | Where SIP writes addresses |
| Binding | The PBX's stored note that a number can be reached at a Contact | Where SIP writes addresses |
| received | The Via parameter that holds the source address the server saw | received and rport |
| rport | The Via parameter that holds the source port the server saw | received and rport |
| Endpoint | One phone's settings in Asterisk's configuration | received and rport |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check voip-nat-signalling
```

## Further consideration

1. Some home routers have a SIP Application Layer Gateway (ALG) that rewrites the addresses inside
   SIP messages. What could go wrong when the PBX also rewrites them, or when the messages are
   encrypted with Transport Layer Security (TLS)?
2. pjsua would have rewritten its own Contact from `received` and `rport`. Is it better for the
   phone or for the PBX to fix NAT, when you run hundreds of phones in hundreds of homes?

## Reference

- [RFC 3261 §18.2.1](https://www.rfc-editor.org/rfc/rfc3261.html#section-18.2.1): the `received` parameter (Concepts, Part 1)
- [RFC 3261 §18.2.2](https://www.rfc-editor.org/rfc/rfc3261.html#section-18.2.2): where responses are sent (Concepts)
- [RFC 3261 §10.3](https://www.rfc-editor.org/rfc/rfc3261.html#section-10.3): the registrar stores the Contact (Concepts, Part 2)
- [RFC 3261 §8.1.1.7](https://www.rfc-editor.org/rfc/rfc3261.html#section-8.1.1.7): the Via `branch` parameter (Part 1)
- [RFC 3261 §17.1.1.2](https://www.rfc-editor.org/rfc/rfc3261.html#section-17.1.1.2): INVITE retransmissions starting at T1 (Part 2)
- [RFC 3581 §4](https://www.rfc-editor.org/rfc/rfc3581.html#section-4): `rport`, server behavior (Concepts, Part 1)
- J. Rosenberg and H. Schulzrinne, ["An Extension to the Session Initiation Protocol (SIP) for Symmetric Response Routing", RFC 3581](https://www.rfc-editor.org/rfc/rfc3581.html), August 2003: §1 why responses use the Via port (one listening port, scalability), why received alone fell short behind NAT; §7 the stripped-rport attack (Concepts)
- [RFC 1918](https://www.rfc-editor.org/rfc/rfc1918.html) and [RFC 5737](https://www.rfc-editor.org/rfc/rfc5737.html): the private and documentation ranges (Scenario)
- [IANA protocol numbers](https://www.iana.org/assignments/protocol-numbers/protocol-numbers.xhtml): UDP is IP protocol 17 (Concepts)
- [conntrack(8)](https://man7.org/linux/man-pages/man8/conntrack.8.html): `-L`, `-p` and `--orig-port-src` (Part 1)
- [tcpdump(1)](https://www.tcpdump.org/manpages/tcpdump.1.html): `-l`, `-nn` and `-i` (Part 2)
- [Asterisk 20: res_pjsip configuration](https://docs.asterisk.org/Asterisk_20_Documentation/API_Documentation/Module_Configuration/res_pjsip/): `force_rport`, `rewrite_contact` and their defaults (Concepts, Part 2)
- [Asterisk: Configuring res_pjsip to work through NAT](https://docs.asterisk.org/Configuration/Channel-Drivers/SIP/Configuring-res_pjsip/Configuring-res_pjsip-to-work-through-NAT/): the NAT settings together (Part 2)
- [pjsua account configuration](https://docs.pjsip.org/en/latest/api/generated/pjsip/group/group__PJSUA__LIB__ACC.html): `allow_contact_rewrite`, `allow_via_rewrite`, `ka_interval` (Concepts)
