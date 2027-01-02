# NetworkManager: connections that survive a restart

## Introduction

**What NetworkManager is.** NetworkManager is a network manager: a program that stays running, keeps a
host's network settings in files, and puts them back into the kernel at boot and whenever a link comes up.
`hostnet-primer` tells the module's full story: why a host's network lives in two places, the running kernel and
the files on disk, and where each manager came from. This lab is about the one that reacts while the system runs.

**Where it came from: why not just a script at boot?** For years that was enough. A startup script read one file per interface,
typed the settings into the kernel and exited. That works while the network stands still. Then Wi-Fi spread, and
laptops and plug-in adapters came and went while the system was running
([Fedora Magazine, 2022](https://fedoramagazine.org/converting-networkmanager-from-ifcfg-to-keyfiles/)). A
script that has already finished can't react to a cable plugged in at noon. A daemon, a program that stays
running, can.

The account of what broke the boot script is Lubomir Rintel's history of the
change in Fedora, which places it around 2004
([Fedora Magazine, 2022](https://fedoramagazine.org/converting-networkmanager-from-ifcfg-to-keyfiles/)).

**Where it's used today.** Red Hat's networking guide for Red Hat Enterprise Linux (RHEL) 9 says a host uses
NetworkManager to manage its connections by default
([RHEL 9, "Configuring and managing networking"](https://docs.redhat.com/en/documentation/red_hat_enterprise_linux/9/html-single/configuring_and_managing_networking/index)).
On Debian, the distribution `srv1` runs, it typically brings up the network interfaces on a desktop system
([Debian Reference, ch. 5](https://www.debian.org/doc/manuals/debian-reference/ch05.en.html)).

**Where this lab fits.** This is the first hands-on lab of the module, and the first of five in the series on
persistent network configuration. You store `srv1`'s addresses and routes as NetworkManager profiles.
`hostnet-config-netplan-networkd` then replaces those profiles with netplan and systemd-networkd,
`hostnet-config-name-resolution` gives the server a name and name servers, `hostnet-config-bonds-bridges` adds a
bond and a bridge, and `hostnet-config-time` sets its clock source.

## Before you start

- `basics-linux-network-commands`: `ip addr`, `ip route`, `ip route get`.
- `hostnet-primer`: why a host's network lives in the kernel and in files.
- The basics module's lesson on Internet Protocol version 4 (IPv4) addressing: prefix lengths, and how the longest
  matching prefix picks a route.

## Scenario

`srv1` is a new Debian server, cloned from a template. Someone gave it an address by hand with `ip`, so it
works today. But nothing on disk knows about that address. Before anyone relies on the server, you store
its configuration as NetworkManager profiles. There are two networks:

- the office local area network (LAN) on `eth1`, with IPv4 and IPv6;
- the backend network on `eth2`, which leads to the backup site behind a second router.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (Debian 13, systemd) | the server you configure | `eth1` `192.168.1.10/24` (typed by hand), to become `2001:db8:1::10/64` too; `eth2` to become `192.168.3.10/24` |
| `r1` | FRRouting (FRR) | the site router, srv1's default gateway | `eth1` `192.168.1.1/24`, `2001:db8:1::1/64`; `eth2` `192.168.2.1/24`, `2001:db8:2::1/64` |
| `ns1` | Linux (Debian 13) | the site's Domain Name System (DNS) and time server | `eth1` `192.168.2.10/24`, `2001:db8:2::10/64` |
| `r2` | FRR | the backup site's router | `eth1` `192.168.3.1/24`; the backup site `10.30.0.0/24` (`10.30.0.1`) |
| `sw1` | Linux bridge | a switch, used in `hostnet-config-bonds-bridges` | — |

> **What's real here.** `srv1` is a Linux container on the lab's virtual machine, not a separate computer.
> It shares the virtual machine's kernel, so it can't really reboot. Instead, the lab uses
> `nmcli networking off` and `nmcli networking on`: NetworkManager takes down every interface it manages and
> then rebuilds them from its stored profiles, which is what happens to the network at a boot. One thing a real
> boot does that this doesn't: it empties `/run`. The text tells you where that matters.
>
> Everything else is real: the NetworkManager on `srv1` is the Debian package, its files are real files, and the
> pings are real packets. `r1` and `r2` are FRR routers playing the site's routers, and `eth0` is the lab's own
> management link, which you leave alone.

## Concepts for this lab

### Running configuration and stored configuration

The kernel acts on what it holds right now: interfaces, addresses, routes. The `ip` command
(`basics-linux-network-commands`) changes that directly. The change lasts until the kernel stops, and nothing
writes it to disk.

A **network manager** is a program that keeps the configuration in files. It replays those files into the
kernel at boot and whenever a link comes up. Think of the kernel as a whiteboard and the manager's files as the
notebook: whatever is only on the whiteboard is wiped at the next boot. `hostnet-primer` compares the managers.
This lab uses **NetworkManager**, the one Red Hat Enterprise Linux (RHEL), Fedora and most desktops run. On
Debian it is optional.

The daemon (the Introduction tells why there is one) has a price. There is now a second opinion about how the network should look, and it can differ from
what you typed. Most of this lab is about that gap: what the kernel has, what the manager has stored, and when
one becomes the other.

### Devices, connections and profiles

NetworkManager talks about two things:

- A **device** is an interface it can manage: `eth1`, `eth2`.
- A **connection**, also called a connection profile, is a stored set of settings that can be applied to a
  device. For example: "addresses `192.168.1.10/24`, gateway `192.168.1.1`, for the interface `eth1`".

Several profiles may fit one device, like a laptop's "home" and "office" Wi-Fi. Only one is **active** on a
device at a time (nmcli(1), "connection").

Why keep the two apart, instead of storing settings on the interface itself? Here is the lesson's own reasoning.
Think of the laptop again. The Wi-Fi card is the same at home and at work, but almost every setting differs. If
the settings belonged to the card, moving would mean retyping them. With profiles, moving means choosing another
one. A server rarely moves,
so there the split can feel like one word too many. It still pays off: you can store a new configuration beside
the working one, and go back by activating the old profile.

`nmcli` is NetworkManager's command line. These are the commands this lab uses:

| Command | What it does |
|---|---|
| `nmcli device` | each device, its state and the connection active on it |
| `nmcli connection show` | every profile; add a name to see one in full |
| `nmcli connection add …` | create a profile, and store it |
| `nmcli connection modify NAME …` | change a stored profile |
| `nmcli connection up NAME` | activate a profile: apply it to its device now |

### Keyfiles

NetworkManager stores each profile as a **keyfile**: a small text file of `[sections]` and `key=value` lines.
Where the file lives decides how long it lasts (nm-settings-keyfile(5)):

- Profiles meant to last live in `/etc/NetworkManager/system-connections/`.
- Profiles that must vanish at the next boot live in `/run/NetworkManager/system-connections/`. `/run` is
  emptied at every boot.

Keyfiles must be readable by root only, because a Wi-Fi or Virtual Private Network (VPN) profile can hold a
password. The settings in a keyfile mirror the names in `nmcli`. For example, the `nmcli` setting
`ipv4.addresses` is the line `address1=` in the keyfile's `[ipv4]` section (nm-settings-nmcli(5)).

In the lesson's reading, there are two homes, one lasting and one temporary, because not every profile deserves to
be kept. Some are experiments, and some only describe what NetworkManager found on an interface. Part 1 shows you
one of those, and why its address matters more than its contents.

<details class="deeper"><summary>Going deeper: where the keyfile format came from</summary>

NetworkManager didn't start with a format of its own. It was built to work with the files each distribution
already had, through plugins that translated. On Fedora those were the ifcfg files, lines of shell variables
first written for the startup script.

The fit got worse over time. NetworkManager learned about things the old network service had never heard of,
such as VPNs and modems. Adding new settings to the files was easy, and the old service silently ignored the ones
it didn't know. But some connections could not be expressed in that format at all, which the article names as the
reason for a new format
([Fedora Magazine, 2022](https://fedoramagazine.org/converting-networkmanager-from-ifcfg-to-keyfiles/)).

The keyfile follows NetworkManager's own model instead, and the author's summary of the gain is "less code, less
surprises and less bugs" (same article). The cost is one more migration for administrators: from Fedora Linux 36,
new installations no longer support ifcfg files.

</details>

## Part 1 — What NetworkManager knows about srv1

### The idea

Before changing anything, ask the manager what it sees. Each device is in one of a few states:

- **managed**: NetworkManager may configure it;
- **unmanaged**: NetworkManager keeps its hands off;
- while managed, **connected** to a profile, or **disconnected**.

One more state matters today. **connected (externally)** means the device has configuration NetworkManager
didn't make, and NetworkManager is only watching it.

Why watch, rather than take over? Picture restarting the manager on a busy server. If it wiped every interface
it didn't recognize, a routine restart would be an outage. The project's design page names this very case: "an
immediate restart of NM should not change any networking configuration". Its wider goal was:
cooperate with changes made outside NetworkManager, and read an interface's existing configuration at start
"without touching the interface"
([NetworkManager wiki, "Cooperation"](https://wiki.gnome.org/Projects/NetworkManager/Cooperation)). The cost is
a trap for people. An interface that is only being watched looks healthy in the list, and the one warning is the
word in brackets.

### See it

```bash on:srv1
ip -br addr show eth1
nmcli device
nmcli -f NAME,DEVICE,FILENAME connection show
```

- `ip -br addr show eth1`: the kernel's addresses on `eth1`. `-br` (brief) prints one line per interface:
  name, state, addresses (ip(8)).
- `nmcli device`: every device NetworkManager can see, with its state.
- `nmcli -f NAME,DEVICE,FILENAME connection show`: every profile. `-f` (fields) picks the columns to print
  (nmcli(1)); here the profile's name, the device it is active on, and the file it is stored in.

```text
eth1@if2         UP             192.168.1.10/24
DEVICE  TYPE      STATE                   CONNECTION
lo      loopback  connected (externally)  lo
eth1    ethernet  connected (externally)  eth1
eth2    ethernet  disconnected            --
eth3    ethernet  disconnected            --
eth4    ethernet  disconnected            --
eth0    ethernet  unmanaged               --
NAME  DEVICE  FILENAME
lo    lo      /run/NetworkManager/system-connections/lo.nmconnection
eth1  eth1    /run/NetworkManager/system-connections/eth1.nmconnection
```

Read it in three pieces:

1. **The kernel.** `eth1` is `UP` with the hand-typed `192.168.1.10/24`. The `@if2` after the name comes from
   the lab's virtual cabling; ignore it.
2. **The devices.** `lo` (the loopback interface) and `eth1` are `connected (externally)`: they have
   configuration NetworkManager found, not made. `eth2` to `eth4` are managed but `disconnected`, with no
   profile (`--`). `eth0` is `unmanaged` on purpose: it is the lab's management link. This lab's
   `/etc/NetworkManager/conf.d/90-pyite-lab.conf` tells NetworkManager to leave it alone (`unmanaged-devices`,
   NetworkManager.conf(5)).
3. **The profiles.** NetworkManager shows a connection named `eth1`, active on `eth1`. Look at the
   `FILENAME` column: the file is under `/run`. NetworkManager made it up to describe what it found, and its
   last lines say so: `external=true` and `volatile=true` (`cat` it to see). Nothing in `/etc` mentions `eth1`.

**Predict.** What happens to `192.168.1.10` when NetworkManager rebuilds the network from what it has stored,
as it would at boot?

### Try it

These two commands are as close to a reboot as the network gets without one:

```bash on:srv1
nmcli networking off; sleep 2; nmcli networking on; sleep 4
ip -br addr show eth1
ping -c2 -W1 192.168.2.10
```

- `nmcli networking off`: NetworkManager deconfigures every device it manages, as at shutdown.
- `sleep 2`, `sleep 4`: wait two and four seconds, to give NetworkManager time to finish.
- `nmcli networking on`: NetworkManager configures its devices again from the profiles it has (nmcli(1)).
- `ping -c2 -W1 192.168.2.10`: send two (`-c2`) echo requests to `ns1`, and wait at most one second (`-W1`)
  for each reply (ping(8)).

```text
eth1@if2         UP
ping: connect: Network is unreachable
```

### What happened

`eth1` is still `UP`, but its address is gone. The ping didn't even leave `srv1`: "Network is unreachable"
means the kernel has no route that matches `192.168.2.10`, because the default route went with the address.

Why? `networking off` removed what NetworkManager was watching. `networking on` rebuilt the devices from the
profiles NetworkManager has, and it had nothing for `eth1`. The external profile was only a description of the
old kernel state, not an instruction, so nothing brought the address back. That is exactly what the next real
boot would have done to the server, at a worse moment. The hand-typed state was never configuration. It was a
coincidence that lasted until something rebuilt the network.

The card replays it, with the three places the address could live:

```show
title: "A reboot, as srv1 is today"
text: "Step through what survives when the network is rebuilt from files."
simplifies: "nmcli networking off and on stand in for a reboot; a real boot also empties /run."
tables:
  "srv1: eth1":
    columns: [where, "192.168.1.10/24"]
    rows:
      - [kernel, "yes (typed by hand)"]
      - ["/run (forgotten at boot)", "external profile eth1"]
      - ["/etc (kept)", "nothing"]
start:
  ports: {srv1:eth1: {text: "192.168.1.10", tone: ok}}
simulate:
  - caption: "Today srv1 reaches ns1 through r1: the kernel has the address and the default route."
    send: [{path: [srv1, r1, ns1], label: "echo request", color: "#e8590c"}]
  - caption: "NetworkManager turns networking off, as at shutdown. The address and the route leave the kernel."
    ports: {srv1:eth1: {text: "no address", tone: bad}}
    tables: {"srv1: eth1": {set: [[kernel, "no"]]}}
  - caption: "It turns networking on and looks in /etc for a profile for eth1. There is none, so eth1 stays empty."
    tables: {"srv1: eth1": {set: [["/run (forgotten at boot)", "gone"]]}}
  - caption: "srv1 can't reach anything beyond its own interfaces any more."
    send: [{from: srv1, to: r1, label: "no route", color: "#c92a2a", drop: "Network is unreachable"}]
```

So `srv1` is now without its LAN address, and the next Part gives it one that lasts.

```quiz
question: "nmcli connection show lists a profile whose file is under /run/NetworkManager/system-connections/. What will happen to it at the next boot?"
choices:
  - text: "It is gone: /run is emptied at every boot"
    correct: true
    why: "Profiles under /run are in-memory profiles by design; only /etc/NetworkManager/system-connections/ keeps them."
  - text: "NetworkManager copies it to /etc at shutdown"
    why: "It never does that by itself; a volatile or external profile stays volatile."
  - text: "It is applied first, because /run is read before /etc"
    why: "Nothing in /run survives a boot to be read at all."
```

## Part 2 — A profile for eth1

### The idea

A profile is a promise: "whenever `eth1` is there, give it these settings". Creating one stores it.
NetworkManager activates a profile by itself only when two things are true:

- its device is free;
- the profile may connect automatically (`connection.autoconnect`, yes by default).

The safest habit is the explicit one: `add` to store the profile, then `up` to activate it.

Both conditions protect something, in the lesson's own reading. The first means that storing a profile never pushes
a working one off its interface, so preparing a change can't cut your own connection. The second lets you keep a
profile that must wait for you, such as one for a maintenance day. What you pay is a little uncertainty: the same
command sometimes takes effect at once and sometimes doesn't, depending on what the device was doing. You will
meet both cases in this lab.

```show
title: "add stores, up activates"
text: "Step through Task 1 on srv1, right after Part 1 left eth1 without an address: the new profile, where it is stored, and what the kernel gets."
simplifies: "From a run of this lab; the add command's address settings and the D-Bus path are cut (…), the keyfile to its [connection] and [ipv4] sections, and ip route's line for the lab's management network (eth0) is left out."
scene: {type: terminal, host: "root@srv1: ~", prompt: "#", from: "hostnet-config-networkmanager Part 1 and Task 1 on srv1 (lab run)"}
simulate:
  - caption: "nmcli connection add, with the address 192.168.1.10/24 and the gateway 192.168.1.1, stores a profile named lan, with a UUID NetworkManager uses to track it."
    run:
      cmd: "nmcli connection add type ethernet con-name lan ifname eth1 ipv4.method manual …"
      out: "Connection 'lan' (8714236c-6eec-40b8-8e18-00e9834e33fb) successfully added."
      hl: {"successfully added": ok}
  - caption: "The profile is stored in /etc, so it outlasts a reboot. eth1 was free and lan may connect automatically, so NetworkManager activated it at once: eth1 already has its address."
    run:
      cmd: nmcli -f NAME,DEVICE,FILENAME connection show; ip -br addr show eth1
      out: |
        NAME  DEVICE  FILENAME
        lan   eth1    /etc/NetworkManager/system-connections/lan.nmconnection
        lo    lo      /run/NetworkManager/system-connections/lo.nmconnection
        eth1@if6085      UP             192.168.1.10/24 fe80::907c:3f27:359d:4789/64
      hl: {"/etc/NetworkManager/system-connections/lan.nmconnection": ok, "192.168.1.10/24": ok}
  - caption: "nmcli connection up lan activates it again, explicitly. Harmless here; it is the step that works when the device is busy with another profile."
    run:
      cmd: nmcli connection up lan
      out: "Connection successfully activated (D-Bus active path: /org/freedesktop/NetworkManager/…"
      hl: {"successfully activated": ok}
  - caption: "The keyfile holds what you asked for under matching names: con-name became id=, ifname became interface-name=, and the three IPv4 settings are in [ipv4]."
    run:
      cmd: cat /etc/NetworkManager/system-connections/lan.nmconnection
      out: |
        [connection]
        id=lan
        uuid=8714236c-6eec-40b8-8e18-00e9834e33fb
        type=ethernet
        interface-name=eth1

        [ipv4]
        address1=192.168.1.10/24
        gateway=192.168.1.1
        method=manual
      hl: {"id=lan": info, "interface-name=eth1": info, "address1=192.168.1.10/24": ok, "gateway=192.168.1.1": ok}
  - caption: "The kernel has the default route through r1, installed by NetworkManager (proto static, metric 100), and srv1 reaches ns1 again: 2 of 2 replies. This time the configuration is on disk."
    run:
      cmd: ip route; ping -c2 -W1 192.168.2.10 | tail -2
      out: |
        default via 192.168.1.1 dev eth1 proto static metric 100
        192.168.1.0/24 dev eth1 proto kernel scope link src 192.168.1.10 metric 100
        2 packets transmitted, 2 received, 0% packet loss, time 1075ms
        rtt min/avg/max/mdev = 0.330/0.452/0.574/0.122 ms
      hl: {"default via 192.168.1.1": ok, "2 received": ok}
```

**Task 1.** Create a profile named `lan` for `eth1` with the static address `192.168.1.10/24` and the gateway
`192.168.1.1`, then activate it:

```bash on:srv1
nmcli connection add type ethernet con-name lan ifname eth1 \
  ipv4.method manual ipv4.addresses 192.168.1.10/24 ipv4.gateway 192.168.1.1
nmcli connection up lan
```

The `\` at the end of the first line continues the command on the next line. Each word pair is one setting
(nmcli(1), nm-settings-nmcli(5)):

| Argument | Meaning |
|---|---|
| `type ethernet` | the kind of profile: a wired Ethernet interface |
| `con-name lan` | the profile's name, the one you use in later commands |
| `ifname eth1` | the device this profile is for |
| `ipv4.method manual` | "use the addresses I give you". The alternative, `auto`, asks a Dynamic Host Configuration Protocol (DHCP) server |
| `ipv4.addresses 192.168.1.10/24` | the address and prefix length |
| `ipv4.gateway 192.168.1.1` | the default gateway, `r1` |

Here `eth1` was free, so `add` already activated `lan` (measured). `nmcli connection up lan` activates it again,
and it is the step you need whenever the device is busy. Now read what was stored, then what is running:

```bash on:srv1
cat /etc/NetworkManager/system-connections/lan.nmconnection
nmcli -f NAME,DEVICE,FILENAME connection show
ip route
ping -c2 -W1 192.168.2.10
```

```text
[connection]
id=lan
uuid=0413765b-8a06-4236-aa4b-01c84655668c
type=ethernet
interface-name=eth1

[ipv4]
address1=192.168.1.10/24
gateway=192.168.1.1
method=manual

[ipv6]
addr-gen-mode=default
method=auto

NAME  DEVICE  FILENAME
lan   eth1    /etc/NetworkManager/system-connections/lan.nmconnection
lo    lo      /run/NetworkManager/system-connections/lo.nmconnection

default via 192.168.1.1 dev eth1 proto static metric 100
192.168.1.0/24 dev eth1 proto kernel scope link src 192.168.1.10 metric 100
```

### What happened

**The keyfile** holds exactly what you asked for, under matching names: `con-name` became `id=`, `ifname`
became `interface-name=`, and the three IPv4 settings are in `[ipv4]`. NetworkManager added one thing: a
universally unique identifier (UUID), by which it tracks the profile even if you rename it. Your `uuid`
differs.

A name is for people, and people rename things. So the manual calls the UUID "the real identifier of a
profile", one that must be unique and, outside offline mode, can't be changed
([nm-settings-nmcli(5)](https://networkmanager.dev/docs/api/latest/nm-settings-nmcli.html)). It has a practical
side: if you make a second profile by copying a keyfile by hand, the copy needs a UUID of its own.

**The profile list** now shows `lan` on `eth1`, stored in `/etc`. The external `eth1` profile is gone.

**The routes** show who made them. Read each line left to right (ip-route(8)):

| Field | Meaning |
|---|---|
| `default` / `192.168.1.0/24` | the destination: everything, or the LAN's own subnet |
| `via 192.168.1.1` | the next router to send to (only on the default route) |
| `dev eth1` | the interface the packet leaves by |
| `proto static` | installed as a static route on the administrator's behalf, here by NetworkManager |
| `proto kernel scope link` | added by the kernel for the subnet the address is on; `scope link` means reachable directly on the wire |
| `src 192.168.1.10` | the source address `srv1` uses for this route |
| `metric 100` | the route's cost; lower wins when two routes have the same destination |

Why 100? A route from NetworkManager carries the profile's route metric. By default that depends on the device
type: 100 here, for Ethernet (nm-settings-nmcli(5), `ipv4.route-metric`). So when two interfaces both offer a
default route, the lower metric wins.

Without some rule like this, a laptop with both a cable and Wi-Fi would have two equally good ways out and no
reason to prefer either. A number per device type settles it without asking you: the default metric of -1 means the
metric is chosen automatically from the device type
([nm-settings-nmcli(5)](https://networkmanager.dev/docs/api/latest/nm-settings-nmcli.html)). On a server with two
uplinks, though, the automatic choice may not be the one you want, and that is when you set the metric yourself.

The ping's output isn't shown, but it should say 2 received. Run
`nmcli networking off; sleep 2; nmcli networking on` again: this time `eth1` comes back, because now there is
something to come back from.

Notice `[ipv6] method=auto` in the file. You didn't say anything about IPv6, so the profile took the default:
"listen for router advertisements", the messages an IPv6 router sends to tell hosts which network prefix to use. `r1` sends
none, so `eth1` has only its link-local `fe80::` address, one that works only on the wire it is on. You fix
that next.

```quiz
question: "You run nmcli connection add for eth1, but eth1 still shows connected (externally) and the new profile has no device. Why?"
choices:
  - text: "The device is already busy with another connection, so the new profile waits until you run nmcli connection up"
    correct: true
    why: "Only one connection is active per device; add stores the profile, up activates it in place of the other."
  - text: "The add failed and nothing was stored"
    why: "nmcli said 'successfully added', and the keyfile is in /etc; it just isn't active."
  - text: "NetworkManager needs a restart to read new profiles"
    why: "It reads profiles added through nmcli at once; activation is the missing step."
```

## Part 3 — Changing a profile: modify, then up

### The idea

Here is the second most common NetworkManager surprise. `nmcli connection modify` changes the stored profile
and nothing else. The device keeps running the settings it was activated with, until the profile is activated
again (nmcli(1), "connection modify").

It is like editing a recipe card while the cake is in the oven: the cake doesn't change until you bake again.
That is a feature, since you can prepare several changes and apply them in one step. But it means "I changed it
and nothing happened" is usually one missing `up`.

There is a safety reason, in the lesson's own reasoning, to like the gap as well. Changing an address takes several
settings: the method, the address, the gateway. If each took effect the moment you typed it, the server would pass
through half-finished states, and one of those could cut the session you are typing in.

The same thinking shows in how NetworkManager treats keyfiles edited by hand. It once watched the files and
reacted to every change. It no longer does, because loading them on request "prevents reading partial
configuration"
([Williams, 2015](https://blogs.gnome.org/dcbw/?p=797)). So after editing a keyfile with a text editor, you have
one step more than here: tell NetworkManager to reload its files, then activate the profile.

<details class="deeper"><summary>Going deeper: why NetworkManager stopped watching its files</summary>

NetworkManager stopped watching the files by popular demand, wrote Dan Williams
([Williams, 2015](https://blogs.gnome.org/dcbw/?p=797)).

</details>

**Predict.** After the `modify` below, but before the `up`, will `ip -6 addr show dev eth1` list `2001:db8:1::10`?

**Task 2.** Give `lan` the static IPv6 address `2001:db8:1::10/64` and the gateway `2001:db8:1::1`, look at the
kernel, then apply the profile and look again:

```bash on:srv1
nmcli connection modify lan ipv6.method manual ipv6.addresses 2001:db8:1::10/64 ipv6.gateway 2001:db8:1::1
nmcli -g ipv6.method,ipv6.addresses,ipv6.gateway connection show lan
ip -6 addr show dev eth1 scope global
ping -c1 -W1 2001:db8:2::10
nmcli connection up lan
ip -6 addr show dev eth1 scope global
ip -6 route show default
ping -c2 -W1 2001:db8:2::10
```

Line by line:

1. `modify lan` with three IPv6 settings: the same pattern as Task 1, for IPv6 (`ipv6.method manual` means
   "use my addresses", not router advertisements).
2. `nmcli -g …`: `-g` (get values) prints only the values of the named settings, one per line, with no headers
   (nmcli(1)). This shows the stored profile.
3. `ip -6 addr show dev eth1 scope global`: the kernel's IPv6 addresses on `eth1`. `scope global` hides the
   link-local `fe80::` address, so only routable ones appear (ip-address(8)).
4. `ping -c1 -W1 2001:db8:2::10`: one echo request to `ns1` over IPv6.
5. `nmcli connection up lan`: activate the profile again.
6. Lines 6 to 8 repeat the kernel checks, plus `ip -6 route show default` for the IPv6 default route.

```text
manual
2001\:db8\:1\:\:10/64
2001\:db8\:1\:\:1
ping: connect: Network is unreachable
Connection successfully activated (D-Bus active path: /org/freedesktop/NetworkManager/ActiveConnection/4)
    inet6 2001:db8:1::10/64 scope global noprefixroute
       valid_lft forever preferred_lft forever
default via 2001:db8:1::1 dev eth1 proto static metric 100 pref medium
2 packets transmitted, 2 received, 0% packet loss, time 1034ms
```

### What happened

**Before `up`.** The profile had the address: the first three lines are the stored values. (The backslashes
escape the colons, since `-g` separates fields with colons.) The kernel did not: the first `ip -6 addr` printed
nothing, and the ping had no IPv6 route.

**After `up`.** `nmcli` reports the activation. The D-Bus path at the end is NetworkManager's internal name for
this activation; D-Bus is the message bus `nmcli` uses to talk to NetworkManager. Then the kernel has the
address:

- `inet6 2001:db8:1::10/64 scope global`: the address, routable.
- `noprefixroute`: NetworkManager adds the subnet route itself, with its metric, instead of letting the kernel
  add one.
- `valid_lft forever preferred_lft forever`: the address's lifetimes. A static address never expires
  (ip-address(8)).

The default route has the same shape as the IPv4 one, `proto static metric 100`. `pref medium` is the IPv6
route preference, which matters only when routers advertise routes (ip-route(8)). The last ping got 2 of 2
replies.

Activating a profile again replaces the device's whole configuration with the profile's. So it is also how a
change to the IPv4 settings would take effect. `nmcli device reapply eth1` applies a changed profile without
the brief deactivation `up` causes, for settings it can change in place (nmcli(1)).

Replacing everything sounds heavy-handed for one new address. What it buys is certainty: after an activation,
the interface matches the file, and anything typed by hand in the meantime is gone. In the lesson's own reading, it
also makes each activation a small rehearsal of the next boot. If the server is reachable now, the stored profile is
one that works.

```show
title: "modify changes the file, up changes the interface"
text: "Step through Task 2: the stored profile and the running interface, read after each command."
simplifies: "Output from this lab's run, cut to the IPv6 lines; the link-local fe80:: address and duplicate address detection are left out."
scene: {type: table, from: "hostnet-config-networkmanager Task 2 on srv1: nmcli -g, ip -6 addr, ping (this lab's run)"}
tables:
  "lan, IPv6":
    columns: [where, address, default route]
    rows:
      - ["stored profile (/etc)", "none (method auto)", "none"]
      - ["running eth1 (kernel)", "fe80:: only", "none"]
  "ping ns1 over IPv6":
    columns: [when, result]
    rows: []
simulate:
  - caption: "Before Task 2, the profile says nothing about IPv6, so it took the default: listen for router advertisements (method auto). r1 sends none, so eth1 has only its link-local address."
    mark: {"lan, IPv6": {"stored profile (/etc)": muted, "running eth1 (kernel)": muted}}
  - caption: "nmcli connection modify lan writes the three IPv6 settings into the stored profile. nmcli -g reads them back: manual, 2001:db8:1::10/64, gateway 2001:db8:1::1."
    tables: {"lan, IPv6": {set: [["stored profile (/etc)", "2001:db8:1::10/64 (manual)", "via 2001:db8:1::1"]]}}
    mark: {"lan, IPv6": {"stored profile (/etc)": ok}}
  - caption: "The running interface has not changed: ip -6 addr prints nothing global, and the ping has no IPv6 route. The new settings are only on disk."
    tables: {"ping ns1 over IPv6": {set: [["after modify", "Network is unreachable"]]}}
    mark: {"lan, IPv6": {"running eth1 (kernel)": bad}, "ping ns1 over IPv6": {"after modify": bad}}
  - caption: "nmcli connection up lan activates the profile again, and the kernel gets the address and the default route from it. The second ping gets 2 of 2 replies: the file and the interface agree."
    tables:
      "lan, IPv6": {set: [["running eth1 (kernel)", "2001:db8:1::10/64", "via 2001:db8:1::1, metric 100"]]}
      "ping ns1 over IPv6": {set: [["after up", "2 received, 0% loss"]]}
    mark: {"lan, IPv6": {"running eth1 (kernel)": ok}, "ping ns1 over IPv6": {"after up": ok}}
```

```quiz
question: "A colleague changes ipv4.gateway with nmcli connection modify on a running server and reports that 'nothing changed'. What do you tell them?"
choices:
  - text: "The profile changed; activate it again with nmcli connection up (or nmcli device reapply) to apply it"
    correct: true
    why: "modify only edits the stored profile; the device keeps its activated settings until it is activated again."
  - text: "They must restart the server for any NetworkManager change"
    why: "No restart is needed; activation applies the profile at once."
  - text: "modify can't change gateways; they must delete and re-add the profile"
    why: "modify changes any setting of a stored profile."
```

## Part 4 — A second network and a static route

### The idea

`srv1`'s backups go to a second site, `10.30.0.0/24`, behind `r2` on the backend network. The default route
points at `r1`, which knows nothing about that site. So `srv1` needs a **static route**: "for `10.30.0.0/24`,
send to `192.168.3.1`".

How does the kernel choose between the default route and this one? It always picks the most specific route that
matches, the one with the longest prefix. This `/24` beats the default `/0`, but only for addresses in
`10.30.0.0/24` (`basics-ipv4-addressing`). Routes belong to a profile, so they are applied and removed with it.

This isn't a Linux habit. The standard for classless addressing makes it a rule for the whole Internet:
forwarding "is done on a longest-match basis"
([Request for Comments (RFC) 4632 §5.1](https://www.rfc-editor.org/rfc/rfc4632.html#section-5.1)). It lets you
state an exception without rewriting the rule. You keep "everything goes to the site router" and add one line for
the odd destination, as you would tell a mail room "send it all to the front desk, except parcels for Accounts".

Tying the route to a profile solves a different problem, as the lesson sees it. A route typed by hand outlives its
reason: nobody remembers why it is there, or which interface it was for. In a profile, the route arrives with the
interface that can use it and leaves with it too.

```show
title: "Two gateways, chosen by prefix length"
text: "Live: your pings to 10.30.0.1 on the srv1–r2 link, once Task 3 is done."
live: {link: "srv1:eth2", filter: ICMP, label: "ICMP", color: "#e8590c"}
tables:
  "srv1: ip route get 10.30.0.1":
    columns: [route, "matches?", prefix length]
    rows: []
simulate:
  - caption: "Without the static route, only the default route matches 10.30.0.1, so the packet goes to r1, which has no route there."
    tables: {"srv1: ip route get 10.30.0.1": {set: [["default via 192.168.1.1", "yes", "0"]]}}
    send: [{from: srv1, to: r1, label: "to 10.30.0.1", color: "#e8590c", drop: "no route at r1"}]
  - caption: "With 10.30.0.0/24 via 192.168.3.1, two routes match, and the longer prefix wins."
    tables: {"srv1: ip route get 10.30.0.1": {set: [["10.30.0.0/24 via 192.168.3.1", "yes", "24"]]}}
  - caption: "The echo request leaves eth2 to r2, which answers from the backup site's network."
    send: [{from: srv1, to: r2, label: "echo request", color: "#e8590c"}, {from: r2, to: srv1, label: "echo reply", color: "#c2255c", at: 1.2}]
```

```show
title: "srv1's two routes to 10.30.0.1"
text: "Step through Task 3's two ip route get lines: which of srv1's routes the kernel picks for one address."
simplifies: "Output from this lab's run, cut to the two routes that matter; the subnet routes for eth1 and eth2 are left out."
scene: {type: table, from: "hostnet-config-networkmanager Task 3 on srv1: ip route get 10.30.0.1 (this lab's run)"}
tables:
  "srv1's routes":
    columns: [route, prefix length, metric, "matches 10.30.0.1?"]
    rows:
      - ["default via 192.168.1.1", "/0", "100", "yes"]
  "ip route get 10.30.0.1":
    columns: [when, answer]
    rows: []
simulate:
  - caption: "Before Task 3, srv1 has one route that matches: the default route, which matches every address. So ip route get names r1, 192.168.1.1, which has no route to the backup site."
    tables: {"ip route get 10.30.0.1": {set: [[before, "via 192.168.1.1 dev eth1"]]}}
    mark: {"srv1's routes": {"default via 192.168.1.1": warn}, "ip route get 10.30.0.1": {before: warn}}
  - caption: "The backend profile adds 10.30.0.0/24 via 192.168.3.1 on eth2. NetworkManager gives it metric 101, the next number up for a second Ethernet device."
    tables: {"srv1's routes": {set: [["10.30.0.0/24 via 192.168.3.1", "/24", "101", "yes"]]}}
  - caption: "Now two routes match. The kernel takes the one with the longest prefix, /24, whatever the metric: the metric only decides between routes to the same prefix."
    tables: {"ip route get 10.30.0.1": {set: [[after, "via 192.168.3.1 dev eth2"]]}}
    mark: {"srv1's routes": {"default via 192.168.1.1": muted, "10.30.0.0/24 via 192.168.3.1": ok}, "ip route get 10.30.0.1": {after: ok}}
  - caption: "Only addresses in 10.30.0.0/24 change. Everything else still matches only the default route and goes to r1. The ping to 10.30.0.1 gets 2 of 2 replies."
    mark: {"srv1's routes": {"default via 192.168.1.1": null}}
```

The live card shows your Internet Control Message Protocol (ICMP) packets, the echo requests and replies `ping`
sends, on the `srv1`–`r2` link.

**Task 3.** Create a profile named `backend` for `eth2` with the address `192.168.3.10/24`, no gateway, the route
`10.30.0.0/24` via `192.168.3.1`, and IPv6 turned off:

```bash on:srv1
ip route get 10.30.0.1
nmcli connection add type ethernet con-name backend ifname eth2 \
  ipv4.method manual ipv4.addresses 192.168.3.10/24 ipv4.routes "10.30.0.0/24 192.168.3.1" \
  ipv6.method disabled
nmcli device
ip route get 10.30.0.1
ping -c2 -W1 10.30.0.1
```

What's new compared with Task 1:

- `ip route get 10.30.0.1`: asks the kernel which route it would use for that address, without sending
  anything (ip-route(8)). It runs before and after the change.
- No `ipv4.gateway`: this network carries only the one route, not a second default.
- `ipv4.routes "10.30.0.0/24 192.168.3.1"`: a static route, written as destination then next hop, in quotes
  because it contains a space (nm-settings-nmcli(5)).
- `ipv6.method disabled`: no IPv6 on `eth2` at all.
- No `nmcli connection up`: watch whether you need it.

```text
10.30.0.1 via 192.168.1.1 dev eth1 src 192.168.1.10 uid 0
Connection 'backend' (71ca2f15-7469-40e6-8798-4520cdeeb1d1) successfully added.
DEVICE  TYPE      STATE                   CONNECTION
eth1    ethernet  connected               lan
eth2    ethernet  connected               backend
10.30.0.1 via 192.168.3.1 dev eth2 src 192.168.3.10 uid 0
2 packets transmitted, 2 received, 0% packet loss, time 1022ms
```

Read the two `ip route get` lines side by side. Each names the next hop (`via`), the interface (`dev`), the
source address `srv1` would use (`src`) and the user the lookup was made for (`uid 0`, root). The `nmcli device`
output here shows only the two devices that matter.

### What happened

This time `nmcli connection add` was enough. `eth2` was free, and the new profile may connect automatically, so
NetworkManager activated it at once: `eth2` is `connected` to `backend`. Note that `eth1` now says `connected`,
not `connected (externally)`: NetworkManager made its configuration.

The route went into the keyfile as `route1=10.30.0.0/24,192.168.3.1`, and into the kernel as
`proto static metric 101`. NetworkManager gave the second Ethernet device the next metric up. `ip route get`
shows the kernel's choice change from `r1` to `r2` for that one destination, and only that one. The ping
crossed to `r2` and got 2 of 2 replies.

Finally, rebuild everything from disk once more and see both profiles come back:

```bash on:srv1
nmcli networking off; sleep 2; nmcli networking on; sleep 4
ip -br addr show eth1; ip -br addr show eth2; ip route
```

You should see `eth1` with both its addresses, `eth2` with `192.168.3.10/24`, and both the default route and
the route to `10.30.0.0/24`. Everything `srv1` needs is now on disk.

```quiz
question: "srv1 has a default route via 192.168.1.1 (metric 100) and 10.30.0.0/24 via 192.168.3.1 (metric 101). Which gateway does a packet to 10.30.0.1 use?"
choices:
  - text: "192.168.3.1, because the /24 route is more specific; metric only breaks ties between equal prefixes"
    correct: true
    why: "The kernel looks for the longest matching prefix first; the metric decides only among routes to the same prefix."
  - text: "192.168.1.1, because its metric is lower"
    why: "Metric is compared only between routes for the same destination prefix."
  - text: "Both, alternately"
    why: "That would need two routes for the same prefix with equal metric (multipath); these are different prefixes."
```

## Summary

- The kernel acts on what it holds now, and nothing writes that to disk. A network manager keeps the configuration
  in files and replays it at boot.
- You saw the hand-typed address disappear when the network was rebuilt, because no stored profile held it.
- A device that is connected (externally) is only being watched. Its profile is a temporary description that
  NetworkManager won't rebuild from.
- You created a profile for each network. Both keyfiles are under /etc, so they last, while a profile under /run is
  gone at the next boot.
- Adding a profile stores it, and activates it only if the device is free and the profile may connect automatically.
  Activating it explicitly is the safe habit.
- Modifying a profile changes the file and nothing else. The IPv6 address reached the interface only when you
  activated the profile again.
- The kernel picks the route with the longest matching prefix. The metric decides only between routes to the same
  prefix.
- A static route stored in a profile arrives and leaves with its interface. After the last rebuild, both profiles and
  the route to the backup site came back.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Network manager | a program that keeps the network configuration in files and replays them into the kernel | Running configuration and stored configuration |
| Device | an interface NetworkManager can manage | Devices, connections and profiles |
| Connection profile | a stored set of settings that can be applied to a device | Devices, connections and profiles |
| Active profile | the one profile applied to a device at the moment | Devices, connections and profiles |
| Keyfile | the small text file in which NetworkManager stores one profile | Keyfiles |
| Connected (externally) | the state of a device whose configuration NetworkManager found but didn't make | Part 1, The idea |
| Universally unique identifier (UUID) | the identifier by which NetworkManager tracks a profile, even if you rename it | Part 2, What happened |
| Metric | a route's cost; the lower one wins when two routes have the same destination | Part 2, What happened |
| Router advertisement | a message in which an IPv6 router tells hosts which network prefix to use | Part 2, What happened |
| Activation | applying a stored profile to its device, replacing the device's whole configuration | Part 3, What happened |
| Static route | a route you state yourself: a destination prefix and the next router to send to | Part 4, The idea |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check hostnet-config-networkmanager
```

## Security lens

- Keyfiles can hold Wi-Fi passwords and VPN secrets. So NetworkManager ignores any keyfile that someone other
  than root can read or write (nm-settings-keyfile(5)). `ls -l /etc/NetworkManager/system-connections/` should
  show `-rw-------` and owner root.
- Anyone who may change profiles controls where the server's traffic goes. A profile with a rogue gateway, or a
  static route for one prefix, redirects it quietly. `nmcli -f NAME,FILENAME connection show` and the files'
  times show what changed and when.
- On a server, keep the profile count small. `no-auto-default=*` (this lab sets it) stops NetworkManager making
  a "Wired connection" profile, with DHCP, for every new interface it sees. That default is kind to a laptop
  owner, who plugs in a cable and is online. Dan Williams calls it "not ideal on large systems with many NICs"
  (network interface cards): there, a port nobody configured should stay silent, not ask the nearest DHCP
  server for an address ([Williams, 2015](https://blogs.gnome.org/dcbw/?p=797)).

## Further consideration

1. NetworkManager activates profiles by itself when a device appears. On a server with ten interfaces and
   profiles for some of them, how would you make sure an interface you didn't plan for stays unconfigured?
2. RHEL used to keep its network configuration in `ifcfg` files under `/etc/sysconfig/network-scripts`. Why might a
   project move to a format whose keys match its own command line one to one?

## Reference

- [nmcli(1)](https://networkmanager.dev/docs/api/latest/nmcli.html): `device`, `connection add`, `modify`, `up`, `device reapply`, `networking off|on`, `-f`, `-g` (Parts 1–4)
- [nm-settings-keyfile(5)](https://networkmanager.dev/docs/api/latest/nm-settings-keyfile.html): keyfile directories in `/etc`, `/usr/lib` and `/run`; root-only files (Concepts, Part 1, Security lens)
- [nm-settings-nmcli(5)](https://networkmanager.dev/docs/api/latest/nm-settings-nmcli.html): the UUID, the default route metric, `ipv4.method`, `ipv4.addresses`, `ipv4.gateway`, `ipv4.routes`, `ipv4.route-metric`, `ipv6.method`, `connection.autoconnect` (Parts 2–4)
- [NetworkManager.conf(5)](https://networkmanager.dev/docs/api/latest/NetworkManager.conf.html): `unmanaged-devices`, `no-auto-default` (Part 1, Security lens)
- [ip(8)](https://man7.org/linux/man-pages/man8/ip.8.html): `-br` (brief output) (Part 1)
- [ip-address(8)](https://man7.org/linux/man-pages/man8/ip-address.8.html): `scope global`, `noprefixroute`, `valid_lft` and `preferred_lft` (Part 3)
- [ip-route(8)](https://man7.org/linux/man-pages/man8/ip-route.8.html): `ip route get`, `proto`, `scope`, `src`, `metric`, `pref` (Parts 2–4)
- [ping(8)](https://man7.org/linux/man-pages/man8/ping.8.html): `-c` and `-W` (Parts 1–4)
- Lubomir Rintel, ["From ifcfg to keyfiles: modernizing NetworkManager configuration in Fedora Linux 36"](https://fedoramagazine.org/converting-networkmanager-from-ifcfg-to-keyfiles/), Fedora Magazine, April 29, 2022: why boot scripts stopped being enough, why the keyfile format exists (Introduction, Concepts)
- NetworkManager project, ["Cooperation"](https://wiki.gnome.org/Projects/NetworkManager/Cooperation), GNOME wiki: leaving configuration made outside NetworkManager untouched (Part 1)
- Dan Williams, ["NetworkManager for Administrators Part 1"](https://blogs.gnome.org/dcbw/?p=797), Dan Williams' blog, February 16, 2015: files loaded on request, automatic profiles on large systems, and why the files are no longer watched (Part 3 and its Going deeper, Security lens)
- [RFC 4632, Classless Inter-domain Routing](https://www.rfc-editor.org/rfc/rfc4632.html#section-5.1), §5.1: the longest-match rule (Part 4)
- [RHEL 9, "Configuring and managing networking"](https://docs.redhat.com/en/documentation/red_hat_enterprise_linux/9/html-single/configuring_and_managing_networking/index), Red Hat: NetworkManager manages a host's connections by default (Introduction)
- [Debian Reference, chapter 5, Network setup](https://www.debian.org/doc/manuals/debian-reference/ch05.en.html): NetworkManager brings up the interfaces on a Debian desktop (Introduction)
