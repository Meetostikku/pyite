# A voice VLAN with LLDP-MED

## Introduction

**The problem.** Many office desks have a single network socket,
and the desk phone and the computer share it: the computer plugs into a small port on the back of
the phone. The office still wants the phones on a network of their own, where their traffic can be
given priority, filtered from the computers and addressed separately (Concepts lists why). A
**voice virtual LAN (VLAN)** (a LAN is a local area network) does that on one cable: the computer's frames stay
untagged in the data VLAN, and the phone's own frames carry a tag for the voice VLAN. The phone
still has to learn which VLAN is for voice, and nobody wants to type that into hundreds of phones.

**Where it came from.** The answer is an announcement from the switch. The Link Layer Discovery
Protocol (LLDP) is a neighbor discovery protocol defined by the Institute of Electrical and
Electronics Engineers (IEEE) as IEEE 802.1AB. It is vendor-neutral, which Cisco's guide gives as the
reason its switches support it: to work with non-Cisco devices ([Cisco, Configuring LLDP, LLDP-MED,
and Wired Location Service](https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst9300/software/release/17-16/configuration_guide/int_hw/b_1716_int_and_hw_9300_cg/configuring_lldp__lldp_med__and_wired_location_service.html)).
LLDP for Media Endpoint Devices (LLDP-MED), its extension for endpoints such as phones, was
published by the Telecommunications Industry Association (TIA), through the American National Standards Institute
(ANSI), as ANSI/TIA-1057 in April 2006
([IETF 68 ECRIT slides, TIA TR-41.4 status](https://www.ietf.org/proceedings/68/slides/ecrit-1/sld3.htm)).

**Where this lab fits.** It is a standalone lab of the Internet Protocol (IP) telephony module, after the secure series
(`voip-secure-dtls` is its last lab) and before `voip-troubleshooting`. It builds on the switch
ports of `switching-vlans` and the phone of `voip-sip-registration-and-first-call`, and it puts into
practice the voice marking and trust that `voip-reading-voice-quality-and-qos` explains.

## Before you start

This lab assumes you know what a virtual network, an access port and a trunk are, and have seen a phone
register with an office phone system. These lessons cover that:

- `switching-vlans`: virtual networks on one switch, access ports and trunks on a Linux bridge.
- `voip-sip-registration-and-first-call`: how a phone registers and calls.

## Scenario

alice has a desk phone. Like many office desks, hers has only one network socket. The phone plugs
into the socket, and her computer, `pc1`, plugs into the PC port on the back of the phone. So one
cable and one switch port serve two devices.

The office wants the phone kept apart from the computers. It does that with a VLAN, a virtual LAN
(local area network): a separate network that shares the same switches and cables. The phone goes in the
**voice VLAN**, VLAN 100. Everything else stays in the **data VLAN**, VLAN 10.

The router `r1` is already set up for both VLANs. In each one it is the gateway, and it runs a DHCP
(Dynamic Host Configuration Protocol) server that hands out addresses. It also has a firewall rule:
only the voice VLAN may reach the server LAN. The PBX (private branch exchange) lives there. A PBX
is the office's own phone system; here it is Asterisk.

Today the phone sits in the data VLAN, just like a PC. So the firewall blocks it from the PBX: it
can't register, and alice can't make calls. In this lab you will:

1. Give the switch port a voice VLAN (Part 1).
2. Let the switch tell the phone about it, with LLDP-MED, a small announcement protocol (Part 2).
3. Watch the phone tag and mark its own voice packets (Part 3).
4. Make sure `pc1` can't sneak into the voice VLAN through the phone (Part 4).

| Node | Role | Addresses |
|---|---|---|
| `pc1` | alice's computer, plugged into the phone's PC port | eth1 `10.0.10.21/24` (DHCP, VLAN 10) |
| `alice` | desk phone, extension 1001 (pjsua), with a two-port switch inside | eth1 → sw1 (network port), eth2 → pc1 (PC port); VLAN 10 address from the pool at the start, `10.0.100.11/24` once in VLAN 100 |
| `sw1` | access switch (Linux bridge with VLANs) | eth2 → alice (VLAN 10 untagged); eth1 → r1 (trunk: VLANs 10 and 100 tagged) |
| `r1` | router, DHCP server, firewall (FRR) | eth2.10 `10.0.10.1/24`, eth2.100 `10.0.100.1/24`, eth1 `10.0.50.1/24` → pbx |
| `pbx` | Asterisk 20 PBX: 1001 and an echo test (600) | `10.0.50.10/24`, gateway `10.0.50.1` |

### What's real here

The VLANs, the LLDP-MED announcements, DHCP, the firewall and the phone's registration are all
real: every packet you capture really crossed the links. Three things stand in for real equipment:

- **The switch is a Linux bridge.** `sw1` is a container running a Linux bridge that understands
  VLANs, configured with the `bridge` and `lldpcli` commands. A real office switch has its own
  command line; the vendor tabs under some commands show the same job on Cisco and Juniper switches.
- **The phone is a program plus a script.** `alice` runs `pjsua`, a command-line phone with no
  handset: it plays a test tone into its calls. A real desk phone reads LLDP-MED in its firmware.
  Here a short script you can read plays the firmware's part (Concepts explains it).
- **The router is a container too.** `r1` runs FRR (the FRRouting suite), with dnsmasq as its DHCP
  server and nftables as its firewall.

Everything runs on one computer, so the times in this workbook are short. They were measured in
this lab; yours will be close, not identical. The `show` cards you step through are animations of
what was measured here. The cards marked **live** show the real packets crossing a link.

### Your tools

- **Terminals.** Click a node to open its shell.
- **The `phone` command** on `alice` drives the phone, as in the other telephony labs:
  `phone status` shows its account and registration, `phone call 600` calls the PBX's echo test,
  and `phone hangup` ends the call.
- **Capture.** Pick a link and watch the packets on it. Each Part names the preset to use.
- **Tests.** One-click buttons that run a command for you, such as **sw1's VLANs per port**.

## Concepts for this lab

This is the short version, just what this lab uses. `voip-reading-voice-quality-and-qos` explains
voice marking and trust in depth.

### VLANs and the 802.1Q tag

**The gist:** a VLAN splits one switch into several separate LANs (local area networks).

A frame in VLAN 10 is only ever delivered to ports in VLAN 10. So broadcasts, address requests and
plain mistakes stay inside their VLAN. To get from one VLAN to another, traffic has to go through a
router, and a router can filter it.

Sometimes frames of several VLANs share one cable. Then each frame carries a small label saying
which VLAN it belongs to: a 4-byte **802.1Q tag**. The name comes from the standard, IEEE 802.1Q
(IEEE is the Institute of Electrical and Electronics Engineers). The tag sits right after the
frame's source MAC (media access control) address. It holds the VLAN number, and also a priority:

```figure
type: header
title: The 802.1Q tag on alice's voice frames
note: "Layout from IEEE 802.1Q. Values measured on alice's eth1 in Part 3."
fields:
  - {name: TPID, bits: 16, value: "0x8100", about: "Tag Protocol Identifier: says a tag follows"}
  - {name: PCP, bits: 3, value: 5, highlight: true, about: "Priority Code Point: the frame's priority, 0-7"}
  - {name: DEI, bits: 1, value: 0, about: "Drop Eligible Indicator"}
  - {name: VID, bits: 12, value: 100, highlight: true, about: "VLAN Identifier"}
```

Read the tag field by field:

- **TPID** (Tag Protocol Identifier), `0x8100`: says "a tag follows".
- **PCP** (Priority Code Point): a priority from 0 to 7. Switches can use it to decide which frame
  waits in the queue and which goes first. It only exists while the frame is tagged.
- **DEI** (Drop Eligible Indicator): this lab leaves it at 0.
- **VID** (VLAN Identifier): the VLAN number, here 100.

A VID of 0 means the frame carries only a priority and no VLAN: Juniper's documentation says VLAN ID 0
is reserved for tagging the priority of frames
([Juniper, 802.1Q VLAN IDs and Ethernet Interface Types](https://networkingdocs.hpe.com/documentation/us/en/software/junos/multicast-l2/topics/concept/ethernet-802-1q-vlan-id-by-interface-type.html)).
The tag is inserted into the existing Ethernet frame between
the source MAC address and the type field, so one cable can carry frames from many VLANs.

### Access ports, trunks and a voice VLAN

**The gist:** a switch port either carries one VLAN with no tags, or several VLANs with tags. A
phone port needs a bit of both.

- An **access port** carries one VLAN, untagged. The PC on it never sees a tag.
- A **trunk** carries several VLANs, tagged. Trunks usually run between switches, or to a router.

On a Linux bridge, a port's untagged VLAN is called its PVID (Port VLAN ID). An untagged frame that
arrives on the port joins that VLAN.

A desk phone with a PC behind it needs something in between, on one port:

- the PC's frames, untagged, in the data VLAN;
- the phone's own frames, tagged, in the voice VLAN.

That's all a **voice VLAN** is on a switch port: one untagged VLAN for the PC, plus one tagged VLAN
for the phone. On this lab's bridge it is two lines of `bridge vlan`.

### Why keep voice apart from data?

- **Priority you can trust.** A switch can give priority to frames from the voice VLAN, and ignore
  the marks a PC puts on its own traffic. The VLAN, not the packet's own claim, says what is voice.
- **A firewall line.** Between VLANs sits a router, and a router can filter. Here `r1` lets only the
  voice VLAN reach the PBX. So a virus on a PC can't flood the phone system or try passwords on it.
- **Separate addresses and settings.** Each VLAN gets its own subnet and its own DHCP address pool.
  Phones get addresses (and, in real networks, phone settings) that PCs don't.
- **Smaller trouble.** A broadcast storm or an address clash among PCs stays in the data VLAN, away
  from the calls.

### LLDP and LLDP-MED

**The gist:** the switch has to tell the phone which VLAN is for voice. Nobody wants to type VLAN
numbers into hundreds of phones by hand.

**LLDP** (Link Layer Discovery Protocol, IEEE 802.1AB) is a small, one-way announcement. Each
device sends it to the neighbor on the other end of its cable, over and over (lldpd, the LLDP
program in this lab, sends one every 30 seconds by default). It says something like "I'm sw1, and
this is my port eth2". Each piece of information in it is one TLV: a type-length-value record (a
type number, a length, then the value).

**LLDP-MED** (LLDP for Media Endpoint Devices) adds TLVs for phones. Its standard is ANSI/TIA-1057:
written by the TIA (Telecommunications Industry Association) and published through ANSI (the
American National Standards Institute). With LLDP-MED:

1. Each device says what kind it is. A switch is a *network connectivity device*. A phone is an
   *endpoint*, class III (a communication device).
2. The switch can then send a **network policy** for an application such as "voice". It says: use
   *this* VLAN, tagged, with *this* PCP and *this* DSCP (Differentiated Services Code Point). The
   DSCP is a second priority mark, in the Internet Protocol (IP) header; the next section explains
   it.

A switch sends its LLDP-MED TLVs only once it has heard an LLDP-MED endpoint on the port. Cisco
documents this for its Catalyst switches.

Besides the network policy this lab uses, Cisco's guide lists TLVs for power management, inventory
(hardware and firmware revisions, serial number, manufacturer, model and asset ID) and location, which
can be civic, geographic or an emergency location identifier number
([Cisco, Configuring LLDP, LLDP-MED, and Wired Location Service](https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst9300/software/release/17-16/configuration_guide/int_hw/b_1716_int_and_hw_9300_cg/configuring_lldp__lldp_med__and_wired_location_service.html)).

Until a policy arrives, the phone simply sits in the
port's untagged VLAN with the PC. That is where Part 1 finds it, with its REGISTER dropped at r1.

### Two marks: PCP and DSCP

**The gist:** a voice packet carries two priority marks, one for the local switches and one for
the whole path.

- The **PCP** rides in the 802.1Q tag. So it lives only as long as the tag, and the first router
  takes the tag off.
- The **DSCP** is 6 bits in the IP header, defined in Request for Comments
  (RFC) 2474. The IP header survives across routers, so the DSCP reaches the PBX.

Voice is marked DSCP 46, called **EF** (Expedited Forwarding, RFC 3246). RFC 4594 §4.1 recommends
EF for telephony. The network policy carries both marks, so the phone sets both.

### The phone in this lab

A real desk phone reads LLDP-MED in its firmware. This lab's phone is pjsua on Linux, so a short
script plays the firmware's part. It is `/usr/local/sbin/phone-firmware` on `alice`, about 50 lines
you can read. It:

1. runs lldpd as an LLDP-MED class III endpoint, so the switch knows a phone is there;
2. reads the switch's voice policy every 2 seconds;
3. when a policy arrives, makes a VLAN interface for that VLAN;
4. marks its voice packets with the PCP and DSCP from the policy;
5. asks DHCP for an address in that VLAN, and restarts the phone so it registers from there.

It writes what it does to `/var/log/firmware.log`.

Inside, the phone is a small switch. A bridge, `br0`, joins its network port (eth1) and its PC port
(eth2). It passes the PC's untagged frames straight through.

## Part 1 — One port, two VLANs

### The idea

Right now `sw1`'s port to alice, eth2, is a plain access port in VLAN 10. Every frame that comes in
untagged lands in VLAN 10: `pc1`'s, and the phone's too. So:

1. The phone gets an address in the data VLAN.
2. Its REGISTER goes to `r1`. That is the SIP (Session Initiation Protocol) message that signs the
   phone in to the PBX.
3. `r1`'s firewall drops it, because it comes from the data VLAN.

```show
title: Before the voice VLAN, the phone is just another PC
text: Step through what happens to pc1's and the phone's frames on sw1 eth2 today.
simplifies: DHCP is shown as two of its four messages (Discover and Offer), and one REGISTER stands for all the phone's resends.
tables:
  "sw1: VLANs on eth2":
    columns: [VLAN, tagged or untagged]
    rows:
      - ["10", "untagged (PVID)"]
simulate:
  - caption: The table shows sw1's port eth2 today. It has one VLAN, 10, untagged; PVID means "untagged frames arriving here join this VLAN". pc1's frames leave the phone's PC port untagged, cross the phone's bridge and arrive untagged on sw1 eth2. sw1 puts them in VLAN 10, the port's PVID.
    send:
      - path: [pc1, alice, sw1]
        label: untagged frame
        color: "#e8590c"
    ports: {"sw1:eth2": {text: "VLAN 10", tone: info}}
  - caption: The phone has heard of no voice VLAN, so it sends untagged too. Its DHCP request lands in VLAN 10 and r1 gives it an address from the data pool.
    send:
      - path: [alice, sw1, r1]
        label: DHCP Discover
        color: "#1c7ed6"
      - {path: [r1, sw1, alice], label: DHCP Offer, color: "#2b8a3e", at: 1.6}
  - caption: Its REGISTER goes to r1 from a 10.0.10.x address. r1 only lets the voice VLAN reach the server LAN, so it drops it. The phone retries and gives up with 408 Request Timeout. So nothing is broken; the phone is simply in the wrong VLAN, and Task 1 starts the fix at the switch port.
    send:
      - path: [alice, sw1, r1, pbx]
        label: REGISTER
        color: "#1c7ed6"
        drop: "data VLAN: blocked"
        pdu: {proto: SIP REGISTER, source IP: 10.0.10.x, destination IP: 10.0.50.10}
```

### See it

First confirm the symptom on the phone. On `alice`, ask the phone for its state, and read the
firmware's log:

```bash on:alice
phone status
cat /var/log/firmware.log
```

```text
 *[ 1] Alice <sip:1001@10.0.50.10>: 408/Request Timeout (expires=-1)

09:12:28 no LLDP-MED voice policy: using the untagged VLAN
udhcpc: lease of 10.0.10.112 obtained from 10.0.10.1, lease time 3600
09:12:31 address in the untagged VLAN: 10.0.10.112/24
09:12:32 phone started
```

Read it top to bottom:

- The first line is `phone status`. `[ 1]` is the phone's SIP account, `Alice
  <sip:1001@10.0.50.10>`: extension 1001 at the PBX. Its last registration result is
  `408/Request Timeout`: the phone asked and never got an answer.
- The rest is the firmware's log. It found no voice policy, so it fell back to the untagged VLAN.
- `udhcpc` (the small DHCP client the phone uses) got `10.0.10.112` from `10.0.10.1`, r1's address
  in the data VLAN. Yours may differ: it comes from the data pool.
- Then the phone started, and its REGISTER went unanswered.

Now see where the REGISTER went. On `r1`, list the firewall table. `nft` is the nftables command;
`list table inet office` prints the table named `office` in the `inet` family (the family that
covers both IPv4 and IPv6), with its counters:

```bash on:r1
nft list table inet office
```

```text
		oifname "eth1" ip saddr != 10.0.100.0/24 counter packets 11 bytes 6479 drop comment "only the voice VLAN reaches the servers"
```

This is the line that matters, out of the table. Read it left to right:

| Part | Meaning |
|---|---|
| `oifname "eth1"` | the packet is leaving on eth1, toward the server LAN and the PBX |
| `ip saddr != 10.0.100.0/24` | its source address is *not* in the voice VLAN's subnet |
| `counter packets 11 bytes 6479` | this rule has matched 11 packets, 6479 bytes in all |
| `drop` | and thrown each one away |
| `comment "…"` | a note for people; it changes nothing |

Those 11 packets are the phone's REGISTER attempts. SIP resends a
request that gets no answer, and gives up after 32 seconds (RFC 3261 §17.1.2.2).

Last, the switch port. `bridge vlan show` lists each bridge port and the VLANs it carries:

```bash on:sw1
bridge vlan show
```

```text
port              vlan-id
eth1              10
                  100
eth2              10 PVID Egress Untagged
```

Read the flags after each VLAN number:

- `PVID`: untagged frames that arrive on this port join this VLAN.
- `Egress Untagged`: frames of this VLAN leave the port without a tag.
- No flags: the VLAN is carried tagged, both in and out.

So the trunk eth1 already carries both VLANs, tagged. The phone's port eth2 has only VLAN 10,
untagged.

**Task 1.** Add the voice VLAN to alice's port on `sw1`: VLAN 100, tagged, next to the untagged data
VLAN 10. The first command adds the VLAN; the second shows the port again:

- `bridge vlan add`: add a VLAN to a bridge port.
- `dev eth2`: the port, alice's.
- `vid 100`: the VLAN ID. With no `pvid` and no `untagged` after it, the VLAN is tagged.
- `bridge vlan show dev eth2`: list just that port's VLANs.

```bash on:sw1
bridge vlan add dev eth2 vid 100
bridge vlan show dev eth2
```

```vendors
ios-xe:
  cmd: |
    interface gigabitethernet1/0/1
     switchport voice vlan 100
    # the data VLAN stays the port's access VLAN; verify with:
    show interfaces gigabitethernet1/0/1 switchport
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst9300/software/release/17-18/configuration_guide/vlan/b_1718_vlan_9300_cg/configuring_voice_vlans.html
junos:
  cmd: |
    set vlans data-vlan vlan-id 10
    set vlans voice-vlan vlan-id 100
    set interfaces ge-0/0/2 unit 0 family ethernet-switching interface-mode access
    set interfaces ge-0/0/2 unit 0 family ethernet-switching vlan members data-vlan
    set switch-options voip interface ge-0/0/2.0 vlan voice-vlan
  doc: https://networkingdocs.hpe.com/documentation/en_US/junos13.2/topics/example/802-1x-pnac-voip-no-802-1x-ex-series-configuring-els.html
```

```text
port              vlan-id
eth2              10 PVID Egress Untagged
                  100
```

### What happened

eth2 now lists two VLANs: 10 with `PVID Egress Untagged`, as before, and 100 with no flags. That
makes it a voice port:

- Untagged frames still join VLAN 10, its PVID. pc1 sees no change.
- Frames tagged 100 are accepted into VLAN 100, and frames of VLAN 100 leave tagged.

Cisco calls this `switchport voice vlan`; on Juniper it is the `voip` statement. Both do the same
job as your two lines of VLAN membership.

But run `phone status` on `alice` again: nothing changed. The switch is ready for tagged voice, but
the phone has no idea. A VLAN is a switch setting. The phone has to be *told*, and that's Part 2.

```quiz
question: "After Task 1, pc1 sends an ordinary untagged frame. Which VLAN does sw1 put it in?"
choices:
  - text: "VLAN 10, the port's PVID"
    correct: true
    why: "An untagged frame joins the port's PVID. Adding VLAN 100 as tagged changed nothing for untagged frames."
  - text: "VLAN 100, the voice VLAN now on the port"
    why: "VLAN 100 is tagged on eth2: only frames that arrive with a VLAN 100 tag join it."
  - text: "Both VLANs, since eth2 is in both"
    why: "A frame belongs to exactly one VLAN. Untagged means the PVID, VLAN 10."
```

```quiz
question: "Why is the phone still unregistered after Task 1?"
choices:
  - text: "It still sends untagged, so its frames still land in the data VLAN, which r1's firewall keeps away from the PBX"
    correct: true
    why: "Nothing has told the phone to tag. Until it does, the switch can only put it in the PVID, VLAN 10."
  - text: "sw1's trunk to r1 doesn't carry VLAN 100"
    why: "It does, from the start: `bridge vlan show` lists VLAN 100 on eth1."
  - text: "The PBX rejects phones in VLAN 100"
    why: "The PBX never sees the REGISTER: r1 drops it because it comes from the data VLAN."
```

## Part 2 — LLDP-MED tells the phone

### The idea

The phone needs three facts: which VLAN carries voice, whether to tag it, and how to mark it.
LLDP-MED's **network policy** TLV carries exactly those three, for one application type, here
*voice*.

LLDP has no requests or replies, only announcements. Still, the exchange works like a little
handshake:

1. The phone announces itself as an LLDP-MED endpoint (class III, a communication device).
2. The switch has now heard an LLDP-MED endpoint on eth2. So it adds its LLDP-MED TLVs, including
   the network policy, to what it sends on that port.
3. The phone reads the policy, joins VLAN 100 tagged, and asks DHCP for an address *there*.

The network policy TLV is 10 bytes. Below is the one `sw1` sends after Task 2, captured on alice's
link. The highlighted fields are the ones the phone acts on:

```figure
type: header
title: "sw1's LLDP-MED network policy TLV, as captured"
note: "Layout from ANSI/TIA-1057 (the Network Policy TLV); bytes from a capture on alice's eth1, decoded by Wireshark."
hex: "fe 08 00 12 bb 02 01 40 c9 6e"
fields:
  - {name: TLV type, short: Type, bits: 7, value: 127, about: "organizationally specific TLV"}
  - {name: Length, bits: 9, value: 8, about: "8 bytes of value follow"}
  - {name: OUI, bits: 24, value: "00-12-BB", about: "the TIA's organizationally unique identifier"}
  - {name: Subtype, bits: 8, value: 2, about: "LLDP-MED subtype 2: network policy"}
  - {name: Application type, short: App, bits: 8, value: 1, about: "1: voice"}
  - {name: Unknown policy, short: U, bits: 1, value: 0, about: "0: the policy is defined"}
  - {name: Tagged, short: T, bits: 1, value: 1, highlight: true, about: "1: use the VLAN tagged"}
  - {name: Reserved, short: X, bits: 1, value: 0, about: "reserved"}
  - {name: VLAN ID, bits: 12, value: 100, highlight: true, about: "the voice VLAN"}
  - {name: L2 priority, short: PCP, bits: 3, value: 5, about: "the 802.1Q priority to use"}
  - {name: DSCP, bits: 6, value: 46, about: "the DSCP to use: 46, EF"}
```

How a receiver recognizes it:

- Type 127 means "organizationally specific": the organization named next defined what follows.
- The OUI (organizationally unique identifier) `00-12-BB` belongs to the TIA. So the receiver
  knows these TLVs are LLDP-MED.
- Subtype 2 says which LLDP-MED TLV it is: the network policy.

The rest is the policy itself: application 1 (voice), tagged, VLAN 100, PCP 5, DSCP 46.

```show
title: LLDP-MED moves the phone into the voice VLAN
text: Step through the announcements, then what the phone's firmware does with the policy.
simplifies: DHCP is shown as Discover and Offer (its Request and acknowledgment are left out), and the PBX's first 401 challenge to the REGISTER is left out.
tables:
  "alice: voice settings":
    columns: [setting, value]
    rows:
      - [VLAN, "none (untagged)"]
      - [address, "10.0.10.x"]
      - [registered, "no"]
simulate:
  - caption: The phone announces itself in LLDP as an LLDP-MED endpoint, class III. Until it hears that, sw1 sends only plain LLDP on the port.
    send:
      - from: alice
        to: sw1
        label: LLDP (MED class III)
        color: "#1c7ed6"
        pdu: {proto: LLDP, System Name: alice, MED class: Endpoint Class III}
  - caption: sw1 now includes its LLDP-MED TLVs on eth2, among them the network policy for voice. LLDP is one-way; nothing is acknowledged.
    send:
      - from: sw1
        to: alice
        label: LLDP + network policy
        color: "#1c7ed6"
        pdu: {proto: LLDP-MED Network Policy, Application: Voice (1), Tagged: "yes", VLAN ID: 100, L2 priority: 5, DSCP: 46}
        tag: [VLAN ID, L2 priority, DSCP]
  - caption: The firmware makes a VLAN 100 interface, br0.100, and asks DHCP for an address on it. The request now leaves tagged 100, so it lands in the voice VLAN and r1 answers from that pool.
    send:
      - path: [alice, sw1, r1]
        label: "DHCP Discover (VLAN 100)"
        color: "#1c7ed6"
      - {path: [r1, sw1, alice], label: "DHCP Offer 10.0.100.11", color: "#2b8a3e", at: 1.6}
    ports: {"alice:eth1": {text: "tags VLAN 100", tone: ok}}
    tables: {"alice: voice settings": {set: [[VLAN, "100, tagged"], [address, "10.0.100.11"]]}}
  - caption: The phone restarts its SIP account and registers from 10.0.100.11. r1 lets the voice VLAN through, and the PBX answers. The table now shows the outcome. The phone is in VLAN 100, tagged, with a voice address, and registered. Nobody touched the phone; the switch told it.
    send:
      - path: [alice, sw1, r1, pbx]
        label: REGISTER
        color: "#1c7ed6"
        pdu: {proto: SIP REGISTER, source IP: 10.0.100.11, destination IP: 10.0.50.10}
      - {path: [pbx, r1, sw1, alice], label: 200 OK, color: "#2b8a3e", at: 2.4}
    tables: {"alice: voice settings": {set: [[registered, "yes, 200 OK"]]}}
```

### See it

First, see what `sw1` tells the phone today. `lldpcli` is lldpd's command line; `show neighbors
details` prints everything heard from the neighbor, and `ports eth1` limits it to alice's network
port. Run **What sw1 tells the phone (LLDP)** from Tests, or:

```bash on:alice
lldpcli show neighbors details ports eth1
```

Look for the LLDP-MED part. It has a device type and capabilities, but no network policy yet.

Then watch the announcements live on alice's link with the **LLDP** preset. After Task 2 the next
announcement came within a second (measured), then every 30 seconds:

```show
title: LLDP on alice's link, live
text: Press ▶ Live, then do Task 2 on sw1. sw1's announcements now carry the network policy.
live:
  link: alice:eth1
  filter: LLDP
```

**Task 2.** On `sw1`, send the phone a network policy for voice: VLAN 100, tagged, priority
*voice* (PCP 5) and DSCP 46. The command reads almost like the sentence:

| Words | Meaning |
|---|---|
| `lldpcli configure ports eth2` | change what lldpd sends on eth2, alice's port only |
| `med policy` | an LLDP-MED network policy TLV |
| `application voice` | the policy is for the voice application (application type 1) |
| `tagged` | the phone should tag this VLAN; without it, no VLAN ID is sent (What happened explains) |
| `vlan 100` | the voice VLAN |
| `priority voice` | the 802.1Q priority by name: *voice* is PCP 5 |
| `dscp 46` | the DSCP to mark voice with: 46, EF |

```bash on:sw1
lldpcli configure ports eth2 med policy application voice tagged vlan 100 priority voice dscp 46
```

```vendors
ios-xe:
  cmd: |
    network-policy profile 1
     voice vlan 100 cos 5
    interface gigabitethernet1/0/1
     network-policy profile 1
     lldp med-tlv-select network-policy
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst9300/software/release/17-14/configuration_guide/int_hw/b_1714_int_and_hw_9300_cg/configuring_lldp__lldp_med__and_wired_location_service.html
junos:
  cmd: |
    # the VLAN comes from the voip statement (Task 1); the priority from its forwarding class
    set switch-options voip interface ge-0/0/2.0 forwarding-class assured-forwarding
    set protocols lldp-med interface ge-0/0/2
  doc: https://networkingdocs.hpe.com/documentation/en_US/junos13.2/topics/example/802-1x-pnac-voip-no-802-1x-ex-series-configuring-els.html
```

On `sw1`, check both sides of the port. `show interfaces` prints what sw1 itself announces on
eth2; `show neighbors` prints what it has heard there, which should be an LLDP-MED phone:

```bash on:sw1
lldpcli show interfaces ports eth2 details
lldpcli show neighbors ports eth2 details
```

```vendors
ios-xe:
  cmd: |
    show network-policy profile
    show lldp neighbors gigabitethernet1/0/1 detail
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst9300/software/release/17-14/configuration_guide/int_hw/b_1714_int_and_hw_9300_cg/configuring_lldp__lldp_med__and_wired_location_service.html
```

**Predict:** the phone's address will change. Which DHCP pool will it come from, and why that one?

Then, on `alice`, read the policy and what the firmware did with it:

```bash on:alice
lldpcli show neighbors details ports eth1
cat /var/log/firmware.log
```

```text
    LLDP-MED Network Policy for: Voice, Defined: yes
      VLAN:         100
      Priority:     Voice
      PCP:          5
      DSCP Value:   46

09:13:18 LLDP-MED voice policy: VLAN 100, priority 5, DSCP 46
udhcpc: lease of 10.0.100.11 obtained from 10.0.100.1, lease time 3600
09:13:19 address in the voice VLAN: 10.0.100.11/24
09:13:21 phone restarted, registering from VLAN 100
```

Read the two parts:

- **The policy, as the phone heard it.** `Defined: yes` means a real policy (the *Unknown policy*
  bit is 0). Then the VLAN, the priority by name and by number (`Voice`, PCP `5`), and the DSCP,
  `46`: exactly what Task 2 configured.
- **The firmware's log.** One line per step: it read the policy, got `10.0.100.11` from
  `10.0.100.1` (r1's address in the voice VLAN), and restarted the phone to register from there.

```show
title: The policy the phone heard, and what it did next
text: Step through alice's own view after Task 2, the LLDP-MED policy from sw1 and then her firmware's log, line by line.
simplifies: "Only the network policy is kept from lldpcli's neighbor details; the chassis, port and other LLDP-MED lines are cut. The log is as printed above, from one run of this lab."
scene:
  type: terminal
  host: alice
  prompt: "#"
  from: "this lab's run after Task 2, lldpd (lldpcli) and the phone's firmware log on alice"
simulate:
  - caption: "What sw1 told the phone (the LLDP-MED network policy for voice): use VLAN 100, tag voice with priority 5 (PCP, the 802.1Q priority bits) and mark it DSCP 46. Defined: yes means it is a real policy, not a placeholder."
    run:
      cmd: lldpcli show neighbors details ports eth1
      out: |
            LLDP-MED Network Policy for: Voice, Defined: yes
              VLAN:         100
              Priority:     Voice
              PCP:          5
              DSCP Value:   46
      hl: {"VLAN:         100": ok, "PCP:          5": info, "DSCP Value:   46": ok}
  - caption: "The phone's firmware read the same three values from the policy."
    run:
      cmd: cat /var/log/firmware.log
      out: "09:13:18 LLDP-MED voice policy: VLAN 100, priority 5, DSCP 46"
      hl: {"VLAN 100, priority 5, DSCP 46": info}
  - caption: "It asked for an address with its requests tagged VLAN 100, so the answer came from r1's voice VLAN pool (10.0.100.1): a voice address, one second after the policy."
    run:
      out: |
        udhcpc: lease of 10.0.100.11 obtained from 10.0.100.1, lease time 3600
        09:13:19 address in the voice VLAN: 10.0.100.11/24
      hl: {"10.0.100.11/24": ok}
  - caption: "Then it restarted the phone, which registered again from VLAN 100. Nobody touched the phone: the switch's announcement moved it."
    run:
      out: "09:13:21 phone restarted, registering from VLAN 100"
      hl: {"registering from VLAN 100": ok}
```

And on the PBX, check who is registered. `asterisk -rx "…"` connects to the running Asterisk, runs
the one command in quotes and prints the answer; `pjsip show contacts` lists the phones registered:

```bash on:pbx
asterisk -rx "pjsip show contacts"
```

```text
  Contact:  1001/sip:1001@10.0.100.11:5060;ob              14eac6b9c6 NonQual         nan
```

Extension `1001` is now reachable at `10.0.100.11`, the voice address. The other columns are as in
`voip-sip-registration-and-first-call`: an identifier to ignore, `NonQual` (the PBX sends no
keep-alive checks of its own) and `nan` (so no round-trip time to show).

### What happened

The policy reached the phone within a second of the command. The phone was registered from the
voice VLAN about four seconds after it. That was measured in a capture on alice's link, which
showed, in order:

1. LLDP, with the policy;
2. DHCP Discover, Offer, Request and its acknowledgment (ACK);
3. REGISTER, the PBX's 401 challenge, the REGISTER again with credentials, and 200 OK.

Every step after the policy is ordinary: DHCP and SIP don't know about VLANs. The only change is
that the phone's frames now carry a VLAN 100 tag. So the switch puts them in VLAN 100, and `r1`
sees them arrive on eth2.100. Its DHCP server then hands out an address from the voice pool
(`10.0.100.11` is reserved for the host name `alice`).

**The word `tagged` matters.** Try the same command without it. The policy still arrives, but with
no VLAN ID in it: `lldpcli` on `alice` shows the PCP and DSCP, but no VLAN line. An untagged policy
leaves the phone in the untagged VLAN. lldpd's manual also notes that the priority is usually
ignored without a VLAN, which leaves only the DSCP. lldpd's own manual example leaves `tagged` out,
so it's an easy mistake.

`sw1` also sends standard IEEE 802.1 TLVs listing the port's VLANs (`VLAN: 100, pvid: no` in
`lldpcli show interfaces ports eth2 details` on `sw1`). But a phone doesn't act on that list. Only
the network policy says "this one is for voice".

<details class="deeper"><summary>Going deeper: what else is in sw1's LLDP-MED announcement</summary>

`sw1` also sends an LLDP-MED capabilities TLV (device type *Network Connectivity*, which TLVs it
supports) and, unless told not to, inventory TLVs: hardware, firmware and software revision,
serial number, manufacturer and model. This lab runs lldpd with `-i`, which leaves the inventory
out: in a container, those values describe the computer the lab runs on. A phone's inventory is
how an asset database learns which phone is on which port.

</details>

```quiz
question: "sw1 sends the voice policy with `tagged` left out. What does the phone get?"
choices:
  - text: "A policy with a DSCP but no VLAN, so it stays untagged in the data VLAN"
    correct: true
    why: "An untagged policy has no VLAN ID to give. The phone sends untagged, so sw1 puts it in VLAN 10, and r1 still keeps it away from the PBX."
  - text: "VLAN 100, untagged"
    why: "Untagged frames on eth2 always join the PVID, VLAN 10. There is no way to be untagged in VLAN 100 on that port."
  - text: "Nothing at all: the TLV isn't sent"
    why: "The TLV is sent, with the Tagged bit 0 and no VLAN; `lldpcli` on alice still shows the priority and DSCP."
```

```quiz
question: "The phone registered from 10.0.100.11 right after the policy arrived. What made r1's DHCP server pick the voice pool?"
choices:
  - text: "The request arrived tagged VLAN 100, so it came in on r1's eth2.100 interface"
    correct: true
    why: "A DHCP server answers from the subnet of the interface the request came in on. The VLAN tag decided the interface."
  - text: "The phone asked for a voice address in its DHCP request"
    why: "The phone sent its host name, `alice`, which only picks the address within the pool. The VLAN picked the pool."
  - text: "LLDP-MED told r1 about the phone"
    why: "LLDP only reaches the neighbor on the cable, here sw1. r1 never sees alice's LLDP."
```

## Part 3 — The phone tags and marks its voice

### The idea

The policy gave the phone two marks for its voice, and they live in different headers:

- The PCP sits in the 802.1Q tag, which only exists between the phone and the router.
- The DSCP sits in the IP header, and travels all the way to the PBX.

The policy is for the *voice* application: the media, the sound itself. LLDP-MED has a separate
*voice-signaling* application type, for networks that want SIP treated differently.

The figure shows one voice packet, header by header, on each hop:

```figure
type: stack
title: One of alice's voice packets, hop by hop
note: "Measured with tcpdump -e on alice eth1 and pbx eth1."
layers:
  - {name: Ethernet, bytes: 14}
  - {name: 802.1Q tag, bytes: 4}
  - {name: IPv4, bytes: 20}
  - {name: UDP, bytes: 8}
  - {name: RTP + voice, bytes: 172}
hops:
  - {at: "alice → sw1", values: {802.1Q tag: "VID 100, PCP 5", IPv4: "DSCP 46 (EF)"}}
  - {at: "sw1 → r1", values: {802.1Q tag: "VID 100, PCP 5", IPv4: "DSCP 46 (EF)"}}
  - {at: "r1 → pbx", values: {IPv4: "DSCP 46 (EF), TTL 63"}, drop: [802.1Q tag]}
```

```show
title: "Two marks: one for the LAN, one for the whole path"
text: Step through one voice packet from alice to the PBX and see which mark survives.
simplifies: One packet stands for the whole voice stream, and only its two marks are shown.
tables:
  "the packet's marks":
    columns: [where, PCP, DSCP]
    rows: []
simulate:
  - caption: The phone sends its voice tagged VLAN 100 with PCP 5, and with DSCP 46 (EF) in the IP header, as the policy said.
    send:
      - from: alice
        to: sw1
        label: RTP, VLAN 100
        color: "#e8590c"
        pdu: {proto: 802.1Q + IPv4, VID: 100, PCP: 5, DSCP: 46 EF}
    tables: {"the packet's marks": {set: [["alice → sw1", "5", "46"]]}}
  - caption: On the trunk to r1 the frame keeps its tag, so sw1 and any switch after it can see PCP 5.
    send:
      - {from: sw1, to: r1, label: "RTP, VLAN 100", color: "#e8590c"}
    tables: {"the packet's marks": {set: [["sw1 → r1", "5", "46"]]}}
  - caption: r1 routes the packet onto the server LAN. Routing builds a new Ethernet frame, untagged, so the PCP is gone (no tag, in the table); the DSCP in the IP header goes on to the PBX. In the end, switches on the phone's LAN can use either mark, but only the DSCP is left for anything past r1.
    send:
      - {from: r1, to: pbx, label: RTP, color: "#e8590c"}
    tables: {"the packet's marks": {set: [["r1 → pbx", "no tag", "46"]]}}
```

### See it

To see the marks, you need voice on the wire, so make a call. The echo test, 600, sends everything
back, so there is voice in both directions.

Run **Voice frames on the phone's uplink** from Tests: it calls the echo test and prints four
voice packets on alice's eth1. Or capture live with the **DSCP EF** preset:

```show
title: Voice marked EF, live
text: Press ▶ Live, then call 600 from alice. Only packets marked DSCP 46 move.
live:
  link: alice:eth1
  filter: DSCP EF
```

Or do it by hand. Start the call:

```bash on:alice
phone call 600
```

Then capture four voice packets, and hang up. The capture command, piece by piece:

| Piece | Meaning |
|---|---|
| `timeout 4` | stop the capture after 4 seconds, whatever happens |
| `tcpdump` | the packet capture program |
| `-e` | print the Ethernet header too, so the 802.1Q tag shows |
| `-nn` | print addresses and ports as numbers, not names |
| `-v` | verbose: print IP header fields such as the type-of-service (TOS) byte and the time to live (TTL) |
| `-c 4` | stop after 4 packets |
| `-i eth1` | capture on eth1, the phone's network port |
| `"udp and not port 5060"` | only User Datagram Protocol (UDP) packets that aren't SIP (port 5060): the voice |

```bash on:alice
timeout 4 tcpdump -e -nn -v -c 4 -i eth1 "udp and not port 5060"
phone hangup
```

```text
aa:c1:ab:97:ec:26 > aa:c1:ab:7c:07:a1, ethertype 802.1Q (0x8100), length 218: vlan 100, p 5, ethertype IPv4 (0x0800), (tos 0xb8, ttl 64, ..., length 200)
    10.0.100.11.4002 > 10.0.50.10.10020: UDP, length 172
aa:c1:ab:7c:07:a1 > aa:c1:ab:97:ec:26, ethertype 802.1Q (0x8100), length 218: vlan 100, p 0, ethertype IPv4 (0x0800), (tos 0x0, ttl 63, ..., length 200)
    10.0.50.10.10020 > 10.0.100.11.4002: UDP, length 172
```

**Predict:** the second packet is the PBX's voice coming back. Why is it `p 0` and `tos 0x0`?

### What happened

Each packet takes two lines. Read the first packet, alice's voice, piece by piece:

| Piece | Meaning |
|---|---|
| `aa:c1:ab:97:ec:26 > aa:c1:ab:7c:07:a1` | source and destination MAC addresses |
| `ethertype 802.1Q (0x8100)` | a tag follows: the TPID |
| `length 218` | the whole frame, in bytes |
| `vlan 100, p 5` | the 802.1Q tag: VID 100, PCP 5 |
| `tos 0xb8` | the IP header's old TOS byte, which holds the DSCP |
| `ttl 64` | the TTL: 64, since no router has handled the packet yet |
| `10.0.100.11.4002 > 10.0.50.10.10020` | from alice's port 4002 to the PBX's port 10020 |
| `UDP, length 172` | a UDP payload of 172 bytes |

**The DSCP.** It is the top six bits of the TOS byte. `0xb8` is `10111000` in binary, so the DSCP
is `101110`: 46, EF.

**The sizes add up.** The frame is 218 bytes:

- 14 bytes of Ethernet header and 4 of tag;
- an IP packet of 200 bytes: 20 of IP header, 8 of UDP header, and 172 of RTP (the Real-time
  Transport Protocol);
- the 172 bytes of RTP are a 12-byte header plus 160 bytes of G.711 voice, which is 20 ms of sound.

A capture on `pbx` eth1 shows the same packets one router later: `tos 0xb8` still, TTL 63 (r1
took one off), and no tag.

The phone's SIP packets on the same link show `vlan 100, p 0` and `tos 0x0`. The policy was for
voice, and the firmware marks only the media ports.

**The answer to the prediction:** a packet's marks are set by whoever *sends* it. The policy told
the phone how to mark what it sends. The PBX was told nothing, so it sends DSCP 0. And `r1` tags
the frame toward sw1 with priority 0, because nothing told it otherwise. Marking the PBX's voice is
a job for the PBX itself or for `r1` (the `voip-qos` series does both).

```quiz
question: "A second router sits between r1 and the PBX. Which of alice's marks can it still read?"
choices:
  - text: "Only the DSCP: the 802.1Q tag and its PCP ended at r1"
    correct: true
    why: "The PCP lives in the Ethernet frame's tag. Routing builds a new frame, so the tag stops at the first router; the DSCP is in the IP header and goes all the way."
  - text: "Both, because r1 copies the tag along"
    why: "r1's link to the server LAN is untagged; the capture on pbx eth1 shows no tag at all."
  - text: "Neither: routers clear all marks"
    why: "r1 leaves the DSCP alone, which is why the PBX still sees `tos 0xb8`."
```

```quiz
question: "`tcpdump -v` shows `tos 0xb8`. What DSCP is that?"
choices:
  - text: "46, EF"
    correct: true
    why: "The DSCP is the top 6 bits: 0xb8 is 10111000, and 101110 is 46."
  - text: "184"
    why: "184 is the whole byte, 0xb8. The bottom two bits are a separate field (for congestion signaling), not part of the DSCP."
  - text: "5, the same as the PCP"
    why: "The PCP is in the 802.1Q tag (`p 5`); the DSCP is a separate 6-bit field in the IP header."
```

## Part 4 — Keep the PC out of the voice VLAN

### The idea

The voice VLAN is now trusted twice over:

- `r1` lets it reach the PBX;
- switches may put its priority marks first in line.

That trust rests on one assumption: only phones are in it. But `pc1` plugs into the phone, and the
phone's bridge forwards whatever arrives on its PC port. And nothing stops a PC from making its own
VLAN 100 interface: any Linux user with admin rights can.

This phone's firmware has a setting for it: `pc_voice_vlan_access`, in `/etc/pyite/firmware.conf`.
It is on (`1`) at the start. On, the phone lets frames tagged with the voice VLAN pass between its
PC port and the switch. Off (`0`), the phone's bridge drops them at the PC port.

**Predict:** pc1 tags its own frames with VLAN 100. Where would you expect them to be stopped, if
anywhere: in the phone, at sw1, or at r1?

**What if?** Play the curious user on `pc1`. Make a VLAN 100 interface, ask DHCP for an address on
it, and try to reach the PBX. (The **pc1 tags VLAN 100 itself** test in Tests does the DHCP part
only.) The commands, line by line:

| Command | What it does |
|---|---|
| `ip link add link eth1 name eth1.100 type vlan id 100` | make a new interface, `eth1.100`, on top of eth1, that tags everything it sends with VLAN 100 |
| `ip link set eth1.100 up` | switch it on |
| `sleep 1` | wait a second for it to come up |
| `udhcpc -i eth1.100 -n -q` | ask DHCP for an address on it; `-n`: give up if there's no answer, `-q`: quit once a lease is obtained |
| `ping -c 3 -W 1 10.0.50.10` | ping the PBX three times (`-c 3`), waiting at most 1 second for each reply (`-W 1`) |

```bash on:pc1
ip link add link eth1 name eth1.100 type vlan id 100
ip link set eth1.100 up
sleep 1
udhcpc -i eth1.100 -n -q
ping -c 3 -W 1 10.0.50.10
```

```text
udhcpc: lease of 10.0.100.155 obtained from 10.0.100.1, lease time 3600
3 packets transmitted, 3 received, 0% packet loss, time 2069ms
```

r1's DHCP server gave pc1 a voice address, `10.0.100.155`, from the voice pool. All 3 pings came
back. So `pc1` is in the voice VLAN and reaches the PBX: exactly what r1's firewall was meant to
prevent. Compare: run **pc1 pings the PBX**, which pings from pc1's ordinary data address, and it
gets nothing back.

The switch saw it too. On `sw1`, `bridge fdb show br br0 dynamic` lists the MAC addresses the
bridge has learned. It now has pc1's MAC address on eth2 in `vlan 100`, as well as in `vlan 10`.

Clean up by deleting the VLAN interface:

```bash on:pc1
ip link del eth1.100
```

```show
title: The phone's PC port and the voice VLAN
text: Step through pc1's tagged frame with the setting on, then off.
simplifies: DHCP is shown as one message each way, and the ping as one arrow; the chip on alice's PC port lists the VLANs of the phone's own bridge.
start:
  ports: {"alice:eth2": {text: "VLANs 1, 100", tone: warn}}
simulate:
  - caption: "The chip on the phone's PC port lists its VLANs inside the phone's bridge. VLAN 1 is that bridge's default untagged VLAN: it carries pc1's untagged data frames straight through to sw1. With pc_voice_vlan_access=1, the PC port is also a member of VLAN 100. So pc1's frame tagged 100 crosses the phone, and sw1 accepts it into the voice VLAN."
    send:
      - path: [pc1, alice, sw1, r1]
        label: "DHCP, tagged 100"
        color: "#c92a2a"
  - caption: r1 can't tell pc1 from a phone. It hands out a voice address, and its firewall lets that address reach the PBX.
    send:
      - path: [r1, sw1, alice, pc1]
        label: "Offer 10.0.100.155"
        color: "#c92a2a"
      - {path: [pc1, alice, sw1, r1, pbx], label: ping, color: "#c92a2a", at: 1.6}
  - caption: With pc_voice_vlan_access=0, the phone takes VLAN 100 off its PC port. pc1's tagged frame is dropped at the phone; its untagged data traffic passes as before. That is Task 3's outcome. The voice VLAN holds only the phone again, and pc1 keeps its data VLAN.
    ports: {"alice:eth2": {text: "VLAN 1 only", tone: ok}}
    send:
      - path: [pc1, alice]
        label: "DHCP, tagged 100"
        color: "#c92a2a"
        drop: "PC port: no VLAN 100"
      - {path: [pc1, alice, sw1, r1], label: untagged data, color: "#e8590c", at: 1.2}
```

**Task 3.** On `alice`, turn the setting off. The firmware rereads it every 2 seconds, so the
commands wait 3 seconds before looking:

- `sed -i 's/^pc_voice_vlan_access=.*/pc_voice_vlan_access=0/' …`: edit the file in place (`-i`),
  replacing the whole `pc_voice_vlan_access=` line with `pc_voice_vlan_access=0`.
- `sleep 3`: give the firmware time to apply it.
- `bridge vlan show`: list the VLANs on the phone's own bridge ports.

```bash on:alice
sed -i 's/^pc_voice_vlan_access=.*/pc_voice_vlan_access=0/' /etc/pyite/firmware.conf
sleep 3
bridge vlan show
```

```text
port              vlan-id
eth2              1 PVID Egress Untagged
eth1              1 PVID Egress Untagged
                  100
br0               1 PVID Egress Untagged
                  100
```

Read it port by port, inside the phone:

- `eth2`, the PC port: only VLAN 1, untagged. VLAN 100 is gone.
- `eth1`, the network port to sw1: VLAN 1 untagged, and VLAN 100 tagged.
- `br0`, the phone itself: the same two.

Now run **pc1 tags VLAN 100 itself** from Tests again. `udhcpc` broadcasts its Discover three
times and ends with `no lease, failing`.

### What happened

Inside the phone, eth1 (to the switch) and br0 (the phone itself) are still in VLAN 100. So the
phone's own voice flows as before.

The PC port, eth2, is only in the bridge's untagged VLAN 1. VLAN 1 is the Linux bridge's default
untagged VLAN; here it carries the data VLAN's untagged frames straight through between pc1 and
sw1. A frame from pc1 tagged 100 now arrives at a port that isn't a member of VLAN 100. The bridge
has VLAN filtering on (`vlan_filtering`), so it drops the frame. pc1's DHCP Discovers never leave
the phone, and no answer ever comes back.

Real phones offer the same kind of control over their PC port. For example, Cisco's switches can
tell a Cisco phone what priority to give frames from its PC port (`switchport priority extend`). By
default, the phone resets them to 0.

**Look at where the protection sits:** in the phone, the only device between pc1 and the switch
port. `sw1` can't tell pc1's tagged frames from the phone's: both arrive on eth2 with a VLAN 100
tag. That's why the phone is part of the network's security. And it's why the PC port setting
should be off wherever a PC has no reason to be in the voice VLAN.

```quiz
question: "With the setting off, could pc1 still reach the PBX some other way?"
choices:
  - text: "Not from the data VLAN through r1: the firewall drops anything not from 10.0.100.0/24 toward the server LAN"
    correct: true
    why: "That's the rule you saw counting the phone's REGISTERs in Part 1. pc1 can still reach the phone's own address (r1 routes data to voice), but not the PBX."
  - text: "Yes, by tagging VLAN 100 with a different priority"
    why: "The phone's PC port drops every VLAN 100 frame, whatever its PCP."
  - text: "Yes, by sending LLDP-MED itself"
    why: "LLDP-MED only tells an endpoint which VLAN to use; it doesn't open a port. The phone's bridge still drops pc1's VLAN 100 frames."
```

```quiz
question: "Why can't sw1 stop pc1's tagged frames by itself?"
choices:
  - text: "pc1's and the phone's frames arrive on the same port with the same VLAN 100 tag"
    correct: true
    why: "From sw1, eth2 is one port in VLAN 100 tagged. Only the phone, which sees its PC port separately, knows which frames came from the PC."
  - text: "sw1 doesn't run LLDP on eth2"
    why: "It does: that's how the policy reached the phone. LLDP doesn't filter traffic anyway."
  - text: "sw1 has no VLAN 100 on eth2"
    why: "It does since Task 1; otherwise the phone's voice wouldn't get through either."
```

## Security lens

- **A PC in the voice VLAN.** Anyone who can tag frames on a voice port can join the voice VLAN, as
  pc1 did. Notice it: `bridge fdb show br br0 dynamic` on `sw1` showing a PC's MAC address in
  `vlan 100`, or a lease for an unknown host in `/var/lib/misc/dnsmasq.leases` on `r1`. Stop it in
  the phone (Task 3) and by authenticating devices on the port (802.1X), so the switch knows a phone
  from a PC.
- **LLDP tells strangers too.** Anything that runs lldpd on the port learns the voice VLAN, and
  LLDP announces the switch's name and port to whoever listens. Send LLDP-MED policies only on
  phone ports (`ports eth2`), and leave inventory out (`-i`) where it isn't needed.
- **Trusting the marks.** A PC that marks its own traffic DSCP 46 would get voice treatment from a
  router that trusts marks. Trust the voice VLAN's marks, not the packet's claim, and remark
  everything else (the `voip-qos` series builds that trust boundary).
- **The firewall line works only if the VLAN is clean.** r1's rule says "voice VLAN = phones". Keep
  it true, or the PBX is one tagged frame away from every PC.

## Implementation notes

- `sw1` is a Linux bridge with `vlan_filtering 1`. The trunk to `r1` carries VLANs 10 and 100
  tagged; `r1` has one VLAN interface for each (eth2.10, eth2.100). lldpd runs on `sw1` as a
  network connectivity device (`lldpd -i -M 4 -I eth1,eth2`).
- The phone is pjsua plus the script `/usr/local/sbin/phone-firmware`, which runs lldpd as a class
  III endpoint (`lldpd -i -M 3 -I eth1`). For the PCP it sets the packet's Linux priority to 5 in
  an nftables rule and maps priority 5 to the policy's PCP with the VLAN interface's
  `egress-qos-map` (`ip -d link show br0.100`); the DSCP comes from the same rule
  (`nft list table inet phone`). It marks UDP from ports 4000–4099, the phone's RTP and RTCP (RTP
  Control Protocol) ports.
- `r1` runs dnsmasq for DHCP (`/var/log/dnsmasq.log`, leases in `/var/lib/misc/dnsmasq.leases`)
  and the firewall in nftables table `inet office`.
- The phone's firmware reads the policy every 2 seconds; it doesn't leave the voice VLAN if the
  policy is removed later.
- Timings in this workbook were measured in this lab. Yours will be close, not identical.

## Summary

- A voice VLAN is one switch port with two VLANs: the PC's data VLAN untagged and the phone's voice VLAN tagged.
- Adding the VLAN on the switch changed nothing for the phone until something told the phone to tag its frames.
- LLDP-MED did that. The switch announced a network policy with the VLAN, the tag and the two priority marks, and the phone moved itself and registered.
- The VLAN tag decides the DHCP pool, because the router sees the request arrive on that VLAN's interface.
- The PCP lives in the 802.1Q tag and ends at the first router. The DSCP is in the IP header and reaches the PBX.
- A PC behind the phone could tag its own frames and join the voice VLAN. You closed that at the phone's PC port, because the switch cannot tell the two devices apart.
- Separate voice and data VLANs give trusted priority and a firewall line, but only while phones alone are in the voice VLAN.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| 802.1Q tag | The 4-byte label in a frame that holds its VLAN number and priority | VLANs and the 802.1Q tag |
| PCP | Priority Code Point: the tag's priority, from 0 to 7 | VLANs and the 802.1Q tag |
| Access port and trunk | A port with one untagged VLAN, and a port with several tagged ones | Access ports, trunks and a voice VLAN |
| PVID | Port VLAN ID: the VLAN that untagged frames join | Access ports, trunks and a voice VLAN |
| Voice VLAN | The tagged VLAN for the phone on a port whose untagged VLAN serves the PC | Access ports, trunks and a voice VLAN |
| LLDP | Link Layer Discovery Protocol: a one-way announcement to the neighbor on a cable | LLDP and LLDP-MED |
| TLV | A type-length-value record, one piece of an LLDP announcement | LLDP and LLDP-MED |
| LLDP-MED | LLDP with extra records for phones and other media endpoints | LLDP and LLDP-MED |
| Network policy | The LLDP-MED record that says which VLAN and marks to use for voice | LLDP and LLDP-MED; Part 2 |
| DSCP | The six-bit priority mark in the IP header; 46 (EF) for voice | Two marks: PCP and DSCP |
| PC port | The socket on the back of the phone for a computer | Scenario; Part 4 |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check voip-voice-vlan
```

## Further consideration

1. A hundred phones reboot at once after a power cut. What does each one need, in what order,
   before it can take a call, and which of those steps would you watch first if half of them
   stayed unregistered?
2. Some networks put phones and PCs in one VLAN and rely only on DSCP marks. What do they lose, and
   when might that still be the right choice (a home office, a softphone on a laptop)?
3. LLDP-MED can also carry a location for emergency calls and the phone's power needs. Why is a
   switch port a good source for a phone's location, and what goes wrong when someone moves a
   phone to another desk?

## Reference

- [IEEE 802.1Q](https://standards.ieee.org/ieee/802.1Q/10323/): VLANs, the 802.1Q tag (TPID, PCP, DEI, VID) (Concepts, Parts 1 and 3)
- [Juniper, 802.1Q VLAN IDs and Ethernet Interface Types](https://networkingdocs.hpe.com/documentation/us/en/software/junos/multicast-l2/topics/concept/ethernet-802-1q-vlan-id-by-interface-type.html): VLAN ID 0 is reserved for tagging the priority of frames (Concepts)
- [IETF 68 ECRIT slides, TIA TR-41.4 status](https://www.ietf.org/proceedings/68/slides/ecrit-1/sld3.htm): ANSI/TIA-1057, LLDP-MED, VoIP extensions to IEEE 802.1AB LLDP, published April 2006 (Introduction)
- [Cisco, Configuring LLDP, LLDP-MED, and Wired Location Service](https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst9300/software/release/17-16/configuration_guide/int_hw/b_1716_int_and_hw_9300_cg/configuring_lldp__lldp_med__and_wired_location_service.html) (Catalyst 9300, IOS XE 17.16): LLDP is IEEE 802.1AB and vendor-neutral, supported for interoperability with non-Cisco devices; LLDP-MED TLV types: capabilities, network policy, power management, inventory management, location (civic, ELIN, geographic, custom) (Concepts, Introduction)
- [IEEE 802.1AB](https://standards.ieee.org/ieee/802.1AB/6047/): LLDP, its TLVs and the organizationally specific TLV (Concepts, Part 2)
- [ANSI/TIA-1057 (standard listing)](https://standards.globalspec.com/std/539727/tia-1057): LLDP-MED, device classes and the Network Policy TLV (Part 2)
- [lldpd: lldpcli and lldpd manual pages](https://lldpd.github.io/usage.html): `-M` classes, `med policy application ... tagged vlan ... priority ... dscp`, fast start (Part 2, Implementation notes)
- [bridge(8) manual page](https://man7.org/linux/man-pages/man8/bridge.8.html): `bridge vlan add`/`show`, `vid`, `pvid`, `untagged`, the PVID and Egress Untagged flags (Part 1, Task 3)
- [ip-link(8) manual page](https://man7.org/linux/man-pages/man8/ip-link.8.html): VLAN interfaces (`type vlan id`), `egress-qos-map`, a bridge's `vlan_filtering` and `default_pvid` (VLAN 1) (Part 4, Implementation notes)
- [tcpdump(1) manual page](https://www.tcpdump.org/manpages/tcpdump.1.html): `-e`, `-nn`, `-v`, `-c`, `-i` (Part 3)
- [BusyBox udhcpc](https://busybox.net/downloads/BusyBox.html): `-i`, `-n`, `-q`, `-t` (Part 4)
- [RFC 2474](https://www.rfc-editor.org/rfc/rfc2474.html): the DS field, DSCP in the top 6 bits of the old TOS byte (Part 3)
- [RFC 3246](https://www.rfc-editor.org/rfc/rfc3246.html): Expedited Forwarding, DSCP 46 (Part 3)
- [RFC 4594 §4.1](https://www.rfc-editor.org/rfc/rfc4594.html#section-4.1): the Telephony service class, marked EF (Concepts, Part 3)
- [RFC 3261 §17.1.2.2](https://www.rfc-editor.org/rfc/rfc3261.html#section-17.1.2.2): a non-INVITE request is resent until Timer F, 32 seconds (Part 1)
- [RFC 3550](https://www.rfc-editor.org/rfc/rfc3550.html): RTP, the 12-byte header (Part 3)
- [Cisco Catalyst 9300 VLAN Configuration Guide, 17.18: Configuring Voice VLANs](https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst9300/software/release/17-18/configuration_guide/vlan/b_1718_vlan_9300_cg/configuring_voice_vlans.html): `switchport voice vlan`, the phone's default priority 5, `switchport priority extend` (Parts 1 and 4)
- [Cisco Catalyst 9300 Interface and Hardware Guide, 17.14: Configuring LLDP, LLDP-MED, and Wired Location Service](https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst9300/software/release/17-14/configuration_guide/int_hw/b_1714_int_and_hw_9300_cg/configuring_lldp__lldp_med__and_wired_location_service.html): network-policy profiles, `lldp med-tlv-select network-policy`, LLDP-MED TLVs sent only after an LLDP-MED endpoint is heard (Concepts, Part 2)
- [Juniper: Configuring VoIP on an EX Series Switch Without Including 802.1X Authentication (ELS)](https://networkingdocs.hpe.com/documentation/en_US/junos13.2/topics/example/802-1x-pnac-voip-no-802-1x-ex-series-configuring-els.html): `switch-options voip`, `protocols lldp-med` (Parts 1 and 2)
