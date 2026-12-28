# Watching a host: metrics, checks and alerts

## Before you start

Read `logs-primer` first: it shows where Linux writes its logs, how log rotation works, and gives a method for troubleshooting a host once something is already wrong. The `logs-performance` labs (`logs-performance-cpu-memory`, `logs-performance-disk-space`, `logs-performance-io`) are good company: they use the tools this lesson names on one real problem each.

This is a reading, not a lab. Monitoring is about one machine's whole life over days: its own processors, memory and disks, and a history kept around the clock. PYITE's lab containers share the kernel of the PYITE virtual machine (VM), so the machine-wide numbers they show belong to every lab at once, as `logs-performance-cpu-memory` explains. So the commands here are shown and explained rather than run, and every figure and example comes from the manuals and documents listed under `## Reference`.

## The big picture

Users notice a slow or broken server in minutes. An administrator wants to notice it first, or better, to see the trouble coming: a disk that will be full by morning, a memory leak that grows a little every hour. That takes three habits.

1. **Measure** the server's resources the same way every time, so nothing is missed.
2. **Keep** the measurements over time, so you can see a trend and compare today with last week.
3. **Alert** a person only when a human needs to act, and say what is wrong.

This lesson takes them in that order: first what to measure (a method and the kernel's own figures), then how the history is kept (sar on one host, an agent and a time-series store for many), then checks and alerts, and finally the ways monitoring itself goes wrong.

## Concepts for this lesson

- **Metric**: a number measured again and again, such as free disk space, kept with the time it was taken.
- **Health check**: a test with a yes or no answer, "does the service answer?", run on a schedule.
- **Utilization**: how busy a resource was over an interval.
- **Saturation**: work the resource couldn't take yet, usually waiting in a queue.
- **Load average**: the kernel's running average of tasks that are running, waiting to run, or waiting on the disk.
- **Pressure Stall Information (PSI)**: the kernel's own figures for how much time tasks lost waiting for the processor, memory or input/output (I/O).
- **Time-series store**: a database that keeps many metrics, each as a list of values over time.
- **Threshold**: the value at which a rule turns a metric into an alert.
- **Alert fatigue**: when alerts come so often that people stop reading them.

## Logs, metrics and checks

**The plain idea.** Logs, metrics and checks answer different questions. A log says *what happened* ("the backup failed at 02:14 with this error"). A metric says *how much, over time* ("the disk was 61 % full yesterday and 74 % today"). A health check says *does it work right now* ("the web page answered in time, yes or no").

Think of a car. The trip log in the glove box is the logs, the dashboard gauges are the metrics, and turning the key is the health check. Each is useless for the others' job: the gauges don't tell you why the engine stalled last Tuesday, and the log doesn't warn you that the fuel is low. Where the analogy stops: a server can be checked from outside by someone who isn't sitting in it, as you'll see below.

You usually need all three, in a fixed order. A check or a metric raises the alarm, the metrics show *when* it started and *what else* changed then, and the logs from that moment say *why*. Google's Site Reliability Engineering (SRE) book puts the first two questions as "what's broken, and why?" and calls the difference between the two one of the most important in monitoring.

**Why not keep only logs, if they hold the most?** In the lesson's own reasoning, their cost grows with the traffic. A busy day writes more lines, and to count something you must read them all again. A metric costs about the same on a quiet day and a busy one: one number, every so often. The price is detail. The number says that errors tripled, and not whose request failed. The Prometheus project's FAQ calls Prometheus "a system to collect and process metrics, not an event logging system" and tells people not to feed logs into it, and to use a logging system for those ([Prometheus FAQ](https://prometheus.io/docs/introduction/faq/)).

The SRE book also names two kinds of monitoring. **White-box** monitoring uses figures the system exposes about its insides: its counters, its logs. **Black-box** monitoring tests "externally visible behavior as a user would see it". White-box figures can warn you early; black-box checks tell you, without doubt, that users are hurting now.

**Why you need both kinds.** They fail in opposite ways. White-box figures can show a problem that no user has felt yet, such as a disk that is filling, or errors that a retry hides. But they come from the system itself, so if it is wrong about itself, they may be wrong too (the lesson's own reasoning). A black-box test looks from outside, so it can't be fooled that way. In return, the SRE book says it forces discipline to page a human only when a problem is already ongoing, and that for "not-yet-occurring but imminent problems" it is "fairly useless" ([SRE book, ch. 6](https://sre.google/sre-book/monitoring-distributed-systems/)).

```mermaid
flowchart TD
  Q["Something seems wrong"] --> C{"Does it work<br/>right now?"}
  C -->|"ask a health check"| M{"Since when, and<br/>what else changed?"}
  M -->|"read the metrics"| L{"Why did it<br/>happen?"}
  L -->|"read the logs<br/>from that time"| F["Fix and follow up"]
```

```quiz
question: "Users say the intranet site was slow for an hour this morning but is fine now. What do you look at first?"
choices:
  - text: "The metrics history for that hour, to see which resource changed and when"
    correct: true
    why: "Metrics kept over time show the hour that went wrong and what moved with it; then the logs from that time explain why."
  - text: "A health check of the site, run now"
    why: "A check answers only whether it works now, and users already told you it does."
  - text: "The logs, read from the top of today's file"
    why: "Without a time from the metrics you read thousands of lines blind; logs answer why once you know when."
```

## The USE method: a checklist for every resource

**The plain idea.** When a server is slow, it is tempting to run whichever tool you know best and stare at it. Brendan Gregg's **USE method** replaces that with a checklist: "For every resource, check utilization, saturation, and errors." Asking the same three questions of every resource means you don't miss the one you didn't think of.

**Why it starts with questions.** His point is the direction of the work: start with the questions, then look for a tool that answers each one. The usual way round, starting from what the tool prints, leaves out whatever the tool doesn't show, and never tells you so ([Gregg, The USE Method](https://www.brendangregg.com/usemethod.html)).

His three words, in his definitions:

- **Utilization**: "the average time that the resource was busy servicing work".
- **Saturation**: "the degree to which the resource has extra work which it can't service, often queued".
- **Errors**: "the count of error events".

A supermarket checkout is a fair picture. Utilization is how much of the hour the cashier was scanning. Saturation is the queue of carts. Errors are the scans that failed. A cashier busy 100 % of the time with no queue is fine; a queue means customers are waiting. The analogy stops at errors: a server's errors are often silent, counted in a file nobody reads, not shouted across the shop.

Gregg's guidance on reading the answers: "100% utilization is usually a sign of a bottleneck (check saturation and its effect to confirm)", and "any degree of saturation can be a problem (non-zero)". He also says high utilization "(eg, beyond 70%)" can become a problem. That 70 % is his example, not a rule, and he warns that an average over an interval "can hide short bursts of 100% utilization". He suggests checking errors first, because they are "usually quicker and easier to interpret".

**How an average hides the trouble.** Gregg tells of a customer with slow responses whose monitoring never showed the processors above 80 %. The tool reported averages over five minutes. Inside those minutes the processors hit 100 % for seconds at a time, and work queued up ([Gregg, The USE Method](https://www.brendangregg.com/usemethod.html)). Nothing was wrong with the tool. The question was about seconds and the answer was about minutes. When a graph and your users disagree, check the length of the average before you doubt the users.

**The Linux sources.** Gregg's Linux checklist names a source for every box. The card fills it in for five resources: the central processing unit (CPU), memory, disk input/output, disk space and the network. A few names in it come back later: the out-of-memory (OOM) killer, which ends a process when memory runs out; the Transmission Control Protocol (TCP), whose resent segments hint at drops; and `ENOSPC`, the error a write gets when a disk is full. Then one row turns bad.

```show
title: "The USE checklist on one Linux server"
text: "Five resources, three questions each. Watch where each answer comes from, then which box would point at the problem."
simplifies: "Five of the checklist's resources and one or two sources per box; the checklist lists more tools, per-process views and controllers. No measured values: the cells name where to look."
scene:
  type: table
  from: "Brendan Gregg, USE Method: Linux Performance Checklist (brendangregg.com)"
tables:
  "USE checklist":
    columns: [resource, utilization, saturation, errors]
    rows:
      - [CPU, "", "", ""]
      - [memory, "", "", ""]
      - [disk I/O, "", "", ""]
      - [disk space, "", "", ""]
      - [network, "", "", ""]
simulate:
  - caption: "The checklist starts as an empty grid: five resources of one server, and three questions for each."
  - caption: "Utilization first, the share of time each resource was busy. For the disk it is iostat's %util; for disk space, simply df."
    tables: {"USE checklist": {set: [[CPU, "vmstat 1: us + sy + st", "", ""], [memory, "free -m, vmstat free", "", ""], [disk I/O, "iostat -xz 1: %util", "", ""], [disk space, "df -h", "", ""], [network, "ip -s link: rate vs max", "", ""]]}}
  - caption: "Saturation next, the queues. The processor's run queue longer than the processor count, swapping, a disk queue or slow requests, dropped packets."
    tables: {"USE checklist": {set: [[CPU, "vmstat 1: us + sy + st", "vmstat r > CPU count", ""], [memory, "free -m, vmstat free", "vmstat si/so, OOM killer", ""], [disk I/O, "iostat -xz 1: %util", "aqu-sz > 1, or high await", ""], [disk space, "df -h", "once full: ENOSPC", ""], [network, "ip -s link: rate vs max", "drops, TCP retransmits", ""]]}}
  - caption: "Errors last: hardware errors in the kernel log, the drive's own error counters, failed writes, interface errors."
    tables: {"USE checklist": {set: [[CPU, "vmstat 1: us + sy + st", "vmstat r > CPU count", "perf, if the CPU counts them"], [memory, "free -m, vmstat free", "vmstat si/so, OOM killer", "dmesg: hardware failures"], [disk I/O, "iostat -xz 1: %util", "aqu-sz > 1, or high await", "smartctl, ioerr_cnt"], [disk space, "df -h", "once full: ENOSPC", "ENOSPC in the logs"], [network, "ip -s link: rate vs max", "drops, TCP retransmits", "ip -s link: errors"]]}}
  - caption: "Users complain. The processor and memory rows look calm, but the disk I/O row shows a queue and slow requests: saturation, not a busy processor."
    mark: {"USE checklist": {disk I/O: {saturation: bad}, CPU: ok, memory: ok}}
  - caption: "In the end the grid pointed at one box, disk I/O saturation, in a few minutes. Next you'd ask which process fills that queue, as logs-performance-io does."
    mark: {"USE checklist": {disk I/O: {saturation: bad, resource: warn}}}
```

Two of those sources deserve a closer look, because you'd run them first on your own Debian or Red Hat Enterprise Linux (RHEL) machine:

```text
vmstat 1 5
iostat -xz 1 5
```

| Part | Meaning |
|---|---|
| `vmstat` | virtual memory statistics, with processor and I/O summaries (vmstat(8)) |
| `1` | the delay: a new report every second |
| `5` | the count: stop after five reports |
| `iostat` | per-device I/O statistics, from the sysstat package (iostat(1)) |
| `-x` | "Display extended statistics": queue length, wait times, `%util` |
| `-z` | omit devices with no activity during the interval |

Both tools have a trap: the **first report** is an average since the machine booted. Read from the second line on (vmstat(8), iostat(1)).

The `vmstat` fields the checklist uses:

- `r`: runnable processes.
- `b`: processes blocked on I/O.
- `si` and `so`: memory swapped in and out per second.
- `us`, `sy`, `wa`, `st`: the time spent in user code, kernel code, waiting for I/O, and stolen by the hypervisor, the program that runs a VM.

In `iostat -x`, `r_await` and `w_await` are the average milliseconds a read or write took, `aqu-sz` the average queue length, and `%util` the share of time requests were issued to the device.

<details class="deeper"><summary>Going deeper: when %util lies, and why network has two rows of signs</summary>

iostat(1) warns that `%util` near 100 % means saturation only "for devices serving requests serially". For devices serving requests in parallel, "such as RAID arrays and modern SSDs", it "does not reflect their performance limits". So on a redundant array of independent disks (RAID) or a solid-state drive (SSD), trust `aqu-sz` and the await times more than `%util`.

Gregg lists dropped packets under both saturation and errors for network interfaces, because a drop can come from a full queue or from a fault. For TCP, retransmitted segments are a saturation sign: something on the path dropped them.

His checklist also leaves the load average out of the processor row on purpose: Linux load averages include tasks waiting on the disk, so they don't measure the processor alone. The next section explains why.

</details>

```quiz
question: "On a server, vmstat shows the processors 30 % busy, but its r column stays at three times the processor count. What does the USE method say?"
choices:
  - text: "The processor is saturated: tasks are queuing for it, even though the average looks moderate"
    correct: true
    why: "Saturation is the queue, and any non-zero saturation can be a problem; a moderate average can hide bursts of 100 %."
  - text: "Nothing is wrong, because utilization is under 70 %"
    why: "70 % is Gregg's example of where high utilization can start to hurt, not a pass mark; the queue is the stronger sign."
  - text: "The disk is the problem, because r counts tasks waiting on the disk"
    why: "r counts runnable processes, running or waiting for processor time; tasks blocked on I/O are counted in b."
```

## Load average and pressure stall information

**The plain idea.** The **load average** is a long-standing summary of how busy a machine is: three numbers, for roughly the last 1, 5 and 15 minutes. People often read it as a processor percentage. It isn't one, and on Linux it isn't even about the processor alone.

proc_loadavg(5) says the three numbers count "jobs in the run queue (state R) or waiting for disk I/O (state D)". State `D` is **uninterruptible sleep**: a task waiting inside the kernel, usually for the disk. Gregg's post "Linux Load Averages: Solving the Mystery" traces this to a 1993 kernel patch. Its author argued that a "heavily disk-bound system might be extremely sluggish but only have a TASK_RUNNING average of 0.1". Linux thereby changed, in Gregg's words, from "CPU load averages" to "system load averages".

Two more facts from the same post change how you read the numbers. They "aren't really averages, and they aren't 1, 5, and 15 minutes": they are exponentially damped sums, so the 1-minute figure still carries load from before that minute. And there is no fixed good value. Dividing by the processor count is a rough guide for processor-only load, but Linux's figure mixes processors, disks and some locks. Gregg's advice is to compare: if a system normally runs fine at 20 and is now at 40, look closer with other metrics.

The file behind `uptime` and `top` is `/proc/loadavg`. It has five fields: the three averages, then two numbers separated by a slash, the runnable scheduling entities (processes and threads) and the number that exist, and last the process ID of the newest process (proc_loadavg(5)).

**Pressure stall information.** Linux has a newer, clearer answer to "is anything waiting?". PSI measures the share of time tasks were stalled for want of one resource. The kernel's documentation puts it as quantifying "the disruptions caused by such resource crunches". There is one file per resource, `/proc/pressure/cpu`, `/proc/pressure/memory` and `/proc/pressure/io`, and the kernel documentation shows their format:

```text
some avg10=0.00 avg60=0.00 avg300=0.00 total=0
full avg10=0.00 avg60=0.00 avg300=0.00 total=0
```

Reading it field by field:

| Field | Meaning (kernel PSI documentation) |
|---|---|
| `some` | the share of time at least one task was stalled on this resource |
| `full` | the share of time all non-idle tasks were stalled at once: no useful work got done |
| `avg10`, `avg60`, `avg300` | those shares in percent, over the last 10, 60 and 300 seconds |
| `total` | the whole stall time so far, in microseconds; catches spikes too short for the averages |

The checkout picture works again. `some` is "at least one customer was waiting"; `full` is "every customer was waiting and nobody was being served". For the processor, `full` is undefined system-wide; the kernel reports it, as zero, only since 5.13 for compatibility. Every control group (cgroup) has the same three files, `cpu.pressure`, `memory.pressure` and `io.pressure`, so you can ask the question of one service. `logs-performance-io` reads a service's `io.pressure` for real.

**Why a new figure was needed.** Load tells you how many are waiting, not how much it hurts. Ten tasks that each wait a moment and ten that are stuck look the same (the lesson's own illustration). PSI counts lost time instead. One detail matters for memory. A program that is just starting reads a lot from disk too, and that is normal; so only pages that were pushed out and had to be fetched *again* count as pressure ([LWN, July 2018](https://lwn.net/Articles/759781/)). The aim, in the kernel's documentation, is to avoid both under-using hardware and suffering the disruptions of too much overcommit (promising more than the machine has), so machines can be used fully without risking major disruptions ([kernel PSI documentation](https://docs.kernel.org/accounting/psi.html)).

```show
title: Load and pressure on the PYITE VM, read once
text: A throwaway lab container reads the VM kernel's /proc/loadavg and pressure files, the same files every container on the VM shares.
simplifies: "One reading taken at one moment on a quiet VM, not a trend; the memory file is left out (all zeros in the averages)."
scene:
  type: terminal
  host: "root@container: /"
  prompt: "#"
  from: "throwaway docker run --rm pyite/linux:latest, VM kernel 6.8.0-155-generic"
simulate:
  - caption: "nproc: this VM has 12 processors. A load average means little until you know how many there are."
    run:
      cmd: nproc
      out: "12"
      hl: {"12": info}
  - caption: "/proc/loadavg: 0.58, 0.89 and 1.52 over 1, 5 and 15 minutes, far below 12. Then 3 runnable of 410 entities, and 14, the newest process ID."
    run:
      cmd: cat /proc/loadavg
      out: "0.58 0.89 1.52 3/410 14"
      hl: {"0.58 0.89 1.52": info, "3/410": muted}
  - caption: "CPU pressure: some task waited for a processor about 0.9 % of the last 10, 60 and 300 seconds. full is reported as zero for the processor."
    run:
      cmd: cat /proc/pressure/cpu
      out: |
        some avg10=0.88 avg60=0.92 avg300=0.94 total=4153553479
        full avg10=0.00 avg60=0.00 avg300=0.00 total=0
      hl: {"avg10=0.88": info, "full avg10=0.00": muted}
  - caption: "I/O pressure: next to nothing, 0.02 % over the last minute. total keeps counting microseconds of stall since boot."
    run:
      cmd: cat /proc/pressure/io
      out: |
        some avg10=0.00 avg60=0.02 avg300=0.00 total=99385302
        full avg10=0.00 avg60=0.02 avg300=0.00 total=86171147
      hl: {"avg60=0.02": info, "total=99385302": muted}
  - caption: "In the end, the host is healthy at this moment: low load for 12 processors and almost no waiting. One reading says nothing about a trend, which is why the next section collects over time."
    run:
      hl: {"some avg10=0.00": ok}
```

<details class="deeper"><summary>Going deeper: being told instead of asking</summary>

A program can write a trigger into a pressure file, `<some|full> <stall amount in us> <time window in us>`, and then wait on the open file with `poll()`. The kernel wakes it when the stall in any window exceeds the amount, at most once per window. Unprivileged users must use windows in multiples of 2 seconds (kernel PSI documentation). This lets a service react to memory pressure before the OOM killer does. The `sar -q` command of recent sysstat releases also records PSI history, as `%scpu-10`, `%sio-10`, `%fmem-10` and their siblings (sar(1)).

</details>

```quiz
question: "A server's load average is twice its processor count, yet top shows the processors mostly idle. What is the most likely reading?"
choices:
  - text: "Many tasks are in uninterruptible sleep, usually waiting on the disk; check I/O saturation and /proc/pressure/io"
    correct: true
    why: "On Linux the load average counts state D tasks too, so a disk-bound server can show a high load with idle processors."
  - text: "The load average is wrong and can be ignored"
    why: "It is counting exactly what it was designed to count since 1993: running, runnable and disk-waiting tasks."
  - text: "The processors are saturated, so add more"
    why: "Idle processors aren't the bottleneck; more of them won't shorten a disk queue."
```

## Collecting over time

**The plain idea.** A number read once tells you little. "The disk is 80 % full" might be normal or a disaster: it depends on whether it was 79 % last month or 40 % yesterday. Monitoring keeps every measurement with its time, so you can ask about trends and about the past.

**What to compare with.** The most useful figure during a problem is the same figure from an ordinary day. If you begin collecting after the trouble starts, you'll have many numbers and nothing to hold them against. That is why the collector goes in when the server is set up. The sysstat package's own notes describe its purpose in this way: a record of daily use, so that there is something to compare with when a problem comes ([sysstat FAQ](https://raw.githubusercontent.com/sysstat/sysstat/master/FAQ.md)).

**One host: sar.** The sysstat package's collector, `sa1`, "collects and stores binary data in the current standard system activity daily data file" (sa1(8)). Its manual shows it run from cron every 10 minutes; recent Debian runs it from a systemd timer instead, as `logs-performance-io` measures. `sar` reads the files back, one row per sample. sar(1) names the files `saDD` (the day of the month), by default under `/var/log/sa`; Debian uses `/var/log/sysstat`. A command you'd run on your own server, after a night you want to explain:

```text
sar -q -s 01:00:00 -e 05:00:00
```

| Part | Meaning (sar(1)) |
|---|---|
| `-q` | queue and load: `runq-sz` tasks running or waiting to run, `plist-sz` tasks in the list, `ldavg-1` and its siblings, `blocked` tasks waiting for I/O |
| `-s 01:00:00` | start at 01:00; without it, the report starts at 08:00:00 |
| `-e 05:00:00` | end at 05:00; the default end is 18:00:00 |

With no `-f`, `sar` reads today's file. Other reports use the same files: `-d` for devices, `-r` for memory (`%memused`), `-n DEV` for network interfaces, `-F` for file systems with free space and free inodes.

**Why every ten minutes is enough, and when it isn't.** The same notes defend the long interval: sar runs every ten minutes by default, and gathering a huge amount of data at sub-second intervals can be resource-consuming. The conclusion that follows is the lesson's own. Ten minutes suits trends, but a stall of a few seconds disappears in such an average, so pick the interval from the shortest thing you need to see.

**Many hosts: an agent and a time-series store.** sar keeps history on the machine itself, which is the machine that is in trouble. With many servers you want the history in one place. Prometheus is one open-source example. Its overview says "time series collection happens via a pull model over HTTP": each host runs a small **exporter**, and the Prometheus server fetches its page of metrics on a schedule.

HTTP is the Hypertext Transfer Protocol, the web's protocol. For Linux hosts the exporter is `node_exporter`, "Prometheus exporter for hardware and OS metrics exposed by *NIX kernels", on port 9100 by default. Its default collectors include `loadavg`, `pressure`, `filesystem`, `diskstats`, `meminfo` and `netdev`, the same kernel figures as above.

**Why fetch, and not wait to be sent?** Both ways work, and the project says the question shouldn't be a major point in choosing a system, though it believes pulling is slightly better. Its listed reasons: you can start extra monitoring instances as needed, you can more easily and reliably tell if a target is down, and you can open a target's page in a browser to inspect its health.

The lesson's own gloss on the second: if a host is supposed to send and nothing comes, you can't tell "all quiet" from "dead", but if the server asks and gets no answer, that is an answer ([Prometheus FAQ](https://prometheus.io/docs/introduction/faq/)).

Prometheus decides that something is wrong, but it doesn't contact anyone. A separate program, **Alertmanager**, receives its alerts, groups them and sends the notifications.

```show
title: "One scrape, one rule, one person told"
text: "Prometheus pulls a host's metrics, a rule decides, Alertmanager tells someone. Then the host stops answering."
simplifies: "One host and one rule. Default intervals from the Prometheus docs; real setups add service discovery, many rules, routing and silences. Metric names only, no values."
scene:
  type: ladder
  from: "Prometheus docs: overview, configuration, alerting rules, jobs and instances; node_exporter"
  parties: [{node: node_exporter}, {prom: Prometheus}, {rule: alert rule}, {am: Alertmanager}, {person: on-call person}]
simulate:
  - caption: "Every scrape_interval (default 1m) Prometheus fetches the exporter's page at /metrics, the default metrics_path."
    send: [{from: prom, to: node, label: "GET :9100/metrics"}]
  - caption: "The exporter answers with the kernel's figures as text. Prometheus stores each sample with its time, and records up = 1 for the target."
    send: [{from: node, to: prom, label: "node_filesystem_avail_bytes, …"}]
    mark: {prom: {text: "up = 1", tone: ok}}
  - caption: "Every evaluation_interval (default 1m) Prometheus runs its rules over the stored samples. This rule's condition is true, so the alert waits out its for: duration as pending."
    send: [{from: prom, to: rule, label: "evaluate expr over samples"}]
    mark: {rule: {text: pending, tone: warn}}
  - caption: "Still true after for: the alert fires and goes to Alertmanager with its labels and annotations."
    send: [{from: rule, to: am, label: "alert firing + labels"}]
    mark: {rule: {text: firing, tone: bad}}
  - caption: "Alertmanager waits group_wait for related alerts, then sends one notification to the receiver its routes pick."
    send: [{from: am, to: person, label: "one grouped notification"}]
    mark: {person: {text: paged, tone: warn}}
  - caption: "Later the host stops answering. The scrape fails, and Prometheus records up = 0: the host's own metrics stop, so only an alert on up can notice."
    send: [{from: prom, to: node, label: "GET :9100/metrics", drop: "scrape failed"}]
    mark: {prom: {text: "up = 0", tone: bad}}
```

The last step of the card matters. When the host dies, its metrics simply stop arriving, and a rule like "disk more than 90 % full" goes quiet instead of firing. Prometheus records a synthetic series for every target, `up`: "1 if the instance is healthy, i.e. reachable, or 0 if the scrape failed" (Prometheus, jobs and instances). An alert on `up == 0` is how a pull model notices silence. `auto-observability-primer` builds the rest of this stack (queries, alert states, Alertmanager's routing).

```quiz
question: "A server's disk filled and its service failed overnight, but no disk alert fired. In Prometheus its metrics simply stop at 02:10. What does that tell you?"
choices:
  - text: "The scrapes failed from 02:10, so the disk rule had no new samples to fire on; an alert on up would have caught it"
    correct: true
    why: "A rule can only fire on samples it has; when the target stops answering, up drops to 0 and is the only series still telling the story."
  - text: "The disk wasn't really full, or the rule would have fired"
    why: "A rule over missing samples returns nothing, whatever the disk did."
  - text: "Prometheus pushes too slowly for a night shift"
    why: "Prometheus pulls; the problem was that there was nothing left to pull from."
```

## Health checks and self-healing

**The plain idea.** A metric tells you a number; a health check asks the service a direct question. There are two places to ask from. A service can check **itself** and report "I'm fine". Or something **outside** can act like a user, a **synthetic check**, and see whether the answer comes back right and in time.

A shopkeeper who says "we're open" is the inside check; a mystery shopper who walks in and buys something is the outside one. Both are useful, and only the second proves a customer can get served. The analogy stops at cost: a synthetic check runs every minute, forever, and tests only the one path you scripted.

**From outside.** Prometheus's `blackbox_exporter` probes endpoints the way a client would: over HTTP and its encrypted form HTTPS, the Domain Name System (DNS), TCP, the Internet Control Message Protocol (ICMP, the protocol of `ping`) and gRPC, a protocol programs use to call each other. It reports `probe_success` for each probe. Prometheus's alerting advice says to alert "on high latency and error rates as high up in the stack as possible", and a probe that loads the real page is that high. It also catches what the host can't report about itself: a network path, a firewall, a host that is down.

**From inside, with systemd.** systemd can watch and restart a service on its own (systemd.service(5)). These are settings in the unit file `systemd-units-resources` and `systemd-units-timers` work with:

| Setting | What it does |
|---|---|
| `Restart=` | when to restart the service after it ends: `no` (the default), `on-success`, `on-failure`, `on-abnormal`, `on-watchdog`, `on-abort` or `always` |
| `RestartSec=` | how long to sleep before restarting; 100 ms by default |
| `WatchdogSec=` | the service must send `WATCHDOG=1` within this time, again and again, or it is treated as hung, put in a failed state and killed with `SIGABRT`; 0, the default, turns it off |
| `StartLimitIntervalSec=`, `StartLimitBurst=` | start rate limiting: by default, more than 5 starts in 10 s and systemd stops trying (systemd.unit(5), systemd-system.conf(5)) |

The watchdog turns "the process exists" into "the process is still making progress": a service stuck in a loop stops sending `WATCHDOG=1`, and systemd notices. systemd passes the interval to the service in the `WATCHDOG_USEC` environment variable, so the service only works with it if its code was written to.

**Who watches the watchman?** systemd's authors describe a chain. The service reports to systemd. systemd in turn can report to a small timer in the hardware, if the machine has one. If systemd or the kernel hangs, the reports stop, and the hardware restarts the machine. Embedded devices often rely on such a timer, and so do servers that must stay available ([Poettering, "systemd for Administrators, Part XV"](http://0pointer.de/blog/projects/watchdog.html)).

Self-healing has a cost: it hides trouble. A service that crashes and restarts every few minutes may look healthy to a check that runs between crashes. So treat restarts as a metric too. They are in the journal (`logs-journal-journalctl`), and a rising count is worth a look before the start limit is hit and the service stays down.

**Why there is a limit on trying again.** A service that fails at once and restarts at once can keep a processor busy, fill the log, and flood a database with half-open connections. Stopping after a few quick failures turns a hidden problem into a visible one. systemd can also wait longer and longer between tries, which gives a struggling neighbor time to recover ([systemd.service(5)](https://manpages.debian.org/trixie/systemd/systemd.service.5.en.html)). The reasoning and the examples of damage are the lesson's own.

```quiz
question: "A web service has Restart=always. The inside check says healthy, but customers report errors several times an hour. What would you check first?"
choices:
  - text: "The journal for repeated restarts of the unit, and an outside probe of the real page"
    correct: true
    why: "Restart= can hide crashes between checks; the journal records each restart, and a synthetic check sees what customers see."
  - text: "Raise StartLimitBurst so systemd never gives up"
    why: "That hides the crashes even longer; first find out how often and why the service dies."
  - text: "Nothing, since the service's own check passes"
    why: "An inside check tests only what the service knows about itself, and runs only at its own moments."
```

## Thresholds, trends and alerts worth waking for

**The plain idea.** An alert is a promise: when it goes off, a person must act. Every alert that turns out to need nothing breaks that promise a little. The SRE book is blunt about the result: "When pages occur too frequently, employees second-guess, skim, or even ignore incoming alerts."

**What a page costs.** The same chapter counts it plainly. At work, a page breaks someone's concentration. At home, it takes personal time, perhaps sleep. And it gets worse by itself: when pages occur too frequently, people second-guess, skim, or even ignore a real page masked by the noise ([SRE book, ch. 6](https://sre.google/sre-book/monitoring-distributed-systems/)). The lesson's own conclusion: the measure of an alert isn't whether it ever caught something, but how often it was right when it went off.

**Symptoms over causes.** Alert on what users feel, investigate the causes with dashboards. The SRE book's **four golden signals** are:

- **Latency**: "the time it takes to service a request". The book adds that "a slow error is even worse than a fast error".
- **Traffic**: demand, such as requests per second.
- **Errors**: "the rate of requests that fail".
- **Saturation**: "how 'full' your service is", noting that "many systems degrade in performance before they achieve 100% utilization".

The USE figures above are causes; these four are symptoms.

**Whose symptom is it?** The chapter adds a useful complication. In a system with layers, one team's symptom is another team's cause. A slow database is the symptom for the people who run databases, and a cause for the people who run the website. So "alert on symptoms" really means: alert on what *your* users feel, whoever they are.

**Tests for an alert,** from the same chapter: "Every page should be actionable." Ask "Can I take action in response to this alert?" and "Will I ever be able to ignore this alert, knowing it's benign?". If a page "merely merits a robotic response, it shouldn't be a page": script the response instead. Prometheus's advice agrees: "avoid having pages where there is nothing to do".

**Two stories from Google.** Many years ago, the team behind the storage system Bigtable was getting alerts by mail and by pager in such numbers that they often missed the ones that mattered. They relaxed the target for a while, switched the mails off, and used the quiet to repair the real cause. The Gmail team built a tool to "poke" a buggy scheduler, and argued about automating the whole loop, since some worried that a workaround would delay a real fix ([SRE book, ch. 6](https://sre.google/sre-book/monitoring-distributed-systems/)). The closing advice is the lesson's own. Look at the pages of a whole quarter, and not only at the one that woke you.

**Static thresholds and trends.** A **static threshold** fires when a value crosses a fixed line. It is simple and easy to explain, but the line is a guess. None of this lesson's sources gives a general number such as "alert at 80 %", and you shouldn't trust one that does without knowing the system. A **trend** asks where the value is heading. The SRE book's example of saturation is predictive: "It looks like your database will fill its hard drive in 4 hours." In Prometheus, `predict_linear()` "predicts the value of time series `t` seconds from now", using simple linear regression over a range of samples, and only for gauges, values that go up and down, like free space.

**Averages mislead here as well.** Suppose the average answer takes a tenth of a second. One request in a hundred may still take five seconds, and the average won't show it. If a page needs answers from several such services, slow ones stop being rare. The SRE book's remedy is to count requests by how long they took, in a few groups, and to watch the slow end ([SRE book, ch. 6](https://sre.google/sre-book/monitoring-distributed-systems/)).

```show
title: "A disk fills over a night: a line against a trend"
text: "The same disk, two alert rules. One waits for a fixed line; one asks when the disk will be full."
simplifies: "An illustration, not a measured night: no values, only how each rule behaves as free space falls steadily. predict_linear from the Prometheus docs; the 4-hour horizon from the SRE book."
scene:
  type: lanes
  from: "Prometheus docs (predict_linear); Google SRE book, ch. 6 (saturation, 4 hours)"
  lanes: [{disk: free space}, {static: static line}, {trend: trend rule}, {person: on-call}]
  slots: [{eve: evening}, {late: late evening}, {mid: midnight}, {small: small hours}, {dawn: dawn}]
simulate:
  - caption: "Evening: a job starts writing to a log without rotation, and free space starts to fall at a steady rate."
    pins: {now: eve}
    mark: {disk.eve: {text: falling steadily, tone: warn}, static.eve: {text: under the line, tone: ok}, trend.eve: {text: "full in over 4 h", tone: ok}}
  - caption: "Late evening: the static rule is still quiet, the disk is far from its line. The trend rule's regression says the disk will be full within 4 hours, so it fires."
    pins: {now: late}
    mark: {disk.late: {text: falling steadily, tone: warn}, static.late: {text: under the line, tone: ok}, trend.late: {text: "full within 4 h", tone: bad}, person.late: {text: paged, tone: warn}}
  - caption: "The on-call person has hours to act: they find the job, rotate its log, and free space stops falling."
    pins: {now: mid}
    mark: {disk.mid: {text: steady again, tone: ok}, trend.mid: {text: resolved, tone: ok}, person.mid: {text: rotated the log, tone: ok}}
  - caption: "The other ending: had only the static line existed, it would fire in the small hours, when the disk is nearly full."
    pins: {now: small}
    mark: {disk.small: {text: nearly full, tone: bad}, static.small: {text: "crossed, fires", tone: bad}, person.small: {text: "paged, minutes left", tone: bad}}
  - caption: "In that ending, at dawn the disk is full and writes fail with ENOSPC. The trend alert gave hours of warning, the line only minutes."
    pins: {now: dawn}
    mark: {disk.dawn: {text: "full, ENOSPC", tone: bad}, static.dawn: {text: firing, tone: bad}}
```

A trend can be wrong too. A disk that fills in bursts, such as a weekly backup, makes a short-range regression panic every week. Pick a range that covers the normal rhythm, and keep a static line as a last resort behind it. Prometheus's alerting rules add a `for:` duration so a condition must stay true for a while before the alert fires; its documentation's example uses `for: 10m`.

```quiz
question: "A team pages on 'processor above 90 %' and gets woken twice a week; each time, the nightly report job is running and finishes fine. What should they change?"
choices:
  - text: "Page on what users feel, such as latency or errors of the service, and keep processor use on a dashboard"
    correct: true
    why: "A busy processor during a job that finishes fine needs no action; symptoms that hurt users do."
  - text: "Raise the line to 95 %"
    why: "That still pages on a cause that needs no action, just less often, and it would still miss a real problem below 95 %."
  - text: "Add a second alert at 80 % to warn earlier"
    why: "More alerts on the same harmless cause make the fatigue worse."
```

## Capacity: space and inodes

**The plain idea.** Some resources run out slowly, and then all at once. A disk doesn't get gradually slower as it fills; one day a write fails. Capacity monitoring watches the slow part so the sudden part never happens.

**What "in time" means.** In the lesson's own reasoning, the right warning point isn't a percentage. It is the time you need: to notice, to decide, to order a disk or delete something, and to do it without hurry. On a slow-filling archive, a week's warning may be right even at 60 %. On a volume that can fill in an hour, 60 % may already be late.

Gregg's checklist puts disk space under "storage capacity", with `df -h` for utilization. For saturation he writes "once it's full, ENOSPC": the error a write returns when there is no room, which errno(3) spells out as "No space left on device". Errors show up as that message in the logs. Prometheus's advice explains why capacity deserves an alert even though nothing hurts yet: "being close to capacity often requires human intervention to avoid an outage in the near future".

**Two things to run out of.** A file system has blocks for data and a fixed number of **inodes**, one per file, as `logs-performance-disk-space` explains. Millions of tiny files, a mail queue or a session directory, can use up every inode while `df -h` still shows free space. New files then fail with the same "No space left on device". So watch both:

```text
df -h
df -i
```

| Part | Meaning (df(1)) |
|---|---|
| `df` | space available on each mounted file system |
| `-h` | sizes in powers of 1024, such as `1023M` |
| `-i` | "list inode information instead of block usage" |

**Why inodes are fixed.** On an ext4 disk, mke2fs creates one inode per fixed number of bytes of space, and the bytes-per-inode ratio can't be changed after the file system is created ([mke2fs(8)](https://man7.org/linux/man-pages/man8/mke2fs.8.html)). So this isn't a limit you can raise in a hurry on the bad day. The history matters all the more: a rising count of files is a warning you can act on weeks ahead.

In the history, `sar -F` keeps both: `%fsused` for space and `%Iused`, the "percentage of file nodes used", for inodes (sar(1)). node_exporter's `filesystem` collector exports the same, so a trend rule can watch inodes just as it watches space.

```quiz
question: "An application logs 'No space left on device', but df -h shows the file system 40 % full. What do you check next?"
choices:
  - text: "df -i, because the file system may have run out of inodes"
    correct: true
    why: "Each file needs an inode, and many tiny files can use them all up while blocks remain free; new files then fail the same way."
  - text: "Nothing: df -h proves there is space, so the message is a bug"
    why: "df -h counts blocks only; the same error comes from inode exhaustion."
  - text: "The load average, because a busy disk refuses writes"
    why: "A busy disk is slow, not full; the error means there was no room."
```

## What goes wrong and how you'd see it

**An alert storm.** A switch fails and every host behind it stops answering: forty `up == 0` alerts, forty disk-trend alerts that went quiet, forty pages. The person on call can't find the cause in the noise. You'd see a flood of notifications, all starting at the same minute. The cures are in the design: alert on symptoms high in the stack, and let Alertmanager group related alerts: "Grouping categorizes alerts of similar nature into a single notification" (Alertmanager documentation). `auto-observability-primer` shows how.

**A silent check.** The worst failure is the alert that never comes. The exporter was stopped during maintenance and never started; a rule has a typo and matches nothing; the route sends to a mailbox nobody reads. Everything looks green because nothing is reporting. You'd see it only by asking "when did this alert last fire?" or by testing. Prometheus's advice calls this **metamonitoring**: alert on the monitoring itself, ideally with "a blackbox test that alerts are getting from PushGateway to Prometheus to Alertmanager to email".

**A test for this.** The best proof that alerts arrive is an alert that arrived. You can keep one that is always on, or fire one on purpose every so often, and treat its absence as the alarm. (That is this lesson's suggestion. The Prometheus advice above asks for the same thing in general terms: test the whole path, from the first program to the mailbox.)

**A full disk at night.** A log grows without rotation, the static line fires an hour before the disk is full, and the page arrives when nobody can act in time. By morning the database has stopped and the journal is full of "No space left on device". You'd see it coming in the history: `sar -F` or the `filesystem` metrics show a steady slope for hours. A trend rule fires while there is still time, and log rotation (`logs-primer`) removes the cause.

**A restart loop.** A service with `Restart=always` crashes every few minutes, and the inside check, run between crashes, says healthy. You'd see it in the journal as repeated starts of the unit, and outside as intermittent errors from a synthetic check. Once the start limit is hit, systemd stops restarting it and the service stays down.

**An average that hides the peak.** A five-minute average says the processors are 50 % busy; in fact they are at 100 % for seconds at a time and requests queue. Gregg tells of exactly this, and the SRE book warns that measuring over a minute can miss short spikes. You'd see it only at a finer resolution, or in a saturation figure such as PSI's `avg10` or its `total` counter.

```quiz
question: "No alert has fired for six weeks on a busy server. What does that tell you?"
choices:
  - text: "Not much on its own: test that the path from metric to rule to person still works"
    correct: true
    why: "Silence looks the same whether the server is healthy or the monitoring is broken; only a test, or an alert on the monitoring, tells them apart."
  - text: "The server is healthy"
    why: "A stopped exporter or a broken route also produces silence."
  - text: "The thresholds are too high and should be lowered"
    why: "Lowering lines without a reason adds noise; first prove the alerts can arrive at all."
```

## Background

**The USE method.** Brendan Gregg used the method with groups at Sun Microsystems before it had a name and taught it in performance classes. He published it in 2012. To show that the method works on unknown ground, he tried it on the guidance computer of the Apollo Lunar Module, a machine that he says he knew nothing about ([Gregg, The USE Method](https://www.brendangregg.com/usemethod.html)).

**Load averages before Linux changed them.** The older meaning, runnable processes only, is on record. RFC 546, from August 1973, reports load averages for two machines running TENEX, an early time-sharing system, and its footnote describes the load average as an average of the number of runnable processes, with the ready ones counted as those "not blocked for I/O" ([RFC 546](https://www.rfc-editor.org/rfc/rfc546.html)). The Linux patch of 29 October 1993 came from Matthias Urlichs. What annoyed him was that the load went *down* when a fast swap disk was replaced by a slow one, which seemed nonintuitive to him ([Gregg, Linux Load Averages](https://www.brendangregg.com/blog/2017-08-08/linux-load-averages.html)).

**Pressure Stall Information.** Johannes Weiner's patches for PSI were discussed in July 2018 ([LWN, July 2018](https://lwn.net/Articles/759781/)).

**Prometheus.** It was originally built at SoundCloud, a music service, and its overview page dates its inception to 2012 ([Prometheus, Overview](https://prometheus.io/docs/introduction/overview/)). Google's SRE book says Prometheus shares many similarities with Borgmon, the monitoring system built shortly after Google's Borg scheduler was created in 2003 ([SRE book, ch. 10](https://sre.google/sre-book/practical-alerting/)). That chapter describes the change both stand for: from custom scripts that check responses and alert, kept apart from any display of trends, to a model where collecting time series is central and a rich language turns them into charts and alerts.

## Summary

- Logs say what happened, metrics say how much over time, and a health check says whether something works right now. A check or metric raises the alarm, metrics show when it began, and logs say why.
- The USE method asks three questions of every resource: how busy it is, whether work is waiting, and whether errors were counted.
- Linux's load average counts tasks that run, wait to run or wait on the disk, so it isn't a processor percentage. Compare it with the same server's normal value.
- Pressure Stall Information measures the share of time tasks were stalled for want of the processor, memory or I/O.
- A history needs a collector that runs before the trouble starts: sar on one host, or an agent and a time-series store for many.
- A check from inside tests what the service knows about itself. A synthetic check from outside tests what a user gets. Automatic restarts can hide crashes, so watch the restarts too.
- Page a person only when they must act, and on what users feel. A trend can warn hours before a fixed line does.
- A file system can run out of inodes while space is free, so watch both. Monitoring can fail silently, so test that alerts arrive.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Metric | A number measured again and again, kept with its time | Logs, metrics and checks |
| White-box and black-box monitoring | Using figures the system exposes about its insides; testing what a user would see from outside | Logs, metrics and checks |
| Utilization | How busy a resource was over an interval | The USE method: a checklist for every resource |
| Saturation | Work a resource couldn't take yet, usually queued | The USE method: a checklist for every resource |
| Load average | A running average of tasks running, waiting to run or waiting on the disk | Load average and pressure stall information |
| Uninterruptible sleep (state D) | A task waiting inside the kernel, usually for the disk | Load average and pressure stall information |
| Pressure Stall Information (PSI) | The share of time tasks were stalled for want of one resource | Load average and pressure stall information |
| Exporter | A small program on a host that offers its metrics for Prometheus to fetch | Collecting over time |
| Synthetic check | A test from outside that acts like a user | Health checks and self-healing |
| Four golden signals | Latency, traffic, errors and saturation | Thresholds, trends and alerts worth waking for |
| Inode | The entry each file needs in its file system; an ext4 disk has a fixed number | Capacity: space and inodes |
| Metamonitoring | Alerting on the monitoring itself | What goes wrong and how you'd see it |

## Check your understanding

1. A colleague says "the load average is 8 on an 8-processor server, so the processors are fully used". What would you tell them, and what would you look at?

   <details class="deeper"><summary>Answer</summary>

   On Linux the load average counts tasks running, waiting to run and waiting on the disk, so it doesn't say the processors are full. Look at processor utilization per processor, `vmstat`'s `r` against the processor count, and `/proc/pressure/cpu` and `/proc/pressure/io` to see which resource tasks are waiting for.

   </details>

2. You apply the USE method to a slow server. Utilization is moderate everywhere. Why keep going, and where?

   <details class="deeper"><summary>Answer</summary>

   Moderate averages can hide saturation and bursts. Check saturation for each resource (run queue, swapping, disk queue and await, drops) and errors, which are quick to read and often decisive.

   </details>

3. When would you choose a synthetic check from outside over a service's own health check?

   <details class="deeper"><summary>Answer</summary>

   When you need to know what a user gets: an outside check also tests the network path, the firewall and whether the host is up at all, which the service can't report about itself. Use the inside check for early, detailed signs.

   </details>

4. You are asked to add an alert. Which questions decide whether it should page a person?

   <details class="deeper"><summary>Answer</summary>

   Is it urgent, is it something users feel or will soon, can someone act on it, and does the action need judgment? If it can be ignored safely or needs only a scripted response, it belongs on a dashboard or in automation, not on a pager.

   </details>

5. How would you notice that your monitoring itself has stopped working?

   <details class="deeper"><summary>Answer</summary>

   Alert on the monitoring: on `up == 0` for scrape targets, on the health of Prometheus and Alertmanager, and with an end-to-end test that an alert really reaches a person.

   </details>

## Where you'll see this

- `logs-primer`: logs, priorities, rotation, and the troubleshooting method a page starts.
- `logs-journal-journalctl`, `logs-journal-syslog`: reading the logs that explain what the metrics show, and restarts in the journal.
- `logs-performance-cpu-memory`: load average, processor time and memory on a real problem.
- `logs-performance-disk-space`: what fills a file system, `df` against `du`, and inodes.
- `logs-performance-io`: `iostat`, a service's `io.pressure`, and `sar` history from the sysstat timer.
- `logs-troubleshooting`: a host's problems to find with these methods.
- `systemd-units-resources`: control groups, resource limits and their pressure files.
- `systemd-units-timers`: timers like the one that runs the sysstat collector.
- `auto-observability-primer` and `auto-observability-alerts`: a Prometheus stack with exporters, alert rules and Alertmanager.

## Reference

- [Brendan Gregg, The USE Method](https://www.brendangregg.com/usemethod.html): the definition, utilization, saturation and errors, checking errors first, 100 % utilization and non-zero saturation, the "beyond 70%" example, averages hiding bursts (The USE method, What goes wrong)
- [Brendan Gregg, USE Method: Linux Performance Checklist](https://www.brendangregg.com/USEmethod/use-linux.html): the Linux source of each box, `vmstat r` against the processor count, `iostat` queue and await, dropped packets as both saturation and errors, load average left out of the processor row, "once it's full, ENOSPC" (The USE method, Capacity)
- [Brendan Gregg, Linux Load Averages: Solving the Mystery](https://www.brendangregg.com/blog/2017-08-08/linux-load-averages.html): uninterruptible tasks, the 1993 patch, system load averages, damped sums, comparing against normal (Load average, Background)
- [proc_loadavg(5)](https://man7.org/linux/man-pages/man5/proc_loadavg.5.html): the five fields of `/proc/loadavg`, run queue or disk wait (Load average)
- [Linux kernel documentation, PSI - Pressure Stall Information](https://docs.kernel.org/accounting/psi.html): the pressure files, `some` and `full`, `avg10/60/300`, `total`, triggers, cgroup files (Load average and PSI)
- [vmstat(8)](https://man7.org/linux/man-pages/man8/vmstat.8.html): delay and count, the first report since boot, the `r`, `b`, `si`, `so`, `us`, `sy`, `wa`, `st` fields (The USE method)
- [iostat(1)](https://man7.org/linux/man-pages/man1/iostat.1.html): `-x`, `-z`, the first report since boot, `r_await`, `w_await`, `aqu-sz`, `%util` and its caveat for parallel devices (The USE method)
- [sar(1)](https://man7.org/linux/man-pages/man1/sar.1.html) and [sa1(8)](https://man7.org/linux/man-pages/man8/sa1.8.html): daily data files, `-q` fields and PSI keywords, `-s`/`-e` defaults, `-F` space and inode fields, sa1 from cron every 10 minutes (Collecting over time, Capacity)
- [df(1)](https://man7.org/linux/man-pages/man1/df.1.html): `-h`, `-i` (Capacity)
- [Google SRE book, chapter 6: Monitoring Distributed Systems](https://sre.google/sre-book/monitoring-distributed-systems/): white-box and black-box, "what's broken, and why", the four golden signals, the 4-hour disk example, actionable pages, alert fatigue, measurement resolution (Logs, metrics and checks, Thresholds, What goes wrong)
- [Prometheus, Overview](https://prometheus.io/docs/introduction/overview/): pull model over HTTP, components, exporters, Alertmanager (Collecting over time)
- [Prometheus, Configuration](https://prometheus.io/docs/prometheus/latest/configuration/configuration/): `scrape_interval` and `evaluation_interval` default 1m, `metrics_path` default `/metrics` (Collecting over time)
- [Prometheus, Jobs and instances](https://prometheus.io/docs/concepts/jobs_instances/): the `up` series (Collecting over time, What goes wrong)
- [Prometheus, Alerting rules](https://prometheus.io/docs/prometheus/latest/configuration/alerting_rules/): `for:`, pending, the `for: 10m` example (Collecting over time, Thresholds)
- [Prometheus, Query functions](https://prometheus.io/docs/prometheus/latest/querying/functions/): `predict_linear()` for gauges (Thresholds)
- [Prometheus, Alerting practices](https://prometheus.io/docs/practices/alerting/): alert on symptoms high in the stack, no pages with nothing to do, capacity, metamonitoring (Health checks, Thresholds, Capacity, What goes wrong)
- [node_exporter](https://github.com/prometheus/node_exporter) and [Monitoring Linux host metrics with the Node Exporter](https://prometheus.io/docs/guides/node-exporter/): port 9100, default collectors including `pressure` and `filesystem`, `node_filesystem_avail_bytes` (Collecting over time, Capacity)
- [Alertmanager](https://prometheus.io/docs/alerting/latest/alertmanager/): grouping, deduplicating and routing alerts to receivers (What goes wrong)
- [errno(3)](https://man7.org/linux/man-pages/man3/errno.3.html): `ENOSPC`, "No space left on device" (Capacity)
- [blackbox_exporter](https://github.com/prometheus/blackbox_exporter): probes over HTTP, HTTPS, DNS, TCP, ICMP and gRPC, `probe_success` (Health checks)
- [systemd.service(5)](https://man7.org/linux/man-pages/man5/systemd.service.5.html): `Restart=` values and default, `RestartSec=`, `WatchdogSec=`, `WATCHDOG=1`, `WATCHDOG_USEC` (Health checks)
- [systemd.unit(5)](https://man7.org/linux/man-pages/man5/systemd.unit.5.html) and [systemd-system.conf(5)](https://man7.org/linux/man-pages/man5/systemd-system.conf.5.html): start rate limiting and its defaults, 10 s and 5 starts (Health checks)
- [Prometheus, FAQ](https://prometheus.io/docs/introduction/faq/): why it fetches metrics, and why logs belong elsewhere (Logs, metrics and checks, Collecting over time)
- [Google SRE book, chapter 10: Practical Alerting from Time-Series Data](https://sre.google/sre-book/practical-alerting/): Borgmon after 2003, its likeness to Prometheus, from check scripts to stored numbers (Background)
- B. Thomas, [RFC 546, "TENEX Load Averages for July 1973"](https://www.rfc-editor.org/rfc/rfc546.html), August 1973: load as runnable processes only (Background)
- J. Corbet, ["Tracking pressure-stall information"](https://lwn.net/Articles/759781/), LWN, 13 July 2018: Johannes Weiner's patches and how memory pressure is counted (Load average and PSI, Background)
- S. Godard, [sysstat FAQ](https://raw.githubusercontent.com/sysstat/sysstat/master/FAQ.md): the purpose of sar and its ten-minute interval (Collecting over time)
- L. Poettering, ["systemd for Administrators, Part XV"](http://0pointer.de/blog/projects/watchdog.html): the chain from service to systemd to hardware watchdog (Health checks)
- [systemd.service(5), Debian 13](https://manpages.debian.org/trixie/systemd/systemd.service.5.en.html): waiting longer between restarts (Health checks)
- [mke2fs(8)](https://man7.org/linux/man-pages/man8/mke2fs.8.html): the number of inodes is fixed at creation (Capacity)
