# How the phone network works: circuits, hierarchy and numbering

When you load a web page, your data is chopped into packets. Those packets share cables with
thousands of other users. A traditional phone call on the **Public Switched Telephone Network
(PSTN)** does the opposite. The network carves out a private lane, end to end, just for your voice.
It holds that lane open until someone hangs up.

This lesson covers three things:

- why the phone network was built around dedicated circuits;
- how subscriber wires climb a hierarchy of switches to reach anywhere on Earth;
- how phone numbers work as routing addresses for that hierarchy.

## Concepts for this lesson

These are the terms the lesson uses. Each section below explains them in more depth.

- **Circuit switching:** the network reserves a path of fixed size between the two phones for the
  whole call. The path stays reserved even when nobody is speaking.
- **Packet switching:** data is split into packets. Packets share links with other traffic, and no
  path is reserved in advance.
- **Local loop:** the pair of copper wires (or other access line) from a home or business phone to
  the phone company's local building.
- **Central Office (CO), or Class 5 end office:** that local building and its switch. Local loops
  end here, dial tone comes from here, and local calls are switched here.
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

1. It joins dozens of neighbours' pairs in a street-side pedestal or cabinet.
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
  - caption: "The Class 5 switch detects the loop current and sends dial tone back down the same pair, signalling that it is ready for digits."
    send:
      - {path: [c5, mdf, cab, phone], label: "dial tone", color: "#2b8a3e"}
    ports: {phone:cab: {text: "dial tone", tone: ok}}
```

Every home needs its own copper pair back to the CO. So the local loop has always been the most
expensive part of the phone network to build and maintain.

## The switching hierarchy: end offices, tandems and toll switches

A single Class 5 end office serves a neighbourhood or small town, typically thousands to tens of
thousands of lines. If Alice calls her neighbour Bob on the same Class 5 switch, the call never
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
  offices plug into it, never subscriber phones. It is often called Class 4, after the toll centres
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
    why: "Class 5 switches routinely have direct high-usage trunks to busy neighbours; tandems handle smaller routes and overflow."
  - text: "Tandem switches are required to supply -48 V battery power to subscriber phones"
    why: "Battery power and dial tone come from the Class 5 end office where the local loop terminates, never from a tandem."
```

## The numbering plan: E.164, NANP and international routing

A phone number is not a random ID. It is a **hierarchical routing address**. Each switch along
the path only needs to read the leading digits to pick the next trunk.

The global standard is **ITU-T Recommendation E.164**. An E.164 number has **at most 15 digits**.
That count leaves out the `+` sign and the local prefix you dial to call abroad, such as `011` in
North America or `00` in most of Europe. The number has two main parts:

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
| NXX (Central Office code) | `555` | Specific Class 5 exchange (or rate centre block) |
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
simplifies: Number portability database lookups (covered in the SS7 lesson) are omitted; trunk prefix 011 is stripped at the originating office.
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
    why: "Switches analyse numbers from most general (left) to most specific (right), just like IP prefix routing."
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

How many channels should a trunk group have? Telephone engineers answer with **Erlang** traffic
engineering, named after the Danish mathematician A. K. Erlang. They pick a target, for example
"block at most 1% of calls in the busiest hour of the day". Then they buy just enough channels to
meet it, without paying for lots of idle capacity.

```quiz
question: "During a New Year's Eve spike, a trunk between two central offices is 100% full. What happens to calls that are already connected versus a new caller?"
choices:
  - text: "Active calls stay clear on their reserved circuits; the new caller is blocked with a fast-busy tone or announcement"
    correct: true
    why: "Circuit switching isolates active calls on dedicated channels and sheds excess load by blocking new attempts."
  - text: "All active calls become choppy as the switch shares the trunk equally among everyone"
    why: "Sharing bandwidth and degrading everyone under load is packet-switching behaviour, not circuit switching."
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
    why: "Exit codes like 011 or 00 are local dialling prefixes, not part of the E.164 number itself."
```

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
- [RFC 3966](https://www.rfc-editor.org/rfc/rfc3966): The `tel` URI for Telephone Numbers (global E.164 representation in IP telephony)
- [Ofcom: telephone numbers for TV, radio and film (the 020 7946 0xxx range)](https://www.ofcom.org.uk/phones-and-broadband/phone-numbers/numbers-for-drama)
- [Erlang (unit) and the Erlang B formula](https://en.wikipedia.org/wiki/Erlang_(unit)): trunk sizing for a target blocking probability
- [Precise Tone Plan](https://en.wikipedia.org/wiki/Precise_Tone_Plan): North American reorder (fast busy) at 120 interruptions per minute
- [North American Numbering Plan: the 555-01XX fictional range](https://en.wikipedia.org/wiki/555_(telephone_number))
- [Bell System switching hierarchy: classes 1 to 5](https://en.wikipedia.org/wiki/Class_5_telephone_switch)
