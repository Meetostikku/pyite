# Who configures a Linux host's network

## Introduction

**The problem.** A Linux server's network settings live in two places at once. The running kernel holds what is active right now, while files on disk hold what should come back after a reboot. Every problem that "came back after the restart" or "went away after the restart" is about the gap between those two places.

**Where it came from.** The kernel side of the story starts with Netlink, the channel every tool below uses to talk to the kernel. Alexey Kuznetsov created Netlink ([Wikipedia, "Netlink"](https://en.wikipedia.org/wiki/Netlink)). You'll meet his name again in this module, because he was also the original author of iproute2, the tool set the ip command belongs to ([Wikipedia, "iproute2"](https://en.wikipedia.org/wiki/Iproute2)).

The programs that write the settings down came one by one, each for a different kind of machine. The manual of ifupdown names Anthony Towns as the author ([interfaces(5), Author](https://manpages.debian.org/trixie/ifupdown/interfaces.5.en.html)). NetworkManager version 0.3.1, an early public release, was announced in October 2004 as a tool for desktops: unplug the cable, and it should find your favorite wireless network by itself ([release announcement, 2004](https://mail.gnome.org/archives/gnome-announce-list/2004-October/msg00045.html)).

Tom Gundersen, a Norwegian developer, added basic network support to systemd ([Linux Magazine, "systemd-networkd"](https://www.linux-magazine.com/Issues/2014/166/systemd-networkd)). The first version handled only fixed addresses and simple bridges ([Wikipedia, "systemd"](https://en.wikipedia.org/wiki/Systemd)).

**Where it's used today.** The distributions this module uses each pick a default. Red Hat's networking guide for Red Hat Enterprise Linux (RHEL) 9 says a host uses NetworkManager to manage its connections by default ([RHEL 9, "Configuring and managing networking"](https://docs.redhat.com/en/documentation/red_hat_enterprise_linux/9/html-single/configuring_and_managing_networking/index)). On Ubuntu, network configuration is handled through netplan ([Ubuntu Server documentation, "About Netplan"](https://documentation.ubuntu.com/server/explanation/networking/about-netplan/)). On Debian, NetworkManager typically brings up the network interfaces on a desktop system ([Debian Reference, ch. 5](https://www.debian.org/doc/manuals/debian-reference/ch05.en.html)). Underneath, all of them send the same Netlink messages to the same kernel.

**Where this lesson fits.** This is the first lesson of the module on networking a Linux host, and it gives you the full picture before you touch a server. First, you will see how Linux keeps network settings across reboots and how a name like `ns1` becomes an address. Then you will see why the server's clock belongs to the same story, and where host firewalls, address translation and reverse proxies sit in the path. The `hostnet-config-*` labs then store a server's network with each manager, starting with `hostnet-config-networkmanager`. The readings `hostnet-reading-routing` and `hostnet-reading-netfilter` explain the kernel's routing and packet filtering before the `hostnet-firewall-*` labs write rules.

```mermaid
flowchart TD
  F["files in /etc<br/>(what you meant)"] --> M["a network manager<br/>reads them at boot"]
  M --> K["the kernel<br/>(what is happening)"]
  I["ip addr add …<br/>(by hand)"] --> K
  K --> P["packets"]
```

## Before you start

This is the first lesson of the module, and it runs nothing. It assumes that you know:

- the Linux command line from the basics module: running a command, reading a text file, and where files in the etc directory fit;
- what an IPv4 address, a prefix length and a default route are;
- that the Domain Name System (DNS) turns names into addresses.

## The kernel holds the configuration, the files hold the plan

Picture the kernel as a live switchboard holding every active setting: which interfaces are up, which addresses they carry, and which routes exist. Programs change that switchboard by sending messages over **Netlink**, the kernel's messaging channel (socket interface) for network configuration (rtnetlink(7)). The `ip` tool from `basics-linux` talks to Netlink, and so does every network manager below. Any change sent to the kernel takes effect at once, and lasts only until the machine reboots.

**Why messages?** The older way to configure a network interface was a system call named ioctl, short for "input/output control". Each ioctl request hands the kernel a fixed block of fields, like a paper form with no spare lines. When networking grew a new feature, the form had no place for it. A Netlink message is instead a small header followed by labeled attributes, so a new setting is just one more attribute. That is the reason the kernel's own guide gives: a format that is easy to extend ([Introduction to Netlink](https://docs.kernel.org/userspace-api/netlink/intro.html)).

The flexibility has a price. The same kernel guide admits that the protocol grew in an "organic and undocumented fashion", which makes it hard to explain. That is a good reason to let the ip command speak it for you.

Messages or not, a change you send still lasts only until the next reboot, and that is the whole problem. You can add an address to an interface by hand with `ip`:

```console
ip addr add 192.168.1.10/24 dev eth1
```

This command tells the running kernel to assign an IPv4 address to `eth1` right away, without writing anything to disk:

- `ip` — the Linux tool for inspecting and changing the kernel's network settings over Netlink.
- `addr add` — adds an address (in the same way, `ip route add` adds a route).
- `192.168.1.10/24` — the IPv4 address and its prefix length (subnet mask).
- `dev eth1` — the network interface (`eth1`) that gets the address.

It works immediately, but reboot the server and the address is gone, because nothing wrote it down.

Is that a flaw? In this lesson's own view, it cuts both ways. Forgetting is what makes a quick fix vanish at the worst moment, months later, when nobody remembers typing it. But forgetting is also a safety net: if a change typed by hand cuts off your own remote session, a reboot brings back the last stored plan. The danger is only in not knowing which kind of change you made.

A **network manager** is the program that writes those settings down. It stores your plan in files on disk. At boot, and whenever a cable is plugged in or unplugged, it reads those files and sends the Netlink messages again.

So "configuring a host's network" is really two separate acts: changing the running kernel now, and updating the files that will rebuild it later. Good administrators always ask which of the two they just did. You see the difference between a live change and a saved profile in `hostnet-config-networkmanager`.

```show
title: "The same address, typed by hand and stored in a file"
text: "Step through a reboot of srv1, once with each kind of change."
simplifies: "One interface and one address; a real boot also starts services, gets leases and waits for links."
stage:
  nodes:
    admin: {at: [40, 130], icon: "⌨", label: "you"}
    files: {at: [260, 30], icon: "📄", label: "/etc"}
    manager: {at: [260, 230], kind: server, label: "network manager"}
    kernel: {at: [480, 130], kind: server, label: "kernel"}
  links:
    - admin-files
    - admin-kernel
    - files-manager
    - manager-kernel
tables:
  "srv1's eth1":
    columns: [where, "192.168.1.10/24?"]
    rows:
      - [kernel, "no"]
      - [files, "no"]
simulate:
  - caption: "You type ip addr add 192.168.1.10/24 dev eth1. One Netlink message reaches the kernel, and the address works at once."
    send: [{from: admin, to: kernel, label: "ip addr add", color: "#e8590c"}]
    tables: {"srv1's eth1": {set: [[kernel, "yes"]]}}
  - caption: "srv1 reboots. The kernel starts empty; nothing on disk mentions the address, so the manager has nothing to restore."
    tables: {"srv1's eth1": {set: [[kernel, "no"]]}}
    ports: {kernel:manager: {text: "nothing to do", tone: muted}}
  - caption: "This time you store it: the manager writes the address into its file in /etc."
    send: [{from: admin, to: files, label: "save a profile", color: "#1c7ed6"}]
    ports: {kernel:manager: null}
    tables: {"srv1's eth1": {set: [[files, "yes"]]}}
  - caption: "After the next reboot the manager reads its files and sends the same Netlink message itself. The address is back."
    send: [{path: [files, manager, kernel], label: "address 192.168.1.10/24", color: "#2b8a3e"}]
    tables: {"srv1's eth1": {set: [[kernel, "yes"]]}}
```

```quiz
question: "You add a route with ip route add on a production server and it fixes the problem. What happens at the next reboot?"
choices:
  - text: "The route is gone, unless the same route is also in the network manager's files"
    correct: true
    why: "ip talks to the running kernel only. What comes back at boot is whatever the network manager's files describe."
  - text: "The route stays, because the kernel saves its routing table to disk at shutdown"
    why: "The kernel keeps no configuration on disk; it starts empty and is rebuilt by programs at every boot."
  - text: "The route stays, because the network manager notices it and saves it"
    why: "Network managers may show configuration they didn't make, but they don't store it for you."
```

## Four managers, one per system

Linux has several network managers. Which one a server runs depends mostly on its Linux distribution. They all end by sending the same Netlink messages to the kernel; they differ in their files, their tools and what they are built for.

Why four, and not one? The lesson's own reading: the machines differ. A server in a rack keeps the same cable and address for years. A laptop changes networks several times a day. A cloud server gets its settings from an installer that has never seen its hardware. The managers below suit these situations differently. The cost lands on you: before you change anything, you have to find out which one is in charge.

| Manager | Its files | Its command | Where you'll meet it |
|---|---|---|---|
| ifupdown | `/etc/network/interfaces` | `ifup`, `ifdown` | Debian servers installed without a desktop |
| NetworkManager | keyfiles in `/etc/NetworkManager/system-connections/` | `nmcli` | Red Hat Enterprise Linux (RHEL), Fedora, desktops, laptops |
| systemd-networkd | `.network` and `.netdev` files in `/etc/systemd/network/` | `networkctl` | small and container hosts, and Ubuntu Server through netplan |
| netplan | YAML Ain't Markup Language (YAML) files in `/etc/netplan/` | `netplan` | Ubuntu: it writes the files of one of the two above |

**ifupdown** is the oldest of the four. `/etc/network/interfaces` describes each interface in a short block of lines called a stanza (interfaces(5)). To apply one interface from that file, you run:

```console
ifup eth1
```

- `ifup` — reads the stanza for one interface from `/etc/network/interfaces` and applies its settings to the kernel (`ifdown` tears it back down).
- `eth1` — the interface to configure.

At boot, the `networking` service applies every interface in the file. The Debian Reference calls ifupdown Debian's "standardized tool to bring up and down the network" and advises against the desktop network managers on servers; under systemd, it adds, systemd-networkd may be used instead ([Debian Reference, ch. 5](https://www.debian.org/doc/manuals/debian-reference/ch05.en.html)). This module doesn't run ifupdown: once you can read one manager's files, you can read this one too.

**NetworkManager** stores one **connection profile** per configuration: "this interface, these addresses, these routes". Its native format is the **keyfile**, a plain-text file with `[section]` headings and `key=value` lines (nm-settings-keyfile(5)). Saved profiles live in `/etc/NetworkManager/system-connections/`. Temporary profiles that last only until the next boot live in `/run/NetworkManager/system-connections/` instead. NetworkManager reacts to cables, Wi-Fi and Virtual Private Network (VPN) links coming and going, which is why desktops and laptops use it.

NetworkManager began as a tool for desktops. Its manual states the aim: to make networking "as painless and automatic as possible" ([NetworkManager(8)](https://networkmanager.dev/docs/api/latest/NetworkManager.html)). The price of automatic is that it acts on its own. By default it connects any device it can, so a server's administrator has to say what it should leave alone.

If you meet an older Fedora server with ifcfg files instead of keyfiles, that is NetworkManager's earlier format there (the fold below tells why it changed).

<details class="deeper"><summary>Going deeper: from ifcfg files to keyfiles</summary>

At first, NetworkManager wrote each distribution's own format; on Fedora, those were the older ifcfg files. But they were designed for an older network service, and they had no way to describe a VPN or a mobile broadband modem. The keyfile can describe those as well as a simple wired connection, and from Fedora Linux 36 new installations use only keyfiles ([Fedora Magazine, "From ifcfg to keyfiles"](https://fedoramagazine.org/converting-networkmanager-from-ifcfg-to-keyfiles/)).

</details>

**systemd-networkd** is part of systemd. It reads `.network` files that match an interface and describe its addresses and routes (systemd.network(5)). It also reads `.netdev` files that create virtual devices such as bonds (combining two links into one) and bridges (linking interfaces together like a software switch). It leaves out Wi-Fi dialogs and VPN plug-ins, and on a server doing less is the point.

It started small, with fixed addresses and simple bridges. In this lesson's reading, that is the opposite starting point from NetworkManager: a machine whose network is known in advance, rather than one that has to cope with whatever it finds.

**netplan** is not a manager at all — it is a translator. You describe the network once in YAML under `/etc/netplan/`, naming a **renderer** — either systemd-networkd or NetworkManager (netplan's documentation, "netplan generate"). Netplan turns that YAML into the renderer's own files under `/run`, so they are rebuilt at every boot:

```console
netplan generate
netplan apply
```

- `netplan generate` — checks your YAML and writes the renderer's files into `/run`, without touching the running interfaces yet.
- `netplan apply` — runs `generate` and then tells the renderer to apply the new files to the kernel right away.

Ubuntu Server uses netplan with systemd-networkd underneath: you edit YAML, and networkd is the program that actually talks to the kernel. You run both commands in `hostnet-config-netplan-networkd`.

**Why add a translator?** Picture a company that installs Ubuntu on laptops, on bare servers and in several clouds. Each kind of installer would need to know which manager is present and write that manager's format. netplan's designers wanted every installer to write one kind of file instead, one that both people and programs can read.

They also chose to keep no generated configuration on disk. The design page lists "no persistent generated config, only original YAML config" among its goals, and the blueprint behind it adds that this keeps the flexibility to change backends later ([Netplan design](https://netplan.io/design)). The renderer writes its output to the run directory, which is not kept across boots (lesson's reading of the netplan docs).

The cost is one more layer to check. If an address is wrong, the mistake may be in your YAML, in the translation or in the manager. And an edit to the translated file is lost at the next boot.

```show
title: "netplan writes another manager's files"
text: "Step through one YAML file on srv1, the netplan-networkd lab's server: what is on disk before and after netplan generate, and who reads it."
simplifies: "From a throwaway run of the netplan-networkd lab on Debian 13; file sizes and the eth2 file's contents are left out."
scene:
  type: tree
  from: "hostnet-config-netplan-networkd on srv1: ls -l /etc/netplan /run/systemd/network (throwaway run)"
  nodes:
    - {id: etc, label: "/etc/netplan/ (kept)"}
    - {id: yaml, parent: etc, label: 50-srv1.yaml}
    - {id: run, label: "/run/systemd/network/"}
    - {id: eth1, parent: run, label: 10-netplan-eth1.network, hidden: true}
    - {id: eth2, parent: run, label: 10-netplan-eth2.network, hidden: true}
simulate:
  - caption: "You describe srv1's network once, in YAML: eth1 and eth2, their addresses and routes, and renderer: networkd. Only root may read the file (mode rw-------)."
    mark: {yaml: {text: you write it, tone: info}}
  - caption: "netplan generate translates it into one systemd-networkd file per interface, under /run. netplan itself never touches an interface."
    add: [eth1, eth2]
    mark: {eth1: {text: generated, tone: ok}, eth2: {text: generated, tone: ok}, yaml: null}
  - caption: "systemd-networkd reads its .network files and configures the kernel. Its files are owned by root and its own group, systemd-network."
    mark: {eth1: {text: read by networkd, tone: ok}, eth2: {text: read by networkd, tone: ok}}
  - caption: "/run lives in memory and is empty after every boot. At boot netplan generates the files again from the YAML, so the YAML in /etc is the configuration, and the files in /run are its translation."
    mark: {run: {text: emptied at boot, tone: warn}, etc: {text: the configuration, tone: ok}}
```

**One manager per interface.** Two managers that both think they own `eth1` will undo each other's work. One adds a route, and the other deletes routes it did not configure. Every manager can be told to leave an interface alone: NetworkManager has `unmanaged-devices`, and networkd only touches interfaces its files match. Moving a server from one manager to another always means stopping the first, which you do in `hostnet-config-netplan-networkd`.

```quiz
question: "On an Ubuntu server, you edit /etc/netplan/50-cloud-init.yaml and run netplan apply. Which program sends the new address to the kernel?"
choices:
  - text: "systemd-networkd, from the .network file netplan wrote for it"
    correct: true
    why: "netplan only translates YAML into the renderer's files; the renderer, networkd here, does the configuring."
  - text: "netplan itself"
    why: "netplan has no daemon. It writes files and asks the renderer to reload them."
  - text: "NetworkManager, because it is always running"
    why: "Ubuntu Server's renderer is networkd; NetworkManager may not even be installed."
```

## How a name becomes an address

When you run `ssh ns1` (to open a remote shell on `ns1`) or `curl http://intranet/` (to fetch a web page from `intranet`), those programs ask for hosts by name rather than by address. They do not talk to DNS themselves. Instead, they call a shared system function in the C library, the **resolver** (`getaddrinfo()`).

That library checks a list of lookup sources in the order set by **`/etc/nsswitch.conf`**, the **Name Service Switch (NSS)** file (nsswitch.conf(5)). On this module's Debian servers, the `hosts:` line reads:

```text
hosts:          files resolve [!UNAVAIL=return] dns
```

Read that line from left to right, in the order the library checks each source:

- `files` checks **`/etc/hosts`**, a local text file mapping addresses to names (hosts(5)).
- `resolve` asks **systemd-resolved**, a local service that tracks each interface's DNS servers and caches answers (systemd-resolved(8)). It also answers a few names on its own without asking a DNS server, such as the machine's own host name.
- `[!UNAVAIL=return]` tells the library to stop if systemd-resolved answered at all — even with "no such name". Literally: if the service is *not unavailable*, return its answer.
- `dns` runs only if systemd-resolved is not running. It is the classic resolver that reads **`/etc/resolv.conf`** and sends queries to the servers listed there (resolv.conf(5)).

**Why a switch at all?** Imagine every program with its own idea of where names live. A company that moved its host list into a new directory service would have to change them all. Early C libraries had this problem in a milder form: new services such as DNS were added one by one, usually with a fixed search order. The switch replaced that with one file that sets the order ([GNU C Library manual](https://sourceware.org/glibc/manual/latest/html_node/Name-Service-Switch.html)), which is how systemd-resolved could be added as one new word on that line.

What it costs is a hidden step. The answer a program gets depends on a file few people think to open, so two servers can disagree about a name although they use the same DNS server.

<details class="deeper"><summary>Going deeper: where the Name Service Switch came from</summary>

The GNU C library follows a method Sun Microsystems used in Solaris 2, and took over its name too ([GNU C Library manual](https://sourceware.org/glibc/manual/latest/html_node/Name-Service-Switch.html)).

</details>

The order is a choice too. The manual for the resolve source recommends putting it before files, since systemd-resolved reads the hosts file itself and caches it ([nss-resolve(8)](https://www.freedesktop.org/software/systemd/man/latest/nss-resolve.html)). This module's servers do it the other way around, so the C library reads that file directly first.

`/etc/hosts` is the oldest source on that line, and it is a leftover of how the whole Internet once found names. Before DNS, every name and address on the network lived in one file, `HOSTS.TXT`, kept by the Network Information Center (NIC). Every host copied the whole file over the File Transfer Protocol (FTP).

As P. Mockapetris wrote in RFC 1034 (November 1987), that stopped working as the network grew. The bandwidth needed to hand out each new version grew with the *square* of the number of hosts, the load on the NIC's machine was considerable, and an organization that renamed its own computer had to wait for the NIC to change the file before anyone else could see it.

The decision was to **split the one file into a distributed database: each organization runs servers for its own names, and a host asks for one name when it needs it instead of copying everyone's**. That database is DNS, which the `dns` and `resolve` sources ask. The local file never went away: every host still has one, for names it keeps for itself, and on srv1 it is still the first source checked.

The new design had a price, and its author said so. Asking for every name each time would be slow, so hosts and servers keep copies of answers for a while. A copy can be out of date. RFC 1034 lets the owner of the data settle that trade: whoever runs the name decides how to balance fast lookups against quick updates ([RFC 1034 §2.2](https://www.rfc-editor.org/rfc/rfc1034.html#section-2.2)).

So when you change an address in DNS and some hosts still use the old one, that alone doesn't mean anything is broken. They are probably holding a copy that hasn't expired yet. The local file has the opposite problem, in this lesson's reading: it never expires, so a forgotten line can mislead one host for years.

```show
title: "From one file to a database"
text: "Step through where a host found a name before DNS, after it, and on srv1 today."
simplifies: "Three rows from RFC 1034's history section and this module's nsswitch.conf; the NIC's FTP mirrors and the years in between are left out."
stage:
  nodes:
    nic: {at: [40, 130], kind: server, label: "the NIC: HOSTS.TXT"}
    h1: {at: [280, 30], kind: host, label: a host}
    h2: {at: [280, 230], kind: host, label: another host}
    dns: {at: [520, 130], kind: server, label: an organization's DNS}
    srv1: {at: [760, 130], kind: host, label: srv1}
  links: [{nic-h1: FTP}, {nic-h2: FTP}, h1-dns, h2-dns, srv1-dns]
tables:
  "where a host finds a name":
    columns: [source, kept by, how a host gets it, the catch]
    rows: []
simulate:
  - caption: "Before DNS: one file, HOSTS.TXT, kept by the NIC. Every host fetches the whole file over FTP (RFC 1034, section 2.1)."
    send:
      - {from: nic, to: h1, label: all of HOSTS.TXT}
      - {from: nic, to: h2, label: all of HOSTS.TXT}
    tables: {"where a host finds a name": {set: [[HOSTS.TXT, the NIC, copy the whole file by FTP, "(fine while hosts are few)"]]}}
  - caption: "As hosts multiply, handing out each version costs bandwidth that grows with the square of the number of hosts, and every change waits for the NIC."
    ports: {nic:h1: {text: hosts squared, tone: bad}, nic:h2: {text: changes wait, tone: warn}}
    tables: {"where a host finds a name": {set: [[HOSTS.TXT, the NIC, copy the whole file by FTP, "cost grows with hosts squared"]]}}
  - caption: "RFC 1034 (1987): DNS splits the file. Each organization serves its own names, and a host asks for one name when it needs it."
    send:
      - {from: h1, to: dns, label: "one name?"}
      - {from: dns, to: h1, label: its address, color: "#2b8a3e", at: 0.8}
    ports: {nic:h1: null, nic:h2: null, dns:h1: {text: own names, tone: ok}}
    tables: {"where a host finds a name": {set: [[DNS, each organization, ask for one name, "-"]]}}
  - caption: "In the end, srv1 keeps both: /etc/hosts for names it keeps for itself (files, checked first), and DNS for everything else."
    send: [{from: srv1, to: dns, label: the other names}]
    ports: {srv1:dns: {text: /etc/hosts first, tone: ok}}
    tables: {"where a host finds a name": {set: [[/etc/hosts, this host, "read first (files)", only this host's names]]}}
```

```show
title: "One lookup of the name ns1 on srv1"
text: "Step through getent hosts ns1, source by source, as the hosts: line of /etc/nsswitch.conf orders them."
simplifies: "From a throwaway run of the name-resolution lab after its tasks; resolved's cache is emptied first, and the reply's other sections are left out."
scene:
  type: ladder
  from: "hostnet-config-name-resolution, srv1: getent hosts ns1, tcpdump port 53 on eth1 (throwaway run)"
  parties: [{app: "program: getent"}, {nss: C library (NSS)}, {hosts: /etc/hosts}, {resolved: systemd-resolved}, {ns1: "ns1, DNS server"}]
simulate:
  - caption: "getent asks the C library for ns1. The library's name service switch reads the hosts: line: files resolve [!UNAVAIL=return] dns. Sources are tried left to right."
    send: [{from: app, to: nss, label: "hosts: ns1?"}]
    mark: {nss: "files, resolve, dns"}
  - caption: "files first: /etc/hosts. It has no line naming ns1 (grep -c ns1 counts 0), so the library goes on to the next source."
    send: [{from: nss, to: hosts, label: "ns1?"}, {from: hosts, to: nss, label: "no line for ns1"}]
  - caption: "resolve: the library asks systemd-resolved, the local resolver. getent hosts asks for an IPv6 address first."
    send: [{from: nss, to: resolved, label: "ns1, IPv6?"}]
  - caption: "ns1 has no dot, so resolved adds eth1's search domain, lab.example, and asks eth1's DNS server over UDP port 53 for an AAAA record (an IPv6 address)."
    send: [{from: resolved, to: ns1, label: "AAAA? ns1.lab.example", pdu: {proto: DNS query, ID: "37653", Question: AAAA ns1.lab.example, Destination: "192.168.2.10:53"}}]
  - caption: "ns1 answers from its own zone (the * in tcpdump's line marks an authoritative answer): one record, 2001:db8:2::10. resolved keeps it in its cache."
    send: [{from: ns1, to: resolved, label: "AAAA 2001:db8:2::10", pdu: {proto: DNS response, ID: "37653", Answers: "1", Record: AAAA 2001:db8:2::10, Authoritative: "yes"}}]
  - caption: "The answer goes back to getent, which prints 2001:db8:2::10  ns1.lab.example. [!UNAVAIL=return] stops the search here: the dns source is never tried."
    send: [{from: resolved, to: nss, label: "2001:db8:2::10"}, {from: nss, to: app, label: "2001:db8:2::10 ns1.lab.example"}]
    mark: {app: {text: "answered by resolve", tone: ok}}
```

**`resolv.conf` has two lives.** When systemd-resolved is in charge, `/etc/resolv.conf` is normally a link to `/run/systemd/resolve/stub-resolv.conf`. That file lists one server, `127.0.0.53`, which is systemd-resolved's own listener on the loopback interface (systemd-resolved(8), "/etc/resolv.conf handling").

Programs that read `/etc/resolv.conf` and send DNS packets themselves end up at resolved too, so everything shares one configuration. On a host without resolved, the file lists the real DNS servers directly. Because `/etc/resolv.conf` only shows where DNS packets go first, you use two different commands to see the full picture:

```console
cat /etc/resolv.conf
resolvectl status
```

- `cat /etc/resolv.conf` — prints the file so you can see where local DNS queries are sent first (`127.0.0.53` when systemd-resolved is active, or the upstream servers directly when it is not).
- `resolvectl status` — asks systemd-resolved to list the real upstream DNS servers and search domains configured for each network link.

You run both commands in `hostnet-config-name-resolution`.

Why such a detour through a local address? The old file format is the limit. It can only list servers for the whole machine, and has no way to say "ask this server for names on the VPN, and that one for the rest". Programs that read the file themselves would miss that. Pointing them at a listener on the host brings them back to the one service that does know ([systemd-resolved(8), "/etc/resolv.conf"](https://www.freedesktop.org/software/systemd/man/latest/systemd-resolved.service.html)). The cost is that the file no longer tells you which server really answers. That is why you need the second command.

**Two tools, two paths.** To test name resolution the same way everyday programs do, use `getent`:

```console
getent hosts NAME
```

- `getent` — queries the system's NSS databases through the C library, following `/etc/nsswitch.conf` in order.
- `hosts` — selects the `hosts:` database (host names to addresses).
- `NAME` — the host name to look up (for example, `ns1` or `backup`).

By contrast, `dig` (for example, `dig backup`) and `nslookup` build DNS packets themselves and send them straight to the server in `/etc/resolv.conf`. They skip `/etc/hosts` and NSS entirely. When `getent` and `dig` disagree, the difference tells you which source is wrong, as you prove in `hostnet-config-name-resolution`.

**The host's own name.** `/etc/hostname` holds the **static** host name that systemd sets at boot (hostname(5)). The `hostnamectl` tool changes that static name (hostnamectl(1)).

It also tracks two other names: a **transient** name (set by a Dynamic Host Configuration Protocol (DHCP) lease or the container runtime) and a **pretty** name meant for people to read. Debian also puts the host's name in `/etc/hosts` on the line `127.0.1.1`, so the machine can always resolve itself even without a network (Debian Reference, §5.1.1).

```quiz
question: "/etc/hosts on srv1 says 10.30.0.1 backup, but DNS says backup is 10.30.0.99. What does ping backup use, and what does dig backup print?"
choices:
  - text: "ping uses 10.30.0.1; dig prints 10.30.0.99"
    correct: true
    why: "ping asks the C library, which reads files first; dig asks the DNS server directly and never reads /etc/hosts."
  - text: "Both use 10.30.0.99, because DNS is authoritative"
    why: "The order in nsswitch.conf decides, and files comes first. DNS being 'authoritative' means nothing to the library."
  - text: "Both use 10.30.0.1, because /etc/hosts overrides DNS for every tool"
    why: "Only for tools that go through NSS. dig builds its own DNS query."
```

## Why the clock is part of the network

A server's clock decides more than the time in its prompt. Log lines from five servers can only be put in order if their clocks agree. A Transport Layer Security (TLS) certificate is valid only between two dates, so a clock that is a year off makes every certificate look expired or not yet valid.

Kerberos, the login system behind Active Directory, refuses tickets when a client's clock differs by more than its allowed difference (**skew**), five minutes by default (krb5.conf, `clockskew`).

The **Network Time Protocol (NTP)** keeps clocks together (Request for Comments (RFC) 5905, §8). A client asks a server for the time and records four timestamps: when it sent the request, when the server received it, when the server answered, and when the answer arrived.

From those four numbers, the client calculates both the **offset** (how far its clock is from the server's) and the round-trip delay. Separating the two keeps a slow network from looking like a wrong clock. Servers are ranked by **stratum**: stratum 1 has a reference clock attached, stratum 2 syncs from a stratum 1 server, and so on.

**Why four timestamps?** The puzzle NTP has to solve is a familiar one: a letter that says "it is noon" is wrong by the time it arrives, and you can't tell by how much. The four timestamps are the answer, because the round trip can be measured on one clock.

**Why not a reliable connection?** NTP sends single datagrams over the User Datagram Protocol (UDP). You might expect something this important to use the Transmission Control Protocol (TCP), which resends what gets lost. For time, that would hurt. Retries would increase the delay value and other errors, so it is better to lose a message and ask again ([RFC 5905 §1](https://www.rfc-editor.org/rfc/rfc5905.html#section-1); §7.3 states that NTP packets are UDP datagrams).

**What it can't see.** The arithmetic assumes that both directions take equally long. If the way there is slower than the way back, half of the difference ends up in the offset; put two unequal delays into the formula and you can watch it happen. The four timestamps of one exchange can't reveal it.

<details class="deeper"><summary>Going deeper: who built NTP and chrony</summary>

David L. Mills of the University of Delaware designed NTP. Version 0 was running in 1985, and its way of working out offset and delay carried on into version 4 ([Wikipedia, "Network Time Protocol"](https://en.wikipedia.org/wiki/Network_Time_Protocol)). The original author of chrony is Richard Curnow ([Wikipedia, "chrony"](https://en.wikipedia.org/wiki/Chrony)).

</details>

```show
title: "One NTP exchange between srv1 and ns1"
text: "Step through one request and its reply, with the four timestamps a client needs."
simplifies: "From a throwaway run of the time lab; T1 and T4 are tcpdump's capture times on srv1, which stand in for chronyd's own. chronyd sends several requests and filters them."
scene:
  type: ladder
  from: "hostnet-config-time, srv1: chronyc burst 1/1, tcpdump -v udp port 123 on eth1 (throwaway run)"
  parties: [{srv1: "srv1 (chronyd)"}, {ns1: "ns1 (NTP server)"}]
simulate:
  - caption: "srv1 sends a request to ns1 on UDP port 123 and notes T1, the moment it leaves on its own clock: 04:26:26.651117 UTC. The packet's own Transmit field holds 1878954867.7, which decodes as a date in 1959: it is not srv1's clock."
    send: [{from: srv1, to: ns1, label: "NTPv4 Client request", time: "26.651117", pdu: {proto: NTPv4 Client, Destination: "192.168.2.10:123", Transmit: "1878954867.717862804", Poll: 6 (64 s)}}]
    mark: {srv1: "T1 = 26.651117"}
  - caption: "ns1 notes T2 when the request arrives, 26.651431921, and T3 when its reply leaves, 26.653092086, on its own clock. It copies srv1's Transmit value into Originator, so srv1 can match the reply to its request."
    send: [{from: ns1, to: srv1, label: "NTPv4 Server reply, stratum 10", time: "26.653092", pdu: {proto: NTPv4 Server, Stratum: "10", Originator: "1878954867.717862804", Receive (T2): "26.651431921", Transmit (T3): "26.653092086"}, new: [Receive (T2), Transmit (T3)]}]
    mark: {ns1: "T2, T3 in the reply"}
  - caption: "srv1 notes T4 when the reply arrives: 26.653162. The round trip less ns1's own time is the delay: (T4 − T1) − (T3 − T2) = 0.000385 s. Half the difference of the two one-way gaps is the offset: ((T2 − T1) + (T3 − T4)) / 2 = 0.000123 s, so srv1 is about 0.1 ms behind ns1."
    mark: {srv1: {text: "offset 0.123 ms", tone: ok}}
  - caption: "chronyc tracking agrees: srv1 now follows ns1 at stratum 11, with its clock 0.000109 seconds slow of NTP time."
    mark: {srv1: {text: "stratum 11", tone: ok}}
```

On the hosts in this module, the NTP client is **chrony**: `chronyd` is the background service and `chronyc` is its control tool (chronyc(1)). To inspect the system's clock, time zone and NTP status in one place, Linux provides `timedatectl` (timedatectl(1)). You use both `chronyc` and `timedatectl` in `hostnet-config-time`. The **time zone** only changes how the time is displayed. Underneath, the kernel's clock always counts Coordinated Universal Time (UTC), and a time zone is simply a rule for converting UTC into local time.

Why chrony, when NTP has a reference program of its own? chrony is described by its project as performing usefully when access to the time reference is intermittent, where ntpd needs regular polling, and as performing well on a congested network. Its project also says that it can adjust the clock rate over a larger range, so it works on machines with a broken or unstable clock, such as some virtual machines ([chrony, "Comparison of NTP implementations"](https://chrony-project.org/comparison.html)). That is the project's own comparison, so read it as such.

One detail is special to PYITE. Every lab container shares the virtual machine's kernel, and therefore its single clock. If chrony steered that clock, it would shift the time for every lab at once. So this module runs `chronyd` with the `-x` option, which lets it measure and serve time without ever adjusting the kernel clock (chronyd(8)). It still reports everything a real client sees.

```quiz
question: "Two servers' logs disagree by 40 seconds about when a failure happened. What does that suggest?"
choices:
  - text: "At least one clock is off; NTP on both servers would correct the difference"
    correct: true
    why: "NTP measures and corrects exactly this kind of offset, so a 40-second gap points to a clock that isn't being synchronized."
  - text: "The servers are in different time zones"
    why: "Time zones change the display by whole hours, half hours or, in a few places, 45 minutes, not 40 seconds; and logs can be compared in UTC."
  - text: "The network delay between them was 40 seconds"
    why: "NTP measures the delay separately from the offset precisely so that delay doesn't show up as clock error."
```

## Filters, translators and proxies on the host

Once a host has addresses, names and accurate time, the next question is what traffic may reach it. The kernel's **netfilter** framework runs packet filters at fixed **hooks** — checkpoints along a packet's path through the kernel (the nftables wiki, "Netfilter hooks"). Three hooks matter most here: `input` for packets addressed to the host, `forward` for packets passing through it, and `output` for packets the host sends.

**Why hooks?** Linux had firewalls before netfilter, but each one changed the kernel's networking code to get at the packets, because there was no general place to stand ([Wikipedia, "Netfilter"](https://en.wikipedia.org/wiki/Netfilter)). Netfilter's idea is to separate the checkpoints from the guards. The kernel offers fixed points along the path, and any tool can attach its rules there. In this lesson's reading, that separation is why a new rule language could arrive later without the path itself changing.

**nftables** is the toolset that writes rules for those hooks, using the `nft` tool. **firewalld** sits on top of nftables on RHEL and Fedora. Instead of raw hook rules, firewalld groups interfaces and source addresses into **zones**, which are named trust levels (firewalld.zones(5)). The `security-firewalls` module takes packet filtering apart in depth; this module focuses on writing a host's own rules and keeping them across reboots.

nftables is that later arrival. Before it, IPv4, IPv6, the Address Resolution Protocol (ARP) and bridges each had a separate tool with its own copy of similar code. nftables is one replacement for all four. It can also swap a whole set of rules in one step ([Wikipedia, "nftables"](https://en.wikipedia.org/wiki/Nftables)). That matters more than it sounds: there is no moment when half of the old rules and half of the new ones are active.

firewalld repeats this lesson's main theme. It keeps a **runtime** configuration, active now, and a **permanent** one, loaded at boot, and it doesn't copy the first to the second by itself. So you can try a rule, and a reload brings back the stored (permanent) setup if it was a mistake; the page notes that zone bindings changed at runtime are restored after a reload ([firewalld, "Runtime versus Permanent"](https://firewalld.org/documentation/configuration/runtime-versus-permanent.html)). The price is the familiar one: a rule you tested and forgot to store is gone after the restart.

The same netfilter hooks can also rewrite addresses. **Network Address Translation (NAT)** lets a whole Local Area Network (LAN) share one public address (masquerade). It can also forward a public port to a private server (destination NAT), just as `services-nat` showed on routers.

NAT was meant as a stopgap while the Internet was running out of addresses. Its great advantage is that it needs no change to hosts or other routers. The cost is that an address no longer means the same thing from end to end, and the translator has to remember every conversation ([RFC 1631](https://www.rfc-editor.org/rfc/rfc1631.html)). You see that cost when a service behind NAT can't be reached from outside until someone adds a rule for it.

A **reverse proxy** goes one step further. It terminates the client's connection itself and opens a separate connection to a backend server. Because it sees the full request, it can pick a backend per request and tell that backend who the client was. It has to tell, because the backend's own connection comes from the proxy. If nobody sets that up, every line in the backend's log shows the proxy's address.

<details class="deeper"><summary>Going deeper: where netfilter, nftables and NAT came from</summary>

Rusty Russell, who wrote the earlier firewall ipchains, started the netfilter project in 1998, and it was merged into the kernel in August 1999 ([Wikipedia, "Netfilter"](https://en.wikipedia.org/wiki/Netfilter)). Patrick McHardy presented nftables in 2008, and it reached the kernel with Linux 3.13 in January 2014 ([Wikipedia, "nftables"](https://en.wikipedia.org/wiki/Nftables)). K. Egevang and P. Francis proposed NAT in 1994, letting private networks reuse the same addresses until a larger address format was ready ([RFC 1631](https://www.rfc-editor.org/rfc/rfc1631.html)).

</details>

## This module's labs, and the certifications

| Lab | What you do |
|---|---|
| `hostnet-config-networkmanager` | store srv1's addresses and routes as NetworkManager profiles |
| `hostnet-config-netplan-networkd` | describe the same network in netplan, hand it to systemd-networkd |
| `hostnet-config-name-resolution` | name the cloned server, give it DNS, follow a lookup |
| `hostnet-config-bonds-bridges` | two ports as one bond, a bridge for virtual machines on top |
| `hostnet-config-time` | chrony as a client of ns1, the time zone |
| `hostnet-firewall-nftables` | srv1's input chain in `/etc/nftables.conf` |
| `hostnet-firewall-firewalld` | the same on AlmaLinux with firewalld zones |
| `hostnet-firewall-ufw` | srv1 handed from nftables.service to ufw, SSH from the LAN only and rate-limited |
| `hostnet-firewall-forwarding-nat` | a Debian gateway that forwards, masquerades and forwards a port |
| `hostnet-firewall-reverse-proxy` | nginx in front of two web servers |
| `hostnet-monitoring` | what a host's own counters say about its traffic |
| `hostnet-troubleshooting` | tickets on a host that lost its network |

The order follows the topics of three Linux certifications:

- **Linux Professional Institute (LPI) LPIC-1 exam 102:** objectives 108.1 (system time) and 109.1–109.4 (networking fundamentals, persistent configuration, troubleshooting, client-side DNS).
- **Red Hat Certified System Administrator (RHCSA):** "manage basic networking" and time service clients.
- **Linux Foundation Certified System Administrator (LFCS):** the "Networking" domain.

PYITE teaches the underlying topics, not exam answers.

## Summary

- The kernel holds the configuration that is active now, and files on disk hold what comes back after a reboot. A change made with the ip command lasts only until the next boot.
- A network manager stores the plan in files and sends it to the kernel at boot. Debian without a desktop uses ifupdown, Red Hat Enterprise Linux uses NetworkManager, and Ubuntu Server uses netplan with systemd-networkd underneath.
- netplan only translates its YAML files into another manager's files. It never configures an interface itself.
- Each interface should have exactly one manager, because two managers undo each other's work.
- Programs find addresses through the C library, which tries its sources in the order set by the Name Service Switch file. dig asks a DNS server directly, so the two can disagree.
- NTP uses four timestamps to separate a wrong clock from a slow network. A time zone changes only how the time is displayed.
- Netfilter's input, forward and output hooks are the points where rules see a host's packets. NAT rewrites addresses there, while a reverse proxy ends the client's connection and opens its own to a backend.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Netlink | The kernel's messaging channel for network configuration | The kernel holds the configuration, the files hold the plan |
| Network manager | The program that stores network settings in files and sends them to the kernel at boot | The kernel holds the configuration, the files hold the plan |
| Connection profile | NetworkManager's stored set of interface, addresses and routes | Four managers, one per system |
| Renderer | The manager whose files netplan writes: systemd-networkd or NetworkManager | Four managers, one per system |
| Resolver | The C library function that programs call to turn a name into an address | How a name becomes an address |
| Name Service Switch (NSS) | The file and library mechanism that set the order of lookup sources | How a name becomes an address |
| Offset | How far a client's clock is from the server's | Why the clock is part of the network |
| Stratum | An NTP server's rank; stratum 1 has a reference clock attached | Why the clock is part of the network |
| Hook | A fixed checkpoint along a packet's path through the kernel, where rules can run | Filters, translators and proxies on the host |
| Zone | firewalld's named trust level for interfaces and source addresses | Filters, translators and proxies on the host |
| Reverse proxy | A server that ends the client's connection and opens a separate one to a backend | Filters, translators and proxies on the host |

## Check your understanding

1. A colleague added an address to a server with `ip addr add`, and the address disappeared after a reboot. Explain why, and what they should have done instead.

   <details class="deeper"><summary>Answer</summary>

   `ip` changes only the running kernel, which starts empty at boot. The address had to go into the files of
   the host's network manager too: a NetworkManager profile, a netplan file, a `.network` file or
   `/etc/network/interfaces`, depending on the system.

   </details>

2. Why can't NetworkManager and systemd-networkd both manage `eth1`?

   <details class="deeper"><summary>Answer</summary>

   Each one believes it owns the interface and removes or rewrites configuration it didn't make, so they undo
   each other. One manager per interface; tell the other to leave it alone or stop it.

   </details>

3. `getent hosts web` prints an address, but `dig web` finds nothing. Where would you look first?

   <details class="deeper"><summary>Answer</summary>

   `getent` follows `/etc/nsswitch.conf`, which reads `/etc/hosts` before DNS; `dig` asks DNS only. The name is
   most likely in `/etc/hosts` (or synthesized by systemd-resolved), not in DNS.

   </details>

4. What is the difference between changing the time zone and fixing the clock?

   <details class="deeper"><summary>Answer</summary>

   The kernel's clock counts UTC; a time zone is only a rule for showing it. Setting the zone changes no
   timestamps; fixing the clock (with NTP) changes the time itself.

   </details>

## Where you'll see this

- `hostnet-config-networkmanager`, `hostnet-config-netplan-networkd`: running state against stored profiles, one
  manager per interface.
- `hostnet-config-name-resolution`: `nsswitch.conf`, `/etc/hosts`, systemd-resolved, `getent` against `dig`.
- `hostnet-config-time`: chrony, offset and stratum, `timedatectl`.
- `hostnet-firewall-nftables`, `hostnet-firewall-firewalld`, `hostnet-firewall-ufw`,
  `hostnet-firewall-forwarding-nat`, `hostnet-firewall-reverse-proxy`: the hooks, zones, ufw, NAT and the proxy.
- `hostnet-troubleshooting`: all of it, when something stops working.

## Reference

- P. Mockapetris, ["Domain Names - Concepts and Facilities"](https://www.rfc-editor.org/rfc/rfc1034.html), RFC 1034, November 1987: HOSTS.TXT kept by the NIC and fetched by FTP, bandwidth proportional to the square of the number of hosts, the load on the NIC host, local changes waiting for the NIC (section 2.1, The history of domain names)
- [rtnetlink(7)](https://man7.org/linux/man-pages/man7/rtnetlink.7.html): Netlink messages for links, addresses and routes (the kernel holds the configuration)
- [interfaces(5), ifupdown](https://manpages.debian.org/trixie/ifupdown/interfaces.5.en.html): `/etc/network/interfaces` stanzas, `ifup` (Four managers); its author (Introduction)
- [Debian Reference, chapter 5, Network setup](https://www.debian.org/doc/manuals/debian-reference/ch05.en.html): ifupdown as Debian's standardized tool, the desktop managers not for servers, systemd-networkd as an option, NetworkManager on desktops (Four managers; Introduction)
- [nm-settings-keyfile(5)](https://networkmanager.dev/docs/api/latest/nm-settings-keyfile.html): the keyfile format and its directories in `/etc` and `/run` (Four managers)
- [systemd.network(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.network.html) and [systemd.netdev(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.netdev.html): networkd's files (Four managers)
- [netplan documentation, netplan generate](https://netplan.readthedocs.io/en/stable/netplan-generate/): renderers and what `generate` does; that networkd's files land in `/run/systemd/network/` was measured on `srv1` (Four managers)
- [nsswitch.conf(5)](https://man7.org/linux/man-pages/man5/nsswitch.conf.5.html): sources, their order and `[!UNAVAIL=return]` (How a name becomes an address)
- [hosts(5)](https://man7.org/linux/man-pages/man5/hosts.5.html) and [resolv.conf(5)](https://man7.org/linux/man-pages/man5/resolv.conf.5.html): the two files (How a name becomes an address)
- [systemd-resolved.service(8)](https://www.freedesktop.org/software/systemd/man/latest/systemd-resolved.service.html): the stub listener on 127.0.0.53, `/etc/resolv.conf` handling, synthesized names (How a name becomes an address)
- [nss-resolve(8)](https://www.freedesktop.org/software/systemd/man/latest/nss-resolve.html): the `resolve` source in `nsswitch.conf` (How a name becomes an address)
- [hostname(5)](https://www.freedesktop.org/software/systemd/man/latest/hostname.html) and [hostnamectl(1)](https://www.freedesktop.org/software/systemd/man/latest/hostnamectl.html): static, transient and pretty host names (The host's own name)
- [Debian Reference, §5.1.1 The hostname resolution](https://www.debian.org/doc/manuals/debian-reference/ch05.en.html#_the_hostname_resolution): the `127.0.1.1` line (The host's own name)
- [RFC 5905 §8](https://www.rfc-editor.org/rfc/rfc5905.html#section-8): the four timestamps, offset and delay (Why the clock is part of the network)
- [MIT Kerberos, krb5.conf](https://web.mit.edu/kerberos/krb5-latest/doc/admin/conf_files/krb5_conf.html): `clockskew`, 300 seconds by default (Why the clock is part of the network)
- [chronyd(8)](https://chrony-project.org/doc/4.6/chronyd.html): `-x`, measure without steering the clock (Why the clock is part of the network)
- [timedatectl(1)](https://www.freedesktop.org/software/systemd/man/latest/timedatectl.html): clock, time zone and NTP status (Why the clock is part of the network)
- [nft(8)](https://www.netfilter.org/projects/nftables/manpage.html): the hooks `input`, `forward`, `output` (Filters, translators and proxies)
- [firewalld.zones(5)](https://firewalld.org/documentation/man-pages/firewalld.zones.html): zones as trust levels (Filters, translators and proxies)
- [LPI, LPIC-1 objectives version 5.0](https://wiki.lpi.org/wiki/LPIC-1_Objectives_V5.0), [Red Hat RHCSA EX200](https://www.redhat.com/en/services/training/ex200-red-hat-certified-system-administrator-rhcsa-exam), [Linux Foundation LFCS](https://training.linuxfoundation.org/certification/linux-foundation-certified-sysadmin-lfcs/): the certifications (This module's labs)
- [Introduction to Netlink](https://docs.kernel.org/userspace-api/netlink/intro.html), Linux kernel documentation: a replacement for ioctl that is easy to extend, and how the protocol grew (The kernel holds the configuration)
- [Netlink](https://en.wikipedia.org/wiki/Netlink) and [iproute2](https://en.wikipedia.org/wiki/Iproute2), Wikipedia: Alexey Kuznetsov's part in both (Introduction)
- ["NetworkManager 0.3.1"](https://mail.gnome.org/archives/gnome-announce-list/2004-October/msg00045.html), gnome-announce-list, October 19, 2004: an early public release and its purpose (Introduction)
- [NetworkManager(8)](https://networkmanager.dev/docs/api/latest/NetworkManager.html), networkmanager.dev: its stated aim, connecting devices by default (Four managers)
- ["From ifcfg to keyfiles: modernizing NetworkManager configuration in Fedora Linux 36"](https://fedoramagazine.org/converting-networkmanager-from-ifcfg-to-keyfiles/), Fedora Magazine: why the keyfile replaced ifcfg files (Four managers, Going deeper)
- ["systemd-networkd"](https://www.linux-magazine.com/Issues/2014/166/systemd-networkd), Linux Magazine, issue 166, 2014: Tom Gundersen's addition to systemd (Introduction)
- [systemd](https://en.wikipedia.org/wiki/Systemd), Wikipedia: what networkd's first version supported (Introduction)
- [Netplan design](https://netplan.io/design), netplan.io: one file format for all installers, no persistent generated configuration (Four managers)
- [GNU C Library manual, "Name Service Switch"](https://sourceware.org/glibc/manual/latest/html_node/Name-Service-Switch.html): the fixed search order before it, and its origin in Solaris 2 (How a name becomes an address, and its Going deeper)
- [RFC 1034 §2.2](https://www.rfc-editor.org/rfc/rfc1034.html#section-2.2): DNS design goals, caching, the source of the data controls the trade-off (How a name becomes an address)
- [Network Time Protocol](https://en.wikipedia.org/wiki/Network_Time_Protocol), Wikipedia: David L. Mills, the 1985 version (Why the clock is part of the network, Going deeper)
- [RFC 5905 §1](https://www.rfc-editor.org/rfc/rfc5905.html#section-1): why reliable delivery makes time messages worse (Why the clock is part of the network)
- [chrony](https://en.wikipedia.org/wiki/Chrony), Wikipedia: Richard Curnow, confirmed by the [Linux Foundation, 2017](https://www.linuxfoundation.org/blog/cii-audit-identifies-secure-ntp-implementation/) (Why the clock is part of the network, Going deeper)
- ["Comparison of NTP implementations"](https://chrony-project.org/comparison.html), chrony project: what chrony says it does better (Why the clock is part of the network)
- [Netfilter](https://en.wikipedia.org/wiki/Netfilter) and [nftables](https://en.wikipedia.org/wiki/Nftables), Wikipedia: Rusty Russell and ipchains, Patrick McHardy, dates, rule sets replaced in one step (Filters, translators and proxies, and its Going deeper)
- ["Runtime versus Permanent"](https://firewalld.org/documentation/configuration/runtime-versus-permanent.html), firewalld documentation: the two configurations (Filters, translators and proxies)
- K. Egevang, P. Francis, ["The IP Network Address Translator (NAT)"](https://www.rfc-editor.org/rfc/rfc1631.html), RFC 1631, May 1994: a short-term answer to address depletion, its advantage and its cost (Filters, translators and proxies)
- [RHEL 9, "Configuring and managing networking"](https://docs.redhat.com/en/documentation/red_hat_enterprise_linux/9/html-single/configuring_and_managing_networking/index), Red Hat: NetworkManager manages a host's connections by default (Introduction)
- ["About Netplan"](https://documentation.ubuntu.com/server/explanation/networking/about-netplan/), Ubuntu Server documentation: network configuration on Ubuntu is handled through netplan (Introduction)
