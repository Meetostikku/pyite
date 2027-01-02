# A branch office: a second site

## Introduction

**What this lab is about.** `ad-primer` tells the story of Active Directory (AD) and explains, in its Part 4,
sites: how the directory knows which of its domain controllers (DCs) are near which clients. In this lab
Harbor's domain gets its second site.

**The problem it solves.** Harbor is opening a branch office. Its servers will sit behind a slower link, and they should sign in at the
DC in the branch, `dc2`, not across the link. AD does this with sites: each site is a set of subnets, each
DC belongs to one site, and a client asks for a DC in its own site first. "Why sites exist", in the
Concepts below, gives Microsoft's own reasons.

**Where this lab fits.** This is the tenth and last lab of the `ad-domain` series, in the module "Active
Directory on Samba", after `ad-domain-gpo`. It uses the site names in Domain Name System (DNS) records that
`ad-reading-dns` Part 3 describes. After it, `ad-troubleshooting` closes the module.

## Before you start

- `ad-primer`, Part 4: sites, the Active Directory (AD) name for a part of the network with fast links
  inside it, and replication between domain controllers (DC).
- `ad-domain-dns`: the Domain Name System (DNS) service records (SRV records) a client reads to find a DC.
- `ad-domain-second-dc`: `dc2`, and `samba-tool drs showrepl`, which shows what a DC replicates and with
  whom.

## Scenario

In the lab every node is still on one switch; the branch is a small subnet of the office's addresses,
`10.40.0.20/30`, the one `srv1` and `fs1` are in. You create the site and its subnet, tie it to the main
site with a site link, move `dc2` into it, and watch `srv1` find `dc2` first.

| Node | Address | Role today |
|---|---|---|
| `dc2` | `10.40.0.12` | moves to the Branch site |
| `dc1` | `10.40.0.11` | stays in `Default-First-Site-Name` |
| `srv1` | `10.40.0.21` | the Linux server inside the branch subnet |
| `ws1` | `10.40.0.31` | the admin workstation, outside it |
| `fs1`, `ns1`, `sw1` | | the file server (also in the subnet), the outside name server and the switch |

**Lab credentials** (lab-local test values): the domain `administrator` `Harbor-Admin-2026`.

> **What's real here.** Samba 4.22.11 from Debian 13's packages, and System Security Services Daemon (SSSD) on `srv1`. The branch's slow
> link is not simulated: what you see is how each side finds its site and its DC, not the time saved.

## Concepts for this lab

### Sites, subnets and site links

A **site** is an object under `CN=Sites` in the configuration partition. A **subnet object**, such as
`10.40.0.20/30`, names the site its addresses belong to.

When a client asks a DC for the domain's details, the DC works out the client's site from its address and
the subnets, and names it in its answer; the client then asks DNS for the DCs of that site,
`_ldap._tcp.SITE._sites` (Microsoft Learn, Locating Active Directory domain controllers). Each DC registers
those records for its own site (Samba wiki, Active Directory Sites).

A **site link** joins sites that replicate with each other. It has two settings (Microsoft Learn,
Determining the Cost; Determining the Interval):

- a **cost**, used when there are several ways between sites; the lower is preferred;
- an **interval**: replication across the link runs at most that often, every 180 minutes by default and
  every 15 at the least.

Every forest starts with one site, `Default-First-Site-Name`, and one link,
`DEFAULTIPSITELINK`.

**Why sites exist.** Microsoft defines a site as one or more subnets "with highly reliable and fast network
connections", and says site information lets administrators shape directory access and replication to make
good use of the physical network.

The two halves are treated differently: inside a site, the Knowledge Consistency Checker (KCC) joins
writable DCs in a ring that runs both ways, with shortcuts in large sites; between sites it builds spanning
trees, one connection between two sites for each partition ([Microsoft Learn, AD replication
concepts](https://learn.microsoft.com/en-us/windows-server/identity/ad-ds/get-started/replication/active-directory-replication-concepts)).
The link's cost and interval act on that second kind.

For clients the payoff is a nearby DC. A client that ended up with a DC outside its own site keeps it
for 15 minutes, then drops it from its cache and looks again for one in its site
([Microsoft Learn, DC locator](https://learn.microsoft.com/en-us/windows-server/identity/ad-ds/manage/dc-locator)). Part 3 shows srv1 being told its site.

### What samba-tool covers

`samba-tool sites` creates and lists sites and subnets (samba-tool(8)). It has no command for site links or
for moving a DC, and the Samba wiki says it "doesn't yet support all the features required to fully
administer Active Directory sites": it does that work in Windows' Active Directory Sites and Services, and
warns that a site made with `samba-tool` "will not be part of any site link" (Samba wiki, Active Directory
Sites).

With no Windows machine here, you make the same two changes Sites and Services would make, as Lightweight
Directory Access Protocol (LDAP) changes with `ldbmodify` and `ldbrename`.

## Part 1 — The Branch site, its subnet and its link

### The idea

Three objects: the site, the subnet that points at it, and the site's place on `DEFAULTIPSITELINK`. The
link's interval goes down to 15 minutes, the least allowed, so changes reach the branch soon.

```show
title: "Branch, its subnet and its site link"
text: "Step through creating the site and the subnet, and adding the site to DEFAULTIPSITELINK."
simplifies: "The site's own NTDS Site Settings object, made with it, is left out."
scene:
  type: table
  from: "ad-domain-sites, samba-tool sites create, sites subnet create and ldbmodify on dc2"
tables:
  "sites":
    columns: [object, state]
    rows:
      - [site Branch, none]
      - [subnet 10.40.0.20/30, none]
      - [DEFAULTIPSITELINK sites, Default-First-Site-Name]
      - [link interval, "180 minutes"]
simulate:
  - caption: "sites create Branch: a new site, with an empty Servers container. It is on no site link yet."
    tables: {"sites": {set: [[site Branch, "made, no link"]]}}
    mark: {"sites": {site Branch: warn}}
  - caption: "sites subnet create 10.40.0.20/30 Branch: addresses .20 to .23, srv1 and fs1 among them, belong to Branch."
    tables: {"sites": {set: [[subnet 10.40.0.20/30, "in Branch"]]}}
    mark: {"sites": {subnet 10.40.0.20/30: ok}}
  - caption: "ldbmodify adds Branch to the link's siteList, and sets replInterval to 15."
    tables: {"sites": {set: [[DEFAULTIPSITELINK sites, "both sites"], [link interval, "15 minutes"], [site Branch, "made, linked"]]}}
    mark: {"sites": {site Branch: ok}}
  - caption: "Outcome: two sites, one link between them. Every DC is still in the first site."
```

**Predict.** `srv1` is now in a subnet of Branch, and Branch has no DC. Where will `srv1` sign in?

**Task 1.** On `dc2`, as root, with an administrator ticket, create the site and the subnet, and put the
site on the link:

```bash on:dc2
export KRB5CCNAME=FILE:/tmp/admin-site
kinit administrator
H="-H ldap://dc2.ad.harbor.test --use-kerberos=required"
samba-tool sites create Branch $H
samba-tool sites subnet create 10.40.0.20/30 Branch $H
L="CN=DEFAULTIPSITELINK,CN=IP,CN=Inter-Site Transports,CN=Sites,CN=Configuration,DC=ad,DC=harbor,DC=test"
printf 'dn: %s\nchangetype: modify\nadd: siteList\nsiteList: CN=Branch,CN=Sites,CN=Configuration,DC=ad,DC=harbor,DC=test\n-\nreplace: replInterval\nreplInterval: 15\n' "$L" > /tmp/sitelink.ldif
ldbmodify $H /tmp/sitelink.ldif
samba-tool sites list $H
samba-tool sites subnet list Branch $H
ldbsearch $H -b "$L" -s base cost replInterval siteList
```

- `$H` holds the server and the Kerberos option, so each command doesn't repeat them.
- `sites create SITE`, `sites subnet create SUBNET SITE`, `sites list` and `sites subnet list SITE`
  (samba-tool(8)).
- In the LDAP Data Interchange Format (LDIF) file, `add: siteList` adds one value to the list and
  `replace: replInterval` sets the interval, in minutes (ldbmodify(1); Microsoft Learn, Determining the
  Interval).
- Keep this shell open for Task 2.

### What happened

```text
Default-First-Site-Name
Branch
10.40.0.20/30
dn: CN=DEFAULTIPSITELINK,CN=IP,CN=Inter-Site Transports,CN=Sites,CN=Configuration,DC=ad,DC=harbor,DC=test
cost: 100
siteList: CN=Default-First-Site-Name,CN=Sites,CN=Configuration,DC=ad,DC=harbor
 ,DC=test
siteList: CN=Branch,CN=Sites,CN=Configuration,DC=ad,DC=harbor,DC=test
replInterval: 15
```

The link's cost is the default, 100; with one link there is nothing to compare it with. Before the change
the link listed one site and said `replInterval: 180`. An LDIF line that starts with a space continues
the line before it (ldbsearch prints long values that way). `samba-tool sites view Branch` shows the
subnet from the site's side, as `siteObjectBL`, the back link the directory keeps for `siteObject`.

The answer to the Predict: already now, a DC tells `srv1` it is in Branch. `adcli info` on `srv1`, before
Task 1 and after it:

```text
domain-controller-site = Default-First-Site-Name
computer-site = Default-First-Site-Name
…
domain-controller-site = Default-First-Site-Name
computer-site = Branch
```

Branch has no DC yet, so `srv1` still signs in at a DC of the first site.

```quiz
question: "Harbor's branch later gets a second link to the main office, over a backup line. How would you make replication prefer the main line?"
choices:
  - text: "Give the backup line's site link a higher cost"
    correct: true
    why: "Between several ways, the lower total cost is preferred (Microsoft Learn, Determining the Cost)."
  - text: "Give the main line's link a longer interval"
    why: "The interval says how often replication runs over a link, not which link is used."
  - text: "Put both DCs in one site"
    why: "Then they replicate as one site and the branch's clients no longer prefer dc2."
```

## Part 2 — dc2 moves to the branch

### The idea

A DC's site is where its server object sits: `CN=DC2,CN=Servers,CN=SITE,CN=Sites,...`. Moving `dc2` is
one rename of that object, the change Sites and Services makes when you drag a server to another site.
Then `dc2` registers the DNS records of its new site with `samba_dnsupdate`, which Samba otherwise runs
every 10 minutes (Samba wiki, Active Directory Sites).

```show
title: "dc2 moves to Branch"
text: "Step through the rename of dc2's server object, the restart, and the site's DNS records."
simplifies: "The replication connections between the DCs are left out."
scene:
  type: table
  from: "ad-domain-sites, ldbrename, samba_dnsupdate and drs showrepl on dc2"
tables:
  "dc2":
    columns: [piece, state]
    rows:
      - [server object, "in Default-First-Site-Name"]
      - [showrepl header, "Default-First-Site-Name\\DC2"]
      - ["_ldap._tcp.Branch._sites", none]
simulate:
  - caption: "ldbrename moves CN=DC2 under CN=Servers,CN=Branch. Its NTDS Settings object moves with it."
    tables: {"dc2": {set: [[server object, "in Branch"]]}}
    mark: {"dc2": {server object: ok}}
  - caption: "Samba restarts on dc2 and reads its site again; showrepl names it Branch\\DC2, and its partner Default-First-Site-Name\\DC1."
    tables: {"dc2": {set: [[showrepl header, "Branch\\DC2"]]}}
  - caption: "samba_dnsupdate adds the Branch site's records: _ldap._tcp.Branch._sites lists dc2 only."
    tables: {"dc2": {set: [["_ldap._tcp.Branch._sites", dc2]]}}
    mark: {"dc2": {"_ldap._tcp.Branch._sites": ok}}
  - caption: "Outcome: one DC per site, one link between them."
```

**Predict.** After the move, which DCs will DNS list under `_ldap._tcp.Default-First-Site-Name._sites`?

**Task 2.** On `dc2`, in the shell from Task 1, rename the server object, restart Samba and register the
records:

```bash on:dc2
S=CN=Sites,CN=Configuration,DC=ad,DC=harbor,DC=test
ldbrename $H "CN=DC2,CN=Servers,CN=Default-First-Site-Name,$S" "CN=DC2,CN=Servers,CN=Branch,$S"
kdestroy
systemctl restart samba-ad-dc
samba_dnsupdate --verbose 2>&1 | grep -i branch
samba-tool drs showrepl
for s in Branch Default-First-Site-Name; do host -t SRV _ldap._tcp.$s._sites.ad.harbor.test 10.40.0.12; done
```

- `ldbrename URL OLD NEW` renames an object, here into another container (ldbrename(1)).
- `samba_dnsupdate --verbose` prints each record it checks and each update it sends (Samba wiki, Active
  Directory Sites).
- `host -t SRV NAME SERVER` asks that DNS server, here `dc2`, for the SRV records (host(1)).

### What happened

`showrepl` on `dc2`, cut to its first partition and its connection:

```text
Branch\DC2
DSA Options: 0x00000001
DSA object GUID: c093fe4b-9713-44b3-896c-d6e4c5076ceb
DSA invocationId: b2af7df0-0d54-465a-a4bd-4a95909f0d9c

==== INBOUND NEIGHBORS ====

CN=Configuration,DC=ad,DC=harbor,DC=test
	Default-First-Site-Name\DC1 via RPC
		DSA object GUID: eea38f92-6ac7-439a-b6a7-fb8eb7323994
		Last attempt @ Sat Dec 26 06:11:39 2026 UTC was successful
		0 consecutive failure(s).
…
==== KCC CONNECTION OBJECTS ====

Connection --
	Connection name: 4cad3986-2025-4ff5-9090-81662ecef55f
	Enabled        : TRUE
	Server DNS name : dc1.ad.harbor.test
	Server DN name  : CN=NTDS Settings,CN=DC1,CN=Servers,CN=Default-First-Site-Name,CN=Sites,CN=Configuration,DC=ad,DC=harbor,DC=test
		TransportType: RPC
		options: 0x00000001
Warning: No NC replicated for Connection!
```

Each side names the other with its site: `dc1`'s `showrepl` lists `Branch\DC2` as its partner.
Replication still works, every partition `successful`. The connection is the one the Knowledge Consistency Checker (KCC)
had built, and
names `dc1` by its server object, site included. The `Warning` line came on both DCs; replication
worked all the same.

DNS, asked at `dc2`:

```text
_ldap._tcp.Branch._sites.ad.harbor.test has SRV record 0 100 389 dc2.ad.harbor.test.
_ldap._tcp.Default-First-Site-Name._sites.ad.harbor.test has SRV record 0 100 389 dc1.ad.harbor.test.
```

For the Predict: `dc1` alone is left for the first site. `dc2`'s record moved to Branch, and `dc1`'s
came to `dc2` by replication in `ad-domain-operations`, Part 5.

```quiz
question: "dc1 and dc2 are now in different sites. What changes for their replication?"
choices:
  - text: "It runs across the site link, at most as often as its interval allows"
    correct: true
    why: "Between sites, replication follows the site link's schedule and interval (Microsoft Learn, Determining the Interval)."
  - text: "It stops until a second DC joins each site"
    why: "Sites on one link replicate with each other; one DC per site is enough."
  - text: "Nothing: sites only matter to clients"
    why: "Sites also shape replication: that is what the site link is for."
```

## Part 3 — srv1 finds its site

### The idea

`srv1` is at `10.40.0.21`, inside `10.40.0.20/30`. With `ad_enable_dns_sites`, on by default, SSSD
first finds its site and that site's DCs, and uses the domain-wide SRV records only if it finds no site;
the site can also be set by hand, with `ad_site` (sssd-ad(5)). So a restart of SSSD is all `srv1` needs. `adcli info` sends the
same kind of question and prints the answer (adcli(8)).

```show
title: "srv1 asks for its site"
text: "Step through srv1's question to a DC, the site in the answer, and the site's SRV lookup."
simplifies: "The question is a Connectionless LDAP (CLDAP) search on UDP port 389; its other fields are left out."
scene:
  type: ladder
  from: "ad-domain-sites, adcli info and the SSSD domain log on srv1"
  parties: [{srv1: "srv1 (SSSD, adcli)"}, {dc: "a DC"}, {dns: "DNS on the DCs"}]
simulate:
  - caption: "srv1 asks a DC for the domain's details, from 10.40.0.21."
    send: [{from: srv1, to: dc, label: "who am I, and where?"}]
  - caption: "The DC finds 10.40.0.21 in the subnet 10.40.0.20/30, and answers: client site Branch."
    send: [{from: dc, to: srv1, label: "client site: Branch"}]
  - caption: "srv1 asks DNS for _ldap._tcp.Branch._sites.ad.harbor.test: dc2 only."
    send: [{from: srv1, to: dns, label: "SRV _ldap._tcp.Branch._sites"}, {from: dns, to: srv1, label: "dc2"}]
  - caption: "Outcome: dc2 answers srv1 as its closest DC, the one in its own site."
    mark: {srv1: {text: "DC: dc2, closest", tone: ok}}
```

**Predict.** `ws1`, at `10.40.0.31`, is in no subnet object. Which site will a DC tell it?

**Task 3.** On `srv1`, restart SSSD, look up a user, and ask which site and DC it has:

```bash on:srv1
systemctl restart sssd
id alice@ad.harbor.test
adcli info ad.harbor.test
grep -E "Found site|_sites" /var/log/sssd/sssd_ad.harbor.test.log | tail -4
```

- `adcli info DOMAIN` finds the domain's DCs and prints what one of them answered (adcli(8)).
- SSSD's domain log shows the site search only at a higher `debug_level` (sssd.conf(5)); in the test run
  they came in the backtrace SSSD writes after an error, its lines marked `*` (`debug_backtrace_enabled`).

On `ws1`, outside the subnet, the same question:

```bash on:ws1
adcli info ad.harbor.test
```

### What happened

On `srv1`:

```text
[domain]
domain-name = ad.harbor.test
domain-short = HARBOR
domain-forest = ad.harbor.test
domain-controller = dc2.ad.harbor.test
domain-controller-site = Branch
domain-controller-flags = pdc gc ldap ds kdc timeserv closest writable good-timeserv full-secret
domain-controller-usable = yes
domain-controllers = dc2.ad.harbor.test dc1.ad.harbor.test
[computer]
computer-site = Branch
   *  (2026-12-26  6:15:58): [be[ad.harbor.test]] [ad_cldap_ping_dc_done] (0x0400): [RID#1] dc1.ad.harbor.test:389: found site (Branch) and forest (ad.harbor.test)
   *  (2026-12-26  6:15:58): [be[ad.harbor.test]] [ad_cldap_ping_done] (0x0400): [RID#1] Found site: Branch
   *  (2026-12-26  6:15:58): [be[ad.harbor.test]] [resolv_getsrv_send] (0x0100): [RID#1] Trying to resolve SRV record of '_ldap._tcp.Branch._sites.ad.harbor.test'
```

`closest` in the flags is the DC saying it is in the client's own site. SSSD asked `dc1` first, was told
Branch, and then looked up Branch's records. On `ws1`, `dc2` answered without `closest`, and said
`domain-controller-usable = maybe`: `ws1` is in no subnet, and no DC answered it as closest.

For the Predict: before Task 1, `srv1` was in no subnet either, and was told `Default-First-Site-Name` (Part
1).

```quiz
question: "On a Windows network, a branch has no DC of its own. What does a client there do?"
choices:
  - text: "Look for a DC in another site, by the cheapest site link"
    correct: true
    why: "Microsoft Learn: a client whose site has no DC for its domain contacts one over the site link with the lowest cost (Determining the Cost)."
  - text: "Move itself to the main site"
    why: "Its site follows from its address and the subnet objects; nothing on srv1 moves."
  - text: "Give up until dc2 returns"
    why: "The site orders the DCs a client tries; it doesn't stop it from using the others."
```

## Summary

- A site is a set of subnets with fast links between them. A DC works out a client's site from the client's
  address and the subnet objects, and tells it the site's name.
- Each DC registers service records for its own site, so a client can ask DNS for the DCs of one site.
- You created a site, a subnet that points at it, and its place on the site link, because a site made with
  Samba's tool is on no link.
- A DC's site is where its server object sits. You moved the second DC with one rename, and it then
  registered the records of its new site.
- The Linux server in the branch subnet was told its site and found the branch's DC. A machine in no subnet
  had no DC answer as the closest.
- Inside a site, DCs replicate in a ring. Between sites, replication follows the link's cost and interval.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Site | one or more subnets with reliable and fast connections, as an object in the configuration partition | Sites, subnets and site links |
| Subnet object | a range of addresses and the name of the site it belongs to | Sites, subnets and site links |
| Site link | an object that joins sites that replicate with each other | Sites, subnets and site links |
| Cost | the number that decides between several ways from site to site; the lower is preferred | Sites, subnets and site links |
| Replication interval | how often, at most, replication runs across a link; 180 minutes by default | Sites, subnets and site links |
| Knowledge Consistency Checker (KCC) | the process that builds the replication connections, in a ring inside a site | Sites, subnets and site links |
| Server object | the entry whose place in the directory decides a DC's site | Part 2 — dc2 moves to the branch |
| Closest flag | a DC's statement that it is in the client's own site | Part 3 — srv1 finds its site |

## Verify

```console
labctl check ad-domain-sites
```

## Security lens

- **Subnets decide where people sign in.** A wrong or missing subnet sends a branch's clients across the
  link, or to a DC you didn't mean. Keep the subnet list as current as the network's own address plan.
- **A branch DC is a full DC.** It holds every password hash of the domain. If the branch can't keep it
  physically safe, a read-only DC is the usual answer on Windows; check what your Samba version supports
  before you plan on one.
- **Direct edits need care.** The site link and the DC's move were LDAP changes with no `samba-tool`
  command behind them, which the Samba wiki advises against. Make such changes on a test domain first,
  and keep the LDIF files you used.

## Further consideration

1. `ws1` is in no subnet object. What would you add so that every client of the main office gets
   `Default-First-Site-Name` by name, and what happens to a subnet inside a larger one?
2. The link's interval is now 15 minutes. What does a password change made at `dc1` mean for a branch
   user signing in at `dc2` a minute later?
3. The branch's file server `fs1` is in the subnet too. Which of its daemons would you check to see which
   DC it uses?

## Reference

- [Samba wiki: Active Directory Sites](https://wiki.samba.org/index.php/Active_Directory_Sites):
  `samba-tool sites` is not enough to administer sites, a site made with it is on no site link, moving a
  DC in Sites and Services, `samba_dnsupdate --verbose`, the site's SRV records
- [samba-tool(8), Samba 4.22](https://www.samba.org/samba/docs/4.22/man-html/samba-tool.8.html):
  `sites create|list|subnet create|subnet list`, `drs showrepl`
- [Microsoft Learn: Locating Active Directory domain controllers](https://learn.microsoft.com/en-us/windows-server/identity/ad-ds/manage/dc-locator):
  the DC names the client's site from its subnet; the client looks up its site's DCs
- [Microsoft Learn: Determining the Cost](https://learn.microsoft.com/en-us/windows-server/identity/ad-ds/plan/determining-the-cost):
  lower cost favored; a client with no DC in its site uses the lowest-cost link
- [Microsoft Learn: Determining the Interval](https://learn.microsoft.com/en-us/windows-server/identity/ad-ds/plan/determining-the-interval):
  180 minutes by default, 15 at the least
- [sssd-ad(5)](https://manpages.debian.org/trixie/sssd-ad/sssd-ad.5.en.html): `ad_enable_dns_sites`, `ad_site`
- [sssd.conf(5)](https://manpages.debian.org/trixie/sssd-common/sssd.conf.5.en.html): `debug_level`, `debug_backtrace_enabled`
- [adcli(8)](https://manpages.debian.org/trixie/adcli/adcli.8.en.html): `info`
- [ldbmodify(1)](https://manpages.debian.org/trixie/ldb-tools/ldbmodify.1.en.html),
  [ldbrename(1)](https://manpages.debian.org/trixie/ldb-tools/ldbrename.1.en.html),
  [host(1)](https://manpages.debian.org/trixie/bind9-host/host.1.en.html)
- [Microsoft Learn: Active Directory Replication Concepts](https://learn.microsoft.com/en-us/windows-server/identity/ad-ds/get-started/replication/active-directory-replication-concepts):
  what a site is for, the KCC's ring inside a site and spanning trees between sites
