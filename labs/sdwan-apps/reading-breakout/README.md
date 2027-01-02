# Leaving at the branch: backhaul, local breakout and a security point of presence

## Introduction

**Where the module is.** `apps-primer` sorted a branch's flows into classes: voice, the video app, a payroll service, everything else.
Some of those classes go to head office, where their servers are. More and more of them don't: the video app,
the office suite and the payroll service are Software as a Service (SaaS), run by a provider on the Internet.
For those, the question is no longer which tunnel to head office, but **where the traffic leaves the company
network for the Internet**.

**Where the question came from.** Microsoft's network guidance for Microsoft 365 describes the change. In a
traditional network architecture, every outbound Internet connection crossed the corporate network and left
from a central location. As Microsoft's cloud offerings matured, it says, an Internet-facing network spread across many
locations became critical for latency-sensitive cloud services
([Microsoft](https://learn.microsoft.com/en-us/microsoft-365/networking/microsoft-365-network-connectivity-principles)).

**What this lesson does.** There are three answers, and every Software-Defined Wide Area Network (SD-WAN) design picks one per class.
This lesson compares them, lists what a branch has to take over when it chooses the second, and looks at the
address and name lists that SaaS providers publish so that edges can recognize their traffic. It ends where
the `sase-sse` module begins.

The examples use the addresses of the `apps-steer` labs: the laptop `pc1` is `10.1.0.10`, the branch edge
`br1` has the broadband address `203.0.113.2`, head office `hq` leaves the Internet as `198.51.100.2`, and the
lab's video app is `192.0.2.10`.

**Where this lesson fits.** It is the second lesson of `sdwan-apps`, after `apps-primer`. The `apps-steer`
series that follows builds what it describes: `apps-steer-breakout` sends the SaaS class out of the branch,
`apps-steer-saas-paths` picks an exit per app and `apps-steer-flows` reads where each app went.

## Before you start

This lesson goes on from the classes named above. It also assumes:

- Network address translation (NAT), source NAT in particular, and connection tracking (conntrack), from the IP services module: how an edge rewrites a packet's source
  address and recognizes the reply. The lesson explains what they mean for breakout.
- Stateful firewalls, from the security module: zones, and a policy that drops what no rule allows.
- Policy routing: a mark on a packet can send it to a routing table of its own.
- The Domain Name System (DNS): what a resolver does, and what a time to live (TTL) is.

## Three ways out

```mermaid
flowchart LR
  subgraph br[branch]
    pc[laptop] --> e[branch edge]
  end
  e == "1 backhaul: tunnel" ==> hq["head office<br/>firewall, proxy, NAT"]
  hq --> net(("Internet / SaaS"))
  e -- "2 local breakout:<br/>branch broadband" --> net
  e == "3 tunnel to a security<br/>point of presence" ==> pop["provider point of presence<br/>firewall, proxy"]
  pop --> net
```

- **Backhaul.** Every Internet-bound flow goes through a tunnel to head office (or a regional hub), and leaves
  through head office's firewall, web proxy (a server that makes web requests for the users and can inspect them) and
  NAT. One Internet exit, one
  place to inspect and log: as Microsoft's network guidance puts it, "enterprise WANs are often designed to
  backhaul network traffic to a central company head office for inspection before egress to the internet"
  ([Microsoft](https://learn.microsoft.com/en-us/microsoft-365/networking/microsoft-365-network-connectivity-principles)).
- **Local breakout.** The branch edge sends chosen classes straight out of its own broadband connection, with
  its own NAT and firewall. Nothing passes head office.
- **Breakout to a security point of presence (PoP).** The branch sends Internet traffic through a tunnel to the
  nearest site of a security provider, which inspects it and sends it on. This is the Security Service Edge
  (SSE) design that the `sase-sse` module builds.

```show
title: One request to a SaaS service, three ways
text: Step through the path the same request takes in each design.
simplifies: One branch, one head office, one point of presence and one SaaS server; distances are not to scale.
stage:
  nodes:
    pc: {at: [80, 240], label: laptop, kind: host}
    br1: {at: [300, 240], label: branch edge}
    hq: {at: [560, 70], label: head office}
    pop: {at: [560, 410], label: security PoP}
    saas: {at: [880, 240], label: SaaS server, kind: host}
  links:
    - {pc-br1: LAN}
    - {br1-hq: tunnel}
    - {hq-saas: hq Internet}
    - {br1-saas: broadband}
    - {br1-pop: tunnel}
    - {pop-saas: PoP Internet}
simulate:
  - caption: Backhaul. The request crosses the WAN to head office, passes its firewall and proxy, and leaves from head office's Internet address. The reply comes back the same way.
    send:
      - {path: [pc, br1, hq, saas], label: "request", color: "#e8590c"}
      - {path: [saas, hq, br1, pc], label: "reply", color: "#e8590c", at: 0.6}
  - caption: Local breakout. The request leaves on the branch's broadband with the branch's own public address. The path is shortest, and head office sees nothing of it.
    send:
      - {path: [pc, br1, saas], label: "request", color: "#2b8a3e"}
      - {path: [saas, br1, pc], label: "reply", color: "#2b8a3e", at: 0.6}
  - caption: Breakout to a PoP. The request goes through a tunnel to the provider's nearest PoP, is inspected there, and leaves from the PoP's address.
    send:
      - {path: [pc, br1, pop, saas], label: "request", color: "#1971c2"}
      - {path: [saas, pop, br1, pc], label: "reply", color: "#1971c2", at: 0.6}
  - caption: In the end the three differ in two things, the length of the path and who inspects it. Backhaul and the PoP both add a detour and inspect; local breakout adds none and leaves inspection to the branch.
    ports: {br1:pc: {text: "choose per class", tone: ok}}
```

| | Backhaul | Local breakout | Breakout to a PoP |
|---|---|---|---|
| Path to the SaaS | branch to head office, then the Internet | the shortest: branch to the Internet | branch to the nearest PoP, then the Internet |
| Who inspects | head office's firewall and proxy | the branch edge, or nobody | the provider |
| Public source address | head office's | each branch's own | the provider's |
| Load on head office | all branch Internet traffic, in and out of its Internet link | none | none |
| When head office's link fails | every branch loses the Internet | branches keep it | branches keep it |
| When the PoP fails | not affected | not affected | the classes sent there lose the Internet, unless they fall back |

### Why backhaul hurts SaaS

Backhaul made sense when the applications lived at head office: the traffic was going there anyway. A SaaS provider's servers are somewhere else. Now every branch request crosses the WAN to head office, passes its proxy and firewall,
leaves on head office's Internet link, and the reply makes the same trip back.

The table above shows the two
side effects: head office's link carries every branch's Internet traffic twice, in and out, and when that link
fails every branch loses the Internet with it.

Microsoft's guidance for its office suite calls the detour a **network hairpin**: traffic "first directed to
another intermediate location (such as security stack, cloud access broker, or cloud-based web gateway),
introducing latency and potential redirection to a geographically distant endpoint." It describes its service as
reached through "highly distributed service front doors", the provider's entry points near its users, and says "the best user experience is achieved by
allowing the customer network to route user requests to the closest Microsoft 365 service entry point."

That is one provider's guidance for its own service, quoted here as an example of the argument. The trade-off
is this lesson's subject: local breakout buys a shorter path and takes load off head office, at the cost of
moving NAT, the firewall, DNS and logging out to every branch. The same document lists the costs it asks the customer to accept,
and the section on published lists below comes back to them.

### Why breakout to a PoP exists

Local breakout gives up head office's inspection. Breakout to a PoP gets it back, run by a provider, close to
the branch, without the trip to head office. Its costs, which `sse-primer` takes up, follow from the design:
the provider's outage is yours, the detour depends on how near the PoP is, and to inspect web traffic the
provider usually decrypts it. The `sase-sse` module measures two of them (`sse-pop-two-pops`, `sse-pop-pop-outage`).

### A fourth answer: regional exits

Between one exit at head office and one at every branch sit regional exits: the hubs of
`wan-reading-overlay-scale`'s regional design each get an Internet exit, and branches leave through the hub of
their region. Microsoft's guidance names it as a step for networks with "only one egress point": "add regional
egress points to enable users to connect to the closest Microsoft 365 entry point."

It also says what it is a
step toward: "while regional egress can work well", its preferred model is egress "at the user's location".
Regional exits keep inspection in a few places the company runs, at the cost of a shorter detour.

### Choosing per class

The choice is not one for the whole branch. Each class from `apps-primer` gets its own exit, and the reasons
differ:

| Class (example) | Exit | Why |
|---|---|---|
| Voice to head office's call server | tunnel to head office | the server is at head office; this isn't Internet traffic at all |
| The office suite and the video app | local breakout | SaaS the security team has reviewed, sensitive to delay, recognized by name or by the provider's list |
| General web browsing | security PoP or head office | unknown destinations need the web proxy's inspection |
| Payroll SaaS | head office while the service accepts sign-ins only from head office's address; local breakout once the branch addresses are added | the service's own restriction decides, not the network |
| Guest Wi-Fi | local breakout, nothing else | guests may reach the Internet and nothing of the company's (below) |
| Anything not classified | the default: head office | an unknown flow keeps the inspection path |

In the `apps-steer` labs the payroll server has no such restriction, so `payroll.example` breaks out with the
other two SaaS apps; the breakout lab's Further consideration asks what changes when it has one.

The last row is the one to get right. A default of "break out" turns every misclassification into traffic that
skips inspection; a default of "head office" turns it into a detour. The second is a performance problem you
can see in a measurement, the first a security problem nobody sees.

```quiz
question: "A new web app's name was left out of br1's SaaS name list, so its flows get no class mark. With a default of head office, what happens to them, and what would a default of local breakout change?"
choices:
  - text: "They go through head office and its web filter, a little slower; with a breakout default they would leave on broadband with no inspection, and nobody would notice"
    correct: true
    why: "The default is what every unclassified flow gets. Head office as the default makes a missed name a detour you can measure; breakout as the default makes it an uninspected flow."
  - text: "They are dropped until someone adds the name"
    why: "The default route sends them somewhere; only an egress rule drops flows, and it drops those that try the broadband without a class."
  - text: "Nothing changes either way, because the SaaS checks the user's sign-in"
    why: "The sign-in protects the SaaS account, not the branch: the question is whether the company's inspection sees the flow."
```

## What moves to the branch

With backhaul, a branch is a Local Area Network (LAN) and a tunnel; head office does the rest. With local breakout, every job head
office's Internet edge did for that traffic now has to be done at the branch.

### NAT

Why does a branch need NAT at all? Because there were never going to be enough IPv4 addresses. NAT was proposed as a way to reuse
addresses: private addresses inside a site, translated at its border, so the same addresses can be "reused in other domains"
([Request for Comments (RFC) 1631](https://www.rfc-editor.org/rfc/rfc1631.html); the story is in the fold below).

<details class="deeper"><summary>Going deeper: where NAT came from</summary>

**Where NAT came from.** In May 1994,
Kjeld Egevang and Paul Francis opened RFC 1631 with "the two most compelling problems facing the IP
Internet are IP address depletion and scaling in routing", and proposed address reuse at the border of a stub domain
([RFC 1631](https://www.rfc-editor.org/rfc/rfc1631.html)). Their conclusions say NAT "may be a good short term solution", and list its
"negative characteristics" too. The memo's acknowledgments give the idea's path: it is based
on a paper by Paul Francis (formerly Tsuchiya) and Tony Eng in Computer Communication Review, January 1993,
and "Paul had the concept of address reuse from Van Jacobson"; Kjeld Borch Egevang edited it into the RFC. RFC 3022
replaced it in January 2001.

</details>

RFC 3022, which replaced RFC 1631, is direct about the price: NAT has "the disadvantage of
taking away the end-to-end significance of an IP address, and making up for it with increased state in the
network" ([RFC 3022 §1](https://www.rfc-editor.org/rfc/rfc3022.html#section-1)). That state is what the rest of
this section is about: every flow that breaks out has a translation entry on one edge, and only that edge.

The branch's broadband provider routes only the branch's public address, so flows that leave there are
translated to it: source NAT (masquerade) on the broadband interface. RFC 3022 describes traditional NAT as it
is used here: "sessions are uni-directional, outbound from the private network." The SaaS server answers the
branch's public address, and the edge translates the answer back using the flow's NAT entry. `services-nat`
built it; you run the commands below in `apps-steer-breakout`, where each lab site answers with the address it
saw.

```show
title: Two classes, two exits, two source addresses
text: The breakout lab's check after the NAT rule, as pc1 printed it.
simplifies: One run of apps-steer-breakout after Task 1; the docs.example line is cut.
scene: {type: terminal, host: "root@pc1", prompt: "#", from: "apps-steer-breakout after Task 1, run of Dec 24"}
simulate:
  - caption: "The video app is in the SaaS class (mark 0x20). It left on br1's broadband and saw br1's public address, 203.0.113.2: masquerade rewrote 10.1.0.10."
    run:
      cmd: curl -sk https://video.example/; curl -sk https://news.example/
      out: |
        video.example: hello, seen from 203.0.113.2
        news.example: hello, seen from 198.51.100.2
      hl: {"seen from 203.0.113.2": ok}
  - caption: "The news site isn't in the class. It went through the tunnel to head office and saw hq's address, 198.51.100.2."
    run:
      hl: {"seen from 198.51.100.2": info}
  - caption: "The path to the video app: br1's LAN address, then the broadband provider's router 203.0.113.1, then the app. Head office isn't on it."
    run:
      cmd: traceroute -n 192.0.2.10
      out: |
        traceroute to 192.0.2.10 (192.0.2.10), 30 hops max, 60 byte packets
         1  10.1.0.1  0.137 ms
         2  203.0.113.1  0.156 ms
         3  192.0.2.10  0.168 ms
      hl: {"203.0.113.1": ok}
  - caption: In the end one laptop reaches the Internet with two public addresses, one per exit. Each exit's NAT entries belong to that exit alone.
    run:
      hl: {"192.0.2.10  0.168 ms": ok}
```

Two consequences matter for SD-WAN:

- **The reply must come back on the same link.** The NAT entry exists only on the edge that made it, for the
  broadband address it used. A flow that left by breakout can't be moved to the head office tunnel half-way: the
  server would see a new source address and no connection. That is the "split flow" of `apps-primer` again, and
  why breakout decisions are made per flow, when it starts.
- **The SaaS sees a new address.** If a SaaS account was set up to accept sign-ins only from head office's
  public address, branch users who break out will be refused. Breakout needs the branch addresses added there,
  or that class kept on backhaul.

For the User Datagram Protocol (UDP), the mapping has to outlive quiet moments. A Transmission Control Protocol (TCP) connection opens and closes with packets the NAT can
see, but UDP has no such signals, so a NAT can only guess when a UDP conversation is over by how long it has
been silent.

RFC 4787 §4.3 requires that "a NAT UDP mapping timer MUST NOT expire in less than two minutes"
(REQ-5), with an exception for well-known ports (REQ-5a), and recommends "a default value of five minutes or
more" (REQ-5c). The justification is the cost on the other side: the timer has to be "long enough to avoid
too-frequent timer refresh packets" ([RFC 4787 §4.3](https://www.rfc-editor.org/rfc/rfc4787.html#section-4.3)).

The exception exists because some UDP protocols use very short-lived connections, and keeping them all "could
cause considerable load on the NAT". Real-time UDP flows send often enough; a long-lived flow that goes quiet
needs keepalives, as the tunnels behind NAT did in `wan-reading-overlay-scale`.

```quiz
question: "br1's broadband gets slow during a download that broke out locally. Why can't the edge move that TCP connection to the head office tunnel?"
choices:
  - text: "The connection's NAT entry uses the broadband address; through head office the server would see 198.51.100.2, a new source with no connection"
    correct: true
    why: "Traditional NAT keeps the mapping on the edge that made it, for the address it used; only new flows can take the new exit."
  - text: "Tunnels can't carry TCP"
    why: "They carry any IP traffic; the problem is the public source address, not the tunnel."
  - text: "Head office's firewall drops all SaaS traffic"
    why: "Backhaul works for new flows; that is the usual fallback."
```

### Replies on another path: asymmetry and reverse-path filtering

A reply that comes back somewhere else than its request left breaks breakout in two ways. The first is NAT:
in a branch with two edges, a reply that reaches the edge that didn't translate the request finds no NAT entry
there and is dropped. Each edge's breakout traffic must come back to that edge, which it does when each edge
translates to its own broadband address. `firewall-inspection-asymmetry` shows the same problem with a stateful
firewall on one of two paths.

The second is a check the edge itself makes. **Reverse-path filtering** (RFC 3704) asks of each arriving
packet: would I send a packet to this source out of the interface it came in on? It is one way to implement
the **ingress filtering** (checking the source address of what enters a network) of Best Current Practice (BCP) 38, RFC 2827, which exists because denial-of-service attacks "frequently spoof
other systems' source addresses"; filtering at the edge suppresses such packets and lets attacks be traced
"back to at least their source networks".

RFC 3704, written by Fred Baker and Pekka Savola in March 2004, is about the case
that strict filtering handles badly: multihomed networks, which have more than one connection out, and asymmetric ones. It
lists "at least five ways" to do
ingress filtering ([RFC 3704 §1, §2](https://www.rfc-editor.org/rfc/rfc3704.html#section-2)).

Two of those ways matter on Linux. In **strict** mode the answer must be yes; in **loose** mode it is enough
that some route leads back to the source.

Between them sits feasible-path mode (§2.3), which also accepts the
alternative paths a routing protocol knows about; the Linux setting has no value for it.
Linux sets it per interface with the `rp_filter` sysctl: 0 off, 1 strict, 2 loose.

Breakout is asymmetric by design on `br1`. The video app's request leaves `eth3` because table 200 sends class
`0x20` there, but `br1`'s main table, the one the check reads, sends `192.0.2.10` to the tunnels (head office
advertises the default route).

In strict mode the reply from `192.0.2.10` on `eth3` fails the check. That is
why `apps-steer`'s start-up script sets `rp_filter=2` on `br1`'s interfaces, with the comment "broken-out replies
arrive on eth3 while the default route points at the tunnels".

```show
title: A broken-out reply meets the reverse-path check
text: Step through the check br1 makes on the video app's reply.
simplifies: br1's two tunnels are drawn as one link to hq; the reply's NAT reversal is left out.
stage:
  nodes:
    pc1: {at: [80, 200], label: "pc1 10.1.0.10", kind: host}
    br1: {at: [340, 200], label: br1}
    hq: {at: [620, 60], label: hq}
    video: {at: [880, 200], label: "video 192.0.2.10", kind: host}
  links:
    - {pc1-br1: LAN}
    - {a: br1, b: video, label: broadband, a_if: eth3}
    - {br1-hq: tunnels}
    - {hq-video: hq Internet}
simulate:
  - caption: "The request has mark 0x20, so table 200 sends it out eth3, translated to 203.0.113.2."
    send:
      - {path: [pc1, br1, video], label: "request", color: "#2b8a3e"}
  - caption: "The reply from 192.0.2.10 arrives on eth3. br1 looks up the way back to 192.0.2.10 in its main table: the default route, into the tunnels to hq."
    send:
      - {path: [video, br1], label: "reply", color: "#2b8a3e"}
    ports: {br1:hq: {text: "route back", tone: info}}
  - caption: "Strict mode (rp_filter=1): the way back isn't eth3, so the check fails and the reply is discarded."
    send:
      - {path: [video, br1], label: "reply", color: "#c92a2a", drop: "strict RPF"}
    ports: {br1:eth3: {text: "rp_filter=1", tone: bad}}
  - caption: "Loose mode (rp_filter=2), as apps-steer sets it: some route leads back to 192.0.2.10, so the check passes and the reply goes on to pc1. In the end loose mode keeps breakout working, and still drops sources with no route at all."
    send:
      - {path: [video, br1, pc1], label: "reply", color: "#2b8a3e"}
    ports: {br1:eth3: {text: "rp_filter=2", tone: ok}}
```

<details class="deeper"><summary>Going deeper: which value Linux uses, and keeping strict mode with marks</summary>

The kernel's `ip-sysctl` documentation defines the three values: 0 is "No source validation"; 1 is strict
mode, where the packet fails "if the interface is not the best reverse path"; 2 is loose mode, where it fails
only "if the source address is not reachable via any interface". It also says "the max value from
conf/{all,interface}/rp_filter is used". So `all=1` with `eth3=2` gives 2, but `all=1` with `eth3=0` gives 1:
setting one interface to 0 doesn't turn the check off while `all` is 1. That is why `apps-steer`'s script sets
`all`, `default` and each interface.

A second sysctl, `src_valid_mark`, decides whether the packet's firewall mark takes part in the check's route
lookup. At 0 (the default) it doesn't, which the documentation says "allows for asymmetric routing
configurations utilizing the fwmark in only one direction". At 1 "the fwmark of the packet is included",
which "permits rp_filter to function when the fwmark is used for routing traffic in both directions".

An edge
that restores the class mark onto replies before routing could keep strict mode that way: the lookup for a
reply with mark `0x20` would read table 200, whose default is `eth3`. Loose mode is the simpler choice, and the
one the labs make.

RFC 3704 itself says strict reverse-path forwarding "is only applicable in places where routing is
symmetrical" (§2.2), and describes loose mode as a "route presence check" (§2.4). A branch edge with breakout
is exactly a place where routing isn't symmetrical.

</details>

```quiz
question: "An edge has net.ipv4.conf.all.rp_filter=1 and, to fix breakout, someone set net.ipv4.conf.eth3.rp_filter=0. Do broken-out replies on eth3 get through?"
choices:
  - text: "No: Linux uses the larger of the all and interface values, so eth3 is still checked in strict mode (1)"
    correct: true
    why: "The kernel documentation says the max of conf/all and conf/<interface> is used. Setting eth3 to 2 would give 2, loose; 0 is outvoted by all=1."
  - text: "Yes: the interface's own value always wins"
    why: "For rp_filter the larger value wins, not the more specific one; 0 can't override all=1."
  - text: "Yes, because the reply carries the class mark and the check reads table 200"
    why: "Only with src_valid_mark=1 does the mark take part in the check's lookup; by default it doesn't."
```

### A firewall: inbound default deny and an egress rule

The broadband interface is now an Internet edge. Inbound, it accepts what it already accepted for the tunnels
(the tunnel ports) and the replies to flows the branch started, which connection tracking recognizes; everything
else is dropped. That is the default-deny policy of `security-firewalls-zones`, applied to one more interface.

```show
title: br1's broadband before and after default deny inbound
text: The breakout lab's port test from the video app's server, then br1's drop counters.
simplifies: One run of apps-steer-breakout; the counters are grepped out of the full table.
scene:
  - {type: terminal, id: video, host: "root@video (the Internet)", prompt: "#", from: "apps-steer-breakout before and after Task 2, run of Dec 24"}
  - {type: terminal, id: br1, host: "root@br1", prompt: "#", from: "apps-steer-breakout after Task 2, run of Dec 24"}
simulate:
  - caption: "Before the inbound policy: a host on the Internet opens a TCP connection to br1's BGP port, 179, on the broadband address. It is open."
    run:
      video:
        cmd: "timeout 3 bash -c '</dev/tcp/203.0.113.2/179' && echo open || echo closed"
        out: |
          open
        hl: {open: bad}
  - caption: "After the policy (replies to what the branch started, the tunnel from hq, then drop): the same test times out."
    run:
      video:
        cmd: "timeout 3 bash -c '</dev/tcp/203.0.113.2/179' && echo open || echo closed"
        out: |
          closed
        hl: {closed: ok}
  - caption: "br1's input chain counted the test's packets, 8 of them with the retries; the forward chain dropped nothing."
    run:
      br1:
        cmd: nft list table inet edge | grep drop
        out: |
          iifname "eth3" counter packets 8 bytes 480 drop
          iifname "eth3" counter packets 0 bytes 0 drop
        hl: {"packets 8 bytes 480": ok}
  - caption: "The tunnel to hq still answers. In the end only replies and the tunnel come in on the broadband, and every refused packet is a number you can read."
    run:
      br1:
        cmd: ping -c2 -W1 10.202.0.2
        out: |
          2 packets transmitted, 2 received, 0% packet loss, time 1002ms
        hl: {"0% packet loss": ok}
```

Outbound matters as much. Local breakout is a choice per class: the SaaS classes may leave locally, everything
else still goes to head office. Routing alone says that only as long as every route is right. The **egress
rule** says it as policy: a flow from a LAN that leaves on the broadband without a breakout class is dropped
and logged, not sent.

Then a wrong route, a too-broad list or a test left behind becomes a counter that grows,
not traffic around the inspection path. `firewall-site-edge` writes egress filters, and `apps-steer-breakout`
adds one to `br1`.

<details class="deeper"><summary>Going deeper: the shape of an egress rule on br1</summary>

An egress rule for breakout runs on the **forward** hook, where packets that `br1` routes from one interface to
another pass, and matches what leaves the broadband (`oifname "eth3"`). The tunnels' own packets don't pass
there: `br1` makes them itself, so they go through the output hook. A sketch in the labs' names:

```text
chain egress {
  type filter hook forward priority filter; policy accept;
  oifname "eth3" ct mark 0x20 accept
  oifname "eth3" log prefix "egress-drop " counter drop
}
```

| Part | Meaning |
|---|---|
| `hook forward` | only traffic routed through `br1`, from the LANs to the broadband |
| `ct mark 0x20 accept` | flows the classifier put in the SaaS class leave |
| `log prefix "egress-drop "` | a kernel log line per refused packet, with a prefix to find them by |
| `counter drop` | count and drop the rest |

Replies come in, not out, so the rule doesn't touch them; the inbound chains above deal with those. The lab's
own rule may name its chain and counters differently: read it there. A guest segment adds one line of its own,
in the next section.

</details>

```quiz
question: "On br1, someone testing a new route adds a main-table default via eth3. pc1 opens news.example, which has no class mark. With the egress rule in place, what happens, and where do you see it?"
choices:
  - text: "The flow is dropped on its way out eth3 and logged; the egress rule's counter grows, and the news site doesn't load until the route is fixed"
    correct: true
    why: "The rule lets only marked flows out of the broadband. A routing mistake turns into a visible drop, not into traffic that skips head office's web filter."
  - text: "It loads through head office, because the egress rule redirects it to the tunnel"
    why: "A filter rule drops or accepts; it doesn't reroute. The route sent it to eth3, and the rule refused it."
  - text: "It loads directly with br1's address, because masquerade translates every LAN flow on eth3"
    why: "NAT runs at postrouting, after the forward hook's filter; the drop comes first. Without the egress rule, this is exactly what would happen."
```

### Guest Wi-Fi: out, and nowhere else

A guest network is the one class that should only ever break out. Guests need the Internet and nothing of the
company's; sending their traffic to head office spends the WAN on it and puts unknown devices on the path to
company servers. Microsoft's guidance lists "separating unmanaged devices to guest Wi-Fi networks" among the
ways to shrink what the WAN edge must protect.

What makes it a guest segment is what it cannot reach. It gets its own interface or virtual LAN (VLAN) and its
own address range, its own NAT on the broadband, a public resolver and not the company's split DNS (explained in the next section), and a rule
that drops anything from the guest range to company addresses.

In an SD-WAN with segments, as in
`wan-overlay-mesh-segments`, the guest segment simply has no route to head office: there is nothing to filter
because there is no path. `wifi-personal-guest` builds the same separation on a home-style access point.

```show
title: A guest segment that only breaks out
text: Step through what a guest laptop can and can't reach from the branch.
simplifies: One guest laptop and one staff laptop; the Wi-Fi itself, the guests' resolver and the segment's addresses are left out.
stage:
  nodes:
    guest: {at: [80, 80], label: guest laptop, kind: host}
    pc1: {at: [80, 340], label: staff laptop, kind: host}
    br1: {at: [360, 210], label: branch edge}
    saas: {at: [860, 80], label: Internet site, kind: host}
    hq: {at: [860, 340], label: head office}
  links:
    - {guest-br1: guest}
    - {pc1-br1: staff LAN}
    - {br1-saas: broadband}
    - {br1-hq: tunnel}
simulate:
  - caption: A guest opens a web site. The flow leaves on broadband with the branch's public address, like any breakout class.
    send:
      - {path: [guest, br1, saas], label: "guest · out", color: "#2b8a3e"}
  - caption: The guest tries a company server at head office. The guest segment has no route into the tunnel, and the edge's rule drops guest-to-company traffic as well.
    send:
      - {path: [guest, br1, hq], label: "guest → company", color: "#c92a2a", drop: "no company route"}
  - caption: The staff laptop's company traffic still takes the tunnel, untouched by the guests.
    send:
      - {path: [pc1, br1, hq], label: "staff", color: "#1971c2"}
  - caption: In the end guests have the Internet and nothing else, and none of their traffic crosses the WAN.
    ports: {br1:guest: {text: "breakout only", tone: ok}}
```

```quiz
question: "Why should a guest segment use a public resolver and not the branch resolver that forwards internal names to head office?"
choices:
  - text: "The split DNS would answer guests with the company's internal names and addresses, telling them what exists even if the firewall then blocks it"
    correct: true
    why: "Internal names map out the company's servers. A segment that can't reach them has no reason to resolve them, so guests get only public answers."
  - text: "Because the branch resolver can't answer more than one VLAN"
    why: "A resolver can listen on many interfaces; the reason is what it would tell the guests, not what it can do."
  - text: "So that guest traffic is recognized as SaaS"
    why: "Guests break out whatever they open; their class comes from the segment they're in, not from DNS-learned sets."
```

### DNS: a resolver at the branch, and what it filters

The branch also needs a DNS resolver of its own. Microsoft's guidance puts it bluntly:
"it's important to implement both local DNS and local internet egress together." Its reason is where the
answers lead: with local name resolution, traffic "can connect to Microsoft 365 front end servers as close as
possible to the user." A branch that breaks out locally but resolves at head office may be sent to front doors
chosen for head office. The same guidance recommends "local DNS servers in branch locations".

A branch resolver is also what the DNS-learned sets of `apps-primer` need, so in an SD-WAN design it does two
jobs. It must still forward the company's internal names to head office's resolvers over the tunnel: only the
public names are resolved locally. This is usually called split DNS. On `br1` the resolver is dnsmasq on
`10.1.0.1`, asking the lab's DNS server `192.0.2.53`, which answers with a time to live (TTL) of 300 seconds.

A third job comes with the second: **filtering at the resolver**. Breakout skipped head office's web filter
for the SaaS classes, but every flow still starts with a name, and the branch resolver sees every name. A
resolver that refuses known-bad names stops those connections before they start, for every class. The Protective DNS service of the Cybersecurity and Infrastructure Security Agency (CISA), for example, "evaluates each query against applicable CISA global and
organization-specific DNS security policies". `sse-pop-protective-dns` builds a filtering resolver in the PoP.

```show
title: Three questions to the branch resolver
text: Step through what br1's resolver does with a public name, an internal name and a blocked name.
simplifies: Head office's resolver and the blocked name are not in the apps-steer labs; the lab names and the TTL are from its configs.
stage:
  nodes:
    pc1: {at: [80, 220], label: "pc1", kind: host}
    br1: {at: [340, 220], label: "br1 resolver 10.1.0.1"}
    dns: {at: [860, 80], label: "lab DNS 192.0.2.53", kind: server}
    hq: {at: [860, 360], label: "head office DNS", kind: server}
  links:
    - {pc1-br1: LAN}
    - {br1-dns: broadband}
    - {br1-hq: tunnel}
simulate:
  - caption: "pc1 asks for video.example. br1 forwards it to the lab's DNS server, which answers 192.0.2.10 with a TTL of 300 s; br1 passes the answer on and dns-sets puts 192.0.2.10 into the SaaS set."
    send:
      - {path: [pc1, br1, dns], label: "video.example?", color: "#1971c2"}
      - {path: [dns, br1, pc1], label: "192.0.2.10 TTL 300", color: "#2b8a3e", at: 0.6}
    ports: {br1:pc1: {text: "set += 192.0.2.10", tone: ok}}
  - caption: An internal name goes through the tunnel to head office's resolver, the only one that knows it. That is split DNS.
    send:
      - {path: [pc1, br1, hq], label: "internal name?", color: "#1971c2"}
      - {path: [hq, br1, pc1], label: "internal address", color: "#2b8a3e", at: 0.6}
  - caption: A name on the block list is answered at br1 with "no such domain" (NXDOMAIN) and never forwarded. No address, so no connection.
    send:
      - {path: [pc1, br1], label: "blocked name?", color: "#1971c2"}
      - {path: [br1, pc1], label: "NXDOMAIN", color: "#c92a2a", at: 0.6}
  - caption: In the end one resolver at the branch gives near answers for public names, internal answers through the tunnel, fills the SaaS sets, and refuses what policy blocks.
    ports: {br1:pc1: {text: "three jobs", tone: ok}}
```

A resolver filter works only for clients that use the resolver. A laptop or browser set to its own encrypted
resolver, DNS over Hypertext Transfer Protocol Secure (HTTPS), or DoH (RFC 8484), sends its questions inside HTTPS, which is web traffic encrypted with Transport Layer Security (TLS), to someone else: the branch never
sees them, the block list doesn't apply, and the DNS-learned sets miss its answers. `apps-primer` covers what a
company does about it.

<details class="deeper"><summary>Going deeper: a block list in dnsmasq, and what to log</summary>

dnsmasq, `br1`'s resolver, has the simplest form of it: an `address` line with a domain and no address. Its
manual says "one or more domains with no address returns a no-such-domain answer": its example,
`--address=/example.com/`, "returns NXDOMAIN for example.com and all its subdomains". A block list is a list of
such lines. A line with `#` as the address returns the null address `0.0.0.0` (and `::`) instead.
Larger resolvers load whole feeds of names; the idea is the same, an answer the policy writes instead of the
real one.

Two cautions. A block list is an input from outside, like the SaaS lists below: fetch it centrally and check
the change before it reaches every branch, or one bad entry blocks a name the business needs. And the
resolver's query log, which `br1` keeps with `log-queries` ("Log the results of DNS queries handled by
dnsmasq"), names who asked for what: it falls under the logging rule in the next section.

</details>

```quiz
question: "A browser on pc1 is set to use its own DNS over HTTPS resolver. pc1 opens video.example. What happens to the flow's class and to br1's block list?"
choices:
  - text: "br1's resolver never sees the question, so the SaaS set isn't filled from it and the block list doesn't apply; the flow takes the default exit unless another method, such as the server name, recognizes it"
    correct: true
    why: "The DNS-learned set and the block list both live at the resolver. A client that asks someone else bypasses both; a classifier that reads the TLS server name still sees the connection."
  - text: "br1 decrypts the DNS over HTTPS query and filters it anyway"
    why: "DoH is HTTPS; the edge sees a TLS connection to the DoH server, not the name inside."
  - text: "The flow breaks out, because DoH answers are always nearer"
    why: "The exit follows the class; with no class mark the flow takes the default, here head office."
```

### Logging and flow records

At head office, one firewall and one proxy logged every branch's Internet traffic. With breakout, that record
is spread over every branch edge. An incident responder asking "which laptops connected to this address
yesterday?" now needs the answer from fifty places. Each edge therefore sends its logs to a central collector
over the tunnel. `apps-primer`'s rule for those logs still holds: log what security and troubleshooting need,
per class where that's enough, and keep per-user names no longer than necessary.

For traffic, the standard form is a **flow record**: one line per conversation, with addresses, ports, packets
and bytes, exported in the IP Flow Information Export (IPFIX) protocol, RFC 7011. RFC 7011 calls the device
that sends records an **Exporter** and the one that receives them a **Collector**.

Where the edge watches
decides what the records say. On `br1`'s LAN side, `eth1`, a record names `10.1.0.10`, the laptop; on the
broadband, `eth3`, the same flow has already been translated to `203.0.113.2`, and every laptop looks alike.
`flow-primer` and `flow-edge-export` build the exporter and the collector; `apps-steer-flows` exports `br1`'s
flows and reads them by class.

```show
title: One flow, two places to watch it
text: Step through what a flow exporter on br1 records on each side of the NAT.
simplifies: One flow; the exporter's cache, timeouts and templates are left out (flow-primer covers them).
stage:
  nodes:
    pc1: {at: [80, 220], label: "pc1 10.1.0.10", kind: host}
    br1: {at: [360, 220], label: "br1 exporter"}
    video: {at: [860, 80], label: "video 192.0.2.10", kind: host}
    col: {at: [860, 380], label: "collector at hq", kind: server}
  links:
    - {a: pc1, b: br1, label: LAN, b_if: eth1}
    - {a: br1, b: video, label: broadband, a_if: eth3}
    - {br1-col: tunnel}
simulate:
  - caption: "Watched on eth1, before NAT: the record reads 10.1.0.10 → 192.0.2.10:443. It names the laptop."
    send:
      - {path: [pc1, br1], label: "10.1.0.10 → 192.0.2.10", color: "#1971c2"}
    ports: {br1:eth1: {text: "sees the laptop", tone: ok}}
  - caption: "Watched on eth3, after NAT: the same flow reads 203.0.113.2 → 192.0.2.10:443. Every laptop at the branch has that source."
    send:
      - {path: [br1, video], label: "203.0.113.2 → 192.0.2.10", color: "#2b8a3e"}
    ports: {br1:eth3: {text: "sees the branch", tone: warn}}
  - caption: The exporter sends its records through the tunnel to the collector, IPFIX over UDP port 4739.
    send:
      - {path: [br1, col], label: "IPFIX records", color: "#e8590c"}
  - caption: "In the end the collector groups records by class, matching destinations against the SaaS sets (or a DSCP field per class), and the LAN-side records answer which laptop."
    ports: {col:br1: {text: "per class", tone: ok}}
```

<details class="deeper"><summary>Going deeper: which IPFIX fields carry the class</summary>

An IPFIX record is a list of **Information Elements**, each with a number in the Internet Assigned Numbers Authority's (IANA's) IPFIX registry. A few
that matter for breakout:

| Element (ID) | What it carries | Use at a breakout edge |
|---|---|---|
| `sourceIPv4Address` (8), `destinationIPv4Address` (12) | the addresses as watched | the laptop (LAN side) or the branch (broadband side) |
| `ipClassOfService` (5) | the IP header's class of service byte, which holds the DSCP | a class, if the edge marks each class with its own DSCP |
| `applicationId` (95) | an application identifier, "per RFC 6759" | a classifier's verdict, where the exporter has one |
| `postNATSourceIPv4Address` (225) | the source after NAT | both sides of the translation in one record |
| `octetDeltaCount` (1), `packetDeltaCount` (2) | bytes and packets | volume per class and per exit |

What an exporter can send depends on what it sees. A packet-capture exporter such as softflowd reads packet
headers, so it sees addresses, ports and the DSCP byte, but not the edge's connection-tracking marks; the class
then comes from the collector matching destinations against the same sets, or from a DSCP the edge set. An
exporter built into the forwarding path can add NAT and application fields. Either way, a record keeps the
laptop's address: the same short-retention rule applies to it as to any per-user log.

Why does an IPFIX record describe itself with numbered elements instead of a fixed layout? The answer is in
its ancestor. Cisco's NetFlow version 9, documented by Benoit Claise in October 2004, uses templates, and
the RFC lists as an advantage that with earlier versions "adding a new field in the flow record implied a new version of the export
protocol format and a new version of the NetFlow collector" ([RFC 3954 §1](https://www.rfc-editor.org/rfc/rfc3954.html#section-1)).

With a template, the exporter first describes the layout of its records, and a collector that knows the
template can read fields it was never built for. IPFIX, RFC 7011, keeps that model; its version number is NetFlow version 9's incremented by one ([RFC 7011 §3.1](https://www.rfc-editor.org/rfc/rfc7011.html#section-3.1)).

The template model has a cost over UDP: a collector that missed the template can't read the records. RFC 7011
therefore requires that an exporter using UDP "MUST periodically retransmit each active Template at regular
intervals" ([RFC 7011 §8.4](https://www.rfc-editor.org/rfc/rfc7011.html#section-8.4)). A collector that restarts
shows the effect in its own logs: records it can't decode until the next template arrives.

The application element shows the same thinking. RFC 6759 splits applicationId into an 8-bit Classification
Engine ID, naming the registry the verdict comes from, and a Selector ID within it (§4). Where IDs are only
locally unique, an Options Template "MUST be used to export the correspondence between the Application ID,
the Application Name, and the Application Description" ([RFC 6759 §4.3](https://www.rfc-editor.org/rfc/rfc6759.html#section-4.3)),
so a collector can turn numbers back into names.

</details>

```quiz
question: "After an alert, the security team asks which branch laptop connected to 192.0.2.10 yesterday. br1 exports flow records captured on eth3 only. Can the records answer, and what would you change?"
choices:
  - text: "No: on eth3 every flow already has the source 203.0.113.2. Export from eth1 (the LAN side) as well, or use an exporter that adds the pre- and post-NAT addresses"
    correct: true
    why: "Masquerade rewrote the source before the packet left eth3. Only a view from before NAT, or a record with both addresses, names the laptop."
  - text: "Yes: the destination port tells which laptop it was"
    why: "The source port after masquerade is chosen by the NAT; it identifies the translation, not the laptop, unless you also have the NAT's own log."
  - text: "Yes: IPFIX always includes the MAC address of the laptop"
    why: "Elements are what the exporter chooses to send; a router's broadband side never sees the laptop's MAC address anyway."
```

### A fallback

The branch's broadband can fail. Then the breakout classes either move to the tunnel over the private WAN and
leave by head office (backhaul as the fallback), or stop. Both are valid; the point is to choose. Moving them
is a new path for new flows only: existing flows had the broadband's NAT address and end. The `sdwan-paths`
module's preference lists are how a policy writes "broadband exit first, then head office".

```show
title: The broadband link fails during breakout
text: Step through what happens to started and new flows when the branch's broadband exit goes down.
simplifies: One branch, one SaaS server; the private WAN tunnel to head office stays up throughout.
stage:
  nodes:
    pc: {at: [80, 220], label: laptop, kind: host}
    br1: {at: [320, 220], label: branch edge}
    hq: {at: [620, 400], label: head office}
    saas: {at: [880, 120], label: SaaS server, kind: host}
  links:
    - {pc-br1: LAN}
    - {br1-saas: broadband}
    - {br1-hq: private WAN}
    - {hq-saas: hq Internet}
simulate:
  - caption: Normal operation. The SaaS class breaks out on broadband, with the branch's public address.
    send:
      - {path: [pc, br1, saas], label: "SaaS flow A", color: "#2b8a3e"}
  - caption: Broadband fails. Flow A's packets have nowhere to go on that link, and its NAT entry belongs to the dead link's address.
    links: {br1:saas: down}
    send:
      - {path: [pc, br1, saas], label: "flow A", color: "#c92a2a", drop: "link down"}
  - caption: The policy's next choice for the class is head office. A new flow B goes through the tunnel and leaves with head office's address.
    send:
      - {path: [pc, br1, hq, saas], label: "SaaS flow B", color: "#e8590c"}
  - caption: In the end the users keep the SaaS, through head office, after one reconnect. Flow A could not be saved; it had to be reopened as a new flow.
    ports: {br1:pc: {text: "fallback: backhaul", tone: ok}}
```

## SaaS published address lists

An edge that breaks out some SaaS and not the rest has to recognize the SaaS. `apps-primer` named the methods;
the address list is the one providers support directly, by publishing their addresses in machine-readable form.
Two examples, quoted as examples of the practice, not as recommendations of the products:

**Microsoft 365** publishes an endpoints web service. Its documentation says:

- "Microsoft updates the Microsoft 365 IP address and FQDN entries at the beginning of each month" (an FQDN is a fully
  qualified domain name), and
  "out-of-band updates are sometimes published due to support incidents, security updates, or other
  operational requirements."
- Each published set of data has a version number, of the form YYYYMMDDNN. A *version* method returns the
  latest; Microsoft recommends checking it "not more than once an hour", and calling the *endpoints* method only
  when the version has changed.
- New endpoints are published "30 days in advance of the date the endpoints are provisioned for use", so that
  firewall lists and proxy bypass lists can be updated before they are needed.
- Each endpoint set carries a category, Optimize, Allow or Default, with Optimize the highest priority, and lists
  names, addresses, or both, with ports.

**Amazon Web Services** publishes `ip-ranges.json`. Its documentation says to compare "the publication time in
the current file" with the one saved last time to detect changes, and offers notifications on a topic named
`AmazonIpSpaceChanged`. It warns that notifications "could be delivered out of order" and are "subject to the
availability of the endpoint", so the file should also be checked periodically.

### Why they change

Providers add servers, regions and services, move them, and retire old addresses; the Microsoft text above
names support incidents and security updates as reasons for changes between the monthly ones. A list in an
edge is therefore a copy of someone else's data with a date on it. Treat it the way `wan-reading-overlay-control`
treats the controller's intent:

- **Fetch centrally, not on every edge.** One collector checks the version, downloads the change and keeps the
  history. Edges get the result from the controller, the way they get the rest of their configuration.
- **Check before applying.** A new version that removes half the addresses is more likely an error than a
  change. Compare it with the last one and hold it for review when the difference is large.
- **Apply in one step.** Replace an edge's set in one reload, as `firewall-policy-objects` replaces its
  objects, so no packet sees a half-written list.
- **Prefer names where the provider says names.** Microsoft publishes some endpoints only by name ("dynamic in
  nature"); for those, the DNS-learned set from `apps-primer` is the only way to follow the provider.

```show
title: A provider's list on its way to the edges
text: Step through one central update of a published SaaS list.
simplifies: One provider, one central fetcher and two edges; the controller's own checks and the edges' acknowledgments are left out.
stage:
  nodes:
    feed: {at: [80, 220], label: provider's feed, kind: cloud}
    fetch: {at: [360, 220], label: central fetcher, kind: server}
    ctrl: {at: [620, 220], label: controller, kind: server}
    br1: {at: [880, 80], label: br1}
    br2: {at: [880, 360], label: br2}
  links:
    - {feed-fetch: HTTPS}
    - {fetch-ctrl: review}
    - {ctrl-br1: config}
    - {ctrl-br2: config}
simulate:
  - caption: Once an hour at most, the fetcher asks for the version only. It is the one it has, so nothing else happens.
    send:
      - {path: [fetch, feed], label: "version?", color: "#1971c2"}
      - {path: [feed, fetch], label: "unchanged", color: "#868e96", at: 0.6}
  - caption: The version has changed. The fetcher downloads the endpoints and compares them with the last copy.
    send:
      - {path: [feed, fetch], label: "new endpoints", color: "#2b8a3e"}
  - caption: This change removes half the addresses. That looks like an error, so it is held for a person to review, and the edges keep the last good list.
    ports: {fetch:ctrl: {text: "held", tone: warn}}
  - caption: A normal change passes the check. The controller replaces each edge's set in one reload.
    ports: {fetch:ctrl: null}
    send:
      - {path: [ctrl, br1], label: "set, one reload", color: "#2b8a3e"}
      - {path: [ctrl, br2], label: "set, one reload", color: "#2b8a3e"}
  - caption: In the end the edges change only when the provider did, only after a check, and never with a half-written list.
    ports: {ctrl:br1: {text: "current", tone: ok}, ctrl:br2: {text: "current", tone: ok}}
```

The `apps-steer` labs run without the Internet, as all PYITE labs do. Their "SaaS" servers and the DNS that
names them are in the lab, and the branch's list of SaaS names is a lab file on its edge.

### The other half of the provider's advice

Microsoft's guidance also asks for something a security team may refuse: to "bypass Microsoft 365 domains from
TLS decryption, traffic interception, deep packet inspection, and network packet and content filtering",
arguing that "many outcomes" customers want from those tools "can be achieved by Microsoft 365 security
features natively."

That is a provider's argument about its own service, and it may well be right for that
service. Whether a company accepts it is a security decision, made with the security team and written into the
policy, not a performance setting changed because one application was slow.

```quiz
question: "The central fetcher sees a new version of a provider's list. Compared with the last one, it adds 40 prefixes and removes 2. A week later another new version removes 60% of the prefixes. What should each do?"
choices:
  - text: "Apply the first through the controller in one reload; hold the second for review, because a removal that large is more likely an error than a change"
    correct: true
    why: "Small, mostly additive changes are what providers publish; a list that loses most of its entries would send that SaaS's traffic to the default exit at every branch at once."
  - text: "Apply both at once: the provider's list is always right"
    why: "The list is someone else's data reaching every edge; a truncated download or a mistake would reach them all."
  - text: "Have every edge fetch the list itself so each can decide"
    why: "Fifty edges checking on their own multiply the requests and can disagree; one central fetch with one check keeps them the same."
```

## How this ties to zero trust

`security-reading-zero-trust` explained the idea behind all of this: no user or device is trusted because of
its network location. Local breakout is that idea applied to a branch's way out. Whichever exit the branch
uses, the SaaS is reached over the Internet and checks the user's sign-in. Backhaul adds head office's
inspection, where head office inspects; it adds no trust the service relies on, unless the service was told to
accept only head office's address (the payroll row of the class table above).

What the network still owes is the rest of that lesson's list of what stays the network team's job:
segmentation and default deny, the paths and their failover, and the logs. Breakout to a PoP puts the SSE
services on the branch's way out; `sse-primer` picks it up from there.

```show
title: The SaaS checks the user, whichever exit
text: Step through a sign-in from the branch by backhaul, by breakout, and to a service that trusts an address.
simplifies: One branch and two SaaS services; the sign-in itself is drawn as one message.
stage:
  nodes:
    pc1: {at: [80, 220], label: pc1, kind: host}
    br1: {at: [340, 220], label: br1}
    hq: {at: [600, 60], label: "hq 198.51.100.2"}
    saas: {at: [880, 120], label: video app, kind: host}
    pay: {at: [880, 380], label: payroll, kind: host}
  links:
    - {pc1-br1: LAN}
    - {br1-hq: tunnel}
    - {hq-saas: hq Internet}
    - {br1-saas: broadband}
    - {br1-pay: broadband}
simulate:
  - caption: By backhaul the video app sees 198.51.100.2 and checks the user's sign-in.
    send:
      - {path: [pc1, br1, hq, saas], label: "sign-in", color: "#e8590c"}
  - caption: By breakout it sees 203.0.113.2 and checks the same sign-in. The exit changed nothing the service relies on.
    send:
      - {path: [pc1, br1, saas], label: "sign-in", color: "#2b8a3e"}
  - caption: A payroll account set to accept only 198.51.100.2 refuses the same user from 203.0.113.2.
    send:
      - {path: [pc1, br1, pay], label: "sign-in", color: "#c92a2a", drop: "address not allowed"}
  - caption: In the end the user's sign-in is what the services check; only an address rule ties a service to one exit, and it is the service's setting to change.
    ports: {br1:pay: {text: "add branch address", tone: warn}}
```

```quiz
question: "After breakout, branch users are refused by the payroll service, which accepts sign-ins only from 198.51.100.2. Which two fixes keep the design sound?"
choices:
  - text: "Add each branch's broadband address to the service's allowed list, or keep the payroll class on backhaul until that is done"
    correct: true
    why: "Both keep the service's own rule meaningful. The address rule is the service's setting; the network either satisfies it or routes around the need for it."
  - text: "NAT the branch's payroll flows to 198.51.100.2 on br1's broadband"
    why: "br1's provider routes only br1's own address; replies to 198.51.100.2 would go to head office, which has no NAT entry for the flow."
  - text: "Turn off the payroll service's sign-in check for the branch"
    why: "That removes the user check zero trust relies on, to fix a problem caused by an address rule."
```

## What goes wrong and how you'd see it

| Symptom | Likely cause | Where it shows |
|---|---|---|
| SaaS works at head office, refused at one branch | the SaaS accepts sign-ins only from head office's public address | the SaaS's sign-in log shows the branch's address refused |
| A SaaS feature breaks after the provider's monthly change | the edge's list is older than the provider's latest version | the list's version on the edge against the provider's current one |
| SaaS is slow from a branch that breaks out | DNS is still resolved at head office, so the SaaS sends the branch to distant servers | the branch resolver isn't used; answers match head office's |
| SaaS calls drop when the broadband flaps | started flows can't move between exits; their NAT address changed | conntrack entries for the class end at each flap |
| The firewall team sees branch traffic that skips inspection | the egress rule lets more than the breakout classes out | flows on broadband with no class mark |
| Replies never arrive for some breakout flows | the reply returns over the tunnel, reaches another edge with no NAT entry, or fails a strict reverse-path check | `tcpdump` shows requests on broadband, replies elsewhere; `rp_filter` on the broadband interface |

Microsoft's guidance names the third row's cause among those of hairpins: "suboptimal (remote) DNS lookups".
The card shows why a local exit doesn't help when the answer was chosen for somewhere else.

```show
title: Local exit, remote answer
text: Step through a branch that breaks out but still resolves at head office.
simplifies: Two front doors of one SaaS; which one a resolver's answer points to depends on the provider, here on where the question came from.
stage:
  nodes:
    pc1: {at: [80, 220], label: pc1, kind: host}
    br1: {at: [320, 220], label: br1}
    hqdns: {at: [560, 60], label: head office DNS, kind: server}
    near: {at: [880, 220], label: front door near branch, kind: server}
    far: {at: [880, 400], label: front door near hq, kind: server}
  links:
    - {pc1-br1: LAN}
    - {br1-hqdns: tunnel}
    - {br1-near: broadband}
    - {br1-far: broadband}
simulate:
  - caption: pc1's question goes through the tunnel to head office's resolver, so the provider sees it come from head office's region.
    send:
      - {path: [pc1, br1, hqdns], label: "SaaS name?", color: "#1971c2"}
      - {path: [hqdns, br1, pc1], label: "front door near hq", color: "#e8590c", at: 0.6}
  - caption: The flow breaks out locally as designed, but to the front door near head office, far from the branch.
    send:
      - {path: [pc1, br1, far], label: "SaaS · far", color: "#e8590c"}
    ports: {br1:far: {text: "long way", tone: warn}}
  - caption: With the branch resolver answering, the same name leads to the front door near the branch.
    send:
      - {path: [pc1, br1, near], label: "SaaS · near", color: "#2b8a3e"}
    ports: {br1:far: null, br1:near: {text: "short way", tone: ok}}
  - caption: In the end the exit was local both times; the answer decided the distance. Local DNS and local egress go together.
```

```quiz
question: "Users at one branch say the video app got slower after breakout went live. Flows leave on broadband as designed, and tcpdump shows replies coming back on broadband. What do you check next?"
choices:
  - text: "Which resolver the laptops use, and whether its answers match head office's: a remote resolver sends the branch to front doors chosen for head office"
    correct: true
    why: "The path is local and the replies are fine, so the remaining cause in the table is the answer itself. The provider picks front doors by where the question comes from."
  - text: "The NAT UDP mapping timer"
    why: "A short timer would break quiet UDP flows, not make every connection slower."
  - text: "Whether the egress rule drops the video app"
    why: "Its flows leave and their replies return, so the egress rule lets them through."
```

## Security lens

- **Breakout makes every branch an Internet edge.** Give it the same default-deny inbound policy, egress rule and
  hardening as head office's edge, and review them the same way.
- **An exit is a policy decision.** Only named classes break out; everything else keeps its inspection path. A
  breakout rule that matches "everything to the Internet" bypasses the security design, whatever its intent.
- **Guests get the Internet only.** A guest segment with a route to company addresses is a staff network with a
  weaker door.
- **Lists are inputs from outside.** Fetch providers' lists and DNS block lists centrally over verified TLS
  (Amazon's page reminds you to verify the server's certificate), check the change, and apply it atomically. A
  poisoned or truncated list could steer traffic away from inspection.

## Summary

- A branch's Internet traffic can leave three ways: through head office (backhaul), straight out of the branch (local breakout), or through a provider's security point of presence. Regional exits sit between the first two.
- Backhaul keeps inspection in one place but lengthens the path to SaaS. Local breakout takes the shortest path and leaves inspection to the branch. A point of presence adds a detour and inspects.
- The exit is chosen per class, and unclassified traffic should default to head office, so that a mistake is a detour and not a flow nobody inspected.
- A branch that breaks out takes over NAT, a firewall with default deny inbound and an egress rule, DNS, logging and a fallback.
- A flow's NAT entry exists only on the edge and for the address that made it, so a running flow can't move to another exit. Only new flows can.
- Breakout is asymmetric on the edge itself, so a strict reverse-path check drops its replies. Loose mode, or a check that reads the mark, lets them in.
- Local DNS and local egress belong together, because the answer decides which of the provider's entry points the branch uses.
- Providers' address lists change. Fetch them in one central place, check each change, and replace each edge's set in one step.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Backhaul | Sending Internet-bound traffic through a tunnel to head office, where it leaves | Three ways out |
| Local breakout | Sending chosen classes straight out of the branch's own broadband | Three ways out |
| Security point of presence (PoP) | A provider's nearby site that inspects the branch's traffic and sends it on | Three ways out |
| Network hairpin | A detour through an intermediate location before traffic heads to its destination | Why backhaul hurts SaaS |
| Source NAT | Rewriting a flow's source to the edge's public address, with an entry to translate the answer back | NAT |
| Reverse-path filtering | Checking whether the edge would send to a packet's source out of the interface it came in on | Replies on another path: asymmetry and reverse-path filtering |
| Egress rule | A rule that drops LAN flows leaving on the broadband without a breakout class | A firewall: inbound default deny and an egress rule |
| Guest segment | A network with its own addresses that reaches the Internet and nothing of the company's | Guest Wi-Fi: out, and nowhere else |
| Split DNS | Resolving public names locally and sending internal names to head office's resolvers | DNS: a resolver at the branch, and what it filters |
| Flow record | One line per conversation: addresses, ports, packets and bytes | Logging and flow records |
| Fallback | The decided next exit for a class when the broadband fails | A fallback |
| Published list | A provider's addresses and names in machine-readable form, with a version or a date | SaaS published address lists |

## Check your understanding

1. A branch breaks out its video app locally. Its broadband fails mid-call. What happens to the call, and to
   the next call?

   <details class="deeper"><summary>Answer</summary>

   The current call's flows end: their NAT entries used the broadband address, and moving them to the head
   office tunnel would give the server a new source address. If the policy lists head office as the next exit,
   the next call starts on the tunnel and works.

   </details>

2. Which jobs does head office's Internet edge do for backhauled traffic that a branch must do itself once it
   breaks out?

   <details class="deeper"><summary>Answer</summary>

   NAT to a public address, a firewall (default deny inbound, an egress rule per class), DNS resolution near the
   exit (with filtering, if head office filtered names), and logging (flow records and logs sent to a central
   collector). A fifth is a decided fallback when the exit fails, and a branch with guests adds a guest segment
   that only breaks out.

   </details>

3. Why does a branch edge that breaks out usually need loose reverse-path filtering?

   <details class="deeper"><summary>Answer</summary>

   Breakout is asymmetric by design: the class's own table sends requests out the broadband, while the main
   table, which the check reads, points the SaaS's addresses at the tunnels. Strict mode drops the replies; loose
   mode only needs some route back. Strict mode can be kept if the check reads the mark (`src_valid_mark=1`).

   </details>

4. A provider's list is published monthly with 30 days' notice of new endpoints. How should an SD-WAN keep its
   edges' lists current?

   <details class="deeper"><summary>Answer</summary>

   Check the provider's version from one central place (not more often than the provider asks), download changes,
   compare them with the last version, and push the new list to the edges through the controller, replacing each
   set in one reload. Names the provider publishes without addresses go into DNS-learned sets instead.

   </details>

## Where you'll see this

- `apps-steer-breakout`: the branch sends the lab's SaaS servers out of its broadband with NAT, default deny
  inbound and an egress rule, everything else to head office, a guest segment that only breaks out, and you
  compare the two exits with a lever.
- `apps-steer-saas-paths`: the branch edge probes each exit per SaaS name and picks one.
- `apps-steer-flows`: `br1` exports its flows in IPFIX and you read the traffic by class.
- `apps-steer-dns-sets`: the branch resolver fills the SaaS set from its answers.
- `apps-troubleshooting`: tickets from a branch that breaks out.
- `apps-primer`: how the classes this lesson sends out were recognized, and DNS over HTTPS.
- `security-reading-zero-trust`: location earns no trust; Zero Trust Network Access (ZTNA) against a virtual private network (VPN).
- `sse-primer`, `sse-pop-two-pops`, `sse-pop-pop-outage`, `sse-pop-protective-dns`: the point of presence
  built, moved and failed, and a filtering resolver in it.
- `services-nat`, `security-firewalls-zones`, `firewall-site-edge` and `firewall-inspection-asymmetry`: NAT,
  default deny, egress filters and replies on another path.
- `wan-overlay-mesh-segments` and `wifi-personal-guest`: a guest network kept apart from staff.
- `flow-primer`, `flow-reading-ipfix` and `flow-edge-export`: flow records, IPFIX and a collector.

## Reference

- [RFC 3022 §1, §2](https://www.rfc-editor.org/rfc/rfc3022.html#section-1): traditional NAT (Srisuresh and Egevang, January 2001), §1 (end-to-end significance traded for state in the network), §2 (sessions outbound from the private network)
- [RFC 1631](https://www.rfc-editor.org/rfc/rfc1631.html): The IP Network Address Translator (Egevang and Francis, May 1994), abstract (address depletion, address reuse at stub borders), acknowledgments (Francis and Eng's 1993 paper, Van Jacobson's idea), §4 (short-term solution, negative characteristics)
- [RFC 4787 §4.3](https://www.rfc-editor.org/rfc/rfc4787.html#section-4.3): NAT UDP requirements (Audet and Jennings, January 2007), REQ-5 (at least two minutes), REQ-5a (shorter for well-known ports) and REQ-5c (five minutes or more recommended), with their justifications
- [RFC 3704](https://www.rfc-editor.org/rfc/rfc3704.html#section-2.2): Ingress Filtering for Multihomed Networks (Baker and Savola, March 2004), §1 (BCP 38's purpose: spoofed sources in denial-of-service attacks, traceability), §2 (at least five ways), §2.2, §2.3, §2.4 (strict, feasible-path and loose reverse-path forwarding; strict only where routing is symmetrical)
- Linux kernel, [IP sysctl](https://docs.kernel.org/networking/ip-sysctl.html): `rp_filter` values 0, 1, 2, the max of `all` and the interface, and `src_valid_mark`
- [RFC 7011 §2, §3.1, §8.4](https://www.rfc-editor.org/rfc/rfc7011.html#section-2): IPFIX, Exporter and Collector; §3.1 (version number follows NetFlow version 9); templates retransmitted periodically over UDP
- [RFC 3954 §1](https://www.rfc-editor.org/rfc/rfc3954.html#section-1): Cisco Systems NetFlow Services Export Version 9 (Claise, October 2004), why templates: new fields without a new export format and collector
- [RFC 6759 §4, §4.3](https://www.rfc-editor.org/rfc/rfc6759.html#section-4): the applicationId element as a Classification Engine ID and a Selector ID, and the Options Template that maps IDs to names
- IANA, [IPFIX Information Elements](https://www.iana.org/assignments/ipfix/ipfix.xhtml): IDs 1, 2, 5, 8, 12, 95, 225
- [RFC 8484](https://www.rfc-editor.org/rfc/rfc8484.html): DNS queries over HTTPS (DoH)
- [dnsmasq(8)](https://thekelleys.org.uk/dnsmasq/docs/dnsmasq-man.html): `--address` with no address returns NXDOMAIN; `#` returns the null address; `--log-queries`
- CISA, [Protective Domain Name System (DNS) Resolver](https://www.cisa.gov/resources-tools/services/protective-domain-name-system-dns-resolver): each query evaluated against DNS security policies
- Microsoft, [Microsoft 365 network connectivity principles](https://learn.microsoft.com/en-us/microsoft-365/networking/microsoft-365-network-connectivity-principles) (page updated 15 December 2026, read 25 December 2026): the traditional central egress and the shift to a distributed Internet-facing architecture (Introduction), network hairpins, service front doors, local DNS and egress together, remote DNS lookups as a hairpin cause, guest Wi-Fi for unmanaged devices, bypassing inspection for its domains, dynamic endpoints published only by name
- Microsoft, [Microsoft 365 IP Address and URL web service](https://learn.microsoft.com/en-us/microsoft-365/enterprise/microsoft-365-ip-web-service): monthly and out-of-band updates, version format and hourly checks, 30 days' notice, categories Optimize, Allow and Default
- AWS, [AWS IP address ranges](https://docs.aws.amazon.com/vpc/latest/userguide/aws-ip-ranges.html): `ip-ranges.json`, comparing publication times, verifying the TLS certificate
- AWS, [AWS IP address ranges notifications](https://docs.aws.amazon.com/vpc/latest/userguide/subscribe-notifications.html): the `AmazonIpSpaceChanged` topic, out-of-order delivery, periodic checks
- [NIST SP 800-207](https://csrc.nist.gov/pubs/sp/800/207/final): Zero Trust Architecture (as read in `security-reading-zero-trust`)
- `apps-steer` lab files: `configs/edge-init.sh` (`rp_filter=2` and its comment, dnsmasq on `10.1.0.1`), `configs/site.sh` (TTL 300); `apps-steer-breakout` run of Dec 24 (the `curl`, traceroute, port test and counter outputs)
