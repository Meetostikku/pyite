# How the phone network works: circuits, hierarchy and numbering

## Introduction

**What it is.** When you load a web page, your data is chopped into packets. Those packets share cables with
thousands of other users. A traditional phone call on the **Public Switched Telephone Network
(PSTN)** does the opposite. The network carves out a private lane, end to end, just for your voice.
It holds that lane open until someone hangs up.

**Where it came from.** The first lesson, `pstn-reading-a-history-of-telephony`, told how that network
grew: the central office replaced a wire between every two phones, switching became automatic, and
call setup moved onto its own signaling network. This lesson looks at the network those steps built.
Calls climbed a hierarchy of switches, and the phone number told each switch where to send them. A 1986 report of the National Telecommunications and Information Administration (NTIA) gives the scale of the five-class network: about 600
million calls a day in 1980
([NTIA Report 86-191](https://its.ntia.gov/publications/download/86-191_ocr.pdf)).

**Where this lesson fits.** This is the second lesson of the telephone network (PSTN) module. It covers five things:

- why the phone network was built around dedicated circuits;
- how subscriber wires climb a hierarchy of switches to reach anywhere on Earth;
- how phone numbers work as routing addresses for that hierarchy, and how a ported number breaks
  and then repairs that idea;
- why a full trunk blocks new calls;
- how engineers size a trunk group with the busy hour and the Erlang B formula.

The next lesson, `pstn-reading-pots-the-analog-line`, opens up the first link of the chain: the copper
line from the central office to your phone.

## Before you start

This lesson builds on the history lesson before it: what a central office does, why switching became
automatic, and why call setup moved off the voice path onto its own signaling network. You should also
know in outline how an Internet Protocol (IP) network forwards packets, because the lesson compares the
two.

## Concepts for this lesson

These are the terms the lesson uses. Each section below explains them in more depth.

- **Circuit switching:** the network reserves a path of fixed size between the two phones for the
  whole call. The path stays reserved even when nobody is speaking.
- **Packet switching:** data is split into packets. Packets share links with other traffic, and no
  path is reserved in advance.
- **Local loop:** the pair of copper wires (or other access line) from a home or business phone to
  the phone company's local building.
- **Central Office (CO), or Class 5 end office:** that local building and its switch. Local loops
  end here, dial tone comes from here, and local calls are switched here. Class 5 is the lowest of five
  switch classes, which a later Part explains.
- **Trunk:** a circuit between two switches. The trunks between the same two switches form a **trunk
  group**.
- **Tandem switch:** a switch one level up. It links several Class 5 end offices. No phones connect
  to it directly.
- **Toll switch:** a long-distance switch. It links regional networks to national and international
  routes.
- **E.164:** the worldwide numbering plan of the International Telecommunication Union
  Telecommunication Standardization Sector (ITU-T). An international phone number has at most 15
  digits.
- **North American Numbering Plan (NANP):** the 10-digit plan behind country code `1`. It covers the
  United States, Canada and participating Caribbean nations and territories.
- **Call blocking:** the switch rejects a new call because every circuit on the trunk group it needs
  is in use. The caller usually hears a fast busy (reorder) tone.

## Circuit switching versus packet switching

Why did the phone network reserve a circuit for every call? Because a conversation cannot
tolerate unpredictable pauses. When telephone switching was invented, there were no digital buffers
or packet routers. The only way to promise smooth, low-delay speech was an unbroken path from caller
to callee for the whole call. At first that path was electrical; later it was a digital time slot.

The trade-off is efficiency versus predictability:

| Property | Circuit switching (PSTN) | Packet switching (Internet Protocol, IP) |
|---|---|---|
| **Setup** | Path reserved end-to-end before talking | No path reserved; IP packets routed hop by hop |
| **Bandwidth during silence** | Still reserved and idle (wasted) | Shared by other users' packets |
| **Delay & jitter** | Constant and predictable | Variable (depends on queues along the path) |
| **Under heavy load** | New calls are **blocked**; active calls stay crystal clear | Packets **queue** or drop; all flows share the pain |

```show
title: "Circuit switching vs packet switching during a quiet pause"
text: Compare a reserved PSTN circuit (idle during silence) with an IP link where another user's packets fill the gap.
simplifies: Two calls share one trunk capacity of two channels on the PSTN side, and one shared link on the IP side.
stage:
  nodes:
    p1: {at: [40, 60], kind: phone, label: "PSTN phone A"}
    co1: {at: [200, 60], kind: exchange, label: "CO A"}
    co2: {at: [380, 60], kind: exchange, label: "CO B"}
    p2: {at: [540, 60], kind: phone, label: "PSTN phone B"}
    h1: {at: [40, 200], kind: host, label: "IP host A"}
    r1: {at: [200, 200], kind: router, label: "r1"}
    r2: {at: [380, 200], kind: router, label: "r2"}
    h2: {at: [540, 200], kind: host, label: "IP host B"}
  links:
    - p1-co1
    - {co1-co2: "circuit ch 1"}
    - co2-p2
    - h1-r1
    - {r1-r2: "shared IP"}
    - r2-h2
tables:
  "link usage":
    columns: [network, "during speech", "during silence"]
    rows:
      - [PSTN circuit, "ch 1 busy (64k)", "ch 1 still reserved"]
      - [IP packet link, "voice packets", "free for other traffic"]
simulate:
  - caption: "PSTN call setup: CO A and CO B reserve channel 1 exclusively for Alice and Bob before they say hello."
    send:
      - {from: co1, to: co2, label: "reserve ch 1", color: "#1c7ed6", pdu: {proto: Circuit setup, Channel: "ch 1 (64 kbit/s)", State: "Reserved"}}
    ports: {co1:co2: {text: "ch 1 locked", tone: ok}}
  - caption: "Both sides talk: the PSTN circuit carries steady voice, and the IP link carries voice packets."
    send:
      - {path: [p1, co1, co2, p2], label: "PSTN voice", color: "#2b8a3e"}
      - {path: [h1, r1, r2, h2], label: "IP voice pkt", color: "#e8590c"}
  - caption: "Alice pauses to listen. On the PSTN, channel 1 stays locked and idle — nobody else can borrow it. On IP, another user's web download immediately uses the link."
    send:
      - {path: [h1, r1, r2, h2], label: "other user's TCP", color: "#1c7ed6"}
    ports: {co1:co2: {text: "idle (locked)", tone: warn}, r1:r2: {text: "shared", tone: info}}
```

## The local loop: the last mile to your wall jack

Every wired residential telephone connects to the PSTN over a **local loop** (also called the
**subscriber line**). It is a dedicated pair of twisted copper wires — historically named **Tip**
and **Ring** after the tip of a manual switchboard plug and the ring just behind it.

Follow that pair from your home:

1. It joins dozens of neighbors' pairs in a street-side pedestal or cabinet.
2. It runs in a thick multi-pair **feeder cable**, underground or on poles.
3. It ends on a huge wiring rack in your local CO, the **Main Distribution Frame (MDF)**.
4. From the MDF, a jumper wire connects your pair to a **line card** on the Class 5 end office
   switch.

```show
title: "The local loop from wall jack to Class 5 switch"
text: Trace a subscriber's dedicated copper pair from a home phone through the street cabinet to the Central Office.
simplifies: One copper pair shown inside a feeder cable that in reality carries hundreds or thousands of pairs.
stage:
  nodes:
    phone: {at: [40, 120], kind: phone, label: "home phone"}
    cab: {at: [200, 120], kind: mux, label: "street cabinet"}
    mdf: {at: [360, 120], kind: switchboard, label: "CO MDF"}
    c5: {at: [520, 120], kind: exchange, label: "Class 5 switch"}
  links:
    - {phone-cab: "drop wire"}
    - {cab-mdf: "feeder cable"}
    - {mdf-c5: "line card"}
tables:
  "local loop segments":
    columns: [segment, medium, shared]
    rows:
      - [drop wire, "1 copper pair", "no (dedicated)"]
      - [feeder cable, "bundled pairs", "1 pair per home"]
      - [line card, "CO switch port", "dedicated port"]
simulate:
  - caption: "At rest (on-hook), the Class 5 line card puts battery voltage on the copper pair and waits for current to flow."
    ports: {c5:mdf: {text: "idle · -48 V", tone: muted}}
  - caption: "You pick up the handset. Current flows along your dedicated copper pair through the street cabinet and MDF to your line card."
    send:
      - {path: [phone, cab, mdf, c5], label: "off-hook current", color: "#1c7ed6", pdu: {proto: Local loop, Pair: "Tip & Ring", State: "Off-hook"}}
    ports: {c5:mdf: {text: "off-hook", tone: info}}
  - caption: "The Class 5 switch detects the loop current and sends dial tone back down the same pair, signaling that it is ready for digits."
    send:
      - {path: [c5, mdf, cab, phone], label: "dial tone", color: "#2b8a3e"}
    ports: {phone:cab: {text: "dial tone", tone: ok}}
```

Every home needs its own copper pair back to the CO. So the local loop has always been the most
expensive part of the phone network to build and maintain.

## The switching hierarchy: end offices, tandems and toll switches

A single Class 5 end office serves an area of a city, a town or a few villages: from several hundred
to about 100,000 subscribers. If Alice calls her neighbor Bob on the same Class 5 switch, the call never
leaves the building.

Now say a city has 20 Class 5 end offices. Wiring each one directly to every other one would take
$20 \times 19 / 2 = 190$ **trunk groups** (a trunk is a circuit between two switches). Instead,
carriers build a **hierarchy**:

```mermaid
flowchart TD
  T1["Toll / IXC Switch (Long Distance)"] --- Tan1["Tandem Switch (Metro A)"]
  T1 --- Tan2["Tandem Switch (Metro B)"]
  Tan1 --- EO1["Class 5 End Office 1"]
  Tan1 --- EO2["Class 5 End Office 2"]
  Tan2 --- EO3["Class 5 End Office 3"]
  EO1 -. "High-usage direct trunk" .-> EO2
```

- **Class 5 (end office):** connects directly to subscribers' local loops. It provides dial tone,
  ringing, voicemail and local switching.
- **Tandem switch:** connects Class 5 end offices across a city or region. Only trunks between
  offices plug into it, never subscriber phones. It is often called Class 4, after the toll centers
  in the Bell System's old five-class hierarchy.
- **Toll or Interexchange Carrier (IXC) switch:** connects tandem switches across cities, regions
  and countries, for long-distance and international calls.

In practice, carriers add shortcuts to the hierarchy. Say End Office 1 and End Office 2 exchange a
lot of calls every day. The carrier installs a **high-usage direct trunk** between them. If that
trunk fills up in a busy hour, the switch **overflows** new calls up to the **final route**, through
the tandem switch.

```show
title: "Direct high-usage trunk with overflow to a tandem switch"
text: Watch normal calls take a direct trunk between two end offices, then overflow through the tandem when the direct trunk is full.
simplifies: Direct trunk shown with capacity 1 call; real high-usage trunk groups carry dozens or hundreds of channels.
stage:
  nodes:
    p1: {at: [40, 180], kind: phone, label: "Alice"}
    eo1: {at: [180, 180], kind: exchange, label: "End Office 1"}
    tan: {at: [320, 40], kind: exchange, label: "Tandem"}
    eo2: {at: [460, 180], kind: exchange, label: "End Office 2"}
    p2: {at: [590, 180], kind: phone, label: "Bob"}
  links:
    - p1-eo1
    - {eo1-eo2: "direct (HU)"}
    - eo1-tan
    - tan-eo2
    - eo2-p2
tables:
  "End Office 1 trunk groups":
    columns: [trunk, role, status]
    rows:
      - [EO1-EO2, high-usage, "idle (0/1)"]
      - [EO1-Tandem, final route, "idle (0/10)"]
simulate:
  - caption: "Call 1 from End Office 1 to End Office 2 takes the direct high-usage (HU) trunk: fewer hops and lower cost."
    send:
      - {path: [p1, eo1, eo2, p2], label: "Call 1 (direct)", color: "#2b8a3e"}
    tables: {"End Office 1 trunk groups": {set: [[EO1-EO2, high-usage, "full (1/1)"]]}}
    ports: {eo1:eo2: {text: "full (1/1)", tone: warn}}
  - caption: "Call 2 arrives for End Office 2. The direct trunk is full, so End Office 1 automatically overflows Call 2 up to the Tandem switch."
    send:
      - {path: [p1, eo1, tan, eo2, p2], label: "Call 2 (overflow)", color: "#1c7ed6", pdu: {proto: Trunk routing, Primary: "EO1-EO2 full", Route: "Overflow -> Tandem"}}
    tables: {"End Office 1 trunk groups": {set: [[EO1-Tandem, final route, "in use (1/10)"]]}}
    ports: {eo1:tan: {text: "overflow", tone: ok}}
```

```quiz
question: "Why do telephone carriers deploy tandem switches instead of wiring every Class 5 end office directly to every other end office?"
choices:
  - text: "A full mesh of trunks grows quadratically with the number of end offices; a tandem aggregates inter-office traffic with far fewer trunk groups"
    correct: true
    why: "Connecting N offices directly takes N(N-1)/2 trunk groups, most of which would be underused. A tandem lets every office reach all others over a single trunk group."
  - text: "Class 5 switches cannot talk directly to another Class 5 switch"
    why: "Class 5 switches routinely have direct high-usage trunks to busy neighbors; tandems handle smaller routes and overflow."
  - text: "Tandem switches are required to supply -48 V battery power to subscriber phones"
    why: "Battery power and dial tone come from the Class 5 end office where the local loop terminates, never from a tandem."
```

## The five classes and the final route

The three levels above are today's short version. For decades before the mid-1980s, the telephone
companies of the United States and Canada ran a more formal plan. Every
switching center had a **class** from 1 to 5, set by the highest switching job it did, how it
connected to other centers and its transmission requirements. A 1983 report of the National
Telecommunications and Information Administration (NTIA) counts the centers:

| Class | Name | Number (1983 report) |
|---|---|---|
| 1 | Regional Center | 10 |
| 2 | Sectional Center | 63 |
| 3 | Primary Center | 204 |
| 4 | Toll Center (including Class 4X intermediate points) | about 900 |
| 5 | End Office (with tandems) | about 10,000 |

Each office **homed** on one office of a higher class, and those homing links formed the **final
route**, a tree with the ten regional centers at its root. A higher class could do every lower
class's job: a regional center could also act as a toll center. The rule for picking a path was
"switch at the lowest level possible". Two lines on one end office meet in that office. Two end
offices on the same toll center meet there.

The final route is the path of last resort, and in the extreme it is long. A call between two end
offices whose chains meet only at the top climbs Class 5, 4X, 4, 3, 2 and 1 on one side, crosses
between two regional centers, and comes down the other side: twelve switches and eleven trunk
groups in series. The whole chain had to be engineered for a low chance of blocking in the busy
hour, because every call that overflowed anywhere ended up on some part of it.

To keep most calls off that long road, the plan added **High-Usage (HU) trunk groups**: direct ties
between any two offices with enough traffic to pay for them. HU groups were engineered to run
nearly full in the busy hour, and each had an alternate route. A switch that found an HU group full
tried the next route in its list, and finally the final route. A **one-level limit** usually kept
HU groups between classes that differ by no more than one, though traffic and cost made many
exceptions.

What changed it was software. AT&T began moving its long-distance network to **Dynamic
Nonhierarchical Routing (DNHR)** in August 1984, planned to finish in 1987, on 92 4ESS switches. In
DNHR the switches have no classes. Using stored program control and common-channel signaling, the
routing patterns could change up to ten times a day to follow measured and forecast calling. The
tree gave way to a mesh that picks its paths by time of day.

```show
title: "High-usage first, then the final route up the hierarchy"
text: "A toll call between two cities, first on a direct high-usage group, then overflowing up the home chain when that group is full."
simplifies: "Two primary centers meet at one sectional center; the extreme final route climbs to two Class 1 regional centers, 12 switches in all. Group sizes are not shown."
stage:
  nodes:
    eoA: {at: [40, 220], kind: exchange, label: "Class 5 EO A"}
    tcA: {at: [170, 140], kind: exchange, label: "Class 4 TC A"}
    pcA: {at: [300, 60], kind: exchange, label: "Class 3 PC A"}
    sc: {at: [430, 10], kind: exchange, label: "Class 2 SC"}
    pcB: {at: [560, 60], kind: exchange, label: "Class 3 PC B"}
    tcB: {at: [690, 140], kind: exchange, label: "Class 4 TC B"}
    eoB: {at: [820, 220], kind: exchange, label: "Class 5 EO B"}
  links:
    - eoA-tcA
    - tcA-pcA
    - pcA-sc
    - sc-pcB
    - pcB-tcB
    - tcB-eoB
    - {tcA-tcB: "HU group"}
tables:
  "TC A routing list for city B":
    columns: [choice, route, state]
    rows:
      - ["1", "HU TC A–TC B", idle]
      - ["final", "up to PC A", idle]
simulate:
  - caption: "EO A sends a toll call to its toll center. TC A's first choice for city B is the direct high-usage group to TC B: four switches end to end."
    send:
      - {path: [eoA, tcA, tcB, eoB], label: "call 1 on HU", color: "#2b8a3e"}
    tables: {"TC A routing list for city B": {set: [["1", "HU TC A–TC B", "full"]]}}
    ports: {tcA:tcB: {text: "HU full", tone: warn}}
  - caption: "The busy hour fills the HU group, which was engineered to run nearly full. Call 2 finds no free circuit on its first choice."
    send:
      - {from: tcA, to: tcB, label: "call 2", color: "#c92a2a", drop: "HU group full"}
  - caption: "TC A overflows call 2 to its final route: up its home chain to PC A and the sectional center, then down B's chain. Seven switches instead of four."
    send:
      - {path: [eoA, tcA, pcA, sc, pcB, tcB, eoB], label: "call 2 on final route", color: "#1c7ed6", pdu: {proto: Alternate routing, First: "HU TC A–TC B full", Next: "final route via PC A"}}
    tables: {"TC A routing list for city B": {set: [["final", "up to PC A", "in use"]]}}
    ports: {tcA:pcA: {text: "overflow", tone: info}}
  - caption: "What you end with: the hierarchy carries most calls on short HU paths and keeps the final route, engineered for low blocking, for the overflow. DNHR later replaced the fixed tree with routing tables that change during the day."
```

```quiz
question: "In the Bell System's five-class plan, what was the final route?"
choices:
  - text: "The chain of homing links up the hierarchy and down again, used as the last resort when high-usage groups were full"
    correct: true
    why: "NTIA Report 83-118 (1983) defines the final route as the path from the perimeter to the center of the hierarchy and out again, used as last resort by all traffic, including overflow from HU routes."
  - text: "The direct trunk between two toll centers with the most traffic"
    why: "That is a high-usage group; NTIA Report 86-191 says HU groups carry only part of the offered traffic and overflow by alternate routing."
  - text: "The route DNHR chose for a call at a given time of day"
    why: "DNHR (from August 1984, NTIA Report 86-191) was classless; the final route belongs to the older hierarchical plan."
```

## The numbering plan: E.164, NANP and international routing

A phone number is not a random ID. It is a **hierarchical routing address**. Each switch along
the path only needs to read the leading digits to pick the next trunk.

### Why a phone number became an address

In 1951, long-distance calls in the Bell System were dialed by toll operators, and an operator
did not dial a place. She dialed a **route**, one trunk-group code per toll link. A call from
Cleveland to New Castle, Delaware, took code 215 (Cleveland to Philadelphia), then 302
(Philadelphia to Wilmington), then 17 (Wilmington to New Castle), then the subscriber's number:
`21530217` and the number. If she picked an alternate route, every code changed.

O. Myers of Bell Labs explained in May 1951 why this could not grow into nationwide dialing. A
national call might cross up to seven switches, so the code strings would become unwieldy. And
automatic alternate routing, which the plan needed, is impossible when the dialed digits name the
route.

AT&T's answer, planned in 1947 and put into service from 1951, was to **give every telephone one
fixed address and let the switches work out the route**. The United States and Canada were split
into 88 numbering-plan areas, each with a three-digit area code, and each central office inside
an area got its own three-digit code. At most ten digits then named any telephone from anywhere.
That is the hierarchical address the rest of this section takes apart.

```show
title: "1951: dialing a route versus dialing an address"
text: Step through a toll call dialed as trunk-group codes, then the same call dialed as an address.
simplifies: Four toll offices stand for the Bell System toll network; the subscriber's own number and the operators at each end are left out, and the busy link is an illustration.
stage:
  nodes:
    cle: {at: [40, 120], kind: exchange, label: Cleveland}
    phl: {at: [250, 40], kind: exchange, label: Philadelphia}
    wil: {at: [460, 40], kind: exchange, label: Wilmington}
    nc: {at: [660, 120], kind: exchange, label: New Castle}
    alt: {at: [350, 220], kind: exchange, label: another toll office}
  links: [cle-phl, phl-wil, wil-nc, cle-alt, alt-nc]
simulate:
  - caption: "Before 1951's plan, the Cleveland operator dials 215 first: the code of the trunk group to Philadelphia, not the code of a place."
    send:
      - {from: cle, to: phl, label: "215", color: "#1c7ed6"}
  - caption: "Then 302 for the Philadelphia–Wilmington trunks and 17 for Wilmington–New Castle: 21530217 before the subscriber's number."
    send:
      - {from: phl, to: wil, label: "302", color: "#1c7ed6"}
      - {from: wil, to: nc, label: "17", color: "#1c7ed6", at: 0.6}
  - caption: "If those trunks are busy and the operator picks another route, every code in the string changes. A switch can't reroute on its own, because the digits name the route."
    links: {phl:wil: blocked}
    send:
      - {from: cle, to: alt, label: "new codes?", color: "#c92a2a", drop: "codes name a route"}
  - caption: "The nationwide plan: the operator dials an area code, an office code and the number, at most ten digits, and each switch translates them into a trunk. The same address works over either route."
    links: {phl:wil: up}
    send:
      - {path: [cle, alt, nc], label: "area code + number", color: "#2b8a3e"}
    ports: {nc:alt: {text: "one address", tone: ok}}
```

The global standard is **ITU-T Recommendation E.164**. An E.164 number has **at most 15 digits**.
That count leaves out the `+` sign and the **exit code**, the local prefix you dial to call abroad,
such as `011` in North America or `00` in most of Europe. The number has two main parts:

1. **Country Code (CC):** 1 to 3 digits identifying a country or shared numbering region (for
   example, `1` for North America, `44` for the United Kingdom, `353` for Ireland).
2. **National Significant Number (NSN):** Assigned by each country's numbering administrator,
   usually split into a **National Destination Code (NDC)** (such as an area or mobile code) and a
   **Subscriber Number (SN)**.

### Example 1: North American Numbering Plan (NANP)

The **North American Numbering Plan Administrator (NANPA)** manages country code `1`. National
numbers have a fixed 10-digit format, written **`NPA-NXX-XXXX`**. Here `N` is any digit `2–9` and `X`
is any digit `0–9`:

| Part | Example (`+1-212-555-0142`) | Meaning |
|---|---|---|
| Country Code | `1` | NANP (U.S., Canada, participating Caribbean nations) |
| Numbering Plan Area (NPA) (Area Code) | `212` | Geographic region (Manhattan, New York) or non-geographic service (`800`) |
| NXX (Central Office code) | `555` | Specific Class 5 exchange (or rate center block) |
| `XXXX` (Line number) | `0142` | Individual subscriber line within that exchange |

### Example 2: An international number (United Kingdom)

Outside the NANP, national numbers do not have to be 10 digits or split 3-3-4. Take
**`+44-20-7946-0123`**. It comes from a range that Ofcom, the U.K. regulator, keeps for drama and
examples. It breaks down like this:

| Part | Value | Meaning |
|---|---|---|
| Country Code | `44` | United Kingdom (2-digit CC) |
| Area Code (NDC) | `20` | London (leading trunk prefix `0` from `020` is dropped in E.164) |
| Subscriber Number | `7946 0123` | Local exchange and line within London |

Notice that `+442079460123` is 12 digits total — well within E.164's 15-digit limit.

```show
title: "How switches translate an international E.164 number hop by hop"
text: Watch a caller in New York dial London (+44 20 7946 0123) and see which digits each switch inspects.
simplifies: Number portability database lookups (covered in the next Part and in the SS7 lesson) are omitted; the exit code 011 is stripped at the originating office.
stage:
  nodes:
    ny: {at: [40, 120], kind: phone, label: "NY caller"}
    eo_ny: {at: [170, 120], kind: exchange, label: "NY Class 5"}
    intl: {at: [310, 120], kind: gateway, label: "Intl gateway"}
    uk_tan: {at: [450, 120], kind: exchange, label: "London tandem"}
    eo_uk: {at: [580, 120], kind: exchange, label: "London CO"}
  links:
    - ny-eo_ny
    - eo_ny-intl
    - {intl-uk_tan: "intl trunk"}
    - uk_tan-eo_uk
tables:
  "digit analysis":
    columns: [switch, "digits inspected", decision]
    rows:
      - [NY Class 5, "011 (exit)", "route to intl gateway"]
      - [Intl gateway, "44 (CC)", "select UK trunk"]
      - [London tandem, "20 7946", "select local CO"]
      - [London CO, "0123", "ring subscriber line"]
simulate:
  - caption: "The NY caller dials 011-44-20-7946-0123. NY Class 5 sees exit code 011 and routes the call to the international gateway."
    send:
      - {from: ny, to: eo_ny, label: "011-44-20-7946-0123", color: "#1c7ed6"}
      - {from: eo_ny, to: intl, label: "+44 20 7946 0123", color: "#1c7ed6", at: 0.4, pdu: {proto: Digit analysis, Matched: "011 (intl exit)", Next: "Intl gateway"}}
  - caption: "The international gateway inspects only Country Code 44 (UK) — it does not need to know London's street exchanges — and sends the call over a UK trunk."
    send:
      - {from: intl, to: uk_tan, label: "+44 20 7946 0123", color: "#2b8a3e", pdu: {proto: Digit analysis, Matched: "CC 44 (UK)", Next: "London tandem"}}
  - caption: "The London tandem inspects 20-7946 and routes to the serving London Class 5 end office, which inspects 0123 and rings the destination phone."
    send:
      - {from: uk_tan, to: eo_uk, label: "20-7946-0123", color: "#2b8a3e", pdu: {proto: Digit analysis, Matched: "20-7946 -> CO", Line: "0123"}}
    ports: {uk_tan:eo_uk: {text: "ringing 0123", tone: ok}}
```

```quiz
question: "A caller in Europe dials a New York number +1-212-555-0142. Which part of the number does the European international gateway switch need to inspect?"
choices:
  - text: "Only the Country Code (1) to pick a trunk group to North America"
    correct: true
    why: "Hierarchical E.164 numbering lets international gateways route on the 1-to-3-digit country code without storing every foreign area code and local exchange."
  - text: "All 11 digits, to find the exact Class 5 line card in Manhattan"
    why: "Only the terminating Class 5 switch in Manhattan needs the final four digits (0142)."
  - text: "The last four digits (0142) first, then the country code"
    why: "Switches analyze numbers from most general (left) to most specific (right), just like IP prefix routing."
```

## Number portability: when the number stops naming the switch

The NANP table above has a hidden assumption: the NXX code names the end office that serves the
line. Every switch in North America could route on the first six digits alone. Since the
Telecommunications Act of 1996, that is no longer always true. The Act defines **number
portability** as the ability to keep your number, at the same location, when you change carrier. A
ported number keeps its NPA-NXX, but the line now hangs off another company's switch. Routing on the
digits alone would deliver the call to the old switch, which no longer serves that line.

The fix keeps the address idea and adds one level of indirection. Every switch that serves ported
numbers gets a **Location Routing Number (LRN)**: an ordinary-looking 10-digit number that names the
switch. A national database, the **Number Portability Administration Center (NPAC)**, holds the
routing data for every ported number in the United States and Canada; it is run today by iconectiv.
Each carrier keeps a local copy, fed by its **Local Service Management System (LSMS)**, so that
lookups never have to cross the country.

Here is a worked example with fictional numbers. Bob's line, `212-555-0142`, used to sit on
Carrier X's switch. He moves to Carrier Y, keeping the number. Carrier Y's switch has the LRN
`212-555-9000`.

1. Alice dials `212-555-0142`. Her switch sees that the NPA-NXX `212-555` is marked as open to
   porting, so before routing it **dips** the database: it sends a query to a portability database over
   Signaling System No. 7 (SS7), the switches' own signaling network.
2. The answer is the LRN `212-555-9000`. The switch now routes on the LRN, exactly as it would route
   any number in that range, and the call reaches Carrier Y's switch.
3. The switch then sends a setup message in the ISDN User Part (ISUP), SS7's call-setup protocol. In the
   North American version, set by the American National Standards Institute (ANSI), that message carries
   the LRN in its Called Party Number, and Bob's number, marked as the ported number, in the Generic
   Address Parameter (GAP). Carrier Y's switch sees its own LRN and rings the line named in the GAP. The
   SS7 lesson teaches ISUP and its messages.

The same two values cross into Voice over IP (VoIP). Request for Comments (RFC) 4694 puts them in a
`tel` Uniform Resource Identifier (URI). In its example
`tel:+1-202-533-1234;npdi;rn=+1-202-544-0000`, the number is the one dialed, `rn` is the routing
number, and `npdi` (the number portability dip indicator) tells later switches the dip is already
done, so they don't repeat it. The carrier that first held a ported number is its **donor carrier**.

Who does the dip? Federal Communications Commission (FCC) rules make the **N-1 carrier**, the carrier
just before the one that serves the number, responsible for the query. A local carrier may block a call
that arrives unqueried only if doing the query itself would be likely to harm network reliability.

What can go wrong follows from the design. The answer is only as good as the copy it comes from:
if a carrier's local database has not yet received an update from the NPAC, its switches route on
the old data. And a number range not marked as portable is never dipped at all, so it is always
routed on its digits.

```show
title: "A call to a ported number: dip first, then route on the LRN"
text: "Bob's number moved from Carrier X's switch to Carrier Y's. Step through Alice's call."
simplifies: "One portability database stands for the NPAC and each carrier's local copy, and the STPs in the SS7 network are drawn as one link. All numbers are fictional (555-01xx and an example LRN)."
stage:
  nodes:
    alice: {at: [40, 200], kind: phone, label: "Alice"}
    swA: {at: [220, 200], kind: exchange, label: "Alice's switch (N-1)"}
    db: {at: [220, 40], kind: server, label: "portability DB"}
    swX: {at: [480, 110], kind: exchange, label: "Carrier X (old)"}
    swY: {at: [480, 290], kind: exchange, label: "Carrier Y (LRN)"}
    bob: {at: [680, 290], kind: phone, label: "Bob 212-555-0142"}
  links:
    - alice-swA
    - {swA-db: "SS7 query"}
    - swA-swX
    - swA-swY
    - swY-bob
tables:
  "Alice's switch":
    columns: [step, digits, routes to]
    rows: [["dialed", "212-555-0142", "?"]]
simulate:
  - caption: "Alice dials 212-555-0142. Without portability, the NXX 555 would send the call to Carrier X's switch, where Bob's line used to be."
    send:
      - {from: alice, to: swA, label: "212-555-0142", color: "#1c7ed6"}
    ports: {swA:swX: {text: "old home of 555", tone: muted}}
  - caption: "The NPA-NXX is marked portable, so the switch dips the database first: where does 212-555-0142 live now?"
    send:
      - {from: swA, to: db, label: "query 212-555-0142", color: "#1c7ed6"}
      - {from: db, to: swA, label: "LRN 212-555-9000", color: "#2b8a3e", at: 0.5, pdu: {proto: Portability query, Dialed: "212-555-0142", LRN: "212-555-9000"}}
    tables: {"Alice's switch": {set: [["after dip", "LRN 212-555-9000", "Carrier Y"]]}}
  - caption: "The switch routes on the LRN to Carrier Y. The IAM's Called Party Number holds the LRN and the GAP holds Bob's number, so Carrier Y rings the right line."
    send:
      - {path: [swA, swY, bob], label: "routed by LRN", color: "#2b8a3e", pdu: {proto: ANSI ISUP IAM, Called Party: "212-555-9000 (LRN)", GAP: "212-555-0142 (ported)"}}
    ports: {swY:bob: {text: "ringing", tone: ok}}
  - caption: "What goes wrong: a switch with a stale local copy gets the old answer and sends the call to Carrier X, which no longer serves the line. What you end with: the number is still an address, but a database now sits between the address and the switch."
    send:
      - {from: swA, to: swX, label: "stale data", color: "#c92a2a", drop: "line not here"}
    ports: {swA:swX: {text: "stale route", tone: bad}}
```

```quiz
question: "Bob ported his number to a new carrier. Which value does the network route the call on after the database dip?"
choices:
  - text: "The Location Routing Number (LRN) of the switch that now serves Bob, with his dialed number carried alongside"
    correct: true
    why: "The LRN is a 10-digit number that names the serving switch (LNP article in References); 47 CFR 52.21(e) defines the database method that supplies such routing information."
  - text: "Bob's dialed NPA-NXX, as before portability"
    why: "Routing on the dialed NPA-NXX would reach the old switch; that is the problem portability solves."
  - text: "Bob's E.164 country code only"
    why: "The country code picks a country; inside the NANP a ported number still needs the LRN to find the serving switch."
```

## Why a call holds its path — and what happens when trunks fill up

Every active PSTN call holds one channel on **every** trunk along its path. So the number of calls
a route can carry is capped by the trunk with the fewest circuits.

Now picture a disaster, a holiday peak such as Mother's Day or New Year's Eve, or a radio call-in
contest. More people try to call at once than a trunk group has channels. The switch cannot hold a
voice call for ten seconds and play it later. Instead, it **blocks** the extra calls. The caller
hears a **reorder tone** (fast busy, 120 interruptions per minute) or an *"all circuits are busy"*
recording. Callers who already got a circuit keep talking, with no loss of quality.

```show
title: "Call blocking on a full trunk group"
text: See why a circuit-switched network protects active calls by rejecting new ones when every channel is taken.
simplifies: Trunk group shown with 2 channels; real inter-office trunks carry 24 (T1), 30 (E1) or thousands of channels.
stage:
  nodes:
    c1: {at: [40, 40], kind: phone, label: "Caller 1"}
    c2: {at: [40, 120], kind: phone, label: "Caller 2"}
    c3: {at: [40, 200], kind: phone, label: "Caller 3"}
    eo1: {at: [220, 120], kind: exchange, label: "End Office A"}
    eo2: {at: [440, 120], kind: exchange, label: "End Office B"}
  links:
    - c1-eo1
    - c2-eo1
    - c3-eo1
    - eo1-eo2
tables:
  "trunk channels (a 2-channel trunk group)":
    columns: [channel, state, caller]
    rows:
      - [ch 1, busy, Caller 1]
      - [ch 2, busy, Caller 2]
simulate:
  - caption: "Caller 1 and Caller 2 already hold both channels on the trunk between End Office A and End Office B. Their voice quality is unaffected."
    send:
      - {path: [c1, eo1, eo2], label: "ch 1 voice", color: "#2b8a3e"}
      - {path: [c2, eo1, eo2], label: "ch 2 voice", color: "#2b8a3e"}
    ports: {eo1:eo2: {text: "2/2 busy", tone: warn}}
  - caption: "Caller 3 dials a number on End Office B. End Office A checks the trunk, finds 0 free channels and no alternate route, and blocks the call."
    send:
      - {from: c3, to: eo1, label: "call attempt", color: "#1c7ed6"}
      - {from: eo1, to: eo2, label: "request ch", color: "#c92a2a", at: 0.4, drop: "all trunks busy"}
  - caption: "End Office A plays a fast-busy (reorder) tone to Caller 3. Callers 1 and 2 never notice any congestion."
    send:
      - {from: eo1, to: c3, label: "fast busy", color: "#c92a2a", pdu: {proto: Call control, Result: "Blocked", Cause: "No circuit available"}}
    ports: {c3:eo1: {text: "blocked", tone: bad}}
```

How many channels should a trunk group have, so that blocking stays rare without paying for lots
of idle circuits? That question has a formula, and the next Part works through it.

```quiz
question: "During a New Year's Eve spike, a trunk between two central offices is 100% full. What happens to calls that are already connected versus a new caller?"
choices:
  - text: "Active calls stay clear on their reserved circuits; the new caller is blocked with a fast-busy tone or announcement"
    correct: true
    why: "Circuit switching isolates active calls on dedicated channels and sheds excess load by blocking new attempts."
  - text: "All active calls become choppy as the switch shares the trunk equally among everyone"
    why: "Sharing bandwidth and degrading everyone under load is packet-switching behavior, not circuit switching."
  - text: "The new caller's voice is buffered in memory for 30 seconds until a circuit opens"
    why: "Live telephone conversations cannot be buffered for tens of seconds; unavailable circuits cause immediate call blocking."
```

```quiz
question: "Which statement about ITU-T E.164 telephone numbers is correct?"
choices:
  - text: "An E.164 number is at most 15 digits long, starting with a 1-to-3-digit Country Code followed by the National Significant Number"
    correct: true
    why: "ITU-T E.164 sets a 15-digit maximum, not counting prefixes like + or 011, and every number starts with its country code."
  - text: "Every E.164 number worldwide must be exactly 10 digits plus a 1-digit country code"
    why: "That 1+10 format is specific to the North American Numbering Plan (NANP); other countries use 2- or 3-digit country codes and different national lengths."
  - text: "E.164 numbers include the local international exit code such as 011 or 00"
    why: "Exit codes like 011 or 00 are local dialing prefixes, not part of the E.164 number itself."
```

## Sizing a trunk group: the busy hour, the erlang and Erlang B

Engineers size a trunk group for its worst regular hour, not for an average day. The International
Telecommunication Union (ITU) defines the **busy hour** in Recommendation E.600 as the continuous
one-hour period in which the traffic, or the number of call attempts, is greatest.

Traffic is measured in **erlangs**, named after the Danish mathematician A. K. Erlang. E.600 defines the
traffic intensity of a group as the number of its circuits busy at a given moment, so **one erlang**
means one circuit busy all the time. On average, traffic equals the call arrival rate times the
mean **holding time**, the time between seizing a circuit and releasing it. For example, 120 calls
an hour that each last 3 minutes (0.05 hour) offer 120 × 0.05 = 6 erlangs.

<details class="deeper"><summary>Going deeper: A. K. Erlang and the unit of traffic</summary>

The unit of traffic carries a person's name. Agner Krarup Erlang went to work for the
Copenhagen Telephone Company in 1908 and began applying probability theory to telephone traffic. His
1909 paper, "The Theory of Probabilities and Telephone Conversations", showed that telephone calls
arriving at random follow Poisson's law. His 1917 paper gave formulas for call loss and waiting time,
and the British Post Office accepted his loss formula as a basis for calculating circuit facilities.
By 1944 "erlang" was in use in Scandinavia as the name of the unit of telephone traffic
([Plus Magazine, Agner Krarup Erlang](https://plus.maths.org/content/node/2154);
[INFORMS, Erlang](https://www.informs.org/Explore/History-of-O.R.-Excellence/Biographical-Profiles/Erlang-Agner-Krarup)).

</details>

A circuit-switched trunk group works in what E.600 calls the **blocked mode**: a call that finds no
idle circuit is not allowed to wait. The share of calls refused that way is the **call congestion**,
or blocking. The **Erlang B** formula gives it for *A* erlangs offered to *N* circuits:

$$B(A, N) = \frac{A^N / N!}{\sum_{k=0}^{N} A^k / k!}$$

It rests on assumptions worth knowing: calls arrive at random (a Poisson process) from many
independent callers, and a blocked call is cleared and does not come back. With large *N* the
factorials get huge, so programs use the recursive form instead. Start with 1/B(A, 0) = 1, then for
each *j* from 1 to *N*: 1/B(A, *j*) = 1 + (*j*/*A*) × 1/B(A, *j*−1).

ITU-T Recommendation E.520 turns this into a rule. The number of circuits should come from Erlang B
tables, using a blocking probability of **1% in the mean busy hour** for automatic traffic. A
second check covers bad days: the group should be enlarged if needed so that blocking does not
exceed **7%** in the mean busy hour of the five busiest days.

**A worked example from E.520's own table.** Its Table A-1 lists, for a group of **20 circuits**,
an offered traffic of **12.03 erlangs** at 1% loss: 11.91 erlangs carried and 0.12 encountering
congestion. Run the recursion with A = 12.03 and it agrees: B(12.03, 20) ≈ 1.0%. Now use the
same formula to ask what one circuit is worth. Take one circuit away and the same 12.03 erlangs are
blocked about 1.7% of the time; take two away and it is 2.7%; with 16 circuits, 6.1%. The losses
grow fast as the group shrinks, which is why engineers do not trim groups by guesswork.

The same table shows why big groups pay. At its small end, 6 circuits are offered 2.54 erlangs at
3% loss and carry 2.47: about 0.41 erlang per circuit. The 20-circuit group carries 11.91 erlangs,
about 0.60 per circuit, at a third of the blocking. Pooling traffic onto larger groups gives better
service *and* busier circuits. That is the arithmetic behind tandems and high-usage groups.

**What goes wrong.** The formula assumes blocked calls are cleared and do not return. On a disaster
or a holiday, callers who hear fast busy redial at once. The same people now count again in the
offered traffic, so the real load is higher than the first measurement, and a group sized by the
formula blocks more than the formula promised. That is one reason E.520 adds its separate check for
exceptionally busy days.

```show
title: "One trunk group, 12.03 erlangs offered: what each circuit buys"
text: "Step through Erlang B for the busy-hour load from ITU-T E.520's table, as the group grows from 16 to 20 circuits."
simplifies: "One group with random (Poisson) arrivals and blocked calls cleared, as Erlang B assumes; redials and overflow from other groups are left out. The 20-circuit row is E.520 Table A-1; the others are the formula applied to the same load."
scene:
  type: table
  from: "ITU-T E.520 (11/88) Table A-1, Erlang B computed for A = 12.03 erlangs"
tables:
  "Erlang B, A = 12.03 E":
    columns: [circuits, blocked, "carried (E)", "E per circuit"]
    rows:
      - ["16", "6.1%", "11.29", "0.71"]
simulate:
  - caption: "16 circuits: busy-hour traffic of 12.03 erlangs is blocked about 6.1% of the time. Every circuit is very busy, but one call in sixteen hears fast busy."
    mark: {"Erlang B, A = 12.03 E": {"16": {blocked: bad}}}
  - caption: "18 circuits: blocking falls to about 2.7%. Two extra circuits more than halve the lost calls."
    tables: {"Erlang B, A = 12.03 E": {set: [["18", "2.7%", "11.71", "0.65"]]}}
    mark: {"Erlang B, A = 12.03 E": {"18": {blocked: warn}}}
  - caption: "19 circuits: about 1.7%, still above E.520's 1% target for the mean busy hour."
    tables: {"Erlang B, A = 12.03 E": {set: [["19", "1.7%", "11.83", "0.62"]]}}
    mark: {"Erlang B, A = 12.03 E": {"19": {blocked: warn}}}
  - caption: "20 circuits: 1.0%, the E.520 table's own row: 11.91 erlangs carried, 0.12 erlang meeting congestion. What you end with: the target sets the size, and each circuit near the target is worth a lot of blocking."
    tables: {"Erlang B, A = 12.03 E": {set: [["20", "1.0%", "11.91", "0.60"]]}}
    mark: {"Erlang B, A = 12.03 E": {"20": {blocked: ok}}}
```

```quiz
question: "ITU-T E.520 sizes automatic circuit groups for 1% blocking in the mean busy hour. A group of 20 circuits meets that at 12.03 erlangs. What happens to blocking at the same load if two circuits are removed?"
choices:
  - text: "It rises to about 2.7%: Erlang B blocking grows quickly as a group shrinks below its target size"
    correct: true
    why: "E.520 Table A-1 gives 20 circuits at 12.03 erlangs and 1% loss; the Erlang B formula (E.520, Supplement 1) gives about 2.7% for 18 circuits at the same load."
  - text: "It rises to about 1.1%, because blocking grows in proportion to the circuits removed"
    why: "Erlang B is not linear; at 12.03 erlangs, 19 circuits already block about 1.7%."
  - text: "Nothing changes: blocking depends only on the calls' holding time"
    why: "Holding time is part of the offered traffic (arrival rate times mean holding time, ITU-T E.600), but the number of circuits is the other input to Erlang B."
```

## Summary

- A phone call reserves a circuit on every trunk along its path. That gives constant delay, and it wastes the capacity whenever nobody speaks.
- Each line runs on its own copper pair to a Class 5 end office; tandem and toll switches join the offices, so they don't all need trunks to each other.
- High-usage trunk groups carry the bulk of the calls and overflow to the final route, which is engineered for low blocking.
- A phone number is a hierarchical address of at most 15 digits, and each switch reads only the leading digits it needs to choose the next trunk.
- A ported number no longer names its switch, so the network looks up a Location Routing Number first and routes on that.
- When every circuit in a group is busy, new calls are blocked and the calls already connected are not affected.
- Engineers size a group for the busy hour with Erlang B; at 12.03 erlangs, 20 circuits block about 1% of calls and 18 circuits about 2.7%.
- Large groups carry more traffic per circuit at lower blocking, but redialing callers push real load above what the formula assumes.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Circuit switching | reserving a path of fixed size for the whole call | Circuit switching versus packet switching |
| Local loop | the copper pair from a customer to the local switch | The local loop: the last mile to your wall jack |
| Class 5 end office | the local switch where customers' lines end | The switching hierarchy: end offices, tandems and toll switches |
| Tandem switch | a switch that links end offices and has no phones of its own | The switching hierarchy: end offices, tandems and toll switches |
| High-usage trunk group | a direct group between two busy offices, with an alternate route for its overflow | The five classes and the final route |
| Final route | the path of last resort up and down the hierarchy's homing links | The five classes and the final route |
| E.164 | the worldwide numbering plan: a country code, then the national number, at most 15 digits | The numbering plan: E.164, NANP and international routing |
| Location Routing Number (LRN) | a 10-digit number that names the switch now serving a ported number | Number portability: when the number stops naming the switch |
| Call blocking | refusing a new call because no circuit is free | Why a call holds its path — and what happens when trunks fill up |
| Busy hour | the continuous hour with the most traffic or call attempts | Sizing a trunk group: the busy hour, the erlang and Erlang B |
| Erlang | the traffic of one circuit busy all the time | Sizing a trunk group: the busy hour, the erlang and Erlang B |
| Erlang B | the formula for the share of calls blocked, given the offered traffic and the number of circuits | Sizing a trunk group: the busy hour, the erlang and Erlang B |

## Check your understanding

1. Why does circuit switching waste bandwidth during a normal human conversation?

   <details class="deeper"><summary>Answer</summary>

   In a typical two-way conversation, each direction is silent more than half the time (while the
   other person speaks or between words). Because a circuit is reserved end-to-end for the full call,
   that idle capacity cannot be used by any other caller.

   </details>

2. What is the difference between a high-usage direct trunk and a final route through a tandem switch?

   <details class="deeper"><summary>Answer</summary>

   A high-usage direct trunk connects two end offices directly to carry their bulk traffic cheaply
   in one hop. When it fills up, extra calls overflow to the final route through a tandem switch,
   which is engineered with low blocking probability across many offices.

   </details>

3. In the NANP number `+1-212-555-0142`, what does each group of digits identify?

   <details class="deeper"><summary>Answer</summary>

   `1` is the NANP country code; `212` is the Numbering Plan Area (NPA, area code); `555` is the
   Central Office (NXX) code; and `0142` is the subscriber line number.

   </details>

## Where you'll see this

- `pstn-reading-pots-the-analog-line`: the exact electrical signals running across that local loop
  copper pair from wall jack to Class 5 line card.
- `pstn-reading-ss7-signalling-between-switches`: how Class 5, tandem and toll switches coordinate
  circuit setup and number portability lookups.
- **In VoIP:** E.164 numbers (`+12125550142`) live on directly inside SIP Uniform Resource
  Identifiers (URIs) such as `sip:+12125550142@carrier.example` and Enterprise Private Branch
  Exchange (PBX) dial plans, covered in `voip-reading-pbx-trunks-and-numbering` and starting in
  `voip-reading-voice-over-ip-basics`.

## Reference

- [ITU-T Recommendation E.164](https://www.itu.int/rec/T-REC-E.164): The international public telecommunication numbering plan (15-digit maximum, Country Code and National Significant Number structure)
- [NANPA: About the North American Numbering Plan](https://www.nanpa.com/about-us/about-nanpa): NANP `NPA-NXX-XXXX` 10-digit format and Country Code `1`
- [RFC 3966](https://www.rfc-editor.org/rfc/rfc3966.html): The `tel` URI for Telephone Numbers (global E.164 representation in IP telephony)
- [Ofcom: telephone numbers for TV, radio and film (the 020 7946 0xxx range)](https://www.ofcom.org.uk/phones-and-broadband/phone-numbers/numbers-for-drama)
- [Erlang (unit) and the Erlang B formula](https://en.wikipedia.org/wiki/Erlang_(unit)): the formula, its assumptions (Poisson arrivals, blocked calls cleared and not returning) and the recursive form (Sizing a trunk group)
- [Precise Tone Plan](https://en.wikipedia.org/wiki/Precise_Tone_Plan): North American reorder (fast busy) at 120 interruptions per minute
- [North American Numbering Plan: the 555-01XX fictional range](https://en.wikipedia.org/wiki/555_(telephone_number))
- [Class 5 telephone switch](https://en.wikipedia.org/wiki/Class_5_telephone_switch): an end office serves from several hundred to 100,000 subscribers
- O. Myers, ["Problems in nationwide dialing"](https://www.worldradiohistory.com/Archive-Bell-Laboratories-Record/50s/Bell-Laboratories-Record-1951-05.pdf), Bell Laboratories Record, May 1951: trunk-group codes (Cleveland to New Castle, 21530217), up to seven switches, alternate routing, 88 numbering-plan areas and ten-digit addresses (Why a phone number became an address)
- NANPA, ["About the NANP"](https://nanpa.com/about), North American Numbering Plan Administrator: AT&T developed the plan in 1947, implementation began in 1951 (Why a phone number became an address)
- M. Nesenbergs and P. M. McManamon, ["An Introduction to the Technology of Intra- and Interexchange Area Telephone Networks"](https://its.ntia.gov/publications/download/83-118_ocr.pdf), NTIA Report 83-118, March 1983: Table 3 class counts, the final route 5-4X-4-3-2-1-1-2-3-4-4X-5 (12 switches, 11 trunk groups), HU groups engineered for nearly full busy-hour occupancy, the one-level limit (The five classes and the final route)
- D. V. Glen, ["Networks, Signaling, and Switching for Post-Divestiture and the ISDN"](https://its.ntia.gov/publications/download/86-191_ocr.pdf), NTIA Report 86-191, February 1986: five classes by switching function, 600 million calls a day in 1980, routing at the lowest level, alternate routing, DNHR from August 1984 on 92 4ESS switches with patterns changed up to 10 times a day (The five classes and the final route; Introduction)
- [ITU-T E.600 (03/93)](https://www.itu.int/rec/T-REC-E.600-199303-I): definitions of traffic intensity, the erlang, holding time, blocked mode, call congestion and the busy hour (Sizing a trunk group)
- [Agner Krarup Erlang](https://plus.maths.org/content/node/2154), Plus Magazine: Copenhagen Telephone Company from 1908, the 1909 paper and Poisson's law, the 1917 loss and waiting formulas, the British Post Office's use of the loss formula, the unit in Scandinavian use by 1944 (Sizing a trunk group: the busy hour, the erlang and Erlang B)
- [Agner Krarup Erlang](https://www.informs.org/Explore/History-of-O.R.-Excellence/Biographical-Profiles/Erlang-Agner-Krarup), INFORMS biographical profile: 1908, the 1909 paper and the 1917 formula (Sizing a trunk group: the busy hour, the erlang and Erlang B)
- [ITU-T E.520 (11/88)](https://www.itu.int/rec/T-REC-E.520-198811-I): circuits from Erlang B tables, 1% loss in the mean busy hour, 7% on the five busiest days, Table A-1 (20 circuits, 12.03 erlangs offered, 11.91 carried; 6 circuits, 2.54 offered, 2.47 carried) (Sizing a trunk group)
- [47 U.S.C. § 153: number portability defined](https://www.law.cornell.edu/uscode/text/47/153); [47 CFR § 52.21(e): the database method](https://www.law.cornell.edu/cfr/text/47/52.21); [47 CFR § 52.26: queries by the N-1 carrier, blocking unqueried calls](https://www.law.cornell.edu/cfr/text/47/52.26) (Number portability)
- [Local number portability](https://en.wikipedia.org/wiki/Local_number_portability): the 10-digit LRN, the NPAC run by iconectiv, local databases updated by an LSMS, portable NPA-NXX query through the STP (Number portability)
- [RFC 4694](https://www.rfc-editor.org/rfc/rfc4694.html): number portability parameters for the tel URI: ANSI ISUP routing number in the Called Party Number, ported number in the GAP, donor carrier, `rn` and `npdi`, the example `tel:+1-202-533-1234;npdi;rn=+1-202-544-0000` (Number portability)
