# Single sign-on: one sign-in for many apps

## Introduction

**What single sign-on is.** **Single sign-on (SSO)** moves sign-in out of every app and into one
service, the **identity provider (IdP)**. A person signs in there once. Each app then accepts a signed
answer from the IdP about who the person is, instead of showing a password form of its own. OpenID
Connect calls such an app a relying party, and the Security Assertion Markup Language (SAML) calls it a
service provider (OpenID Connect Core §1.2; SAML 2.0 Glossary).

**The problem it solves.** Kerberos solved sign-in for computers inside one office network. This module solves it for web
applications, which people reach with a browser, from anywhere, often across company boundaries.

**Why it took a protocol.** Inside one web domain, apps can share one sign-in cookie. Between domains
they can't: browser cookies are never sent from one Domain Name System (DNS) domain to another, so a
session set at Harbor's site means nothing at a partner's. The SAML Technical Overview calls this
multi-domain single sign-on. Vendors filled the gap with protocols of their
own, and those are impractical between partners whose systems differ. SAML's answer was a standard,
vendor-independent grammar and protocol for the IdP's signed answer ([SAML Technical Overview §2.1](https://docs.oasis-open.org/security/saml/Post2.0/sstc-saml-tech-overview-2.0.html)).

**Where it came from.** SAML came from the OASIS Security Services Technical Committee (OASIS is the
Organization for the Advancement of Structured Information Standards), which was
launched in January 2001 ([OASIS FAQ](https://www.oasis-open.org/committees/security/faq.php)). OASIS announced that its members had approved
SAML 1.0 as an OASIS Open Standard on 6 November 2002 ([OASIS press release, 6 November 2002](https://www.oasis-open.org/?p=3783)).

Open Authorization (OAuth) began around November 2006, while Blaine Cook was working on the Twitter OpenID implementation; he
and others concluded that there was no open standard for API access delegation ([OAuth.net, Introduction](https://oauth.net/about/introduction/)).
OAuth 2.0 was published as Request for Comments (RFC) 6749 in October 2012 ([RFC 6749](https://www.rfc-editor.org/rfc/rfc6749.html)).
The OpenID Foundation announced on 26 February 2014 that its membership had ratified OpenID Connect, which builds on
OAuth 2.0 ([OpenID Foundation, 26 February 2014](https://openid.net/the-openid-foundation-launches-the-openid-connect-standard/)). So the two come from different groups
and different years: SAML 1.0 is more than eleven years older than OpenID Connect.

**Where it's used today.** Google's OAuth 2.0 sign-in conforms to the OpenID Connect specification and is
OpenID Certified ([Google Identity: OpenID Connect](https://developers.google.com/identity/openid-connect/openid-connect)).
Microsoft Entra ID accepts SAML 2.0 requests for single sign-on to cloud services
([Microsoft Learn: Single sign-on SAML protocol](https://learn.microsoft.com/en-us/entra/identity-platform/single-sign-on-saml-protocol)),
and OpenID Connect for single sign-on between OAuth-enabled apps
([Microsoft Learn: OpenID Connect on the Microsoft identity platform](https://learn.microsoft.com/en-us/entra/identity-platform/v2-protocols-oidc)).

The lab's IdP, Keycloak, is open source. Bill Burke and Stian Thorgersen created it in 2014, and in April 2023
the Cloud Native Computing Foundation (CNCF) accepted it as an incubating project. The CNCF's announcement
lists organizations that have used it in production, among them Accenture, Cisco and Hitachi ([CNCF blog, Keycloak
joins CNCF as an incubating project](https://www.cncf.io/blog/2023/04/11/keycloak-joins-cncf-as-an-incubating-project/)).

**Where this lesson fits.** This is the first lesson of the single sign-on module, which follows the
Active Directory module `id-ad`. It gives the whole picture in plain words: who trusts whom, the
sessions, the two protocols, the directory behind the IdP, second factors, and running the IdP.
`sso-reading-oauth-oidc` and `sso-reading-saml` then take each protocol message by message, the `sso-web`
series builds everything on one topology, starting with `sso-web-oidc-login`, and `sso-troubleshooting`
closes the module with tickets.

## Before you start

This module builds on lessons you have already done, and doesn't teach them again:

- `ad-primer`: one directory for a whole office, and what a domain controller does. You ran it in
  `id-ad`.
- `ldap-primer`: a directory as a tree of entries, and the two questions "who are you?" and "what may
  you do?". You ran OpenLDAP in `id-ldap`.
- `krb-primer`: tickets from a trusted third party, so that a password isn't sent to every server.

You should also know what a web request, a redirect and a cookie are, and that a signature made with a
private key is checked with the matching public key.

## The big picture

Harbor Logistics has an intranet app (app1), an expenses app (app2) and an orders API (api1). Picture
each one with its own user list and its own password form. Alice has three passwords to remember. When
she leaves the company, someone has to remember to remove her from three places. Each app stores
password hashes, and each one is a place they can leak from.

**Single sign-on (SSO)** moves sign-in to one service. Alice signs in there once, and every app accepts
what that service says about her instead of checking a password itself. That service is the **identity
provider (IdP)**. In the lab it is Keycloak 26.8.4, with one realm
(Keycloak's word for one set of users and apps), `harbor`, holding the office's people, groups and
apps.

```mermaid
flowchart LR
  B["alice's browser"] -->|"1. opens app1"| A1["app1 (intranet)<br/>OpenID Connect"]
  A1 -->|"2. sends her to sign in"| K["idp: Keycloak<br/>realm harbor"]
  K -->|"3. signed answer: this is alice"| A1
  B -.->|"later: opens app2"| A2["app2 (expenses)<br/>SAML"]
  A2 -.->|"Keycloak already knows her"| K
  K --> L["ldap1<br/>office directory"]
  A1 -->|"calls with alice's token"| API["api1 (orders API)"]
```

The rest of this lesson takes that picture apart: who trusts whom, which sessions exist, how messages
travel, the two protocols, the directory behind Keycloak, second factors, and what it takes to run
Keycloak itself.

## Concepts for this lesson

| Term | What it is |
|---|---|
| **identity provider (IdP)** | the service people sign in to; it tells apps who they are with a signed message. Here `idp`, Keycloak |
| **relying party (RP)** | an app that relies on an IdP's answer instead of checking a password, in OpenID Connect words (OpenID Connect Core §1.2). Here `app1` |
| **service provider (SP)** | the same role in SAML words (SAML 2.0 Glossary). Here `app2` |
| **federation** | an agreement, set up in advance, that lets one party accept identities another party checked |
| **session** | what lets a browser stay signed in between page loads: a cookie the browser sends, and the state on the server behind it |
| **front channel** | a message carried by the browser, from one site to another, as a redirect or a form |
| **back channel** | a message one server sends straight to another, without the browser |
| **redirect URI** | the address at the app where the IdP sends the browser back with its answer |
| **audience** | the app or API a signed message is meant for, written in the message itself |
| **multi-factor authentication (MFA)** | signing in with more than one kind of proof, such as a password and a code from a phone |
| **identity brokering** | an IdP that hands sign-in on to another IdP and turns its answer into its own, as for a partner company |
| **event** | a record the IdP keeps of a sign-in, a failure or an administrator's change, for audit and troubleshooting |
| **brute-force detection** | counting failed sign-ins per account and locking the account for a while after too many |

## Part 1 — One sign-in, many apps

**The plain idea.** Think of a hotel. The front desk checks your passport once and gives you a key card.
The pool, the gym and your room don't ask for the passport again: they trust the card, because they
trust the desk that issued it. An IdP is the front desk; the apps are the doors.

Two words name the doors. In OpenID Connect (OIDC), an app that relies on the IdP is a **relying party
(RP)**. In the Security Assertion Markup Language (SAML), it is a **service provider (SP)**. Same job, two
vocabularies (OpenID Connect Core §1.2; SAML 2.0 Glossary). In the lab, app1 is an RP and app2 is an
SP.

Directories alone don't get you there. In `id-ldap` srv1's System Security Services Daemon (SSSD) checked alice's password with a bind to
the directory: one password everywhere, but every server that checks it that way sees it, and each could
leak it. With
SSO, the password goes to one place only.

The mechanism is the same in both. The app doesn't show a password form. It sends the browser to the IdP
with a request: "please tell me who this is, and send the answer to this address of mine." The IdP signs
the person in, then sends the browser back to the app with an answer the app can check. The app never
sees the password.

Here is alice's real sign-in to app1, as ws1's scripted browser `pyite-sso-walk` printed it in the lab.
The web addresses are long, so the card names each one by its path.

```show
title: "alice signs in to app1"
text: "Step through the five page loads of a real sign-in: app1 sends alice away, Keycloak signs her in, and sends her back with a code."
simplifies: "Addresses are cut to their path, and long values to their first characters as the walk prints them. The request app1 makes to Keycloak behind the scenes, between steps 4 and 5, is in Part 4."
scene:
  type: ladder
  from: "sso-web-oidc-login, pyite-sso-walk on ws1, Keycloak 26.8.4, mod_auth_openidc"
  parties: [{browser: "alice's browser"}, {app1: "app1 (RP)"}, {idp: "Keycloak (IdP)"}]
simulate:
  - caption: "alice opens app1's /whoami page. She has no app1 session, so app1 answers 302 Found: go to Keycloak's sign-in address, with a request for a sign-in."
    send:
      - {from: browser, to: app1, label: "GET /whoami"}
      - {from: app1, to: browser, label: "302 → Keycloak /auth", at: 0.8,
         pdu: {proto: HTTP 302 Found, client_id: app1, response_type: code, scope: openid profile email}}
  - caption: "The browser follows the redirect. Keycloak doesn't know this browser yet, so it shows its sign-in form: 200 OK."
    send:
      - {from: browser, to: idp, label: "GET /auth?client_id=app1…"}
      - {from: idp, to: browser, label: "200 OK: the sign-in form", at: 0.8}
  - caption: "alice types her user name and password into Keycloak's form, not app1's. Keycloak checks them and answers 302: back to app1's redirect address, with a one-time code."
    send:
      - {from: browser, to: idp, label: "POST …/authenticate (alice)"}
      - {from: idp, to: browser, label: "302 → app1 /redirect_uri?code=…", at: 0.8,
         pdu: {proto: HTTP 302 Found, code: 5d628161…, state: Jt8v3D0h…}}
    mark: {idp: "alice signed in"}
  - caption: "The browser delivers the code to app1. app1 trades it for tokens with Keycloak directly, makes its own session, and sends alice back to the page she wanted."
    send:
      - {from: browser, to: app1, label: "GET /redirect_uri?code=…"}
      - {from: app1, to: browser, label: "302 → /whoami", at: 0.8}
    mark: {app1: "alice signed in"}
  - caption: "Outcome: 200 OK, and the page says user: alice. app1 knows who she is, from Keycloak's signed answer, without ever seeing her password."
    send:
      - {from: browser, to: app1, label: "GET /whoami"}
      - {from: app1, to: browser, label: "200 OK  user: alice", at: 0.8}
```

The prize is not only fewer passwords. There is one place to switch a person off, one place to require a
second factor, and one log of who signed in where.

```quiz
question: "app1 and app2 both use Keycloak. alice changes her password in Keycloak. What must app1 and app2 do?"
choices:
  - text: "Nothing: neither app ever held her password"
    correct: true
    why: "The apps only accept Keycloak's signed answer; the password is checked at Keycloak alone."
  - text: "Each app must sync the new password hash from Keycloak"
    why: "That is the problem SSO removes: the apps keep no password at all."
  - text: "app1 must be updated, app2 not, because SAML apps keep their own copy"
    why: "Both protocols work the same way here: only the IdP checks the password."
```

```quiz
question: "alice leaves Harbor Logistics on Friday. With SSO, what is the one change that stops her signing in to app1, app2 and anything else that uses Keycloak?"
choices:
  - text: "Disable her account at the identity provider, or in the directory behind it"
    correct: true
    why: "Every app asks Keycloak, so one switch covers them all. Sessions she already holds at an app live on until they end: Part 3 and sso-web-logout deal with those."
  - text: "Delete her from each app's user list"
    why: "The apps behind SSO keep no password list of their own; that per-app work is what SSO removes."
  - text: "Change the client secret of every app"
    why: "A client secret proves the app to Keycloak. It says nothing about alice."
```

<details class="deeper"><summary>Going deeper: what single sign-on puts in one basket</summary>

SSO gathers sign-in into one place, and that cuts both ways.

**What gets better.** One password form to protect, so a second factor, a lockout rule or a password
policy is set once and covers every app. One place to switch a person off. One record of who signed in
where, if the IdP keeps one (Part 9). The apps hold no password hashes, so a break-in at app2 doesn't leak
passwords.

**What gets riskier.** One stolen account now opens every app that trusts the IdP, and an attacker who
takes over the IdP itself can sign in as anyone. The IdP is also a single point of failure: when it is
down, nobody can start a new sign-in anywhere, although sessions apps already hold carry on (Part 3).

**SSO is not "the same password everywhere".** Some offices sync one password into many systems, so
alice types the same password into ten forms. That is easier to remember, but each of the ten systems
sees the password and could leak it. With SSO the apps never see it: only the IdP does, and the apps get
a signed answer instead.

The rest of this lesson, and Part 9 most of all, is about getting the first list without paying too much
for the second.

</details>

## Part 2 — Federation: who trusts whose key

**The plain idea.** The pool trusts your key card because the hotel programmed its lock to accept cards
from that desk. Nobody at the pool checks your passport. What matters is that the lock and the desk
agreed beforehand.

That agreement is **federation**. It has two halves, both set up before anyone signs in:

1. **The IdP knows the app.** Keycloak keeps a **client** entry for each app: its name, the exact
   addresses its answers may go to, and for app1 a shared secret. An unknown app gets nothing.
2. **The app knows the IdP's public key.** Keycloak signs every answer with its private key. The app
   checks the signature with the matching public key. A forged answer, or one changed on the way, fails.

The trust runs one way per message: the app trusts what the IdP signs. The key never travels with the
answer for the app to believe; the app must get it from somewhere it already trusts.

How each app gets the key differs by protocol. app1 (OIDC) reads Keycloak's **discovery document**, a
JavaScript Object Notation (JSON) file at a fixed path, which names the address of the key set. app2
(SAML) holds a copy of Keycloak's **metadata**, an Extensible Markup Language (XML) file with Keycloak's
certificate in it. Both are real outputs from the lab, shown here.

```show
title: "Where app1 finds Keycloak's keys"
text: "Step through the discovery document app1 reads at start, then the key set it names."
simplifies: "Seven fields of the discovery document were picked with jq; the real one has many more. Each key is cut to four fields; the key material itself is left out."
scene:
  type: terminal
  host: "root@ws1"
  prompt: "$"
  from: "sso-web-oidc-login and sso-web-tokens, ws1, Keycloak 26.8.4"
simulate:
  - caption: "The discovery document, at /.well-known/openid-configuration under the realm's address. The issuer is the name every token from this realm carries."
    run:
      cmd: "curl -s http://idp:8080/realms/harbor/.well-known/openid-configuration | jq '{issuer, jwks_uri}'"
      out: |
        {
          "issuer": "http://sso-web--idp--8080.localhost:8081/realms/harbor",
          "jwks_uri": "http://idp:8080/realms/harbor/protocol/openid-connect/certs"
        }
      hl: {"\"issuer\"": info}
  - caption: "jwks_uri is the address of the key set. An app that trusts this document trusts the keys at that address."
    run: {hl: {"jwks_uri": ok}}
  - caption: "The key set. Each key has a key ID, kid. The one with use sig and alg RS256 is the one Keycloak signs tokens with."
    run:
      cmd: "curl -s http://idp:8080/realms/harbor/protocol/openid-connect/certs | jq '.keys[] | {kid, alg, use}'"
      out: |
        {
          "kid": "N8I6A7SJhvs-LHtUuFPagRUiD0CjFK5u3tz3VQX4q14",
          "alg": "RSA-OAEP",
          "use": "enc"
        }
        {
          "kid": "CCaNkFbiBk9LMZaGs86L5w6z4T3xDcNrh0kGPKtwUzQ",
          "alg": "RS256",
          "use": "sig"
        }
      hl: {"\"use\": \"sig\"": ok}
  - caption: "Outcome: app1 trusts one thing set up in advance, the realm's address. Everything else, the keys included, it learns from there."
    run: {hl: {"CCaNkFbiBk9LMZaGs86L5w6z4T3xDcNrh0kGPKtwUzQ": ok}}
```

Keys change. When Keycloak gets a new signing key, an OIDC app finds it the next time it reads the key
set. A SAML app with a copy of the metadata keeps trusting the old certificate until someone gives it the
new metadata. `sso-reading-saml` comes back to this.

```quiz
question: "An attacker builds a page that sends app1 a made-up answer saying 'this is the admin', signed with the attacker's own key. What stops it?"
choices:
  - text: "app1 checks the signature with Keycloak's public key, from the realm's key set, and it doesn't match"
    correct: true
    why: "Only Keycloak holds the private key that matches the keys app1 trusts; any other signature fails."
  - text: "The browser refuses to deliver answers that aren't from Keycloak"
    why: "The browser carries whatever it is given; checking is the app's job."
  - text: "Nothing: any signed answer is accepted"
    why: "A signature only means something when it is checked against a key you already trust."
```

```quiz
question: "Keycloak starts signing with a new key. app1 (OIDC) keeps working, but app2 (SAML) refuses every sign-in. What is the most likely reason?"
choices:
  - text: "app2 holds a copy of Keycloak's metadata with the old certificate, and nobody gave it the new one"
    correct: true
    why: "app1 reads the key set from Keycloak and finds the new kid; app2 trusts only the certificate in its saved copy of the metadata."
  - text: "SAML can't use RSA keys"
    why: "Keycloak signs SAML with RSA keys too; app2 just has the wrong one."
  - text: "app1 doesn't check signatures, so it never noticed"
    why: "app1 checks every ID token's signature; it found the new key in the key set."
```

<details class="deeper"><summary>Going deeper: an IdP that trusts another IdP (identity brokering)</summary>

Federation doesn't stop at apps. An IdP can itself be the relying party of another IdP. Keycloak calls
this **identity brokering**: Keycloak can delegate authentication to one or more other identity providers, which
may speak OpenID Connect or SAML (Keycloak Server Administration Guide, core concepts and identity
brokering).

A common case: Harbor works with a partner company that has its own IdP. Instead of making accounts for
the partner's staff, Harbor's Keycloak adds the partner's IdP as an identity provider. A partner user
picks it on Harbor's sign-in page, signs in at home, and the partner's IdP sends Keycloak a signed answer.
Keycloak checks it with the partner's key, then signs its own answer for app1. app1 still trusts only
Harbor's Keycloak; it never learns the partner's key.

The trust is now a chain, and each link needs the same care as Part 2's: Keycloak holds the partner's key
and the exact addresses, and decides what a partner user may become. Mapping "anyone the partner signs in"
straight onto Harbor's admin role would hand the partner's IdP the keys to Harbor's apps. In Keycloak that
choice sits in the identity provider's mappers and its first-login flow, which runs the first time a
brokered user arrives.

</details>

## Part 3 — Two kinds of session

**The plain idea.** After you sign in, nothing asks for your password on every page. Something
remembers you: a **session**, kept as a cookie in the browser that points to state on a server. With
SSO there isn't one session but several, one per site.

- **Keycloak's session** says "this browser signed in to the realm". Its cookies belong to Keycloak's
  address. When alice opens a second app, that app sends her to Keycloak, the browser sends Keycloak's
  cookies, and Keycloak answers without showing the form again. That is the "single" in single sign-on
  (Keycloak Server Administration Guide, SSO protocols).
- **Each app's own session** says "this browser is alice, here". app1 and app2 each set their own cookie
  after they accept Keycloak's answer. Later page loads on that app never involve Keycloak at all.

The realm in the lab sets how long Keycloak's session lives: `ssoSessionIdleTimeout` 1800 seconds (30
minutes without use) and `ssoSessionMaxLifespan` 36000 seconds (10 hours at most), read with `kcadm.sh`
on idp in `sso-web-tokens`. Each app's session has its own timers, set in the app.

The card follows the cookies of the real sign-ins, by name.

```show
title: "Whose cookie is whose"
text: "Step through the cookies set during alice's sign-in to app1 and carol's to app2."
simplifies: "Cookie values are left out; the walk prints only names. A name with a minus sign in front is one the site deleted."
scene:
  type: table
  from: "sso-web-oidc-login and sso-web-saml, pyite-sso-walk on ws1"
tables:
  cookies:
    columns: [cookie, set by, what it is]
    rows: []
simulate:
  - caption: "app1 sends alice away and sets a short-lived cookie that remembers the request it made."
    tables: {cookies: {set: [["mod_auth_openidc_state_…", app1, "app1's pending request"]]}}
  - caption: "Keycloak shows the form and sets cookies for this one sign-in attempt."
    tables: {cookies: {set: [["AUTH_SESSION_ID", Keycloak, "this sign-in attempt"]]}}
  - caption: "alice's password is right. Keycloak sets the cookies of its own session: the realm now knows this browser."
    tables: {cookies: {set: [["KEYCLOAK_IDENTITY", Keycloak, "Keycloak's session"], ["KEYCLOAK_SESSION", Keycloak, "Keycloak's session"]]}}
    mark: {cookies: {KEYCLOAK_IDENTITY: ok, KEYCLOAK_SESSION: ok}}
  - caption: "app1 accepts the answer, deletes its pending-request cookie and sets its own session cookie."
    tables: {cookies: {del: ["mod_auth_openidc_state_…"], set: [["mod_auth_openidc_session", app1, "app1's own session"]]}}
    mark: {cookies: {mod_auth_openidc_session: ok}}
  - caption: "In a separate run carol signs in to app2, the SAML app. app2 sets mellon-cookie, its own session."
    tables: {cookies: {set: [["mellon-cookie", app2, "app2's own session"]]}}
    mark: {cookies: {mellon-cookie: ok}}
  - caption: "Outcome: one session at the IdP, one per app. Signing out of one doesn't end the others by itself: that is the job of logout, in sso-web-logout."
```

That last point surprises people. If app1's session ends, Keycloak's session may still be alive, so the
next visit to app1 signs alice straight back in. Ending a session everywhere takes logout messages between
Keycloak and the apps, covered in `sso-reading-oauth-oidc` and run in `sso-web-logout`.

```quiz
question: "alice signed in to app1 an hour ago, and Keycloak's idle timeout is 30 minutes. She hasn't used app1 since. She now opens app2 for the first time. What happens?"
choices:
  - text: "Keycloak shows the sign-in form, because its own session has expired"
    correct: true
    why: "app2 sends her to Keycloak, and after 30 idle minutes Keycloak no longer has a session for her browser."
  - text: "app2 lets her straight in, because she is signed in to app1"
    why: "app2 can't see app1's cookie; it relies only on Keycloak, and Keycloak's session is gone."
  - text: "app2 asks app1 whether she is signed in"
    why: "Apps don't ask each other; each one asks the IdP."
```

```quiz
question: "alice deletes the mod_auth_openidc_session cookie in her browser, but not Keycloak's cookies, and reloads app1 within a few minutes. What does she see?"
choices:
  - text: "app1's page again, after a quick trip to Keycloak and back without the form"
    correct: true
    why: "app1 no longer knows her, so it sends her to Keycloak; Keycloak's session is alive, so it answers with a new code at once."
  - text: "Keycloak's sign-in form"
    why: "The form appears only when Keycloak has no session for the browser, and hers is still alive."
  - text: "An error, because app1's session is broken"
    why: "No session at app1 just means a new sign-in, which Keycloak's session makes invisible."
```

## Part 4 — Front channel and back channel

**The plain idea.** Messages in a sign-in travel two ways. Some are carried by the browser, like a note
you hand from one office to another: the **front channel**. Others go straight from one server to the
other, like a phone call between the offices: the **back channel**.

The front channel is a redirect (an HTTP 302 with a new address) or a form the browser posts. It works
across any network the browser can reach, but anything in it passes through the browser and can be seen
in its history, its address bar or its extensions. The back channel needs the two servers to reach each
other, and it keeps its contents out of the browser.

The lab shows both in Keycloak's own discovery document. The addresses the browser uses are on the page
origin `http://sso-web--idp--8080.localhost:8081`, through PYITE's web proxy. The addresses app1 uses
itself are on `http://idp:8080`, Keycloak's name inside the lab network:

| Endpoint (discovery document) | Address in the lab | Channel |
|---|---|---|
| `authorization_endpoint` | `http://sso-web--idp--8080.localhost:8081/…/auth` | front: the browser goes there |
| `token_endpoint` | `http://idp:8080/…/token` | back: app1 calls it |
| `jwks_uri` | `http://idp:8080/…/certs` | back: app1 and api1 fetch keys |

```show
title: "The code goes through the browser, the tokens don't"
text: "Step through the end of alice's sign-in again, now with the call app1 makes to Keycloak itself."
simplifies: "The token request and its answer are drawn from the OpenID Connect code flow and app1's settings; the walk on ws1 can't see them, because they don't pass through the browser."
scene:
  type: ladder
  from: "sso-web-oidc-login, pyite-sso-walk on ws1 and app1's mod_auth_openidc settings"
  parties: [{browser: "alice's browser"}, {app1: "app1"}, {idp: "Keycloak"}]
simulate:
  - caption: "Front channel: Keycloak hands the browser a redirect to app1 with a one-time code. The code is in the address, so it is in the browser's history."
    send:
      - {from: idp, to: browser, label: "302 → app1 /redirect_uri?code=…", color: "#e8590c"}
  - caption: "Front channel: the browser delivers the code to app1."
    send:
      - {from: browser, to: app1, label: "GET /redirect_uri?code=…", color: "#e8590c"}
  - caption: "Back channel: app1 sends the code to Keycloak's token endpoint, http://idp:8080, with its own client secret. The browser is not involved."
    send:
      - {from: app1, to: idp, label: "POST /token (code + app1's secret)", color: "#1c7ed6"}
  - caption: "Back channel: Keycloak answers with alice's ID token and access token, straight to app1."
    send:
      - {from: idp, to: app1, label: "ID token, access token", color: "#2b8a3e"}
    mark: {app1: "holds the tokens"}
  - caption: "Outcome: the browser only ever carried a short-lived code that is useless without app1's secret. The tokens themselves never passed through it."
```

SAML uses both channels too. Its usual way sends the whole signed answer through the browser in a form. The
lab's app2 uses another way, where the browser carries only a reference and app2 fetches the answer from
Keycloak over the back channel. `sso-reading-saml` explains why.

```quiz
question: "Why does app1 exchange the code for tokens over the back channel instead of having Keycloak put the tokens in the redirect?"
choices:
  - text: "A redirect's address ends up in the browser's history and logs; a back-channel call keeps the tokens out of the browser"
    correct: true
    why: "Only the short-lived code passes through the browser, and the code is useless without app1's secret."
  - text: "Redirects can't carry long values"
    why: "Length is not the reason; the code flow keeps tokens away from the browser by design."
  - text: "The browser can't reach Keycloak"
    why: "It can: it just signed in there. The token call is app1's, not the browser's."
```

```quiz
question: "In sso-web-logout, app1's access log shows POST /redirect_uri?logout=backchannel from 10.50.0.10, with the user agent Apache-HttpClient (Java). Which channel is that?"
choices:
  - text: "The back channel: Keycloak (10.50.0.10 is idp) called app1 itself"
    correct: true
    why: "A Java HTTP client from Keycloak's address is a server talking to a server; no browser was involved."
  - text: "The front channel: a browser posted a form"
    why: "A browser would show its own user agent and the learner's address, not Keycloak's."
  - text: "Neither: logout doesn't use channels"
    why: "Logout messages use the same two channels as sign-in; this one is back-channel logout."
```

<details class="deeper"><summary>Going deeper: why one Keycloak has two addresses in the lab</summary>

The discovery document in the table above gives two different addresses for the same server. That is on
purpose, and real deployments do the same.

The browser must reach Keycloak at an address that works from the learner's machine: the page origin
`http://sso-web--idp--8080.localhost:8081`, through PYITE's web proxy. The apps reach Keycloak inside the
lab network, as `http://idp:8080`. Keycloak's `hostname` option sets the address "at which the server is
exposed", the front end, and that address is also what goes into the `issuer` of every token. Keycloak
warns that leaving it unset can lead to tokens "issued by a fraudulent issuer", because the address would
then come from whatever the request says (Keycloak, Configuring the hostname).

The lab's idp node sets `KC_HOSTNAME` to the page origin and `KC_HOSTNAME_BACKCHANNEL_DYNAMIC` to `true`.
That second option "enables dynamic resolving of backchannel URLs": a server-to-server request to
`idp:8080` gets back-channel addresses on `idp:8080`, such as the `token_endpoint` and `jwks_uri` above.
In an office the pattern is the same: a public name for browsers, and often an internal name for the apps.
The issuer must stay one fixed value, because every app compares it character by character.

</details>

## Part 5 — Exact addresses and audiences

**The plain idea.** If the front desk would hand your key card to anyone who said "send it to room
whatever I tell you", the card is only as safe as the person asking. Two checks close that gap.

**Exact redirect URIs.** The answer Keycloak sends goes to a redirect address, a Uniform Resource
Identifier (URI) the app names in its request. If Keycloak accepted any address, a request naming an
attacker's site would deliver the code there, the one
Part 4 showed being exchanged for tokens. So Keycloak sends codes only to an address registered for
that client, compared character by character. The OAuth 2.0 Security Best Current Practice, Request for
Comments (RFC) 9700 §2.1, requires exact string matching.

In `sso-web-oidc-login` a lever tries three
addresses: the registered one gets 200, the same one with a slash added gets 400, another site gets 400.

**Audiences.** A signed answer says whom it is for: its **audience**. alice's ID token, the signed
answer app1 got in Part 1's sign-in, says `"aud": "app1"`. The access token, which app1 shows the orders
API when it calls it, says it is for `api1`.
Each receiver checks that its own name is there. Without that check, a token meant for one app could be
replayed against another that trusts the same IdP. RFC 9700 §2.3 says access tokens should be
restricted to the resource server they are for.

```show
title: "Two checks, two places"
text: "Step through the registered redirect address on Keycloak, then the audience check on api1."
simplifies: "Each output is trimmed to the lines that matter. Both are real: kcadm.sh on idp in sso-web-oidc-login, and api1's Apache settings in sso-web-tokens."
scene:
  - {type: terminal, id: idp, host: "root@idp", prompt: "$", from: "sso-web-oidc-login, idp, Keycloak 26.8.4"}
  - {type: terminal, id: api1, host: "root@api1", prompt: "$", from: "sso-web-tokens, api1, mod_auth_openidc"}
simulate:
  - caption: "On idp: app1's client in Keycloak. One redirect URI, written out in full."
    run:
      idp:
        cmd: "kcadm.sh get clients -r harbor -q clientId=app1 --fields clientId,redirectUris"
        out: |
          [ {
            "clientId" : "app1",
            "redirectUris" : [ "http://sso-web--app1--80.localhost:8081/redirect_uri" ]
          } ]
        hl: {"http://sso-web--app1--80.localhost:8081/redirect_uri": ok}
  - caption: "A request with any other redirect address, even one character longer, gets an error from Keycloak instead of a code."
    run: {idp: {hl: {"redirectUris": warn}}}
  - caption: "On api1: the orders API accepts a request only if the access token's aud claim names api1 and its issuer is the harbor realm."
    run:
      api1:
        cmd: "sed -n '/Require/p' /etc/apache2/sites-available/api1.conf"
        out: |
              <RequireAll>
                Require claim aud:api1
                Require claim iss:http://sso-web--idp--8080.localhost:8081/realms/harbor
              </RequireAll>
        hl: {"Require claim aud:api1": ok}
  - caption: "Outcome: Keycloak checks where an answer may go; the receiver checks that the answer was meant for it. Each check stops a different mistake."
    run: {api1: {hl: {"Require claim iss:http://sso-web--idp--8080.localhost:8081/realms/harbor": info}}}
```

```quiz
question: "A token meant for app1 (aud app1) is sent to api1, which trusts the same Keycloak. What should api1 do?"
choices:
  - text: "Refuse it: the signature is good, but the token wasn't meant for api1"
    correct: true
    why: "A valid signature proves who issued the token, not whom it is for; the audience check answers that."
  - text: "Accept it: Keycloak signed it"
    why: "Then any token from the realm would work everywhere, and a leak from one app would open all of them."
  - text: "Ask app1 whether the token is still good"
    why: "api1 checks the token itself, with Keycloak's keys; it doesn't ask other apps."
```

```quiz
question: "A developer asks for app1's redirect URI to be registered as http://sso-web--app1--80.localhost:8081/* so that any page can receive the answer. Why is that a bad idea?"
choices:
  - text: "Any address that matches the pattern can receive a code, including a page an attacker can make the app serve or redirect from"
    correct: true
    why: "RFC 9700 §2.1 asks for exact string matching; §4.1 describes how loose patterns let a code leak to a page the attacker can read."
  - text: "Keycloak doesn't accept a star in a redirect URI"
    why: "Keycloak accepts a wildcard at the end of a redirect URI pattern (its guide says not to use a bare * in production); that is exactly why the setting needs care."
  - text: "It only matters for SAML apps"
    why: "It is an OpenID Connect and OAuth issue first; SAML has the same idea in its registered assertion consumer addresses."
```

<details class="deeper"><summary>Going deeper: how a loose redirect address leaks a code</summary>

RFC 9700 §4.1 ("Insufficient Redirection URI Validation") explains the danger of patterns. If the IdP
accepts any address that matches a pattern, an attacker only needs one matching address whose contents
they can read or steer. Two common cases:

- **An open redirect on the app.** If app1 had a page like `/go?to=<any address>` that forwards the
  browser anywhere, a pattern that covers `/go` sends the code to app1, and app1 forwards it, with the
  code still in the address, to the attacker's site. RFC 9700 §4.11 ("Open Redirection") treats such
  pages as a risk in themselves.
- **A page the attacker can put content on.** A shared domain where users can publish pages, under a
  pattern like `*.example.com`, gives the attacker a matching address of their own.

The RFC notes that problems remain even when the IdP "handles wildcards properly", which is why §2.1
requires exact string matching, with one exception for the port of `localhost` addresses of native apps.
Proof Key for Code Exchange (PKCE, `sso-reading-oauth-oidc`) makes a leaked code much less useful, but it doesn't make a loose redirect
address safe. Register every address in full, as the lab does with app1's one address.

</details>

## Part 6 — OpenID Connect and SAML side by side

**The plain idea.** OIDC and SAML are two languages for the same conversation: "who is this?", "this is
alice, signed, the IdP". SAML 2.0 came first, approved in 2005 by the Organization for the Advancement of Structured Information Standards (OASIS), and speaks XML.
OIDC is a later layer on OAuth 2.0 and speaks JSON. Both are in wide use, so an IdP like Keycloak speaks both, and the lab has
one app of each.

| | OpenID Connect (app1) | SAML 2.0 (app2) |
|---|---|---|
| The app is called | relying party | service provider |
| The signed answer | ID token, a JSON Web Token (JWT) | assertion, an XML document |
| The app learns the IdP's key from | the discovery document and key set | the IdP's metadata file |
| The person is named by | `sub` and `preferred_username` claims | the `NameID` |
| Typical in | newer apps, mobile apps, APIs | older enterprise and software-as-a-service apps |

```show
title: "The same sign-in in two languages"
text: "Step through what each app learned about its user, from the lab's real runs."
simplifies: "Each cell is one value from the walk's output on ws1, or from the app's settings; the full ID token and assertion have more."
scene:
  type: table
  from: "sso-web-oidc-login and sso-web-saml, pyite-sso-walk on ws1"
tables:
  "what the app got":
    columns: [field, "app1 (OIDC)", "app2 (SAML)"]
    rows: []
simulate:
  - caption: "Who signed in: alice to app1, carol to app2."
    tables: {"what the app got": {set: [[user, alice, carol]]}}
  - caption: "Who said so: the same issuer for both, the harbor realm at its page origin."
    tables: {"what the app got": {set: [[issuer, "…:8081/realms/harbor", "…:8081/realms/harbor"]]}}
  - caption: "Where the name came from: a claim in the ID token for app1, the assertion's NameID for app2."
    tables: {"what the app got": {set: [[name from, preferred_username claim, NameID]]}}
  - caption: "Groups or roles: alice's groups claim says staff; app2's attributes include several Role values, offline_access among them (their order changes from run to run)."
    tables: {"what the app got": {set: [[groups or roles, "groups: staff", "Role: offline_access, …"]]}}
  - caption: "The app's own session cookie, after it accepted the answer."
    tables: {"what the app got": {set: [[session, mod_auth_openidc_session, mellon-cookie]]}}
  - caption: "Outcome: different formats, the same facts from the same IdP. Choose by what the app supports; both are safe when set up with care."
```

`sso-reading-oauth-oidc` and `sso-reading-saml` go through each protocol message by message.

```quiz
question: "A new web app supports both OpenID Connect and SAML. It also needs to call api1 on the user's behalf. Which suits it better, and why?"
choices:
  - text: "OpenID Connect: it comes with OAuth 2.0 access tokens, the kind api1 accepts"
    correct: true
    why: "OIDC is built on OAuth 2.0, so the same sign-in gives the app an access token for the API."
  - text: "SAML: XML signatures are stronger than JWT signatures"
    why: "Both use the same kinds of signature algorithms, RSA among them; strength isn't the difference."
  - text: "Either: api1 accepts SAML assertions too"
    why: "api1 is set up to accept bearer access tokens only, as its 401 answers show."
```

```quiz
question: "Bob's ID token has \"sub\": \"0c34130b-8797-4b7d-9805-87ea70c7682a\" and \"preferred_username\": \"bob\". app1 stores per-user data. Which should it key that data on?"
choices:
  - text: "sub, together with the issuer: it is the identifier OpenID Connect promises is never reassigned"
    correct: true
    why: "OpenID Connect Core §5.7: sub is never reassigned within the issuer, and only iss with sub is a unique key; preferred_username MUST NOT be used as one."
  - text: "preferred_username, because it is easier to read"
    why: "A user name can be renamed or reused for a new person; the data would then follow the name, not the person."
  - text: "email, because everyone has one"
    why: "Addresses change and get reused too; OpenID Connect Core §5.7 says only sub with iss is a stable key."
```

## Part 7 — Where the directory fits

**The plain idea.** Keycloak needs to know who alice is and what her password is. The office already has
that in its directory, the LDAP server or Active Directory domain you built in `id-ldap` and `id-ad`.
Copying everyone into Keycloak by hand would bring back the problem SSO solves.

So Keycloak **federates** the directory: it keeps a connection to it and asks it. Keycloak's LDAP user
federation reads users and checks their passwords against the directory, and can map the directory's
groups onto Keycloak groups (Keycloak Server Administration Guide, LDAP and Active Directory).

The
Lightweight Directory Access Protocol (LDAP) stays the source of truth; Keycloak turns its answers into
tokens and assertions the web apps understand.

In `sso-web-directory` Keycloak federates `ldap1`, the office's OpenLDAP server, read-only, over LDAP
over TLS (LDAPS). erin exists only in the directory. After the connection, she signs in to app1 with her
directory password, and app1 sees `OIDC_CLAIM_groups=staff,ops`, the two directory groups whose `member`
lists name her. Keycloak marks her as a federated user with a `federationLink` to the directory.

```show
title: "erin, from the directory to app1"
text: "Step through erin's sign-in: Keycloak asks the directory, then tells app1."
simplifies: "The LDAP search and password check are drawn as one exchange each; Keycloak's own messages to the browser are cut to one step. The group lists and claims are the lab's real values."
scene:
  type: ladder
  from: "sso-web-directory, pyite-sso-walk on ws1, ldapsearch on ldap1"
  parties: [{browser: "erin's browser"}, {app1: app1}, {idp: Keycloak}, {ldap1: "ldap1 (OpenLDAP)"}]
simulate:
  - caption: "erin opens app1, which sends her to Keycloak. She types her directory password in Keycloak's form."
    send:
      - {from: browser, to: idp, label: "POST sign-in form (erin)"}
  - caption: "Keycloak has no password for erin. It asks ldap1, over LDAPS, to find her entry and check her password."
    send:
      - {from: idp, to: ldap1, label: "find uid=erin, check password"}
      - {from: ldap1, to: idp, label: "ok", at: 0.8}
  - caption: "Keycloak reads which groups list her as a member: ops and staff, in ou=groups."
    send:
      - {from: idp, to: ldap1, label: "groups with member uid=erin"}
      - {from: ldap1, to: idp, label: "cn=ops, cn=staff", at: 0.8}
    mark: {idp: "erin: staff, ops"}
  - caption: "Keycloak sends erin back to app1 with a code, and app1 gets her tokens over the back channel as in Part 4."
    send:
      - {from: idp, to: app1, label: "ID token: groups staff, ops"}
  - caption: "Outcome: app1 shows OIDC_CLAIM_groups=staff,ops. The directory still owns erin's account; Keycloak only speaks for it."
    mark: {app1: "groups=staff,ops"}
```

Keycloak's guide names Active Directory as a directory it federates the same way, so a Windows domain
like `id-ad`'s fits into the same picture. The fold below says what changes with Active Directory.

**Keeping in step with the directory.** Keycloak never imports passwords: "Password validation always
occurs on the LDAP server" (Keycloak guide, LDAP and Active Directory). With *Import Users* on, as in the
lab, it does keep a local copy of each directory user's name, email and groups, made the first time the
user is looked up.

That copy is refreshed on demand, or by two kinds of sync: a **full sync** reads every
directory user, a **changed users sync** reads only those created or changed since the last one. The guide
advises one full sync when the connection is made, then a periodic changed-users sync.

**When someone leaves.** The directory is the source of truth, so removing a person there must stop their
sign-ins. It does, but only for new sign-ins. The card shows a real run: frank signs in to app1,
frank is deleted from ldap1, and app1 still lets his existing session in.

A new sign-in is refused, and
Keycloak drops its local copy of him. That gap is why a leaver's sessions also have to be ended at the IdP,
which `sso-web-logout` does.

```show
title: "The directory changes; what does Keycloak notice?"
text: "Step through a changed-users sync and a full sync, then frank leaving the directory while he is signed in to app1."
simplifies: "A trial on the lab's topology with sso-web-directory solved (PYITE, Dec 2026). The sync calls were made with the admin REST API from ws1 (http://idp:8080/admin/realms/harbor/…); the address, the admin token and the end of each status text are cut. app1's address is cut in the walks, and their output to its last lines; the LDAP admin password is left out."
scene:
  - {type: terminal, id: ws1, host: "root@ws1", prompt: "$", from: "sso-web-directory, ws1, Keycloak 26.8.4"}
  - {type: terminal, id: ldap1, host: "root@ldap1", prompt: "$", from: "sso-web-directory, ldap1, OpenLDAP"}
simulate:
  - caption: "A changed-users sync, asked for by hand. Keycloak imports the one directory user it hadn't seen yet, and refreshes the two it had. Nothing is removed."
    run:
      ws1:
        cmd: "curl -s -X POST …/user-storage/<id>/sync?action=triggerChangedUsersSync"
        out: |
          {"ignored":false,"added":1,"updated":2,"removed":0,"failed":0,"status":"1 imported users, …
        hl: {"\"added\":1": info}
  - caption: "A full sync right after: every directory user read again, all three refreshed, none new."
    run:
      ws1:
        cmd: "curl -s -X POST …/user-storage/<id>/sync?action=triggerFullSync"
        out: |
          {"ignored":false,"added":0,"updated":3,"removed":0,"failed":0,"status":"0 imported users, …
        hl: {"\"updated\":3": info}
  - caption: "frank, a directory user, signs in to app1. The walk keeps the browser's cookies in /root/f.json, so it can come back as the same browser."
    run:
      ws1:
        cmd: "pyite-sso-walk --user frank --password Frank-2026 --jar /root/f.json http://…app1…/whoami | tail -1"
        out: |
          final: 200 at http://sso-web--app1--80.localhost:8081/whoami: user: frank OIDC_C
        hl: {"user: frank": ok}
  - caption: "frank leaves. His entry is deleted from the office directory."
    run:
      ldap1:
        cmd: "ldapdelete -x -H ldapi:/// -D cn=admin,dc=harbor,dc=test -w … uid=frank,ou=people,dc=harbor,dc=test"
        out: |
          frank deleted from ldap1
        hl: {"frank deleted": warn}
  - caption: "The same browser opens app1 again: still 200, still frank. app1's own session doesn't ask Keycloak, and Keycloak's session doesn't ask the directory on every page."
    run:
      ws1:
        cmd: "pyite-sso-walk --jar /root/f.json http://…app1…/whoami | tail -1"
        out: |
          final: 200 at http://sso-web--app1--80.localhost:8081/whoami: user: frank OIDC_C
        hl: {"user: frank": bad}
  - caption: "A fresh sign-in as frank is refused, with the same message as a wrong password."
    run:
      ws1:
        cmd: "pyite-sso-walk --user frank --password Frank-2026 http://…app1…/whoami | grep -E 'page:|final'"
        out: |
             page: the sign-in form; filling it in as frank
             page: the sign-in form again: refused (Invalid username or password.)
        hl: {"refused (Invalid username or password.)": ok}
  - caption: "Outcome: the directory decides who may sign in next, at once. Sessions that already exist are the IdP's and the apps' to end."
```

```quiz
question: "frank is deleted from ldap1 while he has an app1 session. What happens next?"
choices:
  - text: "His app1 session keeps working until it ends; his next sign-in at Keycloak is refused"
    correct: true
    why: "That is what the lab's run shows: 200 on the old session, 'Invalid username or password.' on a new sign-in."
  - text: "app1 throws him out at once"
    why: "app1 never asks the directory; nothing tells it that frank is gone unless Keycloak sends a logout."
  - text: "Keycloak keeps letting him in from its local copy until the next full sync"
    why: "Keycloak checks the password with the directory at every sign-in, and his entry is gone."
```

<details class="deeper"><summary>Going deeper: Active Directory, disabled accounts and Kerberos sign-in</summary>

**Disabled, not deleted.** Offices rarely delete a leaver at once: they disable the account. Plain LDAP
has no standard "disabled" attribute, and the guide notes that you can't disable an LDAP-mapped user in
Keycloak "unless the user's enabled flag maps to an LDAP attribute". Active Directory does have one.
Keycloak's account controls mapper for Microsoft Active Directory reads `userAccountControl` and `pwdLastSet`: a
`userAccountControl` of `514` (disabled account) disables the Keycloak user, and a `pwdLastSet` of `0`
makes the user change their password at the next sign-in (Keycloak guide, LDAP mappers).

**Removed from the directory.** The LDAP provider's option "Remove invalid users during searches" decides
what Keycloak does with its local copy of a user the directory no longer has. On, the copy is deleted when
Keycloak next looks the user up, as in the card's last step. Off, the copy is kept "as read-only and
disabled".

**Kerberos at the desk.** In `id-kerberos` a signed-in Windows or Linux desktop holds a Kerberos ticket. An
IdP can turn that ticket into web sign-in: the browser offers it through the Simple and Protected Generic Security
Service Application Program Interface (GSS-API) Negotiation Mechanism (SPNEGO, RFC 4178), and the person never sees a form.

Keycloak's LDAP provider has an option
"Allow Kerberos authentication" for exactly this, and the guide calls the feature a "Kerberos bridge". The
Kerberos step of the browser flow is "disabled by default and is skipped", so it has to be switched on.
The lab doesn't run it: it would need the key distribution center (KDC) from `id-kerberos` on this topology.

</details>

```quiz
question: "erin is removed from the ops group in ldap1. With Keycloak federating the directory read-only, where does the change show up?"
choices:
  - text: "In the groups claim of her next sign-in, without changing Keycloak"
    correct: true
    why: "Keycloak reads her groups from the directory, so the next token reflects the directory."
  - text: "Nowhere until someone removes her from ops in Keycloak too"
    why: "That would be two copies to keep in step, the problem federation avoids."
  - text: "In app1's existing session at once"
    why: "app1's session holds what it learned at sign-in; the change arrives with the next sign-in."
```

## Part 8 — Second factors, and why phishing still works on codes

**The plain idea.** A password is something you know, and anything you know can be tricked out of you
or guessed. **Multi-factor authentication (MFA)** adds a second kind of proof. The National Institute of
Standards and Technology (NIST) guideline SP 800-63B calls a password "something you know", a device
"something you have", and a biometric match "something you are" (SP 800-63B §3.1.1 for passwords,
§3.1.3 for an out-of-band device, §3.2.3 for biometrics).

With SSO, the second factor is set once, at the IdP, and every app gets it. In `sso-web-mfa` Keycloak
makes everyone set up a **one-time password (OTP)** app. The lab's code policy, read with `kcadm.sh`,
is a **Time-based One-Time Password (TOTP)**: 6 digits, a new one every 30 seconds, from a shared secret and the clock (RFC 6238).

TOTP is built on the **HMAC-based One-Time Password (HOTP)** of RFC 4226, and gives HOTP's codes a short life.

Keycloak refuses a code used once already (`otpPolicyCodeReusable: false`).

Why 30 seconds? RFC 6238 recommends that step as a balance between security and usability: a longer
step leaves an intercepted code usable for longer and makes the person wait longer for the next one,
and the server should allow at most one step of delay for the network ([RFC 6238 §5.2](https://www.rfc-editor.org/rfc/rfc6238.html#section-5.2)).

A code helps a lot against stolen passwords. It doesn't help against a convincing look-alike page. The
person types both the password and the current code into the fake page, and whoever runs it can use them
on the real one within the same 30 seconds. NIST says plainly that a factor typed in by hand, OTPs
included, is not phishing-resistant (SP 800-63B §3.2.5).

**Web Authentication (WebAuthn)**, a standard of the World Wide Web Consortium (W3C), works differently. The device holds a key pair made
for one site. When it signs, the browser puts the page's real origin into what is signed, and the key
answers only for the site it was made for (W3C WebAuthn, client data and relying party ID). A look-alike
page at another address gets nothing it can replay. NIST names WebAuthn as an example of phishing
resistance by "verifier name binding" (SP 800-63B §3.2.5).

```show
title: "Three proofs, side by side"
text: "Step through what each proof is, how it is checked, and whether a look-alike page can reuse it."
simplifies: "The TOTP values are the lab realm's real policy. The WebAuthn row describes the standard: sso-web-mfa has no WebAuthn task, and its sign-ins use one-time codes only."
scene:
  type: table
  from: "sso-web-mfa, kcadm.sh get realms/harbor on idp; NIST SP 800-63B rev. 4"
tables:
  factors:
    columns: [proof, kind, "how it's checked", "reusable on a fake page?"]
    rows: []
simulate:
  - caption: "A password: something you know. Typed by hand, so whatever page asks can keep it."
    tables: {factors: {set: [[password, know, "typed, compared at IdP", "yes"]]}}
    mark: {factors: {password: bad}}
  - caption: "A TOTP code: something you have, the phone with the secret. 6 digits, 30-second steps, no reuse. Still typed by hand."
    tables: {factors: {set: [[TOTP code, have, "typed, 6 digits / 30 s", "yes, within the window"]]}}
    mark: {factors: {TOTP code: warn}}
  - caption: "A WebAuthn key: something you have. It signs a challenge, and the browser binds the signature to the page's origin."
    tables: {factors: {set: [[WebAuthn key, have, "signature over origin", "no"]]}}
    mark: {factors: {WebAuthn key: ok}}
  - caption: "Outcome: a second factor stops a stolen password; only a proof bound to the site's origin also stops a look-alike page."
```

So: turn on a second factor for everyone, which the lab does with TOTP, and prefer WebAuthn where people
and devices support it.

```quiz
question: "Bob has TOTP set up. He types his password and the current code into a perfect copy of Keycloak's page at a different address. Why might that still sign someone in as Bob?"
choices:
  - text: "Both values were typed by hand, and the code is valid for its 30-second window wherever it is used"
    correct: true
    why: "A TOTP code isn't tied to the page that collects it; NIST counts it as not phishing-resistant for that reason."
  - text: "TOTP codes never expire"
    why: "They change every 30 seconds in the lab; the risk is that the window is long enough to replay one."
  - text: "Keycloak accepts any 6-digit number"
    why: "Keycloak checks the code against Bob's secret and the time, and refuses reused codes."
```

```quiz
question: "Where in the lab is the rule 'everyone needs a second factor' set, and which apps does it reach?"
choices:
  - text: "Once, in Keycloak's realm, and it reaches every app that signs people in through Keycloak"
    correct: true
    why: "The second factor is part of Keycloak's sign-in, which app1 and app2 both use; neither app has a code form of its own."
  - text: "In each app's Apache settings"
    why: "app1's and app2's modules only send people to Keycloak; they never ask for a code."
  - text: "On ws1, in the scripted browser"
    why: "pyite-sso-walk only answers the code form Keycloak shows; the rule lives at the IdP."
```

<details class="deeper"><summary>Going deeper: where one-time codes and WebAuthn came from</summary>

**One-time codes.** The counter-based HOTP came first: Request for Comments (RFC) 4226 came out in December 2005. Its authors, from
VeriSign, the University of California, San Diego, Vasco, Gemplus and Aladdin, were members of the Initiative for Open Authentication,
created in 2004 for collaboration among strong-authentication vendors. Their motivation: two-factor authentication was still rare,
closed vendor solutions kept costs high, and an open, freely available algorithm could be built into consumer devices and shared by
commercial and open-source products ([RFC 4226 §2](https://www.rfc-editor.org/rfc/rfc4226.html#section-2)).

The authors of RFC 6238, from Verisign, Diversinet, Symantec and Portwise, published it in May 2011 to give HOTP's
codes a short life, which the RFC's abstract calls desirable for enhanced security (RFC 6238).

**WebAuthn.** It has an industry history behind it. Yubico and Google signed a partnership in 2012 to create Universal 2nd Factor
(U2F) security keys ([Yubico timeline](https://www.yubico.com/why-yubico/yubico-innovation-history/)). In November 2015 the W3C
published the FIDO 2.0 platform specifications as a Member Submission, from member companies including
Google, Microsoft and PayPal ([W3C blog, 20 November 2015](https://www.w3.org/blog/2015/w3c-fido/)), and Web Authentication
Level 1 became a W3C Recommendation on 4 March 2019 ([W3C press release](https://www.w3.org/2019/03/pressrelease-webauthn-rec.html.en)).
Level 1 has a backward-compatibility mode for U2F keys, which can't store a user handle
([WebAuthn Level 1 §2.2.1](https://www.w3.org/TR/webauthn-1/#sctn-u2f-compat)).

</details>

<details class="deeper"><summary>Going deeper: a stronger sign-in for one app (step-up), and a lost phone</summary>

**Step-up.** Not every app needs the same proof. An office may be happy with a password plus a code for
the intranet, yet want a fresh second factor before anyone opens an admin page. OpenID Connect lets an
app ask for this: the `acr_values` parameter of the sign-in request names the authentication context
class the app wants, and the ID token's `acr` claim says which one the IdP actually used (OpenID Connect
Core §2 and §3.1.2.1).

The walk on ws1 prints `OIDC_CLAIM_acr=1` for sign-ins until sso-web-mfa builds its step-up flow (Part 4, Task 3); after that it prints silver or gold. Keycloak
keeps a mapping from each `acr` value to a level of authentication (LoA), and a browser flow step
"Conditional - Level Of Authentication" picks the factors each level needs; its guide calls this step-up
authentication. The app must still check the `acr` it gets back: an app that only asks, and never checks,
can be handed a weaker sign-in.

**A lost phone.** A second factor that people can lose needs a way back in that is not weaker than the
factor itself. Keycloak's guide says an administrator can delete a user's credentials "in the event a user loses an
OTP device" (Managing users, user credentials).

With the Configure OTP required action of `sso-web-mfa`
set on the account, the user then sets up a new authenticator at the next sign-in. The help desk then has to be sure who is asking before it does that, or the reset becomes the
easiest way around the second factor.

</details>

## Part 9 — Running the identity provider

**The plain idea.** Part 1 said SSO puts every sign-in in one place. That place now needs the care you
would give the office's main door: a lock that works (Transport Layer Security, TLS), a known address, a back office the public
can't walk into, a camera (events), a rule against people rattling the handle (brute-force lockout), and a
spare key in a safe (backups). Most of a Keycloak administrator's first year is these six things.

**TLS.** Keycloak sends passwords, codes and tokens over HTTP, so in production every hop must be HTTPS.
Each realm has a "Require SSL" setting, `sslRequired`: `all` requires it for every address, `external`
lets clients on private IPv4 addresses skip it, and `none` "does not require SSL", which the guide limits
to development (Keycloak guide, Configuring SSL for a realm). The card shows the lab's real values:
`harbor` is `none`, because every lab page is plain HTTP behind PYITE's web proxy, while `master` is
`external`.

In an office, set `external` at least, and `all` once everything is on HTTPS.

**The address, behind a proxy.** Keycloak usually sits behind a reverse proxy or a load balancer. Two
settings matter. `hostname` fixes the address in every token's `issuer` (Part 4's fold). `proxy-headers`
tells Keycloak to believe the proxy's `Forwarded` or `X-Forwarded-*` headers about the original address
and scheme. Only turn it on behind a proxy that "properly sets and overwrites" those headers, or a client
can claim any address it likes (Keycloak, Configuring a reverse proxy).

In the lab a request with a made-up
`X-Forwarded-Host` gets the same issuer back, because the hostname is fixed and proxy headers are off.

**The back office.** The `master` realm holds Keycloak's own administrators, and `/admin/` serves the
admin console. Keycloak's reverse-proxy guide lists which paths to expose: `/realms/`, `/resources/` and
`/.well-known/` yes; `/admin/` and `/realms/master/` "internally only"; the management port 9000, with
`/health` and `/metrics`, not at all.

The `hostname-admin` option can give the console its own internal
address. On ws1 the admin console answers 200 on `idp:8080`: fine in a lab, worth a ticket in an office.

**The camera.** "By default, Keycloak does not store or display events": only error events go to the
server log (Keycloak guide, Auditing user events). That is why `sso-troubleshooting` reads `LOGIN_ERROR`
lines in `/tmp/keycloak.log` and finds no `LOGOUT` lines.

Turning on **Save events**, with an expiration,
keeps user events in Keycloak's database; **admin events** record every change an administrator makes.
The card turns both on and shows what three wrong passwords leave behind.

**Rattling the handle.** Brute-force detection is "disabled by default"; the lab's realm turns it on
(`bruteForceProtected: true`). After `failureFactor` failures, 30 by default, the account is locked for a
while, and a locked user sees the same "Invalid username or password" message as a wrong password, "to
ensure the attacker is unaware the account is disabled" (Keycloak guide, Brute force attacks).

The card
reads bob's failure count after three wrong tries. Lockout protects one account at a time; it is no
defense against one password tried on many accounts, which is one more reason for Part 8's second factor.
NIST sets an upper bound for the count: a verifier shall limit consecutive failed attempts with one
authenticator to no more than 100, and may set a lower limit ([SP 800-63B §3.2.2](https://pages.nist.gov/800-63-4/sp800-63b.html)).
Keycloak's default of 30 is inside that bound.

**The spare key.** Keycloak keeps its realms, clients, users and keys in its database, so backing up the
database is the backup. `kc.sh export` writes realms to files, but the guide says the server "must not be
started" while it runs.

The admin console's partial export works on a running server, but users can't be
exported that way, and "all sensitive values like passwords and client secrets will be masked": the card
shows app1's secret come back as stars. A partial export is a record of settings, not a restore point.

```show
title: "Six things to check on an identity provider"
text: "Step through the lab's Keycloak as its administrator would audit it: TLS, the admin console, events, lockout and what a backup holds."
simplifies: "A trial on the lab's topology with every sso-web step before sso-web-keycloak-ops solved (PYITE, Dec 2026); the settings are those sso-web-keycloak-ops starts from. Long JSON is cut to the fields that matter; the admin token is fetched as in sso-web-logout and left out; commands are cut where they show …, the realm settings and the events configuration to the fields discussed (the latter without its long list of event types), and the events list to the first of the two; app1's address is cut in the walk."
scene:
  - {type: terminal, id: idp, host: "root@idp", prompt: "$", from: "sso-web (every step before keycloak-ops solved), idp, Keycloak 26.8.4"}
  - {type: terminal, id: ws1, host: "root@ws1", prompt: "$", from: "sso-web (every step before keycloak-ops solved), ws1"}
simulate:
  - caption: "The realm's security settings. No TLS required, brute-force detection on with 30 failures allowed, and no events saved."
    run:
      idp:
        cmd: "kcadm.sh get realms/harbor --fields sslRequired,bruteForceProtected,permanentLockout,…"
        out: |
          {
            "sslRequired" : "none",
            "bruteForceProtected" : true,
            "permanentLockout" : false,
            "maxFailureWaitSeconds" : 900,
            "waitIncrementSeconds" : 60,
            "failureFactor" : 30,
            "eventsEnabled" : false,
            "adminEventsEnabled" : false
          }
        hl: {"\"sslRequired\" : \"none\"": warn, "\"eventsEnabled\" : false": warn}
  - caption: "The master realm, Keycloak's own administrators, asks for TLS from anything outside private addresses."
    run:
      idp:
        cmd: "kcadm.sh get realms/master --fields realm,sslRequired,bruteForceProtected"
        out: |
          {
            "realm" : "master",
            "sslRequired" : "external",
            "bruteForceProtected" : false
          }
        hl: {"\"sslRequired\" : \"external\"": info}
  - caption: "From ws1, an ordinary machine on the office LAN: the admin console and the master realm both answer."
    run:
      ws1:
        cmd: "curl -s -o /dev/null -w '…' http://idp:8080/admin/master/console/; curl … /realms/master/…"
        out: |
          admin console on idp:8080: 200
          master realm discovery: 200
        hl: {"admin console on idp:8080: 200": warn}
  - caption: "A request that claims, in X-Forwarded headers, to come through another host over HTTPS. The issuer doesn't change: the hostname is fixed, and proxy headers are off."
    run:
      ws1:
        cmd: "curl -s -H 'X-Forwarded-Host: other.example' -H 'X-Forwarded-Proto: https' … | jq …"
        out: |
          {
            "issuer": "http://sso-web--idp--8080.localhost:8081/realms/harbor",
            "authorization_endpoint": "http://sso-web--idp--8080.localhost:8081/realms/harbor/…/auth"
          }
        hl: {"\"issuer\"": ok}
  - caption: "Turn on saved user events for 7 days (604800 seconds) and admin events. The listener jboss-logging, which writes the server log, stays."
    run:
      idp:
        cmd: "kcadm.sh update events/config -r harbor -s eventsEnabled=true -s eventsExpiration=604800 …"
        out: |
          {
            "eventsEnabled" : true,
            "eventsExpiration" : 604800,
            "eventsListeners" : [ "jboss-logging" ],
            "adminEventsEnabled" : true,
            "adminEventsDetailsEnabled" : false
          }
        hl: {"\"eventsEnabled\" : true": ok}
  - caption: "Three sign-ins as bob with wrong passwords, two seconds apart. Each is refused."
    run:
      ws1:
        cmd: "for i in 1 2 3; do pyite-sso-walk --user bob --password wrong-$i http://…app1…/whoami | grep …"
        out: |
             page: the sign-in form again: refused (Invalid username or password.)
             page: the sign-in form again: refused (Invalid username or password.)
             page: the sign-in form again: refused (Invalid username or password.)
  - caption: "Brute-force detection counted them: 3 failures from ws1's address, 10.50.0.31. 27 more and bob would be locked out for a while."
    run:
      idp:
        cmd: 'u=$(…bob''s id…); kcadm.sh get attack-detection/brute-force/users/$u -r harbor'
        out: |
          {
            "failedLoginNotBefore" : 0,
            "numFailures" : 3,
            "numTemporaryLockouts" : 0,
            "disabled" : false,
            "numSecondaryAuthFailures" : 0,
            "lastIPFailure" : "10.50.0.31",
            "lastFailure" : 1798236084452
          }
        hl: {"\"numFailures\" : 3": warn}
  - caption: "The saved events: who failed, through which app, from where, and why."
    run:
      idp:
        cmd: "kcadm.sh get events -r harbor -q type=LOGIN_ERROR --limit 2 --fields type,clientId,error,…"
        out: |
          [ {
            "type" : "LOGIN_ERROR",
            "clientId" : "app1",
            "ipAddress" : "10.50.0.31",
            "error" : "invalid_user_credentials",
            "details" : { }
          } ]
        hl: {"invalid_user_credentials": info}
  - caption: "Admin events recorded the change made a moment ago: an UPDATE of the realm's events/config."
    run:
      idp:
        cmd: "kcadm.sh get admin-events -r harbor --limit 2 --fields operationType,resourceType,resourcePath"
        out: |
          [ {
            "operationType" : "UPDATE",
            "resourceType" : "REALM",
            "resourcePath" : "events/config"
          } ]
        hl: {"events/config": ok}
  - caption: "A partial export of the realm from the admin REST API: groups and clients come out, but app1's secret is masked. It can't rebuild app1 on its own."
    run:
      ws1:
        cmd: "curl -s -X POST … '…/admin/realms/harbor/partial-export?exportClients=true&…' > /root/export.json"
        out: ""
  - caption: "In the export, the realm's groups and clients are there, app1 among them. Its secret is not."
    run:
      ws1:
        cmd: "jq '.clients[] | select(.clientId==\"app1\") | {clientId, secret}' /root/export.json"
        out: |
          {
            "clientId": "app1",
            "secret": "**********"
          }
        hl: {"**********": warn}
  - caption: "Outcome: the lab's Keycloak is set up for learning, not for an office. TLS, an internal admin console, saved events, and a database backup are each one setting or one job away."
```

```quiz
question: "An attacker tries the password Harbor2026! once against each of 500 Harbor accounts. What does Keycloak's brute-force detection, as set in the lab, do about it?"
choices:
  - text: "Very little: it counts failures per account, and each account sees only one"
    correct: true
    why: "A lockout starts after failureFactor failures on one account (30 here, 5 after sso-web-keycloak-ops). One try per account never gets there, which is why a second factor matters."
  - text: "It locks all 500 accounts"
    why: "The count is per user; one failure doesn't lock anyone."
  - text: "It blocks the attacker's IP address for the whole realm"
    why: "Keycloak records lastIPFailure per user, but its brute-force detection locks accounts, not addresses."
```

```quiz
question: "A ticket says alice couldn't sign in yesterday at 09:10. Events were never turned on in the realm. What can you still find?"
choices:
  - text: "The LOGIN_ERROR line in Keycloak's server log, if it failed, since error events are logged even when events aren't saved"
    correct: true
    why: "Keycloak's guide: only error events go to the server log by default; nothing is stored in the database until Save events is on."
  - text: "Her LOGIN event in the admin console"
    why: "Without Save events, the admin console shows no user events at all."
  - text: "Nothing: Keycloak keeps no record at all"
    why: "The jboss-logging listener writes error events to the log, which is what sso-troubleshooting reads."
```

```quiz
question: "Why is a partial export from the admin console not a full backup of the realm?"
choices:
  - text: "Users aren't in it, and client secrets and passwords come out masked"
    correct: true
    why: "Keycloak's guide says both; the lab's run shows app1's secret as stars. Back up the database, or use kc.sh export with the server stopped."
  - text: "It is encrypted with a key only Keycloak has"
    why: "It is plain JSON; the problem is what's missing from it, not how it is stored."
  - text: "It only works on the master realm"
    why: "The lab exported the harbor realm."
```

<details class="deeper"><summary>Going deeper: how brute-force lockout counts, and why 30 isn't arbitrary</summary>

Keycloak's guide gives the temporary-lockout algorithm. On each failed sign-in for a user it resets the
count if the last failure was longer ago than the failure reset time (`maxDeltaTimeSeconds`, 43200
seconds, 12 hours, in the lab's realm), then adds one. When the count reaches a multiple of
`failureFactor` (30), the account is disabled for a wait that grows by `waitIncrementSeconds` (60) each
time, up to `maxFailureWaitSeconds` (900, 15 minutes).

A failure that comes within
`quickLoginCheckMilliSeconds` (1000) of the previous one locks the account for at least
`minimumQuickLoginWaitSeconds` (60), which slows scripts that hammer one account. The count doesn't grow
while the account is locked, and enabling the account resets it. `permanentLockout: true` instead disables
the account until an administrator enables it again.

The trade-off is a denial of service, and Keycloak's guide names it as the downside of brute-force
detection. Anyone who knows a user name can lock that person out by failing on
purpose; a permanent lockout makes that worse, since only an administrator can undo it.

The guide's
suggestion is intrusion prevention software pointed at Keycloak's log, which records every login
failure and the client's Internet Protocol (IP) address, so the software can block those addresses at
the firewall (Keycloak guide, Downside of Keycloak brute force detection). A temporary
lockout with growing waits slows guessing a lot while keeping that cost small. Keycloak also writes a
`USER_DISABLED_BY_TEMPORARY_LOCKOUT` event, one of the event types the card's list includes, so a run of
lockouts can raise an alert.

</details>

<details class="deeper"><summary>Going deeper: more than one Keycloak, and keeping it up</summary>

Part 1's fold called the IdP a single point of failure. Production setups run several Keycloak nodes
against one shared database, behind a load balancer, so one node can stop without stopping sign-in. The
lab's idp is a single node with Keycloak's file-based development database, which is fine for a lab and
not for an office: the image builds Keycloak with `KC_DB=dev-file`, and its data sits in
`/opt/keycloak/data/h2`, 1.5 MB after all the sso-web steps.

What helps when the IdP is down for a moment: sessions already held by apps carry on (Part 3), and an API
like api1 checks access tokens itself with Keycloak's public key, so while it still holds that key, a token
issued before the outage keeps working until it expires. New sign-ins, token refreshes and introspection (`sso-reading-oauth-oidc`)
all need Keycloak. Health checks belong on the management port 9000 (`/health`), which Keycloak's guide
says not to expose through the proxy.

</details>

## Summary

- Single sign-on moves sign-in to one identity provider; every app accepts its signed answer, and no app sees the password.
- The trust is set up before anyone signs in: the identity provider knows each app and its exact addresses, and each app knows the identity provider's public key.
- There are several sessions, not one: Keycloak keeps its own, each app keeps its own, and ending one doesn't end the others.
- The front channel is carried by the browser and can be seen there; the back channel goes straight from server to server, which is why app1 fetches its tokens that way.
- Codes go only to an exact, registered redirect address, and every receiver checks that a signed answer names it as the audience.
- OpenID Connect and SAML do the same job: one sends a JSON ID token, the other an XML assertion.
- The directory stays the source of truth behind Keycloak; removing a person there stops new sign-ins, but not the sessions apps already hold.
- A one-time code typed into a look-alike page can be used on the real one; a WebAuthn key answers only for the site it was made for.
- An identity provider in production needs TLS, a fixed address, an internal admin console, saved events, brute-force lockout and backups of its database.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Identity provider (IdP) | the service people sign in to; it tells apps who they are with a signed message | Part 1 — One sign-in, many apps |
| Relying party (RP) | an app that relies on the identity provider's answer, in OpenID Connect words | Part 1 — One sign-in, many apps |
| Service provider (SP) | the same role in SAML words | Part 1 — One sign-in, many apps |
| Federation | an agreement, set up in advance, that lets one party accept identities another party checked | Part 2 — Federation: who trusts whose key |
| Identity brokering | an identity provider that hands sign-in on to another one and turns its answer into its own | Part 2 — Federation: who trusts whose key |
| Session | what lets a browser stay signed in between page loads: a cookie, and the state on the server behind it | Part 3 — Two kinds of session |
| Front channel | messages carried by the browser, as a redirect or a form | Part 4 — Front channel and back channel |
| Back channel | messages one server sends straight to another, without the browser | Part 4 — Front channel and back channel |
| Redirect URI | the registered address at the app where the identity provider sends the browser with its answer | Part 5 — Exact addresses and audiences |
| Audience | the app or API a signed message is meant for, written in the message itself | Part 5 — Exact addresses and audiences |
| Time-based One-Time Password (TOTP) | a short code computed from a shared secret and the clock | Part 8 — Second factors, and why phishing still works on codes |
| Web Authentication (WebAuthn) | sign-in with a key pair made for one site, which signs the page's real origin | Part 8 — Second factors, and why phishing still works on codes |

## Check your understanding

1. In one sentence each, what do the IdP and the RP (or SP) do in a sign-in?

   <details class="deeper"><summary>Answer</summary>

   The IdP checks who the person is and sends a signed answer; the RP or SP checks that signature and
   lets the person in, without ever seeing the password.

   </details>

2. app1 has never been told Keycloak's signing key directly. How does it trust Keycloak's tokens?

   <details class="deeper"><summary>Answer</summary>

   It is set up with the realm's discovery address; the discovery document names the key set (`jwks_uri`),
   and app1 checks each token's signature with the key whose `kid` the token names.

   </details>

3. alice's app1 session ends, but she is let straight back in without a form. Why?

   <details class="deeper"><summary>Answer</summary>

   Keycloak's own session is still alive: app1 sent her to Keycloak, the browser sent Keycloak's cookies,
   and Keycloak answered at once.

   </details>

4. Which part of the OIDC sign-in travels in the front channel, and which in the back channel?

   <details class="deeper"><summary>Answer</summary>

   Front: the redirects, including the one carrying the code. Back: app1's code-for-tokens request to the
   token endpoint, and fetching the key set.

   </details>

5. Why is WebAuthn phishing-resistant where TOTP is not?

   <details class="deeper"><summary>Answer</summary>

   The WebAuthn signature covers the page's origin and the key answers only for its own site; a TOTP code
   is typed by hand and works wherever it is used during its window.

   </details>

6. Why did frank's existing app1 session keep working after he was deleted from the directory?

   <details class="deeper"><summary>Answer</summary>

   app1's session is app1's own and never asks Keycloak; Keycloak checks the directory only when someone
   signs in. Only a new sign-in was refused. Ending existing sessions takes a logout at the IdP.

   </details>

7. Name three settings you would change before running the lab's Keycloak for a real office.

   <details class="deeper"><summary>Answer</summary>

   Any three of: `sslRequired` from `none` to `external` or `all`, with HTTPS in front; the admin console
   and `/realms/master/` reachable only internally; saved user events and admin events turned on, with an
   expiration; a production database with backups instead of the development file database. Brute-force
   detection is already on in the lab's realm.

   </details>

## Further consideration

- **Many IdPs.** A company that buys another may end up with two identity providers. Part 2's fold shows
  Keycloak brokering another IdP. When is one IdP trusting another better than moving everyone, and who
  decides what a brokered user may do?
- **The IdP as a single point of failure.** With SSO, Keycloak down means nobody signs in to anything new,
  though existing app sessions carry on (Part 9's fold). How would you run it, and what does that cost?
- **The leaver gap.** The directory run in Part 7 showed a deleted user's session living on. How short
  would you make app sessions, and would you rather end sessions at the IdP as part of every leaver
  ticket?
- **Session length.** A longer Keycloak session means fewer sign-ins and a longer window if a laptop is
  stolen. Where would you set the 30-minute idle and 10-hour maximum for an office, and where for an admin
  console?

## Where you'll see this

The labs of this module put each part of this lesson on one topology: `idp` (Keycloak), `app1`
(intranet, OIDC), `app2` (expenses, SAML), `api1` (orders API), `ldap1` (office directory) and `ws1`
(a workstation with the scripted browser `pyite-sso-walk`).

```mermaid
flowchart TD
  P["sso-primer<br/>(this lesson)"] --> O["sso-reading-oauth-oidc<br/>OAuth 2.0 and OIDC, message by message"]
  O --> S["sso-reading-saml<br/>SAML 2.0, message by message"]
  S --> L["sso-web-oidc-login<br/>app1 signs in with OIDC"]
  L --> T["sso-web-tokens<br/>access tokens for api1"]
  T --> M["sso-web-saml<br/>app2 signs in with SAML"]
  M --> D["sso-web-directory<br/>users and groups from ldap1"]
  D --> F["sso-web-mfa<br/>a second factor for everyone"]
  F --> G["sso-web-logout<br/>signing out everywhere"]
  G --> K["sso-web-keycloak-ops<br/>events, lockout, backups, Require SSL"]
  K --> X["sso-troubleshooting<br/>tickets"]
```

- `sso-reading-oauth-oidc` and `sso-web-oidc-login`: Parts 1, 2 and 4, the code flow and the keys.
- `sso-web-tokens`: audiences, from Part 5, and token lifetimes.
- `sso-reading-saml` and `sso-web-saml`: Part 6's other column.
- `sso-web-directory`: Part 7. `sso-web-mfa`: Part 8. `sso-web-logout`: the sessions of Part 3.
- Part 9, running Keycloak itself, is the subject of the Keycloak operations step of the sso-web series
  (`sso-web-keycloak-ops`), and `sso-troubleshooting` reads the events Part 9 describes.

## Reference

- [OpenID Connect Core 1.0](https://openid.net/specs/openid-connect-core-1_0.html): §1.2 terminology
  (relying party), §2 the ID token and its `aud` claim, §3.1 the authorization code flow
- [OpenID Connect Discovery 1.0](https://openid.net/specs/openid-connect-discovery-1_0.html): §4 the
  `/.well-known/openid-configuration` document, `jwks_uri`
- [SAML 2.0 Glossary (OASIS)](https://docs.oasis-open.org/security/saml/v2.0/saml-glossary-2.0-os.pdf):
  identity provider, service provider
- [SAML 2.0 Technical Overview (OASIS)](https://docs.oasis-open.org/security/saml/Post2.0/sstc-saml-tech-overview-2.0.html):
  assertions, metadata
- [SAML 2.0 Core (OASIS)](https://docs.oasis-open.org/security/saml/v2.0/saml-core-2.0-os.pdf):
  title page, OASIS Standard of 15 March 2005
- [RFC 9700: OAuth 2.0 Security Best Current Practice](https://www.rfc-editor.org/rfc/rfc9700.html): §2.1
  exact redirect URI matching, §2.3 audience-restricted access tokens
- [RFC 6749: The OAuth 2.0 Authorization Framework](https://www.rfc-editor.org/rfc/rfc6749.html): §4.1 the
  authorization code grant, the code delivered through the browser and exchanged at the token endpoint
- [RFC 6238: TOTP](https://www.rfc-editor.org/rfc/rfc6238.html) and [RFC 4226: HOTP](https://www.rfc-editor.org/rfc/rfc4226.html):
  one-time codes from a shared secret and the time or a counter; RFC 4226 Abstract and §2, December 2005, its authors, the
  Initiative for Open Authentication (created 2004) and their motivation (Part 8 fold)
- [NIST SP 800-63B, revision 4](https://pages.nist.gov/800-63-4/sp800-63b.html): §3.1.1 passwords
  ("something you know"), §3.1.3 out-of-band devices ("something you have"), §3.2.3 biometrics, §3.2.5 phishing resistance: manually entered outputs, OTP included, are not
  phishing-resistant; WebAuthn as an example of verifier name binding
- [Web Authentication Level 2 (W3C)](https://www.w3.org/TR/webauthn-2/): relying party identifier,
  the origin in the collected client data
- [Keycloak Server Administration Guide](https://www.keycloak.org/docs/latest/server_admin/index.html):
  SSO protocols and sessions, LDAP and Active Directory user federation, OTP policies
- [Keycloak Server Administration Guide](https://www.keycloak.org/docs/latest/server_admin/index.html),
  more sections: Configuring SSL for a realm (`all`, `external`, `none`); Brute force attacks (disabled
  by default, 30 failures, same "Invalid username or password" message when locked, the temporary-lockout
  algorithm); Auditing user events (not stored by default, error events in the server log, Save events,
  expiration) and admin events; LDAP and Active Directory (passwords never imported, full and changed-users
  sync, "Remove invalid users during searches", "Allow Kerberos authentication", the Active Directory account controls
  mapper and `userAccountControl` 514); Managing users, user credentials (deleting a lost OTP device);
  Identity brokering (delegating authentication, the first login flow); Step-up authentication (`acr` to
  LoA mapping, Conditional - Level Of Authentication); Valid redirect URIs (wildcards at the end only;
  no bare `*` in production)
- [Keycloak: configuring the hostname](https://www.keycloak.org/server/hostname): front-end and
  back-channel addresses, `hostname` ("Address at which is the server exposed"),
  `hostname-backchannel-dynamic`, `hostname-admin`
- [Keycloak: configuring a reverse proxy](https://www.keycloak.org/server/reverseproxy): `proxy-headers`
  (`forwarded`, `xforwarded`) only behind a proxy that overwrites them; paths to expose (`/realms/`,
  `/resources/`, `/.well-known/`) and to keep internal (`/admin/`, `/realms/master/`); the management port
  9000 not proxied
- [Keycloak: importing and exporting realms](https://www.keycloak.org/server/importExport): `kc.sh export`
  only with the server stopped; the admin console's partial export masks secrets and has no users
- [SAML 2.0 Technical Overview (OASIS)](https://docs.oasis-open.org/security/saml/Post2.0/sstc-saml-tech-overview-2.0.html)
  again: §2.1 multi-domain single sign-on, cookies never sent between DNS domains, proprietary protocols
  impractical between partners
- [OASIS Security Services (SAML) TC FAQ](https://www.oasis-open.org/committees/security/faq.php): the
  committee launched in January 2001; SAML V1.0 approved November 2002; ID-FF V1.2 submitted as input for
  SAML V2.0
- [OASIS press release, "Security Assertion Markup Language (SAML) Ratified as OASIS Open Standard"](https://www.oasis-open.org/?p=3783)
  (6 November 2002): members approved SAML v1.0 as an OASIS Open Standard
- [OAuth.net: Introduction](https://oauth.net/about/introduction/), "A Little Bit of History": Blaine Cook and
  Twitter's OpenID implementation (around November 2006), no open standard for API access delegation
- [OpenID Foundation: The OpenID Foundation Launches the OpenID Connect Standard](https://openid.net/the-openid-foundation-launches-the-openid-connect-standard/)
  (26 February 2014): membership ratified OpenID Connect, built on OAuth 2.0
- [RFC 6749](https://www.rfc-editor.org/rfc/rfc6749.html) header: published October 2012
- [RFC 6238 abstract and §5.2](https://www.rfc-editor.org/rfc/rfc6238.html#section-5.2): authors and date (May
  2011), short-lived codes, the 30-second step as a balance of security and usability, at most one step of
  network delay
- [Yubico company timeline](https://www.yubico.com/why-yubico/yubico-innovation-history/): the 2012
  Yubico and Google partnership to create U2F
- [W3C blog: W3C Welcomes the FIDO 2.0 Member Submission](https://www.w3.org/blog/2015/w3c-fido/) (20 November
  2015); [W3C press release](https://www.w3.org/2019/03/pressrelease-webauthn-rec.html.en) (4 March 2019,
  Web Authentication a Recommendation); [WebAuthn Level 1 §2.2.1](https://www.w3.org/TR/webauthn-1/#sctn-u2f-compat)
  backward compatibility with U2F
- [NIST SP 800-63B, revision 4, §3.2.2](https://pages.nist.gov/800-63-4/sp800-63b.html): no more than 100
  consecutive failed attempts per authenticator
- [Keycloak Server Administration Guide](https://www.keycloak.org/docs/latest/server_admin/index.html):
  Downside of Keycloak brute force detection (denial of service, intrusion prevention software reading the
  log)
- [CNCF blog: Keycloak joins CNCF as an incubating project](https://www.cncf.io/blog/2023/04/11/keycloak-joins-cncf-as-an-incubating-project/)
  (11 April 2023): created by Bill Burke and Stian Thorgersen in 2014, accepted as an incubating project;
  used in production by organizations including Accenture, Cisco and Hitachi (Introduction)
- [Google Identity: OpenID Connect](https://developers.google.com/identity/openid-connect/openid-connect):
  Google's OAuth 2.0 authentication conforms to the OpenID Connect specification and is OpenID Certified
  (Introduction)
- [Microsoft Learn: Single sign-on SAML protocol](https://learn.microsoft.com/en-us/entra/identity-platform/single-sign-on-saml-protocol)
  and [OpenID Connect on the Microsoft identity platform](https://learn.microsoft.com/en-us/entra/identity-platform/v2-protocols-oidc):
  Microsoft Entra ID's SAML 2.0 requests and responses for SSO, and OIDC for SSO between OAuth-enabled apps
  (Introduction)
- [RFC 9700](https://www.rfc-editor.org/rfc/rfc9700.html) again: §4.1 insufficient redirect URI validation,
  §4.11 open redirection
- [OpenID Connect Core 1.0](https://openid.net/specs/openid-connect-core-1_0.html) again: §3.1.2.1
  `acr_values`, §5.7 claim stability (only `iss` with `sub` is a unique key)
- [RFC 4178: SPNEGO](https://www.rfc-editor.org/rfc/rfc4178.html): the negotiation mechanism a browser uses to
  offer a Kerberos ticket
- [mod_auth_openidc wiki](https://github.com/OpenIDC/mod_auth_openidc/wiki) and
  [mod_auth_mellon](https://github.com/latchset/mod_auth_mellon): the Apache modules app1, api1 and app2
  use
- sso-web lab runs (PYITE, Dec 2026, Keycloak 26.8.4): alice's and carol's sign-in hops and cookies from
  `pyite-sso-walk`, the discovery document and key set, app1's client, api1's `Require` lines, the realm's
  session and OTP settings, erin's groups from ldap1; and a trial on the same topology (Dec 25, 2026):
  the changed-users and full sync results, frank deleted from ldap1, the realm and master security
  settings, the admin console reachable from ws1, saved events, bob's failure count, the partial export
