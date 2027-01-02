# Running the identity provider

## Introduction

**What running an identity provider means.** Every sign-in of the office now goes through one server,
Keycloak, the identity provider (IdP). Running it well means more than keeping it up: recording who
signed in and who changed what, resisting password guessing, keeping a backup that restores, protecting
its traffic, and reaching only the networks it must.

**The problem it solves.** `sso-primer` Part 9 compared the IdP to the office's main door. The same design
that gives one sign-in for every app also means that a password guessed at the IdP, or a client changed
there, reaches every app behind it. So the IdP gets the care of the most important server in the office,
first.

**Where it came from.** `sso-primer` told Keycloak's story in short. Keycloak itself was created by Bill Burke and Stian Thorgersen in 2014, and in April 2023 the Cloud
Native Computing Foundation (CNCF) accepted it as an incubating project ([CNCF blog, Keycloak joins CNCF
as an incubating project](https://www.cncf.io/blog/2023/04/11/keycloak-joins-cncf-as-an-incubating-project/)).

**Where this lab fits.** This is the seventh and last lab of the `sso-web` series, after `sso-web-logout`.
Here Keycloak gets events, brute-force lockout, a password policy, a backup and a restore, and a check of
which addresses belong on the network. `sso-troubleshooting` comes next, and reads the events this lab
turns on.

## Before you start

- `sso-web-logout`: the step before this one. Keycloak, the office's identity provider (IdP), signs
  people in to app1 (OpenID Connect) and app2 (Security Assertion Markup Language, SAML), with a one-time code on app1's admin pages, and
  sessions end everywhere. This lab starts with all of that in place.
- `sso-web-tokens`: the client `batch1`, Harbor's nightly job, which this lab deletes and restores.

**Lab credentials** (lab-only test values): `alice` / `Alice-2026`, `bob` / `Bob-2026`, `carol` /
`Carol-2026`; Keycloak's administrator in the realm `master`, `admin` / `Admin-Lab-2026`; `batch1`'s client
secret `batch1-Lab-Secret-2026`. `kcadm.sh` on `idp` is already signed in as the administrator.

**On Windows.** The browser sign-ins work as on a Mac, through `vm\up.ps1`'s localhost relay, which is on by
default: this lab's pages always open at their `<lab>--<node>--<port>.localhost:8081` address, the one
Keycloak and the apps have on file. With the relay off (`-NoLocalhost`) those addresses don't reach the
virtual machine (VM), so do the sign-ins with `pyite-sso-walk` on `ws1`, which takes the same steps a
browser takes and prints them.

## Scenario

Every Harbor app now depends on Keycloak. If it is attacked, misconfigured or lost, nobody signs in
anywhere. Today you run it the way a service that matters is run: it records who signed in and who changed
what, it locks an account that is being guessed at, it asks for longer passwords, its settings are backed
up and a lost client is restored, it asks for HTTP Secure (HTTPS), the Hypertext Transfer Protocol (HTTP) over
Transport Layer Security (TLS), where the network can't be trusted. You also settle which of its addresses belong on the network at all.

| Node | Role today |
|---|---|
| `idp` | Keycloak 26.8.4, realm `harbor`, at `10.50.0.10`: port 8080 for people and apps, port 9000 for its health checks |
| `app1` | the intranet, at `10.50.0.21` |
| `ws1` | a staff workstation at `10.50.0.31`, with `pyite-sso-walk`, `curl` and `jq`; today also the administrator's desk |

## Concepts for this lab

### What an identity provider adds to the risk

An identity provider is a single point for every sign-in. That is its value and its risk: whoever
guesses a password at Keycloak, or changes a client there, reaches every app behind it.

So the questions a
security team asks of any important server are asked of it first: can we see what happened (events), does
it resist guessing (brute-force detection, password policy), can we get it back (backups), is its traffic
protected (TLS, which Keycloak's settings still call SSL, Secure Sockets Layer), and is it reachable only where it must
be (hostname, the paths a reverse proxy exposes).

Keycloak's Server Administration Guide is where the settings below, and their defaults, are documented.

### Keycloak's own words

| Setting | Where | What it does |
|---|---|---|
| events, admin events | realm, `events/config` | keep sign-ins and failures (`LOGIN`, `LOGIN_ERROR`, …), and every change made through the admin interface, for `eventsExpiration` seconds |
| brute-force detection | realm, `bruteForceProtected`, `failureFactor` | after that many failed sign-ins, lock the user for a while (or for good) |
| password policy | realm, `passwordPolicy` | rules a new password must meet, such as `length(12)` |
| Require SSL | realm, `sslRequired` | `all`, `external` or `none`: which requests must use HTTPS |
| hostname | server, `KC_HOSTNAME` | the address Keycloak puts in tokens and pages, whatever address a request used |

All but the last are realm settings, changed while Keycloak runs. The hostname is a server option, set
when it starts (Keycloak Server Administration Guide; Keycloak Configuring the hostname).

## Part 1 — Events: who signed in, who changed what

### The idea

Keycloak can keep two kinds of record (Server Administration Guide, "Configuring auditing to track
events"). **User events** are sign-ins, failed sign-ins, code-to-token exchanges, logouts and more, each
with the user, the client and the address it came from. **Admin events** are the changes made through the
admin interface: which resource, which operation (`CREATE`, `UPDATE`, `DELETE`, `ACTION`), and, with
details on, the new representation. Both are off in this realm, so until now nothing kept them.

Turned
on, they are stored in Keycloak's database, so they need a retention time, `eventsExpiration`, in seconds.

```show
title: "What Keycloak records once events are on"
text: "Step through a good sign-in, a failed one, and an admin change, and the event each leaves."
simplifies: "Each event is trimmed to its type, error and resource; Keycloak also keeps the time, the user's id, the client and the session."
scene:
  type: table
  from: "sso-web-keycloak-ops: kcadm.sh get events and get admin-events on idp"
tables:
  "events in realm harbor":
    columns: [type or operation, kind, details]
    rows: []
simulate:
  - caption: "alice signs in to app1: a LOGIN event, with the client app1 and ws1's address."
    tables: {"events in realm harbor": {set: [["LOGIN", "user", "client app1, 10.50.0.31"]]}}
  - caption: "Someone types a wrong password for alice: a LOGIN_ERROR, with the reason."
    tables: {"events in realm harbor": {set: [["LOGIN_ERROR", "user", "invalid_user_credentials"]]}}
    mark: {"events in realm harbor": {LOGIN_ERROR: warn}}
  - caption: "The administrator changes the realm: an admin event, UPDATE on the REALM."
    tables: {"events in realm harbor": {set: [["UPDATE", "admin", "resource REALM"]]}}
  - caption: "Outcome: every sign-in and every change now leaves a record, for a week."
```

**Predict.** Events were off until now. What can you find out today about yesterday's failed sign-ins?

**Task 1.** On `idp`, turn on user and admin events, kept for a week, then look at the setting:

```bash on:idp
kcadm.sh update events/config -r harbor -s eventsEnabled=true -s eventsExpiration=604800 \
  -s adminEventsEnabled=true -s adminEventsDetailsEnabled=true
kcadm.sh get events/config -r harbor
```

- `eventsEnabled` keeps user events; `eventsExpiration=604800` is seven days in seconds.
- `adminEventsEnabled` keeps admin events; `adminEventsDetailsEnabled` keeps what each change set.
- `eventsListeners` (in the answer) is where else events go: `jboss-logging` writes them to Keycloak's log.

On `ws1`, sign alice in once, and try a wrong password for her:

```bash on:ws1
pyite-sso-walk --user alice --password Alice-2026 --totp-file /root/alice.totp http://sso-web--app1--80.localhost:8081/whoami | tail -1 | cut -c1-80
pyite-sso-walk --user alice --password wrong http://sso-web--app1--80.localhost:8081/whoami | grep refused
```

On `idp`, read the events:

```bash on:idp
kcadm.sh get events -r harbor --fields type,clientId,ipAddress,error -q max=4
```

### What happened

In a capture run, the newest events first:

```text
[ {
  "type" : "LOGIN_ERROR",
  "clientId" : "app1",
  "ipAddress" : "10.50.0.31",
  "error" : "invalid_user_credentials"
}, {
  "type" : "CODE_TO_TOKEN",
  "clientId" : "app1",
  "ipAddress" : "10.50.0.21"
}, {
  "type" : "LOGIN",
  "clientId" : "app1",
  "ipAddress" : "10.50.0.31"
} ]
```

Three events for two walks, read from the bottom up. `LOGIN` from `10.50.0.31`, `ws1`: alice's password
was right and Keycloak issued a code. `CODE_TO_TOKEN` from `10.50.0.21`: that is `app1`, trading the code
on the back channel, so the address is the app's, not alice's.

`LOGIN_ERROR` from `ws1`, with the reason
`invalid_user_credentials`: the wrong password. That last line is what the page never tells the person,
and what an investigation needs: who, from where, to which app, and why it failed.

```quiz
question: "Why does an events setting need an expiration?"
choices:
  - text: "Events are kept in Keycloak's database, which would grow without end, and they hold personal data (who signed in, from where)"
    correct: true
    why: "eventsExpiration removes old events; how long to keep them is a decision about audit needs and privacy."
  - text: "Keycloak stops recording when the time is up"
    why: "It keeps recording; only events older than the expiration are removed."
  - text: "Expired events move to the admin events"
    why: "The two kinds are kept separately; expiry removes events."
```

## Part 2 — Guessing passwords: lockout, and a password policy

### The idea

A sign-in form is open to anyone who can reach it, so someone can try one password after another.
**Brute-force detection** counts a user's failed sign-ins; at `failureFactor` failures it locks the user,
by default for a while that grows with each lockout (`waitIncrementSeconds`, up to `maxFailureWaitSeconds`),
or for good (`permanentLockout`) (Server Administration Guide, "Brute force attacks").

This realm already
has it on, with Keycloak's default of 30 failures; Harbor wants 5. A locked user gets the same message as
a wrong password, so the person guessing learns nothing. The guide names the downside too: anyone who
knows a username can lock its owner out.

A **password policy** makes guesses less likely to succeed in the first place, and applies whenever a
password is set: `length(12)` asks for at least 12 characters, `notUsername` refuses the username itself.
The National Institute of Standards and Technology (NIST), in Special Publication (SP) 800-63B
§3.1.1.2, asks for at least 15 characters for a password "used as a single-factor authentication
mechanism", and at least 8 for one used only with a second factor.

Harbor's 12 fits its
admin pages, which also ask for a code; its password-only sign-ins (`sso-web-mfa`, Part 4) would need 15.

**Where the two sources part ways.** NIST also says a verifier shall not impose other composition rules,
such as requiring a mix of character types, and shall not require periodic password changes, only a change
on evidence of compromise ([SP 800-63B §3.1.1.2](https://pages.nist.gov/800-63-4/sp800-63b.html)).
Keycloak's guide, in its chapter on mitigating security threats, still advises "a complex password
policy" to force users to choose complex passwords.

Two more facts from the guide matter on day one: a new policy is enforced for
new users only, so existing users aren't affected until they are made to update their passwords, and Keycloak never
stores passwords in clear text, hashing them with Argon2 by default outside Federal Information
Processing Standards (FIPS) deployments (Keycloak Server Administration Guide, Password policies).

**How many failures?** NIST sets the ceiling: a verifier shall limit consecutive failed attempts with
one authenticator to no more than 100, and may set lower limits (SP 800-63B §3.2.2). Harbor's 5 and
Keycloak's 30 are both inside it.

For the lockout's own downside, the guide suggests intrusion prevention
software pointed at Keycloak's log, which records every login failure and the client's Internet Protocol
(IP) address, so the software can block those addresses at the firewall (Server Administration Guide,
"Downside of Keycloak brute force detection").

```show
title: "Five wrong passwords for bob, then the right one"
text: "Step through what the person guessing sees, and what Keycloak records."
simplifies: "The five failures are one row; each is its own LOGIN_ERROR."
scene:
  type: table
  from: "sso-web-keycloak-ops: pyite-sso-walk as bob on ws1, kcadm.sh get events and attack-detection on idp"
tables:
  "bob's sign-ins":
    columns: [password, the form says, "LOGIN_ERROR, error"]
    rows: []
simulate:
  - caption: "Five wrong passwords: refused each time."
    tables: {"bob's sign-ins": {set: [["5 wrong ones", "Invalid username or password.", "invalid_user_credentials"]]}}
  - caption: "Then bob's right password. The form says the same as before; the event says why."
    tables: {"bob's sign-ins": {set: [["5 wrong ones", "Invalid username or password.", "invalid_user_credentials"], ["the right one", "Invalid username or password.", "user_temporarily_disabled"]]}}
    mark: {"bob's sign-ins": {"the right one": warn}}
  - caption: "The help desk clears bob's failures; he can sign in again."
    tables: {"bob's sign-ins": {set: [["5 wrong ones", "Invalid username or password.", "invalid_user_credentials"], ["the right one", "Invalid username or password.", "user_temporarily_disabled"], ["after clearing", "(signed in)", "LOGIN"]]}}
    mark: {"bob's sign-ins": {"after clearing": ok}}
  - caption: "Outcome: guessing stops after five tries, and only the events say who was locked."
```

**Predict.** bob is locked. Does the person guessing find out that the fifth guess locked him?

**Task 2.** On `idp`, read the realm's brute-force settings, then set Harbor's: 5 failures, and a password
policy:

```bash on:idp
kcadm.sh get realms/harbor --fields bruteForceProtected,failureFactor,permanentLockout,waitIncrementSeconds,maxFailureWaitSeconds,passwordPolicy
kcadm.sh update realms/harbor -s bruteForceProtected=true -s failureFactor=5 -s 'passwordPolicy=length(12) and notUsername'
kcadm.sh set-password -r harbor --username carol --new-password Short-1
```

- `failureFactor` is the guide's "Max login failures".
- `passwordPolicy` joins rules with `and`. The last line tries a 7-character password for carol: it must be
  refused, and carol's password stays as it was.

On `ws1`, guess at bob five times, then use his right password:

```bash on:ws1
for i in 1 2 3 4 5; do pyite-sso-walk --user bob --password Wrong-$i http://sso-web--app1--80.localhost:8081/whoami 2>&1 | grep refused; done
pyite-sso-walk --user bob --password Bob-2026 --totp-file /root/bob.totp http://sso-web--app1--80.localhost:8081/whoami | grep -E 'refused|^final' | cut -c1-90
```

On `idp`, see why, and clear bob's lockout as the help desk would:

```bash on:idp
id=$(kcadm.sh get users -r harbor -q username=bob -q exact=true --fields id --format csv --noquotes)
kcadm.sh get "attack-detection/brute-force/users/$id" -r harbor
kcadm.sh get events -r harbor -q type=LOGIN_ERROR -q max=2 --fields error
kcadm.sh delete "attack-detection/brute-force/users/$id" -r harbor
kcadm.sh get "attack-detection/brute-force/users/$id" -r harbor
```

- `attack-detection/brute-force/users/<id>` is Keycloak's failure count for bob; `delete` clears it.

### What happened

In a capture run, the realm after Task 2's update, bob's walks, and what Keycloak held about him
(the six `refused` lines are the five wrong passwords and then the right one):

```text
{
  "bruteForceProtected" : true,
  "permanentLockout" : false,
  "maxFailureWaitSeconds" : 900,
  "minimumQuickLoginWaitSeconds" : 60,
  "waitIncrementSeconds" : 60,
  "quickLoginCheckMilliSeconds" : 1000,
  "failureFactor" : 5,
  "passwordPolicy" : "length(12) and notUsername"
}
   page: the sign-in form again: refused (Invalid username or password.)
   … (four more, the same)
   page: the sign-in form again: refused (Invalid username or password.)
final: 200 at http://sso-web--idp--8080.localhost:8081/realms/harbor/login-actions/authent…

{
  "failedLoginNotBefore" : 1798259069,
  "numFailures" : 2,
  "numTemporaryLockouts" : 0,
  "disabled" : true,
  "numSecondaryAuthFailures" : 0,
  "lastIPFailure" : "10.50.0.31",
  "lastFailure" : 1798259009568
}[ {
  "error" : "user_temporarily_disabled"
}, {
  "error" : "user_temporarily_disabled"
} ]
```

In an earlier run, `set-password` for carol answered `Invalid password: minimum length 12.
[invalidPasswordMinLengthMessage]`: the policy refused the short password.

bob's right password was refused with the same words as the wrong ones. Keycloak had locked him, and its
events say so where the page does not: `user_temporarily_disabled`. The lock came sooner than five
failures: `numFailures` is 2.

The walks guess faster than a person types, and the realm's
`quickLoginCheckMilliSeconds` is 1000: two failures less than a second apart lock the account at once, for
`minimumQuickLoginWaitSeconds`, 60 seconds. `failedLoginNotBefore` is exactly 60 seconds after
`lastFailure` (one in seconds, the other in milliseconds). After the `delete`, every count is back to 0 and
`disabled` is false.

```quiz
question: "Why does Keycloak show a locked user the same message as a wrong password?"
choices:
  - text: "So the person guessing can't tell a lockout from a wrong guess, or learn which usernames exist"
    correct: true
    why: "A different message would confirm the account and the lockout to the attacker; the real reason goes to the events."
  - text: "Because Keycloak doesn't know the account is locked at that point"
    why: "It knows: the event says user_temporarily_disabled."
  - text: "Because the password was wrong"
    why: "bob's last password was right; the lock refused it."
```

## Part 3 — Back up the realm, restore a client

### The idea

Everything this series built in Keycloak, clients, mappers, groups, roles, flows, lives in Keycloak's
database. A client deleted by mistake takes every app that uses it down. A **partial export**
(`POST /admin/realms/{realm}/partial-export`) writes the realm's settings, and on request its clients,
groups and roles, to JSON (JavaScript Object Notation), without users; a **partial import** loads such a
file into a running realm, and says per resource what it skipped, added or overwrote (Keycloak Admin REST API; that is, a Representational State
Transfer application programming interface).

The export leaves secrets out: it writes a mask in their place.

A full backup, users and secrets
included, is a backup of Keycloak's database, or `kc.sh export` (Keycloak "Importing and exporting
realms").

```show
title: "batch1, deleted and restored"
text: "Step through the backup, the mistake, and the restore."
simplifies: "The import's answer is trimmed to its counts; it lists every resource."
scene:
  type: ladder
  from: "sso-web-keycloak-ops: kcadm.sh partial-export and partialImport on idp, curl as batch1 on ws1"
  parties: [{adm: "the administrator"}, {kc: "Keycloak"}, {job: "batch1"}]
simulate:
  - caption: "The administrator exports the realm's clients, groups and roles to /root/harbor-backup.json."
    send: [{from: adm, to: kc, label: "partial-export: clients, groups, roles"}, {from: kc, to: adm, label: "JSON, secrets masked"}]
  - caption: "batch1 is deleted by mistake. The nightly job can't get a token."
    send: [{from: adm, to: kc, label: "DELETE clients/<batch1>"}]
    mark: {kc: {text: "no batch1", tone: warn}}
  - caption: "The partial import adds what is missing and skips what is there."
    send: [{from: adm, to: kc, label: "partialImport, ifResourceExists=SKIP"}, {from: kc, to: adm, label: "added 2, skipped the rest"}]
    mark: {kc: {text: "batch1 back", tone: ok}}
  - caption: "batch1 is back, but its secret came from the backup's mask. The job's secret is refused until it is set again."
    send: [{from: job, to: kc, label: "client_credentials, the old secret"}, {from: kc, to: job, label: "unauthorized_client", color: "#c92a2a"}]
  - caption: "Outcome: the settings came back from the file; the secrets have to come from somewhere safer."
```

**Predict.** The backup was made before batch1 was deleted. What will the admin events show about the
deletion?

**Task 3.** On `idp`, back up the realm's clients, groups and roles, and look at what the file holds:

```bash on:idp
kcadm.sh create "partial-export?exportClients=true&exportGroupsAndRoles=true" -r harbor -o > /root/harbor-backup.json
wc -c /root/harbor-backup.json
grep -o '"clientId" : "[^"]*"' /root/harbor-backup.json
grep -c '"secret" : "\*\*\*\*\*\*\*\*\*\*"' /root/harbor-backup.json
```

- `create "partial-export?…"` is the POST; `-o` prints Keycloak's answer, here the JSON, into the file.
- The last `grep` counts the secrets the file holds as `**********`.

Delete `batch1`, restore it from the file, and read the admin events:

```bash on:idp
id=$(kcadm.sh get clients -r harbor -q clientId=batch1 --fields id --format csv --noquotes)
kcadm.sh delete "clients/$id" -r harbor
kcadm.sh create partialImport -r harbor -s ifResourceExists=SKIP -o -f /root/harbor-backup.json | head -4
kcadm.sh get clients -r harbor -q clientId=batch1 --fields id,clientId,serviceAccountsEnabled
kcadm.sh get admin-events -r harbor --fields operationType,resourceType,resourcePath -q max=3
```

- `-f` sends the file as the body; `-s ifResourceExists=SKIP` adds a field to it: leave what already
  exists alone. `OVERWRITE` would replace it, `FAIL` would stop.

On `ws1`, let the job try its secret, then on `idp` give `batch1` its secret again, and try once more:

```bash on:ws1
curl -s -u batch1:batch1-Lab-Secret-2026 -d grant_type=client_credentials http://idp:8080/realms/harbor/protocol/openid-connect/token | cut -c1-100; echo
```

```bash on:idp
id=$(kcadm.sh get clients -r harbor -q clientId=batch1 --fields id --format csv --noquotes)
kcadm.sh update "clients/$id" -r harbor -s secret=batch1-Lab-Secret-2026
```

```bash on:ws1
curl -s -u batch1:batch1-Lab-Secret-2026 -d grant_type=client_credentials http://idp:8080/realms/harbor/protocol/openid-connect/token | jq '{token_type, expires_in}'
```

### What happened

In a capture run, the export (file size, the client IDs it holds, the masked secrets), the import, the
admin events, and the job's two tries:

```text
95846 /root/harbor-backup.json
"clientId" : "account"
"clientId" : "account-console"
"clientId" : "admin-cli"
"clientId" : "api1"
"clientId" : "app1"
"clientId" : "batch1"
"clientId" : "broker"
"clientId" : "http://sso-web--app2--80.localhost:8081/mellon/metadata"
"clientId" : "realm-management"
"clientId" : "security-admin-console"
4

{
  "overwritten" : 0,
  "added" : 2,
  "skipped" : 43,
[ {
  "operationType" : "CREATE",
  "resourceType" : "REALM",
  "resourcePath" : "clients/fd4c2775-7e00-42a6-b19f-0a898dc18b8d"
}, {
  "operationType" : "CREATE",
  "resourceType" : "REALM",
  "resourcePath" : "users/cc1680f1-b3b4-4e1d-81a6-3e7a724ade26"
}, {
  "operationType" : "DELETE",
  "resourceType" : "CLIENT",
  "resourcePath" : "clients/13052635-4362-48f0-9ab7-c38de9051f1d"
} ]

{"error":"unauthorized_client","error_description":"Invalid client or Invalid client credentials"}
{
  "token_type": "Bearer",
  "expires_in": 300
}
```

The file held every client, and four secrets as `**********`: a partial export never writes a secret
out. The import added 2 things and skipped 43 that were still there: `batch1` and its service-account
user, which went when the client was deleted. The admin events, newest first, tell the story the
prediction asked about: the `DELETE` of a client, then two `CREATE`s on the realm, a client and a user,
with new IDs.

The restored `batch1` refused its old secret, since what came back was the mask. Only after
its secret was set again did the job get a token.

```quiz
question: "A restore from a partial export brought batch1 back. What else must the restore plan include?"
choices:
  - text: "The client secrets and the users, which the partial export doesn't carry: a database backup, or the secrets kept in a vault"
    correct: true
    why: "The export masks secrets and has no users; a full restore needs the database or a full export."
  - text: "Nothing: the export is complete"
    why: "The file held ********** where the secrets were, and the old secret was refused."
  - text: "Turning brute-force detection off during the restore"
    why: "The restore doesn't sign anyone in; it changes nothing there."
```

## Part 4 — HTTPS: Require SSL

### The idea

This lab speaks plain HTTP inside the lab network, to keep every message readable. A real Keycloak must
not: passwords, codes and tokens cross the wire. Keycloak's **Require SSL** setting says which requests
must use HTTPS (Server Administration Guide, "SSL modes"):

| Mode | Plain HTTP is accepted from |
|---|---|
| `all` | nobody |
| `external` | private addresses only: localhost, 10.x, 172.16.x, 192.168.x and the IPv6 equivalents |
| `none` | everyone; the guide says this choice "applies only in development" |

Realm `harbor` was built for this lab with `none`. `external` keeps the lab working, since every node is
on `10.50.0.0/24`, and refuses plain HTTP from anywhere else. In production the TLS goes on the server or
on a reverse proxy in front of it, and `all` is the setting to aim for.

```show
title: "alice signs in under each Require SSL mode"
text: "Step through the same plain-HTTP sign-in from ws1, a private address, under external and all."
simplifies: "Only the hop to Keycloak's authorization endpoint and the end of the walk are shown."
scene:
  type: table
  from: "sso-web-keycloak-ops: the Runs tab, lever ssl on idp, pyite-sso-walk as alice on ws1"
tables:
  "alice's sign-in over plain HTTP":
    columns: [sslRequired, Keycloak's authorization endpoint answers, the sign-in]
    rows: []
simulate:
  - caption: "external: ws1 is at 10.50.0.31, a private address, so plain HTTP is allowed."
    tables: {"alice's sign-in over plain HTTP": {set: [["external", "200, the sign-in form", "signed in"]]}}
    mark: {"alice's sign-in over plain HTTP": {external: ok}}
  - caption: "all: the same request is refused before the form."
    tables: {"alice's sign-in over plain HTTP": {set: [["external", "200, the sign-in form", "signed in"], ["all", "400 Bad Request", "stops at Keycloak"]]}}
    mark: {"alice's sign-in over plain HTTP": {all: warn}}
  - caption: "Outcome: all is right once Keycloak has TLS; external is the step for a network that is private."
```

**Predict.** With `external`, a request reaches Keycloak through a reverse proxy at `10.50.0.5`. Is it
checked as private or not, and what does that mean for the proxy's own TLS?

**Task 4.** On `idp`, read the realm's mode and set it to `external`:

```bash on:idp
kcadm.sh get realms/harbor --fields sslRequired
kcadm.sh update realms/harbor -s sslRequired=external
```

**In the Runs tab** (after Task 4): run with **external requests** and pin it, set the lever to **all
requests**, run again and compare. **Reset** puts `external` back, which the check needs.

### What happened

In a capture run, the realm's mode before Task 4, then alice's walk with `external` and with `all`
(long lines cut with …):

```text
{
  "sslRequired" : "none"
}

 2 -> GET http://sso-web--idp--8080.localhost:8081/realms/harbor/protocol/openid-connect/auth?response_type=code&scope=openid profile email&client_id=…
   <- 200 OK (227 ms)  sets AUTH_SESSION_ID, KC_AUTH_SESSION_HASH, KC_RESTART
   page: the sign-in form; filling it in as alice
 3 -> POST http://sso-web--idp--8080.localhost:8081/realms/harbor/login-actions/authenticate?session_code=oRDPzLXQ…&execution=48c7015e…&client_id=…
   <- 302 Found (205 ms)  Location: http://sso-web--app1--80.localhost:8081/redirect_uri?state=nnixtvtf…&session_state=mlUnFl6B…&iss=http://sso-we…

 2 -> GET http://sso-web--idp--8080.localhost:8081/realms/harbor/protocol/openid-connect/auth?response_type=code&scope=openid profile email&client_id=…
   <- 400 Bad Request (304 ms)
final: 400 at http://sso-web--idp--8080.localhost:8081/realms/harbor/protocol/openid-connect/auth?response_type=code&scope=openid profile email&client…
```

The lab's realm started at `none`: no request is ever refused for plain HTTP. With `external`, alice's
request came from `10.50.0.31`, a private address, so Keycloak showed the form and sent her back to `app1`
with a code.

With `all`, the same request got a 400 at the authorization endpoint, before any form: every
request must now arrive over TLS, and this one didn't. That is the setting for a Keycloak that has TLS; on
this plain-HTTP lab it would stop every sign-in, so the check wants `external`.

```quiz
question: "Why is external, not all, the setting for this lab?"
choices:
  - text: "The lab has no TLS: with all, every plain-HTTP request is refused, and nobody could sign in"
    correct: true
    why: "The Runs tab showed it: 400 at the authorization endpoint."
  - text: "external is more secure than all"
    why: "all is stricter; external still allows plain HTTP from private addresses."
  - text: "all applies only to the master realm"
    why: "sslRequired is per realm; the lever changed harbor's."
```

## Part 5 — What belongs on the network

### The idea

Keycloak serves several things on two ports, and they are not all for everyone (Keycloak "Configuring a
reverse proxy", "Configuring the hostname", "Configuring the Management Interface"):

| Path or port | For | Expose to |
|---|---|---|
| `/realms/<realm>/…`, `/resources/…` | sign-in pages, tokens, discovery, keys | people and apps |
| `/realms/master/…`, `/admin/…` | the admin console and REST interface | administrators' network only |
| port 9000, `/health`, `/metrics` | management: health checks, metrics | the platform that runs Keycloak, never through the proxy |

The **hostname** option fixes the address Keycloak writes into tokens and pages, its issuer above all, so
that a request with another `Host` header can't change it. Here it is `KC_HOSTNAME`, the page address.
`hostname-backchannel-dynamic` lets the back-channel addresses, the token endpoint among them, follow the
address a request used, so that apps inside the network reach Keycloak at `idp:8080` (`sso-web-oidc-login`).

`hostname-admin` can give the admin console an address of its own; the guide adds that it does not by
itself block the admin interface elsewhere, which is the reverse proxy's job.

Behind a proxy, `proxy-headers` (`xforwarded` or `forwarded`) makes Keycloak take the client's address
and scheme from the proxy's headers; the reverse proxy guide allows it only when the proxy overwrites
those headers, since a client could otherwise send its own. This lab's Keycloak has no proxy and doesn't
set it: the Require SSL check of Part 4 sees each request's own address.

```show
title: "Three requests, three Host headers"
text: "Step through what Keycloak's discovery document says for each Host header."
simplifies: "Only the issuer and two endpoints are shown."
scene:
  type: table
  from: "sso-web-keycloak-ops: curl -H Host: … to idp:8080/.well-known/openid-configuration from ws1"
tables:
  "discovery for Host":
    columns: [Host, issuer, token_endpoint]
    rows: []
simulate:
  - caption: "The page address: everything is the page address."
    tables: {"discovery for Host": {set: [["the page address", "the page address", "the page address"]]}}
  - caption: "The lab name: the issuer stays fixed; the token endpoint follows the request (back channel)."
    tables: {"discovery for Host": {set: [["the page address", "the page address", "the page address"], ["idp:8080", "the page address", "http://idp:8080/…"]]}}
    mark: {"discovery for Host": {"idp:8080": info}}
  - caption: "A made-up name: the issuer still can't be changed, but the token endpoint follows that too."
    tables: {"discovery for Host": {set: [["the page address", "the page address", "the page address"], ["idp:8080", "the page address", "http://idp:8080/…"], ["other.example", "the page address", "http://other.example/…"]]}}
    mark: {"discovery for Host": {"other.example": warn}}
  - caption: "Outcome: the issuer is fixed by hostname. The back-channel names are only as good as the Host header, which a reverse proxy must set."
```

**Predict.** Port 9000 answers health checks. Should the reverse proxy in front of Keycloak forward it?

On `ws1`, ask Keycloak's discovery document with three `Host` headers, and try the management port:

```bash on:ws1
for h in sso-web--idp--8080.localhost:8081 idp:8080 other.example; do echo "Host $h:"; curl -s -H "Host: $h" http://idp:8080/realms/harbor/.well-known/openid-configuration | jq -c '{issuer, token_endpoint}'; done
curl -s -m 5 http://idp:9000/health/ready | jq -c '{status, checks: [.checks[].name]}'
curl -s -m 5 -o /dev/null -w "metrics: %{http_code}\n" http://idp:9000/metrics
```

- `-H "Host: …"` sends the request to `idp:8080` but names another site, as a request through a proxy
  would.
- `/health/ready` is the readiness check a platform uses before it sends traffic; `/metrics` is off here.

### What happened

In a capture run:

```text
Host sso-web--idp--8080.localhost:8081:
{"issuer":"http://sso-web--idp--8080.localhost:8081/realms/harbor","token_endpoint":"http://sso-web--idp--8080.localhost:8081/realms/harbor/protocol/openid-connect/token"}
Host idp:8080:
{"issuer":"http://sso-web--idp--8080.localhost:8081/realms/harbor","token_endpoint":"http://idp:8080/realms/harbor/protocol/openid-connect/token"}
Host other.example:
{"issuer":"http://sso-web--idp--8080.localhost:8081/realms/harbor","token_endpoint":"http://other.example/realms/harbor/protocol/openid-connect/token"}
{"status":"UP","checks":["Graceful Shutdown","Keycloak cluster health check","Keycloak Initialized"]}
metrics: 404
```

The issuer was the page address all three times: `KC_HOSTNAME` fixed it, so no request can make Keycloak
sign tokens under another name.

The token endpoint followed each request's `Host`, even a made-up one:
that is `hostname-backchannel-dynamic`. It lets `app1` reach Keycloak at `idp:8080`, and it means the
back-channel addresses in the discovery document are only as trustworthy as the `Host` header that reached
Keycloak. Behind a reverse proxy, the proxy sets that header.

The management port answered from `ws1`: the
readiness check is `UP`, with the three checks it ran, and `/metrics` is 404 because metrics are off. Keycloak
serves health and metrics on a port of their own so that it can be kept apart from the port people use:
the proxy forwards 8080's paths, never 9000.

```quiz
question: "Why must a reverse proxy in front of Keycloak set the Host header itself, rather than pass on the client's?"
choices:
  - text: "With hostname-backchannel-dynamic, the back-channel addresses follow Host; a client's own Host would put its name in them"
    correct: true
    why: "The other.example request got a token endpoint at other.example. Only the issuer is fixed by hostname."
  - text: "Keycloak refuses requests without the proxy's Host"
    why: "Keycloak answered all three; that is the problem."
  - text: "It changes the issuer"
    why: "The issuer stayed the page address for all three."
```

## Summary

- You turned on user events and admin events with a retention time; before that, nothing in the realm kept them.
- An event says who, from where, to which app and why it failed, which the sign-in page never tells the person.
- You set a lockout after five failures and a longer password rule, and saw bob's right password refused with the same words as a wrong one.
- Lockout has a cost: anyone who knows a username can lock its owner out.
- You restored a deleted client from a partial export and had to set its secret again, because the export writes a mask in place of every secret.
- A partial export holds no users and no secrets; a full backup is a backup of Keycloak's database.
- Require SSL decides which requests must use HTTPS: external lets private addresses use plain HTTP, all lets nobody, and none is for development.
- The hostname option fixes the issuer whatever a request says, and the admin pages and the management port stay off the network people use.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| User event | a record of a sign-in, a failure or a logout, with the user, the client and the address | Part 1 — Events: who signed in, who changed what |
| Admin event | a record of a change made through the admin interface | Part 1 — Events: who signed in, who changed what |
| Event expiration | how long, in seconds, Keycloak keeps the records in its database | Part 1 — Events: who signed in, who changed what |
| Brute-force detection | counting a user's failed sign-ins and locking the user after too many | Part 2 — Guessing passwords: lockout, and a password policy |
| Password policy | the rules a new password must meet | Part 2 — Guessing passwords: lockout, and a password policy |
| Partial export | the realm's settings as a file, without users and with secrets masked | Part 3 — Back up the realm, restore a client |
| Partial import | loading such a file into a running realm, with a report per resource | Part 3 — Back up the realm, restore a client |
| Require SSL | the realm setting for which requests must use HTTPS | Part 4 — HTTPS: Require SSL |
| Hostname option | the fixed address Keycloak writes into tokens and pages | Part 5 — What belongs on the network |
| Management port | the separate port for health checks and metrics | Part 5 — What belongs on the network |

## Verify

```console
labctl check sso-web-keycloak-ops
```

## Security lens

- **Events are personal data.** Sign-in events hold who signed in, when and from where. Keep them as long
  as the audit needs, and send them on to the security team's log store with an event listener rather than
  reading them in Keycloak.
- **Lockout is a denial-of-service lever.** Anyone who knows a username can lock its owner out. Watch the
  `user_temporarily_disabled` events, and keep lockouts temporary.
- **Backups hold the keys to everything.** A database backup of Keycloak holds client secrets, realm
  signing keys and password hashes. Encrypt it and store it like the server itself.
- **TLS first.** `none` is for development; with TLS on the server or the proxy, use `all`.
- **The admin interface.** Keep `/admin/` and the `master` realm off the network people use, at the
  reverse proxy, and port 9000 off it entirely.

## Further consideration

1. Harbor's security team wants every failed sign-in in its log system within a minute. Which Keycloak
   setting sends events there, and what would you filter out first?
2. The realm signing key is in the database backup. What would someone with last month's backup be able
   to do, and how does rotating the key limit it?

## Reference

- [Keycloak Server Administration Guide](https://www.keycloak.org/docs/latest/server_admin/index.html):
  "Configuring auditing to track events" (Part 1); "Brute force attacks", "Password policies" (Part 2);
  "SSL modes" (Part 4); client secrets shown masked (Part 3); "Downside of Keycloak brute force
  detection" (denial of service, intrusion prevention software), the threat chapter's password policies
  advice, password policy enforced for new users only, password hashing (Argon2 by default outside
  FIPS deployments) (Part 2)
- [Keycloak Admin REST API](https://www.keycloak.org/docs-api/latest/rest-api/index.html):
  `events/config`, `events`, `admin-events`, `attack-detection/brute-force/users/{id}`, `partial-export`,
  `partialImport` (Parts 1–3)
- [Keycloak: Importing and exporting realms](https://www.keycloak.org/server/importExport): `kc.sh export`
  (Part 3)
- [Keycloak: Configuring the hostname](https://www.keycloak.org/server/hostname): `hostname`,
  `hostname-backchannel-dynamic`, `hostname-admin` (Part 5)
- [Keycloak: Configuring a reverse proxy](https://www.keycloak.org/server/reverseproxy): exposed paths,
  proxy headers (Part 5)
- [Keycloak: Configuring the Management Interface](https://www.keycloak.org/server/management-interface):
  port 9000, health and metrics (Part 5)
- [NIST SP 800-63B](https://pages.nist.gov/800-63-4/sp800-63b.html): §3.1.1.2 password length, no
  composition rules, no periodic changes; §3.2.2 at most 100 consecutive failed attempts (Part 2)
- [CNCF blog: Keycloak joins CNCF as an incubating project](https://www.cncf.io/blog/2023/04/11/keycloak-joins-cncf-as-an-incubating-project/)
  (11 April 2023): created by Bill Burke and Stian Thorgersen in 2014 (Concepts)
