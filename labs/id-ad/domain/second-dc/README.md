# A second domain controller

## Introduction

**What this lab is about.** `ad-primer` tells how Active Directory (AD) replaced the single primary domain
controller of a Windows New Technology (NT) domain with a **multi-master** design, in which any domain controller accepts a
change. In this lab Harbor gets its second one, and you see both halves of that design: a change that
travels between the two, and a day on which one of them is gone.

**The problem it solves.** Harbor's office has one Domain Controller (DC), `dc1`. It holds the directory, answers every Kerberos
sign-in, and is the Domain Name System (DNS) server for `ad.harbor.test`. If it stops, nobody signs in.

A second DC fixes that, and brings a new question: when both accept changes, how does each know what the
other has that it hasn't? The Concepts section gives Microsoft's answer, and why it doesn't trust the clock.

**Where this lab fits.** This is the fifth lab of the `ad-domain` series, in the module "Active Directory on
Samba", after `ad-domain-join-linux`, whose member `srv1` has to keep working while `dc1` is stopped. Next,
`ad-domain-file-share` adds a file server. `ad-domain-operations` later builds a dead DC again, and
`ad-domain-sites` moves `dc2` to a branch office.

## Before you start

- `ad-primer`, Part 4 (replication and sites) and Part 5 (the roles only one domain controller holds, such as the
  primary domain controller (PDC) emulator).
  This lab makes those Parts real: a second domain controller, a change that travels between the two, and
  a day without the first one.
- `ad-reading-dns`, Part 2: the service records, SRV records, that a client reads to find a domain controller. Today you
  watch the list grow from one name to two, and watch a client use the second name when the first is gone.
- `ad-domain-join-linux`: `srv1` is a member through the System Security Services Daemon (SSSD), and alice
  signs in to it from `ws1` with her Kerberos ticket. This lab keeps that working while `dc1` is stopped.

## Scenario

Today you join `dc2` to the domain as a second DC, read the replication between the two, create a user on
`dc2` and find her on `dc1`, then stop `dc1` and watch alice still sign in, through `dc2`. Then you start
`dc1` again, check that the two catch up, and finish `dc2` the way the Samba wiki asks.

| Node | Address | Role today |
|---|---|---|
| `dc1` | `10.40.0.11` | the first DC: directory, Key Distribution Center (KDC) and DNS for `ad.harbor.test` |
| `dc2` | `10.40.0.12` | a plain Debian server with Samba installed; it becomes the second DC |
| `ws1` | `10.40.0.31` | the admin workstation; its `/etc/resolv.conf` lists `dc1`, then `dc2` |
| `srv1` | `10.40.0.21` | the Linux member server from the last lab |
| `fs1` | `10.40.0.22` | the file server; it joins in the next lab |
| `ns1`, `sw1` | | the outside name server, and the office switch |

**Lab credentials** (lab-local test values): the domain `administrator` `Harbor-Admin-2026`; alice
`Alice-2026`; the new user erin `Erin-2026`.

> **What's real here.** Samba 4.22.11 from Debian 13's own packages (`samba-ad-dc`), with its internal
> DNS server and its own KDC, configured as on any Debian DC. The office is small, one site and one
> switch, but the join, the replication and the failover are the real ones.

## Concepts for this lab

### Joining as a DC is not provisioning

`samba-tool domain provision`, which made `dc1`, creates a new forest. A second DC must not do that: the
Samba wiki says to join further DCs, never to provision them. `samba-tool domain join ad.harbor.test DC`
contacts an existing DC and copies the directory to `dc2`; the wiki's example log lists the schema,
configuration, domain and two DNS partitions, then `Joined domain ... as a DC` (Samba wiki, Joining a Samba
DC to an Existing Active Directory).

After the join, `dc2` is a full, writable copy of the domain, with its own KDC and DNS server.

<details class="deeper"><summary>On Windows Server</summary>

On Windows Server the same step is `Install-ADDSDomainController`, which makes the new DC a global catalog
server unless told otherwise (Microsoft Learn, Install-ADDSDomainController).

</details>

### The partitions a DC holds

A DC keeps the directory in separate **naming contexts**, also called partitions. Each one replicates on its
own, so `samba-tool drs showrepl` lists them one by one:

| Partition | Holds |
|---|---|
| `DC=ad,DC=harbor,DC=test` | the domain: users, groups, computers, organizational units |
| `CN=Configuration,...` | the forest's layout: sites, the DCs, their replication connections |
| `CN=Schema,CN=Configuration,...` | the classes and attributes every object may have |
| `DC=DomainDnsZones,...` | the domain's DNS zone, `ad.harbor.test` |
| `DC=ForestDnsZones,...` | DNS for the whole forest, such as `_msdcs` |

### Multi-master replication, pulled

Both DCs accept changes, and each copies what the other made. The obvious way to decide what is new would be
the clock: copy whatever changed after the last copy. Microsoft explains why Active Directory (AD) doesn't:
time is hard to keep closely in step across a large network, and when the time of a write alone decides
which of two changes wins, a DC with a wrong clock "can result in data loss or directory corruption".

AD instead numbers each DC's changes with a local counter that never runs backward ([Microsoft Learn, How
the Active Directory Replication Model
Works](https://learn.microsoft.com/en-us/previous-versions/windows/it-pro/windows-server-2003/cc772726(v=ws.10))).
The fold below has the detail, and Part 2 shows the numbers in a change's metadata.

<details class="deeper"><summary>Going deeper: originating updates, update sequence numbers and the consistency checker</summary>

Every DC accepts changes: Microsoft calls a change made on one DC an **originating update**, and the same
change made on the others by replication a **replicated update** (Microsoft Learn, How the Active
Directory Replication Model Works). A DC that has a change tells its partner, and the partner then
**pulls** it, using the Directory Replication Service (DRS) over remote procedure calls (RPC), which is
what `via RPC` means in `showrepl`.

Each DC counts its own changes with an **update sequence number (USN)**, a counter that only goes up.
The USN is local: the same object has a different USN on each DC (same source). Replication connections
are inbound, from a source DC to this one, and the Knowledge Consistency Checker (KCC) on every DC creates
them (Microsoft Learn, Active Directory Replication Concepts).

When the same attribute was changed on two DCs, each change carries a stamp of three parts, compared in
this order: a version number raised by every originating write, the time of that write to the second,
and the ID of the DC that made it. The version wins first; the time almost always breaks a tie; the
DC's ID settles the rare case of two writes in the same second. Microsoft's conclusion is that "clock
skew can never prevent a value from being overwritten". Time still matters, though: replication
authenticates with Kerberos, which needs the DCs' clocks in step (How the Active Directory Replication
Model Works).

</details>

### How a client copes with a stopped DC

A client doesn't know which DCs exist: it asks DNS. `ws1`'s `krb5.conf` says `dns_lookup_kdc = true`, so
`kinit` asks for `_kerberos._udp.AD.HARBOR.TEST` and gets one SRV record per KDC (Massachusetts Institute of
Technology (MIT) Kerberos, krb5.conf docs). If the first KDC doesn't answer, it tries the next. Both of
Harbor's records have priority 0 and weight 100, so neither is preferred (Request for Comments (RFC) 2782).

`KRB5_TRACE` makes MIT's library write down every step, including each KDC it sent to and the one that
answered (MIT Kerberos, Troubleshooting).

## Part 1 — dc2 joins the domain

### The idea

Before the join, `dc2` is a Linux server pointed at `dc1` for DNS, and DNS knows one DC. The Samba wiki
says the new DC's resolver must point at an existing DC during the join, or the join can't find a KDC.
The join copies the five partitions; starting `samba-ad-dc` brings up `dc2`'s own Lightweight Directory Access Protocol (LDAP) server, KDC and DNS, and
`dc2` adds its own SRV records.

```show
title: "What dc2 holds, before and after the join"
text: "Step through dc2 joining ad.harbor.test, and the SRV records ws1 reads."
simplifies: "Partition names are shortened; showrepl prints each one in full, with the time of the last pull."
scene:
  type: table
  from: "ad-domain-second-dc, Samba 4.22.11: samba-tool drs showrepl on dc2, host -t SRV on ws1"
tables:
  "dc2":
    columns: [piece, state]
    rows:
      - [samba-ad-dc, not running]
      - [partitions, none]
  "SRV _ldap._tcp.dc._msdcs":
    columns: [target, port]
    rows:
      - [dc1.ad.harbor.test, "389"]
simulate:
  - caption: "Before: dc2 has no directory, and DNS lists one DC. Every client in the office depends on dc1."
    mark: {"SRV _ldap._tcp.dc._msdcs": {dc1.ad.harbor.test: warn}}
  - caption: "samba-tool domain join ad.harbor.test DC, as administrator: dc2 asks dc1 for a copy of every partition."
    tables: {"dc2": {set: [[partitions, "all five, from dc1"]]}}
  - caption: "systemctl enable --now samba-ad-dc starts dc2's own LDAP, KDC and DNS. It registers itself in DNS."
    tables: {"dc2": {set: [[samba-ad-dc, running]]}, "SRV _ldap._tcp.dc._msdcs": {set: [[dc2.ad.harbor.test, "389"]]}}
    mark: {"dc2": {samba-ad-dc: ok}}
  - caption: "showrepl --summary on dc2 says [ALL GOOD]: the last pull of every partition from dc1 succeeded."
    mark: {"dc2": {partitions: ok}}
  - caption: "Outcome: two DCs, both in DNS, each a full copy. The roles only one DC may hold stay on dc1."
```

**Predict.** After the join, `samba-tool fsmo show` lists seven roles. Which DC holds them, and why didn't
the join move any to `dc2`?

**Task 1.** On `ws1`, see how many DCs DNS lists now:

```bash on:ws1
host -t SRV _ldap._tcp.dc._msdcs.ad.harbor.test
```

On `dc2`, check where it asks for DNS, then join the domain as a DC, give the system its Kerberos
settings, and start the DC service. The join asks for the administrator's password, `Harbor-Admin-2026`:

```bash on:dc2
cat /etc/resolv.conf
rm -f /etc/samba/smb.conf
samba-tool domain join ad.harbor.test DC -U administrator --dns-backend=SAMBA_INTERNAL \
  --option='interfaces = lo eth1' --option='bind interfaces only = yes' \
  --option='idmap_ldb:use rfc2307 = yes'
cp /var/lib/samba/private/krb5.conf /etc/krb5.conf
systemctl unmask samba-ad-dc
systemctl enable --now samba-ad-dc
```

- `rm -f /etc/samba/smb.conf` removes the package's sample file, so the join writes a DC's `smb.conf`
  from scratch; the Samba wiki asks for the same before provisioning.
- `DC` is the role to join as; `MEMBER` would make a member server instead (samba-tool(8)).
- `-U administrator` is the account that may add a DC; without `%password` it prompts.
- `--dns-backend=SAMBA_INTERNAL` gives `dc2` Samba's own DNS server, as on `dc1` (Samba wiki).
- The two `--option`s keep Samba on `eth1`, the office network, so the join registers only `10.40.0.12`; the
  Samba wiki gives these for servers with more than one interface. `dc1` was made with the same two.
- `idmap_ldb:use rfc2307 = yes` lets `dc2` use the Unix IDs stored in the directory, since `dc1` was
  provisioned with `--use-rfc2307`; the Samba wiki asks for this option on such joins.
- `cp ... krb5.conf` installs the Kerberos client settings the join wrote; the wiki says to copy, not link.
- `unmask` and `enable --now` are the same steps you ran on `dc1` in `ad-domain-provision`.

Give it a few seconds, then read the replication from `dc2`'s side, and the role holders from `dc1`:

```bash on:dc2
samba-tool drs showrepl --summary
samba-tool drs showrepl
```

```bash on:dc1
samba-tool fsmo show
```

- `--summary` prints `[ALL GOOD]` and nothing else when every connection is healthy; without it,
  `showrepl` prints each partition, its source and the last attempt (samba-tool(8)).

### What happened

Before the join, one record:

```text
_ldap._tcp.dc._msdcs.ad.harbor.test has SRV record 0 100 389 dc1.ad.harbor.test.
```

The join prints each partition it copies as it goes; it is not shown here. `showrepl` on `dc2`, trimmed
to two of the five partitions:

```text
[ALL GOOD]
Default-First-Site-Name\DC2
DSA Options: 0x00000001
DSA object GUID: 3091dec6-a4d8-419a-89bd-08850a749ec5
DSA invocationId: 6d3b1cc2-5128-434a-a0a6-93f3b13fc369

==== INBOUND NEIGHBORS ====

…
CN=Schema,CN=Configuration,DC=ad,DC=harbor,DC=test
	Default-First-Site-Name\DC1 via RPC
		DSA object GUID: ab498a4c-5e8b-4916-ab0b-2316f0636d02
		Last attempt @ Thu Dec 24 03:53:30 2026 UTC was successful
		0 consecutive failure(s).
		Last success @ Thu Dec 24 03:53:30 2026 UTC

…
DC=ad,DC=harbor,DC=test
	Default-First-Site-Name\DC1 via RPC
		DSA object GUID: ab498a4c-5e8b-4916-ab0b-2316f0636d02
		Last attempt @ Thu Dec 24 03:53:31 2026 UTC was successful
		0 consecutive failure(s).
		Last success @ Thu Dec 24 03:53:31 2026 UTC

…
```

<details class="deeper"><summary>Going deeper: reading the full showrepl</summary>

`dc2` is in the site `Default-First-Site-Name`, the only one. Under `INBOUND NEIGHBORS`, every partition
names `DC1 via RPC` as its source: `dc2` pulls from `dc1`. The other three partitions, `ForestDnsZones`,
`DomainDnsZones` and `Configuration`, look the same. The `DSA object GUID` is a globally unique identifier
for each DC's directory server, its Directory System Agent (DSA); `DC1`'s is the same in every block.

</details>

```text
SchemaMasterRole owner: CN=NTDS Settings,CN=DC1,CN=Servers,CN=Default-First-Site-Name,CN=Sites,CN=Configuration,DC=ad,DC=harbor,DC=test
RidAllocationMasterRole owner: CN=NTDS Settings,CN=DC1,CN=Servers,CN=Default-First-Site-Name,CN=Sites,CN=Configuration,DC=ad,DC=harbor,DC=test
PdcEmulationMasterRole owner: CN=NTDS Settings,CN=DC1,CN=Servers,CN=Default-First-Site-Name,CN=Sites,CN=Configuration,DC=ad,DC=harbor,DC=test
```

<details class="deeper"><summary>Going deeper: the roles stay on dc1</summary>

All seven roles (three are shown) stay on `dc1`. Roles go to the first DC of a domain and move only when an
administrator moves them, or when their holder is demoted (Microsoft Learn, operations master placement).

</details>

```quiz
question: "dc2 has just joined. Which DC can create a new user?"
choices:
  - text: "Either one: every DC holds a writable copy of the domain partition"
    correct: true
    why: "AD is multi-master: any DC accepts an originating update and replicates it to the others (Microsoft Learn, replication model)."
  - text: "Only dc1, because it holds every FSMO role"
    why: "The roles cover a few special jobs. dc1's RID master role hands dc2 a pool of IDs, and dc2 creates users from it."
  - text: "Only dc2, once it has copied everything"
    why: "dc1 keeps working as before; joining a DC adds a copy, it doesn't move the domain."
```

## Part 2 — A change on dc2, found on dc1

### The idea

The test the Samba wiki gives for a new DC is to add a user on one DC and look for it on another. You do
it the other way round from the reading: add erin on `dc2`, the new DC, and find her on `dc1`. Her USN on
each DC tells you where the change started.

```show
title: "erin, created on dc2"
text: "Step through an originating update on dc2 and the replicated update on dc1."
simplifies: "Replication is drawn as one message; dc1 really pulls the change over RPC. Only two of erin's attributes are shown."
stage:
  nodes:
    dc1: {at: [200, 80], kind: server, label: "dc1 (10.40.0.11)"}
    dc2: {at: [560, 80], kind: server, label: "dc2 (10.40.0.12)"}
  links:
    - dc1-dc2
tables:
  "erin":
    columns: [DC, whenCreated, uSNCreated]
    rows: []
simulate:
  - caption: "samba-tool user create erin on dc2, in OU=Staff. This is an originating update: dc2 gives it the next number of its own USN counter."
    tables: {"erin": {set: [[dc2, "20261224035337.0Z", "4097"]]}}
  - caption: "dc2 tells dc1 it has a change; dc1 pulls it. samba-tool drs replicate asks for that pull at once."
    send:
      - {from: dc2, to: dc1, label: "DRS: changes since your last pull", color: "#2b8a3e"}
  - caption: "dc1 writes erin as a replicated update. whenCreated came with her; the USN is dc1's own, and larger."
    tables: {"erin": {set: [[dc1, "20261224035337.0Z", "4332"]]}}
  - caption: "Outcome: one user, the same creation time on both DCs, a different USN on each. The USN counts changes on one DC, not in the domain."
```

**Predict.** erin's `uSNCreated` will be 4097 on `dc2`. Will it be the same on `dc1`?

**Task 2.** On `dc2`, create erin in the Staff organizational unit (OU), add her to the `staff` group, and
ask `dc1` to pull the change now rather than wait:

```bash on:dc2
samba-tool user create erin Erin-2026 --userou=OU=Staff --given-name=Erin --surname=Harbor
samba-tool group addmembers staff erin
samba-tool drs replicate dc1.ad.harbor.test dc2.ad.harbor.test DC=ad,DC=harbor,DC=test -U administrator
samba-tool user show erin --attributes=whenCreated,uSNCreated
```

- `user create NAME PASSWORD` creates the account, as in `ad-domain-users-ous`; `user add` is a synonym
  (samba-tool(8)). `--userou` puts it in `OU=Staff` rather than the default `CN=Users`.
- `drs replicate DESTINATION SOURCE NC` replicates one naming context between two DCs: here `dc1` pulls
  the domain partition from `dc2` (samba-tool(8)). It asks for the password.
- `--attributes` limits `user show` to the attributes named.

Then look for her on `dc1`, and ask `dc1` which DC first wrote her:

```bash on:dc1
samba-tool user show erin --attributes=whenCreated,uSNCreated,distinguishedName
ldbsearch -H /var/lib/samba/private/sam.ldb -b "CN=Erin Harbor,OU=Staff,DC=ad,DC=harbor,DC=test" -s base \
  --show-binary replPropertyMetaData | grep -A4 "DRSUAPI_ATTID_objectClass "
samba-tool drs showrepl | grep "DSA invocationId"
```

- `ldbsearch -H /var/lib/samba/private/sam.ldb` reads `dc1`'s own database file directly, as root on the
  DC (ldbsearch(1)). `-b DN -s base` reads one object, erin's.
- `replPropertyMetaData` is the replication record of each attribute: its version, the time and the DC
  where it was first written, and the USNs (Microsoft Learn, How the Active Directory Replication Model
  Works, replication metadata).
  `--show-binary` decodes it into text.
- `grep -A4` keeps the block for `objectClass`, which was written when erin was created.
- `drs showrepl` prints the `DSA invocationId` of the DC it runs on; on `dc2`, it prints `dc2`'s. The
  check compares the two: erin's `originating_invocation_id` must be `dc2`'s.

### What happened

```text
dn: CN=Erin Harbor,OU=Staff,DC=ad,DC=harbor,DC=test
whenCreated: 20261225225615.0Z
uSNCreated: 4104
```

That is `dc2`. On `dc1`, the same account, its objectClass metadata, and `dc1`'s own invocation ID:

```text
dn: CN=Erin Harbor,OU=Staff,DC=ad,DC=harbor,DC=test
whenCreated: 20261225225615.0Z
uSNCreated: 4352
distinguishedName: CN=Erin Harbor,OU=Staff,DC=ad,DC=harbor,DC=test

                    attid                    : DRSUAPI_ATTID_objectClass (0x0)
                    version                  : 0x00000001 (1)
                    originating_change_time  : Fri Dec 25 22:56:15 2026 UTC
                    originating_invocation_id: 227c396f-b361-41ca-bb9b-a9e24ed08195
                    originating_usn          : 0x0000000000001008 (4104)
DSA invocationId: 9918c023-17e2-4d0f-8747-7e22b24fa608
```

`dc2`'s `showrepl` names its own invocation ID as `227c396f-b361-41ca-bb9b-a9e24ed08195`: the
originating DC in `dc1`'s copy is `dc2`, not `dc1`. The originating USN, 4104, is the number `dc2` gave
the change, the same as erin's `uSNCreated` on `dc2`.

<details class="deeper"><summary>Going deeper: what each field of the metadata says</summary>

The name and the creation time are erin's, and replication carried them unchanged. `uSNCreated` is each
DC's own: 4104 on `dc2`, 4352 on `dc1`, two counters, one per DC. Because each counter only goes up and
belongs to one DC, a DC can ask its partner for "everything after the last number I saw from you"
(Microsoft Learn, How the Active Directory Replication Model Works). `version` 1 means the attribute has
been written once.

</details>

```quiz
question: "An administrator changes erin's phone number on dc1 at 10:00:00, and a colleague changes it on dc2 at 10:00:01, before they replicate. What do both DCs hold afterwards?"
choices:
  - text: "The 10:00:01 number: when two DCs change the same value, the later write wins"
    correct: true
    why: "Conflicts between originating updates are settled by keeping the later change (Microsoft Learn, FSMO roles: multi-master, last writer wins)."
  - text: "The 10:00:00 number, because dc1 holds the PDC emulator role"
    why: "The roles don't decide ordinary conflicts; the time of the change does."
  - text: "Each DC keeps its own number"
    why: "Replication makes the copies agree; they don't keep two values."
```

## Part 3 — A day without dc1: compare the runs

### The idea

The point of a second DC is that sign-ins keep working when one stops. You measure it twice in the Runs
tab: once with `dc1` running, once with it stopped, and compare the two runs side by side. Then you
read the Kerberos trace yourself and name the KDC that answered.

```show
title: "kinit alice while dc1 is stopped"
text: "Step through ws1 finding a KDC in DNS, getting no answer from dc1, and getting one from dc2."
simplifies: "The DNS lookups are drawn as one exchange. Times are the trace's; the trace doesn't say what the five seconds were spent on."
scene:
  type: ladder
  from: "ad-domain-second-dc on ws1: KRB5_TRACE kinit alice, dc1 stopped; RFC 4120 §3.1"
  parties: [{ws1: "ws1 (kinit alice)"}, {dc1: "dc1 (stopped)"}, {dc2: "dc2 (KDC)"}]
simulate:
  - caption: "kinit asks DNS for _kerberos._udp.AD.HARBOR.TEST. Two SRV answers: dc1 first, then dc2, both priority 0, weight 100."
    mark: {ws1: "2 KDCs from DNS"}
  - caption: "It sends its first request, with no pre-authentication, to dc1 at 10.40.0.11:88. samba-ad-dc is stopped there: no KDC answers."
    send: [{from: ws1, to: dc1, label: "AS-REQ (189 bytes)"}]
    mark: {dc1: "no answer"}
  - caption: "About five seconds later by the trace's timestamps, kinit sends the same request to dc2 at 10.40.0.12:88."
    send: [{from: ws1, to: dc2, label: "AS-REQ (189 bytes)"}]
  - caption: "dc2 answers: 378 bytes, an error asking for pre-authentication, as dc1 would have."
    send: [{from: dc2, to: ws1, label: "KRB-ERROR: pre-authentication required"}]
  - caption: "kinit sends alice's encrypted timestamp, and dc2 sends her ticket-granting ticket (TGT). dc2 has her keys: they came by replication."
    send: [{from: ws1, to: dc2, label: "AS-REQ + PA-ENC-TIMESTAMP (269 bytes)"}, {from: dc2, to: ws1, label: "AS-REP: TGT"}]
    mark: {dc2: "answered", ws1: "TGT"}
  - caption: "Outcome: alice signs in, but slower: in the lab's test run kinit took 20101 ms instead of 48 ms. The client found dc2 on its own, because DNS lists both."
```

**Predict.** With `dc1` stopped, will `kinit` fail, wait, or answer at once? And will `ssh` to `srv1` work?

**Explore in the Runs tab.** The viewer's Runs tab has one lever, **dc1's Samba service** (Running,
Stopped). Each run, on `ws1`, gets alice a ticket-granting ticket (TGT) with `KRB5_TRACE` on, then signs her in to `srv1` with Secure Shell (SSH)
using it. It prints four lines:

| Line | Says |
|---|---|
| `kinit:` | `ticket issued` or `failed`, and how long `kinit` took, in milliseconds |
| `KDC that answered:` | the address in the trace's last `Received answer` line |
| `KDCs tried:` | every address the trace shows a first request sent to |
| `ssh:` | the user name `srv1` reports, or the error |

1. With the lever on **Running**, press **Run**, then **Pin** the result.
2. Set the lever to **Stopped**. It runs `systemctl stop samba-ad-dc` on `dc1`, which stops its KDC, LDAP
   and DNS at once, as a failed DC would.
3. Press **Run** again and compare the two.

In a test run of this lab, the two runs were:

```text
kinit: ticket issued in 48 ms
KDC that answered: 10.40.0.11
KDCs tried: 10.40.0.11
ssh: alice@ad.harbor.test
```

```text
kinit: ticket issued in 20101 ms
KDC that answered: 10.40.0.12
KDCs tried: 10.40.0.11 10.40.0.12
ssh: alice@ad.harbor.test
```

<details class="deeper"><summary>Going deeper: why the stopped run took about 20 seconds</summary>

With `dc1` running, `dc1` answered, the first KDC tried; both SRV records have the same priority and weight,
so the sources here don't promise that order on every run.

With `dc1` stopped, alice still got her ticket and still signed in to `srv1`, but `kinit` took about 20
seconds instead of 48 milliseconds. The trace in Task 3 shows one request waiting about five seconds before
`dc2` got it; `kinit` sends more than one request (the first is refused until alice pre-authenticates), and
the run's time covers all of them. That wait is what a stopped DC costs every client until it is fixed. Your
times will differ; compare your own pinned pair. Leave the lever on **Stopped** for Task 3.

</details>

The viewer's timelines show the same thing from the network: **Kerberos** shows the requests to each
KDC, and **DNS** shows the SRV lookups.

**Task 3.** With `dc1` still stopped (by the lever, or by `systemctl stop samba-ad-dc` on `dc1`), get
alice a ticket on `ws1` with the trace written to a file, and read from it which KDC answered. The check
reads your trace file:

```bash on:ws1
export KRB5CCNAME=FILE:/tmp/alice-t3
mkdir -p /root/answers; rm -f /root/answers/kdc-trace
KRB5_TRACE=/root/answers/kdc-trace kinit alice
grep -E "SRV answer|Sending initial|Received answer" /root/answers/kdc-trace
```

- `KRB5CCNAME=FILE:/tmp/alice-t3` keeps this ticket in its own cache file, away from root's.
- `rm -f` first: MIT's library adds to a trace file that already exists, so an old trace would mix in.
- `KRB5_TRACE=/root/answers/kdc-trace` makes MIT's library write every step to that file (MIT Kerberos,
  Troubleshooting). `kinit` asks for alice's password, `Alice-2026`.
- `grep -E` keeps the lines that matter: the SRV answers, each first request, and each answer.
- The check reads the same file: a `Received answer` from `10.40.0.12` and none from `10.40.0.11`. If
  `dc1` was still running when you traced, stop it and trace again.

Then look at replication from `dc2` while its partner is gone:

```bash on:dc2
samba-tool drs showrepl --summary
```

### What happened

The trace, trimmed:

```text
…
[521] 1798084420.871319: SRV answer: 0 100 88 "dc1.ad.harbor.test."
[521] 1798084420.871320: SRV answer: 0 100 88 "dc2.ad.harbor.test."
…
[521] 1798084420.871325: Sending initial UDP request to dgram 10.40.0.11:88
…
[521] 1798084425.886742: Sending initial UDP request to dgram 10.40.0.12:88
[521] 1798084425.886743: Received answer (378 bytes) from dgram 10.40.0.12:88
…
[521] 1798084425.886749: Received error from KDC: -1765328359/Additional pre-authentication required
…
```

<details class="deeper"><summary>Going deeper: reading the trace's numbers</summary>

The first number is the process ID, the second the time in seconds. The first request went to `dc1`, as the
first SRV answer; five seconds later the second went to `dc2`, which answered. Its first answer is the
pre-authentication error you met in `id-kerberos`: `dc2` holds alice's keys, and asks for proof first.

</details>

`dc2`, about its partner, trimmed to one of five partitions:

```text
There are failing connections
Failing inbound connection:
…
DC=ad,DC=harbor,DC=test
	Default-First-Site-Name\DC1 via RPC
		DSA object GUID: ab498a4c-5e8b-4916-ab0b-2316f0636d02
		Last attempt @ Thu Dec 24 03:54:22 2026 UTC failed, result 2 (WERR_FILE_NOT_FOUND)
		1 consecutive failure(s).
		Last success @ Thu Dec 24 03:53:37 2026 UTC

…
```

Sign-ins carry on, but replication doesn't: `dc2`'s pulls from `dc1` fail, and the count of consecutive
failures grows with each attempt. `Last success` tells you how stale `dc2`'s copy of `dc1`'s changes is.

```quiz
question: "dc1 has been stopped for an hour. alice signs in, and a help-desk user changes bob's password on dc2. What happens when dc1 comes back?"
choices:
  - text: "dc1 pulls the changes dc2 made while it was gone, and dc2 pulls dc1's; the password change reaches dc1"
    correct: true
    why: "Each DC remembers the last USN it saw from its partner and asks for everything after it (Microsoft Learn, replication model)."
  - text: "The password change is lost, because dc1 holds the PDC emulator role"
    why: "dc2 accepted an originating update; replication carries it to dc1 like any other change."
  - text: "Nothing, until an administrator copies the database from dc2 to dc1"
    why: "Replication resumes on its own; samba-tool drs replicate only makes it happen sooner."
```

## Part 4 — dc1 comes back

### The idea

A DC that comes back has missed changes, and its partner has failures on record. Starting `samba-ad-dc` on
`dc1` is enough for replication to resume on its own; `samba-tool drs replicate` asks for a pull now in each
direction, so you don't have to wait. The test is the same one as in Task 1, from `dc1`'s side this time:
`dc2` listed as an inbound neighbor, and `[ALL GOOD]`.

```show
title: "dc2's inbound connections, before and after dc1 starts"
text: "Step through showrepl on dc2 while dc1 is stopped, then after it starts and both DCs pull."
simplifies: "Partition names are shortened, and the error and success times are left out."
scene:
  type: table
  from: "ad-domain-second-dc, Samba 4.22.11: samba-tool drs showrepl --summary on dc2 and dc1"
tables:
  "dc2 pulling from DC1":
    columns: [partition, last attempt]
    rows:
      - [domain, "failed: WERR_FILE_NOT_FOUND"]
      - [Configuration, "failed: WERR_FILE_NOT_FOUND"]
      - [Schema, "failed: WERR_FILE_NOT_FOUND"]
      - [DomainDnsZones, "failed: WERR_FILE_NOT_FOUND"]
      - [ForestDnsZones, "failed: WERR_FILE_NOT_FOUND"]
simulate:
  - caption: "dc1 is stopped: each of dc2's five inbound connections has failed, and showrepl --summary says There are failing connections."
    mark: {"dc2 pulling from DC1": {domain: bad, Configuration: bad, Schema: bad, DomainDnsZones: bad, ForestDnsZones: bad}}
  - caption: "systemctl start samba-ad-dc on dc1. Its LDAP, KDC and DNS come back, and so does its DRS server."
  - caption: "samba-tool drs replicate pulls the domain and Configuration partitions both ways now, rather than at the next scheduled pass."
    tables: {"dc2 pulling from DC1": {set: [[domain, successful], [Configuration, successful]]}}
    mark: {"dc2 pulling from DC1": {domain: ok, Configuration: ok}}
  - caption: "The other partitions follow on the next pass. showrepl --summary on dc1 says [ALL GOOD], and lists DC2 as its inbound neighbor."
    tables: {"dc2 pulling from DC1": {set: [[Schema, successful], [DomainDnsZones, successful], [ForestDnsZones, successful]]}}
    mark: {"dc2 pulling from DC1": {Schema: ok, DomainDnsZones: ok, ForestDnsZones: ok}}
  - caption: "Outcome: both DCs agree again. Read showrepl after any outage: failures that don't clear mean a DC is falling behind."
```

**Predict.** Right after `dc1` starts, will `showrepl --summary` on `dc1` already say `[ALL GOOD]`?

**Task 4.** Start `dc1` again: press **Reset** in the Runs tab, or on `dc1`:

```bash on:dc1
systemctl start samba-ad-dc
```

Wait until it answers (`samba-tool domain info 10.40.0.11` prints the domain once it does), then ask for a
pull of the two main partitions in each direction, and read the result:

```bash on:dc1
samba-tool domain info 10.40.0.11
samba-tool drs replicate dc1.ad.harbor.test dc2.ad.harbor.test DC=ad,DC=harbor,DC=test -U administrator
samba-tool drs replicate dc2.ad.harbor.test dc1.ad.harbor.test DC=ad,DC=harbor,DC=test -U administrator
samba-tool drs replicate dc1.ad.harbor.test dc2.ad.harbor.test CN=Configuration,DC=ad,DC=harbor,DC=test -U administrator
samba-tool drs replicate dc2.ad.harbor.test dc1.ad.harbor.test CN=Configuration,DC=ad,DC=harbor,DC=test -U administrator
samba-tool drs showrepl --summary
samba-tool drs showrepl | grep -A2 "INBOUND" ; samba-tool drs showrepl | grep "DC2 via RPC"
```

- `domain info ADDRESS` prints basic facts about the domain from the DC at that address (samba-tool(8)).
- Each `drs replicate` names the destination first and the source second, so each pair is one pull each
  way. Type the administrator's password at each prompt.
- If `--summary` still names failures, run it again after a minute; the next scheduled pass clears them.

### What happened

```text
[ALL GOOD]
```

<details class="deeper"><summary>Going deeper: dc1's full showrepl after the catch-up</summary>

Once both DCs had pulled, `dc1`'s summary was the same as `dc2`'s in Task 1. The full `showrepl` on `dc1`
lists `Default-First-Site-Name\DC2 via RPC` under each partition of its `INBOUND NEIGHBORS`: replication
runs both ways, each DC pulling from the other, the two-way ring the KCC builds between DCs in one site
(Microsoft Learn, Active Directory Replication Concepts).

</details>

```quiz
question: "showrepl --summary on dc2 still says There are failing connections a day after dc1 came back. What does that tell you?"
choices:
  - text: "dc2 still can't pull from dc1, so changes made on dc1 aren't reaching dc2: look at the error and the Last success time"
    correct: true
    why: "Failures that don't clear mean one DC is falling behind; the result code says why each pull failed."
  - text: "Nothing: failures are normal and clear themselves"
    why: "A failure clears at the next successful pull. One that lasts a day is a problem."
  - text: "Sign-ins have stopped"
    why: "Sign-ins depend on reaching a KDC, not on replication; they can work while replication is broken."
```

## Part 5 — Finish dc2 as the wiki says

### The idea

The join made `dc2` a working DC, but the Samba wiki lists three more steps after it, and the lab has
skipped them so far (Samba wiki, Joining a Samba DC to an Existing Active Directory):

- **The resolver.** `dc2` still asks `dc1` for every name. A DC should ask its own DNS server first, so
  it still finds names, its partners and itself, while `dc1` is down. The wiki says not to use `127.0.0.1`
  for this, but the DC's own address.
- **The ID map.** Each DC keeps an `idmap.ldb` that gives Windows built-in groups such as
  `BUILTIN\Administrators` a Linux ID. Each DC hands those out on its own, so the numbers can differ, and
  the file permissions in `SYSVOL` are written with them. The wiki copies the `idmap.ldb` of the DC that
  holds the PDC emulator role, `dc1`, to the new DC, flushes the cache, then resets the `SYSVOL` permissions with `samba-tool ntacl sysvolreset`.
- **`SYSVOL`.** The `SYSVOL` share holds the Group Policy files. Directory replication doesn't carry
  them, and Samba has no `SYSVOL` replication of its own; the wiki's workaround copies the folder with
  `rsync` from the DC that holds the PDC emulator role, here `dc1` (Samba wiki, Rsync based SysVol
  replication workaround).

```show
title: "dc2 after the join, and after the wiki's three steps"
text: "Step through finishing dc2: its resolver, its ID map, its SYSVOL, and the check of its permissions."
simplifies: "Only one built-in group and one policy are shown; the copy carries every file of SYSVOL."
scene:
  type: table
  from: "ad-domain-second-dc, Samba 4.22.11 on dc2: resolv.conf, wbinfo, ntacl sysvolcheck"
tables:
  "dc2":
    columns: [piece, state]
    rows:
      - [first name server, "10.40.0.11 (dc1)"]
      - ["ID of BUILTIN\\Administrators", "its own map"]
      - [Default Domain Policy in SYSVOL, missing]
      - [sysvolcheck, "?"]
simulate:
  - caption: "After the join: dc2 asks dc1 for names, keeps an ID map of its own, and its SYSVOL lacks the policy files dc1 has."
    mark: {"dc2": {first name server: warn, Default Domain Policy in SYSVOL: bad}}
  - caption: "A copy of dc1's idmap.ldb, taken while no one writes to it, replaces dc2's while dc2's Samba is stopped."
    tables: {"dc2": {set: [["ID of BUILTIN\\Administrators", "the same as dc1"]]}}
    mark: {"dc2": {"ID of BUILTIN\\Administrators": ok}}
  - caption: "rsync copies dc1's SYSVOL folder, with its extended attributes and access control lists (ACLs). dc1 holds the PDC emulator role, so the copy runs from dc1."
    tables: {"dc2": {set: [[Default Domain Policy in SYSVOL, present]]}}
    mark: {"dc2": {Default Domain Policy in SYSVOL: ok}}
  - caption: "samba-tool ntacl sysvolreset writes the permissions again with dc2's IDs; sysvolcheck then finds nothing to report."
    tables: {"dc2": {set: [[sysvolcheck, clean]]}}
    mark: {"dc2": {sysvolcheck: ok}}
  - caption: "Last, dc2's resolver lists itself first, then dc1. Outcome: dc2 no longer needs dc1 to look up a name."
    tables: {"dc2": {set: [[first name server, "10.40.0.12 (itself)"]]}}
    mark: {"dc2": {first name server: ok}}
```

**Predict.** Before you copy anything, compare `dc2` with `dc1`. Will `BUILTIN\Administrators` have the
same Linux ID on both DCs?

**Task 5.** Finish `dc2`. First, on `dc2`, see what it has now, and compare one ID with `dc1`'s:

```bash on:dc2
cat /etc/resolv.conf
ls /var/lib/samba/sysvol/ad.harbor.test/Policies/
wbinfo --sid-to-gid=S-1-5-32-544
ssh -n root@dc1.ad.harbor.test wbinfo --sid-to-gid=S-1-5-32-544
samba-tool ntacl sysvolcheck
```

<details class="deeper"><summary>Going deeper: the commands</summary>

- `wbinfo --sid-to-gid` asks Samba's ID mapping which Linux group ID a security identifier (SID) has;
  `S-1-5-32-544` is `BUILTIN\Administrators` (wbinfo(1); Microsoft Learn, well-known SIDs).
- `ssh -n root@dc1.ad.harbor.test` runs the same command on `dc1`. The lab gives root on each DC a key
  for the other, for these copies only; `-n` keeps `ssh` from reading the rest of the block.
- `ntacl sysvolcheck` compares the permissions of every file in `SYSVOL` with the ones they should have
  (samba-tool(8)).

</details>

Then take a copy of `dc1`'s `idmap.ldb`, with a read lock, so nothing changes it while it is copied:

```bash on:dc1
python3 -c 'import shutil, tdb; db = tdb.Tdb("/var/lib/samba/private/idmap.ldb"); db.read_lock_all(); shutil.copyfile("/var/lib/samba/private/idmap.ldb", "/root/idmap.ldb.copy"); db.read_unlock_all()'
```

<details class="deeper"><summary>Going deeper: the read lock, and why not tdbbackup</summary>

The wiki uses `tdbbackup`, which isn't in this lab's image. Python's `tdb` module reads the same
file format: `tdb.Tdb(path)` opens the database, and `read_lock_all()` holds every writer off until
`read_unlock_all()`. `idmap.ldb` is an LDAP-like database (LDB) kept in a trivial database (TDB) file, like
`sam.ldb`.

</details>

On `dc2`, stop Samba, so nothing holds the old file open, put the copy in place, copy `SYSVOL`, start
Samba, and reset the permissions:

```bash on:dc2
systemctl stop samba-ad-dc
scp root@dc1.ad.harbor.test:/root/idmap.ldb.copy /var/lib/samba/private/idmap.ldb
rsync -XAavz --delete-after root@dc1.ad.harbor.test:/var/lib/samba/sysvol/ /var/lib/samba/sysvol/
systemctl start samba-ad-dc
net cache flush
samba-tool ntacl sysvolreset
samba-tool ntacl sysvolcheck
```

<details class="deeper"><summary>Going deeper: the rsync options</summary>

- `rsync -a` copies the folder tree with owners, modes and times; `-X` and `-A` add the extended
  attributes and the Portable Operating System Interface (POSIX) access control lists (ACLs), where Samba keeps each file's Windows permissions; `-v` lists the files,
  `-z` compresses on the way (rsync(1)). These are the wiki's options.
- `--delete-after` removes files on `dc2` that `dc1` no longer has, after the copy. The trailing `/` on
  both paths copies the folder's contents into the folder, not a folder inside it.
- `net cache flush` empties Samba's cache of ID mappings, so the copied map is read afresh; the wiki asks
  for it right after the copy (net(8)).
- `ntacl sysvolreset` sets every file's permissions to the defaults the provision gave them, with this
  DC's IDs (samba-tool(8)).

</details>

Last, point `dc2`'s resolver at itself first, and `dc1` second, and read the ID again:

```bash on:dc2
printf 'nameserver 10.40.0.12\nnameserver 10.40.0.11\nsearch ad.harbor.test\n' > /etc/resolv.conf
wbinfo --sid-to-gid=S-1-5-32-544
host -t SRV _ldap._tcp.ad.harbor.test
```

### What happened

Before the copy, on `dc2` (the lines of the five commands, in order):

```text
nameserver 10.40.0.11
search ad.harbor.test
ls: cannot access '/var/lib/samba/sysvol/ad.harbor.test/Policies/': No such file or directory
3000000
3000000
ERROR(<class 'OSError'>): Could not access /var/lib/samba/sysvol/ad.harbor.test: No data available - [Errno 61] No data available: '/var/lib/samba/sysvol/ad.harbor.test'
```

<details class="deeper"><summary>Going deeper: dc2 before Task 5</summary>

`dc2` asks `dc1` for names, and its `SYSVOL` has no `Policies` folder at all: the join made the share's
top folder and nothing in it, and `sysvolcheck` can't read the permissions of a folder that has none
(`No data available` is a missing extended attribute). The two IDs for `BUILTIN\Administrators` match
in this run, 3000000 on both: each DC handed out its first ID to the same group. Nothing makes that so
for every group, which is why the wiki copies the map rather than trusting it.

</details>

The copy, trimmed to the end of `rsync`'s file list:

```text
ad.harbor.test/Policies/{6AC1786C-016F-11D2-945F-00C04FB984F9}/
ad.harbor.test/Policies/{6AC1786C-016F-11D2-945F-00C04FB984F9}/GPT.INI
ad.harbor.test/Policies/{6AC1786C-016F-11D2-945F-00C04FB984F9}/MACHINE/
ad.harbor.test/Policies/{6AC1786C-016F-11D2-945F-00C04FB984F9}/USER/
ad.harbor.test/scripts/

sent 108 bytes  received 3,018 bytes  6,252.00 bytes/sec
total size is 40  speedup is 0.01
```

The policy folders came over, the Default Domain Controllers Policy (`{6AC1786C-…}`) last in the
list; `total size is 40` bytes: a new domain's policy files are nearly empty. After
`sysvolreset`, `sysvolcheck` printed nothing: every permission is the one it should be. Last, the
resolver:

```text
3000000
_ldap._tcp.ad.harbor.test has SRV record 0 100 389 dc1.ad.harbor.test.
_ldap._tcp.ad.harbor.test has SRV record 0 100 389 dc2.ad.harbor.test.
```

`dc2` answered the lookup itself, and lists both DCs.

```quiz
question: "A month from now, an administrator adds a logon script to the Default Domain Policy on dc1. What does dc2 serve until someone copies SYSVOL again?"
choices:
  - text: "The old files: the policy's settings in the directory replicate, but the files in SYSVOL don't"
    correct: true
    why: "Samba replicates the directory, not the SYSVOL folder; the wiki's workaround copies it with rsync, usually from cron (Samba wiki, SysVol replication)."
  - text: "The new files, because replication copies everything a DC holds"
    why: "Directory replication carries the naming contexts showrepl lists; SYSVOL is a folder on disk, outside them."
  - text: "Nothing: dc2 refuses Group Policy until it is copied"
    why: "dc2 serves what is in its own SYSVOL folder, old or not."
```

## Summary

- A second DC joins the domain and is never provisioned, because provisioning creates a new forest. You
  joined one, and it became a full, writable copy with its own KDC and DNS server.
- The directory is kept in five partitions, and each replicates on its own.
- Any DC accepts changes, and its partner pulls them. You created a user on the new DC and found her on the
  first, with metadata that names the DC where she was first written.
- Each DC numbers its changes with a counter of its own. Clocks aren't used to decide what is new, because
  time is hard to keep in step across a large network.
- A client finds the DCs through DNS and tries the next one when the first doesn't answer. Sign-ins went on
  with the first DC stopped, but each took longer.
- A DC that comes back catches up by replication. The summary command shows whether every connection is
  healthy.
- After the join, three things are finished by hand: the resolver, the ID map, and the system volume
  (SYSVOL) folder, which Samba doesn't replicate.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Naming context (partition) | a part of the directory that replicates on its own | The partitions a DC holds |
| Multi-master replication | every DC accepts changes, and each copies what the others made | Multi-master replication, pulled |
| Originating update | a change at the DC where it was made; its copies on the others are replicated updates | Multi-master replication, pulled |
| Update sequence number (USN) | the local counter with which a DC numbers its changes | Multi-master replication, pulled |
| Knowledge Consistency Checker (KCC) | the process on every DC that creates its inbound replication connections | Multi-master replication, pulled |
| Invocation ID | the identifier in a change's metadata that says which DC wrote it first | Part 2 — A change on dc2, found on dc1 |
| ID map | the file in which a DC keeps the Linux IDs it gives to SIDs | Part 5 — Finish dc2 as the wiki says |
| SYSVOL | the share that holds the Group Policy files; Samba doesn't replicate it | Part 5 — Finish dc2 as the wiki says |

## Verify

```console
labctl check ad-domain-second-dc
```

## Security lens

- **Two DCs are availability, and twice the attack surface.** Each DC holds every password hash in the
  domain and the `krbtgt` key. Protect every DC like the first one; Microsoft gives DCs their own
  protection guidance (Microsoft Learn, Securing Domain Controllers Against Attack).
- **Watch replication.** A DC that stops replicating keeps serving old data: a disabled account, or a
  password reset, may not have reached it. `samba-tool drs showrepl --summary` is a one-line health
  check worth running on every DC on a schedule.
- **`SYSVOL` is not replicated by Samba.** Part 5 copied it once. Every later Group Policy change on `dc1`
  needs the same copy again, or the two drift apart; the Samba wiki runs its one-way rsync from cron for that
  (Samba wiki, Rsync based SysVol replication workaround), and lists two-way workarounds with Unison or
  osync. Windows DCs replicate `SYSVOL` with
  Distributed File System Replication (DFS-R).
- **Root keys between DCs.** The lab gives root on each DC one SSH key for the other, so the copies in
  Part 5 work. A key that opens a DC is worth as much as the domain: in production, limit it to the one
  copy job, or pull with an rsync daemon and its own password file, as the wiki's workaround does.
- **Passwords on the command line.** `samba-tool` prompts when `-U` has no `%password`. The lab's
  solution scripts pass it on the command line only so they can run unattended.

## Further consideration

1. Part 5 pointed `dc2`'s resolver at itself first. Stop `dc1` again and run `host dc1.ad.harbor.test`
   on `dc2`: what would it have waited for before Part 5?
2. Part 5 copied `SYSVOL` from `dc1` because `dc1` holds the PDC emulator role. If that role moved to
   `dc2`, which way would the copy have to run, and what would a copy in the old direction delete?
3. The run took about 20 seconds with `dc1` stopped, and the trace shows one five-second gap before
   `kinit` tried `dc2`. Every client meets that delay while `dc1` is down. What would you look at to
   find out where the time went: `kinit`'s settings, or `ws1`'s resolver, which also asks `dc1` first?
4. `dc1` holds all seven Flexible Single Master Operation (FSMO) roles. If it were never coming back, which role would you miss first, and
   why does the Samba wiki say a DC whose roles were seized must never come back?

## Reference

- [Samba wiki: Joining a Samba DC to an Existing Active Directory](https://wiki.samba.org/index.php/Joining_a_Samba_DC_to_an_Existing_Active_Directory):
  join, don't provision; `resolv.conf` during and after the join; `--dns-backend`; `interfaces` options;
  `idmap_ldb:use rfc2307`; `idmap.ldb` sync; no SYSVOL replication; test by adding a user
- [Samba wiki: Setting up Samba as an Active Directory Domain Controller](https://wiki.samba.org/index.php/Setting_up_Samba_as_an_Active_Directory_Domain_Controller):
  remove the existing `smb.conf`; copy the generated `krb5.conf`, don't link it
- [Samba wiki: Rsync based SysVol replication workaround](https://wiki.samba.org/index.php/Rsync_based_SysVol_replication_workaround):
  copy from the PDC emulator, `rsync -XAavz --delete-after`
- [rsync(1)](https://manpages.debian.org/trixie/rsync/rsync.1.en.html): `-a`, `-X`, `-A`, `--delete-after`
- [wbinfo(1)](https://www.samba.org/samba/docs/4.22/man-html/wbinfo.1.html): `--sid-to-gid`
- [ldbsearch(1)](https://manpages.debian.org/trixie/ldb-tools/ldbsearch.1.en.html)
- [Microsoft Learn: well-known SIDs](https://learn.microsoft.com/en-us/windows-server/identity/ad-ds/manage/understand-security-identifiers):
  `S-1-5-32-544`, Administrators
- [samba-tool(8), Samba 4.22](https://www.samba.org/samba/docs/4.22/man-html/samba-tool.8.html): `domain
  join`, `domain info`, `drs replicate`, `drs showrepl --summary`, `fsmo show`, `user create` and its synonym
  `user add`, `ntacl sysvolcheck`, `ntacl sysvolreset`
- [Samba wiki: FSMO roles](https://wiki.samba.org/index.php/Flexible_Single-Master_Operations_(FSMO)_Roles)
  and [Transferring and seizing FSMO roles](https://wiki.samba.org/index.php/Transferring_and_Seizing_FSMO_Roles)
- [Microsoft Learn: Active Directory Replication Concepts](https://learn.microsoft.com/en-us/windows-server/identity/ad-ds/get-started/replication/active-directory-replication-concepts):
  connection objects, the KCC, the two-way ring inside a site
- [Microsoft Learn: How the Active Directory Replication Model Works](https://learn.microsoft.com/en-us/previous-versions/windows/it-pro/windows-server-2003/cc772726(v=ws.10)):
  originating and replicated updates, pull replication, local USNs; why USNs rather than timestamps,
  the version, time and DC stamp that settles conflicts
- [Microsoft Learn: FSMO roles](https://learn.microsoft.com/en-us/troubleshoot/windows-server/active-directory/fsmo-roles):
  multi-master, last writer wins
- [Microsoft Learn: Planning operations master role placement](https://learn.microsoft.com/en-us/windows-server/identity/ad-ds/plan/planning-operations-master-role-placement):
  roles on the first DC
- [Microsoft Learn: Install-ADDSDomainController](https://learn.microsoft.com/en-us/powershell/module/addsdeployment/install-addsdomaincontroller):
  the Windows way to add a DC; global catalog by default
- [Microsoft Learn: Securing Domain Controllers Against Attack](https://learn.microsoft.com/en-us/windows-server/identity/ad-ds/plan/security-best-practices/securing-domain-controllers-against-attack)
- [MIT Kerberos: krb5.conf](https://web.mit.edu/kerberos/krb5-latest/doc/admin/conf_files/krb5_conf.html):
  `dns_lookup_kdc`
- [MIT Kerberos: Troubleshooting](https://web.mit.edu/kerberos/krb5-latest/doc/admin/troubleshoot.html):
  trace logging with `KRB5_TRACE`
- [RFC 2782](https://www.rfc-editor.org/rfc/rfc2782.html): SRV records, priority and weight
- [RFC 4120](https://www.rfc-editor.org/rfc/rfc4120.html): §3.1, the AS exchange and pre-authentication
