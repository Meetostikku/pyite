# Directory troubleshooting

## Introduction

**What this lab is about.** The `id-ldap` module built one office's directory, from `ldap-primer`'s map to
the six labs that run it. Here the directory is already running, and each ticket starts from what a
person reports. This lab brings no new mechanism: it is a way of working with the ones the
module taught, from the symptom to the one cause and the smallest fix.

**Where this lab fits.** This is the last lab of the `id-ldap` module, after `ldap-directory-replication`.
The next module, `id-kerberos`, replaces passwords on the wire with tickets.

## Before you start

- `ldap-directory-protect`: StartTLS, which switches a connection to Transport Layer Security (TLS), the lab's certificate authority (CA) and what the client checks.
- `ldap-directory-sssd`: how a server finds a person and checks a password through the System Security
  Services Daemon (SSSD), and who may sign in where.
- `ldap-directory-sudo`: how a `sudoRole` entry reads, and how SSSD fetches rules.
- `ldap-directory-protect`, Part 5: access rules scoped to a branch, and the helpdesk's right to reset passwords.
- `ldap-directory-replication`: syncrepl's provider and consumer, the replication account, and `contextCSN`.

## Scenario

<!-- leak-ok: ldif-wrap sss_cache (diagnosis tools the tickets teach: an ldapsearch output option and SSSD's cache command) -->

Harbor's directory has been running for a month. Five tickets came in overnight:

1. **Ticket 1, the administrator:** "Since `ws1` was rebuilt last week, every `ldapsearch -ZZ` from it
   fails before it asks for a password. Without `-ZZ`, my binds are refused, as they should be."
2. **Ticket 2, bob (operations):** "I can sign in to `srv1` with my password, but `srv2` says
   'Permission denied'. I'm in `ops`, and `srv2` is the ops server."
3. **Ticket 3, carol (helpdesk):** "The web server on `srv1` hung again, and `sudo systemctl restart nginx`
   says I'm not allowed. IT said the helpdesk could do that."
4. **Ticket 4, the operations team:** "`ldap1` was rebooted for its patches at 02:00. For the ten minutes it
   was down, `srv1` said frank, who joined this week, doesn't exist, and bob couldn't sign in to `srv2`.
   Both servers list `ldap2` as well. Since `ldap1` came back, everything works again."
5. **Ticket 5, carol (helpdesk):** "dave forgot his password. `ldappasswd` as me says
   `Insufficient access (50)`. The helpdesk was given that right last month, and the change was tested
   then."

Each ticket has one cause. Find it, fix it, and open nothing wider than the ticket needs: the
certificate check stays on, `srv2` stays ops-only, carol gets one command, `ldap2` stays a read-only copy
that replicates over TLS, and the helpdesk can set people's passwords but read none.

| Node | Role | Address |
|---|---|---|
| `ldap1` | the directory, the Lightweight Directory Access Protocol (LDAP) server, with StartTLS and LDAP over TLS (LDAPS); the replication provider | 10.20.0.11 (`ldap1.harbor.test`) |
| `ldap2` | the second directory server, a syncrepl consumer of `ldap1` | 10.20.0.12 (`ldap2.harbor.test`) |
| `srv1` | a server every staff member may sign in to; runs the web server | 10.20.0.21 |
| `srv2` | the operations server: `ops` only | 10.20.0.22 |
| `ws1` | the administrator's workstation | 10.20.0.31 |

**Lab credentials** (lab-local test values): `cn=admin,dc=harbor,dc=test` / `Admin-2026`, each person
`<Name>-2026`, the service account `cn=sssd,ou=services,dc=harbor,dc=test` / `Sssd-2026`, and the
replication account `cn=replicator,ou=services,dc=harbor,dc=test` / `Repl-Dec-2026`, as the office's
password vault lists them today.

> **What's real here.** slapd, SSSD, OpenSSH and sudo are Debian's own packages, configured as the
> `ldap-directory` labs configured them. The tickets were planted when the lab started. Two things
> differ from that series' end: the password policy of `ldap-directory-accounts` isn't loaded today, and
> the groups by distinguished name (DN) of `ldap-directory-sudo` Part 5 aren't there.

## Concepts for this lab

No new mechanism here: a way of working with the ones the module taught.

### The same four questions, in order

A failed login often looks much the same from the client, whatever layer went wrong, so guessing from
the symptom is slow.

Work up the stack in order instead, from transport to authorization: every identity
problem in this module is one of these, and the first that fails is the cause:

| Question | Where the answer is | Read it with |
|---|---|---|
| Can the client reach the directory, over TLS, and trust it? | the client's TLS settings and CA store | `ldapwhoami -ZZ -x -H … -d 1` |
| Does the directory hold what you expect? | the entries on `ldap1` | `ldapsearch` as the sssd account |
| Does the server find it? | SSSD's settings and cache | `id NAME`, `getent passwd NAME`, `sssd.conf` |
| Does the server let it in? | the account step of Pluggable Authentication Modules (PAM), sudo's rules | `journalctl -u ssh`, `sudo -l -U NAME` |

Two more questions belong to the directory servers themselves, for Tickets 4 and 5:

| Question | Where the answer is | Read it with |
|---|---|---|
| Do both directory servers hold the same data? | the suffix entry's `contextCSN` on each, and the consumer's own log | `ldapsearch … -s base contextCSN`, `journalctl -u slapd` on the consumer |
| Does a rule let this person do this? | the database's `olcAccess` rules, read in order | `ldapsearch -Y EXTERNAL -H ldapi:/// -b 'olcDatabase={1}mdb,cn=config' olcAccess` on the server |

### Compare with what works

Each ticket has a working twin: TLS from `srv1`, which works; bob on `srv1`; bob's sudo rule; `ldap1`
against `ldap2`; a person changing their own password against the helpdesk changing it. Run the same
command on both and read the outputs line by line. The first difference points at the cause.

### Read as a client, not as root

`ldap1`'s root, on the local socket, bypasses the access rules, and a local socket involves no TLS handshake, so a test as root
on the server can look healthy while real clients fail.

To see what a server sees, search as the sssd account, over TLS, from `ws1`. To see what a person gets, use
`sudo -l -U NAME` and a Secure Shell (SSH) login with their password.

## Part 1 — Ticket 1: TLS from ws1

### Where StartTLS can stop

```show
title: "Where ldapwhoami -ZZ can stop"
text: "Step through StartTLS from a client and the evidence each step leaves."
simplifies: "The TLS handshake is several messages; drawn as one."
scene:
  type: ladder
  from: "ldap-troubleshooting, OpenLDAP 2.6.10 and OpenSSL 3: ldapwhoami -ZZ -d 1 on a client"
  parties: [{client: "client (ldap-utils)"}, {ldap1: "ldap1 (slapd)"}]
simulate:
  - caption: "TCP to port 389. If this fails, it is the network or slapd: ldap_sasl_bind or ldap_start_tls says Can't contact LDAP server (-1)."
    send: [{from: client, to: ldap1, label: "TCP SYN :389"}]
  - caption: "The StartTLS request and its success. A server without a certificate would refuse here."
    send: [{from: client, to: ldap1, label: "extendedReq StartTLS"}, {from: ldap1, to: client, label: "success (0)"}]
  - caption: "The handshake: ldap1 sends its certificate. The client checks it against the CAs it was told to trust, and the name in the URL. -d 1 prints which check failed."
    send: [{from: ldap1, to: client, label: "TLS certificate"}]
    mark: {client: "CAs? name?"}
  - caption: "Where the CAs come from: the LDAP client's settings (ldap.conf(5) lists its files and variables), or, if they name none, OpenSSL's default store."
    mark: {client: "ldap.conf, env"}
```

### Work it

Reproduce it from `ws1`, then the same from `srv1`, which works:

```bash on:ws1
ldapwhoami -ZZ -x -H ldap://ldap1.harbor.test
ldapwhoami -ZZ -x -H ldap://ldap1.harbor.test -d 1 2>&1 | grep -iE 'tls|certif|error' | head -8
```

```bash on:srv1
ldapwhoami -ZZ -x -H ldap://ldap1.harbor.test
```

- `-d 1` turns on the library's trace; most of it is noise, so `grep` keeps the lines about TLS and
  certificates.

`ws1`, both commands:

```text
ldap_start_tls: Connect error (-11)
	additional info: error:0A000086:SSL routines::certificate verify failed (self-signed certificate in certificate chain)
res_errno: 0, res_error: <>, res_matched: <>
TLS trace: SSL_connect:before SSL initialization
TLS trace: SSL_connect:SSLv3/TLS write client hello
TLS trace: SSL_connect:SSLv3/TLS write client hello
TLS trace: SSL_connect:SSLv3/TLS read server hello
TLS trace: SSL_connect:TLSv1.3 read encrypted extensions
TLS certificate verification: depth: 1, err: 19, subject: /O=PYITE lab/CN=Harbor lab CA, issuer: /O=PYITE lab/CN=Harbor lab CA
TLS certificate verification: Error, self-signed certificate in certificate chain
```

`srv1`:

```text
anonymous
```

The handshake got as far as `ldap1`'s certificate chain. At depth 1, the CA, `ws1` found nothing it
trusts to vouch for `Harbor lab CA`. The commands under Task 1 are yours to read.

**Predict.** `srv1` and `ws1` have the same lab CA in their system stores. What else could make one of
them check `ldap1`'s certificate against a different list?

**Task 1.** Find what `ws1`'s LDAP client trusts, and make StartTLS from `ws1` work with the certificate
still checked. These show where the client's settings come from:

```bash on:ws1
grep -v '^#' /etc/ldap/ldap.conf | grep .
ls ~/.ldaprc ~/ldaprc 2>/dev/null; env | grep '^LDAP'
openssl x509 -in /usr/local/share/ca-certificates/harbor-lab-ca.crt -noout -subject
```

### What happened

When `ldapwhoami -ZZ -x -H ldap://ldap1.harbor.test` prints `anonymous` on `ws1`, with `TLS_REQCERT` left
alone, the ticket is closed. Before moving on, say which line of evidence led you to the cause, and why
`srv1` never had the problem.

## Part 2 — Ticket 2: bob on srv2

### Where a directory login can stop

```show
title: "Where bob's login to srv2 can stop"
text: "Step through an SSH login to a server that reads the directory, and the evidence each step leaves."
simplifies: "PAM's session step is left out."
scene:
  type: table
  from: "ldap-troubleshooting, SSSD 2.10.1, OpenSSH and PAM on srv2"
tables:
  "evidence":
    columns: [step, decided by, read it with]
    rows: []
simulate:
  - caption: "sshd looks bob up: NSS asks SSSD, which searches the directory from ldap_search_base."
    tables: {"evidence": {set: [[1 who is bob, NSS and SSSD, "id bob, getent passwd bob"]]}}
  - caption: "The password: pam_sss, and a bind on ldap1 as bob. A wrong password is logged as an authentication failure."
    tables: {"evidence": {set: [[2 password, "pam_sss, ldap1", "journalctl -u ssh"]]}}
  - caption: "The account step: SSSD's access_provider. On srv2, simple_allow_groups = ops, checked against the groups SSSD found for bob."
    tables: {"evidence": {set: [[3 may he, access_provider, "journalctl -u ssh, id -nG bob"]]}}
    mark: {"evidence": {3 may he: warn}}
  - caption: "Each step can fail on its own, and ssh prints the same Permission denied for all of them. The server's journal names the step."
```

### Work it

Reproduce it from `ws1`, then read `srv2`'s side, and compare bob on the two servers (`-n` stops `ssh` reading the rest of the block):

```bash on:ws1
ssh -n bob@srv2.harbor.test id
ssh -n bob@srv1.harbor.test id
```

```bash on:srv2
journalctl -u ssh --since '-5 min' | grep -i bob | tail -4
id bob
grep -v '^ldap_default_authtok' /etc/sssd/sssd.conf
```

```bash on:srv1
id bob
grep -v '^ldap_default_authtok' /etc/sssd/sssd.conf
```

- `grep -v` leaves out the line with the service account's password, so it isn't on your screen.

The first `ssh` to each server asks whether to trust its host key: answer `yes`, then type bob's
password, `Bob-2026`. Your fingerprints differ. `ws1`, for `srv2`:

```text
The authenticity of host 'srv2.harbor.test (10.20.0.22)' can't be established.
ED25519 key fingerprint is SHA256:rt2gKzxnmTwfKjzcGEmP2Fsqa4pDYK2ly/xCA8Q+sZQ.
This key is not known by any other names.
Are you sure you want to continue connecting (yes/no/[fingerprint])? yes
Warning: Permanently added 'srv2.harbor.test' (ED25519) to the list of known hosts.
bob@srv2.harbor.test's password:
Connection closed by 10.20.0.22 port 22
```

…and for `srv1`, after the same host-key question:

```text
…
bob@srv1.harbor.test's password:
uid=10002(bob) gid=20002(ops) groups=20002(ops)
```

`srv2`, the journal and `id bob`:

```text
Dec 25 06:44:46 srv2 sshd-session[1498]: pam_sss(sshd:auth): authentication success; logname= uid=0 euid=0 tty=ssh ruser= rhost=10.20.0.31 user=bob
Dec 25 06:44:46 srv2 sshd-session[1498]: pam_sss(sshd:account): Access denied for user bob: 6 (Permission denied)
Dec 25 06:44:46 srv2 sshd-session[1498]: Failed password for bob from 10.20.0.31 port 40854 ssh2
Dec 25 06:44:46 srv2 sshd-session[1498]: fatal: Access denied for user bob by PAM account configuration [preauth]
uid=10002(bob) gid=20002 groups=20002
```

`srv1`, `id bob`:

```text
uid=10002(bob) gid=20002(ops) groups=20002(ops)
```

The two `sssd.conf` files are yours to compare.

**Predict.** The journal names the account step, not the password. Which of SSSD's answers about bob does
the account step depend on?

**Task 2.** Let bob sign in to `srv2` with his password, while `srv2` stays ops-only. After you change
`sssd.conf`, restart SSSD, and remember what it has cached (`ldap-directory-sudo`, Part 4).

### What happened

When `ssh bob@srv2.harbor.test id` shows `uid=10002(bob)` and alice is still refused, the ticket is
closed. Say why bob's password was never the problem, and why `srv1` and `srv2` saw different groups for
the same person in the same directory.

## Part 3 — Ticket 3: carol's sudo

### What sudo compares

```show
title: "How sudo matches a rule from the directory"
text: "Step through sudo -l -U carol on srv1 and what each attribute of a rule must match."
simplifies: "Only the attributes these rules use are shown."
scene:
  type: table
  from: "ldap-troubleshooting, sudo 1.9.16p2 and SSSD 2.10.1 on srv1"
tables:
  "a sudoRole matches when":
    columns: [attribute, must match, example]
    rows: []
simulate:
  - caption: "sudoUser: the person's user name, or %group for a group she is in. sudo asks SSSD for her groups."
    tables: {"a sudoRole matches when": {set: [[sudoUser, "her name, or %her group", "%ops"]]}}
  - caption: "sudoHost: this server's name, or ALL."
    tables: {"a sudoRole matches when": {set: [[sudoHost, "this host, or ALL", "srv1"]]}}
  - caption: "sudoRunAsUser: the user the command runs as; root if the person doesn't ask for another."
    tables: {"a sudoRole matches when": {set: [[sudoRunAsUser, "the target user", root]]}}
  - caption: "sudoCommand: the full path of the program, with its arguments if the rule gives any."
    tables: {"a sudoRole matches when": {set: [[sudoCommand, "full path + arguments", "/usr/bin/systemctl …"]]}}
  - caption: "All four must match. And SSSD serves the rules it fetched: after a change in the directory, it needs a refresh, or a restart, to know."
```

### Work it

Reproduce it as root on `srv1` for carol, and for bob, whose rule works. Then read the rules as the
servers read them:

```bash on:srv1
sudo -l -U carol
sudo -l -U bob | tail -2
id carol
```

```bash on:ws1
ldapsearch -LLL -x -ZZ -H ldap://ldap1.harbor.test -D cn=sssd,ou=services,dc=harbor,dc=test -w Sssd-2026 \
  -b ou=sudoers,dc=harbor,dc=test '(objectClass=sudoRole)' sudoUser sudoHost sudoRunAsUser sudoCommand
```

`srv1`:

```text
User carol is not allowed to run sudo on srv1.
User bob may run the following commands on srv1:
    (ALL) ALL
uid=10003(carol) gid=20003(helpdesk) groups=20003(helpdesk)
```

carol is in `helpdesk`, the group the ticket says the rule is for, and sudo still finds nothing for her.
The rules from the directory are yours to read.

**Predict.** Put carol's rule and bob's rule side by side, attribute by attribute, against the card's
table. Where do they differ, and which of the differences does sudo care about?

**Task 3.** Let carol restart nginx on `srv1` through sudo, and nothing else. Change the rule from `ws1`
as the administrator (`-D cn=admin,dc=harbor,dc=test -W`). Then wait for `srv1` to fetch it. Restarting
SSSD doesn't do it: with rules already in its cache, it fetches a changed rule at its next **smart
refresh**, which asks `ldap1` only for rules changed since the last one (sssd-sudo(5)). The default
interval is 15 minutes; this office's servers have `ldap_sudo_smart_refresh_interval = 60`, so within a
minute (sssd-ldap(5)).

### What happened

When `sudo -l -U carol` on `srv1` lists `(root) /usr/bin/systemctl restart nginx`, and nothing more, the
ticket is closed. Say why the rule loaded into the directory without an error, and why `srv1` didn't know
about your fix until its next smart refresh.

## Part 4 — Ticket 4: only while ldap1 is down

### What a consumer needs to keep its copy

```show
title: "Where syncrepl can stop"
text: "Step through ldap2 connecting to ldap1 as a consumer, and the evidence each step leaves."
simplifies: "The refresh sends entries one message each; drawn as one."
scene:
  type: ladder
  from: "ldap-troubleshooting, OpenLDAP 2.6.10: olcSyncrepl on ldap2, syncprov on ldap1"
  parties: [{ldap2: "ldap2 (consumer)"}, {ldap1: "ldap1 (provider)"}]
simulate:
  - caption: "TCP to ldap1:389 and StartTLS. starttls=critical: if TLS fails, ldap2 replicates nothing. Evidence: ldap2's slapd log."
    send: [{from: ldap2, to: ldap1, label: "StartTLS"}, {from: ldap1, to: ldap2, label: "success (0)"}]
  - caption: "A simple bind as the replicator, with the binddn and credentials from olcSyncrepl. Evidence: ldap1's log shows the bind and its result; ldap2's log shows what syncrepl was told."
    send: [{from: ldap2, to: ldap1, label: "bind cn=replicator"}, {from: ldap1, to: ldap2, label: "result"}]
    mark: {ldap1: "BIND, RESULT"}
  - caption: "The search with the Sync control. What comes back is what the replicator may read: the access rules apply to it like to anyone."
    send: [{from: ldap2, to: ldap1, label: "search + Sync"}, {from: ldap1, to: ldap2, label: "entries, refreshDone"}]
  - caption: "ldap2 stores the entries and takes ldap1's contextCSN. Equal contextCSN on both: equal copies. Missing or older: the copy is behind, and retry= keeps trying."
    mark: {ldap2: "contextCSN"}
```

### Work it

Reproduce it: ask both servers for the same things, as the servers' own account. Then make `srv1` see
what it saw at 02:00:

```bash on:ws1
for h in ldap1 ldap2; do
  echo "== $h"
  ldapsearch -LLL -x -ZZ -H ldap://$h.harbor.test -D cn=sssd,ou=services,dc=harbor,dc=test -w Sssd-2026 \
    -b dc=harbor,dc=test -s base contextCSN
done
```

```bash on:srv1
ip route add prohibit 10.20.0.11/32
sss_cache -u frank
id frank
ip route del prohibit 10.20.0.11/32
```

- The route makes `ldap1` unreachable from `srv1` only, as in `ldap-directory-replication` Task 4.
- `sss_cache -u frank` marks any cached copy of frank out of date, so the lookup must ask a server.

`ws1`:

```text
ldap_bind: Invalid credentials (49)
== ldap1
dn: dc=harbor,dc=test
contextCSN: 20261226032833.587105Z#000000#000#000000

== ldap2
```

(The error is `ldap2`'s; it comes first only because errors and results reach the terminal by
different streams.)

`srv1`:

```text
No cache object matched the specified search
id: ‘frank’: no such user
```

`ldap1` answers as always. `ldap2` refuses the servers' own account with `Invalid credentials (49)`, so
with `ldap1` out of reach, `srv1` has nobody to ask. (`No cache object matched` is `sss_cache` saying
frank was never in `srv1`'s cache, so there was nothing to mark out of date.) The logs on the two directory servers are yours to read.

**Predict.** `ldap2` is a consumer: everything in its database arrived by replication. Which of the
card's steps would leave it with no `cn=sssd` entry at all?

**Task 4.** Make `ldap2` a full, current copy of `ldap1` again, still over TLS with the certificate
checked, and still read-only. These show what each side saw:

```bash on:ldap2
journalctl -u slapd --no-pager | grep -iE 'syncrepl|do_syncrep' | tail -5
ldapsearch -Q -LLL -o ldif-wrap=no -Y EXTERNAL -H ldapi:/// -b 'olcDatabase={1}mdb,cn=config' -s base olcSyncrepl olcUpdateRef
```

```bash on:ldap1
journalctl -u slapd --no-pager | grep -E 'BIND dn="cn=replicator' -A1 | tail -4
```

- `-o ldif-wrap=no` prints each value on one line instead of folding it at 76 characters
  (ldapsearch(1)), so the long `olcSyncrepl` value reads in one piece.
- `-A1` prints the line after each match too: slapd logs a bind's result on the next line of the same
  connection.
- Read `ldap2`'s settings as root on `ldap2` (`-Y EXTERNAL -H ldapi:///`); `cn=config` isn't
  replicated, so each server has its own.

### What happened

When the `contextCSN` of `ldap1` and `ldap2` are equal and `ldap2` answers for frank, the ticket is
closed. Say which line of which log named the cause, why nobody noticed while `ldap1` was up, and what a
monitoring check comparing the two `contextCSN` values would have shown the day the fault began.

## Part 5 — Ticket 5: the helpdesk's reset

### How slapd picks the rule

```show
title: "Which rule decides for dave's userPassword?"
text: "Step through slapd choosing the rule for a write to one attribute of one entry, and then the by clause for one person."
simplifies: "Only the rules' to parts are drawn; the by clauses are in the captions."
scene:
  type: table
  from: "ldap-troubleshooting, OpenLDAP 2.6.10: slapd.access(5) evaluation order"
tables:
  "for each rule, in order":
    columns: [step, asks, if yes]
    rows: []
simulate:
  - caption: "slapd takes the rules in their {n} order, top first."
    tables: {"for each rule, in order": {set: [["1", "does to match entry + attribute?", "this rule decides; stop looking"]]}}
  - caption: "A to with attrs= only matches any entry; one with dn.subtree= and attrs= matches only that attribute in that branch. Both can match dave's userPassword; the first in the list wins."
    tables: {"for each rule, in order": {set: [["2", "which rule matched first?", "only its by clauses count"]]}}
    mark: {"for each rule, in order": {"2": warn}}
  - caption: "Inside that rule, the first by that matches the person decides. One that names no group of hers falls through to by * none."
    tables: {"for each rule, in order": {set: [["3", "which by matches the person?", "its level: none, auth, =w …"]]}}
  - caption: "A by clause in a later rule never counts once an earlier rule has matched, unless the earlier one ends with by * break."
    tables: {"for each rule, in order": {set: [["4", "does the matched rule say break?", "go on to the next rule"]]}}
```

### Work it

Reproduce it as carol, then as dave changing his own password the same way, which is the working twin:

```bash on:ws1
ldappasswd -x -ZZ -H ldap://ldap1.harbor.test -D uid=carol,ou=people,dc=harbor,dc=test -w Carol-2026 \
  -s Dave-2026 uid=dave,ou=people,dc=harbor,dc=test; echo "exit $?"
ldappasswd -x -ZZ -H ldap://ldap1.harbor.test -D uid=dave,ou=people,dc=harbor,dc=test -w Dave-2026 \
  -s Dave-2026; echo "exit $?"
```

- `ldappasswd -s NEW DN` sets `DN`'s password; with no DN, it sets the password of the account that
  bound, here dave's own (ldappasswd(1)).

```text
Result: Insufficient access (50)
exit 1
exit 0
```

carol was refused; dave, setting his own, was not. The rules are yours to read.

**Predict.** If two rules can both match dave's `userPassword`, which one's `by` clauses does slapd use
for carol?

**Task 5.** Let the helpdesk set passwords in `ou=people` again, without letting it read any password,
and without changing who may set the service accounts' passwords. Change the rules as root on `ldap1`:

```bash on:ldap1
ldapsearch -Q -LLL -o ldif-wrap=no -Y EXTERNAL -H ldapi:/// -b 'olcDatabase={1}mdb,cn=config' -s base olcAccess
```

### What happened

When carol's `ldappasswd` for dave succeeds, carol still can't read dave's `userPassword`, and alice
still can't set bob's, the ticket is closed. Say why slapd took the rules without an error, and which
test of the helpdesk's right, run on the day it was given, would have caught this.

## Summary

- A failed login often looks the same from the client whatever went wrong, so work through the questions in order instead of guessing from the symptom.
- The order runs from transport to authorization: reach and trust the directory, check what it holds, check what the server finds, then check whether the server lets the person in.
- The first question that fails is the cause, and each one has its own place to look and its own command to read it with.
- Two more questions belong to the directory servers: whether both hold the same data, and whether a rule lets this person do this.
- Compare a failing case with one that works: run the same command on both, and the first difference points at the cause.
- Test as a client, over TLS, because root on the local socket bypasses the access rules and involves no TLS handshake.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Working twin | a case like the failing one that works, used for a line-by-line comparison | Compare with what works |
| StartTLS | the request that switches a connection to TLS | Before you start |
| Account step | the part of PAM that decides whether the server lets a person in | The same four questions, in order |
| contextCSN | the value on the suffix entry that shows whether two directory servers hold the same data | The same four questions, in order |
| Access rules | the database's ordered list that says whether this person may do this | The same four questions, in order |
| Local socket | root's way in to slapd on the server itself, which bypasses the access rules and involves no TLS | Read as a client, not as root |

## Verify

```console
labctl check ldap-troubleshooting
```

## Further consideration

1. Each ticket's cause would have been caught by one test run when the change was made. Write the one
   command that would have caught each, for a checklist of changes to the directory and its clients.
2. Ticket 2's cause gave bob a login on `srv1` and none on `srv2`. Which other things on `srv2` would that
   same cause break, for people who can already sign in there?
3. Ticket 1 came from an old image. Where should a client's LDAP settings come from, so that a rebuilt
   workstation gets today's?
4. Ticket 4 went unnoticed until `ldap1` went down. Write a check, run every few minutes from a
   monitoring server, that compares the two servers' `contextCSN` and says how far behind `ldap2` is.
   What should it do when a value is missing?
5. After Ticket 5, someone suggests one rule, `to attrs=userPassword by set=… =w`, for every branch. What
   would the helpdesk then be able to do to the service accounts, and why does that matter for the
   replicator in particular?

## Reference

- [ldap.conf(5): the client's settings files and environment variables](https://www.openldap.org/software/man.cgi?query=ldap.conf&sektion=5&apropos=0&manpath=OpenLDAP+2.6-Release)
- [sssd-ldap(5): the LDAP provider's options, the sudo refresh intervals among them](https://manpages.debian.org/trixie/sssd-ldap/sssd-ldap.5.en.html)
- [sssd-sudo(5): full and smart refreshes, and the sudo socket](https://manpages.debian.org/trixie/sssd-common/sssd-sudo.5.en.html)
- [sssd-simple(5)](https://manpages.debian.org/trixie/sssd-common/sssd-simple.5.en.html)
- [sudoers.ldap(5): sudoUser](https://www.sudo.ws/docs/man/sudoers.ldap.man/)
- [SSSD troubleshooting guide](https://sssd.io/troubleshooting/basics.html)
- [slapd.access(5): how rules and by clauses are chosen, break](https://www.openldap.org/software/man.cgi?query=slapd.access&sektion=5&apropos=0&manpath=OpenLDAP+2.6-Release)
- [OpenLDAP 2.6 Administrator's Guide, §8.5.2: group rules for memberUid groups (sets)](https://www.openldap.org/doc/admin26/access-control.html)
- [OpenLDAP 2.6 Administrator's Guide, §18: Replication](https://www.openldap.org/doc/admin26/replication.html)
- [slapd-config(5): olcSyncrepl](https://www.openldap.org/software/man.cgi?query=slapd-config&sektion=5&apropos=0&manpath=OpenLDAP+2.6-Release)
- [ldapsearch(1): -o ldif-wrap](https://www.openldap.org/software/man.cgi?query=ldapsearch&sektion=1&apropos=0&manpath=OpenLDAP+2.6-Release)
