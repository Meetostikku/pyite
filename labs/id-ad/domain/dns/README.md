# How clients find a domain controller

## Introduction

**What this lab is about.** `ad-primer` tells the story of Active Directory (AD), and `ad-reading-dns` how
a client finds a Domain Controller (DC) through the Domain Name System (DNS), with service records that every
DC publishes. In this lab you look at those records on `dc1`, and change the zone the way members do.

**The problem: a zone that members write to.** Members add their own names to the AD zone. That is only
safe if the DC can tell who sent each change. Request for Comments (RFC) 2136, the 1997 standard that added UPDATE, warns in its own security section that
without extra protection it lets anyone who can reach an authoritative server alter its zones, "a serious
increase in vulnerability" ([RFC 2136 §8](https://www.rfc-editor.org/rfc/rfc2136.html#section-8)). For an AD
zone that would mean anyone could repoint a DC's or a server's name.

**Where this lab fits.** This is the second lab of the `ad-domain` series, in the module "Active Directory
on Samba". It starts from the domain `ad-domain-provision` made, and `ad-domain-users-ous` comes next. The
signed update you send by hand today is the one `srv1` sends for itself in `ad-domain-join-linux`.

## Before you start

- `ad-domain-provision`: `dc1` is the Domain Controller (DC) for `ad.harbor.test`, with Samba's internal
  Domain Name System (DNS) server, and `ws1` got a ticket for `administrator` by finding the Key
  Distribution Center (KDC) through DNS. This lab starts with all of that in place.
- `ad-reading-dns`: the two zones a DC creates, how to read a Service (SRV) record field by field, secure
  dynamic updates, and why the Active Directory (AD) zone is kept apart from the office's other names.
  This lab does what that reading describes.
- `basics-dns`: zones, records, and the difference between a server that answers for a zone and one that
  passes questions on.

**Lab credentials** (lab-only test values): the domain's `administrator`, `Harbor-Admin-2026`.

## Scenario

The domain works, but only for its own names. Harbor's public names, such as its web site at
`www.harbor.test`, live on `ns1`, the office's outside name server, and every machine on the office's
local area network (LAN) now asks the DCs for every name. Today you read what `dc1` publishes so that
clients can find it, teach it to pass other names on to `ns1`, and then change the zone the way members
will: with a dynamic update signed with Kerberos. Last, you see what happens to an update that isn't
signed.

| Node | Role today |
|---|---|
| `dc1` | the DC and the DNS server for `ad.harbor.test`, at `10.40.0.11` |
| `ns1` | BIND, the name server for `harbor.test` (with `www`), at `10.40.0.2`; it knows nothing about `ad.harbor.test` |
| `ws1` | the admin workstation at `10.40.0.31`; its `/etc/resolv.conf` lists `dc1` and `dc2` |

## Concepts for this lab

### Two name servers, two zones

The office has two DNS zones, on two servers, kept apart on purpose (Samba wiki, Active Directory Naming
FAQ, the Frequently Asked Questions page):

| Zone | Server | Holds |
|---|---|---|
| `harbor.test` | `ns1` (BIND) | the names the office publishes: `www`, `ns1` |
| `ad.harbor.test` and `_msdcs.ad.harbor.test` | `dc1` (Samba) | the domain's hosts and the SRV records that tell clients where its services are |

A DNS server answers for its own zones from what it holds. Samba's internal DNS server resolves only the
AD zones; for every other name it can pass the question to another server, its **forwarder**, set with
`dns forwarder` in `smb.conf` (Samba wiki, Samba Internal DNS Back End). Members ask the DCs for every
name, so the forwarder is how they reach `www.harbor.test`.

### SRV records, in one line

An SRV record (Request for Comments (RFC) 2782) answers "which hosts offer this service for this domain,
and on which port?". `_ldap._tcp.dc._msdcs.ad.harbor.test` means: the Lightweight Directory Access Protocol
(LDAP) service, over the Transmission Control Protocol (TCP), on the DCs of `ad.harbor.test`. Its answer
has four fields, in this order (RFC 2782):

| Field | Means |
|---|---|
| priority | try the lowest number first |
| weight | among equal priorities, how often to pick each |
| port | where the service listens on the target |
| target | the host's name; the client then looks up its address |

### Dynamic updates, signed or not

A **dynamic update** is a DNS message that adds or removes records in a zone (RFC 2136). An AD zone accepts
only **secure** ones by default: `allow dns updates = secure only` (smb.conf(5)). Secure means Generic
Security Service Transaction Signature (GSS-TSIG, RFC 3645).

It works in two steps. The client and the server first set up a security context by passing Generic Security
Service tokens in transaction key (TKEY) records, and with Kerberos the client's token carries a service
ticket for the DNS server. Then the update is signed with that context, the signature carried in a
Transaction Signature (TSIG) record, and so is the reply (RFC 3645 §3; Microsoft Learn, Dynamic DNS Update).

`nsupdate` is the BIND tool that sends dynamic updates. With `-g` it signs them with GSS-TSIG, using the
Kerberos ticket in your cache; without it, it sends them unsigned (nsupdate(1)).

**Why signed only.** GSS-TSIG closes the gap the Introduction describes with the Kerberos credentials every member already has. RFC 3645's introduction says that
building on the Generic Security Service Application Program Interface (GSS-API) means "the developer does
not need to create new key distribution or key management systems" (RFC 3645 §1). Part 4 shows an update
that comes without a signature.

## Part 1 — What dc1 publishes

### The idea

Provisioning filled two zones on `dc1`. `ws1`'s resolver asks `dc1` first, so a few `host` commands on
`ws1` show what any member would see: SRV records that name a host and a port, and that host's address.
On `dc1`, `samba-tool dns query` lists the zone from the server's side, with the subdomains the SRV
records live under.

```show
title: "The zone ad.harbor.test on dc1"
text: "Step through the names in dc1's zone and the SRV records a client reads."
simplifies: "Only the top of the zone and three SRV names are drawn; samba-tool lists more children under _tcp, _udp and _sites."
scene:
  type: tree
  layout: outline
  from: "ad-domain-dns: samba-tool dns query on dc1, host -t SRV on ws1"
  nodes:
    - {id: zone, label: "ad.harbor.test zone"}
    - {id: apex, label: "@  SOA, NS, A .11", parent: zone}
    - {id: dc1, label: "dc1  A 10.40.0.11", parent: zone}
    - {id: tcp, label: "_tcp", parent: zone}
    - {id: gc, label: "_gc  SRV 3268 dc1", parent: tcp}
    - {id: udp, label: "_udp", parent: zone}
    - {id: krb, label: "_kerberos  SRV 88 dc1", parent: udp}
    - {id: msdcs, label: "_msdcs zone"}
    - {id: dcldap, label: "_ldap._tcp.dc  SRV 389", parent: msdcs}
simulate:
  - caption: "The top of the zone: its start of authority (SOA) record, dc1 as its only name server, and dc1's address for the domain name itself."
    mark: {zone: {text: "domain zone", tone: info}, apex: ok}
  - caption: "dc1's own address record. Because of bind interfaces only, it holds the LAN address alone."
    mark: {dc1: ok}
  - caption: "_kerberos._udp tells a Kerberos client the KDC is dc1, port 88: the record kinit used in ad-domain-provision. _gc._tcp names the global catalog, port 3268."
    mark: {krb: {text: "KDC here", tone: ok}, gc: info}
  - caption: "In the forest-wide zone, _ldap._tcp.dc lists the domain controllers only. Its target is the answer Task 1 asks for."
    mark: {msdcs: {text: "forest zone", tone: info}, dcldap: {text: "DCs only", tone: ok}}
  - caption: "Outcome: every SRV record names dc1. When dc2 joins in ad-domain-second-dc, each gets a second answer."
```

**Predict.** `_ldap._tcp.dc._msdcs.ad.harbor.test` gives a host name, not an address. How many lookups
does a client make before it can open an LDAP connection?

**Task 1.** On `ws1`, ask for the SRV records a client uses, and the address of their target:

```bash on:ws1
host -t SRV _ldap._tcp.dc._msdcs.ad.harbor.test
host -t SRV _kerberos._udp.ad.harbor.test
host -t SRV _gc._tcp.ad.harbor.test
host dc1.ad.harbor.test
```

- `-t SRV` asks for SRV records; with no `-t`, `host` asks for the
  name's addresses and mail records. With no server named, it asks
  the first name server in `/etc/resolv.conf`, `dc1`.

On `dc1`, list the zone itself. At the password prompt, type `Harbor-Admin-2026`:

```bash on:dc1
samba-tool dns query 127.0.0.1 ad.harbor.test @ ALL -U administrator
```

- The arguments are the server to ask, the zone, the name in it (`@` is the top of the zone), and the
  record type, here `ALL` (samba-tool(8)). `-U administrator` names the account to sign in as.

Then write the target of the `_ldap._tcp.dc._msdcs` record into an answer file on `ws1`, as the check reads
it (the trailing dot may stay):

```bash on:ws1
mkdir -p /root/answers
echo '<the target host of the _ldap._tcp.dc._msdcs record>' > /root/answers/dc-for-ldap
```

### What happened

```text
_ldap._tcp.dc._msdcs.ad.harbor.test has SRV record 0 100 389 dc1.ad.harbor.test.
_kerberos._udp.ad.harbor.test has SRV record 0 100 88 dc1.ad.harbor.test.
_gc._tcp.ad.harbor.test has SRV record 0 100 3268 dc1.ad.harbor.test.
dc1.ad.harbor.test has address 10.40.0.11
```

Priority 0, weight 100, then the port and the target: LDAP on 389, Kerberos on 88, the global catalog
(GC) on 3268, all on `dc1`. One more lookup turns the target into `10.40.0.11`. From `dc1`'s side:

```text
  Name=, Records=3, Children=0
    SOA: serial=1, refresh=900, retry=600, expire=86400, minttl=3600, ns=dc1.ad.harbor.test., email=hostmaster.ad.harbor.test. (flags=600000f0, serial=1, ttl=3600)
    NS: dc1.ad.harbor.test. (flags=600000f0, serial=1, ttl=900)
    A: 10.40.0.11 (flags=600000f0, serial=1, ttl=900)
  Name=_msdcs, Records=0, Children=0
  Name=_sites, Records=0, Children=1
  Name=_tcp, Records=0, Children=4
  Name=_udp, Records=0, Children=2
  Name=dc1, Records=1, Children=0
    A: 10.40.0.11 (flags=f0, serial=1, ttl=900)
  Name=DomainDnsZones, Records=0, Children=2
  Name=ForestDnsZones, Records=0, Children=2
```

`Name=` with nothing after it is the top of the zone. `_tcp` and `_udp` hold the SRV records you asked
for, `_sites` their site-specific copies (`ad-reading-dns`, Part 3), and `DomainDnsZones` and
`ForestDnsZones` the names of the two directory partitions the zones are stored in. Each record carries
its time to live (TTL): 900 seconds for the addresses.

```quiz
question: "A client has the SRV answer 0 100 389 dc1.ad.harbor.test. What does it do next?"
choices:
  - text: "Look up the address of dc1.ad.harbor.test, then connect to it on port 389"
    correct: true
    why: "An SRV record names a target host and a port; the client resolves the target's address itself (RFC 2782)."
  - text: "Connect to port 100, the weight"
    why: "The weight only chooses among targets of equal priority; 389 is the port."
  - text: "Nothing more: SRV answers carry the address"
    why: "They carry a name; host dc1.ad.harbor.test was a separate lookup."
```

## Part 2 — A forwarder for the office's other names

### The idea

`ws1` asks `dc1` for every name. For a name outside its zones, `dc1` has nothing of its own to answer with
and passes the question to its forwarder.

Provisioning wrote `dns forwarder = 10.40.0.11`, `dc1`'s own address, the one in its `/etc/resolv.conf`: a
forwarder that is the same server that has no answer. You point it at `ns1`, which holds the zone
`harbor.test`, and restart the DC to read the change.

```show
title: "www.harbor.test, asked of dc1"
text: "Step through ws1 asking dc1 for an office name before and after the forwarder points at ns1."
simplifies: "What dc1 does with its own address as forwarder isn't drawn; the run showed only that ws1 got no address."
scene:
  type: ladder
  from: "ad-domain-dns: host www.harbor.test on ws1, smb.conf on dc1; Samba wiki, Internal DNS"
  parties: [{ws1: "ws1"}, {dc1: "dc1 (AD DNS)"}, {ns1: "ns1 (harbor.test)"}]
simulate:
  - caption: "Before: ws1 asks dc1 for www.harbor.test. It isn't in dc1's zones, and the forwarder is dc1 itself."
    send: [{from: ws1, to: dc1, label: "A? www.harbor.test"}, {from: dc1, to: ws1, label: "no address"}]
    mark: {dc1: "forwarder = itself", ws1: "no answer"}
  - caption: "Asked directly, ns1 has the record: it is the server for harbor.test."
    send: [{from: ws1, to: ns1, label: "A? www.harbor.test"}, {from: ns1, to: ws1, label: "A 10.40.0.2"}]
    mark: {ns1: "my zone"}
  - caption: "You set dns forwarder = 10.40.0.2 in dc1's smb.conf and restart samba-ad-dc."
    mark: {dc1: "forwarder = ns1"}
  - caption: "After: dc1 passes the question it can't answer to ns1 and returns ns1's answer to ws1."
    send: [{from: ws1, to: dc1, label: "A? www.harbor.test"}, {from: dc1, to: ns1, label: "A? www.harbor.test"},
           {from: ns1, to: dc1, label: "A 10.40.0.2"}, {from: dc1, to: ws1, label: "A 10.40.0.2"}]
    mark: {ws1: "answer"}
  - caption: "Outcome: members keep asking only the DCs. AD names come from the DCs, everything else through the forwarder."
```

**Predict.** `ns1` holds `harbor.test`, the parent of `ad.harbor.test`. Could `ns1` answer for
`dc1.ad.harbor.test` too?

**Task 2.** On `ws1`, ask `dc1`, then `ns1`, for the office's public web name:

```bash on:ws1
host www.harbor.test 10.40.0.11
host www.harbor.test 10.40.0.2
```

The last argument names the server to ask. On `dc1`, look at the forwarder, point it at `ns1`, and restart
the DC:

```bash on:dc1
grep 'dns forwarder' /etc/samba/smb.conf
sed -i 's/^\([[:space:]]*dns forwarder[[:space:]]*=\).*/\1 10.40.0.2/' /etc/samba/smb.conf
grep 'dns forwarder' /etc/samba/smb.conf
systemctl restart samba-ad-dc
```

- The `sed -i` line edits the file in place: it keeps everything up to `dns forwarder =` and replaces the
  rest of the line with ` 10.40.0.2`. An editor such as `nano /etc/samba/smb.conf` does the same.
- `dns forwarder` takes a space-separated list of addresses, and the forwarder can be set only in
  `smb.conf` (smb.conf(5); Samba wiki, DNS Administration).

Give the DC a few seconds to start, then ask `dc1` again from `ws1`:

```bash on:ws1
host www.harbor.test 10.40.0.11
```

To see each question and answer, open the viewer's timeline (DNS): after the change, a query from `ws1`
to `dc1` is followed by one from `dc1` to `ns1`.

### What happened

Before, `dc1`'s reply had no address in it; `host` printed only the server it asked:

```text
Using domain server:
Name: 10.40.0.11
Address: 10.40.0.11#53
Aliases: 
```

`ns1`, asked directly, and `dc1` after the change, both gave the same answer:

```text
Using domain server:
Name: 10.40.0.11
Address: 10.40.0.11#53
Aliases: 

www.harbor.test has address 10.40.0.2
```

`ns1` doesn't recurse (its `named.conf` says `recursion no`); it answers only for `harbor.test`, its own
zone, which is all `dc1` needs from it here. The Samba wiki's forwarder is normally a recursive server,
one that can find any name (Samba wiki, Samba Internal DNS Back End). And `ns1` can't answer for
`dc1.ad.harbor.test`: that zone lives only on the DCs. That is the point of the subdomain.

On Windows Server, promoting the first DC configures its DNS server's forwarders itself unless told not
to (Microsoft Learn, Install-ADDSForest, `-SkipAutoConfigureDns`).

```quiz
question: "A member asks dc1 for intranet.example.org. dc1's forwarder is ns1, which doesn't recurse. What happens?"
choices:
  - text: "No address: dc1 asks ns1, and ns1 answers only for harbor.test"
    correct: true
    why: "A forwarder can only return what it knows or can find; ns1 is authoritative for harbor.test and does no recursion."
  - text: "dc1 finds it itself on the Internet"
    why: "Samba's internal DNS doesn't answer recursive queries; it forwards them (Samba wiki, Internal DNS)."
  - text: "The member asks ns1 directly"
    why: "The member's resolv.conf lists only the DCs; it never asks ns1."
```

## Part 3 — A record added by a signed update

### The idea

`ws1` has no record in the zone yet. Members normally register their own address: the System Security Services Daemon (SSSD) on `srv1` does it
with its own computer account in `ad-domain-join-linux`. `ws1` isn't a member, so you add its record by
hand, signed with the administrator's Kerberos ticket. `nsupdate -g` first sets up a GSS-TSIG context
with `dc1` in TKEY records, then sends the update with a TSIG signature.

```show
title: "nsupdate -g on ws1"
text: "Step through the signed update that adds ws1's address to the zone."
simplifies: "The GSS tokens are shown by what they carry, not as the base64 nsupdate prints. The ticket request to the KDC is drawn as one step."
scene:
  type: ladder
  from: "ad-domain-dns: nsupdate -g -d and host on ws1; RFC 3645 §3; RFC 2136"
  parties: [{ws1: "ws1 (nsupdate -g)"}, {kdc: "dc1 (KDC)"}, {dns: "dc1 (DNS)"}]
simulate:
  - caption: "nsupdate asks for the SOA of ws1.ad.harbor.test to find the zone and its primary server. The name doesn't exist yet: NXDOMAIN, with the zone's SOA."
    send: [{from: ws1, to: dns, label: "SOA? ws1.ad.harbor.test"}, {from: dns, to: ws1, label: "NXDOMAIN + SOA ad.harbor.test"}]
  - caption: "With -g, it needs a service ticket for the DNS server. The administrator's TGT in the cache gets one for DNS/dc1.ad.harbor.test."
    send: [{from: ws1, to: kdc, label: "TGS-REQ DNS/dc1.ad.harbor.test"}, {from: kdc, to: ws1, label: "service ticket"}]
  - caption: "A TKEY query carries a GSS token holding that ticket, under a key name nsupdate makes up."
    send: [{from: ws1, to: dns, label: "TKEY gss-tsig: token",
            pdu: {proto: DNS TKEY, name: "3991180612.sig-dc1.ad.harbor.test.", algorithm: "gss-tsig.", token: "Kerberos AP-REQ for DNS/dc1"}, new: [token]}]
  - caption: "dc1 checks the ticket and answers NOERROR with its own token. The context is set up: dc1 knows the sender is administrator."
    send: [{from: dns, to: ws1, label: "TKEY NOERROR: token"}]
    mark: {dns: "it is administrator"}
  - caption: "The update itself, signed with the context in a TSIG record. dc1 checks the signature and the account's rights, and writes the record."
    send: [{from: ws1, to: dns, label: "UPDATE add ws1 300 A 10.40.0.31 + TSIG",
            pdu: {proto: DNS UPDATE, zone: ad.harbor.test, add: "ws1.ad.harbor.test 300 A 10.40.0.31", TSIG: "gss-tsig"}, tag: [TSIG]}]
  - caption: "dc1's reply is signed too, so ws1 knows the answer is real."
    send: [{from: dns, to: ws1, label: "NOERROR + TSIG"}]
    mark: {ws1: "record added"}
  - caption: "Outcome: ws1.ad.harbor.test resolves, and only an account the DC proved through Kerberos could have added it."
```

**Predict.** `nsupdate -g` uses the ticket in root's cache. What would it do if `klist` on `ws1` showed no
ticket?

**Task 3.** On `ws1`, make sure root holds the administrator's ticket (password `Harbor-Admin-2026`), then
send the signed update:

```bash on:ws1
kinit administrator
mkdir -p /root/answers
nsupdate -g -d > /root/answers/signed-update 2>&1 <<'UPD'
server 10.40.0.11
update add ws1.ad.harbor.test 300 A 10.40.0.31
send
UPD
grep -i -E 'tkey|status|tsig|reply' /root/answers/signed-update
host ws1.ad.harbor.test 10.40.0.11
```

- `-g` signs with GSS-TSIG; `-d` prints the messages it sends and receives, so you can see the TKEY
  exchange (nsupdate(1)).
- `server 10.40.0.11` sends the update to `dc1`; `update add <name> <ttl> A <address>` adds an address
  record that lives 300 seconds in caches; `send` sends it (nsupdate(1)).
- `<<'UPD' ... UPD` feeds the lines to `nsupdate` as if you had typed them at its `>` prompt.
- `> /root/answers/signed-update 2>&1` keeps the whole debug output in a file. The check reads it: a
  GSS-TSIG signature and the update's `NOERROR` reply, beside the record itself. A record added any other
  way, with `samba-tool dns add` for example, leaves no such log.
- `grep -i -E` shows only the lines this lab talks about.

### What happened

The lines the filter keeps, with the base64 security tokens and signatures cut short (`…`):

```text
Reply from SOA query:
;; ->>HEADER<<- opcode: QUERY, status: NXDOMAIN, id:  53848
;; ->>HEADER<<- opcode: QUERY, status: NOERROR, id:   5782
;3048800457.sig-dc1.ad.harbor.test. ANY	TKEY
3048800457.sig-dc1.ad.harbor.test. 0 ANY TKEY	gss-tsig. 1798237994 1798237994 3 NOERROR 1646 YIIGagYG…
recvmsg reply from GSS-TSIG query
;; ->>HEADER<<- opcode: QUERY, status: NOERROR, id:   5782
;3048800457.sig-dc1.ad.harbor.test. ANY	TKEY
3048800457.sig-dc1.ad.harbor.test. 0 ANY TKEY	gss-tsig. 1798237994 1798237994 3 NOERROR 186 oYG3MIG0…
;; TSIG PSEUDOSECTION:
3048800457.sig-dc1.ad.harbor.test. 0 ANY TSIG	gss-tsig. 1798237995 300 28 BAQF…== 5782 NOERROR 0
;; ->>HEADER<<- opcode: UPDATE, status: NOERROR, id:  64791
;; TSIG PSEUDOSECTION:
3048800457.sig-dc1.ad.harbor.test. 0 ANY TSIG	gss-tsig. 1798237995 300 28 BAQE…== 64791 NOERROR 0
Reply from update query:
;; ->>HEADER<<- opcode: UPDATE, status: NOERROR, id:  64791
;; TSIG PSEUDOSECTION:
3048800457.sig-dc1.ad.harbor.test. 0 ANY TSIG	gss-tsig. 1798237995 300 28 BAQF…== 64791 NOERROR 0
```

The Start of Authority (SOA) question for `ws1.ad.harbor.test` got `NXDOMAIN` (Non-Existent Domain): the
name didn't exist yet. Then the TKEY exchange under a made-up key name, algorithm `gss-tsig.`, answered
`NOERROR`, and a TSIG section on each signed message: the update itself (`opcode: UPDATE`) and `dc1`'s reply
to it, also `NOERROR`.

The first token is long, 1,646 bytes, because it carries a Kerberos ticket. Decoded from base64, it holds
the names `AD.HARBOR.TEST`, `DNS` and `dc1.ad.harbor.test`: a ticket for the service principal
`DNS/dc1.ad.harbor.test`. Then:

```text
ws1.ad.harbor.test has address 10.40.0.31
```

```quiz
question: "Why did nsupdate get a Kerberos ticket before it sent the update?"
choices:
  - text: "GSS-TSIG with Kerberos proves who sends the update: the TKEY token carries a ticket for the DNS service on dc1"
    correct: true
    why: "RFC 3645 sets up the security context with GSS tokens; with Kerberos the client's token is an AP-REQ for the server."
  - text: "To encrypt the address so others can't read it"
    why: "TSIG signs a message; it doesn't hide what is in it."
  - text: "Because DNS runs over Kerberos port 88"
    why: "The update went to port 53; the ticket rode inside a TKEY record."
```

## Part 4 — An unsigned update, refused

### The idea

If anyone could change the zone, anyone could point a name such as `srv1` at another machine and have
srv1's users sign in there. `allow dns updates = secure only`, the default, closes that: an update
without a signature is refused, whoever sends it. You send the same kind of update as in Task 3, for a
test name, without `-g`.

```show
title: "Signed and unsigned updates on dc1"
text: "Step through the two updates and what dc1 did with each."
simplifies: "Only the outcome is shown; Part 3's ladder has the messages of the signed one."
scene:
  type: table
  from: "ad-domain-dns: nsupdate with and without -g, host on ws1; smb.conf(5) allow dns updates"
tables:
  "updates to ad.harbor.test":
    columns: [update, signed, dc1 says, record afterward]
    rows: []
simulate:
  - caption: "Task 3: ws1's address, signed with GSS-TSIG as administrator. dc1 checks the signature and adds it."
    tables: {"updates to ad.harbor.test": {set: [["add ws1 A 10.40.0.31", "yes, gss-tsig", NOERROR, "resolves"]]}}
    mark: {"updates to ad.harbor.test": {"add ws1 A 10.40.0.31": ok}}
  - caption: "Task 4: test1, the same kind of update with no signature. allow dns updates = secure only, so dc1 refuses it."
    tables: {"updates to ad.harbor.test": {set: [["add test1 A 10.40.0.99", "no", REFUSED, "no such name"]]}}
    mark: {"updates to ad.harbor.test": {"add test1 A 10.40.0.99": bad}}
  - caption: "Outcome: the sender's root account on ws1 made no difference. Only a Kerberos identity, proved in the update itself, can change the zone."
```

**Predict.** `dc1` refuses the unsigned update. Which DNS response code will `nsupdate` print?

**Task 4.** On `ws1`, send an unsigned update and keep what `nsupdate` prints in an answer file, as the
check reads it:

```bash on:ws1
mkdir -p /root/answers
nsupdate > /root/answers/unsigned-update 2>&1 <<'UPD'
server 10.40.0.11
update add test1.ad.harbor.test 300 A 10.40.0.99
send
UPD
cat /root/answers/unsigned-update
host test1.ad.harbor.test 10.40.0.11
```

- No `-g` and no key: the update goes out unsigned (nsupdate(1)).
- `> /root/answers/unsigned-update 2>&1` sends both the normal output and the error output to the file.

### What happened

```text
update failed: REFUSED
```

`REFUSED` is the DNS response code a server gives when it won't do what was asked for policy reasons (RFC
1035 §4.1.1; RFC 2136 §2.2). `host test1.ad.harbor.test` then finds no such name.

Windows members work the same zone in two steps: their DNS client tries an unsigned update first and, when
it is refused, a secure one (Microsoft Learn, Dynamic DNS Update).

```quiz
question: "Someone on the LAN wants to point srv1.ad.harbor.test at their own machine with nsupdate. What stops them?"
choices:
  - text: "dc1 accepts only updates signed with GSS-TSIG by an account allowed to change that name"
    correct: true
    why: "secure only is the default (smb.conf(5)), and the DNS server applies a signed update with the signer's own rights (Microsoft Learn, Dynamic DNS Update)."
  - text: "Nothing, if they are root on their machine"
    why: "Root on a workstation is not an identity dc1 knows; the unsigned update was refused from root on ws1."
  - text: "The forwarder checks updates before dc1 sees them"
    why: "The forwarder only gets questions dc1 can't answer; updates to ad.harbor.test go to the DCs."
```

## Summary

- The office's public names and the AD names live in two zones on two servers, and each server answers only
  for its own zone.
- A client finds a DC in two lookups: the SRV record gives a host name and a port, and one more lookup gives
  the host's address.
- A DC passes questions outside its zones to its forwarder. Provisioning had pointed the forwarder at the DC
  itself, so you pointed it at the office's name server.
- A dynamic update adds or removes records with a DNS message. You added the workstation's record with an
  update signed by the administrator's Kerberos ticket.
- A signed update has two steps: first the client and the server set up a security context, then the update
  and its reply are signed with it.
- An AD zone refuses an unsigned update, whoever sends it. You saw the server answer with the code for
  refused.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Zone | a part of the DNS name space that a server answers for from what it holds | Two name servers, two zones |
| Forwarder | the server that gets the questions a DC can't answer from its own zones | Two name servers, two zones |
| SRV record | a record that says which hosts offer a service for a domain, and on which port | SRV records, in one line |
| Priority and weight | the lowest priority is tried first; weight says how often to pick each host of equal priority | SRV records, in one line |
| Dynamic update | a DNS message that adds or removes records in a zone | Dynamic updates, signed or not |
| GSS-TSIG | signing DNS messages with a security context set up with Kerberos | Dynamic updates, signed or not |
| TKEY record | the record that carries the tokens that set up the security context | Dynamic updates, signed or not |
| TSIG record | the record that carries a message's signature | Dynamic updates, signed or not |

## Verify

```console
labctl check ad-domain-dns
```

## Security lens

- **Only the DCs for DNS.** A member that asks another resolver can't find a DC, and a resolver an
  attacker controls could send it to the wrong one. Point members at the DCs only (Samba wiki, DNS
  Administration), and give the DCs one trusted forwarder for everything else.
- **Secure-only updates.** Unsigned updates would let anyone move a name. Leave `allow dns updates` at
  `secure only` (smb.conf(5)).
- **A separate AD zone.** `ad.harbor.test` is never served by `ns1`, so the domain's SRV records and host
  names don't have to be visible outside (Samba wiki, Active Directory Naming FAQ).
- **Stale records.** A machine that leaves keeps its record until someone removes it, and in a secure zone
  nobody else can take the name (Microsoft Learn, Dynamic DNS Update). Remove records of retired machines,
  such as `ws1`'s here once it is no longer used.

## Further consideration

1. `ws1` added its record as `administrator`, who may change any record. Why is a member's own computer
   account a better identity for its record, one that may change that record and nothing else?
2. `ws1`'s `/etc/resolv.conf` lists `dc1` and `dc2`. What happens to `www.harbor.test` lookups when `dc2`
   exists but has no forwarder set?
3. The forwarder `ns1` doesn't recurse. Where would Harbor point the DCs' forwarder if members needed
   names on the Internet too?

## Reference

- [RFC 1035: Domain names, implementation and specification](https://www.rfc-editor.org/rfc/rfc1035.html): §4.1.1, response codes
- [RFC 2136: Dynamic updates in the DNS](https://www.rfc-editor.org/rfc/rfc2136.html): the UPDATE message, §2.2; §8, the risk of
  unauthenticated updates (Introduction)
- [RFC 2782: DNS SRV records](https://www.rfc-editor.org/rfc/rfc2782.html): priority, weight, port, target
- [RFC 3645: GSS-TSIG](https://www.rfc-editor.org/rfc/rfc3645.html): §1, no new key distribution needed; §3, the TKEY negotiation and signed messages
- [Samba wiki: Samba Internal DNS Back End](https://wiki.samba.org/index.php/Samba_Internal_DNS_Back_End):
  only the AD zones, `dns forwarder`, no recursion, Kerberos-secured updates on by default
- [Samba wiki: DNS Administration](https://wiki.samba.org/index.php/DNS_Administration): clients use the
  DCs, the forwarder only in `smb.conf`, `samba-tool dns`
- [Samba wiki: Active Directory Naming FAQ](https://wiki.samba.org/index.php/Active_Directory_Naming_FAQ):
  why the AD zone is a subdomain
- [samba-tool(8)](https://www.samba.org/samba/docs/current/man-html/samba-tool.8.html): `dns query`
- [smb.conf(5)](https://www.samba.org/samba/docs/current/man-html/smb.conf.5.html): `dns forwarder`,
  `allow dns updates`
- [nsupdate(1), Debian 13](https://manpages.debian.org/trixie/bind9-dnsutils/nsupdate.1.en.html): `-g`,
  `-d`, `server`, `update add`, `send`
- [Microsoft Learn: Dynamic DNS Update](https://learn.microsoft.com/en-us/windows-server/networking/dns/dynamic-update):
  secure dynamic update with TKEY and TSIG, Windows clients trying unsigned first, stale records
- [Microsoft Learn: Install-ADDSForest](https://learn.microsoft.com/en-us/powershell/module/addsdeployment/install-addsforest):
  `-SkipAutoConfigureDns`, forwarders set at promotion
