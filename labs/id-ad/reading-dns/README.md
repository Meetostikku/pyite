# How a client finds a domain controller: DNS for AD

## Introduction

**What this lesson is about.** `ad-primer` told how Active Directory (AD) grew out of Windows NT domains,
and how every domain controller (DC) became at once a Lightweight Directory Access Protocol (LDAP) server, a
Kerberos Key Distribution Center (KDC) and usually a Domain Name System (DNS) server. This lesson is about
the first thing every member has to do before it can use any of that: find a DC.

**The problem it solves.** A Linux server you are about to join to the domain knows almost nothing. It has an IP address, a DNS
server and a domain name, `ad.harbor.test`. It doesn't know that the DCs are called `dc1` and `dc2`, or
which ports they listen on. It doesn't need to: AD publishes all of that in DNS. Every DC writes records
that say "LDAP for this domain is here, on port 389" and "a Kerberos KDC for this realm is here, on port
88". A client asks DNS, gets a list, and picks one. If `dc1` stops, the list still has `dc2`.

That is why the Samba wiki puts it so firmly: all clients and servers in an AD must use a DNS server that
can resolve the AD zones (Samba wiki, The Samba AD DNS Back Ends).

**Where it came from: the SRV record.** Arnt Gulbrandsen of Troll Technologies, Paul Vixie of the Internet Software Consortium
and Levon Esibov of Microsoft wrote the service (SRV) record's standard in February 2000, replacing an earlier version, Request for Comments (RFC) 2052 ([RFC
2782](https://www.rfc-editor.org/rfc/rfc2782.html)). Windows had the broadcast problem itself, as `ad-primer`
tells: before Windows 2000, clients found a DC through the Windows Internet Name Service or a broadcast on the
local network, and DNS-based discovery needs Windows 2000 DCs or later (Microsoft Learn, DC locator).

**Dynamic updates.** DNS didn't always allow a client to change a zone. RFC 2136, edited by Paul Vixie and
published in April 1997, opens by saying DNS "was originally designed to support queries of a statically
configured database", and that every change was an edit to the zone's master file by hand.

**Where this lesson fits.** This is the second lesson of the module "Active Directory on Samba", after
`ad-primer` and before `ad-reading-secure-defaults`. Its six Parts go from the two zones a DC creates to the
SRV records, sites, signed updates, DCs with several interfaces, and the choice of DNS back end. The labs
`ad-domain-provision`, `ad-domain-dns` and `ad-domain-join-linux` then do each step on the lab domain.

## Before you start

- `basics-dns`: names, zones, record types such as A and NS, and what a resolver does. This lesson adds
  one record type, SRV, and one new kind of DNS change: a client that writes its own record.
- `krb-primer`: the Key Distribution Center (KDC) and service tickets. A secure DNS update is signed with
  a Kerberos ticket, and Kerberos clients find their KDC through DNS.
- `ldap-primer`: what an LDAP server is. In Active Directory (AD) every domain controller is one.
- `ad-primer`: what a domain controller (DC) is, and what sites are. This lesson shows how a computer
  finds a DC in the first place.

## The big picture

This lesson follows the lab domain
built in `ad-domain-provision` and `ad-domain-second-dc`:

```text
ad.harbor.test                     the AD domain; realm AD.HARBOR.TEST, NetBIOS name HARBOR
├── dc1    10.40.0.11              Samba AD DC, also a DNS server for the domain
├── dc2    10.40.0.12              second Samba AD DC and DNS server
├── srv1   10.40.0.21              Linux member (adcli + SSSD), registers its own A record
└── ws1    10.40.0.31              admin workstation: dig, kinit, samba-tool
```

```mermaid
flowchart TD
  A["Why AD needs its own DNS<br/>(the two zones)"] --> B["SRV records<br/>(who serves LDAP and Kerberos)"]
  B --> C["Sites in SRV names<br/>(a DC nearby)"]
  C --> D["Secure dynamic updates<br/>(GSS-TSIG)"]
  D --> E["Multi-homed DCs<br/>(register the LAN only)"]
  E --> F["Internal DNS or BIND9_DLZ,<br/>and keeping AD DNS apart"]
```

```show
title: "What srv1 learns from DNS before it joins"
text: "Step through the questions a new member asks, from a bare resolv.conf to a DC it can use, and what happens when dc1 is stopped."
simplifies: "Each lookup is drawn as one message and answer. The SRV and address answers are the ones the build trials returned; the LDAP ping's reply is cut to the site and a few flags, as adcli info prints them in ad-domain-join-linux."
stage:
  nodes:
    srv1: {at: [80, 170], kind: host, label: "srv1 (new member)"}
    dns: {at: [420, 50], kind: server, label: "dc1 (DNS, 10.40.0.11)"}
    dc1: {at: [420, 290], kind: server, label: "dc1 (LDAP, KDC)"}
    dc2: {at: [760, 290], kind: server, label: "dc2 (LDAP, KDC)"}
  links:
    - srv1-dns
    - srv1-dc1
    - srv1-dc2
    - dc1-dc2
tables:
  "what srv1 knows":
    columns: [question, answer]
    rows:
      - [my domain, ad.harbor.test]
      - [my DNS server, "10.40.0.11, from resolv.conf"]
simulate:
  - caption: "Before: srv1 knows its domain's name and one DNS server, both from /etc/resolv.conf. It has never heard of dc1 or dc2."
  - caption: "Which LDAP servers serve ad.harbor.test? One SRV query. Two answers, each a host name and a port."
    send:
      - {from: srv1, to: dns, label: "SRV? _ldap._tcp", color: "#1c7ed6"}
      - {from: dns, to: srv1, label: "dc1, dc2 : 389", color: "#2b8a3e", at: 0.8}
    tables: {"what srv1 knows": {set: [[LDAP servers, "dc1, dc2, port 389"]]}}
  - caption: "Where is a Kerberos KDC for the realm? The same two hosts, on port 88."
    send:
      - {from: srv1, to: dns, label: "SRV? _kerberos._udp", color: "#1c7ed6"}
      - {from: dns, to: srv1, label: "dc1, dc2 : 88", color: "#2b8a3e", at: 0.8}
    tables: {"what srv1 knows": {set: [[KDCs, "dc1, dc2, port 88"]]}}
  - caption: "An SRV answer names a host, so srv1 asks for dc1's address."
    send:
      - {from: srv1, to: dns, label: "A? dc1", color: "#1c7ed6"}
      - {from: dns, to: srv1, label: "10.40.0.11", color: "#2b8a3e", at: 0.8}
    tables: {"what srv1 knows": {set: [[dc1's address, 10.40.0.11]]}}
  - caption: "A small LDAP query to dc1, the LDAP ping, asks whether it is alive and what it is. It answers with its site and its roles."
    send:
      - {from: srv1, to: dc1, label: "LDAP ping", color: "#1c7ed6"}
      - {from: dc1, to: srv1, label: "site, flags", color: "#2b8a3e", at: 0.8}
    tables: {"what srv1 knows": {set: [[my site, Default-First-Site-Name], [dc1 is, "kdc, writable, closest"]]}}
  - caption: "On another day dc1 is stopped. Its records still point at it, but nothing answers."
    ports: {dc1:srv1: {text: no answer, tone: bad}}
  - caption: "srv1 still holds a second name from the same SRV answers, and dc2 replies."
    send:
      - {from: srv1, to: dc2, label: "LDAP ping", color: "#1c7ed6"}
      - {from: dc2, to: srv1, label: "site, flags", color: "#2b8a3e", at: 0.8}
    ports: {dc2:srv1: {text: answers, tone: ok}}
  - caption: "Outcome: no DC was ever configured on srv1. DNS told it which DCs exist and where, and a list of two is why one DC can stop without the member noticing much."
```

## Concepts for this lesson

- **SRV record** (service record): a DNS record that maps a service name such as `_ldap._tcp.ad.harbor.test`
  to a host and port, with a priority and a weight for choosing between several hosts (RFC 2782).
- **DC locator**: the steps a client follows to find a suitable DC: ask DNS for SRV records, then check
  that the DC answers (Microsoft Learn, Locating Active Directory Domain Controllers).
- **Site**: a part of the network, defined by IP subnets, that AD treats as "close together"; clients
  prefer DCs in their own site (Samba wiki, Active Directory Sites; Microsoft Learn, DC locator).
- **Dynamic update**: a DNS UPDATE message that adds or deletes records in a zone without editing a file
  (RFC 2136).
- **GSS-TSIG** (Generic Security Service transaction signature): signing DNS messages, such as dynamic updates, with a key set up through the Generic
  Security Service Application Programming Interface (GSS-API), in practice Kerberos (RFC 3645).
- **Forwarder**: a DNS server that a server passes questions to when they are outside its own zones
  (smb.conf(5), `dns forwarder`).

## Part 1 — Why AD needs its own DNS

In most networks DNS only turns names into addresses. In AD it does more: clients find their DCs, and the
services on them, by DNS queries. The Samba wiki draws the conclusion: clients must use the DCs as their
name servers, with nothing else in between (Samba wiki, DNS Administration).

A member pointed at a public resolver, or at a home router, gets "no such name" for
`_ldap._tcp.ad.harbor.test` and can't find a DC at all. On Linux that means `/etc/resolv.conf` lists the DCs
and searches the AD domain (Samba wiki, Linux and Unix DNS Configuration). In the domain lab, the members
`ws1`, `srv1` and `fs1` are set up like this, with both DCs listed:

```text
nameserver 10.40.0.11
nameserver 10.40.0.12
search ad.harbor.test
```

The two DCs themselves list only `dc1`, `nameserver 10.40.0.11`, with the same `search` line.

When you provision a domain, Samba creates two forward zones (Samba wiki, DNS Administration):

| Zone | What it holds |
|---|---|
| `ad.harbor.test` | the domain's own zone: hosts such as `dc1` and `srv1`, and the domain's SRV records |
| `_msdcs.ad.harbor.test` | the forest-wide zone, with SRV records for the whole directory, such as which DCs exist |

The zones don't live in a zone file. AD keeps them in the directory itself, in two application
partitions named `DomainDnsZones` and `ForestDnsZones`, and copies them to every DC by normal AD
replication (Microsoft Learn, Active Directory-Integrated DNS Zones). You see exactly that when `dc2`
joins in `ad-domain-second-dc`; its join log says:

```text
Replicating DC=DomainDnsZones,DC=ad,DC=harbor,DC=test
Replicating DC=ForestDnsZones,DC=ad,DC=harbor,DC=test
```

Because both DCs hold the zones, either one can answer a query and either one can accept an update. There
is no "primary" DNS server to lose (Microsoft Learn, Active Directory-Integrated DNS Zones).

**Why store DNS inside AD instead of zone files?** In ordinary DNS (RFC 2136 §1) one server, the primary
master, sits at the root of the zone-transfer graph, and the others, the secondaries, copy the zone from it
by zone transfer.

Microsoft lists what AD storage changes ([Microsoft Learn, AD-integrated DNS
zones](https://learn.microsoft.com/en-us/windows-server/identity/ad-ds/plan/active-directory-integrated-dns-zones)):

- No separate zone-transfer topology has to be set up, because AD replication copies the zone.
- Every DC that runs DNS becomes a master and can write updates.
- Secure dynamic updates let an administrator control which computers may update which names.

The cost follows from the same design: DNS now travels with AD replication, so a record added on one DC is
not on the other until replication has carried it there.

```show
title: "Where the AD records live"
text: "Step through the two zones a Samba DC creates and the names a client will ask for."
simplifies: "Only a few names are shown in each zone; a real zone also has SOA, NS and other SRV records. dc2's entries mirror dc1's."
scene:
  type: tree
  layout: outline
  from: "Samba wiki, DNS Administration (two forward zones); dns_update_list names"
  nodes:
    - {id: dom, label: "ad.harbor.test zone"}
    - {id: dc1a, label: "dc1  A 10.40.0.11", parent: dom}
    - {id: srv1a, label: "srv1  A 10.40.0.21", parent: dom}
    - {id: ldap, label: "_ldap._tcp SRV", parent: dom}
    - {id: krb, label: "_kerberos._udp SRV", parent: dom}
    - {id: msdcs, label: "_msdcs zone"}
    - {id: dcldap, label: "_ldap._tcp.dc SRV", parent: msdcs}
    - {id: guid, label: "<GUID> CNAME dc1", parent: msdcs}
simulate:
  - caption: "The domain's own zone holds ordinary host records: dc1 and, once it registers, the member srv1."
    mark: {dom: {text: "domain zone", tone: info}, dc1a: ok, srv1a: ok}
  - caption: "It also holds the SRV records that say where LDAP and Kerberos are for ad.harbor.test. Any LDAP server for the domain is listed under _ldap._tcp."
    mark: {ldap: {text: "LDAP here", tone: ok}, krb: {text: "KDC here", tone: ok}}
  - caption: "The _msdcs zone is for the whole forest. _ldap._tcp.dc lists only domain controllers, not any LDAP server, and each DC has a CNAME named after its own GUID (globally unique identifier), used by replication."
    mark: {msdcs: {text: "forest zone", tone: info}, dcldap: {text: "DCs only", tone: ok}, guid: muted}
  - caption: "Outcome: everything a client needs to find a DC is in these two zones, stored in the directory and replicated to dc2. A resolver that doesn't know them can't help a member find its domain."
```

```quiz
question: "srv1's /etc/resolv.conf points only at a public resolver on the Internet. What happens when it tries to join ad.harbor.test?"
choices:
  - text: "It can't find a DC: the public resolver has no answer for the AD zone's SRV records"
    correct: true
    why: "The SRV records exist only in the AD zones on dc1 and dc2; clients must use a DNS server that resolves those zones."
  - text: "It joins, but more slowly, because the public resolver forwards to dc1"
    why: "A public resolver knows nothing about dc1 or the internal zone, so it can't forward there."
  - text: "It joins normally, because the domain name is in /etc/hosts"
    why: "/etc/hosts can hold an A record at most; it can't answer SRV queries, which is how a client finds DCs."
```

```quiz
question: "dc1 is stopped for maintenance. A member adds its own address record by sending an update to dc2. Where does the record end up?"
choices:
  - text: "In dc2's copy of the DomainDnsZones partition; dc1 gets it by AD replication when it comes back"
    correct: true
    why: "AD-integrated zones live in the directory on every DC, so any DC accepts the update and replication copies it (Microsoft Learn, Active Directory-Integrated DNS Zones)."
  - text: "Nowhere: only the first DC of the domain may change the zone"
    why: "There is no primary DNS server in an AD-integrated zone; every DC that holds the zone can write it."
  - text: "In a zone file on dc2, which an administrator copies to dc1 later"
    why: "The zones aren't kept in files; they are directory objects, replicated like users and groups."
```

## Part 2 — SRV records: who serves LDAP and Kerberos

**The problem SRV solves.** RFC 2782's overview puts it in one line: "one must either know the exact address
of a server to contact it, or broadcast a question." An SRV record lets administrators run several servers
for one domain, move a service from host to host "with little fuss", and designate some hosts as primaries
and others as backups ([RFC 2782](https://www.rfc-editor.org/rfc/rfc2782.html)). The cost is that DNS
becomes a prerequisite: a client that can't read the records can't find a DC by DNS.

An **SRV record** (RFC 2782) answers the question "which hosts offer this service for this domain, and on
which port?". Its name is built from the service, the transport protocol and the domain, each service and
protocol label starting with an underscore so it can't clash with a host name:

```text
_ldap._tcp.ad.harbor.test.  TTL  IN  SRV  0 100 389 dc1.ad.harbor.test.
 |     |    |                TTL      |   | |   |   |
 |     |    domain                    |   | |   |   target host
 |     transport protocol             |   | |   port
 service                              |   | weight
                                      |   priority
                                      record type
```

The TTL, how long a resolver may keep the record, is the zone's default; this lesson gives no number for
it. The other fields are worth knowing because they carry the primary-and-backup idea above: priority
says which hosts to try first, and weight shares the load among hosts of the same priority. RFC 2782
adds that weight is for static selection, not dynamic load balancing. Their exact meanings (RFC 2782):

| Field | Meaning |
|---|---|
| Priority | a client MUST try the lowest-numbered priority it can reach first |
| Weight | among records of the same priority, larger weights SHOULD be picked proportionately more often; use 0 when there is nothing to choose |
| Port | the port of the service on the target host |
| Target | the host's name, which the client then looks up for its address; a target of `.` means the service is decidedly not available |

### The names a DC registers

Every writable DC registers a fixed set of SRV names, listed in Microsoft's AD specification (`MS-ADTS`,
SRV Records); Samba registers the same names from its `dns_update_list` file (Samba wiki, Testing Dynamic
DNS Updates). The ones you meet most:

| SRV name | Port | Answers the question |
|---|---|---|
| `_ldap._tcp.ad.harbor.test` | 389 | which LDAP servers serve this domain? |
| `_ldap._tcp.dc._msdcs.ad.harbor.test` | 389 | which of them are domain controllers? |
| `_kerberos._udp.ad.harbor.test`, `_kerberos._tcp.ad.harbor.test` | 88 | where is a Kerberos KDC for the realm? |
| `_kpasswd._udp.ad.harbor.test`, `_kpasswd._tcp.ad.harbor.test` | 464 | where can a user change a password? |
| `_gc._tcp.ad.harbor.test` | 3268 | where is a global catalog (GC), the forest-wide index? |
| `_ldap._tcp.pdc._msdcs.ad.harbor.test` | 389 | which DC holds the primary domain controller (PDC) emulator role? |

The Kerberos names work for MIT Kerberos clients too. With `dns_lookup_kdc = true` in `krb5.conf`, a
client that has no KDC listed for a realm asks for `_kerberos._udp` and `_kerberos._tcp` under the realm
name, here `AD.HARBOR.TEST` (MIT Kerberos, Realm configuration decisions; krb5.conf). This only works
because the realm is the DNS domain name in capitals.

<details class="deeper"><summary>Going deeper: every name a Samba DC registers, and the GUID name replication uses</summary>

Samba keeps the list of records a DC must have in a template, `dns_update_list`, in its source tree
(`source4/setup/dns_update_list`) and in the DC's private directory. Each line is a record type, a name and
a target, with variables such as `${HOSTNAME}`, `${DNSDOMAIN}` and `${SITE}` that `samba_dnsupdate` fills
in, and conditions such as `${IF_RWDC}` (only on a writable DC) or `${IF_PDC}` (only on the PDC emulator).
The groups in the file, read for dc1:

| Lines in `dns_update_list` | For dc1, that means |
|---|---|
| `A ${HOSTNAME} $IP` | `dc1.ad.harbor.test` has its LAN address |
| `${IF_DC}CNAME ${NTDSGUID}._msdcs.${DNSFOREST} ${HOSTNAME}` | an alias named after dc1's DSA object GUID, pointing at `dc1.ad.harbor.test` |
| `${IF_RWDC}SRV _ldap._tcp...`, `_kerberos._tcp/_udp...`, `_kpasswd._tcp/_udp...` | the general SRV names of Part 2, ports 389, 88 and 464 |
| `${IF_DC}SRV _ldap._tcp.${SITE}._sites...` and `_kerberos._tcp.${SITE}._sites...` | the site-specific copies of Part 3, for `Default-First-Site-Name` |
| `${IF_PDC}SRV _ldap._tcp.pdc._msdcs.${DNSDOMAIN}` | dc1 holds the PDC emulator role, so it alone has this one |
| `${IF_RWGC}A gc._msdcs.${DNSFOREST}`, `SRV _gc._tcp...` | dc1 is a global catalog, on port 3268 |
| `A DomainDnsZones.${DNSDOMAIN}`, `A ForestDnsZones.${DNSFOREST}` | the DNS application partitions, with their own SRV names |

The list matches the names Microsoft's specification gives a writable DC (`MS-ADTS`, SRV Records), so a
Windows member finds a Samba DC exactly as it finds a Windows one.

The odd one out is the **CNAME**, an alias record. Its name holds a globally unique identifier (GUID), that
of the object for dc1's directory server, or directory system agent (DSA). Each writable DC registers an
alias of the form `<DSA GUID>._msdcs.<forest>`, its "GUID-based DNS name" (`MS-ADTS`, Non-SRV Records). It
isn't for members: a DC that replicates from a partner finds it by this name, which leads to the partner's
address record (Microsoft Learn, Replication error 8524).

When that lookup fails, Windows reports replication error 8524, "a DNS lookup failure" (Microsoft Learn,
Replication error 8524). For dc1, whose DSA object GUID `samba-tool drs showrepl` prints in
`ad-domain-second-dc` as `ab498a4c-5e8b-4916-ab0b-2316f0636d02`, the alias is
`ab498a4c-5e8b-4916-ab0b-2316f0636d02._msdcs.ad.harbor.test`.

`samba_dnsupdate --verbose --all-names`, run as root on a DC, sends every name in the list again; the
Samba wiki gives it as the way to test and repair a DC's registrations (Samba wiki, Testing Dynamic DNS
Updates). Which program the DC calls for this is the `dns update command` setting, by default
`samba_dnsupdate`, which updates the DC's own names with signed updates (smb.conf(5)).

</details>

### What the lab domain answers

In `ad-domain-dns` only dc1 exists, so every SRV name has one answer. Once dc2 has joined in
`ad-domain-second-dc`, `host -t SRV` from ws1 gives two (from the build trials):

```text
_ldap._tcp.ad.harbor.test has SRV record 0 100 389 dc1.ad.harbor.test.
_ldap._tcp.ad.harbor.test has SRV record 0 100 389 dc2.ad.harbor.test.
_kerberos._udp.ad.harbor.test has SRV record 0 100 88 dc1.ad.harbor.test.
_kerberos._udp.ad.harbor.test has SRV record 0 100 88 dc2.ad.harbor.test.
_ldap._tcp.dc._msdcs.ad.harbor.test has SRV record 0 100 389 dc1.ad.harbor.test.
_ldap._tcp.dc._msdcs.ad.harbor.test has SRV record 0 100 389 dc2.ad.harbor.test.
```

Both DCs have priority 0 and weight 100, the same values Microsoft shows for a Windows DC (Microsoft Learn,
Verify that SRV DNS records have been created). So neither is preferred: a client may pick either. That is
what lets logins go on when `dc1` is stopped in `ad-domain-second-dc`: `dc2` is still in the list. That
lab's `KRB5_TRACE` shows the cost of the fallback: `kinit` sent its first request to `dc1`, the first SRV
answer, and about five seconds later sent it to `dc2`, which answered.

<details class="deeper"><summary>Going deeper: how a client picks among SRV records, by the RFC</summary>

RFC 2782 gives the order a client works through, one priority at a time:

1. Take the records with the lowest priority number; higher numbers are only for when none of these
   answer.
2. Put the records with weight 0 first, the rest in any order.
3. Add up the weights, and write next to each record the running sum so far.
4. Pick a random number from 0 to the total, and choose the first record whose running sum is at least
   that number. Try it, take it out of the list, and repeat with what is left.

Worked example with Harbor's records: dc1 and dc2, weight 100 each, total 200. If dc1 is listed first, its
running sum is 100 and dc2's is 200. A random number from 0 to 100 picks dc1, one above 100 picks dc2: each
is first about half the time, and the other is tried next.

With weights of 300 and 100, the first host would be tried first about three times in four. Weight is for
sharing load among servers that are equally good; priority is for "use this one only if the others are
down". The RFC adds that administrators SHOULD use weight 0 when there is no choosing to do; AD gives every
DC 100, so all are equal either way.

The RFC says SHOULD, not MUST, for the weighted order, and clients differ. The trace above, one run of MIT
`kinit`, tried `dc1` before `dc2`; one run can't show whether a client randomizes. What every client does is
the part that matters for availability: when the first target doesn't answer, it moves on to the next.

Two smaller rules: an SRV answer may carry the targets' addresses in its additional section, which the
client SHOULD use instead of asking again, and a single record whose target is `.` means the service is
decidedly not offered here, so the client stops (RFC 2782, usage rules).

</details>

### Finding a DC, step by step

Finding a DC is a short conversation. Windows calls it the DC locator: ask DNS for the SRV records, then
send a small LDAP query over UDP to the DCs in the answer, and use the one that replies first (Microsoft
Learn, DC locator). Linux tools do the same in their own way. Here is `adcli join` on srv1, in the words
of its own log from the build trials:

```text
 * Resolving: _ldap._tcp.ad.harbor.test
 * Performing LDAP DSE lookup on: 10.40.0.11
 * Successfully discovered: ad.harbor.test
```

A DSE lookup reads the LDAP server's root DSE (directory system agent-specific entry), the entry at the very top that
describes the server itself (RFC 4512 §5.1).

```show
title: "srv1 finds a domain controller"
text: "Step through what adcli on srv1 asks before it can join ad.harbor.test."
simplifies: "The A lookups for both targets are drawn as one; the answers are the ones the build trials returned. The join itself, over Kerberos and LDAP, is left out."
scene:
  type: ladder
  from: "id-ad build trials: adcli join -v on srv1, host -t SRV on ws1; RFC 2782"
  parties: [{srv1: "srv1 (adcli)"}, {dns: "dc1 (DNS)"}, {dc: "dc1 (LDAP)"}]
simulate:
  - caption: "srv1 knows only its domain name. adcli asks DNS which LDAP servers serve ad.harbor.test."
    send: [{from: srv1, to: dns, label: "SRV? _ldap._tcp.ad.harbor.test"}]
  - caption: "dc1's DNS server answers with two SRV records, one per DC, both with priority 0 and weight 100."
    send: [{from: dns, to: srv1, label: "SRV 0 100 389 dc1, dc2",
            pdu: {proto: DNS answer, record 1: "0 100 389 dc1.ad.harbor.test.", record 2: "0 100 389 dc2.ad.harbor.test."}, new: [record 1, record 2]}]
  - caption: "An SRV answer gives names, not addresses. srv1 looks up the target's A record."
    send: [{from: srv1, to: dns, label: "A? dc1.ad.harbor.test"}, {from: dns, to: srv1, label: "A 10.40.0.11"}]
  - caption: "adcli reads the root DSE of the LDAP server at 10.40.0.11 to learn about the domain."
    send: [{from: srv1, to: dc, label: "LDAP: read root DSE"}]
  - caption: "dc1 answers. adcli reports: Successfully discovered: ad.harbor.test."
    send: [{from: dc, to: srv1, label: "root DSE: domain info"}]
    mark: {srv1: "DC found"}
  - caption: "Outcome: no DC name was configured on srv1. Everything came from DNS, which is why a wrong resolver or a wrong address in DNS breaks the join before it starts."
```

```quiz
question: "_kerberos._udp.ad.harbor.test returns two records: 0 100 88 dc1 and 0 100 88 dc2. Which KDC does a client use?"
choices:
  - text: "Either one: same priority and equal weights mean no preference, and the client falls back to the other if one doesn't answer"
    correct: true
    why: "RFC 2782 has the client try the lowest priority first and choose by weight within it; equal weights give each target the same chance."
  - text: "Always dc1, because it is listed first"
    why: "The order of records in a DNS answer carries no meaning in RFC 2782; priority and weight decide."
  - text: "Neither: port 88 means the record is for LDAP"
    why: "Port 88 is Kerberos; LDAP is on 389, as the _ldap._tcp records show."
```

This read has a name of its own, the **LDAP ping**. It asks the root DSE for one attribute, `Netlogon`,
with a filter that names the domain, and Windows sends it over UDP (`MS-ADTS`, LDAP Ping; Microsoft
Learn, DC locator).

Microsoft's page describes the ping's job rather than the reason for UDP: the
Netlogon service sends the datagram to the DCs DNS listed, each DC that is up answers, the client takes
the one that responds first, and it caches that DC so later requests see a consistent view of the
directory ([Microsoft Learn, DC locator](https://learn.microsoft.com/en-us/windows-server/identity/ad-ds/manage/dc-locator)).
adcli's source sends the same query as connectionless LDAP (adcli, `addisco.c`).

The DC's reply is one packed value: its own name, the domain and forest names, the site the DC is in,
the site it thinks the client is in, and flags that say what this DC can do (`MS-ADTS`, Domain
Controller Response to an LDAP Ping). Samba answers it through its `cldap` service, one of the services a
DC runs by default (smb.conf(5), `server services`). `adcli info` prints the reply; you run it on srv1
in `ad-domain-join-linux`.

```show
title: "What dc1 says about itself in an LDAP ping"
text: "Step through adcli info's answer on srv1, field by field."
simplifies: "Only the [domain] and [computer] blocks are shown. The flag names are adcli's short forms of the DS_ flags in MS-ADTS."
scene:
  type: terminal
  host: "root@srv1"
  prompt: "#"
  from: "ad-domain-join-linux, Task 1: adcli info on srv1; MS-ADTS 6.3.3.2 (flags, site names)"
simulate:
  - caption: "adcli finds the DCs through SRV, pings them, and prints what the DC that answered said."
    run:
      cmd: "adcli info ad.harbor.test"
      out: |
        [domain]
        domain-name = ad.harbor.test
        domain-short = HARBOR
        domain-forest = ad.harbor.test
        domain-controller = dc1.ad.harbor.test
        domain-controller-site = Default-First-Site-Name
        domain-controller-flags = pdc gc ldap ds kdc timeserv closest writable good-timeserv full-secret
        domain-controller-usable = yes
        domain-controllers = dc1.ad.harbor.test
        [computer]
        computer-site = Default-First-Site-Name
  - caption: "The names: the DNS domain, its NetBIOS short name HARBOR, and the forest, which is the same name because this is the forest's first domain."
    run: {hl: {"domain-short = HARBOR": info, "domain-forest = ad.harbor.test": info}}
  - caption: "Two sites: the one dc1 is in, and the one dc1 worked out for srv1. They match, so dc1 is a good choice."
    run: {hl: {"domain-controller-site = Default-First-Site-Name": ok, "computer-site = Default-First-Site-Name": ok}}
  - caption: "The flags. kdc: it is a KDC. writable: not a read-only DC. gc: a global catalog. pdc: it holds the PDC emulator role."
    run: {hl: {"domain-controller-flags": ok}}
  - caption: "closest is the flag MS-ADTS sets when the DC is in the same site as the client. A client that sees it missing looks for a DC in its own site."
    run: {hl: {"closest": warn}}
  - caption: "timeserv says dc1 runs a time service for members; good-timeserv says it is set up as a reliable time source. Kerberos depends on clocks that agree."
    run: {hl: {"timeserv": info}}
  - caption: "Outcome: one small UDP query told srv1 which domain this is, what dc1 can do, and where srv1 sits in the site map. With only one DC so far, domain-controllers lists dc1 alone."
```

```quiz
question: "An LDAP ping to a DC comes back without the closest flag. What does that tell the client?"
choices:
  - text: "The DC isn't in the site it worked out for the client, so a DC in the client's own site would be better"
    correct: true
    why: "MS-ADTS sets DS_CLOSEST_FLAG when the server is in the same site as the client; the reply also carries the client's site name, so the client can ask DNS for that site's DCs."
  - text: "The DC is down"
    why: "A DC that is down sends no reply at all; a reply without the flag comes from a working DC in another site."
  - text: "The client must not use this DC"
    why: "The DC is usable; it is only not the nearest one. A client uses it if no DC in its own site answers."
```

<details class="deeper"><summary>Going deeper: inside the LDAP ping</summary>

**The request.** An ordinary LDAP search of the root DSE, base `""`, for the attribute `Netlogon`. The
filter is an AND of equality tests, any of which may be left out: `DnsDomain` (the domain's DNS name),
`Host` (the client's NetBIOS name), `DnsHostName`, `User` (an account name to check), `AAC` (account
control bits), `DomainSid`, `DomainGuid`, and `NtVer`, which says which reply formats the client
understands (`MS-ADTS`, LDAP Ping). adcli's filter is `(&(DnsDomain=ad.harbor.test)(NtVer=\06\00\00\00))`
with the domain filled in (`addisco.c`). An `NtVer` of 6 sets the bits `NETLOGON_NT_VERSION_5` and
`NETLOGON_NT_VERSION_5EX` (`MS-ADTS`, NETLOGON_NT_VERSION Options Bits), which asks for the newest
reply, `NETLOGON_SAM_LOGON_RESPONSE_EX`.

**The reply.** One `Netlogon` value in a search entry with an empty name. Its fields, by the spec's
names (`MS-ADTS`, Domain Controller Response to an LDAP Ping):

| Field | What dc1 puts there |
|---|---|
| `Flags` | the `DS_` flags; adcli prints dc1's as `pdc gc ldap ds kdc timeserv closest writable good-timeserv full-secret` |
| `DomainGuid` | the GUID of the domain partition |
| `DnsForestName`, `DnsDomainName` | `ad.harbor.test`, twice |
| `DnsHostName`, `NetbiosComputerName` | `dc1.ad.harbor.test`, `DC1` |
| `NetbiosDomainName` | `HARBOR` |
| `DcSiteName` | the DC's own site |
| `ClientSiteName` | the client's site, worked out from its address (Part 3) |
| `NextClosestSiteName` | only when asked for, and only at DC functional level 2008 or higher: the nearest other site |

Each flag has one rule in the spec. `DS_CLOSEST_FLAG`: "the server is in the same site as the client".
`DS_WRITABLE_FLAG`: the server is not a read-only DC. `DS_GC_FLAG`: set only when the root DSE's
`isGlobalCatalogReady` is true. `DS_FULL_SECRET_DOMAIN_6_FLAG`: a writable DC newer than Windows Server
2003. `DS_LDAP_FLAG` and `DS_DS_FLAG` are always set. adcli prints them in lower case without the
prefix, which is the `domain-controller-flags` line above.

**Two more things a ping can tell.** If the filter names a `User` that doesn't exist in the domain, or
is disabled, the reply's operation code says "user unknown" instead (`MS-ADTS`). A DC that isn't ready,
for instance one whose directory isn't synchronized yet, answers with a "paused" code. So a ping is more
than "are you up?": it is "are you a usable DC for this domain, and for this account?".

**What the client does with the answers.** Windows sends the ping to the DCs from the SRV answer, takes
the one that replies first, and caches it, "so that it isn't necessary to repeat the discovery process"
(Microsoft Learn, DC locator). `samba-tool domain info <address>`, which you run in
`ad-domain-provision`, asks one DC the same way: Samba's code calls it getting "domain infos via cldap",
and its `Server site` and `Client site` lines are `DcSiteName` and `ClientSiteName` (Samba source,
`python/samba/netcmd/domain/info.py`).

</details>

## Part 3 — Sites in SRV names: a DC nearby

A company with two offices doesn't want a laptop in one office signing in through a DC across a slow link.
AD's answer is **sites**: groups of IP subnets that are well connected, each with its own DCs (Samba wiki,
Active Directory Sites). A new domain has one site, `Default-First-Site-Name`; in the trials, dc2's join
log shows it being placed there:

```text
Adding CN=NTDS Settings,CN=DC2,CN=Servers,CN=Default-First-Site-Name,CN=Sites,CN=Configuration,DC=ad,DC=harbor,DC=test
```

Sites show up in DNS as an extra pair of labels, `<site>._sites`. Besides the general records, each DC
registers site-specific copies for the site it is in (`MS-ADTS`, SRV Records):

| General name | Site-specific name |
|---|---|
| `_ldap._tcp.dc._msdcs.ad.harbor.test` | `_ldap._tcp.Default-First-Site-Name._sites.dc._msdcs.ad.harbor.test` |
| `_ldap._tcp.ad.harbor.test` | `_ldap._tcp.Default-First-Site-Name._sites.ad.harbor.test` |
| `_kerberos._tcp.ad.harbor.test` | `_kerberos._tcp.Default-First-Site-Name._sites.ad.harbor.test` |

A client that knows its site asks for the site-specific name and gets only nearby DCs. If it doesn't know
its site yet, it asks the general name. The DC that answers works out the client's site from the
client's IP subnet, and if it isn't in that site itself, it tells the client the site's name; the client
then asks DNS again with the site in the name, and caches the result (Microsoft Learn, DC locator).

SSSD on Linux members does the same. Its `ad_enable_dns_sites` option, true by default, makes it first
try AD site discovery and fall back to the general SRV records if no site is found; `ad_site` names a site
by hand (sssd-ad(5)).

```show
title: "A client in a branch office finds a nearby DC"
text: "Step through a site-aware lookup in a domain with two sites."
simplifies: "The lab domain has one site until ad-domain-sites adds a second; Branch-Site and dc3 are examples, not lab nodes. Each row stands for _ldap._tcp.[<site>._sites.]dc._msdcs.ad.harbor.test. The LDAP ping is shortened to the site name it returns."
scene:
  type: table
  from: "MS-ADTS SRV Records (site names); Microsoft Learn, DC locator (closest site)"
tables:
  "SRV records":
    columns: [SRV name, targets]
    rows:
      - ["general (no site)", "dc1, dc2, dc3"]
      - ["Default-First-Site-Name", "dc1, dc2"]
      - ["Branch-Site", "dc3"]
  "the client":
    columns: [step, knows]
    rows: []
simulate:
  - caption: "A new laptop in the branch office doesn't know its site. It asks the general name and gets all three DCs."
    mark: {"SRV records": {"general (no site)": info}}
    tables: {"the client": {set: [["first query", "any DC"]]}}
  - caption: "It reaches dc1 in the main office. dc1 matches the laptop's IP subnet to Branch-Site and, since dc1 isn't there, tells the laptop its site name."
    tables: {"the client": {set: [["first query", "any DC"], ["LDAP ping to dc1", "my site is Branch-Site"]]}}
  - caption: "The laptop asks DNS again, this time for the Branch-Site name. Only dc3 comes back."
    mark: {"SRV records": {"Branch-Site": ok}}
    tables: {"the client": {set: [["first query", "any DC"], ["LDAP ping to dc1", "my site is Branch-Site"], ["site query", "dc3"]]}}
  - caption: "Outcome: sign-ins stay inside the branch. If dc3 is down, the client can still fall back to a DC in another site. The site names in SRV records are what make this possible."
```

```quiz
question: "What does the label pair Default-First-Site-Name._sites add to an SRV name?"
choices:
  - text: "It narrows the answer to DCs registered for that site"
    correct: true
    why: "Each DC registers site-specific copies of its LDAP and Kerberos records for its own site, so a client that knows its site gets nearby DCs."
  - text: "It names the DNS server that must answer the query"
    why: "Any DNS server holding the zone answers; the labels are part of the record's name, not a server choice."
  - text: "It is required for every query; without it no DC is found"
    why: "The general names without a site still list every DC; clients use them before they know their site."
```

### How a DC knows which site a client is in

A site is defined by **subnet objects**. Each names an IP range, such as `10.40.0.0/24`, and the site it
belongs to. They live in the configuration partition, so every DC in the forest has the same map (Microsoft
Learn, Active Directory Replication Concepts). When an LDAP ping arrives, the DC looks for the subnet object
that holds the client's address and answers with that subnet's site (`MS-ADTS`, Domain Controller Response
to an LDAP Ping).

Two cases in that rule matter in practice:

- **Only one site in the forest.** Then that site is the answer for every client, whatever its address.
  That is why `samba-tool domain info` in `ad-domain-provision` prints `Client site :
  Default-First-Site-Name` for ws1.
- **Several sites, and no subnet holds the client's address.** Then the client's site is empty.
  Microsoft calls these unmapped subnets one of the most common and disruptive topology defects: such a
  client is given an arbitrary DC, often a remote one, and a Windows DC logs it as `NO_CLIENT_SITE` in
  its `netlogon.log` (Microsoft Learn, Design sites, site links, and the replication topology). The
  rule is that every routed subnet with members maps to exactly one site.

A DC registers its site-specific names for its own site. Samba's `samba_dnsupdate` also covers sites
that have no DC: it copies every `${SITE}` line of `dns_update_list` for each uncovered site, with the
comment "Perform automatic site coverage by default" (Samba source, `samba_dnsupdate`). So a branch site
without a DC still gets site-specific names, pointing at a DC elsewhere.

### Between sites: site links and their schedule

Sites are joined by **site links**, objects that say "these sites can replicate with each other, at this
cost". A new forest has one, `DEFAULTIPSITELINK` (Microsoft Learn, Design sites, site links, and the
replication topology). Each link has three settings:

| Setting | What it means | Default |
|---|---|---|
| Cost | how much this route is preferred; lower wins, and costs add up along a path through several sites | 100 |
| Replication interval | how often DCs replicate over the link while it is open | 180 minutes |
| Schedule | the hours the link is open | always |

Inside a site, a change goes out almost at once and uncompressed; between sites, replication follows the
link's schedule and is compressed to save the slow link (same source).

The Knowledge Consistency Checker (KCC) of Part 4 in `ad-primer` builds the connections from these objects:
a two-way ring inside each site, and between sites connections from a few DCs called bridgehead servers
(Microsoft Learn, Active Directory Replication Concepts). Samba runs its own KCC, `samba_kcc` (smb.conf(5),
`samba kcc command`).

### Sites in Samba

`samba-tool` has commands for the site map (samba-tool(8)):

- `samba-tool sites list` and `samba-tool sites view <site>`: show the sites, or one site.
- `samba-tool sites create <site>` and `samba-tool sites remove <site>`: add or delete a site.
- `samba-tool sites subnet create <subnet> <site>`: add a subnet object, such as `10.41.0.0/24`, for a
  site; `subnet set-site <subnet> <site>` moves it, `subnet remove <subnet>` deletes it, and `subnet
  list <site>` and `subnet view <subnet>` show them.

The Samba wiki adds two cautions. A site made with `samba-tool sites create` "will not be part of any
site link", so DCs in it don't replicate with anyone; the wiki recommends creating sites and links with
Microsoft's Active Directory Sites and Services tool instead, and says `samba-tool` "doesn't yet support
all the features" sites need (Samba wiki, Active Directory Sites). A new DC is placed in a site with
`--site=<name>` on `samba-tool domain join`. Clients detect their site when they start, not when a user
signs in, so a changed subnet takes effect after their next restart (same page).

```show
title: "One change, two sites"
text: "Step through a password change on dc1 reaching dc2 in the same site, and dc3 in a branch office across a site link."
simplifies: "Harbor has one site until ad-domain-sites adds a second; Branch-Site and dc3 are examples, not lab nodes. The delays are Microsoft's documented defaults for Windows DCs; this lesson doesn't measure Samba's own timers."
stage:
  nodes:
    dc1: {at: [120, 80], kind: server, label: "dc1 (main site)"}
    dc2: {at: [120, 280], kind: server, label: "dc2 (main site)"}
    dc3: {at: [720, 180], kind: server, label: "dc3 (Branch-Site)"}
  links:
    - dc1-dc2
    - dc1-dc3
tables:
  "the change is on":
    columns: [DC, how it got there]
    rows:
      - [dc1, "written here"]
simulate:
  - caption: "A user's password changes on dc1. Only dc1 has the new value."
  - caption: "Inside a site, replication is driven by change notification: dc1 tells its partner shortly after the change, 15 seconds by Microsoft's default, and dc2 pulls it, uncompressed."
    send:
      - {from: dc1, to: dc2, label: "notify, then pull", color: "#2b8a3e"}
    tables: {"the change is on": {set: [[dc2, "notified, same site"]]}}
  - caption: "Between the sites there is one site link: cost 100, replication every 180 minutes, open all day. dc3 waits for the link's next interval."
    ports: {dc1:dc3: {text: "cost 100, 180 min", tone: info}}
  - caption: "At the interval, dc3 pulls the change over the link, compressed to spare the slow line."
    send:
      - {from: dc1, to: dc3, label: "scheduled, compressed", color: "#1c7ed6"}
    tables: {"the change is on": {set: [[dc3, "site link schedule"]]}}
  - caption: "Outcome: DCs in one site agree within seconds; a DC across a site link can lag by up to the link's interval. A branch user who changed a password at the main office may find the branch DC hasn't heard of it yet."
```

```quiz
question: "Harbor adds a second site and a subnet object for the branch, 10.41.0.0/24. A new branch printer subnet, 10.42.0.0/24, gets no subnet object. Which DC does a member on 10.42.0.0/24 use?"
choices:
  - text: "Whatever DC answers first from the general SRV names, possibly one in the main office: its site comes back empty"
    correct: true
    why: "With several sites, a client whose address is in no subnet object gets no site (MS-ADTS), so it can't ask for site-specific names and takes an arbitrary DC."
  - text: "A branch DC, because 10.42 is close to 10.41"
    why: "DCs match addresses to subnet objects, not to nearby numbers; an address in no subnet object has no site."
  - text: "None: the member can't sign in at all"
    why: "The general SRV names still list every DC, so the member finds one; it just may not be a near one."
```

```quiz
question: "Three sites: Main to Branch costs 100, Branch to Depot costs 100, Main to Depot costs 300. Which route does the KCC prefer for Main to Depot?"
choices:
  - text: "Through Branch, total cost 200, because costs add along a path and the lowest total wins"
    correct: true
    why: "Costs are added along a transitive path, and lower cost is preferred (Microsoft Learn, Design sites, site links, and the replication topology)."
  - text: "The direct link, because a direct link always wins"
    why: "Directness doesn't count, only the summed cost; 300 is more than 100 + 100."
  - text: "Both, alternately"
    why: "Cost picks one preferred route; the other is there if the cheaper one fails."
```

<details class="deeper"><summary>Going deeper: the next closest site, cached choices, and how the KCC copes with failures</summary>

**When the own site has no answer.** A client that has already tried the DCs of its own site and found
none takes a DC from a less optimal site (Microsoft Learn, DC locator). Since Windows Server 2008 a
client can also ask, in its LDAP ping, for the **next closest site**: the `NtVer` bit
`NETLOGON_NT_VERSION_WITH_CLOSEST_SITE`, honored by DCs at DC functional level 2008 or higher, makes the
DC add `NextClosestSiteName`, the site with the lowest link cost from the client's own (`MS-ADTS`,
NETLOGON_NT_VERSION Options Bits; Domain Controller Response to an LDAP Ping). Harbor is at the 2008 R2
level, high enough.

**Cached, then rechecked.** The client caches the DC it found. If that DC isn't in the client's best site,
the cache entry is dropped after 15 minutes and the client looks for a DC in its own site again (Microsoft
Learn, DC locator). So a branch laptop that fell back to the main office during a branch outage moves
back on its own.

**More site records than its own site.** In Microsoft's model a DC registers site-specific records for its
own site, for sites an administrator lists, and, with automatic site coverage, for nearby sites that have
no DC (`MS-ADTS`, SRV Records). Samba does the last part in `samba_dnsupdate`, which asks its KCC code
which sites are uncovered and registers the site-specific names for them too (Samba source,
`samba_dnsupdate`, `uncovered_sites_to_cover`).

**How the KCC builds and repairs.** It runs on every DC every 15 minutes and creates only inbound connection
objects. Inside a site it keeps the ring short with extra connections, so no DC is more than three hops from
any other.

In each site one DC, the Inter-Site Topology Generator, works out the connections to other sites. A partner
is given up only after failures last long enough, by default 2 hours for both an intra-site neighbor and an
inter-site link (Microsoft Learn, Design sites, site links, and the replication topology). These are Windows
numbers; Samba's KCC is its own implementation and this lesson doesn't measure it.

**Bridging.** By default every site link of a transport is "bridged": the KCC may route through a middle
site and add up the costs. Turning that off, and making explicit site link bridges, is only for networks
that aren't fully routed, such as a branch that reaches its hub and nothing beyond (same source).

</details>

## Part 4 — Secure dynamic updates: a member writes its own A record

DCs don't wait for an administrator to type their records in. Samba's `samba_dnsupdate` checks the
records listed in `dns_update_list` when Samba starts and then every 10 minutes, and adds any that are
missing (Samba wiki, Testing Dynamic DNS Updates). Members do the same for their own A record. Both use
**dynamic update**, the DNS UPDATE message (RFC 2136).

Before RFC 2136, every change was an edit to the zone's master file by hand. UPDATE adds or deletes records
over the network, and it is atomic: if any prerequisite fails, nothing changes.

Its own security section warns that without protection it lets anyone who can reach the server alter its
zones, "a serious increase in vulnerability" ([RFC 2136
§8](https://www.rfc-editor.org/rfc/rfc2136.html#section-8)).

An update that anyone can send is dangerous: whoever can change `srv1`'s A record can send srv1's users to
another machine. So AD zones accept only **secure** updates. In Samba that is `allow dns updates = secure
only`, the default (smb.conf(5)); the Samba wiki says the internal DNS has Kerberos-based dynamic updates
on by default (Samba wiki, Samba Internal DNS Back End).

"Secure" here means **GSS-TSIG** (RFC 3645). Plain TSIG ([RFC
2845](https://www.rfc-editor.org/rfc/rfc2845.html), since replaced by RFC 8945) authenticates DNS
transactions using a secret key that both ends share.

RFC 3645 adds an algorithm for TSIG built on the Generic Security Service Application Program Interface
(GSS-API), and its introduction names the benefit: the protocol designer "does not need to create new key
distribution or key management systems", because the security mechanism, here Kerberos, manages keys ([RFC
3645 §1](https://www.rfc-editor.org/rfc/rfc3645.html#section-1)). Every domain member already has Kerberos
keys, so no DNS key has to be handed out.

The client and the DNS server first set up a security context by passing GSS-API tokens to each other in
TKEY (transaction key, [RFC 2930 §4.3](https://www.rfc-editor.org/rfc/rfc2930.html#section-4.3)) records;
with Kerberos, the client's token carries a service ticket for the DNS server. Then each UPDATE is signed
with that context, the signature carried in a TSIG (transaction signature) record, and the server's reply is
signed too (RFC 3645 §3; Microsoft Learn, Dynamic DNS Update).

The price is the TKEY exchange before the first signed update, and a dependency: if the member can't get a
Kerberos ticket for the DNS server, it can't update its record.

Microsoft adds that the server then makes the change with the client's own rights, so an account can be
allowed to change its own name and nothing else (Microsoft Learn, Dynamic DNS Update).

### How srv1 registers itself

On a Linux member, SSSD sends the update. In `sssd.conf` the options that matter are these; they decide
which address is published, how often the update is repeated, and whether it is signed, so they are
where a wrong or missing record starts (sssd-ad(5)):

| Option | What it does | Default |
|---|---|---|
| `dyndns_update` | update the AD DNS server with this client's IP address, secured with GSS-TSIG | true |
| `dyndns_iface` | the interfaces whose addresses are registered | the interface used for the AD LDAP connection |
| `dyndns_refresh_interval` | how often to repeat the update, besides when SSSD goes online | 86400 s (24 hours); lowest 60 |
| `dyndns_update_ptr` | also update the reverse (PTR) record | true |
| `dyndns_auth` | `GSS-TSIG`, or `none` for unsigned updates | GSS-TSIG |
| `dyndns_ttl` | the time to live (TTL) of the registered record | 3600 s |

SSSD signs with srv1's own identity: the `ad_hostname` it uses decides the host principal taken from the
keytab and the name it updates (sssd-ad(5)). That keytab is written by `adcli join` in
`ad-domain-join-linux`. In `ad-domain-join-linux` srv1's `sssd.conf` sets `dyndns_update = true`,
`dyndns_iface = eth1`, the LAN interface, for the reason Part 5 explains, and
`dyndns_refresh_interval = 60`.

In the build trials the first update arrived about 150 to 190 seconds after SSSD started, so that lab's
checks wait for it. Before it, a lookup of srv1 said `NXDOMAIN`; after it, `dc1` answers, as that lab shows:

```text
srv1.ad.harbor.test has address 10.40.0.21
```

`ad-domain-dns`, earlier, sends the same kind of update by hand: `nsupdate -g` on ws1 adds ws1's own
record, signed with the administrator's ticket, and then an unsigned one that `dc1` refuses.

```show
title: "srv1 registers its A record by secure dynamic update"
text: "Step through how an update gets signed, and why an unsigned one is refused."
simplifies: "The TKEY negotiation may take more than one round; one round is shown. The Kerberos ticket request to the KDC before it is left out."
scene:
  type: ladder
  from: "RFC 3645 §3 (TKEY, TSIG), RFC 2136; sssd-ad(5) dyndns_update; srv1 A record in trial"
  parties: [{srv1: "srv1 (SSSD)"}, {dc1: "dc1 (DNS)"}]
simulate:
  - caption: "First, what does not work: an unsigned UPDATE is refused, because the zone is secure only. SSSD doesn't even try one, since dyndns_auth defaults to GSS-TSIG; the step is here to show the rule."
    send: [{from: srv1, to: dc1, label: "UPDATE (unsigned)"}, {from: dc1, to: srv1, label: "REFUSED"}]
    mark: {dc1: "secure only"}
  - caption: "So the client first sets up a security context. Its TKEY query carries a GSS-API token, which for Kerberos holds a service ticket for the DNS server, got with srv1's host key from its keytab."
    send: [{from: srv1, to: dc1, label: "TKEY query: GSS token",
            pdu: {proto: DNS TKEY, algorithm: gss-tsig, token: "Kerberos AP-REQ for the DNS service"}, new: [token]}]
  - caption: "dc1 checks the ticket and answers with its own token. Both sides now share a context, and dc1 knows the sender is srv1's computer account."
    send: [{from: dc1, to: srv1, label: "TKEY response: GSS token"}]
    mark: {dc1: "it is srv1"}
  - caption: "SSSD sends the real update, signed with the context. The signature travels in a TSIG record."
    send: [{from: srv1, to: dc1, label: "UPDATE: A srv1 10.40.0.21 + TSIG",
            pdu: {proto: DNS UPDATE, zone: ad.harbor.test, add: "srv1 3600 A 10.40.0.21", TSIG: "gss-tsig signature"}, tag: [TSIG]}]
  - caption: "dc1 checks the signature, writes the record into the directory, and signs its reply, so srv1 knows the answer is real too."
    send: [{from: dc1, to: srv1, label: "NOERROR + TSIG"}]
  - caption: "Outcome: srv1's name follows its address with no administrator involved, and only srv1, proved by Kerberos, could make the change. dc2 receives the record by AD replication."
```

```quiz
question: "Why does an AD zone accept only secure dynamic updates?"
choices:
  - text: "So that only a proven, allowed sender can change a record; otherwise anyone could point a name such as srv1 at another machine"
    correct: true
    why: "GSS-TSIG ties each update to a Kerberos identity, and the server applies it with that identity's rights."
  - text: "Because unsigned updates are too slow for replication"
    why: "Speed isn't the reason; the point is who may change a name."
  - text: "Because UPDATE messages are encrypted only with GSS-TSIG"
    why: "TSIG signs a message so the receiver can check who sent it and that it wasn't changed; it doesn't hide the contents."
```

```quiz
question: "A laptop, lap7, was thrown away without its record being removed. Months later a new machine gets the name lap7 and joins with a new computer account, but it can't register lap7.ad.harbor.test. What is a likely reason?"
choices:
  - text: "The old record belongs to the account that wrote it, and a secure-only zone applies each update with the sender's own rights"
    correct: true
    why: "Microsoft notes that in a secure-only zone a stale record blocks any other computer from registering that name; the fix is to remove the stale record, or let aging and scavenging clear it."
  - text: "Dynamic updates only work once per name"
    why: "A member refreshes its own record again and again; dyndns_refresh_interval sets how often."
  - text: "The DC needs a restart before it accepts a new address"
    why: "Updates are applied as they arrive; nothing is waiting for a restart."
```

<details class="deeper"><summary>Going deeper: the signed update on the wire, and the same thing with BIND9_DLZ</summary>

**What `nsupdate -g -d` printed in `ad-domain-dns`.** The lab's filtered debug output, with the two
base64 tokens left out:

```text
Reply from SOA query:
;; ->>HEADER<<- opcode: QUERY, status: NXDOMAIN, id:  22835
;; ->>HEADER<<- opcode: QUERY, status: NOERROR, id:   2754
;3991180612.sig-dc1.ad.harbor.test. ANY	TKEY
recvmsg reply from GSS-TSIG query
;; ->>HEADER<<- opcode: QUERY, status: NOERROR, id:   2754
;3991180612.sig-dc1.ad.harbor.test. ANY	TKEY
;; TSIG PSEUDOSECTION:
```

Read it in order. First an SOA query for the new name, to find the zone and the server that takes
updates for it: `NXDOMAIN`, because `ws1.ad.harbor.test` didn't exist yet. Then the TKEY query and its
reply, both under a key name that `nsupdate` made up, `3991180612.sig-dc1.ad.harbor.test.`, ending in
`NOERROR`: the GSS-API context is set up. Last, a TSIG section: the signed update. The lab decodes the
first token and finds the names `AD.HARBOR.TEST`, `DNS` and `dc1.ad.harbor.test` in it, a ticket for the
service principal `DNS/dc1.ad.harbor.test`. That is RFC 3645 step by step: TKEY to set up the context
with the Kerberos ticket inside, TSIG to sign each message after it (RFC 3645 §3).

**Who may change what.** Microsoft's DNS server applies a secure update with the rights of the account that
signed it, so a computer can be allowed to change its own name and nothing else (Microsoft Learn, Dynamic
DNS Update). The account that first registers a name by secure update becomes its owner, and only it can
change that name afterward; Microsoft's example is a DHCP server that registers names for its clients, after
which a second DHCP server can't update them.

The same rule is why a stale record from a machine that no longer exists blocks a new machine with the same
name, the case in the quiz above (same page).

**The same with BIND9_DLZ.** With BIND as the DC's DNS server, BIND checks the GSS-TSIG signature itself,
using a keytab for the DNS service that Samba writes, and the Samba plugin writes the record into the
directory. The Samba wiki's `named.conf` options are `tkey-gssapi-keytab` pointing at `dns.keytab` in
Samba's private directory, and an `include` of the `named.conf` Samba generates in its `bind-dns` directory.

Its troubleshooting steps mention the AD account BIND signs in with, named `dns-` and the DC's name, such as
`dns-DC1` (Samba wiki, BIND9_DLZ DNS Back End). The member side doesn't change: SSSD signs its update the
same way for either back end.

**A front DNS server.** Samba's `dns port` lets another DNS server sit in front of Samba and forward to it,
but smb.conf(5) warns that dynamic updates "may not be proxied by the front DNS server", so members may
lose the ability to register their names.

</details>

## Part 5 — Multi-homed DCs: register the LAN, nothing else

A **multi-homed** machine has more than one network interface. Many real DCs do: a LAN interface plus a
backup or management network. The lab DCs do too. Each container has `eth1`, the lab LAN `10.40.0.0/24`,
and also `eth0`, the containerlab management network, which has an IPv4 and an IPv6 address.

Unless told otherwise, Samba uses all the machine's active broadcast-capable interfaces (smb.conf(5),
`interfaces`), and in the build trial the DC registered an address record for each address it had.

In the first build trial dc1 was provisioned without telling it which interface was its LAN, and DNS on ws1
answered:

```text
dc1.ad.harbor.test has address 10.40.0.11
dc1.ad.harbor.test has address 172.20.20.11
dc1.ad.harbor.test has IPv6 address 3fff:172:20:20::b
```

Two of those three addresses are on a network that members shouldn't use to reach the DC. adcli on srv1
then tried all of them, one after another:

```text
 * Performing LDAP DSE lookup on: 10.40.0.11
 * Performing LDAP DSE lookup on: 172.20.20.11
 * Performing LDAP DSE lookup on: 3fff:172:20:20::b
```

In a lab that is noise. In production it is a classic fault: a client that picks the wrong address may wait
for a time-out on every sign-in, or reach the DC over a network that was never meant for users.

The Samba wiki's fix is to name the interfaces when you provision or join the DC: if the server has
multiple network interfaces, pass `--option="interfaces=lo eth0" --option="bind interfaces only=yes"`, so
Samba binds to those interfaces and registers the correct LAN address (Samba wiki, Setting up Samba as an
Active Directory Domain Controller). In the lab the LAN is `eth1`, so `ad-domain-provision` and `ad-domain-second-dc`
use:

```text
--option='interfaces = lo eth1' --option='bind interfaces only = yes'
```

`interfaces` lists what Samba uses, and `bind interfaces only` makes it listen only there. `lo` stays in the
list because some tools on the DC, such as `smbpasswd`, connect to 127.0.0.1 and fail if it is left out
(smb.conf(5)).

With both set, the trial showed the effect on both sides. DNS answered only
`dc1.ad.harbor.test has address 10.40.0.11`, and dc1 listened only on its LAN address and loopback, for
example `10.40.0.11:389`, `10.40.0.11:88` and `10.40.0.11:53`, no longer on `172.20.20.11`.

Members need the same care: SSSD's `dyndns_iface = eth1` keeps srv1 from registering its management address
(sssd-ad(5)).

```show
title: "dc1 with and without its interfaces named"
text: "Step through what DNS says about dc1 before and after interfaces and bind interfaces only are set."
simplifies: "Only dc1's A and AAAA records are shown; its SRV records point at the name dc1.ad.harbor.test, so they inherit whatever addresses that name has."
scene:
  type: table
  from: "id-ad build trials: host on ws1, adcli -v on srv1, dc1 sockets; smb.conf(5) interfaces"
tables:
  "dc1 in DNS":
    columns: [address, network, members should use]
    rows:
      - ["10.40.0.11", "eth1, the lab LAN", "yes"]
      - ["172.20.20.11", "eth0, management", "no"]
      - ["3fff:172:20:20::b", "eth0, management IPv6", "no"]
simulate:
  - caption: "Provisioned with defaults, Samba uses every broadcast-capable interface, so dc1 registers all three addresses under its name."
    mark: {"dc1 in DNS": {"172.20.20.11": warn, "3fff:172:20:20::b": warn}}
  - caption: "srv1's adcli finds dc1 through SRV, then gets three addresses for it, and tries an LDAP lookup on each one in turn."
    mark: {"dc1 in DNS": {"10.40.0.11": ok, "172.20.20.11": bad, "3fff:172:20:20::b": bad}}
  - caption: "Provisioned with interfaces = lo eth1 and bind interfaces only = yes, dc1 registers only its LAN address and listens only there and on loopback."
    tables: {"dc1 in DNS": {set: [["10.40.0.11", "eth1, the lab LAN", "yes"]]}}
    mark: {"dc1 in DNS": {"10.40.0.11": ok}}
  - caption: "Outcome: one name, one address, the right one. On any DC with more than one interface, check what its own name resolves to before you blame the client."
```

```quiz
question: "From a member, dig dc2.ad.harbor.test returns the DC's LAN address and also a backup-network address. What do you change?"
choices:
  - text: "On dc2, set interfaces to loopback and the LAN interface with bind interfaces only = yes, then remove the stale record"
    correct: true
    why: "Samba registers addresses for the interfaces it uses; naming them keeps the backup network out of DNS, and the old record still has to go."
  - text: "On the member, add dc2 to /etc/hosts"
    why: "That hides the problem on one machine; every other member still gets the wrong address from DNS."
  - text: "Nothing: clients always pick the LAN address first"
    why: "Nothing makes a client prefer the LAN address; the trial's adcli tried every address dc1 had."
```

```quiz
question: "You set interfaces = eth1 on a DC, without lo, and bind interfaces only = yes. What breaks first?"
choices:
  - text: "Tools on the DC itself that connect to 127.0.0.1, such as smbpasswd"
    correct: true
    why: "smb.conf(5) says lo should stay in the list, because some local tools connect to the loopback address and fail when Samba doesn't listen there."
  - text: "Members on the LAN can no longer reach the DC"
    why: "eth1 is still listed, so the DC listens on its LAN address; only the loopback address is gone."
  - text: "Replication with the other DCs"
    why: "Replication runs between the DCs' LAN addresses, which are still served."
```

<details class="deeper"><summary>Going deeper: clearing the wrong addresses out of DNS</summary>

Setting `interfaces` stops new wrong records, but the ones already registered stay. The records live in
the directory, so they also replicate to the other DCs.

To see what a name resolves to from the server's side, the `samba-tool dns query` of `ad-domain-dns`
works for any name: `samba-tool dns query 127.0.0.1 ad.harbor.test dc1 ALL -U administrator` lists every
record for `dc1`. The arguments are the server, the zone, the name in the zone and the record type
(samba-tool(8)).

To take a host's records out, samba-tool(8) has `samba-tool dns cleanup <server> <name>`, to "clean up
DNS records for a host, so that DNS queries no longer return results", and `samba-tool dns delete
<server> <zone> <name> <type> <data>` for one record at a time. After a clean-up on a DC, `samba_dnsupdate --verbose --all-names` puts back
the records the DC should have, now with the right address only (Samba wiki, Testing Dynamic DNS
Updates).

Members are the other half. A Linux member with SSSD registers the addresses of `dyndns_iface`, by
default the interface it uses for its LDAP connection to AD (sssd-ad(5)). Microsoft describes the same
trap for Windows members: a multihomed client registers the addresses of every connection unless that
connection is set not to register (Microsoft Learn, Dynamic DNS Update).

</details>

## Part 6 — Internal DNS or BIND9_DLZ, and keeping AD DNS apart

### Two back ends

Samba offers two DNS back ends (Samba wiki, The Samba AD DNS Back Ends):

| | `SAMBA_INTERNAL` | `BIND9_DLZ` |
|---|---|---|
| What it is | a DNS server built into Samba | a plugin for the BIND server (Berkeley Internet Name Domain) that reads Samba's AD database directly for the AD zones |
| Needs | nothing extra | BIND installed and set up on the same DC, and knowing how to run BIND |
| Use it for | simple DNS setups; the default when you provision | complex setups the internal DNS can't do |

Either way the zones are stored and replicated in the directory (Samba wiki, BIND9_DLZ DNS Back End). The
internal server is deliberately small. The Samba wiki lists what it does **not** do: act as a caching
resolver, answer recursive queries (it can forward them instead), shared-key TSIG, stub zones, zone
transfers, or round-robin load balancing among DCs (Samba wiki, Samba Internal DNS Back End). The wiki's
advice: if unsure, start with the internal DNS; you can change the back end later. The labs use the
internal DNS (`--dns-backend=SAMBA_INTERNAL`).

### Forwarders: everything that isn't AD

The internal server only resolves the AD zones itself (Samba wiki, Samba Internal DNS Back End). Members
still need answers for every other name, so the DC passes those to a **forwarder**, set in `smb.conf` with
`dns forwarder`, a space-separated list of addresses (smb.conf(5)). The forwarder can only be changed in
`smb.conf`, not from Windows tools (Samba wiki, DNS Administration). You add one in `ad-domain-dns`.

### Why the AD zone is its own subdomain

Picking the AD domain's name is one of the most important steps in setting up a domain (Samba wiki,
Active Directory Naming FAQ), because Samba can't rename a forest root domain later (Samba wiki, The
Samba AD DNS Back Ends). The Samba wiki's Active Directory Naming FAQ (frequently asked questions) recommends a
subdomain of a domain you own, such as `ad.example.com`, and calls this "typically the best option"
(Samba wiki, Active Directory Naming FAQ). Its reasons:

- **No conflicts.** A DNS server answers authoritatively for its zone. If AD took the company's public name
  `harbor.test` itself, the DCs would believe they own every name in it, and say "no such name" for the
  public web server they don't know about. With `ad.harbor.test`, the DCs own only that subdomain and
  forward everything else.
- **Not `.local`.** It clashes with zero-configuration networking such as Apple's Bonjour, and you can't
  get public certificates for it.
- **Not the public name as-is.** The FAQ calls reusing the external domain unchanged "not a valid option"
  because of exactly the conflicts above.

The lab uses `ad.harbor.test` under `harbor.test`. `test` is a top-level name reserved for testing, which
registrars must never hand out, so lab names can't clash with real ones (RFC 6761 §6.2). The NetBIOS name is
`HARBOR`, not the default `AD` the wiki warns about (Samba wiki, Active Directory Naming FAQ).

```show
title: "Who answers which name"
text: "Step through three lookups from srv1 and see which server answers each."
simplifies: "The forwarder is shown as one box; the lab's ad-domain-dns sets its address. www.harbor.test is an example public name, not a lab node."
scene:
  type: ladder
  from: "Samba wiki: Internal DNS Back End, AD Naming FAQ; smb.conf(5) dns forwarder"
  parties: [{srv1: "srv1"}, {dc1: "dc1 (AD DNS)"}, {fwd: "forwarder"}]
simulate:
  - caption: "srv1 asks for a DC's SRV record. dc1 is authoritative for ad.harbor.test and answers from the directory."
    send: [{from: srv1, to: dc1, label: "SRV? _ldap._tcp.ad.harbor.test"}, {from: dc1, to: srv1, label: "dc1, dc2"}]
    mark: {dc1: "my zone"}
  - caption: "srv1 asks for a name outside the AD zone, such as the company's public web site. dc1 isn't authoritative for it, so it passes the question to its dns forwarder."
    send: [{from: srv1, to: dc1, label: "A? www.harbor.test"}, {from: dc1, to: fwd, label: "A? www.harbor.test"}]
  - caption: "The forwarder answers and dc1 passes the answer on. srv1 never talks to an outside resolver itself."
    send: [{from: fwd, to: dc1, label: "A answer"}, {from: dc1, to: srv1, label: "A answer"}]
  - caption: "Had the AD domain been named harbor.test itself, dc1 would think it owned www.harbor.test and answer NXDOMAIN without asking anyone."
    mark: {dc1: "would say NXDOMAIN"}
  - caption: "Outcome: AD names come from the DCs, everything else through one forwarder, and the AD zone never has to be visible from the Internet."
```

```quiz
question: "Why is ad.harbor.test a better AD domain name than harbor.test, when harbor.test is the company's public domain?"
choices:
  - text: "The DCs then own only the subdomain and forward other harbor.test names, so internal and public names never conflict"
    correct: true
    why: "An authoritative server never forwards names inside its own zone; a separate subdomain keeps the two namespaces apart."
  - text: "Because AD can't use a name with only two labels"
    why: "Length isn't the issue; the problem with harbor.test is the clash with the public zone."
  - text: "Because SRV records only work in subdomains"
    why: "SRV records work in any zone; the reason is avoiding conflicts with the public DNS."
```

```quiz
question: "Members ask dc1 for www.harbor.test and get no answer, while AD names resolve fine. What do you check on dc1?"
choices:
  - text: "Its dns forwarder setting in smb.conf, and whether that server answers for names outside the AD zone"
    correct: true
    why: "The internal DNS answers only the AD zones itself and passes everything else to dns forwarder (smb.conf(5)); ad-domain-dns sets it."
  - text: "Its SRV records"
    why: "SRV records are inside the AD zone, which already works; www.harbor.test is outside it."
  - text: "Whether secure dynamic updates are on"
    why: "Updates change records in the AD zone; they have nothing to do with answering names outside it."
```

<details class="deeper"><summary>Going deeper: aging and scavenging, and why Samba ships with it off</summary>

Records that members write themselves pile up: laptops are retired, servers renamed, and nobody deletes
the old names, and replication alone never removes them. **Aging** keeps a timestamp on each dynamic
record, the time of its last allowed refresh; records added by hand have a timestamp of zero and are
static. **Scavenging** deletes a dynamic record once its timestamp plus the no-refresh interval plus the
refresh interval is in the past. Microsoft's defaults are 7 days for each interval, so a record that
isn't refreshed for 14 days becomes stale (Microsoft Learn, DNS aging and scavenging).

In Samba it takes two settings:

| Where | Setting | What it does |
|---|---|---|
| `smb.conf` | `dns zone scavenging = yes` | turns on the periodic removal of unused dynamic records; the default is `no` |
| per zone | `samba-tool dns zoneoptions <server> <zone> --aging=1` | turns on aging for that zone |
| per zone | `--norefreshinterval=HOURS`, `--refreshinterval=HOURS` | how long after an update a record isn't refreshed again, and the refresh interval; 0 means the default |
| per zone | `--mark-old-records-static=YYYY-MM-DD`, `--mark-records-static-regex=REGEXP` | protect existing records from scavenging by marking them static |

The sources are smb.conf(5) and samba-tool(8). smb.conf(5) carries a warning worth reading twice: don't turn
on `dns zone scavenging` for a domain created with Samba before 4.9, because a bug (Samba bug 12451) marked
dynamic records static and static ones dynamic, and scavenging would delete the static entries.

It also notes that if one record of a name is static, no other record of that name is scavenged. A domain
provisioned today, like Harbor's with Samba 4.22, doesn't have that history.

Refreshing is what keeps a live record from being scavenged. SSSD refreshes srv1's record every
`dyndns_refresh_interval`, by default 86400 seconds, and the lab sets 60 (sssd-ad(5)); Microsoft gives seven
days as the refresh of a Windows computer (Microsoft Learn, Dynamic DNS Update).

A live member must refresh within the zone's refresh interval, so a member that refreshes less often than
that loses its record. Microsoft warns to enable aging and scavenging "only after you fully understand all
the parameters", because a mistake deletes records that are still in use (Microsoft Learn, DNS aging and
scavenging).

</details>

## Security lens

Each line names a threat and the defense; the settings come back in `ad-reading-secure-defaults` and
`ad-domain-secure-defaults`.

- Someone who can change DNS records can send clients to the wrong server, so AD zones keep `allow dns
  updates = secure only` (the default), and SSSD keeps `dyndns_auth = GSS-TSIG` (smb.conf(5); sssd-ad(5)).
- A forged answer can point a Kerberos client at a fake KDC; MIT notes that a fake KDC can't decrypt what
  the client sends, so this is a denial of service rather than a break-in, but it is still a reason to
  trust only your own DNS servers (MIT Kerberos, krb5.conf, `dns_lookup_kdc`).
- AD DNS lists every computer in the network, so it should answer only requests from inside the network,
  with a different server for the Internet; that is split-horizon DNS (Samba wiki, Active Directory Naming
  FAQ).
- Queries for internal names sent to an outside resolver cross networks you don't control, so clients use
  only the AD DNS servers, and the DCs forward the rest (Samba wiki, Active Directory Naming FAQ).
- `bind interfaces only` keeps Samba off networks it shouldn't serve, but smb.conf(5) warns that its
  address check can be fooled by spoofing and is not a serious security feature, so firewall rules still
  decide what may reach a DC.
- An unmapped subnet sends its clients to an arbitrary DC, which may be across a slow link and outside
  the monitoring you set up for a site; map every routed subnet to one site, and on Windows DCs watch
  `netlogon.log` for `NO_CLIENT_SITE` (Microsoft Learn, Design sites, site links, and the replication
  topology).

```show
title: "Who could misdirect a member, and what stops them"
text: "Step through the ways a member's view of the domain could be bent, and the defense against each."
simplifies: "Each row is one threat from the list above; the defenses are the settings this lesson and the secure-defaults lessons name, not a complete hardening guide."
scene:
  type: table
  from: "smb.conf(5); sssd-ad(5); MIT krb5.conf, dns_lookup_kdc; Samba wiki, AD Naming FAQ"
tables:
  threats:
    columns: [threat, defense, set where]
    rows:
      - ["rewrite srv1's record", "signed updates only", "allow dns updates"]
      - ["fake KDC in a DNS answer", "only the DCs as resolvers", "resolv.conf"]
      - ["read the AD zone from outside", "answer inside only", "split-horizon DNS"]
      - ["reach Samba from a wrong net", "bind, plus a firewall", "smb.conf, firewall"]
simulate:
  - caption: "Record row: allow dns updates = secure only, the default. An unsigned update from any root account is refused, as ad-domain-dns shows with REFUSED; a signed one must come from an account allowed to change that name."
    mark: {threats: {"rewrite srv1's record": ok}}
  - caption: "KDC row: members list only the DCs in resolv.conf. A forged SRV answer can send kinit to the wrong host, but that host has no user keys, so it can only stop the sign-in, not fake it (MIT krb5.conf)."
    mark: {threats: {"fake KDC in a DNS answer": warn}}
  - caption: "Zone row: AD DNS lists every computer, so the DCs answer only internal clients, a separate server answers for public names, and the AD zone is its own subdomain such as ad.harbor.test."
    mark: {threats: {"read the AD zone from outside": ok}}
  - caption: "Interface row: bind interfaces only keeps Samba off the management network, but smb.conf(5) says it is not a serious security feature by itself; the firewall decides."
    mark: {threats: {"reach Samba from a wrong net": warn}}
  - caption: "Outcome: secure-only updates and DCs-only resolvers do most of the work; the rest is network design, firewalls and a site map with no gaps."
```

## Summary

- AD publishes its domain controllers in DNS, so every member must use a DNS server that can resolve the AD
  zones: the DCs themselves.
- The AD zones are stored in the directory and copied by AD replication, so every DC that runs DNS can
  answer queries and accept updates.
- An SRV record names a service, its port and its host. Priority says which hosts to try first, and weight
  shares the load among hosts of equal priority.
- A client asks DNS for the SRV records, then checks that a DC answers, with an LDAP ping. The answer also
  says which site the client is in.
- Subnet objects map addresses to sites, and site-specific SRV names lead a client to a DC nearby. A client
  on an unmapped subnet is given an arbitrary DC.
- Members write their own address records with dynamic updates. AD zones accept only updates signed with
  Kerberos keys (GSS-TSIG), because anyone who can change a record can redirect users.
- A DC with several networks registers an address for each one unless Samba is told which interfaces to use.
- The AD domain should be a subdomain of a name you own, and the DCs forward every question outside the AD
  zones to another DNS server.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| SRV record | a DNS record that maps a service name to a host and port, with a priority and a weight | Part 2 — SRV records: who serves LDAP and Kerberos |
| Priority and weight | which hosts to try first, and how to share load among hosts of the same priority | Part 2 — SRV records: who serves LDAP and Kerberos |
| AD-integrated zone | a DNS zone kept in the directory and copied to the DCs by AD replication | Part 1 — Why AD needs its own DNS |
| DC locator | the steps a client follows to find a DC: ask DNS for SRV records, then check that the DC answers | Finding a DC, step by step |
| LDAP ping | a small query to a DC's root DSE that returns the DC's names, sites and abilities | Finding a DC, step by step |
| Subnet object | an entry that ties an IP range to a site, so that a DC can tell which site a client is in | How a DC knows which site a client is in |
| Site link | an object that joins sites, with a cost, a replication interval and a schedule | Between sites: site links and their schedule |
| Dynamic update | a DNS message that adds or deletes records in a zone over the network | Part 4 — Secure dynamic updates: a member writes its own A record |
| GSS-TSIG | signing DNS messages with a key set up through GSS-API, in practice Kerberos | Part 4 — Secure dynamic updates: a member writes its own A record |
| Multi-homed | having more than one network interface | Part 5 — Multi-homed DCs: register the LAN, nothing else |
| Forwarder | the DNS server that gets the questions a server can't answer from its own zones | Forwarders: everything that isn't AD |
| Scavenging | the removal of dynamic records that haven't been refreshed in time | Part 6 — Internal DNS or BIND9_DLZ, and keeping AD DNS apart |

## Check your understanding

1. A member can `ping dc1.ad.harbor.test` but `adcli join` says it can't find the domain. What do you
   check first?

   <details class="deeper"><summary>Answer</summary>

   That the member's resolver is a DC, and that `host -t SRV _ldap._tcp.ad.harbor.test` returns records.
   A name in `/etc/hosts` makes ping work, but only DNS answers SRV queries.

   </details>

2. `dig` shows `_ldap._tcp.dc._msdcs.ad.harbor.test` with only dc1, though dc2 joined an hour ago. Where do
   you look?

   <details class="deeper"><summary>Answer</summary>

   On dc2: whether `samba_dnsupdate` managed to register its records (it runs at start and every 10
   minutes; `samba_dnsupdate --verbose --all-names` shows what it does), and whether replication is
   healthy with `samba-tool drs showrepl`.

   </details>

3. Why does SSSD need a keytab to register srv1's A record?

   <details class="deeper"><summary>Answer</summary>

   The update is signed with GSS-TSIG, which needs a Kerberos ticket for the DNS server. SSSD gets it as
   srv1's host principal, using the key that `adcli join` wrote to the keytab.

   </details>

4. When would you pick BIND9_DLZ over the internal DNS?

   <details class="deeper"><summary>Answer</summary>

   When you need something the internal server doesn't do, such as zone transfers, stub zones or acting
   as a caching resolver, and you are ready to run BIND on the DC.

   </details>

5. A branch office gets its own DC and site, but branch laptops still sign in through the main office.
   What do you check?

   <details class="deeper"><summary>Answer</summary>

   That a subnet object maps the branch's addresses to the branch site, and that the branch DC is in that
   site (the `domain-controller-site` and `computer-site` lines of `adcli info` show both). Then that the
   site-specific SRV names list the branch DC, and that the laptops have restarted since the subnet was
   added, because clients detect their site at startup.

   </details>

## Further consideration

- **Stale records.** A computer that leaves the network without removing its record leaves it behind,
  and in a secure-only zone that record blocks the next computer with the same name (Microsoft Learn,
  Dynamic DNS Update). Part 6's fold has Samba's aging and scavenging settings, off by default.
- **Reverse zones.** Provisioning creates the two forward zones; a reverse (PTR) zone is added with
  `samba-tool dns zonecreate`, such as `0.40.10.in-addr.arpa` for the lab LAN (Samba wiki, DNS
  Administration). Without one, SSSD's PTR update has no zone to go to.
- **Windows clients** use the same SRV records and the same secure updates, through the Netlogon service
  and the DNS Client service (Microsoft Learn, DC locator; Dynamic DNS Update). PYITE doesn't run Windows,
  but nothing in the DNS side changes for them.

## Where you'll see this

- `ad-domain-provision`: the internal DNS back end, `interfaces` and `bind interfaces only` on
  provision, and `samba-tool domain info`, whose site lines come from the LDAP ping (Parts 2, 3 and 5).
- `ad-domain-dns`: the zone on `dc1` with `host` and `samba-tool dns query`, a forwarder, ws1's record
  added by an administrator's signed `nsupdate -g`, and an unsigned update refused (Parts 1, 2, 4 and 6).
- `ad-domain-join-linux`: adcli finding the domain through SRV, `adcli info` printing the LDAP ping's
  answer, and srv1's own A record written by SSSD's secure dynamic update (Parts 2 and 4).
- `ad-domain-second-dc`: dc2's SRV records next to dc1's, the DNS partitions replicating, and `kinit`
  falling back to dc2 while dc1 is stopped (Parts 1 and 2).
- `ad-troubleshooting`: members that can't find or reach a DC.

## Reference

- [RFC 2782](https://www.rfc-editor.org/rfc/rfc2782.html): the SRV record, its name, priority, weight, port and
  target, how a client chooses; the Overview's problem (a known address or a broadcast) and its
  primary-and-backup aim; authors Gulbrandsen, Vixie and Esibov, February 2000, obsoleting RFC 2052
- [RFC 2136](https://www.rfc-editor.org/rfc/rfc2136.html): DNS dynamic update, the UPDATE message; April
  1997, Vixie as editor; the static origins of DNS (Abstract), primary master and secondaries (§1), the
  risk of unauthenticated updates (§8)
- [RFC 2845](https://www.rfc-editor.org/rfc/rfc2845.html) and [RFC 2930](https://www.rfc-editor.org/rfc/rfc2930.html):
  secret-key TSIG (Abstract; replaced by RFC 8945) and the TKEY record that sets up TSIG keys (Abstract, §4.3 GSS-API mode), which GSS-TSIG builds on
- [RFC 3645](https://www.rfc-editor.org/rfc/rfc3645.html): GSS-TSIG: the benefit of GSS-API, no new key
  distribution or key management (§1), the security context set up in TKEY records, signed messages in TSIG records, the `gss-tsig`
  algorithm name, Kerberos as the mechanism
- [RFC 4512](https://www.rfc-editor.org/rfc/rfc4512.html): the LDAP root DSE (§5.1)
- [RFC 6761](https://www.rfc-editor.org/rfc/rfc6761.html): the reserved `test` top-level name (§6.2)
- [`MS-ADTS`: SRV Records](https://learn.microsoft.com/en-us/openspecs/windows_protocols/ms-adts/c1987d42-1847-4cc9-acf7-aab2136d6952):
  the SRV names a DC registers, site-specific names, GC and PDC records, ports
- [`MS-ADTS`: LDAP Ping](https://learn.microsoft.com/en-us/openspecs/windows_protocols/ms-adts/895a7744-aff3-4f64-bcfa-f8c05915d2e9):
  the root DSE search for `Netlogon` and its filter fields
- [`MS-ADTS`: Domain Controller Response to an LDAP Ping](https://learn.microsoft.com/en-us/openspecs/windows_protocols/ms-adts/3d71aefb-787e-4d14-9a8a-a70def9e1f6c):
  how the client's site is chosen from subnet objects, the DS_ flags, `DcSiteName`, `ClientSiteName`,
  `NextClosestSiteName`
- [`MS-ADTS`: NETLOGON_NT_VERSION Options Bits](https://learn.microsoft.com/en-us/openspecs/windows_protocols/ms-adts/8e6a9efa-6312-44e2-af12-06ad73afbfa5):
  `NtVer` values, the closest-site bit
- [`MS-ADTS`: Non-SRV Records](https://learn.microsoft.com/en-us/openspecs/windows_protocols/ms-adts/272a3d3b-b15a-40e1-9f20-652aabb2603d):
  the DC's GUID-based CNAME
- [Microsoft Learn: Replication error 8524](https://learn.microsoft.com/en-us/troubleshoot/windows-server/active-directory/replication-error-8524):
  replication partners found by their GUID CNAME, the DNS lookup failure
- [Microsoft Learn: Active Directory Replication Concepts](https://learn.microsoft.com/en-us/windows-server/identity/ad-ds/get-started/replication/active-directory-replication-concepts):
  subnets, sites, site links, bridgehead servers, the KCC
- [Microsoft Learn: Design sites, site links, and the replication topology](https://learn.microsoft.com/en-us/training/modules/active-directory-site-replication/2-site-link-design):
  `DEFAULTIPSITELINK`, cost 100, 180-minute interval, unmapped subnets and `NO_CLIENT_SITE`, intra- and
  inter-site replication, KCC timers, the ISTG, bridging
- [Microsoft Learn: DNS aging and scavenging](https://learn.microsoft.com/en-us/windows-server/networking/dns/aging-scavenging):
  timestamps, no-refresh and refresh intervals, when a record is stale
- [Microsoft Learn: Locating Active Directory Domain Controllers](https://learn.microsoft.com/en-us/windows-server/identity/ad-ds/manage/dc-locator):
  the DC locator, DNS-based discovery, the closest site; the UDP LDAP ping, the first DC to answer,
  caching; the NT 4.0-compatible locator (Windows Internet Name Service, broadcasts)
- [Microsoft Learn: Verify that SRV DNS records have been created](https://learn.microsoft.com/en-us/troubleshoot/windows-server/networking/verify-srv-dns-records-have-been-created):
  where a DC's SRV records live, priority 0 and weight 100
- [Microsoft Learn: Dynamic DNS Update](https://learn.microsoft.com/en-us/windows-server/networking/dns/dynamic-update):
  secure dynamic update with TKEY and TSIG, record ownership, stale records
- [Microsoft Learn: Active Directory-Integrated DNS Zones](https://learn.microsoft.com/en-us/windows-server/identity/ad-ds/plan/active-directory-integrated-dns-zones):
  zones stored in AD, DomainDnsZones and ForestDnsZones, any DC accepts updates
- [Samba wiki: The Samba AD DNS Back Ends](https://wiki.samba.org/index.php/The_Samba_AD_DNS_Back_Ends):
  why every client must use AD DNS, internal DNS vs BIND9_DLZ, choosing the forest root domain
- [Samba wiki: Samba Internal DNS Back End](https://wiki.samba.org/index.php/Samba_Internal_DNS_Back_End):
  what the internal DNS doesn't do, `dns forwarder`, Kerberos-secured updates on by default
- [Samba wiki: BIND9_DLZ DNS Back End](https://wiki.samba.org/index.php/BIND9_DLZ_DNS_Back_End): the
  plugin that reads the AD database, for complex setups, `tkey-gssapi-keytab` and `dns.keytab`, the
  `dns-` account
- [Samba wiki: DNS Administration](https://wiki.samba.org/index.php/DNS_Administration): the two forward
  zones, clients must use the DCs for DNS, `samba-tool dns`, reverse zones, forwarder only in smb.conf
- [Samba wiki: Setting up Samba as an Active Directory Domain Controller](https://wiki.samba.org/index.php/Setting_up_Samba_as_an_Active_Directory_Domain_Controller):
  `interfaces` and `bind interfaces only` for servers with several interfaces
- [Samba wiki: Testing Dynamic DNS Updates](https://wiki.samba.org/index.php/Testing_Dynamic_DNS_Updates):
  `samba_dnsupdate`, `dns_update_list`, run at start and every 10 minutes
- [Samba wiki: Active Directory Sites](https://wiki.samba.org/index.php/Active_Directory_Sites): sites,
  `Default-First-Site-Name`, `samba-tool sites subnet`, why not to create sites with samba-tool, joining
  a DC to a site with `--site`, clients detect their site at startup
- [Samba wiki: Active Directory Naming FAQ](https://wiki.samba.org/index.php/Active_Directory_Naming_FAQ):
  a subdomain you own, why not `.local` or the public name, split-horizon DNS, NetBIOS name choice
- [Samba wiki: Linux and Unix DNS Configuration](https://wiki.samba.org/index.php/Linux_and_Unix_DNS_Configuration):
  `/etc/resolv.conf` on members
- [smb.conf(5)](https://www.samba.org/samba/docs/current/man-html/smb.conf.5.html): `interfaces`,
  `bind interfaces only`, `allow dns updates`, `dns forwarder`, `dns update command`, `dns zone scavenging`,
  `dns port`, `server services`, `samba kcc command`
- [samba-tool(8)](https://www.samba.org/samba/docs/current/man-html/samba-tool.8.html): `sites` and
  `sites subnet`, `dns query`, `dns delete`, `dns cleanup`, `dns zoneoptions`, `domain info`
- Samba source: [`source4/setup/dns_update_list`](https://github.com/samba-team/samba/blob/master/source4/setup/dns_update_list)
  (the names a DC registers), [`source4/scripting/bin/samba_dnsupdate`](https://github.com/samba-team/samba/blob/master/source4/scripting/bin/samba_dnsupdate)
  (automatic site coverage), [`python/samba/netcmd/domain/info.py`](https://github.com/samba-team/samba/blob/master/python/samba/netcmd/domain/info.py)
  (`domain info` over CLDAP)
- [adcli `library/addisco.c`](https://gitlab.freedesktop.org/realmd/adcli/-/blob/master/library/addisco.c):
  adcli's CLDAP NetLogon ping and its filter
- [sssd-ad(5), Debian 13](https://manpages.debian.org/trixie/sssd-ad/sssd-ad.5.en.html): `dyndns_update`,
  `dyndns_iface`, `dyndns_refresh_interval`, `dyndns_update_ptr`, `dyndns_auth`, `dyndns_ttl`,
  `ad_hostname`, `ad_enable_dns_sites`, `ad_site`, service discovery
- [MIT Kerberos: Realm configuration decisions](https://web.mit.edu/kerberos/krb5-latest/doc/admin/realm_config.html):
  KDC discovery through `_kerberos._udp` and `_kerberos._tcp` SRV records under the realm name
- [MIT Kerberos: krb5.conf](https://web.mit.edu/kerberos/krb5-latest/doc/admin/conf_files/krb5_conf.html):
  `dns_lookup_kdc` and its note on spoofed records
- id-ad build trials and lab workbooks (PYITE, Dec 2026, Samba 4.22.11 on Debian 13): two-DC SRV
  answers, adcli's DSE lookups, `adcli info` in `ad-domain-join-linux`, `nsupdate -g -d` in
  `ad-domain-dns`, the `KRB5_TRACE` fallback in `ad-domain-second-dc`, srv1's first update 150 to 190 s
  after SSSD started
