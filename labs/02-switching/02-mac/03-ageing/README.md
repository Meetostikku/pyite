# Forgetting: MAC ageing

## Scenario

Every machine has a Media Access Control (MAC) address and an Internet Protocol (IP) address. The
switches know pc1 and pc3, and sw2 has a static entry for the recorder. But machines move and
go quiet, and a table that never forgets would keep sending their traffic to empty desks. In this
lab you make sw1 forget sooner and watch what that changes.

| Node | Role | MAC address | IP address | Plugged into |
|---|---|---|---|---|
| `pc1`, `pc2` | PCs, room A | `…:11`, `…:12` | `192.168.1.11`, `.12` | sw1 eth1, eth2 |
| `pc3`, `pc4` | PC and recorder, room B | `…:13`, `…:14` | `192.168.1.13`, `.14` | sw2 eth1, eth2 |

## Concepts for this lab

In `switching-mac-learning` and `switching-mac-flooding`, you watched switches build their
forwarding database (FDB) from source Media Access Control (MAC) addresses and flood unknown
destinations (see `switching-reading-ethernet-vlans` for the full background). This lab explains
how switches *forget* old entries — and why forgetting is essential rather than a flaw.

**Why dynamic entries must age out.** A switch's hardware MAC table has finite capacity, and hosts
do not stay plugged into the same port forever. If a laptop unplugs from room A and plugs into room
B — or if a virtual machine migrates to another physical server — any frame it transmits from its
new port triggers an immediate **MAC move** (overwriting the old port). If it stays *silent* after
moving, however, stale entries would keep forwarding its traffic to the old, empty port until the
entry expires.

**The 300-second default and independent per-switch timers.** Institute of Electrical and
Electronics Engineers (IEEE) 802.1Q (§8.8.3) sets the default **ageing time** to **300 seconds**
(5 minutes). Every switch maintains its own independent FDB and its own ageing timer: shortening
`sw1`'s ageing time to 60 seconds has zero effect on `sw2`, which still remembers idle hosts for
300 seconds. Static entries (like `pc4` on `sw2`) never age out at all.

**Reading Linux FDB timers (`used` vs `updated`).** When you run `bridge -s fdb show br br0`, Linux
prints two counters on every dynamic entry in the form `used <A>/<B>`:

| Counter | What it measures | Resets when… | Drives ageing? |
|---|---|---|---|
| `used` (first number) | Seconds since the bridge last looked up this MAC as a **destination** | Any frame is forwarded *to* this MAC | No |
| `updated` (second number) | Seconds since the bridge last saw a frame **from** this MAC | A frame arrives *from* this source MAC | **Yes** — entry expires when `updated` reaches `ageing_time` |

Because ageing tracks `updated` (source traffic), a host that only *receives* traffic still ages
out even though `used` stays near zero. In Linux, `ageing_time` is configured in **centiseconds**
(hundredths of a second), so `30000` = 300 seconds and `6000` = 60 seconds.

**The ARP-vs-MAC ageing trap.** A host or router's Address Resolution Protocol (ARP) cache often
outlives a switch's 300-second MAC table (many routers default to 4 hours). If a server stops
transmitting for 5 minutes while a router keeps sending it unicast traffic, the switch ages out the
server's MAC while the router never re-ARPs — turning steady unicast traffic into continuous
unknown-unicast flooding until the server speaks again.

## Before you start

- `switching-mac-learning` and `switching-mac-flooding`: learning and flooding.

## Ageing

A switch doesn't keep an entry forever. If it hasn't heard from a MAC address for a while (300
seconds by default in 802.1Q §8.8, the Institute of Electrical and Electronics Engineers (IEEE) standard), it deletes it. This is called **ageing**.

Think about a laptop that moves. If it's unplugged in room A and plugged in in room B, its first
frame from room B updates the tables straight away. If it moves and stays *silent*, the old entry
keeps its traffic going to room A. Ageing limits how long that lasts, and keeps the table small.

```mermaid
stateDiagram-v2
  [*] --> Known: frame from it arrives
  Known --> Known: another frame (timer restarts)
  Known --> Moved: frame arrives on a different port
  Moved --> Known
  Known --> [*]: silent for the ageing time
```

In Linux the ageing time belongs to the bridge, in hundredths of a second: `30000` is 300 seconds.
`bridge -s fdb` shows two timers per entry: `used` (seconds since a frame was last sent *to* it) and
`updated` (seconds since a frame last came *from* it). Ageing goes by `updated`.

**Predict.** If sw1 forgets after 60 seconds, what's in sw1's table 90 seconds after a ping? Does
the *next* ping still work?

**Task 1.** Make sw1 forget idle machines after 60 seconds.

```bash on:sw1
ip link set br0 type bridge ageing_time 6000
cat /sys/class/net/br0/bridge/ageing_time
```

```vendors
ios-xe:
  cmd: mac address-table aging-time 60
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/c9000/lyr2-fwd/cdp-lldp-mac-udld/cdp-lldp-mac-udld-configuration-guide/c-configure-mac.html
junos:
  cmd: set protocols l2-learning global-mac-table-aging-time 60
  doc: https://www.juniper.net/documentation/en_US/junos/topics/reference/configuration-statement/global-mac-table-aging-time-edit-protocols-l2-learning.html
eos:
  cmd: mac address-table aging-time 60
  doc: https://www.arista.com/en/um-eos/eos-data-transfer
```

Run **pc1 pings pc3**, then watch sw1's **Switch** view (or run **sw1's MAC table, with timers**
every 20 seconds or so). Watch sw2's too.

### What happened

About a minute after the last ping, pc1 and pc3 vanish from sw1's table. sw2 still has them: each
switch keeps its own table and its own timers, and sw2's is still 300 seconds. The static entry for
pc4 never ages.

The next ping still works. If pc1 still has pc3's MAC in its Address Resolution Protocol (ARP) cache, it sends the ping straight
away. sw1 doesn't know pc3 any more, so it floods the frame, and learns again from the reply.
Forgetting never breaks connectivity; it costs a little flooding until the switch learns again.

<details class="deeper"><summary>Going deeper: when ARP outlives the MAC table</summary>

Hosts and routers keep their own ARP cache, often much longer than 300 seconds (some routers default
to four hours). A router that keeps sending to a server that rarely replies never needs to ARP for
it, so the server never speaks, and the switch ages it out. Every frame to the server is now unknown
unicast and gets flooded, for hours. The fix is an ARP timeout shorter than the MAC ageing time.

</details>

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check switching-mac-ageing
```

## Security lens

- A table that updates on the next frame can be stolen: a machine that sends from pc3's address moves
  pc3's entry to its own port, and receives pc3's traffic until pc3 speaks again.
- Notice it: `bridge monitor fdb` on a switch prints every entry that appears or moves.
- Stop it: static entries for critical machines, port security, and port authentication (IEEE
  802.1X), which the security track covers.

## Further consideration

1. A shorter ageing time recovers from moves faster but floods more. When would you change it, and
   what would you measure first?
2. An address moving between ports can be a laptop, a virtual machine, a loop or an attacker. How
   would you tell them apart from the switch alone?

## Reference

- [IEEE 802.1Q-2022](https://standards.ieee.org/ieee/802.1Q/10323/): §8.8 ageing of dynamic entries
- [ip-link(8)](https://man7.org/linux/man-pages/man8/ip-link.8.html): the bridge's `ageing_time`
- [bridge(8)](https://man7.org/linux/man-pages/man8/bridge.8.html): the `used`/`updated` timers,
  `bridge monitor fdb`
