# firewalld: zones, services and --permanent

## Introduction

**What it is.** **firewalld** is a firewall manager: a daemon on top of nftables that writes the rules for you
from zones, named levels of trust, and services. It is Red Hat's and Fedora's way of doing what
`hostnet-firewall-nftables` did by hand. `hostnet-reading-netfilter` tells where netfilter and its front ends came
from; this Introduction tells firewalld's own part.

**The problem it solves.** Why keep a program running just to hold some rules? Picture an office firewall that has to be switched
off and on again for every change. That is close to what Fedora had before firewalld. Its old tools were static: any
change meant a complete firewall restart, which also unloaded the kernel's firewall modules, and unloading them broke
established connections.

A running program knows the current state, so it can change one piece and leave the rest alone. Fedora's proposal to
make firewalld its default gives this as the reason for a daemon
([Fedora feature page, "firewalld - default firewall solution"](https://fedoraproject.org/wiki/Features/firewalld-default)).

**Where it came from.** The proposal to make firewalld the default was written for Fedora
18. It was owned by Thomas Woerner of Red Hat and last updated in October 2012
([Fedora feature page](https://fedoraproject.org/wiki/Features/firewalld-default)).

**Where this lab fits.** This is the second lab of the series on host firewalls, Network Address Translation (NAT)
and proxies, after `hostnet-firewall-nftables`. You protect the AlmaLinux server `el1` with zones.
`hostnet-firewall-ufw` comes next, with Ubuntu's and Debian's front end.

## Before you start

- `hostnet-firewall-nftables`: base chains, policy, connection tracking, and how a dropped packet looks different
  from a refused one to the client.
- `security-firewalls-zones` (optional) builds zone-based firewalls between networks; this lab uses zones on one host.

## Scenario

`srv1` has its nftables firewall. The second web server, `el1`, runs AlmaLinux, a Red Hat Enterprise Linux
(RHEL) rebuild, and like every RHEL-family install it came with **firewalld** already running. Today it
answers Secure Shell (SSH) to anyone and refuses the web. You will do three things:

1. open the web to everyone;
2. give the administrator's workstation, `ws1`, a zone of its own for SSH;
3. open the developers' new application on port 8080 to `ws1` only.

You save every change so that it survives a reboot.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `el1` | Linux (AlmaLinux 10.3, firewalld 2.4.3) | the server you configure: nginx on 80, an app on 8080, sshd on 22 | `eth1` `192.168.10.11/24` |
| `ws1` | Linux (Debian 13) | the administrator's workstation | `eth1` `192.168.10.20/24` |
| `gw1` | Linux (Debian 13) | the office gateway; here, just another address on the local area network (LAN) | `eth2` `192.168.10.1/24`; `eth1` `203.0.113.1/24` |
| `srv1` | Linux (Debian 13) | the web server from `hostnet-firewall-nftables`, its firewall in place | `eth1` `192.168.10.10/24` |
| `ext1` | Linux (Debian 13) | a web server on the Internet, used in later labs | `eth1` `203.0.113.10/24` |
| `sw1` | Linux bridge | the LAN switch | — |

> **What's real here.** `el1` is a Linux container on the lab's virtual machine, not a separate computer. It
> has its own files, processes and network, but it shares the virtual machine's kernel, so it can't really
> reboot.

> **How the lab stands in for a reboot.** It proves "survives a reboot" with `firewall-cmd --reload` instead: a reload builds the
> running firewall from the same saved files that firewalld reads when it starts.

> **Everything else is real:** firewalld is the AlmaLinux package, the zone files are real files, the rules it writes are real nftables
> rules, and every `nc` and `curl` sends real packets. The animated cards are simulations that replay what
> the commands do, step by step.

## Concepts for this lab

### firewalld: a manager on top of nftables

In `hostnet-firewall-nftables` you wrote the rules yourself. **firewalld** writes them for you, from a
higher-level description. You tell it which **zone** each network belongs to, and which **services** and
**ports** each zone allows. It runs as a daemon, a program that stays running in the background, and
`firewall-cmd` is its command line.

Other software gains from a daemon too (the Introduction tells why firewalld is one). libvirtd, the virtual machine service, adds firewall rules of its own, and under the static model
those were lost if the firewall was modified or restarted. With a daemon, programs can ask for what they need.
The same page is open about the price: every change has to go through the daemon, because it can't read rules
that other tools put into the kernel behind its back.

On AlmaLinux 10, firewalld writes its rules into one nftables table of its own, `table inet firewalld`.
You'll read part of it in Part 2. Don't edit that table by hand: firewalld rewrites it whenever it reloads.

**Why a table of its own?** Because nftables supports multiple tables, firewalld can scope all of its rules to its
own, and it no longer does a full flush. The project's blog post on the move says this avoids custom user rules, or
rules installed by other tools, being wiped out when firewalld restarts or reloads
([firewalld blog, July 2018](https://firewalld.org/2018/07/nftables-backend)).

<details class="deeper"><summary>Going deeper: when firewalld moved to nftables</summary>

Eric Garver explained the move in 2018, when version 0.6.0 made nftables the default
([firewalld blog, July 2018](https://firewalld.org/2018/07/nftables-backend)).

</details>

Separate tables don't mean separate decisions, though. A packet that another table accepts is still judged by
firewalld's rules, and a drop anywhere is final.

### Zones

A **zone** is a named level of trust with its own list of what may come in. Think of a building with several
doors, each with its own guest list. firewalld ships several zones (firewalld.zones(5)):

| Zone | Trust |
|---|---|
| `drop` | everything dropped, no reply |
| `public` | "you do not trust the other computers" |
| `internal` | "you mostly trust the other computers" |
| `trusted` | everything accepted |

Each network connection belongs to exactly one zone, while a zone can hold many (firewalld.zones(5)). Two
things can be bound to a zone:

| Binding | Example | Meaning |
|---|---|---|
| an interface | `eth1` | packets arriving on `eth1` are judged by this zone |
| a source | `192.168.10.20/32` | packets from this address are judged by this zone, whatever interface they use |

An interface bound to no zone falls into the **default zone**, `public` on a fresh install
(firewalld.zones(5): "the default zone set in firewalld is used").

**What do zones buy you over a plain list of rules?** Think of a laptop that is at home in the morning and on
café Wi-Fi at noon. The question "may someone reach my file share?" has two right answers, and what
changes between them is the network, not the file share. The manual uses much the same example: public Wi-Fi should be
mainly untrusted, a wired home network fairly trusted (firewalld.zones(5)). So you describe each level of trust
once, then only say which level a network gets. A server doesn't move around, but it has the same
need: one neighbor deserves more trust than the others.

The project holds to a few strict principles. Traffic enters through one zone and only one, a zone defines a
level of trust, traffic inside a zone is allowed by default, and traffic between zones is denied by default. The
last two, it says, follow from the idea of trust
([firewalld documentation, "Concepts"](https://firewalld.org/documentation/concepts.html)).

The gain is that
"what can this address reach?" always has one place to look. The cost is that zones never add up: moving an
address to a new zone also takes away everything the old zone gave it. Part 2 runs straight into that.

### Services and ports

A firewalld **service** is a named bundle of ports and protocols: `http` is `80/tcp`, `ssh` is `22/tcp`.
`firewall-cmd --info-service=http` prints one. A zone lists the services it allows. For anything without a
service definition, you add the port itself, such as `8080/tcp`.

Why bother with names, when a port number is shorter? A firewalld service bundles related settings, ports, modules
and destination addresses, into one named entry
([firewalld.service(5)](https://firewalld.org/documentation/man-pages/firewalld.service.html)). The manual doesn't say
why, so what follows is the lesson's own reasoning. Few people remember every port a file server needs, and opening
only some of them gives a service that half works. The trade-off is that a name can hide more than you expect: one
service can open several ports, so look inside before you allow one you don't know.

Internet Control Message Protocol (ICMP) messages are the network's error and test messages, such as ping. They
matter for what happens to a packet that matches nothing in the zone. Such a packet meets the zone's **target**: what
the zone does with everything it didn't allow. With no target set, "ICMP will be accepted and everything else will be
rejected" (firewalld.zone(5)).

Rejected means firewalld answers. It sends back an ICMP "administratively prohibited" error, and `nc`, the port tester
from the nftables lab, prints `No route to host`. That is a quick answer, not a timeout.

firewalld's manual doesn't say why it chose to answer by default. The effect on people is easy to see, though. A
colleague with a mistyped rule gets an error at once and starts looking at the firewall, where silence would
cost a long wait and leave them guessing between a firewall, a dead server and a broken cable. What you give up
is a little privacy: the answer confirms that a host is there. The drop zone makes the opposite trade.

<details class="deeper"><summary>Going deeper: where "administratively prohibited" comes from</summary>

The 1995 requirements for Internet routers, Request for Comments
(RFC) 1812, added an ICMP code for "Communication Administratively Prohibited": the network works, but somebody decided
this packet may not pass
([RFC 1812 §5.2.7.1](https://www.rfc-editor.org/rfc/rfc1812.html#section-5.2.7.1)). The same RFC let routers switch the
message off, so the choice between an honest "no" and silence is an old one.

</details>

The **Tests** panel's port tests ("gw1 tries srv1's and el1's ports" and the `ws1` one) sort every answer
into four kinds, so you can tell who answered:

| Test prints | What came back | Who answered |
|---|---|---|
| open | a connection | the service on that port |
| refused | a Transmission Control Protocol (TCP) reset | the host: nothing listens on that port |
| rejected | an ICMP error (`nc` says `No route to host`) | the firewall |
| no answer | nothing | a firewall that drops silently |

### Runtime and permanent

firewalld keeps two configurations (firewalld documentation, "Runtime versus permanent"):

- the **runtime** one, which is what the kernel enforces now;
- the **permanent** one, saved in Extensible Markup Language (XML) files under `/etc/firewalld/zones/`, which
  is loaded at start and on reload.

It is like a document open in an editor and the copy saved on disk: you can change either one, and a reload
replaces the open copy with the saved one. Runtime-only changes are lost, with one exception: changed zone bindings
are restored.

**Why two copies, when one would be simpler?** Because a firewall change can go wrong in a way few other changes
can: it can cut off the person making it. With two copies, you try something in the running firewall while the
saved one stays known to be good. If the experiment fails, a reload or restart "will reapply the working permanent
configuration" ([firewalld documentation, "Runtime versus Permanent"](https://firewalld.org/documentation/configuration/runtime-versus-permanent.html)).

Some changes should never be saved at all. The Fedora proposal gives the example of a computer looking for a new
printer. It broadcasts a question, and the answer comes from an address nobody knew in advance, so no fixed rule
can be written for it. A rule that lasts only a short while can let the answer in
([Fedora feature page](https://fedoraproject.org/wiki/Features/firewalld-default)).

The price is a new kind of mistake: the two copies can disagree, and nothing warns you. A web server that worked
all month and vanishes after a reboot is the classic sign of a change made in the running copy only.

| Command | Changes |
|---|---|
| `firewall-cmd --add-service=http` | runtime only: works now, gone at the next reload or reboot |
| `firewall-cmd --permanent --add-service=http` | permanent only: saved, not in effect until a reload |
| `firewall-cmd --reload` | makes the permanent configuration the new runtime one, losing runtime-only changes, but zone bindings changed at runtime are restored (firewall-cmd(1); firewalld documentation, "Runtime versus Permanent") |
| `firewall-cmd --runtime-to-permanent` | saves the whole runtime configuration as the permanent one |

The same split applies to reading: `--list-services` shows runtime, `--permanent --list-services` shows
what is saved.

A reload replaces rules, not conversations. firewalld keeps existing connections during a reload, without
interrupting their traffic
([firewalld documentation, "Concepts"](https://firewalld.org/documentation/concepts.html)). That is the old
Fedora complaint answered: you can reload a busy server in the middle of the day.

It also has a side you should
remember when testing. A session that is already open tells you nothing about the new rules, so always
test with a new connection.

## Part 1 — Opening the web, for now and for later

### The idea

Two questions decide whether a packet gets in: which zone judges it, and does that zone allow its port?
Ask firewalld both before changing anything. Then make the change the careful way: write it to the permanent
configuration, and reload so the running firewall is built from what is saved. A change made that way can't
vanish at the next reboot, because the reboot loads exactly what you just tested.

### See it

Ask firewalld which zone is the default, which zones are in use, and what `public` allows:

```bash on:el1
firewall-cmd --get-default-zone
firewall-cmd --get-active-zones
firewall-cmd --zone=public --list-all
```

- `--get-default-zone` prints the zone for connections and interfaces bound to no other zone.
- `--get-active-zones` prints the zones that have an interface or a source bound to them, with those
  bindings (firewall-cmd(1)).
- `--zone=public` picks the zone the next option works on. Leave it out and the option works on the default
  zone.
- `--list-all` lists everything added or enabled in that zone.

```text
public
public (default)
public (default, active)
  target: default
  ingress-priority: 0
  egress-priority: 0
  icmp-block-inversion: no
  interfaces: 
  sources: 
  services: cockpit dhcpv6-client ssh
  ports: 
  protocols: 
  forward: yes
  masquerade: no
  forward-ports: 
  source-ports: 
  icmp-blocks: 
  rich rules: 
```

The first line answers `--get-default-zone`: `public`. The second answers `--get-active-zones`. The rest is
`public`'s list. The lines that matter in this lab:

| Line | Value | Meaning |
|---|---|---|
| `target` | `default` | no target set: ICMP is accepted, everything else not allowed is rejected |
| `interfaces` | empty | no interface is bound to `public` by name |
| `sources` | empty | no address is bound to `public` |
| `services` | `cockpit dhcpv6-client ssh` | the services `public` lets in |
| `ports` | empty | no single ports opened |

`eth1` is bound to no zone, so it falls into the default zone, `public`. Its services are `ssh`, `cockpit` (a
web console on 9090) and `dhcpv6-client`; no `http`.

<details class="deeper"><summary>Going deeper: the other lines of --list-all</summary>

All of these are zone settings described in firewalld.zone(5). This lab leaves them at their defaults.

| Line | What it controls |
|---|---|
| `ingress-priority`, `egress-priority` | the order in which zones are considered when sorting traffic into a zone; a lower value is considered first |
| `icmp-block-inversion` | when on, only the ICMP types listed are accepted and all others rejected |
| `protocols` | whole Internet Protocol (IP) protocols allowed in, by name |
| `forward` | forwarding between interfaces or sources inside the same zone |
| `masquerade` | source address translation for traffic leaving through this zone |
| `forward-ports` | port forwards (a port to another port or address) |
| `source-ports` | ports allowed by their source port rather than their destination |
| `icmp-blocks` | ICMP types to block |
| `rich rules` | rules in firewalld's longer "rich language", for cases services and ports can't express |

</details>

Now test from another LAN host. `nc` (netcat) opens a TCP connection and reports what happened. The first packet of
every TCP connection is a synchronize (SYN) segment, and an open port answers it with a SYN-ACK. The cards in this lab
draw both:

```bash on:gw1
nc -zv -w2 192.168.10.11 80
nc -zv -w2 192.168.10.11 22
```

- `-z` only checks whether the port accepts a connection, without sending data.
- `-v` prints the result.
- `-w2` gives up after 2 seconds.
- `192.168.10.11 80` is `el1`'s address and the port.

```text
nc: connect to 192.168.10.11 port 80 (tcp) failed: No route to host
Connection to 192.168.10.11 22 port [tcp/ssh] succeeded!
```

Port 80 failed with `No route to host`: that is `public`'s target rejecting it with an ICMP error. There is a
route; the wording is just how `nc` reports that error. Port 22 succeeded, because `public` has `ssh`.

**Predict.** Right after `--permanent --add-service=http`, before the reload, will `gw1` get the page?

```show
title: "public's answer to gw1, before and after Task 1"
text: "Step through gw1's SYN to port 80, a permanent change, and a reload."
simplifies: "Only the first packet of each connection attempt and its answer are drawn; the rest of the TCP handshake and the web page itself are left out."
tables:
  "el1: zone public, http":
    columns: [configuration, http]
    rows:
      - [runtime, "no"]
      - [permanent, "no"]
start:
  ports: {el1:eth1: {text: "zone public", tone: info}}
simulate:
  - caption: "gw1 sends a SYN to port 80. public has no http, so its target rejects it with an ICMP admin-prohibited error."
    send: [{path: [gw1, sw1, el1], label: "SYN :80", color: "#e8590c"}, {path: [el1, sw1, gw1], label: "ICMP admin-prohibited", color: "#c92a2a", at: 1.4}]
  - caption: "firewall-cmd --permanent --add-service=http writes public.xml. The running firewall is unchanged."
    tables: {"el1: zone public, http": {set: [[permanent, "yes"]]}}
  - caption: "gw1 tries again and is rejected again: the runtime configuration still has no http."
    send: [{path: [gw1, sw1, el1], label: "SYN :80", color: "#e8590c"}, {path: [el1, sw1, gw1], label: "ICMP admin-prohibited", color: "#c92a2a", at: 1.4}]
  - caption: "firewall-cmd --reload builds the runtime from the permanent configuration. Now el1 accepts port 80 and nginx answers. Both rows say yes: the web works now and will after a reboot."
    tables: {"el1: zone public, http": {set: [[runtime, "yes"]]}}
    send: [{path: [gw1, sw1, el1], label: "SYN :80", color: "#e8590c"}, {path: [el1, sw1, gw1], label: "SYN-ACK", color: "#c2255c", at: 1.4}]
```

**Task 1.** Add the `http` service to the permanent `public` zone, compare the two configurations, and
reload. First the permanent change, then a look at both configurations:

```bash on:el1
firewall-cmd --permanent --zone=public --add-service=http
firewall-cmd --zone=public --list-services
firewall-cmd --permanent --zone=public --list-services
```

- `--permanent` makes the option work on the saved configuration instead of the running one.
- `--add-service=http` adds the `http` service (port 80/tcp) to the zone.
- `--list-services` prints the zone's services as one line; with `--permanent`, the saved list.

```text
success
cockpit dhcpv6-client ssh
cockpit dhcpv6-client http ssh
```

Line by line: `success` is the add; the runtime list still has no `http`; the permanent list has it.

Ask for the page from `gw1`:

```bash on:gw1
curl -sS -m3 http://192.168.10.11/
```

`-s` hides the progress bar, `-S` still shows an error if there is one, and `-m3` gives up after 3 seconds
(curl(1)).

```text
curl: (7) Failed to connect to 192.168.10.11 port 80 after 0 ms: Could not connect to server
```

`(7)` is curl's code for "failed to connect" (curl(1)). `after 0 ms` says the refusal came back at once: the
reject, not a timeout. Now reload, and check both the running list and the saved file:

```bash on:el1
firewall-cmd --reload
firewall-cmd --zone=public --list-services
grep service /etc/firewalld/zones/public.xml
```

`grep service` prints only the lines of the zone file that contain the word `service`.

```text
success
cockpit dhcpv6-client http ssh
  <service name="ssh"/>
  <service name="dhcpv6-client"/>
  <service name="cockpit"/>
  <service name="http"/>
```

```bash on:gw1
curl -sS -m3 http://192.168.10.11/
```

```text
el1: you are 192.168.10.1, X-Forwarded-For: 
```

`el1`'s test page says who asked: `192.168.10.1` is `gw1`. The empty `X-Forwarded-For` field matters only in
`hostnet-firewall-reverse-proxy`.

### What happened

`--permanent` wrote `/etc/firewalld/zones/public.xml`. It is a copy of the shipped zone from
`/usr/lib/firewalld/zones/` with your service added. `/usr/lib` holds the "default and fallback
configurations", `/etc` the "customized" ones (firewalld.zones(5)).

The manual doesn't spell out why there are two directories, but the arrangement has a clear use. The package owns
one and you own the other, so a software update can bring new defaults without overwriting your work, and the
shipped zone is always there to compare with. The other side of it: once your own copy exists, it is the one in
charge, and a later change to the shipped zone won't show up in it.

Nothing reached the kernel, so `gw1` was still rejected: "these changes are not effective immediately, only
after service restart/reload or system reboot" (firewall-cmd(1), `--permanent`). The reload rebuilt the
runtime from the files, and the next `curl` got the page. Had you instead run the command without
`--permanent`, `gw1` would have got the page at once, and lost it at the next reload or reboot.

```quiz
question: "A colleague opened http on el1 with `firewall-cmd --add-service=http` last week. Today someone runs `firewall-cmd --reload`. What happens to the web?"
choices:
  - text: "It is rejected again: the change was runtime only, and the reload loaded the permanent configuration"
    correct: true
    why: "A reload throws away runtime-only changes that are not also in the permanent configuration."
  - text: "Nothing: a reload keeps the running configuration"
    why: "A reload keeps connection state, but the rules come from the permanent configuration."
  - text: "It stays open until the next reboot"
    why: "The reload already replaced the runtime; the reboot isn't needed to lose it."
```

## Part 2 — A zone for the administrator

### The idea

SSH should answer `ws1` only. firewalld's way of saying "this address is trusted more" is to bind the
address to a different zone. So `ws1` goes into `internal`, which allows `ssh`, and `ssh` leaves `public`.

One rule decides what follows: a packet is judged by **one** zone, never by two. Keep that in mind when you
answer this Part's Predict.

### How firewalld picks the zone

firewalld turns the zone choice into an nftables chain, and you can read it. Call it the **dispatch chain**:
the chain that sends each packet to one zone's rules. After the source binding, `el1`'s dispatch chain looks
like this (measured on this lab):

```text
chain filter_INPUT_POLICIES {
	ip saddr 192.168.10.20 jump filter_IN_policy_allow-host-ipv6
	ip saddr 192.168.10.20 jump filter_IN_internal
	ip saddr 192.168.10.20 reject with icmpx admin-prohibited
	jump filter_IN_policy_allow-host-ipv6
	jump filter_IN_public
	reject with icmpx admin-prohibited
}
```

Read it top to bottom, as the kernel does:

| Lines | For | What they do |
|---|---|---|
| 1–3 | packets from `192.168.10.20` (`ip saddr` is the source address) | jump to a firewalld built-in policy, then to `internal`'s rules; anything still not accepted is rejected on line 3 |
| 4–6 | every other packet | the same, with `public`'s rules |

Source bindings come first. A packet from `192.168.10.20` jumps to `internal`'s rules and, if nothing
there accepts it, meets the reject on the third line. It never reaches the line that jumps to `public`.

That third line looks like a detail, but it is what keeps the promise of one zone per packet. Older versions of
firewalld broke that promise by accident, as the fold below tells.

<details class="deeper"><summary>Going deeper: zone drifting, when a packet got two chances</summary>

Older firewalld versions used two dispatch chains, one for source bindings and one for interfaces. If a source
zone had no target set and none of its rules accepted a packet, the packet simply returned from the first chain
and carried on into the second. There the interface's zone, often the default one, judged it again. The behavior
was undocumented and came to be known as zone drifting.

The developers called this behavior buggy. Their blog post calls it a violation of the rule that a packet enters one
zone only, and says it can allow traffic unexpectedly. It sounds helpful, since in this lab the workstation would have
kept its web access. The lab's own illustration shows the danger: you place an address in a stricter zone, and it still
gets everything the looser one offers.

Eric Garver described the fix in January 2020. Versions 0.6.5, 0.7.0 and 0.8.0 stopped the drifting. A setting, off by default, can bring the old behavior back, and the developers
strongly discourage using it. Their advice is what you do in Task 2: add the services you need to the source's own zone
([firewalld blog, "Allowing Zone Drifting"](https://firewalld.org/2020/01/allowzonedrifting)).

</details>

**Predict.** After the first block below, `ws1` is in `internal` and `public` still has `http`. Will `ws1`
get el1's web page?

```show
title: "One packet, one zone"
text: "Step through ws1's and gw1's packets after the source binding, before http is added to internal."
simplifies: "Only the first packet of each connection and its answer are drawn. The table shows which zone's rules judged the packet, as the dispatch chain decides it."
tables:
  "el1: which zone judges":
    columns: [packet, zone, result]
    rows: []
start:
  ports: {el1:eth1: {text: "public · ws1→internal", tone: info}}
simulate:
  - caption: "ws1 sends a SYN to port 22. Its source address is bound to internal, which has ssh: accepted."
    send: [{path: [ws1, sw1, el1], label: "SYN :22", color: "#e8590c"}, {path: [el1, sw1, ws1], label: "SYN-ACK", color: "#c2255c", at: 1.4}]
    tables: {"el1: which zone judges": {set: [["ws1 → 22", internal, accept]]}}
  - caption: "ws1 sends a SYN to port 80. internal has no http, and the packet is rejected there; public's http is never consulted."
    send: [{path: [ws1, sw1, el1], label: "SYN :80", color: "#e8590c"}, {path: [el1, sw1, ws1], label: "ICMP admin-prohibited", color: "#c92a2a", at: 1.4}]
    tables: {"el1: which zone judges": {set: [["ws1 → 80", internal, reject]]}}
  - caption: "gw1 sends a SYN to port 22. Its address is bound to nothing, so eth1's zone, public, judges it, and public no longer has ssh."
    send: [{path: [gw1, sw1, el1], label: "SYN :22", color: "#e8590c"}, {path: [el1, sw1, gw1], label: "ICMP admin-prohibited", color: "#c92a2a", at: 1.4}]
    tables: {"el1: which zone judges": {set: [["gw1 → 22", public, reject]]}}
  - caption: "Adding http to internal fixes ws1's web: now its SYN to 80 is accepted in its own zone. The end state: SSH for ws1 only, the web for everyone."
    send: [{path: [ws1, sw1, el1], label: "SYN :80", color: "#e8590c"}, {path: [el1, sw1, ws1], label: "SYN-ACK", color: "#c2255c", at: 1.4}]
    tables: {"el1: which zone judges": {set: [["ws1 → 80", internal, accept]]}}
```

**Task 2.** Bind `ws1`'s address to `internal` and take `ssh` out of `public`, permanently, and reload:

```bash on:el1
firewall-cmd --permanent --zone=internal --add-source=192.168.10.20/32
firewall-cmd --permanent --zone=public --remove-service=ssh
firewall-cmd --reload
firewall-cmd --get-active-zones
```

- `--add-source=192.168.10.20/32` binds that one address (`/32` is a single host) to the zone named by
  `--zone`.
- `--remove-service=ssh` takes the service out of the zone.

```text
success
success
success
internal
  sources: 192.168.10.20/32
public (default)
```

Three `success` lines, one per change and one for the reload. `internal` is now active, because a source is
bound to it.

Run **Tests** ▸ "ws1 tries srv1's and el1's ports" and "gw1 tries srv1's and el1's ports", or by hand:

```bash on:ws1
nc -zv -w2 192.168.10.11 22
curl -sS -m3 http://192.168.10.11/
```

```text
Connection to 192.168.10.11 22 port [tcp/ssh] succeeded!
curl: (7) Failed to connect to 192.168.10.11 port 80 after 0 ms: Could not connect to server
```

`ws1` has SSH and has lost the web. Read the dispatch chain to see why, then give `internal` the web too:

```bash on:el1
nft list chain inet firewalld filter_INPUT_POLICIES
firewall-cmd --permanent --zone=internal --add-service=http
firewall-cmd --reload
firewall-cmd --zone=internal --list-services
```

`nft list chain inet firewalld filter_INPUT_POLICIES` prints one chain: family `inet`, table `firewalld`,
chain `filter_INPUT_POLICIES`. After the chain shown above, it prints:

```text
success
success
cockpit dhcpv6-client http mdns samba-client ssh
```

```bash on:ws1
curl -sS -m3 http://192.168.10.11/
```

```text
el1: you are 192.168.10.20, X-Forwarded-For: 
```

### What happened

The source binding moved every packet from `192.168.10.20` out of `public` and into `internal`, for every
port, not just SSH. `internal` arrived with `ssh` and a few other services (`mdns`, `samba-client`,
`cockpit`, `dhcpv6-client`), but not `http`. So the web broke for `ws1`, while `gw1`, still judged by
`public`, kept it.

This is the most common firewalld surprise: "I only wanted to add SSH for one address and the web stopped
working for them". `firewall-cmd --get-zone-of-source=192.168.10.20/32` answers "which zone judges this
address?" when you suspect it. The other services in `internal` are open to `ws1` too; on a real server you
would remove the ones it doesn't need.

```show
title: "el1's two zones, and the one that judged ws1"
text: "Step through Task 2 on el1 and ws1: which zone holds which addresses and services, and what ws1 got."
simplifies: "From this lab's run; only ws1's tests are shown, and internal's other services (mdns, samba-client, cockpit, dhcpv6-client) are shortened to …."
scene: {type: table, from: "hostnet-firewall-firewalld Task 2: firewall-cmd on el1, nc and curl on ws1 (this lab's run)"}
tables:
  "el1's zones":
    columns: [zone, judges packets from, services]
    rows:
      - ["public (default)", "every address", "cockpit dhcpv6-client http ssh"]
  "ws1's tests (192.168.10.20)":
    columns: [test, zone that judged it, result]
    rows: []
simulate:
  - caption: "After Task 1 there is one active zone, public, the default. It judges every packet, and it has http and ssh."
    mark: {"el1's zones": {"public (default)": info}}
  - caption: "Task 2 binds ws1's address to internal and takes ssh out of public. firewall-cmd --get-active-zones now lists internal with sources: 192.168.10.20/32. A source binding comes first in the dispatch chain, the chain that sends each packet to one zone."
    tables: {"el1's zones": {set: [["public (default)", "every other address", "cockpit dhcpv6-client http"], [internal, "192.168.10.20/32 (ws1)", "ssh … (no http)"]]}}
    mark: {"el1's zones": {internal: ok, "public (default)": null}}
  - caption: "ws1 tries SSH: internal judges it and has ssh, so nc connects. ws1 tries the web: internal judges that too and has no http, so it is rejected. public's http is never consulted for ws1: one packet, one zone."
    tables: {"ws1's tests (192.168.10.20)": {set: [["nc -zv … 22", internal, succeeded], ["curl http://192.168.10.11/", internal, "Failed to connect"]]}}
    mark: {"ws1's tests (192.168.10.20)": {"nc -zv … 22": ok, "curl http://192.168.10.11/": bad}}
  - caption: "Adding http to internal (and reloading) fixes it: internal's services now include http, and ws1's curl gets el1's page."
    tables:
      "el1's zones": {set: [[internal, "192.168.10.20/32 (ws1)", "http ssh …"]]}
      "ws1's tests (192.168.10.20)": {set: [["curl http://192.168.10.11/", internal, "el1: you are 192.168.10.20"]]}
    mark: {"ws1's tests (192.168.10.20)": {"curl http://192.168.10.11/": ok}}
```

```quiz
question: "After Task 2, someone adds `https` to el1's public zone (and reloads). Can ws1 reach el1 on port 443?"
choices:
  - text: "No: ws1's address is bound to internal, which is the only zone that judges its packets"
    correct: true
    why: "A source bound to a zone is judged by that zone alone; https must be added to internal for ws1."
  - text: "Yes: a packet is accepted if any zone allows it"
    why: "A packet goes to one zone only; the dispatch chain rejects it after internal's rules."
  - text: "Yes, because public is the default zone and is checked last"
    why: "The default zone catches packets nothing else claimed; ws1's packets were already claimed by internal."
```

## Part 3 — A port at runtime, then saved

### The idea

Part 1 changed the permanent configuration and reloaded. The other order is just as legitimate, and often
better on a remote server: change the runtime configuration, test it, and save it only once it works, with
`firewall-cmd --runtime-to-permanent`. firewall-cmd(1) describes it: "you do runtime changes only and once
you're happy with the configuration … you save the configuration to disk". If the change locks you out, a
reload or a reboot brings back the last saved state.

The developers' application on 8080 has no firewalld service, so you open the port itself. You open it only
in `internal`, so only `ws1` can try it.

**Predict.** After the runtime change, what will `firewall-cmd --permanent --zone=internal --list-ports`
print?

**Task 3.** Open `8080/tcp` in `internal` at runtime and test it from both sides:

```bash on:el1
firewall-cmd --zone=internal --add-port=8080/tcp
firewall-cmd --zone=internal --list-ports
firewall-cmd --permanent --zone=internal --list-ports
```

- `--add-port=8080/tcp` opens one port, written as port number and protocol. No `--permanent`, so this
  changes the runtime only.
- `--list-ports` prints the zone's open ports; with `--permanent`, the saved ones.

```text
success
8080/tcp

```

```bash on:ws1
curl -sS -m3 http://192.168.10.11:8080/
```

```text
el1 app on 8080: you are 192.168.10.20
```

```bash on:gw1
curl -sS -m3 http://192.168.10.11:8080/
```

```text
curl: (7) Failed to connect to 192.168.10.11 port 8080 after 0 ms: Could not connect to server
```

It works as intended, so save it, and prove the save with a reload:

```bash on:el1
firewall-cmd --runtime-to-permanent
firewall-cmd --reload
firewall-cmd --zone=internal --list-ports
grep -E 'port|source' /etc/firewalld/zones/internal.xml
```

`grep -E 'port|source'` prints the lines of the zone file that contain either word.

```text
success
success
8080/tcp
  <port port="8080" protocol="tcp"/>
  <source address="192.168.10.20/32"/>
```

### What happened

The permanent list was empty (the blank line) while the runtime one had the port: the two configurations
really are separate. `--runtime-to-permanent` copied the whole runtime state. That is why it is worth a look
at `firewall-cmd --list-all-zones` first: any runtime experiment you forgot about gets saved with it.

The reverse mistake is quieter. The option overwrites the permanent configuration with the running one
(firewall-cmd(1)), so a change that somebody saved but hadn't reloaded yet is not in the running copy, and is
lost. On a server with several administrators, pick one of the two orders, permanent first or runtime first, and
have everyone keep to it.

After the reload, which rebuilds the runtime from the files, the port is still there. The zone file shows
the source binding from Task 2 next to it. `el1` now has the web for everyone, SSH for `ws1`, and port 8080
for `ws1`, all saved.

```show
title: "Runtime first, then saved"
text: "Step through Task 3 on el1: port 8080/tcp in the running firewall and in the saved zone file."
simplifies: "From this lab's run; the reload and the full contents of internal.xml are left out."
scene: {type: table, from: "hostnet-firewall-firewalld Task 3: firewall-cmd on el1, curl on ws1 and gw1 (this lab's run)"}
tables:
  "8080/tcp in zone internal":
    columns: [configuration, "8080/tcp", lasts]
    rows:
      - ["runtime (running firewall)", "no", "until reload or reboot"]
      - ["permanent (internal.xml)", "no", "across reloads and reboots"]
  "who reaches el1:8080":
    columns: [client, zone, result]
    rows: []
simulate:
  - caption: "firewall-cmd --zone=internal --add-port=8080/tcp, without --permanent, changes the running firewall only. --list-ports prints 8080/tcp."
    tables: {"8080/tcp in zone internal": {set: [["runtime (running firewall)", "yes", "until reload or reboot"]]}}
    mark: {"8080/tcp in zone internal": {"runtime (running firewall)": ok, "permanent (internal.xml)": warn}}
  - caption: "ws1 is judged by internal, so it reaches the app at once. gw1 is judged by public, where 8080 is not open, and its curl fails."
    tables: {"who reaches el1:8080": {set: [[ws1, internal, "el1 app on 8080"], [gw1, public, "Failed to connect"]]}}
    mark: {"who reaches el1:8080": {ws1: ok, gw1: bad}}
  - caption: "firewall-cmd --runtime-to-permanent writes the running configuration into the saved one. internal.xml now holds <port port=\"8080\" protocol=\"tcp\"/> beside ws1's source. A reload or a reboot keeps the port, open to ws1 only."
    tables: {"8080/tcp in zone internal": {set: [["permanent (internal.xml)", "yes", "across reloads and reboots"]]}}
    mark: {"8080/tcp in zone internal": {"permanent (internal.xml)": ok}}
```

```quiz
question: "You open a port on a remote server with a runtime-only change, and it cuts off your own SSH session's new logins. What is the quickest safe way back?"
choices:
  - text: "From a console, run firewall-cmd --reload: it restores the last saved configuration"
    correct: true
    why: "Runtime changes that were never saved are thrown away by a reload; the permanent configuration is untouched."
  - text: "Run firewall-cmd --runtime-to-permanent, then reload"
    why: "That would save the broken runtime state, so the reload would bring the problem back."
  - text: "Nothing can undo it until the server is reinstalled"
    why: "A reload, or a reboot, loads the permanent configuration, which never had the change."
```

## Summary

- firewalld is a daemon that writes nftables rules for you, from zones, services and ports, into one table of its own.
  Don't edit that table by hand: a reload rewrites it.
- A zone is a level of trust with its own list of what may come in. An address or an interface is bound to a zone, and
  an interface bound to none falls into the default zone, public on a fresh install.
- One zone judges each packet, never two. A source binding is checked before the interface's zone, so moving an address
  to a new zone also takes away everything the old zone gave it.
- A packet the zone doesn't allow meets the zone's target. By default firewalld rejects it with an ICMP error, which the
  client sees at once as "No route to host". The drop zone stays silent instead.
- The runtime configuration is what the kernel enforces now, and the permanent one is what a reload or a reboot loads.
  A change made in only one of them is not in the other.
- There are two sound orders: change the permanent configuration and reload, or change the runtime one, test it, and
  save it. The second lets a reload undo a mistake.
- You opened the web on el1 to everyone, gave ws1 a zone of its own for SSH, and opened port 8080 to ws1 only. You proved
  each change with a reload and with tests from ws1 and gw1.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| firewalld | A daemon that writes nftables rules from zones, services and ports | firewalld: a manager on top of nftables |
| Daemon | A program that stays running in the background | firewalld: a manager on top of nftables |
| Zone | A named level of trust with its own list of what may come in | Zones |
| Default zone | The zone for an interface bound to no zone | Zones |
| Source binding | An address tied to a zone, whatever interface its packets use | Zones |
| Service | A named bundle of ports and protocols | Services and ports |
| Target | What a zone does with everything it didn't allow | Services and ports |
| Runtime configuration | What the kernel enforces now | Runtime and permanent |
| Permanent configuration | The saved files, loaded at start and on reload | Runtime and permanent |
| Dispatch chain | The nftables chain that sends each packet to one zone's rules | How firewalld picks the zone |
| Zone drifting | The old behavior in which a second zone could judge a packet again | How firewalld picks the zone |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check hostnet-firewall-firewalld
```

## Security lens

- Binding a source to a zone trusts an address, and addresses on a LAN can be claimed by anyone plugged into
  it. Someone who takes `192.168.10.20` gets `internal`'s whole service list, `samba-client` and `mdns`
  included. `firewall-cmd --zone=internal --list-all` shows what that address really gets; remove what it
  doesn't need.
- A forgotten runtime change is a hole that closes at the next reload, or one that `--runtime-to-permanent`
  makes permanent by accident. Compare `firewall-cmd --list-all-zones` with `firewall-cmd --permanent
  --list-all-zones` before saving.
- Rules written straight into `table inet firewalld` with `nft` vanish at the next reload. Rules in a table
  of your own run alongside firewalld's, where a later `drop` in either one still drops the packet.
  `nft list tables` shows every table on the host.
- The reject answer tells a scanner the host exists. A zone set with `firewall-cmd --permanent --zone=public --set-target=DROP` stays silent instead.
  `firewall-cmd --get-log-denied` and `--set-log-denied=all` make firewalld log what it turns away, in
  `journalctl -k`.

## Further consideration

1. `el1`'s `eth1` is in `public` only because it is bound to no zone. What changes if someone runs
   `firewall-cmd --set-default-zone=trusted`, and how would you protect against it?
2. `cockpit` is open in `public` and `internal`. What would you want to know before you remove it, and from
   which zone first?

## Reference

- [firewalld.zones(5)](https://firewalld.org/documentation/man-pages/firewalld.zones.html): the shipped zones and their trust levels, one zone per connection, the default zone for unbound connections, `/usr/lib/firewalld/zones` and `/etc/firewalld/zones` (Concepts, Parts 1–2)
- [firewalld.zone(5)](https://firewalld.org/documentation/man-pages/firewalld.zone.html): zone files, `target`, what happens when no target is set, the other zone settings `--list-all` prints (Concepts, Part 1)
- [firewall-cmd(1)](https://firewalld.org/documentation/man-pages/firewall-cmd.html): `--zone` and the default zone when it is left out, `--list-all`, `--list-services`, `--list-ports`, `--permanent`, `--reload`, `--runtime-to-permanent`, `--get-default-zone`, `--get-active-zones`, `--add-source`, `--remove-service`, `--get-zone-of-source`, `--info-service`, `--add-port` (Parts 1–3)
- [firewalld documentation, runtime versus permanent](https://firewalld.org/documentation/configuration/runtime-versus-permanent.html): the two configurations and saving with `--runtime-to-permanent` (Concepts, Part 3)
- [firewalld documentation, "Concepts"](https://firewalld.org/documentation/concepts.html): the zone principles, connections kept during a reload (Concepts)
- Fedora Project Wiki, ["firewalld - default firewall solution"](https://fedoraproject.org/wiki/Features/firewalld-default), Fedora 18 feature page, 2012: why a daemon, what the static model broke, the printer example (Introduction, Concepts)
- Eric Garver, [post on the nftables backend](https://firewalld.org/2018/07/nftables-backend), firewalld blog, July 24, 2018: firewalld's own table, flushing only its own rules, accept and drop across tables, version 0.6.0 (Concepts and its Going deeper)
- Eric Garver, ["Allowing Zone Drifting"](https://firewalld.org/2020/01/allowzonedrifting), firewalld blog, January 31, 2020: the old two-chain dispatch, why it was a bug, the versions that fixed it (Part 2)
- [firewalld.service(5)](https://firewalld.org/documentation/man-pages/firewalld.service.html): a service bundles ports, modules and destination addresses (Concepts)
- [RFC 1812 §5.2.7.1](https://www.rfc-editor.org/rfc/rfc1812.html#section-5.2.7.1), "Requirements for IP Version 4 Routers", 1995: the ICMP code for administratively prohibited, and the option not to send it (Concepts, Going deeper)
- [nc(1), OpenBSD netcat](https://man.openbsd.org/nc.1): `-z`, `-v`, `-w` (Part 1)
- [curl(1)](https://curl.se/docs/manpage.html): `-s`, `-S`, `-m`, exit code 7 (Parts 1–3)
- The dispatch chain `filter_INPUT_POLICIES`, read on the lab with `nft list chain inet firewalld filter_INPUT_POLICIES`: source bindings before the interface zone (Part 2)
