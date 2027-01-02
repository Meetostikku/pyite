# Reading a syslog message: RFC 5424, RFC 3164 and the transports

## Introduction

**What a syslog message is.** A syslog message is one line of text with a little structure at the front. The structure says how bad it is, when it happened, who sent it and which program wrote it. Everything after that is free text that a person wrote for another person. A collector that knows the structure can sort and filter millions of lines a day; one that has to guess gets the time wrong, or the host, or both.

**Where syslog came from.** The `syslog-primer` lesson tells syslog's story: Eric Allman wrote it as a side project of sendmail, the mail program he wrote for people at the University of California, Berkeley, and for years it was only working programs. Request for Comments (RFC) 5424 notes that the syslog format of Berkeley's Unix, the Berkeley Software Distribution (BSD), "has never been formally standardized" ([RFC 5424 Appendix A.1](https://www.rfc-editor.org/rfc/rfc5424.html#appendix-A.1)). This lesson picks up the story where the formats were written down.

**Two formats.** There are two formats in use, and they look so different because only the newer one was designed as a standard. The older one is the format of BSD. **RFC 3164** wrote it down in 2001, after the fact, as "the observed behavior of the syslog protocol" ([RFC 3164](https://www.rfc-editor.org/rfc/rfc3164.html)). It runs over User Datagram Protocol (UDP) port 514, and its time has no year and no time zone, and it has no fixed field for the program.

**RFC 5424** obsoleted RFC 3164 in 2009. It describes a **layered architecture** (RFC 5424 §1) whose goal is to separate message content from message transport; the RFC says that without it each extension standard would need to define its own syslog packet format and transport mechanism ([RFC 5424 §1](https://www.rfc-editor.org/rfc/rfc5424.html#section-1)).

Every header field has a fixed slot, the time carries a year and a time zone offset, and structured data gives machines named values to read without scraping the text. Many devices still emit RFC 3164, so in this module's lab the routers send the old format and the relay rewrites it into the new one, which is how many networks run.

**Who wrote them down.** RFC 3164, by Chris Lonvick of Cisco Systems, was published in August 2001 as an informational record of what implementations were already doing ([RFC 3164](https://www.rfc-editor.org/rfc/rfc3164.html)). RFC 5424, by Rainer Gerhards of the company Adiscon, obsoleted it in March 2009 ([RFC 5424](https://www.rfc-editor.org/rfc/rfc5424.html)).

**Then the message has to travel.** Over **UDP** it's one datagram, fast and lossy. Over **Transmission Control Protocol (TCP)** it arrives or the sender knows it didn't, but the receiver has to find where one message ends and the next begins. Over **Transport Layer Security (TLS)** it's encrypted and the two ends know who they're talking to.

**When the transports were written down.** The document that defines UDP transport for the newer format came in March 2009, from Anton Okmianski of Cisco Systems ([RFC 5426](https://www.rfc-editor.org/rfc/rfc5426.html)). RFC 5425, for TLS, was published in the same month with editors from Huawei Technologies and Cisco Systems ([RFC 5425](https://www.rfc-editor.org/rfc/rfc5425.html)). Gerhards and Lonvick, the authors of RFC 5424 and RFC 3164, wrote RFC 6587 together in April 2012, to describe a TCP transport that had been in use for many years and had "evolved without being standardized" ([RFC 6587](https://www.rfc-editor.org/rfc/rfc6587.html)).

**Where this lesson fits.** This is the second lesson of the module *Logs from a network*, after `syslog-primer`, and it has nothing to run: every message in it was captured from the lab's own containers. The labs of the `syslog-pipeline` series, starting with `syslog-pipeline-collect`, then send these formats over each transport.

## Before you start

- `syslog-primer`: who sends logs in a network, relays and collectors, and what a log is worth.
- `logs-journal-syslog`: rsyslog on a host, a rule that forwards, and `logger`.
- `services-logging-snmp`: a router's first syslog message, and its priority value (PRI).
- The two ways a network carries data: single packets (datagrams) with no answer, and a connection that delivers a stream of bytes in order. The transports section builds on both.

## The big picture

The diagram shows where each format and transport in this lesson sits on a line's way to the store.

```mermaid
flowchart LR
  S["sender<br/>RFC 3164 or RFC 5424"] -->|"UDP 514<br/>one message per datagram"| R["relay"]
  S -->|"TCP<br/>octet counting or newline"| R
  R -->|"TLS 6514<br/>encrypted, authenticated"| C["collector"]
  C --> L["log store<br/>parses the fields"]
```

Why care about a format at all? Because every tool after the relay reads fields by position. In this module's lab, Grafana Alloy, the program on `logs` that labels each line for the store, turns the RFC 5424 HOSTNAME, APP-NAME and the two halves of PRI (all explained below) into the labels `host`, `app`, `severity` and `facility`. If a field is in the wrong place, the label is wrong, and every query that picks streams by that label misses the line. A format mistake doesn't make a line disappear: it files it under the wrong name, which is harder to notice.

```show
title: One message, rewritten on its way to the store
text: "Step through what happens to one of r1's messages in syslog-pipeline: the format it leaves in, what the relay fills in, and how it travels on."
simplifies: "One message from r1; the relay's year and zone come from its own clock, which is UTC in the lab."
stage:
  nodes:
    r1: {at: [110, 160], label: r1}
    relay: {at: [340, 160], kind: server, label: relay}
    logs: {at: [570, 160], kind: server, label: logs}
  links: [r1-relay, relay-logs]
tables:
  "the message":
    columns: [field, value]
    rows:
      - [format, "RFC 3164"]
      - [year, missing]
      - [zone, missing]
      - [host, missing]
      - [framing, "one datagram"]
simulate:
  - caption: "BusyBox syslogd on r1 sends RFC 3164 over UDP 514: PRI, a time with no year or zone, the program, the text. No host name at all."
    send:
      - {path: [r1, relay], label: "RFC 3164, UDP 514", color: "#e8590c"}
  - caption: "The relay names the sender from the packet's source address, and writes the time in RFC 3339 form, with a year and an offset it supplies itself."
    tables: {"the message": {set: [[format, "RFC 5424"], [year, "added"], [zone, "added"], [host, r1]]}}
  - caption: "It forwards the new message to logs: one datagram over UDP, or with its length in front on TCP, or inside TLS on 6514."
    send:
      - {path: [relay, logs], label: "RFC 5424", color: "#1c7ed6"}
    tables: {"the message": {set: [[framing, "UDP, TCP or TLS"]]}}
  - caption: "On logs, every field is where RFC 5424 says. Alloy reads host, app, severity and facility by position and makes them labels."
    tables: {"the message": {set: [[framing, "octet counting to Alloy"]]}}
```

```quiz
question: "Why does this module's lab rewrite RFC 3164 into RFC 5424 at the relay, rather than at the collector?"
choices:
  - text: "The relay still sees each router's own source address; at the collector every message comes from the relay"
    correct: true
    why: "BusyBox sends no host name, so the sender must be named from the packet. Only the first hop has the router's address; after the relay, logs sees 192.168.20.1 for everything."
  - text: "The collector can't parse RFC 3164"
    why: "rsyslog on logs parses both formats. The problem is information the old message doesn't carry, not parsing."
  - text: "RFC 5424 is required for UDP"
    why: "Either format can travel over UDP. The transport and the format are separate choices."
```

### Concepts for this lesson

- **PRI.** The number in angle brackets at the start, such as `<189>`: the facility times 8, plus the severity.
- **Facility.** Which part of the system the message is about: `kern`, `auth`, `daemon`, or one of eight `local0`–`local7` left for local use.
- **Severity.** How bad it is, from 0 (Emergency) to 7 (Debug). A lower number is worse.
- **Header.** The fixed fields after the PRI: in RFC 5424, version, time, host, app, process and message ID.
- **Structured data.** Named values in square brackets, `[id name="value"]`, that a program can read without parsing the text.
- **NILVALUE.** A single `-`, RFC 5424's way of saying "this field has no value".
- **Framing.** On a stream such as TCP, how the receiver finds where one message ends.

## PRI: facility and severity in one number

Every syslog message, in either format, starts with `<`, a number, and `>`. One number carries both values: three bits hold the eight severities (0 to 7), and multiplying the facility by 8 shifts it above those three bits. The formula is **PRI = facility × 8 + severity**. RFC 5424 lists 24 facilities (0 to 23) and 8 severities (0 to 7), so PRI runs from 0 to 191 ([RFC 5424 §6.2.1](https://www.rfc-editor.org/rfc/rfc5424.html#section-6.2.1)).

The PRI is also the common ground. While RFC 5424 was being written, research into real implementations found "very little in common" between them. The one thing they all agreed on was that a message starts with the PRI in angle brackets. The new format kept it unchanged, so that an old syslog program can still sort new messages into the right places ([RFC 5424 Appendix A.1](https://www.rfc-editor.org/rfc/rfc5424.html#appendix-A.1)).

Understanding the severity scale matters whenever you write a filter or an alert threshold: lower numbers are always more severe, so "Warning and above" means severities 0 through 4, not 4 through 7. Getting that direction backward silently drops the emergencies you cared about most.

| Severity | Name | Meaning (RFC 5424 §6.2.1) |
|---|---|---|
| 0 | Emergency | system is unusable |
| 1 | Alert | action must be taken immediately |
| 2 | Critical | critical conditions |
| 3 | Error | error conditions |
| 4 | Warning | warning conditions |
| 5 | Notice | normal but significant condition |
| 6 | Informational | informational messages |
| 7 | Debug | debug-level messages |

Facilities 16 to 23 are `local0` to `local7`, left for each site to use as it likes. Network devices often send on one of them: the subsystems of Nokia's SR Linux log to `local6` by default, and the daemons of FRRouting (FRR) to `daemon` (facility 3) unless you set `log facility`. To decode a PRI, divide by 8: the whole part is the facility and the remainder is the severity.

```show
title: Decoding three PRI values
text: "Three PRI values seen in this module's labs, split into facility and severity."
simplifies: "Only the facilities these messages use are listed."
scene:
  type: table
  from: "syslog-pipeline labs; facility and severity numbers from RFC 5424 §6.2.1"
tables:
  "PRI = facility × 8 + severity":
    columns: [PRI, "÷ 8", facility, severity]
    rows:
      - ["<189>", "23 r 5", "23 local7", "5 Notice"]
      - ["<180>", "22 r 4", "22 local6", "4 Warning"]
      - ["<29>", "3 r 5", "3 daemon", "5 Notice"]
simulate:
  - caption: "189 ÷ 8 is 23 with 5 left over: facility 23 (local7), severity 5 (Notice). This is a BGP session going down, sent with logger -p local7.notice."
    mark: {"PRI = facility × 8 + severity": {"<189>": ok}}
  - caption: "180 is 22 × 8 + 4: local6, Warning. local6 is the facility SR Linux uses for its subsystems unless you change it."
    mark: {"PRI = facility × 8 + severity": {"<180>": info}}
  - caption: "29 is 3 × 8 + 5: daemon, Notice. That's FRR's default facility, so an FRR notice arrives as <29> unless log facility says otherwise."
    mark: {"PRI = facility × 8 + severity": {"<29>": info}}
  - caption: "A filter on severity is a filter on the remainder: severity 5 or worse means a remainder of 0 to 5, whatever the facility."
    mark: {"PRI = facility × 8 + severity": {"<189>": {severity: ok}, "<180>": {severity: ok}, "<29>": {severity: ok}}}
```

Severity is set by the program that writes the message, not by you, and programs disagree about what's worth a Warning. Read a few days of a device's messages before you decide which severities to keep and which to alert on.

Facility is weaker still. It was meant to say which part of a system wrote the message, but on a router most messages come from one or two daemons, and the facility is whatever the device is set to. Its real use today is routing: a relay or collector sends one facility to one file or destination, and another elsewhere. In this module's lab, FRR's routers are set to `local7` and SR Linux uses its default `local6`, so the two vendors' messages can be told apart by facility alone.

```quiz
question: "srl1 sends one message as `<180>` and r1 one as `<188>`. What do the two messages share?"
choices:
  - text: "The severity: both are 4, Warning, from different facilities"
    correct: true
    why: "180 = 22 × 8 + 4 (local6) and 188 = 23 × 8 + 4 (local7). The remainder after dividing by 8 is the severity."
  - text: "The facility, because they are only 8 apart"
    why: "8 apart is one facility apart: the facility is the whole part of PRI ÷ 8, and 22 and 23 differ."
  - text: "Nothing: PRI values only mean something per vendor"
    why: "PRI is defined by RFC 5424 for every sender: facility × 8 + severity, whoever sends it."
```

```quiz
question: "You want every message of severity Error or worse from SR Linux's default facility, `local6`. Which PRI values match?"
choices:
  - text: "176 to 179"
    correct: true
    why: "local6 is facility 22, and 22 × 8 = 176. Severities 0 (Emergency) to 3 (Error) add 0 to 3: 176 to 179."
  - text: "179 to 183"
    why: "That's severity 3 and the severities above it, which are less severe. Lower severity numbers are worse."
  - text: "Any PRI ending in 0 to 3"
    why: "PRI is a sum, not two digits side by side. The severity is the remainder after dividing by 8."
```

## RFC 5424, field by field

Here is a message the relay in this module's lab sent, captured on the wire. Unlike RFC 3164, RFC 5424 gives every header field a fixed position separated by a single space (except between PRI and VERSION, which sit side by side) and uses a single `-` whenever a field has no value, so later fields stay in their slots:

```text
<189>1 2026-12-23T23:09:36.798037+00:00 relay bgpd - ADJCHANGE [timeQuality tzKnown="1" isSynced="0"][bgp@32473 peer="10.0.12.2"] neighbor 10.0.12.2 Down
```

- **PRI and VERSION.** `<189>` then `1`. The version is the format's version: RFC 5424 is version 1, and an RFC 3164 message has no version at all, which is one way a collector tells them apart.
- **TIMESTAMP.** `2026-12-23T23:09:36.798037+00:00`: the date with its year, the time to the microsecond (RFC 5424 allows up to six digits after the second) and the **offset from Coordinated Universal Time (UTC)**, here `+00:00`. A collector in another time zone knows exactly when this happened.
- **HOSTNAME.** `relay`: the machine that wrote the message, up to 255 characters. RFC 5424 prefers a fully qualified domain name, then a static IP address, then a plain host name ([RFC 5424 §6.2.4](https://www.rfc-editor.org/rfc/rfc5424.html#section-6.2.4)).
- **APP-NAME.** `bgpd`: the program, up to 48 characters.
- **PROCID.** `-`: the process ID, left out here. Up to 128 characters; often the number the operating system gave the running program, so you can tell two runs of the same program apart.
- **MSGID.** `ADJCHANGE`: the kind of message, up to 32 characters. Two messages with the same MSGID are the same kind of event, which makes them easy to count.
- **STRUCTURED-DATA.** Zero or more elements in square brackets, or `-` if there are none. Each has an ID and named parameters.
- **MSG.** Everything after that: `neighbor 10.0.12.2 Down`, free text for a person.

<details class="deeper"><summary>Going deeper: why a log timestamp needs its offset</summary>

**A time without a zone is a guess.** RFC 3339, the date format RFC 5424 builds on, defines the **offset** as local time minus UTC: `18:50:00-04:00` is the same moment as `22:50:00Z` (§4.2). It is blunt about times with no offset: interpreting one "will fail in approximately 23/24 of the globe" (§4.4), and it calls the problems "unacceptable for the Internet" ([RFC 3339 §4.4](https://www.rfc-editor.org/rfc/rfc3339.html#section-4.4)).

**Offsets are not zones.** An offset says how far from UTC the clock was when it wrote this line, not which zone the device is in. A device that changes its clock for daylight saving time changes its offset; local rules for that "can change based on local law at unpredictable times" (RFC 3339 §4.1). Each line carries the offset that was true for it, so lines from both sides of a change still sort correctly.

**The rules RFC 5424 adds** (§6.2.3). The `T` and `Z` must be upper case; at most six digits after the second; leap seconds must not be used; and a sender with no clock at all must send `-` rather than invent a time. RFC 3339 also has a way to say "I know UTC but not my local offset", `-00:00` (§4.3), different from `Z` or `+00:00`, which say UTC is the reference.

**Which time the store keeps.** In this module's lab, Alloy's syslog listener is set with `use_incoming_timestamp = true`, so Loki stores the time in the message, not the time it arrived. That's what lets a queued backlog land in the right place. It also means a wrong sender clock lands lines in the wrong place, and nothing downstream corrects it.

</details>

<details class="deeper"><summary>Going deeper: RFC 5424 security considerations (UTF-8, control characters and integrity)</summary>

**Unicode and shortest-form UTF-8** (RFC 5424 §8.1). RFC 5424 uses UTF-8 for the PARAM-VALUE and MSG fields, and says Unicode brings security issues (described in Unicode Technical Report 36). It guards against the technical issues by requiring "shortest form" encoding, and it allows Unicode only where local script is expected and needed; visual spoofing through look-alike characters still remains.

**Control characters** (RFC 5424 §8.2). The MSG and PARAM-VALUE fields may contain control characters, including NUL. The RFC notes that C and C++ treat NUL as a string terminator, so an attacker may include NUL characters to hide information after them; backspace characters can render parts of a message unreadable; and invalid UTF-8 sequences can be used to inject ASCII control characters. The specification permits a syslog application to reformat control characters it receives.

**Format is not security.** RFC 5424 §8.8 says the syslog protocol has no mechanism for confidentiality in transit and advises operators to use a secure transport mapping, and §8.7 notes that an attacker positioned between sender and receiver may modify messages. TLS (RFC 5425 §3) counters disclosure, modification and masquerade hop by hop; RFC 5425 points to signed syslog (RFC 5848) for authenticating where a message came from.

</details>

```show
title: One RFC 5424 message, field by field
text: "The relay's message from the lab, cut at its spaces into the fields RFC 5424 defines."
simplifies: "The two structured data elements are shown in one cell."
scene:
  type: table
  from: "syslog-pipeline trial, logger --rfc5424 on relay, tcpdump on logs, util-linux logger"
tables:
  "RFC 5424 message":
    columns: [field, value, "may be -"]
    rows:
      - [PRI, "<189>", "no"]
      - [VERSION, "1", "no"]
      - [TIMESTAMP, "2026-12-23T23:09:36.798037+00:00", "yes"]
      - [HOSTNAME, relay, "yes"]
      - [APP-NAME, bgpd, "yes"]
      - [PROCID, "-", "yes"]
      - [MSGID, ADJCHANGE, "yes"]
      - [STRUCTURED-DATA, "[timeQuality …][bgp@32473 …]", "yes"]
      - [MSG, "neighbor 10.0.12.2 Down", "may be absent"]
simulate:
  - caption: "PRI and VERSION are the only fields that must have a value. Everything else may be a single dash."
    mark: {"RFC 5424 message": {PRI: ok, VERSION: ok}}
  - caption: "The timestamp has a year, microseconds and an offset from UTC. Nothing about when this happened is left to guess."
    mark: {"RFC 5424 message": {TIMESTAMP: ok}}
  - caption: "Host, app, process and message ID each have their own place, so a collector reads them by position instead of guessing."
    mark: {"RFC 5424 message": {HOSTNAME: info, APP-NAME: info, MSGID: info}}
  - caption: "PROCID is a dash: logger didn't send its process ID. A dash is an answer, not a parse error."
    mark: {"RFC 5424 message": {PROCID: muted}}
  - caption: "Structured data carries named values, here which peer went down, so nothing has to cut it out of the text."
    mark: {"RFC 5424 message": {STRUCTURED-DATA: ok}}
```

```quiz
question: "logs receives two messages: one stamped `2026-12-23T23:09:36.798037+00:00`, the other `2026-12-23T18:09:36-05:00`. Which happened first?"
choices:
  - text: "The second, by 0.798 seconds: 18:09:36 at −05:00 is 23:09:36 UTC"
    correct: true
    why: "Subtracting the offset gives UTC: 18:09:36 + 5 hours = 23:09:36.000. The first is 23:09:36.798, a little later."
  - text: "The first, by five hours"
    why: "That reads the clock faces and ignores the offsets. With offsets, the two are less than a second apart."
  - text: "Can't tell: they come from different time zones"
    why: "That's the point of the offset: any receiver can convert both to UTC and compare them."
```

```quiz
question: "A message reads `<189>1 2026-12-23T23:12:50.721976+00:00 relay bgpd - - -  neighbor 10.0.12.2 Down`. What do the three dashes say?"
choices:
  - text: "No process ID, no message ID and no structured data: each field is present and empty"
    correct: true
    why: "RFC 5424 keeps every field in its place and writes NILVALUE, a single `-`, for one with no value. A parser still reads the fields by position."
  - text: "The message is damaged and the collector should drop it"
    why: "Only PRI and VERSION must have a value. Dashes are valid answers."
  - text: "The sender didn't know its host name"
    why: "The host name is `relay`, the field before `bgpd`. The dashes come after the app name."
```

### Structured data

Free-text log messages were written for humans, not programs. A regular expression that scrapes the peer address out of a Border Gateway Protocol (BGP) message matches only the wording it was written for, so if a software upgrade rewords the message, it stops matching. Structured data solves that problem by giving machines named key-value pairs right before the free text, so tools read a parameter by name while humans still read the sentence.

An element looks like `[id name="value" name="value"]`. Inside the quotes, `"`, `\` and `]` must be escaped with a backslash. RFC 5424 §6.3.2 has two formats for element IDs:

- **Registered** IDs have no `@`. RFC 5424 registers three with the Internet Assigned Numbers Authority (IANA): `timeQuality` (does the sender know its time zone, `tzKnown`, and is its clock synchronized, `isSynced`), `origin` (the sender's IP address, software and version) and `meta` (a sequence number and the sender's uptime).
- **Private** IDs are a name, `@`, and the organization's IANA private enterprise number: `bgp@32473`. 32473 is the number reserved for examples in documentation ([RFC 5612](https://www.rfc-editor.org/rfc/rfc5612.html)), so it's the right one for a lab.

In the message above, logger added `timeQuality` on its own and said `isSynced="0"`: the container's clock comes from the PYITE virtual machine, and logger had no way to know whether that clock is synchronized. A collector can use this to flag messages whose time it shouldn't trust.

Structured data is what turns "find the peer's address somewhere in the text" into "read the parameter `peer`". Few network devices fill it in; when you control the sender, it's worth using.

Structured data also reaches the store as fields. Grafana Alloy's syslog listener, for example, can turn the parameters into fields whose names start with `__syslog_message_sd_`, if `label_structured_data` is set ([`loki.source.syslog`](https://grafana.com/docs/alloy/latest/reference/components/loki/loki.source.syslog/)). Whether to keep them as labels is the same decision as in `syslog-primer`: a peer address has too many values for one.

<details class="deeper"><summary>Going deeper: escaping and naming in structured data</summary>

**Names** (RFC 5424 §6.3.2). An element's ID and a parameter name are 1 to 32 printable US-ASCII characters, with four left out: `=`, space, `]` and `"`. Those four are what a parser uses to find where a name ends, so a name can never contain them. The same ID must not appear twice in one message: one `[bgp@32473 …]`, with as many parameters inside as needed.

**Values** (§6.3.3). A value is UTF-8 inside double quotes, and three characters must be escaped with a backslash: `"` as `\"`, `\` as `\\`, and `]` as `\]`. Without the escapes a parser would end the value at the quote, or the element at the bracket. A backslash before any other character isn't an escape and stays a plain backslash. For example, a value holding the text `a "quoted" [word]` is written `"a \"quoted\" [word\]"`: the opening `[` needs no escape, only the `]`.

**Malformed is forwarded as it is.** A relay that receives structured data it can't parse must forward it unaltered (§6.3). More broadly, a transport must not deliberately alter a message (§5). This module's relay rewrites RFC 3164 into RFC 5424, which is a choice to act as a new sender of each message; it forwards no structured data of its own (`- - -`).

**Names are forever** (§6.3.4). Once an ID and its parameters are defined, their meaning must not change. A new meaning gets a new name. Under a private enterprise number you control your own names, which is why a site's `@` IDs are the place for its own fields.

</details>

<details class="deeper"><summary>Going deeper: what syslog's inventor would change</summary>

Structured data exists because free text is hard for a program to read, and syslog's own inventor came to the same view. Looking back, Allman wrote that he would change one thing: he would have made the logged text easier for a machine to parse, because he had "failed to predict the existence of log monitoring" ([Allman, "Sendmail"](https://aosabook.org/en/v1/sendmail.html)).

</details>

```quiz
question: "The sample message carries `[timeQuality tzKnown=\"1\" isSynced=\"0\"]`. What should a collector make of it?"
choices:
  - text: "The time's zone is right, but the sender doesn't claim its clock is synchronized: order it, but don't trust it to the second against other devices"
    correct: true
    why: "tzKnown=1 says the offset is known. isSynced=0 says the sender can't vouch for its clock being synchronized to a reliable source (RFC 5424 §7.1)."
  - text: "The message must be dropped: its time is unknown"
    why: "The time is there, with its offset. The flag is a warning about accuracy, not an absence."
  - text: "The relay should correct the time to its own"
    why: "A relay mustn't alter a message, and it has no way to know the right time of the event."
```

```quiz
question: "Why does the sample put the BGP peer in `[bgp@32473 peer=\"10.0.12.2\"]` as well as in the text?"
choices:
  - text: "A program reads it by name, without a parser that depends on how this vendor words its text"
    correct: true
    why: "The text is for people and changes between versions and vendors. A named parameter is found the same way in every message."
  - text: "Structured data is indexed by every log store, the text isn't"
    why: "Stores decide that for themselves. Loki indexes neither unless you make a label; the point is that the field has a name."
  - text: "RFC 5424 requires the peer address in structured data"
    why: "RFC 5424 defines no BGP fields. bgp@32473 is a private ID, made up under the documentation number."
```

## RFC 3164: the older format, and what a collector guesses

RFC 3164 is "informational": it describes how BSD syslog worked in 2001, rather than setting a standard. Here are two messages in that format from this module's lab, both about the same event, from two different senders:

```text
<189>Dec 23 23:09:36 relay bgpd: neighbor 10.0.12.2 Down
<189>Dec 23 23:09:35 bgpd: [PXHB2-1YCCB] ADJCHANGE: neighbor 10.0.12.2(r2) in vrf default Down BGP Notification send
```

The first came from util-linux `logger --rfc3164` on `relay`. The second came from an FRR router's own syslog daemon, the small one built into BusyBox (one program that stands in for many small Unix tools), forwarding to a remote host. Look at what's missing:

- **No year.** `Dec 23` could be any year. A collector assumes the current one, which goes wrong for a message delayed across New Year, or a file replayed later.
- **No time zone.** `23:09:35` is the sender's local time, whatever its zone is. A router set to Pacific time and a collector in UTC disagree by eight hours, and nothing in the message says so.
- **Only whole seconds.** Two messages in the same second can't be put in order.
- **No host, in the BusyBox one.** RFC 3164 has a HOSTNAME field, and the first message has it (`relay`). The second has none: the BusyBox daemon doesn't write it when it forwards. The relay has to take the sender from the packet's source address instead, and a relay that doesn't will label the message with the wrong host, or none.
- **The program is a guess.** The TAG, `bgpd:`, is just the text before the first colon or bracket. A message whose text starts with a colon breaks it.

```show
title: The same event in both formats
text: "Two messages about one BGP session going down, captured in this module's trial: what each says, and what a collector has to fill in."
simplifies: "The BusyBox message is cut to its first words; the full line is above."
scene:
  type: table
  from: "syslog-pipeline trial: BusyBox syslogd -R on r1, logger --rfc5424 on relay, tcpdump"
tables:
  "what the message says":
    columns: [field, RFC 5424, RFC 3164 (BusyBox)]
    rows:
      - [year, "2026", "missing"]
      - [time zone, "+00:00", "missing"]
      - [fraction of a second, ".798037", "missing"]
      - [host, relay, "missing"]
      - [program, "bgpd (APP-NAME)", "bgpd (guessed)"]
      - [message kind, "ADJCHANGE (MSGID)", "inside the text"]
simulate:
  - caption: "The RFC 5424 message says when, to the microsecond, in a zone the collector can convert."
    mark: {"what the message says": {year: {RFC 5424: ok}, time zone: {RFC 5424: ok}}}
  - caption: "The RFC 3164 message has no year and no zone. The collector assumes its own year and treats the time as its own zone's, or UTC, depending on how it's set up."
    mark: {"what the message says": {year: {RFC 3164 (BusyBox): bad}, time zone: {RFC 3164 (BusyBox): bad}}}
  - caption: "BusyBox's forwarder writes no host name at all. The relay must name the sender from the packet's source address."
    mark: {"what the message says": {host: {RFC 3164 (BusyBox): bad, RFC 5424: ok}}}
  - caption: "The program comes from the text before the colon, a guess that usually works. The kind of message is somewhere in the text, so finding it takes a parser."
    mark: {"what the message says": {program: {RFC 3164 (BusyBox): warn}, message kind: {RFC 3164 (BusyBox): warn}}}
```

That's why the relay matters. It receives the old format, fills in the host from the packet, puts the time in UTC with its offset, and forwards RFC 5424. The collector behind it sees one format from every device. You build exactly that rewrite in `syslog-pipeline-collect`.

RFC 3164 §6 also lists security consequences of syslog's simplicity: the protocol has no mechanism for confidentiality of messages in transit (§6.6), the receiver cannot be sure which device sent a message (§6.2), an attacker can forge messages (§6.2.2) or record and replay them (§6.3.4), and over UDP messages can be lost or damaged in transit (§6.4, §6.5).

How does the relay name a sender that sends no name? In this module's lab, rsyslog on `relay` would otherwise use the name its own `/etc/hosts` gives the sender's address, such as `r1-eth3`: the name of an interface, not of a router. So the lab gives it a lookup table, `/etc/rsyslog.d/senders.json`, that maps each log-LAN address to a router's name: `192.168.11.2` is `r1`, `192.168.14.2` is `srl1`. A table like this is a piece of inventory. When a router is renumbered, the table has to change with it, or its lines arrive as `unknown`, the table's answer for an address it doesn't list.

<details class="deeper"><summary>Going deeper: RFC 3164's rules for relays, and what rsyslog's parser guesses</summary>

**What RFC 3164 asks of a relay** (§4.3). A relay first checks the PRI: a `<` first, and a `>` as the 3rd, 4th or 5th character. If the PRI and the time stamp are valid, it forwards the message without changing it (§4.3.1). If the PRI is valid but the time stamp isn't, it must add a time stamp, its own local time, and should add the sender's host name or address; the old remainder becomes the text (§4.3.2). With no valid PRI at all, it must insert `<13>` (facility 1, `user`, severity 5, Notice) and do the same (§4.3.3). So a relay that follows the RFC can turn a broken message into a valid one, with its own time in it.

**Sizes and lengths.** RFC 3164 limits a whole packet to 1,024 bytes (§4.1), and the TAG to 32 alphanumeric characters (§4.1.3). Any other character ends the TAG and starts the text. That's why `bgpd:` and `bgpd[1234]:` both give the TAG `bgpd`.

**What rsyslog guesses.** rsyslog's parser for the old format, `pmrfc3164`, is in its default parser chain. Its options show where real messages break the RFC ([pmrfc3164](https://docs.rsyslog.com/doc/configuration/modules/pmrfc3164.html)): `detect.YearAfterTimestamp` reads a year after the time stamp as part of the time "instead of the hostname"; `permit.squareBracketsInHostname` and `permit.slashesInHostname` accept host names real devices send; `force.tagEndingByColon` sets the TAG to `-` unless it ends with a colon; `remove.msgFirstSpace` drops the space after the TAG; and `detect.headerless` catches messages with no header at all. This module's relay does the space removal with `mmrm1stspace`, and names senders from the table rather than from whatever the parser found.

</details>

```quiz
question: "A router's RFC 3164 message reads `Dec 31 23:59:58`, but sits in a relay's queue through an outage and reaches the collector on January 2. What does a collector that assumes the current year file it under?"
choices:
  - text: "December 31 of the new year, about a year in the future"
    correct: true
    why: "RFC 3164 has no year, so the collector supplies its own. On January 2 that's the new year, and the message lands almost twelve months ahead."
  - text: "The right date: the relay added the year when it queued the message"
    why: "Only a relay that rewrites the message adds a year, and it would do so as the message arrives, before the outage. Here the message reached the collector still in RFC 3164."
  - text: "January 2, the time it arrived"
    why: "Collectors use the time in the message when there is one. The problem is the year it's missing."
```

```quiz
question: "On relay, the table maps `192.168.13.2` to `r3`. r3 is renumbered to `192.168.13.5` and the table isn't changed. What happens to r3's lines?"
choices:
  - text: "They still arrive, named `unknown`, so every query for host r3 misses them"
    correct: true
    why: "The table answers `unknown` for an address it doesn't list. The lines travel and are stored, under the wrong host."
  - text: "The relay drops them, because the sender isn't in its table"
    why: "The table only names senders; it doesn't filter them. Every line on UDP 514 is accepted."
  - text: "They arrive named r3, because BusyBox adds the host name when the table has none"
    why: "BusyBox's forwarder writes no host name at all, which is why the table exists."
```

## Three ways to travel

### UDP (RFC 5426)

The traditional transport: port 514, one message per datagram, no answer. If the datagram is lost, by a full queue, a busy link or a collector that's restarting, nobody knows. It's the cheapest transport, and every device supports it.

Two parts of RFC 5426, which defines this transport, matter here:

- **Message size** (§3.2). IPv4 receivers must accept messages up to 480 octets (bytes) and IPv6 receivers up to 1180 octets, and all receivers should accept up to 2048.
  - The RFC says the minimums were set from the smallest maximum transmission unit (MTU, the largest packet a link carries) that hosts must support, 576 octets for IPv4 and 1280 for IPv6.
  - It recommends that senders keep IP datagrams within the smallest MTU of the network, because fragmentation raises the risk that losing one fragment loses the whole message ([RFC 5426 §3.2](https://www.rfc-editor.org/rfc/rfc5426.html#section-3.2)).
- **Congestion control** (§4.3). UDP lacks it, so the RFC allows UDP syslog only on managed networks whose path has been provisioned for it, and recommends the TLS transport (RFC 5425) for general use.

In the lab's measured run, `syslog-pipeline-transport` drops 5% of packets on the relay's hop to `logs` and sends 1,000 numbered lines over UDP: 959 arrived, 41 were missing, and `tc`, Linux's traffic control tool, counted exactly 41 datagrams dropped on the relay. Nothing else on the path noticed. A second run lost 45. That's what "lost silently" means: the loss is visible only to someone who numbered the lines.

<details class="deeper"><summary>Going deeper: how long a message can be</summary>

The limits differ by format and transport. RFC 3164 caps a packet at 1,024 bytes, and a relay that has to add a time stamp to a full one must cut it back to 1,024 (§4.1, §4.3.2). RFC 5424 sets a floor instead of a ceiling: every receiver must accept 480 octets and should accept 2,048 ([RFC 5424 §6.1](https://www.rfc-editor.org/rfc/rfc5424.html#section-6.1)). RFC 5426 repeats that for UDP.

The lab's sample is 153 bytes with its structured data, far under any limit. Long messages come from other places: a firewall logging a whole URL, a program logging a stack trace. Over UDP they risk being cut or lost; over TCP with octet counting they arrive whole, as long as the receiver accepts the length.

RFC 5424 also says the text should be UTF-8, and a message that is UTF-8 must start with a byte order mark (§6.4).

</details>

<details class="deeper"><summary>Going deeper: syslog before UDP</summary>

UDP wasn't part of the first design: Allman recalls that it didn't exist yet when he wrote syslog, so he used another mechanism ([Allman, "Sendmail"](https://aosabook.org/en/v1/sendmail.html)).

</details>

### TCP (RFC 6587)

TCP delivers bytes in order, retransmits lost segments, and the sender learns when the connection breaks; RFC 6587 §4 lists flow control, error recovery and reliability among its advantages.

The trade-off is framing. Unlike UDP, where one datagram naturally bounds one message, TCP is a continuous stream of bytes, so the receiver must be told where each message ends. RFC 6587 documents the two framing methods that grew up in practice. Both ends must agree on which one they use:

- **Octet counting.** Each message is sent as its length in bytes, a space, then the message. The receiver reads the number and then exactly that many bytes, so any byte — including an embedded newline — can travel safely inside the payload.
- **Non-transparent framing.** Each message ends with a newline, the line feed character (LF). This lesson calls it newline framing for short. RFC 6587 calls it the older method, and it has problems: the trailer is never escaped, so a message that contains a newline is cut in two and the second half arrives as a broken message of its own.

Here are both, captured from rsyslog on `relay` (rsyslog's forwarding action, `omfwd`, with `TCP_Framing="octet-counted"` and then `"traditional"`). The bytes are the same apart from the count in front:

```text
82 <189>1 2026-12-23T23:13:07.371318+00:00 relay bgpd - - -  neighbor 10.0.12.2 Down
80 <189>1 2026-12-23T23:13:07.372231+00:00 relay bgpd - - -  neighbor 10.0.12.2 Up
```

```show
title: Finding where each message ends on TCP
text: "Two messages from relay to logs on one TCP connection, as rsyslog sent them with octet counting, captured with socat on the receiver."
simplifies: "TCP's own segments and acknowledgments aren't shown, only the bytes the receiver reads."
scene:
  type: ladder
  parties: [{relay: "relay (rsyslog)"}, {logs: "logs (receiver)"}]
  from: "syslog-pipeline trial, omfwd TCP_Framing octet-counted, rsyslog 8.2504.0, socat on logs"
simulate:
  - caption: "The receiver reads digits up to a space: 82. Now it knows the next 82 bytes are one message."
    send:
      - {from: relay, to: logs, label: "82 <189>1 … Down", pdu: {proto: Syslog over TCP, MSG-LEN: "82", SYSLOG-MSG: "<189>1 2026-12-23T23:13:07… Down"}, new: [MSG-LEN]}
  - caption: "It reads exactly 82 bytes, ending with a newline that rsyslog added and counted. Then it starts again with the next count."
    mark: {logs: {text: "82 bytes: one", tone: ok}}
  - caption: "80, a space, 80 bytes: the second message. A newline inside a message wouldn't matter here, because the count already says where the end is."
    send:
      - {from: relay, to: logs, label: "80 <189>1 … Up", pdu: {proto: Syslog over TCP, MSG-LEN: "80", SYSLOG-MSG: "<189>1 2026-12-23T23:13:07… Up"}}
  - caption: "With newline framing the same bytes arrive without the counts, and the receiver cuts at each newline. Both ends must agree: a receiver expecting counts reads <189>1 as a broken number."
    mark: {logs: {text: "must agree", tone: warn}}
```

TCP isn't the whole answer. If the receiver is down, the sender's connection fails, and the messages wait only as long as the sender has room to keep them. In `syslog-pipeline-transport` you'll stop the collector and watch the relay's queue hold them on disk.

<details class="deeper"><summary>Going deeper: how each TCP framing fails (RFC 6587)</summary>

**Telling them apart.** RFC 6587 gives a receiver a rule of thumb: a frame that starts with a digit is octet-counted, and one that starts with `<` uses non-transparent framing (§3.4.1, §3.4.2). The count is `MSG-LEN`, a number with no leading zero, and it counts the bytes of the message. In the lab's capture, `82` counts the 81 characters of the message plus the line feed rsyslog put at its end. A receiver that reads by count doesn't care what's inside.

**Where newline framing breaks.** The trailer is "usually" a line feed (LF), but RFC 6587 notes devices that use a zero byte, or a carriage return followed by a line feed. Nothing escapes the trailer inside a message, so a message that contains one "may be misinterpreted as multiple messages". A ten-line stack trace becomes ten messages, each one but the first without a PRI or a header. A receiver expecting LF from a sender that ends with a zero byte sees one endless message. One that ends with a carriage return and LF leaves a stray carriage return at the end of every line.

**Worse cases.** RFC 6587 records that the framing "may change on a frame-by-frame basis", from one message to the next, and calls it "probably not a good idea, but it's been seen". It says octet counting "has not been seen to cause problems" ([RFC 6587 §3.4](https://www.rfc-editor.org/rfc/rfc6587.html#section-3.4)).

**Why plain TCP is "Historic".** RFC 6587 is published for the historical record, not as a standard. It has no assigned port (the RFC says TCP port 514, the most frequently observed choice, is actually assigned to the Shell protocol, and that other sites pick a variant of 514 added to a multiple of 1000), and it makes no meaningful provisions for security: no authentication, integrity checking or privacy (§5).

The Internet Engineering Steering Group (IESG) note on RFC 6587 says the IESG does not recommend implementing or deploying syslog over plain TCP because it lacks the ability to enable strong security, and recommends the TLS transport, RFC 5425. This module's lab uses octet counting everywhere it uses TCP, including inside TLS, where RFC 5425 makes it the only choice.

</details>

```quiz
question: "On the relay's hop to logs, with 5% of packets dropped on purpose, 1,000 lines over UDP arrived as 959 in the lab's measured run. Over TCP, 1,000 of 1,000 arrived. What did the TCP run pay for that?"
choices:
  - text: "Resends and delay: TCP sent lost segments again (14 times in that run), so some lines arrived a little late"
    correct: true
    why: "TCP detects missing bytes and resends them. The receiver only ever sees a complete, ordered stream, later than it would without the loss."
  - text: "Nothing: TCP avoids the loss altogether"
    why: "netem dropped TCP segments too. TCP didn't avoid the loss; it repaired it."
  - text: "Duplicates: every resent line arrived twice"
    why: "TCP's resends are below syslog and are never delivered twice. The one duplicate in the lab comes from a broken connection, when rsyslog resends a whole message."
```

```quiz
question: "A sender ends each message with a zero byte, and the receiver is set for newline framing. What does the receiver see?"
choices:
  - text: "No message ends: the bytes run together into one growing message until something else cuts it"
    correct: true
    why: "The receiver looks for LF, and there's none. Both ends must agree on the trailer, which is why RFC 6587 prefers octet counting."
  - text: "Each message, with a stray character at the end"
    why: "That's a carriage return and LF against an LF receiver: the LF ends the message and the carriage return stays. A zero-byte trailer has no LF at all."
  - text: "The receiver notices the zero byte and switches framing"
    why: "RFC 6587's first-character rule tells octet counting from non-transparent framing. It can't tell which trailer a sender uses."
```

### TLS (RFC 5425)

Plain TCP stops accidental packet loss, but it still leaves log traffic readable and forgeable on the wire. A log feed carries user names, addresses, and the shape of your network, so RFC 5425 wraps syslog inside TLS on TCP port 6514 ([RFC 5425 §4.1](https://www.rfc-editor.org/rfc/rfc5425.html#section-4.1)) and mandates octet counting inside the encrypted stream (§4.3).

RFC 5425 §3 says TLS counters the three primary threats described in §2, disclosure, modification and masquerade, at the cost of managing certificates signed by a certificate authority that both ends trust. In rsyslog, TLS is a stream driver (`gtls` for GnuTLS or `ossl` for OpenSSL) set on the forwarding action.

RFC 5425 §5 defines how each end authorizes the other, and the choice matters.

In `syslog-pipeline-transport`, only one end checks the other. The relay checks that `logs`'s certificate names `logs` and was signed by the lab's certificate authority (`StreamDriverAuthMode="x509/name"`, `StreamDriverPermittedPeers="logs"`). `logs` takes TLS from anyone (`streamDriver.authMode="anon"`), so it can't tell a relay from a stranger who reaches port 6514. A site that wants only its relays to send gives each relay a certificate too, and has the collector check it: **mutual TLS**.

```quiz
question: "In the lab's TLS setup, logs' input is `authMode=\"anon\"` and the relay uses `x509/name` with `logs` as the permitted peer. What does that protect against?"
choices:
  - text: "Someone reading the lines on the link, or posing as logs to the relay; not someone sending lines to logs"
    correct: true
    why: "Encryption hides the text, and the relay's check means it only talks to the real logs. logs checks no one, so any host that reaches 6514 can still send."
  - text: "Everything: TLS authenticates both ends"
    why: "TLS can, but only if each end checks the other. Here only the relay checks; mutual TLS would close the other half."
  - text: "Only reading: TLS never checks who the other end is"
    why: "The relay does check: the certificate must name logs and be signed by the lab CA."
```

```show
title: What each transport gives you
text: "UDP, TCP and TLS side by side, as this module's labs use them."
simplifies: "Each row is the transport alone; a relay's disk queue changes what happens when the receiver is down."
scene:
  type: table
  from: "RFC 5426 (UDP), RFC 6587 (TCP), RFC 5425 (TLS); syslog-pipeline-transport"
tables:
  "syslog transports":
    columns: [transport, "lost silently?", encrypted, port]
    rows:
      - [UDP, "yes", "no", "514"]
      - [TCP, "only if sender drops it", "no", "not fixed"]
      - [TLS, "only if sender drops it", "yes", "6514"]
simulate:
  - caption: "UDP: a lost datagram is gone, and neither end knows. Cheap, and supported by every device."
    mark: {"syslog transports": {UDP: {"lost silently?": bad}}}
  - caption: "TCP: nothing is lost on the way, but if the receiver is down long enough, the sender runs out of room and drops messages itself."
    mark: {"syslog transports": {TCP: {"lost silently?": warn}}}
  - caption: "TLS: what TCP gives, plus encryption and certificates that say who each end is. The transport to choose when the path isn't yours."
    mark: {"syslog transports": {TLS: {encrypted: ok}}}
  - caption: "RFC 6587 gives TCP no port of its own. Many networks use 514 for TCP as well; this module's labs say which port each one uses."
    mark: {"syslog transports": {TCP: {port: muted}}}
```


## Summary

- Every syslog message starts with the PRI, which is the facility times 8 plus the severity. Divide by 8: the whole part is the facility, the remainder the severity.
- Lower severity numbers are worse, so "Warning and above" means severities 0 to 4.
- RFC 5424 gives every header field a fixed place, writes a single dash for a missing value, and stamps the time with its year and its offset from UTC.
- Structured data gives a program named values to read, so nothing has to cut them out of the text.
- An RFC 3164 message has no year, no time zone and no fraction of a second, and may lack the host name. A collector has to fill these in or guess.
- The relay is the right place to rewrite the old format, because it still sees each sender's own address.
- UDP loses messages without telling anyone. TCP resends what is lost but needs framing, and octet counting is safe where newline framing can split a message.
- TLS adds encryption and lets each end check the other. In the lab only the relay checks, so anyone who reaches the TLS port can still send lines.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| PRI | The number in angle brackets at the start: facility times 8, plus severity | PRI: facility and severity in one number |
| Facility | Which part of the system the message is about, 0 to 23 | PRI: facility and severity in one number |
| Severity | How bad it is, from 0 (Emergency) to 7 (Debug) | PRI: facility and severity in one number |
| Offset | How far the sender's local time was from UTC when it wrote the line | RFC 5424, field by field |
| NILVALUE | A single dash, meaning the field has no value | RFC 5424, field by field |
| MSGID | The kind of message, the same for every event of that kind | RFC 5424, field by field |
| Structured data | Named values in square brackets that a program can read without parsing the text | Structured data |
| TAG | In RFC 3164, the program's name, taken from the start of the text | RFC 3164: the older format, and what a collector guesses |
| Framing | How a receiver on a byte stream finds where one message ends | TCP (RFC 6587) |
| Octet counting | Framing that puts each message's length in front of it | TCP (RFC 6587) |
| Non-transparent framing | Framing that ends each message with a newline, which is never escaped inside it | TCP (RFC 6587) |
| Mutual TLS | TLS in which each end has a certificate and checks the other's | TLS (RFC 5425) |

## Check your understanding

1. A message starts with `<13>`. What are its facility and severity?
2. You want every message of severity Warning or worse, whatever the facility. Which PRI values match?
3. A collector receives `<29>Mar 3 02:15:00 ospfd: ...`. Name three things it has to guess, and what it might guess wrong.
4. Why does octet counting survive a message with a newline in it, when newline framing doesn't?
5. A firewall team asks you to send syslog across a link you don't manage. Which transport do you pick, and what do both ends need?
6. The relay forwards `<189>1 2026-12-23T23:09:36Z r1 bgpd - - - neighbor down`. What does the `Z` mean, and what does `- - -` say?

## Where you'll see this

- `syslog-pipeline-collect`: the routers' RFC 3164 rewritten as RFC 5424 by the relay.
- `syslog-pipeline-transport`: UDP, TCP and TLS with numbered messages, and what each loses.
- `syslog-pipeline-parse`: turning the MSG text into fields.
- `syslog-troubleshooting`: following a line hop by hop, format and transport included.

## Implementation notes

- FRR's `log syslog` sends to the router's own syslog daemon through `/dev/log`. FRR's extended log targets (`log extended`) can write RFC 5424 to that socket, a file or a Unix socket; none of them sends over the network, so a network feed always goes through a syslog daemon ([FRR: extended logging targets](https://docs.frrouting.org/en/latest/extlog.html)).
- On Nokia SR Linux (release 25.7), `system logging remote-server` sends to a collector, in the RFC 5424-style `RSYSLOG_SyslogProtocol23Format` by default, and with `transport tls` on port 6514 ([SR Linux 25.7: Logging](https://documentation.nokia.com/srlinux/25-7/books/config-basics/logg.html)).

## Reference

- [Eric Allman, "Sendmail"](https://aosabook.org/en/v1/sendmail.html), in *The Architecture of Open Source Applications*, Volume 1: syslog as a side project of sendmail (Introduction), before UDP (Going deeper: syslog before UDP), and what Allman would change (Going deeper: what syslog's inventor would change)
- [RFC 5424](https://www.rfc-editor.org/rfc/rfc5424.html): the syslog protocol, its author and date (Introduction), layered architecture (§1), PRI (§6.2.1), header fields and lengths (§6), structured data and registered IDs (§6.3, §7), security considerations (§8.1, §8.2, §8.7, §8.8), and what older implementations had in common (Appendix A.1, Introduction)
- [RFC 3164](https://www.rfc-editor.org/rfc/rfc3164.html): the BSD syslog format, its author and date (Introduction), its timestamp and TAG (§4.1), what a relay does (§4.3), and security considerations (§6)
- [RFC 5426](https://www.rfc-editor.org/rfc/rfc5426.html): syslog over UDP, its author and date (Introduction), port 514, message sizes and fragmentation (§3.2), congestion control (§4.3), and security considerations (§5)
- [RFC 6587](https://www.rfc-editor.org/rfc/rfc6587.html): syslog over TCP, its authors, date and purpose (Introduction), octet counting and non-transparent framing (§3.4), its Historic status and IESG note (§4)
- [RFC 5848](https://www.rfc-editor.org/rfc/rfc5848.html): signed syslog messages, origin authentication and message integrity
- [RFC 5425](https://www.rfc-editor.org/rfc/rfc5425.html): syslog over TLS, its editors and date (Introduction), threats (§2), protocol elements (§4), security policies (§5), and port 6514 (§4.1, §7.1)
- [RFC 5612](https://www.rfc-editor.org/rfc/rfc5612.html): enterprise number 32473 for documentation
- [rsyslog omfwd](https://docs.rsyslog.com/doc/configuration/modules/omfwd.html): `TCP_Framing`, `StreamDriver`, `StreamDriverMode`
- [RFC 3339](https://www.rfc-editor.org/rfc/rfc3339.html): date and time on the Internet, local offsets and the unknown-offset convention (§4.2–§4.4)
- [rsyslog pmrfc3164](https://docs.rsyslog.com/doc/configuration/modules/pmrfc3164.html): the RFC 3164 parser and its options
- [Grafana Alloy: `loki.source.syslog`](https://grafana.com/docs/alloy/latest/reference/components/loki/loki.source.syslog/): syslog fields, structured data as labels, `use_incoming_timestamp`
- [FRR: extended logging targets](https://docs.frrouting.org/en/latest/extlog.html): RFC 5424 output, and its local targets (Implementation notes)
- [SR Linux 25.7: Logging](https://documentation.nokia.com/srlinux/25-7/books/config-basics/logg.html): remote servers, their format and transport (Implementation notes)
