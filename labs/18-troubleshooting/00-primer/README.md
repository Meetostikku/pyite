# Troubleshooting method

Every module so far has ended with a troubleshooting lab, one protocol at a time. Real outages don't
announce which protocol they belong to: someone says "it's broken", and you start with nothing but
that. This module is about the **method** that gets you from a complaint to a root cause, whatever
the protocol. This lesson comes first: the method, with no commands.

## Why guessing fails

Faced with a fault, the tempting thing is to try fixes: restart this, change that, see if it helps.
Sometimes it does, and nobody knows why, so it happens again next month. More often it doesn't, and
each change adds a new difference between the network you're looking at and the one that worked.

Three habits cause most wasted hours:

- **Changing several things at once.** If it starts working, which change fixed it? If it gets
  worse, which one broke it?
- **Jumping to a favourite cause.** "It's always the firewall" finds the firewall, whether or not
  the fault is there.
- **Believing a sign that confirms your guess and ignoring two that don't.** This is
  **confirmation bias**, and everyone has it.

A doctor doesn't prescribe at random until the patient feels better. They ask questions, examine,
order tests that tell one cause from another, then treat. The same method works on networks.

```quiz
question: "A user says the network is slow. You restart a switch and change a route at the same time, and it gets better. What do you know now?"
choices:
  - text: "The switch was the problem"
    why: "The route change could just as well have fixed it. With two changes at once, the result can't tell them apart."
  - text: "Very little: either change, both, or neither may have fixed it"
    correct: true
    why: "Changing several things at once destroys the evidence. The fault may also have gone away on its own, and it can come back next month."
  - text: "The route was the problem, because routes decide paths"
    why: "That is jumping to a favourite cause. Nothing you saw points at the route rather than the switch."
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

## Define the problem

"The network is down" isn't a problem you can test. A good problem statement says what fails, for
whom, to where, and since when. A few questions get you there:

| Ask | Why it narrows things |
|---|---|
| What exactly fails? An error, a timeout, slowness? | each points at different layers |
| Who is affected: one host, one site, everyone? | the fault is where the affected share something |
| To where: one destination, or all of them? | the same, on the far side |
| Does anything similar still work? | the difference between working and failing is a clue |
| Since when, and what changed then? | most faults follow a change |
| All the time, or now and then? | now and then suggests load, timers or one of several paths |

Compare two statements. "The Internet is broken" leaves everything open. "Since 09:40, hosts in the
10.1.2.0/24 office can't open web sites by name, though they can by address; the other offices are
fine" has already ruled out most of the network, and points somewhere specific.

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

Any explanation you propose must account for every row: it has to explain why the problem is
*here* and *not there*. An explanation that would also break the other offices is wrong, however
plausible it sounds. That one check removes most favourite causes before you've touched a device.

</details>

```show
title: What still works points at the fault
text: Three offices behind one gateway. Only one office complains, and only about names.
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

```mermaid
block-beta
  columns 1
  A["application: does the service answer?"]
  T["transport: does the connection open?"]
  N["network: is there a route, both ways?"]
  L["link: do neighbours see each other?"]
  P["physical: is the link up, error-free?"]
```

Each layer has a question and some evidence that answers it:

| Layer | Question | Evidence |
|---|---|---|
| physical | is the interface up, and are error counters still? | interface state and counters |
| link | does each side know its neighbour's address? | neighbour and address tables |
| network | do routers agree on a route, there and back? | routing tables, routing protocol sessions |
| transport | does the handshake complete? | a capture of the connection opening |
| application | does the service answer correctly? | its logs, its error messages |

You don't have to start at the bottom. **Bottom-up** is thorough, and best when you have no idea.
**Top-down** starts from what the user sees, and suits faults in one application. **Starting in the
middle** is often fastest: one ping by address tests the physical, link and network layers along a
whole path at once. If it works, all three are fine there, and you can look higher; if not, look
lower.

<details class="deeper"><summary>Going deeper: the classic strategies, and when each fits</summary>

Networking courses name a handful of strategies. They're not rivals; you switch between them as the
evidence comes in.

| Strategy | How it works | Best when |
|---|---|---|
| Bottom-up | check each layer from physical upward | the symptom is vague, or a lower layer is suspect (a new cable, a new link) |
| Top-down | start at the application and work down | one application fails and others work |
| Divide and conquer | test at a middle layer (a ping) and go up or down from the result | you have no strong lead; it halves the search each time |
| Follow the path | trace the packet device by device | you know the source and destination; the fault is "somewhere between" |
| Compare configurations | diff the failing device against a working one, or against yesterday | there's a healthy twin, or a known-good backup |
| Swap components | replace a cable, an optic, a port | a physical fault is likely and spares are at hand |

Swapping is the one to use carefully: it can fix a symptom without explaining it, and it changes the
evidence. Record what you swapped and why, so the write-up can say what the fault really was.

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
like looking up a word in a dictionary.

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

- The **control plane** is what the router *believes*: the neighbours it has, the routes it has
  learned, the paths it has chosen. Its evidence is tables and protocol sessions.
- The **data plane** is what the router *does* with each packet: forward it, drop it, change it. Its
  evidence is packets themselves, captures, counters and test traffic.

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

Not all evidence is equal. From strongest to weakest:

- **A capture** shows the actual packets: their addresses, flags, sizes and timing. A capture on both
  sides of a device is close to proof: the packet entered and never left, so the device dropped it.
- **Counters** are cheap and everywhere, but one reading says nothing. Take two, a few seconds apart,
  while the problem is happening, and see which counter moves.
- **Tables and state** show what the device believes, which, as above, isn't always what it does.
- **Logs** tell you what happened when, if the devices' clocks agree; with the Network Time Protocol
  (NTP) they do.
- **Someone's memory** of what changed is a lead, not evidence, until something above confirms it.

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
text: A drop counter on a router you suspect.
simplifies: Example values for illustration. One counter, one test of three packets; real routers have many counters, and you watch the one that moves.
stage:
  nodes:
    host: {at: [60, 160], kind: host}
    rb: {at: [460, 160], label: router B}
    srv: {at: [860, 160], kind: host, label: server}
  links: [host-rb, rb-srv]
tables:
  "router B: drop counter":
    columns: [when, reading]
    rows:
      - [first look, "4,120"]
simulate:
  - caption: "4,120 drops. That could be from last week, from a reboot, or from traffic nobody cares about. On its own it proves nothing."
  - caption: You read the counter again just before the test, then send exactly three test packets.
    send: [{path: [host, rb], label: "3 test packets", color: "#e8590c"}]
    tables: {"router B: drop counter": {set: [[just before, "4,120"]]}}
  - caption: Right after the test it reads 4,123. It moved by exactly the three packets you sent, while you were sending them, so it is counting your traffic.
    tables: {"router B: drop counter": {set: [[just after, "4,123"]]}}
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
office" predicts: router 3's table has no entry covering 10.1.2.0/24, and a ping from router 3 to an
office host fails while one to router 2 works.

Then test it, and try hardest to **disprove** it. One result that contradicts a hypothesis kills it;
ten that agree only make it likely. When you have two candidates, look for the one test whose result
would differ between them.

```quiz
question: "Two hypotheses fit everything so far: router 3 has no route back to the office, or the server is down. Which test helps most?"
choices:
  - text: "Ping the server from the office again"
    why: "It fails under both hypotheses, so its result can't tell them apart."
  - text: "Ping an office host from router 3, and ping the server from a router next to it"
    correct: true
    why: "Each result comes out differently depending on which hypothesis is true, so one of them gets disproved."
  - text: "Collect more evidence that agrees with your favourite"
    why: "Ten agreeing results only make a hypothesis likely; one contradicting result kills it. Look for the test that could disprove it."
```

## Fix one thing, then verify

When the evidence leaves one explanation, change **one** thing, and know how to undo it before you
start. Then verify against the original problem statement, not a proxy for it: can the hosts in that
office open web sites by name now? Finally check that nothing that worked before has stopped.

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
recovery step that took longer than expected. Reports from large operators list **contributing
factors** for that reason, and each one gets its own prevention item. Asking "why?" five times is a
good habit as long as you follow every branch, not just one.

A useful report is also **blameless**: it describes what each person knew and why their action made
sense at the time, rather than who made the mistake. People then report problems early and
honestly, which is the only way the prevention items get written. Google's Site Reliability
Engineering book describes the practice in its chapter on postmortem culture.

Operations teams also track a few times for every incident: when it started, when it was **detected**,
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
  where you can practise it one protocol at a time.

## Reference

- [Kepner-Tregoe: Problem analysis](https://kepner-tregoe.com/): the "is / is not" specification
- [Google SRE book, Postmortem culture](https://sre.google/sre-book/postmortem-culture/): blameless write-ups and contributing factors
- [RFC 1470](https://www.rfc-editor.org/rfc/rfc1470): an early catalogue of network troubleshooting tools
