# SD-WAN troubleshooting: four tickets, one per layer

## Introduction

**What this lab is.** This lab is the six-site software-defined wide area network (SD-WAN) you toured in this module's network
lab, run by the same controller `ctl`, with four faults hidden in it, one in each layer. An SD-WAN stacks
layers: the underlay lines, the tunnels and routes over them, the policy that picks a path per
application, and the firewall on each edge. A symptom shows at the top, and the work is placing it in the
right layer before changing anything.

**Where it came from.** The reading `wan-reading-sd-wan` tells where SD-WAN came from, and
`sdwan-reading-mef` where the standard this module's words come from. The method here is older and not
specific to SD-WAN: working bottom-up, layer by layer, and comparing a failing system with a baseline,
both from Amir Ranjbar's guide to structured troubleshooting, which "One layer per ticket, and how to tell
which" introduces.

**Where this lab fits.** This is the last lab of Designing and running an SD-WAN, and of the SD-WAN and
Secure Access Service Edge (SASE) area. It follows `sdwan-network` and `sdwan-dual-edge`, and uses the
method of `wan-overlay-troubleshooting` on the whole network.

## Before you start

You need:

- `sdwan-network`: what each part of this network does when it is healthy. Each edge joins a site's local
  area network (LAN) to the wide area network (WAN) and runs Border Gateway Protocol (BGP) over its
  WireGuard tunnels, one Autonomous System (AS) per site.
- `wan-overlay-troubleshooting`: the method of working through the underlay, the tunnels, the routes and the
  segments, in that order.
- `wan-sd-wan-by-hand`: packet marks and per-class routing tables.

The controller's agent on each edge also loads the company's policy into nftables, Linux's packet filter:
the application classes, local breakout to the Software as a Service (SaaS) app with network address
translation (NAT), and the edge's own firewall on its underlay ports.

## Scenario

The company has six sites in two regions: region A is head office `hq` (its hub), `br1` and `br2`;
region B is the hub `hub2`, `br3` (behind a home router) and `br4`. Three transports: the private WAN
`mpls`, broadband `inet`, and a mobile Long-Term Evolution (LTE) backup `lte` at `hq`, `hub2`, `br2` and `br4`. Four tickets came in
this morning.

| Ticket | From | Says |
|---|---|---|
| 1 | the network operations center | "Since branch 2's LTE backup was installed last week, the controller has never shown a handshake on its LTE tunnels. If the private line and the broadband fail together, branch 2 is offline." |
| 2 | the office manager at branch 4 | "The edge box broke yesterday and the installer swapped it for a new one last night. The lights are on, but we reach nothing at all." |
| 3 | staff at branch 1 | "Calls to head office break up whenever someone runs a big upload. IT told us voice always stays on the private line." |
| 4 | the security team | "Our check from outside found a web page answering on branch 2's broadband address, port 8080: the printer's status page." |

The mobile operator's hand-off sheet for branch 2's LTE line, the one the installer had:

| Line | Edge port | Edge address | Gateway (operator side) |
|---|---|---|---|
| branch 2 LTE | `br2` `eth5` | `192.0.2.10`, a /30 (`192.0.2.8/30`) | `192.0.2.9` |

| Site | Edge | AS | LAN | Transports |
|---|---|---|---|---|
| head office (hub, region A) | `hq` | 65100 | `10.0.0.0/24` (`srv` .10) | mpls, inet, lte |
| region B hub | `hub2` | 65200 | — | mpls, inet, lte |
| branch 1 | `br1` | 65101 | `10.1.0.0/24` (`pc1` .10, on a call to `srv`) | mpls, inet |
| branch 2 | `br2` | 65102 | `10.2.0.0/24` (`pc2` .10, also the printer) | mpls, inet, lte |
| branch 3 | `br3` (behind `nat3`) | 65103 | `10.3.0.0/24` (`pc3` .10) | inet |
| branch 4 | `br4` (the new box) | 65104 | `10.4.0.0/24` (`pc4` .10) | mpls, inet, lte |

`mpls`, `inet`, `lte`, `nat3` and `saas` belong to the providers, the branch's home router and the SaaS
company: they are not where the faults are. Fix each fault where it is, so that the network stays what the
intent says, and don't weaken a check to make a symptom go away.

## Concepts for this lab

### One layer per ticket, and how to tell which

Every SD-WAN fault sits in one layer, and each layer depends on the one under it. Place a ticket before
you change anything:

| Layer | What it is here | The question | First evidence |
|---|---|---|---|
| Underlay | the edges' ports on `mpls`, `inet`, `lte` and their routes | Do the two edges' transport addresses reach each other? | `ping` the operator's gateway, `ip -br addr`, `ip route get <peer's address>` |
| Overlay | WireGuard tunnels and BGP over them, built by the controller | Has each tunnel had a recent handshake, and does BGP learn routes over it? | `sdwan-ctl status`, `wg show`, `show bgp summary` |
| Policy | the application classes: marks, per-transport tables | Which class did this flow get, and which transport does that class prefer? | `conntrack -L` (the mark), the class counters, `sdwan-ctl render <site>` |
| Security | the edge's firewall on its underlay ports, and breakout's source NAT | What may come in from a transport, and what leaves with the edge's address? | `nft list ruleset` against `/run/sdwan/*.nft` |

Working from the bottom has a reason and a cost. A layer can only be judged once the layers under it are
known to work: a routing session can't run over a tunnel that carries no packets, and a class can't steer a
flow onto a transport that has no route. So a failing check at the top tells you little until the bottom is
confirmed.

Amir Ranjbar's guide to structured troubleshooting describes the bottom-up approach as working layer by
layer toward the application, and names its drawback: in large networks it can be a time-consuming process
([Ranjbar's guide, on InformIT](https://www.informit.com/articles/article.aspx?p=2273070&seqNum=2)). Here
the ticket narrows the scope for you: one site, one symptom.

The same guide describes a second method this lab leans on, comparing a failing system with a working one
or with a baseline. Its warning applies here too: the method may lead to a working situation without
revealing the root cause, so you may not be sure whether you implemented a solution or a workaround. The
healthy outputs below are such a baseline; the explanation for each ticket is still yours to write.

### What the controller writes, and what it doesn't

The controller renders everything the edges run above the underlay: tunnels, BGP, classes, breakout, the
firewall. The agent writes what it loaded to `/run/sdwan/` (`sdwan_policy.nft`, `sdwan_fw.nft`,
`sdwan_nat.nft`, the tunnels' `*.conf`), so you can compare the live state with it. These rules of the
lab controller's design (written for this lab; products have their own) tell you where to look for what:

| What | The controller's rule | So look |
|---|---|---|
| The underlay | It never writes it. Interface addresses and the routes toward each provider are the edge's own configuration, set when it was installed. | in the configuration of FRRouting (FRR), the edge's routing software, or with the provider |
| The intent | Edits to `/etc/sdwan/intent.yaml` reach no edge until `sdwan-ctl publish`; each publish is a new version. | at `sdwan-ctl render <site>` (the file now) and `sdwan-ctl status` (the version each edge runs) |
| Keys | An edge's first WireGuard public key is registered when it enrolls with a one-time token. A later, different key from an enrolled edge is logged and held, not handed to the peers, until a person runs `sdwan-ctl accept-key <site>`. | at `sdwan-ctl keys` (registered and held) and `sdwan-ctl log`, next to `wg show` at both ends |
| The edge's tables | The agent loads an nftables table again only when what the controller rendered for it changes. | at the live ruleset against `/run/sdwan/*.nft` |
| A controller outage | The edges keep the last version they applied (`sdwan-network`, Part 7). | at `sdwan-agent status` on the edge |

### How a class reaches a transport

On each edge, the first packet of a flow is matched against the classes in order; a match sets the flow's
connection mark (`ct mark`), and every later packet of the flow gets that mark (`meta mark`). An `ip rule`
sends each mark to the table of the class's transport (`fwmark 0x1 lookup 201` for voice on `mpls`). The
agent fills those tables every second with BGP's routes, keeping only the next hops over that transport. A
flow no class matches has mark 0 and takes BGP's routes over every transport, shared by Equal-Cost
Multipath (ECMP). The counters in `table inet sdwan_policy` count each class's packets per transport as
they leave.

| Question | Where | Command |
|---|---|---|
| Is every edge on the latest version, with handshakes? | `ctl` | `sdwan-ctl status` |
| What should this edge run? | `ctl` | `sdwan-ctl render br2` |
| Which keys are registered, which are held? | `ctl` | `sdwan-ctl keys`, `sdwan-ctl log` |
| What did the agent do? | edges | `sdwan-agent status` |
| What does the tunnel see? | edges | `wg show` (public key, endpoint, latest handshake) |
| Which mark does a flow carry? | edges | `conntrack -L -p udp --dport 4000` |
| Which transport did a class use? | edges | `nft list table inet sdwan_policy` (counters) |
| What may come in? | edges | `nft list ruleset`, `cat /run/sdwan/sdwan_fw.nft` |

## How to work a ticket

```mermaid
flowchart TD
  A["Which layer does the<br/>symptom point to?"] --> B["Underlay: can the edge reach<br/>the operator's gateway?"]
  B -->|no| B1["the edge's port: address,<br/>mask, route; then the provider"]
  B -->|yes| C["Overlay: handshakes and<br/>BGP over each tunnel?"]
  C -->|no| C1["keys at both ends,<br/>endpoints, the controller's log"]
  C -->|yes| D["Policy: the flow's mark,<br/>the class it should match?"]
  D -->|wrong| D1["what the class matches,<br/>in the published intent"]
  D -->|right| E["Security: what the firewall<br/>lets in or NATs out?"]
  E -->|differs| E1["live ruleset against<br/>what the agent loaded"]
```

### What healthy output looks like

These are real outputs from `sdwan-network`, the same company with nothing broken. On `ctl`, every edge
calls in, runs version 1 and has a handshake on each tunnel it should have:

```text
$ sdwan-ctl status
published version: 1
site   key             runs  last call  tunnels with a handshake in the last 3 minutes
br1    csRn5PEScfZw       1    4 s ago  gui-hq wgi-br2 wgi-hq wgm-br2 wgm-hq
br2    I1Bpwsa+hrBu       1    4 s ago  gui-hq wgi-br1 wgi-hq wgl-hq wgm-br1 wgm-hq
br3    4rjA8gl3fyjD       1    3 s ago  wgi-br4 wgi-hub2
br4    TLN2uXCMBkFv       1    3 s ago  wgi-br3 wgi-hub2 wgl-hub2 wgm-hub2
hq     cVFRMmc4T+Pn       1    3 s ago  gui-br1 gui-br2 wgi-br1 wgi-br2 wgi-hub2 wgl-br2 wgl-hub2 wgm-br1 wgm-br2 wgm-hub2
hub2   qw8Gwx2lnCOF       1    3 s ago  wgi-br3 wgi-br4 wgi-hq wgl-br4 wgl-hq wgm-br4 wgm-hq
```

On `br1`, the call to head office carries mark 1 (voice), and the voice counters grow on the private WAN:

```text
$ conntrack -L -p udp --dport 4000
udp  17 119 src=10.1.0.10 dst=10.0.0.10 sport=4000 dport=4000 src=10.0.0.10 dst=10.1.0.10 sport=4000 dport=4000 [ASSURED] mark=1 use=1

$ nft list table inet sdwan_policy
	counter voice_mpls {
		comment "voice packets sent over mpls"
		packets 2439 bytes 487800
	}
```

Change one thing at a time and test again from the user's side.

## Part 1: Ticket 1, branch 2's LTE backup

Start where the ticket points, then work up from the bottom on `br2`.

```bash on:ctl
sdwan-ctl status
sdwan-ctl render br2
```

```bash on:br2
wg show wgl-hq
ip -br addr
ping -c2 -W1 192.0.2.9
ip route get 192.0.2.2
```

```frr on:br2
show running-config
show ip route 192.0.2.0/24
```

```show
title: What a tunnel over LTE needs from the underlay
text: Step through a healthy start of br2's LTE tunnel to hq, from the bottom up.
simplifies: One tunnel is shown; br2 has one per peer and transport. Timers are left out.
simulate:
  - caption: br2 has an address in the operator's /30 and reaches the operator's gateway 192.0.2.9 on eth5.
    send:
      - {from: br2, to: lte, label: "ping .9", color: "#2b8a3e"}
    ports: {br2:eth5: {text: "in 192.0.2.8/30", tone: info}}
  - caption: BGP tries to open its session over wgl-hq every 5 seconds. That gives WireGuard something to send, so it starts a handshake to hq's LTE address, 192.0.2.2, port 53002.
    send:
      - {path: [br2, lte, hq], label: "handshake", color: "#e8590c"}
  - caption: hq answers, the tunnel is up, and BGP comes up inside it. Its routes arrive with local preference 50, kept for when nothing better is left.
    send:
      - {path: [hq, lte, br2], label: "response", color: "#e8590c"}
```

**Predict.** If `br2` can't reach `192.0.2.9`, which of the steps above never happens, and what would
`wg show wgl-hq` on `br2` show for `latest handshake`?

**Task 1.** Make `br2`'s LTE line carry its tunnels, as the operator's hand-off says.

## Part 2: Ticket 2, the new box at branch 4

Ask both ends of one tunnel, then the controller.

```bash on:br4
sdwan-agent status
wg show wgm-hub2
```

```bash on:hub2
wg show wgm-br4
```

```bash on:ctl
sdwan-ctl status
sdwan-ctl log
sdwan-ctl keys
```

```show
title: How an edge's key reaches its peers
text: Step through a healthy edge's key, from the edge to the controller to every tunnel peer.
scene:
  type: ladder
  parties: [{br4: sdwan-agent on br4}, {ctl: sdwan-ctl on ctl}, {hub2: sdwan-agent on hub2}]
  from: "sdwan-ctl and sdwan-agent as written for sdwan-network, Dec 24"
simplifies: TLS and the 5-second polling are left out; hub2 stands for every peer of br4.
simulate:
  - caption: Every 5 seconds br4's agent reports its public key, authenticated with its device secret. The private half never leaves br4.
    send: [{from: br4, to: ctl, label: "POST /v1/report (public key)"}]
  - caption: The controller compares it with the key it registered for br4 (sdwan-ctl keys) and answers.
    send: [{from: ctl, to: br4, label: "ok"}]
    mark: {ctl: "keys.json"}
  - caption: hub2 fetches its configuration. Its tunnel to br4 carries the key registered for br4.
    send: [{from: hub2, to: ctl, label: "GET /v1/config"}, {from: ctl, to: hub2, label: "peer key for br4"}]
  - caption: A WireGuard peer answers a handshake only from a public key it has as a peer (the WireGuard whitepaper). br4's key is hub2's peer key, so hub2 answers and the tunnel is up.
    send: [{from: br4, to: hub2, label: "handshake initiation"}, {from: hub2, to: br4, label: "handshake response"}]
```

**Predict.** Each end of a tunnel names the other by its public key. If `hub2`'s peer key for `br4` were
not `br4`'s own, what would `latest handshake` show on each end, and which of the controller's records
would tell you which key is right?

**Task 2.** Get branch 4 working again with its new box, without turning off the controller's check on
key changes.

## Part 3: Ticket 3, calls from branch 1

`pc1`'s phone is on a call to `srv` all day: User Datagram Protocol (UDP) port 4000 to port 4000. Find that flow on `br1`, read its
mark, and see which transports its packets leave on.

```bash on:pc1
call-stats
```

```bash on:br1
conntrack -L -p udp --dport 4000
nft list table inet sdwan_policy
ip rule
ip route show table 201
```

```bash on:ctl
sdwan-ctl render br1
cat /etc/sdwan/intent.yaml
```

```show
title: From a call's first packet to the private line
text: Step through how a healthy edge classifies one call and keeps it on the transport its class prefers.
simplifies: The reply's way back through hq's own classes is left out.
simulate:
  - caption: The call's first packet arrives on br1's LAN port. nftables checks the classes in order; the voice class matches it and sets the flow's connection mark to 1.
    send:
      - {from: pc1, to: br1, label: "udp → :4000", color: "#e8590c"}
    ports: {br1:eth1: {text: "ct mark 1", tone: info}}
  - caption: Every packet of the flow gets mark 1, and ip rule sends mark 1 to table 201, which holds BGP's routes over the private WAN only.
    send:
      - {path: [br1, mpls, hq], label: "voice", color: "#e8590c"}
  - caption: A flow no class matches keeps mark 0 and takes BGP's routes over both transports, like any other traffic.
    send:
      - {path: [br1, inet, hq], label: "unmarked", color: "#868e96"}
```

**Predict.** The mark decides the table. If the call were in no class, which counters in
`table inet sdwan_policy` would stay at zero? If it were in some other class, which would grow? In both
cases, where would you look next: at the edge, or at the controller?

**Task 3.** Make branch 1's calls stay on the private line, as the policy promises.

## Part 4: Ticket 4, the printer page from outside

Reproduce it from outside first: `saas` is on the Internet. Then read everything `br2` does with
packets from its underlay ports, and compare it with what the controller rendered.

```bash on:saas
curl -s -m3 http://203.0.113.6:8080/
```

```bash on:br2
nft list ruleset
cat /run/sdwan/sdwan_fw.nft
cat /run/sdwan/sdwan_nat.nft
```

```bash on:pc2
curl -s -m3 http://198.51.100.14/
```

```show
title: What br2's firewall lets in from the broadband
text: "Step through a healthy br2: a connection from outside, and the reply to a branch user's own connection."
simplifies: Only br2's broadband port is shown; its other underlay ports are treated the same.
simulate:
  - caption: A new connection from the Internet to br2's broadband address, port 8080. Nothing on br2 forwards it, so it is for br2 itself, and underlay_in drops it.
    send:
      - {path: [saas, inet, br2], label: "→ :8080", color: "#c2255c", drop: "underlay_in drop"}
  - caption: pc2 opens the SaaS app. Breakout sends it straight out of eth3 with br2's own address (source NAT).
    send:
      - {path: [pc2, br2, inet, saas], label: "→ saas:80", color: "#2b8a3e"}
  - caption: The reply belongs to a connection br2 already tracks (ct state established), so the firewall lets it in, and NAT gives it back to pc2.
    send:
      - {path: [saas, inet, br2, pc2], label: "reply", color: "#2b8a3e"}
```

**Predict.** For a connection from the Internet to reach `pc2`, two things must exist on `br2`. What are
they, and in which tables would each one be?

**Task 4.** Close the way in from the Internet to the printer page, while `pc2` still reaches the SaaS app
straight out of the branch's broadband.

**Close the tickets:** for each, write one sentence for the user and one for IT: what was wrong, on which
device, which layer, and how you'd notice such a change before a user does.

## Implementation notes

- The edges' underlay (interfaces, routes toward each provider) is FRR configuration; type it with vtysh.
  The agent keeps it as it is when it reloads FRR with the controller's BGP.
- A change to `/etc/sdwan/intent.yaml` on `ctl` takes effect after `sdwan-ctl publish`; the edges fetch
  it within 5 seconds. `sdwan-ctl render <site>` shows what an edge will get before you publish.
- The agent loads an nftables table again only when what the controller rendered for it changes; a rule
  typed by hand stays until then. `nft -f /run/sdwan/<table>.nft` loads the agent's version again.
- A connection keeps the mark its first classified packet got (`ct mark 0` guards each class's rule), even
  after the classes change. `conntrack -D -p udp --dport 4000` on the edge removes it, and the call's next
  packet starts a new connection that is classified again.
- The lab's iperf3 server on `srv` refuses tests faster than 50 Mbit/s: use `iperf3 -c 10.0.0.10 -b 20M`.

## Summary

- An SD-WAN fault sits in one layer: underlay, overlay, policy or security. Place the symptom in a layer
  before you change anything.
- Each layer depends on the one under it, so a failing check higher up says little until the layers below
  are known to work.
- Healthy output is a baseline to compare with. A comparison can restore service without explaining the
  cause, so the explanation is still yours to write.
- The controller renders everything above the underlay, and each edge writes down what it loaded. What
  should run and what does run can therefore be compared.
- Change one thing at a time, and test again from the user's side.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Underlay | The edges' ports on the providers' networks and the routes toward them | One layer per ticket, and how to tell which |
| Overlay | The WireGuard tunnels and BGP over them | One layer per ticket, and how to tell which |
| Policy layer | The application classes: marks and per-transport routing tables | One layer per ticket, and how to tell which |
| Bottom-up approach | Working layer by layer from the underlay toward the application | One layer per ticket, and how to tell which |
| Baseline | Output from a working system, kept to compare a failing one with | One layer per ticket, and how to tell which |
| Rendered configuration | What the controller generates for one edge from the intent | What the controller writes, and what it doesn't |
| Connection mark | The number that ties every packet of a flow to its class | How a class reaches a transport |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check sdwan-troubleshooting
```

## Security lens

- A key change on an enrolled edge is a security event, whatever the reason for it. Before a person
  accepts one, confirm out of band (the installer, the box's own `wg show`) that the key belongs to the box
  you expect.
- Anything typed on an edge by hand is invisible to the controller: it is never reviewed and never rolled
  back. A daily comparison of every edge's live ruleset with what the controller rendered finds such a
  change before an outside scan does.
- Local breakout makes every branch an Internet edge. Its firewall has to be as carefully reviewed as head
  office's, and remote access for a vendor belongs on a controlled path (a virtual private network (VPN), a zero trust access
  service), never a port forward.

## Further consideration

1. Ticket 1 could only be seen on the controller's dashboard. How would you test a backup transport on
   purpose, regularly, without waiting for the other two to fail?
2. Suppose a controller handed every new key an enrolled edge reported straight to its peers. What would
   an attacker need, besides a copied device secret, to receive that branch's traffic?
3. Which ticket would `sdwan-ctl status` alone have shown, and which needed evidence from an edge?

## Reference

- Amir Ranjbar, *Troubleshooting and Maintaining Cisco IP Networks Foundation Learning Guide*, excerpt ["Troubleshooting Methods for Cisco IP Networks"](https://www.informit.com/articles/article.aspx?p=2273070&seqNum=2) (InformIT, January 2015): the bottom-up and compare-configurations approaches, their benefits and drawbacks (Concepts)
- [wg(8)](https://man7.org/linux/man-pages/man8/wg.8.html): `show`, public key, `latest handshake`, peers identified by public key (Parts 1, 2)
- [WireGuard protocol](https://www.wireguard.com/protocol/): handshake initiation and response (Parts 1, 2)
- [WireGuard whitepaper](https://www.wireguard.com/papers/wireguard.pdf) (Donenfeld, NDSS 2017): handshakes start when there is a packet to send; a responder accepts only its peers' static keys (Parts 1, 2)
- [FRR BGP](https://docs.frrouting.org/en/latest/bgp.html): `neighbor timers`, `route-map`, `set local-preference` (Part 1)
- [ip-rule(8)](https://man7.org/linux/man-pages/man8/ip-rule.8.html): `fwmark`, `lookup` (Part 3)
- [nftables wiki: setting packet connection tracking metainformation](https://wiki.nftables.org/wiki-nftables/index.php/Setting_packet_connection_tracking_metainformation): `ct mark set`, `meta mark set ct mark` (Part 3)
- [conntrack(8)](https://man7.org/linux/man-pages/man8/conntrack.8.html): `-L`, the `mark=` field (Part 3)
- [nftables wiki: Performing Network Address Translation (NAT)](https://wiki.nftables.org/wiki-nftables/index.php/Performing_Network_Address_Translation_(NAT)): `dnat`, `masquerade` (Part 4)
- [nftables wiki: Matching connection tracking stateful metainformation](https://wiki.nftables.org/wiki-nftables/index.php/Matching_connection_tracking_stateful_metainformation): `ct state established,related` (Part 4)
- [RFC 3550](https://www.rfc-editor.org/rfc/rfc3550.html): Real-time Transport Protocol (RTP), the voice media carried over UDP (Part 3)
- MEF 70.2, [*SD-WAN Service Attributes and Service Framework*](https://www.mplify.net/resources/mef-70-2-sd-wan-service-attributes-and-service-framework/): the UCS End Point Backup and Breakout attributes, policies per application flow (`sdwan-reading-mef`)
- The lab's `sdwan-ctl` and `sdwan-agent`: key registration, publishing, the classes' order, the files in `/run/sdwan/` (Parts 2, 3, 4)
