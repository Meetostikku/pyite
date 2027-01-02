# Scoping and segmenting a cardholder data environment

## Introduction

**What it is, and the problem it solves.** The Payment Card Industry Data Security Standard (PCI DSS)
protects card data, and its requirements apply to every system that is **in scope**. Scoping is
deciding which systems those are. Segmentation is the network design that keeps the list short. On
a flat network, where every computer can reach every other, everything is in scope; "Concepts for
this lab" explains why, and the lab shows how a firewall shrinks the answer.

**Where it came from.** The standard comes from an industry body, not a government. The PCI Security Standards Council, founded by five card brands, writes and maintains the standards but does not enforce them; whether a shop must comply is decided by the payment brands and acquirers, the banks that accept card payments for merchants ([PCI SSC, About us](https://www.pcisecuritystandards.org/about_us/)).

The Council "was founded in 2006 by American Express, Discover, JCB International, MasterCard and Visa Inc." ([PCI SSC, About us](https://www.pcisecuritystandards.org/about_us/)). `compliance-reading-pci` tells the rest of the standard's story: what is on a card, the 12 requirements, and how a business proves it complies.

**Where this lab fits.** It is the hands-on half of the module's card-data pair, after the
`compliance-reading-pci` reading, and it builds on the nftables rules of `compliance-controls-boundary`.
Next, `compliance-reading-pii` widens the view from card numbers to all personal data.

## Before you start

- `compliance-reading-pci`: cardholder data, the 12 requirements, the Cardholder Data Environment (CDE) and the scoping categories, in depth. The Concepts below recall what this lab uses.
- `security-firewalls-zones` (22-security) and `compliance-controls-boundary`: nftables tables, chains and rules, a drop policy, and connection tracking for replies.

## Scenario

A small shop takes card payments. Its till, `pos1`, sends each payment to the payment server `pay1`. `pay1` passes it on to the **acquirer**, the bank that processes the shop's card payments, on the Internet. The manager's office computer, `office1`, browses the web and pulls a daily sales report from `pay1`. Everything hangs off one firewall, `fw1`, which today filters nothing.

The shop must comply with PCI DSS. The first question its assessor will ask is: which of your systems are in scope? You will answer it from the traffic, shrink the answer with segmentation, and prove the result.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `fw1` | Linux (Debian 13, systemd) | the shop's router and firewall | `eth1` `203.0.113.1/24` (Internet), `eth2` `192.168.20.1/24` (payment server), `eth3` `192.168.21.1/24` (tills), `eth4` `192.168.30.1/24` (office) |
| `pay1` | Linux (Debian 13, systemd) | payment server: payment service on Transmission Control Protocol (TCP) port 8443 with Transport Layer Security (TLS), sales report on TCP 8080, Secure Shell (SSH) | `eth1` `192.168.20.10/24` |
| `pos1` | Linux (Debian 13, systemd) | a till; sends a payment every 10 s | `eth1` `192.168.21.10/24` |
| `office1` | Linux (Debian 13, systemd) | the office computer; fetches the report and a web page every 20 s | `eth1` `192.168.30.10/24` |
| `inet1` | Linux (Debian 13, systemd) | the Internet: the acquirer's service (TCP 443, TLS) and a web site (TCP 80) | `eth1` `203.0.113.10/24` |

Port numbers are TCP ports throughout. The card number the till sends, `4111111111111111`, is a payment provider's published test number, not a real card.

> **What's real here.** Each node is a small Linux container on the lab's virtual machine, playing one device. The till is not a card terminal: a script on `pos1` sends the same test card number to `pay1` as a web request every 10 seconds. `pay1` is a web server that answers every payment "approved" without checking anything. Its "settlement" is a request to `inet1` every 10 seconds that carries no card number; it stands for the payment a real server would pass on. `inet1` plays both the acquirer and the whole Internet, on `203.0.113.0/24`, a range reserved for documentation (Request for Comments (RFC) 5737). What *is* real: `fw1`'s rules filter real packets, and the capture, the probes and the rejections you see are real traffic. The scope decisions are yours; in a real shop an assessor or the shop's self-assessment confirms them (see Implementation notes).

## Concepts for this lab

### Scope: what the standard applies to

PCI DSS (version 4.0.1 is current) has hundreds of requirements. Each applies to every system that is **in scope**. So the size of the scope decides the size of the job. Patching, logging, access reviews, scans and an assessor's time are all spent per in-scope system.

The center of the scope is the **CDE**, defined in the standard's §4. It holds the systems that store, process or transmit card data (this lab's short name for cardholder data and sensitive authentication data). It also holds any system with **unrestricted connectivity** to them: one that nothing stops from reaching them. Around the CDE, anything that could affect its security is in scope too.

The Council's information supplement on scoping and segmentation (version 1.1, May 2017) sorts every system into three categories. You check them from the top, and a system goes into the first one it matches. In this lab's words:

| Category | A system is in it when | In scope? |
|---|---|---|
| `cde` | it stores, processes or transmits card data, or sits on the same network segment as a system that does, or has unrestricted connectivity to one | yes, fully |
| `connected-to` | it can reach the CDE, even on one port; or it can change how the CDE is secured (the firewall that does the segmenting, a log server, an authentication server) | yes, fully |
| `out-of-scope` | none of the above: it can't reach the CDE at all, even through an in-scope system | no |

The middle category's full name is "connected-to or security-impacting"; this lab writes it `connected-to`. The trap most shops fall into is the last part of the first row. On a flat network, where every computer can reach every other, *everything* is CDE. The reading `compliance-reading-pci` walks through each category with more examples.

### Segmentation: shrinking the scope

PCI DSS doesn't require segmentation. It does say that without it, the whole network is in scope. **Segmentation** means isolating the CDE so that out-of-scope systems can't reach it. In practice it is a firewall between zones that allows only the flows the business needs.

The Council's guidance lists what segmentation may reduce:

- the scope of the assessment, and its cost;
- the cost and difficulty of putting the controls in place and keeping them there;
- the risk itself, "reduced by consolidating cardholder data into fewer, more controlled locations".

It also sets the bar for calling a system out of scope. When segmentation is done properly, that system "could not impact the security of the CDE, even if an attacker obtained administrative access" on it ([Guidance for PCI DSS Scoping and Network Segmentation §2](https://listings.pcisecuritystandards.org/documents/Guidance-PCI-DSS-Scoping-and-Segmentation_v1_1.pdf)). That is a much stronger test than "nobody uses that path today".

Think of a bank that keeps its money in one room with one guarded door, instead of guarding the whole building. Requirement 1 asks for those network security controls. Requirements 1.3.1 and 1.3.2 ask that traffic into and out of the CDE be restricted to what is necessary. Each flow you still allow is a decision: the system on its other end becomes `connected-to`, and stays in scope.

### The segmentation test

A segmentation that nobody tests is an assumption. Requirement 11.4.5 applies to a business that relies on segmentation. It asks for a penetration test of the segmentation controls at least once every 12 months and after any change to them. The test confirms that out-of-scope systems really are isolated from the CDE. (Service providers do it every six months, under 11.4.6.) Its usual form is the one you'll run: from each out-of-scope network, try every CDE address on many ports, and keep the results.

The guidance explains both halves. The assessor "must verify that the segmentation is adequate" before accepting a smaller scope, and the yearly test is there "to ensure that controls in place continue to provide effective segmentation" (Guidance §2.2, written when the requirement was numbered 11.3.4 in PCI DSS v3.2). A rule set changes over time; a test is how you find out whether it still does what the scope assumes.

### Seeing who talks to whom

To scope from traffic you need a list of connections: who opened one to whom. A TCP connection starts with a **SYN** (synchronize) packet from the side that opens it. The other side answers with a SYN-ACK: SYN plus Acknowledgment (ACK).

So if you capture only the SYNs on `fw1`, you get one packet per new connection crossing it, with its source and destination, and nothing else. That is the shortest possible picture of the flows. In `tcpdump`'s filter language, "SYN set and ACK not set" is written `tcp[tcpflags] & (tcp-syn|tcp-ack) == tcp-syn`.

### reject or drop

A firewall can deny a packet in two ways. **drop** throws it away silently, so the sender waits and retries until it gives up. **reject** throws it away and tells the sender, here with an Internet Control Message Protocol (ICMP) "administratively prohibited" message.

Inside the shop, reject makes a denied connection fail at once. That is kinder to staff, and it makes the segmentation test fast and unambiguous. Towards the Internet, many prefer drop, so a scanner learns less.

## Part 1 — Scope from the flows

### The idea

You can't scope from a network diagram alone. The diagram shows what was planned; the traffic shows what really happens. So start by listing who opens connections to whom.

### See it

Run **Who opens connections through fw1? (20 s)** in **Tests**, or:

```bash on:fw1
timeout 20 tcpdump -nni any -l 'tcp[tcpflags] & (tcp-syn|tcp-ack) == tcp-syn' 2>/dev/null \
  | awk '$3=="In" {sub(/\.[0-9]+$/,"",$5); sub(/:$/,"",$7); print $2": "$5" -> "$7}' | sort | uniq -c
```

The pipeline captures, trims and counts:

| Piece | What it does |
|---|---|
| `timeout 20` | runs the capture for 20 seconds, then stops it |
| `tcpdump -nn` | prints addresses and ports as numbers, without looking up names |
| `-i any` | captures on all of `fw1`'s interfaces at once |
| `-l` | prints each line as soon as it is captured, so the next command gets it straight away |
| `'tcp[tcpflags] & … == tcp-syn'` | keeps only packets with SYN set and ACK not set: the first packet of each new connection |
| `2>/dev/null` | hides `tcpdump`'s own status messages |
| `awk '$3=="In" …'` | keeps each packet once, as it arrives at `fw1` (not again as it leaves); strips the sender's port and a trailing colon; prints "interface: source -> destination.port" |
| `sort \| uniq -c` | groups identical lines and counts them |

<details class="deeper"><summary>Going deeper: the fields awk picks</summary>

With `-i any`, each `tcpdump` line starts with the time, the interface, the direction and the protocol, then `source.port > destination.port:`. So `$2` is the interface, `$3` is `In` or `Out`, `$5` is the source with its port and `$7` the destination with its port and a colon.

A routed packet appears twice, once arriving and once leaving; keeping only `In` counts it once. The sender's port is a random number chosen for each connection, so it is removed, or every connection would get its own line.

</details>

```text
      1 eth2: 192.168.20.10 -> 203.0.113.10.443
      1 eth3: 192.168.21.10 -> 192.168.20.10.8443
      1 eth4: 192.168.30.10 -> 192.168.20.10.8080
      1 eth4: 192.168.30.10 -> 203.0.113.10.80
```

Read each line left to right: how many such connections were opened, the `fw1` interface the first packet arrived on, the address that opened it, and the address and port it went to. Your counts depend on the timers.

So the four kinds of connection are: the payment server settling with the acquirer (`pay1` to `inet1:443`), the till paying (`pos1` to `pay1:8443`), the office pulling the report from `pay1:8080`, and the office browsing the web (`inet1:80`).

**Predict.** `office1` never sees a card number. Before you step through the card below: is it in scope today, and in which category?

```show
title: "Sorting the shop's systems by scope"
text: "Step through the scoping categories, from the top, for each system on the flat network."
simplifies: "The flows are drawn once each; in the lab they repeat every 10 or 20 seconds. pay1's settlement carries no card number in the lab; it stands for the payment a real server would pass on."
stage:
  nodes:
    pos1: {at: [40, 60], kind: host, label: "pos1 · till"}
    pay1: {at: [40, 200], kind: server, label: "pay1"}
    office1: {at: [40, 330], kind: host, label: "office1"}
    fw1: {at: [330, 200], kind: router, label: "fw1 · no filter"}
    inet1: {at: [620, 200], kind: cloud, label: "inet1 · acquirer"}
  links:
    - pos1-fw1
    - pay1-fw1
    - office1-fw1
    - fw1-inet1
tables:
  "scope":
    columns: [system, why, category]
    rows: []
simulate:
  - caption: "The till sends card numbers to pay1, and pay1 sends them on: both transmit card data, so both are CDE."
    send: [{path: [pos1, fw1, pay1], label: "payment", color: "#e8590c"}, {path: [pay1, fw1, inet1], label: "settle", color: "#e8590c"}]
    tables: {"scope": {set: [["pos1", "transmits card data", "cde"], ["pay1", "processes card data", "cde"]]}}
    ports: {pos1:fw1: {text: cde, tone: bad}, pay1:fw1: {text: cde, tone: bad}}
  - caption: "office1 holds no card data, but fw1 lets it reach everything: unrestricted connectivity puts it in the CDE too."
    send: [{path: [office1, fw1, pay1], label: "report :8080", color: "#1c7ed6"}]
    tables: {"scope": {set: [["office1", "unrestricted connectivity", "cde"]]}}
    ports: {office1:fw1: {text: cde, tone: bad}}
  - caption: "fw1 carries the payments and decides who reaches the CDE: in scope as connected-to or security-impacting."
    tables: {"scope": {set: [["fw1", "controls access to the CDE", "connected-to"]]}}
  - caption: "inet1 is the acquirer's own system. It is outside the shop's assessment; the acquirer is assessed itself, and the shop manages it as a third party."
    tables: {"scope": {set: [["inet1", "the acquirer's, not the shop's", "out-of-scope"]]}}
  - caption: "Result: all four of the shop's own systems are in scope, three of them as CDE. Only the acquirer's system is outside. Part 2 shrinks this."
```

**Task 1.** Write the shop's scope as it stands into `/root/evidence/scope.txt` on `fw1`, one line per system: its name and `cde`, `connected-to` or `out-of-scope`.

`cat > FILE <<'EOF'` writes every line up to the closing `EOF` into the file. The quotes around the first `EOF` tell the shell to copy those lines exactly, without expanding anything in them. Lines starting with `#` are comments for the reader.

```bash on:fw1
cat > /root/evidence/scope.txt <<'EOF'
# PCI DSS scope for the shop, before segmentation. One line per system: name and category
# (cde, connected-to, out-of-scope).
pay1 cde
pos1 cde
fw1 connected-to
office1 cde
inet1 out-of-scope
EOF
```

### What happened

Three of the shop's four systems are in the CDE, and the fourth, the firewall, is in scope anyway. `office1` is the lesson. It handles no card data, yet nothing stops it reaching `pay1` and `pos1`, so the standard treats it as part of the CDE. Picture malware landing on the office computer, the one that reads e-mail and browses the web: it could reach the payment server directly.

`inet1` is the acquirer's. The shop doesn't assess it, but PCI DSS Requirement 12.8 has the shop keep a list of such third-party service providers and check their own compliance. The next step is to make `office1` unable to reach the CDE.

```quiz
question: "Before segmentation, office1 only ever opens TCP 8080 on pay1 to fetch a report. Why is it in the CDE category, not connected-to?"
choices:
  - text: "fw1 lets it reach everything, and unrestricted connectivity to a CDE system makes it CDE"
    correct: true
    why: "Scope follows what a system can reach, not what it usually does; on a flat network that is everything."
  - text: "Because the report contains card numbers"
    why: "The report holds only totals; office1's scope comes from its connectivity."
  - text: "It isn't in scope, because it stores no card data"
    why: "Storing isn't the only test: reaching the CDE, without restriction, is enough."
```

## Part 2 — Cut the CDE out

### The idea

Decide which flows the business really needs. Allow exactly those into and out of the CDE, and refuse the rest.

One flow must go: the office's report from `pay1`. Keeping it would keep `office1` in scope, as `connected-to`. So the shop decides to produce the report another way, and the flow is not allowed.

### How it works

The rule set on `fw1` has one forward chain: the list of rules for packets that `fw1` routes from one interface to another. Its policy is `drop`, so anything no rule allows is dropped. Four accept rules let the needed flows through. Two reject rules catch anything else leaving or entering the CDE's interfaces, `eth2` and `eth3`:

| Flow | Rule | Why |
|---|---|---|
| till to payment service | `iifname "eth3" oifname "eth2" ip daddr 192.168.20.10 tcp dport 8443 accept` | the payment itself |
| payment server to acquirer | `iifname "eth2" oifname "eth1" ip daddr 203.0.113.10 tcp dport 443 accept` | settlement; one destination, not "the Internet" |
| office to the web | `iifname "eth4" oifname "eth1" tcp dport { 80, 443 } accept` | never reaches the CDE |
| anything else out of or into the CDE | `iifname $CDE_IF … reject`, `oifname $CDE_IF … reject` | 1.3.1 and 1.3.2: only what is necessary |

Read a rule as "if all of these match, do this". `iifname` is the interface the packet came in on, `oifname` the one it would leave by, `ip daddr` its destination address and `tcp dport` its destination port.

`define CDE_IF = { "eth2", "eth3" }` names the CDE's interfaces once, so the two reject rules can't drift apart. `ct state established,related accept` at the top lets replies to allowed connections back. Notice that even the till may not reach `pay1`'s SSH, and `pay1` may not browse the web: a CDE system gets only the flows its job needs.

**Predict.** After the rules load, what will `pos1` see if it tries to open a web page on `inet1`: a long wait, or an immediate error?

```show
title: "The same flows, segmented"
text: "Step through fw1's new rules for each flow from Part 1, and the report that is no longer allowed."
simplifies: "Replies are not drawn; they pass on ct state established."
stage:
  nodes:
    pos1: {at: [40, 60], kind: host, label: "pos1"}
    pay1: {at: [40, 200], kind: server, label: "pay1"}
    office1: {at: [40, 330], kind: host, label: "office1"}
    fw1: {at: [330, 200], kind: router, label: "fw1 · segmented"}
    inet1: {at: [620, 200], kind: cloud, label: "inet1"}
  links:
    - pos1-fw1
    - pay1-fw1
    - office1-fw1
    - fw1-inet1
tables:
  "fw1 forward":
    columns: [flow, rule that matches (its comment), verdict]
    rows: []
simulate:
  - caption: "The till's payment matches the eth3 → eth2, TCP 8443 rule: the one way into the CDE."
    send: [{path: [pos1, fw1, pay1], label: ":8443", color: "#e8590c"}]
    tables: {"fw1 forward": {set: [["pos1 → pay1:8443", "till to payment server", "accept"]]}}
  - caption: "pay1's settlement matches the one rule that lets the CDE out: TCP 443 to the acquirer only."
    send: [{path: [pay1, fw1, inet1], label: ":443", color: "#e8590c"}]
    tables: {"fw1 forward": {set: [["pay1 → inet1:443", "payment server to acquirer", "accept"]]}}
  - caption: "The office's report request would leave fw1 on eth2, a CDE interface. No accept rule matches it, so the into-the-CDE rule rejects it."
    send: [{from: office1, to: fw1, label: ":8080", color: "#1c7ed6", drop: "reject: into the CDE"}]
    tables: {"fw1 forward": {set: [["office1 → pay1:8080", "into the CDE: not allowed", "reject"]]}}
    ports: {office1:fw1: {text: "out of scope", tone: ok}}
  - caption: "The office still browses: its web traffic never touches the CDE's interfaces."
    send: [{path: [office1, fw1, inet1], label: ":80", color: "#1c7ed6"}]
    tables: {"fw1 forward": {set: [["office1 → inet1:80", "office to the web", "accept"]]}}
  - caption: "Result: the CDE has two doors, the payment in on TCP 8443 and the settlement out on TCP 443. Every other flow into or out of it is rejected, and the office keeps the web."
```

**Task 2.** Write the segmentation rules into `/etc/nftables.conf` on `fw1`, load them, and make them load at boot:

```bash on:fw1
cat > /etc/nftables.conf <<'EOF'
#!/usr/sbin/nft -f
# fw1: segmentation of the cardholder data environment (CDE)
flush ruleset

define CDE_IF = { "eth2", "eth3" }

table inet shop {
	chain forward {
		type filter hook forward priority filter; policy drop;
		ct state established,related accept
		ct state invalid drop
		iifname "eth3" oifname "eth2" ip daddr 192.168.20.10 tcp dport 8443 accept comment "till to payment server"
		iifname "eth2" oifname "eth1" ip daddr 203.0.113.10 tcp dport 443 accept comment "payment server to acquirer"
		iifname "eth4" oifname "eth1" tcp dport { 80, 443 } accept comment "office to the web"
		iifname "eth4" oifname "eth1" icmp type echo-request accept comment "office ping"
		iifname $CDE_IF counter reject with icmpx type admin-prohibited comment "out of the CDE: not allowed"
		oifname $CDE_IF counter reject with icmpx type admin-prohibited comment "into the CDE: not allowed"
		counter comment "everything else: dropped"
	}
}
EOF
nft -f /etc/nftables.conf
systemctl enable nftables
```

The lines the table above didn't cover:

| Line | What it does |
|---|---|
| `flush ruleset` | removes every existing rule first, so loading the file twice gives the same result |
| `table inet shop` | a table named `shop` for the `inet` family, which covers IPv4 and IPv6 together |
| `type filter hook forward priority filter; policy drop;` | attaches the chain to packets `fw1` routes between interfaces (not those addressed to `fw1` itself); anything no rule decides is dropped |
| `ct state invalid drop` | drops packets that connection tracking can't match to any known connection |
| `icmp type echo-request accept` | lets the office ping the Internet |
| `counter reject with icmpx type admin-prohibited` | counts the packet, drops it, and sends back "administratively prohibited" (`icmpx` picks ICMP or ICMPv6 to suit the packet) |
| `counter comment "everything else: dropped"` | counts the packets that reach the end of the chain, where the policy drops them |
| `nft -f /etc/nftables.conf` | loads the file into the running firewall now |
| `systemctl enable nftables` | has the nftables service load the file at every start |

Then run **A payment from the till** and **Probe the CDE from office1** in **Tests**, and try the web from the till. `curl -m 3` gives up after three seconds at most:

```bash on:pos1
curl -m 3 http://203.0.113.10/
```

### What happened

The till's payment is still approved, and every probe from the office is blocked. `pos1`'s web request failed at once with "Couldn't connect to server". `fw1` rejected it and sent back an ICMP "administratively prohibited", which the till's kernel turned into an immediate connection error. A dropped packet would have left it waiting the full three seconds.

Run the 20-second capture again. The `office1 -> 192.168.20.10.8080` line still appears, because the office keeps *trying*. But the counter on the into-the-CDE rule rises with each attempt, instead of a connection forming (**fw1's rules and counters** in **Tests** shows it).

The office's report job now fails. That is the business cost of segmentation the shop accepted. The honest way to restore it is a report built outside the CDE, not a rule.

```quiz
question: "The manager asks for one rule letting office1 reach pay1:8080 again, 'just for the report'. What happens to the scope?"
choices:
  - text: "office1 becomes connected-to: in scope again, with every requirement that applies"
    correct: true
    why: "Any system that can reach the CDE, even on one port, is in scope."
  - text: "Nothing, because 8080 isn't the payment port"
    why: "Scope follows reachability of the CDE system, whatever the port."
  - text: "pay1 leaves the CDE"
    why: "pay1 processes card data; it is CDE whatever the office can do."
```

## Part 3 — Prove it: the segmentation test

### The idea

The rules say the office is isolated; the test shows it. Requirement 11.4.5's test tries every CDE address from the out-of-scope network, on the ports a real attacker would try first, and saves what happened.

### How it works

`nc -z -w 2 HOST PORT` (OpenBSD netcat) opens a TCP connection and closes it straight away. `-z` means "connect, send nothing"; `-w 2` gives up after two seconds. Its exit status says whether the port answered. A rejected attempt fails at once; one that got no answer would fail after the two seconds.

A real test uses a scanner over all 65,535 ports, with both TCP and the User Datagram Protocol (UDP). This one uses seven common ports and a ping per host, to stay short and within the lab's traffic budget.

**Predict.** How long will the test take, given that every probe is rejected rather than dropped?

```show
title: "The segmentation test from office1"
text: "Step through the test probing both CDE hosts."
simplifies: "Seven ports per host are drawn as one probe each; a real test scans every port, TCP and UDP."
stage:
  nodes:
    office1: {at: [40, 200], kind: host, label: "office1 · tester"}
    fw1: {at: [300, 200], kind: router, label: "fw1"}
    pay1: {at: [560, 90], kind: server, label: "pay1"}
    pos1: {at: [560, 310], kind: host, label: "pos1"}
  links:
    - office1-fw1
    - fw1-pay1
    - fw1-pos1
tables:
  "segmentation-office1.txt":
    columns: [target, ports, result]
    rows: []
simulate:
  - caption: "Every probe to pay1, seven ports and a ping, heads into the CDE; the into-the-CDE rule rejects each one."
    send: [{from: office1, to: fw1, label: "22 80 443 … 8443", color: "#e8590c", drop: "reject"}]
    tables: {"segmentation-office1.txt": {set: [["pay1", "7 ports + ping", "blocked"]]}}
  - caption: "The same for the till."
    send: [{from: office1, to: fw1, label: "22 80 443 … 8443", color: "#e8590c", drop: "reject"}]
    tables: {"segmentation-office1.txt": {set: [["pos1", "7 ports + ping", "blocked"]]}}
  - caption: "Nothing open: the file, with its time, is the evidence that office1 is isolated. It must be repeated yearly and after every change to fw1's rules."
    ports: {office1:fw1: {text: isolated, tone: ok}}
```

```show
title: "segmentation-office1.txt, as saved"
text: "Step through the evidence file a real run of Task 3 wrote on office1."
simplifies: "The file unchanged, from one run; it is split at the second host so each step fits."
scene: {type: terminal, host: "root@office1", prompt: "#", from: "compliance-pci-scoping, throwaway run of Task 3 on office1"}
simulate:
  - caption: "The header says who tested from where and when, in UTC. Then pay1, 192.168.20.10: seven ports and a ping, every one blocked."
    run:
      cmd: cat /root/evidence/segmentation-office1.txt
      out: |
        Segmentation test from office1 (192.168.30.10) into the CDE, 2026-12-21T12:45:56Z
        192.168.20.10 tcp/22 blocked
        192.168.20.10 tcp/80 blocked
        192.168.20.10 tcp/443 blocked
        192.168.20.10 tcp/3306 blocked
        192.168.20.10 tcp/5432 blocked
        192.168.20.10 tcp/8080 blocked
        192.168.20.10 tcp/8443 blocked
        192.168.20.10 icmp blocked
      hl: {"2026-12-21T12:45:56Z": info, "tcp/8080 blocked": ok, "tcp/8443 blocked": ok}
  - caption: "Then pos1, the till, 192.168.21.10: the same eight probes, all blocked. Sixteen lines, none open: the dated proof that office1 can't reach the card data zone."
    run:
      cmd: ""
      out: |
        192.168.21.10 tcp/22 blocked
        192.168.21.10 tcp/80 blocked
        192.168.21.10 tcp/443 blocked
        192.168.21.10 tcp/3306 blocked
        192.168.21.10 tcp/5432 blocked
        192.168.21.10 tcp/8080 blocked
        192.168.21.10 tcp/8443 blocked
        192.168.21.10 icmp blocked
      hl: {"192.168.21.10 icmp blocked": ok}
```

**Task 3.** Run the segmentation test from `office1` and save it as evidence:

```bash on:office1
{
  echo "Segmentation test from office1 (192.168.30.10) into the CDE, $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  for host in 192.168.20.10 192.168.21.10; do
    for port in 22 80 443 3306 5432 8080 8443; do
      if nc -z -w 2 "$host" "$port" 2>/dev/null; then echo "$host tcp/$port open"; else echo "$host tcp/$port blocked"; fi
    done
    ping -c1 -W1 "$host" >/dev/null 2>&1 && echo "$host icmp open" || echo "$host icmp blocked"
  done
} > /root/evidence/segmentation-office1.txt
cat /root/evidence/segmentation-office1.txt
```

| Piece | What it does |
|---|---|
| `{ … } > FILE` | sends everything the commands inside print into one file |
| `echo "… $(date -u +%Y-%m-%dT%H:%M:%SZ)"` | a header line with the time in Coordinated Universal Time (UTC), so the evidence is dated |
| `for host in …` | the two CDE addresses, `pay1` and `pos1` |
| `for port in …` | the seven ports tried on each |
| `if nc … then … else … fi` | writes `open` if the connection succeeded, `blocked` if it didn't |
| `ping -c1 -W1` | sends one echo request and waits at most one second for the reply |
| `cat` | shows the saved file |

### What happened

The file has a dated header, then sixteen lines, all `blocked`: two hosts, each with seven ports and a ping. It took about a second, because every probe was rejected at once.

The ports chosen are the ones an attacker tries first: remote login (22), web (80, 443), the common databases (3306, 5432) and the two services `pay1` really runs (8080, 8443). If one line said `open`, that would be a hole in the segmentation and a finding. `office1` would then be back in scope until it was fixed.

The tester in a real assessment must be independent of whoever runs `fw1`. Here you are both, which is fine for learning and not for an audit.

```quiz
question: "Why must the segmentation test be repeated after every change to fw1's rules, not only once a year?"
choices:
  - text: "Any change could open a path into the CDE and silently bring a system back into scope"
    correct: true
    why: "11.4.5 asks for a test after changes to segmentation controls as well as every 12 months."
  - text: "Because nftables forgets rules after a while"
    why: "It doesn't; rules stay until changed or the system restarts without loading them."
  - text: "To measure how fast fw1 is"
    why: "The test is about isolation, not performance."
```

## Part 4 — The new scope

### The idea

The point of all this was a smaller scope. Write it down, as the shop's yearly scope confirmation (Requirement 12.5.2) would, together with the test that supports it.

**Predict.** Which system moves, and which stays exactly where it was even though its rules changed the most?

```show
title: "Scope before and after"
text: "Step through each system's category in scope.txt (Task 1) and scope-after.txt (Task 4)."
simplifies: "One firewall and four systems, the shop's whole network in this lab; a real shop also has log, time and authentication servers to sort."
scene: {type: table, from: "compliance-pci-scoping, scope.txt (Task 1), scope-after.txt (Task 4), test of Task 3"}
tables:
  "PCI DSS scope":
    columns: [system, before, after]
    rows:
      - [pay1, "card data zone (cde)", ""]
      - [pos1, "card data zone (cde)", ""]
      - [fw1, "connected (connected-to)", ""]
      - [office1, "card data zone (cde)", ""]
      - [inet1, "out (out-of-scope)", ""]
simulate:
  - caption: "Before segmentation, from Part 1: three of the shop's four systems are in the card data zone, the cardholder data environment (CDE). office1 holds no card data, but nothing stopped it reaching pay1 and pos1."
    mark: {"PCI DSS scope": {office1: {before: bad}}}
  - caption: "pay1 and pos1 still store, process or carry card data: CDE, before and after."
    tables: {"PCI DSS scope": {set: [[pay1, "card data zone (cde)", "card data zone (cde)"], [pos1, "card data zone (cde)", "card data zone (cde)"]]}}
  - caption: "office1 can no longer reach any CDE address: Task 3's sixteen probes were all blocked. It leaves scope."
    tables: {"PCI DSS scope": {set: [[office1, "card data zone (cde)", "out (out-of-scope)"]]}}
    mark: {"PCI DSS scope": {office1: {after: ok}}}
  - caption: "fw1 does the segmenting, so it stays connected to the card data zone (connected-to): if its rules are wrong, the whole scope is wrong. inet1 is the acquirer's, never the shop's."
    tables: {"PCI DSS scope": {set: [[fw1, "connected (connected-to)", "connected (connected-to)"], [inet1, "out (out-of-scope)", "out (out-of-scope)"]]}}
    mark: {"PCI DSS scope": {fw1: {after: warn}}}
  - caption: "Result: the shop's in-scope systems went from four to three, pay1, pos1 and fw1. The one that left is the office computer, the one that reads e-mail and browses the web."
```

**Task 4.** Write the scope after segmentation into `/root/evidence/scope-after.txt` on `fw1`:

```bash on:fw1
cat > /root/evidence/scope-after.txt <<'EOF'
# PCI DSS scope for the shop, after segmentation (segmentation test: office1:/root/evidence/segmentation-office1.txt)
pay1 cde
pos1 cde
fw1 connected-to
office1 out-of-scope
inet1 out-of-scope
EOF
```

### What happened

One of the shop's four systems left scope, and it was the riskiest one to keep in. The office computer reads e-mail and browses the web. It no longer needs the CDE's patching, logging, access reviews and scans, and malware on it can't reach a card number.

`fw1` stayed in scope, in the same category, because the scope now *depends* on it. Requirement 1's controls, and the 11.4.5 test, are what keep the line where you drew it. Together, the two scope files and the test result are the evidence an assessor reads for this part of the standard.

```quiz
question: "After segmentation, which system's compromise would undo the smaller scope at once?"
choices:
  - text: "fw1, because its rules are what keep office1 out of the CDE"
    correct: true
    why: "That is why the device that does the segmenting is always in scope, as security-impacting."
  - text: "office1, because it is out of scope"
    why: "A compromised office1 still can't reach the CDE through a correct fw1."
  - text: "inet1, the acquirer"
    why: "inet1 can't change fw1's rules; the shop's scope depends on its own firewall."
```

## Summary

- You decided each system's scope from the connections it really opens, not from a diagram.
- On the flat network all four of the shop's systems were in scope. The office computer held no card data, but nothing stopped it from reaching the systems that do.
- You wrote a forward chain that lets one flow into the CDE and one out of it, and rejects everything else that would enter or leave.
- One allowed flow, even on one port, makes the system at its other end connected-to. That is why the shop gave up the office's report from the payment server.
- Your segmentation test from the office tried both CDE hosts and found nothing open. It has to be repeated every year and after every change to the rules.
- The office computer left scope. The firewall stayed in, because the smaller scope depends on its rules.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Scope | The systems that the standard's requirements apply to | Scope: what the standard applies to |
| CDE | The systems that store, process or transmit card data, and those with unrestricted connectivity to them | Scope: what the standard applies to |
| Connected-to | Able to reach the CDE, even on one port, or able to change how it is secured | Scope: what the standard applies to |
| Flat network | A network where every computer can reach every other | Scope: what the standard applies to |
| Segmentation | Isolating the CDE so that out-of-scope systems can't reach it | Segmentation: shrinking the scope |
| Segmentation test | Trying every CDE address from an out-of-scope network, and keeping the results | The segmentation test |
| SYN | The first packet of a TCP connection, sent by the side that opens it | Seeing who talks to whom |
| Reject and drop | Refusing a packet with an answer to the sender, or silently | reject or drop |

## Verify

```console
labctl check compliance-pci-scoping
```

## Implementation notes

- PCI DSS is enforced by contract, not by law, through the card brands and the acquirer. Who confirms the scope depends on the business: an assessor (a Qualified Security Assessor) or the shop's own self-assessment questionnaire. `compliance-reading-pci` explains both.
- A shop this size would usually use a payment terminal that encrypts the card number from the moment it is read (point-to-point encryption), which shrinks scope further. The lab's till sends it over TLS to the shop's own server, so the scope has something to decide.

## Further consideration

1. `pay1` still runs SSH, and nobody may reach it now. How would an administrator manage `pay1`, and what does each option (a jump server, a console, an administrator workstation in the CDE) do to the scope?
2. The shop's next idea is to move `pay1` to a cloud provider. Which systems would then be in the CDE, and who would be responsible for the segmentation?
3. You proved the segmentation once, from the office. How often would you repeat that test, and which changes to the network should trigger a new one before the next scheduled test?

## Reference

- [PCI DSS v4.0.1 (June 2024), PCI Security Standards Council document library](https://www.pcisecuritystandards.org/document_library/): §4 scope and the CDE, unrestricted connectivity, segmentation not required but scope-reducing; Requirements 1.3.1 and 1.3.2 (restricting traffic into and out of the CDE), 11.4.5 and 11.4.6 (segmentation testing), 12.5.2 (scope confirmation), 12.8 (third-party service providers). Summarized in our own words; the standard is copyright PCI SSC.
- [PCI Security Standards Council, About us](https://www.pcisecuritystandards.org/about_us/): founded in 2006 by American Express, Discover, JCB International, MasterCard and Visa Inc.; the Council develops and maintains standards and does not monitor or enforce them; payment brands and acquirers run compliance programs (Introduction)
- [PCI SSC, Guidance for PCI DSS Scoping and Network Segmentation, v1.1 (May 2017)](https://listings.pcisecuritystandards.org/documents/Guidance-PCI-DSS-Scoping-and-Segmentation_v1_1.pdf): the three scoping categories (Concepts, Parts 1 and 4). Summarized. Also §2: what segmentation may reduce, and the out-of-scope test "even if an attacker obtained administrative access"; §2.2: the assessor verifies segmentation, and annual penetration testing (then Requirement 11.3.4, citing PCI DSS v3.2) so the controls continue to work (Concepts).
- [nft(8)](https://manpages.debian.org/trixie/nftables/nft.8.en.html): `define`, tables and families, base chains and policy, `ct state`, `iifname`/`oifname`, `reject with icmpx type admin-prohibited`, `counter` (Part 2)
- [tcpdump(8)](https://manpages.debian.org/trixie/tcpdump/tcpdump.8.en.html) and [pcap-filter(7)](https://www.tcpdump.org/manpages/pcap-filter.7.html): `-n`, `-i any`, `-l` and the `tcp[tcpflags]` filter (Part 1)
- [RFC 9293 §3.5](https://www.rfc-editor.org/rfc/rfc9293.html#section-3.5): the SYN that opens a connection (Concepts)
- [RFC 792](https://www.rfc-editor.org/rfc/rfc792.html) and [RFC 1812 §5.2.7.1](https://www.rfc-editor.org/rfc/rfc1812.html#section-5.2.7.1): ICMP destination unreachable, code 13 "communication administratively prohibited" (Concepts, Part 2)
- [nc(1), OpenBSD netcat](https://manpages.debian.org/trixie/netcat-openbsd/nc.1.en.html): `-z` and `-w` (Part 3)
- [ping(8)](https://manpages.debian.org/trixie/iputils-ping/ping.8.en.html): `-c` and `-W` (Part 3)
- [curl(1)](https://curl.se/docs/manpage.html): `-m`, the maximum time for the whole transfer (Part 2)
- [RFC 5737](https://www.rfc-editor.org/rfc/rfc5737.html): `203.0.113.0/24`, an address range reserved for documentation (What's real here)
- [Stripe, testing card numbers](https://docs.stripe.com/testing): published test card numbers such as 4111 1111 1111 1111 are not real cards (Scenario)
