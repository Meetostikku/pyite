# Wireless troubleshooting

## Introduction

**What this lab is about.** This lab teaches no new protocol. It adds a way to work when a Wi-Fi client "doesn't work", which is what nearly every wireless ticket says.

**Why Wi-Fi needs a method of its own.** Getting onto a Wi-Fi network is not one step but several,
and different programs, often on different machines, carry them out: the client's Wi-Fi software, the
access point, a login server and the server that hands out addresses. Each one records only its own
part, so a single symptom can come from any of them. Concepts turns that into three questions, asked in
the order the protocols themselves run ([Request for Comments (RFC) 8110 §3](https://www.rfc-editor.org/rfc/rfc8110.html#section-3)
summarizes that order).

**Where this lab fits.** This is the troubleshooting lab of the Wireless security module. It uses
what the primer `wifi-primer`, the Personal series (`wifi-personal-wpa2`, `wifi-personal-wpa3`) and
the Enterprise series (`wifi-enterprise-peap`, `wifi-enterprise-evil-twin`) built, and asks you to
keep an office's design while you work. It has no origin story of its own; the lessons it builds on
tell those.

## Before you start

- `wifi-primer`: the Basic Service Set (BSS), the Service Set Identifier (SSID) and the Basic Service Set Identifier (BSSID), scans, authentication and association, and what this lab's simulated radios are.
- `wifi-personal-wpa2` and `wifi-personal-wpa3`: Wi-Fi Protected Access 2 (WPA2) with a pre-shared key (PSK), Wi-Fi Protected Access 3 (WPA3) with Simultaneous Authentication of Equals (SAE), and Protected Management Frames (PMF).
- `wifi-enterprise-peap`: 802.1X over the air, Protected EAP (PEAP) and the Remote Authentication Dial-In User Service (RADIUS) server behind the access point.
- `wifi-enterprise-evil-twin`: why a laptop must check the server's certificate and name.
- `switching-vlans-trunks` is useful too: 802.1Q tags, trunk ports and access ports on a Linux bridge.
- Reading a log file and running a packet capture on a Linux command line.

## Scenario

A small office runs its Wi-Fi from one access point (AP), `ap1`, with two networks on the same radio: `pyite-staff` for staff laptops, with a login per person, and `pyite-devices` for office devices, with one shared password. Last week the network team upgraded `pyite-devices` to WPA3. On Sunday night the identity team did its quarterly maintenance on the RADIUS server. This morning three tickets came in.

1. **Ticket 1, from accounts:** "My old laptop (`laptop3`) can't join the office Wi-Fi since the WPA3 upgrade. It worked for years. It doesn't even get as far as asking for the password."
2. **Ticket 2, from alice:** "Nobody can log in to the staff Wi-Fi this morning. My laptop (`laptop1`) says it's authenticating, and then nothing."
3. **Ticket 3, from the office manager:** "The new device (`laptop2`) shows it's joined to `pyite-devices`, but it has no address and can't reach anything."

| Node | What it is | Addresses |
|---|---|---|
| `ap1` | the access point: hostapd runs both SSIDs on one radio, each bridged to its own Virtual LAN (VLAN) | its own address 192.168.30.30 on VLAN 30 |
| `laptop1` | alice's staff laptop, on `pyite-staff` (802.1X, PEAP) | VLAN 10, 192.168.10.0/24, by the Dynamic Host Configuration Protocol (DHCP) |
| `laptop2` | an office device, on `pyite-devices` (WPA3, SAE) | VLAN 20, 192.168.20.0/24, by DHCP |
| `laptop3` | an old laptop from accounts | nothing yet |
| `sw1` | the office switch, a Linux bridge with VLANs: trunks to `ap1` (eth1) and `r1` (eth2), access ports on VLAN 30 for `radius` (eth3) and `srv1` (eth4) | none |
| `r1` | the router: one subinterface per VLAN, and the DHCP server for the Wi-Fi VLANs | 192.168.10.1, .20.1, .30.1, .40.1 |
| `radius` | FreeRADIUS, run by the identity team | 192.168.30.10 |
| `srv1` | the office server, a web site on tcp/80 | 192.168.30.20 |

The design you must keep is the office's wireless plan, `/root/wifi-plan/README.txt` on `ap1`, with its risk register `risks.txt` next to it. In short:

- `pyite-devices` stays WPA3-only: SAE, with PMF required, and no transition mode.
- Any exception to that goes on its own SSID in VLAN 40, which `r1` already limits to `srv1`'s web site, and gets a written entry in the risk register.
- Every staff laptop keeps checking the RADIUS server's certificate and name.
- `radius` belongs to the identity team: you may read its files and logs, and restart it, but not change its configuration. Its change records are in `/root/changes.txt` there.

You may change anything on `ap1`, `sw1`, `r1` and the laptops' Wi-Fi settings.

### What's real here, and what isn't

- **The Wi-Fi software is real.** hostapd, wpa_supplicant, FreeRADIUS, the Linux bridges, the VLANs and dnsmasq are the same programs a real office runs, and the frames between the radios are real 802.11 frames from the Linux wireless stack.
- **The radios are simulated.** The kernel's `mac80211_hwsim` module makes them, and every radio of the lab hears every other at the same fixed signal, about −30 dBm. Distance, walls and interference don't exist here, so a ticket here is never "bad signal" (`wifi-primer`).
- **`netmgr` stands in for a laptop's network manager.** On each laptop it watches wpa_supplicant, and once the laptop has joined a network it asks for an address by DHCP every few seconds until it gets one. It logs what it does to `/var/log/netmgr.log`.
- **The tickets, the people and the change records are a story.**

## Concepts for this lab

### Three questions, in order

A client gets onto a Wi-Fi network in three stages, and each stage needs the one before it. So ask about them in order, and stop at the first one that fails.

1. **Does the client see the network and try to join it?** The AP announces each SSID in its beacons, with a Robust Security Network (RSN) element that lists the key management it accepts: PSK, SAE or 802.1X. The client compares what it hears with its own profile and picks a network. Until it has picked one, it keeps scanning.
2. **Can it authenticate?** With a PSK or SAE, the AP and the client prove to each other that they know the same password, and then run the 4-way handshake. With 802.1X, the AP lets nothing through but Extensible Authentication Protocol (EAP) messages until a RADIUS server says yes (`wifi-enterprise-peap`).
3. **Does it get an address?** Once joined, the client is on a local area network (LAN) like any other. Its DHCP request travels from its radio to the AP, over the AP's bridge onto a VLAN, across the switch, to the router. A client can be fully joined and still have no address.

Why always this order? Because the protocols are stacked that way. The client learns the network's security policy from a beacon or a probe response, then authenticates and associates, and only then come the keys or the login ([Request for Comments (RFC) 8110 §3](https://www.rfc-editor.org/rfc/rfc8110.html#section-3)). Nothing later can start until the earlier step is done.

That makes the order a time-saver for you: one look at how far the client got rules out everything after that point *and* everything before it.

It also explains why no single log tells the whole story. Different specifications cover the radio link, the login behind it and the address, and different programs, often on different machines, carry them out. Each one records only its own part.

The client's own state tells you where to start. wpa_supplicant (the client's Wi-Fi software) reports it as `wpa_state`: it says `SCANNING` while it looks for a network, `ASSOCIATED` or `AUTHENTICATING` while the login runs, and `COMPLETED` when the keys are in place. Only from `COMPLETED` on is it a question of addresses.

```show
title: "Three questions for any Wi-Fi ticket"
text: "Simulated. Step through the three stages a client passes, and where you look at each one."
simplifies: "One client, one AP and one server in the back; the questions are the same for any client and any SSID."
stage:
  nodes:
    client: {at: [40, 130], kind: host, label: client}
    ap: {at: [260, 130], icon: "📡", label: access point}
    net: {at: [480, 130], icon: "🔀", label: "switch, router"}
    srv: {at: [680, 130], kind: server, label: "RADIUS, DHCP"}
  links:
    - client-ap
    - ap-net
    - net-srv
simulate:
  - caption: "1. Does it see the network and try to join it? The client's scan lists each SSID it hears. While wpa_state is SCANNING, the client is still looking."
    send: [{from: ap, to: client, label: "beacon", color: "#1c7ed6"}]
  - caption: "2. Can it authenticate? Read the client's supplicant log, then the AP's log. With 802.1X, follow the login one more hop, to the RADIUS server and its log."
    send: [{from: client, to: ap, label: "auth", color: "#e8590c"}, {from: ap, to: net, label: "RADIUS", color: "#e8590c", at: 0.3}, {from: net, to: srv, label: "RADIUS", color: "#e8590c", at: 0.6}]
  - caption: "3. Does it get an address? Once wpa_state is COMPLETED, the radio side is done. Follow one DHCP exchange hop by hop, with a capture at each."
    send: [{from: client, to: ap, label: "DHCP", color: "#2b8a3e"}, {from: ap, to: net, label: "DHCP", color: "#2b8a3e", at: 0.3}, {from: net, to: srv, label: "DHCP", color: "#2b8a3e", at: 0.6}]
```

### Reading a scan

`wpa_cli -i wlan0 scan` asks the client's supplicant for a fresh scan, and `wpa_cli -i wlan0 scan_results` prints what it heard, one network per line: the BSSID, the frequency in MHz, the signal in dBm, the flags and the SSID. The flags are the security the network offers, read from its RSN element. In this lab, before any change, a scan shows lines like these (the BSSIDs differ in each copy of the lab):

```text
bssid / frequency / signal level / flags / ssid
02:f8:25:79:01:00	2437	-30	[WPA2-EAP-CCMP][ESS]	pyite-staff
02:f8:25:79:01:01	2437	-30	[WPA2-SAE-CCMP][ESS]	pyite-devices
```

Read each flag block left to right: `WPA2` is the RSN version (WPA3 networks use it too), then the key management (`EAP` for 802.1X, `PSK`, `SAE`, or `PSK+SAE` for a network that offers both), then the cipher, `CCMP`. `[ESS]` means an AP's network rather than a peer-to-peer one. Two SSIDs from one radio show as two BSSIDs, one per network.

The client's side is its own profile, its `network={ ... }` block in `/etc/wpa_supplicant/wpa.conf`: `key_mgmt=` lists the key management it will use, and `ieee80211w=` whether it uses PMF (0 off, 1 optional, 2 required).

### Logs on both sides of each hop

Every hop of a Wi-Fi login keeps its own log. Read the logs in the order the messages travel, and compare what two neighbors say about the same moment.

| Question | Tool | Where | What it prints |
|---|---|---|---|
| what does the client hear? | `wpa_cli -i wlan0 scan`, then `scan_results` | laptops | one line per network: BSSID, frequency, signal, flags, SSID |
| where is the client now? | `wpa_cli -i wlan0 status` | laptops | `ssid`, `key_mgmt`, `pmf`, `wpa_state`, and for 802.1X `EAP state` and `selectedMethod` |
| what did the supplicant do? | `tail /var/log/wpa_supplicant.log` | laptops | one time-stamped line per step: `Trying to associate`, `CTRL-EVENT-EAP-STARTED`, `CTRL-EVENT-CONNECTED` |
| did it get an address? | `ip -4 addr show dev wlan0`, `tail /var/log/netmgr.log` | laptops | the address, if any; netmgr's DHCP attempts |
| what did the AP do? | `tail -n 40 /var/log/hostapd.log` | `ap1` | per SSID interface: stations associating, handshakes, and RADIUS messages |
| which SSIDs and stations? | `hostapd_cli -p /var/run/hostapd -i wlan0_1 get_config`, `... list_sta` | `ap1` | one interface per SSID (`wlan0`, `wlan0_1`, ...): its SSID and key management; the Media Access Control (MAC) addresses joined to it |
| which bridge carries each SSID? | `bridge link` | `ap1` | each port and the bridge it is in (`master br20`) |
| what did the server decide? | `tail /var/log/radius/radius.log` | `radius` | what it decided about each login, and its errors |
| more detail from the server | `pkill -x radiusd; radiusd -X` (Ctrl-C, then `radiusd -l /var/log/radius/radius.log`) | `radius` | FreeRADIUS in debug mode, in the foreground: every packet and every module's decision |
| which VLANs on which port? | `bridge vlan show` | `sw1` | each port and its VLANs; `PVID Egress Untagged` marks an access port's own VLAN |
| which MACs did the switch learn? | `bridge fdb show br br0` | `sw1` | each MAC address with its port and VLAN |
| did a packet arrive? | `tcpdump -eni eth1 port 67 or port 68` | any node | one line per DHCP packet; `-e` adds the MAC addresses and the 802.1Q tag (`vlan 20`) |
| did DHCP see it? | `tail /var/log/dnsmasq.log` | `r1` | each DHCP message dnsmasq received and sent, with the interface it came in on |

**Tests** in the lab has a button for most of these.

## Part 1 — Ticket 1: the old laptop and the WPA3 upgrade

### Where to look

The ticket says how far the laptop gets: it "doesn't even get as far as asking for the password". Which of the three questions does that point to?

1. Read `laptop3`'s state with **laptop3: Wi-Fi status and its log** in **Tests**. Which `wpa_state` is it in, and has its supplicant log ever said `Trying to associate`?
2. Run **laptop3: what it sees on the air**. Read each line of the scan, flags included.
3. Read `laptop3`'s profile in `/etc/wpa_supplicant/wpa.conf`, and the plan in `/root/wifi-plan/README.txt` on `ap1`. Do the scan, the profile and the plan tell the same story?

```show
title: "From a beacon to a join"
text: "Simulated. How a client goes from the beacons it hears to one network it tries."
simplifies: "One AP with two SSIDs and one client; a real client weighs every SSID it hears the same way."
stage:
  nodes:
    ap: {at: [80, 130], icon: "📡", label: "AP: one radio, two SSIDs"}
    rsn: {at: [340, 130], icon: "📋", label: "RSN element"}
    sta: {at: [600, 130], kind: host, label: "client profile"}
  links:
    - ap-rsn
    - rsn-sta
simulate:
  - caption: "Each SSID on the AP has its own beacon, and each beacon's RSN element lists its key management: EAP, PSK, SAE, or PSK and SAE together."
    send: [{from: ap, to: rsn, label: "beacon", color: "#1c7ed6"}]
  - caption: "The client reads every beacon it hears and keeps the networks whose SSID is in its profile."
    send: [{from: rsn, to: sta, label: "SSID + flags", color: "#1c7ed6"}]
  - caption: "From those it picks one and tries to authenticate. Its supplicant log has a line for each try, and wpa_state shows how far it got."
```

**Predict.** Before you open a log on `laptop3` or `ap1`: name three different reasons why one laptop can't join `pyite-devices` while others can, and say what each would look like in the laptop's state and log. (`wifi-reading-security` and `wifi-personal-wpa3` have the background.)

**Task 1.** Get `laptop3` onto the office Wi-Fi with an address in VLAN 40, so that it reaches `srv1`'s web site, without changing `pyite-devices`. Record the risk you accepted in `/root/wifi-plan/risks.txt`, numbered like the entry already there.

If you edit hostapd's configuration: it reads the file only when it starts, and one hostapd runs every SSID on `ap1`. So after editing `/etc/hostapd/ap1.conf` restart it: `pkill -x hostapd`, then `hostapd /etc/hostapd/ap1.conf >> /var/log/hostapd.log 2>&1 &`. Every client of every SSID drops for a moment and joins again. On a laptop, `wpa_cli -i wlan0 reconfigure` makes wpa_supplicant read its file again.

When it's done, `wpa_cli -i wlan0 status` on `laptop3` shows `wpa_state=COMPLETED`, netmgr logs an address in 192.168.40.0/24, and `curl -s http://192.168.30.20/` answers.

## Part 2 — Ticket 2: nobody can log in to the staff Wi-Fi

### Where to look

alice's laptop sees `pyite-staff` and associates, so question 1 is answered. This is question 2. With 802.1X a login crosses two links and comes back the same way:

- the laptop to `ap1`, over the air (EAP over LAN, EAPOL);
- `ap1` to `radius`, over the wired network (RADIUS over the User Datagram Protocol (UDP), port 1812).

`ap1` is only the relay: it can't decide anything itself (`wifi-enterprise-peap`).

1. Read **laptop1: Wi-Fi status and its log**. What is `wpa_state`, and what is `EAP state`? How far does the login get?
2. Read **ap1: hostapd's log**. For `wlan0`, what does hostapd say about alice's login?
3. Read **radius: its log**. What does the server say about the same moment?
4. Read the change records, `/root/changes.txt` on `radius`. Which entries could matter to this ticket?

```show
title: "An 802.1X login, hop by hop"
text: "Simulated. The hops of an enterprise Wi-Fi login, and the log that shows each one."
simplifies: "One login, one exchange shown; a real PEAP login is about ten round trips inside the same hops."
stage:
  nodes:
    sta: {at: [40, 130], kind: host, label: "laptop: wpa_supplicant"}
    ap: {at: [340, 130], icon: "📡", label: "AP: hostapd"}
    rad: {at: [640, 130], kind: server, label: "RADIUS server"}
  links:
    - {sta-ap: EAPOL}
    - {ap-rad: "UDP 1812"}
simulate:
  - caption: "The laptop associates and starts EAP. Its log says CTRL-EVENT-EAP-STARTED; wpa_cli status says AUTHENTICATING."
    send: [{from: sta, to: ap, label: "EAP", color: "#1c7ed6"}]
  - caption: "The AP wraps the EAP message in a RADIUS Access-Request and sends it. hostapd's log has the AP's view of the login."
    send: [{from: ap, to: rad, label: "Access-Request", color: "#1c7ed6"}]
  - caption: "In a normal login the server answers with an Access-Challenge, and at the end with an Accept or a Reject. Its log has the server's view."
    send: [{from: rad, to: ap, label: "Challenge", color: "#e8590c"}]
  - caption: "The AP passes the answer back as EAP, and the next round trip starts. Three programs, three logs: put them side by side."
    send: [{from: ap, to: sta, label: "EAP", color: "#e8590c"}]
```

**Predict.** Before you read the logs: write down the messages of one successful PEAP login in order, and which of the three logs you expect to mention each one. Then compare your list with what you find.

**Task 2.** Get alice logged in to `pyite-staff` with PEAP, with her staff address in VLAN 10, so that she reaches `srv1`, without changing `radius`'s configuration and without turning off her laptop's certificate check.

If you change a service's configuration, restart that service so it reads the file again. alice's supplicant keeps retrying on its own; `wpa_cli -i wlan0 reassociate` on `laptop1` makes it try again at once.

When it's done, `wpa_cli -i wlan0 status` on `laptop1` shows `EAP state=SUCCESS`, `selectedMethod=25 (EAP-PEAP)` and `wpa_state=COMPLETED`, `radius`'s log has `Login OK: [alice] (from client ap1 ...)` lines (one from inside the PEAP tunnel, one for the outer login), and alice has a 192.168.10.x address.

## Part 3 — Ticket 3: joined, but no address

### Where to look

`laptop2`'s `wpa_state` is `COMPLETED`: it sees the network and its SAE login works, so questions 1 and 2 are answered. This is question 3. A DHCP Discover is a broadcast from 0.0.0.0 (RFC 2131 §4.4.1), so it travels at layer 2 all the way to the DHCP server. Write the path down first, then follow one request along it with a capture at each hop.

1. On `laptop2`, read `/var/log/netmgr.log`: netmgr asks every few seconds, so a capture anywhere on the path catches a request within a few seconds.
2. On `ap1`: which interface runs `pyite-devices`, and which bridge is it in (`bridge link`)? Which VLAN subinterface is in that bridge with it? Capture on that VLAN's way out: `tcpdump -eni eth1 port 67 or port 68`. With `-e`, each line shows the 802.1Q tag.
3. On `sw1`: capture on `eth1` and on `eth2`. `bridge vlan show` and `bridge fdb show br br0` print the switch's own view: its ports and VLANs, and the MAC addresses it has learned.
4. On `r1`: capture on `eth1`, and read `/var/log/dnsmasq.log`.

```show
title: "One DHCP request, hop by hop"
text: "Simulated. The path of a joined client's DHCP Discover to the DHCP server, and the capture point at each hop."
simplifies: "One client and one VLAN; every SSID on the AP has the same kind of path, each with its own VLAN."
stage:
  nodes:
    sta: {at: [30, 130], kind: host, label: "client wlan0"}
    ap: {at: [200, 130], icon: "📡", label: "AP: bridge, VLAN"}
    sw: {at: [420, 130], kind: switch, label: "switch ports"}
    r: {at: [640, 130], kind: router, label: "router, DHCP"}
  links:
    - sta-ap
    - {ap-sw: "802.1Q trunk"}
    - {sw-r: "802.1Q trunk"}
simulate:
  - caption: "The client broadcasts a Discover from 0.0.0.0. Capture on the client's wlan0: does it leave?"
    send: [{from: sta, to: ap, label: "Discover", color: "#2b8a3e"}]
  - caption: "The AP bridges the SSID's interface to one VLAN subinterface, which tags the frame on the way out. Capture on the AP's uplink with -e to see the tag."
    send: [{from: ap, to: sw, label: "tagged", color: "#2b8a3e"}]
  - caption: "The switch passes the frame on toward the router. Capture on the port it comes in by and on the port it leaves by."
    send: [{from: sw, to: r, label: "tagged", color: "#2b8a3e"}]
  - caption: "The router hands the frame to the subinterface for that tag, where the DHCP server listens, and the Offer goes back the same way. On a working path you see both messages at every capture point."
    send: [{from: r, to: sw, label: "Offer", color: "#e8590c"}, {from: sw, to: ap, label: "Offer", color: "#e8590c", at: 0.3}, {from: ap, to: sta, label: "Offer", color: "#e8590c", at: 0.6}]
```

**Predict.** Before you capture: for each hop, write down what the Discover should look like there (source, destination, tagged or not, and with which VLAN). (`switching-vlans-trunks` has the background, and `bridge(8)` the commands.)

**Task 3.** Get `laptop2` an address in 192.168.20.0/24, so that it reaches `srv1`, keeping it on `pyite-devices` with SAE and keeping every VLAN tagged on the trunks.

netmgr asks again every few seconds, so once the path is whole, `laptop2` has its address within about ten seconds without you touching it.

## Implementation notes

- **One hostapd, several SSIDs.** hostapd runs every SSID of a radio in one process. The first SSID uses the radio's own interface (`wlan0`); each `bss=` line in the file starts the next one, on a new interface with the next BSSID (hostapd.conf, "Multiple BSSID support"). That's why hostapd's log names `wlan0` and `wlan0_1`, and why restarting it drops every SSID at once. Settings before the first `bss=` line are the defaults for later ones, so set every security item in each block.
- **Lab-local secrets.** Every password, passphrase and RADIUS secret in this lab is a test value for this lab only.
- **What `wpa_cli status` prints.** For 802.1X, `key_mgmt=WPA2/IEEE 802.1X/EAP`; for SAE, `key_mgmt=SAE` and `pmf=2` (PMF in use, required); `selectedMethod=25` is PEAP's EAP method number (IANA "EAP Method Types").
- **FreeRADIUS in debug mode** (`radiusd -X`) runs in the foreground and prints every packet. Stop it with Ctrl-C and start the normal one again (`radiusd -l /var/log/radius/radius.log`), or logins stop working when you close the terminal.
- **This lab's own measurements** (the scan lines) come from one run in the lab virtual machine (VM); yours will differ a little.

## Summary

- You worked three wireless tickets with the same three questions and closed each one within the office's plan.
- A client sees the network and tries to join it, then authenticates, then gets an address. Each stage needs the one before it, so ask in that order.
- The client's own state tells you which stage it reached, and so which question to start with.
- A scan shows what each network offers, as the client hears it. The client's profile shows what it is set up to use.
- No single log tells the whole story. The client, the access point, the RADIUS server and the DHCP server each record only their own part.
- Capture the same packet at each hop, and compare what you see with what you expected there.
- Close a ticket only when the user's problem is gone and the plan is still kept, with any accepted risk written down.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Supplicant state | How far the client got: scanning, authenticating or completed | Three questions, in order |
| RSN element | The part of a beacon that lists the security a network accepts | Three questions, in order |
| Scan flags | The security each network offers, as a scan prints it | Reading a scan |
| Client profile | The client's own settings for a network it may join | Reading a scan |
| Hop | One step on a message's path; each has its own log or capture point | Logs on both sides of each hop |
| Debug mode | A program run in the foreground so that it prints each step it takes | Logs on both sides of each hop |
| Risk register | The office's written list of accepted exceptions | Scenario |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check wifi-troubleshooting
```

## Further consideration

1. For each ticket, which question, asked before the change, would have prevented it, and what record would have answered it?
2. The risk you recorded for Ticket 1 has an end date. What has to happen by then, and who checks that it did?
3. For each ticket, which test, run from where, would have caught the problem before a user did?
4. All three tickets say "Wi-Fi". In your own network, who would take each one first, and what evidence would they need to hand it to another team?

## Reference

- [hostapd.conf](https://w1.fi/cgit/hostap/plain/hostapd/hostapd.conf) (also at `/etc/hostapd/hostapd.conf` in the lab's image): `bridge`, `wpa_key_mgmt`, `ieee80211w` (0 disabled, 1 optional, 2 required; "WPA3-Personal-only mode: ieee80211w=2 and wpa_key_mgmt=SAE"), and multiple BSSIDs with `bss=` (Concepts, Parts 1–2, Implementation notes)
- [wpa_supplicant.conf](https://w1.fi/cgit/hostap/plain/wpa_supplicant/wpa_supplicant.conf): `key_mgmt`, `ieee80211w`, `sae_password`, `ca_cert`, `domain_suffix_match` (Concepts, Parts 1–2)
- [Wi-Fi Alliance: Security](https://www.wi-fi.org/discover-wi-fi/security): WPA3-Personal with SAE, and PMF as part of WPA3 (Scenario, Part 1)
- [Dragonblood](https://wpa3.mathyvanhoef.com/): the downgrade against WPA3 transition mode, why the plan keeps `pyite-devices` WPA3-only (Part 1)
- [NIST SP 800-153](https://csrc.nist.gov/pubs/sp/800/153/final): Guidelines for Securing Wireless Local Area Networks, configuration and change management of WLANs (Further consideration)
- [RFC 2865](https://www.rfc-editor.org/rfc/rfc2865.html): RADIUS (Part 2)
- [RFC 3579](https://www.rfc-editor.org/rfc/rfc3579.html): RADIUS support for EAP (Part 2)
- [RFC 3580](https://www.rfc-editor.org/rfc/rfc3580.html): IEEE 802.1X RADIUS usage guidelines (Part 2)
- [IANA EAP Method Types](https://www.iana.org/assignments/eap-numbers/eap-numbers.xhtml): 25 is PEAP (Part 2, Implementation notes)
- [FreeRADIUS EAP configuration](https://github.com/FreeRADIUS/freeradius-server/blob/v3.2.x/raddb/mods-available/eap): the eap module, PEAP and `radiusd -X` (Part 2)
- [RFC 2131](https://www.rfc-editor.org/rfc/rfc2131.html): DHCP, the client's broadcast Discover (§4.4.1) (Part 3)
- [bridge(8)](https://man7.org/linux/man-pages/man8/bridge.8.html): `bridge vlan` with `pvid` and `untagged`, `bridge fdb`, `bridge link` (Concepts, Part 3)
- [dnsmasq(8)](https://thekelleys.org.uk/dnsmasq/docs/dnsmasq-man.html): `dhcp-range`, `dhcp-host`, `log-dhcp` (Part 3)
- [mac80211_hwsim](https://docs.kernel.org/networking/mac80211_hwsim/mac80211_hwsim.html): the simulated radios (Scenario)
- [RFC 8110 §3](https://www.rfc-editor.org/rfc/rfc8110.html#section-3): a short summary of the steps of 802.11 network access (Concepts)
