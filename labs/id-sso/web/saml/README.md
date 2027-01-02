# app2 signs in with SAML

## Introduction

**What SAML is.** The Security Assertion Markup Language (SAML) 2.0 does the same job as OpenID Connect
in another grammar: the identity provider (IdP) sends the app, the service provider (SP), a signed
statement about the person, an assertion, in Extensible Markup Language (XML) (SAML Core §2).
`sso-reading-saml` takes its messages apart one by one.

**The problem it solves here.** One identity provider should serve every app of the office, and not every
app speaks OpenID Connect. An IdP that speaks both protocols lets one sign-in reach the apps of either
kind, so the person still signs in only once.

**Where it came from.** SAML's words are literally older than OpenID Connect's. The Organization for the Advancement of Structured Information Standards
(OASIS) announced that its members had approved SAML 1.0 as an OASIS Open Standard on 6 November 2002 ([OASIS press release, 6 November 2002](https://www.oasis-open.org/?p=3783)),
and SAML 2.0, the version here, dates from March 2005, the date of its core documents. OpenID
Connect was ratified by the OpenID Foundation's membership in February 2014 ([OpenID Foundation, 26 February 2014](https://openid.net/the-openid-foundation-launches-the-openid-connect-standard/)).

**Where this lab fits.** This is the third lab of the `sso-web` series, after `sso-web-oidc-login` and
`sso-web-tokens`, which gave app1 its sign-in and its orders application programming interface (API) its
access tokens. Here the expenses app, app2, joins the same
identity provider over SAML. `sso-web-directory` comes next and brings the office directory's people to
both apps; `sso-web-logout` later ends app2's sessions with SAML's own single logout.

## Before you start

- `sso-web-oidc-login`: Keycloak's realm `harbor`, its users, and a sign-in followed hop by hop. This lab
  follows the same kind of sign-in in another protocol, so you should know what the ID token, its audience
  and the back channel are. `app2` is open to anyone so far.

**Lab credentials** (lab-only test values, never real passwords): Keycloak user `carol` / `Carol-2026`
(group helpdesk). `kcadm.sh` on `idp` is already signed in as Keycloak's administrator.

> **On Windows.** The browser sign-ins work as on a Mac, through `vm\up.ps1`'s localhost relay, which is on by
> default: this lab's pages always open at their `<lab>--<node>--<port>.localhost:8081` address, the one
> Keycloak and the apps have on file. With the relay off (`-NoLocalhost`) those addresses don't reach the virtual machine (VM),
> so do the sign-ins with `pyite-sso-walk` on `ws1`, which takes the same steps a browser takes and prints
> them.

## Scenario

Harbor's expenses app, `app2`, speaks only Security Assertion Markup Language (SAML) 2.0, not OpenID
Connect. Harbor wants it behind the same identity provider (IdP),
so that carol signs in once for both apps. Today you make `app2` a SAML service provider with Apache's
`mod_auth_mellon`, introduce it to Keycloak and Keycloak to it, sign carol in, and read what `app2` learned
about her.

| Node | Address | Role today |
|---|---|---|
| `idp` | `10.50.0.10` | Keycloak, realm `harbor`, the SAML identity provider |
| `app2` | `10.50.0.22` | the expenses app on Apache; `/whoami` prints what Apache knows about you |
| `ws1` | `10.50.0.31` | a workstation with `pyite-sso-walk` |

## Concepts for this lab

### Assertions, and who makes them

SAML has the same idea as OpenID Connect with older words (the Introduction has the dates). The identity provider signs a statement about
a person, an **assertion**, in Extensible Markup Language (XML). The app that trusts it is the Service
Provider (SP). The assertion travels inside a SAML **Response** (SAML Core §2, §3.2). Its parts:

| Part | Says | Like, in OpenID Connect |
|---|---|---|
| `Issuer` | which identity provider made it | `iss` |
| `Signature` | the identity provider's XML signature | the ID token's signature |
| `Subject` / `NameID` | who it is about | `sub` |
| `Conditions`: `NotBefore`, `NotOnOrAfter`, `AudienceRestriction` | when it is valid, and for which SP | `exp`, `aud` |
| `AuthnStatement` | when and how the person signed in | `auth_time`, `acr` |
| `AttributeStatement` | facts about the person: roles, email | other claims |

SAML was made
for single sign-on between domains: browser cookies are never sent from one Domain Name System (DNS)
domain to another, so a sign-in at one company's site can't simply carry over to a partner's ([SAML
Technical Overview §2.1](https://docs.oasis-open.org/security/saml/Post2.0/sstc-saml-tech-overview-2.0.html)).

Each side has an **entity ID**, a name that is usually a web address. Keycloak's is the realm's issuer,
`http://sso-web--idp--8080.localhost:8081/realms/harbor`. `app2`'s will be
`http://sso-web--app2--80.localhost:8081/mellon/metadata`.

### Metadata: the introductions

SAML needs no discovery call at run time. Each side gives the other an XML **metadata** file once
(SAML Metadata §2): its entity ID, its signing certificate, and its endpoints with the **binding** each
one uses. The SP's main endpoint is its Assertion Consumer Service (ACS), where responses arrive. The
identity provider's are its single sign-on service and its artifact resolution service, which the next section
explains.

### Bindings: how a message gets there

A binding says how a SAML message rides on the Hypertext Transfer Protocol (HTTP) (SAML Bindings §3):

- **HTTP-Redirect** (§3.4): the message is compressed and base64-encoded into the web address of a
  redirect, with its signature in `SigAlg` and `Signature`. It fits small messages, such as the SP's
  **AuthnRequest**, the request to sign someone in.
- **HTTP-POST** (§3.5): the identity provider sends the browser a page with a form holding the signed
  Response, and a script submits it to the SP's ACS. The whole assertion passes through the browser.
- **HTTP-Artifact** (§3.6): the browser carries only an **artifact**, a 44-byte reference, in a redirect.
  The SP then calls the identity provider directly and swaps the artifact for the Response. That call is
  the artifact resolution protocol (SAML Core §3.5), over the back channel.

**Why Artifact in this lab.** With POST, the form is submitted from Keycloak's page to `app2`'s, a
form post from one site to another. PYITE's web proxy treats each `*.localhost` address as its own site
and refuses a cross-site form post, its guard against cross-site request forgery. With Artifact the
browser only follows redirects, so the sign-in works in the browser. And the assertion never passes
through the browser at all.

The refusal is the proxy's, by design, not SAML's: `ws1`'s scripted browser
talks to the nodes directly, with no proxy in the way, so Part 4 runs a POST-binding sign-in from there.

In a real deployment the choice turns on other things. The SAML Technical Overview names the size of the
messages and whether identity information may pass through the browser at all; where it may not, the
Artifact binding may be required. It also notes the cost each way: a Response delivered by POST must be
signed, while with Artifact signing the assertion is not mandated ([SAML Technical Overview §4.6, §5.1.1,
§5.1.3](https://docs.oasis-open.org/security/saml/Post2.0/sstc-saml-tech-overview-2.0.html)).

Artifact
adds a back-channel call per sign-in, so the SP must be able to reach the IdP's resolution service.

### NameID: what the SP calls you

The `NameID` is the name the assertion gives the person. Its **format** says what kind of name
(SAML Core §8.3): an email address, a **persistent** name (the same opaque name for this SP every time,
§8.3.7), or a **transient** one (a new opaque name each sign-in, §8.3.8; SAML Technical Overview §4.5).

Keycloak can also send the
username itself.

## Part 1 — Metadata in both directions

### The idea

`mellon_create_metadata`, a script that comes with `mod_auth_mellon`, makes `app2`'s key, certificate and
metadata (mod_auth_mellon README). `app2` then needs Keycloak's metadata, which Keycloak publishes at
`/realms/harbor/protocol/saml/descriptor`. Two edits fit them to this lab: `app2` asks for the artifact
binding first, and it reaches Keycloak's artifact resolution service at the lab name `idp`.

```show
title: "The two metadata files on app2"
text: "Step through what each file tells the other side."
simplifies: "Certificates, key descriptors and logout services are left out; only the entries this lab uses are drawn."
scene:
  type: tree
  layout: outline
  from: "sso-web-saml: sp.xml and idp.xml in /etc/apache2/mellon on app2"
  nodes:
    - {id: sp, label: "sp.xml: app2"}
    - {id: spid, label: "entityID …/metadata", parent: sp}
    - {id: acsa, label: "ACS 0: Artifact", parent: sp}
    - {id: acsp, label: "ACS 1: POST", parent: sp}
    - {id: idp, label: "idp.xml: Keycloak"}
    - {id: idpid, label: "entityID …/realms/harbor", parent: idp}
    - {id: sso, label: "SSO: POST/Redirect/SOAP", parent: idp}
    - {id: ars, label: "artifact resolution", parent: idp}
simulate:
  - caption: "app2's entity ID is the address of its metadata page, under mellon's endpoint /mellon."
    mark: {sp: info, spid: ok}
  - caption: "Its first ACS takes artifacts at /mellon/artifactResponse; POST at /mellon/postResponse stays as the second."
    mark: {acsa: {text: default, tone: ok}, acsp: muted}
  - caption: "Keycloak's single sign-on service takes requests in three bindings at the browser address. app2 will use Redirect."
    mark: {idp: info, idpid: ok, sso: info}
  - caption: "The artifact resolution service is rewritten to http://idp:8080: app2 calls it inside the lab."
    mark: {ars: {text: "back channel", tone: ok}}
  - caption: "Outcome: each side knows the other's name, keys and endpoints, so no setting has to be typed twice."
```

**Predict.** `app2` resolves artifacts itself. Why can't it use the address Keycloak publishes for
that service, the browser address?

**Task 1.** On `app2`, make the SP's key, certificate and metadata, then fetch Keycloak's. Run it once:
the `mv` lines expect only the three new files.

```bash on:app2
mkdir -p /etc/apache2/mellon; cd /etc/apache2/mellon
SP=http://sso-web--app2--80.localhost:8081
mellon_create_metadata "$SP/mellon/metadata" "$SP/mellon"
mv ./*.key sp.key; mv ./*.cert sp.cert; mv ./*.xml sp.xml
sed -i "s#<AssertionConsumerService Binding=\"urn:oasis:names:tc:SAML:2.0:bindings:HTTP-POST\" Location=\"$SP/mellon/postResponse\" index=\"0\"/>#<AssertionConsumerService Binding=\"urn:oasis:names:tc:SAML:2.0:bindings:HTTP-Artifact\" Location=\"$SP/mellon/artifactResponse\" index=\"0\" isDefault=\"true\"/>\n    <AssertionConsumerService Binding=\"urn:oasis:names:tc:SAML:2.0:bindings:HTTP-POST\" Location=\"$SP/mellon/postResponse\" index=\"1\"/>#" sp.xml
curl -sf http://idp:8080/realms/harbor/protocol/saml/descriptor > idp.xml
sed -i 's#Location="http://sso-web--idp--8080.localhost:8081/realms/harbor/protocol/saml/resolve"#Location="http://idp:8080/realms/harbor/protocol/saml/resolve"#' idp.xml
```

- `mellon_create_metadata <entity ID> <endpoint URL>` (a Uniform Resource Locator, URL, is a web address) writes a key, a certificate and the metadata, named
  after the entity ID; the `mv` line gives them short names. The endpoint address is mellon's base path,
  `/mellon`, at the browser address.
- The first `sed` swaps the generated ACS line (POST, index 0) for two: Artifact as index 0 and the
  default, then POST as index 1.
- `curl -sf` fetches Keycloak's metadata inside the lab; `-f` fails on an error page instead of saving it.
- The last `sed` points `ArtifactResolutionService` at `http://idp:8080`, since `app2`'s own call never
  goes through the browser's proxy.

Look at the entity ID and Keycloak's services:

```bash on:app2
grep -o 'EntityDescriptor[^>]*entityID="[^"]*"' /etc/apache2/mellon/sp.xml
grep -o '<[a-z:]*ArtifactResolutionService[^>]*>' /etc/apache2/mellon/idp.xml
grep -o '<[a-z:]*SingleSignOnService[^>]*>' /etc/apache2/mellon/idp.xml | head -3
```

### What happened

```text
EntityDescriptor entityID="http://sso-web--app2--80.localhost:8081/mellon/metadata"
<md:ArtifactResolutionService Binding="urn:oasis:names:tc:SAML:2.0:bindings:SOAP" Location="http://idp:8080/realms/harbor/protocol/saml/resolve" index="0">
<md:SingleSignOnService Binding="urn:oasis:names:tc:SAML:2.0:bindings:HTTP-POST" Location="http://sso-web--idp--8080.localhost:8081/realms/harbor/protocol/saml">
<md:SingleSignOnService Binding="urn:oasis:names:tc:SAML:2.0:bindings:HTTP-Redirect" Location="http://sso-web--idp--8080.localhost:8081/realms/harbor/protocol/saml">
<md:SingleSignOnService Binding="urn:oasis:names:tc:SAML:2.0:bindings:SOAP" Location="http://sso-web--idp--8080.localhost:8081/realms/harbor/protocol/saml">
```

Each binding is a Uniform Resource Name (URN) from the SAML specifications. The artifact resolution
service uses the `SOAP` binding: a direct web-service call, not a browser redirect. The single sign-on
services stay at the browser address, because the browser carries the request there. The browser
address of the artifact service would mean nothing on `app2`, which is not behind PYITE's proxy.

```quiz
question: "Why does app2 list the Artifact ACS first, as index 0 and default?"
choices:
  - text: "So that its sign-in requests ask Keycloak to answer with an artifact rather than a form post"
    correct: true
    why: "The SP names the ACS it wants answers at; with the artifact one, the browser only follows redirects."
  - text: "Keycloak reads only the first ACS"
    why: "Keycloak keeps both; the order sets app2's default."
  - text: "POST can't be signed"
    why: "POST responses are signed too; the lab avoids POST because of the cross-site form post."
```

## Part 2 — app2 as a SAML client in Keycloak

### The idea

In Keycloak an SP is a client with protocol `saml`, and its client ID is the SP's entity ID: requests
from `app2` name it as their issuer (Keycloak Server Administration Guide, SAML clients). The client's
attributes say how Keycloak answers: which binding, what it signs, and which `NameID` it sends.

```show
title: "The settings Keycloak keeps for app2"
text: "Step through the client's attributes by what they decide."
simplifies: "Seven of the client's attributes are shown; the assertion consumer and logout addresses Task 2 also sets are left out."
scene:
  type: table
  from: "sso-web-saml: solution task 2 and the Task 2 check, kcadm.sh on idp"
tables:
  "app2's SAML client":
    columns: [attribute, value, decides]
    rows:
      - [saml.artifact.binding, "true", answer with an artifact]
      - [saml.force.post.binding, "false", don't force POST]
      - [saml_artifact_binding_url, "…/mellon/artifactResponse", where the artifact goes]
      - [saml.assertion.signature, "true", sign the assertion]
      - [saml.server.signature, "true", sign the whole response]
      - [saml_name_id_format, username, NameID is the username]
      - [saml_force_name_id_format, "true", whatever app2 asks for]
simulate:
  - caption: "The binding: an artifact, sent to app2's artifact endpoint, and no forced POST."
    mark: {"app2's SAML client": {saml.artifact.binding: ok, saml.force.post.binding: ok, saml_artifact_binding_url: ok}}
  - caption: "The signatures: Keycloak signs the assertion and the response around it, with the key in its metadata."
    mark: {"app2's SAML client": {saml.assertion.signature: ok, saml.server.signature: ok}}
  - caption: "The name: carol's username, sent even if app2's request asks for another format."
    mark: {"app2's SAML client": {saml_name_id_format: info, saml_force_name_id_format: info}}
  - caption: "Outcome: Keycloak knows app2 by its entity ID and answers it the way app2's metadata asks."
```

**Predict.** What would happen to `app2`'s sign-ins if the client ID were `app2` instead of the entity ID?

**Task 2.** On `idp`, create the SAML client for `app2`:

```bash on:idp
SP=http://sso-web--app2--80.localhost:8081
kcadm.sh create clients -r harbor -s clientId="$SP/mellon/metadata" -s 'name=app2 (expenses)' -s protocol=saml \
  -s "redirectUris=[\"$SP/mellon/artifactResponse\",\"$SP/mellon/postResponse\"]" \
  -s 'attributes."saml.artifact.binding"=true' -s 'attributes."saml.force.post.binding"=false' \
  -s "attributes.\"saml_artifact_binding_url\"=$SP/mellon/artifactResponse" \
  -s "attributes.\"saml_assertion_consumer_url_artifact\"=$SP/mellon/artifactResponse" \
  -s "attributes.\"saml_assertion_consumer_url_post\"=$SP/mellon/postResponse" \
  -s "attributes.\"saml_single_logout_service_url_redirect\"=$SP/mellon/logout" \
  -s 'attributes."saml.client.signature"=false' -s 'attributes."saml.assertion.signature"=true' \
  -s 'attributes."saml.server.signature"=true' -s 'attributes."saml_name_id_format"=username' \
  -s 'attributes."saml_force_name_id_format"=true'
```

- `protocol=saml` makes it a SAML client; `clientId` is `app2`'s entity ID.
- `redirectUris` lists both of mellon's response endpoints; Keycloak sends answers only there.
- The `saml_assertion_consumer_url_*` attributes are the ACS addresses per binding, and
  `saml_single_logout_service_url_redirect` is mellon's logout endpoint, for later.
- `saml.client.signature=false`: Keycloak doesn't require `app2` to sign its requests. Mellon signs
  them anyway, as hop 2 in Part 3 shows.
- The other attributes are the ones on the card.

### What happened

Keycloak now accepts an AuthnRequest whose issuer is `app2`'s entity ID, and answers with an artifact.
With the client ID `app2`, Keycloak would find no client for the request's issuer and refuse to sign
anyone in.

```quiz
question: "Keycloak signs the assertion. Where does app2 get the key to check that signature?"
choices:
  - text: "From idp.xml, the metadata it fetched in Task 1"
    correct: true
    why: "Metadata carries the identity provider's signing certificate (SAML Metadata §2.4.1.1); app2 trusts what it signed."
  - text: "From Keycloak, at each sign-in"
    why: "SAML has no key discovery at run time; the metadata was exchanged once."
  - text: "From app2's own certificate, sp.cert"
    why: "sp.cert is app2's key pair for its own signatures, not Keycloak's."
```

## Part 3 — carol signs in

### The idea

`mod_auth_mellon` sends anyone without a session to Keycloak with an AuthnRequest, takes the artifact at
`/mellon/artifactResponse`, resolves it, checks the Response, and sets its own session cookie. It uses the
Lasso library for the SAML work (mod_auth_mellon README).

```show
title: "carol signs in to app2"
text: "Step through the six browser hops and the back-channel call that resolves the artifact."
simplifies: "Values are cut where the walk cuts them. The artifact resolution (step 5) isn't in the walk's output: app2 makes it directly, during hop 5."
scene:
  type: ladder
  from: "sso-web-saml: pyite-sso-walk --user carol on ws1; SAML Bindings §3.4 and §3.6"
  parties: [{browser: "browser (ws1)"}, {app2: "app2 (mellon)"}, {kc: "Keycloak (idp)"}]
simulate:
  - caption: "Hops 1 and 2: /whoami has no session, so mellon sends the browser to /mellon/login, and from there to Keycloak with a signed AuthnRequest in the address."
    send: [{from: browser, to: app2, label: "GET /whoami, then /mellon/login"},
           {from: app2, to: browser, label: "303 → Keycloak, SAMLRequest",
            pdu: {proto: SAML AuthnRequest (Redirect), SAMLRequest: "lZJva9sw…", RelayState: "…app2…/whoami", SigAlg: "…#rsa-sha256", Signature: "Qz0pTZgc…"}, new: [SAMLRequest]}]
  - caption: "Hop 3: Keycloak checks the request's issuer against its clients and shows the sign-in form."
    send: [{from: browser, to: kc, label: "GET …/protocol/saml?SAMLRequest=…"}, {from: kc, to: browser, label: "200 sign-in form"}]
  - caption: "Hop 4: carol's password goes to Keycloak only. Keycloak answers with an artifact, not the assertion."
    send: [{from: browser, to: kc, label: "POST login-actions/authenticate"},
           {from: kc, to: browser, label: "302 → /mellon/artifactResponse",
            pdu: {proto: SAML artifact (Artifact), SAMLart: "AAQAAD7/…", RelayState: "…app2…/whoami"}, new: [SAMLart]}]
    mark: {kc: "session for carol"}
  - caption: "Hop 5: the browser hands the artifact to app2."
    send: [{from: browser, to: app2, label: "GET /mellon/artifactResponse?SAMLart=…"}]
  - caption: "Back channel: app2 swaps the artifact for the signed Response at http://idp:8080, then checks it."
    send: [{from: app2, to: kc, label: "ArtifactResolve (SOAP)"}, {from: kc, to: app2, label: "ArtifactResponse: signed Response"}]
    mark: {app2: "signature ok"}
  - caption: "app2 sets mellon-cookie and sends carol back to /whoami (hop 6): 200, user carol."
    send: [{from: app2, to: browser, label: "303 → /whoami + mellon-cookie"}, {from: browser, to: app2, label: "GET /whoami"},
           {from: app2, to: browser, label: "200 user: carol"}]
  - caption: "Outcome: carol is signed in to app2, and the assertion went from Keycloak to app2 without passing through her browser."
```

**Predict.** Hop 5 takes longer than the other hops to app2. What is `app2` doing while the browser waits?

**Task 3.** On `app2`, write the site with SAML sign-on, turn the module on, and restart Apache:

```bash on:app2
cat > /etc/apache2/sites-available/app2.conf <<'CONF'
<VirtualHost *:80>
  ServerName sso-web--app2--80.localhost
  DocumentRoot /var/www/app2
  ScriptAlias /whoami /usr/lib/cgi-bin/whoami
  <Location />
    MellonEnable auth
    MellonEndpointPath /mellon
    MellonIdP IDP
    MellonSPPrivateKeyFile /etc/apache2/mellon/sp.key
    MellonSPCertFile /etc/apache2/mellon/sp.cert
    MellonSPMetadataFile /etc/apache2/mellon/sp.xml
    MellonIdPMetadataFile /etc/apache2/mellon/idp.xml
    MellonSecureCookie On
    AuthType Mellon
    Require valid-user
  </Location>
</VirtualHost>
CONF
a2enmod -q auth_mellon
systemctl restart apache2
```

- `MellonEnable auth` with `Require valid-user`: every page needs a signed-in person (mod_auth_mellon README).
- `MellonEndpointPath /mellon`: where mellon answers itself (`/mellon/login`, `/mellon/metadata`, the
  ACS); it must match the endpoint address in Task 1.
- `MellonIdP IDP` puts the identity provider's entity ID in an attribute named `IDP`, which the page sees
  as `MELLON_IDP`.
- The four file lines are Task 1's key, certificate and both metadata files.
- `MellonSecureCookie On` marks mellon's cookies Secure. Mellon marks one of them `SameSite=None`, and a
  browser keeps such a cookie only if it is Secure (the cookie specification draft `draft-ietf-httpbis-rfc6265bis`).

**In the browser.** [Open app2](web:app2:80) and choose **Who am I?**. If your browser is still signed in
to Keycloak from `app1`, you won't see a form: Keycloak's session signs you in as that person. That is
single sign-on. To sign in as carol, use a private window. On `ws1`:

```bash on:ws1
pyite-sso-walk --user carol --password Carol-2026 http://sso-web--app2--80.localhost:8081/whoami
```

### What happened

```text
 1 -> GET http://sso-web--app2--80.localhost:8081/whoami
   <- 303 See Other (17 ms)  Location: http://sso-web--app2--80.localhost:8081/mellon/login?ReturnTo=http://sso-web--app2--80.localhost:8081/whoami&IdP=http://sso-web--idp--8080.localhost:8081/realms/harbor
 2 -> GET http://sso-web--app2--80.localhost:8081/mellon/login?ReturnTo=…
   <- 303 See Other (17 ms)  Location: http://sso-web--idp--8080.localhost:8081/realms/harbor/protocol/saml?SAMLRequest=lZJva9sw…&RelayState=http://sso-web--app2--80.localhost:8081/whoami&SigAlg=http://www.w3.org/2001/04/xmldsig-more#rsa-sha256&Signature=Qz0pTZgc…  sets mellon-cookie
 3 -> GET http://sso-web--idp--8080.localhost:8081/realms/harbor/protocol/saml?SAMLRequest=lZJva9sw…&…
   <- 200 OK (512 ms)  sets AUTH_SESSION_ID, KC_AUTH_SESSION_HASH, KC_RESTART
   page: the sign-in form; filling it in as carol
 4 -> POST http://sso-web--idp--8080.localhost:8081/realms/harbor/login-actions/authenticate?…&client_id=http://sso-web--app2--80.localhost:8081/mellon/metadata&…
   <- 302 Found (114 ms)  Location: http://sso-web--app2--80.localhost:8081/mellon/artifactResponse?SAMLart=AAQAAD7/…&RelayState=http://sso-web--app2--80.localhost:8081/whoami  sets -KC_RESTART, KEYCLOAK_IDENTITY, KEYCLOAK_SESSION
 5 -> GET http://sso-web--app2--80.localhost:8081/mellon/artifactResponse?SAMLart=AAQAAD7/…&RelayState=…
   <- 303 See Other (142 ms)  Location: http://sso-web--app2--80.localhost:8081/whoami  sets mellon-cookie
 6 -> GET http://sso-web--app2--80.localhost:8081/whoami
   <- 200 OK (4 ms)
final: 200 at http://sso-web--app2--80.localhost:8081/whoami: user: carol MELLON_IDP=http://sso-web--idp--8080.localhost:8081/realms/harbor …
```

Hop 2 is the Redirect binding: the request rides in `SAMLRequest`, signed with `rsa-sha256`. `RelayState`
carries the page to return to. At hop 4 the `client_id` is `app2`'s entity ID, and the answer is only
`SAMLart`. Hop 5 took 142 ms: `app2` was calling Keycloak to resolve the artifact.

Then mellon checked
the Response's signature against `idp.xml` and its conditions. The Web Browser SSO profile asks the SP to
check the audience, the time window and that the response answers its own request (SAML Profiles §4.1.4.3).

```quiz
question: "Someone copies the SAMLart value from hop 4's address. What do they hold?"
choices:
  - text: "A one-time reference; only an SP that Keycloak knows can resolve it, and only once"
    correct: true
    why: "The identity provider gives the message only to the party it was meant for, and an artifact is used once (SAML Core §3.5.3)."
  - text: "carol's signed assertion"
    why: "The assertion never reached the browser; only the reference did."
  - text: "carol's password, encoded"
    why: "The password went to Keycloak's form at hop 4 and nowhere else."
```

## Part 4 — The assertion itself: a sign-in that starts at Keycloak

### The idea

So far `app2` asked first: it sent an AuthnRequest, and Keycloak answered it. SAML also allows the other
way round. In an **IdP-initiated** sign-in the person starts at the identity provider, often from a portal
page of app links, and the identity provider sends the SP a Response nobody asked for (SAML Profiles
§4.1.5, "Unsolicited Responses"). Keycloak offers one page per SAML client for it,
`/realms/harbor/protocol/saml/clients/<name>`, once the client has an **IdP-initiated SSO URL name**
(Keycloak Server Administration Guide, SAML clients).

The guide says Keycloak's IdP-initiated login
"prefers POST over REDIRECT binding"; with `app2`'s POST ACS on file, it answers with a form that posts
itself, even with the artifact binding on for SP-initiated sign-ins.

That gives you what the artifact binding hid: the signed Response itself. `MellonSamlResponseDump On`
makes `mod_auth_mellon` keep the Response it received in `MELLON_SAML_RESPONSE` (mod_auth_mellon README),
and `/whoami` prints it. With the artifact binding the variable stays empty, since mellon fetched the
Response itself and has no form value to keep.

In the browser this sign-in is refused: the form would post from Keycloak's page to `app2`'s, a cross-site
form post, which PYITE's web proxy refuses by design (Concepts). Do it from `ws1`.

```show
title: "carol starts at Keycloak"
text: "Step through an IdP-initiated sign-in with the POST binding, and what the Response says."
simplifies: "The values are the walk's own lines; the XML itself is printed under What happened."
scene:
  type: ladder
  from: "sso-web-saml: pyite-sso-walk on ws1 to Keycloak's IdP-initiated page for app2"
  parties: [{ws1: "ws1 (the walk)"}, {idp: "idp (Keycloak)"}, {app2: "app2 (mellon)"}]
simulate:
  - caption: "carol opens Keycloak's page for app2 and signs in there. No AuthnRequest was sent."
    send:
      - {from: ws1, to: idp, label: "GET …/protocol/saml/clients/app2"}
      - {from: idp, to: ws1, label: "200: the sign-in form"}
      - {from: ws1, to: idp, label: "POST …/login-actions/authenticate"}
  - caption: "Keycloak answers 200 with a form that posts itself: the signed Response, for app2's POST ACS."
    send:
      - {from: idp, to: ws1, label: "200: form, SAMLResponse=…",
         pdu: {proto: SAML Response, Issuer: "…/realms/harbor", Destination: "…/mellon/postResponse",
               Audience: "…/mellon/metadata", NameID: carol, signed: "response, assertion"}}
  - caption: "The walk submits it, as a page's script would. mellon checks it and sets its session cookie."
    send:
      - {from: ws1, to: app2, label: "POST /mellon/postResponse"}
      - {from: app2, to: ws1, label: "303: to /whoami, sets mellon-cookie"}
    mark: {app2: {text: "checks the Response", tone: info}}
  - caption: "RelayState /whoami said where to go next. The page names carol and holds the Response."
    send:
      - {from: ws1, to: app2, label: "GET /whoami"}
      - {from: app2, to: ws1, label: "200: user: carol, MELLON_SAML_RESPONSE=…"}
    mark: {app2: {text: "user: carol", tone: ok}}
  - caption: "Outcome: the same trust, the other door. The Response passed through the browser this time, so its signature and conditions do all the work."
```

**Predict.** An unsolicited Response has no `InResponseTo`. Which check that `app2` makes in an
SP-initiated sign-in can't it make here?

**Task 4.** On `idp`, give `app2`'s client an IdP-initiated SSO URL name, and a relay state, the page
`app2` opens afterwards:

```bash on:idp
id=$(kcadm.sh get clients -r harbor -q clientId=http://sso-web--app2--80.localhost:8081/mellon/metadata --fields id --format csv --noquotes)
kcadm.sh update "clients/$id" -r harbor -s 'attributes."saml_idp_initiated_sso_url_name"=app2' \
  -s 'attributes."saml_idp_initiated_sso_relay_state"=/whoami'
```

- `saml_idp_initiated_sso_url_name` is the last part of the page's address, `…/clients/app2`.
- `saml_idp_initiated_sso_relay_state` is sent along as `RelayState`; mellon goes there after the sign-in
  (otherwise to `MellonDefaultLoginPath`, `/` by default).

On `app2`, keep the Response mellon receives, and restart Apache:

```bash on:app2
sed -i 's#^    MellonIdP IDP#    MellonIdP IDP\n    MellonSamlResponseDump On#' /etc/apache2/sites-available/app2.conf
systemctl restart apache2
```

- The `sed` adds `MellonSamlResponseDump On` under `MellonIdP IDP`, inside the `<Location />` of Task 3.

On `ws1`, sign carol in from Keycloak's side, read what the walk saw, and keep the Response:

```bash on:ws1
pyite-sso-walk --user carol --password Carol-2026 --show http://sso-web--idp--8080.localhost:8081/realms/harbor/protocol/saml/clients/app2 | tee /root/idp-init.txt | grep -v '^MELLON_SAML_RESPONSE'
sed -n 's/^MELLON_SAML_RESPONSE=//p' /root/idp-init.txt > /root/resp.b64
```

Then read the whole Response, as a SAML tracer in a browser would show it:

```bash on:ws1
python3 -c 'import base64, sys, xml.dom.minidom as m; print(m.parseString(base64.b64decode(sys.stdin.read())).toprettyxml(indent=" "))' < /root/resp.b64 | grep -v '^ *$' | cut -c1-150
```

- `base64.b64decode` undoes the POST binding's base64 (SAML Bindings §3.5.4); `toprettyxml` puts each
  element on its own line. `cut -c1-150` keeps long lines, the signature values among them, readable.

### What happened

In a capture run (long lines cut with …):

```text
 1 -> GET http://sso-web--idp--8080.localhost:8081/realms/harbor/protocol/saml/clients/app2
   <- 200 OK (66 ms)  sets AUTH_SESSION_ID, KC_AUTH_SESSION_HASH, KC_RESTART
   page: the sign-in form; filling it in as carol
 2 -> POST http://sso-web--idp--8080.localhost:8081/realms/harbor/login-actions/authenticate?session_code=ujQ4VtsM…
   <- 200 OK (74 ms)  sets -KC_RESTART, KEYCLOAK_IDENTITY, KEYCLOAK_SESSION
   page: a form that posts itself (SAML POST binding)
     Issuer: http://sso-web--idp--8080.localhost:8081/realms/harbor
     Destination: http://sso-web--app2--80.localhost:8081/mellon/postResponse
     Audience: http://sso-web--app2--80.localhost:8081/mellon/metadata
     NameID: carol
     valid: 2026-12-26T01:34:08.106Z to 2026-12-26T01:35:08.106Z
     signed: the response, the assertion
 3 -> POST http://sso-web--app2--80.localhost:8081/mellon/postResponse
   <- 303 See Other (23 ms)  Location: http://sso-web--app2--80.localhost:8081/whoami  sets mellon-cookie
 4 -> GET http://sso-web--app2--80.localhost:8081/whoami
   <- 200 OK (7 ms)
final: 200 at http://sso-web--app2--80.localhost:8081/whoami: user: carol MELLON_IDP=http://sso-web--idp--8080.localhost:8081/realms/harbor …
```

The ladder is four requests: no AuthnRequest, and no artifact. `page:` shows the walk found the form that
posts itself and read the Response before posting it, unchecked: reading, not trusting. The Response
itself, trimmed where marked:

```text
<?xml version="1.0" ?>
<samlp:Response xmlns:samlp="urn:oasis:names:tc:SAML:2.0:protocol" xmlns:saml="urn:oasis:names:tc:SAML:2.0:assertion" Destination="http://sso-web--app…
 <saml:Issuer>http://sso-web--idp--8080.localhost:8081/realms/harbor</saml:Issuer>
 <dsig:Signature xmlns:dsig="http://www.w3.org/2000/09/xmldsig#">
  <dsig:SignedInfo>
   <dsig:CanonicalizationMethod Algorithm="http://www.w3.org/2001/10/xml-exc-c14n#"/>
   <dsig:SignatureMethod Algorithm="http://www.w3.org/2001/04/xmldsig-more#rsa-sha256"/>
   <dsig:Reference URI="#ID_a92a39f0-95e5-4872-81d1-de656bbd38f6">
   …
  </dsig:SignedInfo>
  <dsig:SignatureValue>GzkskSsKHuFzsVKlRwSqDIEC3JsmBdIe4bsfvTXSRV+R7amygVB7hobtT2nXhebs2pa0KXjwZLgV1GQGMOQh1IjWj13KrVZnOvFNnkIQkyuhVZ9p4xx5W+EriDUvvrm…
  <dsig:KeyInfo>
   <dsig:KeyName>W17rz3sec4jQgEnmQ41uhNW0P84FSeWCitE-Z_2WCY8</dsig:KeyName>
   …
 </dsig:Signature>
 <samlp:Status>
  <samlp:StatusCode Value="urn:oasis:names:tc:SAML:2.0:status:Success"/>
 </samlp:Status>
 <saml:Assertion ID="ID_542fe556-117f-4932-b06d-9465703bb835" IssueInstant="2026-12-26T01:34:10.106Z" Version="2.0">
  <saml:Issuer>http://sso-web--idp--8080.localhost:8081/realms/harbor</saml:Issuer>
  <dsig:Signature xmlns:dsig="http://www.w3.org/2000/09/xmldsig#">
   …
  </dsig:Signature>
  <saml:Subject>
   <saml:NameID Format="urn:oasis:names:tc:SAML:1.1:nameid-format:unspecified">carol</saml:NameID>
   <saml:SubjectConfirmation Method="urn:oasis:names:tc:SAML:2.0:cm:bearer">
    <saml:SubjectConfirmationData NotOnOrAfter="2026-12-26T01:39:08.106Z" Recipient="http://sso-web--app2--80.localhost:8081/mellon/postResponse"/>
   </saml:SubjectConfirmation>
  </saml:Subject>
  <saml:Conditions NotBefore="2026-12-26T01:34:08.106Z" NotOnOrAfter="2026-12-26T01:35:08.106Z">
   <saml:AudienceRestriction>
    <saml:Audience>http://sso-web--app2--80.localhost:8081/mellon/metadata</saml:Audience>
   </saml:AudienceRestriction>
  </saml:Conditions>
  <saml:AuthnStatement AuthnInstant="2026-12-26T01:34:10.106Z" SessionIndex="noEZ8BKT8GTGFcdAIMlY4uP5::737f94d5-28ed-41a3-977d-7293903a32b4" SessionNo…
   <saml:AuthnContext>
    <saml:AuthnContextClassRef>urn:oasis:names:tc:SAML:2.0:ac:classes:unspecified</saml:AuthnContextClassRef>
   </saml:AuthnContext>
  </saml:AuthnStatement>
  <saml:AttributeStatement>
   <saml:Attribute Name="Role" NameFormat="urn:oasis:names:tc:SAML:2.0:attrname-format:basic">
    <saml:AttributeValue xmlns:xs="http://www.w3.org/2001/XMLSchema" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xsi:type="xs:string">user</…
   </saml:Attribute>
   … (six more Role attributes)
  </saml:AttributeStatement>
 </saml:Assertion>
</samlp:Response>
```

Every part from the Concepts table is there. The `Issuer`, then a `Signature` over the whole Response,
then the `Assertion` with its own `Issuer` and its own `Signature`: Keycloak signed both, as
`saml.server.signature` and `saml.assertion.signature` asked in Task 2.

`SubjectConfirmationData` names
the address the assertion may be delivered to (`Recipient`) and a deadline (`NotOnOrAfter`).
`Conditions` holds the validity window and the `AudienceRestriction`: this assertion is for `app2` and
nobody else, which Part 6 tests.

The `AuthnStatement` says when carol signed in, and the
`AttributeStatement` carries her roles, the `MELLON_Role` lines on `/whoami`. There is no
`InResponseTo`: nobody asked.

```quiz
question: "An IdP-initiated Response reaches app2. What can app2 not check, that it checks in an SP-initiated sign-in?"
choices:
  - text: "That the Response answers a request app2 itself sent (InResponseTo)"
    correct: true
    why: "An unsolicited Response answers no request (SAML Profiles §4.1.5), so an SP that accepts one gives up tying it to a sign-in it started."
  - text: "The signature"
    why: "The Response and the assertion are signed either way; app2 checks them against idp.xml."
  - text: "The audience"
    why: "The AudienceRestriction is in every assertion; Part 6 shows app2 refusing a wrong one."
```

## Part 5 — Username or transient

### The idea

A username `NameID` tells `app2` who carol is, which an expenses app needs: her claims must still be
hers tomorrow. A transient one tells it only "someone Keycloak vouches for", with a new opaque name at
every sign-in (SAML Core §8.3.8; Technical Overview §4.5). That protects privacy where an app needs no identity, but an app that
files data under the name loses it at the next sign-in.

The **Runs** tab signs carol in twice and prints
the name `app2` got each time; its lever sets the format on `idp`.

```show
title: "Two sign-ins of carol, two NameID formats"
text: "Step through a run with each lever choice and the names app2 got."
simplifies: "The transient names are shortened to G-…; each is G- and a random identifier, different every time."
scene:
  type: table
  from: "sso-web-saml: the Runs tab, lever nameid on idp, pyite-sso-walk twice on ws1"
tables:
  "the name app2 got":
    columns: [format, sign-in 1, sign-in 2]
    rows: []
simulate:
  - caption: "username: carol both times. app2 can file her expense claims under carol."
    tables: {"the name app2 got": {set: [[username, carol, carol]]}}
    mark: {"the name app2 got": {username: ok}}
  - caption: "transient: a new G-… name at each sign-in, and the two differ. app2 can't tell it is the same person."
    tables: {"the name app2 got": {set: [[transient, "G-… (one)", "G-… (another)"]]}}
    mark: {"the name app2 got": {transient: warn}}
  - caption: "Outcome: the format decides what an SP can know. Choose the least the app needs to work."
```

**Predict.** With a transient `NameID`, will `user:` on `/whoami` be carol, empty, or something else?

**In the Runs tab** (after Task 4): each run signs carol in twice from `app2` and once from Keycloak.
Leave the audience lever at **app2's entity ID**. Run with **The username** and pin it, set the name lever
to **Transient (a new name each time)**, run again and compare. **Reset** puts the username format back,
which the checks need (they look for `user: carol`).

### What happened

With the username format both sign-ins gave `user: carol`. With transient, each gave a different name
starting with `G-`, and `REMOTE_USER` followed it, because mellon takes the user name from the `NameID`.
Keycloak forced the format you set, whatever `app2` asked for, since `saml_force_name_id_format` is
`true`.

```quiz
question: "A help desk tool only needs to know that someone from Harbor signed in. Which NameID format fits?"
choices:
  - text: "Transient: it vouches for the person without telling the tool who they are"
    correct: true
    why: "A transient name is opaque and new at every sign-in (SAML Core §8.3.8; Technical Overview §4.5), so the tool learns no identity."
  - text: "Username: more information is always safer"
    why: "Sending more than an app needs only widens what can leak from it."
  - text: "Persistent: it changes every time"
    why: "A persistent name stays the same for that SP (§8.3.7); transient is the one that changes."
```

## Part 6 — An assertion for someone else

### The idea

A signed assertion proves who made it. It doesn't say the SP holding it was meant to get it. That is the
`AudienceRestriction`'s job: an SP must refuse an assertion whose audience doesn't include its own entity
ID (SAML Core §2.5.1.4; Profiles §4.1.4.3). Without that check, an SP could be handed an assertion that
Keycloak signed for another app, and let its holder in.

Keycloak uses a SAML client's client ID as the
audience, and the client ID is the SP's entity ID; so if the two drift apart, as after a careless rename,
every assertion for `app2` carries the wrong audience.

The **Runs** tab's second lever renames `app2`'s client in Keycloak to another entity ID, `…/mellon/other`.
`app2` itself still calls itself `…/mellon/metadata` (its `sp.xml`).

```show
title: "The audience lever, three sign-ins"
text: "Step through a run with each audience and where each sign-in ends."
simplifies: "Only the walk's last line and the audience the walk read are shown."
scene:
  type: table
  from: "sso-web-saml: the Runs tab, lever audience on idp; app2's error log"
tables:
  "where carol's sign-ins end":
    columns: [client ID at Keycloak, from app2, from Keycloak]
    rows: []
simulate:
  - caption: "app2's own entity ID: both kinds of sign-in end with user: carol."
    tables: {"where carol's sign-ins end": {set: [["…/mellon/metadata", "user: carol", "user: carol"]]}}
    mark: {"where carol's sign-ins end": {"…/mellon/metadata": ok}}
  - caption: "Renamed to …/mellon/other: Keycloak refuses app2's own request, and app2 refuses the assertion Keycloak sends unasked."
    tables: {"where carol's sign-ins end": {set: [["…/mellon/other", "final: 400", "final: 400"]]}}
    mark: {"where carol's sign-ins end": {"…/mellon/other": warn}}
  - caption: "Outcome: the signature was good both times. The audience decided, and app2's log says so."
```

**Predict.** With the client renamed, which side refuses the sign-in that starts at `app2`, and which the
one that starts at Keycloak?

**In the Runs tab** (after Task 4): with the name lever at **The username**, run with the audience lever at
**app2's entity ID** and pin it, set it to **another entity ID**, run again and compare. Then read why
`app2` refused, on `app2`:

```bash on:app2
grep 'Invalid Audience' /var/log/apache2/error.log | tail -1
```

**Reset** puts `app2`'s entity ID back.

### What happened

In a capture run, the run's lines for each lever setting, the walk from `app2` with the client renamed,
and `app2`'s log (long lines cut with …):

```text
from app2, sign-in 1: user: carol
from app2, sign-in 2: user: carol
from Keycloak (IdP-initiated): Audience: http://sso-web--app2--80.localhost:8081/mellon/metadata; user: carol

from app2, sign-in 1: final: 400
from app2, sign-in 2: final: 400
from Keycloak (IdP-initiated): Audience: http://sso-web--app2--80.localhost:8081/mellon/other; final: 400

 3 -> GET http://sso-web--idp--8080.localhost:8081/realms/harbor/protocol/saml?SAMLRequest=lZJva9sw…&RelayState=http://sso-web--app2--80.localhost:8081/whoami
   <- 400 Bad Request (69 ms)

[auth_mellon:error] … Invalid Audience in Conditions. Should be 'http://sso-web--app2--80.localhost:8081/mellon/metadata', but was 'http://sso-web--app2--80.localhost:8081/mellon/other'
```

<details class="deeper"><summary>Reading the capture, line by line</summary>

The two refusals come from different sides. A sign-in that starts at `app2` stops at Keycloak, on hop 3:
the AuthnRequest's issuer is `app2`'s entity ID, and Keycloak has no client by that name any more, so it
answers 400 before any form.

A sign-in that starts at Keycloak gets through Keycloak, which signs an
assertion for the client it does have, `…/mellon/other`. `app2` checks that assertion's signature, finds
it good, then compares the audience with its own entity ID and refuses: its log names both values. The
signature said who made the assertion; only the audience said whom it was for.

</details>

```quiz
question: "Keycloak signed the assertion with the right key, and app2 still refused it. Why is that right?"
choices:
  - text: "The audience named another SP: a good signature says who made it, not whom it is for"
    correct: true
    why: "SAML Core §2.5.1.4: the assertion is addressed to the audiences named; any other relying party must not act on it."
  - text: "The signature check failed after the rename"
    why: "The key didn't change; app2's log names the audience, not the signature."
  - text: "Transient names were on"
    why: "The NameID format doesn't affect the audience check."
```

## Summary

- You made app2 a SAML service provider: it holds its own key and metadata, and Keycloak's metadata with the certificate that checks Keycloak's signatures.
- In Keycloak app2 is a SAML client whose client ID is app2's entity ID; a request from any other name finds no client.
- carol's sign-in used the Artifact binding: the browser carried only a short reference, and app2 fetched the signed response itself.
- The lab uses Artifact because the web proxy refuses a form posted from one site to another; in a real deployment message size and privacy decide.
- You started a sign-in at Keycloak and read the whole assertion: issuer, signatures, subject, conditions, and statements about the sign-in and the person.
- An unsolicited response answers no request, so app2 loses the check that it asked for this sign-in.
- A transient name is new at every sign-in, which protects privacy but loses any data an app files under it.
- app2 refused a correctly signed assertion whose audience was another entity ID: the signature says who made it, the audience says whom it is for.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Assertion | the identity provider's signed XML statement about a person | Assertions, and who makes them |
| Service Provider (SP) | the app that trusts the assertion; here app2 | Assertions, and who makes them |
| Entity ID | a party's name in SAML, usually a web address | Assertions, and who makes them |
| Metadata | the XML file each side gives the other once: entity ID, signing certificate and endpoints | Metadata: the introductions |
| Assertion Consumer Service (ACS) | the service provider's endpoint where responses arrive | Metadata: the introductions |
| Binding | how a SAML message rides on HTTP: Redirect, POST or Artifact | Bindings: how a message gets there |
| AuthnRequest | the service provider's request to sign someone in | Bindings: how a message gets there |
| Artifact | a 44-byte reference the browser carries in place of the response | Bindings: how a message gets there |
| NameID | the name the assertion gives the person, in a format such as persistent or transient | NameID: what the SP calls you |
| IdP-initiated sign-in | a sign-in that starts at the identity provider and sends a response nobody asked for | Part 4 — The assertion itself: a sign-in that starts at Keycloak |
| Audience restriction | the part of an assertion that names the service provider it is for | Part 6 — An assertion for someone else |

## Verify

```console
labctl check sso-web-saml
```

## Security lens

- **Unsigned or wrongly trusted assertions.** An SP that accepts an assertion without checking the
  signature against the identity provider's certificate trusts anyone. Keep `saml.assertion.signature`
  on and check what `idp.xml` holds with `grep -c X509Certificate /etc/apache2/mellon/idp.xml` on `app2`.
- **Stale metadata.** When Keycloak changes its signing key, `app2`'s `idp.xml` holds the old certificate
  and every sign-in fails. Fetch the descriptor again after a key change, and compare before replacing it.
- **Sending more than an app needs.** A username or email `NameID` and role attributes go to every SP
  that asks. Use transient or persistent names where the app needs no identity.
- **Assertions in the browser.** With the POST binding the signed assertion passes through the browser,
  so anyone controlling the browser can read it. The artifact binding keeps it on the back channel;
  over plain HTTP, as here, that channel itself is readable on the network, so a real deployment uses
  Transport Layer Security (TLS) on both.

## Further consideration

1. `app2` trusts Keycloak because it holds Keycloak's certificate in a file. How would you notice, and
   recover, when that certificate is replaced?
2. The lab chose Artifact because of a cross-site form post. In a real office with the POST binding, what
   does the SP still check, and which checks become more important when the assertion passes through the
   browser?

## Reference

- [SAML 2.0 Core](https://docs.oasis-open.org/security/saml/v2.0/saml-core-2.0-os.pdf): §2 assertions
  (Issuer, Subject, Conditions, statements), §3.2 Response, §3.5 artifact resolution (§3.5.3 one-time use), §8.3 NameID formats
  (§8.3.7 persistent, §8.3.8 transient)
- [SAML 2.0 Technical Overview](https://docs.oasis-open.org/security/saml/Post2.0/sstc-saml-tech-overview-2.0.html):
  §4.5 transient identifiers, new at each sign-in, §2.1 single sign-on between domains (cookies
  never sent between DNS domains), §4.6, §5.1.1 and §5.1.3 choosing a binding and when signing is
  mandated, its reference list (SAML 2.0 core documents dated March 2005)
- [OASIS press release, "Security Assertion Markup Language (SAML) Ratified as OASIS Open Standard"](https://www.oasis-open.org/?p=3783)
  (6 November 2002): members approved SAML v1.0 as an OASIS Open Standard
- [OpenID Foundation: The OpenID Foundation Launches the OpenID Connect Standard](https://openid.net/the-openid-foundation-launches-the-openid-connect-standard/)
  (26 February 2014): membership ratified OpenID Connect
- [SAML 2.0 Bindings](https://docs.oasis-open.org/security/saml/v2.0/saml-bindings-2.0-os.pdf): §3.4
  HTTP-Redirect and its signature parameters, §3.5 HTTP-POST, §3.6 HTTP-Artifact, §3.6.4 the 44-byte
  artifact
- [SAML 2.0 Profiles](https://docs.oasis-open.org/security/saml/v2.0/saml-profiles-2.0-os.pdf): §4.1 Web
  Browser SSO, §4.1.4.3 what the SP checks
- [SAML 2.0 Metadata](https://docs.oasis-open.org/security/saml/v2.0/saml-metadata-2.0-os.pdf): §2 entity
  descriptors, endpoints, key descriptors
- [Keycloak Server Administration Guide](https://www.keycloak.org/docs/latest/server_admin/index.html):
  SAML clients, client ID as entity ID, signatures, NameID format, artifact binding
- [mod_auth_mellon](https://github.com/latchset/mod_auth_mellon): README (directives, `MellonUser`,
  `MellonIdP`, `mellon_create_metadata`, Lasso) and the
  [user guide](https://github.com/latchset/mod_auth_mellon/blob/master/doc/user_guide/mellon_user_guide.adoc)
- [RFC 6265bis, HTTP State Management (draft)](https://datatracker.ietf.org/doc/draft-ietf-httpbis-rfc6265bis/):
  `SameSite=None` cookies must be Secure
