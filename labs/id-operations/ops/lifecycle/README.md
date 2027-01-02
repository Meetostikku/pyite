# One leaver, every system

## Introduction

**What it is.** `iam-primer` told the module's story: access changes when a person joins, moves and
leaves, and the leaver is the step where a forgotten system matters most. This lab is the leaver. One
person, alice, is disabled in the directory, and you measure, system by system, how long each one keeps
letting her in.

**The problem it solves.** Disabling an account changes one attribute on the domain controller. Every
other system learns about it only the next time it asks, and several of them keep their own copy of an
earlier "yes": a ticket, a cache entry, a session cookie. Until each copy runs out, the disable hasn't
reached that system.

**Where it came from.** The cost of those copies was named in 1975. Jerome Saltzer and Michael Schroeder of
the Massachusetts Institute of Technology wrote that a system that remembers the result of an authority
check must systematically update what it remembered when authority changes ([Saltzer and Schroeder, 1975,
§I.A.3](https://web.mit.edu/Saltzer/www/publications/protection/Basic.html); `iam-primer` tells the rest).
Kerberos makes the same trade on purpose: a ticket stays valid until its normal expiry "because tickets
require no interaction with the KDC", the Key Distribution Center ([Request for Comments (RFC) 4120
§3.3.3.1](https://www.rfc-editor.org/rfc/rfc4120.html#section-3.3.3.1)).

**Where this lab fits.** This is the second lab of the iam-ops series in the id-operations module. It
follows `iam-ops-joiner-mover`, the joiner and the mover. The next lab, `iam-ops-audit`, puts every
system's records on one log server, so the same leaver can be traced afterwards.

## Before you start

- `iam-ops-joiner-mover`: the joiner and the mover; this lab is the leaver.
- `iam-primer`, Part 5 ("Disabled doesn't mean 'no access' yet") and Part 6 ("Designing access that ends
  on time"): the cached credentials this lab measures, and the levers.
- `ad-domain-join-linux`: how `srv1` joined, and how the System Security Services Daemon (SSSD) serves
  domain users there.
- The id-sso module: OpenID Connect (OIDC), Keycloak, and the session cookie of `app1`. The id-aaa module:
  Remote Authentication Dial-In User Service (RADIUS) and Terminal Access Controller Access-Control
  System Plus (TACACS+) checking people against a directory.

## Scenario

alice leaves Harbor today. Human resources asked this morning; you are the account manager. Her account
lives on `dc1`, and every other system in the office trusts `dc1`. You disable her there, then measure,
system by system, when she really stops getting in. Several ways in outlast the disable; you shorten three
of them, then finish the leaver runbook with what no setting reaches.

| Node | Address | Role today |
|---|---|---|
| `dc1` | 10.60.0.11 | Samba 4.22.11 Active Directory (AD) Domain Controller (DC) for `ad.harbor.test`, realm `AD.HARBOR.TEST`: the directory, the Key Distribution Center (KDC) and the Domain Name System (DNS) |
| `idp` | 10.60.0.10 | Keycloak 26.8.4, realm `harbor`, reading `dc1` over LDAPS (the Lightweight Directory Access Protocol over Transport Layer Security), read-only, with no cache |
| `app1` | 10.60.0.21 | the intranet: Apache with mod_auth_openidc 2.4.17, an OIDC client of Keycloak |
| `srv1` | 10.60.0.22 | a Linux server in the domain: SSSD 2.10.1, and Secure Shell (SSH) logins with a Kerberos ticket |
| `ws1` | 10.60.0.31 | a staff workstation, and the lab's measuring tools |
| `radius1` | 10.60.0.41 | FreeRADIUS 3.2.7 for the office Wi-Fi, checking passwords against `dc1` |
| `tacacs1` | 10.60.0.42 | tac_plus-ng for router logins, checking passwords against `dc1` |
| `r1` | 10.60.0.1 | the office router, SR Linux 25.10.1, logins through TACACS+ |
| `log1` | 10.60.0.50 | rsyslog, the office's log server (next lab) |
| `sw1` | | the office switch |

**Lab credentials** (lab-only test values): alice `Alice-2026`; Administrator `Harbor-Admin-2026`.

## Concepts for this lab

### Disabled, in one bit

An AD account carries a number, `userAccountControl`, whose bits are flags. A typical user has 512
(`NORMAL_ACCOUNT`). Disabling sets `ACCOUNTDISABLE`, the value 2, so the number becomes 514 (Microsoft
Learn, UserAccountControl flags). Nothing is deleted: her groups, her history and her mailbox name stay,
which the audit trail needs (`iam-primer`, Part 1).

### Who asks dc1, and when

Disabling changes one attribute on `dc1`. Every other system learns about it only when it next asks `dc1`.
The whole lab is about that "next":

| System | What alice already holds | When it asks `dc1` again |
|---|---|---|
| KDC on `dc1` | a ticket-granting ticket (TGT) | at every new request: it is `dc1` |
| `srv1` | a service ticket for `srv1`, and SSSD's cached copy of her | the ticket is checked with `srv1`'s own key; the copy is read again when it expires |
| `app1` | a session cookie | by default, not during the session |
| `radius1` | nothing: the Wi-Fi asks for her password each time | at every request |
| `r1` | a login session already open | at a new login, through `tacacs1`, which may answer from a cache of its own first (Part 5) |

A client "MAY re-use any tickets it holds until they expire" (Request for Comments (RFC) 4120 §3.2.2), and a
server reads a ticket with its own key. mod_auth_openidc trusts its own session for up to 8 hours by
default, unless it is told to refresh tokens (auth_openidc.conf). These are the **cached credentials** of
`iam-primer` Part 5: something a system already accepted and keeps using without asking.

**Why the copies exist.** Kerberos is built so that servers don't call the KDC: a ticket obtained before it
was reported stolen stays valid until its normal expiry, "because tickets require no interaction with the
KDC" ([RFC 4120 §3.3.3.1](https://www.rfc-editor.org/rfc/rfc4120.html#section-3.3.3.1)). Caches and sessions
likewise keep acting on an earlier decision.

The cost was named in 1975: a system that remembers the result of an authority check must systematically
update what it remembered when authority changes (the Introduction has the source). This lab measures
how long each system takes to do that on its own.

### The measurement: office-probe

`office-probe USER SECONDS` on `ws1` plays a working day, then a disable. It gives the person working
sessions everywhere: a TGT, an SSH login to `srv1`, a browser session on `app1`, an open SSH session on
`srv1` and one on `r1`. Then it disables the account on `dc1` and, every few seconds, tries each way back
in. Each row of its result says `refused after N s` or `STILL IN after N s`. It leaves the account as it
found it: enabled if it was enabled, disabled if you had disabled it.

## Part 1 — Disable alice in the domain

### The idea

The leaver step is a disable on the source of truth, `dc1`. `samba-tool user disable` sets the
`ACCOUNTDISABLE` bit; `samba-tool user show` reads the attribute back, so you see the change rather than
trust the command.

```show
title: "Disabling alice on dc1"
text: "Step through the disable and the attribute it changes."
simplifies: "Only userAccountControl is read back; the user object has many more attributes."
scene:
  type: terminal
  host: "root@dc1"
  prompt: "#"
  from: "capture 20261224-180916, iam-ops-lifecycle at its start, dc1, Samba 4.22.11"
simulate:
  - caption: "samba-tool changes the account on dc1 itself, the office's only DC, so there is nothing to wait for. It prints nothing when it works."
    run:
      cmd: "samba-tool user disable alice"
      out: ""
  - caption: "Read it back. Her object stays where it was, in OU=Staff."
    run:
      cmd: "samba-tool user show alice --attributes=userAccountControl"
      out: |
        dn: CN=Alice Harbor,OU=Staff,DC=ad,DC=harbor,DC=test
        userAccountControl: 514
      hl: {"OU=Staff": info}
  - caption: "514 is 512, a normal account, plus 2, ACCOUNTDISABLE. Every system that asks dc1 from now on sees this."
    run: {hl: {"514": bad}}
```

**Predict.** alice got her TGT this morning. Will a *new* `kinit` as alice work now?

**Task 1.** On `dc1`, disable alice and read the flag back:

```bash on:dc1
samba-tool user disable alice
samba-tool user show alice --attributes=userAccountControl
```

- `samba-tool user disable USER`: set the account's disabled flag (samba-tool(8)).
- `samba-tool user show USER --attributes=LIST`: print only the attributes named.

### What happened

The disable prints nothing; the read-back:

```text
dn: CN=Alice Harbor,OU=Staff,DC=ad,DC=harbor,DC=test
userAccountControl: 514
```

The KDC is part of `dc1`, so it sees 514 at once. In a captured run of this lab, right after the disable:

```text
kinit: Client's credentials have been revoked while getting initial credentials
```

The answer is no: a new TGT is refused, Kerberos error `KDC_ERR_CLIENT_REVOKED` (RFC 4120 §7.5.9). What
the KDC can't do is reach tickets already handed out. Those live on `ws1`, and the servers check them alone.

## Part 2 — Who still lets her in?

### The idea

The concepts table is a prediction. office-probe turns it into a measurement, one row per way back in.
The card shows the rows from one run of the whole office, with only Task 1 done.

```show
title: "After the disable: when each way in really closed"
text: "Step through one office-probe run: the disable, the first seconds, the end of the run, and what lasts past it."
simplifies: "One 100-second run; your own run is 75 s, so its numbers differ by a few seconds. 'Later' values are the configured lifetimes, not measured."
scene:
  type: lanes
  from: "iam-ops-lifecycle run on Windows, Task 1 solved: office-probe alice 100 on ws1"
  lanes: [{kdc: "new kinit"}, {tkt: "srv1, ticket"}, {apps: "app1 session"}, {appn: "app1 sign-in"}, {wifi: "Wi-Fi (RADIUS)"}, {r1n: "r1 new login"}, {open: "srv1 open SSH"}, {openr1: "r1 open SSH"}]
  slots: [{d: "disable 18:13:51"}, {s2: "+2 s"}, {s115: "+115 s"}, {later: "later"}]
start:
  mark: {kdc.d: in, tkt.d: in, apps.d: in, appn.d: in, wifi.d: in, r1n.d: in, open.d: in, openr1.d: in}
simulate:
  - caption: "Before 18:13:51 alice works normally: a ticket, an SSH login to srv1, an app1 session, the Wi-Fi, r1, and two terminals left open."
  - caption: "18:13:51: office-probe disables her on dc1 and starts trying every way back in, every few seconds."
    pins: {now: d}
  - caption: "After 2 s, everything that asks dc1 at the moment of sign-in refuses her: the KDC, Keycloak's sign-in form for app1, and RADIUS for the Wi-Fi."
    pins: {now: s2}
    mark: {kdc.s2: {text: refused 2 s, tone: ok}, appn.s2: {text: refused 2 s, tone: ok}, wifi.s2: {text: refused 2 s, tone: ok}}
  - caption: "At the end of the run, 115 s, five ways in still work: srv1 with her ticket, app1 with its cookie, a new r1 login through TACACS+, and the open terminals on srv1 and r1."
    pins: {now: s115}
    mark: {tkt.s115: {text: STILL IN 115 s, tone: bad}, apps.s115: {text: STILL IN 115 s, tone: bad}, r1n.s115: {text: STILL IN 115 s, tone: bad}, open.s115: {text: STILL IN 115 s, tone: bad}, openr1.s115: {text: STILL IN 115 s, tone: bad}}
  - caption: "Later: srv1 trusts SSSD's copy of her until it expires, 5400 s after it was read. app1's session may last 8 hours. The open SSH session on srv1 lasts until someone ends it; r1 ends one after two hours idle."
    pins: {now: later}
    mark: {tkt.later: {text: "copy expires, 5400 s", tone: warn}, apps.later: {text: "up to 8 h", tone: warn}, open.later: {text: until killed, tone: bad}, openr1.later: {text: "until idle 2 h", tone: bad}}
  - caption: "Outcome: the disable closed every door that asks dc1 for each sign-in, at once. The ones that trust what they already hold stay open, each for its own time. The new r1 login stayed open too: tacacs1 keeps answers of its own, which Part 5 turns off."
```

**Predict.** RADIUS on `radius1` checks the Wi-Fi password by an LDAP bind as the person, at every request.
Will the Wi-Fi row say `refused` or `STILL IN`? And the open SSH session on `r1`?

**Task 2.** On `ws1`, run the measurement for 75 seconds. Then read your own run's row **srv1 over SSH,
with the ticket already held**, and write its number of seconds:

```bash on:ws1
office-probe alice 75
mkdir -p /root/answers
echo N > /root/answers/still-in
```

- `office-probe alice 75`: the run described in the concepts, for 75 seconds. It takes about two minutes
  in all, with the setup before the disable. Each run is also kept in `/var/lib/office-probe/`.
- Replace `N` with the number in that row: `STILL IN after N s` if `srv1` still let alice in at the end of
  the run, or `refused after N s` if it stopped sooner. Your number is your own; the check reads it from
  your run.
- Then name the system behind each `STILL IN` row.

### What happened

A run on Windows, with only Task 1 done, printed this for 100 seconds:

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

<details class="deeper"><summary>Going deeper: each row, and the log line behind it</summary>

**The Wi-Fi (RADIUS), signing in again** is one RADIUS Access-Request, as the Wi-Fi controller sends it.
`radius1` has no copy of alice: it binds to `dc1` as her for each request, and `dc1` refuses the bind of a
disabled account. `radius1`'s own log from an earlier run shows the refusal:

```text
Thu Dec 24 14:00:31 2026 : Auth: (22) Login incorrect (ldap: Bind credentials incorrect: Invalid credentials): [alice] (from client wifi port 0)
```

**The SSH session already open on r1** was accepted before the disable, and nothing asks again while it
runs, so it stays.

**r1 (TACACS+), signing in again** is a new login, yet it stayed in. `tacacs1` (tac_plus-ng) asks `dc1`
through its Modular Attribute-Value Interchange System (MAVIS) back end and keeps the answer: its manual
says `mavis cache timeout` will "Cache MAVIS authentication data", and the "Default is 120 seconds". So for
two minutes after her last good login, `tacacs1` accepts her password from its copy and never asks `dc1`.
Part 5 turns that cache off.

Why `srv1` with a ticket? `srv1`'s `sshd` accepted the ticket with its own key. A captured journal, 43 s
after a disable at 02:16:38:

```text
Dec 25 02:17:21 srv1 sshd-session[631]: Authorized to alice@ad.harbor.test, krb5 principal alice@AD.HARBOR.TEST (krb5_kuserok)
Dec 25 02:17:21 srv1 sshd-session[631]: Accepted gssapi-with-mic for alice@ad.harbor.test from 10.60.0.31 port 48304 ssh2: alice@AD.HARBOR.TEST
```

SSSD then decided whether she may log in from its cached copy of her, which still said 512. Part 4 reads
that copy.

</details>

Read the rows as two groups. The `refused` rows all meet `dc1` at the moment of the try: the KDC is on
`dc1`, Keycloak and `radius1` ask it for each sign-in. The `STILL IN` rows all show something accepted
earlier: a service ticket, a cookie, a session, and on `tacacs1` a cached answer. That is the whole lesson
of the lab in one table. Part 3 shortens the session on `app1`, Part 4 the cached copy on `srv1`, and
Part 5 the cache on `tacacs1`; Part 7 ends what no setting reaches.

> **Think about it:** office-probe disabled alice a few seconds after her sessions were made. In a real
> office she signed in at 9:00 and leaves at 16:00. Which rows would change, and which would not?

```quiz
question: "Why did 'app1, signing in again' fail at once while 'app1, with the session already open' kept working?"
choices:
  - text: "A new sign-in goes through Keycloak, which checks dc1; the open session only shows app1 its own cookie"
    correct: true
    why: "Keycloak reads alice from dc1 at sign-in. mod_auth_openidc trusts its session cookie and, by default, doesn't ask Keycloak again."
  - text: "Keycloak keeps a cached copy of alice that hadn't expired"
    why: "The federation has no cache here, which is why the new sign-in was refused at once."
  - text: "The session cookie holds her password, so app1 checks it on its own"
    why: "The cookie points to app1's own session; app1 never sees her password."
```

## Part 3 — app1 asks Keycloak again

### The idea

`app1` holds an access token from Keycloak, which lives 300 seconds, and a refresh token. With
`OIDCRefreshAccessTokenBeforeExpiry`, mod_auth_openidc refreshes the access token "when the access token
expiry timestamp ... is less than this value" (auth_openidc.conf). The refresh goes to Keycloak, and
Keycloak checks the person. With `logout_on_error`, a failed refresh "logout[s] the current local
session". Set it to 290 seconds and the token is never older than about 10 seconds when alice clicks, so
`app1` asks Keycloak about every 10 seconds while she works.

```show
title: "app1 refreshes, and Keycloak says no"
text: "Step through alice's next clicks once app1 refreshes before expiry."
simplifies: "The refresh request's client authentication and the cookie values are left out; the times are from one captured run: a walk with one cookie jar, and app1's error.log."
scene:
  type: ladder
  from: "capture 20261224-180916, Tasks 1-3 solved: pyite-sso-walk on ws1, app1 error.log"
  parties: [{ws1: "ws1 (alice)"}, {app1: "app1 (Apache)"}, {idp: "idp (Keycloak)"}]
simulate:
  - caption: "While alice is still enabled, she signs in. app1 keeps her session in a cookie, here a cookie jar."
    send: [{from: ws1, to: app1, label: "GET /whoami, sign in", time: "02:27:36"}, {from: app1, to: ws1, label: "200 user: alice"}]
  - caption: "At 02:28:00 she is disabled on dc1. At her next click, 18 s later, the token has less than 290 s left, so app1 first refreshes it at Keycloak."
    send: [{from: ws1, to: app1, label: "GET /whoami (cookie)", time: "02:28:18"}, {from: app1, to: idp, label: "refresh token grant"}]
  - caption: "Keycloak reads alice from dc1, finds her disabled, and refuses the refresh. app1's error.log has it at 02:28:18.32."
    send: [{from: idp, to: app1, label: "invalid_grant: User disabled"}]
  - caption: "logout_on_error: app1 ends its own session for her, and says so."
    send: [{from: app1, to: ws1, label: "200 whoami: Logged Out"}]
    mark: {app1: {text: session ended, tone: ok}}
  - caption: "Her next click has no session behind it, so app1 sends her to Keycloak, and the walk ends on its sign-in form."
    send: [{from: ws1, to: app1, label: "GET /whoami", time: "02:28:22"}, {from: app1, to: ws1, label: "302 to Keycloak"}, {from: ws1, to: idp, label: "GET auth"}, {from: idp, to: ws1, label: "200 the sign-in form"}]
```

**Predict.** After the change, how long will the row "app1, with the session already open" last?

**Task 3.** On `app1`, add the refresh to the site's configuration, test it, and reload Apache:

```bash on:app1
sed -i '/OIDCRemoteUserClaim/a\  OIDCRefreshAccessTokenBeforeExpiry 290 logout_on_error' /etc/apache2/sites-available/app1.conf
apache2ctl -t && systemctl reload apache2
grep -n OIDCRefresh /etc/apache2/sites-available/app1.conf
```

- `sed -i '/OIDCRemoteUserClaim/a\ …'`: add the line after `OIDCRemoteUserClaim`, inside the
  `<VirtualHost>` block.
- `OIDCRefreshAccessTokenBeforeExpiry 290 logout_on_error`: refresh when less than 290 seconds are left,
  and end the local session if the refresh fails (auth_openidc.conf).
- `apache2ctl -t`: check the syntax first; `systemctl reload apache2` only runs if it passes.

Then run `office-probe alice 75` on `ws1` again, and watch the app1 rows.

**In the browser.** [Open app1](web:app1:80) and sign in as alice, to see the session from a browser.
`pyite-sso-walk` on `ws1` does the same sign-in steps from the command line.

### What happened

A captured run of `office-probe alice 60` with Tasks 1 to 3 done:

```text
02:24:10 alice is disabled in the domain (userAccountControl 514). Trying again every few seconds for 60 s:
result after 74 s:
  a new Kerberos sign-in (kinit):                refused after 0 s
  srv1 over SSH, with the ticket already held:   STILL IN after 74 s
  app1, with the session already open:           refused after 0 s
  app1, signing in again:                        refused after 0 s
  the Wi-Fi (RADIUS), signing in again:          refused after 0 s
  r1 (TACACS+), signing in again:                STILL IN after 74 s
  the SSH session already open on srv1:          STILL IN after 74 s
  the SSH session already open on r1:            STILL IN after 74 s
```

`app1`'s `error.log` from the card's walk, the token line left out:

```text
[Fri Dec 25 02:28:18.320917 2026] [auth_openidc:error] [pid 584:tid 627] [client 10.60.0.31:53894] oidc_util_json_string_print: oidc_util_check_json_error: response contained an "error" entry with value: ""invalid_grant""
[Fri Dec 25 02:28:18.320970 2026] [auth_openidc:error] [pid 584:tid 627] [client 10.60.0.31:53894] oidc_util_json_string_print: oidc_util_check_json_error: response contained an "error_description" entry with value: ""User disabled""
[Fri Dec 25 02:28:18.320994 2026] [auth_openidc:warn] [pid 584:tid 627] [client 10.60.0.31:53894] oidc_refresh_access_token_before_expiry: access_token could not be refreshed
```

<details class="deeper"><summary>Going deeper: why Keycloak can refuse, and what the refresh costs</summary>

Why could Keycloak say "User disabled"? Its user federation, the link to the domain's users, reads `dc1` in
read-only mode with no cache (cache policy `NO_CACHE`, Keycloak Server Administration Guide), so each
refresh looks alice up in the directory and sees the disabled flag. With a cache, Keycloak could answer from
its copy, and the refresh would show the same gap you met on `srv1`. Every layer that keeps a copy adds its
own delay.

mod_auth_openidc can also re-check with `OIDCUserInfoRefreshInterval` (auth_openidc.conf); the lab uses
the token refresh because the access token is short already.

The open session went from "hours" to "seconds". The price is one request to Keycloak every 10 seconds
per active user. The access token's 300-second lifetime is still the outer limit for anything that only
checks the token's signature and expiry, so it stays short.

That is also the standard's advice: RFC 6750 says token servers SHOULD issue short-lived bearer tokens,
one hour or less, particularly to clients in a web browser, to reduce the impact of a leak ([RFC 6750
§5.3](https://www.rfc-editor.org/rfc/rfc6750.html#section-5.3)). Keycloak's 300 seconds is well inside that.

</details>

```quiz
question: "app1 has OIDCRefreshAccessTokenBeforeExpiry 290, but without logout_on_error. alice is disabled. What happens at her next click?"
choices:
  - text: "The refresh fails, but her local session goes on"
    correct: true
    why: "logout_on_error is what ends the session when a refresh fails; without it the module only logs the failure."
  - text: "She is signed out, because a failed refresh always ends the session"
    why: "auth_openidc.conf makes that an option: logout_on_error, or authenticate_on_error to send her to sign in."
  - text: "app1 doesn't try to refresh, because the token is still valid"
    why: "With less than 290 s left, it tries; that is what the number means."
```

## Part 4 — srv1: SSSD's copy, and the terminal she left open

### The idea

`srv1` let alice in with her ticket because SSSD's access check read her from its cache. SSSD keeps a copy
of each user for `entry_cache_timeout` seconds, 5400 by default; when the copy expires, the next lookup
asks `dc1` again (sssd.conf(5)). The AD access check uses the `userAccountControl` value and allows access
"if the second bit is not set" (sssd-ldap(5), `ldap_account_expire_policy = ad`). The copy said 512.

There is a trap: "changing the cache timeout only has effect for newly added or expired entries"
(sssd.conf(5)). So after you change it, expire the copies by hand with `sss_cache`. And an open SSH
session asked the access question once, when it started (`iam-primer`, Part 5); nobody asks it again.

**Why a ticket meets an account check.** Pluggable Authentication Modules (PAM) split a login into four
areas: authentication, account, session and password. A login program may want to verify not only the
password but also whether the account has aged or expired. On srv1 the ticket settles authentication; SSSD
answers the account question, from its copy.

<details class="deeper"><summary>Going deeper: where PAM's account step comes from</summary>

**The account step.** PAM's designers, V. Samar and R. Schemers of SunSoft, described its four areas in
October 1995, and gave the aged or expired account as something a login program may want to check ([Samar
and Schemers, 1995, §4](https://www.kernel.org/pub/linux/libs/pam/pre/doc/rfc86.0.txt.gz)).

</details>

```show
title: "srv1's copy of alice, before and after"
text: "Step through what SSSD has, what dc1 says, and when they meet."
simplifies: "Three attributes of the cache entry; times are Unix seconds (UTC clock times in the captions). Values from one captured run: before Task 4, and after it with a second office-probe."
scene:
  type: table
  from: "capture 20261224-180916: srv1 SSSD cache (ldbsearch) at start and with Tasks 1-4 solved"
tables:
  "srv1: SSSD's copy":
    columns: [attribute, value]
    rows:
      - [adUserAccountControl, "512"]
      - [lastUpdate, "1798164924"]
      - [dataExpireTimestamp, "1798170324"]
  "dc1: alice":
    columns: [attribute, value]
    rows:
      - [userAccountControl, "514"]
simulate:
  - caption: "alice was disabled at 02:16:38. At 02:17:58 dc1 says 514, but SSSD's copy, read at 02:15:24, still says 512. SSH with her ticket worked at 02:17:21."
    mark: {"srv1: SSSD's copy": {adUserAccountControl: bad}, "dc1: alice": {userAccountControl: ok}}
  - caption: "The copy is good until dataExpireTimestamp: lastUpdate plus 5400 s, the default entry_cache_timeout. That is 03:45:24, 90 minutes on."
    mark: {"srv1: SSSD's copy": {dataExpireTimestamp: warn}}
  - caption: "A shorter entry_cache_timeout alone doesn't move this timestamp: the copy already has its expiry. Task 4 sets 60 s and runs sss_cache to expire it now."
    mark: {"srv1: SSSD's copy": {dataExpireTimestamp: info}}
  - caption: "After Task 4, office-probe disabled alice at 02:33:14. SSSD read her again from dc1 at 02:34:10, saw 514, and the SSH try with her ticket was refused 58 s after the disable. The new copy is good for 60 s."
    tables: {"srv1: SSSD's copy": {set: [[adUserAccountControl, "514"], [lastUpdate, "1798166050"], [dataExpireTimestamp, "1798166110"]]}}
    mark: {"srv1: SSSD's copy": {adUserAccountControl: ok, dataExpireTimestamp: ok}}
```

**Predict.** After Task 4, alice's morning terminal on `srv1` is still open. Will SSSD's new setting close it?

**Task 4.** On `srv1`, have SSSD trust its copy of a user for 60 seconds, expire alice's copy now, and end
what she still runs:

```bash on:srv1
sed -i '/^cache_credentials/a entry_cache_timeout = 60' /etc/sssd/sssd.conf
systemctl restart sssd
sss_cache -u alice@ad.harbor.test
ps -u alice@ad.harbor.test
pkill -KILL -u alice@ad.harbor.test
ps -u alice@ad.harbor.test
sssctl user-checks -a acct -s sshd alice@ad.harbor.test
```

- `sed -i '/^cache_credentials/a …'`: add the line after `cache_credentials`, in the
  `[domain/ad.harbor.test]` section, where sssd.conf(5) takes it.
- `sss_cache -u USER`: "Invalidate specific user"; `sss_cache -E` would invalidate every entry (sss_cache(8)).
- `ps -u USER`: list the user's processes. `pkill -KILL -u USER` sends each of them the KILL signal, which
  ends her SSH session (pkill(1)).
- `sssctl user-checks -a acct -s sshd USER`: run the Pluggable Authentication Modules (PAM) account step
  for the `sshd` service as that user, the check a new SSH login meets (sssctl(8)).

### What happened

Before Task 4, with alice already disabled on `dc1` since Task 1, the account step still passes, because
SSSD answers from its copy. The capture keeps only the `pam_acct_mgmt` lines (`| grep -i pam_acct`):

```text
pam_acct_mgmt: Success
testing pam_acct_mgmt
```

After Task 4, the same check:

```text
pam_acct_mgmt: Permission denied
testing pam_acct_mgmt
```

SSSD read alice from `dc1` again and saw the disabled bit. `sssctl user-show alice@ad.harbor.test` shows
the new lifetime of her copy: it expires 60 seconds after its last update.

```text
Name: alice@ad.harbor.test
Cache entry creation date: 12/24/26 18:08:47
Cache entry last update time: 12/24/26 18:25:54
Cache entry expiration time: 12/24/26 18:26:54
Initgroups expiration time: 12/24/26 18:26:54
Cached in InfoPipe: No
```

<details class="deeper"><summary>Going deeper: the copy's lifetime, the ended processes, and r1's sessions</summary>

With the defaults, an earlier run's copy was good from 13:49:15 to 15:19:15: 5400 seconds. Once `pkill` has
ended her processes, `ps` finds nothing (the capture ran `ps -u alice@ad.harbor.test -o pid,cmd`, which
prints only its header and exits with 1):

```text
    PID CMD
```

The answer to the prediction: no. `entry_cache_timeout` changes how soon SSSD asks again at the next
*login*; a session already running is never asked. Ending processes is a leaver step of its own. The same
holds for the open session on `r1`, which none of these settings reaches. SR Linux lists its login sessions
with `show system aaa authentication session`. After office-probe had closed its sessions, it listed only
the capture's own (trimmed):

```text
  | ID | User name | Service name | … |        Login time        | Role |
  | 91 | root*     | srlinux-cli  | … | 2026-12-24T18:27:11.570Z |      |
```

</details>

```quiz
question: "You set entry_cache_timeout = 60 and restarted sssd, but didn't run sss_cache. alice tries SSH with her ticket a minute later. What happens?"
choices:
  - text: "She may still get in, until her copy's old expiry, up to 5400 s after it was read"
    correct: true
    why: "sssd.conf(5): a changed timeout only affects new or expired entries. Her copy keeps the expiry it was stored with."
  - text: "She is refused: the restart clears the cache"
    why: "The cache is a file on disk; a restart keeps it. In the trial, the old expiry stayed until sss_cache."
  - text: "She is refused at once: a 60 s timeout applies to every entry"
    why: "Only to entries added or expired after the change."
```

## Part 5 — tacacs1: the router's cached answers

### The idea

tac_plus-ng asks the directory through a back end it calls the Modular Attribute-Value Interchange System
(MAVIS), and by default it keeps each answer for 120 seconds. A cache trades freshness for speed: it saves
`tacacs1` a round trip to `dc1` on most logins. The cost is what Part 2 measured: a disabled account still
logs in to `r1` while the entry lasts.

The manual's answer: "set a short `mavis cache timeout`, or `mavis cache timeout = 0` (no cache)". Each
worker process keeps its own cache, so a restart empties them all.

```show
title: "Who answers r1's question?"
text: "Step through a login to r1 with tacacs1's cache on, then off."
simplifies: "One worker process. The lab's tac_plus-ng runs up to four, each with its own cache (spawnd instances max = 4)."
scene:
  type: ladder
  from: "tacacs1.sh (the configuration) and the tac_plus-ng manual, User back-end options"
  parties: [{ws1: "ws1 (alice)"}, {r1: "r1 (SR Linux)"}, {tacacs1: "tacacs1"}, {dc1: "dc1 (AD)"}]
simulate:
  - caption: "alice is disabled on dc1. She tries a new SSH login to r1, and r1 asks tacacs1 (RFC 8907)."
    send: [{from: ws1, to: r1, label: "ssh alice"}, {from: r1, to: tacacs1, label: "TACACS+ authentication"}]
  - caption: "With the default cache, tacacs1 still holds the answer from her login a minute ago. It accepts, and never asks dc1."
    send: [{from: tacacs1, to: r1, label: "PASS"}, {from: r1, to: ws1, label: "logged in"}]
    mark: {tacacs1: {text: cache hit, tone: bad}}
  - caption: "After Task 5 (mavis cache timeout = 0), tacacs1 checks every login with an LDAP bind as alice."
    send: [{from: ws1, to: r1, label: "ssh alice"}, {from: r1, to: tacacs1, label: "TACACS+ authentication"}, {from: tacacs1, to: dc1, label: "LDAP bind as alice"}]
  - caption: "dc1 refuses the bind because her account is disabled, so tacacs1 rejects and r1 refuses the login."
    send: [{from: dc1, to: tacacs1, label: "bind refused"}, {from: tacacs1, to: r1, label: "FAIL"}, {from: r1, to: ws1, label: "Permission denied"}]
    mark: {tacacs1: {text: asked dc1, tone: ok}}
```

**Predict.** With the cache off, what happens to `dc1`'s audit log while bob looks at `r1` every 30
seconds?

**Task 5.** On `tacacs1`, turn the MAVIS cache off, test the file, and start tac_plus-ng again:

```bash on:tacacs1
c=/etc/tac_plus-ng/tac_plus-ng.cfg
sed -i '/^[[:space:]]*user backend = mavis/a\	mavis cache timeout = 0' $c
grep -n 'mavis cache timeout' $c
/usr/local/sbin/tac_plus-ng -P $c
pgrep -a tac_plus-ng
pkill -x tac_plus-ng; sleep 1
/usr/local/sbin/tac_plus-ng $c
pgrep -a tac_plus-ng
```

- `sed -i '/…/a\ …'`: add the line after `user backend = mavis`.
- `mavis cache timeout = 0`: keep no MAVIS answer; ask the back end at every login (the manual: "no cache").
- `tac_plus-ng -P FILE`: parse the configuration and exit, so a typo doesn't stop the server.
- `pkill -x tac_plus-ng`: end every process named exactly `tac_plus-ng` (pkill(1)); the new start reads
  the file with every cache empty. `pgrep -a` before and after should show new process IDs.

<details class="deeper"><summary>Going deeper: why not pkill -f with the path</summary>

tac_plus-ng rewrites its command line to a status, such as `tac_plus-ng: 0 connections` (`pgrep -a`
shows it), so a pattern on the path, `pkill -f '^/usr/local/sbin/tac_plus-ng'`, matches nothing, and the
old daemon, with its old cache, keeps running.

</details>

### What happened

<details class="deeper"><summary>Going deeper: proving the restart</summary>

After the restart, `pgrep -a` showed two new processes, younger than the file:

```text
220 tac_plus-ng: 0 connections, accepting up to 240 more
221 tac_plus-ng: 0 connections
```

Two earlier captures restarted tac_plus-ng with `pkill -f` and a path; the old daemon kept running, and the
r1 row stayed `STILL IN` to the end.

</details>

A run of `office-probe alice 75` with Tasks 1 to 5 done printed:

```text
result after 75 s:
  a new Kerberos sign-in (kinit):                refused after 0 s
  srv1 over SSH, with the ticket already held:   refused after 54 s
  app1, with the session already open:           refused after 10 s
  app1, signing in again:                        refused after 1 s
  the Wi-Fi (RADIUS), signing in again:          refused after 2 s
  r1 (TACACS+), signing in again:                refused after 3 s
  the SSH session already open on srv1:          STILL IN after 75 s
  the SSH session already open on r1:            STILL IN after 75 s
```

The new r1 login is now refused within seconds. `tacacs1`'s access log, around the disable at 04:42:21:

```text
2026-12-26 04:42:15 +0000 10.60.0.1	alice	ssh	10.60.0.31	shell login succeeded
2026-12-26 04:42:24 +0000 10.60.0.1	alice	ssh	10.60.0.31	shell login failed [Permission denied: Account disabled.]
```

**The SSH session already open on r1** still stays: it was let in before the disable.

```quiz
question: "After Task 5, why can alice's open SSH session on r1 still run?"
choices:
  - text: "r1 asked tacacs1 only when the session started"
    correct: true
    why: "TACACS+ authenticates a login once. A session already open is never asked again, the same as on srv1."
  - text: "tacacs1 still has her answer in its cache"
    why: "The restart emptied every cache, and the cache is now off."
  - text: "r1 keeps its own copy of alice"
    why: "r1 has no local alice; it asks tacacs1 at every new login."
```

## Part 6 — Compare runs

### The idea

One run is a story; two runs, one lever apart, are evidence. The viewer's **Runs** tab runs office-probe
(`office-probe alice 75` on `ws1`) and keeps each result on screen. Two levers: **app1 asks Keycloak
again during a session** (the refresh of Task 3, on or off) and **How long srv1's SSSD trusts its copy of
a user** (30 s or 5400 s; each choice restarts SSSD and runs `sss_cache -E`). A third, **How long dc1's
KDC makes a person's ticket (TGT) last** (10 h or 1 h), sets Samba's `kdc:user ticket lifetime` in whole
hours; office-probe prints the end time of the ticket it got. Pin a run, move one lever, run again, and
compare the rows.

**Predict.** With the refresh on, which rows should change compared with the defaults, and which should
not move at all?

```show
title: "Two runs: the defaults, and Tasks 1 to 4 solved"
text: "Step through two captured runs: the office after Task 1 only, and the office with every task done."
simplifies: "These two runs differ by Tasks 3 and 4 together, not one lever; on the Runs tab, move one lever at a time. 100-second runs; your 75-second runs end sooner."
scene:
  type: table
  from: "iam-ops-lifecycle run on Windows: office-probe alice 100 on ws1, Task 1 solved, then Tasks 1 to 4"
tables:
  runs:
    columns: [row, defaults, Tasks 1-4]
    rows:
      - [new kinit, refused 2 s, refused 1 s]
      - [srv1 with ticket, STILL IN 115 s, refused 1 s]
      - [app1 session, STILL IN 115 s, refused 1 s]
      - [app1 sign-in, refused 2 s, refused 1 s]
      - [Wi-Fi, refused 2 s, refused 1 s]
      - [r1 new login, STILL IN 115 s, STILL IN 107 s]
      - [srv1 open SSH, STILL IN 115 s, never opened]
      - [r1 open SSH, STILL IN 115 s, STILL IN 107 s]
simulate:
  - caption: "The defaults: five ways in last the whole run."
    mark: {runs: {srv1 with ticket: {defaults: bad}, app1 session: {defaults: bad}, r1 new login: {defaults: bad}, srv1 open SSH: {defaults: bad}, r1 open SSH: {defaults: bad}}}
  - caption: "With Tasks 1 to 4, app1's open session ends within a second: the refresh of Task 3."
    mark: {runs: {app1 session: {Tasks 1-4: ok}}}
  - caption: "srv1 refuses her ticket within a second: SSSD now trusts its copy for only 60 s (Task 4)."
    mark: {runs: {srv1 with ticket: {Tasks 1-4: ok}}}
  - caption: "The open SSH session on srv1 never opened in this run: the copy still said disabled when office-probe re-enabled her. Caches delay re-enabling too."
    mark: {runs: {srv1 open SSH: {Tasks 1-4: warn}}}
  - caption: "Both r1 rows last in both runs. Task 5 (Part 5) closes the new login; the open session needs a person."
    mark: {runs: {r1 new login: {Tasks 1-4: bad}, r1 open SSH: {Tasks 1-4: bad}}}
```

The run with Tasks 1 to 4 solved printed:

```text
before: alice gets working sessions, the way a day at work leaves them
  srv1 over SSH with a ticket: REFUSED
  r1 (TACACS+): in
  the Wi-Fi (RADIUS): in
  app1 in a browser session: in
18:21:02 alice is disabled in the domain (userAccountControl 514). Trying again every few seconds for 100 s:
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

<details class="deeper"><summary>Going deeper: why srv1 refused her before the disable</summary>

One detail: `srv1` refused alice even *before* the disable. Task 1 had left her disabled, so office-probe
first enabled her, but SSSD still held its disabled copy for up to 60 seconds. A cache delays re-enabling
too. So the open srv1 session never opened.

The two r1 rows didn't move: this run came before Task 5, and no cache decides an open session.

</details>

<details class="deeper"><summary>Going deeper: the TGT lever in klist</summary>

With the TGT lever at 1 h, a fresh `kinit alice` and `klist` on `ws1` in this lab's capture:

```text
Valid starting     Expires            Service principal
12/25/26 23:58:30  12/26/26 00:58:30  krbtgt/AD.HARBOR.TEST@AD.HARBOR.TEST
	renew until 12/26/26 23:58:30
```

and back at Samba's default, ten hours:

```text
12/25/26 23:58:56  12/26/26 09:58:56  krbtgt/AD.HARBOR.TEST@AD.HARBOR.TEST
```

The `renew until` line is a second limit: the ticket can be renewed until then, a day here, whatever its
own lifetime. office-probe prints the end of the ticket it got in its setup lines, so two pinned runs show
the lever.

</details>

## Part 7 — The rest of the runbook: keys, jobs, tokens and device sessions

### The idea

Every setting so far makes a system ask `dc1` sooner. Some things a leaver leaves behind never ask at
all, or ask only when the account is used in a way the disable already blocks. A runbook has to list
them by name, system by system (`iam-primer`, Part 6):

- **SSH keys.** A key in `~/.ssh/authorized_keys` is a credential that lives on the server. SSSD's account
  check still refuses it once it reads her as disabled; a key on a local account would keep working.
- **Scheduled jobs.** A crontab keeps running a person's commands with nobody signed in (crontab(1)).
- **Offline tokens.** A mail or phone app keeps a refresh token that Keycloak marks as offline: it
  outlives the browser session. The Keycloak admin interface can "Revoke consent and offline tokens for
  particular client from user" (the Keycloak Admin Representational State Transfer (REST)
  Application Programming Interface (API)).
- **Device sessions.** On `r1`, `show system aaa authentication session` lists who is logged in, and
  `tools system disconnect session-id ID` ends one (SR Linux, Securing access).

alice set up the first three this morning: her key and a crontab job on `srv1`, and an offline token for
the office's mail app on `ws1`.

```show
title: "What the disable doesn't reach"
text: "Step through the four leftovers of a leaver, where each one lives, and the command that ends it."
simplifies: "One of each; a real person may have several keys, jobs and apps. Values come from the lab's configs (alice's morning on ws1); your run shows its own."
scene:
  type: table
  from: "iam-ops-lifecycle configs: ws1.sh (alice-morning), idp.sh (mailapp)"
tables:
  leftovers:
    columns: [leftover, lives on, "asks dc1?", end it with]
    rows:
      - [SSH key, "srv1, her home", "only through SSSD's check", "rm authorized_keys"]
      - [cron job, "srv1, her crontab", "only through SSSD's check", "crontab -r -u"]
      - [offline token, "idp, mailapp", "at each refresh", "delete consents/mailapp"]
      - [CLI session, "r1", "never, once open", "tools system disconnect"]
simulate:
  - caption: "Her key and her job live on srv1. Once SSSD reads her as disabled they stop working, but they stay, ready for the day the account is enabled again."
    mark: {leftovers: {SSH key: {"asks dc1?": warn}, cron job: {"asks dc1?": warn}}}
  - caption: "Her mail app's offline token lives at Keycloak. Keycloak checks her at each refresh, so today it is refused; enabled again, it would work again without a password."
    mark: {leftovers: {offline token: {"asks dc1?": warn}}}
  - caption: "A session already open on r1 asked once, at login. Only a person ends it, or r1's idle timeout."
    mark: {leftovers: {CLI session: {"asks dc1?": bad}}}
  - caption: "The runbook ends each one where it lives, so a later enable, by mistake or for a rehire, brings back nothing."
    mark: {leftovers: {SSH key: {end it with: ok}, cron job: {end it with: ok}, offline token: {end it with: ok}, CLI session: {end it with: ok}}}
```

<details class="deeper"><summary>Going deeper: why sshd checks the account for a key login too</summary>

With `UsePAM yes`, sshd runs "PAM account and session module processing for all authentication types"
(sshd_config(5)), keys included, so `pam_sss` asks SSSD whether alice may log in. A key in a shared or
local account, which no directory check covers, would keep working after her disable.

</details>

**Predict.** alice is disabled. Her mail app tries to refresh its offline token at Keycloak. Refused, or
accepted? And if somebody enables her account again by mistake tomorrow?

**Task 6.** On `srv1`, find and remove alice's key and her crontab:

```bash on:srv1
h=$(getent passwd alice@ad.harbor.test | cut -d: -f6); echo $h
ls -la $h/.ssh/
crontab -l -u alice@ad.harbor.test
rm $h/.ssh/authorized_keys
crontab -r -u alice@ad.harbor.test
```

- `getent passwd USER | cut -d: -f6`: her home folder, the sixth field of her account line (passwd(5)).
- `crontab -l -u USER`: list that user's crontab; `-r` removes it (crontab(1)).

On `idp`, list her sessions and her offline sessions for the mail app, sign her out of every session, and
revoke the mail app's offline token:

```bash on:idp
id=$(kcadm.sh get users -r harbor -q username=alice -q exact=true --fields id --format csv --noquotes)
c=$(kcadm.sh get clients -r harbor -q clientId=mailapp --fields id --format csv --noquotes)
kcadm.sh get users/$id/sessions -r harbor
kcadm.sh get users/$id/offline-sessions/$c -r harbor
kcadm.sh create users/$id/logout -r harbor
kcadm.sh delete users/$id/consents/mailapp -r harbor
kcadm.sh get users/$id/offline-sessions/$c -r harbor
```

- `get users/ID/sessions`: "Get sessions associated with the user"; `offline-sessions/CLIENT` the offline
  ones for one client (Keycloak Admin REST API).
- `create users/ID/logout`: "Remove all user sessions associated with the user".
- `delete users/ID/consents/mailapp`: "Revoke consent and offline tokens for particular client from user".

On `r1`, the router's sessions: whose they are, and how one is ended. office-probe keeps a session of
alice's open on `r1` while it runs; start one in another terminal (`office-probe alice 60` on `ws1`) to
see it here:

```bash on:r1
show system aaa authentication session
```

- `show system aaa authentication session`: the users logged in now, with a session ID each (SR Linux).
  `tools system disconnect session-id ID` ends one.

### What happened

Before Task 6, on `srv1`, the key and the job alice left this morning (key cut short):

```text
/home/alice@ad.harbor.test
-rw------- 1 alice@ad.harbor.test domain users@ad.harbor.test   91 Dec 25 23:19 authorized_keys
ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIDQhDjr7a4t8Mi/bRMxdTujz
*/10 * * * * date >> $HOME/notes-sync.log
```

On `idp`, her browser sessions were already gone (`[ ]`), but the mail app's offline session wasn't
(trimmed):

```text
[ {
  "username" : "alice",
  "ipAddress" : "10.60.0.31",
  "clients" : { "ec4aa283-9a39-43ba-8ec1-d99c4257c7a6" : "mailapp" },
  …
} ]
```

The answer to the prediction, from `ws1`: while she is disabled, Keycloak refuses the refresh of her
offline token:

```text
{"error":"invalid_grant","error_description":"User disabled"}
```

<details class="deeper"><summary>Going deeper: the token after Task 6, and r1's session table</summary>

So the token is harmless only as long as she stays disabled. After Task 6, the capture enabled alice for a
moment and tried the same refresh again:

```text
{"error":"invalid_grant","error_description":"Offline user session not found"}
```

The token is gone for good, and so are the key and the job (`crontab -l` says `no crontab for
alice@ad.harbor.test`). On `r1`, the session table while an office-probe run held two of alice's logins
(columns trimmed):

```text
  | ID | User name | Service name | Authentication method | Priv-lvl | Remote host |        Login time        |   Role    |
  | 67 | alice     | srlinux-cli  | tac                   | 1        | 10.60.0.31  | 2026-12-25T23:50:10.270Z | netviewer |
  | 68 | alice     | srlinux-cli  | tac                   | 1        | 10.60.0.31  | 2026-12-25T23:50:10.437Z | netviewer |
  | 69 | root*     | srlinux-cli  |                       |          |             | 2026-12-25T23:50:16.490Z |           |
```

`tools system disconnect session-id 67` would end the first. Nothing else ends it before r1's own idle
timeout: `info /system aaa authentication` on this `r1` shows `idle-timeout 7200`, two hours.

</details>

### The runbook

The measurements give the order. Each step closes what the one before can't:

1. **Disable on `dc1`** (Task 1): new sign-ins that ask `dc1` end at once (KDC, Keycloak, RADIUS).
2. **End app sessions**: with the refresh (Task 3), `app1` ends hers within seconds.
3. **Expire caches**: SSSD's copies (Task 4) and `tacacs1`'s answers (Task 5).
4. **End open sessions**: her processes on `srv1` (Task 4), her login on `r1` (`tools system disconnect`).
5. **Remove what stays behind** (Task 6): SSH keys, scheduled jobs, offline tokens; sign her out at the
   identity provider.
6. **Check what never asks `dc1`**: local accounts and shared secrets (`iam-primer`, Part 6).

Disable comes first because it stops new ways in while you close the old ones.

```quiz
question: "Why does the runbook disable alice on dc1 before it ends her open sessions?"
choices:
  - text: "Otherwise she could sign in again right after a session is ended"
    correct: true
    why: "While her account is enabled, ending a session only makes her sign in again. The disable stops new sign-ins first."
  - text: "Ending a session needs the account to be disabled"
    why: "pkill ends processes of any user; the order is about not leaving a way back in."
  - text: "The disable ends the sessions by itself"
    why: "Part 2 measured the opposite: open sessions stayed open."
```

## Summary

- Disabling an account sets one bit in its flags: 512 becomes 514. Nothing is deleted, and a new Kerberos
  sign-in is refused at once.
- You measured each way back in. The ones that ask the domain controller at the moment of the try closed
  within seconds; the ones that trust something accepted earlier stayed open.
- The web app trusted its own session until you made it refresh its token at Keycloak and end the session
  when the refresh fails.
- The Linux server let her in because SSSD's copy of her account still said enabled. A shorter cache
  lifetime affects only new or expired entries, so the existing copy has to be expired by hand.
- The TACACS+ server kept answers of its own for two minutes. With that cache off, a new router login is
  refused within seconds.
- Shorter cache lifetimes don't close a terminal that is already open. Ending it is a step of its own.
- Keys, scheduled jobs and offline tokens stay behind after a disable, and work again if the account is ever
  enabled. The runbook removes each one where it lives.
- The disable comes first, so that there is no way back in while the rest is closed.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Account flags (user account control) | the number on an AD account whose bits say, among other things, that it is disabled | Disabled, in one bit |
| Ticket-granting ticket (TGT) | the ticket a person gets at sign-in and uses to ask for others | Who asks dc1, and when |
| Cached credential | something a system already accepted and keeps using without asking | Who asks dc1, and when |
| Token refresh | the app asks Keycloak for a new access token, and Keycloak checks the person again | Part 3 — app1 asks Keycloak again |
| Entry cache timeout | how long SSSD trusts its copy of a user before it asks the domain again | Part 4 — srv1: SSSD's copy, and the terminal she left open |
| Account step | the PAM check, after authentication, of whether the account may log in | Part 4 — srv1: SSSD's copy, and the terminal she left open |
| MAVIS cache | tac_plus-ng's own store of directory answers, 120 seconds by default | Part 5 — tacacs1: the router's cached answers |
| Offline token | a refresh token for an app that outlives the browser session | Part 7 — The rest of the runbook: keys, jobs, tokens and device sessions |
| Leaver runbook | the ordered list of steps that ends a person's access, system by system | The runbook |

## Verify

```bash
labctl check iam-ops-lifecycle
```

## Security lens

- **Disable first, then close.** **Threat:** a leaver who signs in again while you end her sessions.
  **Defense:** disable on `dc1` first; check with `samba-tool user show alice --attributes=userAccountControl`.
- **Long caches are long access.** Keep each lifetime short where it matters, at the cost of more
  requests to `dc1` and Keycloak.
- **Open sessions need a person.** **How you'd notice:** `ps -u alice@ad.harbor.test` on each server
  after a leaver. **Defense:** end them in the runbook; on network devices, end the login sessions too.
- **Keep the history.** Disable, don't delete: the next lab, `iam-ops-audit`, reads who did what. The National Institute of Standards and
  Technology (NIST) Special Publication (SP) 800-53, control AC-2, asks for account changes to follow termination (`iam-primer`, Part 1).

## Further consideration

1. RADIUS asks `dc1` at every request, so it refused at once. What does that cost `dc1` in an office with
   500 people on the Wi-Fi, and what would a cache on `radius1` change about this lab's result?
2. No task in this lab ends the open login on `r1`; Part 7 shows how one is listed and ended. What would
   your runbook say for every router in a larger network?

## Reference

- [UserAccountControl property flags (Microsoft Learn)](https://learn.microsoft.com/en-us/troubleshoot/windows-server/active-directory/useraccountcontrol-manipulate-account-properties):
  `ACCOUNTDISABLE` 2, `NORMAL_ACCOUNT` 512, a disabled user is 514 (Concepts, Part 1)
- [samba-tool(8) (samba.org)](https://www.samba.org/samba/docs/current/man-html/samba-tool.8.html):
  `user disable`, `user show --attributes` (Part 1)
- [RFC 4120 §3.2.2, §7.5.9](https://www.rfc-editor.org/rfc/rfc4120.html): clients reuse tickets until they
  expire; `KDC_ERR_CLIENT_REVOKED` (Concepts, Part 1)
- [mod_auth_openidc, auth_openidc.conf](https://github.com/OpenIDC/mod_auth_openidc/blob/master/auth_openidc.conf):
  `OIDCRefreshAccessTokenBeforeExpiry`, `logout_on_error`, `authenticate_on_error`,
  `OIDCSessionMaxDuration` 8 hours (Concepts, Parts 2, 3)
- [Keycloak Server Administration Guide (keycloak.org)](https://www.keycloak.org/docs/latest/server_admin/index.html):
  LDAP user federation, read-only edit mode, cache policy, access token lifespan (Concepts, Part 3)
- [Keycloak source, Constants.java](https://github.com/keycloak/keycloak/blob/main/server-spi-private/src/main/java/org/keycloak/models/Constants.java):
  access token lifespan 300 s for a new realm (Part 3)
- [sssd.conf(5)](https://manpages.debian.org/trixie/sssd-common/sssd.conf.5.en.html): `entry_cache_timeout`
  5400, in the domain section; a changed timeout only affects new or expired entries (Part 4)
- [sssd-ldap(5)](https://manpages.debian.org/trixie/sssd-ldap/sssd-ldap.5.en.html):
  `ldap_account_expire_policy = ad`, access allowed if the second bit is not set (Part 4)
- [sss_cache(8)](https://manpages.debian.org/trixie/sssd-tools/sss_cache.8.en.html): `-u`, `-E` (Part 4)
- [sssctl(8)](https://manpages.debian.org/trixie/sssd-tools/sssctl.8.en.html): `user-checks` (Part 4)
- [pkill(1)](https://manpages.debian.org/trixie/procps/pkill.1.en.html): `-u`, signals (Part 4)
- [FreeRADIUS 3.2.7, LDAP authentication](https://www.freeradius.org/documentation/freeradius-server/3.2.7/concepts/modules/ldap/authentication.html):
  AD doesn't return passwords, so PAP is checked by a bind as the user (Part 2)
- [RFC 2865](https://www.rfc-editor.org/rfc/rfc2865.html): RADIUS Access-Request, Accept and Reject (Part 2)
- [RFC 8907](https://www.rfc-editor.org/rfc/rfc8907.html): TACACS+ authentication (Part 2)
- [tac_plus-ng manual at the commit in the lab image (github.com/MarcJHuber/event-driven-servers, 5c1a5bcd)](https://github.com/MarcJHuber/event-driven-servers/blob/5c1a5bcd8bcdbb7b5182dc1c3e9f237e9c33b546/tac_plus-ng/doc/manual.xml):
  User back-end options, `mavis cache timeout` ("Cache MAVIS authentication data", "Default is 120
  seconds"), and the note on caches and password changes, with `mavis cache timeout = 0` (Parts 2 and 5)
- [NIST SP 800-53 Rev. 5 (csrc.nist.gov)](https://csrc.nist.gov/pubs/sp/800/53/r5/upd1/final): AC-2
  account management on termination (Security lens)
- [RFC 4120 §3.3.3.1](https://www.rfc-editor.org/rfc/rfc4120.html#section-3.3.3.1) again: tickets valid until
  their normal expiry, needing no interaction with the KDC (Introduction, Concepts)
- [Saltzer, J. H. and Schroeder, M. D., The Protection of Information in Computer Systems, Proceedings of
  the IEEE 63(9), 1975 (web.mit.edu)](https://web.mit.edu/Saltzer/www/publications/protection/Basic.html):
  §I.A.3, complete mediation and remembered results of authority checks (Introduction, Concepts)
- [RFC 6750 §5.3](https://www.rfc-editor.org/rfc/rfc6750.html#section-5.3): short-lived bearer tokens, one hour
  or less (Part 3)
- [Samar, V. and Schemers, R., Unified Login with Pluggable Authentication Modules (PAM), Open Software
  Foundation RFC 86.0, October 1995 (kernel.org)](https://www.kernel.org/pub/linux/libs/pam/pre/doc/rfc86.0.txt.gz):
  §4, the four areas and the account check (Part 4)
