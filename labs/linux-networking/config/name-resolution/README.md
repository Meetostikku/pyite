# Host names and name resolution

## Introduction

**What it is.** Programs ask for hosts by name, and something on the host has to turn each name into an
address: the name-resolution path, from the C library through the Name Service Switch (NSS) to local files and
Domain Name System (DNS) servers. `hostnet-primer` draws that path in one picture. This lab follows it on a real
server, and also gives the server a name of its own, which is a different thing from any DNS record.

**Where it came from.** On the Advanced Research Projects Agency Network (ARPANET), the Internet's predecessor,
one text file named every host. It was kept at the Stanford Research Institute (SRI)
([Wikipedia, "Domain Name System"](https://en.wikipedia.org/wiki/Domain_Name_System#History)). Elizabeth Feinler's
team there ran the registry of host names from 1972 to 1989
([Internet Hall of Fame, Elizabeth Feinler](https://www.internethalloffame.org/official-biography-elizabeth-feinler/)).

Every host copied the file. Two things made that impossible to keep up. The traffic for handing out a new version
grew with the *square* of the number of hosts. And an organization that ran its own machines still had to wait for
the central office before the world could see a new name
([Request for Comments (RFC) 1034 §2.1](https://www.rfc-editor.org/rfc/rfc1034.html#section-2.1)).

Paul Mockapetris proposed DNS in November 1983 as a distributed database to do the same job, so there would be no
central copy ([RFC 882](https://www.rfc-editor.org/rfc/rfc882.html)). In the design that followed, each organization
answers for its own names.

**Where this lab fits.** This is the third lab of the series on persistent network configuration. After
`hostnet-config-netplan-networkd`, `srv1` runs systemd-networkd; here you extend its netplan file with a name
server and a search domain, and add one name to `/etc/hosts`. `hostnet-config-bonds-bridges` comes next, and
`hostnet-config-time` uses the name `ns1` that this lab makes resolvable.

## Before you start

- `hostnet-config-netplan-networkd`: how `srv1`'s netplan file becomes systemd-networkd's configuration; this lab
  extends the file.
- `basics-dns`: how a Domain Name System (DNS) server answers; this lab is about the client side.
- `hostnet-primer`: the name-lookup path in one picture.

## Scenario

`srv1` was cloned from a template and still calls itself `debian-template`. It runs systemd-networkd now, but
nobody has told it where the company's name server is. So `dig` against `ns1` answers, yet `ping ns1` says the
name is unknown. In this lab you:

1. give `srv1` its own name;
2. give its network a name server and a search domain, in netplan;
3. add a name the name server doesn't know to `/etc/hosts`;

and follow each lookup on the way.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (Debian 13, systemd) | the server you configure | `eth1` `192.168.1.10/24`, `2001:db8:1::10/64`; `eth2` `192.168.3.10/24` |
| `r1` | FRRouting (FRR) | the site router | `eth1` `192.168.1.1/24`, `eth2` `192.168.2.1/24` |
| `ns1` | Linux (Debian 13, dnsmasq) | the site's Domain Name System (DNS) server for `lab.example` | `eth1` `192.168.2.10/24`, `2001:db8:2::10/64` |
| `r2` | FRR | the backup site's router | `eth1` `192.168.3.1/24`; `10.30.0.1` |

> **What's real here.** `srv1` is a Linux container on the lab's virtual machine, not a separate computer;
> `hostnamectl` even says `Chassis: container`. It shares that machine's kernel and never reboots in this lab,
> so "at the next boot" describes a real server.
>
> A container runtime normally manages `/etc/hosts`, `/etc/hostname` and `/etc/resolv.conf` for its containers.
> This lab's setup takes them back, so on `srv1` they are ordinary files, owned by the server, as on real hardware.
>
> `ns1` is a small DNS server (dnsmasq) that answers for `lab.example` from a fixed list of records and asks no
> one else: the lab has no Internet. The lookups, the files and the DNS packets are all real. `r1` and `r2` are FRR
> routers playing the site's routers.

## Concepts for this lab

### Three names a Linux host has

systemd keeps three host names (hostnamectl(1)):

- The **static** name is the one in `/etc/hostname`. You set it, and it is read at boot.
- The **transient** name is the name the kernel holds right now, the one `hostname` prints. At boot it is set
  from the static name. Only when no valid static name is set does it fall back to a name from network
  configuration, for example from a Dynamic Host Configuration Protocol (DHCP) server.
- The **pretty** name is free text for people, such as "Accounts server, rack 4".

`hostnamectl set-hostname srv1` sets the static and the transient name together.

Why three, when a person gets by with one? The lesson's reading is that they answer to different people. The static
name is the administrator's decision. The transient one lets a machine that nobody has named still be called
something, using what the network offers. The pretty one is for people, so it may hold spaces and apostrophes that
would break a name used by programs; the manual's example is "Lennart's Laptop"
([hostnamectl(1)](https://www.freedesktop.org/software/systemd/man/latest/hostnamectl.html)).

The manual's order matters too: if a static name is set, the transient one is not used, so a stray DHCP server
can't rename a server you named.

None of these is a DNS record. A host's name is like the name on your own front door: you chose it, but
nobody else can find the house by it until it is in a directory. Other hosts learn `srv1`'s name only from a
name server or from their own `/etc/hosts`.

Debian also writes the host's own name into `/etc/hosts`, on a line for `127.0.1.1`. Programs that ask "what is
my own name's address?" then get an answer even with no network (Debian Reference, "The hostname resolution").
A cloned host keeps the template's name on that line until someone changes it.

The line is a workaround, and Debian says so. Its installer adds it for a machine without a permanent address,
as a workaround for some software (the page's example is GNOME). For a machine that does have a
permanent address, the same page advises using that address instead
([Debian Reference, §5.1.1](https://www.debian.org/doc/manuals/debian-reference/ch05.en.html#_the_hostname_resolution)).
This lab keeps the installer's line, since that is what you will find on most Debian hosts. The catch to
remember is that a loopback address is true only on the host itself. Give it to anyone else, and they end up
talking to their own machine.

### The path of one lookup

A program that wants an address doesn't talk to DNS itself. It calls the C library (`getaddrinfo()`). The
library reads the `hosts:` line of `/etc/nsswitch.conf`, the Name Service Switch (NSS) configuration, and asks
each source on it in turn (nsswitch.conf(5)).

**Why a switch?** Once, names came from local files and nothing else. Then network services such as DNS arrived,
and support for them was, in the words of the GNU C Library manual, "hacked into the C library, usually with a
fixed search order". A site that wanted another order was out of luck. The switch moves the order into a
configuration file and each source into a module of its own
([GNU C Library manual, "Name Service Switch"](https://sourceware.org/glibc/manual/latest/html_node/Name-Service-Switch.html)).

<details class="deeper"><summary>Going deeper: where the switch came from</summary>

Sun Microsystems solved the fixed search order in Solaris 2 by moving the order into a
configuration file and each source into a module of its own. The GNU library took over the idea and the name, though
not the code
([GNU C Library manual, "Name Service Switch"](https://sourceware.org/glibc/manual/latest/html_node/Name-Service-Switch.html)).

</details>

The gain is that a new source, such as systemd-resolved, can be added without changing a single program. The cost
is that "how does this host look up names?" no longer has one answer. You have to read the line. Debian 13 with
systemd-resolved installed has:

```text
hosts:          files resolve [!UNAVAIL=return] dns
```

Read it left to right, as the library does:

| Source | Asks | Answers from |
|---|---|---|
| `files` | `/etc/hosts` | the file, line by line |
| `resolve` | systemd-resolved, over a local socket (nss-resolve(8)) | `/etc/hosts` again, its cache, then the DNS servers of each link |
| `dns` | the servers in `/etc/resolv.conf` (the classic resolver) | here `127.0.0.53`, systemd-resolved's own stub |

`[!UNAVAIL=return]` is an action. It means: after `resolve`, stop and return whatever it said, unless it was
*unavailable* (systemd-resolved not running). Even "no such name" ends the search there. So `dns` is only a
fallback for a host where systemd-resolved is down (nsswitch.conf(5), nss-resolve(8)).

The lesson's own way to see the distinction is between "I asked, and there is no such name" and "I couldn't ask".
The first is an answer, and asking the same servers again by another road would only cost time. The second is a
failure, and there a second road is worth trying. It is the difference between a shop telling you it doesn't sell
umbrellas and a shop that is closed.

`getent hosts <name>` walks exactly this path. That makes it the honest test of "can programs on this host
resolve the name?".

### systemd-resolved, per link

systemd-resolved is a local resolver service. It keeps DNS servers and search domains *per link*: `eth1` can have
the company's server while a Virtual Private Network (VPN) link has another (systemd-resolved(8)). Where do
they come from here? netplan writes them from the `nameservers:` key of an interface into the `DNS=` and
`Domains=` lines of the `.network` file, and systemd-networkd hands them to systemd-resolved.

**Why per link?** The manual says the classic file format has no concept of per-interface servers
([systemd-resolved.service(8)](https://www.freedesktop.org/software/systemd/man/latest/systemd-resolved.service.html)).
The classic file holds one list of servers for the whole host, which suits a host with one network.

Here is the lesson's own example of why that hurts. Connect a laptop to a company VPN. The company's server knows
the internal names, and the home router's server doesn't. With a single list, one of the two gets every question,
including the ones it can't answer or shouldn't see. Keeping servers and domains with the link they came from lets
each question go to the network it belongs to, and when a link goes away, its servers go with it.

`/etc/resolv.conf` is a link to `/run/systemd/resolve/stub-resolv.conf`. That file names only `127.0.0.53`: the
**stub**, systemd-resolved's own listener on the loopback interface. So tools that read `resolv.conf`
themselves, like `dig`, end up at systemd-resolved too.

The stub is there for those older habits. The manual recommends that local programs use the C library or
systemd-resolved's own interface instead
([systemd-resolved.service(8)](https://www.freedesktop.org/software/systemd/man/latest/systemd-resolved.service.html)).
But plenty of tools only know how to read the file and send a DNS packet, and the stub gives them a server to
send it to. The idea is old: the DNS standard of 1987 already describes a "stub resolver", which leaves the real
work to a name server that does the searching for it
([RFC 1034 §5.3.1](https://www.rfc-editor.org/rfc/rfc1034.html#section-5.3.1)).

Two commands show what systemd-resolved knows:

- `resolvectl status` shows each link's servers and domains;
- `resolvectl query NAME` asks systemd-resolved directly (resolvectl(1)).

A **single-label** name is one with no dot, such as `ns1`. It gets special handling:

- systemd-resolved tries Link-Local Multicast Name Resolution (LLMNR) for it: a multicast question to every
  host on each local link.
- It sends the name to a DNS server only with a **search domain** appended, a domain that completes short names.
  The question then reads `ns1.lab.example` (systemd-resolved(8), "Protocols and routing").

**What LLMNR was meant for.** Imagine two laptops joined by a cable in a room with no server at all. They can
exchange packets, but neither can find the other by name, because there is nobody to ask. LLMNR lets a host ask
the room: "who here is called this?" It is meant for situations where ordinary DNS lookup isn't possible. Its
specification says that because LLMNR only operates on the local link, it cannot be considered a substitute for DNS
([RFC 4795](https://www.rfc-editor.org/rfc/rfc4795.html)).

<details class="deeper"><summary>Going deeper: who wrote LLMNR, and its status</summary>

Bernard Aboba, Dave Thaler and Levon Esibov of Microsoft described it in 2007. Their text is an
Informational document that, in its own words, "does not specify an Internet standard of any kind"
([RFC 4795](https://www.rfc-editor.org/rfc/rfc4795.html)).

</details>

So the two rules divide the work. A bare name might belong to a neighbor, and a name with dots belongs to DNS.

## Part 1 — A host's own name

### The idea

The template's name is in three places: `/etc/hostname`, the `127.0.1.1` line of `/etc/hosts`, and the kernel.
`hostnamectl` changes the first and the kernel at once. The `/etc/hosts` line is yours to edit. Leave it, and
the file keeps handing the template's name to `127.0.1.1`.

**Predict.** `hostnamectl set-hostname srv1` changes some of those three places but not all. Which ones? Why does
the task need a separate line to edit `/etc/hosts`?

**Task 1.** Name `srv1` `srv1`, and put the new name on the `127.0.1.1` line with its full name first:

```bash on:srv1
hostnamectl
hostnamectl set-hostname srv1
cat /etc/hostname
sed -i 's/^127\.0\.1\.1\t.*/127.0.1.1\tsrv1.lab.example srv1/' /etc/hosts
cat /etc/hosts
getent hosts srv1
hostname -f
```

Line by line:

1. `hostnamectl` with no arguments prints the host's names and a few facts about it (hostnamectl(1)).
2. `hostnamectl set-hostname srv1` sets the static and transient names.
3. `cat /etc/hostname` shows the static name on disk.
4. `sed -i 's/OLD/NEW/' /etc/hosts` edits the file in place (`-i`), replacing text that matches `OLD`:
   - `^127\.0\.1\.1` matches a line that starts (`^`) with `127.0.1.1`; `\.` means a literal dot, since a bare
     `.` matches any character;
   - `\t.*` matches the tab after the address and the rest of the line;
   - the new text is `127.0.1.1`, a tab, `srv1.lab.example`, a space, `srv1`.
5. `cat /etc/hosts` shows the result.
6. `getent hosts srv1` looks the name up the way every program does.
7. `hostname -f` prints the host's full name, its fully qualified domain name (FQDN) (hostname(1)).

```text
 Static hostname: debian-template
       Icon name: computer-container
         Chassis: container ☐
...
Operating System: Debian GNU/Linux 13 (trixie)
srv1
127.0.0.1	localhost
127.0.1.1	srv1.lab.example srv1

::1	localhost ip6-localhost ip6-loopback
ff02::1	ip6-allnodes
ff02::2	ip6-allrouters
127.0.1.1       srv1.lab.example srv1
srv1.lab.example
```

Read it in order:

- **`hostnamectl`** (shortened at `...`): the static name is still the template's. `Icon name` and `Chassis`
  say what kind of machine systemd detected: a container, as the "What's real here" note said.
- **`srv1`**: `/etc/hostname` now holds the new name.
- **`/etc/hosts`**: the `127.0.1.1` line now names `srv1`. The other lines are untouched: `localhost` for
  `127.0.0.1`, and the IPv6 loopback and multicast names.
- **`127.0.1.1       srv1.lab.example srv1`**: `getent` found `srv1` in `/etc/hosts` and printed the whole
  line: the address, then the names on it.
- **`srv1.lab.example`**: the full name.

### What happened

`hostnamectl` wrote `/etc/hostname` and set the kernel's name in one step. It did not touch `/etc/hosts`; the
`sed` line did that.

The `/etc/hosts` line follows the format of hosts(5): an address, the **canonical** (main) name, then
**aliases**, other names for the same address. That order is why `hostname -f` now prints `srv1.lab.example`.
hostname(1) says `/etc/hosts` is where the domain name is usually set, by aliasing the host name to the full
name.

It is a small detail, and in this lesson's experience it has visible consequences. Swap the two names, and nothing
seems broken: the host still finds itself. But every program that asks for the full name now gets the short one,
and it turns up later in places such as mail headers and certificate requests, a long way from the line that
caused it.

You can watch the static and transient names come apart. `hostname tmpname` changes only the kernel's name.
`hostnamectl` then prints both a `Static hostname: srv1` and a `Transient hostname: tmpname` line, until the next
boot sets the transient one again from `/etc/hostname`.

The card shows the three places, before and after:

```show
title: "Where srv1's name lives"
text: "Step through Task 1: the three places that hold srv1's own name, before and after each command. All three are on srv1; nothing goes on the network."
simplifies: "From this lab's run and srv1's start files; hostnamectl's other lines (icon, chassis, operating system) and the pretty name are left out."
scene: {type: table, from: "hostnet-config-name-resolution Task 1 on srv1: hostnamectl, cat, getent, hostname -f"}
tables:
  "srv1's own name":
    columns: [place, what it is, holds]
    rows:
      - ["/etc/hostname", "static name, read at boot", debian-template]
      - [kernel, "transient name, running", debian-template]
      - ["/etc/hosts, 127.0.1.1", "name to address, for lookups", debian-template]
  "lookups":
    columns: [command, answer]
    rows: []
simulate:
  - caption: "srv1 was cloned from a template, and all three places still say debian-template. hostnamectl prints it as the static hostname."
    mark: {"srv1's own name": {"/etc/hostname": warn, kernel: warn, "/etc/hosts, 127.0.1.1": warn}}
  - caption: "hostnamectl set-hostname srv1 writes /etc/hostname and sets the kernel's name in one step. cat /etc/hostname now prints srv1."
    tables: {"srv1's own name": {set: [["/etc/hostname", "static name, read at boot", srv1], [kernel, "transient name, running", srv1]]}}
    mark: {"srv1's own name": {"/etc/hostname": ok, kernel: ok}}
  - caption: "hostnamectl never edits /etc/hosts, so the 127.0.1.1 line still hands out the template's name. The sed line replaces it: the full name first, then the short one."
    tables: {"srv1's own name": {set: [["/etc/hosts, 127.0.1.1", "name to address, for lookups", srv1.lab.example srv1]]}}
    mark: {"srv1's own name": {"/etc/hosts, 127.0.1.1": ok}}
  - caption: "Now the lookups agree: getent hosts srv1 finds the line in /etc/hosts, and hostname -f prints the first name on it, the full name (FQDN)."
    tables: {"lookups": {set: [["getent hosts srv1", "127.0.1.1  srv1.lab.example srv1"], ["hostname -f", srv1.lab.example]]}}
    mark: {"lookups": {"getent hosts srv1": ok, "hostname -f": ok}}
```

```quiz
question: "You run hostname web01 on srv1 and reboot. What is srv1 called after the boot?"
choices:
  - text: "srv1: hostname changes only the transient name, and boot sets it again from /etc/hostname"
    correct: true
    why: "The static name in /etc/hostname is what survives; hostname writes only the kernel's copy."
  - text: "web01: the kernel keeps its name across a reboot"
    why: "The kernel starts with no name of yours; it is set again at every boot."
  - text: "debian-template: the template's name comes back from /etc/hosts"
    why: "/etc/hosts is a lookup table; nothing sets the host name from it."
```

## Part 2 — A name server and a search domain

### The idea

`srv1` has no DNS server: its network never gave it one. In netplan, the server and the search domain belong to
the interface they are reached through, under `nameservers:`.

A search domain is like a phone's area code. You dial a short number, and the phone adds the area code for you.
With `search: [lab.example]`, a short name like `ns1` is tried as `ns1.lab.example`. Without it,
systemd-resolved never sends a single-label name to a DNS server at all.

Convenience has a sharp edge here. Some early resolvers guessed at search domains by themselves, working up from
the host's own name towards the top of the tree. When somebody registered the domain edu.com, one record there
could have captured connections from any .com site that were meant for a .edu site. The remedy was to limit search
lists to the part of the tree your own organization runs
([RFC 1535](https://www.rfc-editor.org/rfc/rfc1535.html)).

That is still a good rule: list a domain you control, and keep the list short. A search domain is a promise that
names you didn't finish typing are safe to finish there.

<details class="deeper"><summary>Going deeper: who raised the alarm about search domains</summary>

The warning about guessed search domains, and the remedy, are from Ehud Gavron in 1993
([RFC 1535](https://www.rfc-editor.org/rfc/rfc1535.html)).

</details>

```show
title: "getent hosts ns1, after the change"
text: "Step through one lookup from a program to ns1 and back."
simplifies: "resolved's cache is left out. getent hosts asks for an IPv6 address (AAAA) first and stops at the answer, as a capture on srv1 eth1 shows."
tables:
  "srv1: resolvectl, eth1":
    columns: [setting, value]
    rows:
      - ["DNS Servers", "192.168.2.10 2001:db8:2::10"]
      - ["DNS Domain", "lab.example"]
simulate:
  - caption: "getent asks the C library. nsswitch.conf says files first: /etc/hosts has no ns1."
  - caption: "Next is resolve: the C library asks systemd-resolved over its socket. ns1 has no dot, so it appends eth1's search domain."
    ports: {srv1:eth1: {text: "ns1 → ns1.lab.example", tone: info}}
  - caption: "systemd-resolved sends the question to eth1's server, 192.168.2.10, through r1."
    send: [{path: [srv1, r1, ns1], label: "AAAA? ns1.lab.example", color: "#1971c2"}]
  - caption: "ns1 answers 2001:db8:2::10, its IPv6 address. systemd-resolved caches it and passes it back; [!UNAVAIL=return] ends the search there."
    send: [{path: [ns1, r1, srv1], label: "AAAA 2001:db8:2::10", color: "#2b8a3e"}]
```

In DNS shorthand, `A?` is a question for an IPv4 address (an A record), and `A 192.168.2.10` is an answer to it. The
card shows the same exchange for IPv6, whose record type is written with four As.

**Predict.** Before the change, `getent hosts ns1` prints nothing. Will it fail at once, or take a while? And
which program does `dig` ask: `ns1` or something on `srv1`?

**Task 2.** First look at how `srv1` resolves today. Then add a `nameservers:` block for `eth1` to
`/etc/netplan/50-srv1.yaml` and apply it:

```bash on:srv1
grep ^hosts /etc/nsswitch.conf
grep -v '^#' /etc/resolv.conf
time getent hosts ns1
cat > /etc/netplan/50-srv1.yaml <<'EOF'
network:
  version: 2
  renderer: networkd
  ethernets:
    eth1:
      addresses:
        - 192.168.1.10/24
        - "2001:db8:1::10/64"
      routes:
        - to: default
          via: 192.168.1.1
        - to: default
          via: "2001:db8:1::1"
      nameservers:
        addresses: [192.168.2.10, "2001:db8:2::10"]
        search: [lab.example]
    eth2:
      addresses:
        - 192.168.3.10/24
      routes:
        - to: 10.30.0.0/24
          via: 192.168.3.1
EOF
netplan apply
resolvectl status eth1
resolvectl query ns1
getent ahostsv4 ns1
```

Line by line:

1. `grep ^hosts /etc/nsswitch.conf`: the line of the file that starts with `hosts`.
2. `grep -v '^#' /etc/resolv.conf`: the file without its comment lines (`-v` prints lines that *don't* match).
3. `time getent hosts ns1`: the lookup, and how long it took (`time` prints `real`, the time on the clock).
4. The `cat … <<'EOF'` block rewrites the netplan file from the last lab. The only new part is under `eth1`:
   - `nameservers:` → `addresses:`: the DNS servers for this link, `ns1`'s IPv4 and IPv6 addresses, as a list in
     square brackets;
   - `search: [lab.example]`: the search domain.
5. `netplan apply`: write the networkd files and apply them.
6. `resolvectl status eth1`: what systemd-resolved now knows about `eth1`.
7. `resolvectl query ns1`: ask systemd-resolved for `ns1`.
8. `getent ahostsv4 ns1`: the same lookup programs do, IPv4 addresses only (getent(1)).

```text
hosts:          files resolve [!UNAVAIL=return] dns

nameserver 127.0.0.53
options edns0 trust-ad
search .

real	0m7.997s
Link 115974 (eth1)
    Current Scopes: DNS LLMNR/IPv4 LLMNR/IPv6
         Protocols: +DefaultRoute +LLMNR -mDNS -DNSOverTLS DNSSEC=no/unsupported
       DNS Servers: 192.168.2.10 2001:db8:2::10
        DNS Domain: lab.example
     Default Route: yes
ns1: 2001:db8:2::10                                         -- link: eth1
     192.168.2.10                                           -- link: eth1
     (ns1.lab.example)

-- Information acquired via protocol DNS in 1.3ms.
192.168.2.10    STREAM ns1.lab.example
192.168.2.10    DGRAM
192.168.2.10    RAW
```

**Before the change:**

- The `hosts:` line is the one from Concepts.
- `resolv.conf` names only the stub, `127.0.0.53`. `options edns0 trust-ad` are two settings for the DNS
  messages themselves (resolv.conf(5)); they don't matter here. `search .` means no search domain yet.
- `getent` printed nothing, after almost 8 seconds.

**After the change**, `resolvectl status eth1` reads:

| Field | Meaning |
|---|---|
| `Link 115974 (eth1)` | the link's number and name |
| `Current Scopes` | how names can be resolved on this link: `DNS`, and LLMNR over IPv4 and IPv6 |
| `Protocols` | `+` is on, `-` is off: this link may take names no other link claims (`DefaultRoute`), uses LLMNR, not Multicast DNS (mDNS), not DNS over Transport Layer Security (TLS), and no Domain Name System Security Extensions (DNSSEC) validation |
| `DNS Servers` | `ns1`'s two addresses, from netplan |
| `DNS Domain` | the search domain, from netplan |
| `Default Route: yes` | names that match no link's domain go to this link's servers too |

`resolvectl query ns1` found both of `ns1`'s addresses, through `eth1`, under the full name
`(ns1.lab.example)`, over DNS, in 1.3 milliseconds. `getent ahostsv4` prints one line per socket type a program
might use: `STREAM` (as for the Transmission Control Protocol, TCP), `DGRAM` (as for the User Datagram Protocol, UDP)
and `RAW`. The address, `192.168.2.10`, is what matters.

To see what netplan handed systemd-networkd, read `/run/systemd/network/10-netplan-eth1.network`. It has gained
`DNS=192.168.2.10`, `DNS=2001:db8:2::10` and `Domains=lab.example`.

### What happened

**Why 8 seconds?** Before the change, `srv1` had no DNS server on any link. So the only thing systemd-resolved
could try for a single-label name was LLMNR, a multicast question on each link that nobody here answers. The
8 seconds were the wait for answers that never came. `resolvectl statistics` counts them under
`Total Timeouts`.

This is the lesson's reading of the price of asking a whole room instead of one server. A DNS server that doesn't
know a name says so, and you move on in milliseconds. When you ask everybody, nobody is responsible for saying "no
such name". Silence is the only "no" you get, and you can recognize silence only by waiting. Remember the symptom:
a lookup that fails after a long pause usually means nobody answered, while one that fails at once means somebody
said no.

**Why it works now.** After `netplan apply`, `eth1` has a server and a domain, and its scope now includes `DNS`.
`resolvectl query` shows the search domain at work: it was asked for `ns1` and answered for
`(ns1.lab.example)`. The lookup took about a millisecond instead of 8 seconds.

**resolv.conf changed by itself.** Its `search` line now says `lab.example`, because systemd-resolved rewrites
the stub file from the links' domains. You never edit it on a host like this one. The netplan file is where
the server and domain live.

```quiz
question: "On srv1 you edit /etc/resolv.conf by hand and add nameserver 192.168.2.10. What happens?"
choices:
  - text: "Little or nothing lasting: the file is a link into /run, rewritten by systemd-resolved, and programs go through nss-resolve anyway"
    correct: true
    why: "getent and ping use the resolve source, which reads systemd-resolved's per-link servers, not resolv.conf."
  - text: "Every program now asks ns1 directly, skipping systemd-resolved"
    why: "Only programs that read resolv.conf themselves (dig, the dns source) would, and only until the file is rewritten."
  - text: "netplan copies the line into its YAML at the next apply"
    why: "netplan only writes; it never reads resolv.conf."
```

```quiz
question: "Why did getent hosts ns1 fail before the change, while dig @192.168.2.10 ns1.lab.example worked?"
choices:
  - text: "dig asked ns1 directly for the full name; getent went through systemd-resolved, which had no server and no search domain"
    correct: true
    why: "The name server was always fine; srv1's client side wasn't configured."
  - text: "ns1 only answers dig"
    why: "A DNS server answers any client that asks; it can't tell dig from systemd-resolved."
  - text: "The firewall on srv1 blocked getent"
    why: "srv1 has no firewall rules, and both questions leave srv1 the same way."
```

## Part 3 — /etc/hosts, and why getent and dig disagree

### The idea

`/etc/hosts` still has its place: a name you need even when DNS is down, or one DNS doesn't have yet. The
backup site's router, `10.30.0.1`, has no DNS record. You give it the name `backup`, on `srv1` alone.

**The file came first.** Before DNS, one text file named every host, and every host copied it. That stopped working
as the network grew, so in DNS each organization answers for its own names (the Introduction tells the story). The local
file survived as the exception list you are about to use. It has kept its old virtue, needing no network at all,
and its old weakness: every copy has to be updated by hand.

Then you ask for it in different ways and get different stories. This is the most common confusion in name
resolution, and once you see why, it becomes a tool.

**Predict.** After you add `backup` to `/etc/hosts`, you ask for it three ways: with `getent`, with `dig` through
`srv1`'s stub, and with `dig` straight at `ns1`. Which of the three will answer `10.30.0.1`?

**Task 3.** Add `backup` for `10.30.0.1` to `/etc/hosts` on `srv1`, then ask for it in each way:

```bash on:srv1
printf '10.30.0.1\tbackup.lab.example backup\n' >> /etc/hosts
getent hosts backup
resolvectl query backup
dig +short backup.lab.example
dig @192.168.2.10 backup.lab.example | grep status
ping -c1 -W1 backup
```

Line by line:

1. `printf '…' >> /etc/hosts`: add one line to the end of the file (`>>` appends; `>` would replace the whole
   file). `\t` is a tab and `\n` ends the line: address, full name, short name.
2. `getent hosts backup`: the lookup programs do.
3. `resolvectl query backup`: ask systemd-resolved.
4. `dig +short backup.lab.example`: a DNS question to the server in `resolv.conf`, the stub. `+short` prints only
   the answer (dig(1)).
5. `dig @192.168.2.10 …`: `@` sends the question to that server, `ns1`, instead. `| grep status` keeps only
   the header line with the result code.
6. `ping -c1 -W1 backup`: one echo request, by name, with a one-second wait (ping(8)).

```text
10.30.0.1       backup.lab.example backup
backup: 10.30.0.1
        (backup.lab.example)

-- Information acquired via protocol DNS in 593us.
-- Data is authenticated: yes; Data was acquired via local or encrypted transport: yes
-- Data from: synthetic
10.30.0.1
;; ->>HEADER<<- opcode: QUERY, status: NXDOMAIN, id: 57608
PING backup.lab.example (10.30.0.1) 56(84) bytes of data.
64 bytes from backup.lab.example (10.30.0.1): icmp_seq=1 ttl=64 time=0.065 ms
```

Read it in order:

- **`getent`**: the line from `/etc/hosts`.
- **`resolvectl`**: `10.30.0.1`, under the full name, in 593 microseconds. The three `--` lines say how it
  knows. `Data from: synthetic` means systemd-resolved made the answer itself instead of getting it from a
  server: from `srv1`'s own `/etc/hosts`.
- **`dig +short`**: `10.30.0.1`, from the stub.
- **`dig @192.168.2.10`**: `status: NXDOMAIN`: `ns1` has no such name. `opcode: QUERY` is an ordinary
  question, and `id` is a number the answer copies from the question, so `dig` can match the two (RFC 1035,
  §4.1.1).
- **`ping`**: the name became `10.30.0.1`, and `r2` answered.

Try one more, a short name with `dig`. `+search` tells `dig` to use the search domain from `resolv.conf`:

```bash on:srv1
dig ns1 | grep status
dig +search +short ns1
```

```text
;; ->>HEADER<<- opcode: QUERY, status: REFUSED, id: 31297
192.168.2.10
```

The first question was refused; the second, with the search domain, got `ns1`'s address.

### What happened

**`getent`** found `backup` in the file, as the `files` source should.

**`resolvectl`** found it too, marked `Data from: synthetic`. systemd-resolved reads `/etc/hosts` itself and
answers from it without asking anyone (`ReadEtcHosts=`, on by default, resolved.conf(5)). So even `dig` through
the stub got `10.30.0.1`.

**Only `dig @192.168.2.10`**, aimed past `srv1`'s resolver at the server, got the truth about DNS: `NXDOMAIN`,
no such name.

**`dig ns1` shows the opposite trap.** `dig` doesn't use the search list by default; `+search` turns it on
(dig(1)). So it sent the bare name `ns1.` to the stub, and systemd-resolved refused to send a single-label name to
a DNS server.

The rule to keep: **`getent` tells you what programs on this host get; `dig @server` tells you what that server
says.** When they differ, the difference is the clue, and it is on the client side.

In this lesson's view, neither tool is wrong. They do different jobs. The first reports what a program will get, so
leaving out the local file or the search domain would make it useless. The second examines DNS servers, where
anything the host adds on its own would only blur the picture. The mistake is to use one and draw the other's
conclusion. "DNS has the name, so the application must be able to find it" is how many a long evening begins.

The card replays the three questions:

```show
title: "Three ways to ask for backup"
text: "Step through getent, dig through the stub, and dig straight at ns1."
simplifies: "The search-domain step is skipped; each question is for backup.lab.example."
tables:
  "srv1: answers for backup.lab.example":
    columns: [asked with, answer]
    rows: []
simulate:
  - caption: "getent hosts backup: the files source finds the /etc/hosts line. Nothing leaves srv1."
    tables: {"srv1: answers for backup.lab.example": {set: [["getent hosts", "10.30.0.1 (files)"]]}}
  - caption: "dig backup.lab.example asks 127.0.0.53, systemd-resolved, which reads /etc/hosts too. Still nothing leaves srv1."
    tables: {"srv1: answers for backup.lab.example": {set: [["dig (stub 127.0.0.53)", "10.30.0.1 (synthetic)"]]}}
  - caption: "dig @192.168.2.10 asks ns1 itself. ns1 has never heard of backup."
    send: [{path: [srv1, r1, ns1], label: "A? backup.lab.example", color: "#1971c2"}, {path: [ns1, r1, srv1], label: "NXDOMAIN", color: "#c92a2a", at: 1.6}]
    tables: {"srv1: answers for backup.lab.example": {set: [["dig @192.168.2.10", "NXDOMAIN"]]}}
```

```show
title: "Three tools, three answers for backup"
text: "Step through Task 3's lookups of backup.lab.example: which source each tool asked, and what it got."
simplifies: "Output from this lab's run, cut to the answer lines; resolvectl's timing lines are left out."
scene: {type: table, from: "hostnet-config-name-resolution Task 3 on srv1: getent, resolvectl, dig (this lab's run)"}
tables:
  "backup.lab.example":
    columns: [asked with, source it reached, answer]
    rows: []
simulate:
  - caption: "getent hosts backup asks the C library, which reads the hosts: line of nsswitch.conf. files comes first, and /etc/hosts has the new line. Nothing leaves srv1."
    tables: {"backup.lab.example": {set: [["getent hosts backup", "/etc/hosts (files)", "10.30.0.1"]]}}
    mark: {"backup.lab.example": {"getent hosts backup": ok}}
  - caption: "resolvectl query backup asks systemd-resolved, which reads /etc/hosts too. It says so: Data from: synthetic. Still nothing leaves srv1."
    tables: {"backup.lab.example": {set: [["resolvectl query backup", "resolved, from /etc/hosts", "10.30.0.1 (synthetic)"]]}}
    mark: {"backup.lab.example": {"resolvectl query backup": ok}}
  - caption: "dig +short backup.lab.example asks the server in /etc/resolv.conf: 127.0.0.53, resolved's stub. resolved answers from /etc/hosts again."
    tables: {"backup.lab.example": {set: [["dig (stub 127.0.0.53)", "resolved, from /etc/hosts", "10.30.0.1"]]}}
    mark: {"backup.lab.example": {"dig (stub 127.0.0.53)": ok}}
  - caption: "dig @192.168.2.10 skips srv1's resolver and asks ns1 itself. ns1 has never heard of backup: status NXDOMAIN, no such name. A line in /etc/hosts helps only the host it is on."
    tables: {"backup.lab.example": {set: [["dig @192.168.2.10", "ns1, over the network", "NXDOMAIN"]]}}
    mark: {"backup.lab.example": {"dig @192.168.2.10": bad}}
```

```quiz
question: "A user says ping intranet works on srv1 but the same name fails on every other host. Which command on srv1 tells you whether DNS knows the name?"
choices:
  - text: "dig @192.168.2.10 intranet.lab.example, which asks the server and nothing on srv1"
    correct: true
    why: "getent, ping and dig through the stub can all be answered from srv1's /etc/hosts."
  - text: "getent hosts intranet"
    why: "getent shows what srv1's programs get, /etc/hosts included; that's the thing in doubt."
  - text: "resolvectl query intranet"
    why: "systemd-resolved reads /etc/hosts too; check Data from:, or ask the server directly."
```

## Summary

- A Linux host keeps a static name on disk, a transient name in the kernel and a pretty name for people. None of
  them is a DNS record.
- You renamed the server in two steps: one command changed the static and transient names, and the hosts file
  needed an edit of its own, with the full name first.
- A program asks the C library, which works through the sources on the hosts line of the Name Service Switch
  configuration, in order.
- systemd-resolved keeps name servers and search domains per link. On this server they come from the netplan file,
  so nobody edits the resolver file by hand.
- A single-label name reaches a DNS server only with a search domain appended. Before the change, the server could
  only ask its neighbors by multicast and wait for answers that never came.
- A lookup that fails after a long pause usually means nobody answered; one that fails at once means somebody said
  no.
- A name in the hosts file exists on that host alone: programs and systemd-resolved found it, while the name server
  said there is no such name.
- The getent tool shows what programs on this host get, and dig aimed at a server shows what that server says. When
  they differ, the cause is on the client side.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Static name | the host name stored on disk and read at boot | Three names a Linux host has |
| Transient name | the host name the kernel holds right now | Three names a Linux host has |
| Name Service Switch (NSS) | the configuration that lists which sources a lookup asks, and in which order | The path of one lookup |
| systemd-resolved | a local resolver service that keeps servers and search domains per link | systemd-resolved, per link |
| Stub | systemd-resolved's own listener on the loopback interface, for tools that send DNS packets themselves | systemd-resolved, per link |
| Single-label name | a name with no dot | systemd-resolved, per link |
| Search domain | a domain appended to a short name before a DNS server is asked | systemd-resolved, per link |
| Link-Local Multicast Name Resolution (LLMNR) | a multicast question to every host on the local link, for when there is no DNS server to ask | systemd-resolved, per link |
| Canonical name | the main name on a line of the hosts file, written right after the address | Part 1, What happened |
| Alias | another name for the same address, written after the canonical name | Part 1, What happened |
| Fully qualified domain name (FQDN) | a host's full name, with its domain | Part 1, The idea |
| NXDOMAIN | a DNS server's answer that there is no such name | Part 3, What happened |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check hostnet-config-name-resolution
```

## Security lens

- Whoever can write `/etc/hosts` can send any name anywhere on this host, before DNS is asked. It is a favorite
  of malware that redirects update or banking sites. Watch it like any configuration file (`ls -l /etc/hosts`,
  file-integrity tools), and keep entries few and commented.
- The DNS servers a host uses decide where its connections go. They come from netplan here, but a DHCP-configured
  link takes whatever the DHCP server says. `resolvectl status` shows which link supplied each server.
- systemd-resolved answers LLMNR questions on every link where it's on (`+LLMNR` in `resolvectl status`), and
  anyone on the link can answer one.
  - LLMNR poisoning is a known way to capture credentials (cataloged by MITRE as an adversary technique). Turn it
    off where it isn't needed: `LLMNR=no` in `/etc/systemd/resolved.conf` (resolved.conf(5)).
  - The weakness comes with the design and was known from the start. Its own specification notes that a question
    sent to everybody also reaches the attacker, who can answer it without having to guess anything
    ([RFC 4795 §5](https://www.rfc-editor.org/rfc/rfc4795.html#section-5)).
- `resolvectl query ns1` says `Data is authenticated: no`: nothing checks `ns1`'s answers. DNSSEC validation is
  off (`DNSSEC=no/unsupported`) in this lab.

## Further consideration

1. Debian puts `files` before `resolve`, while nss-resolve(8) recommends `resolve` first because
   systemd-resolved reads `/etc/hosts` itself and caches it. What would change for `srv1` in either order, and
   when could the two orders give different answers?
2. `srv1` has two links, but only `eth1` has a DNS server. A VPN link with its own
   server for `corp.example` comes up. How would systemd-resolved decide which server gets a question for
   `wiki.corp.example`, and which gets one for `www.example.org`?

## Reference

- [hostnamectl(1)](https://www.freedesktop.org/software/systemd/man/latest/hostnamectl.html): static, transient and pretty names, `set-hostname` (Concepts, Part 1)
- [hosts(5)](https://man7.org/linux/man-pages/man5/hosts.5.html): the format of `/etc/hosts`, canonical name and aliases (Parts 1, 3)
- [Debian Reference, the hostname resolution](https://www.debian.org/doc/manuals/debian-reference/ch05.en.html#_the_hostname_resolution): the `127.0.1.1` line (Concepts, Part 1)
- [hostname(1)](https://manpages.debian.org/trixie/hostname/hostname.1.en.html): `--fqdn` and `/etc/hosts` (Part 1)
- [nsswitch.conf(5)](https://man7.org/linux/man-pages/man5/nsswitch.conf.5.html): the `hosts:` line, sources and `[STATUS=ACTION]` (Concepts, Part 2)
- [nss-resolve(8)](https://www.freedesktop.org/software/systemd/man/latest/nss-resolve.html): the `resolve` source and its recommended place (Concepts, Further consideration)
- [getent(1)](https://man7.org/linux/man-pages/man1/getent.1.html): `hosts`, `ahostsv4` (Parts 1–3)
- [resolv.conf(5)](https://man7.org/linux/man-pages/man5/resolv.conf.5.html): `nameserver`, `search`, `options` (Part 2)
- [systemd-resolved.service(8)](https://www.freedesktop.org/software/systemd/man/latest/systemd-resolved.service.html): per-link servers, the stub on `127.0.0.53`, single-label names, `/etc/hosts` (Concepts, Parts 2, 3)
- [resolved.conf(5)](https://www.freedesktop.org/software/systemd/man/latest/resolved.conf.html): `ReadEtcHosts=`, `LLMNR=` (Part 3, Security lens)
- [resolvectl(1)](https://www.freedesktop.org/software/systemd/man/latest/resolvectl.html): `status`, `query` (Parts 2, 3)
- [dig(1)](https://bind9.readthedocs.io/en/latest/manpages.html#dig-dns-lookup-utility): `@server`, `+short`, `+search`, and the search list being off by default (Part 3)
- [ping(8)](https://man7.org/linux/man-pages/man8/ping.8.html): `-c` and `-W` (Part 3)
- [RFC 1035, §4.1.1](https://www.rfc-editor.org/rfc/rfc1035.html#section-4.1.1): the DNS header, its `id` and result code (Part 3)
- [netplan documentation, YAML configuration](https://netplan.readthedocs.io/en/stable/netplan-yaml/): `nameservers:` with `addresses` and `search` (Part 2)
- [MITRE, LLMNR poisoning technique](https://attack.mitre.org/techniques/T1557/001/): answering LLMNR to capture credentials (Security lens)
- [GNU C Library manual, "Name Service Switch"](https://sourceware.org/glibc/manual/latest/html_node/Name-Service-Switch.html): the fixed search order before it, and its origin in Solaris 2 (Concepts and its Going deeper)
- [RFC 1034, Domain names: concepts and facilities](https://www.rfc-editor.org/rfc/rfc1034.html): why one shared host file stopped working (§2.1), stub resolvers (§5.3.1) (Introduction, Concepts)
- [RFC 1535, A Security Problem and Proposed Correction With Widely Deployed DNS Software](https://www.rfc-editor.org/rfc/rfc1535.html), Ehud Gavron, 1993: the danger of guessed search domains (Part 2 and its Going deeper)
- [RFC 4795, Link-Local Multicast Name Resolution](https://www.rfc-editor.org/rfc/rfc4795.html): its purpose, authors and status, and spoofed answers (§5) (Concepts and its Going deeper, Security lens)
- ["Domain Name System"](https://en.wikipedia.org/wiki/Domain_Name_System#History), Wikipedia, "History": the ARPANET host file kept at SRI (Introduction)
- ["Official biography: Elizabeth Feinler"](https://www.internethalloffame.org/official-biography-elizabeth-feinler/), Internet Hall of Fame: her group managed the Host Naming Registry from 1972 until 1989 (Introduction)
- P. Mockapetris, ["Domain Names - Concepts and Facilities"](https://www.rfc-editor.org/rfc/rfc882.html), RFC 882, November 1983: a distributed database in place of the global host table (Introduction)
- [hostnamectl(1)](https://www.freedesktop.org/software/systemd/man/latest/hostnamectl.html), [systemd-resolved.service(8)](https://www.freedesktop.org/software/systemd/man/latest/systemd-resolved.service.html) and [Debian Reference, §5.1.1](https://www.debian.org/doc/manuals/debian-reference/ch05.en.html#_the_hostname_resolution): host names, the stub resolver, the 127.0.1.1 line (Concepts)
