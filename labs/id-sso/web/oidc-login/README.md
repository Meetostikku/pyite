# Signing in to app1 with OpenID Connect

## Introduction

**What OpenID Connect is.** OpenID Connect (OIDC) is one way a web app hands its sign-in to an identity
provider (IdP). The app sends the browser to the IdP, the person signs in there, and the app gets back a
signed statement of who signed in, the ID token (OpenID Connect Core §1, §3.1). The app never sees the
password.

**The problem it solves.** `sso-primer` told why single sign-on exists: one place that checks a password,
instead of one password form per app, and an answer every app can check. OpenID Connect exists because OAuth 2.0, which it builds on, defines no standard way to tell an app who
the person is ([OpenID Connect Core §1](https://openid.net/specs/openid-connect-core-1_0.html)).

**Where it came from.** The OpenID Foundation announced on 26 February 2014 that its membership had ratified OpenID Connect, built on OAuth 2.0
([OpenID Foundation, 26 February 2014](https://openid.net/the-openid-foundation-launches-the-openid-connect-standard/)). `sso-reading-oauth-oidc` tells the longer story, from OAuth 1.0 in
2007 to the later specifications.

**Where it's used today.** Google's OAuth 2.0 sign-in conforms to OpenID Connect and is OpenID Certified
([Google Identity: OpenID Connect](https://developers.google.com/identity/openid-connect/openid-connect)), and
Microsoft's identity platform uses it for single sign-on between apps
([Microsoft Learn: OpenID Connect on the Microsoft identity platform](https://learn.microsoft.com/en-us/entra/identity-platform/v2-protocols-oidc)).

**Where this lab fits.** This is the first hands-on lab of the single sign-on module and the first of the
seven labs of the `sso-web` series, which all run on one topology. Here app1 gets its sign-in. The next
labs build on it: `sso-web-tokens` protects the orders application programming interface (API) with access
tokens, `sso-web-saml` adds a Security Assertion Markup Language (SAML) app, and `sso-web-directory`, `sso-web-mfa`, `sso-web-logout` and `sso-web-keycloak-ops` follow.

## Before you start

- This is the first lab of the series. Keycloak, the office's identity provider (IdP), runs on `idp` with the
  realm `harbor` and its users, but it knows no apps yet. `app1` is open to anyone.
- The module's readings on OAuth 2.0 and OpenID Connect explain the flow at length. This lab teaches what
  its tasks use, so you can start here.
- You should know what a web request, a redirect and a cookie are, and how to run a command in a node's
  shell.

**Lab credentials** (lab-only test values, never real passwords): Keycloak users `alice` / `Alice-2026`
(group staff) and `bob` / `Bob-2026` (group ops); app1's client secret `app1-Lab-Secret-2026`. `kcadm.sh`, Keycloak's admin command line, is on `idp` and is already
signed in as Keycloak's administrator.

> **On Windows.** The browser sign-ins work as on a Mac, through `vm\up.ps1`'s localhost relay, which is on by
> default: this lab's pages always open at their `<lab>--<node>--<port>.localhost:8081` address, the one
> Keycloak and the apps have on file. With the relay off (`-NoLocalhost`) those addresses don't reach the virtual machine (VM),
> so do the sign-ins with `pyite-sso-walk` on `ws1`, which takes the same steps a browser takes and prints
> them.

## Scenario

Harbor's intranet app, `app1`, has no sign-in at all. Each app could keep its own list of passwords, but
then a person has one password per app, and leaving the company means removing them everywhere. Today
you hand sign-in to Keycloak instead: you register `app1` there, put Apache's OpenID Connect module in
front of it, sign in as alice, and read what Keycloak tells `app1` about bob.

| Node | Address | Role today |
|---|---|---|
| `idp` | `10.50.0.10` | Keycloak 26.8.4, realm `harbor`; in the browser at `http://sso-web--idp--8080.localhost:8081` |
| `app1` | `10.50.0.21` | the intranet app on Apache, `/whoami` prints who Apache thinks you are |
| `ws1` | `10.50.0.31` | a workstation with `pyite-sso-walk`, a scripted browser |
| `app2`, `api1`, `ldap1` | `.22`, `.23`, `.30` | used in later labs of the series |

## Concepts for this lab

### One place to sign in

Single sign-on (SSO) means you prove who you are to one service, the identity provider, and every app
trusts what it says. The app never sees your password. In OpenID Connect the app is called the Relying
Party (RP): it relies on the identity provider's word (OpenID Connect Core §1.2). Keycloak keeps users,
groups and apps in a **realm**; here the realm is `harbor`.

The app gets that word as an **ID token**: a short signed statement, "this is bob, signed in at this time,
for app1". It is a JSON Web Token (JWT): three parts separated by dots, a header, a payload of
JavaScript Object Notation (JSON) **claims**, and a signature (Request for Comments (RFC) 7519 §3).

### The authorization code flow

OpenID Connect builds on OAuth 2.0. The flow `app1` uses has the browser carry two short messages and
lets `app1` fetch the token itself (OpenID Connect Core §3.1; RFC 6749 §4.1):

| Step | Who talks to whom | What it carries |
|---|---|---|
| 1 | app1 → browser → Keycloak | the **authorization request**: `client_id`, `redirect_uri`, `scope`, `state`, `nonce`, the Proof Key for Code Exchange (PKCE) challenge |
| 2 | browser ↔ Keycloak | the sign-in form |
| 3 | Keycloak → browser → app1 | a one-time **code** at app1's redirect address |
| 4 | app1 → Keycloak directly | the code, the client secret and the PKCE verifier; the answer holds the tokens |

The scope says which claims app1 asks for. The state, the nonce and the PKCE challenge are guards, explained
below.

Steps 1 to 3 travel through the browser, the **front channel**, where anything in a web address can leak
into history and logs. Step 4 is the **back channel**, a direct call from `app1` to Keycloak. So the
tokens never pass through the browser.

That split is the point of the design, in OAuth's own words: the code lets Keycloak authenticate the
client before it hands anything over, and the tokens go straight to the client without passing through
the browser, where others, the person included, could see them ([RFC 6749 §1.3.1](https://www.rfc-editor.org/rfc/rfc6749.html#section-1.3.1)).

The price is one more round trip, and a code that has to be guarded. It MUST expire shortly after it is
issued, with 10 minutes at most recommended, and it may be used only once (RFC 6749 §4.1.2).

### Three guards on the code

A code is worth stealing, so three values protect it:

- **The redirect URI.** Keycloak sends the code only to a Uniform Resource Identifier (URI) registered
  for the client, compared character by character (OpenID Connect Core §3.1.2.1; RFC 9700 §2.1).
- **`state` and `nonce`.** `state` is a random value `app1` keeps in a cookie and expects back with the
  code, so a code it never asked for is refused (RFC 6749 §10.12). `nonce` goes into the ID token, tying
  the token to this one request (OpenID Connect Core §3.1.2.1).
- **PKCE.** `app1` makes a random secret, the code verifier, and sends only
  its hash, the code challenge, hashed with the Secure Hash Algorithm (SHA), SHA-256 (method `S256`).
  At step 4 it sends the verifier itself, and Keycloak checks that it hashes to the challenge (RFC 7636
  §4.1–4.6). A code copied on the way is useless without the verifier. RFC 9700 §2.1.1 recommends PKCE
  for confidential clients such as `app1` too.

Each guard answers an attack the RFCs describe. Without the exact redirect URI, an attacker could swap
in an address of their own and collect a victim's code, so the server also checks that the token
request names the same redirect URI as the authorization request ([RFC 6749 §10.6](https://www.rfc-editor.org/rfc/rfc6749.html#section-10.6)).
Without state, an attacker could push their own code into a victim's browser, and the app would end
up using the attacker's resources instead of the victim's (§10.12).

PKCE was first written for phones, where a malicious
app can register for the same custom address scheme as the real one and catch the code, and a secret
built into an app can't stay secret ([RFC 7636 §1](https://www.rfc-editor.org/rfc/rfc7636.html#section-1)).

### A confidential client

`app1` runs on a server, so it can keep a **client secret**: Keycloak calls it a confidential client. A
browser-only app can't keep one and is public. `app1` needs only the code flow, so the other ways to
get tokens stay off: the implicit flow, which hands tokens to the browser, and direct access grants,
where the app collects the password itself.

## Part 1 — app1 as a client of Keycloak

### The idea

Before Keycloak takes an authorization request from `app1`, it needs a client record: the client ID, the
secret, the flows allowed and the one redirect URI. You make it with `kcadm.sh`, Keycloak's admin command
line, which talks to the same admin interface as the web console.

```show
title: "What Keycloak publishes, and app1's client record"
text: "Step through the discovery document an app reads first, then the client you register."
simplifies: "Seven fields of the discovery document are shown, out of dozens; the client record is trimmed to the fields Task 1 sets."
scene:
  type: terminal
  host: "ws1 and idp"
  prompt: "$"
  from: "sso-web-oidc-login on ws1 and idp, Keycloak 26.8.4"
simulate:
  - caption: "Any app can read the realm's discovery document. The issuer is the name Keycloak signs its tokens with: the browser address of the realm."
    run:
      cmd: "curl -s http://idp:8080/realms/harbor/.well-known/openid-configuration | jq '{issuer, …}'"
      out: |
        {
          "issuer": "http://sso-web--idp--8080.localhost:8081/realms/harbor",
          "authorization_endpoint": "http://sso-web--idp--8080.localhost:8081/realms/harbor/…/auth",
          "token_endpoint": "http://idp:8080/realms/harbor/protocol/openid-connect/token",
          "jwks_uri": "http://idp:8080/realms/harbor/protocol/openid-connect/certs",
          …
          "code_challenge_methods_supported": [
            "plain",
            "S256"
          ]
        }
      hl: {"http://sso-web--idp--8080.localhost:8081/realms/harbor\"": info}
  - caption: "The browser goes to the authorization endpoint at the browser address; app1 calls the token endpoint inside the lab, at idp. Front channel and back channel."
    run:
      hl: {"http://idp:8080/realms/harbor/protocol/openid-connect/token": ok}
  - caption: "After Task 1: app1 is a confidential client with the code flow only and exactly one redirect URI."
    run:
      cmd: "kcadm.sh get clients -r harbor -q clientId=app1 --fields clientId,publicClient,…,redirectUris"
      out: |
        [ {
          "clientId" : "app1",
          "redirectUris" : [ "http://sso-web--app1--80.localhost:8081/redirect_uri" ],
          "standardFlowEnabled" : true,
          "implicitFlowEnabled" : false,
          "directAccessGrantsEnabled" : false,
          "publicClient" : false,
          …
      hl: {"[ \"http://sso-web--app1--80.localhost:8081/redirect_uri\" ]": ok}
  - caption: "Outcome: Keycloak will start a sign-in for app1 and send the code back to that one address only."
```

**Predict.** The redirect URI you register is the browser address of `app1`, not `http://app1`. Who
follows the redirect to it: Keycloak, `app1`, or the browser?

**Task 1.** On `idp`, register `app1` and give it the `groups` scope:

```bash on:idp
id=$(kcadm.sh create clients -r harbor -i \
  -s clientId=app1 -s 'name=app1 (intranet)' -s protocol=openid-connect \
  -s publicClient=false -s secret=app1-Lab-Secret-2026 \
  -s standardFlowEnabled=true -s implicitFlowEnabled=false \
  -s directAccessGrantsEnabled=false -s serviceAccountsEnabled=false \
  -s 'redirectUris=["http://sso-web--app1--80.localhost:8081/redirect_uri"]' \
  -s 'webOrigins=["http://sso-web--app1--80.localhost:8081"]' \
  -s 'attributes."pkce.code.challenge.method"=S256')
echo "app1's internal id: $id"
gid=$(kcadm.sh get client-scopes -r harbor --fields id,name --format csv --noquotes | grep ',groups$' | cut -d, -f1)
kcadm.sh update "clients/$id/default-client-scopes/$gid" -r harbor
```

- `create clients -r harbor` adds a client to the realm `harbor`; `-i` prints only the new client's
  internal id, which the last line needs. Each `-s field=value` sets one field (Keycloak Server Administration Guide, the admin command line).
- `publicClient=false` with a `secret` makes it confidential. `standardFlowEnabled` is the code flow;
  `implicitFlowEnabled` and `directAccessGrantsEnabled` stay `false`.
- `redirectUris` holds the one exact address, with no wildcard. `webOrigins` is the page origin allowed
  to call Keycloak from scripts.
- `pkce.code.challenge.method=S256` makes Keycloak refuse a request from `app1` without an `S256` challenge.
- The `groups` client scope was made with the realm; it adds a `groups` claim with the user's group
  names. As a **default** scope of `app1`, every token for `app1` gets it without asking.

Look at the result with the `kcadm.sh get clients` command from the card.

### What happened

Keycloak now has a client record that names everything it will accept from `app1`. The secret, the flows and
the redirect URI are the contract. A request that breaks any part of it is refused before anyone sees a
sign-in form. And the browser follows the redirect, which is why the URI is the address the browser
uses.

```quiz
question: "Why does app1's redirect URI use the browser address rather than http://app1?"
choices:
  - text: "The browser follows the redirect that carries the code, so the address must work in the browser"
    correct: true
    why: "Keycloak answers the sign-in with a redirect to this URI; the browser, not Keycloak, opens it."
  - text: "Keycloak can't reach http://app1"
    why: "Keycloak never calls the redirect URI itself; it only puts it in a redirect."
  - text: "Redirect URIs must start with https"
    why: "Production URIs should, but that isn't why: the code goes wherever the browser is sent."
```

## Part 2 — app1 behind mod_auth_openidc

### The idea

Apache's `mod_auth_openidc` makes Apache the Relying Party: it starts the flow for a visitor with no
session, handles the code at `/redirect_uri`, checks the ID token, and then sets its own session cookie.
The app behind it only reads `REMOTE_USER` and the claims the module passes on.

```show
title: "alice signs in to app1"
text: "Step through the five browser hops of a real sign-in, and the back-channel call between them."
simplifies: "Values are cut where the walk cuts them. The token request (step 5) isn't in the walk's output: it goes from app1 to Keycloak directly, during hop 4."
scene:
  type: ladder
  from: "sso-web-oidc-login: pyite-sso-walk --user alice on ws1; RFC 6749 §4.1.3, RFC 7636 §4.5"
  parties: [{browser: "browser (ws1)"}, {app1: "app1"}, {kc: "Keycloak (idp)"}]
simulate:
  - caption: "Hop 1: alice opens /whoami with no session. app1 answers 302 to Keycloak and keeps state in a cookie."
    send: [{from: browser, to: app1, label: "GET /whoami"},
           {from: app1, to: browser, label: "302 → Keycloak auth",
            pdu: {proto: OIDC authorization request, client_id: app1, response_type: code, scope: "openid profile email",
                  state: "Jt8v3D0h…", nonce: "Z388leTK…", code_challenge: "_heHBl81…", challenge_method: S256}, new: [code_challenge]}]
  - caption: "Hop 2: the browser takes the request to Keycloak, which checks client_id and redirect_uri, then sends the sign-in form."
    send: [{from: browser, to: kc, label: "GET …/openid-connect/auth?…"}, {from: kc, to: browser, label: "200 sign-in form"}]
  - caption: "Hop 3: alice's user name and password go to Keycloak only. Keycloak starts its own session (KEYCLOAK_IDENTITY) and redirects with a code."
    send: [{from: browser, to: kc, label: "POST login-actions/authenticate"},
           {from: kc, to: browser, label: "302 → app1 /redirect_uri?code=…",
            pdu: {proto: OIDC authorization response, state: "Jt8v3D0h…", iss: "…localhost:8081/realms/harbor", code: "5d628161…"}, new: [code]}]
  - caption: "Hop 4: the browser brings the code and state to app1. app1 compares state with its cookie."
    send: [{from: browser, to: app1, label: "GET /redirect_uri?state=…&code=…"}]
  - caption: "Back channel: app1 swaps the code for tokens, with its secret and the PKCE verifier. Keycloak checks the verifier hashes to the challenge."
    send: [{from: app1, to: kc, label: "POST token: code + verifier"}, {from: kc, to: app1, label: "ID token + access token"}]
    mark: {kc: "verifier ok"}
  - caption: "app1 checks the ID token, sets its session cookie, and sends alice back to /whoami (hop 5): 200, user alice."
    send: [{from: app1, to: browser, label: "302 → /whoami + session cookie"}, {from: browser, to: app1, label: "GET /whoami"},
           {from: app1, to: browser, label: "200 user: alice"}]
    mark: {app1: "session for alice"}
  - caption: "Outcome: app1 never saw alice's password, and the code was swapped for tokens on the back channel, not through the browser."
```

**Predict.** After Task 2, what does `app1` answer to a request for `/whoami` with no cookie: a sign-in page
of its own, or a redirect?

**Task 2.** On `app1`, write the site with single sign-on, turn the module on, and restart Apache:

```bash on:app1
cat > /etc/apache2/sites-available/app1.conf <<'CONF'
<VirtualHost *:80>
  ServerName sso-web--app1--80.localhost
  DocumentRoot /var/www/app1
  ScriptAlias /whoami /usr/lib/cgi-bin/whoami
  OIDCProviderMetadataURL http://idp:8080/realms/harbor/.well-known/openid-configuration
  OIDCClientID app1
  OIDCClientSecret app1-Lab-Secret-2026
  OIDCRedirectURI http://sso-web--app1--80.localhost:8081/redirect_uri
  OIDCCryptoPassphrase app1-Lab-Cookie-Key-2026
  OIDCPKCEMethod S256
  OIDCScope "openid profile email"
  OIDCRemoteUserClaim preferred_username
  OIDCInfoHook iat access_token access_token_expires id_token userinfo session
  <Location />
    AuthType openid-connect
    Require valid-user
  </Location>
</VirtualHost>
CONF
a2enmod -q auth_openidc
systemctl restart apache2
```

- `OIDCProviderMetadataURL`: the discovery document, read inside the lab at `idp`. The module learns the
  endpoints and the signing keys from it.
- `OIDCClientID` and `OIDCClientSecret`: the client from Task 1. `OIDCRedirectURI` must be the registered
  URI exactly; the module answers on that path itself.
- `OIDCCryptoPassphrase`: the key the module encrypts its state and session cookies with (a lab value).
- `OIDCPKCEMethod S256` adds the challenge; `OIDCScope` the scopes asked for. `openid` makes it OpenID
  Connect rather than plain OAuth 2.0.
- `OIDCRemoteUserClaim preferred_username` sets `REMOTE_USER` to that claim. `OIDCInfoHook` turns on the
  page `/redirect_uri?info=json`, which shows the session's tokens and claims; Task 3 reads it.
- `AuthType openid-connect` with `Require valid-user` on `/` sends anyone without a session to Keycloak
  (mod_auth_openidc wiki).

Check the redirect from `ws1` (the `Host` header names the browser address that `app1`'s site answers):

```bash on:ws1
curl -s -o /dev/null -w '%{http_code} %{redirect_url}\n' -H 'Host: sso-web--app1--80.localhost:8081' http://app1/whoami
```

**In the browser.** [Open app1](web:app1:80), choose **Who am I?** and sign in as `alice`. On `ws1` the
same sign-in prints every hop:

```bash on:ws1
pyite-sso-walk --user alice --password Alice-2026 http://sso-web--app1--80.localhost:8081/whoami
```

- The redirect alone proves only the first hop. The check also runs this walk and wants it to end at
  `/whoami` as `user: alice`: that needs Keycloak to accept `app1`'s secret at the token exchange, and
  `app1` to set its session cookie with its passphrase.

### What happened

The walk printed one request and one answer per hop (codes and secrets cut at eight characters):

```text
 1 -> GET http://sso-web--app1--80.localhost:8081/whoami
   <- 302 Found (11 ms)  Location: http://sso-web--idp--8080.localhost:8081/realms/harbor/protocol/openid-connect/auth?response_type=code&scope=openid profile email&client_id=app1&state=Jt8v3D0h…&redirect_uri=http://sso-web--app1--80.localhost:8081/redirect_uri&nonce=Z388leTK…&code_challenge=_heHBl81…&code_challenge_method=S256  sets mod_auth_openidc_state_Jt8v3D0hpR30lidOiWx4i4TSFD0
 2 -> GET http://sso-web--idp--8080.localhost:8081/realms/harbor/protocol/openid-connect/auth?…
   <- 200 OK (414 ms)  sets AUTH_SESSION_ID, KC_AUTH_SESSION_HASH, KC_RESTART
   page: the sign-in form; filling it in as alice
 3 -> POST http://sso-web--idp--8080.localhost:8081/realms/harbor/login-actions/authenticate?session_code=oLz6QNo2…&…
   <- 302 Found (66 ms)  Location: http://sso-web--app1--80.localhost:8081/redirect_uri?state=Jt8v3D0h…&session_state=DqU3Q9Sk…&iss=http://sso-web--idp--8080.localhost:8081/realms/harbor&code=5d628161…  sets -KC_RESTART, KEYCLOAK_IDENTITY, KEYCLOAK_SESSION
 4 -> GET http://sso-web--app1--80.localhost:8081/redirect_uri?state=Jt8v3D0h…&…&code=5d628161…
   <- 302 Found (92 ms)  Location: http://sso-web--app1--80.localhost:8081/whoami  sets -mod_auth_openidc_state_Jt8v3D0hpR30lidOiWx4i4TSFD0, mod_auth_openidc_session
 5 -> GET http://sso-web--app1--80.localhost:8081/whoami
   <- 200 OK (8 ms)  sets mod_auth_openidc_session
final: 200 at http://sso-web--app1--80.localhost:8081/whoami: user: alice OIDC_CLAIM_acr=1 OIDC_CLAIM_aud=app1 OIDC_CLAIM_email=alice@harbor.test …
```

Hop 1 carries the whole authorization request, and the state cookie's name ends in the same state value.
At hop 3 Keycloak sets its own session cookies; that session is what lets alice into the next app
without typing her password again. At hop 4 `app1` deletes the state cookie (the leading `-`), because
a state is good once.

The 92 ms include `app1`'s back-channel call for the tokens. `/whoami` then shows
`REMOTE_USER` and the claims the module passed on.

```quiz
question: "Someone copies the code from hop 3's address and sends it to Keycloak's token endpoint. What stops them?"
choices:
  - text: "They lack app1's secret and the PKCE verifier, which never left app1"
    correct: true
    why: "The token request needs the client's credentials and the verifier that hashes to the challenge (RFC 7636 §4.6)."
  - text: "Nothing: a code is as good as a token"
    why: "A code is only half the exchange; Keycloak checks who redeems it and the verifier."
  - text: "The browser encrypted the code"
    why: "The code is plain text in the address; that is why the other guards exist."
```

## Part 3 — What the ID token says

### The idea

The ID token is a signed set of claims. Reading it needs no key: the payload is only JSON in base64url, which
is an encoding and not encryption. **Decoding is not checking.** Anyone can write a token with any claims. What makes it worth
trusting is that `app1` checked the signature with Keycloak's published key, and checked that `iss`,
`aud`, `exp` and `nonce` are what it expects (OpenID Connect Core §3.1.3.7).

| Claim | Says | app1 checks |
|---|---|---|
| `iss` | who issued it: the realm's issuer name | equals the issuer in discovery |
| `aud`, `azp` | who it is for | contains `app1` |
| `exp`, `iat` | expires at, issued at (seconds since 1970) | not expired |
| `nonce` | the value from the request | equals the one it sent |
| `sub` | a stable identifier for the person in this realm | |
| `groups`, `preferred_username`, `email` | facts about the person, from the scopes | |

```show
title: "bob's ID token, claim by claim"
text: "Step through the claims app1 checks, then the ones it uses."
simplifies: "The ID token is trimmed to the claims in the table; the access token that follows it on the page is left out."
scene:
  type: terminal
  host: "ws1"
  prompt: "$"
  from: "sso-web-oidc-login: pyite-sso-walk --claims as bob on ws1"
simulate:
  - caption: "After signing bob in, the walk opens app1's info page, which shows the ID token's claims."
    run:
      cmd: "pyite-sso-walk --user bob --password Bob-2026 --claims http://sso-web--app1--80…/whoami"
      out: |
         "id_token": {
          "exp": 1798094213,
          "iat": 1798093913,
          "iss": "http://sso-web--idp--8080.localhost:8081/realms/harbor",
          "aud": "app1",
          "sub": "0c34130b-8797-4b7d-9805-87ea70c7682a",
          "azp": "app1",
          "nonce": "Gwn3fK1coY7vEp1NqsMdKG68nHJBwOMBrYd42j8dkNw",
          "groups": [
           "ops"
          ],
          "preferred_username": "bob",
      hl: {"\"iss\": \"http://sso-web--idp--8080.localhost:8081/realms/harbor\"": info, "\"aud\": \"app1\"": info}
  - caption: "exp minus iat is 300: the token is good for five minutes after it was issued."
    run:
      hl: {"\"exp\": 1798094213": warn, "\"iat\": 1798093913": warn}
  - caption: "The groups claim comes from the groups scope you made a default of app1 in Task 1."
    run:
      hl: {"\"ops\"": ok}
  - caption: "Outcome: app1 knows who bob is and which group he is in, from a statement Keycloak signed."
```

**Predict.** Bob is in the group `ops`. Will the claim say `ops` or `/ops`, the group's path in Keycloak?

**Task 3.** On `ws1`, sign bob in and print the claims:

```bash on:ws1
pyite-sso-walk --user bob --password Bob-2026 --claims http://sso-web--app1--80.localhost:8081/whoami
```

- `--claims` opens `app1`'s `/redirect_uri?info=json` page after the sign-in, with the same cookies, and
  prints it. In the browser, open the same address on `app1`'s page while signed in.

Then write bob's `sub` into an answer file, as the check reads it. Copy it from your own walk: Keycloak
gave bob this identifier when his account was made in this lab's realm, so it can differ from the one in
the card.

```bash on:ws1
mkdir -p /root/answers
echo '<the sub claim of bob'"'"'s ID token>' > /root/answers/bob-sub
```

- The check asks Keycloak which identifier it holds for bob and compares the two.

### What happened

The claims in the card are bob's. `sub` is the one claim an app should key its own records on: a user
name can change, and `sub` is unique and never reassigned within the issuer (OpenID Connect Core §2).

The groups claim holds the short name `ops`, because the realm's
groups mapper is set to leave out the full path. The `typ` claim is `ID`, and `at_hash` ties the ID
token to the access token Keycloak issued with it (OpenID Connect Core §3.1.3.6).

That access token,
further down the page, has `aud` `account`, not `app1`: it is meant for an Application Programming Interface (API), not for `app1`. The
next lab, `sso-web-tokens`, gives it a proper audience.

```quiz
question: "A colleague decodes a JWT on a website and sees iss = Keycloak's realm. Is the token genuine?"
choices:
  - text: "Not known yet: only a signature check with the realm's key shows that"
    correct: true
    why: "Anyone can write a payload with any iss; the signature proves who wrote it (OpenID Connect Core §3.1.3.7)."
  - text: "Yes, the iss claim proves it"
    why: "A claim is just text in the payload until the signature is checked."
  - text: "Yes, if exp is in the future"
    why: "A forged token can carry any exp; expiry is checked only after the signature."
```

## Part 4 — One character off: the redirect URI

### The idea

If Keycloak accepted "something like" the registered URI, a request that names a lookalike address
would get the code sent there. So the match is exact: string by string, no prefix match (RFC 9700 §2.1).
The **Runs** tab makes one authorization request for `app1` from `ws1` and prints Keycloak's answer.
Its lever picks the `redirect_uri` the request names.

```show
title: "Three redirect URIs for app1"
text: "Step through the lever's three choices and Keycloak's answer to each."
simplifies: "Only the status and which page came back are shown."
scene:
  type: table
  from: "sso-web-oidc-login: the Runs tab's lever redirect, curl on ws1 to Keycloak"
tables:
  "authorization request for app1":
    columns: [redirect_uri, HTTP status, page]
    rows: []
simulate:
  - caption: "The registered URI: Keycloak shows the sign-in form."
    tables: {"authorization request for app1": {set: [["…localhost:8081/redirect_uri", "200", "sign-in form"]]}}
    mark: {"authorization request for app1": {"…localhost:8081/redirect_uri": ok}}
  - caption: "One extra slash at the end: not the registered string, so Keycloak refuses the request."
    tables: {"authorization request for app1": {set: [["…localhost:8081/redirect_uri/", "400", "error page"]]}}
    mark: {"authorization request for app1": {"…localhost:8081/redirect_uri/": bad}}
  - caption: "Another site entirely: refused the same way. No code is ever made."
    tables: {"authorization request for app1": {set: [["http://evil.example/redirect_uri", "400", "error page"]]}}
    mark: {"authorization request for app1": {"http://evil.example/redirect_uri": bad}}
  - caption: "Outcome: Keycloak says no before any sign-in form, and it doesn't redirect to a URI it doesn't trust."
```

**Predict.** Which of the three gets a sign-in form? Does Keycloak send the browser to the wrong address
with an error, or stop at its own page?

**In the Runs tab** (after Task 1): run with the lever at **The registered one** and pin it, set it to
**One extra slash**, run again, then **Another site**, and compare. Each run prints the `redirect_uri`,
the `answer` (the status) and the `page` line.

### What happened

The registered URI gets `200` and the sign-in form. The other two get `400` and Keycloak's own error
page. Keycloak shows the error itself rather than redirecting, since redirecting to an untrusted address
is the very thing it guards against (RFC 6749 §4.1.2.1). The trailing slash shows why wildcards and
"close enough" are dangerous: to a person the two look the same.

```quiz
question: "An admin registers http://sso-web--app1--80.localhost:8081/* to save typing. What risk did they add?"
choices:
  - text: "Keycloak will send codes to any path on app1's origin, including pages that could leak the code"
    correct: true
    why: "RFC 9700 §2.1 asks for exact matching because a wider pattern lets an attacker pick where the code lands."
  - text: "None: the origin is still app1's"
    why: "Any page on the origin that leaks its address, through a referrer or an open redirect, can leak the code."
  - text: "Sign-ins stop working"
    why: "They keep working; that is why loose patterns go unnoticed."
```

## Summary

- You registered app1 with Keycloak as a confidential client with the code flow only, one exact redirect address and PKCE required.
- You put app1 behind Apache's OpenID Connect module, which starts the flow, checks the ID token and keeps its own session; the app never sees a password.
- The browser carries only the request and a one-time code; app1 fetches the tokens itself over the back channel.
- Three guards protect the code: the exact redirect address, the random values in state and nonce, and PKCE's verifier.
- The ID token's payload can be read by anyone, so app1 trusts it only after checking the signature, issuer, audience, expiry and nonce.
- An app should key its own records on the subject, which is never reassigned, and not on a user name that can change.
- One added slash in the redirect address was enough for Keycloak to refuse, and it showed the error on its own page instead of redirecting.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Relying Party (RP) | the app that relies on the identity provider's word | One place to sign in |
| Realm | the set of users, groups and apps Keycloak keeps together; here harbor | One place to sign in |
| ID token | a short signed statement of who signed in, when, and for which app | One place to sign in |
| Claim | one named value in a token's payload | One place to sign in |
| Authorization code | the one-time value the browser carries back, which app1 swaps for tokens | The authorization code flow |
| Back channel | a direct call from app1 to Keycloak, without the browser | The authorization code flow |
| Redirect URI | the registered address, compared character by character, where Keycloak sends the code | Three guards on the code |
| Proof Key for Code Exchange (PKCE) | app1 sends a hash first and the secret value behind it at the end, so a copied code is useless | Three guards on the code |
| Confidential client | an app that runs on a server and can keep a client secret | A confidential client |
| Subject | the claim that identifies a person in this realm for good | Part 3 — What the ID token says |

## Verify

```console
labctl check sso-web-oidc-login
```

## Security lens

- **Loose redirect URIs.** A wildcard or prefix lets an attacker choose where a code goes. Read every
  client's list with `kcadm.sh get clients -r harbor --fields clientId,redirectUris` on `idp`, and keep
  exact URIs only (RFC 9700 §2.1).
- **A leaked client secret.** With `app1-Lab-Secret-2026`, anyone could redeem `app1`'s codes as `app1`.
  `ls -l /etc/apache2/sites-available/app1.conf` on `app1` shows who can read it; keep it readable to the
  web server's administrators only, and regenerate the secret in Keycloak if it leaks.
- **Trusting a decoded token.** An app that reads claims without checking the signature, `iss`, `aud`,
  `exp` and `nonce` accepts forgeries. Let a tested library such as `mod_auth_openidc` do the checks.
- **The info page.** `OIDCInfoHook` serves the session's tokens to the signed-in browser at
  `/redirect_uri?info=json`: the lab turns it on so `pyite-sso-walk --claims` and `--token-out` can read
  them. Anyone who can run script in that browser can then read the access token too. In production leave
  `OIDCInfoHook` out, or list only what the page needs (`iat`, `session`), never `access_token`; check it
  with `grep OIDCInfoHook /etc/apache2/sites-available/app1.conf` on `app1`.
- **No PKCE.** Without it, a code stolen on the front channel can be redeemed. The PKCE setting in Task 1
  makes Keycloak refuse requests that skip it.

## Further consideration

1. `app1` registered `openid profile email` and got `groups` as a default scope. What would you lose, and
   gain, if the `groups` claim were optional and `app1` had to ask for it?
2. Keycloak's session cookies from hop 3 sign alice in to the next app without a password. What should
   happen to them when she leaves her desk, and who decides how long they last?

## Reference

- [OpenID Connect Core 1.0](https://openid.net/specs/openid-connect-core-1_0.html): §1 why OpenID Connect, §1.2 terms, §3.1 the
  code flow, §3.1.2.1 the authentication request (exact redirect URI, nonce), §3.1.3.6 `at_hash`,
  §3.1.3.7 ID token validation
- [OpenID Foundation: The OpenID Foundation Launches the OpenID Connect Standard](https://openid.net/the-openid-foundation-launches-the-openid-connect-standard/)
  (26 February 2014): membership ratified OpenID Connect, built on OAuth 2.0
- [Google Identity: OpenID Connect](https://developers.google.com/identity/openid-connect/openid-connect):
  Google's OAuth 2.0 authentication conforms to the OpenID Connect specification and is OpenID Certified
  (Introduction)
- [Microsoft Learn: OpenID Connect on the Microsoft identity platform](https://learn.microsoft.com/en-us/entra/identity-platform/v2-protocols-oidc):
  OIDC for single sign-on between OAuth-enabled apps (Introduction)
- [OpenID Connect Discovery 1.0](https://openid.net/specs/openid-connect-discovery-1_0.html): the discovery
  document and its fields
- [RFC 6749: OAuth 2.0](https://www.rfc-editor.org/rfc/rfc6749.html): §1.3.1 why a code, §4.1 the authorization code grant,
  §4.1.2 short-lived, single-use codes, §4.1.2.1 no redirect to an invalid URI, §10.6 redirect URI
  manipulation, §10.12 `state`
- [RFC 7636: PKCE](https://www.rfc-editor.org/rfc/rfc7636.html): §4.1–4.6 verifier, S256 challenge, check, §1 the code interception attack on phones
- [RFC 7519: JSON Web Token](https://www.rfc-editor.org/rfc/rfc7519.html): §3 the three parts, §4.1 registered claims
- [RFC 9700: OAuth 2.0 Security Best Current Practice](https://www.rfc-editor.org/rfc/rfc9700.html): §2.1 exact
  redirect URI matching, §2.1.1 PKCE for confidential clients
- [Keycloak Server Administration Guide](https://www.keycloak.org/docs/latest/server_admin/index.html):
  realms, OpenID Connect clients (confidential, flows, redirect URIs, PKCE), client scopes, the Admin CLI
- [mod_auth_openidc wiki](https://github.com/OpenIDC/mod_auth_openidc/wiki) and
  [auth_openidc.conf](https://github.com/OpenIDC/mod_auth_openidc/blob/master/auth_openidc.conf): the
  directives in Task 2
