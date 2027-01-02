# Zero-touch provisioning: a new branch joins by itself

## Introduction

**Where the series stands.** The `wan-overlay-mesh` series builds a Software-Defined Wide Area
Network (SD-WAN) overlay on six sites; its first lab, `wan-overlay-mesh-hub-spoke`, tells the
series' story. In `wan-overlay-mesh-controller` a controller took over the typing, for edges that
were already set up.

**The problem zero-touch provisioning solves.** A new branch edge still has to be set up by someone,
and sending a trained engineer to every site costs too much and does not scale. Zero-touch
provisioning (ZTP) lets a new device configure itself from the network, so the person who plugs it
in types nothing, or one short code. The hard part is trust, in both directions: the edge must know
it reached the real controller, and the controller must know the box is the one it expects.

**Where it came from.** The Internet Engineering Task Force (IETF) has written standards for this
problem, Secure Zero Touch Provisioning in 2019 and a voucher-based design in 2021. Their story is
in the reading `wan-reading-overlay-control`, in the fold "Going deeper: where the zero-touch
standards came from".

**Where this lab fits.** This is the fifth lab of the series, after `wan-overlay-mesh-controller`.
A fourth branch arrives from the warehouse and joins with a one-time token. The next lab,
`wan-overlay-mesh-segments`, splits the overlay into separate networks for staff and guests.

## Before you start

- The controller lab of this series: the intent, rendering and publishing, and the agent that pulls its configuration every 5 seconds.
- A WireGuard key pair: a private half that stays on the device and a public half that peers need.
- A certificate and the certificate authority (CA) that signs it, and a hash: a short value computed from a file, which changes if the file does.

## Scenario

A fourth branch opens in region B, with its own Local Area Network (LAN) and links to both providers of
the Wide Area Network (WAN). Its edge, `br4`, arrived from the warehouse and was plugged in by
someone who is not a network engineer: it has the agent and one small file, and nothing else. No
WireGuard key, no tunnels, no Border Gateway Protocol (BGP), though its Autonomous System (AS) number is
already planned. In this lab you add `br4` to the intent, give
the installer a one-time token, and let `br4` do the rest. Then you play the person who finds that token
on a sticky note and tries it again.

| Edge | Region | AS | Private WAN | Internet | LAN |
|---|---|---|---|---|---|
| `br4` | B | 65104 | `172.16.4.2` | `203.0.113.14` | `10.4.0.0/24` (`pc4` .10) |

The overlay is hub and spoke (from `wan-overlay-mesh-controller`), so `br4` will get tunnels to its
region's hub, `hub2`, over both transports.

## Concepts for this lab

### What zero-touch provisioning has to solve

Sending trained specialists to every site is cost prohibitive and does not scale
(Request for Comments (RFC) 8572, [§1](https://www.rfc-editor.org/rfc/rfc8572.html#section-1)). Zero-touch provisioning (ZTP) means a new device configures itself from
the network: nobody types a configuration on site.

The catch is where it configures from: RFC 8572 §4.3
calls a Dynamic Host Configuration Protocol (DHCP) server an untrusted source of bootstrapping data, so
what it supplies must be signed or treated as provisional.

RFC 8572 (Secure Zero Touch Provisioning) is a standard for this problem. In it, the device
authenticates the bootstrap
server and also identifies and authenticates itself to it (§5.3). The hard part isn't fetching a file, it is
trust in both directions:

- The new edge must know it reached the real controller, not someone who plugged a laptop into its broadband and answers on the
  controller's address; otherwise it would take its configuration, and its peers, from an attacker.
- The controller must know that this box is the `br4` it expects, not any box that asks to be `br4`.

| Question | This lab's answer | In products |
|---|---|---|
| Is that the real controller? | a CA certificate whose SHA-256 fingerprint the edge was shipped with | a vendor root certificate in the device, or a fingerprint in a bootstrap file |
| Is this the real `br4`? | a one-time token the controller issued for `br4` | a serial number registered in advance, a certificate made at the factory, or a one-time code |
| What does it get? | its own device secret, then its configuration | the same, plus software updates |

### The bootstrap file and the fingerprint

`/etc/sdwan/agent.json` on `br4` holds three things: the site name, the controller's address and the
SHA-256 fingerprint of the lab's CA certificate. A fingerprint is a hash of the
whole certificate: anyone can read it, nobody can make another certificate with the same one. So the
agent may fetch the CA certificate from anyone who answers, because it then hashes what it got and
compares. If the hashes match, it keeps the certificate as `/etc/sdwan/root.pem` and from then on accepts
only a server certificate signed by that CA. `step ca bootstrap` from smallstep does the same thing for its
own CA.

### The one-time token

Why use two different credentials, a short-lived token for enrollment and then a separate device secret for
daily calls, instead of one permanent password? This is the lab's own design choice, not a standard's. A
token that expires and works once leaves little to steal once it has been used.

`sdwan-ctl token br4` makes a random token, stores only its
hash with the site it is for, an expiry (one hour) and "unused", and prints it once. The installer types it
on `br4`.

At enrollment the controller checks the token's hash, the site, the expiry and the unused flag,
then marks it used and gives `br4` a device secret of its own, which `br4` sends with every later call. Once
used, the token is worthless, while the device secret identifies `br4` from then on and
can be revoked without touching any other edge.

### What the edge makes itself

Before enrolling, the agent runs `wg genkey`: `br4`'s private key is made on `br4` and never leaves it.
Generating the key on the edge means the controller only ever receives the public half.
Its public half goes to the controller in the agent's first report, and the controller adds `br4`'s tunnels
to the configurations of `hub2` from then on. The other edges' agents pick that up at their next call.

## Part 1: add the site and issue a token

```show
title: The controller gets ready for br4
text: Step through what the controller holds before br4 calls.
simplifies: The intent and token files are shown as tables of the fields that matter.
scene:
  type: table
  from: "wan-overlay-mesh-ztp, intent.yaml and tokens.json on ctl, run on Dec 23 (token ztp-test-br4-6f2c)"
tables:
  "intent: sites":
    columns: [site, region, wan]
    rows:
      - [hub2, b, "mpls, inet"]
      - [br3, b, "inet: nat"]
  "tokens.json":
    columns: [token hash, site, used]
    rows: []
simulate:
  - caption: br4 is added to the intent in region B, on both transports, and the intent is published.
    tables: {"intent: sites": {set: [[br4, b, "mpls, inet"]]}}
  - caption: sdwan-ctl token br4 stores the token's hash for br4, unused, and prints the token once.
    tables: {"tokens.json": {set: [["ad5e2b23…", br4, "no"]]}}
    mark: {"tokens.json": {"ad5e2b23…": ok}}
```

**Task 1.** On `ctl`, add `br4` to the intent, publish, and make a token for it:

```bash on:ctl
cat >> /etc/sdwan/intent.yaml <<'EOF'
  br4:
    {index: 4, as: 65104, region: b, router_id: 10.4.0.1, lan: 10.4.0.0/24,
     wan: {mpls: 172.16.4.2, inet: 203.0.113.14}}
EOF
sdwan-ctl render br4
sdwan-ctl publish
sdwan-ctl token br4
```

The last line prints the token, a random string such as `Bd3T0xJ9yv0Ftq_p`. Copy it: you are the person who
phones it to the installer. Then look at the fingerprint `br4` was shipped with, and the real one:

```bash on:ctl
step certificate fingerprint /etc/sdwan/root.pem
```

```bash on:br4
cat /etc/sdwan/agent.json
```

### What happened

`render br4` shows two tunnels, to `hub2` over each transport, so the intent is right before anything is
published. The token exists only as a hash on `ctl`: if someone reads `tokens.json`, they can't use what
they read. The two fingerprints are the same, `8b05665e…`: `br4` was shipped knowing which CA is the real
one, without a secret.

```quiz
question: "Why does the controller store only a hash of the token?"
choices:
  - text: "So that reading the controller's files doesn't give anyone a usable token"
    correct: true
    why: "The controller can check a token by hashing what it receives, without keeping the token itself, as with passwords."
  - text: "Because hashes are shorter to store"
    why: "Size doesn't matter here. A stored token could be stolen and used; a stored hash can't."
  - text: "So that br4 can check the token too"
    why: "br4 sends the token itself; only the controller checks it."
```

## Part 2: br4 enrolls and joins

```show
title: br4 enrolls with one token
text: Step through br4's enrollment and first configuration.
scene:
  type: ladder
  parties: [{br4: sdwan-agent on br4}, {ctl: sdwan-ctl on ctl}, {hub2: hub2}]
  from: "wan-overlay-mesh-ztp, sdwan-agent and sdwan-ctl, run on Dec 23"
simplifies: TLS handshakes and the 5-second calls of the other edges are left out.
simulate:
  - caption: br4 fetches the CA certificate without checking it, hashes it, and compares with its fingerprint. It matches.
    send: [{from: br4, to: ctl, label: "GET /v1/root (not checked yet)"}, {from: ctl, to: br4, label: "CA certificate"}]
    mark: {br4: "fingerprint ok"}
  - caption: br4 makes its own WireGuard key. From now on it accepts only a certificate signed by that CA.
    mark: {br4: "wg genkey"}
  - caption: It sends the token. The controller marks it used and answers with br4's own device secret.
    send: [{from: br4, to: ctl, label: "POST /v1/enroll (site, token)"}, {from: ctl, to: br4, label: "200: device secret"}]
  - caption: br4's agent reports its public key and fetches its configuration. hub2's agent gets br4's tunnels at its next call.
    send: [{from: br4, to: ctl, label: "POST /v1/report (public key)"}, {from: ctl, to: br4, label: "config: 2 tunnels to hub2"}, {from: hub2, to: ctl, label: "GET /v1/config"}, {from: ctl, to: hub2, label: "config: + wgm-br4, wgi-br4"}]
```

**Predict.** `br4` has no route to anything but its providers. How does it reach `ctl` at all?

**Task 2.** On `br4`, enroll with the token from Task 1, then start the agent:

```bash on:br4
sdwan-agent enroll <the token from Task 1>
sdwan-agent start
```

Wait ten seconds, then:

```bash on:ctl
sdwan-ctl log
```

```text
20:52:04 token issued for br4, valid for one enrollment within an hour
20:52:04 enrolled br4 from 203.0.113.14
20:52:05 br4: new public key YWqlqkbRKBzR…
```

Run a traceroute from `pc4` to `pc1`:

```bash on:pc4
traceroute -n 10.1.0.10
```

Expect five hops: `br4` (`10.4.0.1`), then `hub2`'s end of `br4`'s tunnel (`10.201.4.41`, or `10.202.4.41` over the
Internet), `hq`'s end of the hub-to-hub tunnel (`10.201.0.40` or `10.202.0.40`), `br1`'s end of `hq`'s tunnel
to it (`10.201.0.3` or `10.202.0.3`), and `pc1`. Which transport each hop uses depends on BGP's choice
between equal paths.

### What happened

`br4` reaches `ctl` over the underlay: its default route goes to its broadband provider, and `ctl` is on the
Internet. That answers the Predict, and it is why controllers are hosted where every edge's plain Internet
link can reach them.

The log shows the three steps from the controller's side: the enrollment from `br4`'s
public address, then a public key it had never seen. `br4`'s key (`YWql…`, yours will differ) was made on
`br4`. The traceroute crosses `hub2` (`10.201.4.41`) and `hq` (`10.201.0.40`) on its way to region A: `br4`
joined region B's hub, and nobody typed a tunnel.

```quiz
question: "br4's agent.json had the wrong fingerprint. What would have happened?"
choices:
  - text: "The agent stops before sending the token, and br4 doesn't join"
    correct: true
    why: "The agent compares the fingerprint first and sends nothing secret to a controller it can't verify."
  - text: "br4 joins anyway, because the token is right"
    why: "The token is never sent: the fingerprint check comes first, so a fake controller can't collect tokens."
  - text: "The controller rejects br4's certificate"
    why: "br4 has no certificate of its own here; it checks the controller's, not the other way round."
```

## Part 3: the same token, again

```show
title: A used token is refused
text: Step through a second enrollment with the same token.
scene:
  type: ladder
  parties: [{br4: second try}, {ctl: sdwan-ctl on ctl}]
  from: "wan-overlay-mesh-ztp, sdwan-agent and sdwan-ctl, run on Dec 23"
simplifies: The fingerprint check, which passes, is left out.
simulate:
  - caption: Someone runs the enrollment again with the token from the sticky note.
    send: [{from: br4, to: ctl, label: "POST /v1/enroll (site br4, same token)"}]
  - caption: The token's hash is there, for br4, but marked used. The controller refuses and logs it, with the address it came from.
    send: [{from: ctl, to: br4, label: "403: token already used", drop: "token already used"}]
    mark: {ctl: "logged"}
```

**Task 3.** Try the same token a second time, on `br4`:

```bash on:br4
sdwan-agent enroll <the same token>
```

```bash on:ctl
sdwan-ctl log | tail -2
```

### What happened

```text
20:52:24 refused enrollment of 'br4' from 203.0.113.14: token already used at 20:52:04
```

The second try is refused, and the log says when the token was used and where the new attempt came from.
`br4` keeps working: the refused attempt didn't touch its device secret. A stolen token is worth nothing
once the real device has used it, which is why tokens are one-time and short-lived. If the thief had been
first, the real `br4` would have been refused: the log line, and a site that never joined, would be the
alarm, and the fix is to revoke the thief's device secret and issue a new token.

```quiz
question: "A token was stolen and used by someone else before br4 came online. What do you see?"
choices:
  - text: "An enrollment for br4 from an address that isn't br4's, then br4's own attempt refused"
    correct: true
    why: "The controller logs the source address of every enrollment, so the first one gives the thief away."
  - text: "Nothing: the controller can't tell"
    why: "The real br4 is refused, and the log shows the earlier enrollment from somewhere else."
  - text: "Two br4 edges, both joined"
    why: "A token works once, so only the first enrollment succeeds."
```

## Summary

- You added a site to the intent and issued a one-time token, and the new edge did the rest without anyone typing a tunnel.
- Zero-touch provisioning has to solve trust in both directions: the edge must know the controller, and the controller must know the edge.
- The edge checks the controller by hashing the CA certificate it fetched and comparing it with the fingerprint it was shipped with, before it sends anything secret.
- The controller checks the edge by its token, which is valid for one site, once, for an hour.
- After enrollment the edge uses a device secret of its own, which can be revoked without touching any other edge.
- The edge made its own WireGuard key, and the controller only ever received the public half.
- The second try with the same token was refused, and the log recorded when the token was used and where the attempt came from.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Zero-touch provisioning (ZTP) | A new device configures itself from the network | What zero-touch provisioning has to solve |
| Bootstrap file | The small file the edge is shipped with: site name, controller address and fingerprint | The bootstrap file and the fingerprint |
| Fingerprint | A hash of the whole CA certificate, readable by anyone and not a secret | The bootstrap file and the fingerprint |
| One-time token | The code that lets one site enroll once, within an hour | The one-time token |
| Device secret | The credential the edge gets at enrollment and sends with every later call | The one-time token |
| Enrollment | The exchange in which the edge sends its token and gets its device secret | The one-time token |
| Revoke | Take back one edge's device secret so its calls are refused | The one-time token |

## Verify

```console
labctl check wan-overlay-mesh-ztp
```

## Security lens

- The token is the weak moment: anyone holding it within the hour can be `br4`. Send it apart from the box,
  keep its life short, and check `sdwan-ctl log` for an enrollment from an unexpected address.
- An attacker on `br4`'s broadband who answers on `ctl`'s address gets nothing: the fingerprint check fails
  before the token is sent. Test it in a lab by changing one character of the fingerprint.
- The controller grants every enrolled site what the intent says. A wrong intent (`br4` in region A) is
  a working configuration with the wrong policy: review intent changes like code.

## Further consideration

1. Products often register a device's serial number in advance instead of using a token. What does that
   change for the installer, and for a thief who steals the box?
2. How would you take `br4` out of service quickly if the box were stolen from the branch?

## Reference

- [RFC 8572](https://www.rfc-editor.org/rfc/rfc8572.html): Secure Zero Touch Provisioning (SZTP), a standard design for the same trust problem; §1 cost of site visits, §4.3 DHCP server as an untrusted source, §5.3 device authenticates the server and itself (Concepts); published April 2019 (Introduction)
- [RFC 8995](https://www.rfc-editor.org/rfc/rfc8995.html): Bootstrapping Remote Secure Key Infrastructure (BRSKI), bootstrapping a device's trust with a manufacturer's certificate (Concepts, Further consideration); published May 2021 (Introduction)
- smallstep, [`step ca bootstrap`](https://smallstep.com/docs/step-cli/reference/ca/bootstrap/): trusting a CA by its fingerprint (Concepts)
- [wg(8)](https://man7.org/linux/man-pages/man8/wg.8.html): `genkey` and `pubkey` (Concepts)
- The lab's `sdwan-agent` (`enroll()`) and `sdwan-ctl` (`/v1/enroll`): the checks this workbook describes, in code
- Lab runs on Dec 23: the log lines and the traceroute above
