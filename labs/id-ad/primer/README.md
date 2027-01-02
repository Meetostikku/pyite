# Active Directory: one directory for a whole office

## Introduction

**The problem it solves.** In `id-ldap` Harbor Logistics got one directory, and in `id-kerberos` one realm. Look at what that took: a
Lightweight Directory Access Protocol (LDAP) server and its replica, a Key Distribution Center (KDC), a Domain Name System (DNS) server that both depend on, and the work
of keeping the three in step. Each new server had to be told where each of them was. Adding a user meant an
LDAP entry here and a Kerberos principal there.

**What Active Directory is.** Microsoft's **Active Directory (AD)** answers that with one product. Its directory service, Active
Directory Domain Services, keeps users, groups and computers in a hierarchical store, checks sign-ins and
controls access to the objects in it, and replicates every change to all **domain controllers (DCs)** of
the domain (Microsoft Learn, AD DS overview). Each DC is at once an LDAP server, a Kerberos KDC, usually a
DNS server, a replication partner of the other DCs, and the place computers fetch their policy from.

**Where it came from: from Windows NT to Active Directory.** Microsoft's page on the Flexible Single Master Operation (FSMO) roles still describes the move AD was part of:
upgrading Windows NT 4.0 domains, their clients and backup controllers, to Windows 2000. In Windows NT 3.51
and 4.0 one server, the primary domain controller (PDC), processed every update in a domain.

**Any DC takes changes.** AD lets any DC accept a change, even while it is cut off from the network ([Microsoft
Learn, FSMO
roles](https://learn.microsoft.com/en-us/troubleshoot/windows-server/active-directory/fsmo-roles)). This
design is called **multi-master**. Clients
changed how they found a DC too: the NT 4.0-compatible way asks the Windows Internet Name Service or
broadcasts on the local network, while discovery through DNS records needs DCs running Windows 2000 or later
(Microsoft Learn, DC locator).

**Samba.** Andrew Tridgell wrote the first version of Samba "in the first few days of 1992". It was called
smbserver until April 1994, when a letter from a company that held a trademark on that name led to the
rename ([Tridgell, "10 years of Samba!", 2002](https://www.samba.org/samba/docs/10years.html)). For most of
its life it could be a file server and an NT4-style domain controller. AD DC support came with Samba 4.0,
released in December 2012, and every later version keeps the NT4-style mode too ([Samba wiki,
FAQ](https://wiki.samba.org/index.php/FAQ)).

**Where it's used today.** AD is still being developed: Windows Server 2025 brought a new forest and domain
functional level, the first since the Windows Server 2016 level, which Windows Server 2019 and 2022 kept
([Microsoft Learn, functional
levels](https://learn.microsoft.com/en-us/windows-server/identity/ad-ds/active-directory-functional-levels)).
An organization can also tie its on-premises AD to Microsoft's cloud directory: Microsoft Entra Connect
synchronizes users, groups and password hashes from AD to Microsoft Entra ID, so people use one identity for
on-premises applications and for cloud services such as Microsoft 365 ([Microsoft Learn, What is Microsoft
Entra Connect?](https://learn.microsoft.com/en-us/entra/identity/hybrid/connect/whatis-azure-ad-connect)).
Samba's AD DC ships in Linux distributions' own packages; this module runs Samba 4.22 from Debian 13.

**Where this lesson fits.** This is the first lesson of the module "Active Directory on Samba", which comes
after the `id-ldap` and `id-kerberos` modules. It explains the ideas: what a DC runs, how a domain and a
forest are organized, replication, the FSMO roles, Group Policy, and how Samba fits. Two more readings
follow, `ad-reading-dns` and `ad-reading-secure-defaults`. Then the ten labs of the `ad-domain` series,
from `ad-domain-provision` to `ad-domain-sites`, build the domain, and `ad-troubleshooting` closes the module.

## Before you start

This module builds on lessons you have already done, and doesn't teach them again:

- `ldap-primer`: the identity map, a directory as a tree of entries, and the two questions "who are
  you?" and "what may you do?". You ran OpenLDAP by hand in `id-ldap`.
- `krb-primer` and `krb-reading-trust`: the Key Distribution Center (KDC), tickets, realms and principals,
  and trust between realms. You ran MIT Kerberos by hand in `id-kerberos`.
- `basics-dns`: names, records and the servers that answer for a zone.

Windows itself isn't run in PYITE. Where this lesson talks about Windows clients and Group Policy, it
explains what they do, so that you know what the domain you build is for; the labs use Linux and Samba.

## The big picture

**What multi-master costs.** Two DCs can accept conflicting changes, and one way AD settles conflicts is
"last writer wins", discarding the other DC's change. For a few kinds of change that rule isn't good enough,
and AD prevents the conflict instead of resolving it (Microsoft Learn, FSMO roles). Those are the Flexible Single Master
Operation (FSMO) roles of Part 5.

This module builds that with Samba, open-source software that runs as an AD domain controller. The realm
is `AD.HARBOR.TEST`, the DCs are `dc1` (10.40.0.11) and `dc2` (10.40.0.12), `srv1` (10.40.0.21) is a
Linux member server, and `ws1` (10.40.0.31) is the admin workstation.

```mermaid
flowchart LR
  ws1["ws1<br/>admin workstation"] -->|"DNS, Kerberos, LDAP"| dc1
  srv1["srv1<br/>Linux member, SSSD"] -->|"DNS, Kerberos, LDAP"| dc1
  subgraph AD["domain ad.harbor.test, realm AD.HARBOR.TEST"]
    dc1["dc1<br/>Samba AD DC"] <-->|replication| dc2["dc2<br/>Samba AD DC"]
  end
  srv1 -.->|"if dc1 is down"| dc2
```

```show
title: "Three servers by hand, or one domain controller"
text: "Step through adding Alice and letting her sign in on srv1, first the id-ldap and id-kerberos way, then the AD way."
simplifies: "Each step is cut to which server gets a change; the LDAP and Kerberos messages themselves are the ones you met in id-ldap and id-kerberos and are left out."
stage:
  nodes:
    ws1: {at: [60, 160], kind: host, label: "ws1 (admin)"}
    ldap1: {at: [380, 40], kind: server, label: "ldap1 (id-ldap)"}
    kdc1: {at: [380, 160], kind: server, label: "kdc1 (id-kerberos)"}
    ns1: {at: [380, 280], kind: server, label: "ns1 (DNS)"}
    dc1: {at: [720, 160], kind: server, label: "dc1 (AD DC)"}
  links:
    - ws1-ldap1
    - ws1-kdc1
    - ws1-ns1
    - ws1-dc1
tables:
  "to add alice and srv1":
    columns: [server, change]
    rows: []
simulate:
  - caption: "The by-hand way. An LDAP entry for alice on ldap1, with her account and groups."
    send:
      - {from: ws1, to: ldap1, label: "ldapadd alice", color: "#1c7ed6"}
    tables: {"to add alice and srv1": {set: [[ldap1, "alice's entry"]]}}
  - caption: "A principal for alice on kdc1, with its own password, and a host principal and keytab for srv1."
    send:
      - {from: ws1, to: kdc1, label: "addprinc alice, host/srv1", color: "#1c7ed6"}
    tables: {"to add alice and srv1": {set: [[kdc1, "alice@ and host/srv1 principals"]]}}
  - caption: "A name for srv1 in DNS on ns1, so clients build the right service principal. Three servers, three changes, kept in step by you."
    send:
      - {from: ws1, to: ns1, label: "A record for srv1", color: "#1c7ed6"}
    tables: {"to add alice and srv1": {set: [[ns1, "srv1's address record"]]}}
  - caption: "The AD way. One user object for alice on dc1 is her directory entry and her Kerberos principal at once. When srv1 joins, its computer object gets its keys, and srv1 registers its own DNS name."
    send:
      - {from: ws1, to: dc1, label: "add user alice", color: "#2b8a3e"}
    tables: {"to add alice and srv1": {del: [ldap1, kdc1, ns1], set: [[dc1, "one user object, one computer object"]]}}
  - caption: "Outcome: the same protocols, LDAP, Kerberos and DNS, now behind one service and one database. That is what AD adds: not new protocols, but one place for all of them."
```

## Concepts for this lesson

| Term | What it is |
|---|---|
| **domain controller (DC)** | a server that holds a full, writable copy of the domain's directory and answers LDAP, Kerberos and usually DNS for it; here `dc1` and `dc2` (Microsoft Learn, AD DS overview) |
| **domain** | a partition of the directory, with its own users, computers and DCs; one domain is one Kerberos realm, here `ad.harbor.test`, realm `AD.HARBOR.TEST` (Microsoft Learn, logical model) |
| **forest** | one or more domains that share one schema, one configuration and one global catalog; the outer boundary of an AD (logical model) |
| **organizational unit (OU)** | a container inside a domain, used to apply Group Policy and to hand administration of its objects to others (logical model) |
| **trust** | an agreement that lets one domain accept sign-ins checked by another (Microsoft Learn, how trusts work) |
| **site** | one or more IP subnets with fast, reliable links between them; tells replication and clients which DCs are near (Microsoft Learn, replication concepts) |
| **FSMO role** | Flexible Single Master Operation: one of a few jobs only one DC does at a time, such as schema changes (Microsoft Learn, FSMO roles) |
| **Group Policy Object (GPO)** | a set of settings for computers and users, kept partly in the directory and partly as files in a share named `SYSVOL` on every DC (Microsoft Learn, Group Policy overview) |
| **member** | a computer joined to the domain that uses its services but provides none: `srv1` and, later, the file server `fs1` (Samba wiki, domain member) |
| **NetBIOS domain name** | the domain's short name, one word of at most 15 characters with no dot; here `HARBOR` (Samba wiki, setting up an AD DC) |

## Part 1 — Five services in one

A Samba DC is the four services you already know and one you don't, in one program:

1. **LDAP.** The directory, on ports 389 and 636 (LDAP over TLS). The Samba wiki says an AD DC supports only
   its own built-in LDAP server as the store: you can't put OpenLDAP behind it.
2. **Kerberos.** A KDC on port 88 issues tickets, exactly the Authentication Service (AS) and
   Ticket-Granting Service (TGS) exchanges of `krb-primer`. Its principals are the directory's own users and
   computers. Samba's default KDC is the Heimdal one included in Samba ([Samba
   wiki](https://wiki.samba.org/index.php/Setting_up_Samba_as_an_Active_Directory_Domain_Controller)).
3. **DNS.** Samba's internal DNS server or BIND with a Samba plug-in (`BIND9_DLZ`); the labs use the
   internal one. It publishes the service (SRV) records, which name the servers for a service; clients use
   them to find a DC, the subject of `ad-reading-dns`.
4. **Replication.** Every DC of a domain holds a full copy of its data, and any change is replicated to all
   of them (AD DS overview). Part 4 is about it.
5. **Policy.** Every DC has two shares, `sysvol` and `netlogon`, that "must exist on a DC" (Samba wiki);
   Group Policy files live in `sysvol` (Part 6). Shares are reached with the Server Message Block (SMB)
   protocol, on port 445.

Some of the DC's management, replication included, uses Remote Procedure Calls (RPC); their
endpoint mapper listens on port 135 and hands out further ports (Microsoft Learn, network ports).

```show
title: "What dc1 listens on"
text: "Step through the listening ports of dc1 after provisioning, one service at a time."
simplifies: "Only the lab address is shown; dc1 listens on the same ports on 127.0.0.1 and ::1. The output was sorted as text, so 53 comes after 445."
scene:
  type: terminal
  host: "root@dc1"
  prompt: "#"
  from: "id-ad trial T1, dc1, Samba 4.22.11 on Debian 13"
simulate:
  - caption: "After samba-tool domain provision, one service, samba-ad-dc, is running. This lists what it listens on."
    run:
      cmd: "ss -ltnp | grep -E ':(53|88|389|636|445|135) ' | awk '{print $4}' | sort -u"
      out: |
        10.40.0.11:135
        10.40.0.11:389
        10.40.0.11:445
        10.40.0.11:53
        10.40.0.11:636
        10.40.0.11:88
  - caption: "LDAP on 389, and LDAP over TLS on 636: the directory you queried with ldapsearch in id-ldap."
    run: {hl: {"10.40.0.11:389": ok, "10.40.0.11:636": ok}}
  - caption: "Kerberos on 88: the KDC of id-kerberos, now inside the DC."
    run: {hl: {"10.40.0.11:88": ok}}
  - caption: "DNS on 53: dc1 answers for the zone ad.harbor.test itself."
    run: {hl: {"10.40.0.11:53": ok}}
  - caption: "SMB on 445 for the sysvol and netlogon shares, and the RPC endpoint mapper on 135."
    run: {hl: {"10.40.0.11:445": info, "10.40.0.11:135": info}}
```

**Tickets that say what you may do.** `krb-primer` showed that a Kerberos ticket proves who you are and
leaves "what may you do?" to the server. MS-PAC, Microsoft's specification of what AD adds to a ticket,
states the gap plainly: Kerberos (RFC 4120) "does not provide authorization", so each kerberized application
manages its own, typically by name, and the protocol carries no group membership or logon policy.

RFC 4120 leaves a slot for extensions, the ticket's AuthorizationData field ([RFC 4120
§5.2.6](https://www.rfc-editor.org/rfc/rfc4120.html#section-5.2.6)) ([MS-PAC
1.3](https://learn.microsoft.com/en-us/openspecs/windows_protocols/ms-pac/54d570b1-fc54-4c54-8218-f770440ec334)).

An AD KDC fills that slot: its tickets carry a Privilege Attribute Certificate (PAC), a block of
authorization data with, among other things, the user's group memberships (Microsoft, MS-PAC). The KDC and
the directory are one database, so it can fill that in.

The reason MS-PAC gives is management: offices model broad decisions through groups, such as all engineers
who may use one printer, and "making group information consistently available to several services allows for
simpler management". The PAC is marked as data a receiver may ignore if it doesn't use it, so a plain
Kerberos service still accepts the ticket (MS-PAC 1.3).

<details class="deeper"><summary>Going deeper: what is inside the PAC, and why Linux members read it</summary>

The PAC is a list of buffers, each with a type number, a size and an offset. They are worth knowing because
two of them, the signatures, are what lets a member server trust the group list without asking a DC. The
table speaks of a SID, a security identifier: the unique value AD gives every user and group (Part 5). The
buffers that matter on Harbor are these (MS-PAC 2.4, PAC_INFO_BUFFER):

| Type | Buffer | What it holds |
|---|---|---|
| 1 | Logon information | the user's SID, the SIDs of the groups they belong to, and account data; every PAC MUST have one |
| 10 | Client name and ticket information | the client's name and the ticket's time, so the PAC can't be moved to another ticket |
| 12 | UPN and DNS information | the user's principal name and the domain's DNS name |
| 6 | Server checksum | a signature made with the key of the service the ticket is for |
| 7 | KDC checksum | a signature made with the KDC's own key, over the server checksum |
| 16, 19 | Ticket checksum, extended KDC checksum | two more KDC signatures, required in tickets from the TGS (MS-PAC 2.8) |
| 18 | Requestor SID | the SID of whoever asked for the ticket |

The two signatures are why a member can trust the group list. The service checks the server checksum
with its own key, the one in its keytab, so the PAC came from a KDC that knew that key. Buffers a
reader doesn't understand MUST be ignored, which is how new types were added without breaking old
clients (MS-PAC 2.4).

**Why SSSD cares.** The System Security Services Daemon (SSSD) signs domain users in on a Linux member (Part
7). When a user signs in to `srv1` with a Kerberos ticket, the ticket already lists their groups.
sssd.conf(5) says that while the PAC is valid, its data "can be used to determine the group memberships of a
user", and that a user is added to the groups whose SIDs SSSD knows. That saves LDAP searches for every
group of every user at sign-in.

For the AD provider, SSSD's default `pac_check` is
`check_upn, check_upn_allow_missing, check_upn_dns_info_ex`: it compares the PAC's name buffers with the
user it is signing in (sssd.conf(5), `pac_check`). Samba's winbind, on `fs1`, reads the same buffers for the
same reason.

</details>

```quiz
question: "srv1 receives alice's service ticket with a PAC that lists her in staff. Why can srv1 believe that list without asking dc1?"
choices:
  - text: "The PAC is signed with srv1's own key, from its keytab, so only a KDC that knows that key could have made it"
    correct: true
    why: "The server checksum in the PAC is made with the target service's key; srv1 checks it with the key in /etc/krb5.keytab."
  - text: "srv1 trusts anything that arrives on port 88"
    why: "Port 88 is where tickets are asked for; srv1 checks the ticket and the PAC with keys, not by port."
  - text: "The PAC is encrypted with alice's password, which srv1 knows"
    why: "srv1 never knows alice's password; it knows only its own keys."
```

The ticket lifetime changes too. In the lab trial, `kinit administrator` on ws1 got a ticket-granting ticket
(TGT) valid from 02:28:43 to 12:28:43, ten hours, which matches the default "Maximum lifetime for user
ticket" Microsoft gives for AD (Microsoft Learn, resetting the krbtgt password).

```quiz
question: "In id-kerberos you added each user to the KDC with kadmin. In the AD domain you add Alice once with samba-tool user add on dc1. Why does she have a Kerberos principal too?"
choices:
  - text: "The KDC on dc1 reads its principals from the same directory the user was added to"
    correct: true
    why: "A DC's KDC and its LDAP directory are one database: a user object is both the entry and the principal."
  - text: "samba-tool runs kadmin in the background on a separate KDC"
    why: "There is no separate KDC; the Kerberos service is part of the DC itself."
  - text: "She doesn't, until a keytab is made for her"
    why: "Keytabs are for services; a person's key is made from her password, which the user object holds."
```

## Part 2 — Inside one domain: names, partitions and OUs

An AD directory is an LDAP tree like the one in `id-ldap`, and its names read the same way. The domain
`ad.harbor.test` is the entry `DC=ad,DC=harbor,DC=test`, one Domain Component (DC) per label. dc2's
computer object, from the lab trial's join log, is `CN=DC2,OU=Domain Controllers,DC=ad,DC=harbor,DC=test`.

The tree isn't one block, though. It is cut into **partitions**, also called naming contexts, each
replicated on its own terms.

The point is who needs what. Every DC of the forest holds a full, writable copy of the schema and
configuration partitions, but a DC holds the domain partition of its own domain only. A **global catalog**
server adds a partial, read-only copy of every other domain, with every object but only the attributes most
used in searches, so that applications can search the forest without knowing which DC holds what ([Microsoft
Learn, AD replication
concepts](https://learn.microsoft.com/en-us/windows-server/identity/ad-ds/get-started/replication/active-directory-replication-concepts)).

Harbor has one domain, so the difference doesn't show in the lab, but it shows what the separate partitions
are for.

When dc2 joined in the trial, it copied them one by one: "base, config,
schema", then `DomainDnsZones` and `ForestDnsZones`. The **domain** partition holds this domain's users,
groups and computers. The **configuration** partition holds the forest's layout, sites and
replication included, and the **schema** the rules for which object classes and attributes exist
(AD DS overview). The forest shares one schema and one configuration (logical model).

```show
title: "The partitions of ad.harbor.test"
text: "Step through the directory tree a new DC copies, and the objects that appear when dc2 joins."
simplifies: "Only the entries named in the trial's join log are drawn; each partition holds many more, users and groups among them."
scene:
  type: tree
  from: "id-ad trial T1, samba-tool domain join on dc2, Samba 4.22.11"
  nodes:
    - {id: dom, label: "DC=ad,DC=harbor,DC=test"}
    - {id: dcou, parent: dom, label: "OU=Domain Controllers"}
    - {id: dc2obj, parent: dcou, label: "CN=DC2", hidden: true}
    - {id: conf, parent: dom, label: "CN=Configuration"}
    - {id: schema, parent: conf, label: "CN=Schema"}
    - {id: sites, parent: conf, label: "CN=Sites"}
    - {id: site, parent: sites, label: "Default-First-Site-Name"}
    - {id: servers, parent: site, label: "CN=Servers"}
    - {id: dc2srv, parent: servers, label: "CN=DC2", hidden: true}
    - {id: ntds, parent: dc2srv, label: "CN=NTDS Settings", hidden: true}
    - {id: ddz, parent: dom, label: "DC=DomainDnsZones"}
    - {id: fdz, parent: dom, label: "DC=ForestDnsZones"}
simulate:
  - caption: "The domain partition, DC=ad,DC=harbor,DC=test: this domain's users, groups, computers and OUs. Only DCs of this domain hold it."
    mark: {dom: {text: "domain partition", tone: info}}
  - caption: "The configuration partition and, inside its name, the schema. Both are forest-wide: every DC of every domain in the forest holds them."
    mark: {conf: {text: "forest-wide", tone: info}, schema: {text: "forest-wide", tone: info}}
  - caption: "Two partitions for DNS zones, one for the domain and one for the forest, which is how DNS records replicate between DCs."
    mark: {ddz: {text: "DNS zone data", tone: info}, fdz: {text: "DNS zone data", tone: info}}
  - caption: "dc2 joins. A computer object appears in OU=Domain Controllers, in the domain partition, with dc2's Kerberos principals on it."
    add: [dc2obj]
    mark: {dc2obj: {text: "account DC2$", tone: ok}}
  - caption: "And a server object in the configuration partition, under the only site, Default-First-Site-Name, with an NTDS Settings child: dc2 as a replication partner."
    add: [dc2srv, ntds]
    mark: {ntds: {text: "replicates", tone: ok}}
  - caption: "Outcome: the account dc2 signs in with lives in the domain partition; where dc2 sits and whom it replicates with lives in the forest's configuration."
```

**Organizational units.** Inside the domain partition you make your own containers, **OUs**. They are
for two things: applying Group Policy, and **delegation**: handing full or limited control over the
objects in one OU to a group of people, through the access control lists on the OU and its objects
(logical model). In `ad-domain-users-ous` you make OUs for staff and servers and let the help desk reset
passwords in one OU only. An OU is not a group: groups decide what people may use, OUs decide who
manages them and which policy applies.

Microsoft's advice is to design OUs around who administers what and how policy should apply, and to keep
users and computers in separate OUs where possible (Microsoft Learn, Group Policy overview).

```quiz
question: "The help desk should reset passwords for office staff, but not for administrators. What do you build?"
choices:
  - text: "An OU for staff accounts, with the right to reset passwords delegated to the help desk group on that OU"
    correct: true
    why: "Delegation is set on a container: the help desk gets the right over objects in the staff OU and nowhere else."
  - text: "A group named staff, and the help desk as its owner"
    why: "Group membership decides what members may use; it doesn't give anyone rights over the members' accounts."
  - text: "A second domain for administrators"
    why: "A domain is a much larger boundary than needed; an OU and delegation do this inside one domain."
```

### Groups: type, scope and nesting

A group in AD has two properties set when it is made. Its **type** is security or distribution: only
security groups are used to grant permissions; distribution groups are for mail lists (Microsoft Learn,
AD security groups). Its **scope** says who may be a member and where the group may be given rights.
There are three scopes:

- **Global**: members come from its own domain only, and it can be granted rights anywhere in the
  forest. It is the group for "people who do the same job": `staff`, `ops`.
- **Domain local**: members can come from any domain or trusted domain, but it can be granted rights
  only inside its own domain. It is the group for "may use this one resource".
- **Universal**: members come from any domain of the forest, and it can be granted rights anywhere in
  the forest or in trusting forests (AD security groups, group scope table).

Groups can be members of groups, which is **nesting**. The pattern Microsoft's own documentation calls
AGLP puts accounts in global groups that stand for jobs, puts those global groups in domain local groups
that stand for permissions, and grants the permission to the domain local group only (Microsoft,
MS-AUTHSOD, AGLP). When someone changes jobs, one membership changes and every permission follows.

`samba-tool group add` takes `--group-scope=Domain|Global|Universal` and `--group-type=Security|Distribution`.
Leave both out, as `ad-domain-users-ous` does, and Samba makes a global security group (Samba source,
`samba-tool group add`). `group addmembers` accepts groups as members as well as users and computers.

```show
title: "Which group goes where"
text: "Step through the three group scopes, then one permission built the AGLP way on Harbor."
simplifies: "fs-projects-rw is an example name; ad-domain-users-ous makes one such group, projects-rw, in its Part 5. Built-in groups with their own scope are left out."
scene:
  type: table
  from: "Microsoft Learn, AD security groups; Microsoft, MS-AUTHSOD; Samba source, group add"
tables:
  scopes:
    columns: [scope, members from, rights granted in, on Harbor]
    rows:
      - [Global, its own domain, "the forest, trusting domains", "staff, ops, helpdesk, ..."]
      - [Domain local, "any domain, trusted domains", its own domain only, "(example) fs-projects-rw"]
      - [Universal, any domain of the forest, "the forest, trusting forests", none]
simulate:
  - caption: "Global groups gather people from one domain who do the same job. ad-domain-users-ous makes four of them, with samba-tool's default scope, global."
    mark: {scopes: {Global: {on Harbor: ok}}}
  - caption: "A domain local group stands for one permission on one resource in this domain, such as writing a project share on fs1."
    mark: {scopes: {Domain local: {rights granted in: info}}}
  - caption: "AGLP: alice and bob go in staff (A to G); staff goes in fs-projects-rw (G to L); only fs-projects-rw gets the write permission (L to P)."
    mark: {scopes: {Global: {members from: ok}, Domain local: {members from: ok}}}
  - caption: "Universal groups matter only with several domains: their members are stored in the global catalog. A one-domain forest like Harbor has no need for them."
    mark: {scopes: {Universal: muted}}
  - caption: "Outcome: people go into job groups, job groups into permission groups, and permissions name only permission groups. A move between jobs is one membership change."
```

```quiz
question: "carol moves from the help desk to operations. Harbor built every permission the AGLP way. What do you change?"
choices:
  - text: "Her membership: out of helpdesk, into ops; the permissions follow from the groups"
    correct: true
    why: "Permissions are granted only to domain local groups that contain job groups, so a job change is one membership change."
  - text: "Every share and directory ACL that names carol"
    why: "With AGLP no ACL names a person; that is the point of the pattern."
  - text: "The scope of helpdesk, from global to universal"
    why: "Scope decides who may be a member and where the group may be used, not who is in it."
```

### An account's life: disabled, locked, expired

People join, go on leave, forget passwords and leave. AD records each of these on the user object, and a DC
checks them at every sign-in, whether the user comes with Kerberos or with NTLM, the older Windows sign-in
protocol. Three of them are easy to confuse:

| State | Who sets it | What it is | Commands (samba-tool(8)) |
|---|---|---|---|
| **Disabled** | an administrator | the `ACCOUNTDISABLE` flag (2) in `userAccountControl`, which for a typical user is 512, `NORMAL_ACCOUNT` (Microsoft Learn, UserAccountControl flags) | `user disable NAME`, `user enable NAME` |
| **Locked out** | the DC, after too many wrong passwords under a lockout policy; `ad-domain-users-ous` sets one for administrators: 5 wrong passwords, 30 minutes | a temporary refusal that ends by itself | `user unlock NAME` ends it early |
| **Expired** | an administrator, in advance, as for a contractor | a date after which the account stops working | `user setexpiry NAME --days=N`; `--noexpiry` removes it (Samba source, `user setexpiry`) |

Disabling is the right first step when someone leaves: their groups, security identifier (SID, Part 5) and
files stay, in case they are needed.

<details class="deeper"><summary>Going deeper: where each state is stored, and who keeps the count</summary>

- **`userAccountControl`** is a set of flags added together. A typical user is 512; disabled, it is 514 (512 +
  2). A member computer is 4096, `WORKSTATION_TRUST_ACCOUNT`, and a DC 532480, which is
  `SERVER_TRUST_ACCOUNT` (8192) plus `TRUSTED_FOR_DELEGATION` (524288). The same attribute holds
  `DONT_EXPIRE_PASSWORD` (65536), which is what the labs' `--max-pwd-age=0` makes unnecessary (Microsoft
  Learn, UserAccountControl flags).
- **Lockout is not a flag you set.** The table lists `LOCKOUT` (16), but Microsoft notes that since Windows
  Server 2003 it, and `PASSWORD_EXPIRED`, are reported in a computed attribute,
  `msDS-User-Account-Control-Computed`, worked out from the time of the lockout and the policy. That is why
  `user unlock` exists: you clear the lockout, not a bit.
- **The PDC emulator keeps the count, on Windows.** That is one DC with a special job (Part 5). Microsoft
  Learn (FSMO roles) says password changes are sent to the PDC emulator first, a wrong password at another
  DC is forwarded to it before the user is told, and account lockout is processed there. So a user who just
  changed their password on one DC isn't refused by another that hasn't heard yet. The Samba sources used
  here don't say whether Samba DCs forward failures the same way; on Harbor, keep the PDC emulator, dc1,
  reachable.
- **Disabling doesn't end sessions.** A ticket already issued stays valid until it expires, ten hours for a
  TGT here (Part 1). When someone must be stopped at once, disable the account and then end their sessions
  on the servers they use.

</details>

```show
title: "contractor dave, from first day to last"
text: "Step through one account's states, and what a sign-in gets in each."
simplifies: "dave is the lab's contractor; the dates and the lockout are examples, the commands and flag values are from the sources."
scene:
  type: table
  from: "samba-tool(8); Samba source (user setexpiry); Microsoft Learn: UserAccountControl flags"
tables:
  dave:
    columns: [state, set by, kinit dave]
    rows:
      - [created, samba-tool user create, works]
simulate:
  - caption: "dave is created for a three-month contract. userAccountControl is 512, a normal account, and his password works."
    mark: {dave: {created: ok}}
  - caption: "samba-tool user setexpiry dave --days=90: the account is set to stop on day 90 without anyone having to remember."
    tables: {dave: {set: [[expires in 90 days, samba-tool user setexpiry, "works until then"]]}}
  - caption: "dave types a wrong password too many times on an account covered by a lockout policy. The DC locks it for the policy's duration; samba-tool user unlock dave ends it early."
    tables: {dave: {set: [[locked out, the DC, refused]]}}
    mark: {dave: {locked out: warn}}
  - caption: "dave's contract ends early. samba-tool user disable dave sets ACCOUNTDISABLE: userAccountControl becomes 514. His groups and files stay."
    tables: {dave: {set: [[disabled, samba-tool user disable, refused]]}}
    mark: {dave: {disabled: bad}}
  - caption: "Outcome: disabled is an administrator's choice, locked out is the DC's, and expired was decided in advance. Each refuses a sign-in; only deletion loses the account's groups and SID."
```

```quiz
question: "A user calls: their password is right but sign-in fails, and nobody disabled the account. Which state do you check first, and with which command do you clear it?"
choices:
  - text: "Locked out, after wrong passwords from somewhere; samba-tool user unlock"
    correct: true
    why: "A lockout is set by the DC, not by an administrator, and ends early with user unlock. An old password saved on a phone or a script is a common cause of the wrong passwords."
  - text: "Disabled; samba-tool user enable"
    why: "Nobody disabled it, so the flag isn't set; enabling changes nothing."
  - text: "Expired; delete the user and create them again"
    why: "An expiry date is changed with setexpiry. Deleting the user loses their SID, so their groups and file permissions would be gone."
```

## Part 3 — Domains, forests and trusts

A **domain** is a partition of the forest, and a unit of identity: a user is created once in a domain
and can sign in on any computer joined to the forest. Its DCs keep the accounts and passwords, check
sign-ins, and add group memberships to what they hand out (logical model). Each domain is a Kerberos
realm named after it in capitals, as in `krb-primer`.

Several domains can be grouped. A child such as `branch.ad.harbor.test` (an example name) under
`ad.harbor.test` forms a **tree**: one continuous DNS name space. A **forest** is one or more domains
sharing a schema, a configuration and a **global catalog**, a forest-wide index that holds every object
of every domain but only some of their attributes, so searches can cross domains (logical model,
replication concepts). Global catalog searches use ports 3268 and, over TLS, 3269 (network ports).

The lab is the smallest possible case: one forest, one domain, `ad.harbor.test`.

**Trusts.** Domains in the same forest trust each other automatically, both ways and transitively: when
a child domain is created, a two-way transitive trust with its parent comes with it, and through those
trusts anyone in the forest can be checked by any domain in it (logical model; how trusts work).

Between forests, an administrator makes a **forest trust**, only between the two forest root domains. It
can be one-way or two-way, and it doesn't extend to a third forest: if A trusts B and B trusts C, A doesn't
trust C (how trusts work). Under the hood, a trust is the cross-realm Kerberos of `krb-reading-trust`: the
two sides share a key, and a user's KDC hands out a referral ticket for the other domain.

Direction is easy to get backwards. In a one-way trust the **trusting** domain accepts sign-ins checked
by the **trusted** one, so the trusted domain's users reach the trusting domain's resources, not the
other way round (how trusts work). Samba supports external trusts between domains and forest trusts
between root domains, with limits the Security lens comes back to (Samba wiki, AD trusts).

```show
title: "Who may reach whom"
text: "Step through a forest that grows a child domain and then trusts a partner's forest one way."
simplifies: "branch.ad.harbor.test and partner.test are example names, not labs. Each arrow stands for a trust; the Kerberos referrals that use it are left out."
stage:
  nodes:
    harbor: {at: [400, 60], kind: server, label: "ad.harbor.test (root)"}
    branch: {at: [140, 260], kind: server, label: "branch.ad.harbor.test"}
    partner: {at: [700, 260], kind: server, label: "partner.test (forest)"}
  links:
    - harbor-branch
    - harbor-partner
tables:
  "can sign in to":
    columns: [user from, resources in]
    rows:
      - [ad.harbor.test, ad.harbor.test]
simulate:
  - caption: "The lab: one forest, one domain. Its users sign in to its own resources and nowhere else."
    ports: {harbor:partner: {text: no trust, tone: muted}}
  - caption: "A child domain is created under ad.harbor.test. A two-way, transitive trust with its parent comes with it, without anyone making it."
    ports: {harbor:branch: {text: two-way, tone: ok}, branch:harbor: {text: two-way, tone: ok}}
    tables: {"can sign in to": {set: [[ad.harbor.test, "ad.harbor.test, branch"], [branch.ad.harbor.test, "branch, ad.harbor.test"]]}}
  - caption: "partner.test makes a one-way forest trust: partner.test is the trusting side, ad.harbor.test the trusted one. Harbor's users may now reach partner resources."
    send:
      - {from: harbor, to: partner, label: "harbor user", color: "#2b8a3e"}
    ports: {partner:harbor: {text: trusts harbor, tone: ok}}
    tables: {"can sign in to": {set: [[ad.harbor.test, "ad.harbor.test, branch, partner.test"]]}}
  - caption: "A partner user tries a Harbor resource. The trust runs one way only, so ad.harbor.test refuses: it never agreed to trust partner.test."
    send:
      - {from: partner, to: harbor, label: "partner user", color: "#c92a2a", drop: "no trust this way"}
    ports: {harbor:partner: {text: refused, tone: bad}}
  - caption: "Outcome: trust follows the forest automatically inside it, and only where someone made it between forests, in the direction they chose."
```

```quiz
question: "partner.test trusts ad.harbor.test one way, and ad.harbor.test trusts a third forest, supplier.test, one way. Can partner.test's resources be reached by supplier.test's users?"
choices:
  - text: "No: partner.test trusts only ad.harbor.test, and a forest trust doesn't extend to a third forest"
    correct: true
    why: "Forest trusts are between exactly two forests; trust through a middle forest isn't implied."
  - text: "Yes: trusts are transitive"
    why: "Trusts between domains inside one forest are transitive; forest trusts don't carry over to a third forest."
  - text: "Only if supplier.test is a child domain of ad.harbor.test"
    why: "Then it would be in the same forest, and the question would be different; as written it is a separate forest."
```

```quiz
question: "Harbor's staff must open files on a partner's server, and nobody from the partner should reach Harbor. Who trusts whom, in a one-way trust?"
choices:
  - text: "partner.test trusts ad.harbor.test: the trusting side opens its resources to the trusted side's users"
    correct: true
    why: "In a one-way trust the trusting domain accepts sign-ins checked by the trusted one, so the trusted domain's users reach the trusting domain's resources."
  - text: "ad.harbor.test trusts partner.test, because Harbor's users are the ones going out"
    why: "That is the common mix-up: the trust is made by the side whose resources are opened, so the partner trusts Harbor."
  - text: "Both must trust each other, because files are copied both ways"
    why: "Opening a file needs only the server's side to accept the user's sign-in; a two-way trust would also let the partner into Harbor."
```

## Part 4 — Many DCs: replication and sites

In `id-ldap` only the provider took writes; a write on the consumer was refused. AD is **multi-master**: a
change can be made on any DC and replicates to the others (Microsoft Learn, FSMO roles). That is why dc2 can
create a user while dc1 is down.

Two DCs changing the same value before they replicate is settled by what Microsoft calls "last writer wins"
(FSMO roles). The full rule compares each change's stamp, in this order (Microsoft Learn, how the AD
replication model works):

1. the attribute's **version number**, raised by one at every original write;
2. the time of the write;
3. only for a tie, the identity of the DC that made it.

So a value changed twice on dc1 beats one changed once on dc2, even if dc2's change came a little later.

Replication follows **connection objects**, each one inbound to a DC from a source DC. A process on every
DC, the Knowledge Consistency Checker (KCC), creates them and adjusts them as DCs come and go; inside a
site the writable DCs form a two-way ring (replication concepts). With two DCs, the ring is just dc1 and
dc2 replicating from each other.

A **site** is a set of IP subnets with fast, reliable links. Each DC belongs to one site, chosen by its
IP address. Between sites, administrators draw **site links**, and DCs called bridgehead servers carry
the traffic over them (replication concepts). Clients use sites too: SSSD tries to find its own site
first and then the DCs in it, before falling back to any DC in DNS (sssd-ad(5)). The lab has one
site, `Default-First-Site-Name`, the name the trial's join log shows.

```show
title: "A change on dc1, and a day without dc1"
text: "Step through a new user replicating from dc1 to dc2, then sign-ins carrying on while dc1 is stopped."
simplifies: "Replication is drawn as one message; it really pulls changes over RPC on a schedule the KCC sets. The user name is the trial's test user."
stage:
  nodes:
    dc1: {at: [260, 60], kind: server, label: "dc1 (10.40.0.11)"}
    dc2: {at: [580, 60], kind: server, label: "dc2 (10.40.0.12)"}
    ws1: {at: [260, 280], kind: host, label: "ws1 (admin)"}
    srv1: {at: [580, 280], kind: host, label: "srv1 (member)"}
  links:
    - dc1-dc2
    - ws1-dc1
    - ws1-dc2
    - srv1-dc1
    - srv1-dc2
tables:
  "trialuser exists on":
    columns: [DC, state]
    rows: []
simulate:
  - caption: "A user is added on dc1 with samba-tool. It is in dc1's copy of the domain partition, and nowhere else yet."
    tables: {"trialuser exists on": {set: [[dc1, "added here"]]}}
  - caption: "dc2 replicates the change from dc1. In the trial, a check on dc2 found the user moments later, and samba-tool drs showrepl --summary on dc1 said [ALL GOOD]."
    send:
      - {from: dc1, to: dc2, label: "replication", color: "#2b8a3e"}
    tables: {"trialuser exists on": {set: [[dc2, "replicated"]]}}
  - caption: "dc1 is stopped. Its links go quiet."
    ports: {dc1:ws1: {text: down, tone: bad}, dc1:srv1: {text: down, tone: bad}}
  - caption: "kinit administrator on ws1 still gets a TGT: DNS lists both DCs, and dc2 answers."
    send:
      - {from: ws1, to: dc2, label: "AS: kinit", color: "#1c7ed6"}
      - {from: dc2, to: ws1, label: TGT, color: "#2b8a3e", at: 0.8}
    ports: {dc2:ws1: {text: answers, tone: ok}}
  - caption: "Outcome: every DC is a full, writable copy. One DC going down costs nothing but capacity, as long as clients can find the other."
```

```quiz
question: "Bob changes Alice's phone number on dc1, and Carol changes it on dc2 a second later, before they replicate. What does the domain end up with?"
choices:
  - text: "Carol's number, on both DCs, once they replicate: the last writer wins"
    correct: true
    why: "Each made one change, so the version numbers are equal and the later time decides. Had Bob changed it twice, his higher version would win however late Carol was."
  - text: "Bob's number: dc1 is the main DC"
    why: "There is no main DC for ordinary changes; any DC accepts them."
  - text: "Both numbers, because each DC keeps its own"
    why: "Replication makes the copies agree; the DCs don't keep different values for long."
```

**More than one site.** The lab has one site until `ad-domain-sites` adds a second, for a branch office.
An administrator creates each site and assigns it **subnets**, such as 10.40.0.0/24; a computer belongs to
the site whose subnet holds its address.

Site links join sites, each with a **cost**; the KCC picks the least expensive route, and costs add up along
a path through other sites. Inside a site the KCC links the writable DCs in a ring; between sites it makes
one connection per partition between bridgehead servers, and each connection carries a replication schedule
(replication concepts).

So a
branch DC can be a while behind head office, and `ad-reading-dns` Part 3 gives the defaults. `samba-tool sites create NAME` and `samba-tool sites subnet create SUBNET
SITE` make the objects (samba-tool(8)).

<details class="deeper"><summary>Going deeper: how a DC knows what to send, USNs and the two vectors</summary>

Replication doesn't compare clocks to find what changed. Each DC keeps a local 64-bit counter, the **update
sequence number (USN)**, raised at every write it commits; the current value is `highestCommittedUsn` on the
DC's root DSE, the entry with an empty name in which an LDAP server describes itself. An object carries
`uSNCreated` and `uSNChanged`, in the USN of the DC that holds the copy. Because the counter is local, it
never runs backward (Microsoft Learn, how the AD replication model works).

When dc2 asks dc1 for changes, it sends two things:

- **The high-watermark**: the highest `uSNChanged` it has already received from dc1 for this partition.
  dc1 sends only objects whose `uSNChanged` is above it. That is "what's new from you since last time".
- **The up-to-dateness vector**: for every DC that ever made an original write, the highest of that
  DC's USNs dc2 already holds, however it got them. dc1 leaves out changes dc2 already has from a third
  DC. This is **propagation dampening**: with several paths between DCs, a change still arrives once.

Each DC is named in these vectors by its **invocationId**, a globally unique identifier (GUID) for its copy
of the database; it is the "originating DC" in the conflict stamp above. The per-attribute stamps (version,
time, invocationId, and the USN at the origin) are kept in `replPropertyMetaData` on every object.

With two DCs the vectors look trivial, but they are what `samba-tool drs showrepl` reads when it lists
each partition and the last successful replication from each neighbor.

</details>

```quiz
question: "A branch office is its own site, joined to the head office by a site link that replicates every few hours. Bob resets a branch user's password on a head-office DC. Why might the user's first sign-in at the branch still fail?"
choices:
  - text: "The branch DC may not have the new password yet: between sites, changes wait for the replication schedule"
    correct: true
    why: "Connections between sites follow the site link's schedule and interval, so a branch DC can be behind the DC where the change was made."
  - text: "Passwords never replicate between sites"
    why: "Every change in the domain partition replicates to every DC of the domain, branch DCs included; only the timing differs."
  - text: "The branch DC rejects changes made in another site"
    why: "Multi-master replication accepts changes from any DC of the domain."
```

## Part 5 — FSMO roles: the few jobs only one DC does

Some changes would be dangerous to make in two places at once, such as two DCs editing the schema. For
these, AD keeps one DC in charge, a **Flexible Single Master Operation (FSMO)** role, also called an
operations master. "Flexible" because the role can move to another DC (FSMO roles). Windows has five;
Samba's wiki lists two more, for the DNS partitions of Part 2 (Samba wiki, FSMO roles).

**Why keep single masters in a multi-master directory?** Microsoft's answer: one way AD handles conflicting
updates is "last writer wins", and the other DC's change is discarded, but some conflicts are "too difficult
to resolve" that way, so for those "it's best to prevent the conflict from occurring rather than to try to
resolve it after the fact" ([Microsoft Learn, FSMO
roles](https://learn.microsoft.com/en-us/troubleshoot/windows-server/active-directory/fsmo-roles)).

The same page traces the idea to Windows NT 3.51 and 4.0, where the PDC processed all updates of a domain.
AD kept that single-master model for a few jobs, split it into several roles, and made each role movable to
any DC. The cost is that a role's job waits while its holder is gone, which the table below shows.

Each DC creates users and groups with a **security identifier (SID)**: the domain's SID plus a **relative ID
(RID)** unique in the domain. To keep RIDs unique, the RID master hands each DC a pool of them (FSMO roles).

The **PDC emulator**, named after the primary domain controller of Windows NT, gets password changes first
and handles account lockout, and the one in the forest root is the forest's time source for Kerberos (FSMO
roles).

<details class="deeper"><summary>Going deeper: why it is called the PDC emulator</summary>

The name is literal: during an upgrade it does everything a Windows NT 4.0 PDC
did for NT 4.0 clients and backup domain controllers, a part of the job that ends once every machine runs
Windows 2000 or later (FSMO roles).

</details>

All roles go to the first DC of a forest or domain (Microsoft Learn, operations master placement), so in
the lab dc1 holds them until someone moves them.

```show
title: "The FSMO roles of ad.harbor.test"
text: "Step through the roles, who holds them in the lab, and what stops when their holder is gone."
simplifies: "The two DNS roles are Samba's wiki names; the effects listed are the ones the sources give, not every one."
scene:
  type: table
  from: "Microsoft Learn: FSMO roles, operations master placement; Samba wiki: FSMO roles"
tables:
  roles:
    columns: [role, one per, only it, holder]
    rows:
      - [Schema master, forest, changes the schema, dc1]
      - [Domain naming master, forest, adds or removes domains, dc1]
      - [RID master, domain, hands out RID pools, dc1]
      - [PDC emulator, domain, "password changes, lockout, time", dc1]
      - [Infrastructure master, domain, fixes cross-domain links, dc1]
      - [DomainDnsZones master, domain, the domain DNS partition, dc1]
      - [ForestDnsZones master, forest, the forest DNS partition, dc1]
simulate:
  - caption: "dc1 was the first DC of the forest and of the domain, so it was given every role. dc2 joined later and holds none."
    mark: {roles: {Schema master: {holder: info}, RID master: {holder: info}, PDC emulator: {holder: info}}}
  - caption: "Two of Windows' five are forest-wide: one schema master and one domain naming master for the whole forest. The other three exist once per domain."
    mark: {roles: {Schema master: {one per: warn}, Domain naming master: {one per: warn}}}
  - caption: "dc1 is down for a day. Sign-ins carry on through dc2, but schema changes stop, and once dc2's RID pool runs out it can't create new users or groups (Samba wiki)."
    mark: {roles: {Schema master: bad, RID master: bad}}
  - caption: "The PDC emulator matters most day to day: Kerberos depends on its time, so the Samba wiki says to keep it available if you can."
    mark: {roles: {PDC emulator: warn}}
  - caption: "Outcome: most of AD is multi-master, but a few jobs have one holder. Know where they are, and move them with samba-tool fsmo transfer while both DCs are up."
```

**Transfer, or seize.** `samba-tool fsmo show` lists the holders, and `samba-tool fsmo transfer` moves a
role while the old holder still works. Seizing, `samba-tool fsmo seize`, is for a DC that "will never
come back again", and the Samba wiki is firm that the old DC must then never be connected to the network
again (Samba wiki, transferring and seizing FSMO roles).

```quiz
question: "dc1 had a disk failure and is being rebuilt from scratch next week. Do you seize its roles on dc2 now?"
choices:
  - text: "Only if dc1, as it was, will never come back; a seized role's old holder must never rejoin the network"
    correct: true
    why: "A seizure is for a DC that is gone for good. If the old dc1 returned with its old view of the roles, two DCs could act on the same role."
  - text: "Yes, always: seizing is the normal way to move a role"
    why: "Transfer is the normal way, with both DCs working; seizing is the last resort."
  - text: "No, roles move to dc2 on their own when dc1 stops"
    why: "Roles move automatically only when a domain is created or a holder is demoted; otherwise an administrator moves them."
```

<details class="deeper"><summary>Going deeper: RID pools, and what happens when one runs out</summary>

Every user, group and computer a DC creates takes the next RID from that DC's own pool. Samba's RID
master hands out pools of 500: the Samba source allocates them with `alloc_size = 500` ("allocate 500
RIDs to this DC"), the same block size Microsoft gives for Windows DCs (Samba source, `ridalloc.c`;
Microsoft Learn, managing RID issuance). Each DC keeps two pools in its own RID Set object, the one it
takes RIDs from now and the next one, so the next pool is in hand before the current one runs out.

A user made on dc2 gets a RID from dc2's pool, a different block from dc1's, so RIDs are unique but not
in creation order across DCs. While the RID master is down, each DC carries on until its pools are
spent; then it can create nothing new that needs a SID.

The whole domain has room for about a billion RIDs, 2³⁰. Microsoft has seen domains run out after
scripts created accounts by mistake in bulk, or after many DCs were demoted, restored or cleaned up,
and a failed account creation still uses up a RID (managing RID issuance). On Windows, a DC's
pool is also discarded when the DC is restored from a backup or a snapshot (event 16654), so each
restore spends RIDs too.

</details>

`ad-domain-operations` practices the moves: a backup of the domain, every role transferred to dc2, and
the cleanup that follows when a DC is gone for good.

### Time: the PDC emulator's other job

Kerberos puts the time in every request so that a copied request can't be replayed later. A KDC refuses a
request whose time is too far from its own: 300 seconds by default in MIT Kerberos (krb5.conf(5),
`clockskew`), and 5 minutes in the Default Domain Policy of Windows (Microsoft Learn, maximum tolerance for
clock synchronization).

A member whose clock drifts six minutes can't sign in, however right the password. Replication between DCs
authenticates with Kerberos too, so Microsoft says it needs the DCs' clocks in step (Microsoft Learn, how
the AD replication model works).

AD therefore has a time hierarchy. Members take their time from a DC of their own domain, DCs from a
more authoritative DC, and at the top the PDC emulator of the forest root takes it from an external
source (Microsoft Learn, how the Windows Time service works). On Samba, the wiki puts it the same way:
"only the PDC emulator DC gets its time from external time servers", and it advises giving every DC the
same external servers so time survives the PDC emulator being down (Samba wiki, time synchronization).

**Signed time.** Windows members don't accept just any Network Time Protocol (NTP) answer from their DC: the
answer is signed with the session key that belongs to the member's computer account, and an unsigned or
wrongly signed one is rejected (how the Windows Time service works).

Samba doesn't answer NTP itself. A time daemon on the DC, ntpd or chrony, passes each request to Samba
through a socket, and Samba signs it; smb.conf(5) calls the directory `ntp signd socket directory`. Linux
members such as srv1 use ordinary NTP and don't need it.

In the lab, every node is a container on the same machine and reads the same system clock, so the labs
set up no time service. `adcli info` in `ad-domain-join-linux` still shows dc1 announcing itself as a
time server (`timeserv`, `good-timeserv` in its flags).

```show
title: "Where Harbor's clocks come from"
text: "Step through the time hierarchy of a production Harbor, then one member whose clock has drifted."
simplifies: "external NTP stands for whatever servers you choose. The labs run no time service: their containers share one clock."
stage:
  nodes:
    ext: {at: [400, 30], kind: server, label: "external NTP"}
    dc1: {at: [240, 150], kind: server, label: "dc1 (PDC emulator)"}
    dc2: {at: [560, 150], kind: server, label: "dc2"}
    srv1: {at: [160, 290], kind: host, label: "srv1 (Linux member)"}
    win1: {at: [400, 290], kind: host, label: "win1 (explained only)"}
    ws1: {at: [640, 290], kind: host, label: "ws1"}
  links:
    - ext-dc1
    - ext-dc2
    - dc1-dc2
    - dc1-srv1
    - dc1-win1
    - dc2-ws1
tables:
  "clock offsets":
    columns: [machine, takes time from, offset]
    rows: []
simulate:
  - caption: "At the top, the PDC emulator, dc1, takes its time from external NTP servers. The Samba wiki: only the PDC emulator does so."
    send:
      - {from: ext, to: dc1, label: NTP, color: "#1c7ed6"}
    tables: {"clock offsets": {set: [[dc1, external servers, "within ms"]]}}
  - caption: "dc2 follows the domain hierarchy; it is also given the same external servers, so it keeps time if dc1 is down."
    send:
      - {from: dc1, to: dc2, label: NTP, color: "#1c7ed6"}
    tables: {"clock offsets": {set: [[dc2, "dc1, or the external servers", "within ms"]]}}
  - caption: "A Windows member asks a DC and gets a signed answer: chrony or ntpd on the DC hands the request to Samba's ntp_signd socket, and Samba signs it with the member's account key."
    send:
      - {from: win1, to: dc1, label: "NTP request", color: "#1c7ed6"}
      - {from: dc1, to: win1, label: "signed reply", color: "#2b8a3e", at: 0.8}
    tables: {"clock offsets": {set: [[win1, "dc1, signed", "within ms"]]}}
  - caption: "srv1, a Linux member, uses plain NTP from a DC. Its time service was stopped for a week and its clock is now six minutes fast."
    tables: {"clock offsets": {set: [[srv1, "nothing (stopped)", "+6 min"]]}}
  - caption: "alice signs in on srv1. The KDC on dc1 compares srv1's time with its own, finds more than 300 seconds between them, and refuses: a clock skew error, though her password is right."
    send:
      - {from: srv1, to: dc1, label: "AS-REQ, time +6 min", color: "#c92a2a", drop: "clock skew too great"}
  - caption: "Outcome: one source at the top, every machine following it. Kerberos tolerates five minutes; past that, sign-ins and replication fail, so time is part of the domain, not an extra."
```

```quiz
question: "After a hypervisor move, every sign-in on one member fails with a clock skew error, while other members work. Where do you look first?"
choices:
  - text: "The member's clock and its time service: it has drifted more than five minutes from the DC"
    correct: true
    why: "The KDC refuses requests whose time is outside its tolerance, 300 seconds by default; other members working points at this one's clock."
  - text: "The PDC emulator's clock"
    why: "If the PDC emulator were wrong, the DCs would carry its time to every member, and they would agree with each other; only this member disagrees."
  - text: "The user's password"
    why: "A wrong password gives a different error; a clock skew error comes before the password matters."
```

<details class="deeper"><summary>Going deeper: setting up signed NTP on a Samba DC</summary>

The Samba wiki's time synchronization page describes three pieces (Samba wiki, time synchronization;
chrony.conf(5); smb.conf(5)):

1. **The socket directory.** Samba creates the `ntp_signd` socket in `ntp signd socket directory`,
   by default `${prefix}/var/lib/ntp_signd`; the wiki gives `/var/lib/samba/ntp_signd/` as an example of
   another build's path. The time daemon must
   be able to read it: the wiki sets the directory to group `ntp` (ntpd) or `_chrony` (chrony) with
   mode 750. If you choose another path in smb.conf, tell the time daemon too.
2. **The time daemon.** chrony takes `ntpsigndsocket /var/lib/samba/ntp_signd` and must be built with
   signed NTP support; ntpd takes the same `ntpsigndsocket` line plus `mssntp` on the `restrict` line
   that lets clients in. The wiki's DC example is `restrict default kod nomodify notrap nopeer limited
   mssntp`.
3. **Who may ask.** chrony.conf(5) warns that MS-SNTP requests are not authenticated: any client
   allowed to reach the server can get an answer signed with a trust account's password, so "access to
   the server should be carefully controlled". Allow NTP to the DCs from your own networks only.

Windows members use the NT5DS mode, the domain hierarchy, by default, and the wiki recommends keeping
it. Where the DC's daemon isn't set up for MS-SNTP, the wiki's fallback is to point Windows clients at
plain NTP instead.

</details>

## Part 6 — Group Policy, explained

**Group Policy** manages the settings of Windows computers and their users centrally: firewall rules,
power settings, software and security settings, and much more. Settings come in two halves,
**computer** settings that apply to the whole machine and **user** settings that apply to whoever signs
in (Microsoft Learn, Group Policy overview).

A **Group Policy Object (GPO)** has two parts. The **Group Policy container** is an object in the domain
partition, found with LDAP; the **Group Policy template** is a folder of files in `SYSVOL` on every DC. The
container's `gPCFileSysPath` attribute points at the template (Samba wiki, Group Policy). Windows DCs copy
both to every DC of the domain, by two different mechanisms: the container by directory replication, the
template by Distributed File System Replication, DFS-R (Microsoft Learn, define GPO storage). Samba DCs copy
only the container, which is the next section's warning.

**Two halves, two paths.** The Microsoft and Samba pages describe the split but don't say why it was
made. What follows from it is plain, though: two halves carried by two replication mechanisms can fall
out of step. A DC can then hold a container that points at a template folder it doesn't have, or has in
an older version.

A GPO does nothing until it is **linked** to a site, the domain or an OU. At startup a Windows computer
asks the directory which GPOs are linked to its site, its domain and each OU above it, and at sign-in
the same for the user; GPOs linked to a parent OU are inherited by the OUs below (Group Policy overview).
Programs on the client called client-side extensions then apply each kind of setting.

```show
title: "Where a GPO lives, and how a computer gets it"
text: "Step through a GPO being made, linked to an OU, and read by a Windows computer and by a Linux member."
simplifies: "win1 is drawn only to explain Group Policy: Windows isn't run in PYITE. Each lookup is one message; the GPO's name is an example."
stage:
  nodes:
    ws1: {at: [60, 60], kind: host, label: "ws1 (admin)"}
    dc1: {at: [400, 60], kind: server, label: "dc1 (LDAP + SYSVOL)"}
    dc2: {at: [740, 60], kind: server, label: "dc2 (LDAP + SYSVOL)"}
    win1: {at: [260, 280], kind: host, label: "win1 (explained only)"}
    srv1: {at: [560, 280], kind: host, label: "srv1 (Linux member)"}
  links:
    - ws1-dc1
    - dc1-dc2
    - win1-dc1
    - srv1-dc1
tables:
  "the GPO":
    columns: [part, where]
    rows: []
simulate:
  - caption: "An administrator creates a GPO, here with samba-tool gpo create. Two parts are written on dc1: an object in the directory, and a folder of files."
    send:
      - {from: ws1, to: dc1, label: "gpo create", color: "#1c7ed6"}
    tables: {"the GPO": {set: [[container, "LDAP, domain partition"], [template, "files in SYSVOL"]]}}
  - caption: "It is linked to an OU, with samba-tool gpo setlink. Only computers and users in that OU, or in OUs below it, get it."
    send:
      - {from: ws1, to: dc1, label: "gpo setlink", color: "#1c7ed6"}
    tables: {"the GPO": {set: [[link, "on the OU"]]}}
  - caption: "The container reaches dc2 with directory replication. The template doesn't: Samba doesn't replicate SYSVOL, so on dc2 the files are missing until an administrator copies them (Samba wiki)."
    send:
      - {from: dc1, to: dc2, label: "replication: container only", color: "#2b8a3e"}
    tables: {"the GPO": {set: [[on dc2, "container yes, SYSVOL files only if copied"]]}}
  - caption: "A Windows computer in that OU starts up. It asks LDAP which GPOs apply to its site, domain and OUs, then reads their files from SYSVOL over SMB, and its client-side extensions apply them."
    send:
      - {from: win1, to: dc1, label: "LDAP: my GPOs?", color: "#1c7ed6"}
      - {from: win1, to: dc1, label: "SMB: SYSVOL files", color: "#1c7ed6", at: 0.8}
  - caption: "A Linux member reads less. SSSD's AD provider can use GPO logon-right settings to decide who may sign in, and Samba's samba-gpupdate applies some other kinds of policy to Linux."
    send:
      - {from: srv1, to: dc1, label: "GPO logon rights", color: "#1c7ed6"}
  - caption: "Outcome: a GPO is a directory object plus files, applied by the client. The DC only stores and serves it; what gets applied depends on what the client understands."
```

### SYSVOL on Samba DCs

Windows DCs copy SYSVOL among themselves with DFS-R. Samba doesn't: the Samba wiki says it "doesn't support SysVol replication via DFS-R", nor the older File
Replication Service (Samba wiki, SysVol replication). A GPO made on dc1 is therefore half on dc2: its
container arrives with directory replication, its files don't. A client that happens to ask dc2 finds
the GPO listed in LDAP and its folder missing or out of date in SYSVOL.

The wiki's answer is to copy SYSVOL yourself: rsync from one DC to the others, a two-way sync with
Unison or osync (a scheduled job on each DC against each other DC), or robocopy from Samba to Windows
DCs.

Two more steps go with it. `idmap.ldb`, the DC's map from
SIDs to Unix IDs, is copied from the PDC emulator to every other DC, or "you can and will get different
IDs on each DC", and the files' owners would then differ. After a copy to a new DC, `samba-tool ntacl
sysvolreset` sets the folder's access control lists back to their defaults, and `samba-tool ntacl
sysvolcheck` reports any that differ (samba-tool(8)). Microsoft's tools save GPO changes on the PDC
emulator's DC by default (define GPO storage); with a one-way copy on Samba, do the same, and copy
outward from there. `ad-domain-second-dc` names the gap on dc2; it doesn't close it.

### Which GPOs apply, and in what order

A computer gets every GPO linked to its site, its domain and each OU above it, in that order, after its
own local policy. Each one can overwrite what an earlier one set, so the GPO closest to the object wins:
an OU's GPO beats the domain's, and a child OU's beats its parent's (Microsoft Learn, Group Policy
hierarchy). Three controls change that:

| Control | Set on | Effect |
|---|---|---|
| **Enforced** (once called No Override) | a link | lower containers can't override that GPO's settings (Microsoft Learn, overriding and blocking Group Policy) |
| **Block inheritance** | an OU | GPOs linked above it don't apply there; Enforced always wins over it (same page) |
| **Security filtering** | the GPO | it applies only to users and computers with both Read and Apply Group Policy on it; by default Authenticated Users have both, so a GPO applies to everyone in its scope (Microsoft Learn, filtering the scope of a GPO) |

`samba-tool gpo setlink CONTAINER GPO` links a GPO to a container, `gpo getlink CONTAINER` lists a
container's links, and `gpo setinheritance CONTAINER block|inherit` sets block inheritance on it
(samba-tool(8)).

```show
title: "Which password policy wins on OU=Servers"
text: "Step through three GPOs linked at different levels, and the setting a server in OU=Servers ends up with."
simplifies: "The GPO names and the setting are examples; the one GPO the labs link, in ad-domain-gpo, sets logon rights on OU=Servers. Each GPO is cut to one setting."
scene:
  type: table
  from: "Microsoft Learn: Group Policy hierarchy, overriding and blocking, filtering a GPO"
tables:
  gpos:
    columns: [order, linked to, GPO, sets screen lock, applies]
    rows:
      - [1, "local", "local policy", "none", "yes"]
      - [2, "site", "none linked", "-", "-"]
      - [3, "domain", "Harbor baseline", "15 min", "yes"]
      - [4, "OU=Servers", "Servers lock", "5 min", "yes"]
simulate:
  - caption: "Processing goes local, then site, then domain, then OU. No GPO is linked to the site here, so the domain's GPO comes next."
    mark: {gpos: {"1": {applies: info}, "3": {applies: info}}}
  - caption: "OU=Servers' own GPO comes last and overwrites the domain's: servers lock after 5 minutes. Closest to the computer wins."
    mark: {gpos: {"4": {sets screen lock: ok}}}
  - caption: "OU=Servers blocks inheritance. The domain's GPO no longer applies there; only the OU's own does."
    tables: {gpos: {set: [[3, "domain", "Harbor baseline", "15 min", "blocked"]]}}
    mark: {gpos: {"3": {applies: warn}}}
  - caption: "The domain's link is now Enforced. Enforced beats block inheritance, and lower GPOs can't override it: servers lock after 15 minutes."
    tables: {gpos: {set: [[3, "domain (enforced)", "Harbor baseline", "15 min", "yes, wins"]]}}
    mark: {gpos: {"3": {applies: ok}, "4": {sets screen lock: muted}}}
  - caption: "Outcome: order decides by default, nearest last; block inheritance cuts off the levels above; Enforced cuts through both. Security filtering then says which users and computers in scope take it at all."
```

```quiz
question: "The domain's GPO sets a 15-minute screen lock and is Enforced. OU=Servers blocks inheritance and links its own GPO with 5 minutes. What does a server in OU=Servers get?"
choices:
  - text: "15 minutes: Enforced always wins over block inheritance, and lower GPOs can't override an enforced one"
    correct: true
    why: "Microsoft's rule is that No Override, now called Enforced, takes precedence over Block inheritance."
  - text: "5 minutes: the GPO closest to the computer always wins"
    why: "That is the default order, but Enforced is the exception made for exactly this case."
  - text: "Nothing: block inheritance and Enforced cancel each other out"
    why: "They don't cancel; Enforced takes precedence."
```

<details class="deeper"><summary>Going deeper: the attributes behind a GPO and its links</summary>

- **The container** is a `groupPolicyContainer` object under `CN=Policies,CN=System` in the domain
  partition, named by a GUID in braces; the template folder in SYSVOL has the same GUID as its name.
  The Samba wiki's `samba-tool gpo listall` example shows the Default Domain Policy as
  `CN={31B2F340-016D-11D2-945F-00C04FB984F9},CN=Policies,CN=System,DC=example,DC=com`, with the path
  `\\example.com\sysvol\example.com\Policies\{31B2F340-...}`, the value of `gPCFileSysPath`
  (Samba wiki, Group Policy).
- **A link** isn't stored on the GPO but on the container it applies to. Sites, the domain object and
  OUs have a `gPLink` attribute, a single string that lists the GPOs linked there, each with a number
  of options (Microsoft Learn, gPLink attribute). `samba-tool gpo setlink` edits it; `gpo getlink`
  reads it back.
- **The Default Domain Policy** is where a domain's password and Kerberos policy live; Microsoft lists
  its Kerberos clock tolerance, 5 minutes, there (maximum tolerance for clock synchronization). On Samba
  DCs, the wiki notes, the Password and Kerberos settings are applied too.
- **Versions.** Each GPO has a version number, raised at every change, kept twice: in the container's
  `versionNumber` attribute and in a `GPT.ini` file in the template folder. A client remembers the
  version it last applied, and its extensions apply a GPO again only when the version has changed.
  When the container has reached a DC and the template hasn't, clients see two different versions and
  log a policy processing error (Microsoft Learn, define GPO storage). On Samba, where SYSVOL isn't
  copied for you, that mismatch is what an uncopied dc2 looks like.
- **Who may edit.** A GPO's own access control list says who may change it. Editing a GPO linked high up,
  such as the domain, changes every computer below, so that right is as strong as an admin group's.

</details>

### What a Linux member does with Group Policy

Windows clients apply hundreds of settings. Linux members apply only what their software understands:

| Tool | What it applies | Source |
|---|---|---|
| SSSD, with `access_provider = ad` | logon rights only. `sshd` and `cockpit` map to the remote interactive right; `login`, `su` and graphical logins to the interactive right. A GPO that denies the user, or allows only others, refuses the sign-in; with no GPO defining the right, everyone is let in. Security filtering is applied first. | sssd-ad(5), `ad_gpo_map_remote_interactive`, `ad_gpo_map_interactive` |
| `samba-gpupdate` | smb.conf settings, sudo rules, scripts, messages, PAM access, OpenSSH, firewalld, certificate auto-enrollment; on a winbind member with `apply group policies = yes`, now with `samba-gpupdate --force` | Samba wiki, Group Policy |

**Modes.** `ad_gpo_access_control` decides what SSSD does with those rules: `disabled`, `permissive`
(log what would be denied, let the user in) or `enforcing`, the default (sssd-ad(5)).
`ad-domain-join-linux` sets `permissive` and says why. This module explains Group Policy; it doesn't
build GPOs for Windows.

```quiz
question: "A GPO's files are in SYSVOL on dc1 and dc2, but no computer applies it. What is the likeliest reason?"
choices:
  - text: "It isn't linked to a site, the domain or an OU that contains those computers"
    correct: true
    why: "A GPO applies only through its links: clients ask which GPOs are linked to their site, domain and OUs."
  - text: "GPOs apply only to users, never to computers"
    why: "A GPO has computer settings and user settings; computer settings apply at startup."
  - text: "The files must also be copied to each client by hand"
    why: "Clients read the template from SYSVOL themselves, after finding the container in the directory."
```

## Part 7 — How Samba fits

Samba plays three parts in this module, and they are configured differently.

**Samba as an AD DC** (`dc1`, `dc2`). `samba-tool domain provision` creates the forest and its first
domain; `samba-tool domain join ... DC` adds another DC (`ad-domain-provision`, `ad-domain-second-dc`). The DC runs as
one service, `samba-ad-dc`, with its own LDAP, KDC, DNS, replication and the `sysvol` share. In the
trial, Samba 4.22.11 provisioned the domain at the 2008 R2 functional level. The labs provision with
`--use-rfc2307`, which adds the attributes for Unix user and group IDs; on a new domain the Samba wiki
says it has no disadvantages.

<details class="deeper"><summary>Going deeper: why a Samba DC has its own LDAP server, and which Kerberos server it runs</summary>

A Samba DC runs its own built-in LDAP server rather than OpenLDAP. The FAQ gives the reason: AD needs
features that ordinary LDAP servers don't support, such as access control lists stored in the directory
and a different schema, and an outside server would also have to supply the metadata AD replication
needs. The team decided not to pursue it (FAQ).

The KDC is the Heimdal one included in Samba unless Samba is built against MIT Kerberos ([Samba wiki, Setting up a DC](https://wiki.samba.org/index.php/Setting_up_Samba_as_an_Active_Directory_Domain_Controller)). Samba 4.7 and later can be built with MIT Kerberos instead, so that
systems that ship only MIT Kerberos can offer a DC, but the Samba wiki still calls that mode
experimental
([Samba wiki, MIT Kerberos KDC](https://wiki.samba.org/index.php/Running_a_Samba_AD_DC_with_MIT_Kerberos_KDC)).

</details>

The Samba wiki also warns against using a DC as a file server when there are several DCs, citing
"strange errors" among other reasons. So the module's file server is a separate machine.

**Samba as a member file server** (`fs1`, in `ad-domain-file-share`). A member provides no domain services.
It runs `smbd` for shares and `winbindd` to reach the DCs and make domain users and groups visible to Linux;
it must not run the DC's `samba` service (Samba wiki, domain member). Domain users get Unix user IDs (UIDs)
from an ID-mapping back end, a method for turning SIDs into Unix numbers: `ad` reads the RFC 2307
attributes, `rid` computes them from the RID (Samba wiki, domain member).

**Linux members through SSSD** (`srv1`, in `ad-domain-join-linux`). `adcli join` creates srv1's computer object
and writes its keytab; the System Security Services Daemon (SSSD) with `id_provider = ad` then uses LDAP
for identity and Kerberos for passwords, the two providers of `id-ldap` and `id-kerberos` in one
(sssd-ad(5)). By default it maps each user's SID to a UID itself, so no Unix attributes are needed in AD.

```show
title: "srv1 joins the domain"
text: "Step through srv1 joining with adcli, then looking up a domain user through SSSD."
simplifies: "Two of adcli's keytab lines are shown, and id's groups= list is cut to its first line; the password went in on standard input and isn't printed."
scene:
  type: terminal
  host: "root@srv1"
  prompt: "#"
  from: "id-ad trial T1 (adcli join), ad-domain-join-linux (id), srv1, Debian 13"
simulate:
  - caption: "adcli finds a DC through DNS, creates srv1's computer object, and writes the keys for srv1's service principals into its keytab."
    run:
      cmd: "adcli join --stdin-password -U administrator --domain=ad.harbor.test -v"
      out: |
         * Added the entries to the keytab: host/SRV1@AD.HARBOR.TEST: FILE:/etc/krb5.keytab
         * Added the entries to the keytab: host/srv1.ad.harbor.test@AD.HARBOR.TEST: FILE:/etc/krb5.keytab
      hl: {"host/srv1.ad.harbor.test@AD.HARBOR.TEST": ok}
  - caption: "The principal has the shape you met in krb-primer: host/, the full name in lower case, the realm in capitals. Here the realm is AD.HARBOR.TEST."
    run: {hl: {"AD.HARBOR.TEST": info}}
  - caption: "With SSSD running, a domain user is a Linux user on srv1. The name carries the domain, because the lab sets use_fully_qualified_names."
    run:
      cmd: "id alice@ad.harbor.test"
      out: |
        uid=1944801107(alice@ad.harbor.test) gid=1944800513(domain users@ad.harbor.test)
      hl: {"alice@ad.harbor.test": ok}
  - caption: "The UID 1944801107 isn't stored anywhere: SSSD computed it from alice's SID, the domain's slice 1944800000 plus her RID 1107. Every SSSD member with the same settings computes the same number."
    run: {hl: {"uid=1944801107": warn}}
  - caption: "Domain Users became a Linux group, so file permissions and sudo rules can name domain groups, as LDAP groups did in id-ldap."
    run: {hl: {"gid=1944800513(domain users@ad.harbor.test)": ok}}
```

```quiz
question: "Why does the module run the file server on fs1 rather than on dc1, which already has an SMB server for SYSVOL?"
choices:
  - text: "The Samba wiki advises against file serving on a DC when there are several DCs, and keeps DC and file server upgrades independent"
    correct: true
    why: "The wiki lists strange errors with several DCs, separate upgrades and the DC's own SMB settings among its reasons."
  - text: "A Samba DC can't run SMB at all"
    why: "It does: SYSVOL and netlogon are SMB shares on the DC."
  - text: "Only Windows servers can be file servers in an AD domain"
    why: "A Samba member server is a domain file server; that is ad-domain-file-share."
```

<details class="deeper"><summary>Going deeper: one SID, many UIDs, the ID-mapping back ends side by side</summary>

Linux needs a number for every user and group; AD has a SID. Something has to turn one into the other,
and the module meets four ways of doing it:

| Where | Back end | How a UID is found | alice's UID |
|---|---|---|---|
| srv1, SSSD | ID mapping (default) | a slice of the ID range picked from a hash of the domain SID, plus the RID (sssd-ad(5)) | 1944801107 (`ad-domain-join-linux`) |
| fs1, winbind | `rid` | `RID - BASE_RID + LOW_RANGE_ID`, here 1107 + 10000 (idmap_rid(8)) | 11107 (`ad-domain-file-share`) |
| fs1, winbind, built-ins | `tdb` | the next free number in its range, stored in a local database (idmap_rid(8)) | (not used for alice) |
| any winbind member | `ad` | the user's `uidNumber`, the group's `gidNumber`, read from AD; a user without `uidNumber` is invisible (Samba wiki, idmap config ad) | none set |
| SSSD with `ldap_id_mapping = false` | RFC 2307 | the user's `uidNumber` from AD (sssd-ad(5)) | none set |
| the DCs themselves | `idmap.ldb` | a map each DC keeps, synced from the PDC emulator by hand (Samba wiki, SysVol replication) | not used for alice |

Each method is consistent with itself: every SSSD member computes 1944801107, every `rid` member 11107.
Mixing them is where trouble starts. A file alice writes on fs1 belongs to 11107; on a share mounted on
srv1, that number means nobody. Where Linux machines share files, pick one scheme for all of them.

The stored attributes, `uidNumber` and `gidNumber` read by the `ad` back end and by SSSD with ID mapping
off, are the only scheme that gives the same number on both kinds of member. The labs provision with
`--use-rfc2307` so those attributes exist; filling them in is an administrator's job, one user at a time or
with a script.

</details>

```quiz
question: "alice's files on fs1 are owned by UID 11107. The same directory is exported from fs1 over NFS and mounted on srv1, where alice is 1944801107. What does srv1 show as the owner?"
choices:
  - text: "A bare number, 11107, that is nobody on srv1: the two members map SIDs to UIDs differently"
    correct: true
    why: "fs1 uses the rid back end and srv1 SSSD's ID mapping; each is consistent with itself, but they disagree. Shared storage needs one scheme, such as uidNumber in AD."
  - text: "alice: the owner is stored as her SID"
    why: "On a Linux file system the owner is a UID; the SID is gone once the number is written."
  - text: "root, because the UIDs don't match"
    why: "Linux doesn't replace an unknown owner with root; it shows the number."
```

## Security lens

A DC holds every account's keys, so it is the most valuable machine in the domain. Each threat in one
line, with its defense:

- **A DC that is taken over gives away the whole forest**: Microsoft says a compromised forest "can never
  be considered trustworthy again" without a known good backup. So DCs run nothing but the DC, are
  protected more strictly than other servers, and are managed only from dedicated admin hosts (Microsoft
  Learn, securing domain controllers).
- **The `krbtgt` account's key seals every TGT**, so anyone who stole it could make TGTs of their own. Its
  password is reset twice, ten hours apart by default, so no old key stays valid (Microsoft Learn,
  resetting the krbtgt password). `ad-reading-secure-defaults` covers when.
- **Too many people in Domain Admins**: every member can do anything a DC can. Daily work is done with
  an ordinary account and admin work with a separate one, the subject of `ad-reading-secure-defaults`.
- **A trust is only as safe as the other side**: Samba applies no security-identifier filtering on
  trusts, so a trusted domain's DCs could grant themselves admin rights in yours. Trust only domains you
  would trust fully (Samba wiki, AD trusts).
- **A seized FSMO role's old DC coming back** leaves two DCs acting for one role: it is never
  reconnected (Samba wiki, transferring and seizing).
- **A GPO is code that runs everywhere below its link.** Whoever may edit a GPO linked to the domain
  can change every computer in it, so GPO edit rights are kept to the admin group, and SYSVOL copies on
  Samba run one way, from the PDC emulator, so a change on another DC can't slip in.
- **Time is an attack surface too.** A member that can be fed the wrong time can't sign in, and
  chrony.conf(5) warns that signed-NTP answers go to any client that can reach the DC's time service:
  allow NTP to the DCs from your own networks only.

```show
title: "Where the keys to the domain are"
text: "Step through what a DC holds, who could misuse each piece, and the defense the sources give."
simplifies: "One row per threat named above; the defenses are the ones the cited pages give, not a full hardening guide. ad-reading-secure-defaults goes through the baseline."
scene:
  type: table
  from: "Microsoft Learn: securing DCs, krbtgt reset; Samba wiki: AD trusts, FSMO; chrony.conf(5)"
tables:
  threats:
    columns: [what, misused by, defense]
    rows:
      - [the DC itself, whoever controls a DC, "runs only the DC"]
      - [krbtgt's key, whoever stole it, "reset twice, ten hours apart"]
      - [Domain Admins, every member of it, "few, separate admin accounts"]
      - [a trust, the other side's DCs, "trust only full partners"]
      - [a seized role's old DC, "itself, if reconnected", "never reconnect it"]
      - [a GPO linked high up, whoever may edit it, "admins edit; one-way copy"]
      - [signed NTP, any client that reaches it, "NTP from own networks only"]
simulate:
  - caption: "A DC holds every account's keys. Microsoft: a compromised forest can't be trusted again without a known good backup. So the DC runs nothing but the DC."
    mark: {threats: {the DC itself: bad}}
  - caption: "krbtgt's key seals every TGT. A stolen copy makes TGTs of anyone's choosing, until the key is changed twice, so no old key is left."
    mark: {threats: {krbtgt's key: warn}}
  - caption: "Samba applies no SID filtering on trusts: the wiki says a trusted domain's DCs can grant domain admin rights in yours. A trust is as safe as the other side."
    mark: {threats: {a trust: warn}}
  - caption: "A GPO on the domain runs on every computer below it; its edit right is as strong as an admin group."
    mark: {threats: {a GPO linked high up: warn}}
  - caption: "Outcome: most AD defenses are about keeping few people and few machines able to touch the DCs, their keys and what they hand out."
```

```quiz
question: "A partner company asks for a two-way forest trust with Harbor's Samba domain. What does the Samba wiki's warning mean for that decision?"
choices:
  - text: "Samba applies no SID filtering, so the partner's DCs could grant themselves admin rights in Harbor: trust only a domain you trust fully"
    correct: true
    why: "The wiki says no SID filtering rules are applied at all, and both sides need to fully trust each other."
  - text: "Nothing: trusts only allow sign-ins, never rights"
    why: "Without SID filtering, a ticket from the other side can carry SIDs of Harbor's admin groups."
  - text: "Samba can't make forest trusts at all"
    why: "It can, between root domains; the warning is about what it doesn't filter."
```

## Summary

- A domain controller is an LDAP directory, a Kerberos KDC, usually a DNS server, a replication partner and
  the source of policy, all at once and over one database.
- AD tickets carry a PAC with the user's group memberships, signed by the KDC, so a member server knows the
  groups without asking a DC.
- The directory is cut into partitions. Every DC of the forest holds the schema and the configuration; a DC
  holds the domain partition of its own domain only.
- OUs decide who manages objects and which policy applies to them. Groups decide what people may use:
  accounts go into global groups, global groups into domain local groups, and permissions go to the domain
  local groups.
- A domain's users can be let into another domain by a trust. In a one-way trust, the trusted domain's users
  reach the trusting domain's resources.
- Any DC can take a change. Conflicts are settled by version number, then time, then the DC that made the
  change; five jobs that can't be settled that way stay on one DC each, the FSMO roles.
- A GPO is an object in the directory and a folder in SYSVOL, and it does nothing until it is linked. Samba
  DCs replicate the object but not the folder, so SYSVOL is copied by hand.
- Kerberos refuses a request whose time is more than five minutes off by default, so every machine in the
  domain needs the right time.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Domain controller (DC) | a server with a full, writable copy of the domain's directory that answers LDAP, Kerberos and usually DNS | Part 1 — Five services in one |
| Privilege Attribute Certificate (PAC) | the block of authorization data in an AD ticket, with the user's group memberships | Part 1 — Five services in one |
| Partition (naming context) | a part of the directory that is replicated on its own terms: domain, configuration, schema, DNS | Part 2 — Inside one domain: names, partitions and OUs |
| Organizational unit (OU) | a container in a domain, for applying Group Policy and delegating administration | Part 2 — Inside one domain: names, partitions and OUs |
| Group scope | who may be a member of a group and where it may be given rights: global, domain local or universal | Groups: type, scope and nesting |
| Forest | one or more domains that share a schema, a configuration and a global catalog | Part 3 — Domains, forests and trusts |
| Trust | an agreement that lets one domain accept sign-ins checked by another | Part 3 — Domains, forests and trusts |
| Multi-master replication | a change can be made on any DC and is replicated to the others | Part 4 — Many DCs: replication and sites |
| Site | a set of IP subnets with fast, reliable links between them | Part 4 — Many DCs: replication and sites |
| FSMO role | a job that only one DC does at a time, and that can be moved to another DC | Part 5 — FSMO roles: the few jobs only one DC does |
| Security identifier (SID) | the domain's SID plus a relative ID (RID) that is unique in the domain | Part 5 — FSMO roles: the few jobs only one DC does |
| Group Policy Object (GPO) | a set of computer and user settings, kept as a directory object and a folder in SYSVOL | Part 6 — Group Policy, explained |

## Check your understanding

1. Why does an AD ticket answer "what may you do?" better than a plain MIT Kerberos ticket?

   <details class="deeper"><summary>Answer</summary>

   It carries a PAC with the user's group memberships, which the KDC can fill in because the KDC and the
   directory are one database.

   </details>

2. What is in the configuration partition, and who holds a copy?

   <details class="deeper"><summary>Answer</summary>

   The forest's layout: sites, servers and their replication settings. Every DC in the forest holds it,
   whatever its domain.

   </details>

3. dc2 creates new users all day while dc1 is switched off. What will eventually stop it, and why?

   <details class="deeper"><summary>Answer</summary>

   Its RID pool runs out. New pools come from the RID master, which is dc1 unless the role was moved.

   </details>

4. alice has UID 1944801107 on srv1. Where is that number stored?

   <details class="deeper"><summary>Answer</summary>

   Nowhere: with ID mapping, the default for SSSD's AD provider, SSSD computes it from the user's SID.
   With RFC 2307 attributes and ID mapping off, it would come from the user's `uidNumber` in AD.

   </details>

5. A GPO made on dc1 works for clients that ask dc1 and fails for clients that ask dc2. Why, on Samba?

   <details class="deeper"><summary>Answer</summary>

   The container replicated, the SYSVOL files didn't: Samba doesn't replicate SYSVOL. Copy it from the
   PDC emulator to dc2 (rsync or osync, per the wiki), then run `samba-tool ntacl sysvolreset` there.

   </details>

## Further consideration

- **Choosing a domain name.** The Samba wiki advises a subdomain of a domain you own, not the domain
  itself, because the DCs would then answer for your public name; and not `.local`. The realm can't be
  renamed later. The lab's `ad.harbor.test` follows that pattern.
- **Branch offices.** For a place where a DC can't be locked away, Microsoft suggests a read-only
  domain controller (RODC), which can't act as an FSMO holder (Microsoft Learn, securing domain
  controllers; operations master placement).
- **Other directories.** FreeIPA, met in `ldap-primer`, builds a similar "all in one" from 389 Directory
  Server, MIT Kerberos and SSSD, for Linux estates. Microsoft also offers a cloud directory, Microsoft
  Entra ID, and many companies run it alongside AD (Microsoft Learn, securing domain controllers).

## Where you'll see this

The labs of this module put each part of this lesson on one topology: `dc1` and `dc2` (Samba AD DCs),
`srv1` (Linux member with SSSD), `fs1` (Samba member file server) and `ws1` (the admin workstation).

```mermaid
flowchart TD
  P["ad-primer<br/>(this lesson)"] --> D["ad-reading-dns<br/>how a client finds a DC"]
  D --> S["ad-reading-secure-defaults<br/>the defensive baseline"]
  S --> V["ad-domain-provision<br/>dc1, the forest and its domain"]
  V --> N["ad-domain-dns<br/>SRV records, dynamic updates"]
  N --> U["ad-domain-users-ous<br/>OUs, users, delegation"]
  U --> J["ad-domain-join-linux<br/>srv1 with SSSD"]
  J --> R["ad-domain-second-dc<br/>dc2, replication, dc1 down"]
  R --> F["ad-domain-file-share<br/>fs1 as a member file server"]
  F --> H["ad-domain-secure-defaults<br/>apply the baseline"]
  H --> O["ad-domain-operations<br/>backup, FSMO moves, a dead DC"]
  O --> G["ad-domain-gpo<br/>who may sign in to srv1, by Group Policy"]
  G --> B["ad-domain-sites<br/>a branch site, dc2 found first"]
  B --> T["ad-troubleshooting<br/>tickets"]
```

- `ad-reading-dns`, next: the SRV records of Part 1, and how sites appear in DNS names.
- `ad-domain-provision` and `ad-domain-second-dc`: Parts 1, 2, 4 and 5 on two real DCs.
- `ad-domain-users-ous`: OUs and delegation from Part 2.
- `ad-domain-join-linux` and `ad-domain-file-share`: the two kinds of member from Part 7.
- `ad-domain-secure-defaults`: the Security lens applied to the lab domain.

## Reference

- [Active Directory Domain Services overview (Microsoft Learn)](https://learn.microsoft.com/en-us/windows-server/identity/ad-ds/get-started/virtual-dc/active-directory-domain-services-overview):
  the directory, schema, global catalog, replication to every DC of a domain
- [Understanding the Active Directory logical model (Microsoft Learn)](https://learn.microsoft.com/en-us/windows-server/identity/ad-ds/plan/understanding-the-active-directory-logical-model):
  forests, domains, OUs and delegation, automatic two-way transitive trusts in a forest
- [How trusts work (Microsoft Learn)](https://learn.microsoft.com/en-us/entra/identity/domain-services/concepts-forest-trust):
  one-way and two-way, transitive trusts, forest trusts between root domains, Kerberos referrals
- [Active Directory replication concepts (Microsoft Learn)](https://learn.microsoft.com/en-us/windows-server/identity/ad-ds/get-started/replication/active-directory-replication-concepts):
  connection objects, the KCC, sites, site links, bridgehead servers, global catalog servers
- [FSMO roles (Microsoft Learn)](https://learn.microsoft.com/en-us/troubleshoot/windows-server/active-directory/fsmo-roles):
  multi-master and "last writer wins", the five roles, RIDs and SIDs, the PDC emulator and time
- [Active Directory Domain Services functional levels (Microsoft Learn)](https://learn.microsoft.com/en-us/windows-server/identity/ad-ds/active-directory-functional-levels):
  the Windows Server 2025 level, Windows Server 2016 as the latest level of 2019 and 2022 (Introduction)
- [What is Microsoft Entra Connect? (Microsoft Learn)](https://learn.microsoft.com/en-us/entra/identity/hybrid/connect/whatis-azure-ad-connect):
  synchronizing on-premises AD users, groups and password hashes with Microsoft Entra ID, one identity for
  on-premises applications and Microsoft 365 (Introduction)
- [Planning operations master role placement (Microsoft Learn)](https://learn.microsoft.com/en-us/windows-server/identity/ad-ds/plan/planning-operations-master-role-placement):
  roles assigned to the first DC, automatic moves only at creation and demotion, RODCs hold no roles
- [Group Policy overview (Microsoft Learn)](https://learn.microsoft.com/en-us/windows-server/identity/ad-ds/manage/group-policy/group-policy-overview):
  GPOs, the container and the template in SYSVOL, computer and user settings, links to sites, domains and
  OUs, inheritance, client-side extensions
- [MS-PAC: Privilege Attribute Certificate (Microsoft)](https://learn.microsoft.com/en-us/openspecs/windows_protocols/ms-pac/166d8064-c863-41e1-9c23-edaaa5f36962):
  authorization data, including group memberships, in AD tickets
- [MS-PAC 1.3: Overview (Microsoft)](https://learn.microsoft.com/en-us/openspecs/windows_protocols/ms-pac/54d570b1-fc54-4c54-8218-f770440ec334):
  Kerberos leaves authorization to extensions (RFC 4120 §1.4, §5.2.6), groups for simpler management, the PAC
  as ignorable authorization data
- [Locating Active Directory domain controllers (Microsoft Learn)](https://learn.microsoft.com/en-us/windows-server/identity/ad-ds/manage/dc-locator):
  DNS-based discovery from Windows 2000, the NT 4.0-compatible locator (Windows Internet Name Service, broadcasts)
- [RFC 4120](https://www.rfc-editor.org/rfc/rfc4120.html): §1.4 Kerberos "does not, by itself, provide authorization", §5.2.6 the
  AuthorizationData field in a ticket
- [Samba FAQ (Samba wiki)](https://wiki.samba.org/index.php/FAQ): AD DC support since Samba 4.0
  (December 2012), why OpenLDAP is not a back end for a Samba DC
- [Running a Samba AD DC with MIT Kerberos KDC (Samba wiki)](https://wiki.samba.org/index.php/Running_a_Samba_AD_DC_with_MIT_Kerberos_KDC):
  MIT Kerberos from Samba 4.7, still experimental, Heimdal otherwise
- [10 years of Samba! (Andrew Tridgell, samba.org, January 2002)](https://www.samba.org/samba/docs/10years.html):
  the first version in early 1992, the rename from smbserver in April 1994
- [Service overview and network port requirements (Microsoft Learn)](https://learn.microsoft.com/en-us/troubleshoot/windows-server/networking/service-overview-and-network-port-requirements):
  RPC on 135, global catalog on 3268 and 3269
- [Securing domain controllers against attack (Microsoft Learn)](https://learn.microsoft.com/en-us/windows-server/identity/ad-ds/plan/security-best-practices/securing-domain-controllers-against-attack):
  why DCs are protected separately, RODCs for branch offices
- [AD forest recovery: resetting the krbtgt password (Microsoft Learn)](https://learn.microsoft.com/en-us/windows-server/identity/ad-ds/manage/forest-recovery-guide/ad-forest-recovery-reset-the-krbtgt-password):
  reset twice, the 10-hour default ticket lifetime
- [Setting up Samba as an Active Directory Domain Controller (Samba wiki)](https://wiki.samba.org/index.php/Setting_up_Samba_as_an_Active_Directory_Domain_Controller):
  built-in LDAP only, Heimdal KDC by default, DNS back ends, NetBIOS name rules, `--use-rfc2307`, sysvol
  and netlogon, no file serving on a DC with several DCs, choosing a domain name
- [Setting up Samba as a domain member (Samba wiki)](https://wiki.samba.org/index.php/Setting_up_Samba_as_a_Domain_Member):
  smbd and winbindd on a member, ID-mapping back ends
- [FSMO roles (Samba wiki)](https://wiki.samba.org/index.php/Flexible_Single-Master_Operations_(FSMO)_Roles)
  and [Transferring and seizing FSMO roles (Samba wiki)](https://wiki.samba.org/index.php/Transferring_and_Seizing_FSMO_Roles):
  the seven roles in Samba, what stops without each, `samba-tool fsmo show`, `transfer`, `seize`
- [Group Policy (Samba wiki)](https://wiki.samba.org/index.php/Group_Policy): the container's
  `gPCFileSysPath`, `samba-tool gpo`, `samba-gpupdate` on Linux members
- [Active Directory trusts (Samba wiki)](https://wiki.samba.org/index.php/Active_Directory_Trusts):
  external and forest trusts in Samba, no SID filtering
- [sssd-ad(5) (Debian 13)](https://manpages.debian.org/trixie/sssd-ad/sssd-ad.5.en.html): the AD
  provider, ID mapping from SIDs, `ad_gpo_access_control`, sites, dynamic DNS updates
- [How the Active Directory replication model works (Microsoft Learn)](https://learn.microsoft.com/en-us/previous-versions/windows/it-pro/windows-server-2003/cc772726(v=ws.10)):
  conflict stamps (version, then time, then originating DC), USNs, the high-watermark and the
  up-to-dateness vector, propagation dampening, Kerberos and time for replication
- [Active Directory security groups (Microsoft Learn)](https://learn.microsoft.com/en-us/windows-server/identity/ad-ds/manage/understand-security-groups):
  security and distribution groups, the group scope table (universal, global, domain local)
- [MS-AUTHSOD: AGLP (Microsoft)](https://learn.microsoft.com/en-us/openspecs/windows_protocols/ms-authsod/597504d8-5408-4629-9d81-aab661e6c953):
  accounts in global groups, global groups in local groups that hold the permissions
- [UserAccountControl property flags (Microsoft Learn)](https://learn.microsoft.com/en-us/troubleshoot/windows-server/active-directory/useraccountcontrol-manipulate-account-properties):
  `ACCOUNTDISABLE`, `NORMAL_ACCOUNT`, the computer and DC values, lockout in a computed attribute
- [Managing RID issuance (Microsoft Learn)](https://learn.microsoft.com/en-us/windows-server/identity/ad-ds/manage/managing-rid-issuance):
  blocks of 500 RIDs, the 2³⁰ global RID space, what uses RIDs up, pools discarded on restore
- [How the Windows Time service works (Microsoft Learn)](https://learn.microsoft.com/en-us/windows-server/networking/windows-time-service/how-the-windows-time-service-works):
  the domain time hierarchy, the forest root PDC emulator at the top, signed time for members
- [Maximum tolerance for computer clock synchronization (Microsoft Learn)](https://learn.microsoft.com/en-us/previous-versions/windows/it-pro/windows-10/security/threat-protection/security-policy-settings/maximum-tolerance-for-computer-clock-synchronization):
  5 minutes in the Default Domain Policy, time stamps against replay
- [Group Policy hierarchy](https://learn.microsoft.com/en-us/previous-versions/windows/desktop/policy/group-policy-hierarchy),
  [Overriding and blocking Group Policy](https://learn.microsoft.com/en-us/previous-versions/windows/desktop/policy/overriding-and-blocking-group-policy)
  and [Filtering the scope of a GPO](https://learn.microsoft.com/en-us/previous-versions/windows/desktop/policy/filtering-the-scope-of-a-gpo)
  (Microsoft Learn): local, site, domain, OU order; No Override (Enforced) over Block inheritance;
  Read and Apply Group Policy for Authenticated Users by default
- [Define GPO storage (Microsoft Learn training)](https://learn.microsoft.com/en-us/training/modules/implement-group-policy-objects/6-define-gpo-storage):
  container and template, DFS-R for SYSVOL on Windows, changes saved on the PDC emulator, version
  numbers in the container and in GPT.ini, mismatches while the two replicate
- [GP-Link attribute (Microsoft Learn)](https://learn.microsoft.com/en-us/windows/win32/adschema/a-gplink):
  `gPLink` on sites, domains and OUs
- [SysVol replication (Samba wiki)](https://wiki.samba.org/index.php/SysVol_replication_(DFS-R)):
  no DFS-R or FRS in Samba, the rsync, Unison, osync and robocopy workarounds, `idmap.ldb` from the
  PDC emulator, `samba-tool ntacl sysvolreset`
- [Time synchronisation (Samba wiki)](https://wiki.samba.org/index.php/Time_Synchronisation): the PDC
  emulator as the only DC with external time, the 5-minute default, the `ntp_signd` socket and its
  permissions, ntpd's `mssntp`, chrony's `ntpsigndsocket`, NT5DS
- [chrony.conf(5)](https://chrony-project.org/doc/4.6/chrony.conf.html): `ntpsigndsocket`, the warning
  that MS-SNTP requests aren't authenticated
- [krb5.conf(5) (MIT Kerberos)](https://web.mit.edu/kerberos/krb5-latest/doc/admin/conf_files/krb5_conf.html):
  `clockskew`, 300 seconds by default
- [smb.conf(5)](https://www.samba.org/samba/docs/current/man-html/smb.conf.5.html): `ntp signd socket
  directory`
- [samba-tool(8)](https://www.samba.org/samba/docs/current/man-html/samba-tool.8.html): `user disable`,
  `enable`, `unlock`, `setexpiry`, `ntacl sysvolreset` and `sysvolcheck`, `gpo setlink`, `getlink`,
  `setinheritance`, `sites create`, `sites subnet create`
- Samba source: [`samba-tool group`](https://github.com/samba-team/samba/blob/master/python/samba/netcmd/group.py)
  (`--group-scope`, `--group-type`, the global security default, groups as members),
  [`user setexpiry`](https://github.com/samba-team/samba/blob/master/python/samba/netcmd/user/setexpiry.py)
  (`--days`, `--noexpiry`) and [`ridalloc.c`](https://github.com/samba-team/samba/blob/master/source4/dsdb/samdb/ldb_modules/ridalloc.c)
  (pools of 500, the two pools of a RID Set)
- [Idmap config ad (Samba wiki)](https://wiki.samba.org/index.php/Idmap_config_ad): `uidNumber` and
  `gidNumber` required, users without them invisible
- [sssd.conf(5) (Debian 13)](https://manpages.debian.org/trixie/sssd-common/sssd.conf.5.en.html): the
  PAC responder, group memberships from the PAC, `pac_check`
- [MS-PAC: PAC_INFO_BUFFER (Microsoft)](https://learn.microsoft.com/en-us/openspecs/windows_protocols/ms-pac/3341cfa2-6ef5-42e0-b7bc-4544884bf399):
  the buffer types, the server and KDC checksums
- `ad-domain-join-linux` workbook: srv1's `id alice@ad.harbor.test` output and `adcli info` flags;
  `ad-domain-file-share` workbook: fs1's `rid` mapping, UID 11107
- id-ad trial T1 (PYITE, Dec 2026, Samba 4.22.11, adcli 0.9.2 and sssd-ad 2.10.1 on Debian 13): the
  listening ports, the join log's partitions and site, the 2008 R2 functional level, the ten-hour TGT,
  adcli's keytab lines on srv1
