# Steering by the TLS server name

## Introduction

**Where the series is.** `apps-steer-dns-sets` gave `br1` a Software as a Service (SaaS) class filled from
its own resolver's answers. That works only for lookups that reach the resolver, and `apps-primer` showed
how encrypted lookups go around it.

**What this lab does.** It reads the name from the connection itself. A Transport Layer Security (TLS) client
names the server it wants in the first message of its handshake, the ClientHello, in the Server Name
Indication (SNI), and that message is not encrypted. Suricata, beside the edge, reads the name without
decrypting anything, and the edge turns its verdict into a path.

**Where it came from.** The server name extension was first defined in Request for Comments (RFC) 3546, "TLS
Extensions", in June 2003, so that one address could host many sites. `apps-primer`, in its section on the
TLS server name, tells that story.

**Where this lab fits.** It is the third of six labs in the `apps-steer` series of `sdwan-apps`, after
`apps-steer-dns-sets`. `apps-steer-breakout` then sends the class it completes out of the branch.

## Before you start

- `apps-steer-dns-sets`: the set `saas_v4`, filled from `br1`'s resolver, and the SaaS class (mark `0x20`,
  table 200).
- `apps-primer`, the section on the Transport Layer Security (TLS) server name: what the Server Name
  Indication (SNI) is, and why it arrives after a flow's first packets.
- `security-detection-rules`, in `security`: how a Suricata rule is written.

## Scenario

The SaaS class works for the video and payroll apps. The documents app, `docs.example`, still goes the slow
way. The set never learns its address: the browsers at the branch look that name up with their own Domain Name
System (DNS) over Hypertext Transfer Protocol Secure (HTTPS), or DoH, resolver, which sends the lookup inside encrypted web traffic, so `br1`'s dnsmasq never sees the lookup. In `apps-steer-dns-sets` you saw `saas_v4`
without `192.0.2.26`.

But every connection to `docs.example` still says its name, in the clear (unencrypted), in the first message of its TLS handshake, the ClientHello. The branch has a classifier for that: `ids`, a small Linux box beside `br1` running Suricata, the
open-source intrusion detection system (IDS). It is connected to `br1`'s `eth4` (`10.1.9.0/30`).

| Node | Role here |
|---|---|
| `br1` | copies its staff Local Area Network (LAN) traffic to `ids`, and keeps a set of server addresses that `ids` fills |
| `ids` | reads the copy with Suricata; turns a rule's verdict into "add this address to that set" |
| `pc1` | opens `https://docs.example/` every few seconds, at an address its browser learned elsewhere |

## Concepts for this lab

### The server name, without decrypting

The name is there for the server's sake, not the network's. As RFC 6066 puts it, TLS "does not provide a mechanism for a client to tell a server the name of the server it is contacting", and clients
may want to provide it "to facilitate secure connections to servers that host multiple 'virtual' servers at a single underlying network address"
([RFC 6066 §3](https://www.rfc-editor.org/rfc/rfc6066.html#section-3)). A classifier reading it is a side effect of that design, and it lasts only as long as the name stays in the clear.

RFC 6066 §3 defines the `server_name` extension a TLS client may put in its ClientHello: "the fully qualified
DNS hostname of the server, as understood by the client".

In TLS 1.3, everything the server sends after its
ServerHello is encrypted (RFC 8446 §1.2), but the ClientHello itself isn't, so a classifier on the path can
read the name and nothing else. Suricata's `tls.sni` keyword matches it: on the lab's Suricata 8.0.8,
`suricata --list-keywords=tls.sni` describes it as a "sticky buffer to match specifically and only on the TLS SNI buffer". A **sticky buffer** names one part of the traffic, and the keywords after it in the rule
apply to that part only
([Suricata: Rules Format](https://docs.suricata.io/en/suricata-8.0.8/rules/intro.html)).

```text
alert tls $HOME_NET any -> $EXTERNAL_NET 443 (msg:"steer: docs.example by server name"; tls.sni; content:"docs.example"; startswith; endswith; nocase; metadata:steer sni_v4; sid:1000101; rev:1;)
```

| Part | Meaning |
|---|---|
| `alert tls` | write an alert event for a TLS flow that matches (it never blocks anything) |
| `$HOME_NET any -> $EXTERNAL_NET 443` | from the company's addresses to any outside address, port 443 |
| `tls.sni; content:"docs.example"; startswith; endswith; nocase` | the server name is exactly `docs.example`, in any case (without `startswith`, `evil-docs.example` would match) |
| `metadata:steer sni_v4` | a label carried into the alert: which set the server belongs in |
| `sid:1000101; rev:1` | the rule's own number and version; Suricata's manual points to sidallocation.org for reserved ranges, which keeps 1000000–1999999 for local rules |

### Two ways from a verdict to a mark

A Suricata verdict is a line in its event log, `eve.json`. Making it a path needs one more step, and a trial
for this lab ran both ways:

| Way | How | Where it fits |
|---|---|---|
| **inline** | Suricata sits in the forwarding path in netfilter queue mode (`-q 0`); its `nfq_set_mark` keyword sets a mark on the packet, and an nftables rule copies it into the flow's ct mark | only on the box that forwards the traffic: the trial marked flows `0x20` this way |
| **beside the edge** | Suricata reads a copy of the traffic; a small helper follows `eve.json` and tells the edge to add the server's address to a set | any edge, even one without Suricata |

`br1`'s router image has no Suricata, so this lab uses the second way. `br1` copies its staff LAN traffic to
`eth4` with `tc`'s `mirred` action (`tc-mirred(8)`: "mirror" sends a copy and lets the original go on).
`ids` runs Suricata on that copy. Its helper `sni-learn` sends `add sni_v4 192.0.2.26` over User Datagram
Protocol (UDP) to `br1`'s helper `sni-sets`, which takes such lines from `10.1.9.2` only, and only for the
sets it was told about.

### The name comes late

The ClientHello comes after the Transmission Control Protocol (TCP) handshake: synchronize (SYN) from the
client, SYN-ACK from the server, acknowledgment (ACK) from the client. So it is the client's third packet at
the earliest, the flow's fourth counting both directions. (TCP Fast Open, RFC 7413, lets a client that has
talked to the server before put data in its SYN; nothing in this lab uses it.)

Suricata's verdict comes later
still: in a run of this lab, the alert's `flow` counts gave `"pkts_toserver":4,"pkts_toclient":3`, 17 ms after
the flow's first packet. By the time anyone reads the name, the connection already has a path.

So the
verdict can't move *this* connection; it names the server for the *next* ones. That is the set from the
`apps-primer` lesson, filled from SNI instead of from DNS.

## Part 1: Suricata names the server

```show
title: A copy of the LAN, read by Suricata
text: Step through br1 copying pc1's connection to ids, and Suricata reading the server name.
simulate:
  - caption: pc1 opens a TLS connection to docs.example at 192.0.2.26. br1 forwards it as before, the default way through head office.
    send:
      - {path: [pc1, br1, mpls, hq, inet, docs], label: "SYN", color: "#868e96"}
  - caption: Every packet in and out of br1's eth1 is also copied to eth4, where ids listens. The copy goes nowhere else.
    send:
      - {from: br1, to: ids, label: "copy", color: "#868e96"}
  - caption: Among the copies is the ClientHello. Suricata reads its server_name, docs.example, and the rule matches. Nothing is decrypted.
    ports: {ids:eth1: {text: "SNI docs.example", tone: ok}}
    send:
      - {from: br1, to: ids, label: "ClientHello SNI docs.example", color: "#1971c2", pdu: {proto: "TLS ClientHello", server_name: "docs.example"}}
```

**Predict.** Suricata reads only a copy. If it stops, what happens to `pc1`'s connections?

**Task 1.** On `br1`, copy the staff LAN port both ways to `eth4`:

```bash on:br1
tc qdisc add dev eth1 clsact
tc filter add dev eth1 ingress matchall action mirred egress mirror dev eth4
tc filter add dev eth1 egress matchall action mirred egress mirror dev eth4
```

| Part | Meaning |
|---|---|
| `qdisc add dev eth1 clsact` | a hook on `eth1` where filters can act on packets coming in and going out |
| `ingress` / `egress` | the packets `eth1` receives from the LAN / sends to it: both directions of every flow |
| `matchall` | every packet |
| `action mirred egress mirror dev eth4` | send a copy out of `eth4`, and let the original continue |

On `ids`, write the rule and start Suricata on the copy:

```bash on:ids
cat > /etc/suricata/rules/steer.rules <<'EOF'
alert tls $HOME_NET any -> $EXTERNAL_NET 443 (msg:"steer: docs.example by server name"; tls.sni; content:"docs.example"; startswith; endswith; nocase; metadata:steer sni_v4; sid:1000101; rev:1;)
EOF
suricata -c /etc/suricata/suricata.yaml -S /etc/suricata/rules/steer.rules --af-packet=eth1 -k none -D
```

| Option | Meaning |
|---|---|
| `-S /etc/suricata/rules/steer.rules` | load only this rule file |
| `--af-packet=eth1` | read packets from `eth1` with Linux's packet sockets |
| `-k none` | don't check checksums: packets copied from inside a router may not have them filled in yet, and Suricata would ignore them |
| `-D` | run in the background |

Give it 15 seconds to start, then:

```bash on:ids
grep '"event_type":"alert"' /var/log/suricata/eve.json | tail -1
```

```text
{"timestamp":"2026-12-24T07:14:35.798556+0000","flow_id":1096713617329842,"in_iface":"eth1","event_type":"alert","src_ip":"10.1.0.10","src_port":42586,"dest_ip":"192.0.2.26","dest_port":443,"proto":"TCP","pkt_src":"wire/pcap","tx_id":0,"alert":{"action":"allowed","gid":1,"signature_id":1000101,"rev":1,"signature":"steer: docs.example by server name","category":"","severity":3,"metadata":{"steer":["sni_v4"]}},"tls":{"sni":"docs.example","version":"TLS 1.3"},"app_proto":"tls","direction":"to_server","flow":{"pkts_toserver":4,"pkts_toclient":3,"bytes_toserver":789,"bytes_toclient":1593,"start":"2026-12-24T07:14:35.714100+0000","src_ip":"10.1.0.10","dest_ip":"192.0.2.26","src_port":42586,"dest_port":443}}
```

### What happened

The alert names the server (`"sni":"docs.example"`), the version (`TLS 1.3`) and the rule's label
(`"metadata":{"steer":["sni_v4"]}`). Look at `flow`: when the rule matched, the client had sent 4 packets and
the server 3, and the alert's timestamp is 84 ms after the flow's `start`. In this lab's runs the gap was
between 6 and 84 ms. Those first packets had long since left.

The answer to the Predict: nothing. Suricata reads a copy, so if it stops, the connections carry on, and only
the classification stops. That is the safer arrangement for steering: a classifier beside the path can fail
without taking the branch down.

```quiz
question: "Why does the rule say startswith and endswith around docs.example?"
choices:
  - text: "So the server name must be exactly docs.example, and not a longer name that contains it"
    correct: true
    why: "content alone matches anywhere in the buffer: evil-docs.example or docs.example.attacker.example would match too."
  - text: "Because the server name is encrypted at both ends"
    why: "The server name is sent in the clear in the ClientHello; that is why Suricata can read it."
  - text: "So the rule matches only the first packet"
    why: "These keywords are about where in the buffer the content sits, not which packet."
```

## Part 2: from a verdict to the SaaS class

```show
title: The verdict names the server for next time
text: Step through ids telling br1 about docs.example, and the next connection being classified.
simulate:
  - caption: sni-learn reads the alert in eve.json and sends "add sni_v4 192.0.2.26" to br1's sni-sets, which checks the sender and the set name.
    send:
      - {from: ids, to: br1, label: "add sni_v4 192.0.2.26", color: "#1971c2"}
    ports: {br1:eth4: {text: "sni_v4 += 192.0.2.26", tone: ok}}
  - caption: "The connection that taught it keeps its path: its conntrack entry was made without a mark."
    send:
      - {path: [pc1, br1, mpls, hq, inet, docs], label: "first connection", color: "#868e96"}
  - caption: The next connection to 192.0.2.26 is new and its destination is in sni_v4, so it is the SaaS class from its first packet.
    ports: {br1:eth1: {text: "ct mark 0x20", tone: ok}}
    send:
      - {path: [pc1, br1, inet, hq, inet, docs], label: "SaaS · wgi", color: "#2b8a3e"}
```

**Task 2.** On `br1`, make the set and its rule, then let `ids` fill it:

```bash on:br1
nft add set inet steer sni_v4 '{ type ipv4_addr; flags timeout; timeout 10m; }'
nft add rule inet steer classify iifname "eth1" ct state new ip daddr @sni_v4 ct mark set 0x20 counter
echo sni_v4 > /etc/sni-sets.conf
sni-sets start
```

```bash on:ids
sni-learn start
```

After a few of `pc1`'s visits:

```bash on:ids
sni-learn status
```

```text
running
07:12:50 following /var/log/suricata/eve.json
07:12:54 docs.example 192.0.2.26 -> sni_v4 (verdict 6 ms after the flow's first packet; sent 0.05 s after it)
07:12:59 docs.example 192.0.2.26 -> sni_v4 (verdict 28 ms after the flow's first packet; sent 0.10 s after it)
```

```bash on:br1
nft list set inet steer sni_v4
nft list chain inet steer classify | grep sni_v4
```

```text
table inet steer {
	set sni_v4 {
		type ipv4_addr
		timeout 10m
		elements = { 192.0.2.26 expires 9m45s96ms }
	}
}
		iifname "eth1" ct state new ip daddr @sni_v4 ct mark set 0x00000020 counter packets 3 bytes 180
```

The counter counts first packets only (`ct state new`): three connections so far have started in the SaaS
class. `conntrack -L -p tcp -d 192.0.2.26 --dport 443` lists both kinds: the entries from before the address
was in the set end in `mark=0`, the newer ones in `mark=32`.

### What happened

The first connections to `docs.example` started before the address was in the set, and they finished on the
default path. The later ones are the SaaS class from their first packet. The whole delay from
the ClientHello to the set was a tenth of a second here, but the delay that matters is "one connection": the
one that taught the edge always goes the default way.

The set's `expires` says 9 minutes 45 seconds although `sni-learn` sent the same address again five seconds
later: adding an element that is already there doesn't restart its timer. After 10 minutes the address goes,
one connection goes the default way again, and its verdict puts the address back.

`sni_v4` also shares a weakness with `saas_v4`: it holds an address, not a name. Any other site on
`192.0.2.26` would now be in the SaaS class too.

```quiz
question: "pc1 starts using Encrypted Client Hello (ECH, RFC 9849) for docs.example, with a provider's shared front name in the outer ClientHello. What does this lab's rule see?"
choices:
  - text: "The front name, so the rule for docs.example no longer matches"
    correct: true
    why: "With ECH the readable server_name is the public_name of the client-facing server. The real name is inside the encrypted inner ClientHello."
  - text: "docs.example, because Suricata decrypts the inner ClientHello"
    why: "Suricata in this lab decrypts nothing, and the inner ClientHello is encrypted to the server's key."
  - text: "Nothing changes: SNI is always sent in the clear"
    why: "That is exactly what ECH changes; apps-primer covers it."
```

## Summary

- A TLS client names the server it wants in its ClientHello, in the clear, so a classifier on the path can read the name without decrypting anything.
- You copied the staff LAN's traffic to Suricata with tc. The classifier sits beside the path, so if it stops, connections carry on and only the classification stops.
- The rule matches the whole server name. Without the match at the start and the end, a longer name that contains it would match too.
- A verdict is only a line in a log. A helper turned it into an address in a set on the edge, and the class rule matched that set.
- The name comes after the TCP handshake, so the connection that taught the edge keeps the default way, and the next one is in the SaaS class from its first packet.
- The set holds an address, not a name: any other site at that address is in the class too.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| SNI (Server Name Indication) | The name of the server the client wants, carried in the ClientHello's server_name extension | The server name, without decrypting |
| ClientHello | The first message of a TLS handshake, sent by the client and not encrypted | The server name, without decrypting |
| Sticky buffer | A rule keyword that names one part of the traffic for the keywords after it | The server name, without decrypting |
| Verdict | The classifier's finding about a flow, here an alert line in Suricata's event log | Two ways from a verdict to a mark |
| Inline | The classifier sits in the forwarding path and marks packets itself | Two ways from a verdict to a mark |
| Beside the edge | The classifier reads a copy of the traffic and tells the edge what it found | Two ways from a verdict to a mark |
| Mirroring | Sending a copy of every packet out of another port while the original goes on | Two ways from a verdict to a mark |

## Verify

```console
labctl check apps-steer-sni
```

## Security lens

- The classifier reads every TLS server name at the branch, and `eve.json` keeps them per laptop: a record of
  who used what. Keep only what steering needs: this lab's rule alerts on one name, and in service you would
  turn off Suricata's per-flow TLS events (the `tls` type under `eve-log` in `suricata.yaml`) and keep only the
  alerts.
- `sni-sets` lets another box change `br1`'s classification, so it listens only on the `ids` link, takes
  lines only from `10.1.9.2`, and only for named sets. It still trusts `ids` completely: anyone who can send
  packets from that address can add addresses to the class. In service, protect the link (or the messages).
- The server name is the client's claim. A program that wants the SaaS path can write any name in its
  ClientHello; `firewall-reading-next-generation` covers what that means for security decisions. For steering,
  the cost of a false name is a path, which is why a name is good enough here and not for a firewall's allow
  rule.

## Further consideration

1. Suricata also parses QUIC (its name began as Quick UDP Internet Connections), the encrypted transport under
   Hypertext Transfer Protocol (HTTP) version 3.

   In a run of this lab on Dec 25, on the lab's earlier Suricata 7.0.7, `pc1` sent the sample client Initial packet
   of RFC 9001 Appendix A.2 to `docs.example`'s address on UDP port 443, and Suricata's `quic` event named
   the server (`"sni":"example.com"`). A `tls.sni` rule on QUIC, however, was refused ("can't set rule app
   proto to tls: already set to quic").

   Where would `sni-learn` have to read QUIC's server names from, and how
   else could you make sure laptops at the branch use TCP for `docs.example`?
2. The first connection to a new server always goes the default way. For a video call that is the whole
   call. What could the classifier learn ahead of time, and from where?

## Reference

- [RFC 6066 §3](https://www.rfc-editor.org/rfc/rfc6066.html#section-3): the `server_name` extension, why TLS needed it: many virtual servers at one address (Concepts)
- [RFC 3546](https://www.rfc-editor.org/rfc/rfc3546.html): Transport Layer Security (TLS) Extensions (Blake-Wilson, Nystrom, Hopwood, Mikkelsen and Wright, June 2003), the first definition of the server name extension (Introduction)
- [RFC 8446 §1.2](https://www.rfc-editor.org/rfc/rfc8446.html#section-1.2): what TLS 1.3 encrypts (Concepts)
- [RFC 7413](https://www.rfc-editor.org/rfc/rfc7413.html): TCP Fast Open, data in the SYN (Concepts)
- [RFC 9849](https://www.rfc-editor.org/rfc/rfc9849.html): Encrypted Client Hello (Part 2 quiz)
- [Suricata 8.0.8: Rules Format](https://docs.suricata.io/en/suricata-8.0.8/rules/intro.html): what a sticky buffer is (Concepts)
- [Suricata 8.0.8: TLS keywords](https://docs.suricata.io/en/suricata-8.0.8/rules/tls-keywords.html#tls-sni): `tls.sni` (Concepts, Task 1)
- [Suricata 8.0.8: meta keywords](https://docs.suricata.io/en/suricata-8.0.8/rules/meta.html): `metadata`, `sid`, `rev` (Concepts)
- [sidallocation.org](https://sidallocation.org/): signature ID ranges, 1000000–1999999 reserved for local use (Concepts)
- [Suricata 8.0.8: command line options](https://docs.suricata.io/en/suricata-8.0.8/command-line-options.html): `-k`, `-S`, `--af-packet`, `-q` (Task 1)
- [Suricata 8.0.8: EVE JSON output](https://docs.suricata.io/en/suricata-8.0.8/output/eve/eve-json-output.html): alert and TLS events (Task 1, Security lens)
- [tc-mirred(8)](https://man7.org/linux/man-pages/man8/tc-mirred.8.html): mirroring packets to another interface (Task 1)
- Trial T6, Dec 24: inline with `nfq_set_mark` and beside the edge with `eve.json`; the verdict came at the client's fourth packet, 6 to 84 ms after the flow's first (Concepts, Part 1)
- [RFC 9001 Appendix A.2](https://www.rfc-editor.org/rfc/rfc9001.html#appendix-A.2): the sample QUIC client Initial, server name `example.com` (Further consideration)
- Lab run on Dec 25: the alert's packet counts, and Suricata 7.0.7's `quic` event and `tls.sni` refusal for that packet (Concepts, Further consideration)
- Lab runs on Dec 24: the alert, `sni-learn`, set and conntrack outputs above
