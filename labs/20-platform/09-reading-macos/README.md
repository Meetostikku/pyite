# macOS networking

If you're reading this on a Mac, PYITE itself is running on macOS: the labs live in a Linux virtual machine (VM), and your Mac's network stack carries every byte between that VM, your browser and the internet. Open Terminal and type `ip addr`, and you get "command not found". The Mac's tools are older cousins of the Linux ones, inherited from the Berkeley Software Distribution (BSD) Unix family, plus a layer of Apple tools that manage Wi-Fi, Virtual Private Networks (VPNs) and laptops that change networks ten times a day.

This reading maps the Linux tools you used in `platform-linux-stack` and `platform-linux-namespaces` onto their macOS equivalents, explains the Apple-specific machinery (the configuration daemon, scoped routing, the Network Extension framework) that has no Linux twin, and shows where each tool fits when you troubleshoot a Mac. It is a reading rather than a lab because PYITE's labs run in Linux containers; but unlike the other readings in this module, you can try most commands here in your own Terminal. They only *read* state unless they start with `sudo`, and you should keep it that way on a machine you depend on. The facts come from Apple's manual pages (`man netstat`, `man route`, `man pfctl`, `man networksetup`, `man scutil`), the Apple Developer documentation and Apple's open-source XNU (X is Not Unix) kernel, named in the Reference list.

## Concepts for this lesson

- **XNU** is the macOS kernel: Apple describes it as a hybrid kernel combining the Mach kernel from Carnegie Mellon University with components from FreeBSD and the IOKit driver framework. The network stack lives in its BSD layer (the `bsd/` directory of the source): sockets, the Internet Protocol (IP) and Transmission Control Protocol (TCP) code, the routing table, and the `ifconfig`, `netstat` and `route` commands all come from there.
- **BSD tools versus Linux iproute2.** Linux replaced its BSD-style tools (`ifconfig`, `route`, `arp`, `netstat`) with one command, `ip`, plus `ss`, years ago. macOS never did. So the old tools on a Mac are current and maintained; the same names on Linux are deprecated.
- **`mbuf`** is the BSD kernel's packet buffer, the counterpart of the Linux `sk_buff` from `platform-linux-stack`. `netstat -m` reports how many are in use.
- **configd** is the system configuration daemon. It watches interfaces, Dynamic Host Configuration Protocol (DHCP) leases, Domain Name System (DNS) settings, Wi-Fi and VPNs, and writes the current network state into a key-value **dynamic store**. Apps and the system read it there. On Linux, the closest thing is NetworkManager or systemd-networkd, but configd is far more central: macOS has no `/etc/network/interfaces` to edit.
- **Network services** are Apple's unit of configuration: "Wi-Fi", "Thunderbolt Bridge", "Ethernet". Each service binds a hardware port to settings (DHCP or manual, DNS servers, proxies), and the services are kept in a **service order** that decides which one is primary.

## The Linux tools you know, on macOS

| Question | Linux | macOS |
|---|---|---|
| Interfaces and addresses | `ip -br addr`, `ip link` | `ifconfig`, `ifconfig en0`; `ipconfig getifaddr en0` for one address |
| Hardware ports and services | — | `networksetup -listallhardwareports`, `networksetup -listnetworkserviceorder` |
| Routing table | `ip route` | `netstat -rn` (`-f inet` or `-f inet6` for one family) |
| Which route for this destination? | `ip route get 1.1.1.1` | `route -n get 1.1.1.1` |
| Add a route | `ip route add` | `sudo route -n add -net 10.9.0.0/16 192.168.1.1` |
| Watch routing changes live | `ip monitor route` | `route -n monitor` |
| Address Resolution Protocol (ARP) cache | `ip neigh` (IPv4) | `arp -an` |
| IPv6 neighbours (Neighbor Discovery, ND) | `ip -6 neigh` | `ndp -an` |
| Sockets and listeners | `ss -tlnp`, `ss -tan` | `netstat -an -p tcp`, `lsof -nP -iTCP -sTCP:LISTEN` |
| Per-process live traffic | `nethogs`, `ss -tip` | `nettop` |
| Protocol counters | `nstat`, `netstat -s` | `netstat -s`, `netstat -s -p tcp` |
| Interface counters and rate | `ip -s link`, `sar -n DEV 1` | `netstat -i`, `netstat -I en0 -w 1` |
| Packet buffers | `/proc/net/sockstat`, `ss -m` | `netstat -m` (mbuf usage) |
| Kernel tunables | `sysctl net.ipv4.tcp_rmem` | `sysctl net.inet.tcp`, `sysctl net.inet.ip.forwarding` |
| DNS configuration | `resolvectl status` | `scutil --dns` |
| DNS lookup the way apps do it | `getent hosts`, `resolvectl query` | `dscacheutil -q host -a name example.com` |
| Firewall rules | `nft list ruleset` | `sudo pfctl -s rules`, `sudo pfctl -s nat`, `sudo pfctl -s state` |
| Packet capture | `tcpdump -i eth1` | `tcpdump -i en0`; `tcpdump -i pktap,en0 -k` adds the process name |
| Virtual LAN (VLAN) and bond interfaces | `ip link add link eth0 name eth0.10 type vlan id 10` | `networksetup -createVLAN`, `networksetup -createBond`; or `ifconfig vlan0 create` |
| Namespaces | `ip netns` | none: macOS has no network namespaces |
| Network quality | `iperf3` | `networkQuality` (built in) |

Three habits from Linux need adjusting. `netstat -an` on a Mac shows sockets, but its process column appears only with `-v` on recent releases, so `lsof -i` is the usual way to find which program owns a port. Changes made with `ifconfig` or `route` work instantly but are not saved: configd may overwrite them the next time the network changes, so persistent changes go through `networksetup` or System Settings. And `/etc/resolv.conf` exists, but most macOS programs ignore it, as the next section explains.

```show
title: A route added by hand doesn't survive configd
text: You add a route for 10.9.0.0/16 via 192.168.1.1 on a Mac, then the Wi-Fi reconnects.
simplifies: configd and the routing table are drawn as two boxes; the Wi-Fi network is one host.
tables:
  "netstat -rn (excerpt)":
    columns: [Destination, Gateway, Flags, Netif]
    rows:
      - [default, 192.168.1.1, UGScg, en0]
stage:
  nodes:
    you: {at: [100, 220], kind: host, label: sudo route -n add}
    rt: {at: [450, 220], kind: router, label: kernel routing table}
    cd: {at: [800, 100], kind: host, label: configd}
    wifi: {at: [800, 340], kind: switch, label: Wi-Fi en0}
  links: [you-rt, cd-rt, cd-wifi]
simulate:
  - caption: The route works at once.
    send: [{from: you, to: rt, label: add 10.9.0.0/16, color: "#2b8a3e"}]
    tables: {"netstat -rn (excerpt)": {set: [["10.9/16", 192.168.1.1, UGSc, en0]]}}
  - caption: Wi-Fi drops and reconnects. configd learns the new state and rebuilds the routes it owns.
    send: [{from: wifi, to: cd, label: link change, color: "#1c7ed6"}, {from: cd, to: rt, label: rebuild routes, color: "#1c7ed6", at: 0.5}]
  - caption: Your route is gone. Use networksetup -setadditionalroutes to make configd own it.
    tables: {"netstat -rn (excerpt)": {del: ["10.9/16"]}}
```

If you miss `ip`, the Homebrew package `iproute2mac` provides an `ip` command that translates into the macOS tools; it is a wrapper, not the Linux code.

```quiz
question: "Which macOS command answers the Linux question ip route get 1.1.1.1?"
choices:
  - text: "route -n get 1.1.1.1"
    correct: true
    why: "It shows the route, gateway and egress interface the kernel would choose."
  - text: "netstat -rn"
    why: "That prints the whole table; you'd have to do the longest-prefix match yourself."
  - text: "scutil --nwi"
    why: "That shows the primary interface, not a per-destination lookup."
```

```quiz
question: "How do you find which program listens on TCP port 8080 on a Mac?"
choices:
  - text: "lsof -nP -iTCP -sTCP:LISTEN"
    correct: true
    why: "lsof shows the owning process; plain netstat -an doesn't."
  - text: "ss -tlnp"
    why: "ss is a Linux tool; macOS doesn't have it."
  - text: "ip netns"
    why: "macOS has no network namespaces, and that wouldn't show sockets."
```

## Reading the macOS routing table

`netstat -rn` prints a table with columns Destination, Gateway, Flags, Netif (the egress interface) and Expire. The flags are the part Linux doesn't have:

| Flag | Meaning |
|---|---|
| `U` | Route is up |
| `G` | Destination is behind a gateway (next hop) rather than directly connected |
| `H` | Host route (a single address) |
| `S` | Static, added by hand or by configd |
| `C` / `c` | Cloning: generates per-destination host entries (the BSD way of holding neighbour and path information) |
| `W` | Was cloned from a cloning route |
| `g` | Destination of global scope (not link-local) |
| `L` | Holds a link-layer (Media Access Control, MAC) address: an ARP or ND entry |
| `I` | Interface-scoped: used only for traffic bound to that interface |
| `i` | The route holds a reference to its interface |
| `r` | The destination is a default router |
| `D` / `M` | Created / modified dynamically by an Internet Control Message Protocol (ICMP) redirect |
| `R` / `B` | Reject (host or net unreachable) / blackhole (silently drop) |

The full list is in `man netstat`, with each letter's kernel name (`RTF_CLONING`, `RTF_IFSCOPE` and so on).

The cloned host entries are the biggest visual difference. A Linux `ip route` shows only prefixes; the BSD table also shows a host route per neighbour and per recently used destination, with its link-layer address. That's because BSD keeps the neighbour cache in the routing table itself, where Linux keeps a separate neighbour table.

<details class="deeper"><summary>Going deeper: how XNU resolves and ages an ARP entry</summary>

The plain idea: a neighbour entry is a host route with a timer, and a few kernel variables decide how long it lives and what happens when nobody answers. These come from XNU's `bsd/netinet/in_arp.c`, and each is readable with `sysctl net.link.ether.inet`:

| Variable (`sysctl` name) | Default in the source | What it does |
|---|---|---|
| `max_age` | 1200 s (20 minutes) | How long a resolved entry stays valid |
| `maxtries` | 5 | ARP requests sent for an unresolved address before giving up |
| `host_down_time` | 20 s | After `maxtries` unanswered requests the entry gets the `R` (reject) flag for this long, so sends fail at once with "host is down" instead of waiting again |
| `maxhold` | 16 | Packets queued per unresolved entry while waiting for the reply; when full, the oldest is dropped |
| `maxhold_total` | 1024 | Packets queued across all unresolved entries |
| `arp_unicast_lim` | 3 | Unicast refresh probes sent to the known MAC address before falling back to a broadcast request |

So if you ping an address on your subnet that doesn't exist, the routing table briefly shows a host route for it with the `R` flag: that is the reject period, not a route anyone configured.

</details>

```show
title: A cloning route creates a host entry per neighbour
text: A Mac on 192.168.1.0/24 (en0) talks with its gateway 192.168.1.1 for the first time.
simplifies: One subnet and one neighbour; the MAC address is an example.
tables:
  "netstat -rn -f inet (excerpt)":
    columns: [Destination, Gateway, Flags, Netif]
    rows:
      - [192.168.1, link#11, UCS, en0]
stage:
  nodes:
    mac: {at: [150, 220], kind: host, label: Mac en0}
    sw: {at: [500, 220], kind: switch, label: Wi-Fi LAN}
    gw: {at: [850, 220], kind: router, label: gateway 192.168.1.1}
  links: [mac-sw, sw-gw]
simulate:
  - caption: The subnet route has the C flag (cloning). The Mac sends an ARP request for 192.168.1.1.
    send: [{path: [mac, sw, gw], label: ARP who-has 192.168.1.1, color: "#1c7ed6", pdu: {proto: ARP request, Target IP: 192.168.1.1, Sender IP: 192.168.1.20}}]
  - caption: The reply arrives with the gateway's MAC address.
    send: [{path: [gw, sw, mac], label: ARP reply, color: "#c2255c", pdu: {proto: ARP reply, Sender IP: 192.168.1.1, Sender MAC: "a4:91:b1:0c:22:01"}}]
  - caption: The cloning route generates a host entry with flags W (was cloned) and L (holds a link-layer address). On Linux that would live in ip neigh, not ip route.
    tables: {"netstat -rn -f inet (excerpt)": {set: [[192.168.1.1, "a4:91:b1:0c:22:01", UHLWIir, en0]]}}
```

### Scoped routing: several default routes at once

A Linux host normally has one default route per routing table, and you met policy routing in `platform-linux-namespaces` when you needed more. A Mac laptop with Wi-Fi and Ethernet both connected has a default route on *each*, and macOS keeps them all. One is the **primary** default route, used by ordinary traffic. The others carry the `I` (interface-scoped) flag: a socket that has been bound to an interface, for example by an app that asked for Wi-Fi specifically, uses the scoped route for that interface, and nothing else does.

```show
title: Two default routes, one primary
text: A Mac has Ethernet en7 (gateway 192.168.1.1, first in service order) and Wi-Fi en0 (gateway 10.0.0.1) both connected.
simplifies: Two gateways and one internet server.
stage:
  nodes:
    mac: {at: [150, 220], kind: host, label: Mac}
    gw1: {at: [500, 80], kind: router, label: en7 gw 192.168.1.1}
    gw2: {at: [500, 360], kind: router, label: en0 gw 10.0.0.1}
    srv: {at: [850, 220], kind: host, label: web server}
  links:
    - {a: mac, b: gw1, label: en7}
    - {a: mac, b: gw2, label: en0}
    - gw1-srv
    - gw2-srv
simulate:
  - caption: An ordinary socket uses the primary default route, via egress interface en7, because Ethernet is first in the service order.
    send: [{path: [mac, gw1, srv], label: ordinary socket, color: "#e8590c"}]
  - caption: An app that bound its socket to en0 uses the scoped default (flag I) via en0. Nothing else does.
    send: [{path: [mac, gw2, srv], label: socket bound to en0, color: "#c2255c"}]
  - caption: Unplug Ethernet and configd makes en0's default primary. Ordinary traffic moves at once, without touching a route.
    links: {mac:gw1: down}
    send: [{path: [mac, gw2, srv], label: ordinary socket, color: "#2b8a3e"}]
```

```mermaid
flowchart TB
  APP["ordinary socket"] --> PRI["primary default<br/>via en7 (Ethernet)"]
  BOUND["socket bound to en0"] --> SC["scoped default<br/>via en0 (Wi-Fi), flag I"]
  PRI --> GW1["192.168.1.1"]
  SC --> GW2["10.0.0.1"]
  SO["service order<br/>(configd)"] -.->|"chooses"| PRI
```

The primary interface is chosen by the service order and by which services are actually connected. `scutil --nwi` prints the network information summary: the primary interface per address family and the reachability of each interface. This is how a Mac switches from Wi-Fi to Ethernet the moment you plug in a cable without dropping its Wi-Fi association: the routes stay, only the primary changes.

```quiz
question: "netstat -rn shows two default routes, UGScg on en7 and UGScIg on en0. Which does a normal web request use?"
choices:
  - text: "The one without I, on en7"
    correct: true
    why: "I marks an interface-scoped route, used only by sockets bound to that interface."
  - text: "The one on en0, because it was added last"
    why: "Order of addition doesn't decide; the service order picks the primary."
  - text: "Both, load-shared"
    why: "macOS doesn't load-share across the two; one is primary."
```

```quiz
question: "Why does a Mac's netstat -rn show entries with an L flag and a MAC address as gateway?"
choices:
  - text: "BSD keeps the neighbour (ARP and ND) cache in the routing table as cloned host routes"
    correct: true
    why: "Linux keeps them separately, in ip neigh."
  - text: "They are static routes added by configd"
    why: "L means it holds a link-layer address, not that it's static."
  - text: "They are routes learned from the VPN"
    why: "VPN routes point at utun, not at MAC addresses."
```

```quiz
question: "Which command shows which interface is currently primary for IPv4?"
choices:
  - text: "scutil --nwi"
    correct: true
    why: "It prints the network information summary, including the primary interface per family."
  - text: "ifconfig en0"
    why: "That shows one interface's addresses, not which is primary."
  - text: "pfctl -s state"
    why: "That's the firewall's state table."
```

## configd, the dynamic store and DNS

configd collects state from every source (interfaces, DHCP, Wi-Fi, VPN clients) into the dynamic store, under keys such as `State:/Network/Global/IPv4`, `State:/Network/Service/<id>/DNS` and `Setup:/Network/Service/<id>`. `scutil` is its command-line interface. Run `scutil` alone for an interactive prompt, then `show State:/Network/Global/IPv4` to see the primary interface, the primary service identifier and the default router, or `list` to see all keys. The `--dns`, `--nwi`, `--proxy` and `--nc list` options print the most useful views directly.

```mermaid
flowchart LR
  DHCP["DHCP client"] --> CD["configd<br/>dynamic store"]
  WIFI["Wi-Fi"] --> CD
  VPN["VPN client"] --> CD
  NS["networksetup /<br/>System Settings"] --> CD
  CD --> RT["routing table<br/>and interfaces"]
  CD --> RES["DNS resolver<br/>configuration"]
  RES --> MDR["mDNSResponder"]
  APPS["applications"] --> MDR
```

**DNS on a Mac.** Applications don't read `/etc/resolv.conf`; they ask the system resolver, served by the `mDNSResponder` daemon, which handles unicast Domain Name System (DNS) and multicast DNS (the `.local` names Bonjour uses). `scutil --dns` shows the real configuration: a numbered list of **resolvers**, each with nameservers, an optional search domain, and sometimes a `domain` it applies to. That per-domain routing is how a corporate VPN can have `corp.example.com` names resolved by an internal server while every other name uses the Wi-Fi's DNS server: a "split DNS" setup. You can add your own per-domain resolver by creating a file under `/etc/resolver/` named after the domain (see `man 5 resolver`). `mDNSResponder` listens on User Datagram Protocol (UDP) port 5353 for multicast DNS, queries on behalf of programs and keeps a cache of the replies.

<details class="deeper"><summary>Going deeper: how the system resolver picks a resolver</summary>

`man 5 resolver` calls the dispatcher the "Super" DNS client: it routes each query to one of several resolver clients. For a qualified name it picks the client whose domain matches the most components of the name. With clients `a.b.c` and `b.c`, the name `x.a.b.c` goes to `a.b.c`, and `x.y.b.c` goes to `b.c`. A name that matches no client uses the default client, the first one `scutil --dns` lists, which corresponds to `/etc/resolv.conf`. `man scutil` calls the others "supplemental" configurations: those with a domain are used for names in that domain.

When two clients serve the same domain, the one with the lower `search_order` is asked first. A file in `/etc/resolver/` takes these keywords, among others:

| Keyword | Meaning |
|---|---|
| `nameserver` | A server address, up to three, asked in order; a trailing `.port` sets a port |
| `port` | Port for this resolver (default 53) |
| `domain` | Needed only when two clients share a domain; otherwise the file name is the domain |
| `search_order` | Order among clients for the same domain, ascending |
| `timeout` | Total time allowed for one resolution, divided across servers and retries |

The same page says `/etc/resolv.conf` is maintained automatically by macOS and shouldn't be edited by hand: changes belong in the network settings.

</details>

```show
title: Split DNS on a Mac follows per-domain resolvers
text: On a company VPN, scutil --dns lists resolver 1 (Wi-Fi, 192.168.1.1) and resolver 2 (domain corp.example.com, 10.9.0.53).
simplifies: mDNSResponder is drawn as one box; the two DNS servers are the only servers.
stage:
  nodes:
    app: {at: [100, 220], kind: host, label: Safari}
    mdr: {at: [400, 220], kind: router, label: mDNSResponder}
    pub: {at: [800, 80], kind: host, label: Wi-Fi DNS 192.168.1.1}
    corp: {at: [800, 360], kind: host, label: corp DNS 10.9.0.53}
  links: [app-mdr, mdr-pub, mdr-corp]
simulate:
  - caption: Safari asks the system resolver for intranet.corp.example.com. The name matches resolver 2's domain, so the query goes via the VPN with destination 10.9.0.53.
    send: [{from: app, to: mdr, label: intranet.corp.example.com, color: "#e8590c"}, {from: mdr, to: corp, label: DNS query, color: "#e8590c", at: 0.5, pdu: {proto: DNS query, Name: intranet.corp.example.com, Type: A, Resolver: 10.9.0.53}}]
  - caption: Any other name, such as example.com, uses resolver 1 with destination 192.168.1.1.
    send: [{from: app, to: mdr, label: example.com, color: "#e8590c"}, {from: mdr, to: pub, label: DNS query, color: "#e8590c", at: 0.5}]
  - caption: nslookup skips all this. It reads /etc/resolv.conf, sends the intranet name with destination 192.168.1.1, and gets no answer.
    send: [{from: mdr, to: pub, label: "nslookup intranet...", color: "#c92a2a", drop: name unknown}]
```

This is why `dig` and `nslookup` can disagree with what a browser sees on a Mac: they read `/etc/resolv.conf` and query one server directly, while apps follow the full resolver list. `dscacheutil -q host -a name <name>` asks the system resolver the way apps do.

```quiz
question: "On a VPN, nslookup intranet.corp.example.com fails but Safari opens the page. Why?"
choices:
  - text: "Safari uses the system resolver's per-domain resolver for corp.example.com; nslookup reads /etc/resolv.conf"
    correct: true
    why: "Only the system resolver follows configd's resolver list."
  - text: "Safari caches the page"
    why: "Caching doesn't explain why nslookup fails for a name Safari resolves."
  - text: "pf blocks nslookup"
    why: "Both send DNS; the difference is which server they ask."
```

```quiz
question: "How do you make names under lab.example.net resolve through 10.1.1.53 on a Mac without a VPN?"
choices:
  - text: "Create /etc/resolver/lab.example.net naming nameserver 10.1.1.53"
    correct: true
    why: "Files there become per-domain resolvers for the system resolver."
  - text: "Edit /etc/resolv.conf"
    why: "Apps don't read it, and configd may rewrite it."
  - text: "Add a static route for 10.1.1.53"
    why: "A route doesn't tell the resolver which domain's queries use that server."
```

## Packet Filter (`pf`) and the Application Firewall

macOS has two firewalls that work at different layers.

**`pf`** is the packet filter that came from OpenBSD and was ported into the macOS kernel. It is the closest thing to `nftables` on a Mac: rules match on addresses, ports, protocols and interfaces, it tracks connection state, and it can do Network Address Translation (NAT) and redirection. Its configuration file `/etc/pf.conf` loads **anchors** (named sub-rulesets), including Apple's `com.apple` anchor; on macOS 26 `/etc/pf.anchors/com.apple` defines anchor points for AirDrop and the Application Firewall, and the comments in `/etc/pf.conf` say other system services add anchors while they run.

The same comments say the ruleset is loaded at startup but `pf` is *not* enabled automatically: each component that needs it enables it with `pfctl -E`, which increments a reference count, and releases it with `pfctl -X`, so `pf` turns off only when the last user lets go. `sudo pfctl -s References` lists which processes hold a reference. `sudo pfctl -s info` shows whether it is enabled and its counters, and `sudo pfctl -a com.apple -s rules` lists one anchor's rules.

| | `nftables` (`services-reading-netfilter-conntrack`) | `pf` on macOS |
|---|---|---|
| Rule order | First matching rule with a verdict (`accept`, `drop`) decides | **Last** matching rule decides, unless a rule says `quick` |
| Grouping | Tables and chains attached to hooks | Anchors loaded from the main ruleset |
| State | `ct state established,related accept` | `keep state` (the default for `pass` rules) |
| NAT | `snat`, `dnat`, `masquerade` in a `nat` chain | `nat on en0 from <net> to any -> (en0)`, `rdr` for redirection |
| Show state table | `conntrack -L` | `pfctl -s state` |

The last-match rule is the classic trap for anyone coming from `nftables` or a router access control list (ACL): a broad `block` near the end of the file overrides an earlier specific `pass`, unless the `pass` uses `quick`. And if no rule matches at all, `pf` passes the packet.

<details class="deeper"><summary>Going deeper: how pf handles a packet, state first</summary>

The plain idea: `pf` checks its state table before it reads any rule, and a packet that belongs to a known connection skips the rules altogether. `man 5 pf.conf` describes it step by step:

1. **State lookup.** If the packet matches a state entry, it passes without rule evaluation. For TCP the match also checks sequence numbers (and timestamps if a `scrub reassemble tcp` rule applies): a packet outside the expected window is dropped, which defeats spoofed packets that guess the addresses and ports but not the sequence numbers. ICMP errors and echo replies are matched to their states too.
2. **Rules, first to last.** Without a state, every rule is evaluated and the last match decides; `quick` makes a matching rule final. No match means pass.
3. **State creation.** A `pass` rule creates state unless it says `no state`. TCP rules default to `flags S/SA`: of the synchronise (SYN) and acknowledgement (ACK) flags only SYN may be set, so only a connection's first SYN creates state. A `pass` added while a connection is already open therefore doesn't adopt it unless the rule says `flags any`.
4. **Block action.** `block` drops silently by default; `block return-rst` answers TCP with a reset instead, globally via `set block-policy` or per rule.

Each state has a timeout named after its phase: `tcp.first`, `tcp.opening` (before the destination ever answers), `tcp.established`, `tcp.closing` (after the first finish, FIN, segment), `tcp.finwait` and `tcp.closed`; UDP has `udp.first`, `udp.single` (only the source has sent) and `udp.multiple` (both have). Every packet that matches a state resets its timer. Timeouts also shrink as the table fills: by default, scaling starts at 60% of the state limit and reaches zero at 120%. `sudo pfctl -s timeouts` and `sudo pfctl -s memory` show the values in force.

The file itself has a required order, enforced by `pfctl` unless you `set require-order no`: options, normalization (`scrub`), queueing, translation (`nat`, `rdr`), then filtering.

</details>

```show
title: In pf the last matching rule wins
text: pf.conf has pass in proto tcp to port 22 near the top and block in all at the bottom. An SSH (Secure Shell) connection arrives.
simplifies: The ruleset is drawn as three steps a packet passes through.
stage:
  nodes:
    cli: {at: [100, 220], kind: host, label: SSH client}
    r1: {at: [350, 220], kind: switch, label: pass in port 22}
    r2: {at: [600, 220], kind: switch, label: block in all}
    mac: {at: [880, 220], kind: host, label: Mac sshd}
  links: [cli-r1, r1-r2, r2-mac]
simulate:
  - caption: The packet matches the pass rule, but pf keeps evaluating, because it's not quick.
    send: [{from: cli, to: r1, label: TCP dst port 22, color: "#e8590c", pdu: {proto: TCP, Dst port: "22", Flags: SYN}}]
  - caption: block in all matches too. It is the last match, so it decides, and the SYN is dropped.
    send: [{from: r1, to: r2, label: TCP dst port 22, color: "#e8590c", drop: last match is block}]
  - caption: With pass in quick proto tcp to port 22, evaluation stops at the first rule and SSH gets in.
    send: [{path: [cli, r1, r2, mac], label: quick pass, color: "#2b8a3e"}]
```

**The Application Firewall** (System Settings → Network → Firewall) is different. It decides per *application* whether a program may accept incoming connections, not by address or port; it can automatically allow built-in and downloaded software that is signed, and asks you when an unlisted app tries to accept a connection. "Stealth mode" stops the Mac answering ICMP probes and port scans. Its command-line tool is `/usr/libexec/ApplicationFirewall/socketfilterfw`, with options like `--getglobalstate`, `--listapps`, `--getallowsigned` and `--getstealthmode`. Apple documents its settings only for incoming connections; it offers no outbound rules. It runs whether or not you have enabled `pf` yourself.

```quiz
question: "What does the quick keyword do on a pf rule?"
choices:
  - text: "Stops evaluation at that rule if it matches, so it decides"
    correct: true
    why: "Without quick, a later matching rule overrides it."
  - text: "Makes the rule stateless for speed"
    why: "State is controlled by keep state, not quick."
  - text: "Moves the rule to the top of the file"
    why: "It doesn't move anything; it ends evaluation on a match."
```

```quiz
question: "pf is off, yet an app can't accept incoming connections. What's the likely cause?"
choices:
  - text: "The Application Firewall blocks that app, judged by its code signature"
    correct: true
    why: "It decides per application, separately from pf; check socketfilterfw --listapps."
  - text: "A pf anchor is still loaded"
    why: "With pf disabled, no anchor rules are evaluated."
  - text: "The scoped default route"
    why: "Routing doesn't stop an app accepting connections."
```

## VPNs and the Network Extension framework

Older macOS releases let third-party VPN and firewall vendors load **network kernel extensions** that hooked directly into the stack, much as Linux kernel modules do. Apple deprecated those starting with macOS 10.15 Catalina in favour of the **Network Extension** framework, where the vendor's code runs as a *system extension* in user space and the kernel calls into it through defined interfaces. A crashing VPN client can then no longer crash the kernel, and the user approves each extension in System Settings.

The framework defines provider types, each a different hook point:

| Provider | What it does | Linux comparison |
|---|---|---|
| Packet tunnel provider (`NEPacketTunnelProvider`, macOS 10.11 and later) | Reads whole IP packets from the tunnel's virtual interface (`utun`) through its packet flow, encapsulates them and sends them over its own connection | A VPN daemon reading a `tun` device (OpenVPN, WireGuard userspace) |
| App proxy provider (macOS 10.11 and later) | Receives individual TCP and UDP flows of selected apps (per-app VPN) | No direct equivalent; closest is policy routing by user or cgroup |
| Content filter (`NEFilterDataProvider`, `NEFilterPacketProvider`, macOS 10.15 and later) | Inspects flows or packets and allows or drops them | `nftables` with a userspace queue (`nfqueue`) |
| DNS proxy provider (macOS 10.15 and later) | Handles every DNS query of the system | A local resolver such as `systemd-resolved` |
| Transparent proxy (macOS 11 and later) | Receives flows for chosen destinations without being a VPN | `nftables` `tproxy` |

```mermaid
sequenceDiagram
  participant A as app socket
  participant K as kernel (XNU)
  participant U as utun3
  participant P as packet tunnel provider
  participant N as en0 (Wi-Fi)
  A->>K: TCP segment, dst 10.9.1.20
  K->>U: route 10.9.0.0/16 via utun3
  U->>P: whole IP packet
  P->>N: encrypted UDP, dst VPN server
```

When a VPN connects, its provider asks configd for routes and DNS settings: either a "full tunnel" (a default route via `utun`) or a "split tunnel" (only the company's prefixes via `utun`, plus a scoped resolver for the company domain). You see the result with `netstat -rn` (routes with `utun3` as the Netif column) and `scutil --dns` (a resolver for the VPN's domain). Apple's built-in VPN client supports Internet Key Exchange version 2 (IKEv2) and IPsec, and lists configurations with `scutil --nc list`; most other VPNs, including WireGuard and corporate clients, arrive as Network Extension apps. Expect several `utun` interfaces even with no VPN running, because system services use them too.

```show
title: A split-tunnel packet through utun
text: A company VPN routes only 10.9.0.0/16 via utun3. An app opens TCP with destination 10.9.1.20.
simplifies: The kernel, utun3 and the provider are drawn as a chain; the VPN server is one host.
stage:
  nodes:
    app: {at: [100, 220], kind: host, label: app socket}
    k: {at: [300, 220], kind: router, label: kernel (XNU)}
    utun: {at: [500, 100], kind: switch, label: utun3}
    prov: {at: [700, 100], kind: host, label: packet tunnel provider}
    en0: {at: [700, 340], kind: switch, label: en0 (Wi-Fi)}
    vpn: {at: [900, 220], kind: host, label: VPN server}
  links: [app-k, k-utun, utun-prov, prov-en0, k-en0, en0-vpn]
simulate:
  - caption: The kernel looks up 10.9.1.20 and matches 10.9.0.0/16 via utun3, so the egress interface is utun3.
    send: [{path: [app, k, utun], label: "dst 10.9.1.20", color: "#e8590c"}]
  - caption: The packet tunnel provider reads the whole IP packet on utun3, encrypts it and sends it over its own UDP connection out of en0.
    send: [{path: [utun, prov, en0, vpn], label: encrypted UDP, color: "#e8590c", pdu: {proto: UDP, Dst: VPN server, Inner dst: 10.9.1.20, Egress: en0}}]
  - caption: Traffic with any other destination doesn't match a utun route and leaves directly on en0. That's the split tunnel.
    send: [{path: [k, en0], label: "dst 93.184.216.34", color: "#c2255c"}]
```

```quiz
question: "On a split-tunnel VPN, one company subnet is unreachable while others work. What do you check first?"
choices:
  - text: "netstat -rn or route -n get for that address, to see whether a route via utun covers it"
    correct: true
    why: "A split tunnel only carries the prefixes it installed."
  - text: "The Application Firewall"
    why: "That controls which apps accept incoming connections, not outbound routing."
  - text: "pfctl -s state"
    why: "A missing route, not firewall state, is the usual cause."
```

```quiz
question: "Where does a packet tunnel provider get the packets it encrypts?"
choices:
  - text: "From a virtual utun interface, as whole IP packets"
    correct: true
    why: "The kernel routes into utun, and the provider reads it like a VPN daemon reads a Linux tun device."
  - text: "From a kernel extension hooked into the stack"
    why: "Apple deprecated those in macOS 10.15 in favour of Network Extension providers."
  - text: "As individual TCP flows of selected apps"
    why: "That's the app proxy provider, for per-app VPN."
```

```quiz
question: "Why did Apple move VPN vendors from kernel extensions to Network Extension providers?"
choices:
  - text: "Providers run in user space behind defined interfaces, so a vendor bug can't crash the kernel"
    correct: true
    why: "Kernel extensions ran inside the kernel with full access."
  - text: "Providers are faster because they run in the kernel"
    why: "They run as user-space system extensions."
  - text: "To drop support for VPNs"
    why: "VPNs moved to the packet tunnel provider; they weren't dropped."
```

## What goes wrong and how you'd see it

| Symptom | Likely cause | What to check |
|---|---|---|
| Traffic uses Wi-Fi even with Ethernet plugged in | Wi-Fi is higher in the service order | `networksetup -listnetworkserviceorder`, `scutil --nwi` |
| `dig` resolves an internal name, the browser doesn't (or the reverse) | `dig` reads `/etc/resolv.conf`; apps use the resolver list with per-domain entries | `scutil --dns`, `dscacheutil -q host -a name <name>` |
| A route added with `route add` disappears | configd rewrote the table after a network change | Make it persistent with `networksetup -setadditionalroutes` |
| Company addresses unreachable on VPN | Split tunnel missing that prefix | `netstat -rn` for routes via `utun`; `route -n get <address>` |
| Apps can't accept incoming connections, though `pf` is off | Application Firewall blocks that app | `socketfilterfw --listapps` |

```quiz
question: "A Mac keeps using Wi-Fi even with Ethernet plugged in. What do you check?"
choices:
  - text: "The service order, with networksetup -listnetworkserviceorder and scutil --nwi"
    correct: true
    why: "Wi-Fi higher in the order stays primary."
  - text: "The pf ruleset"
    why: "pf filters; it doesn't choose the primary interface."
  - text: "The ARP cache"
    why: "Neighbour entries don't decide the primary interface."
```

```quiz
question: "A route added with route add disappears after a network change. How do you make it stick?"
choices:
  - text: "networksetup -setadditionalroutes, so configd owns it"
    correct: true
    why: "configd rebuilds routes it doesn't know about after changes."
  - text: "Add it twice"
    why: "configd would remove both copies."
  - text: "Put it in /etc/resolv.conf"
    why: "That file is for DNS, and apps don't even read it."
```

## Seen in a running lab

macOS keeps one scoped default route per interface; Linux reaches a similar result with policy
routing. In `platform-linux-namespaces` (Task 4), the `rtr` namespace has a rule that sends traffic
from `10.30.1.0/24` to its own table 100, ahead of the main table. The same destination then gets
two different answers, depending on the source:

```text
labhost# ip netns exec rtr ip rule
0:	from all lookup local
200:	from 10.30.1.0/24 lookup 100
1000:	from all lookup [l3mdev-table]
32766:	from all lookup main
32767:	from all lookup default
labhost# ip netns exec rtr ip route show table 100
10.30.2.0/24 dev rtr-b scope link
labhost# ip netns exec rtr ip route get 10.30.2.2 from 10.30.1.2 iif rtr-a
10.30.2.2 from 10.30.1.2 dev rtr-b table 100
    cache iif rtr-a
labhost# ip netns exec rtr ip route get 10.30.2.2
10.30.2.2 dev rtr-b src 10.30.2.1 uid 0
    cache
```

The rules are tried in order of their number. A packet arriving from `10.30.1.2` matches rule 200 and
is routed by table 100 (`table 100` in the answer); a packet `rtr` sends itself matches nothing until
`main`. On a Mac, the choice is made by the interface a socket is bound to rather than by a rule, and
`netstat -rn` shows the scoped routes with the `I` flag; on Linux, `ip rule` is where to look. (The
`l3mdev` rule at 1000 comes from the lab's virtual routing and forwarding (VRF) instance, also built in Task 4.)

## Check your understanding

1. You need the macOS equivalents of `ip route get 8.8.8.8`, `ss -tlnp` and `resolvectl status`. What are they?

   <details class="deeper"><summary>Answer</summary>

   `route -n get 8.8.8.8`; `lsof -nP -iTCP -sTCP:LISTEN` (or `netstat -anv -p tcp`); `scutil --dns`.

   </details>

2. Your Mac is on Wi-Fi and Ethernet. `netstat -rn` shows two `default` routes, one with flags `UGScg` and one with `UGScIg`. Which one does a normal web request use?

   <details class="deeper"><summary>Answer</summary>

   The one without `I`. The `I` flag marks an interface-scoped route, used only by sockets bound to that interface; the unscoped default belongs to the primary interface chosen by the service order.

   </details>

3. A `pf.conf` has `pass in proto tcp to port 22` near the top and `block in all` at the bottom. Is SSH (Secure Shell) allowed in? How would you fix it?

   <details class="deeper"><summary>Answer</summary>

   No. In `pf` the last matching rule wins, and `block in all` matches every incoming packet. Add `quick` (`pass in quick proto tcp to port 22`) so evaluation stops at the first rule, or move the `pass` after the `block`.

   </details>

4. On a company VPN, `nslookup intranet.corp.example.com` fails, but Safari opens the intranet page. Why?

   <details class="deeper"><summary>Answer</summary>

   The VPN installed a per-domain resolver for `corp.example.com` in configd (visible in `scutil --dns`). Safari uses the system resolver, which follows it; `nslookup` reads `/etc/resolv.conf` and asks the default server, which doesn't know internal names.

   </details>

5. Why did Apple move VPN and content-filter vendors from kernel extensions to Network Extension providers, and what interface does a packet tunnel provider read packets on?

   <details class="deeper"><summary>Answer</summary>

   Kernel extensions ran inside the kernel, so a bug could crash or compromise the whole system. Providers run as user-space system extensions behind defined interfaces and need user approval. A packet tunnel provider reads whole IP packets on a `utun` interface.

   </details>

## Where you'll see this

- `platform-linux-stack`: the Linux socket, buffer and counter tools this reading translates.
- `platform-linux-namespaces`: policy routing and namespaces, which scoped routing and the service order partly replace.
- `services-reading-netfilter-conntrack`: `nftables` and connection tracking, to compare with `pf`.
- `basics-reading-dhcp-dns`: DHCP and DNS resolution, the inputs configd collects.
- `platform-reading-windows`: the same tool mapping for Windows.

## Reference

- Apple manual pages on macOS (read on macOS 26.6): `netstat(1)` (routing flags table with `RTF_` names, `-m`, `-I`, `-v`), `route(8)` (`get`, `monitor`), `ifconfig(8)`, `arp(8)`, `ndp(8)`, `pfctl(8)` (`-E`, `-X` enable references) and `pf.conf(5)` (last match, `quick`, stateful filtering, `flags S/SA`, state timeouts and adaptive scaling, `require-order`, default pass), `networksetup(8)` (`-setadditionalroutes`), `scutil(8)` (`--dns` default and supplemental configurations, `--nwi`, `--proxy`, `--nc`), `resolver(5)` (`/etc/resolver/`, the Super client, longest domain match, `search_order`, keywords), `mDNSResponder(8)` (system unicast resolver since 10.6, UDP 5353, cache), `socketfilterfw(8)`, `dscacheutil(1)`, `dig(1)` (reads `/etc/resolv.conf`), `tcpdump(1)` (`pktap`, `-k`)
- macOS 26.6 files `/etc/pf.conf` (comments: ruleset loaded at startup, `pf` not enabled automatically, reference-counted enable) and `/etc/pf.anchors/com.apple` (AirDrop and Application Firewall anchor points)
- [Apple open source: XNU](https://github.com/apple-oss-distributions/xnu): `README.md` (hybrid of Mach, FreeBSD components and IOKit), the BSD network stack, `mbuf`, interface-scoped routes; [`bsd/netinet/in_arp.c`](https://github.com/apple-oss-distributions/xnu/blob/main/bsd/netinet/in_arp.c): ARP variables `max_age`, `maxtries`, `host_down_time`, `maxhold`, `maxhold_total`, `arp_unicast_lim`
- [Apple Platform Security, *Firewall security in macOS*](https://support.apple.com/guide/security/firewall-security-in-macos-seca0e83763f/web) and [Mac User Guide, *Change Firewall settings on Mac*](https://support.apple.com/guide/mac-help/mh11783/mac): incoming connections, signed software, ICMP probes and port scans, stealth mode
- [Apple Developer, *Deprecated Kernel Extensions and System Extension Alternatives*](https://developer.apple.com/support/kernel-extensions) and [Developer Forums notes from WWDC 2019 *Network Extensions for the Modern Mac*](https://developer.apple.com/forums/thread/117615): network kernel extensions deprecated in macOS 10.15 in favour of Network Extension providers
- Apple Developer Documentation pages [`NEPacketTunnelProvider`](https://developer.apple.com/documentation/networkextension/nepackettunnelprovider), [`NEPacketTunnelFlow`](https://developer.apple.com/documentation/networkextension/nepackettunnelflow), [`NEAppProxyProvider`](https://developer.apple.com/documentation/networkextension/neappproxyprovider), [`NEFilterDataProvider`](https://developer.apple.com/documentation/networkextension/nefilterdataprovider), [`NEFilterPacketProvider`](https://developer.apple.com/documentation/networkextension/nefilterpacketprovider), [`NEDNSProxyProvider`](https://developer.apple.com/documentation/networkextension/nednsproxyprovider), [`NETransparentProxyProvider`](https://developer.apple.com/documentation/networkextension/netransparentproxyprovider): what each provider does and the macOS release that introduced it
- [Apple Developer Documentation: Network Extension](https://developer.apple.com/documentation/networkextension): packet tunnel, app proxy, content filter, DNS proxy and transparent proxy providers; system extensions
- [Apple Developer Documentation: System Configuration](https://developer.apple.com/documentation/systemconfiguration): configd, the dynamic store, network services
- Apple Platform Deployment guide, *Use the macOS firewall* and *Network Extension* deployment: Application Firewall and the move away from kernel extensions
- [OpenBSD PF User's Guide](https://www.openbsd.org/faq/pf/): `pf` rule evaluation (last match, `quick`), anchors, NAT; macOS ships an older port
