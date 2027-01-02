# Zero trust and ZTNA, candidly

## Introduction

**What zero trust is.** "Zero trust" is on every security datasheet. Behind the marketing there's a
sound idea and a set of real products, and it's worth being able to tell them apart. This lesson:

- explains the idea as the standards describe it;
- maps it onto what you built in this module;
- compares the remote-access product built on it with a VPN;
- ends with the questions to ask before anyone buys any of it.

**Where it came from.** The next section, "Where the idea came from", tells how the perimeter model
broke and who named the alternative. The words themselves are older than that movement. Stephen Paul
Marsh used "zero trust", meaning no trust at all, in his April 1994 doctoral thesis at the
University of Stirling. The thesis builds a mathematical formalism for how software agents trust one
another, not a network design ([Marsh, 1994](https://hdl.handle.net/1893/2010)).

Google's version came from the problem its own network had. The BeyondCorp article, by Rory Ward
and Betsy Beyer in the December 2014 issue of ;login:, the magazine of the Advanced Computing
Systems Association (USENIX), states it in two sentences. Once a perimeter is breached, an attacker
has relatively easy access to the company's privileged intranet, and mobile and cloud use make the
perimeter ever harder to enforce. Google's answer was to remove the requirement for a privileged
intranet and move its corporate applications to the Internet
([Ward and Beyer, 2014](https://www.usenix.org/publications/login/dec14/ward)).

**Where this lesson fits.** The last reading of the Network security module, after the detection
series, and before `security-troubleshooting`. It builds on `security-reading-threat-model` for
lateral movement and `security-reading-authentication` for multi-factor sign-in.

## Before you start

No lab runs here. This lesson uses the module's labs as examples, so it reads best after them:

- the firewall labs, where a zone table with default deny decides what may cross;
- the access control labs, where an authentication server (FreeRADIUS) tells a switch to open or close a
  port;
- the segmentation labs, with host firewalls and isolated ports;
- the threat model reading, for lateral movement, and the authentication reading, for multi-factor
  sign-in.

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

Google rebuilt its own employee access that way, and published it as BeyondCorp in 2014 (see
Introduction). Staff reach internal applications from any network, with no VPN. An access proxy checks
the user and the device on every request.

The trade-off is that every application at Google now sits behind an access proxy and the checks it
makes, so those checks become what an attacker goes after. The zero trust standard's own list of threats, later in
this reading, starts with subverting that decision process.

In 2020 the United States National Institute of Standards and Technology (NIST) wrote the idea down
as Special Publication (SP) 800-207, *Zero Trust Architecture*. It is the reference most others now
cite.

```show
title: From castle and moat to a written standard
text: Step through the three dates in this section.
simplifies: "Three milestones; many vendors and agencies built on them in between."
scene:
  type: lanes
  from: "this section's sources: Forrester (2010), Google BeyondCorp (2014), NIST SP 800-207 (2020)"
  lanes: [{idea: zero trust}]
  slots: [{y2010: "2010"}, {y2014: "2014"}, {y2020: "2020"}]
simulate:
  - caption: "John Kindervag at Forrester names zero trust: no packet is trusted because of where it comes from."
    pins: {now: y2010}
    mark: {idea.y2010: {text: "named", tone: info}}
  - caption: "Google publishes BeyondCorp: staff reach internal apps from any network, no VPN, an access proxy checking user and device on every request."
    pins: {now: y2014}
    mark: {idea.y2014: {text: "BeyondCorp", tone: info}}
  - caption: "NIST writes it down as SP 800-207, Zero Trust Architecture, now the reference most others cite."
    pins: {now: y2020}
    mark: {idea.y2020: {text: "SP 800-207", tone: ok}}
```

## What NIST SP 800-207 actually says

The core is one sentence: no implicit trust is granted to a user or device based only on its
network location or who owns it. Access to each resource is decided **per session**, by a policy
that looks at who the user is, the state of the device, the resource asked for, and other context
(time, place, recent behavior). In paraphrase, its tenets are:

1. Every data source and computing service is a resource, including small devices and cloud services.
2. All communication is secured, whatever the network it crosses. Being "inside" earns nothing.
3. Access is granted per session, with the least privilege the task needs.
4. Access is decided by a dynamic policy: identity, application, device state, and behavioral and
   environmental attributes.
5. The organization monitors the integrity and security posture of every asset it owns.
6. Authentication and authorization are dynamic and strictly enforced before access is allowed,
   and checked again during it.
7. The organization collects as much information as it can about assets, network and communications,
   and uses it to improve its policy.

Notice what's *not* there: no product, no protocol, no rule that the network stops mattering. The
document describes logical components and several ways to deploy them.

```show
title: Three tenets, against the perimeter model
text: Step through three of SP 800-207's tenets and what each changes for a laptop in the office.
simplifies: "Three of the seven tenets, paraphrased as above."
scene:
  type: table
  from: "NIST SP 800-207 (2020), §2.1 tenets, paraphrased"
tables:
  "an office laptop":
    columns: [tenet, perimeter model, zero trust]
    rows: []
simulate:
  - caption: "Tenet 2: all communication is secured. Inside, the old model often sent traffic in the clear."
    tables: {"an office laptop": {set: [["2 secure all traffic", "clear inside", "encrypted everywhere"]]}}
  - caption: "Tenet 3: per session, least privilege. Inside, the old model let the laptop reach most servers."
    tables: {"an office laptop": {set: [["3 per session", "reaches most servers", "one app per session"]]}}
  - caption: "Tenet 6: checked before and during access. The old model checked once, at the VPN or the door."
    tables: {"an office laptop": {set: [["6 checked again", "checked once", "re-checked, can end"]]}}
    mark: {"an office laptop": {"6 checked again": ok}}
```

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
| signals | the user's credentials; a disabled account | interfaces, addresses and ports only |

The firewall series is the old model in this picture: its policy engine only sees interfaces,
addresses and ports, and decides once, when the rule set is written. The 802.1X port is closer to
zero trust: it decides per session from an identity, and the Disconnect-Request ends a session that
the policy no longer allows. Zero trust products push that further: richer signals (is the laptop's
disk encrypted? is its antivirus running? did this user just log in from another continent?) and a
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
| Subject database | Who is asking: accounts, attributes, privileges, and in some designs past behavior | alice, personnel team, signed in with multi-factor authentication (MFA) |
| Asset database and observable status | The known state of each device, compared with what the device reports now | laptop-17 is company-owned, disk encrypted, last patched 3 days ago |
| Resource requirements | The minimum the resource demands: authentication strength, location, data sensitivity | the personnel application needs multi-factor sign-in and a managed device |
| Threat intelligence | Feeds about current threats and suspect behavior, often from a service | no alerts for laptop-17 |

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
| Enclave | The gateway at the edge of a group of resources, such as a data center of legacy systems that can't run an agent | A ZTNA connector in front of a server segment |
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

How products build it, as a broker overlay or as an identity-aware proxy, is in `sse-reading-ztna`.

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

ZTNA is usually sold inside a bigger bundle: Secure Access Service Edge (SASE) and its security
half, Security Service Edge (SSE), which move the web gateway, the firewall and ZTNA into a
provider's points of presence. That bundle, where its parts sit, and what it costs to send your
traffic through someone else's network are taught in `sse-primer`, the first lesson of the
`sase-sse` module in the SD-WAN and SASE area, which builds the parts from open-source pieces. This
lesson stays with the idea underneath them.

## What SP 800-207 itself warns about

The standard has its own list of threats to a zero trust architecture (§5). It reads like a list of
costs, written by the designers:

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

```show
title: Seven threats to a zero trust design, from its own standard
text: Step through SP 800-207's §5 list, one threat at a time, with what the lesson says about each.
simplifies: "§5.4 to §5.7 are paired, as in the text above."
scene:
  type: table
  from: "NIST SP 800-207 (2020), §5, threats associated with zero trust"
tables:
  "SP 800-207 §5":
    columns: [threat, why it matters]
    rows: []
simulate:
  - caption: "§5.1: whoever controls the policy engine's rules can grant access the policy never meant to."
    tables: {"SP 800-207 §5": {set: [["5.1 subverted decisions", "rules grant anything"]]}}
    mark: {"SP 800-207 §5": {"5.1 subverted decisions": bad}}
  - caption: "§5.2: if the enforcement points or the engine can't be reached, nothing connects. Replication reduces that risk without removing it."
    tables: {"SP 800-207 §5": {set: [["5.2 denial of service", "nothing connects"]]}}
    mark: {"SP 800-207 §5": {"5.2 denial of service": bad}}
  - caption: "§5.3: a stolen account still reaches what that account normally may: the case for contextual trust algorithms."
    tables: {"SP 800-207 §5": {set: [["5.3 stolen credentials", "normal access stays"]]}}
    mark: {"SP 800-207 §5": {"5.3 stolen credentials": warn}}
  - caption: "§5.4 and §5.5: encrypted traffic hides what sessions carry, and the engine's own logs and policy become a target."
    tables: {"SP 800-207 §5": {set: [["5.4, 5.5 visibility, data", "less seen, more stored"]]}}
  - caption: "§5.6 and §5.7: one vendor's formats lock you in, and automated agents become accounts to protect. None of these make zero trust wrong; they are its costs."
    tables: {"SP 800-207 §5": {set: [["5.6, 5.7 formats, agents", "lock-in, more accounts"]]}}
```

## Questions to ask before buying zero trust

1. Which resources does it protect, and which traffic never passes through it (east-west, server to
   server, operational technology)?
2. What signals does the policy engine actually use, and which of them does it get from our own
   systems?
3. Can it end a session that's already open when a signal changes? How fast?
4. Where is our traffic decrypted, by whom, and where are the logs kept?
5. What happens to users and branches when the service is down?
6. How do we leave: can we export the policy?

```show
title: Six questions, and what each one guards against
text: Step through the buying questions above and the risk behind each.
simplifies: "One risk per question, from SP 800-207 §5 and the provider bundles taught in sse-primer."
scene:
  type: table
  from: "NIST SP 800-207 §5; sse-primer"
tables:
  "questions for a vendor":
    columns: [question, guards against]
    rows: []
simulate:
  - caption: "What does it protect, and what never passes through it? East-west traffic is the usual blind spot."
    tables: {"questions for a vendor": {set: [["1 what it covers", "east-west blind spot"]]}}
  - caption: "Which signals, from whose systems? A policy is only as good as what it can see."
    tables: {"questions for a vendor": {set: [["2 which signals", "decisions on thin data"]]}}
  - caption: "Can it end an open session, and how fast? Otherwise a changed decision waits for the next login."
    tables: {"questions for a vendor": {set: [["3 end a session", "stale sessions live on"]]}}
    mark: {"questions for a vendor": {"3 end a session": warn}}
  - caption: "Where is traffic decrypted, and where are logs kept? The engine's logs and policy become a target themselves (§5.5)."
    tables: {"questions for a vendor": {set: [["4 decryption, logs", "stored data a target"]]}}
  - caption: "What happens when the service is down? Their outage is your outage (§5.2)."
    tables: {"questions for a vendor": {set: [["5 when it's down", "everything stops"]]}}
    mark: {"questions for a vendor": {"5 when it's down": bad}}
  - caption: "How do we leave? Policies, agents and tunnels speak one vendor's dialect (§5.6)."
    tables: {"questions for a vendor": {set: [["6 how to leave", "lock-in"]]}}
```

## What stays the network team's job

Zero trust moves some decisions from addresses to identities. It doesn't remove the network:

- **Segmentation and default deny** inside data centers, clouds and offices. Microsegmentation is one
  of SP 800-207's own deployment models.
- **Port and link security**: 802.1X on access ports and MACsec on links you don't control.
- **The paths to the enforcement points**: tunnels, connectors and their failover.
- **Logs and detection**: the policy engine needs signals, and the incident team still needs evidence.

```show
title: What zero trust leaves with the network team
text: Step through the four jobs that stay, and where this course teaches each.
simplifies: "One example lab per job."
scene:
  type: table
  from: "NIST SP 800-207 deployment models (microsegmentation); this module's labs"
tables:
  "still the network's job":
    columns: [job, where you build it]
    rows: []
simulate:
  - caption: "Segmentation and default deny inside data centers, clouds and offices."
    tables: {"still the network's job": {set: [[segmentation, "security-segmentation-*"]]}}
  - caption: "Port and link security: 802.1X on access ports, MACsec on links you don't control."
    tables: {"still the network's job": {set: [["ports and links", "security-access-control-*"]]}}
  - caption: "The paths to the enforcement points: tunnels, connectors and their failover."
    tables: {"still the network's job": {set: [["paths, failover", "the wan-vpn module"]]}}
  - caption: "Logs and detection: the policy engine needs signals, the incident team needs evidence."
    tables: {"still the network's job": {set: [["logs, detection", "security-detection-*"]]}}
```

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

```show
title: A changed decision reaches a live session
text: Step through the run above, in the order the logs record it.
simplifies: "Times from the logs above; the EAP exchange of the first login is one step."
scene:
  type: ladder
  from: "security-access-control-radius-policy, sw1 port-auth.log and radius.log (2026-12-09)"
  parties: [{pc1: pc1}, {sw1: "sw1 (enforcement)"}, {radius: "radius (engine)"}]
simulate:
  - caption: "05:03:09: alice logs in through 802.1X; radius says Login OK and sw1 opens the port."
    send: [{from: sw1, to: radius, label: "Access-Request"}, {from: radius, to: sw1, label: "Accept", at: 0.8}]
    mark: {pc1: {text: authorized, tone: ok}}
  - caption: "The users file now rejects alice. The decision changed, but nothing told sw1, so pc1 still pings the server."
    mark: {radius: {text: "policy: reject alice", tone: warn}, pc1: {text: "still authorized", tone: warn}}
  - caption: "radius, as policy administrator, sends a Disconnect-Request to sw1, which answers Disconnect-ACK. At 05:03:39 sw1 closes the port: pc1 loses the network."
    send: [{from: radius, to: sw1, label: "Disconnect-Request"}, {from: sw1, to: radius, label: "Disconnect-ACK", at: 0.8}]
    mark: {pc1: {text: disconnected, tone: bad}}
  - caption: "05:03:45: pc1 tries again, and radius logs Login incorrect. The new decision holds."
    send: [{from: sw1, to: radius, label: "Access-Request"}, {from: radius, to: sw1, label: "Reject", at: 0.8}]
    mark: {radius: {text: "Login incorrect", tone: ok}}
```

## Summary

- The perimeter model trusts whatever is inside. It broke when attackers phished people inside and
  when applications and staff moved out.
- Zero trust gives no implicit trust for network location or ownership. Access is decided per session,
  from the user, the device, the resource and the context.
- The policy engine decides, the policy administrator carries the decision out, and the policy
  enforcement point sits in the data path. You built all three with FreeRADIUS and sw1.
- A criteria-based algorithm is a checklist. A score-based one adds up weights and can grant less
  access. A contextual one also remembers the user's history.
- A VPN puts a device on a network. ZTNA connects a user to named applications, and only for the
  traffic that goes through it.
- A zero trust design has its own risks: a subverted policy engine, an outage that stops everything,
  stolen credentials and lock-in.
- A changed decision reaches a live session only if the engine can push it to the enforcement point.
- Segmentation, port and link security, the paths to the enforcement points, and logs stay the network
  team's job.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Perimeter model | a strong edge with everything inside trusted | Where the idea came from |
| Zero trust | no implicit trust from network location or ownership | What NIST SP 800-207 actually says |
| Policy engine | decides to allow, deny or end a session | The parts: decide, then enforce |
| Policy administrator | tells the enforcement point to open or close the path | The parts: decide, then enforce |
| Policy enforcement point | sits in the data path and does what it is told | The parts: decide, then enforce |
| Trust algorithm | the process the policy engine uses to reach a decision | How the policy engine decides: the trust algorithm |
| Score-based | weights each input and compares the total with a threshold | How the policy engine decides: the trust algorithm |
| Contextual | judges a request against the subject's recent history | How the policy engine decides: the trust algorithm |
| ZTNA | remote access to named applications, granted per session | ZTNA, against a VPN |
| SASE and SSE | the provider bundles that ZTNA is usually sold in | ZTNA, against a VPN |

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
question: "Partners must reach one web application from their own laptops, and nothing can be installed on them. Which SP 800-207 deployment model fits?"
choices:
  - text: "Resource portal: one gateway in front of the application, with nothing on the client"
    correct: true
    why: "SP 800-207 names not needing software on every device as the portal's main benefit; the cost is that it sees a device only while it is connected."
  - text: "Device agent and gateway"
    why: "That needs an agent on each device, which you can't install on partners' laptops."
  - text: "Application sandboxing"
    why: "That runs vetted applications in compartments on devices you manage, which partners' laptops are not."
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
- `sse-primer`: SASE and SSE, the bundle ZTNA is usually sold in, its points of presence and its costs.
- `sse-reading-ztna`: the two ways ZTNA is built, a broker overlay and an identity-aware proxy.

## Reference

- [NIST SP 800-207: Zero Trust Architecture](https://csrc.nist.gov/pubs/sp/800/207/final) (published August 2020), abstract, §2.1 tenets, §3 policy engine, administrator and enforcement point, §3.1 deployment approaches, §3.2.1–3.2.4 deployment models, §3.3 trust algorithm inputs, §3.3.1 criteria- versus score-based and singular versus contextual, §5.1–5.7 threats
- [Forrester, Kindervag, "No More Chewy Centers: Introducing the Zero Trust Model of Information Security" (September 2010)](https://www.forrester.com/report/No-More-Chewy-Centers/RES56682): the report that named zero trust
- [Google: BeyondCorp, A New Approach to Enterprise Security (2014)](https://research.google/pubs/beyondcorp-a-new-approach-to-enterprise-security/): zero trust access without a VPN
- Rory Ward and Betsy Beyer, [BeyondCorp: A New Approach to Enterprise Security](https://www.usenix.org/publications/login/dec14/ward), ;login: 39(6), the Advanced Computing Systems Association (USENIX), December 2014: the breached perimeter, removing the privileged intranet
- Stephen Paul Marsh, [Formalising Trust as a Computational Concept](https://hdl.handle.net/1893/2010), PhD thesis, University of Stirling, April 1994: the phrase "zero trust (or no trust)" in the Chapter 4 discussion of no trust and distrust; the abstract (a formalism of trust for artificial agents).
- [CISA: Zero Trust Maturity Model](https://www.cisa.gov/zero-trust-maturity-model): version 2.0, five pillars, stages traditional, initial, advanced and optimal
- [NCSC: Zero trust architecture design principles](https://www.ncsc.gov.uk/collection/zero-trust-architecture): a practical, vendor-neutral guide
