# Troubleshooting method

## Introduction

**What this module is about.** Every module so far has ended with a troubleshooting lab, one protocol at a time. Real outages don't
announce which protocol they belong to: someone says "it's broken", and you start with nothing but
that. This module is about the **method** that gets you from a complaint to a root cause, whatever
the protocol. This lesson comes first: the method itself, before you open a lab.

**The problem it solves.** Faced with a fault, the tempting thing is to try fixes: restart this, change that, see if it helps.
Sometimes it does, and nobody knows why, so it happens again next month. More often it doesn't, and
each change adds a new difference between the network you're looking at and the one that worked.

**Where it came from.** The method wasn't invented for networks; it borrows from the way scientists
test ideas. The geologist Thomas C. Chamberlin described the pull of a favorite explanation, and his
remedy for it, in 1890
([Chamberlin, 1890](https://www.whoi.edu/cms/files/chamberlin65sci_72744.pdf)). In 1960 P. C.
Wason, at University College London, measured that pull with a puzzle about the numbers 2, 4, 6; the
29 students who tried it were studying psychology
([Wason, 1960](https://doi.org/10.1080/17470216008416717)). In 1964 John Platt, a professor of
biophysics and physics at the University of Chicago, gave the habit of testing to rule ideas out its
name, strong inference. None of the steps was new, he wrote. He believed that some fields of science
moved faster than others because they did them every time, on purpose
([Platt, 1964](https://people.csail.mit.edu/ythomas/InterestingArticles/Strong_Inference.pdf)).
"Why guessing fails" and "Hypotheses you can test" below say what each of them found.

Networks got their own toolkits early. By June 1993 an Internet memo, a Request for Comments (RFC),
catalogued tools for monitoring and debugging Transmission Control Protocol/Internet Protocol
(TCP/IP) internets ([RFC 1470](https://www.rfc-editor.org/rfc/rfc1470.html)). The tools tell you
what is happening; the method tells you what to look at next.

**Where it's used today.** Operations teams still teach the same loop. Google's Site Reliability
Engineering (SRE) book gives it a chapter of its own
([Google SRE book, ch. 12](https://sre.google/sre-book/effective-troubleshooting/)), and the Cisco
Press troubleshooting guide names the classic strategies
([Ranjbar, 2015](https://www.informit.com/articles/article.aspx?p=2273070&seqNum=2)). The first
section below follows it through one real incident: the 2018 CenturyLink outage, as the Federal
Communications Commission (FCC) reported it.

**Where this lesson fits.** This is the first lesson of the troubleshooting module. Next comes the
reading `tshoot-reading-evidence-and-captures` (what ping, traceroute and captures really prove),
then the lab `tshoot-method`, which walks the whole loop on three tickets. Two pairs follow, each a
reading and a lab: `tshoot-reading-mtu-and-pmtud` with `tshoot-mtu-blackholes`, and
`tshoot-reading-ecmp-and-asymmetry` with `tshoot-asymmetry-ecmp`. The module ends with
`tshoot-capstone`, an incident across several protocols.

## Before you start

This lesson has no commands to run. It assumes three things from the earlier modules:

- Internet Protocol (IP) addresses and prefixes: what a network such as 10.1.2.0/24 covers.
- What a router does: it looks up each packet's destination in a routing table and sends it to the
  next hop.
- The idea of layers: a cable, a link, a network, a connection and an application, each using the
  one below.

## Why guessing fails

Three habits waste hours (this short list is the lesson's own, not a measured ranking):

- **Changing several things at once.** If it starts working, which change fixed it? If it gets
  worse, which one broke it?
- **Jumping to a favorite cause.** "It's always the firewall" finds the firewall, whether or not
  the fault is there.
- **Believing a sign that confirms your guess and ignoring two that don't.** This is
  **confirmation bias**, and everyone has it.

The second habit has been warned about for a long time. Once you have an explanation you like, you
notice the facts that fit it, and pass over the ones that don't. The remedy is to hold several
hypotheses at once, and to treat them all as your own so that you favor none
([Chamberlin, 1890](https://www.whoi.edu/cms/files/chamberlin65sci_72744.pdf)).

The third habit has been measured. In one experiment, 29 students were told that the numbers 2, 4, 6
followed a rule. They had to discover it by proposing more sets of three. The rule was just "three
numbers in increasing order". Only six students named it without announcing a wrong rule first.
Nine of them announced two or more wrong rules
([Wason, 1960](https://doi.org/10.1080/17470216008416717)).

A set that fits your guess usually fits
many other rules too. Only a set chosen to break the guess can expose it.

A doctor doesn't prescribe at random until the patient feels better. They ask questions, examine,
order tests that tell one cause from another, then treat. The same method works on networks.

### Thirty-seven hours, and the packet that pointed at Denver

On 27 December 2018 CenturyLink's fiber network failed across the United States for almost 37
hours, disrupting phone service, 911 calls included ([Federal Communications Commission (FCC) report, 2019](https://docs.fcc.gov/public/attachments/DOC-359134A1.pdf)). The first sign was a
customer's question from near New Orleans at 3:56 a.m. Alarms pointed at control modules in the
optical equipment. But the engineers could not log in to the nodes remotely to look, because the
nodes were overloaded.

What found the cause was evidence, not a theory. Engineers sent to Omaha and Kansas City logged in
to nodes directly. In Kansas City they captured one of the malformed packets spreading through the network,
and an address inside it showed it had come from the Denver node.

At 9:02 p.m. they removed the
module that had made it. The outage didn't end: copies kept echoing from node to node. Only when
nodes were told to ignore the packets and the management channel carrying them was turned off did
service come back, much of it by 5:07 the next morning, after paired line modules were also realigned.

**Both halves are the method this lesson teaches: follow the evidence to a cause, then check that
the symptom is gone instead of assuming the fix worked.** The FCC drew lessons for the design too: turn off features you don't use, and filter so that only
expected traffic passes.

```show
title: The CenturyLink outage, step by step
text: Four nodes stand for the network; follow the evidence from the first complaint to the fix.
simplifies: Four nodes and one engineering team stand for a nationwide optical network; times are the FCC report's, and the many line modules involved are left out.
stage:
  nodes:
    denver: {at: [120, 200], label: Denver}
    omaha: {at: [450, 60], label: Omaha}
    kc: {at: [450, 340], label: Kansas City}
    nola: {at: [820, 340], label: New Orleans}
    eng: {at: [820, 60], kind: operator, label: engineers}
  links: [denver-omaha, denver-kc, omaha-kc, kc-nola, eng-omaha]
simulate:
  - caption: 3:56 a.m. A customer near New Orleans reports a problem, and alarms point at control modules. The engineers try to log in remotely, but the nodes are overloaded.
    send:
      - {path: [eng, omaha], label: remote login, color: "#868e96", drop: node overloaded}
  - caption: Engineers go to Omaha and Kansas City and log in on site. In Kansas City a captured malformed packet carries an address that points at Denver.
    send:
      - {path: [denver, kc], label: malformed packet, color: "#c92a2a"}
    ports: {kc:denver: {text: captured, tone: info}}
  - caption: 9:02 p.m. The module in Denver that made the packets is removed. The outage goes on, because copies keep echoing between the other nodes.
    ports: {denver:kc: {text: module removed, tone: muted}, kc:denver: null}
    send:
      - {path: [kc, omaha], label: copy, color: "#c92a2a"}
      - {path: [kc, nola], label: copy, color: "#c92a2a", at: 0.3}
  - caption: "In the end, nodes are told to ignore the packets and the management channel is turned off. With paired line modules realigned too, much of the network works again by 5:07 a.m. Verifying caught that the first fix was not the whole fix."
    ports: {kc:omaha: {text: channel off, tone: ok}, nola:kc: {text: service back, tone: ok}}
```

```quiz
question: "A user says the network is slow. You restart a switch and change a route at the same time, and it gets better. What do you know now?"
choices:
  - text: "The switch was the problem"
    why: "The route change could just as well have fixed it. With two changes at once, the result can't tell them apart."
  - text: "Very little: either change, both, or neither may have fixed it"
    correct: true
    why: "Changing several things at once destroys the evidence. The fault may also have gone away on its own, and it can come back next month."
  - text: "The route was the problem, because routes decide paths"
    why: "That is jumping to a favorite cause. Nothing you saw points at the route rather than the switch."
```

## The loop

The method is a loop, and you go round it until the evidence leaves one explanation standing:

```mermaid
flowchart TD
  D["define the problem"] --> G["gather evidence"]
  G --> H["form a hypothesis"]
  H --> T{"test it:<br/>does the result match?"}
  T -->|no| G
  T -->|yes| F["change one thing"]
  F --> V{"symptom gone?"}
  V -->|no| G
  V -->|yes| W["write it up"]
```

The rest of this lesson takes each box in turn.

The loop isn't special to networks. Google's Site Reliability Engineering (SRE) book describes
troubleshooting the same way: look at the system's telemetry (the measurements it reports) and logs, combine that with how it
should work to find possible causes, and test them until a root cause is found. The chapter calls
this an application of the hypothetico-deductive method
([Google SRE book, ch. 12](https://sre.google/sre-book/effective-troubleshooting/)).

The loop has a price: minutes spent on questions and evidence before anything changes. When many
users are down, that price can be too high. The same chapter says that in a major outage, stopping
the bleeding comes first: divert traffic to parts that still work, or shed load, while preserving
evidence such as logs, and find the root cause afterwards. In the lesson's own words, that isn't
guessing, because you aren't claiming to have found the fault.

## Define the problem

"The network is down" isn't a problem you can test. A good problem statement says what fails, for
whom, to where, and since when. A few questions get you there:

| Ask | Why it narrows things |
|---|---|
| What exactly fails? An error, a timeout, slowness? | each points at different layers |
| Who is affected: one host, one site, everyone? | the fault is where the affected share something |
| To where: one destination, or all of them? | the same, on the far side |
| Does anything similar still work? | the difference between working and failing is a clue |
| Since when, and what changed then? | a fault that starts at a known time often lines up with a change made then |
| All the time, or now and then? | now and then suggests load, timers or one of several paths |

Compare two statements. "The Internet is broken" leaves everything open. Now try this one: "Since
09:40, hosts in the 10.1.2.0/24 office can't open web sites by name, though they can by address; the
other offices are fine." It has already ruled out most of the network, and points somewhere specific.

The question "what still works?" deserves special attention. A working case next to a failing one
is the most useful evidence there is, because the fault lives in whatever differs between them.

<details class="deeper"><summary>Going deeper: "is" and "is not", a formal way to use what still works</summary>

Problem-analysis methods used in engineering and operations, such as the Kepner-Tregoe method, turn
"what still works?" into a table. For each dimension, write down where the problem **is**, where it
**could be but is not**, and what's **different** between the two:

| Dimension | Is | Is not | What's different |
|---|---|---|---|
| What | web sites by name | web sites by address | name lookups |
| Where | hosts in 10.1.2.0/24 | the other offices | that office's settings |
| When | since 09:40, every attempt | before 09:40 | something changed near 09:40 |
| Extent | every host in the office | one host | something shared, not one machine |

The method carries the names of Charles Kepner and Benjamin Tregoe
([Kepner-Tregoe, the method](https://kepner-tregoe.com/the-kepner-tregoe-method-a-structured-approach-to-problem-solving-and-decision-making/)).
They started their company in Tregoe's garage in Pacific Palisades, California, in 1958, to teach
others the processes they had developed. In 1965 they published a book about them, *The Rational
Manager* ([Kepner-Tregoe, company history](https://kepner-tregoe.com/about/history/)).

Any explanation you propose must account for every row: it has to explain why the problem is
*here* and *not there*. An explanation that would also break the other offices is wrong, however
plausible it sounds. That one check removes most favorite causes before you've touched a device.

</details>

```show
title: What still works points at the fault
text: Three offices behind one gateway, which also leads to a Domain Name System (DNS) server that turns names into addresses. Only one office complains, and only about names.
simplifies: Generic stage, not a lab topology. Each office is drawn as one host, and the name lookup is one message each way.
stage:
  nodes:
    off1: {at: [80, 60], kind: host, label: "office 1"}
    off2: {at: [80, 200], kind: host, label: "office 2 (complains)"}
    off3: {at: [80, 340], kind: host, label: "office 3"}
    gw: {at: [380, 200], label: gateway}
    dns: {at: [700, 80], kind: host, label: "DNS server"}
    web: {at: [700, 320], kind: host, label: "web site"}
  links: [off1-gw, off2-gw, off3-gw, gw-dns, gw-web]
tables:
  "is / is not":
    columns: [dimension, is, is not]
    rows:
      - [where, office 2, "offices 1, 3"]
simulate:
  - caption: Office 1 looks up the web site's name and gets an answer. So the DNS server, the gateway and the web site all work.
    send:
      - {path: [off1, gw, dns], label: "name?", color: "#1c7ed6"}
      - {path: [dns, gw, off1], label: "address", color: "#2b8a3e", at: 0.6}
  - caption: Office 2 opens the web site by its address. That works too, so office 2's link and the path to the web site are fine.
    send: [{path: [off2, gw, web], label: "by address", color: "#e8590c"}]
    tables: {"is / is not": {set: [[what, by name, by address]]}}
  - caption: Office 2's name lookup goes to an address where nothing answers. The difference between "is" and "is not" is now small, office 2's name lookups, and that is where to look.
    send: [{path: [off2, gw], label: "name?", color: "#1c7ed6", drop: "no answer"}]
```

```quiz
question: "Which of these is a problem statement you can test?"
choices:
  - text: "The Internet is broken"
    why: "It says nothing about who, what, where or since when, so every part of the network is still a suspect."
  - text: "Since 09:40, hosts in 10.1.2.0/24 can't open web sites by name but can by address; other offices are fine"
    correct: true
    why: "It names who, what, since when and what still works, which already rules out most of the network."
  - text: "The DNS server is down"
    why: "That is a hypothesis, not a problem statement, and the other offices resolving names says it is probably wrong."
```

## Narrow it down by layer

A network is built in layers, and each layer depends on the ones below. That gives you a way to
split the problem: find the lowest layer that's broken, and everything above it is a symptom.

Layers weren't invented to help you troubleshoot. They came from the need to connect equipment from
different makers, and two basic ideas are behind them. Layering cuts one large problem
into smaller ones. And each layer relies only on the service of the layer below, not on how that
service is done, so one layer can change without disturbing the rest
([Zimmermann, 1980](https://doi.org/10.1109/TCOM.1980.1094702)).

The Internet's own split came from a practical need. The Transmission Control Protocol (TCP) and the
Internet Protocol (IP) began as a single protocol. David Clark's account of the design says they
were separated because
one kind of delivery didn't suit every application. In live speech, for example, a short gap does
less harm than waiting for a lost packet to be sent again
([Clark, 1988, §5](https://www.cs.princeton.edu/courses/archive/spring23/cos461/papers/Clark88.pdf)).

Independence is what lets you test one layer at a time. Its cost is that a layer hides what goes on
beneath it. Clark notes that the Internet assumes very little about a network's ability to report
its own failures, so they have to be noticed higher up, possibly later and with less detail
([Clark, 1988, §4](https://www.cs.princeton.edu/courses/archive/spring23/cos461/papers/Clark88.pdf)).
In practice, a fault low down often reaches you only as a vague symptom at the top.

<details class="deeper"><summary>Going deeper: where the layers came from</summary>

**The seven layers.** By the late 1970s each computer maker had its own conventions for connecting
its own equipment. In 1977 the International Organization for Standardization (ISO) set up a
subcommittee for Open Systems Interconnection (OSI), and it settled on a model of seven layers.
Hubert Zimmermann described the model in 1980
([Zimmermann, 1980](https://doi.org/10.1109/TCOM.1980.1094702)).

**The Internet's layers.** The design that David Clark describes was funded by the Defense Advanced
Research Projects Agency (DARPA)
([Clark, 1988](https://www.cs.princeton.edu/courses/archive/spring23/cos461/papers/Clark88.pdf)).

</details>

```mermaid
block-beta
  columns 1
  A["application: does the service answer?"]
  T["transport: does the connection open?"]
  N["network: is there a route, both ways?"]
  L["link: do neighbors see each other?"]
  P["physical: is the link up, error-free?"]
```

Each layer has a question and some evidence that answers it:

| Layer | Question | Evidence |
|---|---|---|
| physical | is the interface up, and are error counters still? | interface state and counters |
| link | does each side know its neighbor's address? | neighbor and address tables |
| network | do routers agree on a route, there and back? | routing tables, routing protocol sessions |
| transport | does the handshake, the exchange that opens a connection, complete? | a capture of the connection opening |
| application | does the service answer correctly? | its logs, its error messages |

You don't have to start at the bottom. **Bottom-up** is thorough, and best when you have no idea.
**Top-down** starts from what the user sees, and suits faults in one application. **Starting in the
middle** is often fastest: one ping by address (a small "are you
there?" message that the far end answers) tests the physical, link and network layers along a
whole path at once. If it works, all three are fine there, and you can look higher; if not, look
lower.

<details class="deeper"><summary>Going deeper: the classic strategies, and when each fits</summary>

Networking courses name a handful of strategies. They're not rivals; you switch between them as the
evidence comes in.

| Strategy | How it works | Best when |
|---|---|---|
| Bottom-up | check each layer from physical upward | the symptom is vague, or a lower layer is suspect (a new cable, a new link) |
| Top-down | start at the application and work down | one application fails and others work |
| Divide and conquer | test at a middle layer (a ping) and go up or down from the result | you have no strong lead; either result removes layers from the search |
| Follow the path | trace the packet device by device | you know the source and destination; the fault is "somewhere between" |
| Compare configurations | diff the failing device against a working one, or against yesterday | there's a healthy twin, or a known-good backup |
| Swap components | replace a cable, an optic, a port | a physical fault is likely and spares are at hand |

Each strategy has a price as well. Top-down needs access to the user's application. Bottom-up can
take a long time on a large network, because there is so much to collect. Comparing configurations
can bring the service back without showing what the root cause was. Swapping assumes that a single
component is at fault
([Ranjbar, 2015](https://www.informit.com/articles/article.aspx?p=2273070&seqNum=2)).

Swapping is the one to use carefully (the lesson's own advice): it can fix a symptom without
explaining it, and it changes the evidence. Record what you swapped and why, so the write-up can say
what the fault really was.

</details>

```quiz
question: "A ping by address from a host to a server works. Where do you look next?"
choices:
  - text: "At the physical and link layers along that path"
    why: "The ping already proved them along that path, in both directions."
  - text: "At the transport and application layers"
    correct: true
    why: "Starting in the middle paid off: the ping cleared the physical, link and network layers on that path, so the fault is higher."
  - text: "At every layer again, bottom-up, to be thorough"
    why: "Repeating what the ping already proved spends time without adding evidence."
```

## Narrow it down along the path

The layer tells you *what kind* of fault it is; the path tells you *where* it is. A packet crosses a
series of devices, and the fault is at one of them. Follow the packet hop by hop, and at each device
ask three questions:

1. **Did the packet arrive here?**
2. **What did this device decide to do with it, and why?** Which route or rule did it use?
3. **Did it leave, out of the interface that decision says?**

The first device where the answer turns from yes to no holds the fault, or the link just before it.

On a long path, don't walk it from one end: test from the middle, and halve the stretch each time,
like looking up a word in a dictionary. The saving grows with the path. Walking 16 devices from one
end can take 16 checks; halving takes at most 4, because each check rules out half of what is left
(16, 8, 4, 2, 1). The same halving works on anything you can split: a list of recent changes, a long
configuration, a range of packet sizes, the hours of a log.

Halving isn't always the better choice. It needs a test you can run, and trust, in the middle.
Google's SRE book suggests working steadily from one end when a system is a stack of parts, and
splitting it in half when it is so large that one end to the other would take too long
([Google SRE book, ch. 12](https://sre.google/sre-book/effective-troubleshooting/)).

Why can't you just ask the network where a conversation broke? Because the Internet's designers
chose that no router should have to know. Keeping the state of each conversation in the two hosts
means the conversation can survive the loss of any number of routers between them, and it is easier
to build than copying that state around the network
([Clark, 1988, §4](https://www.cs.princeton.edu/courses/archive/spring23/cos461/papers/Clark88.pdf)).
The cost lands on the troubleshooter (the lesson's own reasoning): a router handles packets one by
one, so you have to put the story together from each device's own evidence.

```mermaid
flowchart TD
  H1["host"] --> R1["router 1: arrived, routed, left"]
  R1 --> R2["router 2: arrived, routed, left"]
  R2 --> R3["router 3: arrived ... not sent on"]
  R3 -.-> H2["server"]
```

**Both directions.** A conversation is two journeys. The reply leaves the server, takes the server's
idea of the path back, and may not pass through the devices the request did. A ping that "fails" may
have reached the server perfectly, with only the reply lost. Check the way back as a journey of its
own.

```show
title: "Arrived, decided, left: hop by hop"
text: A request crosses three routers. Ask the same three questions at each one.
simplifies: Generic stage. The checks at each hop are shown as labels; in a lab you answer them with captures, tables and counters.
stage:
  nodes:
    host: {at: [40, 160], kind: host}
    ra: {at: [260, 160], label: router A}
    rb: {at: [480, 160], label: router B}
    rc: {at: [700, 160], label: router C}
    srv: {at: [920, 160], kind: host, label: server}
  links: [host-ra, ra-rb, rb-rc, rc-srv]
simulate:
  - caption: The request arrives at router A, which finds a route and sends it out towards router B. All three answers are yes.
    send: [{path: [host, ra, rb], label: "request", color: "#e8590c"}]
    ports: {ra:rb: {text: "left ✓", tone: ok}}
  - caption: Router B does the same. It arrived, it was routed, it left towards router C.
    send: [{path: [rb, rc], label: "request", color: "#e8590c"}]
    ports: {rb:rc: {text: "left ✓", tone: ok}}
  - caption: Router C shows the request arriving, but nothing leaves towards the server. The first "no" is here, so the fault is in router C or on the link just before it.
    send: [{from: rc, to: srv, label: "request", color: "#e8590c", drop: "never left"}]
    ports: {rc:rb: {text: "arrived ✓", tone: ok}, rc:srv: {text: "left ✗", tone: bad}}
  - caption: On a long path, start in the middle instead. One check at router B halves the search; one more at router C finishes it.
```

```show
title: The way back is a journey of its own
text: The server's reply doesn't have to retrace the request's path.
simplifies: Generic stage with two routes between the routers; the sender sees the same timeout whichever leg loses the packet.
stage:
  nodes:
    host: {at: [40, 160], kind: host}
    ra: {at: [260, 160], label: router A}
    rb: {at: [560, 60], label: router B}
    rd: {at: [560, 260], label: router D}
    srv: {at: [860, 160], kind: host, label: server}
  links: [host-ra, ra-rb, rb-srv, ra-rd, rd-srv]
simulate:
  - caption: The request goes via router B and reaches the server. Everything on the way there is fine.
    send: [{path: [host, ra, rb, srv], label: "request", color: "#e8590c"}]
  - caption: The server's route back to the host points at router D, and the reply is lost there.
    send: [{path: [srv, rd], label: "reply", color: "#2b8a3e", drop: "lost on the way back"}]
  - caption: From the host's chair this is a plain timeout, the same as if the request had been lost. Only evidence on the path, such as a capture at the server, shows that the request arrived and the reply is what failed.
```

```quiz
question: "A capture on the server shows the host's requests arriving, but the host sees no replies. Which part of the path do you follow next?"
choices:
  - text: "The request path again, hop by hop from the host"
    why: "The capture already proves the request arrived; walking that path again finds nothing."
  - text: "The reply's path, from the server back towards the host, which may use other routers"
    correct: true
    why: "The reply is a journey of its own and takes the server's idea of the path back. The fault is somewhere on that way back."
  - text: "The server's application, because it is ignoring the requests"
    why: "Possible, but check first whether replies leave the server at all; a capture there tells you in seconds."
```

## What routers believe, and what packets do

Every router has two halves, and a fault can hide in the gap between them:

- The **control plane** is what the router *believes*: the neighbors it has, the routes it has
  learned, the paths it has chosen. Its evidence is tables and protocol sessions.
- The **data plane** is what the router *does* with each packet: forward it, drop it, change it. Its
  evidence is packets themselves, captures, counters and test traffic.

Why build a router in two halves? Request for Comments (RFC) 3746, on separating the two, notes
that forwarding elements are typically built from ASICs (application-specific integrated circuits),
network processors or general-purpose processors, while control elements are typically based on
general-purpose processors. It lists benefits of separating them: vendors can specialize in one
component, and forwarding or control capacity can be added without a forklift upgrade
([RFC 3746 §2](https://www.rfc-editor.org/rfc/rfc3746.html#section-2)). The cost, in the lesson's own
reasoning, is that there are now two versions of the truth, and something has to keep them in step.

Usually the two agree. When they don't, the control plane looks perfect and traffic still fails, or
the other way round. So never stop at "the session is up and the route is in the table". Ask whether
packets actually follow that route, and prove it with traffic.

```show
title: The tables look right, and traffic still fails
text: Router B's control plane says yes. Its data plane says no.
simplifies: Generic stage; the reason for the drop is left out on purpose, because the point is how you see the gap, not what causes it.
stage:
  nodes:
    host: {at: [60, 160], kind: host}
    rb: {at: [460, 160], label: router B}
    srv: {at: [860, 160], kind: host, label: server}
  links: [host-rb, rb-srv]
tables:
  "router B: what it believes":
    columns: [check, result]
    rows:
      - [route to server, present]
      - [routing session, up]
simulate:
  - caption: Every table on router B looks healthy. A troubleshooter who stops at the control plane would call this router fine.
  - caption: A test packet arrives at router B and never leaves towards the server. What router B believes and what it does have come apart.
    send:
      - {from: host, to: rb, label: "test packet", color: "#e8590c"}
      - {from: rb, to: srv, label: "test packet", color: "#e8590c", drop: "dropped in the data plane", at: 0.5}
    tables: {"router B: what it believes": {set: [[packets out to server, none]]}}
  - caption: Only traffic proves the data plane. Captures and counters on router B are the next evidence, not more tables.
```

```quiz
question: "A router's routing sessions are all up and its table has the right route, but traffic through it fails. What do you check next?"
choices:
  - text: "The routing sessions again, more carefully"
    why: "They already show what the router believes. The question now is what it does with packets."
  - text: "Whether packets arrive at the router and whether they leave, with captures or counters"
    correct: true
    why: "That tests the data plane directly; the control plane already looks right."
  - text: "Nothing on this router; it must be another one"
    why: "A healthy control plane doesn't prove a healthy data plane, so this router isn't cleared yet."
```

## Evidence, and how good it is

Not all evidence is equal. This ranking, from strongest to weakest, is the lesson's own:

- **A capture** shows the actual packets: their addresses, flags, sizes and timing. A capture on both
  sides of a device is close to proof: the packet entered and never left, so the device dropped it.
- **Counters** are cheap and everywhere, but one reading says nothing. Take two, a few seconds apart,
  while the problem is happening, and see which counter moves.
- **Tables and state** show what the device believes, which, as above, isn't always what it does.
- **Logs** tell you what happened when, if the devices' clocks agree; with the Network Time Protocol
  (NTP) they do.
- **Someone's memory** of what changed is a lead, not evidence, until something above confirms it.

Be careful with a single error message, too. In 1982 David Clark wrote advice for hosts on noticing
and surviving network faults. He warned them to treat one isolated error with some skepticism. Just
after a failure, routers are still agreeing on new paths, and a message sent in that time may not
describe the network correctly ([RFC 816 §3](https://www.rfc-editor.org/rfc/rfc816.html)). The same
goes for you: ask whether the message repeats once things have settled.

It also helps to know what normal looks like. A **baseline**, a saved record of the tables and
counters on a good day, or a healthy device next to the broken one, turns "this looks odd" into "this
is different from yesterday". Plenty of things look odd and are perfectly normal. Chasing them is a
**red herring**.

<details class="deeper"><summary>Going deeper: catching a fault that comes and goes</summary>

Intermittent faults are hard because the evidence is gone by the time you look. The answer is to
have the instruments already running when it happens:

- **Timestamped continuous tests.** A ping or a connection attempt every second, with the time on
  every line, turns "it drops now and then" into "it drops for 40 seconds every 15 minutes", and a
  period like that usually matches a timer somewhere.
- **Ring-buffer captures.** A capture that keeps only the last few files of a fixed size can run for
  days, and you stop it just after the fault, keeping the minutes before.
- **Counters on a schedule.** A poller that reads interface and protocol counters every minute lets
  you line up a spike in drops with the user's complaint.
- **Agreed clocks.** None of this lines up across devices unless their clocks agree.

The other trap is **sampling**. A test that runs every five minutes can't see a fault that lasts ten
seconds, and an average over a minute hides a burst that filled a queue for half a second. Match
how often you measure to how long the fault lasts.

</details>

```show
title: One counter reading says nothing; two around a test say a lot
text: The interface counters of a server's port, read just before and just after a test of exactly three pings. From a throwaway run of tshoot-mtu-blackholes, on web's eth1.
simplifies: Two readings and one test; the link and altname lines are cut. Real devices have many counters, and you watch the one that moves.
scene: {type: terminal, host: "web / client", prompt: "#", from: "throwaway run of tshoot-mtu-blackholes (solved), ip -s link on web, ping on client"}
simulate:
  - caption: "A first look: 18 packets received, 1 dropped. That could be from boot, from an earlier test, or from traffic nobody cares about. On its own it proves nothing."
    run:
      cmd: ip -s link show eth1
      out: |
        4205: eth1@if4204: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue state UP
            RX:  bytes packets errors dropped  missed   mcast
                  6718      18      0       1       0       0
            TX:  bytes packets errors dropped carrier collsns
                  5864      22      0       0       0       0
      hl: {"6718      18      0       1": info}
  - caption: Now send exactly three test packets from client, and nothing else.
    run:
      cmd: ping -c 3 -i 0.2 -W 1 192.168.2.10
      out: |
        3 packets transmitted, 3 received, 0% packet loss, time 421ms
      hl: {"3 packets transmitted": info}
  - caption: Read again right after. RX packets went from 18 to 21, exactly the three pings, while you were sending them, so this counter is counting your traffic. dropped stayed at 1, so none of them was dropped here.
    run:
      cmd: ip -s link show eth1
      out: |
        4205: eth1@if4204: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue state UP
            RX:  bytes packets errors dropped  missed   mcast
                  7012      21      0       1       0       0
            TX:  bytes packets errors dropped carrier collsns
                  6228      26      0       0       0       0
      hl: {"7012      21": ok}
```

```quiz
question: "Which evidence best shows that one router is discarding your test traffic?"
choices:
  - text: "A log line on that router from yesterday"
    why: "Logs tell you what happened when, but yesterday's line says nothing about the packets you are sending now."
  - text: "Captures on its incoming and outgoing interfaces: the packets arrive and never leave"
    correct: true
    why: "A capture shows the actual packets. Seen arriving and never leaving, they were discarded inside that device."
  - text: "A colleague's memory that the router was changed last week"
    why: "A memory is a lead to follow, not evidence, until a capture, counter or table confirms it."
```

## Hypotheses you can test

A useful hypothesis predicts something you can check, and that would come out differently if it were
wrong. "Something's wrong with the routing" predicts nothing. "Router 3 has no route back to the
office" predicts two things. Router 3's table has no entry covering 10.1.2.0/24. And a ping from
router 3 to an office host fails, while one to router 2 works.

Then test it, and try hardest to **disprove** it. One result that contradicts a hypothesis kills it;
ten that agree only make it likely. When you have two candidates, look for the one test whose result
would differ between them.

This habit has a name: **strong inference**. Write down the alternatives. Devise a test whose possible
results would each rule out at least one of them. Run it cleanly, then repeat with what is left
([Platt, 1964](https://people.csail.mit.edu/ythomas/InterestingArticles/Strong_Inference.pdf)).

```quiz
question: "Two hypotheses fit everything so far: router 3 has no route back to the office, or the server is down. Which test helps most?"
choices:
  - text: "Ping the server from the office again"
    why: "It fails under both hypotheses, so its result can't tell them apart."
  - text: "Ping an office host from router 3, and ping the server from a router next to it"
    correct: true
    why: "Each result comes out differently depending on which hypothesis is true, so one of them gets disproved."
  - text: "Collect more evidence that agrees with your favorite"
    why: "Ten agreeing results only make a hypothesis likely; one contradicting result kills it. Look for the test that could disprove it."
```

How do you pick which hypothesis to test first? The lesson's own advice is to rank them by three
things: how well each explains *every* row of the "is / is not" table, how cheap its test is, and how safe.

A test that only reads
(a table, a counter, a capture) is safe to run on a live network; a test that changes something is
not, and comes later. Between two equally likely candidates, test the cheap one first: ruling it out
in one minute is worth more than a perfect test that takes an hour to arrange.

```show
title: One test that tells two hypotheses apart
text: The office can't reach the server. Two hypotheses fit. Pick the test whose result differs between them.
simplifies: Generic stage. Each ping is drawn one way; the reply it waits for is implied.
stage:
  nodes:
    ofc: {at: [40, 160], kind: host, label: office host}
    r2: {at: [300, 160], label: router 2}
    r3: {at: [560, 160], label: router 3}
    srv: {at: [860, 160], kind: host, label: server}
  links: [ofc-r2, r2-r3, r3-srv]
tables:
  "hypotheses":
    columns: [hypothesis, predicts, status]
    rows:
      - ["A: router 3 has no route back to the office", "router 3 can't ping the office", open]
      - ["B: the server is down", "router 3 can't ping the server", open]
simulate:
  - caption: Pinging the server from the office fails, but it would fail under both A and B. That test can't choose between them.
    send: [{path: [ofc, r2, r3, srv], label: "ping server", color: "#e8590c", drop: no reply}]
  - caption: Router 3 pings the server, one hop away. It answers, so B's prediction is false and B is ruled out.
    send: [{from: r3, to: srv, label: "ping server", color: "#2b8a3e"}]
    tables: {"hypotheses": {set: [["B: the server is down", "router 3 can't ping the server", ruled out]]}}
  - caption: Router 3 pings an office host and gets nothing back, as A predicted. A survives; its next test is router 3's routing table.
    send: [{path: [r3, r2, ofc], label: "ping office", color: "#e8590c"}]
    tables: {"hypotheses": {set: [["A: router 3 has no route back to the office", "router 3 can't ping the office", survives]]}}
```

<details class="deeper"><summary>Going deeper: why one contradiction outweighs ten agreements</summary>

Suppose a hypothesis predicts five things and you check them one by one. Each agreement makes it a
little more likely, but every other hypothesis that makes the same predictions gets the same boost:
the agreements don't separate them. A single result the hypothesis forbids does separate them,
because it is impossible if the hypothesis is true.

In practice that shapes how you write the test. Before you run it, say out loud what result would
prove you wrong. If you can't name one, the test can't tell you anything new. And when a result
surprises you, believe the result, not the hypothesis: the moment you start explaining away
evidence ("that counter is probably wrong") is the moment confirmation bias takes over. Check the
odd result once more, by a different means, and if it stands, the hypothesis falls.

</details>

## Fix one thing, then verify

When the evidence leaves one explanation, change **one** thing, and know how to undo it before you
start. Then verify against the original problem statement, not a proxy for it: can the hosts in that
office open web sites by name now? Finally check that nothing that worked before has stopped.

Before the change, write down three things: what you will change, how you will know it worked, and
how you will undo it. The undo matters most when the fix is wrong. A change made in a hurry on a
broken network is the classic way one outage becomes two, and a written way back turns a bad guess
into a short detour. Save the device's configuration before touching it, so "undo" means restoring a
known file rather than remembering what it said.

Changing one thing at a time feels slow when three fixes all look plausible. What you buy with those
minutes is a result you can read: if the symptom goes, you know why, and if it doesn't, you have
ruled something out and can put it back.

Then verify in the same order you diagnosed. First, the original symptom, from where the user sits:
the office host, not the router next to the change. Second, the evidence that pointed at the cause:
the counter stops moving, or the table now has the entry. Third, something that worked before, to
make sure it still does.

```show
title: Fix one thing, then verify three ways
text: "The office's Dynamic Host Configuration Protocol (DHCP) server, which gives hosts their settings, hands out an old name-server address. One change, then three checks."
simplifies: Generic stage; the change is shown as a table edit, and each check as one message.
stage:
  nodes:
    off2: {at: [40, 100], kind: host, label: office 2 host}
    off1: {at: [40, 280], kind: host, label: office 1 host}
    dhcp: {at: [300, 100], kind: host, label: office 2 DHCP}
    gw: {at: [300, 280], label: gateway}
    dns: {at: [620, 280], kind: host, label: name server}
  links: [off2-dhcp, off2-gw, off1-gw, gw-dns]
tables:
  "change record":
    columns: [item, value]
    rows:
      - [change, "office 2 DHCP: name server = new address"]
      - [undo, restore saved config]
simulate:
  - caption: One change, written down with its undo. The office 2 DHCP server now hands out the name server's new address.
    tables: {"change record": {set: [[status, applied]]}}
  - caption: "Check 1, the original symptom, from the user's side: an office 2 host renews its lease, then opens a web site by name."
    send:
      - {from: dhcp, to: off2, label: "lease: new address", color: "#2b8a3e"}
      - {path: [off2, gw, dns], label: "name?", color: "#1c7ed6", at: 0.6}
    ports: {off2:gw: {text: "by name ✓", tone: ok}}
  - caption: "Check 2, the evidence that pointed at the cause: the renewed lease names the name server's new address, not the old one."
    ports: {dhcp:off2: {text: "new address ✓", tone: ok}}
  - caption: "Check 3, something that worked before still works: office 1 still resolves names as it did."
    send: [{path: [off1, gw, dns], label: "name?", color: "#1c7ed6"}]
    ports: {off1:gw: {text: "still ✓", tone: ok}}
    tables: {"change record": {set: [[verified, "symptom gone, office 1 fine"]]}}
```

```quiz
question: "You changed one setting and a ping that failed now works. Are you done?"
choices:
  - text: "Yes, the ping proves the fix"
    why: "The ping may be a proxy. The fix is proven only when the original complaint is gone."
  - text: "Not yet: check the original problem statement, and that nothing that worked before has stopped"
    correct: true
    why: "Verify against the complaint itself (web sites by name, say), then check that the change didn't break something else."
  - text: "Not yet: change a second setting to be safe"
    why: "Changing more than you need adds a new difference you can't explain, and may break something else."
```

## Write it up

A fault isn't finished when it's fixed; it's finished when it's written up, so nobody has to find it
again. A short report has:

| Part | What goes in it |
|---|---|
| symptom and impact | what users saw, who, for how long |
| timeline | when it started, was noticed, was found, was fixed |
| root cause | the underlying reason, not just the last thing that broke |
| evidence | the outputs and captures that prove it |
| fix | what was changed, exactly |
| prevention | what stops it happening again |

The **root cause** is often a few steps behind the **trigger**. Keep asking "why?". Web sites fail by
name. Why? The office's hosts send their name lookups to an address where no Domain Name System (DNS)
server answers. Why? The office's Dynamic Host Configuration Protocol (DHCP) server still hands out
the old one. Why? The DNS server moved and nobody updated that office. The trigger was the move; the
root cause, and the prevention, is the missing step in how servers get moved.

<details class="deeper"><summary>Going deeper: contributing factors, and writing it up without blame</summary>

"Root cause" in the singular is a simplification. Most real outages need several things to line
up: a change, a missing check that would have caught it, a monitoring gap that let it run, a
recovery step that took longer than expected. Google's Site Reliability
Engineering book speaks of **contributing causes** for this reason. In the lesson's own advice, each
one deserves its own prevention item, and asking "why?" five times is a good habit as long as you
follow every branch, not just one.

A useful report is also **blameless**: it describes what each person knew and why their action made
sense at the time, rather than who made the mistake. People then report problems early and
honestly, which is the only way the prevention items get written. Google's Site Reliability
Engineering book describes the practice in its chapter on postmortem culture.

Many operations teams also track a few times for every incident (this list is the lesson's own summary of common practice, not a standard): when it started, when it was **detected**,
when someone **acknowledged** it, when it was **mitigated** (users fine again) and when it was
**resolved** (root cause fixed). Mitigation often comes first: rolling back a change restores
service long before anyone knows why the change broke it.

</details>

```quiz
question: "A DNS server moved and one office lost name resolution because its DHCP server still handed out the old address. What is the root cause?"
choices:
  - text: "The DNS server moved"
    why: "That is the trigger. Moves happen; the question is why this one broke an office."
  - text: "The office's DHCP server handed out the old address"
    why: "Closer, but ask why once more: why was it never updated?"
  - text: "The way servers get moved has no step for updating every office that points at them"
    correct: true
    why: "Asking why until the answer is a process gives the prevention: fix the procedure, and the next move won't break anything."
```

## The whole loop, once through

Here is the method on the name-lookup complaint from earlier, start to finish. Every step is one of
the boxes in the loop.

**09:55, define.** The helpdesk ticket says "web is down in office 2". Five minutes of questions
sharpen it. "Since about 09:40, every host in 10.1.2.0/24 fails to open web sites by name; by
address works; offices 1 and 3 are fine." The "is / is not" table now points at something office 2
uses for names and the others don't.

**10:00, gather.** Office 1 resolves names through the same gateway, so the gateway and the name
server itself are working. An office 2 host's own settings show which name-server address it was
given: an address that isn't the one office 1 uses.

**10:05, hypothesise and test.** Hypothesis: office 2's hosts are sending lookups to an address
where nothing answers. Prediction: a lookup sent to that address gets no reply, and one sent from
the same host to office 1's name-server address works. Both come out as predicted. Something that
would have disproved it, a reply from the old address, didn't happen.

**10:10, find the source.** The address came from office 2's DHCP server, which still lists the old name server. The change log shows the name server moved
at 09:30, and office 2's leases began renewing with the stale address soon after.

**10:15, fix one thing and verify.** One change, the DHCP setting, with the old setting saved. A
host renews its lease and opens a web site by name; office 1 still works.

**10:30, write up.** Trigger: the move at 09:30. Root cause: the move procedure has no step for the
offices that point at the server. Prevention: add that step, and a test that resolves a name from
every office after any name-server change.

Thirty-five minutes, no restarts, no guesses, and a report that stops it happening again. Most of
the time went on defining the problem and gathering evidence, and that is normal: a sharp problem
statement is usually most of the answer.

## Seen in a running lab

In `tshoot-method`, Office B (`branch`, `192.168.3.10`) reaches the internal app server at
`192.168.2.10` through r1, r2 and r3, and the tickets agree that this path works. Here are three
views of it, from belief to behavior: what r1's routing protocol chose, what r1's kernel will do
with a packet from branch, and what packets from branch actually did:

```text
r1# show ip route 192.168.2.0/24
Routing entry for 192.168.2.0/24
  Known via "ospf", distance 110, metric 30, best
  Last update 00:00:31 ago
  * 10.0.1.1, via eth2, weight 1
r1# ip route get 192.168.2.10 from 192.168.3.10 iif eth3
192.168.2.10 from 192.168.3.10 via 10.0.1.1 dev eth2
    cache iif eth3
branch# traceroute -n 192.168.2.10
traceroute to 192.168.2.10 (192.168.2.10), 30 hops max, 60 byte packets
 1  192.168.3.1  0.102 ms  0.034 ms  0.017 ms
 2  10.0.1.1  0.032 ms  0.015 ms  0.006 ms
 3  10.0.2.1  0.032 ms  0.016 ms  0.011 ms
 4  192.168.2.10  0.076 ms  0.027 ms  0.012 ms
```

The first command is the control plane. FRRouting (FRR) learned the subnet from Open Shortest Path
First (OSPF) and chose next hop `10.0.1.1` (r2); the `*` marks an installed route whose next hop is
active.

The second asks the kernel's forwarding table directly, for a packet arriving on `eth3` from branch: same next hop, same
interface.

The third is the data plane itself: real probes went r1, then r2 (`10.0.1.1`), then r3
(`10.0.2.1`), then the server. Here all three agree. When a ticket says traffic fails, collect the
same three views for the failing path, and look for the first place where they stop agreeing.

## Summary

- Changing several things at once destroys the evidence. The method replaces guesses with a loop:
  define, gather evidence, form a hypothesis, test it, change one thing, verify, write it up.
- A good problem statement says what fails, for whom, to where and since when. The best evidence is
  a similar case that still works, because the fault lives in whatever differs.
- Narrow by layer to learn what kind of fault it is. A ping by address that works clears the
  physical, link and network layers on that path.
- Narrow by path to learn where it is. At each device ask whether the packet arrived, what the
  device decided, and whether it left.
- The reply is a journey of its own, so check the way back separately.
- The control plane is what a router believes, and the data plane is what it does with packets. Only
  traffic proves the second.
- A useful hypothesis predicts something that would come out differently if it were wrong. Pick the
  test that tells two hypotheses apart, and try to disprove your own.
- Change one thing, with a written way back. Then check the original symptom, the evidence that
  pointed at the cause, and something that worked before.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Confirmation bias | believing a sign that confirms your guess and ignoring the ones that don't | Why guessing fails |
| Problem statement | what fails, for whom, to where and since when, in a form you can test | Define the problem |
| Bottom-up, top-down | working through the layers from the physical one up, or from the application down | Narrow it down by layer |
| Halving | testing in the middle of what is left, so that each check rules out half | Narrow it down along the path |
| Control plane | what a router believes: its neighbors, its routes, its chosen paths | What routers believe, and what packets do |
| Data plane | what a router does with each packet: forward it, drop it or change it | What routers believe, and what packets do |
| Baseline | a saved record of a good day, or a healthy device to compare with | Evidence, and how good it is |
| Red herring | something that looks odd and is perfectly normal | Evidence, and how good it is |
| Strong inference | devising tests whose possible results each rule out at least one hypothesis | Hypotheses you can test |
| Trigger | the event that set the fault off, such as a server move | Write it up |
| Root cause | the underlying reason, often a few steps behind the trigger | Write it up |

## Check your understanding

1. A colleague reports "the virtual private network (VPN) is slow". Which three questions would you ask first, and why?

   <details class="deeper"><summary>Answer</summary>

   Any three from the table: who is affected, to which destinations, since when and what changed,
   whether it's constant or now and then, and what similar thing still works. Each one rules out a
   large part of the network before you touch anything.

   </details>

2. A ping from a host to a server by address works. Which layers does that clear, and where?

   <details class="deeper"><summary>Answer</summary>

   Physical, link and network, along that one path in both directions. It says nothing about the
   transport and application layers, or about other paths.

   </details>

3. A router's table has the right route, its routing sessions are all up, and traffic through it
   still fails. What do you look at next?

   <details class="deeper"><summary>Answer</summary>

   The data plane: capture on its incoming and outgoing interfaces, or compare two readings of its
   counters, to see whether packets arrive and whether they leave. The control plane already looks
   right.

   </details>

4. Two hypotheses fit everything you've seen. How do you choose between them?

   <details class="deeper"><summary>Answer</summary>

   Find a test whose result would be different if one were true rather than the other, run it, and
   keep the one it doesn't contradict.

   </details>

## Where you'll see this

- `tshoot-method`: the whole loop, from the problem statement to the write-up.
- `tshoot-mtu-blackholes`: the method applied where small packets work and large ones don't.
- `tshoot-asymmetry-ecmp`: narrowing down along the path when a path isn't one path.
- `tshoot-capstone`: the method on an incident across several protocols, with nothing given away.
- Every module's troubleshooting lab, such as `ospf-troubleshooting` and `bgp-troubleshooting`,
  where you can practice it one protocol at a time.

## Reference

- Federal Communications Commission, Public Safety and Homeland Security Bureau, ["December 27, 2018 CenturyLink Network Outage Report"](https://docs.fcc.gov/public/attachments/DOC-359134A1.pdf), August 19, 2019: almost 37 hours and 911 effects (§I), the 3:56 a.m. inquiry, overloaded nodes, engineers on site in Omaha and Kansas City, the captured packet pointing at Denver, the 9:02 p.m. module removal, echoing packets, the disabled channel and 5:07 a.m. recovery (§III.C), unused features off and filters for expected traffic only (§VI) (Thirty-seven hours, and the packet that pointed at Denver)
- [Kepner-Tregoe: the Kepner-Tregoe method](https://kepner-tregoe.com/the-kepner-tregoe-method-a-structured-approach-to-problem-solving-and-decision-making/): the "is / is not" table by what, where, when and extent; Charles Kepner and Benjamin Tregoe
- [Google SRE book, Postmortem culture](https://sre.google/sre-book/postmortem-culture/): blameless write-ups and contributing causes
- [Request for Comments (RFC) 1470](https://www.rfc-editor.org/rfc/rfc1470.html), June 1993: an early catalog of tools for monitoring and debugging TCP/IP internets (Introduction)
- T. C. Chamberlin, ["The Method of Multiple Working Hypotheses"](https://www.whoi.edu/cms/files/chamberlin65sci_72744.pdf), Science (old series), vol. 15, p. 92, 1890, reprinted in Science in 1965: affection for a favorite theory, and keeping several hypotheses (Introduction, Why guessing fails)
- P. C. Wason, ["On the Failure to Eliminate Hypotheses in a Conceptual Task"](https://doi.org/10.1080/17470216008416717), Quarterly Journal of Experimental Psychology, vol. 12, no. 3, pp. 129-140, 1960: the 2, 4, 6 experiment (Introduction, Why guessing fails)
- John R. Platt, ["Strong Inference"](https://people.csail.mit.edu/ythomas/InterestingArticles/Strong_Inference.pdf), Science, vol. 146, no. 3642, 16 October 1964: tests that exclude hypotheses (Introduction, Hypotheses you can test)
- [Google SRE book, ch. 12, Effective Troubleshooting](https://sre.google/sre-book/effective-troubleshooting/): the hypothetico-deductive model, stopping the bleeding first, one end or bisection (Introduction, The loop)
- Hubert Zimmermann, ["OSI Reference Model: The ISO Model of Architecture for Open Systems Interconnection"](https://doi.org/10.1109/TCOM.1980.1094702), Institute of Electrical and Electronics Engineers (IEEE) Transactions on Communications, vol. COM-28, no. 4, April 1980: the 1977 subcommittee and the principles of layering (§I, §II) (Narrow it down by layer, Going deeper: where the layers came from)
- David D. Clark, ["The Design Philosophy of the DARPA Internet Protocols"](https://www.cs.princeton.edu/courses/archive/spring23/cos461/papers/Clark88.pdf), Computer Communication Review, vol. 18, no. 4, August 1988: conversation state in the hosts and weak failure reporting (§4), the split of TCP and IP (§5)
- [Kepner-Tregoe: company history](https://kepner-tregoe.com/about/history/): the 1958 founding and the 1965 book
- Amir Ranjbar, ["Structured Troubleshooting Approaches"](https://www.informit.com/articles/article.aspx?p=2273070&seqNum=2), InformIT, from the Cisco Press guide *Troubleshooting and Maintaining Cisco IP Networks*, 2015: the drawbacks of each strategy (Introduction, Going deeper: the classic strategies)
- [RFC 816 §3](https://www.rfc-editor.org/rfc/rfc816.html): David Clark, "Fault Isolation and Recovery", July 1982: doubting an isolated error message
- [RFC 3746 §2](https://www.rfc-editor.org/rfc/rfc3746.html#section-2): why control and forwarding are separate elements
