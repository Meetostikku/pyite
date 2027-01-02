# Boundary protection: SC-7, deny by default on fw1

## Introduction

**What it is, and the problem it solves.** A server is only as safe as the paths that reach it. If the firewall in front of it filters nothing, anyone on the Internet can reach the server's Secure Shell (SSH) and its admin console. Control SC-7, "Boundary Protection", from the System and Communications Protection (SC) family of the National Institute of Standards and Technology (NIST) catalog Special Publication (SP) 800-53, asks that traffic crossing the system's boundary be monitored and controlled. Its enhancement SC-7(5) adds the rule this lab builds: "Deny network communications traffic by default and allow network communications traffic by exception".

**Where it came from.** `compliance-primer` tells why controls exist, and `compliance-reading-nist-controls` where the SP 800-53 catalog came from; "Deny by default, allow by exception" gives NIST's reason for the allow list. The firewall software has its own history. nftables is the newer of Linux's two filtering systems. Patrick McHardy of the Netfilter Core Team first presented it publicly at the Netfilter Workshop in 2008, and it was merged into Linux 3.13, released on 19 January 2014 ([Wikipedia, nftables](https://en.wikipedia.org/wiki/Nftables)).

**Why it replaced iptables.** The kernelnewbies summary of Linux 3.13 gives the reason for replacing iptables: it "has a number of limitations both at the functional and code design level", including problems with updating rules and duplicated code. nftables puts a small virtual machine in the kernel; the nft tool compiles each rule set and loads it, so new matches mostly need a newer nft rather than a newer kernel ([kernelnewbies, Linux 3.13 §1.2](https://kernelnewbies.org/Linux_3.13)).

The netfilter project adds that it replaces iptables, ip6tables, arptables and ebtables with one syntax, and reuses the same hooks and connection tracking ([netfilter.org, nftables](https://netfilter.org/projects/nftables/index.html)).

**Where this lab fits.** It is the third and last lab of the `compliance-controls` series, on the same nodes. `compliance-controls-failed-logins` and `compliance-controls-audit-events` worked on the server; this lab works on the firewall in front of it. `compliance-pci-scoping` later uses the same kind of rule set to shrink a card-data scope.

## Before you start

- `compliance-controls-audit-events`: the previous lab of this series. This one uses the same four machines and the same kind of evidence file; what the two labs built on the server isn't needed.
- `security-firewalls-zones` (22-security): network zones and a default-deny policy in nftables. This lab explains the few parts of nftables it needs.

## Scenario

`srv1` now locks accounts and logs its events. The last control in this part of its System Security Plan (SSP) is about the network around it. It comes from the SC family: SC-7, "Boundary Protection".

Today `fw1` routes everything between three networks: the Internet, the server local area network (LAN) and the staff LAN. It filters nothing. Anyone on the Internet can reach `srv1`'s SSH and its admin console.

The plan lists the flows the system needs. Your job is to make `fw1` allow exactly those, deny the rest, and prove it.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `fw1` | Linux (Debian 13, systemd) | the boundary firewall; routes between the three networks | `eth1` `203.0.113.1/24` (Internet), `eth2` `192.168.2.1/24` (servers), `eth3` `192.168.3.1/24` (staff) |
| `srv1` | Linux (Debian 13, systemd) | the server under assessment: intranet page on Transmission Control Protocol (TCP) port 80, admin console TCP 8080, SSH TCP 22 | `eth1` `192.168.2.10/24` |
| `ws1` | Linux (Debian 13, systemd) | a staff workstation | `eth1` `192.168.3.10/24` |
| `ext1` | Linux (Debian 13, systemd) | a host on the Internet (a documentation range, Request for Comments (RFC) 5737) | `eth1` `203.0.113.10/24` |

> **What's real here.** `fw1` is a Linux container, and its filter is the real nftables in the lab virtual machine's kernel, so the rules drop and count real packets. Three things are stand-ins:
>
> - `ext1` plays "the Internet": one host on a documentation address range, not the real Internet.
> - The connection tests are a short shell loop, not an assessor's scanning tool. Each one tries to open a TCP connection and waits up to three seconds.
> - Each node also has a management interface, `eth0`, which PYITE uses. Part 2 explains why the firewall's drop rules don't cut you off here, and how a real firewall differs.

## Concepts for this lab

The reading `compliance-reading-nist-controls` introduces SC-7 and SC-7(5). Here is what this lab uses.

### What SC-7 asks

NIST SP 800-53, release 5.2.0, words SC-7 like this (excerpts):

> a. Monitor and control communications at the external managed interfaces to the system and at key internal managed interfaces within the system;
>
> b. Implement subnetworks for publicly accessible system components that are [Selection: physically; logically] separated from internal organizational networks; and
>
> c. Connect to external networks or systems only through managed interfaces consisting of boundary protection devices arranged in accordance with an organizational security and privacy architecture.

Two terms carry the control:

- A **managed interface** is a point where traffic crosses the system's boundary and something decides what may cross. Here, each of `fw1`'s three interfaces is one.
- A **boundary protection device** is that something: a router with filters, a firewall, a gateway. Here, `fw1`.

Part c is why `srv1` has no second way to the Internet. Everything goes through `fw1`, so there is one place to control and one place to watch. Part b is why the server that publishes a page sits on its own subnetwork (`192.168.2.0/24`), separate from the staff LAN.

SC-7's discussion gives part b's subnetwork its common name: a subnetwork separated from internal networks is a **demilitarized zone**, or DMZ. It also names two restrictions a boundary should make whatever else it allows. Drop external traffic "that appears to be spoofing internal addresses", and internal traffic that appears to be spoofing external ones ([SP 800-53 Rev. 5.2.0, SC-7 discussion](https://github.com/usnistgov/oscal-content/blob/main/nist.gov/SP800-53/rev5/json/NIST_SP-800-53_rev5_catalog.json)). A packet from the Internet that claims to come from the staff LAN is lying about where it came from.

### Deny by default, allow by exception

The enhancement SC-7(5) is short: "Deny network communications traffic by default and allow network communications traffic by exception". Here it is chosen "at managed interfaces". It flips the question a firewall asks:

- A **block list** allows everything and lists what is forbidden. Anything nobody thought of, a new service or a forgotten test port, is open.
- An **allow list** forbids everything and lists what is needed. Anything nobody thought of is closed.

Why choose the allow list? NIST's firewall guide, SP 800-41 Revision 1 (September 2009, by Karen Scarfone and Paul Hoffman), gives the reason: "Because of the dynamic nature of hosts, networks, protocols, and applications, deny by default is a more secure approach than permitting all traffic that is not explicitly forbidden".

It adds that the practice can also reduce the traffic on the network, and that the firewall policy belongs in the system security plan ([SP 800-41 Rev. 1 §4](https://doi.org/10.6028/NIST.SP.800-41r1)). The cost is that every needed flow must be known and written down first. A flow nobody listed stops working the day the policy goes live.

SC-7(5)'s own discussion says the same rule covers both directions: deny by default "applies to inbound and outbound network communications traffic", so that "only those system connections that are essential and approved are allowed" (SC-7(5) discussion, same catalog). This lab filters what reaches srv1 and fw1. A fuller plan would also list what srv1 may open towards the Internet.

An everyday picture: a guest list at a door, rather than a list of people to turn away. The picture stops working in one place. A firewall must also let *replies* back in, which a door doesn't think about; connection tracking does that, below.

`srv1`'s plan already wrote the allow list in `/etc/ssp/flows.txt` on `fw1`. It includes Internet Control Message Protocol (ICMP) echo, the message `ping` sends:

```text
from                 to                   service          why
Internet (eth1)      srv1 192.168.2.10    TCP 80 (HTTP)    the intranet page is published
staff LAN (eth3)     srv1 192.168.2.10    TCP 80, TCP 22   staff read the page and administer srv1
staff LAN (eth3)     fw1 itself           TCP 22           staff administer the firewall
any                  any                  ICMP echo        troubleshooting
replies to the flows above
```

Read each line as "traffic arriving from here, going to there, for this service, is allowed, for this reason".

The ICMP line follows a piece of SP 800-41's advice. Some policies block all ICMP, but "this often leads to problems with diagnostics and performance", so the guide recommends allowing only the types and codes the organization needs ([SP 800-41 Rev. 1 §4.1.4](https://doi.org/10.6028/NIST.SP.800-41r1)). TCP 80 is the web page, the Hypertext Transfer Protocol (HTTP); TCP 22 is SSH.

Writing the flows down first is the real work, and the part an assessor examines first. A rule set with no list behind it can't be checked against anything.

### nftables in one page

`fw1` filters with **nftables**, the Linux kernel's packet filter (`security-firewalls-stateful` teaches it in depth). It is the newer of Linux's two filtering systems and replaces iptables (the Introduction has the history).

A **table** holds **chains**, and each chain holds rules. A chain attached to a **hook** sees packets at one point on their way through the kernel:

| Hook | Sees | On `fw1` |
|---|---|---|
| `forward` | packets `fw1` routes from one interface to another | the Internet or staff reaching `srv1` |
| `input` | packets addressed to `fw1` itself | someone opening `fw1`'s SSH |
| `output` | packets `fw1` itself sends | not filtered here |

Rules run top to bottom, and the first `accept` or `drop` decides. A packet that reaches the bottom gets the chain's **policy**. With `policy drop`, the bottom of the chain is SC-7(5)'s "deny by default".

Replies need one more idea. The kernel's **connection tracking** (conntrack) remembers each connection it has allowed. The rule `ct state established,related accept` lets through replies, and connections that belong to an allowed one. So only the first packet of a connection needs its own rule.

A `counter` with no verdict, placed last, counts every packet about to be dropped by the policy. That makes the denied traffic visible.

On Debian, the `nftables` service loads `/etc/nftables.conf` at boot. A rule typed with `nft add rule` lasts until the next reboot; a rule in the file comes back every time. An assessor asks about both: what runs now, and what runs after a restart.

## Part 1 — The plan's flows as a forward chain

### The idea

Start by testing the boundary as it is, from both sides. Then write the forward chain: one accept rule per line of the flow list, and a drop policy for everything else.

### See it

Run **Reach srv1 from the Internet** and **Reach srv1 from the staff LAN** in **Tests**. Each tries `srv1`'s three services in turn, and prints `open` if a connection was made within three seconds, or `no answer` if not. Both print:

```text
tcp/80: open
tcp/22: open
tcp/8080: open
```

Both sides reach all three services. `fw1` has no rules at all. See for yourself, and read the flow list:

```bash on:fw1
nft list ruleset
cat /etc/ssp/flows.txt
```

`nft list ruleset` prints every table, chain and rule loaded now; today it prints nothing.

The card shows `fw1` once Task 1's forward chain is loaded, as connections from the Internet arrive. Each line is a network link.

```show
title: "Three connections against an allow list"
text: "Step through fw1's forward chain, once Task 1 is done, for the page, SSH and the admin console from the Internet."
simplifies: "Only the first packet of each connection, the Synchronize (SYN), is drawn; replies pass on the established rule."
stage:
  nodes:
    ext1: {at: [40, 130], kind: host, label: "ext1 · Internet"}
    fw1: {at: [330, 130], kind: router, label: "fw1 forward"}
    srv1: {at: [620, 130], kind: server, label: "srv1"}
  links:
    - ext1-fw1
    - fw1-srv1
tables:
  "fw1 forward chain":
    columns: [packet, rule that decides, verdict]
    rows: []
simulate:
  - caption: "The page: a TCP 80 connection to srv1 arrives on eth1. It matches the Internet line of the flow list, so its accept rule lets it through."
    send: [{path: [ext1, fw1, srv1], label: "SYN tcp/80", color: "#e8590c"}]
    tables: {"fw1 forward chain": {set: [["tcp/80", "iifname eth1 … dport 80", "accept"]]}}
  - caption: "SSH: no rule allows TCP 22 from eth1. The packet runs past every rule to the bottom, where the counter counts it and the drop policy drops it."
    send: [{from: ext1, to: fw1, label: "SYN tcp/22", color: "#e8590c", drop: "policy drop"}]
    tables: {"fw1 forward chain": {set: [["tcp/22", "(none) → counter", "drop"]]}}
  - caption: "The admin console was never in the plan. Nobody had to remember to block it: deny by default did."
    send: [{from: ext1, to: fw1, label: "SYN tcp/8080", color: "#e8590c", drop: "policy drop"}]
    tables: {"fw1 forward chain": {set: [["tcp/8080", "(none) → counter", "drop"]]}}
  - caption: "srv1's answer to the page (SYN-ACK) belongs to a connection conntrack already allowed, so ct state established accepts it."
    send: [{path: [srv1, fw1, ext1], label: "SYN-ACK", color: "#c2255c"}]
    tables: {"fw1 forward chain": {set: [["reply", "ct state established", "accept"]]}}
  - caption: "The outcome: from the Internet only the page answers. The two closed ports got no rule of their own; the policy closed them, and the counter recorded the attempts."
    ports: {fw1:ext1: {text: "only tcp/80", tone: ok}}
```

```show
title: "What the counter saw"
text: "Step through a real run of Task 1: the two Reach srv1 tests, then fw1's forward chain with its counter."
simplifies: "The tests' output and nft list chain inet boundary forward, unchanged, from one run. The counter counts every packet that reached it, retransmitted SYNs included."
scene: {type: terminal, host: "ext1, ws1, then fw1", prompt: "#", from: "compliance-controls-boundary, throwaway run of Task 1 (Reach srv1 tests, nft list chain)"}
simulate:
  - caption: "From the Internet, only the page answers now. SSH and the admin console get no answer: no rule allows them from eth1."
    run:
      cmd: "# Reach srv1 from the Internet (on ext1)"
      out: |
        tcp/80: open
        tcp/22: no answer
        tcp/8080: no answer
      hl: {"tcp/80: open": ok, "tcp/22: no answer": warn, "tcp/8080: no answer": warn}
  - caption: "From the staff LAN, the page and SSH answer, as the staff line of the plan allows. The admin console is closed to staff too: no line names it."
    run:
      cmd: "# Reach srv1 from the staff LAN (on ws1)"
      out: |
        tcp/80: open
        tcp/22: open
        tcp/8080: no answer
      hl: {"tcp/22: open": ok, "tcp/8080: no answer": warn}
  - caption: "The chain itself. Each accept rule matches one line of the flow list; the counter at the bottom counted everything that matched none of them, just before the drop policy: 9 packets, 540 bytes, three closed-port probes with their retransmissions."
    run:
      cmd: nft list chain inet boundary forward
      out: |
        table inet boundary {
        	chain forward {
        		type filter hook forward priority filter; policy drop;
        		ct state established,related accept
        		ct state invalid drop
        		icmp type echo-request accept
        		iifname "eth1" ip daddr 192.168.2.10 tcp dport 80 accept comment "Internet to the intranet page"
        		iifname "eth3" ip daddr 192.168.2.10 tcp dport { 22, 80 } accept comment "staff to srv1"
        		counter packets 9 bytes 540 comment "SC-7(5) forward: not allowed above, dropped"
        	}
        }
      hl: {"counter packets 9 bytes 540": warn, "policy drop": info}
```

**Predict.** After the forward chain is loaded, will `ws1` still be able to open `fw1`'s own SSH?

**Task 1.** Write the forward chain into `/etc/nftables.conf` on `fw1` and load it:

```bash on:fw1
cat > /etc/nftables.conf <<'EOF'
#!/usr/sbin/nft -f
# fw1, SC-7 boundary protection for srv1 (flows: /etc/ssp/flows.txt)
flush ruleset

table inet boundary {
	chain forward {
		type filter hook forward priority filter; policy drop;
		ct state established,related accept
		ct state invalid drop
		icmp type echo-request accept
		iifname "eth1" ip daddr 192.168.2.10 tcp dport 80 accept comment "Internet to the intranet page"
		iifname "eth3" ip daddr 192.168.2.10 tcp dport { 22, 80 } accept comment "staff to srv1"
		counter comment "SC-7(5) forward: not allowed above, dropped"
	}
}
EOF
nft -f /etc/nftables.conf
nft list ruleset
```

Read the file one line at a time:

| Line | Meaning |
|---|---|
| `flush ruleset` | delete every rule loaded now, so the file replaces what runs instead of adding to it |
| `table inet boundary` | a table named `boundary`; `inet` means it sees both IPv4 and IPv6 |
| `type filter hook forward priority filter; policy drop;` | makes the chain a filter on the `forward` hook, at the usual filter priority, and sets the policy for anything that reaches the bottom: drop |
| `ct state established,related accept` | replies and related connections pass |
| `ct state invalid drop` | packets conntrack can't place in any connection are dropped |
| `icmp type echo-request accept` | ping, the flow list's "any to any, ICMP echo" |
| `iifname "eth1" ip daddr 192.168.2.10 tcp dport 80 accept` | arriving on `eth1` (`iifname`, the in-interface), to `srv1` (`ip daddr`), TCP port 80 (`tcp dport`): the Internet line |
| `iifname "eth3" … tcp dport { 22, 80 } accept` | arriving from the staff LAN, to `srv1`, port 22 or 80: the staff line; `{ }` is a set of values |
| `comment "…"` | a note kept with the rule and printed by `nft list ruleset` |
| `counter comment "SC-7(5) forward: …"` | counts every packet that got this far, just before the drop policy |
| `nft -f /etc/nftables.conf` | loads the file |

Run the two **Reach srv1** tests again.

### What happened

From the Internet only `tcp/80` answers now. From the staff LAN, `tcp/80` and `tcp/22` answer. The admin console is closed to both, and no rule mentions it: that is deny by default doing its job.

Each accept rule names three things: the interface the packet arrives on (`iifname`), the destination and the port. So it matches one line of the flow list and nothing wider. A rule like `tcp dport 22 accept` would have opened SSH from the Internet too.

`flush ruleset` at the top makes the file the whole truth: loading it again replaces what runs instead of adding to it.

The answer to the prediction: yes, `fw1`'s own SSH still answers everyone. Traffic *to* `fw1` never passes the forward hook. That is the next Part.

```quiz
question: "Someone starts a database on srv1, TCP 5432, and forgets to tell anyone. Can ext1 reach it through fw1 now?"
choices:
  - text: "No: nothing allows it, so the forward chain's drop policy drops it"
    correct: true
    why: "With an allow list, anything not listed is closed without anyone having to think of it."
  - text: "Yes, until someone adds a drop rule for 5432"
    why: "That's how a block list works; fw1's forward chain has policy drop."
  - text: "Only if srv1's own firewall allows it"
    why: "srv1 has no firewall here; fw1 decides for everything it routes."
```

## Part 2 — The firewall protects itself

### The idea

A boundary device that anyone can log in to is a boundary anyone can move. `fw1`'s own services need the same allow list: SSH from the staff LAN only, and nothing else from anywhere.

### How it works

Packets addressed to one of `fw1`'s own addresses go to the **input** hook instead of forward. A second chain on that hook, also with `policy drop`, protects the device. Two extra rules matter on input:

- `iifname "lo" accept`, because programs on `fw1` talk to each other over the loopback interface, `lo`.
- `ct state established,related accept`, so replies to connections `fw1` itself opens get back in.

The card shows the two kinds of traffic. Each line is a network link, except `fw1`–`fw1's sshd`, which is the path inside `fw1` to its own SSH server.

```show
title: "Two hooks, two chains"
text: "Step through where fw1 sends traffic to srv1 and traffic to itself."
simplifies: "The kernel's routing decision is drawn as one step; prerouting and network address translation (NAT) are left out."
stage:
  nodes:
    ext1: {at: [40, 60], kind: host, label: "ext1"}
    ws1: {at: [40, 220], kind: host, label: "ws1"}
    fw1: {at: [320, 140], kind: router, label: "fw1"}
    sshd: {at: [560, 260], icon: "🔑", label: "fw1's sshd"}
    srv1: {at: [600, 60], kind: server, label: "srv1"}
  links:
    - ext1-fw1
    - ws1-fw1
    - fw1-sshd
    - fw1-srv1
tables:
  "fw1":
    columns: [packet, hook, verdict]
    rows: []
simulate:
  - caption: "A packet for srv1 is routed through fw1, so the forward chain from Part 1 decides."
    send: [{path: [ext1, fw1, srv1], label: "tcp/80 to srv1", color: "#e8590c"}]
    tables: {"fw1": {set: [["ext1 → srv1:80", "forward", "accept"]]}}
  - caption: "A packet for 203.0.113.1, fw1's own address, goes to the input hook and never reaches forward. With no input chain, nothing stops it: ext1 reaches fw1's SSH."
    send: [{path: [ext1, fw1, sshd], label: "tcp/22 to fw1", color: "#c92a2a"}]
    tables: {"fw1": {set: [["ext1 → fw1:22", "input (no chain)", "accept"]]}}
    ports: {sshd:fw1: {text: exposed, tone: bad}}
  - caption: "Task 2 adds an input chain with policy drop. Now only SSH arriving from the staff LAN, on eth3, is accepted."
    send: [{path: [ws1, fw1, sshd], label: "tcp/22 from eth3", color: "#2b8a3e"}, {from: ext1, to: fw1, label: "tcp/22 from eth1", drop: "input policy drop"}]
    tables: {"fw1": {set: [["ext1 → fw1:22", "input", "drop"], ["ws1 → fw1:22", "input", "accept"]]}}
    ports: {sshd:fw1: {text: "staff only", tone: ok}}
  - caption: "The outcome: two chains, one per hook, both deny by default. Traffic through fw1 follows the flow list, and fw1 itself answers only its staff."
    ports: {fw1:ext1: {text: "page only", tone: ok}}
```

**Predict.** If you forgot the `iifname "lo" accept` rule, what on `fw1` might break?

**Task 2.** Add an input chain to the table in `/etc/nftables.conf`, and load the file again. The forward chain is unchanged; the new lines are the `chain input` block:

```bash on:fw1
cat > /etc/nftables.conf <<'EOF'
#!/usr/sbin/nft -f
# fw1, SC-7 boundary protection for srv1 (flows: /etc/ssp/flows.txt)
flush ruleset

table inet boundary {
	chain forward {
		type filter hook forward priority filter; policy drop;
		ct state established,related accept
		ct state invalid drop
		icmp type echo-request accept
		iifname "eth1" ip daddr 192.168.2.10 tcp dport 80 accept comment "Internet to the intranet page"
		iifname "eth3" ip daddr 192.168.2.10 tcp dport { 22, 80 } accept comment "staff to srv1"
		counter comment "SC-7(5) forward: not allowed above, dropped"
	}
	chain input {
		type filter hook input priority filter; policy drop;
		iifname "lo" accept
		ct state established,related accept
		ct state invalid drop
		icmp type echo-request accept
		iifname "eth3" tcp dport 22 accept comment "staff administer fw1"
		counter comment "SC-7(5) input: not allowed above, dropped"
	}
}
EOF
nft -f /etc/nftables.conf
```

The input chain reads like the forward one. It is attached to the `input` hook, and its one service rule matches the flow list's line "staff LAN (eth3) to fw1 itself, TCP 22". It has no destination address, because everything on this hook is already for `fw1`.

Run **Reach fw1's SSH from the Internet**, then try the same from `ws1`:

```bash on:ws1
timeout 3 bash -c "echo > /dev/tcp/192.168.3.1/22" && echo "fw1 tcp/22: open" || echo "fw1 tcp/22: no answer"
```

| Piece | What it does |
|---|---|
| `bash -c "echo > /dev/tcp/192.168.3.1/22"` | asks bash to open a TCP connection to `fw1`'s staff-side address, port 22; `/dev/tcp/…` is a bash feature, not a real file |
| `timeout 3` | gives up after three seconds |
| `&& echo "…: open"` | runs if the connection was made |
| `\|\| echo "…: no answer"` | runs if it failed or timed out |

### What happened

From `ext1`, "no answer": the input chain's policy dropped the connection attempt. From `ws1`, open: its packets arrive on `eth3` and match the staff rule.

The lab's management network (`eth0`, which PYITE uses to run your commands) is also dropped by this chain. That doesn't matter here, because PYITE reaches the node through the container, not over the network. On a real firewall you would add the management network to the allow list before loading a drop policy, or lose your own session. That is the most common way administrators lock themselves out.

Without the loopback rule, anything on `fw1` that talks to itself over `127.0.0.1` (a local resolver, a monitoring agent) would quietly fail.

```quiz
question: "fw1's forward chain has policy drop, but ext1 can still open fw1's own SSH. Why?"
choices:
  - text: "Packets addressed to fw1 go to the input hook, which had no chain"
    correct: true
    why: "forward sees only routed traffic; traffic for the firewall itself needs its own input chain."
  - text: "Because ct state established accepts it"
    why: "A new SSH connection isn't established yet; that rule only passes replies."
  - text: "Because SSH uses UDP"
    why: "SSH uses TCP 22; the hook, not the protocol, is the reason."
```

## Part 3 — Persistent, tested, and kept as evidence

### The idea

Two things are left before an assessor signs off:

- **The rules must survive a reboot.** Otherwise the control silently disappears at the next maintenance window.
- **There must be evidence:** the running rule set, read against the flow list, and proof that something was actually denied.

**Predict.** After the outside test, which counter in the rule set will be above zero, and roughly by how much?

**Task 3.** Run the assessor's outside test from `ext1` first. It tries `srv1`'s three ports through `fw1`, then `fw1`'s own SSH:

```bash on:ext1
for p in 80 22 8080; do timeout 3 bash -c "echo > /dev/tcp/192.168.2.10/$p" 2>/dev/null && echo "srv1 tcp/$p: open" || echo "srv1 tcp/$p: no answer"; done
timeout 3 bash -c "echo > /dev/tcp/203.0.113.1/22" 2>/dev/null && echo "fw1 tcp/22: open" || echo "fw1 tcp/22: no answer"
```

The first line repeats the connection test from Part 2 once for each port in `80 22 8080` (`for p in …; do …; done`). `2>/dev/null` hides bash's error message when a connection fails.

Then make `fw1` load the rules at boot, and save the evidence:

```bash on:fw1
systemctl enable nftables
{
  echo "SC-7 evidence for fw1, collected $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo; echo "== examine: the flows the plan allows (/etc/ssp/flows.txt)"; cat /etc/ssp/flows.txt
  echo; echo "== examine: loaded at boot"; systemctl is-enabled nftables
  echo; echo "== examine and test: the running rule set, with counters after the outside test"; nft list ruleset
} > /root/evidence/SC-7.txt
grep counter /root/evidence/SC-7.txt
```

| Piece | What it does |
|---|---|
| `systemctl enable nftables` | makes the `nftables` service load `/etc/nftables.conf` at every boot |
| `{ … } > /root/evidence/SC-7.txt` | writes everything inside the braces into one file |
| `date -u +%Y-%m-%dT%H:%M:%SZ` | the collection time in Coordinated Universal Time (UTC) |
| `systemctl is-enabled nftables` | prints `enabled` if the service will start at boot |
| `nft list ruleset` | the running rules, with their counters |
| `grep counter …` | shows just the two counter lines from the file |

```text
		counter packets 6 bytes 360 comment "SC-7(5) forward: not allowed above, dropped"
		counter packets 3 bytes 180 comment "SC-7(5) input: not allowed above, dropped"
```

Each counter line reads: how many packets reached it, their total size in bytes, and the comment that names the chain.

### What happened

Each probe that got "no answer" was a TCP Synchronize (SYN) packet dropped by a policy. TCP tries again when there's no answer, so one probe can send several SYNs within its three-second timeout.

That is why the forward counter shows more packets than closed ports. In this sample, two probes went to closed ports through `fw1` (`tcp/22` and `tcp/8080`), and the counter shows 6 packets: the first SYNs and their retransmissions. 360 bytes over 6 packets is 60 bytes each. The input counter's 3 packets are the attempts on `fw1`'s own SSH. Your numbers will differ with timing; what matters is that they aren't zero.

The evidence file now answers the assessor's questions in one place:

- the list of allowed flows (the plan);
- that the rules load at boot (`enabled`);
- the running rules that implement the list, line by line;
- counters showing that denied traffic really was denied.

With the outside test's results in the assessor's notes, that covers examine and test for SC-7 and SC-7(5).

The card shows how an assessor reads the file. Each line means "is checked against".

```show
title: "Reading the evidence against the plan"
text: "Step through how an assessor reads SC-7.txt: each line of the plan to the rule that carries it, each rule back to a line, and each outside test to the rule that decided it."
simplifies: "The flow list, the rules and the counters are this lab's own (flows.txt, Task 2's nftables.conf, Task 3's counters); rules are named by their comments. The outside test's results are the ones the README's run reports."
scene:
  type: table
  from: "compliance-controls-boundary, /etc/ssp/flows.txt, Tasks 2 and 3 on fw1 and ext1 (README)"
  refs:
    "fw1's rules": {"plan line": "flows.txt (the plan)"}
    "outside test from ext1": {"decided by": "fw1's rules"}
tables:
  "flows.txt (the plan)":
    columns: [line, from, to, service]
    rows:
      - ["1", Internet (eth1), srv1 192.168.2.10, TCP 80 (HTTP)]
      - ["2", staff LAN (eth3), srv1 192.168.2.10, "TCP 80, TCP 22"]
      - ["3", staff LAN (eth3), fw1 itself, TCP 22]
      - ["4", any, any, ICMP echo]
      - ["5", replies to the flows above, "", ""]
  "fw1's rules":
    columns: [rule (its comment), chain, plan line]
    rows:
      - [Internet to the intranet page, forward, "1"]
      - [staff to srv1, forward, "2"]
      - [staff administer fw1, input, "3"]
      - [icmp echo-request accept, "forward, input", "4"]
      - [ct state established accept, "forward, input", "5"]
      - ["SC-7(5) forward: dropped", forward (counter), ""]
      - ["SC-7(5) input: dropped", input (counter), ""]
  "outside test from ext1":
    columns: [probe, result, decided by]
    rows: []
simulate:
  - caption: "Plan to rules: each of the five lines in flows.txt has a rule that carries it, and each accept rule names the line's interface, destination and port, nothing wider."
    mark: {"fw1's rules": {Internet to the intranet page: {plan line: info}, staff to srv1: {plan line: info}, staff administer fw1: {plan line: info}}}
  - caption: "Rules to plan: the other direction. Every accept rule points back at a line. The two counters at the bottom of each chain point at none, and they need none: they only count what the drop policy is about to drop."
    mark: {"fw1's rules": {"SC-7(5) forward: dropped": info, "SC-7(5) input: dropped": info}}
  - caption: "The outside test: from ext1, srv1's page opens. The Internet's accept rule decided it, the one that carries line 1."
    tables: {"outside test from ext1": {set: [[srv1 tcp/80, open, Internet to the intranet page]]}}
    mark: {"outside test from ext1": {srv1 tcp/80: {result: ok}}}
  - caption: "srv1's SSH and the admin console get no answer. No rule allows them from eth1, so they reach the forward counter and the drop policy: 6 packets, the two probes' SYNs and their retransmissions."
    tables:
      "outside test from ext1": {set: [[srv1 tcp/22, no answer, "SC-7(5) forward: dropped"], [srv1 tcp/8080, no answer, "SC-7(5) forward: dropped"]]}
      "fw1's rules": {set: [["SC-7(5) forward: dropped", "forward: 6 packets", ""]]}
    mark: {"outside test from ext1": {srv1 tcp/22: {result: ok}, srv1 tcp/8080: {result: ok}}, "fw1's rules": {"SC-7(5) forward: dropped": {chain: warn}}}
  - caption: "fw1's own SSH gets no answer from the Internet either: only the staff LAN may reach it (line 3). The input counter shows 3 packets."
    tables:
      "outside test from ext1": {set: [[fw1 tcp/22, no answer, "SC-7(5) input: dropped"]]}
      "fw1's rules": {set: [["SC-7(5) input: dropped", "input: 3 packets", ""]]}
    mark: {"outside test from ext1": {fw1 tcp/22: {result: ok}}, "fw1's rules": {"SC-7(5) input: dropped": {chain: warn}}}
  - caption: "The outcome: every plan line has its rule, every rule has its line or only counts, and the tests and counters agree. With nftables enabled at boot, SC-7 and SC-7(5) are satisfied."
```

```quiz
question: "fw1's rules are right, but nftables isn't enabled. What does the assessor conclude?"
choices:
  - text: "SC-7 is met only until the next reboot, so it is a finding"
    correct: true
    why: "After a restart fw1 would load no rules and allow everything; a control must survive normal operations."
  - text: "Nothing: the running rule set is what counts"
    why: "Assessors look at the configuration that comes back after a restart, too."
  - text: "That srv1's own firewall must be checked instead"
    why: "srv1 has none here; the question is whether fw1's control persists."
```

## Summary

- SC-7 asks for a few controlled crossing points between a system and other networks. Here the firewall is the only one.
- Deny by default closes whatever nobody thought of. Its cost is that every needed flow must be known and written down first.
- You turned each line of the plan's flow list into one accept rule that names the interface, the destination and the port.
- Traffic through the firewall and traffic to it pass different hooks, so you gave the firewall an allow list of its own.
- Connection tracking lets replies back in, so only the first packet of a connection needs a rule.
- You tested from outside and kept the rule set with its drop counters, which show that traffic really was denied.
- A control has to survive a restart, so the rules are in the file that the service loads at boot.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Managed interface | A point where traffic crosses the system's boundary and something decides what may cross | What SC-7 asks |
| Boundary protection device | The device that makes that decision, such as a firewall | What SC-7 asks |
| Demilitarized zone | A subnetwork separated from internal networks, for components the public can reach | What SC-7 asks |
| Allow list | Forbids everything and lists what is needed | Deny by default, allow by exception |
| Block list | Allows everything and lists what is forbidden | Deny by default, allow by exception |
| Chain | A list of rules; attached to a hook, it sees packets at one point in the kernel | nftables in one page |
| Hook | A point on a packet's way through the kernel, such as forward or input | nftables in one page |
| Policy | What happens to a packet that reaches the end of a chain | nftables in one page |
| Connection tracking | The kernel's memory of the connections it has allowed | nftables in one page |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check compliance-controls-boundary
```

## Security lens

- An attacker who gets onto `srv1` can't reach the staff LAN through `fw1`: no rule allows the server LAN to start connections anywhere. Watch the forward counter rise with `nft list ruleset` if they try.
- The weakest point is now the allow list itself. An over-broad "temporary" rule (`iifname "eth1" accept`) quietly undoes SC-7(5). Read the rule set against `/etc/ssp/flows.txt` on a schedule, not only at assessment time.
- Counting drops shows *that* traffic was denied, not *what*. For that, log the drops at a limited rate (`security-firewalls-logging`).
- `fw1` is a single point: if it is compromised, the whole boundary is. Its own input chain, key-only SSH (`hardening-ssh-server`) and its logs protect it.

## Further consideration

1. SC-7b asks for publicly accessible components to sit on a separated subnetwork. `srv1` publishes a page to the Internet *and* holds staff SSH. Would you move the page to its own subnetwork, and what would the flow list look like then?
2. The flow list allows ICMP echo from anywhere "for troubleshooting". What does that give an attacker on the Internet, and how would you narrow it?

## Reference

- [NIST SP 800-53 Rev. 5.2.0, SC-7 and SC-7(5) (OSCAL catalog)](https://github.com/usnistgov/oscal-content/blob/main/nist.gov/SP800-53/rev5/json/NIST_SP-800-53_rev5_catalog.json): the control and enhancement statements quoted in Concepts; the SC-7 discussion (demilitarized zones, spoofed addresses) and the SC-7(5) discussion (inbound and outbound, only essential and approved connections) (Concepts)
- Karen Scarfone and Paul Hoffman, [NIST SP 800-41 Rev. 1, Guidelines on Firewalls and Firewall Policy (September 2009)](https://doi.org/10.6028/NIST.SP.800-41r1): §4 deny by default and why, the firewall policy in the system security plan; §4.1.4 ICMP (Concepts)
- [Wikipedia, nftables](https://en.wikipedia.org/wiki/Nftables), History: first presented by Patrick McHardy at the Netfilter Workshop 2008 (citing the NFWS2008 program), merged in Linux 3.13 on 19 January 2014 (citing kernelnewbies) (Introduction)
- [kernelnewbies, Linux 3.13](https://kernelnewbies.org/Linux_3.13), §1.2 "nftables, the successor of iptables": the limits of iptables, the in-kernel virtual machine, new matches from userspace; release date 19 January 2014 (Introduction)
- [netfilter.org, the nftables project](https://netfilter.org/projects/nftables/index.html): replaces ip, ip6, arp and eb tables; one syntax; reuses hooks and connection tracking; upstream since Linux 3.13 (Introduction)
- [nft(8)](https://manpages.debian.org/trixie/nftables/nft.8.en.html): tables, chains, hooks, policies, `inet`, `iifname`, `ct state`, `counter`, `comment`, `flush ruleset`, `nft -c -f` (Concepts, Parts 1–3)
- [nftables wiki: Netfilter hooks](https://wiki.nftables.org/wiki-nftables/index.php/Netfilter_hooks): forward against input (Part 2)
- [nftables wiki: Configuring chains](https://wiki.nftables.org/wiki-nftables/index.php/Configuring_chains): base chains and the policy (Part 1)
- [bash(1), Redirection](https://manpages.debian.org/trixie/bash/bash.1.en.html): `/dev/tcp/host/port` in the connection tests (Parts 2 and 3)
- [RFC 9293 §3.8.1](https://www.rfc-editor.org/rfc/rfc9293.html#section-3.8.1): TCP retransmits an unanswered SYN, why the drop counter exceeds the number of probes (Part 3)
- [RFC 5737](https://www.rfc-editor.org/rfc/rfc5737.html): 203.0.113.0/24 for documentation (Scenario)
