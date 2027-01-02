# How IPsec works: keys, IKE and ESP

## Introduction

**What IPsec is.** **IPsec**, short for Internet Protocol (IP) security, is the family of standards that most
site-to-site Virtual Private Networks (VPNs) use. Many firewalls, routers and cloud providers speak
it. So it is how two companies' networks are joined, or a company and its cloud.

**The problem it solves.** An application can encrypt its own data, but then every application has to be changed. IPsec encrypts at the
IP layer, which protects all of them at once, even programs written with no thought of security.

**Where it came from.** The module's first lesson, `wan-primer`, tells how VPNs came about: a 1994 wave of
password sniffing, and companies moving their links onto the Internet to save money. This lesson tells IPsec's
own story. Much of what looks odd in IPsec makes sense once you know who built it, and what they were up against.

**The idea: protect every packet.** In 1993 John Ioannidis of Columbia University and Matt Blaze of AT&T Bell Labs built a
working example, swIPe. Their complaint was that the security tools of the day, such as firewalls, worked by
breaking the connectivity that made the Internet useful
([swIPe draft, §1](https://www.mattblaze.org/papers/swipe.id.txt)). They left key
management out on purpose, because nobody yet understood it well enough on a large scale.

**The standard.** A working group of the Internet Engineering Task Force (IETF) took up the idea. Its first
documents, written by R. Atkinson of the Naval Research Laboratory, came out in August 1995. They
credit swIPe and an earlier US government design
([Request for Comments (RFC) 1825](https://www.rfc-editor.org/rfc/rfc1825.html)).

**The first version was not good enough.** Steven M. Bellovin, then at AT&T Research, showed in 1996 that
encrypted packets could be altered or replayed in ways that exposed their contents, because the first
version required neither an integrity check nor a sequence number. Encryption without integrity checking, he
wrote, is "all but useless"
([Bellovin, 1996, §6](https://www.cs.columbia.edu/~smb/papers/badesp.pdf)). The November 1998 revision
put fields for both into the packet format. The current architecture dates from December 2005.

<details class="deeper"><summary>Going deeper: why the design looks like a compromise</summary>

Bellovin was part of the working group, and later gave a talk on how the design came about
([The Evolution of IPsec](https://www.cs.columbia.edu/~smb/talks/why-ipsec.pdf)). Three of his points explain a lot.

**The constraints were real.** Computers in 1995 were slow at encryption, so an option for integrity without
encryption was reasonable. The United States also controlled the export of encryption technology, but not of
authentication technology.

**The group was short of cryptographic expertise.** It dropped swIPe's sequence number from the first version. Bellovin had
argued for dropping it, since IP already has to cope with duplicated packets. He later argued for putting it back:
a packet duplicated by accident isn't the same as one resent on purpose.

**Key management was chosen late and by a tired group.** Several proposals competed. Many members were
exhausted by then, and nobody had the energy to propose an alternative to the one that won. It had many modes and
options, and he calls it a disaster. That is the protocol now called the Internet Key Exchange version 1 (IKEv1).

An outside review from 1999, by Niels Ferguson and Bruce Schneier, agrees on the cause. It blames the committee
process for the complexity, yet still calls IPsec probably the best IP security protocol available
([Ferguson and Schneier, §1](https://www.schneier.com/wp-content/uploads/2016/02/paper-ipsec.pdf)).

</details>

The result is not quite what its designers hoped for. They wanted encryption everywhere on the Internet. What they
got, Bellovin concludes, was VPNs ([The Evolution of IPsec](https://www.cs.columbia.edu/~smb/talks/why-ipsec.pdf)).

**Where it's used today.** The large cloud providers' site-to-site VPNs, at Amazon Web Services (AWS), Microsoft
Azure and Google Cloud, are IPsec ([AWS](https://docs.aws.amazon.com/vpn/latest/s2svpn/VPC_VPN.html),
[Azure](https://learn.microsoft.com/en-us/azure/vpn-gateway/vpn-gateway-about-vpngateways),
[Google Cloud](https://cloud.google.com/network-connectivity/docs/vpn/concepts/overview)).

**Where this lesson fits.** This is the second lesson of the WAN and VPNs module, after `wan-primer`, and the
reading behind the `wan-ipsec-*` labs that follow, starting with `wan-ipsec-site-to-site`. IPsec has a reputation for being hard. Most of that comes from its vocabulary, not its ideas. This lesson takes
the ideas one at a time, in the order a tunnel uses them, with the names that strongSwan, the IPsec software
in the labs, prints.

## Before you start

- The first lesson of this module, "WANs and VPNs: joining sites together": what a tunnel is, the difference
  between the underlay and the overlay, and why a VPN puts a packet with private addresses inside one with
  public addresses.
- Packet headers: source and destination addresses in an IP header, and port numbers in a User Datagram
  Protocol (UDP) or Transmission Control Protocol (TCP) header.
- Network Address Translation (NAT): a home router replaces the private source address of a packet with its
  own public one.

No knowledge of cryptography is assumed.

## What the cryptography has to do

Picture two routers, `hq` and `branch`, with the Internet in between. Anyone on the path can read,
copy, change, drop or inject packets. A VPN needs four jobs done:

| Job | Question it answers | Tool | In the labs |
|---|---|---|---|
| **Confidentiality** | Can an eavesdropper read it? | A **symmetric cipher**: both sides use the same secret key to encrypt and decrypt | Advanced Encryption Standard (AES), with 256-bit keys |
| **Integrity** | Was it changed on the way, or replayed? | A **message authentication code**: a short tag computed from the packet and a secret key | The 16-byte tag of Galois/Counter Mode (GCM) |
| **Key agreement** | How do two strangers get a shared secret key over a public network? | **Diffie-Hellman (DH)** | Elliptic-curve group ECP-256 (`ecp256`) |
| **Authentication** | Am I really talking to `branch`, not someone pretending? | A **pre-shared key (PSK)** both sides know, or a **certificate** and a signature | `auth = psk`, with a lab-only key |

Two ideas here are worth slowing down for.

**Where key agreement came from.** In 1976, two parties who wanted to encrypt still had to share a
secret key first, sent ahead of time over some safe channel: a private courier or registered mail.
Whitfield Diffie and Martin Hellman called it the key distribution problem, and proposed a way out. **Two users exchange messages
over a public channel until they arrive at a key in common, and an eavesdropper who sees every
message still can't work the key out.** That is the key agreement in the table above. The Internet Key
Exchange (IKE), IPsec's control protocol, runs it at the start of every IPsec tunnel in this module.

```show
title: Keys by courier, then keys agreed in public
text: hq and branch need a shared secret key, first the old way, then the Diffie-Hellman way, with the toy numbers below.
simplifies: The courier stands for any safe channel arranged ahead of time; the numbers are the toy example below, far too small for real use.
stage:
  nodes:
    hq: {at: [120, 200]}
    branch: {at: [880, 200]}
    net: {at: [500, 200], kind: cloud, label: public network}
    courier: {at: [500, 40], kind: operator, label: courier}
    eve: {at: [500, 370], kind: host, label: eavesdropper}
  links: [hq-net, net-branch, hq-courier, courier-branch, net-eve]
simulate:
  - caption: The old way. hq's key travels to branch by courier or registered mail before any encrypted message can be sent.
    send:
      - {path: [hq, courier, branch], label: secret key, color: "#e8590c", speed: 1500}
    ports: {branch:courier: {text: days later, tone: warn}}
  - caption: Two strangers can't wait days for a courier. Diffie and Hellman called this cost and delay a major barrier to business on computer networks.
    links: {hq:courier: down, branch:courier: down}
    ports: {branch:courier: null}
  - caption: Diffie-Hellman, 1976. Each side sends a public value over the open network. The eavesdropper sees both, 8 and 19.
    send:
      - {path: [hq, net, branch], label: public 8, color: "#1c7ed6"}
      - {path: [branch, net, hq], label: public 19, color: "#1c7ed6", at: 0.3}
      - {path: [net, eve], label: "sees 8 and 19", color: "#868e96", at: 0.6}
  - caption: "In the end, both sides compute the same secret, 2, from their own private number and the other's public value. The eavesdropper can't, and IKE starts every tunnel this way."
    ports: {hq:net: {text: secret 2, tone: ok}, branch:net: {text: secret 2, tone: ok}, eve:net: {text: no secret, tone: muted}}
```

**Diffie-Hellman** lets two parties agree a secret while an eavesdropper watches every message.
Each side picks a random private number and sends a public value computed from it. Each side then
combines its own private number with the other side's public value, and both arrive at the same
result. The eavesdropper has both public values but neither private number. Working the secret
out from the public values alone is believed to be infeasible for the groups in use today. The paint
analogy is the usual one: mixing is easy, un-mixing is not.

**A worked example, with toy numbers.** Both sides agree in public on a prime, 23, and a base, 5.
`hq` picks the private number 6 and sends 5⁶ mod 23 = 8. `branch` picks 15 and sends 5¹⁵ mod 23 =
19. Now `hq` computes 19⁶ mod 23 = 2, and `branch` computes 8¹⁵ mod 23 = 2: the same secret, 2.
The eavesdropper saw 23, 5, 8 and 19. To find the secret, it would have to find which power of 5
gives 8 (the *discrete logarithm*). With 23 that takes seconds by hand. With the 256-bit
elliptic-curve group the labs use, no known method finishes in any useful time. Real groups replace "powers mod a
prime" with point arithmetic on a curve, but the shape of the exchange is the same.

**DH alone is not enough.** It agrees a key with *whoever is on the other end*. An attacker in the
middle could run DH with `hq` and separately with `branch` and relay everything. That is why
authentication comes next: each side proves, using the PSK or its certificate, that it was the one
taking part in this exchange.

**Fresh keys protect the past.** Why run Diffie-Hellman at all, if both sides already share a PSK or hold
certificates? Because long-term secrets leak. Suppose someone records your encrypted traffic for a year and then
steals the PSK. If the traffic keys had come from the PSK, the whole year would be readable. With
Diffie-Hellman they come from private numbers made for this connection. Once both sides have
forgotten those numbers and the keys, even the stolen PSK can't bring them back. This property is called **perfect
forward secrecy (PFS)** ([Request for Comments (RFC) 7296 §2.12](https://www.rfc-editor.org/rfc/rfc7296.html#section-2.12)).

It has two conditions. Both sides must really forget: keeping the private numbers, or anything they could be
recomputed from, breaks the promise. And the exchange costs computing time. The same section therefore lets
an implementation reuse its numbers for a while, and warns that this can weaken the protection.

GCM is an **Authenticated Encryption with Associated Data (AEAD)** cipher: one algorithm encrypts
and produces the integrity tag together. That is why the labs' proposal (the set of algorithms a side
offers) `aes256gcm16` has no separate integrity algorithm. Older proposals such as `aes256-sha256` pair a cipher with a
separate Hash-based Message Authentication Code (HMAC).

Both forms do the two jobs. The combined one is faster, because the data is processed once instead of twice.
Whichever you use, integrity isn't optional any more: the current guidance says that encryption without
authentication must not be used
([RFC 8221 §4](https://www.rfc-editor.org/rfc/rfc8221.html#section-4)).

<details class="deeper"><summary>Going deeper: who wrote key agreement and AES-GCM down</summary>

**Key agreement.** Diffie and Hellman, both of Stanford University, published "New Directions in
Cryptography" in November 1976. Business partners often talk with no prior contact, and waiting for a key to
travel by hand, they wrote, was a major barrier to moving business communication onto computer networks
([Diffie and Hellman](https://ee.stanford.edu/~hellman/publications/24.pdf)).

**AES-GCM.** GCM was brought to IPsec in June 2005, by J. Viega and D. McGrew, because it could be built in
hardware for links of 10 and 40 gigabits per second
([RFC 4106 §1](https://www.rfc-editor.org/rfc/rfc4106.html#section-1)).

</details>

## Security associations: the shared state

A **Security Association (SA)** is an agreement two peers keep in memory: which algorithms, which
keys, which traffic, for how long. IPsec has two kinds:

- The **IKE SA** protects the conversation between the two routers' Internet Key Exchange (IKE)
  daemons. IKE is IPsec's control protocol; in the labs its daemon is strongSwan's `charon`. There
  is usually one IKE SA per pair of peers.
- **Child SAs** (called IPsec SAs in older documents) protect the user traffic. Each child SA is
  really a pair of one-way SAs, one per direction. Each direction has its own key and its own
  **Security Parameter Index (SPI)**. The SPI is a 32-bit number the receiver chose. It travels in
  every Encapsulating Security Payload (ESP) packet, so the receiver can look up which SA, and
  therefore which key, to use.

Why keep this state at all? IP itself remembers nothing between packets, but a cipher needs a key, and both
sides must agree which one. A busy gateway may hold thousands of keys. It needs a quick way to find the right one
*before* it can decrypt anything, so the pointer has to travel in the clear. That is the SPI's whole job.

The receiver chooses the number because the receiver is the one who must look it up. RFC 1825 adds a practical
reason: a system that picks its own SPIs can make sure that those set up by hand never collide with those
set up automatically ([RFC 1825 §1.4](https://www.rfc-editor.org/rfc/rfc1825.html#section-1.4)).

The cost of state is that the two ends can disagree about it. If one router restarts, the other goes on
sending packets over an SA that no longer exists, and they fall into a black hole
([RFC 7296 §2.4](https://www.rfc-editor.org/rfc/rfc7296.html#section-2.4)). Much of IKE, including the dead peer check later in this
lesson, is there to notice and repair that.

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

The first block is the IKE SA (IKEv2 is version 2 of the protocol), with its two 64-bit SPIs. `_i*` marks the initiator, which is this
side, and `_r` the responder. The IKE SA sits on port 4500, not 500. That is because strongSwan
supports IKEv2 Mobility and Multihoming (MOBIKE, RFC 4555), which moves IKE
there after the first exchange.

`lans` is the child SA, with its inbound and outbound SPIs. The two `local`/`remote` lines at the
end are the **traffic selectors**: which source and destination addresses this child SA carries. The reqid is the
request ID, a number that ties a policy in the kernel to its SAs.

The kernel holds the child SAs, not strongSwan: Linux's **XFRM** framework (short for "transform")
keeps a Security Association Database (`ip xfrm state`) and a Security Policy Database
(`ip xfrm policy`) saying which packets need which SA. strongSwan negotiates; the kernel encrypts.

The split follows the work, as Steven M. Bellovin, a member of the working group that designed IPsec, describes it: key management is slower and more complex but done much
less often, so it runs in user space, while per-packet encryption goes in the kernel or in hardware
([The Evolution of IPsec](https://www.cs.columbia.edu/~smb/talks/why-ipsec.pdf)). Being an ordinary program also
makes it easier to change and to restart.

The split also explains a confusing symptom: each half can be healthy while the other isn't. That is why the
labs always look at both.

## IKEv2 step by step

You could do without IKE. An administrator can type the same keys and SPIs into both routers, and for two
sites that even works. But setting up this state by hand doesn't scale
([RFC 7296 §1](https://www.rfc-editor.org/rfc/rfc7296.html#section-1)). Keys typed in by hand also come without
forward secrecy, because no Diffie-Hellman exchange creates them. IKE's job is to create the state, prove who is asking for it, and
keep replacing it.

IKE version 2 (IKEv2, RFC 7296) works in **exchanges**: a request and its response. The first two exchanges build the IKE SA and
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
   DH public value and a random *nonce*, a number used only once. The responder picks one proposal and sends its own DH
   value and nonce. Nothing is secret yet, and nobody is authenticated, but both sides can now
   compute the same keys.
2. **IKE_AUTH.** Everything is now encrypted. Each side sends its identity (`hq.example.net`) and
   an authentication value, the `AUTH` payload. It proves the sender holds the PSK (or the
   certificate's private key). It also binds that proof to this exchange's messages, which is what
   defeats the attacker in the middle. The same messages carry the first child SA: its proposal
   and its traffic selectors. When both agree, the kernel gets two SAs and the tunnel carries
   traffic.
3. **CREATE_CHILD_SA** adds more child SAs or replaces one before its keys get old (*rekeying*).
   A rekey can carry a fresh DH exchange, so new keys don't depend on old ones: PFS again. Lab `wan-ipsec-rekey-dpd` shows that the first child SA has no DH group of its
   own, and that a rekeyed one shows `/ECP_256`.
4. **INFORMATIONAL** carries deletes, errors and the empty "are you there?" messages of **Dead
   Peer Detection (DPD)**.

Every message in this list is half of a pair. That simple rule replaces a lot of machinery. The side that asks is
responsible for resending until it gets an answer, so neither side has to guess whether a message arrived
([RFC 7296 §1](https://www.rfc-editor.org/rfc/rfc7296.html#section-1)).

<details class="deeper"><summary>Going deeper: the IKE header, and how the keys are derived</summary>

Every IKEv2 message starts with a 28-byte header (RFC 7296 §3.1):

- the initiator's SPI and the responder's SPI (8 bytes each; the responder's is zero in the very first message);
- a Next Payload type and the version (`0x20` for 2.0);
- the **exchange type** (34 = IKE_SA_INIT, 35 = IKE_AUTH, 36 = CREATE_CHILD_SA, 37 = INFORMATIONAL);
- flags (Initiator, Response);
- a 4-byte **Message ID** that counts the exchanges, and the total length.

A chain of payloads follows: `SA` (the proposals), `KE` (the DH value), `Ni`/`Nr` (nonces), `IDi`/`IDr`, `AUTH`, `TSi`/`TSr` (traffic selectors), `N` (notifications), `D` (delete).

Key derivation (RFC 7296 §2.14) happens right after IKE_SA_INIT, from three inputs both sides now have: the DH shared secret, the two nonces and the two SPIs.

1. `SKEYSEED = prf(Ni | Nr, DH shared secret)`, using the negotiated pseudo-random function, here HMAC-SHA2-256.
2. `prf+` stretches SKEYSEED into seven keys: `SK_d` (seed for child SA keys), `SK_ai`/`SK_ar` (integrity, unused with GCM), `SK_ei`/`SK_er` (encryption of IKE messages each way) and `SK_pi`/`SK_pr` (used in the `AUTH` computation).
3. Each child SA's keys are `prf+(SK_d, Ni | Nr)`, or `prf+(SK_d, new DH secret | Ni | Nr)` when a rekey runs its own DH exchange (§2.17).

With a PSK, the `AUTH` payload is `prf(prf(PSK, "Key Pad for IKEv2"), <the sender's first message | the peer's nonce | prf(SK_p, the sender's ID)>)`. It mixes the PSK with the exact messages of *this* exchange, so a recorded `AUTH` can't be replayed elsewhere, and an attacker who relayed a different IKE_SA_INIT would produce a value that doesn't match.

Two special answers live in IKE_SA_INIT:

- **A defense against floods.** If a responder is flooded with half-open requests, it can answer with a `COOKIE` notification. It only commits state when the initiator repeats its request with that cookie, which proves that the initiator can receive at its claimed address.
- **A retry for the DH group.** If the responder doesn't like the initiator's DH group, it replies `INVALID_KE_PAYLOAD` naming the group it wants, and the initiator retries. You'll see this as one extra round trip in captures.

</details>

If you have met IPsec on older equipment, you may know **IKEv1**. Its "Phase 1" builds a secure
channel, in Main Mode with six messages or Aggressive Mode with three. Its "Phase 2" (Quick Mode)
takes three messages per child SA. IKEv2 keeps the same two-level idea, IKE SA then child SA, in fewer
messages. People still say "phase 1" for the IKE SA and "phase 2" for the child SA.

### Why IKEv1 was replaced

IKEv1 was spread over three documents. The one that defines the exchanges offered several ways to do the same
job. Its initial exchange had eight different
forms, depending on the mode and on how the peers authenticated. That is a lot to implement, to test and to get
wrong.

IKEv2, published in December 2005, set out to fix that. Its list of goals reads like a list of complaints
([RFC 7296 Appendix A](https://www.rfc-editor.org/rfc/rfc7296.html#appendix-A)):

- **One document** instead of three.
- **One initial exchange** of four messages instead of eight variants. The method of authentication now changes
  only the authentication payload.
- **Fewer round trips.** The first child SA is set up along the way.
- **Fewer error states.** Every message is acknowledged and numbered.
- **A stand against floods.** A responder does no significant work until it knows that the initiator can receive
  at the address it claims.

The price was compatibility: IKEv2 is not backward compatible with IKEv1, so both ends must change together
([RFC 7296 §1](https://www.rfc-editor.org/rfc/rfc7296.html#section-1)). By this lesson's own reasoning, that probably
helps to explain why the old version lasted so long.

In April 2023 the Internet Engineering Task Force (IETF), which publishes these standards, declared IKEv1 historic. Its reasons were practical: the
code no longer gets attention, the algorithms in use are dated, and some servers could be misused to amplify
an attack on others ([RFC 9395 §3](https://www.rfc-editor.org/rfc/rfc9395.html#section-3)).

<details class="deeper"><summary>Going deeper: who wrote IKEv1</summary>

**IKEv1.** Its three documents date from November 1998. D. Harkins and D. Carrel of Cisco Systems wrote the
one that defines the exchanges ([RFC 2409](https://www.rfc-editor.org/rfc/rfc2409.html)).

</details>

### Choosing how to authenticate

By this lesson's own reasoning, a PSK is quick to set up and a certificate is quick to grow. With PSKs, each pair of peers needs its own secret at
both ends. With certificates, each router has one identity, and trusts whoever its certificate authority has
vouched for. In return, you have to run that authority, renew certificates and revoke those of lost devices.

If you do use a PSK, make it random. IKEv2 doesn't protect a guessable one against someone who tries a
dictionary of likely passwords. The standard calls a key made only from a user-chosen password
"typically insecure" ([RFC 7296 §2.15](https://www.rfc-editor.org/rfc/rfc7296.html#section-2.15)).
The two sides need not use the same method: one may prove itself with a certificate and the other with a PSK.

```show
title: Four messages to a working tunnel
text: IKE_SA_INIT and IKE_AUTH between hq and branch, as both charon logs recorded them in one run of wan-ipsec-site-to-site. pc1's first ping started it.
simplifies: The Internet between them is left out. The payload lists are trimmed to the ones this lesson explains (the log also lists support notifications such as FRAG_SUP and MOBIKE_SUP). Sizes are the UDP payloads charon logged.
scene:
  type: ladder
  parties: [{hq: "hq, initiator"}, {branch: "branch, responder"}]
  from: "throwaway run of wan-ipsec-site-to-site, strongSwan 5.9.13 charon.log and swanctl on both ends"
simulate:
  - caption: pc1's first ping matches hq's policy for 10.2.0.0/24, which has no SA yet. The kernel drops it and asks charon for keys (an acquire for reqid 1).
    mark: {hq: {text: "no SA: acquire", tone: warn}}
  - caption: hq offers its proposals with its Diffie-Hellman public value (KE) and a nonce (No), in the clear on UDP 500, and picks its IKE SPI.
    send:
      - {from: hq, to: branch, label: "agree keys: IKE_SA_INIT request 0", pdu: {proto: "IKE_SA_INIT request", Dst port: "UDP 500", Size: "264 bytes", Payloads: "SA KE No N(NATD_S_IP) N(NATD_D_IP)", Initiator SPI: "6e9e0ffde993ff37", Responder SPI: "0"}}
  - caption: branch picks a proposal and answers with its own DH value and nonce. Both can now compute the same keys; nobody has proved who they are yet.
    send:
      - {from: branch, to: hq, label: "keys agreed: IKE_SA_INIT response 0", pdu: {proto: "IKE_SA_INIT response", Size: "272 bytes", Chosen: "AES_GCM_16_256/PRF_HMAC_SHA2_256/ECP_256", Responder SPI: "7342c3c259af5013"}, new: [Responder SPI]}
    mark: {hq: {text: "keys agreed", tone: info}, branch: {text: "keys agreed", tone: info}}
  - caption: hq sends its identity and an AUTH value made with the pre-shared key (PSK), plus the child SA's proposal and traffic selectors. All encrypted, and now on UDP 4500.
    send:
      - {from: hq, to: branch, label: "prove identity: IKE_AUTH request 1", pdu: {proto: "IKE_AUTH request", Dst port: "UDP 4500", Size: "313 bytes", Payloads: "IDi IDr AUTH SA TSi TSr", IDi: "hq.example.net", TSi/TSr: "10.1.0.0/24, 10.2.0.0/24"}}
  - caption: branch logs "authentication of 'hq.example.net' with pre-shared key successful", proves its own identity, and accepts the child SA. Both kernels install one SA per direction.
    send:
      - {from: branch, to: hq, label: "identity proven: IKE_AUTH response 1", pdu: {proto: "IKE_AUTH response", Size: "227 bytes", Payloads: "IDr AUTH SA TSi TSr", IDr: "branch.example.net"}}
    mark: {hq: {text: "child SA lans up", tone: ok}, branch: {text: "child SA lans up", tone: ok}}
  - caption: pc1's next pings travel as ESP, IP protocol 50. Each packet carries the receiver's SPI; hq sends with its out SPI c6d821c8, which is branch's in SPI. 2 of the 3 pings were answered.
    send:
      - {from: hq, to: branch, label: "encrypted ping (ESP spi c6d821c8)", pdu: {proto: "ESP (tunnel mode)", SPI: "0xc6d821c8", IP protocol: "50", Inner: "encrypted"}}
      - {from: branch, to: hq, label: "encrypted reply (ESP spi c5249195)", at: 0.8}
```

## ESP: what every packet carries

**ESP** (RFC 4303) is IP protocol number 50. In **tunnel mode**, used site to site, the whole
original packet is encrypted and a new outer IP header is put in front. **Transport mode** is used
when the two endpoints are the tunnel's own routers, as with Generic Routing Encapsulation (GRE)
over IPsec in the Dynamic Multipoint VPN (DMVPN) labs. There only the payload is protected, and
the original IP header stays.

Why does a gateway need tunnel mode? The packets it protects aren't its own. The far gateway has to receive them,
undo the encryption and pass them on, so each packet must be addressed to *that* gateway, with the real
destination kept inside. The architecture document gives this as a reason. If several gateways lead to
the same network, the packet must reach the one that holds the key. It gives a second: when a
packet is fragmented on the way, all the pieces must reach the same gateway
([RFC 4301 §4.1](https://www.rfc-editor.org/rfc/rfc4301.html#section-4.1)).

Tunnel mode costs one more IP header on every packet, 20 bytes for IPv4. Transport mode saves them, but works only
for traffic that starts and ends at the two IPsec devices themselves. GRE over IPsec fits: GRE has already added the
outer header, so a second one would be waste. Here too the same section names a price. IPsec now sees only GRE,
so it can no longer apply its access rules to the addresses inside.

<details class="deeper"><summary>Going deeper: were two modes worth having?</summary>

**Two modes.** Not everyone thought that two modes were worth having. Ferguson and Schneier found no documented reason for transport
mode in the 1998 standards, and recommended dropping it
([Ferguson and Schneier, §3.1](https://www.schneier.com/wp-content/uploads/2016/02/paper-ipsec.pdf)).

</details>

```figure
type: stack
title: An ICMP echo in an ESP tunnel-mode packet (AES-GCM, 16-byte tag)
layers:
  - {name: Outer IPv4, bytes: 20, note: "198.51.100.2 → 203.0.113.2, proto 50", about: "The underlay header: the two gateways' public addresses"}
  - {name: ESP header, bytes: 8, note: "SPI + sequence", highlight: true, about: "Not encrypted, but covered by the integrity tag"}
  - {name: IV, bytes: 8, note: "per packet", about: "Initialization vector: makes every packet encrypt differently"}
  - {name: Inner IPv4, bytes: 20, note: "10.1.0.10 → 10.2.0.10", about: "The original packet starts here, encrypted"}
  - {name: ICMP echo, bytes: 64, about: "The ping's header and data, encrypted"}
  - {name: Padding + trailer, bytes: 4, note: "2 pad, pad length, next header 4", about: "Padding makes the encrypted part a multiple of 4 bytes; next header 4 means 'an IPv4 packet is inside' (tunnel mode)"}
  - {name: ICV, bytes: 16, note: "integrity tag", highlight: true, about: "Integrity Check Value: any change to ESP header or payload makes it fail"}
```

```figure
type: header
title: ESP header
note: "Layout from RFC 4303."
fields:
  - {name: Security Parameters Index, short: SPI, bits: 32, value: "0xca35bbca", highlight: true, about: "Chosen by the receiver; tells it which SA and key to use"}
  - {name: Sequence Number, short: Seq, bits: 32, value: 1, about: "Counts up by one per packet; the receiver rejects repeats (anti-replay)"}
```

Reading those fields as defenses:

- An eavesdropper sees the outer addresses, the SPI, the sequence number and the length. Nothing
  else.
- Change one bit and the Integrity Check Value (ICV) check fails; the receiver drops the packet without replying.
- Record a packet and send it again: the sequence number has been seen, so the receiver's
  **anti-replay window** drops it.
- The 84-byte ping became 140 bytes on the wire: 20 + 8 + 8 + 84 + 4 + 16. That overhead is why
  tunnels lower the usable Maximum Transmission Unit (MTU).

<details class="deeper"><summary>Going deeper: sequence numbers, the replay window and lifetimes</summary>

The 32-bit sequence number starts at 1 for each new SA. While anti-replay is on, which is the default, it must never wrap: a sender that would reach 2^32 must rekey first. How soon a sender gets there depends only on its packet rate: 2^32 (about 4.3 billion) divided by packets per second. At one million packets per second, for example, that is about 72 minutes. So on busy links it is a real limit. RFC 4303 adds **Extended Sequence Numbers** for this: a 64-bit counter. Only its low 32 bits travel in the packet; both sides track the high half. It is negotiated in the child SA proposal.

The receiver keeps a sliding **anti-replay window**. RFC 4303 §3.4.3 requires at least 32 packets and recommends 64 as the default; strongSwan's `replay_window` defaults to 32. A packet whose number is inside the window and not yet seen is accepted; a duplicate, or one older than the window, is dropped. That is why heavy reordering, for example by per-packet load balancing in the underlay, can cause "replay" drops with no attacker involved. RFC 4301 names reordering from changed Differentiated Services Code Point (DSCP) values, the priority marks in the IP header, as one cause ([RFC 4301 §4.1](https://www.rfc-editor.org/rfc/rfc4301.html#section-4.1)).

By this lesson's own reasoning, the window is a compromise. IP is allowed to deliver packets out of order, so the receiver can't simply insist on the next number. It also can't remember every number it has ever seen. A window accepts some disorder and needs only a small, fixed amount of memory. A larger one tolerates more reordering. The check is also cheap: a duplicate can be thrown away before any decryption ([RFC 4303 §3.4.3](https://www.rfc-editor.org/rfc/rfc4303.html#section-3.4.3)). The window moves forward only after the integrity check has passed, so a forged packet with a huge number can't push it ahead.

SAs also expire by time and by volume. In the output above, `rekeying in 3284s, expires in 3956s` shows strongSwan's soft and hard lifetimes. strongSwan starts a rekey before the hard limit, minus a random `rand_time`, so both peers rarely rekey at the same moment.

</details>

There is also the **Authentication Header (AH)**, IP protocol 51, which gives integrity without
encryption. It breaks through Network Address Translation (NAT) and is rarely used. The labs use
ESP only.

### Why ESP won over AH

Why were there two protocols in the first place? In the first version of 1995, ESP was for secrecy and AH was for proof of origin.
RFC 1825 gives a reason of its time: some places regulated encryption, and a header without any
could be used even there
([RFC 1825 §1.3](https://www.rfc-editor.org/rfc/rfc1825.html#section-1.3)).

AH also tried to do something that ESP doesn't: protect the outer IP header. That turned out to be more trouble than
it was worth. Routers change some header fields on the way, so AH has to know which ones to skip
([The Evolution of IPsec](https://www.cs.columbia.edu/~smb/talks/why-ipsec.pdf)). A NAT changes the
addresses, which AH does cover, so the check fails
([RFC 3715 §2.1](https://www.rfc-editor.org/rfc/rfc3715.html#section-2.1)). ESP leaves the outer header out of its check, and so
survives the change of address.

Meanwhile ESP gained integrity protection of its own, and can even be used without encryption. In December 2005 the
architecture made AH optional, because experience had shown very few cases that ESP couldn't cover
([RFC 4301 §3.2](https://www.rfc-editor.org/rfc/rfc4301.html#section-3.2)). The outer header's address is unprotected as a
result. Bellovin's reason is that the addresses don't need protecting, because they are bound to the SPI
([The Evolution of IPsec](https://www.cs.columbia.edu/~smb/talks/why-ipsec.pdf)).

## NAT traversal

Most homes and many offices sit behind **NAT**: one public address
shared by many devices, with the NAT router rewriting source addresses and ports as packets leave.
Plain ESP breaks there, for two reasons. ESP has no ports, so a NAT that tells flows apart by port
cannot map replies back. And an IKE peer that sees an address it did not expect cannot know a NAT
changed it.

This was a serious problem, because staff working from home or from hotels were one of IPsec's main purposes
([RFC 3715 §1](https://www.rfc-editor.org/rfc/rfc3715.html#section-1)). The same document's list of conflicts shows why NAT is so awkward for ESP. A web
connection has port numbers that the NAT can rewrite. ESP has only the SPI, and the SPIs for the two directions are
chosen independently. So when a packet comes back, the NAT has nothing that tells it which inside host it is for.

IKEv2 detects NAT in IKE_SA_INIT. Each side sends **NAT detection** hashes of the address and
port it thinks it is using. The other side computes the same hash from what actually arrived. If
the two don't match, a NAT is in between. Both sides then **float** (move) to UDP port 4500 for everything after. They also wrap each ESP packet in a UDP header. This is
**NAT Traversal (NAT-T)**, RFC 3948.

The solution gives the NAT what it already understands: an ordinary UDP flow with ports. The cost is 8 more bytes
on every packet, and a mapping that has to be kept alive. RFC 7296 chose it knowingly, as slightly less
efficient but easier for NATs to process
([RFC 7296 §2.23](https://www.rfc-editor.org/rfc/rfc7296.html#section-2.23)).

Why move to a new port, when IKE already runs over UDP? Because some NATs tried to help. They recognized port 500 and
treated it specially, for example by leaving the source port alone, which fails as soon as two clients
behind the same NAT use the same gateway. IKE has no way to find out what a particular NAT does, so the simplest answer was to
leave port 500 as early as possible
([RFC 3947 §4](https://www.rfc-editor.org/rfc/rfc3947.html#section-4)).

```figure
type: stack
title: ESP behind a NAT (UDP-encapsulated)
note: "Encapsulation from RFC 3948."
layers:
  - {name: Outer IPv4, bytes: 20, note: "NAT's public address → hq", about: "The NAT rewrote the source address"}
  - {name: UDP, bytes: 8, note: "port 4500", highlight: true, about: "Gives the NAT ports to track; IKE and ESP share it"}
  - {name: ESP header, bytes: 8, note: "SPI never zero", about: "IKE packets on port 4500 start with four zero bytes instead, the non-ESP marker"}
  - {name: "IV, payload, ICV", bytes: 112, about: "Unchanged from plain ESP: the same ping as above"}
```

A NAT forgets idle UDP mappings. So the peer behind it sends a one-byte **NAT-T keepalive**
(`0xFF`), every 20 seconds by default in strongSwan, when it has sent nothing else. Lab `wan-ipsec-nat-traversal` captures all of
this on a real NAT.

<details class="deeper"><summary>Going deeper: who named NAT a barrier</summary>

**NAT.** In March 2004 B. Aboba and W. Dixon of Microsoft called NAT a major barrier to using IPsec from home
or from hotels ([RFC 3715 §1](https://www.rfc-editor.org/rfc/rfc3715.html#section-1)).

</details>

## Rekeying and dead peers

Keys don't live forever. RFC 7296 §2.8 says an SA's keys should be used for a limited time and a
limited amount of data. Once its lifetime is over, the SA must not be used. So a tunnel that runs
for months is really a chain of child SAs, each replaced before it expires. This is
**make-before-break**: the replacement is built first, traffic moves to it, and only then is the
old one deleted (§2.8: "when the new one is established, delete the old one").

By this lesson's own reasoning, it is like changing the locks regularly: the less data one key protects, the less
there is to lose with it. The cost is a little work at each change, and one more thing that can fail: a rekey that
goes wrong shows up as a tunnel that dies hours after it came up.

Who decides when? In IKEv1 the two sides negotiated the lifetime. In IKEv2 each side simply applies its own, and the
side with the shorter one ends up asking
([RFC 7296 §2.8](https://www.rfc-editor.org/rfc/rfc7296.html#section-2.8)). That is one setting fewer that must match.

A child SA rekey is one CREATE_CHILD_SA exchange inside the existing IKE SA (§1.3.3). The request
carries:

- a `REKEY_SA` notification naming the SPI of the SA it replaces;
- a fresh proposal and nonce;
- optionally a new Diffie-Hellman value (with it, the new keys have PFS);
- the same traffic selectors.

The new SA gets new SPIs in both directions. So in `swanctl --list-sas` a rekey shows up as new
`in`/`out` numbers, and a counter that starts again from zero.

```show
title: A child SA is rekeyed, make before break
text: One rekey of the child SA any on hq, from a throwaway run of wan-ipsec-rekey-dpd with rekey_time 60s, as charon logged it and swanctl listed it.
simplifies: The Internet between them is left out, and all of it happened within one second, 09:52:06. The rekey-dpd lab's tunnel is route-based, so its traffic selectors are 0.0.0.0/0, not the LANs.
scene:
  - type: ladder
    parties: [{hq: "hq, initiator"}, {branch: "branch, responder"}]
    from: "throwaway run of wan-ipsec-rekey-dpd, strongSwan 5.9.13 charon.log on hq"
  - type: table
    from: "throwaway run of wan-ipsec-rekey-dpd, swanctl --list-sas --ike branch-vti on hq"
tables:
  "hq: child SAs named any":
    columns: [SA, in SPI, out SPI, state]
    rows:
      - ["#5", cdb9ebd4, c215bc33, INSTALLED]
simulate:
  - caption: Traffic uses child SA number 5. swanctl says it rekeys in 54 s and expires in 64 s; the gap is the safety margin.
    mark: {"hq: child SAs named any": {"#5": info}}
  - caption: At the soft limit the kernel tells charon, which logs "creating rekey job for CHILD_SA ESP/0xcdb9ebd4", the old SA's in SPI.
    mark: {hq: {text: "time for new keys", tone: warn}}
  - caption: hq asks for a replacement inside the IKE SA. REKEY_SA names the SA it replaces, and KE carries a fresh DH value, so the new keys owe nothing to the old ones.
    send:
      - {from: hq, to: branch, label: "new keys: CREATE_CHILD_SA request 2", pdu: {proto: "CREATE_CHILD_SA request", Size: "269 bytes", Payloads: "N(REKEY_SA) SA No KE TSi TSr"}}
  - caption: branch accepts. hq logs number 6 established, inbound then outbound, while number 5 still exists. For a moment it holds both.
    send:
      - {from: branch, to: hq, label: "accepted: CREATE_CHILD_SA response 2", pdu: {proto: "CREATE_CHILD_SA response", Size: "257 bytes", Payloads: "SA No KE TSi TSr"}}
    tables: {"hq: child SAs named any": {set: [["#6", c4689544, c554e6d4, INSTALLED]]}}
    mark: {"hq: child SAs named any": {"#5": null, "#6": ok}, hq: {text: "new SA any{6} up", tone: ok}}
  - caption: Only then does hq close number 5 and tell branch, with a Delete payload (D) in an INFORMATIONAL exchange. branch answers with its own Delete for the other direction.
    send:
      - {from: hq, to: branch, label: "delete old SA: INFORMATIONAL 3 [D]", pdu: {proto: "INFORMATIONAL request", Size: "69 bytes", Payloads: "D (ESP SPI cdb9ebd4)"}}
      - {from: branch, to: hq, label: "deleted: INFORMATIONAL 3 [D]", at: 0.8, pdu: {proto: "INFORMATIONAL response", Payloads: "D (ESP SPI c215bc33)"}}
    tables: {"hq: child SAs named any": {del: ["#5"]}}
  - caption: swanctl now lists number 6 alone, with the same reqid 1, and its algorithm line reads ESP:AES_GCM_16-256/ECP_256, because these keys came from their own DH exchange.
    mark: {hq: {text: "any{6}, reqid 1", tone: ok}}
```

If both peers start the same rekey at once, each builds a new SA. RFC 7296 §2.8.1 settles it: the
SA created with the lowest of the four nonces is closed by the endpoint that created it, so both keep the same one.
strongSwan subtracts a random amount (`rand_time`) from the rekey time to make such collisions rare.

**Dead peers.** ESP has no "connection". If `branch` loses power, `hq` keeps encrypting packets
into a tunnel nobody decrypts. IKEv2's liveness check (RFC 7296 §2.4) is an empty, encrypted
INFORMATIONAL request. Every IKE request must be answered, so silence after the usual
retransmissions means the peer is gone.

**Why ask only when it's quiet?** The approach was first described for IKEv1. Without a check, a dead peer went unnoticed until the next rekey. The obvious cure, a regular
hello from every peer, is a heavy load for a gateway with large numbers of tunnels. But arriving traffic already
proves that the peer is alive. So the gateway asks only when it has heard nothing for a while
([RFC 3706 §3 and §5.6](https://www.rfc-editor.org/rfc/rfc3706.html#section-3)).

**Why not trust an error message?** The network may well report that the peer is unreachable, but anyone can forge
such a report. IKEv2 forbids an endpoint to declare its peer dead on the strength of an unprotected message. It may only
take it as a hint to go and ask ([RFC 7296 §2.4](https://www.rfc-editor.org/rfc/rfc7296.html#section-2.4)).

That caution is why detection is slow. The same section suggests at least a dozen retransmissions over several
minutes before giving up, though it leaves the numbers to the implementation. By this lesson's own reasoning, giving up early has
its own cost: a short outage would tear down a tunnel that was about to recover.

strongSwan calls this DPD. After `dpd_delay` with nothing received, it sends the probe.
`dpd_action` decides what happens when the probe fails: `clear`, `trap` or `restart`. Detection
is not fast by IPsec standards. In `wan-ipsec-rekey-dpd`, with `dpd_delay = 5s` and shortened
retransmissions, it takes about 29 seconds. That is why tunnels that carry routing can also run
Bidirectional Forwarding Detection (BFD), a fast hello protocol, inside them.

<details class="deeper"><summary>Going deeper: who described Dead Peer Detection</summary>

**Dead Peer Detection.** G. Huang, S. Beaulieu and D. Rochefort of Cisco Systems described it for IKEv1 in
February 2004 ([RFC 3706](https://www.rfc-editor.org/rfc/rfc3706.html)).

</details>

## The other road: WireGuard

WireGuard answers the same four jobs with nearly every choice in this lesson removed. There are no proposals, no
modes and no lifetimes to configure. While traffic flows, a new key is agreed about every two minutes
([Donenfeld, §6](https://www.wireguard.com/papers/wireguard.pdf)). What you lose is the freedom to choose: the paper
says WireGuard intentionally lacks cipher agility, so if holes are found in its primitives, all endpoints must update
([Donenfeld, §1](https://www.wireguard.com/papers/wireguard.pdf)). By this lesson's own reasoning, IPsec's generality is
the price of joining equipment from many vendors, and WireGuard's simplicity is the reward for not trying to. The module's first
lesson tells how it came about.

## Seen in a running lab

In `wan-ipsec-site-to-site`, the `swanctl --list-sas` output near the top of this lesson came from
`hq`. In a later run the SPIs were new (`in cc191acb`, `out cd27290c`), and the kernel showed the
child SA they name (keys trimmed):

```text
hq$ ip xfrm state
src 198.51.100.2 dst 203.0.113.2
	proto esp spi 0xcd27290c reqid 1 mode tunnel
	replay-window 0 flag af-unspec
	aead rfc4106(gcm(aes)) ... 128
...
src 203.0.113.2 dst 198.51.100.2
	proto esp spi 0xcc191acb reqid 1 mode tunnel
	replay-window 32 flag af-unspec
...
hq$ ip xfrm policy
src 10.1.0.0/24 dst 10.2.0.0/24
	dir out priority 375423
	tmpl src 198.51.100.2 dst 203.0.113.2
		proto esp spi 0xcd27290c reqid 1 mode tunnel
...
```

`ip xfrm state` is the Security Association Database: one entry per direction. The outbound one
has the same SPI as `out` above. `rfc4106(gcm(aes))` with `128` is AES-GCM with a 128-bit
(16-byte) ICV, and the inbound SA keeps a 32-packet anti-replay window. `ip xfrm policy` is the
Security Policy Database. It says traffic from `10.1.0.0/24` to `10.2.0.0/24` must leave as ESP
between the two public addresses. Then `pc1` pings `pc2`
(`10.2.0.10`), captured on the link from `hq` to `isp`:

```text
$ labctl capture -c 4 wan-ipsec-site-to-site isp eth1
...
23:01:58.628940 aa:c1:ab:53:70:0e > aa:c1:ab:ac:a1:74, ethertype IPv4 (0x0800), length 154: (tos 0x0, ttl 64, id 0, offset 0, flags [DF], proto ESP (50), length 140)
    198.51.100.2 > 203.0.113.2: ESP(spi=0xcd27290c,seq=0x4), length 120
23:01:58.629024 aa:c1:ab:ac:a1:74 > aa:c1:ab:53:70:0e, ethertype IPv4 (0x0800), length 154: (tos 0x0, ttl 63, id 3917, offset 0, flags [none], proto ESP (50), length 140)
    203.0.113.2 > 198.51.100.2: ESP(spi=0xcc191acb,seq=0x4), length 120
...
```

The Internet service provider (ISP) sees only the gateways' addresses, IP protocol 50, the SPI
and a sequence number. The 84-byte ping became a 140-byte packet: 20 bytes of outer IP plus 120 of
ESP. The 120 bytes are 4 SPI + 4 sequence + 8 initialization vector (IV) + 88 encrypted bytes (the
84-byte ping plus the 2-byte trailer, padded) + a 16-byte ICV.

## What goes wrong and how you'd see it

When IKE refuses something it says why, in a Notify payload with a type number from RFC 7296
§3.10.1. strongSwan's log and `swanctl --initiate` print the name. The common ones:

| Notify (type) | Meaning | Usual cause |
|---|---|---|
| `NO_PROPOSAL_CHOSEN` (14) | No proposal in the request was acceptable | The two sides' `proposals` or `esp_proposals` share no algorithm set |
| `INVALID_KE_PAYLOAD` (17) | Right algorithms, wrong DH group in the key exchange payload | Not an error by itself: the initiator retries with the group named |
| `AUTHENTICATION_FAILED` (24) | The `AUTH` payload didn't verify | PSK differs, wrong identity selected the wrong PSK, certificate not trusted |
| `TS_UNACCEPTABLE` (38) | The responder won't accept those traffic selectors | `local_ts` on one side doesn't match `remote_ts` on the other |
| `SINGLE_PAIR_REQUIRED` (34) | The responder accepts only selectors for a single pair of addresses (§2.9) | Rare: the RFC says responders should narrow wide selectors instead |

Problems that IKE doesn't report:

- **IKE up, no traffic.** The SAs exist but packets don't use them: a route points elsewhere, or
  the traffic isn't covered by the selectors. The `in`/`out` byte counters in `swanctl --list-sas`
  stay at zero on one side.
- **Small packets fine, big ones lost.** ESP adds 56 bytes to the lesson's ping (with an IPv4 outer
  header and AES-GCM), more with NAT-T. The "packet too big" messages would tell the sender. If
  they are filtered, large transfers hang. The fix is to lower the tunnel's MTU, or to clamp the
  TCP maximum segment size.
- **Replay drops with no attacker.** Heavy reordering in the underlay pushes packets out of the
  anti-replay window (see the fold above).
- **Works one way only behind NAT.** The NAT mapping expires because keepalives are off or
  blocked. The side behind the NAT can still start traffic; the other side can't.

## Security lens

- **The PSK is the whole secret.** With PSK authentication, anyone who learns the key can pose as
  either side. Long random PSKs, a different one per peer pair, or certificates are the defense.
  The labs' PSKs (`lab-only-psk-...`) are lab-only test values.
- **Identities matter.** Matching on an identity like `branch.example.net` lets the responder pick
  the right key and policy. Some responders accept a remote address of `%any`, which peers behind
  NAT need. They rely on that identity check entirely.
- **Algorithms age.** Proposals list what a side accepts. Old algorithms are still found on
  equipment: the Data Encryption Standard (DES), Message Digest 5 (MD5) and DH group 2. They are
  a downgrade risk, so keep proposal lists short and current. Group 2 uses 1,024-bit numbers. Since
  September 2017 the guidance is that it should not be used, because it is weak against sufficiently funded attackers
  ([RFC 8247 §2.4](https://www.rfc-editor.org/rfc/rfc8247.html#section-2.4)).
- **IKE is a listening service.** UDP ports 500 and 4500 face the Internet, so they get scanned.
  Limiting which source addresses may reach them is cheap protection where peers have fixed
  addresses.

## Summary

- A VPN needs four jobs done: confidentiality, integrity, key agreement and authentication. Diffie-Hellman agrees a key with whoever answers, so authentication has to prove who that is.
- Because the traffic keys come from fresh private numbers, a pre-shared key stolen later can't open old recordings. This is perfect forward secrecy.
- The IKE SA protects the conversation between the two IKE daemons. Child SAs protect the user traffic, one SA per direction, and the receiver finds the right key by the SPI it chose itself.
- IKEv2 builds a tunnel in four messages. IKE_SA_INIT agrees algorithms and keys, and IKE_AUTH proves identities and sets up the first child SA.
- In tunnel mode ESP encrypts the whole original packet. An eavesdropper sees only the outer addresses, the SPI, the sequence number and the length.
- Plain ESP has no ports, so it breaks behind a NAT that tells flows apart by port. NAT traversal wraps it in UDP on port 4500, at the cost of 8 bytes per packet and a mapping to keep alive.
- Keys are replaced before they expire: the new SA is built first, and only then is the old one deleted. A peer that has gone quiet is asked whether it is still there.
- In Linux strongSwan negotiates and the kernel encrypts. Each half can be healthy while the other isn't, so look at both.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Diffie-Hellman (DH) | A way for two parties to agree a secret over a public channel | What the cryptography has to do |
| Perfect forward secrecy (PFS) | Stealing a long-term secret later doesn't reveal past traffic | What the cryptography has to do |
| Authenticated Encryption with Associated Data (AEAD) | A cipher that encrypts and makes the integrity tag in one step, such as AES-GCM | What the cryptography has to do |
| Security Association (SA) | What two peers have agreed: algorithms, keys, traffic and lifetime | Security associations: the shared state |
| Security Parameter Index (SPI) | A 32-bit number in each ESP packet, chosen by the receiver, that points to the SA | Security associations: the shared state |
| Traffic selector | The source and destination addresses that a child SA carries | Security associations: the shared state |
| Proposal | A set of algorithms that the initiator offers | IKEv2 step by step |
| Tunnel mode | The whole original packet is encrypted behind a new outer IP header | ESP: what every packet carries |
| Transport mode | Only the payload is protected, and the original IP header stays | ESP: what every packet carries |
| Anti-replay window | The receiver's memory of recent sequence numbers, used to drop repeats | ESP: what every packet carries |
| NAT traversal (NAT-T) | ESP wrapped in UDP port 4500, so that a NAT has ports to track | NAT traversal |
| Dead Peer Detection (DPD) | An empty request that a living peer must answer | Rekeying and dead peers |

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
- `wan-troubleshooting`: the module's final troubleshooting lab, where you find faults with these tools yourself.

## Reference

- Whitfield Diffie and Martin E. Hellman, ["New Directions in Cryptography"](https://ee.stanford.edu/~hellman/publications/24.pdf), IEEE Transactions on Information Theory, November 1976 (Hellman's own copy), §I and §III: keys sent ahead by private courier or registered mail, the cost and delay of key distribution as a barrier to business on networks, public key distribution by exchanging messages until a common key, which an eavesdropper cannot compute (What the cryptography has to do)
- John Ioannidis and Matt Blaze, [The swIPe IP Security Protocol](https://www.mattblaze.org/papers/swipe.id.txt), Internet-Draft, December 1993, §1: the case for security at the IP layer, and why key management was left out
- R. Atkinson, [RFC 1825](https://www.rfc-editor.org/rfc/rfc1825.html#section-1.3), "Security Architecture for the Internet Protocol", August 1995: AH and export rules (§1.3), the receiver chooses the SPI (§1.4), credits to swIPe and to US government work (Acknowledgements)
- Steven M. Bellovin, [Problem Areas for the IP Security Protocols](https://www.cs.columbia.edu/~smb/papers/badesp.pdf), Sixth USENIX UNIX Security Symposium, July 1996: the weaknesses of the first version, and encryption without integrity (§6)
- Steven M. Bellovin, [The Evolution of IPsec](https://www.cs.columbia.edu/~smb/talks/why-ipsec.pdf), slides, Columbia University: ancestors, constraints, sequence numbers, the choice of key management, AH, and the outcome
- S. Kent and R. Atkinson, [RFC 2406 §7](https://www.rfc-editor.org/rfc/rfc2406.html#section-7), "IP Encapsulating Security Payload (ESP)", November 1998: authentication and anti-replay fields moved into ESP itself
- Niels Ferguson and Bruce Schneier, [A Cryptographic Evaluation of IPsec](https://www.schneier.com/wp-content/uploads/2016/02/paper-ipsec.pdf), Counterpane Internet Security (evaluation done in February 1999): the committee process (§1), and the case against transport mode and AH (§3.1)
- S. Kent and K. Seo, [RFC 4301 §3.2 and §4.1](https://www.rfc-editor.org/rfc/rfc4301.html#section-4.1), "Security Architecture for the Internet Protocol", December 2005: why AH became optional, and the reasons for tunnel mode and limits of transport mode
- D. Harkins and D. Carrel, [RFC 2409](https://www.rfc-editor.org/rfc/rfc2409.html), "The Internet Key Exchange (IKE)", November 1998: IKEv1's Main, Aggressive and Quick Modes
- P. Wouters, [RFC 9395 §3](https://www.rfc-editor.org/rfc/rfc9395.html#section-3), April 2023: why IKEv1 was moved to historic status
- P. Wouters and others, [RFC 8221 §4](https://www.rfc-editor.org/rfc/rfc8221.html#section-4), October 2017: encryption must be authenticated, and combined ciphers are faster
- Y. Nir and others, [RFC 8247 §2.4](https://www.rfc-editor.org/rfc/rfc8247.html#section-2.4), September 2017: the status of Diffie-Hellman group 2
- B. Aboba and W. Dixon, [RFC 3715 §1 and §2](https://www.rfc-editor.org/rfc/rfc3715.html#section-2.1), "IPsec-Network Address Translation (NAT) Compatibility Requirements", March 2004: how NAT breaks AH and ESP
- T. Kivinen and others, [RFC 3947 §4](https://www.rfc-editor.org/rfc/rfc3947.html#section-4), January 2005: why IKE leaves port 500
- G. Huang, S. Beaulieu and D. Rochefort, [RFC 3706 §3 and §5.6](https://www.rfc-editor.org/rfc/rfc3706.html#section-3), February 2004: why Dead Peer Detection asks only when no traffic arrives
- Jason A. Donenfeld, [WireGuard: Next Generation Kernel Network Tunnel](https://www.wireguard.com/papers/wireguard.pdf), Network and Distributed System Security Symposium (NDSS) 2017, revision of June 2020: fixed algorithms (§1), timers and key rotation (§6)
- [RFC 7296](https://www.rfc-editor.org/rfc/rfc7296.html): IKEv2. Why IKE exists, and requests paired with responses (§1); perfect forward secrecy (§2.12); weak shared keys (§2.15); NAT (§2.23); changes from IKEv1 (Appendix A). Exchanges (§1); INVALID_KE_PAYLOAD retry (§1.2); child SA rekey with REKEY_SA (§1.3.3); liveness checks (§2.4); COOKIE (§2.6); make-before-break (§2.8) and simultaneous rekey (§2.8.1); selectors for a single pair (§2.9); key derivation (§2.13–2.15): SKEYSEED and the seven keys (§2.14), AUTH with a shared key (§2.15); child SA key material (§2.17); header and payloads (§3), header layout and exchange types (§3.1); Notify message types (§3.10.1)
- [RFC 4303](https://www.rfc-editor.org/rfc/rfc4303.html): ESP. Sequence numbers (§2.2), Extended Sequence Numbers (§2.2.1), anti-replay and the window size (§3.3.3, §3.4.3)
- [RFC 4106](https://www.rfc-editor.org/rfc/rfc4106.html): AES-GCM in ESP, 8-byte IV and 16-byte ICV; the reasons for choosing it (§1)
- [RFC 3948](https://www.rfc-editor.org/rfc/rfc3948.html): UDP encapsulation of ESP (NAT-T); the one-byte NAT-keepalive packet, value 0xFF (§2.3)
- [RFC 4555](https://www.rfc-editor.org/rfc/rfc4555.html): MOBIKE
- [strongSwan swanctl.conf documentation](https://docs.strongswan.org/docs/latest/swanctl/swanctlConf.html): proposals, lifetimes, `replay_window`
- [strongSwan strongswan.conf documentation](https://docs.strongswan.org/docs/latest/config/strongswanConf.html): `charon.keep_alive`, the NAT keepalive interval, default 20 s
- [strongSwan source, ike_sa.c](https://github.com/strongswan/strongswan/blob/master/src/libcharon/sa/ike_sa.c): the keepalive function, which sends a keepalive only when the SA is behind a NAT and has been idle for the interval
- Lab `wan-ipsec-rekey-dpd`: strongSwan `rand_time`, `dpd_delay`, `dpd_action` and the measured detection time of about 29 s
- Amazon Web Services, [What is AWS Site-to-Site VPN?](https://docs.aws.amazon.com/vpn/latest/s2svpn/VPC_VPN.html); Microsoft, [What is Azure VPN Gateway?](https://learn.microsoft.com/en-us/azure/vpn-gateway/vpn-gateway-about-vpngateways); Google Cloud, [Cloud VPN overview](https://cloud.google.com/network-connectivity/docs/vpn/concepts/overview): the three providers' site-to-site VPNs are IPsec (Introduction)
