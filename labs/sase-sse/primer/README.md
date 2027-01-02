# SASE and SSE: the bundle, the point of presence, and the costs

## Introduction

**The problem.** The modules before this one built a Software-Defined Wide Area Network (SD-WAN): tunnels between sites, paths
chosen per application, and a branch that sends some traffic straight to the Internet instead of through head
office (`apps-reading-breakout`). That last step raises a question the network team can't answer alone: once a
branch talks to the Internet directly, where is the firewall, the web filter and the malware scan that head
office used to provide? Two market categories answer it, and this module builds their parts from open-source
pieces so you can take them apart.

**Where the names came from.** **Secure Access Service Edge (SASE)** was coined by the analyst firm Gartner in 2019, in a report called *The
Future of Network Security Is in the Cloud*, for networking and security functions delivered together as a cloud
service, close to the user. In 2021, in its *2021 Strategic Roadmap for SASE Convergence*, Gartner split off the
security half as **Security Service Edge (SSE)**. Both reports are for Gartner's subscribers; the public summaries
are in the Reference list.

**Where it's used today.** Both are sold as cloud services. Cloudflare's account of building its client app
(2019) describes clients that always connect to the same anycast addresses and reach the nearest of its data
centers. Microsoft's Defender for Cloud Apps is one product's cloud access security broker, connected to the
applications through their own interfaces. The United States Cybersecurity and Infrastructure Security Agency
(CISA) offers a protective resolver as a service. Since June 2025 the words for such a service have a
vendor-neutral standard, Mplify 117.1 (below).

**Where this lesson fits.** This lesson is the map. It says what the bundle holds, where each part sits on a user's path, what a "point of
presence" is, how traffic gets there and what stays outside, how a user ends up at one point of presence and not
another, the vendor-neutral words for it, and what the design costs. The two readings after it go deep on the two
parts the labs build first: the web gateway and Zero Trust Network Access (ZTNA). It is the first lesson of the SASE and SSE module,
the fourth of the SD-WAN and SASE area, after the modules on overlays, paths and applications. The
`sse-pop` labs come after the readings, and `sse-troubleshooting` ends the module.

## Before you start

- `security-reading-zero-trust`: the zero trust idea, the policy engine and enforcement point, and how ZTNA
  differs from a remote-access Virtual Private Network (VPN). None of that is repeated here.
- `firewall-reading-next-generation`: how an interception proxy decrypts Transport Layer Security (TLS); this
  module builds one.

## SASE and SSE: what's in the bundle

Both terms are market categories, not standards: no document says exactly what must be
inside, and vendors define them to fit what they sell. The usual parts:

| Part | What it does | Network function it moves into the provider's cloud |
|---|---|---|
| Secure Web Gateway (SWG) | filters users' web traffic by category, malware, data rules | the web proxy and its Uniform Resource Locator (URL) filter |
| Cloud Access Security Broker (CASB) | sees and controls use of software-as-a-service (SaaS) applications | (new: it talks to the applications' Application Programming Interfaces (APIs), or sits in the proxy) |
| ZTNA | per-application access to private applications | the remote-access VPN |
| Firewall as a Service (FWaaS) | a firewall in the provider's points of presence | the branch firewall |
| SD-WAN, SASE only | picks paths between sites and the cloud over several links | the branch router and its private lines |

Network World's summary of Gartner's SSE names three core parts, the SWG, the CASB and ZTNA; firewall as a
service is often sold with them. The architecture is the same in all of them: every user's and every branch's
traffic is sent, over an encrypted tunnel, to one of the provider's points of presence (below), inspected there,
and sent on.

```show
title: The bundle, part by part
text: Step through the parts of an SSE service one at a time, then the one part that makes it SASE.
simplifies: One point of presence stands for the provider's whole network, and each part is one frame. Real products differ in what they include.
stage:
  nodes:
    edge: {at: [60, 90], label: branch SD-WAN edge}
    lap: {at: [60, 330], label: laptop at home, kind: host}
    pop: {at: [420, 210], label: point of presence, kind: cloud}
    web: {at: [820, 60], label: websites, kind: server}
    saas: {at: [820, 210], label: SaaS application, kind: server}
    conn: {at: [700, 380], label: connector at head office}
    app: {at: [940, 380], label: private application, kind: server}
  links:
    - {edge-pop: tunnel}
    - {lap-pop: agent tunnel}
    - pop-web
    - pop-saas
    - pop-conn
    - conn-app
simulate:
  - caption: The secure web gateway. The laptop's web request goes to the point of presence, which checks its category and scans what comes back before sending it on.
    send:
      - {path: [lap, pop, web], label: "GET /", color: "#1c7ed6"}
    ports: {pop:web: {text: SWG, tone: info}}
  - caption: ZTNA. The same laptop asks for a private application. The point of presence carries it to a connector inside head office, for that one application only.
    send:
      - {path: [lap, pop, conn, app], label: "HR app", color: "#2b8a3e"}
    ports: {pop:conn: {text: ZTNA, tone: info}}
  - caption: The CASB. The service asks the SaaS application's API what happened inside the company's account, or checks the requests as they pass its proxy.
    send:
      - {from: pop, to: saas, label: "API: who shared what?", color: "#7048e8"}
    ports: {pop:saas: {text: CASB, tone: info}}
  - caption: Firewall as a service. The branch's tunnel ends at the point of presence, and its firewall decides which addresses and ports the branch may use.
    send:
      - {from: edge, to: pop, label: "every flow", color: "#1c7ed6"}
    ports: {pop:edge: {text: FWaaS, tone: info}}
  - caption: "In the end: those security parts at the point of presence are SSE. Add the SD-WAN edge that picks the branch's paths, and the bundle is SASE."
    ports: {edge:pop: {text: SD-WAN, tone: ok}}
```

Two more parts often appear beside these. **Data Loss Prevention (DLP)** looks for confidential data leaving
(customer lists, card numbers) and stops it. **Remote browser isolation** runs the web page somewhere else
and sends the user only a safe result. Mplify 117.1 (below) names its two benefits: malicious content runs in a
sandbox and "never reaches" the user's device, and the user is hidden from the site. Its cost is in how the
result reaches the user: drawing the page as pixels is the most isolated but uses the most bandwidth, and
rebuilding the page's code on the device is faster but lets more through. Both DLP and browser isolation need real data and real
SaaS accounts to show anything, so this module describes them and builds neither.

<details class="deeper"><summary>Going deeper: the four ways to isolate a browser</summary>

Mplify 117.1 §9.6.2.5 lists four models in use, and a service must support at least one:

| Model | What the user's device receives | The trade-off the standard names |
|---|---|---|
| Pixel pushing | a picture of the page, drawn on a remote server | fully separated, but heavy on bandwidth, which raises cost and hurts the experience |
| Document Object Model | the page rebuilt from filtered HTML elements | quicker, but can still expose the user to malicious files |
| Skia graphics | the page drawn through an open-source 2D graphics layer | closes some gaps of the two above, less suited to fast, interactive applications |
| Isolation platform | a mix of vector and pixel techniques | aims at isolation with a near-native feel |

The standard keeps isolation separate from the other functions: a page can be isolated and also have its URL
filtered and its downloads scanned, each written as its own policy.

</details>

```quiz
question: "A provider sells a web gateway, a CASB and ZTNA from its points of presence, and nothing at the branch. Which category is that?"
choices:
  - text: "SSE: the security half, without the networking"
    correct: true
    why: "Gartner's SSE is the security parts delivered from the provider's cloud; with no SD-WAN at the branch there is no networking half."
  - text: "SASE, because it runs in the cloud"
    why: "Running in the cloud is true of both. SASE also includes the networking part, such as an SD-WAN edge that picks the branch's paths."
  - text: "Neither: SSE and SASE are Internet Engineering Task Force (IETF) standards, and a product must pass a test to use the name"
    why: "No IETF document defines either. They are analyst categories; Mplify 117.1 later wrote a service standard for SASE, but products still bundle different parts."
```

## What a point of presence is

A **point of presence (PoP)** is one of the provider's sites: a rack of servers in a data center, with
Internet links, that runs the security parts for every customer whose traffic arrives there. Wikipedia's summary
of Gartner's description says SASE's functions are delivered "at dispersed SASE points of presence (PoPs)",
placed as close as possible to users, branch offices and cloud services.

Think of it as the head office security stack moved into a building you don't own, copied to many cities.
Where head office had one firewall, one proxy and one malware scanner, a provider has the same functions in
every PoP, and each user's traffic goes to one of them.

In the `sse-pop` labs, the PoP is one Linux container with open-source parts on it: Squid as the web proxy,
c-icap with ClamAV for scanning, nftables as the firewall, and the ZTNA pieces. A second PoP, `pop2`, appears in
`sse-pop-two-pops`. The card follows two downloads through `pop1` in `sse-pop-malware-scan`: an ordinary file,
and the EICAR test file, a harmless string every antivirus program is built to flag so that scanners can be
tested safely.

The test file solves an awkward problem: how do you prove a scanner works without handling real malware? EICAR's
answer, made with the Computer Antivirus Research Organization and first written by Paul Ducklin, is a
file that "consists entirely of printable ASCII characters", so anyone can type it into a text editor, and that
scanners agree to report as if it were a virus ([EICAR: Anti Malware Testfile](https://www.eicar.org/download-anti-malware-testfile/)).
The cost is that it proves only that the path to the scanner works, not that the scanner would catch anything
real.

```show
title: Two downloads through one PoP
text: Step through pc1 fetching a report and the EICAR test file through pop1, and which program on pop1 decides each answer.
simplifies: The branch's own router and the Internet between pc1 and pop1 are left out, and ClamAV is drawn inside c-icap, where it runs. Values from sse-pop-malware-scan.
stage:
  nodes:
    pc1: {at: [60, 200], label: pc1, kind: host}
    squid: {at: [360, 200], label: "pop1: Squid proxy"}
    icap: {at: [360, 400], label: "pop1: c-icap + ClamAV"}
    files: {at: [700, 200], label: files.example, kind: server}
  links:
    - {pc1-squid: ":3128"}
    - {squid-icap: ICAP}
    - squid-files
tables:
  "pop1: Squid access.log":
    columns: [url, result]
    rows: []
simulate:
  - caption: pc1 asks the proxy on pop1, port 3128, for report.txt. Squid fetches it from files.example.
    send:
      - {path: [pc1, squid, files], label: "GET report.txt", color: "#1c7ed6"}
  - caption: Before passing the answer on, Squid hands it to c-icap over the Internet Content Adaptation Protocol (ICAP), a RESPMOD request. ClamAV finds nothing, so pc1 gets the report.
    send:
      - {from: squid, to: icap, label: RESPMOD, color: "#7048e8"}
      - {from: squid, to: pc1, label: "200 report", color: "#2b8a3e", at: 0.8}
    tables: {"pop1: Squid access.log": {set: [["files.example/report.txt", "TCP_MISS/200"]]}}
  - caption: pc1 asks for eicar.com. Squid fetches it and hands it to c-icap as before; ClamAV reports VIRUS DETECTED, Pyite.Test.EICAR.UNOFFICIAL.
    send:
      - {path: [pc1, squid, files], label: "GET eicar.com", color: "#1c7ed6"}
      - {from: squid, to: icap, label: RESPMOD, color: "#7048e8", at: 1.4}
    ports: {icap:squid: {text: virus found, tone: bad}}
  - caption: "In the end: pc1 gets 403 Forbidden and a VIRUS FOUND page that c-icap wrote, not the file. Squid logs the 403; the file never left pop1."
    send:
      - {from: squid, to: pc1, label: "403 VIRUS FOUND", color: "#c92a2a"}
    tables: {"pop1: Squid access.log": {set: [["files.example/eicar.com", "TCP_MISS/403"]]}}
```

```quiz
question: "Through pop1, report.txt arrives and eicar.com gets 403 Forbidden with the header `Server: C-ICAP`. Which part of the PoP decided the 403?"
choices:
  - text: "The malware scanner: c-icap with ClamAV judged the response, and Squid passed its verdict on"
    correct: true
    why: "Squid sent the downloaded file to c-icap over ICAP; ClamAV found the test signature, and the page pc1 got was written by c-icap, as its Server header says."
  - text: "Squid's URL rules, which block files.example"
    why: "Then report.txt from the same site would have been refused too; it arrived with 200."
  - text: "nftables, the PoP's firewall"
    why: "A firewall reads addresses, ports and connection state. Both files came from the same server and port, so it couldn't tell them apart."
```

## Where each part sits on the path

The parts aren't in one place on the path, and they don't all see the same traffic. Follow a request from a
branch PC to a website, and a laptop at home to an application at head office:

```mermaid
flowchart LR
  pc[branch PC] --> edge[branch SD-WAN edge]
  edge -- "tunnel" --> fw
  lap[laptop at home] -- "agent tunnel or proxy setting" --> fw
  subgraph pop[point of presence]
    fw[firewall as a service] --> swg[web gateway: proxy, TLS decision, URL categories]
    swg -- ICAP --> av[malware scanner]
    zt[ZTNA edge router]
  end
  swg --> web[websites and SaaS]
  lap -. "ZTNA session" .-> zt
  zt -. "connector dials out" .- conn[connector at head office]
  conn --> app[private application]
  casb[CASB: API calls] -. "reads and controls" .-> web
```

| Part | Where it sits | What it reads | Lab |
|---|---|---|---|
| Firewall as a service | first, where the branch tunnel ends | addresses, ports, connection state, per site | `sse-pop-fwaas` |
| Web gateway | after the firewall, for web traffic only | the request; for HTTPS, the server name, and everything once decrypted | `sse-pop-web-gateway`, `sse-pop-categories-tls` |
| Malware scanner | beside the gateway, called for each download | the file the gateway hands it | `sse-pop-malware-scan` |
| ZTNA | a separate path: user to PoP, PoP to a connector inside | the user's identity and the one application asked for | `sse-pop-ztna` |
| CASB | off the path when it calls the SaaS provider's API; on it when it works in the proxy | files, sharing settings and activity inside the SaaS account | reading only |

Three things follow from that table. The firewall and the web gateway see only traffic that reaches the PoP;
how it gets there is the next section. ZTNA isn't on the way to the Internet at all: it carries users to
private applications. And a CASB that works through APIs sees what happened inside a SaaS account, including
uploads from devices that never touched the PoP, but only after the fact; Microsoft's documentation for its
product, as one example, says its app connectors "use the APIs of app providers". Mplify 117.1 defines a CASB
the other way, inline: an identity check for each supported application, a check of the actions taken inside it,
and a proxy that carries the session. Products often offer both.

The card shows ZTNA's separate path in `sse-pop-ztna`. Head office's edge router, `hq`, lets nothing in from the
Internet that it didn't ask for, and alice works from home.

```show
title: ZTNA rides a connection head office opened
text: Step through alice reaching the HR application from home, while head office accepts no connection from outside.
simplifies: The ZTNA controller, which hands out identities and policies, and the Internet between the sites are left out. Values from sse-pop-ztna.
stage:
  nodes:
    home: {at: [60, 120], label: "alice's laptop", kind: host}
    pop1: {at: [400, 120], label: "pop1: ZTNA router", kind: cloud}
    hq: {at: [400, 380], label: "hq: head office edge"}
    zconn: {at: [740, 260], label: "zconn 10.0.3.10"}
    hr: {at: [740, 450], label: "HR app 10.0.1.10", kind: server}
    payroll: {at: [160, 450], label: "payroll 10.0.2.10", kind: server}
  links:
    - {home-pop1: Internet}
    - {home-hq: Internet}
    - {pop1-hq: Internet}
    - hq-zconn
    - hq-hr
    - hq-payroll
simulate:
  - caption: zconn, the connector inside head office, dials out to pop1 on port 3022 and keeps the connection open. hq's connection table shows it as ESTABLISHED, from zconn outward.
    send:
      - {path: [zconn, hq, pop1], label: "dial out :3022", color: "#2b8a3e"}
    ports: {hq:zconn: {text: outbound only, tone: ok}}
  - caption: alice tries head office's public address, 198.51.100.10, directly. hq drops it; its inbound_dropped counter reads 3 packets, and her request times out.
    send:
      - {from: home, to: hq, label: "→ 198.51.100.10", color: "#c92a2a", drop: "inbound_dropped"}
  - caption: Her tunneler asks pop1 for the hr-app service. pop1 passes the request back along zconn's open connection, and zconn's log says tunnel started for sourceIdentity alice, to 10.0.1.10 port 80.
    send:
      - {path: [home, pop1, hq, zconn, hq, hr], label: "dial hr-app", color: "#1c7ed6"}
  - caption: "In the end: alice gets Harbor HR, one application by name. The payroll console at 10.0.2.10 has no route from home and no ZTNA service, so it stays out of her reach."
    send:
      - {path: [hr, hq, zconn, hq, pop1, home], label: "Harbor HR", color: "#2b8a3e"}
      - {from: home, to: hq, label: "→ 10.0.2.10", color: "#c92a2a", drop: "no route", at: 1.6}
```

```quiz
question: "hq drops every connection from the Internet that it didn't ask for. How does alice's request reach the HR application at 10.0.1.10?"
choices:
  - text: "Back along the connection zconn opened from inside to pop1"
    correct: true
    why: "The connector dials out, so hq's firewall sees an outgoing connection it allowed. pop1 sends alice's request down it, and zconn hands it to 10.0.1.10."
  - text: "hq forwards port 80 on 198.51.100.10 to the HR server"
    why: "Her direct try at 198.51.100.10 timed out and the drop counter rose: nothing is forwarded inward."
  - text: "pop1 routes to 10.0.1.10 itself"
    why: "10.0.1.10 is a private address behind hq; pop1 has no route to it, only the connector's open connection."
```

## How traffic reaches a point of presence

A PoP can only inspect what is sent to it. There are three ways to send it, and real networks use all three.

| Way | Set up on | What it catches | What it misses |
|---|---|---|---|
| A tunnel from the branch edge | the SD-WAN edge (IPsec or WireGuard to the PoP) | everything the edge's policy sends into the tunnel, from every device at the branch, with nothing installed on them | devices away from the branch |
| Proxy settings | each browser, often by a Proxy Auto-Configuration (PAC) file | the web traffic of programs that honor the setting, from any network | other programs, other protocols, and whatever the user changes |
| An agent on the device | each managed laptop or phone | whatever the agent is told to catch, from any network, with the user's identity attached | unmanaged devices, and anything excluded from the agent's rules |

The branch tunnel is the SD-WAN's own job: the edge you built in the earlier modules gets one more tunnel, to
the PoP, and a policy line that sends Internet-bound classes into it. `sse-pop-fwaas` builds it with WireGuard,
and the branch keeps no firewall of its own.

Proxy settings need nothing new on the device but a configuration. `sse-reading-web-gateway` explains them, and
what happens to the programs that ignore them. They are also the oldest of the three: the Proxy Auto-Configuration
file format was designed by Netscape in 1996 for Netscape Navigator 2.0
([Wikipedia: Proxy auto-config](https://en.wikipedia.org/wiki/Proxy_auto-config)), more than twenty years before
Gartner named SSE.

An agent is what most products ship for laptops. Mplify 117.1 (below) counts an agent installed on a device as a
SASE Edge of its own, and calls it "the minimal function required" to be one, so the device carries its own
enforcement point wherever it goes. Its catch is the agent's: it must be installed, kept running and kept up to
date on every device.

```show
title: Three ways into the PoP, and one way around it
text: Step through how traffic from a branch, a managed laptop and a home PC reaches the point of presence, and what never does.
simplifies: One PoP and one website; each frame stands for a whole connection. The tunnels' encryption and the PoP's inspection are not drawn.
stage:
  nodes:
    pc: {at: [60, 80], label: branch PC, kind: host}
    edge: {at: [300, 80], label: branch edge}
    lap: {at: [60, 280], label: laptop with agent, kind: host}
    home: {at: [60, 460], label: home PC with PAC, kind: host}
    isp: {at: [300, 370], label: home Internet}
    pop: {at: [580, 220], label: point of presence, kind: cloud}
    web: {at: [900, 220], label: website, kind: server}
  links:
    - pc-edge
    - {edge-pop: tunnel}
    - lap-isp
    - home-isp
    - {isp-pop: Internet}
    - {isp-web: Internet}
    - pop-web
simulate:
  - caption: At the branch, the PC knows nothing. The edge sends its Internet-bound traffic into the tunnel to the PoP, which inspects it and sends it on.
    send:
      - {path: [pc, edge, pop, web], label: "GET /", color: "#2b8a3e"}
  - caption: The managed laptop is at home. Its agent catches the traffic on the laptop itself and tunnels it to the PoP from whatever network it is on.
    send:
      - {path: [lap, isp, pop, web], label: "agent tunnel", color: "#1c7ed6"}
  - caption: The home PC has no agent, but its browser loaded a PAC file that names the PoP's proxy. The browser asks the proxy to connect it to the site.
    send:
      - {path: [home, isp, pop, web], label: "CONNECT :443", color: "#1c7ed6"}
  - caption: Another program on the same PC ignores the PAC file and connects straight to the Internet. The PoP never sees this traffic, so nothing inspects it.
    send:
      - {path: [home, isp, web], label: "app traffic", color: "#e8590c"}
    ports: {web:isp: {text: "not inspected", tone: warn}}
```

The last step is the gap every design has somewhere. The branch tunnel closes it at the branch; at home only an
agent does, and only on devices you manage.

```quiz
question: "A user's browser honors the PAC file that names the PoP's proxy. Their chat program doesn't. What does the PoP inspect?"
choices:
  - text: "The browser's web traffic only; the chat program's traffic goes around the PoP"
    correct: true
    why: "A proxy setting only covers programs that use it. Catching everything on the device takes an agent, or a tunnel at the branch edge."
  - text: "Everything from the device, because the PAC file applies to the whole computer"
    why: "A PAC file is read by programs that choose to use it, mostly browsers; it doesn't redirect other traffic."
  - text: "Nothing, because a PAC file only works at the branch"
    why: "A PAC file works from any network; that is why it suits devices away from the branch."
```

### Split tunneling: what stays outside the tunnel

A tunnel or an agent rarely carries everything. **Split tunneling** sends some traffic through the tunnel and lets
the rest leave the device, or the branch, directly. The National Institute of Standards and Technology (NIST)
guide to telework security, SP 800-46, describes the VPN version: traffic to the organization's own resources
goes through the tunnel, "all other communications" stay out of it. SSE agents turn the same switch around. A
Cloudflare client, as one example, has two modes: **exclude**, where everything goes to the service except the
addresses and domains you list, and **include**, where only the listed ones go.

What usually stays outside, and why:

- **The tunnel's own packets.** Every full tunnel has this one exception: the encrypted packets to the PoP can't
  go into the tunnel they make. In `sse-pop-fwaas`, `br1` sends everything into `wg-pop1` except one route,
  `198.51.100.2 via 203.0.113.1`, the PoP's own address through the broadband.
- **The local network.** Printers and file shares on the same network as the device; the PAC file in
  `sse-pop-web-gateway` sends the company's own `10.0.0.0/8` `DIRECT` for the same reason.
- **Heavy, delay-sensitive SaaS.** Microsoft recommends sending its Microsoft 365 "Optimize" endpoints, a short
  list of address ranges for Teams, Exchange Online and SharePoint, around a forced tunnel, so they don't fill the
  VPN or wait on the detour; it says the service provides their security controls itself.

The risk is the mirror of the reason. What stays outside isn't inspected, filtered or logged by the PoP. NIST
says split tunneling "prevents the organization from examining" much of the traffic, and advises turning it off
for users on untrusted networks such as hotspots. Every exclusion should be a decision someone wrote down, not a
setting found during an incident.

```show
title: One class leaves outside the tunnel
text: Step through branch 1 sending its traffic through its PoP, then letting one SaaS application leave by its own broadband.
simplifies: In sse-pop-pop-outage this split is turned on only while pop2 is down (fail-open, below); a standing split tunnel keeps the same route all the time. Addresses and log lines from sse-pop-two-pops and sse-pop-pop-outage.
stage:
  nodes:
    pc1: {at: [60, 220], label: pc1, kind: host}
    br1: {at: [300, 220], label: "br1: branch edge"}
    pop2: {at: [600, 80], label: "pop2 198.51.100.6", kind: cloud}
    inet: {at: [600, 380], label: broadband provider}
    saas: {at: [920, 220], label: saas.example, kind: server}
  links:
    - pc1-br1
    - {br1-pop2: tunnel}
    - {br1-inet: broadband}
    - pop2-saas
    - inet-saas
tables:
  "saas.example: access log":
    columns: [source address, request]
    rows: []
simulate:
  - caption: br1's default route goes into its tunnel to pop2. One route stays outside, 198.51.100.6 via the broadband router 203.0.113.1, because the tunnel's own packets can't ride inside it.
    send:
      - {path: [br1, inet], label: "tunnel packets", color: "#868e96"}
    ports: {br1:pop2: {text: default route, tone: info}}
  - caption: pc1 opens the project tracker. Its request rides the tunnel, pop2 inspects it and sends it on, and the tracker logs pop2's address.
    send:
      - {path: [pc1, br1, pop2, saas], label: "GET /", color: "#2b8a3e"}
    tables: {"saas.example: access log": {set: [["198.51.100.6", "GET / 200"]]}}
  - caption: br1 now marks the tracker's traffic and routes the mark by the broadband. The same request leaves outside the tunnel, and the tracker logs the branch's own address.
    send:
      - {path: [pc1, br1, inet, saas], label: "GET /", color: "#e8590c"}
    ports: {br1:inet: {text: "mark 0x10", tone: warn}}
    tables: {"saas.example: access log": {set: [["203.0.113.2", "GET / 200"]]}}
  - caption: "In the end: the user sees no difference, but pop2 has no log line, no inspection and no firewall rule for that request. What leaves outside the tunnel is outside the PoP."
    ports: {inet:saas: {text: not inspected, tone: warn}}
```

```quiz
question: "An agent's split tunnel excludes a video-meeting service by domain name. The service shares its IP addresses with a file-sharing site the company blocks. What can happen?"
choices:
  - text: "Traffic to the file-sharing site can be excluded too, and skip the PoP's block"
    correct: true
    why: "An exclusion by name ends up as a route to addresses; whatever else lives at those addresses goes around the PoP with it. Cloudflare's documentation warns of exactly this."
  - text: "Nothing: a domain exclusion matches only that exact name"
    why: "The packets carry addresses, not names. Once a name's addresses are routed outside the tunnel, every name on them is."
  - text: "The PoP still blocks it, because it sees the DNS lookup"
    why: "Seeing a lookup isn't stopping a connection. The connection itself goes outside the tunnel, where no web gateway or firewall of the PoP's is in the way."
```

## Which point of presence?

A provider has dozens of PoPs; a branch or a laptop uses one at a time. Which one matters, because every
connection pays the trip to the PoP before it pays the trip to the site. Wikipedia's summary puts the goal
simply: users connect to the closest available PoP. Three ways of picking one are common:

| Way | How it works | Its catch |
|---|---|---|
| Fixed in the configuration | the branch's tunnel or the PAC file names a PoP, often with a second as a fallback | it doesn't follow a user who travels |
| By the Domain Name System (DNS) | the PoP's name is answered with the address of a PoP near whoever asked | the answer goes by the resolver's location, not the user's |
| Anycast | every PoP announces the same address, and Internet routing picks the PoP | "nearest" means nearest in routing, which isn't always nearest on a map |

The labs use the first: `br1`'s tunnel names `pop1`, and the PAC file says `PROXY pop1:3128; PROXY pop2:3128`,
the near PoP first and the far one if it doesn't answer. Cloudflare's client is an anycast example: its clients
"are always connecting to the same Anycast addresses", announced from every data center.

The card is `sse-pop-two-pops`, where `pop2` is about 40 milliseconds (ms) of round trip farther from branch 1
than `pop1`. That is the distance between two cities, made with a delay on the tunnel's packets only.

```show
title: The same page through the near PoP and the far one
text: Step through pc1 timing one HTTPS page through pop1, then through pop2, 40 ms farther away.
simplifies: The delay is added by the lab on the tunnel's packets (20 ms each way), standing for distance; neither PoP is slower inside. Times from one run of sse-pop-two-pops.
stage:
  nodes:
    pc1: {at: [60, 220], label: pc1, kind: host}
    br1: {at: [280, 220], label: br1}
    pop1: {at: [560, 80], label: "pop1 (near)", kind: cloud}
    pop2: {at: [560, 380], label: "pop2 (far)", kind: cloud}
    web: {at: [880, 220], label: www.news.example, kind: server}
  links:
    - pc1-br1
    - {br1-pop1: tunnel}
    - {br1-pop2: "+20 ms/way"}
    - pop1-web
    - pop2-web
tables:
  "pc1: one HTTPS page":
    columns: [through, TCP open, whole page]
    rows: []
simulate:
  - caption: br1's default route points into its tunnel to pop1. pc1 fetches the page three times; the whole page takes 12 to 24 ms.
    send:
      - {path: [pc1, br1, pop1, web], label: "HTTPS GET", color: "#2b8a3e"}
    tables: {"pc1: one HTTPS page": {set: [["pop1", "4 ms", "24 ms"]]}}
  - caption: The branch is moved to pop2. One ping through it takes 41.7 ms, the 40 ms of distance plus the rest of the path.
    send:
      - {path: [pc1, br1, pop2, web], label: "ping", color: "#1c7ed6"}
    ports: {br1:pop2: {text: "41.7 ms RTT", tone: warn}}
  - caption: The same page through pop2. The TCP connection is open at 84 ms, the TLS handshake done at 136 ms, the whole page in at 180 ms.
    send:
      - {path: [pc1, br1, pop2, web], label: "HTTPS GET", color: "#e8590c"}
    tables: {"pc1: one HTTPS page": {set: [["pop2", "84 ms", "180 ms"]]}}
  - caption: "In the end: about four round trips, the DNS lookup, TCP, TLS and the request, each paid the 40 ms. The far PoP cost about 150 ms more per page, with nothing broken."
```

<details class="deeper"><summary>Going deeper: why DNS picks by the resolver, and why anycast needs stable routes</summary>

**DNS.** A name server that tailors its answer to "where the user is" only sees the address the query came
from, and that is usually the user's recursive resolver, not the user. RFC 7871, *Client Subnet in DNS Queries*,
was written for this problem: §1 notes that centralized resolvers, often far from their clients, lead to "less
than desirable responses" from such servers. The extension lets a resolver pass on part of the client's address.
A laptop in one country that sends its lookups to a resolver at head office in another can still be sent to a
PoP near head office.

**Anycast.** RFC 4786, *Operation of Anycast Services*, defines anycast in §2 as making one service address
"available in multiple, discrete, autonomous locations". Which location a packet reaches depends on the routing
system and where the packet starts (§3.1), so a user's ISP's peering can send them past a closer PoP. A tunnel
or a TCP connection is many packets, and they must keep reaching the same PoP: §4.1 asks that the routing choice
stay stable "for substantially longer than the expected transaction time". If a route change moves a user to
another PoP mid-connection, that PoP has never seen the connection, and it breaks.

</details>

```quiz
question: "A laptop in Singapore sends its DNS lookups to a resolver at head office in London. The service picks a PoP by DNS, by where the query comes from. Which PoP will the laptop probably get?"
choices:
  - text: "One near London, because the service sees the resolver's address, not the laptop's"
    correct: true
    why: "The PoP's name server answers whoever asks it, and that is the London resolver. Unless the resolver passes on the client's subnet (RFC 7871), every connection pays the trip to Europe."
  - text: "One near Singapore, because DNS knows where the laptop is"
    why: "A DNS query carries no location. The server can only guess from the address it came from."
  - text: "Whichever PoP is least busy"
    why: "Some services weigh load too, but the question is what the answer is based on: here the resolver's location, which is London."
```

## The standard words: Mplify 117.1

Products give the same parts different names. The Mplify Alliance (the MEF Forum until it was renamed in June
2025) publishes a vendor-neutral standard, **Mplify 117.1, *SASE Service Attributes and Service Framework
Revision*** (June 2025; it supersedes MEF 117). It describes what a SASE service does as the customer sees it,
"irrespective of the implementation". `wan-reading-overlay-scale` used its sister standard, MEF 70.2, for SD-WAN;
117.1 borrows some of those words.

| Mplify 117.1 term | What it means | In the `sse-pop` labs |
|---|---|---|
| Actor | a User, Device or Application | `alice` and her laptop; the HR application at head office |
| Subject Actor, Target Actor | the Actor that asks for access, and the one it wants to reach | the laptop is the subject, the web server or the private application the target |
| SASE Edge | network or security functions between the SASE UNI and the underlay network's interface | the PoP |
| SASE Agent | software on a device that provides SASE Edge functionality: a SASE Edge of its own | the OpenZiti tunneler on the laptop |
| SASE UNI (User Network Interface) | the demarcation point between the provider's responsibility and the subscriber's; commonly at the SASE Edge that holds the provider's end of the Actor's connection | the PoP's end of each branch tunnel |
| Actor Access Connection | the connection between an Actor and a SASE Edge; the standard's examples are a new TLS connection for every session, or an IPsec connection set up once that sessions ride over | a proxy connection opened with `CONNECT`; the branch's WireGuard tunnel |
| Policy End Point | where policies are requested, applied and enforced on sessions | Squid's rules, nftables at the PoP, the ZTNA router or proxy |
| Security Function | a function that decides to Allow or Block part of a session | the gateway's categories, the scanner, the firewall |
| SASE Session | a sequence of IP packets between two Actors, with a state | one browsing session, one ZTNA connection |

Mplify 117.1 names the security functions one by one, and the table's "parts" map onto them: IP, Port and
Protocol Filtering (the firewall), Domain Name Filtering and URL Filtering (the gateway's categories), Malware
Detection and Removal (the scanner), DLP, Protective DNS (next section), Remote Browser Isolation, and a
**Middlebox Security Function** that decrypts a session so the others can inspect it, then encrypts it again. It
defines a CASB as three functions together: identity and access checks for supported applications, a "Data
Integrity" check of the actions taken inside them, and a proxy.

```show
title: The lab in Mplify's words
text: Step through the sse-pop lab with each Mplify 117.1 term placed where it sits.
simplifies: Only br1, alice's laptop and the HR application are drawn; the controller, the second PoP and the web sites are left out.
stage:
  nodes:
    pc1: {at: [60, 80], label: pc1, kind: host}
    br1: {at: [300, 80], label: br1}
    home: {at: [60, 380], label: "alice's laptop", kind: host}
    pop1: {at: [560, 220], label: pop1, kind: cloud}
    zconn: {at: [800, 380], label: zconn}
    hr: {at: [800, 80], label: HR application, kind: server}
  links:
    - pc1-br1
    - {br1-pop1: WireGuard}
    - {home-pop1: ZTNA}
    - pop1-zconn
    - zconn-hr
simulate:
  - caption: "Actors: alice on her laptop asks for the HR application, so she is the Subject Actor and the application the Target Actor. pc1 browsing the web is a Subject Actor too."
    ports: {home:pop1: {text: Subject Actor, tone: info}, hr:zconn: {text: Target Actor, tone: info}, pc1:br1: {text: Subject Actor, tone: info}}
  - caption: "Actor Access Connections: br1's WireGuard tunnel is set up once and every session rides it; alice's tunneler opens its connection to pop1."
    send:
      - {path: [br1, pop1], label: "set up once", color: "#1c7ed6"}
      - {path: [home, pop1], label: "ZTNA connection", color: "#1c7ed6"}
  - caption: "SASE UNIs: where the provider's responsibility starts, at pop1's end of each of those connections."
    ports: {pop1:br1: {text: SASE UNI, tone: ok}, pop1:home: {text: SASE UNI, tone: ok}}
  - caption: "SASE Edges: pop1, with its firewall, proxy, scanner and ZTNA router as Policy End Points. The tunneler on alice's laptop counts as a SASE Edge of its own, a SASE Agent."
    ports: {home:pop1: {text: SASE Agent, tone: ok}}
  - caption: "In the end: the same words describe any product. Had pop1's functions sat in an appliance at head office, it would still be a SASE Edge; the standard calls that SASE in a box."
```

Two details are worth knowing when you read a product sheet:

- **Mplify 117.1 doesn't define SSE, or a point of presence.** A SASE Edge "can be located in a Cloud Service
  Provider, on-premises of a Service Provider, or on-premises of a Subscriber". A PoP is a SASE Edge in the
  provider's environment; the standard's Appendix A even shows "SASE in a box", the whole service in one
  appliance at the customer's site.
- **Mplify's ZTNA is wider than the market's.** Its Appendix B says the industry definition (Gartner's, in which
  ZTNA "has become synonymous with the remote access or VPN replacement model") ignores access on premises and
  to the Internet; Mplify applies zero trust to all access. When a vendor says ZTNA, ask which one it means.

```quiz
question: "A vendor offers its security functions from cloud PoPs, and the same functions as an appliance for your server room. In Mplify 117.1's words, what are the two?"
choices:
  - text: "Both are SASE Edges; the standard doesn't care where a SASE Edge is located"
    correct: true
    why: "A SASE Edge may be in a cloud provider, at a service provider or on the subscriber's premises; the appliance is the standard's own SASE in a box."
  - text: "Only the cloud PoP is a SASE Edge; the appliance is a plain firewall"
    why: "Mplify 117.1 defines a SASE Edge by its functions and the interfaces it sits between, not by whose building it is in."
  - text: "The appliance is a SASE Agent"
    why: "A SASE Agent is software on a device, extending the service to that device. An appliance serving a whole site is a SASE Edge."
```

### A session's life

Mplify 117.1 gives every session a state, and its four states are a useful way to read what any product does
with a new connection:

```show
title: A SASE session from first packet to last
text: Step through the four session states Mplify 117.1 defines, as a request from alice's laptop meets the PoP.
simplifies: One session, one edge, one policy; each frame stands for many packets. How the edge learns that a monitored parameter changed is out of the standard's scope, and is left out here too.
stage:
  nodes:
    lap: {at: [80, 200], label: "alice's laptop", kind: host}
    edge: {at: [460, 200], label: SASE Edge at the PoP}
    app: {at: [840, 200], label: HR application, kind: server}
  links:
    - lap-edge
    - edge-app
simulate:
  - caption: Initial. The first packets of the session reach the edge. No policy has been applied yet, so the edge forwards nothing to the target.
    send:
      - {from: lap, to: edge, label: "first packets", color: "#1c7ed6"}
    ports: {edge:lap: {text: Initial, tone: warn}}
  - caption: Operational. Identity and access management has authenticated alice and her laptop, a policy is applied, and packets flow under it.
    send:
      - {path: [lap, edge, app], label: "session", color: "#2b8a3e"}
    ports: {edge:lap: {text: Operational, tone: ok}}
  - caption: Re-Evaluate. A parameter the monitoring policy watches has changed, for example the laptop moved to a network the context policy doesn't allow. The next packet makes the edge evaluate the policy again.
    send:
      - {from: lap, to: edge, label: "next packet", color: "#1c7ed6"}
    ports: {edge:lap: {text: Re-Evaluate, tone: warn}}
  - caption: Terminal. The new evaluation doesn't authorize the session, so it ends. Had it passed, the session would have gone back to Operational.
    send:
      - {from: lap, to: edge, label: "next packet", color: "#c92a2a", drop: "not authorized"}
    ports: {edge:lap: {text: Terminal, tone: bad}}
```

That is the per-session decision from `security-reading-zero-trust`, written as a service contract: no packet
crosses before a policy applies, and a change in context forces a fresh decision.

## Protective DNS: filtering by name

Almost every connection starts with a DNS lookup: the device asks a resolver for a name's address, then connects
to it. **Protective DNS** filters at that first step. The resolver compares each name with lists of known or
suspected dangerous domains, and for a listed name gives no usable address, so the connection never starts.
Mplify 117.1 lists it as a security function that examines DNS requests and responses and can "allow/block/alter
them". CISA offers one as a service (Introduction), which
shows how ordinary the idea is.

At a PoP it is the cheapest filter there is. It needs no decryption and no proxy, it covers every program that
uses the resolver, not just browsers, and one blocked lookup stops a connection to every port on that name. Its
limit is the mirror: it sees names, not content, so a dangerous file on an allowed site goes through, and a
program that asks another resolver goes around it.

The common open way to build one is a **Response Policy Zone (RPZ)**: a DNS zone of rules, loaded by the
resolver, where each rule names a trigger, such as the name asked for, and an action. Unbound, the resolver the
step below uses, answers a listed name with NXDOMAIN ("no such name") for the action written `CNAME .`, and logs every
action it applies when `rpz-log` is on. The step `sse-pop-protective-dns` builds this on the PoP and points the
branch and the laptop at it.

Why write a policy as a DNS zone, rather than in each resolver's own configuration language? Because DNS servers
already know how to copy zones to each other. RPZ was designed by Paul Vixie and Vernon Schryver in 2009, and
Schryver wrote the first patch adding it to BIND in late 2009; their later Internet-Draft explains that because an
RPZ "is a valid DNS zone", it can be transferred between servers like any other, and that this zone transfer from
the producers of a block list to their subscribers "effectively publishes the policy data"
([draft-vixie-dnsop-dns-rpz-00 §2, §10](https://datatracker.ietf.org/doc/html/draft-vixie-dnsop-dns-rpz-00)). A
threat-feed vendor publishes one zone, and every subscriber's resolver, of any brand that supports RPZ, follows it.

The way around it in the card below is not an accident either. DNS over HTTPS was designed with two use cases in
mind, the first being "preventing on-path devices from interfering with DNS operations"
([RFC 8484 §1](https://www.rfc-editor.org/rfc/rfc8484.html#section-1)). A program that sends
its lookups to a DoH server of its own choosing is using the protocol as designed, so a protective resolver
covers the devices set up to use it, and the PoP's other layers have to cover the rest.

```show
title: A lookup that never becomes a connection
text: Step through a laptop asking the PoP's resolver for an allowed name, a listed one, and a program that asks elsewhere.
simplifies: The names are placeholders, and the upstream DNS servers are one node. The NXDOMAIN action and the log option are Unbound's, from its RPZ documentation.
stage:
  nodes:
    lap: {at: [60, 220], label: laptop, kind: host}
    res: {at: [400, 120], label: "PoP resolver + RPZ", kind: cloud}
    up: {at: [740, 40], label: upstream DNS, kind: server}
    good: {at: [740, 220], label: allowed site, kind: server}
    bad: {at: [740, 400], label: listed site, kind: server}
    doh: {at: [400, 400], label: other resolver, kind: server}
  links:
    - {lap-res: DNS}
    - res-up
    - lap-good
    - lap-bad
    - {lap-doh: HTTPS}
simulate:
  - caption: The laptop asks the PoP's resolver for an allowed name. No rule matches, so the resolver asks upstream and hands back the address, and the laptop connects.
    send:
      - {path: [lap, res, up], label: "A? allowed name", color: "#1c7ed6"}
      - {from: lap, to: good, label: "connect", color: "#2b8a3e", at: 1.6}
  - caption: It asks for a name on the block list. The zone's rule for that name says CNAME ., so the resolver answers NXDOMAIN at once, without asking upstream, and writes a log line.
    send:
      - {from: lap, to: res, label: "A? listed name", color: "#1c7ed6"}
      - {from: res, to: lap, label: NXDOMAIN, color: "#c92a2a", at: 0.8}
    ports: {res:lap: {text: rpz-log, tone: warn}}
  - caption: With no address, the laptop has nowhere to connect. No packet leaves for the listed site.
    send:
      - {from: lap, to: bad, label: "no address", color: "#c92a2a", drop: "never sent"}
  - caption: "In the end: one program sends its lookups over HTTPS to a resolver of its own. It gets the real address and connects, and the PoP's resolver never saw the question."
    send:
      - {from: lap, to: doh, label: "A? listed name", color: "#e8590c"}
      - {from: lap, to: bad, label: "connect", color: "#e8590c", at: 1.4}
    ports: {bad:lap: {text: not filtered, tone: warn}}
```

```quiz
question: "The PoP's resolver answers NXDOMAIN for a listed name. A user's browser sends its lookups over DNS over HTTPS to a public resolver instead. What happens when the user opens the listed name?"
choices:
  - text: "The browser gets the real address and connects; only the PoP's web gateway or firewall can still stop it"
    correct: true
    why: "Protective DNS filters the lookups it receives. A program that asks another resolver gets an honest answer, so the next layer, the proxy or firewall, has to catch the connection."
  - text: "The PoP's resolver still blocks it, because all DNS goes through the PoP"
    why: "DNS over HTTPS looks like any other HTTPS connection to the public resolver; the PoP's resolver never sees the question."
  - text: "The browser shows NXDOMAIN, because the name is listed everywhere"
    why: "The list lives in the PoP's resolver only. A public resolver knows nothing about it."
```

## The candid part

- **Your traffic goes through someone else's network.** To filter web traffic, the provider usually
  decrypts it (TLS inspection), so it can read your users' sessions. That
  is a privacy and legal question as much as a technical one.
- **Their outage is your outage.** When the provider's points of presence fail, users lose the
  Internet and every application behind ZTNA at once. Ask what happens then.
- **Latency moves.** A user near a point of presence is fine; one far from it takes a detour on every
  connection.
- **East-west traffic never sees it.** Traffic between two servers in your data center, or two
  workloads in the same cloud network, doesn't go through the provider. Segmentation inside is still
  your job.
- **The identity provider becomes the crown jewel.** If every decision trusts one sign-in service, an
  attacker who takes that over (or a support desk that resets the wrong account) gets everywhere.
- **Moving is hard.** Policies, agents on every laptop and tunnels from every branch all speak one
  vendor's dialect.

None of these make the products bad. They make them a design decision with costs, like any other.

### Two costs you will measure

The labs turn two of those bullets into numbers you take yourself, with no figures given in advance:

- **Latency moves** (`sse-pop-two-pops`). Two PoPs sit at different distances from the branch, set with
  `tc netem`. A lever moves the branch from one to the other, and you measure what the detour costs each
  web request, as in the card under "Which point of presence?".
- **Their outage is your outage** (`sse-pop-pop-outage`). You stop the PoP and compare two answers.
  **Fail-closed**: the branch sends nothing to the Internet until the PoP is back, so users lose it, and nothing
  uninspected leaves. **Fail-open**: the branch edge falls back to its own local breakout, so users keep the
  Internet, without the PoP's inspection. Neither is right for everything. Card payments might fail closed and
  a guest network fail open; you decide per traffic class, and write down why.

In the outage lab, head office decides that the project tracker, `saas.example`, fails open and everything else
fails closed. A small script on `br1`, `pop-watch`, pings `pop2`'s end of the tunnel every second; after three
misses in a row it adds the routing rule that sends the tracker's marked packets out of the broadband.

```show
title: "pop2 fails: one class open, the rest closed"
text: Step through branch 1 losing its PoP, failing open for the project tracker only, and going back when the PoP returns.
simplifies: The DNS server, which is in the fail-open class too, the tunnel's own packets, and br1's local and default rules are left out. Log lines, rules and results from sse-pop-pop-outage.
stage:
  nodes:
    pc1: {at: [60, 220], label: pc1, kind: host}
    br1: {at: [300, 220], label: "br1 + pop-watch"}
    pop2: {at: [600, 80], label: pop2, kind: cloud}
    inet: {at: [600, 380], label: broadband provider}
    saas: {at: [920, 140], label: saas.example, kind: server}
    news: {at: [920, 320], label: www.news.example, kind: server}
  links:
    - pc1-br1
    - {br1-pop2: tunnel}
    - {br1-inet: broadband}
    - pop2-saas
    - pop2-news
    - inet-saas
tables:
  "br1: ip rule":
    columns: [priority, rule]
    rows:
      - ["32766", "from all lookup main"]
  "br1: pop-watch log":
    columns: [time, line]
    rows:
      - ["07:34:44", "watching 10.250.1.2: mark 0x10 fails open to table 10"]
simulate:
  - caption: Everything goes through pop2. pop-watch pings 10.250.1.2, pop2's end of the tunnel, once a second, and its routing rules send every packet to the main table, the tunnel.
    send:
      - {from: br1, to: pop2, label: "ping 10.250.1.2", color: "#868e96"}
  - caption: pop2 stops. Three probes in a row go unanswered, and pop-watch adds a rule at priority 100. Packets marked 0x10, the tracker's, now use table 10, the broadband.
    links: {br1:pop2: down}
    send:
      - {from: br1, to: pop2, label: "ping", color: "#c92a2a", drop: "no answer"}
    tables:
      "br1: ip rule": {set: [["100", "from all fwmark 0x10 lookup 10"]]}
      "br1: pop-watch log": {set: [["07:34:49", "10.250.1.2 missed 3 probes: mark 0x10 fails open (local breakout)"]]}
  - caption: The tracker answers 200 by the broadband, and its log shows the branch's own address, 203.0.113.2. The news site gets nothing; its traffic still goes into the dead tunnel, and fails closed.
    send:
      - {path: [pc1, br1, inet, saas], label: "saas=200", color: "#e8590c"}
      - {from: pc1, to: br1, label: "news=000", color: "#c92a2a", drop: "tunnel down", at: 1.2}
    ports: {br1:inet: {text: fail-open, tone: warn}, br1:pop2: {text: fail-closed, tone: bad}}
  - caption: "In the end: pop2 comes back, three probes in a row are answered, and the rule goes. The tracker's next request arrives from pop2, 198.51.100.6, inspected again."
    links: {br1:pop2: up}
    send:
      - {path: [pc1, br1, pop2, saas], label: "GET /", color: "#2b8a3e"}
    ports: {br1:inet: null, br1:pop2: {text: back in tunnel, tone: ok}}
    tables:
      "br1: ip rule": {del: ["100"]}
      "br1: pop-watch log": {set: [["07:35:03", "10.250.1.2 answers again: mark 0x10 back in the tunnel"]]}
```

```quiz
question: "During the outage, saas.example's log shows the branch's request from 203.0.113.2; after it, from 198.51.100.6. What does the first address tell you?"
choices:
  - text: "The request left by the branch's own broadband, so no PoP inspected or logged it"
    correct: true
    why: "203.0.113.2 is br1's broadband address. Traffic through a PoP arrives with the PoP's address, as 198.51.100.6, pop2's, shows afterwards."
  - text: "pop2 was still inspecting it, using a different address"
    why: "pop2 was down; its traffic to the sites leaves from 198.51.100.6. The branch's address on the server means the PoP wasn't in the path."
  - text: "The branch switched to pop1"
    why: "Then the server would log pop1's address, 198.51.100.2. A branch address means no PoP at all."
```

## What goes wrong and how you'd see it

- **Traffic that never reaches the PoP.** A program that ignores the proxy setting, a device without the agent,
  a class the branch policy sends straight out, a split-tunnel exclusion. The PoP's logs show nothing for it,
  which is the symptom: look for the flow in the branch edge's connection table instead.
- **A certificate warning for one site.** The gateway decrypted a site whose application pins its certificate,
  or a device lacks the gateway's certificate authority. `sse-reading-web-gateway` covers both.
- **Everything slow after a change.** The branch was moved to a distant PoP, or a tunnel to the near one is
  down and traffic took the fallback. The `Via:` header of an answer names the proxy it came through; compare the
  delay to the PoP with the delay from the PoP to the site.
- **A name that won't resolve.** Protective DNS blocked it, rightly or not. The resolver's log line says which
  rule matched, before anyone looks at the firewall.
- **The PoP is up and users still can't reach a private application.** ZTNA is a separate path: check the
  connector inside, which must dial out to the PoP, before the PoP itself.

The card walks the last one in `sse-pop-ztna`. OpenZiti's controller keeps a **terminator** for each service: a
record that says "this service can be reached through this router", made when a connector hosts it.

```show
title: The PoP is up; is anything behind it?
text: Step through checking a private application from the user's side to the connector, the order the ZTNA path runs.
simplifies: The healthy outputs are from sse-pop-ztna; the failure is described, not captured. Each step is one command.
stage:
  nodes:
    home: {at: [60, 220], label: "alice's laptop", kind: host}
    pop1: {at: [360, 220], label: "pop1: ZTNA router", kind: cloud}
    zctl: {at: [360, 40], label: controller zctl, kind: server}
    zconn: {at: [660, 220], label: zconn connector}
    hr: {at: [920, 220], label: HR app, kind: server}
  links:
    - home-pop1
    - pop1-zctl
    - pop1-zconn
    - zconn-hr
tables:
  "zctl: what to read":
    columns: [check, healthy answer]
    rows: []
simulate:
  - caption: alice's request for hr-app gets no answer. The laptop's tunneler is running, so the question is how far the request gets.
    send:
      - {from: home, to: pop1, label: "dial hr-app", color: "#1c7ed6"}
  - caption: Is the PoP up? The controller's router list shows pop1 ONLINE true.
    tables: {"zctl: what to read": {set: [["edge routers", "pop1, ONLINE true"]]}}
    ports: {pop1:zctl: {text: online, tone: ok}}
  - caption: Is anything hosting the service? The terminator list should show hr-app through router pop1. That row exists only while zconn holds its connection to pop1.
    tables: {"zctl: what to read": {set: [["terminators", "hr-app, router pop1"]]}}
    send:
      - {from: zconn, to: pop1, label: "hosting hr-app", color: "#2b8a3e"}
  - caption: "In the end: with pop1 online and no hr-app terminator, the PoP has nowhere to send alice. The next place to look is zconn: is its tunneler running, and can it reach pop1?"
    ports: {pop1:zconn: {text: "no terminator?", tone: warn}}
```

```quiz
question: "alice can't reach the HR application. pop1 shows ONLINE true, and the terminator list has no row for hr-app. Where do you look next?"
choices:
  - text: "At the connector, zconn: is its tunneler running, and can it dial out to pop1?"
    correct: true
    why: "A terminator is made when a connector hosts the service through a router. None means nothing is hosting hr-app, whatever the state of the PoP."
  - text: "At alice's laptop identity and her Dial policy"
    why: "Her identity decides whether she may use the service; it doesn't make terminators. With no terminator, no user could reach hr-app."
  - text: "At pop1, which must be restarted"
    why: "pop1 is online and doing its part. Restarting it doesn't give the service a host."
```

## Security lens

- **Decide fail-open or fail-closed before the outage, per class.** An outage is the worst time to choose, and a
  default nobody chose is still a choice.
- **The PoP holds a certificate authority your devices trust.** Whoever has its key can impersonate any site to
  your users. Ask where that key lives, who can use it, and how it is rotated.
- **Inspection is only as good as its coverage.** Keep a list of what doesn't pass the PoP (east-west traffic,
  unmanaged devices, classes broken out locally, split-tunnel exclusions) and protect those paths some other way:
  segmentation, host firewalls, the branch's own default deny.
- **Logs at the PoP are a record of your users' browsing.** Decide what is kept, for how long and who can read
  it, as you would for any personal data.

## Check your understanding

1. A branch sends all Internet-bound traffic through a tunnel to the PoP. A sales laptop works from a hotel with
   proxy settings but no agent. Which of its traffic does the PoP inspect?

   <details class="deeper"><summary>Answer</summary>

   Only the web traffic of programs that honor the proxy setting. Everything else from the hotel goes straight
   to the Internet. At the branch the same laptop would be covered by the tunnel, whatever the program; away
   from it, only an agent covers all its traffic.

   </details>

2. Why can a CASB that works through a SaaS provider's API see an upload that never passed the PoP?

   <details class="deeper"><summary>Answer</summary>

   It doesn't watch the path; it asks the SaaS application what happened inside the account: files, sharing
   settings, activity. An upload from a home PC lands in the account like any other, and the API reports it,
   though only after it happened.

   </details>

3. In Mplify 117.1's words, what is the OpenZiti tunneler on the laptop, and why?

   <details class="deeper"><summary>Answer</summary>

   A SASE Agent, which the standard counts as a SASE Edge: software on the device that carries the service's
   enforcement and its connection to the provider, wherever the device is.

   </details>

4. The PoP fails. For which of these would you choose fail-open, and why: the guest Wi-Fi, the card payment
   terminals, staff web browsing?

   <details class="deeper"><summary>Answer</summary>

   There's no single right answer; the reasoning matters. Guest Wi-Fi usually fails open: the risk of
   uninspected guest browsing is small and the loss of service is visible. Card terminals usually fail closed:
   uninspected payment traffic is the bigger risk, and payments can queue or fall back to another method. Staff
   browsing depends on what else protects the laptops (an agent, host firewalls) and how long outages last.

   </details>

5. Users at one branch complain the web got slow after the provider "optimized" their routing. What two numbers
   would you compare, and what would each tell you?

   <details class="deeper"><summary>Answer</summary>

   The round trip from the branch to the PoP it now uses, and from that PoP to the site. If the first grew, the
   branch is at a farther PoP (check the `Via:` header for its name) and every connection pays that distance
   several times over. If only the second grew, the PoP is fine and the problem lies beyond it.

   </details>

## Where you'll see this

- `sse-reading-web-gateway`: the web gateway in depth: explicit and transparent proxies, PAC files, the TLS
  decision and malware scanning over ICAP.
- `sse-reading-ztna`: the two ZTNA shapes the labs build, and what CASB and DLP do.
- `sse-pop-web-gateway`, `sse-pop-categories-tls`, `sse-pop-malware-scan`: the gateway at `pop1`.
- `sse-pop-ztna`: private applications without a VPN.
- `sse-pop-fwaas`: the branch tunnel to the PoP, and a firewall that isn't at the branch.
- `sse-pop-protective-dns`: a response policy zone on the PoP's resolver, and the branch and laptop using it.
- `sse-pop-two-pops`, `sse-pop-pop-outage`: the two costs above, measured.
- `security-reading-zero-trust`: the zero trust ideas, and ZTNA against a VPN.
- `sdwan-reading-buying`: these costs again, as questions to ask before buying.

## Reference

- Mplify Alliance, [*Mplify 117.1: SASE Service Attributes and Service Framework Revision*](https://www.mplify.net/resources/mplify-117-1-sase-service-attributes-and-service-framework-revision/) (June 2025, supersedes MEF 117; free to download): §2 abstract ("irrespective of the implementation"), §3 terminology (Actor, Actor Access Connection, SASE Agent, SASE Edge, SASE UNI, Policy End Point, CASB), §7.2 SASE Edge, §7.3 SASE UNI, §7.4 SASE Policy End Point, §7.9 Security Functions (§7.9.1 Middlebox Security Function, §7.9.7 DLP, §7.9.8 Protective DNS), §9.1 where a SASE Edge can be located, §9.1.1 SASE Agent ("the minimal function required"), §9.2.3 Actor Access Connections (TLS per session or IPsec set up once), §9.3.4 session states, §9.6.2.4 CASB, §9.6.2.5 Remote Browser Isolation (benefits and the four models), Appendix A.4 SASE in a box, Appendix B Zero Trust Network Access. Reproduced with permission of Mplify Alliance (the short quotations above).
- [Mplify: "From MEF to Mplify: A New Name for a New Era"](https://www.mplify.net/edge-view-blog/from-mef-to-mplify-a-new-name-for-a-new-era/): the MEF Forum's new name, June 2025
- Gartner, *The Future of Network Security Is in the Cloud* (L. Orans, J. Skorupa, N. MacDonald, 30 August 2019), the report that described SASE; and [*2021 Strategic Roadmap for SASE Convergence*](https://www.gartner.com/en/documents/3999828) (N. MacDonald, N. Smith, L. Orans, J. Skorupa, 25 March 2021), the report that introduced SSE. Both for Gartner subscribers.
- [Secure access service edge (Wikipedia)](https://en.wikipedia.org/wiki/Secure_access_service_edge) and [Network World, "SSE is SASE minus the SD-WAN"](https://www.networkworld.com/article/3652568/sse-is-sase-minus-the-sd-wan.html): public summaries of the two reports; SSE's three core parts; functions delivered at dispersed points of presence, users connecting to the closest
- [NIST SP 800-46 Rev. 2: Guide to Enterprise Telework, Remote Access, and Bring Your Own Device (BYOD) Security](https://csrc.nist.gov/pubs/sp/800/46/r2/final), §3.3 and Appendix C (glossary): split tunneling, its efficiency and its risk
- [Microsoft Learn: Overview: VPN split tunneling for Microsoft 365](https://learn.microsoft.com/en-us/microsoft-365/enterprise/microsoft-365-vpn-split-tunnel): the Optimize endpoints sent around a forced tunnel, and why
- [Cloudflare: Split Tunnels](https://developers.cloudflare.com/cloudflare-one/team-and-resources/devices/cloudflare-one-client/configure/route-traffic/split-tunnels/): exclude and include modes; domain entries that catch other names sharing an address
- [RFC 4786: Operation of Anycast Services](https://www.rfc-editor.org/rfc/rfc4786.html): §2 the definition, §3.1 how routing picks a node, §4.1 route stability for TCP
- [RFC 7871: Client Subnet in DNS Queries](https://www.rfc-editor.org/rfc/rfc7871.html#section-1), §1: why location-based DNS answers go by the resolver
- [Cloudflare blog: The Technical Challenges of Building Cloudflare WARP](https://blog.cloudflare.com/warp-technical-challenges/) (September 2019): clients on the same anycast addresses, reaching the nearest data center (Introduction, Which point of presence?)
- [CISA: Protective Domain Name System (DNS) Resolver](https://www.cisa.gov/resources-tools/services/protective-domain-name-system-dns-resolver): a protective DNS service in use
- [Unbound documentation: Response Policy Zones](https://unbound.docs.nlnetlabs.nl/en/latest/topics/filtering/rpz.html): triggers, the NXDOMAIN action `CNAME .`, `rpz-log`
- [RFC 8484: DNS Queries over HTTPS (DoH)](https://www.rfc-editor.org/rfc/rfc8484.html) (P. Hoffman, P. McManus, October 2018): the lookups a protective resolver doesn't see; §1 its two use cases, the first preventing on-path interference with DNS
- [NIST SP 800-207: Zero Trust Architecture](https://csrc.nist.gov/pubs/sp/800/207/final): the ideas this module builds on, taught in `security-reading-zero-trust`
- [Microsoft Learn: Connect apps with API connectors in Microsoft Defender for Cloud Apps](https://learn.microsoft.com/en-us/defender-cloud-apps/enable-instant-visibility-protection-and-governance-actions-for-your-apps): one product's API-based CASB, as an example (Introduction)
- [tc-netem(8)](https://man7.org/linux/man-pages/man8/tc-netem.8.html): the delay the two-PoP lab adds
- [EICAR: Anti Malware Testfile](https://www.eicar.org/download-anti-malware-testfile/): why the test file exists, its printable characters, EICAR with the Computer Antivirus Research Organization, Paul Ducklin as its original author
- [Proxy auto-config (Wikipedia)](https://en.wikipedia.org/wiki/Proxy_auto-config), History, citing Netscape's own "Navigator Proxy Auto-Config File Format" (March 1996): designed by Netscape in 1996 for Navigator 2.0
- P. Vixie and V. Schryver, [*DNS Response Policy Zones (RPZ)*, draft-vixie-dnsop-dns-rpz-00](https://datatracker.ietf.org/doc/html/draft-vixie-dnsop-dns-rpz-00) (Internet-Draft, June 2018, expired): §2 policy published by zone transfer, §10 history (designed in 2009, first BIND patch late 2009)
