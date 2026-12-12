# PYITE user guide

This guide shows you how to use PYITE: the screens, the controls, and what each one does. It uses a
couple of labs as running examples, but it's about the platform, not the course; the labs themselves
are in the **☰ Labs** menu. To install PYITE, see [INSTALL.md](INSTALL.md). Something not working?
Jump to [Fixing common problems](#faq-and-fixing-common-problems).

The screenshots show a demo learner called *Fluffhead*, in the dark theme. Your screen may differ a
little: PYITE is a beta, and the UI still changes between releases.

**Contents**

1. [How PYITE works](#how-pyite-works)
2. [Opening PYITE](#opening-pyite)
3. [Finding your way around](#finding-your-way-around)
4. [Running a lab](#running-a-lab)
5. [The workbook](#the-workbook)
6. [Checks and tests](#checks-and-tests)
7. [The topology, terminals, flows and captures](#the-topology-terminals-flows-and-captures)
8. [The viewer: one packet, hop by hop](#the-viewer-one-packet-hop-by-hop)
9. [Experiments: levers and runs](#experiments-levers-and-runs)
10. [Working a troubleshooting ticket](#working-a-troubleshooting-ticket)
11. [Learners and progress](#learners-and-progress)
12. [Your own labs: the builder and lab packs](#your-own-labs-the-builder-and-lab-packs)
13. [The command line](#the-command-line)
14. [Sizes, memory and running several labs](#sizes-memory-and-running-several-labs)
15. [FAQ and fixing common problems](#faq-and-fixing-common-problems)
16. [Getting help and reporting problems](#getting-help-and-reporting-problems)

## How PYITE works

PYITE (**Protocols You Investigate Through Emulation**) teaches how network protocols really work by
letting you build, watch and break small networks of real router software on your own computer.

Think of a lab as a model railway for packets. A real network is too big and too busy to experiment
on; a lab is a few routers and hosts on your desk, wired the way the lesson needs, where you can
change anything and look at every packet.

### What runs where

Everything runs inside one Linux virtual machine (VM) that the installer creates on your computer:

- **The routers** are real network operating systems in containers: [FRRouting (FRR)](https://frrouting.org/),
  open-source routing software used in real networks, and [Nokia SR Linux](https://learn.srlinux.dev/),
  a commercial router operating system that is free to use for learning. **Hosts** (the "PCs" and
  servers in a lab) are small Linux containers.
- **containerlab** wires the containers together with virtual cables, as the lab's plan says.
- **The PYITE web UI** runs in the VM too, and you use it in your browser. It does the work for you:
  it starts and stops labs, opens terminals on the routers, captures packets and runs the checks.

Nothing in a lab touches your computer's own network, and you never need to turn off a security
feature to use PYITE.

### What a lab is made of

| Part | What it is |
|---|---|
| **Topology** | the routers, hosts and links, with their addresses |
| **Starting configs** | the "before" network: what each router knows when the lab starts |
| **Workbook** | what you read, paste, run and watch |
| **Checks** | tests that look at the running network and say whether each task is done |
| **Reference solution** | the "after" network, to apply when you're stuck or to look around |

The important idea: **checks grade the network, not what you typed.** A check asks a router whether
a neighbour came up, whether a route is in its table, or whether a ping gets through. Any working
answer passes, not only the one the workbook had in mind.

### Kinds of lesson

The **☰ Labs** menu marks each item with an icon:

| Icon | Kind | What you do |
|---|---|---|
| 📖 | **Reading lesson** | read a concept in plain English, step through its animated cards, and mark it as read. Nothing to start |
| 🔧 | **Hands-on lab** | start a network, follow the workbook, and pass the checks |
| 🚨 | **Troubleshooting lab** | start a broken network and fix it from tickets ([Working a troubleshooting ticket](#working-a-troubleshooting-ticket)) |
| 🏗 | **Big lab** | watch real traffic on a network of 70 to 80 routers in the viewer, and break things to see it reroute |

Many hands-on labs come as a **series**: short labs that share one running network, each starting
where the last one ended. Many labs also have an **FRR version**, the same lab built from FRR routers
only, which needs far less memory ([Mixed or FRR only](#mixed-or-frr-only)).

## Opening PYITE

Once PYITE is installed ([INSTALL.md](INSTALL.md)), open the UI in your browser:

| Your computer | Address |
|---|---|
| macOS, Linux | <http://localhost:8080> |
| Windows 11 | <http://pyite.mshome.net:8080> |

The UI loads a few libraries (the topology drawing, the terminal, the Markdown renderer) from public
content delivery networks, so your browser needs an Internet connection.

The UI starts whenever the VM does. After you restart your computer, start the VM again with
`limactl start pyite` (macOS, Linux) or `multipass start pyite` (Windows). To free its memory when
you're done for the day: `limactl stop pyite` or `multipass stop pyite`. Your progress and your own
labs are kept.

The first time, the UI asks **Who's learning?** Type your name and press **Start**. Profiles are
names only, with no password; they keep each learner's progress apart
([Learners and progress](#learners-and-progress)). You can skip it, but then nothing you finish is
remembered.

## Finding your way around

### The home page

The home page (click **PYITE** in the header, or **⌂ Home** in the Labs menu) is your dashboard:

- **Tiles** across the top:
  - **Course**: how much of the course you've done, counted in tasks passed. Each lab counts its
    tasks, and a reading lesson counts once you press **Mark as read** (opening it isn't enough).
    Tasks you passed with the reference solution applied (*assisted*) are counted too, and shown as
    the lighter part of the bar.
  - **Labs done**: labs and reading lessons finished, in the lab versions you're using.
  - **Lab time**: how long your labs ran after you started them, and how long you were *active*
    (a lab's page in front of you and in use).
  - **This week**: the same two times since Monday.
- **Continue**: the lab to carry on with (or *Up next*, or *Start here*), with the task you're on
  and an **Open ▶** button.
- **Modules**: one row per module, grouped by subject area, with a progress bar (assisted work
  lighter) and a **Next** (or **Start**) link to the next lab to do. Click a module's name to open
  the Labs menu at that module, with its labs listed. Hover over a row for its numbers: labs and
  tasks done, and lab time. A module you haven't started may offer **Check-in?**
  ([Check-ins](#check-ins-skip-what-you-know)).
- **Recent**: the labs you finished and the check-ins you took, with the day.

Without a learner chosen, the tiles show the course's size instead, and a **👤 Choose** button.

![The home dashboard: the Course, Labs done, Lab time and This week tiles, the Continue card, module rows with progress bars and Next links, and the Recent line](images/guide/home.png)

### The Labs menu

**☰ Labs** opens the course, module by module:

- **⌂ Home**, **+ New lab** (the [lab builder](#your-own-labs-the-builder-and-lab-packs)) and
  **⇪ Import labs** at the top.
- **Filter labs…** narrows the list as you type: try `arp`.
- Click a module or a series to fold or unfold it; the menu remembers what you folded.
- Each lab shows its kind icon (📖 🔧 🚨 🏗), your progress mark
  ([what the marks mean](#what-counts-as-done)), a dot if it's running, and a size badge (**M**,
  **L**) if it needs more than the smallest VM.

![The Labs menu: Home, New lab, Import labs, the filter box, and a module unfolded with kind icons, progress marks and a series](images/guide/labs-menu.png)

### The lab page

Click a lab and its page opens: a header with the lab's controls, and a workspace of panels. The
default **Learn** layout puts the **Workbook** on the left, the **Topology** top right, and one
tabbed work area below it with **Tests**, **Checks**, **Flows** and a terminal for the first routers.

![A lab page in the Learn layout: the workbook on the left, the topology top right, and the Tests, Checks, Flows and terminal tabs below](images/guide/lab-learn-layout.png)

The header, control by control:

| Control | What it does |
|---|---|
| **☰ Labs** | opens the Labs menu |
| **PYITE** | the home page |
| status pill | *stopped*, *deploying…*, *running*, *resetting…*, *stopping…*, or *series at lab N*; *(last action failed)* if the last start, reset or stop failed |
| size pill | shows when a lab needs more than size S; amber with ⚠ when it's bigger than your VM |
| **⛶ Open the viewer** | the lab in its own window, followed hop by hop ([The viewer](#the-viewer-one-packet-hop-by-hop)) |
| **Start** | builds the lab and boots its routers; reads **Move here** in a series running at another lab |
| **▶ Play lab** | a narrated, hands-off run through the lab |
| **Start solved** | starts the lab with the reference solution applied |
| **Apply solution** | applies the reference solution to the running lab |
| **Reset** | rebuilds the lab from its starting configs (asks first) |
| **Stop** | removes the lab's containers; shows *Stopping…*, then *Stopped ✓* |
| resource meter | the VM's CPU (top bar) and memory (bottom bar); click for details ([The resource meter](#the-resource-meter)) |
| **Layout ▾** | layout presets and your saved layouts |
| **Panels ▾** | opens any panel, a node's window, Help, the lab builder, or exports the lab |
| **?** | Help: this guide |
| **Aa** | theme, text size, live refresh and lab versions |
| **👤** | who's learning: switch, add, rename or delete a learner |

**Tooltips.** Rest the pointer on any button, icon or chip (or reach it with the **Tab** key) and a
short tooltip says what it does. Icon-only buttons such as **?**, **Aa**, ▭ and ⧉ all have one.

![The header of a running lab, with the tooltip for the Help button showing](images/guide/header.png)

### Help

**?** in the header (or **Panels ▾ ▸ Help — the user guide** on a lab page) opens this guide in its
own window, with a contents column on the left. Pressing **?** again brings the open Help window
forward rather than opening another. Links to the other PYITE guides (such as
[INSTALL.md](INSTALL.md)) open in the same window, with a way back. If nothing opens, allow pop-ups
for the PYITE page.

### Panels and layouts

The lab page is a workspace you can arrange:

- **Drag a tab** onto the edge of another panel to split it, or onto a tab bar to stack it there.
  Drag the line between panels to resize them.
- The two buttons at the right of each tab strip **float** the group over the layout (▭) or move it
  to **its own window** (⧉), handy on a second monitor. Close a popped-out window and its panels
  come back.
- **Layout ▾** has three presets: **Learn** (workbook, topology and one work area), **Troubleshoot**
  (topology and flows first, with checks and tests below) and **Focus** (topology and one terminal).
  **Save current layout as…** keeps your own arrangement for every lab; **Reset to default (Learn)**
  gets you out of a muddle.
- **Panels ▾** opens **Workbook**, **Topology**, **Flows**, **Tests**, **Checks**, **IPAM** (every
  prefix the lab plan allocates, merged with live addresses while it runs), **Help**, and a **node
  window** for each node.

PYITE remembers each lab's layout in your browser.

### Display settings

**Aa** sets:

| Setting | Choices |
|---|---|
| **Theme** | Auto (follows your system), Light, Dark |
| **Size** | S, M, L, XL: text, icons and terminals |
| **Live refresh** | 1, 2, 5 or 10 s: how often links, peering, flows and switches update. Slower is lighter on the VM |
| **Lab versions** | Mixed or FRR only (below) |

### Mixed or FRR only

Many labs pair one or two SR Linux routers with FRR, so you see two implementations of a protocol
agree (or, now and then, differ). SR Linux needs far more memory, though: PYITE's size planner
counts about 2.5 GB per SR Linux router and under 200 MB per FRR router. So almost every lab with
SR Linux also has an **FRR version**, marked with an **FRR version** tag next to its title.

**Aa ▸ Lab versions** chooses what the Labs menu lists:

- **Mixed:** the SR Linux labs, with FRR routers alongside.
- **FRR only:** each lab's FRR version replaces the SR Linux original. Labs that never used SR Linux
  show in both.

The choice is kept per learner, and an FRR version shares its progress with its original: finish one
and both count as done. If PYITE was installed without SR Linux
([INSTALL.md](INSTALL.md#frr-only-sizes-and-updates)), the UI is always FRR only and shows a 🔒.

A link to the version this setting doesn't list opens the one it does. In *Mixed*, a link to an FRR
version opens its SR Linux original, and a note at the top of the workbook says so, with a link to the
FRR version if you want that one instead (✕ hides the note). *FRR only* works the same way round.

## Running a lab

The examples in the next sections use **How a LAN delivers frames: Ethernet and ARP**
(`basics-ethernet-arp`, or `basics-ethernet-arp-frr` in FRR only): three PCs and a router on one
switch, where you watch a PC find its gateway's hardware address. Every hands-on lab works the same
way.

### Start, stop and reset

1. Open the lab and read the start of its workbook: the **Scenario** and **Concepts for this lab**.
   Reading doesn't need the network running.
2. Press **Start**. The status pill says *deploying…*, then *running*. Some labs take a minute or two
   before every router has booted and its protocols have settled, SR Linux routers especially.
   If other labs are running, PYITE first asks whether to stop them or keep them alongside
   ([Running several labs](#running-several-labs)).
3. Work through the workbook ([The workbook](#the-workbook)) and run the checks
   ([Checks and tests](#checks-and-tests)).
4. Press **Stop** when you're done, to remove the lab's containers and free their memory.

**Reset** rebuilds the lab from its starting configs, for a clean start: every change you made is
lost, and PYITE asks first.

### When you're stuck

- Read the failing check's **Hint** ([Checks](#checks)).
- **Apply solution** applies the reference solution to the running lab; **Start solved** starts the
  lab with it applied. Both show you the finished network. Either one marks the lab as *seen*, and
  checks count as *assisted* until you start the lab again from scratch
  ([What counts as done](#what-counts-as-done)).
- **▶ Play lab** plays the whole lab for you ([Play lab](#play-lab-a-narrated-demo)).

### Series

In a series, several short labs share one network:

- **Next lab ▶** (in the Checks footer and at the end of the workbook) moves the running network on
  to the next lab without building it again. On the way it applies the current lab's solution, so
  the next lab starts from the right place; if you hadn't finished, the lab you left is marked
  *seen*.
- If you open another lab of a series that's running elsewhere, the status pill says *series at lab
  N*, and **Start** becomes **Move here**: it brings the running network to the start of this lab.
- **Reset** in the middle of a series rebuilds the network and reapplies the earlier labs'
  solutions, so you're back at the start of the lab you're on.
- A series is stopped as a whole, from any of its labs.

## The workbook

The workbook is the lab's teacher, written for someone meeting the idea for the first time: plain
English first, every term explained when it first appears, and every claim backed by a source in its
**Reference** section.

### How a workbook is laid out

| Section | What it gives you |
|---|---|
| **Scenario** | the story, the starting state and the goal, with an addressing table |
| **Concepts for this lab** | the ideas the tasks use, taught before you need them |
| **Before you start** | labs worth doing first (optional) |
| **Part 1 … Part N** | one concept each |
| **Implementation notes** | where SR Linux, FRR and the standard differ, when they do |
| **Security lens** | in most series labs: what an attacker could do with what you built, how you'd notice, how you'd stop it |
| **Verify** | the command that runs the checks from the command line |
| **Further consideration** | open questions the lab doesn't answer |
| **Reference** | the RFC sections and vendor documents the lab relies on |

A lab with an attacker opens with a reminder that its attacks run inside your lab only.

### Inside a Part

Every Part follows the same rhythm, so you always know where you are:

1. **The idea:** why this part of the protocol exists, and how it works.
2. **See it:** commands to run and cards that animate it.
3. **Predict:** a question to answer in your head *before* you act. Being wrong first is how the idea
   sticks.
4. **Task:** what to do, as **Task 1.**, **Task 2.** and so on, numbered across the whole lab; the
   checks use the same numbers.
5. **What happened:** the explanation that ties what you saw back to the mechanism.
6. **Check your understanding:** a question on what the Part taught.

Some Parts end with a **Think about it** question, and **Going deeper** folds hold extra detail you
can skip (click to open).

In the ARP lab, Part 1 explains MAC addresses and the Ethernet header, has you capture `pc1` asking
for its gateway, asks you to predict what `pc1` must learn first, then sets Task 1: find the
router's MAC address in the capture and write it into a file on `pc1`.

### Command blocks and ⇥ paste

Commands sit in blocks with a small header that says which node they're for:

- **on pc1** means the block runs on `pc1`. Where the workbook didn't pin the node, the header is a
  drop-down with PYITE's best guess from the text around it; change it if the guess is wrong.
- **⇥ paste** opens that node's terminal and types the command into it. *You* press **Enter**, so
  you see each command before it runs. The lab has to be running.
- A shell block on a router goes to its Linux shell, and the header says *· Linux shell*; other
  blocks go to the router's own command line (`sr_cli` on SR Linux, `vtysh` on FRR).
- Expected output is tucked under its command, tagged *output*. Yours won't match to the byte
  (timers, counters and uptimes move), but the lines the workbook talks about should.

**Vendor tabs.** Many command blocks have tabs with the same step on other vendors' gear (IOS-XE,
IOS-XR, Junos, SR OS, EOS). The first tab, marked ▶, runs in this lab; the others say *ⓘ not run in
this lab* and link to that vendor's documentation.

**Web page buttons.** A lab that runs a web service on a node (a Grafana dashboard, say) turns its
link into a button that opens the page in a new browser tab, greyed while the lab is stopped.

![A command block on server with its paste button and the expected output under it, then a block on r3 with vendor tabs (FRR ▶, IOS-XE) above it](images/guide/workbook-commands.png)

### Show cards: watch it happen

A **show card** (its title starts with ▶) animates what the Part describes:

- **Simulated cards** (**▶ Simulate**) play a scripted animation on the lab's topology: dots for
  packets, with a short tag of each packet's key fields. The card says *simulated, not real
  packets*, and works whether or not the lab is running.
- **Step cards** play one captioned step at a time: a frame crosses a link (or is dropped, with the
  reason), ports change state, a table on the card changes. Use the step buttons (previous, next,
  back to step 1) or **▶ Play**.
- **Live cards** (**▶ Live**) watch a real link in your running lab and animate each matching packet
  as it's captured. A small table under the buttons shows the last packet's fields; hover over it to
  hold it still while you read.
- **Stage cards** draw their own small topology inside the card, so they work in reading lessons.
  **⛶ Open large** opens one in its own window, drawn big, with the steps beside it.
- **Sandbox cards**, in a few reading lessons, compute the answer as you change the input: an **SPF
  sandbox** (click a link to change its cost or fail it, then **Run SPF again**) and a **BGP
  best-path waterfall** (step rule by rule; **What if** changes a path's attribute; **⟲ Reset** puts
  the lesson's paths back).

**■ Stop** ends any card, and a speed control sets how fast animations play.

![A step card playing on the topology: an ARP request flooding out of the switch, the caption for this step, and the step buttons](images/guide/show-card-steps.png)

![A live show card watching r2's link in an OSPF lab: the count of matching packets, and the last Hello's fields in a table under the buttons](images/guide/show-card-live.png)

### Figures and diagrams

**Figures** draw packet headers and encapsulation stacks field by field, with bit positions.
**Diagrams** show topologies, state machines and message sequences, in the current theme.

### Check your understanding

At the end of most Parts a **Check your understanding** card asks a multiple-choice question. Click
a choice: it's marked right (✓) or not (✗) at once, with a sentence on why. Try as many as you like;
once you find the right one, every choice shows its explanation. There's no score and nothing is
recorded: these are for you.

![A Check your understanding card after answering: one choice marked wrong with its reason, the right one ticked, and every explanation open](images/guide/quiz.png)

### The glossary

Terms in the workbook with a dotted underline are in PYITE's glossary. Hover over one (or tab to
it) for a card: what the abbreviation stands for, a plain-English explanation, often an example and
related terms, and *Taught in* with a link to the lab that teaches it. There's no glossary page in
the UI; the whole list is `labctl/ui/glossary.yaml` in the PYITE folder.

![A glossary card under a term: its expansion, a plain explanation, an example and the lab that teaches it](images/guide/glossary.png)

### Reading lessons

A 📖 reading lesson has no network, so the lab buttons are hidden and the lesson fills the window.
It ends with its own *Check your understanding* questions to answer in your head, *Where you'll see
this*, and two buttons: **Mark as read** (**Not read yet** undoes it) and **Next: … ▶**.

### Check-ins: skip what you know

Some modules have a **check-in**: a short quiz that lets you skip a module you already know. On the
home page, a module you haven't started shows **Check-in?**.

Questions are drawn from a larger pool, so a retry isn't the same quiz. Pick an answer and press
**Answer** (or **Skip**): you're told at once whether you were right and why, and a wrong answer
links to the lab that teaches it. At the end:

- **Pass** (the button's tooltip says how many you need), and the module is marked **skipped** (⤼)
  with your score. Its labs stay open, and a list of labs *worth a look anyway* points at what you
  missed. **undo** on the home page takes the skip back.
- **Not quite**, and you get a *Brush up on* list. **Try again** draws a new set.

![A module check-in mid-way: a question answered wrongly, the reason, and a link to the lab that teaches it](images/guide/checkin.png)

### Play lab: a narrated demo

**▶ Play lab** walks through the whole lab on its own. It starts the lab if needed (*this takes a
minute or two*), then for each step reads the text aloud with your browser's built-in voice (with
captions), highlights the paragraph and the nodes in play, applies each task's solution and runs the
checks, and plays the show cards. The player bar has previous and next step, pause, a list of steps
to jump to, speed, mute (captions stay) and stop. It ends with **Reset and try it yourself**.

Troubleshooting labs aren't played: it would give the tickets away.

## Checks and tests

### Checks

The **Checks** panel lists the lab's checks before you run them, each named after its task. Press
**Run checks**:

- **PASS** in green: done.
- **FAIL** in red: not yet. Under it, what the check saw, often a **Hint** that says where to look,
  and a fold with the command the check ran and its output. Comparing that output with what you
  expected is the quickest way to see what's missing.

A lab's first check is often a *Baseline* that only says the lab has finished starting; if it
fails, wait a minute and run the checks again.

A **task** counts as done once all of its checks have passed, and stays done even if the network
changes later. The footer shows *Progress: 2/4 tasks*, then **✓ Done**. It also has **Mark lab as
done** (for a lab you did your own way, or one with no automated checks; **Not done yet** undoes it)
and, in a series, **Next lab ▶**.

In the security labs, a check marked *⚠ re-runs the attack* runs the attack again first, then looks:
it passes when your defence holds.

![The Checks panel after a run: the baseline and Tasks 1 to 3 passing, Task 4's two checks failing with their hints and one check's command output, and the progress footer](images/guide/checks-panel.png)

### Tests: one-click traffic

The **Tests** panel sends traffic for you:

- **Lab scenarios:** the lab's own tests, with a **Run** button each. In the security labs some are
  attacks, marked ⚠ with **Run attack**; they run inside this lab only.
- **Your own:** pick a source node, type a destination, and press a quick test (**Ping**,
  **Traceroute**, **Steady ping 60s**, **Web**, **Port probe**, **iperf 5M**, **Client mix 60s**), or
  type any command to run on the source node.

Tests run in the VM, so they keep going if you close the panel or start another. The **Runs** list
at the top shows each one (● running, ✓ done, ■ stopped) with its output; **■ Stop**, **■ Stop all**
and **Clear finished** manage them. Flows light up on the topology while tests run, and a finished
traceroute highlights its path.

![The Tests panel: the Runs list with a traceroute's output, the lab's scenarios, and the Your own form](images/guide/tests-panel.png)

## The topology, terminals, flows and captures

### The topology

The **Topology** panel draws the lab's routers (SR Linux and FRR in their own colours), hosts (round)
and links. While the lab runs it comes alive: a link that's down turns red and dashed, traffic
animates along the links, switches show their spanning-tree port states as dots (with a crown on
the root bridge), and a traceroute from **Tests** highlights its path.

- **Hover** over a node or link for a note on what you're looking at.
- **Click a node** for its node window.
- **Right-click a link** for **Capture on this link**, and **Take link down (pull the cable)** or
  **Bring link up (reconnect)**. Pulling the cable is how you see what a protocol does when a link
  fails.
- **Right-click a node** for its node window, its CLI, its Linux shell, the flows through it, any web
  pages it serves, and a capture on any of its interfaces.

### Layers: choose what the topology shows

**Layers ▾** on the topology picks what's drawn, remembered in your browser:

| Group | Choices |
|---|---|
| **Links show** (one at a time) | **Traffic flows**, **Link load** (width and dash speed follow the packet rate), **VLANs** (a trunk is striped with the VLANs it carries), or **Nothing**. **Control-plane flows too** adds routing-protocol, LLDP and ARP/ND traffic |
| **Peering (live)** | **OSPF**, **OSPFv3**, **BGP**, **IS-IS**, **LDP**, **MSDP**, **PIM**, **BFD**, **LACP** |
| **Redundancy and timing (live)** | **VRRP**, **PTP**, **NTP** |
| **Labels** | **Interface names**, **Legend** |

**Peering chips** sit on each router's own end of a link and show *that router's* view of its
neighbour: an OSPF state and DR/BDR role, a BGP session state, an IS-IS level. Because each end shows
its own view, a link whose two ends disagree stands out, and that's often where a problem is. The
**Legend** explains every colour, dot and line the lab can show; **✕** folds it away.

![The topology with live OSPF peering chips on every link and the Layers menu open](images/guide/topology-layers.png)

### Node windows and terminals

A node window has tabs:

- **>_ CLI**: the router's own command line (`sr_cli` on SR Linux, `vtysh` on FRR); on a host,
  **>_ Terminal**, a Linux shell.
- **$ Shell**: the Linux shell inside a router's container.
- **Flows**: the traffic this node sends, receives or forwards.
- **Switch**, on a host that acts as a switch: its spanning-tree state, VLANs and MAC table.
- One tab per **view** the lab defines: a ready-made command whose output appears in the window.

Under the views, a command box: type a command and press **Run** (tick **shell** for a Linux
command), or press **Run** on the empty box to try the grey example. Terminals stay connected while
you switch tabs, and reconnect after a **Reset**.

![A node window: the CLI tab with a command's output, and the view tabs beside it](images/guide/node-window.png)

### Flows: the traffic, decoded

The **Flows** panel shows what crossed the network:

- **● Live** lists the flows crossing the lab now; click one to light its path on the topology, and
  **← all flows** to go back. Nothing listed? Run something from **Tests**.
- **◷ History** replays what was recorded. The VM keeps every link's control-plane packets (hellos,
  ARP, DHCP, routing updates) for the last 5 minutes, from the moment the lab starts. Data packets
  such as pings are kept only while **⏺ Record data 2 min** is on.

History shows a timeline (drag across it to zoom) over a list you can filter by protocol, link, and
control or data plane; **group exchanges** folds a burst of one protocol into one row. Click an event
to send that packet across the topology and open its **Packet decode**; **▶ Replay** plays them in
order, at 0.5× to 4×. **⤓ pcap** downloads everything recorded, for Wireshark.

![Flows in History mode: the timeline, the filtered event list, and one packet decoded](images/guide/flows-history.png)

### Captures and Wireshark

Right-click a link and choose **Capture on this link** (or, on a node, **Capture on** one of its
interfaces). The capture panel has:

- **on**: which end of the link to capture from;
- a decode level: **Decode protocol**, **Summary only** or **Every layer**;
- a filter box (a BPF filter such as `tcp port 179`) and presets: **BGP**, **BFD**, **IS-IS**,
  **OSPF**, **LLDP**, **MPLS**, **SRv6**, **VXLAN**, **RPKI-RTR**, **BMP**, **ICMP**, **Everything**;
- **● Capture** and **■ Stop**: packets stream in, and a click expands one;
- **⇩ .pcap**: captures for the number of seconds beside it and downloads the file for
  [Wireshark](https://www.wireshark.org/);
- **Wireshark ↗**: opens a live capture of the link in Wireshark on your own computer, through
  [Edgeshark](https://edgeshark.siemens.io/), which runs in the VM. Wireshark needs Edgeshark's
  capture plugin (see the Edgeshark site). If the link does nothing, use **⇩ .pcap**.

In the ARP lab, a capture on `pc1`'s link with the filter `arp` shows the request going out and the
reply coming back: Task 1's answer is in that reply.

![A capture panel on pc1's link with the filter arp: requests and replies listed, one request expanded](images/guide/capture-panel.png)

## The viewer: one packet, hop by hop

**⛶ Open the viewer** opens the lab in its own window. It follows **one flow at a time, hop by
hop**, and shows what each router did to it. **Lab page ↗** goes back to the workbook, terminals and
checks.

**The sidebar:**

- **Start-up:** a checklist while the network converges (*Deploying*, then *Converging*). The flows
  open when every node is up. The pill in the header shows the checklist again later.
- **Flows:** pick a flow. Most labs offer **Seen right now (capture)** in the flow list (in a lab with
  no flows of its own, press **⟳ Look at the links** first): the flows the lab's capture
  sees at this moment, with their packet rates; **⟳** looks again. So send some traffic first (from
  **Tests**, or a ping in a terminal), then pick it. Such a flow is marked *generated*: its hops,
  headers and lookups are real, and each hop gets a plain note of what happened. Big labs come with
  flows of their own, each with a story and notes on what to watch for.
- **History:** the recorded traffic, replayed on the viewer's map.

**The map:** drag to pan, scroll to zoom, **Fit** to fit it (or the flow's path) to the window. Big
labs draw groups of routers as boxes you open and close (**Open all**, **Close all**). **Real path**
shows the links where the capture saw this flow's packets, and **Layers ▾** has the topology's
overlays.

**The controls:** **⏮** first hop, **◀** previous hop, **● Live**, **▶|** next hop, and a speed.
**● Live** captures the flow's real packets on every link, runs the lookups on every router, then
walks the packet through the hops; click it again to pause. Keys: **←** and **→** step, **Home**
goes back to the start, **L** goes live.

**At each hop**, three panels under the map:

1. **The packet**, as it arrived and as it left, header by header, outer first. What the router
   removed slides out in red; what it added drops in green.
2. **The lookups** this router made, in tabs by layer (L2, L3, MPLS, VXLAN and so on), run live on
   the router and narrowed to this packet's route, label or VNI.
3. **What happened here**, step by step, in the headers' own terms: source and destination address,
   source and destination port, ingress and egress interface.

![The viewer at one hop: the map with the flow's path lit, and under it the packet as it arrived and left, the lookup, and what happened here](img/ui-viewer.png)

### Breaking things in the viewer

Click a link on the viewer's map for **✂ Pull this cable**, or a router for **⏻ Power off** (all its
cables go dark, so its neighbours notice at once) or **❄ Hang** (frozen with its cables still up, so
its neighbours notice only when their protocol timers run out). With a flow picked, PYITE probes it
100 times a second from the flow's source and puts a card on the map: the downtime, the probes lost,
the hop that rerouted and the routes that changed there, with the old path drawn as a ghost and the
new one live. Faults stay until you **Restore** them (or **Restore all**) from the bar at the top of
the map. In 🏗 big labs, some flows have **Try a fault** buttons for the failure worth watching.

![The viewer after pulling a cable: the old path as a ghost, the new path live, and the fault card with the downtime, the probes lost and the hop that rerouted](images/guide/viewer-fault.png)

## Experiments: levers and runs

Some labs let you run an experiment: change one setting, run, and compare with the last run. In
those labs the viewer has two tabs at the top, **Experiments** and **Packet walk** (the hop-by-hop
view above), and the workbook tells you when to use them, often in an *Explore* part after you've
built the design yourself. **Sidebar ›** shows the Start-up, Flows and History tabs beside the
experiments.

The example here is **Fast failure detection with BFD** (`ospf-convergence-bfd`): four routers run
OSPF, a host pings another across them, and you see how long traffic is lost when a link fails, with
and without BFD.

### Levers

At the top of **Experiments**, the **lever strip** holds the lab's levers: sliders for numbers (a
timer, a rate, a delay) and drop-downs for choices (BFD on or off, what kind of failure). Hover over
a lever for what it does; a changed lever is highlighted until it's applied.

- **Apply** sets the values on the routers now, without a run.
- **Reset** puts back the lab's own settings.
- **▶ Run** applies the levers, runs the experiment and measures it. A bar shows its progress; some
  runs first wait for the network to settle (the strip says how long at most).
- **Commands run** (a fold under the strip) lists every command the levers typed. Where the levers
  rebuild part of the lab's configuration, PYITE says so the first time and asks before going ahead.

The levers need the lab running.

### Reading a run

In the BFD lab, the **Failure** lever chooses what breaks: a link that goes silent (its carrier
stays up, so only the protocol's own timers can notice), a pulled cable, or a frozen router. A run
has `h1` ping `h2` 100 times a second, puts the failure in, and follows the protocol until traffic
is back. The result:

- **Four tiles:** **Downtime** (the longest stretch with no answers to the probe), **Detected in**
  (from the fault to the first router declaring its neighbour down), **Flooded to all** (from the
  first copy of the new LSA to the last router receiving it), and **Probes lost** (each one about
  10 ms of lost traffic). Hover over a tile for how it's measured.
- **A verdict** in plain words, with **Why** to explain it.
- **An event strip:** one lane for the probe and one per router, from the fault to traffic back:
  BFD down, adjacency down, SPF, route changed, traffic back. Hover over a mark for its time and
  source; **▶ Replay** walks through the events in order.

Labs about other things show their own results: a QoS run, for example, gives one row per traffic
class (data delivered, queue delay, drops, ECN marks) and a chart of queue delay over time.

![A convergence run in the OSPF BFD lab: the four tiles, the verdict, and the event strip from the fault to traffic back, with the pinned run in grey](images/guide/runs-convergence.png)

### Pin a run and compare

**Pin this run** keeps a run to compare the next ones with. Change a lever and run again: the pinned
run is drawn grey under the new one, every value says *pinned: …*, and the verdict says which levers
changed and what that did. **Clear pin** lets it go; the drop-down above lists the runs kept for
this lab, newest last.

In the BFD lab: run once with BFD off and pin it, turn BFD on, run again, and compare how long
detection and downtime took. That loop (predict, change one thing, run, compare) is what the
experiments are for.

### Ladders

Some labs draw messages as a **ladder** in the Experiments tab: one lane per node taking part, each
node's state beside its lane, and every message between them, from the last 5 minutes. Pick an
exchange (or, in the TCP labs, a connection), click a message for its fields and *what this message
does*, and **Full decode** for every field as Wireshark decodes it. Make the protocol do something (flush an
ARP cache, reset a BGP session) and the new exchange appears.

The TCP labs add **Results** for the same connection: data delivered, round trip, jitter and
segments sent again, with charts over time, and badges counting retransmissions and duplicate
acknowledgments.

![The TCP ladder: every segment between client and server, with the SYN's fields and what it does on the right](img/ui-tcp-ladder.png)

## Working a troubleshooting ticket

A 🚨 troubleshooting lab starts **broken**, and your job is that of a network engineer on call: find
out what's wrong from the evidence, fix it, and prove it's fixed.

### Tickets

Instead of tasks that say what to configure, you get **tickets**, written the way a user or a
colleague would report a problem: what fails, where, and what still works. A ticket never says what
the fault is. Each ticket is a task, with checks that pass once that part of the network works
again.

Nothing in the lab gives the fault away: not the workbook, a hint, a check's name, or a lesson.
That's why troubleshooting labs have no quizzes, no **Play lab**, no levers, runs or ladders, and no
**Edit in lab builder** (the lab's files show how it was built, faults included).

### What helps

- **Concepts for this lab** teaches how to troubleshoot that protocol: the method, not the faults.
  Many labs add a **Diagnostic method** section with a triage flowchart or a checklist of where to
  look first.
- A failing check's **Hint** points at *where* to look, never at the answer.
- The **Troubleshoot** layout (Layout ▾) puts the topology and flows first, with checks and tests
  below.

### The workflow

1. **Read the ticket** and **reproduce the symptom**: a ping or traceroute from **Tests**, or from a
   terminal. Note what works as well as what doesn't.
2. **Look at the map:** turn on the **Layers** for the protocols involved. A peering chip that differs
   at the two ends of a link is a strong clue.
3. **Gather evidence:** the routers' own commands in their node windows, **Flows ▸ History**, and
   **captures** on the links along the path.
4. **Form a hypothesis and test it.** Fix the cause, not the symptom, and change one thing at a time.
5. **Run Checks.** The ticket's checks should pass; make sure the others still do, since a fix can
   break something else.

In this release each troubleshooting lab has a fixed set of faults, the same every run, and no
timer. **Apply solution** and **Start solved** work here too, if you want to see the fixed network.

![A troubleshooting lab in the Troubleshoot layout: a ticket in the workbook, the topology with peering chips, and a failing check with its hint](images/guide/troubleshooting.png)

## Learners and progress

### Profiles

**👤** (top right) shows who's learning. Its menu switches learner, **+ Add learner**, **Rename** or
**Delete** the current one (deleting removes all of their progress and can't be undone). Profiles
are names only, with no passwords: they keep two people's progress apart on one computer, not secret
from each other. They're stored in the VM (`.run/progress/` in the PYITE folder), so they're the same
in any browser.

![The Who's learning menu: two learners with a tick by the current one, Add learner, Rename and Delete](images/guide/profile-menu.png)

### What counts as done

The Labs menu marks each lab:

| Mark | Meaning |
|---|---|
| ✓ | **done**: every task's checks have passed, or you pressed **Mark lab as done** (*marked done*) |
| ◐ | **in progress**: some tasks done, e.g. *2/4 tasks* |
| ◌ | **seen**: you used **Start solved**, **Apply solution** or **Next lab ▶** before finishing |
| ⤼ | **skipped**: you passed the module's check-in |
| ○ | not started |

- A **task** is done once all of its checks have passed, and stays done, so a check that reads
  something that changes on its own (an entry that ages out of a table) doesn't undo your progress.
- While the reference solution is applied, the Checks footer says checks don't count as your own
  work. On the home page such work counts as **assisted**: included in your course percentage, and
  drawn as the lighter part of the bars. Start the lab again to do it yourself.
- A reading lesson is done when you press **Mark as read**.
- **Lab time** counts how long your labs ran, and how long you were active on a lab's page (it stops
  counting after a few minutes without input). Both are kept per learner.

## Your own labs: the builder and lab packs

- **+ New lab** (in **☰ Labs**) opens the **lab builder**: draw routers and links on a canvas, or edit
  the `lab.yaml` beside it; both stay in sync. A starter fills in addresses and configs (Blank,
  Addressed, IS-IS underlay, or eBGP per node). **Save & Start** saves the lab in your own pack
  (`packs/my/`) and opens it like any other.
- **Panels ▾ ▸ Edit in lab builder** opens the current lab in the builder (not offered in
  troubleshooting labs).
- **Panels ▾ ▸ Export this lab** (or **Export this series**) downloads it as one `.pyite.tgz` file.
- **☰ Labs ▸ Import labs** adds a shared file, or its web address. **Review ▶** shows the labs, any
  problems `labctl validate` finds, and any settings that reach outside the lab's own containers,
  before anything is installed. The same window lists your **Installed packs**, to export or remove.

A lab runs its own scripts on its nodes, so import labs only from people you trust. More in
[packs/README.md](../packs/README.md); to write labs, see
[CONTRIBUTING.md](../CONTRIBUTING.md#writing-a-lab).

## The command line

Everything in the UI also works from `labctl`, inside the VM. Open a shell there with
`limactl shell pyite` (macOS, Linux) or `multipass shell pyite` (Windows); commands that change a lab
ask for `sudo` themselves. You don't need it to learn, but it's handy for scripting and quick checks.

| Command | What it does |
|---|---|
| `labctl list [module]` | list labs, with level, duration and title |
| `labctl show <lab>` | print a lab's workbook |
| `labctl status` | show running labs (and which lab a series is at) |
| `labctl start <lab>` | deploy a lab. `--solved` applies the solution too; `--at N` starts a series at lab N; `--exclusive` stops every other lab first; `--json` prints one JSON line for scripts. It ends by naming the containers (`containers: nf-…-{r1,r2}`), as `labctl status` does |
| `labctl next [series]` | move a running series on to its next lab, without a redeploy |
| `labctl stop <lab>` | destroy a lab (`labctl stop --all` for every one) |
| `labctl reset <lab>` | redeploy a lab from its starting configs |
| `labctl check <lab>` | run the lab's checks (`--wait N` retries failures for N seconds, `-v` for detail) |
| `labctl solve <lab>` | apply the reference solution (`--task N` for one task's step) |
| `labctl connect <lab> <node>` | open a node's CLI (`--shell` for its Linux shell) |
| `labctl exec <lab> <node> <cmd>` | run one command on a node (`--shell` runs it in the node's Linux shell; `--file <path>` or `--stdin` types a multi-line block into one CLI session; `--lines` types each argument as one line of a block; `--timeout N` for long commands, default 60 s) |
| `labctl link <lab> <node:if> down` | pull a cable (`up` puts it back) |
| `labctl capture <lab> <node> <if> [filter]` | tcpdump an interface (`-w file.pcap` to save, `-c N` to stop after N packets) |
| `labctl flows list <lab>` | the flows the capture sees in a running lab |
| `labctl export` · `import` · `packs` | share labs as one file, add shared ones, list or remove packs |
| `labctl ui` | run the web UI (it already runs as a service in the VM) |
| `labctl --version` | print the release |

For lab authors there are also `validate`, `render`, `new`, `prompt` and `traffic`. `labctl --help`
lists everything, and `labctl <command> --help` the options. Every workbook's **Verify** section has
the `labctl check` line for that lab.

## Sizes, memory and running several labs

### VM sizes and lab sizes

The VM comes in sizes, chosen when you install ([INSTALL.md](INSTALL.md#requirements),
[MACHINE_SIZES.md](MACHINE_SIZES.md)):

| Size | VM memory | VM CPUs |
|---|---|---|
| S | 8 GB | 4 |
| M | 16 GB | 8 |
| L | 24 GB | 12 |
| XL | 48 GB | 24 |
| XXL | 64 GB | 32 |

Each lab has a size too, worked out from its nodes. The UI shows it only when it's above S: a badge
in the Labs menu and a **size** pill in the header, amber with ⚠ when the lab is bigger than your
VM. Starting such a lab asks first (**Bigger than this VM**): it may still run, but nothing else will
fit beside it, and **Start anyway** always tries. For more room, run the installer again with a
bigger size, for example `./vm/up.sh --size L`; your labs and progress are kept. With little memory,
**FRR only** makes almost every lab fit size S.

### The resource meter

The meter in the header shows the VM's **CPU** (30-second average, top bar) and **memory** (bottom
bar), each amber from 75% and red from 90%; the outline takes the worst of them, and of the disk
once that reaches 75%. Click it for memory, CPU and disk in numbers, each running lab with its
memory, CPU and a **Stop** button (click a lab to list its nodes), and what PYITE itself uses.

![The resource meter opened: memory, CPU and disk bars, running labs with their memory and a Stop button each, and PYITE itself](images/guide/resource-meter.png)

### Running several labs

Labs can run side by side. When you press **Start** while other labs are running, PYITE asks:

- **Stop it and start** (or **Stop them and start**): the default.
- **Keep running**: start this lab alongside. The dialog says how much memory this lab needs and how
  much is free, and warns you when keeping the others probably won't leave enough.
- **Cancel**.

If nothing else runs but the lab still won't fit, it says **Not enough memory**, with **Start
anyway**. From the command line, `labctl start` keeps other labs running. When memory is short it names the
labs it would stop (largest first) and asks: stop them and start, start anyway alongside them (it
may be slow or fail), or cancel. It never stops a lab without that answer. In a script, pass
`--stop-others` or `--keep-others`; without either, and without a terminal to ask on, it doesn't start.

## FAQ and fixing common problems

**The UI doesn't load.**
The VM is probably stopped, for example after a restart. Run `limactl start pyite` (macOS, Linux) or
`multipass start pyite` (Windows) and try again. On Windows the address is
<http://pyite.mshome.net:8080>.

**The page loads but the topology or terminals are missing.**
The UI loads its libraries from public CDNs: check your Internet connection and reload.

**Start failed.**
An alert shows the end of the deploy log, and the status pill says *(last action failed)*. The usual
cause is memory: open the resource meter, stop what you don't need, and try again. If it fails the
same way twice, report it with the log.

**The checks fail right after the lab starts.**
Routers take a while to boot and converge, SR Linux especially. Wait a minute and run them again
(`labctl check <lab> --wait 60` retries for you).

**A check fails, but I'm sure I did it right.**
Open the check's fold for the command it ran and what it got back. Checks grade the network's state,
so a change that hasn't taken effect (an uncommitted SR Linux candidate, a typo in an interface name)
still fails. If a working solution really fails a check, please report it.

**⇥ paste says "Start the lab first."**
Command blocks paste into a running lab. Press **Start** and wait for *running*.

**A lab I used to see is gone from the list.**
Check **Aa ▸ Lab versions**: in *FRR only*, FRR versions replace their SR Linux originals.

**My panels are in a muddle.**
**Layout ▾ ▸ Reset to default (Learn)**.

**Help or a panel won't open in its own window.**
Your browser blocked the pop-up: allow pop-ups for the PYITE page.

**Wireshark ↗ does nothing.**
It needs Wireshark with Edgeshark's capture plugin on your computer. Use **⇩ .pcap** instead.

**The Flows panel or the viewer shows no flows.**
Something has to send traffic: run a test from **Tests** (a steady ping is good), then look again.
Pings appear in **◷ History** only while **⏺ Record data 2 min** is on.

**Traffic seems capped.**
SR Linux runs under Nokia's terms without a licence file, which limits its data path to 1000 packets
per second ([THIRD_PARTY.md](THIRD_PARTY.md)). The labs use small traffic, so this rarely shows.

**Play lab is greyed out.**
It's off in troubleshooting labs, and while a lab is starting or stopping.

**A convergence run's downtime looks a little short.**
A known limit in this release: the measured downtime can read a little short, and a run's probe can
stop early when it gets an ICMP error back.

**The numbers on a viewer chart are cut off at the left.**
A known issue: the y-axis labels can be clipped.

**I want to start over.**
For one lab, **Reset**. For your progress, **👤 ▸ Delete** your learner and add yourself again (this
can't be undone).

**How do I update PYITE?**
On macOS and Linux, `git pull` in the PYITE folder, then `./vm/up.sh` again; on Windows, run
`up.ps1` again ([INSTALL.md](INSTALL.md#frr-only-sizes-and-updates)).

**Can I use it from another computer?**
Yes, through an SSH tunnel: the UI has no login and never listens on your network
([INSTALL.md](INSTALL.md#use-it-from-another-computer)).

**Can several people share one PYITE?**
Profiles keep progress apart, but there's no sign-in and no per-person lab: anyone using the UI can
stop or change any lab. It's meant for one person on their own computer ([SECURITY.md](SECURITY.md)).

## Getting help and reporting problems

PYITE is a beta, and your reports make it better.

- **Problems and ideas:** open a [GitHub issue](https://github.com/Meetostikku/pyite/issues) with
  the lab id (shown in the Labs menu and on the lab page, e.g. `basics-ethernet-arp`), your version
  (`git log -1 --format=%h` in your PYITE folder), what you did, what you expected and what happened.
  Paste terminal output as text; use screenshots for the UI.
- **Reviewing labs:** use the **H1 finding** issue form, one issue per problem;
  [H1_REVIEW.md](H1_REVIEW.md) explains how.
- **Troubleshooting labs:** if something gives a fault away, say *where* it leaks, not what the
  fault is, so nobody else is spoiled.
- **Security problems** in the platform: report them privately, as
  [CONTRIBUTING.md](../CONTRIBUTING.md#security-problems) describes.

More: [INSTALL.md](INSTALL.md) (every system, sizes, updates, remote use) and
[RELEASE_NOTES_0.1.0.md](RELEASE_NOTES_0.1.0.md) (what's in this release and what comes next).
