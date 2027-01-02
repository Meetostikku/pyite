# Single sign-on troubleshooting

## Introduction

**What this lab is.** A single sign-on (SSO) sign-in crosses several parties: the browser, the app, the
identity provider (IdP), and sometimes an application programming interface (API) the app calls for the
person. When it fails, the person
sees one error page, from one of them. This lab is practice in finding, from that page and the parties'
own records, which party stopped the sign-in and why.

**The problem it solves.** Each party checks something different, and each keeps its own log. The party
that shows the error is not always the one whose setting caused it, so a fix made where the error shows
can hide the fault instead of removing it. Working a ticket means following the sign-in hop by hop,
comparing it with one that works, and changing only the machine at fault.

**Where it came from.** No new protocol here. `sso-primer` tells where single sign-on came from, and
`sso-reading-oauth-oidc` and `sso-reading-saml` tell the stories of the two protocols this lab uses.

**Where this lab fits.** This is the last lesson of the single sign-on module, after the seven labs of the
`sso-web` series, from `sso-web-oidc-login` to `sso-web-keycloak-ops`. It runs the same office, set up
the way those labs left it, with tickets to work instead of tasks.

## Before you start

- The whole `sso-web` series: the Harbor office's identity provider (IdP), Keycloak, with the realm
  `harbor`; the intranet app `app1`, signed in with OpenID Connect (OIDC) through Apache's
  `mod_auth_openidc`; its orders Application Programming Interface (API) `api1`, which takes access tokens;
  and the expenses app `app2`, signed in with the Security Assertion Markup Language (SAML) through
  `mod_auth_mellon`.
- `sso-web-oidc-login`: reading a sign-in hop by hop with `pyite-sso-walk`.
- `sso-web-tokens`: what an access token carries, and how `api1` checks one.
- `sso-web-saml`: the Hypertext Transfer Protocol (HTTP) Artifact binding, HTTP-Artifact, and the metadata `app2` and Keycloak hold about each other.

## Scenario

Harbor's single sign-on (SSO) has run for a while. Three tickets came in this morning, and a fourth
once the first was fixed:

1. **Ticket 1, alice (staff):** "I can't get into `app1`. My sign-in stops on an error page."
2. **Ticket 2, alice again, after Ticket 1:** "Keycloak takes my password now, but then `app1` shows me
   an error instead of the intranet."
3. **Ticket 3, bob (ops):** "People sign in to `app1` fine, but its Orders page fails. Not just for me:
   for everyone."
4. **Ticket 4, carol (help desk):** "Since last night's maintenance on the identity provider, nobody can
   sign in to `app2`, the expenses app."

Each ticket has one cause, on one machine. Find it, fix it there, and change nothing wider than the ticket
needs: no security setting loosened anywhere, not in what Keycloak accepts, not in what an app requires,
not in what an app checks. Prove each fix from `ws1`.

| Node | Role | Address |
|---|---|---|
| `idp` | Keycloak 26.8.4, the identity provider: realm `harbor`, with `app1`, `api1` and `app2` registered as its clients | 10.50.0.10 |
| `app1` | the intranet, Apache with `mod_auth_openidc` as an OIDC relying party (RP); its `/orders` page passes the request to `api1` with the signed-in person's access token | 10.50.0.21 |
| `app2` | the expenses app, Apache with `mod_auth_mellon` as a SAML service provider (SP) | 10.50.0.22 |
| `api1` | the orders API, Apache with `mod_auth_openidc` as an OAuth 2.0 resource server; no page of its own in the browser | 10.50.0.23 |
| `ws1` | a staff workstation, with `pyite-sso-walk`, `curl` and `jq` | 10.50.0.31 |
| `sw1` | the office's local area network (LAN) switch | – |

In the browser, each page has its own origin: `app1` at `http://sso-troubleshooting--app1--80.localhost:8081`,
`app2` at `http://sso-troubleshooting--app2--80.localhost:8081`, and Keycloak at
`http://sso-troubleshooting--idp--8080.localhost:8081`. Inside the lab, the nodes reach each other by
name: `http://idp:8080`, `http://app1`, `http://api1`.

**Lab credentials** (lab-only test values): alice `Alice-2026`, bob `Bob-2026`, carol `Carol-2026`;
Keycloak's administrator `admin` `Admin-Lab-2026`. `kcadm.sh` on `idp` is already signed in as `admin`.

> **On Windows.** The browser sign-ins work as on a Mac, through `vm\up.ps1`'s localhost relay, which is on by
> default: [Open app1](web:app1:80), [Open app2](web:app2:80), or [open the Keycloak admin
> console](web:idp:8080). These pages always open at their `<lab>--<node>--<port>.localhost:8081` address, the
> one Keycloak and the apps have on file. With the relay off (`-NoLocalhost`) those addresses don't reach the
> virtual machine (VM), so use `pyite-sso-walk` on `ws1`, which takes the same steps a browser takes and prints them.

> **What's real here.** Keycloak 26.8.4, Apache 2.4 with Debian's `mod_auth_openidc` and
> `mod_auth_mellon`, set up as the `sso-web` labs set them up. The tickets were planted when the lab
> started. This lab has no timeline view: it would show the answer.

## Concepts for this lab

No new protocol here: a way of working with the ones the series taught.

### Who said it

A sign-in passes through several parties, and each one reports in its own place. The first question for
every ticket is which of them refused, or was never asked.

| Party | Takes part in | Where it reports |
|---|---|---|
| the browser, or `pyite-sso-walk` on `ws1` | following each redirect, carrying cookies, filling in the sign-in form | one line per hop; `--show` prints the last page |
| Keycloak on `idp` | checking a request from an app, the sign-in form, issuing tokens and SAML assertions | the page it answers with; `/tmp/keycloak.log`, with `type="LOGIN_ERROR"` events and their `error=` reason; `kcadm.sh` for what it has on file |
| `app1` (`mod_auth_openidc`) | sending you to Keycloak, trading the code for tokens, checking the ID token, passing `/orders` on | `/var/log/apache2/error.log` on `app1`; `/etc/apache2/sites-available/app1.conf` |
| `api1` (`mod_auth_openidc`) | checking the bearer token on each request | the `WWW-Authenticate` header it answers with; `/var/log/apache2/error.log` on `api1`; `api1.conf` |
| `app2` (`mod_auth_mellon`) | the SAML request, resolving the artifact, checking the assertion | `/var/log/apache2/error.log` on `app2`; `/etc/apache2/mellon/idp.xml` and `sp.xml`; `app2.conf` |

Two parties sharing a sign-in each keep their own record of the other. Keycloak keeps a client
registration for each app; each app keeps its own settings about Keycloak. A sign-in works only while the
two records agree. So for every refusal, there are two questions: what did the party that refused expect,
and what did the other side send?

Why does Keycloak's log hold refusals but not every sign-in? By default Keycloak doesn't store or display
events; only error events go to the admin console and the server's log file ([Keycloak Server
Administration Guide, Auditing user events](https://www.keycloak.org/docs/latest/server_admin/index.html)).
So a refusal by Keycloak leaves a line there, while a sign-in Keycloak accepted leaves none, even when an
app refused it afterwards. The apps' own logs are kept by Apache, one per node.

### Reading a walk

`pyite-sso-walk` is a scripted browser on `ws1`. It follows every redirect, keeps cookies, and fills in
Keycloak's sign-in form, and it prints each request (`->`) and its answer (`<-`) as one line. Here is a
healthy sign-in, from the `sso-web` series (`sso-web-oidc-login`), cut short with "…":

```text
 1 -> GET http://sso-web--app1--80.localhost:8081/whoami
   <- 302 Found (11 ms)  Location: http://sso-web--idp--8080.localhost:8081/realms/harbor/protocol/openid-connect/auth?response_type=code&scope=openid profile email&client_id=app1&state=Jt8v3D0h…&redirect_uri=http://sso-web--app1--80.localhost:8081/redirect_uri&nonce=Z388leTK…&code_challenge=_heHBl81…&code_challenge_method=S256  sets mod_auth_openidc_state_…
 2 -> GET http://sso-web--idp--8080.localhost:8081/realms/harbor/protocol/openid-connect/auth?…
   <- 200 OK (414 ms)  sets AUTH_SESSION_ID, KC_AUTH_SESSION_HASH, KC_RESTART
   page: the sign-in form; filling it in as alice
 3 -> POST http://sso-web--idp--8080.localhost:8081/realms/harbor/login-actions/authenticate?…
   <- 302 Found (66 ms)  Location: http://sso-web--app1--80.localhost:8081/redirect_uri?state=Jt8v3D0h…&session_state=DqU3Q9Sk…&iss=http://sso-web--idp--8080.localhost:8081/realms/harbor&code=5d628161…
 4 -> GET http://sso-web--app1--80.localhost:8081/redirect_uri?state=Jt8v3D0h…&…&code=5d628161…
   <- 302 Found (92 ms)  Location: http://sso-web--app1--80.localhost:8081/whoami  sets -mod_auth_openidc_state_…, mod_auth_openidc_session
 5 -> GET http://sso-web--app1--80.localhost:8081/whoami
   <- 200 OK (8 ms)  sets mod_auth_openidc_session
final: 200 at http://sso-web--app1--80.localhost:8081/whoami: user: alice OIDC_CLAIM_acr=1 OIDC_CLAIM_aud=app1 …
```

- The host in each line says which party answered: `app1` in hops 1, 4 and 5, Keycloak in 2 and 3.
- Hop 1's `Location` is the authorization request: every parameter `app1` sends Keycloak is in it.
- `page:` says what the walk found on a page, and what it did with it.
- `final:` is where the walk ended, and the start of what that page said.

The walk cuts codes, states and signatures short. `--full` prints them whole; `--show` prints the last page
in full, as text; `--claims` prints the tokens `app1` holds for you, decoded but not checked. A walk without
`--jar` starts with no cookies, as a new browser would, so each one is a fresh sign-in.

A refusal looks different depending on who made it. Here Keycloak refused at the form, for a disabled
account, in the `sso-web` series (`sso-web-logout`):

```text
   page: the sign-in form; filling it in as dave
   page: the sign-in form again: refused (Account is disabled, contact your administrator.)
```

### Compare with what works

Each ticket has a working twin. In Ticket 1, try another user: one person failing points at that person's
account, everyone failing points at what all of them share. In Ticket 2, set `app1`'s account of the
sign-in beside Keycloak's: each side's log tells its half of the same exchange. In Ticket 3, `/whoami` works where `/orders`
doesn't. In Ticket 4, `app1` signs people in where `app2` doesn't. Run the same walk on both sides of the
twin and read the outputs hop by hop. The first hop that differs points at the party to ask next.

| Word | Means here |
|---|---|
| `kcadm.sh get clients -r harbor -q clientId=…` | Keycloak's registration of one client, the app's record at the IdP (Keycloak Server Administration Guide, the Admin Command-Line Interface (CLI)) |
| `kcadm.sh get keys -r harbor` | the realm's keys: for each, its `kid`, algorithm, use, status and, for a Rivest–Shamir–Adleman (RSA) key, its certificate |
| `LOGIN_ERROR` | the event Keycloak logs when it refuses a sign-in step; its `error=` field gives the reason, and `clientId=` the app |
| the descriptor | `http://idp:8080/realms/harbor/protocol/saml/descriptor`: Keycloak's SAML metadata as it publishes it now |

## Part 1 — Ticket 1: alice and app1

### Where it can stop

An OIDC sign-in is a chain of redirects. Each hop hands the browser to the next party, so a sign-in can
stop at any one of them, and each stops in its own way. Keycloak checks an authorization request before it
shows any form (OIDC Core §3.1.2.2; Request for Comments (RFC) 6749 §4.1): is there such a client, may it use this flow, are its
parameters ones the registration allows. Then it checks the person: password, account enabled, any action
the account still owes. Back at `app1`, `mod_auth_openidc` checks that the `state` it is handed is one it
issued, trades the code for tokens over the back channel, and checks the ID token. Any of these can say
no.

```show
title: "Where a sign-in to app1 can stop"
text: "Step through a healthy OpenID Connect sign-in to app1, and see at each hop who answers and where that party would report a refusal."
simplifies: "The walk on ws1 stands in for the browser; the user info request and cookie details are left out."
scene:
  type: ladder
  from: "sso-web-oidc-login, a healthy sign-in by pyite-sso-walk, Keycloak 26.8.4"
  parties: [{ws1: "ws1 (the walk)"}, {app1: "app1 (Apache)"}, {idp: "idp (Keycloak)"}]
simulate:
  - caption: "ws1 asks app1 for /whoami with no session. app1 sends it to Keycloak with the authorization request: client_id, redirect_uri, scope, state, nonce and the PKCE code_challenge."
    send:
      - {from: ws1, to: app1, label: "GET /whoami"}
      - {from: app1, to: ws1, label: "302 Found: to …/openid-connect/auth"}
  - caption: "Keycloak checks the request against app1's registration before it shows anything. A refusal here is a page from Keycloak, and a LOGIN_ERROR in its log."
    send:
      - {from: ws1, to: idp, label: "GET …/auth?client_id=app1&…"}
      - {from: idp, to: ws1, label: "200 OK: the sign-in form"}
    mark: {idp: {text: "checks the request", tone: info}}
  - caption: "The walk fills in the form. Keycloak checks the person: a wrong password or a disabled account brings the form back with a reason."
    send:
      - {from: ws1, to: idp, label: "POST …/login-actions/authenticate"}
      - {from: idp, to: ws1, label: "302 Found: to app1 …?state=…&code=…"}
    mark: {idp: {text: "checks the person", tone: info}}
  - caption: "Back at app1, mod_auth_openidc checks the state, then trades the code for tokens at Keycloak's token endpoint, over the back channel. A refusal here is in app1's error log."
    send:
      - {from: ws1, to: app1, label: "GET …?state=…&code=…"}
      - {from: app1, to: idp, label: "POST …/openid-connect/token"}
      - {from: idp, to: app1, label: "ID token, access token"}
    mark: {app1: {text: "checks state, ID token", tone: info}}
  - caption: "app1 sets its session cookie and sends the walk back to /whoami, which now names alice."
    send:
      - {from: app1, to: ws1, label: "302 Found: to /whoami"}
      - {from: ws1, to: app1, label: "GET /whoami"}
      - {from: app1, to: ws1, label: "200 OK: user: alice"}
    mark: {app1: {text: "user: alice", tone: ok}}
  - caption: "Find the last hop that answered as the healthy walk did. The next party is the one to ask, in its own page and log."
```

### Work it

Reproduce it on `ws1`, as the check does:

```bash on:ws1
pyite-sso-walk --user alice --password Alice-2026 http://sso-troubleshooting--app1--80.localhost:8081/whoami
```

Read it as you read the healthy walk: which hops answered as they should, which was the last, and whose
host it was. Then see the page in full, and whether alice is the only one:

```bash on:ws1
pyite-sso-walk --user alice --password Alice-2026 --full --show http://sso-troubleshooting--app1--80.localhost:8081/whoami
pyite-sso-walk --user bob --password Bob-2026 http://sso-troubleshooting--app1--80.localhost:8081/whoami | tail -2
```

- `--full` prints each Uniform Resource Locator (URL) whole, so you can read every parameter of the request.
- `--show` prints the last page as text: the words the person in the ticket saw.

**Predict.** Look at the last hop the walk printed. Whose address is it, and what had that party been
asked to do at that moment? Where would that party have written down why it answered as it did?

**Task 1.** Let alice sign in to `app1`. Read what each side recorded about the failed sign-in. On `idp`,
Keycloak's log and its record of `app1`:

```bash on:idp
sed 's/\x1b\[[0-9;]*m//g' /tmp/keycloak.log | grep 'type="LOGIN_ERROR"' | tail -3 | cut -c1-400
kcadm.sh get clients -r harbor -q clientId=app1 --fields clientId,publicClient,standardFlowEnabled,implicitFlowEnabled,redirectUris,webOrigins,attributes
```

- The `sed` strips the color codes Keycloak writes into its log. `idp` has no `jq`: `kcadm.sh`'s own
  `--fields` picks what to print.

On `app1`, its own settings and its log:

```bash on:app1
sed -n '/OIDC/p' /etc/apache2/sites-available/app1.conf
tail -5 /var/log/apache2/error.log
```

Then compare the two records, one line at a time. Each part of the request has a counterpart on each
side:

| In the request (hop 1's `Location`) | In `app1.conf` | In Keycloak's record of `app1` |
|---|---|---|
| `client_id` | `OIDCClientID` | `clientId` |
| `response_type=code` | (the code flow, always) | `standardFlowEnabled` |
| `redirect_uri` | `OIDCRedirectURI` | `redirectUris` |
| `scope` | `OIDCScope` | the client's scopes |
| `code_challenge_method` | `OIDCPKCEMethod` | `attributes` |
| the person | – | the user, in the admin console under **Users** |

The outputs are yours to compare, and the `error=` reason in the log says which line to start with. Fix
the cause on the one machine that has it. Then prove it from `ws1` with the first walk above: Keycloak
shows the sign-in form, takes alice's password, and sends the walk back to `app1`'s `redirect_uri` with a
`code=`. What `app1` does with that code is Ticket 2.

### What happened

When alice's walk gets past Keycloak and back to `app1` with a code, the ticket is closed. Say which party
refused, which two records disagreed, and whether it was ever alice's alone.

## Part 2 — Ticket 2: alice, back at app1

### Where it can stop

Ticket 1 ended where Keycloak hands the browser back to `app1` with a code. Everything after that is
`app1`'s work, most of it out of the browser's sight. `mod_auth_openidc` first checks that the `state` is
one it issued. Then it trades the code for tokens at Keycloak's token endpoint, over the back channel
(RFC 6749 §4.1.3), and validates the ID token before it believes a word of it (OIDC Core §3.1.3.7):

- the signature, against the realm's published keys;
- the issuer, `iss`, is the provider `app1` has on file;
- the audience, `aud`, contains `app1`'s own client ID;
- the `nonce` is the one `app1` put in its request;
- the token is still current: "The current time MUST be before the time represented by the exp Claim"
  (OIDC Core §3.1.3.7, item 9), and the issued-at time, `iat`, may be used to refuse tokens issued too far
  from the current time (item 10).

Only when all of them pass does `app1` set its session cookie. A refusal at any of them is a page from
`app1`, not from Keycloak, so Keycloak's log can look perfectly healthy: it took the password and issued
the tokens, and logged no error. The reason is in `app1`'s own error log.

```show
title: "What app1 does with the code"
text: "Step through the second half of a healthy sign-in to app1: the code comes back, app1 trades it for tokens and checks the ID token before it lets alice in."
simplifies: "The state check, the user info request and the session cookie's own details are left out."
scene:
  type: ladder
  from: "sso-web-oidc-login, a healthy sign-in by pyite-sso-walk, Keycloak 26.8.4"
  parties: [{ws1: "ws1 (the walk)"}, {app1: "app1 (Apache)"}, {idp: "idp (Keycloak)"}]
simulate:
  - caption: "Keycloak has taken alice's password and sends the walk back to app1's redirect_uri with a one-time code. This is where Ticket 1 ended."
    send:
      - {from: idp, to: ws1, label: "302 Found: to app1 …?state=…&code=…"}
      - {from: ws1, to: app1, label: "GET …/redirect_uri?state=…&code=…"}
  - caption: "app1 trades the code for tokens over the back channel. From Keycloak's side the sign-in is done, and nothing went wrong."
    send:
      - {from: app1, to: idp, label: "POST …/openid-connect/token"}
      - {from: idp, to: app1, label: "ID token, access token"}
    mark: {idp: {text: "tokens issued", tone: ok}}
  - caption: "app1 checks the ID token: signature, issuer, audience and nonce, then exp and iat against the time now, as app1 reads it."
    mark: {app1: {text: "checks the ID token", tone: info}}
  - caption: "Every check passed: app1 sets its session cookie and sends the walk on to /whoami."
    send:
      - {from: app1, to: ws1, label: "302 Found: to /whoami"}
      - {from: ws1, to: app1, label: "GET /whoami"}
      - {from: app1, to: ws1, label: "200 OK: user: alice"}
    mark: {app1: {text: "user: alice", tone: ok}}
  - caption: "A refusal at any check is app1's error page after Keycloak has issued the tokens. Read app1's error log for which check it was."
```

### Work it

Reproduce it on `ws1`, as the check does, and see the page alice saw:

```bash on:ws1
pyite-sso-walk --user alice --password Alice-2026 --show http://sso-troubleshooting--app1--80.localhost:8081/whoami | tail -6
```

**Predict.** The walk got a code from Keycloak and handed it to `app1`. Which of the checks above can
`app1` make on its own, with nothing from Keycloak but the token? And what does each of those checks
depend on, on `app1`'s side?

**Task 2.** Let alice all the way into `app1`. Read what each side says about the same sign-in. On `idp`,
Keycloak's view:

```bash on:idp
sed 's/\x1b\[[0-9;]*m//g' /tmp/keycloak.log | grep 'type="LOGIN_ERROR"' | tail -3 | cut -c1-300
date -u
```

On `app1`, its log, and Apache itself:

```bash on:app1
tail -5 /var/log/apache2/error.log
date -u
systemctl show apache2 --property=Environment,ActiveEnterTimestamp
```

- `date -u` prints each machine's time in Coordinated Universal Time (UTC), so the two can be set side by
  side.
- `systemctl show` prints what `systemd` started Apache with: `Environment=` is every variable Apache's
  processes were given, and `ActiveEnterTimestamp=` is when it last started.

Each line of an Apache error log starts with the time Apache wrote it, and each Keycloak log line with the
time Keycloak wrote it. Compare the times on the two sides for the one sign-in you just made, and compare
what `app1`'s log says with the checks in the list above. The outputs are yours to compare. Fix the cause on
the one machine that has it, without changing any check `app1` makes. Then prove it from `ws1` with the walk
above: its `final:` line names `user: alice`.

### What happened

When alice's walk ends at `/whoami` with `user: alice`, the ticket is closed. Say which check failed, why
Keycloak's log had no error for it, and why Ticket 1 had kept this one out of sight.

## Part 3 — Ticket 3: app1's Orders page

### Where it can stop

`/orders` on `app1` isn't a page of its own. `app1` passes the request on to `api1`, and adds the
signed-in person's access token as `Authorization: Bearer …` (RFC 6750 §2.1). `api1` signs nobody in: it
only checks tokens. For each request, a resource server can refuse because there is no token, because the
token's signature doesn't check out against the issuer's published keys (RFC 7517), because it has expired,
or because a claim isn't what it requires: the issuer (`iss`), the audience (`aud`), a scope or a role
(RFC 7519 §4.1). It says which kind of refusal in the `error=` of its `WWW-Authenticate` header:
`invalid_request`, `invalid_token` or `insufficient_scope` (RFC 6750 §3.1).

```show
title: "What happens behind app1's Orders page"
text: "Step through a healthy request for /orders: app1 passes it on with the access token, and api1 checks the token before it answers."
simplifies: "The sign-in itself is one step; api1 caches Keycloak's keys, so it doesn't fetch them for every request."
scene:
  type: ladder
  from: "sso-web-tokens, a healthy request by pyite-sso-walk, Keycloak 26.8.4"
  parties: [{ws1: "ws1 (the walk)"}, {app1: "app1 (Apache)"}, {api1: "api1 (orders API)"}, {idp: "idp (Keycloak)"}]
simulate:
  - caption: "The walk signs in to app1 as in Parts 1 and 2. app1 now holds an ID token for itself and an access token for calling APIs."
    send:
      - {from: ws1, to: app1, label: "GET /orders (signs in first)"}
      - {from: idp, to: app1, label: "ID token, access token"}
  - caption: "app1 passes the request on to api1, with the access token in the Authorization header."
    send:
      - {from: app1, to: api1, label: "GET /orders, Bearer …"}
  - caption: "api1 checks the token's signature with the realm's published keys, from Keycloak's certs endpoint."
    send:
      - {from: api1, to: idp, label: "GET …/openid-connect/certs"}
    mark: {api1: {text: "checks the signature", tone: info}}
  - caption: "Then api1 checks the claims its Require lines ask for. A refusal is a 401 with WWW-Authenticate, and a line in api1's error log."
    mark: {api1: {text: "checks the claims", tone: info}}
  - caption: "Every check passed: api1 answers with the orders, and app1 hands them to the walk."
    send:
      - {from: api1, to: app1, label: "200 OK: {\"orders\": …}"}
      - {from: app1, to: ws1, label: "200 OK: mooring lines, fenders"}
    mark: {api1: {text: "200 OK", tone: ok}}
  - caption: "So read api1's answer first: its error= says which kind of check failed. Then compare the token with what api1 requires."
```

In the `sso-web` series (`sso-web-tokens`), `api1` answered a request with no token, and one with a token
that wasn't a token at all, like this:

```text
HTTP/1.1 401 Unauthorized
WWW-Authenticate: Bearer error="invalid_request", error_description="No bearer token found in the request"

HTTP/1.1 401 Unauthorized
WWW-Authenticate: Bearer error="invalid_token", error_description="JWT token could not be validated"
```

### Work it

Reproduce it on `ws1`, as the check does, and read the page `app1` passed back:

```bash on:ws1
pyite-sso-walk --user alice --password Alice-2026 --show http://sso-troubleshooting--app1--80.localhost:8081/orders | tail -4
```

The walk shows what reached the browser. To hear `api1` itself, take alice's access token from `app1`
and send it to `api1` directly, as `app1` does:

```bash on:ws1
pyite-sso-walk --user alice --password Alice-2026 --claims --token-out /root/tok http://sso-troubleshooting--app1--80.localhost:8081/whoami | sed -n '/access_token_claims/,$p'
curl -s -i -H "Authorization: Bearer $(cat /root/tok)" http://api1/orders | head -5
```

- `--token-out` writes the access token `app1` holds for alice to `/root/tok`; `--claims` prints its
  claims, decoded with no check: reading, not trusting (RFC 7519).
- `curl -i` prints the answer's headers, `WWW-Authenticate` among them.

**Predict.** `api1` said no. Does its answer mean the token couldn't be trusted at all, or that it could be
trusted but wasn't what `api1` asks for? Which header tells the two apart?

**Task 3.** Make `app1`'s Orders page list the orders, for everyone. Read why `api1` refused, and what it
asks for:

```bash on:api1
tail -5 /var/log/apache2/error.log
sed -n '/OIDC\|Auth\|Require/p' /etc/apache2/sites-available/api1.conf
```

Then compare the token's claims with what `api1` asks for, one requirement at a time:

| `api1` checks | In the token | Where to read it |
|---|---|---|
| the signature | the `kid` in its header | Keycloak's keys, `curl -s http://idp:8080/realms/harbor/protocol/openid-connect/certs \| jq '.keys[].kid'` on `ws1` |
| not expired | `exp` | the realm's `accessTokenLifespan` (`kcadm.sh get realms/harbor --fields accessTokenLifespan`) |
| each `Require claim` line | the claim it names | `--claims` above |

The outputs are yours to compare. Fix the cause on the one machine that has it. Then prove it from `ws1` with the first walk of this Part: the page lists the
mooring lines.

### What happened

When the Orders page lists the orders, the ticket is closed. Say which check `api1` made that the token
failed, and why `/whoami` on `app1` worked all along with the same sign-in.

## Part 4 — Ticket 4: app2 since the maintenance

### Where it can stop

`app2` speaks SAML 2.0. In the POST binding, the browser itself would carry the signed SAML Response to the
SP's Assertion Consumer Service (ACS) in a form it posts (SAML Bindings §3.5). PYITE's web proxy treats
each `*.localhost` origin as its own site and refuses a form posted from one to another, its guard against
cross-site request forgery. So the lab uses the HTTP-Artifact binding (SAML Bindings §3.6): the browser
carries only a short reference, the artifact, and `app2` fetches the assertion from Keycloak itself, over
the back channel (SAML Core §3.5).

Each side trusts the other through metadata (SAML Metadata §2.4): `app2`'s `sp.xml`, registered at
Keycloak, and Keycloak's metadata in `app2`'s `idp.xml`. A SAML sign-in can stop at Keycloak, when the
request names an SP it doesn't know or a return address it doesn't allow; at the artifact fetch, when
`app2` can't reach the resolution service; or at `app2`'s checks on the assertion: its signature against a
certificate in `idp.xml`'s key descriptors, its issuer, its audience, its destination, and its time window.

```show
title: "Where a sign-in to app2 can stop"
text: "Step through a healthy SAML sign-in to app2 with the artifact binding, and see what app2 checks before it lets carol in."
simplifies: "The SAML request's own signature, the SOAP envelope and the cookie test are left out."
scene:
  type: ladder
  from: "sso-web-saml, a healthy sign-in by pyite-sso-walk, Keycloak 26.8.4"
  parties: [{ws1: "ws1 (the walk)"}, {app2: "app2 (Apache)"}, {idp: "idp (Keycloak)"}]
simulate:
  - caption: "ws1 asks app2 for /whoami. mod_auth_mellon sends it to its own login endpoint, which builds a SAML AuthnRequest for Keycloak."
    send:
      - {from: ws1, to: app2, label: "GET /whoami"}
      - {from: app2, to: ws1, label: "303 See Other: to /mellon/login"}
      - {from: ws1, to: app2, label: "GET /mellon/login?ReturnTo=…"}
      - {from: app2, to: ws1, label: "303: to …/protocol/saml?SAMLRequest=…"}
  - caption: "Keycloak checks the request against app2's registration, then shows the form. A refusal here is a page from Keycloak, and a line in its log."
    send:
      - {from: ws1, to: idp, label: "GET …/saml?SAMLRequest=…"}
      - {from: idp, to: ws1, label: "200 OK: the sign-in form"}
    mark: {idp: {text: "checks the request", tone: info}}
  - caption: "carol signs in. Keycloak answers with an artifact for app2's ACS, not the assertion itself."
    send:
      - {from: ws1, to: idp, label: "POST …/login-actions/authenticate"}
      - {from: idp, to: ws1, label: "302: to /mellon/artifactResponse"}
      - {from: ws1, to: app2, label: "GET …/artifactResponse?SAMLart=…"}
  - caption: "app2 fetches the assertion from the artifact resolution service named in idp.xml, inside the lab."
    send:
      - {from: app2, to: idp, label: "ArtifactResolve: …/saml/resolve"}
      - {from: idp, to: app2, label: "ArtifactResponse: the assertion"}
  - caption: "app2 checks the assertion: its signature against a certificate in idp.xml, the issuer, the audience, the destination and the time window. A refusal here is in app2's error log."
    mark: {app2: {text: "checks the assertion", tone: info}}
  - caption: "Every check passed: app2 sets its session cookie and sends the walk back to /whoami, which names carol."
    send:
      - {from: app2, to: ws1, label: "303: to /whoami, sets mellon-cookie"}
      - {from: ws1, to: app2, label: "GET /whoami"}
      - {from: app2, to: ws1, label: "200 OK: user: carol"}
    mark: {app2: {text: "user: carol", tone: ok}}
```

In the `sso-web` series (`sso-web-saml`), `app2`'s `idp.xml` named Keycloak's endpoints like this:

```text
<md:ArtifactResolutionService Binding="urn:oasis:names:tc:SAML:2.0:bindings:SOAP" Location="http://idp:8080/realms/harbor/protocol/saml/resolve" index="0">
…
<md:SingleSignOnService Binding="urn:oasis:names:tc:SAML:2.0:bindings:HTTP-Redirect" Location="http://sso-web--idp--8080.localhost:8081/realms/harbor/protocol/saml">
…
```

The browser goes to Keycloak's single sign-on service at its page origin; `app2` reaches the resolution
service at Keycloak's name inside the lab, `http://idp:8080`, because that request never passes through a
browser. The series set that one address in `idp.xml` by hand, so `app2`'s copy of Keycloak's metadata
always differs from the descriptor there, by design.

### Work it

Reproduce it on `ws1`, as the check does:

```bash on:ws1
pyite-sso-walk --user carol --password Carol-2026 http://sso-troubleshooting--app2--80.localhost:8081/whoami
```

Compare it hop by hop with the card: how far did it get, and whose host answered last? Then see the last
page, and check the working twin, `app1`, for the same user:

```bash on:ws1
pyite-sso-walk --user carol --password Carol-2026 --show http://sso-troubleshooting--app2--80.localhost:8081/whoami | tail -6
pyite-sso-walk --user carol --password Carol-2026 http://sso-troubleshooting--app1--80.localhost:8081/whoami | tail -1
```

**Predict.** Keycloak was changed last night; `app2` wasn't. Which things that `app2` knows about
Keycloak must stay true for a sign-in to work, and in which file on `app2` does each live?

**Task 4.** Let carol, and everyone else, sign in to `app2`. Read what `app2` couldn't accept:

```bash on:app2
tail -5 /var/log/apache2/error.log
```

Then compare the three places that describe Keycloak: `app2`'s copy, what Keycloak publishes now, and what
Keycloak holds. Start with the endpoints, as the series wrote them, then go through the rest of the file the
same way, element by element. On `app2`:

```bash on:app2
grep -o '<[a-zA-Z:]*\(SingleSignOnService\|ArtifactResolutionService\)[^>]*>' /etc/apache2/mellon/idp.xml
curl -s http://idp:8080/realms/harbor/protocol/saml/descriptor | grep -o '<[a-zA-Z:]*\(SingleSignOnService\|ArtifactResolutionService\)[^>]*>'
```

- `grep -o` prints only the part that matched: here each endpoint element, with its binding and address.
- The descriptor is Keycloak's metadata as it publishes it at this moment. What Keycloak holds behind it,
  its realm settings and keys, `kcadm.sh` on `idp` reads (`kcadm.sh get keys -r harbor`, for one).

The outputs are yours to compare, apart from the one address the series set by hand. Fix the cause on the
one machine that has it. If you change files Apache reads on a node, restart it there (`systemctl restart
apache2`). Then prove it from `ws1` with the first walk of this Part: its `final:` line names
`user: carol`.

### What happened

When carol's walk ends at `/whoami` with `user: carol`, the ticket is closed. Say which check `app2` made
that failed, and which of the three places disagreed with the others.

## Summary

- A sign-in passes through several parties, and each reports in its own place; the first question is which of them refused, or was never asked.
- Keycloak and each app keep their own record of the other, and a sign-in works only while the two records agree.
- For every refusal, ask what the party that refused expected, and what the other side sent.
- By default Keycloak logs its refusals and not the sign-ins it accepts; the apps' logs are kept by Apache, one per node.
- The scripted browser prints each request and its answer as one line, and the host in the line says which party answered.
- A walk without saved cookies is a fresh sign-in, as from a new browser.
- Compare a failing sign-in with one that works, hop by hop; the first hop that differs points at the party to ask next.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Party | one of the programs a sign-in passes through, each with its own place to report | Who said it |
| Client registration | the record Keycloak keeps of an app | Who said it |
| Login error event | the line Keycloak logs when it refuses a sign-in step, with the reason and the app | Who said it |
| Walk | one run of the scripted browser, which follows every redirect and prints each step | Reading a walk |
| Hop | one request in a walk and its answer | Reading a walk |
| Authorization request | the redirect in which the app sends Keycloak all its sign-in parameters | Reading a walk |
| Working twin | a similar sign-in that works, to set beside the one that fails | Compare with what works |

## Verify

```console
labctl check sso-troubleshooting
```

## Security lens

- **Fix the machine that has the fault.** Each ticket here could be made to go away with a wider change
  somewhere else: a check removed, a list of allowed values widened. That hides the next fault of the same
  kind, and lets through a request the check was there to refuse.
- **Two records of one trust.** Every app here and Keycloak each keep a record of the other. Who may change
  each record, and who reviews the change, are security questions: keep both under change control.
- **The IdP's log is the audit trail.** Keycloak's `LOGIN_ERROR` events name the client, the user and the
  reason. A burst of them for one client right after a change is the earliest sign of a broken sign-in, and
  of someone trying one.
- **The lab runs on plain HTTP.** In production every exchange here runs over Transport Layer Security
  (TLS): the redirects, the back channel, the API calls and the metadata fetch (for the OAuth parts, RFC 9700 §2.6).

## Further consideration

1. Ticket 1 hit everyone using one app, Ticket 3 one page of an app, and Ticket 4 everyone using another
   app after a change. What does the reach of a fault tell you, before you read any log, about where to look
   first?
2. For each ticket, which party's log told you most, and which party had nothing to say? Why did that
   party stay silent?
3. Ticket 4 came in the morning after planned maintenance. What would you add to a maintenance plan, and
   to every morning's checks, so that a broken sign-in is seen before people report it?

## Reference

- [OpenID Connect Core 1.0 §3.1.2](https://openid.net/specs/openid-connect-core-1_0.html#AuthorizationEndpoint):
  the authorization request and how the provider validates it (Part 1)
- [RFC 6749 §4.1: the authorization code grant](https://www.rfc-editor.org/rfc/rfc6749.html#section-4.1) (Parts 1, 2)
- [OpenID Connect Core 1.0 §3.1.3.7: ID token validation](https://openid.net/specs/openid-connect-core-1_0.html#IDTokenValidation)
  (Part 2)
- [RFC 7636: Proof Key for Code Exchange (PKCE)](https://www.rfc-editor.org/rfc/rfc7636.html): `code_challenge`,
  `code_challenge_method` (Part 1)
- [RFC 6750: bearer token usage](https://www.rfc-editor.org/rfc/rfc6750.html): the `Authorization` header (§2.1),
  `WWW-Authenticate` and its error codes (§3, §3.1) (Part 3)
- [RFC 7519 §4.1: registered JSON Web Token (JWT) claims](https://www.rfc-editor.org/rfc/rfc7519.html#section-4.1):
  `iss`, `aud`, `exp` (Part 3)
- [RFC 7517: JSON Web Key (JWK)](https://www.rfc-editor.org/rfc/rfc7517.html): the key set behind the `certs`
  endpoint, and `kid` (Part 3)
- [RFC 9700: Best Current Practice for OAuth 2.0 Security](https://www.rfc-editor.org/rfc/rfc9700.html) (Security lens)
- [SAML 2.0 Core](https://docs.oasis-open.org/security/saml/v2.0/saml-core-2.0-os.pdf): assertions, their
  conditions, and the artifact resolution protocol (§3.5) (Part 4)
- [SAML 2.0 Bindings](https://docs.oasis-open.org/security/saml/v2.0/saml-bindings-2.0-os.pdf): HTTP-POST
  (§3.5) and HTTP-Artifact (§3.6) (Part 4)
- [SAML 2.0 Metadata](https://docs.oasis-open.org/security/saml/v2.0/saml-metadata-2.0-os.pdf): entity
  descriptors, `KeyDescriptor`, endpoints (§2.4) (Part 4)
- [Keycloak Server Administration Guide](https://www.keycloak.org/docs/latest/server_admin/index.html):
  clients, realm keys, auditing and events, the Admin CLI (`kcadm.sh`)
- [mod_auth_openidc wiki](https://github.com/OpenIDC/mod_auth_openidc/wiki): the relying party (`app1`) and
  the OAuth 2.0 resource server (`api1`), `Require claim`
- [mod_auth_mellon](https://github.com/latchset/mod_auth_mellon): `MellonIdPMetadataFile`,
  `MellonSPMetadataFile` and the rest of `app2.conf` (Part 4)
- [Keycloak Server Administration Guide](https://www.keycloak.org/docs/latest/server_admin/index.html),
  "Auditing user events": by default events are not stored or displayed, and only error events go to the
  admin console and the server's log file
