# Inline IPS: Suricata on NFQUEUE, fail modes and TLS by name

## Introduction

**What the problem is.** A firewall's rules read addresses and ports. An attack can ride inside a
connection the policy rightly allows, such as a web request to a public server, and only the content
shows it. An **intrusion prevention system (IPS)** reads that content in the path of the traffic and
drops what matches an attack, which brings two new questions: what it should trust, and what happens
to the traffic when it stops.

**Where it came from.** `firewall-reading-inspection` tells where intrusion detection and
prevention came from and what a sensor can miss. On Linux, the way a firewall hands packets to a
program for a verdict is the queue, NFQUEUE. The library
behind the queue was written by Harald Welte. It is part of a system that deprecates an older
mechanism, ip_queue, and needs a kernel from Linux 2.6.14 on
([libnetfilter_queue](https://www.netfilter.org/projects/libnetfilter_queue/)).

**Where this lab fits.** This is the fourth lab of the `inspection` series. It keeps fw1's tables from
`firewall-inspection-state` and `firewall-inspection-synproxy` and adds Suricata inline for the
demilitarized zone (DMZ). The last lab, `firewall-inspection-transparent`, puts an IPS on a bridge
instead.

## Before you start

- `firewall-inspection-state` and `firewall-inspection-synproxy`: fw1's tables so far.
- `firewall-reading-inspection`: Intrusion Detection System (IDS) and Intrusion Prevention System
  (IPS), fail open and fail closed.
- `security-detection-rules`, if you haven't written Suricata rules before; `security-detection-mirroring` for Suricata as a passive IDS.

## Scenario

fw1's policy lets the guest local area network (LAN) reach web on port 80, because the public site must
be reachable from everywhere. Last night someone on the guest LAN asked web for `/../../etc/passwd`. nftables can't
see inside the Hypertext Transfer Protocol (HTTP); Suricata can.

You put Suricata inline for the demilitarized zone (DMZ), which means in the path of its traffic. You trust one
internal job that looks like an attack, decide what happens when Suricata stops, and filter
Transport Layer Security (TLS) by name without decrypting anything.

| Node | Interface | Address | Role |
|---|---|---|---|
| `client` | eth1 | `192.168.10.10/24` | a staff PC |
| `attacker` | eth1 | `192.168.11.10/24` | the guest machine |
| `fw1` | eth1 / eth2 / eth4 / eth3 | `10.0.1.1/31`, `192.168.20.1`, `192.168.21.1`, `10.0.2.0/31` | firewall, now with Suricata 8.0.8 |
| `web` | eth1 | `192.168.20.10/24` | HTTP 80; HTTP Secure (HTTPS) 443 as www.example.net and admin.example.net |
| `srv1` | eth1 | `192.168.30.10/24` | runs a nightly link checker against web |

## Concepts for this lab

### NFQUEUE: the kernel asks a program

The nftables `queue` statement takes a packet out of the kernel's path and hands it, through the
nfnetlink_queue interface, to the program reading that queue number. The program answers with a
verdict for each packet: accept or drop. Suricata in NFQUEUE mode (`-q 0`) is such a program. It
reassembles each Transmission Control Protocol (TCP) stream, parses HTTP and TLS, runs its rules, and
returns the verdict.

Why hand packets to a program at all? The project page doesn't say. The effect is that the parsing
of HTTP or TLS runs outside the kernel, so a parser that crashes stops a program, not the kernel.
The cost is the trip: every packet leaves the kernel's path, waits, and comes back.

The rule that feeds the queue has four parts, and each answers a question you should be able to
answer for your own network: when does inspection run, on which traffic, who reads it, and what if
nobody does?

| Piece | Meaning |
|---|---|
| `priority filter + 10` | runs after fw1's policy (priority `filter`), so only packets the policy accepted are inspected |
| `oifname { "eth2", "eth4" }` and `iifname { … }` | both directions of every DMZ flow; Suricata needs both to follow a stream |
| `queue num 0` | hand the packet to the reader of queue 0 |
| `bypass` | if nothing reads the queue, accept the packet instead of dropping it |

Suricata's own documentation gives the same rule with `priority 10` and `queue`; `bypass` is in
its "fanout,bypass" example.

### What inline costs

Every queued packet waits for Suricata. In our runs, a small page through the queue took about
0.7–1.5 ms (`curl` `time_total`), against 0.4–0.8 ms with the queue rule removed: roughly double.
Suricata itself used about 100 megabytes (MB) of memory on fw1 with the image's default
configuration.

What do you get for that delay? A sensor beside the path only watches.

Watching has two limits, which Thomas Ptacek and
Timothy Newsham showed in 1998. A passive sensor can't be sure the server will treat
a packet the way the sensor did, and if the sensor is crashed or overloaded, the attack goes on as
if it weren't there: it always fails open ([Ptacek and Newsham, 1998,
§2](https://insecure.org/stf/secnet_ids/secnet_ids.html)). An inline IPS can stop the packet it
doubts, and it gives you a choice the sensor never had: what happens to traffic when inspection
stops. Part 2 makes that choice on purpose.

## Part 1 — Suricata inline for the DMZ

### The rule

A Suricata rule is an action, a header and options. HTTP rules can look at the request's Uniform
Resource Identifier (URI) in two buffers (Suricata 8.0.8 documentation, "http.uri and http.uri.raw"):

| Buffer | Holds | A rule for `../` in it, against `/../../etc/passwd` |
|---|---|---|
| `http.uri` | the URI after Suricata normalizes it | missed the request in our run |
| `http.uri.raw` | the URI exactly as the client sent it | matched |

So the drop rule reads the raw buffer:

```text
drop http any any -> 192.168.20.10 80 (msg:"FW1 path traversal to web"; flow:established,to_server; http.uri.raw; content:"../"; classtype:web-application-attack; sid:1000101; rev:1;)
```

`flow:established,to_server` limits it to requests; `sid` is the rule's number (local rules use
1000000 and up); `rev` its version.

```show
title: A packet's trip through Suricata
text: Simulated. The policy decides first; Suricata adds a second opinion about the content.
start:
  ports:
    fw1:eth2: {text: "queue 0", tone: info}
simulate:
  - caption: client's request reaches fw1. The policy (priority filter) accepts it; it's allowed HTTP to web.
    send:
      - {path: [client, ra, fw1], label: "GET /", color: "#1c7ed6"}
  - caption: The fw1_ips chain (filter + 10) queues it. Suricata parses the HTTP request, no rule matches, and it returns accept.
    ports: {fw1:eth2: {text: "verdict: accept", tone: ok}}
    send:
      - {path: [fw1, web], label: "GET /", color: "#2b8a3e"}
  - caption: The attacker's request for /../../etc/passwd is queued too. A drop rule matches, Suricata returns drop, and the flow is dropped from then on.
    send:
      - {path: [attacker, ra, fw1], label: "GET /../..", color: "#c92a2a", drop: "Suricata drop"}
    ports: {fw1:eth2: {text: "verdict: drop", tone: bad}}
```

**Task 1.** Start Suricata on queue 0 with that rule, and queue the DMZ's flows. Write the rule file,
copy the image's `suricata.yaml` to `ips.yaml` with JA4 (Part 3) turned on, start Suricata as a
daemon and wait for "Engine started", then load:

```bash on:fw1
sed -e 's/^\( *\)# ja4: off/\1ja4: on/' -e 's/^\( *\)#ja4-fingerprints: auto/\1ja4-fingerprints: yes/' /etc/suricata/suricata.yaml > /etc/suricata/ips.yaml
mkdir -p /etc/suricata/rules
echo 'drop http any any -> 192.168.20.10 80 (msg:"FW1 path traversal to web"; flow:established,to_server; http.uri.raw; content:"../"; classtype:web-application-attack; sid:1000101; rev:1;)' > /etc/suricata/rules/fw1.rules
suricata -c /etc/suricata/ips.yaml -q 0 -S /etc/suricata/rules/fw1.rules -D
tail -f /var/log/suricata/suricata.log
```

Press Ctrl+C once you see "Engine started". `-S` loads only that rule file; `-D` runs it in the
background. Then queue both directions of the DMZ's traffic:

```bash on:fw1
cat > /etc/fw1/ips.nft <<'NFT'
table inet fw1_ips
delete table inet fw1_ips
table inet fw1_ips {
  chain forward {
    type filter hook forward priority filter + 10; policy accept;
    oifname { "eth2", "eth4" } counter queue num 0
    iifname { "eth2", "eth4" } counter queue num 0
  }
}
NFT
nft -f /etc/fw1/ips.nft
```

Run **Test your defense: path traversal on web**, then **fw1: Suricata alerts**:

```text
[Drop] [**] [1:1000101:1] FW1 path traversal to web [**] [Classification: Web Application Attack] [Priority: 1] {TCP} 192.168.11.10:… -> 192.168.20.10:80
```

The attacker's `curl` prints `HTTP 000`: no answer. In `/var/log/suricata/eve.json` the alert's
`action` is `blocked`.

Something else stopped too. client's status feed to web, opened before Suricata started, went quiet:
on client, `ss -tni state established '( dport = :9000 )'` showed its segments retransmitted, and
Suricata's `/var/log/suricata/stats.log` counted `ips.drop_reason.stream_midstream` and `flow_drop`.
Suricata picked that session up in the middle, without its handshake, and in IPS mode its default
policy for such flows is to drop them (Suricata 8.0.8, "Exception Policies": with midstream pick-up
disabled, the IPS default is drop-flow).

The feed recovers when client opens a new connection.
Starting an inline IPS cuts every long-lived session through it; plan it like a firewall change.

```quiz
question: "Why does the queue rule run at priority filter + 10, not before the policy?"
choices:
  - text: "So Suricata inspects only what the policy already allows, and the policy's drops cost nothing"
    correct: true
    why: "Packets the policy drops never reach the queue; Suricata's time goes to traffic that would otherwise get through."
  - text: "Suricata can't read packets before conntrack has seen them"
    why: "conntrack runs at priority -200, well before both; the order is a design choice."
  - text: "nftables allows queue only in the last chain"
    why: "queue works in any base chain at any priority."
```

## Part 2 — Trust and failure

### A pass rule

srv1's nightly link checker requests the links in web's pages as written, including relative ones
such as `/docs/../index.html`. Since Task 1 it gets `HTTP 000`. A `pass` rule stops inspection of
that traffic; Suricata applies actions in the order pass, drop, reject, alert (its default
`action-order`), so a pass wins over a drop for the same packet.

### Fail open or fail closed

When Suricata stops, the queue has no reader. Without `bypass` every queued packet is dropped (fail
closed); with `bypass` the kernel accepts them (fail open). We measured both: with `bypass`, `curl`
to web returned 200 with Suricata stopped; without it, `HTTP 000`. Neither is always right. It's a
decision per zone, and it belongs in writing.

```show
title: "Suricata stops: two queues, two outcomes"
text: Simulated. The policy still filters either way; what changes is the content check.
start:
  ports:
    fw1:eth2: {text: "dmz: bypass", tone: warn}
    fw1:eth3: {text: "servers: no bypass", tone: info}
simulate:
  - caption: Suricata crashes. The DMZ's queue has bypass, so the kernel accepts its packets; the public site stays up, uninspected.
    send:
      - {path: [client, ra, fw1, web], label: "GET /", color: "#e8590c"}
  - caption: A queue without bypass drops everything until Suricata is back. Nothing reaches the payroll servers uninspected, and nothing reaches them at all.
    send:
      - {path: [client, ra, fw1], label: "to srv1", color: "#c92a2a", drop: "no reader"}
```

**Task 2.** Trust the link checker, and decide the fail mode. Add the pass rule at the top of the
rule file and reload the rules without a restart (`SIGUSR2`):

```bash on:fw1
sed -i '1i pass http 192.168.30.10 any -> 192.168.20.10 80 (msg:"FW1 srv1 link checker is trusted"; sid:1000102; rev:1;)' /etc/suricata/rules/fw1.rules
kill -USR2 $(cat /var/run/suricata.pid)
```

Write `/root/ips/fail-mode.txt` with one line per zone, `dmz:` and `servers:`, each `open` or
`closed` and a reason. Then make the DMZ's queue rules match your `dmz:` line: add `bypass` after
`queue num 0` for open, leave it out for closed, and load `/etc/fw1/ips.nft` again.

```bash on:fw1
mkdir -p /root/ips
cat > /root/ips/fail-mode.txt <<'TXT'
dmz: open      the public site must stay up; an IPS outage leaves the firewall's policy in place
servers: closed  the payroll database: no packet reaches it uninspected
TXT
```

The check reads your file and your rules; either choice passes when they agree. Test it: stop
Suricata (`pkill -x Suricata-Main`), run **client fetches web**, then start it again with the same
`suricata` command as in Task 1.

### What happened

Run **srv1's link checker**: `HTTP 200`. The attacker's traversal is still dropped, because the pass
rule's header names srv1 only. A pass rule is an exception like any firewall rule: it should name
one source, one destination and one service. The `servers:` line has no queue yet in this lab, but
the decision is written before the zone is.

```quiz
question: "The DMZ fails open. Suricata is stopped and the attacker retries the traversal. What answers?"
choices:
  - text: "web: the policy allows HTTP from the guest LAN, and nothing inspects it while Suricata is down"
    correct: true
    why: "Bypass accepts queued packets. The policy still applies, but it never looked at URIs."
  - text: "fw1 drops it: bypass applies only to established flows"
    why: "bypass applies to every packet sent to a queue with no reader."
  - text: "Nothing: the kernel keeps the packets until Suricata returns"
    why: "The queue isn't a buffer for that; with bypass the kernel accepts at once, without it drops."
```

## Part 3 — TLS by name and by fingerprint

### What a firewall can read in TLS

TLS encrypts the application data, and in TLS 1.3 everything after the ServerHello, the server's first
message (Request for Comments, RFC, 8446 §1.2). The client's first message, the ClientHello, is still clear text: it carries the Server Name
Indication (SNI), the name the client wants, and the client's lists of ciphers and extensions.

The name is there for the server's sake, not the firewall's. One address can host many sites, and
TLS gave a client no way to tell the server which one it was contacting. The extension fills that
gap ([RFC 6066 §3](https://www.rfc-editor.org/rfc/rfc6066.html#section-3)). Firewalls that filter on it
are reading a field meant for someone else. The client writes the field, so it can write anything
there. It may also one day be hidden: Encrypted Client Hello exists to encrypt it.

| Suricata keyword | Reads |
|---|---|
| `tls.sni` | the SNI name, as a sticky buffer for `content` |
| `ja4.hash` | the JA4 fingerprint of the ClientHello (needs JA4 support: `ja4-fingerprints: yes`, or left unset and a loaded rule uses JA4) |

JA4 (by FoxIO) writes a ClientHello as three parts, `a_b_c`: `t13d1811h2` style metadata (TCP, TLS
1.3, SNI present, number of ciphers and extensions, first application protocol), then truncated
SHA-256 hashes of the sorted cipher list and of the sorted extensions. Sorting makes it stable when
browsers shuffle extension order. In our runs, `curl` on client gave
`t13d3012h2_1d37bd780c83_882d495ac381` and the attacker's Python `ssl` client gave
`t13d171100_ab0a1bf427ad_8e6e362c5eac`.

```show
title: The ClientHello is read, not decrypted
text: Run HTTPS to both names while this card is live.
live:
  link: fw1:eth2
  filter: HTTP
```

```show
title: What Suricata wrote down from two ClientHellos
text: "fw1's TLS events after Task 3, from www handshakes by client's curl and by the attacker's Python client."
simplifies: "The command's path /var/log/suricata/, its 2>/dev/null and the closing | tail -6 are cut (…); the two lines are the ones our run printed for www.example.net."
scene: {type: terminal, host: "fw1", prompt: "#", from: "firewall-inspection-ips, Task 3: Suricata eve.json on fw1 (this README)"}
simulate:
  - caption: "client's curl asked for www.example.net. Suricata read the name the client wants (the SNI) and a fingerprint of its hello (JA4) from the clear-text ClientHello. Nothing was decrypted."
    run:
      cmd: 'jq -c ''select(.event_type=="tls") | {src: .src_ip, sni: .tls.sni, ja4: .tls.ja4}'' …/eve.json'
      out: '{"src":"192.168.10.10","sni":"www.example.net","ja4":"t13d3012h2_1d37bd780c83_882d495ac381"}'
      hl: {'"sni":"www.example.net"': info, "t13d3012h2_1d37bd780c83_882d495ac381": info}
  - caption: "The attacker's Python client, from 192.168.11.10, asked for the same name. Only the fingerprint differs: that is what rule 1000104 alerts on. It names a TLS library, not a person, so it is a lead, not proof."
    run:
      cmd: ""
      out: '{"src":"192.168.11.10","sni":"www.example.net","ja4":"t13d171100_ab0a1bf427ad_8e6e362c5eac"}'
      hl: {"t13d171100_ab0a1bf427ad_8e6e362c5eac": warn}
```

**Predict.** Both names resolve to `192.168.20.10:443`. What can fw1 use to tell them apart?

**Task 3.** Drop handshakes naming the admin portal, and alert when the scripted client's fingerprint shows up:

```bash on:fw1
cat >> /etc/suricata/rules/fw1.rules <<'RULES'
drop tls any any -> 192.168.20.10 443 (msg:"FW1 TLS to the admin portal name"; tls.sni; content:"admin.example.net"; nocase; sid:1000103; rev:1;)
alert tls any any -> any any (msg:"FW1 Python ssl client (JA4)"; ja4.hash; content:"t13d171100_ab0a1bf427ad_8e6e362c5eac"; sid:1000104; rev:1;)
RULES
kill -USR2 $(cat /var/run/suricata.pid)
```

Run **HTTPS to both names** (www: 200, admin: 000), **Test your defense: a scripted TLS client**, then **fw1: TLS
handshakes Suricata saw**:

```text
{"src":"192.168.10.10","sni":"www.example.net","ja4":"t13d3012h2_1d37bd780c83_882d495ac381"}
{"src":"192.168.11.10","sni":"www.example.net","ja4":"t13d171100_ab0a1bf427ad_8e6e362c5eac"}
```

### What happened

Same address, same port; the name in the ClientHello decided. The JA4 rule only alerts. A
fingerprint names a TLS library, not a person, and the same Python on a staff laptop has the same
JA4, so treat it as a lead, not proof. Neither rule saw the page or the password: nothing was
decrypted. A client can put a misleading SNI in its ClientHello, and with TLS Encrypted Client Hello
(ECH, RFC 9849) the real name is encrypted; `firewall-reading-next-generation` goes on from here.

```quiz
question: "A user sets SNI to www.example.net but then asks for admin pages inside the encrypted session. What does the SNI rule do?"
choices:
  - text: "Nothing: it only sees the name in the ClientHello, not the requests inside"
    correct: true
    why: "Without decryption, the requests are encrypted. web's own name-based routing is what has to refuse them."
  - text: "Drops the session when the first admin page is requested"
    why: "Suricata can't read encrypted HTTP requests."
  - text: "Drops it, because the certificate says admin.example.net"
    why: "In TLS 1.3 the certificate is encrypted too."
```

## Security lens

- An inline IPS is now part of the path: its outages, memory and latency are the network's. Decide
  fail open or closed per zone, write the reason down, and test it, as Task 2 does.
- A pass rule is a hole that Suricata won't look into. Name the source, destination and port, and
  review it like a firewall rule.
- Match what the attacker can't change easily: `http.uri.raw` for traversal, not a buffer that
  normalization rewrites.
- SNI and JA4 are clues a client controls. Use them to block known-bad names and spot unusual tools,
  not to identify users.

## Summary

- The kernel hands each packet of the DMZ's flows to Suricata and waits for its verdict. The queue comes after the policy, so only traffic the policy allowed is inspected.
- You blocked a path-traversal request that the firewall's rules could not see. The rule reads the address as the client sent it, because the cleaned-up version had lost the attack.
- Starting an inline IPS cuts the sessions already open through it, so plan it like a firewall change.
- A pass rule takes traffic out of inspection. You kept it to one source, one destination and one service.
- When Suricata stops, the queue either drops everything or lets it pass uninspected. That is a decision for each zone, written down and then tested.
- The name a client asks for in its first TLS message is readable, so you blocked one site by name without decrypting anything.
- Inspection costs time: a small page took roughly twice as long through the queue in our runs.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Queue | Takes a packet out of the kernel's path and hands it to a program | NFQUEUE: the kernel asks a program |
| Verdict | The program's answer for a packet: accept or drop | NFQUEUE: the kernel asks a program |
| Bypass | The queue option that accepts packets when no program reads the queue | NFQUEUE: the kernel asks a program |
| Normalized and raw URI | The requested address after Suricata cleans it up, and exactly as the client sent it | Part 1 — Suricata inline for the DMZ |
| Pass rule | A rule that stops inspection of the traffic it matches | Part 2 — Trust and failure |
| Fail closed | With no reader, every queued packet is dropped | Part 2 — Trust and failure |
| Fail open | With no reader, the kernel accepts the packets uninspected | Part 2 — Trust and failure |
| ClientHello | The client's first TLS message, still in clear text | Part 3 — TLS by name and by fingerprint |
| Server Name Indication (SNI) | The field in the ClientHello with the name the client wants | Part 3 — TLS by name and by fingerprint |
| JA4 fingerprint | A short code made from the ClientHello that names a TLS library, not a person | Part 3 — TLS by name and by fingerprint |

## Verify

```console
labctl check firewall-inspection-ips
```

## Further consideration

1. Suricata here inspects the DMZ only. What would you change to inspect srv1's zone too, and what
   happens to the servers' latency budget?
2. The DMZ fails open. Which logs or alerts would tell the security team that it has, and how fast?

## Reference

- [Suricata 8.0.8: Setting up IPS/inline for Linux](https://docs.suricata.io/en/suricata-8.0.8/ips/setting-up-ipsinline-for-linux.html): NFQUEUE with nftables, priority, `queue` and `bypass` (Concepts, Parts 1–2)
- [Suricata 8.0.8: HTTP keywords](https://docs.suricata.io/en/suricata-8.0.8/rules/http-keywords.html): `http.uri` and `http.uri.raw` (Part 1)
- [Suricata 8.0.8: Rules format](https://docs.suricata.io/en/suricata-8.0.8/rules/intro.html): actions, header, `sid`, `rev`, `pass` (Parts 1–2)
- [Suricata 8.0.8: Exception Policies](https://docs.suricata.io/en/suricata-8.0.8/configuration/exception-policies.html): midstream flows in IPS mode, drop-flow (Part 1)
- [Suricata 8.0.8: suricata.yaml](https://docs.suricata.io/en/suricata-8.0.8/configuration/suricata-yaml.html): `action-order` (Part 2)
- [Suricata 8.0.8: TLS keywords](https://docs.suricata.io/en/suricata-8.0.8/rules/tls-keywords.html): `tls.sni` (Part 3)
- [Suricata 8.0.8: JA3 and JA4 keywords](https://docs.suricata.io/en/suricata-8.0.8/rules/ja-keywords.html): `ja4.hash`, enabling `ja4-fingerprints` (Part 3)
- [FoxIO JA4+](https://github.com/FoxIO-LLC/ja4): the JA4 format and why it sorts (Part 3)
- [RFC 8446 §1.2](https://www.rfc-editor.org/rfc/rfc8446.html#section-1.2): TLS 1.3 encrypts handshake messages after the ServerHello (Part 3)
- [RFC 9849](https://www.rfc-editor.org/rfc/rfc9849.html): TLS Encrypted Client Hello (Part 3)
- [nft(8)](https://www.netfilter.org/projects/nftables/manpage.html): the `queue` statement and `bypass` (Part 1)
- [netfilter.org: libnetfilter_queue](https://www.netfilter.org/projects/libnetfilter_queue/): what it deprecates, the kernel it needs and its author (Introduction)
- Thomas H. Ptacek and Timothy N. Newsham, ["Insertion, Evasion, and Denial of Service: Eluding Network Intrusion Detection"](https://insecure.org/stf/secnet_ids/secnet_ids.html), Secure Networks, Inc., January 1998: §2, the limits of passive inspection, fail-open and fail-closed (Concepts)
- [RFC 6066 §3](https://www.rfc-editor.org/rfc/rfc6066.html#section-3): Server Name Indication and the problem it solves (Part 3)
