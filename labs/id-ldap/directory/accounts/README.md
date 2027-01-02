# Accounts over their lifetime: password policy, lockout and leavers

## Introduction

**What this lab is about.** `ldap-primer` showed why a leaver should be one change in one place. So far,
Harbor's directory, read with the Lightweight Directory Access Protocol (LDAP), only holds accounts: nothing says how long a password lasts, how many guesses are
allowed or how someone is switched off. This lab gives every account a password policy, lets a person
change their own password, and switches a leaver off without deleting the entry.

**Where the password policy came from.** OpenLDAP's password policy overlay follows version 09 of an expired draft, as the Concepts explain. That version of the draft, dated July 17, 2005, is by Jim Sermersheim of Novell and Ludovic Poitou of Sun
Microsystems; its acknowledgement says Prasanta Behera participated in early revisions. Its overview notes
that many LDAP servers had implemented their own password policy, covering whether passwords expire,
whether failed binds lock the account and how users change their passwords. For greater security and
interoperability across different servers, it says, LDAP needs to standardize on a common password policy
model ([draft-behera-ldap-password-policy-09](https://datatracker.ietf.org/doc/html/draft-behera-ldap-password-policy-09)).

**Where this lab fits.** This is the fifth of the six labs on Harbor's directory in the `id-ldap`
module. It follows `ldap-directory-sudo` and comes before `ldap-directory-replication`, where a second
server copies the directory, policy and all.

## Before you start

- `ldap-directory-protect`: the access rules, Part 5's helpdesk rule for resetting passwords, and dave's
  temporary password from it.
- `ldap-directory-sssd`: how the System Security Services Daemon (SSSD) on `srv1` checks a password with a bind, and what its cache answers offline.
- `ldap-directory-sudo`: how a schema and an overlay are added to a running slapd, and dave's week in `ops`, which
  ended there.

## Scenario

Harbor's Lightweight Directory Access Protocol (LDAP) directory holds accounts, but nothing yet says how they live. A password lasts for ever, a
stranger may guess at bob's password all night, nobody can change their own password from a server, and
the only way to remove someone is to delete them, which loses their entry, their user number and the
trail of what they did.

Today you give the directory a password policy, the rules every account lives by. Then a week in the life
of three accounts: bob types his password wrong three times and is locked out until the helpdesk lets him
back in; dave changes the temporary password the helpdesk gave him, on `srv1`, with `passwd`; and at the
end of the week dave's contract ends, and his account is switched off, not deleted.

**Lab credentials** (lab-local test values): the administrator `cn=admin,dc=harbor,dc=test` /
`Admin-2026`, each person `<Name>-2026`, except dave: `Dave-Temp-2026` from the helpdesk, and
`Gull-Rock-2026`, the one he ends up with in Task 3.

> **What's real here.** The password policy is OpenLDAP's own `ppolicy` overlay, from Debian's `slapd`
> package, and SSSD reads its answers as it would in an office. Only time is short: nothing here waits
> 90 days for a password to expire.

## Concepts for this lab

### A password policy, as an entry

Password rules that live in the directory are checked by the server that stores the passwords, whichever
client changes one, and the failure counts are kept in the person's own entry, so every server that
binds as that person sees the same count.

OpenLDAP's `ppolicy` overlay, a plug-in that sits on a database like `syncprov` (the next lab's replication
overlay) does, checks every bind and every password change against a **policy**: an entry of object
class `pwdPolicy` ([slapo-ppolicy(5)](https://www.openldap.org/software/man.cgi?query=slapo-ppolicy&sektion=5&apropos=0&manpath=OpenLDAP+2.6-Release)).

One policy is the default for everyone (`olcPPolicyDefault`); a person can be given another with
`pwdPolicySubentry`. Each attribute below governs one defense: stopping brute-force guessing, blocking
password reuse, enforcing length, or bounding password lifetime:

| Attribute | Value here | Means (slapo-ppolicy(5)) |
|---|---|---|
| `pwdAttribute` | `userPassword` | the attribute the policy is about |
| `pwdMaxFailure` | `3` | after this many failed binds in a row, the password may not be used |
| `pwdLockout` | `TRUE` | do lock the account when `pwdMaxFailure` is reached |
| `pwdLockoutDuration` | `900` | the lock lasts 900 s, 15 minutes; 0 would mean until an administrator unlocks it |
| `pwdFailureCountInterval` | `900` | failures older than this are forgotten |
| `pwdInHistory` | `5` | the last five passwords may not be used again |
| `pwdMinLength` | `12` | a new password needs at least 12 characters |
| `pwdCheckQuality` | `1` | check new passwords where the server can; `pwdMinLength` is only checked with this on |
| `pwdMaxAge` | `7776000` | a password expires after 90 days |
| `pwdExpireWarning` | `1209600` | warn in the last 14 days |
| `pwdAllowUserChange` | `TRUE` | people may change their own password |

These attribute names aren't OpenLDAP's own invention. The administrator's guide says the overlay follows
the draft Request for Comments (RFC) titled draft-behera-ldap-password-policy-09; the draft itself is expired, but it has been
implemented in several directory servers, including slapd
([OpenLDAP 2.6 Administrator's Guide, §12.10.1](https://www.openldap.org/doc/admin26/overlays.html)).

### What the overlay keeps on each person

The overlay writes its own bookkeeping into each person's entry as operational attributes that only appear
when you ask for them ([slapo-ppolicy(5)](https://www.openldap.org/software/man.cgi?query=slapo-ppolicy&sektion=5&apropos=0&manpath=OpenLDAP+2.6-Release)). The manual page says these are not intended to be changed directly by users; the failure
and history attributes are marked as not modifiable by users.

Notice also how one attribute handles both
timed lockouts and permanent disables: a time stamp is a lock that lasts for the lockout duration, while the
reserved value 000001010000Z means permanently locked until an administrator unlocks it:

| Attribute | Means |
|---|---|
| `pwdFailureTime` | the time of each failed bind in a row; a successful bind clears them |
| `pwdAccountLockedTime` | when the account was locked. The value `000001010000Z` means locked for good, until an administrator unlocks it |
| `pwdChangedTime` | when the password was last changed; expiry counts from it |
| `pwdHistory` | the hashes of earlier passwords, for `pwdInHistory` |

Unlocking an account is deleting `pwdAccountLockedTime`. Disabling one is setting it to
`000001010000Z`. Both are ordinary changes to one attribute, so the access rules decide who may make them.

### Disable, then delete

A leaver's entry holds more than a password: a `uidNumber` that owns files on every server, group
memberships, and the trail in the logs. Deleting it at once frees the number for the next joiner, who
then owns the leaver's files (`ldap-directory-tree`, Part 4, showed the same with group names). So an
office disables first: the entry stays, nobody can sign in with it, and it is deleted later, after the
files and the audit are dealt with.

## Part 1 — A policy for every account

### The idea

The overlay needs two things: its code loaded and put on the database, as for `syncprov`, and a policy
entry to read. The policy is data, so it goes into the tree like any entry, in a new branch,
`ou=policies`. `olcPPolicyDefault` on the overlay names it.

```show
title: "slapd gets a password policy"
text: "Step through loading the ppolicy overlay on ldap1 and adding the default policy."
simplifies: "The policy has more attributes than the three shown."
scene:
  type: tree
  layout: outline
  from: "ldap-directory-accounts, OpenLDAP 2.6.10 on ldap1: olcOverlay=ppolicy and cn=default,ou=policies"
  nodes:
    - {id: config, label: "cn=config"}
    - {id: mdb, label: "olcDatabase={1}mdb", parent: config}
    - {id: ov, label: "olcOverlay=ppolicy", parent: mdb, hidden: true}
    - {id: top, label: "dc=harbor,dc=test"}
    - {id: pol, label: "ou=policies", parent: top, hidden: true}
    - {id: def, label: "cn=default", parent: pol, hidden: true}
simulate:
  - caption: "olcModuleLoad: ppolicy loads the overlay's code. No schema file is added: the pwdPolicy class works once the module is loaded."
    mark: {config: {text: "module ppolicy", tone: info}}
  - caption: "The overlay entry under the database turns it on there, with olcPPolicyDefault naming the policy for everyone."
    add: [ov]
    mark: {ov: {text: added, tone: ok}}
  - caption: "On ws1, the administrator adds ou=policies and the policy entry cn=default: 3 failures lock for 15 minutes, 5 passwords in the history."
    add: [pol, def]
    mark: {def: {text: "policy", tone: ok}}
  - caption: "Outcome: from the next bind on, every bind and every password change on ldap1 is checked against cn=default."
```

**Predict.** The overlay is on, and `olcPPolicyDefault` names `cn=default,ou=policies,dc=harbor,dc=test`.
If that entry didn't exist, what would the overlay enforce?

**Task 1.** On `ldap1`, load the module and put the overlay on the database. Then on `ws1`, add the
policy:

`olcModuleLoad` adds the module to the list `cn=module{0}` already has (syncprov joins it in the next
lab). The overlay entry's classes are `olcOverlayConfig` and the overlay's own `olcPPolicyConfig`
([slapo-ppolicy(5)](https://www.openldap.org/software/man.cgi?query=slapo-ppolicy&sektion=5&apropos=0&manpath=OpenLDAP+2.6-Release)):

```bash on:ldap1
ldapmodify -Q -Y EXTERNAL -H ldapi:/// <<'LDIF'
dn: cn=module{0},cn=config
changetype: modify
add: olcModuleLoad
olcModuleLoad: ppolicy
LDIF
ldapadd -Q -Y EXTERNAL -H ldapi:/// <<'LDIF'
dn: olcOverlay=ppolicy,olcDatabase={1}mdb,cn=config
objectClass: olcOverlayConfig
objectClass: olcPPolicyConfig
olcOverlay: ppolicy
olcPPolicyDefault: cn=default,ou=policies,dc=harbor,dc=test
LDIF
ldapsearch -Q -LLL -Y EXTERNAL -H ldapi:/// -b 'olcDatabase={1}mdb,cn=config' -s one dn
```

On `ws1`, the branch and the policy. `pwdPolicy` is an auxiliary class, so the entry needs a structural
one too, which allows the `cn` that names it. slapo-ppolicy(5) suggests `namedPolicy`, but this slapd
doesn't know that class: an entry with it stops with `Invalid syntax (21)`, the answer for an unknown
object class you met in `ldap-directory-sudo`. `device`, from the core schema (Request for Comments (RFC) 4519), is structural
and requires `cn`, so it does the job:

```bash on:ws1
ldapadd -x -ZZ -H ldap://ldap1.harbor.test -D cn=admin,dc=harbor,dc=test -W <<'LDIF'
dn: ou=policies,dc=harbor,dc=test
objectClass: organizationalUnit
ou: policies

dn: cn=default,ou=policies,dc=harbor,dc=test
objectClass: device
objectClass: pwdPolicy
cn: default
pwdAttribute: userPassword
pwdMaxFailure: 3
pwdLockout: TRUE
pwdLockoutDuration: 900
pwdFailureCountInterval: 900
pwdInHistory: 5
pwdMinLength: 12
pwdCheckQuality: 1
pwdMaxAge: 7776000
pwdExpireWarning: 1209600
pwdAllowUserChange: TRUE
LDIF
```

### What happened

On `ldap1`, the module, the overlay, and the database's overlays now:

```text
modifying entry "cn=module{0},cn=config"

adding new entry "olcOverlay=ppolicy,olcDatabase={1}mdb,cn=config"

dn: olcOverlay={0}dynlist,olcDatabase={1}mdb,cn=config

dn: olcOverlay={1}refint,olcDatabase={1}mdb,cn=config

dn: olcOverlay={2}ppolicy,olcDatabase={1}mdb,cn=config
```

On `ws1`:

```text
adding new entry "ou=policies,dc=harbor,dc=test"

adding new entry "cn=default,ou=policies,dc=harbor,dc=test"
```

- slapd numbered the overlay `{2}`, after `dynlist` and `refint` from `ldap-directory-sudo`. Overlays
  on a database run in that order.
- Between the overlay and the policy entry, every bind made slapd log this on `ldap1`
  (`journalctl -u slapd | grep ppolicy_get`), which answers the Predict:

```text
ppolicy_get: policy subentry cn=default,ou=policies,dc=harbor,dc=test missing or invalid at 'pwdPolicySubentry', no policy will be applied!
```

  An overlay that names a missing policy enforces nothing, and says so only in the log.

```quiz
question: "pwdMaxFailure is 3 and pwdLockout is TRUE. bob types a wrong password twice, then the right one. What happens?"
choices:
  - text: "He is locked out: three binds, two of them wrong"
    why: "pwdMaxFailure counts failures in a row; the right password ends the run."
  - text: "He signs in, and the two failures are cleared"
    correct: true
    why: "A successful bind clears pwdFailureTime (slapo-ppolicy(5))."
  - text: "He signs in, but one more wrong password locks him"
    why: "The count starts again after the successful bind."
```

## Part 2 — Three wrong passwords, and the helpdesk

### The idea

Without a lockout, anyone who can reach port 389 may try passwords for bob all night. With
`pwdMaxFailure: 3`, the third wrong one locks the account: slapd puts the time in
`pwdAccountLockedTime` and refuses every bind, the right password included, until the lock ends or
someone removes it.

The refusal is the same `Invalid credentials (49)` as a wrong password, by default.
The manual page offers an option to report the lock to the client, and warns that doing so "provides useful
information to an attacker" ([slapo-ppolicy(5)](https://www.openldap.org/software/man.cgi?query=slapo-ppolicy&sektion=5&apropos=0&manpath=OpenLDAP+2.6-Release)). The trade-off is that a locked person sees only a generic
failure, and the helpdesk has to look at pwdAccountLockedTime to know why.

Removing it is the helpdesk's job, so the helpdesk needs `write` on `pwdAccountLockedTime` in
`ou=people`, and nothing else new. One rule does it, in front of the general rule for `ou=people`.

```show
title: "bob locks himself out"
text: "Step through bob's three wrong passwords, the right one refused, and carol unlocking him."
simplifies: "The binds go over StartTLS; the TLS messages are left out."
scene:
  type: ladder
  from: "ldap-directory-accounts, OpenLDAP 2.6.10 ppolicy: ldapwhoami as bob, ldapmodify as carol, from ws1"
  parties: [{ws1: "ws1"}, {ldap1: "ldap1 (ppolicy)"}]
simulate:
  - caption: "bob binds with a wrong password. ppolicy records the time in pwdFailureTime: one failure."
    send: [{from: ws1, to: ldap1, label: "bind uid=bob, wrong"}, {from: ldap1, to: ws1, label: "invalidCredentials (49)"}]
    mark: {ldap1: "1 failure"}
  - caption: "Twice more. At the third failure, pwdMaxFailure is reached: ppolicy writes pwdAccountLockedTime."
    send: [{from: ws1, to: ldap1, label: "bind ×2, wrong"}, {from: ldap1, to: ws1, label: "49, 49"}]
    mark: {ldap1: {text: "locked", tone: bad}}
  - caption: "bob types the right password. slapd refuses it with the same 49: a locked account answers like a wrong password."
    send: [{from: ws1, to: ldap1, label: "bind uid=bob, Bob-2026"}, {from: ldap1, to: ws1, label: "invalidCredentials (49)"}]
  - caption: "carol, on the helpdesk, deletes pwdAccountLockedTime from bob's entry. The new rule gives her write on that one attribute."
    send: [{from: ws1, to: ldap1, label: "delete bob's pwdAccountLockedTime"}, {from: ldap1, to: ws1, label: "success (0)"}]
    mark: {ldap1: {text: "unlocked", tone: ok}}
  - caption: "bob binds with the right password: success, and his failures are cleared."
    send: [{from: ws1, to: ldap1, label: "bind uid=bob, Bob-2026"}, {from: ldap1, to: ws1, label: "success (0)"}]
```

**Predict.** After bob's third wrong password, will the right one work?

**Task 2.** On `ws1`, bind as bob three times with a wrong password, then once with the right one, and
read his entry as the administrator. On `ldap1`, give the helpdesk its rule. Then, as carol, find every
locked account and unlock bob:

Three wrong passwords, then the right one. `ldapwhoami` binds and prints who the server thinks you are:

```bash on:ws1
for p in Wrong-1 Wrong-2 Wrong-3 Bob-2026; do
  ldapwhoami -x -ZZ -H ldap://ldap1.harbor.test -D uid=bob,ou=people,dc=harbor,dc=test -w $p
done
ldapsearch -LLL -x -ZZ -H ldap://ldap1.harbor.test -D cn=admin,dc=harbor,dc=test -W \
  -b uid=bob,ou=people,dc=harbor,dc=test -s base pwdAccountLockedTime pwdFailureTime
```

Now the helpdesk's rule, inserted as `{3}`, in front of the rule for everything in `ou=people`, so it
is the first to match `pwdAccountLockedTime` there. The `sssd` account may read it too, for the check on
`srv1` in Part 4:

```bash on:ldap1
ldapmodify -Q -Y EXTERNAL -H ldapi:/// <<'LDIF'
dn: olcDatabase={1}mdb,cn=config
changetype: modify
add: olcAccess
olcAccess: {3}to dn.subtree="ou=people,dc=harbor,dc=test" attrs=pwdAccountLockedTime by set="[cn=helpdesk,ou=groups,dc=harbor,dc=test]/memberUid & user/uid" write by dn.exact="cn=sssd,ou=services,dc=harbor,dc=test" read by * none
LDIF
```

carol looks for every locked account with a presence filter, then unlocks bob, and bob tries again:

```bash on:ws1
ldapsearch -LLL -x -ZZ -H ldap://ldap1.harbor.test -D uid=carol,ou=people,dc=harbor,dc=test -w Carol-2026 \
  -b ou=people,dc=harbor,dc=test '(pwdAccountLockedTime=*)' uid pwdAccountLockedTime
ldapmodify -x -ZZ -H ldap://ldap1.harbor.test -D uid=carol,ou=people,dc=harbor,dc=test -w Carol-2026 <<'LDIF'
dn: uid=bob,ou=people,dc=harbor,dc=test
changetype: modify
delete: pwdAccountLockedTime
LDIF
ldapwhoami -x -ZZ -H ldap://ldap1.harbor.test -D uid=bob,ou=people,dc=harbor,dc=test -w Bob-2026
```

### What happened

bob's four binds, and what ppolicy wrote in his entry (your times differ):

```text
ldap_bind: Invalid credentials (49)
ldap_bind: Invalid credentials (49)
ldap_bind: Invalid credentials (49)
ldap_bind: Invalid credentials (49)
dn: uid=bob,ou=people,dc=harbor,dc=test
pwdFailureTime: 20261226020355.071188Z
pwdFailureTime: 20261226020355.244339Z
pwdFailureTime: 20261226020355.423677Z
pwdAccountLockedTime: 20261226020355Z
```

The rule on `ldap1`:

```text
modifying entry "olcDatabase={1}mdb,cn=config"
```

carol's search for locked accounts, the unlock, and bob's next bind:

```text
dn: uid=bob,ou=people,dc=harbor,dc=test
uid: bob
pwdAccountLockedTime: 20261226020355Z

modifying entry "uid=bob,ou=people,dc=harbor,dc=test"

dn:uid=bob,ou=people,dc=harbor,dc=test
```

- The fourth bind, with the right password, got the same `Invalid credentials (49)` as the three wrong
  ones.
- `pwdFailureTime` holds one value per failure; at the third, `pwdAccountLockedTime` was set to the
  same second. With `pwdLockoutDuration: 900`, the lock would have ended by itself 15 minutes later.
- carol could search on `pwdAccountLockedTime` and delete it: the new rule `{3}` gives the helpdesk
  write on that attribute in `ou=people`, and nothing else new.
- bob's next bind succeeds, and ppolicy clears his `pwdFailureTime` with it.

slapd's log on `ldap1` shows the change, on carol's connection (`-o cat` leaves out the date and host
at the start of each line):

```bash on:ldap1
journalctl -u slapd --since '-1 min' --no-pager -o cat | grep ' MOD '
```

```text
conn=1134 op=2 MOD dn="uid=bob,ou=people,dc=harbor,dc=test"
conn=1134 op=2 MOD attr=pwdAccountLockedTime
```

```quiz
question: "Why does slapd answer a locked account's right password with Invalid credentials (49), and not with a message that says locked?"
choices:
  - text: "It is a bug in OpenLDAP"
    why: "It is on purpose: the answer to a guess should give nothing away."
  - text: "So that someone guessing passwords can't tell a locked account, or the right password, from a wrong one"
    correct: true
    why: "A distinct answer would confirm the password. The person who is locked out asks the helpdesk; the helpdesk reads pwdAccountLockedTime."
  - text: "Because the account was deleted"
    why: "The entry is still there; only pwdAccountLockedTime was added."
```

## Part 3 — Changing your own password

### The idea

dave signs in with the temporary password the helpdesk gave him in `ldap-directory-protect`, and picks his
own. He does it where people do, on a server, with `passwd`. Why do two different layers check his new
password?

Running pam_pwquality on srv1 catches obvious mistakes—like putting his own username in the
password—immediately before anything crosses the network, while ppolicy on ldap1 is the central
authority that holds pwdHistory and enforces the directory's rules even if someone bypasses passwd
and calls ldappasswd directly:

| Where | Who checks | What |
|---|---|---|
| `srv1` | `pam_pwquality`, first in the password stack of PAM (Pluggable Authentication Modules) (`/etc/pam.d/common-password`) | the new password's quality on the server, before anything is sent: for example that it doesn't contain the user's name (pam_pwquality(8)) |
| `ldap1` | `ppolicy`, on the Password Modify operation SSSD sends | the policy in `cn=default`: at least 12 characters, not one of the last 5 |

`passwd` runs the `password` lines of `/etc/pam.d/common-password` in order. On `srv1` they are:

```text
password	requisite			pam_pwquality.so retry=3
password	[success=2 default=ignore]	pam_unix.so obscure use_authtok try_first_pass yescrypt
password	sufficient			pam_sss.so use_authtok
password	requisite			pam_deny.so
password	required			pam_permit.so
```

- `pam_pwquality` asks for the new password, checks it, and asks again up to `retry=3` times. A
  `requisite` module that fails ends the change there.
- `pam_unix` changes passwords in `/etc/shadow`. dave isn't in `/etc/passwd`, so it fails, and
  `default=ignore` lets the stack go on.
- `pam_sss` hands the change to SSSD. `use_authtok` means it doesn't ask for the new password itself: it
  takes the one the module above it asked for ([pam_sss(8)](https://manpages.debian.org/trixie/libpam-sss/pam_sss.8.en.html)). `sufficient`: if SSSD says yes, the change is
  done.

`pam_sss` asks only for the current password. So the new one comes from `pam_pwquality`, and without it
nothing would ask: SSSD would get an empty new password and answer `System error`. PYITE's image turns `pam_pwquality`
on for that reason.

SSSD sends the change to the directory with the Password Modify operation, bound as dave with his old
password (`ldap_pwmodify_mode = exop`, the default, [sssd-ldap(5)](https://manpages.debian.org/trixie/sssd-ldap/sssd-ldap.5.en.html); RFC 3062). If `ldap1` refuses, SSSD
passes the server's reason on to `passwd`.

```show
title: "dave runs passwd on srv1"
text: "Step through a password change from passwd, through PAM and SSSD, to ppolicy on ldap1."
simplifies: "SSSD's StartTLS and bind are drawn as one message."
scene:
  type: ladder
  from: "ldap-directory-accounts, SSSD 2.10.1 and OpenLDAP 2.6.10 ppolicy: passwd as dave on srv1"
  parties: [{passwd: "passwd + PAM (srv1)"}, {sssd: "SSSD (srv1)"}, {ldap1: "ldap1 (ppolicy)"}]
simulate:
  - caption: "pam_sss asks for dave's current password; SSSD checks it with a bind as dave."
    send: [{from: passwd, to: sssd, label: "check old password"}, {from: sssd, to: ldap1, label: "bind uid=dave"}]
  - caption: "pam_pwquality asks for the new password twice and checks it on srv1; a weak one goes no further."
    mark: {passwd: "pwquality"}
  - caption: "pam_sss takes the new password from pam_pwquality (use_authtok) and hands the old and the new to SSSD."
    send: [{from: passwd, to: sssd, label: "chauthtok dave: old, new"}]
  - caption: "SSSD binds to ldap1 as dave with the old password, then sends Password Modify with the old and the new."
    send: [{from: sssd, to: ldap1, label: "bind uid=dave; Password Modify"}]
  - caption: "ppolicy checks the new password against cn=default: long enough, not in pwdHistory. It stores the hash, keeps the old one in pwdHistory and sets pwdChangedTime."
    send: [{from: ldap1, to: sssd, label: "success (0)"}]
    mark: {ldap1: "pwdHistory + 1"}
  - caption: "SSSD tells PAM yes, and passwd reports success. A refusal from ldap1 comes back as the server's message."
    send: [{from: sssd, to: passwd, label: "PAM_SUCCESS"}]
```

**Predict.** dave picks `Dave-New-2026`: 13 characters, never used. Will it be accepted?

**Task 3.** On `srv1`, as dave, change his password: try `Dave-New-2026`, then `Harbor-Tide-2026`,
then `Gull-Rock-2026`. Then try to go back to `Harbor-Tide-2026`, and to a 10-character password. On
`ws1`, read what the changes left in his entry.

Sign in to `srv1` as dave and run `passwd`: it asks for the current password, then the new one twice.
As root, `runuser -u dave -- passwd` runs it as dave, and `printf` types the answers, one per line. The
first gives `Dave-New-2026` three times, once for each try `retry=3` allows; `echo "exit $?"` prints
the exit status of each:

```bash on:srv1
printf 'Dave-Temp-2026\nDave-New-2026\nDave-New-2026\nDave-New-2026\n' | runuser -u dave -- passwd; echo "exit $?"
printf 'Dave-Temp-2026\nHarbor-Tide-2026\nHarbor-Tide-2026\n' | runuser -u dave -- passwd; echo "exit $?"
printf 'Harbor-Tide-2026\nGull-Rock-2026\nGull-Rock-2026\n' | runuser -u dave -- passwd; echo "exit $?"
printf 'Gull-Rock-2026\nHarbor-Tide-2026\nHarbor-Tide-2026\n' | runuser -u dave -- passwd; echo "exit $?"
printf 'Gull-Rock-2026\nTq7-Rx2-Lm\nTq7-Rx2-Lm\n' | runuser -u dave -- passwd; echo "exit $?"
```

On `ws1`, his password now, and what the changes wrote:

```bash on:ws1
ldapwhoami -x -ZZ -H ldap://ldap1.harbor.test -D uid=dave,ou=people,dc=harbor,dc=test -w Gull-Rock-2026
ldapsearch -LLL -x -ZZ -H ldap://ldap1.harbor.test -D cn=admin,dc=harbor,dc=test -W \
  -b uid=dave,ou=people,dc=harbor,dc=test -s base modifiersName pwdChangedTime pwdHistory
```

### What happened

The five tries on `srv1`. The prompts and the answers to them run together on one line, because
`printf` types the answers, not a person:

```text
Current Password: New password: BAD PASSWORD: The password contains the user name in some form
New password: BAD PASSWORD: The password contains the user name in some form
New password: BAD PASSWORD: The password contains the user name in some form
passwd: Have exhausted maximum number of retries for service
passwd: password unchanged
exit 10
Current Password: New password: Retype new password: passwd: password updated successfully
exit 0
Current Password: New password: Retype new password: passwd: password updated successfully
exit 0
Current Password: New password: Retype new password: passwd: Authentication token is no longer valid; new one required
passwd: password unchanged
Password change failed. Server message: Password is in history of old passwords
exit 10
Current Password: New password: Retype new password: passwd: Authentication token is no longer valid; new one required
passwd: password unchanged
Password change failed. Server message: Password fails quality checking policy
exit 10
```

- `Dave-New-2026` never left `srv1`: `pam_pwquality` refused it three times, because it contains `dave`
  (`usercheck`, on by default, [pwquality.conf(5)](https://manpages.debian.org/trixie/libpwquality-common/pwquality.conf.5.en.html)), and after the third `passwd` gave up.
- `Harbor-Tide-2026`, then `Gull-Rock-2026`, passed `pam_pwquality` and `ppolicy`.
- Going back to `Harbor-Tide-2026` passed `pam_pwquality`, which knows nothing of dave's old passwords,
  and `ldap1` refused it: it is in `pwdHistory`. `Server message:` is SSSD passing on slapd's reason.
- `Tq7-Rx2-Lm` has 10 characters, enough for `pam_pwquality` (`minlen = 8`, its default) but fewer than
  `pwdMinLength: 12`: `ldap1` refused it for quality. The password stays `Gull-Rock-2026`.

dave's password, and his entry (your times and hashes differ):

```text
dn:uid=dave,ou=people,dc=harbor,dc=test
dn: uid=dave,ou=people,dc=harbor,dc=test
pwdHistory: 20261226091146Z#1.3.6.1.4.1.1466.115.121.1.40#38#{SSHA}2z4F/libml4
 9EFUFLRB7Yd2mN5hvW8bs
pwdHistory: 20261226091149Z#1.3.6.1.4.1.1466.115.121.1.40#38#{SSHA}nvJxvPb4t8x
 HEqrtMpY+zk1uoebUlyEQ
pwdChangedTime: 20261226091149Z
modifiersName: uid=dave,ou=people,dc=harbor,dc=test
```

- Each `pwdHistory` value is one old password: the time it was replaced, the syntax of the attribute
  (`1.3.6.1.4.1.1466.115.121.1.40` is Octet String), the length of the value, and the old hash itself
  ([slapo-ppolicy(5)](https://www.openldap.org/software/man.cgi?query=slapo-ppolicy&sektion=5&apropos=0&manpath=OpenLDAP+2.6-Release)). The server keeps hashes, never the passwords.
- `pwdChangedTime` is the time of the second change. `modifiersName` is dave: SSSD bound as him, so he
  made the change himself, not the helpdesk.

slapd's log on `ldap1` shows what SSSD sent: the Password Modify operation by its number,
`1.3.6.1.4.1.4203.1.11.1` ([RFC 3062](https://www.rfc-editor.org/rfc/rfc3062.html)), for dave, with the old and the new password (`old new`), and the
reason for each refusal:

```bash on:ldap1
journalctl -u slapd --since '-2 min' --no-pager -o cat | grep -E 'EXT oid=1.3.6.1.4.1.4203.1.11.1|PASSMOD|RESULT oid=.*err=[^0]'
```

```text
conn=1135 op=3 EXT oid=1.3.6.1.4.1.4203.1.11.1
conn=1135 op=3 PASSMOD id="uid=dave,ou=people,dc=harbor,dc=test" old new
conn=1137 op=3 EXT oid=1.3.6.1.4.1.4203.1.11.1
conn=1137 op=3 PASSMOD id="uid=dave,ou=people,dc=harbor,dc=test" old new
conn=1139 op=3 EXT oid=1.3.6.1.4.1.4203.1.11.1
conn=1139 op=3 PASSMOD id="uid=dave,ou=people,dc=harbor,dc=test" old new
conn=1139 op=3 RESULT oid= err=19 qtime=0.000008 etime=0.000114 text=Password is in history of old passwords
conn=1141 op=3 EXT oid=1.3.6.1.4.1.4203.1.11.1
conn=1141 op=3 PASSMOD id="uid=dave,ou=people,dc=harbor,dc=test" old new
conn=1141 op=3 RESULT oid= err=19 qtime=0.000013 etime=0.000189 text=Password fails quality checking policy
```

Four operations, not five: the first try never reached `ldap1`. `err=19` is `Constraint violation`.
The same change works from any machine with the OpenLDAP clients: `ldappasswd` sends this operation,
bound as dave, with `-a` for the old password and `-s` for the new one ([ldappasswd(1)](https://www.openldap.org/software/man.cgi?query=ldappasswd&sektion=1&apropos=0&manpath=OpenLDAP+2.6-Release)).

```quiz
question: "passwd on srv1 refused Dave-New-2026, and ldap1 never saw it. Why?"
choices:
  - text: "pam_pwquality on srv1 checks the new password first, and it contains the user's name"
    correct: true
    why: "pwquality asks for the new password and checks it; only a password it accepts goes on to pam_sss and SSSD."
  - text: "ppolicy refused it for being shorter than 12 characters"
    why: "It has 13, and it never reached ldap1: slapd's log shows four Password Modify operations for five tries."
  - text: "SSSD keeps a copy of the policy and checked it locally"
    why: "SSSD keeps no copy of the policy; it passes on what the server answers."
```

```quiz
question: "On a server whose password stack has pam_sss use_authtok but no module above it that asks for the new password, what happens when a directory user runs passwd?"
choices:
  - text: "pam_sss asks for the new password itself"
    why: "use_authtok tells pam_sss not to ask, and to take the password a module above it asked for."
  - text: "SSSD gets no new password, and the change fails with System error"
    correct: true
    why: "SSSD checks the old password with a bind, then has no new password to send."
  - text: "pam_unix changes the password in /etc/shadow instead"
    why: "pam_unix only knows users in /etc/passwd; directory users aren't there."
```

## Part 4 — A leaver: switched off, not deleted

### The idea

dave's contract ended today. His entry stays: his `uidNumber` owns files, and the logs name him. He is
disabled with the value the policy reserves for it, `pwdAccountLockedTime: 000001010000Z`, locked until
someone removes it. Every bind as dave now fails on `ldap1`.

The servers need to know too. A bind isn't the only way in: a Secure Shell (SSH) key never sends a
password to ldap1, so PAM's authentication step never triggers a bind, and a password checked against
SSSD's cache while the directory is unreachable never asks `ldap1` either.

That is why PAM's account step
matters even when authentication succeeded: `srv1` gets an access rule that reads the lock itself:
`access_provider = ldap` with `ldap_access_order = ppolicy` refuses a person whose `pwdAccountLockedTime`
is `000001010000Z` or a time in the past ([sssd-ldap(5)](https://manpages.debian.org/trixie/sssd-ldap/sssd-ldap.5.en.html)).

`ldap_pwdlockout_dn` names the policy entry;
without it, this check refuses everyone (sssd-ldap(5)).

```show
title: "dave is switched off"
text: "Step through disabling dave in the directory and the two checks that refuse him on srv1."
simplifies: "Only the steps that decide are drawn."
scene:
  type: table
  from: "ldap-directory-accounts, OpenLDAP 2.6.10 ppolicy and SSSD 2.10.1 on srv1"
tables:
  "dave signs in to srv1":
    columns: [check, before, after]
    rows:
      - [bind on ldap1, success, ""]
      - [srv1 access rule, "(none)", ""]
simulate:
  - caption: "The administrator adds pwdAccountLockedTime: 000001010000Z to dave's entry. Nothing else in it changes."
  - caption: "SSSD binds as dave to check his password: ppolicy refuses the bind with 49."
    tables: {"dave signs in to srv1": {set: [[bind on ldap1, success, "invalidCredentials (49)"]]}}
    mark: {"dave signs in to srv1": {bind on ldap1: bad}}
  - caption: "srv1's access rule, ldap_access_order = ppolicy, reads the lock from dave's entry and refuses him too, also for logins that never bind."
    tables: {"dave signs in to srv1": {set: [[srv1 access rule, "(none)", "denied: locked"]]}}
    mark: {"dave signs in to srv1": {srv1 access rule: bad}}
  - caption: "Outcome: dave is refused, his entry, number and history stay, and deleting him later is one ldapdelete."
```

**Predict.** With the lock set but `srv1` unchanged, which of dave's ways in still work?

**Task 4.** On `ws1`, disable dave. On `srv1`, add the access rule and restart SSSD, then check dave and
alice the way a login would:

On `ws1`, the lock that only an administrator removes. `pwdAccountLockedTime` holds one value, so
`replace:` is the safe change: `add:` would fail with `Constraint violation (19)` if dave were already
locked by wrong passwords, because the attribute "cannot have multiple values":

```bash on:ws1
ldapmodify -x -ZZ -H ldap://ldap1.harbor.test -D cn=admin,dc=harbor,dc=test -W <<'LDIF'
dn: uid=dave,ou=people,dc=harbor,dc=test
changetype: modify
replace: pwdAccountLockedTime
pwdAccountLockedTime: 000001010000Z
LDIF
ldapwhoami -x -ZZ -H ldap://ldap1.harbor.test -D uid=dave,ou=people,dc=harbor,dc=test -w Gull-Rock-2026
```

On `srv1`, three lines in the `[domain/harbor]` section of `/etc/sssd/sssd.conf`, which is the last
section, so they can go at the end:

- `access_provider = ldap` lets the LDAP provider decide who may log in, instead of letting everyone
  in (`permit`, the default, [sssd.conf(5)](https://manpages.debian.org/trixie/sssd-common/sssd.conf.5.en.html)).
- `ldap_access_order = ppolicy` makes the decision on the lock; the default, `filter`, would need an
  `ldap_access_filter` ([sssd-ldap(5)](https://manpages.debian.org/trixie/sssd-ldap/sssd-ldap.5.en.html)).
- `ldap_pwdlockout_dn` names the policy entry SSSD reads to see that locking is on.

`sssctl user-checks` runs PAM's account step for a service, as a login would, without a password
([sssctl(8)](https://manpages.debian.org/trixie/sssd-tools/sssctl.8.en.html)):

```bash on:srv1
sssctl user-checks dave -s sshd -a acct 2>&1 | grep pam_acct_mgmt
printf '%s\n' 'access_provider = ldap' 'ldap_access_order = ppolicy' \
  'ldap_pwdlockout_dn = cn=default,ou=policies,dc=harbor,dc=test' >> /etc/sssd/sssd.conf
systemctl restart sssd
sssctl user-checks dave -s sshd -a acct
sssctl user-checks alice -s sshd -a acct
```

### What happened

dave's lock, and his bind with his own password:

```text
ldap_bind: Invalid credentials (49)
modifying entry "uid=dave,ou=people,dc=harbor,dc=test"
```

On `srv1`, the first `sssctl`, before the access rule: the account step still lets dave in:

```text
pam_acct_mgmt: Success
testing pam_acct_mgmt
```

After the three lines and the restart, dave, then the first line of alice's (the rest of hers is like
dave's):

```text
pam_acct_mgmt: Permission denied

PAM Environment:
 - no env -
user: dave
action: acct
service: sshd

SSSD nss user lookup result:
 - user name: dave
 - user id: 10004
 - group id: 20004
 - gecos: Dave Lin
 - home directory: /home/dave
 - shell: /bin/bash

SSSD InfoPipe user lookup result:
 - name: dave
 - uidNumber: 10004
 - gidNumber: 20004
 - gecos: Dave Lin
 - homeDirectory: /home/dave
 - loginShell: /bin/bash

testing pam_acct_mgmt
```

```text
pam_acct_mgmt: Success
```

And `srv1`'s log (`journalctl -o cat | grep dave`):

```text
pam_sss(sshd:account): Access denied for user dave: 6 (Permission denied)
```

- The lock alone stops every bind as dave: `Invalid credentials (49)`, as for bob in Part 2.
- Before the rule, SSSD's account step said `Success` for dave: without `access_provider = ldap`, it
  lets everyone through the account step (`permit`), and only the bind would have stopped him.
- After it, dave's account step says `Permission denied`, and alice's still `Success`: SSSD read dave's
  `pwdAccountLockedTime` and refused him. sshd runs PAM's account step for every way of signing in,
  an SSH key included, when `UsePAM` is on ([sshd_config(5)](https://manpages.debian.org/trixie/openssh-server/sshd_config.5.en.html)). It is on here: the `sshd-session` lines
  with `pam_sss(sshd:account)` in `ldap-directory-sssd`, Part 3, came from sshd itself. So this holds
  for logins that never send a password to `ldap1`.
- dave's entry is still there, with `uidNumber: 10004`, so his files keep their owner.

```quiz
question: "Why switch dave off with pwdAccountLockedTime instead of deleting his entry today?"
choices:
  - text: "Deleting needs the replication account"
    why: "The administrator may delete any entry."
  - text: "His entry keeps his uidNumber and his history; deleted, the number could go to a joiner who would then own his files"
    correct: true
    why: "Disable first, delete once his files and the audit are dealt with."
  - text: "A deleted entry can't be searched for, so the helpdesk can't unlock it"
    why: "Nobody should unlock a leaver; the point is that his entry stays as a record."
```

## Summary

- You gave every account a password policy, kept as an entry in the directory and enforced by the server that stores the passwords, whichever client changes one.
- An overlay that names a policy entry that doesn't exist enforces nothing, and says so only in slapd's log.
- Three wrong binds in a row locked bob out, and slapd then refused even the right password with the same answer as a wrong one, which by default doesn't tell an attacker about the lock.
- Unlocking an account is deleting one attribute, so one access rule was enough to let the helpdesk do it and nothing more.
- dave changed his own password on a server: the server's quality check refused the one with his name in it, and the directory refused a reused one and a short one.
- You disabled dave instead of deleting him, so his user number still owns his files and can't pass to the next joiner.
- The lock stops every bind, but a sign-in with a key or a cached password never binds, so the server also needs the access rule that reads the lock.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Password policy | an entry that holds the rules for passwords, checked at every bind and every password change | A password policy, as an entry |
| Lockout | refusing an account's password after a set number of failed binds in a row, for a set time | A password policy, as an entry |
| Password history | the hashes of earlier passwords, kept so that they can't be used again | What the overlay keeps on each person |
| Permanent lock | a reserved value in the lock attribute that holds until an administrator removes it | What the overlay keeps on each person |
| Disable | keeping a leaver's entry while nobody can sign in with it, before deleting it later | Disable, then delete |
| Password quality check | the test the server runs on a new password before anything is sent to the directory | Part 3 — Changing your own password |
| Password Modify | the LDAP operation SSSD sends to change a password, bound as the person with the old one | Part 3 — Changing your own password |
| Account step | PAM's check of whether a person may sign in, run for every way of signing in | Part 4 — A leaver: switched off, not deleted |

## Verify

```console
labctl check ldap-directory-accounts
```

## Security lens

- **Lockout stops guessing, and can be used against you.** Three wrong binds lock anyone, so whoever can
  reach port 389 can lock bob out on purpose. The lock lasting 15 minutes, not for ever, keeps that a
  nuisance; a directory reachable only from the office's own networks keeps it rare.
- **The default policy covers service accounts too.** `cn=sssd` and, in the next lab, `cn=replicator`
  have a `userPassword` in this database, so three wrong binds lock them as well: a server set up with an
  old password locks out every server that uses the account. Offices give such accounts a policy of
  their own, without lockout, through `pwdPolicySubentry`.
- **The helpdesk gets one attribute.** Write on `pwdAccountLockedTime` and `=w` on `userPassword` in
  `ou=people` is all it needs; it reads no hash and changes nothing else.
- **People change their own passwords, on the server they use.** The change goes to the directory over
  SSSD's Transport Layer Security (TLS) connection, and the policy is checked in one place for every server.
- **Disable on the directory, and on the servers.** The lock stops binds at once; the access rule stops
  the ways in that never bind. `offline_credentials_expiration` limits how long a cached password lasts
  on a server that can't reach the directory ([sssd.conf(5)](https://manpages.debian.org/trixie/sssd-common/sssd.conf.5.en.html)).

## Further consideration

1. `pwdMaxAge` is 90 days. What will SSSD tell alice at her login in the last 14 days, and what happens
   at her first login after the 90th day? Look up `pwdGraceAuthnLimit` in slapo-ppolicy(5).
2. Lockout state is written by the server that refused the bind. With `ldap2` in the next lab, what
   happens when bob types wrong passwords against `ldap2`? slapo-ppolicy(5) has a section on replication.
3. Contractors could have their own policy with a shorter `pwdMaxAge`, given to each of them with
   `pwdPolicySubentry`. Who should be allowed to set that attribute?
4. `pwdMustChange: TRUE` makes a person change a password the helpdesk set before doing anything else.
   Why does that matter for a reset like the one dave got, and why does it need care for service
   accounts?

## Reference

- [slapo-ppolicy(5)](https://www.openldap.org/software/man.cgi?query=slapo-ppolicy&sektion=5&apropos=0&manpath=OpenLDAP+2.6-Release):
  the policy attributes, `pwdAccountLockedTime` and `000001010000Z`, replication (all Parts)
- [OpenLDAP 2.6 Administrator's Guide, §12.10: Password Policies](https://www.openldap.org/doc/admin26/overlays.html):
  the draft the overlay follows (§12.10.1)
- [J. Sermersheim and L. Poitou, Password Policy for LDAP Directories, draft-behera-ldap-password-policy-09, IETF Internet-Draft, July 17, 2005](https://datatracker.ietf.org/doc/html/draft-behera-ldap-password-policy-09):
  its authors, date, acknowledgement and the problem it addresses (§1, Introduction)
- [sssd-ldap(5)](https://manpages.debian.org/trixie/sssd-ldap/sssd-ldap.5.en.html): `ldap_access_order`,
  `ldap_pwdlockout_dn` (Part 4), `ldap_pwmodify_mode` (Part 3)
- [sssctl(8)](https://manpages.debian.org/trixie/sssd-tools/sssctl.8.en.html): `user-checks` (Part 4)
- [sshd_config(5)](https://manpages.debian.org/trixie/openssh-server/sshd_config.5.en.html): `UsePAM` (Part 4)
- [sssd.conf(5)](https://manpages.debian.org/trixie/sssd-common/sssd.conf.5.en.html): `access_provider`,
  `offline_credentials_expiration` (Part 4)
- [RFC 3062](https://www.rfc-editor.org/rfc/rfc3062.html): the Password Modify extended operation (Part 3)
- [RFC 4519](https://www.rfc-editor.org/rfc/rfc4519.html): the `device` class (Part 1)
- [ldappasswd(1)](https://www.openldap.org/software/man.cgi?query=ldappasswd&sektion=1&apropos=0&manpath=OpenLDAP+2.6-Release):
  `-a` and `-s` (Part 3)
- [pam_sss(8)](https://manpages.debian.org/trixie/libpam-sss/pam_sss.8.en.html): `use_authtok` (Part 3)
- [pwquality.conf(5)](https://manpages.debian.org/trixie/libpwquality-common/pwquality.conf.5.en.html):
  `usercheck`, `minlen` and the other checks `pam_pwquality` makes on `srv1` (Part 3)
- [slapd.access(5)](https://www.openldap.org/software/man.cgi?query=slapd.access&sektion=5&apropos=0&manpath=OpenLDAP+2.6-Release):
  the helpdesk's rule (Part 2)
