# Signing out everywhere

## Introduction

**What logout means with single sign-on.** Signing in once leaves more than one thing behind: a session at
the identity provider (IdP), a session at every app the person opened, and the tokens those apps hold.
Each ends on its own clock. Signing out of one app ends only that app's session, unless a logout protocol
carries the news to the others.

**The problem it solves.** `sso-primer` Part 3 told of the two kinds of session. A person who signs out at a
shared desk, or who leaves the company, should lose access everywhere, not just in the app where they
clicked Sign out. OpenID Connect and the Security Assertion Markup Language (SAML) each define ways for the
IdP and the apps to tell each other that a session has ended.

**Where it came from.** The back-channel logout specification that the Concepts quote was written by M. Jones and J. Bradley
([OpenID Connect Back-Channel Logout 1.0](https://openid.net/specs/openid-connect-backchannel-1_0.html)).

**Where this lab fits.** This is the sixth lab of the `sso-web` series, after `sso-web-mfa`. Here app1 and
app2 learn to end sessions at Keycloak and to hear when Keycloak ends them, a contractor who has left is
disabled, and the orders application programming interface (API) from `sso-web-tokens` asks Keycloak about every token. `sso-web-keycloak-ops`
comes next and closes the series.

## Before you start

- `sso-web-mfa`: the step before this one. Keycloak, the office's identity provider (IdP), signs people
  in to app1 with OpenID Connect (OIDC), a password and a one-time code. alice's code secret is in
  `/root/alice.totp` on `ws1`. This lab starts with all of that in place.
- `sso-web-tokens`: the access token app1 sends to api1, and how api1 checks it on its own.
- The Security Assertion Markup Language (SAML) lab of this series: how app2 signs people in, and the metadata it and Keycloak hold about each
  other.

**Lab credentials** (lab-only test values): `alice` / `Alice-2026`, `dave` / `Dave-2026`; `api1`'s client
secret, set in Part 5, `api1-Lab-Secret-2026`; Keycloak's
administrator in the realm `master`, `admin` / `Admin-Lab-2026`.

**On Windows.** The browser sign-ins work as on a Mac, through `vm\up.ps1`'s localhost relay, which is on by
default: this lab's pages always open at their `<lab>--<node>--<port>.localhost:8081` address, the one
Keycloak and the apps have on file. With the relay off (`-NoLocalhost`) those addresses don't reach the virtual machine (VM), so
do the sign-ins with `pyite-sso-walk` on `ws1`, which takes the same steps a browser takes and prints them.

## Scenario

One sign-in now opens every Harbor app. The other side of that: signing out should end it everywhere,
and when a session ends at Keycloak, every app should know. Today you give app1 a Sign out that reaches
Keycloak, give app1 an address where Keycloak can tell it of a logout, sign out of app2, the Security
Assertion Markup Language (SAML) app, everywhere, disable dave, a contractor who has left, and find out what signing out does not undo: an
access token api1 already accepts. Last, api1 gets a second door that asks Keycloak about every token.

| Node | Role today |
|---|---|
| `idp` | Keycloak 26.8.4, realm `harbor`, at `10.50.0.10`; `kcadm.sh` there is signed in as the lab's administrator |
| `app1` | the intranet, Apache with `mod_auth_openidc`, at `10.50.0.21` |
| `app2` | the expenses app, Apache with `mod_auth_mellon` (SAML), at `10.50.0.22` |
| `api1` | the orders API (application programming interface), at `10.50.0.23`; it checks access tokens itself on port 80, and in Part 5 asks Keycloak on port 81 |
| `ws1` | a staff workstation at `10.50.0.31`, with `pyite-sso-walk`, `curl` and `jq` |

## Concepts for this lab

### Three things that last

A signed-in person leaves three things behind, each with its own end:

| What | Kept by | Ends when |
|---|---|---|
| the single sign-on (SSO) session, cookies `KEYCLOAK_SESSION` and `KEYCLOAK_IDENTITY` | Keycloak | signed out, or idle 1800 s (`ssoSessionIdleTimeout`) |
| app1's own session, cookie `mod_auth_openidc_session` | app1 | app1 is told, or the cookie's session runs out |
| the access token app1 sends to api1 | whoever holds it | it expires, 300 s after it was made (`accessTokenLifespan`) |

Ending the first doesn't end the other two by itself. That is what logout protocols are for.

### Three kinds of logout

OpenID Connect has three ways to end sessions, and they differ in who carries the message:

- **RP-initiated logout** (OpenID Connect RP-Initiated Logout 1.0). The app, called the relying
  party (RP), sends the browser to the `end_session_endpoint` of the identity provider, which these
  specifications call the OpenID Provider (OP), with the ID token as a hint
  and a `post_logout_redirect_uri` to come back to. Keycloak publishes it in its discovery document as
  `http://sso-web--idp--8080.localhost:8081/realms/harbor/protocol/openid-connect/logout`.

  It starts from
  the person pressing **Sign out**.
- **Front-channel logout** (OpenID Connect Front-Channel Logout 1.0). The OP's logout page loads each
  app's logout address in hidden frames in the browser. It works only while that browser is there, and
  Keycloak's guide warns that a page's Content Security Policy can block it.
- **Back-channel logout** (OpenID Connect Back-Channel Logout 1.0). The OP sends a Hypertext Transfer Protocol (HTTP)
  POST straight to each app's registered back-channel logout Uniform Resource Identifier (URI), with a
  signed **logout token**, a JSON Web Token (JWT; JSON is JavaScript Object Notation), in a
  form field `logout_token`.

  The token carries an `events` claim naming the back-channel logout event and the
  session id `sid` or the subject `sub` (§2.4). The app checks the signature, ends that session and
  answers 200 (§2.6–2.8).

  No browser is needed, so it works when an administrator ends a session too.

Keycloak's guide says the same: when the administrator signs a user out, back-channel logout can reach
the apps and front-channel logout can't.

**Why two ways that both have holes.** Each one fails where the other doesn't. The back-channel specification says a message from server to server can be more reliable
than one carried by the browser, because in the front channel the app's browser session must still be active
for the message to arrive.

Its costs: the app has to
find and end the session itself, with none of the cookies a browser would bring, and its back-channel
logout address must be reachable from every OpenID provider it uses ([OpenID Connect Back-Channel Logout
1.0 §1](https://openid.net/specs/openid-connect-backchannel-1_0.html)).

Front-channel logout has the
opposite weakness: if the person closes the browser before Keycloak's logout page renders, or before it
sends the logout requests, the apps' sessions might not end ([Keycloak Server Administration Guide,
Front-channel logout](https://www.keycloak.org/docs/latest/server_admin/index.html)).

**Why the logout token looks the way it does.** A logout token is a JWT from the same OpenID provider
as an ID token, so the specification makes sure one can't stand in for the other. It MUST NOT contain a
nonce, which makes it invalid if someone tries to use it in a forged sign-in response (§2.4), and the
specification recommends explicit typing as a best practice for new deployments, to stop a token issued
for one purpose from being used for another (§4.1).

## Part 1 — Sign out from app1, at Keycloak too

### The idea

`mod_auth_openidc` signs a person out when the browser opens its redirect URI with `?logout=<address>`:
it ends its own session and, since Keycloak's discovery document has an `end_session_endpoint`, sends the
browser there with the ID token as `id_token_hint` and the address as `post_logout_redirect_uri` (its
wiki, "How do I logout users?"; RP-Initiated Logout §2).

Keycloak ends its own session, then sends the
browser back to that address, but only if the address is registered for the client: Keycloak's **Valid
post logout redirect URIs**, attribute `post.logout.redirect.uris`.

The specification says the OP
"MUST NOT perform post-logout redirection" to an address that doesn't exactly match a registered one
(RP-Initiated Logout §3), so that nobody can turn the logout into a redirect to a site of their choosing.

```show
title: "alice presses Sign out on app1"
text: "Step through the three hops of an RP-initiated logout."
simplifies: "The ID token in id_token_hint is shortened; the sign-in after the logout is one line."
scene:
  type: ladder
  from: "sso-web-logout: pyite-sso-walk --jar --full on ws1, app1's redirect URI with ?logout="
  parties: [{ws1: "ws1 (alice)"}, {app1: "app1"}, {idp: "idp (Keycloak)"}]
simulate:
  - caption: "alice opens app1's Sign out address. app1 ends its own session and sends her to Keycloak's end_session_endpoint."
    send: [{from: ws1, to: app1, label: "GET /redirect_uri?logout=<app1's home>"},
           {from: app1, to: ws1, label: "302 to Keycloak's logout, with the hint"}]
    mark: {app1: "session ended"}
  - caption: "Keycloak checks the hint and the address, ends alice's session, deletes its cookies and sends her back."
    send: [{from: ws1, to: idp, label: "GET …/logout?id_token_hint=…"},
           {from: idp, to: ws1, label: "302 to app1's home, cookies cleared"}]
    mark: {idp: "alice: no session"}
  - caption: "app1's home page wants a session, so app1 sends her to Keycloak, which shows the sign-in form: she is signed out of both."
    send: [{from: ws1, to: app1, label: "GET /"}, {from: app1, to: ws1, label: "302 to Keycloak: sign-in form"}]
  - caption: "Outcome: one Sign out ended app1's session and Keycloak's. Other apps learn of it only if Keycloak tells them (Part 2)."
```

**Predict.** Before Task 1, alice opens the same Sign out address. Where does she end up, and is she
still signed in at Keycloak?

**Task 1.** On `idp`, register app1's home page as an address app1 may come back to after a logout:

```bash on:idp
id=$(kcadm.sh get clients -r harbor -q clientId=app1 --fields id --format csv --noquotes)
kcadm.sh update "clients/$id" -r harbor -s 'attributes."post.logout.redirect.uris"=http://sso-web--app1--80.localhost:8081/'
```

- `post.logout.redirect.uris` holds the addresses app1 may name; each must match exactly.

On `ws1`, sign alice in, then sign her out with app1's Sign out address, and print every hop:

```bash on:ws1
rm -f /root/l.json
pyite-sso-walk --user alice --password Alice-2026 --totp-file /root/alice.totp --jar /root/l.json http://sso-web--app1--80.localhost:8081/whoami | tail -1 | cut -c1-80
pyite-sso-walk --jar /root/l.json "http://sso-web--app1--80.localhost:8081/redirect_uri?logout=http%3A%2F%2Fsso-web--app1--80.localhost%3A8081%2F" | cut -c1-150
```

- `?logout=` takes the address to come back to, URL-encoded (`%3A` is `:`, `%2F` is `/`).
- The second walk has no `--user`: it can't sign alice back in, so it stops at the sign-in form.

### What happened

In a capture run (long lines cut with …; the walk prints query values decoded):

```text
final: 200 at http://sso-web--app1--80.localhost:8081/whoami: user: alice OIDC_C…
 1 -> GET http://sso-web--app1--80.localhost:8081/redirect_uri?logout=http://sso-web--app1--80.localhost:8081/
   <- 302 Found (1028 ms)  Location: http://sso-web--idp--8080.localhost:8081/realms/harbor/protocol/openid-connect/logout?id_token_hint=eyJhbGci…&p…
 2 -> GET http://sso-web--idp--8080.localhost:8081/realms/harbor/protocol/openid-connect/logout?id_token_hint=eyJhbGci…&post_logout_redirect_uri=htt…
   <- 302 Found (119 ms)  Location: http://sso-web--app1--80.localhost:8081/  sets AUTH_SESSION_ID, -KEYCLOAK_IDENTITY, -KEYCLOAK_SESSION
 3 -> GET http://sso-web--app1--80.localhost:8081/
   <- 302 Found (4 ms)  Location: http://sso-web--idp--8080.localhost:8081/realms/harbor/protocol/openid-connect/auth?response_type=code&scope=openid …
 4 -> GET http://sso-web--idp--8080.localhost:8081/realms/harbor/protocol/openid-connect/auth?response_type=code&scope=openid profile email&client_id=…
   <- 200 OK (23 ms)  sets AUTH_SESSION_ID, KC_AUTH_SESSION_HASH, KC_RESTART
   page: the sign-in form (give --user and --password to fill it)
```

Hop 1: app1 ended its own session and sent the browser to Keycloak's `end_session_endpoint`, with the ID
token it holds as `id_token_hint` and its home page as `post_logout_redirect_uri`. Hop 2: Keycloak knew
from the hint whose session to end, ended it (the minus signs are cookies it deleted:
`KEYCLOAK_IDENTITY`, `KEYCLOAK_SESSION`), and sent the browser to the registered address with no question
asked.

Hops 3 and 4: app1 has no session, Keycloak has none either, so alice gets the sign-in form. Both
sessions ended with one click.

```quiz
question: "Why does Keycloak refuse a post_logout_redirect_uri that isn't registered for app1?"
choices:
  - text: "So that its logout can't be used to send people to any site an attacker names"
    correct: true
    why: "RP-Initiated Logout §3: the OP redirects only to an address that exactly matches a registered one."
  - text: "Because the logout would fail without it"
    why: "Keycloak can end the session either way; the registration is about where it may send the browser."
  - text: "So that app1 knows the logout happened"
    why: "app1 ended its own session before the redirect; the address is only where the browser lands."
```

## Part 2 — Back-channel logout to app1

### The idea

Keycloak can tell app1 only if it knows where to post. You register app1's back-channel logout URI on
its client. `mod_auth_openidc` answers back-channel logout at its own redirect URI with
`?logout=backchannel` (its wiki, frequently asked questions (FAQ), "How do I logout users?"). Keycloak posts from inside the lab, so it
uses app1's lab name, `http://app1`, not the browser's page address.

```show
title: "The administrator signs alice out"
text: "Step through what reaches app1 when alice's session ends at Keycloak."
simplifies: "alice's sign-in is one step; the logout token's fields are named, not shown in full."
scene:
  type: ladder
  from: "sso-web-logout: pyite-sso-walk --jar and curl on ws1, app1's access log"
  parties: [{ws1: "ws1 (alice, admin)"}, {idp: "idp (Keycloak)"}, {app1: "app1"}]
simulate:
  - caption: "alice signs in to app1. Her browser now holds Keycloak's session cookies and app1's own session cookie."
    send: [{from: ws1, to: app1, label: "GET /whoami: user: alice"}]
    mark: {app1: "session: alice"}
  - caption: "The administrator, from ws1, asks Keycloak's admin interface to end alice's sessions. Keycloak answers 204: done."
    send: [{from: ws1, to: idp, label: "POST …/users/<alice>/logout"}, {from: idp, to: ws1, label: "204"}]
    mark: {idp: "alice: no session"}
  - caption: "Keycloak posts a signed logout token for alice's session to app1's back-channel logout URI. app1 ends that session and answers 200."
    send: [{from: idp, to: app1, label: "POST /redirect_uri?logout=backchannel",
            pdu: {proto: HTTP POST, form: "logout_token=<signed JWT>", events: "backchannel-logout", sid: "alice's session"}, tag: [sid]},
           {from: app1, to: idp, label: "200"}]
    mark: {app1: "session ended"}
  - caption: "alice opens app1 again with the same cookies. app1 no longer knows the session and sends her to Keycloak, which shows the sign-in form."
    send: [{from: ws1, to: app1, label: "GET /whoami"}, {from: app1, to: ws1, label: "302 to Keycloak: sign-in form"}]
  - caption: "Outcome: one action at Keycloak ended the session at app1 too, with no browser involved."
```

**Predict.** Without the back-channel address, what does alice see when she opens app1 again right after
the administrator signs her out?

**Task 2.** On `idp`, give the client `app1` its back-channel logout URI:

```bash on:idp
id=$(kcadm.sh get clients -r harbor -q clientId=app1 --fields id --format csv --noquotes)
kcadm.sh update "clients/$id" -r harbor -s frontchannelLogout=false \
  -s 'attributes."backchannel.logout.url"=http://app1/redirect_uri?logout=backchannel' \
  -s 'attributes."backchannel.logout.session.required"=true'
```

- The first line finds the client's internal id (`-q clientId=app1` filters, `--fields id --format csv
  --noquotes` prints it bare). `-r harbor` is the realm; `-s` sets a field.
- `frontchannelLogout=false` turns Keycloak's front-channel logout off for app1, so it uses the
  back channel.
- `backchannel.logout.url` is where Keycloak posts; `backchannel.logout.session.required` puts the
  session id `sid` in the logout token, so app1 ends exactly that session (Back-Channel Logout §2.2).

Then, on `ws1`, sign alice in with a cookie jar, sign her out as the administrator, and open app1 again
with the same jar:

```bash on:ws1
rm -f /root/ck.json
pyite-sso-walk --user alice --password Alice-2026 --totp-file /root/alice.totp --jar /root/ck.json http://sso-web--app1--80.localhost:8081/whoami | tail -1
t=$(curl -s -d grant_type=password -d client_id=admin-cli -d username=admin -d password=Admin-Lab-2026 http://idp:8080/realms/master/protocol/openid-connect/token | jq -r .access_token)
uid=$(curl -s -H "Authorization: Bearer $t" "http://idp:8080/admin/realms/harbor/users?username=alice&exact=true" | jq -r ".[0].id")
curl -s -o /dev/null -w "logout: %{http_code}\n" -X POST -H "Authorization: Bearer $t" http://idp:8080/admin/realms/harbor/users/$uid/logout
pyite-sso-walk --jar /root/ck.json http://sso-web--app1--80.localhost:8081/whoami | grep -E 'page:|final'
```

- `--jar /root/ck.json` keeps the cookies in a file between walks, as one browser keeps them. The last
  walk has no `--user`, so it can't sign in again: it shows what the cookies alone get.
- The `t=` line gets an access token for Keycloak's own admin interface: a POST (`-d`) to the `master`
  realm's token endpoint, with the built-in client `admin-cli` and the administrator's password, and
  `jq -r .access_token` keeps the token.
- The `uid=` line asks the admin REST (Representational State Transfer) interface for the user `alice`,
  exactly that name; it answers with a list, and `.[0].id` is her id.
- The `curl -X POST …/users/<id>/logout` line ends all of alice's sessions. `-o /dev/null` drops the body
  and `-w` prints the HTTP status. The check runs these same requests.

On `app1`, look for Keycloak's POST in the access log:

```bash on:app1
grep 'logout=backchannel' /var/log/apache2/other_vhosts_access.log | tail -2
```

### What happened

The admin interface answered `logout: 204`, and `app1`'s log shows the POST, from `idp`'s address (the
first of the two lines `tail -2` printed):

```text
sso-web--app1--80.localhost:80 10.50.0.10 - "" [24/Dec/2026:06:35:30 +0000] "POST /redirect_uri?logout=backchannel HTTP/1.1" 200 216 "-" "Apache-HttpClient/4.5.14 (Java/21.0.13.1)"
…
```

`10.50.0.10` is `idp`, and the user agent is Keycloak's Java HTTP client: no browser took part. The 200
is app1 accepting the token. alice's next walk with the same cookies:

```text
   page: the sign-in form (give --user and --password to fill it)
final: 200 at http://sso-web--idp--8080.localhost:8081/realms/harbor/protocol/openid-connect/auth?…: Sign in to your account
```

app1 forgot her session and sent her to Keycloak, and Keycloak had none either, so it asked her to sign in.

**Explore in the Runs tab.** After Task 5, each run signs alice in to app1 and app2, has Keycloak sign
her out, and asks each app, and api1 with her token, three times over 20 seconds whether she is still in.

Run once with the lever **app1's back-channel logout address** on
**http://app1/redirect_uri?logout=backchannel**, and pin it. Switch to **No address** and run again. In a capture run, the two runs:

```text
Keycloak signed alice out
t+0s: app1 out, app2 in, api1 200, api1:81 401
t+10s: app1 out, app2 in, api1 200, api1:81 401
t+20s: app1 out, app2 in, api1 200, api1:81 401

Keycloak signed alice out
t+0s: app1 in, app2 in, api1 200, api1:81 401
t+11s: app1 in, app2 in, api1 200, api1:81 401
t+21s: app1 in, app2 in, api1 200, api1:81 401
```

<details class="deeper"><summary>Reading the capture, line by line</summary>

With the address, app1 was out at once; with none, it let her in for the whole run. app2 kept her session
both times: it has no back channel from Keycloak, and an admin logout sends it no SAML logout request.

api1 on port 80 kept taking her token, a JWT it checks alone, until it expires; port 81 asks Keycloak each
time and refused it at once, both times. Each line is one moment: what each party believes depends on what
it was told, not on what happened at Keycloak.

</details>

```quiz
question: "With no back-channel address, Keycloak ends alice's session. Why does app1 still let her in?"
choices:
  - text: "app1 checks its own session cookie, and nobody told app1 the Keycloak session ended"
    correct: true
    why: "app1 only asks Keycloak when it has no session of its own; back-channel logout is how Keycloak tells it."
  - text: "Keycloak's logout failed"
    why: "It answered 204, and a sign-in at Keycloak itself would ask for her password again."
  - text: "app1 asks Keycloak on every request and got a cached answer"
    why: "After sign-in, app1 decides from its own session; it doesn't ask Keycloak per request."
```

## Part 3 — Single logout for app2

### The idea

SAML has its own logout, **single logout** (SAML Profiles §4.4). The service provider that the person
signs out of sends the identity provider a signed `LogoutRequest`. The identity provider ends its session,
asks every other service provider in the session to end theirs, then answers the first one with a
`LogoutResponse`.

In Keycloak "every other" includes OIDC clients: app1 hears of it over its back channel
(Part 2).

`mod_auth_mellon` starts single logout when the browser opens its logout endpoint,
`/mellon/logout?ReturnTo=<address>`; `ReturnTo`, where to go afterwards, is required (mod_auth_mellon
README). Keycloak knows where to send the answer because the `app2` client has mellon's logout endpoint as
its `saml_single_logout_service_url_redirect` (`sso-web-saml`, Task 2).

What `app2` still lacks is a
**Sign out** link for people to press.

```show
title: "alice signs out of app2"
text: "Step through a SAML single logout started at app2."
simplifies: "The messages travel in redirects with their signatures (HTTP-Redirect binding); only their names are shown."
scene:
  type: ladder
  from: "sso-web-logout: pyite-sso-walk --jar on ws1, app2's /mellon/logout"
  parties: [{ws1: "ws1 (alice)"}, {app2: "app2 (mellon)"}, {idp: "idp (Keycloak)"}, {app1: "app1"}]
simulate:
  - caption: "alice presses Sign out on app2. mellon sends her to Keycloak with a signed LogoutRequest."
    send: [{from: ws1, to: app2, label: "GET /mellon/logout?ReturnTo=…"}, {from: app2, to: ws1, label: "303 to Keycloak: LogoutRequest"}]
  - caption: "Keycloak ends alice's session, and tells app1 over the back channel (Part 2)."
    send: [{from: ws1, to: idp, label: "GET …/protocol/saml?SAMLRequest=…"}, {from: idp, to: app1, label: "POST logout_token"}]
    mark: {idp: "alice: no session", app1: "session ended"}
  - caption: "Keycloak answers app2 with a signed LogoutResponse, through the browser. mellon ends its session and goes to ReturnTo."
    send: [{from: idp, to: ws1, label: "302 to app2: LogoutResponse"}, {from: ws1, to: app2, label: "GET /mellon/logout?SAMLResponse=…"},
           {from: app2, to: ws1, label: "303 to ReturnTo, clears mellon-cookie"}]
    mark: {app2: "session ended"}
  - caption: "Outcome: one Sign out on a SAML app ended the SAML session, Keycloak's, and the OIDC app's."
```

**Predict.** Part 2 gave app1 a back-channel address. Without it, which of the three sessions would be
left after alice signs out of app2?

**Task 3.** On `app2`, add a Sign out link to the home page:

```bash on:app2
echo '<p><a href="/mellon/logout?ReturnTo=http://sso-web--app2--80.localhost:8081/">Sign out</a></p>' >> /var/www/app2/index.html
cat /var/www/app2/index.html
```

On `ws1`, sign alice in to both apps, follow the link, and try both apps again with the same cookies:

```bash on:ws1
rm -f /root/s.json
pyite-sso-walk --user alice --password Alice-2026 --totp-file /root/alice.totp --jar /root/s.json --then http://sso-web--app2--80.localhost:8081/whoami http://sso-web--app1--80.localhost:8081/whoami | grep '^final' | cut -c1-90
pyite-sso-walk --jar /root/s.json "http://sso-web--app2--80.localhost:8081/mellon/logout?ReturnTo=http://sso-web--app2--80.localhost:8081/" | grep -E '^ *[0-9]+ ->|<-' | cut -c1-130
pyite-sso-walk --jar /root/s.json http://sso-web--app2--80.localhost:8081/whoami | grep -E 'page:|^final' | cut -c1-90
pyite-sso-walk --jar /root/s.json http://sso-web--app1--80.localhost:8081/whoami | grep -E 'page:|^final' | cut -c1-90
```

- `--then <address>` makes the walk open a second address after the first, with the same cookies: one
  sign-in, two apps.

### What happened

In a capture run (long lines cut with …):

```text
final: 200 at http://sso-web--app1--80.localhost:8081/whoami: user: alice OIDC_CLAIM_acr=s…
final: 200 at http://sso-web--app2--80.localhost:8081/whoami: user: alice MELLON_IDP=http:…
 1 -> GET http://sso-web--app2--80.localhost:8081/mellon/logout?ReturnTo=http://sso-web--app2--80.localhost:8081/
   <- 303 See Other (82 ms)  Location: http://sso-web--idp--8080.localhost:8081/realms/harbor/protocol/saml?SAMLRequest=fZJfS8Mw…
 2 -> GET http://sso-web--idp--8080.localhost:8081/realms/harbor/protocol/saml?SAMLRequest=fZJfS8Mw…&RelayState=http://sso-web--…
   <- 302 Found (256 ms)  Location: http://sso-web--app2--80.localhost:8081/mellon/logout?SAMLResponse=fZJNb8Iw…&RelayState=http…
 3 -> GET http://sso-web--app2--80.localhost:8081/mellon/logout?SAMLResponse=fZJNb8Iw…&RelayState=http://sso-web--app2--80.local…
   <- 303 See Other (47 ms)  Location: http://sso-web--app2--80.localhost:8081/  sets -mellon-cookie
 4 -> GET http://sso-web--app2--80.localhost:8081/
   <- 303 See Other (34 ms)  Location: http://sso-web--app2--80.localhost:8081/mellon/login?ReturnTo=http://sso-web--app2--80.loca…
 5 -> GET http://sso-web--app2--80.localhost:8081/mellon/login?ReturnTo=http://sso-web--app2--80.localhost:8081/&IdP=http://sso-we…
   <- 303 See Other (33 ms)  Location: http://sso-web--idp--8080.localhost:8081/realms/harbor/protocol/saml?SAMLRequest=lZJva9sw…
 6 -> GET http://sso-web--idp--8080.localhost:8081/realms/harbor/protocol/saml?SAMLRequest=lZJva9sw…&RelayState=http://sso-web--…
   <- 200 OK (56 ms)  sets AUTH_SESSION_ID, KC_AUTH_SESSION_HASH, KC_RESTART
   page: the sign-in form (give --user and --password to fill it)
final: 200 at http://sso-web--idp--8080.localhost:8081/realms/harbor/protocol/saml?SAMLReq…
   page: the sign-in form (give --user and --password to fill it)
final: 200 at http://sso-web--idp--8080.localhost:8081/realms/harbor/protocol/openid-conne…
```

Hop 1 is app2's `LogoutRequest`, in the redirect binding; hop 2 is Keycloak's `LogoutResponse`, after it
ended its own session and, on the back channel where the walk can't see it, posted a logout token to app1.

Hop 3: app2 deleted its cookie (`-mellon-cookie`) and sent the browser home, where hops 4 to 6 are a fresh
sign-in that stops at the form. The last two walks, the same cookies at each app: both send alice to
Keycloak's sign-in form. One Sign out on app2 ended all three sessions.

```quiz
question: "In the single logout, how did app1 learn that alice signed out of app2?"
choices:
  - text: "Keycloak posted a logout token to app1's back-channel address when the session ended"
    correct: true
    why: "Keycloak ends the session once, whichever protocol asked, and tells every client it can reach."
  - text: "app2 told app1"
    why: "Service providers never talk to each other; each knows only the identity provider."
  - text: "app1 asked Keycloak on its next request"
    why: "app1 decides from its own session; without the back channel it would not have known."
```

## Part 4 — Disabling dave

### The idea

dave, a contractor, has left. Signing him out ends today's sessions but not tomorrow's sign-in: his
password still works. **Disabling** his user makes Keycloak refuse every new sign-in, whatever the
password. Disable first, then end his sessions, so that he can't sign straight back in between.

```show
title: "dave signs in after he is disabled"
text: "Step through what the walk prints for a disabled user."
simplifies: "Only the walk's page lines are shown; its redirects are left out."
scene:
  type: terminal
  host: "root@ws1"
  prompt: "#"
  from: "sso-web-logout, Keycloak 26.8.4: pyite-sso-walk as dave on ws1"
simulate:
  - caption: "The walk fills in the sign-in form with dave's correct password."
    run:
      cmd: "pyite-sso-walk --user dave --password Dave-2026 <app1>/whoami | grep -E 'page:|final'"
      out: |
           page: the sign-in form; filling it in as dave
      hl: {"filling it in as dave": info}
  - caption: "Keycloak sends the form back with its message: the account is disabled. The password was never the question."
    run:
      out: |
           page: the sign-in form again: refused (Account is disabled, contact your administrator.)
      hl: {"Account is disabled, contact your administrator.": bad}
  - caption: "Outcome: dave can't start a new session at any app, and the sessions he had were ended too."
```

**Predict.** dave got an access token for api1 an hour before he was disabled. Does it still work?

**Task 4.** On `idp`, disable dave and end any session he still has:

```bash on:idp
id=$(kcadm.sh get users -r harbor -q username=dave -q exact=true --fields id --format csv --noquotes)
kcadm.sh update "users/$id" -r harbor -s enabled=false
kcadm.sh create "users/$id/logout" -r harbor
```

- `-q username=dave -q exact=true` finds exactly dave, not every name containing `dave`.
- `enabled=false` disables the user; `create users/<id>/logout` is the same "end all sessions" request
  as Task 2's `curl`, sent by `kcadm.sh`.

Then try him from `ws1`:

```bash on:ws1
pyite-sso-walk --user dave --password Dave-2026 http://sso-web--app1--80.localhost:8081/whoami | grep -E 'page:|final'
```

### What happened

The walk printed the lines on the card and ended on Keycloak's sign-in page, not at app1. Disabling keeps
dave's user and his groups in the realm, so he can be checked or turned back on later; deleting him would
remove them.

```quiz
question: "Why disable dave before ending his sessions, not after?"
choices:
  - text: "So he can't sign in again in between: a new sign-in after the logout would start a new session"
    correct: true
    why: "Disabling stops new sign-ins; the logout then ends the old sessions."
  - text: "Because logout doesn't work on an enabled user"
    why: "Task 2 signed out alice, who is enabled."
  - text: "Disabling also revokes his access tokens"
    why: "A token already issued stays good until it expires; Part 5 shows it."
```

## Part 5 — What logout does not undo, and introspection

### The idea

api1 checks an access token by itself: the signature against Keycloak's public keys, the issuer, the
audience, the expiry (`sso-web-tokens`). It never asks Keycloak whether the session behind the token is
still alive. Keycloak's guide says it of signing out sessions: tokens already issued are not revoked;
they expire. So a token handed out before a logout keeps working until its `exp`.

The cure, where an API must know at once, is **token introspection** (Request for Comments (RFC) 7662): the API posts the token
to the authorization server's introspection endpoint, authenticating as itself, and gets back a JSON
answer whose `active` says whether the token is good now (§2.1, §2.2). Keycloak's answer is `false` once
the session behind the token has ended.

The price is a call to Keycloak for each request, and Keycloak
must be up for api1 to work.

`mod_auth_openidc` can do either check. On a second port, 81, api1 gets the same `/orders` behind
introspection: `OIDCOAuthIntrospectionEndpoint`, with api1's own client ID and secret to authenticate
there (`client_secret_basic` by default).

One more setting matters: the module caches an introspection
answer, by default until the token's `exp` (`OIDCOAuthTokenIntrospectionInterval` 0), which would bring
back the very window introspection is meant to close. `-1` turns the cache off (auth_openidc.conf).

The
module also logs, at start, that its OAuth 2.0 resource server part is deprecated in favor of a separate
module, `mod_oauth2`; it still works in the version on `api1`, 2.4.17.

```show
title: "alice's token across a logout, at both doors"
text: "Step through one access token used before and after the logout, at port 80 and at port 81."
simplifies: "app1 is left out: ws1 calls api1 directly with the token, as the task does."
scene:
  type: ladder
  from: "sso-web-logout: pyite-sso-walk --token-out and curl on ws1, api1 ports 80 and 81"
  parties: [{ws1: "ws1"}, {api1: "api1"}, {idp: "idp (Keycloak)"}]
simulate:
  - caption: "alice signs in; the walk keeps the access token app1 got for her. It lives 300 s."
    send: [{from: idp, to: ws1, label: "access token, aud api1"}]
  - caption: "Port 80 checks the token itself: 200. Port 81 asks Keycloak first: active true, 200."
    send: [{from: ws1, to: api1, label: "GET :80/orders: 200"}, {from: ws1, to: api1, label: "GET :81/orders"},
           {from: api1, to: idp, label: "POST token/introspect (api1 + secret)"}, {from: idp, to: api1, label: "active: true"},
           {from: api1, to: ws1, label: "200", color: "#2b8a3e"}]
  - caption: "The administrator ends alice's sessions at Keycloak."
    send: [{from: ws1, to: idp, label: "POST …/users/<alice>/logout: 204"}]
    mark: {idp: "alice: no session"}
  - caption: "The same token. Port 80 sees nothing new: 200. Port 81 asks again and hears active false: 401."
    send: [{from: ws1, to: api1, label: "GET :80/orders: 200"}, {from: ws1, to: api1, label: "GET :81/orders"},
           {from: api1, to: idp, label: "POST token/introspect"}, {from: idp, to: api1, label: "active: false"},
           {from: api1, to: ws1, label: "401", color: "#c92a2a"}]
  - caption: "Outcome: a local check ends a token only at its exp; introspection ends it with the session, for a call per request."
```

**Predict.** Before you run it: after the logout, does api1's port 80 answer 200 or 401? And port 81?

**Task 5.** On `idp`, give `api1`'s client a secret you know:

```bash on:idp
aid=$(kcadm.sh get clients -r harbor -q clientId=api1 --fields id --format csv --noquotes)
kcadm.sh update "clients/$aid" -r harbor -s secret=api1-Lab-Secret-2026
```

On `api1`, open port 81 with a site that introspects each token, and restart Apache:

```bash on:api1
grep -q '^Listen 81' /etc/apache2/ports.conf || echo 'Listen 81' >> /etc/apache2/ports.conf
cat > /etc/apache2/sites-available/api1-introspect.conf <<'CONF'
# api1 on port 81: the same orders, but each token is introspected at Keycloak
<VirtualHost *:81>
  DocumentRoot /var/www/api1
  OIDCOAuthIntrospectionEndpoint http://idp:8080/realms/harbor/protocol/openid-connect/token/introspect
  OIDCOAuthClientID api1
  OIDCOAuthClientSecret api1-Lab-Secret-2026
  OIDCOAuthTokenIntrospectionInterval -1
  OIDCOAuthRemoteUserClaim preferred_username
  OIDCCryptoPassphrase api1-Lab-Cookie-Key-2026
  <Files orders>
    ForceType application/json
  </Files>
  <Location /orders>
    AuthType oauth20
    Require claim aud:api1
  </Location>
</VirtualHost>
CONF
a2ensite -q api1-introspect
systemctl restart apache2
```

- `OIDCOAuthIntrospectionEndpoint` is Keycloak's, from the discovery document's
  `introspection_endpoint`, at the lab name `idp`: api1 calls it inside the lab.
- `OIDCOAuthClientID` and `OIDCOAuthClientSecret` are how api1 signs in to the endpoint.
- `OIDCOAuthTokenIntrospectionInterval -1`: ask Keycloak at every request, keep no answer.
- `Require claim aud:api1` reads the claims of the introspection answer.

On `ws1`, keep alice's access token, ask Keycloak about it yourself, use it at both doors, sign her out,
and do it all again. Do it within five minutes, before the token expires:

```bash on:ws1
pyite-sso-walk --user alice --password Alice-2026 --totp-file /root/alice.totp --token-out /root/tok http://sso-web--app1--80.localhost:8081/whoami | tail -1 | cut -c1-80
T=$(cat /root/tok)
curl -s -u api1:api1-Lab-Secret-2026 -d "token=$T" http://idp:8080/realms/harbor/protocol/openid-connect/token/introspect | jq '{active, aud, exp, preferred_username, client_id}'
echo "port 80: $(curl -s -o /dev/null -w %{http_code} -H "Authorization: Bearer $T" http://api1/orders), port 81: $(curl -s -o /dev/null -w %{http_code} -H "Authorization: Bearer $T" http://api1:81/orders)"
t=$(curl -s -d grant_type=password -d client_id=admin-cli -d username=admin -d password=Admin-Lab-2026 http://idp:8080/realms/master/protocol/openid-connect/token | jq -r .access_token)
uid=$(curl -s -H "Authorization: Bearer $t" "http://idp:8080/admin/realms/harbor/users?username=alice&exact=true" | jq -r ".[0].id")
curl -s -o /dev/null -w "logout: %{http_code}\n" -X POST -H "Authorization: Bearer $t" http://idp:8080/admin/realms/harbor/users/$uid/logout
curl -s -u api1:api1-Lab-Secret-2026 -d "token=$T" http://idp:8080/realms/harbor/protocol/openid-connect/token/introspect; echo
echo "port 80: $(curl -s -o /dev/null -w %{http_code} -H "Authorization: Bearer $T" http://api1/orders), port 81: $(curl -s -o /dev/null -w %{http_code} -H "Authorization: Bearer $T" http://api1:81/orders)"
```

- `--token-out /root/tok` writes the access token app1 holds for alice to a file, and prints its audience
  and how long it has left.
- `curl -u api1:<secret> -d token=…` is the introspection request api1 makes: a form POST with the token,
  and api1's ID and secret in an `Authorization: Basic` header.
- `-H "Authorization: Bearer …"` sends the token the way app1 does.

### What happened

In a capture run, before and after the admin logout:

```text
access token written to /root/tok: aud ['api1', 'account'], expires in 299 s
{
  "active": true,
  "aud": [
    "api1",
    "account"
  ],
  "exp": 1798251397,
  "preferred_username": "alice",
  "client_id": "app1"
}
port 80: 200, port 81: 200
logout: 204
{"active":false}
port 80: 200, port 81: 401
```

Before the logout, Keycloak called the token `active` and both doors took it. After it, Keycloak's answer
was just `{"active":false}`: RFC 7662 §2.2 says the server should give nothing more for a token that isn't
active.

Port 80 still answered 200: it checked the signature and the expiry, both still good, and asked
nobody. Port 81 asked, and answered 401.

`api1`'s error log also warns, at every start, that the resource
server functionality of `mod_auth_openidc` is deprecated in favor of a separate module, `mod_oauth2`:

```text
[auth_openidc:warn] … oidc_check_config_oauth: The OAuth 2.0 Resource Server functionality is deprecated and superseded by a new module, see: https://github.com/OpenIDC/mod_oauth2!
```

```quiz
question: "api1's port 81 answers 401 as soon as alice is signed out. What did Harbor pay for that?"
choices:
  - text: "A call to Keycloak for every request, and api1 down whenever Keycloak is"
    correct: true
    why: "With the cache off, each request waits for the introspection answer (RFC 7662 §4 discusses caching against freshness)."
  - text: "Nothing: introspection is free"
    why: "Port 80 decides with no network call; port 81 needs one per request."
  - text: "Shorter tokens"
    why: "The token is the same 300 s token at both doors."
```

## Summary

- A sign-in leaves three things behind: Keycloak's session, each app's own session, and the access token; ending one doesn't end the others by itself.
- You gave app1 a Sign out that ends its own session and Keycloak's, and brings the browser back only to a registered address.
- You registered a back-channel address, so Keycloak tells app1 directly when a session ends, even when an administrator ends it and no browser takes part.
- Signing out of app2 with SAML single logout ended all three sessions, because Keycloak passed the message on to app1.
- An app Keycloak has no way to tell keeps its own session after a logout.
- For a person who has left, you disabled the user first and then ended the sessions, so that a new sign-in was refused at once.
- An access token already issued outlives the logout until it expires, because api1 checks it alone.
- Introspection closes that gap, at the price of a call to Keycloak for each request; caching the answer would open it again.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Single sign-on session | Keycloak's own session for a person, kept with its cookies | Three things that last |
| RP-initiated logout | the app sends the browser to the identity provider to end the session there | Three kinds of logout |
| Front-channel logout | the identity provider's logout page loads each app's logout address in the browser | Three kinds of logout |
| Back-channel logout | the identity provider posts a signed message straight to each app | Three kinds of logout |
| Logout token | the signed token in that message, which names the session or the person | Three kinds of logout |
| Post-logout redirect address | a registered address the browser may come back to after a logout | Part 1 — Sign out from app1, at Keycloak too |
| Single logout | SAML's logout, in which the identity provider asks every other app in the session to end its own | Part 3 — Single logout for app2 |
| Disabling a user | Keycloak refuses every new sign-in but keeps the user and the groups | Part 4 — Disabling dave |
| Token introspection | the API asks the authorization server whether a token is good now | Part 5 — What logout does not undo, and introspection |

## Verify

```console
labctl check sso-web-logout
```

## Security lens

- **Leavers.** Disable at the IdP first, then end sessions. `kcadm.sh get users -r harbor --fields
  username,enabled` lists who is still enabled, to check against the list of people who left.
- **Apps that can't be told.** An app with no back-channel address keeps its own session after a logout,
  as the lever showed. `kcadm.sh get clients -r harbor --fields clientId,attributes` shows which clients
  have a `backchannel.logout.url`.
- **Short tokens.** A token outlives its session up to its expiry. Keep `accessTokenLifespan` short, and
  use introspection, without a long cache, where an API must know about logouts at once (Part 5).
- **api1's secret.** Port 81 needs api1's client secret in its configuration; a leaked one lets anyone ask
  Keycloak about any token for api1. Keep the file readable by Apache only.
- **The lab's admin token.** It comes from a password grant to `admin-cli`, which RFC 9700 says must not
  be used; a real script uses a client of its own with the client credentials grant.

## Further consideration

1. Keycloak posts logout tokens to `http://app1`. What happens to back-channel logout for an app Keycloak
   can't reach, such as one behind a firewall (Back-Channel Logout §1)?
2. Shorter tokens mean more token requests. What does Harbor trade when it lowers 300 s to 60 s?

## Reference

- [OpenID Connect RP-Initiated Logout 1.0](https://openid.net/specs/openid-connect-rpinitiated-1_0.html):
  §2 `end_session_endpoint`, `id_token_hint`, `post_logout_redirect_uri`, §3 registered addresses only (Part 1)
- [OpenID Connect Front-Channel Logout 1.0](https://openid.net/specs/openid-connect-frontchannel-1_0.html):
  logout through the browser (Concepts)
- [OpenID Connect Back-Channel Logout 1.0](https://openid.net/specs/openid-connect-backchannel-1_0.html):
  §1 why a back channel and its reachability trade-off (authors M. Jones and J. Bradley), §2.2 `backchannel_logout_session_required`, §2.4
  the logout token's claims and why it carries no nonce, §4.1 cross-JWT confusion and explicit typing, §2.5 the POST with `logout_token`, §2.6–2.8 validation and the 200 answer
  (Part 2)
- [mod_auth_openidc wiki, FAQ "How do I logout users?"](https://github.com/OpenIDC/mod_auth_openidc/wiki):
  the back-channel logout URI is the redirect URI with `?logout=backchannel` (Part 2)
- [Keycloak Server Administration Guide](https://www.keycloak.org/docs/latest/server_admin/index.html):
  OIDC logout (front-channel, back-channel, an administrator's logout reaching apps over the back channel);
  signing out sessions leaves issued tokens to expire (Parts 2, 5); Front-channel logout (sessions may stay
  if the browser closes before the logout page sends its requests) (Concepts)
- [Keycloak Admin REST API](https://www.keycloak.org/docs-api/latest/rest-api/index.html):
  `GET /admin/realms/{realm}/users`, `POST /admin/realms/{realm}/users/{id}/logout` (Part 2)
- [RFC 7662: OAuth 2.0 Token Introspection](https://www.rfc-editor.org/rfc/rfc7662.html): §2.1 the request,
  §2.2 the answer and `active`, §4 caching (Part 5)
- [mod_auth_openidc auth_openidc.conf](https://github.com/OpenIDC/mod_auth_openidc/blob/master/auth_openidc.conf):
  `OIDCOAuthIntrospectionEndpoint`, `OIDCOAuthTokenIntrospectionInterval`, the `?logout=` parameter (Parts 1, 5)
- [SAML 2.0 Profiles](https://docs.oasis-open.org/security/saml/v2.0/saml-profiles-2.0-os.pdf): §4.4 single
  logout (Part 3)
- [mod_auth_mellon README](https://github.com/latchset/mod_auth_mellon): the logout endpoint and
  `ReturnTo` (Part 3)
- [RFC 9700: Best Current Practice for OAuth 2.0 Security](https://www.rfc-editor.org/rfc/rfc9700.html): §2.4,
  the resource owner password credentials grant must not be used (Security lens)
