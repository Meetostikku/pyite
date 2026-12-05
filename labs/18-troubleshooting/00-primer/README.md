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

## What routers believe, and what packets do

Every router has two halves, and a fault can hide in the gap between them:

- The **control plane** is what the router *believes*: the neighbours it has, the routes it has
  learned, the paths it has chosen. Its evidence is tables and protocol sessions.
- The **data plane** is what the router *does* with each packet: forward it, drop it, change it. Its
  evidence is packets themselves, captures, counters and test traffic.

Usually the two agree. When they don't, the control plane looks perfect and traffic still fails, or
the other way round. So never stop at "the session is up and the route is in the table". Ask whether
packets actually follow that route, and prove it with traffic.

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

## Hypotheses you can test

A useful hypothesis predicts something you can check, and that would come out differently if it were
wrong. "Something's wrong with the routing" predicts nothing. "Router 3 has no route back to the
office" predicts: router 3's table has no entry covering 10.1.2.0/24, and a ping from router 3 to an
office host fails while one to router 2 works.

Then test it, and try hardest to **disprove** it. One result that contradicts a hypothesis kills it;
ten that agree only make it likely. When you have two candidates, look for the one test whose result
would differ between them.

## Fix one thing, then verify

When the evidence leaves one explanation, change **one** thing, and know how to undo it before you
start. Then verify against the original problem statement, not a proxy for it: can the hosts in that
office open web sites by name now? Finally check that nothing that worked before has stopped.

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
