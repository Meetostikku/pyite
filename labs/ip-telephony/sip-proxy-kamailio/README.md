# A SIP proxy: Kamailio between the phones

## Introduction

**The problem.** The Session Initiation Protocol (SIP) lets phones find each other, but something in
the middle has to route each call to wherever the callee is registered now. In
`voip-sip-registration-and-first-call` that was a PBX (Private Branch Exchange), which ends every
call and places a new one. SIP (Request for Comments (RFC) 3261) also defines a lighter middle: a
**proxy**, which forwards a call's messages on behalf of the phones and keeps the call one call.

**Where it came from.** `voip-reading-sip-fundamentals` told how SIP's proxies and redirect servers
grew from its first goal, relaying an invitation to a user's current location. The proxy in this
lab has its own story. The proxy in this lab started life as SIP Express Router, a project
begun on September 2, 2001 at the Fraunhofer Fokus research institute in Berlin and released as open
source under the GNU General Public License version 2 on September 19, 2002. In June 2005 two SIP
Express Router core developers, Daniel-Constantin Mierla and Bogdan-Andrei Iancu, and contributor
Elena-Ramona Modroiu started a fork named OpenSER, which was renamed Kamailio on July 28, 2008
because of trademark issues. In November 2008 the Kamailio and SIP Express Router teams agreed to
merge their source trees again, and the project kept the Kamailio name ([Kamailio project,
History](https://www.kamailio.org/w/history/)).

**Where this lab fits.** This is the third hands-on lab of the Internet Protocol (IP) telephony module, after
`voip-sip-registration-and-first-call` and `voip-rtp-quality-jitter-and-loss`. It compares a proxy
with the PBX you met there, and shows the routing headers of `voip-reading-sip-call-flow` on the
wire. Next comes `voip-sip-trunk-between-pbxs`, which joins two PBXs with a trunk.

## Before you start

- `voip-sip-registration-and-first-call`: the phones, the `phone` command, the call ladder and how
  to capture. This lab compares the proxy with the phone switch you met there.

You'll use one new tool, on the `proxy` node. `kamcmd` sends a command to the Kamailio that is
already running and prints its answer. Each command is `kamcmd <module>.<action> [arguments]`:

```text
kamcmd ul.dump brief                       the location table: who is registered
kamcmd cfg.get pyite record_route          this lab's Record-Route switch (1 on, 0 off)
kamcmd cfg.seti pyite record_route 0       change it while Kamailio runs
```

| Part | Meaning |
|---|---|
| `ul.dump` | list the location table, kept by Kamailio's user location (`usrloc`) module |
| `brief` | show only the registered numbers, not every detail of each one |
| `cfg.get` | read one setting (Kamailio's `cfg_rpc` module) |
| `cfg.seti` | set one setting to a whole number (the `i` is for integer) and use it at once |
| `pyite` | the group the setting belongs to; this lab declares it at the top of `kamailio.cfg` |
| `record_route` | the setting's name |
| `0` | the new value: 0 is off, 1 is on |

Kamailio's routing logic is short. Read it with `cat /etc/kamailio/kamailio.cfg`; the
`request_route` block at the end is the part that decides where each request goes. The proxy also
logs one line per request in `/var/log/kamailio.log`.

Tasks 1 and 2 ask you to write a value into a file on `alice`, under `/root/answers/`. Task 3
changes the proxy.

## Scenario

The office has grown. Calls between desks no longer go through the PBX (Private Branch
Exchange), the office's own phone switch. A **SIP (Session Initiation Protocol) proxy** now does
that job. SIP is the signaling that sets calls up and ends them.

Both phones register with the proxy, Kamailio, and Kamailio routes every call. The Asterisk PBX is
still there for two services: the echo test (600) and a greeting (700). The proxy sends those
numbers to it.

A proxy is a different animal from the PBX you met in `voip-sip-registration-and-first-call`. Your
job is to find out how. You'll follow a call through the proxy, read what it adds to the messages,
and flip one switch that decides whether the proxy stays in the conversation once the call is
answered.

| Node | Role | Addresses |
|---|---|---|
| `alice` | desk phone, extension 1001 (pjsua) | `10.0.1.11/24`, gateway `10.0.1.1` |
| `bob` | desk phone, extension 1002 (pjsua) | `10.0.2.12/24`, gateway `10.0.2.1` |
| `r1` | router (FRR) | eth1 → pbx, eth2 → alice, eth3 → bob, eth4 `10.0.20.1/24` → proxy |
| `proxy` | Kamailio 5.8: registrar and proxy | `10.0.20.20/24`, gateway `10.0.20.1` |
| `pbx` | Asterisk 20: answers 600 and 700 for calls from the proxy | `10.0.10.10/24`, gateway `10.0.10.1` |

**What's real here.** Kamailio and Asterisk are the real programs that run in many phone networks,
and every SIP message you capture is real. Three things are simpler than in an office:

- The phones are `pjsua`, a command-line phone, with no speaker or microphone. Each one answers
  calls by itself and plays a test tone into the call, as in the first lab.
- The proxy asks for no password. A real proxy would challenge phones the way Asterisk did in the
  first lab. Leaving it out keeps the captures short.
- Everything is addressed by IP (Internet Protocol) address. A real proxy usually has a domain name
  that phones find through DNS (the Domain Name System); `voip-reading-sip-fundamentals` shows how.

The `show` cards that you step through are animations of a call measured in this lab. The cards
marked **live** show the real packets as they cross a link.

## Concepts for this lab

`voip-reading-sip-fundamentals` and `voip-reading-sip-call-flow` explain these in depth. Here is
what this lab uses.

### Three words you'll need: dialog, Call-ID, CSeq

A **dialog** is one call between two SIP endpoints, from the answer to the hang-up. Every message of
the call carries the same **Call-ID** header, a unique string that names the call. Each request in
the dialog also has a **CSeq** number. It goes up by one with each new request,
so the INVITE might be 17988 and the BYE 17989. Comparing Call-ID and CSeq on two links tells you
whether you are looking at one call or two.

### The registrar and the location table

A phone's number stays the same, but its IP address can change. So each phone sends a `REGISTER`
saying "calls for 1001 reach me at `sip:1001@10.0.1.11:5060`". The **registrar** stores that pair,
called a **binding**, in its *location table*. The number is the **address of record** (AoR); the
phone's current address is its **Contact**.

A proxy routes a call by looking the dialed number up in that table. Here Kamailio plays both
parts, registrar and proxy.

### Proxy or back-to-back user agent

SIP (Request for Comments (RFC) 3261) defines two very different things that can sit in the middle
of a call.

Picture a letter. A mail room forwards your envelope and stamps a routing note on it, but the
letter inside is still yours. That's a **proxy**. A personal assistant takes your message, then
writes a new letter of their own to the other person. That's a **back-to-back user agent**
(B2BUA). (Unlike a mail room, a proxy also sends the replies back along the same way.)

- A **proxy** forwards requests and responses on behalf of the phones. It reads a few headers and
  adds a few, but the call stays one call: one Call-ID, one CSeq sequence, one dialog between the
  two phones. A proxy never answers a call itself.
- A **B2BUA**, like the Asterisk PBX in the first lab, *ends* the incoming call and *places* a new
  one. That makes two dialogs with two Call-IDs, and the B2BUA can change anything in between.

**Stateful or stateless.** RFC 3261 lets a proxy work in two ways. A *stateless* proxy is "a simple
message forwarder": it keeps no record of transactions, so it never resends a lost message itself.
It passes on every retransmission it receives, because it can't tell one from the original, and it
must send each request to one target only
([RFC 3261 §16.11](https://www.rfc-editor.org/rfc/rfc3261.html#section-16.11)).

A *stateful* proxy remembers each transaction, so it can match responses, resend on its own and try
several targets. This lab's proxy forwards through Kamailio's transaction module, so it works
statefully, at the cost of holding that memory while each transaction lasts.

### Via: the way back

A response has to find its way back to the phone that sent the request. SIP does this with a
stack of return addresses.

Each element that forwards a request adds a **Via** header on top, naming itself. A response
travels back by taking the top Via off at each hop and going to the next one down (RFC 3261 §8.2.6,
§16.7). So requests find their way forward by looking up addresses. Responses retrace the request's
steps by Via alone.

### Record-Route and Route: staying in the path

Once a call is answered, the phones know each other's direct address from the `Contact` headers.
Without help, the rest of the dialog goes straight from phone to phone. That means the ACK (the
acknowledgment of the answer), any re-INVITE and the BYE.

A proxy that wants to see those requests adds a **Record-Route** header with its own address to the
INVITE. Both phones copy it into their **route set**, the list of hops for this dialog. Every later
request in the dialog carries that list as a **Route** header, so it goes through the proxy first
(RFC 3261 §16.6, §12.1).

Staying in the path is a choice, made by each proxy on its own. RFC 3261 says a proxy inserts
Record-Route only "if this proxy wishes to remain on the path", and that a Record-Route already in
the request from another proxy does not oblige it to add one
([RFC 3261 §16.6](https://www.rfc-editor.org/rfc/rfc3261.html#section-16.6)).

The trade-off is visibility against load. A proxy that records the route sees the BYE, so it knows
when a call ended, but it must handle every request of every call. A proxy that doesn't is left with
the INVITE alone. Part 3 turns the switch off and shows exactly that.

### Max-Forwards

Two proxies could, by mistake, keep sending a request to each other. **Max-Forwards** stops that.
Every request carries this count, usually starting at 70. Each proxy takes one off. A request that
reaches zero is refused with `483 Too Many Hops`, so a routing loop dies out instead of circling
forever (RFC 3261 §8.1.1.6, §16.3).

## Part 1 — The proxy's address book

### The idea

The proxy can only route a call for 1002 if it knows where 1002 is right now. It learns that from
bob's registration. Watch both phones register, then see one lookup turn a number into an address.

```show
title: The registrar's table, and a lookup
text: Step through the two phones registering, then a call for 1002 being routed by the table.
simplifies: The REGISTERs' other headers and the 100 Trying are left out.
tables:
  "proxy: location":
    columns: [AoR, contact]
    rows: []
simulate:
  - caption: alice tells the proxy where 1001 is. There is no challenge in this lab, so the proxy saves the binding at once.
    send:
      - path: [alice, r1, proxy]
        label: REGISTER 1001
        color: "#1c7ed6"
        pdu: {proto: SIP REGISTER, To: "sip:1001@10.0.20.20", Contact: "sip:1001@10.0.1.11:5060;ob"}
      - {path: [proxy, r1, alice], label: 200 OK, color: "#2b8a3e", at: 1.2}
    tables: {"proxy: location": {set: [["1001", "sip:1001@10.0.1.11:5060;ob"]]}}
  - caption: bob does the same for 1002.
    send:
      - path: [bob, r1, proxy]
        label: REGISTER 1002
        color: "#1c7ed6"
        pdu: {proto: SIP REGISTER, To: "sip:1002@10.0.20.20", Contact: "sip:1002@10.0.2.12:5060;ob"}
      - {path: [proxy, r1, bob], label: 200 OK, color: "#2b8a3e", at: 1.2}
    tables: {"proxy: location": {set: [["1002", "sip:1002@10.0.2.12:5060;ob"]]}}
  - caption: alice calls 1002 at the proxy. The script's lookup("location") finds 1002's contact in the table and rewrites the request line to it; t_relay() then sends the INVITE on to bob. The table is how a number became an address.
    send:
      - path: [alice, r1, proxy]
        label: INVITE 1002
        color: "#1c7ed6"
        pdu: {proto: SIP INVITE, Request-URI: "sip:1002@10.0.20.20"}
      - path: [proxy, r1, bob]
        label: INVITE
        color: "#1c7ed6"
        at: 1.4
        pdu: {proto: SIP INVITE, Request-URI: "sip:1002@10.0.2.12:5060;ob"}
        new: [Request-URI]
```

### See it

List who is registered with the proxy:

```bash on:proxy
kamcmd ul.dump brief
```

```text
AoRs: {
	AoR: 1002
	AoR: 1001
}
```

Each `AoR:` line is one registered number: both phones have a binding. `brief` hides the details.
To see the full binding, with the `Contact` address and when it expires, run **Who is registered
with the proxy?** in **Tests**.

```show
title: The location table, as Kamailio prints it
text: Step through the proxy's own view of its location table, first in brief, then in full, and see the lookup that routes a call.
simplifies: "From a fresh start of this lab. The full dump has about 25 fields per binding; only AoR, Address, Expires and User-Agent are kept, without their indentation. The lookup step's Request-URI is from this lab's capture in Part 2."
scene:
  - type: terminal
    host: "root@proxy"
    prompt: "#"
    from: "this lab, Dec 21 run, Kamailio kamcmd on proxy"
  - type: table
    from: "this lab, Dec 21 run (kamcmd ul.dump) and the Part 2 capture"
tables:
  "proxy: who is where":
    columns: [number (AoR), where it is (contact), time left (Expires)]
    rows: []
simulate:
  - caption: "The brief list: one line per registered number (address of record, AoR). Both phones have registered, but brief doesn't say where they are."
    run:
      cmd: kamcmd ul.dump brief
      out: |
        AoRs: {
        AoR: 1002
        AoR: 1001
        }
      hl: {"AoR: 1002": info, "AoR: 1001": info}
    tables: {"proxy: who is where": {set: [["1002", "", ""], ["1001", "", ""]]}}
  - caption: "The full dump for 1002: the Contact bob registered (Address), with the ;ob pjsua adds, and 286 s left before the binding runs out unless bob registers again."
    run:
      cmd: kamcmd ul.dump
      out: |
        AoR: 1002
        Address: sip:1002@10.0.2.12:5060;ob
        Expires: 286
        User-Agent: PJSUA v2.14.1 Linux-6.8.0.155/aarch64
      hl: {"Address: sip:1002@10.0.2.12:5060;ob": ok, "Expires: 286": info}
    tables: {"proxy: who is where": {set: [["1002", "sip:1002@10.0.2.12:5060;ob", "286 s"]]}}
    mark: {"proxy: who is where": {"1002": ok}}
  - caption: "The same for 1001, alice's phone."
    run:
      cmd: ""
      out: |
        AoR: 1001
        Address: sip:1001@10.0.1.11:5060;ob
        Expires: 286
        User-Agent: PJSUA v2.14.1 Linux-6.8.0.155/aarch64
      hl: {"Address: sip:1001@10.0.1.11:5060;ob": ok}
    tables: {"proxy: who is where": {set: [["1001", "sip:1001@10.0.1.11:5060;ob", "286 s"]]}}
    mark: {"proxy: who is where": {"1001": ok}}
  - caption: "A call for 1002 arrives. lookup(\"location\") finds 1002's row and rewrites the call's target (the Request-URI) to its contact: the capture in Part 2 shows bob receiving INVITE sip:1002@10.0.2.12:5060;ob. The table is how a number becomes an address."
    mark: {"proxy: who is where": {"1002": {"where it is (contact)": info}, "1001": null}}
```

Now read the routing logic in `/etc/kamailio/kamailio.cfg`. For a new INVITE the proxy does three
things, in this order:

1. It adds Record-Route, if the switch is on.
2. It sends numbers 600–799 to the PBX.
3. Otherwise it calls `lookup("location")`, which finds the dialed number in the location table
   and rewrites the request's target to the Contact that phone registered.

Then `t_relay()` forwards the request. (`t_` is the transaction module, `tm`: it remembers the
request so it can match the responses that come back.)

Unlike the PBX in the first lab, the proxy asks for no password: there is no `auth` call in its
script.

```show
title: Registrations reaching the proxy, live
text: Press ▶ Live, then run phone register on alice or bob. Each REGISTER and its 200 OK cross the proxy–r1 link.
live:
  link: proxy:eth1
  filter: udp port 5060
  match: REGISTER|200
```

### What happened

Two REGISTERs gave the proxy two bindings, and that table is all it needs to route calls between
the phones. When a call for 1002 arrives, the proxy doesn't need to know anything about bob in
advance. It asks the table where 1002 is *right now*. That's why the next quiz is about a phone
that moves.

```quiz
question: "bob's phone moves to a new address and registers again. What changes on the proxy?"
choices:
  - text: "Its 1002 binding now points at the new address, so the next call for 1002 goes there"
    correct: true
    why: "The registrar keeps the latest contact for each number, and lookup() uses whatever is in the table when the call arrives."
  - text: "Nothing, until someone restarts Kamailio"
    why: "REGISTER updates the location table at once; a restart would only make the proxy forget every binding."
  - text: "Calls for 1002 now get 404 Not Found"
    why: "404 comes when lookup() finds no binding. bob registered, so there is one."
```

## Part 2 — One call, passed along

### The idea

Is the proxy forwarding alice's call, or placing a new one as the PBX did? You can tell from the
outside. Capture the call on both sides of the proxy at once. If the proxy is only forwarding, the
Call-ID and CSeq will be the same on both sides. Its fingerprints will be a few added or changed
headers.

### See it

```show
title: The INVITE as bob receives it, live
text: Press ▶ Live, then call bob from alice. Every SIP message on the bob–r1 link is to or from the proxy.
live:
  link: bob:eth1
  filter: udp port 5060
  match: INVITE|ACK|BYE|200
```

Open two captures with the **SIP** preset: one on the `alice`–`r1` link, one on the `bob`–`r1` link.
Then run **alice calls bob for 5 seconds** in **Tests**, or call and hang up by hand. `phone call`
dials the number you give it; `phone hangup` ends the call.

```bash on:alice
phone call 1002
```

```bash on:alice
phone hangup
```

Here are the two captures together, one line per message, as measured in this lab. Each line gives
the time in seconds, who sent it to whom, and the message. For requests, the request line comes
next, then CSeq and Call-ID.

```text
0.0000  alice → proxy   INVITE sip:1002@10.0.20.20              CSeq 17988   Call-ID b57b7b0b-…
0.0009  proxy → alice   100 trying -- your call is important to us
0.0013  proxy → bob     INVITE sip:1002@10.0.2.12:5060;ob       CSeq 17988   Call-ID b57b7b0b-…
0.0029  bob → proxy     100 Trying
0.0034  bob → proxy     200 OK
0.0035  proxy → alice   200 OK
0.0040  alice → proxy   ACK sip:1002@10.0.2.12:5060;ob
0.0043  proxy → bob     ACK sip:1002@10.0.2.12:5060;ob
5.0000  alice → proxy   BYE sip:1002@10.0.2.12:5060;ob          CSeq 17989
5.0002  proxy → bob     BYE sip:1002@10.0.2.12:5060;ob
5.0003  bob → proxy     200 OK
5.0004  proxy → alice   200 OK
```

Open the INVITE that reaches bob, on bob's link, and look at its headers.

**Task 1.** Count the `Via` headers on the INVITE bob receives, and write the number into
`/root/answers/via-count` on `alice`.

**Task 2.** Compare the `Max-Forwards` header on alice's INVITE with the one bob receives. Write the
value bob receives into `/root/answers/max-forwards` on `alice`.

`echo` prints what follows it, and `>` writes that into the file named after it. Replace the
`<…>` part with your number:

```bash on:alice
echo <the Via count> > /root/answers/via-count
echo <bob's Max-Forwards> > /root/answers/max-forwards
```

### What happened

**One call, not two.** The Call-ID (`b57b7b0b-…`) and CSeq (17988) are the same on both sides. The
proxy changed only the INVITE's target, the request line. alice sent it to `sip:1002@10.0.20.20`,
the number at the proxy. bob received `sip:1002@10.0.2.12:5060;ob`, where he registered. The rest
was forwarded. Compare the first lab, where the PBX's INVITE to bob had its own Call-ID and CSeq
numbers.

**Two Vias.** The INVITE bob received carries:

```text
Via: SIP/2.0/UDP 10.0.20.20;branch=z9hG4bKaa9e.b4fefa91b1c0e407b8580b49c5c29ccb.0
Via: SIP/2.0/UDP 10.0.1.11:5060;received=10.0.1.11;rport=5060;branch=z9hG4bKPj79db1895-…
Record-Route: <sip:10.0.20.20;lr;ftag=99bb6e3d-d1bb-4acc-8a0d-88267174d6b3>
Max-Forwards: 69
```

Read the Vias from the bottom up, in the order they were added:

- The bottom one is alice's own: SIP version 2.0 over UDP (User Datagram Protocol), from
  `10.0.1.11:5060`. The proxy added `received` and `rport` to it: the address and port it really
  saw her packet come from (RFC 3581). If a box between them had changed her address, the answer
  would still find her.
- The top one is the proxy's, `10.0.20.20`, added as it forwarded the INVITE.
- Each Via's `branch` is an identifier for this one request and its responses.

bob sends his responses to the top Via, the proxy. The proxy removes its Via and sends the response
to the next one down, alice. By the time the `200 OK` reaches alice it has a single Via again, her
own.

**Max-Forwards** went from 70 to 69: one proxy, one hop. The `Record-Route` line is the subject of
Part 3.

**The 100 is the proxy's own.** Kamailio's `100 trying -- your call is important to us` comes from
its transaction module the moment it takes charge of the INVITE. That tells alice to stop
resending. bob's `100 Trying` stops at the proxy: a proxy never forwards a `100` response
(RFC 3261 §16.7).

**The voice doesn't touch the proxy.** The SDP (Session Description Protocol) in the INVITE and the
`200 OK` still carries the phones' own addresses, so RTP (Real-time Transport Protocol, the voice
packets) goes phone to phone. During the call measured here, every non-SIP packet ran between
`10.0.1.11` and `10.0.2.12`; none went to `10.0.20.20`.

<details class="deeper"><summary>Going deeper: the small parameters in these headers</summary>

- `;lr` in the Record-Route marks the proxy as a *loose router*, the routing method RFC 3261 uses:
  the proxy is listed as a hop, and the request line keeps the final target (RFC 3261 §16.6, §16.12).
- `ftag=` is the dialog's From tag. Kamailio's `rr` module adds it by default (its `append_fromtag`
  setting), so the proxy can tell which way a later request is traveling.
- `;ob` in bob's address is a URI (Uniform Resource Identifier) parameter from RFC 5626, which asks
  that later requests in the dialog use the same connection. This lab's routing doesn't depend on it.
- `branch` values start with `z9hG4bK`, the marker RFC 3261 requires;
  `voip-reading-sip-fundamentals` explains why.

</details>

```show
title: Via headers, down and back
text: Step through the INVITE and its 200 OK. The table is the Via list each message carries, top first.
simplifies: Only the Via and Max-Forwards headers are tracked; the 100 Trying responses are left out.
tables:
  "Via list on the wire":
    columns: [message, Vias (top first), Max-Forwards]
    rows: []
simulate:
  - caption: alice's INVITE carries one Via, her own address, so the answer can find its way back. Max-Forwards starts at 70.
    send:
      - path: [alice, r1, proxy]
        label: INVITE
        color: "#1c7ed6"
        pdu: {proto: SIP INVITE, Via: "10.0.1.11:5060", Max-Forwards: 70, Call-ID: "b57b7b0b-…", CSeq: 17988}
    tables: {"Via list on the wire": {set: [["INVITE alice → proxy", "alice", "70"]]}}
  - caption: The proxy adds its own Via on top, takes one off Max-Forwards and sends the INVITE to bob's contact. Call-ID and CSeq are untouched.
    send:
      - path: [proxy, r1, bob]
        label: INVITE
        color: "#1c7ed6"
        pdu: {proto: SIP INVITE, Via: ["10.0.20.20", "10.0.1.11:5060"], Max-Forwards: 69, Call-ID: "b57b7b0b-…", CSeq: 17988}
        new: [Via, Max-Forwards]
    tables: {"Via list on the wire": {set: [["INVITE proxy → bob", "proxy, alice", "69"]]}}
  - caption: bob answers to the top Via, the proxy, and copies both Vias into his 200 OK. Max-Forwards limits requests only, so the table shows – for responses.
    send:
      - path: [bob, r1, proxy]
        label: 200 OK
        color: "#2b8a3e"
        pdu: {proto: SIP 200 OK, Via: ["10.0.20.20", "10.0.1.11:5060"], CSeq: 17988 INVITE}
    tables: {"Via list on the wire": {set: [["200 OK bob → proxy", "proxy, alice", "–"]]}}
  - caption: The proxy removes its own Via and sends the response to the next one down, alice.
    send:
      - path: [proxy, r1, alice]
        label: 200 OK
        color: "#2b8a3e"
        pdu: {proto: SIP 200 OK, Via: "10.0.1.11:5060", CSeq: 17988 INVITE}
        new: [Via]
    tables: {"Via list on the wire": {set: [["200 OK proxy → alice", "alice", "–"]]}}
  - caption: The voice, meanwhile, goes phone to phone. Both SDPs carry the phones' own addresses, and the proxy never touches the body. In the end the proxy handled the signaling only, and alice's answer came back with just her own Via.
    send:
      - {path: [alice, r1, bob], label: RTP, color: "#e8590c"}
      - {path: [bob, r1, alice], label: RTP, color: "#c2255c", at: 0.3}
```

```show
title: The Via stack, message by message
text: The same INVITE and 200 OK as a ladder. Open each message's header table to see the Vias it carries, top first.
simplifies: Only Via, Max-Forwards, Call-ID and CSeq are shown; each Via is cut to its address and the received and rport values (received= is 10.0.1.11). The 100 responses and the ACK are left out.
scene:
  type: ladder
  parties: [alice, proxy, bob]
  from: "this lab's captures on alice–r1 and bob–r1, Kamailio and pjsua"
simulate:
  - caption: "0.0000 s: alice's INVITE carries one Via, her own: a return address for the answer. Max-Forwards, a hop limit, starts at 70."
    send:
      - from: alice
        to: proxy
        label: "call 1002 (INVITE sip:1002@10.0.20.20)"
        time: "0.0000 s"
        pdu: {proto: SIP INVITE, Via 1: "10.0.1.11:5060", Max-Forwards: 70, Call-ID: "b57b7b0b-…", CSeq: 17988 INVITE}
  - caption: "0.0013 s: the proxy notes where alice's packet really came from (received, rport), adds its own Via on top and takes one off Max-Forwards. It sends the INVITE to bob's registered contact, sip:1002@10.0.2.12:5060;ob. Call-ID and CSeq are unchanged: one dialog."
    send:
      - from: proxy
        to: bob
        label: "on to bob (INVITE sip:1002@10.0.2.12…)"
        time: "0.0013 s"
        pdu: {proto: SIP INVITE, Via 1: "10.0.20.20", Via 2: "10.0.1.11:5060;received=…;rport=5060", Max-Forwards: 69, Call-ID: "b57b7b0b-…", CSeq: 17988 INVITE}
        new: [Via 1, Via 2, Max-Forwards]
    mark: {proxy: {text: adds its own Via, tone: info}}
  - caption: "0.0034 s: bob answers to the top Via, the proxy, and copies both Vias into his 200 OK."
    send:
      - from: bob
        to: proxy
        label: answered (200 OK)
        time: "0.0034 s"
        pdu: {proto: SIP 200 OK, Via 1: "10.0.20.20", Via 2: "10.0.1.11:5060;received=…;rport=5060", CSeq: 17988 INVITE}
  - caption: "0.0035 s: the proxy takes its own Via off and sends the 200 OK to the next one down. alice gets her answer with one Via again, her own."
    send:
      - from: proxy
        to: alice
        label: answered (200 OK)
        time: "0.0035 s"
        pdu: {proto: SIP 200 OK, Via 1: "10.0.1.11:5060;received=…;rport=5060", CSeq: 17988 INVITE}
        new: [Via 1]
    mark: {proxy: {text: takes its Via off, tone: ok}}
```

```quiz
question: "How can you tell from a capture that the proxy forwarded alice's call rather than placing a new one, as the PBX did in the first lab?"
choices:
  - text: "The INVITE bob receives has the same Call-ID and CSeq as alice's"
    correct: true
    why: "A proxy keeps the one dialog. A back-to-back user agent ends the call and starts its own, with a new Call-ID and CSeq numbering."
  - text: "The INVITE bob receives has a new request line"
    why: "The proxy did rewrite the request line to bob's contact, but a back-to-back user agent's new INVITE would have a new one too."
  - text: "bob sends 100 Trying"
    why: "Any SIP element that receives an INVITE can send 100 Trying; it says nothing about what is in the middle."
```

```quiz
question: "Why did bob's `100 Trying` never reach alice?"
choices:
  - text: "It was lost on the way"
    why: "Nothing drops packets in this lab. The proxy kept it on purpose."
  - text: "A 100 Trying is between neighbors only: the proxy had already sent alice its own"
    correct: true
    why: "100 only stops the previous hop from resending, so a proxy never forwards it. Other responses, like the 200 OK, go all the way back."
  - text: "Record-Route was on"
    why: "Record-Route changes which in-dialog requests cross the proxy, not which responses it forwards."
```

## Part 3 — Staying in the path, or not

### The idea

Look back at the capture: the ACK and BYE went through the proxy. Yet once bob answered, alice knew
his direct address from his `Contact`. Why didn't she send them straight to him?

That's the `Record-Route` header at work. In this part you turn it off. Then the proxy only sees the
INVITE and its responses, and the rest of the dialog can go straight between the phones.

### See it

Look at alice's ACK and BYE in the last capture. Both are addressed to bob
(`sip:1002@10.0.2.12:5060;ob`), but they were sent to the proxy, `10.0.20.20`. Each one carries:

```text
Route: <sip:10.0.20.20;lr;ftag=99bb6e3d-d1bb-4acc-8a0d-88267174d6b3>
```

That is the proxy's Record-Route from the INVITE, copied back as a Route.

```show
title: With Record-Route on, the rest of the dialog comes back through the proxy
text: Step through the ACK and BYE of the last call.
simplifies: The 100 Trying responses and the BYE's 200 OK are left out.
start:
  ports: {"proxy:eth1": {text: record_route 1, tone: info}}
simulate:
  - caption: The proxy put a Record-Route header in the INVITE. bob copied it into his 200 OK, so both phones now have a route set containing the proxy.
    send:
      - path: [proxy, r1, alice]
        label: 200 OK
        color: "#2b8a3e"
        pdu: {proto: SIP 200 OK, Record-Route: "<sip:10.0.20.20;lr;…>", Contact: "sip:1002@10.0.2.12:5060;ob"}
  - caption: alice addresses her ACK to bob's contact, but the Route header sends it to the proxy first, and the proxy sends it on.
    send:
      - path: [alice, r1, proxy]
        label: ACK
        color: "#1c7ed6"
        pdu: {proto: SIP ACK, Request-URI: "sip:1002@10.0.2.12:5060;ob", Route: "<sip:10.0.20.20;lr;…>"}
      - {path: [proxy, r1, bob], label: ACK, color: "#1c7ed6", at: 1.4}
  - caption: The BYE goes the same way, five seconds later. So the proxy saw the call start and end, every message of the dialog.
    send:
      - {path: [alice, r1, proxy], label: BYE, color: "#c92a2a"}
      - {path: [proxy, r1, bob], label: BYE, color: "#c92a2a", at: 1.4}
```

**Task 3.** Turn Record-Route off on the proxy. The first command sets the switch to 0; the second
reads it back, so you can see the change took:

```bash on:proxy
kamcmd cfg.seti pyite record_route 0
kamcmd cfg.get pyite record_route
```

**Predict:** which messages of the next call will still cross the proxy?

Keep both captures running and call bob again, then hang up.

### What happened

From the run measured for this lab:

```text
0.0000  alice → proxy   INVITE sip:1002@10.0.20.20              CSeq 8743
0.0003  proxy → alice   100 trying -- your call is important to us
0.0004  proxy → bob     INVITE sip:1002@10.0.2.12:5060;ob
0.0007  bob → proxy     100 Trying
0.0009  bob → proxy     200 OK
0.0010  proxy → alice   200 OK
0.0011  alice → bob     ACK sip:1002@10.0.2.12:5060;ob
5.0018  alice → bob     BYE sip:1002@10.0.2.12:5060;ob          CSeq 8744
5.0018  bob → alice     200 OK
```

Six messages still crossed the proxy; three did not. The INVITE and its responses still go through
the proxy. The INVITE does because alice sends every new call there. The responses do because they
follow the Via headers.

But with no Record-Route there's no route set. So alice sends the ACK and the BYE to bob's `Contact`
address directly, and bob answers the BYE directly. The proxy never hears that the call ended.

Why stay in the path, then? A proxy that only sees the INVITE can't know how long a call lasted, so
it can't bill by length. It can't see a BYE, so it can't free up anything it reserved. And it can't
help when the phones can't reach each other directly, for example a phone behind NAT (network
address translation).

On the other side, a proxy that drops out has less work to do. It holds no state for the call's
lifetime.

`kamcmd cfg.seti` changes the setting in the running Kamailio only. Restart Kamailio and it is back
to the value in `kamailio.cfg`.

```show
title: With Record-Route off
text: Step through the same call with the switch at 0.
simplifies: The 100 Trying responses and the BYE's 200 OK are left out.
start:
  ports: {"proxy:eth1": {text: record_route 0, tone: muted}}
simulate:
  - caption: The INVITE still goes to the proxy, which still looks bob up and forwards it, but adds no Record-Route.
    send:
      - {path: [alice, r1, proxy], label: INVITE, color: "#1c7ed6"}
      - {path: [proxy, r1, bob], label: INVITE, color: "#1c7ed6", at: 1.4}
  - caption: The 200 OK follows the Vias back through the proxy. It has bob's Contact and no Record-Route, so alice's route set is empty.
    send:
      - {path: [bob, r1, proxy], label: 200 OK, color: "#2b8a3e"}
      - path: [proxy, r1, alice]
        label: 200 OK
        color: "#2b8a3e"
        at: 1.4
        pdu: {proto: SIP 200 OK, Contact: "sip:1002@10.0.2.12:5060;ob", Record-Route: (none)}
  - caption: alice sends the ACK and, later, the BYE straight to bob's contact. The proxy never sees the call end.
    send:
      - {path: [alice, r1, bob], label: ACK, color: "#1c7ed6"}
      - {path: [alice, r1, bob], label: BYE, color: "#c92a2a", at: 1.4}
```

```quiz
question: "With Record-Route off, which messages of a call still cross the proxy?"
choices:
  - text: "None: the phones talk directly"
    why: "alice still sends new calls to the proxy, which must look bob up. Only the requests inside the dialog skip it."
  - text: "The INVITE and its responses"
    correct: true
    why: "The INVITE goes to the proxy because alice sends new calls there, and responses follow the Via headers. The ACK and BYE go to bob's Contact."
  - text: "All of them, as before"
    why: "That's Record-Route on. Without it nothing puts the proxy in the phones' route set."
```

```quiz
question: "The office wants the proxy to bill calls by their length. Can it, with Record-Route off?"
choices:
  - text: "Yes: it saw the INVITE and the 200 OK"
    why: "It knows when the call started, but the BYE goes phone to phone, so it never learns when it ended."
  - text: "No: it never sees the BYE"
    correct: true
    why: "Billing by length needs both ends of the call. Record-Route keeps the proxy in the path of the BYE."
```

## Part 4 — Handing calls to the PBX

### The idea

Some numbers aren't phones. The proxy sends 600–799 to the PBX, whose services answer them. Asterisk
is still a B2BUA: it answers the echo test itself. Follow a call that crosses both the proxy and the
PBX, and see how the proxy reaches a destination that never registered.

### See it

Capture on the `pbx`–`r1` link with the **SIP** preset and run **alice calls the PBX's echo test
(600) through the proxy** in **Tests**.

### What happened

From the run measured for this lab (Record-Route on):

```text
0.0000  alice → proxy   INVITE sip:600@10.0.20.20
0.0004  proxy → alice   100 trying -- your call is important to us
0.0004  proxy → pbx     INVITE sip:600@10.0.20.20
0.0025  pbx → proxy     100 Trying
0.0047  pbx → proxy     200 OK
0.0047  proxy → alice   200 OK
0.0050  alice → proxy   ACK sip:10.0.10.10:5060
0.0051  proxy → pbx     ACK sip:10.0.10.10:5060
```

**The request line stayed the same.** For 1002 the proxy rewrote the request line. This time it
kept `sip:600@10.0.20.20` and only set *where to send it*. In the script that is `$du`, the
destination URI (Uniform Resource Identifier), set to `sip:10.0.10.10:5060`. The request line says
who the call is for; the destination URI says which address to hand it to next.

**No password at the PBX.** Asterisk accepts the call because its `pjsip.conf` trusts one source
address, `10.0.20.20`, through an `identify` section. A call from any other address doesn't match
that section, so it gets no such free pass.

**The rest of the dialog.** Asterisk answers with its own address in the `Contact`. So the ACK and
BYE are addressed to `sip:10.0.10.10:5060`, and they travel through the proxy while Record-Route is
on.

```show
title: A call for 600, through the proxy to the PBX
text: Step through alice's call to the echo test.
simplifies: The 100 Trying responses are left out.
start:
  ports: {"proxy:eth1": {text: record_route 1, tone: info}}
simulate:
  - caption: alice calls 600 at the proxy. The number matches ^[67][0-9][0-9]$ (6 or 7, then any two digits), so the script sets the destination to the PBX and keeps the request line.
    send:
      - {path: [alice, r1, proxy], label: INVITE 600, color: "#1c7ed6"}
      - path: [proxy, r1, pbx]
        label: INVITE 600
        color: "#1c7ed6"
        at: 1.4
        pdu: {proto: SIP INVITE, Request-URI: "sip:600@10.0.20.20", destination: 10.0.10.10}
  - caption: Asterisk matches the source address 10.0.20.20 to its proxy endpoint, so it asks for no password, answers the echo test itself, and puts its own address in the Contact.
    send:
      - path: [pbx, r1, proxy]
        label: 200 OK
        color: "#2b8a3e"
        pdu: {proto: SIP 200 OK, Contact: "sip:10.0.10.10:5060"}
      - {path: [proxy, r1, alice], label: 200 OK, color: "#2b8a3e", at: 1.4}
  - caption: alice's ACK goes to Asterisk's Contact, through the proxy because of Record-Route. The call is up between alice and the PBX's echo test, with the proxy in the signaling path.
    send:
      - {path: [alice, r1, proxy], label: "ACK sip:10.0.10.10", color: "#1c7ed6"}
      - {path: [proxy, r1, pbx], label: ACK, color: "#1c7ed6", at: 1.4}
```

```quiz
question: "For 1002 the proxy rewrote the request line; for 600 it kept `sip:600@10.0.20.20`. How did the INVITE still reach the PBX?"
choices:
  - text: "The proxy set a destination URI (`$du`) that says where to send it, separate from the request line"
    correct: true
    why: "t_relay() sends to the destination URI if one is set, otherwise to the request line's host."
  - text: "The PBX registered 600 with the proxy"
    why: "Nothing registers 600. The script's number match sends 600–799 to the PBX's fixed address."
  - text: "r1 routed it to the PBX by the number"
    why: "r1 routes by IP address only. The proxy chose the PBX's address."
```

## Implementation notes

- Kamailio's whole configuration is `/etc/kamailio/kamailio.cfg`. `pyite.record_route` is a custom
  setting declared at the top of that file, which `kamcmd` can change at run time
  (Kamailio's `cfg_rpc` module).
- Registrations live in memory only (`usrloc` with `db_mode` 0): a Kamailio restart forgets them
  until the phones register again, within 300 seconds.
- The phones are the same pjsua phones as in the first lab, with the proxy as their registrar.

## Summary

- A proxy passes a call along. The Call-ID and CSeq stay the same on both sides, so it is still one
  dialog between the two phones.
- You read the proxy's location table: each phone's registration turns a lasting number into a
  current address, and every new call is looked up there.
- Each element that forwards a request puts its own Via on top. The answer goes back down that list,
  one address at a time.
- Max-Forwards drops by one at each proxy, so a request that loops is refused in the end.
- You turned Record-Route off and saw the ACK and the BYE go straight from phone to phone. The proxy
  no longer knew when the call ended.
- For a number that is not a phone, the proxy kept the request line and set only the next address,
  so the PBX got the call without registering anything.
- The voice never went through the proxy, because it leaves the addresses in the SDP alone.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Proxy | a server that forwards SIP messages without ending the call | Proxy or back-to-back user agent |
| Back-to-back user agent (B2BUA) | a server that ends the call and places a new one | Proxy or back-to-back user agent |
| Dialog | one call between two SIP endpoints, from the answer to the hang-up | Three words you'll need |
| Location table | the registrar's list of numbers and current addresses | The registrar and the location table; Part 1 |
| Address of record (AoR) | the lasting address a phone registers | The registrar and the location table |
| Via | the header that lists the way back for the answer | Via: the way back; Part 2 |
| Record-Route | the header a proxy adds to stay in the path | Record-Route and Route; Part 3 |
| Route set | the list of proxies that later requests in the dialog go through | Record-Route and Route; Part 3 |
| Max-Forwards | the count that stops a request from looping forever | Max-Forwards; Part 2 |
| Stateful proxy | a proxy that remembers each transaction | Proxy or back-to-back user agent |
| Destination URI | the next address for a request, apart from its request line | Part 4 |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check voip-sip-proxy-kamailio
```

## Further consideration

1. bob's `100 Trying` stopped at the proxy, but his `200 OK` went on to alice. Why does SIP treat the
   two differently?
2. With Record-Route off, the proxy can't tell when a call ends. Name one service that breaks.
3. The proxy here asks for no password. What could anyone on alice's local area network (LAN) do as a result?
4. Two proxies that forward to each other by mistake: what stops the INVITE, and what does alice
   receive?

## Reference

- [RFC 3261](https://www.rfc-editor.org/rfc/rfc3261.html): SIP: Max-Forwards (§8.1.1.6, §16.3), Via and response routing (§8.2.6, §16.7, §18.2.2), Record-Route and route sets (§12.1, §16.6), loose routing (§16.12), proxies vs B2BUAs (§6) (Parts 2–4)
- [RFC 3261 §16.6 and §16.11](https://www.rfc-editor.org/rfc/rfc3261.html#section-16.11): Record-Route is each proxy's own choice ("if this proxy wishes to remain on the path"); what a stateless proxy does and doesn't do (Concepts)
- [History, the Kamailio SIP Server Project](https://www.kamailio.org/w/history/): SIP Express Router started September 2, 2001 at Fraunhofer Fokus, Berlin, open source September 19, 2002; OpenSER started June 2005 by Mierla, Iancu and Modroiu; renamed Kamailio July 28, 2008; SIP Express Router and Kamailio rejoined November 2008 (Introduction)
- [RFC 3581](https://www.rfc-editor.org/rfc/rfc3581.html): the `rport` parameter for symmetric response routing (Part 2)
- [RFC 5626](https://www.rfc-editor.org/rfc/rfc5626.html): the `ob` URI parameter (§2.1) (Part 2)
- [Kamailio documentation](https://www.kamailio.org/docs/modules/5.8.x/): the `registrar`, `usrloc`, `rr` (`append_fromtag`, `ftag`), `tm` and `cfg_rpc` modules (Before you start, Parts 1–3, implementation notes)
- [Asterisk documentation: res_pjsip configuration](https://docs.asterisk.org/Latest_API/API_Documentation/Module_Configuration/res_pjsip/): `identify` sections that match by source address (Part 4)
