# Reading an IPFIX message: templates, data records and timeouts

## Introduction

**The problem this lesson solves.** A flow record is only useful if the collector can read it. NetFlow version 9 and IP Flow Information Export (IPFIX) made records extensible with templates, and that moves work to the reader: a data record carries no field names, only values packed back to back, and the collector has to find the template that says what they mean ([RFC 7011](https://www.rfc-editor.org/rfc/rfc7011.html) §3). When a count looks wrong, reading the message yourself is how you find out whether the exporter, the template or the collector is to blame.

**Where it came from.** `flow-primer` tells the story of flow export: Cisco's flow cache, the Internet Engineering Task Force (IETF) evaluation that chose NetFlow v9 as the starting point, and IPFIX as Internet Standard 77 in Request for Comments (RFC) 7011. IPFIX isn't one document. RFC 7011 is the protocol, and the fields live in a separate information model, RFC 7012, and the registry it points to. The registry's first contents came from RFC 5102, the information model that RFC 7012 replaced ([RFC 7012](https://www.rfc-editor.org/rfc/rfc7012.html) §5). Sampling got its own family of RFCs, Packet Sampling (PSAMP). The PSAMP framework was edited by N. Duffield of AT&T Labs - Research and published in March 2009 ([RFC 5474](https://www.rfc-editor.org/rfc/rfc5474.html)). Its selection techniques are [RFC 5475](https://www.rfc-editor.org/rfc/rfc5475.html), and [RFC 5476](https://www.rfc-editor.org/rfc/rfc5476.html) carries its reports over IPFIX.

**Where this lesson fits.** This is the second reading of the flow module, after `flow-primer`. What it takes apart by hand, the labs then show live: `flow-edge-export` captures the same kind of message on the collector's link, `flow-edge-timeouts` and `flow-edge-sampling` turn the timeouts and the sampling rate this lesson explains, and `flow-edge-analysis` adds a field the exporter's template doesn't carry.

## Before you start

- `flow-primer`: flows and their keys, the flow cache, NetFlow against IPFIX, and why templates exist.
- `basics-packets`: reading a header field by field, and bytes written in hexadecimal.
- `tcp-segments-latency-offloads` (optional): why a capture on Linux shows packets larger than the link carries.
- What an autonomous system (AS) number is: one of the fields in this lesson carries it.

## The big picture

An IP Flow Information Export (IPFIX) message is a short header followed by **sets**. A set is a group of records of one kind, with its own small header that says what kind and how long. Three kinds matter: **template sets**, which describe records; **data sets**, which hold records; and **options template sets**, which describe records about the exporter itself, such as its sampling rate. A data set's ID is the ID of the template that describes it, and that one number is all that ties a run of bytes to its meaning.

So reading a message by hand goes like this: read the 16-byte header, then each set's 4-byte header to learn its ID and length, look up the template for that ID, and cut the data records into fields by the lengths the template lists. Each field is an **information element** with a number and a definition in a public registry kept by the Internet Assigned Numbers Authority (IANA).

This lesson has nothing to run. Every byte in it comes from one capture: softflowd 1.1.0 on PYITE's FRRouting (FRR) image exporting IPFIX over the User Datagram Protocol (UDP) to nfcapd, during a 10-second `iperf3` transfer from 198.51.100.10 to 203.0.113.20, decoded with tshark, the command-line version of Wireshark. After the message itself, the lesson turns to what decides when records are sent, the **active and idle timeouts**, and what **sampling** does to the numbers in them.

```mermaid
flowchart LR
  M["IPFIX message<br/>over UDP 4739"] --> H["message header<br/>16 bytes"]
  M --> T["template set, ID 2<br/>template 1024: 16 fields"]
  M --> O["options template set, ID 3<br/>template 256: sampling"]
  M --> D["data set, ID 1024<br/>records, 50 bytes each"]
  T -.->|"describes"| D
  D --> R["IANA registry<br/>field 8 = sourceIPv4Address"]
```

The card takes the two messages this lesson reads apart and shows how each is cut into its pieces, before the sections that read every piece.

```show
title: Two captured messages, cut into sets
text: "Message 1 carried every template and the first data; message 2 carried data only. The set IDs and lengths are what a collector reads first."
simplifies: "Message 1's sets are listed by kind without their lengths; message 2 is shown byte for byte in the sections below."
scene:
  type: table
  from: "flow trial Dec 23: softflowd 1.1.0 -v 10, tcpdump on the collector, tshark 4.2.2"
tables:
  "message 1, 568 bytes":
    columns: [set ID, kind, holds]
    rows:
      - ["2", template set, "1024, 1025, 2048, 2049: 4 sets"]
      - ["3", options template set, "template 256"]
      - ["256", data set, "the options record (sampling)"]
      - ["1024", data set, "flow records, 50 bytes each"]
  "message 2, 120 bytes":
    columns: [piece, bytes, what]
    rows:
      - [message header, "16", "version 10, length 120"]
      - [set header, "4", "set ID 1024, length 104"]
      - [record 1, "50", "198.51.100.10 → 203.0.113.20"]
      - [record 2, "50", "203.0.113.20 → 198.51.100.10"]
simulate:
  - caption: "Message 1 opens with four template sets, Set ID 2, each with one template: 1024, 1025, 2048 and 2049. The collector stores them under their template IDs."
    mark: {"message 1, 568 bytes": {"2": info}}
  - caption: "Then an options template set, Set ID 3, for template 256: records about the exporter itself, not about a flow."
    mark: {"message 1, 568 bytes": {"3": info}}
  - caption: "Two data sets follow. Their IDs, 256 and 1024, are template IDs: that number is how the collector knows which template reads them."
    mark: {"message 1, 568 bytes": {"256": ok, "1024": ok}}
  - caption: "Message 2 has no template. Its 16-byte header says version 10 and the length, 120 bytes."
    mark: {"message 2, 120 bytes": {message header: info}}
  - caption: "One set: ID 1024, 104 bytes. The collector looks up template 1024, which it stored from message 1."
    mark: {"message 2, 120 bytes": {set header: ok}}
  - caption: "Template 1024's records are 50 bytes, so 104 − 4 = 100 bytes are exactly two records: the two directions of the transfer's data connection. 16 + 4 + 50 + 50 = 120."
    mark: {"message 2, 120 bytes": {record 1: ok, record 2: ok}}
```

```quiz
question: "A data set arrives with Set ID 1025. How does the collector know how to read it?"
choices:
  - text: "It uses template 1025, which the exporter sent earlier in a template set"
    correct: true
    why: "A data set's ID is the ID of the template that describes it. The collector must have stored template 1025 already, or it can't cut the set into records."
  - text: "The set header lists the fields that follow"
    why: "A set header is only an ID and a length, 4 bytes. The field list is in the template, sent separately."
  - text: "It looks 1025 up in IANA's registry"
    why: "IANA's registry numbers information elements, the fields inside a template. Template IDs are chosen by each exporter and mean nothing outside its session."
```

### Concepts for this lesson

- **Message.** One IPFIX unit as sent, here in one UDP datagram: a header and one or more sets.
- **Set.** A group of records of one kind, with a 4-byte header: Set ID and length.
- **Template record.** A template ID (256 or more) and a list of field specifiers.
- **Field specifier.** One field of a template: an information element number and a length in bytes.
- **Information element.** A named, numbered field defined in IANA's IPFIX registry, such as `octetDeltaCount`.
- **Data record.** The values of one flow, laid out as its template says, with nothing between them.
- **Observation domain.** The part of the exporter whose flows a message reports, such as one line card; its ID is in every header.
- **Reduced-size encoding.** Sending a number in fewer bytes than its type allows, by saying so in the template.

## The message header

Every IPFIX message starts with the same 16 bytes (Request for Comments (RFC) [7011](https://www.rfc-editor.org/rfc/rfc7011.html) §3.1): the version, the message's length, when it was sent, a sequence number and the observation domain. Here is the header of the second message the exporter sent, the one that carried the transfer's second record:

```figure
type: header
title: The header of a captured IPFIX message, 120 bytes long
note: "Layout from RFC 7011 §3.1. Bytes from the flow trial capture, message 2."
hex: "00 0a 00 78 6b 2c 59 c0 00 00 00 06 00 00 00 00"
fields:
  - {name: Version, bits: 16, value: 10, highlight: true, about: "0x000a: IPFIX. NetFlow v9 sends 9 here"}
  - {name: Length, bits: 16, value: 120, about: "the whole message in bytes, header and sets"}
  - {name: Export Time, bits: 32, value: 1798068672, about: "seconds since 1970 UTC: 2026-12-23 23:31:12"}
  - {name: Sequence Number, bits: 32, value: 6, about: "data records sent before this message, by RFC 7011's rule"}
  - {name: Observation Domain ID, short: Obs. Domain, bits: 32, value: 0, about: "0: softflowd reports one domain"}
```

```show
title: Reading the 16-byte header
text: "The same header as a table: the bytes on the wire, the field they fill, and what they say."
simplifies: "One message; the UDP and IP headers in front of it are left out."
scene:
  type: table
  from: "flow trial Dec 23, message 2: softflowd 1.1.0 -v 10, tcpdump, tshark 4.2.2"
tables:
  "IPFIX message header":
    columns: [bytes, field, value]
    rows:
      - ["00 0a", Version, "10 (IPFIX)"]
      - ["00 78", Length, "120 bytes"]
      - ["6b 2c 59 c0", Export Time, "1798068672 = 23:31:12 UTC"]
      - ["00 00 00 06", Sequence Number, "6"]
      - ["00 00 00 00", Observation Domain ID, "0"]
simulate:
  - caption: "0x000a is 10. RFC 7011 chose it as one more than NetFlow v9's 9, so a collector listening for both tells them apart by the first two bytes."
    mark: {"IPFIX message header": {Version: ok}}
  - caption: "The length covers the whole message. Here: 16 bytes of header, then one set of 104 bytes. A collector uses it to find where the message ends."
    mark: {"IPFIX message header": {Length: info}}
  - caption: "Export Time is when the message left, in whole seconds since 1970 UTC. tcpdump on the collector saw it arrive at 23:31:12.938."
    mark: {"IPFIX message header": {Export Time: info}}
  - caption: "The sequence number is how a collector counts lost records. softflowd sent 6: the 4 flow records of message 1 plus this message's own 2. RFC 7011 counts only records sent before this message."
    mark: {"IPFIX message header": {Sequence Number: warn}}
  - caption: "One exporter can report several observation domains, such as two line cards, each with its own templates and sequence. softflowd reports one, and sends 0."
    mark: {"IPFIX message header": {Observation Domain ID: muted}}
```

After the header come the sets, each starting with a **Set ID** and a **length** (§3.3.2). Set ID 2 is a template set, 3 an options template set, and 256 or above a data set; 0 and 1 are left unused because NetFlow v9 used them ([IANA IPFIX registry](https://www.iana.org/assignments/ipfix/ipfix.xhtml), "IPFIX Set IDs"). In this message the set header is `04 00 00 68`: Set ID 1024, length 104. The length counts the set header and everything in it, and is how the collector finds the next set.

Why does the sequence number count records, when NetFlow v9's counted export packets? RFC 7011 doesn't say why it changed. What the IETF's requirements asked for is that lost records be indicated at the collector in a way that lets it "gauge the number of flow records lost" ([RFC 3917](https://www.rfc-editor.org/rfc/rfc3917.html) §6.3.2).

A count of packets can't show that, because one message holds any number of records: a gap of one message might be one record or thirty. A count of data records makes the size of the gap the number of records missing, which is what RFC 7011 says the field is for: letting the collector "identify whether any IPFIX Data Records have been missed" (§3.1). Template records are left out of the count (§3.1), so a refresh of templates doesn't move it.

<details class="deeper"><summary>Going deeper: counting lost records from sequence numbers</summary>

RFC 7011 §3.1 defines the sequence number as a counter, modulo 2^32, "of all IPFIX Data Records sent in the current stream from the current Observation Domain by the Exporting Process", before this message. "Template and Options Template Records do not increase the Sequence Number." So a collector keeps one expected value per exporter, per observation domain (and per stream, over the Stream Control Transmission Protocol, SCTP), and checks each message against it:

1. A message arrives with sequence number S and holds R data records. The collector expects the next message to say S + R.
2. If the next says more, the difference is the number of records lost, or still on their way: UDP can reorder.
3. If it says less, the message is late or a duplicate, which §10.3.2 also asks the collector to detect.
4. The counter wraps after 4,294,967,295 records, so the arithmetic is modulo 2^32: an exporter sending 100,000 records a second wraps about every 12 hours.

Worked on the trial: message 2 said 6, the 4 flow records of message 1 plus message 2's own 2. The RFC's rule leaves a message's own records out, so softflowd 1.1.0's numbers run ahead by each message's record count, and a collector applying the rule sees jumps, forward or back, that aren't loss, whenever two messages in a row hold different numbers of records.

That's why nfcapd logged 8 "Sequence Errors" for 26 messages in the trial, though tcpdump on the collector captured all 26 (`flow-primer`, Implementation notes). Before you blame the network for a few sequence errors, compare a capture on the collector's link with what the exporter says it sent.

</details>

```quiz
question: "Two messages from one exporter and observation domain arrive one after the other. The first says sequence number 100 and holds 12 data records; the second says 130. What does that mean, by RFC 7011's rule?"
choices:
  - text: "18 data records were sent in between and haven't arrived: lost, or still on their way"
    correct: true
    why: "The second message should have said 100 + 12 = 112. It says 130, so 18 records went out in messages the collector hasn't seen."
  - text: "30 records were lost"
    why: "The first message's own 12 records arrived. The sequence number counts records sent before each message, so the gap is 130 − 112."
  - text: "18 messages were lost"
    why: "That's how NetFlow v9 counts, in export packets. IPFIX counts data records, and the lost records could be in one message or several."
```

```quiz
question: "A collector hears from two line cards of one router, both sending from the same IP address. What lets it keep their templates and sequence numbers apart?"
choices:
  - text: "The Observation Domain ID in each message header"
    correct: true
    why: "Each observation domain has its own templates and its own sequence, and the header's 32-bit Observation Domain ID says which one a message reports."
  - text: "The Export Time"
    why: "Both cards can send in the same second. Export Time says when, not who."
  - text: "The Version field"
    why: "Both send IPFIX, version 10. The field tells IPFIX from NetFlow, not one card from the other."
```

## A template set: describing a record

The first message softflowd sent held seven sets: four template sets (Set ID 2), one options template set (Set ID 3), then two data sets. Template **1024** describes the records for IPv4 flows with ports. A template record is its template ID and field count, then one **field specifier** per field: a 16-bit information element number and a 16-bit length (§3.2). The first bit of the number, the enterprise bit, says whether a 4-byte enterprise number follows; for fields from IANA's registry it is 0, as it is for all of these.

```show
title: Template 1024, the fields of every IPv4 record
text: "The 16 field specifiers of template 1024, as tshark decoded them from the first message, with each element's name and type from IANA's registry."
simplifies: "Split into two tables to fit; the set header (ID 2, length 72) and template header (ID 1024, 16 fields) are in the captions."
scene:
  type: table
  from: "flow trial Dec 23, message 1, tshark 4.2.2; names and types from the IANA IPFIX registry"
tables:
  "fields 1–8":
    columns: [element, name, bytes, IANA type]
    rows:
      - ["8", sourceIPv4Address, "4", ipv4Address]
      - ["12", destinationIPv4Address, "4", ipv4Address]
      - ["152", flowStartMilliseconds, "8", dateTimeMilliseconds]
      - ["153", flowEndMilliseconds, "8", dateTimeMilliseconds]
      - ["1", octetDeltaCount, "4", unsigned64]
      - ["2", packetDeltaCount, "4", unsigned64]
      - ["10", ingressInterface, "4", unsigned32]
      - ["14", egressInterface, "4", unsigned32]
  "fields 9–16":
    columns: [element, name, bytes, IANA type]
    rows:
      - ["61", flowDirection, "1", unsigned8]
      - ["136", flowEndReason, "1", unsigned8]
      - ["7", sourceTransportPort, "2", unsigned16]
      - ["11", destinationTransportPort, "2", unsigned16]
      - ["4", protocolIdentifier, "1", unsigned8]
      - ["6", tcpControlBits, "1", unsigned16]
      - ["60", ipVersion, "1", unsigned8]
      - ["5", ipClassOfService, "1", unsigned8]
simulate:
  - caption: "The set header says Set ID 2, a template set, length 72 bytes. The template header says ID 1024, 16 fields. 4 + 4 + 16 × 4 = 72: the set holds just this one template."
    mark: {"fields 1–8": {"8": info, "12": info}}
  - caption: "The key fields come first: source and destination address. Then the flow's first and last time, absolute, in milliseconds since 1970."
    mark: {"fields 1–8": {"152": ok, "153": ok}}
  - caption: "IANA defines octetDeltaCount as 8 bytes, unsigned64. softflowd's template says 4. RFC 7011 §6.2 allows that, reduced-size encoding, as long as the value fits."
    mark: {"fields 1–8": {"1": {bytes: warn, IANA type: warn}, "2": {bytes: warn, IANA type: warn}}}
  - caption: "tcpControlBits is unsigned16 in the registry; softflowd sends 1 byte, enough for the classic flags FIN to URG."
    mark: {"fields 9–16": {"6": {bytes: warn}}}
  - caption: "The record's length is the sum of the field lengths: 4+4+8+8+4+4+4+4+1+1+2+2+1+1+1+1 = 50 bytes. Every record with template 1024 is exactly 50 bytes."
    mark: {"fields 9–16": {"136": info, "7": info, "11": info}}
```

The other templates follow the same pattern: 1025 is IPv4 without ports, with `icmpTypeCodeIPv4` instead; 2048 and 2049 are the same two for IPv6, with 16-byte addresses. The options template, 256, describes one record about the exporter itself: its metering process, when it started, the interface name, and three sampling fields, `samplingPacketInterval`, `samplingPacketSpace` and `selectorAlgorithm`, that tell the collector how to scale its numbers (the last section).

A 4-byte byte counter holds at most 4,294,967,295. softflowd 1.1.0 doesn't wait for that: it expires a flow when either direction passes 2^31 bytes, and sends it with `flowEndReason` 5, lack of resources ([softflowd.c](https://github.com/irino/softflowd/blob/softflowd-v1.1.0/softflowd.c), "Flows over 2 GiB traffic"). That's why trial T3 (softflowd 1.1.0 on an FRR router, nfdump 1.7.3) saw a fast transfer come out as records of about 2,147,500,000 bytes.

<details class="deeper"><summary>Going deeper: enterprise elements and variable-length fields</summary>

**The enterprise bit.** A field specifier is 4 bytes when its first bit is 0: a 15-bit information element number and a 16-bit length. When the first bit is 1, a 4-byte **enterprise number** follows, and the field specifier is 8 bytes ([RFC 7011](https://www.rfc-editor.org/rfc/rfc7011.html) §3.2).

The enterprise number is an IANA Private Enterprise Number, one per company or project, so element 1 with enterprise number X is X's own field and has nothing to do with IANA's `octetDeltaCount`. The meaning is in that vendor's documentation, not in IANA's registry. One enterprise number is defined by an RFC: 29305, which [RFC 5103](https://www.rfc-editor.org/rfc/rfc5103.html) §6.1 reserves for the reverse direction of a biflow. softflowd's `-b` mode sends reverse fields as IANA's element numbers with the enterprise bit set and 29305 after them ([ipfix.c](https://github.com/irino/softflowd/blob/softflowd-v1.1.0/ipfix.c)).

**Variable length.** Some values have no fixed size: an interface name, a URL, a list. A template marks such a field with length 65535, and then each record says the length itself, in front of the value (§7). Under 255 bytes, one length byte; from 255 up, a byte of 255 and then two bytes of length. So an interface name "eth3" in a variable-length field would be sent as `04 65 74 68 33`: the length 4, then the four characters. A record with a variable-length field no longer has one fixed size, and a collector has to read it field by field to find where the next record begins.

softflowd uses neither in the labs: no `-b`, and every field it sends has a fixed length. Even its `interfaceName` in the options record has a fixed length, the size of a Linux interface name buffer, padded with zeros. A capture of another exporter can look very different, which is one more reason to read its templates before its records.

</details>

<details class="deeper"><summary>Going deeper: the options template, and the record about the exporter</summary>

An **options template record** (Set ID 3) looks like a template record with one more number in its header: Template ID, Field Count, and a **Scope Field Count**, each 16 bits (§3.4.2.2). The first fields, as many as the scope count says, are the **scope**: what the rest of the record is about. The remaining fields are the values that apply to it. "The Scope Field Count MUST NOT be zero": an options record always says what it describes.

softflowd's template 256 ([ipfix.c](https://github.com/irino/softflowd/blob/softflowd-v1.1.0/ipfix.c)), read as a collector reads it:

| Field | Bytes | Role |
|---|---|---|
| `meteringProcessId` (143) | 4 | the scope: these values are about this metering process |
| `systemInitTimeMilliseconds` (160) | 8 | when the exporter started, in milliseconds since 1970 |
| `samplingPacketInterval` (305) | 4 | packets taken in each cycle: softflowd always sends 1 |
| `samplingPacketSpace` (306) | 4 | packets skipped after them: the `-s` value minus 1, or 0 |
| `selectorAlgorithm` (304) | 2 | 1, systematic count-based |
| `interfaceName` (82) | fixed | the interface softflowd listens on |

The data record that uses it travels in a data set with ID 256, like any other: an options record is data, only about the exporter instead of a flow. With `-s 10` the record says "take 1, skip 9", and a collector that applies it multiplies by (1 + 9) / 1 = 10. Without `-s`, the space is 0 and the factor is 1. The scope is what makes this safe with several exporters: the rate belongs to one metering process, so a collector applies it only to records from that exporter and observation domain, and leaves an unsampled exporter's records alone (`flow-edge-sampling` runs one of each).

</details>

```quiz
question: "softflowd's template set for template 1024 is 72 bytes. If one more field were added, an element from a vendor's own range with the enterprise bit set, how long would the set be?"
choices:
  - text: "80 bytes: 4 for the field specifier and 4 for the enterprise number"
    correct: true
    why: "With the enterprise bit set, a field specifier carries a 4-byte enterprise number after its number and length, so it takes 8 bytes instead of 4."
  - text: "76 bytes: one more 4-byte field specifier"
    why: "That's an IANA element, enterprise bit 0. A vendor's element needs the enterprise number too, or a collector couldn't tell whose field it is."
  - text: "72 bytes: a template doesn't change size, only the records do"
    why: "Every field is one more field specifier in the template. The data records grow too, by the field's length."
```

```quiz
question: "Template 1024 gives `octetDeltaCount` 4 bytes, though IANA's type is unsigned64. A collector receives a record of it. How many bytes does it read for the field?"
choices:
  - text: "4, because the template's length is what the record uses"
    correct: true
    why: "Reduced-size encoding (RFC 7011 §6.2) lets an exporter send an integer in fewer bytes and say so in the template. The collector cuts the record by the template's lengths, and reads the value as a smaller unsigned64."
  - text: "8, because IANA's type is unsigned64"
    why: "Then every later field would be read 4 bytes off, and the record would decode into nonsense. The registry gives the type; the template gives the length on the wire."
  - text: "It rejects the record, because the length doesn't match the type"
    why: "RFC 7011 §6.2 allows reduced sizes for integer types, as long as the value fits. tshark and nfdump read softflowd's 4-byte counters without complaint."
```

## A data record, byte by byte

The data set in message 2 is 104 bytes: its 4-byte header, then two records of 50 bytes, one for each direction of the transfer's data connection. Here is the first record, cut by template 1024:

```figure
type: header
title: One data record of template 1024, the transfer's second record
note: "Field order and lengths from template 1024 above. Bytes from the flow trial capture, message 2."
hex: "c6 33 64 0a cb 00 71 14 00 00 01 a2 a5 3e 82 a5 00 00 01 a2 a5 3e 95 a9 00 ba 38 ac 00 00 01 17 00 00 00 00 00 00 00 00 00 01 c7 44 14 51 06 18 04 00"
fields:
  - {name: sourceIPv4Address, short: source, bits: 32, value: "198.51.100.10"}
  - {name: destinationIPv4Address, short: destination, bits: 32, value: "203.0.113.20"}
  - {name: flowStartMilliseconds, short: flowStart, bytes: 8, value: "1798068667045", about: "23:31:07.045 UTC"}
  - {name: flowEndMilliseconds, short: flowEnd, bytes: 8, value: "1798068671913", about: "23:31:11.913 UTC"}
  - {name: octetDeltaCount, short: octets, bits: 32, value: 12204204, highlight: true, about: "bytes in this record's stretch, IP headers included"}
  - {name: packetDeltaCount, short: packets, bits: 32, value: 279}
  - {name: ingressInterface, short: in, bits: 32, value: 0, about: "0: softflowd sends the index given as -i N:eth3, or 0"}
  - {name: egressInterface, short: out, bits: 32, value: 0}
  - {name: flowDirection, short: dir, bits: 8, value: 0, about: "0: in softflowd, the lower source address (not ingress)"}
  - {name: flowEndReason, short: end, bits: 8, value: 1, about: "1, idle timeout (see the timeouts section)"}
  - {name: sourceTransportPort, short: sport, bits: 16, value: 51012}
  - {name: destinationTransportPort, short: dport, bits: 16, value: 5201}
  - {name: protocolIdentifier, short: proto, bits: 8, value: 6, about: "6, TCP"}
  - {name: tcpControlBits, short: flags, bits: 8, value: "0x18", about: "ACK and PSH"}
  - {name: ipVersion, short: ver, bits: 8, value: 4}
  - {name: ipClassOfService, short: tos, bits: 8, value: 0}
```

```show
title: Decoding the record with the template
text: "The 50 bytes in the order template 1024 gives, read the way a collector reads them."
simplifies: "Fields that are read the same way are grouped into one row."
scene:
  type: table
  from: "flow trial Dec 23, message 2, data set 1024, tshark 4.2.2"
tables:
  "record 1 of set 1024":
    columns: [bytes, fields, value]
    rows:
      - ["c6 33 64 0a", source address, "198.51.100.10"]
      - ["cb 00 71 14", destination address, "203.0.113.20"]
      - ["00 00 01 a2 a5 3e 82 a5", flowStartMilliseconds, "23:31:07.045 UTC"]
      - ["00 00 01 a2 a5 3e 95 a9", flowEndMilliseconds, "23:31:11.913 UTC"]
      - ["00 ba 38 ac", octetDeltaCount, "12,204,204"]
      - ["00 00 01 17", packetDeltaCount, "279"]
      - ["00 00 00 00 00 00 00 00", "in, out interface", "0, 0"]
      - ["00 01", "direction, end reason", "0 (lower address), idle"]
      - ["c7 44 14 51", "source, destination port", "51012, 5201"]
      - ["06 18 04 00", "proto, flags, version, tos", "TCP, ACK PSH, 4, 0"]
simulate:
  - caption: "Four bytes, one per number: c6 33 64 0a is 198.51.100.10. The key of the flow starts here: addresses first."
    mark: {"record 1 of set 1024": {"c6 33 64 0a": ok, "cb 00 71 14": ok}}
  - caption: "Eight bytes of milliseconds since 1970: 0x1a2a53e82a5 is 1798068667045, 23:31:07.045. The end is 4.868 seconds later."
    mark: {"record 1 of set 1024": {"00 00 01 a2 a5 3e 82 a5": info, "00 00 01 a2 a5 3e 95 a9": info}}
  - caption: "0x00ba38ac is 12,204,204 bytes in 279 packets: about 43,700 bytes a packet. The kernel's receive offload joined segments before softflowd counted them."
    mark: {"record 1 of set 1024": {"00 ba 38 ac": ok, "00 00 01 17": warn}}
  - caption: "Both interface fields are 0. softflowd puts the same number in both, the index given as -i N:eth3, and the labs give only the name, so a collector can't tell interfaces apart from these fields."
    mark: {"record 1 of set 1024": {"00 00 00 00 00 00 00 00": muted}}
  - caption: "flowDirection is 0. IANA defines 0 as ingress and 1 as egress, but softflowd 1.1.0 sends 0 for the direction whose source address is the lower number and 1 for the other. 198.51.100.10 is lower than 203.0.113.20, so this record says 0."
    mark: {"record 1 of set 1024": {"00 01": warn}}
  - caption: "0xc744 is 51012 and 0x1451 is 5201: the rest of the key. Then protocol 6 (TCP), flags 0x18 (ACK, PSH), IP version 4."
    mark: {"record 1 of set 1024": {"c7 44 14 51": ok, "06 18 04 00": info}}
  - caption: "Record 2 starts at the next byte, with the addresses swapped: the server's side of the same connection, 110 packets and 5,720 bytes. Nothing marks where one record ends but the template's 50."
    mark: {"record 1 of set 1024": {"06 18 04 00": muted}}
```

The direction and interface fields need care with this exporter. IANA's registry defines `flowDirection` (61) as the direction seen at the observation point, 0 ingress and 1 egress, and `ingressInterface` and `egressInterface` as interface indexes ([IANA IPFIX registry](https://www.iana.org/assignments/ipfix/ipfix.xhtml)).

softflowd 1.1.0 keeps both directions of a conversation in one cache entry and writes it out as two records. It fills `flowDirection` with the record's place in that pair: 0 for the direction whose source address is numerically lower, 1 for the other, and both interface fields with the one index given on its command line ([ipfix.c](https://github.com/irino/softflowd/blob/softflowd-v1.1.0/ipfix.c), `dc[i]->flowDirection = i`; [softflowd.c](https://github.com/irino/softflowd/blob/softflowd-v1.1.0/softflowd.c)). By that code, record 2, the server's side, carries 1, and neither record says ingress or egress. Tell the directions apart by the addresses.

Nothing in a data record says what its bytes mean. Lose the template and these 50 bytes are noise; use the wrong template and they decode into wrong numbers that look plausible. That's why templates are refreshed, below.

```quiz
question: "A collector decodes a data set with the wrong template: one whose fields also add up to 50 bytes, but in another order. What does it show?"
choices:
  - text: "Records with plausible-looking but wrong numbers, and no error"
    correct: true
    why: "Nothing in a data record marks where a field starts. The collector cuts the bytes where the template says, so a different template gives different numbers, and nothing flags them."
  - text: "An error, because each field is tagged with its element number"
    why: "Element numbers are only in the template. A data record is the values packed back to back."
  - text: "The same numbers, because the lengths add up the same"
    why: "The total length matches, but each field is cut at another place. An address read as a counter is just a large number."
```

```quiz
question: "Why does template 1024 give `flowStartMilliseconds` 8 bytes, when an address fits in 4?"
choices:
  - text: "Milliseconds since 1970 are far more than 4 bytes can hold"
    correct: true
    why: "4 bytes hold up to 4,294,967,295, about 50 days of milliseconds. The record's start, 1,798,068,667,045 ms, needs more, so the type is 8 bytes."
  - text: "It holds the start and the end, 4 bytes each"
    why: "The end is a field of its own, `flowEndMilliseconds`, the next 8 bytes."
  - text: "It holds seconds and a fraction of a second"
    why: "That's how some time elements are built (the microsecond and nanosecond ones), but `flowStartMilliseconds` is one whole number of milliseconds."
```

## Information elements in IANA's registry

Every field in a template is a number from IANA's IPFIX registry, and the registry is where to look up what a field counts, in which unit, and when it's reset ([IANA IPFIX registry](https://www.iana.org/assignments/ipfix/ipfix.xhtml); the information model is [RFC 7012](https://www.rfc-editor.org/rfc/rfc7012.html)). 

Why a registry, and not a list in the protocol's RFC? The protocol, RFC 7011, says how elements are carried, not which elements exist: RFC 7012 §1 says the list "is not specified in" RFC 7011. The registry, not any RFC, is the normative reference (RFC 7012 §5).

RFC 7012 calls extending the information model through the registry "a key requirement for IPFIX", and new elements are added by Expert Review, a check by designated experts rather than a new standard (§6). The effect for you: an element defined last year needs no new protocol version, only a collector that has read the registry, or a template that gives the element's length so it can be skipped.

Four that this module uses:

- **`sourceIPv4Address` (8)**, `ipv4Address`: "The IPv4 source address in the IP packet header." A key field.
- **`octetDeltaCount` (1)**, `unsigned64`, a **delta counter**: "The number of octets since the previous report (if any) in incoming packets for this Flow", including "IP header(s) and IP payload". Delta means each record counts only its own stretch: add the records up to get a flow's total, as nfdump did in `flow-primer`.
- **`flowStartMilliseconds` (152)**, `dateTimeMilliseconds`: "The absolute timestamp of the first packet of this Flow." Its partner `flowEndMilliseconds` (153) is the last packet's.
- **`bgpSourceAsNumber` (16)**, `unsigned32`: "The autonomous system (AS) number of the source IP address", or 0 when the path to it is only an unordered AS set. An exporter that has a Border Gateway Protocol (BGP) table can fill it in. softflowd has none and doesn't send it, so in `flow-edge-analysis` the collector, pmacct's `nfacctd`, adds the AS numbers from its own BGP session with `core` ([pmacct QUICKSTART](https://github.com/pmacct/pmacct/blob/master/QUICKSTART), `nfacctd_as: bgp`).

```show
title: Four information elements, as the registry defines them
text: "Number, name, type and kind of value for the four fields this lesson names, from IANA's IPFIX registry."
simplifies: "The registry's descriptions are cut to a few words; see each element's entry for the full text."
scene:
  type: table
  from: "IANA IPFIX registry, Information Elements (read Dec 23, 2026)"
tables:
  "IANA information elements":
    columns: [number, name, type, "kind of value"]
    rows:
      - ["8", sourceIPv4Address, ipv4Address, "key: the source address"]
      - ["1", octetDeltaCount, unsigned64, "bytes since last report"]
      - ["152", flowStartMilliseconds, dateTimeMilliseconds, "first packet, absolute ms"]
      - ["16", bgpSourceAsNumber, unsigned32, "AS of the source address"]
simulate:
  - caption: "The number is what's on the wire: 8 in a template means a source IPv4 address, whatever exporter sent it."
    mark: {"IANA information elements": {"8": ok}}
  - caption: "A delta counter restarts at every report. Three records of one flow add up to the flow; they are not three readings of a running total."
    mark: {"IANA information elements": {"1": info}}
  - caption: "Milliseconds since 1970, so the time needs no knowledge of the exporter's uptime, unlike NetFlow v9's FIRST_SWITCHED."
    mark: {"IANA information elements": {"152": ok}}
  - caption: "The AS is learned from routing, not from the packet. Someone with a BGP table must add it: the exporter, or the collector."
    mark: {"IANA information elements": {"16": warn}}
```

To read an element you don't recognize in a capture, take its number from the template and look it up in the registry. tshark and nfdump already know the registered ones; an element with the enterprise bit set is a vendor's own, documented by that vendor.

```quiz
question: "In the analysis lab, which part of the network fills in each record's AS numbers, and how?"
choices:
  - text: "nfacctd on the collector, from the routes core sends it over BGP"
    correct: true
    why: "softflowd's template has no AS fields. nfacctd peers BGP with core, looks each address up in those routes and adds the AS to the record it stores (`nfacctd_as: bgp`)."
  - text: "softflowd on edge, from FRR's BGP table on the same router"
    why: "softflowd meters packets from libpcap and doesn't read FRR's routes. Its template has no `bgpSourceAsNumber`."
  - text: "The packets themselves carry it in their IP header"
    why: "No IP header field holds an AS number. The AS is learned from routing, which is why someone with a BGP table must add it."
```

## Template refresh over UDP

Over the Stream Control Transmission Protocol (SCTP) or the Transmission Control Protocol (TCP), a template sent once holds until the connection ends, and is sent again on the next one (§8.1). Over UDP there's no connection and no delivery report, so [RFC 7011](https://www.rfc-editor.org/rfc/rfc7011.html) §8.4 sets four rules:

- The exporter "MUST periodically retransmit each active Template at regular intervals", and the interval must be configurable.
- A collector may forget a template that isn't refreshed. If it learns the lifetime from watching the exporter, it should keep each template for at least 3 times the refresh interval.
- **Template withdrawals** are not sent over UDP, and are ignored if received.
- An exporter may reuse a template ID for a different template only after waiting at least 3 times the refresh interval.

These rules exist only because UDP can't say whether a template arrived. RFC 7011 gives no number for the interval: its default settings "are deployment- and application-specific" (§8.4). The trade-off is between bandwidth and blindness: a short interval repeats the same template bytes often, and a long one leaves a restarted collector unable to read anything for longer.

The IETF's evaluation of NetFlow v9 had already noted that a reliable transport would make the periodic resend unnecessary ([RFC 3955](https://www.rfc-editor.org/rfc/rfc3955.html) §5), which is why the SCTP and TCP case needs no such refresh.

softflowd 1.1.0 refreshes by count, not by time: every 16 messages, as `flow-primer` showed in the trial's capture (messages 1 and 17, 37 seconds apart). The worked arithmetic of what a lost template costs follows from that.

```show
title: What the template refresh decides
text: "RFC 7011's UDP rules, and what each means for a collector that starts late or loses the template."
simplifies: "Worked example: a refresh every 16 messages, as softflowd sends, at the trial's rate of about one message every 2.3 seconds."
scene:
  type: table
  from: "RFC 7011 §8.4 and §9.3; softflowd 1.1.0 ipfix.c; rate from the flow trial capture"
tables:
  "templates over UDP":
    columns: [rule, "what it means"]
    rows:
      - ["exporter resends templates", "softflowd: every 16 messages"]
      - ["collector may expire them", "keep ≥ 3 × refresh interval"]
      - ["no withdrawals over UDP", "old IDs expire by time"]
      - ["reuse an ID after 3 × interval", "else records decode wrong"]
      - ["data before template", "may be kept briefly, or lost"]
simulate:
  - caption: "A collector that restarts right after a refresh waits up to 15 messages for the next. At one message every 2.3 seconds that's about 35 seconds; at one a minute, 15 minutes."
    mark: {"templates over UDP": {"exporter resends templates": warn}}
  - caption: "Until then its data sets carry a template ID it doesn't know. RFC 7011 §9.3 says it may keep them for a short time and decode them once the template arrives, or lose them."
    mark: {"templates over UDP": {"data before template": bad}}
  - caption: "If an exporter changed template 1024's fields and reused the ID at once, a collector with the old template would cut records at the wrong places: plausible, wrong numbers."
    mark: {"templates over UDP": {"reuse an ID after 3 × interval": warn}}
  - caption: "A collector that sees refreshes every 37 seconds should keep each template for at least 111 seconds before forgetting it."
    mark: {"templates over UDP": {"collector may expire them": info}}
```

<details class="deeper"><summary>Going deeper: template lifetimes over SCTP and TCP, and withdrawing a template</summary>

Over a connection, templates have a clear life ([RFC 7011](https://www.rfc-editor.org/rfc/rfc7011.html) §8):

- **A template holds for its session.** It's valid from the message that carried it until it's withdrawn or the session ends, inclusive, judged by Export Time (§8.2). The end of the SCTP association or TCP connection withdraws every template in it, and a collector "MUST NOT" use them to decode data in a later session. A reconnecting exporter sends its templates again first.
- **A withdrawal is a template record with no fields.** To retire template 1024, the exporter sends a template set (Set ID 2) holding template ID 1024 with a field count of 0. Template ID 2 with field count 0 withdraws all templates at once, and in an options template set, ID 3 withdraws all options templates (§8.1). After that, the ID may be reused for a different template.
- **Over SCTP, templates go reliably.** Template sets, options template sets and withdrawals may use any stream but must be sent reliably and in order (§8.3). Only data can go partially reliably, so a congested association may lose records, never the templates needed to read the rest.

Over UDP none of this works: a withdrawal could be lost like any datagram, so the RFC forbids sending them and has collectors ignore them (§8.4). Time takes their place: the refresh, and the 3 × interval before an ID may be reused. That's the whole reason for the table above. nfcapd and softflowd in the labs use UDP, so the refresh is the only mechanism you'll see.

</details>

```quiz
question: "An exporter over UDP changes template 1024's fields and starts using the new layout with the same ID at once. What can go wrong at a collector?"
choices:
  - text: "It decodes the new records with the old template it still holds: wrong numbers, no error"
    correct: true
    why: "Over UDP a collector can't be told the old template is gone. If the new template is lost, or arrives after the first new records, the collector reads them with the old one it still holds. That's why RFC 7011 §8.4 makes the exporter wait 3 times the refresh interval before reusing an ID."
  - text: "Nothing: the exporter sends a withdrawal first"
    why: "Withdrawals aren't sent over UDP, and are ignored if they arrive: one could be lost like any datagram."
  - text: "The collector rejects every record until it restarts"
    why: "The collector has no way to see a mismatch. It reads the records with whatever template it holds for that ID."
```

```quiz
question: "An exporter sends IPFIX over TCP. The connection breaks, and the exporter reconnects a minute later. What happens to the templates?"
choices:
  - text: "The old ones ended with the connection; the exporter must send them again on the new one"
    correct: true
    why: "The end of a session withdraws its templates (RFC 7011 §8.1), and a collector must not use them for a later session. The exporter starts the new session with its templates."
  - text: "The collector keeps using the ones from the old connection"
    why: "RFC 7011 §8 forbids it: templates from one session never decode data in another, even with the same IDs."
  - text: "Nothing changes until the exporter's next periodic refresh"
    why: "A periodic refresh, like softflowd's every 16 messages, is the answer to UDP's lack of a session. Over TCP the new session needs its templates before any of its data can be read."
```

## Active and inactive timeouts

A record leaves the cache when its flow expires ([RFC 5470](https://www.rfc-editor.org/rfc/rfc5470.html) §5.1.1), and the record's `flowEndReason` says why. IANA lists the values: **1** idle timeout, **2** active timeout, **3** end of flow detected (such as a TCP FIN), **4** forced end, **5** lack of resources ([IANA IPFIX registry](https://www.iana.org/assignments/ipfix/ipfix.xhtml), "flowEndReason (Value 136)").

- The **idle** (inactive) timeout ends a flow that has gone quiet. Shorter means records sooner for flows that just stop, and more records for traffic with pauses in it: a flow that pauses longer than the timeout comes back as a new flow.
- The **active** timeout cuts a busy flow into records. Shorter means the collector hears sooner and sees the traffic in finer time slices, at the cost of more records. A record's bytes are spread over its whole duration, so the active timeout is also the finest time resolution flow records give you.

softflowd calls the active timeout `maxlife`, default 604,800 seconds, and has idle timeouts per protocol: `tcp` 3,600, `tcp.fin` 300 after both FINs, `udp` 300, `icmp` 300, `general` 3,600; it checks for expired flows every `expint`, 60 seconds ([softflowd manual](https://github.com/irino/softflowd/blob/softflowd-v1.1.0/softflowd.8); the values from `softflowd -h`). The trial shortened them to see the effect in seconds: `maxlife=4`, `tcp=10`, `tcp.fin=1`, `expint=1`.

```show
title: When each record of a transfer reached the collector
text: "The 10-second transfer's data flow, client to server, and one 100-kilobyte iperf3 run afterwards: when each record's traffic happened, and when the record arrived."
simplifies: "Times are UTC seconds after 23:31; only the client-to-server records are shown."
scene:
  type: table
  from: "flow trial Dec 23: softflowd 1.1.0 -t maxlife=4 -t tcp=10 -t tcp.fin=1 -t expint=1, tshark 4.2.2"
tables:
  "records and their timing":
    columns: [record, first packet, last packet, arrived, end reason]
    rows:
      - ["transfer, 1", "02.003", "07.044", "07.048", "2, active timeout"]
      - ["transfer, 2", "07.045", "11.913", "12.938", "1, idle timeout"]
      - ["transfer, 3", "11.914", "12.006", "14.293", "3, end of flow"]
      - ["100 KB run", "14.290", "15.306", "18.513", "3, end of flow"]
simulate:
  - caption: "The first record covers 02.003 to 07.044 and arrives 4 ms after its last packet: the flow passed its 4-second active timeout, and softflowd sent it at once."
    mark: {"records and their timing": {"transfer, 1": ok}}
  - caption: "The second covers the next 4.9 seconds and arrives about a second later, at the next expiry check. Its reason says idle, though the flow was busy."
    mark: {"records and their timing": {"transfer, 2": {end reason: warn}}}
  - caption: "softflowd 1.1.0 sets the reason when a packet updates the flow. Its periodic check cuts the flow at its maximum life without changing that reason, so it stays 1, idle."
    mark: {"records and their timing": {"transfer, 2": {end reason: bad}}}
  - caption: "Both ends sent FIN at 12.006. After the 1-second FIN timeout and the next check, the last record leaves at 14.293, reason 3."
    mark: {"records and their timing": {"transfer, 3": ok}}
  - caption: "A short connection is one record, sent after it ends. Its traffic was over at 15.306; the collector heard at 18.513, 3.2 seconds later. With softflowd's default 300-second FIN timeout it would be 5 minutes."
    mark: {"records and their timing": {"100 KB run": info}}
```

Two lessons from that table. First, the collector always lags the traffic: by up to the active timeout for a long flow, and by the idle or FIN timeout plus the expiry check for a short one. Second, read `flowEndReason` with care: it's what the exporter says, and this exporter says idle for some active cuts. The `flow-edge-timeouts` lab gives you both timeouts as levers and measures records per transfer and the delay to the first record.

```quiz
question: "softflowd runs with a 15-second active timeout, as in `flow-edge-timeouts`. A 90-second transfer runs through it. About how many records does its client-to-server direction make?"
choices:
  - text: "About 6, one about every 16 seconds, the last ending with the transfer"
    correct: true
    why: "The active timeout cuts a busy flow at the first packet that arrives more than 15 whole seconds after the entry began, with no wait for a check (about every 16 seconds in that lab), and starts the entry again, so 90 seconds of traffic come out in about six pieces. Their delta counts add up to the transfer."
  - text: "One, sent when the transfer ends"
    why: "That's what a very long active timeout gives, such as softflowd's default of a week. With 15 seconds the flow is cut while it runs."
  - text: "90, one a second"
    why: "Records are cut by the active timeout, not by the expiry check. A cut made by a packet leaves at once; the check (`expint`) only matters for flows that the timer cuts, such as quiet ones."
```

```quiz
question: "A record of a busy transfer says `flowEndReason` 1, idle timeout, though packets never stopped. With softflowd 1.1.0, what's the likely explanation?"
choices:
  - text: "Its periodic check cut the flow at its maximum life without updating the reason"
    correct: true
    why: "softflowd sets the reason when a packet updates the flow, and the periodic check that enforces `maxlife` leaves it as it was. The record is an active-timeout cut labeled idle."
  - text: "The flow really paused longer than the idle timeout"
    why: "Then the next packet would have started a new flow, and the record's end time would show the gap. Record 2 of the trial ends 1 ms before record 3 starts."
  - text: "The collector misread the field"
    why: "tshark decoded the same byte, 01, straight from the capture. The value is what the exporter sent."
```

## Sampling: packets or flows

Metering every packet costs the exporter time per packet and memory per flow. **Sampling** trades accuracy for cost, and there are two different places to do it:

- **Packet sampling**, before the flow cache: only some packets are metered at all. The techniques are defined in [RFC 5475](https://www.rfc-editor.org/rfc/rfc5475.html), such as systematic count-based sampling (a fixed pattern, such as 1 packet then 9 skipped) and random n-out-of-N. The Packet Sampling (PSAMP) protocol, [RFC 5476](https://www.rfc-editor.org/rfc/rfc5476.html), exports reports about the sampled packets over IPFIX, with options records that describe each selector so the collector can scale up (§6.5.2).
- **Flow selection**, after the cache: every packet is metered, and then only some flow records are kept or sent, such as every nth flow, or those whose key hashes into a range. [RFC 7014](https://www.rfc-editor.org/rfc/rfc7014.html) §3 sets out the difference: flow selection "operates on Complete Flows", so "either all packets of the Flow are kept or" none are.

Why standardize sampling at all? The PSAMP framework gives the motivation as measurement "across multivendor domains", which needs the same selection schemes everywhere and the same way of presenting and reading their results ([RFC 5474](https://www.rfc-editor.org/rfc/rfc5474.html) §1). Its requirements say the selectors must be "simple enough to be implemented ubiquitously at maximal line rate", and that selection must be robust against traffic crafted to "evade selection or overload measurement systems" (§4.1).

That last point is where the two kinds of packet sampling part ways. RFC 5475 warns that systematic sampling "always involves the risk of biasing the results": if a pattern in the traffic matches the pattern of the sampler, the estimate is likely to be biased, and such patterns "might not be known in advance" ([RFC 5475](https://www.rfc-editor.org/rfc/rfc5475.html) §5.1).

Random sampling, it says, can give unbiased estimates, at the cost of generating random numbers (§5.2). sFlow's spec makes the same choice for the same reason: its skip counts are random so that sampling won't synchronize with periodic patterns in the traffic ([sFlow version 5](https://sflow.org/sflow_version_5.txt), Appendix B).

softflowd's `-s N` is packet sampling: it meters one packet in N and says so in its options record. Here is the same kind of 10-second transfer run again with `-s 10`:

```show
title: One transfer, sampled 1 in 10
text: "softflowd's options record announces the sampling, and nfdump multiplies every sampled count by 10."
simplifies: "One run, one transfer; the flow-edge-sampling lab repeats this over many flows of known size."
scene:
  type: table
  from: "flow trial Dec 23: softflowd 1.1.0 -v 10 -s 10, nfcapd and nfdump 1.7.3, iperf3, tshark 4.2.2"
tables:
  "options record, template 256":
    columns: [element, value]
    rows:
      - [samplingPacketInterval, "1"]
      - [samplingPacketSpace, "9"]
      - [selectorAlgorithm, "1, systematic count-based"]
  "what the collector shows":
    columns: [flow, sampled, "nfdump shows", "true"]
    rows:
      - [small connection, "1 pkt, 60 bytes", "10 pkts, 600 bytes", "not measured"]
      - [data connection, "65 pkts", "650 pkts, 23,637,080 B", "25,034,752 B sent"]
simulate:
  - caption: "The options record says: take 1 packet, skip 9, repeat. That's 1 in 10, as a pattern, not at random. nfcapd logged the sampler: packet interval 1, packet space 9."
    mark: {"options record, template 256": {samplingPacketInterval: info, samplingPacketSpace: info}}
  - caption: "The small connection was seen as 1 packet of 60 bytes. nfdump shows 10 packets and 600 bytes: it multiplied by 10, using the options record."
    mark: {"what the collector shows": {small connection: {"nfdump shows": warn}}}
  - caption: "The data connection: 65 sampled packets, scaled to 650 packets and 23,637,080 bytes. iperf3 sent 25,034,752 bytes, so this estimate is 5.6% low, before even counting the headers."
    mark: {"what the collector shows": {data connection: {"nfdump shows": warn, "true": ok}}}
  - caption: "Why so far off? The packets the exporter sees here vary from a few dozen bytes to tens of kilobytes (offload again), so which 1 in 10 it takes matters a lot."
    mark: {"what the collector shows": {data connection: {sampled: bad}}}
```

Scaling up is multiplying, and the error is in which packets happened to be taken. A large flow gives many samples, and its estimate settles close to the truth. A small flow gives few, or none.

As a worked example, take random 1-in-100 sampling and a flow of 10 packets: each packet is missed with probability 0.99, so the whole flow is missed with probability 0.99^10, about 0.90. Nine small flows in ten leave no record at all, and the tenth is scaled up from one packet to 100. That's why sampled flow data answers "who are the big talkers" well and "did this one host ever connect" badly. The `flow-edge-sampling` lab measures it: many small and a few large crafted flows of known size, sampled, scaled back, and compared with the truth.

Two things a collector must get right:

- **Apply the rate.** nfdump did it here because softflowd announced it. A collector that ignores or never receives the options record shows traffic 10, or 1,000, times smaller than the link counters. `flow-troubleshooting` practices tracing a report's numbers back through the hops.
- **Know what was selected.** Packet sampling gives every flow a chance, in proportion to its packets. Flow selection keeps whole flows exactly and drops the others whole, so it can't be scaled the same way.

<details class="deeper"><summary>Going deeper: how the error of a sampled estimate shrinks with the number of samples</summary>

An estimate scaled up from samples is only as good as the number of samples behind it, not the number of packets it stands for. sFlow.org's note on sampling theory works this out for random 1-in-N sampling ([Packet Sampling Basics](https://sflow.org/packetSamplingBasics/index.htm), Phaal and Panchen). If c samples of a kind of traffic were taken out of many more, the estimate's error at 95% confidence is about

$$\text{error} \approx 196 \sqrt{\frac{1}{c}}\ \text{percent}$$

The note's own examples follow it: one packet a second for an hour, sampled at 0.25%, gives about 9 samples and an error of about 65%; the same hour at 1% gives about 36 samples and about 33%. The error depends on the samples alone: quadruple them and it halves, whatever the sampling rate was.

The lab's numbers fit. Each large flow of 20,000 packets at 1 in 10 gave about 2,000 samples, and 196 × √(1/2000) is about 4.4%: all four came within 2.1%. A flow of 5 packets gives half a sample on average, and the formula says nothing useful: its estimate is 0 or 10, as the sampling card showed. The 200 small flows together gave 101 samples, for about 20% by the formula; they came within 1%, lucky but inside the bound.

Two cautions. The formula is for random sampling. softflowd's `-s` is systematic, a fixed count, so a traffic pattern that repeats in step with the count would have the same packet taken from every cycle, and its estimate could be off by far more; mixed traffic from many flows breaks such patterns up. And the formula is for counts of packets. Byte estimates also depend on how much the packet sizes vary, and the trial's single transfer had offloaded packets of very different sizes. Its bytes came out 5.6% low from 65 samples, inside the 24% that 196 × √(1/65) gives even for packets.

</details>

```quiz
question: "softflowd on eth4 runs with `-s 10`. Its options record says `samplingPacketInterval` 1 and `samplingPacketSpace` 9. A flow's record holds 65 sampled packets. What should the collector show?"
choices:
  - text: "650 packets: each packet taken stands for itself and the 9 skipped after it"
    correct: true
    why: "Take 1, skip 9 is a cycle of 10 packets with one metered. The collector multiplies by (1 + 9) / 1 = 10, as nfdump did in the trial."
  - text: "585 packets, 65 × 9"
    why: "9 is the number skipped in each cycle, not the cycle's length. Each cycle is 10 packets, the one taken and the 9 skipped."
  - text: "65 packets: the record already counts what passed"
    why: "Only one packet in ten reached the cache. Shown unscaled, eth4 would look ten times quieter than it was."
```

```quiz
question: "A link is sampled at 1 in 100. Security asks whether one host connected to a given address at all in the last hour. What can the sampled records tell them?"
choices:
  - text: "If a record shows it, yes; if none does, they can't say no"
    correct: true
    why: "A short connection of 10 packets has about a 90% chance of leaving no sample at all at 1 in 100. A missing record is what most small flows look like."
  - text: "A firm no if no record shows it, since sampling is random"
    why: "Random sampling gives every packet the same chance, which for a few packets is a small chance. Absence proves nothing for small flows."
  - text: "The exact number of connections, scaled up by 100"
    why: "Scaling estimates packet and byte totals over many samples. It can't count flows that were never sampled, and a flow's one sample says nothing about how many there were."
```

## Summary

- An IPFIX message is a 16-byte header followed by sets. A set's ID says what it holds: 2 is a template set, 3 an options template set, and 256 or more a data set, read with the template of that number.
- The sequence number counts data records, not messages, so the size of a gap is the number of records that are missing.
- A template lists each field's number and length. A data record is only the values, packed back to back, so the wrong template gives plausible wrong numbers and no error.
- IANA's registry says what a field means, and the template says how many bytes it takes in the record.
- Over UDP an exporter can't know whether a template arrived, so it repeats its templates, and a collector that starts late can't read the data until the next repeat.
- The active timeout cuts a busy flow into records and the idle timeout ends a quiet one, so the collector always hears about traffic after the fact.
- softflowd 1.1.0 fills the direction, interface and end-reason fields in its own way: tell directions apart by the addresses, and read the end reason with care.
- Sampled counts are multiplied by the rate the exporter announces. Large flows come out close to the truth, and most small flows leave no record at all.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Set | A group of records of one kind, with a 4-byte header that gives its ID and length | The message header |
| Observation domain | The part of the exporter whose flows a message reports | The message header |
| Template record | A template ID and a list of field specifiers | A template set: describing a record |
| Field specifier | One field of a template: an information element number and a length | A template set: describing a record |
| Options record | A record about the exporter itself, such as its sampling rate | A template set: describing a record |
| Reduced-size encoding | Sending a number in fewer bytes than its type allows, and saying so in the template | Concepts for this lesson |
| Data record | The values of one flow, in the order and lengths its template gives | A data record, byte by byte |
| Information element | A numbered, named field defined in IANA's IPFIX registry | Information elements in IANA's registry |
| Delta counter | A count since the previous report, so a flow's records add up to its total | Information elements in IANA's registry |
| Template refresh | Sending the templates again at intervals, which UDP makes necessary | Template refresh over UDP |
| Packet sampling | Metering only some packets, before the flow cache | Sampling: packets or flows |
| Flow selection | Metering every packet, then keeping only some of the flow records | Sampling: packets or flows |

## Check your understanding

1. A message starts `00 0a 01 2c`. What version is it, and how long is it?
2. A set header reads `00 02 00 48`. What kind of set is it, and how many bytes does it take, header included?
3. Template 1024 lists `octetDeltaCount` with length 4. IANA says it's unsigned64. Is the exporter breaking the rules? What's the largest value it can send?
4. A data set has length 92, and its template's records are 42 bytes long. How many records does it hold, and what are the other bytes?
5. A collector restarted at 10:00 and shows no records from one exporter until 10:15. What would you check on the exporter, and why does the delay depend on how busy it is?
6. With an active timeout of 60 seconds, a 30-minute backup produces how many records, roughly? With softflowd's default `maxlife`, how many, and when does the first arrive?

## Where you'll see this

- `flow-edge-export`: a capture on the collector's link with the IPFIX preset: the template set first, then data sets.
- `flow-edge-timeouts`: `maxlife` and the idle timeouts as levers; records per transfer and the delay to the first.
- `flow-edge-sampling`: 1-in-N on crafted flows, the options record, and the error per flow size.
- `flow-edge-analysis`: `nfacctd` adding AS numbers that the exporter's template doesn't carry.
- `flow-troubleshooting`: three tickets on a site's flow records, worked hop by hop from the packets to the collectors.

## Implementation notes

- tshark 4.2.2 decodes UDP port 4739 as IPFIX, and 2055 and 9996 as NetFlow, by default (`tshark -G decodes`). For an exporter on another port, add `-d udp.port==<port>,cflow`; `cflow` is the dissector's name, shown as "Cisco NetFlow/IPFIX".
- softflowd 1.1.0 counts down `IPFIX_DEFAULT_TEMPLATE_INTERVAL` (16) messages and then puts every template and the options record in front of the next message's data ([ipfix.c](https://github.com/irino/softflowd/blob/softflowd-v1.1.0/ipfix.c)). The interval isn't a command-line option in 1.1.0; `softflowctl send-template` resets the countdown so the templates go out with the next export (the manual says it's for NetFlow v9, but 1.1.0's source resets the IPFIX countdown too, [softflowd.c](https://github.com/irino/softflowd/blob/softflowd-v1.1.0/softflowd.c)).
- softflowd's `-A milli` chooses `flowStartMilliseconds`; `sec`, `micro` and `nano` choose the other time elements. `-b` sends one record per connection with both directions in it (biflow, IPFIX only).

## Reference

- [RFC 7011](https://www.rfc-editor.org/rfc/rfc7011.html): the IPFIX protocol: Internet Standard 77 (header), records of values described by templates (§3; Introduction), message header and sequence numbers, and what they are for (§3.1), field specifiers and the enterprise bit (§3.2), sets (§3.3), options templates and scope (§3.4.2), reduced-size encoding (§6.2), variable-length elements (§7), template lifetime and withdrawal (§8.1–§8.3), templates over UDP and the interval left to the deployment (§8.4, §9.3), transports (§10)
- [RFC 7012](https://www.rfc-editor.org/rfc/rfc7012.html): the IPFIX information model; the element list kept out of RFC 7011 (§1), the registry's first contents and its place as normative reference (§5, also Introduction), extension by Expert Review (§6)
- [IANA IPFIX registry](https://www.iana.org/assignments/ipfix/ipfix.xhtml): information elements, set IDs, flowEndReason values
- [RFC 5470](https://www.rfc-editor.org/rfc/rfc5470.html): the IPFIX architecture, flow expiration (§5.1.1)
- [RFC 5475](https://www.rfc-editor.org/rfc/rfc5475.html): packet selection techniques, systematic sampling and its risk of bias (§5.1), random sampling (§5.2)
- [RFC 5476](https://www.rfc-editor.org/rfc/rfc5476.html): PSAMP, packet sampling reports over IPFIX
- [RFC 5474](https://www.rfc-editor.org/rfc/rfc5474.html): A Framework for Packet Selection and Reporting (Duffield, ed., March 2009); PSAMP's motivation (§1) and its selection requirements (§4.1) (also Introduction)
- [RFC 3917](https://www.rfc-editor.org/rfc/rfc3917.html): Requirements for IP Flow Information Export; lost records must be indicated and gauged (§6.3.2)
- [RFC 3955](https://www.rfc-editor.org/rfc/rfc3955.html): Evaluation of Candidate Protocols for IPFIX; a reliable transport would end periodic template resends (§5)
- [sFlow version 5](https://sflow.org/sflow_version_5.txt): random skip counts, so sampling doesn't synchronize with the traffic (Appendix B)
- [RFC 7014](https://www.rfc-editor.org/rfc/rfc7014.html): flow selection, and how it differs from packet selection (§3)
- [RFC 5103](https://www.rfc-editor.org/rfc/rfc5103.html): biflows, and enterprise number 29305 for reverse elements (§6.1)
- [Packet Sampling Basics](https://sflow.org/packetSamplingBasics/index.htm) (sFlow.org, Phaal and Panchen): the error of an estimate from c random samples
- [softflowd 1.1.0](https://github.com/irino/softflowd/tree/softflowd-v1.1.0): `softflowd.8`, `ipfix.c` (template interval, options template 256, reverse fields), `softflowd.c` (expiry)
- [pmacct QUICKSTART](https://github.com/pmacct/pmacct/blob/master/QUICKSTART): `nfacctd_as: bgp`, adding AS numbers at the collector
