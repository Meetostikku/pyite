# Zero trust access through a broker overlay: OpenZiti

## Introduction

**The problem.** A remote-access virtual private network (VPN) puts a user's device on the company's network, and
a server that listens on a network can be found by anyone who scans it. Zero trust network access (ZTNA) gives a
user named applications and nothing else. Its first shape, a **broker overlay**, goes further: each user and each
application gets an identity in a private network of its own, and the application only dials out, so nothing at
head office listens for anyone to find.

**Where it came from.** The idea of a hidden server that only dials out comes from the Software Defined
Perimeter, a specification of the Cloud Security Alliance ([Wikipedia: Software-defined perimeter](https://en.wikipedia.org/wiki/Software-defined_perimeter));
`sse-reading-ztna` tells where it and the other shape of ZTNA came from. OpenZiti, the open-source overlay in
this lab, is an example of the shape, not the subject.

**Where this lab fits.** This is the eighth of the nine `sse-pop` labs, and the first on ZTNA: it builds the first
shape of `sse-reading-ztna`, with `pop1`, the point of presence (PoP) from `sse-pop-fwaas`, as the overlay's edge
router. The next lab, `sse-pop-ztna-proxy`, builds the second shape on the same overlay.

## Before you start

- `sse-reading-ztna`: the broker overlay, dark services, enrollment, dial and bind policies. This lab builds the
  first shape of that reading.
- `security-reading-zero-trust`: why access is given per application and per identity, not per network.
- `sse-pop-fwaas`: `pop1`, the provider's point of presence (PoP), which also runs the overlay's edge router here.

## Scenario

Head office has two private servers: the human resources (HR) application, where staff ask for leave and read their payslips, and
the payroll console next to it, for administrators only. Neither has a public address, and head office's edge,
`hq`, lets nothing in from the Internet that it didn't ask for. alice works from home some days and needs the HR
application, and nothing else.

Instead of a virtual private network (VPN) into head office, the company uses zero trust network access (ZTNA)
from its security provider, built from OpenZiti:

| Node | Role | Address |
|---|---|---|
| `zctl` | the OpenZiti **controller**, at a hosting provider: identities, services, policies and the overlay's own certificate authority (CA) | `198.51.100.14` |
| `pop1` | the PoP, also an OpenZiti **edge router**: it relays the overlay's connections, port 3022 | `198.51.100.2` |
| `zconn` | the **connector** at head office, a tunneler that will host the HR application for the overlay | `10.0.3.10`, behind `hq` |
| `app` | the HR application | `10.0.1.10`, port 80 |
| `nbr` | the payroll console | `10.0.2.10`, port 80 |
| `home` | alice's laptop at home, with a tunneler | `203.0.113.10` |

`pop1` joined the overlay when the lab started: it asked the controller for a one-time enrollment token, made its
own key and got its certificate. The controller's admin user and its password `Lab-Ziti-2026` are test values for
this lab only, and so is everything the lab enrolls.

## Concepts for this lab

### A service, and two kinds of permission

In OpenZiti a **service** is a named thing an identity may connect to, here `hr-app`. Two **configs** describe it to
the tunnelers (OpenZiti's "service configurations" page):

| Config | Type | Read by | Says |
|---|---|---|---|
| `hr-host` | `host.v1` | the hosting tunneler (`zconn`) | where to send the service's connections: `10.0.1.10`, Transmission Control Protocol (TCP) port 80 |
| `hr-intercept` | `intercept.v1` | a client tunneler | which name and port a client's tunneler may capture for it: `hr.harbor.ziti`, port 80 |

Permission comes in two kinds, which OpenZiti keeps apart because the identity that offers a service is rarely the
one that uses it (the "policies" page):

- a **Bind** policy says which identities may **host** a service;
- a **Dial** policy says which identities may **use** it.

Policies don't name identities one by one. They name **attributes** with a `#`: `#connectors` is every identity
that has the attribute `connectors`. So adding a second connector, or a second member of staff, is giving the new
identity its attribute, with no policy to edit. Two more policies say which routers identities and services may use;
this lab allows all of them (`#all`), since there is one router.

The starting point is closed. OpenZiti's policies page says each service "can be accessed only by the Identities
that are given access to it", and that without any service policies the network "will have no Identities
authorized to send traffic over the OpenZiti network" ([OpenZiti: policies](https://openziti.io/docs/learn/core-concepts/security/authorization/policies/overview)).
A forgotten policy therefore shows up as someone who can't connect, never as someone who can, which is the
opposite of a firewall rule left too wide.

### Enrollment: a one-time token, then a certificate

An identity is created on the controller, which gives a one-time token, a JSON Web Token (JWT). On the device,
`ziti edge enroll` makes a private key, sends a certificate signing request with the token, and gets a certificate
from the controller's CA. The token is then used up; the result is an identity file in JavaScript Object Notation (JSON) that holds the key and
the certificate, and the docs warn it is a permanent credential (the "enrolling" page). Every later connection to the
overlay is authenticated with that certificate (mutual Transport Layer Security (TLS), as in `sse-reading-ztna`).

### Nothing listens at head office

`zconn` opens connections **out**: to the controller (port 1280) to learn its services, and to the edge router on
`pop1` (port 3022) to offer the service. When a hosting tunneler offers a service on a router, the controller
records a **terminator**: "this service can be reached through this router" (the "services" page). A client's
connection is then carried to the router and down `zconn`'s own outbound connection. `hq`'s firewall needs no
inbound rule at all, which is the "dark service" of the reading.

The idea has a name and a history of its own (Introduction).
The problem it answers is simple: a server that listens can be found by anyone who scans for it, and then
attacked; a server that only dials out gives a scan nothing to find.

The data between the two tunnelers is encrypted end to end (the "connection security" page): the router relays it
without being able to read it. The last hop, from `zconn` to `app`, is plain traffic on head office's network.

### The client in proxy mode

This lab runs the tunneler in **proxy** mode: `ziti tunnel proxy hr-app:8080`. In this lab it listened on the
laptop's own port 8080, and a request to `http://127.0.0.1:8080/` reached the service `hr-app` (Part 3). The
`intercept.v1` name `hr.harbor.ziti` is for tunnelers in other modes, which this lab doesn't use; it describes
them no further.

## Part 1: describe the service and who may use it

```show
title: The controller learns hr-app and its two policies
text: Step through what Task 1 writes on zctl. Nothing crosses the network yet.
simplifies: The two router policies of Task 1 are left out; they allow every identity and service to use pop1.
stage:
  nodes:
    svc: {at: [460, 80], label: "service hr-app (#hr)"}
    conn: {at: [160, 300], label: "#connectors", kind: host}
    staff: {at: [760, 300], label: "#staff", kind: host}
  links:
    - {conn-svc: Bind}
    - {staff-svc: Dial}
simulate:
  - caption: Two configs describe the service. host.v1 says where the connector sends its traffic (10.0.1.10:80); intercept.v1 says what a client captures (hr.harbor.ziti:80).
    links: {conn:svc: blocked, staff:svc: blocked}
  - caption: The service hr-app gets both configs and the attribute hr.
  - caption: hr-bind lets every identity with the attribute connectors host services with the attribute hr.
    links: {conn:svc: up}
  - caption: hr-dial lets every identity with the attribute staff use them. Nobody has either attribute yet, so nobody can do either.
    links: {staff:svc: up}
  - caption: "The payroll console gets its own service, payroll-console, hosted by #connectors too, with a Dial policy for #payroll-admins only."

```

**Task 1.** On `zctl`, log in and create the configs, the service and its policies:

```bash on:zctl
ziti edge login zctl:1280 -u admin -p Lab-Ziti-2026 -y
ziti edge create config hr-host host.v1 '{"protocol":"tcp","address":"10.0.1.10","port":80}'
ziti edge create config hr-intercept intercept.v1 '{"protocols":["tcp"],"addresses":["hr.harbor.ziti"],"portRanges":[{"low":80,"high":80}]}'
ziti edge create service hr-app --configs hr-host,hr-intercept -a hr
ziti edge create service-policy hr-bind Bind --service-roles '#hr' --identity-roles '#connectors'
ziti edge create service-policy hr-dial Dial --service-roles '#hr' --identity-roles '#staff'
ziti edge create config payroll-host host.v1 '{"protocol":"tcp","address":"10.0.2.10","port":80}'
ziti edge create service payroll-console --configs payroll-host -a payroll
ziti edge create service-policy payroll-bind Bind --service-roles '#payroll' --identity-roles '#connectors'
ziti edge create service-policy payroll-dial Dial --service-roles '#payroll' --identity-roles '#payroll-admins'
ziti edge create edge-router-policy all-routers --edge-router-roles '#all' --identity-roles '#all'
ziti edge create service-edge-router-policy all-services --edge-router-roles '#all' --service-roles '#all'
```

The payroll console gets a service of its own, `payroll-console` (attribute `payroll`), hosted by the same
connector but dialed only by identities with the attribute `payroll-admins`. Nobody has that attribute in this lab:
the service is there so you can show, in Part 3, that alice's identity may not use it. It needs no
`intercept.v1` config, because no client in this lab captures it.

`-y` accepts the controller's certificate on first login; the lab's controller made its own CA when it started.
Read back what you made:

```bash on:zctl
ziti edge list services; ziti edge list service-policies
```

```text
╭────────────────────────┬─────────────────┬────────────┬─────────────────────┬────────────╮
│ ID                     │ NAME            │ ENCRYPTION │ TERMINATOR STRATEGY │ ATTRIBUTES │
│                        │                 │ REQUIRED   │                     │            │
├────────────────────────┼─────────────────┼────────────┼─────────────────────┼────────────┤
│ 19IpE9baYKnrQBqEOH1YgA │ hr-app          │ true       │ smartrouting        │ hr         │
│ 4nDpajGQIeitJdjgR3lbei │ payroll-console │ true       │ smartrouting        │ payroll    │
╰────────────────────────┴─────────────────┴────────────┴─────────────────────┴────────────╯
results: 1-2 of 2
╭────────────────────────┬──────────────┬──────┬──────────┬───────────────┬─────────────────┬─────────────────────╮
│ ID                     │ NAME         │ TYPE │ SEMANTIC │ SERVICE ROLES │ IDENTITY ROLES  │ POSTURE CHECK ROLES │
├────────────────────────┼──────────────┼──────┼──────────┼───────────────┼─────────────────┼─────────────────────┤
│ 1InWSDzjCOnMu5ehUxk1bd │ payroll-bind │ Bind │ AnyOf    │ #payroll      │ #connectors     │                     │
│ 1cK61gLuaxrIi20KMyLHIw │ hr-dial      │ Dial │ AnyOf    │ #hr           │ #staff          │                     │
│ 1iPcMQZOAUEdKmeFJ5XeCG │ hr-bind      │ Bind │ AnyOf    │ #hr           │ #connectors     │                     │
│ 4WVLChsTIX54cAYCYmbheP │ payroll-dial │ Dial │ AnyOf    │ #payroll      │ #payroll-admins │                     │
╰────────────────────────┴──────────────┴──────┴──────────┴───────────────┴─────────────────┴─────────────────────╯
results: 1-4 of 4
```

### What happened

`ENCRYPTION REQUIRED true` is the end-to-end encryption of the Concepts, on by default. `smartrouting` is the
default way of choosing among several terminators, the cheapest first. `SEMANTIC AnyOf` means an identity matches if
it has any of the listed attributes. The empty last column is where checks on the device itself
(its operating system, a running process) would go; this lab has none. The router `pop1` is in the list of edge
routers, online, since the lab started (`ziti edge list edge-routers`):

```text
│ ID        │ NAME │ ONLINE │ ALLOW TRANSIT │ COST │ ATTRIBUTES │
├───────────┼──────┼────────┼───────────────┼──────┼────────────┤
│ y-Nf4nuIo │ pop1 │ true   │ true          │    0 │            │
╰───────────┴──────┴────────┴───────────────┴──────┴────────────╯
results: 1-1 of 1
```

```quiz
question: "Why are Bind and Dial separate policies?"
choices:
  - text: "The identity that hosts a service is usually not one that uses it, so who may offer it and who may reach it are granted apart"
    correct: true
    why: "OpenZiti's policies page gives that reason. A connector may host hr-app; staff may only dial it."
  - text: "Bind is for TCP and Dial is for UDP"
    why: "Both apply to any service; the protocols are in the service's configs."
  - text: "Dial policies are checked by the router and Bind policies by the connector"
    why: "The controller checks both, when an identity asks to dial or to bind."
```

## Part 2: the connector at head office

```show
title: zconn enrolls and offers hr-app, dialing out only
text: Step through Task 2. Every connection starts at zconn; nothing reaches hq from outside.
simulate:
  - caption: An admin creates the identity hq-connector with the attribute connectors, and gets its one-time token (a JWT).
    send:
      - {path: [zconn, hq, inet, zctl], label: "create identity", color: "#1c7ed6"}
  - caption: zconn enrolls. It makes its own key, sends a signing request with the token, and gets a certificate from the controller's CA.
    send:
      - {path: [zconn, hq, inet, zctl], label: "enroll (JWT + CSR)", color: "#1c7ed6"}
      - {path: [zctl, inet, hq, zconn], label: "certificate", color: "#2b8a3e", at: 1.5}
    ports: {hq:eth4: {text: "out only", tone: ok}}
  - caption: The tunneler starts, learns from the controller that it may host hr-app, and dials out to the edge router on pop1, port 3022, to offer it.
    send:
      - {path: [zconn, hq, inet, pop1], label: "bind hr-app", color: "#2b8a3e"}
  - caption: The controller records a terminator, hr-app through pop1. The connection stays open, so pop1 can reach zconn back along it.
    ports: {pop1:eth1: {text: "terminator", tone: ok}}
```

**Predict.** After Task 2, does `hq`'s firewall need a rule that lets `pop1` in?

**Task 2.** On `zconn`, create the connector's identity, enroll it, and start the hosting tunneler:

```bash on:zconn
mkdir -p /etc/ziti && cd /etc/ziti
ziti edge login zctl:1280 -u admin -p Lab-Ziti-2026 -y
ziti edge create identity hq-connector -a connectors -o hq-connector.jwt
ziti edge enroll hq-connector.jwt -o hq-connector.json
systemd-run --unit=ziti-host ziti tunnel host -i /etc/ziti/hq-connector.json
```

| Command | Meaning |
|---|---|
| `ziti edge create identity hq-connector -a connectors -o hq-connector.jwt` | a new identity with the attribute `connectors`; its one-time token goes to the file |
| `ziti edge enroll hq-connector.jwt -o hq-connector.json` | use the token once: make a key, get the certificate, write the identity file |
| `ziti tunnel host -i …` | the tunneler in host mode: host every service this identity may bind |
| `systemd-run --unit=ziti-host` | run it as a service of its own, so it keeps running; `journalctl -u ziti-host` shows its log |

In a real deployment the admin creates the identity on the controller and hands only the token to the device; the
lab does both on `zconn` to keep the steps together. After a few seconds, on `zctl`:

```bash on:zctl
ziti edge list terminators; ziti edge list identities
```

```text
╭────────────────────────┬─────────────────┬────────┬─────────┬────────────────────────┬──────────┬──────┬────────────┬──────────────╮
│ ID                     │ SERVICE         │ ROUTER │ BINDING │ ADDRESS                │ IDENTITY │ COST │ PRECEDENCE │ DYNAMIC COST │
├────────────────────────┼─────────────────┼────────┼─────────┼────────────────────────┼──────────┼──────┼────────────┼──────────────┤
│ 5Eq04qzrPrMeJQYNHUjTMx │ hr-app          │ pop1   │ edge    │ 5Eq04qzrPrMeJQYNHUjTMx │          │    0 │ default    │            0 │
│ 5jbSx3ndKfjwpv5Px9Elr6 │ payroll-console │ pop1   │ edge    │ 5jbSx3ndKfjwpv5Px9Elr6 │          │    0 │ default    │            0 │
╰────────────────────────┴─────────────────┴────────┴─────────┴────────────────────────┴──────────┴──────┴────────────┴──────────────╯
results: 1-2 of 2
╭───────────┬──────────────┬─────────┬────────────┬─────────────╮
│ ID        │ NAME         │ TYPE    │ ATTRIBUTES │ AUTH-POLICY │
├───────────┼──────────────┼─────────┼────────────┼─────────────┤
│ 8YDI9M-Xr │ hq-connector │ Default │ connectors │ Default     │
│ hIuGDOA91 │ admin        │ Default │            │ Default     │
│ uiHVBoFX. │ pop1         │ Router  │            │ Default     │
╰───────────┴──────────────┴─────────┴────────────┴─────────────╯
results: 1-3 of 3
```

### What happened

The first terminator says `hr-app` can be reached through router `pop1`, on the `edge` binding: through a
tunneler's connection to that router. The second is `payroll-console`'s: `hq-connector` hosts it too, because
`payroll-bind` also names `#connectors`. Hosting it doesn't let anyone use it; that is the Dial side, Part 3. `pop1` is an identity too, of type `Router`: routers enroll the same way. And the answer
to the Predict: no. Every connection began at `zconn`, so `hq`'s firewall sees only its own outbound connections and
their replies (Part 3 shows its connection table).

```quiz
question: "An attacker scans hq's public address, 198.51.100.10, for open ports. What do they find for the HR application?"
choices:
  - text: "Nothing: hq answers no inbound connection, and the HR application has no public address or port"
    correct: true
    why: "The only way to the application is through the overlay, by an identity that may dial hr-app."
  - text: "Port 3022, the connector's port"
    why: "3022 is the edge router's port, on pop1. zconn only dials out to it."
  - text: "Port 80, forwarded to the HR application"
    why: "There is no port forward; hq drops everything new from the Internet."
```

## Part 3: alice at home

```show
title: alice reaches hr-app, and nothing else
text: Step through Task 3 and alice's first request.
simulate:
  - caption: alice's identity gets the attribute staff, so hr-dial covers it. Her laptop enrolls the same way zconn did.
    send:
      - {path: [home, inet, zctl], label: "enroll", color: "#1c7ed6"}
  - caption: Her tunneler in proxy mode listens on 127.0.0.1:8080. Her request there is carried to the edge router on pop1.
    send:
      - {path: [home, inet, pop1], label: "dial hr-app", color: "#2b8a3e"}
  - caption: pop1 sends it down zconn's own outbound connection. zconn hands it to the HR application, and the answer comes back the same way.
    send:
      - {path: [pop1, inet, hq, zconn], label: "hr-app", color: "#2b8a3e"}
      - {path: [zconn, hq, app], label: "GET /", color: "#e8590c", at: 1.2}
      - {path: [app, hq, zconn, hq, inet, pop1, inet, home], label: "Harbor HR", color: "#c2255c", at: 2.2}
  - caption: alice tries the payroll console's address directly. Her laptop has no route to head office's private addresses, and no service covers it.
    send:
      - {path: [home, inet], label: "→ 10.0.2.10", color: "#c92a2a", drop: "no route"}
  - caption: She tries hq's public address. hq drops it, and counts it.
    send:
      - {path: [home, inet, hq], label: "→ 198.51.100.10", color: "#c92a2a", drop: "inbound_dropped"}
```

**Task 3.** On `home`, create alice's identity with the attribute `staff`, enroll the laptop, and start the tunneler
in proxy mode:

```bash on:home
mkdir -p /etc/ziti && cd /etc/ziti
ziti edge login zctl:1280 -u admin -p Lab-Ziti-2026 -y
ziti edge create identity alice -a staff -o alice.jwt
ziti edge enroll alice.jwt -o alice.json
systemd-run --unit=ziti-proxy ziti tunnel proxy -i /etc/ziti/alice.json hr-app:8080
```

Then, as alice, try the HR application through the overlay, the payroll console directly, and head office's public
address:

```bash on:home
curl -s -m5 http://127.0.0.1:8080/
curl -s -m3 -o /dev/null -w "payroll=%{http_code}\n" http://10.0.2.10/
curl -s -m3 -o /dev/null -w "hq-public=%{http_code}\n" http://198.51.100.10/
```

```text
Harbor HR: leave requests and payslips
payroll=000
hq-public=000
```

The payroll try only shows the network: alice's laptop has no route to head office's private addresses, so it
would fail whatever her identity allowed. The overlay's own answer is on the controller. On `zctl`, read alice's
attributes, then ask `policy-advisor` about her and each service: it checks the pair against the service
policies and the routers both may use:

```bash on:zctl
ziti edge login zctl:1280 -u admin -p Lab-Ziti-2026 -y >/dev/null 2>&1; ziti edge list identities 'name="alice"' 2>&1 | grep '│ alice '; ziti edge policy-advisor identities alice payroll-console 2>&1; ziti edge policy-advisor identities alice hr-app 2>&1
```

Each answer starts with the same guide to the output format; it is cut here where `…` stands:

```text
│ F7M29o-lr │ alice │ Default │ staff      │ Default     │
…
Output format: STATUS: ID (ID ROUTERS) -> SVC (SVC ROUTERS) Common Routers: (ONLINE COMMON ROUTERS/COMMON ROUTERS) Dial: DIAL_OK Bind: BIND_OK. ERROR_LIST
-------------------------------------------------------------------------------
ERROR: alice (1) -> payroll-console (1) Common Routers: (1/1) Dial: N Bind: N 
  - No access to service. Adjust service policies.
…
OKAY : alice (1) -> hr-app (1) Common Routers: (1/1) Dial: Y Bind: N 
```

alice has one attribute, `staff`. For `hr-app` the advisor says `OKAY`: one router each, one in common and online,
and `Dial: Y` (from `hr-dial`), `Bind: N` (she may use it, not host it). For `payroll-console` the routers are
there too, but `Dial: N`: no Dial policy names `#staff` for it, only `#payroll-admins`. That is the overlay's
refusal, whatever the network would let through. (Without a service named, `policy-advisor identities alice`
listed only `hr-app` in this lab's run: the services she has some policy for.)

Look at it from head office. On `hq`, the drop counter and the connections to the overlay's ports:

```bash on:hq
nft list counter inet hq inbound_dropped; conntrack -L 2>/dev/null | grep -E "3022|1280" | head -4
```

```text
table inet hq {
	counter inbound_dropped {
		packets 3 bytes 180
	}
}
tcp      6 6 CLOSE src=10.0.3.10 dst=198.51.100.14 sport=33550 dport=1280 src=198.51.100.14 dst=198.51.100.10 sport=1280 dport=33550 [ASSURED] mark=0 use=1
tcp      6 431996 ESTABLISHED src=10.0.3.10 dst=198.51.100.2 sport=49326 dport=3022 src=198.51.100.2 dst=198.51.100.10 sport=3022 dport=49326 [ASSURED] mark=0 use=1
tcp      6 431991 ESTABLISHED src=10.0.3.10 dst=198.51.100.2 sport=49320 dport=3022 src=198.51.100.2 dst=198.51.100.10 sport=3022 dport=49320 [ASSURED] mark=0 use=1
tcp      6 95 TIME_WAIT src=10.0.3.10 dst=198.51.100.14 sport=47666 dport=1280 src=198.51.100.14 dst=198.51.100.10 sport=1280 dport=47666 [ASSURED] mark=0 use=1
```

And on `zconn`, its log for alice's request (`journalctl -u ziti-host --no-pager | grep "tunnel started"`; the line
is JSON; look for `sourceIdentity=alice`, `"msg":"tunnel started"`, and `src-remote`, the HR server it reached):

```text
Dec 25 02:07:08 zconn ziti[225]: {"circuitId":"16CMDPXU9RlIw0gpgp32Ym","dst-local":"zitiConn connId=2147483649 svcId= sourceIdentity=alice","dst-remote":"ziti-edge-router connId=2147483649, logical=ziti-sdk[router=tls:pop1:3022]","file":"github.com/openziti/ziti/v2/tunnel/tunnel.go:93","func":"github.com/openziti/ziti/v2/tunnel.Run","level":"info","msg":"tunnel started","src-local":"10.0.3.10:57614","src-remote":"10.0.1.10:80","time":"2026-12-25T02:07:08.202Z"}
```

### What happened

alice got the HR application, from home, with no VPN and no port open at head office. Her laptop could reach nothing
else at head office: the payroll console's address has no route from the Internet, and `hq`'s public address
answered nothing. The 3 dropped packets, 60 bytes each, are her one try at `198.51.100.10`: a TCP connection request and its
retries during `curl`'s 3 seconds.

Every entry in `hq`'s connection table starts at `zconn` (`src=10.0.3.10`) and goes out: to the controller on 1280
and to `pop1` on 3022. alice's request came in along one of those, as the log on `zconn` shows: the connection came
from the identity `alice`, and `zconn` opened its own connection to `10.0.1.10:80` for it. The HR application sees a
request from `zconn`, on head office's network: the hop the reading said to keep short.

```quiz
question: "alice's laptop is stolen. What do you do in the overlay, and what happens to her open connection to the HR application?"
choices:
  - text: "Delete the identity alice, or take away its attribute staff; OpenZiti says revoking access closes existing connections"
    correct: true
    why: "Access follows the identity and its attributes. The identity file on the laptop is useless once the controller no longer accepts it."
  - text: "Change hq's firewall to block her home address"
    why: "hq never sees her address: her traffic reaches head office through zconn's outbound connection."
  - text: "Nothing: the certificate is valid for a year"
    why: "The certificate is only half of it: the controller's identities and policies decide, and they can change at any time."
```

## Verify

```console
labctl check sse-pop-ztna
```

## Security lens

- The identity file (`alice.json`, `hq-connector.json`) is the credential. On a real laptop it belongs in the
  operating system's key store or a hardware token, not a file anyone with the disk can copy.
- The connector can reach everything on head office's network that `hq` lets it. Put it on its own segment and let
  it reach only the hosts its services name, or the overlay becomes a way into the rest of the network.
- `hr-dial` gives the whole `#staff` group the HR application. That is the right size for a leave-request page; the
  payroll console has its own service and a small group, `#payroll-admins`, and in a real deployment would add a
  posture check on the device.
- The controller is now the thing that must not fall: it holds every identity and policy. Keep its admin login off
  the Internet and its password out of scripts (this lab's is a test value).
- The token in `alice.jwt` is a secret until it is used. Send it to the user by a channel that isn't the one it
  protects, and keep its expiry short.

## Further consideration

1. Add a second connector, `hq-connector-2` with the attribute `connectors`. Which policy do you need to change?
   What would the controller's terminator list show, and what would happen to alice when one connector stops?
2. Two administrators need the payroll console from home, only from company laptops. Which identities get
   `payroll-admins`, which config would their tunnelers need, and which posture check would you add to
   `payroll-dial`?
3. Compare this lab with a VPN into head office: what can a stolen laptop reach in each, and what does the company
   have to keep open on the Internet?

## Reference

- [OpenZiti: services](https://openziti.io/docs/learn/core-concepts/services/overview): terminators and the `smartrouting` strategy (Part 1, Part 2)
- [OpenZiti: service configurations](https://openziti.io/docs/learn/core-concepts/config-store/overview): `host.v1` and `intercept.v1` (Concepts)
- [OpenZiti: policies](https://openziti.io/docs/learn/core-concepts/security/authorization/policies/overview): Dial and Bind, attributes and roles, why they are separate, no identity authorized without a service policy (Concepts, Part 1)
- [Software-defined perimeter (Wikipedia)](https://en.wikipedia.org/wiki/Software-defined_perimeter), citing the Cloud Security Alliance's "Software Defined Perimeter (SDP) Specification v1.0" (April 2014) and Refaey, Sallam and Shami (2019): the specification's origin (Introduction)
- [OpenZiti: enrolling](https://openziti.io/docs/learn/core-concepts/identities/enrolling): the one-time token, the key made on the device, the identity file as a permanent credential (Concepts, Part 2)
- [OpenZiti: connection security](https://openziti.io/docs/learn/core-concepts/security/connection-security): mutual TLS for the overlay's connections, end-to-end encryption of service data (Concepts)
- [OpenZiti: zero trust models](https://openziti.io/docs/learn/core-concepts/zero-trust-models/overview): where the encryption ends (Concepts)
- [NIST SP 800-207, Zero Trust Architecture](https://csrc.nist.gov/pubs/sp/800/207/final): access per resource and per session (Scenario)
- Lab runs on Dec 24 and 25, 2026: every output above (the policy tables, terminators and policy-advisor lines from the run of Dec 25)
