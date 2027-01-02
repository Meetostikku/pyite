# Who may sign in to the servers: a Group Policy

## Introduction

**What this lab is about.** `ad-primer` tells the story of Active Directory (AD) and explains, in its Part 6,
Group Policy: settings for computers and users that the domain keeps and hands out. In this lab a Linux
server follows one.

**The problem it solves.** Harbor will have more Linux servers than `srv1`. Today the rule of who may sign in to a server lives in each
server's `sssd.conf`, and a change means editing every one of them. Windows domains keep that rule in the
domain instead: a Group Policy Object (GPO), linked to the organizational unit (OU) the servers' computer accounts sit in. The System Security Services Daemon (SSSD) can read
the same policy.

**Where this lab fits.** This is the ninth lab of the `ad-domain` series, in the module "Active Directory on
Samba", after `ad-domain-operations`, which left every role on `dc2`. It replaces the rule of who may log in
that `ad-domain-join-linux` wrote into `srv1`'s own file. Next, `ad-domain-sites` adds a branch office.

## Before you start

- `ad-primer`, Part 6: Group Policy, what a Group Policy Object (GPO) is and where it lives.
- `ad-domain-join-linux`: `srv1` joined to the domain with System Security Services Daemon (SSSD), and its
  rule of who may sign in, `simple_allow_groups = staff@ad.harbor.test`, in its own `sssd.conf` (Part 4).
- `ad-domain-users-ous`: the organizational units (OU), `OU=Servers` among them, and the users: alice is
  staff, dave a contractor.
- `ad-domain-operations`: `dc2` holds every role now, the primary domain controller (PDC) emulator among
  them, and `SYSVOL` is copied from it to `dc1` by hand.

## Scenario

You create a GPO for Harbor's servers that lets staff sign in, try it on `srv1` in a mode that only reports,
and then enforce it: dave, the contractor, is turned away at the console and over the Secure Shell (SSH),
and alice still gets in.

| Node | Address | Role today |
|---|---|---|
| `dc2` | `10.40.0.12` | the PDC emulator: the GPO is made and edited here |
| `dc1` | `10.40.0.11` | the other domain controller (DC); it gets a copy of `SYSVOL` |
| `srv1` | `10.40.0.21` | the Linux server the policy is for |
| `ws1` | `10.40.0.31` | the admin workstation: the SSH tests start here |
| `fs1`, `ns1`, `sw1` | | the file server, the outside name server and the switch |

**Lab credentials** (lab-local test values): the domain `administrator` `Harbor-Admin-2026`; alice
`Alice-2026`, dave `Dave-2026`.

> **What's real here.** Samba 4.22.11 and SSSD from Debian 13's packages. Windows admins edit a GPO in
> the Group Policy Management Editor; with no Windows machine here, you write its one file by hand, in the
> format Microsoft's specification gives. SSSD reads it the same way either way.

## Concepts for this lab

### A GPO is an object and a folder

A GPO has two halves: an object in the directory, under `CN=Policies,CN=System`, named by a globally
unique identifier (GUID), and a folder of the same name in `SYSVOL`, the share every DC serves. It applies
to the computers in the site, domain or OU it is linked to; the link is the OU's `gPLink` attribute
(Microsoft Learn, Group Policy overview). `samba-tool gpo create` makes both halves, and `gpo setlink`
links it (samba-tool(8)).

### Logon rights, and how SSSD reads them

Logon rights are security settings. Microsoft's Group Policy security extension keeps them in one file
of the GPO's folder, `Machine/Microsoft/Windows NT/SecEdit/GptTmpl.inf`, in a `[Privilege Rights]`
section that names each right and the security identifiers (SID) it is given to. The GPO object's
`gPCMachineExtensionNames` lists the extension's two GUIDs, so clients know to read the file (Microsoft, Group Policy: Security Protocol Extension).

With `access_provider = ad`, SSSD checks, at every login, the GPOs linked to the host. A login over SSH is a
remote interactive one and reads `SeRemoteInteractiveLogonRight`; `login` and `su`, the console, read
`SeInteractiveLogonRight`.

If a GPO names anyone for that right, only those named, or their groups, get in (sssd-ad(5)). Its mode,
`ad_gpo_access_control`, is `enforcing` by default; `permissive` only writes to the system log who would
have been refused (same page).

The man page explains why permissive exists: once enforcing is on, users "that were previously allowed logon
access" may be refused, so an administrator can run permissive first and read the log.

It also says what happens to a Pluggable Authentication Modules (PAM) service that none of SSSD's GPO
options name: the default right for it is deny
([sssd-ad(5)](https://manpages.debian.org/trixie/sssd-ad/sssd-ad.5.en.html)).

## Part 1 — A GPO for the servers' OU

### The idea

The GPO is made on `dc2`: the Samba wiki edits Group Policy on the PDC emulator and copies `SYSVOL` from
it (Samba wiki, Rsync based SysVol replication workaround). It applies to the computers of
`OU=Servers`, so `srv1`'s computer account moves there from `CN=Computers`, the default container a join
uses.

```show
title: "A GPO linked to OU=Servers"
text: "Step through making the GPO on dc2, linking it, and moving srv1's computer account under it."
simplifies: "The GPO's permissions, Authenticated Users with Read and Apply, are left out."
scene:
  type: table
  from: "ad-domain-gpo, samba-tool gpo create, gpo setlink and computer move on dc2"
tables:
  "the domain":
    columns: [piece, state]
    rows:
      - [GPO object, none]
      - [GPO folder in SYSVOL, none]
      - [link on OU=Servers, none]
      - [SRV1 account, CN=Computers]
simulate:
  - caption: "gpo create writes the object under CN=Policies and its folder in dc2's SYSVOL, both named by one new GUID."
    tables: {"the domain": {set: [[GPO object, "{GUID}, version 0"], [GPO folder in SYSVOL, "on dc2 only"]]}}
    mark: {"the domain": {GPO object: ok}}
  - caption: "gpo setlink adds the GPO to the gPLink attribute of OU=Servers."
    tables: {"the domain": {set: [[link on OU=Servers, "Harbor Servers Logon"]]}}
    mark: {"the domain": {link on OU=Servers: ok}}
  - caption: "computer move puts SRV1 under OU=Servers: the GPO now applies to it."
    tables: {"the domain": {set: [[SRV1 account, OU=Servers]]}}
    mark: {"the domain": {SRV1 account: ok}}
  - caption: "Outcome: the policy is in place and empty. Nothing changes on srv1 yet."
```

**Predict.** The GPO is linked, and `srv1` is under it. Is anyone refused at `srv1` now?

**Task 1.** On `dc2`, as root, get an administrator ticket, as NT LAN Manager (NTLM) is off since `ad-domain-secure-defaults`;
create the GPO, link it and move `srv1`:

```bash on:dc2
export KRB5CCNAME=FILE:/tmp/admin-gpo
kinit administrator
samba-tool gpo create "Harbor Servers Logon" -H ldap://dc2.ad.harbor.test --use-kerberos=required
G=$(samba-tool gpo listall | awk '/^GPO/ {g=$3} /^display name *: Harbor Servers Logon$/ {print g}')
echo $G
samba-tool gpo setlink OU=Servers,DC=ad,DC=harbor,DC=test "$G" -H ldap://dc2.ad.harbor.test --use-kerberos=required
samba-tool computer move SRV1 OU=Servers,DC=ad,DC=harbor,DC=test -H ldap://dc2.ad.harbor.test --use-kerberos=required
samba-tool gpo getlink OU=Servers,DC=ad,DC=harbor,DC=test -H ldap://dc2.ad.harbor.test --use-kerberos=required
```

- `gpo listall` prints each GPO as a `GPO :` line with its GUID, then its `display name`; the `awk`
  keeps the GUID of the one named Harbor Servers Logon in `$G` (awk(1)).
- `gpo setlink DN GPO` links the GPO to that container; `computer move NAME DN` moves the computer
  account (samba-tool(8)).
- Keep this shell open: Task 2 uses `$G`.

### What happened

`gpo create` names the new GPO by a GUID of its own; `listall` then shows it with the two default ones,
each at version 0. The link and the move, as `getlink` and the directory show them:

```text
GPO          : {CA430988-14E5-4927-83DC-CA373DA5D2B0}
display name : Harbor Servers Logon
path         : \\ad.harbor.test\sysvol\ad.harbor.test\Policies\{CA430988-14E5-4927-83DC-CA373DA5D2B0}
dn           : CN={CA430988-14E5-4927-83DC-CA373DA5D2B0},CN=Policies,CN=System,DC=ad,DC=harbor,DC=test
version      : 0
flags        : NONE
…
GPO(s) linked to DN OU=Servers,DC=ad,DC=harbor,DC=test
    GPO     : {CA430988-14E5-4927-83DC-CA373DA5D2B0}
    Name    : Harbor Servers Logon
    Options : NONE
dn: CN=SRV1,OU=Servers,DC=ad,DC=harbor,DC=test
```

Your GUID differs. In `SYSVOL`, the GPO's folder holds an empty `Machine` and `User` folder and a
`GPT.INI` that says `Version=0`. Nothing changed on `srv1`: it still decides with `simple`, and doesn't
read GPOs at all.

```quiz
question: "Why does srv1's computer account have to move, when the users who sign in to it are in OU=Staff?"
choices:
  - text: "SSSD reads the GPOs linked to the host, and the host is the computer account"
    correct: true
    why: "Logon rights are computer settings: they apply where the computer's account is (sssd-ad(5))."
  - text: "A GPO can only be linked to an OU with computers in it"
    why: "A GPO can be linked to any site, domain or OU; it applies to what is under the link."
  - text: "It doesn't: the link on OU=Servers applies to the whole domain"
    why: "A link on an OU applies to the objects in that OU, not to the rest of the domain."
```

## Part 2 — The logon rights, in SYSVOL

### The idea

Now the content. The template gives both logon rights to the group `staff`, by its SID with a `*` in front,
the form the specification uses for a SID (Microsoft, Group Policy: Security Protocol Extension, Privilege
Rights).

Two more changes tell clients there is something to read: the version, in the folder's `GPT.INI` and on the
object, goes from 0 to 1, and `gPCMachineExtensionNames` names the security extension. SSSD keeps a copy of
each GPO's files and fetches them again only when the version in `GPT.INI` is higher than its copy's (SSSD
source, `ad_gpo.c`).

Last, both halves must reach `dc1`, and they travel by two different roads:

- **The object** is in the directory, and directory replication, the directory replication service (DRS),
  carries it, with the link on `OU=Servers` and `srv1`'s move. But `dc1` pulls changes from `dc2` on its
  own schedule, not the moment they are made, so for a while after an edit the two DCs can differ.
  `samba-tool drs replicate DEST SOURCE PARTITION` has the destination DC pull that partition from the
  source now (samba-tool(8)).
- **The folder** is in `SYSVOL`, and nothing carries it: Samba "doesn't support SysVol replication"
  (Samba wiki, SysVol replication (DFS-R), Distributed File System Replication). The wiki's simplest
  workaround makes one DC, the PDC emulator a good choice, the place of every GPO edit, and copies its
  `SYSVOL` one way to the others with `rsync -XAavz --delete-after` (Samba wiki, Rsync based SysVol
  replication workaround). After a copy, `samba-tool ntacl sysvolreset` sets the folder's permissions
  again (`ad-domain-second-dc`, Part 5).

Why both, and on both DCs? SSSD asks the DC it is bound to for the list of GPOs, over the Lightweight
Directory Access Protocol (LDAP), and then fetches each GPO's files over Server Message Block (SMB), the
file-sharing protocol, from that same DC: it puts the host name of its LDAP server in place of the domain
name in the GPO's path (SSSD source, `ad_gpo.c`, `ad_gpo_extract_smb_components`).

It finds its DC through the Domain Name System (DNS), as `srv1`'s `sssd.conf` names no `ad_server`
(sssd-ad(5)), so either one may be the one.

And a DC that doesn't have the GPO yet isn't an error to SSSD: "when no applicable GPOs are found the users
are allowed access" (sssd-ad(5), `ad_gpo_implicit_deny`).

```show
title: "The GPO's content, on both DCs"
text: "Step through the template, the version, and how the object and the folder each reach dc1."
simplifies: "The template's [Unicode] and [Version] lines are left out."
scene:
  type: table
  from: "ad-domain-gpo, GptTmpl.inf, GPT.INI, ldbmodify and drs replicate on dc2, rsync on dc1"
tables:
  "Harbor Servers Logon":
    columns: [piece, state]
    rows:
      - [GptTmpl.inf, none]
      - [version, "0"]
      - [extension names, none]
      - [object on dc1, none]
      - [copy on dc1, none]
simulate:
  - caption: "GptTmpl.inf, [Privilege Rights]: SeInteractiveLogonRight and SeRemoteInteractiveLogonRight, each = *<staff's SID>."
    tables: {"Harbor Servers Logon": {set: [[GptTmpl.inf, "two rights, to staff"]]}}
    mark: {"Harbor Servers Logon": {GptTmpl.inf: ok}}
  - caption: "Version=1 in GPT.INI and versionNumber 1 on the object, with the security extension's two GUIDs."
    tables: {"Harbor Servers Logon": {set: [[version, "1"], [extension names, "security extension"]]}}
    mark: {"Harbor Servers Logon": {version: ok}}
  - caption: "dc1 may not have pulled from dc2 yet: a server bound to dc1 would find no GPO there, and SSSD allows access when no GPO applies."
    mark: {"Harbor Servers Logon": {object on dc1: warn}}
  - caption: "drs replicate: dc1 pulls the domain partition from dc2 now. The object, the link and SRV1's move arrive."
    tables: {"Harbor Servers Logon": {set: [[object on dc1, "version 1"]]}}
    mark: {"Harbor Servers Logon": {object on dc1: ok}}
  - caption: "The object names a folder dc1 doesn't have: DRS carries no files. dc1 pulls dc2's SYSVOL with rsync, and sysvolreset sets its permissions."
    tables: {"Harbor Servers Logon": {set: [[copy on dc1, "same files"]]}}
    mark: {"Harbor Servers Logon": {copy on dc1: ok}}
  - caption: "Outcome: whichever DC srv1 asks, it finds the same policy at version 1."
```

**Predict.** If you wrote the template but left the version at 0, what would a client that had already
read the empty GPO do?

**Task 2.** On `dc2`, in the shell from Task 1, write the files and raise the version:

```bash on:dc2
D=/var/lib/samba/sysvol/ad.harbor.test/Policies/$G
SID=$(wbinfo --name-to-sid='HARBOR\staff' | cut -d' ' -f1)
echo $SID
mkdir -p "$D/Machine/Microsoft/Windows NT/SecEdit"
printf '[Unicode]\r\nUnicode=yes\r\n[Version]\r\nsignature="$CHICAGO$"\r\nRevision=1\r\n[Privilege Rights]\r\nSeInteractiveLogonRight = *%s\r\nSeRemoteInteractiveLogonRight = *%s\r\n' "$SID" "$SID" > "$D/Machine/Microsoft/Windows NT/SecEdit/GptTmpl.inf"
printf '[General]\r\nVersion=1\r\n' > "$D/GPT.INI"
printf 'dn: CN=%s,CN=Policies,CN=System,DC=ad,DC=harbor,DC=test\nchangetype: modify\nreplace: gPCMachineExtensionNames\ngPCMachineExtensionNames: [{827D319E-6EAC-11D2-A4EA-00C04F79F83A}{803E14A0-B4FB-11D0-A0D0-00A0C90F574B}]\n-\nreplace: versionNumber\nversionNumber: 1\n' "$G" > /tmp/gpo-version.ldif
ldbmodify -H ldap://dc2.ad.harbor.test --use-kerberos=required /tmp/gpo-version.ldif
samba-tool ntacl sysvolreset
```

- `wbinfo --name-to-sid` looks up a name's SID through `winbindd` (wbinfo(1)).
- The file's lines end in a carriage return and a line feed, `\r\n`, as on Windows; the sections and the
  `signature` line are the ones the specification gives (Microsoft, Group Policy: Security Protocol Extension).
- The LDAP Data Interchange Format (LDIF) file replaces two attributes of the GPO object; `-` separates
  the two changes (ldbmodify(1)).

**Predict.** The GPO is at version 1 on `dc2`. Ask `dc1`'s own database for it: is it there, and at
which version?

On `dc1`, look, then on `dc2`, have `dc1` pull the domain partition from `dc2`, and look again:

```bash on:dc1
ldbsearch -H /var/lib/samba/private/sam.ldb -b CN=Policies,CN=System,DC=ad,DC=harbor,DC=test "(displayName=Harbor Servers Logon)" cn versionNumber
```

```bash on:dc2
samba-tool drs replicate dc1.ad.harbor.test dc2.ad.harbor.test DC=ad,DC=harbor,DC=test --use-kerberos=required
kdestroy
```

```bash on:dc1
ldbsearch -H /var/lib/samba/private/sam.ldb -b CN=Policies,CN=System,DC=ad,DC=harbor,DC=test "(displayName=Harbor Servers Logon)" cn versionNumber
```

- `ldbsearch -H` on the database file reads `dc1`'s own copy of the directory, not what another DC
  says (ldbsearch(1)).
- `drs replicate DEST SOURCE PARTITION` asks `DEST` to pull the changes of that partition from
  `SOURCE`; `DC=ad,DC=harbor,DC=test` is the domain partition, where the GPO object, the link and the
  computer accounts live (samba-tool(8)).

Then on `dc1`, pull `dc2`'s `SYSVOL`, as in `ad-domain-operations`, Part 5:

```bash on:dc1
rsync -XAavz --delete-after root@dc2.ad.harbor.test:/var/lib/samba/sysvol/ /var/lib/samba/sysvol/
samba-tool ntacl sysvolreset
```

### What happened

On `dc2`, staff's SID, the template as written, the version and the object:

```text
S-1-5-21-97719336-1792942030-1862972689-1103 SID_DOM_GROUP (2)
[Unicode]
Unicode=yes
[Version]
signature="$CHICAGO$"
Revision=1
[Privilege Rights]
SeInteractiveLogonRight = *S-1-5-21-97719336-1792942030-1862972689-1103
SeRemoteInteractiveLogonRight = *S-1-5-21-97719336-1792942030-1862972689-1103
[General]
Version=1
dn: CN={CA430988-14E5-4927-83DC-CA373DA5D2B0},CN=Policies,CN=System,DC=ad,DC=harbor,DC=test
gPCMachineExtensionNames: [{827D319E-6EAC-11D2-A4EA-00C04F79F83A}{803E14A0-B4F…
versionNumber: 1
```

`SID_DOM_GROUP` says the SID is a domain group's.

Whether `dc1` had the GPO before the pull depends on when it last pulled from `dc2` on its own. In one test
run it had it four minutes after Task 1. In another it still had no GPO named Harbor Servers Logon after all
four tasks, and `srv1`, bound to `dc1` by then, let dave in: `pam_acct_mgmt: Success`. The pull settles it.

From another run, so the GUID differs, `drs replicate`, then `dc1`'s own copy, and its inbound partner for
the domain partition:

```text
Replicate from dc2.ad.harbor.test to dc1.ad.harbor.test was successful.
cn: {BE6B1FE2-CCD6-4EC4-9445-CAD587F77DD6}
versionNumber: 1
DC=ad,DC=harbor,DC=test
	Default-First-Site-Name\DC2 via RPC
		DSA object GUID: c622406e-1646-445a-9133-ae667e47216a
		Last attempt @ Sat Dec 26 10:16:00 2026 UTC was successful
		0 consecutive failure(s).
```

The object came at version 1, but the directory carries no files. After the copy, `dc1`'s `SYSVOL` has
the third policy folder too, with its template and `GPT.INI`:

```text
drwxrwx---+ 4 3000004 3000004 4096 Dec 26 09:55 {31B2F340-016D-11D2-945F-00C04FB984F9}
drwxrwx---+ 4 3000004 3000004 4096 Dec 26 09:55 {6AC1786C-016F-11D2-945F-00C04FB984F9}
drwxrwx---+ 4 3000004 3000004 4096 Dec 26 10:09 {BE6B1FE2-CCD6-4EC4-9445-CAD587F77DD6}
/var/lib/samba/sysvol/ad.harbor.test/Policies/{BE6B1FE2-CCD6-4EC4-9445-CAD587F77DD6}/Machine/Microsoft/Windows NT/SecEdit/GptTmpl.inf
[General]
Version=1
```

The `+` after the permissions marks an access control list, the one `sysvolreset` set.

```quiz
question: "Why does the template name staff by SID, and not by the name HARBOR\\staff?"
choices:
  - text: "The SID never changes; a group can be renamed"
    correct: true
    why: "The specification's form for a SID is a * and the SID; a rename leaves the SID, and the policy, as they were (Microsoft, Group Policy: Security Protocol Extension)."
  - text: "SSSD cannot look up names"
    why: "SSSD looks up names all day; the template's form is the reason."
  - text: "Names are case sensitive"
    why: "Case isn't the point: a SID stays valid when the name changes."
```

## Part 3 — srv1 reads the policy, in permissive mode

### The idea

`srv1` decides with `access_provider = simple` today, and SSSD reads no GPO at all. You switch it to
`ad`, with `ad_gpo_access_control = permissive` from its join: SSSD evaluates the policy at each login
and logs a refusal it would have made, but lets everyone in (sssd-ad(5)). It is the safe first step with
a new policy: you see who it would stop before it stops anyone.

```show
title: "srv1, from simple to ad, permissive"
text: "Step through the two access providers, and dave's login under each."
simplifies: "SSSD's cache of the GPO files is left out."
scene:
  type: table
  from: "ad-domain-gpo, sssd.conf and sssctl user-checks on srv1"
tables:
  "srv1":
    columns: [setting, value]
    rows:
      - [access_provider, simple]
      - [who decides, "simple_allow_groups"]
      - [dave over SSH, refused]
simulate:
  - caption: "access_provider = ad: the rule now comes from the GPOs linked to SRV1, not from sssd.conf."
    tables: {"srv1": {set: [[access_provider, ad], [who decides, "the GPO, permissive"]]}}
  - caption: "dave signs in: the GPO names only staff for remote logins. Permissive mode logs it and lets him in."
    tables: {"srv1": {set: [[dave over SSH, "allowed, logged"]]}}
    mark: {"srv1": {dave over SSH: warn}}
  - caption: "Outcome: the journal says who the policy would stop. Nobody is stopped yet."
```

**Predict.** With `simple_allow_groups` gone and the GPO only logging, may dave sign in to `srv1`?

**Task 3.** On `srv1`, switch the provider, keep the mode permissive, and ask SSSD about dave:

```bash on:srv1
sed -i 's/^access_provider = simple$/access_provider = ad/; /^simple_allow_groups/d' /etc/sssd/sssd.conf
grep -E "^(access_provider|ad_gpo_access_control)" /etc/sssd/sssd.conf
systemctl restart sssd
sssctl user-checks -a acct -s sshd dave@ad.harbor.test
journalctl --no-pager | grep "would have been denied" | tail -1
ls /var/lib/sss/gpo_cache/ad.harbor.test/Policies/
```

- `sssctl user-checks -a acct -s SERVICE USER` runs Pluggable Authentication Modules (PAM) account
  checking for that user, as that service would, without a password (sssctl(8)).
- `/^simple_allow_groups/d` deletes that line; the `ad` provider doesn't read it (sed(1), sssd-ad(5)).

### What happened

```text
access_provider = ad
ad_gpo_access_control = permissive
pam_acct_mgmt: Success
user: dave@ad.harbor.test
…
Dec 26 06:00:28 srv1 sssd_be[1536]: Warning: user would have been denied GPO-based logon access if the ad_gpo_access_control option were set to enforcing mode.
```

dave got in: `simple_allow_groups` is gone, and permissive mode only warns. The warning, from SSSD's
back end `sssd_be`, doesn't name the user; its time does, next to the attempt. SSSD also kept copies of
the GPOs that apply to `srv1`, the Default Domain Policy and Harbor Servers Logon, under
`/var/lib/sss/gpo_cache/ad.harbor.test/Policies/`.

```quiz
question: "Why permissive first, on a real network?"
choices:
  - text: "To see, from the log, who the policy would refuse before it refuses anyone"
    correct: true
    why: "A wrong GPO can lock out the admins themselves; permissive mode shows its effect without that risk (sssd-ad(5))."
  - text: "Because enforcing needs a reboot"
    why: "Enforcing needs only a restart of sssd."
  - text: "Because permissive mode is faster"
    why: "SSSD evaluates the same policy either way; only the outcome differs."
```

## Part 4 — Enforcing: the console and SSH

### The idea

One word changes: `enforcing`. From then on a user outside the logon right's list is refused at the
`login` service, the console, and at `sshd`, and SSSD's domain log records the failed check. alice is in
`staff`, so she still gets in.

```show
title: "dave and alice at srv1, policy enforced"
text: "Step through alice's and dave's logins to srv1, at the console and over SSH."
simplifies: "Each login is drawn as the access check only; the Kerberos sign-in before it is left out."
scene:
  type: table
  from: "ad-domain-gpo, sssctl user-checks on srv1 and ssh from ws1"
tables:
  "srv1, enforcing":
    columns: [login, result]
    rows:
      - [alice at the console, "?"]
      - [alice over SSH, "?"]
      - [dave at the console, "?"]
      - [dave over SSH, "?"]
simulate:
  - caption: "alice: staff is in both rights. SSSD allows both logins."
    tables: {"srv1, enforcing": {set: [[alice at the console, allowed], [alice over SSH, allowed]]}}
    mark: {"srv1, enforcing": {alice over SSH: ok}}
  - caption: "dave: a contractor, in neither right. SSSD refuses both, and logs GPO access check failed."
    tables: {"srv1, enforcing": {set: [[dave at the console, refused], [dave over SSH, refused]]}}
    mark: {"srv1, enforcing": {dave over SSH: bad}}
  - caption: "Outcome: one policy in the domain decides who may sign in; srv1's sssd.conf no longer lists anyone."
```

**Predict.** dave's password is right and his Kerberos ticket is valid. At which point does his SSH
login end?

**Task 4.** On `srv1`, enforce the policy, then check both users at both services:

```bash on:srv1
sed -i 's/^ad_gpo_access_control = .*/ad_gpo_access_control = enforcing/' /etc/sssd/sssd.conf
systemctl restart sssd
for u in alice dave; do for s in login sshd; do echo "== $u $s"; sssctl user-checks -a acct -s $s $u@ad.harbor.test 2>&1 | grep pam_acct_mgmt; done; done
grep "GPO access check failed" /var/log/sssd/sssd_ad.harbor.test.log | tail -1
```

Then on `ws1`, sign in over SSH as each of them, with a ticket:

```bash on:ws1
for u in alice dave; do export KRB5CCNAME=FILE:/tmp/gpo-$u; kinit $u; echo "== $u"; ssh -o GSSAPIAuthentication=yes $u@ad.harbor.test@srv1.ad.harbor.test id -un; done
```

- `kinit` asks each password in turn: `Alice-2026`, then `Dave-2026`.
- `-o GSSAPIAuthentication=yes` signs in with the Kerberos ticket, as in `ad-domain-join-linux`
  (ssh_config(5)).

### What happened

On `srv1`:

```text
== alice login
pam_acct_mgmt: Success
== alice sshd
pam_acct_mgmt: Success
== dave login
pam_acct_mgmt: Permission denied
== dave sshd
pam_acct_mgmt: Permission denied
(2026-12-26  6:04:57): [be[ad.harbor.test]] [ad_gpo_perform_hbac_processing] (0x0040): [RID#15] GPO access check failed: [1432158236](Host Access Denied)
```

Which DC gave that answer? `sssctl domain-status ad.harbor.test --active-server` names the DC SSSD is
bound to (sssctl(8)); in this run it was `dc1`, the one that got the GPO by the pull and the copy:

```text
Active servers:
AD Global Catalog: not connected
AD Domain Controller: dc1.ad.harbor.test
```

In a test run, `srv1` was also pinned to each DC in turn, with `ad_server = dc1.ad.harbor.test`, then
`dc2.ad.harbor.test`, in `sssd.conf` (sssd-ad(5)), and the setting removed again after. The answer for
SSH was the same from both, because both DCs hold the same object and the same files:

```text
== dc1
alice sshd: pam_acct_mgmt: Success
dave sshd: pam_acct_mgmt: Permission denied
== dc2
alice sshd: pam_acct_mgmt: Success
dave sshd: pam_acct_mgmt: Permission denied
```

From `ws1`, alice's command ran and dave's connection was closed:

```text
== alice
alice@ad.harbor.test
== dave
Connection closed by 10.40.0.21 port 22
```

dave's Kerberos sign-in worked; the refusal came after it, at the account step. `srv1`'s journal tells it
in that order:

```text
Dec 26 06:05:12 srv1 sshd-session[2043]: Authorized to dave@ad.harbor.test, krb5 principal dave@AD.HARBOR.TEST (krb5_kuserok)
Dec 26 06:05:12 srv1 sshd-session[2043]: pam_sss(sshd:account): Access denied for user dave@ad.harbor.test: 6 (Permission denied)
Dec 26 06:05:12 srv1 sshd-session[2043]: fatal: Access denied for user dave@ad.harbor.test by PAM account configuration [preauth]
```

```quiz
question: "Next month Harbor adds srv2. What must be done so the same rule applies to it?"
choices:
  - text: "Join it, move its computer account into OU=Servers, and set access_provider = ad"
    correct: true
    why: "The GPO applies to every computer under the link; only SSSD's provider is per server."
  - text: "Copy srv1's GptTmpl.inf to srv2"
    why: "The file lives in SYSVOL on the DCs; servers fetch it themselves."
  - text: "Create a second GPO for srv2"
    why: "One GPO linked to the OU serves every server in it."
```

## Summary

- A GPO has two halves, an object in the directory and a folder in the system volume (SYSVOL). It applies to
  the computers in the container it is linked to, so you moved the server's account under the link.
- You gave the logon rights to the staff group by its SID, in the file the specification names, and raised
  the version so that clients would read it.
- The two halves travel separately. Directory replication carries the object; Samba doesn't replicate
  SYSVOL, so you copied the folder to the other DC.
- SSSD reads the policy from whichever DC it is bound to. A DC without the GPO makes SSSD let everyone in,
  so every DC must have both halves.
- Permissive mode logs who would have been refused, and enforcing mode refuses them. You ran permissive
  first, then enforced the rule.
- With the policy enforced, dave's password and ticket were still valid. He was refused at the account step
  that follows, and alice still got in.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Group Policy Object (GPO) | a set of policy settings, kept as an object in the directory and a folder in SYSVOL | A GPO is an object and a folder |
| GPO link | the setting on a site, domain or OU that makes a GPO apply there | A GPO is an object and a folder |
| SYSVOL | the share, served by every DC, that holds each GPO's folder | A GPO is an object and a folder |
| Logon right | a security setting that names who may sign in to a computer in a given way | Logon rights, and how SSSD reads them |
| Remote interactive logon | the kind of sign-in SSSD uses for SSH | Logon rights, and how SSSD reads them |
| Permissive mode | SSSD only logs who would have been refused | Logon rights, and how SSSD reads them |
| Enforcing mode | SSSD refuses users the policy doesn't allow; the default | Logon rights, and how SSSD reads them |
| GPO version | the number that tells a client whether there is something new to read | Part 2 — The logon rights, in SYSVOL |

## Verify

```console
labctl check ad-domain-gpo
```

## Security lens

- **One rule, kept in one place.** A logon right in a GPO can't drift from server to server the way
  lines in many `sssd.conf` files can. Who may edit the GPO, and the OU, now decides who may sign in to
  every server under it: keep those rights with the domain's admins.
- **Permissive before enforcing.** A wrong list locks people out, the admins too. Read the permissive
  warnings first, and keep a way in that doesn't depend on the policy, such as the console of the
  hypervisor.
- **Every DC must agree.** SSSD reads the GPO from whichever DC it is bound to, and a DC that lacks the
  GPO, or its files, gives a different answer: with no GPO found, SSSD lets everyone in (sssd-ad(5)).
  After an edit, check that the other DCs have pulled the object, and follow it with the `SYSVOL` copy
  every time.
- **Deny rights exist too.** `SeDenyRemoteInteractiveLogonRight` refuses named groups even if another
  right allows them (sssd-ad(5)): a way to keep, say, service accounts off every server.

## Further consideration

1. Harbor's admins in `ops` must always reach every server, even if `staff` is edited by mistake. How
   would you write the template so that's true?
2. The GPO applies to computers in `OU=Servers`. What would happen to a server whose account stays in
   `CN=Computers` after its join, and how would you notice?
3. SSSD's mode is per server. Where would you keep `ad_gpo_access_control = enforcing` so a new server
   can't join with the wrong mode?

## Reference

- [sssd-ad(5)](https://manpages.debian.org/trixie/sssd-ad/sssd-ad.5.en.html): `access_provider = ad`,
  `ad_gpo_access_control` (enforcing default, permissive logs), GPOs linked to the host, the
  `ad_gpo_map_interactive` and `ad_gpo_map_remote_interactive` services and their rights, deny rights,
  `ad_gpo_implicit_deny` (no applicable GPO: access allowed by default)
- [sssctl(8)](https://manpages.debian.org/trixie/sssd-tools/sssctl.8.en.html): `user-checks`
- [SSSD source, ad_gpo.c](https://github.com/SSSD/sssd/blob/master/src/providers/ad/ad_gpo.c): the cached
  copy of a GPO's files is replaced when the `GPT.INI` version changes; `ad_gpo_extract_smb_components`
  fetches the files from the host name of the LDAP server SSSD is bound to; the "GPO access check failed" log line
- [Microsoft Open Specifications: Group Policy: Security Protocol Extension](https://learn.microsoft.com/en-us/openspecs/windows_protocols/ms-gpsb/6a07a06b-e628-4765-9d91-0d63ba47fdc0):
  the extension's two GUIDs, `GptTmpl.inf` under `Machine\Microsoft\Windows NT\SecEdit`, its
  `[Unicode]`, `[Version]` and `[Privilege Rights]` sections, `SeInteractiveLogonRight`,
  `SeRemoteInteractiveLogonRight`
- [Microsoft Learn: Group Policy overview](https://learn.microsoft.com/en-us/windows-server/identity/ad-ds/manage/group-policy/group-policy-overview):
  GPOs linked to sites, domains and OUs
- [Samba wiki: SysVol replication (DFS-R)](https://wiki.samba.org/index.php/SysVol_replication_(DFS-R)):
  Samba doesn't replicate `SYSVOL`; the workarounds
- [Samba wiki: Rsync based SysVol replication workaround](https://wiki.samba.org/index.php/Rsync_based_SysVol_replication_workaround):
  edit Group Policy on the PDC emulator, copy one way from it
- [samba-tool(8), Samba 4.22](https://www.samba.org/samba/docs/4.22/man-html/samba-tool.8.html):
  `gpo create|listall|setlink|getlink`, `computer move`, `ntacl sysvolreset`, `drs replicate`
- [wbinfo(1)](https://www.samba.org/samba/docs/4.22/man-html/wbinfo.1.html): `--name-to-sid`
- [ldbmodify(1)](https://manpages.debian.org/trixie/ldb-tools/ldbmodify.1.en.html),
  [ldbsearch(1)](https://manpages.debian.org/trixie/ldb-tools/ldbsearch.1.en.html)
- [ssh_config(5)](https://manpages.debian.org/trixie/openssh-client/ssh_config.5.en.html): `GSSAPIAuthentication`
- [awk(1)](https://manpages.debian.org/trixie/mawk/mawk.1.en.html), [sed(1)](https://manpages.debian.org/trixie/sed/sed.1.en.html),
  [rsync(1)](https://manpages.debian.org/trixie/rsync/rsync.1.en.html)
