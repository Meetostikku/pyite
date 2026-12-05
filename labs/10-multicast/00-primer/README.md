# Multicast basics

Some traffic has one sender and many receivers: a live television channel on a provider's network, a stock
exchange's price feed, a classroom watching the same video, one software image pushed to a thousand
machines. This module builds the machinery that delivers it. This lesson comes first: the ideas the
labs then show you live, with no commands.

## The problem: one sender, many receivers

Say a video server sends a 5 megabit-per-second stream to 200 viewers. With ordinary **unicast**,
one copy per receiver, it sends 200 copies, 1,000 megabits per second, and the first link out of the
server carries all of them. Every viewer you add costs the server and that link another copy.

**Broadcast** goes the other way: send once to everyone on the network segment. That is cheap for
the sender, but every machine receives the stream whether it wants it or not, and routers don't
forward broadcasts at all, so it never leaves the local network.

**Multicast** sits between the two. The sender sends **one** copy to a **group address**. The
network copies the packet only where the path forks towards receivers, and sends it only down
branches where someone has asked for it. Think of a newsletter: the publisher prints one master,
and the post office makes copies only for the streets with subscribers.

```mermaid
flowchart TD
  S["source:<br/>sends one copy"] --> R1["r1"]
  R1 --> R2["r2: copies here"]
  R2 --> H1["receiver h1"]
  R2 --> H2["receiver h2"]
  R1 -.->|"no receivers:<br/>nothing sent"| R3["r3"]
```

## Group addresses

A multicast group is an address, not a machine. Any host can join it, and a source doesn't need to
be a member to send to it. In IPv4, groups are the block 224.0.0.0/4, every address from 224.0.0.0
to 239.255.255.255. A few ranges inside it matter:

| Range | Used for |
|---|---|
| 224.0.0.0/24 | the local link only; routers never forward these (224.0.0.1 is every host on the link) |
| 232.0.0.0/8 | source-specific multicast, met below |
| 239.0.0.0/8 | private groups for use inside one organisation, like 10.0.0.0/8 for unicast |
| the rest | groups for use across networks |

In IPv6, every address starting with `ff` is a group: `ff02::1` is every node on the link, and
`ff02::2` every router on it.

## From group address to MAC address

On Ethernet a frame needs a destination Media Access Control (MAC) address, and there's no Address
Resolution Protocol (ARP) for a group. Instead the MAC is computed from the group: IPv4 groups map to
`01:00:5e` followed by the low 23 bits of the address. So 239.1.1.1 goes in frames to
`01:00:5e:01:01:01`. A network card told to listen for that MAC lets those frames in and ignores
other groups.

Twenty-three bits can't hold all 28 bits that vary in a group address, so 32 groups share each
MAC: 239.129.1.1 and 224.1.1.1 also map to `01:00:5e:01:01:01`. The card lets them all in, and the
host's Internet Protocol (IP) stack drops the groups it never joined. IPv6 uses `33:33` followed by the low 32 bits of
the group.

## Joining: IGMP and MLD

Routers forward a group onto a network only if someone there wants it. Hosts say so with the
**Internet Group Management Protocol (IGMP)** in IPv4, and **Multicast Listener Discovery (MLD)**,
part of ICMPv6, in IPv6. They do the same job with different packets: hosts report, a router
listens.

- The router on the network, the **querier**, asks every minute or two: "who wants which groups?"
- A host that wants a group answers with a **membership report** for it. A host joining between
  queries sends a report at once rather than wait.
- If no one reports a group for a few query rounds, the router stops forwarding it.

If two routers share a network, they elect one querier, the one with the lowest address, so hosts
aren't asked twice.

Leaving is where time matters. An IGMP version 2 host that leaves says so. The router can't just
stop the stream, because another host on the same network may still want it. So it asks about that
one group, a **group-specific query**, a couple of times, a second apart. No answer, and it stops.
That pause is the **leave latency**, and it's why changing television channel on a multicast network can lag.

```mermaid
sequenceDiagram
  participant R as router (querier)
  participant H as host h1
  R->>H: query: who wants which groups?
  H->>R: report: I want 239.1.1.1
  Note over R: forwards 239.1.1.1 onto this network
  H->>R: leave 239.1.1.1
  R->>H: group query: anyone else want 239.1.1.1?
  R->>H: group query again
  Note over R: no answer, so it stops forwarding
```

IGMP version 3 and MLD version 2 add **source lists**: a host can say "I want 232.1.1.1, but only
from 10.0.1.10". That small addition is what makes source-specific multicast possible.

## Trees, and where packets may come from

IGMP and MLD only cover the last network, between a host and its router. Between routers, the
**Protocol Independent Multicast (PIM)** protocol builds a **distribution tree**: the set of links a
group's packets follow from a source to every interested router. "Protocol independent" means PIM
has no routing of its own: it borrows whatever unicast routes are in the routing table, however
they got there.

Unicast routing asks "where is the destination?" and sends the packet towards it. Multicast can't:
the destination is a group, and its members are everywhere. So a multicast router looks **backwards**,
at the source. It accepts a packet only if it arrived on the interface the router would itself use
to send unicast traffic *to* that source. This is the **Reverse Path Forwarding (RPF) check**.

| Packet from 10.0.1.10 arrives on | Route to 10.0.1.10 points out of | Result |
|---|---|---|
| eth1 | eth1 | passes: copied to every interested interface |
| eth2 | eth1 | fails: dropped |

Why so strict? Copies go out of several interfaces at once, and with loops in the topology a copy
could come back round and be copied again, forever. Accepting each source's packets on one
interface only, the one pointing back at the source, breaks every loop. A wrong or missing unicast
route therefore breaks multicast, even when unicast pings still work.

## PIM sparse mode: the rendezvous point

**Sparse mode** assumes receivers are few and scattered, so nothing is sent anywhere until someone
asks. A router that hears an IGMP report sends a PIM **join** one hop upstream, and each router
passes it on, hop by hop, laying a branch of the tree. Traffic then flows back down the branches
that joins built.

But join towards *what*? A receiver asks for a group, not a source, and often has no idea who sends
to it. So sparse mode picks a meeting place, the **rendezvous point (RP)**, a router every router
agrees on. Receivers' routers join towards the RP. That tree, rooted at the RP and the same for
every source in the group, is the **shared tree**, written (*,G): any source, group G.

A source's first router doesn't join anything; it **registers**. It wraps the source's first
packets in unicast and sends them to the RP. The RP unwraps them and sends them down the shared tree,
then joins towards the source itself and, once real multicast arrives that way, sends a
**register-stop**, so the wrapping ends.

```mermaid
sequenceDiagram
  participant LH as receiver's router
  participant RP as rendezvous point
  participant FH as source's router
  LH->>RP: join (*,G)
  FH->>RP: register: packets wrapped in unicast
  RP->>LH: packets down the shared tree
  RP->>FH: join (S,G)
  FH->>RP: packets as plain multicast
  RP->>FH: register-stop
```

The path through the RP is often a detour. So once traffic flows, the receiver's router learns the
source's address from the packets and joins **directly towards the source**: a **shortest-path
tree**, written (S,G), source S and group G. When packets arrive on it, the router prunes itself off
the shared tree. Think of meeting a stranger at a well-known café the first time, then going straight
to their house after that.

Each router keeps a table of this state: for each (*,G) or (S,G), the interface packets should come
in on, the one the RPF check chose, and the list of interfaces to copy them out of.

| Entry | Incoming | Outgoing |
|---|---|---|
| (*, 239.1.1.1) | eth1, towards the RP | eth3 |
| (10.0.1.10, 239.1.1.1) | eth2, towards the source | eth3 |

## Source-specific multicast: skip the meeting

If receivers already know the source, there is nothing to discover and no need to meet.
**Source-specific multicast (SSM)** has the host ask for a source and a group together, with IGMP
version 3 or MLD version 2, and its router joins (S,G) straight towards the source. There is no RP,
no shared tree, no register and no switchover. Groups in 232.0.0.0/8 are reserved for it.

The original model, where receivers ask for a group and an RP introduces them to sources, is
**any-source multicast (ASM)**. SSM is simpler and harder to disrupt, since nobody else can send to
your group and source pair; ASM suits groups where sources come and go and receivers can't know them
in advance, such as conferencing.

## Keeping the RP alive

In any-source multicast every new receiver and every new source depends on the RP. If it fails,
new joins have nowhere to go. Two ideas make it redundant:

- **Anycast RP**: two or more routers carry the *same* RP address. Unicast routing sends each router
  to the nearest, and if one fails, routing simply points at the next. The catch: a source may
  register with one RP while a receiver joins at another. So the RPs tell each other about their
  active sources, with the **Multicast Source Discovery Protocol (MSDP)** and its **Source-Active**
  messages, or with PIM itself.
- **Finding the RP**: every router must agree which address is the RP. You can configure it on each
  router, or let PIM's **bootstrap router** mechanism announce it, so a change in one place reaches
  every router.

One last detail: a multicast packet's time to live counts down at each router like any other. An
application that sends with a time to live of 1 never leaves its own network, however well the tree
is built.

## Check your understanding

1. A server streams to 50 receivers on five networks, ten on each. How many copies leave the server
   with unicast, and with multicast?

   <details class="deeper"><summary>Answer</summary>

   Unicast: 50, one per receiver. Multicast: one. Routers copy it where the path forks, and the
   router on each network sends one copy onto that network for all ten receivers there.

   </details>

2. Three hosts on one network watch 239.1.1.1 and one of them leaves. Why doesn't the router stop
   forwarding at once?

   <details class="deeper"><summary>Answer</summary>

   It can't tell whether anyone else on that network still wants the group. It sends a
   group-specific query and keeps forwarding; the other two hosts answer, so the stream stays.
   Only if nobody answers does it stop.

   </details>

3. A router receives packets from 10.0.1.10 on eth2, but its unicast route to 10.0.1.10 points out
   of eth1. What happens, and why?

   <details class="deeper"><summary>Answer</summary>

   It drops them: they fail the RPF check. Accepting a source's packets only on the interface that
   leads back to it is what stops copies looping forever.

   </details>

4. A receiver's application knows the one server that sends its group. Why is source-specific
   multicast a better fit than sparse mode with an RP?

   <details class="deeper"><summary>Answer</summary>

   There is nothing to discover, so the RP is a detour and a single point of failure for no gain.
   With SSM the router joins straight towards the known source.

   </details>

## Where you'll see this

- `mcast-igmp-mld`: group addresses, the MAC mapping, reports, the querier and leave latency.
- `mcast-pim-sm`: the RPF check, the RP, the shared tree, register and register-stop, and the
  switch to the shortest-path tree.
- `mcast-pim-ssm`: source lists in IGMP version 3, (S,G) joins and 232.0.0.0/8.
- `mcast-anycast-rp-msdp`: anycast RP, MSDP Source-Active messages and finding the RP.
- `mcast-troubleshooting`: the module's troubleshooting capstone, where you find faults with these tools yourself.
