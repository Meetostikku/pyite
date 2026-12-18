# Zero trust, SASE and SSE, candidly

"Zero trust" is on every security datasheet. Two newer acronyms are on most of the rest: Secure
Access Service Edge (SASE) and Security Service Edge (SSE). Behind the marketing there's a sound idea
and a set of real products, and it's worth being able to tell them apart. This lesson:

- explains the idea as the standards describe it;
- maps it onto what you built in this module;
- says what the product categories bundle together;
- ends with the questions to ask before anyone buys any of it.

## Where the idea came from

The older design is the **perimeter model**, often called castle and moat: a strong firewall at the
edge, and everything inside trusted. A laptop in the office could reach most servers simply because
it was in the office. Remote staff used a Virtual Private Network (VPN), which put their laptop
"inside" too.

Two things broke that model. Attackers stopped attacking the moat: they phish someone already
inside, then move sideways (the threat model reading showed how). And the inside stopped being one
place: applications moved to clouds and software-as-a-service providers, and people work from home.

John Kindervag at the analyst firm Forrester named the alternative **zero trust** in 2010: no
packet is trusted because of where it comes from.

Google rebuilt its own employee access that way, and published it as BeyondCorp in 2014. Staff reach
internal applications from any network, with no VPN. An access proxy checks the user and the device
on every request.

In 2020 the United States National Institute of Standards and Technology (NIST) wrote the idea down
as Special Publication (SP) 800-207, *Zero Trust Architecture*. It is the reference most others now
cite.

## What NIST SP 800-207 actually says

The core is one sentence: no implicit trust is granted to a user or device based only on its
network location or who owns it. Access to each resource is decided **per session**, by a policy
that looks at who the user is, the state of the device, the resource asked for, and other context
(time, place, recent behaviour). In paraphrase, its tenets are:

1. Every data source and computing service is a resource, including small devices and cloud services.
2. All communication is secured, whatever the network it crosses. Being "inside" earns nothing.
3. Access is granted per session, with the least privilege the task needs.
4. Access is decided by a dynamic policy: identity, application, device state, and behavioural and
   environmental attributes.
5. The organisation monitors the integrity and security posture of every asset it owns.
6. Authentication and authorization are dynamic and strictly enforced before access is allowed,
   and checked again during it.
7. The organisation collects as much information as it can about assets, network and communications,
   and uses it to improve its policy.

Notice what's *not* there: no product, no protocol, no rule that the network stops mattering. The
document describes logical components and several ways to deploy them.

## The parts: decide, then enforce

SP 800-207 splits access into a decision and an enforcement:

```mermaid
flowchart LR
  U[user and device] -->|request| PEP[policy enforcement point]
  PEP -->|may this session go ahead?| PA[policy administrator]
  PA <--> PEN[policy engine: decides]
  PEN -.reads.-> D[identity provider, device posture, threat intelligence, logs]
  PA -->|allow this session, or end it| PEP
  PEP -->|only if allowed| R[resource]
```

- The **policy engine** decides: allow, deny, or end a session, from the policy and every signal it
  can read.
- The **policy administrator** carries the decision out: it tells the enforcement point to open or
  close the path, and hands out session credentials.
- The **policy enforcement point** sits in the data path and does what it's told.

You have already built each of these, at the port level, in the access control series:

| Zero trust part | In `security-access-control-*` | In the firewall series |
|---|---|---|
| policy engine | FreeRADIUS reading its users file and deciding accept or reject | you, writing the zone table |
| policy administrator | FreeRADIUS sending Access-Accept with a Virtual LAN (VLAN), or a Disconnect-Request | `nft -f` loading the rule set |
| policy enforcement point | sw1's locked port, opened by a static entry for one Media Access Control (MAC) address | fw's forward chain |
| signals | the user's credentials; a disabled account | the source address and port only |

The firewall series is the old model in this picture: its policy engine only sees addresses and
ports, and decides once, when the rule set is written. The 802.1X port is closer to zero trust: it
decides per session from an identity, and the Disconnect-Request ends a session that the policy no
longer allows. Zero trust products push that further: richer signals (is the laptop's disk
encrypted? is its antivirus running? did this user just log in from another continent?) and a
decision for each application, not each port.

```show
title: One request under a zero trust policy, then a revoked session
text: Step through how a decision and an enforcement point handle a user's request, and what happens when the device's state changes.
simplifies: The policy engine and administrator are one box, and one frame stands for a whole Transport Layer Security (TLS) session. Real products add an identity provider, device agents and many signals.
stage:
  nodes:
    laptop: {at: [40, 140], label: "alice's laptop", kind: host}
    pep: {at: [240, 140], label: "proxy · enforcement"}
    pdp: {at: [240, 20], label: "policy engine + admin"}
    hr: {at: [450, 60], label: "HR application", kind: host}
    db: {at: [450, 220], label: "database server", kind: host}
  links:
    - laptop-pep
    - pep-pdp
    - pep-hr
    - pep-db
simulate:
  - caption: Alice's laptop asks the proxy for the human resources (HR) application. Nothing is reachable yet; the proxy is the only thing her laptop can talk to.
    send:
      - {path: [laptop, pep], label: "GET hr.example", color: "#1c7ed6"}
  - caption: The proxy asks the policy engine. It checks alice's sign-in, her group (HR staff) and her laptop's posture report (disk encrypted, patched this week).
    send:
      - {path: [pep, pdp], label: "alice, laptop-17, hr?", color: "#1c7ed6"}
      - {path: [pdp, pep], label: "allow hr, 8 h", color: "#2b8a3e", at: 0.8}
  - caption: The proxy forwards the session to the HR application only. The database behind it isn't reachable from her laptop at all, from any network.
    ports: {pep:hr: {text: "alice: allowed", tone: ok}}
    send:
      - {path: [laptop, pep, hr], label: "session", color: "#e8590c"}
      - {path: [laptop, pep, db], label: "SYN :5432", color: "#c92a2a", at: 0.9, drop: "no policy for db"}
  - caption: An hour later the laptop's agent reports its antivirus has stopped. The policy engine changes its decision and tells the proxy to end the session, as the Disconnect-Request did on sw1.
    send:
      - {path: [pdp, pep], label: "revoke alice's sessions", color: "#c92a2a"}
    ports: {pep:hr: {text: "revoked", tone: bad}}
  - caption: Her next request is refused until the laptop is healthy again, from the office or from home alike.
    send:
      - {path: [laptop, pep], label: "GET hr.example", color: "#1c7ed6", drop: "device posture: failed"}
```

## How the policy engine decides: the trust algorithm

SP 800-207 §3.3 calls the policy engine's decision process the **trust algorithm**: "the brain" of
the design. It takes five kinds of input:

| Input | What it is | Example for alice |
|---|---|---|
| Access request | The resource asked for, plus facts about the requester: operating system version, application, patch level | the personnel application, from a browser on laptop-17 |
| Subject database | Who is asking: accounts, attributes, privileges, and in some designs past behaviour | alice, personnel team, signed in with multi-factor authentication (MFA) |
| Asset database and observable status | The known state of each device, compared with what the device reports now | laptop-17 is company-owned, disk encrypted, last patched 3 days ago |
| Resource requirements | The minimum the resource demands: authentication strength, location, data sensitivity | the personnel application needs multi-factor sign-in and a managed device |
| Threat intelligence | Feeds about current threats and suspect behaviour, often from a service | no alerts for laptop-17 |

**Two ways to combine them** (§3.3.1). A **criteria-based** algorithm is a checklist: access only if
*every* condition the resource sets is met. A **score-based** algorithm gives each input a value and
a weight, adds them into a confidence level, and grants access if the score is above the
resource's threshold. Below it, the request is denied *or given less*, for example read but not
write.

A worked example, with made-up weights:

| Signal, or the threshold | Points |
|---|---|
| multi-factor sign-in | 40 |
| managed device | 30 |
| patched within a week | 20 |
| usual country | 10 |
| threshold for the personnel application | 75 |

Alice from her laptop at home scores 100. The same sign-in from an unpatched laptop scores 80, and
still passes. From an unmanaged one it scores 70, and she gets read-only access instead. A checklist
would simply have refused the unmanaged laptop.

**Two ways to treat time.** A **singular** algorithm judges each request alone. It's fast, but an
attacker with stolen credentials who stays inside the user's normal permissions is never noticed.
A **contextual** algorithm remembers each subject's recent history, so a pattern that is unusual
for *this* user (hundreds of records at 03:00, from a new country) can trigger a fresh
authentication or a denial. SP 800-207 says a trust algorithm should ideally be contextual, but that
this may not always be possible with the components an enterprise has.

```show
title: A contextual decision, with a stolen password
text: Step through the same account making requests the policy engine judges against its history.
simplifies: One proxy and one policy engine; each frame stands for a whole request. The history check is described, not computed.
stage:
  nodes:
    laptop: {at: [40, 140], label: "alice's laptop", kind: host}
    attacker: {at: [40, 280], label: "attacker's PC", kind: host}
    pep: {at: [300, 200], label: "proxy · enforcement"}
    pdp: {at: [300, 40], label: policy engine}
    hr: {at: [600, 200], label: "HR application", kind: host}
  links:
    - laptop-pep
    - attacker-pep
    - pep-pdp
    - pep-hr
tables:
  "policy engine: alice":
    columns: [signal, value]
    rows:
      - [usual hours, "08:00-18:00"]
      - [usual device, laptop-17]
      - [records per day, about 40]
simulate:
  - caption: At 10:00 alice opens the HR application from laptop-17. Everything matches her history, so the request is allowed.
    send:
      - {path: [laptop, pep], label: "GET /records", color: "#1c7ed6"}
      - {path: [pep, pdp], label: "alice, laptop-17?", color: "#1c7ed6", at: 0.7}
      - {path: [pdp, pep], label: allow, color: "#2b8a3e", at: 1.4}
  - caption: At 03:00 someone signs in as alice with her phished password and multi-factor authentication (MFA) approval, from an unknown PC. A singular check of password and MFA alone would say yes.
    send:
      - {path: [attacker, pep], label: "GET /records?all", color: "#c92a2a"}
      - {path: [pep, pdp], label: "alice, unknown device?", color: "#1c7ed6", at: 0.7}
  - caption: The contextual engine compares the request with alice's history, finds an unknown device, an unusual hour and a bulk request, and refuses it. A real product might ask for a fresh sign-in instead and raise an alert.
    send:
      - {path: [pdp, pep], label: deny + alert, color: "#c92a2a"}
      - {path: [attacker, pep], label: "GET /records?all", color: "#c92a2a", at: 0.8, drop: "unusual for alice"}
```

The policy administrator then carries the result out (§3.3): it configures the enforcement points,
can pause a session to authenticate it again, and issues the command to end a connection after a
time-out, when the work is done, or because of a security alert.

SP 800-207 describes three ways to deploy the idea, and real networks mix them:

- **Enhanced identity governance**: decisions driven mainly by user and device identity (the proxy
  above, 802.1X).
- **Microsegmentation**: small zones down to single workloads, each behind its own enforcement point
  (host firewalls, isolated ports, cloud security groups: the segmentation series).
- **Network infrastructure and software-defined perimeters**: an overlay that only builds a path
  after the decision (the products called Zero Trust Network Access (ZTNA) below).

Under those approaches, SP 800-207 §3.2 sketches four ways to place the enforcement point, and
product categories map onto them:

| Deployment model (§3.2) | Where the enforcement point sits | Typical product or lab |
|---|---|---|
| Device agent and gateway | An agent on each company device, a gateway directly in front of each resource | ZTNA (below) with an endpoint agent; a host firewall per server |
| Enclave | The gateway at the edge of a group of resources, such as a data centre of legacy systems that can't run an agent | A ZTNA connector in front of a server segment |
| Resource portal | One gateway portal for a resource or a whole enclave; nothing installed on the client | A web access proxy, as in the first card above; good for personal devices and partners |
| Application sandboxing | Vetted applications run in compartments (virtual machines, containers) on the device, protected from the rest of it | Managed browsers or workspaces |

## ZTNA, against a VPN

**Zero Trust Network Access (ZTNA)** is the product category for remote access done this way. The
difference from a remote-access VPN is what the user gets after logging in:

| | Remote-access VPN | ZTNA |
|---|---|---|
| after login, the device can reach | a whole network (a subnet, then whatever the firewall allows) | named applications only |
| decided | once, at connect time | per application session, and re-checked |
| applications are | reachable on the internal network, often from every VPN user | not reachable at all except through the broker; a connector inside dials out to it |
| works for | anything over the Internet Protocol (IP) | mostly Transmission Control Protocol (TCP) and web applications; legacy protocols are harder |

Candidly: ZTNA is a real improvement for remote access to applications. But the connector inside
your network still needs a path to each application, so that path is still a network you design and
filter. And a user's laptop on the office network often still reaches servers directly; ZTNA only
fixes that if the office network is segmented too.

```show
title: After login, a VPN and ZTNA
text: Step through what the same compromised laptop can reach after logging in each way.
simplifies: One gateway box stands for the VPN concentrator or the ZTNA broker and its connector, and each step is one connection.
stage:
  nodes:
    laptop: {at: [40, 140], label: "laptop · compromised", kind: host}
    gw: {at: [240, 140], label: "VPN / ZTNA gateway"}
    hr: {at: [450, 40], label: "HR application", kind: host}
    db: {at: [450, 140], label: "database", kind: host}
    files: {at: [450, 240], label: "file server", kind: host}
  links:
    - laptop-gw
    - gw-hr
    - gw-db
    - gw-files
simulate:
  - caption: With a VPN, the laptop gets an address on the internal network. Its user needs the HR application, and reaches it.
    send:
      - {path: [laptop, gw, hr], label: "HR session", color: "#2b8a3e"}
  - caption: The malware on the laptop scans the network it's now on. Unless a firewall stops it, the database and the file server answer.
    send:
      - {path: [laptop, gw, db], label: "SYN :5432", color: "#c92a2a"}
      - {path: [laptop, gw, files], label: "SYN :445", color: "#c92a2a", at: 0.6}
  - caption: With ZTNA, the gateway is a broker. It forwards only the sessions the policy grants, here the HR application, and nothing else is reachable at all.
    ports: {gw:laptop: {text: "alice: HR only", tone: ok}}
    send:
      - {path: [laptop, gw, hr], label: "HR session", color: "#2b8a3e"}
      - {path: [laptop, gw], label: "SYN :5432", color: "#c92a2a", at: 0.8, drop: "no policy"}
```

## SASE and SSE: what's in the bundle

**Secure Access Service Edge (SASE)** was coined by the analyst firm Gartner in 2019 for networking
and security functions delivered together as a cloud service, close to the user. In 2021 Gartner
split off the security half as **Security Service Edge (SSE)**. Both are market categories, not
standards: no document says exactly what must be inside, and vendors define them to fit what they
sell. The usual parts:

| Part | What it does | Network function it moves into the provider's cloud |
|---|---|---|
| Secure Web Gateway (SWG) | filters users' web traffic by category, malware, data rules | the web proxy and its Uniform Resource Locator (URL) filter |
| Cloud Access Security Broker (CASB) | sees and controls use of software-as-a-service applications | (new: it talks to the applications' Application Programming Interfaces (APIs)) |
| ZTNA | per-application access, as above | the remote-access VPN |
| firewall as a service | a firewall in the provider's points of presence | the branch firewall |
| software-defined Wide Area Network (SD-WAN), SASE only | picks paths between sites and the cloud over several links | the branch router and its private lines |

The architecture is the same in all of them: every user's and every branch's traffic is sent, over
an encrypted tunnel, to the provider's nearest point of presence, inspected there, and sent on.

### The candid part

- **Your traffic goes through someone else's network.** To filter web traffic, the provider usually
  decrypts it (Transport Layer Security (TLS) inspection), so it can read your users' sessions. That
  is a privacy and legal question as much as a technical one.
- **Their outage is your outage.** When the provider's points of presence fail, users lose the
  Internet and every application behind ZTNA at once. Ask what happens then.
- **Latency moves.** A user near a point of presence is fine; one far from it takes a detour on every
  connection.
- **East-west traffic never sees it.** Traffic between two servers in your data centre, or two
  workloads in the same cloud network, doesn't go through the provider. Segmentation inside is still
  your job.
- **The identity provider becomes the crown jewel.** If every decision trusts one sign-in service, an
  attacker who takes that over (or a support desk that resets the wrong account) gets everywhere.
- **Moving is hard.** Policies, agents on every laptop and tunnels from every branch all speak one
  vendor's dialect.

None of these make the products bad. They make them a design decision with costs, like any other.

### What SP 800-207 itself warns about

The standard has its own list of threats to a zero trust architecture (§5), and it reads like the
candid part above written by the designers:

- **Subversion of the decision process (§5.1).** The policy engine and administrator approve every
  connection, so an administrator with access to their rules, or an attacker who compromises them,
  can grant access the policy never meant to.
- **Denial of service or network disruption (§5.2).** If the enforcement points or the policy engine
  can't be reached (a denial-of-service attack, a route hijack), nothing can connect. The mitigation it gives is
  replication in several locations, and it notes this reduces the risk without removing it.
- **Stolen credentials and insiders (§5.3).** Zero trust limits what a stolen account reaches; it
  doesn't stop an attacker who stays within that account's normal access. That is the case for
  contextual trust algorithms.
- **Visibility (§5.4) and stored information (§5.5).** Encrypted traffic hides what a session
  carries from network inspection, and the logs and policy the engine keeps become a valuable
  target themselves.
- **Proprietary formats (§5.6) and non-person entities (§5.7).** Components that only work with one
  vendor's data create lock-in, and automated agents that make decisions on the network become
  accounts to protect too.

The United States Cybersecurity and Infrastructure Security Agency (CISA) publishes a Zero Trust
Maturity Model (version 2.0) for measuring progress: five pillars, each moved through four stages,
*traditional*, *initial*, *advanced* and *optimal*. It is a useful way to say "we are here and
next we do this" without buying anything.

## Questions to ask before buying zero trust

1. Which resources does it protect, and which traffic never passes through it (east-west, server to
   server, operational technology)?
2. What signals does the policy engine actually use, and which of them does it get from our own
   systems?
3. Can it end a session that's already open when a signal changes? How fast?
4. Where is our traffic decrypted, by whom, and where are the logs kept?
5. What happens to users and branches when the service is down?
6. How do we leave: can we export the policy?

## What stays the network team's job

Zero trust moves some decisions from addresses to identities. It doesn't remove the network:

- **Segmentation and default deny** inside data centres, clouds and offices. Microsegmentation is one
  of SP 800-207's own deployment models.
- **Port and link security**: 802.1X on access ports and MACsec on links you don't control.
- **The paths to the enforcement points**: tunnels, connectors and their failover.
- **Logs and detection**: the policy engine needs signals, and the incident team still needs evidence.

## Seen in a running lab

In `security-access-control-radius-policy`, alice is logged in on `pc1` through 802.1X. The run
below changes the policy engine's mind and watches what the enforcement point does. First the
FreeRADIUS users file is changed so alice is rejected (Task 1). `pc1` is unaffected:

```text
pc1$ wpa_cli -i eth1 status
...
Supplicant PAE state=AUTHENTICATED
suppPortStatus=Authorized
...
pc1$ ping -c 2 -W 1 192.168.20.10
...
2 packets transmitted, 2 received, 0% packet loss, time 1039ms
```

The decision changed, but nothing told the enforcement point, so the session lives on. Then the
server, acting as policy administrator, sends a Disconnect-Request to `sw1`:

```text
radius$ echo 'User-Name = "alice", Calling-Station-Id = "02-00-00-00-00-10"' | radclient -x 192.168.10.2:3799 disconnect lab-das-secret
Sent Disconnect-Request Id 138 from 0.0.0.0:57727 to 192.168.10.2:3799 length 46
	User-Name = "alice"
	Calling-Station-Id = "02-00-00-00-00-10"
Received Disconnect-ACK Id 138 from 192.168.10.2:3799 to 192.168.20.10:57727 length 44
...
sw1$ tail -3 /var/log/port-auth.log
05:03:09 eth2 CTRL-EVENT-EAP-SUCCESS2 02:00:00:00:00:10
05:03:09 eth2 AP-STA-CONNECTED 02:00:00:00:00:10
05:03:39 eth2 AP-STA-DISCONNECTED 02:00:00:00:00:10

pc1$ ping -c 3 -W 1 192.168.20.10
...
3 packets transmitted, 0 received, 100% packet loss, time 2031ms
```

`sw1` closed the port 30 seconds after the session began, and `pc1` lost the network. When
`pc1` tried to log in again, the server's log recorded the new decision:

```text
radius$ grep -i alice /var/log/radius/radius.log
Wed Dec  9 05:03:09 2026 : Auth: (7) Login OK: [alice] (from client sw1 port 0 cli 02-00-00-00-00-10)
Wed Dec  9 05:03:45 2026 : Auth: (5)   Login incorrect: [alice] (from client sw1 port 0 via TLS tunnel)
...
```

That is the per-session model in this lesson, and its catch: a decision only reaches a live
session if the engine can push it to the enforcement point. Without the Disconnect-Request, alice
would have stayed connected until her next login.

## Check your understanding

1. Your company replaced its remote-access VPN with a ZTNA service. An auditor asks whether a
   compromised laptop *in the office* can reach the payroll database. What do you need to check?

   <details class="deeper"><summary>Answer</summary>

   Whether the office network can reach the database directly, without the ZTNA broker. ZTNA only
   controls the sessions that go through it. If office laptops and the database share a flat network,
   the answer is yes; it takes segmentation (a zone for payroll, default deny) to make it no.

   </details>

2. Map these to the zero trust parts: the switch port in the 802.1X lab, the FreeRADIUS users file,
   and the Disconnect-Request sent with `radclient`.

   <details class="deeper"><summary>Answer</summary>

   The switch port is the policy enforcement point. The users file is the policy the policy engine
   (FreeRADIUS) reads. The Disconnect-Request is the policy administrator telling the enforcement
   point to end a session the policy no longer allows.

   </details>

3. A score-based trust algorithm gives a request 70 points against a threshold of 75. What can the
   policy engine do besides deny it?

   <details class="deeper"><summary>Answer</summary>

   Grant less: SP 800-207 §3.3.1 gives the example of read access without write access. It could
   also ask for a stronger sign-in that would raise the score. A criteria-based algorithm has no
   such middle ground: a missed condition is a denial.

   </details>

4. Why does SP 800-207 list denial of service as a threat to zero trust in particular?

   <details class="deeper"><summary>Answer</summary>

   Every connection needs the policy engine's approval and passes an enforcement point. If an
   attacker or an outage takes those away, nothing connects, even between resources that are
   healthy. That is why enforcement points and the policy engine need redundancy, like any other
   core service.

   </details>

```quiz
question: "Which statement about SASE and SSE is accurate?"
choices:
  - text: "They're analyst-defined market categories for network and security functions delivered from a provider's cloud"
    correct: true
    why: "Gartner coined both terms; no standard fixes what they must contain, so products differ."
  - text: "They're Internet Engineering Task Force (IETF) standards that define how zero trust must be built"
    why: "No standards body defines SASE or SSE; NIST SP 800-207 describes zero trust without naming products."
  - text: "SSE is SASE with SD-WAN added"
    why: "It's the other way round: SSE is the security half, and SASE adds networking such as SD-WAN."
```

```quiz
question: "What is the main difference between a remote-access VPN and ZTNA?"
choices:
  - text: "ZTNA connects a user to named applications per session; a VPN puts the device on a network"
    correct: true
    why: "After a VPN login the device can try anything the network and firewall allow; ZTNA exposes only the applications the policy grants."
  - text: "ZTNA is encrypted and a VPN isn't"
    why: "Both encrypt the traffic between the device and the service."
  - text: "ZTNA removes the need for any network path to the application"
    why: "A connector or broker still needs a path to each application, and that path is still part of your network."
```

## Where you'll see this

- `security-access-control-dot1x` and `security-access-control-radius-policy`: a decision point
  (FreeRADIUS) and an enforcement point (sw1's locked port), and a session ended by policy.
- `security-segmentation-microsegmentation`: microsegmentation with a host firewall and isolated
  switch ports.
- `security-firewalls-zones`: zones and default deny, the network layer every zero trust design
  still relies on.
- `platform-cloud-vpc-security-groups`: enforcement points that the host can't change, in a cloud.

## Reference

- [NIST SP 800-207: Zero Trust Architecture](https://csrc.nist.gov/pubs/sp/800/207/final) (published August 2020), abstract, §2.1 tenets, §3 policy engine, administrator and enforcement point, §3.1 deployment approaches, §3.2.1–3.2.4 deployment models, §3.3 trust algorithm inputs, §3.3.1 criteria- versus score-based and singular versus contextual, §5.1–5.7 threats
- [Forrester, Kindervag, "No More Chewy Centers: Introducing the Zero Trust Model of Information Security" (September 2010)](https://www.forrester.com/report/No-More-Chewy-Centers/RES56682): the report that named zero trust
- [Network World, "SSE is SASE minus the SD-WAN"](https://www.networkworld.com/article/3652568/sse-is-sase-minus-the-sd-wan.html) and [Secure access service edge (Wikipedia)](https://en.wikipedia.org/wiki/Secure_access_service_edge): Gartner described SASE in 2019 and split off SSE in its 2021 SASE roadmap
- [Google: BeyondCorp, A New Approach to Enterprise Security (2014)](https://research.google/pubs/beyondcorp-a-new-approach-to-enterprise-security/): zero trust access without a VPN
- [CISA: Zero Trust Maturity Model](https://www.cisa.gov/zero-trust-maturity-model): version 2.0, five pillars, stages traditional, initial, advanced and optimal
- [NCSC: Zero trust architecture design principles](https://www.ncsc.gov.uk/collection/zero-trust-architecture): a practical, vendor-neutral guide
