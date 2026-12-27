# Rekeying and dead peer detection

## Before you start

- `wan-ipsec-route-based-bgp`: the tunnel and Border Gateway Protocol (BGP) session this lab works on.

## Scenario

The head office (`hq`) and the branch now share a route-based Internet Protocol Security (IPsec) tunnel, `ipsec0`, with BGP running over it. A tunnel that comes up is half the job; this lab is about keeping it healthy for months. First you make the keys change every minute and watch traffic carry on undisturbed. Then you turn on Dead Peer Detection (DPD), cut the branch's Internet link, and watch `hq` notice and recover.

| Node | Connection | Child Security Association (SA) | Tunnel address |
|---|---|---|---|
| `hq` | `branch-vti` (initiator) | `any` | `169.254.12.1` |
| `branch` | `hq-vti` (responder) | `any` | `169.254.12.2` |

## Concepts for this lab

### Why keys are replaced

A key that encrypts more data gives an attacker more material to work with. A key that lives longer is more likely to leak, through a memory dump or a stolen backup, say. So every SA has a lifetime, in time and optionally in bytes or packets, and is replaced before it runs out. The replacement is called a **rekey**.

strongSwan's defaults, which you saw in `swanctl --list-sas`:

| SA | `rekey_time` | hard limit (`life_time`) |
|---|---|---|
| Internet Key Exchange (IKE) SA | 4 hours | 4 h + 10 % |
| child SA | 1 hour | 1 h + 10 % |

The gap between "start rekeying" and "hard expiry" is a safety margin. strongSwan also adds a random jitter, so that both peers don't start a rekey at the same moment.

### How an IKEv2 rekey works

In IKE version 2 (IKEv2), rekeying a child SA is one exchange inside the existing IKE SA: **CREATE_CHILD_SA** (Request for Comments (RFC) 7296 §1.3.3). The initiator sends:

- `N(REKEY_SA)`, naming the SA it replaces;
- new proposals and a fresh nonce;
- a new key share, if the Encapsulating Security Payload (ESP) proposal includes a Diffie-Hellman (DH) group.

The order matters:

```mermaid
sequenceDiagram
  participant hq
  participant branch
  Note over hq,branch: old child SA in use (SPIs A in, B out)
  hq->>branch: CREATE_CHILD_SA: N(REKEY_SA), SA, Ni, KEi
  branch->>hq: CREATE_CHILD_SA: SA, Nr, KEr
  Note over hq,branch: new SA installed (SPIs C, D), traffic moves over
  hq->>branch: INFORMATIONAL: Delete old SA
  branch->>hq: INFORMATIONAL: Delete old SA
```

New SAs come up **before** the old ones are deleted (make-before-break), so no packet falls into a gap. With a DH group in the proposal, every new child SA's keys come from a fresh DH exchange. So stealing one key reveals nothing about the next. That property is **Perfect Forward Secrecy (PFS)**. The first child SA, built inside IKE_AUTH, reuses the IKE SA's DH result; only rekeys run their own.

<details class="deeper"><summary>Going deeper: lifetimes in the kernel, and two peers rekeying at once</summary>

strongSwan has two limits per child SA. The **soft** limit is the rekey point: `rekey_time` minus a random value from `rand_time`. The **hard** limit (`life_time`) closes the SA if rekeying failed. The Linux kernel can enforce both itself. An SA carries soft and hard limits in time, bytes and packets. When one is reached, the kernel reports a soft or hard expiry to the key manager (`net/xfrm/xfrm_state.c`). This lab's log shows the kernel side starting the rekey (`[KNL] creating rekey job`). Volume limits (`rekey_bytes`, `life_bytes`, `rekey_packets`, `life_packets`) are off by default; with them, a busy tunnel rekeys more often than an idle one.

**Two rekeys at once.** If both gateways start rekeying the same child SA at the same moment, each builds a new SA, and the pair would end up with two. RFC 7296 §2.8.1 settles it. Of the four nonces used in the two exchanges, find the **lowest**: the side that created the SA with it should close that SA. Both sides apply the same rule, so they keep the same survivor. strongSwan's random `rand_time` exists to make such collisions rare in the first place.

**Rekey versus reauthentication.** Rekeying only replaces keys; the peers don't prove their identities again. strongSwan can also *reauthenticate* (`reauth_time`). That recreates the IKE SA from scratch and re-evaluates the credentials. It is off by default (`0s`), which matches the "no reauthentication" that `swanctl --list-conns` printed in `wan-ipsec-nat-traversal`.

</details>

### Dead peer detection

IPsec is connectionless underneath: if `branch` vanishes, nothing on `hq` notices. `hq` keeps encrypting packets into a tunnel nobody decrypts, and routes keep pointing into `ipsec0`. **DPD** fixes that. In IKEv2 it is simply an empty INFORMATIONAL request. Any IKE request must be answered, so silence means trouble.

- `dpd_delay` is how long the IKE SA may stay quiet before a probe is sent. Any packet received through the tunnel counts as a sign of life, so a busy tunnel sends no probes.
- How long `hq` waits for the answer is **not** a DPD setting in IKEv2. It is the normal retransmission schedule for any IKE request. Wait `retransmit_timeout`, then multiply the wait by `retransmit_base` on each try, up to `retransmit_tries`. strongSwan's defaults (4 s, ×1.8, 5 tries) add up to about 165 seconds.
- `dpd_action` says what to do when the peer is declared dead:
  - `clear` deletes the SAs and stops (`swanctl` shows it as `none`);
  - `trap` installs trap policies and waits for traffic;
  - `restart` starts a new IKE SA at once (`swanctl` shows it as `start`).

<details class="deeper"><summary>Going deeper: what a DPD probe is, and how long detection takes</summary>

An IKEv2 liveness check (RFC 7296 §2.4) is an **empty** INFORMATIONAL request: an Encrypted payload with nothing inside. The peer must answer every request, so an empty answer is proof of life. Because it is encrypted and integrity-protected, an attacker can't forge it. For IKEv1, the separate extension RFC 3706 defines two notify messages, `R-U-THERE` and `R-U-THERE-ACK`, for the same job.

A DPD probe is retransmitted like any other IKE request, as the lab's log shows (`retransmit 1 of request with message ID 2`). This goes on until it is answered or `charon` gives up. strongSwan's documented schedule waits `retransmit_timeout × retransmit_base^(n−1)` before retransmission *n*. It gives up one further interval after the last try. Detection time therefore has two parts you configure:

detection ≈ `dpd_delay` + `retransmit_timeout` × (1 + base + base² + … + base^`retransmit_tries`)

With this lab's values: 5 + 2 × (1 + 1.8 + 3.24 + 5.83) ≈ 5 + 23.7 ≈ 29 seconds after the last packet received from `branch`. Now take strongSwan's default retransmission settings (165 s in its documentation) and, for example, a `dpd_delay` of 30 s (DPD is off by default, `0s`). The same formula gives about 195 seconds.

Neither number is a property of IPsec: both come straight from these settings. That is why operators who need fast failover run Bidirectional Forwarding Detection (BFD) inside the tunnel. The alternative, shortening the IKE retransmissions, goes wrong when a single lost packet kills the tunnel.

</details>

## Part 1: rekey every minute

In this Part you shorten the child SA's lifetime to a minute so you can watch it renew. Step through one rekey first:

```show
title: A child SA rekey, make-before-break
text: One rekey on hq, as charon logs it and swanctl lists it. The tunnel never stops carrying traffic while its keys change.
simplifies: The log is trimmed to the lines that name an exchange; the byte counters and the second soft-expiry event are left out.
scene:
  - type: ladder
    parties: [{hq: hq (charon)}, {branch: branch (charon)}]
    from: "wan-ipsec-rekey-dpd, strongSwan charon.log on hq"
  - type: table
    from: "wan-ipsec-rekey-dpd, swanctl --list-sas --ike branch-vti on hq"
tables:
  "hq: key pairs (child SAs any)":
    columns: [SA, in key no. (SPI), out key no. (SPI), state]
    rows:
      - ["#5", ce764a56, ce320817, INSTALLED]
simulate:
  - caption: After Task 1 the child SA any, the pair of keys that carries the tunnel's traffic, is number 5, with rekey_time 60s. swanctl says it rekeys in 54 s and expires in 65 s.
    mark: {hq: {text: "new keys in 54 s", tone: info}}
  - caption: At the soft lifetime, the point where new keys are due, the kernel tells charon, which logs a rekey job for ESP/0xce764a56, the SA's in SPI.
    mark: {hq: {text: "time for new keys", tone: warn}}
  - caption: charon runs one CREATE_CHILD_SA exchange inside the IKE SA, message ID 2. REKEY_SA names the SA it replaces; KE carries a fresh key share.
    send:
      - {from: hq, to: branch, label: "new keys: CREATE_CHILD_SA request 2", pdu: {proto: CREATE_CHILD_SA request, Payloads: "N(REKEY_SA) SA No KE TSi TSr"}}
      - {from: branch, to: hq, label: "new keys: CREATE_CHILD_SA response 2", at: 1.2, pdu: {proto: CREATE_CHILD_SA response, Payloads: "SA No KE TSi TSr"}}
  - caption: The new child SA, number 6, is installed with new SPIs while number 5 still exists. For a moment hq holds both.
    tables: {"hq: key pairs (child SAs any)": {set: [["#6", ca37f4f5, c8b9d268, INSTALLED]]}}
    mark: {"hq: key pairs (child SAs any)": {"#6": ok}, hq: {text: "new SA any{6} up", tone: ok}}
  - caption: Only then does charon close number 5. The new SA's algorithm line reads ESP:AES_GCM_16-256/ECP_256, because this SA's keys came from its own Diffie-Hellman (DH) exchange.
    tables: {"hq: key pairs (child SAs any)": {del: ["#5"]}}
    mark: {hq: {text: "closing old any{5}", tone: muted}}
```

**Predict.** The card shows the Security Parameter Indexes (SPIs) changing. After the rekey, will `swanctl --list-sas` show the same `reqid` for the child SA? Will its algorithm line change?

**Task 1.** On `hq`, add `rekey_time = 60s` to the `any` child in `branch-vti.conf` and reload the connections. `sed` adds the line under `esp_proposals`; you could equally edit the file.

```bash on:hq
sed -i 's/^\(        esp_proposals = aes256gcm16-ecp256\)$/\1\n        rekey_time = 60s/' /etc/swanctl/conf.d/branch-vti.conf
swanctl --load-conns
swanctl --list-sas --ike branch-vti
```

```vendors
ios-xe:
  cmd: |
    crypto ipsec profile ipsecprof
     set security-association lifetime seconds 120
    # a lifetime, not a rekey time; 120 s is the shortest allowed
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/security/s1/sec-s1-cr-book/sec-cr-s2.html
junos:
  cmd: |
    set security ipsec proposal IPSEC-PROP lifetime-seconds 180
    # a lifetime, not a rekey time; 180 s is the shortest allowed
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/statement/proposal-edit-security-ipsec.html
```

```text
  any: #5, reqid 1, INSTALLED, TUNNEL, ESP:AES_GCM_16-256
    installed 1s ago, rekeying in 54s, expires in 65s
    in  ce764a56 (-|0x0000002a),      0 bytes,     0 packets
    out ce320817 (-|0x0000002a),      0 bytes,     0 packets
```

Changing a loaded connection makes `charon` rebuild its SAs, so the tunnel restarts once now. The `#` numbers count every SA `hq` has built since it started. So they depend on what you did earlier in the series: in one test run in series order, the new child SA was `#6`, not `#5`. The SPIs are random. Wait a minute, and keep a slow ping running from `pc1` if you like (`ping -i 0.5 10.2.0.10`). Then look again:

```bash on:hq
grep -E "rekey job|CREATE_CHILD_SA|established with SPIs|closing CHILD_SA" /var/log/charon.log | tail -6
swanctl --list-sas --ike branch-vti
```

```vendors
ios-xe:
  cmd: show crypto ipsec sa
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/security/s1/sec-s1-cr-book/sec-cr-s3.html
junos:
  cmd: show security ipsec security-associations detail
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-security-ipsec-security-associations.html
```

```text
[KNL] creating rekey job for CHILD_SA ESP/0xce764a56/198.51.100.2
[ENC] generating CREATE_CHILD_SA request 2 [ N(REKEY_SA) SA No KE TSi TSr ]
[ENC] parsed CREATE_CHILD_SA response 2 [ SA No KE TSi TSr ]
[IKE] inbound CHILD_SA any{6} established with SPIs ca37f4f5_i c8b9d268_o and TS 0.0.0.0/0 === 0.0.0.0/0
[IKE] outbound CHILD_SA any{6} established with SPIs ca37f4f5_i c8b9d268_o and TS 0.0.0.0/0 === 0.0.0.0/0
[IKE] closing CHILD_SA any{5} with SPIs ce764a56_i (71 bytes) ce320817_o (0 bytes) and TS 0.0.0.0/0 === 0.0.0.0/0
  any: #6, reqid 1, INSTALLED, TUNNEL, ESP:AES_GCM_16-256/ECP_256
    installed 14s ago, rekeying in 42s, expires in 52s
    in  ca37f4f5 (-|0x0000002a),      0 bytes,     0 packets
    out c8b9d268 (-|0x0000002a),      0 bytes,     0 packets
    local  0.0.0.0/0
    remote 0.0.0.0/0
```

### What happened

The kernel itself started the rekey. When the SA reached its soft lifetime, the kernel sent `charon` an event ("creating rekey job"). `charon` ran one CREATE_CHILD_SA exchange. It got a new child SA with the next number (`#6` in the sample) and new SPIs, and only then closed the old one.

The kernel sends a soft-expiry event for each of the two SAs, the `in` and the `out` one. Whichever comes first starts the rekey. The second, a few seconds later, finds nothing left to do. So the SPI in your "creating rekey job" line may be either.

The `reqid` stayed `1`. That is how the kernel's policies keep pointing at "the current SA" across rekeys. The algorithm line grew `/ECP_256`: this child SA's keys came from its own elliptic-curve DH exchange (the `KE` payload in the log). That is PFS at work. The first child SA had no such suffix because it borrowed the IKE SA's DH result. The ping never noticed.

```quiz
question: "During a child SA rekey, when is the old SA deleted?"
choices:
  - text: "Before the new one is negotiated, so the two never overlap"
    why: "That would leave a gap with no SA and drop packets; IKEv2 rekeys make-before-break."
  - text: "After the new SA is installed and traffic has moved to it"
    correct: true
    why: "The log shows the new CHILD_SA established, then closing the old one."
  - text: "Never; old SAs expire on their own"
    why: "They would, at the hard lifetime, but charon deletes them explicitly with an INFORMATIONAL Delete right after the rekey."
```
```quiz
question: "After the rekey, the SA reads ESP:AES_GCM_16-256/ECP_256. What does the /ECP_256 tell you?"
choices:
  - text: "The rekey ran its own Diffie-Hellman exchange, so the new keys are independent of the old ones"
    correct: true
    why: "That's Perfect Forward Secrecy: the KE payload in CREATE_CHILD_SA brought a fresh key share."
  - text: "The cipher changed from AES to elliptic-curve encryption"
    why: "ESP still uses AES-GCM; ECP_256 names the key-exchange group, not the cipher."
  - text: "The IKE SA was rebuilt"
    why: "The IKE SA kept its number and SPIs; only the child SA was replaced."
```

## Part 2: notice a dead peer

A tunnel can't tell by itself that the far end has gone. Step through DPD on `hq` when the path to `branch` fails:

```show
title: DPD on a dead path
text: Simulated, with the timings from this lab. The isp–branch cable is pulled; hq probes, retransmits, gives up and restarts.
simulate:
  - caption: The isp–branch link fails. Nothing tells hq; its routes still point into ipsec0.
    links: {isp:eth2: down}
    ports:
      hq:eth2: {text: "SA installed", tone: info}
  - caption: After 5 s with nothing received, hq sends a DPD probe, an empty INFORMATIONAL request.
    send:
      - {path: [hq, isp, branch], label: "INFORMATIONAL (DPD)", color: "#1c7ed6", drop: "link down", pdu: {proto: "INFORMATIONAL request", Payloads: "none (empty)", Purpose: "DPD: are you there?", After idle: "5 s"}}
  - caption: No answer. hq retransmits after 2 s, 3.6 s and 6.5 s, then waits 11.7 s more.
    send:
      - {path: [hq, isp, branch], label: "retransmit 1", color: "#1c7ed6", drop: "link down"}
      - {path: [hq, isp, branch], label: "retransmit 3", color: "#1c7ed6", drop: "link down", at: 1.5}
  - caption: After about 24 s, hq gives up, deletes the SAs and, with dpd_action restart, starts a new IKE_SA_INIT, which it keeps retrying.
    send:
      - {path: [hq, isp, branch], label: "IKE_SA_INIT", color: "#1c7ed6", drop: "link down"}
    ports:
      hq:eth2: {text: "peer dead · retry", tone: bad}
  - caption: The link comes back; the next attempt succeeds and the tunnel is up again with new SAs.
    links: {isp:eth2: up}
    send:
      - {path: [hq, isp, branch], label: "IKE_SA_INIT", color: "#1c7ed6"}
      - {path: [branch, isp, hq], label: "IKE_SA_INIT resp", color: "#1c7ed6", at: 1.5}
    ports:
      hq:eth2: {text: "SA installed", tone: ok}
```

```show
title: DPD on a dead path, by the clock
text: hq's charon log while the isp–branch cable is out, one column per line of the log.
simplifies: The log prints whole seconds; the later IKE_SA_INIT retries and the cable coming back are left out.
scene:
  type: lanes
  lanes: [{hq: hq (charon)}, {cable: isp–branch cable}]
  slots: [{t45: "04:08:45"}, {t47: "04:08:47"}, {t50: "04:08:50"}, {t57: "04:08:57"}, {t08: "04:09:08"}, {t10: "04:09:10"}]
  from: "wan-ipsec-rekey-dpd, strongSwan charon.log on hq (Task 2)"
simulate:
  - caption: Five seconds after the last packet from branch, hq sends a liveness check (DPD, dead peer detection), an empty INFORMATIONAL with message ID 2.
    pins: {now: t45}
    mark: {hq.t45: {text: "alive? (DPD request)", tone: info}, cable.t45: {text: down, tone: bad}}
  - caption: No answer. The first retransmit goes 2 s later (retransmit_timeout = 2).
    pins: {now: t47}
    mark: {hq.t47: {text: "no answer, retry 1", tone: warn}}
  - caption: The wait grows by retransmit_base, 1.8 times each try.
    pins: {now: t50}
    mark: {hq.t50: {text: "no answer, retry 2", tone: warn}}
  - caption: The third and last try (retransmit_tries = 3).
    pins: {now: t57}
    mark: {hq.t57: {text: "no answer, retry 3", tone: warn}}
  - caption: One more interval with no answer, and hq gives up, 23 s after the probe. dpd_action = restart rebuilds the child SA at once.
    pins: {now: t08}
    mark: {hq.t08: {text: "giving up, restart", tone: bad}}
  - caption: The new IKE_SA_INIT, message ID 0, is lost on the same dead path and retransmitted. keyingtries = 0 keeps hq trying until the cable is back.
    pins: {now: t10}
    mark: {hq.t10: {text: "restart lost, retrying", tone: warn}}
```

**Predict.** In the card, `hq` gives up on `branch` about 24 seconds after its probe. BGP's hold time is 180 seconds. While the cable is out for 40 seconds, will `hq`'s BGP session with `branch` drop?

**Task 2.** Turn on DPD on both gateways with a 5-second delay and a shorter retransmission schedule (2 s, ×1.8, 3 tries). On `hq`, the initiator, set `dpd_action = restart` and `keyingtries = 0`. The second means: if the restart fails because the path is still down, keep trying forever.

```bash on:hq
cat > /etc/strongswan.d/pyite-dpd.conf <<'CONF'
charon {
  retransmit_timeout = 2
  retransmit_base = 1.8
  retransmit_tries = 3
}
CONF
swanctl --reload-settings
sed -i 's/^\(    if_id_out = 42\)$/\1\n    dpd_delay = 5s\n    keyingtries = 0/' /etc/swanctl/conf.d/branch-vti.conf
sed -i 's/^\(        start_action = start\)$/\1\n        dpd_action = restart/' /etc/swanctl/conf.d/branch-vti.conf
swanctl --load-conns
```

```vendors
ios-xe:
  cmd: |
    crypto ikev2 profile BRANCH
     dpd 5 2 periodic
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/sec-vpn/b-security-vpn/m_sec-cfg-ikev2-flex.html
junos:
  cmd: |
    set security ike gateway gw-branch dead-peer-detection interval 5
    set security ike gateway gw-branch dead-peer-detection threshold 3
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/statement/security-edit-dead-peer-detection.html
```

On `branch`, the same schedule and delay with `dpd_action = clear`: the responder tidies up and lets `hq` rebuild.

```bash on:branch
cat > /etc/strongswan.d/pyite-dpd.conf <<'CONF'
charon {
  retransmit_timeout = 2
  retransmit_base = 1.8
  retransmit_tries = 3
}
CONF
swanctl --reload-settings
sed -i 's/^\(    if_id_out = 42\)$/\1\n    dpd_delay = 5s/' /etc/swanctl/conf.d/hq-vti.conf
sed -i 's/^\(        start_action = start\)$/\1\n        dpd_action = clear/' /etc/swanctl/conf.d/hq-vti.conf
swanctl --load-conns
```

```on:hq
show bgp summary
```

```vendors
ios-xe:
  cmd: show bgp ipv4 unicast summary
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html
junos:
  cmd: show bgp summary
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
```

Now break the path. In a terminal, pull the `isp`–`branch` cable, watch `hq`'s log for 40 seconds, and put the cable back:

```console
labctl link wan-ipsec-rekey-dpd isp:eth2 down
labctl link wan-ipsec-rekey-dpd isp:eth2 up
```

```bash on:hq
grep -E "DPD|retransmit|giving up|restarting|initiating" /var/log/charon.log | tail -10
```

```text
04:08:45 [IKE] sending DPD request
04:08:47 [IKE] retransmit 1 of request with message ID 2
04:08:50 [IKE] retransmit 2 of request with message ID 2
04:08:57 [IKE] retransmit 3 of request with message ID 2
04:09:08 [IKE] giving up after 3 retransmits
04:09:08 [IKE] restarting CHILD_SA any
04:09:08 [IKE] initiating IKE_SA branch-vti[7] to 203.0.113.2
04:09:10 [IKE] retransmit 1 of request with message ID 0
```

### What happened

The probe went out 5 seconds after the last sign of life. The three retransmissions followed at 2, 5.6 and 12.1 seconds. `hq` gave up about 24 seconds after the probe: 2 + 3.6 + 6.5 + 11.7 = 23.8 seconds of waiting. The log prints whole seconds, so in another test run the same steps read +2, +6, +13 and +24 seconds. With the defaults (4 s, ×1.8, 5 tries) the same sum is about 165 seconds.

`dpd_action = restart` started a new IKE SA immediately. Because `keyingtries = 0`, the failed attempts didn't make `hq` give up for good. As soon as the cable was back, an attempt got through.

BGP never dropped (`show bgp summary` kept counting `Up/Down`): its 180-second hold timer was longer than the outage. That answers the Predict, and it is a real design point. DPD repairs the IPsec state. But a routing protocol over the tunnel still needs its own fast failure detection if a backup path is to take over quickly, usually Bidirectional Forwarding Detection (BFD) on `ipsec0`. `wan-sd-wan-by-hand`, in the area on Software-Defined WAN (SD-WAN), builds exactly that.

> **Think about it:** DPD probes only when the tunnel is quiet. On a tunnel carrying a steady stream of BGP keepalives in both directions, would DPD ever send a probe?

```quiz
question: "In IKEv2, what decides how long hq waits before declaring branch dead?"
choices:
  - text: "dpd_timeout"
    why: "dpd_timeout is an IKEv1 setting; IKEv2 ignores it and uses the retransmission schedule."
  - text: "The retransmission schedule for the DPD request: timeout, base and number of tries"
    correct: true
    why: "A DPD probe is an ordinary IKE request, retransmitted like any other: 2 + 3.6 + 6.5 + 11.7 seconds here."
  - text: "dpd_delay"
    why: "dpd_delay is how long the tunnel may stay quiet before the first probe, not how long to wait for its answer."
```
```quiz
question: "The isp–branch cable was out for 40 seconds, but BGP on hq stayed Established. Why?"
choices:
  - text: "BGP's 180-second hold timer hadn't run out"
    correct: true
    why: "BGP only drops a session after the hold time with no keepalive; a shorter outage goes unnoticed without BFD."
  - text: "DPD kept BGP alive"
    why: "DPD only checks IKE; it sends nothing on BGP's behalf."
  - text: "BGP traffic bypasses the tunnel"
    why: "The session runs between the ipsec0 addresses and only exists inside the tunnel."
```

## Verify

```console
labctl check wan-ipsec-rekey-dpd
```

## Security lens

- Long lifetimes with no PFS mean one stolen key decrypts every recording an attacker made under it. Short lifetimes plus a DH group in `esp_proposals` limit the damage to one rekey interval.
- DPD probes are authenticated, so an attacker can't fake "the peer is dead". But an attacker who can drop packets on the path can make DPD tear the tunnel down. That is a denial of service the tunnel can't prevent, only recover from.
- Notice it: repeated "giving up after N retransmits" lines in the log, and `swanctl --list-sas` showing `CONNECTING` instead of `ESTABLISHED`.

## Further consideration

1. Rekeying the IKE SA itself is also a CREATE_CHILD_SA exchange. What happens to the child SAs that were created under the old IKE SA?
2. Why is `dpd_action = restart` on both sides of a tunnel a bad idea?
3. Shorter retransmissions detect a dead peer sooner, but a single lost probe could then tear down a healthy tunnel. For a tunnel carrying voice, where would you set `dpd_delay` and the retransmission schedule, and what would you add instead?

## Reference

- [RFC 7296 §1.3.2, §1.3.3](https://www.rfc-editor.org/rfc/rfc7296#section-1.3.2): rekeying IKE and child SAs with CREATE_CHILD_SA; state synchronization and liveness checks (DPD), the empty INFORMATIONAL request (§2.4); rekeying order and make-before-break (§2.8); simultaneous child SA rekeying and the lowest-nonce rule (§2.8.1)
- [RFC 3706](https://www.rfc-editor.org/rfc/rfc3706): Dead Peer Detection for IKEv1
- [strongSwan: retransmission](https://docs.strongswan.org/docs/latest/config/retransmission.html): the timeout, base and tries formula
- [strongSwan swanctl.conf](https://docs.strongswan.org/docs/latest/swanctl/swanctlConf.html): `rekey_time`, `dpd_delay`, `dpd_action`, `keyingtries`
- [strongSwan: rekeying](https://docs.strongswan.org/docs/latest/config/rekeying.html): `rekey_time`, `life_time`, `rand_time`, volume limits, reauthentication
- [Linux net/xfrm/xfrm_state.c](https://github.com/torvalds/linux/blob/v6.8/net/xfrm/xfrm_state.c): soft and hard expiry by time, bytes and packets