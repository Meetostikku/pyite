# Joiners and movers: access by role, and a date it ends

## Introduction

**What it is.** `iam-primer` told the module's story: access changes at three moments, when a person
joins, moves and leaves, and each change has to reach every system that trusts the directory. This lab
does the first two. A joiner gets an account with the groups of a role, a contractor gets an end date, and
a mover gets the new role's groups and loses the old ones.

**The problem it solves.** Without roles, access is copied person by person ("the same as Sam"), and
nobody can say later why anyone has what they have. A mover who keeps every old group collects access
from every job they ever held.

**Where roles came from.** Giving rights to roles instead of people is role-based access control (RBAC);
`iam-primer`, Part 2, tells who formalized it and when it became a standard.

**Where it's used today.** The same words run cloud directories: Microsoft Entra ID Governance's
lifecycle workflows are built on the joiner, mover and leaver phases, and its mover is someone who
"moves between boundaries within an organization" ([Microsoft Learn, What are lifecycle
workflows?](https://learn.microsoft.com/en-us/entra/id-governance/what-are-lifecycle-workflows)).

**Where this lab fits.** This is the first lab of the iam-ops series in the id-operations module, on one
office whose directory is Samba Active Directory. The next lab, `iam-ops-lifecycle`, does the third kind of
change, a leaver; `iam-ops-audit`, `iam-ops-service-accounts` and `iam-ops-review` follow.

## Before you start

- `iam-primer`, Part 1 ("Joiner, mover, leaver") and Part 2 ("Least privilege and access reviews"): why
  access follows a role, and why a mover is the case that most often goes wrong.
- `ad-domain-users-ous`: `samba-tool user create`, organizational units (OUs) and groups in the id-ad module.
- The id-sso module: how Keycloak puts a person's groups in the token `app1` reads.

## Scenario

Harbor's human resources (HR) team sends the account manager a short list each morning: who starts, who
changes teams, who leaves. Today's list has a new hire, a contractor, and carol, who moves from the help
desk to ops. You turn the list into accounts on `dc1`, the office's only domain controller, and then
check at the systems people actually use that each person reaches what the new role allows, and nothing
more. The next lab, `iam-ops-lifecycle`, does the third kind of change: a leaver.

| Node | Address | Role today |
|---|---|---|
| `dc1` | 10.60.0.11 | Samba 4.22.11 Active Directory (AD) Domain Controller (DC) for `ad.harbor.test`: the directory, the Key Distribution Center (KDC) and the Domain Name System (DNS). Today's HR list is `/root/hr/today.csv` here |
| `idp` | 10.60.0.10 | Keycloak 26.8.4, realm `harbor`, reading `dc1` over LDAPS (the Lightweight Directory Access Protocol over Transport Layer Security), read-only, with no cache |
| `app1` | 10.60.0.21 | the intranet: Apache with mod_auth_openidc 2.4.17, an OpenID Connect (OIDC) client of Keycloak. `/helpdesk/` is for the group helpdesk, `/admin/` for ops |
| `srv1` | 10.60.0.22 | a Linux server in the domain: the System Security Services Daemon (SSSD) 2.10.1 |
| `ws1` | 10.60.0.31 | a staff workstation, with `pyite-sso-walk`, a scripted browser |
| `radius1`, `tacacs1`, `r1`, `log1`, `sw1` | | the Wi-Fi's Remote Authentication Dial-In User Service (RADIUS) server, the router's Terminal Access Controller Access-Control System Plus (TACACS+) server, the router, the log server and the switch: the rest of the office |

**Lab credentials** (lab-only test values): erin `Erin-2026`, frank `Frank-2026`, carol `Carol-2026`;
the domain's Administrator `Harbor-Admin-2026`. On `dc1`, `samba-tool` runs as the domain's
administrator without a password.

**When the lab has just started**, Keycloak needs a few minutes more than the other nodes: it starts, then
connects the domain as its user store and adds app1, in the background. Until then a sign-in finds nobody.
On `ws1`, `wait-keycloak` waits (at most 5 minutes) and prints `Keycloak is ready` when it is done.

## Concepts for this lab

### Access by role

**The plain idea.** If every new person gets "the same access as Sam", access grows one copy at a time,
and nobody can say why anyone has what they have. The office instead names a few **roles** and gives each
role a fixed set of groups. A joiner gets the groups of the role; a mover gets the new role's groups and
loses the old ones. The National Institute of Standards and Technology (NIST) Special Publication (SP)
800-53 asks for this in control AC-2: authorize access "based on" a valid need, and modify it when a
person's role changes (`iam-primer`, Part 1). The Center for Internet Security (CIS) Controls v8
safeguard 6.8 asks to "define and maintain role-based access control".

**Why roles.** This is role-based access control (RBAC). NIST gives the reason for it: security
administration is costly and prone to error when administrators write access lists for each user one by one.
With roles, the work becomes deciding what each job needs and putting people in the right roles. "Same as
Sam" is the per-user way, one copy at a time.

Harbor's roles, as the office decided them:

| Role (HR's word) | Groups in the domain | What the groups open today |
|---|---|---|
| `helpdesk` | `staff`, `helpdesk` | `app1`'s helpdesk queue (`/helpdesk/`); a read-only login to `r1` (`staff`) |
| `ops` | `staff`, `ops` | `app1`'s admin pages (`/admin/`); a read-only login to `r1` |
| `contractor` | `contractors` | `app1`'s pages that any signed-in person sees; nothing on `r1` |

The groups decide everything downstream: `app1` reads the `groups` claim of the token Keycloak gives it
(`Require claim groups:helpdesk` in its configuration), and the router's TACACS+ server reads the
person's groups from `dc1` at each login.

### An end date that needs no one

A contractor's access should end when the contract does, whether or not anyone remembers.
Active Directory keeps an end date on every account, `accountExpires`: "the date when the account
expires", in 100-nanosecond intervals since January 1, 1601, Coordinated Universal Time (UTC); 0 or
`0x7FFFFFFFFFFFFFFF` means it never expires (Microsoft Learn, Account-Expires attribute). Once that time
passes, the domain controller refuses new sign-ins for the account. `samba-tool user setexpiry USER
--days=N` sets it N days from now; `--noexpiry` clears it (samba-tool(8)).

Windows records file times the same way.

<details class="deeper"><summary>Going deeper: why the count starts in 1601</summary>

**Why 1601.** Windows records file times in 100-nanosecond intervals since January 1, 1601, as Active
Directory does for an account's end date ([Chen,
2009](https://devblogs.microsoft.com/oldnewthing/20090306-00/?p=18913)); `iam-primer`, "Going deeper: an
end date on the account (accountExpires)", tells why that year.

</details>

### What a change reaches, and when

Changing a group on `dc1` changes the directory at once. Each other system learns about it the next time
it asks, as `iam-ops-lifecycle` measures for a disable:

| System | Reads a person's groups | So after a change |
|---|---|---|
| Keycloak | from `dc1`, at each sign-in (no cache) | the next sign-in has the new groups |
| `app1` | from the token, at sign-in | a session already open keeps the token it got, with the old groups |
| SSSD on `srv1` | from `dc1`, then from its cache for `entry_cache_timeout` (5400 s by default, sssd.conf(5)) | `id` can't be relied on, and may show old groups or only some of them, until the copy expires or `sss_cache` expires it |

## Part 1 — A joiner, by role

### The idea

The list says what to make; the role table says which groups. Create the account in `OU=Staff`, where
the office keeps its people, then add the role's groups. Read the result back from the directory, not
from your own commands.

```show
title: "erin joins: from HR's line to what app1 lets her open"
text: "Step through one joiner: the line in HR's list, the account and groups on dc1, and the token app1 reads."
simplifies: "Keycloak's password check against dc1 and the token's signature are left out."
scene:
  type: ladder
  from: "iam-ops-joiner-mover configs: dc1.sh (HR list), app1.sh (Require claim groups:helpdesk)"
  parties: [{hr: "HR list"}, {dc1: "dc1 (AD)"}, {idp: "idp (Keycloak)"}, {app1: "app1"}]
simulate:
  - caption: "HR's line: join, erin, role helpdesk. The role table turns helpdesk into two groups: staff and helpdesk."
    send: [{from: hr, to: dc1, label: "join erin, role helpdesk"}]
  - caption: "On dc1: samba-tool user create makes the account in OU=Staff, then the two groups get her as a member."
    mark: {dc1: {text: "erin: staff, helpdesk", tone: ok}}
  - caption: "erin signs in to app1. Keycloak checks her password at dc1 and reads her groups there, with no cache."
    send: [{from: app1, to: idp, label: "sign-in"}, {from: idp, to: dc1, label: "erin's groups?"}, {from: dc1, to: idp, label: "staff, helpdesk"}]
  - caption: "The token's groups claim says helpdesk, so app1 opens the helpdesk queue for her. The admin pages want ops, which she doesn't have."
    send: [{from: idp, to: app1, label: "token: groups staff, helpdesk"}]
    mark: {app1: {text: "helpdesk yes, admin no", tone: ok}}
```

**Predict.** erin has never signed in before. Will Keycloak know her the first time she tries, or does
someone have to add her there too?

**Task 1.** On `dc1`, read today's list, create erin, and give her the groups of her role:

```bash on:dc1
cat /root/hr/today.csv
samba-tool user create erin Erin-2026 --userou=OU=Staff --given-name=Erin --surname=Harbor --mail-address=erin@harbor.test
samba-tool group addmembers staff erin
samba-tool group addmembers helpdesk erin
samba-tool user show erin --attributes=memberOf,userAccountControl
```

- `samba-tool user create NAME PASSWORD`: a new user; `--userou=OU=Staff` makes it in that OU, and the
  name and mail options fill in the attributes Keycloak and the mail system read (samba-tool(8)).
- `samba-tool group addmembers GROUP MEMBERS`: add members to a group.
- `samba-tool user show NAME --attributes=LIST`: read the account back. `memberOf` lists the groups that
  hold her; `userAccountControl` 512 is a normal, enabled account.

Then, on `ws1`, sign in as erin the way a browser does, to the helpdesk queue and to the admin pages:

```bash on:ws1
A=$PYITE_WEB_ORIGIN_APP1_80
pyite-sso-walk --user erin --password Erin-2026 $A/helpdesk/ | tail -1
pyite-sso-walk --user erin --password Erin-2026 $A/admin/ | tail -1
```

- `A=$PYITE_WEB_ORIGIN_APP1_80`: `app1`'s address as a browser sees it. PYITE sets this variable on
  `ws1` when the lab starts.
- `pyite-sso-walk --user U --password P URL`: follow every redirect of a sign-in through Keycloak's form,
  as that person, and print each request; `tail -1` keeps its last line, `final:`, the page it ended on.

**In the browser.** [Open app1](web:app1:80) and sign in as erin: the front page links both pages.

### What happened

Today's list, from this lab's capture (your end date differs: it is drawn when the lab starts):

```text
# Harbor HR: changes for 2026-12-25
action,user,given,surname,role,ends
join,erin,Erin,Harbor,helpdesk,
join,frank,Frank,Harbor,contractor,2027-04-17
move,carol,Carol,Harbor,ops,
```

Look for `memberOf` lines for `staff` and `helpdesk`, and `userAccountControl: 512`:

```text
dn: CN=Erin Harbor,OU=Staff,DC=ad,DC=harbor,DC=test
userAccountControl: 512
memberOf: CN=staff,OU=Staff,DC=ad,DC=harbor,DC=test
memberOf: CN=helpdesk,OU=Staff,DC=ad,DC=harbor,DC=test
```

Her two walks end on the queue and on a refusal (the lab's origin shown is the capture's):

```text
final: 200 at http://ms4hh--iam-ops--app1--80.localhost:8081/helpdesk/: app1 helpdesk queue
final: 401 at http://ms4hh--iam-ops--app1--80.localhost:8081/admin/: Unauthorized
```

With `--show`, the walk prints the page; `/whoami` lists the claims `app1` received, among them
`OIDC_CLAIM_groups=helpdesk,staff`. The answer to the prediction: Keycloak knew her at once. Nobody added
her there; it read her from `dc1` at her first sign-in.

```quiz
question: "erin was added to helpdesk on dc1 a minute ago and signs in to app1 for the first time. Why does her token already say helpdesk?"
choices:
  - text: "Keycloak reads her groups from dc1 at each sign-in, with no cache, so a new sign-in sees today's groups"
    correct: true
    why: "The federation is read-only with cache policy NO_CACHE; the group mapper reads the member attribute of the domain's groups."
  - text: "Someone has to add erin to the group in Keycloak too"
    why: "Keycloak brings the domain's people and groups in through its user federation; nobody adds her by hand."
  - text: "app1 reads the domain itself"
    why: "app1 only reads the token's groups claim. Keycloak built that claim from dc1's answer."
```

## Part 2 — A contractor, with an end date

### The idea

frank's line in the list has a date in the `ends` column. Give his account that date as `accountExpires`,
and access to everything that asks `dc1` ends on it by itself. `setexpiry` counts days from now, so work
out how many days are left until that date.

```show
title: "frank's account, before and after setexpiry"
text: "Step through the account's end date as dc1 stores it."
simplifies: "Only the attributes this Part changes. The numbers are explained in the text; your date differs, because the list's end date is drawn when the lab starts."
scene:
  type: table
  from: "iam-ops-joiner-mover solution task2; Microsoft Learn, Account-Expires attribute"
tables:
  "dc1: frank":
    columns: [attribute, value]
    rows:
      - [memberOf, "CN=contractors,OU=Staff,…"]
      - [accountExpires, "never (9223372036854775807)"]
simulate:
  - caption: "samba-tool user create makes an account that never expires: accountExpires holds the largest 64-bit number."
    mark: {"dc1: frank": {accountExpires: warn}}
  - caption: "setexpiry --days=N writes now plus N days, in 100 ns steps since 1601 UTC. From then on, dc1 refuses his new sign-ins."
    tables: {"dc1: frank": {set: [[accountExpires, "the contract's last day"]]}}
    mark: {"dc1: frank": {accountExpires: ok}}
  - caption: "Nothing has to happen on that day: no ticket, no reminder. It also protects against the leaver step being forgotten."
```

**Predict.** On the day frank's account expires, which of the office's systems will notice by
themselves, and which will need the leaver steps of `iam-ops-lifecycle` anyway?

**Task 2.** On `dc1`, read frank's end date from the list, create his account with the contractor role,
and set the account to expire on that date:

```bash on:dc1
d=$(awk -F, '$1=="join" && $2=="frank" {print $6}' /root/hr/today.csv); echo "contract ends $d"
n=$(( ( $(date -u -d "$d" +%s) - $(date -u -d "$(date -u +%F)" +%s) ) / 86400 )); echo "$n days from today"
samba-tool user create frank Frank-2026 --userou=OU=Staff --given-name=Frank --surname=Harbor --mail-address=frank@harbor.test
samba-tool group addmembers contractors frank
samba-tool user setexpiry frank --days=$n
samba-tool user show frank --attributes=accountExpires,memberOf
```

- `awk -F, '$1=="join" && $2=="frank" {print $6}'`: split each line at commas and print the sixth
  field, `ends`, of frank's join line (awk(1)).
- `date -u -d DATE +%s`: a date as Unix seconds, UTC (date(1)); the difference divided by 86400 is days.
- `samba-tool user setexpiry USER --days=N`: the account expires N days from now (samba-tool(8)).

### What happened

The end date and the days, as the capture printed them:

```text
contract ends 2027-04-17
113 days from today
```

```text
dn: CN=Frank Harbor,OU=Staff,DC=ad,DC=harbor,DC=test
userAccountControl: 512
memberOf: CN=contractors,OU=Staff,DC=ad,DC=harbor,DC=test
accountExpires: 134524778770000000
```

`134524778770000000` is in 100 ns steps since 1601: divided by 10,000,000 and less 11,644,473,600 it is Unix
time 1808004277, which `date -u -d @1808004277` prints as April 17, 2027, 23:24:37 UTC: 113 days after the
moment of the command. `userAccountControl` stays 512: an end date is not a disable.

To see what the date does, the capture made a throw-away account, `tempexp`, with `setexpiry --days=0`,
and tried a Kerberos sign-in from `ws1`:

```text
kinit: Client's credentials have been revoked while getting initial credentials
```

That is the KDC refusing an expired account (then `samba-tool user delete tempexp` removed it). The
answer to the prediction: everything that asks `dc1` at sign-in notices on the day by itself, the KDC,
Keycloak's sign-in, RADIUS, `tacacs1`. What was given out before, a ticket, a session or a cached copy,
still needs the leaver steps.

```quiz
question: "frank's account expired last night. He still has a browser session open on app1 from yesterday. What happens at his next click?"
choices:
  - text: "app1 may still serve him: its session doesn't ask dc1 unless it refreshes at Keycloak"
    correct: true
    why: "Expiry stops new sign-ins at dc1. Sessions and tickets already given out last until each system asks again, as iam-ops-lifecycle measures."
  - text: "He is signed out at midnight everywhere"
    why: "Nothing tells app1 or srv1 at midnight; each finds out when it next asks dc1."
  - text: "Keycloak deletes his account"
    why: "Keycloak reads the domain read-only; an expired account stays, refused."
```

## Part 3 — A mover: the old groups go first

### The idea

carol has worked on the help desk; from today she is in ops. The safe order is to take away the old
role's groups first, then add the new ones. Done the other way round, or with the first half forgotten,
she ends with both roles: the classic "access creep" an access review later has to find
(`iam-primer`, Part 2).

Then check each system's own view. A fresh sign-in at `app1` reads her new groups. A session she already
had keeps the token it got this morning. SSSD on `srv1` answers from its own copy, which can be out of date
until it expires.

```show
title: "carol moves: three systems, three moments"
text: "Step through the move on dc1 and when each system sees it."
simplifies: "One session, one server; the cache times are SSSD's defaults, the order is the lab's."
scene:
  type: lanes
  from: "iam-ops-joiner-mover Task 3; sssd.conf(5) entry_cache_timeout; mod_auth_openidc session"
  lanes: [{dc1: "dc1 (AD)"}, {kc: "Keycloak sign-in"}, {sess: "old app1 session"}, {srv1: "srv1 (SSSD)"}]
  slots: [{before: "before"}, {remove: "remove helpdesk"}, {add: "add ops"}, {after: "after sss_cache"}]
start:
  mark: {dc1.before: "helpdesk", kc.before: "helpdesk", sess.before: "helpdesk", srv1.before: "helpdesk"}
simulate:
  - caption: "Before the move, every system agrees: carol is on the help desk."
    pins: {now: before}
  - caption: "First the old group goes. dc1 has it at once; so has the next sign-in at Keycloak. The open app1 session still says helpdesk. SSSD's copy is stale: id may still show helpdesk, or neither group."
    pins: {now: remove}
    mark: {dc1.remove: {text: "no group", tone: info}, kc.remove: {text: "no helpdesk", tone: ok}, sess.remove: {text: "helpdesk", tone: warn}, srv1.remove: {text: "stale copy", tone: warn}}
  - caption: "Then the new group. A fresh sign-in now opens the admin pages."
    pins: {now: add}
    mark: {dc1.add: {text: ops, tone: ok}, kc.add: {text: ops, tone: ok}, sess.add: {text: "helpdesk", tone: warn}, srv1.add: {text: "stale copy", tone: warn}}
  - caption: "sss_cache -u expires SSSD's copy, and id reads her from dc1 again. The old app1 session keeps the old token until it ends or refreshes."
    pins: {now: after}
    mark: {dc1.after: {text: ops, tone: ok}, kc.after: {text: ops, tone: ok}, sess.after: {text: "old token", tone: bad}, srv1.after: {text: ops, tone: ok}}
```

**Predict.** Right after the move, will `id carol@ad.harbor.test` on `srv1` show `ops`?

**Task 3.** On `dc1`, move carol: the old role's group first, then the new one:

```bash on:dc1
samba-tool group removemembers helpdesk carol
samba-tool group addmembers ops carol
samba-tool user show carol --attributes=memberOf
```

- `samba-tool group removemembers GROUP MEMBERS`: take members out of a group (samba-tool(8)).

On `srv1`, see the groups SSSD still has for her, expire its copy, and look again:

```bash on:srv1
id carol@ad.harbor.test
sss_cache -u carol@ad.harbor.test
id carol@ad.harbor.test
```

- `id USER`: the user's groups as this server sees them, here through SSSD (id(1)).
- `sss_cache -u USER`: "Invalidate specific user", so the next lookup asks `dc1` (sss_cache(8)).

Then, on `ws1`, sign in fresh as carol to both pages:

```bash on:ws1
A=$PYITE_WEB_ORIGIN_APP1_80
pyite-sso-walk --user carol --password Carol-2026 $A/admin/ | tail -1
pyite-sso-walk --user carol --password Carol-2026 $A/helpdesk/ | tail -1
```

### What happened

`dc1` has the move at once:

```text
dn: CN=Carol Harbor,OU=Staff,DC=ad,DC=harbor,DC=test
memberOf: CN=staff,OU=Staff,DC=ad,DC=harbor,DC=test
memberOf: CN=ops,OU=Staff,DC=ad,DC=harbor,DC=test
```

`srv1` didn't, in this lab's capture. Right after the two changes, `id` showed neither the old group nor
the new one (numbers shortened):

```text
uid=…1110(carol@ad.harbor.test) gid=…0513(domain users@ad.harbor.test) groups=…0513(domain users@ad.harbor.test),…1103(staff@ad.harbor.test)
```

and `sssctl user-show` said when SSSD would read her groups again:

```text
Cache entry last update time: 12/26/26 02:45:17
Cache entry expiration time: 12/26/26 04:15:17
Initgroups expiration time: 12/26/26 04:24:49
```

After `sss_cache -u`, the next `id` asked `dc1`:

```text
uid=…1110(carol@ad.harbor.test) gid=…0513(domain users@ad.harbor.test) groups=…0513(domain users@ad.harbor.test),…1104(ops@ad.harbor.test),…1103(staff@ad.harbor.test)
```

A first capture of the same steps showed `helpdesk` still there right after the removal. The answer to
the prediction: not reliably; what `id` prints in the minutes after a move depends on which parts of
SSSD's copy happen to be fresh. Then the fresh sign-ins:

```text
final: 200 at http://ms4hh--iam-ops--app1--80.localhost:8081/admin/: app1 admin pages
final: 401 at http://ms4hh--iam-ops--app1--80.localhost:8081/helpdesk/: Unauthorized
```

```quiz
question: "Why does the mover take the old groups away before adding the new ones?"
choices:
  - text: "If the second half is forgotten or fails, the person ends with less access, not with both roles"
    correct: true
    why: "A mover with both roles is access creep: nobody approved it, and only a review finds it later."
  - text: "Samba refuses to add a group while another one is set"
    why: "A user can be in many groups at once; that is exactly the risk."
  - text: "Keycloak can only read one group per person"
    why: "The token's groups claim lists every group Keycloak found."
```

## Summary

- Access follows a role. A joiner gets the groups of the role, not a copy of a colleague's access.
- You created a new hire from a line in HR's list, gave her two groups on the domain controller, and saw a
  web app open the right page at her first sign-in. Nothing was set by hand in Keycloak or the app.
- An end date on the account stops new sign-ins on the day by itself. It is not a disable: the account's
  flags stay the same.
- What was given out before the end date, such as a ticket, a session or a cached copy, still needs the
  leaver steps.
- A mover loses the old role's groups first. If the second half is forgotten, the person ends with less
  access, not with both roles.
- A change reaches each system the next time it asks: a fresh sign-in at once, an open session not until it
  ends or refreshes, and a Linux server when its cached copy expires or is expired by hand.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Role | a job the office names, with a fixed set of groups | Access by role |
| Role-based access control (RBAC) | rights are given to roles, and people are put in the roles their jobs need | Access by role |
| Joiner | a new person, who gets an account and the groups of the role | Part 1 — A joiner, by role |
| Mover | a person who changes role: the old groups go, then the new ones come | Part 3 — A mover: the old groups go first |
| Account expiry date | the date on an account after which the domain controller refuses new sign-ins | An end date that needs no one |
| Groups claim | the list of a person's groups in the token Keycloak gives the app | Access by role |
| Cached copy | what SSSD on a Linux server remembers about a user until it expires | What a change reaches, and when |
| Access creep | access a person keeps from every earlier role, which nobody approved | Part 3 — A mover: the old groups go first |

## Verify

```bash
labctl check iam-ops-joiner-mover
```

## Security lens

- **Access by role, not by copy.** **Threat:** a new hire who gets "the same as Sam", including what Sam
  should have lost years ago. **Defense:** a role table with an owner, and joiners and movers made from it
  (AC-2; CIS safeguard 6.8).
- **End dates on what is meant to end.** **Threat:** a contractor whose leaver step is forgotten.
  **Defense:** `accountExpires` at the joiner step, from the contract's date. **How you'd notice:** an
  account in `contractors` with `accountExpires` never.
- **Movers lose before they gain.** **How you'd notice:** a person in two roles' groups at once. The
  access review at the end of the series, `iam-ops-review`, looks at who is left in the powerful groups.
- **A change is not everywhere at once.** Sessions and caches keep old groups for a while; for a person
  who must lose access now, a mover needs the leaver's steps for the old role.

## Further consideration

1. HR's list today was three lines. What would you check before running the same commands for 300 lines,
   and how would you prove afterwards that every line was done?
2. carol's old browser session kept the helpdesk groups. Which setting from `iam-ops-lifecycle` would make
   it pick up the move within seconds, and what does that cost?
3. frank's contract is extended by a month. Which command changes his end date, and who should be allowed
   to ask for it?

## Reference

- [NIST SP 800-53 Rev. 5 (csrc.nist.gov)](https://csrc.nist.gov/pubs/sp/800/53/r5/upd1/final): AC-2
  account management, authorizing and modifying access (Concepts, Security lens)
- [CIS Controls v8, Control 6 Access Control Management](https://www.cisecurity.org/controls/access-control-management):
  safeguard 6.8, role-based access control (Concepts, Security lens)
- [Account-Expires attribute (Microsoft Learn)](https://learn.microsoft.com/en-us/windows/win32/adschema/a-accountexpires):
  `accountExpires`, its units, and the never-expires values (Concepts, Part 2)
- [samba-tool(8) (samba.org)](https://www.samba.org/samba/docs/current/man-html/samba-tool.8.html):
  `user create`, `user setexpiry`, `user show`, `group addmembers`, `group removemembers` (Parts 1-3)
- [Samba source, python/samba/samdb.py (github.com/samba-team/samba)](https://github.com/samba-team/samba/blob/master/python/samba/samdb.py):
  `setexpiry` writes `accountExpires` as now plus the days given (Part 2)
- [sssd.conf(5)](https://manpages.debian.org/trixie/sssd-common/sssd.conf.5.en.html): `entry_cache_timeout`
  5400 (Concepts, Part 3)
- [sss_cache(8)](https://manpages.debian.org/trixie/sssd-tools/sss_cache.8.en.html): `-u` (Part 3)
- [Keycloak Server Administration Guide (keycloak.org)](https://www.keycloak.org/docs/latest/server_admin/index.html):
  LDAP user federation, cache policy, group mapper (Concepts, Part 1)
- [mod_auth_openidc, auth_openidc.conf](https://github.com/OpenIDC/mod_auth_openidc/blob/master/auth_openidc.conf):
  `Require claim` (Concepts)
- [awk(1)](https://manpages.debian.org/trixie/mawk/mawk.1.en.html), [date(1)](https://manpages.debian.org/trixie/coreutils/date.1.en.html),
  [id(1)](https://manpages.debian.org/trixie/coreutils/id.1.en.html) (Parts 2, 3)
- [NIST, Role Based Access Control project](https://csrc.nist.gov/projects/role-based-access-control):
  per-user access lists costly and error-prone (Concepts)
- [Chen, R., Why is the Win32 epoch January 1, 1601?, The Old New Thing, 2009 (devblogs.microsoft.com)](https://devblogs.microsoft.com/oldnewthing/20090306-00/?p=18913):
  file times since 1601 (Concepts)
- [What are lifecycle workflows? (Microsoft Learn)](https://learn.microsoft.com/en-us/entra/id-governance/what-are-lifecycle-workflows):
  the joiner, mover and leaver phases; a mover "moves between boundaries within an organization" (Introduction)
