# Netfilter and its front ends: iptables, nftables, firewalld, ufw

## Introduction

**What it is.** Every Linux firewall, whatever it is called, ends in the same place: the kernel's **netfilter** framework. Ubuntu's server guide says it plainly: "All modern Linux firewall solutions use this system for packet filtering."

Netfilter stops each packet at a few fixed points on its way through the kernel and runs the rules attached there. It remembers conversations, so rules can say "let replies in" in one line. The rules themselves are written by a tool in user space, meaning outside the kernel, and Linux has several:

1. **iptables**, the classic command, with its fixed tables and chains;
2. **nftables** and its `nft` command, the replacement, with one ruleset and built-in sets;
3. **firewalld**, a daemon (a program that stays running in the background) that writes nftables rules from zones and services (Red Hat, Fedora);
4. **ufw**, Ubuntu's front end, which writes iptables rules from short commands.

Under the names, there are two kernel back ends: the old **x_tables** that iptables-legacy talks to, and the newer **nf_tables** that everything else talks to. Most firewall confusion comes from not knowing which tool wrote which rule into which back end.

**Where it came from.** The names pile up because Linux has rebuilt its firewall several times, and each generation left scripts, guides and habits behind. So you'll keep meeting the older names on hosts that run the newer code. Alan Cox ported the first packet filter from the Berkeley Software Distribution (BSD) in late 1994, and a tool called ipfwadm controlled the enhanced version that followed. Paul "Rusty" Russell reworked the kernel for ipchains in mid-1998, with Michael Neuling's help, and again for iptables in mid-1999. He calls iptables the fourth generation ([Packet Filtering HOWTO, §3.2](https://www.netfilter.org/documentation/HOWTO/packet-filtering-HOWTO.txt)).

**Where this lesson fits.** This reading comes after `hostnet-reading-routing`, which showed how the kernel picks a route, and follows the same packets through the kernel's filters. The `hostnet-firewall-*` labs that follow each pick one manager and write real rules with it, starting with `hostnet-firewall-nftables`.

## Before you start

Read `hostnet-primer` first. Its section "Filters, translators and proxies on the host" introduced netfilter's hooks, nftables and firewalld in a few lines; this lesson builds the full model behind them. It takes for granted that you know what an address, a port and a routing decision are.

`services-reading-netfilter-conntrack` goes much deeper into the connection tracking table and Network Address Translation (NAT), so this lesson only covers the part of tracking that a firewall's rules use.

This is a reading, not a lab. It lays four different firewall managers side by side, and a single host should run only one of them (you'll see why). Nothing here runs anything, and there's no invented output: every example output is quoted from a manual page, and each card's values come from a manual or from a PYITE lab's own ruleset.

## Concepts for this lesson

- **Netfilter**: the packet filtering framework in the Linux kernel. Every tool in this lesson is only a way to load rules into it.
- **Hook**: a fixed point on a packet's path through the kernel where rules can run, such as `input` or `forward`.
- **Connection tracking (conntrack)**: netfilter's memory of each conversation, which gives every packet a state such as `new` or `established`. This lesson also calls it the tracker.
- **Table**: a container for chains (and, in nftables, sets). In nftables a table also has a **family**, which says what kind of traffic it sees.
- **Chain**: an ordered list of rules. A **base chain** is attached to a hook; a regular chain runs only when another chain jumps to it.
- **Verdict**: what a rule decides about a packet, such as `accept` or `drop`. A **policy** is the verdict for a packet that reaches the end of a base chain.
- **Back end**: the kernel interface a tool writes to, either **nf_tables** (nftables, iptables-nft, firewalld) or the legacy **x_tables** (iptables-legacy).
- **Front end**: a tool that writes rules for you from a higher-level description, such as firewalld's zones or ufw's `allow 22`.

```mermaid
flowchart TD
  IN["packet arrives"] --> ING["ingress"]
  ING --> PRE["prerouting"]
  PRE --> RD{"routing decision"}
  RD -- "for this host" --> INP["input"]
  INP --> APP["local program"]
  RD -- "for another host" --> FWD["forward"]
  APP -- "sends" --> OUT["output"]
  FWD --> POST["postrouting"]
  OUT --> POST
  POST --> WIRE["packet leaves"]
```

## Hooks: where the kernel asks

**The plain idea.** Picture a building with a security desk at each corridor junction. Every visitor walks past some of the desks, and which desks depends on where they're going. A guard at a desk sees only the visitors who pass that desk. Netfilter's hooks are those desks, and a rule only ever judges packets at the hook its chain is attached to. The analogy stops at the guards: a desk with nobody on it waves everyone through, and a hook with no chain attached does the same.

The nft(8) manual lists the hooks of the Internet Protocol (IP) families:

| Hook | Which packets pass it (nft(8)) |
|---|---|
| `prerouting` | "All packets entering the system", before the routing decision |
| `input` | packets delivered to the local system |
| `forward` | packets forwarded to a different host |
| `output` | packets sent by local processes |
| `postrouting` | "All packets leaving the system" |
| `ingress` | every packet entering the system, before the layer 3 handlers; in the `inet` family since Linux 5.10 |

Three paths follow from the table. A packet **for this host** passes prerouting, then input. A **forwarded** packet passes prerouting, forward and postrouting. A packet the host **sends itself** passes output, then postrouting. So the place for a rule depends on the question. "Who may reach my Secure Shell (SSH) server?" belongs in input. "May the office Local Area Network (LAN) reach the Internet through me?" belongs in forward.

**Why fixed desks?** Because the earlier arrangement was a muddle. In ipchains a forwarded packet was judged three times, and address rewriting was "tacked onto packet filtering". The same conversation looked different at each stop: at the first, a reply seemed to be addressed to the firewall itself, and at the second it didn't appear at all ([Netfilter Hacking HOWTO, §1.2](https://www.netfilter.org/documentation/HOWTO/netfilter-hacking-HOWTO-1.html)). Netfilter split the work in two. The network code only promises to stop at a few well-defined points. Filtering, translation and tracking are separate modules that register at those points and are called in priority order.

What you gain is a rule you can hold in your head: for any packet there is "one (and only one) possible place to filter it" ([Netfilter Hacking HOWTO, §3.2](https://www.netfilter.org/documentation/HOWTO/netfilter-hacking-HOWTO-3.html)). What it costs is that you have to know which place that is. A rule at the wrong hook is perfectly valid, so nothing complains. It simply never matches.

```show
title: Three packets, three paths through the hooks
text: Follow a packet for the host, a forwarded packet and a packet the host sends itself, and see which hooks each one passes.
simplifies: The hooks of the inet family only. The arp, bridge and netdev families have hooks of their own, and the routing decision for locally sent packets is not drawn.
scene:
  type: lanes
  from: "nft(8), Address families: the ip, ip6 and inet hooks"
  lanes: [{me: for this host}, {thru: forwarded}, {own: sent by host}]
  slots: [{ing: ingress}, {pre: prerouting}, {rt: routing decision}, {inp: input}, {fwd: forward}, {out: output}, {post: postrouting}]
simulate:
  - caption: A packet for this host arrives on an interface. The ingress hook sees it first, then prerouting. Neither knows yet whether the packet is for this host.
    pins: {now: pre}
    mark: {me.ing: {text: seen, tone: info}, me.pre: {text: seen, tone: info}}
  - caption: The routing decision finds that the destination address is one of the host's own. The packet goes to the input hook, and then to the program listening on its port.
    pins: {now: inp}
    mark: {me.rt: {text: for this host, tone: muted}, me.inp: {text: seen, tone: ok}}
  - caption: A packet for another network arrives. It passes ingress and prerouting the same way, but routing sends it on. It passes forward and leaves through postrouting. It never reaches input.
    pins: {now: fwd}
    mark: {thru.ing: {text: seen, tone: info}, thru.pre: {text: seen, tone: info}, thru.rt: {text: another host, tone: muted}, thru.fwd: {text: seen, tone: ok}, thru.post: {text: seen, tone: info}}
  - caption: A program on the host sends a packet. It starts at the output hook and leaves through postrouting. It never passes input or forward.
    pins: {now: out}
    mark: {own.out: {text: seen, tone: ok}, own.post: {text: seen, tone: info}}
  - caption: In the end, input sees only traffic for the host, and forward only traffic passing through. That's why a server's rules live in input and a gateway's in forward, while prerouting and postrouting see everything that enters or leaves.
    pins: {now: null}
    mark: {me.inp: {text: server rules, tone: ok}, thru.fwd: {text: gateway rules, tone: ok}}
```

<details class="deeper"><summary>Going deeper: hooks outside the IP families</summary>

The other families have their own hooks (nft(8), "Address families"). The `arp` family, for the Address Resolution Protocol (ARP), has only `input` and `output`. The `bridge` family sees packets that cross a bridge device and has the same hooks as the IP families. The `netdev` family is tied to one network device and has `ingress` and `egress`, which run before and after the layer 3 handlers. So a netdev chain can drop a packet before the IP layer ever sees it.

</details>

```quiz
question: "A Linux gateway forwards the office LAN to the Internet. An admin adds a drop rule for a LAN address to the gateway's input chain, but that LAN host still browses the web. Why?"
choices:
  - text: "The rule needs a reload before it takes effect"
    why: "A rule added with a command applies at once. The problem is where it was added, not when."
  - text: "Forwarded packets pass the forward hook, never input, so the input chain never sees them"
    correct: true
    why: "Routing decides the packet is for another host, so it goes prerouting, forward, postrouting. The rule belongs in forward."
  - text: "Drop rules only work in the output chain"
    why: "Drop works at every hook. Output sees only packets the gateway itself sends."
```

## Connection tracking: why stateful rules are short

**The plain idea.** Without memory, a firewall would need a rule for every reply: "let in packets from port 80 of any web server I talked to". That is both long and dangerous, because anyone can send a packet from port 80. Connection tracking remembers each conversation instead, so a rule can ask "is this packet part of something we already allowed?"

The tracker gives every packet a state. iptables-extensions(8) defines them (nftables writes them in lower case, nft(8) "ct state"):

| State | Meaning (iptables-extensions(8), `conntrack` match) |
|---|---|
| `new` | the packet has started a new connection, or belongs to one that hasn't seen packets both ways |
| `established` | the packet belongs to a connection that has seen packets in both directions |
| `related` | the packet starts a new connection, but one associated with an existing connection |
| `invalid` | the packet is associated with no known connection |
| `untracked` | someone exempted the packet from tracking on purpose, in the raw table |

A related packet is, for example, an Internet Control Message Protocol (ICMP) error about an existing connection. A web client opens a Transmission Control Protocol (TCP) connection with a synchronize (SYN) packet, which is new; everything after it is established.

With these states, a whole server policy fits in a handful of lines. The first rule accepts everything `established` or `related`, so every later rule only judges the first packet of each conversation. The card uses srv1's real input chain from `hostnet-firewall-nftables`.

**These are the tracker's words, not TCP's.** The names look like TCP's own connection states, but they have nothing to do with them. Established only means that the tracker has seen traffic both ways, which is why even the User Datagram Protocol (UDP), which has no connections at all, gets a state here ([Neira Ayuso, 2006](https://people.netfilter.org/pablo/docs/login.pdf)). The same article stresses a second point: the tracker tracks, it doesn't filter. Calling a packet invalid doesn't stop it. A rule has to do that, and it's why srv1's chain has a rule 2.

**What the memory costs.** Every conversation takes an entry in a table of limited size, so entries must also leave. A peer that loses power never says goodbye, and only a timer can clean up after it. The kernel's defaults show the compromise: an established TCP connection may stay silent for five days before it is forgotten, but a lone UDP exchange gets 30 seconds ([kernel documentation, conntrack settings](https://docs.kernel.org/networking/nf_conntrack-sysctl.html)). Too short a timer cuts off quiet but living connections; too long a one fills the table with dead ones.

<details class="deeper"><summary>Going deeper: how the tracker knows that a new connection is related</summary>

Some protocols open a second connection on a port they agree on during the first. The File Transfer Protocol (FTP) is the classic case: commands travel on one connection and files on another. A filter that only reads headers can't tell that second connection from a stranger's.

The tracker solves it with **helpers**. A helper reads the control connection, spots the message that announces the coming port, and writes down an **expectation**: a connection that should appear soon. If one arrives that fits, its state is related, not new. An expectation lives only for a limited time ([Neira Ayuso, 2006](https://people.netfilter.org/pablo/docs/login.pdf)). The price is that the firewall now has to understand a piece of the application's own language. By the lesson's own reasoning, a control conversation that is encrypted would leave the helper nothing to read.

</details>

```show
title: srv1's input chain judges three packets
text: The same short ruleset meets a new web connection, a later packet of that connection, and a new connection to a port nobody allowed.
simplifies: srv1's real input chain from hostnet-firewall-nftables, rules numbered for the card. The tracker's table and the reply packets are left out.
scene:
  type: table
  from: "hostnet-firewall-nftables srv1 ruleset; nft(8) ct state, verdicts, policy"
tables:
  "srv1: chain input":
    columns: [rule, matches, verdict]
    rows:
      - ["1", "ct state established,related", accept]
      - ["2", "ct state invalid", drop]
      - ["3", "iif \"lo\"", accept]
      - ["4", "icmp, ipv6-icmp", accept]
      - ["5", "tcp dport 80", accept]
      - ["6", "counter (no verdict)", go on]
      - [policy, "end of the chain", drop]
  "packets":
    columns: [packet, ct state, decided by, result]
    rows: []
simulate:
  - caption: "ws1 (192.168.10.20) opens a web connection to srv1: a TCP SYN to port 80. The tracker has never seen this conversation, so its state is new. Rules 1 to 4 don't match."
    tables: {"packets": {set: [["A: SYN to port 80", new, "?", "?"]]}}
    mark: {"srv1: chain input": {"1": muted, "2": muted, "3": muted, "4": muted}}
  - caption: "Rule 5 matches TCP port 80 and says accept. The chain ends for this packet, and the tracker records the new conversation."
    tables: {"packets": {set: [["A: SYN to port 80", new, rule 5, accepted]]}}
    mark: {"srv1: chain input": {"5": ok}, "packets": {"A: SYN to port 80": ok}}
  - caption: "srv1 answers, and ws1 sends its next packet. The conversation has now seen packets both ways, so this one is established. Rule 1 accepts it; rules 2 to 6 are never read."
    tables: {"packets": {set: [["B: next packet of A", established, rule 1, accepted]]}}
    mark: {"srv1: chain input": {"1": ok, "5": muted}, "packets": {"B: next packet of A": ok}}
  - caption: "ws1 tries SSH, a SYN to port 22. It is new, so rule 1 doesn't match, and no rule names port 22. Rule 6 only counts it, because a counter has no verdict."
    tables: {"packets": {set: [["C: SYN to port 22", new, "?", "?"]]}}
    mark: {"srv1: chain input": {"1": muted, "6": warn}}
  - caption: "The packet reaches the end of the chain, and the policy drops it. ws1 gets no answer at all. In the end, one state rule let every reply in, and one rule per service decided the rest."
    tables: {"packets": {set: [["C: SYN to port 22", new, policy, dropped]]}}
    mark: {"srv1: chain input": {policy: bad, "6": muted}, "packets": {"C: SYN to port 22": bad}}
```

```quiz
question: "Someone deletes rule 1 (`ct state established,related accept`) from srv1's chain and keeps the drop policy. What breaks first?"
choices:
  - text: "Nothing: rule 5 still lets the web in"
    why: "Rule 5 matches packets to port 80. The client's later packets still match it, but srv1's own outgoing connections get no replies back in."
  - text: "Replies to connections srv1 opens itself, such as its name lookups, are dropped by the policy"
    correct: true
    why: "A reply arrives at input like any other packet. Without the state rule, no rule matches it, so the policy drops it."
  - text: "srv1 can no longer send packets, because output also needs the state rule"
    why: "srv1's output chain has policy accept, so its packets leave. It is the answers coming back that die."
```

## Tables, chains, priorities and verdicts

**The plain idea.** Rules are grouped like a book: tables hold chains, and chains hold rules, read top to bottom. A chain becomes active by being attached to a hook. Two different chains can sit on the same hook, and then the order between them matters as much as the order inside each one.

In nftables, a table is "a container for chains, sets and stateful objects" (nft(8)). A **base chain** is "an entry point for packets from the networking stack". Its header must give a type, a hook and a priority, like this line from `hostnet-firewall-nftables`:

```text
type filter hook input priority filter; policy drop;
```

| Word | Meaning (nft(8)) |
|---|---|
| `type filter` | the chain type to use when in doubt; `nat` rewrites addresses, and `route` works only at the output hook |
| `hook input` | the hook the chain is attached to |
| `priority filter` | the order among chains on the same hook: lower numbers run first, and `filter` is 0 |
| `policy drop` | the verdict for a packet that reaches the end; the default is `accept` |

The standard priority names, from lowest (first) to highest, are `raw` (−300), `mangle` (−150), `dstnat` (−100), `filter` (0), `security` (50) and `srcnat` (100).

### Verdicts

A rule's **verdict** says what happens next (nft(8), "Verdict statements"):

| Verdict | What it does |
|---|---|
| `accept` | ends evaluation of the current base chain |
| `drop` | drops the packet and ends evaluation of the whole ruleset |
| `reject` | sends an error back (by default ICMP port unreachable), then drops |
| `jump CHAIN` | runs a regular chain, then comes back to the next rule |
| `goto CHAIN` | runs a regular chain and doesn't come back |
| `return` | ends the current chain and goes back to the one that jumped |

The first two rows hide the most important rule in this lesson. **Accept is local, drop is final.** An accept ends only the chain it's in; another base chain on the same hook still judges the packet. A drop ends everything. The firewalld project says the same about its own table: a packet another chain accepted is still checked by firewalld, but after a drop "no other hooks will process the packet".

**Why this way round?** The manual states the rule without giving a reason. What follows is the lesson's own reasoning. If accept were final, any program could open a hole in everyone else's policy just by running first. Because only drop is final, each table can take traffic away but none can force it through, and a disagreement between two tables ends with the door shut. You pay in surprise: an accept that is plainly there, plainly matching, and still not enough.

It also puts priority in its place. People often reach for a lower number to make their accept "win", and it never does. nft(8) says the order of base chains matters for the final decision only when one of them changes the packet or its metadata, as address translation does ([nft(8), "Overall evaluation of the ruleset"](https://www.netfilter.org/projects/nftables/manpage.html)).

```show
title: Two base chains on one hook
text: Two tables each attach a chain to the input hook. Watch an SSH packet meet both.
simplifies: Two illustrative tables with standard priority names from nft(8); real tables would hold more rules.
scene:
  type: table
  from: "nft(8) priorities and verdicts; firewalld.org, the nftables backend (2018)"
tables:
  "chains on hook input":
    columns: [chain, priority, rule for port 22, result]
    rows:
      - ["inet mine input", "filter (0)", "tcp dport 22 accept", "?"]
      - ["inet other input", "security (50)", "(none); policy drop", "?"]
simulate:
  - caption: "Both chains hang on the input hook. Lower priority runs first, so the chain at filter (0) sees the packet before the one at security (50)."
    mark: {"chains on hook input": {"inet mine input": info}}
  - caption: "A new SSH connection arrives. The first chain accepts it, and its admin thinks the port is open. But accept only ends this base chain."
    tables: {"chains on hook input": {set: [["inet mine input", "filter (0)", "tcp dport 22 accept", accepted]]}}
    mark: {"chains on hook input": {"inet mine input": ok}}
  - caption: "The second chain now judges the same packet. No rule matches port 22, and its policy drops it. A drop is final."
    tables: {"chains on hook input": {set: [["inet other input", "security (50)", "(none); policy drop", dropped]]}}
    mark: {"chains on hook input": {"inet other input": bad}}
  - caption: "In the end, the connection fails even though one ruleset accepted it. A packet gets through only when every base chain on its path lets it pass."
    mark: {"chains on hook input": {"inet mine input": muted}}
```

### Families

An nftables table also has a **family**, which picks the traffic it sees (nft(8)): `ip` for IP version 4 (IPv4), `ip6` for IPv6, `inet` for both at once, `arp` for ARP packets, `bridge` for packets crossing a bridge, and `netdev` for one device's ingress and egress. Because `inet` covers both, one table can protect a dual-stack server, one that uses IPv4 and IPv6 side by side; iptables needed two commands, `iptables` and `ip6tables`, for the same job. The danger in two commands is forgetting the second. A server can look closed when tested over IPv4 while the same port stands open over IPv6, because nobody wrote that half.

```quiz
question: "A host has a table that accepts port 443 at priority 0 and another table whose input chain has policy drop at priority 10, with no rule for 443. A colleague says the first table wins because it runs first. Is that right?"
choices:
  - text: "Yes: the first accept decides the packet's fate"
    why: "An accept ends only the base chain it is in. The second chain still judges the packet."
  - text: "No: the second chain drops it, because the packet must pass every base chain on the hook"
    correct: true
    why: "Accept is local and drop is final, so the drop policy at priority 10 ends the packet."
  - text: "No: the higher priority number always wins"
    why: "Priority sets only the order. The drop wins because a drop ends everything, not because 10 is larger."
```

## iptables: the legacy model, and its two back ends

**The plain idea.** iptables is the command most guides still show. It came with a fixed shape: a few built-in tables, each with built-in chains named after the hooks. You add rules to those chains; you don't design the tables yourself.

iptables(8) describes the tables. Each one exists for one job:

| Table | Built-in chains | Job |
|---|---|---|
| `filter` (the default) | INPUT, FORWARD, OUTPUT | accept or drop |
| `nat` | PREROUTING, INPUT, OUTPUT, POSTROUTING | address translation |
| `mangle` | PREROUTING, INPUT, FORWARD, OUTPUT, POSTROUTING | changing packet fields |
| `raw` | PREROUTING, OUTPUT | mainly exemptions from connection tracking |
| `security` | INPUT, OUTPUT, FORWARD | Mandatory Access Control (MAC) networking rules, such as SECMARK |

Targets play the role of verdicts: ACCEPT lets the packet through, DROP drops it "on the floor", RETURN goes back to the calling chain, and a chain's name jumps to it. A built-in chain's **policy** decides a packet that reaches the end, and it must be ACCEPT or DROP.

**Why several tables?** At first there was a separate tool just for translation, called ipnatctl. A framework of multiple tables made iptables general enough to do every job, and the separate tool was dropped ([netfilter.org, project history](https://www.netfilter.org/about.html)).

<details class="deeper"><summary>Going deeper: the night that gave iptables its tables</summary>

In November 1999 Russell made a detour to Montreal to see Marc Boucher, a contributor to the project, and the two spent a whole night working out the framework of multiple tables ([netfilter.org, project history](https://www.netfilter.org/about.html)).

</details>

The split follows what each job does to a packet. The filter table "should never alter packets", only judge them. The nat table sees just the first packet of each connection, and its answer is then applied to the rest ([Netfilter Hacking HOWTO, §3.2](https://www.netfilter.org/documentation/HOWTO/netfilter-hacking-HOWTO-3.html)). That second fact has a practical edge: a rule in the nat table never sees the later packets of a connection, so filtering belongs in filter.

### Reading the rules

To read a host's iptables rules, you'd run this on your own Debian or Red Hat Enterprise Linux (RHEL) machine, as root:

```text
iptables -L -n -v
```

| Part | Meaning (iptables(8)) |
|---|---|
| `-L` | list the rules of every chain in the table; without `-t`, the table is `filter` |
| `-n` | print addresses and ports as numbers, which avoids slow reverse Domain Name System (DNS) lookups |
| `-v` | add the interface names, rule options, and packet and byte counters; big counts get a K, M or G suffix (`-x` prints exact values) |

The counters are the useful part. A rule whose count never rises never matched anything, so it is in the wrong place or behind an earlier rule. To see the `nat` table, add `-t nat`. For a copy you can save or compare, `iptables-save` dumps the tables "in easily parseable format" (iptables-save(8)); `-c` adds the counters, and `iptables-restore` loads such a dump back.

### iptables-nft and iptables-legacy

Here is the twist. The `iptables` command now comes in two builds that look the same. **iptables-legacy** writes into the old **x_tables** back end. **iptables-nft** takes the same commands but "hook[s] to the nf_tables kernel subsystem" (xtables-nft(8)). Debian has defaulted to the nft build since Debian 10 "Buster", and `update-alternatives` switches between them (Debian wiki, nftables).

Why keep an old command on a new engine? Because so much depends on it. When nftables was proposed, LWN warned that breaking every existing iptables configuration would be "disruptive and expensive" ([LWN, 2009](https://lwn.net/Articles/324989/)). So when the project was revived after a pause, a dependable compatibility layer for existing firewalls was at the top of the list, and LWN expected both mechanisms to share the kernel for years ([LWN, 2013](https://lwn.net/Articles/564095/)). That choice spared people a rewrite. Its cost is the puzzle in this section: one command name, two possible destinations.

To tell which one a host runs, ask for the version. xtables-nft(8) shows the answer:

```text
iptables -V
iptables v1.7 (nf_tables)
```

`(nf_tables)` names the back end; the legacy build uses the old interface instead. On a fresh machine where iptables-nft has only listed its rules, xtables-nft(8) shows that `nft list ruleset` already sees iptables' tables, starting like this:

```text
table ip filter {
     chain INPUT {
          type filter hook input priority 0; policy accept;
     }
```

That's the iptables model drawn in nftables terms: a table named `filter` in the `ip` family, and a base chain called INPUT on the input hook at priority 0. The nft build has a second gain: "rule additions and deletions are always atomic". The legacy build had to read the whole ruleset from the kernel, change it, and load it all back for every single rule.

```show
title: Which listing shows which rule
text: Three tools write one rule each. Then three listings try to find all three.
simplifies: One rule per tool; the hooks, the tables and ip6tables are left out.
scene:
  type: table
  from: "xtables-nft(8): nf_tables back end, iptables-legacy-save reads x_tables; nft(8) list ruleset"
tables:
  "rules on one host":
    columns: [written with, back end, nft list ruleset, iptables-nft -L, iptables-legacy -L]
    rows:
      - ["nft add rule ...", nf_tables, "?", "?", "?"]
      - ["iptables-nft -A ...", nf_tables, "?", "?", "?"]
      - ["iptables-legacy -A ...", x_tables, "?", "?", "?"]
simulate:
  - caption: "Three tools each add one rule. Two write to nf_tables; iptables-legacy writes to x_tables, a separate part of the kernel."
    mark: {"rules on one host": {"iptables-legacy -A ...": {"back end": warn}}}
  - caption: "nft list ruleset prints the nf_tables ruleset. It shows the native rule and the iptables-nft rule, which appears as a table like ip filter."
    tables: {"rules on one host": {set: [["nft add rule ...", nf_tables, shown, "?", "?"], ["iptables-nft -A ...", nf_tables, "shown (table ip filter)", "?", "?"]]}}
  - caption: "iptables-nft -L also lists from nf_tables, so it shows its own rule. A native nft rule isn't in an iptables table, so iptables-nft -L doesn't list it."
    tables: {"rules on one host": {set: [["nft add rule ...", nf_tables, shown, no, "?"], ["iptables-nft -A ...", nf_tables, "shown (table ip filter)", shown, "?"]]}}
  - caption: "Neither nf_tables listing reaches x_tables. Only iptables-legacy -L, or iptables-legacy-save, shows the legacy rule."
    tables: {"rules on one host": {set: [["nft add rule ...", nf_tables, shown, no, no], ["iptables-nft -A ...", nf_tables, "shown (table ip filter)", shown, no], ["iptables-legacy -A ...", x_tables, no, no, shown]]}}
    mark: {"rules on one host": {"iptables-legacy -A ...": {"iptables-legacy -L": warn}}}
  - caption: "In the end, no single listing showed all three rules, yet all three judge packets. That's why mixing tools confuses people: the rule that drops your traffic can be in a listing you didn't run."
    mark: {"rules on one host": {"iptables-legacy -A ...": bad}}
```

The Debian wiki's answer to "can I mix them?" is "No, unless you know what you are doing." To move a legacy ruleset over, xtables-nft(8) shows `iptables-legacy-save` piped into `iptables-nft-restore`, or into `iptables-translate-restore` to see the rules in nft syntax.

```quiz
question: "On an Ubuntu host, `nft list ruleset` shows an empty input chain with policy accept, but a port is still blocked. What do you check next?"
choices:
  - text: "Nothing more: an empty accept chain means no firewall is blocking"
    why: "nft lists only nf_tables. Rules in the legacy x_tables back end don't appear there and still judge packets."
  - text: "`iptables -V` and the legacy listing, to see whether rules live in x_tables"
    correct: true
    why: "If some tool wrote with iptables-legacy, its rules are only visible to iptables-legacy -L or iptables-legacy-save."
  - text: "Reboot, because the kernel is out of step with nft"
    why: "The listing is accurate for nf_tables. The missing rules are in another back end, and a reboot hides the evidence."
```

## nftables: one ruleset, sets and maps

**The plain idea.** iptables was really four tools (`iptables`, `ip6tables`, `arptables`, `ebtables`), each with its own copy of the same code. nftables "replaces the multiple netfilter implementations with a single packet filtering engine" (LWN, 2013). You write one ruleset, in one syntax, for every family, and you shape the tables yourself.

**Why start again?** The old kernel code knew too much. It had one module to extract port numbers from UDP packets and a different one for TCP ([LWN, 2009](https://lwn.net/Articles/324989/)). Netfilter's maintainer at the time estimated some 10,000 lines of duplicated filtering code.

Worse, the format used between the command and the kernel was also the kernel's internal format, which made either one hard to change. LWN called escaping that interface arguably the most important motive ([LWN, 2009](https://lwn.net/Articles/324989/)).

The answer was to move the knowledge out of the kernel. The kernel gets a small virtual machine with a few basic operations, and the command translates your readable rule into them. The cost was one more bytecode interpreter in the kernel ([LWN, 2013](https://lwn.net/Articles/564095/)).

<details class="deeper"><summary>Going deeper: nftables, released, paused and revived</summary>

nftables, first released in public in March 2009, came after all the generations above. Its author was Patrick McHardy, then netfilter's maintainer, and the estimate of duplicated code is his ([LWN, 2009](https://lwn.net/Articles/324989/)). After July 2010 the work stood still for more than two years, until Pablo Neira Ayuso picked it up in October 2012 ([LWN, 2013](https://lwn.net/Articles/564095/)).

</details>

<details class="deeper"><summary>Going deeper: what a rule becomes inside the kernel</summary>

You write "destination address is 192.168.0.1". The kernel never sees that sentence. It receives two small steps: load four bytes, starting 16 bytes into the network header, into a register; then compare the register with the given value ([LWN, 2009](https://lwn.net/Articles/324989/)). Nothing in those steps says "IPv4" or "destination address". Only the command knows that those four bytes hold one.

That's the point of the design: LWN reports that moving the protocol knowledge to user space simplifies the in-kernel code and gives all protocols more consistent treatment. In the lesson's own reading, a new protocol field then needs only a new offset for the command to learn. Listing works the other way: nftables has a built-in decompilation facility that recreates readable rules from the kernel's configuration.

</details>

The netfilter project says nftables is available "since Linux kernel 3.13", and Debian made it the default framework in Debian 10. Three properties matter day to day.

**One ruleset, read and written whole.** `nft list ruleset` prints every table, and "by design" its output can be fed back to `nft -f` (nft(8)). A file that starts with `flush ruleset` replaces everything, which "will remove all tables and whatever they contain" (nft(8)), so the file says exactly what the host runs.

**Atomic changes.** The nftables interface allows "the atomic replacement of one or more rules with a single netlink transaction" (LWN). Either the whole change applies, or none of it does, so there's no moment where half the old rules are gone.

Picture the alternative on a busy server: a script clears the rules, then adds fifty back one by one. For that instant the host is either wide open or cut off, depending on the policy, and if line 30 has a typo it stays that way. `nft -c -f FILE` checks a file "without actually applying the changes" (nft(8)). `firewall-policy-objects` builds a change routine on this.

```show
title: A table, a base chain and two rules, built for real
text: Step through building a tiny input filter with nft in a throwaway PYITE lab container, then reading the whole ruleset back.
simplifies: "The chain's policy is accept, so this filter only shows the shape: a real one ends with policy drop. The container's own network namespace held it, and it was thrown away."
scene:
  type: terminal
  host: "root@container: /"
  prompt: "#"
  from: "throwaway docker run --rm --cap-add NET_ADMIN pyite/linux:latest (nftables from Debian 13)"
simulate:
  - caption: "A table in the inet family, which covers IPv4 and IPv6 at once. A command that works prints nothing."
    run:
      cmd: nft add table inet demo
      out: ""
  - caption: "In it, a base chain hooked to input at priority 0, with policy accept for anything no rule decides."
    run:
      cmd: nft add chain inet demo input "{ type filter hook input priority 0; policy accept; }"
      out: ""
  - caption: "The first rule accepts packets of connections already seen, which connection tracking recognizes."
    run:
      cmd: nft add rule inet demo input ct state established,related accept
      out: ""
  - caption: "The second accepts new connections to port 22, the Secure Shell (SSH) port."
    run:
      cmd: nft add rule inet demo input tcp dport 22 accept
      out: ""
  - caption: "nft list ruleset prints everything the host runs, in the syntax nft -f reads back. The number 0 comes back as its name, priority filter."
    run:
      cmd: nft list ruleset
      out: |
        table inet demo {
        	chain input {
        		type filter hook input priority filter; policy accept;
        		ct state established,related accept
        		tcp dport 22 accept
        	}
        }
      hl: {"type filter hook input priority filter; policy accept;": info, "ct state established,related accept": ok}
  - caption: "In the end, one listing shows the whole firewall, and you could save it to a file and load it again with nft -f."
    run:
      hl: {"tcp dport 22 accept": ok}
```

**Sets and maps.** A **set** is a list of values that a rule matches in one lookup. An anonymous set is written inline, like `{ icmp, ipv6-icmp }` in srv1's rule 4, and can't be updated. A named set is defined once, referenced by name, and can be changed without touching the rules that use it. Flags shape it (nft(8)): `interval` lets it hold ranges such as networks, `timeout` lets elements expire, and `dynamic` lets the packet path itself add elements.

A **map** goes one step further and stores data under a key. A **verdict map** stores a verdict under each key, as in this example from nft(8):

```text
nft add rule ip filter input ip protocol vmap { tcp : jump tcp-chain, udp : jump udp-chain , icmp : jump icmp-chain }
```

| Part | Meaning |
|---|---|
| `nft add rule` | append one rule |
| `ip filter input` | to chain `input` of table `filter` in the `ip` family |
| `ip protocol` | the key: the packet's protocol field |
| `vmap { … }` | a verdict map: each key, a colon, then the verdict for it |
| `tcp : jump tcp-chain` | a TCP packet runs the regular chain `tcp-chain` next (and likewise for the User Datagram Protocol (UDP) and ICMP) |

One rule replaces three, and the kernel finds the right entry in one lookup instead of testing three rules in turn.

### ipset: the iptables-era answer

iptables had no sets, so blocking ten thousand addresses meant ten thousand rules, each tested in turn. **ipset** filled that gap. It maintains "IP sets in the Linux kernel" (ipset(8)) that can hold addresses, networks, ports, or pairs such as address and port, in types like `hash:ip`, `hash:net` and `bitmap:port`. An iptables rule then matches a whole set with the `set` match (`-m set --match-set NAME src`), and a set's entries can carry a timeout. nftables builds the same idea in: the Debian wiki notes that nftables has built-in sets, while for iptables there is "a separated tool: ipset".

The ipset project page names the two needs it serves: matching many addresses "at one swoop", and changing the list while the firewall runs without a performance penalty ([ipset home page](https://ipset.netfilter.org/)). In the lesson's view, the weak spot is that the list and the rules live in two tools, so there are two things to save, load and keep in step; building sets into nftables lets both sit in one file.

<details class="deeper"><summary>Going deeper: who wrote ipset</summary>

Jozsef Kadlecsik wrote ipset, building on an earlier tool called ippool ([ipset home page](https://ipset.netfilter.org/)).

</details>

<details class="deeper"><summary>Going deeper: swapping a set in one step</summary>

ipset can build a new set beside the live one and then exchange their names with `ipset swap` (ipset(8)), so the rule using the name switches lists in one step. With nftables, the same effect comes from a transaction: the new elements and the removal of the old ones load together, or not at all.

</details>

```quiz
question: "A blocklist of 50,000 addresses changes every hour. Which design keeps the ruleset short and the update safe?"
choices:
  - text: "One rule per address, reloaded with the rest of the firewall each hour"
    why: "That works, but every packet is tested against up to 50,000 rules in turn, and the reload replaces the whole firewall."
  - text: "One rule that matches a named set, with the hourly job updating only the set's elements"
    correct: true
    why: "The rule never changes; the set lookup is one step per packet, and the job touches only the list."
  - text: "An anonymous set inside the rule, edited in place each hour"
    why: "An anonymous set can't be updated; you would have to replace the whole rule. A named set is made for this."
```

## Front ends: firewalld and ufw, and one manager per host

**The plain idea.** Writing raw rules is like hand-wiring a building's door locks. A front end is a building management system: you say "the lobby door is open to visitors", and it wires the locks. The analogy stops at the wiring closet: the locks still exist, and if someone else rewires one by hand, the management system may overwrite it, or never notice it.

### firewalld

firewalld is "a service daemon with D-Bus interface" (firewalld.org), where D-Bus (Desktop Bus) is the message bus programs use to talk to it, so other software can ask it to open a port. It thinks in **zones**, where a zone "defines the trust level of the interface used for a connection", and **services**, a named "list of local ports, protocols and destinations" (firewalld(1)). It keeps a **runtime** configuration, which is what runs now, and a **permanent** one in files, which is loaded at start and on reload. The defaults it ships live in `/usr/lib/firewalld`, and your changes in `/etc/firewalld`.

**Why two configurations?** So that you can experiment without betting the server on it. You change the runtime side and test. If it's wrong, a reload puts the working permanent configuration back; if it's right, you save it ([firewalld.org, Runtime versus Permanent](https://firewalld.org/documentation/configuration/runtime-versus-permanent.html)). The same split causes a very common surprise. A port opened at runtime works all afternoon and is gone after the next reload, because nobody saved it. One exception, which the page notes: changed zone bindings are restored after a reload.

Its back end is nftables by default; the iptables back end is deprecated (firewalld.conf(5)). firewalld keeps all its rules in its own table, and on reload it "will only flush rules in the firewalld table" (firewalld.org, 2018). On AlmaLinux 10, `hostnet-firewall-firewalld` reads that table as `table inet firewalld`. With its default settings the table is "owned exclusively by firewalld" (firewalld.conf(5)), so don't edit it by hand.

A table of its own was one of the reasons for moving to nftables. With iptables, firewalld assumed "complete control" of the host's firewall, and a restart could wipe out rules that other tools had installed. With nftables it can keep to its own table and leave the rest alone ([firewalld.org, 2018](https://firewalld.org/2018/07/nftables-backend)). The lesson's own caution: rules firewalld doesn't own are also rules it doesn't manage, so look at the whole ruleset, not only its table.

<details class="deeper"><summary>Going deeper: when firewalld moved to nftables</summary>

Eric Garver described firewalld's move to nftables in 2018 ([firewalld.org, 2018](https://firewalld.org/2018/07/nftables-backend)).

</details>

To see what firewalld is doing on a RHEL or Fedora machine, you'd run:

```text
firewall-cmd --state
firewall-cmd --get-active-zones
firewall-cmd --list-all
```

| Command | What it prints (firewall-cmd(1)) |
|---|---|
| `--state` | whether the daemon is running; the exit code is 0 if it is, 252 if not |
| `--get-active-zones` | each zone in use, with the interfaces and source addresses bound to it |
| `--list-all` | everything enabled in a zone; with no `--zone=NAME`, the default zone |

These read the runtime configuration. Add `--permanent` to read the saved one. `--reload` loads the permanent configuration and keeps the tracker's state, so open connections survive, and `--runtime-to-permanent` saves what runs now. `hostnet-firewall-firewalld` walks through all of this.

### ufw

ufw, the Uncomplicated Firewall, is "the default firewall configuration tool for Ubuntu", and it is disabled at first (Ubuntu Server documentation). Its manual is clear about scope: it isn't meant to give "complete firewall functionality", just an easy way to add and remove simple rules. When enabled, its installation defaults are incoming deny, forward deny and outgoing allow, with state tracking for new incoming and forwarded connections (ufw(8)).

The reasoning behind it is on Ubuntu's wiki: iptables is complete and flexible, but becoming good at it takes time, and starting with it alone "can be a daunting task" ([Ubuntu wiki](https://wiki.ubuntu.com/UncomplicatedFirewall)). In the lesson's own words, a firewall that people find too hard may stay off. So ufw trades reach for ease: the common cases take one short command, and anything unusual sends you to its rules files.

<details class="deeper"><summary>Going deeper: when ufw arrived</summary>

Ubuntu introduced ufw in version 8.04 ([Ubuntu wiki](https://wiki.ubuntu.com/UncomplicatedFirewall)).

</details>

ufw is "in part a front-end for iptables-restore" (ufw-framework(8)). Its rules live in files under `/etc/ufw`: `before.rules`, then `user.rules`, which holds the rules you add with the `ufw` command, then `after.rules`, evaluated in that order. `/etc/default/ufw` holds the high-level settings, such as `DEFAULT_FORWARD_POLICY`. Because it loads through iptables-restore, its rules land in whichever back end the host's `iptables` points at.

On an Ubuntu machine you'd check it with:

```text
ufw status verbose
```

`status` shows whether the firewall is on and the rules added with the `ufw` command; `verbose` adds "extra information". ufw(8) shows what `ufw status` prints for four example rules:

```text
To                         Action      From
--                         ------      ----
Anywhere on eth0           ALLOW       192.168.0.0/16
10.0.0.0/8                 ALLOW OUT   Anywhere on eth1
10.0.0.0/8 on eth1         ALLOW FWD   192.168.0.0/16 on eth0
Anywhere                   LIMIT       Anywhere                   # SSH port
```

- **To** and **From** are the destination and the source; `Anywhere` means any address, IPv4 or IPv6.
- **Action** is the verdict and the direction. A plain `ALLOW` is incoming, `ALLOW OUT` outgoing, and `ALLOW FWD` routed through the host.
- `LIMIT` allows the connection but denies an address that opens "6 or more connections within 30 seconds", a guard for SSH; `# SSH port` is the rule's comment.

The status "does not show rules from the rules files in /etc/ufw". For the full picture, `ufw show raw` prints the tables as iptables lists them.

```show
title: Which tool writes into which back end
text: Every front end ends in the kernel. Build the tree from the bottom up and see where each tool's rules land.
simplifies: The common defaults only. firewalld's deprecated iptables back end and Docker's own rules are left out.
scene:
  type: tree
  layout: outline
  from: "xtables-nft(8); firewalld.conf(5); ufw-framework(8); jail.conf(5); Debian wiki nftables"
  nodes:
    - {id: k, label: netfilter hooks}
    - {id: nft-api, parent: k, label: nf_tables back end}
    - {id: nftcmd, parent: nft-api, label: nft command, hidden: true}
    - {id: fwd, parent: nft-api, label: firewalld, hidden: true}
    - {id: iptnft, parent: nft-api, label: iptables-nft, hidden: true}
    - {id: ufw, parent: iptnft, label: ufw (iptables-restore), hidden: true}
    - {id: f2b, parent: iptnft, label: fail2ban (iptables), hidden: true}
    - {id: xt, parent: k, label: x_tables back end}
    - {id: iptleg, parent: xt, label: iptables-legacy, hidden: true}
simulate:
  - caption: "At the bottom, the kernel's hooks, fed by two back ends: nf_tables, and the older x_tables."
    mark: {nft-api: {text: current, tone: ok}, xt: {text: legacy, tone: muted}}
  - caption: "The nft command writes nftables rules straight into nf_tables. So does firewalld, whose default back end is nftables, in a table of its own."
    add: [nftcmd, fwd]
    mark: {fwd: {text: own table, tone: info}}
  - caption: "iptables-nft takes iptables' commands but writes into nf_tables too. iptables-legacy, the old build, writes into x_tables."
    add: [iptnft, iptleg]
    mark: {iptleg: {text: invisible to nft, tone: warn}}
  - caption: "ufw loads its rules with iptables-restore, and fail2ban's default ban action uses iptables. Both land where the host's iptables points: here, the nft build."
    add: [ufw, f2b]
  - caption: "In the end, almost everything reaches the same hooks through nf_tables. Two managers on one host write rules into the same path, and each one's drop is final for the other."
    mark: {ufw: {text: one manager, tone: ok}, fwd: {text: or this one, tone: ok}}
```

### One manager per host

Pick one manager and let it own the firewall: firewalld on RHEL and Fedora, ufw or plain nftables on Debian and Ubuntu. Two managers each believe they own the rules. One reloads and rebuilds its view while the other's rules still drop packets, and neither status command shows the other's rules. Other programs that add rules, such as virtualization or container tools, should go through the one manager. The Debian wiki notes that firewalld "integrates pretty well" with libvirt, Podman, fail2ban and Docker.

### fail2ban

**fail2ban** isn't a firewall manager of its own: it's a watcher that uses one. Its README says it "scans log files like /var/log/auth.log and bans IP addresses conducting too many failed login attempts", by updating the firewall rules to reject new connections from them for a set time.

A **jail** ties a log filter to a ban action. `maxretry` failures within `findtime` ban an address for `bantime` (jail.conf(5)). The default `banaction` is `iptables-multiport`, so on a host managed by firewalld or nftables you'd pick the matching action instead, keeping one manager.

fail2ban also says what it can't do: it "cannot eliminate the risk presented by weak authentication". Its README recommends two-factor or public key authentication instead, which `hardening-ssh-server` sets up for SSH.

```quiz
question: "A RHEL server runs firewalld. A colleague also enables a second firewall service with its own drop policy to block one address. What is the likely result?"
choices:
  - text: "The two merge cleanly, because both write to nf_tables"
    why: "They share a back end, but each keeps its own chains. Neither knows the other's rules, and either one's drop is final."
  - text: "Traffic firewalld allows may still be dropped by the other service, and firewall-cmd won't show why"
    correct: true
    why: "A packet must pass every base chain on its hook. firewall-cmd lists only firewalld's zones, not the other table."
  - text: "firewalld deletes the other service's rules at its next reload"
    why: "firewalld flushes only its own table on reload. The other rules stay, which is exactly what makes them hard to find."
```

## What goes wrong and how you'd see it

**The plain idea.** Almost every firewall mystery is one of two questions: "is the rule at the hook this packet passes?" and "is there another rule I'm not seeing?" Ask them in that order.

| Symptom | Likely cause | How you'd see it |
|---|---|---|
| a rule exists, but traffic ignores it | wrong hook (input instead of forward), or an earlier rule decides first | the rule's counter stays at 0 (`iptables -L -n -v`, or a `counter` in nft) |
| traffic is blocked, but the listing shows nothing | the rule is in another back end or another manager's table | `iptables -V`; `iptables-legacy-save`; `nft list ruleset` for every table |
| an accept rule is right, yet packets die | another base chain on the same hook drops them | `nft list ruleset`: look for more than one chain on that hook |
| a port opened yesterday is closed today | a runtime change was lost on reload or reboot | firewalld: compare `--list-all` with `--permanent --list-all` |
| replies to the host's own connections fail | no `established,related` rule before a drop policy | a counter rule just before the policy rises with every reply |
| enabling a firewall over SSH cuts you off | the new policy dropped your session | ufw(8) warns that enabling can drop existing connections such as SSH |
| ufw shows a rule that seems not to apply | a rule in `before.rules` decides first | `ufw status` doesn't show the rules files; `ufw show raw` does |

Two habits prevent most of these. Before you change anything, find out which manager owns the host and which back end `iptables` uses. And add a counter where you expect a packet, then watch it rise.

<details class="deeper"><summary>Going deeper: why drop and reject look different from the client</summary>

A `drop` sends nothing back, so the client waits until it gives up. A `reject` sends an error, by default ICMP port unreachable in both nftables and iptables, or a TCP reset when you ask for one (`reject with tcp reset`, `--reject-with tcp-reset`). In iptables, REJECT works only in INPUT, FORWARD and OUTPUT, and in chains they call (iptables-extensions(8)). `hostnet-firewall-nftables` and `hostnet-firewall-firewalld` show how a port test tells "no answer" from "rejected".

Which should you choose? Silence hinders strangers. The Nmap scanner's manual says silent ports frustrate attackers because they reveal so little, and that they slow a scan "dramatically", since each lost probe has to be retried in case the network merely lost it ([Nmap, Port Scanning Basics](https://nmap.org/book/man-port-scanning-basics.html)). But your own users suffer the same way: a program that hits a silent drop hangs, and whoever investigates can't tell a firewall from a broken cable. The lesson's own habit is to drop at the edge, where the callers are strangers, and reject inside, where they are colleagues.

</details>

## Summary

- Every Linux firewall ends in netfilter, which stops each packet at fixed hooks. A packet for the host passes input, one passing through passes forward, and one the host sends passes output.
- A rule only judges packets at the hook its chain is attached to. A rule at the wrong hook is valid, draws no complaint, and never matches.
- Connection tracking gives every packet a state. One early rule for established and related packets accepts the replies, so the other rules judge only the first packet of each conversation. Tracking by itself filters nothing.
- Accept is local and drop is final. A packet gets through only when every base chain on its path lets it pass, and priority only sets the order in which they are asked.
- The iptables command comes in two builds. The nft build writes to nf_tables and the legacy build to x_tables, and a listing of one back end doesn't show the rules in the other.
- nftables keeps one ruleset for all families and applies a change whole or not at all. A named set lets one rule match a long list that changes without touching the rule.
- firewalld, ufw and fail2ban all end in the same hooks. Pick one manager per host, because each one's drops bind the other and neither one's status shows the other's rules.
- When a rule seems to be ignored, ask first whether it sits at the hook the packet passes, then whether there is another rule you aren't seeing.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Netfilter | The packet filtering framework in the Linux kernel | The big picture |
| Hook | A fixed point on a packet's path through the kernel where rules can run | Hooks: where the kernel asks |
| Connection tracking | Netfilter's memory of each conversation, which gives every packet a state | Connection tracking: why stateful rules are short |
| Base chain | A chain attached to a hook, with a type and a priority | Tables, chains, priorities and verdicts |
| Priority | The order among chains on the same hook; lower numbers run first | Tables, chains, priorities and verdicts |
| Policy | The verdict for a packet that reaches the end of a base chain | Tables, chains, priorities and verdicts |
| Verdict | What a rule decides about a packet, such as accept or drop | Verdicts |
| Family | What kind of traffic an nftables table sees | Families |
| Back end | The kernel interface a tool writes to: nf_tables or the legacy x_tables | iptables-nft and iptables-legacy |
| Atomic change | A change that applies whole or not at all | nftables: one ruleset, sets and maps |
| Named set | A list of values defined once, matched in one lookup and changed without touching the rules | nftables: one ruleset, sets and maps |
| Front end | A tool that writes rules for you from a higher-level description | Front ends: firewalld and ufw, and one manager per host |

## Check your understanding

1. A packet arrives for a container behind a Linux host that forwards it. Which hooks does it pass on that host, and which chain should a filter rule for it go in?

   <details class="deeper"><summary>Answer</summary>

   Ingress and prerouting, then routing sends it on, so forward, then postrouting. A filter rule for it belongs in forward; input never sees it.

   </details>

2. Why can a stateful input chain list only the services a server offers, and nothing about replies?

   <details class="deeper"><summary>Answer</summary>

   Connection tracking marks every later packet of an allowed conversation as established, and related packets such as ICMP errors as related. One early rule accepts both, so the other rules only judge the first packet of each conversation.

   </details>

3. You add an accept rule in your own nftables table, but firewalld still blocks the port. Explain why, and say where the fix belongs.

   <details class="deeper"><summary>Answer</summary>

   An accept ends only its own base chain; firewalld's chain on the same hook still judges the packet, and its reject or drop is final. The fix belongs in firewalld, the host's one manager, for example by adding the service to the right zone.

   </details>

4. How would you find out whether a host's iptables rules live in nf_tables or x_tables, and why does it matter when you list rules?

   <details class="deeper"><summary>Answer</summary>

   Run `iptables -V`: `(nf_tables)` means the nft build. It matters because each listing reads only one back end: `nft list ruleset` and `iptables-nft -L` read nf_tables, and only the legacy tools read x_tables.

   </details>

5. An hourly job blocks a changing list of addresses. Why is a named set better than one rule per address?

   <details class="deeper"><summary>Answer</summary>

   The rule that uses the set never changes, and a set is matched in one lookup instead of one test per rule. The job updates only the set's elements, and nftables applies the change as one transaction.

   </details>

## Where you'll see this

- `hostnet-primer`: who configures a Linux host's network, and the first look at hooks and firewalld.
- `services-reading-netfilter-conntrack`: the conntrack table, its timers and NAT, in depth.
- `hostnet-firewall-nftables`: srv1's input chain, the ruleset in the second card, written and saved.
- `hostnet-firewall-firewalld`: zones, services, runtime and permanent, and firewalld's own nftables table.
- `hostnet-firewall-forwarding-nat`: the forward hook and NAT at prerouting and postrouting on a gateway.
- `hostnet-firewall-reverse-proxy`: what a proxy adds once the firewall lets the traffic in.
- `firewall-policy-objects`: named sets and one atomic reload as a change routine.
- `hostnet-linux-stack`: the path from socket to network card that the hooks sit on.
- `hostnet-troubleshooting`: finding the layer where a host's traffic dies.
- `hardening-ssh-server`: key-only SSH, the real fix behind fail2ban's bans.

## Reference

- [nft(8)](https://www.netfilter.org/projects/nftables/manpage.html): address families and their hooks, ingress in `inet` since Linux 5.10, base chains, chain types, standard priorities, policies, verdict statements, the reject statement, `ct state`, sets and their flags, maps and verdict maps, `list ruleset`, `flush ruleset`, `-c`/`--check` (Hooks; Tables, chains, priorities and verdicts; nftables; What goes wrong)
- [netfilter.org, the nftables project](https://www.netfilter.org/projects/nftables/index.html): replaces {ip,ip6,arp,eb}tables, available since Linux 3.13 (nftables)
- [LWN.net, "The return of nftables" (2013)](https://lwn.net/Articles/564095/): one packet filtering engine for all families, atomic replacement of rules in one netlink transaction, sets and maps, the pause after 2010, the compatibility layer (iptables; nftables and its Going deeper)
- [LWN.net, "Nftables: a new packet filtering engine" (2009)](https://lwn.net/Articles/324989/): the first public release, duplicated code, the old kernel interface as the main motive, what a rule compiles to (iptables; nftables and its Going deeper)
- Rusty Russell, ["Linux 2.4 Packet Filtering HOWTO"](https://www.netfilter.org/documentation/HOWTO/packet-filtering-HOWTO.txt), netfilter.org: the generations of Linux packet filters and who wrote them (Introduction)
- Rusty Russell, "Linux netfilter Hacking HOWTO", netfilter.org, [chapter 1](https://www.netfilter.org/documentation/HOWTO/netfilter-hacking-HOWTO-1.html) and [chapter 3](https://www.netfilter.org/documentation/HOWTO/netfilter-hacking-HOWTO-3.html): what was wrong with ipchains, one place to filter each packet, the jobs of the filter and nat tables (Hooks; iptables)
- [netfilter.org, About the project](https://www.netfilter.org/about.html): the project's history and the origin of the multiple tables (iptables and its Going deeper)
- Pablo Neira Ayuso, ["Netfilter's connection tracking system"](https://people.netfilter.org/pablo/docs/login.pdf), ;login: vol. 31, no. 3, June 2006: what an entry stores, tracking versus filtering, helpers and expectations (Connection tracking)
- [Linux kernel, Netfilter conntrack settings](https://docs.kernel.org/networking/nf_conntrack-sysctl.html): default timeouts for TCP and UDP, the table's maximum size (Connection tracking)
- [iptables(8)](https://man7.org/linux/man-pages/man8/iptables.8.html): the filter, nat, mangle, raw and security tables and their chains, targets, policies, `-L`, `-n`, `-v`, `-x`, `-t` (iptables)
- [iptables-extensions(8)](https://man7.org/linux/man-pages/man8/iptables-extensions.8.html): the conntrack states, the `set` match, the REJECT target and its defaults, LOG (Connection tracking; ipset; What goes wrong)
- [iptables-save(8)](https://man7.org/linux/man-pages/man8/iptables-save.8.html) and [iptables-restore(8)](https://man7.org/linux/man-pages/man8/iptables-restore.8.html): dumping and loading tables, `-c` counters (iptables)
- [xtables-nft(8)](https://man7.org/linux/man-pages/man8/xtables-nft.8.html): iptables-nft on the nf_tables back end, `iptables -V`, the example `nft list ruleset`, atomic additions, migrating from legacy (iptables; One manager per host)
- [Debian wiki, nftables](https://wiki.debian.org/nftables): the default since Debian 10, `update-alternatives` between nft and legacy, not mixing them, ipset, firewalld's integrations (iptables; nftables; One manager per host)
- [ipset(8)](https://ipset.netfilter.org/ipset.man.html): IP sets, set types, timeouts, `swap` (ipset)
- [IP sets, project home page](https://ipset.netfilter.org/): who wrote ipset, what it builds on and what it is for (ipset and its Going deeper)
- [firewalld.org, Runtime versus Permanent](https://firewalld.org/documentation/configuration/runtime-versus-permanent.html): trying a change at runtime and going back with a reload (firewalld)
- [Ubuntu wiki, Uncomplicated Firewall](https://wiki.ubuntu.com/UncomplicatedFirewall): why ufw exists, and its arrival in Ubuntu 8.04 (ufw and its Going deeper)
- [Nmap Reference Guide, Port Scanning Basics](https://nmap.org/book/man-port-scanning-basics.html): what silent, filtered ports do to a scan (What goes wrong)
- [firewalld concepts](https://firewalld.org/documentation/concepts.html), [firewalld(1)](https://firewalld.org/documentation/man-pages/firewalld.html) and [firewalld.conf(5)](https://firewalld.org/documentation/man-pages/firewalld.conf.html): daemon with a D-Bus interface, zones, services, runtime and permanent, configuration directories, nftables back end by default, table ownership (firewalld)
- [firewalld.org, "Using nftables in firewalld" (2018)](https://firewalld.org/2018/07/nftables-backend): rules in firewalld's own table, only that table flushed on reload, accept elsewhere still checked, a drop final (Tables, chains, priorities and verdicts; firewalld and its Going deeper)
- [firewall-cmd(1)](https://firewalld.org/documentation/man-pages/firewall-cmd.html): `--state` and its exit codes, `--get-active-zones`, `--list-all`, `--permanent`, `--reload`, `--runtime-to-permanent` (firewalld)
- [ufw(8), Ubuntu 24.04](https://manpages.ubuntu.com/manpages/noble/man8/ufw.8.html): installation defaults, `status` and its example output, `limit`, first match wins, `show raw`, the SSH warning (ufw; What goes wrong)
- [ufw-framework(8), Ubuntu 24.04](https://manpages.ubuntu.com/manpages/noble/man8/ufw-framework.8.html): iptables-restore, the rules files and their order, `/etc/default/ufw` (ufw)
- [Ubuntu Server documentation, Firewalls](https://ubuntu.com/server/docs/how-to/security/firewalls/): netfilter under every firewall, ufw as Ubuntu's default tool, disabled at first, `ufw status verbose` (The big picture; ufw)
- [fail2ban README](https://github.com/fail2ban/fail2ban/blob/master/README.md) and [jail.conf(5)](https://manpages.debian.org/testing/fail2ban/jail.conf.5.en.html): scanning logs and banning through the firewall, its limits, `maxretry`, `findtime`, `bantime`, the default `banaction` (fail2ban)
