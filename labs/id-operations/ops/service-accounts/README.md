# Service accounts with the least they need

## Introduction

**What it is.** `iam-primer` told the module's story; its Part 3 is about the accounts programs use. A
service account is an account a program signs in with, not a person: here Keycloak, FreeRADIUS and the
Terminal Access Controller Access-Control System Plus (TACACS+) server each bind to the directory with one. These accounts never leave the company, and often
have a password nobody has changed in years (`iam-primer`, Part 3).

**The problem it solves.** A bind password usually sits in a configuration file on the server that binds.
If that file leaks, it should give away a read-only view, not the domain (`iam-primer`, Part 3). So each
program gets an account of its own, with only the rights it needs, and a password that can be changed
without an outage.

**Where it came from.** The rule this lab applies is older than any of these programs. Jerome Saltzer and
Michael Schroeder of the Massachusetts Institute of Technology listed least privilege in 1975: every
program and every user should work with "the least set of privileges necessary to complete the job". The
two reasons in Concepts are theirs ([Saltzer and Schroeder, 1975,
§I.A.3](https://web.mit.edu/Saltzer/www/publications/protection/Basic.html); `iam-primer` tells the rest).

**Where this lab fits.** This is the fourth lab of the iam-ops series in the id-operations module. The
audit trail of `iam-ops-audit` showed binds by accounts no person owns; this lab lists them, trims their
rights, and changes one password with no outage. The next lab, `iam-ops-review`, reviews the people's
groups.

## Before you start

- `iam-primer`, Part 2 ("Least privilege and access reviews") and Part 3 ("Service accounts and their
  secrets"): why a program gets its own account, never an admin one.
- `iam-ops-lifecycle` and `iam-ops-audit`: the office you have been running, its people and its log.
- `ad-domain-join-linux`: how `srv1` joined the domain and got a computer account of its own.

## Scenario

The last lab's audit also showed binds by accounts no person owns. Before the security review, you list
them, take away the admin rights one has, keep them off the Linux server, and change Keycloak's password
without anyone noticing.

| Node | Address | Role today |
|---|---|---|
| `dc1` | 10.60.0.11 | Samba 4.22.11 Active Directory (AD) Domain Controller (DC) for `ad.harbor.test`, realm `AD.HARBOR.TEST`. The service accounts live in the organizational unit (OU) `OU=Services` |
| `idp` | 10.60.0.10 | Keycloak 26.8.4, realm `harbor`, reading `dc1` read-only over LDAPS (the Lightweight Directory Access Protocol over Transport Layer Security), bound as `svc-keycloak` |
| `app1` | 10.60.0.21 | the intranet: Apache with mod_auth_openidc 2.4.17, an OpenID Connect client of Keycloak |
| `srv1` | 10.60.0.22 | a Linux server in the domain: adcli, System Security Services Daemon (SSSD) 2.10.1, Secure Shell (SSH) logins |
| `ws1` | 10.60.0.31 | a staff workstation, and the lab's tools (`pyite-sso-walk`) |
| `radius1` | 10.60.0.41 | FreeRADIUS 3.2.7 (Remote Authentication Dial-In User Service) for the Wi-Fi, bound as `svc-radius` |
| `tacacs1` | 10.60.0.42 | tac_plus-ng (Terminal Access Controller Access-Control System Plus, TACACS+) for router logins, bound as `svc-tacacs` |
| `r1` | 10.60.0.1 | the office router, SR Linux 25.10.1 |
| `log1` | 10.60.0.50 | rsyslog, the office's log server |
| `sw1` | | the office switch |

**Lab credentials** (lab-only test values): Administrator `Harbor-Admin-2026`; bob `Bob-2026`;
`svc-keycloak` `Svc-Keycloak-2026`, `svc-radius` `Svc-Radius-2026`, `svc-tacacs` `Svc-Tacacs-2026`.

## Concepts for this lab

### Accounts that programs sign in with

A service account is "an account a program uses, not a person" (`iam-primer`). Here three programs
bind to `dc1`: they sign in to its directory before they search it for the person signing in. Each bind
needs a name and a password, written down on the server that binds.

There is another kind of account no person uses. When `srv1` joined the domain, `dc1` made a computer
account for it, `SRV1$`, with a password of its own. `srv1` keeps its keys in a keytab, a file of keys,
so it can prove who it is without anyone typing a password (adcli(8)).

| Account | Who signs in with it | Where its secret is kept | Who changes it |
|---|---|---|---|
| `svc-keycloak` | Keycloak on `idp` | the LDAP settings of the realm's user federation | a person, by hand |
| `svc-radius` | FreeRADIUS on `radius1` | `/etc/freeradius/3.0/mods-available/ldap` | a person, by hand |
| `svc-tacacs` | tac_plus-ng on `tacacs1` | `/etc/tac_plus-ng/tac_plus-ng.cfg` | a person, by hand |
| `SRV1$` | `srv1` itself | `srv1`'s keytab | SSSD, by itself |

Microsoft's advice for finding such accounts is a name prefix such as `svc-` and a description, because
"no user account attribute identifies it as a service account". The same page lists clues to look for,
among them accounts "with passwords that never expire" (Microsoft Learn, user-based service accounts).

### What a bind account needs

Keycloak only reads: its federation runs in the `READ_ONLY` edit mode (Keycloak Server Administration
Guide). An ordinary account is enough:
"Regular users … are, by default, able to read much of what is stored in the directory" (Microsoft
Learn, privileged accounts and groups). That is the principle of least privilege, control AC-6 of the
National Institute of Standards and Technology (NIST) Special Publication (SP) 800-53: only the access
"necessary to accomplish assigned organizational tasks" (`iam-primer`, Part 2).

The reason this lab acts on is that least privilege limits the damage an accident or an error can do. It
also means that fewer programs have to be audited when misuse of a privilege is suspected (the
Introduction has the source).

### Changing a secret without a gap

A plain password has one valid value. Change it on `dc1`, and Keycloak's next bind fails until its own
copy is updated (`iam-primer`, Part 3). A **rollover** uses two accounts. The new account gets the new
password while the old one keeps working. The service is switched to the new account and tested, and
only then is the old account disabled. At every moment the service holds a password that `dc1` accepts.

Windows has an answer of its own for this: Managed Service Accounts, whose passwords Windows manages itself.
They help only a service that fetches the password itself; the primer, Part 3, explains why the lab's three
services, which take a fixed bind password, use the rollover instead.

<details class="deeper"><summary>Going deeper: where Managed Service Accounts came from</summary>

**Managed Service Accounts.** Microsoft introduced them in Windows Server 2008 R2 and Windows 7. The group
kind, which works across several servers, came with Windows Server 2012 (Microsoft Learn, Group Managed
Service Accounts overview).

</details>

## Part 1 — Find the accounts that aren't people

### The idea

You can't protect an account you don't know about. The directory has no "program" flag, so start from
the office's conventions, the `svc-` prefix and `OU=Services`, then add the computer accounts. For each,
write down where its secret is kept: every rotation, review or incident starts from that list.

```show
title: "The office's non-person accounts"
text: "Step through four accounts that sign in to dc1: who uses each, where its secret is, and who changes it."
simplifies: "Task 1's inventory has two more, which you find yourself: a leftover svc- account in the domain and r1's local administrator. The domain's built-in accounts and dc1's own computer account are left out. Values are from the lab's start-up configs, not from a run."
scene:
  type: table
  from: "iam-ops-service-accounts start configs: dc1.sh, idp.sh, radius1.sh, tacacs1.sh, srv1.sh"
tables:
  accounts:
    columns: [account, used by, secret kept in, extra groups, changed by]
    rows:
      - [svc-keycloak, idp (Keycloak), Keycloak LDAP settings, Domain Admins, a person]
      - [svc-radius, radius1 (FreeRADIUS), mods-available/ldap, none, a person]
      - [svc-tacacs, tacacs1 (tac_plus-ng), tac_plus-ng.cfg, none, a person]
      - [SRV1$, srv1 (SSSD), srv1's keytab, none, "SSSD, 30 days"]
simulate:
  - caption: "Four accounts sign in to dc1 every day, and none of them is a person. Three sit in OU=Services; SRV1$ was made when srv1 joined."
  - caption: "Each bind account's password is written in a file or a setting on the server that binds. Whoever can read that file can sign in as the account."
    mark: {accounts: {svc-keycloak: {secret kept in: warn}, svc-radius: {secret kept in: warn}, svc-tacacs: {secret kept in: warn}}}
  - caption: "The bind passwords were set when the accounts were made and never expire. Nobody changes them unless someone plans it."
    mark: {accounts: {svc-keycloak: {changed by: bad}, svc-radius: {changed by: bad}, svc-tacacs: {changed by: bad}}}
  - caption: "svc-keycloak is also in Domain Admins, put there years ago 'to make it work'. Part 2 deals with that."
    mark: {accounts: {svc-keycloak: {extra groups: bad}}}
  - caption: "SRV1$ is the exception: SSSD on srv1 checks once a day and renews its password when it is 30 days old."
    mark: {accounts: {SRV1$: {changed by: ok}}}
```

**Predict.** `srv1`'s computer account has no `svc-` name. Will you find it in `OU=Services`?

**Task 1.** On `ws1`, list the domain's users, the objects in `OU=Services`, and the computers. Then
you write every account that isn't a person's to an answer file, one name per line:

```bash on:ws1
A=(-H ldap://dc1.ad.harbor.test -U administrator%Harbor-Admin-2026)
samba-tool user list "${A[@]}"
samba-tool ou listobjects OU=Services "${A[@]}"
samba-tool computer list "${A[@]}"
samba-tool user list "${A[@]}" | grep '^svc-'
```

- `A=(…)`: a Bash array of the shared options. `-H ldap://dc1.ad.harbor.test` runs each command
  against `dc1`; `-U administrator%PASSWORD` signs in as Administrator (samba-tool(8)).
- `samba-tool user list`: every user's `sAMAccountName`, the short logon name.
- `samba-tool ou listobjects OU=Services`: every object in that OU.
- `samba-tool computer list`: every computer account.
- `grep '^svc-'`: the names that follow the office's convention, wherever in the domain they sit. One
  of them may not be in `OU=Services`: read its description (`samba-tool user show NAME
  --attributes=description`).

Then look at `r1`, which keeps local accounts of its own:

```bash on:r1
info /system aaa authentication
```

- `info /system aaa authentication`: the router's authentication settings, its local users among them
  (SR Linux, Securing access).

Write every account you found that signs in without being a person to an answer file on `ws1`, one name
per line: the bind accounts (every `svc-` account), `srv1`'s computer account as `srv1`, and `r1`'s local
administrator account by its user name. People don't belong in it.

```bash on:ws1
mkdir -p /root/answers
printf '%s\n' NAME1 NAME2 NAME3 > /root/answers/service-accounts
```

Then see where each secret is kept, one node at a time:

```bash on:radius1
grep -n "identity\|password" /etc/freeradius/3.0/mods-available/ldap
```

```bash on:tacacs1
grep -n "LDAP_USER\|LDAP_PASSWD" /etc/tac_plus-ng/tac_plus-ng.cfg
```

```bash on:idp
kcadm.sh get components -r harbor -q name=domain | grep -A1 '"bind'
```

```bash on:srv1
adcli testjoin --domain=ad.harbor.test
```

- `grep -n PATTERN FILE`: matching lines, numbered. `\|` means "or".
- `kcadm.sh get components -r harbor -q name=domain`: Keycloak's admin command line, already signed in on
  `idp`, prints the realm's LDAP connection, named `domain`, with its settings. `grep -A1` keeps each
  line that starts `"bind` and the line after it.
- `adcli testjoin`: signs in to the domain with the keys in `srv1`'s keytab. If that works, "the machine
  account password and the join are still valid" (adcli(8)).

### What happened

`ou listobjects OU=Services` should list the three `svc-` accounts and nothing else. `computer list`
(here run on `dc1`, after the lab) shows `SRV1$` next to `dc1`'s own account; `$` marks a computer:

```text
DC1$
SRV1$
```

On `radius1`, the bind name and password are in plain text. On `idp`, `bindDn` is the distinguished name
(DN) Keycloak binds as, `bindCredential` its password (Part 4 shows `bindDn`). On `srv1`, `adcli
testjoin` should say the join works.

The answer to the prediction: no. `srv1` joined into `OU=Servers`, so only `computer list` shows it; an
inventory built from the prefix or the OU would miss it. It is also the one account that looks after
itself: SSSD "will check once a day if the machine account password is older than the given age in days
and try to renew it", 30 days by default (sssd-ad(5), `ad_maximum_machine_account_password_age`), as
Windows members do (Microsoft Learn). `adcli update` renews it by hand (adcli(8)).

The bind accounts have no such helper: their passwords are wherever someone typed them.

```quiz
question: "Why does the inventory include srv1's computer account, though no program on another server binds with it?"
choices:
  - text: "It has a password of its own that signs in to dc1; whoever holds srv1's keytab can act as srv1"
    correct: true
    why: "adcli testjoin signs in with nothing but the keytab. A secret that signs in belongs in the inventory, whoever changes it."
  - text: "Because it is in OU=Services"
    why: "srv1 joined into OU=Servers. The OU is a convention; the inventory is about what can sign in."
  - text: "Because its password never changes"
    why: "It is the one account that does change: SSSD renews it every 30 days by default."
```

```quiz
question: "r1 has a local account, admin, that signs in without tacacs1. Why does it belong in the inventory?"
choices:
  - text: "Its password lets anyone who knows it change r1 even when the directory says no; it has to be listed, kept safe and changed like a bind account's"
    correct: true
    why: "A local account is the router's break-glass way in for when tacacs1 or dc1 is down (aaa-office-break-glass). No directory change reaches it."
  - text: "It doesn't: only accounts in dc1 count"
    why: "The inventory is about what can sign in. A local account signs in to r1 on its own."
  - text: "Because tacacs1 uses it to bind to dc1"
    why: "tacacs1 binds as svc-tacacs; admin is r1's own account."
```

## Part 2 — Out of Domain Admins

### The idea

`svc-keycloak` is in Domain Admins. Microsoft calls its members "all-powerful within
their domains", and Domain Admins is in the local Administrators group of every Windows computer joined
to the domain (Microsoft Learn, privileged accounts and groups). Keycloak needs none of that. It reads.

The risk is the password in Keycloak's settings. With Domain Admins, a leaked Keycloak password is a
leaked domain; without it, a read-only view of people and groups. Microsoft's rule: service accounts
"shouldn't be members of any privileged groups" (Microsoft Learn, service accounts).

```show
title: "What svc-keycloak's password gives away"
text: "Step through the same leaked password, before and after Task 2."
simplifies: "Four kinds of access out of many; Domain Admins can do far more than this. The rights are from Microsoft Learn, not a lab run."
scene:
  type: lanes
  from: "Microsoft Learn, privileged accounts and groups; iam-ops-service-accounts configs/dc1.sh"
  lanes: [{read: "read people"}, {grp: "read groups"}, {reset: "reset passwords"}, {add: "change groups"}, {sso: "bob signs in"}]
  slots: [{da: "in Domain Admins"}, {plain: "plain account"}]
simulate:
  - caption: "Today svc-keycloak is in Domain Admins. Keycloak uses two of these rights: it reads people and their groups."
    pins: {now: da}
    mark: {read.da: {text: "yes", tone: ok}, grp.da: {text: "yes", tone: ok}, sso.da: {text: "works", tone: ok}}
  - caption: "The other rights come with the group. Whoever holds the password could reset alice's password or add himself to any group."
    mark: {reset.da: {text: "yes", tone: bad}, add.da: {text: "yes", tone: bad}}
  - caption: "After Task 2 it is a plain domain account. Ordinary accounts can read much of the directory, which is all Keycloak does."
    pins: {now: plain}
    mark: {read.plain: {text: "yes", tone: ok}, grp.plain: {text: "yes", tone: ok}}
  - caption: "The admin rights are gone. A leak now shows who works here; it no longer hands over the domain."
    mark: {reset.plain: {text: "no", tone: ok}, add.plain: {text: "no", tone: ok}}
  - caption: "The test that matters: bob still signs in to app1 through Keycloak. The lab's check runs that sign-in."
    mark: {sso.plain: {text: "check it", tone: info}}
```

**Predict.** After you remove `svc-keycloak` from Domain Admins, will Keycloak need a restart, or a
change in its settings, before bob can sign in again?

**Task 2.** On `dc1`, look at the group, take `svc-keycloak` out, and look again:

```bash on:dc1
samba-tool group listmembers "Domain Admins"
samba-tool group removemembers "Domain Admins" svc-keycloak
samba-tool group listmembers "Domain Admins"
```

- `samba-tool group listmembers GROUP`: the members' `sAMAccountName`s (samba-tool(8)).
- `samba-tool group removemembers GROUP MEMBERS`: take members out of the group. The account itself
  stays, with the same password.

Then prove the sign-in still works, on `ws1`:

```bash on:ws1
pyite-sso-walk --user bob --password Bob-2026 $PYITE_WEB_ORIGIN_APP1_80/whoami 2>&1 | tail -1
```

- `pyite-sso-walk`: the lab's scripted browser. It follows every redirect of a sign-in to `app1`
  through Keycloak's form, as bob, and prints what `app1` answers last.
- `2>&1 | tail -1`: keep only that last line.

**In the browser.** [Open app1](web:app1:80) and sign in as bob. `pyite-sso-walk` on `ws1` does the same
sign-in steps from the command line; `$PYITE_WEB_ORIGIN_APP1_80` is `app1`'s address as a browser sees it,
set on `ws1` when the lab starts.

### What happened

`svc-keycloak` leaves the listing. After the lab:

```text
Administrator
```

The walk should end `user: bob`: Keycloak bound as `svc-keycloak` and found bob (Part 4 shows one).

The answer to the prediction: nothing on `idp` changes. Keycloak keeps its name and password; its binds
just carry fewer rights, and reading never needed the admin ones. The service doesn't notice, and the
risk gets smaller.

A service that really must write gets that one right, never an admin group: "Grant the account rights
and permissions to run its service" (Microsoft Learn, user-based service accounts).

```quiz
question: "A vendor says their tool 'needs Domain Admins to read the directory'. What does this lab suggest?"
choices:
  - text: "Give it a plain account first and test; reading needs no admin rights, and any write needs one named right"
    correct: true
    why: "Keycloak read people and groups as a plain account. Microsoft's advice is to grant only the rights the service needs."
  - text: "Accept it: directory tools always need admin rights"
    why: "Ordinary accounts can read much of the directory; Keycloak did all its work after Task 2."
  - text: "Give it Domain Admins and rotate the password often"
    why: "A rotation shortens how long a leaked password works; it doesn't shrink what the password can do."
```

## Part 3 — Keep service accounts off srv1

### The idea

A service account's password lives in a file. If someone copies it, the next thing to try is a login: SSH to
`srv1` as `svc-radius`, say. On `srv1` today, SSSD's AD access check lets every enabled domain account in,
people and programs alike. Microsoft's advice for service accounts includes "deny sign-in locally or
interactive sign-in" (Microsoft Learn, user-based service accounts). On a Linux server that is the SSSD
access check.

`ad_access_filter` is "an LDAP access control filter that a user must match to gain access", and it works
only with `access_provider = ad` (sssd-ad(5)), which `srv1` has. An LDAP filter is a test on attributes
(Request for Comments (RFC) 4515): `(memberOf=CN=service-accounts,…)` matches the members of that group, and
`(!…)` turns it around. `memberOf` holds "the distinguished name of the groups to which this object belongs"
(Microsoft Learn, AD schema). So the filter reads: anyone may log in who is **not** in `service-accounts`.

A group, not a list of names, so a new service account is covered once it joins the group.

```show
title: "svc-radius tries SSH on srv1"
text: "Step through a login by a service account, and then one by a person, once the filter is on."
simplifies: "The password check and the access check are drawn as one message each; SSSD's Kerberos and LDAP traffic is left out."
scene:
  type: ladder
  from: "iam-ops-service-accounts solution task3 (srv1.sh, dc1.sh); sssd-ad(5) ad_access_filter"
  parties: [{ws1: "ws1"}, {srv1: "srv1 (sshd, SSSD)"}, {dc1: "dc1 (directory)"}]
simulate:
  - caption: "Someone who found svc-radius's password in a file tries it on srv1."
    send: [{from: ws1, to: srv1, label: "SSH login as svc-radius"}]
  - caption: "The password is right, so the authentication step passes. That alone would be enough without a filter."
    send: [{from: srv1, to: dc1, label: "check the password"}, {from: dc1, to: srv1, label: "password correct"}]
  - caption: "Then the account step: SSSD asks whether svc-radius matches ad_access_filter."
    send: [{from: srv1, to: dc1, label: "match (!(memberOf=service-accounts))?"}, {from: dc1, to: srv1, label: "member of service-accounts"}]
  - caption: "It doesn't match, so SSSD refuses the account step and sshd ends the login."
    send: [{from: srv1, to: ws1, label: "access denied"}]
    mark: {srv1: {text: "filter: no", tone: ok}}
  - caption: "bob logs in the same way. He is not in service-accounts, so he matches the filter and gets in."
    send: [{from: ws1, to: srv1, label: "SSH login as bob"}, {from: srv1, to: dc1, label: "match (!(memberOf=service-accounts))?"}, {from: dc1, to: srv1, label: "not a member"}, {from: srv1, to: ws1, label: "logged in"}]
    mark: {srv1: {text: "filter: yes", tone: ok}}
```

**Predict.** The filter names a group. What happens to `svc-keycloak` if you set the filter on `srv1`
but forget to put it in the group?

**Task 3.** On `dc1`, make the group in `OU=Services` and put the three bind accounts in it:

```bash on:dc1
samba-tool group add service-accounts --groupou=OU=Services --description="accounts programs sign in with"
samba-tool group addmembers service-accounts svc-keycloak,svc-radius,svc-tacacs
samba-tool group listmembers service-accounts
```

- `samba-tool group add NAME --groupou=OU=Services`: a new group, made in that OU. `--description`:
  the text Microsoft suggests, so the next person knows what the group is for.
- `samba-tool group addmembers GROUP MEMBERS`: the members, comma-separated (samba-tool(8)).

Then on `srv1`, add the filter to the domain section, restart SSSD, and forget its cached answers:

```bash on:srv1
sed -i '/^access_provider = ad/a ad_access_filter = (!(memberOf=CN=service-accounts,OU=Services,DC=ad,DC=harbor,DC=test))' /etc/sssd/sssd.conf
systemctl restart sssd
sss_cache -E
sssctl user-checks -a acct -s sshd svc-keycloak@ad.harbor.test
sssctl user-checks -a acct -s sshd bob@ad.harbor.test
```

- `sed -i '/^access_provider = ad/a …'`: add the line right after `access_provider = ad`, in the
  `[domain/ad.harbor.test]` section.
- `CN=service-accounts,OU=Services,DC=ad,DC=harbor,DC=test`: the group's full DN. `memberOf` holds
  full DNs, so the filter needs it.
- `sss_cache -E`: invalidate every cached entry, so the next check reads from `dc1` (sss_cache(8)).
- `sssctl user-checks -a acct -s sshd USER`: run the Pluggable Authentication Modules (PAM) account
  step for the `sshd` service, the check a new SSH login meets (sssctl(8)).

### What happened

The captured run checked `svc-radius`, in the same group:

```bash on:srv1
sssctl user-checks -a acct -s sshd svc-radius@ad.harbor.test 2>&1 | grep -i pam_acct
```

```text
pam_acct_mgmt: Permission denied
testing pam_acct_mgmt
```

The same check for bob:

```bash on:srv1
sssctl user-checks -a acct -s sshd bob@ad.harbor.test 2>&1 | grep -i pam_acct
```

```text
pam_acct_mgmt: Success
testing pam_acct_mgmt
```

The filter shut out the service account and nobody else. The line in `sssd.conf`:

```text
ad_access_filter = (!(memberOf=CN=service-accounts,OU=Services,DC=ad,DC=harbor,DC=test))
```

The answer to the prediction: `svc-keycloak` would still get in. To `srv1`, an account outside the group
is a person. Keep the group complete: Task 4 adds its new account the moment it is made.

`srv1` has `ad_gpo_access_control = permissive`. In that mode SSSD evaluates the Windows Group Policy
(GPO) login rules but only logs what it would deny (sssd-ad(5)). So the filter is the rule that decides here.

```quiz
question: "Why does Task 3 refuse a group, instead of allowing only a group of people?"
choices:
  - text: "Either works; refusing service-accounts leaves every person's login as it was, which is all this lab changes"
    correct: true
    why: "An allow filter such as (memberOf=…staff…) is also valid ad_access_filter. It would change who may log in at all, a larger decision than keeping programs out."
  - text: "ad_access_filter can only refuse, never allow"
    why: "sssd-ad(5) says the opposite: the user must match the filter to gain access. A filter without ! allows a group."
  - text: "Because SSSD can't read memberOf for people"
    why: "memberOf is read the same way for any account; bob's check passed because he matched the filter."
```

## Part 4 — Rotate Keycloak's password with no outage

### The idea

Control IA-5 of NIST SP 800-53 asks for "changing or refreshing authenticators" at a set period or on
set events (`iam-primer`, Part 3). Microsoft adds: "Coordinate password changes … to minimize service
downtime" (Microsoft Learn, user-based service accounts). With one account, that coordination is a race
between `dc1` and Keycloak, and the people signing in lose it.

The rollover removes the race. `svc-keycloak2` gets the new password while `svc-keycloak` still works.
Keycloak is switched, then tested: a bind with `testLDAPConnection` and `action=testAuthentication`
(Keycloak Server Administration Guide), then a real sign-in. Only then is the old account disabled, not
deleted: it keeps its history, and you can enable it again to roll back.

```show
title: "The rollover, step by step"
text: "Step through both accounts on dc1, Keycloak's bind settings, and the office's sign-ins at each step."
simplifies: "Passwords are shown as A and B. Keycloak's other LDAP settings and its test call are left out. Values follow the lab's solution, not a captured run."
scene:
  type: table
  from: "iam-ops-service-accounts solution task4 (dc1.sh, idp.sh, ws1.sh); configs/idp.sh"
tables:
  "dc1: accounts":
    columns: [account, password, state, group]
    rows:
      - [svc-keycloak, A, enabled, service-accounts]
  "idp: LDAP connection":
    columns: [setting, value]
    rows:
      - [bindDn, "CN=svc-keycloak,OU=Services,…"]
      - [bindCredential, A]
  "office":
    columns: [what, now]
    rows:
      - [bob signs in to app1, works]
simulate:
  - caption: "Before: Keycloak binds as svc-keycloak with password A, which dc1 accepts. Sign-ins work."
    mark: {"idp: LDAP connection": {bindCredential: ok}, office: {bob signs in to app1: ok}}
  - caption: "Step 1 on dc1: a second account, svc-keycloak2, with password B, in service-accounts from the start. Both accounts work now. Keycloak hasn't changed."
    tables: {"dc1: accounts": {set: [[svc-keycloak2, B, enabled, service-accounts]]}}
    mark: {"dc1: accounts": {svc-keycloak2: ok}, office: {bob signs in to app1: ok}}
  - caption: "Step 2 on idp: Keycloak's bind settings move to svc-keycloak2 and B, and testAuthentication binds with them once."
    tables: {"idp: LDAP connection": {set: [[bindDn, "CN=svc-keycloak2,OU=Services,…"], [bindCredential, B]]}}
    mark: {"idp: LDAP connection": {bindDn: warn, bindCredential: warn}}
  - caption: "Step 3 on ws1: bob signs in to app1. Keycloak found him through svc-keycloak2. The new account carries the office."
    tables: {office: {set: [[bob signs in to app1, "works, via svc-keycloak2"]]}}
    mark: {"idp: LDAP connection": {bindDn: ok, bindCredential: ok}, office: {bob signs in to app1: ok}}
  - caption: "Step 4 on dc1: the old account is disabled. Password A no longer binds. Nothing uses it, so nobody notices."
    tables: {"dc1: accounts": {set: [[svc-keycloak, A, disabled, service-accounts]]}}
    mark: {"dc1: accounts": {svc-keycloak: {state: ok}}, office: {bob signs in to app1: ok}}
  - caption: "Outcome: at every step Keycloak held a password dc1 accepted. Compare the one-account way in iam-primer, Part 3, where sign-ins failed between two steps."
```

**Predict.** Between step 1 and step 4, two accounts can read the directory for Keycloak. Since
`iam-ops-audit`, `dc1` sends each bind to `log1`. What would that log show during the window, and why
is a short window better than a long one?

**Task 4.** Step 1, on `dc1`: make the second account with a new password, in `OU=Services` and in
`service-accounts`:

```bash on:dc1
samba-tool user create svc-keycloak2 'Svc-Keycloak-2026-b' --userou=OU=Services --description="service account (Keycloak, from Dec 2026)"
samba-tool user setexpiry svc-keycloak2 --noexpiry
samba-tool group addmembers service-accounts svc-keycloak2
```

- `samba-tool user create NAME PASSWORD --userou=OU=Services`: the new account, in the services OU.
  `Svc-Keycloak-2026-b` is the lab's test value. A real one is long and random, and kept in a secret
  store: Keycloak can read its LDAP bind credential from a vault (Keycloak Server Administration Guide).
- `--description`: who uses it and since when, as Microsoft suggests.
- `samba-tool user setexpiry NAME --noexpiry`: the same "never expires" the old account had. The office
  rotates it on purpose, not when a timer runs out and breaks every sign-in.
- `samba-tool group addmembers service-accounts svc-keycloak2`: Task 3's filter covers it at once.

Step 2, on `idp`: point Keycloak's LDAP connection at the new account, and test a bind with it:

```bash on:idp
lid=$(kcadm.sh get components -r harbor -q name=domain --fields id --format csv --noquotes)
kcadm.sh update "components/$lid" -r harbor -s 'config.bindDn=["CN=svc-keycloak2,OU=Services,DC=ad,DC=harbor,DC=test"]' -s 'config.bindCredential=["Svc-Keycloak-2026-b"]'
kcadm.sh create testLDAPConnection -r harbor -s action=testAuthentication -s connectionUrl=ldaps://dc1.ad.harbor.test -s bindDn=CN=svc-keycloak2,OU=Services,DC=ad,DC=harbor,DC=test -s bindCredential=Svc-Keycloak-2026-b -s useTruststoreSpi=always
```

- `lid=$(… --fields id --format csv --noquotes)`: the ID of the LDAP connection named `domain`, kept in
  a shell variable.
- `kcadm.sh update components/ID -s 'config.KEY=["VALUE"]'`: change those two settings and nothing else.
  `bindDn` is the DN Keycloak binds as; `bindCredential` its password.
- `kcadm.sh create testLDAPConnection … -s action=testAuthentication`: one bind to `dc1` with the given
  DN and password (Keycloak Server Administration Guide). `useTruststoreSpi=always` is the same as
  in the connection's own settings; Keycloak on `idp` was started trusting `dc1`'s certificate authority (CA).

Step 3, on `ws1`: a real sign-in, through the new account:

```bash on:ws1
pyite-sso-walk --user bob --password Bob-2026 $PYITE_WEB_ORIGIN_APP1_80/whoami 2>&1 | tail -1
```

Step 4, only once step 3 says `user: bob`. On `dc1`, disable the old account:

```bash on:dc1
samba-tool user disable svc-keycloak
```

**In the browser.** [Open the Keycloak admin console](web:idp:8080) and sign in as `admin` with
`Admin-Lab-2026` (lab-only test values). In the `harbor` realm, **User federation** → **domain** shows
the new bind DN.

### What happened

`testLDAPConnection` should print no error; an error means step 2 is wrong, and the old account is
still there. After the lab, Keycloak's connection names the new account:

```bash on:idp
/opt/keycloak/bin/kcadm.sh get components -r harbor -q name=domain 2>&1 | grep -A1 -E '"bindDn"|"editMode"|"cachePolicy"'
```

```text
    "cachePolicy" : [ "NO_CACHE" ],
    "trustEmail" : [ "true" ],
--
    "bindDn" : [ "CN=svc-keycloak2,OU=Services,DC=ad,DC=harbor,DC=test" ],
    "usernameLDAPAttribute" : [ "sAMAccountName" ],
--
    "editMode" : [ "READ_ONLY" ],
    "uuidLDAPAttribute" : [ "objectGUID" ],
```

Step 3's walk, trimmed:

```bash on:ws1
pyite-sso-walk --user bob --password Bob-2026 --show $PYITE_WEB_ORIGIN_APP1_80/whoami 2>&1 | tail -15
```

```text
   page: the sign-in form; filling it in as bob
…
 5 -> GET http://iam-ops--app1--80.localhost:8081/whoami
   <- 200 OK (10 ms)  sets mod_auth_openidc_session
final: 200 at http://iam-ops--app1--80.localhost:8081/whoami: user: bob …
--- the page:
user: bob
…
OIDC_CLAIM_preferred_username=bob
```

The old account after step 4
(`samba-tool user show svc-keycloak --attributes=userAccountControl,memberOf,pwdLastSet`):

```text
dn: CN=svc-keycloak,OU=Services,DC=ad,DC=harbor,DC=test
pwdLastSet: 134425937295266441
memberOf: CN=service-accounts,OU=Services,DC=ad,DC=harbor,DC=test
userAccountControl: 66050
```

66050 is 65536 (`DONT_EXPIRE_PASSWORD`) plus 512 (`NORMAL_ACCOUNT`) plus 2 (`ACCOUNTDISABLE`)
(Microsoft Learn, UserAccountControl flags).

<details class="deeper"><summary>Going deeper: both passwords, bound by hand from ws1</summary>

Then compare the two passwords from `ws1`. The lab's check makes binds like these:

```bash on:ws1
curl -fs -o /tmp/ca.crt http://dc1.ad.harbor.test/ca.crt
LDAPTLS_CACERT=/tmp/ca.crt ldapwhoami -x -H ldaps://dc1.ad.harbor.test -D CN=svc-keycloak,OU=Services,DC=ad,DC=harbor,DC=test -w Svc-Keycloak-2026
LDAPTLS_CACERT=/tmp/ca.crt ldapwhoami -x -H ldaps://dc1.ad.harbor.test -D CN=svc-keycloak2,OU=Services,DC=ad,DC=harbor,DC=test -w Svc-Keycloak-2026-b
```

- `curl -fs -o FILE URL`: fetch `dc1`'s CA certificate, which `dc1` publishes on its own web server.
- `LDAPTLS_CACERT=FILE`: trust that CA for this one command (ldap.conf(5): settings may come from
  environment variables that start with `LDAP`).
- `ldapwhoami -x -H URI -D DN -w PASSWORD`: a simple bind as the account's DN, then ask the server who
  you are (ldapwhoami(1)).

```bash on:ws1
LDAPTLS_CACERT=/tmp/ca.crt ldapwhoami -x -H ldaps://dc1.ad.harbor.test -D CN=svc-keycloak,OU=Services,DC=ad,DC=harbor,DC=test -w Svc-Keycloak-2026 2>&1
```

An error, not a `u:` line: the old account can't bind.

```text
ldap_bind: Invalid credentials (49)
	additional info: 80090308: LdapErr: DSID-0C0903A9, comment: AcceptSecurityContext error, data 533, v1db1
```

`data 533` is a Windows error code in hexadecimal: 0x533 is 1331, `ERROR_ACCOUNT_DISABLED` (Microsoft
Learn, System Error Codes 1300-1699).

```bash on:ws1
LDAPTLS_CACERT=/tmp/ca.crt ldapwhoami -x -H ldaps://dc1.ad.harbor.test -D CN=svc-keycloak2,OU=Services,DC=ad,DC=harbor,DC=test -w Svc-Keycloak-2026-b 2>&1
```

The new account binds:

```text
u:HARBOR\svc-keycloak2
```

</details>

Each step left the office able to sign in, and each could be undone. Steps 2 and 3 are the gates; skip
them, and step 4 is the one-account outage again.

On `log1`, Samba's authentication audit from `iam-ops-audit` shows each bind. Look for `svc-keycloak2` binds
from `idp`, 10.60.0.10, and no successful `svc-keycloak` bind after step 4:

```bash on:log1
grep -h "svc-keycloak" /var/log/office/dc1.log | grep -E "NT_STATUS_(ACCOUNT_DISABLED|LOGON_FAILURE|WRONG_PASSWORD)|data 533" | tail -2
```

```text
2026-12-24T18:31:41+00:00 dc1 samba[836]:   Auth: [LDAP,simple bind/TLS] user [HARBOR]\[svc-keycloak@ad.harbor.test] at […] with [Plaintext] status [NT_STATUS_ACCOUNT_DISABLED] workstation [DC1] remote host [ipv4:10.60.0.31:32998] mapped to [HARBOR]\[svc-keycloak]. local host [ipv4:10.60.0.11:636]
```

That refused bind came from `ws1`, 10.60.0.31, which tried the old password. Then:

```bash on:log1
grep -h "svc-keycloak2" /var/log/office/dc1.log | tail -1
```

```text
2026-12-24T18:38:27+00:00 dc1 samba[836]:   Auth: [LDAP,simple bind/TLS] user [HARBOR]\[CN=svc-keycloak2,OU=Services,DC=ad,DC=harbor,DC=test] at […] with [Plaintext] status [NT_STATUS_OK] workstation [DC1] remote host [ipv4:10.60.0.10:57796] became [HARBOR]\[svc-keycloak2] […]. local host [ipv4:10.60.0.11:636]
```

`NT_STATUS_OK` from 10.60.0.10: Keycloak now binds as `svc-keycloak2`.

For the prediction: during the window both names may bind, and the log says which one each bind used.
A failed bind by `svc-keycloak` after step 4 is a finding: something still holds the old password, and
the log names its address. Keep the window short: two valid passwords means two to lose.

```quiz
question: "In the rollover, why is the old account disabled last, and not first?"
choices:
  - text: "Until Keycloak has bound and signed someone in with the new account, the old one is the only proven way to read the directory"
    correct: true
    why: "Disabling first would cut Keycloak off before the new account is in use: the outage the rollover exists to avoid."
  - text: "Because samba-tool can't disable an account that is in a group"
    why: "samba-tool user disable works on any account; group membership doesn't matter."
  - text: "Because the new account only works once the old one is disabled"
    why: "Both accounts are valid at the same time; that overlap is what makes the switch safe."
```

## Summary

- The directory doesn't mark an account as a program's. You find them by the office's conventions, then look
  for the ones outside: the computer account, and the router's own local account.
- An inventory says where each secret is kept, because every rotation, review or incident starts from that
  list.
- Keycloak only reads, so it never needed Domain Admins. You removed it from the group, and sign-ins went on
  with no change on Keycloak's side.
- An access filter on the Linux server refuses the members of a group of service accounts, and leaves every
  person's login as it was. An account outside the group still gets in, so the group has to be complete.
- You rotated a password with a rollover: a second account, a switch, a test, and only then the disable. At
  every moment the service held a password the domain accepted.
- The computer account is the exception: SSSD renews its password by itself, 30 days by default.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Service account | an account a program uses, not a person | Accounts that programs sign in with |
| Bind account | a service account that a server uses to sign in to the directory before it searches it | Accounts that programs sign in with |
| Computer account | the account a server gets when it joins the domain, with a password of its own | Accounts that programs sign in with |
| Keytab | the file of keys with which a server proves who it is, with nobody typing a password | Accounts that programs sign in with |
| Least privilege | only the access that is needed for the assigned task | What a bind account needs |
| Domain Admins | the group whose members are "all-powerful within their domains" | Part 2 — Out of Domain Admins |
| Access filter | an LDAP test a user must match before SSSD lets them log in | Part 3 — Keep service accounts off srv1 |
| Rollover | a rotation with two accounts, so that the old password works until the new one is proven | Changing a secret without a gap |

## Verify

```bash
labctl check iam-ops-service-accounts
```

## Security lens

- **A bind password in a file.** **Threat:** someone who reads `mods-available/ldap` or Keycloak's
  settings signs in as the service. **How you'd notice:** `grep "LDAP,simple bind" /var/log/office/dc1.log`
  on `log1`: a `svc-` bind from an address that isn't its server. **Defense:** read-only rights (Task 2), no logins
  (Task 3), and a rotation you can do any day (Task 4).
- **Admin rights by habit.** **How you'd notice:** `samba-tool group listmembers "Domain Admins"` on
  `dc1`, reviewed on a schedule (AC-6). **Defense:** grant the one right a service needs, never a group.
- **Service accounts outside the group.** Task 3's filter only knows what's in `service-accounts`.
  **How you'd notice:** compare `samba-tool ou listobjects OU=Services` with
  `samba-tool group listmembers service-accounts`. **Defense:** add each new account at creation.
- **Old secrets left valid.** **Defense:** end every rollover with the disable, and check it with a
  failed `ldapwhoami` as the old account, as the lab's check does.

## Further consideration

1. Next year you rotate again. Do you make `svc-keycloak3`, or enable `svc-keycloak` with a new password
   and switch back? What does each choice do to the inventory and to the audit trail?
2. `svc-radius` and `svc-tacacs` keep their passwords in files on `radius1` and `tacacs1`. Write the
   rollover for each: which file, which restart, and what single test proves the new account works
   before you disable the old one?

## Reference

- [Introduction to Active Directory service accounts (Microsoft Learn)](https://learn.microsoft.com/en-us/entra/architecture/service-accounts-on-premises):
  no privileged groups, one account per service, `svc-` prefix, description (Concepts, Parts 1, 2)
- [Secure user-based service accounts in Active Directory (Microsoft Learn)](https://learn.microsoft.com/en-us/entra/architecture/service-accounts-user-on-premises):
  no attribute marks a service account, passwords that never expire, remove from privileged groups, deny
  interactive sign-in, coordinate password changes (Concepts, Parts 2, 3, 4)
- [Active Directory privileged accounts and groups guide (Microsoft Learn)](https://learn.microsoft.com/en-us/windows-server/identity/ad-ds/plan/security-best-practices/appendix-b--privileged-accounts-and-groups-in-active-directory):
  Domain Admins "all-powerful within their domains", local Administrators on every domain-joined
  computer, regular users read much of the directory (Concepts, Part 2)
- [Domain member: Maximum machine account password age (Microsoft Learn)](https://learn.microsoft.com/en-us/previous-versions/windows/it-pro/windows-10/security/threat-protection/security-policy-settings/domain-member-maximum-machine-account-password-age):
  members change their own password every 30 days by default (Part 1)
- [memberOf attribute (Microsoft Learn, AD schema)](https://learn.microsoft.com/en-us/windows/win32/adschema/a-memberof):
  the DNs of the groups an object belongs to (Part 3)
- [sssd-ad(5)](https://manpages.debian.org/trixie/sssd-ad/sssd-ad.5.en.html): `ad_access_filter` and
  its need for `access_provider = ad`, `ad_gpo_access_control` permissive,
  `ad_maximum_machine_account_password_age` 30 days, checked once a day (Parts 1, 3)
- [adcli(8)](https://manpages.debian.org/trixie/adcli/adcli.8.en.html): `join` sets up a keytab,
  `testjoin`, `update` keeps the previous key (Concepts, Part 1)
- [UserAccountControl property flags (Microsoft Learn)](https://learn.microsoft.com/en-us/troubleshoot/windows-server/active-directory/useraccountcontrol-manipulate-account-properties):
  `ACCOUNTDISABLE` 2, `NORMAL_ACCOUNT` 512, `DONT_EXPIRE_PASSWORD` 65536 (Part 4)
- [System Error Codes 1300-1699 (Microsoft Learn)](https://learn.microsoft.com/en-us/windows/win32/debug/system-error-codes--1300-1699-):
  `ERROR_ACCOUNT_DISABLED` 1331 (0x533) (Part 4)
- [samba-tool(8) (samba.org)](https://www.samba.org/samba/docs/current/man-html/samba-tool.8.html):
  `user list`, `user create`, `user setexpiry`, `user disable`, `ou listobjects`, `computer list`,
  `group add`, `addmembers`, `removemembers`, `listmembers` (Parts 1–4)
- [sss_cache(8)](https://manpages.debian.org/trixie/sssd-tools/sss_cache.8.en.html): `-E` (Part 3)
- [sssctl(8)](https://manpages.debian.org/trixie/sssd-tools/sssctl.8.en.html): `user-checks` (Part 3)
- [RFC 4515](https://www.rfc-editor.org/rfc/rfc4515.html): LDAP search filters, `!` for not (Part 3)
- [Keycloak Server Administration Guide (keycloak.org)](https://www.keycloak.org/docs/latest/server_admin/index.html):
  LDAP user federation, `READ_ONLY` edit mode, `bindDn` and `bindCredential`, `testLDAPConnection` with
  `testAuthentication`, the LDAP bind credential from a vault (Concepts, Part 4)
- [ldapwhoami(1)](https://manpages.debian.org/trixie/ldap-utils/ldapwhoami.1.en.html): `-x`, `-H`,
  `-D`, `-w` (Part 4)
- [ldap.conf(5)](https://manpages.debian.org/trixie/libldap-common/ldap.conf.5.en.html): settings from
  `LDAP`-prefixed environment variables, `TLS_CACERT` (Part 4)
- [NIST SP 800-53 Rev. 5 (csrc.nist.gov)](https://csrc.nist.gov/pubs/sp/800/53/r5/upd1/final): AC-6
  least privilege, IA-5 authenticator management (Concepts, Parts 2, 4, Security lens)
- [Saltzer, J. H. and Schroeder, M. D., The Protection of Information in Computer Systems, Proceedings of
  the IEEE 63(9), 1975 (web.mit.edu)](https://web.mit.edu/Saltzer/www/publications/protection/Basic.html):
  §I.A.3, least privilege and its reasons (Introduction, Concepts)
- [Group Managed Service Accounts overview (Microsoft Learn)](https://learn.microsoft.com/en-us/windows-server/identity/ad-ds/manage/group-managed-service-accounts/group-managed-service-accounts/group-managed-service-accounts-overview):
  standalone MSAs in Windows Server 2008 R2 and Windows 7, gMSAs over several servers, not before Windows
  Server 2012 (Concepts)
