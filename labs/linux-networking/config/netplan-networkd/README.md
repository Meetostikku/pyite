# netplan and systemd-networkd

## Introduction

**What they are.** Two programs share this lab. **systemd-networkd** is systemd's network manager: it reads
small text files and configures the interfaces they match. **netplan** is a translator: you describe the network
once in YAML Ain't Markup Language (YAML), and it writes the files of the manager that does the work.
`hostnet-primer` tells why a host needs a manager at all, and `hostnet-config-networkmanager` stored `srv1`'s
network in NetworkManager profiles. This lab describes the same network the Ubuntu way.

**The problem netplan solves.** Ubuntu had ended up with two network stacks. On desktops it kept NetworkManager, for
its integration with the user interface. On servers it chose systemd-networkd, for reasons that included its
active community and its place inside systemd. Each has its own file format in its own location. netplan is the
layer on top, so that an administrator learns one format for both
([Canonical blog, 2023](https://canonical.com/blog/a-declarative-approach-to-linux-networking-with-netplan)).

Lukas Märdian of Canonical opens his article on netplan by saying that "Linux networking can be confusing due to
the wide range of technology stacks and tools in use"
([Canonical blog, 2023](https://canonical.com/blog/a-declarative-approach-to-linux-networking-with-netplan)).

**Where they came from.** networkd joined the systemd project in release 209
([systemd release notes](https://raw.githubusercontent.com/systemd/systemd/main/NEWS)). It is the work of the
Norwegian developer Tom Gundersen
([Linux Magazine, 2014](https://www.linux-magazine.com/Issues/2014/166/systemd-networkd)).

Martin Pitt registered the plan for netplan in June 2016. All of Ubuntu's installers would write one kind
of YAML file, and a renderer would hand each device to a manager
([Ubuntu blueprint, 2016](https://blueprints.launchpad.net/ubuntu/+spec/foundations-y-network-yaml)). Mathieu
Trudel-Lapierre announced it as the default for Ubuntu 17.10 a year later, in place of the older ifupdown
([announcement, 2017](https://lists.ubuntu.com/archives/ubuntu-devel-announce/2017-June/001215.html)). Today,
network configuration on Ubuntu is handled through netplan
([Ubuntu Server documentation, "About Netplan"](https://documentation.ubuntu.com/server/explanation/networking/about-netplan/)).

**Where this lab fits.** This is the second lab of the series on persistent network configuration, after
`hostnet-config-networkmanager`. You describe `srv1` in netplan, then hand it from NetworkManager to networkd.
`hostnet-config-name-resolution` extends the same netplan file with name servers, and `hostnet-config-bonds-bridges`
adds a second file for a bond and a bridge.

## Before you start

- `hostnet-config-networkmanager`: NetworkManager's stored profiles, static routes and route metrics. This lab
  replaces its two profiles, `lan` and `backend`.
- `hostnet-primer`: the kernel holds the running configuration, files hold the plan, and each interface has one
  manager.
- The Linux systemd module: what a service is, and what it means to start, stop or enable one.

## Scenario

`srv1` now keeps its network in NetworkManager profiles. The rest of the company's servers run Ubuntu. There,
the network is described in netplan and run by systemd-networkd, and the operations team wants one way of doing
it. In this lab you:

1. describe `srv1`'s two networks in a netplan file, and read what netplan makes of it;
2. hand both interfaces from NetworkManager to systemd-networkd, without `srv1` losing a route on the way.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (Debian 13, systemd) | the server you configure | `eth1` `192.168.1.10/24`, `2001:db8:1::10/64`; `eth2` `192.168.3.10/24`, route to `10.30.0.0/24` via `192.168.3.1` |
| `r1` | FRRouting (FRR) | the site router | `eth1` `192.168.1.1/24`, `2001:db8:1::1/64` |
| `ns1` | Linux (Debian 13) | the site's Domain Name System (DNS) and time server | `eth1` `192.168.2.10/24`, `2001:db8:2::10/64` |
| `r2` | FRR | the backup site's router | `eth1` `192.168.3.1/24`; `10.30.0.1` |

> **What's real here.** `srv1` stays a Debian server: it plays one of the Ubuntu servers, but netplan and
> systemd-networkd are the same programs, installed on it. It is a Linux container on the lab's virtual
> machine, sharing that machine's kernel, so it never reboots in this lab. Where the text says "at the next
> boot", it describes a real server, where `/run` is emptied and netplan writes its output again.
>
> Everything you run is real: the files, the services, the routes and the pings. `r1` and `r2` are FRR routers
> playing the site's routers, and `eth0` is the lab's own management link, which no manager touches.

## Concepts for this lab

### systemd-networkd and its files

**systemd-networkd** is systemd's network manager. It runs no dialogs and keeps no profiles of its own. It
reads `.network` files, each a small text file of sections (systemd.network(5)):

- `[Match]` picks the interfaces the file is for: by name, by Media Access Control (MAC) address, or by driver.
- `[Network]` says what to give them: addresses, DNS servers.
- `[Route]` describes one route; a file has one such section per route.

networkd looks for these files in three folders: `/etc/systemd/network/`, `/run/systemd/network/` and
`/usr/lib/systemd/network/`. A file in `/etc` overrides a file of the same name in the others. An interface
that no file matches is left **unmanaged**: networkd doesn't touch it.

networkd's aim was to let systemd manage network configuration too
([Linux Magazine, 2014](https://www.linux-magazine.com/Issues/2014/166/systemd-networkd)). That explains its
character, in this lesson's reading: it behaves like a system service, with plain files in, configured links out
and nobody at the screen.

**Why three folders?** The manual calls /usr/lib/systemd/network a system directory, /run/systemd/network the
volatile runtime directory and /etc/systemd/network the local administration directory
([systemd.network(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.network.html)). It gives no
reason for the split. This lesson's reading is that each folder has a different owner: the distribution, a program
at runtime, you. Since a same-named file in /etc wins, you can overrule a shipped file without editing it, and a
package update has nothing of yours to overwrite.

One rule surprises people. If several files match an interface, networkd doesn't combine them. The first match,
in alphanumeric order of the file names, is applied, and the rest are ignored. The files from all three folders
are sorted together (same manual page). So the number at the front of a file name is not decoration: it decides
who wins.

`networkctl` is networkd's command (networkctl(1)):

- `networkctl` lists the links;
- `networkctl status eth1` shows one link in detail;
- `networkctl reload` rereads the files.

### netplan: one description, two renderers

**netplan** is a translator, not a manager. You write the network once in YAML,
and netplan writes the files of the manager that will do the work. That manager is called the **renderer**:
either `networkd` or `NetworkManager`.

A layer has a cost, as every translation does (the Introduction tells why netplan exists). When something goes wrong, there are now two places to look: the
YAML you wrote, and the files that came out. That is why Task 1 has you read both.

netplan reads YAML files from `/etc/netplan/` (and `/run/netplan/`, `/lib/netplan/`) and merges them in name
order. `netplan generate` writes the renderer's files. For networkd they go into `/run/systemd/network/`, with
names starting `10-netplan-`, as `ls /run/systemd/network` shows in Task 1.

Because the files are in `/run`, they are written again from the YAML at every boot. So the YAML is the
configuration, and the generated files are only output. Never edit them.

Throwing the output away at every boot is deliberate. netplan's 2016 plan asks for no lasting generated
configuration, "only original YAML config". It gives the reason too: as the generated configuration is ephemeral,
the design keeps the flexibility to change backends or policy later
([Ubuntu blueprint, 2016](https://blueprints.launchpad.net/ubuntu/+spec/foundations-y-network-yaml)). This
lesson adds a further reading: if the output were kept, YAML and output could drift apart, and nobody would know
which one to believe.

| Command | What it does |
|---|---|
| `netplan generate` | validate the YAML and write the renderer's files |
| `netplan apply` | generate, then make the renderer apply them now |
| `netplan try` | apply, then roll back after 120 seconds unless you press Enter to confirm |
| `netplan get` | print the merged configuration |

netplan's YAML has a fixed shape (netplan documentation, "YAML configuration"):

- `network:` at the top;
- `version: 2`;
- an optional `renderer:`;
- then one map per kind of device (`ethernets:`, `bonds:`, `bridges:`, …), each keyed by an interface name.

## Part 1 — Describing srv1 in netplan

### The idea

A netplan file says what the network should be, not how to get there. The addresses and routes you gave
NetworkManager's profiles go in as YAML lists. netplan decides which `[Route]` sections and `Gateway=` lines that
takes.

This style is called **declarative**. A script is a list of steps, and its result depends on where you started:
run it twice, and the second run may fail because the address already exists. A declaration is a description of
the finished state, like a floor plan rather than a builder's diary. You can read it, compare two versions of it
or copy it to another server without working through any steps in your head. When netplan became Ubuntu's
default, its announcement put this first: a "fully declarative syntax to describe how you want your network to
look" ([announcement, 2017](https://lists.ubuntu.com/archives/ubuntu-devel-announce/2017-June/001215.html)).

What you give up is control over the steps. You say where you want to end up, and the manager chooses the way
there. Part 2 is about one moment when the way there matters.

In YAML, indentation is the grammar. Use two spaces per level, never tabs. A value that YAML could read as
something else is safest in quotes: an IPv6 address has colons, and a colon means "key: value" in YAML.

```show
title: "From YAML to .network files"
text: "Step through Task 1: netplan generate turns srv1's YAML into one systemd-networkd file per interface."
simplifies: "Output from this lab's run; only eth1's file is printed, and eth2's is made the same way."
scene: {type: terminal, host: "root@srv1: ~", prompt: "#", from: "hostnet-config-netplan-networkd Task 1 on srv1 (this lab's run)"}
simulate:
  - caption: "netplan generate reads /etc/netplan/50-srv1.yaml and writes its translation under /run: one .network file for eth1 and one for eth2. The files belong to root and the systemd-network group, the user networkd runs as."
    run:
      cmd: "netplan generate; ls -l /run/systemd/network"
      out: |
        total 8
        -rw-r----- 1 root systemd-network 203 Dec 15 16:53 10-netplan-eth1.network
        -rw-r----- 1 root systemd-network 132 Dec 15 16:53 10-netplan-eth2.network
      hl: {"10-netplan-eth1.network": info, "10-netplan-eth2.network": info}
  - caption: "The [Match] section says which interface the file is for: the eth1: key of the YAML became Name=eth1."
    run:
      cmd: cat /run/systemd/network/10-netplan-eth1.network
      out: |
        [Match]
        Name=eth1
      hl: {"Name=eth1": ok}
  - caption: "Each address in the YAML list became an Address= line in [Network]. LinkLocalAddressing=ipv6 is netplan's own default: an fe80:: address, and no IPv4 link-local one."
    run:
      cmd: ""
      out: |

        [Network]
        LinkLocalAddressing=ipv6
        Address=192.168.1.10/24
        Address=2001:db8:1::10/64
      hl: {"Address=192.168.1.10/24": ok, "Address=2001:db8:1::10/64": ok}
  - caption: "Each route became a [Route] section. to: default is written as the all-zero prefix of its family, 0.0.0.0/0 or ::/0. Nothing has touched the interfaces yet: generate only writes files, and NetworkManager still runs eth1."
    run:
      cmd: ""
      out: |

        [Route]
        Destination=0.0.0.0/0
        Gateway=192.168.1.1

        [Route]
        Destination=::/0
        Gateway=2001:db8:1::1
      hl: {"Destination=0.0.0.0/0": ok, "Destination=::/0": ok}
```

**Task 1.** Write `/etc/netplan/50-srv1.yaml` with both interfaces, make it readable by root only, and
generate the networkd files:

```bash on:srv1
mkdir -p /etc/netplan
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
    eth2:
      addresses:
        - 192.168.3.10/24
      routes:
        - to: 10.30.0.0/24
          via: 192.168.3.1
EOF
chmod 600 /etc/netplan/50-srv1.yaml
netplan generate
ls -l /run/systemd/network
cat /run/systemd/network/10-netplan-eth1.network
```

**The shell lines.** `mkdir -p` creates the folder, and says nothing if it already exists. `cat > FILE <<'EOF'`
writes every line up to `EOF` into the file; the quotes around `EOF` stop the shell from changing anything
inside. `chmod 600` makes the file readable and writable by its owner, root, and no one else.

**The YAML.** Read it top down:

| Line | Meaning |
|---|---|
| `renderer: networkd` | write files for systemd-networkd |
| `ethernets:` → `eth1:` | settings for the Ethernet interface `eth1` |
| `addresses:` | a list (each item starts with `-`) of address/prefix pairs, IPv4 and IPv6 |
| `routes:` → `to: default`, `via: …` | one route per item: `to` is the destination, `default` means "everything", `via` is the next router |
| `eth2:` → `to: 10.30.0.0/24` | `eth2`'s one route, to the backup site through `r2` |

Then `netplan generate` translates, `ls -l` lists what it wrote, and `cat` shows `eth1`'s file.

```text
total 8
-rw-r----- 1 root systemd-network 203 Dec 15 16:53 10-netplan-eth1.network
-rw-r----- 1 root systemd-network 132 Dec 15 16:53 10-netplan-eth2.network
[Match]
Name=eth1

[Network]
LinkLocalAddressing=ipv6
Address=192.168.1.10/24
Address=2001:db8:1::10/64

[Route]
Destination=0.0.0.0/0
Gateway=192.168.1.1

[Route]
Destination=::/0
Gateway=2001:db8:1::1
```

**The listing.** Two files, one per interface, both named `10-netplan-…`. In each `ls -l` line, `-rw-r-----`
means root may read and write, the group `systemd-network` may read, and others get nothing. Then come the owner
(`root`), the group, the size in bytes, the time, and the name.

**The file.** `[Match] Name=eth1` ties it to `eth1`. `[Network]` holds both addresses. Each `to: default` became
its own `[Route]` section, with the destination written as the all-zero prefix of its family: `0.0.0.0/0` for
IPv4, `::/0` for IPv6.

Run `netplan generate` once before the `chmod` and it warns: "Permissions for /etc/netplan/50-srv1.yaml are too
open. Netplan configuration should NOT be accessible by others." A netplan file may hold Wi-Fi passwords, so
netplan wants it private, like NetworkManager's keyfiles.

### What happened

netplan first validated the YAML. A mistake in it would stop here, with the file, line and column. Then it
wrote one `.network` file per interface. Everything you wrote is there, under networkd's names:
`addresses` became `Address=`, `to` became `Destination=`, `via` became `Gateway=`.

One line you didn't write: `LinkLocalAddressing=ipv6`. That is netplan's default of giving each interface an
IPv6 link-local address, one that works only on its own wire.

Compare with the keyfile from the last lab: the same facts in a different format, and this time a format you
never edit by hand. Nothing on `srv1`'s interfaces changed yet; NetworkManager still runs them. `netplan get`
prints the merged YAML back, which is how you see what several files in `/etc/netplan` add up to.

Keeping generate and apply apart gives you a dry run. A typing mistake is caught while the old network is still
up, which is exactly when you want to hear about it. What the dry run can't tell you is whether a correct file
describes the right network: a gateway with one wrong digit is perfectly good YAML.

<details class="deeper"><summary>Going deeper: how several files are merged</summary>

netplan lets several files contribute to one network, so that an installer, a program and an administrator can
each have their own. That only works with fixed rules for a setting that appears twice. The manual gives one
rule per kind of value:

- a single value, such as a number or a name: the later file replaces the earlier one;
- a mapping, such as the settings of one interface: the two are combined, key by key;
- a list, such as addresses or routes: the later items are **added** to the earlier ones.

([netplan documentation, netplan generate](https://netplan.readthedocs.io/en/stable/netplan-generate/).) The
last rule catches people. Put a corrected address in a later file, and the interface gets both the old address
and the new one. To take something off a list, you have to edit the file that put it there.

</details>

```quiz
question: "You fix a gateway by editing /run/systemd/network/10-netplan-eth1.network and run networkctl reload. It works. What happens at the next boot?"
choices:
  - text: "The old gateway is back: netplan writes /run again from the YAML at every boot"
    correct: true
    why: "/run is emptied at boot and netplan generate rebuilds it from /etc/netplan; the YAML is the only lasting copy."
  - text: "The new gateway stays, because networkd saved the reloaded file"
    why: "networkd only reads its files; nothing copies /run back to /etc/netplan."
  - text: "netplan refuses to start because the file was changed"
    why: "netplan never checks the old output; it simply overwrites it."
```

## Part 2 — Handing srv1 from NetworkManager to networkd

### The idea

Two managers on one interface undo each other's work. networkd, for one, by default removes routes it didn't
configure, so the result depends on which ran last (networkd.conf(5)). It is like two people tidying the same
desk, each putting away what the other just laid out.

So the handover has three steps, in this order:

1. Stop and disable NetworkManager, so it won't start again at boot.
2. Enable and start systemd-networkd.
3. Apply netplan.

By default, stopping NetworkManager doesn't deconfigure its interfaces. So `srv1` keeps working in between.

That is a choice, and networkd makes the same one. When it exits, it generally leaves devices and configuration
as they are. Its manual gives the reason: a restart then doesn't break connectivity, and neither does the
handover from the small system that runs first at boot
([systemd-networkd.service(8)](https://www.freedesktop.org/software/systemd/man/latest/systemd-networkd.service.html)).
A manager is like a building's caretaker. When the caretaker goes home, the lights should stay on. The flip side
is that leftovers stay on as well, and someone has to clear them away.

**Predict.** After NetworkManager stops, does `srv1` still have its addresses? And after `netplan apply`, will
`ip route` look exactly as before?

**Task 2.** Hand `eth1` and `eth2` over: stop and disable NetworkManager, enable and start systemd-networkd, and
apply the netplan file:

```bash on:srv1
ip route
systemctl disable --now NetworkManager.service
ip -br addr show eth1
systemctl enable --now systemd-networkd.service
netplan apply
networkctl
ip route
ping -c2 -W1 10.30.0.1
ping -c2 -W1 2001:db8:2::10
```

Line by line:

1. `ip route`: the routes before, as NetworkManager made them.
2. `systemctl disable --now NetworkManager.service`: `disable` stops it starting at boot; `--now` also stops
   it right away (systemctl(1)).
3. `ip -br addr show eth1`: did `eth1` keep its addresses? `-br` prints one line per interface (ip(8)).
4. `systemctl enable --now systemd-networkd.service`: start networkd at every boot, and now.
5. `netplan apply`: generate the files again and have networkd apply them.
6. `networkctl`: which links networkd now runs.
7. `ip route`: the routes after.
8. Two pings, each of two packets (`-c2`) with a one-second wait (`-W1`) (ping(8)): to the backup site over
   IPv4, and to `ns1` over IPv6.

```text
default via 192.168.1.1 dev eth1 proto static metric 100
10.30.0.0/24 via 192.168.3.1 dev eth2 proto static metric 101
192.168.1.0/24 dev eth1 proto kernel scope link src 192.168.1.10 metric 100
192.168.3.0/24 dev eth2 proto kernel scope link src 192.168.3.10 metric 101
Removed '/etc/systemd/system/multi-user.target.wants/NetworkManager.service'.
eth1@if2         UP             192.168.1.10/24 2001:db8:1::10/64 fe80::b400:c963:8351:5858/64
Created symlink '/etc/systemd/system/dbus-org.freedesktop.network1.service' → '/usr/lib/systemd/system/systemd-networkd.service'.
Created symlink '/etc/systemd/system/multi-user.target.wants/systemd-networkd.service' → '/usr/lib/systemd/system/systemd-networkd.service'.
Created symlink '/etc/systemd/system/sockets.target.wants/systemd-networkd.socket' → '/usr/lib/systemd/system/systemd-networkd.socket'.
Created symlink '/etc/systemd/system/sysinit.target.wants/systemd-network-generator.service' → '/usr/lib/systemd/system/systemd-network-generator.service'.
Created symlink '/etc/systemd/system/network-online.target.wants/systemd-networkd-wait-online.service' → '/usr/lib/systemd/system/systemd-networkd-wait-online.service'.
   IDX LINK TYPE     OPERATIONAL SETUP
     1 lo   loopback carrier     unmanaged
115963 eth0 ether    routable    unmanaged
115967 eth2 ether    routable    configured
115971 eth3 ether    carrier     unmanaged
115974 eth1 ether    routable    configured
115975 eth4 ether    carrier     unmanaged
default via 192.168.1.1 dev eth1 proto static
10.30.0.0/24 via 192.168.3.1 dev eth2 proto static
192.168.1.0/24 dev eth1 proto kernel scope link src 192.168.1.10
192.168.3.0/24 dev eth2 proto kernel scope link src 192.168.3.10
2 packets transmitted, 2 received, 0% packet loss, time 1025ms
2 packets transmitted, 2 received, 0% packet loss, time 1016ms
```

Read it in order:

- **Before:** four routes, NetworkManager's, with `metric 100` on `eth1` and `metric 101` on `eth2`. A metric is
  a route's cost, as the last lab showed.
- **`Removed '…'`:** `disable` deleted the symbolic link (a file pointing at another file) that made systemd start
  NetworkManager at boot.
- **`eth1`** still has both addresses, plus its link-local `fe80::` one.
- **`Created symlink …`:** `enable` made five links (measured):
  - networkd's name on D-Bus, the message bus that programs on a host use to talk to each other;
  - networkd itself, for boot;
  - its socket;
  - a helper that reads network settings from the kernel command line (the generator);
  - a helper that waits for the network at boot.
- **`networkctl`:** one line per link. `IDX` is the kernel's number for the link (yours will differ). `TYPE`
  is the kind of link. `OPERATIONAL` says how far the link got. `SETUP` says whether networkd configured it.
- **After:** the same four routes, with no `metric`.
- **The pings:** 2 of 2 replies each, over IPv4 and IPv6.

Then look at one link in full. `--no-pager` prints straight to the terminal, and `head -6` keeps the first six
lines:

```bash on:srv1
networkctl status eth1 --no-pager | head -6
```

```text
● 115974: eth1
                   Link File: /usr/lib/systemd/network/99-default.link
                Network File: /run/systemd/network/10-netplan-eth1.network
                       State: routable (configured)
                Online state: online
                        Type: ether
```

| Line | Meaning |
|---|---|
| `● 115974: eth1` | the link's number and name |
| `Link File` | the `.link` file that set the device's low-level properties; `99-default.link` is systemd's default (systemd.link(5)) |
| `Network File` | the `.network` file that configures it: netplan's |
| `State: routable (configured)` | the `OPERATIONAL` and `SETUP` columns from the list |
| `Online state: online` | networkd considers the link ready for use (networkctl(1)) |
| `Type: ether` | an Ethernet link |

### What happened

NetworkManager left its addresses behind when it stopped, so nothing broke. networkd matched `eth1` and `eth2`
with netplan's files and took them over. The `SETUP` column says `configured` for those two, and `unmanaged`
for the rest, which no file matches.

The `OPERATIONAL` column says how far each link got (networkctl(1)):

- `carrier` means the cable is up, but nothing usable is configured;
- `routable` means the link has an address that reaches beyond the link.

`eth0` is `routable` but `unmanaged`: the lab set it up outside networkd, and no file matches it.

The routes are the proof of the handover. They go to the same destinations, but without `metric 100` and
`metric 101`. networkd removed the routes another program made and added its own, with the kernel's default
metric. The pings show nothing was lost.

networkd clears away other programs' routes on purpose: it is a setting, and it is on by default
([networkd.conf(5)](https://www.freedesktop.org/software/systemd/man/latest/networkd.conf.html)). The manual
doesn't say why, but you can see the benefit here. Without it, the server would now have two default routes, and the
leftover one would belong to a program that no longer runs. The cost falls on anyone who adds a route by hand on
a networkd host, because the manager may remove it. A route that should stay belongs in the YAML.

`networkctl status` says which file configures a link. That is the first place to look when a link isn't what
you expected. On a remote server, `netplan try` would have been the careful way to apply. If a mistake cuts you
off, it rolls back by itself after the timeout (netplan documentation, "netplan try").

The trick is that silence counts as "no". If the new configuration cut you off, you can't press Enter, and that
is exactly the case in which you want the old one back. It is a safety net, not a guarantee. The manual itself
warns that after a timeout you should check that the configuration really was reverted
([netplan try](https://netplan.readthedocs.io/en/stable/netplan-try/)).

The card replays the handover:

```show
title: "The handover, one manager at a time"
text: "Step through Task 2: who runs eth1 and eth2 after each command, and where the routes come from."
simplifies: "Output from this lab's run, cut to the two routes and the manager of each interface; the subnet routes and IPv6 are left out."
scene:
  type: lanes
  from: "hostnet-config-netplan-networkd Task 2 on srv1: systemctl, netplan apply, networkctl, ip route"
  lanes: [{nm: NetworkManager}, {networkd: systemd-networkd}, {routes: "ip route"}]
  slots: [{before: before}, {stop: "disable --now NM"}, {start: "enable --now networkd"}, {apply: netplan apply}, {ping: ping 10.30.0.1}]
simulate:
  - caption: "Before: NetworkManager runs both interfaces. Its routes carry its metrics: default via 192.168.1.1 metric 100, and 10.30.0.0/24 via 192.168.3.1 metric 101."
    pins: {now: before}
    mark: {nm.before: {text: "runs eth1, eth2", tone: ok}, networkd.before: {text: not running, tone: muted}, routes.before: {text: "metric 100, 101", tone: info}}
  - caption: "systemctl disable --now NetworkManager stops it and removes it from boot. What it configured stays in the kernel: eth1 still has its addresses, but nothing manages them now."
    pins: {now: stop}
    mark: {nm.stop: {text: "stopped, disabled", tone: warn}, networkd.stop: {text: not running, tone: muted}, routes.stop: {text: "kept, nobody's", tone: warn}}
  - caption: "systemctl enable --now systemd-networkd starts it and adds it to boot. Its folders already hold the two files netplan generate wrote in Task 1."
    pins: {now: start}
    mark: {networkd.start: {text: "started, enabled", tone: info}}
  - caption: "netplan apply writes the files again and has networkd apply them. networkctl now says eth1 and eth2 are configured, and ip route shows networkd's routes: proto static, with no metric."
    pins: {now: apply}
    mark: {networkd.apply: {text: "eth1, eth2 configured", tone: ok}, routes.apply: {text: "proto static, no metric", tone: ok}}
  - caption: "srv1 still reaches the backup site and ns1: both pings get 2 of 2 replies. One manager runs each interface, and the YAML is the configuration."
    pins: {now: ping}
    mark: {routes.ping: {text: "2 received, 0% loss", tone: ok}}
```

```quiz
question: "After the handover, someone runs systemctl start NetworkManager on srv1 by mistake. What is the risk?"
choices:
  - text: "NetworkManager may take eth1 and eth2 back, and the two managers rewrite each other's addresses and routes"
    correct: true
    why: "Nothing tells NetworkManager the interfaces are networkd's now; its stored profiles for them still exist."
  - text: "None: systemctl disable made NetworkManager unable to run"
    why: "disable only stops it starting at boot; start still runs it."
  - text: "NetworkManager reads netplan's YAML and agrees with networkd"
    why: "Only when netplan's renderer is NetworkManager; here netplan wrote files for networkd."
```

## Summary

- netplan is a translator: you describe the network once in YAML, and it writes the files of the manager that does
  the work, systemd-networkd or NetworkManager.
- The YAML is the configuration. The generated files live under /run and are written again at every boot, so never
  edit them.
- systemd-networkd applies the first file that matches an interface, in order of the file names, and ignores the
  rest. An interface that no file matches stays unmanaged.
- You described both of the server's networks in one netplan file, and saw each address and route turn up in a
  generated file under networkd's own names.
- Generating without applying is a dry run. It catches a typing mistake while the old network is still up, but it
  can't tell you that a correct file describes the wrong network.
- An interface needs exactly one manager. You stopped and disabled NetworkManager, started networkd, and then
  applied netplan, in that order.
- Nothing broke during the handover, because NetworkManager leaves its addresses and routes in place when it stops.
- The routes proved the handover: the same four destinations, now without NetworkManager's metrics. The link list
  showed both interfaces as configured by networkd.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| systemd-networkd | systemd's network manager, which reads plain files and configures the links they match | systemd-networkd and its files |
| Unmanaged link | an interface that no networkd file matches, so networkd leaves it alone | systemd-networkd and its files |
| netplan | a translator from one YAML description to the files of a network manager | netplan: one description, two renderers |
| Renderer | the manager that netplan writes files for: networkd or NetworkManager | netplan: one description, two renderers |
| Declarative | describing the finished state instead of the steps that lead to it | Part 1, The idea |
| Dry run | generating the files without applying them, so that mistakes show while the old network still works | Part 1, What happened |
| Link-local address | an IPv6 address that works only on its own wire | Part 1, What happened |
| Handover | moving an interface from one manager to another so that only one is ever in charge | Part 2, The idea |
| Operational state | how far a link got: carrier only, or routable with an address that reaches beyond the link | Part 2, What happened |
| Setup state | whether networkd configured the link or leaves it unmanaged | Part 2, What happened |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check hostnet-config-netplan-networkd
```

## Security lens

- Whoever can write to `/etc/netplan/` decides where `srv1` sends its traffic at the next boot. Keep the files
  root-only (netplan warns otherwise) and in version control.
- A second network manager left enabled is a time bomb: a reboot starts it, and it reapplies old profiles. Check
  with `systemctl is-enabled NetworkManager systemd-networkd`, and delete profiles you no longer use
  (`nmcli connection delete`).
- `netplan try` is the safety net on a remote server: a configuration that locks you out rolls itself back.

## Further consideration

1. Cloud images write `/etc/netplan/50-cloud-init.yaml` at first boot. Where would you put your own changes so
   that cloud-init doesn't overwrite them, and how do netplan's merge rules decide who wins?
2. systemd-networkd does no Wi-Fi roaming and no Virtual Private Network (VPN) dialogs. What else does a server lose
   or gain by running it instead of NetworkManager?

## Reference

- [systemd.network(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.network.html): `[Match]`, `[Network]`, `[Route]`, the directories and their order (Concepts, Part 1)
- [systemd.link(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.link.html): `.link` files and `99-default.link` (Part 2)
- [networkctl(1)](https://www.freedesktop.org/software/systemd/man/latest/networkctl.html): `list`, `status`, `reload`, the `OPERATIONAL` and `SETUP` states, the online state (Concepts, Part 2)
- [systemd-networkd.service(8)](https://www.freedesktop.org/software/systemd/man/latest/systemd-networkd.service.html): links no file matches are left alone (Part 2)
- [systemctl(1)](https://www.freedesktop.org/software/systemd/man/latest/systemctl.html): `enable`, `disable`, `--now`, `is-enabled` (Part 2, Security lens)
- [netplan documentation, YAML configuration](https://netplan.readthedocs.io/en/stable/netplan-yaml/): `renderer`, `ethernets`, `addresses`, `routes` with `to: default` (Concepts, Part 1)
- [netplan documentation, netplan generate](https://netplan.readthedocs.io/en/stable/netplan-generate/): what `generate` does; the files under `/run/systemd/network/` were measured on `srv1` (Concepts, Part 1)
- [netplan documentation, netplan apply](https://netplan.readthedocs.io/en/stable/netplan-apply/) and [netplan try](https://netplan.readthedocs.io/en/stable/netplan-try/): applying, and rolling back after a timeout (Concepts, Part 2)
- [netplan documentation, netplan get](https://netplan.readthedocs.io/en/stable/netplan-get/): the merged configuration (Part 1)
- [ip(8)](https://man7.org/linux/man-pages/man8/ip.8.html): `-br` (brief output) (Part 2)
- [ping(8)](https://man7.org/linux/man-pages/man8/ping.8.html): `-c` and `-W` (Part 2)
- [networkd.conf(5)](https://www.freedesktop.org/software/systemd/man/latest/networkd.conf.html): removing routes that no file configures, on by default (Part 2)
- ["systemd-networkd — Network configuration"](https://www.linux-magazine.com/Issues/2014/166/systemd-networkd), Linux Magazine, issue 166, 2014: Tom Gundersen, the aim (Introduction, Concepts)
- [systemd release notes](https://raw.githubusercontent.com/systemd/systemd/main/NEWS), systemd project, "Changes with 209": the release that added networkd (Introduction)
- Martin Pitt, ["Consolidate YAML network configuration across Ubuntu"](https://blueprints.launchpad.net/ubuntu/+spec/foundations-y-network-yaml), Launchpad blueprint, June 13, 2016: one file for all installers, no lasting generated configuration (Introduction, Concepts)
- Mathieu Trudel-Lapierre, ["netplan by default in artful (replacing ifupdown)"](https://lists.ubuntu.com/archives/ubuntu-devel-announce/2017-June/001215.html), ubuntu-devel-announce, June 21, 2017: the new default, the declarative syntax (Introduction, Part 1)
- Lukas Märdian, ["A declarative approach to Linux networking with Netplan"](https://canonical.com/blog/a-declarative-approach-to-linux-networking-with-netplan), Canonical blog, July 18, 2023: two network stacks in Ubuntu, and why each was chosen (Introduction)
- ["About Netplan"](https://documentation.ubuntu.com/server/explanation/networking/about-netplan/), Ubuntu Server documentation: network configuration on Ubuntu is handled through netplan (Introduction)
