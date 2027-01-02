# nftables: a server's input chain

## Introduction

**What it is.** A host firewall decides which packets may reach the programs on a machine. On Linux the
kernel's netfilter framework does the deciding, and **nftables** is the rule language and the `nft` command that
tell it what to decide. `hostnet-reading-netfilter` tells netfilter's full story: the generations of Linux packet
filters, and the front ends built on top. A server that filters nothing answers every port it listens on to
anyone who can reach it. This lab gives one server the rules it should have had from the start.

**Where it came from.** LWN's 2009 report on nftables, then newly released by the netfilter maintainer Patrick
McHardy, lists duplicated protocol code, doing the same thing for different protocols, among the reasons for replacing
iptables ([LWN, 2009](https://lwn.net/Articles/324989/)). Today nftables is the default firewalling framework in Debian, the
distribution `srv1` runs ([Debian wiki, nftables](https://wiki.debian.org/nftables)).

**Where this lab fits.** This is the first lab of the series on host firewalls, Network Address Translation (NAT) and proxies. You write
`srv1`'s input chain in `/etc/nftables.conf`. `hostnet-firewall-firewalld` then does the same the Red Hat way with
zones, `hostnet-firewall-ufw` hands `srv1` over to ufw, `hostnet-firewall-forwarding-nat` turns the office gateway
into a translator, and `hostnet-firewall-reverse-proxy` puts nginx in front of two web servers.

## Before you start

- `hostnet-primer`: what a packet filter on a host does, and the three hooks where it can stand (its section on
  filters, translators and proxies).
- `security-firewalls-stateful` (optional) takes stateful filtering much further; this lab writes one host's rules.

## Scenario

`srv1` is the office's Debian web server. It answers the web on port 80 and Secure Shell (SSH) on port 22. It
answers them to anyone on the office local area network (LAN), because nothing on it filters a single packet.

You give it a firewall in `/etc/nftables.conf`, in three steps:

1. Drop everything it doesn't name, but let the web and pings in.
2. Let SSH in from the administrator's workstation `ws1` only.
3. Make the rules come back at every boot.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (Debian 13, nftables 1.1.3) | the server you protect: nginx on 80, sshd on 22 | `eth1` `192.168.10.10/24` |
| `ws1` | Linux (Debian 13) | the administrator's workstation | `eth1` `192.168.10.20/24` |
| `gw1` | Linux (Debian 13) | the office gateway; here, just another address on the LAN | `eth2` `192.168.10.1/24`; `eth1` `203.0.113.1/24` |
| `el1` | Linux (AlmaLinux 10) | the second web server, used in `hostnet-firewall-firewalld` | `eth1` `192.168.10.11/24` |
| `ext1` | Linux (Debian 13) | a web server on the Internet, used in later labs | `eth1` `203.0.113.10/24` |
| `sw1` | Linux bridge | the LAN switch | — |

> **What's real here.** Each node is a small Linux container on the lab's virtual machine. `srv1`'s firewall is the
> real nftables in that virtual machine's kernel, so your rules accept, drop and count real packets, and the
> `nc`, `curl` and `ping` results are real traffic.

> **A few things are stand-ins:**
>
> - **No reboot.** A container can't be rebooted the way a server can. In Part 3, emptying the rules and restarting
>   `nftables.service` stands in for a boot.
> - **The Internet is a documentation range.** `203.0.113.0/24` is set aside for documentation
>   (Request for Comments (RFC) 5737), so `ext1` can stand in for the Internet. This lab doesn't use it.

> **Two details about the nodes:**
>
> - **`gw1` is just a client here.** In this lab it is only "someone else on the LAN" testing `srv1`'s ports.
> - **One extra listener.** The container runtime runs a small name service inside `srv1` on `127.0.0.11`. You'll
>   see it in `ss` output; it isn't part of the server.

## Concepts for this lab

### Netfilter hooks: where the kernel asks

Every packet a Linux host receives, sends or passes on goes through the kernel's **netfilter** framework. Picture
checkpoints on a road: netfilter stops the packet at fixed points called **hooks** and runs whatever rules are
attached there.

Three hooks matter for filtering (nft(8), "Address families"):

| Hook | Sees |
|---|---|
| `input` | packets delivered to the host itself |
| `forward` | packets the host routes on to someone else |
| `output` | packets the host's own programs send |

A server like `srv1` protects itself in `input`. `services-reading-netfilter-conntrack` walks through all five
hooks; this lab uses one.

Because input sees only packets for the host itself, and output only those the host makes, you can protect a server
without thinking about routing at all, as the lesson sees it. An older Linux firewall worked differently, as the
fold below tells.

<details class="deeper"><summary>Going deeper: the input chain before iptables</summary>

In the older ipchains firewall, the input chain saw every packet that arrived, even
those only passing through. Paul "Rusty" Russell, who wrote ipchains and founded the netfilter project that replaced it
with iptables, changed that: input now sees only packets for the host itself, and output only those the host makes
([Packet Filtering HOWTO, §10](https://www.netfilter.org/documentation/HOWTO/packet-filtering-HOWTO.txt)).

</details>

### nftables: tables, chains, rules

**nftables** is the rule language for those hooks, and `nft` is its command. Rules live in **chains**, and chains
live in **tables**, like lines in paragraphs in a document.

A table has a **family**, which says what traffic it sees (nft(8)):

- `ip`: Internet Protocol version 4 (IPv4) only;
- `ip6`: IPv6 only;
- `inet`: both at once. This lab uses `inet`.

One table for both versions closes an old trap. The previous generation, iptables, had separate commands per protocol
family, so the danger was: write the IPv4 rules, forget the IPv6 ones, and the server is half open. This lab's
server listens on both, as you'll see in Part 1, so it needs both covered.

A **base chain** is a chain attached to a hook. Its header line says everything about it:

```text
type filter hook input priority filter; policy drop;
```

| Word | What it means here |
|---|---|
| `type filter` | the chain may accept or drop packets (the other common type, `nat`, rewrites addresses) |
| `hook input` | it is called for packets addressed to this host |
| `priority filter` | when several chains share a hook, lower numbers run first; `filter` is 0 (nft(8), table "Standard priority names") |
| `policy drop` | what happens to a packet that reaches the end of the chain without a verdict; the default is `accept` |

### Reading a chain: top to bottom, first verdict wins

Rules are read **top to bottom**. Each rule is some matches and, usually, a **verdict**: what to do with the
packet. `accept` and `drop` are verdicts, and either one ends the chain for that packet at once.

A rule without a verdict, such as a bare `counter`, lets the packet go on to the next rule (nft(8), "Verdict
statements"). So the first rule that says `accept` or `drop` wins. The policy only decides what no rule did.

Reading in order is easy to follow: you can put a finger on the first line and trace a packet by hand. The price
is that order becomes part of the meaning. The same two rules, swapped, can be a different firewall, and a broad
rule near the top can quietly make a careful one below it useless. When a rule seems to be ignored, look above it
first.

### Connection tracking

A firewall that only looked at single packets would need a rule for every reply. Netfilter's **connection
tracking** remembers each conversation instead. A rule can then ask how a packet relates to what came before
(nft(8), "Conntrack expressions"; `services-reading-netfilter-conntrack`, "Each packet gets a state"):

| State | Means |
|---|---|
| `new` | the packet starts a conversation |
| `established` | it belongs to a conversation that has seen traffic both ways |
| `related` | it is new, but tied to an existing conversation (an Internet Control Message Protocol (ICMP) error about it, for example) |
| `invalid` | it makes no sense to the tracker |

One early rule, `ct state established,related accept`, then lets every reply in. The rest of the chain only has
to judge the first packet of each conversation.

Without that memory you would be stuck. When the server fetches an update from a web server, the answers come from
port 80 to some random high port. A rule loose enough to let them in ("anything from port 80") would also let in
anyone who chooses to send from port 80.

The memory isn't free: each conversation takes an entry holding its addresses, ports, state and a timeout. It also
isn't a filter. Pablo Neira Ayuso's article on the tracker puts it plainly: the system "just tracks packets; it does
not filter" ([Neira Ayuso, 2006](https://people.netfilter.org/pablo/docs/login.pdf)). So a packet marked invalid
goes on its way unless one of your rules says otherwise. That is what the second rule of this lab's chain is for.

### Dropped, refused, open

When a client tries a Transmission Control Protocol (TCP) port, it sends a synchronize (SYN) segment, the first
packet of a connection. Three things can happen. `nc -zv` (a "try this port" tool) tells them apart:

| What srv1 does | What the client sees | nc prints |
|---|---|---|
| a program listens, and the firewall lets the SYN in | a SYN-ACK: the port is open | `succeeded!` |
| nothing listens, and the firewall lets the SYN in | a TCP reset from the kernel | `Connection refused` |
| the firewall drops the SYN | nothing at all, until the client gives up | `timed out` |

**Tests** ▸ "gw1 tries srv1's and el1's ports" prints these as open, refused and no answer (and a firewall's ICMP
error, which the next lab meets, as rejected).

Why does silence work against a scanner? The lesson's own reasoning: silence is ambiguous. The probe may have been filtered, or the
network may simply have lost it, so the scanner has to try again. Nmap's manual says such ports "frustrate
attackers" and slow a scan down dramatically
([Nmap, Port Scanning Basics](https://nmap.org/book/man-port-scanning-basics.html)). The cost falls on honest
clients, who also wait, and on you when you troubleshoot: "timed out" looks the same whether a rule dropped the
packet or a cable is unplugged.

### The file and the service

`nft` commands change the running rules only, and a reboot forgets them. Debian keeps the ruleset to load in
`/etc/nftables.conf`, and `nftables.service` loads it: its `ExecStart` is `nft -f /etc/nftables.conf`. The
service is not enabled on a fresh Debian install. `nft -c -f FILE` checks a file without loading it (nft(8),
`--check`).

## Part 1 — An input chain that drops by default

### The idea

A firewall is easiest to get right when it starts from "no": drop everything, then name what may come in. If you
forget a service, it shows up at once, as a complaint. Starting from "yes" and closing ports one by one fails
silently, with a port nobody remembered.

The idea is older than firewalls. A 1975 paper on protecting information in computers calls it **fail-safe defaults**.
Its argument is about mistakes. An error in a system that grants permission tends to refuse someone, and is
"quickly detected". An error in a system that lists what to forbid tends to let someone in, and may go unnoticed
([Saltzer and Schroeder, 1975, §I.A.3](https://web.mit.edu/Saltzer/www/publications/protection/Basic.html)). You
will make mistakes in firewall rules, so choose the kind that complain.

<details class="deeper"><summary>Going deeper: who named fail-safe defaults</summary>

Jerome Saltzer and Michael Schroeder listed it among their design principles for
protecting information in computers, and credited it to E. Glaser in 1965
([Saltzer and Schroeder, 1975, §I.A.3](https://web.mit.edu/Saltzer/www/publications/protection/Basic.html)).

</details>

The cost is work: every new service on the server needs a rule before anyone can use it, and people will blame the
firewall first.

For `srv1` the list of what may come in is short:

- replies to its own conversations;
- its own loopback interface `lo` (programs on the host talk to each other through it);
- ICMP, so that ping and error messages work;
- the web on port 80.

### See it

First look at what `srv1` has now: the running rules, the file, whether the service is on, and which ports
programs listen on.

```bash on:srv1
nft list ruleset
cat /etc/nftables.conf
systemctl is-enabled nftables
ss -ltn
```

- `nft list ruleset` prints every rule the kernel has right now.
- `cat /etc/nftables.conf` shows the file the service would load.
- `systemctl is-enabled nftables` says whether the service starts at boot.
- `ss -ltn` lists listening sockets: `-l` listening only, `-t` TCP, `-n` numbers instead of names.

```text
#!/usr/sbin/nft -f

flush ruleset

table inet filter {
	chain input {
		type filter hook input priority filter;
	}
	chain forward {
		type filter hook forward priority filter;
	}
	chain output {
		type filter hook output priority filter;
	}
}
disabled
State  Recv-Q Send-Q Local Address:Port  Peer Address:Port
LISTEN 0      4096      127.0.0.11:40989      0.0.0.0:*
LISTEN 0      128          0.0.0.0:22         0.0.0.0:*
LISTEN 0      511          0.0.0.0:80         0.0.0.0:*
LISTEN 0      128             [::]:22            [::]:*
LISTEN 0      511             [::]:80            [::]:*
```

Reading it, command by command:

- **`nft list ruleset` printed nothing.** The kernel has no rules, so every packet is accepted.
- **The file** is Debian's default: empty chains with no policy, which would accept everything too.
- **`disabled`:** the service that would load the file doesn't run at boot.
- **`ss`:** sshd listens on 22 and nginx on 80, on every IPv4 address (`0.0.0.0`) and every IPv6 address (`[::]`).
  The listener on `127.0.0.11` is the container runtime's; ignore it.

Run **Tests** ▸ "gw1 tries srv1's and el1's ports": `srv1` answers 22 and 80 (open) and refuses 8080, where
nothing listens.

The card shows the chain you are about to write, and what it does with three packets from `gw1`.

```show
title: "srv1's input chain, read top to bottom"
text: "Step through three packets from gw1 once Task 1 is loaded."
simplifies: "Only packets arriving at srv1 meet this chain; srv1's own replies leave through the output chain, which accepts everything."
tables:
  "srv1: input chain":
    columns: [rule, "matches"]
    rows:
      - ["ct state established,related accept", "-"]
      - ["ct state invalid drop", "-"]
      - ["iif lo accept", "-"]
      - ["icmp, ipv6-icmp accept", "-"]
      - ["tcp dport 80 accept", "-"]
      - ["counter (no verdict)", "-"]
      - ["policy drop", "-"]
start:
  ports: {srv1:eth1: {text: "policy drop", tone: warn}}
simulate:
  - caption: "gw1 sends a SYN to port 80. It is new, so the first three rules don't match; it isn't ICMP; tcp dport 80 matches and accepts it."
    send: [{path: [gw1, sw1, srv1], label: "SYN :80", color: "#e8590c"}]
    tables: {"srv1: input chain": {set: [["tcp dport 80 accept", "SYN to 80: accept"]]}}
  - caption: "srv1's SYN-ACK leaves through the output chain. From now on the connection is established, so gw1's next packets match the first rule and are let in without reading further."
    send: [{path: [srv1, sw1, gw1], label: "SYN-ACK", color: "#c2255c"}, {path: [gw1, sw1, srv1], label: "ACK, GET /", color: "#e8590c", at: 1.4}]
    tables: {"srv1: input chain": {set: [["ct state established,related accept", "the rest of the web connection"]]}}
  - caption: "gw1 pings srv1. The echo request is ICMP, and the ICMP rule accepts it."
    send: [{path: [gw1, sw1, srv1], label: "echo request", color: "#e8590c"}, {path: [srv1, sw1, gw1], label: "echo reply", color: "#c2255c", at: 1.4}]
    tables: {"srv1: input chain": {set: [["icmp, ipv6-icmp accept", "ping: accept"]]}}
  - caption: "gw1 sends a SYN to port 22. No rule accepts it; the counter counts it and the policy drops it. gw1 hears nothing. In the end, the web and ping work and everything else from gw1 goes unanswered."
    send: [{path: [gw1, sw1, srv1], label: "SYN :22", color: "#c92a2a", drop: "policy drop"}]
    tables: {"srv1: input chain": {set: [["counter (no verdict)", "SYN to 22: counted"], ["policy drop", "SYN to 22: dropped"]]}}
```

**Predict.** Once the chain is loaded, what will `nc -zv` from `gw1` print for port 2222, where nothing
listens: `Connection refused`, as now, or something else?

**Task 1.** Write `srv1`'s firewall in `/etc/nftables.conf`, check it, and load it:

```bash on:srv1
cat > /etc/nftables.conf <<'NFT'
#!/usr/sbin/nft -f
# srv1's firewall: drop what isn't named, let replies, pings and the web in.
flush ruleset

table inet filter {
    chain input {
        type filter hook input priority filter; policy drop;
        ct state established,related accept
        ct state invalid drop
        iif "lo" accept
        meta l4proto { icmp, ipv6-icmp } accept
        tcp dport 80 accept
        counter comment "dropped by the policy"
    }
    chain forward {
        type filter hook forward priority filter; policy drop;
    }
    chain output {
        type filter hook output priority filter; policy accept;
    }
}
NFT
nft -c -f /etc/nftables.conf && echo syntax ok
nft -f /etc/nftables.conf
nft list chain inet filter input
```

The file, line by line:

| Line | What it does |
|---|---|
| `flush ruleset` | removes every table first, so loading the file gives exactly what it says (nft(8)) |
| `table inet filter` | one table, named `filter`, for IPv4 and IPv6 |
| `type filter hook input priority filter; policy drop;` | the input chain: anything no rule accepts is dropped |
| `ct state established,related accept` | replies and related errors: let in |
| `ct state invalid drop` | packets the tracker can't place: drop |
| `iif "lo" accept` | anything arriving on the loopback interface (`iif` is "input interface"): let in |
| `meta l4proto { icmp, ipv6-icmp } accept` | ICMP for IPv4 and IPv6 (`l4proto` is the protocol inside the IP packet): let in |
| `tcp dport 80 accept` | TCP to destination port 80, the web: let in |
| `counter comment "…"` | counts every packet that gets this far; no verdict, so they go on to the policy |
| `chain forward … policy drop;` | `srv1` routes for nobody, so drop anything to be forwarded |
| `chain output … policy accept;` | `srv1`'s own outgoing packets: all allowed |

Three of these lines protect you from yourself:

- **Loopback.** Programs on one host often talk to each other over the network stack, through this interface. A drop
  policy without this rule breaks them in ways that don't look like a firewall problem, because nothing left the machine.
- **ICMP for IPv6.** In IPv4 a host finds its neighbors' hardware addresses with a separate protocol. IPv6 does it
  with ICMP messages, which pass this very chain. Drop them all and IPv6 stops working on the LAN. The filtering
  recommendations list these neighbor messages among those that must not be dropped
  ([RFC 4890 §4.4.1](https://www.rfc-editor.org/rfc/rfc4890.html#section-4.4.1)).
- **The flush at the top.** You might worry about the moment between emptying the old rules and loading the new
  ones. nftables can replace rules atomically, as one single transaction, which LWN says can help avoid race conditions
  while a rule change runs ([LWN, 2013](https://lwn.net/Articles/564095/)). Whether this particular file loads as one
  unit is the lesson's assumption, so check the loaded rules afterward.

Then the commands: `nft -c -f` checks the file without loading it, and `&& echo syntax ok` prints the message
only if the check passed. `nft -f` loads the file. `nft list chain inet filter input` prints one chain as the
kernel now holds it.

```text
syntax ok
table inet filter {
	chain input {
		type filter hook input priority filter; policy drop;
		ct state established,related accept
		ct state invalid drop
		iif "lo" accept
		meta l4proto { icmp, ipv6-icmp } accept
		tcp dport 80 accept
		counter packets 0 bytes 0 comment "dropped by the policy"
	}
}
```

The chain is exactly the file's, plus the counter's two numbers, both 0 so far.

Now try it from `gw1`:

```bash on:gw1
curl -s -m3 http://192.168.10.10/
ping -c1 -W1 192.168.10.10 | grep received
nc -zv -w2 192.168.10.10 22
nc -zv -w2 192.168.10.10 2222
```

- `curl -s -m3 URL` fetches the page quietly (`-s`) and gives up after 3 seconds (`-m3`).
- `ping -c1 -W1` sends one echo request and waits at most 1 second; `grep received` keeps the summary line.
- `nc -zv -w2 HOST PORT` tries to connect without sending data (`-z`), says what happened (`-v`), and gives up
  after 2 seconds (`-w2`).

```text
srv1: you are 192.168.10.1, X-Forwarded-For: 
1 packets transmitted, 1 received, 0% packet loss, time 0ms
nc: connect to 192.168.10.10 port 22 (tcp) timed out: Operation now in progress
nc: connect to 192.168.10.10 port 2222 (tcp) timed out: Operation now in progress
```

The page on `srv1` says who asked: `192.168.10.1`, which is `gw1`. `X-Forwarded-For` would name the original
client if a proxy had passed the request on; there is none, so it is empty. The ping got its reply. Both `nc`
attempts timed out.

And back on `srv1`, the counter:

```bash on:srv1
nft list chain inet filter input | grep counter
```

```text
		counter packets 4 bytes 240 comment "dropped by the policy"
```

### What happened

**The web and ping still work.** Their first packets meet an `accept` before the end of the chain.

**22 and 2222 now look the same.** Both say `timed out`, although one has a server and one has none. That answers
the prediction, and it is the point of dropping. A refused port tells a scanner "this host is here and nothing
listens". A dropped one tells it nothing.

**The counter adds up.** It has no verdict, so it counts every packet that fell through to the policy. Each `nc`
sent its SYN twice before giving up: two `nc` runs, two SYNs each, 4 packets (240 bytes, 60 each).

**Forward drops too.** That costs a server nothing, since it routes for nobody. It is there for the day somebody
turns routing on, perhaps as a side effect of installing something else. The door is already shut.

```show
title: "Which rule each of gw1's packets met"
text: "Step through Task 1's tests from gw1: the input chain as srv1 lists it, with the rule that decided each packet."
simplifies: "From this lab's run; the forward and output chains are left out, and each test is shown by its first packet."
scene: {type: table, from: "hostnet-firewall-nftables Task 1: nft list chain on srv1, curl, ping and nc on gw1"}
tables:
  "srv1: chain input (policy drop)":
    columns: [rule, verdict, what it is for, met by]
    rows:
      - ["ct state established,related", accept, "replies to known connections", "-"]
      - ["ct state invalid", drop, "packets the tracker can't place", "-"]
      - ["iif \"lo\"", accept, "srv1 talking to itself", "-"]
      - ["meta l4proto {icmp, ipv6-icmp}", accept, "ping and ICMP errors", "-"]
      - ["tcp dport 80", accept, "the web", "-"]
      - ["counter", "(none)", "counts what falls through", "-"]
  "gw1's tests":
    columns: [test, result]
    rows: []
simulate:
  - caption: "curl from gw1: its SYN to port 80 starts a new connection, so the first three rules don't match and it isn't ICMP. tcp dport 80 accepts it, and the page comes back. The rest of the connection is let in by the first rule."
    tables:
      "srv1: chain input (policy drop)": {set: [["tcp dport 80", accept, "the web", "curl's SYN"], ["ct state established,related", accept, "replies to known connections", "the rest of curl"]]}
      "gw1's tests": {set: [["curl http://192.168.10.10/", "srv1: you are 192.168.10.1"]]}
    mark: {"srv1: chain input (policy drop)": {"tcp dport 80": ok}, "gw1's tests": {"curl http://192.168.10.10/": ok}}
  - caption: "ping from gw1: the echo request is ICMP, and the ICMP rule accepts it."
    tables:
      "srv1: chain input (policy drop)": {set: [["meta l4proto {icmp, ipv6-icmp}", accept, "ping and ICMP errors", "ping"]]}
      "gw1's tests": {set: [["ping -c1", "1 received"]]}
    mark: {"srv1: chain input (policy drop)": {"tcp dport 80": null, "meta l4proto {icmp, ipv6-icmp}": ok}, "gw1's tests": {"ping -c1": ok}}
  - caption: "nc to port 22 and to port 2222: no rule accepts either SYN. They fall through to the counter and then to the policy, drop. Both attempts look the same to gw1: timed out, although sshd listens on 22 and nothing on 2222."
    tables:
      "srv1: chain input (policy drop)": {set: [["counter", "(none)", "counts what falls through", "SYNs to 22, 2222"]]}
      "gw1's tests": {set: [["nc -zv … 22", "timed out"], ["nc -zv … 2222", "timed out"]]}
    mark: {"srv1: chain input (policy drop)": {"meta l4proto {icmp, ipv6-icmp}": null, counter: bad}, "gw1's tests": {"nc -zv … 22": bad, "nc -zv … 2222": bad}}
  - caption: "On srv1 the counter reads packets 4 bytes 240: each nc sent its SYN twice before giving up, two runs of two, 60 bytes each. Everything that reached the policy is counted there."
    tables: {"srv1: chain input (policy drop)": {set: [["counter", "(none)", "counts what falls through", "packets 4 bytes 240"]]}}
```

```quiz
question: "You move `tcp dport 80 accept` below the `counter` line and reload. What changes for the web?"
choices:
  - text: "Nothing: the counter has no verdict, so packets go on to the next rule and port 80 is still accepted"
    correct: true
    why: "A rule without accept or drop lets the packet continue; it would only count the web's first packets too."
  - text: "The web stops working, because the counter ends the chain"
    why: "Only verdicts like accept and drop end evaluation; counter is not one."
  - text: "The web keeps working only for connections that were already open"
    why: "New connections still reach the port 80 rule; the counter doesn't stop them."
```

```quiz
question: "Why is `ct state established,related accept` the first rule rather than the last?"
choices:
  - text: "Most packets belong to existing conversations, so they are accepted after one test, and replies don't need rules of their own"
    correct: true
    why: "Everything after the first packet of a connection matches it; only new packets read the rest of the chain."
  - text: "Rules are read bottom to top, so it is really the last rule"
    why: "nftables reads rules top to bottom; the first verdict wins."
  - text: "It must come first or nft refuses the file"
    why: "nft accepts it anywhere; it would just be slower, and could be shadowed by an earlier drop."
```

## Part 2 — SSH from one address

### The idea

The administrator still needs SSH. Opening port 22 to the whole LAN would let any compromised laptop try
passwords against `srv1`. Opening it to one source address takes one more match: `ip saddr 192.168.10.20` in front
of `tcp dport 22`. Both matches must be true for the rule to accept.

Where the rule goes matters only against rules with verdicts. It must sit above anything that would drop the
packet first, and above the end of the chain, where the policy decides.

There are two ways to add it:

- `nft add rule inet filter input …` changes the running chain at once. But the next
  `nft -f /etc/nftables.conf` starts with `flush ruleset` and forgets it.
- Editing the file and loading it again keeps the file the one source of truth. This lab does that.

In the lesson's opinion, the first way is tempting at two in the morning, and it has its place: a quick test, undone by
the next load. The trouble starts when the test works and nobody writes it down. From then on the server runs rules
that exist only in its memory, and the next reload or reboot brings back a problem everyone thought was solved.

```show
title: "One rule, two sources"
text: "Step through SSH attempts from ws1 and gw1 after Task 2."
simplifies: "Only the first packet of each attempt and srv1's first answer are drawn."
tables:
  "srv1: who reaches port 22":
    columns: [source, result]
    rows: []
start:
  ports: {srv1:eth1: {text: "22: ws1 only", tone: info}}
simulate:
  - caption: "ws1 (192.168.10.20) sends a SYN to port 22. The new rule's two matches are both true, so srv1 accepts it and sshd answers."
    send: [{path: [ws1, sw1, srv1], label: "SYN :22", color: "#e8590c"}, {path: [srv1, sw1, ws1], label: "SYN-ACK", color: "#c2255c", at: 1.4}]
    tables: {"srv1: who reaches port 22": {set: [["192.168.10.20 (ws1)", "open"]]}}
  - caption: "gw1 (192.168.10.1) sends the same SYN. The port matches, the source doesn't, so no rule accepts it and the policy drops it."
    send: [{path: [gw1, sw1, srv1], label: "SYN :22", color: "#c92a2a", drop: "policy drop"}]
    tables: {"srv1: who reaches port 22": {set: [["192.168.10.1 (gw1)", "no answer"]]}}
  - caption: "ws1 tries port 2222. The source matches, the port doesn't, and it is dropped like any other. So only the one pair, ws1 to port 22, gets through."
    send: [{path: [ws1, sw1, srv1], label: "SYN :2222", color: "#c92a2a", drop: "policy drop"}]
    tables: {"srv1: who reaches port 22": {set: [["192.168.10.20 to 2222", "no answer"]]}}
```

**Predict.** After the reload, what will the counter on the last line say: the number it had, or 0?

**Task 2.** Add the SSH rule after the web rule, load the file again and read the chain:

```bash on:srv1
sed -i '/tcp dport 80 accept/a\        ip saddr 192.168.10.20 tcp dport 22 accept' /etc/nftables.conf
nft -c -f /etc/nftables.conf && nft -f /etc/nftables.conf
nft list chain inet filter input
```

- `sed -i '/PATTERN/a\TEXT' FILE` edits the file in place. On the line that matches `tcp dport 80 accept`, the
  `a\` command appends `TEXT` as a new line after it, here with eight spaces of indent.
- `nft -c -f … && nft -f …` checks the file, and loads it only if the check passed.

```text
table inet filter {
	chain input {
		type filter hook input priority filter; policy drop;
		ct state established,related accept
		ct state invalid drop
		iif "lo" accept
		meta l4proto { icmp, ipv6-icmp } accept
		tcp dport 80 accept
		ip saddr 192.168.10.20 tcp dport 22 accept
		counter packets 0 bytes 0 comment "dropped by the policy"
	}
}
```

The new rule sits right after the web rule, above the counter.

Try SSH's port from both sides:

```bash on:ws1
nc -zv -w2 192.168.10.10 22
nc -zv -w2 192.168.10.10 2222
```

```text
Connection to 192.168.10.10 22 port [tcp/ssh] succeeded!
nc: connect to 192.168.10.10 port 2222 (tcp) timed out: Operation now in progress
```

```bash on:gw1
nc -zv -w2 192.168.10.10 22
```

```text
nc: connect to 192.168.10.10 port 22 (tcp) timed out: Operation now in progress
```

### What happened

**The counter is back at 0.** `nft -f` replaced the whole ruleset, so the counter is a new rule object, not the
old one with a line added. That answers the prediction.

**One pair gets through.** From `ws1` the SYN to 22 matched both halves of the new rule and succeeded. From `gw1`
only the port matched, so the packet fell through to the policy. `ws1`'s try at 2222 matched only the source, and
was dropped too.

**An address is not an identity.** An attacker on the LAN who sets their address to `192.168.10.20` would pass
this rule too. A source match narrows who can try; SSH keys still decide who gets in.

So is the rule worth having? Yes, as one layer of several. The netfilter project's own guide advises "security in
depth": combine the packet filter with other checks instead of trusting it alone
([Packet Filtering HOWTO, §11](https://www.netfilter.org/documentation/HOWTO/packet-filtering-HOWTO.txt)). Here
the filter shrinks the crowd that can reach the login, and the login still does its own work. The cost is upkeep:
if the workstation ever gets a new address, the administrator is locked out until someone edits the rule.

```quiz
question: "An engineer on srv1 runs `nft add rule inet filter input tcp dport 443 accept`, then later someone runs `systemctl reload nftables`. Is port 443 still open?"
choices:
  - text: "No: the reload runs nft -f /etc/nftables.conf, whose flush ruleset removes everything not in the file"
    correct: true
    why: "Rules added with nft live in the kernel only; the file is what gets loaded."
  - text: "Yes: nft add rule saves the rule into /etc/nftables.conf"
    why: "nft never writes the file; it only changes the running ruleset."
  - text: "Yes: reload only adds rules, it never removes them"
    why: "This file starts with flush ruleset, so a load replaces the ruleset whole."
```

## Part 3 — Rules that survive a reboot

### The idea

`srv1` now has a firewall, until it restarts. The rules are in the kernel and in a file, and nothing joins the two
at boot. `nftables.service` is that join:

- It is a **one-shot** unit: it runs `nft -f /etc/nftables.conf` once and ends. It still counts as active
  afterwards (`RemainAfterExit=yes`), without leaving a process behind.
- It starts before `network-pre.target`, so the rules are in place before the network comes up.
- Stopping it runs `nft flush ruleset`.

Read the unit yourself with `systemctl cat nftables`.

**Why so early?** The lesson's own reasoning: think of a shop that opens its doors at eight and has its locks fitted at five past. If the
network came up first, the server would spend those moments reachable and unfiltered. The target named above is
systemd's meeting point for exactly this case. It is for services that want to run before any network is set up, "for
example for the purpose of setting up a firewall", and network management software orders itself after it
([systemd.special(7)](https://man7.org/linux/man-pages/man7/systemd.special.7.html)).

**Why no process to keep running?** The rules live in the kernel, which applies them itself. The service only
delivers them, like a courier who leaves once the parcel is signed for. That also means that nothing is watching:
if somebody changes the rules later, this service doesn't notice.

**Predict.** After `nft flush ruleset` empties the kernel, what will a restart of the service bring back:
the rules as they were before the flush, the file's rules, or nothing?

**Task 3.** Enable the service and start it now, then prove that it loads the file: empty the kernel's
ruleset and restart the service, as a boot would:

```bash on:srv1
systemctl enable --now nftables.service
systemctl status nftables --no-pager | head -8
nft flush ruleset; nft list ruleset | wc -l
systemctl restart nftables; nft list ruleset | grep -c accept
```

- `systemctl enable --now` makes the service start at boot, and starts it now.
- `systemctl status nftables --no-pager | head -8` shows the service's state, printed straight out rather than in
  a pager, first 8 lines only.
- `nft flush ruleset; nft list ruleset | wc -l` empties the kernel's rules, then counts the lines left.
- `systemctl restart nftables; nft list ruleset | grep -c accept` reloads through the service, then counts the
  lines that contain the word `accept`.

```text
Created symlink '/etc/systemd/system/sysinit.target.wants/nftables.service' → '/usr/lib/systemd/system/nftables.service'.
● nftables.service - nftables
     Loaded: loaded (/usr/lib/systemd/system/nftables.service; enabled; preset: enabled)
     Active: active (exited) since Tue 2026-12-15 17:13:56 UTC; 5ms ago
 Invocation: 1eae0890851a4e03b1e1194a6bf227f6
       Docs: man:nft(8)
             http://wiki.nftables.org
    Process: 309 ExecStart=/usr/sbin/nft -f /etc/nftables.conf (code=exited, status=0/SUCCESS)
   Main PID: 309 (code=exited, status=0/SUCCESS)
0
6
```

How to read it:

- **`Created symlink … sysinit.target.wants`:** `enable` linked the unit into `sysinit.target`, the early part of
  boot.
- **`Loaded: … enabled`:** it will start at boot.
- **`Active: active (exited)`:** the normal state of a one-shot service. It did its work and ended.
- **`Process: … ExecStart=/usr/sbin/nft -f /etc/nftables.conf (code=exited, status=0/SUCCESS)`:** the command it
  ran, and that it succeeded.
- **`0`:** after the flush, the kernel had no rules at all.
- **`6`:** after the restart, six lines with `accept`: your five `accept` rules in the input chain, plus the output
  chain's `policy accept`.

### What happened

**The service brought back the file's rules.** That answers the prediction. After `nft flush ruleset` the kernel
was empty (0 lines). The restart read the file, and every rule was back.

**Check before you load.** A file with a mistake would make the service fail at boot, leaving the server with no
firewall at all. That is why `nft -c -f` before every load is a habit worth keeping.

Run **Tests** ▸ "ws1 tries srv1's and el1's ports" and "gw1 tries srv1's and el1's ports" to see the finished
picture from both sides.

```show
title: "What a reboot keeps"
text: "Step through Task 3 on srv1: the rules in the kernel, the file, and the service that joins them at boot."
simplifies: "From this lab's run; nft flush and a service restart stand in for a reboot, since a boot also starts from an empty kernel ruleset."
scene: {type: table, from: "hostnet-firewall-nftables Tasks 1 and 3 on srv1: systemctl, nft list ruleset (this lab's run)"}
tables:
  "srv1's firewall":
    columns: [place, state]
    rows:
      - ["/etc/nftables.conf (the file)", "written in Task 1"]
      - ["kernel ruleset (running)", "loaded by nft -f in Task 1"]
      - ["nftables.service (at boot)", disabled]
simulate:
  - caption: "After Task 1 the rules are in two places: the file on disk and the kernel. Nothing joins them at boot: systemctl is-enabled nftables says disabled, so the next boot would start with no rules."
    mark: {"srv1's firewall": {"nftables.service (at boot)": bad}}
  - caption: "systemctl enable --now nftables links the service into the early part of boot (sysinit.target) and runs it now. It is a one-shot: it ran nft -f /etc/nftables.conf, succeeded and exited, so its state is active (exited)."
    tables: {"srv1's firewall": {set: [["nftables.service (at boot)", "enabled, active (exited)"]]}}
    mark: {"srv1's firewall": {"nftables.service (at boot)": ok}}
  - caption: "nft flush ruleset empties the kernel, as at the start of a boot: nft list ruleset prints 0 lines."
    tables: {"srv1's firewall": {set: [["kernel ruleset (running)", "empty: 0 lines"]]}}
    mark: {"srv1's firewall": {"kernel ruleset (running)": bad}}
  - caption: "systemctl restart nftables reads the file again, as a boot now will: 6 lines with accept are back, the five accept rules of the input chain plus the output chain's policy accept. The file is the firewall at every boot."
    tables: {"srv1's firewall": {set: [["kernel ruleset (running)", "from the file: 6 accept lines"]]}}
    mark: {"srv1's firewall": {"kernel ruleset (running)": ok}}
```

```quiz
question: "systemctl status nftables says `active (exited)`. Is the firewall off?"
choices:
  - text: "No: the service is a one-shot that loads the rules and exits; the rules stay in the kernel"
    correct: true
    why: "nftables.service has Type=oneshot and RemainAfterExit=yes; there is no daemon to keep running."
  - text: "Yes: exited means the process crashed"
    why: "A crash shows as failed; exited with status 0 is success."
  - text: "Yes, until someone runs nft -f by hand"
    why: "The service ran nft -f itself at start; nft list ruleset shows the rules."
```

## Summary

- Netfilter stops every packet at fixed hooks. A server protects itself in the input hook, which sees only packets
  delivered to the host itself.
- Rules live in chains, and chains live in tables. A base chain's header names its type, its hook, its priority and its
  policy.
- Rules are read top to bottom, and the first accept or drop ends the chain for that packet. A rule without a verdict,
  such as a counter, lets it go on, and the policy decides what no rule did.
- Connection tracking lets one early rule accept every reply, so the rest of the chain only judges the first packet of
  each conversation.
- Start from "no". With a drop policy a forgotten service shows up as a complaint, where a forgotten open port shows up
  as nothing at all.
- A dropped packet leaves the client waiting until it times out, while a port where nothing listens answers with a
  reset. From outside, a filtered port with a server behind it and one without look the same.
- A rule added by hand lives only in the kernel. The file is what a load or a boot brings back, so change the file, check
  it, and load it.
- You gave srv1 an input chain that lets in replies, pings, the web, and SSH from ws1 only. You then emptied the kernel's
  rules and saw the service bring them back from the file.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Netfilter | The kernel framework that every packet a Linux host handles goes through | Netfilter hooks: where the kernel asks |
| Hook | A fixed point where netfilter stops the packet and runs the rules attached there | Netfilter hooks: where the kernel asks |
| nftables | The rule language for those hooks; its command is nft | nftables: tables, chains, rules |
| Family | What traffic a table sees: IPv4, IPv6 or both at once | nftables: tables, chains, rules |
| Base chain | A chain attached to a hook | nftables: tables, chains, rules |
| Policy | What happens to a packet that reaches the end of the chain without a verdict | nftables: tables, chains, rules |
| Verdict | What a rule does with the packet, such as accept or drop | Reading a chain: top to bottom, first verdict wins |
| Connection tracking | Netfilter's memory of each conversation | Connection tracking |
| Established | The state of a packet whose conversation has seen traffic both ways | Connection tracking |
| Fail-safe defaults | Starting from "no" and naming what is permitted | Part 1 — An input chain that drops by default |
| One-shot service | A unit that runs its command once and ends, leaving no process behind | Part 3 — Rules that survive a reboot |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check hostnet-firewall-nftables
```

## Security lens

- Anyone who can write `/etc/nftables.conf` decides `srv1`'s firewall at the next boot. Keep it owned by
  root and in version control; `ls -l /etc/nftables.conf` shows its owner, mode and last change.
- A rule added by hand with `nft add rule` is invisible in the file and silently disappears at the next load:
  a backdoor that cleans up after itself, or a fix that undoes itself. `nft list ruleset` is the truth; the
  file is the plan.
- Loading a policy `drop` over SSH is safe only because `established` keeps your own session; a typo in the
  SSH rule still locks out the next login. Keep a console, or use a timed rollback such as
  `nft -f new.conf; sleep 60; nft -f old.conf` that you interrupt once you have logged in again.
- The `counter` before the policy is cheap evidence: a number climbing fast on a quiet server means someone
  is scanning it. Add `log prefix "srv1 drop: "` to the same rule to see who, in `journalctl -k`.

## Further consideration

1. `srv1` accepts every ICMP message. Which ICMP messages would break things if you dropped them (think of
   path maximum transmission unit (MTU) discovery), and which could you drop safely?
2. The rule trusts `192.168.10.20` by address. What would you need on the LAN, or on `srv1`, so that the
   address really means "the administrator's workstation"?

## Reference

- [nft(8)](https://www.netfilter.org/projects/nftables/manpage.html): families, base chain `type`, `hook`, `priority` names and values, `policy` (default accept), verdicts, `ct state`, `iif`, `meta l4proto`, `counter`, `flush ruleset`, `--check` (Concepts, Parts 1–2)
- [RFC 5737](https://www.rfc-editor.org/rfc/rfc5737.html): `203.0.113.0/24` is reserved for documentation (What's real here)
- [ss(8)](https://man7.org/linux/man-pages/man8/ss.8.html): `-l`, `-t`, `-n` (Part 1)
- `services-reading-netfilter-conntrack`: the hooks and the connection states in depth (Concepts)
- Rusty Russell, ["Linux 2.4 Packet Filtering HOWTO"](https://www.netfilter.org/documentation/HOWTO/packet-filtering-HOWTO.txt), netfilter.org: what the input and output chains saw before and after iptables, security in depth (Concepts, Going deeper; Part 2)
- [LWN.net, "Nftables: a new packet filtering engine" (2009)](https://lwn.net/Articles/324989/): duplicated code per protocol as a reason for nftables (Introduction)
- [LWN.net, "The return of nftables" (2013)](https://lwn.net/Articles/564095/): rules replaced in a single transaction, avoiding races (Part 1)
- Pablo Neira Ayuso, ["Netfilter's connection tracking system"](https://people.netfilter.org/pablo/docs/login.pdf), ;login: vol. 31, no. 3, June 2006: what an entry stores, tracking versus filtering (Concepts)
- [Nmap Reference Guide, Port Scanning Basics](https://nmap.org/book/man-port-scanning-basics.html): what silent, filtered ports do to a scan (Concepts)
- J. H. Saltzer and M. D. Schroeder, ["The Protection of Information in Computer Systems"](https://web.mit.edu/Saltzer/www/publications/protection/Basic.html), 1975, section I.A.3: fail-safe defaults (Part 1 and its Going deeper)
- [RFC 4890 §4.4.1](https://www.rfc-editor.org/rfc/rfc4890.html#section-4.4.1): ICMP messages for IPv6 that a host's firewall must not drop (Part 1)
- [systemd.special(7)](https://man7.org/linux/man-pages/man7/systemd.special.7.html): the target for services that must run before the network is set up (Part 3)
- Debian's `nftables.service` unit, read on the lab with `systemctl cat nftables`: `Type=oneshot`, `RemainAfterExit=yes`, `ExecStart`, `ExecStop`, `Before=network-pre.target`, `WantedBy=sysinit.target` (Concepts, Part 3)
- [Debian wiki, nftables](https://wiki.debian.org/nftables): the default firewalling framework in Debian, since Debian 10 (Introduction)
