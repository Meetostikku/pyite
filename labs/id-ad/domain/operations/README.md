# Backups, roles and a DC that dies

## Introduction

**What this lab is about.** `ad-primer` tells the story of Active Directory (AD) and explains, in its Part 5,
the Flexible Single Master Operation (FSMO) roles: the few jobs only one domain controller (DC) does at a
time. So far Harbor's two DCs have had only good days. This lab is about the bad ones.

**The problem it solves.** Two DCs keep the office signing in when one stops, but they don't protect the
directory itself: every change, a mistaken one too, is replicated to both (`ad-primer`, Part 4). That takes a backup, and a backup only
counts once you have read it back. And when a DC dies for good, the roles it held stop with it until
another DC takes them over, which `ad-primer`'s table of roles shows.

**Where it came from: Samba's backup commands.** The commands are recent: the wiki's backup page covers Samba 4.9 and later, and
the offline command came in 4.10 ([Samba wiki, Back up and Restoring a Samba AD
DC](https://wiki.samba.org/index.php/Back_up_and_Restoring_a_Samba_AD_DC)).

**Where this lab fits.** This is the eighth lab of the `ad-domain` series, in the module "Active Directory on
Samba", after `ad-domain-secure-defaults`, whose baseline a rebuilt DC must get again. Next, `ad-domain-gpo`
edits a Group Policy on `dc2`, which holds every role by the end of today.

## Before you start

- `ad-domain-second-dc`: two Active Directory (AD) domain controllers (DC) that replicate, and the wiki's
  steps that finish a new DC (Part 5). You run those steps again today, on a DC built from nothing.
- `ad-primer`, Part 5: the seven Flexible Single Master Operation (FSMO) roles, the jobs only one DC of the
  domain or the forest may do.
- `ad-domain-secure-defaults`: the baseline both DCs run with now: Kerberos with the Advanced Encryption
  Standard (AES) only, no NT LAN Manager (NTLM). A DC you build again must get it again.

## Scenario

Harbor has two DCs, and so far nothing has gone wrong. This lab is about the days when something does. First
you take a backup of the domain from `ws1`, and prove it can be read back, without letting the copy anywhere
near the live network. Then `dc1` is to be retired, and you move its most visible role, the primary domain
controller (PDC) emulator, to `dc2`.

Before you can finish, `dc1` dies for good: you seize its other roles on `dc2` and remove what is left of it
from the directory. Last, a new server takes the name `dc1`, and you build it as a DC again, finished the
way `dc2` was.

| Node | Address | Role today |
|---|---|---|
| `dc1` | `10.40.0.11` | the first DC; it dies in Part 4 and is built again in Part 5 |
| `dc2` | `10.40.0.12` | the second DC; it holds every role by the end |
| `ws1` | `10.40.0.31` | the admin workstation: the backup is taken and tested here, off the DCs |
| `srv1`, `fs1` | | the Linux member and the file server; they keep working through it all |
| `ns1`, `sw1` | | the outside name server, and the office switch |

**Lab credentials** (lab-local test values): the domain `administrator` `Harbor-Admin-2026`; alice
`Alice-2026`.

> **What's real here.** Samba 4.22.11 from Debian 13's packages: its own backup and restore, FSMO
> commands, and the removal of a dead DC, as the Samba wiki gives them. A dead DC is played by stopping
> and disabling its Samba service; the machine itself stays up so you can build it again.

## Concepts for this lab

### Two kinds of backup

`samba-tool domain backup online` "takes a clone of a running DC's database" over directory replication,
like a DC join, with an administrator's credentials (Samba wiki, Back up and Restoring a Samba AD DC). It
can run on any machine that has `samba-tool`, which is why you run it on `ws1`: a backup kept on the DC it
protects is lost with that DC. `backup offline` copies the files of the local DC instead. Either gives one
`.tar.bz2` file. The per-server certificates in `private/tls` aren't in it (same page).

The two exist for different needs. The offline backup keeps replication metadata that is local to that one
DC, which an online backup doesn't include, and the wiki suggests it for forensics; it can also be faster on
a large domain ([Samba wiki, Back up and Restoring a Samba AD
DC](https://wiki.samba.org/index.php/Back_up_and_Restoring_a_Samba_AD_DC)).

### A restore makes a new DC

`backup restore --newservername=NAME --targetdir=DIR` unpacks the backup as the database of one new DC with
a name the domain doesn't have yet. It is for the day the whole domain is lost: the wiki says to stop Samba
on every old DC first, and to join them again to the restored one afterwards.

A restore to disk, never started, is also the wiki's way to test a backup: you read it with `ldbsearch`
(same page).

The wiki's reason for both rules is one sentence: "You can't have two separate copies of the same
domain database." The restored DC is a new DC, so its name must never have existed in the domain, and
an old DC that is simply restarted keeps using the old database (Samba wiki, Back up and Restoring a
Samba AD DC).

### Transfer, seize, remove

| Step | When | Command |
|---|---|---|
| transfer a role | its holder still runs | `samba-tool fsmo transfer --role=ROLE` |
| seize a role | its holder "will never come back again" | `samba-tool fsmo seize --role=ROLE` |
| demote a DC | it runs, and you retire it | `samba-tool domain demote`, on that DC |
| remove a dead DC | it is gone and can't be demoted | `samba-tool domain demote --remove-other-dead-server=NAME`, on a DC that works |

The Samba wiki prefers a transfer whenever possible, and says a DC whose roles were seized must never be
connected to the network again: two DCs would then both act as the holder (Samba wiki, Transferring and
Seizing FSMO Roles).

A live DC is demoted from itself, after its roles are moved; a dead one is removed from another DC, after
its roles are seized, and "must never" be reconnected either (Samba wiki, Demoting a Samba AD DC).

## Part 1 — A backup, taken off the DC

### The idea

The backup is a copy of the directory: every account, group, password hash and the `krbtgt` key. It is
taken over the network from `dc1`, the same way `dc2`'s join copied it, and written on `ws1`.

```show
title: "An online backup of ad.harbor.test, taken on ws1"
text: "Step through samba-tool domain backup online on ws1: the copy pulled from dc1, packed into one file."
simplifies: "The replication is drawn as one exchange; it pulls each naming context in turn."
scene:
  type: ladder
  from: "ad-domain-operations, samba-tool domain backup online on ws1 against dc1"
  parties: [{ws1: "ws1 (samba-tool)"}, {dc1: "dc1 (Samba AD DC)"}]
simulate:
  - caption: "samba-tool signs in to dc1 as the administrator, with Kerberos: NTLM is off since ad-domain-secure-defaults."
    send: [{from: ws1, to: dc1, label: "sign in, administrator"}]
  - caption: "It pulls every naming context, as a joining DC would: schema, configuration, domain, both DNS partitions."
    send: [{from: dc1, to: ws1, label: "DRS: all objects"}]
  - caption: "It writes the copy into a temporary folder on ws1, then packs it into one .tar.bz2 file in /root/backups."
    mark: {ws1: {text: "samba-backup-….tar.bz2", tone: ok}}
  - caption: "Outcome: the domain's database, off the DC. Whoever holds this file holds every password hash of the domain."
```

**Predict.** Will the backup file hold the domain's password hashes?

**Task 1.** On `ws1`, take the backup. `samba-tool` asks for the administrator's password:

```bash on:ws1
mkdir -p /root/backups
samba-tool domain backup online --server=dc1.ad.harbor.test --targetdir=/root/backups -U administrator
ls -l /root/backups
tar -tjf /root/backups/samba-backup-*.tar.bz2 | grep -E "private/(sam|idmap|secrets)\.ldb$"
```

- `--server` names the DC to copy from; `--targetdir` the folder for the file; `-U` the account
  (samba-tool(8); Samba wiki, Back up and Restoring a Samba AD DC).
- `tar -tjf` lists a `bzip2`-packed archive without unpacking it (tar(1)).

### What happened

The last lines of the backup's log, the file, and the three databases in it:

```text
Provision OK for domain DN DC=ad,DC=harbor,DC=test
Using DS_BIND_GUID_W2K3
Replicating critical objects from the base DN of the domain
Done with always replicated NC (base, config, schema)
Replicating DC=DomainDnsZones,DC=ad,DC=harbor,DC=test
Replicating DC=ForestDnsZones,DC=ad,DC=harbor,DC=test
total 1464
-rw-r--r-- 1 root root 1495205 Dec 25 23:46 samba-backup-ad.harbor.test-2026-12-25T23-46-53.688681.tar.bz2
./private/idmap.ldb
./private/sam.ldb
./private/secrets.ldb
```

The log reads like a DC join: `samba-tool` set up an empty database on `ws1`, then replicated every
naming context from `dc1` into it. The file is named for the domain and the time, and holds `sam.ldb`,
the directory with every password hash, and `secrets.ldb`.

```quiz
question: "Where should Harbor keep the backup file?"
choices:
  - text: "Off the DCs, readable by the domain's administrators only, and away from the office network if possible"
    correct: true
    why: "It holds every password hash and the krbtgt key: whoever reads it can sign in as anyone. A copy on the DC itself dies with the DC."
  - text: "In the netlogon share, so every DC can reach it"
    why: "netlogon is readable by every domain user."
  - text: "On dc1, next to the database it protects"
    why: "A disk failure or a lost DC takes both at once."
```

## Part 2 — Test the backup, offline

### The idea

A backup nobody has restored is a hope, not a backup. The wiki's test is a restore to disk that is never
started: `backup restore` builds the database of a new DC, here named `DC3`, in a folder on `ws1`, and you
read it with `ldbsearch`. Nothing runs, so nothing in it can answer a client or replicate (Samba wiki,
Back up and Restoring a Samba AD DC).

```show
title: "The backup, restored into a folder"
text: "Step through backup restore on ws1 and what ldbsearch finds in the result."
simplifies: "Only the objects the check reads are shown."
scene:
  type: table
  from: "ad-domain-operations, samba-tool domain backup restore and ldbsearch on ws1"
tables:
  "/root/restore-test":
    columns: [object, found]
    rows:
      - [alice, "?"]
      - [server DC3, "?"]
      - [samba running, "no"]
simulate:
  - caption: "backup restore unpacks the file into /root/restore-test, as the database of a new DC named DC3."
    tables: {"/root/restore-test": {set: [[server DC3, "yes, in the configuration"]]}}
    mark: {"/root/restore-test": {server DC3: ok}}
  - caption: "ldbsearch -H on the restored sam.ldb reads it as a file. alice is there, with the rest of the domain."
    tables: {"/root/restore-test": {set: [[alice, "yes"]]}}
    mark: {"/root/restore-test": {alice: ok}}
  - caption: "Nothing was started from the folder: no DC3 on the network, and the live domain never heard of it."
    mark: {"/root/restore-test": {samba running: ok}}
```

**Predict.** After the restore, will `host -t SRV _ldap._tcp.ad.harbor.test` on `ws1` list a `dc3`?

**Task 2.** On `ws1`, restore the backup into a folder, and read it:

```bash on:ws1
samba-tool domain backup restore --backup-file="$(ls -t /root/backups/samba-backup-*.tar.bz2 | head -1)" \
  --newservername=DC3 --targetdir=/root/restore-test
ls /root/restore-test
ldbsearch -H /root/restore-test/private/sam.ldb -b DC=ad,DC=harbor,DC=test "(sAMAccountName=alice)" dn whenCreated
ldbsearch -H /root/restore-test/private/sam.ldb -b CN=Configuration,DC=ad,DC=harbor,DC=test "(objectClass=server)" dn
host -t SRV _ldap._tcp.ad.harbor.test
```

- `ls -t ... | head -1` picks the newest backup file.
- `--newservername=DC3` is the restored DC's name; it must be one the domain doesn't have
  (Samba wiki). `--targetdir` must be empty or not exist yet.
- `ldbsearch -H FILE -b BASE FILTER ATTRIBUTES` reads the database file directly (ldbsearch(1)).
- Never start `samba` with this folder's `smb.conf`: the wiki says it is not safe while the old DCs run.

### What happened

The end of the restore's log, the folder, and the two searches (trimmed of their summary lines):

```text
Removing Sysvol reference: CN=DC2,CN=ad.harbor.test,CN=Microsoft System Volumes,CN=System,CN=Configuration,DC=ad,DC=harbor,DC=test
Removing Sysvol reference: CN=DC2,CN=Domain System Volumes (SYSVOL share),CN=File Replication Service,CN=System,DC=ad,DC=harbor,DC=test
Removing Sysvol reference: CN=DC2,CN=Topology,CN=Domain System Volume,CN=DFSR-GlobalSettings,CN=System,DC=ad,DC=harbor,DC=test
Fixing up any remaining references to the old DCs...
Please check the smb.conf settings are correct before starting samba.
backup.txt
bind-dns
etc
gencache.tdb
msg.lock
msg.sock
names.tdb
private
state
# record 1
dn: CN=Alice Harbor,OU=Staff,DC=ad,DC=harbor,DC=test
whenCreated: 20261225223453.0Z
…
# record 1
dn: CN=DC3,CN=Servers,CN=Default-First-Site-Name,CN=Sites,CN=Configuration,DC=ad,DC=harbor,DC=test
…
_ldap._tcp.ad.harbor.test has SRV record 0 100 389 dc1.ad.harbor.test.
_ldap._tcp.ad.harbor.test has SRV record 0 100 389 dc2.ad.harbor.test.
```

The restore removed the old DCs from the copy (its log names each reference it removed, `DC2`'s among
them), so the restored domain has one server, `DC3`. alice is there, created when she was. And the live
domain's Domain Name System (DNS) still lists `dc1` and `dc2` only: nothing in the folder ran.

```quiz
question: "The office's whole domain is lost: both DCs' disks are gone. What does the wiki's restore procedure do next, after restoring the backup on a new server?"
choices:
  - text: "Start the restored DC, then join new DCs to it, one at a time"
    correct: true
    why: "A restore makes one DC; the others are joined to it again (Samba wiki, Back up and Restoring a Samba AD DC)."
  - text: "Restore the same backup on every DC"
    why: "Each restore makes a new DC with its own name; the others join it instead."
  - text: "Nothing: the restored DC holds every DC of the old domain"
    why: "It holds one DC, the new one. The old DCs must be joined again."
```

## Part 3 — Move the PDC emulator, while dc1 still runs

### The idea

`dc1` holds all seven roles since the provision. The PDC emulator is the one clients feel most: it is the
domain's time source and the DC that gets password changes first (`ad-primer`, Part 5). The plan is to
retire `dc1`, so the role moves first, by a transfer: `dc1` hands it over and knows it no longer holds it.

```show
title: "The roles, before and after the transfer"
text: "Step through samba-tool fsmo show and fsmo transfer --role=pdc on dc2."
simplifies: "Each role holder is shown by DC name; fsmo show prints the full DN of its NTDS Settings."
scene:
  type: table
  from: "ad-domain-operations, samba-tool fsmo show and fsmo transfer on dc2"
tables:
  "roles":
    columns: [role, holder]
    rows:
      - [PdcEmulationMasterRole, DC1]
      - [RidAllocationMasterRole, DC1]
      - [InfrastructureMasterRole, DC1]
      - [SchemaMasterRole, DC1]
      - [DomainNamingMasterRole, DC1]
      - [DomainDnsZonesMasterRole, DC1]
      - [ForestDnsZonesMasterRole, DC1]
simulate:
  - caption: "fsmo show: dc1 holds all seven, as the first DC of the forest."
  - caption: "fsmo transfer --role=pdc, run on dc2: dc2 asks dc1 for the role, and dc1, still running, gives it."
    tables: {"roles": {set: [[PdcEmulationMasterRole, DC2]]}}
    mark: {"roles": {PdcEmulationMasterRole: ok}}
  - caption: "Outcome: one role on dc2, six still on dc1. Both DCs agree on who holds what."
```

**Predict.** Which DC must you run `fsmo transfer` on: the one giving the role, or the one taking it?

**Task 3.** On `dc2`, read the roles, take the PDC emulator, and read them again:

```bash on:dc2
samba-tool fsmo show
samba-tool fsmo transfer --role=pdc -U administrator
samba-tool fsmo show | grep -E "^(Pdc|RidAllocation)"
```

- `fsmo transfer --role=ROLE` moves the role to the DC the command runs on; `--role=all` would move all
  seven (samba-tool(8)). It needs the administrator's password.

### What happened

The roles before, trimmed to the role and the DC, then the transfer and the two roles after it:

```text
SchemaMasterRole owner: CN=NTDS Settings,CN=DC1,…
InfrastructureMasterRole owner: CN=NTDS Settings,CN=DC1,…
RidAllocationMasterRole owner: CN=NTDS Settings,CN=DC1,…
PdcEmulationMasterRole owner: CN=NTDS Settings,CN=DC1,…
DomainNamingMasterRole owner: CN=NTDS Settings,CN=DC1,…
DomainDnsZonesMasterRole owner: CN=NTDS Settings,CN=DC1,…
ForestDnsZonesMasterRole owner: CN=NTDS Settings,CN=DC1,…
FSMO transfer of 'pdc' role successful
RidAllocationMasterRole owner: CN=NTDS Settings,CN=DC1,…
PdcEmulationMasterRole owner: CN=NTDS Settings,CN=DC2,…
```

Only the PDC emulator moved; the relative identifier (RID) master, and the other five, stayed on `dc1`.

The PDC emulator also decides which DC's `SYSVOL` is the master copy: the wiki's rsync workaround pulls
from the PDC emulator. From now on, a `SYSVOL` copy runs from `dc2` (Samba wiki, Rsync based SysVol
replication workaround).

```quiz
question: "dc2 now holds the PDC emulator role. What changes for the SYSVOL copy of ad-domain-second-dc Part 5?"
choices:
  - text: "It must now run from dc2 to dc1: the copy comes from the PDC emulator"
    correct: true
    why: "The wiki's workaround is one-way, from the PDC emulator; a copy the old way would overwrite dc2's changes."
  - text: "Nothing: SYSVOL replicates on its own"
    why: "Samba has no SYSVOL replication; that is why Part 5 copied it."
  - text: "It stops, because only one DC may hold SYSVOL"
    why: "Every DC has a SYSVOL share; only the master copy moves."
```

## Part 4 — dc1 dies: seize, and remove it

### The idea

Before `dc1` can be retired, its disk fails, and it is not coming back. Six roles are on a DC that will
never answer, so they can't be transferred: they are seized. Then its leftovers are removed from the
directory: its server and NT Directory Service (NTDS) Settings objects, its connections, its computer
account and its DNS records, so clients and `dc2` stop trying it (Samba wiki, Demoting a Samba AD DC).

```show
title: "Seizing the roles and removing dc1"
text: "Step through dc1 failing, the seizure on dc2, and the removal of dc1's objects."
simplifies: "The objects removed are grouped; the command lists each one it removes."
scene:
  type: table
  from: "ad-domain-operations, samba-tool fsmo seize and domain demote --remove-other-dead-server on dc2"
tables:
  "the directory, as dc2 sees it":
    columns: [item, state]
    rows:
      - [dc1, "stopped, for good"]
      - [roles on dc2, "1 of 7"]
      - [DC1 server and NTDS Settings, present]
      - [dc1 in the SRV records, listed]
      - [dc1 in dc2's partners, listed]
simulate:
  - caption: "dc1's Samba is stopped and disabled: as far as the network knows, the DC has died."
    mark: {"the directory, as dc2 sees it": {dc1: bad}}
  - caption: "fsmo seize --role=all on dc2: it tries a transfer, gets no answer from dc1, and takes the six roles."
    tables: {"the directory, as dc2 sees it": {set: [[roles on dc2, "7 of 7"]]}}
    mark: {"the directory, as dc2 sees it": {roles on dc2: ok}}
  - caption: "domain demote --remove-other-dead-server=dc1: dc2 deletes dc1's objects and its DNS records."
    tables: {"the directory, as dc2 sees it": {set: [[DC1 server and NTDS Settings, removed], [dc1 in the SRV records, removed]]}}
    mark: {"the directory, as dc2 sees it": {DC1 server and NTDS Settings: ok, dc1 in the SRV records: ok}}
  - caption: "The full showrepl on dc2 still names the deleted dc1 as a partner: dc2's own list of partners was not rebuilt."
    mark: {"the directory, as dc2 sees it": {"dc1 in dc2's partners": bad}}
  - caption: "drs kcc on dc2: the KCC writes the list again from the directory, and the deleted dc1 drops out."
    tables: {"the directory, as dc2 sees it": {set: [["dc1 in dc2's partners", removed]]}}
    mark: {"the directory, as dc2 sees it": {"dc1 in dc2's partners": ok}}
  - caption: "Outcome: one DC, holding everything. The old dc1 must never reach the network again with its old database."
```

**Predict.** After the removal, what will `samba-tool drs showrepl --summary` on `dc2` say?

**Task 4.** On `dc1`, play the failure: stop Samba and keep it from starting again:

```bash on:dc1
systemctl stop samba-ad-dc
systemctl disable samba-ad-dc
```

On `dc2`, seize the remaining roles, remove `dc1`, and look at what is left:

```bash on:dc2
samba-tool fsmo seize --role=all -U administrator
samba-tool fsmo show | cut -d, -f1-2
samba-tool domain demote --remove-other-dead-server=dc1 -U administrator
samba-tool drs showrepl --summary
host -t SRV _ldap._tcp.ad.harbor.test 10.40.0.12
samba-tool drs showrepl | grep -c 'ADEL:'
```

Then have the Knowledge Consistency Checker (KCC) rebuild `dc2`'s list of partners:

```bash on:dc2
export KRB5CCNAME=FILE:/tmp/admin-kcc
kinit administrator
samba-tool drs kcc dc2.ad.harbor.test --use-kerberos=required
kdestroy; unset KRB5CCNAME
sleep 30
samba-tool drs showrepl | grep -c 'ADEL:'
```

- `fsmo seize --role=all` first tries a transfer, and seizes when the holder doesn't answer (Samba wiki,
  Transferring and Seizing FSMO Roles); for the one role `dc2` holds already, it has nothing to do.
- `domain demote --remove-other-dead-server=NAME` removes another DC's objects from the directory, run
  from a DC that works (samba-tool(8); Samba wiki, Demoting a Samba AD DC).
- `cut -d, -f1-2` keeps the role and the DC's name from each long line.
- `showrepl` without `--summary` lists every partner `dc2` pulls from and sends to, by its NTDS Settings
  name. A deleted object's name carries `\0ADEL:` and its globally unique identifier (GUID), as the
  listing below shows; `grep -c 'ADEL:'` counts the lines that name one.
- The KCC on each DC writes that DC's own list of replication partners, which is not replicated
  (Microsoft Learn, How Active Directory Replication Topology Works); `samba-tool drs kcc` runs it now.

### What happened

On `dc1`, `disable` removed the unit's links, so it won't start at boot:

```text
Removed '/etc/systemd/system/samba.service'.
Removed '/etc/systemd/system/multi-user.target.wants/samba-ad-dc.service'.
```

On `dc2`, the seizure, trimmed to its last role, and the roles after it:

```text
…
Attempting transfer...
Transfer unsuccessful, seizing...
Seizing forestdns FSMO role...
FSMO seize of 'forestdns' role successful
SchemaMasterRole owner: CN=NTDS Settings,CN=DC2
InfrastructureMasterRole owner: CN=NTDS Settings,CN=DC2
RidAllocationMasterRole owner: CN=NTDS Settings,CN=DC2
PdcEmulationMasterRole owner: CN=NTDS Settings,CN=DC2
DomainNamingMasterRole owner: CN=NTDS Settings,CN=DC2
DomainDnsZonesMasterRole owner: CN=NTDS Settings,CN=DC2
ForestDnsZonesMasterRole owner: CN=NTDS Settings,CN=DC2
```

For each role `dc2` tried a transfer first, got no answer from the stopped `dc1`, and seized it. The
removal prints one line for each DNS record it changes and each object it removes, for example:

```text
INFO … remove_dc.py #212: updating DC=_ldap._tcp.dc,DC=_msdcs.ad.harbor.test,CN=MicrosoftDNS,DC=ForestDnsZones,DC=ad,DC=harbor,DC=test keeping 1 values, removing 1 values
…
INFO … remove_dc.py #60: Removing Sysvol reference: CN=DC1,CN=ad.harbor.test,CN=Microsoft System Volumes,CN=System,CN=Configuration,DC=ad,DC=harbor,DC=test
…
[ALL GOOD]
…
_ldap._tcp.ad.harbor.test has SRV record 0 100 389 dc2.ad.harbor.test.
```

`keeping 1 values, removing 1 values`: `dc2`'s entry stays in each record, `dc1`'s goes, and DNS lists
one DC. The summary says all is well, but the full list does not agree:

```text
10
```

Ten lines of the full `showrepl` still name the deleted `dc1`, a partner for every partition. One, cut:

```text
DC=DomainDnsZones,DC=ad,DC=harbor,DC=test
	NTDS DN: CN=NTDS Settings\0ADEL:318c16d7-b730-457f-a013-92393101b571,CN=DC1\0ADEL:5a622457-5903-415c-bd02-8a408bb5a351,CN=Servers,…
		DSA object GUID: 318c16d7-b730-457f-a013-92393101b571
```

The KCC run, and the count after it:

```text
Consistency check on dc2.ad.harbor.test successful.
0
```

Written again from the directory, `dc2`'s list is empty until a new DC joins.

```quiz
question: "Next week, someone finds the old dc1 disk, repairs it, and boots the server with its old database. What does the wiki say?"
choices:
  - text: "It must never be connected: its roles were seized and its objects removed, so it would act on a domain that no longer agrees with it"
    correct: true
    why: "Both wiki pages say a DC whose roles were seized, or that was removed remotely, must never reach the network again."
  - text: "Connect it: replication will sort out the differences"
    why: "dc2 no longer has it as a partner, and two DCs would both act as holders of the seized roles."
  - text: "Connect it, then transfer the roles back"
    why: "It is no longer a DC of the domain; its database is stale and its objects are gone."
```

## Part 5 — Build dc1 again

### The idea

A new server takes the name `dc1`. It must start from nothing: no `smb.conf`, no databases, the way the wiki
starts a provision (Samba wiki, Setting up Samba as an Active Directory Domain Controller). It joins the
domain as `dc2` did, pointed at `dc2` for DNS, because `dc2` is the only DC now.

Then it needs what the join doesn't bring: the baseline lines in `smb.conf` from `ad-domain-dns` and
`ad-domain-secure-defaults`, the ID map and `SYSVOL` from the PDC emulator, now `dc2`, and its resolver
pointed at itself first (`ad-domain-second-dc`, Part 5).

```show
title: "dc1, built again"
text: "Step through the rebuilt dc1: empty, joined, given the baseline, the ID map and SYSVOL, then replicating."
simplifies: "The join's own log is left out; it is the same as dc2's in ad-domain-second-dc."
scene:
  type: table
  from: "ad-domain-operations, samba-tool domain join, testparm, rsync and drs showrepl on dc1"
tables:
  "dc1":
    columns: [piece, state]
    rows:
      - [Samba files, "old, stale"]
      - [domain database, none]
      - [baseline in smb.conf, none]
      - [SYSVOL, empty]
      - [replication with dc2, none]
simulate:
  - caption: "The old smb.conf and every database go: the old dc1 must never come back, and this is a new DC."
    tables: {"dc1": {set: [[Samba files, removed]]}}
  - caption: "samba-tool domain join ad.harbor.test DC, with dc2 as the name server. dc1 gets a new NTDS Settings object, newer than dc2's."
    tables: {"dc1": {set: [[domain database, "a copy, from dc2"]]}}
    mark: {"dc1": {domain database: ok}}
  - caption: "The join wrote a new smb.conf: the forwarder, AES only, no NTLM and the audit log go back in by hand."
    tables: {"dc1": {set: [[baseline in smb.conf, "added again"]]}}
    mark: {"dc1": {baseline in smb.conf: ok}}
  - caption: "The ID map and SYSVOL come from dc2, the PDC emulator now; sysvolreset sets the permissions."
    tables: {"dc1": {set: [[SYSVOL, "dc2's copy"]]}}
    mark: {"dc1": {SYSVOL: ok}}
  - caption: "Samba starts; dc1 asks itself first for DNS. showrepl --summary: [ALL GOOD]."
    tables: {"dc1": {set: [[replication with dc2, "both ways"]]}}
    mark: {"dc1": {replication with dc2: ok}}
```

**Predict.** After the join, which DC holds the seven roles?

**Task 5.** On `dc1`, remove the old Samba files, point the resolver at `dc2`, and join. The join signs in
with the administrator's ticket:

```bash on:dc1
rm -f /etc/samba/smb.conf
rm -rf /var/lib/samba/private/* /var/lib/samba/sysvol/* /var/cache/samba/*
find /var/lib/samba -maxdepth 1 \( -name '*.tdb' -o -name '*.ldb' \) -delete
printf 'nameserver 10.40.0.12\nsearch ad.harbor.test\n' > /etc/resolv.conf
export KRB5CCNAME=FILE:/tmp/admin-join
kinit administrator
samba-tool domain join ad.harbor.test DC --use-kerberos=required --dns-backend=SAMBA_INTERNAL \
  --option='interfaces = lo eth1' --option='bind interfaces only = yes' \
  --option='idmap_ldb:use rfc2307 = yes'
kdestroy; unset KRB5CCNAME
cp /var/lib/samba/private/krb5.conf /etc/krb5.conf
```

- `rm` and `find ... -delete` remove the old configuration, the databases in `private`, `SYSVOL`, and the
  `.tdb` and `.ldb` files Samba keeps in `/var/lib/samba` and `/var/cache/samba`.
- The join's options are `dc2`'s from `ad-domain-second-dc`, Part 1, with one change: NTLM is off on
  `dc2` since `ad-domain-secure-defaults`, so a join that sends the password is refused. The test run
  showed it: `LDAP_INVALID_CREDENTIALS`, `data 418`. `kinit` first, then `--use-kerberos=required`
  signs the join in with the ticket (samba-tool(8)).
- `/etc/krb5.conf` is the old DC's, and still names the realm, so `kinit` finds `dc2` through DNS.

Put the office's settings back into the new `smb.conf`: the forwarder from `ad-domain-dns`, then AES only,
no NTLM and the audit log from `ad-domain-secure-defaults`. The join set a forwarder of its own; it goes first:

```bash on:dc1
sed -i '/^[[:space:]]*dns forwarder[[:space:]]*=/d' /etc/samba/smb.conf
sed -i '/^\[global\]/a \	dns forwarder = 10.40.0.2\n\tkdc supported enctypes = aes256-cts-hmac-sha1-96 aes128-cts-hmac-sha1-96\n\tkdc default domain supported enctypes = aes256-cts-hmac-sha1-96 aes128-cts-hmac-sha1-96\n\tntlm auth = disabled\n\tlog level = 1 auth_json_audit:3@/var/log/samba/audit-auth.log dsdb_json_audit:5@/var/log/samba/audit-dsdb.log' /etc/samba/smb.conf
testparm -s 2>/dev/null | grep -E "forwarder|enctypes|ntlm"
grep -n "log level" /etc/samba/smb.conf
```

- `sed -i '/PATTERN/d'` deletes the matching line; `'/^\[global\]/a TEXT'` adds the lines after
  `[global]`, `\t` a tab and `\n` a new line (sed(1)).

Then the ID map and `SYSVOL`, from `dc2` this time, before Samba starts:

```bash on:dc2
python3 -c 'import shutil, tdb; db = tdb.Tdb("/var/lib/samba/private/idmap.ldb"); db.read_lock_all(); shutil.copyfile("/var/lib/samba/private/idmap.ldb", "/root/idmap.ldb.copy"); db.read_unlock_all()'
```

```bash on:dc1
scp root@dc2.ad.harbor.test:/root/idmap.ldb.copy /var/lib/samba/private/idmap.ldb
rsync -XAavz --delete-after root@dc2.ad.harbor.test:/var/lib/samba/sysvol/ /var/lib/samba/sysvol/
systemctl unmask samba-ad-dc
systemctl enable --now samba-ad-dc
net cache flush
samba-tool ntacl sysvolreset
printf 'nameserver 10.40.0.11\nnameserver 10.40.0.12\nsearch ad.harbor.test\n' > /etc/resolv.conf
samba_dnsupdate --verbose 2>&1 | tail -5
host -t SRV _ldap._tcp.Default-First-Site-Name._sites.ad.harbor.test 10.40.0.11
samba-tool drs showrepl --summary
samba-tool fsmo show | cut -d, -f1-2
```

- The same steps as Part 5 of `ad-domain-second-dc`, in the other direction: `dc2` holds the PDC
  emulator role now.
- `systemctl enable --now` both starts Samba and undoes the `disable` of Part 4.
- `samba_dnsupdate --verbose` checks every DNS record this DC should have, its site's service records among
  them, and adds what is missing; Samba runs it every 10 minutes on its own (Samba wiki, Active Directory
  Sites). Running it now doesn't wait for that. `tail -5` keeps its last lines.

**Task 6.** `dc1`'s own DNS lists it now. DNS data lives in the directory, in the `DomainDnsZones` and
`ForestDnsZones` partitions, so `dc2` lists the new records only once it has replicated them from `dc1`.
On `dc2`, see what it pulls, and make it pull one partition from `dc1`:

```bash on:dc2
samba-tool drs showrepl | sed -n '/INBOUND/,/OUTBOUND/p' | grep -c 'DC1 via RPC'
export KRB5CCNAME=FILE:/tmp/admin-repl
kinit administrator
samba-tool drs replicate dc2.ad.harbor.test dc1.ad.harbor.test CN=Configuration,DC=ad,DC=harbor,DC=test --use-kerberos=required
grep 'Failed to bind' /var/log/samba/log.samba | tail -1 | tr ',' '\n' | grep -E 'Failed|krb5|principal|NT_STATUS'
```

- `sed -n '/INBOUND/,/OUTBOUND/p'` keeps the partners `dc2` pulls from; `grep -c` counts the ones that
  are the new `dc1`.
- `drs replicate DEST SOURCE PARTITION` has `DEST` pull the partition from `SOURCE` now
  (samba-tool(8)).
- `tr ',' '\n'` puts each comma-separated field of the long log line on its own line, and `grep -E`
  keeps four of them.

Restart Samba on `dc2`, then pull all five partitions, the domain, `Configuration`, `Schema` and the two
DNS partitions, and look again:

```bash on:dc2
systemctl restart samba-ad-dc
sleep 20
for nc in CN=Configuration CN=Schema,CN=Configuration DC=DomainDnsZones DC=ForestDnsZones; do
  samba-tool drs replicate dc2.ad.harbor.test dc1.ad.harbor.test "$nc,DC=ad,DC=harbor,DC=test" --use-kerberos=required
done
samba-tool drs replicate dc2.ad.harbor.test dc1.ad.harbor.test DC=ad,DC=harbor,DC=test --use-kerberos=required
kdestroy; unset KRB5CCNAME
samba-tool drs showrepl | sed -n '/INBOUND/,/OUTBOUND/p' | grep -E 'DC1 via RPC|Last attempt'
host -t SRV _ldap._tcp.Default-First-Site-Name._sites.ad.harbor.test 10.40.0.12
```

### What happened

On `dc1`, the baseline is back, and `fsmo show` names `DC2` for all seven roles, as before the join:

```text
	dns forwarder = 10.40.0.2
	kdc default domain supported enctypes = 24
	kdc supported enctypes = 24
	ntlm auth = disabled
7:	log level = 1 auth_json_audit:3@/var/log/samba/audit-auth.log dsdb_json_audit:5@/var/log/samba/audit-dsdb.log
…
SchemaMasterRole owner: CN=NTDS Settings,CN=DC2
InfrastructureMasterRole owner: CN=NTDS Settings,CN=DC2
RidAllocationMasterRole owner: CN=NTDS Settings,CN=DC2
PdcEmulationMasterRole owner: CN=NTDS Settings,CN=DC2
DomainNamingMasterRole owner: CN=NTDS Settings,CN=DC2
DomainDnsZonesMasterRole owner: CN=NTDS Settings,CN=DC2
ForestDnsZonesMasterRole owner: CN=NTDS Settings,CN=DC2
```

`SYSVOL` holds the two default policies again, `{31B2F340-…}` and `{6AC1786C-…}`, and `wbinfo -S` gives
alice the same ID, `10101`, on `dc1` and on `dc2`: the ID map came over.

`samba_dnsupdate`'s first run found `dc1`'s records missing, the site's among them: the join had added
its address record, not its service records. Its log, cut down:

```text
Lookup of _ldap._tcp.ad.harbor.test. succeeded, but we failed to find a matching DNS entry for SRV _ldap._tcp.ad.harbor.test dc1.ad.harbor.test 389
need update: SRV _ldap._tcp.ad.harbor.test dc1.ad.harbor.test 389
```

A second run printed `No DNS updates needed`, and `dc1`'s own DNS server lists it for its site:

```text
_ldap._tcp.Default-First-Site-Name._sites.ad.harbor.test has SRV record 0 100 389 dc2.ad.harbor.test.
_ldap._tcp.Default-First-Site-Name._sites.ad.harbor.test has SRV record 0 100 389 dc1.ad.harbor.test.
```

Asked at `dc2` at the same moment, the name still listed `dc2` alone.

`dc2` had no partner for the new `dc1` yet (in another test run it had all five, and failed the same
way). The pull failed, and the log says why: the bind to `dc1` with Kerberos failed.

```text
0
ERROR(<class 'samba.drs_utils.drsException'>): DsReplicaSync failed - drsException: DsReplicaSync failed (31, 'WERR_GEN_FAILURE')
  Failed to bind to uuid e3514235-4b06-11d1-ab04-00c04fc2dcd2 for ncacn_ip_tcp:10.40.0.11[49153
krb5
target_principal=GC/dc1.ad.harbor.test/ad.harbor.test
localaddress=10.40.0.12] NT_STATUS_UNSUCCESSFUL
```

In the test runs, retries, a full sync and a KCC run failed the same way. After the restart, every
pull worked:

```text
Replicate from dc1.ad.harbor.test to dc2.ad.harbor.test was successful.
…
	Default-First-Site-Name\DC1 via RPC
		Last attempt @ Sat Dec 26 09:18:10 2026 UTC was successful
…
_ldap._tcp.Default-First-Site-Name._sites.ad.harbor.test has SRV record 0 100 389 dc2.ad.harbor.test.
_ldap._tcp.Default-First-Site-Name._sites.ad.harbor.test has SRV record 0 100 389 dc1.ad.harbor.test.
```

`dc2`'s DNS lists both DCs for the site now. The new `dc1` has the old one's names but a new account
and new keys, and `dc2`'s Samba had run since before the rebuild. The test runs show that the restart
fixed it, not which piece of the old state was in the way.

`showrepl --summary` printed `[ALL GOOD]` when the lab's check ran it. Right after the start, in one test
run, it failed to sign in instead:

```text
… NT_STATUS_LOGON_FAILURE
ERROR(<class 'samba.drs_utils.drsException'>): DRS connection to dc1.ad.harbor.test failed - …
```

Both came from the same build of `dc1`, minutes apart. So if it fails, wait a minute and run it again
before you look for a fault.

```quiz
question: "dc1 is a DC again. Should the roles go back to it?"
choices:
  - text: "Not by habit: they can stay on dc2. Move them with fsmo transfer only if you plan to, and move the SYSVOL copy with the PDC emulator"
    correct: true
    why: "Any DC may hold the roles; what matters is that the holder runs and everyone knows it. A transfer is the safe way when both DCs run (Samba wiki)."
  - text: "Yes, by seizing them on dc1"
    why: "dc2 is running: seizing is only for a holder that will never come back."
  - text: "They moved back by themselves when dc1 joined"
    why: "A join moves no roles; fsmo show on dc1 still names DC2."
```

## Summary

- You took an online backup from the admin workstation, over directory replication, so that the copy isn't
  lost with the DC it protects. It holds every password hash, so only the domain's administrators may read
  it.
- You tested the backup by restoring it to a folder and reading it, without ever starting it. Two copies of
  the same domain database must not run at once.
- A restore for real makes one new DC with a new name. The old DCs are stopped first and are joined to it
  again afterwards.
- A role is transferred while its holder still runs, and seized only when the holder will never come back.
- A dead DC is removed from the directory by a DC that works, and must never be connected to the network
  again.
- A rebuilt DC joins like a new one. Its settings, ID map, system volume (SYSVOL) and resolver don't come
  with the join, so you put them back by hand.
- After the rebuild, pulls from the new DC failed until Samba was restarted on the other one.
- The replication summary can say all is well while the full list still names a dead partner, so read the
  full list too.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Online backup | a clone of a running DC's database, taken over directory replication | Two kinds of backup |
| Offline backup | a copy of the local DC's files, with replication metadata an online backup leaves out | Two kinds of backup |
| Restore | unpacking a backup as the database of one new DC, with a name the domain doesn't have | A restore makes a new DC |
| Transfer | moving a role while its holder still runs | Transfer, seize, remove |
| Seize | taking a role whose holder will never come back | Transfer, seize, remove |
| Demote | retiring a DC, or removing a dead one's objects from the directory | Transfer, seize, remove |
| PDC emulator | the role of the domain's time source and of the DC that gets password changes first | Part 3 — Move the PDC emulator, while dc1 still runs |
| Knowledge Consistency Checker (KCC) | the process that writes a DC's own list of replication partners | Part 4 — dc1 dies: seize, and remove it |

## Verify

```console
labctl check ad-domain-operations
```

## Security lens

- **A backup is the domain.** It holds every password hash and the `krbtgt` key. Keep it off the DCs,
  readable by the domain's administrators only, and test it restored to disk, never started on the office's local area network (LAN).
- **A seized or removed DC stays off the network.** Wipe its disk before the server is used again, as
  Part 5 did. Two DCs that both act as a role holder corrupt the domain.
- **A rebuilt server misses its baseline.** The join wrote a new `smb.conf`: without the lines you added
  back, the new `dc1` would have answered NTLM and handed out Rivest Cipher 4 (RC4) tickets. Keep the baseline in a file you
  can apply, and check it after every rebuild.
- **Root keys between DCs.** The `scp` and `rsync` of Part 5 used the lab's key for root on each DC. In
  production, keep such a key to the one copy job, or pull with an rsync daemon and its own password, as
  the wiki's workaround does.

## Further consideration

1. The online backup ran over the network as the administrator. Which account would you rather give a
   nightly backup job, and what must that account be allowed to do?
2. The backup file holds every password hash. Where would you keep a copy that survives the office
   burning down, and how would you protect it?
3. In Part 4 you removed `dc1` while it was stopped. If it had been a live DC to retire, which command
   would you have run instead, and on which machine?
4. Members such as `srv1` still list `10.40.0.11` first in their resolver. What did they wait for while
   `dc1` was down, and what would you change on a member to make that wait shorter?

## Reference

- [Samba wiki: Back up and Restoring a Samba AD DC](https://wiki.samba.org/index.php/Back_up_and_Restoring_a_Samba_AD_DC):
  `backup online` takes a clone of a running DC, `backup offline`, `backup restore`
  (`--newservername`, `--targetdir`), not safe to run Samba on a restored backup while the old DCs run,
  testing a backup with `ldbsearch`, rejoining the old DCs, `private/tls` not in the backup
- [Samba wiki: Transferring and Seizing FSMO Roles](https://wiki.samba.org/index.php/Transferring_and_Seizing_FSMO_Roles):
  the seven roles, prefer a transfer, seize only for a DC that won't come back, never reconnect it
- [Samba wiki: Demoting a Samba AD DC](https://wiki.samba.org/index.php/Demoting_a_Samba_AD_DC):
  demoting a live DC after its roles move, `--remove-other-dead-server` after seizing, what it removes,
  never reconnect a DC removed that way
- [Samba wiki: Joining a Samba DC to an Existing Active Directory](https://wiki.samba.org/index.php/Joining_a_Samba_DC_to_an_Existing_Active_Directory):
  the resolver during and after the join, `idmap.ldb` from the PDC emulator, `net cache flush`,
  `ntacl sysvolreset`
- [Samba wiki: Rsync based SysVol replication workaround](https://wiki.samba.org/index.php/Rsync_based_SysVol_replication_workaround):
  one way, from the PDC emulator, `rsync -XAavz --delete-after`
- [Samba wiki: Active Directory Sites](https://wiki.samba.org/index.php/Active_Directory_Sites):
  `samba_dnsupdate` runs every 10 minutes, and `--verbose` runs it now
- [Samba wiki: Setting up Samba as an Active Directory Domain Controller](https://wiki.samba.org/index.php/Setting_up_Samba_as_an_Active_Directory_Domain_Controller):
  remove `smb.conf` and the databases before a DC is set up
- [samba-tool(8), Samba 4.22](https://www.samba.org/samba/docs/4.22/man-html/samba-tool.8.html):
  `domain backup online|restore`, `fsmo show|transfer|seize`, `domain demote`, `domain join`,
  `drs showrepl`, `drs kcc`, `drs replicate`, `ntacl sysvolreset`
- [Microsoft Learn: How Active Directory Replication Topology Works](https://learn.microsoft.com/en-us/previous-versions/windows/it-pro/windows-server-2003/cc755994(v=ws.10)):
  the KCC writes each DC's own, nonreplicated list of partners to pull from, and reconfigures as
  conditions change
- [ldbsearch(1)](https://manpages.debian.org/trixie/ldb-tools/ldbsearch.1.en.html)
- [net(8)](https://www.samba.org/samba/docs/4.22/man-html/net.8.html): `cache flush`
- [rsync(1)](https://manpages.debian.org/trixie/rsync/rsync.1.en.html)
- [tar(1)](https://manpages.debian.org/trixie/tar/tar.1.en.html): `-t`, `-j`, `-f`
- [sed(1)](https://manpages.debian.org/trixie/sed/sed.1.en.html): `-i`, `d`, `a`
