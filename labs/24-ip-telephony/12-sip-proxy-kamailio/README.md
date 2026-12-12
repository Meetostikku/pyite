# A SIP proxy: Kamailio between the phones

## Scenario

The office has grown, and calls between desks no longer go through the PBX (Private Branch
Exchange). A **SIP (Session Initiation Protocol) proxy** now runs the phone system's address book: both phones register with
Kamailio, and Kamailio routes every call. The Asterisk PBX is still there for its services, the echo
test (600) and a greeting (700), and the proxy sends those numbers to it.

A proxy is a different animal from the PBX you met in `voip-sip-registration-and-first-call`. Your
job is to find out how: follow a call through the proxy, read what it adds to the messages, and flip
one switch that decides whether the proxy stays in the conversation once the call is answered.

| Node | Role | Addresses |
|---|---|---|
| `alice` | desk phone, extension 1001 (pjsua) | `10.0.1.11/24`, gateway `10.0.1.1` |
| `bob` | desk phone, extension 1002 (pjsua) | `10.0.2.12/24`, gateway `10.0.2.1` |
| `r1` | router (FRR) | eth1 → pbx, eth2 → alice, eth3 → bob, eth4 `10.0.20.1/24` → proxy |
| `proxy` | Kamailio 5.8: registrar and proxy | `10.0.20.20/24`, gateway `10.0.20.1` |
| `pbx` | Asterisk 20: answers 600 and 700 for calls from the proxy | `10.0.10.10/24`, gateway `10.0.10.1` |

## Concepts for this lab

`voip-reading-sip-fundamentals` and `voip-reading-sip-call-flow` explain these in depth.

### Proxy or back-to-back user agent

SIP, in Request for Comments (RFC) 3261, defines two very different things that sit in the
middle of a call:

- A **proxy** forwards requests and responses on behalf of the phones. It reads and adds a few
  headers, but the call stays one call: one Call-ID, one CSeq sequence, one dialog between the two
  phones. A proxy never answers a call itself.
- A **back-to-back user agent** (B2BUA), like the Asterisk PBX in the first lab, *ends* the incoming
  call and *places* a new one: two dialogs, two Call-IDs, and the B2BUA can change anything in
  between.

### Via: the way back

Each element that forwards a request adds a **Via** header on top, naming itself. A response
travels back by taking the top Via off at each hop and going to the next one down (RFC 3261 §8.2.6,
§16.7). Requests find their way forward by address lookup; responses retrace the request's steps
by Via alone.

### Record-Route and Route: staying in the path

Once a call is answered, the phones know each other's direct address from the `Contact` headers.
Without help, the rest of the dialog (the ACK, the acknowledgement of the answer; a re-INVITE; the BYE) goes straight from phone to
phone. A proxy that wants to see those requests adds a **Record-Route** header with its own address
to the INVITE. Both phones copy it into their *route set*, and every later request in the dialog
carries it back as a **Route** header, so it goes through the proxy first (RFC 3261 §16.6, §12.1).

### Max-Forwards

Every request carries a **Max-Forwards** count, usually starting at 70. Each proxy takes one off,
and a request that reaches zero is refused with `483 Too Many Hops`: a routing loop dies out
instead of circling forever (RFC 3261 §8.1.1.6, §16.3).

## Before you start

- `voip-sip-registration-and-first-call`: the phones, `phone`, the call ladder and how to capture.

On the proxy, `kamcmd` talks to the running Kamailio:

```text
kamcmd ul.dump brief                       the location table: who is registered
kamcmd cfg.get pyite record_route          this lab's Record-Route switch (1 on, 0 off)
kamcmd cfg.seti pyite record_route 0       change it while Kamailio runs
```

Its routing logic is short: read it with `cat /etc/kamailio/kamailio.cfg` (the `request_route`
block at the end). The proxy logs one line per request in `/var/log/kamailio.log`.

Tasks 1 and 2 ask you to write a value into a file on `alice`, under `/root/answers/`. Task 3
changes the proxy.

## Part 1 — The proxy's address book

### The idea

When a phone registers, the registrar keeps the binding: number to current address. A proxy routes a
call by looking the dialled number up in that table. Here Kamailio is both registrar and proxy.

### See it

```bash on:proxy
kamcmd ul.dump brief
```

```text
AoRs: {
	AoR: 1002
	AoR: 1001
}
```

An **AoR** (address of record) is the number a phone registered; run **Who is registered with the
proxy?** to see the full binding, with the `Contact` address and its expiry, for each one.

Read the routing logic in `/etc/kamailio/kamailio.cfg`. For a new INVITE the proxy does three
things: adds Record-Route if the switch is on, sends numbers 600–799 to the PBX, and otherwise calls
`lookup("location")`, which rewrites the request's target to the Contact the dialled phone
registered. Then `t_relay()` forwards it.

Unlike the PBX in the first lab, the proxy asks for no password: there is no `auth` call in its
script. A real proxy would challenge REGISTERs and INVITEs the same way Asterisk did.

## Part 2 — One call, passed along

### The idea

Follow one call on both sides of the proxy at once. If the proxy is just forwarding, the Call-ID and
CSeq will be the same on both sides, and the proxy's fingerprints will be a few added headers.

### See it

Open two captures with the **SIP** preset: one on the `alice`–`r1` link, one on the `bob`–`r1` link.
Then run **alice calls bob for 5 seconds**, or:

```bash on:alice
phone call 1002
```

```bash on:alice
phone hangup
```

The two captures together, one line per message, as measured in this lab:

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

```bash on:alice
echo <the Via count> > /root/answers/via-count
echo <bob's Max-Forwards> > /root/answers/max-forwards
```

### What happened

**One call, not two.** The Call-ID (`b57b7b0b-…`) and CSeq (17988) are the same on both sides. The
proxy changed the INVITE's target, the request line, from `sip:1002@10.0.20.20` (the number at the
proxy) to `sip:1002@10.0.2.12:5060;ob` (where bob registered), and forwarded the rest. Compare the
first lab, where the PBX's INVITE to bob had its own Call-ID and CSeq numbers.

**Two Vias.** The INVITE bob received carries:

```text
Via: SIP/2.0/UDP 10.0.20.20;branch=z9hG4bKaa9e.b4fefa91b1c0e407b8580b49c5c29ccb.0
Via: SIP/2.0/UDP 10.0.1.11:5060;received=10.0.1.11;rport=5060;branch=z9hG4bKPj79db1895-…
Record-Route: <sip:10.0.20.20;lr;ftag=99bb6e3d-d1bb-4acc-8a0d-88267174d6b3>
Max-Forwards: 69
```

alice's own Via is at the bottom; the proxy noted the address it really saw her at (`received`,
`rport`, RFC 3581). The proxy added its own on top. bob sends his responses to the top Via, the
proxy; the proxy removes its Via and sends the response to the next one, alice. By the time the
`200 OK` reaches alice it has a single Via again, her own.

**Max-Forwards** went from 70 to 69: one proxy, one hop.

**The 100 is the proxy's own.** Kamailio's `100 trying -- your call is important to us` comes from
its transaction layer the moment it takes charge of the INVITE, so alice stops retransmitting. bob's
`100 Trying` stops at the proxy: provisional `100` responses are never forwarded (RFC 3261 §16.7).

**The voice doesn't touch the proxy.** The SDP (Session Description Protocol) in the INVITE and
`200 OK` still carries the phones' own addresses, so RTP (Real-time Transport Protocol) goes phone
to phone. During the call measured here, every non-SIP packet ran between `10.0.1.11` and
`10.0.2.12`; none went to `10.0.20.20`.

## Part 3 — Staying in the path, or not

### The idea

The ACK and BYE above went through the proxy, even though the phones knew each other's addresses.
That's the `Record-Route` header at work. Turn it off and the proxy only sees the INVITE and its
responses; the rest of the dialog goes straight between the phones.

### See it

Look at alice's ACK and BYE in the last capture. Both are addressed to bob
(`sip:1002@10.0.2.12:5060;ob`) but were sent to `10.0.20.20`, carrying:

```text
Route: <sip:10.0.20.20;lr;ftag=99bb6e3d-d1bb-4acc-8a0d-88267174d6b3>
```

**Task 3.** Turn Record-Route off on the proxy:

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

The INVITE and its responses still go through the proxy: the INVITE because alice sends new calls
there, the responses because they follow the Via headers. But with no Record-Route there's no route
set, so alice sends the ACK and the BYE to bob's `Contact` address directly. The proxy never hears
that the call ended.

Why stay in the path, then? A proxy that only sees the INVITE can't know a call's length (no
billing), can't see a BYE to free up anything it reserved, and can't help when the phones can't
reach each other directly, for example a phone behind NAT (network address translation). A proxy
that sees nothing after the INVITE has less work to do and holds no state for the call's lifetime.

`kamcmd cfg.seti` changes the setting in the running Kamailio only. Restart Kamailio and it is back
to the value in `kamailio.cfg`.

## Part 4 — Handing calls to the PBX

### The idea

The proxy sends 600–799 to the PBX. Asterisk is still a B2BUA: it answers the echo test itself. Follow
a call that crosses both.

### See it

Capture on the `pbx`–`r1` link with the **SIP** preset and run **alice calls the PBX's echo test
(600) through the proxy**.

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

This time the proxy kept the request line, `sip:600@10.0.20.20`, and only set where to send it (the
`$du`, the destination URI (Uniform Resource Identifier), in the script). Asterisk accepts the call without a password because its
`pjsip.conf` trusts one source address, `10.0.20.20`, through an `identify` section; anyone else
calling it directly gets nothing. Asterisk answers with its own address in the `Contact`, so the ACK
and BYE are addressed to `sip:10.0.10.10:5060`, through the proxy while Record-Route is on.

## Implementation notes

- Kamailio's whole configuration is `/etc/kamailio/kamailio.cfg`. `pyite.record_route` is a custom
  setting declared at the top of that file, which `kamcmd` can change at run time
  (Kamailio's `cfg_rpc` module).
- Registrations live in memory only (`usrloc` with `db_mode` 0): a Kamailio restart forgets them
  until the phones register again, within 300 seconds.
- The phones are the same pjsua phones as in the first lab, with the proxy as their registrar.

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

- [RFC 3261](https://www.rfc-editor.org/rfc/rfc3261): SIP: Max-Forwards (§8.1.1.6, §16.3), Via and response routing (§8.2.6, §16.7, §18.2.2), Record-Route and route sets (§12.1, §16.6), loose routing (§16.12), proxies vs B2BUAs (§6) (Parts 2–4)
- [RFC 3581](https://www.rfc-editor.org/rfc/rfc3581): the `rport` parameter for symmetric response routing (Part 2)
- [Kamailio documentation](https://www.kamailio.org/docs/modules/5.8.x/): the `registrar`, `usrloc`, `rr`, `tm` and `cfg_rpc` modules (Parts 1, 3, implementation notes)
- [Asterisk documentation: res_pjsip configuration](https://docs.asterisk.org/Latest_API/API_Documentation/Module_Configuration/res_pjsip/): `identify` sections that match by source address (Part 4)
