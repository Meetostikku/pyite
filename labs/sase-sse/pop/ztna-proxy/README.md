# Zero trust access through an identity-aware proxy: Pomerium

## Introduction

**The problem.** A broker overlay needs software on the user's device, and nobody will install it on a device
the company doesn't manage: a partner's laptop, or an employee's home computer. The second shape of zero trust
network access (ZTNA), an **identity-aware proxy**, needs only a browser. It stands in front of a web
application, signs each user in at the company's identity provider, and decides each request.

**Where it came from.** The proxy shape comes from Google's BeyondCorp, which moved corporate applications out
from behind the company perimeter and onto the Internet ([Ward and Beyer, 2014](https://research.google/pubs/beyondcorp-a-new-approach-to-enterprise-security/));
`sse-reading-ztna` tells that story. Pomerium, the proxy in this lab, describes itself as built around
BeyondCorp's principles.

**Where this lab fits.** This is the last of the nine `sse-pop` labs. It starts where `sse-pop-ztna` ended and
uses the same overlay to reach the application, so the two shapes stack, as `sse-reading-ztna` describes. After
it, `sse-troubleshooting` puts the whole series to work.

## Before you start

- `sse-reading-ztna`, Shape 2: what an identity-aware proxy is, its four services, and what it takes from the
  identity provider. This lab builds that shape.
- `sse-pop-ztna`: the OpenZiti overlay, its connector `zconn` at head office and the service `hr-app`. This lab
  starts where it ended and uses the same overlay.
- How an OpenID Connect (OIDC) sign-in works, step by step, is the Identity area's subject (`sso-web-oidc-login`).
  This lab uses it and says only what the proxy relies on.

**Lab credentials** (lab-only test values, never real passwords): the identity provider's users `alice` /
`Alice-2026` (group `staff`), `bob` / `Bob-2026` (`ops`) and `dave` / `Dave-2026` (`contractors`); the proxy's client
secret at the identity provider, `Pomerium-Lab-Secret-2026`; the overlay's admin password `Lab-Ziti-2026`.

> **On Windows.** Browser sign-ins need a fixed page address that PYITE doesn't give Windows yet. Do each
> sign-in with `pyite-sso-walk` on `home`, which takes every step a browser takes and prints them. On a Mac or
> Linux, the browser works too.

## Scenario

In `sse-pop-ztna` alice reached the human resources (HR) application from her own laptop, through the overlay's tunneler. That
suits a managed laptop. But the HR application is also used by people whose devices the company doesn't manage: a
payroll partner's staff, and employees on a home computer. Nobody will install a tunneler on those. The security
provider offers the second shape of zero trust network access (ZTNA) for them: an **identity-aware proxy** at its
point of presence (PoP), here Pomerium on `pop1`, which a browser alone can use.

| Node | Role | Address |
|---|---|---|
| `idp` | the company's identity provider (IdP), Keycloak, at a cloud hosting provider: users, groups, sign-in | `198.51.100.18`, port 8081 |
| `pop1` | the PoP: the overlay's edge router since `sse-pop-ztna`, and now the identity-aware proxy | `198.51.100.2`, port 443 |
| `zconn` | the overlay's connector at head office, which dials out | `10.0.3.10`, behind `hq` |
| `app` | the HR application | `10.0.1.10`, port 80 |
| `home` | a home computer with a browser and no tunneler (the lab's scripted browser, `pyite-sso-walk`, stands in for it) | `203.0.113.10` |

Keycloak already knows the proxy: the lab registered it as a client called `pomerium`, with its secret and the one
address it may send users back to. Nothing else is set up. By the end, alice (staff) reads the HR application
through the proxy from a browser, and dave (a contractor) signs in successfully and is still refused.

## Concepts for this lab

### Where the proxy stands

The proxy is a reverse proxy: the browser connects to it, and it connects onward to the application. So it needs a
way to the application. Head office still opens no port, so the proxy gets in the same way alice's laptop did in
`sse-pop-ztna`: it becomes a client of the overlay. Task 1 gives `pop1` an overlay identity of its own,
`pop1-proxy`, with the attribute `proxies`, a Dial policy for that attribute, and a tunneler in proxy mode on
`pop1`'s own port 8090. To Pomerium, the application is then just `http://127.0.0.1:8090`.

That makes the two shapes stack, as many providers' products do: the overlay carries any Transmission Control
Protocol (TCP) service from the connector, and the proxy adds a browser front door to the web ones.

The proxy shape's origin is in the Introduction. The gain is that a browser is enough; the cost, which
Part 1 shows, is that the proxy is only a control if it is the only way in.

### Who signs the user in

Pomerium doesn't check passwords. It sends the browser to the identity provider, gets back a one-time
authorization code, and exchanges it for tokens on its own connection to the provider (the reading's five steps).
Four settings say all of that (Pomerium's identity provider settings):

| Setting | Here | Meaning |
|---|---|---|
| `idp_provider` | `oidc` | a generic OpenID Connect provider |
| `idp_provider_url` | `http://sse-pop--idp--8081.localhost:8081/realms/harbor` | the **issuer**: where Pomerium reads the provider's discovery document, and the value every ID token's `iss` must equal |
| `idp_client_id`, `idp_client_secret` | `pomerium`, `Pomerium-Lab-Secret-2026` | who the proxy is to the provider |
| `authenticate_service_url` | `https://sse-pop--pop1--8443.localhost:8081` | the proxy's own sign-in page; the provider sends users back to `/oauth2/callback` there |

`authenticate_service_url` matters for an offline lab: when it is not set, Pomerium uses the hosted sign-in service
its company runs on the Internet (`authenticate.pomerium.app`, in Pomerium's source). Setting it keeps every step
of the sign-in on the PoP.

The names look odd because they are PYITE's web page addresses, which your browser reaches through PYITE (each lab
page is `http://<lab>--<node>--<port>.localhost:8081`). Inside the lab, `pop1` resolves the identity provider's
name to `idp`, so the issuer is one address everywhere: the browser and the proxy both see the same one, as OpenID
Connect requires.

### Signing in is not being allowed in

A route in Pomerium is a `from` (the address users open), a `to` (the application) and a `policy`. Pomerium's
policy language has criteria; two of them are used here:

| Criterion | Pomerium's documentation says |
|---|---|
| `authenticated_user: true` | "Always returns true for logged-in users" |
| `claim/groups: staff` | true if a token claim "matches the supplied value exactly"; here, the `groups` claim holds `staff` |

Task 2 starts with the first. Anyone the identity provider can sign in then gets in, which is what a virtual private network (VPN) login
gives too. Task 3 replaces it with the second, and the proxy decides each request on what the identity provider
says about the user.

## Part 1: a way from the proxy to the application

```show
title: pop1 becomes a client of the overlay
text: Step through Task 1. Head office still opens nothing.
simulate:
  - caption: An admin creates the policy hr-dial-proxy, which lets identities with the attribute proxies dial hr-app, and the identity pop1-proxy with that attribute.
    send:
      - {path: [pop1, inet, zctl], label: "create", color: "#1c7ed6"}
  - caption: pop1 enrolls the identity, the same way alice's laptop did, and starts a tunneler in proxy mode on its own port 8090.
    send:
      - {path: [pop1, inet, zctl], label: "enroll", color: "#1c7ed6"}
    ports: {pop1:eth1: {text: "8090: pop1 only", tone: ok}}
  - caption: A request to 127.0.0.1:8090 on pop1 goes down zconn's own outbound connection to the HR application, and back.
    send:
      - {path: [pop1, inet, hq, zconn], label: "hr-app", color: "#2b8a3e"}
      - {path: [zconn, hq, app], label: "GET /", color: "#e8590c", at: 1.2}
      - {path: [app, hq, zconn, hq, inet, pop1], label: "Harbor HR", color: "#c2255c", at: 2.2}
```

**Task 1.** On `pop1`, give the PoP an overlay identity and a tunneler for `hr-app` on port 8090 (the part's
last step closes that port to everyone but `pop1` itself):

```bash on:pop1
mkdir -p /etc/ziti && cd /etc/ziti
ziti edge login zctl:1280 -u admin -p Lab-Ziti-2026 -y
ziti edge create service-policy hr-dial-proxy Dial --service-roles '#hr' --identity-roles '#proxies'
ziti edge create identity pop1-proxy -a proxies -o pop1-proxy.jwt
ziti edge enroll pop1-proxy.jwt -o pop1-proxy.json
systemd-run --unit=ziti-proxy ziti tunnel proxy -i /etc/ziti/pop1-proxy.json hr-app:8090
```

Check it from `pop1`, and look at who listens on the new port:

```bash on:pop1
systemctl is-active ziti-proxy; curl -s -m5 http://127.0.0.1:8090/; ss -ltnp | grep -E '8090|443'
```

```text
active
Harbor HR: leave requests and payslips
LISTEN 0      4096         0.0.0.0:8090       0.0.0.0:*    users:(("ziti",pid=703,fd=8))
```

On `zctl`, the new policy and identity sit beside the ones from `sse-pop-ztna`:

```bash on:zctl
ziti edge login zctl:1280 -u admin -p Lab-Ziti-2026 -y >/dev/null 2>&1; ziti edge list service-policies; ziti edge list identities
```

```text
╭────────────────────────┬───────────────┬──────┬──────────┬───────────────┬─────────────────┬─────────────────────╮
│ ID                     │ NAME          │ TYPE │ SEMANTIC │ SERVICE ROLES │ IDENTITY ROLES  │ POSTURE CHECK ROLES │
├────────────────────────┼───────────────┼──────┼──────────┼───────────────┼─────────────────┼─────────────────────┤
│ 1InWSDzjCOnMu5ehUxk1bd │ payroll-bind  │ Bind │ AnyOf    │ #payroll      │ #connectors     │                     │
│ 1cK61gLuaxrIi20KMyLHIw │ hr-dial       │ Dial │ AnyOf    │ #hr           │ #staff          │                     │
│ 1iPcMQZOAUEdKmeFJ5XeCG │ hr-bind       │ Bind │ AnyOf    │ #hr           │ #connectors     │                     │
│ 4WVLChsTIX54cAYCYmbheP │ payroll-dial  │ Dial │ AnyOf    │ #payroll      │ #payroll-admins │                     │
│ 6BNhOnzkWfAXB2llLbptxx │ hr-dial-proxy │ Dial │ AnyOf    │ #hr           │ #proxies        │                     │
╰────────────────────────┴───────────────┴──────┴──────────┴───────────────┴─────────────────┴─────────────────────╯
results: 1-5 of 5
╭───────────┬──────────────┬─────────┬────────────┬─────────────╮
│ ID        │ NAME         │ TYPE    │ ATTRIBUTES │ AUTH-POLICY │
├───────────┼──────────────┼─────────┼────────────┼─────────────┤
│ 8YDI9M-Xr │ hq-connector │ Default │ connectors │ Default     │
│ F7M29o-lr │ alice        │ Default │ staff      │ Default     │
│ fXZoOo-Xr │ pop1-proxy   │ Default │ proxies    │ Default     │
│ hIuGDOA91 │ admin        │ Default │            │ Default     │
│ uiHVBoFX. │ pop1         │ Router  │            │ Default     │
╰───────────┴──────────────┴─────────┴────────────┴─────────────╯
results: 1-5 of 5
```

**Predict.** The tunneler listens on `0.0.0.0:8090`, every address of `pop1`. What does the home computer get from
`http://198.51.100.2:8090/`?

```bash on:home
curl -s -m3 -o /dev/null -w 'home->pop1:8090 %{http_code}\n' http://198.51.100.2:8090/
```

```text
home->pop1:8090 200
```

The HR application, with no sign-in at all: anyone who can reach `pop1`'s public address could skip the proxy you
are about to build. That is the rule for every identity-aware proxy: it protects an application only if it is the
only way to reach it. A back door around the proxy is closed at the network, not at the proxy.

Finish Task 1 by letting only `pop1` itself use the port:

```bash on:pop1
nft -f - <<'NFT'
table inet hr_proxy_port {
  chain input {
    type filter hook input priority filter; policy accept;
    iifname != "lo" tcp dport 8090 drop
  }
}
NFT
```

Try the same `curl` from `home` again, this time with its exit code:

```bash on:home
curl -s -m3 -o /dev/null -w 'home->pop1:8090 %{http_code}\n' http://198.51.100.2:8090/; echo rc=$?
```

It now times out, while `pop1`'s own requests to `127.0.0.1:8090` still work (Task 1's check runs one):

```text
home->pop1:8090 000
rc=28
```

`%{http_code}` is the response code curl found, and there was none to find: `000`. Exit code 28 is curl's
timeout. The `nft` rule drops the connection
attempt, so `home` never even learns that a service listens there.

### What happened

`pop1-proxy` is a client of the overlay like alice's laptop, with an attribute of its own and a policy of its own,
so taking the proxy's access away later is one policy to delete. The terminator is still `zconn`'s outbound
connection: head office opened nothing. The test also showed the one way around the proxy: a service that is
reachable without it. From here on, the HR application is reachable from outside head office only through the
overlay, and through the overlay only by `alice`'s tunneler and by `pop1` itself.

```quiz
question: "Why not give pop1-proxy the attribute staff, so that hr-dial covers it, instead of a new policy?"
choices:
  - text: "staff means people; a separate attribute and policy keep the proxy's access visible, and removable on its own"
    correct: true
    why: "Policies name attributes. Mixing a machine into a people group hides who has access, and removing staff later would cut the proxy off too."
  - text: "A Router identity can't have attributes"
    why: "pop1-proxy is a Default identity, not the Router one; and attributes work on any identity."
  - text: "Dial policies allow only one attribute each"
    why: "identity-roles takes a list; the reason to keep them apart is clarity, not a limit."
```

## Part 2: sign-in at the identity provider

```show
title: alice signs in through the proxy
text: Step through Task 2's first request from the home computer. Each arrow is one redirect the browser follows.
simplifies: The cookies each page sets aren't drawn, and the PYITE web proxy between your browser and the lab isn't shown.
simulate:
  - caption: The browser asks pop1 for the HR application. The proxy has no session for it, so it redirects the browser to its own sign-in page, port 8443.
    send:
      - {path: [home, inet, pop1], label: "GET /", color: "#1c7ed6"}
      - {path: [pop1, inet, home], label: "302 sign in", color: "#1c7ed6", at: 0.9}
  - caption: The sign-in page redirects the browser on to the identity provider, with the proxy's client id and its callback address.
    send:
      - {path: [home, inet, idp], label: "authorize", color: "#1c7ed6"}
  - caption: alice signs in at Keycloak. It redirects the browser back to the proxy's callback with a one-time code.
    send:
      - {path: [idp, inet, home], label: "302 + code", color: "#1c7ed6"}
      - {path: [home, inet, pop1], label: "/oauth2/callback", color: "#1c7ed6", at: 0.9}
  - caption: The proxy exchanges the code for tokens on its own connection to the identity provider, and checks the ID token's issuer, audience and signature.
    send:
      - {path: [pop1, inet, idp], label: "code", color: "#2b8a3e"}
      - {path: [idp, inet, pop1], label: "ID token", color: "#2b8a3e", at: 0.9}
  - caption: The route's policy allows any signed-in user. The request goes on through the overlay to the HR application.
    send:
      - {path: [pop1, inet, hq, zconn, hq, app], label: "GET /", color: "#2b8a3e"}
      - {path: [app, hq, zconn, hq, inet, pop1, inet, home], label: "Harbor HR", color: "#c2255c", at: 1.6}
```

**Task 2.** On `pop1`, write Pomerium's configuration and start it. Its two own secrets (one shared by its services,
one that encrypts its cookies) are made once, on the node, and kept in a file only root can read, outside the
configuration:

```bash on:pop1
mkdir -p /etc/pomerium
(umask 077; printf 'SHARED_SECRET=%s\nCOOKIE_SECRET=%s\n' "$(head -c32 /dev/urandom | base64)" \
  "$(head -c32 /dev/urandom | base64)" > /etc/pomerium/secrets.env)
cat > /etc/pomerium/config.yaml <<'YAML'
address: :443
certificate_file: /etc/pomerium/tls/proxy.crt
certificate_key_file: /etc/pomerium/tls/proxy.key
authenticate_service_url: https://sse-pop--pop1--8443.localhost:8081
idp_provider: oidc
idp_provider_url: http://sse-pop--idp--8081.localhost:8081/realms/harbor
idp_client_id: pomerium
idp_client_secret: Pomerium-Lab-Secret-2026
idp_scopes: [openid, profile, email, groups]
runtime_flags:
  product_analytics: false
routes:
  - from: https://sse-pop--pop1--443.localhost:8081
    to: http://127.0.0.1:8090
    pass_identity_headers: true
    policy:
      - allow:
          and:
            - authenticated_user: true
YAML
systemd-run --unit=pomerium -p EnvironmentFile=/etc/pomerium/secrets.env pomerium --config /etc/pomerium/config.yaml
```

| Line | Meaning |
|---|---|
| `address`, `certificate_file`, `certificate_key_file` | the proxy listens for HTTP Secure (HTTPS, the Hypertext Transfer Protocol (HTTP) over Transport Layer Security (TLS)) on port 443 with a certificate the lab made at start, signed by the PoP's certificate authority (CA) |
| `authenticate_service_url` | the proxy's own sign-in page (port 8443 reaches the same listener) |
| `idp_*` | the identity provider, the client the lab registered there, and the scopes to ask for; `groups` adds the realm's groups claim |
| `product_analytics: false` | Pomerium sends no usage reports; nothing in this lab can reach the Internet anyway |
| `from`, `to` | the address users open, and the application: the overlay's port from Task 1 |
| `pass_identity_headers` | the proxy adds headers that name the user, signed by Pomerium, to each request it sends on |
| `authenticated_user: true` | for now, any user the identity provider signs in |

Now open the HR application as alice. In a browser on a Mac or Linux: [HR app (through the proxy)](web:pop1:443),
and sign in as `alice` / `Alice-2026`. On `home`, the scripted browser takes the same steps and prints each one:

```bash on:home
pyite-sso-walk --cacert /etc/ssl/certs/harbor-pop-ca.pem --user alice --password Alice-2026 https://sse-pop--pop1--443.localhost:8081/
```

Shortened here to 150 characters a line (`…`):

```text
 1 -> GET https://sse-pop--pop1--443.localhost:8081/
   <- 302 Found (88 ms)  Location: https://sse-pop--pop1--8443.localhost:8081/.pomerium/sign_in?pomerium_expiry=1798133630&pomerium_idp_id=sEw91MC1OgK…
 2 -> GET https://sse-pop--pop1--8443.localhost:8081/.pomerium/sign_in?pomerium_expiry=1798133630&pomerium_idp_id=sEw91MC1OgKwbXxyUGME4jHxvOSXJEqTzSzA…
   <- 302 Found (52 ms)  Location: http://sse-pop--idp--8081.localhost:8081/realms/harbor/protocol/openid-connect/auth?client_id=pomerium&code_challen…
 3 -> GET http://sse-pop--idp--8081.localhost:8081/realms/harbor/protocol/openid-connect/auth?client_id=pomerium&code_challenge=IKkHkS7a…&code_challen…
   <- 200 OK (22 ms)  sets AUTH_SESSION_ID, KC_AUTH_SESSION_HASH, KC_RESTART
   page: the sign-in form; filling it in as alice
 4 -> POST http://sse-pop--idp--8081.localhost:8081/realms/harbor/login-actions/authenticate?session_code=hQMG1Fuq…&execution=31e6e1d2…&client_id=pome…
   <- 302 Found (237 ms)  Location: https://sse-pop--pop1--8443.localhost:8081/oauth2/callback?state=N2RZS0tU…&session_state=HFjj4enY…&iss=http://sse-…
 5 -> GET https://sse-pop--pop1--8443.localhost:8081/oauth2/callback?state=N2RZS0tU…&session_state=HFjj4enY…&iss=http://sse-pop--idp--8081.localhost:8…
   <- 302 Found (125 ms)  Location: https://sse-pop--pop1--8443.localhost:8081/.pomerium/sign_in?pomerium_expiry=1798133630&pomerium_idp_id=sEw91MC1Og…
 6 -> GET https://sse-pop--pop1--8443.localhost:8081/.pomerium/sign_in?pomerium_expiry=1798133630&pomerium_idp_id=sEw91MC1OgKwbXxyUGME4jHxvOSXJEqTzSzA…
   <- 302 Found (52 ms)  Location: https://sse-pop--pop1--443.localhost:8081/.pomerium/callback/?pomerium_additional_hosts=&pomerium_expiry=1798133630…
 7 -> GET https://sse-pop--pop1--443.localhost:8081/.pomerium/callback/?pomerium_additional_hosts=&pomerium_expiry=1798133630&pomerium_issued=17981333…
   <- 302 Found (47 ms)  Location: https://sse-pop--pop1--443.localhost:8081/  sets _pomerium
 8 -> GET https://sse-pop--pop1--443.localhost:8081/
   <- 200 OK (68 ms)
final: 200 at https://sse-pop--pop1--443.localhost:8081/: Harbor HR: leave requests and payslips
```

### What happened

Eight requests, one sign-in. Hops 1 and 2: the route had no session, so Pomerium sent the browser to its sign-in
page, which sent it on to Keycloak with `client_id=pomerium`, the registered `redirect_uri` and a
`code_challenge` (Proof Key for Code Exchange, `S256`). Hops 3 and 4 are Keycloak's own page and alice's password.
Keycloak's answer carries the one-time `code` and `iss=http://sse-pop--idp--8081.localhost:8081/realms/harbor`,
the same issuer Pomerium was given. Hop 5 is the callback, where Pomerium exchanged the code for tokens on its own
connection to `idp` (the browser never sees the tokens). Hops 6 and 7 carry the new session from the sign-in page
to the route's own name, which sets the route's cookie `_pomerium`; hop 8 is the HR application, through the overlay.

The challenge in hop 2 is there for a reason Request for Comments (RFC) 7636, Proof Key for Code Exchange (PKCE), gives in its first sentence:
OAuth 2.0 public clients "are susceptible to the authorization code interception attack", in which whoever
captures the code on its way back "can use it to obtain the access token". With PKCE the client keeps a secret
verifier and sends only its hash, the challenge; the provider hands out tokens only to whoever shows the verifier.
S256 is the hashed method, and the RFC says a client "MUST use" it when it can, because with the plain method
there is "a chance" that the challenge "will be observed by the attacker" ([RFC 7636 §1, §4.2, §7.2](https://www.rfc-editor.org/rfc/rfc7636.html)).
Pomerium also holds a client secret, so it isn't the public client the attack was first described for; it sends
the challenge anyway.

Every Pomerium address is `https://`, checked against the PoP's CA (`--cacert`). Without the CA, the same request
fails before any HTTP is spoken (curl exits with 60: the server's certificate was not accepted, since
`home`'s default trust store doesn't hold the PoP's CA). That is the
certificate the lab made at start for the proxy's two names:

```bash on:pop1
openssl x509 -in /etc/pomerium/tls/proxy.crt -noout -subject -issuer -ext subjectAltName; openssl verify -CAfile /etc/pomerium/tls/ca.crt /etc/pomerium/tls/proxy.crt
```

```text
subject=O=Harbor Freight Lines, CN=pop1
issuer=O=Harbor Freight Lines, CN=Harbor PoP Inspection CA
X509v3 Subject Alternative Name:
    DNS:sse-pop--pop1--443.localhost, DNS:sse-pop--pop1--8443.localhost, DNS:pop1
/etc/pomerium/tls/proxy.crt: OK
```

Pomerium logs every decision as one JavaScript Object Notation (JSON) line (`journalctl -u pomerium`): the
`authorize` service's line names the path, the host, the user and `"allow":true`, and the `envoy` line after it
shows the request going to `127.0.0.1:8090`.

```quiz
question: "Keycloak redirects the browser to the proxy with ...&iss=http://sse-pop--idp--8081.localhost:8081/realms/harbor&code=... Why does the issuer have to be that exact string?"
choices:
  - text: "OpenID Connect requires the issuer the client expects to exactly match the token's iss; Pomerium was given that URL as idp_provider_url"
    correct: true
    why: "That's why the lab makes the name resolve to idp inside the lab: the browser and the proxy use one URL."
  - text: "Keycloak refuses to sign in users whose browser used another name"
    why: "The browser's name for Keycloak only matters because Keycloak puts its configured issuer into every token."
  - text: "The code is encrypted with the issuer as its key"
    why: "The code is a one-time reference, exchanged on the back channel; the issuer check is on the ID token."
```

## Part 3: a policy on the groups claim

```show
title: The same door, two users
text: Step through Task 3. Both users sign in; the route's policy now reads the groups claim.
simulate:
  - caption: dave signs in at the identity provider as before. His ID token is valid and signed, and its groups claim holds contractors.
    send:
      - {path: [home, inet, idp], label: "sign in: dave", color: "#1c7ed6"}
      - {path: [idp, inet, pop1], label: "ID token", color: "#2b8a3e", at: 0.9}
  - caption: The policy asks for claim/groups staff. dave's token doesn't match, so the proxy answers with its refusal page; the request never reaches the overlay.
    send:
      - {path: [home, inet, pop1], label: "GET /", color: "#c92a2a", drop: "403: not staff"}
    ports: {pop1:eth1: {text: "deny: dave", tone: bad}}
  - caption: alice's groups claim holds staff. The same policy allows her, and the request goes on to the HR application.
    send:
      - {path: [home, inet, pop1, inet, hq, zconn, hq, app], label: "GET / (alice)", color: "#2b8a3e"}
    ports: {pop1:eth1: {text: "allow: alice", tone: ok}}
```

**Task 3.** **Predict.** dave is in the realm's `contractors` group. What does he get from the proxy right now?

Try it: the same walk as `dave` / `Dave-2026`.

```text
 8 -> GET https://sse-pop--pop1--443.localhost:8081/
   <- 200 OK (190 ms)
final: 200 at https://sse-pop--pop1--443.localhost:8081/: Harbor HR: leave requests and payslips
```

He signed in and got in. `authenticated_user` asks only whether the identity provider vouches for the user,
not who they are. On `pop1`, change the route's policy to the `staff` group, and start Pomerium again:

```bash on:pop1
sed -i 's/- authenticated_user: true/- claim\/groups: staff/' /etc/pomerium/config.yaml
grep -A4 'policy:' /etc/pomerium/config.yaml
systemctl stop pomerium; systemctl reset-failed pomerium 2>/dev/null
systemd-run --unit=pomerium -p EnvironmentFile=/etc/pomerium/secrets.env pomerium --config /etc/pomerium/config.yaml
```

Then sign in as dave and as alice again:

```bash on:home
for u in dave:Dave-2026 alice:Alice-2026; do pyite-sso-walk --cacert /etc/ssl/certs/harbor-pop-ca.pem --user ${u%%:*} --password ${u#*:} https://sse-pop--pop1--443.localhost:8081/ 2>&1 | tail -1; done
```

```text
final: 403 at https://sse-pop--pop1--443.localhost:8081/: 403 Forbidden
final: 200 at https://sse-pop--pop1--443.localhost:8081/: Harbor HR: leave requests and payslips
```

### What happened

dave went through the same eight requests: Keycloak signed him in, his ID token was valid, and the proxy set his
session cookie. Only the last request changed: `403 Forbidden`, Pomerium's own refusal page, and the HR application
never saw it (Pomerium's log has an `httputil: error` line with `"status":403` for it, and no `envoy` line to
`127.0.0.1:8090`). bob, in `ops`, gets the same 403. alice's `groups` claim holds `staff`, and she still gets in.

The proxy didn't ask Keycloak anything new. The `groups` claim came in the ID token at sign-in, from the realm's
`groups` scope that the lab added to the `pomerium` client. Who is in `staff` is decided at the identity provider;
what `staff` may open is decided at the proxy, per route.

```quiz
question: "HR adds dave to the staff group in Keycloak. Is that enough for him to get in?"
choices:
  - text: "Yes, once his session at the proxy has the new claim: the group comes from the identity provider's token"
    correct: true
    why: "The route checks the claim. A new sign-in brings a token with staff in its groups."
  - text: "No, the route's policy must name dave"
    why: "The policy names a group, not users, so membership changes need no policy change."
  - text: "No, he also needs an OpenZiti identity"
    why: "Users of the proxy need only a browser; the proxy's own identity, pop1-proxy, carries them through the overlay."
```

## Part 4: which shape for which application

```show
title: One application, two front doors
text: Step through what each shape can carry, on this lab's own network.
simplifies: The overlay's controller and the identity provider's sign-in are left out; both doors are already open for alice.
stage:
  nodes:
    lap: {at: [80, 120], label: "laptop + tunneler", kind: host}
    br: {at: [80, 360], label: "home computer (browser)", kind: host}
    px: {at: [460, 360], label: "pop1: Pomerium"}
    er: {at: [460, 120], label: "pop1: edge router"}
    zc: {at: [700, 240], label: zconn, kind: host}
    hr: {at: [900, 120], label: "HR app (web)", kind: server}
    pay: {at: [900, 360], label: "payroll (Secure Shell)", kind: server}
  links:
    - lap-er
    - br-px
    - {px-er: "8090"}
    - er-zc
    - zc-hr
    - zc-pay
simulate:
  - caption: The overlay carries what its service names, by address and port. A service for the payroll server's Secure Shell (SSH) would reach it from alice's laptop the same way hr-app reaches the HR application.
    send:
      - {path: [lap, er, zc, hr], label: "hr-app", color: "#2b8a3e"}
  - caption: The browser needs nothing installed. Pomerium signs the user in, checks the route's policy, and sends the request on through the overlay.
    send:
      - {path: [br, px, er, zc, hr], label: "HTTPS, then hr-app", color: "#2b8a3e"}
  - caption: A browser can't speak SSH. Through the proxy, SSH needs Pomerium's own client on the device, which brings back the software the proxy was meant to avoid.
    send:
      - {path: [br, px], label: "ssh?", color: "#c92a2a", drop: "web only"}
  - caption: Each door decides on identity, and each keeps head office closed. They differ in what they carry and what they need on the device.
    ports: {zc:hr: {text: "no inbound port", tone: ok}}
```

Put what you saw next to what `sse-pop-ztna` showed:

| | The overlay (`sse-pop-ztna`) | The proxy (this lab) |
|---|---|---|
| On the user's device | a tunneler and an enrolled identity file | a browser |
| What it carries | any TCP or User Datagram Protocol (UDP) service its configs name | web pages; other protocols only with Pomerium's own client |
| Where the decision is made | the controller: may this identity dial this service? | the proxy, on every request: does this user's token satisfy this route's policy? |
| What it knows about the user | the identity's attributes, set on the controller | the identity provider's claims, from the sign-in |
| Ports open at head office | none | none (the proxy uses the overlay); the proxy itself listens on the PoP's public address |

**Predict.** The payroll partner's staff need the HR application's payslip page, from their own company's
computers. A head office administrator needs Secure Shell (SSH) to the payroll server from her managed laptop. Which shape for
each, and what would each need that this lab hasn't built?

### What happened

The partner's staff get the proxy: a browser is all they have, and the identity provider (or a partner identity
provider it trusts) can sign them in. They would need their own group and a route policy for it. The administrator
gets the overlay: SSH is not a web page, her laptop is managed, so it can carry a tunneler, and the payroll server
would get its own service and a Dial policy for a small group. That is the reading's rule of thumb, now from your
own network.

```quiz
question: "The partner's computers aren't managed by the company. What does the proxy know about them that the overlay would have known about alice's laptop?"
choices:
  - text: "Very little: the proxy sees a browser and a signed-in user, not the device's state"
    correct: true
    why: "An overlay agent can report posture checks. The reading quotes SP 800-207: a portal sees a device only while it is connected."
  - text: "Its certificate, like an enrolled identity"
    why: "The browser enrolled nothing; it carries a session cookie from the proxy."
  - text: "Its operating system version, from the groups claim"
    why: "Claims describe the user, as the identity provider knows them, not the device."
```

## Verify

```console
labctl check sse-pop-ztna-proxy
```

## Security lens

- The route's policy is the whole access decision. `authenticated_user` lets in everyone the identity provider
  can sign in, including every contractor and every partner account; give each route the smallest group that
  needs it, and use `deny` for the exceptions (deny always wins).
- The client secret (`Pomerium-Lab-Secret-2026`) and Pomerium's own two secrets are the proxy's credentials. The
  lab keeps Pomerium's secrets in a file only root can read; keep all of them in a secret store in production, and
  change the client secret at the identity provider if it leaks.
- `pop1-proxy` may dial `hr-app` for anyone the proxy lets through, so the proxy, not the overlay, now decides
  who reaches the HR application. Its tunneler listens on every address of `pop1`, so the lab's `nft` rule lets only `pop1` itself use port
  8090; anything else that could reach it would skip the sign-in.
- The hop from `zconn` to the HR application is plain HTTP on head office's network, as in `sse-pop-ztna`. The
  identity headers the proxy adds (`X-Pomerium-Jwt-Assertion`) are signed, and an application that trusts them
  should check that signature, not just read the header.

## Further consideration

1. Write a second route on the proxy for a page only `ops` may open, with a `deny` for `contractors` as well.
   Which user from the realm would you sign in as to test each rule?
2. A web application at head office already has its own sign-in. What does the proxy add in front of it, and
   what would you change in the application so it trusts the proxy's identity headers instead?
3. The identity provider is down for an hour. Who can still use the HR application through the proxy, and through
   the overlay? What does each depend on at that moment?

## Reference

- [curl: exit codes](https://curl.se/libcurl/c/libcurl-errors.html) and [curl man page, `--write-out`](https://curl.se/docs/manpage.html#-w): exit 28 is a timeout, exit 60 a certificate that can't be verified; `%{http_code}`, the response code found in the transfer (Parts 1 and 2)
- [nftables wiki: matching packet metainformation](https://wiki.nftables.org/wiki-nftables/index.php/Matching_packet_metainformation): `iifname`, the interface a packet came in on (Task 1)
- [Pomerium: identity provider settings](https://www.pomerium.com/docs/reference/identity-provider-settings): `idp_provider`, `idp_provider_url`, `idp_client_id`, `idp_client_secret`, `idp_scopes` (Concepts, Task 2)
- [Pomerium: authenticate service URL](https://www.pomerium.com/docs/reference/authenticate-service-url): the sign-in page's address, registered as the callback at the identity provider (Concepts, Task 2)
- [Pomerium: OIDC and Keycloak](https://www.pomerium.com/docs/integrations/user-identity/oidc): the client at the identity provider and its redirect URI on `/oauth2/callback` (Concepts)
- [Pomerium source, v0.34.4: `config/options.go`](https://github.com/pomerium/pomerium/blob/v0.34.4/config/options.go): `authenticate.pomerium.app` when `authenticate_service_url` is not set (Concepts); [`internal/analytics/reporter.go`](https://github.com/pomerium/pomerium/blob/v0.34.4/internal/analytics/reporter.go) and [`config/runtime_flags.go`](https://github.com/pomerium/pomerium/blob/v0.34.4/config/runtime_flags.go): the `product_analytics` flag (Task 2)
- [Pomerium: policy language](https://www.pomerium.com/docs/internals/ppl): `allow`, `deny`, `authenticated_user`, `claim` (Concepts, Task 3)
- [Pomerium: getting the user's identity](https://www.pomerium.com/docs/capabilities/getting-users-identity): the `X-Pomerium-Jwt-Assertion` header is signed by Pomerium, and upstream apps check the signature (Security lens)
- [Pomerium: pass identity headers](https://www.pomerium.com/docs/reference/routes/pass-identity-headers-per-route): `X-Pomerium-Jwt-Assertion` and `X-Pomerium-Claim-*` (Task 2, Security lens)
- [Pomerium: routes, from](https://www.pomerium.com/docs/reference/routes/from) and [to](https://www.pomerium.com/docs/reference/routes/to): a route's two addresses (Concepts)
- [Pomerium: non-HTTP protocols](https://www.pomerium.com/docs/capabilities/non-http): TCP through the proxy with its own client (Part 4)
- [OpenZiti: policies](https://openziti.io/docs/learn/core-concepts/security/authorization/policies/overview): Dial policies and attributes (Task 1)
- [OpenID Connect Core 1.0](https://openid.net/specs/openid-connect-core-1_0.html): §3.1 the Authorization Code Flow, §3.1.3.7 the issuer must match exactly (Concepts)
- [RFC 7636](https://www.rfc-editor.org/rfc/rfc7636.html): Proof Key for Code Exchange by OAuth Public Clients (N. Sakimura, J. Bradley, N. Agarwal, September 2015), §1 the authorization code interception attack, §4.2 and §7.2 why S256 over plain (Part 2)
- [Pomerium: What is Pomerium?](https://www.pomerium.com/docs): Pomerium describes itself as an identity-aware proxy built around the principles of BeyondCorp and zero trust (Introduction)
- R. Ward and B. Beyer, [*BeyondCorp: A New Approach to Enterprise Security*](https://research.google/pubs/beyondcorp-a-new-approach-to-enterprise-security/), ;login:, Vol. 39, No. 6, 2014: Google's answer to the perimeter's problem (abstract) (Introduction)
- [NIST SP 800-207, Zero Trust Architecture](https://csrc.nist.gov/pubs/sp/800/207/final): §3.2.3 the resource portal model (Part 4)
- Lab runs on Dec 24 and 25, 2026: every output above (the Part 1 policy and identity tables from the run of Dec 25)
