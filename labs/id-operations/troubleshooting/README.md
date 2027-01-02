# Identity operations troubleshooting: the contractor who left

## Introduction

**What it is.** `iam-primer` told the module's story: access changes when a person joins, moves and
leaves, and disabling an account stops new sign-ins at the directory without taking back what the account
already holds. This lab is the module's troubleshooting practice. An access review reports that someone
who left can still reach parts of the office, and you find out why, one ticket at a time.

**The problem it solves.** "Disable the account" sounds like one switch. A person's access is spread
over many systems, each with its own view, and the leaver process only reaches the ones it knows about.
The search has to walk them one by one and read each answer from evidence rather than guess.

**Where the evidence comes from.** The office keeps one audit trail on its log server, built in
`iam-ops-audit`. Collecting logs on one server is old practice: syslog began on Berkeley Software
Distribution (BSD) systems ([Request for Comments (RFC) 3164](https://www.rfc-editor.org/rfc/rfc3164.html),
abstract), and `iam-ops-audit` tells its story.

**Where this lab fits.** This is the last lab of the id-operations module, and of the Identity area. It
runs on the office of the iam-ops series (`iam-ops-joiner-mover` through `iam-ops-review`), and uses the
method of `ad-troubleshooting` again.

## Before you start

- `iam-primer`: the joiner-mover-leaver process (Part 1), access reviews (Part 2), the audit trail
  (Part 4), and why disabling an account isn't the end of access (Part 5). This lab doesn't teach them again.
- The iam-ops series, `iam-ops-joiner-mover`, `iam-ops-lifecycle`, `iam-ops-audit`,
  `iam-ops-service-accounts` and `iam-ops-review`: the same office, its logs on `log1`, how each system
  trusts the domain, and how an access review reads it.
- `ad-troubleshooting`: the method this lab uses again: who said it, what each side expected, and compare
  with what works.

## Scenario

dave worked at Harbor on contract. His contract ended last month, and the leaver process ran: his domain
account was disabled on `dc1`, the Active Directory (AD) Domain Controller (DC). This month's access
review tested what dave could still reach, with the password he used on his last day. Three tickets came
back:

1. **Ticket 1, security team:** "dave can still sign in to `srv1` over Secure Shell (SSH) with his
   password. His account is disabled. How?"
2. **Ticket 2, security team:** "The review lists an account called dharbor, from the 2025 data migration
   project. dharbor isn't in ops, but it opens `app1`'s admin pages, which are for ops only."
3. **Ticket 3, information technology (IT) desk:** "dave's laptop came back last week. Its browser still shows him signed in to
   `app1`, a month after he was disabled. Its browser cookies are kept on `ws1` as
   `/root/dave-laptop.jar`."

Each ticket has its own cause, on the system that gives the access. Find it, close it there, and keep
everyone else working: bob, in ops, must still sign in to `srv1` and still open `app1`'s admin pages.
Change nothing wider than the ticket needs.

| Node | Address | Role |
|---|---|---|
| `dc1` | 10.60.0.11 | Samba 4.22.11 AD DC for `ad.harbor.test` (realm `AD.HARBOR.TEST`, NetBIOS name `HARBOR`): the directory, the Kerberos Key Distribution Center (KDC) and the Domain Name System (DNS) for the office |
| `idp` | 10.60.0.10 | the identity provider (IdP): Keycloak 26.8.4, realm `harbor`, reading `dc1` read-only over LDAPS (the Lightweight Directory Access Protocol over Transport Layer Security), with its groups from `OU=Staff` |
| `app1` | 10.60.0.21 | the intranet: Apache with mod_auth_openidc 2.4.17, an OpenID Connect (OIDC) client of Keycloak; `/admin/` is for ops, `/whoami` prints who Apache says you are |
| `srv1` | 10.60.0.22 | a Linux server in the domain (adcli and the System Security Services Daemon (SSSD) 2.10.1); SSH logins with a password or a Kerberos ticket |
| `ws1` | 10.60.0.31 | a staff workstation: `ssh`, `sshpass`, `kinit`, and `pyite-sso-walk`, a scripted browser |
| `log1` | 10.60.0.50 | rsyslog, the office's log server: one file per sending host in `/var/log/office/` |
| `sw1` | | the office switch |

**Lab credentials** (lab-only test values): dave `Dave-2026`; bob `Bob-2026`; dharbor `Dharbor-2025`;
the domain's Administrator `Harbor-Admin-2026`; Keycloak's master-realm admin `admin` / `Admin-Lab-2026`.

> **What's real here.** Samba as the DC, SSSD on `srv1`, Keycloak federated to the domain, Apache with
> mod_auth_openidc, rsyslog: the same office the iam-ops series built, with its audit already sending to
> `log1`. The tickets were planted when the lab started. This lab has no timeline view: it would show the
> answer.

## Concepts for this lab

No new protocol here. This lab is about a way of working: an access review that finds a gap, and the
search for where the gap lives.

### Every place a person can still get in

**The plain idea.** "Disable the account" sounds like one switch. In a real office, a person's access is
spread over many places, and the leaver process only reaches the ones it knows about. A good search walks
all of them, system by system, and reads each one's answer from evidence.

| Place | The question to ask | Where the answer lives |
|---|---|---|
| the directory | is the account enabled, and which groups list it? | `dc1`: `samba-tool user show`, `samba-tool group listmembers` |
| accounts | which accounts does each system know, under which names? | each system's own list: `getent passwd` on `srv1`, **Users** in Keycloak |
| groups | which groups does each system *decide* the person is in? | each system's own view: the token's `groups` claim at `app1`, a user's **Groups** tab in Keycloak, `id` on `srv1` |
| sessions | what did a system already accept, that it keeps using? | open SSH sessions on `srv1`, a user's **Sessions** tab in Keycloak, a browser's cookie at `app1` |

The key word in the table is *each*. Two systems can answer the same question differently, and the one that
lets the person in is the one that counts. The National Institute of Standards and Technology (NIST) Special
Publication (SP) 800-53 asks for this kind of check in AC-2 j, reviewing accounts "for compliance with
account management requirements", and in AC-6(7), reviewing privileges. This lab is what such a review looks
like when it finds something.

### Start from the evidence: log1

A ticket gives you a symptom: "dave got in". Before you guess, find the record. Every system in the office
sends its log to `log1` over syslog (Request for Comments (RFC) 5424), and rsyslog there writes one file per
sending host, named by the host name in each message:

| File on `log1` | Sent by | What it carries |
|---|---|---|
| `/var/log/office/dc1.log` | `dc1`, everything | Samba's authentication audit (`auth_audit` raised in `log level`, smb.conf(5)): sign-ins the domain handled, and their result |
| `/var/log/office/srv1.log` | `srv1`, the auth and `authpriv` facilities | the server's authentication messages: who started a session, as which account |
| one file for `idp` | Keycloak's log, sent by syslog | Keycloak's events: sign-ins, failed sign-ins, logouts |

`ls /var/log/office/` shows which hosts have written. A useful habit: for one moment in time, read every
file that should have a line about it. A sign-in that one system records and another doesn't is evidence
about which system decided.

The HOSTNAME field that names each file on log1 is defined in RFC 5424: it identifies the machine that
originally sent the message ([RFC 5424 §6.2.4](https://www.rfc-editor.org/rfc/rfc5424.html#section-6.2.4)).

### Ask each system its own view

**Names on a Linux server.** `srv1` doesn't know people by itself. When `sshd` hears a user name, it asks
the system to look it up, and the system asks the sources listed on the `passwd:` line of
`/etc/nsswitch.conf`, in order (nsswitch.conf(5)). One source here is SSSD, which asks the domain. `getent
passwd NAME` asks the way programs do; `getent -s SOURCE passwd NAME` asks one source alone (getent(1)).
SSSD on `srv1` names domain users in full, `bob@ad.harbor.test` (sssd.conf(5), `use_fully_qualified_names`).

**Groups on the web.** `app1` never reads the domain. It reads the ID token Keycloak gives it, and its
admin rule checks one claim in it, `groups`. Keycloak builds that claim from its own idea of the user's
groups, which it gets from `dc1` through a group mapper on its user federation. Three systems, three views
of "is this person in ops": `dc1`'s, Keycloak's, and the token's.

### A refused sign-in is not a closed session

A sign-in is a question the system asks the directory. A session is the system remembering the answer.
After a disable, new sign-ins are refused, but what each system already accepted lives on until that
system asks again (`iam-primer`, Part 5). So "dave can't sign in" and "dave can't get in" are two different
tests. Run both, for every ticket.

### Compare with what works

Each ticket has a working twin: bob. He is in ops, enabled, and allowed everywhere dave and dharbor
shouldn't be. Run the same command for bob and for the account in the ticket, on the same system, and read
the outputs line by line. The first line that differs in a way you didn't expect points at the layer to
look in. bob is also your test that a fix didn't go too wide.

| Tool | What it answers | Where |
|---|---|---|
| `grep NAME /var/log/office/HOST.log` | what that host recorded about a person | `log1` |
| `getent passwd NAME`, `id NAME` | the account a Linux server finds for a name, its user ID number and groups (getent(1), id(1)) | `srv1` |
| `pgrep -a -u NAME` | processes still running as that account: open sessions (pgrep(1)) | `srv1` |
| `samba-tool user show NAME`, `samba-tool group listmembers GROUP` | the directory's view of an account, and of a group's members (samba-tool(8)) | `dc1` |
| Keycloak's admin console, or `kcadm.sh` | Keycloak's view: users, their groups and sessions, how it reads the domain | `idp`, or the browser |
| `pyite-sso-walk` | every request a browser makes to `app1`, and what `app1` answers | `ws1` |
| `/etc/apache2/sites-available/app1.conf` | what `app1` asks Keycloak for, and what it checks | `app1` |

**In the browser.** [Open the Keycloak admin console](web:idp:8080) and sign in as `admin`, then choose the
realm `harbor`. [Open app1](web:app1:80) to see the intranet as a browser does. `pyite-sso-walk` on `ws1`
does the same sign-in steps from the command line, and every check uses it.

## Part 1 — Ticket 1: dave and srv1

### The checklist

```show
title: "Every place a person can still get in"
text: "A method, not an answer: walk the checklist for the systems a ticket names, and fill each cell from evidence."
simplifies: "Four places and four systems; Kerberos tickets already held, which the iam-ops series measured, are left out."
scene:
  type: lanes
  from: "iam-troubleshooting, the office's systems"
  lanes: [{dir: directory}, {acct: accounts}, {grp: groups}, {sess: sessions}]
  slots: [{dc1: "dc1 (AD)"}, {srv1: "srv1 (SSSD)"}, {idp: "idp (Keycloak)"}, {app1: "app1 (OIDC)"}]
simulate:
  - caption: "Start where the leaver process acted: the directory on dc1. Is the account enabled? Read it, don't assume it."
    pins: {now: dc1}
    mark: {dir.dc1: {text: "enabled? read it", tone: info}}
  - caption: "Accounts: each system has its own list of who exists. Ask each one which accounts it knows for this person, under every name they could use."
    pins: {now: srv1}
    mark: {acct.dc1: {text: "every name", tone: info}, acct.srv1: {text: "names srv1 finds", tone: info}, acct.idp: {text: "Keycloak's users", tone: info}}
  - caption: "Groups: what matters is what each system decides the person is in, not what a form says. Read each system's own view."
    pins: {now: idp}
    mark: {grp.dc1: {text: "listmembers", tone: info}, grp.idp: {text: "user's Groups tab", tone: info}, grp.app1: {text: "token's groups", tone: info}}
  - caption: "Sessions: what a system already accepted and keeps using. A refused sign-in tells you nothing about these."
    pins: {now: app1}
    mark: {sess.srv1: {text: "open SSH?", tone: info}, sess.idp: {text: "Sessions tab", tone: info}, sess.app1: {text: "browser cookie", tone: info}}
  - caption: "For a ticket, walk the column of the system that let the person in, top to bottom, then the columns it trusts. For each cell, run the same check for bob and compare."
    pins: {now: null}
```

### Work it

First, find the record. The security team's test happened before you got the ticket, so `log1` has it.
On `log1`, see which hosts write there, then read what `srv1` and `dc1` recorded about dave, and about bob
for comparison:

```bash on:log1
ls /var/log/office/
grep -i dave /var/log/office/srv1.log | tail -5
grep -i bob /var/log/office/srv1.log | tail -5
grep -i dave /var/log/office/dc1.log | tail -5
```

On a fresh start, `ls` lists one file per host that has written, and `srv1.log` has the security team's
test in it (trimmed to dave's lines):

```text
dc1.log
idp.log
srv1.log
2026-12-24T23:20:20+00:00 srv1 sshd-session[482]: Accepted password for dave from 10.60.0.31 port 42534 ssh2
2026-12-24T23:20:20+00:00 srv1 sshd-session[482]: pam_unix(sshd:session): session closed for user dave
2026-12-24T23:20:31+00:00 srv1 (sd-pam): pam_unix(systemd-user:session): session closed for user dave
```

Your times differ. Read bob's lines and `dc1.log` yourself: they are the comparison.

- `grep -i` matches the name in any case; `tail -5` keeps the last five matches, the most recent.

Compare dave's lines with bob's: the account name each line gives, in which form, and the user ID number
(`uid=`) where a line shows one. Then compare the times in `srv1.log` with `dc1.log`: when `srv1` let dave
in, did the domain record a sign-in for him at the same moment, and with what result?

For reference, this is what `srv1`'s own journal (`journalctl -u ssh`) wrote for bob's password sign-in
from `ws1` in a run of this lab, at its start:

```text
Dec 25 02:14:55 srv1 sshd-session[496]: pam_unix(sshd:auth): authentication failure; logname= uid=0 euid=0 tty=ssh ruser= rhost=10.60.0.31  user=bob@ad.harbor.test
Dec 25 02:14:55 srv1 sshd-session[496]: pam_sss(sshd:auth): authentication success; logname= uid=0 euid=0 tty=ssh ruser= rhost=10.60.0.31 user=bob@ad.harbor.test
Dec 25 02:14:56 srv1 sshd-session[496]: Accepted password for bob@ad.harbor.test from 10.60.0.31 port 36230 ssh2
Dec 25 02:14:56 srv1 sshd-session[496]: pam_unix(sshd:session): session opened for user bob@ad.harbor.test(uid=1759601108) by bob@ad.harbor.test(uid=0)
```

Each line names the program that wrote it, in parentheses, and the account it was about. The user ID
number in the last line is the one the domain gave bob.

Now reproduce the ticket from `ws1`, as security did. Try both names a person could type, then bob:

```bash on:ws1
O="-o PreferredAuthentications=password -o PubkeyAuthentication=no -o GSSAPIAuthentication=no -o ConnectTimeout=8"
sshpass -p Dave-2026 ssh $O dave@srv1.ad.harbor.test id
sshpass -p Dave-2026 ssh $O dave@ad.harbor.test@srv1.ad.harbor.test id
sshpass -p Bob-2026 ssh $O bob@ad.harbor.test@srv1.ad.harbor.test id
```

The first one is the ticket: the password sign-in as `dave` works, and `id` prints a line (ssh may first
print a `Warning: Permanently added …` line about the host key):

```text
uid=1000(dave) gid=1000(dave) groups=1000(dave)
```

Run the other two yourself and set the outputs next to it.

- `sshpass -p PASSWORD` types the password into `ssh`'s prompt, so the test needs no keyboard.
- `PreferredAuthentications=password` with `PubkeyAuthentication=no` and `GSSAPIAuthentication=no` makes
  this a password sign-in only: no key, no Kerberos ticket can stand in for it (ssh_config(5)).
  `ConnectTimeout=8` gives up after 8 seconds if `srv1` doesn't answer.
- `dave@srv1…` signs in as `dave`; `dave@ad.harbor.test@srv1…` as `dave@ad.harbor.test`. Everything
  before the last `@` is the user name.
- `id` runs on `srv1` and prints the account the session runs as: its name, user ID number and groups.

Read the three outputs side by side.

**Predict.** dave is disabled on `dc1`, and SSSD asks `dc1` about domain users. If `srv1` still lets
someone in as dave with a password, which questions would you ask `srv1` itself before you look at the
domain again?

**Task 1.** Close the path that lets dave sign in to `srv1` with a password, and keep bob signing in. Walk
the `srv1` column of the card on `srv1`, for dave's names and for bob, and compare:

```bash on:srv1
grep '^passwd:' /etc/nsswitch.conf
getent passwd dave
getent passwd dave@ad.harbor.test
getent passwd bob@ad.harbor.test
id dave
pgrep -a -u dave
```

- The `passwd:` line lists, in order, the sources `srv1` asks for an account (nsswitch.conf(5)).
- `getent passwd NAME` prints the account line the system finds: name, user ID number, group, a
  description, home folder and shell (passwd(5)). Nothing printed means no source knows that name. Ask
  one source at a time with `getent -s SOURCE passwd NAME`, using a source name from the `passwd:` line.
- `pgrep -a -u NAME` lists the processes running as that account, with their command lines. A session
  still open survives any fix to sign-in.

The outputs are yours to compare: where each name's account comes from, and every field of each line,
for dave's names and for bob's. Close the path on `srv1`, the system
that has it. Before you change anything, write down what you found and when: an access review needs the
record, and the change itself should leave a line on `log1`.

### What happened

When the password sign-in as dave fails, under every name you tried, and bob's still prints his `id`, the
ticket is closed. Say which system decided to let dave in, why disabling him on `dc1` never reached that
decision, and which file on `log1` showed it first. Then ask the leaver-process question: what list would
have had to include this, for the process to close it last month?

## Part 2 — Ticket 2: dharbor and app1's admin pages

### Who decides "ops"

```show
title: "Who decides that a person may open /admin/"
text: "Step down the chain that answers one question, is this person in ops, and read each system's answer for dharbor and for bob."
simplifies: "The OIDC code flow is one step; Keycloak's password check against dc1 and the token's signature are left out."
scene:
  type: table
  from: "iam-troubleshooting: app1.conf on app1, and Keycloak's user federation on idp"
tables:
  "the chain":
    columns: [step, decided by, read it with, compare]
    rows: []
simulate:
  - caption: "app1 lets a request into /admin/ when the ID token's groups claim holds ops: the rule Require claim groups:ops in app1.conf."
    tables: {"the chain": {set: [[1 the rule, "app1 (Apache)", "app1.conf, <Location /admin>", "-"]]}}
  - caption: "The claim comes from the token Keycloak signed at sign-in. /whoami prints the claims app1 received."
    tables: {"the chain": {set: [[2 the token, "Keycloak, at sign-in", "/whoami: OIDC_CLAIM_groups", "bob's /whoami"]]}}
  - caption: "Keycloak puts in the token the groups it believes the user is in. Its admin console shows them on the user's Groups tab."
    tables: {"the chain": {set: [[3 Keycloak's groups, "Keycloak", "Users, then Groups tab", "bob's Groups tab"]]}}
  - caption: "Keycloak gets those groups from dc1, through the group mapper on its user federation. The mapper's settings say how it reads the domain."
    tables: {"the chain": {set: [[4 the mapper, "Keycloak's settings", "User federation, Mappers", "-"]]}}
  - caption: "At the end of the chain is the directory: which groups exist under OU=Staff, and what each one lists as members."
    tables: {"the chain": {set: [[5 the directory, "dc1", "samba-tool group listmembers", "each group you meet"]]}}
  - caption: "Read from the top. Each step should agree with the one below it; at the step where dharbor's answer is first explained, you have found where to look closer."
```

### Work it

Reproduce the ticket on `ws1`. `/whoami` prints the claims `app1` got, so sign in to it as bob and as
dharbor, then try the admin pages:

```bash on:ws1
A=$PYITE_WEB_ORIGIN_APP1_80
pyite-sso-walk --user bob --password Bob-2026 $A/whoami | tail -1
pyite-sso-walk --user dharbor --password Dharbor-2025 $A/whoami | tail -1
pyite-sso-walk --user dharbor --password Dharbor-2025 $A/admin/ | tail -1
```

The ticket, as the security team reported it: dharbor's walk to `/admin/` ends on the admin pages, the
same as bob's. If a walk ends on `final: 400 … Client not found.`, Keycloak hasn't finished starting:
wait a minute or two and run it again.

- `A=$PYITE_WEB_ORIGIN_APP1_80`: `app1`'s address as a browser sees it. PYITE sets this variable on
  `ws1` when the lab starts (`*.localhost` always means your own computer); the captures below show one
  run's address.
- `pyite-sso-walk` follows every redirect a browser would, fills in Keycloak's sign-in form with
  `--user` and `--password`, and prints each request and answer. Its last line, `final:`, is the page it
  ended on.
- `tail -1` keeps that last line.

In a run of this lab at its start, bob's fresh sign-in to `/whoami` ended on this line (trimmed at the
end):

```text
final: 200 at http://iam-troubleshooting--app1--80.localhost:8081/whoami: user: bob OIDC_CLAIM_email=bob@harbor.test OIDC_CLAIM_exp=1798167294 OIDC_CLAIM_groups=ops,staff OIDC_CLAIM_iss=http://iam-troubleshooting--idp--8080.localhost:…
```

Compare `OIDC_CLAIM_groups` for bob and for dharbor. That claim is all `app1` knows, so the question
becomes: why does Keycloak put that list in dharbor's token?

**Predict.** dharbor isn't listed in ops, the security team says. Which of the card's steps would you have
to read to find out who "listed" means, and listed where?

**Task 2.** Make sure only people in ops open `app1`'s admin pages: bob still does, dharbor doesn't. Walk
the chain down from Keycloak. On `idp`, sign `kcadm.sh` (Keycloak's admin command line) in, then read
dharbor's groups as Keycloak sees them, and the settings of the mapper that brings the domain's groups in:

```bash on:idp
kcadm.sh config credentials --server http://127.0.0.1:8080 --realm master --user admin --password Admin-Lab-2026
for u in dharbor bob; do
  id=$(kcadm.sh get users -r harbor -q username=$u -q exact=true --fields id --format csv --noquotes)
  echo "== $u"; kcadm.sh get users/$id/groups -r harbor --fields name,path
done
kcadm.sh get components -r harbor -q name=domain-groups
```

- `config credentials` signs the command line in to the `master` realm as its admin, and keeps the
  session for the next commands (Keycloak Server Administration Guide, its admin command-line interface (CLI)).
- `get users -q username=… -q exact=true` finds one user in realm `harbor`; `--fields id --format csv
  --noquotes` prints only its internal ID, which the next line uses.
- `get users/ID/groups` lists the groups Keycloak has for that user. `get components -q name=domain-groups`
  prints the group mapper's settings, one `config` entry per setting.

The same is in the admin console: **Users**, the user, then the **Groups** tab; and **User federation**,
`domain`, then the **Mappers** tab and `domain-groups`. Now read the directory on `dc1`:

```bash on:dc1
samba-tool user show dharbor --attributes=memberOf,userAccountControl,description
samba-tool user show bob --attributes=memberOf,userAccountControl
samba-tool group listmembers ops
```

- `user show NAME --attributes=…` prints only those attributes of the account's directory object
  (samba-tool(8)). `memberOf` lists the groups that hold this account as a member; `userAccountControl`
  is the flags word, 512 for a normal account and 514 once disabled (`iam-ops-lifecycle`).
- `group listmembers GROUP` lists the names in the group's member list. `samba-tool group show GROUP`
  prints the group object itself: its description and its `member` attribute.

The outputs are yours to compare: what dharbor's own entry says, what ops lists, what Keycloak concluded,
and how Keycloak got from `dc1`'s answer to its own. Close the path where the comparison points, and
change as little as the ticket needs: bob's access, and every other ops member's, must stay as it is. A
new sign-in picks up the change: the check signs in fresh each time.

### What happened

When dharbor's walk to `/admin/` no longer ends on the admin pages and bob's still does, the ticket is
closed. Say which system's view of "in ops" let dharbor in, and why the security team, reading one list,
didn't see it. Then read dharbor's entry once more: whose account is it, and what should the review do
about that, beyond this ticket?

## Part 3 — Ticket 3: dave's laptop

### Who is asked, and when

```show
title: "A browser's first visit to app1, and every visit after"
text: "Step through the sign-in dave's laptop made last month, then ask which parties take part in today's request."
simplifies: "Keycloak's own cookies and the token request's details are left out; the code flow's steps are those pyite-sso-walk printed for bob in a run of this lab."
scene:
  type: ladder
  from: "capture 20261224-184009, iam-troubleshooting at its start: pyite-sso-walk as bob"
  parties: [{laptop: "dave's laptop"}, {app1: "app1 (Apache)"}, {idp: "idp (Keycloak)"}, {dc1: "dc1 (AD)"}]
simulate:
  - caption: "Last month, before the disable: the browser asks app1 for /whoami with no session. app1 sends it to Keycloak to sign in."
    send: [{from: laptop, to: app1, label: "GET /whoami"}, {from: app1, to: laptop, label: "302 Found, to idp's auth URL"}]
  - caption: "Keycloak shows its sign-in form. dave types his password; Keycloak checks it against dc1, which still had him enabled."
    send: [{from: laptop, to: idp, label: "POST the sign-in form"}, {from: idp, to: dc1, label: "LDAPS: check dave"}]
  - caption: "Keycloak sends the browser back to app1 with a one-time code. app1 trades the code for tokens at Keycloak, directly."
    send: [{from: idp, to: laptop, label: "302 Found, to /redirect_uri?code=…"}, {from: app1, to: idp, label: "code for tokens"}]
  - caption: "app1 sets its own session cookie, mod_auth_openidc_session, and sends the browser on to the page."
    send: [{from: app1, to: laptop, label: "302, sets session cookie"}]
  - caption: "Today: the laptop sends its cookie, and app1 answers. Which of the other parties took part in that answer? That is the question to answer from evidence."
    send: [{from: laptop, to: app1, label: "GET /whoami + cookie"}, {from: app1, to: laptop, label: "200 OK, user: dave"}]
    mark: {idp: {text: "asked today?", tone: muted}, dc1: {text: "asked today?", tone: muted}}
```

### Work it

On `ws1`, use the laptop's cookies, as its browser would, and then try a fresh sign-in as dave for
comparison:

```bash on:ws1
A=$PYITE_WEB_ORIGIN_APP1_80
pyite-sso-walk --jar /root/dave-laptop.jar $A/whoami
pyite-sso-walk --user dave --password Dave-2026 $A/whoami | tail -3
```

The laptop's walk is the ticket. It ends on (trimmed):

```text
final: 200 at http://iam-troubleshooting--app1--80.localhost:8081/whoami: user: dave OIDC_CLAIM_email=dave@harbor.test …
```

- `--jar FILE` loads the browser's cookies from that file and saves them back after, so the walk is
  dave's laptop.
- Without `--jar`, the walk starts with no cookies, as a new browser would.

For comparison, bob's fresh sign-in in the same run printed five numbered requests: to `app1`, to
Keycloak's sign-in form, the form's `POST`, back to `app1`'s `redirect_uri`, then the page (trimmed):

```text
 1 -> GET http://iam-troubleshooting--app1--80.localhost:8081/whoami
   <- 302 Found (28 ms)  Location: http://iam-troubleshooting--idp--8080.localhost:8081/realms/harbor/protocol/openid-connect/auth?…
 2 -> GET http://iam-troubleshooting--idp--8080.localhost:8081/realms/harbor/protocol/openid-connect/auth?…
   <- 200 OK (35 ms)  sets AUTH_SESSION_ID, KC_AUTH_SESSION_HASH, KC_RESTART
   page: the sign-in form; filling it in as bob
 3 -> POST http://iam-troubleshooting--idp--8080.localhost:8081/realms/harbor/login-actions/authenticate?…
   <- 302 Found (342 ms)  Location: http://iam-troubleshooting--app1--80.localhost:8081/redirect_uri?…  sets -KC_RESTART, KEYCLOAK_IDENTITY, KEYCLOAK_SESSION
 4 -> GET http://iam-troubleshooting--app1--80.localhost:8081/redirect_uri?…
   <- 302 Found (683 ms)  Location: http://iam-troubleshooting--app1--80.localhost:8081/whoami  sets -mod_auth_openidc_state_fiCAU4LY8P7tXaT-2_GaMIZiiDk, mod_auth_openidc_session
 5 -> GET http://iam-troubleshooting--app1--80.localhost:8081/whoami
   <- 200 OK (17 ms)  sets mod_auth_openidc_session
```

Count the requests the laptop's walk makes, and which hosts they go to. Then compare the two walks: a
fresh sign-in is the question "may dave sign in?", the laptop's walk is "does `app1` still trust what it
accepted?". They are different questions: note which of them reaches the directory.

**Predict.** The walk prints only the browser's requests. Where would you look to find out what `app1`
checks, by itself, each time the laptop's cookie arrives?

**Task 3.** Make `app1` stop serving dave's old laptop, in a way that also ends the next leaver's session
within minutes, with no one on hand to clear a cookie, and keep bob signing in. Read what `app1` is set to
do, and what it has logged:

```bash on:app1
grep -n 'OIDC' /etc/apache2/sites-available/app1.conf
tail -20 /var/log/apache2/error.log
```

- Every `OIDC…` line is a mod_auth_openidc directive. Look each one up in `auth_openidc.conf`, the
  module's documented sample configuration: what it does, its default, and what the line here sets it to.
  Note the directives the file doesn't set: those run at their defaults.
- Apache's error log is where mod_auth_openidc writes what went wrong when it talks to Keycloak.

Then read Keycloak's side: in the admin console, **Users**, dave, then the **Sessions** tab, which lists
the sessions Keycloak itself holds for him; and **Realm settings**, the **Sessions** and **Tokens** tabs,
which say how long Keycloak trusts its own sign-in and the tokens it issues (Keycloak Server
Administration Guide). From the command line:

```bash on:idp
kcadm.sh get realms/harbor --fields accessTokenLifespan,ssoSessionIdleTimeout,ssoSessionMaxLifespan
```

- The three fields are in seconds: how long an access token is valid, and how long Keycloak keeps a quiet
  and a busy sign-in session.

The outputs are yours to compare: what Keycloak holds for dave today, what `app1` holds, and what each is
set to do. Deleting the laptop's cookie file is not a fix: it is evidence, and the next leaver's laptop
won't be on your desk. Close it on the system your comparison points to. If that is a change to Apache's
configuration, check your edit with `apache2ctl -t` before you `systemctl reload apache2`. Then walk with
the laptop's jar again, wait a minute, and walk once more.

### What happened

When the laptop's walk no longer ends on a page that says `user: dave`, and bob's fresh walk still signs
him in, the ticket is closed. Say which party decided to keep serving the laptop, what it would have to do
to learn dave was disabled, and how long the next leaver's browser can now keep working after the disable.

## Summary

- A person's access is spread over many places, and a leaver process reaches only the ones it knows about. A
  search walks all of them, system by system.
- Two systems can answer the same question differently. The one that lets the person in is the one that
  counts.
- A ticket gives a symptom. Before you guess, find the record: for one moment in time, read every file that
  should have a line about it.
- Ask each system for its own view of a person, instead of assuming that it matches the directory's.
- A sign-in is a question to the directory, and a session is a remembered answer. Test both.
- Run the same command for an account that should work and for the one in the ticket, and read the first
  line that differs. The working account also shows whether a fix went too wide.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Leaver process | the steps that end a person's access; it closes only what it can list | Every place a person can still get in |
| Access review | a check of accounts and privileges against what is still needed | Every place a person can still get in |
| Evidence | the record a system wrote about an event, read before guessing at a cause | Start from the evidence: log1 |
| HOSTNAME field | the part of a syslog message that names the machine that originally sent it | Start from the evidence: log1 |
| Own view | what one system itself concludes about a person, whatever the others say | Ask each system its own view |
| Sign-in | a question a system asks the directory | A refused sign-in is not a closed session |
| Session | a system remembering the answer to an earlier sign-in | A refused sign-in is not a closed session |
| Working twin | an account that should work, used to compare with the one in the ticket | Compare with what works |

## Verify

```console
labctl check iam-troubleshooting
```

All three tickets closed means: dave's password SSH to `srv1` is refused under every name, dharbor's walk
to `/admin/` no longer ends on the admin pages, and bob still signs in to `srv1` and still opens them.
dave's laptop, walked with its jar, now lands on Keycloak's sign-in form instead of a page that says
`user: dave` (trimmed):

```text
   page: the sign-in form (give --user and --password to fill it)
final: 200 at http://iam-troubleshooting--idp--8080.localhost:8081/realms/harbor/protocol/openid-connect/auth?response_type=code…&client_id=app1…: Sign in to your account
```

## Security lens

- **A leaver process closes what it can list.** Each ticket was a place the process didn't look. An
  inventory of every system that grants access, and of every account and group in each, is what makes
  "disable the account" mean something (NIST SP 800-53 AC-2; Center for Internet Security (CIS) Controls v8, safeguards 5.1 and 6.2).
- **Review what each system decides, not what a form says.** An access review that reads one list in the
  directory can miss what Keycloak, a server or an app concludes from it. Test with the person's own
  credentials, as the security team did, and read the answer at the system that grants the access
  (AC-6(7)).
- **Fix on the system that has the gap, and prove it both ways.** Each fix here closed one path and kept
  bob working. A wider change, such as locking a whole group out, would hide the next gap of the same kind.
- **The audit trail found the first ticket.** `log1` showed which system let dave in and as which account.
  Keep every system sending there, and record your own changes as you make them (AU-2, AU-6).

## Further consideration

1. Ticket 1 and Ticket 2 were both found by a person trying a password. What would you run every month,
   on every system, to find the same kind of gap without anyone having to try?
2. How would you find every account that belongs to one person, when the names differ between systems?
   Which attributes in the directory would you want filled in for that to work?
3. Ticket 3 had a session open for a month. For each system in this office, how long can access outlive a
   disable now, and which of those numbers would you report to the security team?
4. dave's contract ended on a known date. Which of these three gaps would an account expiry date set when
   he joined (`samba-tool user setexpiry --days`, as in `iam-ops-joiner-mover`) have closed on its own,
   and which would it not have touched?

## Reference

- [NIST SP 800-53 Rev. 5 (csrc.nist.gov)](https://csrc.nist.gov/pubs/sp/800/53/r5/upd1/final): AC-2 account
  management and AC-2 j account reviews, AC-6(7) review of user privileges, AU-2 event logging, AU-6 audit
  review (Concepts, Security lens)
- [CIS Controls v8, Control 5 Account Management](https://www.cisecurity.org/controls/account-management)
  and [Control 6 Access Control Management](https://www.cisecurity.org/controls/access-control-management):
  account inventories, revoking access (Security lens)
- [RFC 5424](https://www.rfc-editor.org/rfc/rfc5424.html): syslog messages and the HOSTNAME field (Concepts)
- [rsyslog documentation (rsyslog.com)](https://www.rsyslog.com/doc/): `omfile` with a dynamic file name,
  `imudp` and `imtcp` inputs, as `log1` uses them (Concepts)
- [smb.conf(5)](https://www.samba.org/samba/docs/current/man-html/smb.conf.5.html): `log level` with
  `auth_audit`, `logging` to syslog (Concepts)
- [samba-tool(8)](https://www.samba.org/samba/docs/current/man-html/samba-tool.8.html): `user show`,
  `group listmembers`, `group show` (Part 2)
- [nsswitch.conf(5)](https://manpages.debian.org/trixie/manpages/nsswitch.conf.5.en.html): the `passwd:`
  line, sources asked in order (Concepts, Part 1)
- [getent(1)](https://manpages.debian.org/trixie/manpages/getent.1.en.html): `getent passwd`, `-s` to ask
  one source (Concepts, Part 1)
- [passwd(5)](https://manpages.debian.org/trixie/manpages/passwd.5.en.html): the fields of an account
  line (Part 1)
- [id(1)](https://manpages.debian.org/trixie/coreutils/id.1.en.html) and
  [pgrep(1)](https://manpages.debian.org/trixie/procps/pgrep.1.en.html): `-u`, `-a` (Part 1)
- [sssd.conf(5)](https://manpages.debian.org/trixie/sssd-common/sssd.conf.5.en.html):
  `use_fully_qualified_names` (Concepts)
- [ssh_config(5)](https://manpages.debian.org/trixie/openssh-client/ssh_config.5.en.html):
  `PreferredAuthentications`, `PubkeyAuthentication`, `GSSAPIAuthentication`, `ConnectTimeout` (Part 1)
- [Keycloak Server Administration Guide (keycloak.org)](https://www.keycloak.org/docs/latest/server_admin/index.html):
  the admin console's users, groups and sessions, LDAP user federation and its group mapper, realm session
  and token timeouts, the Admin CLI `kcadm.sh` (Parts 2, 3)
- [mod_auth_openidc, auth_openidc.conf](https://github.com/OpenIDC/mod_auth_openidc/blob/master/auth_openidc.conf):
  every directive, its meaning and default; `Require claim` (Parts 2, 3)
- [OpenID Connect Core 1.0 §3.1 (openid.net)](https://openid.net/specs/openid-connect-core-1_0.html#CodeFlowAuth):
  the authorization code flow: the redirect, the code, the token request (Part 3)
- [RFC 3164](https://www.rfc-editor.org/rfc/rfc3164.html): abstract, syslog's origin on BSD systems
  (Introduction)
- [RFC 5424 §6.2.4](https://www.rfc-editor.org/rfc/rfc5424.html#section-6.2.4): HOSTNAME, the machine that
  originally sent the message (Concepts)
