# Keeping the NAT pinhole open: timeouts and OPTIONS keep-alives

## Introduction

**Where we are.** This series, *A phone behind NAT*, follows alice, whose phone sits behind her
home router's Network Address Translation (NAT). `voip-nat-signalling` let the Private Branch
Exchange (PBX) reach her phone, and `voip-nat-one-way-audio` brought her voice back both ways. Both
fixes depend on the router remembering her.

**The problem.** A home router lets in only replies, and only while it remembers the conversation
they belong to. It forgets a conversation that has been quiet for a while. A phone that is waiting
for calls is quiet most of the time, so something has to keep that memory fresh, or incoming calls
stop reaching it.

**Where it came from.** The Session Initiation Protocol (SIP) standardized keep-alives from the
phone in RFC 5626 (Request for Comments 5626), which plans for routers with short timers. It was
written by C. Jennings, R. Mahy and F. Audet and published in October 2009
([RFC 5626](https://www.rfc-editor.org/rfc/rfc5626.html)). The Concepts section explains where its
numbers come from.

**Where this lab fits.** It is the third of four labs in the nat series of the Internet Protocol
(IP) telephony module, after `voip-nat-one-way-audio` and before `voip-nat-ice-turn`.

## Before you start

This lab assumes you know that a home router keeps one row per flow and lets in only packets that
match a row, and that the office phone system sends calls to the Contact it stored for alice. These lessons cover that:

- `voip-nat-one-way-audio`: the previous lab. Calls with alice now have sound both ways.
- `services-nat`: how long a Network Address Translation (NAT) row lives.
- `voip-reading-nat-traversal`: NAT traversal in more depth.

## Scenario

alice's phone works: she can call, be called and hear. Then her Internet provider sends her a new
home router that forgets quiet flows sooner, and she swaps her phone for a simpler model. Now calls
to her fail some of the time, and nobody can say when.

In this lab you measure how long nat1 remembers alice. You see what used to keep that memory fresh.
Then you make the Private Branch Exchange (PBX) keep it fresh instead.

| Node | Interface | Address | Role |
|---|---|---|---|
| `alice` | eth1 | `192.168.1.10/24` | phone 1001, registers every 60 s |
| `nat1` | eth1 / eth2 | `192.168.1.1/24` / `203.0.113.2/24` | home router, masquerade with random ports |
| `r1` | eth1 / eth2 / eth3 / eth4 | `203.0.113.1/24` / `10.0.10.1/24` / `10.0.2.1/24` / `10.0.20.1/24` | the Internet and the head office |
| `pbx` | eth1 | `10.0.10.10/24` | Asterisk |
| `bob` | eth1 | `10.0.2.12/24` | phone 1002 |
| `turn` | eth1 | `10.0.20.10/24` | a relay for calls (coturn), used from the ice-turn step on |

**What's real here, and what stands in.** The PBX (Asterisk), the phones (pjsua), nat1's
translation table and its timers are real; every packet you capture is real. The story's two
changes are played with stand-ins:

- **The "new router" is nat1 with shorter timers.** In Task 1 you lower two Linux settings on nat1
  so it forgets a quiet flow after 20 seconds. A real home router has its own timeout, which you
  usually can't see or change.
- **The "simpler phone" is the same pjsua with its keep-alives blocked.** pjsua has no option to
  stop sending them, so in Task 2 a firewall rule on alice drops them on the way out. To the network
  that looks exactly like a phone that never sent any.
- **r1 is "the Internet"**, and the phones have no microphone or speaker: they answer by themselves.
  The lab's `phone` helper drives them (`phone register` sends a REGISTER now).

The `show` cards marked "Simulated" are animations, not real packets.

## Concepts for this lab

The first lab of this series showed nat1's table and its **pinhole**: the row that lets the PBX's
packets in to alice. This lab is about how long that row lives.

### A row has a timer

**The plain idea.** nat1 doesn't keep a row forever. Each row has a countdown, and every packet of
the flow sets it back to the start. If the flow goes quiet for longer than the countdown, the row is
deleted, and the way in to alice goes with it.

Every row in nat1's connection tracking table (conntrack) counts down this way. A packet in either
direction restarts the count. When it reaches 0 the row is deleted.

For User Datagram Protocol (UDP), Linux has two timers (kernel `nf_conntrack` sysctl
documentation):

| sysctl | Default | Used for |
|---|---|---|
| `net.netfilter.nf_conntrack_udp_timeout` | 30 s | a flow with no reply yet, or one that has only just started |
| `net.netfilter.nf_conntrack_udp_timeout_stream` | 120 s | a flow that has seen replies over more than 2 s; marked `[ASSURED]` |

The 2-second rule is in the kernel's UDP tracker (`nf_conntrack_proto_udp.c`). A packet gets the
long timeout only if the flow has seen a reply and is more than 2 s old. A REGISTER, its 401 and the
200 OK take a few milliseconds. So a row that carries nothing but registrations never leaves the
short timer.

Each lab node has its own copy of these settings. Linux keeps them per network namespace, the
kernel's way of giving each container its own network stack. Changing them on nat1 changes nothing
on r1, or on the virtual machine that runs the lab.

### Who refreshes the row

Three things can send a packet on alice's Session Initiation Protocol (SIP) flow:

| Sender | What | How often here |
|---|---|---|
| alice | REGISTER, to renew her binding | `--reg-timeout 60`: about every 54 s |
| alice | a 2-byte keep-alive: Carriage Return Line Feed (CRLF) | pjsua's default, every 15 s (its log says 13 s) |
| the PBX | an OPTIONS request, "are you there?" (Request for Comments, RFC, 3261 §11) | `qualify_frequency` on the Address of Record (AOR), default 0: never |

Each row in plain words:

- **REGISTER** renews the binding, the PBX's note of where to reach 1001. alice asks for 60 s and
  renews a little early.
- **The keep-alive** is the two characters that end a line of text, carriage return and line feed,
  sent on their own. It carries no SIP message; its only job is to be a packet.
- **OPTIONS** is a SIP request that asks "are you there, and what can you do?". The PBX can send it
  to each phone on a timer.

The 401 and 200 OK replies to a REGISTER count too, as packets on the flow.

Why do the second and third rows exist? RFC 4787 §4.3 asks a NAT to keep a UDP mapping for at least
two minutes, and recommends five. Many home routers keep it for much less.

Many desk phones send no keep-alives of their own. RFC 5626 §4.4 gives phones two standard ones: a
double CRLF over a connection, and Session Traversal Utilities for NAT (STUN) over UDP. pjsua's
single CRLF over UDP is its own habit.

**Why the numbers are what they are.** RFC 4787 gives one reason for both its two-minute floor and
its five-minute recommended default: to avoid too-frequent refresh packets. It still lets a NAT use
shorter timers for a few well-known ports, because very many short-lived flows would load the
NAT's table ([RFC 4787 §4.3](https://www.rfc-editor.org/rfc/rfc4787.html#section-4.3)).

RFC 5626 plans for routers that keep less. When the server names no
interval, a phone sends a STUN keep-alive every 24 to 29 seconds, picked at random each time. The
upper bound is 29 because many NATs have UDP timeouts as low as 30 seconds. The lower bound spreads
the phones out, so after 10 minutes their keep-alives no longer arrive in step
([RFC 5626 §4.4.2](https://www.rfc-editor.org/rfc/rfc5626.html#section-4.4.2)). The same note admits the
cost: short NAT timeouts drain a battery phone faster.

### SIP OPTIONS as a keep-alive

**The plain idea.** If the phone won't keep the door propped open, the PBX can knock on it from the
other side often enough that it never shuts.

Asterisk's `qualify_frequency` (on the `aor` section) sends OPTIONS to each Contact every so many
seconds. It marks the Contact `Avail` or `Unavail` by whether it answers within `qualify_timeout`
(3 s). The feature was built to know which phones are reachable.

The useful side effect: the request goes from `pbx:5060` to alice's rewritten Contact,
`203.0.113.2:<port>`. That is exactly the reply half of her row. So each OPTIONS and its 200 OK
restart the row's timer from the PBX's side.

**Which direction refreshes a row.** RFC 4787 REQ-6 requires a NAT to refresh a mapping on packets
going out, and merely allows (MAY) refresh on packets coming in. Its reason is security: inbound refresh
lets an outside attacker, or a misbehaving application, keep a mapping alive indefinitely, and
repeated across ports it could use up all of the NAT's ports
([RFC 4787 §4.3](https://www.rfc-editor.org/rfc/rfc4787.html#section-4.3)). nat1, like any Linux
conntrack, restarts the count in both directions, as above.

This lab's own reasoning, not a sourced claim: an OPTIONS ping
should also keep a row alive on a NAT that refreshes only outbound, because alice's 200 OK answer goes out through it.

## Part 1 — A stricter router

**Why.** To see the problem you need a router that forgets quickly. Linux's defaults (30 s and
120 s) are generous; you shorten them to play alice's new router.

**Task 1.** Make nat1 forget a quiet UDP flow after 20 seconds, whether it has seen replies or not:

```bash on:nat1
sysctl -w net.netfilter.nf_conntrack_udp_timeout=20 net.netfilter.nf_conntrack_udp_timeout_stream=20
```

```vendors
ios-xe:
  cmd: |
    # the NAT timeout for UDP translations, in seconds (default 300)
    ip nat translation udp-timeout 20
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-addressing/b-ip-addressing/m_iadnat-addr-consv-xe.html
```

`sysctl -w name=value` writes a kernel setting. Here it sets both UDP timers, the short one and the
`[ASSURED]` one, to 20 seconds.

r1 keeps its own values. `sysctl` without `-w` reads a setting:

```bash on:r1
sysctl net.netfilter.nf_conntrack_udp_timeout net.netfilter.nf_conntrack_udp_timeout_stream
```

```text
net.netfilter.nf_conntrack_udp_timeout = 30
net.netfilter.nf_conntrack_udp_timeout_stream = 120
```

These are still the defaults: nat1's change stayed on nat1.

**Predict.** alice registers every 54 s, and the row now lives 20 s. Will bob still reach her?

```show
title: "nat1: alice's SIP row, with the phone's keep-alives"
text: Simulated. A row that lives 20 s, refreshed every 13 s.
simplifies: One keep-alive is shown; it repeats every 13 s for as long as the phone runs.
tables:
  "nat1: NAT table":
    columns: [inside, outside, seconds left]
    rows:
      - ["192.168.1.10:5060", "203.0.113.2:29985", "20"]
simulate:
  - caption: 13 s after the last packet, the row has 7 s left. alice's phone sends its 2-byte keep-alive to the PBX.
    send:
      - path: [alice, nat1, r1, pbx]
        label: CRLF keep-alive
        color: "#2b8a3e"
        pdu: {proto: UDP, Source port: "5060", Length: "10 (2 data bytes)"}
    tables: {"nat1: NAT table": {set: [["192.168.1.10:5060", "203.0.113.2:29985", "20"]]}}
  - caption: The row's timer starts again at 20. bob calls, and the PBX's INVITE to 203.0.113.2:29985 finds the row. With keep-alives every 13 s, a 20-second timeout never runs out.
    send:
      - {path: [pbx, r1, nat1, alice], label: INVITE, color: "#1c7ed6"}
```

Run **nat1: alice's SIP row, every 5 s for a minute** in **Tests**. It prints the time, then
`conntrack -L -p udp --orig-port-src 5060`: nat1's row for alice's SIP flow, 12 times, 5 seconds
apart. In each row, the number after `udp 17` is the seconds left. They never get below about 7:
every 13 s a keep-alive starts the count again.

Then run **The PBX calls alice**: the PBX rings her, and she answers.

### What happened

Nothing broke, and that is the point. alice's phone has been refreshing nat1's row all along. pjsua
logs it: `Keep-alive timer started for acc 1, destination:10.0.10.10:5060, interval:13s`, then
`Sending 2 bytes keep-alive packet`.

The packet carries no SIP; to nat1 it is just one more packet of the flow. Any interval shorter than
the router's timeout keeps the pinhole open: here 13 s against 20 s.

```quiz
question: "Why does alice's SIP row survive a 20-second timeout when she registers only every 54 s?"
choices:
  - text: "Her phone sends a keep-alive every 13 s on the same flow, and each packet restarts the row's timer"
    correct: true
    why: "The timer counts from the last packet in either direction; 13 s is shorter than 20 s, so it never runs out."
  - text: "The PBX's 200 OK to each REGISTER makes the row permanent"
    why: "No conntrack row is permanent. A reply only restarts the timer, and REGISTERs come every 54 s, longer than 20 s."
  - text: "sysctl -w only applies to new rows"
    why: "The new timeout applies at the next packet of every flow; nat1's row for alice now counts down from 20."
```

## Part 2 — A phone with no keep-alives

**Why.** Many desk phones send no keep-alives. To see what that does, take pjsua's away.

**Task 2.** Make alice a phone that sends no keep-alives. pjsua has no option to stop them, so drop
them on the way out. They are the only UDP packets to port 5060 with 2 bytes of data. A UDP header
is 8 bytes, so their UDP length field reads 10.

```bash on:alice
nft -f - <<'NFT'
table ip phone
delete table ip phone
table ip phone {
  chain output {
    type filter hook output priority filter; policy accept;
    udp dport 5060 udp length 10 counter drop comment "pjsua keep-alive (2-byte CRLF)"
  }
}
NFT
```

Read it top to bottom:

- `nft -f -` loads nftables rules from the text that follows, up to `NFT`.
- `table ip phone` then `delete table ip phone` first make sure the table exists, then delete it.
  So loading the block twice replaces the table instead of failing or doubling the rule.
- `table ip phone { … }` creates a table named `phone` for IPv4.
- `chain output` with `type filter hook output` sees every packet alice herself sends;
  `policy accept` lets through everything no rule drops.
- `udp dport 5060 udp length 10` matches UDP to port 5060 whose length field is 10: the keep-alives.
  `counter` counts them, `drop` throws them away, and `comment` labels the rule.

After 15 s, `nft list table ip phone` shows the counter going up: keep-alives are being dropped.

Run **nat1: alice's SIP row, every 5 s for a minute** again. This is the same run on the test
topology:

```text
03:37:08 16
03:37:13 11
03:37:18 6
03:37:23 1
03:37:28
03:37:33
03:37:38
03:37:43
03:37:48
03:37:53
03:37:58
03:38:03 15
```

(Trimmed to the time and the seconds left: the row is there until 03:37:23, gone for 35 s, and back
after alice's next REGISTER.)

Read the column: 16, 11, 6, 1, five seconds less each time, with no keep-alive to restart it. Then
the row is gone. The new row at 03:38:03 starts after her next REGISTER.

```show
title: "The pinhole closes between two REGISTERs"
text: Simulated. The row lives 20 s; alice's REGISTERs come 54 s apart.
simplifies: One INVITE is drawn; the PBX resends it several times, and nat1 drops each one.
tables:
  "nat1: NAT table":
    columns: [inside, outside, seconds left]
    rows:
      - ["192.168.1.10:5060", "203.0.113.2:11333", "20"]
simulate:
  - caption: Nothing is sent for 20 s. The timer runs out and nat1 deletes the row.
    tables: {"nat1: NAT table": {del: ["192.168.1.10:5060"]}}
  - caption: bob calls alice. The PBX sends the INVITE to her stored Contact, 203.0.113.2:11333. nat1 has no row for it and drops it.
    send:
      - {path: [bob, r1, pbx], label: "INVITE 1001", color: "#1c7ed6"}
      - {path: [pbx, r1, nat1], label: INVITE, color: "#c92a2a", drop: no row, at: 1.4}
  - caption: alice's next REGISTER opens a new row with a new random port. The PBX rewrites her Contact again, and calls work until the row expires once more.
    send:
      - {path: [alice, nat1, r1, pbx], label: REGISTER, color: "#1c7ed6"}
    tables: {"nat1: NAT table": {set: [["192.168.1.10:5060", "203.0.113.2:46631", "20"]]}}
```

```show
title: The row's timer, every 5 seconds
text: The same gap on a clock. Top row, what conntrack on nat1 printed for alice's SIP row; bottom row, whether a call from bob could reach alice.
simplifies: "conntrack's line is cut to the seconds left. Three of the seven empty samples are drawn. The REGISTER's own time is not logged: 15 s left at 03:38:03 puts it about 5 s earlier."
scene:
  type: lanes
  lanes: [{row: "nat1: alice row"}, {alice: "bob can call?"}]
  slots: [{t08: "03:37:08"}, {t13: "03:37:13"}, {t18: "03:37:18"}, {t23: "03:37:23"}, {t28: "03:37:28"}, {t43: "03:37:43"}, {t58: "03:37:58"}, {t03: "03:38:03"}]
  from: "this lab's run: conntrack -L on nat1 every 5 s, nf_conntrack_udp_timeout=20"
simulate:
  - caption: "The phone's keep-alives are dropped, so nothing refreshes the row. Every 5 s it has 5 s less: 16, then 11."
    pins: {now: t13}
    mark: {row.t08: {text: 16 s left, tone: info}, row.t13: {text: 11 s left, tone: info}, alice.t08: {text: yes, tone: ok}, alice.t13: {text: yes, tone: ok}}
  - caption: "6 s, then 1 s left. The connection tracking row (conntrack) is about to run out."
    pins: {now: t23}
    mark: {row.t18: {text: 6 s left, tone: warn}, row.t23: {text: 1 s left, tone: warn}, alice.t18: {text: yes, tone: ok}, alice.t23: {text: just, tone: warn}}
  - caption: "At 03:37:28 the row is gone. An INVITE from the PBX now arrives at nat1 as a new flow from outside, and nat1's input filter drops it."
    pins: {now: t28}
    mark: {row.t28: {text: gone, tone: bad}, alice.t28: {text: no, tone: bad}}
  - caption: "Still gone, sample after sample: 35 s with no row at all, while alice's phone shows nothing wrong."
    pins: {now: t58}
    mark: {row.t43: {text: gone, tone: bad}, row.t58: {text: gone, tone: bad}, alice.t43: {text: no, tone: bad}, alice.t58: {text: no, tone: bad}}
  - caption: "At 03:38:03 a new row has 15 s left: alice's next REGISTER, 54 s after the last, opened it a few seconds ago. Calls work again, for 20 s."
    pins: {now: t03}
    mark: {row.t03: {text: "new row, 15 s left", tone: ok}, alice.t03: {text: yes, tone: ok}}
```

**Predict.** If bob calls 25 s after alice's last REGISTER, what does nat1 do with the INVITE?

Register alice (`phone register`), wait 25 s, then run **bob calls alice for 5 seconds**. bob's
phone shows `[CALLING]` and is never answered. nat1's table has no row for alice's SIP flow. Its
input filter, the rule that drops new packets from outside, counted the INVITE and its
retransmissions:

```bash on:nat1
nft list chain ip home input
```

`nft list chain ip home input` prints one chain of nat1's rules, with its counters:

```text
		iifname "eth2" ct state new counter packets 5 bytes 4560 drop comment "new from outside to nat1: dropped"
```

- `iifname "eth2"`: packets that came in on nat1's outside interface.
- `ct state new`: that match no row; conntrack sees them as a new flow.
- `counter packets 5 bytes 4560`: five such packets so far, 4560 bytes in all.
- `drop`: thrown away.

### What happened

Without keep-alives, the only packets on alice's flow were her REGISTERs and their answers: a burst
of a few milliseconds every 54 s. The row lived 20 s after each burst. So for about 34 s of every 54
(54 − 20), alice was unreachable.

The PBX's INVITE arrived at nat1 as a new flow addressed to nat1 itself. With no row to translate
it, nat1's input filter dropped it, five times as the PBX retransmitted.

Each REGISTER then opened a new row with a new random port, so the PBX's stored Contact changed
every time: `29985`, `11333`, `46631` in the test run. Calls work just after a REGISTER and fail a
little later. That on-and-off pattern, and its dependence on timing, is why this fault looks random
to the people who report it.

```quiz
question: "bob calls alice 30 seconds after her last REGISTER. Why isn't she reached?"
choices:
  - text: "nat1 deleted her row 20 s after the last packet, so the INVITE to 203.0.113.2 matches nothing and is dropped"
    correct: true
    why: "With no keep-alives the row only lives 20 s after each REGISTER; an INVITE in the gap arrives as a new flow from outside."
  - text: "Her registration has expired at the PBX"
    why: "The binding lasts 60 s and she renews it every 54 s, so the PBX still has a Contact for her; it is the NAT that forgot."
  - text: "The PBX sends the INVITE to her private address again"
    why: "rewrite_contact still stores 203.0.113.2 and a port; the address is right, but the row behind it is gone."
```

## Part 3 — Keep-alives from the PBX

**Why from the PBX.** You can't change the phones in hundreds of homes, but you control the PBX.
If the PBX sends a packet on each phone's flow often enough, the row never goes quiet.

**Predict.** What is the longest `qualify_frequency` that keeps alice reachable here? What would
change if nat1's timeout were 120 s again?

**Task 3.** Have the PBX qualify alice every 10 seconds, well inside nat1's 20. On the PBX, add
`qualify_frequency=10` to alice's `aor` section (the `[1001]` with `type=aor`), so it reads:

```text
[1001]
type=aor
qualify_frequency=10
max_contacts=1
remove_existing=yes
```

```bash on:pbx
python3 - <<'PY'
p = "/etc/asterisk/pjsip.conf"
s = open(p).read()
if "qualify_frequency=10" not in s:
    s = s.replace("[1001]\ntype=aor\n", "[1001]\ntype=aor\nqualify_frequency=10\n")
    open(p, "w").write(s)
PY
asterisk -rx "module reload res_pjsip.so"
```

What the commands do:

- The short Python script reads `pjsip.conf`. If `qualify_frequency=10` isn't there yet, it finds
  the two lines `[1001]` and `type=aor` and adds `qualify_frequency=10` right after them, then
  writes the file back. Running it twice changes nothing.
- `asterisk -rx "module reload res_pjsip.so"` makes the running Asterisk read `pjsip.conf` again.

If the row has already expired, the PBX's stored Contact names a port nat1 no longer has. So make
alice register again now:

```bash on:alice
phone register
```

```show
title: "OPTIONS every 10 s keep the row"
text: Simulated. The PBX refreshes alice's row from its side of the NAT.
simplifies: One round of OPTIONS is shown; it repeats every 10 s.
tables:
  "nat1: NAT table":
    columns: [inside, outside, seconds left]
    rows:
      - ["192.168.1.10:5060", "203.0.113.2:46631", "10"]
simulate:
  - caption: 10 s after the last packet, the PBX sends OPTIONS to alice's Contact, 203.0.113.2:46631. It matches the reply half of her row.
    send:
      - path: [pbx, r1, nat1, alice]
        label: OPTIONS
        color: "#1c7ed6"
        pdu: {proto: SIP OPTIONS, Destination IP: 203.0.113.2, Destination port: "46631", Request-URI: "1001@203.0.113.2:46631"}
    tables: {"nat1: NAT table": {set: [["192.168.1.10:5060", "203.0.113.2:46631", "20"]]}}
  - caption: alice answers 200 OK. The flow has now seen replies over more than 2 s, so the row is assured; with nat1's settings both timers are 20 s.
    send:
      - {path: [alice, nat1, r1, pbx], label: 200 OK, color: "#2b8a3e"}
  - caption: bob calls at any moment. The row is never more than 10 s old, so the INVITE always finds it, and alice can be called whenever bob tries.
    send:
      - {path: [pbx, r1, nat1, alice], label: INVITE, color: "#1c7ed6"}
```

Run **Who is registered?** and **The PBX calls alice**, waiting longer than 20 s between tries:

```text
  Contact:  1001/sip:1001@203.0.113.2:46631;ob;x-ast-orig- 0ca6c8b85b Avail         0.438
```

Read the end of the line: `Avail` means alice answered the last OPTIONS in time, and `0.438` is the
round-trip time in milliseconds. Before Task 3 these columns read `NonQual` and `nan`: not checked,
no time.

nat1's row is now `[ASSURED]`, and its seconds left (`13` in this sample) never get below about 10:

```text
udp      17 13 src=192.168.1.10 dst=10.0.10.10 sport=5060 dport=5060 src=10.0.10.10 dst=203.0.113.2 sport=5060 dport=46631 [ASSURED] mark=0 use=1
```

```show
title: "Live: the PBX's OPTIONS on nat1's outside link"
text: After Task 3, one OPTIONS and its 200 OK every 10 seconds.
live:
  link: nat1:eth2
  filter: SIP
  match: OPTIONS
```

### What happened

The PBX now sends OPTIONS to `203.0.113.2:46631` every 10 s, and alice answers. So the row never
waits more than 10 s for a packet, and its 20-second timer never runs out.

The status went from `NonQual` (not qualified) to `Avail`, with a round-trip time (RTT) of
0.438 ms. When a phone stops answering, the PBX marks it `Unavail`. That makes qualifying a free
monitor of remote phones as well.

The rule to take away is a measurement, not a default: qualify more often than the shortest timeout
of any NAT between the PBX and the phone. You rarely know that timeout for a phone in someone's
home, so measure it where you can and leave a margin.

```quiz
question: "Why does the PBX's OPTIONS keep alice's pinhole open, although it comes from outside?"
choices:
  - text: "It comes from pbx:5060 to her rewritten Contact, which is exactly the reply half of her existing row, so it is a packet of that flow"
    correct: true
    why: "Any packet of the flow, in either direction, restarts the row's timer, and her 200 OK answers it from the inside too."
  - text: "nat1 lets SIP OPTIONS in on purpose"
    why: "nat1 doesn't read SIP. It drops anything from outside that matches no row; an OPTIONS to a stale port is dropped like an INVITE."
  - text: "OPTIONS makes alice register again"
    why: "OPTIONS only asks whether she is there; her registration timing didn't change."
```

## Security lens

- A pinhole kept open around the clock is a standing way in from the PBX's address and port. If the
  PBX is compromised, every remote phone is reachable through it. Keep the PBX patched and its own
  management closed (`asterisk -rx "manager show settings"`).
- OPTIONS to every phone every few seconds is traffic an attacker can also send. A NAT row only
  accepts the exact peer, so spoofing it needs the PBX's address and the random outside port; the
  random port (`masquerade random`) makes guessing harder.
- An `Unavail` phone in `pjsip show contacts` can mean a dead pinhole. A Contact address that
  suddenly changes can mean the account registers from somewhere else: watch the addresses in
  `grep "Added contact" /var/log/asterisk/messages`.

## Summary

- Each row in a router's connection tracking table has a countdown. Every packet of the flow restarts it, and at zero the row is deleted.
- Linux has a short timer for new UDP flows and a longer one for flows that have seen replies for more than two seconds.
- You shortened both timers to 20 seconds, and nothing broke, because alice's phone was sending a small keep-alive packet about every 13 seconds.
- Without keep-alives, the row lived only 20 seconds after each REGISTER, so alice could not be reached for about 34 of every 54 seconds. That is why the fault looks random.
- You made the PBX send an OPTIONS request every 10 seconds. The request and its answer restart the timer, and the pinhole stays open.
- The same check tells the PBX which phones are reachable, and how long the round trip takes.
- The PBX must qualify more often than the shortest timeout of any NAT on the way to the phone.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Row timer | The countdown after which the router forgets a quiet flow | A row has a timer |
| Assured row | A row that has seen replies for more than 2 seconds and gets the longer timer | A row has a timer |
| Network namespace | The kernel's way of giving each container its own network stack and settings | A row has a timer |
| Keep-alive | A packet sent only to restart a timer | Who refreshes the row |
| CRLF | Carriage return and line feed, the two bytes pjsua sends as a keep-alive | Who refreshes the row |
| OPTIONS | A SIP request that asks whether the other side is there and what it can do | Who refreshes the row |
| Qualify | Asterisk's regular OPTIONS check of a phone's Contact | SIP OPTIONS as a keep-alive; Part 3 |
| Avail and Unavail | The PBX's marks for a Contact that did, or did not, answer in time | SIP OPTIONS as a keep-alive; Part 3 |
| Address of Record (AOR) | The number under which the PBX stores a phone's Contacts | Who refreshes the row |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check voip-nat-keepalive
```

## Further consideration

1. A PBX with 5,000 remote phones qualifying every 10 s sends 500 OPTIONS a second. How would you
   pick a frequency, and what could the phones do instead (RFC 5626)?
2. A phone registers over Transmission Control Protocol (TCP) instead of UDP. Which timer then
   decides whether it can be reached, and who keeps that connection alive?

## Reference

- [Linux kernel: Netfilter conntrack sysctl](https://docs.kernel.org/networking/nf_conntrack-sysctl.html): `nf_conntrack_udp_timeout` (30 s) and `nf_conntrack_udp_timeout_stream` (120 s) (Concepts, Part 1)
- [Linux v6.8: nf_conntrack_proto_udp.c](https://github.com/torvalds/linux/blob/v6.8/net/netfilter/nf_conntrack_proto_udp.c): the 2-second rule before a flow gets the stream timeout (Concepts)
- [RFC 768](https://www.rfc-editor.org/rfc/rfc768.html): the UDP header, 8 bytes with a length field (Part 2)
- [nft(8)](https://www.netfilter.org/projects/nftables/manpage.html): tables, chains, `udp length`, `counter` (Part 2)
- [RFC 4787 §4.3](https://www.rfc-editor.org/rfc/rfc4787.html#section-4.3): NAT UDP mapping refresh and minimum lifetime (Concepts); the justifications for REQ-5 (too-frequent refresh packets, shorter timers for well-known ports) and REQ-6 (outbound refresh required, inbound refresh a security risk) (Concepts)
- C. Jennings, R. Mahy and F. Audet, ["Managing Client-Initiated Connections in the Session Initiation Protocol (SIP)", RFC 5626 §4.4.2](https://www.rfc-editor.org/rfc/rfc5626.html#section-4.4.2), October 2009: STUN keep-alives every 24 to 29 seconds, why those bounds, the battery cost (Concepts, Introduction)
- [RFC 3261 §11](https://www.rfc-editor.org/rfc/rfc3261.html#section-11): OPTIONS (Concepts, Part 3)
- [RFC 5626 §4.4](https://www.rfc-editor.org/rfc/rfc5626.html#section-4.4): keep-alives from the phone: CRLF over connections, STUN over UDP (Concepts)
- [Asterisk 20: res_pjsip configuration](https://docs.asterisk.org/Asterisk_20_Documentation/API_Documentation/Module_Configuration/res_pjsip/): `qualify_frequency`, `qualify_timeout`, `minimum_expiration` (Part 3)
- [pjsua account configuration](https://docs.pjsip.org/en/latest/api/generated/pjsip/group/group__PJSUA__LIB__ACC.html): `ka_interval`, default 15 s, CR-LF data (Concepts, Part 1)
