# WPA2-Enterprise with PEAP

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
| srv1 | server | 192.168.30.20 | what authorised users reach |

## Concepts for this lab

**The problem with one key.** A pre-shared key (PSK) answers "do you know the secret?", not "who are
you?". You cannot give alice her own credential, see that it was alice who joined, or disable just her
without changing the key for everyone. Enterprise Wi-Fi answers "who are you?" with **IEEE 802.1X**,
the same port-based access control (IEEE, the Institute of Electrical and Electronics Engineers, standard 802.1X) you met on a wired switch in `security-access-control-dot1x`, now carried over the air.

**Three roles, three conversations.** 802.1X names three parties:

- the **supplicant**, the device proving who it is (laptop1);
- the **authenticator**, the gatekeeper that blocks everything until the supplicant passes (ap1);
- the **authentication server**, which actually decides (radius).

Between supplicant and authenticator runs **EAP** (Extensible Authentication Protocol, defined in Request for Comments (RFC) 3748), a
thin framework that carries whatever authentication *method* the two agree on. Over the air, EAP travels inside **EAPOL** (EAP over LAN, IEEE 802.1X) frames. Between authenticator and server runs
**RADIUS** (Remote Authentication Dial-In User Service, RFC 2865): the AP wraps each EAP message in a
RADIUS `Access-Request` and the server answers with `Access-Challenge` (keep going),
`Access-Accept` (let them on) or `Access-Reject` (turn them away). The AP is only a relay; it never
sees the password.

**Why PEAP.** The method here is **PEAP** (Protected EAP). It works in two phases. First the server
presents a Transport Layer Security (TLS) certificate and the supplicant builds a TLS tunnel to it, exactly like the server side of HTTPS (HyperText Transfer Protocol Secure). Then, *inside* that tunnel, it runs **MSCHAPv2** (Microsoft Challenge-Handshake
Authentication Protocol v2, RFC 2759), a challenge/response check of the user's password. MSCHAPv2 on
its own is weak: its challenge and NT-Response can be captured and cracked offline. Inside the TLS
tunnel nobody can read them, so the weak method becomes safe. The catch, which the next lab is about:
this only holds if the supplicant actually checks the server's certificate first.

**Dynamic VLAN.** An `Access-Accept` can carry reply attributes. Three of them (RFC 3580) tell the AP
which VLAN to put the user in: `Tunnel-Type = VLAN`, `Tunnel-Medium-Type = IEEE-802` and
`Tunnel-Private-Group-Id = "10"`. So the server, not the switch port, decides the user's VLAN, and the
decision follows the person to any AP.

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
you would have seen EAP fail before any MSCHAPv2 — which is exactly the defence the next lab turns on.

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

**Task 3.** Apply Task 3. It turns on `dynamic_vlan` in hostapd (so the AP honours the VLAN the server
returns), re-associates alice into VLAN 10, and starts bob, who lands in VLAN 20. Each laptop takes a
static address in its VLAN.

**Observe.** Run **ap1: associated stations**: alice shows `vlan_id=10`, bob `vlan_id=20`. Run **alice
reaches the server**: VLAN 10 routes through r1 to srv1 on VLAN 30. bob reaches the same server from
VLAN 20, but alice and bob cannot reach each other directly — r1 only routes what its policy allows.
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
   for the air link. Where do those keys come from in PEAP, and why is it important that the AP cannot
   derive them from the RADIUS traffic alone?
2. Dynamic VLAN assignment makes the RADIUS server a single point of policy — and failure. What happens
   to users mid-session if the server goes away, and what would you put in place so that a RADIUS
   outage does not lock everyone out or let everyone on?

## Reference

- [RFC 3748](https://www.rfc-editor.org/rfc/rfc3748): EAP framework, Request/Response/Success/Failure (Parts 1–2).
- [RFC 2865](https://www.rfc-editor.org/rfc/rfc2865): RADIUS, Access-Request/Challenge/Accept/Reject (Part 1).
- [RFC 3580](https://www.rfc-editor.org/rfc/rfc3580): IEEE 802.1X RADIUS usage, the Tunnel-* VLAN attributes (Part 3).
- [RFC 2759](https://www.rfc-editor.org/rfc/rfc2759): MSCHAPv2 challenge/response (Part 2).
- [IANA EAP method types](https://www.iana.org/assignments/eap-numbers/eap-numbers.xhtml): method 25 PEAP, 13 EAP-TLS (Part 2).
- [FreeRADIUS mods-available/eap documentation](https://wiki.freeradius.org/config/EAP): PEAP and tls-config (Part 1).
- [hostapd.conf documentation](https://w1.fi/cgit/hostap/plain/hostapd/hostapd.conf): ieee8021x, auth_server_addr, dynamic_vlan (Parts 2–3).
- [NIST SP 800-153](https://csrc.nist.gov/pubs/sp/800/153/final): guidelines for securing WLANs (Security lens).
