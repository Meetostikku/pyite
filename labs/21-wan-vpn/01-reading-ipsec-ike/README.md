# How IPsec works: keys, IKE and ESP

**IPsec** (security for the Internet Protocol, IP) is the family of standards most site-to-site Virtual Private Networks (VPNs) use: every firewall,
router and cloud provider speaks it, so it is how two companies' networks, or a company and its
cloud, are joined. It has a reputation for being hard. Most of that comes from its vocabulary, not
its ideas. This lesson takes the ideas one at a time, in the order a tunnel uses them, with the
names strongSwan prints in the labs.

## What the cryptography has to do

Picture two routers, `hq` and `branch`, with the Internet in between. Anyone on the path can read,
copy, change, drop or inject packets. A VPN needs four jobs done:

| Job | Question it answers | Tool | In the labs |
|---|---|---|---|
| **Confidentiality** | Can an eavesdropper read it? | A **symmetric cipher**: both sides use the same secret key to encrypt and decrypt | AES, the Advanced Encryption Standard, with 256-bit keys |
| **Integrity** | Was it changed on the way, or replayed? | A **message authentication code**: a short tag computed from the packet and a secret key | The 16-byte tag of GCM (Galois/Counter Mode) |
| **Key agreement** | How do two strangers get a shared secret key over a public network? | **Diffie-Hellman (DH)** | Elliptic-curve group ECP-256 (`ecp256`) |
| **Authentication** | Am I really talking to `branch`, not someone pretending? | A **pre-shared key (PSK)** both sides know, or a **certificate** and a signature | `auth = psk`, with a lab-only key |

Two ideas here are worth slowing down for.

**Diffie-Hellman** lets two parties agree a secret while an eavesdropper watches every message.
Each side picks a random private number and sends a public value computed from it. Each side then
combines its own private number with the other side's public value, and both arrive at the same
result. The eavesdropper has both public values but neither private number, and working the secret
out from public values alone is believed to be infeasible for the groups in use today. The paint
analogy is the usual one: mixing is easy, un-mixing is not.

**DH alone is not enough.** It agrees a key with *whoever is on the other end*. An attacker in the
middle could run DH with `hq` and separately with `branch` and relay everything. That is why
authentication comes next: each side proves, using the PSK or its certificate, that it was the one
taking part in this exchange.

GCM is an **AEAD** cipher (Authenticated Encryption with Associated Data): one algorithm encrypts
and produces the integrity tag together. That is why the labs' proposal `aes256gcm16` has no
separate integrity algorithm; older proposals such as `aes256-sha256` pair a cipher with a
separate HMAC (Hash-based Message Authentication Code).

## Security associations: the shared state

A **Security Association (SA)** is an agreement two peers keep in memory: which algorithms, which
keys, which traffic, for how long. IPsec has two kinds:

- The **IKE SA** protects the conversation between the two routers' IKE daemons (the Internet Key
  Exchange, IKE, is the control protocol; in the labs that daemon is strongSwan's `charon`). There
  is one per pair of peers.
- **Child SAs** (called IPsec SAs in older documents) protect the user traffic. Each child SA is
  really a pair of one-way SAs, one per direction, and each direction has its own key and its own
  **Security Parameter Index (SPI)**: a 32-bit number the receiver chose, carried in every Encapsulating Security Payload (ESP)
  packet so the receiver can look up which SA, and therefore which key, to use.

`swanctl --list-sas` shows both. In the labs you will see lines like these (real output from
`wan-ipsec-site-to-site`):

```text
branch: #1, ESTABLISHED, IKEv2, b51881ecc4597c3a_i* e3435712c8b19af5_r
  local  'hq.example.net' @ 198.51.100.2[4500]
  remote 'branch.example.net' @ 203.0.113.2[4500]
  AES_GCM_16-256/PRF_HMAC_SHA2_256/ECP_256
  established 4s ago, rekeying in 13988s
  lans: #2, reqid 1, INSTALLED, TUNNEL, ESP:AES_GCM_16-256
    installed 4s ago, rekeying in 3284s, expires in 3956s
    in  c6d1bd4e,    252 bytes,     3 packets,     1s ago
    out ca35bbca,    252 bytes,     3 packets,     1s ago
    local  10.1.0.0/24
    remote 10.2.0.0/24
```

The first block is the IKE SA (its two 64-bit SPIs; `_i*` marks the initiator, which is this side, and `_r` the responder). It sits on port 4500, not 500: strongSwan's support for IKEv2 Mobility and Multihoming (MOBIKE, Request for Comments (RFC) 4555) moves IKE there after the first exchange;
`lans` is the child SA with its inbound and outbound SPIs. The two `local`/`remote` lines at the
end are the **traffic selectors**: which source and destination addresses this child SA carries.

The kernel holds the child SAs, not strongSwan: Linux's **XFRM** framework (short for "transform")
keeps a Security Association Database (`ip xfrm state`) and a Security Policy Database
(`ip xfrm policy`) saying which packets need which SA. strongSwan negotiates; the kernel encrypts.

## IKEv2 step by step

IKE version 2 (IKEv2, RFC 7296; an RFC, Request for Comments, is an Internet standard document)
works in **exchanges**: a request and its response. The first two exchanges build the IKE SA and
the first child SA in four messages.

```mermaid
sequenceDiagram
  participant hq as hq (initiator)
  participant br as branch (responder)
  Note over hq,br: IKE_SA_INIT (UDP port 500, not encrypted)
  hq->>br: SA proposals, DH public value (KE), nonce
  br->>hq: chosen proposal, DH public value (KE), nonce
  Note over hq,br: both compute the same keys from DH + nonces
  Note over hq,br: IKE_AUTH (encrypted with the new keys)
  hq->>br: identity hq.example.net, AUTH, child SA proposal, traffic selectors
  br->>hq: identity branch.example.net, AUTH, chosen child proposal, traffic selectors
  Note over hq,br: IKE SA + first child SA installed
  Note over hq,br: later: CREATE_CHILD_SA (rekey, more child SAs), INFORMATIONAL (liveness, delete)
```

1. **IKE_SA_INIT.** The initiator lists the algorithm sets it accepts (the *proposals*), sends its
   DH public value and a random *nonce*. The responder picks one proposal and sends its own DH
   value and nonce. Nothing is secret yet, and nobody is authenticated, but both sides can now
   compute the same keys.
2. **IKE_AUTH.** Everything is now encrypted. Each side sends its identity (`hq.example.net`) and
   an authentication value (the `AUTH` payload) that proves it holds the PSK (or the certificate's private key) *and* binds that
   proof to this exchange's messages, which is what defeats the attacker in the middle. The same
   messages carry the first child SA: its proposal and its traffic selectors. When both agree, the
   kernel gets two SAs and the tunnel carries traffic.
3. **CREATE_CHILD_SA** adds more child SAs or replaces one before its keys get old (*rekeying*).
   A rekey can carry a fresh DH exchange, so new keys don't depend on old ones: **Perfect Forward
   Secrecy (PFS)**. Lab `wan-ipsec-rekey-dpd` shows the first child SA has no DH group of its own
   and a rekeyed one shows `/ECP_256`.
4. **INFORMATIONAL** carries deletes, errors and the empty "are you there?" messages of **Dead
   Peer Detection (DPD)**.

<details class="deeper"><summary>Going deeper: the IKE header, and how the keys are derived</summary>

Every IKEv2 message starts with a 28-byte header (RFC 7296 §3.1): the initiator's SPI and the responder's SPI (8 bytes each; the responder's is zero in the very first message), a Next Payload type, the version (`0x20` for 2.0), the **exchange type** (34 = IKE_SA_INIT, 35 = IKE_AUTH, 36 = CREATE_CHILD_SA, 37 = INFORMATIONAL), flags (Initiator, Response), a 4-byte **Message ID** that counts the exchanges, and the total length. A chain of payloads follows: `SA` (the proposals), `KE` (the DH value), `Ni`/`Nr` (nonces), `IDi`/`IDr`, `AUTH`, `TSi`/`TSr` (traffic selectors), `N` (notifications), `D` (delete).

Key derivation (RFC 7296 §2.14) happens right after IKE_SA_INIT, from three inputs both sides now have: the DH shared secret, the two nonces and the two SPIs.

1. `SKEYSEED = prf(Ni | Nr, DH shared secret)`, using the negotiated pseudo-random function, here HMAC-SHA2-256.
2. `prf+` stretches SKEYSEED into seven keys: `SK_d` (seed for child SA keys), `SK_ai`/`SK_ar` (integrity, unused with GCM), `SK_ei`/`SK_er` (encryption of IKE messages each way) and `SK_pi`/`SK_pr` (used in the `AUTH` computation).
3. Each child SA's keys are `prf+(SK_d, Ni | Nr)`, or `prf+(SK_d, new DH secret | Ni | Nr)` when a rekey runs its own DH exchange (§2.17).

With a PSK, the `AUTH` payload is `prf(prf(PSK, "Key Pad for IKEv2"), <the sender's first message | the peer's nonce | prf(SK_p, the sender's ID)>)`. It mixes the PSK with the exact messages of *this* exchange, so a recorded `AUTH` can't be replayed elsewhere, and an attacker who relayed a different IKE_SA_INIT would produce a value that doesn't match.

Two defences live in IKE_SA_INIT. If a responder is flooded with half-open requests, it can answer with a `COOKIE` notification and only commit state when the initiator repeats its request with that cookie, proving it can receive at its claimed address. And if the responder doesn't like the initiator's DH group, it replies `INVALID_KE_PAYLOAD` naming the group it wants, and the initiator retries; you'll see this as one extra round trip in captures.

</details>

If you have met IPsec on older equipment you may know **IKEv1** with its "Phase 1" (build a secure
channel, in Main Mode with six messages or Aggressive Mode with three) and "Phase 2" (Quick Mode,
three messages per child SA). IKEv2 keeps the same two-level idea, IKE SA then child SA, in fewer
messages. People still say "phase 1" for the IKE SA and "phase 2" for the child SA.

```show
title: Four messages to a working tunnel
text: Step through IKE_SA_INIT and IKE_AUTH between hq and branch.
simplifies: The Internet is one router, and the first ESP packet follows straight on; retransmissions and cookies are not shown.
stage:
  nodes:
    hq: {at: [60, 120], label: initiator}
    isp: {at: [500, 120], label: the Internet}
    branch: {at: [940, 120], label: responder}
  links:
    - {hq-isp: UDP 500}
    - {isp-branch: UDP 500}
start:
  ports: {hq:isp: {text: no SA, tone: muted}, branch:isp: {text: no SA, tone: muted}}
tables:
  "hq: SAs":
    columns: [SA, state]
    rows:
      - [IKE SA, none]
      - [child SA, none]
simulate:
  - caption: hq offers its proposals with its Diffie-Hellman public value and a nonce, in the clear.
    send:
      - {path: [hq, isp, branch], label: "IKE_SA_INIT req", color: "#1c7ed6", pdu: {proto: "IKE_SA_INIT request", Dst port: "UDP 500", Proposal: "AES_GCM_16-256/PRF_SHA2_256", DH group: "ECP_256 (19)", Payloads: "SA, KE, Nonce, NAT-D", Initiator SPI: "b51881ecc4597c3a", Responder SPI: "0"}}
  - caption: branch picks a proposal and answers with its own DH value and nonce. Both can now compute the same keys; nobody has proved who they are yet.
    send:
      - {path: [branch, isp, hq], label: "IKE_SA_INIT resp", color: "#1c7ed6", pdu: {proto: "IKE_SA_INIT response", Chosen: "AES_GCM_16-256/PRF_SHA2_256", DH group: "ECP_256 (19)", Payloads: "SA, KE, Nonce, NAT-D", Initiator SPI: "b51881ecc4597c3a", Responder SPI: "e3435712c8b19af5"}}
    tables: {"hq: SAs": {set: [[IKE SA, keys agreed]]}}
  - caption: hq sends its identity and an AUTH value made with the PSK, plus the child SA's proposal and traffic selectors. All encrypted.
    send:
      - {path: [hq, isp, branch], label: "IKE_AUTH req 🔒", color: "#1c7ed6", pdu: {proto: "IKE_AUTH request", Encrypted: "yes", Auth: "PSK", IDi: "hq.example.net", Child SPI: "c6d1bd4e", TSi: "10.1.0.0/24", TSr: "10.2.0.0/24"}}
  - caption: branch checks hq's AUTH, proves its own, and accepts the child SA. Both kernels install one SA per direction.
    send:
      - {path: [branch, isp, hq], label: "IKE_AUTH resp 🔒", color: "#1c7ed6", pdu: {proto: "IKE_AUTH response", Encrypted: "yes", Auth: "PSK", IDr: "branch.example.net", Child SPI: "ca35bbca", TSi: "10.1.0.0/24", TSr: "10.2.0.0/24"}}
    ports: {hq:isp: {text: SAs up, tone: ok}, branch:isp: {text: SAs up, tone: ok}}
    tables: {"hq: SAs": {set: [[IKE SA, ESTABLISHED], [child SA, INSTALLED]]}}
  - caption: User traffic now travels as ESP, IP protocol 50, each packet carrying the receiver's SPI.
    send:
      - {path: [hq, isp, branch], label: "ESP SPI ca35bbca", color: "#e8590c", pdu: {proto: "ESP (tunnel mode)", SPI: "0xca35bbca", Seq: "1", IP protocol: "50", Inner: "encrypted"}}
```

## ESP: what every packet carries

**Encapsulating Security Payload (ESP, RFC 4303)** is IP protocol number 50. In **tunnel mode**,
used site to site, the whole original packet is encrypted and a new outer IP header is put in
front. In **transport mode**, used when the two endpoints are the tunnel's own routers (as with
Generic Routing Encapsulation (GRE) over IPsec in the Dynamic Multipoint VPN (DMVPN) labs), only the payload is protected and the original IP header stays.

```figure
type: stack
title: An ICMP echo in an ESP tunnel-mode packet (AES-GCM, 16-byte tag)
layers:
  - {name: Outer IPv4, bytes: 20, note: "198.51.100.2 → 203.0.113.2, proto 50", about: "The underlay header: the two gateways' public addresses"}
  - {name: ESP header, bytes: 8, note: "SPI + sequence", highlight: true, about: "Not encrypted, but covered by the integrity tag"}
  - {name: IV, bytes: 8, note: "per packet", about: "Initialisation vector: makes every packet encrypt differently"}
  - {name: Inner IPv4, bytes: 20, note: "10.1.0.10 → 10.2.0.10", about: "The original packet starts here, encrypted"}
  - {name: ICMP echo, bytes: 64, about: "The ping's header and data, encrypted"}
  - {name: Padding + trailer, bytes: 4, note: "2 pad, pad length, next header 4", about: "Padding makes the encrypted part a multiple of 4 bytes; next header 4 means 'an IPv4 packet is inside' (tunnel mode)"}
  - {name: ICV, bytes: 16, note: "integrity tag", highlight: true, about: "Integrity Check Value: any change to ESP header or payload makes it fail"}
```

```figure
type: header
title: ESP header (RFC 4303)
fields:
  - {name: Security Parameters Index, short: SPI, bits: 32, value: "0xca35bbca", highlight: true, about: "Chosen by the receiver; tells it which SA and key to use"}
  - {name: Sequence Number, short: Seq, bits: 32, value: 1, about: "Counts up by one per packet; the receiver rejects repeats (anti-replay)"}
```

Reading those fields as defences:

- An eavesdropper sees the outer addresses, the SPI, the sequence number and the length. Nothing
  else.
- Change one bit and the Integrity Check Value (ICV) check fails; the receiver drops the packet silently.
- Record a packet and send it again: the sequence number has been seen, so the receiver's
  **anti-replay window** drops it.
- The 84-byte ping became 140 bytes on the wire: 20 + 8 + 8 + 84 + 4 + 16. That overhead is why
  tunnels lower the usable Maximum Transmission Unit (MTU).

<details class="deeper"><summary>Going deeper: sequence numbers, the replay window and lifetimes</summary>

The 32-bit sequence number starts at 1 for each new SA and must never wrap: a sender that would reach 2^32 must rekey first. How soon a sender reaches it depends only on its packet rate: 2^32 (about 4.3 billion) divided by packets per second. At one million packets per second, for example, that is about 72 minutes, so on busy links it is a real limit, and RFC 4303 adds **Extended Sequence Numbers**: a 64-bit counter of which only the low 32 bits travel in the packet, while both sides track the high half. It is negotiated in the child SA proposal.

The receiver keeps a sliding **anti-replay window**. RFC 4303 §3.4.3 requires at least 32 packets and recommends 64 as the default; strongSwan's `replay_window` defaults to 32. A packet whose number is inside the window and not yet seen is accepted; a duplicate, or one older than the window, is dropped. That is why heavy reordering, for example by per-packet load balancing in the underlay, can cause "replay" drops with no attacker involved.

SAs also expire by time and by volume. In the output above, `rekeying in 3284s, expires in 3956s` shows strongSwan's soft and hard lifetimes: it starts a rekey before the hard limit, minus a random `rand_time`, so both peers rarely rekey at the same moment.

</details>

There is also **AH** (Authentication Header, IP protocol 51), which gives integrity without
encryption. It breaks through NAT and is rarely used; the labs use ESP only.

## NAT traversal

Most homes and many offices sit behind **Network Address Translation (NAT)**: one public address
shared by many devices, with the NAT router rewriting source addresses and ports as packets leave.
Plain ESP breaks there, for two reasons. ESP has no ports, so a NAT that tells flows apart by port
cannot map replies back. And an IKE peer that sees an address it did not expect cannot know a NAT
changed it.

IKEv2 detects NAT in IKE_SA_INIT: each side sends **NAT detection** hashes of the addresses and
ports it thinks it is using. If the hash the other side computes from what actually arrived does
not match, a NAT is in between. Both sides then **float** to User Datagram Protocol (UDP) port 4500 for everything after,
and wrap each ESP packet in a UDP header (**NAT-T**, NAT Traversal, RFC 3948).

```figure
type: stack
title: ESP behind a NAT (UDP-encapsulated, RFC 3948)
layers:
  - {name: Outer IPv4, bytes: 20, note: "NAT's public address → hq", about: "The NAT rewrote the source address"}
  - {name: UDP, bytes: 8, note: "port 4500", highlight: true, about: "Gives the NAT ports to track; IKE and ESP share it"}
  - {name: ESP header, bytes: 8, note: "SPI never zero", about: "IKE packets on port 4500 start with four zero bytes instead, the non-ESP marker"}
  - {name: "IV, payload, ICV", bytes: 112, about: "Unchanged from plain ESP: the same ping as above"}
```

Because a NAT forgets idle UDP mappings, the peer behind it sends a one-byte **NAT-T keepalive**
(`0xFF`) every 20 seconds by default in strongSwan. Lab `wan-ipsec-nat-traversal` captures all of
this on a real NAT.

## Security lens

- **The PSK is the whole secret.** With PSK authentication, anyone who learns the key can pose as
  either side. Long random PSKs, a different one per peer pair, or certificates are the defence.
  The labs' PSKs (`lab-only-psk-...`) are lab-only test values.
- **Identities matter.** Matching on an identity like `branch.example.net` lets the responder pick
  the right key and policy. A responder that accepts `%any` remote address (needed for peers behind
  NAT) relies on that identity check entirely.
- **Algorithms age.** Proposals list what a side accepts. Old ones, such as the Data Encryption Standard (DES), Message Digest 5 (MD5) and DH group 2, are
  still found on equipment and are a downgrade risk; keep proposal lists short and current.
- **IKE is a listening service.** UDP ports 500 and 4500 face the Internet, so they get scanned.
  Limiting which source addresses may reach them is cheap protection where peers have fixed
  addresses.

## Reference

- [RFC 7296](https://www.rfc-editor.org/rfc/rfc7296): IKEv2: exchanges (§1), key derivation (§2.13–2.15), header and payloads (§3), cookies (§2.6)
- [RFC 4303](https://www.rfc-editor.org/rfc/rfc4303): ESP, sequence numbers, extended sequence numbers and anti-replay (§3.3.3, §3.4.3)
- [RFC 4106](https://www.rfc-editor.org/rfc/rfc4106): AES-GCM in ESP, 8-byte IV and 16-byte ICV
- [RFC 3948](https://www.rfc-editor.org/rfc/rfc3948): UDP encapsulation of ESP (NAT-T)
- [RFC 4555](https://www.rfc-editor.org/rfc/rfc4555): MOBIKE
- [strongSwan swanctl.conf documentation](https://docs.strongswan.org/docs/latest/swanctl/swanctlConf.html): proposals, lifetimes, `replay_window`
- [RFC 7296 §2.14, §2.15, §2.17, §3.1](https://www.rfc-editor.org/rfc/rfc7296#section-2.14): SKEYSEED and the seven keys, AUTH with a shared key, child SA key material, header layout and exchange types
- [RFC 7296 §1.2, §2.6](https://www.rfc-editor.org/rfc/rfc7296#section-2.6): INVALID_KE_PAYLOAD retry, COOKIE
- [RFC 4303 §2.2, §2.2.1, §3.4.3](https://www.rfc-editor.org/rfc/rfc4303#section-3.4.3): sequence numbers, ESN, anti-replay window size


## Check your understanding

1. `swanctl --list-sas` shows `in c6d1bd4e` and `out ca35bbca`. Which number does `branch`
   see in the ESP packets `hq` sends?

   <details class="deeper"><summary>Answer</summary>

   `ca35bbca`, hq's *outbound* SPI. The receiver chooses each SPI, so hq's outbound SPI is the
   one branch picked for its inbound SA; branch's own listing shows it as `in ca35bbca`.

   </details>

2. An attacker captures a valid ESP packet and sends it again a second later. Why does `branch`
   drop it?

   <details class="deeper"><summary>Answer</summary>

   Its sequence number has already been received on that SA. The anti-replay window remembers
   recent sequence numbers and drops duplicates, and the attacker cannot change the number without
   breaking the ICV.

   </details>

3. Why does IKE_AUTH have to be encrypted, and why can't IKE_SA_INIT be?

   <details class="deeper"><summary>Answer</summary>

   IKE_SA_INIT is what creates the keys, so there is nothing to encrypt with yet. IKE_AUTH carries
   identities and proofs, and by then both sides have the keys from DH, so they hide who is
   connecting from eavesdroppers.

   </details>

```quiz
question: "Diffie-Hellman gives hq and branch a shared key. Why do they still need a PSK or certificate?"
choices:
  - text: "DH agrees a key with whoever answers; authentication proves that it is really branch"
    correct: true
    why: "Without authentication, an attacker in the middle could run DH with each side and relay traffic."
  - text: "The PSK is used as the encryption key for ESP"
    why: "ESP keys are derived from the DH result and nonces, not from the PSK directly."
  - text: "DH is too slow to run more than once, so the PSK replaces it on rekey"
    why: "Rekeys can run DH again; that is what PFS means."
```

```quiz
question: "Which part of an ESP packet can an eavesdropper on the Internet read?"
choices:
  - text: "The outer IP header, the SPI and the sequence number"
    correct: true
    why: "Those travel in the clear (the ESP header is protected against change, not hidden). Everything from the inner IP header on is encrypted."
  - text: "The inner source and destination addresses, because routers need them"
    why: "In tunnel mode the inner header is encrypted; Internet routers use only the outer header."
  - text: "Nothing at all, including the outer addresses"
    why: "The outer header must be readable or no router could deliver the packet."
```

```quiz
question: "A home user behind a NAT sets up IPsec. Which ports does the tunnel end up using?"
choices:
  - text: "UDP 4500 for both IKE and ESP, after IKE_SA_INIT detects the NAT"
    correct: true
    why: "Both sides float to 4500 and wrap ESP in UDP so the NAT has ports to track."
  - text: "UDP 500 for IKE and IP protocol 50 for ESP, as without NAT"
    why: "That is the no-NAT case; plain ESP has no ports for the NAT to map."
  - text: "TCP 443, so it looks like web traffic"
    why: "Standard IPsec NAT-T uses UDP 4500. Some products add TCP fallbacks, but that is not RFC 3948."
```

## Where you'll see this

- `wan-ipsec-site-to-site`: IKE_SA_INIT and IKE_AUTH on a real capture, and the SAs in the kernel.
- `wan-ipsec-route-based-bgp`: traffic selectors of 0.0.0.0/0 and an XFRM interface.
- `wan-ipsec-nat-traversal`: NAT detection, the float to 4500 and NAT-T keepalives.
- `wan-ipsec-rekey-dpd`: CREATE_CHILD_SA with PFS, and DPD when a peer disappears.
- `wan-dmvpn-ipsec-protection`: ESP in transport mode protecting GRE.
- `wan-troubleshooting`: the module's troubleshooting capstone, where you find faults with these tools yourself.
