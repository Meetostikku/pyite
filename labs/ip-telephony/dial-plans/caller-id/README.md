# Caller identity on a trunk: P-Asserted-Identity and privacy

## Introduction

**Where we are.** This series, *Dial plans, E.164, trunk failover and caller identity*, follows an
office PBX (private branch exchange) with trunks to two carriers. `voip-dial-plans-e164` rewrote
every number into E.164 form, and `voip-dial-plans-trunk-failover` made calls fall back to the
second carrier. The last question is who the carrier is told is calling.

**The problem.** In the Session Initiation Protocol (SIP), the caller's own phone writes the `From`
header, so it proves nothing. A phone network still has to offer caller ID, let callers withhold
their number, and trace calls when it must. It needs an identity that the network itself vouches
for, passed only to servers that can be trusted with it.

**Where it came from.** That identity is the `P-Asserted-Identity` header of RFC 3325 (Request for
Comments 3325), from November 2002; who wrote it is in `voip-reading-pbx-trunks-and-numbering`. The
Concepts section tells why it was written and where its authors said it should not be used.

**Where this lab fits.** It is the last of three labs in the dial-plans series of the Internet
Protocol (IP) telephony module, after `voip-dial-plans-trunk-failover`. The secure series comes
next, from `voip-secure-tls`. The reading `voip-reading-pbx-trunks-and-numbering` covers caller ID
in more depth.

## Before you start

- `voip-dial-plans-trunk-failover`: the two trunks, the E.164 routes and the failover, which this lab
  starts from.
- `voip-reading-pbx-trunks-and-numbering` explains private branch exchanges (PBXs), trunks and
  caller ID in more depth.

The commands you'll use most:

```text
asterisk -rx "pjsip show endpoint carrier-a"            an endpoint's settings, one per line (on pbx)
asterisk -rx "module reload res_pjsip.so"               reread pjsip.conf after an edit
asterisk -rx "dialplan reload"                          reread extensions.conf after an edit
grep 'identity' /var/log/asterisk/messages | tail -n 1  what a carrier was told about the last call
```

- `asterisk -rx "<command>"` runs one command in the running Asterisk and prints its answer.
- `pjsip show endpoint` prints every setting of an endpoint. Add `| grep send_pai` to keep one line.
- Each carrier logs one `identity` line per call it takes (see **What's real here**).

## Scenario

Every outside call now leaves the office as an E.164 number, and fails over between the two
carriers. But who is calling? Today the carriers learn that only from the SIP (Session Initiation
Protocol) `From` header, which the caller's own phone wrote.

The office has a contract with **carrier-a**: carrier-a is part of its trusted network. **carrier-b**
is just a carrier the office pays per call. In this lab you:

1. make the PBX **assert** the caller's identity on its trunks, in a header the network vouches for;
2. let alice **withhold** her number by dialing `141` first, while the trusted carrier still learns
   who called;
3. see the untrusted carrier get an anonymous call and nothing more.

| Node | Role | Addresses |
|---|---|---|
| `alice` | desk phone, 1001 (pjsua) | `10.0.1.11/24`, gateway `10.0.1.1` |
| `bob` | desk phone, 1002 (pjsua) | `10.0.2.12/24`, gateway `10.0.2.1` |
| `pbx` | the office's Asterisk 20 | `10.0.10.10/24`, gateway `10.0.10.1` |
| `r1` | the office router (FRR) | eth1 → pbx, eth2 → alice, eth3 → bob, eth4 → carrier-a, eth5 → carrier-b |
| `carrier-a` | United Kingdom (UK) carrier, trusted by the office | `198.51.100.10/24` |
| `carrier-b` | international carrier, not trusted | `203.0.113.10/24` |

### What's real here

The headers are real: Asterisk writes them, and they cross the trunk links
as you capture them. The carriers are stand-ins, each another Asterisk.

- Each carrier's dial plan logs one line per call it takes, with the headers as they arrived and
  the caller ID its Asterisk took from them:
  `identity - From … | PAI … | Privacy … | caller … pres …`. An empty field means the header was
  not in the INVITE. A real carrier keeps such details in its own records.
- "Trusted" here is two settings, one on each side of a trunk. Between real networks, trust is a
  written agreement first, and the settings only follow it.

## Concepts for this lab

### Two names for one caller: From and P-Asserted-Identity

Every SIP request has a `From` header: who the request is from, as the sender says. A phone writes
its own `From`, so anyone can write anything there. A carrier that bills, traces or blocks calls by
`From` alone is trusting the caller's word.

RFC (Request for Comments) 3325 adds a second header for networks that trust each other:
**P-Asserted-Identity** (PAI). A SIP server that has checked who the caller is, for example by their
registration password, writes the caller's identity there. RFC 3325's own example:

```text
P-Asserted-Identity: "Cullen Jennings" <sip:fluffy@cisco.com>
```

The value is one name and one address (§9.1). The office PBX knows alice is 1001, because her phone
registered with 1001's password. So it can assert her.

### A trust domain

RFC 3325 calls the set of servers that trust each other a **Trust Domain**. They all follow the same
rules, which it calls **Spec(T)** (§11). Inside the domain, a PAI means "we checked". Outside, it
means nothing, and might leak something the caller wanted kept private.

So a server must decide, for each next hop, whether that hop is inside (§5). If it trusts the node,
it keeps the PAI. If not, it looks at the `Privacy` header first.

**Why P-Asserted-Identity exists.** RFC 3325 was written for providers running phone service over
SIP. Those networks had to offer caller ID, caller ID blocking and call trace, to meet basic
regulatory and public-safety needs. Plain SIP could do each alone, but not some combinations.

A caller who hides in the From can't be identified, and masking the identity at the phone stops call
trace from working in the Public Switched Telephone Network (PSTN). The answer is an identity
asserted by the network, through what the RFC calls "a very limited, simple mechanism" ([RFC 3325
§3](https://www.rfc-editor.org/rfc/rfc3325.html#section-3)).

The authors are frank about its limits. The asserted identity isn't
cryptographically signed, so outside a trust domain that meets the rules it can be forged, replayed
or falsified. It also doesn't say *which* server asserted it. So RFC 3325 is not meant for use
between domains or across the Internet at large. Its example deployment is a closed network that
emulates a traditional circuit-switched phone network ([RFC 3325 §1](https://www.rfc-editor.org/rfc/rfc3325.html#section-1)).

### Withholding: the anonymous From and Privacy: id

RFC 3323 is SIP's privacy mechanism. A caller who doesn't want to be known gets a `From` that names
nobody. Its recommended form (§4.1.1.3) is:

```text
From: "Anonymous" <sip:anonymous@anonymous.invalid>;tag=1928301774
```

`anonymous.invalid` uses the `invalid` top-level domain, which never resolves. The `tag` still has to
be unique, as on any `From`.

The `Privacy` header asks the network for privacy. RFC 3325 adds its value `id` (§7): "keep my
asserted identity private". When `Privacy: id` is present, a server **must remove** the PAI before it
sends the request to a node outside the trust domain. Inside, the PAI travels on, so the trusted
network still knows who called (for tracing or emergency services), but must not show it.

### What Asterisk does with them

Each trunk is an endpoint in `pjsip.conf`, the file of Asterisk's SIP driver. Three of its settings
decide what happens, all off by default (Asterisk's res_pjsip documentation):

| Setting | On the | Meaning |
|---|---|---|
| `send_pai` | sender | send a P-Asserted-Identity header to this endpoint |
| `trust_id_outbound` | sender | send *private* identity to this endpoint too. With `no`, a withheld caller's PAI isn't sent |
| `trust_id_inbound` | receiver | accept the identity in PAI (and `Privacy`) from this endpoint. With `no`, ignore them |

And in the dial plan, `CALLERID(pres)` sets a call's **presentation**, whether its caller ID may be
shown. Its values pair "allowed" or "prohibited" with a screening note: `allowed_not_screened`,
`prohib_not_screened`, plain `prohib`, and so on (Asterisk's CALLERID documentation). Any
`prohib…` value counts as private.

In the UK, `141` dialed before a number withholds your number for that one call (BT's help page).
This lab builds the same thing: `141` in front of a number sets the presentation to `prohib`, then
dials the rest.

## Part 1 — Asserting who calls

### The idea

Today the PBX sends carrier-a a `From` with alice's name and number, and nothing else. carrier-a can't
tell whether the PBX checked it. With `send_pai=yes` on a trunk, the PBX adds a PAI with the identity
it vouches for: the one configured for alice's endpoint, `"Alice" <1001>`.

Both trunks share the template `[trunk](!)` in `/etc/asterisk/pjsip.conf` on `pbx`. The `(!)` makes it
a template, and `[carrier-a](trunk)` copies its lines. So one line in the template reaches both
carriers.

**Task 1.** On `pbx`, add the line `send_pai=yes` under `[trunk](!)` in `/etc/asterisk/pjsip.conf`, then
reload res_pjsip and look at the setting:

```bash on:pbx
asterisk -rx "module reload res_pjsip.so"
```

```bash on:pbx
asterisk -rx "pjsip show endpoint carrier-a" | grep -E "send_pai|trust_id"
```

### See it

**Predict:** alice calls `020 7946 0123`. What will the PAI say, and how will it differ from the
`From`?

```show
title: The identity headers on carrier-a's trunk, live
text: Press ▶ Live, then run alice calls 020 7946 0123 for 3 seconds. Open the INVITE and find From and P-Asserted-Identity.
live:
  link: carrier-a:eth1
  filter: SIP
  match: INVITE
```

Capture with the **SIP** preset on the `carrier-a`–`r1` link and call from alice (`phone call <number>`
dials):

```bash on:alice
phone call 02079460123
```

Hang up with `phone hangup`. Then read what carrier-a logged:

```bash on:carrier-a
grep 'identity' /var/log/asterisk/messages | tail -n 1
```

### What happened

Before Task 1, from a run of this lab, carrier-a's line read (the log's date, thread and call
prefix, and most of the `From` tag, are cut here):

```text
carrier-a: identity - From "Alice" <sip:1001@10.0.10.10>;tag=3QmiN-F3… | PAI  | Privacy  | caller "Alice" <1001> pres allowed_not_screened
```

After Task 1:

```text
carrier-a: identity - From "Alice" <sip:1001@10.0.10.10>;tag=PTaC.7RV… | PAI "Alice" <sip:1001@10.0.10.10> | Privacy  | caller "Alice" <1001> pres allowed_not_screened
```

On the wire, the same INVITE as it reached carrier-a (its request line and the identity headers,
from `tcpdump -A` on carrier-a's eth1):

```text
INVITE sip:+442079460123@198.51.100.10:5060 SIP/2.0
From: "Alice" <sip:1001@10.0.10.10>;tag=PTaC.7RVmyVml8ZzkOVVw77ZITWUZP17
To: <sip:+442079460123@198.51.100.10>
Contact: <sip:asterisk@10.0.10.10:5060>
P-Asserted-Identity: "Alice" <sip:1001@10.0.10.10>
```

Before Task 1, the INVITE had the same lines except the last one.

| Field | Means |
|---|---|
| `From "Alice" <sip:1001@10.0.10.10>;tag=…` | the `From` header: name, address and the dialog tag |
| `PAI "Alice" <sip:1001@10.0.10.10>` | new: the identity the PBX asserts, one name and one address |
| `Privacy` (empty) | no `Privacy` header: nothing is withheld |
| `caller "Alice" <1001>` | carrier-a's caller ID for the call |
| `pres allowed_not_screened` | its presentation: may be shown |

The PAI repeats the `From` here. Both were written by the PBX, which places its own call to the
carrier (a back-to-back user agent). It fills both from alice's endpoint, `callerid="Alice" <1001>`
in `pjsip.conf`. alice's endpoint doesn't trust identity from her phone (`trust_id_inbound` is
`no`), so whatever her phone writes in its own `From` doesn't reach the trunk. The `Contact`
says the same: the request comes from `asterisk@10.0.10.10`, the PBX.

So why send the same thing twice? Because the two headers mean different things. The `From` is "who
this request is from", and any sender may write it. The PAI is "who we checked", and only means
something between servers that trust each other. Part 2 shows the difference: when alice withholds
her number, the `From` turns anonymous and the PAI is what still carries her.

`pjsip show endpoint carrier-a` now shows `send_pai : true`, and `trust_id_outbound : false`. carrier-b
got the same PAI on a call to `00 1 202 555 0123`, since the template covers both trunks.

```show
title: One INVITE, two names for the caller
text: Step through alice's call to carrier-a after Task 1.
simplifies: alice's 401 challenge, 100 Trying and the ACK are left out, and the From tag is cut.
simulate:
  - caption: alice dials 020 7946 0123. Her phone writes its own From, "Alice" <sip:1001@10.0.10.10>. The PBX knows it is her, because her phone registered with 1001's password.
    send:
      - path: [alice, r1, pbx]
        label: INVITE 02079460123
        color: "#1c7ed6"
        pdu: {proto: SIP INVITE, From: "\"Alice\" <sip:1001@10.0.10.10>"}
  - caption: "The PBX places its own call to carrier-a. With send_pai=yes it adds a P-Asserted-Identity: the identity it vouches for."
    send:
      - path: [pbx, r1, carrier-a]
        label: INVITE +442079460123
        color: "#1c7ed6"
        pdu: {proto: SIP INVITE, From: "\"Alice\" <sip:1001@10.0.10.10>", P-Asserted-Id: "\"Alice\" <sip:1001@10.0.10.10>"}
        new: [P-Asserted-Id]
  - caption: carrier-a logs both headers and answers. Its caller ID for the call is "Alice" <1001>, presentation allowed.
    ports: {"carrier-a:eth1": {text: PAI Alice, tone: ok}}
    send:
      - {path: [carrier-a, r1, pbx], label: 200 OK, color: "#2b8a3e"}
```

```quiz
question: "alice's phone is changed to write `From: \"Bank\" <sip:999@10.0.10.10>`. With Task 1 done, what PAI does carrier-a get?"
choices:
  - text: "\"Alice\" <sip:1001@10.0.10.10>: the PBX uses the caller ID configured for her endpoint"
    correct: true
    why: "Asterisk's documentation: with trust_id_inbound=no (alice's endpoint), the configured caller ID from pjsip.conf is always used as the endpoint's identity."
  - text: "\"Bank\" <sip:999@10.0.10.10>: the PAI copies the phone's From"
    why: "The PBX doesn't pass the phone's From on; it places its own call and fills From and PAI from alice's endpoint."
  - text: "No PAI: the PBX drops it when the phone's From looks wrong"
    why: "send_pai doesn't compare anything; it always sends the identity the PBX holds for the caller."
```

## Part 2 — Trust, and a withheld number

### The idea

A caller who dials `141` first wants her number hidden. The PBX should then do what RFC 3323 and
3325 say:

- send an anonymous `From` to every carrier;
- add `Privacy: id`;
- keep the PAI **only** for carrier-a, inside the trust domain.

That takes trust on both sides of carrier-a's trunk:

- **On the pbx,** `trust_id_outbound=yes` on `[carrier-a](trunk)`, not on the template: carrier-a may
  receive a withheld caller's identity. carrier-b keeps the default `no`.
- **On carrier-a,** `trust_id_inbound=yes` on its endpoint for the office, `[office]`: carrier-a takes
  the caller's identity from the office's PAI, and honors its `Privacy`.

And the dial plan needs the `141` route, in the `[office]` context of `/etc/asterisk/extensions.conf`
on `pbx`, before `[from-carrier]`:

```text
exten => _141.,1,Set(CALLERID(pres)=prohib)
 same => n,Goto(${EXTEN:3},1)
```

| Line | What it does |
|---|---|
| `exten => _141.,1,…` | a pattern (`_`): `141`, then one or more characters (`.`); step 1 |
| `Set(CALLERID(pres)=prohib)` | this call's presentation: prohibited, so its caller ID is private |
| `same => n,Goto(${EXTEN:3},1)` | next step: jump to the dialed number without its first 3 digits, step 1, in the same context |

So `14102079460123` becomes a call to `02079460123` with the number withheld, and takes the same
E.164 route and failover as before.

**Task 2.** Make carrier-a trusted, both ways, and add the `141` route:

1. On `pbx`, add `trust_id_outbound=yes` under `[carrier-a](trunk)` in `/etc/asterisk/pjsip.conf`.
2. On `carrier-a`, add `trust_id_inbound=yes` to the `[office]` endpoint section (the one with
   `context=from-office`) in its `/etc/asterisk/pjsip.conf`.
3. On `pbx`, add the two lines above to the `[office]` context of `/etc/asterisk/extensions.conf`.

Then reload on each node:

```bash on:pbx
asterisk -rx "module reload res_pjsip.so"; asterisk -rx "dialplan reload"
```

```bash on:carrier-a
asterisk -rx "module reload res_pjsip.so"
```

And check the route (`dialplan show <number>@<context>` shows which steps a number would run):

```bash on:pbx
asterisk -rx "dialplan show 14102079460123@office"
```

```vendors
ios-xe:
  cmd: |
    # CUBE (Cisco Unified Border Element): the dial peer to carrier-a sends P-Asserted-Identity,
    # and passes the caller's privacy request on as a Privacy header
    dial-peer voice 10 voip
     voice-class sip asserted-id pai
     voice-class sip privacy-policy passthru
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/voice/cube/ios-xe/config/ios-xe-book/m_voi-paid-ppid-priv.html
```

### What happened

From a run of this lab, after Task 2:

```text
'_141.' =>        1. Set(CALLERID(pres)=prohib)                 [extensions.conf:24]
                  2. Goto(${EXTEN:3},1)                         [extensions.conf:25]
```

The two steps of the route, and the line of `extensions.conf` each came from. The endpoints now
read, on pbx, `trust_id_outbound : true` for carrier-a and `: false` for carrier-b; on carrier-a,
`trust_id_inbound : true` for `office`.

**Predict:** alice calls `141 020 7946 0123` (carrier-a) and `141 00 1 202 555 0123` (carrier-b).
Which carrier gets which headers, and whose caller ID does each record? Part 3 makes the calls.

```show
title: Who trusts whom
text: Step through the three settings of Task 2, on each side of the two trunks.
simplifies: Only the identity settings are shown; the trunks' other settings are unchanged.
tables:
  "trust settings":
    columns: [where, setting, value]
    rows: [["pbx → carrier-a", "trust_id_outbound", "no"], ["pbx → carrier-b", "trust_id_outbound", "no"], ["carrier-a ← office", "trust_id_inbound", "no"]]
simulate:
  - caption: "On the pbx, carrier-a's trunk gets trust_id_outbound=yes: a withheld caller's identity may go there. carrier-b's stays no."
    ports: {"pbx:eth1": {text: trusts carrier-a, tone: ok}}
    tables: {"trust settings": {set: [["pbx → carrier-a", "trust_id_outbound", "yes"]]}}
  - caption: "On carrier-a, the office endpoint gets trust_id_inbound=yes: carrier-a takes the caller from the office's PAI and honors its Privacy header."
    ports: {"carrier-a:eth1": {text: trusts office, tone: ok}}
    tables: {"trust settings": {set: [["carrier-a ← office", "trust_id_inbound", "yes"]]}}
  - caption: "The 141 route: 141 then a number sets CALLERID(pres)=prohib and jumps to the number. The trust domain is now the office and carrier-a; carrier-b is outside it."
    ports: {"carrier-b:eth1": {text: outside, tone: warn}}
```

```quiz
question: "Why does `trust_id_outbound=yes` go under `[carrier-a](trunk)` and not under the `[trunk](!)` template?"
choices:
  - text: "The template is shared with carrier-b, which must not receive withheld identities"
    correct: true
    why: "Every endpoint built from the template gets its lines. RFC 3325 §5 has a server keep the PAI only for nodes it trusts."
  - text: "Templates can't hold trust settings"
    why: "A template can hold any endpoint setting; send_pai is in it."
  - text: "It makes no difference"
    why: "It does: carrier-b would then get alice's identity on withheld calls (Part 3)."
```

## Part 3 — Trusted and untrusted, side by side

### The idea

Now one withheld call to each carrier. Both get the anonymous `From`. Only carrier-a, inside the
trust domain, gets the PAI and `Privacy: id`. carrier-b, outside, gets neither: Asterisk strips the
asserted identity before the request leaves, as RFC 3325 §7 requires.

**Task 3.** From alice, call `141 020 7946 0123` and then `141 00 1 202 555 0123`, a few seconds each
(the carriers answer with an echo):

```bash on:alice
phone call 14102079460123
```

```bash on:alice
phone call 1410012025550123
```

Hang up after each with `phone hangup`, or run the two **141** tests in **Tests**. Then read each
carrier's last line:

```bash on:carrier-a
grep 'identity' /var/log/asterisk/messages | tail -n 1
```

```bash on:carrier-b
grep 'identity' /var/log/asterisk/messages | tail -n 1
```

```show
title: Two withheld calls, live
text: Press ▶ Live on each trunk link, then run the two 141 tests. Compare the INVITEs' headers.
live:
  link: carrier-b:eth1
  filter: SIP
  match: INVITE
```

### What happened

From a run of this lab, carrier-a's line for `141 020 7946 0123`:

```text
carrier-a: identity - From "Anonymous" <sip:anonymous@anonymous.invalid>;tag=4HrNYcvh… | PAI "Alice" <sip:1001@10.0.10.10> | Privacy id | caller "Alice" <1001> pres prohib_not_screened
```

And carrier-b's for `141 00 1 202 555 0123`:

```text
carrier-b: identity - From "Anonymous" <sip:anonymous@anonymous.invalid>;tag=w1Q-XOCG… | PAI  | Privacy  | caller "Anonymous" <anonymous> pres allowed_not_screened
```

On the wire, from a second pair of withheld calls in the same run. The INVITE on carrier-a's link:

```text
INVITE sip:+442079460123@198.51.100.10:5060 SIP/2.0
From: "Anonymous" <sip:anonymous@anonymous.invalid>;tag=Hnx4ezi0feBw4nIj3jM6IBwkrEDxN-5o
To: <sip:+442079460123@198.51.100.10>
Contact: <sip:asterisk@10.0.10.10:5060>
Privacy: id
P-Asserted-Identity: "Alice" <sip:1001@10.0.10.10>
```

And on carrier-b's link:

```text
INVITE sip:+12025550123@203.0.113.10:5060 SIP/2.0
From: "Anonymous" <sip:anonymous@anonymous.invalid>;tag=halp9JLV6ZvOwi0AyDUcHdA3BGtG4lYz
To: <sip:+12025550123@203.0.113.10>
Contact: <sip:asterisk@10.0.10.10:5060>
```

| | carrier-a (trusted) | carrier-b (not trusted) |
|---|---|---|
| `From` | `"Anonymous" <sip:anonymous@anonymous.invalid>`, RFC 3323's form | the same |
| `PAI` | `"Alice" <sip:1001@10.0.10.10>` | none: stripped |
| `Privacy` | `id`: keep the identity private | none |
| caller ID it recorded | `"Alice" <1001>`, presentation `prohib_not_screened`: known, not to be shown | `"Anonymous" <anonymous>`: unknown |

carrier-a knows who called and that it must not show it; carrier-b knows nothing. Both trust settings
mattered. From the same runs:

- **Without `trust_id_inbound` on carrier-a,** the INVITE still carried the PAI and `Privacy: id`. But
  carrier-a ignored them and recorded `caller "Anonymous" <anonymous> pres allowed_not_screened`,
  exactly like carrier-b.
- **Without `trust_id_outbound` on the pbx,** carrier-a's INVITE had no PAI and no `Privacy`, like
  carrier-b's.

Note that carrier-b's `pres` reads `allowed_not_screened`. Its Asterisk didn't hide anything. It
simply never learned a name, so there was nothing to hide.

```show
title: The same withheld call, two trunks
text: Step through alice's two 141 calls.
simplifies: The 401 challenge, 100 Trying and ACKs are left out, and the From tags too.
simulate:
  - caption: "alice dials 141 020 7946 0123. The PBX sets the presentation to prohib, jumps to 02079460123 and sends the INVITE to carrier-a, which it trusts."
    send:
      - path: [pbx, r1, carrier-a]
        label: INVITE +442079460123
        color: "#1c7ed6"
        pdu: {proto: SIP INVITE, From: "\"Anonymous\" <anonymous.invalid>", P-Asserted-Id: "\"Alice\" <sip:1001@10.0.10.10>", Privacy: id}
        new: [From, Privacy]
  - caption: carrier-a trusts the office, so it takes alice from the PAI and keeps her number hidden. Its caller ID is "Alice" <1001>, prohib_not_screened.
    ports: {"carrier-a:eth1": {text: Alice, hidden, tone: ok}}
  - caption: "alice dials 141 00 1 202 555 0123. carrier-b is outside the trust domain, so the PBX strips the PAI and Privacy, as RFC 3325 §7 requires."
    send:
      - path: [pbx, r1, carrier-b]
        label: INVITE +12025550123
        color: "#1c7ed6"
        pdu: {proto: SIP INVITE, From: "\"Anonymous\" <anonymous.invalid>", P-Asserted-Id: (none), Privacy: (none)}
        bad: [P-Asserted-Id]
  - caption: carrier-b has only the anonymous From. Its caller ID is "Anonymous" <anonymous>; it never learns who called.
    ports: {"carrier-b:eth1": {text: Anonymous, tone: warn}}
```

```quiz
question: "carrier-a's INVITE had the PAI and `Privacy: id`, but before Task 2 its log said `caller \"Anonymous\"`. Why?"
choices:
  - text: "carrier-a had `trust_id_inbound=no`, so its Asterisk ignored the PAI and used the From"
    correct: true
    why: "Asterisk's documentation: trust_id_inbound decides whether it accepts identification from headers such as P-Asserted-Identity."
  - text: "The PAI arrived after the From"
    why: "Both are headers of the same INVITE; their order doesn't matter."
  - text: "Privacy: id told carrier-a to throw the PAI away"
    why: "Privacy: id tells a trusted receiver to keep the identity private, not to forget it."
```

```quiz
question: "Under RFC 3325, when must a server remove the P-Asserted-Identity from a request?"
choices:
  - text: "When the next hop is outside its trust domain and the request carries `Privacy: id`"
    correct: true
    why: "§5 has the server check trust for each hop and then the Privacy header; §7 says that with id, the PAI must be removed before forwarding outside."
  - text: "Always, before any other server sees it"
    why: "Inside the trust domain the PAI travels on; that is its purpose."
  - text: "Only when the From is anonymous"
    why: "The rule is about the next hop's trust and the Privacy header, not the From."
```

## Security lens

- **An untrusted PAI is a forged caller ID waiting to happen.** With `trust_id_inbound=yes`, Asterisk
  believes any PAI from that endpoint. Turn it on only for an endpoint matched by address (the
  `identify` section's `match=`) on a link you control, never for one that anyone can reach.
- **The trust is as strong as the link.** The trunks here are plain UDP (User Datagram Protocol), so anyone on the path can
  read alice's PAI on a "withheld" call, or forge one. SIP over TLS (Transport Layer Security,
  RFC 3261 §26) protects headers in transit; the `secure` series sets it up.
- **Notice it.** On a carrier, `grep -c 'Privacy id' /var/log/asterisk/messages` counts withheld calls,
  and a PAI that doesn't belong to the office's own numbers is worth a look.

## Summary

- The From header is what the sender says about itself. P-Asserted-Identity is what a server has
  checked, and it only means something between servers that trust each other.
- Servers that trust each other form a trust domain. For each next hop, a server decides whether
  that hop is inside.
- A withheld call has an anonymous From. The Privacy value id asks the network to keep the asserted
  identity private.
- Inside the trust domain the identity travels on with the privacy request. Before a hop outside, it
  must be removed.
- You made the PBX assert its callers, and added a route that withholds the number when alice dials
  141 first.
- On the wire, the trusted carrier still learned that alice called. The other carrier got an
  anonymous call and nothing more.
- Trust has to be set on both sides of a trunk, and the asserted identity is not signed. It is only
  as safe as the link and the agreement behind it.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| From | the header that says who a request is from, as the sender claims | Two names for one caller: From and P-Asserted-Identity |
| P-Asserted-Identity (PAI) | the header with the identity a trusted server has checked | Two names for one caller: From and P-Asserted-Identity |
| Trust domain | the set of servers that trust each other and follow the same rules | A trust domain |
| Spec(T) | RFC 3325's name for those rules | A trust domain |
| Anonymous From | a From that names nobody | Withholding: the anonymous From and Privacy: id |
| Privacy header | the caller's request for privacy; the value id covers the asserted identity | Withholding: the anonymous From and Privacy: id |
| Presentation | whether a call's caller ID may be shown | What Asterisk does with them |
| Outbound trust | the sender's setting that lets a withheld identity go to this endpoint | What Asterisk does with them; Part 2 |
| Inbound trust | the receiver's setting that accepts the identity this endpoint asserts | What Asterisk does with them; Part 2 |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check voip-dial-plans-caller-id
```

## Further consideration

1. The PAI here carries `sip:1001@10.0.10.10`, an internal extension. A carrier would rather see the
   office's public number, `+442079460101`. Where would you set that identity, so that it holds for
   calls out but not for calls between desks?
2. carrier-b got no caller ID at all on a withheld call. Who might still need to know the caller on
   such a call, and how do RFC 3325's trust domains serve them?

## Reference

- [RFC 3325](https://www.rfc-editor.org/rfc/rfc3325.html): P-Asserted-Identity (§4, §9.1), proxy behavior toward trusted and untrusted nodes (§5), the `id` privacy value (§7), Spec(T) (§11) (Concepts, Parts 1–3); November 2002 (Introduction); §3 why it was written (caller ID, blocking and trace together), §1 its limits: unsigned, no named asserter, not for inter-domain use (Concepts)
- [RFC 3323](https://www.rfc-editor.org/rfc/rfc3323.html): the anonymous From, `anonymous.invalid` (§4.1.1.3), the Privacy header (§4.2) (Concepts, Part 3)
- [Asterisk documentation: res_pjsip configuration](https://docs.asterisk.org/Latest_API/API_Documentation/Module_Configuration/res_pjsip/): `send_pai`, `trust_id_outbound`, `trust_id_inbound` and their defaults (Concepts, Parts 1–2)
- [Asterisk documentation: CALLERID](https://docs.asterisk.org/Latest_API/API_Documentation/Dialplan_Functions/CALLERID/): the `pres` field and its values (Concepts, Part 2)
- [Asterisk documentation: `PJSIP_HEADER`](https://docs.asterisk.org/Latest_API/API_Documentation/Dialplan_Functions/PJSIP_HEADER/): reading a header of the INVITE, used by the carriers' log line (What's real here)
- [BT: How do I withhold my telephone number?](https://www.bt.com/help/home-phone/calling-features-and-security/how-do-i-withhold-my-telephone-number-): dial 141 before the number (Concepts)
- [RFC 3261 §26](https://www.rfc-editor.org/rfc/rfc3261.html#section-26): security considerations, TLS (Security lens)
- [Cisco CUBE configuration guide: Support for PAID, PPID, Privacy, PCPID, and PAURI Headers](https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/voice/cube/ios-xe/config/ios-xe-book/m_voi-paid-ppid-priv.html): `voice-class sip asserted-id pai`, `voice-class sip privacy-policy passthru` (vendor tab)
