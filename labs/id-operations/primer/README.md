# Identity operations: when does access really end?

## Introduction

**What identity operations is.** So far each module built one system and asked "can alice sign in?".
Running an office asks a harder question: **when alice leaves on Friday, when does each system stop
letting her in?** The honest answer is "it depends on the system", and the gap can be hours.

**The problem it solves.** A person's access is not set once. It has to change when they arrive, when
they change jobs and when they leave, and each change has to reach every system that trusts the
directory. Identity operations is the work around the sign-ins that makes this happen: who gets an
account, what it may do, who checks, what gets written down, and when access stops. Most access problems
are a step forgotten at one of those moments, or a system that still remembers an old "yes".

**Where it came from.** In 1975 Jerome Saltzer and Michael Schroeder of the Massachusetts Institute of
Technology (MIT) listed eight design principles for protecting information. One is "complete mediation":
every access to every object is checked for authority. They added that ideas for gaining speed by
remembering the result of a check should be examined skeptically, and that when authority changes, the
remembered results must be systematically updated ([Saltzer and Schroeder,
1975](https://web.mit.edu/Saltzer/www/publications/protection/Basic.html)).

Least privilege is another of the eight: every program and every user should work with "the least set of
privileges necessary to complete the job". The reasons in Part 2 are theirs ([Saltzer and Schroeder, 1975,
§I.A.3](https://web.mit.edu/Saltzer/www/publications/protection/Basic.html)).

Saltzer, as Technical Director of MIT's Project Athena, also worked on the original design and
implementation of Kerberos Versions 1 to 4 ([RFC 4120
§1](https://www.rfc-editor.org/rfc/rfc4120.html#section-1)), the protocol that hands alice her first copy of
the day.

**The two rulebooks.** The lesson quotes two catalogs of controls, both described under Concepts. NIST SP
800-53, from the National Institute of Standards and Technology (NIST), was written by NIST's Joint Task
Force; Revision 5 was published in September 2020, with updates as of December 10, 2020 ([NIST, SP 800-53
Rev. 5](https://csrc.nist.gov/pubs/sp/800/53/r5/upd1/final)). The Center for Internet Security (CIS)
Controls have been developed since 2008 by a consortium of practitioners from companies, government
agencies and academia ([CIS, Controls FAQ](https://www.cisecurity.org/controls/cis-controls-faq)). CIS
released version 8 on May 18, 2021, which reduced the number of top-level Controls from 20 to 18 and gave
them 153 safeguards ([CIS press
release](https://www.cisecurity.org/about-us/media/press-release/center-for-internet-security-cis-releases-cis-controls-v8-to-reflect-evolving-technology-threats)).

**Where it's used today.** Joiner, mover and leaver are not only this module's words. Microsoft Entra ID
Governance has lifecycle workflows built on exactly these three phases of a person's time at an
organization ([Microsoft Learn, What are lifecycle
workflows?](https://learn.microsoft.com/en-us/entra/id-governance/what-are-lifecycle-workflows)). Cloud
applications can learn about joiners and leavers through the System for Cross-domain Identity Management
(SCIM), a protocol over the Hypertext Transfer Protocol (HTTP) that the Internet Engineering Task Force
(IETF) published in September 2015 ([RFC 7643](https://www.rfc-editor.org/rfc/rfc7643.html), [RFC
7644](https://www.rfc-editor.org/rfc/rfc7644.html)). Microsoft calls SCIM "becoming the de facto standard
for provisioning" ([Microsoft Learn, automated app user
provisioning](https://learn.microsoft.com/en-us/entra/identity/app-provisioning/user-provisioning)). This
module's office is small and on premises, but its questions are the same.

**Where this lesson fits.** This is the first lesson of id-operations, the Identity area's last module,
and it tells the module's whole story. It builds on every earlier Identity module (listed below). The
labs that follow run one office: `iam-ops-joiner-mover` brings people in and moves them by role,
`iam-ops-lifecycle` takes one leaver through every system, `iam-ops-audit` collects one audit trail,
`iam-ops-service-accounts` trims the accounts programs use, and `iam-ops-review` checks who really has
access. `iam-troubleshooting` puts it all together.

## Before you start

This module uses everything the Identity area built, and doesn't teach it again:

- `ldap-primer` and the module id-ldap: a directory, binds, and the System Security
  Services Daemon (SSSD) on a Linux server.
- `krb-primer` and `krb-reading-trust`: tickets, the Key Distribution Center (KDC), keytabs.
- `ad-primer` and `ad-reading-secure-defaults`: Active Directory (AD) on Samba, users, groups, and
  separate admin accounts.
- The module id-sso: OpenID Connect (OIDC) with Keycloak, tokens, sessions and logout.
- The module id-aaa: RADIUS and TACACS+ checking people against the directory.
- `logs-primer` and `logs-journal-syslog`: rsyslog, journald and a log server.

Passwords, multi-factor authentication (MFA) and how passwords are stored belong to the Cybersecurity
lesson security-reading-authentication. This lesson is about what happens around a sign-in: who gets an
account, what it may do, who checks, what gets written down, and when access stops.

## The big picture

Here is the office the module's labs run on, `ops`. One directory, `dc1` (Samba AD, domain
`ad.harbor.test`), is the source of truth. Everything else trusts it, and several of them keep a copy of
what it said:

```mermaid
flowchart LR
  ws1["ws1<br/>staff workstation"] --> app1["app1<br/>intranet (OIDC)"]
  app1 -->|"sign in"| idp["idp<br/>Keycloak"]
  idp -->|"LDAPS, read-only"| dc1["dc1<br/>Samba AD DC"]
  ws1 -->|"SSH + Kerberos"| srv1["srv1<br/>Linux, SSSD"]
  srv1 --> dc1
  r1["r1<br/>router"] -->|"admin login"| tacacs1["tacacs1<br/>tac_plus-ng"]
  tacacs1 --> dc1
  radius1["radius1<br/>FreeRADIUS"] --> dc1
  dc1 -.->|syslog| log1["log1<br/>rsyslog"]
  idp -.-> log1
  srv1 -.-> log1
  tacacs1 -.-> log1
  radius1 -.-> log1
```

Solid arrows are "asks about a person". Dotted arrows are "writes down what happened". Four people make
the stories: alice (staff, who leaves), bob (operations), carol (helpdesk) and dave (a contractor).

The whole lesson leads up to one idea, Part 5: **disabling an account stops new sign-ins at the
directory, but it doesn't take back what the account already holds.** A ticket, a cookie or a token
issued at 9:00 keeps working until it expires, whatever the directory says at 9:05.

**Every "yes" leaves a copy behind.** Asking the directory about every click would be slow, and would
stop the office whenever `dc1` is down. So each system that hears "yes, this is alice" writes it down
and trusts its own note for a while. That is how sign-in stays fast, and it is also one more place where
"alice is allowed" is still written after the directory has changed its mind. The card counts the
copies of one morning.

**An old tension.** Security designers named this trade-off in 1975: every access should be checked for
authority, and when authority changes, every remembered result of a check must be updated (the Introduction
has the source). Every copy in this lesson is such a remembered result.

```show
title: "One morning, five copies of 'alice is allowed'"
text: "Step through alice's sign-ins at 9:00 and see which system keeps its own note of the answer."
simplifies: "Each lifetime is the default its source gives, not a lab measurement; the module's lifecycle lab measures them. Messages are reduced to who asks whom."
scene:
  type: ladder
  from: "defaults: Samba source, sssd.conf(5), Keycloak, auth_openidc.conf, tac_plus-ng manual"
  parties: [{ws1: "ws1 (alice)"}, {dc1: "dc1 (AD, KDC)"}, {srv1: "srv1 (SSSD)"}, {idp: "idp (Keycloak)"}, {app1: "app1 (intranet)"}, {tacacs1: "tacacs1 (for r1)"}]
simulate:
  - caption: "9:00, she signs in to her workstation: the KDC on dc1 checks her and hands her a ticket-granting ticket, good for 10 hours by default."
    send: [{from: ws1, to: dc1, label: "AS-REQ alice"}, {from: dc1, to: ws1, label: "TGT, 10 h"}]
    mark: {ws1: {text: "copy 1: ticket", tone: warn}}
  - caption: "She opens SSH to srv1. SSSD reads her account from dc1 once and keeps the copy for 5400 seconds by default."
    send: [{from: ws1, to: srv1, label: "SSH with a service ticket"}, {from: srv1, to: dc1, label: "LDAP: who is alice?"}]
    mark: {srv1: {text: "copy 2: 90 min", tone: warn}}
  - caption: "She opens the intranet. app1 sends her to Keycloak, which checks dc1 and starts a single sign-on session: 30 minutes idle, 10 hours at most."
    send: [{from: app1, to: idp, label: "sign in alice"}, {from: idp, to: dc1, label: "LDAP bind as alice"}]
    mark: {idp: {text: "copy 3: SSO session", tone: warn}}
  - caption: "app1 gets her tokens and starts its own session cookie: up to 8 hours, without asking Keycloak again by default."
    send: [{from: idp, to: app1, label: "ID and access tokens"}]
    mark: {app1: {text: "copy 4: 8 h cookie", tone: warn}}
  - caption: "She logs in to r1. tacacs1 asks dc1 and keeps the answer in its cache, 120 seconds by default."
    send: [{from: tacacs1, to: dc1, label: "LDAP bind as alice"}]
    mark: {tacacs1: {text: "copy 5: 120 s", tone: warn}}
  - caption: "Outcome: dc1 holds the truth, five other places hold a copy, each with its own clock. Disabling her on dc1 changes only the truth."
    mark: {dc1: {text: "the truth", tone: ok}}
```

**What the card shows.** `dc1` is asked once per sign-in; after that, a copy is used. The lesson decides
how long each copy lives.

## Concepts for this lesson

The lesson quotes two rulebooks throughout. NIST SP 800-53 is the catalog of security and privacy controls
of the National Institute of Standards and Technology (NIST); its controls have short names, such as AC-2,
Account Management. The CIS Controls come from the Center for Internet Security (CIS) and are split into
numbered safeguards, such as 5.3. The Introduction says who wrote them.

| Term | What it is |
|---|---|
| **joiner-mover-leaver** | the three moments in a person's time at an organization when access must change: arriving, changing role, leaving |
| **least privilege** | each person or process gets only the access its task needs (NIST SP 800-53 Rev. 5, AC-6) |
| **service account** | an account a program uses, not a person: Keycloak's bind to the directory, RADIUS's, TACACS+'s |
| **access review** | a regular check that each account and group membership is still needed, signed off by someone accountable (AC-2 j) |
| **audit trail** | the records of who did what, when, where and with what result (AU-3) |
| **cached credential** | anything a system already accepted and keeps using without asking the directory again: a ticket, a cache entry, a session, a token |
| **identity provider (IdP)** | the server that signs people in for web apps and hands them tokens; here Keycloak on `idp` |
| **relying party (RP)** | an app that trusts the IdP's sign-in; here `app1` |
| **dormant account** | an enabled account nobody has used for a long time; CIS safeguard 5.3 disables it after 45 days |
| **break-glass account** | an emergency admin account kept for when the normal way in is broken, watched closely |

## Part 1 — Joiner, mover, leaver

**The plain idea.** A person's access is not set once. It changes three times: when they join, when
they move to another job, and when they leave. Each change touches several systems, and each needs
someone to say yes. Most access problems are a step that was forgotten at one of those moments.

**Joiner.** carol starts on the helpdesk. Her account is created in the directory with her role's
groups, and every other system learns about her from there. NIST SP 800-53 Rev. 5
control AC-2, Account Management, asks for this to be deliberate: someone defines who may have which
kind of account, someone approves each request "to create accounts", and group membership has
"prerequisites and criteria" (AC-2 c, e). CIS Controls v8 safeguard 6.1 asks for a documented
access-granting process, ideally automated.

**Mover.** bob moves from the helpdesk to operations. He gains rights on the router, but the trap is
what he keeps: the helpdesk group he no longer needs. People who move often collect access from every
job they ever held. AC-2 h asks account managers to be told when "need-to-know changes for an
individual", not only when people leave. The fix is a rule, not good memory: on a move, the old role's
groups go before the new role's are added.

**Leaver.** alice leaves. AC-2 l asks to "align account management processes with personnel
termination", so the person who knows she is leaving (her manager, human resources) triggers the
change, not a ticket that arrives a week later. CIS safeguard 6.2 asks for access to be revoked
promptly on termination, and adds that disabling, rather than deleting, may be needed to keep the audit
trail. That is why the leaver step is "disable", and deletion comes later.

**One source of truth.** In the lab every system asks `dc1`, so one change reaches all of them. CIS
safeguard 5.6 asks for exactly this: account management centralized "through a directory or identity
service". An account that lives anywhere else is one the leaver process will miss (Part 5).

```show
title: "alice's accounts, from joiner to leaver"
text: "Step through the three moments and see which systems change at each."
simplifies: "Group names are examples, not the lab's; each row is a place alice's access is decided. The process steps are from AC-2 and CIS safeguards 6.1 and 6.2."
scene:
  type: table
  from: "NIST SP 800-53 Rev. 5 AC-2; CIS Controls v8 safeguards 5.6, 6.1, 6.2"
tables:
  access:
    columns: [system, decided by, alice]
    rows:
      - [dc1 (AD), her account and groups, none]
      - [idp (Keycloak), reads dc1, none]
      - [srv1 (SSH), "SSSD, reads dc1", none]
      - [radius1 (802.1X), dc1 group, none]
      - [tacacs1 (r1), dc1 group, none]
simulate:
  - caption: "Joiner. Her manager asks, someone approves, and her account is created on dc1 with the staff group."
    tables: {access: {set: [["dc1 (AD)", her account and groups, "created, staff"]]}}
    mark: {access: {"dc1 (AD)": {alice: ok}}}
  - caption: "Nothing else is set by hand: the IdP, srv1 and radius1 all read dc1, so she can sign in to each of them."
    tables: {access: {set: [["idp (Keycloak)", reads dc1, signs in], ["srv1 (SSH)", "SSSD, reads dc1", signs in], ["radius1 (802.1X)", dc1 group, staff port]]}}
    mark: {access: {"idp (Keycloak)": {alice: ok}, "srv1 (SSH)": {alice: ok}, "radius1 (802.1X)": {alice: ok}}}
  - caption: "Mover. She joins a project that needs read-only access to r1. One group on dc1 changes, so tacacs1 now lets her in."
    tables: {access: {set: [["dc1 (AD)", her account and groups, "staff, r1-viewers"], ["tacacs1 (r1)", dc1 group, read-only]]}}
    mark: {access: {"dc1 (AD)": {alice: warn}, "tacacs1 (r1)": {alice: ok}}}
  - caption: "The project ends. The trap is forgetting to take r1-viewers away; a move removes the old role's groups first."
    tables: {access: {set: [["dc1 (AD)", her account and groups, staff], ["tacacs1 (r1)", dc1 group, none]]}}
    mark: {access: {"dc1 (AD)": {alice: ok}, "tacacs1 (r1)": {alice: muted}}}
  - caption: "Leaver. Human resources tells the account manager; alice is disabled on dc1, not deleted, so her history stays readable."
    tables: {access: {set: [["dc1 (AD)", her account and groups, disabled]]}}
    mark: {access: {"dc1 (AD)": {alice: bad}}}
  - caption: "Outcome: one change on dc1 reaches every system for new sign-ins. Whether it ends what she already holds is Part 5."
    mark: {access: {"idp (Keycloak)": {alice: warn}, "srv1 (SSH)": {alice: warn}, "radius1 (802.1X)": {alice: warn}}}
```

**What the card shows.** The directory makes each moment one change instead of five. The last step leads
to Part 5: "no new sign-ins" isn't yet "no access".

```quiz
question: "bob moves from the helpdesk to operations. Which change is most often forgotten?"
choices:
  - text: "Removing his helpdesk groups"
    correct: true
    why: "Adding the new role's access is what he asks for; nobody asks to lose the old one. A mover step removes the old groups first."
  - text: "Creating his new account"
    why: "A mover keeps the same account; only the groups and rights change."
  - text: "Disabling his old account"
    why: "That is the leaver step. bob still works here, with the same account."
```

**People who leave on a known date.** A contractor such as dave arrives with an end date. His leaver
step can be set on the day he joins, as a date on the account, so nobody has to remember it later.

<details class="deeper"><summary>Going deeper: an end date on the account (accountExpires)</summary>

**The attribute.** Each AD user has `accountExpires`: "The date when the account expires", counted in
100-nanosecond intervals since January 1, 1601 (UTC). Two values mean "never": `0` and
`9223372036854775807`, the largest 64-bit signed number. A new account starts at the large one; an account
that once had a date and was set back to "never" gets `0` (Microsoft Learn, Account-Expires attribute).
So a review that looks for "never expires" must look for both values.

**Why 1601?** Windows records file times the same way, in 100-nanosecond intervals since January 1,
1601. Raymond Chen of Microsoft explains that the
Gregorian calendar runs in 400-year cycles and 1601 was the first year of the cycle in force when
Windows NT was being designed, so the math comes out nicely ([Chen, Why is the Win32 epoch
January 1, 1601?, 2009](https://devblogs.microsoft.com/oldnewthing/20090306-00/?p=18913)).

**Setting it on Samba.** `samba-tool user setexpiry dave --days=90` sets the end "to end of day" that many
days from today; `--noexpiry` clears it (Samba's samba-tool source, `user setexpiry`). The date is set once,
on the joiner's day, from the contract.

**Who honors it.** On a Linux server, SSSD's AD access check reads the disabled bit, and "Also the
expiration time of the account is checked" (sssd-ldap(5), `ldap_account_expire_policy = ad`). For the
other systems, test it rather than assume it: set a date one day in the past on a test account, and try
each way in, the way the module's lifecycle lab tries each way in after a disable.

**What it doesn't do.** An expiry date is a disable that happens on time. Everything Part 5 says about a
disable is true of it too: tickets, cookies and sessions already issued keep working until their own
lifetime ends. A date on the account replaces the forgotten ticket to the helpdesk, not the leaver
runbook.

</details>

```quiz
question: "dave's contract ends on March 31. What is the best moment to make sure his access ends then?"
choices:
  - text: "On the day he joins: set an account expiry date from his contract"
    correct: true
    why: "accountExpires ends his new sign-ins on the date without anyone remembering; the leaver runbook still closes what he already holds."
  - text: "On March 31, when his manager sends the leaver ticket"
    why: "That works only if the ticket arrives on time. AC-2 l asks for the process to follow the end of employment, and a date set in advance does."
  - text: "At the next yearly access review"
    why: "A review catches what the process missed, months later. It is the safety net, not the process."
```

The series lab `iam-ops-joiner-mover` does Part 1 on the office: a new person from a list, role groups,
an end date for a contractor, and a mover who loses the old groups first.

## Part 2 — Least privilege and access reviews

**The plain idea.** Give each person the access their job needs and nothing more, then check now and
then that it is still true. A key to every room is convenient until it is lost.

**Least privilege.** AC-6 asks to allow "only authorized accesses for users (or processes acting on
behalf of users) that are necessary to accomplish assigned organizational tasks". In practice that means
roles, not people: rights are given to a group such as "r1 read-only", and people are put in the
group. CIS safeguard 6.8 asks for those roles to be defined and documented. It also means everyday work
is done without admin rights: CIS safeguard 5.4 keeps administrator privileges on dedicated admin
accounts, which is the separate admin account of `ad-reading-secure-defaults`.

**Why it pays.** Least privilege limits the damage an accident or an error can do, and when misuse of a
privilege is suspected, fewer programs have to be audited. Those reasons were given in 1975 (Introduction).
Part 3 applies the same reasoning to the accounts programs use.

**Why roles.** Giving rights to roles instead of people is called role-based access control (RBAC). NIST
gives the reason: administration is costly and prone to error when access lists are written for each user
one by one. With roles, people are assigned to the jobs they hold, and each role carries its rights. David
Ferraiolo and Rick Kuhn of NIST formalized RBAC in 1992. The American National Standards Institute adopted
the NIST model as a standard on February 11, 2004 ([NIST, Role Based Access Control
project](https://csrc.nist.gov/projects/role-based-access-control)).

**The nested group.** AD groups can contain other groups (Microsoft Learn, security groups). That is
useful: a group "helpdesk" can be put inside "r1-viewers" once instead of adding each person. It is also
how access hides. Looking at alice's own group list shows "helpdesk". It doesn't show that helpdesk is
inside r1-viewers, which is inside a group the router trusts. Her real access is the whole chain.

```show
title: "Where carol's router access comes from"
text: "Step through a group tree and follow the chain that gives carol rights on r1."
simplifies: "Group names are examples of a nesting, not the lab's groups. Each node is a group or a person; a child is a member of its parent."
scene:
  type: tree
  from: "Microsoft Learn, Active Directory security groups (groups contain users, computers and other groups)"
  nodes:
    - {id: radmins, label: "r1-admins: full rights"}
    - {id: bob, parent: radmins, label: "bob"}
    - {id: oldproj, parent: radmins, label: "intranet-pilot", hidden: true}
    - {id: hd2, parent: oldproj, label: "helpdesk (again)", hidden: true}
    - {id: rview, label: "r1-viewers: read only"}
    - {id: hd, parent: rview, label: "helpdesk"}
    - {id: carol, parent: hd, label: "carol"}
    - {id: dave, parent: hd, label: "dave (contractor)"}
simulate:
  - caption: "carol's account lists one group: helpdesk. That is all a quick look at her account shows."
    mark: {carol: {text: "member of helpdesk", tone: info}}
  - caption: "helpdesk is itself a member of r1-viewers, so carol can read r1's configuration. Nobody added her there directly."
    mark: {hd: {text: "nested", tone: warn}, rview: {text: "carol reads r1", tone: warn}}
  - caption: "dave, a contractor, sits in helpdesk too, so he inherits the same router access."
    mark: {dave: {text: "reads r1 too", tone: warn}}
  - caption: "An old project put helpdesk inside r1-admins, once, and nobody took it out."
    add: [oldproj, hd2]
    mark: {oldproj: {text: "nested, forgotten", tone: bad}, radmins: {text: "carol, dave: full", tone: bad}}
  - caption: "Outcome: carol's and dave's real access is the whole chain upward. An access review reads the tree from the top, not one account's list."
```

**Access reviews.** AC-2 j asks to "review accounts for compliance" at a set frequency, and AC-6(7) to
review the privileges of roles "to validate the need for such privileges" and remove what isn't needed.
CIS safeguard 6.8 asks for access control reviews at least once a year. A good review answers two
questions for each group with power, from the top of the tree:

1. **Who has it, really?** Every member, nested ones expanded.
2. **Who said yes?** The person accountable for the role confirms each member, and the review records
   that they did. A review nobody signs is a list, not a control.

A review also looks at the accounts themselves: which nobody has used for weeks, and which have a
password that never expires. The fold shows the directory queries.

<details class="deeper"><summary>Going deeper: the three queries behind a review</summary>

**Everyone in a group, nesting included.** A plain search for `memberOf=CN=r1-admins,...` finds only direct
members. AD has a matching rule for the whole chain, `LDAP_MATCHING_RULE_IN_CHAIN`, object identifier
1.2.840.113556.1.4.1941, an "extended" match operator "that walks the chain of ancestry in objects all
the way to the root until it finds a match" (Microsoft Learn, Search Filter Syntax). The filter
`(memberOf:1.2.840.113556.1.4.1941:=CN=r1-admins,OU=Groups,DC=ad,DC=harbor,DC=test)` returns every user
inside r1-admins at any depth, carol and dave included. The rule works only on attributes that hold a
distinguished name (DN), and Microsoft warns that queries with a high fan-out can be "processor
intensive". The `OU=Groups` part is an example path; use the group's real DN.

**Accounts nobody uses.** CIS safeguard 5.3 asks to "Delete or disable any dormant accounts after a period
of 45 days of inactivity". AD records the last sign-in in `lastLogonTimestamp`, but on purpose not at every
sign-in: the value is updated only when it is older than the domain's `msDS-LogonTimeSyncInterval`, a number
of days that sets "the granularity" with which the value is replicated to all DCs (Microsoft Learn,
Last-Logon-Timestamp and ms-DS-Logon-Time-Sync-Interval attributes). The value can be days behind the truth.
That is fine for a 45-day rule and useless for "did alice sign in this morning?", which is the audit trail's
job (Part 4).

**Why it lags on purpose.** Microsoft's directory team tells the story. Before Windows Server 2003, the only
record was the lastLogon attribute, written only on the DC that checked the sign-in and never replicated, so
finding an unused account meant asking every DC. Windows Server 2003 added the replicated timestamp, meant
to find inactive accounts, not to track sign-ins in real time. With the default interval of 14 days it runs
9 to 14 days behind, and the update is randomized so that many accounts don't update at once and load
replication ([Microsoft, The LastLogonTimeStamp Attribute: what it was designed for and how it
works](https://learn.microsoft.com/en-us/archive/blogs/askds/the-lastlogontimestamp-attribute-what-it-was-designed-for-and-how-it-works)).

**Passwords that never expire.** The `userAccountControl` bit `DONT_EXPIRE_PASSWORD` is 0x10000, 65536
(Microsoft Learn, UserAccountControl property flags), so a normal enabled account with it set reads
66048, and a disabled one 66050. The bitwise matching rule 1.2.840.113556.1.4.803 finds them all:
`(userAccountControl:1.2.840.113556.1.4.803:=65536)`. A person's account with it set ignores the
password policy. A service account with it set is normal, but must then be on the service-account list
with an owner (Part 3).

</details>

```quiz
question: "carol's account shows only the helpdesk group, yet tacacs1 gives her full rights on r1. What is the most likely cause?"
choices:
  - text: "helpdesk is nested, directly or further up, inside a group tacacs1 trusts for full rights"
    correct: true
    why: "Membership is inherited through nesting, so her real access is every group above helpdesk in the chain."
  - text: "tacacs1 ignores groups and gives everyone full rights"
    why: "Then bob's separate admin group would be pointless; tacacs1 maps groups to roles."
  - text: "Her account list is out of date and will catch up at the next replication"
    why: "Her own membership list is correct; it simply doesn't show the groups that contain her groups."
```

```quiz
question: "A review must flag accounts unused for 45 days. Why is lastLogonTimestamp good enough for that, but not for 'did alice sign in today'?"
choices:
  - text: "It is updated only when the stored value is older than a sync interval of days, so it can be days behind"
    correct: true
    why: "AD skips the update while the stored value is recent enough. A lag of days doesn't change a 45-day decision; today's sign-ins are in the audit trail."
  - text: "It is updated only once a year, at the review"
    why: "It is updated at sign-in, whenever the stored value is older than msDS-LogonTimeSyncInterval."
  - text: "It records only failed sign-ins"
    why: "It records the last sign-in that updated it; failures are in the DC's logs."
```

The series lab `iam-ops-review` runs a review on the office: nested groups expanded, dormant accounts and
passwords that never expire found, and every member of a powerful group approved or removed.

## Part 3 — Service accounts and their secrets

**The plain idea.** Programs sign in too. Keycloak reads the directory, FreeRADIUS and tac_plus-ng
check passwords against it, and each does so with an account of its own. Those accounts never go home
at night, never leave the company, and often have a password nobody has changed in years.

**What a service account is for.** In the lab three programs bind to `dc1`: Keycloak's LDAP federation,
FreeRADIUS and tac_plus-ng. Each needs to read people and groups, and none needs to change them, so read
access is all each should have. The module's service-accounts lab finds one that was given far more, and
takes it away. Keycloak's federation runs in the `READ_ONLY` edit mode, in which
passwords and mapped attributes can't be changed through Keycloak (Keycloak server admin guide).

**Three rules, and why.**

- **Never a person's account.** If Keycloak binds as bob, then when bob leaves, the leaver step breaks
  sign-in for the whole office, or someone skips the leaver step to avoid that. And the audit trail can't
  tell bob from Keycloak.
- **One per service.** Microsoft's guidance: "Each service should have its own service account for
  auditing and security purposes." A shared one means one stolen password opens every service, and a
  rotation touches all of them at once.
- **Never an admin.** Service accounts "shouldn't be members of any privileged groups" (Microsoft Learn,
  service accounts). A bind password usually sits in a configuration file. If that file leaks, it
  should give away a read-only view, not the domain.

**Keep a list.** CIS safeguard 5.5 asks for an inventory of service accounts with an owner, a purpose and
a review date, reviewed at least quarterly. Microsoft suggests a name prefix such as `svc-` so they are
easy to find, and a description that names the owner.

**Rotation.** A secret is changed on a schedule or when it may have leaked. Control IA-5, Authenticator
Management, asks for "changing or refreshing authenticators" at a set period or on set events, and for
procedures for "revoking authenticators" (IA-5 d, f). For a person's password the rule is different:
NIST SP 800-63B says verifiers must not force periodic changes, only a change on evidence of
compromise. Service secrets are different because a machine stores them in a file, where they can be
copied without anyone noticing.

**The outage trap.** A plain password has one valid value. Change it on `dc1` first, and Keycloak's
next bind fails until its configuration is updated too. So a rotation is planned in order: know every
place the secret is stored, change it, update each place at once, and check every service is still up.
Systems built for this keep the old secret valid for a while: an AD group Managed Service Account
(gMSA) is one, in the fold below. The lab's three services take a fixed bind password in their
settings, so the lab rotates plain passwords.

**Machine accounts rotate themselves.** `srv1`'s own computer account has a password nobody types,
and SSSD renews it every 30 days by default (fold).

<details class="deeper"><summary>Going deeper: machine accounts, managed service accounts, and why the lab doesn't use one</summary>

**Machine accounts.** When `srv1` joined the domain it got a computer account with its own password,
and its keys are kept in its keytab. Nobody types it. SSSD's AD provider renews it: it checks "once a day if
the machine account password is older than the given age", 30 days by default (sssd-ad(5),
`ad_maximum_machine_account_password_age`), the same 30 days Windows members use (Microsoft Learn).

**What a gMSA is.** A group Managed Service Account is an AD account whose password no person knows. "The
domain controller computes the password on the key that the Key Distribution Services provides", and "Member
hosts can obtain the current and preceding password values by contacting a domain controller" (Microsoft
Learn, gMSA overview). Because the preceding value is still known, a host that hasn't picked up the new
password yet keeps working: the outage gap of a plain rotation is gone.

**Where it came from.** Microsoft introduced the first kind, the standalone Managed Service Account, in
Windows Server 2008 R2 and Windows 7: automatic password management for a service account. The group kind
extends the same functionality over multiple servers, such as a load-balanced farm, and doesn't apply to Windows
versions before Windows Server 2012 (Microsoft Learn, gMSA overview).

**Samba can hold one.** Samba's release notes say "Samba 4.21 adds support for gMSAs", after client tools
in 4.20; `samba-tool user getpassword` and `user get-kerberos-ticket` work with them (Samba 4.21 release
notes). The lab's `dc1` runs Samba 4.22.

**The other half is missing.** A gMSA helps only if the program using it fetches the password itself.
Windows services, app pools and scheduled tasks can (the same overview). Keycloak's LDAP federation,
FreeRADIUS's LDAP module and tac_plus-ng each take a bind DN and a password as settings, so each would need
a script that fetches the current value and rewrites the setting, which brings back the "update every place"
step. That is why the lab teaches the planned rotation of a plain password. Where a service can use a
Kerberos keytab instead of a password, the machine-account way above is the closest Linux equivalent: the
secret rotates without a person.

</details>

```show
title: "Rotating Keycloak's bind password"
text: "Step through a rotation done in the wrong order, then in the right one."
simplifies: "One service is drawn; RADIUS and TACACS+ binds work the same way. Times are left out: the gap lasts as long as the second step takes."
scene:
  type: lanes
  from: "NIST SP 800-53 Rev. 5 IA-5; Keycloak server admin guide (LDAP federation)"
  lanes: [{dc1: "dc1 (account)"}, {idp: "idp (config)"}, {users: "staff sign-ins"}]
  slots: [{t0: before}, {t1: step 1}, {t2: step 2}, {t3: after}]
simulate:
  - caption: "Before: svc-keycloak's password on dc1 and in Keycloak's federation settings match. Sign-ins work."
    pins: {now: t0}
    mark: {dc1.t0: {text: "password A", tone: ok}, idp.t0: {text: "password A", tone: ok}, users.t0: {text: "working", tone: ok}}
  - caption: "Wrong order, step 1: the password is changed on dc1. Keycloak still binds with the old one and is refused."
    pins: {now: t1}
    mark: {dc1.t1: {text: "password B", tone: warn}, idp.t1: {text: "still A", tone: bad}, users.t1: {text: "refused", tone: bad}}
  - caption: "Step 2: someone updates Keycloak. Sign-ins come back, after an outage nobody planned."
    pins: {now: t2}
    mark: {dc1.t2: {text: "password B", tone: ok}, idp.t2: {text: "password B", tone: ok}, users.t2: {text: "working", tone: ok}}
  - caption: "The planned way: every place the secret lives is listed first, the change and the update are done together, and the service is tested right after."
    pins: {now: t3}
    mark: {dc1.t3: {text: "listed, changed", tone: ok}, idp.t3: {text: "updated, tested", tone: ok}, users.t3: {text: "no gap", tone: ok}}
  - caption: "Outcome: a plain password has one valid value, so a rotation is a short, planned switch. Systems that keep the old secret valid for a while, like a gMSA, remove the gap."
```

```quiz
question: "Why must Keycloak's bind account not be bob's own account, even though bob set Keycloak up?"
choices:
  - text: "When bob leaves, disabling him breaks every web sign-in, and his actions and Keycloak's look the same in the logs"
    correct: true
    why: "A service account outlives any person; tying it to one makes the leaver step an outage and blurs the audit trail."
  - text: "Because bob's password is too short for a service"
    why: "Length is not the issue; the account is tied to a person whose access must end."
  - text: "Because a person's account can't bind to LDAP"
    why: "Any account can bind; that is exactly why the choice matters."
```

```quiz
question: "srv1 joined the domain 40 days ago and nobody has touched its computer account. What does SSSD's default do?"
choices:
  - text: "It has already changed the machine password: it checks daily and renews it once it is older than 30 days"
    correct: true
    why: "sssd-ad(5): ad_maximum_machine_account_password_age is 30 days, checked once a day; the new keys go into the keytab."
  - text: "Nothing: machine passwords never change unless an admin rejoins the host"
    why: "That is the risk with a plain service password; the AD provider renews the machine account's own."
  - text: "It disables the computer account until someone approves a new password"
    why: "Nothing is disabled; the host sets the new password itself, as Windows members do."
```

## Part 4 — The audit trail: who did what, when, and where

**The plain idea.** When something goes wrong, someone asks "where did alice sign in today, and what did
she change on r1?". Each system knows a piece of the answer. The audit trail is those pieces collected
in one place, in the right order.

**What a record must say.** Control AU-3 lists it: what type of event, when, where, its source, its
outcome, and the identity of the people or things involved. AU-2 asks to choose which events are logged
and to say why they are enough "to support after-the-fact investigations". AC-2(4) asks for account
creation, changes, disabling and removal to be audited automatically, so the leaver step itself leaves a
record.

**Which system records what.**

| System | What it can record | Where it comes from |
|---|---|---|
| `dc1` (Samba AD) | account changes; Kerberos sign-ins at the KDC | the directory and its KDC |
| `idp` (Keycloak) | web sign-ins, logouts, failed sign-ins | Keycloak's events |
| `radius1` (FreeRADIUS) | network sessions: start, stop, how long, why it ended | RADIUS accounting (RFC 2866) |
| `tacacs1` (tac_plus-ng) | router logins and every command typed | TACACS+ accounting (RFC 8907) |
| `srv1` (Linux) | SSH logins and sudo | the journal and syslog (`logs-primer`) |

**RADIUS accounting** (RFC 2866) sends an Accounting-Request that marks "the beginning of the user
service (Start) or the end (Stop)". Both carry the same Acct-Session-Id, "to make it easy to match start
and stop records in a log file". The Stop record adds Acct-Session-Time and Acct-Terminate-Cause, which
says whether the user logged out or an administrator reset the session.

**TACACS+ accounting** (RFC 8907) has `START`, `STOP` and `WATCHDOG` (an update while a task runs) records,
matched by a `task_id`. "The purpose of accounting is to record the action that has occurred on the
client" (§7.2). Recording commands is a choice made on the router: where command logging is needed, the
RFC says clients "MUST be configured to send an accounting start packet for every command entered"
(§8.3). The lab's `r1` is set to send them. That is how "what did alice change on r1" gets an answer.

**Why one log server.** A record on the machine it describes can be lost with that machine, or edited
by whoever took it over. AU-9 asks to protect audit information "from unauthorized access,
modification, and deletion". Sending every record to `log1`, as in `logs-journal-syslog`, puts a copy out
of reach of the hosts, and AU-6 asks for someone to review and analyze it regularly. A syslog message
(RFC 5424) carries a TIMESTAMP and a HOSTNAME that "identifies the machine that originally sent the syslog
message" (§6.2.4). It has no delivery acknowledgment, and its standard recommends TLS (fold).

**Why synced clocks.** One question across five systems is a story told in timestamps. If `tacacs1`'s clock
is four minutes fast, alice's router change seems to come before her sign-in, and the story makes no sense.
AU-8 asks for timestamps in Coordinated Universal Time (UTC) or with a fixed or stated offset. RFC 5424's
timestamp carries the offset, for example `1985-04-12T23:20:50.52Z` (the Z means UTC).

In an office, every machine gets its time from the same source with the Network Time Protocol (NTP), which
Kerberos needs anyway (`krb-primer`). The lab's nodes are containers on one virtual machine, so they all
read one clock already.

<details class="deeper"><summary>Going deeper: where the three record formats come from</summary>

**Syslog.** Eric Allman is credited as the original inventor and author of syslog, which began on Berkeley
Software Distribution (BSD) systems ([RFC 3164](https://www.rfc-editor.org/rfc/rfc3164.html), abstract and
acknowledgements). BSD syslog was never formally standardized; the Internet Engineering Task Force (IETF)
documented what implementations did in RFC 3164 in August 2001 and standardized syslog in RFC 5424 in March
2009 ([RFC 5424 §1](https://www.rfc-editor.org/rfc/rfc5424.html#section-1)).

RFC 3164 calls itself a description of "the observed behavior". RFC 5424's author, R. Gerhards of Adiscon,
gives the reason for a new design: there was no Standards-Track, transport-independent syslog RFC, so the
new layered design separates message content from message transport ([RFC 5424
§1](https://www.rfc-editor.org/rfc/rfc5424.html#section-1)). The transports are defined in separate RFCs,
5426 for UDP and 5425 for TLS ([RFC 5424 §5](https://www.rfc-editor.org/rfc/rfc5424.html#section-5)).

**RADIUS accounting.** RFC 2866, by C. Rigney of Livingston, June 2000, starts from dial-up: modem
pools are a link to the outside world and need careful security, authorization and accounting, best done
with a single database of users. It extends RADIUS to deliver accounting from the network access server
(NAS) to an accounting server ([RFC 2866 §1](https://www.rfc-editor.org/rfc/rfc2866.html#section-1)).

**TACACS+ accounting.** TACACS+ was deployed from a draft that was never standardized, and RFC 8907
documented it in September 2020; `aaa-primer`, Introduction, tells that story. It calls the separation of
authentication, authorization and accounting "a key element" of the design, useful for authorization and
accounting of individual commands in a session ([RFC 8907
§1](https://www.rfc-editor.org/rfc/rfc8907.html#section-1)). That is the record that answers "what did alice
change on r1".

**NTP.** The clocks under all three come from the Network Time Protocol, described by David L. Mills in RFC
958, published in September 1985 ([RFC 958](https://www.rfc-editor.org/rfc/rfc958.html)).

</details>

<details class="deeper"><summary>Going deeper: syslog over UDP, TCP and TLS</summary>

**What RFC 5424 says.** "The syslog protocol does not provide acknowledgment of message delivery" (§4),
and over an unreliable transport such as UDP "some messages may be lost" (§8.5). It is "RECOMMENDED that
deployments of this specification use the TLS-based transport" (§5.1), which is RFC 5425.

**UDP.** The UDP mapping, RFC 5426, is the oldest and simplest. It "does not provide any mechanism to
detect and correct loss of datagrams", and "packets containing syslog message datagrams can be lost in
transit without any notice" (§4.1, §5.4). A busy log server, a full queue or a dropped packet loses the
one record an investigation needed, and nobody finds out. Anyone on the path can also read and forge
the messages.

**TCP.** Plain TCP retransmits lost segments, so one dropped packet no longer loses a line. It still has
no encryption and no proof of who sent a line.

**TLS.** RFC 5425 runs syslog over TLS, which counters masquerade, modification and disclosure on the
way (§3). Both ends "MUST implement certificate-based authentication" (§4.2.1), and checking both
the sender and the log server is the "RECOMMENDED configuration for a default policy" (§6.1): then a
host without a trusted certificate can't send lines at all. One catch: the sender's certificate identity
"is not necessarily related to the HOSTNAME field" (§3), so a host with a valid certificate can still
write another host's name into its lines. RFC 5426 itself says "the syslog TLS transport is REQUIRED to
implement and RECOMMENDED for general use" (§4.3). The cost is a certificate per host, which an office
with its own certificate authority (CA) already has.

**What none of them gives.** Transport protects a record on the way. AU-9 also asks to protect it where
it is stored: who may read and delete files on `log1`, and how long they are kept.

</details>

```show
title: "One question, five logs, one clock"
text: "Step through alice's morning as each system reports it to log1."
simplifies: "Messages describe the event, not the exact log line each program writes; the module's audit lab shows the real lines."
scene:
  type: ladder
  from: "NIST SP 800-53 Rev. 5 AU-3, AU-8; RFC 2866; RFC 8907 §7.2, §8.3; RFC 5424 §6.2"
  parties: [{dc1: "dc1 (AD, KDC)"}, {radius1: radius1}, {idp: "idp (Keycloak)"}, {tacacs1: tacacs1}, {log1: "log1 (rsyslog)"}]
simulate:
  - caption: "alice's workstation port comes up: radius1 records an accounting Start for her session."
    send: [{from: radius1, to: log1, label: "Accounting Start, alice, port 7"}]
  - caption: "She signs in to the office: the KDC on dc1 issues her a ticket-granting ticket and records it."
    send: [{from: dc1, to: log1, label: "KDC: ticket issued to alice"}]
  - caption: "She opens the intranet: Keycloak records a web sign-in for app1."
    send: [{from: idp, to: log1, label: "LOGIN alice, client app1"}]
  - caption: "She logs in to r1 and changes one line: tacacs1 records the login and the command, with its task_id."
    send: [{from: tacacs1, to: log1, label: "acct START alice, cmd: interface ..."}]
  - caption: "If tacacs1's clock ran ahead, its records would sort before her sign-in. With one time source and UTC timestamps, log1 holds the morning in the order it happened."
    mark: {log1: "one timeline, UTC"}
  - caption: "Outcome: no single system knew the whole story. log1, with synced clocks, answers where alice signed in and what she changed."
```

```quiz
question: "tacacs1 is four minutes ahead of the other machines. What goes wrong first?"
choices:
  - text: "Its records sort out of order on log1, so a router change seems to happen before the sign-in that allowed it"
    correct: true
    why: "The investigation is a timeline. Wrong timestamps on one source break the order, which is why AU-8 and one time source matter."
  - text: "log1 refuses its messages"
    why: "rsyslog stores what arrives; it doesn't judge the sender's clock."
  - text: "Nothing, because each message also carries the hostname"
    why: "The hostname says who sent it, not when it happened."
```

```quiz
question: "radius1 logged an accounting Start and, hours later, a Stop for one Wi-Fi session. How does log1's reader pair them?"
choices:
  - text: "Both carry the same Acct-Session-Id"
    correct: true
    why: "RFC 2866: the same Acct-Session-Id is used 'to make it easy to match start and stop records in a log file'."
  - text: "By the timestamps: the next Stop after a Start belongs to it"
    why: "Many sessions overlap; time alone can't pair them."
  - text: "By the user name"
    why: "One person can have several sessions at once; the session ID tells them apart."
```

## Part 5 — Disabled doesn't mean "no access" yet

**The plain idea.** Disabling alice on `dc1` is like changing the lock on the front door. Anyone without
a key is now out. But a key she copied this morning, a visitor badge from reception, or a door she left
propped open still works until someone deals with each of them. In identity, those are cached
credentials: things a system already accepted, and keeps using without asking the directory again.

Microsoft says it directly about Kerberos: if ticket lifetimes are long, "users whose accounts were
disabled might continue to have access to network services with valid user tickets that were issued
before their accounts were disabled" (Microsoft Learn, Maximum lifetime for user ticket). The same is
true, with other lifetimes, of everything below.

**Predict.** alice was disabled at 10:00. She signed in to everything at 9:00 and kept working. Which
of these lets her in longest: her Kerberos ticket, the intranet's session cookie, an SSH session she
left open, or a local account on `srv1`?

**Each thing that outlives the disable:**

- **A Kerberos ticket already issued.** A client "MAY re-use any tickets it holds until they expire"
  (RFC 4120 §3.2.2), and a server checks a ticket with its own key, without asking the KDC. AD's default
  user ticket lifetime is 10 hours (Microsoft Learn), and so is Samba's. Whether the ticket is what
  keeps her in depends on the service, though: see the fold below.
- **SSSD's cache on `srv1`.** SSSD answers name lookups from its cache for `entry_cache_timeout`, 5400
  seconds by default. With `cache_credentials` on, it also keeps a password hash so people can sign in
  while the directory is unreachable, and `offline_credentials_expiration` defaults to 0: "No limit"
  (sssd.conf(5)). The AD access provider checks at sign-in that the account isn't disabled or
  expired (sssd-ad(5), sssd-ldap(5)). In the lab it answered a ticket login from its copy, not from
  `dc1`: a copy made before the disable still says "enabled" until it expires.
- **tacacs1's cache.** After a good login, tacacs1 keeps the directory's answer for 120 seconds by
  default and doesn't ask dc1 again in that time, so a new login to r1 can still work for those two
  minutes.
- **The IdP's session.** Keycloak keeps a single sign-on (SSO) session that ends after SSO Session Idle,
  or SSO Session Max. SSO Session Max is 10 hours by default (Keycloak Server Administration Guide, step-up authentication), and the lab realm's
  SSO Session Idle is 30 minutes (read from the realm in the id-sso module; the guide states no default for it).
- **The app's own session cookie.** `app1`'s mod_auth_openidc keeps its own session: 300 seconds of
  inactivity, or 8 hours at most, by default. Unless it is set to refresh tokens or user info, it doesn't
  ask the IdP again during that session (auth_openidc.conf).
- **An access token.** Keycloak's default access token lifespan is 300 seconds (Keycloak source). A
  resource server that checks the signature and the expiry (`exp`) accepts it until then.
- **A refresh or offline token.** A refresh token gets new access tokens (RFC 6749 §1.5). An offline
  token, Keycloak's long-lived kind, lasts until 30 days idle by default (Keycloak source).
- **An SSH session already open.** Linux logins go through Pluggable Authentication Modules (PAM), whose
  `account` step decides "restrict/permit access" when a session starts (pam.conf(5)). Nothing runs it
  again while the session is open.
- **A local account.** If someone once made `alice` in `srv1`'s `/etc/passwd`, the directory never knew
  it. Lookups try the sources "in turn" in the order nsswitch.conf lists them, and `files` usually
  comes first (nsswitch.conf(5)).
- **A group nested inside another.** Not a credential, but the same blind spot: removing a group from her
  own account doesn't help if the access came through a chain (Part 2).

<details class="deeper"><summary>Going deeper: when a Kerberos ticket is the limit, and when it isn't</summary>

**At the KDC, the disable is instant.** A new ticket-granting ticket for a disabled account is refused at
once. In the module's lifecycle lab, `kinit` right after the disable printed:

```text
kinit: Client's credentials have been revoked while getting initial credentials
```

That is `KDC_ERR_CLIENT_REVOKED` (RFC 4120 §7.5.9).

**Tickets already issued are another matter.** Microsoft's Kerberos extensions say it plainly: "Kerberos V5
does not enforce revocation of accounts prior to the expiration of issued tickets." An AD KDC can be set
to check the account again when an old ticket-granting ticket asks for a new service ticket: once the
TGT is "older than an implementation-specific time", the KDC "MUST verify that the account is still in
good standing", meaning not expired, locked out or disabled, and otherwise answers
`KDC_ERR_CLIENT_REVOKED` (Microsoft's Kerberos Protocol Extensions, §3.3.5.7.1). A service ticket she
already holds never goes back to the KDC at all.

**Why the KDC doesn't look again.** The base protocol says so in two places. When the KDC answers a request
made with a TGT, it leaves out the client's key expiration date and key version number, which are stored
with the client's database record, because "that record is not needed to satisfy a request based on a TGT"
(RFC 4120 §3.3.3). And a ticket reported stolen can be put on a hot-list so it gets no new tickets, but any
ticket obtained before stays valid until its normal expiry, "because tickets require no interaction with the
KDC" ([RFC 4120 §3.3.3.1](https://www.rfc-editor.org/rfc/rfc4120.html#section-3.3.3.1)). The RFC itself says
tickets need no interaction with the KDC, so past the hot-list, expiry is the limit.

**What the service does with it.** On `srv1`, `sshd` accepts the service ticket with its own key, and
then PAM's account step asks SSSD whether alice may log in. So on `srv1` the ticket is not the last
word: SSSD's copy of her account is. The lifecycle lab measured exactly that: with the defaults, her
ticket got her in because SSSD's copy, read before the disable, still said "enabled"; once SSSD trusted
its copy for only 60 seconds, the same ticket was refused within a minute. A service that checks only
the ticket, with no account step behind it, has no such moment: there the ticket's full lifetime is the
limit.

**Why there is an account step at all.** It comes from the design of the Pluggable Authentication Modules
(PAM), described by V. Samar and R. Schemers of SunSoft in an Open Software Foundation Request for Comments,
number 86.0, in October 1995. They noted that a login program may want to verify not only the password but
also whether the account has aged or expired, and that some programs need only part of the work. So they
split it into four areas, authentication, account, session and password, each a separate pluggable module
([Samar and Schemers, 1995, §4](https://www.kernel.org/pub/linux/libs/pam/pre/doc/rfc86.0.txt.gz)). That
split is what lets a ticket prove who alice is while SSSD still decides whether her account may log in.

**Samba's lifetimes.** Samba's KDC reads `kdc:user ticket lifetime` and `kdc:service ticket lifetime`
from smb.conf, 10 hours each by default, and `kdc:renewal lifetime`, 168 hours (Samba source,
`lib/param/util.c`). The smb.conf(5) manual page has no entry of their own for them (Samba bug 10461
asks for one); its `gpo update command` entry says samba-gpupdate's Kerberos policies set the same three.

**Renewal.** A renewable ticket can be taken back to the KDC before it expires for a fresh one, up to
the renewal lifetime, 7 days by default on Samba. The KDC "MAY consult a hot-list" and "refuse to renew
stolen tickets" (RFC 4120 §2.3). Renewal is the KDC's chance to say no, so a short ticket lifetime with
a long renewal lifetime keeps the KDC in the loop more often than one long ticket would.

The RFC gives its own reason for renewal. A ticket valid for a long time exposes the credentials to theft
for just as long, and the obvious alternative, short tickets fetched again and again, "would require the
client to have long-term access to its secret key, an even greater risk". The RFC says renewable tickets can
mitigate the consequences of theft ([RFC 4120
§2.3](https://www.rfc-editor.org/rfc/rfc4120.html#section-2.3)).

</details>

```show
title: "alice was disabled at 10:00. When does each door close?"
text: "Step through the hours after the disable, with each system's default lifetime from its source."
simplifies: "Default values only; she is assumed to have signed in to everything at 9:00 and to keep working. The lab measures the real times."
scene:
  type: lanes
  from: "defaults: Microsoft Learn, Samba, RFC 4120, sssd.conf(5), Keycloak, auth_openidc, pam.conf(5)"
  lanes: [{krb: Kerberos ticket}, {sssd: SSSD offline}, {kc: Keycloak SSO}, {app: app1 cookie}, {tok: access token}, {ssh: open SSH}, {local: local account}]
  slots: [{d: "10:00 disable"}, {m5: "10:05"}, {m30: "10:30"}, {h8: "17:00"}, {h10: "19:00"}, {never: later}]
start:
  mark: {krb.d: {text: open, tone: warn}, sssd.d: {text: open, tone: warn}, kc.d: {text: open, tone: warn}, app.d: {text: open, tone: warn}, tok.d: {text: open, tone: warn}, ssh.d: {text: open, tone: warn}, local.d: {text: open, tone: warn}}
simulate:
  - caption: "10:00: alice is disabled on dc1. New sign-ins checked against dc1 now fail. Everything she already holds still works."
    pins: {now: d}
  - caption: "10:05: the last 300-second access token issued before the disable has expired, so an API that checks exp stops taking it. The app's own cookie lives on while she keeps clicking."
    pins: {now: m5}
    mark: {tok.m5: {text: closed, tone: ok}, app.m5: {text: "open (in use)", tone: warn}}
  - caption: "10:30: if she stopped using the IdP, its 30-minute idle timeout ends her SSO session. Kept busy, it runs to its 10-hour maximum."
    pins: {now: m30}
    mark: {kc.m30: {text: "closed if idle", tone: info}}
  - caption: "17:00, 8 hours after her 9:00 sign-in: the app cookie hits its maximum and sends her back to Keycloak, which now refuses her."
    pins: {now: h8}
    mark: {app.h8: {text: closed, tone: ok}}
  - caption: "19:00, 10 hours after 9:00: her Kerberos ticket expires, at a service that trusts the ticket alone; the KDC won't issue a new one. Keycloak's 10-hour maximum has ended its session too."
    pins: {now: h10}
    mark: {krb.h10: {text: closed, tone: ok}, kc.h10: {text: closed, tone: ok}}
  - caption: "Later: an open SSH session lasts until it is closed, SSSD's offline cache has no limit by default, and a local account never ends on its own."
    pins: {now: never}
    mark: {ssh.never: {text: until killed, tone: bad}, sssd.never: {text: "offline: no limit", tone: bad}, local.never: {text: forever, tone: bad}}
  - caption: "Outcome: 'disabled' ended new sign-ins at once and each cached credential at its own pace. The longest ones never end without a person acting."
```

**What happened.** The answer to the prediction: the local account, then the open SSH session, because
neither has an expiry at all. Of the ones with a lifetime, the Kerberos ticket and the IdP session have
the longest defaults, 10 hours each. But a door closes as soon as any check at that door says no. On
`srv1` the account step runs after the ticket is accepted, so the door closes when SSSD's copy expires
(90 minutes by default) and it asks `dc1` again, long before the ticket's 10 hours. The lifecycle lab
measures each door on the real office.

```quiz
question: "alice was disabled at 10:00, and the intranet still let her in at 15:00 without asking for a password. Which explanation fits the defaults above?"
choices:
  - text: "app1's own session cookie, up to 8 hours, which doesn't re-check with Keycloak unless set to"
    correct: true
    why: "mod_auth_openidc keeps its own session for up to 8 hours by default and trusts it without asking the IdP again."
  - text: "Her 300-second access token"
    why: "That expired at about 9:05 or soon after its last refresh; it can't last five hours."
  - text: "The disable hasn't replicated to dc1 yet"
    why: "She was disabled on dc1 itself, the lab's only DC; there is nothing to wait for."
```

```quiz
question: "dc1 is unreachable from srv1 for an hour after alice is disabled, and srv1 has cache_credentials on. What happens when she tries a new SSH login with her password?"
choices:
  - text: "SSSD may let her in from its offline cache, because it can't ask dc1 and the cache has no time limit by default"
    correct: true
    why: "Offline, SSSD checks the cached password hash; offline_credentials_expiration is 0, no limit, unless set."
  - text: "She is refused, because the disable is pushed to every server at once"
    why: "Nothing pushes it; srv1 learns of the disable only by asking dc1, which it can't."
  - text: "She is refused, because SSSD never caches passwords"
    why: "It does when cache_credentials is true; that is what lets people sign in while the directory is down."
```

## Part 6 — Designing access that ends on time

**The plain idea.** You can't avoid caching: it is what makes sign-in fast and keeps people working when
a server is down. You can choose how long each cache lasts, which ones re-check, and who closes the rest
when someone leaves.

**Short lifetimes where they matter.** RFC 7009 says that short-lived access tokens "impose a limit" on
how long a revoked token stays usable, because the client must keep coming back to refresh it. The same
lever exists for every row of Part 5: Kerberos ticket lifetime, Keycloak's session and token lifespans,
mod_auth_openidc's session maximum, SSSD's `offline_credentials_expiration`. For the Kerberos ticket,
Microsoft's countermeasure is "a value between 4 and 10 hours", noting that "Most KDCs can support a
value of 4 hours without any extra burden" (Microsoft Learn, Maximum lifetime for user ticket). Each
lifetime is a trade between fewer requests and a faster end.

**What the standards recommend.** RFC 6750, on bearer tokens, which work for whoever holds them, says token
servers SHOULD issue short-lived tokens, one hour or less, especially to clients that run in a web browser
or other places where information may leak, because a short life reduces the impact of a leaked token ([RFC
6750 §5.3](https://www.rfc-editor.org/rfc/rfc6750.html#section-5.3)).

NIST SP 800-63B names the two clocks of a session: an overall timeout counted from sign-in, and an
inactivity timeout. At its middle level, Authentication Assurance Level 2 (AAL2), the overall timeout SHOULD
be no more than 24 hours and the inactivity timeout no more than 1 hour ([SP 800-63B-4 §2.2.3,
§5.2](https://pages.nist.gov/800-63-4/sp800-63b.html)). Keycloak's SSO Session Max default, 10 hours, and
the lab realm's 30-minute idle timeout fit inside both.

Revocation is the other half. RFC 7009 gives a client a way to tell the server a token is no longer needed,
for example when the person logs out or uninstalls the app, so abandoned tokens can't be abused ([RFC 7009
§1](https://www.rfc-editor.org/rfc/rfc7009.html#section-1)).

**Apps that re-check.** An app that asks the IdP from time to time learns about a leaver within that
time. mod_auth_openidc can refresh its access token before expiry or refresh user info at an interval,
and its `logout_on_error` option ends the local session when that fails (auth_openidc.conf). An API can
also ask the IdP whether a token is still `active`, with token introspection (RFC 7662); the fold
compares the two designs.

<details class="deeper"><summary>Going deeper: short tokens or introspection?</summary>

**Short tokens.** A JSON Web Token (JWT) access token carries its own expiry, `exp`, and its own
signature. A resource server checks both locally and never talks to the IdP. That is fast and survives
an IdP outage, but the server can't know the token was revoked. The only limit is the lifetime, which
is why Keycloak's default is 300 seconds.

**Introspection.** RFC 7662 lets the resource server ask instead. It POSTs the token to the authorization
server's introspection endpoint and gets back, among other fields, `active`: true only if the token was
issued by that server, hasn't been revoked and is within its validity window (§2.2). The endpoint "MUST
require authentication of protected resources", so random callers can't probe tokens (§4). The cost is
one request per check, and an IdP outage becomes an app outage.

**Why it was written.** RFC 7662 starts from a gap. OAuth 2.0 tokens are opaque to clients, yet a protected
resource needs to know things such as whether a token is still valid, and OAuth 2.0 defined no protocol for
asking. Deployments had filled the gap with structured tokens such as JWTs or with proprietary means such as
shared databases ([RFC 7662 §1](https://www.rfc-editor.org/rfc/rfc7662.html#section-1)).

**The middle way.** A resource server may cache an introspection answer, but "the response MUST NOT be
cached beyond the time indicated therein", and while it is cached, "the token may be revoked while the
protected resource is relying on the value of the cached response" (§4). So a cache of one minute gives a
one-minute revocation delay, the same trade as a one-minute token. Choose per app: a payroll API can
afford a request per call; a page that loads twenty images can't.

</details>

**Back-channel logout.** Ending the IdP session isn't enough if the app keeps its own. OpenID Connect
Back-Channel Logout lets the IdP, which the spec calls the OpenID Provider, tell each app directly,
server to server, with an HTTP POST "to the registered back-channel logout URI". The
POST carries a logout token naming the person (`sub`) or the session (`sid`), and the app "clears any
state associated with the identified session(s)". No browser is needed, unlike front-channel logout.
Keycloak supports it per client, and mod_auth_openidc implements it.

**Why a back channel, and what it costs.** The alternative is front-channel logout, which sends the logout
through the browser. The specification says the back channel can be more reliable, because the front channel
works only while the app's session in the browser is active.

The price: cookies and browser storage aren't available, so all needed state travels in the request, the app
must implement its own way of ending its sessions, and the app's back-channel address must be reachable from
all the providers it uses ([OpenID Connect Back-Channel Logout 1.0
§1](https://openid.net/specs/openid-connect-backchannel-1_0.html)). NIST names the gap it closes: the IdP
and the app manage sessions separately, so ending one doesn't end the other ([SP 800-63B-4
§5.2](https://pages.nist.gov/800-63-4/sp800-63b.html)).

<details class="deeper"><summary>Going deeper: who wrote the token and logout standards</summary>

**Tokens and logout.** RFC 6750, on bearer tokens, is by M. Jones and D. Hardt, October 2012. RFC 7009, on
revocation, is by T. Lodderstedt, S. Dronia and M. Scurtescu, August 2013. RFC 7662, on introspection, was
edited by J. Richer, October 2015. OpenID Connect Back-Channel Logout is by M. Jones and J. Bradley; it
became final in September 2022, with errata in December 2023.

</details>

```show
title: "Back-channel logout when alice leaves"
text: "Step through ending alice's IdP session and app1's session in one move."
simplifies: "The logout token's signature checks and other claims are left out. Which admin actions send the token depends on Keycloak's client settings; id-sso's lab sso-web-logout shows the real exchange."
scene:
  type: ladder
  from: "OpenID Connect Back-Channel Logout 1.0; Keycloak server admin guide; auth_openidc.conf"
  parties: [{bob: "bob (ops)"}, {idp: "idp (Keycloak)"}, {app1: "app1 (OIDC RP)"}, {ws1: "ws1 (alice)"}]
simulate:
  - caption: "The leaver runbook: bob signs alice out of her sessions in Keycloak's admin console, right after disabling her on dc1."
    send: [{from: bob, to: idp, label: "sign out alice's sessions"}]
  - caption: "Keycloak POSTs a logout token to app1's back-channel logout URI, naming alice and her session."
    send: [{from: idp, to: app1, label: "POST logout_token (sub, sid)"}]
  - caption: "app1 checks the token and clears alice's local session."
    mark: {app1: {text: "session cleared", tone: ok}}
  - caption: "alice's next click on the intranet carries a cookie for a session that no longer exists, so app1 sends her to sign in."
    send: [{from: ws1, to: app1, label: "GET /, old cookie"}, {from: app1, to: ws1, label: "302 to Keycloak sign-in"}]
  - caption: "Keycloak checks the directory, finds her disabled and refuses her. Her outstanding access tokens still run to their exp."
    send: [{from: ws1, to: idp, label: "sign in alice", drop: "account disabled"}]
  - caption: "Outcome: the app session ended in seconds instead of hours. Tokens already issued still need their short lifetime."
```

In id-sso's lab `sso-web-logout`, with app1's back-channel address set, Keycloak's POST is one line in
app1's access log; app1 answered 200:

```text
sso-web--app1--80.localhost:80 10.50.0.10 - "" [24/Dec/2026:06:35:30 +0000] "POST /redirect_uri?logout=backchannel HTTP/1.1" 200 216 "-" "Apache-HttpClient/4.5.14 (Java/21.0.13.1)"
```

**Ending sessions in the leaver runbook.** Some things only a person can close, so the leaver runbook
lists them:

1. Disable the account on `dc1`, and record who did it and when.
2. Sign out the person's IdP sessions, and revoke their offline tokens.
3. End open network sessions with a RADIUS Disconnect-Request, where the switch accepts one.
4. End open SSH sessions on servers, and open logins on routers.
5. Check for accounts and credentials outside the directory (Part 7), and change shared secrets they
   knew (IA-5 i).

<details class="deeper"><summary>Going deeper: what each runbook step does, and what it leaves</summary>

**Step 2, the IdP.** Keycloak warns that signing out "does not revoke outstanding access tokens.
Outstanding tokens must expire naturally", which is why their lifetime is short. Online refresh tokens
die with the session: they "cannot be used once logout begins". Offline tokens don't: "The offline
token is valid after a user logout", so an administrator revokes them in the user's `Consents` tab or
with a revocation policy (Keycloak server admin guide, Offline access and Revoking active sessions).

**Step 3, the network.** RFC 5176 says Disconnect packets "cause user session(s) to be terminated
immediately" (§1), so the 802.1X port asks again. This works only where the switch or access point
accepts them (next fold).

**Step 4, sessions.** On a Linux server, `pkill -KILL -u USER` ends a user's processes (pkill(1)), as the
lifecycle lab does on `srv1`. On SR Linux, `show system aaa authentication session` lists the logins and
`tools system disconnect session-id <id>` ends one (Nokia SR Linux, Securing access).

**Step 5, what never asks.** Local accounts on servers and routers, keys and tokens (Part 7), and the
person's name in any service account or shared secret, which IA-5 i says to change when membership of a
group or role account changes.

</details>

<details class="deeper"><summary>Going deeper: RADIUS Disconnect and Change-of-Authorization</summary>

**The problem.** RADIUS answers when the switch asks, at the start of a session. A port that let alice in
at 9:00 doesn't ask again unless something tells it to. The RADIUS server can't reach into the switch by
itself.

**Why it was needed.** Base RADIUS (RFC 2865) has no messages sent unasked from the server to the network
access server (NAS), the switch or access point, yet administrators want to end a session in progress, or
change a session's authorization when a user's level changes. Several vendors added commands for this, and
RFC 5176 describes that "currently deployed extension" (its abstract). It is informational, not a standard.

**Who wrote it.** RFC 5176 is by M. Chiba, G. Dommety, M. Eklund, D. Mitton and B. Aboba, January 2008.
It replaces RFC 3576 of July 2003 ([RFC 5176 §1](https://www.rfc-editor.org/rfc/rfc5176.html#section-1)).

**The extension.** RFC 5176, Dynamic Authorization Extensions to RADIUS, reverses the direction. A
Disconnect-Request is sent to the NAS on UDP port
3799, "to terminate user session(s) on a NAS and discard all associated session context" (§2.1). The
request names the session with attributes such as User-Name or Acct-Session-Id, the same ID the
accounting records carry (Part 4). The NAS answers Disconnect-ACK when "the user session(s) are no longer
connected", or Disconnect-NAK, for example with Error-Cause 503, "Session Context Not Found" (§2.1,
§3.5).

**Change-of-Authorization (CoA).** A CoA-Request changes a session instead of ending it: it carries
"information for dynamically changing session authorizations", typically data filters (§2.2). A mover's
session could get the new role's filter without a reconnect.

**The catch.** All of this needs the NAS to implement RFC 5176 and to be configured to accept requests
from the sender, which it checks with a shared secret as for any RADIUS packet. Where it can't, the
defense is a lifetime instead of a push: the RADIUS server sends `Session-Timeout`, "the maximum number
of seconds of service to be provided to the user before termination of the session or prompt" (RFC 2865
§5.27), and the port asks again when it runs out. The same trade as tokens.

</details>

**One place that lists every account.** Step 5 is only possible with an inventory: CIS safeguard 5.1
asks for one covering user, administrator and service accounts, validated at least quarterly, and 6.6
for an inventory of the authentication and authorization systems themselves. The account the leaver
process misses is the one that isn't on the list.

```quiz
question: "Keycloak's admin signs out all of alice's sessions. Which of her credentials can still work afterward?"
choices:
  - text: "An access token already issued, until its exp"
    correct: true
    why: "Keycloak's guide says signing out doesn't revoke outstanding access tokens; they expire naturally, which is why their lifetime is kept short."
  - text: "Her Keycloak SSO cookie"
    why: "Signing out makes the SSO cookies invalid; her next visit to Keycloak needs a new sign-in."
  - text: "Nothing at all: signing out reaches every system"
    why: "It reaches Keycloak and the apps it can notify; tokens already issued, Kerberos tickets and SSH sessions are separate."
```

```quiz
question: "A backup app holds an offline token for alice. bob signs out all her Keycloak sessions. What else does the runbook need?"
choices:
  - text: "Revoke the offline token, in her Consents tab or with a revocation policy"
    correct: true
    why: "Keycloak's guide: the offline token is valid after a user logout. It lasts until 30 days idle unless revoked."
  - text: "Nothing: signing out ends every token she has"
    why: "Online refresh tokens die with the session; offline tokens are made to survive it."
  - text: "Wait 300 seconds for it to expire"
    why: "300 seconds is the access token's default. An offline token is long-lived by design."
```

```quiz
question: "radius1 sends a Disconnect-Request for alice's Wi-Fi session and gets a Disconnect-NAK with Error-Cause 503. What does it mean?"
choices:
  - text: "The access point has no session matching the attributes in the request"
    correct: true
    why: "RFC 5176 §3.5: 503 is Session Context Not Found. Check the Acct-Session-Id against the accounting records."
  - text: "alice's session was ended"
    why: "That answer is a Disconnect-ACK."
  - text: "The access point doesn't support Disconnect at all"
    why: "A NAS without dynamic authorization sends no Disconnect answer at all; a NAK means it understood and couldn't do it."
```

## Part 7 — Credentials people forget

**The plain idea.** People leave things behind that the directory never saw: a key on a server, a token
made for a script, a scheduled job, a router password the whole team knew. The disable doesn't touch
them, because they never ask the directory. Part 6's runbook step 5 is this list.

Six kinds recur: SSH keys, tokens for scripts, scheduled jobs, local and device accounts, break-glass
accounts and shared secrets. The fold says where each hides and how it is found.

<details class="deeper"><summary>Going deeper: each kind, where it hides, and how to find it</summary>

**SSH keys.** A public key in a user's `authorized_keys` lets the holder of the private key in without a
password. sshd looks in ".ssh/authorized_keys .ssh/authorized_keys2" in the home directory by default
(sshd_config(5), `AuthorizedKeysFile`). Whether a disabled directory user's key still works depends on what
runs after the key is accepted. With `UsePAM yes`, sshd does "PAM account and session module processing for
all authentication types", so on `srv1` the key meets SSSD's account check like a ticket does (Part 5).

A key alice added to a *local* or shared account, such as a `deploy` user or `root`, meets no directory
check at all. Keys are found by reading every `authorized_keys` on every server, so the leaver check needs a
list of where people may put them, or a central `AuthorizedKeysCommand` ("a program to be used to look up
the user's public keys") that reads them from the directory.

**Tokens made for scripts.** Tokens are bearer credentials: "any party in possession of the token (a
'bearer') can use the token in any way that any other party in possession of it can" (RFC 6750 §1.2).
Keycloak's offline token is one: it is "valid after a user logout" and lasts until 30 days idle by
default (Part 6). Many other apps let a person create a personal token or an app password for a
script. Whether disabling the person in the directory ends such a token depends on the app, so the
inventory of systems (CIS safeguard 6.6) says, for each app, how its tokens are listed and revoked.

**Scheduled jobs.** A job alice put in her crontab runs as alice; `crontab -l -u alice` lists it
(crontab(1)). A job she put in a shared account's crontab, with a password in a file next to it, runs on
after she leaves. The leaver check lists her jobs, and each one either gets a service account with an
owner (Part 3) or is removed.

**Local and device accounts.** Part 5 met the local account on a server. Network devices have them too.
`r1`'s configuration lists `authentication-method [ tac local ]`: TACACS+ first, then the router's own
users. Nokia's guide says "If no response is received from any of the servers in the group, the SR Linux
moves to the next specified" method, and "By default, there is a single local user configured on the SR
Linux, `admin`" (Nokia SR Linux, Securing access). So when `tacacs1` is down, `r1` takes the local
password, which the directory never knew. A leaver who knew it still does.

**Break-glass accounts.** Every office needs a way in when the directory or the identity provider is
down. Microsoft's guidance for such emergency accounts: two or more, not tied to any one person,
credentials kept safely, "Monitor all sign-in and audit log activity for emergency access accounts with
alerts", "Validate account functionality at least every 90 days", and change the combinations on any
safes "after someone with access leaves the organization" (Microsoft Learn, emergency access accounts).
The same rules fit a router's local admin.

**Shared secrets.** The TACACS+ key between `r1` and `tacacs1`, RADIUS client secrets and a Wi-Fi
password are known to the people who set them up. IA-5 i asks to change authenticators of group or role
accounts when membership changes: a leaver from the network team means a new key.

</details>

```show
title: "alice's leftovers outside the directory"
text: "Step through each kind of credential, whether it asks dc1 when it is used, and the leaver step that ends it."
simplifies: "Example places such credentials live; a real office finds its own list in its inventory. 'Asks dc1' means at use, not at creation."
scene:
  type: table
  from: "sshd_config(5), RFC 6750, Keycloak guide, crontab(1), Nokia SR Linux guide, IA-5"
tables:
  leftovers:
    columns: [credential, where, asks dc1, leaver step]
    rows:
      - [key on her own AD account, "srv1 ~alice/.ssh", "yes, PAM account step", disable is enough]
      - [key on a shared account, "srv1 ~deploy/.ssh", "no", remove her key]
      - [offline token, Keycloak, "at each refresh", revoke in Consents]
      - [cron job with a secret, shared crontab, "no", move to a service account]
      - [r1 local password, "r1, when tacacs1 is down", "no", change it]
      - [TACACS+ key, r1 and tacacs1, "no", rotate it]
simulate:
  - caption: "A key on her own directory account still meets SSSD's account step, so the disable ends it at the next login."
    mark: {leftovers: {"key on her own AD account": ok}}
  - caption: "The same key on a shared account meets no directory check. Someone has to find it and delete that line."
    mark: {leftovers: {"key on a shared account": bad}}
  - caption: "Her offline token survives her logout by design. Keycloak refuses to refresh it while she is disabled, but it would work again if she were enabled, so it is revoked."
    mark: {leftovers: {"offline token": warn}}
  - caption: "A job in a shared crontab runs on, with whatever secret it was given. It gets an owner and a service account, or it goes."
    mark: {leftovers: {"cron job with a secret": warn}}
  - caption: "r1's local password works whenever tacacs1 doesn't answer. Everyone who knew it still knows it."
    mark: {leftovers: {"r1 local password": bad}}
  - caption: "A shared key is changed when membership changes (IA-5 i)."
    mark: {leftovers: {"TACACS+ key": warn}}
  - caption: "Outcome: the disable stops only the credentials that ask dc1: her own key and the offline token. The others need the inventory and a person to act."
```

**What the card shows.** If a credential doesn't ask the directory when it is used, the disable can't
reach it; the runbook must.

```quiz
question: "alice's public key is in /root/.ssh/authorized_keys on srv1, added years ago. She is disabled on dc1. Can the key still get her in?"
choices:
  - text: "Yes: the login is as root, a local account, so no directory check runs"
    correct: true
    why: "The PAM account step checks the account being logged in to, root, not alice. Nothing about root asks dc1."
  - text: "No: SSSD sees alice is disabled"
    why: "SSSD checks the account logged in to. The key logs in as root, which SSSD doesn't decide."
  - text: "No: keys expire with the account's password"
    why: "An authorized_keys line has no link to any password; it stays until someone removes it."
```

```quiz
question: "tacacs1 is down for maintenance. Which way into r1 still works, and why is it on the leaver checklist?"
choices:
  - text: "r1's local users, because authentication-method lists local after TACACS+; whoever knew the password still can use it"
    correct: true
    why: "SR Linux moves to the next method when no TACACS+ server answers. Local passwords never ask dc1, so they change when someone who knew them leaves."
  - text: "None: r1 refuses every login without tacacs1"
    why: "That would be true with only [ tac ]. r1's list ends with local."
  - text: "Every directory user, from r1's cache of tacacs1's answers"
    why: "The cache with answers is on tacacs1, not on r1."
```

## Seen in a running lab

The lifecycle lab measures Part 5. `office-probe` on `ws1` gives alice a working morning, disables her on
`dc1`, then tries every way back in every few seconds. One run with the defaults printed:

```text
before: alice gets working sessions, the way a day at work leaves them
  srv1 over SSH with a ticket: in
  r1 (TACACS+): in
  the Wi-Fi (RADIUS): in
  app1 in a browser session: in
18:13:51 alice is disabled in the domain (userAccountControl 514). Trying again every few seconds for 100 s:
result after 115 s:
  a new Kerberos sign-in (kinit):                refused after 2 s
  srv1 over SSH, with the ticket already held:   STILL IN after 115 s
  app1, with the session already open:           STILL IN after 115 s
  app1, signing in again:                        refused after 2 s
  the Wi-Fi (RADIUS), signing in again:          refused after 2 s
  r1 (TACACS+), signing in again:                STILL IN after 115 s
  the SSH session already open on srv1:          STILL IN after 115 s
  the SSH session already open on r1:            STILL IN after 115 s
```

```show
title: "One office-probe run, read row by row"
text: "Step through the measured result and match each row to a copy from Part 5."
simplifies: "The lab's own output, trimmed to the result; the setup lines and the disable line (18:13:51) are left out."
scene: {type: terminal, host: "root@ws1", prompt: "#", from: "iam-ops-lifecycle on Windows, Task 1 solved: office-probe alice 100"}
simulate:
  - caption: "office-probe disables alice at 18:13:51 and tries each way back in for 100 seconds."
    run:
      cmd: office-probe alice 100
      out: |
        result after 115 s:
          a new Kerberos sign-in (kinit):                refused after 2 s
          srv1 over SSH, with the ticket already held:   STILL IN after 115 s
          app1, with the session already open:           STILL IN after 115 s
          app1, signing in again:                        refused after 2 s
          the Wi-Fi (RADIUS), signing in again:          refused after 2 s
          r1 (TACACS+), signing in again:                STILL IN after 115 s
          the SSH session already open on srv1:          STILL IN after 115 s
          the SSH session already open on r1:            STILL IN after 115 s
      hl: {"refused after 2 s": ok}
  - caption: "Every door that asks dc1 at the moment of the try closed within 2 seconds: the KDC, Keycloak's sign-in, RADIUS."
    run: {hl: {"a new Kerberos sign-in (kinit):": ok, "app1, signing in again:": ok, "the Wi-Fi (RADIUS), signing in again:": ok}}
  - caption: "srv1 accepted her ticket because SSSD's copy of her account, read before the disable, still said enabled."
    run: {hl: {"srv1 over SSH, with the ticket already held:": bad}}
  - caption: "app1 trusted its own session cookie and didn't ask Keycloak again: the default."
    run: {hl: {"app1, with the session already open:": bad}}
  - caption: "A new r1 login still worked: tacacs1 answered from its 120-second cache of the last good login."
    run: {hl: {"r1 (TACACS+), signing in again:": bad}}
  - caption: "The open terminals were never asked again. A person or a script in the runbook ends them; r1 also has an idle timeout of its own."
    run: {hl: {"the SSH session already open on srv1:": bad, "the SSH session already open on r1:": bad}}
```

**Reading the result.** The `refused` rows meet `dc1` at the moment of the try. The `STILL IN` rows each
use a copy made before the disable. Each refusal is logged on its own system; `radius1`'s, for one
refused Wi-Fi sign-in:

```text
Thu Dec 24 14:00:31 2026 : Auth: (22) Login incorrect (ldap: Bind credentials incorrect: Invalid credentials): [alice] (from client wifi port 0)
```

<details class="deeper"><summary>Going deeper: the same probe with the levers moved</summary>

**With the levers moved.** The lab then shortens what lasted: `app1` refreshes its token before it
expires and logs out on an error, SSSD trusts its copy for 60 seconds and alice's processes on `srv1` are
ended. The same probe, after those tasks, printed (trimmed to the result). One row needs a note: the
open `srv1` session reads `refused` because in this run it never opened. SSSD's 60-second copy still
said "disabled" from the lab's first task when the probe re-enabled alice for her morning, so a cache
delays re-enabling too.

```text
result after 107 s:
  a new Kerberos sign-in (kinit):                refused after 1 s
  srv1 over SSH, with the ticket already held:   refused after 1 s
  app1, with the session already open:           refused after 1 s
  app1, signing in again:                        refused after 1 s
  the Wi-Fi (RADIUS), signing in again:          refused after 1 s
  r1 (TACACS+), signing in again:                STILL IN after 107 s
  the SSH session already open on srv1:          refused after 1 s
  the SSH session already open on r1:            STILL IN after 107 s
```

Only `r1` is left: its new login waits for `tacacs1`'s cache, which the lab's next task turns off, and its
open session waits for a person, or for the router's own idle timeout. After that task, `tacacs1`'s log
shows the refusal:

```text
… 10.60.0.1	alice	ssh	10.60.0.31	shell login failed [Permission denied: Account disabled.]
```

</details>

That is Part 6 in practice: short lifetimes and re-checks close most doors in seconds; the runbook closes
the rest.

## Security lens

Each threat in one line, with its defense:

- **A leaver keeps a cached credential**: short lifetimes, apps that re-check, back-channel logout and a
  leaver runbook that ends sessions (Parts 5 and 6).
- **A forgotten account outside the directory** (a local account, a contractor's test login): one
  inventory of every account (CIS 5.1), and dormant accounts disabled after 45 days of inactivity (CIS
  5.3; AC-2(3)).
- **Access hidden in a nested group**: reviews that expand nesting from the top (AC-6(7), CIS 6.8).
- **A stolen service account password**: read-only rights, one account per service, no privileged
  groups, and a planned rotation (Part 3; IA-5).
- **An intruder who edits the logs on the machine they took**: a copy on `log1` the hosts can't change
  (AU-9), sent over TLS where possible (RFC 5424 §5.1, RFC 5425).
- **TACACS+ traffic on an untrusted path**: RFC 8907 says its body protection is "obfuscation", not
  encryption (§10.1), so it runs only on trusted management networks.
- **A credential the directory never sees** (a key, a token, a job): the leaver check of Part 7.
- **A device's local password a leaver knew**: few local users, on the inventory, changed (IA-5 i).
- **A break-glass account used quietly**: an alert on every use and a test at least every 90 days
  (Microsoft Learn, emergency access accounts).

```show
title: "Five threats, five defenses"
text: "Step through the module's main threats and the part of the office that answers each."
simplifies: "One line per threat; each defense is taught in the Part named, and the lab that practices it is in Where you'll see this."
scene:
  type: table
  from: "NIST SP 800-53 Rev. 5 AC-2, AC-6, AU-9, IA-5; CIS Controls v8 5.1, 5.3, 6.8; this lesson's Parts"
tables:
  lens:
    columns: [threat, defense, Part]
    rows:
      - [leaver keeps a cached credential, "short lifetimes, runbook", "5, 6"]
      - [account outside the directory, "inventory, dormant-account rule", "2, 7"]
      - [access hidden in a nested group, review from the top, "2"]
      - [stolen service password, "read-only, one each, rotated", "3"]
      - [logs edited on a taken host, "copy on log1, TLS, synced clocks", "4"]
simulate:
  - caption: "A leaver's cached credentials: the lifetime of each copy is set on purpose, apps re-check, and the runbook ends the rest."
    mark: {lens: {"leaver keeps a cached credential": warn}}
  - caption: "Accounts and keys the directory never sees: only an inventory and a regular check find them."
    mark: {lens: {"account outside the directory": warn}}
  - caption: "Nested groups: a review expands every chain from the top, and someone accountable signs it."
    mark: {lens: {"access hidden in a nested group": warn}}
  - caption: "A service account's password in a file: the least rights, one account per service, and a planned rotation."
    mark: {lens: {"stolen service password": warn}}
  - caption: "The trail itself: a copy the hosts can't change, sent where possible over TLS, in one timeline."
    mark: {lens: {"logs edited on a taken host": warn}}
  - caption: "Outcome: none of the defenses is one setting. Each is a process with an owner, which is what the module's labs practice."
    mark: {lens: {"leaver keeps a cached credential": ok, "account outside the directory": ok, "access hidden in a nested group": ok, "stolen service password": ok, "logs edited on a taken host": ok}}
```

## Summary

- Access changes at three moments, when a person joins, moves and leaves. A mover's old groups go before the
  new ones are added, and a leaver is disabled, not deleted.
- Rights belong to roles, not people. Groups inside groups hide access, so a review expands each powerful
  group from the top and has its owner sign for every member.
- A program gets its own account, one per service, with no admin rights. A plain password has one valid
  value, so its rotation has to be planned.
- Each system knows a piece of what happened. Records go to one log server, with timestamps from one clock,
  so that they survive the host and sort into one story.
- Disabling an account stops new sign-ins that ask the directory. It doesn't take back tickets, cached
  copies, sessions and tokens already issued, and each of those ends at its own time.
- An open SSH session and a local account have no expiry at all: a person has to end them.
- Short lifetimes, apps that re-check and back-channel logout end most access on time. The leaver runbook
  closes the rest.
- A credential that never asks the directory, such as a key on a shared account or a router's local
  password, is found only with an inventory.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Joiner-mover-leaver | the three moments when a person's access must change: arriving, changing role, leaving | Part 1 — Joiner, mover, leaver |
| Least privilege | each person or process gets only the access its task needs | Part 2 — Least privilege and access reviews |
| Role-based access control (RBAC) | rights are given to roles, and people are put in the roles their jobs need | Part 2 — Least privilege and access reviews |
| Access review | a regular check that each account and membership is still needed, signed off by someone accountable | Part 2 — Least privilege and access reviews |
| Service account | an account a program uses, not a person | Part 3 — Service accounts and their secrets |
| Rotation | changing a secret on a schedule, or when it may have leaked | Part 3 — Service accounts and their secrets |
| Audit trail | the records of who did what, when, where and with what result | Part 4 — The audit trail: who did what, when, and where |
| Cached credential | something a system already accepted and keeps using without asking the directory again | Part 5 — Disabled doesn't mean "no access" yet |
| Offline token | Keycloak's long-lived refresh token, which stays valid after a logout | Part 5 — Disabled doesn't mean "no access" yet |
| Back-channel logout | the identity provider tells each app directly, server to server, to end a session | Part 6 — Designing access that ends on time |
| Token introspection | an API asks the authorization server whether a token is still active | Part 6 — Designing access that ends on time |
| Break-glass account | an emergency admin account for when the normal way in is broken, watched closely | Part 7 — Credentials people forget |

## Check your understanding

1. Why is the leaver step "disable" rather than "delete"?

   <details class="deeper"><summary>Answer</summary>

   A disabled account still has its history, groups and identity, so the audit trail can still say who
   did what. CIS safeguard 6.2 notes disabling may be needed to preserve audit trails; deletion can come
   later.

   </details>

2. Name three credentials that outlive a disable, and the one with no expiry at all.

   <details class="deeper"><summary>Answer</summary>

   Any three of: a Kerberos ticket, SSSD's offline cache, the IdP session, the app's session cookie, an
   access token, a refresh or offline token. The open SSH session and the local account have no expiry:
   a person must end them.

   </details>

3. Why do all systems send their logs to `log1`, and why does each need the same time source?

   <details class="deeper"><summary>Answer</summary>

   So the record survives the host it describes and can't be edited by whoever took it over (AU-9), and
   so one question across five systems sorts into one true timeline (AU-8).

   </details>

4. A service's bind password is changed on `dc1` at 14:00 and in the service at 14:20. What happens in
   between, and how would you plan it instead?

   <details class="deeper"><summary>Answer</summary>

   The service's binds are refused for 20 minutes, so its users can't sign in. List every place the
   secret lives, change it and update them together, then test the service right away.

   </details>

5. Why is an SSH key on a shared account a leaver problem, when a key on the person's own account isn't?

   <details class="deeper"><summary>Answer</summary>

   With `UsePAM yes`, sshd runs PAM's account step for every login, so a key on alice's own directory
   account meets SSSD's check and is refused once she is disabled. A key on `deploy` or `root` logs in as
   that account, which never asks the directory; someone has to remove the line (Part 7).

   </details>

6. A Kerberos ticket lasts 10 hours, yet `srv1` refused alice's ticket about a minute after the disable
   once SSSD trusted its copy for 60 seconds. Why didn't the ticket's lifetime decide?

   <details class="deeper"><summary>Answer</summary>

   sshd accepts the ticket, then PAM's account step asks SSSD whether alice may log in. When SSSD asks
   `dc1` again it sees the disabled bit and says no. The ticket's lifetime is the limit only at a service
   that checks the ticket alone (Part 5).

   </details>

## Further consideration

- **How short is short enough?** Shorter tickets and tokens end access sooner but mean more requests to
  the KDC and the IdP. Which systems in your office need minutes, and which can live with hours?
- **When the directory is down.** SSSD's offline cache keeps people working through an outage of `dc1`
  and also keeps a leaver working. Would you set `offline_credentials_expiration`, and to what?
- **Event-driven leavers.** The directory change could start everything else: back-channel logout, a
  Disconnect-Request, a script that ends sessions. What must each system support for that?
- **Who reviews the reviewers?** Who checks that the role owners' own access, and the admin accounts,
  are reviewed too?

## Where you'll see this

The module's labs run on one office, `ops`: `dc1`, `idp`, `app1`, `srv1`, `radius1`, `tacacs1` with
`r1`, `log1` and `ws1`.

```mermaid
flowchart TD
  P["iam-primer<br/>(this lesson)"] --> J["iam-ops-joiner-mover<br/>joiners and movers by role"]
  J --> L["iam-ops-lifecycle<br/>one leaver, measured"]
  L --> A["iam-ops-audit<br/>one log on log1"]
  A --> S["iam-ops-service-accounts<br/>least rights, one rotation"]
  S --> R["iam-ops-review<br/>an access review"]
  R --> T["iam-troubleshooting<br/>a contractor who left"]
```

- `iam-ops-lifecycle`: Parts 5 and 6. alice is disabled, each system is measured until it refuses her,
  and the ones that last are shortened.
- `iam-ops-audit`: Part 4. Every system logs to `log1`, and the log answers where alice signed in and
  what she changed on `r1`.
- `iam-ops-service-accounts`: Parts 2 and 3. The bind accounts of Keycloak, RADIUS and TACACS+, and
  `srv1`'s computer account, each with the least it needs, and one rotation without an outage.
- `iam-ops-joiner-mover`: Part 1. A joiner from a list, an end date, a mover who loses the old groups.
- `iam-ops-review`: Part 2. Nested groups expanded, dormant accounts found, every member approved.
- `sso-web-logout` (module id-sso): Part 6's back-channel logout, end to end.
- `iam-troubleshooting`: everything at once. A contractor who left still reaches one system.

## Reference

- [NIST SP 800-53 Rev. 5 (csrc.nist.gov)](https://csrc.nist.gov/pubs/sp/800/53/r5/upd1/final): AC-2
  Account Management (a–l, approvals, notification on transfer and termination, reviews), AC-2(3) disable
  accounts, AC-2(4) automated audit of account actions, AC-6 least privilege and AC-6(7) review of
  privileges, AU-2 event logging, AU-3 content of audit records, AU-6 review, AU-8 time stamps, AU-9
  protection of audit information, IA-5 authenticator management (Parts 1–4, 6, Security lens)
- [NIST SP 800-63B-4 (pages.nist.gov)](https://pages.nist.gov/800-63-4/sp800-63b.html): no forced periodic
  password changes, change on evidence of compromise (Part 3)
- [CIS Controls v8, Control 5 Account Management (cisecurity.org)](https://www.cisecurity.org/controls/account-management)
  and [safeguards 5.1–5.6](https://cas.docs.cisecurity.org/en/latest/source/Controls5/): inventories of
  accounts and service accounts, dormant accounts after 45 days, dedicated admin accounts, centralized
  account management (Parts 1, 3, 6, Security lens)
- [CIS Controls v8, Control 6 Access Control Management (cisecurity.org)](https://www.cisecurity.org/controls/access-control-management)
  and [safeguards 6.1–6.8](https://cas.docs.cisecurity.org/en/latest/source/Controls6/): granting and
  revoking processes, disable rather than delete, inventory of authentication systems, role-based access
  and yearly reviews (Parts 1, 2, 6)
- [RFC 4120 §2.3, §3.2.2, §7.5.9](https://www.rfc-editor.org/rfc/rfc4120.html): tickets reused until they
  expire, the KDC's hot-list at renewal, `KDC_ERR_CLIENT_REVOKED` (Part 5)
- [Microsoft Kerberos Protocol Extensions §3.3.5.7.1, Check Account Policy for Every Session Ticket Request (Microsoft Learn)](https://learn.microsoft.com/en-us/openspecs/windows_protocols/ms-kile/e19be8b8-9130-40a4-9cd1-92d0cbd46a51):
  no revocation before issued tickets expire; the optional account check on service ticket requests
  (Part 5)
- [Maximum lifetime for user ticket (Microsoft Learn)](https://learn.microsoft.com/en-us/previous-versions/windows/it-pro/windows-10/security/threat-protection/security-policy-settings/maximum-lifetime-for-user-ticket):
  10-hour default, disabled accounts using tickets issued earlier, the countermeasure of 4 to 10 hours,
  "Most KDCs can support a value of 4 hours" (Parts 5, 6)
- [Samba source, lib/param/util.c (github.com/samba-team/samba)](https://github.com/samba-team/samba/blob/master/lib/param/util.c):
  `kdc:service ticket lifetime` and `kdc:user ticket lifetime` 10 hours, `kdc:renewal lifetime` 24 × 7
  hours by default (Part 5)
- [Samba bug 10461, kdc lifetime options not documented (bugzilla.samba.org)](https://bugzilla.samba.org/show_bug.cgi?id=10461):
  the three options and their defaults in hours (Part 5)
- [smb.conf(5), `gpo update command` (samba.org)](https://www.samba.org/samba/docs/current/man-html/smb.conf.5.html):
  samba-gpupdate's Kerberos policies set the three `kdc:` lifetimes (Part 5)
- [Samba 4.21.0 release notes (samba.org)](https://www.samba.org/samba/history/samba-4.21.0.html):
  gMSA support on the Samba AD DC; `samba-tool user getpassword` and `get-kerberos-ticket` (Part 3)
- [samba-tool `user setexpiry`, Samba source (github.com/samba-team/samba)](https://github.com/samba-team/samba/blob/v4-22-stable/python/samba/netcmd/user/setexpiry.py):
  `--days`, `--noexpiry` (Part 1)
- [sssd.conf(5)](https://manpages.debian.org/trixie/sssd-common/sssd.conf.5.en.html): `entry_cache_timeout`
  5400, `cache_credentials` false, `offline_credentials_expiration` 0 "No limit" (Part 5)
- [sssd-ad(5)](https://manpages.debian.org/trixie/sssd-ad/sssd-ad.5.en.html): the AD access provider,
  `ad_maximum_machine_account_password_age` 30 days, checked once a day (Parts 3, 5)
- [sssd-ldap(5)](https://manpages.debian.org/trixie/sssd-ldap/sssd-ldap.5.en.html):
  `ldap_account_expire_policy = ad`, the disabled bit of userAccountControl and "the expiration time of
  the account" (Parts 1, 5)
- [Keycloak Server Administration Guide (keycloak.org)](https://www.keycloak.org/docs/latest/server_admin/index.html):
  session and token timeouts, SSO Session Max 10 hours, signing out sessions doesn't revoke access
  tokens, revocation policy, offline access, LDAP `READ_ONLY` edit mode, back-channel logout URL per
  client; Offline access (an offline token "is valid after a user logout", revoked in the `Consents`
  tab), Revoking active sessions (Parts 3, 5, 6, 7)
- [Keycloak source, Constants.java](https://github.com/keycloak/keycloak/blob/main/server-spi-private/src/main/java/org/keycloak/models/Constants.java):
  defaults of a new realm: access token 300 s, SSO idle 1800 s, SSO max 36000 s, offline idle
  2592000 s (Part 5)
- [mod_auth_openidc, auth_openidc.conf](https://github.com/OpenIDC/mod_auth_openidc/blob/master/auth_openidc.conf):
  `OIDCSessionInactivityTimeout` 300 s, `OIDCSessionMaxDuration` 8 h, refresh before expiry, user info
  refresh, `logout_on_error`, back-channel logout (Parts 5, 6)
- [RFC 6749 §1.5](https://www.rfc-editor.org/rfc/rfc6749.html#section-1.5): refresh tokens (Part 5)
- [RFC 7009](https://www.rfc-editor.org/rfc/rfc7009.html): token revocation; short-lived access tokens limit
  how long a revoked token works (Part 6)
- [RFC 7662 §2.2, §4](https://www.rfc-editor.org/rfc/rfc7662.html): introspection, `active`, authentication of
  callers, caching limits and the risk of cached answers (Part 6)
- [RFC 6750 §1.2](https://www.rfc-editor.org/rfc/rfc6750.html): bearer tokens (Part 7)
- [OpenID Connect Back-Channel Logout 1.0 (openid.net)](https://openid.net/specs/openid-connect-backchannel-1_0.html):
  the logout token, `sub` and `sid`, the RP clearing its session (Part 6)
- [RFC 2866](https://www.rfc-editor.org/rfc/rfc2866.html): RADIUS accounting Start and Stop, Acct-Session-Id,
  Acct-Session-Time, Acct-Terminate-Cause (Part 4)
- [RFC 5176 §1, §2.1, §2.2, §3.5](https://www.rfc-editor.org/rfc/rfc5176.html): Disconnect "terminated
  immediately", UDP port 3799, Disconnect-ACK and -NAK, CoA, Error-Cause 503 (Part 6)
- [RFC 2865 §5.27](https://www.rfc-editor.org/rfc/rfc2865.html): Session-Timeout (Part 6)
- [RFC 8907 §4.5, §7.2, §8.3, §10.1](https://www.rfc-editor.org/rfc/rfc8907.html): TACACS+ accounting START,
  STOP, WATCHDOG, `task_id`, the purpose of accounting (§7.2), clients configured to send a start packet
  for every command where command logging is needed (§8.3); obfuscation, not encryption (Part 4,
  Security lens)
- [RFC 5424 §4, §5.1, §6.2.3, §6.2.4, §8.5](https://www.rfc-editor.org/rfc/rfc5424.html): no delivery
  acknowledgment, TLS transport recommended, TIMESTAMP with offset, HOSTNAME, loss over UDP (Part 4)
- [RFC 5426 §4.1, §4.3, §5.4](https://www.rfc-editor.org/rfc/rfc5426.html): syslog over UDP, lost datagrams,
  TLS recommended for general use (Part 4)
- [RFC 5425 §3, §4.2.1, §6.1](https://www.rfc-editor.org/rfc/rfc5425.html): syslog over TLS, certificate
  authentication, mutual authentication as the recommended default (Part 4)
- [Introduction to Active Directory service accounts (Microsoft Learn)](https://learn.microsoft.com/en-us/entra/architecture/service-accounts-on-premises):
  one account per service, no privileged groups, `svc-` prefix, documenting owners (Part 3)
- [Group Managed Service Accounts overview (Microsoft Learn)](https://learn.microsoft.com/en-us/windows-server/identity/ad-ds/manage/group-managed-service-accounts/group-managed-service-accounts/group-managed-service-accounts-overview):
  the DC computes the password; hosts obtain the current and preceding values (Part 3)
- [Domain member: Maximum machine account password age (Microsoft Learn)](https://learn.microsoft.com/en-us/previous-versions/windows/it-pro/windows-10/security/threat-protection/security-policy-settings/domain-member-maximum-machine-account-password-age):
  members change their own password every 30 days by default (Part 3)
- [Active Directory security groups (Microsoft Learn)](https://learn.microsoft.com/en-us/windows-server/identity/ad-ds/manage/understand-security-groups):
  groups that contain other groups (Part 2)
- [Search Filter Syntax (Microsoft Learn)](https://learn.microsoft.com/en-us/windows/win32/adsi/search-filter-syntax):
  `LDAP_MATCHING_RULE_IN_CHAIN` 1.2.840.113556.1.4.1941 and the bitwise rule 1.2.840.113556.1.4.803
  (Part 2)
- [UserAccountControl property flags (Microsoft Learn)](https://learn.microsoft.com/en-us/troubleshoot/windows-server/active-directory/useraccountcontrol-manipulate-account-properties):
  `ACCOUNTDISABLE` 2, `NORMAL_ACCOUNT` 512, `DONT_EXPIRE_PASSWORD` 65536 (Part 2)
- [Last-Logon-Timestamp attribute](https://learn.microsoft.com/en-us/windows/win32/adschema/a-lastlogontimestamp)
  and [ms-DS-Logon-Time-Sync-Interval attribute (Microsoft Learn)](https://learn.microsoft.com/en-us/windows/win32/adschema/a-msds-logontimesyncinterval):
  when the last sign-in time is updated and replicated (Part 2)
- [Account-Expires attribute (Microsoft Learn)](https://learn.microsoft.com/en-us/windows/win32/adschema/a-accountexpires):
  units, the two "never" values (Part 1)
- [Manage emergency access admin accounts (Microsoft Learn)](https://learn.microsoft.com/en-us/entra/identity/role-based-access-control/security-emergency-access):
  two or more, monitored, validated every 90 days (Part 7, Security lens)
- [Securing access, Nokia SR Linux 25.7 (documentation.nokia.com)](https://documentation.nokia.com/srlinux/25-7/books/config-basics/secur-access.html):
  authentication-method order, the local `admin` user, `show system aaa authentication session`,
  `tools system disconnect session-id` (Parts 6, 7)
- [sshd_config(5) (manpages.debian.org)](https://manpages.debian.org/trixie/openssh-server/sshd_config.5.en.html):
  `AuthorizedKeysFile`, `AuthorizedKeysCommand`, `UsePAM` (Part 7)
- [crontab(1) (manpages.debian.org)](https://manpages.debian.org/trixie/cron/crontab.1.en.html): `-l`,
  `-u` (Part 7)
- [pkill(1) (manpages.debian.org)](https://manpages.debian.org/trixie/procps/pkill.1.en.html): `-u`
  (Part 6)
- Captured runs quoted here: the module's lab `iam-ops-lifecycle` (office-probe, `kinit`, radius1's and
  tacacs1's logs) and id-sso's `sso-web-logout` (app1's access log)
- [pam.conf(5)](https://man7.org/linux/man-pages/man5/pam.conf.5.html): the `account` and `session`
  management groups (Part 5)
- [nsswitch.conf(5)](https://man7.org/linux/man-pages/man5/nsswitch.conf.5.html): sources queried in
  the order listed; `files` for `/etc/passwd` (Part 5)
- [Saltzer, J. H. and Schroeder, M. D., The Protection of Information in Computer Systems, Proceedings of
  the IEEE 63(9), 1975 (web.mit.edu)](https://web.mit.edu/Saltzer/www/publications/protection/Basic.html):
  §I.A.3 design principles, complete mediation and remembered results of authority checks, least
  privilege and its reasons (Introduction, The big picture, Part 2)
- [What are lifecycle workflows? (Microsoft Learn)](https://learn.microsoft.com/en-us/entra/id-governance/what-are-lifecycle-workflows):
  Microsoft Entra ID Governance's workflows for the joiner, mover and leaver phases (Introduction)
- [RFC 7643](https://www.rfc-editor.org/rfc/rfc7643.html) and [RFC 7644](https://www.rfc-editor.org/rfc/rfc7644.html):
  SCIM core schema and protocol, an HTTP-based protocol for managing identities, September 2015 (Introduction)
- [What is automated app user provisioning in Microsoft Entra ID? (Microsoft Learn)](https://learn.microsoft.com/en-us/entra/identity/app-provisioning/user-provisioning):
  SCIM "becoming the de facto standard for provisioning" (Introduction)
- [RFC 4120 §1, §2.3, §3.3.3, §3.3.3.1](https://www.rfc-editor.org/rfc/rfc4120.html) again: Saltzer among the
  designers of Kerberos Versions 1 to 4; the reason for renewable tickets; the client's record not needed
  for a TGT request; tickets valid until expiry because they need no interaction with the KDC (Introduction,
  The big picture, Part 5)
- [NIST, SP 800-53 Rev. 5](https://csrc.nist.gov/pubs/sp/800/53/r5/upd1/final) again: the Joint Task
  Force as author, published September 2020 with updates as of December 10, 2020 (Introduction)
- [CIS Controls FAQ (cisecurity.org)](https://www.cisecurity.org/controls/cis-controls-faq): developed starting
  in 2008 by a consortium of practitioners (Introduction)
- [CIS press release, May 18, 2021 (cisecurity.org)](https://www.cisecurity.org/about-us/media/press-release/center-for-internet-security-cis-releases-cis-controls-v8-to-reflect-evolving-technology-threats):
  version 8, 18 Controls (from 20), 153 safeguards (Introduction)
- [Chen, R., Why is the Win32 epoch January 1, 1601?, The Old New Thing, 2009 (devblogs.microsoft.com)](https://devblogs.microsoft.com/oldnewthing/20090306-00/?p=18913):
  file times in 100-nanosecond intervals since 1601, the 400-year Gregorian cycle (Part 1)
- [NIST, Role Based Access Control project](https://csrc.nist.gov/projects/role-based-access-control):
  formalized by Ferraiolo and Kuhn in 1992, per-user access lists costly and error-prone, ANSI/INCITS
  359-2004 on February 11, 2004 (Part 2)
- [Williams, W., The LastLogonTimeStamp Attribute: what it was designed for and how it works, Ask the
  Directory Services Team, Microsoft (learn.microsoft.com)](https://learn.microsoft.com/en-us/archive/blogs/askds/the-lastlogontimestamp-attribute-what-it-was-designed-for-and-how-it-works):
  lastLogon not replicated, the timestamp added in Windows Server 2003, 9 to 14 days behind, randomized to
  avoid replication load (Part 2)
- [Group Managed Service Accounts overview (Microsoft Learn)](https://learn.microsoft.com/en-us/windows-server/identity/ad-ds/manage/group-managed-service-accounts/group-managed-service-accounts/group-managed-service-accounts-overview)
  again: standalone MSAs in Windows Server 2008 R2 and Windows 7, gMSAs over several servers, not before
  Windows Server 2012 (Part 3)
- [RFC 3164](https://www.rfc-editor.org/rfc/rfc3164.html): "the observed behavior" of BSD syslog (Part 4)
- [RFC 5424 §1, §5](https://www.rfc-editor.org/rfc/rfc5424.html#section-1): the layered architecture separating
  content from transport, and why it was needed; §5 names the UDP and TLS transport RFCs (Part 4)
- [RFC 2866 §1](https://www.rfc-editor.org/rfc/rfc2866.html#section-1): modem pools, a single database of
  users, accounting from the NAS (Part 4)
- [RFC 8907 §1](https://www.rfc-editor.org/rfc/rfc8907.html#section-1): "The Draft" never standardized, the
  separation of authentication, authorization and accounting for commands in a session (Part 4)
- [RFC 958](https://www.rfc-editor.org/rfc/rfc958.html): NTP, D. L. Mills, September 1985 (Part 4)
- [Samar, V. and Schemers, R., Unified Login with Pluggable Authentication Modules (PAM), Open Software Foundation
  RFC 86.0, October 1995 (kernel.org)](https://www.kernel.org/pub/linux/libs/pam/pre/doc/rfc86.0.txt.gz): §4, the
  four areas: authentication, account, session and password (Part 5)
- [RFC 6750 §5.3](https://www.rfc-editor.org/rfc/rfc6750.html#section-5.3): short-lived bearer tokens, one hour
  or less (Part 6)
- [NIST SP 800-63B-4 §2.2.3, §5.2 (pages.nist.gov)](https://pages.nist.gov/800-63-4/sp800-63b.html): overall
  and inactivity timeouts, 24 hours and 1 hour at AAL2, IdP and RP sessions managed separately (Part 6)
- [RFC 7009 §1](https://www.rfc-editor.org/rfc/rfc7009.html#section-1): why revocation, abandoned tokens (Part 6)
- [RFC 7662 §1](https://www.rfc-editor.org/rfc/rfc7662.html#section-1): tokens opaque to clients, no protocol for
  token metadata before introspection (Part 6)
- [OpenID Connect Back-Channel Logout 1.0 §1 (openid.net)](https://openid.net/specs/openid-connect-backchannel-1_0.html)
  again: authors and dates, more reliable than the front channel, its costs (Part 6)
- [RFC 5176 §1](https://www.rfc-editor.org/rfc/rfc5176.html#section-1): no unsolicited RADIUS messages,
  vendors' extensions, replaces RFC 3576 (Part 6)
