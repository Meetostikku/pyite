# A guest network kept apart from the staff LAN

## Scenario

The office wants Wi-Fi for visitors. The easy way — hand out the staff passphrase — puts strangers
on the same network as the staff server and everyone's laptops. Instead there is a second access
point, `ap2`, broadcasting an **open** guest network, `pyite-guest`, with no password at all. Guests
(`phone` and `tablet`) join it and get addresses on their own subnet, 192.168.20.0/24, from the
gateway `gw`.

But "separate SSID" (Service Set Identifier, the network name) is not the same as "separate". As set
up, the gateway happily routes between the guest subnet and everything else, and the guest access
point (AP) lets guests talk to each other. A visitor can reach the staff server and other visitors'
devices. In this lab you confirm that, then add the two controls that actually contain a guest
network — client isolation at the AP and a firewall at the gateway — and finish by looking at what an
open network still leaks and how OWE (Opportunistic Wireless Encryption, branded Enhanced Open)
addresses it.

## Concepts for this lab

**A network name is not a boundary.** An SSID is only the name an access point announces. Two SSIDs
can lead to the same wire, and what a device on either one can reach is decided further on: by the
access point, which bridges wireless clients onto a local area network (LAN), and by the router or firewall, which decides
what crosses between subnets. Putting guests on their own SSID and their own subnet is the start of
separation, not the end of it.

**Two kinds of sideways traffic.** A guest can reach other things in two different ways, and each is
stopped in a different place:

| Traffic | Path | Stopped by |
|---|---|---|
| guest to another guest | inside the access point, which bridges its own clients to each other, never reaching the gateway | **client isolation** on the AP (`ap_isolate=1` in `hostapd`) |
| guest to the staff network or servers | through the gateway, which routes between subnets | a **firewall** on the gateway that allows the guest subnet out to the internet only |

**Default deny for guests.** The gateway rule follows the same idea as every firewall in this course:
say what guests may do (get an address, resolve names, reach the internet) and drop the rest, instead
of listing what they may not reach. A new internal subnet added later is then blocked for guests
without anyone remembering to add a rule.

**Open means unencrypted.** An open network has no password, and in plain 802.11 that also means no
encryption: every data frame goes over the air as it is. Separation decides who a guest can *reach*;
it does nothing about who can *read* a guest's traffic. Opportunistic Wireless Encryption (OWE,
Request for Comments (RFC) 8110) gives each client its own key without a password; Part 3 explains it.

## Part 1 — The guest network as it stands

Run **phone: Wi-Fi status and address** in Tests. `phone` is on the open network (`key_mgmt=NONE`,
no encryption) and has a DHCP (Dynamic Host Configuration Protocol) lease of 192.168.20.50 on its
own subnet. So far so good: guests should be on their own subnet behind the gateway.

Now run **phone: reach the staff server** and **phone: reach the other guest (tablet)**. Both
succeed. That is the problem. The guest subnet is just another subnet to `gw`, which routes between
all of them, so a guest can reach the staff server at 192.168.30.10. And because the guest AP bridges
all its clients together, one guest can reach another — fine for a home, wrong for a public network
where the "guests" are strangers.

```show
title: A guest reaches everything
text: An open guest SSID on its own subnet is still fully routed and bridged. Nothing yet stops a guest reaching the staff server or another guest.
simplifies: The DHCP exchange and the staff Wi-Fi are not drawn.
stage:
  nodes:
    phone: {at: [120, 60], label: phone, kind: host}
    tablet: {at: [120, 210], label: tablet, kind: host}
    ap2: {at: [340, 130], label: ap2, kind: router}
    gw: {at: [580, 130], label: gw, kind: router}
    srv1: {at: [820, 130], label: srv1, kind: host}
  links:
    - {phone-ap2: air}
    - {tablet-ap2: air}
    - ap2-gw
    - gw-srv1
simulate:
  - caption: "A guest reaches the staff server: gw routes the guest subnet to the server network with nothing in the way."
    send: [{path: [phone, ap2, gw, srv1], label: "to srv1", color: "#c92a2a"}]
  - caption: "A guest reaches another guest: the AP bridges its clients together."
    send: [{path: [phone, ap2, tablet], label: "to tablet", color: "#c92a2a"}]
```

```quiz
question: "phone and tablet are both on the open guest AP and can reach each other. Which device carries that traffic?"
choices:
  - text: "The gateway gw, which routes between them"
    why: "They are on the same subnet; their frames never need the gateway."
  - text: "The guest access point ap2, which bridges its own clients to each other"
    correct: true
    why: "Same AP, same subnet: ap2 forwards the frames itself, so only a setting on ap2 can stop it."
  - text: "The staff access point ap1"
    why: "ap1 serves the staff network; guest-to-guest traffic stays on ap2."
```

## Part 2 — Client isolation and a gateway firewall

Two controls contain the guest network, and you need both — they stop different things.

**Client isolation** (`ap_isolate=1` on the guest AP) stops one guest reaching another: the AP no
longer forwards frames between its own associated stations. **A gateway firewall** stops the guest
subnet reaching the staff subnet and the server LAN (local area network), while still letting guests reach the gateway
itself (for DHCP and the route onward to the internet).

**Task 1.** Turn on client isolation at the guest AP and add a gateway firewall so guests reach only
the gateway. `labctl solve wifi-personal-guest --task 1` applies a worked solution: on `ap2` it adds
`ap_isolate=1` and reloads the guest AP; on `gw` it installs an `nftables` rule set that drops
traffic between the guest subnet (192.168.20.0/24) and both the staff subnet (192.168.10.0/24) and
the server LAN (192.168.30.0/24).

Run the Tests again. **phone: reach the staff server** now fails (the gateway drops it), and so does a
ping to the staff gateway at 192.168.10.1 (and to any staff device behind it). **phone: reach the
other guest (tablet)** fails too — the AP will not bridge one guest to another. But the guest still reaches the gateway at
192.168.20.1, so DHCP and internet access keep working. That is exactly the shape you want: out to
the internet, nothing sideways.

```show
title: Isolation at the AP and the gateway
text: Client isolation blocks guest-to-guest at the AP; the gateway firewall blocks guest-to-staff and guest-to-server. Both are needed.
simplifies: One guest shown; the gateway still forwards guest traffic to the internet.
stage:
  nodes:
    phone: {at: [120, 60], label: phone, kind: host}
    tablet: {at: [120, 210], label: tablet, kind: host}
    ap2: {at: [340, 130], label: ap2, kind: router}
    gw: {at: [580, 130], label: gw, kind: router}
    srv1: {at: [820, 130], label: srv1, kind: host}
  links:
    - {phone-ap2: air}
    - {tablet-ap2: air}
    - ap2-gw
    - gw-srv1
simulate:
  - caption: "Client isolation: the AP drops frames from one guest aimed at another."
    send: [{path: [phone, ap2], label: "to tablet", color: "#c92a2a", drop: "ap_isolate"}]
  - caption: "Gateway firewall: guest-to-server and guest-to-staff are dropped at gw."
    send: [{path: [phone, ap2, gw], label: "to srv1", color: "#c92a2a", drop: "firewall"}]
  - caption: "Guest-to-gateway and onward to the internet still works."
    send: [{path: [phone, ap2, gw], label: "to internet", color: "#2f9e44"}]
```

```quiz
question: "You turn on client isolation at ap2 but add no gateway firewall. What can a guest still reach?"
choices:
  - text: "Nothing but the gateway"
    why: "Client isolation only stops frames between ap2's own clients; routed traffic through gw is untouched."
  - text: "The staff server and the staff subnet, through the gateway"
    correct: true
    why: "The gateway still routes between all subnets until a firewall rule says otherwise. Both controls are needed."
  - text: "Other guests, but not the staff server"
    why: "It is the other way round: isolation stops guest-to-guest, the firewall stops guest-to-staff."
```

## Part 3 — What open Wi-Fi still leaks, and OWE

Isolation and a firewall fix *who a guest can reach*. They do nothing about *the air*. The guest
network is open, which means every frame is sent in the clear: anyone in range with a monitor radio
(the earlier labs' `sensor`) can read every guest's traffic, exactly as if they were on
a shared hub. Run **sensor: watch the guest air** to see the open network's beacons; the data frames
that follow are just as readable.

The modern answer is **OWE (Opportunistic Wireless Encryption)**, which the Wi-Fi Alliance brands
*Enhanced Open* (RFC 8110 — Request for Comments 8110). OWE keeps the "no password" experience but
runs a Diffie-Hellman key exchange during association, so each client gets its own encryption keys
and other people in range cannot read its traffic. It does not authenticate the AP — a client cannot
tell a real OWE AP from a rogue one by OWE alone — so it is not a substitute for the isolation and
firewalling above, but it closes the plain-text leak that ordinary open Wi-Fi has always had.

> OWE is explained here from the specification. The access-point software in these labs does not
> implement OWE, so there is no live OWE network to join; the live guest network here is ordinary
> open Wi-Fi.

```show
title: Open versus Enhanced Open
text: Ordinary open Wi-Fi sends everything in the clear. OWE gives each client its own keys with no password.
simplifies: Illustrative, from RFC 8110; this lab's guest AP runs ordinary open Wi-Fi, not OWE.
stage:
  nodes:
    sta: {at: [160, 130], label: guest, kind: host}
    ap: {at: [460, 130], label: guest AP, kind: router}
    eve: {at: [310, 20], label: listener, kind: host}
  links:
    - {sta-ap: air}
    - {sta-eve: in range}
simulate:
  - caption: "Open: traffic is unencrypted, so a listener in range reads it."
    send: [{path: [sta, eve], label: "readable", color: "#c92a2a"}]
  - caption: "OWE: a key exchange at association gives this client its own keys; the same listener sees only ciphertext."
    ports: {sta:ap: {text: "encrypted", tone: ok}}
```

```quiz
question: "An office replaces its open guest network with OWE (Enhanced Open). Which problem does that solve, and which does it leave?"
choices:
  - text: "It stops guests reaching the staff network, but traffic stays readable"
    why: "OWE does nothing about routing; reachability is still the firewall's job."
  - text: "It stops people in range reading each guest's traffic, but does not prove the access point is the real one"
    correct: true
    why: "OWE gives each client its own key by a Diffie-Hellman exchange, with no authentication of the AP."
  - text: "It adds a password, so only invited guests can join"
    why: "OWE keeps the no-password experience; anyone can still join."
```

## Verify

```
labctl check wifi-personal-guest
```

The baseline check confirms a guest still gets an address and reaches the guest gateway. The task
checks confirm a guest can no longer reach the staff server, the staff gateway, or another guest.

## Security lens

A guest network is an exercise in containment. Giving visitors their own SSID feels like separation,
but an SSID is only a name: without more, the guest subnet is routed to everything and guests are
bridged to each other. Real containment needs controls at two layers. Client isolation at the AP
stops lateral movement between guests, so one compromised visitor device cannot reach another. A
gateway firewall stops the guest subnet reaching the staff subnet and the servers, so the guest
network cannot be a path into the business — allow only what guests need, which is usually just the
route to the internet. Default-deny between zones is the principle; the guest network is the clearest
case of it.

Even contained, open Wi-Fi sends traffic in the clear, so guests have no privacy from each other or
from anyone in range. OWE / Enhanced Open closes that leak while keeping the password-free experience,
and it is the right default for a guest network on hardware that supports it. It does not authenticate
the AP, so it does not remove the need for isolation and firewalling, and it does not stop a rogue AP
advertising the same open SSID — the subject of the enterprise series' rogue-AP lab.

## Further consideration

- Client isolation and the gateway firewall each block something the other does not. Give a concrete
  attack that only client isolation stops, and one that only the firewall stops.
- Guests need DNS (the Domain Name System) and often a captive portal. Both live on or near the gateway. How would you allow
  those without opening a path from the guest subnet into the staff network?
- OWE encrypts without authenticating the AP. Explain why that still leaves guests open to a rogue
  access point, and what a guest could rely on instead to know it is talking to the real network.

## Reference

- [RFC 8110, Opportunistic Wireless Encryption](https://www.rfc-editor.org/rfc/rfc8110): OWE's key exchange at association, and that it does not authenticate the network
- [Wi-Fi Alliance, "Wi-Fi CERTIFIED Enhanced Open" (2018)](https://www.wi-fi.org/news-events/newsroom/wi-fi-certified-enhanced-open-delivers-data-protection-in-open-wi-fi-networks): Enhanced Open is the Wi-Fi Alliance's name for OWE
- [hostapd.conf, the annotated example configuration](https://w1.fi/cgit/hostap/plain/hostapd/hostapd.conf): `ap_isolate=1`, which prevents low-level bridging of frames between associated stations
- [NIST SP 800-153, Guidelines for Securing Wireless Local Area Networks (2012)](https://nvlpubs.nist.gov/nistpubs/Legacy/SP/nistspecialpublication800-153.pdf): §2.1.2, separate WLANs for external (guest) and internal use
- [CISA Project Upskill, Module 5](https://www.cisa.gov/audiences/high-risk-communities/projectupskill/module5): a guest network for visitors and for devices that only need the internet
- Measured in this lab (hostapd/wpa_supplicant 2.10 on mac80211_hwsim): before the fix a guest reaches
  srv1, a staff device and another guest; after `ap_isolate=1` and the gateway firewall it reaches
  only the gateway. The AP software here does not implement OWE, so OWE is covered from RFC 8110, not
  run live.
