# SIP registration and a first call

## Scenario

A small office has just got an IP (Internet Protocol) phone system. Two desk phones, `alice`
(extension 1001) and `bob` (extension 1002), sit on two different LANs (local area networks). A PBX (private branch exchange: the office's own phone
switch, here Asterisk) sits on the server LAN. One router, `r1`, joins the three.

Everything is configured and working: both phones register when the lab starts, and alice can call
bob. Your job is to look inside. You'll watch a phone prove who it is, follow a call from the first
INVITE to the last BYE, read the media offer and answer that set up the voice, and then change one
setting on the PBX and see the voice take a completely different path.

| Node | Role | Addresses |
|---|---|---|
| `alice` | desk phone, extension 1001 (pjsua) | `10.0.1.11/24`, gateway `10.0.1.1` |
| `bob` | desk phone, extension 1002 (pjsua) | `10.0.2.12/24`, gateway `10.0.2.1` |
| `r1` | router (FRR) | eth1 `10.0.10.1/24` → pbx; eth2 `10.0.1.1/24` → alice; eth3 `10.0.2.1/24` → bob |
| `pbx` | Asterisk 20 PBX: registrar, dial plan, media | `10.0.10.10/24`, gateway `10.0.10.1` |

The phones have no speakers or microphones. Each one plays a test tone into its calls instead:
alice a 440 Hz tone and bob a 660 Hz tone, so a capture can always tell whose voice is whose.

## Concepts for this lab

The readings `voip-reading-sip-fundamentals`, `voip-reading-sip-call-flow` and
`voip-reading-sdp-and-rtp` explain these in depth. Here's what you need for this lab.

### Signalling and media are separate

A phone call over IP is two separate conversations. **SIP** (Session Initiation Protocol, defined
in Request for Comments (RFC) 3261) is the *signalling*: text messages that look a lot like HTTP
(Hypertext Transfer Protocol, the protocol of the web), used to find the other
phone, ring it, answer and hang up. SIP carries no sound. The sound travels in **RTP** (Real-time
Transport Protocol, RFC 3550): a steady stream of small UDP (User Datagram Protocol) packets, each holding a few
milliseconds of encoded voice.

SIP and RTP don't have to take the same path. In this lab SIP always goes through the PBX. Where
the RTP goes is the question of Part 4.

### Requests, responses and dialogs

A SIP **request** names a method: `REGISTER`, `INVITE`, `ACK`, `BYE`. A **response** carries a
three-digit status code, grouped like HTTP's: `1xx` provisional (`100 Trying`, `180 Ringing`),
`2xx` success (`200 OK`), `4xx` client error (`401 Unauthorized`). Every request and its responses
share a `CSeq` number and method, so you can pair them in a capture. A successful INVITE creates a
**dialog**, the lasting relationship between two phones that the `ACK` (acknowledgement) confirms and the `BYE` ends.

### Registration: the PBX's address book

A phone's number (`sip:1001@10.0.10.10`, its *address of record*) doesn't change, but the phone's
IP address can. A `REGISTER` request tells the **registrar** "you can reach 1001 at
`sip:1001@10.0.1.11:5060` for the next 300 seconds". The registrar stores that binding (Asterisk
calls it a *contact*) and uses it when someone calls 1001. The phone repeats the REGISTER before
the time runs out.

### SDP offer and answer

Before any voice flows, the two ends must agree on *where* to send RTP and *how* to encode it.
They do it with **SDP** (Session Description Protocol, RFC 8866) carried in the body of SIP
messages. The caller's INVITE holds an *offer*: "send my audio to this address and port, in one of
these codecs". The `200 OK` holds the *answer*: the other side's address and port, and the codecs
it accepts from the list (RFC 3264). Each side then sends RTP to the address the *other* side gave.

## Before you start

- `voip-reading-sip-call-flow`: the call ladder this lab captures for real.
- `basics-linux`: enough shell to run commands and write an answer into a file.

You'll need two things from the interface:

- **Terminals.** Click a node to open its shell. On `alice` and `bob`, the `phone` command drives
  the phone; on `pbx`, `asterisk -rx "<command>"` runs one Asterisk command (or `asterisk -rvvv`
  for its live console; leave it with `exit`).
- **Capture.** Pick a link and watch the packets crossing it, decoded. The **SIP** preset shows the
  signalling; **Voice** shows SIP and RTP together. Start the capture *before* the call: the
  decoder recognises RTP from the SDP it saw in the INVITE.

The `phone` command on `alice` and `bob`:

```text
phone status            registration state and calls in progress
phone call 1002         call a number at the PBX (600: echo test, 700: a greeting)
phone hangup            hang up
phone register          send a fresh REGISTER now
```

Tasks 1 and 2 ask you to find a value and write it into a file on `alice`, under `/root/answers/`.
Task 3 changes the PBX.

## Part 1 — A phone proves who it is

### The idea

Anyone can send a REGISTER saying "I'm 1001, send my calls here". If the PBX believed it, a
stranger could steal alice's calls. So the PBX challenges every REGISTER with **digest
authentication** (RFC 3261 §22, using the HTTP digest scheme of RFC 7616): it sends back a random
*nonce*, and the phone must answer with a hash of its username, password, the nonce and the
request. The password itself never crosses the wire.

### See it

First, the PBX's view. Run **Who is registered?** from the Tests panel, or:

```bash on:pbx
asterisk -rx "pjsip show contacts"
```

```text
  Contact:  1001/sip:1001@10.0.1.11:5060;ob                e8419280b5 NonQual         nan
  Contact:  1002/sip:1002@10.0.2.12:5060;ob                7cdecc7b02 NonQual         nan
```

Each line is one binding: extension `1001` can be reached at `10.0.1.11`, port 5060. (`NonQual`
means the PBX isn't sending its own keep-alive checks to the phone; nothing here asks it to.)

Now watch a registration happen. Open **Capture** on the `alice`–`r1` link with the **SIP**
preset, then:

```bash on:alice
phone register
```

Four messages appear, all within about a millisecond:

```text
REGISTER sip:10.0.10.10        CSeq: 45430 REGISTER     alice → pbx
SIP/2.0 401 Unauthorized       CSeq: 45430 REGISTER     pbx → alice
REGISTER sip:10.0.10.10        CSeq: 45431 REGISTER     alice → pbx
SIP/2.0 200 OK                 CSeq: 45431 REGISTER     pbx → alice
```

Open the `401 Unauthorized`. Its challenge is one header (the nonce will differ):

```text
WWW-Authenticate: Digest realm="asterisk",nonce="1797051806/e710c52c2f4fb2d020b149a95f666d3d",
                  opaque="676ebd4e6b28ffac",algorithm=MD5,qop="auth"
```

**Task 1.** Write the challenge's `realm` into `/root/answers/realm` on `alice`:

```bash on:alice
echo <the realm> > /root/answers/realm
```

### What happened

The first REGISTER carried no credentials, so the PBX answered `401` with a challenge: a
**realm** (a name for the set of usernames and passwords to use, here `asterisk`, Asterisk's
default), a fresh **nonce**, and `qop="auth"`, which asks the phone to mix its own random value
(`cnonce`) and a counter (`nc`) into the hash as well (RFC 7616 §3.4).

The phone sent the same REGISTER again with the next CSeq number (45430 → 45431) and a new
header:

```text
Authorization: Digest username="1001", realm="asterisk", nonce="1797051806/e710…", uri="sip:10.0.10.10",
               response="9282a8ffaa3ac3cf9f…", …
```

The PBX computed the same hash from the password it has on file (`alice-secret`, in
`/etc/asterisk/pjsip.conf`), got the same `response`, and accepted: `200 OK`. That reply carries
the binding the PBX stored and how long it lasts:

```text
Contact: <sip:1001@10.0.1.11:5060;ob>;expires=299
```

The phone asked for 300 seconds (its `Expires: 300` header), and the PBX's reply gives the time
left on the binding. Before it runs out, the phone registers again, challenge and all.

## Part 2 — A call, from INVITE to BYE

### The idea

Calling is a three-way handshake: the caller sends **INVITE**, the callee eventually answers
**200 OK**, and the caller confirms with **ACK**. Hanging up is a **BYE** and its `200 OK`. A PBX
is a *back-to-back user agent* (B2BUA): it doesn't pass the INVITE along. It answers alice's call
itself, then places a second, separate call to bob, and joins the two. You'll see two dialogs,
each with its own Call-ID and CSeq numbers.

### See it

Capture on the `pbx`–`r1` link with the **SIP** preset (this link sees both legs), then
run **alice calls bob for 5 seconds**, or:

```bash on:alice
phone call 1002
```

```bash on:alice
phone hangup
```

The capture, trimmed to one line per message (times in seconds from the first message):

```text
0.0000  alice → pbx    INVITE sip:1002@10.0.10.10             CSeq 7383
0.0005  pbx → alice    401 Unauthorized                        CSeq 7383
0.0006  alice → pbx    ACK                                     CSeq 7383
0.0007  alice → pbx    INVITE sip:1002@10.0.10.10             CSeq 7384
0.0013  pbx → alice    100 Trying                              CSeq 7384
0.0035  pbx → bob      INVITE sip:1002@10.0.2.12:5060;ob      CSeq 25763
0.0042  bob → pbx      100 Trying                              CSeq 25763
0.0046  bob → pbx      200 OK                                  CSeq 25763
0.0052  pbx → bob      ACK                                     CSeq 25763
0.0057  pbx → alice    200 OK                                  CSeq 7384
0.0059  alice → pbx    ACK                                     CSeq 7384
7.0015  alice → pbx    BYE                                     CSeq 7385
7.0018  pbx → alice    200 OK                                  CSeq 7385
7.0025  pbx → bob      BYE                                     CSeq 25764
7.0026  bob → pbx      200 OK                                  CSeq 25764
```

**Predict:** why is there no `180 Ringing` from bob?

### What happened

- **The INVITE is challenged too.** The PBX won't place a call for just anyone, so alice's first
  INVITE gets the same `401` as her REGISTER did. Alice acknowledges the failed INVITE (every
  final response to an INVITE gets an ACK, RFC 3261 §17.1.1.3) and sends it again with
  credentials, CSeq 7384.
- **`100 Trying` is hop-by-hop.** The PBX sends it at once to tell alice "got it, stop
  retransmitting". It means nothing about bob yet.
- **The PBX places its own call.** Its INVITE to bob goes to the address in bob's registration,
  `10.0.2.12:5060`, with new CSeq numbers (25763) and a new Call-ID. That's the B2BUA at work: two
  dialogs, alice–PBX and PBX–bob.
- **No ringing.** bob's phone is set to answer at once (`--auto-answer 200` in its
  `/etc/pyite/phone.cfg`), so it goes straight from `100 Trying` to `200 OK`. A real desk phone
  would send `180 Ringing` and wait for a person.
- **Only then does alice get her 200 OK.** The PBX answers alice once bob has answered it. Both
  dialogs are up about 5 milliseconds after the authenticated INVITE.
- **Hanging up mirrors it.** alice's BYE ends her dialog; the PBX ends its dialog with bob.

Those times are short because nothing here is slow: no person picking up, no wide-area links.

## Part 3 — Offer, answer and the voice packets

### The idea

The INVITE and the `200 OK` each carried an SDP body. Read together, they tell you exactly which
addresses and ports the RTP will use, and in which codec, before a single voice packet is sent.

### See it

In the same capture, open alice's authenticated INVITE (CSeq 7384) and find its message body.
The parts that matter (your ports may differ):

```text
c=IN IP4 10.0.1.11
m=audio 4000 RTP/AVP 0 96 97 98 3 99 8 9 120 121 122
a=rtpmap:0 PCMU/8000
a=rtpmap:8 PCMA/8000
a=rtpmap:9 G722/8000
a=rtpmap:120 telephone-event/8000
```

The PBX's answer, in its `200 OK` to alice:

```text
c=IN IP4 10.0.10.10
m=audio 10052 RTP/AVP 0 120
a=rtpmap:0 PCMU/8000
a=ptime:20
```

**Predict:** to which address and port will alice send her voice? From which address and port
will she receive bob's?

Now capture on the `alice`–`r1` link with the **Voice** preset, call bob again, and open one RTP
packet.

**Task 2.** Write the `Length` field of one voice packet's UDP header into
`/root/answers/rtp-udp-length` on `alice`:

```bash on:alice
echo <the UDP length> > /root/answers/rtp-udp-length
```

### What happened

**The offer** (`m=` line) says: "send my audio to `10.0.1.11` port 4000, as RTP, in any of these
payload types". Payload type 0 is PCMU (PCM mu-law: G.711 pulse code modulation) at 8000 samples per second, a static number
fixed by RFC 3551. The numbers 96 and up are *dynamic*: their meaning is set by the `rtpmap` lines
in this SDP. alice offered eleven formats: voice codecs, plus `telephone-event` for sending keypad
digits (RFC 4733).

**The answer** picked one codec, PCMU, because the PBX allows only that for these phones
(`allow=ulaw` in `pjsip.conf`), and gave the PBX's own address: `10.0.10.10` port 10052. So alice
sends her voice *to the PBX*, and receives bob's voice *from the PBX*. The PBX's INVITE to bob
offered `10.0.10.10` port 10098, and bob answered with `10.0.2.12` port 4000. The PBX holds both
legs.

**The packet.** `a=ptime:20` asks for 20 ms of sound per packet. G.711 sends 8000 samples a
second, one byte each (64 kbit/s), so 20 ms is 160 bytes of voice. Add the 12-byte RTP header and
the 8-byte UDP header:

```text
UDP header   8 bytes
RTP header  12 bytes
G.711 voice 160 bytes  (20 ms × 8000 samples/s × 1 byte)
UDP Length  180 bytes
```

That's 50 packets a second in each direction. Measured over a 7-second call in this lab, the
packets arrived on average 20.00 ms apart, with no loss. The Ethernet frame is 214 bytes: 180 plus
20 bytes of IPv4 header and 14 of Ethernet.

## Part 4 — Which way does the voice go?

### The idea

Signalling has to go through the PBX: it holds the registrations and the dial plan. Voice doesn't.
Right now the PBX put *its own* address in both SDP answers, so every voice packet goes alice → PBX
→ bob. Asterisk relays them in its `native_rtp` bridge, forwarding packets between the two legs
without decoding them, but each one still crosses the server LAN twice.

Asterisk can step out of the way. With `direct_media=yes`, once both legs are answered it sends
each phone a new INVITE, a *re-INVITE*, whose SDP points at the *other phone*. The voice then
flows phone to phone while SIP stays with the PBX.

### See it

Both phones use `direct_media=no` today:

```bash on:pbx
asterisk -rx "pjsip show endpoint 1001" | grep " direct_media "
```

Capture on the `alice`–`r1` link with the **Voice** preset, call bob, and look at the RTP addresses.
Every packet is to or from `10.0.10.10`. Hang up.

**Task 3.** Let the phones send their voice to each other directly. On `pbx`, set
`direct_media=yes` for both phones and reload Asterisk's SIP stack:

```bash on:pbx
sed -i 's/^direct_media=no/direct_media=yes/' /etc/asterisk/pjsip.conf
asterisk -rx "module reload res_pjsip.so"
```

**Predict:** with the capture still running on the `alice`–`r1` link, what changes when alice
calls bob? Which SIP messages will be new?

Call bob again and watch both the SIP and the RTP. Run **Which bridge is the PBX using?** while
the call is up.

### What happened

The call starts exactly as before: the same INVITE, 401, 100, 200 and ACK on both legs, with the
PBX's own address in the SDP. Then, half a millisecond after the last ACK, the PBX sends two more
INVITEs on the dialogs that already exist:

```text
0.0055  pbx → alice    INVITE sip:1001@10.0.1.11:5060;ob   SDP: c=IN IP4 10.0.2.12  m=audio 4006
0.0056  pbx → bob      INVITE sip:10.0.2.12:5060           SDP: c=IN IP4 10.0.1.11  m=audio 4006
0.0059  alice → pbx    200 OK
0.0060  bob → pbx      200 OK
```

Each re-INVITE hands one phone the other phone's address. From then on, on the `alice`–`r1` link,
RTP runs between `10.0.1.11` and `10.0.2.12` directly. In the call measured for this lab, about
400 packets went each way phone to phone, and the PBX saw none of them until the hangup.

The hangup has one new step too. Before ending bob's dialog, the PBX sends bob a re-INVITE that
points his media back at the PBX, and only then the BYE.

The bridge type in `bridge show all` still reads `native_rtp`: in Asterisk that one bridge
technology covers both cases, relaying packets locally or, with direct media, asking the phones to
send them to each other.

Why isn't direct media always on? Anything the PBX does *to* the voice needs the voice: recording a
call, playing music on hold, conferencing, converting between codecs, or relaying for a phone
behind NAT (network address translation) whose address the other side can't reach. With direct media the PBX can no longer see
or touch the audio: in the measured call, not one voice packet reached it.

## Implementation notes

- The phones are `pjsua`, the command-line phone from pjproject 2.14, built without sound devices.
  `phone` writes pjsua's own command-line interface (CLI) commands (`call new`, `call hangup_all`, `acc reg`) to it; run
  `phone cli "?"` for the full list. pjsua's settings are in `/etc/pyite/phone.cfg`.
- The PBX's whole configuration is four files in `/etc/asterisk`: `pjsip.conf` (transport, phones,
  passwords), `extensions.conf` (the dial plan: 1001, 1002, 600 echo test, 700 greeting),
  `rtp.conf` (RTP ports 10000–10099) and `modules.conf`. Asterisk's own log is
  `/var/log/asterisk/messages`.
- The phones offer only UDP for SIP (`--no-tcp`): RFC 3261 §18.1.1 lets a phone switch to TCP
  (Transmission Control Protocol) for a large request, and the PBX here listens on UDP only.
- Timings in this workbook were measured in this lab. Yours will be close, not identical.

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check voip-sip-registration-and-first-call
```

## Further consideration

1. The registration lasts 300 seconds. What happens to calls for alice if her phone's address
   changes one minute after it registered? What could shorten that gap?
2. The MD5 (Message Digest 5) digest stops the password crossing the wire, but SIP here is plain UDP. What can someone
   on alice's LAN still see and do? Which reading in this module covers the fix?
3. With direct media on, the PBX can't record calls. Name two other features that break, and why.
4. alice offered eleven formats and the PBX accepted one. What would happen if the PBX allowed
   only `alaw` (payload type 8), and alice hadn't offered it?

## Reference

- [RFC 3261](https://www.rfc-editor.org/rfc/rfc3261): SIP: REGISTER (§10), INVITE and dialogs (§12–13), ACK for non-2xx responses (§17.1.1.3), UDP and TCP choice (§18.1.1), digest authentication (§22) (Parts 1, 2)
- [RFC 7616](https://www.rfc-editor.org/rfc/rfc7616): HTTP digest access authentication: realm, nonce, qop (Part 1)
- [RFC 8866](https://www.rfc-editor.org/rfc/rfc8866): SDP: `c=`, `m=`, `a=rtpmap`, `a=ptime` (Part 3)
- [RFC 3264](https://www.rfc-editor.org/rfc/rfc3264): the offer/answer model with SDP (Parts 3, 4)
- [RFC 3550](https://www.rfc-editor.org/rfc/rfc3550): RTP, the 12-byte fixed header (Part 3)
- [RFC 3551](https://www.rfc-editor.org/rfc/rfc3551): RTP audio profile: static payload types 0 (PCMU) and 8 (PCMA), 20 ms packets (Part 3)
- [ITU-T G.711](https://www.itu.int/rec/T-REC-G.711): pulse code modulation of voice: 8000 samples/s, 8 bits each (Part 3)
- [RFC 4733](https://www.rfc-editor.org/rfc/rfc4733): RTP payload for DTMF digits (`telephone-event`) (Part 3)
- [Asterisk documentation: res_pjsip configuration](https://docs.asterisk.org/Latest_API/API_Documentation/Module_Configuration/res_pjsip/): `direct_media`, `allow`, `rtp_symmetric` (Part 4)
- [pjsua source and usage](https://github.com/pjsip/pjproject/tree/master/pjsip-apps/src/pjsua): the phone application the `phone` command drives (Implementation notes)
