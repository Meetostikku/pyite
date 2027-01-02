# Proving who you are: passwords, MFA and phishing resistance

## Introduction

**What authentication is and the problem it solves.** Anyone can type a user name. Authentication
is the proof that the person behind it is who they claim to be, and a stolen login gets past every
firewall in this module, because its traffic looks exactly like the real user's. This lesson covers
the proofs: passwords, multi-factor authentication (MFA), and the phishing-resistant kinds.

**Where it came from.** Password defenses were learned from attacks. Robert Morris and Ken Thompson
of Bell Laboratories told how early Unix's password scheme was designed in "Password Security: A
Case History". Their summary says the design came from countering observed attempts to break in, and
calls it a compromise between extreme security and ease of use
([Morris and Thompson, 1979](https://doi.org/10.1145/359168.359172)). The section on storing
passwords tells what they changed.

**Where this lesson fits.** This reading comes after the firewall and segmentation series of the
Network security module, and follows `security-reading-threat-model`, where Spoofing is the first
letter of STRIDE. The access control labs that follow, `security-access-control-dot1x` and
`security-access-control-radius-policy`, make a switch port ask for these proofs before it lets a
device on.

## Before you start

- `security-reading-threat-model`: Spoofing, the first letter of STRIDE, is pretending to be someone else. Authentication is the defense against it.
- Verifying a login needs two ideas used below: encryption hides data from anyone without the key, and a server is the machine that checks what your browser or laptop sends.
- No lab runs here. The next labs in this module, `security-access-control-dot1x` and `security-access-control-radius-policy`, make a switch port ask for credentials before it lets a device on.

## The problem: a name is not a proof

Every login answers three questions, in order, and it helps to keep them apart:

| Step | Question | Example |
|---|---|---|
| **identification** | who do you say you are? | typing the user name `alice` |
| **authentication** | prove it | the password, a code from a phone, a security key |
| **authorization** | now that we know it's you, what may you do? | alice may read the payroll share, not change it |

Anyone can type `alice`. Authentication is what makes the claim believable, and it is the step attackers go after most, because a stolen login gets past every firewall in this module: the traffic looks exactly like the real user's.

Verizon's 2025 Data Breach Investigations Report found the abuse of stolen credentials in 22% of the breaches it studied, the most common way in that year, just ahead of exploited vulnerabilities at 20%. Its 2026 report has exploited vulnerabilities in first place. Stolen logins remain one of the two main ways in.

This lesson follows the US National Institute of Standards and Technology (NIST) guideline on authentication, Special Publication (SP) 800-63B-4, published in final form in July 2025. It is written for US federal systems, but it is public, plain and widely copied.

```mermaid
flowchart LR
  A["identification: user name"] --> B["authentication: one or more factors"]
  B --> C{"verifier checks the proof"}
  C -->|"good"| D["authorization: what this user may do"]
  C -->|"bad"| E["refused, counted, rate-limited"]
```

## Three kinds of factor

A **factor** is one kind of proof. NIST names three:

| Factor | Means | Examples | Weakness |
|---|---|---|---|
| **something you know** | a secret in your head | a password, a PIN | can be guessed, reused, typed into a fake site |
| **something you have** | a device you hold | a phone app, a hardware security key, a smart card | can be lost or stolen |
| **something you are** | a body feature | a fingerprint, a face | can't be changed if copied |

**Multi-factor authentication (MFA)** asks for two or more *different* kinds. Two passwords are still one factor. A biometric has a special place: NIST accepts it only together with a physical authenticator, such as a fingerprint that unlocks a key stored on a phone, never on its own over a network.

```show
title: Which logins are multi-factor?
text: Step through four logins and count the kinds of factor each one uses.
simplifies: "Four common examples; each counts kinds of factor, not the number of prompts."
scene:
  type: table
  from: "NIST SP 800-63B-4: the three factor types; biometrics only with a physical authenticator"
tables:
  "kinds of factor":
    columns: [login, factors, "MFA?"]
    rows: []
simulate:
  - caption: "A password and then a security question: both are something you know. One kind, so not MFA."
    tables: {"kinds of factor": {set: [["password + question", "know, know", "no"]]}}
    mark: {"kinds of factor": {"password + question": bad}}
  - caption: "A password and a code from an app on your phone: something you know and something you have."
    tables: {"kinds of factor": {set: [["password + app code", "know, have", "yes"]]}}
    mark: {"kinds of factor": {"password + app code": ok}}
  - caption: "A fingerprint that unlocks a key stored on the phone: something you are, used with something you have."
    tables: {"kinds of factor": {set: [["fingerprint + phone key", "are, have", "yes"]]}}
    mark: {"kinds of factor": {"fingerprint + phone key": ok}}
  - caption: "A fingerprint checked on its own over the network is not accepted: NIST allows a biometric only together with a physical authenticator."
    tables: {"kinds of factor": {set: [["fingerprint alone", "are", "not accepted"]]}}
    mark: {"kinds of factor": {"fingerprint alone": warn}}
```

## Passwords, the way NIST now says to do them

Passwords will be with us for a long time, so they should at least be good ones. SP 800-63B-4 changed several rules that many organizations still enforce. What it says, for a password a person chooses:

| Rule | SP 800-63B-4 | Why |
|---|---|---|
| minimum length | at least **15** characters when the password is the only factor; at least **8** when it is part of MFA | length is what makes guessing slow |
| maximum length | verifiers should allow at least 64 (a recommendation) | long passphrases are easy to remember |
| composition rules ("one capital, one digit, one symbol") | must not be imposed | people meet them predictably (`Summer2025!`), so they add little |
| forced periodic changes | must not be required; a change must be forced when there is evidence of compromise | forced changes produce `Summer2026!` |
| blocklist | new passwords must be checked against a list of common, expected or compromised values | the passwords attackers try first are refused up front |

```show
title: Old password rules against SP 800-63B-4
text: Step through four rules many organizations still enforce, and what NIST says now.
simplifies: "Four rules for passwords a person chooses; NIST's rules for generated secrets and PINs are left out."
scene:
  type: table
  from: "NIST SP 800-63B-4 (July 2025), password verifier requirements"
tables:
  "password rules":
    columns: [rule, old habit, SP 800-63B-4]
    rows: []
simulate:
  - caption: "Length decides how long guessing takes. A password alone must be 15 characters or more."
    tables: {"password rules": {set: [[length, "8 characters", "15 alone, 8 with MFA"]]}}
    mark: {"password rules": {length: ok}}
  - caption: "Composition rules are out: people satisfy them in the same few ways."
    tables: {"password rules": {set: [[composition, "upper, digit, symbol", "must not"]]}}
    mark: {"password rules": {composition: warn}}
  - caption: "Changing every 90 days is out; a change is forced only when there's evidence of compromise."
    tables: {"password rules": {set: [[expiry, "every 90 days", "only on compromise"]]}}
    mark: {"password rules": {expiry: warn}}
  - caption: "New: every new password is checked against a blocklist of common and breached ones."
    tables: {"password rules": {set: [[blocklist, "none", "must check"]]}}
    mark: {"password rules": {blocklist: ok}}
```

## How a server stores a password

A server must check passwords without keeping them, because a database of passwords is the most valuable file an attacker could copy. So it keeps a **hash**: the output of a one-way function. At login it hashes what was typed and compares. Three details make a hash fit for passwords:

- **A salt.** A random value, different for every account, mixed in before hashing and stored next to the hash. Two users with the same password get different hashes, and an attacker can't use one precomputed table for everyone. NIST asks for a salt of at least 32 bits.
- **A slow, memory-hard function.** An ordinary hash like SHA-256 is built to be fast, so an attacker with a copy of the database can try billions of guesses a second. Password hashing schemes are built to be slow and, the newer ones, to need a lot of memory, so each guess costs real work.
- **A pepper (optional).** A secret key kept apart from the database, for example in a hardware module, mixed into the hash. A copy of the database alone is then not enough to test guesses. NIST recommends such a keyed step.

Salts and slow functions came out of attacks on early Unix (see the fold at the end of this section). Every scheme in the table below also has a cost setting, so it can be made slower as hardware gets faster. Each login costs the server that work too, so the setting is as slow as users will tolerate, not as slow as security alone would like.

The Open Worldwide Application Security Project (OWASP) Password Storage Cheat Sheet ranks the schemes, with minimum settings:

| Scheme | OWASP minimum | Note |
|---|---|---|
| **Argon2id** | 19 MiB of memory, 2 iterations, 1 degree of parallelism | the first choice |
| **scrypt** | cost N = 2^17, block size 8, parallelism 1 | when Argon2id isn't available |
| **bcrypt** | work factor 10 or more | only uses the first 72 bytes of a password |
| **PBKDF2-HMAC-SHA256** | 600,000 iterations | where a FIPS-validated scheme is required |

On a Linux server the hashes live in `/etc/shadow`, readable only by root. The second field of each line starts with a marker that names the scheme, as `crypt(5)` documents: `$y$` is **yescrypt** and `$6$` is the older SHA-512-based `sha512crypt`. The salt follows the marker, then the hash. `users-accounts-passwd-shadow` in the Linux course reads every field of a real entry.

<details class="deeper"><summary>Going deeper: where salts and slow hashes came from</summary>

Salts and slow functions were learned from attacks on early Unix. Its first password scheme turned out to be too fast, so the most likely passwords could be tried by brute force. Seventh Edition Unix switched to a deliberately slower scheme based on the Data Encryption Standard (DES) and added a 12-bit salt, so an attacker had to crack each password separately instead of the whole file at once ([Wikipedia: crypt (C)](https://en.wikipedia.org/wiki/Crypt_(C)#Traditional_DES-based_scheme)). Morris and Thompson's case history, in the Introduction, tells how that design was reached.

Twenty years later, Niels Provos and David Mazières presented bcrypt at the 1999 Annual Technical Conference of the Advanced Computing Systems Association (USENIX), as "A Future-Adaptable Password Scheme". Their abstract says the cost of a secure password scheme must increase as hardware improves, and bcrypt is built with an adjustable cost so it can ([Provos and Mazières, 1999](https://www.usenix.org/legacy/events/usenix99/provos.html)). The trade-off echoes the compromise Morris and Thompson described.

</details>

```show
title: A login checked against a salted hash
text: Step through one login on a server that never stores the password itself.
simplifies: "One account; the scheme's parameters and the pepper are left out."
stage:
  nodes:
    user: {at: [40, 140], label: "alice", kind: host}
    srv: {at: [300, 140], label: "server", kind: server}
    db: {at: [540, 140], label: "stored: salt + hash", kind: server}
  links:
    - user-srv
    - srv-db
simulate:
  - caption: "alice sends her user name and password, over an encrypted connection."
    send: [{path: [user, srv], label: "alice + password"}]
  - caption: "The server looks up alice's stored record: the scheme, her own salt and the hash. The password itself isn't there."
    send: [{path: [srv, db], label: "lookup alice"}, {path: [db, srv], label: "scheme, salt, hash", at: 0.8}]
  - caption: "It runs the same slow scheme over the typed password and that salt, and compares the results. They match, so alice is authenticated."
    ports: {srv:user: {text: "hashes match", tone: ok}}
  - caption: "If the database is copied, every guess still costs the attacker one slow, salted hash per account. A long password from no list keeps them guessing for good."
    ports: {db:srv: {text: "copied? slow to attack", tone: warn}}
```

## Multi-factor authentication, and how it is still phished

A second factor stops a stolen password from being enough on its own. NIST and CISA recommend it, and CISA's campaign page puts the message simply: more than a password. But MFA methods differ a lot in what they stop:

| Method | How it works | What still gets through |
|---|---|---|
| **code by text message or phone call** | the service sends a code over the phone network | NIST marks it *restricted*: the code goes to a phone number, which can be moved to another SIM (Subscriber Identity Module) card |
| **one-time code app (TOTP, Time-based One-Time Password)** | the phone and the server share a secret and compute a code from the current time, a new one every 30 seconds by default (RFC 6238) | a fake login page asks for the code and passes it on within the 30 seconds |
| **push approval** | the phone shows "Is this you signing in?" | **push bombing**, which CISA also calls push fatigue: the attacker who has the password sends prompts until the user taps Approve |
| **push with number matching** | the user types the number the login page shows into the app | resists push bombing, but CISA notes it can still be phished |

The common weakness: the user is the one who decides which site gets the proof. A convincing copy of the login page can collect the password and the code and use them on the real site at once. Training helps, but it relies on people never making a mistake.

```show
title: A one-time code relayed by a fake page, and a security key that refuses
text: Step through the same phishing email against two kinds of second factor.
simplifies: "One user and one look-alike site; the relaying is drawn as one step. This is the reason phishing resistance exists, not a method to copy."
scene:
  type: ladder
  from: "CISA, Implementing Phishing-Resistant MFA (fact sheet); NIST SP 800-63B-4, phishing resistance"
  parties: [{user: "alice"}, {fake: "look-alike site"}, {real: "real site"}]
simulate:
  - caption: "alice follows a link to a page that looks exactly like her company's login, and types her password and her one-time code."
    send: [{from: user, to: fake, label: "password + code"}]
  - caption: "The look-alike page passes both on to the real site within the code's 30 seconds. The real site sees a correct password and a correct code."
    send: [{from: fake, to: real, label: "password + code (relayed)"}]
    mark: {real: {text: "signed in as alice", tone: bad}}
  - caption: "Now alice has a security key or passkey (WebAuthn). The look-alike page asks it to sign in."
    send: [{from: fake, to: user, label: "sign-in request"}]
  - caption: "The key holds a credential only for the real site's name. The browser tells it which site is really asking, so it has nothing to give the look-alike: no code to copy, nothing to relay."
    mark: {user: {text: "nothing to give", tone: ok}, real: null}
```

## Phishing-resistant authenticators

NIST calls an authenticator **phishing-resistant** when a look-alike site can't use it, because the proof is bound to the real party. SP 800-63B-4 accepts two ways to bind it:

- **Verifier-name binding.** The authenticator signs a challenge together with the name of the site asking, as the browser sees it. The World Wide Web Consortium (W3C) Web Authentication standard (WebAuthn, Level 3 a W3C Recommendation since August 2026) works this way: each credential is scoped to one site, so a look-alike domain gets nothing. WebAuthn with a security key, or with a **passkey** (the FIDO (Fast IDentity Online) Alliance's name for an authentication credential based on FIDO standards, often kept on a phone or synced between a person's devices), is the common form.
- **Channel binding.** The authentication is tied to the encrypted connection itself, as with a smart card or a client certificate used in Transport Layer Security (TLS). A relay in the middle has a different connection, so the proof doesn't fit it.

CISA's fact sheet names FIDO/WebAuthn and public-key-infrastructure (PKI) smart cards as the phishing-resistant forms to move to.

WebAuthn became a W3C Recommendation on March 4, 2019, at Level 1, with editors from Google, Mozilla, Microsoft, Nok Nok Labs and Yubico ([W3C, Web Authentication Level 1](https://www.w3.org/TR/2019/REC-webauthn-1-20190304/)).

WebAuthn's first edition states the design choice: a credential is created at the request of one relying party, the site being logged in to, and afterward can only be accessed by origins belonging to that relying party, a scoping the browser and the authenticator enforce together ([W3C, Web Authentication Level 1, §1](https://www.w3.org/TR/2019/REC-webauthn-1-20190304/)). A look-alike site is not that relying party, so the credential is never offered to it, however the user was fooled.

The cost moves from the user's judgment to the device: lose every authenticator that holds a credential, and the account needs another way back in. Section 13.6 of the same edition says a lost authenticator takes its credentials with it and advises registering several credentials per account.

```show
title: Two ways to bind a proof to the real party
text: Step through what each kind of phishing-resistant authenticator binds its proof to.
simplifies: "One example of each binding; NIST SP 800-63B-4 defines both."
scene:
  type: table
  from: "NIST SP 800-63B-4, phishing resistance; W3C WebAuthn Level 3; CISA fact sheet"
tables:
  "what the proof is bound to":
    columns: [binding, example, a look-alike site gets]
    rows: []
simulate:
  - caption: "Verifier-name binding: the authenticator signs a challenge together with the site name the browser sees. A credential made for the real site is never offered to another."
    tables: {"what the proof is bound to": {set: [[verifier name, "WebAuthn, passkey", nothing]]}}
    mark: {"what the proof is bound to": {verifier name: ok}}
  - caption: "Channel binding: the proof is tied to the encrypted connection itself. A relay has its own connection, so the proof doesn't fit it."
    tables: {"what the proof is bound to": {set: [[channel, "smart card, client cert", "a proof that won't fit"]]}}
    mark: {"what the proof is bound to": {channel: ok}}
  - caption: "A one-time code is bound to neither: whoever types it in first, on any site, can use it. That is why it isn't phishing-resistant."
    tables: {"what the proof is bound to": {set: [[none, "one-time code", "a code it can relay"]]}}
    mark: {"what the proof is bound to": {none: bad}}
```

## Authenticator assurance levels

SP 800-63B-4 sorts logins into three **authenticator assurance levels (AAL)**, numbered AAL1 to AAL3, so a system can say how strong its authentication must be:

| Level | Asks for | Example |
|---|---|---|
| **AAL1** | one factor, or more | a password of 15 characters or more |
| **AAL2** | two factors; the verifier must offer at least one phishing-resistant option | password plus a code app, or a passkey |
| **AAL3** | phishing resistance, with a key that can't be copied out of hardware | a hardware security key or a smart card |

Synced passkeys meet AAL2 but not AAL3, because a key that syncs between devices can, by design, leave the hardware it was made on.

```show
title: Picking an authenticator for three systems
text: Step through three systems and the assurance level each one needs.
simplifies: "Three examples; a real choice also weighs cost, recovery when a device is lost, and who the users are."
scene:
  type: table
  from: "NIST SP 800-63B-4, authenticator assurance levels; CISA phishing-resistant MFA fact sheet"
tables:
  "which authenticator, where":
    columns: [system, level, authenticator]
    rows: []
simulate:
  - caption: "A staff wiki with nothing sensitive: one strong factor is acceptable."
    tables: {"which authenticator, where": {set: [[staff wiki, AAL1, "15+ char password"]]}}
  - caption: "Email and the VPN reached from home: two factors, with a phishing-resistant choice on offer."
    tables: {"which authenticator, where": {set: [["email, VPN", AAL2, "passkey or code app"]]}}
    mark: {"which authenticator, where": {"email, VPN": info}}
  - caption: "Administrators of the firewalls and the backup system: the logins attackers want most. Phishing-resistant, hardware-bound."
    tables: {"which authenticator, where": {set: [[admin accounts, AAL3, "hardware security key"]]}}
    mark: {"which authenticator, where": {admin accounts: ok}}
```

## Where the protocols come in

This lesson is about the proof itself. Carrying it across a network is the job of protocols, which come later:

- **On the network edge, in this module:** 802.1X and RADIUS (Remote Authentication Dial-In User Service), in `security-access-control-dot1x` and `security-access-control-radius-policy`, make a switch port or access point ask for credentials and check them on a central server.
- **In the Identity area of the course (planned):** directories (LDAP and Active Directory), Kerberos, TACACS+ for device administration, and single sign-on with SAML (Security Assertion Markup Language) and OpenID Connect. Each one carries a proof made by the factors in this lesson; none of them makes a weak factor strong.

```show
title: The proof, and the protocols that carry it
text: Step through where the factors from this lesson travel next.
simplifies: "Named only; each protocol has its own lessons, in this module or in the planned Identity area."
scene:
  type: lanes
  from: "this module's access-control labs; the planned Identity area of the course"
  lanes: [{proof: the proof}]
  slots: [{factor: factors}, {edge: network edge}, {identity: Identity area}]
simulate:
  - caption: "The user proves who they are with the factors from this lesson: a password, a key, a passkey."
    pins: {now: factor}
    mark: {proof.factor: {text: "this lesson", tone: info}}
  - caption: "On the network edge, 802.1X and RADIUS carry that proof from a switch port or access point to a central server: the next labs."
    pins: {now: edge}
    mark: {proof.edge: {text: "802.1X, RADIUS", tone: info}}
  - caption: "Directories, Kerberos, TACACS+ and single sign-on carry it to applications and devices, in the Identity area. None of them makes a weak factor strong."
    pins: {now: identity}
    mark: {proof.identity: {text: "LDAP, SAML, OIDC", tone: muted}}
```

## Summary

- Identification says who you claim to be, authentication proves it, and authorization says what you may do.
- The factors are something you know, something you have and something you are. MFA needs two different kinds.
- NIST now asks for length and a blocklist. Composition rules and changes on a schedule are out.
- A server stores a salted, slow hash and never the password. A salt stops one table from working against every account, and a slow function makes each guess cost real work.
- In a Linux shadow file, the marker at the start of the second field names the scheme. The salt and the hash follow it.
- A one-time code can be relayed by a fake page, and a push prompt can be approved by mistake. Both leave the user to judge which site is asking.
- A phishing-resistant proof is bound to the real site's name or to the encrypted connection, so a look-alike site gets nothing it can use.
- AAL1 to AAL3 say how strong a login must be. Only AAL3 demands phishing resistance with a key that can't leave its hardware.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Authentication | proving that you are who you say you are | The problem: a name is not a proof |
| Authorization | what you may do once you are known | The problem: a name is not a proof |
| Factor | one kind of proof: know, have or are | Three kinds of factor |
| MFA | a login that uses two or more different kinds of factor | Three kinds of factor |
| Blocklist | common, expected or compromised passwords that a new one is checked against | Passwords, the way NIST now says to do them |
| Hash | the output of a one-way function, stored in place of the password | How a server stores a password |
| Salt | a random value per account, mixed in before hashing | How a server stores a password |
| Pepper | a secret key kept apart from the database and mixed into the hash | How a server stores a password |
| TOTP | a code computed from a shared secret and the current time | Multi-factor authentication, and how it is still phished |
| Push bombing | sending prompts until the user taps Approve | Multi-factor authentication, and how it is still phished |
| Passkey | a FIDO credential, often kept on a phone or synced between devices | Phishing-resistant authenticators |
| AAL | authenticator assurance level: how strong the authentication must be | Authenticator assurance levels |

## Check your understanding

1. A login page asks for a password and then for the answer to a security question. Is that multi-factor authentication? Why or why not?
2. Your password policy requires 8 characters with a capital, a digit and a symbol, changed every 90 days. Which parts would you drop and which would you add to follow SP 800-63B-4?
3. An attacker copies a user table whose hashes are unsalted SHA-256. What can they do that a salted Argon2id table would make much harder?
4. Users approve sign-in prompts they didn't start. Which method is being abused, and what would you move them to?
5. Why can't a look-alike site use a passkey made for the real site, when it can use a one-time code?

## Where you'll see this

- `security-access-control-dot1x`: a switch port that asks for credentials before it forwards anything.
- `security-access-control-radius-policy`: the central server that checks credentials and decides where a device goes.
- `wifi-enterprise-peap` and `wifi-enterprise-eap-tls`: Wi-Fi logins by password inside a tunnel, and by certificate with no password at all.
- `compliance-controls-failed-logins`: locking an account after repeated failures, and the evidence an auditor asks for.

## Reference

- [NIST SP 800-63B-4, Digital Identity Guidelines: Authentication and Authenticator Management (July 2025)](https://csrc.nist.gov/pubs/sp/800/63/b/4/final): factors; password length, composition, expiry and blocklist rules; salted password hashing and the keyed step; restricted authenticators (PSTN); phishing resistance by verifier-name and channel binding; AAL1 to AAL3 ([HTML edition](https://pages.nist.gov/800-63-4/sp800-63b.html))
- [OWASP Password Storage Cheat Sheet](https://cheatsheetseries.owasp.org/cheatsheets/Password_Storage_Cheat_Sheet.html): Argon2id, scrypt, bcrypt and PBKDF2 with minimum settings; salt and pepper
- [Wikipedia: crypt (C), Traditional DES-based scheme](https://en.wikipedia.org/wiki/Crypt_(C)#Traditional_DES-based_scheme): the first scheme too fast, Seventh Edition Unix's slower DES scheme and 12-bit salt
- Robert Morris and Ken Thompson, "Password Security: A Case History", Communications of the Association for Computing Machinery (ACM) 22(11), November 1979, pp. 594–597 ([doi:10.1145/359168.359172](https://doi.org/10.1145/359168.359172)): the abstract, a design shaped by observed attempts to penetrate the system, a compromise between extreme security and ease of use
- Niels Provos and David Mazières, ["A Future-Adaptable Password Scheme"](https://www.usenix.org/legacy/events/usenix99/provos.html), 1999 Annual Technical Conference of the Advanced Computing Systems Association (USENIX), Monterey, June 1999, pp. 81–92: the abstract, cost that adapts to hardware
- [crypt(5), libxcrypt](https://manpages.debian.org/bookworm/libcrypt-dev/crypt.5.en.html): the `$y$` (yescrypt) and `$6$` (sha512crypt) hash prefixes
- [RFC 6238, TOTP: Time-Based One-Time Password Algorithm](https://www.rfc-editor.org/rfc/rfc6238.html): a 30-second default time step, built on HOTP (RFC 4226)
- [CISA, Implementing Phishing-Resistant MFA (fact sheet, October 2022)](https://www.cisa.gov/sites/default/files/publications/fact-sheet-implementing-phishing-resistant-mfa-508c.pdf): FIDO/WebAuthn and PKI as phishing-resistant; push bombing; number matching
- [CISA, More than a Password](https://www.cisa.gov/MFA): multi-factor authentication for everyone
- [W3C, Web Authentication Level 1, Recommendation of 4 March 2019](https://www.w3.org/TR/2019/REC-webauthn-1-20190304/): the editors; §1, credentials scoped to a relying party; §13.6, credential loss and registering several credentials
- [W3C, Web Authentication Level 3](https://www.w3.org/TR/webauthn-3/): credentials scoped to a relying party
- [FIDO Alliance, Passkeys](https://fidoalliance.org/passkeys/): what a passkey is
- [Verizon, 2025 Data Breach Investigations Report](https://www.verizon.com/about/news/2025-data-breach-investigations-report): credential abuse 22% and exploitation 20% as initial access vectors
- [Verizon, 2026 Data Breach Investigations Report news release](https://www.verizon.com/about/news/breach-industry-wide-dbir-finds): vulnerability exploitation now the top entry point
