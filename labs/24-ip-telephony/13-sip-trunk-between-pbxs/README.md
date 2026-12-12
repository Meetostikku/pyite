# A SIP trunk between two PBXs

## Scenario

The company has opened a second office. Each office has its own Asterisk PBX (Private Branch
Exchange) and its own numbers: office A's phones are 1XXX, office B's are 2XXX. Today a phone can
only call phones in its own office. Your job is to join the two phone systems with a **SIP trunk**
(SIP is the Session Initiation Protocol), so that alice (1001, office A) and bob (2001, office B)
can call each other, and then to stop the trunk from trusting anyone who merely sends from the
right address.

Office A's side of the trunk is already set up. Office B's is not quite.

| Node | Role | Addresses |
|---|---|---|
| `alice` | office A desk phone, 1001 (pjsua) | `10.0.1.11/24`, gateway `10.0.1.1` |
| `pbx-a` | office A's Asterisk 20 | `10.0.10.10/24`, gateway `10.0.10.1` |
| `r1` | router between the offices (FRR) | eth1 → pbx-a, eth2 → alice, eth3 → pbx-b, eth4 → bob |
| `pbx-b` | office B's Asterisk 20 | `10.0.20.10/24`, gateway `10.0.20.1` |
| `bob` | office B desk phone, 2001 (pjsua) | `10.0.2.12/24`, gateway `10.0.2.1` |

## Concepts for this lab

`voip-reading-sip-fundamentals` and `voip-reading-sip-call-flow` explain these in depth.

### A trunk

A phone is a SIP endpoint that registers: it tells its PBX where it is, and the PBX can reach it only
because of that registration. A **trunk** is a SIP connection between two systems, here two PBXs,
or a PBX and a phone carrier. Neither side registers as a phone would. Each side is configured with
the other's address and sends calls straight there. In Asterisk, a trunk is one more `endpoint` in
`pjsip.conf`, with a fixed `contact` in its `aor` section instead of a registered one.

### The dial plan decides

An Asterisk PBX picks where each call goes by the dialled number, using patterns in
`extensions.conf`: `_1XXX` matches any four-digit number that starts with 1 (`X` is any digit 0–9).
Each pattern's `Dial()` names the destination: `PJSIP/1001` is a registered phone, and
`PJSIP/2001@office-b` means "call 2001 through the endpoint `office-b`", the trunk. A number that
matches no pattern in the caller's context is refused with `404 Not Found`.

A PBX also decides what to *accept* from the trunk. Calls arriving over it land in a separate
context, `from-trunk`, which only reaches this office's own phones: the other office can't use your
trunk to call a third place.

### Two PBXs, three dialogs

Asterisk is a back-to-back user agent (B2BUA, Request for Comments (RFC) 3261 §6): it ends each incoming call and places a
new one. A call that crosses two of them is three separate SIP dialogs, each with its own Call-ID:
alice to pbx-a, pbx-a to pbx-b, pbx-b to bob (RFC 7092 describes the kinds of B2BUA).

### Who is calling?

A PBX has to recognise a request as coming from the trunk before it applies the trunk's settings.
Asterisk's `identify` section does this by source address: anything from `10.0.20.10` is the
`office-b` endpoint. That alone is trust by address. Adding `auth=` to the endpoint makes Asterisk
also challenge the trunk's INVITEs with digest authentication (RFC 3261 §22), as it already does for
the phones; the calling side answers with the username and password in its `outbound_auth`.

## Before you start

- `voip-sip-registration-and-first-call`: the phones, `phone`, digest authentication and the call ladder.

On either PBX, `asterisk -rx "<command>"` runs one Asterisk command:

```text
asterisk -rx "pjsip show contacts"               registered phones, and the trunk's fixed contact
asterisk -rx "pjsip show endpoint office-a"      one endpoint's settings (on pbx-b)
asterisk -rx "dialplan show office"              the [office] context of extensions.conf
asterisk -rx "dialplan reload"                   reread extensions.conf
asterisk -rx "module reload res_pjsip.so"        reread pjsip.conf
```

The PBXs' configuration is in `/etc/asterisk/pjsip.conf` and `/etc/asterisk/extensions.conf`; edit
them with `vi`.

Task 1 asks you to write a value into a file on `alice`, under `/root/answers/`.

## Part 1 — One call, three dialogs

### The idea

Office A already sends 2XXX over the trunk, and office B accepts calls from it for its own phones.
So alice can call bob. Follow the call across all three links.

### See it

On pbx-a, look at the trunk:

```bash on:pbx-a
asterisk -rx "pjsip show contacts"
```

```text
  Contact:  1001/sip:1001@10.0.1.11:5060;ob                e8419280b5 NonQual         nan
  Contact:  office-b/sip:10.0.20.10:5060                   f08f083f84 NonQual         nan
```

alice's contact came from her registration; `office-b`'s is the fixed address in `pjsip.conf`.

Open three captures with the **SIP** preset: on the `alice`–`r1`, `pbx-a`–`r1` and `bob`–`r1` links.
(The `pbx-b`–`r1` link carries the same trunk messages as `pbx-a`'s, plus bob's leg.) Then run
**alice calls bob (2001) for 5 seconds**, or:

```bash on:alice
phone call 2001
```

```bash on:alice
phone hangup
```

**Task 1.** How many different Call-IDs does this one call use? Write the number into
`/root/answers/call-ids` on `alice`.

```bash on:alice
echo <the number> > /root/answers/call-ids
```

### What happened

The INVITEs and their answers, from a run of this lab (times in seconds, Call-IDs shortened):

```text
0.0000  alice → pbx-a   INVITE sip:2001@10.0.10.10              Call-ID 3c67bb1b-…
0.0006  pbx-a → alice   401 Unauthorized
          (alice sends the INVITE again, with her password digest)
0.0015  pbx-a → alice   100 Trying
0.0040  pbx-a → pbx-b   INVITE sip:2001@10.0.20.10:5060         Call-ID IVE7Wk4e…
0.0045  pbx-b → pbx-a   100 Trying
0.0060  pbx-b → bob     INVITE sip:2001@10.0.2.12:5060;ob       Call-ID 2dQy3h1U…
0.0071  bob → pbx-b     200 OK
0.0079  pbx-b → pbx-a   200 OK
0.0088  pbx-a → alice   200 OK
0.0091  alice → pbx-a   ACK
6.0004  alice → pbx-a   BYE                                     Call-ID 3c67bb1b-…
6.0013  pbx-a → pbx-b   BYE                                     Call-ID IVE7Wk4e…
6.0022  pbx-b → bob     BYE                                     Call-ID 2dQy3h1U…
```

Three Call-IDs: three dialogs, one per leg. Each PBX answered the leg in front of it only once the
leg behind it was answered, and each BYE went one leg at a time.

The INVITE on the trunk is pbx-a's own request, not alice's:

```text
From: "Alice" <sip:1001@10.0.10.10>;tag=wFradkCPptHtTQOnZnS0dGgtx2LE2dQy
To: <sip:2001@10.0.20.10>
Contact: <sip:asterisk@10.0.10.10:5060>
User-Agent: PYITE-PBX-A
```

pbx-a passed on alice's name and number as caller ID, but the `Contact` is pbx-a itself: bob's
side never learns alice's address.

The PBXs were told to keep the media too (`direct_media=no`). Counting the non-SIP packets in this
call, each of the six one-way legs carried about 600 RTP (Real-time Transport Protocol) packets:
alice ↔ pbx-a, pbx-a ↔ pbx-b, pbx-b ↔ bob. Every packet of voice crosses both PBXs.

## Part 2 — The missing route

### The idea

Now the other direction. Office B's dial plan is meant to mirror office A's.

### See it

**Predict:** what will bob hear, and what SIP response explains it?

```bash on:bob
phone call 1001
```

From a run of this lab:

```text
bob → pbx-b   INVITE sip:1001@10.0.20.10
pbx-b → bob   401 Unauthorized
     (bob sends the INVITE again, with his password digest)
pbx-b → bob   404 Not Found
```

bob authenticated fine; pbx-b then had nowhere to send 1001. Compare the two offices' `[office]`
contexts:

```bash on:pbx-a
asterisk -rx "dialplan show office"
```

```bash on:pbx-b
asterisk -rx "dialplan show office"
```

**Task 2.** Give office B a route for office A's numbers, so bob can call alice. Edit
`/etc/asterisk/extensions.conf` on `pbx-b`, then reload the dial plan:

```bash on:pbx-b
asterisk -rx "dialplan reload"
```

### What happened

With the route in place, the same call goes pbx-b → pbx-a (`INVITE sip:1001@10.0.10.10:5060`) and
on to alice. pbx-a accepted it without a password: its `identify` section recognised `10.0.20.10`
as `office-b`, and that endpoint has no `auth`. Anyone who can send from that address gets the same
trust.

## Part 3 — A trunk that asks for a password

### The idea

Office B now wants the trunk to prove who it is. pbx-b will challenge INVITEs from office A just as
it challenges bob, and pbx-a will answer with a shared username and password.

### See it

**Task 3.** On `pbx-b`, add an auth section for the trunk and point the `office-a` endpoint at it:

```text
[office-a-auth]
type=auth
auth_type=userpass
username=office-a
password=trunk-secret
```

and `auth=office-a-auth` in the `[office-a]` section that has `type=endpoint`. Reload:

```bash on:pbx-b
asterisk -rx "module reload res_pjsip.so"
```

**Predict:** alice calls bob now. What does she get?

```bash on:alice
phone call 2001
```

Then do the other half on `pbx-a`: an auth section with the same username and password (call it
`office-b-auth`), and `outbound_auth=office-b-auth` in its `[office-b]` endpoint. Reload `res_pjsip`
on pbx-a and call again.

### What happened

With the challenge on pbx-b but no credentials on pbx-a, from a run of this lab:

```text
alice → pbx-a   INVITE sip:2001@10.0.10.10
pbx-a → alice   401 Unauthorized                (alice authenticates, as always)
pbx-a → pbx-b   INVITE sip:2001@10.0.20.10:5060
pbx-b → pbx-a   401 Unauthorized
pbx-a → pbx-b   ACK
pbx-a → alice   403 Forbidden
```

pbx-a had nothing to answer the challenge with, so it gave up on the trunk leg and refused alice's
call with `403 Forbidden`. alice never learns why.

With `outbound_auth` on pbx-a, pbx-a answers the challenge and the call goes through. The trunk's
retried INVITE carries:

```text
Authorization: Digest username="office-a", realm="asterisk",
  nonce="1797054468/b89b90fda9c9a17e5c9ad3eaafd31d4c", uri="sip:2001@10.0.20.10:5060",
  response="81383dc1b8ec27b72bfb7e92fbfa45cd", algorithm=MD5, qop=auth, nc=00000001, …
```

As with a phone, the password itself never crosses the network: the `response` is a hash of it
together with the `nonce` pbx-b chose. pbx-b still uses the source address to decide the request
is the trunk's (the `identify`); now it also checks the trunk knows the secret.

## Implementation notes

- Each PBX is configured by the shell script that started its node; the same `pjsip.conf` endpoint
  type serves phones and the trunk. The trunk endpoints use `direct_media=no`, so each PBX stays in
  the media path.
- The trunk runs over plain UDP (User Datagram Protocol) between private addresses. A trunk to a
  carrier over the internet would normally use TLS (Transport Layer Security) for signalling and
  SRTP (Secure RTP) for media; this lab does neither.

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check voip-sip-trunk-between-pbxs
```

## Further consideration

1. In Part 3, pbx-a told alice `403 Forbidden`, not `401`. Why would passing on pbx-b's 401 to alice
   be wrong?
2. Office B's `from-trunk` context only reaches 2XXX. What could office A do with the trunk if it
   reached a carrier line instead?
3. Both PBXs keep the media. What would change in the RTP counts with `direct_media=yes` on both
   trunk endpoints, and what might stop it working between real offices?
4. A third office opens with numbers 3XXX. What do pbx-a and pbx-b each need?

## Reference

- [RFC 3261](https://www.rfc-editor.org/rfc/rfc3261): SIP: user agents and B2BUAs (§6), dialogs and Call-ID (§12), 401/403/404 (§21.4), digest authentication (§22) (Parts 1–3)
- [RFC 7092](https://www.rfc-editor.org/rfc/rfc7092): A Taxonomy of SIP Back-to-Back User Agents (Part 1)
- [Asterisk documentation: res_pjsip configuration](https://docs.asterisk.org/Latest_API/API_Documentation/Module_Configuration/res_pjsip/): `endpoint`, `aor` with `contact`, `identify` with `match`, `auth` and `outbound_auth` (Parts 1–3)
- [Asterisk documentation: pattern matching in the dialplan](https://docs.asterisk.org/Configuration/Dialplan/Pattern-Matching/): `_` patterns and `X` (Part 2)
