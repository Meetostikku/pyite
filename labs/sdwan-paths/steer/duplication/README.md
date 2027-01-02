# Duplication: voice down both paths at once

## Introduction

**What duplication is.** Sending every packet of a class down two paths at once, and letting the far end
keep whichever copy arrives first. It doesn't wait for a measurement to prove a path bad: it hides the loss
as it happens.

**The problem it solves.** Steering moves a class away from a bad path, but only after a window of probes
has seen the loss, and not at all when every path is losing packets. If two paths lose packets at random
and independently of each other, a packet is lost only when both of its copies are.

**Where it came from.** The standard for duplicating Real-time Transport Protocol (RTP) streams is Request for Comments (RFC) 7198, from April 2014; its authors and
the problem they set out to solve are in `paths-reading-policy`. What makes the copies removable is older: RTP's
sequence numbers, whose history is in a fold in Concepts.

**Where it's used today.** Cisco's Catalyst Software-Defined Wide Area Network (SD-WAN) offers packet duplication, with the edge at the remote site discarding the copies it doesn't need
([Cisco, packet duplication](https://www.cisco.com/c/en/us/support/docs/routers/sd-wan/224679-configure-packet-duplication-using.html)).

**Where this lab fits.** This is the seventh lab of the `paths-steer` series in the SD-WAN paths module, after
`paths-steer-three-transports`. The last lab, `paths-steer-overlay-qos`, turns to a fault that no choice of
path fixes: a queue.

## Before you start

- `paths-steer-three-transports`: three transports, and the last resort.
- `paths-reading-policy`: duplication and forward error correction, when they help and when they hurt.
- `voip-reading-sdp-and-rtp` and `voip-rtp-quality-jitter-and-loss`: the Real-time Transport Protocol (RTP), its sequence numbers, and a phone's loss and jitter statistics.

## Scenario

Both of branch 1's wired lines are having a bad week: each loses a few percent of what the branch sends,
at random, each on its own. Steering can't help, since no path meets voice's limits, and the
Long-Term Evolution (LTE) link costs money. Send every voice packet down both paths and let the receiving phone keep whichever
copy arrives first.

## Concepts for this lab

### Copies on the edge, removal at the phone

**The problem.** Even a fast steering loop only moves traffic *after* a window of probes proves a path is degraded—and when both wired paths are losing random packets at the same time, steering between them cannot escape the loss at all. Sending every voice packet down two independent tunnels at once removes reaction time from the equation.

`duplicate: true` under a class makes the agent add one rule per match to an nftables chain `copies`, in the
forward hook of the `ip` family. One of the two from this lab's run in Part 1, with voice on the Internet
tunnel at that moment:

```text
oifname "wgi-hq" udp dport 4000-4999 dup to 10.201.0.2 device "wgm-hq" accept
```

Every voice packet leaving through the chosen tunnel is copied, and the copy is sent through the next tunnel
in `prefer` to the far end's tunnel address. The far edge forwards both to the phone. Nothing on the way
removes the second copy in this lab: the phone does. RTP numbers its packets (Request for Comments (RFC) 3550), and a receiver that has played
a sequence number already drops a packet with the same number again.

RFC 7198 describes this for RTP
streams sent twice on purpose, and calls the removal de-duplication: whoever does it, the receiver or a
node on the way, matches the copies by their RTP synchronization source (SSRC) and sequence number (RFC 7198 §3.2).

Products usually do it at the far edge, so the far Local Area Network (LAN) sees one copy: in Cisco Catalyst Software-Defined Wide Area Network (SD-WAN), the edge at the
remote site discards the copies it doesn't need (Reference).

<details class="deeper"><summary>Going deeper: where RTP's sequence numbers came from</summary>

RTP's sequence numbers are part of its current specification, RFC 3550 of July
2003, by Henning Schulzrinne of Columbia University, Stephen L. Casner, Ron Frederick and Van Jacobson,
which obsoletes RFC 1889 ([RFC 3550](https://www.rfc-editor.org/rfc/rfc3550.html)).

</details>

### What it costs

**The trade-off and the congestion boundary.** Duplication consumes the whole of voice's bandwidth a second time on the second path for as long as the class is duplicated. Against independent random loss on two paths it is a strong trade: a packet is lost only if both copies are, about 5% × 5% = 0.25% with 5% on each.

Against loss caused by a full link, RFC 7198 §7 is explicit: RTP duplication **MUST NOT** be used when congestion is the primary cause of packet loss, because sending a second copy adds load to a bottleneck that is already dropping packets and makes congestion worse. Duplication belongs on managed capacity protecting critical streams against temporary link or element failures.

## Part 1: copy voice

```show
title: One voice packet, two tunnels
text: Step through a voice packet from pc1 copied into the second tunnel.
simplifies: One packet; voice is on the private WAN here, and the copy goes over the Internet.
simulate:
  - caption: br1 sends pc1's voice packet into wgm-hq, the class's tunnel. On the way out, the copies chain duplicates it.
    send: [{path: [pc1, br1, mpls, hq], label: "RTP seq 100", color: "#e8590c"}]
  - caption: The copy goes to hq's address on the Internet tunnel, 10.202.0.2, through wgi-hq. hq forwards both to srv.
    send: [{path: [br1, inet, hq], label: "RTP seq 100 (copy)", color: "#c2255c"}, {path: [hq, srv], label: "two seq 100", color: "#e8590c", at: 1}]
```

**Task 1.** On `ctl`, take LTE out of voice's list again and turn duplication on, then publish:

```yaml
  voice:
    match: {udp: 4000-4999}       # the softphones' media (RTP) and the voice-like iperf3 stream
    dscp: 46                      # marked EF at the edge; its probes carry EF too
    duplicate: true               # a copy of every packet down the next path in prefer too
    prefer: [mpls, inet]
```

```bash on:ctl
sdwan-ctl publish
```

```bash on:br1
nft list chain ip sdwan copies
```

```text
table ip sdwan {
	chain copies {
		type filter hook forward priority filter; policy accept;
		oifname "wgi-hq" udp dport 4000-4999 dup to 10.201.0.2 device "wgm-hq" accept
		oifname "wgi-hq" udp sport 4000-4999 dup to 10.201.0.2 device "wgm-hq" accept
	}
}
```

(This was captured a little after Task 2's loss started, when voice happened to be on the Internet: the
copies then go into `wgm-hq`, to `hq`'s private-WAN address. With voice on `wgm-hq` the rules point the
other way.)

### What happened

The agent wrote two rules, one for each direction of the class's match, both on packets leaving through
the class's current tunnel. When the controller moves voice, the agent rewrites them the other way round:
the copies always take the other wired path.

```quiz
question: "Why does each copy rule end in accept?"
choices:
  - text: "A packet from port 4000 to port 4000 matches both rules; accept stops it being copied twice"
    correct: true
    why: "Both phones send RTP from and to port 4000. Without accept, the second rule would copy the packet again."
  - text: "Without accept the original packet would be dropped"
    why: "The chain's policy is accept; the original goes on either way."
  - text: "dup needs a verdict after it"
    why: "dup is a statement and works without one; the verdict is about the second rule."
```

## Part 2: two lossy paths

```show
title: Neither path meets voice's limits
text: Step through both wired paths losing 5% of what br1 sends.
simplifies: The controller's moves between the two paths are drawn as one.
start:
  ports: {mpls:eth1: {text: "loss 5%", tone: bad}, inet:eth1: {text: "loss 5%", tone: bad}}
simulate:
  - caption: br1's probes see about 5% loss on both tunnels. No path meets voice's 1%, so each round the controller keeps or takes the least lossy.
    send: [{path: [br1, mpls, hq], label: "voice", color: "#e8590c"}, {path: [br1, inet, hq], label: "copies", color: "#c2255c", at: 0.3}]
  - caption: Voice moves between the two now and then, as one sample beats the other. With duplication, every packet goes down both either way.
    send: [{path: [br1, inet, hq], label: "voice", color: "#e8590c"}, {path: [br1, mpls, hq], label: "copies", color: "#c2255c", at: 0.3}]
```

**Predict.** With both paths losing 5% and LTE out of the list, what will the controller do with voice?

**Task 2.** On `mpls` and on `inet`, make each lose 5% of what it sends toward `hq`:

```bash on:mpls
tc qdisc replace dev eth1 root netem loss 5%
```

```bash on:inet
tc qdisc replace dev eth1 root netem loss 5%
```

Wait half a minute, then on `ctl`:

```bash on:ctl
sdwan-ctl log | tail -5
sdwan-ctl paths br1
```

```text
03:09:57 br1 voice: mpls -> inet (mpls: loss 2.1 % > 1 %)
03:09:57 br1 bulk: inet -> mpls (inet: loss 6.2 % > 5 %)
03:10:04 br1 bulk: mpls -> inet (mpls: loss 6.3 % > 5 %)
03:10:08 br1 voice: inet -> mpls (inet: loss 4.2 % > 1 %; no path meets the limits)
03:10:15 br1 bulk: inet -> mpls (inet: loss 5.3 % > 5 %)
br1: report 2 s ago
  tunnel   dscp loss % delay ms jitter ms   (from this site toward the far end)
  wgi-hq     46    4.2     1.37      1.63
  wgi-hq      0    5.3     1.66      2.11
  wgl-hq     46      0    35.08      6.06
  wgl-hq      0      0    34.77       7.1
  wgm-hq     46    3.1     1.47      1.63
  wgm-hq      0    2.1     1.07      1.27
  class bulk: via mpls, 5 moves in the last 60 s
  class voice: via mpls, 4 moves in the last 60 s
```

The LTE tunnel is clean, but voice's list no longer has it.

### What happened

Neither wired path meets voice's 1% for long: the first move leaves the private WAN when its window reads
2.1%, and once both read over 1%, every move says "no path meets the limits": the controller takes the least
lossy path at each break, and the samples of the two 5% paths take turns being the lesser. Bulk does the same
around its own 5% limit. That is flapping again, and here it does no harm,
because whichever path voice is on, its copies take the other.

```quiz
question: "Why doesn't this flapping hurt the calls the way it did in paths-steer-hysteresis?"
choices:
  - text: "Every voice packet goes down both paths whatever the choice, so a move changes only which copy is the original"
    correct: true
    why: "The receiver keeps the first copy of each sequence number; which tunnel carried it doesn't matter."
  - text: "The controller stops moving duplicated classes"
    why: "It still moves them, as the log shows."
  - text: "The hold time prevents it"
    why: "The hold applies to returns; these moves are breaks of the leave limit."
```

## Part 3: a call

```show
title: The phone throws the copies away
text: Step through srv's phone receiving the two copies of each packet.
simplifies: Two packets of the call; the counts are from the run.
simulate:
  - caption: Copy A of seq 100 arrives through one tunnel and is played. Copy B arrives a moment later through the other.
    send: [{path: [hq, srv], label: "seq 100 (A)", color: "#e8590c"}, {path: [hq, srv], label: "seq 100 (B)", color: "#c2255c", at: 0.5}]
    ports: {srv:eth1: {text: "dup +1", tone: info}}
  - caption: For seq 101, the first copy was lost on its path; the other copy arrives and is played. Nothing is missing.
    send: [{path: [hq, srv], label: "seq 101 (B)", color: "#c2255c"}]
    ports: {srv:eth1: {text: "loss 0", tone: ok}}
```

**Predict.** Each path loses 5%. What loss will `srv`'s phone count with duplication on?

**Task 3.** Call `srv` from `pc1`, wait 20 seconds, and read `srv`'s statistics for the call:

```bash on:pc1
phone call sip:1002@10.0.0.10
```

```bash on:srv
phone cli call dump_q
grep -A3 'RX pt=' /var/log/phone.log | tail -4
phone hangup
```

`call dump_q` writes the call's statistics to the phone's log. The receive (`RX`) part:

```text
       RX pt=0, last update:00h:00m:02.072s ago
          total 3.3Kpkt 532.4KB (665.6KB +IP hdr) @avg=121.4Kbps/151.7Kbps
          pkt loss=0 (0.0%), discrd=1 (0.0%), dup=1556 (46.8%), reord=24 (0.7%)
                (msec)    min     avg     max     last    dev
```

And on `br1`, the voice counters per tunnel:

```text
	counter voice_wgm_hq {
		packets 5714 bytes 1139960
	counter voice_wgi_hq {
		packets 5716 bytes 1140360
```

For comparison, the same call with `duplicate: true` removed from the intent (and published):

```text
       RX pt=0, last update:00h:00m:01.742s ago
          total 1.9Kpkt 312.1KB (390.2KB +IP hdr) @avg=61.4Kbps/76.8Kbps
          pkt loss=81 (4.0%), discrd=0 (0.0%), dup=0 (0.0%), reord=0 (0.0%)
                (msec)    min     avg     max     last    dev
```

### What happened

With duplication, `srv`'s phone lost nothing: `pkt loss=0`. It received 3.3 thousand packets, of which
1556 (46.8%) were copies of a sequence number it already had, and it dropped them; 24 arrived out of order,
because the two tunnels' copies race. It received at 121 kbit/s, about twice a G.711 call's 64 kbit/s of
audio. The counters on `br1` show the same: almost exactly as many voice packets into each tunnel. Without
duplication, the same 5% on each path cost the call 81 packets, 4.0%, enough to hear.

```quiz
question: "When would duplication make voice worse instead of better?"
choices:
  - text: "When the loss comes from a full link: the copies add load to the link that is already dropping packets"
    correct: true
    why: "Duplication helps against random loss on independent paths. Against congestion, steering away is the answer."
  - text: "When the two paths have different delays"
    why: "Not worse than without copies, but it costs delay. The fast path's copy usually wins; when that one is lost, the gap is filled by the slow path's copy, which arrives late. To play it, the jitter buffer has to wait as long as the slower path takes, so the call gets the slower path's delay anyway."
  - text: "When the phone uses G.711"
    why: "Any RTP stream carries sequence numbers; the codec doesn't matter."
```

## Summary

- Steering moves traffic after a window of probes shows a problem, and it can't help when every path in a class's list is lossy.
- Duplication sends each packet of a class down two tunnels. A packet is lost only when both copies are, so two paths that each lose 5% independently lose about 0.25% together.
- On the edge, a rule copies every voice packet that leaves through the chosen tunnel into the other wired one. The phone drops the second copy by its RTP sequence number.
- With both wired paths at 5% loss the controller kept moving voice between them. That did no harm here, because the copies always took the other path.
- In the call you measured, the phone lost nothing and dropped 1556 copies. Without duplication the same call lost 81 packets, 4.0%.
- Duplication doubles a class's bandwidth for as long as it is on, and it must not be used against loss caused by congestion.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Duplication | sending every packet of a class down two paths at once | Copies on the edge, removal at the phone |
| De-duplication | matching the copies and dropping all but the first | Copies on the edge, removal at the phone |
| Sequence number | the number RTP gives each packet, by which the receiver recognizes a copy | Copies on the edge, removal at the phone |
| Synchronization source (SSRC) | the field that, with the sequence number, identifies a copy | Copies on the edge, removal at the phone |
| Independent loss | loss on one path that says nothing about loss on the other | What it costs |
| Congestion loss | loss caused by a full link, which copies make worse | What it costs |

## Verify

```console
labctl check paths-steer-duplication
```

## Security lens

- Duplication doubles what a class sends on the second path. A class that can be made to match more
  traffic (a wide port range) doubles that too: keep duplicated classes narrow.
- The copies are encrypted in their tunnel like the originals; nothing about them is visible on the way.
  The far edge forwards both, so its own firewall sees two of everything for that class.

## Further consideration

1. The receiver removed the copies here. What would you need at the far edge to remove them before the LAN,
   and why might you want that?
2. How would you turn duplication on only while no path meets voice's limits?

## Reference

- [RFC 3550](https://www.rfc-editor.org/rfc/rfc3550.html): Schulzrinne, Casner, Frederick and Jacobson, RTP, July 2003, obsoletes RFC 1889; sequence numbers (Concepts and its fold, Part 3)
- [RFC 7198](https://www.rfc-editor.org/rfc/rfc7198.html): Begen (Cisco) and Perkins (University of Glasgow), duplicating RTP streams, April 2014, de-duplication by SSRC and sequence number (§3), congestion control: MUST NOT use when congestion causes loss (§7) (Introduction, Concepts)
- [Cisco: configure packet duplication in Catalyst SD-WAN](https://www.cisco.com/c/en/us/support/docs/routers/sd-wan/224679-configure-packet-duplication-using.html): the remote edge discards the copies (Introduction, Concepts)
- [nftables wiki: Duplicating packets](https://wiki.nftables.org/wiki-nftables/index.php/Duplicating_packets): `dup to … device …` (Concepts, Part 1)
- [tc-netem(8)](https://man7.org/linux/man-pages/man8/tc-netem.8.html): `loss` (Part 2)
- [pjsua](https://docs.pjsip.org/en/latest/specific-guides/other/cli_cmd.html): the `call dump_q` statistics, `pkt loss`, `dup`, `reord` (Part 3)
- Lab runs on Dec 24 and 25 (Part 2's log and view): every output above
