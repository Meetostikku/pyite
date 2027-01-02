# An access review: who really has access

## Introduction

**What it is.** `iam-primer` told the module's story; its Part 2 says what an access review is: a regular
check that each account and group membership is still needed, signed off by someone accountable. This lab
runs one on the office's two most powerful groups.

**The problem it solves.** Access piles up. Every join, move and leave leaves a little behind, and some of
it hides: a person inside a group that is inside the group a router trusts, an account nobody has used in
months, a password set never to expire. The joiner, leaver and service-account steps of the earlier labs
each handle one change; a review looks at what all of them left.

**Where it comes from.** The rulebooks the primer introduces ask for reviews: the National Institute of
Standards and Technology (NIST) in Special Publication (SP) 800-53, controls AC-2 j and AC-6(7), and the
Center for Internet Security (CIS) Controls v8, which asks to delete or disable dormant accounts after 45
days of inactivity (safeguard 5.3). How Active Directory came to record the last sign-in, the clue to a dormant account, is in a fold
under Concepts.

**Where this lab fits.** This is the last lab of the iam-ops series in the id-operations module, after
`iam-ops-joiner-mover`, `iam-ops-lifecycle`, `iam-ops-audit` and `iam-ops-service-accounts`. The module
ends with `iam-troubleshooting`.

## Before you start

- `iam-primer`, Part 2 ("Least privilege and access reviews"): what a review is for, and the controls
  that ask for one.
- `iam-ops-joiner-mover`, `iam-ops-lifecycle`, `iam-ops-audit`, `iam-ops-service-accounts`: the office
  you have been running, its roles and groups, its log server and its service accounts. This
  lab looks at what years of such changes leave behind.

## Scenario

Harbor's year-end review asks one question for each powerful group: who can use it, and has someone who
owns the group said yes to each of them? The network team owns `netadmins`, whose members may change the
router `r1`; the information technology (IT) manager owns `Domain Admins`. Both owners have answered:
**only bob belongs in `netadmins`, and only the built-in `Administrator` in `Domain Admins`.**

You expand each group the way the systems read it, find the accounts nobody uses and the passwords that
never expire, write a decision for each finding, and remove what no owner approved. The office was set up
with some of these findings in place when the lab started, drawn at random, so your names are your own.

| Node | Address | Role today |
|---|---|---|
| `dc1` | 10.60.0.11 | Samba 4.22.11 Active Directory (AD) Domain Controller (DC) for `ad.harbor.test`: the directory. The review is done here; its files go in `/root/review/` |
| `idp` | 10.60.0.10 | Keycloak 26.8.4, realm `harbor`, reading `dc1` over LDAPS (the Lightweight Directory Access Protocol over Transport Layer Security), with its own group mapper |
| `tacacs1` | 10.60.0.42 | tac_plus-ng, the Terminal Access Controller Access-Control System Plus (TACACS+) server: it gives `r1`'s admin profile to `netadmins` |
| `r1` | 10.60.0.1 | the office router, SR Linux 25.10.1 |
| `ws1` | 10.60.0.31 | a staff workstation, with `try-login` (one Secure Shell (SSH) login to `r1`) and `pyite-sso-walk` |
| `app1`, `srv1`, `radius1`, `log1`, `sw1` | | the rest of the office |

**Lab credentials** (lab-only test values): bob `Bob-2026`; every other person's lab password is their
name with a capital and `-2026` (`Gwen-2026`). On `dc1`, `samba-tool` and `ldbsearch` read the directory
as its administrator.

**When the lab has just started**, Keycloak needs a few minutes more than the other nodes: it starts, then
connects the domain as its user store and adds app1, in the background. Until then a sign-in finds nobody.
On `ws1`, `wait-keycloak` waits (at most 5 minutes) and prints `Keycloak is ready` when it is done.

## Concepts for this lab

### What a review asks

**The plain idea.** Access piles up. People change jobs, projects end, an administrator moves on, and
each change leaves a little behind. A review stops that pile from growing: for each group that matters,
list who is in it, ask the owner, and remove what the owner doesn't approve. The National Institute of
Standards and Technology (NIST) Special Publication (SP) 800-53 asks for it in AC-2 j, reviewing accounts
"for compliance with account management requirements", and AC-6(7), reviewing the privileges of users
(`iam-primer`, Part 2). The Center for Internet Security (CIS) Controls v8 safeguard 5.3 asks to "delete
or disable any dormant accounts after a period of 45 days of inactivity".

### Groups inside groups

A group's `member` attribute can hold another group. Then every member of the inner group is, for most
systems, a member of the outer one too. `samba-tool group listmembers` prints the direct members only, so
a person who is in a group *inside* `netadmins` doesn't appear there.

LDAP can follow the chain for you. Microsoft's `LDAP_MATCHING_RULE_IN_CHAIN`, the object identifier
`1.2.840.113556.1.4.1941`, "walks the chain of ancestry in objects all the way to the root until it finds
a match" (Microsoft Learn, Search filter syntax). The filter
`(memberOf:1.2.840.113556.1.4.1941:=CN=netadmins,…)` matches every object that is in `netadmins` at any
depth.

The systems that use a group don't all read it the same way. This lab compares three: the directory's
own chain, Keycloak's group mapper (here set to read direct members, `LOAD_GROUPS_BY_MEMBER_ATTRIBUTE`),
and the TACACS+ server's back end. A review that reads one of them can miss what another decides.

### Dormant, and never expiring

**Dormant** means an enabled account that nobody signs in with. AD records sign-ins in
`lastLogonTimestamp`, kept on every DC. It is not exact on purpose: the DC updates it only "if the value
is older [ current_time - msDS-LogonTimeSyncInterval ]", 14 days unless the domain changes it (Microsoft
Learn, Last-Logon-Timestamp attribute), so it can lag a real sign-in by about two weeks. That is fine
for "no sign-in in 90 days", and not for "when did she last sign in".

**Why it was built that way.** The attribute is meant to help find inactive accounts, not to give real-time
sign-in information. With the default interval it runs 9 to 14 days behind. The update decision includes a
random reduction of the interval, so that many accounts don't update at once and load replication
([Microsoft, The LastLogonTimeStamp Attribute: what it was designed for and how it
works](https://learn.microsoft.com/en-us/archive/blogs/askds/the-lastlogontimestamp-attribute-what-it-was-designed-for-and-how-it-works)).

For exact recent sign-ins, Microsoft's directory team points to the DCs' security event logs; here that is
the trail on log1 (iam-ops-audit).

<details class="deeper"><summary>Going deeper: where the last sign-in time came from</summary>

**The last sign-in time.** The replicated timestamp only arrived with Windows Server 2003; `iam-primer`,
"Going deeper: the three queries behind a review", tells why it was added and why it lags.

</details>

**A password that never expires** is a flag in `userAccountControl`, `DONT_EXPIRE_PASSWORD`, the value
65536 (`0x10000`; Microsoft Learn, UserAccountControl flags). `samba-tool user setexpiry --noexpiry` sets
it (Samba source, `samdb.py`). It is normal for an account a program uses and a finding for a person.
LDAP finds a flag with the bitwise rule `1.2.840.113556.1.4.803`, `LDAP_MATCHING_RULE_BIT_AND`:
`(userAccountControl:1.2.840.113556.1.4.803:=65536)` (Microsoft Learn, Search filter syntax).

## Part 1 — Expand the groups the way the systems do

### The idea

Start with the group that can change the network. Read its direct members, then its members through
every group, and set the two lists side by side: whoever is only in the second list got in through a
group nobody looks at. Then ask the two systems that grant the router access what they decide for that
person.

```show
title: "Who is in netadmins? Three answers"
text: "Step through the direct list, the chain, and what Keycloak and tacacs1 each decide."
simplifies: "One inner group, one level deep. Names are left out: yours are drawn when the lab starts."
scene:
  type: table
  from: "iam-ops-review configs: dc1.sh (seeded groups), idp.sh (group mapper), tacacs1.sh (ruleset)"
tables:
  "netadmins":
    columns: [view, bob, the project group's member]
    rows:
      - ["samba-tool group listmembers", "listed", "not listed (the group is)"]
      - ["LDAP in-chain filter", "member", "member"]
      - ["Keycloak's token groups", "netadmins", "?"]
      - ["tacacs1's profile on r1", "netadmin", "?"]
simulate:
  - caption: "listmembers prints the direct members: bob, and a group, projects-2024. The person inside that group isn't on the list."
    mark: {netadmins: {"samba-tool group listmembers": {"the project group's member": warn}}}
  - caption: "The in-chain filter follows the group and finds the person: for the directory, they are in netadmins."
    mark: {netadmins: {"LDAP in-chain filter": {"the project group's member": bad}}}
  - caption: "Keycloak's mapper reads direct members only. What does the person's token say? You read it in Task 1."
    mark: {netadmins: {"Keycloak's token groups": {"the project group's member": info}}}
  - caption: "tacacs1 decides r1's profile from the person's groups at each login. Read what its log says for the person."
    mark: {netadmins: {"tacacs1's profile on r1": {"the project group's member": info}}}
```

**Predict.** `projects-2024` is inside `netadmins`. Will its member get `r1`'s admin profile from
`tacacs1`, the read-only one, or none?

**Task 1.** On `dc1`, list `netadmins` both ways and write the name of the person who is in it only
through another group:

```bash on:dc1
B=DC=ad,DC=harbor,DC=test
samba-tool group listmembers netadmins
ldbsearch -H /var/lib/samba/private/sam.ldb -b $B "(&(objectClass=user)(memberOf:1.2.840.113556.1.4.1941:=CN=netadmins,OU=Staff,$B))" sAMAccountName | grep '^sAMAccountName'
mkdir -p /root/review
echo NAME > /root/review/nested
```

- `B=…`: the domain's base distinguished name (DN), to keep the next line short.
- `ldbsearch -H FILE -b BASE FILTER ATTRIBUTES`: Samba's own LDAP-style search, here straight on the
  directory's database file (ldbsearch(1)). `(&(objectClass=user)(…))` keeps people and other accounts,
  not groups; the in-chain rule follows every group inside `netadmins`.
- Replace `NAME` with the account that the second list has and the first doesn't.

Then compare the systems. On `ws1`, log in to `r1` as that person, and sign in to `app1` to read the
token's groups (replace `NAME` and its password):

```bash on:ws1
try-login NAME Name-2026 r1 "show version" | head -3
pyite-sso-walk --user NAME --password Name-2026 $PYITE_WEB_ORIGIN_APP1_80/whoami | tail -1
```

- `try-login USER PASSWORD r1 COMMAND`: one SSH password login to `r1`, through `tacacs1`, running one
  command (a lab tool on `ws1`).
- `/whoami` on `app1` prints the token's claims, `OIDC_CLAIM_groups` among them.

On `tacacs1`, the authorization log says which profile the person got:

```bash on:tacacs1
tail -5 /var/log/tac_plus-ng/authz.log
```

### What happened

In this lab's first capture, `listmembers` and the in-chain search disagreed by one person (yours is drawn
when the lab starts):

```text
bob
projects-2024
```

```text
sAMAccountName: ivy
sAMAccountName: bob
```

A second capture drew `jon`. His login to `r1`, and `tacacs1`'s logs for it:

```text
Hostname             : r1
Chassis Type         : 7220 IXR-D2L
```

```text
2026-12-26 03:58:00 +0000 10.60.0.1	jon	ssh	10.60.0.31	shell login succeeded
2026-12-26 03:58:00 +0000 10.60.0.1	jon	ssh	10.60.0.31	netadmin	permit	shell	
```

His token at `app1`, from Keycloak's mapper, which reads direct members:

```text
user: jon
OIDC_CLAIM_groups=projects-2024,staff
```

The answer to the prediction: the admin profile. `tacacs1` decides from the groups the directory gives
for jon, through the chain, though no list of `netadmins`'s members names him; Keycloak's token doesn't say
`netadmins` at all. Two systems, two answers. After Task 3, the same login
got the read-only profile, from `staff`:

```text
2026-12-26 04:03:30 +0000 10.60.0.1	jon	ssh	10.60.0.31	netviewer	permit	shell	
```

```quiz
question: "samba-tool group listmembers netadmins shows bob and projects-2024. What does a reviewer still have to do before saying who is in netadmins?"
choices:
  - text: "Expand projects-2024, and any group inside it, to the people in it"
    correct: true
    why: "A group inside a group passes its members on. The in-chain filter does the expansion in one search."
  - text: "Nothing: groups don't count as members"
    why: "For the directory, and for systems that follow the chain, every member of projects-2024 is in netadmins."
  - text: "Ask Keycloak, because it decides for every system"
    why: "Keycloak decides only for its apps, and only as its mapper is set; tacacs1 decides r1 on its own."
```

## Part 2 — Dormant accounts and passwords that never expire

### The idea

The powerful groups first: who in `Domain Admins` hasn't signed in for 90 days? Then the whole domain:
which accounts have a password that never expires? Each answer is one search, plus reading the dates.

```show
title: "Reading lastLogonTimestamp"
text: "Step through how a 64-bit time in AD turns into 'days since the last sign-in'."
simplifies: "The value shown is an example of the format; yours come from your directory."
scene:
  type: terminal
  host: "root@dc1"
  prompt: "#"
  from: "iam-ops-review on dc1: date(1); Microsoft Learn, Last-Logon-Timestamp attribute"
simulate:
  - caption: "lastLogonTimestamp counts 100-nanosecond steps since January 1, 1601, UTC."
    run:
      cmd: "t=134105000000000000"
      out: ""
  - caption: "Divide by 10,000,000 for seconds, then subtract 11,644,473,600, the seconds from 1601 to 1970, for Unix time."
    run:
      cmd: "date -u -d @$(( t / 10000000 - 11644473600 )) +%F"
      out: "2025-12-12"
  - caption: "Compare with today: more than 90 days ago is dormant for this office. No value at all means the account has never signed in."
```

**Predict.** An account in `Domain Admins` has a `lastLogonTimestamp` from 20 days ago. Can you be sure
its owner hasn't signed in this week?

**Task 2.** On `dc1`, read the sign-in dates of everyone in `Domain Admins`, through every group, and list
every account whose password never expires:

```bash on:dc1
B=DC=ad,DC=harbor,DC=test
for u in $(ldbsearch -H /var/lib/samba/private/sam.ldb -b $B "(&(objectClass=user)(memberOf:1.2.840.113556.1.4.1941:=CN=Domain Admins,CN=Users,$B))" sAMAccountName | sed -n 's/^sAMAccountName: //p'); do
  t=$(samba-tool user show $u --attributes=lastLogonTimestamp | sed -n 's/^lastLogonTimestamp: //p')
  echo "$u last sign-in: $([ -n "$t" ] && date -u -d @$(( t / 10000000 - 11644473600 )) +%F || echo never)"
done
ldbsearch -H /var/lib/samba/private/sam.ldb -b $B "(&(objectClass=user)(userAccountControl:1.2.840.113556.1.4.803:=65536))" sAMAccountName | sed -n 's/^sAMAccountName: //p' | sort
```

- The `for` loop reads each member's `lastLogonTimestamp` and prints it as a date; `never` when it is
  empty.
- `(userAccountControl:1.2.840.113556.1.4.803:=65536)`: every account with the bit 65536,
  `DONT_EXPIRE_PASSWORD`, set.
- `sed -n 's/^sAMAccountName: //p'`: keep only the names.

Then write what you found: the enabled person in `Domain Admins` with no sign-in for 90 days, and the
list of names with the flag:

```bash on:dc1
echo NAME > /root/review/dormant
ldbsearch -H /var/lib/samba/private/sam.ldb -b DC=ad,DC=harbor,DC=test "(&(objectClass=user)(userAccountControl:1.2.840.113556.1.4.803:=65536))" sAMAccountName | sed -n 's/^sAMAccountName: //p' | sort > /root/review/never-expires
```

### What happened

Before Task 3, the dates of everyone in `Domain Admins` through every group, in this lab's capture (your
names differ):

```text
leo last sign-in: 2026-06-08 (134254343520000000)
Administrator last sign-in: 2026-12-25 (134427143230903360)
```

and the accounts with `DONT_EXPIRE_PASSWORD`:

```text
Guest
SRV1$
leo
svc-keycloak
svc-keycloak2
svc-radius
svc-scanner
svc-tacacs
```

Look for the people among the programs: here `leo`, the dormant administrator. `SRV1$` is `srv1`'s
computer account, whose password `srv1` changes on its own; `Guest` is a built-in account. And
`samba-tool domain passwordsettings show` on this domain says `Maximum password age (days): 0`: no
password expires at all, flag or not, which is a finding of its own for the review.

The answer to the prediction: not for the whole week. The DC replaces the value once it is older than the
sync interval, 14 days by default less a random reduction. A sign-in in the last few days would have found a
value older than that and replaced it. One about a week ago may have found it still young enough, and
left no trace.

The newer the stored date, the more it can hide: a date from 10 days ago can hide a sign-in from this
morning.

```quiz
question: "The never-expires list has svc-radius and a person's account. Which is the finding?"
choices:
  - text: "The person's: a person's password should expire or be replaced by a stronger sign-in, while a program's account is changed by a planned rotation"
    correct: true
    why: "Microsoft lists never-expiring passwords as a clue for service accounts. On a person it means the password policy doesn't reach them."
  - text: "svc-radius: no account should have the flag"
    why: "A bind account's password is rotated on a plan, as iam-ops-service-accounts does, not by expiry that would stop the service."
  - text: "Neither: the domain's maximum password age is 0, so nothing expires anyway"
    why: "True in this lab domain, and itself a finding for the review; the flag still marks who would stay exempt once a policy is set."
```

## Part 3 — Decide, remove, and prove nobody approved was hurt

### The idea

A review ends with decisions, written down with the owner's name, and then changes. Remove the inner
group from `netadmins` rather than the person from the inner group: the project ended, so the group's
link to the router goes. Take the old administrator out of `Domain Admins` and disable the account;
disable the account nobody owns. Then prove bob, who is approved, still works.

```show
title: "Findings to decisions"
text: "Step through each finding, the owner's answer, and the change it leads to."
simplifies: "Three findings, the ones this office has. A real review has a line per member of each group."
scene:
  type: table
  from: "iam-ops-review Task 3; the owners' answers in the Scenario"
tables:
  decisions:
    columns: [finding, owner says, change]
    rows:
      - ["projects-2024 inside netadmins", "only bob", "remove the group from netadmins"]
      - ["dormant member of Domain Admins", "only Administrator", "remove, and disable the account"]
      - ["stray svc- account", "no owner", "disable"]
simulate:
  - caption: "Each finding meets the owner's answer. The change follows from both, and is the smallest one that makes them agree."
    mark: {decisions: {"projects-2024 inside netadmins": {change: ok}}}
  - caption: "The dormant administrator is disabled, not deleted: the account keeps its history for the audit trail, as for any leaver."
    mark: {decisions: {"dormant member of Domain Admins": {change: ok}}}
  - caption: "An account with no owner is disabled first. If something breaks, its owner appears, and you enable it again."
    mark: {decisions: {"stray svc- account": {change: warn}}}
```

**Predict.** After you take `projects-2024` out of `netadmins`, does its member need anything else done
before `tacacs1` stops giving the admin profile?

**Task 3.** On `dc1`, write the decisions, then make the changes (replace `DORMANT` and `LEFTOVER` with
your names):

```bash on:dc1
cat > /root/review/decisions <<'DEC'
netadmins (owner: network team): bob keep; projects-2024 remove (project ended)
Domain Admins (owner: IT manager): Administrator keep; DORMANT remove and disable (no sign-in in 90 days)
LEFTOVER (no owner): disable
DEC
samba-tool group removemembers netadmins projects-2024
samba-tool group removemembers "Domain Admins" DORMANT
samba-tool user disable DORMANT
samba-tool user disable LEFTOVER
```

- `cat > FILE <<'DEC' … DEC`: write the lines between the markers to the file.
- `LEFTOVER`: the account Task 1 of `iam-ops-service-accounts` found outside `OU=Services`, made for a
  tool that is gone.

Then, on `ws1`, prove bob still works:

```bash on:ws1
try-login bob Bob-2026 r1 "show version" | head -3
pyite-sso-walk --user bob --password Bob-2026 $PYITE_WEB_ORIGIN_APP1_80/admin/ | tail -1
```

### What happened

The decisions the reference solution wrote, in this capture:

```text
netadmins (owner: network team): bob keep; projects-2024 remove (project ended 2024, ivy reached netadmins through it)
Domain Admins (owner: IT manager): Administrator keep; leo remove and disable (no sign-in for 90+ days, moved jobs)
svc-scanner (no owner found): disable
```

and bob, afterwards, still logs in to `r1` and opens `app1`'s admin pages:

```text
Hostname             : r1
Chassis Type         : 7220 IXR-D2L
final: 200 at http://ms4hh--iam-ops--app1--80.localhost:8081/admin/: app1 admin pages
```

<details class="deeper"><summary>Answer to the prediction</summary>

No, nothing else on the account. tacacs1 picks the profile from the person's groups when they log in,
and with projects-2024 out of netadmins only the staff rule still matches. Part 1's last log line
shows it: after Task 3, jon's later login got netviewer, not netadmin.

That capture doesn't show how soon the change takes effect: its two logins are over five minutes apart.
tacacs1 keeps answers from dc1 for 120 seconds by default (iam-ops-lifecycle, Part 2), so unless
you turned that cache off, wait two minutes before you test.

</details>

```quiz
question: "Why does the review disable the old administrator's account instead of deleting it?"
choices:
  - text: "The account keeps its history, and can be enabled again if the decision turns out wrong"
    correct: true
    why: "Disabling ends its use at once; the audit trail and a rollback still have the object."
  - text: "Samba can't delete a member of Domain Admins"
    why: "It can; the order and the record are the reasons."
  - text: "A deleted account would still sign in"
    why: "A deleted account can't sign in; disabling just keeps more options."
```

## Summary

- A review lists who is in each group that matters, asks the group's owner, and removes what the owner
  doesn't approve.
- A list of direct members misses the people in a group inside the group. The in-chain search follows every
  level, and you used it to find a person no list of members named.
- Systems read the same groups differently. For one person, the TACACS+ server gave the router's admin
  profile while Keycloak's token didn't name the group at all.
- The last sign-in time in AD lags by up to about two weeks on purpose. It is good enough to find an account
  unused for 90 days, and not to say when someone last signed in.
- A password that never expires is normal for a program's account and a finding for a person's.
- You wrote each decision down with its owner, made the smallest change that followed from it, disabled
  accounts rather than deleting them, and proved that the approved person still works.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Access review | listing a group's members, asking its owner, and removing what the owner doesn't approve | What a review asks |
| Group owner | the person who says yes or no to each member, and who shouldn't also make the change | What a review asks |
| Nested group | a group that is a member of another group, and passes its members on | Groups inside groups |
| In-chain matching rule | the LDAP rule that follows membership through every level of nesting | Groups inside groups |
| Direct member | an account or group named in the group's own member list | Groups inside groups |
| Dormant account | an enabled account that nobody signs in with | Dormant, and never expiring |
| Sync interval | how old the stored sign-in time must be before the DC updates it, 14 days by default | Dormant, and never expiring |
| Never-expiring password | a flag on an account that exempts its password from expiry | Dormant, and never expiring |
| Review decision | the written record of each finding, the owner's answer and the change | Part 3 — Decide, remove, and prove nobody approved was hurt |

## Verify

```bash
labctl check iam-ops-review
```

## Security lens

- **Review what each system decides.** **Threat:** a person who reaches the router through a group
  nobody reads. **Defense:** expand groups through every level, and compare with what the systems that
  grant access decide (AC-6(7)).
- **Dormant powerful accounts are the best target.** Nobody notices when they are used. **How you'd
  notice:** a sign-in on an account whose `lastLogonTimestamp` was months old; `iam-ops-audit`'s trail on
  `log1` shows it.
- **Owners, not admins, approve.** The person who makes the change shouldn't be the one who decides who
  keeps access.
- **Write it down.** `/root/review/decisions` is the record the next review starts from.

## Further consideration

1. `lastLogonTimestamp` can lag by two weeks. Which attribute would give the exact last sign-in, and why
   does a domain with several DCs make it harder to read?
2. Keycloak's mapper here reads direct members only. What would change in the office if it followed the
   chain, as tacacs1 does?
3. How often would you run this review, and which part of it could a script do every night?

## Reference

- [NIST SP 800-53 Rev. 5 (csrc.nist.gov)](https://csrc.nist.gov/pubs/sp/800/53/r5/upd1/final): AC-2 j,
  AC-6(7) (Introduction, Concepts, Security lens)
- [CIS Controls v8, Control 5 Account Management](https://www.cisecurity.org/controls/account-management):
  safeguard 5.3, dormant accounts after 45 days (Introduction, Concepts)
- [Search filter syntax (Microsoft Learn)](https://learn.microsoft.com/en-us/windows/win32/adsi/search-filter-syntax):
  `LDAP_MATCHING_RULE_IN_CHAIN` 1.2.840.113556.1.4.1941, `LDAP_MATCHING_RULE_BIT_AND` 1.2.840.113556.1.4.803 (Concepts, Parts 1, 2)
- [Last-Logon-Timestamp attribute (Microsoft Learn)](https://learn.microsoft.com/en-us/windows/win32/adschema/a-lastlogontimestamp)
  and [ms-DS-Logon-Time-Sync-Interval](https://learn.microsoft.com/en-us/windows/win32/adschema/a-msds-logontimesyncinterval):
  when the value is updated (Concepts, Part 2)
- [UserAccountControl property flags (Microsoft Learn)](https://learn.microsoft.com/en-us/troubleshoot/windows-server/active-directory/useraccountcontrol-manipulate-account-properties):
  `DONT_EXPIRE_PASSWORD` 65536, `ACCOUNTDISABLE` 2 (Concepts, Part 2)
- [Samba source, python/samba/samdb.py (github.com/samba-team/samba)](https://github.com/samba-team/samba/blob/master/python/samba/samdb.py):
  `setexpiry --noexpiry` sets `DONT_EXPIRE_PASSWORD` (Concepts)
- [ldbsearch(1) (samba.org)](https://www.samba.org/samba/docs/current/man-html/ldbsearch.1.html) and
  [samba-tool(8)](https://www.samba.org/samba/docs/current/man-html/samba-tool.8.html) (Parts 1-3)
- [Keycloak Server Administration Guide (keycloak.org)](https://www.keycloak.org/docs/latest/server_admin/index.html):
  the LDAP group mapper and its membership strategies (Concepts, Part 1)
- [tac_plus-ng documentation (github.com/MarcJHuber/event-driven-servers)](https://github.com/MarcJHuber/event-driven-servers/blob/master/doc/tac_plus-ng.txt):
  `memberof` in rules, the authorization log (Part 1)
- [Williams, W., The LastLogonTimeStamp Attribute: what it was designed for and how it works, Ask the
  Directory Services Team, Microsoft (learn.microsoft.com)](https://learn.microsoft.com/en-us/archive/blogs/askds/the-lastlogontimestamp-attribute-what-it-was-designed-for-and-how-it-works):
  lastLogon not replicated, the timestamp added in Windows Server 2003, 9 to 14 days behind, the random
  offset against replication load, security event logs for real-time tracking (Concepts)
