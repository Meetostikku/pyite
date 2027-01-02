# Contain: stop the damage, keep the evidence

## Introduction

**The problem.** Once the scope is known, the damage has to stop spreading while the investigation goes on. That is **containment**. It is a balance: each step that cuts the attacker off also breaks something, and the most thorough-looking step, switching the server off, can destroy the evidence in its memory. So a responder contains in order of how little each step breaks, and keeps the machine running for the evidence collection that follows.

**Where it came from.** `soc-reading-incident-response` tells how response teams began and compares the containment choices, and `soc-primer` tells of a 1986 team that chose to watch an intruder instead of shutting them out; this module contains first. This lab's main tool is the firewall. nftables, the Linux packet filter `fw1` runs, replaces the older iptables family and reuses its connection tracking and logging, and it has been in the upstream Linux kernel since version 3.13 ([netfilter: nftables](https://www.netfilter.org/projects/nftables/index.html)). Concepts shows why its connection tracking keeps an open session alive after a new rule.

**Where this lab fits.** This is the second of five labs in the `soc-incident` series of the Detect and respond module. It starts from the incident record IR-1 of `soc-incident-scope`, and leaves `srv1` running, with its memory and processes intact, for `soc-incident-evidence`.

## Before you start

- `soc-incident-scope`: the incident record IR-1, with the account, the source, the first login and the severity.
- `security-firewalls` if nftables tables, chains, rules and sets are new to you.
- Basics assumed: that a connection starts with one packet and then has packets in both directions, and
  that every process on Linux belongs to an account.

## Scenario

IR-1 is severity 2: the intruder controls `srv1` through the `deploy` account, still has a Secure Shell
(SSH) session open from 203.0.113.66, and the program the intruder left on `srv1`, the **implant**,
calls the attacker's server 203.0.113.99 every 20 seconds. The playbook says: contain within the hour,
and don't power off or reboot. Your job is to cut the calls, shut the door to everyone but the security
team, and throw the intruder out, while `srv1` keeps running with its memory and processes intact for
the next lab.

| Node | Role in this lab | Addresses |
|---|---|---|
| `fw1` | where you block and quarantine (nftables table `inet fw`) | `br0` `203.0.113.1/24`, `eth2` `192.168.20.1/24`, `eth4` `192.168.40.1/24` |
| `srv1` | the compromised web server: lock the account, end its sessions | `eth1` `192.168.20.10/24` |
| `siem` | the analyst: the only machine allowed to SSH to srv1 | `eth1` `192.168.40.10/24` |
| `mon1` | monitoring on the Security Operations Center (SOC) Local Area Network (LAN): it will lose srv1 | `eth1` `192.168.40.30/24` |
| `mallory`, `c2` | the attacker and its command-and-control (C2) server | `203.0.113.66`, `203.0.113.99` |

## Concepts for this lab

### Containment, and what each step costs

**Containment** stops the damage from spreading while you investigate; the Cybersecurity Framework (CSF)
2.0 of the National Institute of Standards and Technology (NIST) lists it in the Respond (RS) Function as outcome RS.MI-01,
"incidents are contained". `soc-reading-incident-response` compares the choices. This lab takes three, in
order of how little they break:

| Step | Stops | Costs |
|---|---|---|
| block 203.0.113.99 at fw1 | the C2 channel | nothing for the business |
| quarantine srv1 at fw1 | every new connection except the analyst's SSH | the public web site is down |
| lock `deploy`, end its processes | the intruder's account and its open session | the build pipeline can't deploy |

What is **not** on the list: rebooting or powering off. Request for Comments (RFC) 3227 §2.2 says not to shut a system down
before evidence is collected, and NIST Special Publication (SP) 800-86 §5.2.2 warns that even a clean shutdown can remove
malware that lives in memory.

NIST's incident response guide adds two things to weigh when choosing. Containment prevents additional
damage and keeps the incident from overwhelming the organization's resources, and most incidents need
some form of it. And each measure has a duration: an emergency workaround to be removed within hours, a
temporary one to be removed within two weeks, or a permanent solution ([SP 800-61r3 §3.2, Table 3, RS.MI
and RS.MI-01](https://nvlpubs.nist.gov/nistpubs/SpecialPublications/NIST.SP.800-61r3.pdf)).

Deciding the duration when you add a measure makes it less likely that a quarantine rule becomes a
permanent part of the firewall that nobody remembers adding. The guide adds that choosing a containment
action may be easier and faster if the organization has criteria and procedures in place, which is what
a playbook records.

### nftables sets and counters

`fw1` runs one nftables table, `inet fw`, with one chain, `forward`, that sees every packet `fw1` routes
between its interfaces. Its policy is `accept`, and it has no rules yet: no egress filtering at all.

A **set** is a named list of addresses that rules can test with `@name`. Blocking with a set means the
rule stays the same as the list grows: when the next C2 address turns up, you add an element, not a rule.

A **rule** reads left to right: conditions, then statements. In `ip daddr @c2 counter log group 1 prefix
"IR-1 c2 " drop`:

| Part | Meaning |
|---|---|
| `ip daddr @c2` | the packet's destination address is in the set `c2` |
| `counter` | count the packets and bytes this rule matches (visible in `nft list`) |
| `log group 1 prefix "IR-1 c2 "` | send a copy to netfilter log (NFLOG) group 1, tagged; `ulogd`, the logging daemon, writes it as JavaScript Object Notation (JSON) and it reaches `siem` |
| `drop` | throw the packet away, silently |

The counter matters as much as the drop: it shows the implant is **still trying**, which proves the block
works and that the implant is still on `srv1`.

### Why open connections survive a new rule

The quarantine chain starts with `ct state established,related accept`. Connection tracking (`ct`)
remembers every connection `fw1` has seen; established traffic is allowed so that the analyst's own
session and srv1's log stream to `siem` keep working. The same rule keeps the **intruder's** open SSH
session alive. A firewall change stops new connections; ending a running session is done on the server.

### Locking an account so it is really locked

On Debian, `passwd -l` (or `usermod --lock`) puts a `!` in front of the password hash, so no password
matches. It does **not** stop SSH key logins: `sshd` checks keys itself and then asks the Pluggable
Authentication Modules (PAM) only whether the account is valid. An **expired** account fails that test
for every login method. So you do both: `usermod --lock --expiredate 1 deploy` (expiry on day 1 after 1
January 1970, long past).

## Part 1 — Cut the C2 channel

### See it

```show
title: srv1's polls on c2's link
text: "Press Live. Before Task 1, a poll reaches c2 about every 20 seconds; after it, nothing more arrives on this link."
live:
  link: c2:eth1
  filter: tcp port 8080
  label: poll
  color: "#c92a2a"
```

```show
title: What the c2 set does to the next poll
text: Step through the block, then the implant trying again.
start:
  ports:
    fw1:eth5: {text: no filter, tone: warn}
tables:
  "fw1: set c2":
    columns: [element]
    rows: []
  "fw1: c2 rule":
    columns: [counter, packets]
    rows:
      - [drops, "0"]
simulate:
  - caption: "Before the block: srv1 sends a poll and c2 holds it open, as long-polling C2 servers do."
    send: [{path: [srv1, fw1, c2], label: "GET /api/v1/poll", color: "#c92a2a"}]
  - caption: "You add 203.0.113.99 to the set c2, and a rule at the top of the forward chain that drops anything sent to the set."
    tables: {"fw1: set c2": {set: [["203.0.113.99"]]}}
    ports: {fw1:eth5: {text: "@c2 drop", tone: bad}}
  - caption: "20 seconds later the timer runs the implant again. Its first packet, a TCP synchronize (SYN) packet, is dropped at fw1 and counted."
    send: [{path: [srv1, fw1, c2], label: SYN, color: "#c92a2a", drop: "in set c2"}]
    tables: {"fw1: c2 rule": {set: [[drops, "1"]]}}
  - caption: "srv1's kernel sends the SYN again, waiting longer each time, and each one is dropped: the counter keeps rising while the implant is still on srv1."
    send: [{path: [srv1, fw1, c2], label: SYN again, color: "#c92a2a", drop: "in set c2"}]
    tables: {"fw1: c2 rule": {set: [[drops, "several"]]}}
  - caption: "The result: no poll reaches c2, nothing on srv1 changed, and the counter is now evidence that the implant keeps trying."
```

### Predict

The implant is a scheduled program, not a person. What will it do once its polls are dropped: stop, or
keep trying? What will `fw1`'s counter show in a minute?

### Do it

**Task 1.** On `fw1`, create the set `c2` with 203.0.113.99 and a counting, logging drop rule at the top
of the forward chain.

```bash on:fw1
nft add set inet fw c2 '{ type ipv4_addr; comment "IR-1: attacker C2"; }'
nft add element inet fw c2 '{ 203.0.113.99 }'
nft insert rule inet fw forward ip daddr @c2 counter log group 1 prefix '"IR-1 c2 "' drop
```

| Command | Meaning |
|---|---|
| `add set inet fw c2 '{ type ipv4_addr; … }'` | a set named `c2` in table `inet fw`, holding IPv4 addresses, with a comment for the next person |
| `add element … '{ 203.0.113.99 }'` | put the address in it |
| `insert rule … forward …` | add the rule at the **top** of the chain (`add` would put it at the end) |
| `'"IR-1 c2 "'` | the outer quotes are for the shell, the inner ones for nftables, because the prefix has spaces |

Wait half a minute, then look:

```bash on:fw1
nft list chain inet fw forward
tail -n 1 /var/log/ulogd/firewall.json
```

```text
table inet fw {
	chain forward {
		type filter hook forward priority filter; policy accept;
		ip daddr @c2 counter packets 8 bytes 480 log prefix "IR-1 c2 " group 1 drop
	}
}
```

The log line is one JSON object per dropped packet: `"src_ip": "192.168.20.10"`, `"dest_ip":
"203.0.113.99"`, `"dest_port": 8080`, `"tcp.syn": 1`, `"oob.prefix": "IR-1 c2 "`. On `srv1`,
`ss -tanp | grep 203.0.113.99` now shows `SYN-SENT`: the implant is knocking at a door that never
answers. Run **Test your defense: does a beacon reach c2?** from **Tests**: it waits 25 seconds and prints `no beacon
in 25 s`.

### What happened

You cut the channel at the one place it must cross, without touching `srv1`. The implant didn't notice
anything it could react to: a silent drop looks like a slow network. Each new run sends a synchronize (SYN) packet, and the kernel
retries it with growing waits until the program gives up after 18 seconds, so the counter climbs with
every run. That is your proof that eradication isn't done until the counter stops.

```quiz
question: "Why does the rule use a set instead of 'ip daddr 203.0.113.99 drop'?"
choices:
  - text: "The next C2 address becomes one new element, not a new rule, and the list has a name and a comment"
    correct: true
    why: "Incidents grow: a second address is common. Adding to a set changes nothing else in the chain."
  - text: "A rule with a plain address can't count packets"
    why: "Any rule can carry counter; the set is about keeping one rule for many addresses."
  - text: "Sets are faster for a single address"
    why: "For one address it makes no difference you could measure; the benefit is maintenance."
```

## Part 2 — Quarantine srv1

### The idea

The block stops one known address. The intruder may know others, and a web shell (a planted web page
that runs commands) or a second channel might use port 80. **Quarantine** turns the question around:
instead of listing what is bad, allow only what the response needs, and drop the rest.

```show
title: srv1 in quarantine
text: Step through what the quarantine chain lets through, and what it drops.
tables:
  "fw1: quarantine":
    columns: [rule, action]
    rows:
      - [established, accept]
      - ["srv1 → siem tcp/514", accept]
      - ["siem → srv1 tcp/22", accept]
      - [anything else, drop]
simulate:
  - caption: "srv1's log lines keep flowing to siem on TCP 514: you need them more than ever."
    send: [{path: [srv1, fw1, sw1, siem], label: "syslog :514", color: "#2b8a3e"}]
  - caption: "The analyst on siem may open a new SSH session to srv1."
    send: [{path: [siem, sw1, fw1, srv1], label: "SSH :22", color: "#2b8a3e"}]
  - caption: "mon1's check of the web site is dropped: the cost of quarantine, visible in mon1's probe log."
    send: [{path: [mon1, sw1, fw1, srv1], label: "HTTP :80", color: "#e8590c", drop: quarantine}]
  - caption: "A new SSH connection from mallory is dropped too."
    send: [{path: [mallory, fw1, srv1], label: "new SSH", color: "#c92a2a", drop: quarantine}]
  - caption: "But mallory's session opened before the quarantine is established traffic, and still gets through. The firewall stopped every new door; the open one is closed in Part 3, on srv1."
    send: [{path: [mallory, fw1, srv1], label: "open session", color: "#c92a2a"}]
```

### Do it

**Task 2.** On `fw1`, send all traffic to and from `srv1` through a chain `quarantine` that accepts
established traffic, srv1's syslog to siem and siem's SSH to srv1, and logs and drops the rest.

```bash on:fw1
nft add chain inet fw quarantine
nft add rule inet fw quarantine ct state established,related accept
nft add rule inet fw quarantine ip saddr 192.168.20.10 ip daddr 192.168.40.10 tcp dport 514 accept
nft add rule inet fw quarantine ip saddr 192.168.40.10 ip daddr 192.168.20.10 tcp dport 22 accept
nft add rule inet fw quarantine counter log group 1 prefix '"IR-1 quarantine "' drop
nft add rule inet fw forward ip saddr 192.168.20.10 jump quarantine
nft add rule inet fw forward ip daddr 192.168.20.10 jump quarantine
```

| Part | Meaning |
|---|---|
| `add chain inet fw quarantine` | a regular chain with no hook: packets reach it only through a `jump` |
| `ct state established,related accept` | let through packets of connections that already exist |
| `… tcp dport 514 accept`, `… tcp dport 22 accept` | the two new connections the response needs |
| `counter log … drop` | everything else: counted, logged, dropped |
| `jump quarantine` | in `forward`, after the C2 rule: send srv1's traffic, in either direction, through the new chain |

Check from both sides. Run **mon1: is the web site up?** from **Tests**: new lines say `srv1 http 000`
(no answer). Then from `siem`:

```bash on:siem
ssh srv1 'hostname; ps -o lstart= -p 1'
```

`ps -o lstart= -p 1` prints when srv1's process 1, systemd, started: before the intrusion. A lab node shares
the lab virtual machine's kernel, so `uptime` would show that machine's, not srv1's.

### What happened

Every new connection to or from `srv1` now meets a short allow list. Because the C2 rule comes first in
`forward`, polls are still dropped and counted by it, not by the quarantine. Look at `who` on `srv1`:
`deploy` is still there from 203.0.113.66. Established traffic was accepted, and this is the reason
the playbook doesn't stop at the firewall.

```quiz
question: "After the quarantine, mallory's old SSH session still works but a new one doesn't. Why?"
choices:
  - text: "The first quarantine rule accepts established connections, and the old session is one"
    correct: true
    why: "Connection tracking knows the session; only new connections reach the allow list and the drop. Closing the session is done on srv1."
  - text: "nftables applies new rules only to new connections"
    why: "Rules apply to every packet. It is the established,related rule that lets the old session's packets through."
  - text: "mallory's session uses a different port"
    why: "It is ordinary SSH on port 22; its packets match the established rule first."
```

## Part 3 — Lock the account, end the session

### The idea

The intruder's foothold on `srv1` is the `deploy` account: its password (now known), its added key, and
the processes it runs, including the open session. Lock both ways in, then end the processes.

```show
title: Two locks on deploy, and the open session
text: "Step through Task 3's commands on srv1, and what each one shuts."
simplifies: "Task 3's usermod line is split in two, so each lock shows on its own; the output is this lab's run. The account-lock test runs from Tests and isn't shown."
scene:
  - {type: terminal, host: "root@srv1", prompt: "#", from: "soc-incident-contain, Task 3 on srv1 (Debian 13)"}
  - type: table
tables:
  "srv1: ways in for deploy":
    columns: [way in, "works?"]
    rows:
      - [password, "yes"]
      - [mallory's key, "yes"]
      - [open session, "yes"]
simulate:
  - caption: "usermod --lock puts ! in front of deploy's password hash. passwd -S shows L, locked: the guessed password no longer matches."
    run:
      cmd: usermod --lock deploy; passwd -S deploy
      out: "deploy L 2026-12-18 0 99999 7 -1"
      hl: {"deploy L": ok}
    tables: {"srv1: ways in for deploy": {set: [[password, "no (locked)"]]}}
    mark: {"srv1: ways in for deploy": {password: ok}}
  - caption: "A key login doesn't use the password. sshd checks the key itself and asks PAM only whether the account is valid, and a locked password still counts as valid. The key still works."
    mark: {"srv1: ways in for deploy": {"mallory's key": bad}}
  - caption: "--expiredate 1 marks the account expired on 2 January 1970. PAM's account check now refuses every login method, keys included."
    run:
      cmd: "usermod --expiredate 1 deploy; chage -l deploy | grep 'Account expires'"
      out: "Account expires\t\t\t\t\t\t: Jan 02, 1970"
      hl: {"Jan 02, 1970": ok}
    tables: {"srv1: ways in for deploy": {set: [["mallory's key", "no (expired)"]]}}
    mark: {"srv1: ways in for deploy": {"mallory's key": ok}}
  - caption: "Neither lock touches a session that is already open. pkill -KILL -u deploy ends every process deploy owns, and who no longer lists deploy. srv1 never stopped."
    run:
      cmd: pkill -KILL -u deploy; who
      out: ""
    tables: {"srv1: ways in for deploy": {set: [[open session, "no (killed)"]]}}
    mark: {"srv1: ways in for deploy": {open session: ok}}
```

### Do it

**Task 3.** On `srv1`, lock and expire `deploy`, then end every process it runs.

```bash on:srv1
usermod --lock --expiredate 1 deploy
pkill -KILL -u deploy
passwd -S deploy
chage -l deploy | grep 'Account expires'
who
```

| Command | Meaning |
|---|---|
| `usermod --lock` | put `!` in front of the password hash: no password works |
| `--expiredate 1` | the account expired on 2 January 1970: PAM's account check refuses every login, keys included |
| `pkill -KILL -u deploy` | send SIGKILL to every process owned by `deploy`: its shells, `sleep` and the SSH session |
| `passwd -S deploy` | status: the second field `L` means locked |

```text
deploy L 2026-12-18 0 99999 7 -1
Account expires						: Jan 02, 1970
```

`who` no longer lists `deploy`. Run **Test your defense: mallory tries its key on srv1** from **Tests**: refused.

### What happened

In this lab, a locked password alone did not stop the added key: with the account only locked, a key
login as `deploy` still worked. Expiry closed it, because `sshd` asks PAM's account phase about every
login method; the journal shows `account deploy has expired`. Notice what you did **not** do: delete the
key, the timer or the program. They are evidence, and the next lab collects them before anything is
removed. `srv1` has been running the whole time, so its memory and running implant are still there.

```quiz
question: "Why lock deploy instead of deleting the account?"
choices:
  - text: "Deleting removes its home folder and authorized_keys, which are evidence still to be collected"
    correct: true
    why: "userdel -r destroys files the investigation needs. Locking stops the account with nothing lost."
  - text: "A deleted account can still log in with its key"
    why: "A deleted account can't log in at all; the problem is the evidence it takes with it."
  - text: "Linux doesn't allow deleting an account that has processes"
    why: "userdel refuses while the user is logged in, but that isn't the reason to prefer locking."
```

## Summary

- Containment stops the damage while the evidence stays in place, so rebooting and powering off are not
  on the list.
- You took three steps in order of how little they break: block one address, quarantine the server, then
  lock the account and end its session.
- A named set keeps the block's rule unchanged while the list of bad addresses grows.
- A drop counter is evidence. It showed that the block works and that the implant is still trying.
- A quarantine turns the question around: allow only what the response needs, and drop and log the rest.
- A new firewall rule doesn't end a connection that is already established. You ended the intruder's
  session on the server.
- Locking a password doesn't stop key logins. An expired account is refused for every login method.
- You left the key, the timer and the program alone, because the next lab collects them as evidence.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Containment | Stopping the damage from spreading while you investigate | Concepts for this lab |
| Implant | The program the intruder left running on the server | Scenario |
| Set | A named list of addresses that rules can test | Concepts for this lab |
| Counter | A rule's count of the packets it matched | Concepts for this lab |
| Connection tracking | The firewall's memory of every connection it has seen | Concepts for this lab |
| Quarantine | Allowing only what the response needs and dropping the rest | Part 2 |
| Jump | A rule that sends packets into another chain | Part 2 |
| Account lock | A mark on the password hash so that no password matches | Concepts for this lab |
| Account expiry | A date after which every login is refused, keys included | Concepts for this lab |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check soc-incident-contain
```

## Security lens

- An attacker who notices the block may switch to a new address or to port 80. The set takes new
  elements in one command, and the quarantine already drops anything else; watch
  `logcli query '{job="firewall"} |= "IR-1 quarantine"'` on `siem` for what it catches.
- The quarantine leaves `siem` able to reach `srv1`. If `srv1` could reach back to `siem` on SSH, a
  compromised `srv1` could attack the analyst; the allow list lets only syslog out.
- Containment also changes what the attacker sees. A silent drop looks like a network fault; a reset
  (`reject`) tells them they were found. Choose deliberately.

## Further consideration

1. The web site is down while `srv1` is quarantined. Who in the organization should approve that, and
   what would you offer the business instead (a maintenance page, a standby server)?
2. The C2 address is in an address range the business also uses. What could blocking a whole range
   break, and how would you narrow the block?

## Reference

- Clifford Stoll, ["Stalking the Wily Hacker"](https://nsarchive.gwu.edu/document/17601-clifford-stoll-communications-acm), Communications of the ACM 31(5), May 1988 (copy held by the National Security Archive): the team watched the intruder instead of locking him out (Introduction).
- [netfilter, nftables](https://www.netfilter.org/projects/nftables/index.html): replaces the {ip,ip6,arp,eb}tables family, reuses connection tracking and the logging subsystem, upstream since Linux kernel 3.13 (Introduction).
- [NIST CSWP 29, CSF 2.0](https://nvlpubs.nist.gov/nistpubs/CSWP/NIST.CSWP.29.pdf): RS.MI-01, incidents are contained (Concepts)
- [NIST SP 800-61 Rev. 3](https://nvlpubs.nist.gov/nistpubs/SpecialPublications/NIST.SP.800-61r3.pdf), §3.2, Table 3, RS.MI and RS.MI-01: criteria for selecting containment, the duration of a containment measure, containment preventing damage and avoiding overwhelming resources (Concepts)
- [RFC 3227 §2.2](https://www.rfc-editor.org/rfc/rfc3227.html#section-2.2) and [NIST SP 800-86 §5.2.2](https://nvlpubs.nist.gov/nistpubs/Legacy/SP/nistspecialpublication800-86.pdf): why not shut down before collection (Concepts)
- [nftables wiki: sets](https://wiki.nftables.org/wiki-nftables/index.php/Sets), [counters](https://wiki.nftables.org/wiki-nftables/index.php/Counters), [logging traffic](https://wiki.nftables.org/wiki-nftables/index.php/Logging_traffic), [jumping to chain](https://wiki.nftables.org/wiki-nftables/index.php/Jumping_to_chain) and [matching connection tracking state](https://wiki.nftables.org/wiki-nftables/index.php/Matching_connection_tracking_stateful_metainformation): every rule in Parts 1 and 2
- [ulogd2 documentation](https://www.netfilter.org/projects/ulogd/): NFLOG input and JSON output (Part 1)
- [usermod(8)](https://manpages.debian.org/trixie/passwd/usermod.8.en.html), [passwd(1)](https://manpages.debian.org/trixie/passwd/passwd.1.en.html), [chage(1)](https://manpages.debian.org/trixie/passwd/chage.1.en.html): `--lock`, `--expiredate`, `-S` (Part 3)
- [pam_unix(8)](https://manpages.debian.org/trixie/libpam-modules/pam_unix.8.en.html): the account phase checks expiry (Part 3)
- [ss(8)](https://manpages.debian.org/trixie/iproute2/ss.8.en.html): socket states such as SYN-SENT
  (Part 1)
