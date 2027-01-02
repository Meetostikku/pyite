# Writing Suricata rules

## Introduction

**Recap.** `security-detection-mirroring`, the first lab of this series, told where intrusion
detection came from and gave Suricata a copy of the uplink. It records every conversation but judges
none.

**What a rule is and the problem it solves.** A rule is a judgment written down: which packets or
flows to look at, what must match, and what to write when it does. The rules with the best signal
describe what must never happen on *your* network, so this lab writes two of those.

**Where it came from.** The format is older than Suricata. Martin Roesch wrote Snort, an
open-source network intrusion detection system, originally developed in 1998
([Carr, eSecurity Planet, 2007](https://www.esecurityplanet.com/network-security/Snort-Open-Source-Network-Intrusion-Prevention-3681296.htm));
Talos calls him "the creator of Snort"
([Talos timeline](https://blog.talosintelligence.com/a-somewhat-complete-timeline-of-talos-history/)).

Suricata, which the Open Information Security Foundation (OISF) first released in July 2010
([Wikipedia: Suricata](https://en.wikipedia.org/wiki/Suricata_(software))), has a user guide that
keeps a page on how its rules differ from Snort's version 2.9 rules, keyword by keyword
([Suricata: Differences From Snort](https://docs.suricata.io/en/latest/rules/differences-from-snort.html)).

**Where this lab fits.** The second of five labs in the detection series. You write a content rule
for srv1's admin pages and a rule for a synchronize (SYN) scan. `security-detection-tuning`, next,
removes the alerts nobody needs.

## Before you start

- The lab before this one, on mirroring a port to an intrusion detection system (IDS): Suricata reads a copy of the uplink and writes
  events. This lab gives it its first rules.
- How a Transmission Control Protocol (TCP) connection opens, and what a web request asks for.

## Scenario

Suricata, the IDS on sw1's uplink, now records every conversation it
sees there. But it judges none of them. In this lab you write the first two judgments for this
network. Both are about things that should never come from a staff laptop:

- a Hypertext Transfer Protocol (HTTP) request for srv1's admin pages;
- a synchronize (SYN) scan of the server network.

pc2 plays the compromised laptop. The attacks in **Tests** run there, against lab nodes only.

| Node | Role | Address |
|---|---|---|
| `pc1` | monitoring server, checks `/admin/health` every 5 seconds | `192.168.10.10` |
| `pc2` | staff laptop, compromised | `192.168.10.20` |
| `ids` | Suricata on the mirror of sw1's uplink | sensor eth1, management `192.168.30.20` |
| `srv1` | web server, TCP port 80 | `192.168.20.10` |

## Concepts for this lab

### Anatomy of a rule

A Suricata rule is one line: an **action**, a **header** that says which packets or flows it looks
at, and **options** in brackets that say what must match and what to write.

Suricata's language is closely related to that of Snort, an older open-source engine (Introduction).
The differences matter when you borrow a rule. Suricata detects application protocols on any port,
for example, while Snort's HTTP inspection only runs on configured ports, so a rule written for one
engine can match different traffic in the other
([Suricata: Differences From Snort](https://docs.suricata.io/en/latest/rules/differences-from-snort.html)).

```figure
type: header
title: "alert http $HOME_NET any -> 192.168.20.10 80 (msg:...; http.uri; content:\"/admin\"; startswith; sid:1000001; rev:1;)"
fields:
  - {name: Action, bits: 16, value: "alert", about: "alert, pass, drop (IPS only), reject"}
  - {name: Protocol, bits: 16, value: "http", highlight: true, about: "tcp, udp, icmp, ip, or an application protocol: http, dns, tls... An application protocol means the rule sees decoded requests, on any port"}
  - {name: Source, bits: 32, value: "$HOME_NET any", about: "Address and port; $HOME_NET is a variable from suricata.yaml (the private ranges here)"}
  - {name: Direction, bits: 8, value: "->", about: "-> one way, <> both"}
  - {name: Destination, bits: 32, value: "192.168.20.10 80", about: "Address and port"}
  - {name: Options, bits: 64, highlight: true, about: "msg, flow, buffers and content matches, threshold, classtype, sid and rev"}
```

The options that matter most:

| Option | Means |
|---|---|
| `msg:"..."` | the alert's text |
| `flow:established,to_server` | only on a set-up connection, in the client-to-server direction |
| `http.uri; content:"/admin"; startswith;` | in the request's Uniform Resource Locator (URL) path, which Suricata has decoded and normalized, the text `/admin` at the start |
| `flow:stateless; flags:S,12;` | any packet with SYN set, connection or not. Flags after the comma are ignored: here the two bits the documentation calls reserved. Current documentation writes them as `CE`: Congestion Window Reduced (CWR) and Explicit Congestion Notification Echo (ECE) |
| `threshold: type threshold, track by_src, count 8, seconds 10` | alert once for every 8 matches from the same source within 10 seconds |
| `classtype:...` | category and default priority, from classification.config |
| `sid:1000001; rev:1;` | the rule's number and revision; 1000000–1999999 are for local rules |

```show
title: How Suricata reads the admin rule
text: "Step through the rule Task 1 writes, one part at a time, then the alert it writes for pc2's request."
simplifies: "The rule's one line is split into its parts, one per row. The fast.log line is trimmed: its time stamp, classification and priority are cut (…)."
scene:
  - type: table
    from: "security-detection-rules, local.rules and fast.log from Task 1"
  - {type: terminal, host: "root@ids", prompt: "#", from: "security-detection-rules, fast.log after Task 1 (README sample)"}
tables:
  "local.rules, sid 1000001":
    columns: [part, in the rule]
    rows:
      - ["what to do (action)", alert]
      - ["which traffic (protocol)", http]
      - ["from (source)", "$HOME_NET any"]
      - ["to (destination)", "-> 192.168.20.10 80"]
      - ["direction (flow)", "established,to_server"]
      - ["where to look (buffer)", http.uri]
      - ["what to find (content)", "\"/admin\"; startswith"]
      - ["alert text (msg)", LAB srv1 admin page requested]
      - ["category (classtype)", policy-violation]
      - ["rule number (sid, rev)", "1000001, 1"]
simulate:
  - caption: "The header. Only flows from $HOME_NET to 192.168.20.10 port 80 that Suricata has decoded as HTTP are candidates. http means Suricata recognizes HTTP from the traffic itself; the 80 in the header is what limits the rule to srv1's web port."
    mark: {"local.rules, sid 1000001": {"which traffic (protocol)": info, "from (source)": info, "to (destination)": info}}
  - caption: "The flow option. Only the client's direction of an established connection; srv1's responses never match."
    mark: {"local.rules, sid 1000001": {"direction (flow)": info}}
  - caption: "The buffer and the content. In the decoded, normalized request path, /admin at the start: /admin/users matches, /static/admin-logo.png doesn't."
    mark: {"local.rules, sid 1000001": {"where to look (buffer)": info, "what to find (content)": info}}
  - caption: "The rest says what to write: the message, the category (classification.config turns policy-violation into its text and priority), and the rule's number and revision."
    mark: {"local.rules, sid 1000001": {"alert text (msg)": ok, "category (classtype)": ok, "rule number (sid, rev)": ok}}
  - caption: "pc2 requests /admin/users and the alert lands in fast.log: generator 1, sid 1000001, revision 1, the msg, and the flow from pc2 to srv1 port 80. The other three lines are pc1's health check, every 5 seconds: the rule does exactly what it says, and that false positive is the tuning lab's job."
    run:
      cmd: tail -4 /var/log/suricata/fast.log
      out: |
        [1:1000001:1] LAB srv1 admin page requested … {TCP} 192.168.10.10:59772 -> 192.168.20.10:80
        [1:1000001:1] LAB srv1 admin page requested … {TCP} 192.168.10.10:36518 -> 192.168.20.10:80
        [1:1000001:1] LAB srv1 admin page requested … {TCP} 192.168.10.20:36874 -> 192.168.20.10:80
        [1:1000001:1] LAB srv1 admin page requested … {TCP} 192.168.10.10:36528 -> 192.168.20.10:80
      hl: {"192.168.10.20:36874": warn, "192.168.10.10:59772": muted}
```

<details class="deeper"><summary>Going deeper: how content matching works, and why rules stay fast</summary>

A sensor with a large rule set can't afford to try every rule on every packet. Suricata's
documentation (the `suricata.yaml` and prefilter pages) describes three steps:

1. **Grouping.** Rules are divided into groups so that irrelevant ones are skipped: TCP rules are
   never tried on a User Datagram Protocol (UDP) packet. More groups use more memory and usually run faster.
2. **Prefilter.** Each rule contributes one pattern, its *fast pattern*, to a multi-pattern matcher
   (MPM) that searches for all of them at once. By default Suricata picks the "strongest" `content`,
   judging length, how varied its bytes are and which buffer it sits in; the `fast_pattern` keyword
   overrides the choice.
3. **Full inspection.** Only rules whose fast pattern matched are checked option by option.

Suricata's own matcher for step 2 searches for all the patterns at once (the Aho-Corasick algorithm, at the end of this fold). Its author's notes
give the trade-off: heavy on memory, but it performs well
([Suricata source, util-mpm-ac.c](https://github.com/OISF/suricata/blob/master/src/util-mpm-ac.c)).
On x86-64 the documentation recommends Hyperscan instead, for best performance.

So the content you choose decides the cost: a rare, distinctive string makes a rule cheap, and a
common one makes it run often. Suricata's engine analysis (`rules-fast-pattern: yes`) logs which
content it chose for each rule.

A **sticky buffer** such as `http.uri` sets which decoded field the following `content` keywords
look in, as in the table above.

**The pattern matcher.** The matcher's classic algorithm dates from 1975. Alfred V. Aho and Margaret
J. Corasick published it in June 1975 in the Communications of the Association for Computing
Machinery (ACM), as "Efficient string matching: An aid to bibliographic search", for finding many
keywords in one pass over a text ([Aho and Corasick, 1975](https://doi.org/10.1145/360825.360855)).
Suricata's own Aho-Corasick matcher cites that paper in its source
([Suricata source, util-mpm-ac.c](https://github.com/OISF/suricata/blob/master/src/util-mpm-ac.c)).
</details>

### Write rules for your network

Public rule sets (Emerging Threats, vendor feeds) describe known attacks everywhere. The rules
with the best signal are about *your* network: what must never happen here. "A staff laptop asks
for srv1's admin pages" is never a false alarm on the network that has only an admin Virtual LAN (VLAN) allowed
there. Write those first; they're short, cheap and precise.

<details class="deeper"><summary>Going deeper: actions, state across packets, and testing a rule</summary>

When several rules match, Suricata processes them by action priority, not file order. The default
`action-order` in `suricata.yaml` is `pass`, `drop`, `reject`, `alert`, so a `pass` rule silences
alerts for traffic you've decided is fine wherever it sits in the file. `drop` and the `reject`
family act on packets only when Suricata runs inline as an Intrusion Prevention System (IPS); in IPS
mode any reject also drops.

Some attacks only show across several requests. **flowbits** let one rule set a named flag on the
flow and another test it. The documentation's pattern:

```text
alert http any any -> any any (msg:"User1 logged in"; content:"user1"; flowbits:set,user1; flowbits:noalert; sid:2;)
alert http any any -> any any (msg:"User1 or User2 logged in"; content:"login"; flowbits:isset,user1|user2; sid:1;)
```

The first rule marks the flow without alerting; the second alerts only on flows already marked.
</details>

## Part 1 — A content rule

In this Part you write a rule that alerts on requests for admin pages. Step through two requests meeting it:

```show
title: The admin rule meets two requests
text: "Simulated, until Task 1 makes it real. Run Test your defense: pc2 requests srv1's admin page to watch the real copies of both requests reach ids."
live: {link: "ids:eth1", filter: "HTTP", match: "GET", label: "copy", color: "#7048e8"}
simulate:
  - caption: pc2 requests /admin/users on srv1. The uplink copy reaches ids; Suricata decodes the HTTP request and the rule's http.uri matches /admin.
    send:
      - {path: [pc2, sw1, r1, srv1], label: "GET /admin/users", color: "#c92a2a"}
      - {from: sw1, to: ids, label: "copy: alert 1000001", color: "#7048e8", at: 0.7}
  - caption: pc1's health check, /admin/health, matches too. That one is expected traffic; the tuning lab deals with it.
    send:
      - {path: [pc1, sw1, r1, srv1], label: "GET /admin/health", color: "#e8590c"}
      - {from: sw1, to: ids, label: "copy: alert 1000001", color: "#7048e8", at: 0.7}
```

**Predict.** The rule matches `/admin` at the start of the path. Which of pc1's and pc2's requests
will alert: only pc2's, or both?

**Task 1.** Write the first rule to `/etc/suricata/rules/local.rules` and ask Suricata to reload
its rules (the `USR2` signal) without restarting:

```bash on:ids
cat > /etc/suricata/rules/local.rules <<'RULES'
alert http $HOME_NET any -> 192.168.20.10 80 (msg:"LAB srv1 admin page requested"; flow:established,to_server; http.uri; content:"/admin"; startswith; classtype:policy-violation; sid:1000001; rev:1;)
RULES
kill -USR2 $(cat /var/run/suricata.pid)
sleep 2; tail -4 /var/log/suricata/suricata.log
```

```text
[467 - Suricata-Main] 2026-12-07 16:36:35 Info: detect: 1 rule files processed. 1 rules successfully loaded, 0 rules failed, 0
[467 - Suricata-Main] 2026-12-07 16:36:35 Info: threshold-config: Threshold config parsed: 0 rule(s) found
[467 - Suricata-Main] 2026-12-07 16:36:35 Info: detect: 1 signatures processed. 0 are IP-only rules, 0 are inspecting packet payload, 1 inspect application layer, 0 are decoder event only
[467 - Suricata-Main] 2026-12-07 16:36:35 Notice: detect: rule reload complete
```

Run **Test your defense: pc2 requests srv1's admin page** in **Tests**, then `tail -4 /var/log/suricata/fast.log`:

```text
12/07/2026-04:46:52.464799  [**] [1:1000001:1] LAB srv1 admin page requested [**] [Classification: Potential Corporate Privacy Violation] [Priority: 1] {TCP} 192.168.10.10:59772 -> 192.168.20.10:80
12/07/2026-04:46:57.468173  [**] [1:1000001:1] LAB srv1 admin page requested [**] [Classification: Potential Corporate Privacy Violation] [Priority: 1] {TCP} 192.168.10.10:36518 -> 192.168.20.10:80
12/07/2026-04:46:58.264809  [**] [1:1000001:1] LAB srv1 admin page requested [**] [Classification: Potential Corporate Privacy Violation] [Priority: 1] {TCP} 192.168.10.20:36874 -> 192.168.20.10:80
12/07/2026-04:47:02.472132  [**] [1:1000001:1] LAB srv1 admin page requested [**] [Classification: Potential Corporate Privacy Violation] [Priority: 1] {TCP} 192.168.10.10:36528 -> 192.168.20.10:80
```

The reload takes a moment; the `sleep 2` lets it finish before `tail` reads the log.

### What happened

`fast.log` has one line per alert: time, `[generator:sid:rev]`, message, classification, priority,
and the flow's source address and port, then the destination.

pc2's request is there, and so is pc1's health check, every 5 seconds. The answer to the Predict is
both. The rule does exactly what it says, and the network has one legitimate client of `/admin`.
That's a **false positive**: a correct match on traffic that's fine. It'll fire 17,000 times a day,
and the tuning lab removes it.

Notice what the protocol does. Because it is `http`, Suricata finds HTTP by looking at the traffic,
not at the port, so only the header's `80` limits the rule to srv1's web port. With `any` there, it
would match the same request on port 8080 too. And `startswith` keeps `/static/admin-logo.png` from
matching.

```quiz
question: "Why does the rule use http.uri with content:\"/admin\" rather than content:\"/admin\" on the raw TCP payload?"
choices:
  - text: "http.uri is the decoded, normalized request path, so it matches only the URL, and encoded tricks like /%61dmin still match"
    correct: true
    why: "Suricata decodes percent-encoding and normalizes the path before the http.uri buffer is inspected."
  - text: "The raw payload is encrypted"
    why: "This is plain HTTP; the payload isn't encrypted. The buffer just makes the match precise."
  - text: "Suricata can't inspect TCP payloads"
    why: "It can, with content on the stream; it would also match /admin anywhere, such as in a header."
```

## Part 2 — A scan rule

### The problem

A port scan is many small attempts, none of them suspicious alone: one SYN to port 22 is what every
Secure Shell (SSH) client sends. The signal is the **pattern**: one source, many SYNs, a short time.

```show
title: A threshold turns a pattern into one alert
text: "The rule counts SYNs per source and alerts on the 8th within 10 seconds. Run Test your defense: pc2 scans srv1 to watch the real SYNs reach the sensor port."
live: {link: "ids:eth1", filter: "TCP", match: "SYN", label: "SYN copy", color: "#7048e8"}
simulate:
  - caption: pc2 sends SYNs to srv1 ports 21, 22, 23... Each matches flags:S. The counter for source 192.168.10.20 climbs, and nothing is written yet.
    send:
      - {path: [pc2, sw1, r1, srv1], label: "SYN :21", color: "#c92a2a"}
      - {path: [pc2, sw1, r1, srv1], label: "SYN :22", color: "#c92a2a", at: 0.3}
      - {path: [pc2, sw1, r1, srv1], label: "SYN :23", color: "#c92a2a", at: 0.6}
  - caption: The 8th SYN within 10 seconds reaches the count, and Suricata writes one alert. The 9th to 12th start a new count and don't reach 8.
    send:
      - {path: [pc2, sw1, r1, srv1], label: "SYN :443", color: "#c92a2a", pdu: {proto: TCP SYN, Source: "192.168.10.20:40002", Destination: "192.168.20.10:443", Flags: S, Count by_src: 8 of 8 in 10 s}}
      - {from: sw1, to: ids, label: "copy: alert 1000002", color: "#7048e8", at: 0.7}
```

**Predict.** The scan sends 12 SYNs. With `count 8, seconds 10`, how many alerts?

**Task 2.** Add a SYN scan rule with a threshold, and reload:

```bash on:ids
cat >> /etc/suricata/rules/local.rules <<'RULES'
alert tcp $HOME_NET any -> 192.168.20.0/24 any (msg:"LAB SYN scan of the server network"; flow:stateless; flags:S,12; threshold: type threshold, track by_src, count 8, seconds 10; classtype:attempted-recon; sid:1000002; rev:1;)
RULES
kill -USR2 $(cat /var/run/suricata.pid)
```

Run **Test your defense: pc2 scans srv1**, then look at the alert in fast.log and in eve.json:

```bash on:ids
grep 1000002 /var/log/suricata/fast.log | tail -1
jq -c 'select(.event_type=="alert" and .alert.signature_id==1000002)' /var/log/suricata/eve.json | tail -1
```

```vendors
junos:
  cmd: show security idp attack table
  doc: https://networkingdocs.hpe.com/documentation/software/junos-es/junos-es93/junos-es-swcmdref/show-security-idp-attack-table.html
```

```text
12/07/2026-04:48:21.959111  [**] [1:1000002:1] LAB SYN scan of the server network [**] [Classification: Attempted Information Leak] [Priority: 2] {TCP} 192.168.10.20:40002 -> 192.168.20.10:443
{"timestamp":"2026-12-07T04:48:21.959111+0000","flow_id":1586077935935903,"in_iface":"eth1","event_type":"alert","src_ip":"192.168.10.20","src_port":40002,"dest_ip":"192.168.20.10","dest_port":443,"proto":"TCP","pkt_src":"wire/pcap","alert":{"action":"allowed","gid":1,"signature_id":1000002,"rev":1,"signature":"LAB SYN scan of the server network","category":"Attempted Information Leak","severity":2},"direction":"to_server","flow":{"pkts_toserver":1,"pkts_toclient":0,"bytes_toserver":54,"bytes_toclient":0,"start":"2026-12-07T04:48:21.959111+0000","src_ip":"192.168.10.20","dest_ip":"192.168.20.10","src_port":40002,"dest_port":443}}
```

### What happened

One alert for 12 SYNs: the answer to the Predict. It fired on the 8th SYN, to port 443, so the
alert names only that port. The earlier seven are in the count, not the line.

The eve.json version carries the same facts as fields: `src_ip`, `alert.signature_id`, and
`alert.action: allowed`, because an IDS can't block. It also has the `flow_id`, which joins it to
the flow event for that packet.

`flow:stateless` matters: the scan's SYNs never complete a handshake, so a rule that waited for an
established flow would never see them. And `track by_src` keeps one counter per source address, so
eight different laptops each opening one connection don't add up to a "scan".

```quiz
question: "The scan rule alerts once for 12 SYNs. What does the alert line tell you about the scan?"
choices:
  - text: "The source and the packet that reached the threshold; the other ports are only in the flow records"
    correct: true
    why: "The alert describes the one packet that made the count; flow and packet logs hold the rest."
  - text: "All 12 destination ports, listed in the alert"
    why: "An alert names one packet; the threshold counts the others but doesn't list them."
  - text: "Nothing about the source, because a threshold hides it"
    why: "track by_src counts per source, and the alert shows that source."
```

## Summary

- A rule has an action, a header that picks the traffic, and options that say what must match and what
  to write.
- An application protocol in the header means Suricata recognizes it from the traffic itself, on any
  port. Only the port in the header limits the rule.
- A buffer such as the decoded request path makes a match precise. The same text in the raw payload
  would match anywhere.
- You wrote a rule for srv1's admin pages. It caught pc2 and also pc1's health check, a false
  positive.
- A scan is a pattern, not a packet. A threshold counts matches per source and alerts once when the
  count is reached.
- Your scan rule gave one alert for 12 SYNs. The alert names only the packet that reached the
  threshold.
- The rules with the best signal say what must never happen on your own network.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Action | what Suricata does on a match: alert, pass, drop or reject | Anatomy of a rule |
| Header | the protocol, addresses, ports and direction a rule looks at | Anatomy of a rule |
| Options | what must match, and what to write in the alert | Anatomy of a rule |
| Sticky buffer | a decoded field that the next content matches look in | How content matching works, and why rules stay fast (fold) |
| Signature ID and revision | a rule's number and its version | Anatomy of a rule |
| Fast pattern | the one string per rule that is searched for first, in all rules at once | How content matching works, and why rules stay fast (fold) |
| False positive | a correct match on traffic that's fine | Part 1 — A content rule |
| Threshold | a count of matches in a period that must be reached before an alert | Part 2 — A scan rule |
| SYN scan | many connection attempts from one source in a short time | Part 2 — A scan rule |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check security-detection-rules
```

## Security lens

- A rule set nobody reviews rots: keep `rev` up to date, keep a comment on why each local rule
  exists, and keep rules in version control.
- Thresholds are an evasion target: a scanner that sends seven SYNs every 11 seconds never trips
  this rule. Choose numbers from what your network does, and accept that slow scans need
  flow-based analysis over hours.
- An `alert` on an IDS is a question, not an answer: always look at the flow, and at what the host
  did next.

## Further consideration

1. Write, on paper, a rule for "any host on the camera network opens a TCP connection to the staff
   network". Which header and which flow option do you need, and why might it be better as a
   firewall log rule?
2. A public rule set alerts on a vulnerability in a web server you don't run. Is that alert a false
   positive, and what would you do with the rule?
3. The admin rule matches `/admin` at the start of the path. What would change if you dropped
   `startswith`, and which harmless requests in this network could then match?

## Reference

- [Suricata user guide: rules format](https://docs.suricata.io/en/latest/rules/intro.html): action, header, options (Concepts); actions, reject in IPS mode (fold)
- [Suricata user guide: HTTP keywords](https://docs.suricata.io/en/latest/rules/http-keywords.html): `http.uri`, normalization (Part 1)
- [Suricata user guide: thresholding keywords](https://docs.suricata.io/en/latest/rules/thresholding.html): `threshold`, `track by_src` (Part 2)
- [Suricata user guide: Prefiltering keywords](https://docs.suricata.io/en/latest/rules/prefilter-keywords.html): fast pattern selection and the MPM (fold)
- [Suricata user guide: suricata.yaml](https://docs.suricata.io/en/latest/configuration/suricata-yaml.html): rule grouping, MPM, `action-order` (fold)
- [Suricata user guide: Flow keywords](https://docs.suricata.io/en/latest/rules/flow-keywords.html): `flowbits` (fold)
- [Suricata user guide: Header keywords](https://docs.suricata.io/en/latest/rules/header-keywords.html): `tcp.flags` and its ignore mask (Concepts)
- [Jeffrey Carr, "Snort: Open Source Network Intrusion Prevention", eSecurity Planet, June 2007](https://www.esecurityplanet.com/network-security/Snort-Open-Source-Network-Intrusion-Prevention-3681296.htm): Snort "originally developed in 1998" by Martin Roesch; no month or release date given (Introduction)
- [Talos: a somewhat complete timeline of Talos history](https://blog.talosintelligence.com/a-somewhat-complete-timeline-of-talos-history/): "2001: Martin Roesch, the creator of Snort, founds Sourcefire" (Introduction)
- [Wikipedia: Suricata (software)](https://en.wikipedia.org/wiki/Suricata_(software)): developed by the Open Information Security Foundation, first standard release July 2010 (Introduction)
- [Suricata user guide: Differences From Snort](https://docs.suricata.io/en/latest/rules/differences-from-snort.html): Snort 2.9 as the reference, port-agnostic protocol detection (Concepts, Introduction)
- Alfred V. Aho and Margaret J. Corasick, "Efficient string matching: An aid to bibliographic search", Communications of the Association for Computing Machinery 18(6), June 1975 ([DOI link](https://doi.org/10.1145/360825.360855)) (fold)
- [Suricata source, src/util-mpm-ac.c](https://github.com/OISF/suricata/blob/master/src/util-mpm-ac.c): the Aho-Corasick matcher, its citation of the paper, heavy on memory but fast (fold)
- [Suricata user guide: rule reloads](https://docs.suricata.io/en/latest/rule-management/rule-reload.html): `kill -USR2` (Part 1)
