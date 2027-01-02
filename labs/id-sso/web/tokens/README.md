# Access tokens for the orders API

## Introduction

**What an access token is.** In OAuth 2.0, an **access token** is the credential an app presents to an
application programming interface (API) when it calls it for a person; the authorization server, here
Keycloak, issues it (Request for Comments (RFC) 6749 §1.4). An ID token tells the app who signed in. An access token
tells an API whether a request may go ahead.

**The problem it solves.** `sso-reading-oauth-oidc` told why OAuth exists: an app that acts for a person
should hold a credential of its own, never the person's password (RFC 6749 §1). An API also has to tell
a request it should answer from one it shouldn't, and a token it can check, issued for it, is how it
does.

**Where it came from.** The bearer rules in the Concepts come from RFC 6750, by M. Jones and D. Hardt, published in October 2012
alongside OAuth 2.0 ([RFC 6750](https://www.rfc-editor.org/rfc/rfc6750.html)).

**Where this lab fits.** This is the second lab of the `sso-web` series, after `sso-web-oidc-login`, which
gave app1 its sign-in. Here app1's orders API, `api1`, learns to demand a token, and a nightly job gets a
token with no person behind it. `sso-web-saml` comes next, and `sso-web-logout` comes back to `api1` to
ask what signing out does to a token it already accepted.

## Before you start

- `sso-web-oidc-login`: `app1` is a confidential client of Keycloak's realm `harbor` and signs people in
  with the authorization code flow. This lab starts there. You should know the steps of that flow and what the ID token
  says.

**Lab credentials** (lab-only test values, never real passwords): Keycloak user `alice` / `Alice-2026`.
`kcadm.sh` on `idp` is already signed in as Keycloak's administrator.

> **On Windows.** The browser sign-ins work as on a Mac, through `vm\up.ps1`'s localhost relay, which is on by
> default: this lab's pages always open at their `<lab>--<node>--<port>.localhost:8081` address, the one
> Keycloak and the apps have on file. With the relay off (`-NoLocalhost`) those addresses don't reach the virtual machine (VM),
> so do the sign-ins with `pyite-sso-walk` on `ws1`, which takes the same steps a browser takes and prints
> them.

## Scenario

Harbor keeps its orders behind a small web service, `api1`, and anyone on the office network can read
them: it checks nothing. `app1` wants to show a signed-in person their orders. Today you make `api1`
accept a request only with an access token that Keycloak issued for `api1`, have `app1` pass on the
signed-in person's token, measure how long a token stays good, keep `app1`'s copy fresh with the
refresh token, and give Harbor's nightly job, `batch1`, a token of its own.

| Node | Address | Role today |
|---|---|---|
| `idp` | `10.50.0.10` | Keycloak, realm `harbor`; issues the tokens |
| `app1` | `10.50.0.21` | the intranet app; signs people in and calls `api1` for them |
| `api1` | `10.50.0.23` | the orders Application Programming Interface (API): `GET /orders` answers JavaScript Object Notation (JSON) |
| `ws1` | `10.50.0.31` | a workstation with `pyite-sso-walk` and `curl`; in Part 6 it also plays the nightly job `batch1` |

## Concepts for this lab

### Three tokens, three readers

When alice signs in, Keycloak's token response gives `app1` more than one token. Each is for a different
reader (OAuth 2.0 is Request for Comments (RFC) 6749):

| Token | Who reads it | What for | Source |
|---|---|---|---|
| ID token | `app1` | who signed in, and when | OpenID Connect Core §2 |
| access token | an API, here `api1` | permission to call it for alice | RFC 6749 §1.4 |
| refresh token | Keycloak only | a new access token without signing in again | RFC 6749 §1.5 |

An ID token's audience (`aud`) is `app1`, the client. It answers "who is this?" for `app1` and nobody
else. An access token answers "may this request go ahead?" for an API. Keycloak's access tokens are
JSON Web Tokens (JWT), so `api1` can check one on its own, with no call to Keycloak for each request.

### Bearer tokens

An access token sent in the `Authorization: Bearer <token>` header is a **bearer token**: whoever holds
it can use it, with no further proof (RFC 6750 §1.2, §2.1). It's like a cinema ticket: the usher checks
the ticket, not who bought it. That is why access tokens are short-lived (RFC 6750 §5.3). The analogy
stops at the check itself: `api1` checks the signature, not a printed stub.

The bearer rules were written down with the token type itself. RFC 6750 recommends that token servers issue short-lived bearer
tokens, one hour or less, that clients always send them over Transport Layer Security (TLS), that they are never stored in cookies
that can be sent in the clear, and that tokens carry an audience restriction ([RFC 6750 §5.3](https://www.rfc-editor.org/rfc/rfc6750.html#section-5.3)).

The realm's five-minute tokens and the orders API's audience check below follow those rules.

### What a resource server checks

An API that takes access tokens is a **resource server**. Before it answers, it checks (RFC 9068 §4):

1. **The signature**, with the identity provider's public key. Keycloak publishes its keys as a JSON Web
   Key Set (JWKS) at the realm's `jwks_uri` (RFC 7517 §5). The token's header names the key it was signed
   with in `kid` (RFC 7515 §4.1.4).
2. **The issuer** (`iss`): the realm it trusts.
3. **The audience** (`aud`): the token must name this API. A token for another service is refused.
4. **The expiry** (`exp`): not past.

RFC 9068 §4 also lists decrypting an encrypted token and checking that the header's `typ` is `at+jwt`.

Why check all four? A signature proves only who made a token. RFC 8725, the JSON Web Token best current
practices, names two of the attacks the other checks close: a token meant for one receiver presented at another,
and a token issued for one purpose used for another ([RFC 8725 §2.7, §2.8](https://www.rfc-editor.org/rfc/rfc8725.html#section-2.7)).

When a check fails, the server answers `401 Unauthorized` with a `WWW-Authenticate: Bearer` header that
names the error, such as `invalid_request` or `invalid_token` (RFC 6750 §3, §3.1).

### An audience for the token

By default Keycloak's access token for `app1` has `aud` `account`, Keycloak's own account service (you saw
this at the end of `sso-web-oidc-login`). To name `api1`, Keycloak needs two things: a client `api1`,
so the realm knows that audience, and an **audience mapper** on `app1`'s client, which adds `api1` to the
`aud` claim of the access tokens `app1` gets (Keycloak Server Administration Guide, Audience support).

## Part 1 — An audience for api1

### The idea

`api1` will refuse any token whose `aud` doesn't name it. So before `api1` checks anything, Keycloak must
start putting `api1` in the tokens it gives `app1`. The ID token stays as it is: it is for `app1`.

```show
title: "alice's access token, after the audience mapper"
text: "Step through the access token's claims and see where api1 now appears."
simplifies: "The token is trimmed to the claims api1 checks and the ones the next Parts use."
scene:
  type: terminal
  host: "ws1"
  prompt: "$"
  from: "sso-web-tokens: pyite-sso-walk --claims --token-out as alice on ws1"
simulate:
  - caption: "After Task 1, the walk signs alice in and prints the claims of the access token app1 holds."
    run:
      cmd: "pyite-sso-walk --user alice --password Alice-2026 --claims --token-out /root/tok … | sed …"
      out: |
         "access_token_claims": {
          "exp": 1798094245,
          "iat": 1798093945,
          "iss": "http://sso-web--idp--8080.localhost:8081/realms/harbor",
          "aud": [
           "api1",
           "account"
          ],
          "typ": "Bearer",
          "azp": "app1",
          "scope": "openid profile groups email",
          "preferred_username": "alice",
      hl: {"\"api1\"": ok}
  - caption: "azp says which client the token was issued to: app1. typ Bearer marks an access token."
    run:
      hl: {"\"azp\": \"app1\"": info, "\"typ\": \"Bearer\"": info}
  - caption: "Outcome: the token now names api1 as a reader, next to account. api1 can tell a token meant for it from one that isn't."
```

**Predict.** After the mapper, will bob's ID token for `app1` name `api1` too?

**Task 1.** On `idp`, add `api1` as a client and give `app1`'s access tokens the audience `api1`:

```bash on:idp
kcadm.sh create clients -r harbor -s clientId=api1 -s 'name=api1 (orders API)' -s protocol=openid-connect \
  -s publicClient=false -s standardFlowEnabled=false -s implicitFlowEnabled=false \
  -s directAccessGrantsEnabled=false -s serviceAccountsEnabled=false
aid=$(kcadm.sh get clients -r harbor -q clientId=app1 --fields id --format csv --noquotes)
kcadm.sh create "clients/$aid/protocol-mappers/models" -r harbor -s 'name=api1 audience' \
  -s protocol=openid-connect -s protocolMapper=oidc-audience-mapper \
  -s 'config."included.client.audience"=api1' \
  -s 'config."access.token.claim"=true' -s 'config."id.token.claim"=false'
```

- The `api1` client has every flow off: nobody signs in to `api1`. It exists so that Keycloak knows the
  audience.
- `-q clientId=app1 --fields id --format csv --noquotes` prints only `app1`'s internal id, bare, for the
  next line.
- `protocol-mappers/models` under `app1`'s client adds a mapper. `oidc-audience-mapper` is Keycloak's
  audience mapper; `included.client.audience` names the client to add; `access.token.claim=true` puts it
  in access tokens and `id.token.claim=false` keeps it out of ID tokens.

On `ws1`, sign alice in, keep her access token in `/root/tok`, and print its claims:

```bash on:ws1
pyite-sso-walk --user alice --password Alice-2026 --claims --token-out /root/tok http://sso-web--app1--80.localhost:8081/whoami | sed -n '/access_token_claims/,$p'
```

- `--token-out /root/tok` writes the access token `app1` holds for alice to a file, to call `api1` with
  later. `sed -n '/access_token_claims/,$p'` prints from the access token's claims to the end.

### What happened

The card shows the result: `aud` is now a list, `api1` and `account`. The mapper changed only the access
token, as `id.token.claim=false` said. The `scope` claim lists `groups` too, the default scope from the
last lab.

Keycloak builds every new token from the client's settings when it issues it, so the change
showed up at the next sign-in.

```quiz
question: "Why was a client api1 needed at all, when nobody signs in to it?"
choices:
  - text: "The audience mapper names a client of the realm; the client is how Keycloak knows the audience api1"
    correct: true
    why: "included.client.audience picks a client by its client ID; with no such client there is nothing to add."
  - text: "api1 needs a client secret to check tokens"
    why: "api1 checks tokens with Keycloak's public keys; it holds no secret."
  - text: "So that alice can sign in to api1 directly"
    why: "Every flow on api1's client is off; it signs nobody in."
```

## Part 2 — api1 checks every token

### The idea

`mod_auth_openidc` can also make Apache a resource server, with `AuthType oauth20`. It reads the bearer
token from the request, checks its signature with a key from the realm's JWKS, checks its expiry, and then
Apache's `Require claim` lines check the claims (mod_auth_openidc wiki, OAuth 2.0 Resource Server and
Authorization).

```show
title: "Three requests to api1"
text: "Step through a request with no token, one with a made-up token, and one with alice's."
simplifies: "Response bodies are left out. The key fetch is drawn once; how often api1 repeats it isn't shown."
scene:
  type: ladder
  from: "sso-web-tokens: curl -i on ws1 to api1/orders; JWKS from idp"
  parties: [{ws1: "ws1 (curl)"}, {api1: "api1"}, {kc: "Keycloak (idp)"}]
simulate:
  - caption: "No token: api1 has nothing to check and answers 401, naming the error invalid_request."
    send: [{from: ws1, to: api1, label: "GET /orders"},
           {from: api1, to: ws1, label: "401 Bearer invalid_request", color: "#c92a2a",
            pdu: {proto: HTTP 401, WWW-Authenticate: "Bearer error=\"invalid_request\"", description: "No bearer token found…"}}]
  - caption: "A string that isn't a signed token: 401 with invalid_token."
    send: [{from: ws1, to: api1, label: "GET /orders, Bearer not-a-token"},
           {from: api1, to: ws1, label: "401 Bearer invalid_token", color: "#c92a2a",
            pdu: {proto: HTTP 401, WWW-Authenticate: "Bearer error=\"invalid_token\"", description: "JWT token could not be val…"}}]
  - caption: "alice's token: api1 gets the realm's public keys from the JWKS address and checks the signature."
    send: [{from: ws1, to: api1, label: "GET /orders, Bearer eyJ…"},
           {from: api1, to: kc, label: "GET …/openid-connect/certs"}, {from: kc, to: api1, label: "JWKS: sig key RS256, enc key"}]
  - caption: "Signature, expiry, aud api1 and the issuer all pass: 200 with the orders."
    send: [{from: api1, to: ws1, label: "200 {\"orders\": …}", color: "#2b8a3e"}]
    mark: {api1: "aud api1, iss ok"}
  - caption: "Outcome: api1 answers only to a token Keycloak signed, for api1, still in date."
```

**Predict.** `api1` gets a token that Keycloak signed correctly, but with `aud` `account` only. Which of
the four checks stops it?

**Task 2.** On `api1`, protect `/orders`, turn the module on, and restart Apache:

```bash on:api1
cat > /etc/apache2/sites-available/api1.conf <<'CONF'
<VirtualHost *:80>
  DocumentRoot /var/www/api1
  OIDCOAuthVerifyJwksUri http://idp:8080/realms/harbor/protocol/openid-connect/certs
  OIDCOAuthRemoteUserClaim preferred_username
  OIDCCryptoPassphrase api1-Lab-Cookie-Key-2026
  <Files orders>
    ForceType application/json
  </Files>
  <Location /orders>
    AuthType oauth20
    <RequireAll>
      Require claim aud:api1
      Require claim iss:http://sso-web--idp--8080.localhost:8081/realms/harbor
    </RequireAll>
  </Location>
</VirtualHost>
CONF
a2enmod -q auth_openidc
systemctl restart apache2
```

- `OIDCOAuthVerifyJwksUri`: where to get the keys that check token signatures, the realm's `jwks_uri`
  from discovery, reached inside the lab.
- `OIDCOAuthRemoteUserClaim preferred_username` sets `REMOTE_USER` from the token, for Apache's log.
- `OIDCCryptoPassphrase`: the key the module encrypts its cookies and cache with (a lab value).
- `AuthType oauth20` on `/orders`: a request needs a valid bearer token. `<RequireAll>` needs both claim
  checks to pass: `aud` must contain `api1`, and `iss` must be the realm's issuer, the browser address you
  read in the last lab.

On `ws1`, call `api1` with no token, with a made-up one, and with alice's token from Task 1:

```bash on:ws1
curl -s -i http://api1/orders | head -5
curl -s -i -H 'Authorization: Bearer not-a-token' http://api1/orders | head -5
curl -s -i -H "Authorization: Bearer $(cat /root/tok)" http://api1/orders
```

- `-i` prints the response headers; `-H` adds a request header. If more than 5 minutes have passed since
  Task 1, alice's token has expired: run Task 1's `pyite-sso-walk` line again first.

Last, list the realm's keys, the ones `api1` checks with:

```bash on:ws1
curl -s http://idp:8080/realms/harbor/protocol/openid-connect/certs | jq '.keys[] | {kid, kty, alg, use}'
```

### What happened

The three answers, one after the other, each trimmed to its status line and the headers that matter here:

```text
HTTP/1.1 401 Unauthorized
…
WWW-Authenticate: Bearer error="invalid_request", error_description="No bearer token found in the request"
…

HTTP/1.1 401 Unauthorized
…
WWW-Authenticate: Bearer error="invalid_token", error_description="JWT token could not be validated"
…

HTTP/1.1 200 OK
…
Content-Type: application/json

{"orders": [{"id": 1, "item": "mooring lines", "qty": 4}, {"id": 2, "item": "fenders", "qty": 6}]}
```

Each refusal says why in the `WWW-Authenticate` header, so a client can tell "send a token" from "your
token is bad". RFC 6750 §3.1 suggests leaving out the error code when a request carries no
authentication at all; `mod_auth_openidc` sends `invalid_request` anyway. The keys:

```text
{
  "kid": "N8I6A7SJhvs-LHtUuFPagRUiD0CjFK5u3tz3VQX4q14",
  "kty": "RSA",
  "alg": "RSA-OAEP",
  "use": "enc"
}
{
  "kid": "CCaNkFbiBk9LMZaGs86L5w6z4T3xDcNrh0kGPKtwUzQ",
  "kty": "RSA",
  "alg": "RS256",
  "use": "sig"
}
```

Two Rivest-Shamir-Adleman (RSA) keys: one for encryption (`use` `enc`) and one for signatures (`use`
`sig`, algorithm `RS256`). `api1` picks the key whose `kid` matches the one in the token's header.

The
check also tries a real Keycloak token issued to another client, with no `api1` in its `aud`: `api1`
refuses it, because the signature alone proves only who issued a token, not whom it is for.

```quiz
question: "A token signed by Keycloak, in date, with aud = account reaches api1. What happens?"
choices:
  - text: "Refused: Require claim aud:api1 fails"
    correct: true
    why: "The signature and expiry pass, but the RequireAll needs aud to contain api1 (RFC 9068 §4)."
  - text: "Accepted: Keycloak signed it"
    why: "Every token from the realm has a good signature; the audience is what says it is for api1."
  - text: "Refused as invalid_token: the signature is wrong"
    why: "The signature is Keycloak's and checks out; only the claim check fails."
```

## Part 3 — app1 calls api1 for alice

### The idea

`app1` already holds alice's access token: `mod_auth_openidc` keeps it in her session and hands it to
the site as the variable `OIDC_access_token` (mod_auth_openidc wiki). So `app1` can forward a request for
`/orders` to `api1` and add the header `Authorization: Bearer <alice's token>`. `api1` then serves alice,
not `app1`.

```show
title: "alice opens /orders on app1"
text: "Step through the request as it passes from the browser to app1 to api1 and back."
simplifies: "alice's sign-in (the previous lab's ladder) is drawn as one step."
scene:
  type: ladder
  from: "sso-web-tokens: pyite-sso-walk --show as alice on ws1, app1.conf /orders"
  parties: [{browser: "browser (ws1)"}, {app1: "app1"}, {api1: "api1"}]
simulate:
  - caption: "alice signs in to app1 as in the last lab; app1's session now holds her access token."
    send: [{from: browser, to: app1, label: "sign-in (5 hops)"}]
    mark: {app1: "holds alice's token"}
  - caption: "She opens /orders. app1 forwards the request and adds her token as a bearer token."
    send: [{from: browser, to: app1, label: "GET /orders + session cookie"},
           {from: app1, to: api1, label: "GET /orders, Bearer <alice's token>"}]
  - caption: "api1 checks the token as in Part 2 and answers with the orders; app1 passes them on."
    send: [{from: api1, to: app1, label: "200 {\"orders\": …}", color: "#2b8a3e"}, {from: app1, to: browser, label: "200 {\"orders\": …}"}]
  - caption: "Outcome: api1 never saw alice's password or app1's secret, only a token that says alice, for api1."
```

**Predict.** Could `app1` send alice's ID token to `api1` instead? What would `api1` say?

**Task 3.** On `app1`, add a `/orders` that passes the request to `api1` with alice's token. The site is
the one from the last lab, with the last `<Location>` added:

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
  <Location /orders>
    ProxyPass http://api1/orders
    RequestHeader set Authorization "Bearer %{OIDC_access_token}e"
  </Location>
</VirtualHost>
CONF
a2enmod -q auth_openidc proxy proxy_http headers
systemctl restart apache2
```

- `ProxyPass http://api1/orders` forwards the request to `api1` (Apache's `mod_proxy` and `mod_proxy_http`).
- `RequestHeader set Authorization "Bearer %{OIDC_access_token}e"` (`mod_headers`) sets the header, and
  `%{…}e` reads the variable the module set for this request.
- `/orders` is under `/`, so it still needs a signed-in person first.

**In the browser.** [Open app1](web:app1:80) and add `/orders` to the page address. On `ws1`:

```bash on:ws1
pyite-sso-walk --user alice --password Alice-2026 --show http://sso-web--app1--80.localhost:8081/orders | tail -4
```

- `--show` prints the last page in full.

### What happened

```text
   <- 200 OK (2 ms)  sets mod_auth_openidc_session
final: 200 at http://sso-web--app1--80.localhost:8081/orders: {"orders": [{"id": 1, "item": "mooring lines", "qty": 4}, {"id": 2, "item": "fenders", "qty": 6}]}
--- the page:
{"orders": [{"id": 1, "item": "mooring lines", "qty": 4}, {"id": 2, "item": "fenders", "qty": 6}]}
```

The orders came from `api1`, through `app1`. `api1` decided on its own, from the token. An ID token
would have failed there: its `aud` is `app1`, so `Require claim aud:api1` refuses it. That is the rule
in practice: an ID token is for the client that asked for it, and an API takes access tokens.

```quiz
question: "Why does app1 forward alice's access token rather than its own client secret?"
choices:
  - text: "api1 should act for alice, with what Keycloak allowed for her, not with app1's full power"
    correct: true
    why: "The token says who the request is for and which audience may take it; a shared secret says only that it came from app1."
  - text: "api1 can't check a client secret"
    why: "It could be set up to; the point is whose request it is, not the format."
  - text: "Access tokens are encrypted, secrets aren't"
    why: "Keycloak's access tokens here are signed, not encrypted; anyone holding one can read the claims."
```

## Part 4 — How long a token lives

### The idea

A bearer token keeps working until it expires, for whoever holds it. Keycloak's realm setting Access Token
Lifespan (`accessTokenLifespan`) sets that window. A shorter one limits how long a stolen token is worth
anything.

The cost is more trips to the token endpoint, with the refresh token, for apps that need a fresh
one.

```show
title: "alice's token, at once and after 70 s"
text: "Step through two runs, one per lifetime, and api1's answer to the same token each time."
simplifies: "Only api1's status codes are shown; each run's sign-in is the same as in Part 1."
scene:
  type: table
  from: "sso-web-tokens: the Runs tab, lever lifetime 300 and 60 on idp, curl on ws1 to api1"
tables:
  "api1/orders with one token":
    columns: [lifetime, at once, after 70 s]
    rows: []
simulate:
  - caption: "Keycloak's default, 300 seconds: the token still works 70 seconds later."
    tables: {"api1/orders with one token": {set: [["300 s", "200", "200"]]}}
    mark: {"api1/orders with one token": {"300 s": ok}}
  - caption: "60 seconds: the same calls, but by the second one the token has expired, and api1 says 401."
    tables: {"api1/orders with one token": {set: [["60 s", "200", "401"]]}}
    mark: {"api1/orders with one token": {"60 s": warn}}
  - caption: "Outcome: api1 checked exp on its own, with no call to Keycloak. The lifetime is the whole window."
```

**Predict.** You set the lifetime to 60 seconds. Does a token issued before the change stop working
sooner?

Read the lifetime on `idp`:

```bash on:idp
kcadm.sh get realms/harbor --fields accessTokenLifespan,ssoSessionIdleTimeout,ssoSessionMaxLifespan
```

**In the Runs tab** (after Task 2): each run signs alice in, calls `api1` with her token at once, and
again after 70 seconds. Run at **5 minutes**, pin it, set the lever to **1 minute**, run again and
compare. Set the lever back to **5 minutes** when you are done.

### What happened

```text
{
  "accessTokenLifespan" : 300,
  "ssoSessionIdleTimeout" : 1800,
  "ssoSessionMaxLifespan" : 36000
}
```

`accessTokenLifespan` is 300, and alice's token said the same: `exp` minus `iat` is 300. The session
settings are a different clock: Keycloak's own session for alice lasts 1,800 seconds idle and 36,000 at
most, and it can issue her new access tokens all that time.

In the runs, the 60-second token was refused
after 70 seconds, because `api1` checks `exp` itself. A token already issued keeps the lifetime it was
issued with: the lever changes only new tokens.

```quiz
question: "An access token for api1 leaks into a log file. What limits the damage most directly?"
choices:
  - text: "Its short lifetime: after exp, api1 refuses it"
    correct: true
    why: "A bearer token works for whoever holds it until it expires (RFC 6750 §5.3)."
  - text: "Signing alice out at Keycloak"
    why: "api1 checks the token on its own and never asks Keycloak, so a signed token stays good until exp."
  - text: "Changing api1's audience"
    why: "That would break every good token too; the lifetime is the intended limit."
```

## Part 5 — Keeping app1's token fresh

### The idea

The lever's runs called `api1` with a token alone. `app1` lives with the same clock: it got alice's access
token at sign-in and forwards that same token on every `/orders`. `mod_auth_openidc` keeps its own session
for alice for as long as she keeps using `app1`: it ends after 300 seconds without a request
(`OIDCSessionInactivityTimeout`) or after 8 hours at most (`OIDCSessionMaxDuration`, both defaults in
auth_openidc.conf).

By default it never refreshes the access token
("When not defined no attempt is made to refresh the
access token"; auth_openidc.conf, `OIDCRefreshAccessTokenBeforeExpiry`).

So a person who keeps using `app1` past the token's `exp` gets a 401 from `api1`,
passed on by `app1`, while `app1` itself still says they are signed in.

The cure is the refresh token from the token response (RFC 6749 §1.5, §6): `app1` swaps it at Keycloak's
token endpoint for a new access token, on the back channel, with no page for the person.
`OIDCRefreshAccessTokenBeforeExpiry 30` makes `mod_auth_openidc` do that on any request that arrives with
less than 30 seconds left on the token.

A refresh token is worth more than an access token, since it keeps producing new ones, and RFC 6749
treats it that way.

It goes only to the authorization server, never to an API, and the server MUST keep
the binding between a refresh token and the client it was issued to ([RFC 6749 §10.4](https://www.rfc-editor.org/rfc/rfc6749.html#section-10.4)).

```show
title: "alice keeps working past her token's exp"
text: "Step through two visits to /orders with a 40-second token, without a refresh and with one."
simplifies: "The realm's lifetime was set to 40 seconds for the trial, to keep the waits short; the sign-in is one step."
scene:
  type: ladder
  from: "sso-web-tokens: pyite-sso-walk --jar on ws1, api1's error log, OIDCRefreshAccessTokenBeforeExpiry"
  parties: [{ws1: "ws1 (alice)"}, {app1: "app1"}, {kc: "Keycloak"}, {api1: "api1"}]
simulate:
  - caption: "alice signs in; app1 holds an access token with 39 seconds left, and its own session."
    send: [{from: ws1, to: app1, label: "sign-in, then GET /orders: 200"}]
    mark: {app1: "token: 39 s left"}
  - caption: "45 seconds later, no refresh: app1 forwards the expired token, api1 refuses it, and app1 passes the 401 on."
    send: [{from: ws1, to: app1, label: "GET /orders (same session)"}, {from: app1, to: api1, label: "Bearer <expired token>"},
           {from: api1, to: app1, label: "401: JWT expired 5 seconds ago", color: "#c92a2a"}, {from: app1, to: ws1, label: "401 Unauthorized", color: "#c92a2a"}]
  - caption: "With OIDCRefreshAccessTokenBeforeExpiry 30: 15 seconds in, under 30 seconds are left, so app1 first swaps its refresh token for a new access token."
    send: [{from: ws1, to: app1, label: "GET /orders"}, {from: app1, to: kc, label: "POST token: grant_type=refresh_token"},
           {from: kc, to: app1, label: "new access token (39 s)"}]
    mark: {app1: "token: renewed"}
  - caption: "Then it forwards the new token: 200 with the orders, and the token on app1's info page is a different one."
    send: [{from: app1, to: api1, label: "Bearer <new token>"}, {from: api1, to: app1, label: "200", color: "#2b8a3e"}, {from: app1, to: ws1, label: "200 orders", color: "#2b8a3e"}]
  - caption: "Outcome: the access token stays short-lived, and the person never sees it expire."
```

**Predict.** With the refresh on, does `api1` ever see a token older than 300 seconds?

**Task 4.** On `app1`, make `mod_auth_openidc` refresh the access token when less than 30 seconds are
left on it. Add one line next to the other `OIDC` lines, and restart Apache:

```bash on:app1
sed -i 's#^  OIDCInfoHook#  OIDCRefreshAccessTokenBeforeExpiry 30\n  OIDCInfoHook#' /etc/apache2/sites-available/app1.conf
grep -n OIDCRefresh /etc/apache2/sites-available/app1.conf
systemctl restart apache2
```

- `OIDCRefreshAccessTokenBeforeExpiry <seconds>`: the least time-to-live the stored access token may have
  when a request comes in; below it, the module refreshes the token first. It needs the refresh token and
  the `expires_in` from Keycloak's token response, which Keycloak sends for the code flow.
- The `sed` puts the line before `OIDCInfoHook`, inside the `<VirtualHost>`.

See it work, with the lever set to **1 minute** (the Runs tab): sign alice in keeping cookies, wait until
less than 30 seconds are left, and open `/orders` again with the same cookies:

```bash on:ws1
rm -f /root/r.json
pyite-sso-walk --user alice --password Alice-2026 --jar /root/r.json --token-out /root/t1 http://sso-web--app1--80.localhost:8081/orders | tail -1
sleep 40
pyite-sso-walk --jar /root/r.json --token-out /root/t2 http://sso-web--app1--80.localhost:8081/orders | tail -2
cmp -s /root/t1 /root/t2 && echo "same token" || echo "a new token"
```

- `--jar /root/r.json` keeps the cookies between the two walks, as one browser does, so the second walk
  uses alice's session at `app1` and signs nobody in. `cmp -s` compares the two token files quietly.

Set the lever back to **5 minutes** afterwards.

### What happened

The trial for this lab ran it with a 40-second token, first without the line. The second visit, 45
seconds later, got `app1`'s 401, and `api1`'s error log said why:

```text
[auth_openidc:error] … oidc_proto_validate_exp: "exp" validation failure (1798232524): JWT expired 5 seconds ago
```

With the line, 15 seconds in:

```text
access token written to /root/t1: aud ['api1', 'account'], expires in 38 s
…
final: 200 at http://sso-web--app1--80.localhost:8081/orders: {"orders": [{"id": 1, "item": "mooring lines", "qty": 4}, {"id": 2, "item": "fenders", "qty": 6}]}
…
access token written to /root/t2: aud ['api1', 'account'], expires in 39 s
CHANGED
```

The second token had 39 seconds left again: `app1` got a new one before forwarding the request. The
check does the same with a 40-second token that it sets for its own run and then puts back.

```quiz
question: "app1 refreshes alice's token. Who could the refresh token be used by, if it leaked from app1?"
choices:
  - text: "Only by app1: Keycloak takes it at the token endpoint only with app1's client secret"
    correct: true
    why: "A refresh token is bound to the client it was issued to, and a confidential client authenticates when it uses one (RFC 6749 §6)."
  - text: "By api1, to call itself"
    why: "api1 never sees the refresh token; it is for the token endpoint only."
  - text: "By anyone, like a bearer token"
    why: "That is the access token. Keycloak checks the client on every refresh."
```

## Part 6 — A job with no person: client credentials

### The idea

Not every caller of `api1` is a person. Harbor's nightly job `batch1` reads the orders at 2 a.m., with
nobody to sign in. OAuth 2.0 has a grant for that: **client credentials** (RFC 6749 §4.4). The client
authenticates as itself at the token endpoint and gets an access token for itself, with no browser and no
user.

In Keycloak, a client with **service accounts** turned on can do this; its tokens are issued to a
service-account user named `service-account-<client>` (Keycloak Server Administration Guide, service
accounts). There is no refresh token: the job just asks again (RFC 6749 §4.4.3: a refresh token
"SHOULD NOT be included").

```show
title: "batch1 gets its own token"
text: "Step through the token request, the token, and api1's answer."
simplifies: "The token is trimmed to the claims that tell it from a person's."
scene:
  type: ladder
  from: "sso-web-tokens: curl on ws1, the client credentials grant for batch1, api1/orders"
  parties: [{job: "ws1 (batch1)"}, {kc: "Keycloak"}, {api1: "api1"}]
simulate:
  - caption: "batch1 sends its own ID and secret to the token endpoint, with grant_type=client_credentials. No person, no browser."
    send: [{from: job, to: kc, label: "POST token: client_credentials"}]
  - caption: "Keycloak answers with an access token for 300 s and no refresh token (refresh_expires_in 0)."
    send: [{from: kc, to: job, label: "access token, expires_in 300",
            pdu: {proto: JWT access token, azp: batch1, aud: "api1, account", username: service-account-batch1}}]
  - caption: "batch1 calls api1 with it. aud names api1 and iss is the realm: api1 answers with the orders."
    send: [{from: job, to: api1, label: "GET /orders, Bearer <batch1's token>"}, {from: api1, to: job, label: "200 orders", color: "#2b8a3e"}]
  - caption: "A wrong secret gets no token at all: unauthorized_client."
    send: [{from: job, to: kc, label: "POST token: batch1 + wrong secret"}, {from: kc, to: job, label: "401 unauthorized_client", color: "#c92a2a"}]
  - caption: "Outcome: the job has an identity of its own, which Keycloak can disable or rotate without touching any person's account."
```

**Predict.** `api1` takes both alice's token and `batch1`'s. Which claim tells `api1` that no person is
behind `batch1`'s?

**Task 5.** On `idp`, create `batch1` with a service account and no sign-in flows, and give its tokens the
audience `api1`:

```bash on:idp
kcadm.sh create clients -r harbor -s clientId=batch1 -s 'name=batch1 (nightly job)' -s protocol=openid-connect \
  -s publicClient=false -s secret=batch1-Lab-Secret-2026 -s serviceAccountsEnabled=true \
  -s standardFlowEnabled=false -s implicitFlowEnabled=false -s directAccessGrantsEnabled=false
bid=$(kcadm.sh get clients -r harbor -q clientId=batch1 --fields id --format csv --noquotes)
kcadm.sh create "clients/$bid/protocol-mappers/models" -r harbor -s 'name=api1 audience' -s protocol=openid-connect \
  -s protocolMapper=oidc-audience-mapper -s 'config."included.client.audience"=api1' \
  -s 'config."access.token.claim"=true' -s 'config."id.token.claim"=false'
```

- `serviceAccountsEnabled=true` turns on the client credentials grant for this client; every flow that
  signs a person in stays off.
- `secret=batch1-Lab-Secret-2026` is a lab-only value; Keycloak makes a random one when you leave it out.
- The mapper is Task 1's, on `batch1` this time.

On `ws1`, get `batch1`'s token, read its claims, call `api1` with it, and try a wrong secret:

```bash on:ws1
curl -s -u batch1:batch1-Lab-Secret-2026 -d grant_type=client_credentials -H 'Host: sso-web--idp--8080.localhost:8081' http://idp:8080/realms/harbor/protocol/openid-connect/token > /root/bt.json
jq 'del(.access_token)' /root/bt.json
jq -r .access_token /root/bt.json | cut -d. -f2 | tr '_-' '/+' | base64 -d 2>/dev/null | jq '{aud, azp, typ, preferred_username, client_id, scope}'
curl -s -H "Authorization: Bearer $(jq -r .access_token /root/bt.json)" http://api1/orders
curl -s -u batch1:wrong-secret -d grant_type=client_credentials http://idp:8080/realms/harbor/protocol/openid-connect/token; echo
```

- `-u batch1:<secret>` sends the client's ID and secret in an `Authorization: Basic` header, the way RFC
  6749 §2.3.1 prefers. `-H 'Host: …'` makes Keycloak name the token's issuer by its page address, the one
  `api1` checks, as a browser sign-in does.
- `cut -d. -f2` takes the token's middle part, the claims; `tr '_-' '/+'` turns base64url into base64 for
  `base64 -d`. Decoding is not checking.

### What happened

In a capture run, the token response (with the token itself left out), the claims, `api1`'s answer and
the wrong secret:

```text
{
  "expires_in": 300,
  "refresh_expires_in": 0,
  "token_type": "Bearer",
  "not-before-policy": 0,
  "scope": "profile email"
}
{
  "aud": [
    "api1",
    "account"
  ],
  "azp": "batch1",
  "typ": "Bearer",
  "preferred_username": "service-account-batch1",
  "client_id": "batch1",
  "scope": "profile email"
}
{"orders": [{"id": 1, "item": "mooring lines", "qty": 4}, {"id": 2, "item": "fenders", "qty": 6}]}
{"error":"unauthorized_client","error_description":"Invalid client or Invalid client credentials"}
```

The token response has `refresh_expires_in` 0 and no refresh token, and `scope` holds only Keycloak's
default scopes, since no person consented to anything.

The claims say who is calling: `azp` and
`client_id` are `batch1`, and `preferred_username` is `service-account-batch1`, Keycloak's user for the
client's service account, so `api1`'s `REMOTE_USER` is that name. `api1` let it in on the same rules as
alice's token: `aud` names `api1`, and `iss` is the realm.

```quiz
question: "Why should batch1 have a client of its own, rather than signing in as a person with the password grant?"
choices:
  - text: "So it has its own identity and secret, which can be rotated or disabled without touching a person, and no password grant is needed"
    correct: true
    why: "Client credentials is the grant for a client acting on its own behalf (RFC 6749 §4.4); RFC 9700 §2.4 says the password grant must not be used."
  - text: "Because client credentials tokens never expire"
    why: "batch1's token lasts 300 s, like any other; the job asks for a new one."
  - text: "Because api1 refuses people's tokens"
    why: "api1 takes alice's token as well; the point is whose identity the job uses."
```

## Summary

- Sign-in gives app1 three tokens for three readers: the ID token for app1, the access token for an API, and the refresh token for Keycloak only.
- You gave app1's access tokens the audience api1 with a mapper; without it Keycloak names only its own account service.
- You made api1 check every token itself: the signature with the realm's published key, the issuer, the audience and the expiry.
- A signature proves only who issued a token, so api1 refuses a genuine Keycloak token that was meant for another service.
- app1 passes alice's access token on, so api1 serves alice and not app1; her ID token would fail there, because its audience is app1.
- A bearer token works for whoever holds it until it expires; a shorter lifetime limits the damage of a leak and costs more trips to Keycloak.
- You made app1 refresh its token before it runs out; without that, app1 still says alice is signed in while api1 answers 401.
- You gave the nightly job a client of its own, which gets tokens for a service account with no person and no refresh token.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Access token | permission for an app to call an API for a person | Three tokens, three readers |
| Refresh token | a token only Keycloak reads, swapped for a new access token without signing in again | Three tokens, three readers |
| Bearer token | a token that works for whoever holds it, with no further proof | Bearer tokens |
| Resource server | an API that takes access tokens | What a resource server checks |
| JSON Web Key Set (JWKS) | the public keys Keycloak publishes, which api1 checks signatures with | What a resource server checks |
| Audience | the claim that names the API a token is meant for | What a resource server checks |
| Audience mapper | a rule on a client that adds an API's name to the audience of its access tokens | An audience for the token |
| Access token lifespan | the realm setting for how long a new access token stays good | Part 4 — How long a token lives |
| Client credentials grant | a client authenticates as itself and gets a token for itself, with no browser and no user | Part 6 — A job with no person: client credentials |
| Service account | the user Keycloak keeps for a client that gets tokens for itself | Part 6 — A job with no person: client credentials |

## Verify

```console
labctl check sso-web-tokens
```

## Security lens

- **Tokens for the wrong audience.** Without the `aud` check, any token from the realm, issued to any
  client, would open `api1`. Keep `Require claim aud:api1`; read it with `grep Require
  /etc/apache2/sites-available/api1.conf` on `api1`.
- **Leaked bearer tokens.** A token copied from a log or a proxy works until `exp`. Keep the lifetime
  short, check it with `kcadm.sh get realms/harbor --fields accessTokenLifespan` on `idp`, and never log
  `Authorization` headers.
- **Plain Hypertext Transfer Protocol (HTTP).** In this lab tokens cross the office network unencrypted, so anyone capturing traffic could copy
  one. A real API takes bearer tokens only over Transport Layer Security (TLS) (RFC 6750 §5.3).
- **ID tokens as API keys.** An API that accepts ID tokens trusts a token made for another app. `api1`
  refuses them with its `aud` rule, since an ID token's `aud` is `app1`. RFC 9068 §4 also has a resource
  server check the header's `typ` (`at+jwt`); Keycloak's access tokens here say `JWT` there, so `api1` has
  no `typ` rule.

## Further consideration

1. `api1` checks tokens itself with the realm's public keys. What does it miss compared with asking
   Keycloak about each token (token introspection, RFC 7662), and what does that cost?
2. `batch1`'s secret sits in a job's configuration. What would you use instead of a shared secret for a
   job on a server you control (Keycloak's signed JWT client authentication, RFC 7523), and what does it
   change when the secret leaks?

## Reference

- [RFC 6749: OAuth 2.0](https://www.rfc-editor.org/rfc/rfc6749.html): §1 why a credential of its own (Introduction), §1.4 access tokens, §1.5 refresh tokens,
  §10.4 refresh tokens bound to their client
- [RFC 6750: Bearer Token Usage](https://www.rfc-editor.org/rfc/rfc6750.html) (M. Jones and D. Hardt, October 2012): §1.2 bearer token, §2.1 the
  `Authorization` header, §3 and §3.1 `WWW-Authenticate` and its error codes, §5.3 short lifetimes, TLS
- [RFC 9068: JWT Profile for OAuth 2.0 Access Tokens](https://www.rfc-editor.org/rfc/rfc9068.html): §4
  validating an access token (signature, issuer, audience, expiry)
- [RFC 8725: JSON Web Token Best Current Practices](https://www.rfc-editor.org/rfc/rfc8725.html): §2.7
  substitution attacks, §2.8 cross-JWT confusion
- [RFC 7517: JSON Web Key](https://www.rfc-editor.org/rfc/rfc7517.html): §4 `kid`, `use`, `alg`; §5 the key set
- [RFC 7515: JSON Web Signature](https://www.rfc-editor.org/rfc/rfc7515.html): §4.1.4 the `kid` header
- [RFC 7662: Token Introspection](https://www.rfc-editor.org/rfc/rfc7662.html): asking the server about a token
- [OpenID Connect Core 1.0](https://openid.net/specs/openid-connect-core-1_0.html): §2 the ID token and
  its audience
- [Keycloak Server Administration Guide](https://www.keycloak.org/docs/latest/server_admin/index.html):
  audience support and the audience mapper, Access Token Lifespan and session timeouts
- [mod_auth_openidc wiki: OAuth 2.0 Resource Server](https://github.com/OpenIDC/mod_auth_openidc/wiki/OAuth-2.0-Resource-Server)
  and [Authorization](https://github.com/OpenIDC/mod_auth_openidc/wiki/Authorization): `AuthType oauth20`,
  `OIDCOAuthVerifyJwksUri`, `Require claim`
- [auth_openidc.conf](https://github.com/OpenIDC/mod_auth_openidc/blob/master/auth_openidc.conf): the
  `OIDC_access_token` variable, `OIDCCryptoPassphrase`
