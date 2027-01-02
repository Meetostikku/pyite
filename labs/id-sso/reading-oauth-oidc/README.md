# OAuth 2.0 and OpenID Connect

## Introduction

**What OAuth is.** **Open Authorization (OAuth) 2.0** answers one question: how can an app act for a person at another
service, without being given the person's password? Its answer is an **access token**, a pass the person
lets an **authorization server** issue to the app (RFC 6749 §1). OAuth says nothing about who the person
is; the app only gets permission.

**What OpenID Connect adds.** **OpenID Connect (OIDC)** adds that missing answer. It is a thin layer on OAuth 2.0: the same messages,
plus an **ID token** that says who signed in, when, and for which app (OpenID Connect Core §1). With
OIDC, Keycloak is both the authorization server and the identity provider (IdP), and app1 is a relying
party (RP).

**The problem it replaced.** Before OAuth, an app that wanted your data at another service asked for your
password there and kept it. RFC 6749 lists what goes wrong with that. The app has to store the password.
The service has to keep accepting passwords. The app gets all of your access, not just the part it needs.

You can't take one app's access back without changing the password, which cuts off every other app too.
And one leaky app gives away the password itself. OAuth's fix is to give the app a credential of its own,
different from the person's ([RFC 6749 §1](https://www.rfc-editor.org/rfc/rfc6749.html#section-1)).

**Where it came from.** `sso-primer` told the short version: the Security Assertion Markup Language (SAML)
1.0 became a standard of OASIS, the Organization for the Advancement of Structured Information Standards,
in 2002, OAuth 2.0 came out in 2012, and OpenID Connect was ratified in 2014. Here is the longer story of
OAuth and OpenID Connect themselves.

**OAuth 1.0.** OAuth started around November 2006, while Blaine Cook was working on the Twitter OpenID
implementation. He got in touch with Chris Messina, looking for a way to use OpenID together with the Twitter
API, and they met David Recordon, Larry Halff and others at an OpenID meeting. Halff was looking into OpenID for
Ma.gnolia's Dashboard widgets.

After reviewing existing OpenID functionality and other industry practices, they
concluded that there was no open standard for API access delegation. In April 2007 a Google group
was created with a small group of implementers to write a proposal for an open protocol, and the OAuth Core 1.0
final draft was released on October 3, 2007 ([OAuth.net, Introduction](https://oauth.net/about/introduction/)).

The Internet Engineering Task Force (IETF) later published it as the informational RFC 5849 in April 2010; the
RFC says the original authors transferred the specification to the IETF for change control, and that it was
not produced by the IETF's OAuth Working Group ([RFC 5849](https://www.rfc-editor.org/rfc/rfc5849.html)).

**OAuth 2.0.** RFC 6749, edited by D. Hardt, came out in October 2012. It says plainly that it is not
backward compatible with OAuth 1.0 and shares very few implementation details with it, while building on
its deployment experience ([RFC 6749 §1](https://www.rfc-editor.org/rfc/rfc6749.html#section-1)). The work
wasn't smooth.

In a post of July 26, 2012, Eran Hammer wrote that he had resigned as lead author and editor,
withdrawn his name from the specification and left the working group. He blamed a conflict between the web and
enterprise communities, saying the group that remained was largely enterprise and that the result was a
patchwork of compromises ([Hammer, "OAuth 2.0 and the Road to Hell"](https://web.archive.org/web/20130325140509/http://hueniverse.com/2012/07/oauth-2-0-and-the-road-to-hell/)).

**OpenID Connect.** OAuth 2.0 defines no standard way to say who the person is, which is the gap OpenID
Connect fills as "a simple identity layer" on top of it (OpenID Connect Core §1). The OpenID Foundation
announced on 26 February 2014 that its membership had ratified it ([OpenID Foundation](https://openid.net/the-openid-foundation-launches-the-openid-connect-standard/)); its Core
specification names N. Sakimura, J. Bradley, M. Jones, B. de Medeiros and C. Mortimore as authors.

**The later specifications.** RFC 7519, by M. Jones, J. Bradley and N. Sakimura, was published in May 2015;
its authors suggest saying JWT like the English word "jot" ([RFC 7519 §1](https://www.rfc-editor.org/rfc/rfc7519.html#section-1)).
RFC 7636, by N. Sakimura, J. Bradley and N. Agarwal, was published in September 2015
([RFC 7636](https://www.rfc-editor.org/rfc/rfc7636.html)), and RFC 7662, edited by J. Richer, in October 2015
([RFC 7662](https://www.rfc-editor.org/rfc/rfc7662.html)).

RFC 8725 followed in February 2020 ([RFC 8725](https://www.rfc-editor.org/rfc/rfc8725.html)), and RFC 9207, by
K. Meyer zu Selhausen and D. Fett, in March 2022 ([RFC 9207](https://www.rfc-editor.org/rfc/rfc9207.html)). The
back-channel logout specification is by M. Jones and J. Bradley
([Back-Channel Logout 1.0](https://openid.net/specs/openid-connect-backchannel-1_0.html)).

**Where this lesson fits.** This is the second lesson of the single sign-on module, after `sso-primer`, and the
first of its two protocol readings. It follows one sign-in to app1 message by message, then the tokens,
the keys that check them, machine clients with no person, lifetimes and logout. `sso-reading-saml` does
the same for SAML, and the `sso-web` series builds what both describe, starting with
`sso-web-oidc-login` and `sso-web-tokens`.

## Before you start

- `sso-primer`: the identity provider and the apps that rely on it, federation and keys, sessions, and
  the front and back channels. This lesson uses all of them without explaining them again.
- What a web address, a redirect, a request header and a cookie are, and that a signature made with a private
  key is checked with the matching public key.

Every value in this lesson comes from the lab's real runs: alice's and bob's sign-ins to app1, printed by
ws1's scripted browser `pyite-sso-walk`, and the outputs of `curl` and `kcadm.sh` in the `sso-web` labs.
Parts 8 and 9 draw on the same topology: a service-account client, which sso-web-tokens builds in its Part 6, and
an introspection call, which sso-web-logout makes in Task 5 of its Part 5. Long values are cut with "…", as the walk prints them.

## The big picture

The whole sign-in this lesson takes apart, from alice's first request to app1's call to api1:

```mermaid
sequenceDiagram
  participant B as alice's browser
  participant A as app1 (client, RP)
  participant K as Keycloak (authorization server, IdP)
  participant R as api1 (resource server)
  B->>A: GET /whoami
  A->>B: 302 to Keycloak /auth (client_id, scope, state, nonce, PKCE challenge)
  B->>K: GET /auth, then sign in
  K->>B: 302 to app1 /redirect_uri (code, state)
  B->>A: GET /redirect_uri?code=...
  A->>K: POST /token (code, secret, PKCE verifier)
  K->>A: ID token, access token
  A->>R: GET /orders, Authorization: Bearer (access token)
  R->>A: 200 OK
```

## Concepts for this lesson

| Term | What it is |
|---|---|
| **client** | the app asking for tokens; here app1 (RFC 6749 §1.1) |
| **authorization server** | the service that issues tokens; here Keycloak's realm `harbor` |
| **resource server** | an API that accepts access tokens; here api1 |
| **authorization code** | a short-lived, one-time value the browser carries back to the client, to be swapped for tokens (RFC 6749 §4.1) |
| **scope** | the permissions a client asks for, as space-separated words, such as `openid profile email` (RFC 6749 §3.3) |
| **claim** | one statement inside a token, a name and a value, such as `"aud": "app1"` |
| **ID token** | a signed token that tells the client who signed in (OpenID Connect Core §2) |
| **access token** | a token the client shows an API to be let in (RFC 6749 §1.4) |
| **refresh token** | a longer-lived token a client uses to get new access tokens without the person (RFC 6749 §1.5) |
| **client credentials grant** | a client getting a token for itself, with no person, by its own credentials (RFC 6749 §4.4) |
| **service account** | the user Keycloak keeps for a client that gets tokens for itself, such as `service-account-batch1` |
| **token introspection** | a resource server asking the authorization server whether a token is still active (RFC 7662) |
| **sender-constrained token** | a token only the client holding a certain key can use, by DPoP or mutual TLS (RFC 9700 §2.2.1; a fold in Part 9 explains both) |

## Part 1 — Four roles, one sign-in

**The plain idea.** A valet key lets a parking attendant drive your car but not open the trunk. You don't
hand over your own keys, and the attendant can do only what the valet key allows. OAuth is a way to hand
out valet keys for web services.

OAuth names four roles (RFC 6749 §1.1). The **resource owner** is the person whose data it is. The
**client** is the app that wants to act for them. The **authorization server** checks the person and
issues tokens. The **resource server** holds the data and accepts tokens. The lab has all four.

The analogy stops at one point: a valet key doesn't say who you are. OAuth's access token doesn't
either; it is meant for the API, not the app. That gap is why OIDC exists. An app that used an access
token as proof of sign-in would accept any token from the realm, including one issued to a different
app. OIDC's ID token is addressed to the app and says who the person is.

```show
title: "The four OAuth roles in the lab"
text: "Step through each role and the lab node that plays it."
simplifies: "One row per role; Keycloak plays two roles at once, as an OpenID Connect provider does."
scene:
  type: table
  from: "sso-web-tokens, the lab's nodes and their settings"
tables:
  roles:
    columns: [role, in the lab, what it does here]
    rows: []
simulate:
  - caption: "The resource owner: alice, whose orders api1 holds."
    tables: {roles: {set: [[resource owner, alice, "signs in, lets app1 act"]]}}
  - caption: "The client: app1, the intranet, behind Apache's mod_auth_openidc."
    tables: {roles: {set: [[client, app1, "asks for tokens"]]}}
  - caption: "The authorization server: Keycloak, realm harbor. With OIDC it is the identity provider too."
    tables: {roles: {set: [[authorization server, "Keycloak (idp)", "checks alice, issues tokens"]]}}
  - caption: "The resource server: api1, the orders API, which takes an access token on every request."
    tables: {roles: {set: [[resource server, api1, "checks the access token"]]}}
  - caption: "Outcome: app1 gets two tokens from one sign-in, an ID token for itself and an access token for api1."
```

```quiz
question: "Why shouldn't app1 treat an access token as proof that alice signed in to app1?"
choices:
  - text: "An access token is meant for an API, not for app1; it says what may be done, not to whom it was issued as a sign-in"
    correct: true
    why: "The ID token is the one addressed to app1 (aud app1) and made to say who signed in."
  - text: "Access tokens aren't signed"
    why: "Keycloak's access tokens are signed JWTs; the problem is whom they are for, not whether they are genuine."
  - text: "Access tokens never contain the user's name"
    why: "Keycloak's do (preferred_username), which makes the mistake easy to make."
```

```quiz
question: "In the lab, which node plays two OAuth roles at once?"
choices:
  - text: "idp: Keycloak is the authorization server that issues tokens and, with OIDC, the identity provider that says who signed in"
    correct: true
    why: "An OpenID provider is an OAuth authorization server that also issues ID tokens (OpenID Connect Core §1)."
  - text: "app1: it is the client and the resource server"
    why: "app1 asks for tokens and hands the access token on; api1 is the resource server that takes it."
  - text: "api1: it is the resource server and the resource owner"
    why: "The resource owner is a person, alice; api1 only holds her orders and checks tokens."
```

```quiz
question: "alice lets app1 read her orders at api1. Which value does alice never give app1?"
choices:
  - text: "Her password: she types it only into Keycloak's page, and app1 gets a token instead"
    correct: true
    why: "That is OAuth's point (RFC 6749 §1): the client acts with a token the person let the authorization server issue, not with the person's own credentials."
  - text: "Her user name: app1 can't know who she is"
    why: "With OIDC app1 learns it from the ID token; preferred_username is alice."
  - text: "Her consent: OAuth works without the person"
    why: "In the code flow the person is there and signs in; the grant that needs no person is client credentials, for machines (Part 8)."
```

## Part 2 — The authorization code flow, hop by hop

**The plain idea.** The browser goes to the IdP and comes back with a claim ticket, not the goods. The
app then collects the goods itself, at the counter, with its own ID. That is the **authorization code
flow** (RFC 6749 §4.1; OpenID Connect Core §3.1), the one app1 uses.

The card is alice's real sign-in, five page loads from `pyite-sso-walk`, plus the back-channel call
between them that the browser never sees. Each `pdu` table shows the values the step is about.

```show
title: "alice's sign-in to app1, every hop"
text: "Step through the authorization request, the sign-in, the code, the token request and the page."
simplifies: "Addresses are cut to their path, values to the characters the walk prints. Steps 5 and 6 are app1's own call to Keycloak, drawn from the code flow and app1's settings; it doesn't pass through the browser, so the walk can't show it."
scene:
  type: ladder
  from: "sso-web-oidc-login, pyite-sso-walk on ws1, Keycloak 26.8.4, mod_auth_openidc"
  parties: [{browser: "alice's browser"}, {app1: app1}, {idp: Keycloak}]
simulate:
  - caption: "Hop 1. alice opens /whoami. app1 has no session for her, so it answers 302 with the authorization request in the address, and sets a cookie that remembers it."
    send:
      - {from: browser, to: app1, label: "GET /whoami"}
      - {from: app1, to: browser, label: "302 → /auth?response_type=code…", at: 0.8,
         pdu: {proto: OIDC authorization request, response_type: code, client_id: app1, scope: openid profile email,
               redirect_uri: …:8081/redirect_uri, state: Jt8v3D0h…, nonce: Z388leTK…, code_challenge: _heHBl81…,
               challenge_method: S256}, tag: [client_id, response_type]}
  - caption: "Hop 2. The browser follows. Keycloak checks that app1 is a client and that the redirect_uri is registered for it, then shows its sign-in form: 200 OK."
    send:
      - {from: browser, to: idp, label: "GET /auth?…"}
      - {from: idp, to: browser, label: "200 OK: sign-in form", at: 0.8}
  - caption: "Hop 3. alice posts her name and password to Keycloak, at an address the walk prints as …/login-actions/authenticate?session_code=oLz6QNo2…&…&client_data=eyJydSI6…. Keycloak answers 302 to app1's redirect URI with a code, the same state, and its own name as iss."
    send:
      - {from: browser, to: idp, label: "POST /login-actions/authenticate"}
      - {from: idp, to: browser, label: "302 → /redirect_uri?code=…", at: 0.8,
         pdu: {proto: OIDC authorization response, code: 5d628161…, state: Jt8v3D0h…,
               iss: …:8081/realms/harbor, session_state: DqU3Q9Sk…}, new: [code], tag: [code, state]}
    mark: {idp: "session for alice"}
  - caption: "Hop 4 begins. The browser delivers the code to app1, which checks that state matches the request it remembered."
    send:
      - {from: browser, to: app1, label: "GET /redirect_uri?code=…&state=…"}
    mark: {app1: "state matches"}
  - caption: "Back channel. app1 posts the code to the token endpoint at http://idp:8080, with its client secret and the PKCE code_verifier only it knows."
    send:
      - {from: app1, to: idp, label: "POST /token", color: "#1c7ed6",
         pdu: {proto: OAuth token request, grant_type: authorization_code, code: 5d628161…, client: app1 + secret,
               code_verifier: (kept by app1)}, tag: [grant_type]}
  - caption: "Keycloak checks the code, the secret and the verifier, and answers with an ID token and an access token."
    send:
      - {from: idp, to: app1, label: "ID token + access token", color: "#2b8a3e"}
  - caption: "Hop 4 ends: app1 checks the ID token, makes its own session cookie and redirects to /whoami. Hop 5: 200 OK, user: alice."
    send:
      - {from: app1, to: browser, label: "302 → /whoami (session cookie)"}
      - {from: browser, to: app1, label: "GET /whoami", at: 0.8}
      - {from: app1, to: browser, label: "200 OK  user: alice", at: 1.6}
    mark: {app1: "user: alice"}
  - caption: "Outcome: the browser carried a request and a one-time code. The tokens went straight from Keycloak to app1."
```

Notice the `iss` in hop 3. Keycloak names itself in the response, so a client that works with several
authorization servers can tell which one is answering, and refuse a response from the wrong one (RFC
9207).

The gap that RFC closes is in OAuth itself: the authorization response of RFC 6749 says nothing about
which server issued it. RFC 9207 adds the iss parameter so the client is sure which server answered and sends codes and tokens only where
they belong. The client compares it, by simple string comparison, with the issuer it sent the request to
([RFC 9207 §1, §2.4](https://www.rfc-editor.org/rfc/rfc9207.html)).

Why not just put the token in the redirect? An earlier OAuth flow, the **implicit flow**, did exactly
that: `response_type=token` returned the access token in the address. Addresses leak, into history,
logs and the next page's referrer.

The OAuth 2.0 Security Best Current Practice, Request for Comments
(RFC) 9700 §2.1.2, says clients should not use it. Keycloak's app1 client has it off:
`"implicitFlowEnabled" : false`.

**Why the detour through a code.** RFC 6749 gave its own reasons for the extra step. The code lets the
authorization server authenticate the client before handing anything over, and the token goes straight
to the client instead of through the browser, where others, the person included, could see it ([RFC
6749 §1.3.1](https://www.rfc-editor.org/rfc/rfc6749.html#section-1.3.1)).

The implicit flow was the shortcut,
kept for its responsiveness and fewer round trips, with a warning in the same RFC to weigh that against
the risk (§1.3.2). RFC 9700 ended it: tokens in the authorization response can leak and be replayed, and
no standard method exists to bind them to one client (§2.1.2).

The code is kept weak on purpose. It MUST expire shortly after it is issued, with 10 minutes at most
recommended, and the client MUST NOT use it more than once ([RFC 6749 §4.1.2](https://www.rfc-editor.org/rfc/rfc6749.html#section-4.1.2)).
If the server sees a second attempt with the same code, it should try to revoke the tokens already issued
for it (§10.5), since a second attempt suggests the code was compromised.

**A lab aid that breaks the rule on purpose.** The card ends with the tokens held by app1 alone, and in a
real app that is where they stay. The lab's app1 also has `OIDCInfoHook` set, which turns on the page
`/redirect_uri?info=json`. That page hands the session's ID token and access token to whoever holds app1's
session cookie, and the walk's `--claims` and `--token-out` options read them from there.

It exists so you
can look at the tokens. In production leave `OIDCInfoHook` off, or limit it to values the browser may see.

```quiz
question: "app1 talks to two authorization servers. A response arrives at its redirect URI with a code and iss=http://evil.example. What does checking iss buy app1?"
choices:
  - text: "It can refuse the response, because it sent this sign-in to the harbor realm, not to that issuer"
    correct: true
    why: "RFC 9207 adds iss to the authorization response so a client can spot a response from the wrong server (a mix-up) before it sends the code anywhere."
  - text: "Nothing: the state check already proves where the response came from"
    why: "state proves the response belongs to a request made in this browser, not which server produced it."
  - text: "It tells app1 which token endpoint to send the code to"
    why: "The opposite: app1 must use the token endpoint of the server it chose, and refuse a response naming another."
```

```quiz
question: "Which hop is the only one where Keycloak sees alice's password?"
choices:
  - text: "Hop 3, the POST of Keycloak's own sign-in form"
    correct: true
    why: "The form is Keycloak's page on Keycloak's address; app1 only ever sees the code and, later, tokens."
  - text: "Hop 1, when app1 sends the browser away"
    why: "app1 asks for a sign-in; it never had the password to send."
  - text: "The back-channel token request"
    why: "That carries app1's own secret and the code, not alice's password."
```

```quiz
question: "Someone copies the code from hop 3 out of alice's browser history an hour later. What can they do with it?"
choices:
  - text: "Nothing: the code was used once already, is short-lived, and needs app1's secret and PKCE verifier to be swapped"
    correct: true
    why: "A code is one-time and bound to the client; the tokens it bought went to app1 over the back channel."
  - text: "Sign in to app1 as alice by opening the redirect address again"
    why: "app1 would have to swap the code at Keycloak, which refuses a used code; and the state wouldn't match a request app1 remembers."
  - text: "Read alice's ID token, which is in the same address"
    why: "In the code flow the ID token never appears in an address."
```

## Part 3 — Clients, secrets and PKCE

**The plain idea.** At the counter, the app must prove it is the app the code was made for. How it
proves that depends on whether it can keep a secret.

RFC 6749 §2.1 sorts clients into two types. A **confidential client** runs on a server and can keep a
secret, like app1, whose secret is in its Apache settings (`OIDCClientSecret`; the lab's value is a
lab-only test value). A **public client** can't: a single-page app in the browser or a mobile app ships
its code to every user, so anything in it is readable. Keycloak's record for app1 says
`"publicClient" : false`.

**Proof Key for Code Exchange (PKCE)**, RFC 7636, protects the code even without a secret. Before
sending the browser away, the client makes a random value, the **code verifier** (43 to 128 characters). It sends only its hash, the **code challenge**, in the authorization request. With the S256
method, the challenge is the SHA-256 hash of the verifier, written in base64url (an encoding Part 6
explains). At the token endpoint the client sends the verifier itself, and the server checks that it
hashes to the challenge (RFC 7636 §4.1, §4.2, §4.6).

Someone who steals the code doesn't have the verifier, and can't work it out from the challenge, because
a hash can't be run backwards. RFC 7636 §4.2 says a client able to use S256 must use it. Keycloak's
discovery document lists `plain` and `S256`, and app1 asks for S256 (`OIDCPKCEMethod S256`).

**Where PKCE came from.** RFC 7636 was written for apps on phones. Its introduction describes the attack: a malicious app on the same
device registers for the same custom address scheme as the real app, and catches the code on its way
back. A client secret doesn't help there, because secrets shipped inside an app binary can't be
considered confidential ([RFC 7636 §1](https://www.rfc-editor.org/rfc/rfc7636.html#section-1)).

The plain
method, where the challenge is the verifier itself, exists only for compatibility with deployments whose
request path is already protected; it does nothing against someone who reads the request, so new
implementations SHOULD NOT use it, and a client MUST NOT fall back to it after trying S256 (§7.2).

```show
title: "PKCE: the challenge goes first, the verifier last"
text: "Step through where the hash and the secret value travel in alice's sign-in."
simplifies: "The code_challenge value is the one the walk printed; the code_verifier stays inside app1 and appears in no output, so it isn't shown."
scene:
  type: ladder
  from: "sso-web-oidc-login, pyite-sso-walk on ws1, app1's mod_auth_openidc settings"
  parties: [{app1: app1}, {browser: "alice's browser"}, {idp: Keycloak}]
simulate:
  - caption: "app1 makes a random code_verifier and keeps it. It hashes it with SHA-256: the code_challenge."
    mark: {app1: "verifier kept"}
  - caption: "The challenge travels in the front channel, in the authorization request, through the browser."
    send:
      - {from: app1, to: browser, label: "302 with code_challenge"}
      - {from: browser, to: idp, label: "GET /auth (challenge)", at: 0.8,
         pdu: {proto: OIDC authorization request, code_challenge: _heHBl81…, challenge_method: S256}}
    mark: {idp: "keeps challenge"}
  - caption: "Keycloak signs alice in and ties the code it issues to that challenge."
    send:
      - {from: idp, to: browser, label: "302 with code"}
      - {from: browser, to: app1, label: "GET /redirect_uri?code=…", at: 0.8}
  - caption: "The verifier travels once, in the back channel, with the code."
    send:
      - {from: app1, to: idp, label: "POST /token (code + code_verifier)", color: "#1c7ed6"}
  - caption: "Keycloak hashes the verifier. It matches the challenge, so it hands out tokens. A thief with only the code has no verifier, and gets an error."
    send:
      - {from: idp, to: app1, label: "tokens", color: "#2b8a3e"}
    mark: {idp: "hash matches"}
```

RFC 9700 makes this the default (§2.1.1): public clients must use PKCE, confidential ones should too, and
authorization servers must support it. Its other rules for the flow are short. Redirect URIs are compared
by exact string (§2.1), which is why app1's one redirect URI is written out in full.

The **resource owner
password credentials** grant, where the app collects the password itself, must not be used (§2.4).
Keycloak calls that grant "direct access grants", and app1 has it off: `"directAccessGrantsEnabled" :
false`.

RFC 9700 gives its reasons for banning the password grant. It exposes the person's credentials to the
client, which widens the attack surface, and it teaches people to type their password into pages other
than the authorization server's. It also isn't designed to work with two-factor authentication ([RFC 9700
§2.4](https://www.rfc-editor.org/rfc/rfc9700.html#section-2.4)), the kind of second factor the primer's
Part 8 sets at the IdP.

```quiz
question: "A mobile app can't keep a client secret. What stops someone who intercepts its authorization code from swapping it for tokens?"
choices:
  - text: "PKCE: the token endpoint wants the code verifier, which never left the app"
    correct: true
    why: "Only the hash went through the browser; without the verifier the code is useless."
  - text: "The state parameter"
    why: "state protects the app from accepting a response it never asked for; it doesn't stop someone else using a stolen code."
  - text: "Nothing; public clients should use the implicit flow instead"
    why: "RFC 9700 says clients should not use the implicit flow; the code flow with PKCE is the answer."
```

<details class="deeper"><summary>Going deeper: single-page apps, and the backend for frontend</summary>

A **single-page app** is JavaScript that runs in the browser and calls APIs itself. It is a public
client: everything it ships is readable, so it can't hold a client secret. It can still run the code flow
with PKCE in the browser.

The harder question is where the tokens live afterwards. Anything the page's
JavaScript can read, a cross-site scripting bug or a bad third-party script can read too.

RFC 10017, "OAuth 2.0 for Browser-Based Applications" (BCP 212, August 2026), lays out three designs in
decreasing order of security:

| Pattern (RFC 10017) | Who is the OAuth client | Where the tokens are | What the browser holds |
|---|---|---|---|
| **Backend for frontend (BFF)**, §6.1 | a small server of the app's own, a confidential client | on that server, in its session | a session cookie |
| **Token-mediating backend**, §6.2 | the backend gets tokens, then passes the access token to the page | refresh token on the server, access token in the page | an access token |
| **Browser-based OAuth client**, §6.3 | the JavaScript itself, a public client with PKCE | in the page | all tokens |

app1 is the BFF shape already: mod_auth_openidc, the Apache module that signs people in to app1, is a
confidential client on the server, and the browser
gets only `mod_auth_openidc_session`. For a BFF's cookie the RFC says it MUST set `Secure` and `HttpOnly`,
SHOULD set `SameSite=Strict`, and SHOULD use a name prefix such as `__Host-Http-` (§6.1.3.2).

`HttpOnly`
means the page's JavaScript can't read the cookie.

The BFF is not magic. Injected JavaScript in the page can still send requests to the BFF from inside the
user's browser, and they go out with the user's cookie; the RFC calls this proxying requests via the
user's browser (§5.1.4). What the attacker can't do is take the tokens away and use them elsewhere, later,
from another machine.

That is why the RFC still asks the BFF for defenses against cross-site request
forgery (CSRF), §6.1.

</details>

```quiz
question: "A team builds a single-page app and stores its access and refresh tokens in the browser's localStorage. One third-party script on the page is compromised. What can the attacker do that a backend-for-frontend design would have prevented?"
choices:
  - text: "Read the tokens and use them from their own machine until they expire, or longer with the refresh token"
    correct: true
    why: "With a BFF the tokens stay on the server; the browser holds only an HttpOnly cookie that scripts can't read (RFC 10017 §6.1)."
  - text: "Nothing: PKCE protects tokens after they are issued"
    why: "PKCE protects the code on its way to the token endpoint; it does nothing for tokens already stored in the page."
  - text: "Change the tokens' claims"
    why: "A changed token fails its signature check; the danger is using the real tokens, not editing them."
```

## Part 4 — state, nonce and scopes

**The plain idea.** When a reply comes back, the app needs to know it answers *its* question, asked in
*this* browser, and not one an attacker started. Two random values make that check.

**state** (RFC 6749 §10.12) is a random value the client puts in the authorization request and remembers,
in app1's case in the cookie `mod_auth_openidc_state_…`. Keycloak returns it unchanged with the code. A
response whose state doesn't match a pending request is refused, so an attacker can't push their own
code into alice's browser.

In alice's run, hop 1 sent `state=Jt8v3D0h…` and hop 3 brought back
`state=Jt8v3D0h…`.

**nonce** (OpenID Connect Core §3.1.2.1) does the same for the ID token. Keycloak copies it into the token,
inside the signature, and the client checks it matches (§3.1.3.7). That ties the token to this one
request, so an old ID token can't be replayed.

RFC 9700 §2.1 counts nonce or PKCE as protection against
cross-site request forgery (CSRF), and state as the fallback.

**Scopes** say what the client asks for (RFC 6749 §3.3). `openid` is what makes the request an OIDC one;
`profile` and `email` ask for those claims (OpenID Connect Core §5.4). app1 asked for `openid profile
email`, and the access token in `sso-web-tokens` says `"scope": "openid profile groups email"`: Keycloak
added `groups`, a scope set as a default for app1's client.

```show
title: "bob's nonce, sent and returned"
text: "Step through bob's authorization request and the ID token app1 got back."
simplifies: "Only the lines that matter: the walk prints the whole address and the whole token. The page address in the command and the Location header are cut with …, as the walk itself cuts long values."
scene:
  type: terminal
  host: "root@ws1"
  prompt: "$"
  from: "sso-web-oidc-login, pyite-sso-walk on ws1, Keycloak 26.8.4"
simulate:
  - caption: "bob's hop 1: app1's authorization request carries a nonce and a state, both random."
    run:
      cmd: "pyite-sso-walk --user bob --password Bob-2026 --claims http://sso-web--app1--80…/whoami"
      out: |
         1 -> GET http://sso-web--app1--80.localhost:8081/whoami
           <- 302 Found (2 ms)  Location: …/auth?…&client_id=app1&state=UwYlMQD3…&…&nonce=Gwn3fK1c…&…
      hl: {"nonce=Gwn3fK1c…": warn}
  - caption: "After sign-in, the walk prints the ID token's claims. The nonce is back, now inside the signed token."
    run:
      cmd: ""
      out: |
        "id_token": {
          "iss": "http://sso-web--idp--8080.localhost:8081/realms/harbor",
          "aud": "app1",
          "nonce": "Gwn3fK1coY7vEp1NqsMdKG68nHJBwOMBrYd42j8dkNw",
          "preferred_username": "bob",
      hl: {"Gwn3fK1coY7vEp1NqsMdKG68nHJBwOMBrYd42j8dkNw": ok}
  - caption: "Outcome: app1 accepts this ID token only because its nonce is the one app1 made for this sign-in."
    run: {hl: {"\"aud\": \"app1\"": info}}
```

```quiz
question: "app1 gets an ID token that is correctly signed by Keycloak and names app1 as its audience, but its nonce matches no sign-in app1 started. What should app1 do?"
choices:
  - text: "Refuse it: it may be a real token from another sign-in, replayed"
    correct: true
    why: "The nonce ties the token to one request; a good signature only says Keycloak made it at some point."
  - text: "Accept it: the signature and audience are right"
    why: "Then a captured ID token could be replayed into app1 for as long as it is valid."
  - text: "Ask Keycloak for a new nonce"
    why: "The nonce is the client's own value; app1 starts a fresh sign-in instead."
```

```quiz
question: "An attacker signs in to app1 with their own account, stops before hop 4, and tricks alice's browser into opening the attacker's /redirect_uri?code=… link. What stops alice ending up signed in to app1 as the attacker?"
choices:
  - text: "state: alice's browser has no pending request with that state, so app1 refuses the response"
    correct: true
    why: "The state cookie mod_auth_openidc_state_… exists only in the browser that started the request; RFC 6749 §10.12 uses state for exactly this cross-site request forgery."
  - text: "The audience check on the ID token"
    why: "The attacker's ID token really is for app1; the audience is right, the browser is wrong."
  - text: "Keycloak's sign-in form"
    why: "The attacker already passed it with their own account; alice's browser never sees it."
```

```quiz
question: "app1 asked for scope openid profile email, and its access token says scope openid profile groups email. Where did groups come from?"
choices:
  - text: "Keycloak added it: groups is set as a default client scope of app1's client"
    correct: true
    why: "An authorization server may issue a different scope from the one asked for, and say so in the response (RFC 6749 §3.3)."
  - text: "alice asked for it on the sign-in page"
    why: "Keycloak's form asked her for nothing but her name and password."
  - text: "api1 added it when it checked the token"
    why: "A resource server can't change a signed token; it would break the signature."
```

## Part 5 — The discovery document

**The plain idea.** An app shouldn't have six addresses typed into its settings. It needs one: the
realm's address. Everything else it reads from a file the IdP publishes.

That file is the **discovery document**, at `/.well-known/openid-configuration` under the issuer's
address (OpenID Connect Discovery 1.0 §4). app1 has exactly one Keycloak setting for it,
`OIDCProviderMetadataURL http://idp:8080/realms/harbor/.well-known/openid-configuration`.

```show
title: "What Keycloak publishes about the realm"
text: "Step through the discovery document, field by field."
simplifies: "Seven fields were picked with jq (the field list is cut with … in the command line: issuer, the four endpoints, backchannel_logout_supported and code_challenge_methods_supported); the document has many more. Two addresses are cut with …."
scene:
  type: terminal
  host: "root@ws1"
  prompt: "$"
  from: "sso-web-oidc-login, ws1, Keycloak 26.8.4"
simulate:
  - caption: "The document, from inside the lab. issuer is the realm's name: every token's iss claim must equal it exactly."
    run:
      cmd: "curl -s http://idp:8080/realms/harbor/.well-known/openid-configuration | jq '{issuer, …}'"
      out: |
        {
          "issuer": "http://sso-web--idp--8080.localhost:8081/realms/harbor",
          "authorization_endpoint": "http://sso-web--idp--8080.localhost:8081/realms/harbor/…/auth",
          "token_endpoint": "http://idp:8080/realms/harbor/protocol/openid-connect/token",
          "jwks_uri": "http://idp:8080/realms/harbor/protocol/openid-connect/certs",
          "end_session_endpoint": "http://sso-web--idp--8080.localhost:8081/realms/harbor/…/logout",
          "backchannel_logout_supported": true,
          "code_challenge_methods_supported": [
            "plain",
            "S256"
          ]
        }
      hl: {"\"issuer\"": info}
  - caption: "authorization_endpoint: where the browser is sent. It is on the browser's page origin, through PYITE's web proxy: front channel."
    run: {hl: {"\"authorization_endpoint\"": warn}}
  - caption: "token_endpoint and jwks_uri: what app1 calls itself, at Keycloak's lab name http://idp:8080: back channel. Keycloak gives back-channel callers its back-channel address."
    run: {hl: {"\"token_endpoint\"": ok, "\"jwks_uri\"": ok}}
  - caption: "end_session_endpoint, for signing out from an app, and backchannel_logout_supported: Keycloak can tell apps about a logout server to server (Part 9)."
    run: {hl: {"\"end_session_endpoint\"": info, "\"backchannel_logout_supported\": true": info}}
  - caption: "Outcome: the PKCE methods Keycloak supports. app1 picks S256, as RFC 7636 asks of any client that can."
    run: {hl: {"\"S256\"": ok}}
```

One detail matters later. The issuer is the page-origin address, not `http://idp:8080`, even when the
document is fetched at `http://idp:8080`. That is how the lab's Keycloak is set up (a fixed front-end
hostname, with back-channel addresses taken from the request; Keycloak hostname guide). So api1 checks
`iss` against the page-origin address, as its `Require claim iss:` line shows.

```quiz
question: "A token's iss claim is http://idp:8080/realms/harbor, and the discovery document's issuer is http://sso-web--idp--8080.localhost:8081/realms/harbor. Should an app accept it?"
choices:
  - text: "No: iss must equal the issuer exactly, whatever address the app used to reach Keycloak"
    correct: true
    why: "OpenID Connect Core §3.1.3.7 says the issuer must match exactly; an address that merely reaches the same server isn't the same issuer."
  - text: "Yes: both addresses reach the same Keycloak"
    why: "Comparing names loosely is how one realm's tokens end up accepted for another."
  - text: "Yes, if the signature is good"
    why: "A good signature and the right issuer are separate checks; both must pass."
```

```quiz
question: "app1 has one Keycloak setting, OIDCProviderMetadataURL. Keycloak later moves its token endpoint to a new path. What must change on app1?"
choices:
  - text: "Nothing: app1 reads the token endpoint from the discovery document, which Keycloak updates itself"
    correct: true
    why: "That is what discovery is for (OpenID Connect Discovery 1.0 §4): the client learns the endpoints from one well-known address."
  - text: "Its token endpoint setting, by hand"
    why: "app1 has no such setting; it takes token_endpoint from the document."
  - text: "Its redirect URI"
    why: "The redirect URI is app1's own address, registered at Keycloak; Keycloak's paths don't affect it."
```

## Part 6 — ID tokens, access tokens, and what a JWT is

**The plain idea.** Both tokens are sealed envelopes with writing on the outside that anyone can read.
The seal proves who closed the envelope. Reading the writing is not checking the seal.

Both of Keycloak's tokens are **JSON Web Tokens (JWT)** (RFC 7519): three parts in base64url, a header,
the claims and a signature, joined by dots (RFC 7515 §7.1, JSON Web Signature). Base64url is an encoding,
not encryption. Anyone holding a token can decode its claims, which is exactly what the walk's `--claims`
option prints. A JWT's header is a JSON object, so it usually starts with `eyJ`, the base64url of `{"`.

The same pattern shows in the address of alice's hop 3 POST in Part 2's card, `client_data=eyJydSI6…`:
Keycloak's own small JSON value, `{"ru":` in its first characters, encoded the same way.

The header names the signing algorithm (`alg`) and the key ID (`kid`, RFC 7515 §4.1.4). The signature is
over the header and the claims. Change one character and the signature no longer matches.

Why this format? RFC 7519 describes the JWT as a compact claims format meant for space-constrained places such as HTTP Authorization headers and Uniform Resource Identifier (URI) query parameters ([RFC 7519 §1](https://www.rfc-editor.org/rfc/rfc7519.html#section-1)).

The two tokens look alike and do different jobs. The card compares bob's, from one sign-in.

```show
title: "bob's ID token and access token, claim by claim"
text: "Step through the claims that tell the two tokens apart."
simplifies: "Eight claims of each; both tokens have more, such as name and email. The values are from one sign-in, before sso-web-tokens added api1 to the access token's audience."
scene:
  type: table
  from: "sso-web-oidc-login, pyite-sso-walk --claims on ws1 (bob), Keycloak 26.8.4"
tables:
  claims:
    columns: [claim, ID token, access token]
    rows: []
simulate:
  - caption: "typ: Keycloak marks one ID and one Bearer, the kind of token an API takes in an Authorization header (RFC 6750)."
    tables: {claims: {set: [[typ, ID, Bearer]]}}
  - caption: "aud, the audience: the ID token is for app1. The access token is for account, Keycloak's account service; in sso-web-tokens api1 is added."
    tables: {claims: {set: [[aud, app1, account]]}}
    mark: {claims: {aud: warn}}
  - caption: "azp, the authorized party: both were issued to app1, whoever they are meant for."
    tables: {claims: {set: [[azp, app1, app1]]}}
  - caption: "iss and sub: the same realm and the same person, a fixed ID for bob that never changes with his user name."
    tables: {claims: {set: [[iss, "…:8081/realms/harbor", "…:8081/realms/harbor"], [sub, "0c34130b-…", "0c34130b-…"]]}}
  - caption: "nonce is only in the ID token, for app1's replay check. at_hash, a hash of the access token, ties the two together (OIDC Core §3.1.3.6)."
    tables: {claims: {set: [[nonce, "Gwn3fK1c…", "(none)"], [at_hash, "t23B9SaN…", "(none)"]]}}
  - caption: "iat and exp, issued at and expires, in seconds since 1970: 1798093913 and 1798094213. 300 seconds, the realm's accessTokenLifespan."
    tables: {claims: {set: [[exp − iat, 300 s, 300 s]]}}
  - caption: "Outcome: the ID token tells app1 who signed in. The access token is something app1 hands to an API. Each receiver checks that it is the audience."
```

**Decoding isn't checking.** RFC 8725, the JWT best current practices, lists what a receiver must do
before trusting a token. Use only the algorithms it expects, and refuse unsigned tokens. Check the
issuer and the audience (§3.1, §3.2, §3.8, §3.9). The OIDC rules add the expiry and the nonce (OpenID
Connect Core §3.1.3.7).

A program that decodes a JWT and reads its claims without these checks trusts
whatever anyone wrote.

The algorithm rules come from real attacks, which RFC 8725 lists. A token names its own
algorithm in its header, so an attacker can set it to none, and some libraries then accept the token with
no signature check at all.

Or the attacker switches the algorithm from RS256, a Rivest-Shamir-Adleman
(RSA) signature, to a Hash-based Message Authentication Code (HMAC), and a library computes that code
keyed with the RSA public key, which anyone can fetch ([RFC 8725 §2.1](https://www.rfc-editor.org/rfc/rfc8725.html#section-2.1)).

The audience
check answers two more threats in the same list: a token meant for one receiver used at another
(§2.7), and a token issued for one purpose used for another (§2.8).

```quiz
question: 'A developer pastes alice''s access token into a JWT decoder website and sees "groups": ["staff"]. What has that proved?'
choices:
  - text: "Only what the token claims; nothing about whether Keycloak signed it or whether it is still valid"
    correct: true
    why: "Decoding reads the base64url text; trust comes from checking the signature, issuer, audience and expiry."
  - text: "That alice is in staff, because the decoder checked the signature"
    why: "A decoder without Keycloak's key and the expected issuer and audience can't check anything."
  - text: "Nothing, because the claims are encrypted"
    why: "They are encoded, not encrypted; anyone can read them, which is why tokens shouldn't carry secrets."
```

```quiz
question: "bob's ID token and access token have the same sub, 0c34130b-…. Why does Keycloak name him by that and not by bob?"
choices:
  - text: "sub is a fixed ID that never changes, while a user name can be changed or later reused by someone else"
    correct: true
    why: "OpenID Connect Core §2 makes sub locally unique and never reassigned within the issuer, and §5.7 says iss plus sub is the only guaranteed unique identifier; preferred_username must not be used as one."
  - text: "To hide who bob is"
    why: "The same token also carries preferred_username bob; sub isn't about secrecy."
  - text: "Because bob's account came from the directory"
    why: "bob is a Keycloak user; federated users such as erin get a sub too."
```

## Part 7 — Checking a token: the key set, kid and the audience

**The plain idea.** To check a seal you need the right stamp to compare against. The key set is the
IdP's rack of stamps; the token's `kid` says which one to pick up.

The **JSON Web Key Set (JWKS)** is the list of public keys at the discovery document's `jwks_uri` (RFC
7517 §5). Each key has a `kid`, and `use` says whether it is for signatures (`sig`) or encryption (`enc`)
(RFC 7517 §4.2, §4.5). The harbor realm publishes two: `CCaNkFbi…`, RS256, for signing, and `N8I6A7SJ…`,
RSA-OAEP, for encryption.

Key IDs make rotation smooth. When Keycloak adds a new signing key, it publishes both keys for a while.
New tokens name the new `kid`; tokens issued before still name the old one, and both still check. A
receiver that meets a `kid` it doesn't know fetches the key set again.

That is the rotation OpenID Connect Core itself describes: the signer publishes its keys in a key set,
names the signing key in each token's header, and rolls keys over by adding new ones to the set, while
verifiers fetch the set again when they meet a key ID they don't know. The set SHOULD keep recently
retired signing keys for a reasonable time, so a token signed just before the change still checks
([OpenID Connect Core §10.1.1](https://openid.net/specs/openid-connect-core-1_0.html)).

api1 is a resource server built from mod_auth_openidc's `AuthType oauth20`. Its setting
`OIDCOAuthVerifyJwksUri` names the realm's key set, and its `Require` lines ask for `aud:api1` and the
realm's issuer. RFC 6750 §3 defines how it answers a bad request: 401 with a `WWW-Authenticate: Bearer`
header naming the error.

There is one small gap between the RFC and api1. For a request with no
credentials at all, §3.1 says the server SHOULD NOT include an error code, and mod_auth_openidc sends
`invalid_request` anyway, as the first step of the card shows.

```show
title: "api1 checks three requests"
text: "Step through a request with no token, with alice's token, and with a made-up one."
simplifies: "Headers are cut to the status and the WWW-Authenticate line; the 401 page's HTML is left out."
scene:
  type: terminal
  host: "root@ws1"
  prompt: "$"
  from: "sso-web-tokens, ws1 to api1, Apache 2.4.72 with mod_auth_openidc"
simulate:
  - caption: "No token at all: 401, and the header says why, invalid_request. RFC 6750 §3.1 would leave the error code out here; mod_auth_openidc adds it."
    run:
      cmd: "curl -s -i http://api1/orders | head -4"
      out: |
        HTTP/1.1 401 Unauthorized
        Date: Thu, 24 Dec 2026 06:32:24 GMT
        Server: Apache/2.4.72 (Debian)
        WWW-Authenticate: Bearer error="invalid_request", error_description="No bearer token found…
      hl: {"error=\"invalid_request\"": warn}
  - caption: "alice's access token, taken from app1 with the walk's --token-out. Signature, issuer, audience api1 and expiry all pass: 200 and her orders."
    run:
      cmd: "curl -s -i -H \"Authorization: Bearer $(cat /root/tok)\" http://api1/orders"
      out: |
        HTTP/1.1 200 OK
        …
        {"orders": [{"id": 1, "item": "mooring lines", "qty": 4}, {"id": 2, "item": "fenders", "qty": 6}]}
      hl: {"HTTP/1.1 200 OK": ok}
  - caption: "A made-up token: 401, invalid_token. api1 couldn't check it against any key in the realm's set."
    run:
      cmd: "curl -s -i -H 'Authorization: Bearer not-a-token' http://api1/orders | head -4"
      out: |
        HTTP/1.1 401 Unauthorized
        Date: Thu, 24 Dec 2026 06:32:25 GMT
        Server: Apache/2.4.72 (Debian)
        WWW-Authenticate: Bearer error="invalid_token", error_description="JWT token could not be validated"
      hl: {"error=\"invalid_token\"": bad}
  - caption: "Outcome: api1 never asks Keycloak about a token. It checks it alone, with the realm's public keys, which it fetched from jwks_uri."
```

That last point has a cost Part 9 comes to: since api1 doesn't ask, it can't know that alice signed out
after her token was issued.

```quiz
question: "Keycloak rotates its signing key. api1 gets a token whose kid it hasn't seen. What should it do?"
choices:
  - text: "Fetch the key set again from jwks_uri and check the token with the key of that kid"
    correct: true
    why: "Key IDs exist so a receiver can find a new key without anyone reconfiguring it."
  - text: "Accept it, since only the key changed"
    why: "A token it can't check must not be accepted; a forged one would also carry an unknown kid."
  - text: "Use the old key anyway"
    why: "The signature was made with the new key and won't check against the old one."
```

```quiz
question: "A token's header says alg none, and it has no signature. Its claims say iss harbor, aud api1, and an exp an hour away. What should api1 answer?"
choices:
  - text: "401: a receiver accepts only the algorithms it expects, and never an unsigned token"
    correct: true
    why: "RFC 8725 §3.1 and §3.2: the receiver picks the algorithms, not the token, and an unsecured JWT proves nothing."
  - text: "200: the claims are all right"
    why: "Anyone can write those claims; only a signature from a key in the realm's set makes them Keycloak's."
  - text: "200, if the kid matches a key in the set"
    why: "A kid is only a hint about which key to try; with no signature there is nothing to check."
```

```quiz
question: "The realm's key set has a key with use enc. What may api1 use it for?"
choices:
  - text: "Nothing: api1 checks signatures, and only a key with use sig is for that"
    correct: true
    why: "use says what a key is for (RFC 7517 §4.2); the harbor realm's RSA-OAEP key is for encryption."
  - text: "Checking access tokens, as a second key"
    why: "Keycloak signs with the RS256 key; a signature never checks against an encryption key."
  - text: "Decrypting the access token"
    why: "Keycloak's access tokens in the lab are signed, not encrypted; api1 reads the claims after the signature check."
```

## Part 8 — Machines with no person: client credentials and service accounts

**The plain idea.** Not every caller of an API is a person at a browser. A nightly job that reconciles
orders, a monitoring probe, another company service: nobody is there to type a password or see
Keycloak's page. The job has to sign in as itself, the way a delivery van has its own fuel card
instead of borrowing a driver's.

**The grant.** The **client credentials grant** (RFC 6749 §4.4) is OAuth's answer. The client sends its
own credentials straight to the token endpoint with `grant_type=client_credentials` and gets an access
token back. There is no browser, no redirect and no code: one back-channel request and its answer.

RFC
6749 allows it only for confidential clients (§4.4), because the client's own credentials are all that
proves who is asking. And a refresh token SHOULD NOT be included (§4.4.3): the job can simply ask
again.

**The service account.** A token normally speaks for a person. Here there is none, so Keycloak gives
each client that has service accounts turned on a dedicated user of its own, the **service account**.
In a lab run, a client `batch1` was made on idp with `serviceAccountsEnabled` true and the browser and
password flows off, and Keycloak created the user `service-account-batch1` for it.

Roles given to that
user are what the job's tokens carry, so a job gets only the access someone grants its account.

The card is that run, on the `sso-web` topology after `sso-web-tokens`. The client was made for the
capture only, with nothing added to its tokens: no audience mapper, the rule described below the card that names an API in a
token. That is the difference from the
`batch1` that `sso-web-tokens` builds in its last Part, and the card's last answer shows what it costs.

```show
title: "batch1 gets a token for itself"
text: "Step through a service-account client, its token request, the token it gets, and what api1 makes of it."
simplifies: "A capture run on the sso-web topology after sso-web-tokens. This batch1 was made for the run, without the audience mapper that the batch1 of sso-web-tokens Part 6, Task 5 has. The secret, field lists and long addresses are cut from the commands with …. Outputs are trimmed with jq, and api1's answer to the status line."
scene:
  - {type: terminal, id: idp, host: "root@idp", prompt: "$", from: "sso-web topology after sso-web-tokens, idp, Keycloak 26.8.4"}
  - {type: terminal, id: ws1, host: "root@ws1", prompt: "$", from: "sso-web topology after sso-web-tokens, ws1"}
simulate:
  - caption: "On idp: the client. Confidential, service accounts on, and no browser sign-in (standardFlowEnabled false) or password grant (directAccessGrantsEnabled false): it can only get tokens for itself."
    run:
      idp:
        cmd: "kcadm.sh get clients -r harbor -q clientId=batch1 --fields clientId,publicClient,…"
        out: |
          [ {
            "clientId" : "batch1",
            "standardFlowEnabled" : false,
            "directAccessGrantsEnabled" : false,
            "serviceAccountsEnabled" : true,
            "publicClient" : false
          } ]
        hl: {"\"serviceAccountsEnabled\" : true": ok}
  - caption: "Keycloak made the client its own user, service-account-batch1. Roles for the job go on this user."
    run:
      idp:
        cmd: "kcadm.sh get users -r harbor -q username=service-account-batch1 --fields username,enabled"
        out: |
          [ {
            "username" : "service-account-batch1",
            "enabled" : true
          } ]
        hl: {"service-account-batch1": info}
  - caption: "On ws1: one POST to the token endpoint, the client's ID and secret in the Authorization header (-u), grant_type=client_credentials. A Bearer token for 300 seconds, and no refresh token, as RFC 6749 §4.4.3 asks."
    run:
      ws1:
        cmd: "curl -s -u batch1:… -d grant_type=client_credentials http://idp:8080/…/token | jq '{…}'"
        out: |
          {
            "token_type": "Bearer",
            "expires_in": 300,
            "refresh_token": null,
            "scope": "profile email"
          }
        hl: {"\"refresh_token\": null": ok}
  - caption: "The token's claims, decoded. azp and client_id say batch1; preferred_username is the service account's name; the audience is account, as alice's was before sso-web-tokens added api1."
    run:
      ws1:
        cmd: "cut -d. -f2 /root/svc | … | base64 -d | jq '{iss, aud, sub, azp, client_id, …}'"
        out: |
          {
            "iss": "http://sso-web--idp--8080.localhost:8081/realms/harbor",
            "aud": "account",
            "sub": "713e61f2-ca8d-42ba-bb3b-c5d687e9ca24",
            "azp": "batch1",
            "client_id": "batch1",
            "preferred_username": "service-account-batch1",
            "typ": "Bearer",
            "scope": "profile email",
            "iat": 1798235469,
            "exp": 1798235769
          }
        hl: {"\"client_id\": \"batch1\"": info, "\"aud\": \"account\"": warn}
  - caption: "api1 gets the token: 401. The signature and issuer are fine, but the audience is only account, so api1's Require claim aud:api1 fails. This client has no audience mapper; the lab's batch1 has one, and gets 200."
    run:
      ws1:
        cmd: "curl -s -i -H \"Authorization: Bearer $(cat /root/svc)\" http://api1/orders | sed -n 1p"
        out: |
          HTTP/1.1 401 Unauthorized
        hl: {"401 Unauthorized": bad}
  - caption: "Outcome: a machine signs in as itself with no person and no browser, and the token it gets is checked by the same rules as alice's."
```

**Why the lab's batch1 gets in.** `api1` takes a token only when its `aud` claim contains `api1`: its
`Require claim aud:api1` line. Keycloak doesn't put an API's name in a token on its own: with nothing
added, a token's audience here is `account`, Keycloak's own account service, as in the card. In
`sso-web-tokens`, Task 5 gives the lab's `batch1` an **audience mapper**, a rule on the client that adds
`api1` to the `aud` of every access token Keycloak issues to it, the same kind of mapper that put `api1` in
alice's tokens from `app1`.

With it, `batch1`'s token passes every check and `api1` answers 200 with the
orders. Any client without such a mapper gets the 401 on the card, however good its secret: the audience
says who a token is for (RFC 7519 §4.1.3), and a token meant for someone else is refused.

**Telling a job from a person.** A resource server that serves both may want to know which it has. In
batch1's token, `azp` and `client_id` name the client, and `preferred_username` is
`service-account-batch1`, a name no person has. In alice's access token, `azp` is app1 and
`preferred_username` is alice.

RFC 9068, the profile for JWT access tokens, gives a rule for the general
case: when a client acts for itself, `sub` SHOULD identify the client (§2.2). Keycloak's `sub` here is
the service account's own fixed ID, which serves the same purpose.

**Where this grant fits.** Use it only for a client that is the actor, never to act for a person.

Two
refusals in the same run show Keycloak holding that line. batch1 asking for alice's token with her
password got `"error":"unauthorized_client","error_description":"Client not allowed for direct access
grants"`. batch1 with a wrong secret got `"error":"unauthorized_client"` and "Invalid client or Invalid
client credentials".

<details class="deeper"><summary>Going deeper: better client credentials than a shared secret</summary>

batch1 and app1 prove who they are with a **client secret**, a password shared with Keycloak. RFC 9700
§2.5 says authorization servers SHOULD authenticate clients where they can, and RECOMMENDS asymmetric
methods, where the server keeps only a public key, so a leak of the server's data leaks no secret.
Keycloak's discovery document, from the same run, lists what the token endpoint accepts:

| `token_endpoint_auth_methods_supported` | How the client proves itself |
|---|---|
| `client_secret_basic` | ID and secret in the HTTP Basic `Authorization` header, as `curl -u` sends them (RFC 6749 §2.3.1) |
| `client_secret_post` | ID and secret as form fields in the request body (RFC 6749 §2.3.1) |
| `client_secret_jwt` | a short JWT signed with a key derived from the shared secret (OpenID Connect Core §9) |
| `private_key_jwt` | a short JWT signed with the client's own private key; Keycloak holds only the public key (OpenID Connect Core §9) |
| `tls_client_auth` | the client's certificate in the TLS connection itself (RFC 8705 §2) |

For a job that runs for years, `private_key_jwt` or `tls_client_auth` means there is no secret on
Keycloak's side to steal, and rotating the job's key needs no shared change. Whatever the method, give
each job its own client: one log line per job, and one secret to rotate when one leaks.

</details>

<details class="deeper"><summary>Going deeper: what a JWT access token's header should say (RFC 9068)</summary>

RFC 9068 profiles JWT access tokens so that one can't be mistaken for an ID token. Its header MUST
carry `typ` `at+jwt` (§2.1), and its claims MUST include `iss`, `exp`, `aud`, `sub`, `client_id`, `iat`
and `jti` (§2.2). A resource server following it MUST refuse a token whose `typ` isn't `at+jwt` (§4).

Keycloak doesn't use that header by default. The header of alice's access token, decoded on ws1 in the
same run, says:

```
{
  "alg": "RS256",
  "typ": "JWT",
  "kid": "W17rz3sec4jQgEnmQ41uhNW0P84FSeWCitE-Z_2WCY8"
}
```

Keycloak marks its tokens apart in the claims instead: `"typ": "Bearer"` for an access token and
`"typ": "ID"` for an ID token, as Part 6's table shows. A resource server that checks types must check
the one its IdP really sets. The `kid` names the realm key that signed this token.

It isn't the
`CCaNkFbi…` of Part 7, which came from an earlier run: the realm's keys weren't the same from one lab run
to the next, so compare a token with the key set of the same run.

</details>

```quiz
question: "A backup job must call api1 every night at 02:00. Which setup fits best?"
choices:
  - text: "Its own confidential client with service accounts on, the client credentials grant, and an audience and role for api1 on its service account"
    correct: true
    why: "The job is the actor, so it signs in as itself (RFC 6749 §4.4); its own client gives it its own log trail and secret."
  - text: "A person's user name and password stored in the job, with the password grant"
    why: "RFC 9700 §2.4 says the password grant must not be used, and the job would break when that person leaves."
  - text: "app1's client secret, so the job can use app1's tokens"
    why: "Then a leak in the job is a leak of app1, and logs can't tell the two apart."
```

```quiz
question: "batch1's token response had refresh_token null. What does the job do when its access token expires after 300 seconds?"
choices:
  - text: "Asks the token endpoint again with its own credentials"
    correct: true
    why: "It can always authenticate as itself, so RFC 6749 §4.4.3 says a refresh token should not be issued at all."
  - text: "Sends a person to Keycloak's sign-in page"
    why: "There is no person in this grant; that is the point of it."
  - text: "Keeps using the expired token: service tokens don't expire"
    why: "batch1's token had exp − iat = 300 seconds, the same as alice's."
```

```quiz
question: "On the card, api1 refused batch1's token with 401. What was wrong with it?"
choices:
  - text: "Its audience: aud was account, and api1 requires aud api1"
    correct: true
    why: "A service token goes through the same checks as a person's. The lab's batch1 has an audience mapper that adds api1, and gets 200."
  - text: "Service tokens can't be checked against the key set"
    why: "Keycloak signs them with the same realm key as alice's; the signature was fine."
  - text: "It had no preferred_username"
    why: "It had one, service-account-batch1; api1's Require lines don't look at it."
```

## Part 9 — Lifetimes, introspection and logout

**The plain idea.** A token is like a day pass: whoever holds it gets in until it expires, even if the
office has since taken away your badge. The shorter the pass, the sooner a mistake corrects itself, and
the more often a new one is needed.

**Lifetimes.** The harbor realm sets `accessTokenLifespan` to 300 seconds; that is the 300 between `iat`
and `exp` in Part 6. In the `sso-web-tokens` lever run, ws1 signed alice in to app1, took her access
token, and called api1 with it at once and again 70 seconds later. At 300 seconds both calls got 200.

With the lifetime at 60 seconds, the first got 200
and the second 401: the token had expired. api1 needed nothing from Keycloak to tell.

**Refresh tokens** (RFC 6749 §1.5) are how a client gets a new access token without sending the person
back to sign in. They live longer and go only to the authorization server, never to an API. Because they
are worth more, RFC 9700 §2.2.2 says a public client's refresh tokens must be either bound to the client
(sender-constrained) or replaced with a new one at each use (rotation).

Both ideas go back to RFC 6749. The server MUST keep the binding between a refresh token and the client
it was issued to, and it may issue a new refresh token with every refresh, keeping the old one on record
as invalid. If a stolen refresh token is then used by both the thief and the real client, one of them
presents an invalidated token, and that tells the server something is wrong ([RFC 6749 §10.4](https://www.rfc-editor.org/rfc/rfc6749.html#section-10.4)).

**Introspection.** api1 checks each token alone, so it can't know that a session has ended. **Token introspection** (RFC 7662) is the other way: the resource server posts the token to the authorization
server's introspection endpoint and asks "is this still good?". The endpoint must require the caller to
authenticate, so nobody can probe it for tokens (§2.1).

The answer has one required member, `active`
(§2.2). For a token that has expired, been revoked, belongs to an ended session, or isn't one this caller
may ask about, the server MUST answer `active` false and SHOULD say nothing more (§2.2).

RFC 7662 gives the gap it fills. In OAuth 2.0 a
token's contents are opaque to the client, and OAuth defines no way for a resource server to learn a
token's details, which are often vital to its decisions ([RFC 7662 §1](https://www.rfc-editor.org/rfc/rfc7662.html#section-1)).
Introspection answers that whether or not the details are carried in the token itself.

The card is a run on the `sso-web` topology after `sso-web-tokens`: alice's access token, asked about with
app1's client credentials, and shown to api1, before and after an admin ends her Keycloak session.

```show
title: "The same token, two ways to check it"
text: "Step through alice's token at the introspection endpoint and at api1, before and after her session ends."
simplifies: "A capture run on the sso-web topology after sso-web-tokens; sso-web-logout Part 5, Task 5 makes the same comparison, with api1 as the caller. app1's secret, the admin token and alice's user ID (t and u), and long addresses are cut from the commands with …, and the discovery document to two fields. In this run Keycloak answered active false to app1 already before the logout, so the run doesn't show a change from true to false; RFC 7662 §2.2 also gives that answer when a caller may not introspect a token, and why Keycloak gave it here wasn't measured."
scene:
  type: terminal
  host: "root@ws1"
  prompt: "$"
  from: "sso-web topology after sso-web-tokens, ws1, Keycloak 26.8.4, api1"
simulate:
  - caption: "The discovery document names the introspection endpoint. It is a back-channel address, at idp:8080."
    run:
      cmd: "curl -s http://idp:8080/realms/harbor/.well-known/openid-configuration | jq '{…}'"
      out: |
        {
          "introspection_endpoint": "http://idp:8080/realms/harbor/…/token/introspect",
          "revocation_endpoint": "http://sso-web--idp--8080.localhost:8081/realms/harbor/…/revoke",
          …
      hl: {"introspection_endpoint": info}
  - caption: "The endpoint wants the caller to prove who it is. With a wrong client secret Keycloak answers invalid_client and says nothing about the token."
    run:
      cmd: "curl -s -u app1:wrong-secret -d \"token=$(cat /root/tok)\" http://idp:8080/…/introspect"
      out: |
        {"error":"invalid_client","error_description":"Client authentication failed."}
      hl: {"invalid_client": warn}
  - caption: "Before the logout, api1 takes alice's token: 200. It checked the signature, issuer, audience and expiry alone."
    run:
      cmd: "curl -s -o /dev/null -w \"…: %{http_code}\\n\" -H \"…Bearer $(cat /root/tok)\" http://api1/orders"
      out: |
        api1 before the logout: 200
      hl: {"200": ok}
  - caption: "An admin ends alice's sessions at Keycloak through the admin REST API: 204, as in sso-web-logout."
    run:
      cmd: "t=$(…); u=$(…); curl -s -o /dev/null -w \"logout: %{http_code}\\n\" -X POST …/users/$u/logout"
      out: |
        logout: 204
      hl: {"204": info}
  - caption: "After the logout, the introspection endpoint answers only active false, with no reason, as RFC 7662 §2.2 asks."
    run:
      cmd: "curl -s -u app1:… -d \"token=$(cat /root/tok)\" http://idp:8080/…/introspect"
      out: |
        {"active":false}
      hl: {"\"active\":false": bad}
  - caption: "api1, checking alone, still says 200 to the same token: nothing told it. Only a resource server that asks Keycloak would refuse it now."
    run:
      cmd: "curl -s -o /dev/null -w \"…: %{http_code}\\n\" -H \"…Bearer $(cat /root/tok)\" http://api1/orders"
      out: |
        api1 after the logout: 200
      hl: {"200": warn}
  - caption: "Outcome: a local check is fast and needs no call, but it only knows what is in the token. Introspection knows what Keycloak knows now, at the price of a call."
```

<details class="deeper"><summary>Going deeper: introspection or local checks, and what each costs</summary>

| | Local check (api1 today) | Introspection (RFC 7662) |
|---|---|---|
| What api1 needs | the realm's public keys, fetched once from `jwks_uri` | its own client credentials, and a call to Keycloak |
| Per request | a signature check and a few comparisons, no network | one call to Keycloak, unless the answer is cached |
| Learns of a logout, a disabled account or a revoked token | not until `exp` | at the next call |
| If Keycloak is down | keeps working on tokens already issued | can't check, so must refuse or fail open |
| Token format | must be a JWT it can read | any; the token can be an opaque random string |

RFC 7662 §4 lets a resource server cache answers to spare the authorization server, and says designers
MUST weigh what that costs: a cached `active` true is exactly the window introspection was meant to
close. An answer that carries `exp` MUST NOT be cached past it.

A common middle way: short access tokens checked locally, as in the lab, for most APIs, and
introspection only for the few where minutes matter, such as payments or admin actions.

mod_auth_openidc
can work either way. Its `OIDCOAuthVerifyJwksUri`, api1's setting, checks locally, and its
`OIDCOAuthIntrospectionEndpoint` asks an introspection endpoint instead (mod_auth_openidc wiki).

Revocation is a separate endpoint. A client that is done with a token can tell Keycloak with the
**token revocation** request of RFC 7009, at the `revocation_endpoint` the discovery document lists
(`…/protocol/openid-connect/revoke` in this run). It ends the token at Keycloak; a resource server that
checks locally still doesn't hear of it.

</details>

```quiz
question: "After the admin logout, Keycloak said active false for alice's token and api1 still said 200. Why the difference?"
choices:
  - text: "api1 checks the token alone against the realm's keys and its exp; only Keycloak knows the session ended"
    correct: true
    why: "A local check knows only what is written in the token; introspection asks the server that knows the current state (RFC 7662 §1)."
  - text: "api1 caches Keycloak's introspection answers"
    why: "api1 never calls introspection; its setting OIDCOAuthVerifyJwksUri checks tokens locally."
  - text: "The logout failed for api1's token"
    why: "Keycloak answered 204 and then active false; the logout worked, api1 just wasn't asked or told."
```

```quiz
question: "An introspection answer says only {\"active\":false}. Why doesn't Keycloak say whether the token expired, was revoked, or belongs to an ended session?"
choices:
  - text: "RFC 7662 §2.2 says the server SHOULD NOT give more information about an inactive token"
    correct: true
    why: "Details about dead tokens help an attacker more than a resource server, which must refuse it either way."
  - text: "Keycloak doesn't know why"
    why: "It does; it just doesn't say. Its own event log is the place to find out."
  - text: "The caller's secret was wrong"
    why: "A wrong secret gets invalid_client, as the card shows, not an introspection answer."
```

**Logout** has three kinds in OIDC, each its own short specification:

- **RP-initiated logout**: the app sends the browser to the IdP's `end_session_endpoint`, which ends the
  IdP session and may send the browser back to a registered address (OpenID Connect RP-Initiated
  Logout 1.0).
- **Front-channel logout**: the IdP's logout page has the browser load a logout address at each app, so
  each app clears its own session (OpenID Connect Front-Channel Logout 1.0).
- **Back-channel logout**: the IdP posts a signed **logout token**, a JWT naming the user and the session
  (`sid`), straight to each app's back-channel logout address (OpenID Connect Back-Channel Logout 1.0
  §2.4, §2.5). No browser is needed, so it works even when the person has closed it.

The back-channel specification states its own trade-off. A message from
server to server can be more reliable than one carried by the browser. But the app must find and end the
session itself, without the cookies a browser would bring, and its back-channel logout address must be
reachable from every OpenID provider it uses ([Back-Channel Logout 1.0 §1](https://openid.net/specs/openid-connect-backchannel-1_0.html)).

A logout token MUST NOT contain a nonce: that makes it invalid if someone tries to pass it off as an ID
token in a forged sign-in response (§2.4).

```show
title: "Back-channel logout, and what it can't reach"
text: "Step through an admin signing alice out at Keycloak, with and without app1's back-channel logout address."
simplifies: "The logout token's contents are drawn from the Back-Channel Logout spec; the walk shows only the result pages. The sid is bob's from Part 6's run, to show it is the same value in hop 3 and in both tokens."
scene:
  type: ladder
  from: "sso-web-logout, admin REST call and pyite-sso-walk --jar on ws1; sso-web-oidc-login (sid)"
  parties: [{admin: "admin (ws1)"}, {idp: Keycloak}, {app1: app1}, {api1: api1}]
simulate:
  - caption: "Every token from one sign-in carries the Keycloak session's ID as sid, the same value as session_state in hop 3: fKgz0SxQ… in bob's run."
    mark: {idp: "session sid fKgz0SxQ…"}
  - caption: "An admin ends alice's Keycloak session through the admin REST API on ws1. Keycloak answers 204 No Content."
    send:
      - {from: admin, to: idp, label: "POST …/users/<id>/logout"}
      - {from: idp, to: admin, label: "204", at: 0.8}
    mark: {idp: "session ended"}
  - caption: "With app1's back-channel logout address set, http://app1/redirect_uri?logout=backchannel, Keycloak posts a logout token to it. app1 drops alice's session, and her next page asks her to sign in."
    send:
      - {from: idp, to: app1, label: "POST logout token (sid)", color: "#c92a2a",
         pdu: {proto: OIDC back-channel logout, to: "http://app1/redirect_uri?logout=…", token: "JWT: iss, aud app1, sid, events"}}
    mark: {app1: "session dropped"}
  - caption: "With no address set, Keycloak can't tell app1, and app1 keeps serving alice from its own session cookie: 200."
    send:
      - {from: idp, to: app1, label: "(no address: nothing sent)", drop: "no back-channel address"}
    mark: {app1: "still 200"}
  - caption: "Either way, api1 is never told. alice's access token, issued before the logout, still gets 200 until it expires."
    mark: {api1: "token still valid"}
  - caption: "Outcome: logout ends sessions that someone tells about it. An access token already handed out lives until its exp, which is why access tokens are kept short."
```

<details class="deeper"><summary>Going deeper: front-channel logout, and why browsers break it</summary>

Front-channel logout (OpenID Connect Front-Channel Logout 1.0, a final specification of 2022) works
through the browser. When alice signs out at the IdP, the IdP's logout page renders one hidden `iframe`
per app she signed in to. Each `iframe` loads that app's registered `frontchannel_logout_uri`, and the
app clears its own session (§2, §3). The IdP may add `iss` and `sid` to the address.

If it sends one of
them it must send both, and the app can check them against the ID token it got and ignore a request that
doesn't match (§2).

The weak point is the cookie. Inside the IdP's page, each `iframe` is a third-party context for the app's
site. Browsers that block third-party cookies by default then don't send the app's session cookie, and the
app can't tell which session to end.

§4.1 of the specification warns about exactly this, recommends that
an app detect it and tell the user, and notes that back-channel logout is not known to be affected.

So the choice in the Further consideration below is a trade:

| | Front-channel | Back-channel |
|---|---|---|
| Who carries the message | the browser, through an `iframe` | Keycloak, by a POST to the app |
| Needs | the browser to still be open, and to send the app's cookie | Keycloak to reach the app's address over the network |
| Breaks when | third-party cookies are blocked, or the tab is closed | the app sits on a network Keycloak can't reach |
| In the lab | not used | app1's `/redirect_uri?logout=backchannel`, in `sso-web-logout` |

</details>

<details class="deeper"><summary>Going deeper: sender-constrained tokens, DPoP and mutual TLS</summary>

Every token in the lab is a **bearer token**: whoever holds it can use it (RFC 6750 §1.2). A token
copied out of a log, a proxy or a compromised page works from any machine. RFC 9700 §2.2.1 says
authorization and resource servers SHOULD use **sender-constrained** access tokens instead, tokens tied
to a key that only the real client holds, and it names two ways to do that.

**Mutual TLS (RFC 8705).** The client opens the Transport Layer Security (TLS) connection to the token
endpoint with its own certificate. The authorization server puts a hash of that certificate in the
access token, as `"cnf": {"x5t#S256": …}`, the SHA-256 hash of the certificate (§3.1).

The resource
server must take the client's certificate from its own TLS connection, compare, and answer 401
`invalid_token` when they differ (§3).

A server says it can issue such tokens with the discovery field
`tls_client_certificate_bound_access_tokens` (§3.3). The same RFC also defines two ways for a client to
authenticate itself with a certificate instead of a secret, `tls_client_auth` and
`self_signed_tls_client_auth` (§2).

**Demonstrating Proof of Possession, DPoP (RFC 9449).** This works at the application layer, without
client certificates, so it suits browsers and mobile apps. The client makes a key pair and, with every
request, sends a `DPoP` header holding a small signed JWT, the **DPoP proof**, of `typ` `dpop+jwt`. Its
claims say which request it is for: `htm` the HTTP method, `htu` the address, `iat` the time, and `jti` a
unique ID (§4.2).

The token endpoint answers with `token_type` `DPoP` and binds the access token to the
public key, as `"cnf": {"jkt": …}`, the key's thumbprint (§5, §6.1). At the API the token travels as
`Authorization: DPoP …`, not `Bearer`, with a fresh proof that also carries `ath`, a hash of the access
token (§4.2, §7.1).

A thief with only the token can't make the proof without the private key. The price is work on every
side: the client signs each request, and the resource server checks a second signature. It must also
accept a proof only for a short time after its `iat`, and it can remember recent `jti` values to refuse
a proof sent twice (§11.1).

The lab's Keycloak advertises both. Its discovery document, in a run after `sso-web-tokens`, has
`dpop_signing_alg_values_supported` with ten algorithms, `RS256` and `ES256` among them, and
`"tls_client_certificate_bound_access_tokens": true`.

Neither app1 nor api1 uses them: every token in the
lab is a bearer token, which is why a token copied out of ws1 with `--token-out` works from any node.

</details>

```quiz
question: "Security wants a fired employee locked out of api1 within a minute. Their account is disabled in Keycloak. What else matters most?"
choices:
  - text: "The access token lifetime: api1 keeps accepting tokens already issued until they expire"
    correct: true
    why: "api1 checks tokens alone, with keys; it hears nothing about the disabled account until a new token is needed."
  - text: "Back-channel logout to api1"
    why: "Back-channel logout tells apps that keep sessions; api1 keeps none, it checks each token."
  - text: "Nothing: disabling the account invalidates every token"
    why: "The lab's logout run shows the opposite: api1 still answered 200 with a token issued before."
```

```quiz
question: "An access token leaks from a proxy's log. Which design makes the copy useless to whoever found it?"
choices:
  - text: "A sender-constrained token, DPoP or mutual TLS: the API also wants proof of a key only the real client holds"
    correct: true
    why: "RFC 9700 §2.2.1 recommends sender-constraining for exactly this; the copy has no key to make the proof (RFC 9449, RFC 8705)."
  - text: "A longer token lifetime"
    why: "That makes the leak worse: the copy works for longer."
  - text: "Checking the token's signature at the API"
    why: "The leaked token is genuine, so its signature checks; a bearer token works for whoever holds it (RFC 6750 §1.2)."
```

```quiz
question: "An office's browsers block third-party cookies. Which kind of OIDC logout is most likely to leave apps signed in, and why?"
choices:
  - text: "Front-channel: each app's logout address loads in an iframe on the IdP's page, where the app's cookie may not be sent"
    correct: true
    why: "Front-Channel Logout 1.0 §4.1 warns of this and notes that back-channel logout is not known to be affected."
  - text: "Back-channel: it needs the browser's cookies"
    why: "Back-channel logout is a POST from Keycloak to the app; no browser is involved."
  - text: "RP-initiated: the app can't reach the end_session_endpoint"
    why: "The browser goes to Keycloak's end_session_endpoint as a normal top-level page; third-party cookie rules don't apply to that."
```

## Summary

- OAuth 2.0 gives an app an access token to act for a person without their password; OpenID Connect adds an ID token that says who signed in.
- In the authorization code flow the browser carries only a short-lived, one-time code, and the app swaps it for tokens over the back channel.
- A confidential client can keep a secret and a public client can't; PKCE makes a stolen code useless to anyone who doesn't hold the verifier.
- The state value ties a response to a request made in this browser, and the nonce ties an ID token to one sign-in request.
- An app needs one address, the discovery document's; the rest, the key set included, it reads from there.
- Decoding a token is not checking it: a receiver checks the signature, the issuer, the audience and the expiry before it trusts a claim.
- A job with no person behind it uses the client credentials grant and gets a token for its own service account.
- A token checked locally stays good until it expires, even after a logout; introspection learns of the logout at the cost of a call to the authorization server.
- Logout can start at the app, or be passed on to the apps by the browser (front channel) or by the identity provider itself (back channel).

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Authorization server | the service that checks the person and issues tokens; here Keycloak | Part 1 — Four roles, one sign-in |
| Resource server | an API that holds the data and accepts access tokens; here api1 | Part 1 — Four roles, one sign-in |
| Authorization code | a short-lived, one-time value the browser carries back to the client, to be swapped for tokens | Part 2 — The authorization code flow, hop by hop |
| Proof Key for Code Exchange (PKCE) | the client sends a hash first and the secret value behind it last, so a stolen code can't be used | Part 3 — Clients, secrets and PKCE |
| State | a random value that ties the response to a pending request in this browser | Part 4 — state, nonce and scopes |
| Nonce | a random value copied into the ID token, which ties the token to one request | Part 4 — state, nonce and scopes |
| Discovery document | the file in which the identity provider publishes its addresses and abilities | Part 5 — The discovery document |
| ID token | a signed token addressed to the app that says who signed in | Part 6 — ID tokens, access tokens, and what a JWT is |
| Access token | a token the client shows an API to be let in | Part 6 — ID tokens, access tokens, and what a JWT is |
| JSON Web Key Set (JWKS) | the list of public keys a receiver checks token signatures with | Part 7 — Checking a token: the key set, kid and the audience |
| Service account | the user Keycloak keeps for a client that gets tokens for itself | Part 8 — Machines with no person: client credentials and service accounts |
| Token introspection | a resource server asking the authorization server whether a token is still active | Part 9 — Lifetimes, introspection and logout |

## Check your understanding

1. Which hop of the code flow carries the code, and which carries the tokens?

   <details class="deeper"><summary>Answer</summary>

   Keycloak's 302 to the redirect URI (hop 3), and the browser's next request (hop 4), carry the code in
   the front channel. The tokens come back only in Keycloak's answer to app1's token request, in the back
   channel.

   </details>

2. What does each of state, nonce and PKCE stop?

   <details class="deeper"><summary>Answer</summary>

   state: app1 accepting a response to a request it never made in this browser. nonce: an ID token
   replayed from another sign-in. PKCE: someone else swapping a stolen code for tokens.

   </details>

3. api1 gets a well-signed token from the harbor realm with `aud: app1`. What does it answer, and why?

   <details class="deeper"><summary>Answer</summary>

   401: its `Require claim aud:api1` fails. The token was meant for app1, and RFC 8725 §3.9 says to
   reject a token whose audience you are not.

   </details>

4. How can a receiver find a key it has never seen, after the IdP rotates keys?

   <details class="deeper"><summary>Answer</summary>

   The token's header names the key's `kid`; the receiver fetches the key set from `jwks_uri` and picks
   the key with that `kid`.

   </details>

5. Why does signing out of Keycloak not stop api1 at once?

   <details class="deeper"><summary>Answer</summary>

   api1 checks each access token alone and keeps no session, so nothing tells it; the token stays good
   until its `exp`.

   </details>

6. A nightly job needs api1, and no person is there to sign in. Which grant does it use, and what must
   its client be?

   <details class="deeper"><summary>Answer</summary>

   The client credentials grant (RFC 6749 §4.4), which only a confidential client may use: the job
   authenticates as itself with its own secret or key, and gets an access token for its own service
   account, with no refresh token.

   </details>

7. api1 wants to stop a token the moment its session ends. What can it do instead of checking the token
   alone, and what does that cost?

   <details class="deeper"><summary>Answer</summary>

   Ask Keycloak's introspection endpoint about each token (RFC 7662): after a logout Keycloak answers
   `{"active":false}`. The cost is one call to Keycloak per request, or per cache period, and api1 needs
   its own client credentials to make the call.

   </details>

## Further consideration

- **Short tokens or token checks.** Part 9 shows introspection refusing a token at once after a logout.
  For an API that takes a thousand requests a second, how long would you cache an introspection answer,
  and what window does that cache open again?
- **Where tokens live in a browser app.** A single-page app is a public client. Which of RFC 10017's three
  patterns would you pick for an office app, and what does the backend cost you to run?
- **Front channel or back channel for logout.** Which would you choose for an app that runs on a network
  Keycloak can't reach, and what would you give up?
- **One secret per job.** Ten batch jobs could share one service-account client, or have one each. What
  does each choice mean for the audit log, for rotating a leaked secret, and for least privilege?

## Where you'll see this

```mermaid
flowchart LR
  R["sso-reading-oauth-oidc<br/>(this lesson)"] --> L["sso-web-oidc-login<br/>Parts 2-5"]
  L --> T["sso-web-tokens<br/>Parts 6-9"]
  T --> G["sso-web-logout<br/>Part 9"]
  G --> X["sso-troubleshooting"]
```

- `sso-web-oidc-login`: you register app1 with one exact redirect URI and PKCE, sign in, and read the ID
  token (Parts 2 to 5).
- `sso-web-tokens`: api1 checks access tokens with the key set, issuer and audience, and a lever changes
  the token lifetime (Parts 6, 7 and 9). The machine-to-machine side of Part 8 is Part 6 of that lab, in the `sso-web` series: a service-account client calling api1.
- `sso-web-logout`: back-channel logout, and the token that outlives it (Part 9).
- `sso-reading-saml`: the same job done with SAML.

## Reference

- [RFC 6749: The OAuth 2.0 Authorization Framework](https://www.rfc-editor.org/rfc/rfc6749.html): §1.1 roles,
  §1.4 access tokens, §1.5 refresh tokens, §2.1 confidential and public clients, §2.3.1 client passwords (Basic header or body), §3.3 scope (and a
  different scope granted), §4.1 the authorization code grant, §4.4 the client credentials grant
  (confidential clients only, no refresh token, §4.4.3), §10.12 CSRF and state
- [RFC 6750: Bearer Token Usage](https://www.rfc-editor.org/rfc/rfc6750.html): §1.2 bearer tokens, §2.1 the
  Authorization header, §3 and §3.1 (no error code for a request with no credentials), `WWW-Authenticate` and the `invalid_request` and `invalid_token` errors
- [RFC 7636: PKCE](https://www.rfc-editor.org/rfc/rfc7636.html): §4.1 the code verifier, §4.2 S256 and "must
  use S256", §4.6 the server's check
- [RFC 9700: OAuth 2.0 Security Best Current Practice](https://www.rfc-editor.org/rfc/rfc9700.html): §2.1 exact
  redirect URI matching and CSRF, §2.1.1 PKCE, §2.1.2 no implicit grant, §2.2.1 sender-constrained access
  tokens, §2.2.2 refresh tokens of public clients, §2.5 client authentication, §2.3 audience-restricted access tokens, §2.4 no resource owner password credentials grant
- [RFC 7519: JSON Web Token](https://www.rfc-editor.org/rfc/rfc7519.html): claims, `iss`, `sub`, `aud`,
  `exp`, `iat`
- [RFC 7515: JSON Web Signature](https://www.rfc-editor.org/rfc/rfc7515.html): §4.1.4 `kid`, §7.1 the compact
  serialization (three base64url parts)
- [RFC 7517: JSON Web Key](https://www.rfc-editor.org/rfc/rfc7517.html): §4.2 `use`, §4.5 `kid`, §5 key sets
- [RFC 8725: JSON Web Token Best Current Practices](https://www.rfc-editor.org/rfc/rfc8725.html): §3.1
  and §3.2 algorithm checks, §3.8 issuer, §3.9 audience
- [RFC 9207: OAuth 2.0 Authorization Server Issuer Identification](https://www.rfc-editor.org/rfc/rfc9207.html):
  the `iss` parameter in the authorization response (Part 2)
- [RFC 6749](https://www.rfc-editor.org/rfc/rfc6749.html) more sections: §1 the problems of sharing a password
  with a third-party app, OAuth 2.0 not backward compatible with OAuth 1.0; header (D. Hardt, editor,
  October 2012); §1.3.1 why the code (client authentication, token not through the browser); §1.3.2 the
  implicit grant's trade-off; §4.1.2 and §10.5 short-lived, single-use codes (10 minutes at most
  recommended); §10.4 refresh tokens bound to the client, and rotation that reveals a stolen token
- [RFC 9700](https://www.rfc-editor.org/rfc/rfc9700.html) more sections: §2.1.2 why the implicit grant is out
  (leakage, replay, no sender constraint), §2.4 why the password grant is out (credentials exposed to the
  client, not designed for two-factor authentication)
- [RFC 7636 §1 and §7.2](https://www.rfc-editor.org/rfc/rfc7636.html#section-1): authors and date (September
  2015), the code interception attack on apps sharing a custom address scheme, secrets in app binaries not
  confidential, the plain method only for compatibility
- [RFC 9207 §1 and §2.4](https://www.rfc-editor.org/rfc/rfc9207.html): authors and date (March 2022), no issuer
  in the RFC 6749 authorization response, simple string comparison
- [RFC 7519 §1](https://www.rfc-editor.org/rfc/rfc7519.html#section-1): authors and date (May 2015), a compact
  format for headers and query parameters, the pronunciation "jot"
- [RFC 8725 §2.1, §2.7 and §2.8](https://www.rfc-editor.org/rfc/rfc8725.html#section-2.1) (February 2020): the
  none algorithm, the switch from an RSA signature to an HMAC, substitution and cross-JWT confusion
- [OpenID Connect Core 1.0 §10.1.1](https://openid.net/specs/openid-connect-core-1_0.html): rotation of
  asymmetric signing keys; the authors on its title page
- [OpenID Connect Back-Channel Logout 1.0 §1 and §2.4](https://openid.net/specs/openid-connect-backchannel-1_0.html):
  authors, reliability against reachability, no nonce in a logout token
- [OAuth.net: Introduction](https://oauth.net/about/introduction/): OAuth began around November 2006
  (Cook, Twitter, Ma.gnolia), the implementer Google group of April 2007, the Core 1.0 final draft of October 3, 2007
- [RFC 5849](https://www.rfc-editor.org/rfc/rfc5849.html): OAuth 1.0 published April 2010 as informational,
  not produced by the OAuth Working Group, transferred to the IETF for change control
- [Hammer, E., OAuth 2.0 and the Road to Hell, 26 July 2012 (archived)](https://web.archive.org/web/20130325140509/http://hueniverse.com/2012/07/oauth-2-0-and-the-road-to-hell/):
  his resignation as lead author and editor, his name withdrawn, the web and enterprise conflict
- [OpenID Foundation: The OpenID Foundation Launches the OpenID Connect Standard](https://openid.net/the-openid-foundation-launches-the-openid-connect-standard/)
  (26 February 2014): membership ratified OpenID Connect
- [RFC 7662: OAuth 2.0 Token Introspection](https://www.rfc-editor.org/rfc/rfc7662.html): §1 why introspection (editor J. Richer, October 2015), §2.1 the request
  and its authentication, §2.2 `active` and nothing more for an inactive token, §4 caching trade-offs
- [RFC 7009: OAuth 2.0 Token Revocation](https://www.rfc-editor.org/rfc/rfc7009.html): §2 the revocation
  endpoint, §2.1 the request
- [RFC 8705: OAuth 2.0 Mutual-TLS Client Authentication and Certificate-Bound Access Tokens](https://www.rfc-editor.org/rfc/rfc8705.html):
  §2 `tls_client_auth` and `self_signed_tls_client_auth`, §3 and §3.1 `cnf` with `x5t#S256`, §3.3 the
  discovery field
- [RFC 9449: OAuth 2.0 Demonstrating Proof of Possession (DPoP)](https://www.rfc-editor.org/rfc/rfc9449.html):
  §4.2 the proof (`dpop+jwt`, `jti`, `htm`, `htu`, `iat`, `ath`), §5 `token_type` DPoP, §6.1 `cnf` with
  `jkt`, §7.1 the DPoP authorization scheme, §11.1 proof replay
- [RFC 10017: OAuth 2.0 for Browser-Based Applications](https://www.rfc-editor.org/rfc/rfc10017.html) (BCP 212,
  August 2026): §5.1.4 proxying requests via the browser, §6.1 backend for frontend and §6.1.3.2 its
  cookies, §6.2 token-mediating backend, §6.3 browser-based client
- [RFC 9068: JWT Profile for OAuth 2.0 Access Tokens](https://www.rfc-editor.org/rfc/rfc9068.html): §2.1
  `typ` `at+jwt`, §2.2 `client_id` and `sub` for a client acting for itself, §4 validation
- [OpenID Connect Core 1.0](https://openid.net/specs/openid-connect-core-1_0.html): §1 OIDC on OAuth 2.0,
  §2 the ID token, §3.1 the code flow, §3.1.2.1 nonce, §3.1.3.6 `at_hash`, §3.1.3.7 ID token validation,
  §5.4 the profile and email scopes, §9 client authentication methods (`client_secret_jwt`,
  `private_key_jwt`), §5.7 `iss` plus `sub` as the only unique identifier
- [OpenID Connect Discovery 1.0](https://openid.net/specs/openid-connect-discovery-1_0.html): §4 the
  discovery document and its fields
- [OpenID Connect RP-Initiated Logout 1.0](https://openid.net/specs/openid-connect-rpinitiated-1_0.html),
  [Front-Channel Logout 1.0](https://openid.net/specs/openid-connect-frontchannel-1_0.html) and
  [Back-Channel Logout 1.0](https://openid.net/specs/openid-connect-backchannel-1_0.html): the three
  kinds of logout; §2, §3 and §4.1 of Front-Channel Logout (the `iframe`s, `iss` and `sid`, and
  third-party content blocking); §2.4 and §2.5 of Back-Channel Logout, the logout token and its delivery
- [Keycloak Server Administration Guide](https://www.keycloak.org/docs/latest/server_admin/index.html):
  OIDC clients, client scopes, session and token timeouts, back-channel logout URL, key rotation
- [Keycloak: configuring the hostname](https://www.keycloak.org/server/hostname): a fixed front-end
  hostname and dynamic back-channel addresses
- [mod_auth_openidc wiki](https://github.com/OpenIDC/mod_auth_openidc/wiki) and its
  [sample configuration](https://github.com/OpenIDC/mod_auth_openidc/blob/master/auth_openidc.conf): the RP
  (app1) and `AuthType oauth20` resource server (api1) settings, `OIDCOAuthVerifyJwksUri`,
  `OIDCOAuthIntrospectionEndpoint`, `OIDCInfoHook`
- sso-web lab runs (PYITE, Dec 2026, Keycloak 26.8.4, Apache 2.4.72): alice's and bob's sign-in hops and
  claims from `pyite-sso-walk`, the discovery document and key set, app1's client record, api1's answers,
  the realm's token lifetime, the lifetime lever run (60 s and 300 s), the admin logout's 204; and a
  trial run on the sso-web topology after sso-web-tokens (Dec 25): the discovery document's grant,
  authentication, DPoP and mTLS fields, the access token's header, introspection before and after an
  admin logout, and the service-account client batch1 with its token and api1's answer
