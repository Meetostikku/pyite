# WPA2-Enterprise with PEAP

## Introduction

**The problem with one key.** A pre-shared key (PSK) answers "do you know the secret?", not "who are
you?". You cannot give alice her own credential, see that it was alice who joined, or disable just her
without changing the key for everyone.

**What enterprise Wi-Fi is.** Enterprise Wi-Fi gives each person their own login, checked by a
Remote Authentication Dial-In User Service (RADIUS) server before the access point lets them on. The
login is carried by the Extensible Authentication Protocol (EAP), and this lab's method is Protected
EAP (PEAP): a password check run inside an encrypted tunnel. Concepts explains each piece.

**Where it came from.** EAP and RADIUS both began on dial-up links; that story is in `wifi-reading-security`
("Enterprise Wi-Fi: a login, not a shared secret", fold "dial-up roots"). FreeRADIUS, the server in this lab, was started in 1999 by Miquel van Smoorenburg and
Alan DeKok ([freeradius.org](https://www.freeradius.org/about/)).

The authors of PEAP came from Microsoft, Cisco and Extundo
([PEAPv2 draft](https://www.ietf.org/archive/id/draft-josefsson-pppext-eap-tls-eap-10.txt)).

**Where this lab fits.** This is the first lab of the Enterprise series of the Wireless security
module. It follows the Personal series (`wifi-personal-wpa2` first), where everyone shared one key.
`wifi-enterprise-evil-twin` comes next and shows why the laptop must check the server it talks to, and
`wifi-enterprise-eap-tls` replaces the password with a certificate.

## Scenario

In `wifi-personal-wpa2` everyone shared one pre-shared key, so anyone who learned it was on the
network, and nobody could be told apart or turned off alone. This network is bigger: staff and
contractors on one local area network (LAN), each person on their own account. You will stand up a RADIUS (Remote Authentication
Dial-In User Service) server, make the access point `ap1` ask it before letting anyone on, log in as
**alice**, and then have the server drop each user into their own virtual LAN (VLAN).
The radios are simulated (`mac80211_hwsim`); every radio hears every other at the same strength.

| Node | Role | Address | Notes |
|---|---|---|---|
| laptop1 | station (alice, staff) | 192.168.10.10 on wlan0 | VLAN 10 after RADIUS assigns it |
| laptop2 | station (bob, contractor) | 192.168.20.10 on wlan0 | VLAN 20 after RADIUS assigns it |
| ap1 | access point + authenticator | 192.168.30.30 on eth1.30 | hostapd; wlan0 on the air, eth1 trunk to sw1 |
| sw1 | VLAN switch | — | trunks 10/20/30 |
| radius | authentication server | 192.168.30.10 | FreeRADIUS |
| r1 | inter-VLAN gateway | .1 in each VLAN | routes 10/20/30 |
| srv1 | server | 192.168.30.20 | what authorized users reach |

## Before you start

- From the Personal series: what a pre-shared key is, the four-way handshake, and why a recorded secret can be
  guessed offline.
- Virtual LANs: a trunk link carries several, each frame with a VLAN tag, and a router forwards between them.
- Certificates in general: a certificate authority signs a certificate, and a client that trusts the authority
  can check it.
- Helpful, not required: 802.1X on a wired switch. This lab explains the roles again.

## Concepts for this lab

Enterprise Wi-Fi answers "who are you?" with **802.1X**, a standard of the Institute of Electrical and
Electronics Engineers (IEEE) for port-based access control. It is the one you met on a wired switch in
`security-access-control-dot1x`, now carried over the air.

**Three roles, three conversations.** 802.1X names three parties:

- the **supplicant**, the device proving who it is (laptop1);
- the **authenticator**, the gatekeeper that blocks everything until the supplicant passes (ap1);
- the **authentication server**, which actually decides (radius).

Between supplicant and authenticator runs **EAP** (Extensible Authentication Protocol, defined in Request for Comments (RFC) 3748), a
thin framework that carries whatever authentication *method* the two agree on. Over the air, EAP travels inside **EAPOL** (EAP over LAN, IEEE 802.1X) frames.

Between authenticator and server runs
**RADIUS** (Remote Authentication Dial-In User Service, RFC 2865): the AP wraps each EAP message in a
RADIUS `Access-Request` and the server answers with `Access-Challenge` (keep going),
`Access-Accept` (let them on) or `Access-Reject` (turn them away). The AP is only a relay; it never
sees the password.

**The RADIUS shared secret.** The AP is a *client* of the RADIUS server, and the two share a secret of their own,
separate from any user's password. The secret never crosses the wire. Both ends use it to compute check values
that protect their packets ([RFC 2865 §1 and §3](https://www.rfc-editor.org/rfc/rfc2865.html#section-1)). A request that carries EAP must include one,
the Message-Authenticator, and a server drops a request whose value doesn't match, without any answer
([RFC 3579 §3.2](https://www.rfc-editor.org/rfc/rfc3579.html#section-3.2)).

**Why split the AP from the decision.** EAP's authors spell out the bargain. The access point needn't understand each method, so you can change
how people log in without touching a single AP, and accounts and policy sit in one place. In return, APs must
support 802.1X, the security is harder to analyze, and the key has to travel from server to AP
([RFC 3748 §2](https://www.rfc-editor.org/rfc/rfc3748.html#section-2)). There is an operational cost too: if the server is down, nobody new gets in.

**Why RADIUS runs over UDP.** Its authors chose the User Datagram Protocol (UDP) on
purpose. If one server doesn't answer, the client should try the next one; people will wait a few seconds to log in but not minutes; and each
request stands on its own ([RFC 2865 §2.4](https://www.rfc-editor.org/rfc/rfc2865.html#section-2.4)).

**Why PEAP.** The method here is **PEAP** (Protected EAP). It works in two phases. First the server
presents a Transport Layer Security (TLS) certificate and the supplicant builds a TLS tunnel to it, exactly like the server side of HTTPS (HyperText Transfer Protocol Secure).

Then, *inside* that tunnel, it runs **MSCHAPv2** (Microsoft Challenge-Handshake
Authentication Protocol v2, RFC 2759), a challenge/response check of the user's password. MSCHAPv2 on
its own is weak: its challenge and NT-Response (the client's reply) can be captured and cracked offline. Inside the TLS
tunnel nobody can read them, so the weak method becomes safe. The catch, which the next lab is about:
this only holds if the supplicant actually checks the server's certificate first.

**Why wrap one method in another.** EAP itself sends the user's name in the clear and protects neither the choice of method nor the final
success message. PEAP answers all of that at once by running EAP inside
TLS. Existing password methods could stay as they were ([PEAPv2 draft, §1](https://www.ietf.org/archive/id/draft-josefsson-pppext-eap-tls-eap-10.txt), an Internet-Draft
that expired without becoming an RFC).

That is also its appeal in practice: one certificate, on the server, and users keep the
passwords they have. The cost is that everything now rests on one check that the *client* has to make.

<details class="deeper"><summary>Going deeper: how weak is MSCHAPv2?</summary>

Bruce Schneier, Mudge and David Wagner analyzed it in 1999. Their finding fits in a sentence: it is only as strong as the
password the user picks, because someone who records the challenge and the response can test guesses against them
([Schneier, Mudge and Wagner 1999](https://www.schneier.com/wp-content/uploads/2015/12/paper-pptpv2.pdf)).

In 2012, after code exploiting the known weaknesses was published, Microsoft warned customers who used MSCHAPv2 on its own in virtual
private networks (VPNs), and recommended wrapping it in PEAP or moving to a more secure VPN tunnel
([Microsoft Security Advisory 2743314](https://learn.microsoft.com/en-us/security-updates/securityadvisories/2012/2743314)). It issued no patch, since the weakness is in the protocol itself. The wrapping is
what this lab builds.

RFC 4017, the list of requirements for EAP methods on wireless networks, asks for just what MSCHAPv2 lacks when it runs alone:
resistance to dictionary attacks ([RFC 4017 §2.2](https://www.rfc-editor.org/rfc/rfc4017.html#section-2.2)).

</details>

**Dynamic VLAN.** An `Access-Accept` can carry reply attributes. Three of them (RFC 3580) tell the AP
which VLAN to put the user in: `Tunnel-Type = VLAN`, `Tunnel-Medium-Type = IEEE-802` and
`Tunnel-Private-Group-Id = "10"`. So the server, not the switch port, decides the user's VLAN, and the
decision follows the person to any AP.

That last point is the example RFC 3580 gives: a wireless device can stay on the same VLAN as it moves
around a campus ([RFC 3580 §3.31](https://www.rfc-editor.org/rfc/rfc3580.html#section-3.31)). It buys you one network name instead of one per group. The cost is that the server, the AP
and the switch must now agree: a VLAN that the server names must also exist on the AP and on its trunk.

## Part 1 — The three roles and the RADIUS server

Nothing can authenticate until there is a server to decide. FreeRADIUS is installed on `radius`, and
the lab's certificate authority (CA) and the server's certificate (`CN=radius.lab`) are already built.
What is missing is the EAP method, the list of RADIUS clients (which APs may ask) and the users.

```show
title: EAP is relayed end to end; the password is only checked at the server
text: Step through alice's login. EAPOL on the air, RADIUS on the wire, one decision at the end.
simplifies: The TLS tunnel and MSCHAPv2 exchange are shown as single steps; Part 2 opens them up.
stage:
  nodes:
    sta: {at: [40, 120], kind: host, label: laptop1 (alice)}
    ap: {at: [300, 120], label: ap1}
    srv: {at: [560, 120], kind: server, label: radius}
  links:
    - {sta-ap: EAPOL}
    - {ap-srv: RADIUS}
simulate:
- caption: alice's laptop starts EAP; ap1 asks who it is.
  send:
    - {from: ap, to: sta, label: "EAP Request/Identity", color: "#1c7ed6"}
- caption: The laptop answers with the identity "alice". ap1 wraps it in RADIUS and asks the server.
  send:
    - {from: sta, to: ap, label: "EAP Identity: alice"}
    - {from: ap, to: srv, label: "Access-Request", color: "#1c7ed6", pdu: {proto: RADIUS Access-Request, User-Name: alice, NAS-Identifier: ap1}}
- caption: The server and laptop build a TLS tunnel and run MSCHAPv2 inside it (many messages, relayed).
  send:
    - {from: srv, to: ap, label: "Access-Challenge …", color: "#1c7ed6"}
    - {from: ap, to: sta, label: "EAP (PEAP) …", color: "#1c7ed6"}
- caption: The password checks out. The server says Accept, with alice's VLAN; ap1 opens the port.
  send:
    - {from: srv, to: ap, label: "Access-Accept VLAN 10", color: "#2b8a3e", pdu: {proto: RADIUS Access-Accept, User-Name: alice, Tunnel-Group-Id: "10"}}
    - {from: ap, to: sta, label: "EAP Success", color: "#2b8a3e"}
```

**Task 1.** On `radius`, configure FreeRADIUS for PEAP: set the EAP module's default method to `peap`
with MSCHAPv2 inside it, list `ap1` (and localhost) as RADIUS clients with the shared secret, add
**alice** and **bob** with their VLANs, and start the server. Apply the solution for Task 1, or write
it yourself in `/etc/raddb/mods-enabled/eap`, `/etc/raddb/clients.conf` and
`/etc/raddb/mods-config/files/authorize`.

**Observe.** The check self-tests the server from localhost with `radtest` and expects `Access-Accept`.
Run the **radius: last decisions** test to see the line the server logged.

Without a running server that knows alice, no login can ever complete: the authenticator has nobody to
ask, so it keeps the port shut. That is the whole point of 802.1X — the gate is closed by default.

```quiz
question: "ap1 relays EAP between laptop1 and radius. Where is alice's password actually checked?"
choices:
  - text: "On ap1, the authenticator"
    why: "The authenticator only relays EAP and wraps it in RADIUS; it never sees or checks the password."
  - text: "On radius, the authentication server"
    correct: true
    why: "The server runs the EAP method and makes the decision; the AP just enforces the Accept or Reject."
  - text: "On laptop1 itself"
    why: "The laptop proves it knows the password, but the server is what verifies the proof."
```

## Part 2 — PEAP: a weak method made safe inside TLS

Now put the network name, the Service Set Identifier (SSID), on the air as an enterprise network and watch alice log in. `ap1` becomes the
authenticator: `wpa_key_mgmt=WPA-EAP` tells it to run 802.1X instead of a pre-shared key, and
`auth_server_addr` points it at `radius`.

```show
title: PEAP phase 1 (TLS) then phase 2 (MSCHAPv2 inside it)
text: The server proves itself with a certificate; only then does the password travel.
simplifies: TLS is shown as three steps, not the full handshake; keying after success is left out.
stage:
  nodes:
    sta: {at: [60, 120], kind: host, label: laptop1}
    srv: {at: [520, 120], kind: server, label: radius}
  links:
    - {sta-srv: PEAP}
simulate:
- caption: Phase 1. The server sends its certificate; the laptop checks it (here it does not — see the next lab).
  send:
    - {from: srv, to: sta, label: "TLS: server certificate CN=radius.lab", color: "#1c7ed6", pdu: {proto: "TLS ServerHello/Certificate", Subject: "CN=radius.lab", Issuer: "PYITE lab CA"}}
- caption: The TLS tunnel is up. Everything after this is encrypted inside it.
  send:
    - {from: sta, to: srv, label: "TLS tunnel established", color: "#2b8a3e"}
- caption: Phase 2, inside the tunnel. MSCHAPv2 challenge and the laptop's NT-Response — unreadable to anyone listening.
  send:
    - {from: srv, to: sta, label: "MSCHAPv2 Challenge (in tunnel)", color: "#1c7ed6"}
    - {from: sta, to: srv, label: "MSCHAPv2 NT-Response (in tunnel)", color: "#1c7ed6"}
- caption: The response is correct. EAP Success leaves the tunnel in the clear.
  send:
    - {from: srv, to: sta, label: "EAP Success", color: "#2b8a3e"}
```

**Task 2.** Apply Task 2. It rewrites `ap1`'s hostapd config to WPA2-Enterprise pointing at the server
and starts it, then starts alice's supplicant on laptop1.

**Observe.** Run **alice: supplicant status**. You want `wpa_state=COMPLETED`, `EAP state=SUCCESS` and
`selectedMethod=25` — method 25 is PEAP (EAP method types are an IANA registry). Run **ap1: associated
stations** to see alice authorized on ap1, and **radius: last decisions** to see the server's
`Access-Accept` for alice. In the **Capture RADIUS on the ap1–sw1 link** test you will see the
`Access-Request`/`Access-Accept` pair cross the wire — and nothing of the password, which stayed in
the tunnel.

Method 25 in the status output is the proof PEAP ran: the laptop and server negotiated it, built TLS,
checked alice's MSCHAPv2 inside, and the server returned Success. If the certificate step had failed,
you would have seen EAP fail before any MSCHAPv2 — which is exactly the defense the next lab turns on.

```quiz
question: "Why is MSCHAPv2, known to be crackable offline, considered acceptable inside PEAP?"
choices:
  - text: "PEAP replaces MSCHAPv2 with a stronger password hash"
    why: "PEAP does not change MSCHAPv2; it runs it unchanged, just inside a tunnel."
  - text: "The MSCHAPv2 exchange runs inside a TLS tunnel, so an eavesdropper never sees the challenge or response"
    correct: true
    why: "The weakness is offline cracking of captured values; inside TLS they are never exposed to capture."
  - text: "MSCHAPv2 is only weak on wired networks"
    why: "Its weakness is in the algorithm, not the medium; the tunnel is what protects it."
```

## Part 3 — One identity, one VLAN

alice is staff and bob is a contractor; they should not land on the same network. With a single PSK
you would need two SSIDs and two keys. With 802.1X the server decides: its `Access-Accept` carries the
VLAN, and the AP tags the user's traffic onto it.

```show
title: The Access-Accept carries the VLAN
text: Two users, one SSID, two VLANs — chosen by the server.
simplifies: Addressing is static in this lab; production would run DHCP per VLAN.
stage:
  nodes:
    a: {at: [40, 60], kind: host, label: alice}
    b: {at: [40, 200], kind: host, label: bob}
    ap: {at: [280, 130], label: ap1}
    srv: {at: [520, 130], kind: server, label: radius}
  links:
    - a-ap
    - b-ap
    - {ap-srv: RADIUS}
simulate:
- caption: alice passes; the server returns VLAN 10.
  send:
    - {from: srv, to: ap, label: "Accept: VLAN 10", color: "#2b8a3e", pdu: {proto: RADIUS Access-Accept, User-Name: alice, Tunnel-Group-Id: "10"}}
  ports: {ap:a: {text: "VLAN 10", tone: ok}}
- caption: bob passes; the server returns VLAN 20. Same SSID, different VLAN.
  send:
    - {from: srv, to: ap, label: "Accept: VLAN 20", color: "#2b8a3e", pdu: {proto: RADIUS Access-Accept, User-Name: bob, Tunnel-Group-Id: "20"}}
  ports: {ap:b: {text: "VLAN 20", tone: ok}}
```

**Task 3.** Apply Task 3. It turns on `dynamic_vlan` in hostapd (so the AP honors the VLAN the server
returns), re-associates alice into VLAN 10, and starts bob, who lands in VLAN 20. Each laptop takes a
static address in its VLAN.

**Observe.** Run **ap1: associated stations**: alice shows `vlan_id=10`, bob `vlan_id=20`. Run **alice
reaches the server**: VLAN 10 routes through r1 to srv1 on VLAN 30. bob reaches the same server from
VLAN 20. alice and bob are now in different subnets, so anything between them has to go through r1. That is
where a policy would limit it; in this lab r1 routes between all three VLANs and filters nothing.

The server moved each person onto the right network the moment they proved who they were, with one
SSID and no shared secret anywhere.

```quiz
question: "alice and bob join the same SSID but end up on different VLANs. What decided that?"
choices:
  - text: "The switch port each laptop is plugged into"
    why: "They are wireless; there is no per-user switch port. The AP shares one radio."
  - text: "The Tunnel-Private-Group-Id attribute in each user's Access-Accept from RADIUS"
    correct: true
    why: "RFC 3580's tunnel attributes let the server name the VLAN; the AP tags the user's frames onto it."
  - text: "The SSID name"
    why: "Both users joined the same SSID; the VLAN came from the server's reply, not the SSID."
```

## Summary

- You built a RADIUS server, made the access point ask it before letting anyone on, logged in two people by name, and had the server put each in their own VLAN.
- 802.1X has three roles. The supplicant proves who it is, the authenticator keeps the gate shut and relays, and the authentication server decides.
- EAP carries the login: in EAPOL frames over the air, and inside RADIUS packets on the wire. The access point never sees the password.
- PEAP first builds a TLS tunnel to a server that shows a certificate, then runs MSCHAPv2 inside it. Outside a tunnel, MSCHAPv2 can be captured and cracked offline.
- That protection holds only if the client checks the server's certificate. In this lab the laptop didn't.
- An Access-Accept can name the user's VLAN, so the decision follows the person to any access point. The access point and its trunk must carry that VLAN.
- Per-person credentials can be logged and switched off one at a time, which a shared key can't.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Supplicant | The device proving who it is | Concepts for this lab |
| Authenticator | The gatekeeper, here the access point, that blocks traffic until the login passes | Concepts for this lab |
| Authentication server | The RADIUS server that decides | Concepts for this lab |
| EAP | The framework that carries whichever login method the two sides agree on | Concepts for this lab |
| EAPOL | EAP carried in frames over the LAN or the air | Concepts for this lab |
| RADIUS | The protocol between the authenticator and the authentication server | Concepts for this lab |
| RADIUS shared secret | The secret the access point and the server share, used to protect their packets | Concepts for this lab |
| PEAP | A method that runs another login method inside a TLS tunnel | Concepts for this lab |
| MSCHAPv2 | A challenge and response check of the user's password | Concepts for this lab |
| Dynamic VLAN | A VLAN chosen by the server and named in its reply | Concepts for this lab |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check wifi-enterprise-peap
```

## Security lens

- A shared PSK cannot be attributed or revoked per person; 802.1X gives every user their own
  credential, a log line, and an off switch. See it: the **radius: last decisions** log names the user
  on every accept and reject.
- **We did not check the server's certificate.** laptop1's PEAP config has no `ca_cert`, so it will
  trust *any* server that offers one. An attacker can stand up a look-alike server and collect the
  MSCHAPv2 exchange. The `wifi-enterprise-evil-twin` lab does exactly this, then fixes it.
- MSCHAPv2's security rests entirely on the TLS tunnel. If the tunnel is built to an attacker, the
  password proof is handed straight to them — offline-crackable. EAP-TLS (`wifi-enterprise-eap-tls`)
  removes the password altogether.
- RADIUS shared secrets and the server's private key are the keys to the kingdom: anyone who can read
  them can impersonate the AP or the server. Keep them off shared storage and rotate them.

## Further consideration

1. The AP never learns the password, yet both the AP and the station end up with fresh encryption keys
   for the air link. Where do those keys come from in PEAP, how does the AP get its copy, and why must someone
   listening on the wire between the AP and the server not be able to read it?
2. Dynamic VLAN assignment makes the RADIUS server a single point of policy — and failure. What happens
   to users mid-session if the server goes away, and what would you put in place so that a RADIUS
   outage does not lock everyone out or let everyone on?

## Reference

- [RFC 3748](https://www.rfc-editor.org/rfc/rfc3748.html): EAP framework, Request/Response/Success/Failure (Parts 1–2).
- [RFC 2865](https://www.rfc-editor.org/rfc/rfc2865.html): RADIUS, Access-Request/Challenge/Accept/Reject (Part 1); §1 and §3, the shared secret (Concepts).
- [RFC 3579](https://www.rfc-editor.org/rfc/rfc3579.html): RADIUS support for EAP, §3.2, the Message-Authenticator (Concepts).
- [RFC 3580](https://www.rfc-editor.org/rfc/rfc3580.html): IEEE 802.1X RADIUS usage, the Tunnel-* VLAN attributes (Part 3).
- [RFC 2759](https://www.rfc-editor.org/rfc/rfc2759.html): MSCHAPv2 challenge/response (Part 2).
- [IANA EAP method types](https://www.iana.org/assignments/eap-numbers/eap-numbers.xhtml): method 25 PEAP, 13 EAP-TLS (Part 2).
- [FreeRADIUS mods-available/eap documentation](https://github.com/FreeRADIUS/freeradius-server/blob/v3.2.x/raddb/mods-available/eap): PEAP and tls-config (Part 1).
- [hostapd.conf documentation](https://w1.fi/cgit/hostap/plain/hostapd/hostapd.conf): ieee8021x, auth_server_addr, dynamic_vlan (Parts 2–3).
- [NIST SP 800-153](https://csrc.nist.gov/pubs/sp/800/153/final): guidelines for securing WLANs (Security lens).
- [RFC 4017](https://www.rfc-editor.org/rfc/rfc4017.html): requirements for EAP methods on wireless networks; §1.2, the server sends the session key to the authenticator (Concepts, Further consideration).
- [RFC 2548](https://www.rfc-editor.org/rfc/rfc2548.html#section-2.4): Microsoft's RADIUS attributes, §2.4, how the keys are carried, encrypted, to the AP (Further consideration).
- Palekar, Simon, Salowey, Zhou, Zorn and Josefsson, ["Protected EAP Protocol (PEAP) Version 2"](https://www.ietf.org/archive/id/draft-josefsson-pppext-eap-tls-eap-10.txt), Internet-Draft, 2004, expired (Concepts, Introduction).
- Schneier, Mudge and Wagner, ["Cryptanalysis of Microsoft's PPTP Authentication Extensions (MS-CHAPv2)"](https://www.schneier.com/wp-content/uploads/2015/12/paper-pptpv2.pdf), 1999 (Concepts).
- [Microsoft Security Advisory 2743314](https://learn.microsoft.com/en-us/security-updates/securityadvisories/2012/2743314) (2012): MSCHAPv2 without encapsulation (Concepts).
- [About FreeRADIUS](https://www.freeradius.org/about/): its founders and dates (Introduction).
