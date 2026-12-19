# Applications, users and TLS: next-generation firewalls, frankly

"Next-generation firewall" (NGFW) is a marketing term, not a standard. It usually means a stateful
firewall that also does four things: it names the application in a flow whatever the port, it
knows which user is behind an address, it sorts web addresses into categories, and it can decrypt
Transport Layer Security (TLS) to look inside. This lesson takes each in turn: what it is, how it
works, what the open-source tools in PYITE can do instead, and what it costs. It builds on
`firewall-reading-inspection` (an Intrusion Prevention System, IPS, inline) and
`security-reading-zero-trust` (TLS inspection as one cost among many).

Each feature depends on what the firewall can read. Most of what follows comes down to one question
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
keyword (Suricata 7.0.7 documentation, "Application Layer"):

| Rule option | Matches |
|---|---|
| `app-layer-protocol:ssh;` | flows Suricata detected as Secure Shell (SSH), on any port |
| `app-layer-protocol:!tls;` | flows that are anything but TLS |
| `app-layer-protocol:failed;` | flows whose protocol detection failed: Suricata couldn't tell |

So "only TLS on port 443" is one rule: drop flows to port 443 whose protocol is `!tls`. And
`failed` on a port you expect to be one protocol is a good alert by itself. Suricata names
protocols (HTTP, TLS, SSH, Domain Name System DNS, Server Message Block SMB, and others), not
individual applications. For application names there is nDPI, an open-source deep packet inspection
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
  - caption: A tunnelling tool sends SSH's banner to port 443. Suricata labels the flow ssh, and the rule for anything-but-TLS drops it.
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

Suricata matches the SNI with `tls.sni`, and the client library with fingerprints: JA3, the original
(an MD5 hash of the ClientHello's version, ciphers, extensions, curves and point formats; its
repository is now archived), and JA4 (FoxIO), which sorts the ciphers and extensions before hashing.
JA4's README explains why: in 2023 Chromium browsers started randomising their extension order,
which changed a browser's JA3 on every connection. JA4 itself is BSD 3-Clause; the other JA4+
methods are under the FoxIO License 1.1.

In `firewall-inspection-ips`, Suricata 7.0.7 dropped TLS handshakes naming `admin.example.net` by SNI
while `www.example.net` on the same address and port worked, and logged JA4
`t13d3112h2_e8f1e7e78f70_6bebaf5329ac` for `curl` and `t13d181100_85036bcba153_7452fd1b1717` for a
Python script, then alerted on the second. Nothing was decrypted.

### What it can't do

The client writes the ClientHello, so it controls all of it: a tool can send any SNI and imitate a
browser's fingerprint. A JA4 names a library, and many applications share one. And TLS Encrypted
Client Hello (ECH, RFC 9849, 2026) encrypts the real ClientHello inside an outer one; the outer
ClientHello carries a `public_name`, typically the provider's shared front name, not the site. Where
ECH is used, SNI filtering sees the provider, not the site.

```show
title: What a firewall reads in a TLS 1.3 handshake
text: The ClientHello is readable; from the ServerHello on, everything is encrypted.
simplifies: One round trip; the ECH case is the last step.
stage:
  nodes:
    pc: {at: [40, 130], kind: host, label: client}
    fw: {at: [260, 130], label: fw (no decryption)}
    srv: {at: [480, 130], kind: host, label: server}
  links: [pc-fw, fw-srv]
tables:
  "fw: what it can read":
    columns: [message, readable]
    rows: []
simulate:
  - caption: The ClientHello crosses fw in the clear. Suricata reads the SNI, the ALPN and the JA4 fingerprint.
    send: [{path: [pc, fw, srv], label: ClientHello, color: "#2b8a3e", pdu: {proto: TLS ClientHello, SNI: www.example.net, ALPN: h2, JA4: "t13d3112h2_…"}}]
    tables: {"fw: what it can read": {set: [[ClientHello, "SNI, ALPN, fingerprint"]]}}
  - caption: The ServerHello is the last message in the clear. The certificate and everything after it are encrypted.
    send: [{path: [srv, fw, pc], label: "ServerHello, then encrypted", color: "#868e96"}]
    tables: {"fw: what it can read": {set: [[ClientHello, "SNI, ALPN, fingerprint"], [certificate and data, "nothing"]]}}
  - caption: With Encrypted Client Hello, the real ClientHello is inside an encrypted extension. The outer one names only the provider's public name.
    send: [{path: [pc, fw, srv], label: "outer ClientHello", color: "#e8590c", pdu: {proto: TLS ClientHello (ECH), SNI: "the provider's public_name"}}]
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
`Acct-Status-Type` of Start or Stop (RFC 2866 §5.1) and the user's `Framed-IP-Address`. In
`security-access-control-dot1x`, an action script run by `hostapd_cli -a` does the same thing for a
switch port when 802.1X succeeds or ends; feeding a firewall set is the same script with an `nft`
command instead. The rule set is the same for every user; only the set changes. Its weakness is the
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
- **mitmproxy** (MIT licence), an interactive proxy for testing. Its documentation says its CA must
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
  logs. Many organisations exclude those categories, and Squid's own documentation warns about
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

## Check your understanding

1. A rule allows TCP 443 to the internet. Write, in words, a Suricata rule that keeps that rule's
   intent, and say what it still can't catch.

   <details class="deeper"><summary>Answer</summary>

   Drop flows to port 443 whose `app-layer-protocol` is `!tls`. It still allows anything that really
   speaks TLS on 443: remote-access tools, tunnels over TLS, malware using TLS.

   </details>

2. Why does JA4 sort cipher suites and extensions before hashing?

   <details class="deeper"><summary>Answer</summary>

   In 2023 Chromium started randomising the extension order, which changed a browser's JA3 on every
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
- `security-reading-zero-trust`: where TLS inspection sits in Secure Access Service Edge (SASE) and
  Security Service Edge (SSE) products.

## Reference

- [Suricata 7.0.7: Application Layer keywords](https://docs.suricata.io/en/suricata-7.0.7/rules/app-layer.html): `app-layer-protocol`, `!` and `failed`
- [Suricata 7.0.7: TLS keywords](https://docs.suricata.io/en/suricata-7.0.7/rules/tls-keywords.html): `tls.sni`
- [Suricata 7.0.7: JA3 and JA4 keywords](https://docs.suricata.io/en/suricata-7.0.7/rules/ja-keywords.html): `ja3.hash`, `ja4.hash`
- [nDPI](https://github.com/ntop/nDPI): ntop's open-source DPI library, LGPL-3.0
- [salesforce/ja3](https://github.com/salesforce/ja3): JA3, the fields it hashes; archived
- [FoxIO JA4+](https://github.com/FoxIO-LLC/ja4): JA4's format, Chromium's 2023 extension randomisation, licences
- [RFC 8446 §1.2](https://www.rfc-editor.org/rfc/rfc8446#section-1.2): TLS 1.3 encrypts handshake messages after the ServerHello
- [RFC 9849](https://www.rfc-editor.org/rfc/rfc9849): TLS Encrypted Client Hello, the outer ClientHello and `public_name`
- [RFC 2866 §5.1](https://www.rfc-editor.org/rfc/rfc2866#section-5.1): RADIUS accounting `Acct-Status-Type` Start and Stop; §4.1, an Accounting-Request carries `Framed-IP-Address`
- [nft(8)](https://www.netfilter.org/projects/nftables/manpage.html): named sets, `timeout`, `add element`
- [Squid: SslPeekAndSplice](https://wiki.squid-cache.org/Features/SslPeekAndSplice): peek, splice and bump, the legal warning
- [mitmproxy: About certificates](https://docs.mitmproxy.org/stable/concepts-certificates/): installing the CA, certificate pinning
- [CISA TA17-075A, HTTPS Interception Weakens TLS Security](https://www.cisa.gov/news-events/alerts/2017/03/16/https-interception-weakens-tls-security) (16 March 2017)
- [OWASP: Certificate and Public Key Pinning](https://owasp.org/www-community/controls/Certificate_and_Public_Key_Pinning): pinning and corporate TLS inspection
- [Firewall SRG, V-223011 on stigviewer.com](https://stigviewer.com/stigs/firewall_security_requirements_guide/2026-05-23/finding/V-223011): rule title, discussion, check and fix
