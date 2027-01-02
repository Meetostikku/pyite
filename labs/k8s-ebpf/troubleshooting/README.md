# eBPF troubleshooting

## Introduction

**Where this starts.** `ebpf-primer` told how eBPF grew from a packet filter into programs the kernel runs at its hooks, with maps for their state and holders that keep them loaded. The `ebpf-observe` labs then read, traced, counted and attached such programs on a Cilium node.

**What this lab is about.** A site can filter traffic with eBPF programs instead of firewall rules. The filter's behavior then depends on several pieces at once: where the program is attached, which program it is, what its map holds, what keeps it loaded, the tools that manage it, and the rest of the node, which may not be eBPF at all. This lab is practice in reading each of those pieces from the kernel and checking every claim against what the kernel holds.

**Where this lab fits.** This is the last lab of the module, after `ebpf-observe-read`, `ebpf-observe-pwru`, `ebpf-observe-bpftrace` and `ebpf-observe-xdp`. It gives you three tickets on `n1` and `lab`, and uses those labs' tools without teaching them again.

## Before you start

- `ebpf-primer`: programs, maps, hooks, and what keeps a program alive (file descriptors, attachments, pins).
- The `ebpf-observe` series: `ebpf-observe-read` (bpftool on a Cilium node), `ebpf-observe-pwru` (where a packet dies, and why), `ebpf-observe-bpftrace` (counting) and `ebpf-observe-xdp` (an eXpress Data Path (XDP) program, its counters, native and generic mode). This lab uses those tools and doesn't teach them again.

## Scenario

You look after two machines on one lab Local Area Network (LAN): `n1`, a one-node k3s cluster networked by Cilium, and `lab`, a server next to it. The site filters some traffic with eBPF programs instead of firewall rules, all built from one object, `/opt/pyite/ebpf/pyite_filter.o`, which has an XDP program and a tc program that drop Transmission Control Protocol (TCP) or User Datagram Protocol (UDP) traffic to the ports listed in its map `drop_ports`. On lab, the wrapper `port-filter` lists, adds and deletes those ports. Three tickets came in this week:

1. **Ticket 1, team platform:** "Last night we loaded lab's UDP filter to stop the UDP 9999 floods from the cluster LAN. `bpftool` shows the filter loaded and attached on eth1, and port 9999 is in its list, but the floods still arrive at lab."
2. **Ticket 2, team security:** "Change record CR-17: lab's XDP port filter blocks TCP 8082 (lab's old admin page) from the cluster LAN, and nothing else. `port-filter xdp add tcp 8082` said `added tcp 8082`, but n1 still opens the admin page."
3. **Ticket 3, team web:** "This morning we uninstalled the guard tool from n1. Since then, lab can't open n1's page on TCP 8081 at all. There is no guard process anywhere on n1."

Your job: find each cause, fix it where it lives, and confirm the fix from the side that reported it.

| Node | Role | Address |
|---|---|---|
| `n1` | k3s with Cilium 1.20.6; a web page on TCP 8081 | `192.168.10.10/24` eth1 |
| `lab` | server: admin page on TCP 8082; the site's tc and XDP port filters on eth1, pinned under `/sys/fs/bpf/tc` and `/sys/fs/bpf/xdp` | `192.168.10.20/24` eth1 |
| `reg` | lab registry holding Cilium's images | `192.168.10.5/24` eth1 |
| `sw1` | the lab LAN, one Linux bridge | — |

> **What's real here.** The programs, maps, pins and attachments are real kernel objects, read and changed with the real bpftool, ip and pwru. Each node has its own Berkeley Packet Filter (BPF) file system, so nothing pinned on one node is seen on the other.

## Concepts for this lab

### Where an eBPF filter can go wrong

An eBPF filter has more moving parts than a firewall rule. When traffic it should stop gets through, or traffic it shouldn't touch is stopped, the cause can be in any of these, and in more than one at a time:

| Part | What can be wrong | Where you read it |
|---|---|---|
| the attachment | missing; on another interface; on another hook (XDP, tc, a cgroup); in another direction; in another mode (driver or generic); behind another program on the same hook that decides first | `bpftool net show dev <if>`, `ip -d link show dev <if>`, `bpftool cgroup tree` |
| the program | not the one you think: an older load, another object, another tool's program with the same name; logic that tests the wrong field | `bpftool prog show`: id, name, tag, load time, `map_ids`; the source, if you have it |
| its map | an entry missing, or written with the wrong key (byte order, protocol number); the program reading another map than the one you changed; the map's size or type | `bpftool map show`, `bpftool map dump`, `bpftool prog show` (`map_ids`) |
| what keeps it alive | a holder you didn't expect: an open file descriptor, an attachment, a link or a pin, outliving or not outliving the tool that made it | `bpftool prog show` (`pids`), `bpftool link show`, `ls -R /sys/fs/bpf` |
| the tools around it | a script that runs on the wrong node, writes to the wrong pin path, or reports success it didn't check | the script itself (`cat`), and the kernel's state after it ran |
| the rest of the node | not eBPF at all: an nftables rule, reverse-path filtering, a route, Cilium's own policy | `nft list ruleset`, `sysctl net.ipv4.conf.<if>.rp_filter`, `ip route get`, and pwru's drop reason |

### Reading bpftool's answers

Every `bpftool` command asks the kernel, through the `bpf()` system call, what it holds now. It shows the kernel's state, not anyone's intention.

That is what bpftool was added to the kernel tree for: a simple tool for querying and updating BPF objects on the system ([Linux commit 71bb428fe2c1](https://github.com/torvalds/linux/commit/71bb428fe2c19512ac671d5ee16ef3e73e1b49a8)). Programs and maps have no configuration file to read and need no process to show them, so the kernel's answer is the only complete one.

The same goes for drop reasons: since Linux 5.17 the kernel records why it freed a packet, not only where, so that monitoring tools and eBPF programs can tell one kind of drop from another ([Linux commit c504e5c2f964](https://github.com/torvalds/linux/commit/c504e5c2f9648a1e5c2be01e8c3f59d394192bd3)). Who wrote bpftool is in `ebpf-observe-read`, and who wrote drop reasons in `ebpf-observe-pwru`.

| Command | Fields to read |
|---|---|
| `bpftool net show dev <if>` | under `xdp:`, the mode (`driver` or `generic`) and the program id; under `tc:`, the hook and direction (`tcx/ingress` runs on what the interface receives, `tcx/egress` on what it sends), the program name and `prog_id`, and a `link_id` when the attachment was made through a BPF link |
| `bpftool prog show [id <n> \| name <name> \| pinned <path>]` | the id, type, name and tag (a hash of the program's instructions), `loaded_at`, `map_ids`, and `pids`: the processes holding a file descriptor to it, if any |
| `bpftool map show [pinned <path>]` | the map's type, `key` and `value` sizes in bytes, `max_entries` (fixed when the map was created), and its id |
| `bpftool map dump pinned <path>` | every entry, then `Found N elements`; a map with BPF Type Format (BTF) prints keys and values as fields, one without as hexadecimal bytes |
| `bpftool link show` | every BPF link: its id, type, the program it attaches, and where (for tcx: the interface index and direction) |
| `ls -R /sys/fs/bpf` | every pin in this node's BPF file system: programs, maps and links kept by a file name |

### When a change is refused

`bpftool map update` and `map delete` are one `bpf()` call each. When the kernel refuses the call, nothing in the map changes, and bpftool prints the kernel's error and exits with a non-zero status. `bpf(2)` lists the errors a map change can return, among them:

| Error | The kernel's reason |
|---|---|
| `EINVAL` | a malformed request: a wrong key or value size, an unknown flag |
| `EPERM` / `EACCES` | the caller may not change this map |
| `ENOENT` | the key to delete or update with `exist` isn't there |
| `EEXIST` | the key to add with `noexist` is already there |
| `E2BIG` | the map already holds `max_entries` entries |
| `ENOMEM` | the kernel could not allocate memory for the entry |

## How to work a ticket

The **Tests** panel has **Programs on lab's eth1**, **Programs on n1's eth1**, **UDP 9999 flood from n1 to lab (500)** and **Open lab's admin page and n1's page**.

```mermaid
flowchart TD
  A[Reproduce from the side that reported it] --> B[pwru on the receiving node: where does the packet end, and with which reason?]
  B --> C{Ends in an eBPF program, or somewhere else?}
  C -- somewhere else --> K[nftables, rp_filter, routing, policy]
  C -- eBPF, or not at all --> D[bpftool net show on that interface: what is attached, where, in which direction and mode?]
  D --> E[bpftool prog show: whose program is it, and which maps does it use?]
  E --> F[bpftool map show and dump: what does the map hold now?]
  F --> G[Check each claim from the ticket and the tools against what the kernel holds]
  G --> H[ls -R /sys/fs/bpf and bpftool link show: what holds each program?]
  H --> I[Fix it where it lives, within the ticket's limits]
  I --> J[Test again from the reporting side, and with the program's counters or pwru]
```

1. Reproduce it from the side that reported it.
2. Find where the packet ends with pwru, and read the drop reason: it tells an eBPF verdict from a firewall rule or a routing check.
3. Read everything attached on the interface where the traffic arrives, and every field of each line.
4. Read the program's maps, their definitions and their entries.
5. Check every claim, the ticket's and the tools', against the kernel's state: loaded, attached, added, removed.
6. Fix one thing at a time, within the ticket's limits, and check that closed tickets stay closed.

## Part 1 — Ticket 1: a filter that doesn't filter

**Why.** "Loaded and attached" is two facts. A ticket that says both still leaves open where, how, and whether the program ever meets the traffic.

**How.** On lab, `bpftool net show dev eth1` lists the attachments. `port-filter tc list` shows the tc filter's map. The **UDP 9999 flood** test sends 500 datagrams from n1; `bpftool map dump pinned /sys/fs/bpf/tc/maps/filter_stats` before and after shows what the program counted (key 0 passed, key 1 dropped, one value per processor). `pwru --output-tuple 'udp dst port 9999'` on lab shows where each datagram goes.

```show
title: Reading bpftool net show, line by line
text: Step through bpftool net show for n1's eth1 in the ebpf-observe series, a healthy interface with programs on three hooks.
simplifies: The sample from one run of ebpf-observe-xdp; ids change with every load.
scene: {type: terminal, host: n1, prompt: "#", from: "ebpf-observe-xdp, Part 2: bpftool net show dev eth1 on n1 (run 20261224-234704-build-k8s-w4)"}
simulate:
  - caption: "Under xdp: one program, id 47963, attached in driver (native) mode. ip -d link names it."
    run:
      cmd: bpftool net show dev eth1
      out: |
        xdp:
        eth1(10431) driver id 47963

        tc:
        eth1(10431) tcx/ingress cil_from_netdev prog_id 44370 link_id 2330 
        eth1(10431) tcx/egress cil_to_netdev prog_id 44366 link_id 2331 
      hl: {"driver id 47963": info}
  - caption: "Under tc: the hook and its direction. tcx/ingress runs on what eth1 receives; this one is Cilium's cil_from_netdev."
    run: {hl: {"tcx/ingress cil_from_netdev": info}}
  - caption: "tcx/egress runs on what eth1 sends: Cilium's cil_to_netdev. Each line names one program and one direction."
    run: {hl: {"tcx/egress cil_to_netdev": info}}
  - caption: "link_id: Cilium attached both through BPF links. bpftool link show lists them, with the program each one holds."
    run: {hl: {"link_id 2330": info}}
```

**Predict.** The test sends 500 datagrams to lab's UDP 9999. If the filter dropped them, which counter in `filter_stats` would rise by 500? Which would rise if it saw them and passed them, and what would it mean if neither rose?

**Task 1.** Make lab's UDP filter drop the UDP 9999 floods that reach lab. Use the filter that is loaded, and change nothing in its map.

**Observe.** From the reporting side, the symptom is gone: send the flood again and read `filter_stats` and pwru on lab. The ticket's check passes.

<details class="deeper"><summary>After you've fixed it: what happened</summary>

The program, its map and its entry were right all along; the floods simply never passed the program. A tc program attached to one direction runs only on that direction's packets, so a filter on `tcx/egress` decides about what lab sends and never meets what lab receives. "Loaded and attached" says nothing until you know where: `bpftool net show` had the answer from the start, in the direction column of its line, and the program's own counters were the quickest way to see that it never met the traffic.

Once it is on `tcx/ingress`, pwru on lab ends each datagram in `kfree_skb_reason` with `SKB_DROP_REASON_TC_INGRESS`, the reason the kernel records for a packet a tc ingress program dropped.

A test that sends the traffic and reads the program's counters would have caught it the night it was loaded.

</details>

## Part 2 — Ticket 2: a port that stays open

**Why.** A filter decides by what is in its map, and a change to a map is a change to the filter's policy. Whether the change happened is a question for the kernel, not for the tool that made it.

**How.** Reproduce from n1: `nc -z -w2 192.168.10.20 8082` (or the **Open lab's admin page** test). On lab, `port-filter xdp list` shows what the XDP filter drops; `bpftool map show pinned /sys/fs/bpf/xdp/maps/drop_ports` shows the map's definition; `cat /usr/local/bin/port-filter` shows what the wrapper does.

```show
title: Reading a map's definition and its entries
text: Step through bpftool map show and the end of bpftool map dump for one of Cilium's maps on n1 in the ebpf-observe series, a healthy map.
simplifies: The sample from one run of ebpf-observe-read; ids and counts change from run to run.
scene: {type: terminal, host: n1, prompt: "#", from: "ebpf-observe-read, solved: Cilium's backends map on n1 (run 20261225-123949-cur-k8s-ebpf)"}
simulate:
  - caption: "The map's id and type: a hash map. Its name is cut to 15 characters; the pin path says which map it is."
    run:
      cmd: bpftool map show pinned /sys/fs/bpf/tc/globals/cilium_lb4_backends_v3
      out: |
        92435: hash  name cilium_lb4_back  flags 0x1
        	key 4B  value 12B  max_entries 65536  memlock 1050480B
        	pids cilium-agent(3300264)
      hl: {"92435: hash": info}
  - caption: "Key and value sizes in bytes, and max_entries: the most entries this map can ever hold, fixed when it was created."
    run: {hl: {"max_entries 65536": info}}
  - caption: "pids: the processes holding a file descriptor to the map, here the Cilium agent."
    run: {hl: {"pids cilium-agent(3300264)": info}}
  - caption: "The last line of a dump counts the entries it printed."
    run:
      cmd: bpftool map dump pinned /sys/fs/bpf/tc/globals/cilium_lb4_backends_v3 | tail -1
      out: |
        Found 7 elements
      hl: {"Found 7 elements": info}
```

**Predict.** n1 still opens TCP 8082. Name three different states of lab's XDP filter that would each give that symptom. Which reading tells each one apart?

**Task 2.** Make lab's XDP filter drop TCP 8082 from n1, with only change record CR-17's entry in its map.

**Observe.** From the reporting side, the symptom is gone: `nc -z -w2 192.168.10.20 8082` on n1 fails, and `port-filter xdp list` on lab matches CR-17. The ticket's checks pass.

<details class="deeper"><summary>After you've fixed it: what happened</summary>

The program was never at fault: it drops exactly what its map lists. The map, `drop_ports`, was created with `max_entries` 16, and it already held 16 old UDP entries, so the kernel refused the new key with `E2BIG` and kept the map as it was.

The wrapper `port-filter` sends bpftool's error to `/dev/null` and prints `added` whatever happened, so the kernel's clear answer never reached the person who made the change. Deleting the retired entries made room, and the same update then succeeded.

Two habits would have caught it: read the map back after every change, rather than the tool's message about it, and compare a map's entry count with its `max_entries`. A wrapper that exits with the underlying command's status, and an alert as a map nears its limit, stop it happening again.

</details>

## Part 3 — Ticket 3: a port that stays closed

**Why.** A program has no process of its own. Whatever loaded it can be gone while the program still decides every packet's fate at its hook.

**How.** Reproduce from lab: `nc -z -w2 192.168.10.10 8081`. On n1, `pwru --output-tuple 'src host 192.168.10.20 and tcp dst port 8081'` shows where lab's connection ends. `bpftool net show dev eth1` lists everything on the interface the traffic arrives on, whoever loaded it; `ip -d link show dev eth1` shows an XDP program's mode. `bpftool prog show` lists every program with its name and load time, `bpftool link show` every link, and `ls -R /sys/fs/bpf` every pin.

```show
title: Reading bpftool prog show for one program
text: Step through one program's entry in bpftool prog show, a healthy Cilium program from the ebpf-observe series.
simplifies: The sample from one run of ebpf-observe-read; ids and times change with every load.
scene: {type: terminal, host: n1, prompt: "#", from: "ebpf-observe-read, Part 2: bpftool prog show id 44323 on n1 (run 20261224-234704-build-k8s-w4)"}
simulate:
  - caption: "The id the kernel gave it, its type (sched_cls, a tc program) and its name from the object file."
    run:
      cmd: bpftool prog show id 44323
      out: |
        44323: sched_cls  name cil_from_container  tag 7e8052a537465089  gpl
        	loaded_at 2026-12-25T07:49:38+0000  uid 0
        	xlated 1360B  jited 948B  memlock 4096B  map_ids 16983,16984,16982,16986,16820
        	btf_id 35362
      hl: {"name cil_from_container": info}
  - caption: "The tag is a hash of its instructions: two loads of the same code have different ids and the same tag."
    run: {hl: {"tag 7e8052a537465089": info}}
  - caption: "When it was loaded, and by which user. Compare load times with what you know about the node's tools."
    run: {hl: {"loaded_at 2026-12-25T07:49:38+0000": info}}
  - caption: "The maps it reads and writes. bpftool map show id <n> names each; a pids line would list processes holding it open."
    run: {hl: {"map_ids 16983,16984,16982,16986,16820": info}}
```

**Predict.** Which commands on n1 list everything that acts on eth1's traffic, whoever loaded it, and which list what holds each program?

**Task 3.** Make lab's connection to n1's TCP 8081 work again, and leave nothing of the guard tool on n1. Don't touch Cilium's programs or pins.

**Observe.** From the reporting side, the symptom is gone: `nc -z -w2 192.168.10.10 8081` on lab succeeds. The ticket's checks pass.

<details class="deeper"><summary>After you've fixed it: what happened</summary>

The guard tool's uninstall removed only its command. Its XDP program stayed attached to n1's eth1 in generic mode, held by that attachment, and its program and maps stayed pinned in `/sys/fs/bpf/guard`, held by the pins.

No process was needed for any of it: the kernel keeps a program while something holds it, and runs it on every packet at its hook. `xdpgeneric off` took away the attachment and `rm -rf /sys/fs/bpf/guard` the pins; with nothing left holding them, the kernel freed the program and its maps.

Removing an eBPF tool is finished only when everything it left in the kernel is gone: its attachments (or links), then its pins, and only `bpftool` and the BPF file system show what that is. A process list never will.

</details>

## Summary

- An eBPF filter has several parts that can each go wrong: its attachment, the program, its map, what holds it, the tools around it, and the rest of the node.
- bpftool shows what the kernel holds now, not what anyone intended.
- Start from the side that reported the fault, and trace where the packet ends before you read any program.
- The kernel's drop reason tells an eBPF verdict from a firewall rule or a routing check.
- Read every field of an attachment, a program, a map and a link, and compare each claim in the ticket with it.
- Each node has its own BPF file system, so nothing pinned on one node is seen on the other.
- Fix one thing at a time, within the ticket's limits, and test again from the side that reported it.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Attachment | A program's place on a hook, with its interface, direction and mode | Where an eBPF filter can go wrong |
| Holder | Whatever keeps a program or map in the kernel: a file descriptor, an attachment, a link or a pin | Where an eBPF filter can go wrong |
| Drop reason | The kernel's record of why it freed a packet | Reading bpftool's answers |
| Program tag | A hash of the program's instructions | Reading bpftool's answers |
| Map definition | What a map is made for: its type and its key and value sizes, among other fields | Reading bpftool's answers |
| BPF link | A kernel object through which a program can be attached to a hook | Reading bpftool's answers |

## Verify

```console
labctl check ebpf-troubleshooting
```

## Security lens

- Loading programs takes privilege: `CAP_BPF` (or `CAP_SYS_ADMIN`), and for network program types such as XDP and tc also `CAP_NET_ADMIN` (or `CAP_SYS_ADMIN`). Notice it: `bpftool prog show` lists every program with the user that loaded it and the processes holding it. Stop it: give those capabilities to the node's own network agent only.
- An eBPF filter's policy lives in its maps, which anyone with that privilege can change. Notice it: read the maps back and compare them with the change records. Stop it: change them through reviewed tooling that reports the kernel's own result.
- Pins outlive processes. Notice it: audit `ls -R /sys/fs/bpf` against the tools a node is meant to run. Stop it: an inventory of every tool that loads programs, with its removal steps.

## Further consideration

1. A filter you deploy should come with a test. What would the test send, from where, and which counters and readings would it compare before and after?
2. Two teams load programs on the same interface. How would you find out, from the node alone, which program each team owns, what holds it, and in which order they run?
3. A site filters with eBPF programs instead of nftables. What does an operator lose and gain when they read the node's configuration?

## Reference

- [bpftool-net(8)](https://github.com/libbpf/bpftool/blob/main/docs/bpftool-net.rst): `net show`, `attach` and `detach` with `tcx_ingress` and `tcx_egress` (Concepts, How to work a ticket)
- [bpftool-map(8)](https://github.com/libbpf/bpftool/blob/main/docs/bpftool-map.rst) and [bpftool-prog(8)](https://github.com/libbpf/bpftool/blob/main/docs/bpftool-prog.rst): `map show`, `map dump`, `map update`, `map delete`, `prog show` and its `pids`, `prog loadall … pinmaps` (Concepts)
- [bpftool-link(8)](https://github.com/libbpf/bpftool/blob/main/docs/bpftool-link.rst): `link show`, `link pin` (Concepts)
- [bpf(2)](https://man7.org/linux/man-pages/man2/bpf.2.html): `BPF_MAP_UPDATE_ELEM`, `BPF_MAP_DELETE_ELEM` and the errors they return (Concepts)
- [Linux kernel: BPF_MAP_TYPE_HASH](https://docs.kernel.org/bpf/map_hash.html): hash maps and `max_entries` (Concepts)
- [capabilities(7)](https://man7.org/linux/man-pages/man7/capabilities.7.html) and [Linux v6.8 `kernel/bpf/syscall.c`](https://github.com/torvalds/linux/blob/v6.8/kernel/bpf/syscall.c): `CAP_BPF`, and `CAP_NET_ADMIN` for network program types (`is_net_admin_prog_type`) in `bpf_prog_load` (Security lens)
- [ip-link(8)](https://man7.org/linux/man-pages/man8/ip-link.8.html): `xdp`, `xdpgeneric`, `xdpdrv`, `pinned`, `off` (How to work a ticket)
- [Cilium: BPF architecture (reference guide)](https://docs.cilium.io/en/stable/reference-guides/bpf/architecture/): object pinning and lifetime (Concepts)
- [Linux v6.8 `include/net/dropreason-core.h`](https://github.com/torvalds/linux/blob/v6.8/include/net/dropreason-core.h): the drop reasons pwru prints (How to work a ticket)
- [pwru](https://github.com/cilium/pwru): tracing where a packet ends (How to work a ticket)
- [Linux commit 71bb428fe2c1, "tools: bpf: add bpftool"](https://github.com/torvalds/linux/commit/71bb428fe2c19512ac671d5ee16ef3e73e1b49a8), Jakub Kicinski, 4 October 2017: bpftool added to the kernel tree as a tool for querying and updating BPF objects (Concepts)
- [Linux commit c504e5c2f964, "net: skb: introduce kfree_skb_reason()"](https://github.com/torvalds/linux/commit/c504e5c2f9648a1e5c2be01e8c3f59d394192bd3), Menglong Dong, January 2022, first in Linux 5.17: drop reasons on the kfree_skb tracepoint (Concepts)
