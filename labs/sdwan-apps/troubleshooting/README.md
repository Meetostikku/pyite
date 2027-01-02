# SD-WAN application steering troubleshooting

## Introduction

**What the module built.** `apps-primer` described how a Software-Defined Wide Area Network (SD-WAN) edge
tells applications apart, and `apps-reading-breakout` where their traffic leaves the branch. The `apps-steer`
series then built it on one branch edge, `br1`: classes by mark, by the addresses a resolver hands out and
by server name, a routing table per class, local breakout, an exit per app and flow records to check it all.

**What this lab does.** It hands you that network after a month in service, and three tickets about it.
The skill is finding, for one flow at a time, which step of what you built gave the wrong
answer. The concepts section gives a method for asking, in order, and each Part works one ticket.

**Where this lab fits.** It is the last lab of `sdwan-apps`, after `apps-steer-flows`. The next module of the
SD-WAN and Secure Access Service Edge (SASE) area is `sase-sse`.

## Before you start

- The `apps-steer` series: classes and connection marks, sets that hold addresses, a routing table per class, and
  breakout. This lab is that series' network after its last lab, in service for a month, with three faults hidden in it.
- `apps-primer` and `apps-reading-breakout` help with the why: how an edge recognizes an application, and what a
  branch needs when traffic leaves there.

## Scenario

Branch 1's edge, `br1`, steers by application. Voice (marked Expedited Forwarding (EF) on the phones'
segment) takes the tunnel over the private Wide Area Network (WAN).

The Software as a Service (SaaS) apps are
recognized by the addresses `br1`'s resolver hands out (one set) or by the Transport Layer Security
(TLS) server name the classifier `ids` reads (set `sni_v4`), and leave the branch directly, with Network
Address Translation (NAT), unless `saas-pick` measures that head office is the better exit for one of them.
Everything else goes through head office, where the company's web filter is.

Last weekend a change ticket "tidied up" the branch. Three tickets came in on Monday:

| Ticket | From | Says |
|---|---|---|
| 1 | the video team | "Video calls from branch 1 have been laggy since the weekend. Is the branch still using its own broadband for the video app?" |
| 2 | the payroll clerk at branch 1 | "After the change, nobody here can reach the payroll app. It just spins. Video and documents work." |
| 3 | the security team | "The SaaS works, but our web filter at head office has stopped seeing the branch's visits to news sites. Something is going around inspection." |

| Name | Address | Should leave by |
|---|---|---|
| `video.example` | `192.0.2.10` | `br1`'s broadband (SaaS), `203.0.113.2` |
| `payroll.example` | `192.0.2.18` | `br1`'s broadband (SaaS), `203.0.113.2` |
| `docs.example` | `192.0.2.26` | `br1`'s broadband (SaaS), `203.0.113.2` |
| `news.example` | `192.0.2.53` | head office, `198.51.100.2` |

Each site's page says which address it saw the request come from, so `curl -sk https://<name>/` on `pc1`
tells you at once which way a request left. The providers (`mpls`, `inet`), `hq` and the sites aren't where the
faults are. Fix each fault where it is, so that `br1` does what the table above says.

## Concepts for this lab

### One flow, four questions

Every steering fault in this series is the answer to one of four questions about a flow. Ask them in order,
for one flow at a time, because each depends on the one before:

1. **Which class did it get?** Its conntrack entry's mark: `conntrack -L -d <address>` ends in `mark=0`
   (default), `mark=16` (voice) or `mark=32` (SaaS). If the class is wrong, ask what classified it: which
   rule in `nft list chain inet steer classify`, and for a set, how the address got into the set
   (`nft list table inet steer`, `cat /var/log/dns-sets.log`, `sni-learn status` on `ids`).
2. **Which table does the class use?** `ip rule show`: mark `0x10` → table 100, `0x20` → table 200.
3. **What does that table say for this address?** `ip route get <address> from 10.1.0.10 iif eth1 mark 0x20`.
   A `/32` in table 200 is a per-app pick, and `saas-pick status` says why it was made.
4. **Does the exit have what it needs?** A broken-out flow needs NAT on the way out, and its replies need to
   be let in. In a conntrack entry, the second half is the reply as it will arrive: a NATed flow's reply goes
   to `dst=203.0.113.2`, one that wasn't NATed to `dst=10.1.0.10`, which nobody on the Internet can reach.

### Who wrote it?

Each piece of state on `br1` has one author. Knowing it tells you where to fix a fault:

| State | Written by | Its configuration |
|---|---|---|
| the set the resolver fills | `dns-sets`, from dnsmasq's answers | `/etc/dns-sets.conf` |
| `sni_v4` | `sni-sets`, from `ids`'s `sni-learn` | `/etc/sni-sets.conf` on `br1`; `/etc/suricata/rules/steer.rules` on `ids` |
| `/32` routes in table 200 | `saas-pick` | `/etc/saas-pick.conf` |
| table 200's default, NAT, inbound policy | typed (the series' tasks) | `ip route`, `nft list table ip breakout`, `nft list table inet edge` |

`saas-pick` writes its routes again every two seconds, from what it measures and from `/etc/saas-pick.conf`.

### What healthy output looks like

These are real outputs from the `apps-steer` series with everything working. `saas-pick` measures both exits and keeps each app on the first good one in its list:

```text
video.example 192.0.2.10 (limit 20 ms): direct 0.2 ms, hq 1.5 ms -> direct
payroll.example 192.0.2.18 (limit 200 ms): direct 0.2 ms, hq 1.1 ms -> direct
```

and the pages say:

```text
video.example: hello, seen from 203.0.113.2
payroll.example: hello, seen from 203.0.113.2
news.example: hello, seen from 198.51.100.2
docs.example: hello, seen from 203.0.113.2
```

## How to work a ticket

```mermaid
flowchart TD
  A["Which address did the<br/>site see? (curl on pc1)"] --> B["Which class?<br/>conntrack mark"]
  B -->|wrong class| B1["classify rules, sets:<br/>how did the address get in?"]
  B -->|right class| C["Which table, which route?<br/>ip rule, ip route get … mark"]
  C -->|a /32 you didn't expect| C1["saas-pick status,<br/>/etc/saas-pick.conf"]
  C -->|right exit| D["Does the exit work?<br/>NAT in conntrack, inbound policy"]
```

```show
title: Following one flow through br1
text: Step through the four questions for one request from pc1.
simulate:
  - caption: pc1 opens a SaaS app. The first question is which class its flow got, and why.
    send:
      - {from: pc1, to: br1, label: "SYN", color: "#1971c2"}
    ports: {br1:eth1: {text: "1 · class?", tone: info}}
  - caption: The class names a table, and the table, perhaps a /32 in it, names the exit.
    ports: {br1:eth3: {text: "2–3 · table, route?", tone: info}}
  - caption: At the exit, the source must be rewritten and the reply let back in. The site's page says which address it saw.
    send:
      - {path: [br1, inet, video], label: "request", color: "#1971c2"}
      - {path: [video, inet, br1, pc1], label: "reply", color: "#2b8a3e", at: 1}
    ports: {br1:eth3: {text: "4 · NAT, inbound?", tone: info}}
```

Change one thing at a time, then test again from `pc1`. Clean up what a fault already did: a set entry it
added, a flow that kept its old class.

## Part 1: Ticket 1, the video app

The video team asks a precise question: which exit does the video app use? Start where the answer shows, then
follow the flow.

```bash on:pc1
curl -sk https://video.example/
```

```bash on:br1
conntrack -L -p tcp -d 192.0.2.10 --dport 443
ip route get 192.0.2.10 from 10.1.0.10 iif eth1 mark 0x20
saas-pick status
```

```show
title: A per-app pick on top of the class
text: Step through how a SaaS flow's exit is decided once it has its class.
simulate:
  - caption: The flow is classified (ct mark 0x20) and ip rule sends it to table 200.
    ports: {br1:eth1: {text: "mark 0x20 → table 200", tone: info}}
  - caption: Table 200's default is the breakout. A /32 for the app's address, if there is one, is more specific and wins.
    ports: {br1:eth3: {text: "default: breakout", tone: info}}
  - caption: saas-pick writes those /32 routes from what it measures and from its list of exits per app, the preferred one first.
    send:
      - {path: [pc1, br1, mpls, hq, inet, video], label: "via hq?", color: "#e8590c"}
```

**Predict.** If the route in table 200 came from `saas-pick`, what happens when you delete it by hand?

**Task 1.** Make the video app leave the branch directly again, the way the design says, and keep it that
way.

## Part 2: Ticket 2, the payroll app

Video and documents work, so the breakout itself does. Compare a flow that works with one that doesn't.

```bash on:pc1
curl -sk -m 5 https://payroll.example/; echo "exit $?"
curl -sk -m 5 --resolve docs.example:443:192.0.2.26 https://docs.example/
```

```bash on:br1
conntrack -L -p tcp -d 192.0.2.18 --dport 443
conntrack -L -p tcp -d 192.0.2.26 --dport 443
nft list table ip breakout
```

```show
title: What leaves the broadband, and what comes back
text: Step through a broken-out request and its reply.
simulate:
  - caption: A broken-out request leaves eth3. Its conntrack entry's first half is the request as pc1 sent it.
    send:
      - {path: [pc1, br1, inet, payroll], label: "request", color: "#1971c2"}
  - caption: The site answers the source address it saw. The entry's second half is that reply, as br1 expects it to arrive.
    send:
      - {path: [payroll, inet, br1, pc1], label: "reply", color: "#2b8a3e"}
  - caption: Compare the two halves for a flow that works and one that doesn't. Each address in them says where a packet can go next.
    ports: {br1:eth3: {text: "request · reply?", tone: info}}
```

**Predict.** `saas-pick status` says payroll's direct exit is fine. Can both that and the ticket be true?

**Task 2.** Make the payroll app work from the branch again, without changing how it is classified.

## Part 3: Ticket 3, around the web filter

The news site should go through head office. Check what it does, then why.

```bash on:pc1
curl -sk https://news.example/
```

```bash on:br1
conntrack -L -p tcp -d 192.0.2.53 --dport 443
nft list table inet steer
tail /var/log/dns-sets.log
```

```show
title: How an address gets into the SaaS class
text: Step through the two ways an address enters a set, and what follows from it.
simulate:
  - caption: A name pc1 looks up through br1 is checked against the list in /etc/dns-sets.conf. If it matches, its address goes into the DNS set.
    send:
      - {path: [pc1, br1, inet, web], label: "A? name", color: "#1971c2"}
    ports: {br1:eth1: {text: "DNS set += ?", tone: warn}}
  - caption: A server name ids names in a rule's alert goes into sni_v4.
    send:
      - {from: ids, to: br1, label: "add sni_v4 …", color: "#1971c2"}
  - caption: Every new flow to an address in either set is SaaS and leaves directly, past head office's filter.
    send:
      - {path: [pc1, br1, inet, web], label: "SaaS?", color: "#e8590c"}
```

**Predict.** You fix what puts the wrong address into the set. Does the news site go through head office at
once?

**Task 3.** Send the news site through head office again, keep the SaaS apps breaking out, and clean up what
the fault already did.

## Summary

- A steering fault is a wrong answer to one of four questions about a flow: which class, which table, which route, and whether the exit has what it needs.
- Ask the questions in order and for one flow at a time, because each depends on the one before.
- The site's page tells you which address it saw, and so which way the request left, before you log in to the edge.
- Each piece of state on the edge has one author. Find out who wrote it before you change it.
- Compare a flow that misbehaves with one that works, and with the healthy output above.
- Change one thing at a time, test again from the laptop, and clean up what the fault already did.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Class | The group a flow belongs to, held as a mark in its conntrack entry: default, voice or SaaS | One flow, four questions |
| Set | The addresses that put a new flow into the SaaS class | One flow, four questions |
| Class's table | The routing table that a class's mark selects | One flow, four questions |
| Per-app pick | A route for one address in the SaaS class's table, written from measurements | One flow, four questions |
| Exit | The way a flow leaves: the branch's broadband or head office | One flow, four questions |
| Author | The program or person that writes a piece of state on the edge | Who wrote it? |

## Verify

```console
labctl check apps-troubleshooting
```

## Security lens

- Ticket 3 is a security incident, not only a routing one: for a while, traffic left the branch without the
  inspection the company decided it needs. Note when it started (the change), what went out (the set's
  addresses, the conntrack entries), and tell the security team.
- A name list is a policy. Anything that puts more into a breakout class than the design says moves traffic
  around controls, and nothing breaks, so nobody complains. Review such lists like firewall rules, and keep
  their changes in the same change process.
- A fault at an exit can fail safe (requests that get no answer) or fail open (traffic that leaves where it
  shouldn't). Users report the first kind; only monitoring or an audit finds the second.

## Further consideration

1. Which of the three faults would a monitoring check have caught before the users did, and what would that
   check measure?
2. `saas-pick`'s probes time a Transmission Control Protocol (TCP) handshake that `br1` itself starts. Which faults on a user's path would
   such a probe never see, and what would a probe have to do to catch them?

## Reference

- [conntrack(8)](https://manpages.debian.org/bookworm/conntrack/conntrack.8.en.html): listing flows, the original and reply tuples (Concepts)
- [nft(8)](https://www.netfilter.org/projects/nftables/manpage.html): sets, `ct mark`, NAT (Concepts)
- [ip-rule(8)](https://man7.org/linux/man-pages/man8/ip-rule.8.html), [ip-route(8)](https://man7.org/linux/man-pages/man8/ip-route.8.html): marks, tables, `ip route get` (Concepts)
- [dnsmasq(8)](https://thekelleys.org.uk/dnsmasq/docs/dnsmasq-man.html): domain matching in `--nftset` and other options (Concepts)
- Lab runs of the `apps-steer` series on Dec 24: the healthy outputs above
