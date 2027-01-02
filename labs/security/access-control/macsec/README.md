# MACsec: encrypt the uplink

## Introduction

**Recap.** The access control series began in `security-access-control-dot1x`, where a port asks
who is plugged in, and `security-access-control-radius-policy` ended a live session from the server.
Neither protects the frames once they are on a cable.

**What MACsec is and the problem it solves.** A cable that runs through a shared riser can be
tapped, and every frame on it read or changed. Media Access Control security (MACsec), the Institute
of Electrical and Electronics Engineers (IEEE) standard 802.1AE, encrypts and authenticates every
frame on one link between two devices that share a key.

**Where it came from.** 802.1AE was first published in 2006. The 802.1AEbn amendment of 2011 added
256-bit keys, and 802.1AEbw in 2013 added the cipher suites with a 64-bit packet number that the
fold "running out of packet numbers" in Concepts explains
([Wikipedia: IEEE 802.1AE](https://en.wikipedia.org/wiki/IEEE_802.1AE)). The current revision,
802.1AE-2018, replaced the 2006 text. Key setup is specified in 802.1X-2010, as the MACsec Key
Agreement (MKA).

Linux gained MACsec in kernel 4.6, released on May 15, 2016, with GCM-AES-128 and either MKA or
static keys ([Kernel Newbies: Linux 4.6](https://kernelnewbies.org/Linux_4.6)).

**Where this lab fits.** The last of three labs in the access control series. You turn MACsec on
for the link between sw1 and r1, then change the key without dropping the link. The detection
series, from `security-detection-mirroring`, comes next.

## Before you start

- "802.1X: a port that asks who you are" and the lab after it on ending a
  live session: what a login on pc1's port does, and what it leaves unprotected.
- What an interface's maximum transmission unit (MTU) limits. Part 1 has to raise one.

## Scenario

sw1 sits in a wiring cupboard on the second floor; r1 is in the basement. The cable between them
runs up a riser shared with the other tenants of the building. Anyone with a few minutes in the
riser can splice in a tap and read, or change, every frame. In this lab you encrypt and authenticate
every frame on that link with Media Access Control security (MACsec). Then you change the key without taking the link down.

| Node | Interface | Address | MACsec secure channel identifier (SCI) |
|---|---|---|---|
| `sw1` | eth1 to r1 (becomes `macsec0`, a port of br0), eth2 to pc1 | `192.168.10.2` on br0 | `02:00:00:00:0b:01`, port 1 |
| `r1` | eth1 to sw1 (becomes `macsec0`), eth2 to radius | `192.168.10.1`, `192.168.20.1` | `02:00:00:00:0a:01`, port 1 |
| `pc1` | eth1 | `192.168.10.10` | |
| `radius` | eth1 | `192.168.20.10` | |

The keys in this lab are lab-local test values.

## Concepts for this lab

### What MACsec protects

**MACsec** is the Institute of Electrical and Electronics Engineers (IEEE) standard 802.1AE. It
protects Ethernet frames on **one link**, between two devices that share a key. Each frame is
encrypted and gets an integrity tag. So a tap in the middle can't read the payload or change it
unnoticed, and a receiver with replay protection on refuses an old frame. The receiver decrypts the
frame and passes the plain frame on. On the next link the frame is plain again, unless that link
runs MACsec too.

| Protects against | How | Doesn't hide |
|---|---|---|
| reading the payload | Advanced Encryption Standard (AES) in Galois/Counter Mode (GCM) | the Media Access Control (MAC) addresses, the frame's length and timing |
| changing a frame | a 16-byte Integrity Check Value (ICV) over the whole frame | |
| replaying a frame | a packet number that only goes up, checked when replay protection is on (Linux leaves it off by default) | |
| a device that isn't keyed | frames without a valid tag are dropped (`validate strict`) | |

Compare it with the other two:

- Internet Protocol (IP) security (IPsec) protects IP packets end to end, across many routers.
- Transport Layer Security (TLS) protects one application's connection.
- MACsec protects everything on a link, including Address Resolution Protocol (ARP), routing
  protocol packets and anything else.

MACsec fills a gap the previous lab leaves open. 802.1X checks who plugs in once, at login; after
that, any frame on the cable is believed. MACsec adds proof on every frame: the standard describes
connectionless confidentiality, frame integrity and data origin authenticity
([IEEE 802.1AE-2018](https://standards.ieee.org/ieee/802.1AE/7154/)).

Because a receiver can tell that a frame really comes from the station that claims to have sent it,
MACsec can blunt attacks on Layer 2 protocols.

The cost of working per link is that every hop has to decrypt and encrypt again, so each switch
along the way sees the plain frame.

Setting up keys is outside the standard's scope. A second standard does it, with the MACsec Key
Agreement described below.

On switches and network cards that have a MACsec engine, it runs in hardware. How close to the
port's full speed it gets, and for which frame sizes, depends on that platform, so check the
vendor's figures.

```show
title: Tampering and replay on a MACsec link
text: "Simulated. What a receiver with replay protection on does with frames that didn't come from sw1 as sent. This lab's links leave it off, the Linux default, so there the third frame would be accepted."
start:
  ports:
    sw1:eth1: {text: "MACsec", tone: ok}
    r1:eth1: {text: "MACsec", tone: ok}
simulate:
  - caption: sw1 sends a frame with packet number 41. r1 checks the ICV, sees 41 is new, decrypts and accepts it.
    send:
      - {from: sw1, to: r1, label: "PN 41", color: "#2b8a3e", pdu: {proto: MACsec, AN: 0, PN: 41, ICV: valid}}
  - caption: A tap flips one byte of the next frame. The ICV no longer matches, and r1 drops it.
    send:
      - {from: sw1, to: r1, label: "PN 42, changed", color: "#c92a2a", drop: "ICV check failed", pdu: {proto: MACsec, AN: 0, PN: 42, ICV: does not match}}
  - caption: The tap replays the copy of frame 41 it recorded. Its ICV is valid, but r1 has already accepted 41, so it's dropped as a replay.
    send:
      - {from: sw1, to: r1, label: "PN 41 again", color: "#c92a2a", drop: "PN already seen", pdu: {proto: MACsec, AN: 0, PN: "41 (seen)", ICV: valid}}
```

```figure
type: header
title: A MACsec frame
note: "Layout from IEEE 802.1AE-2018 §9."
fields:
  - {name: Destination MAC, short: Dst, bits: 48, about: "In the clear: switches need it"}
  - {name: Source MAC, short: Src, bits: 48, about: "In the clear"}
  - {name: MACsec EtherType, short: EtherType, bits: 16, value: "0x88E5", highlight: true, about: "Marks the start of the security tag (SecTAG)"}
  - {name: TCI and AN, short: TCI/AN, bits: 8, about: "Flags (SCI present, encrypted) and the 2-bit association number: which key"}
  - {name: Short Length, short: SL, bits: 8, about: "Set only for short frames"}
  - {name: Packet Number, short: PN, bits: 32, highlight: true, about: "Goes up by one per frame; a lower or repeated number is a replay"}
  - {name: Secure Channel Identifier, short: SCI, bits: 64, about: "Sender's MAC address and port: which channel, so which keys"}
  - {name: Encrypted payload, short: "Payload (encrypted)", bits: 64, about: "The original EtherType and everything after it"}
  - {name: Integrity Check Value, short: ICV, bits: 128, highlight: true, about: "16 bytes; covers the headers and the payload"}
```

The security tag (SecTAG) is 16 bytes with the SCI, and the ICV another 16: **32 bytes of overhead**
per frame. A 1500-byte payload needs a 1532-byte link, or the MACsec interface's MTU drops to 1468.

<details class="deeper"><summary>Going deeper: running out of packet numbers</summary>

Every frame sent with one key needs a new packet number, and a key must not be used again once its
numbers run out, so the 32-bit packet number in the SecTAG puts a ceiling on how many frames one key
can protect. The arithmetic is simple: 2^32 divided by the number of frames per second the link
carries. Cisco's MACsec configuration guide for its Catalyst 9000 switches says that on a 40 Gb/s
link the 32-bit space can be used up within a few seconds, which forces frequent key changes; its switches
start a volume-based rekey at about 75% of the space.

The **Extended Packet Numbering** (XPN) cipher suites use a 64-bit packet number instead, which,
according to Cisco's guide, removes the need for frequent rekeying. Linux supports them too:
`ip macsec` offers `gcm-aes-xpn-128` and `gcm-aes-xpn-256`, which need a 96-bit `salt` and a short
secure channel identifier (`ssci`) for each association, in addition to the key.
</details>

### Channels, associations and keys

Each direction is a **secure channel**, named by its sender's SCI. sw1 sends on its channel and
receives on r1's; r1 the other way round. Each channel has up to four **security associations
(SAs)**, numbered 0 to 3, each with its own key. Every frame carries its association number.
That's what makes changing the key smooth: install the next association, then switch to it.

```mermaid
flowchart LR
  subgraph sw1 [sw1 macsec0]
    T1["transmit channel 020000000b010001: SA 0 key 02"]
    R1["receive channel 020000000a010001: SA 0 key 01"]
  end
  subgraph r1 [r1 macsec0]
    T2["transmit channel 020000000a010001: SA 0 key 01"]
    R2["receive channel 020000000b010001: SA 0 key 02"]
  end
  T1 -- "frames from sw1" --> R2
  T2 -- "frames from r1" --> R1
```

Each end's receive association must hold the same key as its peer's transmit association.

In production the keys aren't typed in. The **MACsec Key Agreement (MKA)** protocol, in IEEE
802.1X-2010 and later, does three things:

1. The two ends prove they share a long-term connectivity association key (CAK).
2. They elect a key server.
3. The key server hands out fresh secure association keys (SAKs), and rotates them before the packet
   number runs out.

The CAK can be pre-shared, or derived from an 802.1X login. This lab uses static keys, because
Alpine's wpa_supplicant is built without MACsec support. The frames on the wire are the same.

<details class="deeper"><summary>Going deeper: MKA, step by step</summary>

MKA runs between the two ends of the link inside EAP over LAN (EAPOL) frames. Cisco's Catalyst 9000
MACsec configuration guide describes one vendor's implementation:

1. **The long-term key.** Each end holds a connectivity association key (CAK) and its name, the Connectivity Association Key Name (CKN).
   With a pre-shared key, both are configured. With 802.1X, the CAK is derived from the Extensible Authentication
   Protocol (EAP) Master Session Key and the CKN from the EAP session ID, which ties `security-access-control-dot1x` to
   this lab.
2. **Liveness.** Each end sends MKA protocol data units; a peer's MKA session is removed when none
   arrives within the lifetime (6 s in Cisco's guide).
3. **Key server election.** A key server priority (0–255) decides which end becomes the key
   server; 255 means "never be key server". In Cisco's guide the setting applies to pre-shared-key
   MKA only, not to sessions keyed by EAP-TLS.
4. **Session keys.** The key server provides the secure association keys (SAKs) that protect the
   frames, and replaces them on a timer (`sak-rekey interval`) or when packet numbers run low.

Installing the next key for receiving before using it for sending is the same two-step change you
make by hand in Part 2. If the two ends' pre-shared keys don't match, no session forms; Cisco
switches can then try a configured fallback key chain.
</details>

## Part 1 — Turn MACsec on

### First, let pc1 back on

The previous lab ended with alice's account disabled and her session on pc1 ended, so pc1's port on
sw1 is closed. This lab watches pc1's traffic cross the riser, so turn her account back on and log pc1
in again. On radius, put back the users file this series started with:

```bash on:radius
cat > /etc/raddb/mods-config/files/authorize <<'CONF'
alice Cleartext-Password := "alice-lab-pass"
bob Cleartext-Password := "bob-lab-pass"
      Tunnel-Type = VLAN, Tunnel-Medium-Type = IEEE-802, Tunnel-Private-Group-Id = "20"
CONF
pkill -x radiusd; for i in $(seq 50); do pgrep -x radiusd >/dev/null || break; sleep 0.2; done
radiusd -l /var/log/radius/radius.log
```

The `for` loop waits, for up to 10 seconds, until the old `radiusd` has exited, so the new one does not start while the old one still holds its port or socket.

Then restart pc1's supplicant, so it starts a fresh 802.1X exchange, and check that the port opened:

```bash on:pc1
pkill wpa_supplicant 2>/dev/null; for i in $(seq 50); do pgrep -x wpa_supplicant >/dev/null || break; sleep 0.2; done
wpa_supplicant -B -D wired -i eth1 -c /etc/wpa_supplicant/wired.conf
sleep 3; wpa_cli -i eth1 status | grep -E 'Supplicant PAE state|suppPortStatus'
```

```text
Supplicant PAE state=AUTHENTICATED
suppPortStatus=Authorized
```

In this Part you encrypt the `sw1`–`r1` link, the cable a tap in the riser could read. Step through what the tap sees before and after:

```show
title: The riser tap, before and after
text: "A tap on the sw1–r1 link. Run pc1 reaches the server network before and after Task 1 to watch the real riser: plain pings first, then only EtherType 0x88E5 frames."
live: {link: "sw1:eth1", filter: "icmp or ether proto 0x88e5"}
start:
  ports:
    sw1:eth1: {text: "plain", tone: warn}
    r1:eth1: {text: "plain", tone: warn}
simulate:
  - caption: Before Task 1, pc1's ping crosses the riser as an ordinary frame. A tap there reads the IP addresses and the payload.
    send:
      - {path: [pc1, sw1, r1, radius], label: "ICMP echo (readable)", color: "#c92a2a"}
  - caption: After Task 1, sw1 encrypts the frame on egress from macsec0, adding a SecTAG and an ICV. The tap sees EtherType 0x88E5 and noise.
    ports: {sw1:eth1: {text: "MACsec AN 0", tone: ok}, r1:eth1: {text: "MACsec AN 0", tone: ok}}
    send:
      - {path: [pc1, sw1, r1], label: "0x88E5, encrypted", color: "#2b8a3e", pdu: {proto: MACsec (802.1AE), Source MAC: "02:00:00:00:00:10", EtherType: "0x88E5", TCI/AN: "0x2c, AN 0", PN: 6, SCI: "020000000b010001", Payload: encrypted, ICV: 16 bytes}}
  - caption: r1 checks the ICV and packet number on ingress, decrypts, and routes the plain packet on to radius.
    send:
      - {path: [r1, radius], label: "ICMP echo", color: "#e8590c"}
  - caption: A frame changed in the riser fails the ICV check on r1 and is dropped, and counted.
    send:
      - {from: sw1, to: r1, label: "tampered frame", color: "#c92a2a", drop: "ICV check failed"}
```

**Predict.** sw1's eth1 has an MTU of 1500. If you create macsec0 on it without changing that, what
will macsec0's MTU be, and what happens to a full-size 1500-byte packet from pc1?

**Task 1.** Build the link on both ends. First r1: raise eth1's MTU, create macsec0 with r1's SCI,
add its transmit association and sw1's receive channel and association, and move the address:

```bash on:r1
ip link set eth1 mtu 1532
ip link add link eth1 macsec0 type macsec sci 020000000a010001 encrypt on cipher gcm-aes-128
ip macsec add macsec0 tx sa 0 pn 1 on key 01 a0a1a2a3a4a5a6a7a8a9aaabacadaeaf
ip macsec add macsec0 rx sci 020000000b010001
ip macsec add macsec0 rx sci 020000000b010001 sa 0 pn 1 on key 02 b0b1b2b3b4b5b6b7b8b9babbbcbdbebf
ip addr del 192.168.10.1/24 dev eth1
ip addr add 192.168.10.1/24 dev macsec0
ip link set macsec0 up
```

Then sw1. eth1 is a bridge port, and a MACsec interface needs its lower interface to itself, so eth1
leaves br0 and macsec0 takes its place:

```bash on:sw1
ip link set eth1 nomaster
ip link set eth1 mtu 1532
ip link add link eth1 macsec0 type macsec sci 020000000b010001 encrypt on cipher gcm-aes-128
ip macsec add macsec0 tx sa 0 pn 1 on key 02 b0b1b2b3b4b5b6b7b8b9babbbcbdbebf
ip macsec add macsec0 rx sci 020000000a010001
ip macsec add macsec0 rx sci 020000000a010001 sa 0 pn 1 on key 01 a0a1a2a3a4a5a6a7a8a9aaabacadaeaf
ip link set macsec0 master br0
ip link set macsec0 up
```

```vendors
junos:
  cmd: show security macsec statistics interface xe-0/0/1
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/security-services/topics/task/macsec.html
```

Run **sw1 reaches the server network** and **Capture on the sw1–r1 link** in **Tests**, and
`ip macsec show` on r1:

```text
5: macsec0: protect on validate strict sc off sa off encrypt on send_sci on end_station off scb off replay off
    cipher suite: GCM-AES-128, using ICV length 16
    TXSC: 020000000a010001 on SA 0
        0: PN 27, state on, key 01000000000000000000000000000000
    RXSC: 020000000b010001, state on
        0: PN 20, state on, key 02000000000000000000000000000000
    offload: off
```

A frame on eth1, as a tap would see it (`tcpdump -nei eth1 -XX ether proto 0x88e5` on r1):

```text
04:34:08.397373 02:00:00:00:00:10 > aa:c1:ab:36:83:2c, ethertype 802.1AE MACsec (0x88e5), length 130: an 0, pn 6, flags ECI, sci 020000000b010001,
	0x0000:  aac1 ab36 832c 0200 0000 0010 88e5 2c00  ...6.,........,.
	0x0010:  0000 0006 0200 0000 0b01 0001 7f14 1645  ...............E
	0x0020:  7672 8396 bde3 2302 0128 1b63 9761 72ee  vr....#..(.c.ar.
```

### What happened

The frame keeps its MAC addresses in the clear. The source is pc1's `02:00:00:00:00:10`, because
sw1 bridges pc1's frame; it doesn't route it. Read the rest of the frame in order:

| Field | Value | Means |
|---|---|---|
| EtherType | `0x88e5` | MACsec |
| tag control information (TCI) | `2c` | SCI present, encrypted, association number 0 |
| packet number | `00000006` | 6, this frame's place in the association's count |
| SCI | `020000000b010001` | sw1's channel |
| the rest | ciphertext | no IP header, no Internet Control Message Protocol (ICMP), nothing readable |

tcpdump decodes it as `an 0, pn 6, flags ECI`: E for encrypted, C for changed text, I for "the SCI
is included".

`ip macsec show` never prints a key, only its key identifier (`01`, padded). Each association's `PN`
is the next packet number it will use (transmit) or expects (receive). So it counts the frames sent
or received since Task 1, plus one. Yours depend on how much you pinged: the sample above is from a
test run after the Tests and a few pings from pc1. The `pn 6` in the captured frame is just as
variable.

The answer to the Predict: macsec0 takes 32 bytes off its lower interface's MTU. r1's eth1 starts at
9500 in the lab, so a macsec0 made there without changes gets 9468. On sw1's 1500-byte eth1 that's
1468. br0 then drops to its smallest port's MTU, and a full-size frame no longer fits. That's why
both ends raised eth1 to 1532 first.

```quiz
question: "A tap on the sw1–r1 link after Task 1. What can it still learn?"
choices:
  - text: "The MAC addresses, each frame's length and timing, and the SCI; not the IP addresses or payload"
    correct: true
    why: "Only the Ethernet addresses and the SecTAG travel in the clear; everything from the original EtherType onwards is encrypted."
  - text: "Nothing at all; the whole frame is encrypted"
    why: "Switches need the MAC addresses to forward the frame, so they stay readable."
  - text: "The IP addresses, because only the payload above IP is encrypted"
    why: "MACsec encrypts from the EtherType on, so the IP header is hidden too."
```

## Part 2 — Change the key without dropping the link

### The problem

A key shouldn't live for ever: the more frames one key encrypts, the more there is to attack, and
with GCM-AES-128 the 32-bit packet number must never wrap under the same key. MKA rotates keys for
you; with static keys you roll them yourself, and the order matters.

```show
title: Key rollover, receive first
text: "Step through Task 2 as this lab's run did it: r1 first, the wrong order on purpose, then sw1. Each end sends with one key slot (a secure association, numbered by its AN) and can receive on several."
simplifies: "Five moments of Task 2. The values are from the README's run: sw1's counters between the two ends, and r1's ip macsec show after both. Who sends on which slot is from the commands each end ran."
scene:
  type: lanes
  from: "security-access-control-macsec, Task 2 (ping, ip -s macsec show on sw1, ip macsec show on r1)"
  lanes: [sw1, r1]
  slots: [{s0: "before: slot 0"}, {s1: "r1 rolls first"}, {s2: "pc1's ping"}, {s3: "sw1 catches up"}, {s4: "after: slot 1"}]
start:
  mark: {sw1.s0: {text: "send 0 · receive 0", tone: ok}, r1.s0: {text: "send 0 · receive 0", tone: ok}}
simulate:
  - caption: "Before Task 2, both ends send and receive on key slot 0 (association number, AN, 0). Each end's send key is the other end's receive key."
    pins: {now: s0}
  - caption: "r1 runs its three commands: a new receive slot 1, a new send slot 1, and encodingsa 1, which moves its sending to slot 1 at once. sw1 has no slot 1 yet."
    pins: {now: s1}
    mark: {r1.s1: {text: "send 1 · receive 0, 1", tone: warn}, sw1.s1: {text: "still only slot 0", tone: muted}}
  - caption: "pc1 pings across the link: 2 packets transmitted, 0 received. sw1's counters show why: four frames counted as InPktsNotUsingSA, sent on a slot it has no key for."
    pins: {now: s2}
    mark: {sw1.s2: {text: "4 dropped: no key", tone: bad}, r1.s2: {text: "sends on slot 1", tone: warn}}
  - caption: "sw1 runs the same three commands, with the keys mirrored. Now it can read r1's slot 1, and it sends on slot 1 too."
    pins: {now: s3}
    mark: {sw1.s3: {text: "send 1 · receive 0, 1", tone: ok}}
  - caption: "After both, r1 shows TXSC on SA 1: its slot 1 has counted up to PN 7, and its receive slot 1 to PN 3, so sw1's new frames arrive. Slot 0 stops counting and can be deleted."
    pins: {now: s4}
    mark: {r1.s4: {text: "TXSC on SA 1 · PN 7", tone: ok}, sw1.s4: {text: "r1 receives: PN 3", tone: ok}}
  - caption: "The safe order with two people at two ends: both add the new receive slot first, then both switch sending. Each end must be able to decrypt a slot before its peer sends on it. MKA does exactly that."
    mark: {r1.s1: {text: "too early", tone: bad}}
```

**Predict.** If r1 starts transmitting on association 1 before sw1 has a receive association 1,
which of sw1's counters goes up?

**Task 2.** Roll both ends to association 1 with new keys. On r1:

```bash on:r1
ip macsec add macsec0 rx sci 020000000b010001 sa 1 pn 1 on key 12 d0d1d2d3d4d5d6d7d8d9dadbdcdddedf
ip macsec add macsec0 tx sa 1 pn 1 on key 11 c0c1c2c3c4c5c6c7c8c9cacbcccdcecf
ip link set macsec0 type macsec encodingsa 1
```

and on sw1:

```bash on:sw1
ip macsec add macsec0 rx sci 020000000a010001 sa 1 pn 1 on key 11 c0c1c2c3c4c5c6c7c8c9cacbcccdcecf
ip macsec add macsec0 tx sa 1 pn 1 on key 12 d0d1d2d3d4d5d6d7d8d9dadbdcdddedf
ip link set macsec0 type macsec encodingsa 1
```

Between the two, a ping from pc1 and `ip -s macsec show macsec0` on sw1 showed:

```text
2 packets transmitted, 0 received, 100% packet loss, time 1029ms
    stats: InOctetsValidated InOctetsDecrypted InPktsUnchecked InPktsDelayed InPktsOK InPktsInvalid InPktsLate InPktsNotValid InPktsNotUsingSA InPktsUnusedSA
                           0              1820               0             0        6             0          0              0                4              0
```

After both, on r1:

```text
    TXSC: 020000000a010001 on SA 1
        0: PN 17, state on, key 01000000000000000000000000000000
        1: PN 7, state on, key 11000000000000000000000000000000
    RXSC: 020000000b010001, state on
        0: PN 9, state on, key 02000000000000000000000000000000
        1: PN 3, state on, key 12000000000000000000000000000000
```

### What happened

The first output is the wrong order, on purpose. r1 already sent on association 1, but sw1 had no
key for it, so sw1 dropped four frames as `InPktsNotUsingSA`: the answer to the Predict. The ping
failed until sw1 caught up.

Each end added its new receive association before switching its own transmit. But only the *other*
end's receive association matters. So with two people at two ends, the safe order is: both add
receive, then both switch transmit. MKA does exactly this, with the key server leading.

After both switched, `TXSC ... on SA 1` and the new association's packet numbers count up from 1
while the old ones stop. Delete the old associations (`ip macsec del macsec0 tx sa 0`) once nothing
uses them.

```quiz
question: "What's the safe order for a static MACsec key rollover between two switches?"
choices:
  - text: "Add the new receive association on both ends, then switch transmit on both"
    correct: true
    why: "Each end must be able to decrypt the new association before its peer sends on it."
  - text: "Switch transmit on one end, then add receive on the other"
    why: "Frames sent in between arrive on an association the receiver doesn't have and are dropped as InPktsNotUsingSA."
  - text: "Delete the old associations first, then add the new ones"
    why: "That drops every frame until both new associations exist: an outage instead of a rollover."
```

## Summary

- MACsec encrypts and authenticates every Ethernet frame on one link, so it covers everything above
  Ethernet, ARP and routing protocols included.
- 802.1X proves who plugged in once, at login. MACsec adds a proof to every frame.
- It works hop by hop: each switch along the way sees the plain frame.
- The MAC addresses, the frame's length and its timing stay visible. You saw that in a capture on the
  link.
- The security tag and the integrity check value add 32 bytes, so you raised the link's MTU before
  turning MACsec on.
- Each direction is a channel with up to four associations, and each association has its own key. A
  frame says which association it uses.
- A key rollover is safe when both ends can receive on the new association before either sends on it.
  You rolled in the wrong order and counted the dropped frames.
- In production, MKA hands out and rotates the keys.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| MACsec | the 802.1AE standard: encryption and integrity for Ethernet frames on one link | What MACsec protects |
| SecTAG | the security tag after the MAC addresses, with the association number, packet number and channel | What MACsec protects |
| ICV | the 16-byte integrity check value that shows a changed frame | What MACsec protects |
| Packet number | a counter that goes up per frame, used against replay | What MACsec protects |
| Secure channel, SCI | one direction of the link, and its identifier: the sender's MAC address and port | Channels, associations and keys |
| Security association | one of up to four numbered key slots in a channel | Channels, associations and keys |
| MKA | the protocol that proves both ends share a long-term key, then hands out session keys | Channels, associations and keys |
| CAK, SAK | the long-term key two ends share; the session key that protects the frames | Channels, associations and keys |
| Validate strict | the mode in which frames without a valid tag are dropped | What MACsec protects |
| Rollover | moving to a new association with a new key without stopping the link | Part 2 — Change the key without dropping the link |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check security-access-control-macsec
```

## Security lens

- MACsec is hop by hop: the frame is plain inside each switch. It protects links you don't control,
  not devices; an attacker on sw1 itself sees everything.
- Static keys are fine for a lab and a pain in production: they're typed, copied and rarely changed.
  Use MKA with a pre-shared CAK at least, and rotate the CAK too.
- `validate strict` is what makes MACsec a control: in `check` or `disabled` mode unprotected frames
  are still accepted, and an attacker simply sends plain ones.

## Further consideration

1. Your service provider's Ethernet link between two sites runs over their switches. Would MACsec
   between your two routers work across it, and what would you ask the provider?
2. With 802.1X and MACsec together on an access port (MKA keyed from the 802.1X login), what does
   the attacker with a hub in the first lab's quiz get now?
3. You can roll static keys by hand on two switches. Why does that stop working for fifty links,
   and what would you need before you could move them all to MKA?

## Reference

- [IEEE 802.1AE-2018: MAC Security](https://standards.ieee.org/ieee/802.1AE/7154/): SecTAG, SCI, association numbers, packet numbers (Concepts)
- [ip-macsec(8)](https://man7.org/linux/man-pages/man8/ip-macsec.8.html): `ip link add ... type macsec`, `ip macsec add`, `encodingsa` (Parts 1–2)
- [Linux kernel: drivers/net/macsec.c](https://git.kernel.org/pub/scm/linux/kernel/git/stable/linux.git/tree/drivers/net/macsec.c?h=v6.12): replay protection off by default, and the check it adds (Concepts)
- [Alpine aports, `main/wpa_supplicant/config`](https://gitlab.alpinelinux.org/alpine/aports/-/blob/master/main/wpa_supplicant/config): `CONFIG_MACSEC` left commented out, so Alpine's wpa_supplicant has no MACsec (Concepts)
- [Cisco: MACsec Encryption Configuration Guide (Catalyst 9000)](https://www.cisco.com/c/en/us/td/docs/switches/lan/c9000/sec-crypto/macsec/macsec-encryption-configuration-guide/macsec-encryption.html): MKA keys, lifetime, key server priority, rekey, XPN (folds)
- [IEEE 802.1AE-2018 standard page](https://standards.ieee.org/ieee/802.1AE/7154/): confidentiality, integrity and data origin authenticity; supersedes 802.1AE-2006 (Concepts)
- [Wikipedia: IEEE 802.1AE](https://en.wikipedia.org/wiki/IEEE_802.1AE): publishing history (2006, 802.1AEbn-2011, 802.1AEbw-2013), Layer 2 attacks, key management in 802.1X-2010 (Concepts, Introduction)
- [Kernel Newbies: Linux 4.6](https://kernelnewbies.org/Linux_4.6), §1.6: MACsec in Linux, released May 15, 2016 (Introduction)
- [Juniper: MACsec](https://networkingdocs.hpe.com/documentation/us/en/software/junos/security-services/topics/task/macsec.html): MKA, static CAK mode (Concepts)
