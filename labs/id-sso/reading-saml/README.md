# SAML 2.0

## Before you start

- `sso-primer`: the identity provider and the apps that rely on it, federation and keys, sessions, and
  the front and back channels.
- What a web address, a redirect, a form and a cookie are, and that a signature made with a private key is
  checked with the matching public key, usually handed over in a certificate.

- `sso-reading-oauth-oidc` is the same job in OpenID Connect; this lesson compares the two at the end, but
  doesn't need it first.

Every value in this lesson comes from the lab's real runs: carol's sign-in to app2, printed by ws1's
scripted browser `pyite-sso-walk`, and the metadata and settings on app2 in `sso-web-saml`. Long values
are cut with "…", as the walk prints them.

## The big picture

The **Security Assertion Markup Language (SAML)** 2.0 is an OASIS standard, from the Organization for the
Advancement of Structured Information Standards, approved in 2005 (SAML Core, title page). An identity
provider (IdP) sends a web app a signed Extensible Markup Language (XML) document, an **assertion**, that
says who the person is. The app is called a **service provider (SP)**.

SAML is split into parts that fit together: **assertions** (what is said),
**protocols** (the request and response messages), **bindings** (how a message travels over HTTP) and
**profiles** (how they combine for one use). Web sign-in is the **Web Browser SSO profile**, single
sign-on (SSO) through a browser (Technical Overview §4.1; SAML Profiles §4.1).

In the lab, app2, the expenses app, is the SP. It runs Apache with `mod_auth_mellon`, the
module that does the SP's side of SAML for the web server. Keycloak, realm
`harbor`, is the IdP.

**The problem it was made for.** Within one web domain, a sign-in cookie can serve many apps. Across
domains it can't: browser cookies are never sent from one Domain Name System (DNS) domain to another. The
SAML Technical Overview calls this multi-domain single sign-on, and notes that proprietary protocols are
impractical for it, because partners run different systems. SAML's answer is a standard,
vendor-independent grammar and protocol ([SAML Technical Overview §2.1](https://docs.oasis-open.org/security/saml/Post2.0/sstc-saml-tech-overview-2.0.html)).

```mermaid
sequenceDiagram
  participant B as carol's browser
  participant S as app2 (SP, mod_auth_mellon)
  participant K as Keycloak (IdP)
  B->>S: GET /whoami
  S->>B: 303 to Keycloak with a signed AuthnRequest
  B->>K: GET /protocol/saml?SAMLRequest=...
  K->>B: sign-in form, carol signs in
  K->>B: 302 to app2's ACS with an artifact
  B->>S: GET /mellon/artifactResponse?SAMLart=...
  S->>K: ArtifactResolve (back channel, SOAP)
  K->>S: ArtifactResponse with the signed Response and assertion
  S->>B: 303 to /whoami, session cookie
```

## Concepts for this lesson

| Term | What it is |
|---|---|
| **entity ID** | a party's unique name in SAML, a URI; app2's is `http://sso-web--app2--80.localhost:8081/mellon/metadata` |
| **metadata** | an XML file a party publishes about itself: entity ID, addresses, bindings and certificates (SAML Metadata §2) |
| **AuthnRequest** | the SP's request: "please authenticate this person and answer to me" (SAML Core §3.4) |
| **Response** | the IdP's answer, carrying one or more assertions (SAML Core §3.3.3) |
| **assertion** | the IdP's signed statement about the person (SAML Core §2) |
| **NameID** | the name an assertion uses for the person; its format says what kind of name it is (SAML Core §2.2.3, §8.3) |
| **binding** | the way a SAML message is carried over HTTP: Redirect, POST or Artifact (SAML Bindings) |
| **Assertion Consumer Service (ACS)** | the SP address where responses arrive, listed in its metadata with a binding |
| **RelayState** | a value the SP sends with its request and gets back unchanged, here the page carol wanted (SAML Bindings §3.4.3) |

## Part 1 — Metadata and entity IDs

**The plain idea.** Before two companies trade, they swap business cards: name, address, who to call,
and how to recognize each other's signature. In SAML that card is **metadata**, swapped once, before
anyone signs in.

Each party has an **entity ID**, a unique name written as a Uniform Resource
Identifier (URI). It is a name, not necessarily an address
anyone fetches. The metadata file lists the following under that ID (SAML Metadata §2.3.2, §2.4):

- for an IdP: its single sign-on addresses (`SingleSignOnService`), each with a binding, and its
  signing certificate (`KeyDescriptor`);
- for an SP: where responses go (`AssertionConsumerService`, the ACS), and its own certificate, if it
  signs its requests.

In `sso-web-saml` you make app2's metadata with `mellon_create_metadata`, register it in Keycloak, and
fetch Keycloak's metadata into app2 over the back channel, from
`http://idp:8080/realms/harbor/protocol/saml/descriptor`. Keycloak then calls app2 by its entity ID: the
sign-in in Part 2 shows `client_id=http://sso-web--app2--80.localhost:8081/mellon/metadata`.

```show
title: "The two business cards"
text: "Step through app2's entity ID, then the addresses in Keycloak's metadata that app2 keeps."
simplifies: "Single lines found with grep in the two files; each file has more, the certificates among them. The binding names (urn:oasis:names:tc:SAML:2.0:bindings:…) are cut to their last part with …, and the addresses are cut with … in the middle."
scene:
  - {type: terminal, id: sp, host: "root@app2 (sp.xml)", prompt: "$", from: "sso-web-saml, app2, mod_auth_mellon"}
  - {type: terminal, id: idp, host: "root@app2 (idp.xml)", prompt: "$", from: "sso-web-saml, app2, Keycloak 26.8.4 metadata"}
simulate:
  - caption: "app2's own metadata, sp.xml: its entity ID. This is the name Keycloak knows app2 by, and the audience an assertion for app2 must name."
    run:
      sp:
        cmd: "grep -o 'EntityDescriptor[^>]*entityID=\"[^\"]*\"' /etc/apache2/mellon/sp.xml"
        out: |
          EntityDescriptor entityID="http://sso-web--app2--80.localhost:8081/mellon/metadata"
        hl: {"http://sso-web--app2--80.localhost:8081/mellon/metadata": ok}
  - caption: "Keycloak's metadata, idp.xml, as app2 keeps it: single sign-on addresses, one per binding, on Keycloak's page origin, where the browser goes."
    run:
      idp:
        cmd: "grep -o '<[a-z:]*SingleSignOnService[^>]*>' /etc/apache2/mellon/idp.xml | head -3"
        out: |
          <md:SingleSignOnService Binding="…HTTP-POST" Location="…:8081/realms/harbor/protocol/saml">
          <md:SingleSignOnService Binding="…HTTP-Redirect" Location="…:8081/realms/harbor/protocol/saml">
          <md:SingleSignOnService Binding="…SOAP" Location="…:8081/realms/harbor/protocol/saml">
        hl: {"HTTP-Redirect": info}
  - caption: "The artifact resolution address, SOAP binding, at http://idp:8080: app2 calls it itself, over the back channel (Part 5). The lab rewrites this one address to Keycloak's lab name."
    run:
      idp:
        cmd: "grep -o '<[a-z:]*ArtifactResolutionService[^>]*>' /etc/apache2/mellon/idp.xml"
        out: |
          <md:ArtifactResolutionService Binding="…SOAP" Location="http://idp:8080/…/saml/resolve" index="0">
        hl: {"http://idp:8080/…/saml/resolve": ok}
  - caption: "Outcome: app2 knows where to send people, where to fetch answers, and, in the certificate this grep skipped, how to check Keycloak's signature."
```

```quiz
question: "app2's entity ID ends in /mellon/metadata. Must Keycloak be able to fetch that address for sign-in to work?"
choices:
  - text: "No: the entity ID is a name; Keycloak was given app2's metadata when the client was registered"
    correct: true
    why: "An entity ID only has to be unique. Many are web addresses by convention, which also lets a party publish its metadata there."
  - text: "Yes: Keycloak fetches it on every sign-in"
    why: "Metadata is swapped beforehand; nothing in the sign-in fetches it."
  - text: "Yes: the browser is sent there after sign-in"
    why: "The browser goes to the ACS address, not to the entity ID."
```

Metadata is trusted because of how it arrived. app2 fetched Keycloak's over the lab's back channel,
from a server it already knows by name. A metadata file can also carry its own XML signature, so a copy
that passed through other hands can still be checked; the Metadata standard recommends signing at least
the root element when there is no other way to tell who published it (SAML Metadata §3).

```quiz
question: "A colleague emails you an IdP's metadata file for a new app. Why is that riskier than fetching it from the IdP yourself?"
choices:
  - text: "Whoever can change the file can put in their own certificate, and the SP will then trust assertions they sign"
    correct: true
    why: "The SP trusts exactly the keys in its copy of the metadata; a swapped certificate is a forged IdP. Signed metadata, or a fetch from the IdP over a trusted channel, closes that gap."
  - text: "Email changes the XML so it no longer parses"
    why: "A file usually arrives intact; the risk is that nobody can tell whether it was changed on purpose."
  - text: "There is no difference: metadata holds nothing secret"
    why: "It holds nothing secret, but it holds what the SP trusts, which matters just as much."
```

<details class="deeper"><summary>Going deeper: what else a metadata file can say</summary>

Beyond addresses and keys, metadata carries a few settings worth reading when you set up an SP.

- **validUntil and cacheDuration** (SAML Metadata §2.3.1, §2.3.2): when the metadata expires, and how
  long a consumer should keep its copy before fetching it again. A party that publishes them tells its
  partners how often to refresh, which matters for key changes (Part 6).
- **KeyDescriptor use** (§2.4.1.1): `signing` or `encryption`. An SP that wants encrypted assertions publishes an `encryption` key; an IdP publishes the `signing` key its
  assertions are checked with.
- **AuthnRequestsSigned and WantAssertionsSigned** on the SP's descriptor (§2.4.4): the SP says it
  signs its requests, and that it wants assertions signed. If omitted, both are taken as false.
- **WantAuthnRequestsSigned** on the IdP's descriptor (§2.4.3; Profiles §4.1.6): the IdP wants signed
  requests. If omitted, it is false.
- **NameIDFormat**: the name formats a party supports (Part 4). Keycloak's metadata in app2's
  `idp.xml` lists four: `persistent`, `transient`, `unspecified` and `emailAddress`.

An SP's metadata also lists more than one ACS, each with an `index` and a binding. app2's lists two:
index 0 with the Artifact binding, marked `isDefault="true"`, and index 1 with POST at
`/mellon/postResponse`. The IdP answers at the ACS the request asks for, or at the default.

</details>

## Part 2 — The AuthnRequest and the Response

**The plain idea.** The SP writes a short, signed note, "please tell me who this is", and gives it to the
browser to carry to the IdP. The IdP signs the person in and sends back a signed answer for that note.

The **AuthnRequest** names the SP as its issuer, the Assertion Consumer Service (ACS) to answer to, and an ID
of its own. The **Response** says whether sign-in worked, names the request it answers in
`InResponseTo`, and carries the assertion. The SP checks that the response answers a request it made (SAML Core
§3.2.2, §3.4.1; SAML Profiles §4.1.4.3).

Here is carol's real sign-in, six page loads from `pyite-sso-walk`. app2 sends the AuthnRequest with the
**HTTP-Redirect binding**: in the address, compressed and base64-encoded (`SAMLRequest=lZJva9sw…`), with
the signature in two more parameters, `SigAlg` and `Signature` (SAML Bindings §3.4.4.1).

```show
title: "carol's sign-in to app2, every hop"
text: "Step through the request, the sign-in, the artifact and app2's session."
simplifies: "Addresses are cut to their path, values to the characters the walk prints. app2's call to Keycloak in hop 5 doesn't pass through the browser; Part 5 draws it."
scene:
  type: ladder
  from: "sso-web-saml, pyite-sso-walk on ws1, Keycloak 26.8.4, mod_auth_mellon"
  parties: [{browser: "carol's browser"}, {app2: "app2 (SP)"}, {idp: "Keycloak (IdP)"}]
simulate:
  - caption: "Hop 1. carol opens /whoami. app2 has no session for her and sends her to its own login handler, with the page to return to and the IdP to use."
    send:
      - {from: browser, to: app2, label: "GET /whoami"}
      - {from: app2, to: browser, label: "303 → /mellon/login?ReturnTo=…", at: 0.8}
  - caption: "Hop 2. app2's handler builds a signed AuthnRequest and sends the browser to Keycloak with it, by the Redirect binding. It sets mellon-cookie."
    send:
      - {from: browser, to: app2, label: "GET /mellon/login?…"}
      - {from: app2, to: browser, label: "303 → /protocol/saml?SAMLRequest=…", at: 0.8,
         pdu: {proto: SAML AuthnRequest (Redirect), SAMLRequest: lZJva9sw…, RelayState: …:8081/whoami,
               SigAlg: …xmldsig-more#rsa-sha256, Signature: Qz0pTZgc…}, tag: [SigAlg]}
  - caption: "Hop 3. Keycloak finds app2 by its entity ID, the request's issuer, and shows its sign-in form."
    send:
      - {from: browser, to: idp, label: "GET /protocol/saml?SAMLRequest=…"}
      - {from: idp, to: browser, label: "200 OK: sign-in form", at: 0.8}
  - caption: "Hop 4. carol signs in. Keycloak answers 302 to app2's artifact ACS: not the Response itself, only a reference to it, SAMLart, and the RelayState."
    send:
      - {from: browser, to: idp, label: "POST /login-actions/authenticate"}
      - {from: idp, to: browser, label: "302 → /mellon/artifactResponse", at: 0.8,
         pdu: {proto: SAML artifact (Artifact binding), SAMLart: AAQAAD7/…, RelayState: …:8081/whoami}, new: [SAMLart]}
    mark: {idp: "session for carol"}
  - caption: "Hop 5. The browser delivers the artifact. app2 fetches the real Response from Keycloak over the back channel, checks it, and answers 303 to /whoami with its session cookie."
    send:
      - {from: browser, to: app2, label: "GET /mellon/artifactResponse?SAMLart=…"}
      - {from: app2, to: browser, label: "303 → /whoami (mellon-cookie)", at: 0.8}
    mark: {app2: "session for carol"}
  - caption: "Outcome, hop 6: 200 OK, user: carol, and MELLON_IDP names the harbor realm. The page she first asked for came back through RelayState."
    send:
      - {from: browser, to: app2, label: "GET /whoami"}
      - {from: app2, to: browser, label: "200 OK  user: carol", at: 0.8}
```

```quiz
question: "A Response arrives at app2's ACS, correctly signed by Keycloak, but its InResponseTo names no request app2 sent. What should app2 do?"
choices:
  - text: "Refuse it: it doesn't answer a sign-in this browser started at app2"
    correct: true
    why: "Matching InResponseTo to its own request is how an SP knows the answer is for this sign-in, not one pushed in from elsewhere."
  - text: "Accept it: the signature is Keycloak's"
    why: "A good signature says who wrote it, not that it belongs to this sign-in."
  - text: "Send carol back to Keycloak with the same request"
    why: "There is no request of app2's to resend; it starts a fresh sign-in if needed."
```

The request is small on purpose. app2's AuthnRequest names little more than its issuer, its own ID and
how it wants the answer; it doesn't need to send its certificate or addresses, because Keycloak has them
from the metadata. In hop 3 Keycloak looks the issuer up among its clients; an SP it has no client for
gets no assertion.

```quiz
question: "app2 sends the page carol asked for in RelayState. What should app2 do with the RelayState that comes back?"
choices:
  - text: "Send carol on only to a page of app2's own, because the value passed through the browser and could have been changed"
    correct: true
    why: "SAML Bindings says RelayState is exposed to tampering and isn't covered by the message's signature; an SP that redirects to any address in it becomes an open redirect."
  - text: "Trust it fully: it came back with a signed Response"
    why: "The signature covers the SAML message, not the RelayState next to it."
  - text: "Ignore it: RelayState is only for the IdP"
    why: "The IdP must return it unchanged so that the SP can use it; app2 uses it to land carol on /whoami."
```

<details class="deeper"><summary>Going deeper: sign-in that starts at the IdP, and why SPs are wary of it</summary>

Everything so far is **SP-initiated**: carol opened app2, and app2 sent the request. SAML also allows
**IdP-initiated** sign-in: a portal page at the IdP lists the apps, the person clicks one, and the IdP
sends a Response that answers no request. The profile calls it an **unsolicited response** (SAML
Profiles §4.1.5). It has no `InResponseTo`, and it goes to the SP's default ACS.

The IdP may add a
RelayState that says, by agreement with the SP, where to send the person next.

In Keycloak, a SAML client gets an `IDP-Initiated SSO URL name` setting. The person then opens
`/realms/harbor/protocol/saml/clients/<name>`; leaving the name empty turns the feature off (Keycloak
Server Administration Guide, SAML client settings, and its section on IdP-initiated login).

On the SP side,
`mod_auth_mellon` sends people who arrive this way to `MellonDefaultLoginPath`, `/` unless set
(mod_auth_mellon README).

Why the caution? Part 2's quiz showed the check an SP loses: with no `InResponseTo`, it can't tell
whether this browser ever asked to sign in. An SP that accepts unsolicited responses leans entirely on
the other checks: the signature, the audience, the `Recipient`, a short `NotOnOrAfter`, and remembering
which assertion IDs it has already used (Profiles §4.1.4.3, §4.1.4.5).

If no portal needs it, leave it off: in Keycloak, by leaving the URL name empty. The lab's app2 has it off until Part 4 of sso-web-saml turns it on, to
read a whole assertion.

</details>

## Part 3 — Inside an assertion

**The plain idea.** An assertion is a signed letter of introduction: who wrote it, who it introduces,
who may rely on it and until when, how the person proved themselves, and a few facts about them.

Its parts, all in SAML Core §2:

- **Issuer** (§2.2.5): the IdP's entity ID. For carol it is
  `http://sso-web--idp--8080.localhost:8081/realms/harbor`, which app2 shows as `MELLON_IDP`.
- **Signature**: an XML signature by the IdP, over the assertion, the Response or both.
- **Subject** (§2.4): the person, as a `NameID`. For carol it is `carol`, shown as `MELLON_NAME_ID`. The
  subject's confirmation data names the ACS it is for (`Recipient`), the request it answers and a time
  limit (SAML Profiles §4.1.4.2).
- **Conditions** (§2.5): `NotBefore` and `NotOnOrAfter`, the validity window, and an
  `AudienceRestriction` naming who may rely on it (§2.5.1.4). The Web Browser SSO profile requires the
  SP's own entity ID to be an audience (Profiles §4.1.4.2).
- **AuthnStatement** (§2.7.2): when and how the person signed in.
- **AttributeStatement** (§2.7.3): facts as name and values, such as roles; app2 received a `Role`
  attribute with `offline_access` among its values.

```show
title: "carol's assertion, part by part"
text: "Step through the parts of an assertion and what app2 checks in each."
simplifies: "The tree shows the parts SAML Core defines; values are the ones app2 showed for carol (MELLON_IDP, MELLON_NAME_ID, MELLON_Role). The times in Conditions and the signature aren't shown by app2, so they are left out."
scene:
  type: tree
  from: "sso-web-saml, pyite-sso-walk --show on ws1 (app2's /whoami page)"
  nodes:
    - {id: resp, label: "Response"}
    - {id: asr, parent: resp, label: "Assertion"}
    - {id: iss, parent: asr, label: "Issuer"}
    - {id: sig, parent: asr, label: "Signature"}
    - {id: subj, parent: asr, label: "Subject"}
    - {id: nameid, parent: subj, label: "NameID"}
    - {id: conf, parent: subj, label: "SubjectConfirmation"}
    - {id: cond, parent: asr, label: "Conditions"}
    - {id: aud, parent: cond, label: "AudienceRestriction"}
    - {id: authn, parent: asr, label: "AuthnStatement"}
    - {id: attrs, parent: asr, label: "AttributeStatement"}
    - {id: role, parent: attrs, label: "Attribute Role"}
simulate:
  - caption: "Issuer: the harbor realm's entity ID. app2 checks it is the IdP in its idp.xml."
    mark: {iss: {text: "…:8081/realms/harbor", tone: info}}
  - caption: "Signature: app2 checks it with the certificate in Keycloak's metadata. A changed letter fails here."
    mark: {sig: {text: "check: idp.xml cert", tone: ok}}
  - caption: "Subject and NameID: the person. With the lab's username format, the NameID is carol."
    mark: {nameid: {text: carol, tone: ok}}
  - caption: "SubjectConfirmation: the ACS it was sent to and the request it answers; both must be app2's own."
    mark: {conf: {text: "app2's ACS + request", tone: info}}
  - caption: "Conditions: the validity window, and the audience, which must include app2's own entity ID."
    mark: {cond: {text: NotBefore/NotOnOrAfter, tone: warn}, aud: {text: "app2's entity ID", tone: warn}}
  - caption: "AuthnStatement says when carol signed in; AttributeStatement carries facts, such as a Role attribute."
    mark: {authn: {text: when she signed in, tone: info}, role: {text: offline_access, tone: info}}
  - caption: "Outcome: app2 lets carol in only if every check passes: issuer, signature, recipient, request, time and audience."
```

Checking XML signatures correctly is harder than it looks: the SP must make sure the assertion it reads
is the very element the signature covers, and that the signature uses a key from the metadata, not one
the message brings along.

That is why SPs rely on a maintained SAML library rather than their own code;
`mod_auth_mellon` builds on the Lasso library (mod_auth_mellon README). The folds after this Part's
quizzes go through what such a library checks.

The audience is what keeps an assertion for one SP from being used at another. Without it, any SP that
trusts the same IdP would accept an assertion made for its neighbor.

```quiz
question: "An assertion for app3, correctly signed by Keycloak and within its validity window, reaches app2. Which check stops it?"
choices:
  - text: "The audience: its AudienceRestriction names app3's entity ID, not app2's"
    correct: true
    why: "The profile requires the SP to find its own entity ID among the audiences, and app2's isn't there."
  - text: "The signature"
    why: "Keycloak signed it, so the signature checks; it just wasn't meant for app2."
  - text: "The NameID"
    why: "The NameID names the person, not the app; it could be the same at both apps."
```

```quiz
question: "An SP gets a Response whose signature checks, but the key that verified it came from a KeyInfo element inside the message itself. What is wrong?"
choices:
  - text: "Anyone can sign a message with their own key and put that key in KeyInfo; the SP must check against the key in the IdP's metadata"
    correct: true
    why: "A signature proves something only against a key the SP already trusts. SAML Core leaves KeyInfo optional; it is a hint, never a source of trust."
  - text: "Nothing: the signature is mathematically valid"
    why: "Valid against which key? A forger's own key gives a valid signature too."
  - text: "KeyInfo is forbidden in SAML"
    why: "It is allowed and common (SAML Core §5.4.5); the SP just mustn't trust a key because the message brought it."
```

```quiz
question: "An assertion's SubjectConfirmationData says NotOnOrAfter 12:05:00. It arrives at app2 at 12:09. What should app2 do?"
choices:
  - text: "Refuse it: the window in which it could be delivered has passed"
    correct: true
    why: "The SP must check that NotOnOrAfter has not passed, allowing only a small clock skew between the two servers (SAML Profiles §4.1.4.3)."
  - text: "Accept it, since carol's Keycloak session is still alive"
    why: "The IdP's session is the IdP's business; the assertion's own window is what app2 checks."
  - text: "Accept it once, then refuse it the next time"
    why: "Remembering used IDs stops a second use; it doesn't make an expired assertion valid."
```

<details class="deeper"><summary>Going deeper: signature wrapping, and what a careful SP checks</summary>

**The problem.** An XML signature points at the element it covers by its ID. The SP's code that checks
the signature and the code that reads the person's name are often two different pieces. If they can be
made to look at two different elements, the signature checks out on one, while the name comes from
another that nobody signed. That family of attacks is **XML signature wrapping**.

In 2012,
Somorovsky and colleagues tested 14 SAML frameworks and found 11 open to it, among them well-known
products ("On Breaking SAML", 2012, in Reference).

**What SAML Core already demands.** A signature on an assertion or message is an *enveloped* signature,
inside the element it signs (SAML Core §5.4.1). It MUST hold a single `Reference` whose URI is `#` plus
the ID of that root element (§5.4.2). An ID MUST be declared exactly once (§1.3.4).

Transforms other than
the enveloped-signature and exclusive canonicalization ones SHOULD NOT appear; a verifier that allows
others MUST make sure nothing of the message is left out of the signature (§5.4.4).

**What the SP checks, as a defender:**

1. The key: verify only with a certificate from the IdP's metadata, never with one the message brings.
2. The reference: the signature's `Reference` URI names the ID of the very assertion (or Response) that
   the SP goes on to read, and that ID occurs once in the document.
3. One assertion: the SP processes the assertion it verified, and refuses a Response with unexpected
   extra assertions rather than picking one.
4. The shape: the message validates against the SAML schema before anything is read from it.
5. The library: use a maintained SAML library, keep it updated, and don't write this by hand.
   `mod_auth_mellon` builds on the Lasso library, one of its listed dependencies (mod_auth_mellon README).

Then come the checks of this Part: issuer, audience, recipient, `InResponseTo`, time.

</details>

<details class="deeper"><summary>Going deeper: encrypted assertions</summary>

**The plain idea.** A signature stops changes, but anyone who holds the message can read it. With the
POST binding, that includes the browser, its extensions and anything that logs form posts. Encryption
makes the assertion readable only by the SP it is for.

SAML Core defines an `EncryptedAssertion` (§2.3.4): an XML Encryption `EncryptedData` element in place of
the assertion, and usually an `EncryptedKey`, the key that decrypts it, itself encrypted to the SP's
public key. The standard says the purpose plainly: protection when the plain value passes through an
intermediary.

Single parts can be encrypted too: the NameID as an `EncryptedID` (§2.2.4) and an attribute
as an `EncryptedAttribute` (§2.7.3.2). The encrypted form takes the plain one's place in the document
(§6.1).

**Order matters** (§6.2). A signed assertion is signed first, then encrypted, so the SP decrypts first,
then checks the signature, the reverse order.

**Where the key comes from.** The SP publishes a `KeyDescriptor use="encryption"` in its metadata. In
Keycloak, a SAML client's "Encrypt Assertions" switch, on its Keys tab, encrypts with that client's
public key (Keycloak Server Administration Guide, SAML client Keys tab). The SP decrypts with its own
private key.

**Do you need it?** With the Artifact binding, as in the lab, the Response travels server to server and
never sits in the browser, so the browser is no longer the intermediary encryption protects against. With
POST, encryption keeps personal attributes out of the browser. Either way it adds a key for the SP to
look after.

</details>

<details class="deeper"><summary>Going deeper: time windows, clocks and replay</summary>

An assertion has two time windows, and they mean different things.

- **Conditions `NotBefore` and `NotOnOrAfter`** (SAML Core §2.5.1.2): when the assertion is valid at all.
  Either may be left out, and `NotBefore` must be earlier when both are present.
- **SubjectConfirmationData `NotOnOrAfter`** (SAML Profiles §4.1.4.2): how long it may still be
  *delivered* to the ACS. The profile forbids a `NotBefore` there.
- **AuthnStatement `SessionNotOnOrAfter`**: when present, the SP should end its own session at that
  time (Profiles §4.1.4.3).

**Clocks.** The SP compares these with its own clock, "subject to allowable clock skew" (Profiles
§4.1.4.3). SAML Core notes that some skew between systems is always present (§2.5.1.5).

If the IdP's
clock runs minutes ahead, a fresh assertion looks "not yet valid" at the SP: the answer is time
synchronization on both servers, not an ever-larger skew allowance.

**Replay.** With POST, the SP MUST keep the IDs of the assertions it has used for as long as each would be
valid, and refuse a second use (Profiles §4.1.4.5). An IdP can also add a `OneTimeUse` condition (Core
§2.5.1.5), which Keycloak offers as "Include OneTimeUse Condition" on a SAML client.

With Artifact, the
IdP must answer a second resolve of the same artifact with an empty response (SAML Core §3.5.3).

</details>

## Part 4 — NameID formats

**The plain idea.** How should the IdP name a person to an app? By their user name, so the app can match
its own records? By a stable code that only this app gets, so apps can't compare notes? Or by a fresh
name each time, so the app learns nothing that lasts? SAML offers all three as **NameID formats**
(SAML Core §8.3).

- **unspecified** (§8.3.1): whatever the IdP chooses. Keycloak's `username` format sends the user name
  this way, and app2 gets `carol`.
- **persistent** (§8.3.7): an opaque value, the same for this person every time at this SP, and
  different at each SP. Apps can't link a person across each other by it.
- **transient** (§8.3.8): an opaque value that is good for one session only (Technical Overview §4.4.2). The app learns nothing it
  can keep.
- **emailAddress** (§8.3.2) also exists, for a mail address.

Why offer opaque names at all? The Technical Overview's reason is privacy: a person's actions at several
SPs shouldn't be open to inappropriate correlation.

A single global identifier would allow that; a
pseudonym per SP doesn't, and a persistent one still gives each SP a lasting link to its own account
for the person ([SAML Technical Overview §4.4.2, §4.5](https://docs.oasis-open.org/security/saml/Post2.0/sstc-saml-tech-overview-2.0.html)).

In `sso-web-saml`, a lever switches app2's NameID between Keycloak's `username` and `transient` formats,
and a run signs carol in twice. With `username`, both sign-ins give `carol`. With `transient`, each
sign-in gives a different random value.

```show
title: "Who is carol to app2?"
text: "Step through two sign-ins by carol, with each NameID format."
simplifies: "The persistent row describes the format from SAML Core; the lab's lever compares only username and transient. Transient values are random and differ each run, so they are described, not printed."
scene:
  type: table
  from: "sso-web-saml lever run (pyite-sso-walk on ws1, twice per setting); SAML Core §8.3"
tables:
  "carol's NameID":
    columns: [format, first sign-in, second sign-in, app2 can]
    rows: []
simulate:
  - caption: "Username (unspecified): the same readable name both times. app2 can match carol to its own records."
    tables: {"carol's NameID": {set: [[username, carol, carol, "match its records"]]}}
    mark: {"carol's NameID": {username: ok}}
  - caption: "Transient: a new random value at each sign-in. app2 can't recognize carol next time, and nothing it stores names her."
    tables: {"carol's NameID": {set: [[transient, "random value A", "random value B", "nothing lasting"]]}}
    mark: {"carol's NameID": {transient: warn}}
  - caption: "Persistent: one opaque value for carol at app2, every time; another app would get a different one."
    tables: {"carol's NameID": {set: [[persistent, "opaque value P", "opaque value P", "recognize, not link"]]}}
    mark: {"carol's NameID": {persistent: info}}
  - caption: "Outcome: choose the format by what the app needs to know. An expenses app needs to recognize carol; a one-off survey doesn't."
```

```quiz
question: "Two partner companies' apps both sign people in through Harbor's IdP. Harbor doesn't want them able to tell that the same person uses both, but each app must recognize its own returning users. Which format fits?"
choices:
  - text: "Persistent: stable at each app, different between apps"
    correct: true
    why: "Each SP gets its own opaque value for the person, so it recognizes them but can't match them with another SP."
  - text: "Username"
    why: "Both apps would get the same readable name, so they could link the person."
  - text: "Transient"
    why: "A new value each session means neither app recognizes a returning user."
```

```quiz
question: "app2 keys each person's expense history on the NameID it receives. The admin switches app2's NameID format from username to transient. What happens to carol's history?"
choices:
  - text: "app2 no longer finds it: each sign-in now brings a new random name, so carol looks like a new person every time"
    correct: true
    why: "That is what the lab's lever shows: two sign-ins, two different values. An app that stores per-user data needs a stable name, username or persistent."
  - text: "Nothing changes: Keycloak maps the transient value back to carol for app2"
    why: "Keycloak sends only the transient value; app2 has nothing that links it to carol."
  - text: "app2 refuses the sign-in"
    why: "The assertion is valid; app2 just can't connect the new name to the old records."
```

<details class="deeper"><summary>Going deeper: persistent NameIDs and privacy</summary>

A persistent NameID is a **pairwise pseudonym**: one opaque value per person *and* per SP. SAML Core puts
strict rules on it (§8.3.7):

- it MUST be built from pseudo-random values with no visible link to the person's real identifier, such
  as the user name;
- it MUST NOT be longer than 256 characters;
- it MUST NOT be shared in clear text with providers other than the pair that set it up, and MUST NOT
  appear in log files without proper controls;
- `NameQualifier` names the IdP that made it, and `SPNameQualifier` the SP it was made for. They tell
  apart two equal-looking values from different pairs.

The standard also forbids "overloading" the format: a value like `carol` or an employee number is
persistent but not opaque, and must not be sent as `persistent`. Send it as unspecified, or as an
attribute, instead.

Transient values follow SAML's rules for identifiers (§1.3.4): random enough that two values practically
never repeat, and no longer than 256 characters (§8.3.8). They suit an SP that needs to know only that
*someone* from the IdP signed in, such as a shared resource that keeps no per-person data.

An SP can also ask for a format. The AuthnRequest's `NameIDPolicy` carries a `Format` (SAML Core
§3.4.1.1). Keycloak uses the client's own Name ID Format when the request names none, or always when
"Force Name ID Format" is on (Keycloak Server Administration Guide, SAML client settings).

</details>

## Part 5 — Bindings: Redirect, POST and Artifact

**The plain idea.** A SAML message has to get from one server to another through the browser. It can go
in the address, in a form the browser posts, or not at all: the browser carries only a claim ticket, and
the receiver collects the message itself.

- **HTTP-Redirect** (SAML Bindings §3.4): the message is compressed, base64-encoded and put in the
  address. Addresses have length limits, so this suits short messages: app2's AuthnRequest in Part 2.
  The Web Browser SSO profile forbids it for the Response, which is usually too long (Profiles §4.1.2).
- **HTTP-POST** (§3.5): the message is base64-encoded in a hidden form field, and a small page has the
  browser post it to the ACS. This is the most common way to deliver a Response. It passes through the
  browser, so the profile requires the assertion to be signed (Profiles §4.1.3.5).
- **HTTP-Artifact** (§3.6): the browser carries only an **artifact**, a short reference. The receiver
  sends it straight to the sender's artifact resolution service, in an `ArtifactResolve` message over
  the Simple Object Access Protocol (SOAP), and gets the real message back (SAML Core §3.5). The Response never passes through the browser.

**How a deployment picks.** The Technical Overview names the factors: how large the messages may get,
and whether identity information is allowed to pass through the browser at all; if it isn't, the
Artifact binding may be required ([SAML Technical Overview §5.1.1](https://docs.oasis-open.org/security/saml/Post2.0/sstc-saml-tech-overview-2.0.html)).

The choice also moves a rule. A Response delivered by POST must be signed, to protect its integrity while the
browser carries it; with Artifact, the overview notes, signing the assertion is not mandated (§4.6, §5.1.3).

**RelayState** travels with the request and comes back unchanged with the answer, whatever the
binding (SAML Bindings §3.4.3). app2 puts the page carol asked for in it, so after sign-in she lands on
`/whoami`, not on a home page. The SP should only send people on to its own pages from it.

**Why the lab uses Artifact.** The POST binding needs the browser to post a form from Keycloak's page to
app2's. In the lab those are two different page origins, and PYITE's web proxy treats each
`*.localhost` origin as its own site. It refuses a form posted across sites, a guard against cross-site
request forgery (CSRF).

So app2 asks Keycloak to answer with an artifact, and fetches the Response over
the back channel. ws1's scripted browser has no proxy in its path, so it can follow POST-binding forms
too.

```show
title: "Resolving carol's artifact"
text: "Step through hop 5 of Part 2, including the call the browser never sees."
simplifies: "The ArtifactResolve and ArtifactResponse are drawn from the Artifact binding and app2's idp.xml; app2's call to Keycloak doesn't pass through the browser, so the walk can't print it. The artifact's first bytes are decoded from the real SAMLart value."
scene:
  type: ladder
  from: "sso-web-saml, pyite-sso-walk on ws1, app2's idp.xml, Keycloak 26.8.4"
  parties: [{browser: "carol's browser"}, {app2: "app2 (SP)"}, {idp: "Keycloak (IdP)"}]
simulate:
  - caption: "Keycloak sends the browser to app2's artifact ACS with SAMLart=AAQAAD7/…. Decoded, its first bytes are 0x0004 and 0x0000: type 4, endpoint index 0 (SAML Bindings §3.6.4)."
    send:
      - {from: idp, to: browser, label: "302 → /mellon/artifactResponse"}
      - {from: browser, to: app2, label: "GET …?SAMLart=AAQAAD7/…", at: 0.8,
         pdu: {proto: SAML artifact (type 4), TypeCode: "0x0004", EndpointIndex: "0x0000", rest: source ID + message handle}}
  - caption: "Endpoint index 0 is the ArtifactResolutionService with index 0 in idp.xml: http://idp:8080/realms/harbor/protocol/saml/resolve."
    mark: {app2: "resolve at index 0"}
  - caption: "Back channel. app2 posts an ArtifactResolve with the artifact to that address, over SOAP."
    send:
      - {from: app2, to: idp, label: "ArtifactResolve (SOAP)", color: "#1c7ed6"}
  - caption: "Keycloak answers with an ArtifactResponse holding the signed Response and assertion for carol. An artifact is good for one use only."
    send:
      - {from: idp, to: app2, label: "ArtifactResponse: Response", color: "#2b8a3e"}
  - caption: "app2 checks the assertion as in Part 3, makes its session, and sends carol on to /whoami."
    send:
      - {from: app2, to: browser, label: "303 → /whoami (mellon-cookie)"}
    mark: {app2: "session for carol"}
  - caption: "Outcome: the browser carried a 44-byte reference. The assertion went server to server, which is why the proxy's cross-site guard never comes into it."
```

```quiz
question: "With the POST binding, the signed Response passes through the browser. Why is that still safe?"
choices:
  - text: "The assertion is signed, so any change on the way makes the signature check fail at the SP"
    correct: true
    why: "That is why the profile requires a signature on POST: the browser carries it, but can't change it unnoticed."
  - text: "The browser encrypts it"
    why: "base64 is an encoding, not encryption; encryption of assertions is a separate, optional feature."
  - text: "It isn't; only the Artifact binding is safe"
    why: "POST is the most common binding and safe when signatures and audiences are checked; Artifact just keeps the message out of the browser."
```

```quiz
question: "app2 resolves artifacts only at the address in its idp.xml, and Keycloak must hand carol's Response only to app2. Why both?"
choices:
  - text: "The artifact is just a reference: whoever resolves it gets the assertion, so both ends of the resolve must know who they talk to"
    correct: true
    why: "The profile requires the artifact resolve to be mutually authenticated, integrity protected and confidential, and the IdP to hand the Response only to the SP it was issued to (SAML Profiles §4.1.4.4)."
  - text: "Because SOAP only works between two fixed addresses"
    why: "SOAP can go anywhere; the rule is about who may collect an assertion."
  - text: "There is no such rule: an artifact can be resolved by anyone"
    why: "That would let anyone who saw the address bar collect carol's assertion."
```

```quiz
question: "A vendor's app fails after sign-in, and its support asks for 'the SAML response'. With the POST binding, where do you find it?"
choices:
  - text: "In the form the browser posts to the app's ACS: the SAMLResponse field, base64 of the XML, readable after decoding"
    correct: true
    why: "SAML Bindings names the field SAMLResponse and has it base64-encoded; the browser's developer tools show the posted form."
  - text: "In the address bar after the redirect"
    why: "That is where a Redirect-binding request travels; a Response goes by POST or Artifact."
  - text: "Nowhere: it is encrypted end to end"
    why: "base64 is only an encoding. Unless the IdP encrypts the assertion, anyone with the browser can read it, which is also a reason to be careful where you paste it."
```

<details class="deeper"><summary>Going deeper: what a POST-binding Response looks like, and how people read one</summary>

With POST, the IdP's answer to the browser is a small web page. SAML Bindings fixes its shape (§3.5.4):
a form whose `action` is the SP's ACS and whose `method` is `POST`, with a hidden field named
`SAMLResponse` holding the base64 of the Response XML, and, if there is one, a hidden field `RelayState`.
A script on the page usually submits the form on load, with a button for browsers without scripts (the
example in §3.5.8 does both). The browser then posts the form to the SP.

A signed message sent this way carries a `Destination` attribute: the address the sender told the
browser to post to. The receiver MUST check that it matches where the message actually arrived
(Bindings §3.5.5.2).

**Reading one by hand.** When a vendor app fails, the first thing practitioners look at is this message:

1. Capture it: in the browser's developer tools, the network request to the ACS shows the posted form
   fields. Browser add-ons that record SAML messages do the same.
2. Decode it: a POST value is plain base64 of the XML. A Redirect-binding value (an AuthnRequest in the
   address, like hop 2's `SAMLRequest`) is URL-encoded, then base64, and is DEFLATE-compressed
   underneath (Bindings §3.4.4.1), so it needs one more step: inflate after decoding.
3. Read it: the `Issuer`, the `Audience`, `Recipient` and `Destination`, the times, the NameID and the
   status code. A wrong audience or an expired window shows up right there.

Treat a captured Response like a password while it is still valid: it is a bearer assertion, and anyone
who posts it to the ACS in time may be signed in as that person, unless the SP refuses replays.

</details>

<details class="deeper"><summary>Going deeper: RelayState, and the rules that keep it honest</summary>

RelayState is limited to 80 bytes, and the party that creates it SHOULD protect its integrity itself
(SAML Bindings §3.4.3), for example with a checksum or a random value that points to state it keeps. It
can't be signed in the Redirect binding: it travels beside the message, not inside it.

The POST binding adds a warning (§3.5.5.2): nothing ties a RelayState to the message next to it, so
someone could swap the RelayState values of two valid responses. Neither party should put sensitive state
in RelayState without more precautions.

mod_auth_mellon handles this for app2: the `ReturnTo` of hop 1 becomes the RelayState of hop 2, and after
sign-in carol lands on the page she asked for.

</details>

## Part 6 — Signatures and key rollover

**The plain idea.** The SP checks the IdP's seal against a sample it was given in advance: the
certificate in the IdP's metadata. If the IdP gets a new seal and nobody updates the sample, every
genuine letter now looks forged.

The IdP's metadata lists its signing certificate in a `KeyDescriptor`, and may list more than one (SAML
Metadata §2.4.1.1). app2's `mod_auth_mellon` reads Keycloak's metadata from the file named by
`MellonIdPMetadataFile` and trusts only the certificates in it.

Requests can be signed too: app2 signs its
AuthnRequests, with the key in `MellonSPPrivateKeyFile`, which is why hop 2 carries `SigAlg` and
`Signature`.

Keycloak keeps a realm's keys as a list with priorities. The active key with the highest priority signs.
Older keys can stay **passive**, still trusted for checking but no longer used for signing, before they
are removed (Keycloak Server Administration Guide, rotating keys).

An OIDC app fetches the key set and
finds a new key on its own. A SAML SP with a copy of the metadata does not, unless it reloads it.

```show
title: "Keycloak rotates its key; app2's copy must follow"
text: "Step through a key change at the IdP and what app2 trusts at each moment."
simplifies: "Key names are placeholders, not the lab's; the steps follow the order the Keycloak guide gives for rotating keys. Signing the Response, the assertion or both is a per-client choice and is drawn as one signature."
scene:
  type: table
  from: "Keycloak admin guide (rotating keys); SAML Metadata §2.4.1.1; app2's settings in sso-web-saml"
tables:
  keys:
    columns: [moment, Keycloak signs with, app2's idp.xml trusts, signature check]
    rows: []
simulate:
  - caption: "Before: Keycloak signs with key A; app2's metadata holds A's certificate. Every assertion checks."
    tables: {keys: {set: [[before, key A, cert A, passes]]}}
    mark: {keys: {before: ok}}
  - caption: "Keycloak gets key B with a higher priority and signs with it. A stays passive. app2 still holds only A."
    tables: {keys: {set: [[new key, key B, cert A, fails]]}}
    mark: {keys: {new key: bad}}
  - caption: "app2's metadata is refreshed from Keycloak's descriptor, so it lists the current certificate."
    tables: {keys: {set: [[metadata refreshed, key B, "cert B (and A)", passes]]}}
    mark: {keys: {metadata refreshed: ok}}
  - caption: "Outcome: a SAML SP trusts exactly the certificates in its copy of the metadata. Plan key changes: publish the new key, refresh every SP's metadata, then switch signing."
```

The safe order is the one in the card's last step: get the new certificate into every SP's metadata
first, then make it the signing key. An SP that reloads the IdP's metadata on a schedule follows key
changes on its own.

```quiz
question: "After a key change at Keycloak, OIDC app1 keeps working but SAML app2 refuses every sign-in. Why the difference?"
choices:
  - text: "app1 fetches the key set and finds the new kid; app2 trusts only the certificate in its saved copy of the metadata"
    correct: true
    why: "OIDC keys are looked up by kid at jwks_uri; a SAML SP needs its metadata refreshed to learn a new certificate."
  - text: "SAML can't use RSA keys"
    why: "SAML uses RSA signatures, rsa-sha256 in hop 2's SigAlg; the key type isn't the problem."
  - text: "app2's own key expired at the same time"
    why: "app2's key signs its requests; checking Keycloak's assertions needs Keycloak's certificate."
```

```quiz
question: "In Keycloak, a new realm key with a higher priority signs from the moment it exists. What does that mean for planning a key change with SAML SPs that keep saved metadata?"
choices:
  - text: "Each SP must get the new certificate no later than that moment, or it refuses every sign-in until it does"
    correct: true
    why: "Keycloak signs with its active key, and a key with a higher priority becomes the active one at once; an SP's saved copy of the metadata must already list the new certificate by then."
  - text: "Nothing: the old key stays passive, so SPs keep working"
    why: "A passive key only verifies old signatures at Keycloak itself; the SP checks new assertions, which carry the new key's signature."
  - text: "The SPs must change their own keys too"
    why: "The SPs' keys sign their requests; the change is on the IdP's side."
```

<details class="deeper"><summary>Going deeper: rollover in practice, certificates and expiry</summary>

**Keycloak's own guidance.** A realm has one active signing key pair at a time and can keep several
passive ones. Keycloak's guide suggests making new keys every three to six months and deleting old ones
one to two months after the new ones were made.

Adding a key with a higher priority than the active one
switches signing to it (Keycloak Server Administration Guide, rotating keys). With OIDC apps that fetch
the key set, that is enough. With SAML SPs that keep a copy, it is a coordinated change.

**Two KeyDescriptors.** Metadata may list several keys (SAML Metadata §2.4.1.1). During a change an IdP's
metadata, and so an SP's copy of it, can list both the old and the new signing certificate, so that
either signature checks; the old one is taken out once the IdP no longer signs with it.

In the lab,
app2's `idp.xml` holds a single `KeyDescriptor use="signing"`, as Keycloak published it with one active
key.

**Ways to follow changes without a person.** An SP can fetch the IdP's metadata again on a schedule, as
the metadata's own `cacheDuration` or `validUntil` suggests (Metadata §2.3.2). Keycloak does the same
in the other direction: with "Use metadata descriptor URL" on a SAML client, it downloads and caches the
SP's certificates from the SP's metadata address, and refreshes them when a signature names a key it
doesn't have yet (Keycloak Server Administration Guide, SAML client Keys tab).

mod_auth_mellon can
instead trust a certificate authority's certificate in `MellonIdPCAFile` (mod_auth_mellon README).

**Expiry.** A realm's keys come with a self-signed certificate Keycloak makes itself (Keycloak guide,
configuring realm keys). Whether an SP refuses a certificate once its "not after" date has passed depends
on the SP software, so find out for each SP before the date, rather than on it.

</details>

## Part 7 — Single logout, and SAML beside OIDC

**Single logout (SLO)** is SAML's way to end a person's sessions everywhere (SAML Core §3.7; Profiles
§4.4). The party where logout starts sends a `LogoutRequest` to the IdP. The IdP sends one to every
other SP the person signed in to in that session, at each SP's `SingleLogoutService` address from its
metadata, and each answers with a `LogoutResponse`. Messages may go through the browser or over SOAP.

If one SP doesn't answer, the person may stay signed in there: SLO is only as good as the apps that take
part.

On Keycloak's side, `kcadm.sh get clients` shows app2's client with `"frontchannelLogout" : true`. For a
SAML client, that means Keycloak logs app2 out with a browser redirect rather than a background SAML
request (Keycloak Server Administration Guide, SAML client settings).

```show
title: "Where logout messages can go"
text: "Step through the logout addresses Keycloak publishes in the metadata app2 keeps."
simplifies: "Lines found with grep; the binding names (urn:oasis:names:tc:SAML:2.0:bindings:…) and the addresses are cut with …."
scene:
  type: terminal
  host: "root@app2 (idp.xml)"
  prompt: "$"
  from: "sso-web-saml, app2, Keycloak 26.8.4 metadata"
simulate:
  - caption: "Keycloak's SingleLogoutService, one per binding, all at the same address on its page origin. An SP sends its LogoutRequest there."
    run:
      cmd: "grep -o '<[a-zA-Z:]*SingleLogoutService[^>]*>' /etc/apache2/mellon/idp.xml | head -4"
      out: |
        <md:SingleLogoutService Binding="…HTTP-POST" Location="…:8081/realms/harbor/protocol/saml">
        <md:SingleLogoutService Binding="…HTTP-Redirect" Location="…:8081/realms/harbor/protocol/saml">
        <md:SingleLogoutService Binding="…HTTP-Artifact" Location="…:8081/realms/harbor/protocol/saml">
        <md:SingleLogoutService Binding="…SOAP" Location="…:8081/realms/harbor/protocol/saml">
      hl: {"HTTP-Redirect": info}
  - caption: "The SOAP line is the server-to-server way; the other three go through the browser."
    run: {hl: {"…SOAP": warn}}
  - caption: "Outcome: an SP knows where to send a logout. Whether a logout reaches every app still depends on each app answering."
```

**SAML or OIDC?** Both do web sign-in well when set up with care, and Keycloak speaks both. The
differences are practical.

```show
title: "SAML and OpenID Connect, point by point"
text: "Step through the practical differences, with the lab's two apps as examples."
simplifies: "Each row is a summary; a real choice also depends on what the app and its vendor support."
scene:
  type: table
  from: "sso-web-saml and sso-web-oidc-login settings; SAML 2.0 and OpenID Connect specs"
tables:
  compare:
    columns: [point, "SAML (app2)", "OIDC (app1)"]
    rows: []
simulate:
  - caption: "The format: an XML assertion with an XML signature, against a JSON Web Token (JWT)."
    tables: {compare: {set: [[format, XML assertion, JWT (JSON)]]}}
  - caption: "How the app learns the IdP's keys: a saved metadata file, against a key set fetched by kid."
    tables: {compare: {set: [[keys, saved metadata, "jwks_uri, by kid"]]}}
  - caption: "Calling an API: SAML has no access token of its own; OIDC comes with OAuth 2.0 access tokens."
    tables: {compare: {set: [[APIs, "no built-in token", OAuth access tokens]]}}
  - caption: "Logout: SAML's single logout, against OIDC's RP-initiated, front-channel and back-channel logout."
    tables: {compare: {set: [[logout, single logout (SLO), three logout specs]]}}
  - caption: "Where you meet it: many enterprise and software-as-a-service apps, against newer web, mobile and API work."
    tables: {compare: {set: [[common in, enterprise and SaaS apps, "web, mobile, APIs"]]}}
  - caption: "Outcome: use what the app supports. Where it supports both and calls APIs, OIDC's tokens fit; for an existing SAML estate, SAML is fine."
```

```quiz
question: "An older payroll app supports only SAML. The company's IdP is Keycloak, whose other apps use OIDC. What does that mean for the payroll app?"
choices:
  - text: "It can join the same SSO: Keycloak registers it as a SAML client, and the same Keycloak session signs people in"
    correct: true
    why: "app1 and app2 in the lab are exactly that: one IdP, one session, two protocols."
  - text: "It needs its own IdP, because one IdP speaks one protocol"
    why: "Keycloak speaks both; the protocol is a property of each client."
  - text: "It must be rewritten to use OIDC"
    why: "SAML is a supported, secure choice when signatures, audiences and metadata are handled well."
```

```quiz
question: "carol signs out of app2, and app2 sends a LogoutRequest to Keycloak. carol is also signed in to a third SAML app that has no SingleLogoutService in its metadata. What happens there?"
choices:
  - text: "Her session at that app lives on until it times out, because Keycloak has no address to tell it"
    correct: true
    why: "Single logout reaches only the SPs that take part; an SP that publishes no logout address keeps its own session."
  - text: "Keycloak ends it anyway, since Keycloak's session is gone"
    why: "Ending Keycloak's session stops new sign-ins; it can't reach into another app's cookie."
  - text: "app2 ends it, because both apps trust the same IdP"
    why: "SPs don't talk to each other; logout goes through the IdP."
```

```quiz
question: "Why does the Web Browser SSO profile require a SessionIndex in the AuthnStatement when the IdP supports single logout?"
choices:
  - text: "So that a later LogoutRequest can name the exact session at the IdP that the SP's session came from"
    correct: true
    why: "SAML Profiles §4.1.4.2: the SessionIndex lets logout requests be made per session, not for every session the person has."
  - text: "So that the SP can refresh the assertion later"
    why: "SAML has no refresh; the SP signs the person in again with a new request."
  - text: "It carries the SP's session cookie"
    why: "The SP's cookie never goes into an assertion; the IdP writes the SessionIndex."
```

<details class="deeper"><summary>Going deeper: brokering a partner's identity provider</summary>

**The plain idea.** Harbor starts working with a shipping partner whose staff already have accounts at
their own company's IdP. Copying them into Harbor's realm brings back the two-passwords problem. Instead,
Harbor's Keycloak can trust the partner's IdP, and sign the partner's people in to Harbor's apps.

Keycloak calls this **identity brokering**: Keycloak acts as an intermediary between the apps it serves
and an external IdP, which can speak SAML 2.0, OpenID Connect 1.0 or OAuth 2.0 (Keycloak Server
Administration Guide, integrating identity providers). The flow, from the guide:

1. The person opens an app; the app sends them to Keycloak, as in Part 2.
2. Keycloak shows a list of IdPs, or goes straight to a default one, and sends the person there with a
   request of its own. For a SAML partner IdP, Keycloak is the SP.
3. The partner IdP signs them in and sends its answer back to Keycloak, which checks it.
4. The first time, Keycloak creates or links a local account, following the IdP's **first login flow**.
5. Keycloak signs the person in to the app with its own assertion or token. The app sees only Keycloak.

**Defensive points.** The guide warns that linking an existing local account automatically, for
example by an email address the partner sends, is a potential security hole, because you can't always
trust what an external IdP says. Map the partner's attributes or groups to Harbor's roles on purpose,
with the IdP's mappers, rather than trusting whatever arrives.

Everything in this lesson applies to the
broker's own SP side: it needs the partner's metadata, checks the partner's signatures and audience, and
must follow the partner's key changes.

</details>

<details class="deeper"><summary>Going deeper: why single logout is fragile</summary>

Logout messages, like sign-in messages, travel by a binding: through the browser (Redirect, POST or
Artifact) or server to server (SOAP). The IdP repeats its LogoutRequest for each other SP in the session,
one after another (SAML Profiles §4.4, §4.4.2). Through the browser, that means visiting each SP in turn,
and an SP that doesn't answer, or sends the browser elsewhere, can leave the rest unreached.

Over SOAP,
each SP must be reachable from the IdP, and the SP's session can only be ended if it is kept on the
server; the profile notes that a session held only in a cookie needs the browser (§4.4).

Two habits help. Keep each SP's own session short enough that a missed logout doesn't last long. And
when a person must be locked out at once, as when they leave the company, disable the account at the IdP
and end their sessions there, then check the apps that keep long sessions of their own.

</details>

## Background

**Who made it.** The OASIS Security Services Technical Committee was launched in January 2001
([OASIS Security Services TC FAQ](https://www.oasis-open.org/committees/security/faq.php)). OASIS announced that its members had approved SAML 1.0 as an
OASIS Open Standard on 6 November 2002 ([OASIS press release, 6 November 2002](https://www.oasis-open.org/?p=3783)).

The Liberty Alliance had its own Liberty Identity
Federation Framework (ID-FF), and later submitted version 1.2 of it to the committee as input for
SAML 2.0 (OASIS FAQ). Federation
also grew on the way: the Technical Overview notes that linking accounts out of band was the only style
of federation SAML 1 supported, and that earlier versions relied on out-of-band agreement on the kinds of
identifiers used (§3.3, §5.4.1).

## Summary

- In SAML the identity provider sends the app a signed XML assertion that says who the person is; the app, called a service provider, checks it.
- The two sides exchange metadata once, in advance: entity IDs, addresses and certificates. How the file arrived is what makes it trustworthy.
- The service provider sends a request, and accepts only a response that answers a request it made.
- An assertion names its issuer, its subject, its audience, its validity window, how the person signed in, and facts about them; each part lets the service provider make a check.
- The service provider must read the very element the signature covers, and check it only with a certificate from the metadata.
- The NameID format decides what an app learns: a user name, a stable value for that app alone, or a new value each time.
- The Redirect binding suits short requests, POST carries a signed response through the browser, and Artifact sends only a reference through it.
- When the identity provider changes its signing key, every service provider with a copy of the metadata needs the new certificate first.
- Single logout asks each app in the session to end its own part, so it is only as good as the apps that take part.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Entity ID | a party's unique name in SAML, written as a URI | Part 1 — Metadata and entity IDs |
| Metadata | an XML file a party publishes about itself: entity ID, addresses, bindings and certificates | Part 1 — Metadata and entity IDs |
| AuthnRequest | the service provider's signed request to authenticate a person and answer to it | Part 2 — The AuthnRequest and the Response |
| Response | the identity provider's answer, which names the request it answers and carries the assertion | Part 2 — The AuthnRequest and the Response |
| Assertion Consumer Service (ACS) | the service provider's address where responses arrive | Part 1 — Metadata and entity IDs |
| Assertion | the identity provider's signed statement about the person | Part 3 — Inside an assertion |
| Audience restriction | the condition that names which service provider may rely on the assertion | Part 3 — Inside an assertion |
| NameID | the name an assertion uses for the person; its format says what kind of name it is | Part 4 — NameID formats |
| Binding | the way a SAML message is carried over HTTP: Redirect, POST or Artifact | Part 5 — Bindings: Redirect, POST and Artifact |
| Artifact | a short reference the browser carries in place of the message, which the receiver then fetches itself | Part 5 — Bindings: Redirect, POST and Artifact |
| RelayState | a value the service provider sends with its request and gets back unchanged | Part 5 — Bindings: Redirect, POST and Artifact |
| Single logout (SLO) | SAML's way to end a person's sessions at every app of the session | Part 7 — Single logout, and SAML beside OIDC |

## Check your understanding

1. Where does an SP find the address to send people to, and the certificate to check the IdP with?

   <details class="deeper"><summary>Answer</summary>

   In the IdP's metadata: `SingleSignOnService` for each binding, and the signing certificate in a
   `KeyDescriptor`. app2 keeps it in `idp.xml`.

   </details>

2. Name three checks app2 makes on an assertion, and what each stops.

   <details class="deeper"><summary>Answer</summary>

   The signature (a changed or forged assertion), the audience (an assertion made for another SP), and
   the validity window (an old assertion replayed). Also the recipient and `InResponseTo` (an answer that
   isn't for this sign-in).

   </details>

3. Why can't the Response go by the Redirect binding?

   <details class="deeper"><summary>Answer</summary>

   It is usually too long for an address; the Web Browser SSO profile forbids it.

   </details>

4. What does the browser carry with the Artifact binding, and how does the SP get the assertion?

   <details class="deeper"><summary>Answer</summary>

   Only the artifact, a short reference. The SP sends it in an `ArtifactResolve` over SOAP to the IdP's
   artifact resolution service, here `http://idp:8080/realms/harbor/protocol/saml/resolve`.

   </details>

5. Keycloak rotates its key and app2 stops accepting sign-ins. What do you compare first?

   <details class="deeper"><summary>Answer</summary>

   The certificate in app2's `idp.xml` against the one in Keycloak's current descriptor. If they differ,
   app2's copy of the metadata needs refreshing.

   </details>

## Further consideration

- **Metadata by hand or by address.** app2 keeps a copy of Keycloak's metadata in a file. Reloading it on
  a schedule follows key changes; what would you check so that a bad or tampered download isn't trusted?
- **Which NameID for a new app.** A ticket system that keeps a history per user, a voting app, a partner's
  portal: which format would you give each, and what would the partner learn from it?
- **Encrypting assertions.** SAML can also encrypt assertions so the browser can't read them. With the
  Artifact binding, what would that add, and what would it cost app2 to run?
- **A partner's IdP.** If a partner's staff signed in through Harbor's Keycloak by brokering, which of
  their attributes would you let decide a role in app2, and which would you ignore?
- **IdP-initiated sign-in.** A portal team asks for a page of app tiles that sign people straight in.
  Which SPs would you allow it for, and what would you check first?

## Where you'll see this

```mermaid
flowchart LR
  R["sso-reading-saml<br/>(this lesson)"] --> S["sso-web-saml<br/>app2 as a SAML SP"]
  S --> D["sso-web-directory"]
  D --> X["sso-troubleshooting"]
```

- `sso-web-saml`: you make app2's metadata, register app2 in Keycloak with the Artifact binding, sign carol
  in, and compare the username and transient NameID formats (Parts 1 to 5). The series also reads a real
  assertion, Part 3's tree with values.
- `sso-web-directory`: the same sign-ins, now with people from the office directory.
- `sso-troubleshooting`: tickets where the metadata and signatures of Parts 1 and 6 are what you compare.

## Reference

- [SAML 2.0 Technical Overview (OASIS)](https://docs.oasis-open.org/security/saml/Post2.0/sstc-saml-tech-overview-2.0.html):
  §4.1 assertions, protocols, bindings and profiles, §4.4.2 and §4.5 transient identifiers, the Web Browser SSO profile
- [SAML 2.0 Technical Overview (OASIS)](https://docs.oasis-open.org/security/saml/Post2.0/sstc-saml-tech-overview-2.0.html)
  more sections: §2.1 multi-domain single sign-on (cookies never sent between DNS domains, proprietary
  protocols impractical); §3.3 and §5.4.1 what SAML 1 relied on; §4.4.2 and §4.5 pseudonyms against
  correlation; §4.6 and §5.1.3 signing with POST and with Artifact; §5.1.1 how to choose a binding
- [OASIS Security Services (SAML) TC FAQ](https://www.oasis-open.org/committees/security/faq.php): the
  committee launched in January 2001; SAML V1.0 approved November 2002; ID-FF V1.2 submitted as input for
  SAML V2.0
- [OASIS press release, "Security Assertion Markup Language (SAML) Ratified as OASIS Open Standard"](https://www.oasis-open.org/?p=3783)
  (6 November 2002): members approved SAML v1.0 as an OASIS Open Standard
- [SAML 2.0 Core (OASIS)](https://docs.oasis-open.org/security/saml/v2.0/saml-core-2.0-os.pdf): title page
  (OASIS Standard, 15 March 2005); §1.3.4 ID values (unique, declared exactly once); §2 assertions (§2.2.3
  NameID, §2.2.4 EncryptedID, §2.2.5 Issuer, §2.3.4 EncryptedAssertion, §2.4 Subject, §2.5 Conditions,
  §2.5.1.2 NotBefore and NotOnOrAfter, §2.5.1.4 AudienceRestriction, §2.5.1.5 OneTimeUse and clock skew,
  §2.7.2 AuthnStatement, §2.7.3 AttributeStatement, §2.7.3.2 EncryptedAttribute); §3.2.2 and §3.3.3
  Response; §3.4.1 AuthnRequest and §3.4.1.1 NameIDPolicy; §3.5 artifact resolution and §3.5.3 one-time use
  of an artifact; §3.7 single logout; §5.4 XML Signature profile (§5.4.1 enveloped signatures, §5.4.2 a
  single Reference to the root element's ID, §5.4.4 transforms, §5.4.5 KeyInfo optional); §6.1 and §6.2
  encryption, and signing before encrypting; §8.3 NameID formats (§8.3.1 unspecified, §8.3.2 email
  address, §8.3.7 persistent and its privacy rules, §8.3.8 transient)
- [SAML 2.0 Bindings (OASIS)](https://docs.oasis-open.org/security/saml/v2.0/saml-bindings-2.0-os.pdf):
  §3.2 SOAP, §3.4 HTTP Redirect (§3.4.3 RelayState, 80 bytes, integrity; §3.4.4.1 DEFLATE encoding and the
  `SigAlg` and `Signature` parameters), §3.5 HTTP POST (§3.5.4 the SAMLResponse and RelayState form
  controls, §3.5.5.2 Destination and the RelayState warning, §3.5.8 example), §3.6 HTTP Artifact (§3.6.4
  the type 0x0004 artifact)
- [SAML 2.0 Profiles (OASIS)](https://docs.oasis-open.org/security/saml/v2.0/saml-profiles-2.0-os.pdf):
  §4.1 Web Browser SSO (§4.1.2 no Redirect binding for the Response, §4.1.3.5 signed assertions with POST,
  §4.1.4.2 the bearer confirmation, audience and SessionIndex, §4.1.4.3 response processing and clock
  skew, §4.1.4.4 artifact resolution mutually authenticated, §4.1.4.5 replay cache with POST, §4.1.5
  unsolicited responses, §4.1.6 WantAuthnRequestsSigned), §4.4 and §4.4.2 single logout
- [SAML 2.0 Metadata (OASIS)](https://docs.oasis-open.org/security/saml/v2.0/saml-metadata-2.0-os.pdf):
  §2.3.1 and §2.3.2 EntityDescriptor, entityID, validUntil and cacheDuration, §2.4 role descriptors
  (§2.4.1.1 KeyDescriptor and its use, §2.4.3 WantAuthnRequestsSigned, §2.4.4 AuthnRequestsSigned,
  WantAssertionsSigned and indexed ACS endpoints), §3 signed metadata
- [XML Signature Syntax and Processing (W3C)](https://www.w3.org/TR/xmldsig-core1/) and
  [XML Encryption Syntax and Processing (W3C)](https://www.w3.org/TR/xmlenc-core1/): the signature and
  encryption formats SAML builds on
- [Somorovsky, Mayer, Schwenk, Kampmann, Jensen: "On Breaking SAML: Be Whoever You Want to Be", USENIX
  Security 2012](https://www.usenix.org/conference/usenixsecurity12/technical-sessions/presentation/somorovsky):
  XML signature wrapping in 11 of 14 SAML frameworks tested
- [Keycloak Server Administration Guide](https://www.keycloak.org/docs/latest/server_admin/index.html):
  SAML clients (Name ID Format and Force Name ID Format, IDP-Initiated SSO URL name, Force POST and artifact
  binding, Include OneTimeUse Condition, Sign Documents and Sign Assertions, Keys tab: Encrypt Assertions
  and Use metadata descriptor URL), IDP Initiated login, configuring realm keys (one active key pair,
  passive keys, rotating keys every three to six months), integrating identity providers (identity broker
  flow, first login flow and its warning on automatic linking)
- [mod_auth_mellon](https://github.com/latchset/mod_auth_mellon): the SP module app2 uses, built on Lasso;
  `MellonIdPMetadataFile`, `MellonIdPCAFile`, `MellonSPPrivateKeyFile`, `MellonDefaultLoginPath`,
  `MellonSamlResponseDump`, `mellon_create_metadata`
- sso-web-saml lab runs (PYITE, Dec 2026, Keycloak 26.8.4): carol's six sign-in hops from
  `pyite-sso-walk`, app2's entity ID and Keycloak's metadata addresses, app2's Mellon settings, the
  attributes app2 showed, the username and transient NameID lever run
