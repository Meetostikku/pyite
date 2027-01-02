# Where firewalls sit and what they decide

## Introduction

**What a firewall is, and the problem it solves.** A network joined to the Internet can be reached
from every machine on the Internet, and every service each of its machines runs is open to them all.
A **firewall** is the answer to that: one device on the path between networks that decides
which traffic may cross, so the machines behind it only meet the traffic someone chose to let through.
The first Part of this lesson says exactly what it decides.

**Where it came from.** Picture a campus network in 1988 where every computer answers
anyone on the Internet, and each is only as safe as whoever looks after it. On 2 November 1988 a
self-copying program, a **worm**, spread across the Internet, then about 60,000 computers. It got into
each one through the same few gaps: the debug mode of the `sendmail` mail server, a flaw in the
`finger` daemon (a service that tells who is logged in), hosts that trusted each other's users without
a password, and guessed passwords. The MIT team that took it apart (Eichin and Rochlis) found that
sites which cut themselves off the network did stop it, but hurt themselves and everyone else, and
concluded that the defense had to be on each host.

Bill Cheswick and Steve Bellovin of AT&T Bell Laboratories drew the opposite lesson in their 1994 book
*Firewalls and Internet Security*. Hosts should be hardened, they wrote, but probably can't be: big
networks are full of departmental machines that are unpacked, switched on and then ignored, running
old releases with old bugs. Their answer was a **gateway**: one machine between the company and the
Internet that isn't a general-purpose computer, runs as few programs as possible, is looked after by
people whose job is security, and **rejects everything unless someone has chosen, and accepted the
risk, to permit it**. In their words, everything is guilty until proven innocent.

It paid off. On 15 January 1991 someone sent AT&T's gateway the same `sendmail` `DEBUG` command the
worm had used, to get its password file. The gateway's mail server only pretended to accept the
command and reported it, and Cheswick mailed back a fake file. The authors still called strong host
security a necessity, not a luxury: the gateway narrows what reaches the hosts, it doesn't make them
safe.

Part 1 steps through this story on a card, right after the argument it led to.

**Where it's used today.** Firewalls stand at a site's Internet edge, in front of a demilitarized zone
(DMZ) of public servers, and in layers behind one another (National Institute of Standards and
Technology (NIST) Special Publication (SP) 800-41 Rev. 1 §3). They run on the servers themselves too:
nftables, the Linux firewall this module uses, has been the default firewall framework in Debian
since Debian 10 (Debian wiki). And in the cloud, an Amazon Web Services (AWS) security group "acts as
a virtual firewall" for the resources it is associated with (AWS VPC User Guide).

**Where this lesson fits.** The security module (`security-firewalls-zones` and the labs around it) built one firewall with
three zones and showed connection tracking, address translation and logging. This module goes deeper,
the way a firewall engineer works: turning business needs into a policy, reviewing a rule base someone
else wrote, what a stateful firewall really checks, and building and assessing a whole site.

This lesson sets the scene. It says what a firewall decides, names the kinds of firewall and which
PYITE labs show each, says where firewalls are placed, reads the standard guide on firewall policy for
what still holds and what has aged, and gives you the words that four firewall vendors use for the same
ideas, next to their nftables form. It ends with the map of this module.

## Before you start

- What the security module's firewall labs teach: the state of a connection, zones, address translation and logging on one Linux firewall.
- Addresses, ports and the opening of a connection, from the networking modules.

## What a firewall decides

A **firewall** sits on a path between networks and decides, for traffic that crosses it, what may
pass. The decision is about a **flow**: who starts a conversation, with whom, on which service. A
stateful firewall judges the first packet of a connection against its rules and then lets the rest of
that connection through on its **state**, without reading the rules again
(`security-firewalls-stateful`).

So when people say "the firewall allows web traffic to the server",
they mean it allows *connections opened from outside to the server's Transmission Control
Protocol (TCP) port 443*, the port of HTTPS (HTTP, the Hypertext Transfer Protocol, inside TLS,
Transport Layer Security), and the replies that
belong to them.

A firewall's answer is one of a few things:

| Decision | What happens | nftables |
|---|---|---|
| allow | the flow passes, and its replies come back | `accept` (with `ct state established,related accept` for the replies) |
| deny, silently | the packet is thrown away | `drop` |
| deny, with an answer | the sender is told no (a TCP reset or an Internet Control Message Protocol, ICMP, error) | `reject` |
| inspect | the flow is handed to something that reads deeper (an intrusion prevention system) | `queue` |
| log | a record is written, then another rule decides | `log` (no verdict of its own) |

Why put one machine in the path at all? Every host should be hardened, but a big network always has
machines that nobody looks after. A **gateway** between the company and the Internet covers for them,
because it rejects everything unless someone has chosen to permit it. Bill Cheswick and Steve Bellovin
made that argument in their 1994 book
([*Firewalls and Internet Security*, §1.3](https://www.wilyhacker.com/1e/chap01.pdf)). It came after a
worm had run through the Internet's open hosts in 1988, the story the Introduction tells. Step
through it:

```show
title: From open hosts to a gateway
text: Step through the 1988 worm on a network where every host answers, then a probe against a gateway in 1991.
simplifies: Three hosts stand for 60,000; the worm's four ways in are shown as two, and the 1988 and 1991 networks share one drawing.
stage:
  nodes:
    out: {at: [40, 130], label: outside host, kind: host}
    gw: {at: [260, 130], label: router or gateway}
    h1: {at: [480, 40], label: host 1, kind: host}
    h2: {at: [480, 220], label: host 2, kind: host}
  links: [out-gw, gw-h1, gw-h2, h1-h2]
start:
  ports: {gw:out: {text: "1988: forwards all", tone: warn}}
simulate:
  - caption: "1988: the router forwards everything. The worm reaches host 1 through sendmail's debug mode, which host 1 still has switched on."
    send:
      - {path: [out, gw, h1], label: sendmail debug, color: "#c92a2a"}
    ports: {h1:gw: {text: infected, tone: bad}}
  - caption: Host 2 trusts host 1's users without a password, so the worm moves on from host 1 with no flaw to find at all.
    send:
      - {path: [h1, h2], label: trusted login, color: "#c92a2a"}
    ports: {h2:h1: {text: infected, tone: bad}}
  - caption: "1991: a gateway stands in the router's place. Its mail server answers the same debug command as if it worked, runs nothing, and logs every line."
    send:
      - {path: [out, gw], label: sendmail debug, color: "#c92a2a", drop: "logged, not run"}
    ports: {gw:out: {text: "1991: deny unless allowed", tone: ok}, h1:gw: null, h2:h1: null}
  - caption: Nothing from outside reaches the hosts unless a rule allows it, so their old bugs are out of reach. Host security still matters for whatever the gateway lets through.
    send:
      - {path: [out, gw], label: "anything else", color: "#868e96", drop: no rule}
```

Behind every firewall policy is one rule of design: **deny by default**. Whatever the policy doesn't allow
explicitly is denied. NIST SP 800-41 Rev. 1 asks for exactly that, for traffic in and out (its §4), and so does the control
SC-7(5) of NIST SP 800-53 Rev. 5, "Deny by Default — Allow by Exception"
(`firewall-reading-policy-design` reads it).

A firewall is like the reception desk of an office building. It doesn't care what you say in the
meeting; it checks who you are, whom you are visiting and whether that visit is on today's list.
Once you are signed in, you don't show your pass at every door of the same meeting room. The analogy
stops where firewalls look deeper: some read what is said too.

```show
title: Five answers a firewall can give
text: Step through flows from the internet meeting one stateful firewall, and the answer each one gets.
simplifies: One firewall, one server and one intrusion prevention system; each frame stands for a whole connection or one packet, and the rules themselves are not shown.
stage:
  nodes:
    inet: {at: [40, 130], label: "internet host", kind: host}
    fw: {at: [260, 130], label: "stateful firewall"}
    web: {at: [480, 130], label: "web server", kind: server}
    ips: {at: [260, 260], label: "IPS", kind: server}
  links:
    - inet-fw
    - fw-web
    - fw-ips
simulate:
  - caption: "Allow: a new connection to the server's TCP port 443 matches an accept rule. The firewall judges only this first packet against its rules."
    send:
      - {path: [inet, fw, web], label: "SYN :443", color: "#e8590c"}
    ports: {fw:web: {text: accept, tone: ok}}
  - caption: "The server's replies belong to that connection, so ct state established,related accept lets them back without reading the rules again."
    send:
      - {path: [web, fw, inet], label: "reply (established)", color: "#2b8a3e"}
  - caption: "Deny, silently: a connection to a service the policy doesn't list is denied by default. drop throws the packet away and the sender hears nothing."
    send:
      - {from: inet, to: fw, label: "SYN, not listed", color: "#c92a2a", drop: "drop"}
  - caption: "Deny, with an answer: reject throws the packet away too, but tells the sender no with a TCP reset or an ICMP error."
    send:
      - {from: inet, to: fw, label: "SYN, not listed", color: "#c92a2a", drop: "reject"}
      - {from: fw, to: inet, label: "TCP reset", color: "#c92a2a", at: 0.9}
  - caption: "Inspect: queue hands the flow to an intrusion prevention system that reads deeper before it goes on."
    send:
      - {path: [inet, fw, ips], label: "flow → queue", color: "#1c7ed6"}
    ports: {fw:ips: {text: queue, tone: info}}
  - caption: "Log writes a record and decides nothing; another rule gives the verdict. Whatever no rule allowed ended denied: deny by default."
    ports: {fw:inet: {text: "log, then rule", tone: warn}}
```

## Kinds of firewall

Firewalls differ in how much of the traffic they read, and where they stand. NIST SP 800-41 Rev. 1
§2.1 lists the technologies; this table follows it, with today's names and the PYITE labs where you
build or see each one.

| Kind | Reads | Keeps state | Where you see it in PYITE |
|---|---|---|---|
| **Packet filter** (stateless) | Internet Protocol (IP) addresses, protocol, ports of each packet on its own | no | `services-acls` (router access control lists, ACLs); the stateless half of `security-firewalls-stateful` |
| **Stateful firewall** | the same, plus the connection each packet belongs to | yes | `security-firewalls-stateful`, `security-firewalls-zones`, this module's `policy` series |
| **Proxy, application gateway** | the application conversation, as an end point in the middle | yes | not built as a firewall; `firewall-reading-next-generation` in this module reads about interception proxies |
| **Next-generation firewall** | a stateful firewall that also names applications and users | yes | `firewall-reading-next-generation` |
| **Host firewall** | traffic to and from one machine | yes | `hostnet-firewall-nftables`, `hostnet-firewall-firewalld`, `security-segmentation-microsegmentation` |
| **Cloud security group** | traffic to one virtual machine's interface, allow rules only | yes | `platform-cloud-vpc-security-groups` |
| **Cloud network ACL** | traffic in and out of a subnet, ordered allow and deny rules | no | `platform-cloud-vpc-network-acls` |
| **Transparent (bridge) firewall** | the same as a stateful one, but has no IP address on its data ports | yes | `firewall-inspection-transparent` |

An **intrusion prevention system** (IPS) is not a kind of firewall but often runs on one: it reads
packets for known attack patterns and drops matches. `security-detection-rules` writes rules for one
(Suricata) in detection mode; stage 2 of this module puts it inline, which means in the path of the traffic, where it can drop.

Step through one connection meeting three kinds:

```show
title: One connection meets three kinds of firewall
text: Step through a client opening a web page past a packet filter, a stateful firewall and a proxy.
simplifies: Three devices stand for three designs; a real path has one of them, or a next-generation firewall doing all three jobs.
stage:
  nodes:
    pc: {at: [40, 140], label: client, kind: host}
    pf: {at: [260, 40], label: "packet filter"}
    sf: {at: [260, 140], label: "stateful firewall"}
    px: {at: [260, 240], label: proxy, kind: server}
    web: {at: [480, 140], label: "web server", kind: host}
  links:
    - pc-pf
    - pc-sf
    - pc-px
    - pf-web
    - sf-web
    - px-web
simulate:
  - caption: The packet filter reads each packet on its own. The SYN to port 443 matches an allow rule and passes.
    send:
      - {path: [pc, pf, web], label: "SYN :443", color: "#e8590c"}
  - caption: The reply comes back from port 443 to a high port. A stateless filter needs a second rule that lets in packets from port 443, which an attacker can also send.
    send:
      - {path: [web, pf, pc], label: "SYN-ACK from :443", color: "#c2255c"}
  - caption: The stateful firewall judges only the SYN against its rules, then records the connection. The reply matches the record, not a rule.
    send:
      - {path: [pc, sf, web], label: "SYN :443", color: "#e8590c"}
      - {path: [web, sf, pc], label: "SYN-ACK (established)", color: "#2b8a3e", at: 0.8}
  - caption: A packet that claims to belong to a connection the stateful firewall never saw has no record and is dropped as invalid.
    send:
      - {from: web, to: sf, label: "ACK, no connection", color: "#c92a2a", drop: "ct state invalid"}
  - caption: The proxy ends the client's connection itself and opens its own to the server. It can read and judge the request in between, when it can see it.
    send:
      - {path: [pc, px], label: "GET /", color: "#1c7ed6"}
      - {path: [px, web], label: "GET / (proxy's own connection)", color: "#1c7ed6", at: 0.8}
```

## Where firewalls are placed

NIST SP 800-41 Rev. 1 §3.1 draws the classic layouts: a firewall between the internet and the
internal network, and the same firewall with a third interface for a **demilitarized zone** (DMZ),
where the servers the internet may reach live, under their own policy. §3.3 adds several layers of
firewalls, one behind the other. Today four placements are common, and a site usually has several:

| Placement | Separates | Typical policy |
|---|---|---|
| **Edge** (perimeter) | the internet from the site | internet to DMZ on the published services only; inside to internet on what the business needs |
| **DMZ** | public servers from both sides | a DMZ server may reach only the few inside services it needs |
| **Internal segmentation** | zones inside the site: staff, guests, servers, management | each zone pair has its own short list, so one broken machine doesn't open the rest |
| **Host** | one machine from everything else | only the machine's own services, often only from some zones |

Internal segmentation matters because breaches move: an attacker who gets one laptop looks for the
next machine (`security-reading-threat-model`). The `policy` series builds an edge, a DMZ and four
internal zones on one firewall; stage 3 builds a site with a separate edge pair and internal firewall.

```show
title: Placements on one site
text: Step through the firewalls a request from the internet and a move from a staff laptop meet.
simplifies: Each zone is one node. Real sites put several zones on one internal firewall, as the policy series does.
stage:
  nodes:
    inet: {at: [40, 140], label: internet, kind: cloud}
    edge: {at: [220, 140], label: "edge firewall"}
    dmz: {at: [220, 30], label: "DMZ web", kind: server}
    core: {at: [420, 140], label: "internal firewall"}
    staff: {at: [600, 60], label: "staff laptop", kind: host}
    srv: {at: [600, 230], label: "app server", kind: server}
  links:
    - inet-edge
    - edge-dmz
    - edge-core
    - core-staff
    - core-srv
simulate:
  - caption: The internet reaches the DMZ web server on port 443. The edge firewall's policy publishes exactly that.
    send:
      - {path: [inet, edge, dmz], label: "HTTPS", color: "#2b8a3e"}
  - caption: The same internet host tries the app server. The edge firewall has no rule for it and drops it.
    send:
      - {from: inet, to: edge, label: "SYN :443 → app", color: "#c92a2a", drop: "edge: deny"}
  - caption: A broken-into staff laptop tries the app server's admin port. The internal firewall allows staff only the app's own port, so this is dropped too.
    send:
      - {from: staff, to: core, label: "SYN :22 → app", color: "#c92a2a", drop: "internal: deny"}
  - caption: The app server itself has a host firewall, so even a machine inside its own zone meets one more list.
    ports: {core:srv: {text: "host firewall", tone: ok}}
```

## The standard guide, read in 2026

NIST SP 800-41 Rev. 1, "Guidelines on Firewalls and Firewall Policy", was published in September
2009 and replaced the 2002 edition. NIST's page for it still lists it as final, with no newer
revision.

Much of it holds: deny by default in both directions (§4), the same rules for IPv6 as for
IPv4 (§4.1.2), letting the ICMPv6 messages of Request for Comments (RFC) 4890 through (§4.1.4), rules as specific as
possible with a comment on every one (§5.2.2), and regular reviews of the rule set (§5.5). The
`policy` series builds every one of those.

Some of it has aged, and it helps to know where:

- **Encryption.** Its application firewalls and proxies read the content of a conversation
  (§2.1.3–§2.1.5), which assumes they can read it. When a conversation runs inside TLS, a
  firewall that doesn't decrypt sees names and sizes, not content. `firewall-reading-next-generation`
  reads what it can still do.
- **Cloud.** Its last technology (§2.1.10) is firewalls inside a hypervisor. Cloud security groups
  and network ACLs, which a tenant writes and the provider enforces, came after it.
- **IPv6.** In 2009, it says, there was no agreement on how IPv6 firewalling should differ from
  IPv4 (§4.1.2). The RFCs since then (RFC 7045 in 2013, RFC 9098 in 2021 on dropped extension headers)
  are what `firewall-policy-ipv6` and `firewall-reading-policy-design` use.
- **Names.** "Next-generation firewall" is not in it; its §2.1.8, unified threat management
  (UTM), describes one box doing several jobs, which is close.

```show
title: SP 800-41 Rev. 1, what holds and what has aged
text: Step through the 2009 guide's advice, sorting each part into what still holds and where it has aged.
simplifies: "The parts this section names, by section number; the guide has much more."
scene:
  type: table
  from: "NIST SP 800-41 Rev. 1 (September 2009), as this section reads it"
tables:
  "SP 800-41 Rev. 1 in 2026":
    columns: [topic, section, in 2026]
    rows: []
simulate:
  - caption: "Deny by default, for traffic in and out, still holds. The policy series builds it."
    tables: {"SP 800-41 Rev. 1 in 2026": {set: [[deny by default, "§4", holds]]}}
    mark: {"SP 800-41 Rev. 1 in 2026": {deny by default: ok}}
  - caption: "The same rules for IPv6 as for IPv4, and letting the ICMPv6 messages of RFC 4890 through, still hold."
    tables: {"SP 800-41 Rev. 1 in 2026": {set: [["IPv6 = IPv4 rules", "§4.1.2", holds], ["ICMPv6 per RFC 4890", "§4.1.4", holds]]}}
    mark: {"SP 800-41 Rev. 1 in 2026": {"IPv6 = IPv4 rules": ok, "ICMPv6 per RFC 4890": ok}}
  - caption: "Rules as specific as possible with a comment on every one, and regular reviews of the rule set, still hold."
    tables: {"SP 800-41 Rev. 1 in 2026": {set: [[specific rules + comments, "§5.2.2", holds], [regular reviews, "§5.5", holds]]}}
    mark: {"SP 800-41 Rev. 1 in 2026": {specific rules + comments: ok, regular reviews: ok}}
  - caption: "Aged: its application firewalls and proxies assume they can read content. Inside TLS, a firewall that doesn't decrypt sees names and sizes."
    tables: {"SP 800-41 Rev. 1 in 2026": {set: [[reading content, "§2.1.3–§2.1.5", "aged: TLS"]]}}
    mark: {"SP 800-41 Rev. 1 in 2026": {reading content: warn}}
  - caption: "Aged: its last technology is firewalls inside a hypervisor. Cloud security groups and network ACLs came after it."
    tables: {"SP 800-41 Rev. 1 in 2026": {set: [[hypervisor firewalls, "§2.1.10", "aged: cloud"]]}}
    mark: {"SP 800-41 Rev. 1 in 2026": {hypervisor firewalls: warn}}
  - caption: "Aged: in 2009 there was no agreement on IPv6 firewalling; RFC 7045 (2013) and RFC 9098 (2021) came later. And it calls one box doing several jobs UTM, not next-generation firewall."
    tables: {"SP 800-41 Rev. 1 in 2026": {set: [["IPv6 differences", "§4.1.2", "aged: RFC 7045, 9098"], [UTM, "§2.1.8", "aged: name"]]}}
    mark: {"SP 800-41 Rev. 1 in 2026": {"IPv6 differences": warn, UTM: warn}}
```

## The words vendors use

Commercial firewalls share the same ideas and give them different names. When you read a vendor's
admin guide, or a colleague says "add an address group to the rule base", this table translates. Every
term is from the vendor's own public documentation (links under Reference); the last column is how
this module writes the same thing in nftables.

| Idea | Palo Alto Networks (PAN-OS, its operating system) | Fortinet (FortiGate, FortiOS) | Cisco Secure Firewall (Management Center) | Juniper (SRX, Junos OS) | nftables in this module |
|---|---|---|---|---|---|
| a group of interfaces with one trust level | security zone [1] | zone [5] | security zone [9] | security zone [13] | interface group: `iifgroup` / `oifgroup` |
| the rule that allows or denies between zones | Security policy rule [2] | firewall policy [6] | access control rule, in an access control policy [10] | security policy, per from-zone and to-zone [14] | a rule in a zone-pair chain |
| a named host or network | address object [3] | address object [7] | network object [11] | address, in an address book [15] | an element of a named set (`ipv4_addr`, `ipv6_addr`) |
| a named list of them | address group [3] | address group [7] | network object group [11] | address set [15] | a named set with several elements |
| a named protocol and port, and a list of them | service object, service group [3] | service, service group [6] | port object, port object group [11] | application, application set [14] | a set of `inet_service`, or a concatenated `ipv4_addr . inet_service` set |
| the ordered list of rules, read top down, first match | security rulebase [2] | policy list [6] | rules in ascending rule number [10] | policies, searched top to bottom [14] | chains, read in order |
| how often a rule matched | Hit Count, under Policy Rule Hit Count [4] | policy hit counters [8] | hit count, Rule Hit Counts [12] | `show security policies hit-count` [16] | `counter` on the rule |
| what happens to traffic no rule allows | interzone-default rule, deny [4] | implicit deny policy, policy ID 0 [6] | default action, for example Block All Traffic [12] | `default-policy deny-all` [16] | the chain's `policy drop` |

A few differences matter when you move a policy between them. PAN-OS has a second predefined rule,
intrazone-default, which *allows* traffic within one zone [4]; nftables allows nothing you don't
write. Cisco's default action is a setting of the policy, not a rule, and it can be set to allow and
inspect [12].

Cisco counts hits on the first packet of a connection only [12], and Fortinet keeps a
seven-day rolling count [8]; an nftables `counter` counts every packet that reaches the rule until the
table is reloaded. Juniper's built-in `junos-host` zone stands for traffic to the device itself [13],
which nftables handles in the `input` chain.

```show
title: One policy in five vocabularies
text: Step through the same rule, staff may reach the app servers on HTTPS, as each vendor names its parts.
simplifies: The parts only; the screens and commands differ, and this lesson shows neither.
stage:
  nodes:
    staff: {at: [40, 120], label: "zone staff", kind: host}
    fw: {at: [260, 120], label: firewall}
    app: {at: [480, 120], label: "app_servers", kind: server}
  links:
    - staff-fw
    - fw-app
tables:
  "the parts":
    columns: [part, nftables]
    rows:
      - [zone, "iifgroup staff"]
      - [address group, "@app_servers"]
      - [service, "tcp dport 443"]
      - [rule, "in chain staff_to_servers"]
      - [default deny, "policy drop"]
simulate:
  - caption: "PAN-OS: a Security policy rule from security zone staff to servers, destination an address group, service HTTPS. Fortinet: a firewall policy with the same parts."
    send:
      - {path: [staff, fw, app], label: "HTTPS", color: "#2b8a3e"}
  - caption: "Cisco: an access control rule with source zone staff, a network object group as destination and a port object. Juniper: a security policy from-zone staff to-zone servers, an address set and an application."
    send:
      - {path: [staff, fw, app], label: "HTTPS", color: "#2b8a3e"}
  - caption: "Everyone: anything else from staff to the servers meets the implicit or default deny, which nftables writes as the chain's policy drop."
    send:
      - {from: staff, to: fw, label: "SSH", color: "#c92a2a", drop: "default deny"}
```

## Why PYITE uses Linux

Linux is not the only open firewall. FreeBSD ships three packet filters in its base system, PF, IPFW
and IPFILTER; PF comes from OpenBSD, which maintains its reference. Two firewall products are
built on FreeBSD: **pfSense**, "a free open source customized distribution of FreeBSD", and
**OPNsense**, whose project forked pfSense in 2014. Each is a complete firewall system with its own
documentation.

PYITE runs every lab node as a container, and a container shares the kernel of the machine it runs
on, which is Linux. So the labs use the Linux firewall, **nftables**, which also runs on most Linux
servers and in many appliances. The ideas carry over: zones, objects, rule order, state, default deny
and logging are the same in PF and in every product in the table above. The words are different, and
that is what the table is for.

```show
title: Open firewalls, and the one a container can use
text: Step through the open firewalls this section names and why the labs end up on nftables.
simplifies: "Only the systems this section names; other open firewalls exist."
scene:
  type: tree
  from: "FreeBSD Handbook (Firewalls), OpenBSD PF FAQ, pfSense and OPNsense documentation"
  nodes:
    - {id: bsd, label: "FreeBSD base system"}
    - {id: pf, parent: bsd, label: "PF (from OpenBSD)"}
    - {id: ipfw, parent: bsd, label: "IPFW"}
    - {id: ipf, parent: bsd, label: "IPFILTER"}
    - {id: pfs, parent: bsd, label: "pfSense", hidden: true}
    - {id: opn, parent: pfs, label: "OPNsense (fork, 2014)", hidden: true}
    - {id: lin, label: "Linux kernel", hidden: true}
    - {id: nft, parent: lin, label: "nftables", hidden: true}
    - {id: lab, parent: nft, label: "PYITE lab containers", hidden: true}
simulate:
  - caption: "FreeBSD ships three packet filters in its base system: PF, IPFW and IPFILTER. PF comes from OpenBSD, which maintains its reference."
    mark: {pf: info}
  - caption: "Two complete firewall products are built on FreeBSD: pfSense, and OPNsense, whose project forked pfSense in 2014."
    add: [pfs, opn]
  - caption: "PYITE runs every lab node as a container, and a container shares the kernel of the machine it runs on, which is Linux."
    add: [lin, lab, nft]
    mark: {bsd: muted, lin: info}
  - caption: "So the labs use nftables, which also runs on most Linux servers. Zones, objects, rule order, state, default deny and logging carry over to PF and the rest; only the words change."
    mark: {nft: {text: "the labs' firewall", tone: ok}, pf: {text: "same ideas", tone: info}}
```

## The map of this module

```mermaid
flowchart LR
  P[firewall-primer] --> D[firewall-reading-policy-design]
  D --> S1["stage 1: policy series<br/>zones, objects, order, review, IPv6"]
  S1 --> R2[firewall-reading-inspection]
  R2 --> S2["stage 2: inspection series<br/>state, asymmetry, SYN proxy, IPS, transparent"]
  S2 --> NG[firewall-reading-next-generation]
  NG --> S3["stage 3: site series and site-assess<br/>edge pair, internal, evidence, assessment"]
  S3 --> T[firewall-troubleshooting]
```

**Stage 1, policy.** From a list of business flows to zones and a zone-pair matrix, then a rule base
built from objects, in the right order, with logged denies; then reviewing a rule base you inherited,
and the same policy for IPv6. One firewall, six zones.

**Stage 2, inspection.** What connection tracking really checks, what breaks when return traffic
takes another path, a SYN proxy against floods, an inline IPS, and a transparent firewall.

**Stage 3, a site.** An edge pair that fails over without dropping connections, internal
segmentation, the evidence an assessor asks for, and assessing a site you didn't build. A
troubleshooting lab closes the module.

## What goes wrong

- **A firewall that only faces outward.** Strict at the edge and flat inside: one broken laptop
  reaches every server.
- **Trusting the vendor's word for safety.** "Default deny" means different things (PAN-OS allows
  traffic within a zone by default). Read the defaults of the product in front of you.
- **Counting on a firewall to read encrypted content** it can't see without decrypting.
- **IPv4 only.** A policy for one IP version leaves the other open (`firewall-policy-ipv6`).

```show
title: Four ways a firewall plan goes wrong
text: Step through each mistake, what it leaves open, and the defense this module builds.
simplifies: "The four mistakes this section lists; real reviews find more."
scene:
  type: table
  from: "this lesson's sections, with NIST SP 800-41 Rev. 1 §4.1.2 for IPv6"
tables:
  "what goes wrong":
    columns: [mistake, leaves open, defense]
    rows: []
simulate:
  - caption: "Strict at the edge and flat inside: one broken laptop reaches every server. Internal segmentation gives each zone pair its own short list."
    tables: {"what goes wrong": {set: [[faces outward only, "every server, from one laptop", internal segmentation]]}}
    mark: {"what goes wrong": {faces outward only: bad}}
  - caption: "\"Default deny\" means different things: PAN-OS allows traffic within a zone by default. Read the defaults of the product in front of you."
    tables: {"what goes wrong": {set: [[trusting vendor defaults, "traffic within a zone", "read the product's defaults"]]}}
    mark: {"what goes wrong": {trusting vendor defaults: bad}}
  - caption: "A firewall that doesn't decrypt sees names and sizes of a TLS conversation, not its content. Don't count on it to read what it can't see."
    tables: {"what goes wrong": {set: [[counting on reading TLS, "content it can't see", "know what it still sees"]]}}
    mark: {"what goes wrong": {counting on reading TLS: bad}}
  - caption: "A policy for one IP version leaves the other open. Write the same rules for IPv6 as for IPv4, as firewall-policy-ipv6 does. Each mistake now has its defense."
    tables: {"what goes wrong": {set: [[IPv4 only, "all of IPv6", "same rules for IPv6"]]}}
    mark: {"what goes wrong": {IPv4 only: bad}}
```

## Summary

- A firewall sits on a path between networks and decides which flows may pass. A stateful one judges the first packet of a connection, and the rest passes on its state.
- It can allow, deny silently, deny with an answer, or hand the flow to something that reads deeper. A log rule only writes a record.
- Deny by default is the rule behind every policy: whatever is not allowed explicitly is denied, in both directions.
- The kinds of firewall differ in how much of the traffic they read, whether they keep state, and where they stand.
- A site usually has several firewalls: at the edge, around the servers the Internet reaches, between inside zones, and on each host. Internal ones matter because a break-in moves from machine to machine.
- The 2009 NIST guide still holds on deny by default, specific and commented rules, and regular reviews. It has aged on encryption, cloud and IPv6.
- Vendors use different words for the same ideas: zones, rules, objects, hit counts and the default deny. Their defaults differ too, so read those of the product in front of you.
- The labs use nftables because a lab container shares the Linux kernel; the ideas carry over to other firewalls.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Flow | Who starts a conversation, with whom, on which service | What a firewall decides |
| State | What a stateful firewall remembers about a connection it allowed, so the rest of it passes | What a firewall decides |
| Deny by default | Whatever the policy doesn't allow explicitly is denied | What a firewall decides |
| Packet filter | A firewall that judges each packet on its own, with no memory | Kinds of firewall |
| Stateful firewall | A firewall that also knows which connection each packet belongs to | Kinds of firewall |
| Proxy | An end point in the middle that reads the application conversation | Kinds of firewall |
| Next-generation firewall | A stateful firewall that also names applications and users | Kinds of firewall |
| Intrusion prevention system | A reader of packets that looks for known attack patterns and drops matches | Kinds of firewall |
| Demilitarized zone (DMZ) | Where the servers the Internet may reach live, under their own policy | Where firewalls are placed |
| Internal segmentation | Separate zones inside a site, with a short list of allowed flows for each pair | Where firewalls are placed |
| Address object | A vendor's name for a named host or network that rules can use | The words vendors use |
| Hit count | How often a rule matched | The words vendors use |

## Check your understanding

1. A stateless filter allows TCP from port 443 back in, so replies to web requests work. What can an
   attacker on the internet send through it that a stateful firewall would drop?
2. A colleague asks you to "add the new server to the address group and check the hit count next
   week". Say what both are in nftables.
3. Your firewall vendor allows traffic within a zone by default. What would you do before putting a
   guest network and a staff network in the same zone?

```quiz
question: "A firewall allows staff to open web servers on the internet on TCP 443. What does it decide about the replies?"
choices:
  - text: "Nothing: they belong to a connection it already allowed, and its state lets them through"
    correct: true
    why: "A stateful firewall judges the first packet of a connection; the rest of that connection passes on its state."
  - text: "Each reply needs its own rule from port 443 to the staff zone"
    why: "That is how a stateless packet filter works, and why it is weaker."
  - text: "It blocks them unless the staff zone is trusted"
    why: "Trust levels shape the rules; replies to an allowed connection are allowed."
```

```quiz
question: "Which nftables part plays the role of Juniper's default-policy deny-all or Fortinet's implicit deny?"
choices:
  - text: "The base chain's policy drop"
    correct: true
    why: "Whatever no rule accepted meets the chain's policy at the end."
  - text: "ct state invalid drop"
    why: "That drops packets that don't fit any tracked connection, not unmatched new ones."
  - text: "A counter on the last rule"
    why: "A counter counts; it decides nothing."
```

## Where you'll see this

- `firewall-reading-policy-design`: from business flows to a rule base, and how a rule base is
  reviewed.
- `firewall-policy-zones` to `firewall-policy-ipv6`: one firewall, six zones, built and reviewed.
- `security-firewalls-stateful` and `security-firewalls-zones`: connection tracking and zones on
  nftables, the starting point of this module.
- `platform-cloud-vpc-security-groups` and `platform-cloud-vpc-network-acls`: the cloud kinds.

## Reference

- Mark W. Eichin and Jon A. Rochlis, ["With Microscope and Tweezers: An Analysis of the Internet Virus of November 1988"](https://web.mit.edu/eichin/www/virus/main.html), IEEE Symposium on Research in Security and Privacy 1989: the date, the about 60,000 computers and the ways in ([Introduction](https://web.mit.edu/eichin/www/virus/intro.html)); isolation stopped it ([Strategies](https://web.mit.edu/eichin/www/virus/strategies.html)); disconnecting hurt sites, defenses at the host level ([Conclusion](https://web.mit.edu/eichin/www/virus/conclusion.html))
- William R. Cheswick and Steven M. Bellovin, ["Firewalls and Internet Security: Repelling the Wily Hacker"](https://www.wilyhacker.com/1e/), Addison-Wesley 1994 (first edition, free on the book's site): hosts probably can't be armored, departmental machines left alone, what a firewall gains, reject everything unless explicitly permitted, "guilty until proven innocent", host security still a necessity ([Chapter 1, §1.3](https://www.wilyhacker.com/1e/chap01.pdf)); the 15 January 1991 `sendmail` `DEBUG` probe of AT&T's gateway and the fake password file ([Chapter 10, "An Evening with Berferd"](https://www.wilyhacker.com/1e/chap10.pdf))
- [NIST SP 800-41 Rev. 1, Guidelines on Firewalls and Firewall Policy](https://csrc.nist.gov/pubs/sp/800/41/r1/final) (September 2009; [PDF](https://nvlpubs.nist.gov/nistpubs/Legacy/SP/nistspecialpublication800-41r1.pdf)): §2.1 technologies, §3 architectures (Introduction, Where firewalls are placed), §4 policy, §5.2.2 and §5.5 rule sets and reviews
- [Debian wiki, nftables](https://wiki.debian.org/nftables): nftables the default firewalling framework in Debian since Debian 10 (Introduction)
- [AWS VPC User Guide: security groups](https://docs.aws.amazon.com/vpc/latest/userguide/vpc-security-groups.html): a security group acts as a virtual firewall for the resources it is associated with (Introduction)
- [NIST SP 800-53 Rev. 5](https://csrc.nist.gov/pubs/sp/800/53/r5/upd1/final): SC-7(5) Deny by Default — Allow by Exception
- [1] [PAN-OS: Network segmentation using zones](https://docs.paloaltonetworks.com/pan-os/11-1/pan-os-admin/zone-protection-and-dos-protection/network-segmentation-using-zones)
- [2] [PAN-OS: Components of a Security policy rule](https://docs.paloaltonetworks.com/pan-os/10-1/pan-os-admin/policy/security-policy/components-of-a-security-policy-rule) and [Security policy overview](https://docs.paloaltonetworks.com/pan-os/10-2/pan-os-web-interface-help/policies/policies-security/security-policy-overview)
- [3] PAN-OS objects: [addresses](https://docs.paloaltonetworks.com/pan-os/11-1/pan-os-web-interface-help/objects/objects-addresses), [address groups](https://docs.paloaltonetworks.com/pan-os/10-2/pan-os-web-interface-help/objects/objects-address-groups), [services](https://docs.paloaltonetworks.com/pan-os/11-1/pan-os-web-interface-help/objects/objects-services)
- [4] [PAN-OS: View policy rule usage](https://docs.paloaltonetworks.com/pan-os/11-1/pan-os-admin/monitoring/view-policy-rule-usage) and [Panorama device groups](https://docs.paloaltonetworks.com/panorama/getting-started/panorama-overview/centrally-manage-firewall-configuration-and-updates-with-panorama/device-groups) (intrazone-default, interzone-default)
- [5] [FortiGate: Zone](https://docs.fortinet.com/document/fortigate/7.6.3/administration-guide/116821/zone)
- [6] [FortiGate: Firewall policy](https://docs.fortinet.com/document/fortigate/7.6.5/administration-guide/656084/firewall-policy) and [Best practices: policies](https://docs.fortinet.com/document/fortigate/7.6.0/best-practices/862226/policies)
- [7] FortiGate: [address objects](https://docs.fortinet.com/document/fortigate/7.4.3/administration-guide/214805/address-objects), [address group](https://docs.fortinet.com/document/fortigate/8.0.0/administration-guide/930266/address-group)
- [8] [FortiGate: Seven-day rolling counter for policy hit counters](https://docs.fortinet.com/document/fortigate/7.6.0/administration-guide/290923/seven-day-rolling-counter-for-policy-hit-counters)
- [9] [Cisco Secure Firewall Management Center 7.6: interfaces overview](https://www.cisco.com/c/en/us/td/docs/security/secure-firewall/management-center/device-config/760/management-center-device-config-76/interfaces-settings-ifcs-overview.html)
- [10] [Cisco Secure Firewall Management Center 7.6: access control rules](https://www.cisco.com/c/en/us/td/docs/security/secure-firewall/management-center/device-config/760/management-center-device-config-76/access-rules.html)
- [11] [Cisco Secure Firewall Management Center 7.6: object management](https://www.cisco.com/c/en/us/td/docs/security/secure-firewall/management-center/device-config/760/management-center-device-config-76/objects-object-mgmt.html)
- [12] [Cisco Secure Firewall Management Center 7.6: access control policies](https://www.cisco.com/c/en/us/td/docs/security/secure-firewall/management-center/device-config/760/management-center-device-config-76/access-policies.html)
- [13] [Juniper: security zones](https://networkingdocs.hpe.com/documentation/us/en/software/junos/security-policies/topics/topic-map/security-zone-configuration.html)
- [14] [Juniper: security policies](https://networkingdocs.hpe.com/documentation/us/en/software/junos/security-policies/topics/topic-map/security-policy-configuration.html)
- [15] [Juniper: address books and address sets](https://networkingdocs.hpe.com/documentation/us/en/software/junos/security-policies/topics/topic-map/security-address-books-sets.html)
- [16] Juniper: [show security policies hit-count](https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-security-policies-hit-count.html), [default-policy](https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/statement/security-edit-default-policy.html)
- [FreeBSD Handbook: Firewalls](https://docs.freebsd.org/en/books/handbook/firewalls/) (PF, IPFW, IPFILTER) and [OpenBSD PF FAQ](https://www.openbsd.org/faq/pf/)
- [pfSense documentation](https://docs.netgate.com/pfsense/en/latest/general/index.html) and [OPNsense: About the fork](https://docs.opnsense.org/history/thefork.html)
- [RFC 7045](https://www.rfc-editor.org/rfc/rfc7045.html) (December 2013) and [RFC 9098](https://www.rfc-editor.org/rfc/rfc9098.html) (September 2021): IPv6 extension headers in transit
