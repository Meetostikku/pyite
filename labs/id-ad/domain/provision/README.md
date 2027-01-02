# Making the domain

## Introduction

**What this lab is about.** `ad-primer` tells the story of Active Directory (AD), from the one primary
domain controller of a Windows New Technology (NT) domain to Samba 4.0's AD domain controller. In this lab the Harbor office's
domain is born: `dc1` becomes the first Domain Controller (DC) of a new forest.

**The problem it solves.** In `id-ldap` and `id-kerberos` you built a Lightweight Directory Access Protocol
(LDAP) directory and a Kerberos realm by hand, one service at a time, and told each one about the others. A
DC runs all of them at once, with the same names everywhere. **Provisioning** creates them in one step: the
directory database, the Kerberos realm, the Domain Name System (DNS) zones and the shares (Samba wiki,
Setting up Samba as an AD DC).

**Where it came from: two names for one domain.** The Samba wiki's Active Directory Naming Frequently Asked Questions (FAQ) page gives the history: Windows networking first relied on NetBIOS (Network Basic Input/Output System), the
Windows Internet Name Service was added to carry names across routed networks, and DNS later took over as
the main naming system, but every domain still has a NetBIOS name ([Samba wiki, AD Naming
FAQ](https://wiki.samba.org/index.php/Active_Directory_Naming_FAQ)). That is why you give this lab's
command two names.

**Where it's used today.** A Windows Server administrator creates a forest the same way, with one command,
`Install-ADDSForest`, which also takes a NetBIOS name and the forest and domain levels (Microsoft Learn,
Install-ADDSForest). Here the command is Samba's `samba-tool domain provision`, from Debian 13's own packages.

**Where this lab fits.** This is the first lab of the Harbor office's AD domain, the `ad-domain` series of
the module "Active Directory on Samba", after the readings `ad-primer`, `ad-reading-dns` and
`ad-reading-secure-defaults`. The labs after it build on what you make here, one step at a time: next,
`ad-domain-dns` looks at what `dc1` publishes in DNS, and `ad-domain-users-ous` fills the domain with users.

## Before you start

- `ad-primer`: what a Domain Controller (DC) is, the five services it runs at once, and how Samba fits.
- `ad-reading-dns`: why every member must use the DCs for its Domain Name System (DNS) lookups, and the
  Service (SRV) records a client reads to find a DC. Part 2 of this lab uses them.
- `krb-tickets-realm`: `kinit`, `klist`, and what a ticket-granting ticket (TGT) is. You built a Kerberos
  realm by hand there; here `samba-tool` builds one for you.

**The Harbor office network.** Every node sits on one local area network (LAN), `10.40.0.0/24`, behind the
switch `sw1`. AD names come from the DCs' own zone, `ad.harbor.test`, so the `/etc/resolv.conf` of every
node except `ns1` lists the DCs as its name servers.

| Node | Address | Role in the series |
|---|---|---|
| `ns1` | `10.40.0.2` | the outside name server (BIND): the zone `harbor.test`, with public names such as `www` |
| `dc1` | `10.40.0.11` | the first DC; nothing is set up on it yet |
| `dc2` | `10.40.0.12` | the second DC, in `ad-domain-second-dc` |
| `srv1` | `10.40.0.21` | a Linux member server, in `ad-domain-join-linux` |
| `fs1` | `10.40.0.22` | the file server, in `ad-domain-file-share` |
| `ws1` | `10.40.0.31` | the admin workstation, with `kinit`, `host`, `samba-tool` and `smbclient` |
| `sw1` | | the LAN switch |

**Lab credentials** (lab-only test values, never for a real domain): the domain's `administrator` account
has the password `Harbor-Admin-2026`. The labs after this one add users with their own lab-only passwords.

> **What's real here.** Samba 4.22.11 from Debian 13's own packages (`samba`, `samba-ad-dc`, `smbclient`),
> set up as the Samba wiki sets up any AD DC. Only the network is small. No Windows machine runs in PYITE;
> where Windows does something differently, the workbook says so in one line.

## Scenario

Harbor has outgrown its hand-built directory and Kerberos realm and is moving to one Active Directory
domain. Today `dc1` becomes its first DC. You provision the domain `ad.harbor.test` with `samba-tool`,
start the DC and look at what it listens on, then go to `ws1`, the admin workstation, and get a Kerberos
ticket for the domain's administrator without telling `ws1` where the DC is. Last, you ask the new domain
two questions every administrator asks after a change: at which function level does it run, and is its
database healthy?

| Node | Role today |
|---|---|
| `dc1` | becomes the DC for `ad.harbor.test`: directory, Kerberos, DNS and file shares in one service |
| `ws1` | the admin workstation; its Kerberos settings find the DC through DNS |
| `ns1`, `dc2`, `srv1`, `fs1` | waiting for later labs |

## Concepts for this lab

### Provisioning: one command makes a forest

**Provisioning** creates a new AD forest and its first domain on one machine (Samba wiki, Setting up Samba
as an AD DC). `samba-tool domain provision` writes the directory database, the Kerberos realm, the DNS
zones, the `sysvol` and `netlogon` shares, and an `smb.conf` that makes the machine a DC. These are the
choices you make on the command line (Samba wiki, Setting up Samba as an AD DC; Active Directory Naming
FAQ, the Frequently Asked Questions page):

| Option | Value today | Means |
|---|---|---|
| `--realm` | `AD.HARBOR.TEST` | the Kerberos realm: the AD DNS domain, in capitals |
| `--domain` | `HARBOR` | the NetBIOS (Network Basic Input/Output System) domain name: one word, at most 15 characters, no dot |
| `--server-role` | `dc` | make this machine a DC |
| `--dns-backend` | `SAMBA_INTERNAL` | Samba's own DNS server; the first DC must have a DNS back end |
| `--use-rfc2307` | | add the attributes for Unix user and group IDs (Request for Comments (RFC) 2307) |
| `--host-ip` | `10.40.0.11` | the IPv4 address to register for `dc1` |
| `--adminpass` | `Harbor-Admin-2026` | the `administrator` password; provisioning fails if it is too simple |
| `--option` | `interfaces = lo eth1`, `bind interfaces only = yes` | `smb.conf` lines written at once, here: use only loopback and the LAN |

The names are hard to change later: Samba can't rename the AD DNS zone and Kerberos realm (Samba wiki,
Setting up Samba as an AD DC).

The Naming FAQ warns against the NetBIOS name `AD`, the default for a domain called `ad.harbor.test`,
because it is likely to clash with other domains; Harbor uses `HARBOR`.

**Why a domain has two names.** Every AD domain has a DNS name and a name in NetBIOS, which Windows
networking relied on before DNS, and the NetBIOS one keeps the old limits, such as at most 15 characters
([Microsoft Learn, DC
locator](https://learn.microsoft.com/en-us/windows-server/identity/ad-ds/manage/dc-locator)).

**Why a subdomain.** The same FAQ calls a subdomain of a domain you own, such as ad.harbor.test,
"typically the best option". Using the public
domain itself instead would make the DCs believe they are the final authority for all of it, so outside
names they don't hold can fail to resolve ([Samba wiki, AD Naming FAQ](https://wiki.samba.org/index.php/Active_Directory_Naming_FAQ)).

### One service, five jobs

On a DC, one service runs everything: `samba-ad-dc` on Debian, which starts the `samba` program. It
starts its own `smbd` and `winbindd` as sub-processes; starting them by hand as well makes the DC fail to
work as expected (Samba wiki, Managing the Samba AD DC Service Using Systemd). The ports it opens are the
services of `ad-primer`:

| Port | Service |
|---|---|
| 53 | DNS, for the zone `ad.harbor.test` |
| 88 | Kerberos: the Key Distribution Center (KDC) |
| 135 | the end point mapper, which tells a remote procedure call (RPC) client where a service listens |
| 389, 636 | the Lightweight Directory Access Protocol (LDAP), plain and over Transport Layer Security (TLS) |
| 445 | Server Message Block (SMB), for the `sysvol` and `netlogon` shares |
| 464 | kpasswd, Kerberos password changes |
| 3268 | the global catalog (GC), the forest-wide index |

### A machine with several interfaces

Unless told otherwise, Samba uses every active broadcast-capable interface the machine has (smb.conf(5),
`interfaces`), and registers an address for each in DNS. Every PYITE node has a management interface,
`eth0`, besides its lab LAN `eth1`, so `dc1` is a **multi-homed** machine, one with more than one network
interface, as many real DCs are.

The Samba wiki's fix, for any DC with several interfaces, is to name them at provision time: `interfaces`
lists what Samba uses, and `bind interfaces only` makes it listen only there (Samba wiki, Setting up Samba
as an AD DC). `lo` stays in the list: with `bind interfaces only` set and 127.0.0.1 left out, tools such as
`smbpasswd` that connect to the local machine fail (smb.conf(5)). `ad-reading-dns`, Part 5, shows what goes
wrong without it.

### Function levels and dbcheck

The **function level** of a domain and of a forest decides which AD features are available in it, and which
versions of Windows Server may run as its DCs (Microsoft Learn, functional levels).

Samba runs at the forest function level of Windows Server 2008 R2; Samba 4.19 and later can set a higher
level, but the Samba wiki calls that work in progress and not for production (Samba wiki, Setting up Samba
as an AD DC).

The level doesn't limit the workstations and member servers. Microsoft advises setting the level as high as
the environment supports, to use as many features as possible; its own matrix shows the cost, since at a
higher level older Windows Server versions can no longer be DCs ([Microsoft Learn, functional
levels](https://learn.microsoft.com/en-us/windows-server/identity/ad-ds/active-directory-functional-levels)).

`samba-tool dbcheck` checks the DC's local AD database for errors (samba-tool(8)). It reads every object
and reports how many it checked and how many errors it found. Run it after building a DC and before and
after any big change, so a problem is found while you still remember what changed.

## Part 1 — dc1 becomes a domain controller

### The idea

Before provisioning, `dc1` is a Debian machine with the Samba packages installed and nothing else: no
database, no domain, no DNS server. You remove any `smb.conf` the packages left, provision the domain with
its interfaces named, put Samba's Kerberos settings in place, and start the DC. Then you check from the
DC itself that it serves the domain on its LAN address and on loopback only.

```show
title: "dc1 before and after provisioning"
text: "Step through what appears on dc1 as you provision the domain and start samba-ad-dc."
simplifies: "Only the pieces this lab checks are shown. The provision log has many more lines, and dc1 also listens on ::1."
scene:
  type: table
  from: "ad-domain-provision, Samba 4.22.11 on dc1: provision, smb.conf, domain info, ss -ltnp"
tables:
  "dc1":
    columns: [piece, state]
    rows:
      - [/etc/samba/smb.conf, "none (removed)"]
      - [/var/lib/samba/private, empty]
      - [samba-ad-dc, not running]
      - [DNS on ws1's query, "connection refused"]
simulate:
  - caption: "Before: no domain database, no DC service. ws1 asks dc1 for an SRV record and is refused: nothing listens on port 53."
    mark: {"dc1": {"DNS on ws1's query": bad}}
  - caption: "samba-tool domain provision makes the forest ad.harbor.test: the database with the schema, the users and computers containers, the DNS zones, and the administrator account with Harbor-Admin-2026."
    tables: {"dc1": {set: [[/var/lib/samba/private, "sam.ldb, krb5.conf, ..."], [/etc/samba/smb.conf, "DC for AD.HARBOR.TEST, lo eth1"]]}}
    mark: {"dc1": {/var/lib/samba/private: ok}}
  - caption: "You copy Samba's krb5.conf to /etc/krb5.conf and start samba-ad-dc. One service opens DNS, Kerberos, LDAP, the GC and SMB."
    tables: {"dc1": {set: [[samba-ad-dc, "running: 53 88 389 636 3268 445"]]}}
    mark: {"dc1": {samba-ad-dc: ok}}
  - caption: "Because of bind interfaces only, every port is on 10.40.0.11 and loopback, none on the management interface."
    tables: {"dc1": {set: [[DNS on ws1's query, "answered by 10.40.0.11"]]}}
    mark: {"dc1": {"DNS on ws1's query": ok}}
  - caption: "Outcome: one machine is now the directory, the KDC and the name server for ad.harbor.test, on its LAN address only."
```

**Predict.** Provisioning writes a new `smb.conf`. Besides the lines you pass with `--option`, which of
the values you typed will you find in it, and under which setting names?

**Task 1.** On `dc1`, look at what is there first:

```bash on:dc1
ls /var/lib/samba/private
samba-tool --version
```

and from `ws1`, ask `dc1` for an SRV record:

```bash on:ws1
host -t SRV _ldap._tcp.ad.harbor.test 10.40.0.11
```

`host -t SRV <name> <server>` asks one DNS server, here `dc1`'s address, for the SRV records of a name.

Then, on `dc1`, provision the domain:

```bash on:dc1
rm -f /etc/samba/smb.conf
samba-tool domain provision --realm=AD.HARBOR.TEST --domain=HARBOR --server-role=dc \
  --dns-backend=SAMBA_INTERNAL --use-rfc2307 --host-ip=10.40.0.11 \
  --adminpass='Harbor-Admin-2026' \
  --option='interfaces = lo eth1' --option='bind interfaces only = yes'
```

- `rm -f /etc/samba/smb.conf`: the packaged file must go before you provision (Samba wiki, Setting up
  Samba as an AD DC). `-f` keeps `rm` quiet if there is none.
- The options are those of the table in Concepts. The single quotes keep the shell from splitting
  `interfaces = lo eth1` into three words, and from reading anything in the password.
- The lab passes the password on the command line so the run is repeatable. The Samba wiki's interactive
  mode, `samba-tool domain provision --use-rfc2307 --interactive`, asks for each value instead.

Then put the Kerberos settings in place and start the DC:

```bash on:dc1
cp /var/lib/samba/private/krb5.conf /etc/krb5.conf
systemctl unmask samba-ad-dc
systemctl enable --now samba-ad-dc
```

- Provisioning writes a `krb5.conf` for the domain and says where; copy it, and don't make a symbolic link
  to it (Samba wiki, Setting up Samba as an AD DC).
- `systemctl unmask` clears a mask on the unit, if it has one: a masked unit can't be started at all.
  `enable --now` starts it at once and at every boot. On a DC built from distribution packages, the Samba
  wiki also has you disable and mask `smbd`, `nmbd` and `winbind`, so nothing starts them beside `samba`
  (Samba wiki, Managing the Samba AD DC Service Using Systemd).

Give the DC a few seconds, then read back what it made:

```bash on:dc1
cat /etc/samba/smb.conf
samba-tool domain info 10.40.0.11
ss -ltnp | grep -E ':(53|88|389|445|636|3268) ' | sed 's/users:.*//'
```

- `samba-tool domain info <address>` asks the DC at that address about its domain (samba-tool(8)).
- `ss -ltnp` lists listening (`-l`) Transmission Control Protocol (TCP, `-t`) sockets with numeric ports (`-n`) and their programs
  (`-p`); `grep` keeps the AD ports and `sed` cuts the long program column.

On Windows Server, the same step is promoting a server with `Install-ADDSForest`, which creates a new forest
and installs the DNS Server service by default (Microsoft Learn, Install-ADDSForest).

### What happened

Before: `ls` printed nothing, the private folder is empty, and the version is the Debian package's:

```text
4.22.11-Debian-4.22.11+dfsg-0+deb13u2
```

`ws1` found nobody to ask:

```text
;; communications error to 10.40.0.11#53: connection refused
;; communications error to 10.40.0.11#53: connection refused
;; no servers could be reached
```

Provisioning prints a long log; its first line and its last lines (trimmed of their timestamps and
source-file names) are:

```text
WARNING: Using passwords on command line is insecure. Installing the setproctitle python module will hide these from shortly after program start.
...
Adding DomainDN: DC=ad,DC=harbor,DC=test
...
Creating DomainDnsZones and ForestDnsZones partitions
...
A Kerberos configuration suitable for Samba AD has been generated at /var/lib/samba/private/krb5.conf
Merge the contents of this file with your system krb5.conf or replace it with this one. Do not create a symlink!
...
Server Role:           active directory domain controller
Hostname:              dc1
NetBIOS Domain:        HARBOR
DNS Domain:            ad.harbor.test
DOMAIN SID:            S-1-5-21-964490280-2790409254-913326882
```

The warning is about the password on the command line, which other users can see in the process list for a
moment. `DC=ad,DC=harbor,DC=test` is the domain's name in the directory, one `DC=` part per DNS label
(`ad-primer`, Part 2).

The `DOMAIN SID` is the domain's Security Identifier (SID): every user and group made in it gets a SID that
is this one plus a relative identifier (RID) of its own (Microsoft Learn, Security identifiers). Your run
gets a different one.

The zones live in the directory, in two partitions, not in a zone file (`ad-reading-dns`, Part 1).

The `smb.conf` it wrote:

```text
# Global parameters
[global]
	bind interfaces only = Yes
	dns forwarder = 10.40.0.11
	interfaces = lo eth1
	netbios name = DC1
	realm = AD.HARBOR.TEST
	server role = active directory domain controller
	workgroup = HARBOR
	idmap_ldb:use rfc2307 = yes

[sysvol]
	path = /var/lib/samba/sysvol
	read only = No

[netlogon]
	path = /var/lib/samba/sysvol/ad.harbor.test/scripts
	read only = No
```

`--domain=HARBOR` became `workgroup`, `--use-rfc2307` the `idmap_ldb` line, and your two `--option` lines
are there as typed. `sysvol` and `netlogon` are the two shares every DC must have (`ad-primer`, Part 1).
`dns forwarder` names `dc1`'s own address, the one in its `/etc/resolv.conf`; `ad-domain-dns` comes back
to it.

```text
Forest           : ad.harbor.test
Domain           : ad.harbor.test
Netbios domain   : HARBOR
DC name          : dc1.ad.harbor.test
DC netbios name  : DC1
Server site      : Default-First-Site-Name
Client site      : Default-First-Site-Name
```

The forest and the domain have the same name: this is the forest's first, root domain. Every new forest has
one site, `Default-First-Site-Name` (Samba wiki, Active Directory Sites).

```text
LISTEN 0      10        10.40.0.11:3268       0.0.0.0:*    
LISTEN 0      10        10.40.0.11:636        0.0.0.0:*    
LISTEN 0      50        10.40.0.11:445        0.0.0.0:*    
LISTEN 0      10        10.40.0.11:389        0.0.0.0:*    
LISTEN 0      10        10.40.0.11:88         0.0.0.0:*    
LISTEN 0      10        10.40.0.11:53         0.0.0.0:*    
LISTEN 0      10         127.0.0.1:3268       0.0.0.0:*    
LISTEN 0      10         127.0.0.1:636        0.0.0.0:*    
LISTEN 0      10         127.0.0.1:88         0.0.0.0:*    
LISTEN 0      10         127.0.0.1:53         0.0.0.0:*    
LISTEN 0      10         127.0.0.1:389        0.0.0.0:*    
LISTEN 0      50         127.0.0.1:445        0.0.0.0:*    
LISTEN 0      10             [::1]:636           [::]:*    
LISTEN 0      50             [::1]:445           [::]:*    
LISTEN 0      10             [::1]:389           [::]:*    
LISTEN 0      10             [::1]:53            [::]:*    
LISTEN 0      10             [::1]:88            [::]:*    
LISTEN 0      10             [::1]:3268          [::]:*    
```

Every port is on `10.40.0.11`, `127.0.0.1` or `::1`; none is on `0.0.0.0`, which would mean every
address, management included. That is what `bind interfaces only` does, and what the check tests for
LDAP on port 389.

```quiz
question: "dc1 has a LAN interface and a management interface. Why name interfaces = lo eth1 when you provision?"
choices:
  - text: "So Samba listens only there and registers only the LAN address for dc1 in DNS, where members will look for it"
    correct: true
    why: "Without it Samba uses every broadcast-capable interface and registers each address (smb.conf(5); Samba wiki, Setting up Samba as an AD DC)."
  - text: "Because Samba can only use one interface besides loopback"
    why: "Samba uses every active interface unless told otherwise; that is the problem."
  - text: "To make provisioning faster"
    why: "Speed has nothing to do with it; it is about which addresses clients are given."
```

## Part 2 — The administrator's first ticket, found through DNS

### The idea

`ws1`'s `/etc/krb5.conf` names the realm `AD.HARBOR.TEST` and no KDC at all. Instead it says
`dns_lookup_kdc = true`. The Kerberos documentation of the Massachusetts Institute of Technology (MIT)
explains it: when no KDC is listed for a realm, the client asks DNS for the SRV records `_kerberos._udp`
and `_kerberos._tcp` under the realm's name (MIT Kerberos, krb5.conf). `dc1` published
them when you provisioned. So `kinit administrator` first asks `dc1`'s DNS where a KDC is, then runs the
Authentication Service (AS) exchange of `krb-primer` with the KDC on `dc1`. The administrator is a user
in the directory, and the KDC reads its keys from the same database (`ad-primer`, Part 1).

```show
title: "kinit administrator on ws1"
text: "Step through ws1 finding the KDC through DNS and getting the administrator's TGT."
simplifies: "The pre-authentication round and all ticket fields are left out; the timeline shows the real messages. ws1 may also ask for _kerberos._tcp."
scene:
  type: ladder
  from: "ad-domain-provision: krb5.conf, host -t SRV and klist on ws1; krb5.conf(5); RFC 2782"
  parties: [{ws1: "ws1 (kinit)"}, {dns: "dc1 (DNS)"}, {kdc: "dc1 (KDC)"}]
simulate:
  - caption: "krb5.conf names the realm AD.HARBOR.TEST but no KDC. With dns_lookup_kdc = true, kinit asks DNS for the realm's Kerberos SRV record."
    send: [{from: ws1, to: dns, label: "SRV? _kerberos._udp.AD.HARBOR.TEST"}]
  - caption: "dc1 answers from the zone it made at provisioning: priority 0, weight 100, port 88, target dc1."
    send: [{from: dns, to: ws1, label: "SRV 0 100 88 dc1.ad.harbor.test.",
            pdu: {proto: DNS answer, priority: "0", weight: "100", port: "88", target: "dc1.ad.harbor.test."}, new: [port, target]}]
  - caption: "An SRV answer gives a name; ws1 looks up its address."
    send: [{from: ws1, to: dns, label: "A? dc1.ad.harbor.test"}, {from: dns, to: ws1, label: "A 10.40.0.11"}]
  - caption: "kinit runs the AS exchange with the KDC on 10.40.0.11, port 88. A wrong password is refused here, by the KDC."
    send: [{from: ws1, to: kdc, label: "AS-REQ administrator"}, {from: kdc, to: ws1, label: "AS-REP: TGT krbtgt/AD.HARBOR.TEST"}]
    mark: {ws1: "TGT cached", kdc: "sam.ldb keys"}
  - caption: "Outcome: ws1 was never told where the DC is. DNS said so, which is why a client with the wrong name server can't sign in at all."
```

**Predict.** The realm is `AD.HARBOR.TEST`, in capitals, but the DNS zone is `ad.harbor.test`. Does the
SRV lookup still work, and why?

**Task 2.** On `ws1`, read the Kerberos settings, ask DNS what `kinit` will ask, and get the administrator's
ticket. At the prompt, type `Harbor-Admin-2026`:

```bash on:ws1
cat /etc/krb5.conf
host -t SRV _kerberos._udp.ad.harbor.test
kinit administrator
klist
```

- Without a server, `host` asks the name servers in `/etc/resolv.conf`; on `ws1` the first is `dc1`.
- `kinit administrator` gives no realm, so the default realm, `AD.HARBOR.TEST`, is added (Samba wiki,
  Setting up Samba as an AD DC). The ticket goes to root's cache, which `klist` reads.

Then see what a wrong password gets, in a scratch cache so the good ticket stays:

```bash on:ws1
kinit -c FILE:/tmp/w administrator
```

Type any wrong password. `-c FILE:/tmp/w` writes to another credential cache (MIT kinit docs).

To see the exchange itself, open the viewer's timelines: DNS shows the SRV and address lookups, and
Kerberos the AS exchange with `dc1` that follows them.

### What happened

```text
[libdefaults]
    default_realm = AD.HARBOR.TEST
    dns_lookup_kdc = true
    dns_lookup_realm = false
```

No `[realms]` section, no KDC address. The SRV answer, as `ws1` gets it once the domain is up:

```text
_kerberos._udp.ad.harbor.test has SRV record 0 100 88 dc1.ad.harbor.test.
```

DNS names don't depend on capitals (RFC 4343), so the lookup under `AD.HARBOR.TEST` finds the same record.
This works only because the realm is the DNS domain in capitals, as provisioning made it.

```text
Ticket cache: FILE:/tmp/krb5cc_0
Default principal: administrator@AD.HARBOR.TEST

Valid starting     Expires            Service principal
12/24/26 03:50:56  12/24/26 13:50:56  krbtgt/AD.HARBOR.TEST@AD.HARBOR.TEST
	renew until 12/25/26 03:50:56
```

The same shape as in `krb-tickets-realm`: root's cache (uid 0), the administrator's TGT from the realm's
`krbtgt`, valid ten hours. The wrong password:

```text
Password for administrator@AD.HARBOR.TEST: 
kinit: Password incorrect while getting initial credentials
```

The same message as from the MIT KDC: the KDC on `dc1` refused the proof made with the wrong key.

```quiz
question: "srv1's resolv.conf is changed to point only at ns1. What does kinit there say about the realm AD.HARBOR.TEST?"
choices:
  - text: "It can't find a KDC: ns1 has no zone ad.harbor.test, so there is no SRV record to read"
    correct: true
    why: "With dns_lookup_kdc and no KDC listed, the SRV record is the only way to the KDC, and only the DCs publish it (ad-reading-dns, Part 1)."
  - text: "It works, because kinit always tries port 88 on the default gateway"
    why: "kinit has no such fallback; it uses krb5.conf or DNS."
  - text: "It works, because the ticket from ws1 is shared"
    why: "Each machine has its own credential cache; nothing is shared."
```

## Part 3 — The domain's level, and its health

### The idea

A new domain is a good moment to write down two facts you will compare against later: the function level
it runs at, and a clean `dbcheck`. The level decides which features the domain offers and which DCs may
join it, which matters when `dc2` joins in `ad-domain-second-dc`. `dbcheck` reads every object in the local database; a count of
0 errors now means any error found later is new.

```show
title: "Reading the domain's level and health"
text: "Step through what samba-tool domain level show and samba-tool dbcheck report on dc1."
simplifies: "Only the summary lines are shown; dbcheck prints each problem it finds, and this run found none."
scene:
  type: table
  from: "ad-domain-provision, Samba 4.22.11 on dc1: samba-tool domain level show, samba-tool dbcheck"
tables:
  "ad.harbor.test":
    columns: [question, answer]
    rows:
      - [forest function level, "?"]
      - [domain function level, "?"]
      - [lowest level of a DC, "?"]
      - [dbcheck, "?"]
simulate:
  - caption: "samba-tool domain level show reads the levels from the directory. Samba runs at Windows Server 2008 R2, for the forest and the domain."
    tables: {"ad.harbor.test": {set: [[forest function level, "(Windows) 2008 R2"], [domain function level, "(Windows) 2008 R2"], [lowest level of a DC, "(Windows) 2008 R2"]]}}
    mark: {"ad.harbor.test": {forest function level: ok}}
  - caption: "The lowest function level of a DC is the level of the oldest DC in the domain. With only dc1, it is dc1's own."
    mark: {"ad.harbor.test": {lowest level of a DC: info}}
  - caption: "samba-tool dbcheck checks each object in the local database: 282 objects, 0 errors."
    tables: {"ad.harbor.test": {set: [[dbcheck, "282 objects, 0 errors"]]}}
    mark: {"ad.harbor.test": {dbcheck: ok}}
  - caption: "Outcome: a baseline. Later labs change the domain; dbcheck after each change shows whether they broke anything."
```

**Predict.** `dbcheck` on a domain just made should find nothing wrong. About how many objects do you
expect in a domain with one DC and only the built-in accounts?

**Task 3.** On `dc1`, read the levels and check the database:

```bash on:dc1
samba-tool domain level show
samba-tool dbcheck
```

- `domain level show` prints the domain and forest function levels; `domain level raise` would change
  them (samba-tool(8)). Don't raise them here.
- `dbcheck` without options only reads and reports. It can also repair, but read what it found first.

Write the answers into two files, as the check reads them:

```bash on:dc1
mkdir -p /root/answers
echo '<the forest function level, as printed>' > /root/answers/forest-level
echo '<the number of errors dbcheck found>' > /root/answers/dbcheck-errors
```

Replace the text between the quotes with what you read, for example the words after
`Forest function level:`.

### What happened

```text
Domain and forest function level for domain 'DC=ad,DC=harbor,DC=test'

Forest function level: (Windows) 2008 R2
Domain function level: (Windows) 2008 R2
Lowest function level of a DC: (Windows) 2008 R2
Checking 282 objects
Checked 282 objects (0 errors)
```

Windows Server 2008 R2, the level the Samba wiki gives. 282 objects is what provisioning made: the
containers, the built-in groups, `administrator`, `krbtgt`, `dc1`'s own computer account, and more. On
Windows Server, the levels are chosen at promotion with `-ForestMode` and `-DomainMode` (Microsoft Learn,
Install-ADDSForest).

```quiz
question: "A colleague wants to raise ad.harbor.test to a newer function level on Samba 4.22. What does the Samba wiki say?"
choices:
  - text: "Samba runs at the 2008 R2 level; setting a higher one is possible since 4.19 but is work in progress and not for production"
    correct: true
    why: "Samba wiki, Setting up Samba as an Active Directory Domain Controller."
  - text: "Raise it at once: a higher level is always more secure"
    why: "A level only allows features every DC supports; on Samba the higher levels are not yet for production."
  - text: "Function levels don't exist on Samba"
    why: "samba-tool domain level show prints them."
```

## Summary

- You provisioned the domain with one command. It made the directory database, the Kerberos realm, the DNS
  zones, the two file shares and Samba's configuration.
- The domain's names are chosen once: Samba can't rename the DNS zone and the realm later. A subdomain of a
  domain you own is usually the best choice.
- A DC with several interfaces must be told which to use, or it registers an address for each in DNS. You
  named loopback and the LAN, and checked that nothing listens on every address.
- One service on the DC runs the directory, Kerberos, DNS, policy shares and replication; its file-sharing
  and winbind parts must not be started by hand beside it.
- The workstation had no KDC address in its settings. It found the DC through SRV records, which works
  because the realm is the DNS domain name in capitals.
- You recorded the function level, Windows Server 2008 R2, and a database check with 0 errors, so that any
  error found later is new.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Provisioning | creating a new AD forest and its first domain on one machine | Provisioning: one command makes a forest |
| NetBIOS domain name | the domain's short name: one word, at most 15 characters, no dot | Provisioning: one command makes a forest |
| DNS back end | the DNS server that serves the AD zones; here, Samba's own | Provisioning: one command makes a forest |
| End point mapper | the service on port 135 that tells an RPC client where a service listens | One service, five jobs |
| Global catalog (GC) | the forest-wide index, on port 3268 | One service, five jobs |
| Multi-homed | having more than one network interface | A machine with several interfaces |
| Function level | decides which AD features are available and which Windows Server versions may be DCs | Function levels and dbcheck |
| Database check | reading every object in the DC's local database and counting the errors | Function levels and dbcheck |
| Domain SID | the identifier every user and group SID in the domain starts with | Part 1 — dc1 becomes a domain controller |

## Verify

```console
labctl check ad-domain-provision
```

## Security lens

- **Passwords off the command line.** `--adminpass` on the command line shows in the process list; the
  provision log warns about it. Outside a lab, use the interactive mode and let the tool ask.
- **Serve only the LAN.** A DC that listens on every interface offers the directory and the KDC to
  networks that were never meant for users. `interfaces` and `bind interfaces only` keep it to the LAN
  (Samba wiki, Setting up Samba as an AD DC).
- **The administrator account is for building.** It can change anything in the domain. After this series
  sets the domain up, day-to-day work uses separate, less powerful accounts (`ad-reading-secure-defaults`).
  When you are done on `ws1`, `kdestroy` removes the ticket from the cache.
- **Know your baseline.** A clean `dbcheck` and the level you started at make a later problem visible as
  a change.

## Further consideration

1. The provision log printed the domain's SID. Why does every user and group in the domain carry it as
   the start of their own SID, and what would happen to those SIDs if you provisioned the domain again?
2. `dns forwarder` in the new `smb.conf` names `dc1` itself. What will `dc1` do with a question for a name
   outside `ad.harbor.test`, such as `www.harbor.test`? `ad-domain-dns` tries it.
3. Harbor has one DC so far. What stops working for `ws1` if `dc1` is down: DNS, Kerberos, or both?
   `ad-domain-second-dc` adds `dc2` and stops `dc1` to find out.

## Reference

- [Samba wiki: Samba AD DC Port Usage](https://wiki.samba.org/index.php/Samba_AD_DC_Port_Usage):
  the ports a DC listens on, 135 (end point mapper) and 464 (kpasswd) among them
- [Samba wiki: Setting up Samba as an Active Directory Domain Controller](https://wiki.samba.org/index.php/Setting_up_Samba_as_an_Active_Directory_Domain_Controller):
  provisioning options, removing `smb.conf`, interactive mode, `interfaces` and `bind interfaces only`,
  `krb5.conf`, no renaming the realm, function level, testing with `host` and `kinit`
- [Samba wiki: Managing the Samba AD DC Service Using Systemd](https://wiki.samba.org/index.php/Managing_the_Samba_AD_DC_Service_Using_Systemd):
  one service starts `smbd` and `winbindd`; mask the distribution's `smbd`, `nmbd`, `winbind`
- [Samba wiki: Active Directory Naming FAQ](https://wiki.samba.org/index.php/Active_Directory_Naming_FAQ):
  the NetBIOS domain name, and why not `AD`; NetBIOS, WINS and DNS in Windows networking (Introduction)
- [Samba wiki: Active Directory Sites](https://wiki.samba.org/index.php/Active_Directory_Sites):
  `Default-First-Site-Name`
- [samba-tool(8)](https://www.samba.org/samba/docs/current/man-html/samba-tool.8.html): `domain info`,
  `domain level`, `dbcheck`
- [smb.conf(5)](https://www.samba.org/samba/docs/current/man-html/smb.conf.5.html): `interfaces`,
  `bind interfaces only`, `dns forwarder`
- [Microsoft Learn: Install-ADDSForest](https://learn.microsoft.com/en-us/powershell/module/addsdeployment/install-addsforest):
  creating a forest on Windows Server, `-DomainNetbiosName`, `-ForestMode`, `-DomainMode` (Introduction, Concepts)
- [Microsoft Learn: Active Directory Domain Services functional levels](https://learn.microsoft.com/en-us/windows-server/identity/ad-ds/active-directory-functional-levels)
- [Microsoft Learn: Security identifiers](https://learn.microsoft.com/en-us/windows-server/identity/ad-ds/manage/understand-security-identifiers):
  the domain SID in each account's SID
- [MIT Kerberos: krb5.conf](https://web.mit.edu/kerberos/krb5-latest/doc/admin/conf_files/krb5_conf.html):
  `default_realm`, `dns_lookup_kdc`
- [MIT Kerberos: kinit](https://web.mit.edu/kerberos/krb5-latest/doc/user/user_commands/kinit.html): `-c`
- [RFC 2782: DNS SRV records](https://www.rfc-editor.org/rfc/rfc2782.html)
- [RFC 2307: Using LDAP as a Network Information Service](https://www.rfc-editor.org/rfc/rfc2307.html)
- [RFC 4120: Kerberos V5](https://www.rfc-editor.org/rfc/rfc4120.html): §3.1, the AS exchange
- [RFC 4343: DNS case insensitivity](https://www.rfc-editor.org/rfc/rfc4343.html)
- [Microsoft Learn: Locating Active Directory Domain Controllers](https://learn.microsoft.com/en-us/windows-server/identity/ad-ds/manage/dc-locator):
  every domain's DNS and NetBIOS names, the 15-character NetBIOS limit
