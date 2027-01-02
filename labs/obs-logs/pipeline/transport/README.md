# UDP, TCP and a queue that rides out an outage

## Introduction

**What this lab measures, and the problem.** Syslog has no sequence numbers of its own, and over the User Datagram Protocol (UDP) nothing tells the sender or the receiver that a message didn't arrive. A log path can lose lines without a trace, and lose every line logged while its collector is down, which is often when those lines matter most. This lab puts numbers on both losses and on what each fix costs: the Transmission Control Protocol (TCP), a queue on the relay, and Transport Layer Security (TLS).

**Where TCP syslog and the queue came from.** Sending syslog over TCP was a habit before it was a document: `syslog-reading-formats` tells when it was written down, and `syslog-primer` tells rsyslog's story, including when its queue engine came.

**Where this lab fits.** This is the second of four labs in the `syslog-pipeline` series of the module *Logs from a network*. It starts where `syslog-pipeline-collect` ended, with every router's lines reaching `logs` through `relay`, and tests only the relay's hop to `logs`. The next lab, `syslog-pipeline-parse`, turns the lines that arrive into fields.

## Before you start

<!-- only: srl -->
- `syslog-pipeline-collect`: the relay, its forwarding rule in `/etc/rsyslog.d/forward/logs.conf`, and the archive on `logs`, one file per router. This step starts where it ended.
<!-- /only -->
<!-- only: frr -->
**This is the FRR version of `syslog-pipeline-transport`.** Every test here runs on the hop from `relay` to `logs`, with `r2`, a FRRouting (FRR) router, as the sender, so this step is the same in both versions, and so are the lessons. What differs is only the fourth router, `r4` here and SR Linux's `srl1` there, which this step doesn't use. The numbers below are from this version's own measured run.

- `syslog-pipeline-collect-frr`: the relay, its forwarding rule in `/etc/rsyslog.d/forward/logs.conf`, and the archive on `logs`, one file per router. This step starts where it ended.
<!-- /only -->
- `tcp-primer` (Networking): why the Transmission Control Protocol (TCP) resends what the network loses. Helpful, not required.

## Scenario

Every router's logs now reach `logs` through `relay`. Before the site relies on them, you want four answers. How much does the hop from the relay to the collector lose over the User Datagram Protocol (UDP)? What does each transport do about it? What happens to the lines logged while `logs`, or the link to it, is down? And can Transport Layer Security (TLS) keep the hop from prying eyes?

You'll answer each one by counting. `r2` has a small helper, `seqsend`, that logs numbered lines; `logs` has one, `seqcount`, that counts which numbers reached the archive.

| Node | Role in this step |
|---|---|
| r2 | sends 1,000 numbered lines at a time with `seqsend` |
| relay | forwards to `logs` over UDP, then TCP, then TLS; its port `eth5` to `logs` gets a lossy link, then an outage |
| logs | archives what arrives; `seqcount` counts it |

The other routers keep logging as before. Their lines don't affect the counts: each test counts only its own tag.

## Concepts for this lab

**Counting what's lost.** Syslog has no sequence numbers of its own. Over UDP nothing tells the sender or the receiver that a message didn't arrive, so you can't see loss in the logs you have. To measure it, put numbers in the messages yourself:

```bash on:r2
cat /usr/local/bin/seqsend
```

```text
tag=${1:?usage: seqsend TAG COUNT}; n=${2:-1000}; i=1
while [ "$i" -le "$n" ]; do logger -t "$tag" -p local7.info "$tag $i of $n"; usleep 2000; i=$((i + 1)); done
```

`seqsend udp-test 1000` logs `udp-test 1 of 1000` to `udp-test 1000 of 1000`, one every 2 milliseconds (about 500 a second), at `local7.info` with the tag `udp-test`. On `logs`, `seqcount udp-test` reads `r2`'s archive and prints how many lines arrived, how many of the numbers, which are missing, and which came more than once.

**A lossy link, on purpose.** Linux's traffic control (`tc`) can put a **queueing discipline** on an interface: the rule that decides how packets leave it. `netem`, the network emulator, is one that delays, reorders or drops packets. `tc qdisc replace dev eth5 root netem loss 5%` drops each packet leaving `relay`'s `eth5` with a chance of 5 in 100. Only packets leaving the relay toward `logs` are affected: the routers' hop to the relay stays clean, so whatever goes missing went missing on the relay's forward.

**Three ways to send.** Request for Comments (RFC) 5426 §4.3 says UDP lacks congestion control, allows UDP syslog only on managed networks whose path has been provisioned for it, and says TLS should be used elsewhere ([RFC 5426 §4.3](https://www.rfc-editor.org/rfc/rfc5426.html#section-4.3)). Compare what each option gives you:

| Transport | Delivery | Who notices a loss |
|---|---|---|
| UDP (RFC 5426) | each message one datagram, sent once | no one |
| TCP (RFC 6587) | messages on one connection; lost segments are resent | TCP itself, below syslog |
| TCP with an rsyslog queue | as TCP, and messages wait in the relay while the connection is down | the relay, which retries |

TCP sends its stream in pieces called **segments**. Its resending covers segments lost on a working connection. It does nothing for a connection that can't be made: when `logs` is down, or the link to it is cut, the messages have to wait somewhere. That is the job of rsyslog's **action queue**, the queue in front of one action, here the forward to `logs`.

**Memory or disk.** Why not write every line straight to disk? rsyslog's documentation calls a pure disk queue ultra-reliable but by far the slowest mode, and in-memory queues very fast ([rsyslog, queues](https://www.rsyslog.com/doc/concepts/queues.html)).

An action queue's `queue.type` says where messages wait. `LinkedList` keeps them in memory, up to `queue.size`. Memory is lost when rsyslog stops: restart the relay during an outage, and everything still waiting is gone.

Add `queue.filename` and the queue becomes **disk-assisted**: it still works in memory, but spills to files in `queue.spoolDirectory` when the queue reaches its high watermark (90% of the queue size by default), and goes back to memory only when the on-disk queue is empty.

With `queue.saveOnShutdown="on"` it writes what it holds to disk when rsyslog stops, and picks it up again at the next start. `queue.maxDiskSpace` caps the files, so a long outage can't fill the relay's disk.

**At least once.** A relay that retries can't know whether the last message it sent before a connection broke was received. It sends it again. So a queue delivers each message **at least once**: never lost, sometimes twice. A collector that sees one duplicate line after an outage is seeing exactly that.

## Part 1 — UDP: what's lost stays lost

Over UDP, the relay hands each message to the network and moves on. There is no answer, so there is no retry.

```show
title: The relay's forward over UDP, through the lossy link
text: "During Task 1's seqsend: one datagram per line on relay's eth5. netem drops about 1 in 20 before they reach logs."
live:
  link: relay:eth5
  filter: udp port 514
  label: syslog
  color: "#e8590c"
simulate:
  - caption: "After Task 1, the relay hands each line to the network as one UDP datagram and moves on. There is no answer, so there is no retry."
    send: [{path: [relay, logs], label: udp-test 1, color: "#e8590c"}]
  - caption: "netem on relay's eth5 drops about one packet in 20. A datagram it drops is simply gone."
    ports: {relay:eth5: {text: netem 5% loss, tone: bad}}
    send: [{path: [relay, logs], label: udp-test 2, color: "#e8590c", drop: netem loss}]
  - caption: "The next line goes out as if nothing happened. Neither end ever learns that one was lost; only the numbered lines on logs show the gap."
    send: [{path: [relay, logs], label: udp-test 3, color: "#e8590c"}]
```

**Task 1.** On `relay`, forward over UDP instead of TCP, and make the link to `logs` lose 5% of its packets:

```bash on:relay
cat > /etc/rsyslog.d/forward/logs.conf <<'CONF'
action(type="omfwd" target="192.168.20.10" port="514" protocol="udp" template="pyite-5424")
CONF
systemctl restart rsyslog
tc qdisc replace dev eth5 root netem loss 5%
```

Then, in `r2`'s shell, send 1,000 numbered lines, and count them on `logs` a few seconds later:

```bash on:r2
seqsend udp-test 1000
```

```bash on:logs
seqcount udp-test
```

In this lab's measured run:

<!-- only: srl -->
```text
udp-test: 959 lines, 959 of 1000 numbers, 41 missing, 0 duplicates
first missing: 59 80 112 120 124 139 152 197 249 284
```
<!-- /only -->
<!-- only: frr -->
```text
udp-test: 950 lines, 950 of 1000 numbers, 50 missing, 0 duplicates
first missing: 19 66 78 119 132 138 158 182 282 311
```
<!-- /only -->

The netem queue keeps its own count. On `relay`, `tc -s qdisc show dev eth5`:

<!-- only: srl -->
```text
qdisc netem 8070: root refcnt 13 limit 1000 loss 5% seed 4401836092067620642
 Sent 109305 bytes 961 pkt (dropped 41, overlimits 0 requeues 0)
```
<!-- /only -->
<!-- only: frr -->
```text
qdisc netem 813b: root refcnt 13 limit 1000 loss 5% seed 10638883862957674046
 Sent 108238 bytes 951 pkt (dropped 50, overlimits 0 requeues 0)
 backlog 0b 0p requeues 0
```
<!-- /only -->

<!-- only: srl -->
41 datagrams dropped, 41 lines missing: every loss was a dropped packet, and nothing else lost anything. (The 2 packets more than 959 are other routers' lines on the same link.) A second run lost 45; with 5% loss each run loses about 50, give or take.
<!-- /only -->
<!-- only: frr -->
50 datagrams dropped, 50 lines missing: every loss was a dropped packet, and nothing else lost anything. (The one packet more than 950 is another router's line on the same link.) With 5% loss, each run of 1,000 loses about 50, give or take: the SR Linux version's run of the same test lost 41.
<!-- /only -->

**What happened.** For each line, the relay's `omfwd` built one UDP datagram and sent it. netem threw away about one in twenty on the way out. `logs` never knew those existed: UDP carries no sequence number, and syslog over UDP has no acknowledgement. The relay never knew either.

The missing numbers are scattered, one here and one there: a link losing packets at random loses lines at random, so no log shows a gap you'd notice.

RFC 5426 §3.2 recommends that senders keep messages small enough to avoid Internet Protocol (IP) fragmentation, because losing a single fragment loses the entire syslog message ([RFC 5426 §4.1](https://www.rfc-editor.org/rfc/rfc5426.html#section-4.1)).

```quiz
question: "A router sends its syslog over UDP through this lossy link. Which tells you that some of its lines were lost?"
choices:
  - text: "Nothing in the logs themselves; you need numbered test lines or the link's own counters"
    correct: true
    why: "Syslog over UDP has no sequence numbers and no acknowledgements, so a lost line leaves no trace. Only a count you made yourself, or the dropped counter on the link, shows it."
  - text: "The collector logs an error for each missing message"
    why: "The collector can't miss what it never knew was sent. Nothing tells it a datagram existed."
  - text: "The relay retries, so nothing is lost"
    why: "Over UDP the relay sends each message once and gets no answer to retry on."
```

## Part 2 — TCP: the same loss, nothing lost

TCP numbers every byte it sends. The receiver acknowledges what it has, and the sender resends what wasn't acknowledged in time. Syslog over TCP rides on that: a packet lost on a working connection costs a little delay, not a message.

```show
title: The same lines over TCP, through the same loss
text: "During Task 2's seqsend: many lines share each TCP segment, length in front of each, and the lost segments are sent again."
live:
  link: relay:eth5
  filter: tcp port 514
  label: syslog
  color: "#1c7ed6"
start:
  ports: {relay:eth5: {text: netem 5% loss, tone: bad}}
simulate:
  - caption: "After Task 2, the lines go over TCP again: many lines share one segment, each with its length in front."
    send: [{path: [relay, logs], label: "segment: many lines", color: "#1c7ed6"}]
  - caption: "netem drops the next segment, the same as it dropped datagrams."
    send: [{path: [relay, logs], label: next segment, color: "#1c7ed6", drop: netem loss}]
  - caption: "logs acknowledges only what it has, so the relay sends the missing segment again, a little later. The loss costs delay, not lines."
    send:
      - {path: [logs, relay], label: "ACK: what arrived", color: "#2b8a3e"}
      - {path: [relay, logs], label: lost segment again, color: "#1c7ed6", at: 1.2}
```

**Task 2.** On `relay`, put the TCP forward back, with octet counting and the in-memory queue, and leave the loss on:

```bash on:relay
cat > /etc/rsyslog.d/forward/logs.conf <<'CONF'
action(type="omfwd" target="192.168.20.10" port="514" protocol="tcp" TCP_Framing="octet-counted"
       template="pyite-5424"
       queue.type="LinkedList" queue.size="10000" action.resumeRetryCount="-1")
CONF
systemctl restart rsyslog
```

Then send and count again:

```bash on:r2
seqsend tcp-test 1000
```

```bash on:logs
seqcount tcp-test
```

```text
tcp-test: 1000 lines, 1000 of 1000 numbers, 0 missing, 0 duplicates
```

The relay's kernel counts what TCP did about it. On `relay`, `nstat -az TcpOutSegs TcpRetransSegs` (totals since the relay started, so every TCP segment it has sent, this test's among them):

<!-- only: srl -->
```text
TcpOutSegs                      279                0.0
TcpRetransSegs                  14                 0.0
```
<!-- /only -->
<!-- only: frr -->
```text
#kernel
TcpOutSegs                      418                0.0
TcpRetransSegs                  14                 0.0
```
<!-- /only -->

<!-- only: srl -->
**What happened.** The relay wrote 1,000 messages into one TCP connection. TCP packed them into segments, several lines to a segment (279 segments in all since the relay started, far fewer than its lines), each line with its length in front. TCP is a byte stream, so octet counting (RFC 6587 §3.4.1) is what lets the receiving end slice it back into messages.
<!-- /only -->
<!-- only: frr -->
**What happened.** The relay wrote 1,000 messages into one TCP connection. TCP packed them into segments, several lines to a segment (418 segments in all since the relay started, far fewer than its lines), each line with its length in front. TCP is a byte stream, so octet counting (RFC 6587 §3.4.1) is what lets the receiving end slice it back into messages.
<!-- /only -->

netem dropped some of those segments, as it dropped datagrams in Task 1. Each time, `logs` didn't acknowledge the missing bytes, and the relay's TCP sent the segment again: 14 resends counted since the relay started. rsyslog on `logs` only ever saw a complete, ordered stream.

Notice the cost: the lines arrived a little late when a resend was needed, and the relay had to keep a connection and buffers for it.

<!-- only: srl -->
```quiz
question: "Over TCP, 1,000 lines left the relay in 279 segments. Why not 1,000 segments, one per line?"
choices:
  - text: "TCP is a byte stream: it fills each segment with as many queued bytes as fit, across message boundaries"
    correct: true
    why: "rsyslog writes the messages into the connection, and TCP decides how to cut the bytes into segments. Octet counting is how logs finds where each message ends inside them."
  - text: "rsyslog joins lines together into one message"
    why: "Each line stays its own syslog message, with its own length in front. Only TCP puts several into one segment."
  - text: "netem merged them"
    why: "netem only drops packets here; it doesn't merge or change them."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "Over TCP, the relay sent fewer segments than lines. Why not one segment per line?"
choices:
  - text: "TCP is a byte stream: it fills each segment with as many queued bytes as fit, across message boundaries"
    correct: true
    why: "rsyslog writes the messages into the connection, and TCP decides how to cut the bytes into segments. Octet counting is how logs finds where each message ends inside them."
  - text: "rsyslog joins lines together into one message"
    why: "Each line stays its own syslog message, with its own length in front. Only TCP puts several into one segment."
  - text: "netem merged them"
    why: "netem only drops packets here; it doesn't merge or change them."
```
<!-- /only -->

## Part 3 — An outage the queue rides out

TCP's resends need a working connection. Cut the link to `logs` for a while and the relay can't even connect. Then the action queue holds the lines. But an in-memory queue lives only as long as rsyslog does. In this lab's measured run, with Task 2's in-memory queue, the link was cut, `r2` sent 1,000 lines, and the relay was restarted before the link came back:

```text
mem-test: 0 lines, 0 of 0 numbers, 0 missing, 0 duplicates
```

All 1,000 were waiting in memory, and the restart threw them away. A relay that is updated, rebooted or restarted by its service manager during an outage loses everything it held. A disk-assisted queue fixes that.

**An outage on purpose.** To cut the link without stopping anything on `logs`, block the relay's own connections to port 514 on `eth5` with nftables, Linux's packet filter. A rule in an `output` chain sees the packets the relay itself sends; `reject with tcp reset` answers each new connection attempt at once, as a closed port would. The table is named `outage`, so you can delete it in one command when the outage is over.

<!-- only: srl -->
```show
title: "The relay's queue, through the outage"
text: "Step through Task 3 on relay: the spool file after r2's 1,000 lines, the restart that keeps them, and the drain once the link is back."
simplifies: "Lines from this lab's measured run; rsyslog's messages are cut where … stands."
scene: {type: terminal, host: "root@relay", prompt: "#", from: "syslog-pipeline-transport, Task 3 on relay (rsyslog 8.2504)"}
simulate:
  - caption: "With the link cut, r2's 1,000 lines wait in the queue. On restart rsyslog wrote them to the spool: about 494 kilobytes (KB) of data and a small index file (.qi)."
    run:
      cmd: "ls -l /var/spool/rsyslog"
      out: |
        -rw------- 1 root root 493783 Dec 24 01:22 fwd-logs.00000001
        -rw------- 1 root root    562 Dec 24 01:22 fwd-logs.qi
      hl: {fwd-logs.00000001: info, fwd-logs.qi: info}
  - caption: "After the restart, rsyslog found the files and started again with all 1,000 messages. The link was still cut, so it suspended the action and kept retrying."
    run:
      cmd: "journalctl -u rsyslog | tail -n 3"
      out: |
        … queue[DA]: queue files exist on disk, re-starting with 1000 messages. …
        … cannot connect to 192.168.20.10:514 (took 0.0 seconds): Connection refused …
        … action 'action-2-builtin:omfwd' suspended (module 'builtin:omfwd'), retry 0. …
      hl: {"re-starting with 1000 messages": ok, "Connection refused": warn}
  - caption: "Once the outage table was gone, the next retry connected and the queue drained. On logs: every number, and one line twice."
    run:
      cmd: "seqcount outage-test   # on logs"
      out: "outage-test: 1001 lines, 1000 of 1000 numbers, 0 missing, 1 duplicates"
      hl: {"0 missing": ok, "1 duplicates": warn}
```
<!-- /only -->
<!-- only: frr -->
```show
title: "The relay's queue, through the outage"
text: "Step through Task 3 on relay: the spool file after r2's 1,000 lines, the restart that keeps them, and the drain once the link is back."
simplifies: "Lines from this lab's measured run; rsyslog's messages are cut where … stands."
scene: {type: terminal, host: "root@relay", prompt: "#", from: "syslog-pipeline-transport-frr, Task 3 on relay (rsyslog 8.2504)"}
simulate:
  - caption: "With the link cut, r2's 1,000 lines wait in the queue. On restart rsyslog wrote them to the spool: about 494 kilobytes (KB) of data and a small index file (.qi)."
    run:
      cmd: "ls -l /var/spool/rsyslog"
      out: |
        -rw------- 1 root root 493794 Dec 25 23:05 fwd-logs.00000001
        -rw------- 1 root root    562 Dec 25 23:05 fwd-logs.qi
      hl: {fwd-logs.00000001: info, fwd-logs.qi: info}
  - caption: "After the restart, rsyslog found the files and started again with all 1,000 messages. The link was still cut, so it suspended the action and kept retrying."
    run:
      cmd: "journalctl -u rsyslog | tail -n 3"
      out: |
        … queue[DA]: queue files exist on disk, re-starting with 1000 messages. …
        … cannot connect to 192.168.20.10:514 (took 0.0 seconds): Connection refused …
        … action 'action-2-builtin:omfwd' suspended (module 'builtin:omfwd'), retry 0. …
      hl: {"re-starting with 1000 messages": ok, "Connection refused": warn}
  - caption: "Once the outage table was gone, the next retry connected and the queue drained. On logs: every number, and one line twice."
    run:
      cmd: "seqcount outage-test   # on logs"
      out: "outage-test: 1001 lines, 1000 of 1000 numbers, 0 missing, 1 duplicates"
      hl: {"0 missing": ok, "1 duplicates": warn}
```
<!-- /only -->

**Task 3.** On `relay`, take the loss off the link, and give the forward a disk-assisted queue:

```bash on:relay
tc qdisc del dev eth5 root
cat > /etc/rsyslog.d/forward/logs.conf <<'CONF'
action(type="omfwd" target="192.168.20.10" port="514" protocol="tcp" TCP_Framing="octet-counted"
       template="pyite-5424"
       queue.type="LinkedList" queue.size="10000" queue.filename="fwd-logs" queue.spoolDirectory="/var/spool/rsyslog"
       queue.maxDiskSpace="100m" queue.saveOnShutdown="on"
       action.resumeRetryCount="-1" action.resumeInterval="5")
CONF
systemctl restart rsyslog
```

| New setting | Meaning |
|---|---|
| `queue.filename="fwd-logs"` | makes the queue disk-assisted; its files are named `fwd-logs.*` |
| `queue.spoolDirectory="/var/spool/rsyslog"` | where those files go |
| `queue.maxDiskSpace="100m"` | at most 100 megabytes (MB) of files, so a long outage can't fill the relay's disk; at the cap the queue is full |
| `queue.saveOnShutdown="on"` | when rsyslog stops, write what's still in memory to disk |
| `action.resumeInterval="5"` | wait 5 seconds between attempts to reconnect (it grows after many failures) |

Now the outage. On `relay`, cut the link:

```bash on:relay
nft -f - <<'NFT'
table inet outage {
  chain out {
    type filter hook output priority 0;
    oifname "eth5" tcp dport 514 reject with tcp reset
  }
}
NFT
```

On `r2`, send 1,000 lines with `seqsend outage-test 1000`. On `relay`, restart rsyslog in the middle of the outage, look at the spool, and read what rsyslog says:

```bash on:relay
systemctl restart rsyslog
ls -l /var/spool/rsyslog
journalctl -u rsyslog | tail -n 6
```

Then end the outage, and count on `logs` about 15 seconds later:

```bash on:relay
nft delete table inet outage
```

```bash on:logs
seqcount outage-test
```

```text
outage-test: 1001 lines, 1000 of 1000 numbers, 0 missing, 1 duplicates
```

**What happened.** With the link cut, every attempt to connect got a reset at once, and rsyslog **suspended** the action: it stopped trying for `resumeInterval` seconds at a time, while new lines went into the queue.

The restart stopped rsyslog with 1,000 lines in the queue; `saveOnShutdown` wrote them to `fwd-logs.00000001`, with the queue's bookkeeping in `fwd-logs.qi`. The new rsyslog read both and started again with 1,000 messages.

<!-- only: srl -->
When you deleted the outage table, the next retry, within 5 seconds, connected, and the queue sent everything it held. In this run the whole backlog had reached `logs` about 14 seconds after the link came back. The one duplicate is at-least-once delivery: the relay sent again a line it couldn't be sure had arrived.
<!-- /only -->
<!-- only: frr -->
When you deleted the outage table, the next retry, within 5 seconds, connected, and the queue sent everything it held. In this run the whole backlog had reached `logs` within 6 seconds of the link coming back (the first count, at 23:05:30, already read 1,001 lines; the table went at 23:05:24). The one duplicate is at-least-once delivery: the relay sent again a line it couldn't be sure had arrived.
<!-- /only -->

<details class="deeper"><summary>Going deeper: watermarks and retry backoff in rsyslog</summary>

In a disk-assisted queue, rsyslog uses two thresholds to avoid thrashing between memory and disk ([rsyslog, queue parameters](https://www.rsyslog.com/doc/rainerscript/queue_parameters.html)). By default the queue starts writing to disk when it reaches its high watermark (90% of the queue size) and keeps writing until it falls to its low watermark (70%). It then holds there, still taking new items in memory, and goes back to memory-only when the on-disk queue is empty. So the queue does not start and stop writing at one single size.

On the retry side, if retries keep failing, rsyslog extends the interval: after each 10 retries it grows by the base resume interval, up to the maximum resume interval (1800 seconds by default), which the documentation says is to prevent excessive resource use for retries ([rsyslog, actions](https://www.rsyslog.com/doc/configuration/actions.html)).

</details>

```quiz
question: "The outage lasts a week instead of a minute, and the routers keep logging. What limits how much the relay can hold?"
choices:
  - text: "queue.maxDiskSpace: the spool grows until 100 MB, and then the queue is full"
    correct: true
    why: "The disk part of the queue takes over when memory is full, and maxDiskSpace caps it so the relay's own disk can't fill. A queue at its cap can hold no more lines."
  - text: "Nothing: a disk-assisted queue keeps every line, however long the outage"
    why: "It keeps lines only up to its caps, queue.size in memory and queue.maxDiskSpace on disk."
  - text: "resumeRetryCount: the queue is dropped after that many attempts"
    why: "resumeRetryCount=\"-1\" means retry forever; the queue is never thrown away for retrying too long."
```

## Part 4 — TLS: a hop no one can read or forge

Every line so far crossed the link to `logs` in the clear. Anyone who can see that link reads every router's logs; anyone who can reach port 514 on `logs` can add lines that look like `r2`'s.

RFC 6587 (plain TCP syslog) is Historic and has no assigned port, and its Internet Engineering Steering Group (IESG) note says plain TCP syslog lacks the ability to enable strong security and recommends the TLS transport ([RFC 6587](https://www.rfc-editor.org/rfc/rfc6587.html)).

TLS closes both gaps: RFC 5425 runs syslog inside a TLS connection on TCP port 6514 (§4.1), with the same octet counting inside, and counters the masquerade, modification and disclosure threats that RFC 5425 §2 describes (§3).

TLS encrypts the bytes and lets each end check who the other is with a **certificate**: a public key with a name, signed by a **certificate authority (CA)** that both ends trust.

`logs` is already listening on 6514. When the lab started, it made a small CA of its own, the lab CA, signed a certificate for the name `logs` with it, and publishes the CA's certificate (never its key) at `http://logs:8080/ca.pem`. The relay needs that certificate to check whom it's talking to.

```show
title: The relay's forward to logs, over TLS 6514
text: "After Task 4, the relay's one connection to logs moves to port 6514. The packets still carry each line, but only as encrypted TLS records: a capture on the link shows sizes and times, no text."
live:
  link: relay:eth5
  filter: tcp port 6514
  label: syslog over TLS
  color: "#2f9e44"
simulate:
  - caption: "The relay fetches the lab CA's certificate, never its key, from http://logs:8080/ca.pem."
    send:
      - {path: [relay, logs], label: GET /ca.pem, color: "#868e96"}
      - {path: [logs, relay], label: CA certificate, color: "#868e96", at: 0.9}
  - caption: "After Task 4, the relay opens its one connection to port 6514, and logs presents its certificate, CN=logs."
    send: [{path: [logs, relay], label: certificate CN=logs, color: "#1c7ed6"}]
  - caption: "In x509/name mode the relay makes two checks: the lab CA signed it, and it names logs, the permitted peer. Both pass."
    ports: {relay:eth5: {text: verified logs, tone: ok}}
  - caption: "Each line now crosses inside encrypted TLS records, octet counting inside: a capture on the link shows sizes and times, no text."
    send: [{path: [relay, logs], label: TLS record, color: "#2f9e44"}]
```

**Task 4.** On `relay`, fetch the lab CA's certificate, move the forward to TLS, and restart rsyslog:

```bash on:relay
mkdir -p /etc/rsyslog.d/tls
curl -s -o /etc/rsyslog.d/tls/lab-ca.pem http://logs:8080/ca.pem
cat > /etc/rsyslog.d/forward/logs.conf <<'CONF'
action(type="omfwd" target="logs" port="6514" protocol="tcp" TCP_Framing="octet-counted"
       StreamDriver="gtls" StreamDriverMode="1" StreamDriverAuthMode="x509/name" StreamDriverPermittedPeers="logs"
       StreamDriver.CAFile="/etc/rsyslog.d/tls/lab-ca.pem"
       template="pyite-5424"
       queue.type="LinkedList" queue.size="10000" queue.filename="fwd-logs" queue.spoolDirectory="/var/spool/rsyslog"
       queue.maxDiskSpace="100m" queue.saveOnShutdown="on"
       action.resumeRetryCount="-1" action.resumeInterval="5")
CONF
systemctl restart rsyslog
```

| New setting | Meaning |
|---|---|
| `target="logs"`, `port="6514"` | connect by name, to the TLS port. The name matters: it's what the certificate is checked against |
| `StreamDriver="gtls"` | send through rsyslog's GnuTLS driver (the `rsyslog-gnutls` package) instead of plain TCP |
| `StreamDriverMode="1"` | TLS only: a connection that can't do TLS isn't used |
| `StreamDriverAuthMode="x509/name"` | accept `logs` only if its certificate is signed by the trusted CA **and** carries a permitted name |
| `StreamDriverPermittedPeers="logs"` | the permitted name |
| `StreamDriver.CAFile` | the CA certificate to trust, for this action only |

The CA certificate goes in `/etc/rsyslog.d/tls/`, a folder rsyslog may read: the PYITE machine's AppArmor profile for rsyslogd (a list of what one program may touch) confines it to its own configuration folders, and a file elsewhere, such as under `/etc/pki`, is refused with "Permission denied". `logs` keeps its own certificate and key in the same place.

The CA file is set on the action, not with rsyslog's `global()` settings, because this file is included inside the `from-routers` ruleset, where `global()` isn't allowed. The queue settings stay as they were in Task 3: TLS changes how lines travel, not how they wait.

Check the certificate from the relay the way rsyslog does, with the same CA and name:

```bash on:relay
openssl s_client -connect logs:6514 -CAfile /etc/rsyslog.d/tls/lab-ca.pem -verify_hostname logs -brief </dev/null
```

```text
Connecting to 192.168.20.10
CONNECTION ESTABLISHED
Protocol version: TLSv1.2
Ciphersuite: ECDHE-ECDSA-AES256-GCM-SHA384
Peer certificate: CN=logs
Hash used: SHA256
Signature type: ecdsa_secp256r1_sha256
Verification: OK
Verified peername: logs
```

<!-- only: srl -->
(Two lines are cut: a long list of signature algorithms, and a note that no server name was sent.) Read it from the bottom up.
<!-- /only -->
<!-- only: frr -->
(Five lines are cut, from this lab's measured run: a note that no server name was sent, a long list of signature algorithms, the point formats, the temporary key, `X25519, 253 bits`, and `DONE`.) Read it from the bottom up.
<!-- /only -->

`Verified peername: logs` and `Verification: OK` are the two checks rsyslog makes in `x509/name` mode: the certificate names `logs`, and the lab CA signed it. `Peer certificate: CN=logs` is the certificate `logs` sent, an elliptic-curve key (`ecdsa_secp256r1`) that `logs` made at the start of the lab.

`ECDHE-ECDSA-AES256-GCM-SHA384` says how the two ends agreed on keys (ephemeral elliptic-curve Diffie-Hellman, signed with that key) and how they encrypt (AES-256 in Galois/Counter Mode, GCM). GnuTLS on `logs` and OpenSSL on the relay agreed on TLS 1.2.

Then send numbered lines over the new hop, on `r2`: `seqsend tls-test 1000`. On `logs`, look at the connection and count:

```bash on:logs
ss -tn state established '( sport = :6514 )'
seqcount tls-test
```

<!-- only: srl -->
```text
Recv-Q Send-Q Local Address:Port Peer Address:Port
0      0      192.168.20.10:6514 192.168.20.1:58554
tls-test: 1000 lines, 1000 of 1000 numbers, 0 missing, 0 duplicates
```
<!-- /only -->
<!-- only: frr -->
```text
Recv-Q Send-Q Local Address:Port Peer Address:Port
0      0      192.168.20.10:6514 192.168.20.1:34010
tls-test: 1000 lines, 1000 of 1000 numbers, 0 missing, 0 duplicates
```
<!-- /only -->

One established connection, from the relay (192.168.20.1) to port 6514, and every numbered line in the archive. The relay's journal (`journalctl -u rsyslog | tail -n 5`) shows two warnings when the forward connects:

<!-- only: srl -->
```text
… rsyslogd[466]: warning: certificate file is not set [v8.2504.0 try https://www.rsyslog.com/e/2330 ]
… rsyslogd[466]: warning: key file is not set [v8.2504.0 try https://www.rsyslog.com/e/2331 ]
```
<!-- /only -->
<!-- only: frr -->
```text
… rsyslogd[867]: warning: certificate file is not set [v8.2504.0 try https://www.rsyslog.com/e/2330 ]
… rsyslogd[867]: warning: key file is not set [v8.2504.0 try https://www.rsyslog.com/e/2331 ]
```
<!-- /only -->

They're expected here: the relay has no certificate of its own, because only the relay checks the other end. Read on for what that leaves open.

**What happened.** After the restart, the relay's forward opened a TCP connection to `logs` on 6514 and ran a TLS handshake over it. `logs` sent its certificate; the relay checked that the lab CA signed it and that it names `logs`, then both ends agreed on keys.

From then on each syslog line, with its length in front, went inside encrypted TLS records. `logs` decrypted them and filed the lines in the archive exactly as before, so everything after the relay, Alloy and Loki included, saw no difference.

Here only the relay checks the other end. `logs` takes TLS from anyone (`streamDriver.authMode="anon"` on its input), so a stranger who can reach 6514 can still send lines. A site that wants only its relays to send gives each relay a certificate of its own and has the collector check it too: **mutual TLS**.

```quiz
question: "On relay, you set StreamDriverPermittedPeers=\"collector\" instead of \"logs\" and restart rsyslog. What happens to the lines r2 sends?"
choices:
  - text: "The relay refuses logs' certificate, because it doesn't carry that name, and the lines wait in its queue"
    correct: true
    why: "In x509/name mode the certificate must be signed by the trusted CA and carry a permitted name. logs' certificate names logs, so every connection is refused and the queue holds the lines until the name is fixed or the queue is full."
  - text: "They arrive as before: the CA signed the certificate, so the name doesn't matter"
    why: "That's x509/certvalid mode. x509/name checks the name too, which is what stops a machine with any certificate from this CA pretending to be the collector."
  - text: "The relay falls back to plain TCP on 514"
    why: "StreamDriverMode=\"1\" means TLS only, so the forward has no plain-text fallback."
```

## Summary

- You sent numbered lines over UDP, TCP and TLS and counted what arrived, because syslog has no sequence numbers and loss doesn't show in the logs.
- Over UDP, every datagram the lossy link dropped was a lost line, and neither end knew.
- Over TCP, the same loss cost resends and a little delay, and every line arrived.
- TCP can't help when there is no connection. The relay's action queue holds the lines until the collector is back.
- A queue in memory is lost when rsyslog restarts. A disk-assisted queue that is saved on shutdown kept all 1,000 lines through a restart in the middle of an outage.
- A queue that retries delivers each line at least once, so a duplicate after an outage is normal.
- A queue is only as large as its limits, so size its disk space for the longest outage you plan to survive.
- TLS encrypts the hop and lets the relay check the collector's certificate and name. Here the collector checks no one; mutual TLS would close that gap.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| netem | Linux's network emulator, a queueing discipline that delays, reorders or drops packets | Concepts for this lab |
| Segment | One of the pieces in which TCP sends its stream; a lost one is resent | Concepts for this lab |
| Action queue | The queue in front of one rsyslog action, here the forward to the collector | Concepts for this lab |
| Disk-assisted queue | A queue that works in memory and spills to files when it reaches its high watermark | Concepts for this lab |
| High watermark | The fill level at which the queue starts writing to disk, 90% by default | Concepts for this lab |
| At least once | Never lost, sometimes delivered twice, because the sender can't know what arrived | Concepts for this lab |
| Suspended action | An output rsyslog has stopped trying for a while after a failed attempt | Part 3 |
| Certificate | A public key with a name, signed by a certificate authority | Part 4 |
| Certificate authority (CA) | The signer both ends trust | Part 4 |
| Mutual TLS | TLS in which the collector checks each relay's certificate too | Part 4 |

## Verify

From the **Checks** panel, or in a terminal:

<!-- only: srl -->
```console
labctl check syslog-pipeline-transport
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check syslog-pipeline-transport-frr
```
<!-- /only -->

## Security lens

- **What an attacker could do:** someone who can cut or flood the link between relay and collector can make lines disappear over UDP without a trace, or, over TCP, make them pile up in the relay until its queue is full. Stopping the collector for long enough has the same effect.
- **How you'd notice:** the relay says so. `journalctl -u rsyslog` on `relay` shows each suspension (`suspending action`) and each failed connect, and the spool directory grows. Watch both: a growing spool means the collector isn't getting the lines.
- **How you'd stop it:** forward over TCP with a disk-assisted queue, as now, so an outage delays lines instead of losing them; size `queue.maxDiskSpace` for the longest outage you plan to survive; and keep the hop on TLS, as after Task 4, so no one in between can read or change lines. Add mutual TLS so only your relays can send.
- **Duplicates aren't an attack:** one repeated line after an outage is the queue's at-least-once delivery. Many identical lines from one sender at once deserve a closer look.

## Further consideration

1. 5% loss is a bad link. At 0.1%, how many of a busy router's 100,000 lines a day would UDP lose, and would you notice them missing?
2. The disk-assisted queue survived a restart of rsyslog. What would it not survive, and where else could a site keep logs safe during an outage?
3. A duplicate line after an outage is harmless to read. Where could it give a wrong answer: in a count of failed logins, or in an alert on "5 of these in a minute"?


## Reference

- [RFC 5426](https://www.rfc-editor.org/rfc/rfc5426.html): syslog over UDP, one message per datagram, no acknowledgement (Part 1), fragmentation (§3.2, §4.1) and congestion control (§4.3) (Concepts).
- [RFC 6587](https://www.rfc-editor.org/rfc/rfc6587.html): syslog over TCP and octet counting (§3.4.1) (Part 2), and its Historic status and IESG note (Part 4).
- [Rainer Gerhards, "why does the world need another syslogd?"](https://rainer.gerhards.net/2007/08/why-doesworld-need-another-syslogd.html), 2007: rsyslog's author (Introduction).
- [RFC 9293](https://www.rfc-editor.org/rfc/rfc9293.html): TCP, acknowledgement and retransmission (Part 2).
- [tc-netem(8)](https://man7.org/linux/man-pages/man8/tc-netem.8.html): the network emulator queueing discipline and `loss` (Part 1).
- [rsyslog, queues](https://www.rsyslog.com/doc/concepts/queues.html) and [queue parameters](https://www.rsyslog.com/doc/rainerscript/queue_parameters.html): in-memory, disk and disk-assisted queues, high and low watermarks and their defaults, `saveOnShutdown` (Part 3).
- [rsyslog, omfwd](https://www.rsyslog.com/doc/configuration/modules/omfwd.html): `protocol`, `TCP_Framing` and templates (Parts 1 and 2).
- [rsyslog, actions](https://www.rsyslog.com/doc/configuration/actions.html): `action.resumeRetryCount`, `action.resumeInterval`, the maximum resume interval and suspension (Part 3).
- [RFC 5425](https://www.rfc-editor.org/rfc/rfc5425.html): syslog over TLS, threats (§2, §3) and port 6514 (§4.1) (Part 4).
- [rsyslog, Encrypting Syslog Traffic with TLS](https://docs.rsyslog.com/doc/tutorials/tls_cert_summary.html): a lab CA and machine certificates (Part 4).
- [rsyslog, gtls Network Stream Driver](https://docs.rsyslog.com/doc/concepts/ns_gtls.html): the x509/name and x509/certvalid modes (Part 4).
- [rsyslog, omfwd](https://docs.rsyslog.com/doc/configuration/modules/omfwd.html): `StreamDriver`, `StreamDriver.CAFile` and the TLS-only mode (Part 4).
- [nftables wiki, Quick reference](https://wiki.nftables.org/wiki-nftables/index.php/Quick_reference-nftables_in_10_minutes): tables, the `output` hook and `reject with tcp reset` (Part 3).
