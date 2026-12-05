# Offloads: why captures show 64 KB segments

## Scenario

A colleague sends you a capture from a server and asks why it's sending 6,740-byte packets on a
1,500-byte Ethernet. "Isn't that impossible? Is the network card broken?" In this lab you produce the
same capture, and see where in the stack the big packets exist and where they don't.

## Concepts for this lab

In `tcp-segments-latency-pmtud` and `tcp-segments-latency-mss-clamping` you saw that every segment
crossing our 1,400-byte tunnel carries at most 1,348 bytes of payload (see `tcp-primer` for the
overview). Yet packet captures taken directly on modern Linux servers routinely show segments of
6,740 bytes or even 65,000 bytes. Nothing is broken — you are seeing **segmentation offloads**.

### Why modern kernels slice segments as late as possible

At 10 Gbit/s, 1,500-byte Ethernet frames arrive at over **800,000 packets per second**. Walking the
full Transmission Control Protocol (TCP) and Internet Protocol (IP) stack, allocating headers, and
computing checksums for every single 1,448-byte segment burns huge processor time. Modern Linux
avoids that per-packet overhead with three offloads (all on by default on real servers, switched off
in this series so earlier captures matched the wire):

- **TCP Segmentation Offload (TSO):** TCP builds one large "super-segment" (up to 64 kilobytes (KB))
  with one TCP/IP header and passes it down to the Network Interface Card (NIC). The NIC hardware
  slices it into Maximum Segment Size (MSS)-sized frames, increments each segment's sequence number
  and IP ID, and computes each checksum right before hitting the wire. TSO requires hardware
  transmit (`tx-checksumming`) checksumming to be enabled.
- **Generic Segmentation Offload (GSO):** the software fallback when a NIC (or virtual Ethernet
  pair) lacks hardware TSO. The kernel still carries one super-segment through TCP, routing and
  filtering, and slices it into MSS-sized packets right before handing it to the driver.
- **Generic Receive Offload (GRO):** the mirror image on the **receiving** side. As contiguous
  segments of the same TCP flow arrive from the wire, the driver layer glues them into one large
  super-segment before passing it up to TCP, cutting receive processor cost dramatically.

### Where `tcpdump` taps the stack

Linux's packet capture hook (`AF_PACKET`, used by `tcpdump` and Wireshark) sits **between the
kernel's network stack and the NIC driver**:

- **On send:** `tcpdump` sees packets *before* TSO/GSO slices them (and before transmit checksum
  offload fills in the TCP checksum, which is why host captures also flag outgoing checksums as
  "bad").
- **On receive:** `tcpdump` sees packets *after* GRO has already glued them together.

```mermaid
flowchart TD
  S["client TCP stack"] --> T1["tcpdump tap (send)<br/>sees 6,740 B super-segment"]
  T1 --> TSO["TSO / GSO slices<br/>into MSS-sized frames"]
  TSO --> W["Wire and r1<br/>5 × 1,348 B segments"]
  W --> GRO["GRO on server NIC/driver<br/>glues contiguous segments"]
  GRO --> T2["tcpdump tap (receive)<br/>sees 2,696 B super-segment"]
  T2 --> R["server TCP stack"]
```

Only a capture taken on a router, switch span port, or host with offloads turned off shows true
on-the-wire segment sizes.

## Before you start

- `tcp-segments-latency-pmtud`: the MSS and the path Maximum Transmission Unit (MTU); here, 1,348 bytes of data per segment.

## Cutting segments late

Think of a parcel depot: the van leaves with one sealed crate, and the last-mile courier splits it
into the individual parcels that actually reach the door.

```mermaid
flowchart TD
  A["TCP: one 6,740-byte segment"] --> B["tcpdump on the sender<br/>sees 6,740"]
  B --> C["network card (TSO)<br/>cuts it into 5 x 1,348"]
  C --> D["the wire, and r1:<br/>5 segments of 1,348"]
```

This series turned offloads off on `client` and `server`, so every capture so far showed one
segment per packet. `server` also runs a sink on TCP 9000 that reads anything you send it.

**Predict:** you turn segmentation offload on and upload 3 megabytes (MB). What sizes will the capture on
`client` show, and what will `r1` see on its tunnel interface?

**Task 1.** Turn on checksum and segmentation offload on `client` (TSO needs both), then capture an
upload, counting each packet length:

```bash on:client
ethtool -K eth1 tx on tso on gso on
ethtool -k eth1 | grep -E '^(tx-checksumming|tcp-segmentation-offload|generic-segmentation-offload):'
tcpdump -l -n -i eth1 'tcp dst port 9000 and greater 200' 2>/dev/null | grep -o 'length [0-9]*' | sort | uniq -c | sort -rn | head -5 &
sleep 0.5; head -c 3000000 /dev/zero | socat -u - TCP:192.168.2.10:9000; sleep 3; kill %1
```

Run the same upload while capturing on `r1`:

```bash on:r1
tcpdump -l -n -i eth2 'tcp dst port 9000' 2>/dev/null | grep -o 'length [0-9]*' | sort | uniq -c | sort -rn | head -3
```

### What happened

```text
client:                        r1, eth2:
    430 length 2696                2215 length 1348
    185 length 4044                   3 length 0
     96 length 5392                   1 length 936
     76 length 6740
     39 length 1348
```

Every length in `client`'s capture is an exact integer multiple of `1,348` (`2× = 2,696`,
`3× = 4,044`, `4× = 5,392`, `5× = 6,740`): `tcpdump` tapped the super-segments before GSO/TSO
sliced them. On `r1 eth2`, every single data packet on the wire was `1,348` bytes (plus one final
`936`-byte tail segment and 3 zero-length control packets). Here `eth1` is a virtual Ethernet pair
so the kernel does the cutting, but the capture point is identical on physical hardware NICs.

## The receiving side: GRO

**Predict:** turn GRO on at `client` and download `report.bin`. What sizes will `client`'s capture
show for data coming *in*?

```bash on:client
ethtool -K eth1 gro on
tcpdump -l -n -i eth1 -c 5 'tcp src port 80 and greater 200' 2>/dev/null | grep -o 'length [0-9]*' &
sleep 0.5; curl -s -o /dev/null http://192.168.2.10/report.bin; sleep 1
ethtool -K eth1 gro off
```

```text
length 2696
length 2696
length 2696
```

Two 1,348-byte segments arrived on the wire and were coalesced into one 2,696-byte super-segment
*before* `tcpdump` saw them. Both send-side (TSO/GSO) and receive-side (GRO) captures on a host can
show packets that never existed on the wire. When troubleshooting MTU or segment sizes, always
capture on a router or switch port, or check `ethtool -k` first.

## Verify

```console
labctl check tcp-segments-latency-offloads
```

## Security lens

- A capture on a host isn't the wire. An intrusion detection system or a lawful-intercept tap that
  reads host captures can miss how the traffic was actually split.
- Notice it: packet lengths bigger than the MTU, or Wireshark's "length exceeds MTU" notes; check
  `ethtool -k` before trusting segment sizes.
- Stop it: for evidence or troubleshooting of segment sizes, capture on a span port or a router, or
  turn offloads off on the host for the test.

## Further consideration

1. With TSO, the card computes every checksum. Why does a host capture then often show "incorrect
   checksum" on outgoing packets?
2. GRO glues segments of one flow. Why must a router that *forwards* packets cut them up again
   before sending them on?

## Reference

- [Linux segmentation offloads](https://docs.kernel.org/networking/segmentation-offloads.html): TSO, GSO and GRO
- [ethtool(8)](https://man7.org/linux/man-pages/man8/ethtool.8.html): `-k` and `-K`
- [Wireshark wiki: TCP checksum offload](https://wiki.wireshark.org/CaptureSetup/Offloading): why host captures show big packets and bad checksums
