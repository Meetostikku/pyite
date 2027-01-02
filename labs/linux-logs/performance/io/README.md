# Disk input and output

## Introduction

**Where we are.** The first two labs of this series, `logs-performance-cpu-memory` and `logs-performance-disk-space`, checked the processor, memory and disk space of `srv1` with the method from `logs-primer`. This lab takes the last resource the series covers: the disk's input and output (I/O), how busy it is and how much work waits behind it.

**The problem.** A disk that is busy doesn't show up where people look first. The processors can be idle while programs wait, because a task waiting on the disk counts in the load average but uses no processor time (the first lab explains it). And a program's writes usually feel instant, because the kernel keeps them in memory and writes them out later (Concepts explains how). You need figures from the disk's side and from each program's side, and a history to compare with.

**The tools.** They come from the sysstat package: `iostat` for each device, `pidstat` for each process, and `sar` with its collector for the history. The Linux version of sar is part of Sébastien Godard's sysstat package ([sysstat](https://github.com/sysstat/sysstat)); Part 3 tells where the command came from.

**Where this lab fits.** This is lab 3, the last of the `logs-performance` series. After it, `logs-reading-monitoring` steps back from one problem to watching a host over days, and `logs-troubleshooting` ends the module with tickets that use all three labs.

## Before you start

- `logs-performance-disk-space`: the previous lab of this series, on the same server.
- The first lab of the series, "Processor and memory": control groups, and tasks that wait on the disk.
- systemd: units, timers and drop-in files.

## Scenario

Memory and disk space on `srv1` are fine now. But the shop's pages still stall now and then, and `top` shows nothing busy. The suspect is the disk.

In this lab you measure how busy the disk is and find the program that keeps writing to it. You hold that program back, then fix it. Last, you set up a history, so that next time you can look at last night instead of guessing.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (Debian 13, systemd 257) | the office server you administer | `eth1` `192.168.1.10/24` |
| `ws1` | Linux (Debian 13, systemd 257) | a workstation on the same local area network (LAN) | `eth1` `192.168.1.20/24` |

The tools here come from the sysstat package: `iostat`, `pidstat` and `sar`. `reportd`, the program you'll meet, is a Python script in `/usr/local/bin`; `cat` shows what it does.

## Concepts for this lab

The module's primer, `logs-primer`, explains the method this lab follows for the disk: how busy is it, is work queued behind it, and who is causing it.

### How a write reaches the disk

**The plain idea.** When a program writes, the data usually doesn't go to the disk straight away. The kernel keeps it in memory and writes it out later, in batches.

Step by step: when a program calls `write`, the kernel copies the data into memory, the **page cache**. It marks those pages **dirty** (changed, not yet on disk) and returns at once. Kernel threads write dirty pages to the disk later. On `srv1`, pages dirty for more than 30 seconds are due (`vm.dirty_expire_centisecs` is 3000, kernel documentation, `/proc/sys/vm`). That is why writes usually feel instant.

**What the shortcut costs.** For a short while, the only copy of your data is in memory. If the power fails in those seconds, the program was told "done" and the data is gone. For a log or a cached web page that is usually fine. For a payment it isn't.

**What happens when memory fills with waiting data.** The kernel sets two marks. Past the first, its own threads start writing in the background, and programs don't notice. Past the second, a program that writes has to help write data out itself, so its next write is suddenly slow ([kernel documentation, /proc/sys/vm](https://docs.kernel.org/admin-guide/sysctl/vm.html)). That explains a puzzling pattern: a big copy starts very fast and then crawls. Nothing broke. The memory was full, and from then on the program could only go at the disk's own speed.

A program that must know its data is safe calls `fsync`. `fsync` blocks until the device reports the data written (fsync(2)). A program that does it after every small piece makes the disk do many small writes, and waits for each one.

**Why anyone pays for it.** Being sure is worth waiting for when a loss can't be repaired. The call covers more than the kernel's own memory: the manual says it also writes through the cache inside the disk, if there is one.

It has one surprising gap. For a brand-new file, the *name* in the folder may not be on the disk yet, and a careful program has to do the same for the folder ([fsync(2)](https://man7.org/linux/man-pages/man2/fsync.2.html)). So the question to ask about a slow program isn't "why does it insist?" but "does this data need it, and this often?".

Think of posting letters. Dropping them in the box is instant, and the post office collects them in batches. `fsync` is walking each letter to the sorting office yourself and waiting for a receipt. Where it stops being true: the batching also lets the kernel merge neighboring pieces into fewer, larger writes.

### Devices and their numbers

A disk appears as a **block device**, such as `/dev/vda`, with a major and minor number such as `253:0`. Its partitions are devices too (`vda1`, `253:1`). `lsblk` draws the tree. `iostat` reports per device, from `/proc/diskstats`.

### iostat's extended report

`iostat -dx` prints one line per device (iostat(1)). The columns come in groups, one group each for reads (`r`), writes (`w`), discards (`d`) and flushes (`f`). This lab is about writes, so read the `w` group and the last two columns:

| Column | Means |
|---|---|
| `w/s`, `wkB/s` | write requests and kilobytes (KB) written per second |
| `wrqm/s`, `%wrqm` | write requests merged into neighboring ones per second, and as a share of all writes |
| `w_await` | average milliseconds a write request took, queue time included |
| `wareq-sz` | average size of a write request, in KB |
| `f/s` | flush requests per second, which `fsync` causes |
| `aqu-sz` | average number of requests waiting or in service |
| `%util` | share of time the device had requests in progress |

`%util` near 100 % means "saturated" only for a device that serves one request at a time. A solid-state disk serves many at once, so it can show 100 % and still have room.

**Why one busy figure stopped being enough.** The figure answers "for how much of the time was at least one request open?". On a disk with one moving arm, that is the same as being full, because it can only do one thing at a time. A solid-state disk or a group of disks works on many requests at once, so one small request after another can keep it "busy" while most of it is idle. iostat's own manual says that for such devices the number doesn't show their limit ([iostat(1)](https://man7.org/linux/man-pages/man1/iostat.1.html)).

Look at the waiting time and the queue together with it. If they stay low, nobody is suffering.

### What's real here

`srv1` is a container on a shared virtual machine (VM). It has no disk of its own. Its files sit in Docker's storage (Docker is the container engine) on the VM's partition `vda1`. Every other lab on the VM writes to the same disk.

So the tools split in two:

| Tool | What it measures here |
|---|---|
| `iostat`, `vmstat`'s `bi`/`bo`, `sar -d` | the VM's disk: every lab's writes added together |
| `sar -q` (load average, run queue) | the whole VM |
| `pidstat -d`, `/proc/PID/io` | `srv1`'s own processes only |
| `io.max`, `io.pressure` of `reportd`'s control group (cgroup) | `reportd` only |

In practice: `iostat`'s numbers will jump around for reasons that have nothing to do with `srv1`. Use them to see how busy the disk is, and `pidstat` to see `srv1`'s share. On a real server, both describe the same machine, and `iostat` is all yours.

The write limit you set in Part 1 is real: the kernel really holds `reportd` back. But it applies to the VM's whole disk, because that is the only disk there is. `reportd` itself is made gentle so it can't hurt the shared VM: about 256 KB of writes a second.

**Whose write is it?** A limit on a group sounds simple, but writes happen later and are done by kernel threads. The kernel therefore has to remember which group made each page dirty, so it can charge the right one.

This needs help from the file system, and only some have it: ext2, ext4, Btrfs, f2fs and XFS; on others, all writeback is charged to the root group ([kernel documentation, Control Group v2](https://docs.kernel.org/admin-guide/cgroup-v2.html#writeback)). A program that insists on its data being written at once, as the one in this lab does, is easier to hold: it waits for its own writes.

## Part 1 — Is the disk busy, and who keeps it busy

### The idea

`top` shows processor time. A process waiting for the disk uses almost none, so a disk problem hides from `top`. Two other tools find it: `iostat` says how busy a device is, and `pidstat -d` says which process is responsible (pidstat(1)).

**Two views, on purpose.** The disk doesn't know about programs, and a program doesn't know how busy the disk is. So you always need both halves. The device figure says whether there is a problem at all. The figure per process says whom to ask. If you look only at processes, you may chase the biggest writer on a disk that is hardly working.

```show
title: "From a busy disk to the process behind it"
text: "Step through Part 1 on srv1: the disk srv1 sits on, how busy iostat says it is, and the process pidstat names."
simplifies: "Output from this lab's run, trimmed: iostat's read and discard columns and lsblk's other mount lines are left out."
scene: {type: terminal, host: "root@srv1: ~", prompt: "#", from: "logs-performance-io Part 1 on srv1 (this lab's run)"}
simulate:
  - caption: "srv1 has no disk of its own: lsblk shows the VM's disk, vda, and srv1's files live on one of its partitions. Every lab on the VM shares this disk."
    run:
      cmd: lsblk -o NAME,SIZE,TYPE,MOUNTPOINTS | head -3
      out: |
        NAME     SIZE TYPE MOUNTPOINTS
        vda       60G disk
        ├─vda1    59G part /etc/hosts
      hl: {"vda       60G disk": info}
  - caption: "iostat over 5 seconds: 246.6 writes a second, 14852.8 kB/s, and 115.2 flushes a second (f/s), each a request to put data safely on the disk. iostat counts what reaches vda from every lab on the VM, not just srv1."
    run:
      cmd: iostat -dxy 5 1 vda
      out: |
        Device     w/s     wkB/s  w_await     f/s f_await  aqu-sz  %util
        vda     246.60  14852.80     0.40  115.20    0.14    0.13   4.78
      hl: {"246.60": warn, "115.20": warn}
  - caption: "pidstat reads each process's counters in srv1's own /proc, so it sees only srv1's programs. reportd writes 256 kB/s, steadily. That is the program to look at next."
    run:
      cmd: pidstat -d 5 1
      out: |
        17:25:07      UID       PID   kB_rd/s   kB_wr/s kB_ccwr/s iodelay  Command
        17:25:12        0        56      0.00    298.40      0.00       0  systemd-journal
        17:25:12        0       197      0.00    256.00      0.00       0  reportd
      hl: {"256.00": bad, "reportd": bad}
  - caption: "systemctl status with the PID names the unit that runs it: reportd.service, the sales report builder, running for 5 minutes."
    run:
      cmd: systemctl status $(pgrep -x reportd) --no-pager | head -3
      out: |
        ● reportd.service - Sales report builder
             Loaded: loaded (/etc/systemd/system/reportd.service; enabled; preset: enabled)
             Active: active (running) since Tue 2026-12-15 17:19:47 UTC; 5min ago
      hl: {"reportd.service": ok}
```

Look. These four lines answer: where do `srv1`'s files live, how busy is that disk, which of `srv1`'s processes write, and what is the busiest one:

```bash on:srv1
lsblk -o NAME,SIZE,TYPE,MOUNTPOINTS | head -8
iostat -dxy 5 1 vda
pidstat -d 5 1
systemctl status $(pgrep -x reportd) --no-pager | head -3
```

| Piece | What it does |
|---|---|
| `lsblk -o NAME,SIZE,TYPE,MOUNTPOINTS` | the block devices as a tree, with these columns (lsblk(8)) |
| `iostat -d` | the device report only, no processor report (iostat(1)) |
| `-x` | extended columns |
| `-y` | skip the first report, which averages everything since the VM started |
| `5 1 vda` | one report covering 5 seconds, for the device `vda` only |
| `pidstat -d 5 1` | disk reads and writes per process, one 5-second window (pidstat(1)) |
| `systemctl status $(pgrep -x reportd)` | the unit `reportd` belongs to; `head -3` keeps the top |

```text
NAME     SIZE TYPE MOUNTPOINTS
vda       60G disk
├─vda1    59G part /etc/hosts
│                  /etc/hostname
│                  /etc/resolv.conf
│                  /pyite-init.sh
├─vda15   99M part
└─vda16  923M part
Device            r/s     rkB/s   rrqm/s  %rrqm r_await rareq-sz     w/s     wkB/s   wrqm/s  %wrqm w_await wareq-sz     d/s     dkB/s   drqm/s  %drqm d_await dareq-sz     f/s f_await  aqu-sz  %util
vda              0.00      0.00     0.00   0.00    0.00     0.00  246.60  14852.80  2605.80  91.35    0.40    60.23   52.20  77562.40     0.00   0.00    0.20  1485.87  115.20    0.14    0.13   4.78
17:25:07      UID       PID   kB_rd/s   kB_wr/s kB_ccwr/s iodelay  Command
17:25:12        0        56      0.00    298.40      0.00       0  systemd-journal
17:25:12        0       197      0.00    256.00      0.00       0  reportd
● reportd.service - Sales report builder
     Loaded: loaded (/etc/systemd/system/reportd.service; enabled; preset: enabled)
     Active: active (running) since Tue 2026-12-15 17:19:47 UTC; 5min ago
```

Your numbers will differ, a lot: the VM is shared. Read it in order:

- **`lsblk`.** It shows where `srv1`'s files really live. The only mount points on `vda1` are the few files Docker binds into the container. The rest of the container sits in Docker's storage on the same partition.
- **`iostat`, the whole VM.** `vda` wrote about 14.8 megabytes (MB) a second (`wkB/s` 14852.80) in 247 requests (`w/s`). It handled 115 flushes a second (`f/s`). The disk was busy only 4.78 % of the time (`%util`), with 0.13 requests in flight on average (`aqu-sz`).
- **`pidstat`, `srv1` only.** One line per process that read or wrote. `reportd` writes 256 kB/s (`kB_wr/s`): a steady rate for a program that only builds a report. `systemd-journal` is journald, storing log messages.
- **`kB_ccwr/s`** is data a process wrote and then canceled before it reached the disk, such as by truncating it. 0 here.
- **`iodelay`** is 0 for everyone because the kernel's delay accounting is off by default (pidstat(1), kernel documentation, delay accounting).
- **`systemctl status`.** `reportd` is the main process of `reportd.service`, running for 5 minutes.

**Why something useful is switched off.** Delay accounting makes the kernel note, for each task, how long it waited for the disk, for memory and for a processor ([kernel documentation, delay accounting](https://docs.kernel.org/accounting/delay-accounting.html)). The kernel's page says only that it is disabled by default at boot; the reason is not stated there, and extra work per wait is the lesson's own guess. So the column exists, and stays at zero unless someone turns the accounting on. A zero in a tool can mean "none", or it can mean "not measured". Here it is the second.

**Predict.** If you limit `reportd` to 64 KB/s and it keeps asking for more, will it fail, or wait?

**Task 1.** Hold `reportd` to 64 KB of writes a second while you investigate. The limit is `IOWriteBandwidthMax=`, a per-unit setting that takes a device and a rate (systemd.resource-control(5)). It needs a block device, so try a directory first and see what happens:

```bash on:srv1
systemctl set-property reportd.service IOWriteBandwidthMax="/var/lib/reports 64K"
journalctl -b --no-pager | grep 'block device' | tail -1
systemctl set-property reportd.service IOWriteBandwidthMax="/dev/vda 64K"
cat /sys/fs/cgroup/system.slice/reportd.service/io.max
sleep 3; pidstat -d 5 1 | grep Average
ps -o pid,stat,wchan:22,cmd -C reportd
cat /sys/fs/cgroup/system.slice/reportd.service/io.pressure
```

(If your VM's disk isn't `vda`, use the disk `lsblk` shows above `/etc/hosts`.)

| Line | What it does |
|---|---|
| 1 | try the limit with a directory instead of a device |
| 2 | look in this boot's journal (`-b`) for systemd's complaint, the last line mentioning `block device` |
| 3 | set the limit on the disk device itself |
| 4 | read the limit the kernel now holds for `reportd`'s cgroup |
| 5 | wait, then measure writes for 5 seconds; keep only the `Average` lines |
| 6 | show `reportd`'s state (`stat`) and the kernel function it is waiting in (`wchan`, 22 characters wide) (ps(1)) |
| 7 | read how much of the time `reportd`'s cgroup was stalled waiting for I/O |

### What happened

```text
Dec 15 17:13:01 srv1 systemd[1]: '/var/lib/reports' is not a block device node, and file system block device cannot be determined or is not local.
253:0 rbps=max wbps=64000 riops=max wiops=max
Average:      UID       PID   kB_rd/s   kB_wr/s kB_ccwr/s iodelay  Command
Average:        0        56      0.00     41.60      0.00       0  systemd-journal
Average:        0       197      0.00     49.60      0.00       0  reportd
    PID STAT WCHAN                  CMD
    197 Ds   folio_wait_bit_common  /usr/bin/python3 /usr/local/bin/reportd
some avg10=24.32 avg60=5.56 avg300=1.20 total=4482140
full avg10=24.32 avg60=5.56 avg300=1.20 total=4482140
```

**The directory failed, quietly.** A path works when systemd can find the disk behind it (systemd.resource-control(5)). Here `/var/lib/reports` is on the container's overlay file system, a layered file system Docker builds, so systemd couldn't find a disk. It logged why, and `set-property` itself said nothing. Always check the journal after setting a limit by path.

**The device worked.** With `/dev/vda`, systemd wrote the limit into the cgroup's `io.max` as `253:0 … wbps=64000`. Read that line field by field:

- `253:0` is `vda`'s major and minor number: the whole disk.
- `wbps=64000` is write bytes per second. 64K became 64 × 1000 bytes, because systemd reads these suffixes to the base of 1000.
- `rbps`, `riops`, `wiops` (read bytes, read and write operations per second) stay `max`: no limit.

**`reportd` waits; it doesn't fail.** `pidstat` shows it writing 49.60 kB/s, under the limit. `ps` shows its state `Ds`: `D` is uninterruptible sleep, waiting inside the kernel, usually for I/O, and `s` marks a session leader (ps(1)). `WCHAN` names the kernel function it waits in.

**A cap wastes, and that is the point.** The limit holds even when the disk is otherwise idle. The program is slowed although nobody else wants the disk. The kernel's other way to share is by weight: each group gets a portion, and whatever one leaves unused goes to the rest ([kernel documentation, Control Group v2](https://docs.kernel.org/admin-guide/cgroup-v2.html#resource-distribution-models)). Weights suit normal sharing. A cap suits a suspect that you want to hold still while you look at it, which is this lab's case.

**The cost.** `io.pressure` is the cgroup's **pressure stall information** (PSI) for I/O (kernel documentation, pressure stall information):

- `some` is the share of time at least one task in the group was stalled on I/O; `full`, the share of time all its tasks were stalled at once. `reportd` is alone in its cgroup, so the two lines match.
- `avg10`, `avg60`, `avg300` are those shares, in percent, over the last 10, 60 and 300 seconds. In the last 10 seconds, `reportd` spent 24 % of its time stalled.
- `total` is the whole stall time so far, in microseconds.

`/proc/pressure/io` has the same figures for the whole VM.

**Why pressure is worth learning.** Older figures tell you how much work was done or how long the queue was. You then have to judge whether that is bad on this machine. Pressure measures the thing you care about directly: time lost. There is one warning for disks. The block layer, the part of the kernel that handles disk requests, can't measure the extra wait caused by device contention. So the numbers need a baseline: you need to know what is usual for your machine ([LWN, July 2018](https://lwn.net/Articles/759781/)).

<details class="deeper"><summary>Going deeper: where pressure stall information came from</summary>

**Pressure stall information.** Johannes Weiner's patches for pressure stall information were discussed in July 2018. He reported that at Facebook, where it was already in use, slow moments could be traced to a shortage of one particular resource after the fact ([LWN, July 2018](https://lwn.net/Articles/759781/)).

</details>

```quiz
question: "You put IOWriteBandwidthMax on a service and its own requests now take seconds. What does the rest of the server see?"
choices:
  - text: "Less load on the disk: the limit delays only that service's writes, in its own cgroup"
    correct: true
    why: "The kernel throttles the cgroup's requests before they reach the device; other groups' requests aren't held back."
  - text: "Every program's writes slow down to the same limit"
    why: "io.max belongs to one cgroup; other groups have no limit."
  - text: "The service's writes fail with an error once it goes over the limit"
    why: "Throttled writes wait (state D); they don't fail."
```

## Part 2 — Why so many writes

### The idea

A brake isn't a fix. The question is why a report builder writes all the time.

The kernel keeps counters for each process in `/proc/PID/io` (proc_pid_io(5)). Two pairs matter here. The first pair says what the program *asked* for; the second, what actually went towards the disk:

| Field | Means |
|---|---|
| `wchar` | bytes the process handed to `write` and similar calls |
| `syscw` | how many such calls it made |
| `write_bytes` | bytes it caused to be sent to the storage layer |
| `cancelled_write_bytes` | bytes it dirtied and then truncated before they were written |

The `r` fields (`rchar`, `syscr`, `read_bytes`) are the same for reading.

**Why two sets of counters.** Between asking and storing sits the page cache, and it changes the amounts in both directions. A program can read the same file a hundred times and cause one disk read. It can also write a temporary file and delete it before anything reached the disk, which is what the canceled counter records; the manual's example is one megabyte written and removed again ([proc_pid_io(5)](https://man7.org/linux/man-pages/man5/proc_pid_io.5.html)). So compare the pairs. If a program asks for much and stores little, the cache is doing its job. If the two are equal, as you're about to see, every byte is going to the disk.

```show
title: "fsync after every piece"
text: "Step through one report of reportd, and what interval=0.5 does to it."
simplifies: "One report is 32 pieces; four are drawn. The journal commit that each fsync causes in the file system is left out."
stage:
  nodes:
    rd: {at: [40, 130], icon: "⚙", label: "reportd"}
    cache: {at: [260, 130], kind: server, label: "page cache"}
    disk: {at: [480, 130], icon: "🖴", label: "disk"}
  links:
    - rd-cache
    - cache-disk
tables:
  "/proc/PID/io":
    columns: [field, per report]
    rows:
      - [syscw, "0"]
      - [write_bytes, "0"]
simulate:
  - caption: "reportd writes a 4 KB piece. The kernel copies it into the page cache and returns."
    send: [{from: rd, to: cache, label: "write 4 KB", color: "#e8590c"}]
  - caption: "It calls fsync, which sends the dirty page to the disk and waits for the disk's answer."
    send: [{path: [rd, cache, disk], label: "fsync", color: "#c2255c"}]
  - caption: "Thirty-two of those make one report: 32 calls to write, 128 KB to the storage layer, 32 waits."
    send: [{path: [rd, cache, disk], label: "x 32", color: "#c2255c"}]
    tables: {"/proc/PID/io": {set: [[syscw, "32"], [write_bytes, "128 KB"]]}}
  - caption: "With interval=0.5 it starts again half a second later: twice a second, all day, 256 KB a second. With interval=300, once every five minutes. The pattern is the same; the setting decides the load."
    send: [{path: [rd, cache, disk], label: "next report", color: "#e8590c"}]
```

Read the counters and the settings. `P` holds `reportd`'s process ID; `ps -o etime=` prints how long it has run, with no heading:

```bash on:srv1
P=$(pgrep -x reportd)
cat /proc/$P/io; ps -o etime= -p $P
cat /etc/reportd.conf
```

```text
rchar: 51489
wchar: 81920086
syscr: 71
syscw: 20004
read_bytes: 0
write_bytes: 81920000
cancelled_write_bytes: 0
      05:24
# reportd settings, read at start
# interval: seconds between rebuilds of /var/lib/reports/sales.txt (vendor default 300)
interval=0.5
```

`reportd` has run 5 minutes 24 seconds. In that time it made 20004 write calls (`syscw`) and sent 81920000 bytes towards the disk (`write_bytes`). The settings file says why: `interval=0.5`, where the vendor's default is 300.

**Predict.** After `reportd` restarts with `interval=300`, how many write calls will it make in the first minute?

**Task 2.** Set the interval back to the vendor's 300 seconds and restart `reportd`:

```bash on:srv1
sed -i 's/^interval=.*/interval=300/' /etc/reportd.conf
systemctl restart reportd
sleep 5
journalctl -u reportd -n 1 --no-pager
cat /proc/$(pgrep -x reportd)/io | sed -n 2,6p
```

- `sed -i 's/^interval=.*/interval=300/'` changes the `interval=` line in place.
- `systemctl restart reportd` starts a new copy, which reads the file at start.
- `journalctl -u reportd -n 1` shows its latest line: what the new copy read.
- `sed -n 2,6p` prints lines 2 to 6 of the new process's counters, `wchar` to `write_bytes`.

### What happened

```text
Dec 15 17:25:34 srv1 reportd[2270]: reportd starting: interval=300
wchar: 131159
syscr: 71
syscw: 36
read_bytes: 0
write_bytes: 131072
```

**The new copy runs with 300.** Its own start-up line in the journal proves which setting it is really running with.

**Before.** In 324 seconds, `reportd` made 20004 write calls, about 62 a second. It sent 81920000 bytes, exactly 625 reports of 128 KB (131072 bytes). Every byte it wrote reached the storage layer: `write_bytes` equals what the reports hold, and nothing was canceled, because `fsync` sends each piece at once.

**Now.** It makes one report and sleeps: 131072 bytes, and 36 calls (the 32 pieces and 4 more at start-up). That answers the Predict: 36 in the first minute, and no more until the next report five minutes later.

The brake from Task 1 stays, as a guard for the next mistake. A setting changed "while testing" and never changed back is an easy way to end up with a slow server.

**Fewer writes, same data.** Notice what the fix didn't do. It didn't make the disk faster or the program cleverer. It only asked whether the work was needed that often. That is usually the cheapest question in performance work, and it is best asked before anyone buys a faster disk. (That is this lesson's opinion.)

```quiz
question: "With interval=300, reportd still calls fsync 32 times per report. Is that still a problem?"
choices:
  - text: "Hardly: 32 small waits every five minutes cost the disk almost nothing; the harm came from doing it twice a second"
    correct: true
    why: "The counters went from about 62 write calls a second to 36 in five minutes; the pattern is the same, the rate is not."
  - text: "Yes: fsync keeps the disk busy all the time, whatever the interval"
    why: "fsync writes what is dirty and waits once; between reports reportd sleeps and writes nothing."
  - text: "No, because the brake from Task 1 now stops fsync from reaching the disk"
    why: "The brake limits bandwidth; fsync still reaches the disk, it just may wait longer."
```

## Part 3 — A history with sar

### The idea

`iostat` and `pidstat` show what is happening now. When users say "it was slow at three this morning", you need numbers from then.

**Why such a simple tool.** sar's old-fashioned design is a strength here. It has no server and no database, just a small program that runs, adds one record to a file and exits. It keeps working on a machine that is in trouble, and it can't be the thing that causes the trouble.

The sysstat package has a collector, `sa1`. It stores a sample of the system's counters in a file per day under `/var/log/sysstat`. `sar` reads them back: `-u` for processor time, `-q` for the run queue and load average, `-d` for devices (sar(1), sa1(8)).

On Debian 13, a systemd timer, `sysstat-collect.timer`, runs `sa1` every 10 minutes. `/etc/default/sysstat` still says `ENABLED="false"`, but on `srv1` the timer collects anyway (measured: the day's file grows every 10 minutes). It keeps 7 days (`HISTORY=7` in `/etc/sysstat/sysstat`).

<details class="deeper"><summary>Going deeper: where sar came from</summary>

**sar.** The command was originally developed for Unix System V, and commercial Unix systems such as AIX, HP-UX and Solaris include it ([Wikipedia, sar](https://en.wikipedia.org/wiki/Sar_%28Unix%29)). The Linux version is part of Sébastien Godard's sysstat package, whose copyright notice begins in 1999.

</details>

### How you change the schedule

Ten minutes between samples averages away a burst of two minutes. So take samples more often.

**Why ten minutes, then?** The package's own list of frequently asked questions (FAQ) explains it. The tool is meant to give an overview of a day, so that when a problem comes you have something to compare with, and ten minutes is fine for that.

Sampling many times a second is a bad idea, it says: collecting a huge amount of data that often uses considerable resources, and the shorter the interval, the more the monitoring affects what it measures ([sysstat, questions and answers](https://raw.githubusercontent.com/sysstat/sysstat/master/FAQ.md)).

Two minutes as a middle way is this lesson's own suggestion. For a stall of a few seconds, no such history will do; use live tools, or the pressure totals, which count every stall however short.

A timer's schedule is its `OnCalendar=` setting. A **drop-in** (a small file in a `.d` directory next to the unit) can change it without editing the packaged file. One catch: `OnCalendar=` adds to a list. A drop-in line alone would add a second schedule to the packaged one. An empty `OnCalendar=` first clears the list (systemd.timer(5)).

**Predict.** Once the change is in, how many new rows will `sar -q` show over the next ten minutes?

**Task 3.** Collect a sample every 2 minutes:

```bash on:srv1
mkdir -p /etc/systemd/system/sysstat-collect.timer.d
cat > /etc/systemd/system/sysstat-collect.timer.d/every-2-minutes.conf <<'EOF'
[Timer]
OnCalendar=
OnCalendar=*:00/2
EOF
systemctl daemon-reload
systemctl restart sysstat-collect.timer
systemctl show -p TimersCalendar sysstat-collect.timer
```

| Line | What it does |
|---|---|
| `mkdir -p …timer.d` | create the drop-in directory for this timer |
| `cat > … <<'EOF'` … `EOF` | write the lines between the two `EOF` markers into the drop-in file |
| `OnCalendar=` | clear the packaged schedule |
| `OnCalendar=*:00/2` | every hour, at minute 0 and every 2 minutes after, at second 0 |
| `systemctl daemon-reload` | make systemd read the changed files |
| `systemctl restart …timer` | start the timer again with the new schedule |
| `systemctl show -p TimersCalendar` | print the schedule systemd now holds |

Come back in six minutes or so and read the history. `--dev=vda` limits `sar -d` to that one device:

```bash on:srv1
sar -q
sar -d --dev=vda
```

### What happened

```text
TimersCalendar={ OnCalendar=*-*-* *:00/2:00 ; next_elapse=Tue 2026-12-15 17:26:00 UTC }
17:20:33      runq-sz  plist-sz   ldavg-1   ldavg-5  ldavg-15   blocked
17:25:41            7      1635      5.70      4.16      3.83         0
17:26:33            1      1315      4.46      4.11      3.83         0
17:28:33            2      1255     21.12     10.64      6.22         0
17:30:11           73      1368     23.72     15.10      8.28         0
17:20:33          DEV       tps     rkB/s     wkB/s     dkB/s   areq-sz    aqu-sz     await     %util
17:25:41          vda    803.83      1.70  16381.96  31233.17     59.24      0.80      0.95      6.42
17:26:33          vda    354.76      1.08   7679.98  11578.92     54.29      0.47      1.29      2.78
17:28:33          vda    354.67      0.43   7876.84  15472.04     65.83      3.86     10.68     21.96
17:30:11          vda    188.39      0.00   2136.83   2073.46     22.35      7.32     38.50     34.22
```

(Trimmed; yours will show other times.)

**The schedule.** `TimersCalendar` shows `*:00/2:00`, every two minutes, and the next run at 17:26:00. So ten minutes bring five rows. They come up to a minute after the mark, because a timer may run up to a minute late unless `AccuracySec=` says otherwise (systemd.timer(5)). Without the empty `OnCalendar=` line, the drop-in would have added the 2-minute schedule to the packaged 10-minute one instead of replacing it.

**Reading the rows.** Each row covers the time since the row before it; the heading's time, 17:20:33, is the sample the first row starts from. In `sar -q`, `runq-sz` is tasks waiting to run, `plist-sz` the number of tasks, `ldavg-*` the load averages and `blocked` tasks waiting for I/O. In `sar -d`, `tps` is transfers (requests) per second, `await` the average milliseconds a request took, and the rest match `iostat`.

**The history already caught something.** From the 17:26:33 row to the 17:30:11 row, the VM's 1-minute load rose from 4.46 to 23.72. `vda`'s average wait rose from 1.29 to 38.50 milliseconds. That was something else on the VM, since `srv1`'s own programs were quiet by then. This is exactly the kind of question `sar` lets you answer afterwards.

**The first row.** The 17:25:41 row came when the timer was restarted. Its 16 MB a second of writes covers the five minutes before, `reportd` at `interval=0.5` included.

```show
title: "A drop-in reschedules the collector"
text: "Step through systemctl cat after Task 3 on srv1: the packaged timer, the drop-in after it, and the schedule systemd worked out."
simplifies: "From a run of this lab; the packaged file's comment lines are left out."
scene: {type: terminal, host: "root@srv1: ~", prompt: "#", from: "logs-performance-io srv1 after Task 3: systemctl cat, systemctl show (lab run)"}
simulate:
  - caption: "systemctl cat prints every file of a unit, in the order systemd reads them. First the packaged timer from /usr/lib: every 10 minutes."
    run:
      cmd: systemctl cat sysstat-collect.timer --no-pager
      out: |
        # /usr/lib/systemd/system/sysstat-collect.timer
        [Unit]
        Description=Run system activity accounting tool every 10 minutes

        [Timer]
        OnCalendar=*:00/10
      hl: {"OnCalendar=*:00/10": muted}
  - caption: "Then your drop-in in /etc, read after it. OnCalendar= with nothing empties the list the package set; the next line adds every two minutes."
    run:
      cmd: ""
      out: |
        # /etc/systemd/system/sysstat-collect.timer.d/every-2-minutes.conf
        [Timer]
        OnCalendar=
        OnCalendar=*:00/2
      hl: {"OnCalendar=": warn, "OnCalendar=*:00/2": ok}
  - caption: "systemd's own view: one schedule only, *:00/2:00, and the next run at the next even minute. Without the empty line there would be two schedules, and the old 10-minute one would still fire."
    run:
      cmd: systemctl show -p TimersCalendar sysstat-collect.timer
      out: "TimersCalendar={ OnCalendar=*-*-* *:00/2:00 ; next_elapse=Tue 2026-12-22 04:58:00 UTC }"
      hl: {"*:00/2:00": ok}
```

```quiz
question: "Users report a slow server at 03:10, and sar -d shows a high await on the data disk between 03:00 and 03:10, with sar -u showing little processor use. What does that point to?"
choices:
  - text: "The disk was the bottleneck: requests waited long, while the processors were mostly idle"
    correct: true
    why: "A high await means each request took long to serve; a busy processor would show in sar -u instead."
  - text: "The processors were overloaded"
    why: "sar -u would show high %user or %system; here it shows little processor use."
  - text: "Nothing: sar only shows averages since boot"
    why: "That is iostat's first report; sar shows one row per sample interval from its daily file."
```

## Summary

- A write usually lands in memory first, and the kernel sends it to the disk later. A program that calls fsync waits until the disk reports the data written.
- iostat shows how busy a device is, and pidstat shows which process is responsible. You needed both to get from a busy disk to one report builder.
- On a disk that serves many requests at once, the busy share doesn't show the limit. Read it together with the waiting time and the queue.
- You held one service to a write bandwidth. Its writes wait and don't fail, and pressure stall information shows how much time it loses.
- A limit needs the block device. A path that systemd can't match to a disk fails quietly, so check the journal after you set one.
- The process's own counters and its settings file showed the cause: it rebuilt its report twice a second instead of every five minutes. You fixed the setting and kept the limit as a guard.
- You made sar collect every two minutes, so that you can look back at a slow moment later. An empty schedule line in a drop-in clears the packaged schedule first.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Page cache | The memory where the kernel keeps file data | How a write reaches the disk |
| Dirty page | A page changed in memory and not yet written to the disk | How a write reaches the disk |
| fsync | A call that waits until the device reports a file's data written | How a write reaches the disk |
| Block device | A disk or partition as the kernel shows it, with a major and a minor number | Devices and their numbers |
| Wait time (await) | The average time a request took, queue time included | iostat's extended report |
| Queue size (aqu-sz) | The average number of requests waiting or in service | iostat's extended report |
| Busy share (%util) | The share of time the device had requests in progress | iostat's extended report |
| Bandwidth limit | The most bytes a second one service may write to a device | Part 1 |
| Pressure stall information (PSI) | The share of time tasks were stalled waiting for a resource | Part 1 |
| Canceled write | Data written in memory and removed before it reached the disk | Part 1 |
| sar | The tool that reads back the samples sysstat's collector stored | Part 3 |

## Verify

```console
labctl check logs-performance-io
```

The **Checks** panel runs the same checks.

## Security lens

- Heavy disk writes can be hostile too: a program that encrypts or wipes files writes as fast as the disk allows. `pidstat -d` names the process, `ls -l /proc/PID/exe` shows its file, and a sudden rise in `sar -d` history dates it.
- A service that writes without limit can starve every other service of the disk, whether from a bug, as here, or from a flood of requests. `IOWriteBandwidthMax=` contains one service; `systemctl show -p IOWriteBandwidthMax` shows which services have one.
- sar's files are a record of what the server did. Collecting every two minutes keeps 7 days in the same place, so check that `/var/log/sysstat` has space. Treat the files as evidence after an incident: copy them before anyone "cleans up".
- `/proc/PID/io` and `pidstat` show other users' processes too. Like the rest of `/proc`, what an ordinary user may read about another's process is limited (proc_pid_io(5)).

## Further consideration

1. The brake from Task 1 was set by hand on one device name. What breaks if the server's disk is replaced or renamed, and how would you choose between a bandwidth limit and fixing the program?
2. Sampling every 2 minutes catches shorter bursts than every 10. What does sampling more often cost, and what would you do for a problem that lasts only a few seconds?

## Reference

- [iostat(1)](https://man7.org/linux/man-pages/man1/iostat.1.html): `-d`, `-x`, `-y`, the read, write, discard and flush groups, and the extended columns `w/s`, `wkB/s`, `wrqm/s`, `%wrqm`, `w_await`, `wareq-sz`, `aqu-sz`, `f/s`, `%util` (Concepts, Part 1)
- [pidstat(1)](https://man7.org/linux/man-pages/man1/pidstat.1.html): `-d`, `kB_wr/s`, `kB_ccwr/s`, `iodelay` (Part 1)
- [Delay accounting](https://docs.kernel.org/accounting/delay-accounting.html): off by default, the source of `iodelay` (Part 1)
- [lsblk(8)](https://man7.org/linux/man-pages/man8/lsblk.8.html): the block device tree (Concepts, Part 1)
- [ps(1)](https://man7.org/linux/man-pages/man1/ps.1.html): `-C`, `-o` with `stat`, `wchan`, `etime`; state `D` and the `s` flag (Parts 1 and 2)
- [systemd.resource-control(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.resource-control.html): `IOWriteBandwidthMax=`, a device or a file's backing device, suffixes to the base of 1000 (Part 1)
- [Control Group v2, IO](https://docs.kernel.org/admin-guide/cgroup-v2.html#io-interface-files): `io.max` and `io.pressure` (Part 1)
- [Pressure Stall Information](https://docs.kernel.org/accounting/psi.html): the `some` and `full` lines, their averages in percent and `total` in microseconds (Part 1)
- [proc_pid_io(5)](https://man7.org/linux/man-pages/man5/proc_pid_io.5.html): `wchar`, `syscw`, `write_bytes`, `cancelled_write_bytes`, and access to them (Part 2, Security lens)
- [fsync(2)](https://man7.org/linux/man-pages/man2/fsync.2.html): flushes a file's data and waits for the device (Concepts, Part 2)
- [Documentation for /proc/sys/vm](https://docs.kernel.org/admin-guide/sysctl/vm.html): `dirty_expire_centisecs` (Concepts)
- [sar(1)](https://man7.org/linux/man-pages/man1/sar.1.html) and [sa1(8)](https://man7.org/linux/man-pages/man8/sa1.8.html): `-u`, `-q`, `-d`, `--dev`, the `runq-sz`, `plist-sz`, `ldavg`, `blocked`, `tps` and `await` columns, the daily data files (Part 3)
- [systemd.timer(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.timer.html): `OnCalendar=` as a list cleared by an empty assignment, `AccuracySec=` (Part 3)
- J. Corbet, ["Tracking pressure-stall information"](https://lwn.net/Articles/759781/), LWN, 13 July 2018: Johannes Weiner's patches, their use at Facebook, the limit of the disk figure (Part 1)
- [Control Group v2, writeback](https://docs.kernel.org/admin-guide/cgroup-v2.html#writeback) and [resource distribution models](https://docs.kernel.org/admin-guide/cgroup-v2.html#resource-distribution-models): charging delayed writes to a group, which file systems support it, weights against limits (Concepts, Part 1)
- S. Godard, [sysstat](https://github.com/sysstat/sysstat) and its [questions and answers page](https://raw.githubusercontent.com/sysstat/sysstat/master/FAQ.md): the package, and why ten minutes is the default (Introduction, Part 3)
- Wikipedia, [sar](https://en.wikipedia.org/wiki/Sar_%28Unix%29): from Unix System V (Part 3)
