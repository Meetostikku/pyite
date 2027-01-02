# When a tunnel's path goes silent: DPD, the BGP hold time and BFD

## Introduction

**Where the series stands.** `cloud-hybrid-primer` told why a data center and its cloud are joined by a
virtual private network (VPN) first, and `cloud-hybrid-dc-vpn-two-tunnels` built one with two tunnels, a
Border Gateway Protocol (BGP) session over each. The two tunnels exist so that one path can fail. This lab
asks how fast each end notices.

**The problem it solves.** Each tunnel is set up by the Internet Key Exchange (IKE), which agrees its security associations (SAs): the keys and algorithms for the tunnel. Request for Comments (RFC) 3706, on dead peer detection (DPD), starts from the failure this lab stages: when connectivity between two Internet Protocol Security (IPsec) peers goes down, "there is often no way for IKE and IPSec to identify the loss", and the SAs stay until their lifetimes expire, "a 'black hole' situation where packets are tunneled to oblivion".

**Where it came from.** RFC 3706 is by G. Huang, S. Beaulieu and D. Rochefort of Cisco Systems (February 2004). It was written for IKE's first version; IKEv2 builds the same liveness check into its INFORMATIONAL exchange (Concepts).

**Where this lab fits.** This is the second lab of the series `cloud-hybrid-dc`, in the module "VPN and
private circuits", after `vpn-two-tunnels`. The next lab, `direct-connect`, adds the private circuits, which
have the fast detector a cloud VPN lacks.

## Before you start

Finish `cloud-hybrid-dc-vpn-two-tunnels`: this lab starts where it ended, with both tunnels of the VPN up, a BGP session over each, and the transit gateway spreading traffic over both. From that lab you also need the SA. Part 1 explains the two BGP tools it uses, local preference and autonomous system (AS) path prepending.

## Scenario

Kestrel Water's VPN to its cloud has two tunnels, one over each of the data center's Internet paths (`inet1` and `inet2`). The tunnels exist so that one path can fail. But a path can fail without either end seeing a link go down: a provider's router in the middle can stop forwarding while every cable stays plugged in, and the endpoints may have no way to tell. The Introduction quotes the standard on exactly this. In this lab you make tunnel 1 the active tunnel and tunnel 2 the standby, silence tunnel 1's path on `inet1` while `lan1` pings `app1`, and measure how long each end takes to move to tunnel 2. Then you tune the data center's side, `onprem1`, and measure again.

| Node | Role here | Addresses |
|---|---|---|
| `onprem1` | customer gateway, autonomous system (AS) 65010 | `198.51.100.10`; `tunnel1` `169.254.10.2/30`, `tunnel2` `169.254.10.6/30` |
| `hub` | the transit gateway, AS 64512 (run by the cloud) | `vpn0t1` `169.254.10.1/30` (outside `203.0.113.11`), `vpn0t2` `169.254.10.5/30` (outside `203.0.113.13`) |
| `inet1`, `inet2` | the two Internet paths | `inet1` carries tunnel 1, `inet2` tunnel 2 |
| `lan1`, `app1` | a host on the data center's local area network (LAN), a virtual machine (VM) in the virtual private cloud (VPC) | `192.168.10.10`, `10.20.1.10` |

## Concepts for this lab

**Three ways to notice a silent path.** When packets stop arriving, something has to decide the other end is gone. A tunnel has three candidates, each at a different layer:

| Detector | What it sends | Who declares the peer dead | In this lab |
|---|---|---|---|
| Dead peer detection (DPD), part of Internet Key Exchange version 2 (IKEv2) | an empty, encrypted INFORMATIONAL request when no IKE or Encapsulating Security Payload (ESP) packet has arrived for a while | the IKE daemon, after its retransmissions go unanswered | both ends, `dpd_delay = 10s` (the lab's values) |
| BGP's hold time | KEEPALIVE messages on the session | BGP, when no message arrived for the hold time | the cloud's end sets keepalive 10 s, hold 30 s |
| Bidirectional Forwarding Detection (BFD) | small packets every few hundred milliseconds | BFD, after a few are missed, then it tells BGP | not on a cloud VPN (Part 3) |

**Detection is only half of it.** Each end must also *act*: withdraw the routes through the dead tunnel so that traffic takes the other one. And a ping is a round trip: it works again only when *both* ends have moved. Each end runs its own detectors on its own timers, and you only control yours.

**Liveness checks in IKEv2.** RFC 7296 §2.4 lets an IKE endpoint check that its peer is still there with an INFORMATIONAL exchange; "dead peer detection" is the common name, from the IKEv1 extension of RFC 3706.

strongSwan sends a check only when no IKE, ESP or Authentication Header (AH) packet has arrived within `dpd_delay`, and for IKEv2 it uses its normal retransmissions to decide the peer is dead: with its defaults (5 retries, 4 s, growing 1.8 times each) that takes about 165 s. `dpd_action` then says what happens to the tunnel's child security association (SA), the keys that carry the traffic: `clear` closes it, `restart` "immediately re-negotiates under a fresh IKE_SA".

Earlier proposals sent heartbeats or keepalives at regular intervals, and RFC 3706 explains why vendors moved away from them: fast detection meant frequent messages, and where an implementation manages "large numbers of simultaneous IKE sessions", that overhead proved "infeasible" ([RFC 3706 §1](https://www.rfc-editor.org/rfc/rfc3706.html#section-1)). Hence its title, *A Traffic-Based Method*: "the liveliness of a peer is only questionable when no traffic is exchanged", so a query goes out only after a period of idleness ([RFC 3706 §5.5](https://www.rfc-editor.org/rfc/rfc3706.html#section-5.5)). strongSwan's DPD delay is that idle period.

**What AWS lets you set.** On an Amazon Web Services (AWS) site-to-site VPN, DPD is a tunnel option: the DPD timeout must be 30 s or more (default 30), and its action is `clear` (the default: "the IKE session is stopped, the tunnel goes down, and the routes are removed"), `none` or `restart`. So the cloud's end can't detect a silent path faster than 30 s with DPD. This lab's cloud end uses its own values (`dpd_delay = 10s`, `dpd_action = restart`) with strongSwan's default retransmissions.

## Part 1 — One tunnel active, then silence its path

After the last lab, both ends use both tunnels at once (equal-cost multipath, ECMP). That is what AWS prefers, but many firewalls and some routers can't handle traffic leaving by one tunnel and returning by the other. AWS's answer for such devices: use AS path prepending and local preference to prefer one tunnel over the other. It also warns that "when the egress path changes, this may cause traffic to drop", which is what you are about to measure.

The two tools work in opposite directions. **Local preference** is your own router's ranking of routes it learned: the higher one wins on `onprem1`, so it decides your way *out*. It never leaves your own AS: RFC 4271 says a router "MUST NOT include this attribute in UPDATE messages it sends to external peers" ([RFC 4271 §5.1.5](https://www.rfc-editor.org/rfc/rfc4271.html#section-5.1.5)). You can't set the cloud's ranking, but you decide what you *announce*: the cloud compares AS paths, and the shorter one wins, so announcing `192.168.10.0/24` over tunnel 2 with `65010 65010 65010` instead of `65010` makes the cloud send *back* by tunnel 1.

```show
title: Active and standby, then tunnel 1's path goes silent
text: Step through lan1's ping before and after inet1 stops forwarding the tunnel's packets. Nothing goes down that either end can see.
simplifies: The VPC's router and app1's subnet are drawn as one hop; the IKE and ESP packets between the tunnel endpoints are drawn as the ping they carry. The times are the ones this lab measured with the timers as they are.
stage:
  nodes:
    lan1: {at: [40, 130], kind: host}
    onprem1: {at: [230, 130], label: AS 65010}
    inet1: {at: [450, 40]}
    inet2: {at: [450, 220]}
    hub: {at: [670, 130], label: AS 64512}
    app1: {at: [880, 130], kind: server}
  links:
    - lan1-onprem1
    - {onprem1-inet1: tunnel 1}
    - {onprem1-inet2: tunnel 2}
    - inet1-hub
    - inet2-hub
    - hub-app1
start:
  ports:
    onprem1:inet1: {text: "lp 100", tone: ok}
    onprem1:inet2: {text: "lp 50", tone: muted}
    hub:inet2: {text: "AS path 3", tone: muted}
simulate:
  - caption: After Task 1, onprem1 prefers the route learned over tunnel 1 (local preference 100 against 50), and the cloud prefers tunnel 1's announcement, whose AS path is two numbers shorter. Both directions use tunnel 1.
    send:
      - {path: [lan1, onprem1, inet1, hub, app1], label: "echo request"}
      - {path: [app1, hub, inet1, onprem1, lan1], label: "echo reply", color: "#2b8a3e", at: 1.2}
  - caption: inet1 starts dropping IKE and ESP between the two tunnel 1 endpoints. Its links stay up, so neither onprem1 nor the hub sees an interface go down.
    send:
      - {path: [lan1, onprem1, inet1, hub], label: "echo request", color: "#c92a2a", drop: "path silent"}
    ports:
      inet1:hub: {text: "drops ESP", tone: bad}
  - caption: Every ping is lost while both ends still think tunnel 1 works. Its BGP keepalives are lost too, so each end's hold timer is running out.
    ports:
      onprem1:inet1: {text: "hold running", tone: warn}
      hub:inet1: {text: "hold running", tone: warn}
  - caption: "Within 30 s of the last keepalive each end heard, the hold time runs out on both ends: each declares tunnel 1's session dead and uses the standby route through tunnel 2. The pings come back."
    ports:
      onprem1:inet1: {text: "session down", tone: bad}
      hub:inet1: {text: "session down", tone: bad}
      onprem1:inet2: {text: "in use", tone: ok}
      hub:inet2: {text: "in use", tone: ok}
    send:
      - {path: [lan1, onprem1, inet2, hub, app1], label: "echo request"}
      - {path: [app1, hub, inet2, onprem1, lan1], label: "echo reply", color: "#2b8a3e", at: 1.2}
```

**Predict.** The cloud's end sends a keepalive every 10 s and gives up after 30 s of silence; DPD on both ends needs about 165 s to give up. When the path goes silent, after how many seconds will `lan1`'s pings come back, and could the answer differ from one run to the next?

**Task 1.** On `onprem1`, make routes learned over tunnel 2 worse (local preference 50, below the default 100) and announce the data center LAN over tunnel 2 with AS 65010 prepended twice.

```frr on:onprem1
configure terminal
route-map TUNNEL2-IN permit 10
 set local-preference 50
exit
route-map TUNNEL2-OUT permit 10
 set as-path prepend 65010 65010
exit
router bgp 65010
 address-family ipv4 unicast
  neighbor 169.254.10.5 route-map TUNNEL2-IN in
  neighbor 169.254.10.5 route-map TUNNEL2-OUT out
end
```

FRR applies a changed route map without resetting the sessions. Look at both ends: `ip route show 10.20.0.0/16` on `onprem1` now has a single next hop, `169.254.10.1 dev tunnel1`, and the **Tests** entry "The cloud's way back to the data center" shows the hub's route to `192.168.10.0/24` via `169.254.10.2 dev vpn0t1` only, with tunnel 2's path (`65010 65010 65010`) kept as the standby.

```show
title: The active tunnel's path, live
text: "Live after Task 1: ESP on onprem1–inet1, tunnel 1's path. Run lan1 pings app1 in Tests: with tunnel 1 active, the pings cross here, both ways. During a run's silence inet1 drops them, and they move to inet2."
live: {link: "onprem1:eth1", filter: ESP, label: "ESP, tunnel 1", color: "#2b8a3e", after: 1}
```

Now measure. Open **Experiments → Runs** and press **Run**. Each run silences tunnel 1's path 3 s in (inet1 drops ESP, and User Datagram Protocol (UDP) ports 500 and 4500, which IKE uses), reads both ends' routes once a second while `lan1` pings `app1`, and gives the path back at 40 s. Pin the result. The run's summary shows the hold time the two ends agreed, the DPD delay `onprem1` loaded, how long after the silence `onprem1` and the cloud each moved to tunnel 2, when the pings were answered again, and how many were lost. Read your own numbers there: they differ from run to run.

**What happened.** Nothing told either end that tunnel 1 had failed; each found out only when its BGP hold timer ran out. The hold timer starts again at every keepalive, and the last one got through up to 10 s before the silence, so the move comes 20 to 30 s after it, and the next run may differ by several seconds. DPD on both ends was still retransmitting, far from its 165 s. When the path came back, tunnel 1 carried traffic again within a few seconds, because BGP reopened the session and its routes were preferred again.

```quiz
question: "After Task 1, which setting makes the cloud's end send traffic to the data center by tunnel 1?"
choices:
  - text: "Local preference 50 on routes learned over tunnel 2"
    why: "Local preference stays on onprem1 (it isn't sent over eBGP): it only decides onprem1's way out."
  - text: "The AS path prepended on announcements over tunnel 2"
    correct: true
    why: "The cloud picks the shorter AS path: 65010 over tunnel 1 beats 65010 65010 65010 over tunnel 2."
  - text: "The hold time of 30 s"
    why: "The hold time decides how fast a dead session is noticed, not which live route is preferred."
```

## Part 2 — Dead peer detection, and a tunnel that follows it

Make DPD fast on your side: check after 2 s with no packet from the cloud, retransmit 1 s apart, give up after 2 retries. strongSwan's retransmission rule is "relative timeout = retransmit_timeout * retransmit_base ^ (n-1)", so with a timeout of 1 and a base of 1 the check fails 3 s after it starts. Keep `dpd_action = restart`, so `onprem1` tries to bring tunnel 1 back by itself, and set `keyingtries = 0` (keep trying "until the connection establishes"); with `clear` the tunnel would stay down after the path healed.

Detection alone moves nothing, though. On Linux, the tunnel is an XFRM (transform, the kernel's IPsec engine) interface, and it stays up when its SA is gone: packets routed into it are simply dropped, and BGP still waits for its hold time. So add strongSwan's *updown* hook, a script it runs "on CHILD_SA up and down events": it takes the interface of the same name down and up. When `tunnel1` goes down, its connected route goes with it, and FRR drops the BGP session through it at once (a directly connected eBGP neighbor whose interface goes down is reset immediately), so its routes are withdrawn.

```show
title: DPD on onprem1, the hold timer on the cloud's end
text: Step through what each end does after the silence, once Task 2 is in place.
simplifies: The DPD retransmissions are drawn as one step. The hub runs its own DPD too, with strongSwan's default retransmissions, which don't finish before its hold time.
stage:
  nodes:
    lan1: {at: [40, 130], kind: host}
    onprem1: {at: [230, 130], label: DPD 2 s}
    inet1: {at: [450, 40]}
    inet2: {at: [450, 220]}
    hub: {at: [670, 130], label: hold 30 s}
    app1: {at: [880, 130], kind: server}
  links:
    - lan1-onprem1
    - {onprem1-inet1: tunnel 1}
    - {onprem1-inet2: tunnel 2}
    - inet1-hub
    - inet2-hub
    - hub-app1
start:
  ports:
    inet1:hub: {text: "drops ESP", tone: bad}
simulate:
  - caption: Nothing has arrived from 203.0.113.11 for 2 s, so onprem1 sends a DPD check, and two retries 1 s apart. None is answered.
    send:
      - {from: onprem1, to: inet1, label: "INFORMATIONAL (DPD)", color: "#c92a2a", drop: "path silent"}
  - caption: A few seconds after the silence, once the check and its retries go unanswered, onprem1 declares the peer dead and closes tunnel 1's child SA. The updown hook takes tunnel1 down; BGP drops the session at once, and onprem1 now sends by tunnel 2.
    links: {onprem1:inet1: down}
    ports:
      onprem1:inet2: {text: "in use", tone: ok}
    send:
      - {path: [lan1, onprem1, inet2, hub, app1], label: "echo request"}
  - caption: The request reaches app1, but the hub still has its session over tunnel 1 and nothing told it otherwise. The reply goes into tunnel 1 and is lost.
    send:
      - {path: [app1, hub, inet1], label: "echo reply", color: "#c92a2a", drop: "path silent"}
    ports:
      hub:inet1: {text: "hold running", tone: warn}
  - caption: Within 30 s of the last keepalive it heard, the hub's hold time runs out. Only now do replies take tunnel 2, and lan1's pings are answered again.
    ports:
      hub:inet1: {text: "session down", tone: bad}
      hub:inet2: {text: "in use", tone: ok}
    send:
      - {path: [app1, hub, inet2, onprem1, lan1], label: "echo reply", color: "#2b8a3e"}
```

**Predict.** With Task 2, `onprem1` should notice in about 4 to 5 s. Will `lan1`'s pings come back that fast?

**Task 2.** On `onprem1`: write the hook, set charon's retransmissions, set `dpd_delay = 2s`, `keyingtries = 0` and `updown` on both tunnels, and restart charon so it uses all of it. An IKE SA keeps the settings it was made with, so reloading the configuration alone isn't enough. charon in this image changes to its own user after it starts, without the right to change interfaces, so `user = root` keeps it root for the hook.

```bash on:onprem1
cat > /etc/swanctl/tunnel-updown.sh <<'SH'
#!/bin/sh
case "$PLUTO_VERB" in
  up-client) ip link set "$PLUTO_CONNECTION" up ;;
  down-client) ip link set "$PLUTO_CONNECTION" down ;;
esac
SH
chmod 755 /etc/swanctl/tunnel-updown.sh
printf 'charon {\n  install_routes = no\n  user = root\n  retransmit_timeout = 1\n  retransmit_base = 1\n  retransmit_tries = 2\n}\n' > /etc/strongswan.d/pyite.conf
f=/etc/swanctl/conf.d/cloud.conf
sed -i 's/dpd_delay = 10s/dpd_delay = 2s/' $f
grep -q keyingtries $f || sed -i 's/^    dpd_delay = 2s$/    dpd_delay = 2s\n    keyingtries = 0/' $f
grep -q updown $f || sed -i 's|^        dpd_action = restart$|        dpd_action = restart\n        updown = /etc/swanctl/tunnel-updown.sh|' $f
kill "$(cat /var/run/charon.pid)"; sleep 2
(/usr/lib/strongswan/charon </dev/null >/var/log/charon.log 2>&1 &)
sleep 1; swanctl --load-all
```

`$PLUTO_VERB` and `$PLUTO_CONNECTION` are set by strongSwan: the event, and the child SA's name, which is the interface's name here.

Both tunnels come up again by themselves (`start_action = start`). Check `swanctl --list-conns | grep dpd` (`dpd delay 2s` on both), then `vtysh -c "show bgp summary"`: if a session stays in `Active` after its tunnel is back, start it again with `clear ip bgp 169.254.10.1` (or `.5`).

Run the experiment again and compare with the pinned run: the DPD delay tile now says 2 s, `onprem1` moves to tunnel 2 far sooner than in the pinned run, and the cloud still moves only when its hold time runs out. Read both runs' numbers in the Runs tab.

**What happened.** `onprem1` moved within seconds instead of waiting for its hold time, and the pings barely improved, because the replies still went into tunnel 1 until the hub's hold time ran out. Your DPD moves only your own direction. On AWS the same is true by design: the cloud's DPD can't be shorter than 30 s, and its BGP hold time is the cloud's. The fast DPD still earns its place: your outbound traffic stops vanishing, and with `restart` and `keyingtries = 0` the tunnel comes back on its own once the path heals (here within a few seconds of the path's return).

```quiz
question: "Without the updown hook, onprem1's DPD declares the peer dead about 5 s after the silence, yet onprem1 keeps sending into tunnel 1 until its hold time runs out. Why?"
choices:
  - text: "DPD's restart brought tunnel 1 straight back"
    why: "The restart's new IKE_SA_INIT went unanswered too: the path was still silent."
  - text: "The XFRM interface stayed up, so BGP kept its session until the hold time ran out"
    correct: true
    why: "Nothing linked the SA to the routing. The hook makes the interface follow the SA, and BGP then drops the session at once."
  - text: "The cloud's end still preferred tunnel 1"
    why: "That decides the return direction, not where onprem1 sends."
```

## Part 3 — A shorter hold time, and why there is no BFD

The only signal the cloud's end acts on is BGP, so to speed up the cloud's direction you must shorten BGP's hold time on *both* ends. You can, from your side alone: in the `OPEN` message, the first message of a session, each end proposes a hold time, and each end then uses the smaller of its own configured hold time and the one it received (RFC 4271 §4.2). AWS's networking team writes that a lower value proposed by your router is the one both ends use, for VPN and Direct Connect alike. Keepalives must come more often than the hold time; RFC 4271 suggests one third of it. This lab uses keepalive 3 s and hold 9 s (the lab's values, not a provider's limit).

How low can it go? RFC 4271 says the hold time "MUST be either zero or at least three seconds" (§4.2); with zero, keepalives "MUST NOT be sent" at all (§4.4); and it suggests 90 seconds as the default ([RFC 4271 §10](https://www.rfc-editor.org/rfc/rfc4271.html#section-10)). The lab's 9 s is a tenth of that suggestion. The cost grows as it shrinks: the fewer seconds of silence it takes, the shorter the congestion that is enough to drop the session.

BGP runs over the Transmission Control Protocol (TCP), and the hold time is agreed only when a session opens, so after changing it you reset each session, one at a time, so that tunnel 2 carries the traffic while tunnel 1's session restarts and the other way round.

```show
title: The hold time both ends agree on
text: Step through the reset of one session after Task 3, and the next silence.
simplifies: One session is drawn; the other is reset the same way. The TCP packets under the session and the route exchange after the open messages are left out.
stage:
  nodes:
    onprem1: {at: [80, 130], label: timers 3 9}
    hub: {at: [520, 130], label: timers 10 30}
  links:
    - {onprem1-hub: tunnel 1}
simulate:
  - caption: onprem1's session over tunnel 1 is reset. Each end opens it again with its own hold time in the open message.
    send:
      - {from: onprem1, to: hub, label: "open: hold 9"}
      - {from: hub, to: onprem1, label: "open: hold 30", at: 0.6}
  - caption: Both ends now use the smaller value, 9 s, and send a keepalive at least every 3 s.
    ports:
      onprem1:hub: {text: "hold 9 s", tone: ok}
      hub:onprem1: {text: "hold 9 s", tone: ok}
    send:
      - {from: onprem1, to: hub, label: KEEPALIVE}
      - {from: hub, to: onprem1, label: KEEPALIVE, at: 0.6}
  - caption: The path goes silent. Within 9 s of the last keepalive it heard, each end declares the session dead, the cloud's end included, and both move to tunnel 2.
    send:
      - {from: hub, to: onprem1, label: KEEPALIVE, color: "#c92a2a", drop: "path silent"}
    ports:
      onprem1:hub: {text: "session down", tone: bad}
      hub:onprem1: {text: "session down", tone: bad}
```

**Predict.** With a hold time of 9 s and keepalives every 3 s, how long will the pings take to come back now, at most? And what happens if a busy path delays three keepalives in a row?

**Task 3.** On `onprem1`, set keepalive 3 s and hold time 9 s for both tunnels' sessions, then reset tunnel 2's session, wait until it is `Established`, and reset tunnel 1's.

```frr on:onprem1
configure terminal
router bgp 65010
 neighbor 169.254.10.1 timers 3 9
 neighbor 169.254.10.5 timers 3 9
end
clear ip bgp 169.254.10.5
```

```vendors
junos:
  cmd: |
    # Junos takes 3 to 65,535 s (or 0); EX Series switches take 10 s or more
    set protocols bgp group cloud-vpn hold-time 9
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/statement/hold-time-edit-protocols-bgp.html
```

```frr on:onprem1
clear ip bgp 169.254.10.1
```

The **Tests** entry "BGP timers on onprem1" shows each session's agreed hold time and keepalive interval. Run the experiment again and compare: the hold time tile says 9 s, and both ends now move within that hold time of the last keepalive each heard, so the pings come back within about 9 s.

**What happened.** The hub's end is configured for 30 s, yet it gave up within 9: it uses what the two ends agreed, not what it was configured with. DPD still moves `onprem1` first; the hold time now bounds the cloud's direction. The cost is sensitivity: three keepalives lost in a row on a congested Internet path now drop the session and move all traffic, where 30 s rode out the same congestion.

**Why BFD exists.** BFD was written for exactly this gap: RFC 5880 says that the detection times of routing protocols' own Hello mechanisms were "no better than a second" ([RFC 5880 §1](https://www.rfc-editor.org/rfc/rfc5880.html#section-1)), and a BGP hold time of 9 or 30 seconds is far slower still.

**Why not BFD?** BFD (RFC 5880) would detect the silence in under a second, but it needs both ends to run it, and on these VPNs the cloud's end doesn't: AWS's team states that its site-to-site VPN "does not support BFD" and relies on the hold time; Microsoft says Azure VPN gateways "do not support Bidirectional Forwarding Detection (BFD)" for site-to-site connections; Google says "BFD is not supported in BGP sessions that are configured for HA VPN tunnels" (HA: high availability). So this lab has no BFD on the tunnels. The private circuits of the next labs have it: AWS turns asynchronous BFD on for Direct Connect virtual interfaces, and you configure it on your router.

Who wrote BGP's specification, RFC 4271, is in a fold in Part 3 of `cloud-transit-reading-route-order`, and who wrote BFD's, RFC 5880, in a fold in Part 2 of `cloud-hybrid-reading-circuits`.

```quiz
question: "The hub is configured with timers 10 30. After Task 3, why does it declare tunnel 1's session dead within 9 s?"
choices:
  - text: "BFD told it"
    why: "Neither end runs BFD on the tunnels; the cloud's VPN end doesn't support it."
  - text: "Both ends use the smaller of the two hold times proposed in their `OPEN` messages"
    correct: true
    why: "RFC 4271 §4.2: onprem1 proposed 9 and the hub 30, so both use 9."
  - text: "onprem1's DPD sent the hub a notice"
    why: "The path was silent: nothing onprem1 sent through it arrived."
```

## Three clouds compared

| | AWS site-to-site VPN | Azure VPN Gateway | Google Cloud HA VPN |
|---|---|---|---|
| DPD | timeout 30 s or more (default 30); action `clear` (default), `none` or `restart` | timeout 9 to 3,600 s, default 45 s, per connection | not covered in this lab's sources |
| BGP timers | keepalive 10 s, hold 30 s by default; a lower hold time from your router is used (AWS's networking team) | keepalive 60 s, hold 180 s, fixed, not configurable | keepalive 20 to 60 s (default 20), hold three times that; the lower hold time of the two ends is used |
| BFD on the VPN | not supported (AWS's networking team) | not supported | not supported (only on Interconnect attachments) |
| Choosing one tunnel | AS path prepending and local preference, for devices that can't route asymmetrically | not covered here | not covered here |

## Summary

- A path can go silent while every link stays up, so each end of a tunnel needs a detector: dead peer detection, BGP's hold time or BFD.
- Detecting a dead path isn't enough: an end must also withdraw the routes through it, and a ping works again only when both ends have moved.
- You made tunnel 1 active with local preference, which decides your way out, and AS path prepending, which steers the cloud's way back.
- With the default timers, both ends moved only when the 30-second hold time ran out, 20 to 30 seconds after the path went silent.
- Fast DPD and a hook that takes the tunnel's interface down moved your end within seconds, but the replies still waited for the cloud's hold time.
- Two BGP speakers use the smaller of the hold times they propose, so your router alone could lower it to 9 seconds for both ends.
- A shorter hold time costs stability: a few lost keepalives on a congested path are enough to drop the session.
- Cloud site-to-site VPNs don't run BFD on their tunnels, while AWS turns it on for its private circuits.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Dead peer detection (DPD) | an IKE check, sent after a time without packets, that the peer still answers | Concepts for this lab |
| Hold time | how long BGP waits without a message before it declares the session dead | Concepts for this lab |
| Keepalive | the BGP message that starts the other end's hold timer again | Concepts for this lab |
| Bidirectional Forwarding Detection (BFD) | small packets every few hundred milliseconds that tell BGP when the path is down | Concepts for this lab |
| DPD action | what happens to a tunnel whose peer is declared dead: clear closes it, restart negotiates it again | Concepts for this lab |
| Local preference | your own routers' ranking of learned routes; the higher one wins, and it never leaves your AS | Part 1 |
| AS path prepending | announcing a route with your own AS repeated, so that others see a longer, worse path | Part 1 |
| Standby tunnel | the tunnel that keeps its session and routes but is not preferred | Part 1 |
| Updown hook | a script strongSwan runs when a child SA comes up or goes down | Part 2 |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check cloud-hybrid-dc-vpn-failover
```

## Security lens

- **The hook runs as root.** Task 2 keeps charon root so the updown script can change interfaces. Keep the script owned by root and not writable by anyone else (`ls -l /etc/swanctl/tunnel-updown.sh`), as anything in it runs with full rights on every tunnel event.
- **Short timers turn loss into failover.** With a 9 s hold time, a flood of traffic on one Internet path can drop a session and push everything onto the other path. Watch for flapping in `vtysh -c "show bgp neighbors 169.254.10.1"` (the "Last reset" line and the counts of established and dropped sessions), and lengthen the timers if the paths are noisy.
- **A standby tunnel is still an open door.** Tunnel 2 carries nothing in normal times but accepts traffic at once: keep the same filtering on both tunnel interfaces, so a failover doesn't change what is allowed.
- **Route maps filter nothing here.** `TUNNEL2-IN` only lowers preference; the cloud could still send any prefix. Add a prefix list so `onprem1` accepts only `10.20.0.0/16` from either tunnel.

## Further consideration

1. With ECMP over both tunnels instead of active and standby, half the flows would have been lost during the silence instead of all. Which is better for an application with long-lived TCP connections, and what does your firewall's state table decide for you?
2. Azure's VPN gateways use fixed 60 s and 180 s timers. Designing for Azure, what would you put in front of the VPN to fail over faster, and what would a backup private circuit change?

## Reference

- AWS: [Tunnel options for your Site-to-Site VPN connection](https://docs.aws.amazon.com/vpn/latest/s2svpn/VPNTunnels.html): two tunnels, each with its own public address; [VpnTunnelOptionsSpecification](https://docs.aws.amazon.com/AWSEC2/latest/APIReference/API_VpnTunnelOptionsSpecification.html): DPD timeout (30 s or more, default 30), DPD timeout action (`clear`, `none`, `restart`; default `clear`), startup action; [Tunnel initiation options](https://docs.aws.amazon.com/vpn/latest/s2svpn/initiate-vpn-tunnels.html): what the DPD timeout action does; [Route priority](https://docs.aws.amazon.com/vpn/latest/s2svpn/vpn-route-priority.html): AS path prepending and local preference to prefer one tunnel.
- AWS networking team (in Korean): [AWS Site-to-Site VPN 무중단 운영의 정석](https://aws.amazon.com/ko/blogs/tech/aws-s2s-vpn-zero-downtime-operation/) (July 2026): default hold time 30 s (keepalive 10 s), a lower value from the customer's router is used, no BFD on site-to-site VPN, BFD on Direct Connect.
- Microsoft: [Azure VPN Gateway FAQ](https://learn.microsoft.com/en-us/azure/vpn-gateway/vpn-gateway-vpn-faq): DPD timeout, no BFD for site-to-site connections, BGP keepalive 60 s and hold 180 s.
- Google Cloud: [Manage BGP timers](https://docs.cloud.google.com/network-connectivity/docs/router/how-to/managing-bgp-timers); [BFD overview](https://docs.cloud.google.com/network-connectivity/docs/router/concepts/bfd): not on HA VPN tunnels.
- strongSwan: [swanctl.conf](https://docs.strongswan.org/docs/latest/swanctl/swanctlConf.html) (`dpd_delay`, `dpd_action`, `keyingtries`, `updown`, `start_action`); [strongswan.conf](https://docs.strongswan.org/docs/latest/config/strongswanConf.html) (`charon.user`, `retransmit_*`); [Retransmission](https://docs.strongswan.org/docs/latest/config/retransmission.html).
- FRRouting: [BGP](https://docs.frrouting.org/en/latest/bgp.html) (`neighbor ... timers`, `bgp fast-external-failover`, route maps).
- [RFC 7296 §2.4](https://www.rfc-editor.org/rfc/rfc7296.html#section-2.4) (IKEv2 liveness checks); [RFC 3706](https://www.rfc-editor.org/rfc/rfc3706.html) (dead peer detection for IKEv1); [RFC 4271 §4.2 and §4.4](https://www.rfc-editor.org/rfc/rfc4271.html#section-4.2) (hold time, keepalives); [RFC 5880](https://www.rfc-editor.org/rfc/rfc5880.html) (BFD).
- [RFC 3706 §1 and §5.5](https://www.rfc-editor.org/rfc/rfc3706.html#section-1): the black hole DPD addresses (Introduction), why regular heartbeats proved infeasible, the idle period (Concepts); [RFC 4271 §4.2, §4.4, §5.1.5 and §10](https://www.rfc-editor.org/rfc/rfc4271.html#section-10): hold time zero or at least 3 s, no keepalives with zero, local preference never sent to external peers, suggested hold time 90 s (Parts 1 and 3); [RFC 5880 §1](https://www.rfc-editor.org/rfc/rfc5880.html#section-1): Hello-based detection no better than a second (Part 3).
