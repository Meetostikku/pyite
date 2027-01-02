# Users, groups and OUs

## Introduction

**What this lab is about.** `ad-primer` tells the story of Active Directory (AD) and explains, in its Part 2,
how a domain's objects are named and kept in containers. In this lab the Harbor domain gets its people, its
groups, and the containers that decide who manages whom.

**The problem it solves.** A domain fresh from provisioning has an administrator and almost nothing else,
and every change needs that one all-powerful account. An office needs more than that: accounts for its
people, groups to grant things to, and a help desk that can reset a colleague's password without holding
the keys to the whole domain. AD's answer is the **organizational unit (OU)**, a container you make yourself
and can hand to others to manage. Concepts gives Microsoft's advice on using OUs that way, and the
Password Settings Object (PSO) gives the administrators a stricter password policy than everyone else.

**Where this lab fits.** This is the third lab of the `ad-domain` series, in the module "Active Directory on
Samba", after `ad-domain-dns`. The users and groups you make here are the ones the later labs use:
`ad-domain-join-linux` lets only `staff` log in to `srv1`, and `ad-domain-file-share` shares a folder to them.

## Before you start

- `ad-domain-provision` and `ad-domain-dns`: the domain `ad.harbor.test` on `dc1`, its Kerberos realm
  `AD.HARBOR.TEST`, and the Domain Name System (DNS) records that let `ws1` find `dc1`. This lab starts with both in place.
- `ad-primer`, Part 2: names in the directory (`DC=ad,DC=harbor,DC=test`), and what an organizational
  unit (OU) is for: Group Policy and **delegation**. Today you build the OU that the primer's quiz described.
- `ad-reading-secure-defaults`, Part 5 (tiers and separate admin accounts) and Part 7 (Password Settings
  Objects). You make the stricter policy for Harbor's administrators that Part 7 talks about.

## Scenario

Harbor's domain is up, but it holds only the accounts that provisioning made: Administrator, Guest and
krbtgt. Today you give the office its structure on `dc1`: an OU for staff accounts and one for servers, the
four people who work there, and the groups they belong to.

Then carol, who runs the help desk, gets the right to reset passwords for staff, and nothing more. You test
that from `ws1`, signed in as carol. Then the administrators get a stricter password policy than everyone
else.

Last, you nest the `staff` group in a group for the projects share, and take grace, a contractor, through
the life of an account: an end date, a lockout, an unlock, and the day she leaves.

| Node | Role today |
|---|---|
| `dc1` | the Domain Controller (DC): `samba-tool` runs here and changes the directory |
| `ws1` | the admin workstation; carol tests her delegated right from here, over the Lightweight Directory Access Protocol (LDAP) |
| `dc2` | a second server; it becomes a DC in `ad-domain-second-dc` |
| `srv1`, `fs1` | a Linux server and a file server; they join the domain in later labs |
| `ns1` | the office's outside name server, for names that aren't in the domain |
| `sw1` | the office switch |

**Lab credentials** (lab-local test values): Administrator `Harbor-Admin-2026`; alice `Alice-2026`,
bob `Bob-2026`, carol `Carol-2026`, dave `Dave-2026`, grace `Grace-2026`.

> **What's real here.** Samba 4.22.11 as an Active Directory (AD) domain controller, from Debian 13's own
> packages, managed with Samba's own `samba-tool`. Windows isn't run in PYITE; where Windows tools do the
> same job differently, the workbook says so in one line.

## Concepts for this lab

### Names: DN, CN, OU

Every object in the directory has a **distinguished name** (DN): its own name, then the names of each
container above it, up to the domain. alice's DN today will be `CN=Alice Harbor,OU=Staff,DC=ad,DC=harbor,DC=test`:
common name (CN) `Alice Harbor`, inside the OU `Staff`, inside the domain. `samba-tool ou` commands take
an OU's name without the domain part, such as `OU=Staff`; `--full-dn` prints it with the domain part
(samba-tool(8), `ou list`).

An OU is a container you make yourself. Microsoft's advice is to use OUs to hand out administration: put
the objects in an OU, put the people who manage them in a group, and delegate tasks on that OU to the
group (Microsoft Learn, Delegation of Control). An OU isn't a group: a group gathers people so
that something can be granted to all of them; an OU decides where an object lives, and so who manages it.

### SIDs and RIDs

Each user and group gets a **Security Identifier** (SID) when it is made. For a domain account, the SID is
the domain's SID plus a **relative identifier** (RID) for the account; a SID is never used again, even after
the account is deleted (Microsoft Learn, Security identifiers). alice's will be:

| Part | Value | Means |
|---|---|---|
| `S-1` | revision 1 | a SID, format version 1 |
| `5` | identifier authority 5 | NT (New Technology) Authority |
| `21-964490280-2790409254-913326882` | domain identifier | `ad.harbor.test`; every domain has its own |
| `1107` | RID | alice, in this domain |

<details class="deeper"><summary>Going deeper: well-known RIDs</summary>

Some RIDs are the same in every domain: 500 is the domain's Administrator, 512 Domain Admins, 513 Domain
Users (same page). Access rules name SIDs, not names, so renaming a group doesn't change who it lets in.

</details>

### Who may do what: security descriptors and ACEs

Every object in the directory carries a **security descriptor**: an owner and a **discretionary access
control list** (DACL), a list of Access Control Entries (ACE). Each ACE allows or denies a set of rights to
one SID, and can say which kind of object it is about and whether it passes down to the objects below
(Microsoft Learn, Delegating Organizational Units).

The text form of a security descriptor is the **Security Descriptor Definition Language** (SDDL): `O:` the
owner, `G:` the primary group, `D:` the DACL with its flags, then each ACE in parentheses (Microsoft Learn,
Security Descriptor String Format).

An ACE in SDDL has six fields, separated by semicolons (Microsoft Learn, ACE Strings):

```text
ace_type;ace_flags;rights;object_guid;inherit_object_guid;account_sid
```

### The ACE that delegates Reset Password

The ACE you add to `OU=Staff` today, field by field. A globally unique identifier (GUID) is a 128-bit
value; AD uses fixed GUIDs to name its rights and its object classes.

| Field | Value | Means | Source |
|---|---|---|---|
| ace_type | `OA` | **object access allowed**: an allow ACE that names an object type, here a right and a class | ACE Strings |
| ace_flags | `CI` | **container inherit**: objects below the OU inherit the ACE | ACE Strings; ACE_HEADER, `CONTAINER_INHERIT_ACE` |
| | `IO` | **inherit only**: the ACE doesn't control access to the OU itself, only to what inherits it | ACE Strings; ACE_HEADER, `INHERIT_ONLY_ACE` |
| rights | `CR` | **control access**: an extended right, named by the next field | ACE Strings; ACCESS_ALLOWED_OBJECT_ACE |
| object_guid | `00299570-246d-11d0-a768-00aa006e0529` | the extended right **Reset Password** (`User-Force-Change-Password`): reset a password without knowing the old one | ACE Strings; User-Force-Change-Password |
| inherit_object_guid | `bf967aba-0de6-11d0-a285-00aa003049e2` | the schema GUID of the **user** class: only user objects inherit the ACE | User class; ACCESS_ALLOWED_OBJECT_ACE |
| account_sid | `S-1-5-21-…-1105` | the SID of the group `helpdesk`, the trustee who gets the right | ACE Strings; SID Strings |

<details class="deeper"><summary>Going deeper: reading the ACE as a sentence</summary>

Read together: "allow, on every user object below this OU, the Reset Password right, to helpdesk; and
nothing on the OU itself." Reset Password isn't **Change Password** (`ab721a53-1e2f-11d0-9819-00aa0040529b`),
the right a user has to change their own password by giving the old one (ACE Strings).

</details>

### Password policy and PSOs

The domain has one password and lockout policy for everyone. A **Password Settings Object** (PSO) is a different
policy for chosen users or groups.

<details class="deeper"><summary>Going deeper: one policy, and PSOs</summary>

The domain has one password and lockout policy for everyone, which `samba-tool domain passwordsettings
show` prints. A **Password Settings Object** (PSO) is a stricter (or looser) policy for chosen users or
groups.

When several PSOs apply to a user, the one with the lowest precedence number wins; one applied to the user
directly beats one that comes through a group; with none, the domain policy applies. Samba has PSOs from
4.9, and the Samba wiki says to make them with `samba-tool`: PSOs outside the Password Settings Container
are ignored, and PSOs applied to built-in groups have no effect (Samba wiki, Password Settings Objects).
Microsoft calls the same feature fine-grained password policies.

The problem they solve is one policy for everyone. Fine-grained policies let one domain hold different
password and lockout policies for different sets of users, and Microsoft's example is the one this lab
builds: stricter settings for privileged accounts, looser ones for everyone else. They apply only to
user objects and global security groups
([Microsoft Learn, fine-grained password policies](https://learn.microsoft.com/en-us/windows-server/identity/ad-ds/get-started/adac/fine-grained-password-policies)).

</details>

## Part 1 — OUs for staff and for servers

### The idea

You add two OUs, one for the office's people and one for its servers, so that a right can be given on one of
them and reach nothing outside it.

<details class="deeper"><summary>Going deeper: containers and OUs</summary>

A new domain has containers that provisioning made, such as `CN=Users`, where the group Domain Admins
lives, and one OU, `OU=Domain Controllers`. You add `OU=Staff` for the office's people
and their groups, and `OU=Servers` for the servers that join later. The point isn't tidiness: in Part 3
the help desk gets a right on `OU=Staff`, and through it on everything inside, and on nothing outside.

</details>

```show
title: "The domain's tree, before and after Task 1"
text: "Step through the containers of ad.harbor.test as samba-tool ou add makes the two OUs."
simplifies: "Only the containers this lab uses are drawn; a new domain has more, such as CN=Computers and CN=System."
scene:
  type: tree
  from: "ad-domain-users-ous, Samba 4.22.11 on dc1: samba-tool ou list, pso show"
  nodes:
    - {id: dom, label: "DC=ad,DC=harbor,DC=test"}
    - {id: users, parent: dom, label: "CN=Users"}
    - {id: da, parent: users, label: "CN=Domain Admins"}
    - {id: dcou, parent: dom, label: "OU=Domain Controllers"}
    - {id: staff, parent: dom, label: "OU=Staff", hidden: true}
    - {id: servers, parent: dom, label: "OU=Servers", hidden: true}
simulate:
  - caption: "Before: samba-tool ou list shows one OU, Domain Controllers. Domain Admins sits in the CN=Users container, which isn't an OU."
    mark: {dcou: {text: "only OU", tone: info}}
  - caption: "samba-tool ou add OU=Staff: a container for the office's users and groups. The help desk's right will be set here."
    add: [staff]
    mark: {staff: {text: "new", tone: ok}}
  - caption: "samba-tool ou add OU=Servers: the servers' OU, kept apart from the people, so each can be managed on its own."
    add: [servers]
    mark: {servers: {text: "new", tone: ok}}
  - caption: "Outcome: whatever is granted on OU=Staff can reach only what is inside it. CN=Users, with the administrators, is a separate branch."
```

**Predict.** `samba-tool ou list` on a new domain: how many OUs will it show, and will `CN=Users` be one
of them?

**Task 1.** On `dc1`, look at what the domain holds now, then add the two OUs and list them again:

```bash on:dc1
samba-tool ou list
samba-tool user list
samba-tool group list | sort | head -40
samba-tool ou add OU=Staff
samba-tool ou add OU=Servers
samba-tool ou list
```

- `ou add OU=Staff` makes the OU directly under the domain; the domain part, `DC=ad,DC=harbor,DC=test`,
  is added for you (samba-tool(8), `ou add`).
- `samba-tool` on the DC opens the directory database directly, as root; no password is asked.
- On Windows, the same is done in **Active Directory Users and Computers** or with PowerShell; the
  objects are the same.

### What happened

Before, trimmed (the group list is longer):

```text
OU=Domain Controllers
Guest
Administrator
krbtgt
Account Operators
Administrators
Allowed RODC Password Replication Group
Backup Operators
...
Domain Admins
Domain Computers
Domain Controllers
Domain Guests
Domain Users
Enterprise Admins
...
Protected Users
...
```

One OU, three users, and the groups every AD domain starts with. `CN=Users` isn't listed: it is a
container, not an OU. After:

```text
OU=Staff
OU=Servers
OU=Domain Controllers
```

```quiz
question: "Why does Harbor put staff accounts in their own OU, rather than leave them in CN=Users with the administrators?"
choices:
  - text: "So a right can be delegated on OU=Staff that reaches staff accounts and not the administrators"
    correct: true
    why: "Delegation is set on a container and flows to what is inside it (Microsoft Learn, Delegation of Control). Part 3 does exactly that."
  - text: "Because users in CN=Users can't sign in"
    why: "Administrator is in CN=Users and signs in fine; where an object lives decides who manages it, not whether it works."
  - text: "Because an OU gives its members access to files"
    why: "That is what groups are for. An OU decides who manages its objects and which policy applies."
```

## Part 2 — The office's users and groups

### The idea

Harbor has four people. alice and bob work in the office, bob also runs operations, carol runs the help
desk, and dave is a contractor. Each gets a user account in `OU=Staff`, and four groups, also in
`OU=Staff`, say what they are: `staff`, `ops`, `helpdesk` and `contractors`. Make the groups first, then
the users, then the memberships.

| User | Groups |
|---|---|
| alice | staff |
| bob | staff, ops |
| carol | staff, helpdesk |
| dave | contractors |

dave isn't in `staff` on purpose: in `ad-domain-join-linux`, only `staff` may sign in to `srv1`.

```show
title: "Who is in which group"
text: "Step through the users and groups as samba-tool creates them in OU=Staff."
simplifies: "Each user's SID is shortened to its RID. Every user is also in Domain Users, which isn't shown."
scene:
  type: table
  from: "ad-domain-users-ous, Samba 4.22.11 on dc1: samba-tool user show, group listmembers, ou listobjects"
tables:
  "OU=Staff":
    columns: [object, kind, RID, member of]
    rows: []
simulate:
  - caption: "samba-tool group add, four times, with --groupou=OU=Staff. Each group gets its own SID; helpdesk's ends in 1105, and Part 3 needs it."
    tables: {"OU=Staff": {set: [["CN=staff", group, "1103", ""], ["CN=ops", group, "", ""], ["CN=helpdesk", group, "1105", ""], ["CN=contractors", group, "", ""]]}}
    mark: {"OU=Staff": {"CN=helpdesk": info}}
  - caption: "samba-tool user create alice, with --userou=OU=Staff. Her CN is her given name and surname; her login name stays alice."
    tables: {"OU=Staff": {set: [["CN=Alice Harbor", user, "1107", ""]]}}
  - caption: "bob, carol and dave the same way."
    tables: {"OU=Staff": {set: [["CN=Bob Harbor", user, "", ""], ["CN=Carol Harbor", user, "", ""], ["CN=Dave Harbor", user, "", ""]]}}
  - caption: "samba-tool group addmembers puts each person in their groups."
    tables: {"OU=Staff": {set: [["CN=Alice Harbor", user, "1107", staff], ["CN=Bob Harbor", user, "", "staff, ops"], ["CN=Carol Harbor", user, "", "staff, helpdesk"], ["CN=Dave Harbor", user, "", contractors]]}}
    mark: {"OU=Staff": {"CN=Carol Harbor": ok}}
  - caption: "Outcome: eight objects in OU=Staff. carol, as a member of helpdesk, will get what helpdesk is granted."
```

**Predict.** You create alice with her given name and surname. Will her DN start with `CN=alice` or with
`CN=Alice Harbor`?

**Task 2.** On `dc1`, create the groups, the users and the memberships:

```bash on:dc1
for g in staff ops helpdesk contractors; do samba-tool group add $g --groupou=OU=Staff; done
samba-tool user create alice Alice-2026 --userou=OU=Staff --given-name=Alice --surname=Harbor
samba-tool user create bob Bob-2026 --userou=OU=Staff --given-name=Bob --surname=Harbor
samba-tool user create carol Carol-2026 --userou=OU=Staff --given-name=Carol --surname=Harbor
samba-tool user create dave Dave-2026 --userou=OU=Staff --given-name=Dave --surname=Harbor
samba-tool group addmembers staff alice,bob,carol
samba-tool group addmembers ops bob
samba-tool group addmembers helpdesk carol
samba-tool group addmembers contractors dave
```

- `group add NAME --groupou=OU=Staff`: make the group inside `OU=Staff` instead of the default
  container (`samba-tool group add --help`).
- `user create NAME PASSWORD --userou=OU=Staff`: make the user in `OU=Staff`, with that password;
  `--given-name` and `--surname` fill in the person's name, which also becomes the CN (Samba wiki, Adding
  users with samba-tool).
- `group addmembers GROUP MEMBERS`: add one or more members, separated by commas (samba-tool(8)).

Then read alice back, and what `OU=Staff` now holds:

```bash on:dc1
samba-tool user show alice --attributes=distinguishedName,memberOf,userPrincipalName,objectSid
samba-tool group listmembers staff
samba-tool ou listobjects OU=Staff
```

- `--attributes=` prints only the attributes listed, separated by commas (samba-tool(8), `user show`).

### What happened

```text
dn: CN=Alice Harbor,OU=Staff,DC=ad,DC=harbor,DC=test
objectSid: S-1-5-21-964490280-2790409254-913326882-1107
userPrincipalName: alice@ad.harbor.test
memberOf: CN=staff,OU=Staff,DC=ad,DC=harbor,DC=test
distinguishedName: CN=Alice Harbor,OU=Staff,DC=ad,DC=harbor,DC=test
```

<details class="deeper"><summary>Going deeper: the DN and the login name</summary>

alice's DN begins with her full name, from `--given-name` and `--surname`; her login name is still
`alice`, and her user principal name (UPN), `alice@ad.harbor.test`, is the name she can sign in with.
Her SID is the domain's SID with RID 1107. `memberOf` names her one group, `staff`, by its DN. Then:

</details>

```text
alice
bob
carol
CN=ops,OU=Staff
CN=staff,OU=Staff
CN=helpdesk,OU=Staff
CN=Bob Harbor,OU=Staff
CN=contractors,OU=Staff
CN=Dave Harbor,OU=Staff
CN=Alice Harbor,OU=Staff
CN=Carol Harbor,OU=Staff
```

`listmembers staff` gives login names; `listobjects` gives each object's name inside the OU: four
groups and four users. Your SIDs differ from these: every domain makes its own domain identifier.

```quiz
question: "carol is in staff and in helpdesk. Where is that recorded, and how does the directory tell which carol is meant?"
choices:
  - text: "In each group's member list, which points at carol's object; access rules then name her and her groups by SID"
    correct: true
    why: "memberOf on a user shows the groups that list her. SIDs, not names, are what access rules match (Microsoft Learn, Security identifiers)."
  - text: "In OU=Staff, because carol was created there"
    why: "The OU holds the objects; membership is a separate link between a group and its members."
  - text: "In carol's password, which carries her groups"
    why: "Passwords carry nothing. Her groups are links in the directory."
```

## Part 3 — Reset Password for the help desk, in OU=Staff only

### The idea

carol must reset passwords when staff forget them. The easy wrong answer is to make her an administrator.
Microsoft's guidance is the opposite: delegate the one task, on the one OU, to a group, and keep the
administrator groups small (Microsoft Learn, Delegation of Control). You add one ACE to `OU=Staff`, the
one from the Concepts table. Every user object in the OU inherits it, so `helpdesk`'s members may reset
those passwords. The administrator's account isn't in `OU=Staff`, so nothing there reaches it.

```show
title: "One ACE on OU=Staff, field by field"
text: "Step through the ACE that delegates Reset Password, one field at a time."
simplifies: "The two GUIDs and the domain part of helpdesk's SID are shortened; the full values are in the Concepts table and the Task."
scene:
  type: table
  from: "Microsoft Learn ACE Strings and schema pages; samba-tool dsacl get on dc1, Samba 4.22.11"
tables:
  "(OA;CIIO;CR;…;…;S-1-5-21-…-1105)":
    columns: [field, value, means]
    rows:
      - [ace_type, "", ""]
      - [ace_flags, "", ""]
      - [rights, "", ""]
      - [object_guid, "", ""]
      - [inherit_object_guid, "", ""]
      - [account_sid, "", ""]
simulate:
  - caption: "OA: an access-allowed ACE of the object kind, so it can name a right and a class of object."
    tables: {"(OA;CIIO;CR;…;…;S-1-5-21-…-1105)": {set: [[ace_type, OA, "allow, object-specific"]]}}
  - caption: "CI and IO: objects below the OU inherit it, and the OU itself isn't affected. carol gets nothing on OU=Staff as such."
    tables: {"(OA;CIIO;CR;…;…;S-1-5-21-…-1105)": {set: [[ace_flags, CIIO, "inherit down, not on the OU"]]}}
  - caption: "CR: control access, an extended right. Which one is the next field."
    tables: {"(OA;CIIO;CR;…;…;S-1-5-21-…-1105)": {set: [[rights, CR, "an extended right"]]}}
  - caption: "00299570-…: the right Reset Password, which sets a new password without the old one."
    tables: {"(OA;CIIO;CR;…;…;S-1-5-21-…-1105)": {set: [[object_guid, "00299570-…-00aa006e0529", "Reset Password"]]}}
    mark: {"(OA;CIIO;CR;…;…;S-1-5-21-…-1105)": {object_guid: ok}}
  - caption: "bf967aba-…: the user class. Only user objects inherit the ACE; groups in the OU don't."
    tables: {"(OA;CIIO;CR;…;…;S-1-5-21-…-1105)": {set: [[inherit_object_guid, "bf967aba-…-00aa003049e2", "user objects only"]]}}
  - caption: "The SID of helpdesk: whoever is in that group gets the right. carol, today; whoever joins the help desk later, with no ACL change."
    tables: {"(OA;CIIO;CR;…;…;S-1-5-21-…-1105)": {set: [[account_sid, "S-1-5-21-…-1105", "group helpdesk"]]}}
    mark: {"(OA;CIIO;CR;…;…;S-1-5-21-…-1105)": {account_sid: ok}}
  - caption: "Outcome: one right, on user objects, below one OU, for one group."
```

```show
title: "carol resets two passwords from ws1"
text: "Step through carol's two requests to dc1, one for a user in OU=Staff and one for the administrator."
simplifies: "The bind and the modify are each drawn as one message; the new password isn't shown."
scene:
  type: ladder
  from: "ad-domain-users-ous: samba-tool user setpassword as carol on ws1, Samba 4.22.11 on dc1"
  parties: [{ws1: "ws1 (carol)"}, {dc1: "dc1 (LDAP)"}]
simulate:
  - caption: "Before the ACE: carol signs in to dc1's LDAP service and asks to set bob's password."
    send: [{from: ws1, to: dc1, label: "bind as carol"}, {from: ws1, to: dc1, label: "modify bob: new password"}]
  - caption: "No ACE gives carol or her groups that right on bob. dc1 refuses with LDAP result 50."
    send: [{from: dc1, to: ws1, label: "50 insufficientAccessRights",
            pdu: {proto: "LDAP modify response", resultCode: "50 (insufficientAccessRights)", object: "bob"}, tag: [resultCode]}]
    mark: {ws1: "ERROR"}
  - caption: "After the ACE: the same request. bob's object inherited the helpdesk ACE from OU=Staff, and carol is in helpdesk."
    send: [{from: ws1, to: dc1, label: "modify bob: new password"}, {from: dc1, to: ws1, label: "success"}]
    mark: {ws1: "changed OK"}
  - caption: "carol tries the administrator. That account isn't in OU=Staff, so the ACE never reached it."
    send: [{from: ws1, to: dc1, label: "modify administrator: new password"},
           {from: dc1, to: ws1, label: "50 insufficientAccessRights",
            pdu: {proto: "LDAP modify response", resultCode: "50 (insufficientAccessRights)", object: "administrator"}, tag: [resultCode]}]
    mark: {dc1: "refused"}
  - caption: "Outcome: the right reaches exactly as far as the OU."
```

**Predict.** Before you add the ACE, carol tries to reset bob's password from `ws1`. Will `dc1` refuse
her at sign-in, or only when she asks for the change?

**Task 3.** First, on `ws1`, see carol refused while she has no right yet:

```bash on:ws1
samba-tool user setpassword bob --newpassword=Bob-Reset-2026x -H ldap://dc1.ad.harbor.test -U carol%Carol-2026
```

- `user setpassword bob`: set bob's password; `--newpassword=` gives the new one (`samba-tool user
  setpassword --help`).
- `-H ldap://dc1.ad.harbor.test`: work over LDAP against `dc1`, not on a local database (samba-tool(8), `-H`).
- `-U carol%Carol-2026`: sign in as carol, with her password after the `%` (samba-tool(8), `-U`).
  Without `%` and a password, `samba-tool` asks for it, which keeps it out of the process list.

Then, on `dc1`, find the SID of `helpdesk`, add the ACE to `OU=Staff`, and read the OU's security
descriptor back. Put your own SID in place of `$sid`; the lines below do that for you:

```bash on:dc1
samba-tool group show helpdesk --attributes=objectSid
sid=$(samba-tool group show helpdesk --attributes=objectSid | sed -n 's/^objectSid: //p')
samba-tool dsacl set --objectdn=OU=Staff,DC=ad,DC=harbor,DC=test \
  --sddl="(OA;CIIO;CR;00299570-246d-11d0-a768-00aa006e0529;bf967aba-0de6-11d0-a285-00aa003049e2;$sid)"
samba-tool dsacl get --objectdn=OU=Staff,DC=ad,DC=harbor,DC=test | tr ")" "\n" | grep 00299570
```

- `dsacl set`: change the access list on a directory object (samba-tool(8)); `--objectdn=` is the
  object, here the OU with its full DN, and `--sddl=` the ACE to add, in SDDL (`samba-tool dsacl set --help`).
- `dsacl get` prints the whole security descriptor as one long SDDL line. `tr ")" "\n"` breaks it after
  each ACE, and `grep 00299570` keeps the line with the Reset Password GUID.

Now, back on `ws1`, carol resets bob's password to his lab password, and then tries the administrator's:

```bash on:ws1
samba-tool user setpassword bob --newpassword=Bob-2026 -H ldap://dc1.ad.harbor.test -U carol%Carol-2026
samba-tool user setpassword administrator --newpassword=Nope-Nope-2026x -H ldap://dc1.ad.harbor.test -U carol%Carol-2026
```

To see the LDAP requests between `ws1` and `dc1`, open the viewer's timeline (LDAP).

On Windows, this is usually done with the **Delegation of Control Wizard** in Active Directory Users and
Computers, whose common tasks include resetting user passwords (Microsoft Learn, Delegation of Control).

### What happened

Before the ACE:

```text
WARNING: Using passwords on command line is insecure. Installing the setproctitle python module will hide these from shortly after program start.
ERROR: Failed to set password for user 'bob': (50, 'LDAP error 50 LDAP_INSUFFICIENT_ACCESS_RIGHTS -  <error in module acl: insufficient access rights during LDB_MODIFY (50)> <>')
```

<details class="deeper"><summary>Going deeper: result code 50</summary>

carol's sign-in worked; the refusal came at the change itself. 50 is LDAP's `insufficientAccessRights`
(Request for Comments (RFC) 4511 §4.1.9), and `module acl` is the part of Samba that checks ACLs. The warning is `samba-tool`'s
own: a password after `%` can be seen by other users in the process list.

</details>

The OU's security descriptor, cut at the end of the new ACE by `tr`:

```text
O:DAG:DAD:AI(OA;CIIO;CR;00299570-246d-11d0-a768-00aa006e0529;bf967aba-0de6-11d0-a285-00aa003049e2;S-1-5-21-964490280-2790409254-913326882-1105
```

<details class="deeper"><summary>Going deeper: reading the SDDL</summary>

`O:DA` and `G:DA`: the owner and primary group are Domain Admins (Microsoft Learn, SID Strings). `D:AI`:
the DACL, with the auto-inherited flag set (Security Descriptor String Format). Then the ACE, first in the
DACL, its last field helpdesk's SID, RID 1105. After it:

</details>

```text
WARNING: Using passwords on command line is insecure. Installing the setproctitle python module will hide these from shortly after program start.
Changed password OK
WARNING: Using passwords on command line is insecure. Installing the setproctitle python module will hide these from shortly after program start.
ERROR: Failed to set password for user 'administrator': (50, 'LDAP error 50 LDAP_INSUFFICIENT_ACCESS_RIGHTS -  <error in module acl: insufficient access rights during LDB_MODIFY (50)> <>')
```

bob's reset works; the administrator's gets the same error 50 as before, so the administrator's password
is unchanged.

```quiz
question: "Why is delegating Reset Password on OU=Staff safer than putting the help desk in Account Operators?"
choices:
  - text: "Account Operators may create, change and delete users, groups and computers in almost every container; the ACE gives one right, on users, in one OU"
    correct: true
    why: "Microsoft lists Account Operators' rights over accounts in all containers and OUs except Builtin and Domain Controllers (Microsoft Learn, Security identifiers). The ACE is one right, under OU=Staff."
  - text: "Account Operators can't reset passwords at all"
    why: "They can manage user accounts throughout the domain; that is why it reaches too far."
  - text: "Because the ACE expires after a day"
    why: "ACEs don't expire. It stays until someone removes it, so record why it is there."
```

## Part 4 — A stricter password policy for the administrators

### The idea

Harbor wants its administrators held to a stricter password policy than everyone else. A PSO does that for
one group.

<details class="deeper"><summary>Going deeper: the domain's defaults</summary>

The domain's policy applies to everyone, and the defaults are mild: seven characters, and no lockout at
all. Harbor wants administrators held to more: at least 16 characters, a long history, and lockout after
a few wrong guesses. A PSO does that for one group, Domain Admins, and leaves everyone else on the
domain policy. Then you test it: a password long enough for alice is refused for the administrator.

</details>

```show
title: "Which password policy applies"
text: "Step through the domain policy, the PSO for Domain Admins, and the policy each account ends up with."
simplifies: "Only four of the policy's settings are shown; both policies keep complexity on and the same password ages."
scene:
  type: table
  from: "ad-domain-users-ous, Samba 4.22.11 on dc1: passwordsettings show, pso show, pso show-user"
tables:
  "policies":
    columns: [policy, applies to, min length, history, lockout after]
    rows:
      - ["domain", everyone, "7", "24", "never (0)"]
  "who gets what":
    columns: [account, through, min length]
    rows:
      - [administrator, domain policy, "7"]
      - [alice, domain policy, "7"]
simulate:
  - caption: "Before: one policy for the whole domain. A lockout threshold of 0 means an account is never locked, however many wrong passwords are tried."
    mark: {"policies": {"domain": warn}}
  - caption: "pso create admins-pso, precedence 1: 16 characters, history 24, lockout after 5 wrong passwords for 30 minutes."
    tables: {"policies": {set: [["admins-pso", "nobody yet", "16", "24", "5 attempts"]]}}
  - caption: "pso apply admins-pso \"Domain Admins\": the PSO now applies to the group, and so to administrator, who is in it."
    tables: {"policies": {set: [["admins-pso", "Domain Admins", "16", "24", "5 attempts"]]}, "who gets what": {set: [[administrator, "admins-pso, via Domain Admins", "16"]]}}
    mark: {"who gets what": {administrator: ok}}
  - caption: "alice isn't in Domain Admins and has no PSO of her own, so the domain policy still applies to her."
    mark: {"who gets what": {alice: info}}
  - caption: "Outcome: an 11-character password is fine for alice and refused for the administrator."
```

**Predict.** The PSO is applied to the group Domain Admins, not to the administrator by name. What will
`pso show-user administrator` say about how the PSO reaches the account?

**Task 4.** On `dc1`, read the domain's policy, create the PSO and apply it to Domain Admins:

```bash on:dc1
samba-tool domain passwordsettings show
samba-tool domain passwordsettings pso create admins-pso 1 --min-pwd-length=16 --complexity=on \
  --history-length=24 --account-lockout-threshold=5 --account-lockout-duration=30 --reset-account-lockout-after=30
samba-tool domain passwordsettings pso apply admins-pso "Domain Admins"
samba-tool domain passwordsettings pso show admins-pso
samba-tool domain passwordsettings pso show-user administrator
```

- `pso create NAME PRECEDENCE`: the PSO's name, and its precedence; with several PSOs, the lowest number
  wins (Samba wiki, Password Settings Objects).
- `--min-pwd-length=16`, `--complexity=on`, `--history-length=24`: at least 16 characters, the complexity
  rules on, and the last 24 passwords can't be used again.
- `--account-lockout-threshold=5`, `--account-lockout-duration=30`, `--reset-account-lockout-after=30`:
  lock the account after 5 wrong passwords, for 30 minutes, and forget wrong tries after 30 minutes. The
  option names are in `samba-tool domain passwordsettings pso create --help`.
- `pso apply PSO GROUP`: link the PSO to a user or group (Samba wiki); the group name has a space, so
  it is quoted.

Then test it with a password that would pass the domain policy:

```bash on:dc1
samba-tool user setpassword administrator --newpassword=Short-2026x
```

On Windows, PSOs are made in the **Active Directory Administrative Center**, in the Password Settings
Container (Microsoft Learn, Fine-grained password policies).

### What happened

The domain's policy, before the PSO:

```text
Password information for domain 'DC=ad,DC=harbor,DC=test'

Password complexity: on
Store plaintext passwords: off
Password history length: 24
Minimum password length: 7
Minimum password age (days): 1
Maximum password age (days): 42
Account lockout duration (mins): 30
Account lockout threshold (attempts): 0
Reset account lockout after (mins): 30
```

A lockout threshold of 0 means accounts are never locked out (samba-tool(8), `passwordsettings set`).
The PSO, and what applies to the administrator, trimmed:

```text
Password information for PSO 'admins-pso'

Precedence (lowest is best): 1
Password complexity: on
Store plaintext passwords: off
Password history length: 24
Minimum password length: 16
Minimum password age (days): 1
Maximum password age (days): 42
Account lockout duration (mins): 30
Account lockout threshold (attempts): 5
Reset account lockout after (mins): 30

PSO applies directly to 1 groups/users:
  CN=Domain Admins,CN=Users,DC=ad,DC=harbor,DC=test
The following PSO settings apply to user 'administrator'.
...
PSO applies to user via group membership.
```

Settings you didn't give, such as the password ages, are the same as the domain's. The PSO is linked to
one object, Domain Admins in `CN=Users`, and reaches the administrator "via group membership". Then:

```text
ERROR: Failed to set password for user 'administrator': (19, '0000052D: Constraint violation - check_password_restrictions: the password is too short. It should be equal to or longer than 16 characters!')
```

`Short-2026x` has 11 characters: enough for the domain policy, not for the PSO.

```quiz
question: "Later, someone applies a second PSO, with precedence 5 and a 12-character minimum, to the administrator directly. Which minimum applies to the administrator?"
choices:
  - text: "12: a PSO applied to the user directly beats one that comes through a group"
    correct: true
    why: "The Samba wiki gives that rule first; precedence decides between PSOs that reach the user the same way."
  - text: "16: precedence 1 is lower than 5, so admins-pso always wins"
    why: "Lowest precedence wins among the PSOs that apply, but a direct one overrides those that come through groups (Samba wiki)."
  - text: "7: with two PSOs, the domain policy is used"
    why: "The domain policy applies only when no PSO applies."
```

## Part 5 — Group scopes: a global group inside a domain local one

### The idea

Every AD group has a **scope**, which says who may be a member and where the group may be used
(Microsoft Learn, Active Directory security groups):

| Scope | Members may come from | May be used for permissions in |
|---|---|---|
| Global | its own domain | any domain of the forest, and trusting domains |
| Domain local | any domain of the forest, and trusting domains | its own domain only |
| Universal | any domain of the forest | any domain of the forest |

`samba-tool group add` makes a global security group unless told otherwise (samba-tool(8)), so `staff`,
`ops`, `helpdesk` and `contractors` are global. Microsoft's usual pattern puts people in global groups by
role, puts those groups into domain local groups that stand for one access, and grants the access to the
domain local group (Microsoft Learn, Active Directory security groups, group nesting).

Harbor has one domain, so the scopes don't change what works today; the pattern keeps "who they are" apart
from "what they may open". The `groupType` attribute holds the scope and the type as flags: `-2147483646` is
a global security group, `-2147483644` a domain local one, `-2147483640` a universal one (Microsoft Learn,
Group-Type attribute).

```show
title: "staff, nested in projects-rw"
text: "Step through a domain local group for one access, with the global group staff as its member."
simplifies: "One access and one role group are shown; a real office has several of each."
scene:
  type: tree
  from: "ad-domain-users-ous, Samba 4.22.11: samba-tool group show and listmembers on dc1"
  nodes:
    - {id: rw, label: "projects-rw (local)", hidden: true}
    - {id: staff, label: "staff (global)"}
    - {id: alice, parent: staff, label: alice}
    - {id: bob, parent: staff, label: bob}
    - {id: carol, parent: staff, label: carol}
simulate:
  - caption: "staff is a global group: it holds people of this domain, by role."
    mark: {staff: {text: "global", tone: info}}
  - caption: "projects-rw is a domain local group: it stands for one access, read and write on the projects share."
    add: [rw]
    mark: {rw: {text: "domain local", tone: info}}
  - caption: "staff becomes a member of projects-rw. alice, bob and carol are in projects-rw now, through staff."
    mark: {staff: {text: "member of projects-rw", tone: ok}}
  - caption: "Outcome: a new hire goes into staff once, and gets every access staff is nested into."
```

**Predict.** After you add `staff` to `projects-rw`, will `samba-tool group listmembers projects-rw`
list alice?

**Task 5.** On `dc1`, read the scope of `staff`, make the domain local group, nest `staff` in it, and
read both again:

```bash on:dc1
samba-tool group show staff --attributes=groupType
samba-tool group add projects-rw --group-scope=Domain --group-type=Security --groupou=OU=Staff \
  --description='Read and write on the projects share'
samba-tool group addmembers projects-rw staff
samba-tool group show projects-rw --attributes=groupType,member
samba-tool group listmembers projects-rw
```

- `--group-scope=Domain` makes a domain local group; the other values are `Global` and `Universal`.
  `--group-type=Security` makes a group that can be granted access, rather than a distribution list
  (samba-tool(8)).
- `group addmembers projects-rw staff` adds a group as a member, the same way as a user.
- `--attributes=groupType,member` shows the flags and the members' distinguished names.

### What happened

```text
dn: CN=staff,OU=Staff,DC=ad,DC=harbor,DC=test
groupType: -2147483646
Added group projects-rw
Added members to group projects-rw
dn: CN=projects-rw,OU=Staff,DC=ad,DC=harbor,DC=test
groupType: -2147483644
member: CN=staff,OU=Staff,DC=ad,DC=harbor,DC=test

staff
```

`staff` is a global security group, `projects-rw` a domain local one. `listmembers` lists the direct
members only: `staff`, not alice. She gets the access through `staff`; a file server that grants
`projects-rw` finds her by following the nesting.

```quiz
question: "Harbor later trusts a partner's domain, and two of its people need the projects share. Which group should they be added to?"
choices:
  - text: "projects-rw, the domain local group, directly or through a global group of their own domain"
    correct: true
    why: "A domain local group may hold members from trusted domains; a global group may hold only its own domain's (Microsoft Learn, Active Directory security groups)."
  - text: "staff, the global group"
    why: "A global group holds members of its own domain only."
  - text: "Domain Admins, so they can reach everything"
    why: "That gives far more than one share. Grant the one access, through the group made for it."
```

## Part 6 — An account's life: end date, lockout, unlock, leaving

### The idea

An account changes state many times between the day someone starts and the day they leave. AD keeps
each state in its own attribute (Microsoft Learn: Account-Expires, Lockout-Time, User-Account-Control
attributes):

| State | Attribute | Set by |
|---|---|---|
| ends on a date | `accountExpires`: the date, or 0 or 9223372036854775807 for never | `samba-tool user setexpiry` |
| locked out | `lockoutTime`: when the lockout began; 0 once unlocked | the DC, after too many bad passwords |
| disabled | `userAccountControl`, flag `ACCOUNTDISABLE` (2) | `samba-tool user disable` |

A lockout follows the password policy that applies to the user: the domain's, whose threshold of 0 never
locks anyone out (Part 4), or a PSO's. grace, a contractor, gets a PSO for her group with a threshold of 3.

A disabled account keeps its groups, its SID and its files; that is why an office disables a leaver first,
and deletes later.

```show
title: "grace's account, from start to leaving"
text: "Step through grace's account: created with an end date, locked by three bad passwords, unlocked, then disabled."
simplifies: "The bad-password counter is kept on each DC; one DC is shown."
scene:
  type: table
  from: "ad-domain-users-ous, Samba 4.22.11: samba-tool user show grace on dc1, kinit grace on ws1"
tables:
  "grace":
    columns: [attribute, value]
    rows:
      - [accountExpires, never]
      - [badPwdCount, "0"]
      - [lockoutTime, "(not set)"]
      - [disabled, "no"]
simulate:
  - caption: "grace is created, joins contractors, and gets an end date 90 days away. contractors-pso applies to her: lockout after 3."
    tables: {"grace": {set: [[accountExpires, "in 90 days"]]}}
    mark: {"grace": {accountExpires: ok}}
  - caption: "Three kinit tries with a wrong password on ws1. The KDC counts each one."
    tables: {"grace": {set: [[badPwdCount, "3"]]}}
    mark: {"grace": {badPwdCount: warn}}
  - caption: "The third one locks her out: lockoutTime gets the time. Even her right password is refused now."
    tables: {"grace": {set: [[lockoutTime, "the time of the lockout"]]}}
    mark: {"grace": {lockoutTime: bad}}
  - caption: "samba-tool user unlock grace sets lockoutTime back to 0, and she signs in again."
    tables: {"grace": {set: [[lockoutTime, "0"], [badPwdCount, "0"]]}}
    mark: {"grace": {lockoutTime: ok}}
  - caption: "Her contract ends early. samba-tool user disable grace sets ACCOUNTDISABLE: no new sign-ins, but her account and groups stay."
    tables: {"grace": {set: [[disabled, "yes"]]}}
    mark: {"grace": {disabled: bad}}
```

**Predict.** After three wrong passwords, will a `kinit` with grace's right password work?

**Task 6.** On `dc1`, give the contractors a PSO with a lockout, then create grace with an end date:

```bash on:dc1
samba-tool domain passwordsettings pso create contractors-pso 2 --account-lockout-threshold=3 \
  --account-lockout-duration=30 --reset-account-lockout-after=30
samba-tool domain passwordsettings pso apply contractors-pso contractors
samba-tool user create grace Grace-2026 --userou=OU=Staff --given-name=Grace --surname=Harbor
samba-tool group addmembers contractors grace
samba-tool user setexpiry grace --days=90
samba-tool domain passwordsettings pso show-user grace
samba-tool user show grace --attributes=accountExpires,badPwdCount,lockoutTime,userAccountControl
```

<details class="deeper"><summary>Going deeper: the arguments</summary>

- `pso create contractors-pso 2`: the name and the precedence; settings you don't give come from the
  domain's policy. The three lockout options are the threshold, how many minutes a lockout lasts, and
  after how many minutes the bad-password count starts again (samba-tool(8)).
- `user setexpiry grace --days=90` sets `accountExpires` to 90 days from now (samba-tool(8)).

</details>

On `ws1`, give grace's password wrong three times, then right once:

```bash on:ws1
export KRB5CCNAME=FILE:/tmp/grace
for i in 1 2 3; do echo Not-Her-Password | kinit grace; done
echo Grace-2026 | kinit grace
```

- `echo ... | kinit grace` gives `kinit` the password on its input, so the loop needs no typing. Each wrong
  one is a failed pre-authentication (the proof that you know the password) at the Key Distribution Center
  (KDC).

Back on `dc1`, read her account, unlock her, and then, as her contract ends, disable her:

```bash on:dc1
samba-tool user show grace --attributes=badPwdCount,lockoutTime
samba-tool user unlock grace
samba-tool user show grace --attributes=badPwdCount,lockoutTime
samba-tool user disable grace
samba-tool user show grace --attributes=userAccountControl
```

- `user unlock` clears the lockout; `user disable` sets the `ACCOUNTDISABLE` flag, and `user enable`
  would clear it again (samba-tool(8)).

### What happened

The PSO and grace, trimmed to the lines that differ from the domain's policy:

```text
Not all password policy options have been specified.
For unspecified options, the current domain password settings will be used as the default values.
PSO successfully created: CN=contractors-pso,CN=Password Settings Container,CN=System,DC=ad,DC=harbor,DC=test
…
Account lockout duration (mins): 30
Account lockout threshold (attempts): 3
Reset account lockout after (mins): 30
PSO 'contractors-pso' applied to 'contractors'
User 'grace' added successfully
Added members to group contractors
Expiry for user 'grace' set to 90 days.
…
PSO applies to user via group membership.
dn: CN=Grace Harbor,OU=Staff,DC=ad,DC=harbor,DC=test
badPwdCount: 0
userAccountControl: 512
accountExpires: 134504881780000000
```

`accountExpires` counts 100-nanosecond steps since January 1, 1601 (Microsoft Learn, Account-Expires
attribute): this one is 90 days ahead. `userAccountControl` 512 is a normal, enabled account. On `ws1`:

```text
kinit: Password incorrect while getting initial credentials
kinit: Password incorrect while getting initial credentials
kinit: Password incorrect while getting initial credentials
kinit: Client's credentials have been revoked while getting initial credentials
```

The third wrong password locked her, so her right one was refused too, with "credentials have been
revoked". Back on `dc1`:

```text
dn: CN=Grace Harbor,OU=Staff,DC=ad,DC=harbor,DC=test
badPwdCount: 3
lockoutTime: 134427121961068350

dn: CN=Grace Harbor,OU=Staff,DC=ad,DC=harbor,DC=test
lockoutTime: 0
badPwdCount: 0

dn: CN=Grace Harbor,OU=Staff,DC=ad,DC=harbor,DC=test
userAccountControl: 514
```

The unlock set `lockoutTime` to 0 and cleared the counter. 514 is 512 + 2: the same account, with the
`ACCOUNTDISABLE` flag. A `kinit` with her right password now gets the same "revoked" answer as during the
lockout, so the answer alone doesn't tell you which; the attributes do.

```quiz
question: "grace's manager asks for her account back for one more week. What do you change?"
choices:
  - text: "samba-tool user enable grace, and a new end date with setexpiry: her groups and files are still there"
    correct: true
    why: "Disabling only sets a flag in userAccountControl; enable clears it. A deleted account would get a new SID and lose its groups (Microsoft Learn, security identifiers)."
  - text: "Create a new account called grace"
    why: "A new account gets a new SID: none of the old account's groups or file permissions would apply to it."
  - text: "samba-tool user unlock grace"
    why: "Unlock clears a lockout from bad passwords; it doesn't touch the disabled flag."
```

## Summary

- You gave the office its structure: an OU for staff and one for servers, then the groups, the users and the
  memberships.
- An OU decides where an object lives and so who manages it. A group gathers people so that something can be
  granted to all of them.
- A SID is the domain's SID plus an account's RID, and it is never used again. Access rules name SIDs, so
  renaming a group doesn't change who it lets in.
- You delegated one task on one OU to one group, with a single access control entry. carol could then reset
  a staff password, and was still refused for the administrator's.
- A PSO gives chosen users or groups their own password policy. With several, the lowest precedence number
  wins, and one applied to the user directly beats one that comes through a group.
- People go into global groups by role, and those groups go into domain local groups that stand for one
  access. You nested the staff group in the group for the projects share.
- An account can expire on a date, be locked out by the DC after wrong passwords, or be disabled by an
  administrator. A locked and a disabled account give the same answer at sign-in, so read the attributes.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Distinguished name (DN) | an object's own name followed by the names of the containers above it, up to the domain | Names: DN, CN, OU |
| Security identifier (SID) | the domain's SID plus a relative identifier (RID) for the account | SIDs and RIDs |
| Security descriptor | an object's owner and its list of access rules | Who may do what: security descriptors and ACEs |
| Access Control Entry (ACE) | one rule in the list, which allows or denies a set of rights to one SID | Who may do what: security descriptors and ACEs |
| Security Descriptor Definition Language (SDDL) | the text form of a security descriptor | Who may do what: security descriptors and ACEs |
| Reset Password | the right to set a password without knowing the old one | The ACE that delegates Reset Password |
| Password Settings Object (PSO) | a password and lockout policy for chosen users or groups | Password policy and PSOs |
| Precedence | the number that decides between several PSOs; the lowest wins | Password policy and PSOs |
| Group scope | who may be a member of a group, and where the group may be used | Part 5 — Group scopes: a global group inside a domain local one |
| Lockout | a refusal the DC sets after too many wrong passwords, cleared by an unlock | Part 6 — An account's life: end date, lockout, unlock, leaving |

## Verify

```console
labctl check ad-domain-users-ous
```

## Security lens

- **Delegate tasks, not membership.** The help desk can reset passwords in `OU=Staff` and do nothing else.
  Adding it to an administrator group, or to Account Operators, would hand over far more (Microsoft Learn,
  Security identifiers). Keep the administrator groups small.
- **Grant to groups.** The ACE names `helpdesk`, not carol: when people change jobs, change the group,
  not the ACL (Microsoft Learn, Security identifiers).
- **Keep administrators out of delegated OUs.** The administrator's account isn't in `OU=Staff`, so no
  right granted there reaches it. Tier 0 accounts belong apart from the people who help everyone else
  (`ad-reading-secure-defaults`, Part 5).
- **Lockout and length for those who matter most.** **Threat:** repeated guessing of an administrator's
  password. **Defense:** a PSO with a long minimum length and a lockout threshold; the domain default of 0
  never locks anyone out.
- **Passwords off the command line.** `samba-tool` warns that `-U user%password` and `--newpassword=` can
  be seen by other users. Interactively, leave the password out and let it ask.

## Further consideration

1. carol is herself in `OU=Staff`, and so are the other members of `helpdesk`. What does the ACE let her
   do to their passwords, and would you keep the help desk's own accounts in a different OU?
2. Microsoft's protected accounts and groups, Domain Admins among them, get their ACLs from AdminSDHolder
   (Microsoft Learn, Appendix C), through a Windows DC task called SDProp. Samba doesn't run SDProp (Samba
   bug 13954, still open). If an administrator's account were moved into `OU=Staff` by mistake, what
   protects it on Harbor's DCs, and how would you check, and keep it from happening?
3. Reset Password and Change Password are different rights. Which one does a user use on their own
   account, and why must the help desk have the other?
4. `OU=Servers` is still empty. In `ad-domain-join-linux`, `adcli join` has a `--domain-ou` option
   (adcli(8)); what would putting `srv1` there let you delegate?

## Reference

- [Samba bug 13954: SDProp not implemented in Samba-AD](https://bugzilla.samba.org/show_bug.cgi?id=13954)
- [samba-tool(8)](https://www.samba.org/samba/docs/current/man-html/samba-tool.8.html): `group add`
  (`--group-scope`, `--group-type`), `user setexpiry`, `user unlock`, `user disable`, `user enable`, `ou add`,
  `ou list` (`--full-dn`), `ou listobjects`, `user show` (`--attributes`), `user setpassword`, `group add`,
  `group addmembers`, `group listmembers`, `dsacl get`, `dsacl set`, `domain passwordsettings show` and
  `set` (lockout threshold 0 never locks out), `pso create`, `pso apply`, `pso show-user`, `-U`, `-H`
- [Samba wiki: Adding users with samba-tool](https://wiki.samba.org/index.php/Adding_users_with_samba_tool):
  `--given-name`, `--surname`, `--userou`
- [Samba wiki: Password Settings Objects](https://wiki.samba.org/index.php/Password_Settings_Objects):
  precedence, direct beats group, built-in groups ignored, use samba-tool, Samba 4.9
- [Microsoft Learn: ACE Strings](https://learn.microsoft.com/en-us/windows/win32/secauthz/ace-strings):
  the six fields, `OA`, `CI`, `IO`, `CR`, the Reset Password and Change Password GUIDs
- [Microsoft Learn: ACE_HEADER](https://learn.microsoft.com/en-us/windows/win32/api/winnt/ns-winnt-ace_header):
  `CONTAINER_INHERIT_ACE`, `INHERIT_ONLY_ACE`
- [Microsoft Learn: ACCESS_ALLOWED_OBJECT_ACE](https://learn.microsoft.com/en-us/windows/win32/api/winnt/ns-winnt-access_allowed_object_ace):
  `ObjectType` as an extended right with control access, `InheritedObjectType` as the class that may inherit
- [Microsoft Learn: User-Force-Change-Password extended right](https://learn.microsoft.com/en-us/windows/win32/adschema/r-user-force-change-password):
  display name Reset Password, rights GUID `00299570-246d-11d0-a768-00aa006e0529`
- [Microsoft Learn: User class](https://learn.microsoft.com/en-us/windows/win32/adschema/c-user):
  schema GUID `bf967aba-0de6-11d0-a285-00aa003049e2`
- [Microsoft Learn: Security Descriptor String Format](https://learn.microsoft.com/en-us/windows/win32/secauthz/security-descriptor-string-format):
  `O:`, `G:`, `D:`, the `AI` flag
- [Microsoft Learn: SID Strings](https://learn.microsoft.com/en-us/windows/win32/secauthz/sid-strings):
  `DA` is Domain Admins; full SIDs allowed in an ACE
- [Microsoft Learn: Security identifiers](https://learn.microsoft.com/en-us/windows-server/identity/ad-ds/manage/understand-security-identifiers):
  domain SID plus RID, never reused, RIDs 500, 512, 513, Account Operators' rights, grant to groups
- [Microsoft Learn: Delegating Organizational Units](https://learn.microsoft.com/en-us/windows/win32/adsi/delegating-organizational-units):
  security descriptor, DACL, ACEs, inheritance down the OU
- [Microsoft Learn: Delegation of Control in AD DS](https://learn.microsoft.com/en-us/windows-server/identity/ad-ds/manage/delegation-control-wizard):
  OUs for delegation, keeping administrator groups small, the wizard's common tasks
- [Microsoft Learn: Fine-grained password policies](https://learn.microsoft.com/en-us/windows-server/identity/ad-ds/get-started/adac/fine-grained-password-policies):
  the Windows tool for PSOs
- [Microsoft Learn: Appendix C, Protected accounts and groups](https://learn.microsoft.com/en-us/windows-server/identity/ad-ds/plan/security-best-practices/appendix-c--protected-accounts-and-groups-in-active-directory):
  AdminSDHolder
- [Microsoft Learn: Active Directory security groups](https://learn.microsoft.com/en-us/windows-server/identity/ad-ds/manage/understand-security-groups):
  group scopes, who may be a member, group nesting
- [Microsoft Learn: Group-Type attribute](https://learn.microsoft.com/en-us/windows/win32/adschema/a-grouptype):
  the scope and security flags
- [Microsoft Learn: Account-Expires attribute](https://learn.microsoft.com/en-us/windows/win32/adschema/a-accountexpires):
  0 or 0x7FFFFFFFFFFFFFFF for never
- [Microsoft Learn: Lockout-Time attribute](https://learn.microsoft.com/en-us/windows/win32/adschema/a-lockouttime):
  0 when not locked out
- [Microsoft Learn: UserAccountControl flags](https://learn.microsoft.com/en-us/troubleshoot/windows-server/active-directory/useraccountcontrol-manipulate-account-properties):
  `ACCOUNTDISABLE` is 2
- [adcli(8)](https://manpages.debian.org/trixie/adcli.8.en.html): `--domain-ou`
- [RFC 4511: LDAP, the protocol](https://www.rfc-editor.org/rfc/rfc4511.html) — §4.1.9, result code 50 `insufficientAccessRights`
