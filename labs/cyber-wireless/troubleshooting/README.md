# Wireless troubleshooting

## Before you start

- `wifi-primer`: the Basic Service Set (BSS), the Service Set Identifier (SSID) and the Basic Service Set Identifier (BSSID), scans, authentication and association, and what this lab's simulated radios are.
- `wifi-personal-wpa2` and `wifi-personal-wpa3`: Wi-Fi Protected Access 2 (WPA2) with a pre-shared key (PSK), Wi-Fi Protected Access 3 (WPA3) with Simultaneous Authentication of Equals (SAE), and Protected Management Frames (PMF).
- `wifi-enterprise-peap`: 802.1X over the air, Protected EAP (PEAP) and the Remote Authentication Dial-In User Service (RADIUS) server behind the access point.
- `wifi-enterprise-evil-twin`: why a laptop must check the server's certificate and name.
- `switching-vlans-trunks` is useful too: 802.1Q tags, trunk ports and access ports on a Linux bridge.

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
| `laptop3` | an old laptop that speaks WPA2 only | nothing yet |
| `sw1` | the office switch, a Linux bridge with VLANs: trunks to `ap1` (eth1) and `r1` (eth2), access ports on VLAN 30 for `radius` (eth3) and `srv1` (eth4) | none |
| `r1` | the router: one subinterface per VLAN, and the DHCP server for the Wi-Fi VLANs | 192.168.10.1, .20.1, .30.1, .40.1 |
| `radius` | FreeRADIUS, run by the identity team | 192.168.30.10 |
| `srv1` | the office server, a web site on tcp/80 | 192.168.30.20 |

The design you must keep is the office's wireless plan, `/root/wifi-plan/README.txt` on `ap1`, with its risk register `risks.txt` next to it. In short:

- `pyite-devices` stays WPA3-only: SAE, with PMF required, and no transition mode.
- A device that can't do WPA3 goes on its own SSID in VLAN 40, which `r1` already limits to `srv1`'s web site, and gets a written entry in the risk register.
- Every staff laptop keeps checking the RADIUS server's certificate and name.
- `radius` belongs to the identity team: you may read its files and logs, and restart it, but not change its configuration. Its change records are in `/root/changes.txt` there.

You may change anything on `ap1`, `sw1`, `r1` and the laptops' Wi-Fi settings.

### What's real here, and what isn't

- **The Wi-Fi software is real.** hostapd, wpa_supplicant, FreeRADIUS, the Linux bridges, the VLANs and dnsmasq are the same programs a real office runs, and the frames between the radios are real 802.11 frames from the Linux wireless stack.
- **The radios are simulated.** The kernel's `mac80211_hwsim` module makes them, and every radio of the lab hears every other at the same fixed signal, about −30 dBm. Distance, walls and interference don't exist here, so a ticket here is never "bad signal" (`wifi-primer`).
- **`netmgr` stands in for a laptop's network manager.** On each laptop it watches wpa_supplicant, and once the laptop has joined a network it asks for an address by DHCP every few seconds until it gets one. It logs what it does to `/var/log/netmgr.log`.
- **The tickets, the people and the change records are a story.**

## Concepts for this lab

This lab teaches no new protocol. It adds a way to work when a Wi-Fi client "doesn't work", which is what nearly every wireless ticket says.

### Three questions, in order

A client gets onto a Wi-Fi network in three stages, and each stage needs the one before it. So ask about them in order, and stop at the first one that fails.

1. **Does the client see the network, and can it speak that network's security?** The AP announces each SSID in its beacons, with a Robust Security Network (RSN) element that lists the key management it accepts: PSK, SAE or 802.1X. A client joins only a network whose security matches what its own profile, its driver and its supplicant can do. If nothing matches, it never even tries: it keeps scanning.
2. **Can it authenticate?** With a PSK or SAE, the AP and the client prove to each other that they know the same password, and then run the 4-way handshake. With 802.1X, the AP lets nothing through but Extensible Authentication Protocol (EAP) messages until a RADIUS server says yes (`wifi-enterprise-peap`).
3. **Does it get an address?** Once joined, the client is on a local area network (LAN) like any other. Its DHCP request travels from its radio to the AP, over the AP's bridge onto a VLAN, across the switch, to the router. A client can be fully joined and still have no address.

The client's own state tells you where to start. wpa_supplicant's `wpa_state` says `SCANNING` while it finds nothing it can join, `ASSOCIATED` or `AUTHENTICATING` while the login runs, and `COMPLETED` when the keys are in place. Only from `COMPLETED` on is it a question of addresses.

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
  - caption: "1. Does it see the network? The client's scan lists each SSID it hears and the security that SSID offers. Compare that with what the client's own profile can speak. wpa_state stuck at SCANNING means no match."
    send: [{from: ap, to: client, label: "beacon", color: "#1c7ed6"}]
  - caption: "2. Can it authenticate? Read the client's supplicant log, then the AP's log. With 802.1X, follow the login one more hop, to the RADIUS server and its log."
    send: [{from: client, to: ap, label: "auth", color: "#e8590c"}, {from: ap, to: net, label: "RADIUS", color: "#e8590c", at: 0.3}, {from: net, to: srv, label: "RADIUS", color: "#e8590c", at: 0.6}]
  - caption: "3. Does it get an address? wpa_state is COMPLETED, so the radio side is done. Follow one DHCP request hop by hop with a capture at each, until the hop where it stops."
    send: [{from: client, to: ap, label: "DHCP", color: "#2b8a3e"}, {from: ap, to: net, label: "DHCP", color: "#2b8a3e", at: 0.3}, {from: net, to: srv, label: "DHCP", color: "#2b8a3e", at: 0.6}]
```

### Reading a scan

`wpa_cli -i wlan0 scan` asks the client's supplicant for a fresh scan, and `wpa_cli -i wlan0 scan_results` prints what it heard, one network per line: the BSSID, the frequency in MHz, the signal in dBm, the flags and the SSID. The flags are the security the network offers, read from its RSN element. In this lab, before any change, a scan shows lines like these (the BSSIDs differ in each copy of the lab):

```text
bssid / frequency / signal level / flags / ssid
02:f8:25:79:01:00	2437	-30	[WPA2-EAP-CCMP][ESS]	pyite-staff
02:f8:25:79:01:01	2437	-30	[WPA2-SAE-CCMP][ESS]	pyite-devices
```

Read each flag block left to right: `WPA2` is the RSN version (WPA3 networks use it too), then the key management (`EAP` for 802.1X, `PSK`, `SAE`, or `PSK+SAE` for a network that offers both), then the cipher, `CCMP`. `[ESS]` means an AP's network rather than a peer-to-peer one. Two SSIDs from one radio show as two BSSIDs, one per network. Then compare with the client's own profile, its `network={ ... }` block in `/etc/wpa_supplicant/wpa.conf`: `key_mgmt=` lists the key management it will use, and `ieee80211w=` whether it uses PMF (0 off, 1 optional, 2 required).

### Logs on both sides of each hop

Every hop of a Wi-Fi login keeps its own log, and a fault shows as the first place where one side says something the next side never answers.

| Question | Tool | Where | What it prints |
|---|---|---|---|
| what does the client hear? | `wpa_cli -i wlan0 scan`, then `scan_results` | laptops | one line per network: BSSID, frequency, signal, flags, SSID |
| where is the client now? | `wpa_cli -i wlan0 status` | laptops | `ssid`, `key_mgmt`, `pmf`, `wpa_state`, and for 802.1X `EAP state` and `selectedMethod` |
| what did the supplicant do? | `tail /var/log/wpa_supplicant.log` | laptops | one time-stamped line per step: `Trying to associate`, `CTRL-EVENT-EAP-STARTED`, `CTRL-EVENT-CONNECTED` |
| did it get an address? | `ip -4 addr show dev wlan0`, `tail /var/log/netmgr.log` | laptops | the address, if any; netmgr's DHCP attempts |
| what did the AP do? | `tail -n 40 /var/log/hostapd.log` | `ap1` | per SSID interface: stations associating, handshakes, and RADIUS messages sent and resent |
| which SSIDs and stations? | `hostapd_cli -p /var/run/hostapd -i wlan0_1 get_config`, `... list_sta` | `ap1` | one interface per SSID (`wlan0`, `wlan0_1`, ...): its SSID and key management; the Media Access Control (MAC) addresses joined to it |
| which bridge carries each SSID? | `bridge link` | `ap1` | each port and the bridge it is in (`master br20`) |
| what did the server decide? | `tail /var/log/radius/radius.log` | `radius` | one line per login accepted or rejected, and every request it dropped, with the reason |
| more detail from the server | `pkill -x radiusd; radiusd -X` (Ctrl-C, then `radiusd -l /var/log/radius/radius.log`) | `radius` | FreeRADIUS in debug mode, in the foreground: every packet and every module's decision |
| which VLANs on which port? | `bridge vlan show` | `sw1` | each port and its VLANs; `PVID Egress Untagged` marks an access port's own VLAN |
| which MACs did the switch learn? | `bridge fdb show br br0` | `sw1` | each MAC address with its port and VLAN |
| did a packet arrive? | `tcpdump -eni eth1 port 67 or port 68` | any node | one line per DHCP packet; `-e` adds the MAC addresses and the 802.1Q tag (`vlan 20`) |
| did DHCP see it? | `tail /var/log/dnsmasq.log` | `r1` | each DHCP message dnsmasq received and sent, with the interface it came in on |

**Tests** in the lab has a button for most of these.

## Part 1 — Ticket 1: the old laptop and the WPA3 upgrade

### Where to look

The ticket's last sentence matters: the laptop "doesn't even get as far as asking for the password". So start at question 1.

1. Read `laptop3`'s state with **laptop3: Wi-Fi status and its log** in **Tests**. Which `wpa_state` is it in, and has its supplicant log ever said `Trying to associate`?
2. Run **laptop3: what it sees on the air**. Does it hear the network it is set up for? What security does that network offer?
3. Compare that with `laptop3`'s profile in `/etc/wpa_supplicant/wpa.conf`, and with the plan in `/root/wifi-plan/README.txt` on `ap1`. What can this laptop speak, what does the network ask for, and what does the plan allow for a device like it?

```show
title: "What the network offers, what the client speaks"
text: "Simulated. A client joins only a network whose RSN element offers a key management it can use."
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
  - caption: "For each of those, it checks the offered key management against its profile's key_mgmt, and the AP's PMF setting against its own. Only a match is worth an authentication attempt; with no match, wpa_state stays at SCANNING and no log line says why."
```

**Predict.** Before you change anything: if the plan allowed it, which one setting on `ap1` would let `laptop3` back onto `pyite-devices`, and what would that cost every other device on that network? (`wifi-reading-security` and `wifi-personal-wpa3` cover the cost.)

**Task 1.** Get `laptop3` onto the office Wi-Fi with an address in VLAN 40, so that it reaches `srv1`'s web site, without changing `pyite-devices`. Record the risk you accepted in `/root/wifi-plan/risks.txt`, numbered like the entry already there.

hostapd reads its configuration file only when it starts, and one hostapd runs every SSID on `ap1`, so after editing `/etc/hostapd/ap1.conf` restart it: `pkill -x hostapd`, then `hostapd /etc/hostapd/ap1.conf >> /var/log/hostapd.log 2>&1 &`. Every client of every SSID drops for a moment and joins again. On a laptop, `wpa_cli -i wlan0 reconfigure` makes wpa_supplicant read its file again.

When it's done, `wpa_cli -i wlan0 status` on `laptop3` shows `wpa_state=COMPLETED` and `key_mgmt=WPA2-PSK`, netmgr logs an address in 192.168.40.0/24, and `curl -s http://192.168.30.20/` answers.

## Part 2 — Ticket 2: nobody can log in to the staff Wi-Fi

### Where to look

alice's laptop sees `pyite-staff` and associates, so question 1 is answered. This is question 2, and with 802.1X a login crosses three hops: the laptop to `ap1` over the air (EAP over LAN, EAPOL), then `ap1` to `radius` over the wired network (RADIUS over the User Datagram Protocol (UDP), port 1812), and back. `ap1` is only the relay: it can't decide anything itself (`wifi-enterprise-peap`).

1. Read **laptop1: Wi-Fi status and its log**. What is `wpa_state`, and what is `EAP state`? Did the supplicant ever log a reply from the server, for example its certificate?
2. Read **ap1: hostapd's log**. For `wlan0`, what does hostapd say it did with alice's login, and what came back? Look at the times between the lines.
3. Read **radius: its log**. Did the requests arrive? If they did, what did the server do with them, and why?
4. Read the change records, `/root/changes.txt` on `radius`. What was done on Sunday, and what on the other end of each hop depends on it?

The RADIUS client and server share a secret. It never travels on the wire, but both ends use it to compute the authenticators that protect each packet (Request for Comments (RFC) 2865 §3). Every request that carries EAP must also carry a Message-Authenticator, a check value computed over the packet with the secret (RFC 3579 §3.3), and a server must silently discard a request whose Message-Authenticator doesn't match (RFC 3579 §3.2). "Silently" means no reject goes back.

```show
title: "An 802.1X login, hop by hop"
text: "Simulated. The three hops of an enterprise Wi-Fi login, and the log that shows each one."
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
  - caption: "The AP wraps the EAP message in a RADIUS Access-Request, protected with the shared secret, and sends it. hostapd's log shows each request it sends, and each time it sends one again because no answer came."
    send: [{from: ap, to: rad, label: "Access-Request", color: "#1c7ed6"}]
  - caption: "The server checks the packet before anything else, then answers with an Access-Challenge, Accept or Reject. Its log says what it decided, including requests it dropped and why."
    send: [{from: rad, to: ap, label: "answer?", color: "#e8590c"}]
  - caption: "The AP passes the answer back as EAP. The first hop where a message goes out and nothing comes back is the hop to read the configuration of, at both ends."
    send: [{from: ap, to: sta, label: "EAP", color: "#e8590c"}]
```

**Predict.** hostapd resends an unanswered request with a growing wait. From its log, how long does it wait before the first, second and third resend? (In this lab, when it was built: 3, 6 and 12 seconds, then 24.)

**Task 2.** Get alice logged in to `pyite-staff` with PEAP, with her staff address in VLAN 10, so that she reaches `srv1`, without changing `radius`'s configuration and without turning off her laptop's certificate check.

Restart hostapd after any change to `ap1.conf`, as in Part 1. alice's supplicant keeps retrying on its own; `wpa_cli -i wlan0 reassociate` on `laptop1` makes it try again at once.

When it's done, `wpa_cli -i wlan0 status` on `laptop1` shows `EAP state=SUCCESS`, `selectedMethod=25 (EAP-PEAP)` and `wpa_state=COMPLETED`, `radius`'s log has `Login OK: [alice] (from client ap1 ...)` lines (one from inside the PEAP tunnel, one for the outer login), and alice has a 192.168.10.x address.

## Part 3 — Ticket 3: joined, but no address

### Where to look

`laptop2`'s `wpa_state` is `COMPLETED`: it sees the network and its SAE login works, so questions 1 and 2 are answered. This is question 3. A DHCP Discover is a broadcast from 0.0.0.0 (RFC 2131 §4.4.1), so every hop up to the DHCP server must carry it at layer 2: there is no routing to help. Write the path down first, then capture at each hop until the request stops appearing.

1. On `laptop2`, read `/var/log/netmgr.log`: netmgr asks every few seconds, so a capture anywhere on the path catches a request within a few seconds.
2. On `ap1`: which interface runs `pyite-devices`, and which bridge is it in (`bridge link`)? Which VLAN subinterface is in that bridge with it? Capture on that VLAN's way out: `tcpdump -eni eth1 port 67 or port 68`. With `-e`, each line shows the 802.1Q tag.
3. On `sw1`: does the request arrive on `eth1` with that tag? Does it leave on `eth2`? `bridge vlan show` says which VLANs each port carries, and `bridge fdb show br br0` which MAC addresses sw1 has learned on which port and VLAN.
4. On `r1`: does it arrive on `eth1`, on which subinterface, and what does `/var/log/dnsmasq.log` say?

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
  - caption: "The AP bridges the SSID's interface to one VLAN subinterface, which tags the frame on the way out. Capture on the AP's uplink with -e: is the tag the VLAN the plan gives this SSID?"
    send: [{from: ap, to: sw, label: "tagged", color: "#2b8a3e"}]
  - caption: "The switch forwards a tagged frame only between ports that carry that VLAN. Capture on its incoming port and on its uplink, and read bridge vlan show for both."
    send: [{from: sw, to: r, label: "tagged", color: "#2b8a3e"}]
  - caption: "The router hands the frame to the subinterface for that tag, where the DHCP server listens, and the Offer goes back the same way. The first capture point where the Discover is missing is just past the hop that dropped it."
    send: [{from: r, to: sw, label: "Offer", color: "#e8590c"}, {from: sw, to: ap, label: "Offer", color: "#e8590c", at: 0.3}, {from: ap, to: sta, label: "Offer", color: "#e8590c", at: 0.6}]
```

**Predict.** If a frame tagged with a VLAN reaches a switch port that doesn't carry that VLAN, does the switch send it untagged, send it on another VLAN, or drop it? (`switching-vlans-trunks`, and `bridge(8)` on VLAN filtering.)

**Task 3.** Get `laptop2` an address in 192.168.20.0/24, so that it reaches `srv1`, keeping it on `pyite-devices` with SAE and keeping every VLAN tagged on `sw1`'s trunks.

netmgr asks again every few seconds, so once the path is whole, `laptop2` has its address within about ten seconds without you touching it.

## Implementation notes

- **One hostapd, several SSIDs.** hostapd runs every SSID of a radio in one process. The first SSID uses the radio's own interface (`wlan0`); each `bss=` line in the file starts the next one, on a new interface with the next BSSID (hostapd.conf, "Multiple BSSID support"). That's why hostapd's log names `wlan0` and `wlan0_1`, and why restarting it drops every SSID at once. Settings before the first `bss=` line are the defaults for later ones, so set every security item in each block.
- **Lab-local secrets.** Every password, passphrase and RADIUS secret in this lab is a test value for this lab only.
- **What `wpa_cli status` prints.** For 802.1X, `key_mgmt=WPA2/IEEE 802.1X/EAP`; for SAE, `key_mgmt=SAE` and `pmf=2` (PMF in use, required); `selectedMethod=25` is PEAP's EAP method number (IANA "EAP Method Types").
- **FreeRADIUS in debug mode** (`radiusd -X`) runs in the foreground and prints every packet. Stop it with Ctrl-C and start the normal one again (`radiusd -l /var/log/radius/radius.log`), or logins stop working when you close the terminal.
- **This lab's own measurements** (the scan lines, the resend times) come from one run each in the lab virtual machine (VM); yours will differ a little.

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check wifi-troubleshooting
```

## Further consideration

1. Ticket 1 came from an upgrade done right, as far as the WPA3 network goes. What should the network team have asked before the upgrade, and what inventory would have answered it?
2. The risk you recorded for Ticket 1 has an end date. What has to happen by then, and who checks that it did?
3. Ticket 2 came from a change on a server that tested fine from that server itself. Which test, run from where, would have caught it on Sunday night?
4. In Ticket 3, the Wi-Fi was fine and the fault was on the wired side. In your own network, who would have taken the ticket first, and how long would it have stayed with the wrong team?

## Reference

- [hostapd.conf](https://w1.fi/cgit/hostap/plain/hostapd/hostapd.conf) (also at `/etc/hostapd/hostapd.conf` in the lab's image): `bridge`, `wpa_key_mgmt`, `ieee80211w` (0 disabled, 1 optional, 2 required; "WPA3-Personal-only mode: ieee80211w=2 and wpa_key_mgmt=SAE"), `auth_server_shared_secret`, and multiple BSSIDs with `bss=` (Concepts, Parts 1–2, Implementation notes)
- [wpa_supplicant.conf](https://w1.fi/cgit/hostap/plain/wpa_supplicant/wpa_supplicant.conf): `key_mgmt`, `ieee80211w`, `sae_password`, `ca_cert`, `domain_suffix_match` (Concepts, Parts 1–2)
- [Wi-Fi Alliance: Security](https://www.wi-fi.org/discover-wi-fi/security): WPA3-Personal with SAE, and PMF as part of WPA3 (Scenario, Part 1)
- [Dragonblood](https://wpa3.mathyvanhoef.com/): the downgrade against WPA3 transition mode, why the plan keeps `pyite-devices` WPA3-only (Part 1)
- [NIST SP 800-153](https://csrc.nist.gov/pubs/sp/800/153/final): Guidelines for Securing Wireless Local Area Networks, configuration and change management of WLANs (Further consideration)
- [RFC 2865](https://www.rfc-editor.org/rfc/rfc2865): RADIUS, the shared secret and the authenticators (§3), retransmission (Part 2)
- [RFC 3579](https://www.rfc-editor.org/rfc/rfc3579): RADIUS support for EAP, the Message-Authenticator and its silent discard (§3.2, §3.3) (Part 2)
- [RFC 3580](https://www.rfc-editor.org/rfc/rfc3580): IEEE 802.1X RADIUS usage guidelines (Part 2)
- [IANA EAP Method Types](https://www.iana.org/assignments/eap-numbers/eap-numbers.xhtml): 25 is PEAP (Part 2, Implementation notes)
- [FreeRADIUS EAP configuration](https://wiki.freeradius.org/config/EAP): the eap module, PEAP and `radiusd -X` (Part 2)
- [RFC 2131](https://www.rfc-editor.org/rfc/rfc2131): DHCP, the client's broadcast Discover (§4.4.1) (Part 3)
- [bridge(8)](https://man7.org/linux/man-pages/man8/bridge.8.html): `bridge vlan` with `pvid` and `untagged`, `bridge fdb`, `bridge link` (Concepts, Part 3)
- [dnsmasq(8)](https://thekelleys.org.uk/dnsmasq/docs/dnsmasq-man.html): `dhcp-range`, `dhcp-host`, `log-dhcp` (Part 3)
- [mac80211_hwsim](https://docs.kernel.org/networking/mac80211_hwsim.html): the simulated radios (Scenario)
