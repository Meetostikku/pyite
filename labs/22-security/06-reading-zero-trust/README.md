# Zero trust, SASE and SSE, candidly

"Zero trust" is on every security datasheet, and two newer acronyms, Secure Access Service Edge (SASE) and Security Service Edge (SSE),
are on most of the rest. Behind the marketing there's a sound idea and a set of real products, and it's worth being
able to tell them apart. This lesson explains the idea as the standards describe it, maps it onto
what you built in this module, says what the product categories bundle together, and ends with the
questions to ask before anyone buys any of it.

## Where the idea came from

The older design is the **perimeter model**, often called castle and moat: a strong firewall at the
edge, and everything inside trusted. A laptop in the office could reach most servers simply because
it was in the office. Remote staff used a Virtual Private Network (VPN), which put their laptop
"inside" too.

Two things broke that model. Attackers stopped attacking the moat: they phish someone already
inside, then move sideways (the threat model reading showed how). And the inside stopped being one
place: applications moved to clouds and software-as-a-service providers, and people work from home.

John Kindervag at the analyst firm Forrester named the alternative **zero trust** in 2010: no
packet is trusted because of where it comes from. Google rebuilt its own employee access that way,
published as BeyondCorp in 2014: staff reach internal applications from any network, through an
access proxy that checks the user and the device on every request, with no VPN. In 2020 the United
States National Institute of Standards and Technology (NIST) wrote the idea down as Special
Publication 800-207, *Zero Trust Architecture*, which is the reference most others now cite.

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
simplifies: The policy engine and administrator are one box, and one frame stands for a whole TLS session. Real products add an identity provider, device agents and many signals.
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
  - caption: Alice's laptop asks the proxy for the HR application. Nothing is reachable yet; the proxy is the only thing her laptop can talk to.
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

SP 800-207 describes three ways to deploy the idea, and real networks mix them:

- **Enhanced identity governance**: decisions driven mainly by user and device identity (the proxy
  above, 802.1X).
- **Microsegmentation**: small zones down to single workloads, each behind its own enforcement point
  (host firewalls, isolated ports, cloud security groups: the segmentation series).
- **Network infrastructure and software-defined perimeters**: an overlay that only builds a path
  after the decision (the products called ZTNA below).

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
| Cloud Access Security Broker (CASB) | sees and controls use of software-as-a-service applications | (new: it talks to the applications' Application Programming Interfaces, APIs) |
| ZTNA | per-application access, as above | the remote-access VPN |
| firewall as a service | a firewall in the provider's points of presence | the branch firewall |
| software-defined Wide Area Network (SD-WAN), SASE only | picks paths between sites and the cloud over several links | the branch router and its private lines |

The architecture is the same in all of them: every user's and every branch's traffic is sent, over
an encrypted tunnel, to the provider's nearest point of presence, inspected there, and sent on.

### The candid part

- **Your traffic goes through someone else's network.** To filter web traffic the provider usually
  decrypts it (Transport Layer Security, TLS, inspection), so it can read your users' sessions. That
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

```quiz
question: "Which statement about SASE and SSE is accurate?"
choices:
  - text: "They're analyst-defined market categories for network and security functions delivered from a provider's cloud"
    correct: true
    why: "Gartner coined both terms; no standard fixes what they must contain, so products differ."
  - text: "They're IETF standards that define how zero trust must be built"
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

- [NIST SP 800-207: Zero Trust Architecture](https://csrc.nist.gov/pubs/sp/800/207/final): tenets, policy engine, administrator and enforcement point, deployment approaches
- [Google: BeyondCorp, A New Approach to Enterprise Security (2014)](https://research.google/pubs/beyondcorp-a-new-approach-to-enterprise-security/): zero trust access without a VPN
- [CISA: Zero Trust Maturity Model](https://www.cisa.gov/zero-trust-maturity-model): the five pillars and how organisations progress
- [NCSC: Zero trust architecture design principles](https://www.ncsc.gov.uk/collection/zero-trust-architecture): a practical, vendor-neutral guide
