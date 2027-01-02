# How 802.11 works, and what this lab's radios are

## Introduction

**What Wi-Fi is, and the problem it solves.** Every lab in this module runs over the air, or at least over something that behaves like air. Before
you study Wi-Fi security, you need a clear picture of what a Wi-Fi network *is*: how a laptop finds
one, how it joins, and why a crowd of devices on one channel have to take turns. This lesson builds
that picture, and then tells you, honestly, what the simulated radios in this module can and cannot
show you. Nothing here is secret or an attack; it is the ground the rest of the module stands on.

Wi-Fi is the Wi-Fi Alliance's name for wireless local area networks (LANs) built to the 802.11 family
of standards from the Institute of Electrical and Electronics Engineers (IEEE). Throughout, "802.11" means the standard and "Wi-Fi" means a product certified to it;
they describe the same networks.

The two words come from two bodies. The IEEE writes the standard, which says how frames work. The Wi-Fi
Alliance, a trade association, owns the name and certifies products, which says that one maker's product
works with another's.

**Where it came from: two bodies.** The standard is the IEEE's. The name belongs to a trade association: several
companies formed it in 1999 to give users the best experience with the new wireless technology whatever
the brand, and in 2000 it adopted the word "Wi-Fi" and called itself the Wi-Fi Alliance
([Wi-Fi Alliance history](https://www.wi-fi.org/who-we-are/history)).

**Where it came from: shared air.** Picture the radio bands of the early 1980s. Some were set
aside for industrial, scientific and medical equipment: machines that use radio energy on the spot
rather than to send messages, such as the microwave oven in your kitchen. On 9 May 1985 the US
Federal Communications Commission (FCC)
adopted rules that let radios use three of those bands, around 915 MHz,
2.4 GHz and 5.8 GHz, with no license, provided they used spread-spectrum techniques. Michael Marcus,
who wrote the history of that decision, says it did not start as a plan to bring any particular product
to market
([Clemson University](https://www.clemson.edu/centers-institutes/iep/conferences-events/genesis-unlicensed-wireless-policy.html)).

On 26 June 1997 the IEEE approved the first 802.11 standard, with its two radio options in the
2400 to 2500 MHz band ([IEEE 802.11-1997](https://standards.ieee.org/standard/802_11-1997.html)).
The card in the first section, "A network you join over the air", steps through these dates and the
rule that still governs the bands.

**Where it's used today.** By the Wi-Fi Alliance's count, more than 38 billion Wi-Fi devices had shipped
by 2022. The 6 GHz band was opened to Wi-Fi in 2020, and in 2024 the Alliance introduced Wi-Fi CERTIFIED 7
([Wi-Fi Alliance: who we are](https://www.wi-fi.org/who-we-are)). Wi-Fi Protected Access 3 (WPA3), the
newest generation of Wi-Fi security, is now mandatory for Wi-Fi CERTIFIED devices
([Wi-Fi Alliance: security](https://www.wi-fi.org/discover-wi-fi/security)).

**Where this lesson fits.** This is the first lesson of the Wireless security module. The reading
`wifi-reading-security` comes next and tells how Wi-Fi security got from its first broken attempt to
WPA3. The labs then build each defense: the Personal series (`wifi-personal-wpa2`,
`wifi-personal-wpa3`, `wifi-personal-guest`), the Enterprise series (`wifi-enterprise-peap`,
`wifi-enterprise-evil-twin`, `wifi-enterprise-eap-tls`), `wifi-rogue` and `wifi-troubleshooting`.
Each lab lists its own prerequisites, so after this lesson you can take them in any order.

## Before you start

- Wired Ethernet basics: a frame carries a source and a destination Media Access Control (MAC) address, and a
  switch forwards it toward the destination.
- What it means for a device to join a network and get an Internet Protocol (IP) address.
- No Wi-Fi knowledge and no cryptography is needed. Where this lesson mentions a security method by name, the
  next lesson explains it.

## Concepts for this lab

- **Station (STA).** Any 802.11 device: a laptop, a phone, or an access point. In common speech
  "station" often means the client, and "access point" the base; the standard calls both stations.
- **Access point (AP).** The station that offers a network and bridges it to a wired LAN.
- **Basic Service Set (BSS).** One AP and the clients joined to it: a single Wi-Fi "cell".
- **Service Set Identifier (SSID).** The network's name, the text you pick from a list ("CoffeeShop").
- **Basic Service Set Identifier (BSSID).** The AP's radio address (a MAC address) for that BSS: the
  machine-readable identity behind the human-readable SSID.
- **Beacon.** A short frame an AP broadcasts about ten times a second to announce its BSS.
- **Channel.** A slice of radio spectrum. Every station in one BSS uses the same channel.
- **Frame.** An 802.11 packet. Management frames (beacons, probes, authentication, association) set
  the network up; data frames carry your traffic.

## A network you join over the air

On wired Ethernet you plug in, and the cable *is* the network: nobody else is on your run of copper.
Wi-Fi has no cable. The "network" is an agreement between devices that share the air on one channel,
coordinated by one access point. That agreement is a **Basic Service Set**: one AP and every client
currently joined to it.

Why is the air open to every device at all? Because Wi-Fi runs in *unlicensed* radio bands. In 1985 the
FCC let radios use three bands with no license, and the first 802.11
standard put its radios in one of them, 2.4 GHz (the Introduction tells that story).

The price of no license is no protection. Today's rule for unlicensed radios, section 15.5 of the FCC's
rules, says they gain no right to any frequency, must cause no harmful interference, and must accept
interference from everyone else, including the industrial machines and microwave ovens that share the bands
([47 CFR 15.5](https://www.law.cornell.edu/cfr/text/47/15.5)). **Wi-Fi was built for a shared band where
anyone may transmit and anyone in range can listen, so nothing about the air itself says who is allowed on.**
That is why the names below prove so little, and why the security lesson, `wifi-reading-security`, has to
build privacy and identity from cryptography.

```show
title: How Wi-Fi ended up on shared air
text: "Step from the bands set aside for machines to the first 802.11 standard (Marcus on the 1985 FCC rules, Clemson, 2008; 47 CFR 15.5 and 18.107; IEEE 802.11-1997)."
simplifies: "Only the US rules are shown; other countries' regulators, the 1985 power limits and the infrared option of 802.11 are left out."
stage:
  nodes:
    fcc: {at: [330, 20], icon: "🏛", label: FCC}
    ism: {at: [60, 150], icon: "🏭", label: ISM equipment (ovens)}
    band: {at: [330, 150], kind: cloud, label: the shared bands}
    radio: {at: [600, 150], icon: "📡", label: unlicensed radios}
    ieee: {at: [600, 20], icon: "📄", label: IEEE 802.11}
  links:
    - fcc-band
    - ism-band
    - band-radio
    - ieee-radio
tables:
  "who may use the band":
    columns: [when, what changed, who may transmit]
    rows: []
simulate:
  - caption: "Before 1985: these bands are set aside for industrial, scientific and medical equipment, such as microwave ovens, not for sending messages (47 CFR 18.107; Marcus, 2008)."
    ports: {ism:band: {text: ISM use, tone: muted}}
    tables: {"who may use the band": {set: [["before 1985", "bands for machines like ovens", "machines, not radios"]]}}
  - caption: "9 May 1985: the FCC lets radios use bands around 915 MHz, 2.4 GHz and 5.8 GHz with no license, if they use spread spectrum (Marcus, 2008)."
    send: [{from: fcc, to: band, label: no license needed}]
    ports: {radio:band: {text: spread spectrum, tone: info}}
    tables: {"who may use the band": {set: [["9 May 1985", "unlicensed spread spectrum", "anyone, no license"]]}}
  - caption: "The bargain, in today's rule 47 CFR 15.5: no right to a frequency, cause no harmful interference, accept everyone else's."
    send: [{from: band, to: radio, label: everyone's interference, color: "#e8590c"}]
    ports: {radio:band: {text: no protection, tone: warn}}
    tables: {"who may use the band": {set: [["the rule", "no protection from others", "anyone, sharing"]]}}
  - caption: "26 June 1997: the IEEE approves 802.11, with radios in the 2400 to 2500 MHz band (IEEE 802.11-1997). In the end, every Wi-Fi network shares its channel with anyone in range."
    send: [{from: ieee, to: radio, label: "802.11, 2400–2500 MHz"}]
    ports: {radio:band: {text: anyone in range, tone: warn}}
    tables: {"who may use the band": {set: [["26 Jun 1997", "IEEE 802.11 approved", "anyone in range"]]}}
```

Two names identify a BSS. The **SSID** is the friendly name a human reads ("CoffeeShop"). The **BSSID**
is the AP's radio MAC address, and it is what frames actually carry. The difference matters for
security: an attacker can set any SSID they like, so two access points can share the name
"CoffeeShop" while having different BSSIDs. The name proves nothing about who owns the radio. You
will see exactly this gap used in the evil-twin lab.

An 802.11 data frame carries three MAC addresses, not Ethernet's two, because a frame often travels
"through" the AP rather than straight between two devices:

```figure
type: header
title: The address fields of an 802.11 data frame from a laptop to the wired LAN
note: "Field layout from IEEE 802.11-2020 §9.2.4. Addresses shown as an example."
fields:
  - {name: Frame Control, bits: 16, value: "0x0801", about: "Type (data), and the To DS / From DS flags that say which addresses mean what"}
  - {name: Duration, bits: 16, value: 44, about: "How long this exchange will hold the channel, in microseconds"}
  - {name: Address 1, bytes: 6, value: "AP (BSSID)", highlight: true, about: "Receiver: the AP's radio for this BSS"}
  - {name: Address 2, bytes: 6, value: "laptop", about: "Transmitter: the client sending the frame"}
  - {name: Address 3, bytes: 6, value: "server MAC", about: "The real destination on the wired LAN"}
  - {name: Sequence Control, bits: 16, value: "0x0010", about: "Fragment and sequence numbers"}
```

Address 1 is the AP's BSSID, Address 2 is the laptop, and Address 3 is the wired destination the
laptop is really talking to. The AP reads the frame, strips the 802.11 header, and forwards an
ordinary Ethernet frame onto the wire. This is why the BSSID is on nearly every frame: it is the
glue that says "this belongs to this cell".

```quiz
question: "Two access points both advertise the SSID `CoffeeShop`. What tells them apart on the air?"
choices:
  - text: "Their BSSIDs: each AP's radio has its own MAC address"
    correct: true
    why: "The SSID is just a chosen name; the BSSID is the AP's radio address, and frames carry it. Nothing stops two APs sharing an SSID."
  - text: "Nothing: two APs cannot use the same SSID"
    why: "They can, and often do on purpose (one network, many APs). An attacker can also copy a name deliberately."
  - text: "The channel: two APs with one SSID must use different channels"
    why: "They may share a channel or not; the channel does not identify the owner. The BSSID does."
```

## Finding and joining a network

How does a laptop learn a BSS exists, and then get in? There are two halves: **discovery**, then a
short negotiation of **authentication** and **association**.

Discovery works two ways. An AP sends a **beacon** about ten times a second, broadcasting its SSID,
its channel, its supported rates and its security settings. A laptop that just listens on each
channel in turn (a *passive scan*) collects these beacons. A laptop in a hurry instead sends a
**probe request** ("is anyone here, or is SSID *X* here?"); every matching AP answers with a **probe
response** that carries the same information as a beacon (an *active scan*). Either way, the laptop
ends up with a list of BSSs and what each needs.

Why have both ways? Each buys something the other can't. Listening gives nothing away, but you wait for
the next beacon on every channel in turn. Asking gets an answer at once, but the question is itself a frame
that anyone in range can hear. A beacon or probe response carries the network's name, the BSSID, the
security policy and the ciphers ([RFC 8110 §3](https://www.rfc-editor.org/rfc/rfc8110.html#section-3)). That lets the client choose *before* it joins:
a network whose security it can't speak is simply not a candidate.

Then it joins the one it wants. In the original standard this is two steps. **Authentication** in
open networks is a formality called *Open System* authentication: two frames, a request and a
success, that authenticate nobody. (The name is a historical leftover; real proof of identity
happens later, in the WPA key exchange you will meet in the next lesson.) **Association** is the
step that actually admits the client: the laptop sends an association request listing the rates and
security it will use, and the AP replies with an association response and an *association identifier*.
After that, data can flow.

Why keep a step that checks nothing? The sources don't say why it was kept. What they do say is that when a client first joins,
real authentication is left to the key handshake that follows
association ([Vanhoef and Piessens 2017, §2.2](https://papers.mathyvanhoef.com/ccs2017.pdf)). The effect is that an open network and a protected one
begin with the same frames, and only what comes after association differs.

```show
title: A laptop discovers and joins an open BSS
text: Step through the management frames that set up the connection, before any data moves.
simplifies: Open System authentication (no security); the WPA key handshake that follows on a protected network is the next lesson. One AP, one client.
stage:
  nodes:
    laptop: {at: [60, 130], kind: host, label: laptop}
    ap: {at: [440, 130], icon: "📡", label: "ap1 (BSSID 02:00:…:00)"}
  links:
    - {laptop-ap: channel 6}
start:
  ports:
    ap:laptop: {text: "beacons · 10/s", tone: info}
simulate:
  - caption: ap1 beacons about ten times a second, announcing its SSID, channel and security. A passively scanning laptop just listens.
    send:
      - {from: ap, to: laptop, label: Beacon, color: "#1c7ed6", pdu: {proto: "802.11 Beacon", SSID: "CoffeeShop", BSSID: "02:00:00:00:00:00", Channel: 6, Security: Open}, tag: [SSID, Channel]}
  - caption: The laptop decides to join, and probes to confirm the AP is still there. ap1 answers with the same details.
    send:
      - {from: laptop, to: ap, label: Probe Request, color: "#e8590c", pdu: {proto: "802.11 Probe Req", SSID: "CoffeeShop"}}
      - {from: ap, to: laptop, label: Probe Response, color: "#c2255c", at: 0.7, pdu: {proto: "802.11 Probe Resp", SSID: "CoffeeShop", BSSID: "02:00:00:00:00:00", Channel: 6}}
  - caption: "Open System authentication: two frames that prove nothing. This is a leftover; real identity checks come with WPA."
    send:
      - {from: laptop, to: ap, label: "Auth (Open)", color: "#1c7ed6"}
      - {from: ap, to: laptop, label: "Auth success", color: "#2b8a3e", at: 0.7}
  - caption: Association admits the client. The laptop lists its rates and security; ap1 replies with an association ID, and the BSS now has a member.
    send:
      - {from: laptop, to: ap, label: Association Request, color: "#1c7ed6"}
      - {from: ap, to: laptop, label: "Association Response (AID 1)", color: "#2b8a3e", at: 0.7}
    ports: {ap:laptop: {text: "associated", tone: ok}}
```

The order never changes: discover, authenticate, associate, then data. Each step is a frame an
attacker can see and, for the management frames, forge. The whole next lesson is about closing the
holes this plain sequence leaves open. A forged "disconnect" is the best-known case, the deauthentication
attack: the WPA3 lab shows a measured one, and the rogue access point lab has you count a burst of them.

```quiz
question: "On an open network, what does Open System authentication actually check?"
choices:
  - text: "Nothing: it is two frames that always succeed"
    correct: true
    why: "Open System authentication authenticates no one; it is a historical step. Any real proof of identity happens later, in the WPA handshake."
  - text: "The client's password against the AP"
    why: "Open networks have no password, and even on a protected network the password is checked in the 4-way handshake or SAE, not here."
  - text: "The client's MAC address against an allow-list"
    why: "MAC filtering is a separate, optional feature; Open System authentication does not do it, and MAC addresses are easily spoofed anyway."
```

## One channel, taken in turns

A cable is full duplex: each direction has its own wire, so both ends can talk at once. Air has one
medium shared by everyone on the channel, and a radio cannot transmit and receive at the same time on
the same frequency. So Wi-Fi is **half duplex**, and every station in range — your BSS and the
neighbor's on the same channel — competes for the same airtime. More devices, or a chatty neighbor,
means each one waits longer.

To share without a central clock, 802.11 uses **Carrier Sense Multiple Access with Collision
Avoidance (CSMA/CA)**. The idea in one line: *listen before you talk, and if the air is busy, back
off a random amount before trying again.* Wired Ethernet detects collisions after they happen; a Wi-Fi
radio usually can't hear its own collision, so it tries to *avoid* them instead. A station that wants
to send waits for the channel to go idle, waits a short fixed gap, then counts down a random backoff;
if the channel stays free to zero, it sends. The receiver confirms with an acknowledgment (ACK), because
unlike a cable, a frame on the air can simply be lost.

Why can't it hear its own collision? Because its own signal, right at the antenna, is far stronger than
anything arriving from across the room: while it transmits, it is in effect deaf
([Steenkiste, CMU lecture notes](https://www.cs.cmu.edu/~prs/wirelessS18/handouts/L8-LAN.pdf)). So detection, which works on a cable, is not on offer. The missing
acknowledgment takes its place: no ACK, assume the frame was lost, wait longer and try again. The cost is
airtime. Gaps, backoffs and acknowledgments all use the channel without carrying any of your data.

<details class="deeper"><summary>Going deeper: the station you can't hear</summary>

Listening first has a blind spot. Put two laptops on opposite sides of an access point, each in its range
but too far apart to hear each other. Both find the air quiet, both send, and the frames collide at the
access point, the one place that matters. This is the **hidden terminal** problem.

802.11 has an optional answer. The sender first transmits a short *Request to Send* (RTS), and the receiver
replies with a short *Clear to Send* (CTS). The far laptop can't hear the request, but it does hear the
reply, and stays quiet for the time written in it. RTS frames can still collide, but they are short, so
the chance is small ([Steenkiste, CMU lecture notes](https://www.cs.cmu.edu/~prs/wirelessS18/handouts/L8-LAN.pdf)).

When a frame does fail, the sender doubles the range its random backoff is drawn from, so a busier channel
spreads its stations further apart in time.

</details>

```show
title: Two laptops and one access point share the channel
text: Step through carrier sense, a random backoff, and the acknowledgment that confirms a frame arrived.
simplifies: The real backoff is measured in slot times and interframe spaces; here it is one caption. The hidden-node case is not shown.
stage:
  nodes:
    a: {at: [60, 60], kind: host, label: laptop A}
    b: {at: [60, 210], kind: host, label: laptop B}
    ap: {at: [440, 135], icon: "📡", label: ap1}
  links:
    - a-ap
    - b-ap
simulate:
  - caption: Laptop A senses the channel idle, waits its turn, and sends a data frame to ap1.
    send:
      - {from: a, to: ap, label: Data, color: "#e8590c"}
  - caption: Laptop B wanted to send too, but heard A's transmission, so it held off. The air is busy.
    ports: {b:ap: {text: "waiting · busy", tone: warn}}
  - caption: ap1 acknowledges A's frame. Only now is the channel free again.
    send:
      - {from: ap, to: a, label: ACK, color: "#2b8a3e"}
  - caption: B counts down a random backoff and, finding the channel still free, sends its own frame. The random wait keeps two waiters from colliding every time.
    send:
      - {from: b, to: ap, label: Data, color: "#e8590c"}
    ports: {b:ap: {text: "sent", tone: ok}}
```

Two consequences matter for the rest of this module.

- **Anyone on the channel hears every frame**, whether or not it is addressed to them. A radio in *monitor
  mode* simply keeps what it would normally discard. That is why Wi-Fi security cannot rely on frames being
  private and must encrypt them instead.
- **A nearby radio can inject a forged management frame**, because management frames are sent in the clear and
  unprotected by default.

Both facts are the raw material of the attacks ahead.

Why were management frames left unprotected? Early security work on 802.11 concentrated on access control and
secrecy, not on availability, and a client had no way to check who had sent a disconnect
([Bellardo and Savage 2003](https://www.usenix.org/conference/12th-usenix-security-symposium/80211-denial-service-attacks-real-vulnerabilities-and)).
The repair, Protected Management Frames, came later; you will turn it on in the WPA3 lab.

<details class="deeper"><summary>Going deeper: who found the gap, and why it stayed open</summary>

John Bellardo and Stefan Savage of the
University of California at San Diego observed in 2003 that most security work on 802.11 had concentrated on access control
and secrecy, not on availability. They showed that a client had no way
to check who had sent a disconnect. They noted that the group writing the next security amendment knew of
the problem, and that its drafts still left the frame unprotected
([Bellardo and Savage 2003](https://www.usenix.org/conference/12th-usenix-security-symposium/80211-denial-service-attacks-real-vulnerabilities-and)).

</details>

```quiz
question: "Why does a Wi-Fi receiver acknowledge each data frame, when wired Ethernet does not?"
choices:
  - text: "A frame on the air can be lost or collide without the sender hearing it, so the ACK confirms arrival"
    correct: true
    why: "Radios usually cannot detect their own collisions, and the air is noisy; the link-layer ACK tells the sender the frame got through."
  - text: "To encrypt the frame"
    why: "Acknowledgment is about delivery, not confidentiality; encryption is a separate mechanism."
  - text: "To assign the client an IP address"
    why: "Addressing is handled by DHCP well above 802.11; the ACK is a link-layer delivery confirmation."
```

## Channels and bands

A **channel** is a fixed slice of spectrum. 802.11 uses three bands. The oldest, **2.4 GHz**, is
crowded and shared with Bluetooth and microwave ovens; its channels are spaced so closely that most
of them overlap, and in practice only three (1, 6 and 11 in North America) are far enough apart not
to interfere. **5 GHz** is wider, with many more non-overlapping channels, so it is faster and less
congested. **6 GHz**, opened to Wi-Fi as *Wi-Fi 6E* and certified by the Wi-Fi Alliance from 2021,
adds a large block of fresh spectrum.

A new band has one more advantage: it can start clean. For 6 GHz, the Wi-Fi Alliance requires WPA3, the newest
generation of Wi-Fi security, for Wi-Fi 6E devices
([Wi-Fi 6E paper](https://www.wi-fi.org/system/files/Wi-Fi_6E_paper_202308_0.pdf)) and prohibits the shared-password
mode of the older WPA2 there
([Miracast technical note, §3.1](https://www.wi-fi.org/system/files/Wi-Fi_Alliance_Technical_Note_Miracast_in_6_GHz_v1.0.pdf)).
The older bands still allow the older choices. The price is that a device that needs them can't use 6 GHz at all.

<details class="deeper"><summary>Going deeper: the 6 GHz rules in a draft of the standard</summary>

CWNP's reading of a draft of the 802.11ax amendment adds to the Wi-Fi Alliance's rules that WEP, TKIP and
a plain pre-shared key are out in 6 GHz, with SAE (the exchange WPA3-Personal is built on) in their place
([CWNP](https://www.cwnp.com/watch-out-s-now-obsolete.-ieee-802.11-use-terms-obsolete-deprecated)). WEP, TKIP and SAE are explained in the next lesson.

</details>

A network lives on one channel at a time (wide channels bond neighbors together, but that is one
logical channel). Every member of a BSS must agree on it: the AP announces its channel in every
beacon, and a client that wants to listen to a BSS — or capture its traffic — must tune its radio to
the same channel first. Every lab in this module sets its channel explicitly, and the sensor that captures
handshakes has to be parked on the AP's channel to hear anything.

| Band | Rough span | Why it matters here |
|---|---|---|
| 2.4 GHz | ~2.400–2.4835 GHz | crowded; only 3 non-overlapping 20 MHz channels; long range |
| 5 GHz | ~5.15–5.85 GHz (region-dependent) | many non-overlapping channels; faster, shorter range |
| 6 GHz (Wi-Fi 6E) | ~5.925–7.125 GHz | newest, widest; needs WPA3 for certified use |

The exact edges and which channels are allowed are set by each country's regulator, not by 802.11
itself, which is why laptops ship with a *regulatory domain*. Our labs sidestep all of that (see
below), but on real hardware the regulatory database decides what channels and power a radio may use.

```show
title: Three bands, and one channel per network
text: Step through the three Wi-Fi bands, then who has to be on the access point's channel.
simplifies: "Band edges are rough and set by each country's regulator; wide channels that bond neighbors are left out."
scene:
  type: table
  from: "this lesson's band table; IEEE 802.11-2020; Wi-Fi Alliance: Wi-Fi 6E"
tables:
  "the bands":
    columns: [band, rough span, why it matters]
    rows: []
  "on the AP's channel":
    columns: [who, why]
    rows: []
simulate:
  - caption: "2.4 GHz is the oldest band, crowded and shared with Bluetooth and microwave ovens. Most channels overlap: only 1, 6 and 11 (in North America) are far enough apart. Its range is long."
    tables: {"the bands": {set: [["2.4 GHz", "~2.400–2.4835 GHz", "crowded; only 1, 6, 11 clear"]]}}
    mark: {"the bands": {"2.4 GHz": warn}}
  - caption: "5 GHz is wider, with many more non-overlapping channels, so it is faster and less congested, with a shorter range. Its edges depend on the region."
    tables: {"the bands": {set: [["5 GHz", "~5.15–5.85 GHz (by region)", "many channels; faster"]]}}
    mark: {"the bands": {"5 GHz": ok}}
  - caption: "6 GHz, opened to Wi-Fi as Wi-Fi 6E and certified from 2021, adds a large block of fresh spectrum. Certified use needs WPA3."
    tables: {"the bands": {set: [["6 GHz (Wi-Fi 6E)", "~5.925–7.125 GHz", "newest, widest; needs WPA3"]]}}
    mark: {"the bands": {"6 GHz (Wi-Fi 6E)": ok}}
  - caption: "A network lives on one channel at a time. The access point announces it in every beacon."
    tables: {"on the AP's channel": {set: [[the access point, "announces it in every beacon"]]}}
  - caption: "A client that wants to listen to the network has to tune its radio to that channel first."
    tables: {"on the AP's channel": {set: [[a client, "to listen to the network"]]}}
  - caption: "In the end even the capture sensor must be parked on the AP's channel to hear the handshakes. On real hardware the regulatory domain decides which channels a radio may use; the labs sidestep that."
    tables: {"on the AP's channel": {set: [[the sensor, "to hear the handshakes"]]}}
    mark: {"on the AP's channel": {the sensor: info}}
```

## The radios in this lab, frankly

This module's labs do not use real radios, and you should know exactly what that means before you
trust what you see.

The simulator is **mac80211_hwsim**, a Linux kernel module documented on kernel.org. It creates
fake radios that plug into the *real* Linux wireless stack. So the 802.11 frames are genuine: the
same `mac80211` code, the same `hostapd` (the access point's software) and `wpa_supplicant` (the client's),
the same beacons, and the same security exchanges you would see on real hardware. When a lab captures a
*handshake*, the four messages that set up a session's keys, those are real frames produced by real software.
That is what makes the labs worth doing: the protocol behavior is faithful.

That is what the module was made for. Its documentation gives
the main goal: making it easier for developers to test new features of the wireless stack, hostapd and
wpa_supplicant without real hardware, in setups they can reproduce exactly
([kernel documentation](https://docs.kernel.org/networking/mac80211_hwsim/mac80211_hwsim.html)). It works by copying each frame to every other simulated radio on the same
channel. A lab wants the same thing a developer does: the same result every time.

Jouni Malinen holds the 2008 copyright of mac80211_hwsim
([kernel documentation](https://docs.kernel.org/networking/mac80211_hwsim/mac80211_hwsim.html)).

What is missing is the **RF**: the physics of radio. There is no distance, no walls, no interference,
no fading. Every simulated radio in a group hears every other at one fixed, strong signal. In the
feasibility trial for this module, that signal measured a constant **−30 dBm** on every captured
frame, near as the radios ever get. So the labs cannot teach anything that depends on signal
strength: a client will never "roam" to a louder AP, a distant attacker is no weaker than a close
one, and you cannot measure range. The evil-twin lab works because a client can be *tricked*, not
because the twin is louder.

```show
title: Why a lab and a test agent on the same machine do not interfere
text: hwsim delivers frames only within a radio group, and each lab gets its own group.
simplifies: 'Real radios have no "groups": every radio within range shares the air. This isolation is a property of the simulator, not of Wi-Fi.'
stage:
  nodes:
    aap: {at: [60, 60], icon: "📡", label: "lab A: ap1"}
    asta: {at: [280, 60], kind: host, label: "lab A: laptop"}
    bap: {at: [60, 210], icon: "📡", label: "lab B: ap1"}
    bsta: {at: [280, 210], kind: host, label: "lab B: laptop"}
  links:
    - {aap-asta: "A · ch6"}
    - {bap-bsta: "B · ch6"}
simulate:
  - caption: Both labs run on channel 6 at the same time. Lab A's AP beacons, and only lab A's laptop hears it.
    send:
      - {from: aap, to: asta, label: Beacon, color: "#1c7ed6"}
  - caption: Lab B's AP beacons on the same channel. Only lab B's laptop hears that one. The two groups are invisible to each other.
    send:
      - {from: bap, to: bsta, label: Beacon, color: "#1c7ed6"}
  - caption: A scan from lab A's laptop lists only lab A's network, even though lab B is up on the same channel. This was measured in the trial.
    ports: {asta:aap: {text: "sees lab A only", tone: ok}}
```

This isolation is deliberate and was measured: each lab's radios are created inside that lab and form
their own group, so your lab and another learner's lab on the same shared machine never hear each
other, even on the same channel. It also means a lab is self-contained — there is no "neighbor's
network" unless the lab puts one there.

Finally, what *would* add realism is a helper called **wmediumd**, which models per-link signal and
loss so a twin could be made louder than the real AP and a client could roam. It is not in these labs
yet; it is named here so you know the missing piece has a name. It works through the interface hwsim itself
offers for this, and adds the frame loss and delay that hwsim leaves out ([wmediumd README](https://github.com/bcopeland/wmediumd)). When a show card in this module is
labeled *simulated*, that is why: there is no real air to capture a picture of.

```quiz
question: "A lab captures a WPA2 4-way handshake on hwsim. How real are those frames?"
choices:
  - text: "Real: hwsim uses the actual Linux 802.11 stack, so the EAPOL frames and the handshake are genuine"
    correct: true
    why: "hwsim fakes only the radio hardware; the frames come from the same mac80211, hostapd and wpa_supplicant used on real gear."
  - text: "Fake: the handshake is a scripted animation"
    why: "The animations in these cards are labeled simulated, but a captured handshake in a lab is produced by real software, not scripted."
  - text: "Real, including the signal strength and range"
    why: "The frames are real; the RF is not. Every radio hears every other at a fixed −30 dBm, so signal strength and range mean nothing here."
```

## Summary

- A Wi-Fi network is a Basic Service Set: one access point and the clients joined to it, sharing one channel.
- The SSID is a name anyone can copy. The BSSID is the access point's radio address, and it is what frames carry. Neither proves who owns the radio.
- A client discovers a network by listening for beacons or by sending a probe request, then authenticates, then associates. Only after that does data flow.
- Open System authentication checks nothing. On a protected network the real proof comes in the key handshake after association.
- The air is half duplex and shared, so stations listen first, back off for a random time and wait for an acknowledgment. All of that uses airtime.
- Every radio on the channel hears every frame, and management frames are unprotected by default. Those two facts are behind the attacks in this module.
- Wi-Fi uses the 2.4, 5 and 6 GHz bands. In 2.4 GHz only three channels don't overlap in practice, and a radio hears only the channel it is tuned to.
- The labs' frames come from the real Linux wireless stack, but there is no radio physics: every radio in a lab hears every other at the same fixed strength.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Station (STA) | Any 802.11 device; in common speech, usually the client | Concepts for this lab |
| Access point (AP) | The station that offers a network and bridges it to a wired LAN | Concepts for this lab |
| Basic Service Set (BSS) | One access point and the clients joined to it | A network you join over the air |
| SSID | The network's name, chosen by whoever sets up the access point | A network you join over the air |
| BSSID | The radio MAC address of the access point for one BSS | A network you join over the air |
| Beacon | The frame an access point broadcasts about ten times a second to announce its BSS | Finding and joining a network |
| Probe request and response | A client's question about which networks are here, and the access point's answer | Finding and joining a network |
| Association | The step that admits the client to the BSS | Finding and joining a network |
| CSMA/CA | Listen before you talk, and back off for a random time if the air is busy | One channel, taken in turns |
| Monitor mode | A radio setting that keeps every frame on the channel, including those addressed to others | One channel, taken in turns |
| Channel | A fixed slice of spectrum that every member of a BSS shares | Channels and bands |
| mac80211_hwsim | The Linux kernel module that makes this module's simulated radios | The radios in this lab, frankly |

## Check your understanding

1. You run a scan and see two entries with the SSID `GuestNet` but different BSSIDs. What are three
   innocent reasons, and one dangerous one?

   <details class="deeper"><summary>Answer</summary>

   Innocent: one network served by two or three access points (the normal way to cover a building);
   a dual-band AP showing one radio per band; a neighbor who happened to pick the same name. The
   dangerous reason: an evil twin, an attacker's AP copying the name to lure clients. The BSSID alone
   cannot tell you which, which is the whole problem the rogue and evil-twin labs address.

   </details>

2. Why can a laptop in monitor mode read frames addressed to other devices on the same channel,
   when a switched Ethernet port cannot?

   <details class="deeper"><summary>Answer</summary>

   The air is a shared medium: every radio on the channel receives every frame and normally discards
   the ones not addressed to it. Monitor mode just keeps them. A switch, by contrast, forwards a
   frame only out the port leading to its destination, so other ports never see it.

   </details>

3. A capture of an access point on channel 6 shows nothing, though the network is clearly up. What
   is the first thing to check?

   <details class="deeper"><summary>Answer</summary>

   That the capturing radio is tuned to channel 6. A radio hears only the channel it is on; parked
   on another channel it captures none of the BSS's traffic. In the labs you set the sensor's
   channel explicitly.

   </details>

4. Why does the evil-twin attack in this module not depend on the twin being a stronger signal?

   <details class="deeper"><summary>Answer</summary>

   Because hwsim has no signal strength: every radio hears every other at a fixed −30 dBm. The twin
   succeeds by tricking a client that fails to check the server's certificate, not by being louder.
   On real hardware a louder twin helps; here that part is simulated away, and wmediumd would be
   needed to model it.

   </details>

## Where you'll see this

- `wifi-reading-security`: how WEP, WPA2 and WPA3 protect the frames this lesson sent in the clear.
- `wifi-personal-wpa2`: beacons, association, and capturing the 4-way handshake with a sensor on the AP's channel.
- `wifi-personal-wpa3`: SAE, protected management frames, and what a forged deauthentication does to a client with and without them.
- `wifi-enterprise-evil-twin`: two BSSIDs, one SSID, and why the name proves nothing.
- `wifi-rogue`: scanning channels and comparing BSSIDs against an authorized list.

## Reference

- [IEEE 802.11-2020](https://ieeexplore.ieee.org/document/9363693): the 802.11 standard; §4 (architecture: STA, AP, BSS, SSID), §9.2 (the MAC frame format and its address fields), §10 (CSMA/CA channel access), §11 (beacons, scanning, authentication and association)
- [Clemson University Information Economy Project, The Genesis of Unlicensed Wireless Policy (4 April 2008)](https://www.clemson.edu/centers-institutes/iep/conferences-events/genesis-unlicensed-wireless-policy.html): Michael Marcus's account of the FCC rules adopted 9 May 1985, spread spectrum in spectrum previously reserved for ISM equipment, the 915 MHz, 2.4 GHz and 5.8 GHz bands, not started to bring specific products to market (Introduction; A network you join over the air)
- [47 CFR 15.5](https://www.law.cornell.edu/cfr/text/47/15.5): unlicensed radios gain no right to a frequency, must not cause harmful interference and must accept interference, including from ISM equipment (Introduction; A network you join over the air)
- [47 CFR 18.107](https://www.law.cornell.edu/cfr/text/47/18.107): the definition of ISM equipment, with domestic microwave ovens as an example (Introduction; A network you join over the air)
- [IEEE 802.11-1997](https://standards.ieee.org/standard/802_11-1997.html): approved 26 June 1997; two spread-spectrum radios in the 2400–2500 MHz band and an infrared option (Introduction; A network you join over the air)
- [Linux kernel: mac80211_hwsim](https://docs.kernel.org/networking/mac80211_hwsim/mac80211_hwsim.html): the simulated-radio module, what it models, and that frames use the real mac80211 stack
- [Wi-Fi Alliance: Wi-Fi 6E](https://www.wi-fi.org/discover-wi-fi/wi-fi-certified-6): the 6 GHz band opened to Wi-Fi, certified from 2021
- [Wi-Fi Alliance: security](https://www.wi-fi.org/discover-wi-fi/security): WPA generations, that WPA3 is mandatory for Wi-Fi CERTIFIED devices (Introduction), and that 6 GHz requires WPA3
- The −30 dBm fixed signal and the per-lab radio-group isolation are measured facts from this module's feasibility trial (PYITE, 2026-12-17), not from a public source.
- [Wi-Fi Alliance: history](https://www.wi-fi.org/who-we-are/history): formed in 1999; the names "Wi-Fi" and "Wi-Fi Alliance" adopted in 2000 (Introduction)
- [Wi-Fi Alliance: who we are](https://www.wi-fi.org/who-we-are): its timeline; more than 38 billion Wi-Fi devices shipped by 2022, 6 GHz opened to Wi-Fi in 2020, Wi-Fi CERTIFIED 7 introduced in 2024 (Introduction)
- [RFC 8110 §3](https://www.rfc-editor.org/rfc/rfc8110.html#section-3): a readable summary of 802.11 network access: beacons, probes, Open Authentication, association
- Vanhoef and Piessens, ["Key Reinstallation Attacks: Forcing Nonce Reuse in WPA2"](https://papers.mathyvanhoef.com/ccs2017.pdf), ACM CCS 2017: §2.2, where real authentication happens
- Bellardo and Savage, ["802.11 Denial-of-Service Attacks: Real Vulnerabilities and Practical Solutions"](https://www.usenix.org/conference/12th-usenix-security-symposium/80211-denial-service-attacks-real-vulnerabilities-and), USENIX Security Symposium 2003: unauthenticated management frames, and why early work passed over them (One channel, taken in turns)
- Peter Steenkiste, [wireless LAN lecture notes](https://www.cs.cmu.edu/~prs/wirelessS18/handouts/L8-LAN.pdf), Carnegie Mellon University, 2018: why a radio can't detect collisions, hidden terminals, RTS/CTS and backoff
- CWNP, ["Watch Out! It's Now Obsolete"](https://www.cwnp.com/watch-out-s-now-obsolete.-ieee-802.11-use-terms-obsolete-deprecated): a draft of 802.11ax and its 6 GHz security rules, as one analyst reads them (Channels and bands)
- Wi-Fi Alliance, ["Wi-Fi 6E: Wi-Fi in the 6 GHz band"](https://www.wi-fi.org/system/files/Wi-Fi_6E_paper_202308_0.pdf), January 2021: Wi-Fi 6E devices require WPA3
- Wi-Fi Alliance, [Miracast in 6 GHz technical note](https://www.wi-fi.org/system/files/Wi-Fi_Alliance_Technical_Note_Miracast_in_6_GHz_v1.0.pdf), 2021, §3.1: WPA2-Personal is prohibited in 6 GHz
- [wmediumd](https://github.com/bcopeland/wmediumd): simulated frame loss and delay for hwsim
