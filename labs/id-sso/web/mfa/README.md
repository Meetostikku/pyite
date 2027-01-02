# A second factor for everyone

## Introduction

**What a second factor is.** A password is something you know, and anything you know can be guessed or
tricked out of you. A second factor asks for proof of another kind as well, most often something you have,
such as a phone that makes one-time codes. `sso-primer` Part 8 sets out the kinds of proof in the words of
the National Institute of Standards and Technology (NIST) Special Publication (SP) 800-63B.

**The problem it solves.** Behind single sign-on, one password opens every app, so one stolen password
opens them all. The other side of the same design helps: the second factor is set once, at the identity
provider (IdP), and every app that signs people in through it gets the factor too, with no change in the
app.

**Where it came from: who wrote it, and why.** The counter-based code came first, in Request for Comments (RFC) 4226 of
December 2005, and the time-based one in RFC 6238 of May 2011; `sso-primer`, Part 8's fold "Going deeper: where one-time codes
and WebAuthn came from", tells who wrote them and why.

**Where this lab fits.** This is the fifth lab of the `sso-web` series, after `sso-web-directory`. Here
every person in the realm sets up an authenticator, and app1's admin pages ask for a code at every visit.
`sso-web-logout` comes next, and `sso-web-keycloak-ops` returns to guessed passwords with lockout.

## Before you start

- `sso-web-directory`: the step before this one. Keycloak, the office's identity provider (IdP), signs
  people in to app1 with OpenID Connect (OIDC), and reads erin and frank from the office directory. This
  lab starts with all of that in place, the rule that opens app1's admin pages to the group ops included.
- `sso-web-oidc-login`: the redirects of a sign-in, and how `pyite-sso-walk` on `ws1` prints them.

**Lab credentials** (lab-only test values): `alice` / `Alice-2026`, `bob` / `Bob-2026` (group ops),
`carol` / `Carol-2026`.

**On Windows.** The browser sign-ins work as on a Mac, through `vm\up.ps1`'s localhost relay, which is on by
default: this lab's pages always open at their `<lab>--<node>--<port>.localhost:8081` address, the one
Keycloak and the apps have on file. With the relay off (`-NoLocalhost`) those addresses don't reach the virtual machine (VM), so
do the sign-ins with `pyite-sso-walk` on `ws1`, which takes the same steps a browser takes and prints them.

## Scenario

Today a password is all anyone needs to get into every Harbor app, so one stolen password opens them
all. You make every person in the realm set up an authenticator that makes one-time codes, enrol alice
the way a phone app would, and read the rules Keycloak applies to a code. Then Harbor settles where the
code is worth its trouble: app1's admin pages ask for one at every visit, the rest of app1 takes the
password (step-up). Last, bob loses his phone, and the help desk resets his authenticator.

| Node | Role today |
|---|---|
| `idp` | Keycloak 26.8.4, realm `harbor`, at `10.50.0.10`; `kcadm.sh` there is signed in as the lab's administrator |
| `app1` | the intranet, at `10.50.0.21`; in Part 4 its admin pages ask Keycloak for a stronger sign-in |
| `ws1` | a staff workstation at `10.50.0.31`, with the scripted browser `pyite-sso-walk` |

## Concepts for this lab

### Two factors

**Multi-factor authentication (MFA)** asks for proof of two different kinds: something you know, such as
a password, and something you have, such as a phone. A stolen password alone is then not enough. Here the
thing you have is an authenticator app holding a secret it shares with Keycloak.

### One-time passwords from a counter: HOTP

A **one-time password (OTP)** is a short code that works once. The HMAC-based One-Time Password
(HOTP, Request for Comments (RFC) 4226) makes it from two things: a shared secret $K$, at least 128
bits, and a counter $C$. It computes a Hash-based Message Authentication Code (HMAC) with the Secure Hash
Algorithm 1 (SHA-1) over the counter, keyed with the secret, then cuts the 20-byte result down to a
number (RFC 4226 §5.3, "dynamic truncation"):

$$\mathrm{HOTP}(K, C) = \mathrm{Truncate}(\mathrm{HMAC\text{-}SHA\text{-}1}(K, C)) \bmod 10^{d}$$

$d$ is the number of digits: at least 6, says RFC 4226. Without the secret, nobody can work out the next
code from the last one. The algorithm was meant to be open and freely available, so that consumer devices
could build it in (see the Introduction).

A 6-digit code can be guessed, and the RFC says so: cutting the HMAC down to a short number makes brute
force possible, so the server should throttle failed attempts, for example with delays that grow after each failure.

For a counter that drifts, because the device counts every press but the server only every success, the
server checks a small look-ahead window of the next few values (§7.3, §7.4).

### Codes from the clock: TOTP

A counter needs both sides to count the same presses. The Time-based One-Time Password (TOTP, RFC 6238)
uses the clock instead: the counter is the number of time steps since 1970.

$$T = \left\lfloor \frac{\text{now} - T_0}{X} \right\rfloor$$

$T_0$ is 0 (the Unix epoch) and $X$, the time step, is 30 seconds by default (RFC 6238 §4). The phone and
Keycloak each compute HOTP with $C = T$, and the codes agree as long as their clocks do. RFC 6238 §5.2
adds two rules for the server: accept at most about one step of delay, and never accept a code a second
time once it has been used.

RFC 6238 gives the reason for moving to the clock: time-based codes are short-lived, which it calls desirable for enhanced
security.

Its 30 seconds is a balance between security and usability: a longer step leaves an
intercepted code usable for longer and makes the person wait longer for the next one ([RFC 6238, Abstract and
§5.2](https://www.rfc-editor.org/rfc/rfc6238.html#section-5.2)).

Keycloak's guide puts the same choice in operational terms. TOTP is more secure, because a code is valid
only for a short window, while an HOTP code stays valid for an indeterminate time; HOTP is friendlier,
with no time limit to type the code. HOTP also needs a database update at every successful sign-in,
which the guide calls a performance drain under heavy load.

TOTP doesn't remember the codes it has accepted, so the guide
lists reuse inside the valid interval as its drawback; the same guide's reusable code setting says codes can't
be reused by default, and an administrator must explicitly allow it ([Keycloak Server
Administration Guide, OTP policies](https://www.keycloak.org/docs/latest/server_admin/index.html)).

### Required actions and the browser flow

A **required action** is something Keycloak makes a person do right after their password is accepted
and before they reach the app. **Configure OTP** is the one that makes them set up an authenticator
(Keycloak Server Administration Guide). Set as a **default action**, it is given to every new user; an
existing user gets it in their own `requiredActions` list.

Keycloak's **browser flow**, the steps of a browser sign-in, already holds a sub-flow named **Browser -
Conditional 2FA**. Its condition, **Condition - user configured**, makes it run only for someone who has
an authenticator. That is why, once alice has one, she is asked for a code with nothing else changed.

### What a code doesn't stop

A code typed into a page works on whatever page it is typed into. A fake sign-in page can ask for the
password and the code, and use both at the real Keycloak within the 30 seconds. National Institute of
Standards and Technology (NIST) Special Publication (SP) 800-63B says it directly: OTP authentication is
not phishing-resistant, because typing a code doesn't bind it to the session it is meant for.

**WebAuthn**
(the World Wide Web Consortium (W3C) Web Authentication standard) is: the browser tells the authenticator which site is asking, and
the authenticator signs only for the site it registered with, so a fake site gets nothing it can use
(SP 800-63B, "verifier name binding"). WebAuthn isn't a task in this lab.

## Part 1 — Everyone must set up an authenticator

### The idea

There are two ways to make a second factor compulsory. One is to change the browser flow itself, so that
its one-time-code step no longer depends on its condition. The other leaves the flow alone and changes the
people: the required action Configure OTP, on by default for new users and set on each existing user who
has no authenticator. This lab takes the second way, because it shows, user by user, who still owes a
setup (`requiredActions`), and because Part 4 builds a flow of its own.

```show
title: "carol signs in after Task 1"
text: "Step through a sign-in that stops at the authenticator setup page."
simplifies: "The redirects from app1 to Keycloak are folded into the first step; sso-web-oidc-login has them."
scene:
  type: ladder
  from: "sso-web-mfa: pyite-sso-walk as carol on ws1; kcadm.sh on idp"
  parties: [{ws1: "ws1 (browser)"}, {idp: "idp (Keycloak)"}, {app1: "app1"}]
simulate:
  - caption: "carol opens app1, is sent to Keycloak's sign-in form and types her password."
    send: [{from: ws1, to: idp, label: "POST sign-in: carol + password"}]
  - caption: "The password is right. carol's requiredActions list holds CONFIGURE_TOTP, so Keycloak doesn't send her back to app1 yet."
    mark: {idp: "required: CONFIGURE_TOTP"}
  - caption: "It answers with the setup page instead: a Quick Response (QR) code with a new secret, and a field for the first code."
    send: [{from: idp, to: ws1, label: "200 authenticator setup page"}]
    mark: {ws1: "set up first"}
  - caption: "Outcome: nobody reaches app1 on a password alone. app1 itself didn't change at all."
```

**Predict.** dave has never signed in since Task 1, and a new user added tomorrow hasn't either. Which of
the two settings below reaches each of them?

**Task 1.** On `idp`, turn on Configure OTP as a default action, and give it to every user who has no
authenticator yet:

```bash on:idp
kcadm.sh update authentication/required-actions/CONFIGURE_TOTP -r harbor -s enabled=true -s defaultAction=true
for id in $(kcadm.sh get users -r harbor --fields id --format csv --noquotes); do
  kcadm.sh get "users/$id/credentials" -r harbor 2>/dev/null | grep -q '"type" : "otp"' && continue
  kcadm.sh update "users/$id" -r harbor -s 'requiredActions=["CONFIGURE_TOTP"]'
done
```

- `kcadm.sh` is Keycloak's admin command line, already signed in. `-r harbor` works in the realm
  `harbor`; `-s key=value` sets one field.
- `authentication/required-actions/CONFIGURE_TOTP` is the required action itself: `enabled=true` makes it
  usable, `defaultAction=true` gives it to every user created from now on.
- The loop lists every user's id (`--fields id --format csv --noquotes` prints bare ids), skips anyone who
  already has an `otp` credential, and sets `requiredActions` on the rest.

Then sign carol in from `ws1`:

```bash on:ws1
pyite-sso-walk --user carol --password Carol-2026 http://sso-web--app1--80.localhost:8081/whoami
```

### What happened

The walk stops at Keycloak's setup page with the line `asks you to set up a one-time-code authenticator`:
it has no authenticator to give. The required action, as Keycloak stores it
(`kcadm.sh get authentication/required-actions/CONFIGURE_TOTP -r harbor`):

```text
{
  "alias" : "CONFIGURE_TOTP",
  "name" : "Configure OTP",
  "providerId" : "CONFIGURE_TOTP",
  "enabled" : true,
  "defaultAction" : true,
  "priority" : 54,
  "config" : { }
}
```

Everyone without an authenticator, carol, erin and frank included, now meets the setup page at their next
sign-in. Later steps in this series sign alice in with her code.

```quiz
question: "After Task 1, a new user is created in the realm. What happens at their first sign-in?"
choices:
  - text: "They get the setup page, because Configure OTP is a default action"
    correct: true
    why: "A default action is given to every user created after it is turned on."
  - text: "They get in with the password, because the loop ran before they existed"
    why: "The loop covered existing users; defaultAction covers new ones."
  - text: "They are asked for a code, though they have no authenticator"
    why: "Conditional 2FA asks only people who have an authenticator; a new user first sets one up."
```

## Part 2 — Enrolling alice

### The idea

Enrolling means both sides end up holding the same secret. Keycloak's setup page shows it as a Quick Response (QR) code;
an authenticator app scans it, keeps the secret, and shows the code for the current 30 seconds. You type
that code back to prove the phone has the secret, and Keycloak stores the credential. `pyite-sso-walk`
does what the app does: with `--totp-file` it keeps the setup page's secret in a file, works out the code,
and next time answers the code form from that file.

```show
title: "An enrolment, then the next sign-in"
text: "Step through carol's enrolment and her next sign-in, from a test run of this lab."
simplifies: "The redirects are left out; only the pages the walk filled in are drawn."
scene:
  type: ladder
  from: "sso-web-mfa: pyite-sso-walk --totp-file as carol on ws1, two runs"
  parties: [{ws1: "ws1 (walk + file)"}, {idp: "idp (Keycloak)"}]
simulate:
  - caption: "After her password, Keycloak shows the setup page. The walk keeps its secret in the file and computes the code for this 30-second step."
    send: [{from: idp, to: ws1, label: "setup page with the secret"}, {from: ws1, to: idp, label: "first code 507347"}]
    mark: {idp: "carol: otp stored"}
  - caption: "A new sign-in a few seconds later, in the same 30-second step. Its code is already used, so the walk waits 13 s for the next one."
    send: [{from: idp, to: ws1, label: "the code form"}]
    mark: {ws1: "waiting 13 s"}
  - caption: "In the next step the code is new, and Keycloak takes it."
    send: [{from: ws1, to: idp, label: "code 895183"}, {from: idp, to: ws1, label: "302 back to app1"}]
    mark: {ws1: "signed in"}
  - caption: "Outcome: each code was used once. A code that had just worked would have been refused a second time."
```

**Predict.** Right after enrolling, alice signs in again within the same 30 seconds. Her phone still
shows the code she just used. Should Keycloak take it?

**Task 2.** On `ws1`, enrol alice, then sign her in again with her code:

```bash on:ws1
pyite-sso-walk --user alice --password Alice-2026 --totp-file /root/alice.totp http://sso-web--app1--80.localhost:8081/whoami
cat /root/alice.totp
pyite-sso-walk --user alice --password Alice-2026 --totp-file /root/alice.totp http://sso-web--app1--80.localhost:8081/whoami
```

- `--totp-file /root/alice.totp`: on a setup page, write the secret there; on a code form, read it from
  there. Keep the file: later steps sign alice in with it.
- The file holds two words: the secret in base32, the alphabet authenticator apps use, and the last time
  step a code was sent for.

### What happened

In the test run, carol's enrolment and next sign-in printed these `page:` lines and the file in between:

```text
   page: the sign-in form; filling it in as carol
   page: authenticator setup; secret kept in /root/x.totp, first code 507347
final: 200 at http://sso-web--app1--80.localhost:8081/whoami: user: carol …
G5VVGYSH… 59936468
   page: the sign-in form; filling it in as carol
   (this window's code was used already: waiting 13 s for the next one)
   page: asks for a one-time code; sending 895183
final: 200 at http://sso-web--app1--80.localhost:8081/whoami: user: carol …
```

59936468 is the time step $T$: seconds since 1970 divided by 30. Without the file, the walk can't
answer; this is alice's walk once she has an authenticator:

```text
   page: the sign-in form; filling it in as alice
   page: asks for a one-time code (give --totp with the secret)
```

The Conditional 2FA step asked her, now that she has an authenticator, as Concepts said.

**Explore in the Runs tab.** After Task 2, each run signs in carol, without an authenticator, and alice,
with hers. Run once with the lever **carol must set up an authenticator** on **Required**, and pin it.
Switch to **Not required** and run again.

In a test run of this lab, carol got the setup page with the
lever on and went straight in with it off, and alice was asked for a code both times. The required
action decides who must enrol; Conditional 2FA asks everyone who has enrolled.

```quiz
question: "With the lever on Not required, carol signs in with her password alone. Why is alice still asked for a code?"
choices:
  - text: "Conditional 2FA runs for anyone who has an authenticator, and alice has one"
    correct: true
    why: "Its condition checks whether the user has the credential set up, not the required action."
  - text: "The lever changed alice too"
    why: "It sets requiredActions on carol only."
  - text: "Her code from Task 2 is still valid"
    why: "Each code works once, in its own 30-second step; the walk computes a fresh one."
```

## Part 3 — The rules for a code

### The idea

Phone and server agree only if they use the same rules: the HMAC's hash, how many digits, how long a
step is. Keycloak keeps those as the realm's **OTP policy**.

The policy also holds how many steps either side of now Keycloak
tries (the look-ahead window), and whether a code may be used twice.

```show
title: "The realm's OTP policy"
text: "Step through the policy fields and what each means for a code."
simplifies: "Only the policy fields are shown; the realm has many others."
scene:
  type: terminal
  host: "root@idp"
  prompt: "#"
  from: "sso-web-mfa, Keycloak 26.8.4: kcadm.sh get realms/harbor on idp"
simulate:
  - caption: "The kind of code and its hash: time-based, HMAC with SHA-1, the default of RFC 6238's reference code."
    run:
      cmd: "kcadm.sh get realms/harbor --fields otpPolicyType,otpPolicyAlgorithm,…,otpPolicyCodeReusable"
      out: |
        {
          "otpPolicyType" : "totp",
          "otpPolicyAlgorithm" : "HmacSHA1",
          "otpPolicyDigits" : 6,
          "otpPolicyLookAheadWindow" : 1,
          "otpPolicyPeriod" : 30,
          "otpPolicyCodeReusable" : false
        }
      hl: {"\"totp\"": info, "HmacSHA1": info}
  - caption: "The look-ahead window: Keycloak also tries one step either side of now, for a slow typist or a clock a little off (Keycloak guide, look around window); RFC 6238 §5.2 recommends at most one step of delay."
    run:
      hl: {"\"otpPolicyLookAheadWindow\" : 1": ok}
  - caption: "A code is never taken twice. This is why the walk waited for the next step in Part 2."
    run:
      hl: {"\"otpPolicyCodeReusable\" : false": ok}
  - caption: "Outcome: these rules plus the shared secret decide every code."
```

**Predict.** A code that worked a minute ago is typed again. Which policy field makes Keycloak refuse it?

On `idp`, read the realm's OTP policy:

```bash on:idp
kcadm.sh get realms/harbor --fields otpPolicyType,otpPolicyAlgorithm,otpPolicyDigits,otpPolicyLookAheadWindow,otpPolicyPeriod,otpPolicyCodeReusable
```

- `get realms/harbor` reads the realm's settings; `--fields` keeps only the ones named.

### What happened

The fields came back as on the card. The period is the $X$ of RFC 6238 and the digits the $d$ of RFC
4226: both sides compute HMAC-SHA-1 over the step number and keep that many digits. Keycloak also offers
SHA-256 and SHA-512 as the hash, which RFC 6238 allows too; the authenticator app must use the same one.

```quiz
question: "alice's phone clock is 20 seconds slow. Does her code still work?"
choices:
  - text: "Usually yes: Keycloak also tries the steps next to now (look-ahead window 1)"
    correct: true
    why: "A step is 30 s, and one step either side is accepted, so a small clock error is absorbed."
  - text: "Never: TOTP needs the clocks exactly equal"
    why: "RFC 6238 §5.2 recommends allowing about one step of delay, and the policy does."
  - text: "Yes, any code from the last hour works"
    why: "Only about one step around now is tried, and each code only once."
```

## Part 4 — A code only where it is needed: step-up

### The idea

A code at every sign-in is heavy for reading the intranet; the admin pages are another matter. **Step-up** asks for more only where it is needed: a person signs in
with a password, and when they open the admin pages the app asks the identity provider for a stronger
sign-in, which then asks for the code.

OpenID Connect has the words for it. The app asks for an **authentication context class reference** (ACR) with
the `acr_values` request parameter, and the ID token says what was reached in its `acr` claim (OpenID Connect
Core §2, §3.1.2.1). The values are agreed between the two sides.

Keycloak maps each to a number, a **level
of authentication** (LoA), with the realm's ACR to LoA mapping, and its browser flow can branch on the
level with **Condition - Level of Authentication**. Each level also has a **max age**: how long, in
seconds, it stays valid for later sign-ins.

Max age 0 makes the level "valid just for the current
authentication", so it is asked again each time it is requested (Keycloak Server Administration Guide,
"Creating a browser login flow with step-up mechanism"; this Part builds that guide's example).

| `acr` | Level | Asks | Max age |
|---|---|---|---|
| `silver` | 1 | the password | 36,000 s (10 hours) |
| `gold` | 2 | a one-time code | 0: at every request for gold |

`mod_auth_openidc` does the app's half: `OIDCPathAuthRequestParams` adds `acr_values=gold` to the sign-ins
that start at `/admin`, and `OIDCUnAutzAction auth` turns a failed `Require claim acr:gold` into a new
sign-in rather than a 401. The module's documentation says this step-up works only with a single `Require`
or a `<RequireAll>` (auth_openidc.conf).

For a person whose session is at level 1, it answers `/admin/`
with a page that sends the browser on to Keycloak with a `meta refresh` (the module's `authz.c`, "Stepup
Authentication"). A browser follows it; `pyite-sso-walk` doesn't, so the walks below start each sign-in
at the page they want.

```show
title: "bob opens the intranet, then the admin pages"
text: "Step through two sign-ins of bob: one for /whoami, one for /admin/."
simplifies: "The redirects between app1 and Keycloak are folded into one arrow each; sso-web-oidc-login has them."
scene:
  type: ladder
  from: "sso-web-mfa: pyite-sso-walk as bob on ws1, the browser-loa flow on idp, app1's /admin"
  parties: [{ws1: "ws1 (bob)"}, {app1: "app1"}, {idp: "idp (Keycloak)"}]
simulate:
  - caption: "bob opens /whoami. app1 asks Keycloak for a sign-in with no acr_values, so the flow runs level 1 only: the password."
    send: [{from: ws1, to: app1, label: "GET /whoami"}, {from: app1, to: idp, label: "authorize (no acr_values)"},
           {from: idp, to: ws1, label: "sign-in form: password only"}]
  - caption: "The ID token says acr silver. /whoami needs no more."
    send: [{from: idp, to: app1, label: "ID token: acr silver"}, {from: app1, to: ws1, label: "200 user: bob, acr=silver", color: "#2b8a3e"}]
  - caption: "bob opens /admin/. Its sign-in carries acr_values=gold, so the flow runs level 1 and then level 2: the code form."
    send: [{from: ws1, to: app1, label: "GET /admin/"}, {from: app1, to: idp, label: "authorize, acr_values=gold"},
           {from: idp, to: ws1, label: "password, then one-time code"}]
    mark: {idp: {text: "level 2", tone: info}}
  - caption: "The ID token says acr gold, and Require claim acr:gold lets bob in."
    send: [{from: idp, to: app1, label: "ID token: acr gold"}, {from: app1, to: ws1, label: "200 app1 admin pages", color: "#2b8a3e"}]
  - caption: "Outcome: the code is asked where it protects something, and the token says how bob signed in, for app1 to check."
```

**Predict.** bob has a gold session and comes back to `/admin/` the next morning, in a new sign-in. Does
Keycloak ask for a code again? Which setting decides?

**Task 3.** On `idp`, build the step-up flow: the cookie or the forms, and in the forms one sub-flow per
level, each behind its condition. Then set the requirements, the two conditions, the realm's mapping, and
make it the realm's browser flow:

```bash on:idp
K=kcadm.sh
$K create authentication/flows -r harbor -s alias=browser-loa -s providerId=basic-flow -s topLevel=true -s builtIn=false \
  -s 'description=Step-up: level 1 password, level 2 one-time code'
$K create authentication/flows/browser-loa/executions/execution -r harbor -s provider=auth-cookie
$K create authentication/flows/browser-loa/executions/flow -r harbor -s alias=loa-forms -s type=basic-flow -s provider=registration-page-form
$K create authentication/flows/loa-forms/executions/flow -r harbor -s alias=loa-level-1 -s type=basic-flow -s provider=registration-page-form
$K create authentication/flows/loa-forms/executions/flow -r harbor -s alias=loa-level-2 -s type=basic-flow -s provider=registration-page-form
$K create authentication/flows/loa-level-1/executions/execution -r harbor -s provider=conditional-level-of-authentication
$K create authentication/flows/loa-level-1/executions/execution -r harbor -s provider=auth-username-password-form
$K create authentication/flows/loa-level-2/executions/execution -r harbor -s provider=conditional-level-of-authentication
$K create authentication/flows/loa-level-2/executions/execution -r harbor -s provider=auth-otp-form
```

- `create authentication/flows` makes the top-level flow; `executions/execution` adds a step
  (`provider` is the step's type), `executions/flow` a sub-flow. `provider=registration-page-form` is
  what the admin console sends for a plain sub-flow.
- `auth-cookie` lets an existing session through; `conditional-level-of-authentication` is the condition,
  `auth-username-password-form` and `auth-otp-form` the two forms.

```bash on:idp
K=kcadm.sh
$K get authentication/flows/browser-loa/executions -r harbor --fields id,displayName,providerId --format csv --noquotes </dev/null |
while IFS=, read -r id name prov; do
  case "$name|$prov" in Cookie*|*auth-cookie) r=ALTERNATIVE;; loa-forms*) r=ALTERNATIVE;; loa-level-*) r=CONDITIONAL;; *) r=REQUIRED;; esac
  $K update authentication/flows/browser-loa/executions -r harbor -b "{\"id\":\"$id\",\"requirement\":\"$r\"}" </dev/null
done
i=0
for id in $($K get authentication/flows/browser-loa/executions -r harbor --fields id,providerId --format csv --noquotes </dev/null | grep conditional-level | cut -d, -f1); do
  i=$((i+1)); [ $i = 1 ] && age=36000 || age=0
  $K create "authentication/executions/$id/config" -r harbor -s alias=loa-$i -s "config.\"loa-condition-level\"=$i" -s "config.\"loa-max-age\"=$age" </dev/null
done
$K update realms/harbor -s browserFlow=browser-loa -s 'attributes."acr.loa.map"="{\"silver\":1,\"gold\":2}"'
$K get authentication/flows/browser-loa/executions -r harbor --fields displayName,requirement,level --format csv --noquotes
```

- The loop reads each step and sets its requirement: the cookie and the forms are **alternatives** (one
  is enough), each level is **conditional** (it runs only if its condition holds), and what is inside a
  level is **required**.
- The second loop configures the two conditions, in flow order: level 1 with max age 36,000 s, level 2
  with max age 0. `</dev/null` keeps `kcadm.sh` off the loop's input, which `read` is using.
- `acr.loa.map` is the realm's ACR to LoA mapping; `browserFlow` is the flow every browser sign-in runs.

On `app1`, make `/admin` ask for gold and step up when the session has less. The `sed` turns the single
`Require claim groups:ops` of `sso-web-directory` into the block below; then restart Apache:

```bash on:app1
sed -i 's#^    Require claim groups:ops#    OIDCPathAuthRequestParams acr_values=gold\n    OIDCUnAutzAction auth\n    <RequireAll>\n      Require claim groups:ops\n      Require claim acr:gold\n    </RequireAll>#' /etc/apache2/sites-available/app1.conf
sed -n '/Location \/admin/,/\/Location/p' /etc/apache2/sites-available/app1.conf
systemctl restart apache2
```

On `ws1`, sign bob in to `/whoami`, then, in a new sign-in, to `/admin/`. The first walk enrols his
authenticator, since Configure OTP is due for him since Task 1, and keeps the secret in `/root/bob.totp`:

```bash on:ws1
pyite-sso-walk --user bob --password Bob-2026 --totp-file /root/bob.totp --show http://sso-web--app1--80.localhost:8081/whoami | grep -E 'page:|^final|^OIDC_CLAIM_acr' | cut -c1-110
rm -f /root/b.json
pyite-sso-walk --user bob --password Bob-2026 --totp-file /root/bob.totp --jar /root/b.json http://sso-web--app1--80.localhost:8081/admin/ | grep -E 'page:|^final' | cut -c1-110
pyite-sso-walk --jar /root/b.json --show http://sso-web--app1--80.localhost:8081/whoami | grep '^OIDC_CLAIM_acr'
```

- `--jar /root/b.json` keeps the second walk's cookies, so the third reads the session the `/admin/`
  sign-in made.

### What happened

In a capture run, the flow, then the three walks (long lines cut with …). bob's authenticator had been
enrolled already in that run, so his first walk shows no setup page:

```text
Cookie,ALTERNATIVE,0
loa-forms,ALTERNATIVE,0
loa-level-1,CONDITIONAL,1
Condition - Level of Authentication,REQUIRED,2
Username Password Form,REQUIRED,2
loa-level-2,CONDITIONAL,1
Condition - Level of Authentication,REQUIRED,2
OTP Form,REQUIRED,2

   page: the sign-in form; filling it in as bob
final: 200 at http://sso-web--app1--80.localhost:8081/whoami: user: bob OIDC_CLAIM_acr=silver …
OIDC_CLAIM_acr=silver

   page: the sign-in form; filling it in as bob
   page: asks for a one-time code; sending 863888
final: 200 at http://sso-web--app1--80.localhost:8081/admin/: app1 admin pages
OIDC_CLAIM_acr=gold
```

<details class="deeper"><summary>Reading the capture, line by line</summary>

`/whoami` asks for nothing in particular, so Keycloak ran level 1 only: the password, and an ID token
with `acr` silver. `/admin/` sends `acr_values=gold`, so Keycloak ran level 2 as well and asked for a
code: the same person, one more factor, and `acr` gold. `app1`'s `Require claim acr:gold` let that session
in.

Another request to `/admin/` with the same cookies went straight in: `app1` keeps its own session, and
goes back to Keycloak only when the session it has doesn't meet a `Require` line.

</details>

```quiz
question: "Keycloak issued bob an ID token with acr gold. What makes app1 refuse /admin/ to a token with acr silver?"
choices:
  - text: "app1's own Require claim acr:gold: asking for gold is not enough, the app must check what it got"
    correct: true
    why: "acr_values is a request (OpenID Connect Core §3.1.2.1); only the acr claim in the ID token says what happened, and app1 checks it."
  - text: "Keycloak refuses to issue silver tokens to app1"
    why: "Keycloak issues silver for every sign-in that didn't ask for gold, as /whoami showed."
  - text: "The group ops"
    why: "bob is in ops either way; the group and the acr are checked separately."
```

## Part 5 — A lost phone

### The idea

The secret on bob's phone is his second factor (Part 2). If the phone is lost, whoever finds it has that
factor, and bob has none. The help desk removes the old authenticator in Keycloak, so its codes stop
working, and makes bob set up a new one at his next sign-in, with the same required action as Part 1.
Before that, the help desk must be sure it is really bob asking: the reset is a way in for anyone who
can talk the help desk into it.

<details class="deeper"><summary>Going deeper: what NIST asks of a recovery</summary>

NIST SP 800-63B §4.2 lists the ways a recovery may confirm the person (saved or issued recovery codes,
recovery contacts, identity proofing again), and requires that every recovery send a notification to the
person, so that a false one is noticed.

</details>

```show
title: "bob's authenticator, before and after the reset"
text: "Step through the reset and the two codes tried after it."
simplifies: "Each sign-in is one row; the walks under What happened have the pages."
scene:
  type: table
  from: "sso-web-mfa: kcadm.sh on idp, pyite-sso-walk as bob on ws1 to /admin/"
tables:
  "bob's credentials and codes":
    columns: [step, Keycloak holds, result]
    rows: []
simulate:
  - caption: "Before: Keycloak holds bob's password and one otp credential, the secret on his lost phone."
    tables: {"bob's credentials and codes": {set: [["before", "password, otp", "codes from the phone work"]]}}
  - caption: "The help desk deletes the otp credential and sets Configure OTP on bob."
    tables: {"bob's credentials and codes": {set: [["reset", "password; CONFIGURE_TOTP due", "next sign-in: setup page"]]}}
    mark: {"bob's credentials and codes": {reset: info}}
  - caption: "bob enrols a new phone. A code from the lost one is refused; one from the new one opens /admin/."
    tables: {"bob's credentials and codes": {set: [["after", "password, a new otp", "old: refused; new: admin pages"]]}}
    mark: {"bob's credentials and codes": {after: ok}}
  - caption: "Outcome: the lost secret is worth nothing, and bob never went without a second factor longer than the reset took."
```

**Predict.** The help desk only sets Configure OTP on bob, and forgets to delete the old credential. Do the
lost phone's codes still work?

**Task 4.** On `idp`, list bob's credentials, delete the `otp` one, and set Configure OTP on him:

```bash on:idp
id=$(kcadm.sh get users -r harbor -q username=bob -q exact=true --fields id --format csv --noquotes)
kcadm.sh get "users/$id/credentials" -r harbor --fields id,type,userLabel
cid=$(kcadm.sh get "users/$id/credentials" -r harbor --fields id,type --format csv --noquotes | grep ',otp$' | cut -d, -f1)
kcadm.sh delete "users/$id/credentials/$cid" -r harbor
kcadm.sh update "users/$id" -r harbor -s 'requiredActions=["CONFIGURE_TOTP"]'
```

- `get users/<id>/credentials` lists what Keycloak holds for bob, without the secrets; `delete` removes
  one by its id.

On `ws1`, play bob: keep the lost phone's secret aside, as the finder would have it, enrol a new phone, and
try both:

```bash on:ws1
mv /root/bob.totp /root/bob-lost.totp
pyite-sso-walk --user bob --password Bob-2026 --totp-file /root/bob.totp http://sso-web--app1--80.localhost:8081/admin/ | grep -E 'page:|^final' | cut -c1-110
pyite-sso-walk --user bob --password Bob-2026 --totp-file /root/bob-lost.totp http://sso-web--app1--80.localhost:8081/admin/ | grep -E 'page:|^final' | cut -c1-110
```

### What happened

In a capture run, bob's credentials before the reset, then the new phone and the lost one:

```text
[ {
  "id" : "3c121e4e-aea2-4b6e-8770-5507680f8750",
  "type" : "password"
}, {
  "id" : "a5de1448-9798-48a1-9025-d232edc6480e",
  "type" : "otp",
  "userLabel" : "pyite-sso-walk"
} ]

   page: the sign-in form; filling it in as bob
   page: authenticator setup; secret kept in /root/bob.totp, first code 892433
final: 200 at http://sso-web--app1--80.localhost:8081/admin/: app1 admin pages

   page: the sign-in form; filling it in as bob
   page: asks for a one-time code; sending 277769
   page: the one-time code form again: refused (Invalid authenticator code.)
final: 200 at http://sso-web--idp--8080.localhost:8081/realms/harbor/login-actions/authenticate?session_code=O…
```

<details class="deeper"><summary>Reading the capture, line by line</summary>

Keycloak held one `otp` credential, labeled with the app that enrolled it. With it deleted and Configure
OTP due, bob's next sign-in went to the setup page, enrolled a new secret and reached the admin pages. The
lost phone's code, right for its secret and its time window, was refused: Keycloak no longer holds that
secret, so no code from it can match. The walk's `final:` is the code form's own page; the `refused` line
is the result.

</details>

```quiz
question: "Someone calls the help desk as bob and asks for a reset. What should happen before it?"
choices:
  - text: "Confirm it is bob in a way the caller can't fake from what's public, such as a call back to a contact on file, and tell bob afterwards"
    correct: true
    why: "A reset hands over a factor; NIST SP 800-63B §4.2 names the recovery methods and requires a notification after every recovery."
  - text: "Nothing: the password is still needed after the reset"
    why: "Passwords leak far more often than phones; the code is there for that case."
  - text: "Delete bob's user and make a new one"
    why: "That loses his groups and history, and it doesn't settle who called."
```

## Summary

- You made everyone in the realm set up an authenticator, with a default action for new users and a required action on each existing one.
- Enrolling puts the same secret on both sides; the first code typed back proves that the phone has it.
- A time-based code is computed from the shared secret and the number of 30-second steps since 1970, so phone and server must agree on the clock and on the code rules.
- Keycloak refuses a code that was used once already, even inside its 30 seconds.
- With step-up, app1 asks for a stronger sign-in only on its admin pages, and it must check in the ID token that it got one.
- Resetting a lost authenticator means deleting the old credential and requiring a new one; until the old one is gone, its codes still work.
- The help desk must be sure who is asking before a reset, because the reset is a way around the second factor.
- A one-time code can be phished, because it works on whatever page it is typed into; WebAuthn signs only for the site it registered with.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Multi-factor authentication (MFA) | proof of two different kinds, such as a password and a phone | Two factors |
| HMAC-based One-Time Password (HOTP) | a code made from a shared secret and a counter | One-time passwords from a counter: HOTP |
| Time-based One-Time Password (TOTP) | the same code with the clock as the counter, one step every 30 seconds | Codes from the clock: TOTP |
| Required action | something Keycloak makes a person do after the password and before the app | Required actions and the browser flow |
| Default action | a required action given to every new user | Required actions and the browser flow |
| Browser flow | the steps of a browser sign-in in Keycloak | Required actions and the browser flow |
| OTP policy | the realm's rules for a code: hash, digits, step length, look-ahead window and reuse | Part 3 — The rules for a code |
| Step-up | asking for a stronger sign-in only where it is needed | Part 4 — A code only where it is needed: step-up |
| Level of authentication (LoA) | the number Keycloak maps each requested class of sign-in to | Part 4 — A code only where it is needed: step-up |
| Max age | how long, in seconds, a level stays valid for later sign-ins | Part 4 — A code only where it is needed: step-up |

## Verify

```console
labctl check sso-web-mfa
```

## Security lens

- **Phishing.** A fake page can relay a password and a code within the step (SP 800-63B). WebAuthn binds
  the sign-in to the real site's name; consider it for administrators first.
- **The secret is the factor.** Anyone with the setup page's secret, or `/root/alice.totp`, makes alice's
  codes. `kcadm.sh get users/<id>/credentials -r harbor` lists a person's credentials: an `otp` one means
  they have enrolled. Keep secret files like this one off shared machines.
- **Step-up is a choice of where.** After Part 4, `/whoami` and `app2` take a password alone; only gold
  pages ask for a code. Pick the gold pages from what an attacker would want, and check `acr` in each.
- **People without a factor.** A user with no authenticator and no required action signs in on a password
  alone, as carol did with the lever off. The loop in Task 1 is how to find and close those gaps.
- **Replay.** Leave `otpPolicyCodeReusable` at `false`, so a code seen over someone's shoulder is already
  used up.

## Further consideration

1. Step-up asks for the code only on app1's admin pages. Which of Harbor's other pages would you put at
   gold, and what would WebAuthn as level 3 change?
2. The trials broke every sign-in by making Conditional 2FA Required. Why is a required action safer to
   roll out to a realm that is already in use?

## Reference

- [Keycloak Server Administration Guide](https://www.keycloak.org/docs/latest/server_admin/index.html):
  "Creating a browser login flow with step-up mechanism", ACR to LoA mapping, max age (Part 4); user
  credentials (Part 5)
- [OpenID Connect Core 1.0](https://openid.net/specs/openid-connect-core-1_0.html): §2 the `acr` claim,
  §3.1.2.1 `acr_values` (Part 4)
- [mod_auth_openidc auth_openidc.conf](https://github.com/OpenIDC/mod_auth_openidc/blob/master/auth_openidc.conf):
  `OIDCPathAuthRequestParams`, `OIDCUnAutzAction auth` (Part 4)

- [RFC 4226: HOTP](https://www.rfc-editor.org/rfc/rfc4226.html): §4 R6 the secret's length, §5.2 the
  algorithm, §5.3 dynamic truncation and at least 6 digits, December 2005 (Introduction), §7.3 throttling, §7.4 the look-ahead window
- [RFC 6238: TOTP](https://www.rfc-editor.org/rfc/rfc6238.html): §4 the time step $X$ = 30 s and $T_0$, §5.2
  one step of delay and no second use of a code, Appendix A HMAC-SHA-1 by default; May 2011 (Introduction), Abstract short-lived codes, §5.2 the 30-second step as a balance
- [Keycloak Server Administration Guide](https://www.keycloak.org/docs/latest/server_admin/index.html):
  required actions (Configure OTP, Set as default action), the browser flow's conditional 2FA sub-flow and
  Condition - user configured, OTP policies (look around window, reusable code, hash algorithms); TOTP
  against HOTP (security, usability, a database update per sign-in, reuse inside the window)
- [NIST SP 800-63B](https://pages.nist.gov/800-63-4/sp800-63b.html): §4.2 account recovery (Part 5), §3.1.4–3.1.5 OTP is not
  phishing-resistant, §3.2.5 phishing resistance and verifier name binding (WebAuthn)
- [W3C Web Authentication (WebAuthn)](https://www.w3.org/TR/webauthn-2/): public-key credentials scoped to a
  relying party's domain
