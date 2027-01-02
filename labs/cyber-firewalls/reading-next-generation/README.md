# Applications, users and TLS: next-generation firewalls, frankly

## Introduction

**What it is, and the problem it solves.** "Next-generation firewall" (NGFW) is a marketing term, not a standard. It usually means a stateful
firewall that also does four things: it names the application in a flow whatever the port, it
knows which user is behind an address, it sorts web addresses into categories, and it can decrypt
Transport Layer Security (TLS) to look inside.

**Where it came from.** `firewall-primer` tells how firewalls began; this lesson's story is why
ports stopped being enough. RFC 3205 (February 2002) says the firewalls themselves give designers a
strong reason to carry new applications over HTTP, and asks them not to: new protocols shouldn't get
round a firewall's policy by passing themselves off as existing ones. Applications did it anyway. In 2004
Salman Baset and Henning Schulzrinne of Columbia University watched how the Skype internet phone
client logged in. It tried UDP first, then TCP to the address it had stored, then TCP port 80, then
port 443, because, as they wrote, most firewalls let outgoing TCP to those two ports through. Behind
a firewall that blocked UDP, Skype ran entirely over TCP, and its messages were encrypted end to end.
"Applications, not ports" starts from there.

**Where this lesson fits.** This lesson takes each in turn: what it is, how it
works, what the open-source tools in PYITE can do instead, and what it costs. It builds on
`firewall-reading-inspection` (an Intrusion Prevention System, IPS, inline) and
`sse-primer` in the SD-WAN and SASE area (TLS inspection as one cost among many). It closes stage 2
of the module; stage 3, the `site` series and `firewall-site-assess`, comes next.

## Before you start

- What an inline IPS does, and what it means to fail open or closed: the inspection reading above. The second lesson above helps but isn't required.
- That TLS starts with a handshake, in which a server proves its name with a certificate signed by an authority the client trusts.

## What the firewall can read

Each feature depends on what the firewall can read. Two names help with the picture below. The
**ClientHello** is the first message a client sends in TLS, and the **Server Name Indication (SNI)** is
the field in it that names the site the client wants. Most of what follows comes down to one question
per flow:

```mermaid
flowchart TD
  F["a flow crosses the firewall"] --> E{"encrypted?"}
  E -- "no" --> A["read the content: protocol,<br/>application, URL, commands"]
  E -- "yes, TLS" --> H["read the ClientHello:<br/>SNI, ALPN, JA4"]
  H --> D{"decrypt?"}
  D -- "no" --> M["decide on name and fingerprint"]
  D -- "yes" --> P["interception proxy:<br/>a CA on every client"]
  P --> A
```

## Applications, not ports

### Why ports stopped being enough

Picture an office firewall in the early 2000s with a simple outbound policy: staff may open web pages
on TCP ports 80 (HTTP) and 443 (HTTPS), and everything else is blocked. Each new kind of application
needs the firewall's owner to open a port for it, so new applications are hard to roll out.

Application designers noticed, and many carried their traffic over the web's ports instead. In 2004 two
researchers watched the Skype client do exactly that when a firewall blocked its other tries
([Baset and Schulzrinne, 2004](https://arxiv.org/abs/cs/0412017)); the Introduction gives the details.

To the office's port rules, that was web traffic. The answer is the one this Part describes:
**classify each flow by what it says and how it behaves, not by the port it uses**.

```show
title: A port rule meets an application that picks its port
text: Step through a 2004 Skype client logging in through a firewall that allows only outbound TCP 80 and 443.
simplifies: One stored address stands for Skype's list of nodes; the waits between tries and the login server are left out.
stage:
  nodes:
    pc: {at: [40, 130], kind: host, label: staff PC}
    fw: {at: [280, 130], label: "fw: TCP 80, 443 out"}
    sn: {at: [520, 130], kind: host, label: Skype node}
  links: [pc-fw, fw-sn]
simulate:
  - caption: The client tries UDP to a Skype node it knows. The firewall blocks UDP.
    send:
      - {path: [pc, fw], label: UDP, color: "#c92a2a", drop: no rule}
  - caption: It tries TCP to the node's own port. No rule allows that port either.
    send:
      - {path: [pc, fw], label: "TCP, node's port", color: "#c92a2a", drop: no rule}
  - caption: Then it tries TCP port 80, which the firewall allows for the web, and the connection opens.
    send:
      - {path: [pc, fw, sn], label: "TCP :80", color: "#2b8a3e"}
    ports: {fw:sn: {text: logged as web, tone: warn}}
  - caption: Skype is now logged in, and every message is encrypted. Judged by its port, the firewall saw web traffic; only a look at the flow's content and behavior tells the two apart.
    send:
      - {path: [sn, fw, pc], label: "Skype, encrypted", color: "#868e96"}
```

A port rule assumes that port 443 means "the web". It doesn't: anything can run on port 443, and
most applications now do, because it's open everywhere. Remote-access tools, file-sharing services,
chat and malware's command channels all speak TLS on 443. A firewall that allows "HTTPS" allows all
of them.

**Application identification** (App-ID in one vendor's words) classifies a flow by what it says and
how it behaves: the first bytes of each direction, the protocol's handshake, names in the TLS
handshake, and for some products signatures of individual applications ("this is a particular
file-sharing service, not just TLS").

### What Suricata does

Suricata, which the `firewall-inspection` labs run inline, detects the application-layer protocol of
every flow from its content, not its port, and its rules can ask for it with the `app-layer-protocol`
keyword (Suricata 8.0.8 documentation, "Application Layer"):

| Rule option | Matches |
|---|---|
| `app-layer-protocol:ssh;` | flows Suricata detected as Secure Shell (SSH), on any port |
| `app-layer-protocol:!tls;` | flows that are anything but TLS |
| `app-layer-protocol:failed;` | flows whose protocol detection failed: Suricata couldn't tell |

So "only TLS on port 443" is one rule: drop flows to port 443 whose protocol is `!tls`. And
`failed` on a port you expect to be one protocol is a good alert by itself. Suricata names
protocols (HTTP, TLS, SSH, the Domain Name System (DNS), Server Message Block (SMB) and others), not
individual applications.

For application names there is nDPI, an open-source deep packet inspection
(DPI) library from ntop, licensed under the GNU Lesser General Public License (LGPL) 3.0; it isn't
in PYITE's images, so the labs don't use it.

```show
title: Two flows on port 443
text: Suricata names each flow's protocol from its first bytes. Only one of them is TLS.
simplifies: Detection takes the first packets of each direction; shown as one step per flow.
stage:
  nodes:
    pc: {at: [40, 130], kind: host, label: staff PC}
    fw: {at: [260, 130], label: fw + Suricata}
    out: {at: [480, 130], kind: host, label: internet :443}
  links: [pc-fw, fw-out]
tables:
  "Suricata: flows to port 443":
    columns: [flow, app_proto, rule app-layer-protocol:!tls]
    rows: []
simulate:
  - caption: A browser opens a TLS session to port 443. Its first message is a TLS ClientHello, so Suricata labels the flow tls.
    send: [{path: [pc, fw, out], label: ClientHello, color: "#2b8a3e"}]
    tables: {"Suricata: flows to port 443": {set: [[browser, tls, no match]]}}
  - caption: A tunneling tool sends SSH's banner to port 443. Suricata labels the flow ssh, and the rule for anything-but-TLS drops it.
    send: [{path: [pc, fw], label: "SSH-2.0-…", color: "#c92a2a", drop: "!tls"}]
    tables: {"Suricata: flows to port 443": {set: [[tunnel, ssh, "match: drop"]]}}
```

## TLS without decrypting

### What's in the clear

TLS 1.3 encrypts everything after the ServerHello (RFC 8446 §1.2), including the server's
certificate. What stays readable is the client's first message, the ClientHello:

| Field | What it tells the firewall |
|---|---|
| Server Name Indication (SNI) | the name the client wants: `www.example.net` |
| Application-Layer Protocol Negotiation (ALPN) | which protocol will run inside: `h2`, `http/1.1` |
| cipher suites, extensions, versions | which TLS library wrote it |

None of these fields was put there for firewalls. SNI solves a hosting problem: many sites share one
address, and TLS had no way for a client to say which site it wanted ([RFC 6066
§3](https://www.rfc-editor.org/rfc/rfc6066.html#section-3)). The name is a field of the client's first
message, the ClientHello, which stays readable in TLS 1.3. The effect is that a firewall on the
path can read it.

Suricata matches the SNI with `tls.sni`, and the client library with fingerprints: JA3, the original
(an MD5 hash of the ClientHello's version, ciphers, extensions, curves and point formats; its
repository is now archived), and JA4 (FoxIO), which sorts the ciphers and extensions before hashing.
JA4's README explains why: in 2023 Chromium browsers started randomizing their extension order,
which changed a browser's JA3 on every connection. JA4 itself is BSD 3-Clause; the other JA4+
methods are under the FoxIO License 1.1.

<details class="deeper"><summary>Going deeper: one author, two fingerprints</summary>

JA3 and JA4 share an author. JA3 was invented at Salesforce in 2017 and created by John
Althouse, Jeff Atkinson and Josh Atkins. Its README says Althouse now maintains the newer work at
FoxIO, whose JA4+ README names him as its creator ([salesforce/ja3](https://github.com/salesforce/ja3)).

</details>

The idea behind both fingerprints is that programs
differ in how they introduce themselves, even when what follows is encrypted. The weakness is the
same in both: a fingerprint describes the software, not the intent, so it is a good reason to look closer and a
poor reason to block on its own.

In a run of `firewall-inspection-ips` on the lab's earlier image, Suricata 7.0.7 dropped TLS handshakes naming `admin.example.net` by SNI
while `www.example.net` on the same address and port worked, and logged JA4
`t13d3112h2_e8f1e7e78f70_6bebaf5329ac` for `curl` and `t13d181100_85036bcba153_7452fd1b1717` for a
Python script, then alerted on the second. Nothing was decrypted.

### What it can't do

The client writes the ClientHello, so it controls all of it: a tool can send any SNI and imitate a
browser's fingerprint. A JA4 names a library, and many applications share one. And TLS Encrypted
Client Hello (ECH, RFC 9849, 2026) encrypts the real ClientHello inside an outer one; the outer
ClientHello carries a `public_name`, typically the provider's shared front name, not the site. Where
ECH is used, SNI filtering sees the provider, not the site.

This is a disagreement about who the network belongs to, not a bug to be fixed. To the authors of
ECH, the plaintext name leaks the target domain to an on-path attacker, and is perhaps the most
sensitive information TLS 1.3 left unencrypted ([RFC 9849
§1](https://www.rfc-editor.org/rfc/rfc9849.html#section-1)).

To the administrator of a school or a bank,
the same reading is policy. Both are describing the same field.

For design, the lesson is not to
build a control on something its owners are working to hide: on devices you manage, a policy on the
device itself, or on the resolver it must use, lasts longer.

```show
title: What a firewall reads in a TLS 1.3 handshake
text: "One HTTPS request from client to www.example.net through fw1, in a throwaway run of firewall-inspection-ips: tshark on fw1's DMZ link, and curl -v on client for the encrypted part."
simplifies: "Only the fields a firewall uses; the cipher list (31 suites) is cut. No pinned image runs Encrypted Client Hello, so that case is in the text above, not here."
scene:
  type: ladder
  parties: [{pc: curl on client}, {fw: fw1 (no decryption)}, {srv: www.example.net}]
  from: "throwaway run of firewall-inspection-ips: tshark on fw1 eth2, curl -v on client"
simulate:
  - caption: "The client's hello (ClientHello) crosses fw1 in the clear: the name it wants (SNI), the protocols it offers (ALPN), the versions, and a fingerprint of the whole message (JA4)."
    send:
      - {from: pc, to: srv, label: "hello, in the clear (ClientHello)", pdu: {proto: TLS ClientHello, SNI: www.example.net, ALPN: "h2, http/1.1", versions: "TLS 1.3, TLS 1.2", JA4: t13d3112h2_e8f1e7e78f70_6bebaf5329ac}}
    mark: {fw: {text: "reads SNI, ALPN, JA4", tone: ok}}
  - caption: "The server's answer (ServerHello) is the last message in the clear: TLS 1.3 and the suite it picked, TLS_AES_256_GCM_SHA384."
    send:
      - {from: srv, to: pc, label: "answer, in the clear (ServerHello)", pdu: {proto: TLS ServerHello, version: "TLS 1.3 (0x0304)", suite: "TLS_AES_256_GCM_SHA384"}}
  - caption: "Everything after it is encrypted: the server's settings, its certificate, its signature and Finished. curl on client names them; fw1 sees only encrypted records."
    send:
      - {from: srv, to: pc, label: "certificate and more, encrypted", color: "#868e96"}
    mark: {fw: {text: encrypted records only, tone: muted}}
  - caption: "The request and the page are encrypted too. Without decrypting, fw1 can judge this connection only by what it read in the first two messages."
    send:
      - {from: pc, to: srv, label: "GET /, encrypted", color: "#868e96"}
      - {from: srv, to: pc, label: "the page, encrypted", color: "#868e96", at: 0.8}
```

## Users, not addresses

### What vendors do

User identification (User-ID) maps an address to a user so rules can say "finance staff may reach
the payroll server" instead of listing addresses. Products learn the mapping from where users
already prove who they are: directory logins, 802.1X and Remote Authentication Dial-In User Service
(RADIUS) sessions, virtual private network (VPN) logins, captive portals.

### The open-source pattern

nftables has no user identity for forwarded traffic: a packet crossing a router carries addresses,
not a user. The pattern that works is a named set of addresses, kept up to date by whatever knows
who's where:

```text
table inet fw {
  set finance_users { type ipv4_addr; flags timeout; }
  chain forward {
    type filter hook forward priority filter; policy drop;
    ip saddr @finance_users ip daddr 192.168.30.10 tcp dport 443 accept
  }
}
```

An identity source adds an address when a user logs in (`nft add element inet fw finance_users {
192.168.10.10 timeout 8h }`) and removes it at logout. RADIUS accounting carries both: an
`Acct-Status-Type` of Start or Stop (RFC 2866 §5.1) and the user's `Framed-IP-Address`.

In
`security-access-control-dot1x`, an action script run by `hostapd_cli -a` does the same thing for a
switch port when 802.1X succeeds or ends; feeding a firewall set is the same script with an `nft`
command instead. The rule set is the same for every user; only the set changes.

Its weakness is the
same as every User-ID product's: an address is not a person, so shared machines, Network Address
Translation (NAT) and stale entries all blur it.

```show
title: A login adds an address to a set
text: The firewall rule names a set; an identity source keeps the set right.
simplifies: The RADIUS server and the script are one box; timers are left out.
stage:
  nodes:
    pc: {at: [40, 130], kind: host, label: "pc 192.168.10.10"}
    id: {at: [260, 40], label: RADIUS + script}
    fw: {at: [260, 200], label: fw (nftables)}
    pay: {at: [480, 200], kind: host, label: payroll}
  links: [pc-id, pc-fw, fw-pay, id-fw]
tables:
  "fw: set finance_users":
    columns: [address, user]
    rows: []
simulate:
  - caption: Before login, the set is empty. pc's request to payroll matches no rule and is dropped.
    send: [{path: [pc, fw], label: "TLS to payroll", color: "#c92a2a", drop: "not in set"}]
  - caption: The user logs in with 802.1X. RADIUS accounting Start carries the user and Framed-IP-Address; the script runs nft add element.
    send:
      - {path: [pc, id], label: "login: alice", color: "#1c7ed6"}
      - {path: [id, fw], label: "add 192.168.10.10", color: "#1c7ed6", at: 0.8}
    tables: {"fw: set finance_users": {set: [["192.168.10.10", alice]]}}
  - caption: The same request now matches ip saddr @finance_users and is accepted. At logout, accounting Stop removes the address.
    send: [{path: [pc, fw, pay], label: "TLS to payroll", color: "#2b8a3e"}]
```

## URL categories

URL filtering sorts web addresses into categories (news, gambling, malware, "newly registered") and
lets rules name a category. The value is in the list, which vendors build and sell; the firewall only
looks the name up. Without decryption the firewall has only the host name, from the SNI or a DNS
lookup, not the path. In open source, the same is a list of names matched by Suricata's `tls.sni`
or by a DNS resolver policy; the list is the work.

```show
title: Blocking a category, with a vendor list or an open one
text: Step through how a next-generation firewall and the open-source pattern each turn a category rule into a decision.
simplifies: "One encrypted flow, not decrypted; how vendors build and sell their lists is left out."
scene:
  type: lanes
  from: "this section; Suricata 8.0.8 TLS keywords (tls.sni)"
  lanes: [{ngfw: "vendor firewall"}, {oss: open source}]
  slots: [{rule: the rule names}, {name: the name comes from}, {look: looked up in}, {sees: it never sees}]
simulate:
  - caption: "A rule names a category, such as gambling or malware, instead of listing sites. In open source the rule names a list of names instead."
    pins: {now: rule}
    mark: {ngfw.rule: {text: a category, tone: info}, oss.rule: {text: a list of names, tone: info}}
  - caption: "Without decryption, both get only the host name: from the TLS SNI or from a DNS lookup."
    pins: {now: name}
    mark: {ngfw.name: {text: "SNI or DNS", tone: info}, oss.name: {text: "SNI or DNS", tone: info}}
  - caption: "The vendor firewall looks the name up in the vendor's list. Suricata matches tls.sni against your list, or a DNS resolver policy refuses the lookup."
    pins: {now: look}
    mark: {ngfw.look: {text: "vendor's category list", tone: info}, oss.look: {text: "tls.sni or resolver", tone: info}}
  - caption: "Neither sees the path inside the site, only the name. The firewall only looks the name up; the value, and the work, is in the list."
    pins: {now: sees}
    mark: {ngfw.sees: {text: the URL path, tone: warn}, oss.sees: {text: the URL path, tone: warn}}
```

## Decrypting: interception proxies

### How it works

To see inside TLS, a device has to be one end of it. An interception proxy accepts the client's TLS
session itself, presenting a certificate for the site that it signs on the spot with its own
certificate authority (CA), and opens a second TLS session to the real server. In between it sees
everything in clear text. Two open-source examples:

- **Squid** with SslBump (GNU General Public License). Its "peek and splice" mode reads the
  ClientHello first and then decides per connection: *splice* passes it through as a plain TCP
  tunnel without decoding, *bump* decrypts. Squid's documentation warns that intercepting can be
  illegal where you are.
- **mitmproxy** (MIT license), an interactive proxy for testing. Its documentation says its CA must
  be installed on the client, and that applications which pin certificates won't accept it.

```show
title: One connection becomes two
text: The proxy is the server to the client and the client to the server; in between it reads everything.
simplifies: One request; the CA's signature is shown as a label.
stage:
  nodes:
    pc: {at: [40, 130], kind: host, label: client (trusts proxy CA)}
    px: {at: [260, 130], label: interception proxy}
    srv: {at: [480, 130], kind: host, label: www.example.net}
  links: [pc-px, px-srv]
tables:
  "proxy: two TLS sessions":
    columns: [session, certificate the client or proxy sees]
    rows: []
simulate:
  - caption: The client connects to www.example.net. The proxy answers with a certificate for that name, signed by its own CA, which the client trusts only because the CA was installed on it.
    send: [{path: [pc, px], label: "TLS session 1", color: "#e8590c"}]
    tables: {"proxy: two TLS sessions": {set: [[client ↔ proxy, "www.example.net, signed by the proxy CA"]]}}
  - caption: The proxy opens its own TLS session to the real server and checks the real certificate, or should.
    send: [{path: [px, srv], label: "TLS session 2", color: "#1c7ed6"}]
    tables: {"proxy: two TLS sessions": {set: [[client ↔ proxy, "www.example.net, signed by the proxy CA"], [proxy ↔ server, "the server's real certificate"]]}}
  - caption: The request travels decrypted inside the proxy, where policy and the IPS can read it, then re-encrypted toward the server.
    send: [{path: [pc, px, srv], label: "GET /", color: "#2b8a3e"}]
```

### What it costs

- **A CA on every client.** Every device must trust the proxy's CA. Anyone who gets that CA's key can
  impersonate every site to every client.
- **The client no longer checks the server.** The United States Cybersecurity and Infrastructure
  Security Agency (CISA) alert TA17-075A (March 2017) found that many interception products don't
  validate the server's certificate chain properly or pass errors on: "The client can only verify the
  connection between itself and the HTTPS interception product."
- **Pinning breaks.** Applications that pin a server's certificate or key refuse the proxy's. The
  Open Worldwide Application Security Project (OWASP) pinning page names corporate TLS inspection as
  one of the things pinning collides with; such applications have to be spliced, not bumped.
- **Privacy and law.** Decrypting exposes banking, health and private messages to the proxy and its
  logs. Many organizations exclude those categories, and Squid's own documentation warns about
  legality.
- **ECH.** Where ECH is used, the proxy can't even read the real name without bumping.

## What the Firewall SRG asks

The Defense Information Systems Agency (DISA) Firewall Security Requirements Guide (SRG) has
V-223011 (SRG-NET-000364-FW-000040, medium, CCI-000366). Its rule title: "The firewall must be
configured to inspect all inbound and outbound traffic at the application layer." Its discussion
says application inspection lets the firewall control traffic by parameters inside the packets,
restrict the commands allowed for applications, and translate embedded addresses and follow
dynamically assigned ports. The check asks for inspection of the applications deployed in the
network, on all interfaces.

On Linux, that is the work of the `firewall-inspection` labs together: conntrack helpers for the
protocols with embedded addresses and dynamic ports (FTP, TFTP), and Suricata inline for content,
with protocol detection, HTTP and TLS keywords. The requirement doesn't say "decrypt"; what it means
for encrypted traffic is a decision your security plan has to make and write down.
`compliance-reading-stigs` explains how to read an SRG.

```show
title: One SRG requirement, met on Linux
text: Step through V-223011, what its discussion asks of a firewall, and which part of the firewall-inspection labs answers each.
simplifies: "The rule's check and fix text are summarized, not quoted."
scene:
  type: table
  from: "Firewall SRG V-223011 via stigviewer.com (2026-05-23), as this section reads it"
tables:
  "V-223011":
    columns: [part, the SRG says, on Linux]
    rows: []
simulate:
  - caption: "V-223011 (SRG-NET-000364-FW-000040, medium, CCI-000366): inspect all inbound and outbound traffic at the application layer."
    tables: {"V-223011": {set: [[the rule, "inspect at the application layer", "the firewall-inspection labs"]]}}
    mark: {"V-223011": {the rule: info}}
  - caption: "It asks the firewall to control traffic by parameters inside the packets. Suricata inline does that, with protocol detection."
    tables: {"V-223011": {set: [[inside the packets, "control by packet parameters", "Suricata inline"]]}}
  - caption: "It asks the firewall to restrict the commands allowed for applications. Suricata's HTTP and TLS keywords read the content."
    tables: {"V-223011": {set: [[commands, "restrict app commands", "Suricata HTTP, TLS keywords"]]}}
  - caption: "It asks the firewall to translate embedded addresses and follow dynamic ports. That is the conntrack helpers' job, for FTP and TFTP."
    tables: {"V-223011": {set: [[embedded addresses, "follow dynamic ports", "conntrack helpers: FTP, TFTP"]]}}
  - caption: "The check asks for this on all interfaces, for the applications deployed. It never says decrypt: for encrypted traffic, your security plan decides and writes it down."
    tables: {"V-223011": {set: [[encrypted traffic, "says nothing about decrypt", "the security plan decides"]]}}
    mark: {"V-223011": {encrypted traffic: warn}}
```

## Summary

- A port number doesn't say which application is running, because anything can run on TCP 443. Application identification classifies a flow by its content and behavior instead.
- Suricata detects the protocol of every flow whatever its port, so one rule can allow only TLS on port 443. It names protocols, not individual applications.
- The first message of TLS stays readable. A firewall can use the site's name and a fingerprint of the client's software without decrypting.
- The client writes that message, so it can put anything there, and Encrypted Client Hello hides the real name.
- Rules about users rest on a list of addresses that an identity source keeps up to date. An address is not a person.
- The value of URL filtering is in the list of categories, and without decryption only the host name can be looked up.
- Decrypting takes a proxy that every client trusts. The price is a powerful signing key, applications that break, and privacy and legal questions.
- The Firewall SRG asks for inspection at the application layer. It doesn't say to decrypt, so that decision belongs in your security plan.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Next-generation firewall | A marketing term: usually a stateful firewall that also handles applications, users, web categories and decryption | Applications, users and TLS: next-generation firewalls, frankly |
| Application identification | Classifying a flow by what it says and how it behaves, not by its port | Why ports stopped being enough |
| ClientHello | The client's first TLS message, which stays readable in TLS 1.3 | What's in the clear |
| Server Name Indication (SNI) | The field that carries the name the client wants | What's in the clear |
| Fingerprint | A hash of how a client introduces itself; it names the software, not the intent | What's in the clear |
| Encrypted Client Hello (ECH) | Encrypts the real ClientHello inside an outer one that carries only a public name | What it can't do |
| User identification | A mapping from an address to a user, so that rules can name users | What vendors do |
| URL category | A label for a web address from a list that vendors build and sell | URL categories |
| Interception proxy | A device that ends the client's TLS session itself and opens a second one to the server | How it works |
| Splice and bump | Pass a connection through undecoded, or decrypt it | How it works |
| Pinning | An application accepts only one server certificate or key, so it refuses the proxy's | What it costs |

## Check your understanding

1. A rule allows TCP 443 to the internet. Write, in words, a Suricata rule that keeps that rule's
   intent, and say what it still can't catch.

   <details class="deeper"><summary>Answer</summary>

   Drop flows to port 443 whose `app-layer-protocol` is `!tls`. It still allows anything that really
   speaks TLS on 443: remote-access tools, tunnels over TLS, malware using TLS.

   </details>

2. Why does JA4 sort cipher suites and extensions before hashing?

   <details class="deeper"><summary>Answer</summary>

   In 2023 Chromium started randomizing the extension order, which changed a browser's JA3 on every
   connection. Sorting makes the fingerprint stable.

   </details>

3. Your firewall blocks a site by SNI. The site moves behind a provider that uses ECH. What does the
   firewall see now?

   <details class="deeper"><summary>Answer</summary>

   The outer ClientHello's `public_name`, the provider's shared name, not the site. Blocking it would
   block every site behind that provider.

   </details>

4. Name two costs of an interception proxy that a vendor's data sheet is unlikely to mention.

   <details class="deeper"><summary>Answer</summary>

   A CA trusted by every client (its key impersonates every site), clients no longer checking the real
   server (CISA TA17-075A), pinned applications breaking, and the privacy and legal exposure of
   decrypted personal traffic.

   </details>

5. How would you give "finance users" access to the payroll server on a Linux firewall?

   <details class="deeper"><summary>Answer</summary>

   A named nftables set of addresses in the rule, filled and emptied by an identity source: RADIUS
   accounting Start and Stop, or an 802.1X action script.

   </details>

## Where you'll see this

- `firewall-inspection-ips`: TLS by SNI and by JA4, without decrypting.
- `firewall-inspection-state`: helpers, the protocol-aware part of a Linux firewall.
- `security-access-control-dot1x`: the action script that could feed a firewall's address set.
- `sse-primer` and `sse-reading-web-gateway`: where TLS inspection sits in Secure Access Service Edge
  (SASE) and Security Service Edge (SSE) products, and how a web gateway decrypts with a never-decrypt list.

## Reference

- K. Moore, [RFC 3205, "On the use of HTTP as a Substrate"](https://www.rfc-editor.org/rfc/rfc3205.html), BCP 56, February 2002: firewalls make new applications harder to deploy and give designers an incentive to layer them over HTTP (§2.4); new protocols should not circumvent firewall policies by masquerading as existing ones (§9) (Introduction)
- Salman A. Baset and Henning Schulzrinne, ["An Analysis of the Skype Peer-to-Peer Internet Telephony Protocol"](https://arxiv.org/abs/cs/0412017), Columbia University, December 2004: Skype 0.97 listening on TCP 80 and 443 and encrypting messages end to end (§2, §2.1), the login order UDP, TCP, TCP 80, TCP 443, most firewalls allowing outgoing TCP 80 and 443, TCP only behind a UDP-restricted firewall (§4.2) (Introduction, Applications, not ports)
- [Suricata 8.0.8: Application Layer keywords](https://docs.suricata.io/en/suricata-8.0.8/rules/app-layer.html): `app-layer-protocol`, `!` and `failed`
- [Suricata 8.0.8: TLS keywords](https://docs.suricata.io/en/suricata-8.0.8/rules/tls-keywords.html): `tls.sni`
- [Suricata 8.0.8: JA3 and JA4 keywords](https://docs.suricata.io/en/suricata-8.0.8/rules/ja-keywords.html): `ja3.hash`, `ja4.hash`
- [nDPI](https://github.com/ntop/nDPI): ntop's open-source DPI library, LGPL-3.0
- [salesforce/ja3](https://github.com/salesforce/ja3): JA3, the fields it hashes; archived
- [FoxIO JA4+](https://github.com/FoxIO-LLC/ja4): JA4's format, its creator, Chromium's 2023 extension randomization, licenses
- [RFC 8446 §1.2](https://www.rfc-editor.org/rfc/rfc8446.html#section-1.2): TLS 1.3 encrypts handshake messages after the ServerHello
- [RFC 9849](https://www.rfc-editor.org/rfc/rfc9849.html): TLS Encrypted Client Hello, the outer ClientHello and `public_name`
- [RFC 2866 §5.1](https://www.rfc-editor.org/rfc/rfc2866.html#section-5.1): RADIUS accounting `Acct-Status-Type` Start and Stop; §4.1, an Accounting-Request carries `Framed-IP-Address`
- [nft(8)](https://www.netfilter.org/projects/nftables/manpage.html): named sets, `timeout`, `add element`
- [Squid: SslPeekAndSplice](https://wiki.squid-cache.org/Features/SslPeekAndSplice): peek, splice and bump, the legal warning
- [mitmproxy: About certificates](https://docs.mitmproxy.org/stable/concepts-certificates/): installing the CA, certificate pinning
- [CISA TA17-075A, HTTPS Interception Weakens TLS Security](https://www.cisa.gov/news-events/alerts/2017/03/16/https-interception-weakens-tls-security) (16 March 2017)
- [OWASP: Certificate and Public Key Pinning](https://owasp.org/www-community/controls/Certificate_and_Public_Key_Pinning): pinning and corporate TLS inspection
- [Firewall SRG, V-223011 on stigviewer.com](https://stigviewer.com/stigs/firewall_security_requirements_guide/2026-05-23/finding/V-223011): rule title, discussion, check and fix
- [RFC 6066 §3](https://www.rfc-editor.org/rfc/rfc6066.html#section-3): Server Name Indication and the problem it solves
- [salesforce/ja3 README](https://github.com/salesforce/ja3): its origin in 2017, its three creators, and who maintains the successor (Going deeper: one author, two fingerprints)
- [RFC 9849 §1](https://www.rfc-editor.org/rfc/rfc9849.html#section-1), March 2026: why the ClientHello is encrypted
