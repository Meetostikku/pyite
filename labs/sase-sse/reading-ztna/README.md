# ZTNA two ways: a broker overlay and an identity-aware proxy

## Introduction

**The question.** `security-reading-zero-trust` compared Zero Trust Network Access (ZTNA) with a remote-access Virtual Private
Network (VPN): after a VPN login the device is on a network, after a ZTNA login the user reaches named
applications and nothing else. Read that comparison there; this lesson doesn't repeat it. It asks the next
question: how is ZTNA actually built?

**The two shapes.** Products differ in their details, but nearly all are one of two shapes, or both side by side. A **broker
overlay** gives each user and each application an identity in a private network of its own, and the
application never listens on any network you can reach. An **identity-aware proxy** stands in front of a web
application, signs each user in at the company's identity provider, and decides each request. The lab
`sse-pop-ztna` builds the first from open-source parts, with OpenZiti; `sse-pop-ztna-proxy` builds the second,
with Pomerium in front of the same application. OpenZiti and Pomerium are named as examples of the
shapes, not as the subject.

**Where they came from.** Both shapes answer the same complaint about the old model: a firewall around a trusted inside. Google's account of
its own move away from it, BeyondCorp, puts the problem in its first lines: "when that perimeter is breached, an
attacker has relatively easy access to a company's privileged intranet", and mobile and cloud use make the
perimeter "increasingly difficult to enforce". Its answer was to remove "the requirement for a privileged
intranet" and move corporate applications to the Internet ([Ward and Beyer, 2014](https://research.google/pubs/beyondcorp-a-new-approach-to-enterprise-security/)).
Wikipedia's history places the start of that work after Operation Aurora, an attack campaign that ran throughout 2009, and
the term "Zero Trust model" with the Forrester Research analyst John Kindervag in 2010
([Wikipedia: Zero trust architecture](https://en.wikipedia.org/wiki/Zero_trust_architecture)).

The identity-aware proxy follows that idea most directly: the application is reached from the Internet, through
a gateway that checks each user, and Pomerium describes itself as built around the principles of BeyondCorp
(below). The broker overlay's idea of a hidden
application has its own lineage: the Software Defined Perimeter specification was developed by the Cloud Security
Alliance, with version 1.0 published in April 2014, and Wikipedia describes its aim as a "dark"
infrastructure that "prevents unauthorized discovery and targeted external attacks"
([Wikipedia: Software-defined perimeter](https://en.wikipedia.org/wiki/Software-defined_perimeter)).

**Where this lesson fits.** Along the way it asks what each shape knows about the device (posture checks) and which sign-in protocols it
speaks (OpenID Connect, and where SAML fits). It ends with two parts of Security Service Edge (SSE) that this
module only describes: the Cloud Access Security Broker (CASB) and Data Loss Prevention (DLP). It is the third
lesson of the module, after `sse-primer` and `sse-reading-web-gateway`, and the last reading before the `sse-pop`
labs.

## The two shapes in SP 800-207's words

The National Institute of Standards and Technology (NIST) Special Publication (SP) 800-207 describes ways to
deploy zero trust without naming products. Both shapes are already in it:

| Shape | SP 800-207 deployment model | What sits where |
|---|---|---|
| Broker overlay | device agent and gateway (§3.2.1), often with an enclave gateway (§3.2.2); the approach it calls "software defined perimeter" (§3.1.3) | an agent on the device, a gateway in front of the application or of a group of them, a controller that sets up the path between them |
| Identity-aware proxy | resource portal (§3.2.3) | one gateway the user's browser talks to; nothing installed on the device |

SP 800-207 describes the first in one sentence: if a request is allowed, "the policy administrator configures a
communication channel between the device agent and the relevant resource gateway". Of the second it says the
"primary benefit ... is that a software component does not need to be installed on all client devices", and
names the cost: the portal "can only scan and analyze assets and devices once they connect".

```mermaid
flowchart LR
  subgraph overlay[broker overlay]
    a1[laptop + agent] -- "outbound" --> r1[edge router at the PoP]
    c1[connector at head office] -- "outbound" --> r1
    c1 --> app1[any TCP or UDP service]
  end
  subgraph proxy[identity-aware proxy]
    b2[browser, no agent] -- HTTPS --> p2[proxy]
    p2 -- "sign-in" --> idp[identity provider]
    p2 --> app2[web application]
  end
```

The difference that matters most is the first column of the next card: whether anything has to be installed on
the user's device. An agent can report on the device and carry any protocol; no agent means anyone with a browser
and an account can be let in, but the gateway learns about the device only from what the browser shows it.

```show
title: SP 800-207's deployment models, and the shape each one is
text: Step through the three models this lesson uses, one row at a time, and which ZTNA shape each describes.
simplifies: SP 800-207 describes more approaches and one more model (device application sandboxing, §3.2.4); only the three this lesson maps are drawn, in a few words each.
scene:
  type: table
  from: "NIST SP 800-207 §3.1.3, §3.2.1, §3.2.2, §3.2.3"
tables:
  models:
    columns: [model, on the device, in front of the app, shape]
    rows: []
simulate:
  - caption: "Device agent and gateway (§3.2.1): an agent on the device, a gateway right in front of each resource, and a policy administrator that sets up the channel between them."
    tables: {models: {set: [[agent and gateway, an agent, a resource gateway, broker overlay]]}}
  - caption: "Enclave (§3.2.2): the same agent, but one gateway stands in front of a group of resources, such as a data center. The OpenZiti connector at head office is this: one connector, several applications behind it."
    tables: {models: {set: [[enclave, an agent, an enclave gateway, broker overlay]]}}
  - caption: "Resource portal (§3.2.3): nothing installed; the user's browser talks to one gateway. SP 800-207 notes it can only scan and analyze devices once they connect."
    tables: {models: {set: [[resource portal, a browser only, one portal, identity-aware proxy]]}}
    mark: {models: {resource portal: info}}
  - caption: "Outcome: the two shapes are SP 800-207's agent models (the broker overlay) and its portal model (the identity-aware proxy). The question that sorts a product is whether it needs an agent."
    mark: {models: {agent and gateway: ok, enclave: ok, resource portal: ok}}
```

```quiz
question: "A vendor's product: users open one public web address, sign in, and see their applications. Nothing is installed on their laptops. Which SP 800-207 model is it, and what does that cost?"
choices:
  - text: "A resource portal; the portal learns about a device only while it is connected, and can't check it any other time"
    correct: true
    why: "No agent means the portal (§3.2.3) sees what the browser's connection shows it, and nothing between sessions."
  - text: "Device agent and gateway, because there is still a gateway in front of the applications"
    why: "That model needs an agent on the device (§3.2.1); this product has none, and the gateway alone doesn't make it that model."
  - text: "An enclave, because one gateway fronts several applications"
    why: "An enclave gateway also pairs with an agent on the device (§3.2.2). One gateway for many apps without an agent is a portal."
```

## Shape 1: a broker overlay

### The pieces

OpenZiti's documentation names three deployed pieces and three logical ones:

| Piece | What it does |
|---|---|
| Controller | "the central coordination point": it manages configuration, identities, authentication and authorization, and validates every connection |
| Routers | relay traffic between endpoints; the docs recommend at least two public edge routers for redundancy |
| Edge clients | connect endpoints to the overlay: a **tunneler** for an existing application, or a software development kit (SDK) built into a new one |
| Identity | an authenticated endpoint: a user's device, a server, a service; "Every identity requires a certificate" |
| Service | a named resource an identity may connect to, such as `hr-app` |
| Policy | which identities may reach which services, through which routers |

The identities are the overlay's own: each has a certificate from the overlay's own public key infrastructure
(PKI), not an address on someone's network. A laptop's tunneler is told which addresses or names and ports to
**intercept** for each service it may use; traffic for anything else is not carried at all.

### Dark services: nothing listens

The connector at head office, an OpenZiti tunneler or router beside the application, opens connections *out*
to the overlay's routers. Nothing at head office accepts a connection *in*. OpenZiti's documentation calls such
services and routers **dark**: "no open listening ports, no public exposure. They reach out to the fabric rather
than accepting inbound connections".

That changes what a scanner on the Internet finds: nothing. There is no VPN concentrator to probe and no
published application port. The only listening parts are the overlay's own routers and controller.

### Enrollment and policy

A new device joins once, by **enrollment**. An administrator creates an identity, and OpenZiti produces a
one-time token: a JSON Web Token (JWT) with an expiry time. The device presents it once and receives its
credentials, and the token can't be used again. From then on the certificate proves who the device is. It's the same pattern as the
zero-touch provisioning token in `wan-reading-overlay-control`: a short-lived secret that matters most at one
moment.

Policies then come in two directions. A **dial** policy lets an identity connect to a service as a client; a
**bind** policy lets an identity host it, which is what the connector at head office has.

OpenZiti gives the
reason for keeping them apart: "in most cases a given Identity will not both use and provide any given service"
([OpenZiti: Policies](https://netfoundry.io/docs/openziti/learn/core-concepts/security/authorization/policies/overview)).
A laptop that may use the HR application should never be able to offer one by the same name, and a connector that
hosts it has no business using it. With no policy at all, no identity is authorized, so the overlay starts
closed.

A **posture check** adds conditions about the device, "additional environmental state that an Identity must have in order to obtain
and maintain service access". OpenZiti's documentation also says access "can be revoked at any time, closing
existing connections immediately": the policy administrator's job from SP 800-207, done by the controller.

```show
title: A private application through a broker overlay
text: Step through how a laptop at home reaches the HR application at head office, and why the server beside it stays out of reach.
simplifies: One controller, one edge router at the PoP, one connector at head office; certificate checks and the overlay's encryption are shown as labels, not computed.
stage:
  nodes:
    lap: {at: [80, 300], label: laptop + tunneler, kind: host}
    ctl: {at: [440, 60], label: controller}
    er: {at: [440, 300], label: edge router (PoP)}
    conn: {at: [760, 300], label: connector at hq}
    hr: {at: [940, 160], label: HR application, kind: server}
    db: {at: [940, 440], label: database server, kind: server}
  links:
    - {lap-ctl: sign-in}
    - {lap-er: overlay}
    - {conn-er: dials out}
    - conn-hr
    - conn-db
simulate:
  - caption: Before anyone asks, the connector at head office dials out to the edge router and offers the one service it hosts, hr-app. Head office opens no inbound port.
    send:
      - {from: conn, to: er, label: "bind hr-app", color: "#2b8a3e"}
    ports: {conn:er: {text: outbound only, tone: ok}}
  - caption: The laptop's tunneler signs in to the controller with its certificate. The controller checks the dial policies and returns the services this identity may reach, hr-app only.
    send:
      - {from: lap, to: ctl, label: "certificate", color: "#1c7ed6"}
      - {from: ctl, to: lap, label: "may dial: hr-app", color: "#2b8a3e", at: 0.8}
  - caption: alice opens the HR application. The tunneler intercepts that name and port and carries the connection through the edge router to the connector, which hands it to the application.
    send:
      - {path: [lap, er, conn, hr], label: "dial hr-app", color: "#2b8a3e"}
  - caption: The laptop tries the database server's address. No service covers it, so the tunneler doesn't carry it, and from the Internet the database has no listening port to try.
    send:
      - {from: lap, to: er, label: "SYN db:5432", color: "#c92a2a", drop: "no such service"}
  - caption: Later her identity's access is revoked. OpenZiti's documentation says revoking access closes existing connections immediately, so her open connection to hr-app ends.
    send:
      - {from: ctl, to: lap, label: "access revoked", color: "#c92a2a"}
    ports: {lap:er: {text: closed, tone: bad}}
```

### Where the encryption ends

OpenZiti's own documentation sorts its deployments into three models by where encryption ends: in the
applications, at the application hosts, or only at its routers. In the last, which it calls network access, the
connector sits beside the application rather than on it, and the documentation notes the cost plainly: the
"connection from the private router to the application is not protected". The hop from the connector to the HR
application is then ordinary traffic on the head office network. Keep it short, and keep that network segmented, or the connector
becomes a door into everything it can reach.

```quiz
question: "In OpenZiti, what lets the connector at head office host the HR application without any inbound port?"
choices:
  - text: "It dials out to the overlay's routers and receives users' connections over that link"
    correct: true
    why: "A bind policy lets the connector's identity host the service, and it reaches out to the fabric instead of listening."
  - text: "The PoP opens a VPN tunnel into head office for each user"
    why: "That would need head office to accept connections; the overlay's point is that it doesn't."
  - text: "The HR application listens on a secret port that only the controller knows"
    why: "A hidden port is still an open port; dark services listen on none."
```

### Posture checks: is this device fit to connect?

An identity proves *who* is connecting: alice's certificate says the laptop is hers. It says nothing about the
state the laptop is in today. A **posture check** asks that second question. OpenZiti's documentation defines
posture checks as "environmental state (posture) that an endpoint must be in for a Service Policy to grant
access", checked "before and during access". Think of a building pass that opens the door only while you also
wear a hard hat: the pass is the identity, the hat is the posture.

OpenZiti supports five types:

| Type | What the device must show |
|---|---|
| OS / OS version | a given operating system, and optionally given versions of it |
| MAC address | a given hardware (MAC) address |
| MFA | that the user currently has a time-based one-time password (TOTP) second factor enabled |
| Multi process | that one or more named applications are running, such as an endpoint protection agent |
| Windows domain | membership of a given Windows domain |

A posture check is defined on its own, with role attributes like an identity's, and a service policy picks the
checks it needs in its `postureCheckRoles`, with the same `#attribute` syntax. In `sse-pop-ztna` that column is
empty: the lab defines none, so any enrolled identity with the `staff` attribute may dial (from the lab's
`ziti edge list service-policies`, trimmed):

```text
│ NAME    │ TYPE │ SEMANTIC │ SERVICE ROLES │ IDENTITY ROLES │ POSTURE CHECK ROLES │
│ hr-dial │ Dial │ AnyOf    │ #hr           │ #staff         │                     │
│ hr-bind │ Bind │ AnyOf    │ #hr           │ #connectors    │                     │
```

The device reports its own state. When the tunneler lists its services, the controller answers with **posture
queries**, the checks each service needs; the software development kit (SDK) inside the tunneler collects the
answers on the device and sends them as **posture responses**. The checks are evaluated "as events are
encountered rather than on a fixed polling interval", and once a check fails, "access restrictions begin
immediately". The MFA check is the one exception: it allows grace periods when the device locks, unlocks or
wakes before it starts to fail.

Two consequences follow. First, a posture check is only as good as the agent that answers it: the controller
judges what the device's own software reports. Treat it as one more signal beside managing the devices, not a
replacement for that. Second, OpenZiti grants a service if *any one* of the policies that cover it passes. Its
documentation gives the trap as an example: add a second Dial policy for the same service and users with no
posture checks, and the client "will always have access, because the policy without Posture Checks will always
pass".

<details class="deeper"><summary>Going deeper: who checks the posture, the controller or the edge router</summary>

OpenZiti has two posture check systems, chosen by the kind of session the client signed in with. Both support
the same five types, and both are set up the same way, on the controller.

| | Legacy sessions | OIDC sessions |
|---|---|---|
| The client's token | a `zt-session` token | a JSON Web Token (JWT) bearer token |
| Where posture responses go | to the controller, through its REST API | to each edge router the client is connected to |
| Who evaluates them | the controller | each edge router, with check definitions synced from the controller |
| When access is enforced | on session create, and continuously | on dial or bind, and continuously |

The second design moves the decision next to the traffic: the router that carries alice's connection is the one
that cuts it when her laptop falls out of posture.

</details>

```show
title: A posture check on hr-app, and the moment it fails
text: "Step through a policy that asks for a running endpoint protection agent: alice gets in while it runs, and loses access when it stops. This lab defines no posture checks: the check and its rule are examples."
simplifies: One Multi process check on hr-dial, evaluated at the controller (a legacy session); the posture queries and responses are shown as single frames.
stage:
  nodes:
    lap: {at: [80, 300], label: alice's laptop, kind: host}
    ctl: {at: [440, 60], label: controller}
    er: {at: [440, 300], label: edge router (PoP)}
    conn: {at: [760, 300], label: connector at hq}
    hr: {at: [940, 300], label: HR application, kind: server}
  links:
    - {lap-ctl: sign-in}
    - {lap-er: overlay}
    - {conn-er: dials out}
    - conn-hr
simulate:
  - caption: An administrator adds a Multi process check and lists it in hr-dial's posture check roles. Staff may now dial hr-app only from a device where the endpoint protection agent runs.
    ports: {ctl:lap: {text: "hr-dial + process check", tone: info}}
  - caption: alice's tunneler lists its services. The controller answers with hr-app and a posture query, is the agent's process running?
    send:
      - {from: lap, to: ctl, label: "list services", color: "#1c7ed6"}
      - {from: ctl, to: lap, label: "posture query: process", color: "#1c7ed6", at: 0.8}
  - caption: The SDK in her tunneler looks on the laptop, finds the process, and sends a posture response. The check passes.
    send:
      - {from: lap, to: ctl, label: "posture response: running", color: "#2b8a3e"}
    ports: {ctl:lap: {text: "posture: pass", tone: ok}}
  - caption: Her dial to hr-app goes through the edge router and the connector, as before.
    send:
      - {path: [lap, er, conn, hr], label: "dial hr-app", color: "#2b8a3e"}
  - caption: The endpoint protection agent stops. The tunneler reports the change as it happens, and the check fails.
    send:
      - {from: lap, to: ctl, label: "posture response: stopped", color: "#c92a2a"}
    ports: {ctl:lap: {text: "posture: fail", tone: bad}}
  - caption: In the end access to hr-app is restricted at once, not at the next poll, and stays so until the device is back in posture. Her certificate is still valid; only the device's state changed.
    ports: {lap:er: {text: "hr-app: no access", tone: bad}}
```

```quiz
question: "hr-dial requires a posture check that alice's laptop fails. A colleague adds hr-dial-test, Dial, #hr to #staff, with no posture checks, to test something. What happens to alice?"
choices:
  - text: "She can reach hr-app again: one passing policy is enough, and the new one always passes"
    correct: true
    why: "OpenZiti grants a service if any policy covering it passes; a policy with no posture checks has nothing to fail."
  - text: "She still can't: the stricter policy wins"
    why: "Policies don't combine to the strictest; any passing policy grants access, so the check is bypassed."
  - text: "Both policies are refused as a conflict"
    why: "Several policies may cover the same service and identity; the controller accepts them and grants access through whichever passes."
```

## Shape 2: an identity-aware proxy

### The pieces

An identity-aware proxy is a reverse proxy with a sign-in step. Pomerium describes itself as "an open source
identity-aware proxy built around the principles of BeyondCorp and zero trust", which "centralizes access
policy without requiring client software". Its documentation splits the work into four services:

| Service | What it does |
|---|---|
| Proxy | receives each request and routes it to the application, after the other services agree |
| Authentication | sends the user to the identity provider to sign in, and keeps a session for them |
| Authorization | checks every request against the route's policy, using the claims from the sign-in |
| Databroker | keeps the session state the others share |

The application is reachable only from the proxy. The proxy is the one public name, and every request through
it is decided on its own.

### Signing in with OpenID Connect

The proxy doesn't check passwords itself. It uses **OpenID Connect (OIDC)**, "a simple identity layer on top of
the OAuth 2.0 protocol", and the identity provider (IdP) does the checking. It would be one such as Keycloak, which the
Identity area teaches. Pomerium's documentation says it "uses the OAuth 2.0 and OIDC protocols to integrate
with your IdP". This lesson says only what the proxy relies on; `sso-reading-oauth-oidc` explains the protocol
itself.

The OpenID Foundation published OpenID Connect in February 2014, as the third generation of OpenID
([Wikipedia: OpenID](https://en.wikipedia.org/wiki/OpenID)). The split of jobs is what matters to a proxy: the
provider proves who the user is, and every application that trusts the provider, the proxy included, never sees
a password.

1. The browser asks the proxy for the application. There is no session yet, so the proxy redirects the browser
   to the identity provider.
2. The user signs in there (password, a second factor, whatever the provider asks). The provider redirects the
   browser back to the proxy with a one-time **authorization code**.
3. The proxy exchanges the code for tokens by calling the identity provider directly. OIDC's Authorization Code
   Flow returns the code to the client, "which can then exchange it for an ID Token and an Access Token
   directly". The tokens never pass through the browser.
4. The proxy checks the **ID token**, the signed statement "this user signed in": who issued it (`iss`), who it
   is about (`sub`), who it is for (`aud`, which must contain the proxy's own client id) and when it expires
   (`exp`). OIDC requires that the issuer the proxy expects "MUST exactly match" the token's `iss`.
5. The proxy reads the token's claims, the facts the provider asserts about the user, and keeps a session so
   the user isn't sent to sign in on every request.

A group membership is one of those claims, but not a standard one: OpenID Connect Core's standard claims are
name, email and similar, and a `groups` claim is something the identity provider is set up to add. The
examples here use groups such as `staff` and `contractors`.

```quiz
question: "Why does the identity-aware proxy exchange the authorization code with the identity provider directly, instead of reading tokens from the browser?"
choices:
  - text: "The tokens then never pass through the browser, and the proxy gets them straight from the provider it trusts"
    correct: true
    why: "In the Authorization Code Flow the browser carries only a one-time code; the ID token comes over the proxy's own connection to the identity provider."
  - text: "Browsers can't store tokens"
    why: "They can; the flow is chosen so that they don't have to hold the ID token at all."
  - text: "It saves the identity provider from checking the user's password"
    why: "The provider checks the password when the user signs in; the exchange comes after that."
```

### A policy per route

Pomerium's policy language decides each route with `allow` and `deny` rules, and "deny always takes precedence
over allow". A route that lets only staff in looks like this:

```yaml
allow:
  and:
    - claim/groups: staff
```

| Part | Meaning |
|---|---|
| `allow:` | the request may pass if what follows matches, and no `deny` rule matches |
| `and:` | every criterion in the list must match |
| `claim/groups: staff` | the signed-in user's `groups` claim contains `staff` |

Pomerium's documentation also says the Authorization service builds "security headers based on JWT claims",
which the proxy forwards to the application, so the application can know who the user is without signing them
in again.

```show
title: Two users, one proxied application
text: Step through a staff member signing in through the proxy, and a contractor refused at the same door.
simplifies: One route and one identity provider; the redirects are shown as single frames, and the session cookie isn't drawn. Example group names are used.
stage:
  nodes:
    br: {at: [80, 260], label: browser, kind: host}
    px: {at: [460, 260], label: proxy (Pomerium)}
    idp: {at: [460, 50], label: identity provider, kind: server}
    hr: {at: [860, 260], label: HR application, kind: server}
  links:
    - br-px
    - {br-idp: sign-in}
    - {px-idp: back channel}
    - px-hr
simulate:
  - caption: A staff member's browser asks for the HR application. The proxy has no session for it, so it redirects the browser to the identity provider.
    send:
      - {from: br, to: px, label: "GET hr.example", color: "#1c7ed6"}
      - {from: px, to: br, label: "redirect: sign in", color: "#1c7ed6", at: 0.8}
  - caption: The user signs in at the identity provider, which sends the browser back to the proxy with a one-time authorization code.
    send:
      - {from: br, to: idp, label: "sign in", color: "#1c7ed6"}
      - {from: idp, to: br, label: "code", color: "#1c7ed6", at: 0.8}
  - caption: The proxy exchanges the code for tokens directly with the identity provider, then checks the ID token's issuer, audience, expiry and signature.
    send:
      - {from: px, to: idp, label: "code", color: "#1c7ed6"}
      - {from: idp, to: px, label: "ID token", color: "#2b8a3e", at: 0.8}
  - caption: The token's groups claim contains staff, so the route's policy allows the request. The proxy forwards it with headers that name the user.
    send:
      - {path: [br, px, hr], label: "GET / + identity", color: "#2b8a3e"}
    ports: {px:hr: {text: "staff: allowed", tone: ok}}
  - caption: A user in the contractors group signs in the same way and gets a valid token. Its claims don't match the policy, so the proxy shows a refusal page and the application never sees the request.
    send:
      - {from: br, to: px, label: "GET hr.example", color: "#c92a2a", drop: "policy: not staff"}
    ports: {px:hr: {text: "contractors: denied", tone: bad}}
```

The same story is in `sse-pop-ztna-proxy`'s own run. There a scripted browser, `pyite-sso-walk`, signs in as a
user and prints each request; `dave` is in the `contractors` group and `alice` in `staff`. You run these on the
lab's `home` node; here only the walk's last line is shown.

```show
title: Signed in is not let in, in sse-pop-ztna-proxy
text: Step through dave and alice against the same route, before and after its policy names a group.
simplifies: Only the walk's final line is shown; the eight requests of each sign-in (redirects, Keycloak's form, the code) are in the lab. The command is shortened with … where it repeats.
scene:
  type: terminal
  host: "home"
  prompt: "#"
  from: "sse-pop-ztna-proxy captures, Pomerium v0.34.4, Keycloak realm harbor"
simulate:
  - caption: "The route's policy is authenticated_user: true. dave, a contractor, signs in at Keycloak and the proxy lets him through: 200 and the HR page."
    run:
      cmd: "pyite-sso-walk --cacert … --user dave --password … https://sse-pop--pop1--443.localhost:8081/"
      out: |
        final: 200 at https://sse-pop--pop1--443.localhost:8081/: Harbor HR: leave requests and payslips
      hl: {"final: 200": warn}
  - caption: "On pop1 the policy becomes claim/groups: staff, and Pomerium restarts. The walk runs again as dave, then as alice."
    run:
      cmd: "for u in dave alice; do pyite-sso-walk --cacert … --user $u … | tail -1; done"
      out: |
        final: 403 at https://sse-pop--pop1--443.localhost:8081/: 403 Forbidden
        final: 200 at https://sse-pop--pop1--443.localhost:8081/: Harbor HR: leave requests and payslips
  - caption: "dave signed in just as well as before, and his token was valid. His groups claim has no staff, so the proxy answers 403 itself; the HR application never sees the request."
    run:
      hl: {"final: 403": bad}
  - caption: "In the end alice's groups claim holds staff, so the same policy lets her through. Who is in staff is decided at Keycloak; what staff may open is decided at the proxy, per route."
    run:
      hl: {"final: 200 at https://sse-pop--pop1--443.localhost:8081/: Harbor HR: leave requests and payslips": ok}
```

### OpenID Connect, and where SAML fits

The other sign-in protocol you'll meet is **Security Assertion Markup Language (SAML) 2.0**, older and common in
enterprise and SaaS applications. Where OIDC hands the client a signed JSON Web Token, SAML hands it a signed
XML document called an assertion. `sso-reading-saml` teaches it, and compares the two point by point.

When they take sign-ins from an outside identity provider, both ZTNA shapes here speak the JSON Web Token side. Pomerium's identity provider documentation names OAuth 2.0
and OIDC, and no SAML. OpenZiti can let an outside identity provider sign users in to the overlay through an
**external JWT signer**: the controller accepts a JWT whose `iss` matches the signer's issuer and whose `aud`
matches its audience, if it hasn't expired, and matches one of its claims to an identity.

That doesn't shut out a company whose directory speaks only SAML. An identity provider in the middle can
translate: Keycloak, for one, secures applications with "OpenID Connect or SAML 2.0" and, under Identity
Brokering, can "authenticate with external OpenID Connect or SAML Identity Providers". The proxy speaks OIDC to
Keycloak; Keycloak speaks SAML to the company's own provider. The cost is one more system that every sign-in
depends on, and that must be as well guarded as the provider behind it.

```show
title: A SAML-only directory behind an OIDC proxy
text: Step through one sign-in where the proxy speaks OpenID Connect and the company's own identity provider speaks only SAML, with Keycloak brokering between them.
simplifies: The redirects through the browser are drawn as single hops; the session cookies and the SAML binding's details are left out. A design described from the products' documentation, not a lab run.
stage:
  nodes:
    br: {at: [80, 300], label: browser, kind: host}
    px: {at: [420, 300], label: proxy (OIDC)}
    kc: {at: [420, 60], label: Keycloak (broker), kind: server}
    saml: {at: [840, 60], label: company IdP (SAML), kind: server}
    hr: {at: [840, 300], label: HR application, kind: server}
  links:
    - br-px
    - {br-kc: OIDC}
    - {kc-saml: SAML}
    - {px-kc: back channel}
    - px-hr
simulate:
  - caption: The browser asks the proxy for the HR application. There's no session, so the proxy sends it to Keycloak with an OIDC authorization request.
    send:
      - {from: br, to: px, label: "GET hr.example", color: "#1c7ed6"}
      - {from: px, to: br, label: "redirect: OIDC", color: "#1c7ed6", at: 0.8}
  - caption: Keycloak doesn't hold the users' passwords here. It sends the browser on to the company's identity provider with a SAML AuthnRequest.
    send:
      - {from: br, to: kc, label: "OIDC auth request", color: "#1c7ed6"}
      - {path: [kc, saml], label: "SAML AuthnRequest", color: "#e8590c"}
  - caption: The user signs in at the company's provider, which returns a signed SAML assertion. Keycloak checks it and links it to a user of its own.
    send:
      - {path: [saml, kc], label: "SAML assertion", color: "#2b8a3e"}
  - caption: Keycloak now answers the proxy the OIDC way, a one-time code through the browser, then an ID token over the back channel.
    send:
      - {from: kc, to: br, label: "code", color: "#1c7ed6"}
      - {from: px, to: kc, label: "code → ID token", color: "#2b8a3e", at: 0.6}
  - caption: In the end the proxy decides on the ID token's claims as before, and forwards an allowed request. It never saw SAML; Keycloak translated.
    send:
      - {path: [br, px, hr], label: "GET / + identity", color: "#2b8a3e"}
    ports: {px:hr: {text: "allowed", tone: ok}}
```

```quiz
question: "The company's directory sits behind an identity provider that offers only SAML 2.0. You want Pomerium in front of the HR application. Which design works?"
choices:
  - text: "Put a broker such as Keycloak between them: OIDC to the proxy, SAML to the company's provider"
    correct: true
    why: "Pomerium integrates with identity providers over OAuth 2.0 and OIDC; a broker that speaks both protocols translates the sign-in."
  - text: "Configure Pomerium to accept SAML assertions directly"
    why: "Pomerium's identity provider documentation names OAuth 2.0 and OIDC, not SAML; the proxy reads ID tokens."
  - text: "Give the proxy its own user list with passwords, and skip the identity provider"
    why: "Then the proxy keeps a second set of passwords, with no second factor or group changes from the directory: the identity provider's whole job, done worse."
  - text: "Use an OpenZiti external JWT signer to read the SAML assertions instead"
    why: "An external JWT signer accepts JSON Web Tokens, checked by issuer and audience; a SAML assertion is XML, so it would need the same broker."
```

### Beyond the browser

A proxy is at its best with web applications: a browser is the only client needed. Other protocols need more.
Pomerium tunnels them with HTTP's `CONNECT` method, the one `sse-reading-web-gateway` explained, and the user
runs Pomerium's command-line or desktop client to open the tunnel. At that point the "nothing installed" benefit
is gone, and the choice between the shapes is closer.

## Which shape for which application

| Question | Broker overlay | Identity-aware proxy |
|---|---|---|
| What can it carry? | any service a tunneler can intercept by address or name and port, TCP or UDP | web applications with no client; other protocols through its own client |
| What's on the user's device? | the tunneler (an agent) | a browser |
| Unmanaged and partner devices | hard: each needs the agent and an enrolled identity | easy: anyone the identity provider can sign in |
| What it knows about the device | what the agent's posture checks report | little; SP 800-207 notes the portal sees a device only while it's connected |
| Inbound ports at the application's site | none: the connector dials out | none to the application; the proxy itself must be reachable |
| Where identity comes from | the overlay's own certificates, which can be tied to an outside identity provider | the company's identity provider, on every sign-in |

A rule of thumb that follows: a web application used by staff and partners from their own devices suits the
proxy; an administrative service (SSH, a database, a legacy TCP or UDP application) used from managed laptops
suits the overlay. The two also combine: in `sse-pop-ztna-proxy` the proxy itself is a client of the overlay,
the identity `pop1-proxy` with a Dial policy of its own, so browser users need no agent and head office still
opens no inbound port.

```show
title: Four applications, four choices
text: Step through four applications, and which row of the comparison decides each one.
simplifies: Each row names only the deciding reason; a real choice also weighs cost, the products a company already runs, and what its devices allow.
scene:
  type: table
  from: "this lesson's comparison table; sse-pop-ztna and sse-pop-ztna-proxy configs"
tables:
  choices:
    columns: [application, users and devices, shape, deciding reason]
    rows: []
simulate:
  - caption: "The HR web application, for staff and a partner's staff on their own laptops. A browser is all they need, and you can't install agents on devices you don't manage."
    tables: {choices: {set: [[HR web app, "staff, partners; own laptops", identity-aware proxy, browser only]]}}
  - caption: "SSH to twenty servers, for administrators on managed laptops. SSH isn't a web protocol, and an agent can report posture on a managed laptop."
    tables: {choices: {set: [[SSH to servers, admins; managed laptops, broker overlay, "any TCP, posture checks"]]}}
  - caption: "A legacy application over UDP, from managed laptops. The overlay's tunneler intercepts UDP as well as TCP; the proxy would need its own client too."
    tables: {choices: {set: [[legacy UDP app, staff; managed laptops, broker overlay, UDP needs an agent anyway]]}}
  - caption: "The HR application in sse-pop-ztna-proxy: Pomerium signs users in, then reaches the application as the overlay identity pop1-proxy."
    tables: {choices: {set: [[HR app in the lab, browser users, "both: proxy over overlay", "no agent, no inbound port"]]}}
    mark: {choices: {HR app in the lab: ok}}
  - caption: "Outcome: the protocol and who manages the device decide most cases. Where both matter, the proxy can sit on the overlay, as in the lab."
```

```quiz
question: "In `sse-pop-ztna-proxy`, Pomerium reaches the HR application through the overlay, as the identity `pop1-proxy`. What does a company gain from that over a proxy with a plain network route to head office?"
choices:
  - text: "Head office still opens no inbound port, and the proxy's access is one Dial policy that can be revoked on its own"
    correct: true
    why: "The connector keeps dialing out; the proxy is an overlay client like alice's laptop, so cutting it off is one policy to delete."
  - text: "Users no longer need to sign in, because the overlay already knows them"
    why: "The overlay knows the proxy's identity, not the users'. Users still sign in at the identity provider through the proxy."
  - text: "The proxy can now carry SSH without a client on the laptops"
    why: "The protocol between the user and the proxy is unchanged; non-HTTP protocols still need Pomerium's client."
```

## What CASB and DLP do

These two parts of SSE have no lab, because both need what an offline lab can't have: real software-as-a-service
(SaaS) accounts with real data in them.

**A CASB** watches and controls how staff use SaaS applications. The standard from `sse-primer`, Mplify 117.1,
defines it as three functions together: an identity check for supported applications, a "Data Integrity" check
that decides whether the actions taken inside them (create, delete, download, share) are allowed, and a proxy. It
gives examples such as blocking downloads of certain content or letting a user only read. A CASB works in one of
two places:

- **On the path**, as a proxy, like the web gateway: it sees the user's actions as they happen and can block
  them, but only for traffic that passes it.
- **Through the application's API**: it asks the SaaS provider what happened in the account. Microsoft's
  documentation for its product says its connectors "use the APIs of app providers", and also that each provider
  has "its own framework and API limitations". It sees activity from any device, but after the fact, and only
  what the provider's API exposes.

The same Microsoft page shows what "after the fact" means in practice. Its connector is "deployed with system
admin privileges" in the company's account at the provider; it scans users, groups, activities and files
periodically, and its data scan runs every 12 hours plus a real-time scan "triggered each time a change is
detected". What it can do then depends on the provider: for some, quarantine a file or change its sharing; for
others, only report. And it sees only the accounts the company connected: a personal account at the same
provider is outside it.

```show
title: One shared file, seen two ways
text: Step through a file shared from the office through the PoP, and the same kind of share from a home PC that never passes it.
simplifies: One SaaS file service, one inline CASB at the PoP, one API connector; the sign-ins and the scan schedule are left out.
stage:
  nodes:
    ofc: {at: [80, 120], label: office laptop, kind: host}
    pop: {at: [420, 120], label: PoP (inline CASB)}
    saas: {at: [760, 260], label: SaaS file service, kind: server}
    home: {at: [80, 420], label: home PC, kind: host}
    api: {at: [760, 520], label: API connector, kind: server}
  links:
    - ofc-pop
    - pop-saas
    - {home-saas: direct}
    - {api-saas: provider API}
simulate:
  - caption: From the office, a user tries to share a customer list with an outside address. The request passes the PoP, the inline CASB reads the action, and its policy blocks external shares.
    send:
      - {from: ofc, to: pop, label: "share: external", color: "#c92a2a", drop: "policy: no external share"}
    ports: {pop:saas: {text: "blocked as it happens", tone: ok}}
  - caption: From home, another user shares a file the same way, straight to the provider. The PoP never sees it, so the inline CASB can't block it.
    send:
      - {from: home, to: saas, label: "share: external", color: "#e8590c"}
    ports: {home:saas: {text: "not on the path", tone: warn}}
  - caption: The API connector asks the provider for recent activity and changed files, and finds the share.
    send:
      - {from: api, to: saas, label: "activities, files", color: "#1c7ed6"}
      - {from: saas, to: api, label: "share by user, file", color: "#1c7ed6", at: 0.8}
  - caption: In the end the connector acts after the fact, where the provider's API allows it, for example by removing the outside share and raising an alert. The office share never happened; the home share happened and was undone.
    send:
      - {from: api, to: saas, label: "remove share", color: "#2b8a3e"}
    ports: {api:saas: {text: "undone after the fact", tone: info}}
```

```quiz
question: "Staff upload company files to *personal* accounts at a cloud storage provider, from office laptops. Which CASB placement can stop that as it happens?"
choices:
  - text: "Inline, at the PoP: the upload passes it, so it can be read and blocked before it completes"
    correct: true
    why: "Only the path sees an upload as it happens, whichever account it goes to (with TLS decryption, as for the web gateway)."
  - text: "An API connector to the provider"
    why: "A connector works in the accounts the company connected, with their admin rights; a personal account was never connected, and API actions come after the fact."
  - text: "Either: both see the same events"
    why: "Inline sees traffic that passes it, as it happens; an API connector sees the connected accounts, from any device, afterward."
```

**DLP** looks for confidential data leaving: card numbers, customer lists, documents marked secret. Mplify 117.1
defines it as a function that finds "confidential, sensitive, or important data" in a flow and prevents it from
being exfiltrated, whether intentionally or not. DLP needs to read content, so on the path it needs decryption
(`sse-reading-web-gateway`), and its rules need real data to tune: a rule that fires on every 16-digit number
could block every invoice; one that never fires protects nothing.

A real detector shows how rules avoid both. Microsoft Purview's definition of a credit card number asks for 14 to
19 digits that "must pass the Luhn test", a checksum every real card number satisfies, and must look like a major
card brand's numbers. A match alone is low confidence (65). It becomes high confidence (85) when, within 300
characters, there is also a keyword such as "card number" or "cvv2", or an expiry date. And it deliberately
doesn't flag "reserved credit card numbers, such as the ones financial institutions use for testing".

<details class="deeper"><summary>Going deeper: the Luhn test, worked</summary>

The Luhn test is a checksum: from the rightmost digit, double every second digit; where doubling gives 10 or
more, add its two digits (16 becomes 1 + 6 = 7); add everything up. The number passes if the total ends in 0.

Take `17893729974`, the worked example on Wikipedia's Luhn page. From the right, the digits doubled are 7, 9, 7,
9 and 7, giving 5 (from 14), 9 (from 18), 5, 9 and 5: 33. The others are 4, 9, 2, 3, 8 and 1: 27. 33 + 27 = 60,
which ends in 0, so it passes. Change the last digit to 5 and the total is 61: it fails. The test catches every
single mistyped digit and almost every swap of two neighboring digits, and it filters out most random numbers of
the right length (order numbers, invoice numbers) before a DLP rule even looks for keywords.

</details>

```show
title: Four documents through a card-number rule
text: Step through how a detector like Purview's grades four pieces of text, from no match to high confidence.
simplifies: One detector, Microsoft Purview's credit card number type, in a few words per cell; real policies combine many detectors and set their own thresholds.
scene:
  type: table
  from: "Microsoft Purview: Credit card number entity definition"
tables:
  rule:
    columns: [text found, Luhn test, keyword within 300, result]
    rows: []
simulate:
  - caption: "An invoice with a 16-digit order number. It has the right length but fails the Luhn test, so the detector doesn't match it."
    tables: {rule: {set: [[16-digit order number, fails, "-", no match]]}}
    mark: {rule: {16-digit order number: muted}}
  - caption: "A spreadsheet with a column of numbers that pass the Luhn test and look like a card brand's, and no keywords nearby."
    tables: {rule: {set: [[card-shaped numbers, passes, none, low confidence (65)]]}}
    mark: {rule: {card-shaped numbers: warn}}
  - caption: "An email: the same kind of number, with \"card number\" and an expiry date in the next line."
    tables: {rule: {set: [[number + keyword, passes, yes, high confidence (85)]]}}
    mark: {rule: {number + keyword: bad}}
  - caption: "A test document full of the numbers banks publish for testing. They pass the Luhn test, but the detector skips reserved test numbers."
    tables: {rule: {set: [[published test numbers, passes, yes, not flagged (reserved)]]}}
    mark: {rule: {published test numbers: muted}}
  - caption: "Outcome: the checksum drops random numbers, keywords raise confidence, and testing a rule with published test numbers proves nothing."
```

```quiz
question: "A team checks its new DLP policy by uploading a file full of the card numbers payment providers publish for testing. Nothing fires. What should they conclude?"
choices:
  - text: "Nothing yet: detectors such as Purview's skip reserved test numbers, so the test can't show whether the rule works"
    correct: true
    why: "Purview's definition says it doesn't flag reserved test numbers. A useful test needs made-up numbers that pass the Luhn test and look like a brand's, near the keywords the rule expects."
  - text: "The policy is broken, because test numbers pass the Luhn test"
    why: "They do pass, but the detector excludes them on purpose; their silence says nothing about real numbers."
  - text: "The policy works, because no real card data was in the file"
    why: "A rule that stays silent on a file built to trigger it hasn't been tested at all."
```

## What goes wrong and how you'd see it

- **"The HR app works from home but not from the branch."** The branch's traffic to the application takes
  another path (straight across the overlay, or through a firewall that doesn't allow the connector's network),
  or the laptop's tunneler intercepts the name only when it resolves through the overlay. Compare the path from
  both places.
- **Nobody can reach a service, and nothing has changed on the laptops.** The connector at head office lost its
  outbound connection to the routers. With no inbound ports, there is no other way in: check the connector first.
- **Sign-in loops, or the proxy rejects every token.** The issuer the proxy expects doesn't exactly match the
  token's `iss`, often because the identity provider is reached under two different names. OIDC requires an
  exact match.
- **A user still has access after leaving a group.** The proxy's session or the overlay's policy hasn't been
  refreshed. Find out how long sessions last and how a revocation reaches them.
- **A device that should fail its posture check still gets in.** Look for a second policy covering the same
  service and identity without the check: one passing policy is enough.

Each of these has a place where the healthy state is visible, and the labs show what healthy looks like. Know it
before something breaks, so a missing line stands out.

```show
title: Where healthy shows, in the two labs
text: Step through the first place to look for each symptom, and what the labs' own runs print when all is well.
simplifies: One healthy sign per symptom, trimmed from the labs' captured output; a real investigation looks at more than one.
scene:
  type: table
  from: "sse-pop-ztna and sse-pop-ztna-proxy captures"
tables:
  look:
    columns: [symptom, look first at, healthy shows]
    rows: []
simulate:
  - caption: "Nobody reaches hr-app: is the connector's outbound connection up? On hq, conntrack lists zconn's connections to pop1's port 3022 as ESTABLISHED."
    tables: {look: {set: [[nobody reaches hr-app, "hq: conntrack, port 3022", "ESTABLISHED to pop1:3022"]]}}
  - caption: "The controller's side of the same question: ziti edge list terminators shows hr-app with a terminator through router pop1."
    tables: {look: {set: [["nobody, controller view", "zctl: list terminators", "hr-app via pop1, edge"]]}}
  - caption: "One user can't reach hr-app: did her request reach the connector? zconn's log has a tunnel started line naming her identity."
    tables: {look: {set: [[one user refused, "zconn: journalctl -u ziti-host", "sourceIdentity=alice"]]}}
  - caption: "The proxy refuses a signed-in user: Pomerium's log has a 403 line and no envoy line to the application, so the policy decided, not the app."
    tables: {look: {set: [[proxy refuses user, "pop1: journalctl -u pomerium", "allow true, then envoy line"]]}}
  - caption: "In the end each symptom has one first place to look, and a known healthy line to compare with: a missing ESTABLISHED, terminator or allow line points to the broken piece."
```

```quiz
question: "Nobody can reach hr-app since this morning; the laptops haven't changed. On hq, conntrack shows no connection from zconn to port 3022. What do you check next?"
choices:
  - text: "The connector on zconn: whether its tunneler is running, and whether hq still lets it connect out to pop1"
    correct: true
    why: "Users reach the application only along the connector's outbound connection; with none to port 3022, the overlay has no way to hq."
  - text: "Open an inbound port on hq so pop1 can reach zconn"
    why: "The design needs no inbound port; opening one undoes the dark service and doesn't fix the connector."
  - text: "Re-enroll alice's laptop"
    why: "Every user is affected, and nothing changed on the laptops; the missing piece is at head office."
```

## Security lens

- **The identity provider is the key to every door.** Both shapes trust it, directly or through the identities
  it backs. Multi-factor sign-in, few administrators, and a log of every change to groups.
- **Enrollment tokens are secrets.** One-time and short-lived by design; deliver them apart from the device,
  and watch for enrollments you didn't expect.
- **The connector can reach what it can reach.** Give it a network path only to the applications it hosts; a
  connector on a flat network turns a revoked user's last session into a way to everything.
- **Posture checks have an off switch you may not see.** Any one passing policy grants a service, so review
  every policy that covers a service, not only the one with the checks.
- **A CASB's API connector holds admin rights to the SaaS account.** Microsoft's connector is deployed with
  system admin privileges; guard its credentials like the provider's own admin accounts.
- **Prefer group claims to user lists in policy.** A route that names groups changes when the directory changes;
  a route that names people needs editing each time someone leaves.
- **Defense in depth stays.** ZTNA controls the sessions through it. The application still needs its own
  sign-in and authorization, and the network around it still needs segmentation.

## Check your understanding

1. In the broker overlay, why can't an Internet scanner find the HR application, even though users at home
   reach it?

   <details class="deeper"><summary>Answer</summary>

   Nothing at head office listens for inbound connections. The connector dials out to the overlay's routers and
   receives users' connections over that outbound link, so there is no open port at head office to find.

   </details>

2. The proxy's policy allows `claim/groups: staff`. A user's token is valid and signed, but they still get a
   refusal page. What does that tell you?

   <details class="deeper"><summary>Answer</summary>

   Authentication worked; authorization didn't. The user signed in, but their `groups` claim doesn't contain
   `staff`, so no `allow` rule matched. Check their group membership at the identity provider, and that the
   provider is set up to put groups in the token.

   </details>

3. A partner's staff need one web application from their own laptops, and your administrators need SSH to
   twenty servers. Which shape would you give each, and why?

   <details class="deeper"><summary>Answer</summary>

   The proxy for the partner: a browser is all they need, and nothing has to be installed on devices you don't
   manage. The overlay for SSH: it carries any TCP service, the administrators' laptops are managed, and posture
   checks can require their state.

   </details>

4. Why does an API-based CASB see a file shared from a home PC that never passed the PoP, and why can't it stop
   the sharing?

   <details class="deeper"><summary>Answer</summary>

   It asks the SaaS provider what happened in the account, so it sees every change wherever it came from. But it
   learns of it after the fact, through the API, so it can undo or report the share, not prevent it as it
   happens.

   </details>

5. alice's certificate is valid, but she loses hr-app the moment her endpoint protection agent stops. Why did
   the identity not save her, and why should the company still manage her laptop?

   <details class="deeper"><summary>Answer</summary>

   The identity says who she is; the posture check says what state her device is in, and it is checked as
   events arrive, so a failed check restricts access at once. The answers come from the tunneler on her own
   laptop, so the check is only as trustworthy as that software: managing the device is what keeps the answers
   honest.

   </details>

## Where you'll see this

- `sse-pop-ztna`: an OpenZiti connector at head office dials out; a laptop on the "Internet" reaches only the
  application its identity allows, not the server beside it.
- `sse-pop-ztna-proxy`: Pomerium at the PoP signs users in at Keycloak and lets only one group through to the same
  application; a contractor who signs in successfully still gets a refusal page.
- `sse-troubleshooting`: the HR application that stops working from home after the connector is rebuilt.
- `security-reading-zero-trust`: ZTNA against a remote-access VPN, the policy engine and the enforcement point.
- `wan-reading-overlay-control`: one-time tokens and the moment they matter, for SD-WAN edges.
- `sse-primer`: where ZTNA sits beside the other SSE parts.
- `sso-reading-oauth-oidc`: OpenID Connect itself, the protocol the proxy signs users in with.
- `sso-reading-saml`: SAML 2.0, and how it compares with OpenID Connect point by point.
- `sso-web-saml`: an application that signs in with SAML at the same kind of identity provider, Keycloak.

## Reference

- R. Ward and B. Beyer, [*BeyondCorp: A New Approach to Enterprise Security*](https://research.google/pubs/beyondcorp-a-new-approach-to-enterprise-security/), ;login:, Vol. 39, No. 6, 2014: the perimeter's problem and Google's answer (abstract)
- [Zero trust architecture (Wikipedia)](https://en.wikipedia.org/wiki/Zero_trust_architecture), History, citing J. Kindervag, "Build Security Into Your Network's DNA: The Zero Trust Network Architecture" (Forrester Research, November 2010) and the BeyondCorp paper: the term in 2010, BeyondCorp after Operation Aurora (2009)
- [Software-defined perimeter (Wikipedia)](https://en.wikipedia.org/wiki/Software-defined_perimeter), citing the Cloud Security Alliance's "Software Defined Perimeter (SDP) Specification v1.0" (April 2014) for the specification, and Refaey, Sallam and Shami (October 2019) for the "dark" infrastructure sentence
- [OpenID (Wikipedia)](https://en.wikipedia.org/wiki/OpenID), citing OpenID Connect Core 1.0, Appendix C: OpenID Connect published in February 2014 by the OpenID Foundation
- [OpenZiti: Policies](https://netfoundry.io/docs/openziti/learn/core-concepts/security/authorization/policies/overview): why Dial and Bind are separate; no identity is authorized without a service policy
- [NIST SP 800-207: Zero Trust Architecture](https://csrc.nist.gov/pubs/sp/800/207/final): §3.1.3 network infrastructure and software defined perimeters, §3.2.1 device agent and gateway, §3.2.2 enclave, §3.2.3 resource portal
- [OpenZiti overview](https://netfoundry.io/docs/openziti/intro) (the OpenZiti documentation moved from openziti.io to netfoundry.io; the old links redirect): controller, routers, edge clients; services, identities, policies; dark services; certificates for every identity; revocation
- [OpenZiti: Services](https://netfoundry.io/docs/openziti/learn/core-concepts/services/overview), [Config store](https://netfoundry.io/docs/openziti/learn/core-concepts/config-store/overview) (intercept configs), [Security](https://netfoundry.io/docs/openziti/learn/core-concepts/security/overview) (dial and bind, posture checks), [Enrollment](https://netfoundry.io/docs/openziti/learn/core-concepts/security/enrollment) (one-time tokens), [Zero trust models](https://netfoundry.io/docs/openziti/learn/core-concepts/zero-trust-models/overview) and [Network access](https://netfoundry.io/docs/openziti/learn/core-concepts/zero-trust-models/ztna) (where encryption ends, two public edge routers)
- [OpenZiti: Posture checks](https://netfoundry.io/docs/openziti/learn/core-concepts/security/authorization/posture-checks/overview): the five types, `postureCheckRoles`, posture queries and responses, evaluation as events arrive, any one passing policy grants access, legacy and OIDC enforcement
- [OpenZiti: External JWT signers](https://netfoundry.io/docs/openziti/learn/core-concepts/security/authentication/external-jwt-signers): outside identity providers, `iss`, `aud` and expiry checks, the claim matched to an identity
- [Pomerium: What is Pomerium?](https://www.pomerium.com/docs), [Architecture](https://www.pomerium.com/docs/internals/architecture) (the four services, security headers from claims), [Policy language](https://www.pomerium.com/docs/internals/ppl) (allow, deny, `claim/groups`), [Non-HTTP protocols](https://www.pomerium.com/docs/capabilities/non-http) (`CONNECT` tunnels with its client), [Identity providers](https://www.pomerium.com/docs/integrations/user-identity/identity-providers) (OAuth 2.0 and OIDC)
- [Keycloak Server Administration Guide](https://www.keycloak.org/docs/latest/server_admin/index.html): Keycloak features and concepts (OpenID Connect or SAML 2.0 for applications; identity brokering to external OpenID Connect or SAML providers)
- [OpenID Connect Core 1.0](https://openid.net/specs/openid-connect-core-1_0.html): §1 the identity layer on OAuth 2.0, §2 ID token claims (`iss`, `sub`, `aud`, `exp`), §3.1 Authorization Code Flow, §3.1.3.7 ID token validation (exact issuer match), §5.1 standard claims
- Mplify Alliance, [*Mplify 117.1*](https://www.mplify.net/resources/mplify-117-1-sase-service-attributes-and-service-framework-revision/): §7.9.7 DLP, §9.6.2.4 CASB (identity, Data Integrity and proxy functions)
- [Microsoft Learn: Connect apps with API connectors in Microsoft Defender for Cloud Apps](https://learn.microsoft.com/en-us/defender-cloud-apps/enable-instant-visibility-protection-and-governance-actions-for-your-apps): an API-based CASB, as an example: system admin privileges, periodic scans, the 12-hour and real-time data scans, abilities per provider
- [Microsoft Learn: Credit card number entity definition](https://learn.microsoft.com/en-us/purview/sit-defn-credit-card-number): a DLP detector: 14 to 19 digits, the Luhn test, keywords within 300 characters, confidence 85 and 65, reserved test numbers not flagged
- [Luhn algorithm](https://en.wikipedia.org/wiki/Luhn_algorithm): the checksum, the worked example `17893729974`, and that it detects all single-digit errors and almost all adjacent transpositions
