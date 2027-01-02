# Host networking troubleshooting

## Introduction

**What it is.** Troubleshooting a host's network means working from a user's complaint, such as "can't reach"
or "can't find", to the one setting that causes it. The skill is a method more than a tool: turn the complaint
into a test you can repeat, then check one layer at a time, from the bottom up, so the evidence rules each layer
in or out.

**Where it came from.** This lab's first test, from Part 1 on, is a ping. Mike Muuss wrote ping in one evening in 1983
([Baltimore Sun obituary, 2000](https://www.baltimoresun.com/2000/11/25/michael-john-muuss-42-computer-expert-whose-software-had-key-role-in-internet/)).

**Where this lab fits.** This is the last lab of the module. It teaches no new protocol: it uses what the
`hostnet-config-*` labs, `hostnet-firewall-nftables` and `hostnet-monitoring` built and measured, on one server
with tickets waiting.

## Before you start

This lab uses what earlier lessons of this module taught. Each line says what you should already be comfortable with:

- `hostnet-config-netplan-networkd`: netplan's YAML Ain't Markup Language (YAML) file, `netplan apply`, `networkctl`.
- `hostnet-config-name-resolution`: `nsswitch.conf`, systemd-resolved, `getent` against `dig`.
- `hostnet-firewall-nftables`: the input chain, `policy drop`, `/etc/nftables.conf`.
- `hostnet-monitoring`: captures on a server and the three faces of a lost packet.
- The module primer: why a host's network lives both in the kernel and in files.

## Scenario

`srv1` is the office server. It sits on the main office's local area network (LAN). Four pieces of software
run its networking, and you have met each of them in this module:

- **netplan** describes its network in a YAML file, and **systemd-networkd**
  sets the network up from it.
- **systemd-resolved** looks up names for it. It asks `ns1`, the site's Domain Name System (DNS) server. This lab
  often shortens the two systemd names to networkd and resolved.
- **nftables** is its firewall.
- **nginx** serves the office web page (port 80) and the reports page (port 8443).

`srv1` was restarted last night for updates. This morning three tickets are waiting, and nobody admits to
changing anything:

1. **Ticket 1, the new office wing:** "Since last night none of us in the new wing can reach `srv1`: no ping,
   no web page, nothing. People in the main office say it works for them."
2. **Ticket 2, the application team on `srv1`:** "Since the restart our scripts on `srv1` can't find
   `intranet` or `ws1.lab.example`: 'Name or service not known'. Strangely, when we try `dig` on the same
   server, it gives an answer."
3. **Ticket 3, finance in the new wing:** "We can't open the reports page, `http://192.168.1.10:8443/`, from
   `ws1`. The page is up: it was shown in yesterday's meeting."

Work Ticket 1 first. Until `ws1` reaches `srv1` at all, you can't see Ticket 3 for what it is.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (Debian 13, systemd) | the server with the tickets: netplan with systemd-networkd, systemd-resolved, nftables, nginx | `eth1` `192.168.1.10/24` |
| `r1` | FRRouting (FRR) | the site router | `eth1` `192.168.1.1/24` (srv1's LAN), `eth2` `192.168.2.1/24` (ns1's network), `eth3` `192.168.5.1/24` (the new office wing, `192.168.5.0/24`) |
| `ns1` | Linux (Debian 13), dnsmasq | the site's name server, zone `lab.example` | `eth1` `192.168.2.10/24` |
| `ws1` | Linux (Debian 13) | a workstation in the new office wing | `eth1` `192.168.5.20/24` |

The rules for closing a ticket have two parts. The user's own test passes, and it still passes after the next
restart. So a fix typed only into the running kernel doesn't count. Neither does one that switches a
protection off: `srv1` must still drop every connection its firewall doesn't name.

> **What's real here.** Everything in this lab is real Linux except the restart. `srv1` is a container that
> shares the kernel of the lab's virtual machine (VM), so it can't be rebooted on its own. Instead, you rebuild its
> running state from its files with the same tools its boot uses: `netplan apply` for the network and
> `nft -f /etc/nftables.conf` for the firewall. That gives the same addresses, routes and rules a real
> reboot would, which is what the **Checks** panel tests.
>
> A real server would also restart every other service and could fail in ways a container can't show, such as a
> driver or a disk; none of that matters to these tickets.

## Concepts for this lab

This lab teaches no new protocol. It uses what `hostnet-config-netplan-networkd`,
`hostnet-config-name-resolution` and `hostnet-firewall-nftables` built. `hostnet-primer` explains how a
host's network lives in two places: in the kernel and in files. What this lab adds is a method: a way to work
from a user's sentence to the one line that caused it.

### From the symptom to the cause, one layer at a time

A ticket describes a symptom from far away: "can't reach", "can't find", "can't open". First turn it into a
test you can repeat, from the user's side. Then ask one question per layer, from the bottom up. Each answer
is evidence that rules a layer in or out. That way you never debug the firewall when the packet never
arrived.

| Layer | The question | The evidence |
|---|---|---|
| link | is the interface up, with carrier (a working cable or virtual link)? | `ip -br link`, `networkctl` |
| address | does it have the address it should? | `ip -br addr` |
| routing | which way would *this* packet go, to which next hop? | `ip route get ADDRESS`, `ip neigh` |
| the wire | does the packet arrive? does an answer leave? | `tcpdump` on the interface, at both ends if you can |
| filter | does a rule drop it on the way in? | `nft list ruleset`, its counters |
| service | does a program listen, and answer? | `ss -ltn`, the program's log |
| names | which source answered the lookup, or didn't? | `getent`, `resolvectl query`, `dig` |

**Why in this order?** Each layer stands on the one below it. A name lookup needs a working path to a server, a
path needs a route, and a route needs an address on a live link. Starting at the top means one broken cable can
look like five different faults.

The order costs a little patience, since the first checks are often dull and healthy. If you already hold evidence
for a layer, use it and skip ahead: a page that loads by address has proved everything under it, for that one
client. (This is the lesson's own reasoning, and a common habit rather than a standard.)

**Small tools for single questions.** Most of these tools answer one narrow question each. Ping is the classic.
It answers one question well: did something come back? It says little about why. That limit is why the table has
more than one row.

A conversation has two directions, and each one is decided separately. A request reaching a server says
nothing about the answer's way back. The server picks the reply's route from *its own* routing table, toward
the *sender's* address. That is why "works for some clients, not for others" so often lives on the server.

It may seem odd that a reply doesn't simply retrace the request's steps. The Internet Protocol (IP) was designed so
that no step has to be remembered. The 1981 specification treats each datagram "as an independent entity unrelated
to any other" ([Request for Comments (RFC) 791 §1.4](https://www.rfc-editor.org/rfc/rfc791.html#section-1.4)).

The state a conversation needs is kept in the hosts at its two ends rather than in the routers between them. The
1989 host requirements say the benefit is that redundant paths keep working when a router or network fails, because
the state is lost only if an end point fails
([RFC 1122 §1.1.2](https://www.rfc-editor.org/rfc/rfc1122.html#page-7)).

### Running state and stored files

Why have two copies at all, if they can disagree? Because they do different jobs. The kernel needs its settings in
memory, ready for the next packet, and memory is lost at a restart. People need something they can read, review and
keep. The split also lets you try a change now without committing to it. The price is drift: a quick fix typed at
three in the morning works, everyone goes home, and the file still tells the old story. (That is the lesson's own
reasoning.)

Netplan's designers dealt with one part of this directly. Only the YAML you write is meant to last; what netplan
generates from it is written to a temporary place and rebuilt
([netplan, general structure](https://netplan.readthedocs.io/en/stable/structure-id/)). In this lesson's reading,
that keeps an old generated file from outliving the YAML it came from.

Everything on `srv1` exists twice (`hostnet-primer`). The kernel holds what is happening now: addresses,
routes, the loaded firewall rules (the ruleset). Files hold what will be rebuilt at the next boot, or the
next time a manager applies them:

| What | Running now | Rebuilt from |
|---|---|---|
| addresses and routes | `ip addr`, `ip route` | `/etc/netplan/*.yaml` → netplan writes `/run/systemd/network/10-netplan-*.network` → systemd-networkd |
| name lookups for programs | the C library, reading `/etc/nsswitch.conf` at each lookup; `systemd-resolved` | `/etc/nsswitch.conf`; netplan's `nameservers:` → networkd → resolved |
| firewall | `nft list ruleset` | `/etc/nftables.conf`, loaded by `nftables.service` at boot |

A restart that "broke" something did one of two things. It rebuilt the running state from files that were
already wrong. Or it dropped a change someone had only ever made to the running state. Either way, compare
the two sides: if the kernel and the file disagree, one of them isn't what you think.

### Proving a fix will survive

A fix is proved when you have rebuilt the running state from the files yourself and the user's test still
passes. Each manager has a way to do that without a reboot:

| Area | Rebuild the running state from the files | Check a file first |
|---|---|---|
| netplan and networkd | `netplan apply` (or `netplan try`, which rolls back after 120 seconds unless you confirm) | `netplan generate`, `netplan get` |
| name lookups | `systemctl restart systemd-resolved` for resolved's settings; the C library reloads `nsswitch.conf` by itself when it changes (glibc 2.33 and later) | `getent hosts NAME`, `resolvectl status` |
| nftables | `nft -f /etc/nftables.conf`, or `systemctl restart nftables` | `nft -c -f /etc/nftables.conf` |

The last column exists because these changes can cut the branch you are sitting on. If you reach a server over the
network and break its network, you also lose the way to repair it. Netplan's documentation gives this as the use of
its try command: on a remote system, it can save you from being permanently locked out, because it undoes the change
unless you confirm it ([netplan try](https://netplan.readthedocs.io/en/stable/netplan-try/)). Silence counts as
"it went wrong", which is right for someone who can no longer type. The same page adds a caution: after a timeout,
check that the old settings really did come back.

`glibc` is the GNU C Library, the C library on Debian. `netplan try` waits for you to confirm, so type it on
its own line, never in a pasted block.

And change one thing at a time. If a change doesn't help, undo it before you try the next idea. Otherwise
you end up with three changes and no idea which one mattered.

## Part 1 — Method: where to look, and in which order

### The idea

Troubleshooting a host is mostly choosing the next question well. Reproduce the symptom exactly as the user
sees it. Find the first layer where the evidence stops matching what should happen. Only then read the
configuration. Reading configuration first is tempting, but a file tells you only what someone meant; a
capture tells you what happened.

It's like finding where a letter went missing. You don't start by rereading the address on your copy; you ask
each post office on the way whether the letter passed through.

### How it works

```mermaid
flowchart TD
  A["Reproduce from the user's side"] --> B{"Does the packet arrive?<br/>capture on the receiver"}
  B -- no --> C["Sender's route, the router,<br/>the receiver's link and address"]
  B -- yes --> D{"Does an answer leave?<br/>same capture"}
  D -- no --> E["The receiver's filter,<br/>its service, its route back"]
  D -- yes --> F{"Does the answer arrive?<br/>capture on the sender"}
  F -- no --> G["The path back"]
  F -- yes --> H["The application:<br/>what did it do with it?"]
  C & E & G & H --> I["Change one thing in the file,<br/>rebuild from it, retest"]
```

Two captures tell you more than one:

- **On `r1`,** `tcpdump -i any` shows every interface at once. It marks each packet `In` or `Out`, so one
  capture shows a packet entering on one side and leaving on the other, or not (tcpdump(1), `-i any`).
- **On the server,** a capture on its own interface shows whether a request arrived and whether an answer
  left. No amount of testing from the client can prove that.

```show
title: "Where to capture: a healthy conversation"
text: "Simulated: srv1 pings ns1, and what each capture point sees. In the table, … means not seen yet. Live mode animates your own pings on srv1–r1."
live: {link: "srv1:eth1", filter: ICMP, color: "#e8590c"}
tables:
  "seen by the capture on":
    columns: [point, request, reply]
    rows:
      - ["srv1 eth1", "…", "…"]
      - ["r1 eth1 / eth2", "…", "…"]
simulate:
  - caption: "srv1 asks its kernel for a route to 192.168.2.10 and gets: default via 192.168.1.1. The echo request leaves srv1 eth1 for r1, so srv1's capture sees it go out."
    send:
      - {from: srv1, to: r1, label: "echo request", color: "#e8590c"}
    tables: {"seen by the capture on": {set: [["srv1 eth1", "out", "…"]]}}
  - caption: "r1's capture sees the request come in on eth1 and leave on eth2 toward ns1. That proves the router forwarded it."
    send:
      - {from: r1, to: ns1, label: "echo request", color: "#e8590c"}
    tables: {"seen by the capture on": {set: [["r1 eth1 / eth2", "in eth1, out eth2", "…"]]}}
  - caption: "ns1 answers toward srv1's address, using its own route. r1 forwards the reply in on eth2 and out on eth1, and srv1 sees it arrive."
    send:
      - {path: [ns1, r1], label: "echo reply", color: "#c2255c"}
      - {path: [r1, srv1], label: "echo reply", color: "#c2255c", at: 0.9}
    tables: {"seen by the capture on": {set: [["r1 eth1 / eth2", "in eth1, out eth2", "in eth2, out eth1"], ["srv1 eth1", "out", "in"]]}}
  - caption: "Every point saw both directions, so this path is healthy. When a direction is missing at some point, the fault lies between the last point that saw it and that one."
```

Read the failure message itself before any capture. Each one points at a different row of the layer table:

| What you see | What it means |
|---|---|
| `ping` prints "Network is unreachable" at once | the sender's own kernel found no route; nothing was sent |
| `ping` waits, then reports `100% packet loss` | something was sent and nothing came back |
| `curl` exit code 7 | the connection was refused, or the host was unreachable |
| `curl` exit code 28 | the connection timed out with no answer |

The `curl` codes come from Everything curl, "exit codes".

**Predict.** A capture on a server shows a client's request arriving and nothing leaving. Which layers in the
table above are already ruled out, and which are left?

### Try the method on a healthy path

Before you look at any ticket, watch a path that works, so you know what "normal" looks like. Run the capture
on `r1` first, then the ping from `srv1`. Use two terminals, or start the capture and paste the ping within
ten seconds:

```bash on:r1
timeout 10 tcpdump -lni any -c 4 icmp
```

| Part | What it does |
|---|---|
| `timeout 10` | stops the command after 10 seconds, so a capture never runs forever (timeout(1)) |
| `-l` | prints each line at once instead of in batches |
| `-n` | shows addresses as numbers, without looking up names |
| `-i any` | listens on every interface of `r1` at once |
| `-c 4` | stops after 4 packets |
| `icmp` | a capture filter: only Internet Control Message Protocol (ICMP) packets, which is what `ping` sends (pcap-filter(7)) |

```bash on:srv1
ip route get 192.168.2.10
ping -c1 -W1 192.168.2.10
```

`ip route get` asks the kernel which route it *would* use for one destination, without sending anything
(ip-route(8)). `ping -c1` sends one echo request; `-W1` waits at most one second for the reply.

On `srv1` you should see this (the ping's lines that matter):

```text
192.168.2.10 via 192.168.1.1 dev eth1 src 192.168.1.10 uid 0
    cache
1 packets transmitted, 1 received, 0% packet loss, time 0ms
```

Read the route line left to right: to reach `192.168.2.10`, the kernel sends `via 192.168.1.1` (the next hop,
`r1`), out of `dev eth1`, with `src 192.168.1.10` as the sender's address. `uid 0` is the user the lookup was
made for (root); the `cache` line doesn't matter here. The ping line says one request went out and one reply
came back.

On `r1` the capture shows:

```text
17:10:54.209057 eth1  In  IP 192.168.1.10 > 192.168.2.10: ICMP echo request, id 15744, seq 1, length 64
17:10:54.209086 eth2  Out IP 192.168.1.10 > 192.168.2.10: ICMP echo request, id 15744, seq 1, length 64
17:10:54.209111 eth2  In  IP 192.168.2.10 > 192.168.1.10: ICMP echo reply, id 15744, seq 1, length 64
17:10:54.209126 eth1  Out IP 192.168.2.10 > 192.168.1.10: ICMP echo reply, id 15744, seq 1, length 64
```

Each line has the time, the interface, the direction (`In` or `Out`), the sender `>` the receiver, and the
message. `id` and `seq` number the ping, so lines with the same pair belong to one exchange.

Then ask `srv1`'s network manager what it thinks it did. `networkctl` lists links and whether systemd-networkd
configured them (networkctl(1)). The second command shows where `eth1`'s settings came from; the `grep` keeps
only the six lines named in its pattern. The third lists the two folders involved:

```bash on:srv1
networkctl
networkctl status eth1 --no-pager | grep -E '^ *(Network File|State|Address|Gateway|DNS|Search Domains):'
ls /etc/netplan /run/systemd/network
```

```text
   IDX LINK TYPE     OPERATIONAL SETUP
     1 lo   loopback carrier     unmanaged
117677 eth0 ether    routable    unmanaged
117686 eth1 ether    routable    configured

3 links listed.
                Network File: /run/systemd/network/10-netplan-eth1.network
                       State: routable (configured)
                     Address: 192.168.1.10
                     Gateway: 192.168.1.1
                         DNS: 192.168.2.10
              Search Domains: lab.example
/etc/netplan:
50-srv1.yaml

/run/systemd/network:
10-netplan-eth1.network
```

In the first table, `IDX` is the kernel's number for the link and `TYPE` its kind. `OPERATIONAL` is the
link's state: `routable` means it has carrier and an address it can route with. `SETUP` says whether
networkd manages the link: `configured` means it applied a `.network` file, `unmanaged` means it leaves the
link alone.

### What happened

The four lines on `r1` are the whole conversation. The request came in on `eth1` and left on `eth2`. The reply
came in on `eth2` and left on `eth1`. The same `id` and `seq` run through all four, so you know they are one
exchange. Before anything was sent, `ip route get` showed `srv1`'s decision for that one destination. Those
are the two tools for every "can't reach" ticket: the kernel's decision for a packet, and the wire's proof of
what happened to it.

`networkctl` adds the stored side. `eth1` is `configured` by networkd from
`/run/systemd/network/10-netplan-eth1.network`, and netplan generated that file from
`/etc/netplan/50-srv1.yaml`. So `srv1`'s addresses and routes have one source of truth, the YAML; everything
else is output (`hostnet-config-netplan-networkd`). `eth0` is the lab's management link, unmanaged on
purpose: ignore it.

## Part 2 — Ticket 1: the new wing can't reach srv1

### The symptom

The new wing (`ws1`, `192.168.5.20`) gets nothing from `srv1`; the main office does. "Some clients but not
others" means the difference lies in something that depends on the client: its network, its path, or how
`srv1` treats its address. Start with the user's own test: a ping (an ICMP echo request) from `ws1`. It is
**ws1 pings srv1** in **Tests**. Capture on both ends while it runs.

```show
title: "A ping from the new wing, and the two decisions it needs"
text: "Simulated: how a healthy exchange between ws1 and srv1 works. Each row of the table is one routing decision. Live mode animates the ICMP on srv1–r1 while you test."
live: {link: "srv1:eth1", filter: ICMP, color: "#e8590c"}
tables:
  "decisions":
    columns: [who, "for destination", "looks in"]
    rows: []
simulate:
  - caption: "ws1 has a default route via r1 (192.168.5.1), so its echo request goes to r1."
    send:
      - {from: ws1, to: r1, label: "echo request", color: "#e8590c"}
    tables: {"decisions": {set: [[ws1, "192.168.1.10", "ws1's routing table"]]}}
  - caption: "r1 has a connected route for srv1's LAN (it has an address on it), so it forwards the request out of eth1 to srv1."
    send:
      - {from: r1, to: srv1, label: "echo request", color: "#e8590c"}
    tables: {"decisions": {set: [[r1, "192.168.1.10", "r1's routing table"]]}}
  - caption: "srv1 answers toward ws1's address. That is a second, separate decision: srv1's own routing table picks the next hop for 192.168.5.20, and ARP finds that next hop's MAC address."
    tables: {"decisions": {set: [[srv1, "192.168.5.20", "srv1's routing table, then ARP"]]}}
  - caption: "The reply goes to r1, which knows the new wing, and on to ws1. A capture on srv1 eth1 shows the reply leaving, addressed to r1's MAC. Both directions worked, so the ping succeeds."
    send:
      - {path: [srv1, r1, ws1], label: "echo reply", color: "#c2255c"}
```

### The tools and the questions

On `srv1`, start a capture that also prints the Ethernet addresses, so you can see which neighbor each
frame is sent to. Include the Address Resolution Protocol (ARP) too: it is the step that finds a next hop's
Media Access Control (MAC) address, its Ethernet address (`basics-ethernet-arp`).

```bash on:srv1
timeout 15 tcpdump -lnei eth1 'icmp or arp'
```

| Part | What it does |
|---|---|
| `-l`, `-n` | as before: print at once, numbers instead of names |
| `-e` | also prints each frame's source and destination MAC address |
| `-i eth1` | listens on `srv1`'s LAN interface only |
| `'icmp or arp'` | the filter: pings and ARP, nothing else |

Then send the user's test from `ws1`: three echo requests (`-c3`), each waiting at most one second
(`-W1`):

```bash on:ws1
ping -c3 -W1 192.168.1.10
```

Ask these questions, in this order, and write each answer down:

1. Does the echo request arrive on `srv1` `eth1`? If not, the fault is on the way in: `ws1`'s route, `r1`.
2. Does an echo reply leave `srv1`? To which MAC address? Is that `r1`'s? (`ip neigh` on `srv1` lists the MAC
   addresses `srv1` knows; `ip -br link` on `r1` shows `r1`'s own.)
3. For the reply's destination, which route does `srv1` choose, and which next hop? `ip route get 192.168.5.20`
   answers that without sending anything. Compare it with `ip route get` for an address in the main office's
   networks, such as `192.168.2.10`.
4. Does `ip neigh show dev eth1` know a MAC address for every next hop `srv1` uses?
5. Where did each route come from? `ip route` shows each route's `proto`.

Two facts help you read the answers:

- **`ip neigh`** lists the neighbors `srv1` has asked about with ARP. An entry with a MAC address and a state
  such as `REACHABLE` or `STALE` got an answer. An entry that never gets a MAC address means ARP asked and
  nobody answered (ip-neighbour(8)).
- **`proto static`** on a networkd host means networkd installed the route from a `.network` file. Every route
  in netplan's YAML becomes a `[Route]` section of the generated `.network` file, and networkd installs it
  with `proto static` (systemd.network(5)). So any route with `proto static` can be traced through two files:
  the generated file shows it as networkd received it, and the YAML is where it was written, and where a fix
  has to go.

**Task 1.** Make `ws1` reach `srv1`, with the fix in the files `srv1`'s network is built from.

### Confirm it, and prove it survives

Rebuild `srv1`'s network from the files, the same step the restart ran. Then repeat the reverse test from
`srv1` and the user's test from `ws1`:

```bash on:srv1
netplan apply; sleep 3
ping -c2 -W1 192.168.5.20
```

```bash on:ws1
ping -c3 -W1 192.168.1.10
```

Both pings should report `0% packet loss`. A fix made with `ip route` alone passes the first test, then fails
the moment `netplan apply` runs. The **Checks** panel runs `netplan apply` itself before its second test, so
only a fix in the files passes it. If `netplan apply` complains, run `netplan generate` first: it checks the
YAML without touching the network.

**Close the ticket:** one sentence for the new wing, and one for your team. Then answer: why did only the new
wing notice, and what would have caught this before the restart?

## Part 3 — Ticket 2: names for programs on srv1

### The symptom

Programs on `srv1` can't find names, but `dig` on the same server can. That second sentence is the most
valuable clue in the ticket. Two tools that ask "the same question" and get different answers are not asking
it the same way. So the fault is in a part that only one of them uses.

There are three ways to look up a name on `srv1`, and each takes a different path:

- **Programs** (scripts, `curl`, `ping`) ask the C library. The library follows `/etc/nsswitch.conf`, the Name
  Service Switch (NSS) configuration, which lists the sources to ask in order. `getent hosts NAME` asks the
  same way, so it shows what a program would get (getent(1)).
- **`dig`** builds a DNS question itself and sends it to the server in `/etc/resolv.conf`. Here that is
  `127.0.0.53`, resolved's *stub listener*: a small DNS server resolved runs on the host itself, for tools
  like `dig`.
- **`resolvectl query`** asks systemd-resolved directly, over D-Bus, the system's message bus.

```show
title: "Three tools, three paths to an answer"
text: "Simulated: how a lookup works on a healthy host with systemd-resolved. Live mode animates the real DNS packets on srv1–r1."
live: {link: "srv1:eth1", filter: DNS, color: "#1c7ed6"}
tables:
  "who reads what":
    columns: [tool, path on srv1]
    rows:
      - ["getent hosts", "C library → /etc/nsswitch.conf → each source in order"]
      - ["dig", "/etc/resolv.conf → 127.0.0.53, resolved's stub listener"]
      - ["resolvectl query", "straight to resolved, over D-Bus"]
simulate:
  - caption: "A program calls the C library. The library reads the hosts: line of /etc/nsswitch.conf and asks each source it names, left to right, until one answers."
  - caption: "/etc/hosts has no line for intranet, so a source that knows DNS must answer. On this host, DNS questions go through systemd-resolved."
  - caption: "resolved adds the search domain lab.example, making intranet.lab.example, and asks ns1: the DNS server netplan gave it for eth1."
    send:
      - {path: [srv1, r1, ns1], label: "A? intranet.lab.example", color: "#1c7ed6"}
  - caption: "ns1 answers, resolved keeps the answer in its cache and hands it back to whoever asked. All three tools end at resolved and ns1; they differ only in how they reach resolved, and only getent's path runs through nsswitch.conf."
    send:
      - {path: [ns1, r1, srv1], label: "A 192.168.2.10", color: "#2b8a3e"}
```

```show
title: "Three tools on a healthy host, and what each answered"
text: "Step through one name, ns1, asked three ways on a healthy srv1 from the name-resolution lab: the path each tool took and the answer it printed."
simplifies: "From a throwaway run of hostnet-config-name-resolution after its tasks, not this lab: a healthy baseline only. Timing and flag lines are left out."
scene: {type: table, from: "hostnet-config-name-resolution, srv1: getent, dig, resolvectl query for ns1 (throwaway run)"}
tables:
  "a healthy srv1, name ns1":
    columns: [tool, path it takes, answer it printed]
    rows:
      - ["getent hosts ns1", "C library → nsswitch.conf", "…"]
      - ["dig ns1.lab.example", "resolv.conf → 127.0.0.53", "…"]
      - ["resolvectl query ns1", "straight to resolved", "…"]
simulate:
  - caption: "getent goes through the C library, which follows the hosts: line of /etc/nsswitch.conf. /etc/hosts had no line for ns1; resolved answered, with the IPv6 address getent hosts asks for first."
    tables: {"a healthy srv1, name ns1": {set: [["getent hosts ns1", "C library → nsswitch.conf", "2001:db8:2::10 (IPv6)"]]}}
    mark: {"a healthy srv1, name ns1": {"getent hosts ns1": ok}}
  - caption: "dig never reads nsswitch.conf. It sends a DNS query to the server in /etc/resolv.conf, resolved's stub at 127.0.0.53, which dig names on its SERVER: line. It asked for an A record and got the IPv4 address."
    tables: {"a healthy srv1, name ns1": {set: [["dig ns1.lab.example", "resolv.conf → 127.0.0.53", "A 192.168.2.10, via 127.0.0.53"]]}}
    mark: {"a healthy srv1, name ns1": {"dig ns1.lab.example": ok}}
  - caption: "resolvectl asks systemd-resolved directly. It added the search domain itself, printed both addresses on link eth1, and says where the data came from: network, so ns1 was asked."
    tables: {"a healthy srv1, name ns1": {set: [["resolvectl query ns1", "straight to resolved", "both, Data from: network"]]}}
    mark: {"a healthy srv1, name ns1": {"resolvectl query ns1": ok}}
  - caption: "On a healthy host all three agree on ns1's addresses, though each reached resolved its own way. When they disagree, the path where the answers part tells you which file or service to read next."
```

### The tools and the questions

Run the same names through all three paths. The **srv1 looks up the office's names** test in **Tests** does
something similar. The loop below takes each name in turn, prints a header line (`== name`), then tries it
with each tool:

```bash on:srv1
for n in srv1 intranet ws1.lab.example; do
  echo "== $n"
  getent hosts $n || echo "getent: nothing (exit $?)"
  resolvectl query $n 2>&1 | head -1
  dig +short +search $n
done
```

What each line does:

- `getent hosts $n` asks like a program does. `getent` prints nothing when it finds nothing, so the `echo`
  after it runs only on failure and prints the exit code (`$?`).
- `resolvectl query $n` asks resolved. `2>&1` keeps error messages too, and `head -1` keeps the first line,
  which holds the answer or the error.
- `dig +short +search $n` asks DNS through resolved's stub listener. `+short` prints only the answer, not the
  whole report; `+search` adds the search domain from `/etc/resolv.conf` to a short name, as resolved does.

Here is what healthy answers look like, for names every path can answer: `srv1` comes from `/etc/hosts`, and
`ns1.lab.example` from DNS:

```bash on:srv1
getent hosts srv1
resolvectl query ns1.lab.example
dig ns1.lab.example | grep -E 'status|ANSWER SEC|^ns1|SERVER'
```

```text
127.0.1.1       srv1.lab.example srv1
ns1.lab.example: 192.168.2.10                               -- link: eth1

-- Information acquired via protocol DNS in 837us.
-- Data is authenticated: no; Data was acquired via local or encrypted transport: no
-- Data from: network
;; ->>HEADER<<- opcode: QUERY, status: NOERROR, id: 64298
;; ANSWER SECTION:
ns1.lab.example.	0	IN	A	192.168.2.10
;; SERVER: 127.0.0.53#53(127.0.0.53) (UDP)
```

Read it one tool at a time:

- **`getent`** printed the address, then the names on that line of `/etc/hosts`. When it finds nothing it
  prints nothing; its exit code tells you. 0 means found, and 2 means "one or more supplied key could not be
  found in the database" (getent(1)). So `exit 2` is a clean "not found", not a crash.
- **`resolvectl`** printed the address and the link whose DNS server answered (`link: eth1`). `Data from:
  network` means it asked `ns1` rather than answering from its cache.
- **`dig`**: `status: NOERROR` means the server found the name. The answer line reads: name, time to live in
  seconds (here `0`), class `IN` (Internet), record type `A` (an IPv4 address), and the address. `SERVER:
  127.0.0.53` is resolved's stub listener, reached over the User Datagram Protocol (UDP). So a `dig` answer
  proves that resolved and `ns1` both work.

`resolvectl status eth1` shows which DNS server and search domain resolved has for the link. Now ask:

1. Which names fail through `getent` and work through the other two? Short names, long names, or both? A name
   from `/etc/hosts`?
2. `getent` follows `/etc/nsswitch.conf`, as every program does (nsswitch.conf(5), getent(1)). Read its
   `hosts:` line the way the library does. Which sources does it name, and in which order? What does each
   bracketed action, such as `[NOTFOUND=return]`, tell the library to do?
3. Does the failing path send any packet at all? Empty resolved's cache with `resolvectl flush-caches`, start
   `timeout 10 tcpdump -lni eth1 port 53` (port 53 is DNS), and run `getent hosts intranet`. Then do the same
   with `dig`.
4. What should that line say on this server, given how `srv1` gets its names? `hostnet-config-name-resolution`
   and the module's reading lesson show how the pieces fit.

For question 3, this is what `dig ns1.lab.example` sends after a cache flush:

```text
17:11:44.786243 IP 192.168.1.10.42792 > 192.168.2.10.53: 64315+ [1au] A? ns1.lab.example. (44)
17:11:44.786547 IP 192.168.2.10.53 > 192.168.1.10.42792: 64315* 1/0/1 A 192.168.2.10 (60)
```

One query goes from `srv1` to port 53 on `ns1`, and one answer comes back. The first line is the question:
`64315` is the query's ID, `A?` asks for an IPv4 address, and `(44)` is the size in bytes. The second line is
the answer with the same ID: `1/0/1` counts the records in its answer, authority and additional sections,
and `A 192.168.2.10` is the answer itself (tcpdump(1)). Compare this with what `getent` sends.

<details class="deeper"><summary>Going deeper: the other marks in those two lines</summary>

The marks after the ID are flags (tcpdump(1), "UDP name server requests"). In the question, `+` means
"recursion desired": the client asks the server to find the answer for it. `[1au]` says the question carries
one additional record. In the answer, `*` means the answer is authoritative: `ns1` holds the `lab.example`
zone itself rather than passing on someone else's answer.

</details>

**Task 2.** Make programs on `srv1` find the office's names, short (`intranet`) and long (`ws1.lab.example`).

### Confirm it

Repeat the loop above. Every name must now come back from `getent` with the same address `dig` gives. Then
try a real program, `curl -s -m3 http://intranet/`, which should print `intranet on ns1`.

Then ask what a restart would rebuild. If your fix is in a file, it stays. If it was a command that changed
only the running state, redo the restart's step for that piece (Concepts, "Proving a fix will survive") and
test again.

**Close the ticket:** one sentence for the application team, and one for your team. Then answer: why was the
ticket's own clue, "`dig` works", the shortest way to the cause?

## Part 4 — Ticket 3: the reports page from the new wing

### The symptom

With Ticket 1 fixed, `ws1` reaches `srv1`, but not its reports page. One port, from one client.

A web page travels over the Transmission Control Protocol (TCP), and every TCP connection starts with a
three-step handshake:

1. The client sends a *synchronize* (SYN) segment: "I'd like to connect to this port."
2. The server answers with a SYN-ACK: its own SYN, plus an *acknowledgment* (ACK) of the client's.
3. The client sends an ACK, and the connection is open.

Reproduce the ticket with **ws1 asks for srv1's reports page** in **Tests**, and note *how* it fails. An
immediate refusal and a three-second timeout are different faces of a lost connection (`hostnet-monitoring`,
Part 3).

```show
title: "How an input chain decides, read like the kernel reads it"
text: "Simulated: a healthy SYN from ws1 to an allowed port, rule by rule. Live mode animates ws1's real port 8443 traffic on srv1–r1."
live: {link: "srv1:eth1", filter: "tcp port 8443", label: "TCP :8443", color: "#e8590c"}
tables:
  "srv1 input chain, for this SYN":
    columns: [rule, "does every match fit?"]
    rows: []
simulate:
  - caption: "ws1 sends a SYN to srv1. r1 forwards it; it arrives on srv1 eth1 and enters the input chain, the list of rules for traffic addressed to srv1 itself."
    send:
      - {path: [ws1, r1, srv1], label: "SYN :8443", color: "#e8590c"}
  - caption: "The kernel reads the chain from the top. The SYN starts a new connection, so the rules for established connections don't match; nor do the rules for traffic from lo (srv1 talking to itself) or for ICMP."
    tables: {"srv1 input chain, for this SYN": {set: [["ct state, iif lo, ICMP", "no"]]}}
  - caption: "A rule matches only if every match in it fits the packet. The first accept rule that matches wins, and the kernel reads no further."
    tables: {"srv1 input chain, for this SYN": {set: [["an accept rule for this port and source", "yes: accept"]]}}
  - caption: "nginx's listening socket answers with a SYN-ACK, and later segments pass the established-connection rule. Had no rule matched, the SYN would have reached the counter at the end and the chain's policy: drop."
    send:
      - {path: [srv1, r1, ws1], label: "SYN-ACK", color: "#1c7ed6"}
```

### The tools and the questions

Start a capture on `srv1` for port 8443 only. The **Capture on srv1 for 12 seconds** entry in **Tests** does
the same. Then ask for the page from `ws1`:

```bash on:srv1
timeout 15 tcpdump -lni eth1 tcp port 8443
```

```bash on:ws1
curl -s -m3 http://192.168.1.10:8443/; echo "curl exit $?"
```

| Part | What it does |
|---|---|
| `curl -s` | silent: no progress bar, only the page (or nothing) |
| `-m3` | gives up after 3 seconds in total |
| `echo "curl exit $?"` | prints curl's exit code: 0 for success, or 7 and 28 as in Part 1 |

For comparison, here is a healthy conversation on port 80, from `ns1`, as `srv1` sees it:

```text
17:11:59.345391 IP 192.168.2.10.55156 > 192.168.1.10.80: Flags [S], seq 1962493172, win 64240, options [mss 1460,sackOK,TS val 3369505509 ecr 0,nop,wscale 7], length 0
17:11:59.345413 IP 192.168.1.10.80 > 192.168.2.10.55156: Flags [S.], seq 370712596, ack 1962493173, win 65160, options [mss 1460,sackOK,TS val 4250699515 ecr 3369505509,nop,wscale 7], length 0
17:11:59.345438 IP 192.168.2.10.55156 > 192.168.1.10.80: Flags [.], ack 1, win 502, options [nop,nop,TS val 3369505509 ecr 4250699515], length 0
```

Read the `Flags` field of each line (tcpdump(1)): `[S]` is the client's SYN, `[S.]` the server's SYN-ACK (the
dot means ACK), and `[.]` the client's ACK. That is the whole three-step handshake. The addresses show the
direction: a temporary port on `ns1`, `55156`, talks to `srv1`'s port `80`, and back.

<details class="deeper"><summary>Going deeper: the rest of each line</summary>

`seq` and `ack` are TCP's byte counters. Each side picks a random starting number and acknowledges the
other's plus one, which is why the SYN-ACK says `ack 1962493173` to a SYN with `seq 1962493172`. After the
handshake tcpdump shows them relative to the start, so the third line says `ack 1`. `win` and the `options`
are settings each side offers for the data to come, such as the maximum segment size (`mss 1460`). `length 0` means
the segment carries no data: the handshake is all control.

</details>

Remember the three faces from `hostnet-monitoring`:

| You see | It means |
|---|---|
| a SYN-ACK (`[S.]`) | the service answered |
| a reset (`[R.]`) | the host's stack said "nothing here" (a refusal) |
| silence, with the same SYN repeated | something dropped it |

One more thing about firewall counters. Loading a ruleset from its file starts every counter in it again from
zero. So read a counter twice, a few seconds apart, rather than once. Then ask:

1. Does `ws1`'s SYN arrive? Does anything leave in answer: a SYN-ACK, a reset, nothing?
2. Does a program listen on 8443 (`ss -ltnp`), and does it answer locally (`curl -s http://127.0.0.1:8443/`
   on `srv1`)? That separates the service from the network.
3. Does the firewall's final counter rise while `ws1` tries? Read it before and after with
   `nft list chain inet filter input | grep counter`; the line shows `packets` and `bytes`.
4. Read the input chain from the top, as the kernel does, with `ws1`'s SYN in mind: its addresses, its
   protocol and its ports. For each rule, does *every* match in it fit that packet?
5. Is the running ruleset the same as the file? Compare `nft list ruleset` with `/etc/nftables.conf`.

**Task 3.** Let `ws1` open the reports page. The fix must be in `/etc/nftables.conf`, and `srv1` must still
drop every connection the file doesn't name.

### Confirm it, and prove it survives

Check the file, load it exactly as `nftables.service` does at boot, and confirm the service is enabled to
load it at the next boot:

```bash on:srv1
nft -c -f /etc/nftables.conf && echo "the file is valid"
nft -f /etc/nftables.conf
systemctl is-enabled nftables
```

`nft -c -f` reads the file and checks it without loading anything (`-c` is "check"); `-f` alone loads it
(nft(8)). `systemctl is-enabled` should print `enabled`. Then repeat the user's test, and one more:

```bash on:ws1
curl -s -m3 http://192.168.1.10:8443/; echo "curl exit $?"
nc -zv -w2 192.168.1.10 2222
```

`nc -z` only tries to connect, sending no data; `-v` reports the result; `-w2` gives up after 2 seconds
(nc(1)).

The page should print `srv1 reports: December figures`. The second test checks the design. Nothing on `srv1`
names port 2222, so it must still time out: not be refused, and not be accepted.

A rule added with `nft add rule` or `nft insert rule` would pass the first test today. It would be gone the
next time the file is loaded. The **Checks** panel therefore tests the file itself: it loads
`/etc/nftables.conf` into a separate, empty test network on `srv1` and tries the reports port there, so only
what the file says counts.

**Close the ticket:** one sentence for finance, and one for your team. Then answer: which other services on
`srv1` might the new wing need, and how would you find out before the next ticket does?

## Implementation notes

- **Containers instead of a reboot.** `srv1` is a container and is not rebooted here. `netplan apply` and
  `nft -f /etc/nftables.conf` rebuild the same state its boot built, which is what the checks run.
- **`r1`** runs FRR with only static and connected routes; `ws1` and `ns1` use it as their default gateway.
- **Captures on `r1`** with `-i any` use Linux's "cooked" link type, so they show the interface and direction
  but no Ethernet addresses. Use `-e` on a single interface when you need the MAC addresses.
- **Traffic** is only what you send: pings, a few lookups and `curl` requests.

## Summary

- A ticket describes a symptom from far away. Turn it into a test you can repeat from the user's side before you look
  for a cause.
- Ask one question per layer, from the link upward, and let each answer rule a layer in or out.
- The order matters because each layer stands on the one below it, but evidence you already hold lets you skip ahead.
- A configuration file tells you what someone meant; a capture tells you what happened. You watched one healthy ping
  pass through the router first, so you know what normal looks like.
- Everything on the server exists twice, as running state in the kernel and as files that will be rebuilt later, and
  the two can drift apart.
- A fix is proved when you have rebuilt the running state from the files yourself and the user's test still passes.
- Check a file before you load it, because a mistake in a server's network configuration can also cut off your own way
  in.
- Change one thing at a time, and undo a change that didn't help before you try the next idea.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Symptom | what the user sees, which you first turn into a repeatable test | From the symptom to the cause, one layer at a time |
| Evidence | what a tool shows about one layer, which rules that layer in or out | From the symptom to the cause, one layer at a time |
| Carrier | the sign of a working cable or virtual link | From the symptom to the cause, one layer at a time |
| Running state | what the kernel holds now: addresses, routes and the loaded firewall rules | Running state and stored files |
| Stored files | what will be rebuilt at the next boot, or the next time a manager applies them | Running state and stored files |
| Ruleset | the loaded firewall rules | Running state and stored files |
| Drift | the running state and the files no longer agreeing | Running state and stored files |
| Capture | a recording of the packets that cross an interface, which shows what arrived and what left | Part 1, How it works |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check hostnet-troubleshooting
```

## Further consideration

1. All three faults were already in place before the restart; the restart only made them visible. What would
   you run after any change to a server's network files, so the next restart holds no surprises?
2. Ticket 2 said "`dig` works", and that was true. Which other tools on a Linux host bypass the C library's
   lookup, and why does it matter which one you test with?
3. `srv1`'s firewall answers nothing it doesn't name, so the new wing saw only timeouts. Would logging the
   dropped packets (nft(8), the `log` statement) have shortened Ticket 3, and what would it cost on a busy
   server?
4. The new wing is a new network. Write the checklist for adding a client network to a site, server by server.

## Reference

- [netplan documentation, YAML configuration](https://netplan.readthedocs.io/en/stable/netplan-yaml/): `ethernets`, `addresses`, `routes` with `to` and `via`, `nameservers` (Concepts, Ticket 1)
- [netplan documentation, netplan apply](https://netplan.readthedocs.io/en/stable/netplan-apply/), [netplan try](https://netplan.readthedocs.io/en/stable/netplan-try/), [netplan generate](https://netplan.readthedocs.io/en/stable/netplan-generate/), [netplan get](https://netplan.readthedocs.io/en/stable/netplan-get/): rebuilding and checking the network from the YAML (Concepts, Ticket 1)
- [networkctl(1)](https://www.freedesktop.org/software/systemd/man/latest/networkctl.html): links, `OPERATIONAL` and `SETUP` states, `status` (Part 1)
- [ip-route(8)](https://man7.org/linux/man-pages/man8/ip-route.8.html): `ip route get`, `proto` (Part 1, Ticket 1)
- [ip-neighbour(8)](https://man7.org/linux/man-pages/man8/ip-neighbour.8.html): neighbor entries and their states (Ticket 1)
- [ping(8)](https://man7.org/linux/man-pages/man8/ping.8.html): `-c` and `-W` (Part 1, Ticket 1)
- [timeout(1)](https://man7.org/linux/man-pages/man1/timeout.1.html): stopping a command after a time limit (Parts 1–4)
- [nsswitch.conf(5)](https://man7.org/linux/man-pages/man5/nsswitch.conf.5.html): sources, their order and `[STATUS=ACTION]` items (Ticket 2)
- [getent(1)](https://man7.org/linux/man-pages/man1/getent.1.html): the `hosts` database through the C library, exit codes (Ticket 2)
- [systemd-resolved.service(8)](https://www.freedesktop.org/software/systemd/man/latest/systemd-resolved.service.html): the ways programs reach resolved, the stub listener on 127.0.0.53, `/etc/resolv.conf` handling (Ticket 2)
- [resolvectl(1)](https://www.freedesktop.org/software/systemd/man/latest/resolvectl.html): `query`, `status`, `flush-caches` (Ticket 2)
- [dig, in the BIND 9 manual pages](https://bind9.readthedocs.io/en/stable/manpages.html): `+short`, `+search` and the answer's fields (Ticket 2)
- [nft(8)](https://www.netfilter.org/projects/nftables/manpage.html): rule matching, the `counter` and `log` statements, `-c` and `-f` (Concepts, Ticket 3)
- [nc(1), OpenBSD netcat](https://man.openbsd.org/nc.1): `-z`, `-v`, `-w` (Ticket 3)
- [tcpdump(1)](https://www.tcpdump.org/manpages/tcpdump.1.html): `-i any`, `-e`, `-n`, `-l`, `-c`, TCP flags and DNS lines in the output (Part 1, Tickets 1–3)
- [pcap-filter(7)](https://www.tcpdump.org/manpages/pcap-filter.7.html): `icmp or arp`, `port 53`, `tcp port 8443` (Tickets 1–3)
- [systemd.network(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.network.html): `[Route]` sections (Ticket 1)
- [Everything curl, exit codes](https://everything.curl.dev/cmdline/exitcode.html): what exit codes 7 and 28 mean (Part 1, Ticket 3)
- [Baltimore Sun, "Michael John Muuss, 42, computer expert whose software had key role in Internet"](https://www.baltimoresun.com/2000/11/25/michael-john-muuss-42-computer-expert-whose-software-had-key-role-in-internet/), November 25, 2000: Muuss wrote ping in one evening in 1983 (Introduction)
- [RFC 791 §1.4](https://www.rfc-editor.org/rfc/rfc791.html#section-1.4): each datagram is independent of the others (Concepts)
- [RFC 1122 §1.1.2](https://www.rfc-editor.org/rfc/rfc1122.html#page-7): conversation state is kept in the hosts, not the routers (Concepts)
- [netplan documentation, general structure](https://netplan.readthedocs.io/en/stable/structure-id/): only the YAML is persistent (Concepts)
