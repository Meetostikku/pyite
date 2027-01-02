# Forwarding and NAT on a Linux gateway

## Introduction

**What it is.** A Linux host with two network cards can become a router: it passes packets from one side to
the other. **Network Address Translation (NAT)** goes one step further and rewrites the addresses on the way, so
that a whole office with private addresses can share one public address, and a server inside can be published on
a public port. `hostnet-primer` and `hostnet-reading-netfilter` tell where the kernel's packet filter came from;
this Introduction tells where NAT came from.

**Where it came from.** In the early 1990s the Internet was running short of addresses, and its routing tables
were growing too fast. New protocols with longer addresses were on the way, but not ready. Kjeld Egevang of Cray Communications and Paul
Francis of NTT described NAT in May 1994 as a stopgap that "may be a good short term solution". Francis had published the design with Tony Eng the year before, and
had the idea of reusing addresses from Van Jacobson. Its "huge advantage", they wrote, was that it could be installed
step by step, without changing hosts or routers. They were frank about the price too, listing its hiding of a
host's identity as "generally a negative effect"
([Request for Comments (RFC) 1631, §1 and §4](https://www.rfc-editor.org/rfc/rfc1631.html#section-1)). That explains why it spread: one office could
adopt it on a Monday without asking anybody.

Paul "Rusty" Russell founded the netfilter project, which set out to redesign the
earlier ipchains firewall (netfilter.org, About). He wrote both guides this lab quotes. Explaining NAT to Linux users a
few years after that memo, he was less impressed. Links on the way were never meant to alter packets, so NAT "is always
something of a crock", he wrote, and in a perfect world you wouldn't want it
([NAT HOWTO, §2.1 and §2.2](https://www.netfilter.org/documentation/HOWTO/NAT-HOWTO.txt)).

**Where this lab fits.** This is the fourth lab of the series on host firewalls, NAT and proxies. After
`hostnet-firewall-nftables`, `hostnet-firewall-firewalld` and `hostnet-firewall-ufw` protected single servers, you
turn the office gateway `gw1` into a router that forwards, translates and filters. Its rules stay in place for
`hostnet-firewall-reverse-proxy`, which ends the series.

## Before you start

- `hostnet-firewall-nftables`: tables, base chains, policies, `/etc/nftables.conf` and `nftables.service`,
  and the connection tracking states new, established, related and invalid.
- `security-firewalls-nat` (optional) adds NAT to a zone firewall between networks; this lab builds it on one Linux host.

## Scenario

`srv1` and `el1` have their own firewalls. Now the office needs the Internet. `gw1` is a Debian box with one
leg on the office local area network (LAN) and one on the Internet. It is to become the office router, and
must do three things:

1. pass packets between its two interfaces;
2. hide the LAN's private addresses behind its own public one;
3. publish `srv1`'s web site on its public port 8080.

Then you find out what all that address translation does not protect, and close it.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `gw1` | Linux (Debian 13, nftables 1.1.3) | the gateway you configure; forwarding is off | `eth1` `203.0.113.1/24` (Internet side); `eth2` `192.168.10.1/24` (LAN side) |
| `ext1` | Linux (Debian 13) | a web server on the Internet; its page says who asked | `eth1` `203.0.113.10/24`; a route to `192.168.10.0/24` via `203.0.113.1` |
| `srv1` | Linux (Debian 13) | the office web server, its firewall managed by ufw since `hostnet-firewall-ufw` | `eth1` `192.168.10.10/24`, default route via `gw1` |
| `el1` | Linux (AlmaLinux 10) | the second web server, firewalld from `hostnet-firewall-firewalld` | `eth1` `192.168.10.11/24`, default route via `gw1` |
| `ws1` | Linux (Debian 13) | the administrator's workstation | `eth1` `192.168.10.20/24`, default route via `gw1` |
| `sw1` | Linux bridge | the LAN switch | — |

> **What's real here.** Every node is a Linux container on the lab's virtual machine, with its own network
> and its own nftables rules, sharing the virtual machine's kernel. The forwarding, the translations and the
> filtering are the kernel's real ones, and the captures show real packets. The animated cards are simulations that replay what the commands do,
> step by step.

> **Three things stand in for the real world:**
>
> - **The Internet** is one link and one host, `ext1`. Its addresses come from `203.0.113.0/24`, a
>   documentation range (RFC 5737).
> - **`ext1`'s route to the office's private network.** A real Internet provider would not carry it (see
>   "Private addresses" below). It is there on purpose, so you can see in Part 4 what happens when someone
>   does route those addresses at you.
> - **A reboot.** `gw1` can't really reboot, so Part 1 loads the settings files the way a boot does, with
>   `sysctl --system`.

## Concepts for this lab

### A host that forwards

By default Linux delivers Internet Protocol (IP) packets addressed to itself and throws away the rest.
Packets that only pass through, in on `eth2` and out of `eth1`, are routed on only if `net.ipv4.ip_forward`
is 1. Its default is 0 (kernel documentation, ip-sysctl, "Forward Packets between interfaces"). Setting it
to 1 makes a host a router.

**Why off by default?** Some early Internet hosts carried router code of their own, and opinions were divided on
whether that was wise. The rules for Internet hosts, written in 1989, took the careful side: a host with such code
must have a switch to disable it, and the switch must default to not forwarding
([RFC 1122 §3.1](https://www.rfc-editor.org/rfc/rfc1122.html#section-3.1)).

The 1995 router requirements explain
the worry. A host that forwards "becomes part of the Internet infrastructure", so its mistakes can disrupt
communication between other machines, not just its own
([RFC 1812 §2.2.8.1](https://www.rfc-editor.org/rfc/rfc1812.html#section-2.2.8.1)). Becoming a router should be a
decision, not an accident of having two network cards.

`sysctl -w` changes the running value, which a reboot forgets. At boot, `systemd-sysctl.service` reads
`/etc/sysctl.d/*.conf` (and the same directory under `/run`, `/usr/local/lib` and `/usr/lib`), all sorted
by file name (sysctl.d(5)). A file there is how the setting survives.

Why several directories instead of one big file? Because two parties write settings. Packages put theirs under the
system directories, and the one in this lab is reserved for the local administrator, whose files can override them
([sysctl.d(5)](https://man7.org/linux/man-pages/man5/sysctl.d.5.html)). An upgrade can then replace the package's
file without touching yours. The cost is that no single file tells the whole story, so ask the kernel for the
running value when you need to be sure.

### Where the translations happen

The kernel's packet filter, netfilter, has fixed **hooks**: points on a packet's way through the host where
nftables chains can be attached (`hostnet-firewall-nftables` used the `input` hook). A forwarded packet
passes three of them on `gw1` (nft(8), "Address families"):

1. `prerouting`, as it arrives, before the routing decision;
2. `forward`, after routing has decided it is passing through;
3. `postrouting`, just before it leaves.

**NAT** rewrites addresses at the two ends:

| Translation | Rewrites | Hook | Why there |
|---|---|---|---|
| source NAT (`snat`, `masquerade`) | the source address | `postrouting` | the outgoing interface is known only after routing |
| destination NAT (`dnat`) | the destination address (and port) | `prerouting` | the new destination must be known before routing picks the way |

nft(8) says the same: masquerade "makes sense only in postrouting", dnat is valid "in the prerouting and
output chains". **Masquerade** is "a special form of snat which always uses the outgoing interface's IP
address". It is made for gateways whose public address can change.

The netfilter project's guide to NAT has dial-up links in mind, where every call could bring a new address. Masquerade
has a second trick for them: when the link goes down, its connections are forgotten, since they are lost anyway. For a
fixed address the guide recommends plain source NAT instead
([NAT HOWTO, §6.1.1](https://www.netfilter.org/documentation/HOWTO/NAT-HOWTO.txt)).

**Why at the two ends?** So that everything in between sees the real addresses. The source is changed last, and the
destination first. Routing and filtering, which sit in the middle, therefore deal with the LAN host's own address
and the server's own address, never with the public one.

The project's packet filtering guide draws the conclusion: design your packet
filter "completely ignoring any NAT you are doing"
([Packet Filtering HOWTO, §9](https://www.netfilter.org/documentation/HOWTO/packet-filtering-HOWTO.txt)). Keep it
in mind for Part 4. A filter rule for a published server that names the public port would never match, because by
then the packet carries the private address and port.

NAT chains have `type nat`. Their priority says where they run among other chains on the same hook: lower
runs first. The standard names are `dstnat` (−100) and `srcnat` (100).

### Connection tracking does the rest

Only the first packet of each connection goes through a nat chain. For Transmission Control Protocol (TCP),
that is the synchronize (SYN) segment that opens the connection. The nat rules set up a connection tracking
entry, and every later packet, in both directions, is translated from that entry (nft(8), "nat" chain type). The cards
call it a conntrack entry, short for connection tracking.

That is how replies find their way back. `ext1` answers `203.0.113.1`, and `gw1` remembers which LAN host
that conversation belongs to. The same entry carries a status, and `ct status dnat` matches packets of a
connection whose destination was translated (nft(8), "ct status"). `services-nat` builds the same
translations on routers, and `services-reading-netfilter-conntrack` shows the entries.

This memory is NAT's real price. A plain router can forget each packet as soon as it has sent it, and if it fails,
another can take over in mid-conversation. A translating gateway can't: only it knows which LAN host a reply belongs
to.

The authors of NAT said so from the start. Their memo lists as a disadvantage that it takes away an address's
meaning from end to end and makes up for it "with increased state in the network"
([RFC 1631 §1](https://www.rfc-editor.org/rfc/rfc1631.html#section-1)).

Two consequences follow. Restart the gateway
and open connections break. And both directions of a connection must pass through the same box, or the translation
can't be undone.

### Private addresses

`192.168.10.0/24` is part of the private ranges in RFC 1918: any organization may use them, so they mean
nothing outside it. Internet providers are "expected to be configured to reject (filter out) routing
information about private networks" (RFC 1918). That is why the LAN needs a public address to share.

NAT itself was designed as a stopgap, as the Introduction tells.

A private address is not a lock. Anyone who does route `192.168.10.0/24` at `gw1`, as `ext1` here has been set up to do, can
reach it.

## Part 1 — Turning on forwarding

### The idea

`gw1` has an address on both networks, and `ws1` already sends it every packet meant for elsewhere (that is
what `ws1`'s default route means). `gw1` just drops them, because it is not allowed to forward. One kernel
setting changes that; a file in `/etc/sysctl.d` makes it permanent.

### See it

Read the current value, and see which settings files exist:

```bash on:gw1
sysctl net.ipv4.ip_forward
ls /etc/sysctl.d/
```

```text
net.ipv4.ip_forward = 0
README.sysctl
```

Forwarding is off, and the directory holds only Debian's `README.sysctl`, no settings file.

Run **Tests** ▸ "ws1 fetches ext1's page": it prints nothing, because the request never gets past `gw1`.

**Predict.** With forwarding on and no NAT yet, will `ext1`'s page say `you are 192.168.10.20` or
`you are 203.0.113.1`?

```show
title: "ws1 asks ext1 for a page"
text: "Step through ws1's first packet to ext1, before and after Task 1."
simplifies: "Only the first packet and its reply are drawn; the rest of the TCP handshake and the web page are left out."
tables:
  "gw1":
    columns: [setting, value]
    rows:
      - ["net.ipv4.ip_forward", "0"]
start:
  ports: {gw1:eth2: {text: "forward off", tone: bad}}
simulate:
  - caption: "ws1 sends its SYN to its default gateway, gw1. The packet is not for gw1, and gw1 may not forward it, so it is dropped."
    send: [{path: [ws1, sw1, gw1], label: "SYN → 203.0.113.10", color: "#e8590c", drop: "not forwarding"}]
  - caption: "Task 1 sets net.ipv4.ip_forward = 1, in the kernel and in /etc/sysctl.d."
    ports: {gw1:eth2: {text: "forwarding", tone: ok}}
    tables: {"gw1": {set: [["net.ipv4.ip_forward", "1"]]}}
  - caption: "gw1 now routes the SYN out of eth1, unchanged: its source is still 192.168.10.20."
    send: [{path: [ws1, sw1, gw1, ext1], label: "from 192.168.10.20", color: "#e8590c"}]
  - caption: "ext1 answers 192.168.10.20. It can only do so because someone routed the office's private network at gw1; on the real Internet this reply would have no route. Forwarding works, but the private address leaks: Part 2 fixes that."
    send: [{path: [ext1, gw1, sw1, ws1], label: "to 192.168.10.20", color: "#c2255c"}]
```

**Task 1.** Turn on IPv4 forwarding with a file in `/etc/sysctl.d`, and load it:

```bash on:gw1
printf '# gw1 is the office router: forward IPv4 between its interfaces\nnet.ipv4.ip_forward = 1\n' > /etc/sysctl.d/90-forwarding.conf
sysctl -p /etc/sysctl.d/90-forwarding.conf
```

- `printf '…' > FILE` writes the text into the file; each `\n` is a line break. The file gets two lines: a
  comment and `net.ipv4.ip_forward = 1`.
- `sysctl -p FILE` loads the settings in that one file into the running kernel, and prints each one it set
  (sysctl(8)).

```text
net.ipv4.ip_forward = 1
```

```bash on:ws1
curl -sS -m3 http://203.0.113.10/
```

`-s` hides the progress bar, `-S` still shows an error, `-m3` gives up after 3 seconds (curl(1)).

```text
ext1 (on the Internet): you are 192.168.10.20
```

Now prove the file is what a boot would read: switch forwarding off by hand, then load every sysctl file
the way boot does:

```bash on:gw1
sysctl -w net.ipv4.ip_forward=0
sysctl --system | grep -E 'forwarding|ip_forward'
```

- `sysctl -w KEY=VALUE` sets one value in the running kernel only.
- `sysctl --system` loads every settings file in the system directories, as at boot (sysctl(8)).
- `grep -E 'forwarding|ip_forward'` keeps only the lines about this lab's file and setting.

```text
net.ipv4.ip_forward = 0
* Applying /etc/sysctl.d/90-forwarding.conf ...
net.ipv4.ip_forward = 1
```

The first line is `sysctl -w` switching forwarding off. The second is `sysctl --system` naming the file it is
reading, and the third is the value that file set.

### What happened

`sysctl -p FILE` applied one file now. `sysctl --system` read all the directories sysctl.d(5) lists, in name
order, and your file put the value back. The `90-` prefix is a convention for "late": a file sorted after the
others wins when two set the same key (sysctl.d(5)). The manual even suggests ranges, 10 to 40 for packages and 60 to
90 for the administrator, so that local files always come after the vendor's.

The page proves forwarding works, and shows the problem the next Part solves: `ext1` saw a private address.
One more thing about `ip_forward`: changing it "resets all configuration parameters to their default state"
for a host or a router (ip-sysctl). So set it first, then tune the rest. The reset makes sense once you know that hosts
and routers follow different rulebooks: the same page names RFC 1122 for the first and RFC 1812 for the second. Flip
the switch, and Linux changes books.

```quiz
question: "On gw1, `sysctl net.ipv4.ip_forward` says 1, but there is no file in /etc/sysctl.d. What happens after a reboot?"
choices:
  - text: "Forwarding is off again: the running value is lost, and nothing sets it at boot"
    correct: true
    why: "systemd-sysctl applies only what the files say; the kernel default is 0."
  - text: "It stays on, because the kernel saves sysctl values at shutdown"
    why: "Nothing saves them; /proc/sys is the running state only."
  - text: "It stays on, because nftables needs it"
    why: "nftables doesn't change ip_forward; with it off, gw1 forwards nothing whatever the rules say."
```

## Part 2 — Masquerade: one public address for the LAN

### The idea

On the Internet, `ext1`'s answer to `192.168.10.20` would go nowhere: every office uses that range. So
`gw1` replaces the source address of everything leaving through `eth1` with its own public address,
`203.0.113.1`, and puts the private one back on the replies. `ext1` only ever talks to `gw1`.

One rule does it: `oifname "eth1" masquerade`, in a `nat` chain on the `postrouting` hook. `oifname` matches
the outgoing interface by name. Unlike `oif`, it also works for an interface that is created later (nft(8),
"meta").

How can a whole office share one address without the replies getting mixed up? The trick is the port. The address
alone no longer identifies a LAN host, but the pair of address and port does. If two hosts happen to pick the same
port, the gateway changes one of them. This refinement is formally called Network Address Port Translation (NAPT),
and its specification names just this case, a small office with a single address from its provider
([RFC 3022 §2.2](https://www.rfc-editor.org/rfc/rfc3022.html#section-2.2)).

**Predict.** `gw1`'s rule names only the outgoing interface. Which rule rewrites `ext1`'s reply back to
`192.168.10.20`?

```show
title: "Masquerade on gw1"
text: "Live: the web requests on the gw1–ext1 link, once Task 2 is done. Run Tests ▸ ws1 fetches ext1's page."
simplifies: "In the table, p stands for ws1's source port, a number its kernel picks for each connection. Only the first packet and one reply are drawn."
live: {link: "gw1:eth1", filter: HTTP, label: "HTTP", color: "#e8590c"}
tables:
  "gw1: connection tracking":
    columns: [original direction, reply direction]
    rows: []
simulate:
  - caption: "ws1 sends a SYN from 192.168.10.20 to ext1. gw1 routes it towards eth1."
    send: [{path: [ws1, sw1, gw1], label: "192.168.10.20 → ext1", color: "#e8590c"}]
  - caption: "In postrouting the masquerade rule matches: gw1 records the connection and rewrites the source to eth1's address. In the table, p is ws1's source port; the reply direction is what gw1 expects to come back."
    tables: {"gw1: connection tracking": {set: [["192.168.10.20:p → 203.0.113.10:80", "203.0.113.10:80 → 203.0.113.1:p"]]}}
    ports: {gw1:eth1: {text: "src 203.0.113.1", tone: ok}}
  - caption: "ext1 sees a request from 203.0.113.1 and answers it."
    send: [{from: gw1, to: ext1, label: "203.0.113.1 → ext1", color: "#e8590c"}, {from: ext1, to: gw1, label: "→ 203.0.113.1", color: "#c2255c", at: 1.4}]
  - caption: "The reply matches the tracked connection's reply direction, so gw1 puts back ws1's address and forwards it to the LAN. No second rule was needed."
    send: [{path: [gw1, sw1, ws1], label: "→ 192.168.10.20", color: "#c2255c"}]
```

**Task 2.** Write `gw1`'s `/etc/nftables.conf` with the masquerade rule, load it, and have the service load
it at boot:

```bash on:gw1
cat > /etc/nftables.conf <<'NFT'
#!/usr/sbin/nft -f
# gw1: address translation between the office LAN (eth2) and the Internet (eth1)
flush ruleset

table ip nat {
    chain postrouting {
        type nat hook postrouting priority srcnat; policy accept;
        oifname "eth1" masquerade
    }
}
NFT
nft -c -f /etc/nftables.conf && nft -f /etc/nftables.conf
systemctl enable nftables.service
nft list ruleset
```

Piece by piece:

| Piece | What it does |
|---|---|
| `cat > /etc/nftables.conf <<'NFT'` … `NFT` | writes every line up to the closing `NFT` into the file; the quotes stop the shell changing anything in it |
| `flush ruleset` | the file first removes every existing rule, so loading it twice gives the same result |
| `table ip nat` | a table for IPv4 (`ip`) named `nat` |
| `type nat hook postrouting priority srcnat; policy accept;` | a NAT chain on the `postrouting` hook; packets no rule matches pass unchanged |
| `oifname "eth1" masquerade` | packets leaving through `eth1` get `eth1`'s address as their source |
| `nft -c -f FILE` | checks the file without loading it (nft(8)); `&&` runs the load only if the check passed |
| `nft -f FILE` | loads the file |
| `systemctl enable nftables.service` | makes the service load `/etc/nftables.conf` at every boot |
| `nft list ruleset` | prints what the kernel now has |

```text
Created symlink '/etc/systemd/system/sysinit.target.wants/nftables.service' → '/usr/lib/systemd/system/nftables.service'.
table ip nat {
	chain postrouting {
		type nat hook postrouting priority srcnat; policy accept;
		oifname "eth1" masquerade
	}
}
```

The first line is `systemctl enable` at work: the link it creates is what starts the service at boot. The
rest is your table, as the kernel holds it.

Watch the translation on both of `gw1`'s interfaces at once. Start the capture, then run **Tests** ▸ "ws1
fetches ext1's page":

```bash on:gw1
tcpdump -ni any -c 2 'tcp[tcpflags] == tcp-syn and dst port 80'
```

- `-n` prints addresses and ports as numbers, not names.
- `-i any` captures on every interface, and labels each packet with the interface it was seen on.
- `-c 2` stops after 2 packets.
- `'tcp[tcpflags] == tcp-syn and dst port 80'` keeps only TCP packets with just the SYN flag set, going to
  port 80: the first packet of each web connection (pcap-filter(7)).

```text
17:14:45.628027 eth2  In  IP 192.168.10.20.34978 > 203.0.113.10.80: Flags [S], seq 2904992855, win 64240, options [mss 1460,sackOK,TS val 3194723777 ecr 0,nop,wscale 7], length 0
17:14:45.628049 eth1  Out IP 203.0.113.1.34978 > 203.0.113.10.80: Flags [S], seq 2904992855, win 64240, options [mss 1460,sackOK,TS val 3194723777 ecr 0,nop,wscale 7], length 0
2 packets captured
```

Read one line from the left:

| Field | First line | Meaning |
|---|---|---|
| time | `17:14:45.628027` | when the packet was seen, to the microsecond |
| interface, direction | `eth2  In` | seen arriving on `eth2` |
| source › destination | `192.168.10.20.34978 > 203.0.113.10.80` | address and port (after the last dot) on each side |
| `Flags [S]` | SYN | the first packet of a connection |
| `seq` | `2904992855` | the SYN's sequence number, picked by `ws1` |
| the rest | `win`, `options`, `length 0` | TCP details that don't change here |

The **Tests** panel shows `ext1 (on the Internet): you are 203.0.113.1`.

### What happened

The same SYN, same sequence number, appears twice. It arrives on `eth2` from `192.168.10.20`, and leaves
`eth1` from `203.0.113.1`, 22 microseconds later. Only the source address changed. Even the source port
stayed the same here, since nothing else on `gw1` was using it (`services-reading-netfilter-conntrack`
explains when it changes). That restraint is deliberate: Linux's NAT was written to alter a connection as little as
possible, and to remap a port only when it has to
([NAT HOWTO, §6.3.3](https://www.netfilter.org/documentation/HOWTO/NAT-HOWTO.txt)).

There is a loss to notice too. The page on the Internet side now says the same address whoever in the office asks. If
one laptop misbehaves, an outside complaint can only name the gateway. The NAT specification admits that what helps
privacy also makes the source of trouble harder to track down
([RFC 3022 §6.1](https://www.rfc-editor.org/rfc/rfc3022.html#section-6.1)). Finding the laptop is up to you, and you
can only do it if the gateway kept a record.

The reply needed no rule of its own: the connection tracking entry made for the first packet is what
translates everything after it, in both directions. The filter `tcp[tcpflags] == tcp-syn` keeps only the
first packet of each connection, which is the one the nat chain actually sees.

```show
title: "gw1's conntrack entry for ws1's request"
text: "Step through the one entry gw1's connection tracker holds after ws1 fetches ext1's page: what was sent, and what gw1 expects back."
simplifies: "From a run of this lab after its tasks; the entry's timer, mark and use fields are left out. The connection had already closed (TIME_WAIT)."
scene: {type: table, from: "hostnet-firewall-forwarding-nat on gw1: conntrack -L -p tcp after curl from ws1 (lab run)"}
tables:
  "gw1: conntrack -L -p tcp":
    columns: [direction, source, destination, means]
    rows:
      - [original, "…", "…", as ws1 sent it]
      - [reply, "…", "…", what gw1 expects back]
simulate:
  - caption: "ws1 fetches ext1's page. The first packet's addresses, as ws1 sent it: from 192.168.10.20, port 49784, to ext1's port 80. conntrack writes them down as the original direction."
    tables: {"gw1: conntrack -L -p tcp": {set: [[original, "192.168.10.20:49784", "203.0.113.10:80", as ws1 sent it]]}}
    mark: {"gw1: conntrack -L -p tcp": {original: info}}
  - caption: "The masquerade rule on eth1 rewrote the source to gw1's own address, so ext1 answers 203.0.113.1. The reply direction records exactly that: from ext1's port 80 to 203.0.113.1, port 49784."
    tables: {"gw1: conntrack -L -p tcp": {set: [[reply, "203.0.113.10:80", "203.0.113.1:49784", what gw1 expects back]]}}
    mark: {"gw1: conntrack -L -p tcp": {original: null, reply: ok}}
  - caption: "When ext1's answer arrives, it matches the reply direction, so gw1 puts back ws1's address and port and forwards it to the LAN. The two directions differ only in the address the rule changed. No second rule was needed."
    mark: {"gw1: conntrack -L -p tcp": {original: ok, reply: ok}}
  - caption: "ws1's curl printed ext1's page: 'you are 203.0.113.1'. ext1 only ever saw gw1's address. The entry is marked ASSURED, traffic seen both ways, and stays in TIME_WAIT for a while after the connection closed."
```

```quiz
question: "gw1 gets a new public address from its provider. What must change in /etc/nftables.conf?"
choices:
  - text: "Nothing: masquerade uses whatever address eth1 has when the connection starts"
    correct: true
    why: "That is what masquerade is for; snat to a fixed address would need editing."
  - text: "The masquerade rule must name the new address"
    why: "masquerade takes no address; it reads the outgoing interface's."
  - text: "The prerouting chain must be updated"
    why: "Source translation happens in postrouting; there is no prerouting chain yet."
```

## Part 3 — Destination NAT: a public port for srv1

### The idea

The office web site lives on `srv1`, which nobody on the Internet can address. Publish it on `gw1`'s public
address instead. Connections to `203.0.113.1` port 8080 get their destination rewritten to `192.168.10.10`
port 80. That happens in `prerouting`, so the routing decision that follows sends them to the LAN. `srv1`
answers through its default gateway, `gw1`, which undoes the translation on the way out. This is also called
**port forwarding**.

Why does this direction need a rule that names a server, when masquerade needed none? When the LAN calls out, the
first packet tells the gateway everything: who is asking, and from which port. A call from outside carries only the
public address. Nothing in it says which of the office's machines should answer, so you have to say it in advance. The
cost is that each public port can point to one place only. A second web server would need another port, another
address, or a proxy that reads the request, which is where the next lab goes.

**Predict.** What address will `srv1`'s page say the request came from: `203.0.113.10`, `203.0.113.1` or
`192.168.10.1`?

```show
title: "Port 8080 on gw1 becomes srv1's port 80"
text: "Step through ext1's request to 203.0.113.1:8080 after Task 3."
simplifies: "Only the SYN and the reply are drawn; the table follows the SYN's addresses through gw1."
tables:
  "gw1: the SYN's addresses":
    columns: [where, source, destination]
    rows: []
simulate:
  - caption: "ext1 sends a SYN to gw1's public address, port 8080."
    send: [{from: ext1, to: gw1, label: "→ 203.0.113.1:8080", color: "#e8590c"}]
    tables: {"gw1: the SYN's addresses": {set: [["arrives on eth1", "203.0.113.10", "203.0.113.1:8080"]]}}
  - caption: "In prerouting, the dnat rule rewrites the destination to 192.168.10.10:80. Routing now picks eth2."
    tables: {"gw1: the SYN's addresses": {set: [["after prerouting", "203.0.113.10", "192.168.10.10:80"]]}}
  - caption: "srv1 receives a SYN from 203.0.113.10 to port 80; its own firewall accepts the web."
    send: [{path: [gw1, sw1, srv1], label: "→ 192.168.10.10:80", color: "#e8590c"}]
  - caption: "srv1 replies to 203.0.113.10 through gw1, which changes the source back to 203.0.113.1:8080 from the tracked connection. ext1 gets its answer from the address it asked."
    send: [{path: [srv1, sw1, gw1, ext1], label: "from 203.0.113.1:8080", color: "#c2255c"}]
```

**Task 3.** Add a `prerouting` chain with the port forward, keeping the masquerade:

```bash on:gw1
cat > /etc/nftables.conf <<'NFT'
#!/usr/sbin/nft -f
# gw1: address translation between the office LAN (eth2) and the Internet (eth1)
flush ruleset

table ip nat {
    chain prerouting {
        type nat hook prerouting priority dstnat; policy accept;
        iifname "eth1" tcp dport 8080 dnat to 192.168.10.10:80
    }
    chain postrouting {
        type nat hook postrouting priority srcnat; policy accept;
        oifname "eth1" masquerade
    }
}
NFT
nft -c -f /etc/nftables.conf && nft -f /etc/nftables.conf
tcpdump -ni any -c 2 'tcp[tcpflags] == tcp-syn'
```

The new rule, word by word: `iifname "eth1"` matches packets that came in on `eth1`; `tcp dport 8080`
matches TCP to destination port 8080; `dnat to 192.168.10.10:80` rewrites the destination address and port.
The capture this time keeps every SYN, whatever its port.

While the capture waits, fetch the page from the Internet side:

```bash on:ext1
curl -s -m 3 http://203.0.113.1:8080/
```

```text
srv1: you are 203.0.113.10, X-Forwarded-For: 
```

And on `gw1`:

```text
17:14:51.766164 eth1  In  IP 203.0.113.10.51196 > 203.0.113.1.8080: Flags [S], seq 466216972, win 64240, options [mss 1460,sackOK,TS val 205448697 ecr 0,nop,wscale 7], length 0
17:14:51.766191 eth2  Out IP 203.0.113.10.51196 > 192.168.10.10.80: Flags [S], seq 466216972, win 64240, options [mss 1460,sackOK,TS val 205448697 ecr 0,nop,wscale 7], length 0
2 packets captured
```

The same SYN again (same sequence number): in on `eth1` to `203.0.113.1.8080`, out of `eth2` to
`192.168.10.10.80`.

### What happened

This time the destination changed and the source stayed: `srv1` sees `ext1`'s own address. The masquerade
rule didn't touch the packet, because it leaves through `eth2`, not `eth1`. `iifname "eth1"` limits the
forward to packets arriving from the Internet.

Keeping the visitor's real address is worth something. The web server's log shows who called, and its own firewall can
still judge by source. If the gateway had rewritten the source as well, every visitor on the Internet would look like
the gateway.

`srv1`'s reply goes to `203.0.113.10`, which `srv1` reaches through its default route, `gw1`. There,
connection tracking puts back `203.0.113.1:8080` as the source, so `ext1` sees an answer from the address it
asked. If `srv1`'s default route pointed anywhere else, the reply would leave untranslated. `ext1` never
opened a connection to that address, and TCP answers a segment that fits no connection with a reset
([RFC 9293 §3.5.2](https://www.rfc-editor.org/rfc/rfc9293.html#section-3.5.2)).

```show
title: "gw1's conntrack entry for port 8080"
text: "Step through the entry gw1's connection tracker holds after ext1 fetches 203.0.113.1:8080: the destination changes between the two directions."
simplifies: "From a run of this lab after its tasks; the entry's timer, mark and use fields are left out. The connection had already closed (TIME_WAIT)."
scene: {type: table, from: "hostnet-firewall-forwarding-nat on gw1: conntrack -L --orig-port-dst 8080 after curl from ext1"}
tables:
  "gw1: conntrack -L -p tcp --orig-port-dst 8080":
    columns: [direction, source, destination, means]
    rows:
      - [original, "…", "…", as ext1 sent it]
      - [reply, "…", "…", what gw1 expects back]
simulate:
  - caption: "ext1 asks gw1's public address for port 8080, from its port 54760. conntrack writes that down as the original direction."
    tables: {"gw1: conntrack -L -p tcp --orig-port-dst 8080": {set: [[original, "203.0.113.10:54760", "203.0.113.1:8080", as ext1 sent it]]}}
    mark: {"gw1: conntrack -L -p tcp --orig-port-dst 8080": {original: info}}
  - caption: "In prerouting, the dnat rule rewrote the destination to srv1's port 80. So the reply direction expects srv1, 192.168.10.10 port 80, to answer ext1 directly at 203.0.113.10."
    tables: {"gw1: conntrack -L -p tcp --orig-port-dst 8080": {set: [[reply, "192.168.10.10:80", "203.0.113.10:54760", what gw1 expects back]]}}
    mark: {"gw1: conntrack -L -p tcp --orig-port-dst 8080": {original: null, reply: ok}}
  - caption: "srv1's answer matches the reply direction, so gw1 changes its source back to 203.0.113.1:8080 before sending it out. ext1 gets its answer from the address it asked."
    mark: {"gw1: conntrack -L -p tcp --orig-port-dst 8080": {original: ok, reply: ok}}
  - caption: "ext1's curl printed srv1's page: 'srv1: you are 203.0.113.10'. srv1 saw ext1's real address, because only the destination was translated."
```

```quiz
question: "Why is the dnat rule in prerouting rather than postrouting?"
choices:
  - text: "The routing decision must see the new destination, 192.168.10.10, to send the packet out of eth2"
    correct: true
    why: "prerouting runs before routing; rewriting the destination after routing would be too late to change the way out."
  - text: "Because postrouting only sees packets gw1 itself sends"
    why: "postrouting sees every packet leaving, forwarded ones included; that's where masquerade works."
  - text: "Either hook works; prerouting is just the convention"
    why: "nft(8) allows dnat only in prerouting and output chains."
```

## Part 4 — NAT is not a firewall

### The idea

It is tempting to think the LAN is now hidden: from outside, there is only `203.0.113.1`. But NAT rewrites
addresses; it does not decide what may pass. `gw1` forwards anything it can route. `ext1`, a careless (or
curious) neighbor, has a route that sends `192.168.10.0/24` straight to `gw1`.

The belief is common because it is half true. Apart from the published port, a stranger's packet to the public
address finds no entry waiting for it, so it reaches nobody on the LAN. That is a side effect of the missing entry, not a decision to
refuse. A later RFC says it flatly: NAT "was not developed as a security mechanism"
([RFC 4864 §4.2](https://www.rfc-editor.org/rfc/rfc4864.html#section-4.2)). Another warns that it can even lower
security, because it creates "the illusion of a security barrier" without the intent of a managed firewall
([RFC 2993 §9](https://www.rfc-editor.org/rfc/rfc2993.html#section-9)). People who feel protected stop checking.

Run **Tests** ▸ "ext1 fetches the office's public address". The last line is `srv1`'s page, fetched by
private address, from the Internet.

The fix is a real filter in the `forward` hook. Its policy is `drop`, and it accepts only three kinds of
packet:

- replies to connections already allowed;
- the LAN going out to the Internet;
- from the Internet, only connections that `gw1` itself translated with `dnat`.

```show
title: "What may pass through gw1"
text: "Step through three packets from ext1, and srv1's reply, after Task 4."
simplifies: "Each packet is judged once by the forward chain; the table names the first rule that matched it."
tables:
  "gw1: forward chain":
    columns: [packet, rule, verdict]
    rows: []
start:
  ports: {gw1:eth1: {text: "forward: drop", tone: warn}}
simulate:
  - caption: "ext1 sends a SYN straight to 192.168.10.10:80. It arrived on eth1 and was not translated, so no rule accepts it."
    send: [{from: ext1, to: gw1, label: "→ 192.168.10.10:80", color: "#c92a2a", drop: "policy drop"}]
    tables: {"gw1: forward chain": {set: [["ext1 → 192.168.10.10:80", "none", drop]]}}
  - caption: "ext1 pings el1 at 192.168.10.11. Same story: dropped in forward, el1 never sees it."
    send: [{from: ext1, to: gw1, label: "ping 192.168.10.11", color: "#c92a2a", drop: "policy drop"}]
    tables: {"gw1: forward chain": {set: [["ext1 ping el1", "none", drop]]}}
  - caption: "ext1 sends a SYN to 203.0.113.1:8080. prerouting translated it, so ct status dnat matches and it is forwarded to srv1."
    send: [{path: [ext1, gw1, sw1, srv1], label: "→ :8080 → srv1:80", color: "#e8590c"}]
    tables: {"gw1: forward chain": {set: [["ext1 → :8080", "ct status dnat", accept]]}}
  - caption: "srv1's reply belongs to that connection: established, accepted, and translated back. In the end only the published port gets in from the Internet."
    send: [{path: [srv1, sw1, gw1, ext1], label: "reply", color: "#c2255c"}]
    tables: {"gw1: forward chain": {set: [["srv1's reply", "established", accept]]}}
```

First, the hole:

```bash on:ext1
curl -s -m3 http://192.168.10.10/
ping -c1 -W1 192.168.10.11 | grep received
nc -zv -w2 192.168.10.20 22
```

- `ping -c1 -W1` sends one ping and waits at most 1 second for the answer; `grep received` keeps the summary
  line.
- `nc -zv -w2` tries a TCP connection to the port and reports the result, giving up after 2 seconds.

```text
srv1: you are 203.0.113.10, X-Forwarded-For: 
1 packets transmitted, 1 received, 0% packet loss, time 0ms
nc: connect to 192.168.10.20 port 22 (tcp) failed: Connection refused
```

Three private addresses, three answers from inside the LAN.

**Predict.** The new forward chain drops everything from `eth1` that wasn't translated. Will `ws1` still reach
`ext1`, and will `ws1` still reach `srv1`, which is on its own LAN?

**Task 4.** Add a `filter` table with a `forward` chain to `gw1`'s file and load it:

```bash on:gw1
cat > /etc/nftables.conf <<'NFT'
#!/usr/sbin/nft -f
# gw1: address translation between the office LAN (eth2) and the Internet (eth1), and what may pass through
flush ruleset

table ip nat {
    chain prerouting {
        type nat hook prerouting priority dstnat; policy accept;
        iifname "eth1" tcp dport 8080 dnat to 192.168.10.10:80
    }
    chain postrouting {
        type nat hook postrouting priority srcnat; policy accept;
        oifname "eth1" masquerade
    }
}

table inet filter {
    chain forward {
        type filter hook forward priority filter; policy drop;
        ct state established,related accept
        ct state invalid drop
        iifname "eth2" oifname "eth1" accept
        iifname "eth1" ct status dnat accept
    }
}
NFT
nft -c -f /etc/nftables.conf && nft -f /etc/nftables.conf
nft list chain inet filter forward
```

The new chain, rule by rule:

| Rule | Accepts or drops |
|---|---|
| `policy drop` | anything no rule below accepts |
| `ct state established,related accept` | packets of connections already allowed, and related ones (such as Internet Control Message Protocol (ICMP) errors about them) |
| `ct state invalid drop` | packets that fit no known connection |
| `iifname "eth2" oifname "eth1" accept` | new connections from the LAN to the Internet |
| `iifname "eth1" ct status dnat accept` | new connections from the Internet whose destination `gw1` translated |

```text
table inet filter {
	chain forward {
		type filter hook forward priority filter; policy drop;
		ct state established,related accept
		ct state invalid drop
		iifname "eth2" oifname "eth1" accept
		iifname "eth1" ct status dnat accept
	}
}
```

Run **Tests** ▸ "ext1 fetches the office's public address" again, and the ping:

```bash on:ext1
for u in http://203.0.113.1/ http://203.0.113.1:8080/ http://192.168.10.10/; do printf "%s -> " $u; curl -s -m 3 $u || echo "(no answer)"; done
ping -c1 -W1 192.168.10.11 | grep received
```

The loop fetches three addresses in turn and prints `(no answer)` whenever `curl` fails.

```text
http://203.0.113.1/ -> (no answer)
http://203.0.113.1:8080/ -> srv1: you are 203.0.113.10, X-Forwarded-For: 
http://192.168.10.10/ -> (no answer)
1 packets transmitted, 0 received, 100% packet loss, time 0ms
```

```bash on:ws1
curl -sS -m3 http://203.0.113.10/
```

```text
ext1 (on the Internet): you are 203.0.113.1
```

### What happened

Before Task 4, `ext1` reached `srv1`'s web page, pinged `el1`, and even got a refusal from `ws1`'s port 22.
That refusal proves the packet arrived. NAT had changed nothing for traffic that didn't need translating.

You might object that no real provider would carry those private addresses. RFC 1918 does say that packets with private
addresses should not cross such links. But that is a promise other networks make, and you can't check whether they keep
it. A neighbor on the same provider segment, or someone inside the provider, needs nobody's route but their own. The
forward chain puts the decision back on a machine you control.

The forward chain judges every packet passing through `gw1`, and now names exactly three kinds: replies, the
LAN going out, and connections `gw1` itself translated with `dnat`. `ct status dnat` is the clean way to say
"what I published". The rule doesn't repeat srv1's address and port, so adding a second port forward needs
no second filter rule.

Of the four results, only the published port answered. Port 80 on `gw1` is refused, because nothing listens
there yet (the test prints any failure as no answer); that is the next lab. `ws1` still reaches `ext1`
through the LAN-out rule. `ws1` to `srv1` never crosses `gw1` at all: they share the LAN, and `sw1` delivers
it.

```quiz
question: "Someone removes `iifname \"eth1\" ct status dnat accept` from gw1's forward chain. What breaks?"
choices:
  - text: "Port 8080 from the Internet: the translated SYN arrives on eth1, is new, and only that rule accepted it"
    correct: true
    why: "Replies are established and LAN traffic matches eth2 → eth1, but a new connection from outside needs the dnat rule."
  - text: "Nothing: the dnat in prerouting already let it in"
    why: "dnat rewrites the destination; it is the forward chain that decides whether the packet may pass."
  - text: "The LAN's access to the Internet"
    why: "That is the eth2 → eth1 rule, which is still there."
```

## Summary

- A Linux host routes packets that are not for it only when IPv4 forwarding is switched on. The default is off, and a
  file under the sysctl directory makes the setting survive a reboot.
- A forwarded packet passes three hooks: prerouting, forward and postrouting. Destination translation happens in the
  first, before routing, and source translation in the last, once the way out is known.
- Masquerade is source translation that always uses the outgoing interface's address, so it suits a gateway whose public
  address can change.
- Only a connection's first packet meets the nat rules. The connection tracking entry it creates translates everything
  after it, in both directions, so replies need no rule of their own.
- A port forward names one inside server for each public port, because nothing in a call from outside says which machine
  should answer.
- Everything between the two ends, the filter included, sees the real addresses. A rule for a published server must
  match its private address and port, not the public ones.
- Address translation is not a firewall. Before Task 4, ext1 reached the LAN's private addresses straight through gw1.
- You turned gw1 into the office router, hid the LAN behind its public address, published srv1 on port 8080, and closed
  the rest with a forward chain that drops by default.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| IP forwarding | Routing on packets that only pass through the host; off by default on Linux | A host that forwards |
| Hook | A point on a packet's way through the host where nftables chains can be attached | Where the translations happen |
| Source NAT | Rewriting the source address, in postrouting | Where the translations happen |
| Destination NAT | Rewriting the destination address and port, in prerouting | Where the translations happen |
| Masquerade | Source NAT that always uses the outgoing interface's address | Where the translations happen |
| Connection tracking entry | The gateway's record of one connection, from which later packets are translated | Connection tracking does the rest |
| Private addresses | Ranges any organization may use, so they mean nothing outside it | Private addresses |
| Network Address Port Translation (NAPT) | Sharing one address among many hosts by telling them apart by port | Part 2 — Masquerade: one public address for the LAN |
| Port forwarding | Another name for publishing an inside server on a public port with destination NAT | Part 3 — Destination NAT: a public port for srv1 |
| Forward chain | The filter that decides which packets may pass through the host | Part 4 — NAT is not a firewall |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check hostnet-firewall-forwarding-nat
```

## Security lens

- A Linux host with `ip_forward = 1` and no forward filter is an open router: anyone on either side who
  routes the other side's addresses at it gets through, as `ext1` did. `sysctl net.ipv4.ip_forward` and
  `nft list chain inet filter forward` on every host are the audit.
- Every port forward publishes a LAN server to the whole Internet. `nft list table ip nat` lists them;
  keep the server behind it patched, and let its own firewall (`srv1`'s input chain) stay in place.
- `gw1` itself has no `input` chain yet, so every service it runs is open on `203.0.113.1`. `ss -ltn` on
  `gw1` shows what listens; an input chain like `srv1`'s closes the rest.
- A counter on the forward chain's drops (`counter` before the end, as on `srv1`) shows probes like
  `ext1`'s; adding `log prefix "gw1 fwd drop: "` to that rule puts each one in `journalctl -k`.

## Further consideration

1. A user on `ws1` types `http://203.0.113.1:8080/` and gets nothing, while `ext1` gets the page. Which rule
   doesn't match `ws1`'s packet, and what would it take to make it work from inside (look up "hairpin NAT")?
2. The office gets IPv6 with a public prefix. Is masquerade still needed, and what does the forward chain
   become then?

## Reference

- [Linux kernel, ip-sysctl](https://docs.kernel.org/networking/ip-sysctl.html): `net.ipv4.ip_forward`, its default 0, and the reset of other settings when it changes (Concepts, Part 1)
- [sysctl.d(5)](https://man7.org/linux/man-pages/man5/sysctl.d.5.html): the directories read at boot by `systemd-sysctl.service`, name order (Concepts, Part 1)
- [sysctl(8)](https://man7.org/linux/man-pages/man8/sysctl.8.html): `-w`, `-p`, `--system` (Part 1)
- [nft(8)](https://www.netfilter.org/projects/nftables/manpage.html): hooks, `type nat`, `srcnat` and `dstnat` priorities, `masquerade`, `dnat`, where each is valid, only the first packet in nat chains, `ct status dnat`, `oifname` vs `oif`, `-c` and `-f` (Concepts, Parts 2–4)
- [tcpdump(8)](https://www.tcpdump.org/manpages/tcpdump.1.html) and [pcap-filter(7)](https://www.tcpdump.org/manpages/pcap-filter.7.html): `-n`, `-i any`, `-c`, the `tcp[tcpflags]` filter (Parts 2–3)
- [curl(1)](https://curl.se/docs/manpage.html): `-s`, `-S`, `-m` (Parts 1, 4)
- [RFC 1918](https://www.rfc-editor.org/rfc/rfc1918.html): private address ranges, and providers filtering routes to them (Concepts, Part 4)
- [RFC 5737](https://www.rfc-editor.org/rfc/rfc5737.html): `203.0.113.0/24` for documentation (Scenario)
- `services-nat` and `services-reading-netfilter-conntrack`: NAT on routers, and connection tracking entries in depth (Concepts)
- [RFC 1122 §3.1](https://www.rfc-editor.org/rfc/rfc1122.html#section-3.1): hosts must not forward by default (Concepts)
- [RFC 1812 §2.2.8.1](https://www.rfc-editor.org/rfc/rfc1812.html#section-2.2.8.1): the pitfalls of a host that is also a router (Concepts)
- [RFC 9293 §3.5.2](https://www.rfc-editor.org/rfc/rfc9293.html#section-3.5.2): a reset answers a segment for a connection that doesn't exist (Part 3)
- [RFC 1631](https://www.rfc-editor.org/rfc/rfc1631.html#section-1): the first NAT memo, its authors and their affiliations, its reasons, its price and the identity it hides (§1 and §4; Introduction, Concepts)
- [RFC 3022](https://www.rfc-editor.org/rfc/rfc3022.html#section-2.2): §2.2 sharing one address by port, §6.1 privacy and the harder search for the source of trouble (Part 2)
- [RFC 4864 §4.2](https://www.rfc-editor.org/rfc/rfc4864.html#section-4.2) and [RFC 2993 §9](https://www.rfc-editor.org/rfc/rfc2993.html#section-9): NAT is not a security mechanism (Part 4)
- Rusty Russell, ["Linux 2.4 NAT HOWTO"](https://www.netfilter.org/documentation/HOWTO/NAT-HOWTO.txt), netfilter.org: masquerade for changing addresses, both directions through the same box (§8), as little change as possible, his view of NAT (Introduction, Concepts, Part 2)
- [netfilter.org, About the project](https://www.netfilter.org/about.html): who founded netfilter (Introduction)
- Rusty Russell, ["Linux 2.4 Packet Filtering HOWTO"](https://www.netfilter.org/documentation/HOWTO/packet-filtering-HOWTO.txt), netfilter.org: the filter sees the real addresses (Concepts)
