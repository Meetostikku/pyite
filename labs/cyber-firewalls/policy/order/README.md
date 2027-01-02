# Rule order and logged denies

## Introduction

**What rule order is, and the problem it solves.** A firewall reads its rules in a fixed order, and
the order is part of the policy: one broad rule in the wrong place can open what every rule below it
was written to close. A deny that leaves no trace has a problem of its own: nobody can tell what was
refused, or how often. This lab is about both: where a rule goes, and how every refusal is counted
and recorded.

**Where it came from.** `firewall-primer` tells how firewalls began, with a gateway that rejects
everything unless someone permits it. National Institute of Standards and Technology (NIST) Special
Publication (SP) 800-41 Rev. 1, the standard guide on firewall policy, says many firewalls check
rules in sequence until one matches, and asks for rules as specific as possible, each commented
(§5.2.2). Not every firewall reads that way; Concepts shows the one that doesn't.

**Where this lab fits.** This is the third lab of the `policy` series. It starts from the object
file that `firewall-policy-objects` built, fixes a change that was applied in a hurry, and ends every
chain with a counted, logged deny. The next lab, `firewall-policy-review`, uses those counters to
review a rule base someone else wrote.

## Before you start

- `firewall-policy-objects`: `fw1`'s policy as objects in `/root/policy/fw1.nft`, loaded in one
  transaction. This lab starts from that file.
- `security-firewalls-logging`: log rules, prefixes and rate limits on one firewall. Here the log
  lines leave `fw1` for a log server.

## Scenario

Change CHG-1042 was approved: staff need `app1` on Transmission Control Protocol (TCP) port 8443
for a pilot of a new ordering app. At 23:40 the on-call engineer applied it live on `fw1`, in a hurry, with one command. The next
morning the pilot works, and so does a lot more. You find what the rule really does, put it where it
belongs, and then make every denied connection leave a trace: a counter on `fw1` and a log line on
`log1`, the management zone's log server.

```bash on:fw1
cat /root/changes/CHG-1042.txt
```

```text
CHG-1042  Pilot of the new ordering app on app1
Requested by: the app team          Approved by: the change board, 2 December
Need:    staff (zone staff) reach app1 on TCP 8443 for the pilot. Nothing else changes.
Owner:   app team                   Expires: 31 January, when the pilot ends
Applied: live on fw1 by the on-call engineer, 23:40, with /root/changes/CHG-1042-as-applied.sh
```

## Concepts for this lab

### First match wins

nftables reads a chain from the top. The first rule whose every condition matches and that ends in
a **verdict** (`accept`, `drop`, `jump`) decides; nothing below it is read for that packet. So
order is part of the policy: a broad accept near the top makes every narrower rule below it
meaningless for the traffic it covers.

Most firewalls work this way. NIST SP 800-41 Rev. 1 §5.2.2 says many check rules in sequence until one matches, and asks for rules that are as specific as
possible.

First match isn't a law of nature, though. In PF, the OpenBSD packet filter, rules are also read
from first to last, but for block and pass rules the *last* matching one decides, unless a matching
rule is marked quick, which ends the search ([pf.conf(5)](https://man.openbsd.org/pf.conf.5)). A PF
file can therefore open with a broad block and add exceptions below it, the reverse of what works
here.

Neither order is wrong. The danger is carrying a habit, or a converted rule base, from one
kind to the other: every line survives and the meaning turns around. Ask which rule wins before you
read any unfamiliar firewall.

A queue at a ticket office with one question per window works the same: the first window that can
answer you does, even if a later one would have said no. The analogy stops at `jump`: a jump sends
the packet to another chain, and if nothing there gives a verdict it comes back and carries on
below the jump.

### Handles: a rule's address

`nft -a` (`--handle`) prints each rule's **handle**, a number nft gives it when it is added and
never reuses in that table. With it you can remove or replace one rule without touching the
others: `nft delete rule ip fw forward handle 28`. Handles change when the file reloads the table, so
look them up again each time.

### Counted, logged denies

The policy drops by default, but silently: you can't tell what was denied, or how often. An
explicit last rule in each chain fixes that:

```text
limit rate 10/minute burst 10 packets log prefix "deny staff_to_servers " group 1
counter drop comment "deny staff_to_servers"
```

The first line logs: `limit rate 10/minute burst 10 packets` lets ten packets through at once and
then ten a minute, so a scan can't fill the disk; `log ... group 1` hands the packet to netfilter log
(NFLOG) group 1 instead of the kernel log, so a program can collect it; `prefix` labels it. `log`
has no verdict, so the packet goes on to the next line, which **counts** it (`counter` keeps
packets and bytes) and drops it. A counter on a rule is its **hit count**.

On `fw1`, a `tcpdump` listening on NFLOG group 1 writes every logged packet to
`/var/log/fw1/nflog.log`, and rsyslog sends each new line over TCP 514 to `log1`, which files it
under `/var/log/remote/fw1/`. `tcpdump` prints the packet, not the prefix: the addresses tell you
the pair.

## Part 1 — A rule in the wrong place

```show
title: The 23:40 rule meets three connections
text: Simulated. A broad accept at the top of forward is read before the zone map.
start:
  ports:
    fw1:eth3: {text: staff, tone: info}
    fw1:eth4: {text: guest, tone: muted}
    fw1:eth1: {text: outside, tone: warn}
tables:
  "fw1: chain forward":
    columns: [order, rule]
    rows:
      - ["1", "ip daddr @app_servers accept  (CHG-1042)"]
      - ["2", "ct state invalid drop"]
      - ["3", "ct state established,related accept"]
      - ["4", "iifgroup . oifgroup vmap @zones"]
simulate:
  - caption: staff1 opens app1 on TCP 8443, as the ticket asks. Rule 1 matches the destination and accepts.
    send:
      - {path: [staff1, fw1, app1], label: "SYN :8443", color: "#e8590c"}
  - caption: staff1 tries SSH to app1, which the matrix denies. Rule 1 looks only at the destination, so it accepts this too; staff_to_servers is never read.
    send:
      - {path: [staff1, fw1, app1], label: "SYN :22", color: "#c92a2a"}
  - caption: inet-host, on the internet, tries app1 on TCP 8443. Rule 1 accepts it before the zone map can say the outside has no business with the servers.
    send:
      - {path: [inet-host, inet, fw1, app1], label: "SYN :8443", color: "#c92a2a"}
```

```show
title: "First match wins: the chain, by handle"
text: "fw1's forward chain after the 23:40 change, a grid from staff1, and the fixed chain after Task 1."
simplifies: "Tabs shown as spaces; the long comment of the fixed rule is cut (…), and only staff1's grid is shown."
scene: {type: terminal, host: "fw1, then staff1", prompt: "#", from: "firewall-policy-order, Task 1: nft -a and flowgrid (this README)"}
simulate:
  - caption: "nft insert put the 23:40 rule first in forward, handle 28, above the zone map (handle 27). It checks only the destination, and the first rule that matches decides."
    run:
      cmd: nft -a list chain ip fw forward
      out: |
        table ip fw {
          chain forward { # handle 9
            type filter hook forward priority filter; policy drop;
            ip daddr @app_servers accept comment "CHG-1042" # handle 28
            ct state invalid drop # handle 25
            ct state established,related accept # handle 26
            iifgroup . oifgroup vmap @zones # handle 27
          }
        }
      hl: {'ip daddr @app_servers accept comment "CHG-1042" # handle 28': bad, "iifgroup . oifgroup vmap @zones # handle 27": muted}
  - caption: "The change's grid from staff1: SSH to app1, which the zone-pair matrix denies, connects. Rule 28 accepted it before the zone map was read."
    run:
      cmd: flowgrid -f /etc/flowgrid/chg-1042.txt
      out: |
        flow  from               to                 service  expect got    result
        C01   staff:staff1       servers:app1       tcp/8443 allow  open   ok (connected)
        R05   staff:staff1       servers:app1       tcp/443  allow  open   ok (connected)
        D10   staff:staff1       servers:app1       tcp/22   deny   open   MISMATCH (connected)
        grid staff1 IPv4: 3 flows, 2 as expected, 1 mismatches
      hl: {"MISMATCH (connected)": bad}
  - caption: "After Task 1: rule 28 is deleted by its handle, and the new rule sits in the chain for the staff-to-servers pair, with the port and the ticket. Every grid ends 0 mismatches."
    run:
      cmd: nft -a list chain ip fw staff_to_servers
      out: |
        table ip fw {
          chain staff_to_servers { # handle 4
            ip daddr @app_servers tcp dport 8443 accept comment "CHG-1042 pilot app, …" # handle 20
            ip daddr @app_servers tcp dport 443 accept # handle 21
          }
        }
      hl: {"tcp dport 8443 accept": ok}
```

**Predict.** Read the command in `/root/changes/CHG-1042-as-applied.sh`. Which of the ticket's
conditions are in it, and which are missing?

Replay the change, then look at the chain with handles:

```bash on:fw1
cat /root/changes/CHG-1042-as-applied.sh
bash /root/changes/CHG-1042-as-applied.sh
nft -a list chain ip fw forward
```

```text
table ip fw {
	chain forward { # handle 9
		type filter hook forward priority filter; policy drop;
		ip daddr @app_servers accept comment "CHG-1042" # handle 28
		ct state invalid drop # handle 25
		ct state established,related accept # handle 26
		iifgroup . oifgroup vmap @zones # handle 27
	}
}
```

`nft insert rule` puts a rule at the *top* of a chain (`add` puts it at the bottom). The rule has
handle 28 and sits above everything. `/etc/flowgrid/chg-1042.txt` is a small inventory for this
change: the new flow `C01`, the old `R05` and `D10`, and two flows that must stay closed, `D11` from
the guests and `D12` from the internet. Run it from each side:

```bash on:staff1
flowgrid -f /etc/flowgrid/chg-1042.txt
```

```text
flow  from               to                 service  expect got    result
C01   staff:staff1       servers:app1       tcp/8443 allow  open   ok (connected)
R05   staff:staff1       servers:app1       tcp/443  allow  open   ok (connected)
D10   staff:staff1       servers:app1       tcp/22   deny   open   MISMATCH (connected)
grid staff1 IPv4: 3 flows, 2 as expected, 1 mismatches
```

On `guest1` and `inet-host` the same command reports `D11` and `D12` as `MISMATCH (connected)`:
the guest Wi-Fi and the whole internet can reach the pilot app, and every other port on every app
server.

**Task 1.** Remove the live rule by its handle, and make the change in the file, in the chain for
the pair it is about, with only what the ticket allows:

```bash on:fw1
nft delete rule ip fw forward handle 28
sed -i '/^  chain staff_to_servers {$/a\    ip daddr @app_servers tcp dport 8443 accept comment "CHG-1042 pilot app, owner app team, expires 31 Jan"' /root/policy/fw1.nft
nft -c -f /root/policy/fw1.nft && nft -f /root/policy/fw1.nft
nft -a list chain ip fw staff_to_servers
```

```text
table ip fw {
	chain staff_to_servers { # handle 4
		ip daddr @app_servers tcp dport 8443 accept comment "CHG-1042 pilot app, owner app team, expires 31 Jan" # handle 20
		ip daddr @app_servers tcp dport 443 accept # handle 21
	}
}
```

`sed -i '/PATTERN/a\TEXT'` appends a line after the line that matches: the new rule becomes the
first in `staff_to_servers`. The comment carries the ticket, the owner and the expiry date, so the
next reviewer knows why the rule exists and when to remove it. Run the three `chg-1042.txt` grids
again: all end `0 mismatches`.

### What happened

The same intent, "staff reach the pilot", became a rule with three conditions: the zone pair
(the chain it is in), the destination set, and the port. The 23:40 version had one.

Its place
mattered as much as its content: at the top of `forward` it was read before the zone map for every
packet, from every zone. Even the reload alone would have removed it, because the file rebuilds the
table; a change applied only live is lost at the next load, which is one more reason to make
changes in the file.

```quiz
question: "Before Task 2, the 23:40 rule had been added with nft add rule instead of nft insert rule. Would staff1's SSH to app1 (D10) have worked?"
choices:
  - text: "No: at the bottom it is read after the zone map, which decides D10 first"
    why: "The zone map only jumps; staff_to_servers accepts nothing for TCP 22, so the jump returns and the next rule, the broad accept, accepts it."
  - text: "Yes: the jump returns when staff_to_servers accepts nothing, and the next rule in forward is the broad accept"
    correct: true
    why: "A jump that ends without a verdict comes back. Below it, the broad accept still matches app1 as destination, so position alone didn't fix it; the rule's conditions were wrong too."
  - text: "No: rules added at the bottom are never read once a vmap rule is present"
    why: "A vmap that finds no element, or a jump that returns, lets the packet carry on to the next rule."
```

## Part 2 — Every deny counted and logged

**Predict.** After Task 2, the outside grid tries `D01` (`app1` on TCP 443). Which chain's
counter goes up, and does a line appear on `log1`?

**Task 2.** End each zone-pair chain, and `forward` itself for pairs with no chain, with a logged,
counted drop. Edit the file so each chain ends with its two lines (for `staff_to_servers` the two
shown in Concepts), and `forward` ends with:

```text
    limit rate 10/minute burst 10 packets log prefix "deny no-pair " group 1
    counter drop comment "deny no-pair"
```

Count invalid packets too: make its line `ct state invalid counter drop comment "deny invalid"`.
`/root/policy/fw1.nft` should then hold nine chains that each end in the same two lines with their
own name. Check and load it as before, then run **Test your defense: flow grid from inet-host (outside)** in **Tests**
while you watch the outside link:

```show
title: The outside grid at fw1's door
text: Live on inet–fw1. Every SYN from inet-host crosses here; the ones fw1 drops get no answer.
live:
  link: fw1:eth1
  filter: TCP
```

```bash on:fw1
nft list chain ip fw outside_to_dmz
nft list chain ip fw forward
tail -3 /var/log/fw1/nflog.log
```

```text
table ip fw {
	chain outside_to_dmz {
		ip daddr @dmz_public tcp dport @web_services accept
		ip daddr @dmz_public udp dport 53 accept
		limit rate 10/minute burst 10 packets log prefix "deny outside_to_dmz " group 1
		counter packets 2 bytes 120 drop comment "deny outside_to_dmz"
	}
}
table ip fw {
	chain forward {
		type filter hook forward priority filter; policy drop;
		ct state invalid counter packets 0 bytes 0 drop comment "deny invalid"
		ct state established,related accept
		iifgroup . oifgroup vmap @zones
		limit rate 10/minute burst 10 packets log prefix "deny no-pair " group 1
		counter packets 4 bytes 240 drop comment "deny no-pair"
	}
}
2026-12-18 06:21:05.761353 IP 198.51.100.10.53934 > 192.168.5.10.443: Flags [S], seq 3555356385, win 64480, options [mss 1240,sackOK,TS val 3723458436 ecr 0,nop,wscale 7], length 0
2026-12-18 06:21:05.761418 IP 198.51.100.10.38840 > 192.168.2.10.22: Flags [S], seq 715026323, win 64480, options [mss 1240,sackOK,TS val 1302267192 ecr 0,nop,wscale 7], length 0
2026-12-18 06:21:05.761429 IP 198.51.100.10.38958 > 192.168.3.10.22: Flags [S], seq 1733589988, win 64480, options [mss 1240,sackOK,TS val 1478618441 ecr 0,nop,wscale 7], length 0
```

Read the counters first. `outside_to_dmz`'s deny counted 2 packets of 60 bytes: `D03`, Secure Shell (SSH) to
`web`, whose SYN (synchronize, the opening packet of a connection) was sent twice (the first try and one retransmission inside `flowgrid`'s 1.5
second timeout). The no-pair deny counted 4: `D01` and `D02` twice each, because outside to servers
and outside to staff have no chain at all.

In the log lines, each field in turn: the time, `IP`,
source address and port, `>`, destination address and port, `Flags [S]` (a SYN, a new connection),
then TCP options. `mss 1240` is the most data inet-host can receive in one segment, set by its
1280-byte link. On `log1` the same lines arrive with a time, the sender `fw1` and the tag
`fw1-nflog` in front:

```bash on:log1
tail -1 /var/log/remote/fw1/messages.log
```

```text
2026-12-18T06:21:05+00:00 fw1 fw1-nflog 2026-12-18 06:21:05.761429 IP 198.51.100.10.38958 > 192.168.3.10.22: Flags [S], seq 1733589988, win 64480, options [mss 1240,sackOK,TS val 1478618441 ecr 0,nop,wscale 7], length 0
```

### What happened

Every forbidden flow now leaves two traces: a hit on its pair's deny counter, so you know how often
a pair is probed, and a line on another machine, so the record survives if `fw1` is broken into.
The allowed web flows (`R01`, `R02`) left neither. The `live` card showed every SYN from
`inet-host` on the outside link; only the allowed ones had a SYN-ACK coming back.

```show
title: "What happened: the outside grid against the new denies"
text: Step through our run of the outside grid after Task 2.
tables:
  "fw1: deny counters (packets)":
    columns: [chain, packets]
    rows:
      - [outside_to_dmz, 0]
      - [forward (no-pair), 0]
simulate:
  - caption: "D01: inet-host opens app1 on TCP 443. Outside to servers has no chain, so the SYN falls to the end of forward, is logged and dropped. The SYN is sent again once inside flowgrid's 1.5-second timeout, and that one is dropped too."
    send: [{path: [inet-host, inet, fw1], label: "SYN app1:443 ×2", color: "#c92a2a", drop: deny no-pair}]
    tables: {"fw1: deny counters (packets)": {set: [[forward (no-pair), 2]]}}
  - caption: "D02: SSH to staff1. Outside to staff has no chain either, so the same deny counts both tries."
    send: [{path: [inet-host, inet, fw1], label: "SYN staff1:22 ×2", color: "#c92a2a", drop: deny no-pair}]
    tables: {"fw1: deny counters (packets)": {set: [[forward (no-pair), 4]]}}
  - caption: "D03: SSH to web. Outside to the DMZ has a chain, which accepts only web services and DNS, so its own deny at the end counts the two SYNs."
    send: [{path: [inet-host, inet, fw1], label: "SYN web:22 ×2", color: "#c92a2a", drop: deny outside_to_dmz}]
    tables: {"fw1: deny counters (packets)": {set: [[outside_to_dmz, 2]]}}
  - caption: fw1's log lines go to log1 in the management zone, where they arrive with the sender fw1 and the tag fw1-nflog.
    send: [{from: fw1, to: log1, label: fw1-nflog lines, color: "#5f3dc4"}]
  - caption: "R01 and R02, the allowed web flows, are accepted by outside_to_dmz. web answers with a SYN-ACK, and neither a counter nor the log moves."
    send:
      - {path: [inet-host, inet, fw1, web], label: SYN web, color: "#1c7ed6"}
      - {path: [web, fw1, inet, inet-host], label: SYN-ACK, color: "#2b8a3e", at: 2}
```

```quiz
question: "A scan sends 10,000 SYNs that all hit the deny in staff_to_outside in one minute. What do the counter and the log show?"
choices:
  - text: "The counter shows all 10,000; the log has about 10 lines, the burst, then 10 a minute"
    correct: true
    why: "The limit is on the log rule only; counter drop counts every packet that reaches it."
  - text: "Both show 10,000"
    why: "limit rate stops the log rule from matching past the rate; those packets skip the log and still reach the counter."
  - text: "Both show 10, because the limit drops the rest before they are counted"
    why: "limit only decides whether the log rule matches; it drops nothing."
```

<details class="deeper"><summary>Going deeper: what else people put at the end of a chain</summary>

`reject` instead of `drop` answers with a TCP reset or an Internet Control Message Protocol (ICMP)
error, which is friendlier inside a company and tells an attacker more on the outside. Some sites
log only some pairs, to keep log volume down. Commercial firewalls make the final deny a fixed,
named rule whose logging you can switch on; `firewall-primer` lists their names.
</details>

## Summary

- The first rule that matches and gives a verdict decides, so order is part of the policy. A broad accept near the top makes the narrower rules below it meaningless.
- The change made at 23:40 put such an accept above the zone map, and every zone, the internet included, could reach every port on the app servers.
- You removed it by its handle and wrote the change in the file instead: in the chain of the zone pair it is about, for one port, with its ticket, owner and expiry date.
- Not every firewall uses first match. In PF the last matching rule decides, so ask which rule wins before you read an unfamiliar rule base.
- Each chain now ends with a log rule and a counted drop. The counter counts every denied packet; the log is limited, so a scan can't fill the disk.
- The log lines go to a server in the management zone, so the record survives if the firewall is broken into.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Verdict | The part of a rule that decides, such as accept, drop or jump | First match wins |
| First match | The first rule whose every condition matches and that ends in a verdict decides; nothing below it is read | First match wins |
| Jump | Sends the packet to another chain; it comes back and carries on below if nothing there gives a verdict | First match wins |
| Handle | A number nft gives each rule when it is added, used to remove or replace that one rule | Handles: a rule's address |
| Hit count | The counter on a rule: how many packets and bytes it matched | Counted, logged denies |
| Rate limit | The condition that lets the log rule write only so many lines a minute | Counted, logged denies |
| Log group | The netfilter log channel a rule hands packets to, so that a program can collect them | Counted, logged denies |
| Inserting and adding | Inserting puts a rule at the top of a chain; adding puts it at the bottom | Part 1 — A rule in the wrong place |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check firewall-policy-order
```

## Security lens

- An attacker on the guest Wi-Fi only needs one broad rule at the top to reach every server.
  `nft -a list chain ip fw forward` should show nothing between `established` and the zone map.
- Deny counters tell you which pairs are being probed; a sudden rise on `outside_to_dmz` is worth a
  look. They reset when the table is reloaded, so save them first if you need them
  (`firewall-policy-review` does).
- Logs kept only on the firewall are lost or edited when the firewall is broken into. Shipping
  them to `log1` in the management zone, which no other zone can reach, keeps them out of reach.
  The Firewall Security Requirements Guide (SRG) asks for exactly this: a log record for denied
  traffic and for attempts between zones that may not talk (V-206713, V-206714), sent to a central
  server (V-206699) over TCP (V-206685), as rsyslog does here.

## Further consideration

1. The ticket expires on 31 January. Who should remove the rule, and what would tell them to? What
   would happen to the rule if nobody did?
2. The log rule is limited to 10 lines a minute per chain. During an attack, which would you
   rather lose: log lines, or disk space on `log1`? What else could you count instead of logging?

## Reference

- [NIST SP 800-41 Rev. 1](https://csrc.nist.gov/pubs/sp/800/41/r1/final) §5.2.2: rules checked in sequence, as specific as possible, every rule commented, changes logged (Introduction, Concepts, Part 1)
- [nft(8)](https://www.netfilter.org/projects/nftables/manpage.html): `insert`, `add`, `delete rule ... handle`, `-a`, `counter`, `log group`, `limit rate` (Concepts, Parts 1–2)
- [nftables wiki: Logging traffic](https://wiki.nftables.org/wiki-nftables/index.php/Logging_traffic): `log group` and NFLOG (Concepts)
- [nftables wiki: Counters](https://wiki.nftables.org/wiki-nftables/index.php/Counters) (Part 2)
- [rsyslog: imfile](https://www.rsyslog.com/doc/configuration/modules/imfile.html) and [omfwd](https://www.rsyslog.com/doc/configuration/modules/omfwd.html): how `fw1` ships the log file (Concepts)
- [tcpdump(1)](https://www.tcpdump.org/manpages/tcpdump.1.html): the `nflog` interface and its output (Part 2)
- Firewall Security Requirements Guide V3R4: [V-206713](https://stigviewer.com/stigs/firewall_security_requirements_guide/2026-05-23/finding/V-206713) (log records when traffic is denied), [V-206714](https://stigviewer.com/stigs/firewall_security_requirements_guide/2026-05-23/finding/V-206714) (log attempts between zones not authorized to communicate), [V-206699](https://stigviewer.com/stigs/firewall_security_requirements_guide/2026-05-23/finding/V-206699) (send log entries to a central audit server), [V-206685](https://stigviewer.com/stigs/firewall_security_requirements_guide/2026-05-23/finding/V-206685) (use TCP to send them) (Part 2, Security lens)
- [OpenBSD pf.conf(5)](https://man.openbsd.org/pf.conf.5): the last matching rule decides, and quick (Concepts)
