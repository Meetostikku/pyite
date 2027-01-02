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
10. [Routing: the SPF tree and BGP best path](#routing-the-spf-tree-and-bgp-best-path)
11. [Working a troubleshooting ticket](#working-a-troubleshooting-ticket)
12. [Learners and progress](#learners-and-progress)
13. [Your own labs: the builder and lab packs](#your-own-labs-the-builder-and-lab-packs)
14. [The command line](#the-command-line)
15. [Sizes, memory and running several labs](#sizes-memory-and-running-several-labs)
16. [Working in VS Code](#working-in-vs-code)
17. [FAQ and fixing common problems](#faq-and-fixing-common-problems)
18. [Getting help and reporting problems](#getting-help-and-reporting-problems)

## How PYITE works

PYITE (**Protocols You Investigate Through Emulation**) teaches how networks and the systems on them
really work by letting you build, watch and break small networks of real router, server and phone
software on your own computer. The course has eleven subjects: **Networking**,
**Cybersecurity**, **Linux**, **Automation**, **Observability**, **Kubernetes and container networking**,
**Telephony**, **Identity**, **Cloud networking**, **SD-WAN and SASE** and **IT operations**.

Think of a lab as a model railway for packets. A real network is too big and too busy to experiment
on; a lab is a few routers and hosts on your desk, wired the way the lesson needs, where you can
change anything and look at every packet.

### What runs where

Everything runs inside one Linux virtual machine (VM) that the installer creates on your computer:

- **The routers** are real network operating systems in containers: [FRRouting (FRR)](https://frrouting.org/),
  open-source routing software used in real networks, and [Nokia SR Linux](https://learn.srlinux.dev/),
  a commercial router operating system that is free to use for learning. **Hosts** (the "PCs" and
  servers in a lab) are small Linux containers. The Linux and security labs run full servers
  (Debian or AlmaLinux, with systemd as process 1), and the telephony labs run PBXs, SIP proxies and
  scripted phones (Asterisk, Kamailio, SIPp, pjsua). Other subjects add Kubernetes (k3s) nodes,
  directory and sign-on servers (OpenLDAP, Samba, Keycloak), monitoring and tracing tools, NetBox and
  Gitea, and, in a few labs, a full Linux virtual machine inside the lab.
- **containerlab** wires the containers together with virtual cables, as the lab's plan says.
- **The PYITE web UI** runs in the VM too, and you use it in your browser. It does the work for you:
  it starts and stops labs, opens terminals on the routers, captures packets and runs the checks.

Nothing in a lab touches your computer's own network, and you never need to turn off a security
feature to use PYITE.

### Two ways to run a lab

- **The PYITE web UI**, in your browser: most of this guide. Start here.
- **VS Code**, with **PYITE's own extension**: the Labs list, the full workbook (figures, show cards,
  quizzes, live cards and a Checks panel) in a window of its own, the live topology, a terminal on any
  node, live captures, tests and the server's resources, all talking to the same PYITE server as the web
  UI. [Working in VS Code](#working-in-vs-code) shows each task both ways. The **containerlab extension**
  works alongside it: each lab's topology is a plain containerlab file (`<lab>.clab.yml` in the lab's
  folder), so that extension can deploy, draw, capture and impair it ([VSCODE.md](VSCODE.md)).

Both run the same lab in the same VM: start it in one, and the other shows it running.

### What a lab is made of

| Part | What it is |
|---|---|
| **Topology** | the routers, hosts and links, with their addresses: a containerlab file, `<lab>.clab.yml` |
| **Starting configs** | the "before" network: what each router knows when the lab starts |
| **Workbook** | what you read, paste, run and watch |
| **Checks** | tests that look at the running network and say whether each task is done |
| **Reference solution** | the "after" network, to apply when you're stuck or to look around |

The important idea: **checks grade the network, not what you typed.** A check asks a router whether
a neighbor came up, whether a route is in its table, or whether a ping gets through. Any working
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

The installer ([INSTALL.md](INSTALL.md)) asks four questions before it starts: the **machine size**
(how much memory and CPU the VM gets), the **lab versions** (*Mixed*, with Nokia SR Linux routers, or
*FRR only*; [Mixed or FRR only](#mixed-or-frr-only)) and whether to install the **PYITE extension for
VS Code** ([Working in VS Code](#working-in-vs-code)), and the **areas** whose lab images to install. A lab whose
images were left out shows *not installed* in the Labs menu; its workbook opens with the command that adds them.
Enter takes each default; run the installer again
any time to change an answer.

Once PYITE is installed, open the UI in your browser:

| Your computer | Address |
|---|---|
| macOS, Linux | <http://localhost:8080> |
| Windows 11 | <http://localhost:8080> (or <http://pyite.mshome.net:8080>) |

PYITE needs no Internet connection once it is installed: the UI's libraries (the topology drawing,
the terminal, the Markdown renderer) come from PYITE itself, so the labs work on a plane or a closed
training network. The one exception is the [lesson videos](#lesson-videos), which stream from
videos.pyite.network unless you download them first.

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
- **Modules**: one row per module, grouped by subject. Click a subject to fold or unfold its modules, or use **open all** / **close all**; its
  heading shows its module count and labs done. Your choice is kept; until you choose, only the subject
  of the lab to continue is open. Each module row has a progress bar (assisted work
  lighter) and a **Next** (or **Start**) link to the next lab to do. Click a module's name to open
  the Labs menu at that module, with its labs listed. Hover over a row for its numbers: labs and
  tasks done, and lab time. A module you haven't started may offer **Check-in?**
  ([Check-ins](#check-ins-skip-what-you-know)). A row also shows what the module builds on (other
  modules, maybe in another subject): **⚑ N to do** or **✓ ready** for you. It's a guide: you can start
  any module.
- **Recent**: the labs you finished and the check-ins you took, with the day.

Without a learner chosen, the tiles show the course's size instead, and a **👤 Choose** button.

![The home dashboard: the Course, Labs done, Lab time and This week tiles, the Continue card, module rows with progress bars and Next links, and the Recent line](images/guide/home.png)

### The Labs menu

**☰ Labs** opens the course, module by module:

- **⌂ Home**, **+ New lab** (the [lab builder](#your-own-labs-the-builder-and-lab-packs)),
  **⇪ Import labs** and **▶ Videos** ([lesson videos](#lesson-videos)) at the top.
- **Filter labs…** narrows the list as you type: try `arp`. It matches lab titles; **🔍 N more in
  workbooks** under the list (or Enter in the box) opens [search](#search) with the same words.
- Click a subject, module or series to fold or unfold it; the menu remembers what you folded. Only the
  open lab's subject starts unfolded.
- Each lab shows its kind icon (📖 🔧 🚨 🏗), your progress mark
  ([what the marks mean](#what-counts-as-done)), a dot if it's running, and a size badge (**M**,
  **L**) if it needs more than the smallest VM. A lab whose images weren't installed is greyed as
  *not installed*.
- A module whose labs build on each other numbers them and says **Do these in order**; others say
  **Any order**.

![The Labs menu: Home, New lab, Import labs, the filter box, and a module unfolded with kind icons, progress marks and a series](images/guide/labs-menu.png)

### Search

**🔍** in the top bar, or **Ctrl+K** (**⌘K** on a Mac), searches every workbook, the glossary and the
labs' summaries, with no Internet needed. Each workbook hit is one Part: the lesson, the Part's heading
and a line of its text with your words in bold. Glossary terms and labs get their own groups.

- Type a few words: every word must appear (the last one can be the start of a word, and a longer word
  may have one letter wrong). If no Part has them all, PYITE shows Parts that have some.
- **↑ ↓** move through the hits, **Enter** opens one, **Esc** closes the window.
- Opening a hit opens the lesson at that Part and briefly marks your words there. A glossary term opens
  the lab that teaches it.
- Code blocks, show cards and quizzes aren't searched, but inline commands in the text are, so
  `show ip ospf neighbor` finds the Parts that talk about it.

PYITE builds the search index when the UI starts (a few seconds), and again after a workbook changes.
The first search loads it; it is let go after a few minutes without searching, to save memory.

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
counts about 2.5 GB per SR Linux router and under 200 MB per FRR router. So most labs with
SR Linux also have an **FRR version**, marked with an **FRR version** tag next to its title.

**Aa ▸ Lab versions** chooses what the Labs menu lists:

- **Mixed:** the SR Linux labs, with FRR routers alongside.
- **FRR only:** each lab's FRR version replaces the SR Linux original. Labs that never used SR Linux
  show in both. A lab that uses SR Linux and has no FRR version (most of them in Automation,
  Observability and Identity) isn't listed in *FRR only*.

The choice is kept per learner, and an FRR version shares its progress with its original: finish one
and both count as done. If PYITE was installed without SR Linux (the installer's *FRR only*;
[INSTALL.md](INSTALL.md#frr-only-sizes-and-updates)), the UI is always FRR only: **Lab versions** shows
*FRR only* 🔒 and the exact command that adds SR Linux back, for example `cd ~/pyite && ./vm/up.sh`. Run it
on your computer (not in the VM) and choose **1) Mixed** at the *Lab versions* question.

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
| **Before you start** | what this lesson builds on, each marked done or not yet: a guide, not a gate |
| **Part 1 … Part N** | one concept each |
| **Implementation notes** | where SR Linux, FRR and the standard differ, when they do |
| **Security lens** | in most series labs: what an attacker could do with what you built, how you'd notice, how you'd stop it |
| **Verify** | the command that runs the checks from the command line |
| **Further consideration** | open questions the lab doesn't answer |
| **Reference** | the RFC sections and vendor documents the lab relies on |

A security lab with a test node opens with a reminder that its defense tests run inside your lab only.

### Folding sections

Every section of a workbook or a reading lesson folds. Click its heading (or focus it and press Enter or
Space) to close or open it. The box under the title that lists what you'll learn always stays open.
On the right of each heading is a short summary:

- a Part shows its tasks, such as **1/2 tasks**, and **✓** once the checks pass all of them;
- the **Summary** shows how many key terms it has;
- any other section shows about how long it takes to read, such as **4 min read**;
- the **Reference** shows nothing: it's there to look things up, not a step of the lab. It never opens by
  itself, gets no ✓ and doesn't count toward finishing the lab; open it whenever you need it.

**Expand all** and **Collapse all**, above the first section, open or close every section at once.

The workbook moves on as you finish. When a check run passes every task of a Part, that Part folds
to its ✓ heading, and the next unfinished Part opens and scrolls into view. If you opened that Part
yourself and are still reading in it, it stays as it is and only gets its ✓. When you open a lab
you haven't started, only its **Introduction** is open and every other section starts folded (a lab
with no Introduction yet opens its first section). Once the checks have passed a task, the lab opens
on the first Part you haven't finished instead, with everything else folded. Every section of a
reading lesson starts open.

The browser remembers what you open and close, for each lab and section, so the workbook looks
the same when you come back. A link or a search hit that points into a folded section opens it first.
Playing a lab opens every section. Folding works the same in the web UI, in VS Code and in the
browser labs.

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
link into a button that opens the page in a new browser tab, grayed while the lab is stopped.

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

### Lesson videos

Some reading lessons have a narrated video for each Part. A line under the lesson's title says how
many, and each Part with a video has a closed **▶ Video · Narrated video of this Part** card (with
its length) under its heading. Click the card to open the player right there; click it again to
close it. Opening another Part's video closes the one that was playing. Its captions are part of the
picture, and **CC** in the player adds them as a text track too.

The videos stream from **videos.pyite.network**, so watching them needs an Internet connection.
To watch without one, download them while you're online:

- **⬇ Download for offline** on the line under a lesson's title downloads that lesson's videos.
- **☰ Labs ▸ ▶ Videos** lists every lesson that has videos, what you've downloaded, and the total
  size, with **⬇ Download**, **Remove** and **⬇ Download all**.

A downloaded video plays from your computer (the copy lives in the PYITE VM, so every browser on
this computer can play it). Each file is checked against the size and SHA-256 that PYITE lists for
it before it's kept. With no Internet and no download, the Watch buttons stay, grayed, and say why.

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
minute or two*), then for each step shows the text as captions (and plays its recorded narration
where the lab has one), highlights the paragraph and the nodes in play, applies each task's solution and runs the
checks, and plays the show cards. The player bar has previous and next step, pause, a list of steps
to jump to, speed, mute the narration (captions stay) and stop. It ends with **Reset and try it yourself**.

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

In the security labs, a check marked *⚠ re-runs the defense test* runs that test again first, then
looks: it passes when your defense holds.

![The Checks panel after a run: the baseline and Tasks 1 to 3 passing, Task 4's two checks failing with their hints and one check's command output, and the progress footer](images/guide/checks-panel.png)

### Tests: one-click traffic

The **Tests** panel sends traffic for you:

- **Lab scenarios:** the lab's own tests, with a **Run** button each. In the security labs some test
  your defense, marked ⚠ with **Test your defense**; they run inside this lab only.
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

The **Topology** panel draws the lab's routers (SR Linux and FRR in their own colors), hosts (round)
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

**Layers ▾** on the topology picks what's drawn. Each lab remembers its own choice, and a lab you haven't
opened yet starts with the layers its author chose for it (or your last choice). **↺ Lab defaults**, at the
bottom of the menu, puts back what the lab opens with:

| Group | Choices |
|---|---|
| **Links show** (one at a time) | **Traffic flows**, **Link load** (width and dash speed follow the packet rate), **VLANs** (a trunk is striped with the VLANs it carries), or **Nothing**. **Control-plane flows too** adds routing-protocol, LLDP and ARP/ND traffic |
| **Peering (live)** | **OSPF**, **OSPFv3**, **BGP**, **IS-IS**, **LDP**, **MSDP**, **PIM**, **BFD**, **LACP**, **IGMP**, **MLD** (querier or not, groups joined), **LLDP** (the far device and port), **RPKI-RTR** (session to the validator, VRPs held), **BMP** (session to the monitoring station, messages sent), **STP** (spanning-tree port dots and the root's crown) |
| **Redundancy and timing (live)** | **VRRP**, **PTP**, **NTP** |
| **Paths and overlays (live)** | **Route path** between two nodes you pick (**Probe ACLs** under it), **Route-map hits**, **VXLAN tunnels** |
| **Labels** | **Interface names**, **IP addresses** (each port's addresses with their prefix length), **OSPF areas / IS-IS levels** (the area and level each port is in; **≠** marks a link whose two ends are in different areas, which never forms a neighbor), **Legend** |

**Peering chips** sit on each router's own end of a link and show *that router's* view of its
neighbor: an OSPF state and DR/BDR role, a BGP session state, an IS-IS level. Because each end shows
its own view, a link whose two ends disagree stands out, and that's often where a problem is. On FRR
routers an OSPF or IS-IS chip also steps through the states the router logged since the last refresh, a
little over half a second each, so a link coming back shows OSPF's Init, ExStart, Exchange and Loading (a few
milliseconds each) before Full. While the layer is on, PYITE turns on the debugs that log those changes
(`show debugging` lists them); one that was off goes off again a minute after the layer is turned off. BGP
chips show the refresh only. The
**Legend** explains every color, dot and line the lab can show; **✕** folds it away.

**Route path** lights the path one packet takes from the node you pick on the left to the node on the right,
as each router's own tables decide it (not as the diagram suggests): a host's route, a router's route while the
packet is plain IP, and its label table while the packet carries an MPLS or SR label. Each hop is labelled with
what that router did: **push 16005** (put a label on), **swap 16005**, **pop** (take it off one hop early, as
penultimate-hop popping does), or the protocol that put the route there (**ospf**, **isis**, **connected**).
On an SR Linux router it reads the route table of the default network-instance (plain IP; the MPLS labs run on
FRR), so a path through a mixed FRR and SR Linux network is followed end to end.
Equal-cost paths light up together. Right-click a node on the map for **Route path from here** and **Route path to
here** (✓ marks the end it already is; once both ends are set the path turns on), and **Turn the route path off**.
The two ends belong to the lab, and the viewer's own **Layers** menu has the same rows and draws the same path,
chips and tunnels. The line under the two pickers says how many hops it took, or where the path
stopped and why ("r3 has no route to 10.255.0.9"). It's read again every 10 seconds while the lab runs, so
pulling a cable shows the new path. A flow you select in the Flows panel takes over the highlight until you
clear it. **Probe ACLs** sends ONE packet along that path (a ping, one TCP SYN to a port, or one UDP datagram)
and puts a chip on each node that has nftables rules: the rule that decided the packet (**→**) and its reply
(**←**), with the rule's comment when it has one, red when it dropped. When the packet was dropped on its way out,
the path ends at that node: the hops after it turn grey and dashed, the first one marked *not reached*. PYITE watches with a trace table of its
own for that moment and deletes it straight after; nothing is added to the lab's rules. Both are off in
troubleshooting labs, where the CLI is the evidence.

**Route-map hits** puts a chip at a router's end of the link to each BGP neighbor that has a route-map, one line
per direction: `RM in import-isp1: 10 ✓1 · 100 ✓14` says the route-map applied to routes from that neighbor
matched one route with its rule 10 and fourteen with rule 100. **no match ✗25** counts the routes that matched
no rule and fell to the route-map's implicit deny at the end: refused from that neighbor on the way in, not sent
to it on the way out. The counts are FRR's own (`show route-map`), counted since the router started or since
someone last ran `clear route-map counter`, and belong to the
route-map: one used toward two neighbors counts both. Hover a chip for each rule's match and set clauses.
Off in troubleshooting labs. A neighbor reached over a loopback (iBGP) has no link of its own and no chip.

**VXLAN tunnels** draws a dashed line between two VTEPs (the switches or routers that wrap Ethernet frames in
VXLAN), with the VNIs they carry to each other and how they flood broadcast traffic (**HER**: head-end
replication, a copy to each remote VTEP). An end that has no tunnel back says **no tunnel back**, and the line
turns grey: traffic can only go one way.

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
command), or press **Run** on the empty box to try the gray example. Terminals stay connected while
you switch tabs, and reconnect after a **Reset**.

When router output wraps (FRR's `show ip ospf neighbor` is about 130 columns wide), press **⇔ Widen** at
the top right of the node window. The window takes at least 60% of the page, and if the terminal is
still under 140 columns its text gets smaller to fit, down to 10px. **⇔ Narrow** undoes it. PYITE
remembers the choice in this browser.

![A node window: the CLI tab with a command's output, and the view tabs beside it](images/guide/node-window.png)

### Flows: the traffic, decoded

The **Flows** panel shows what crossed the network:

- **● Live** lists the flows crossing the lab now; click one to light its path on the topology, and
  **← all flows** to go back. Nothing listed? Run something from **Tests**.
- **◷ History** replays what was recorded. The VM keeps every link's control-plane packets (hellos,
  ARP, DHCP, routing updates) for the last 5 minutes, from the moment the lab starts. Data packets
  such as pings are kept only while **⏺ Record data 2 min** is on.

History shows a timeline (drag across it to zoom) over a list you can filter by protocol, link, and
control or data plane; **group conversations** folds each conversation into one row: one OSPF neighbor (r1 ↔ r2), one DHCP transaction (by its transaction ID), one ARP request and its reply, with each packet less than a second after the one before. Two conversations at once each get their own row. A packet the recorder saw on several links (a DHCP Discover on the client's link and the server's) is one row inside it, with the links it crossed. Click an event
to send that packet across the topology and open its **Packet decode**; **▶ Replay** plays them in
order, at 0.5× to 4×. **⤓ pcap** downloads everything recorded, for Wireshark.

While History is on, the same minutes run as a strip along the bottom of the topology, one tick per packet in its
protocol's color. Drag its handle to a moment: every link that carried a packet within a second of it lights up in that
packet's color, and the rest fade, so you see where the traffic was at that moment without reading the list. **▶** on
the strip replays from the handle, the same replay as **▶ Replay**, and the handle follows it. Back in **● Live** the
strip goes away.

![Flows in History mode: the timeline, the filtered event list, and one packet decoded](images/guide/flows-history.png)

### Captures and Wireshark

Right-click a link and choose **Capture on this link** (or, on a node, **Capture on** one of its
interfaces). The capture panel has:

- **on**: which end of the link to capture from;
- a decode level: **Decode protocol**, **Summary only** or **Every layer**;
- a filter box (a BPF filter such as `tcp port 179`) and presets, one click each: the open lab's own
  protocols first (an OSPF lab shows **OSPF**, a VoIP lab **SIP**, **RTP** and **Voice**), then
  **Everything** (no filter). **More ▾** has a preset for every other protocol the course teaches, grouped
  by area (L2, IP, Routing, Multicast, IP services, Labels and overlays, Internet edge, QoS, AI networking,
  Automation, Voice, Security), with a search box: type `vrrp` or `redundancy` and press Enter. Hover a
  preset to see what it catches and its filter. A preset picked there joins the row;
- **● Capture** and **■ Stop**: packets stream in, and a click expands one;
- **⇩ Export these packets**: saves exactly the packets this capture shows (all of them, also after
  **■ Stop**) as a `.pcapng` for [Wireshark](https://www.wireshark.org/). In VS Code it opens the Save
  dialog, then Wireshark if it is installed. PYITE keeps the last 20 captures of each lab;
- **⇩ Capture to .pcap**: a new capture of the link for the number of seconds beside it, straight into a
  file;
- **Wireshark ▾**: watch the link live in Wireshark on your own computer, two ways:
  - **Open in Wireshark ↗**, through [Edgeshark](https://edgeshark.siemens.io/), which runs in the VM. It
    needs Wireshark and Edgeshark's capture plugin and link handler on your computer; a browser can't
    tell whether they are there, so if nothing opens, they aren't;
  - a command to copy into a terminal on your computer, which streams containerlab's capture of the link
    into Wireshark (`limactl shell pyite -- containerlab capture --name <lab> --target <node>:<interface>
    -w - | …Wireshark -k -i -` on a Mac, or the same through `ssh` from another computer). It needs only
    Wireshark; Ctrl-C ends it.

  No Wireshark? It is free and open source ([wireshark.org/download](https://www.wireshark.org/download.html)),
  or capture in PYITE and use **⇩ Export these packets**.

In the ARP lab, a capture on `pc1`'s link with the filter `arp` shows the request going out and the
reply coming back: Task 1's answer is in that reply.

![A capture panel on pc1's link with the filter arp: requests and replies listed, one request expanded](images/guide/capture-panel.png)

### Impair a link: delay, loss, rate, corruption

Right-click a link and choose **Impair this link (delay, loss, rate…)** to make it behave like a slow,
lossy or long-distance link, then watch what that does to a ping, a TCP transfer or a routing protocol's
timers. The panel has:

- **Apply to**: **both directions** (both ends), or one end only. netem, the Linux tool behind it,
  shapes what an interface **sends**, so setting it on `r1:eth2` slows the traffic from `r1` toward its
  neighbor and leaves the other direction alone;
- **Delay** (0–1000 ms), **Jitter** (0–500 ms; the delay then varies, which can reorder packets),
  **Loss** (0–50 %), **Rate** (0.1–10000 Mbit/s; empty is no limit) and **Corruption** (0–50 %: one bit
  flipped, so the receiver drops the packet on a bad checksum);
- **Apply**, and **Reset**, which puts back the lab's own netem line on each end (a lab like
  `tcp-network-conditions` starts with 20 ms and 10 Mbit/s on its WAN link) or removes netem where the
  lab had none;
- what each end sends with now, the lab's own line, and the exact `tc` commands PYITE ran, so you can
  type the same yourself in the node's shell.

It is not offered in troubleshooting labs, where an impairment could hide the fault you are looking for
or look like one. It also leaves a lab's own shaper or QoS queue alone (a `tbf`, `prio` or `htb` on the
interface): it says so instead of replacing it.

### The containerlab way: netem and captures

A PYITE lab is a containerlab topology, so containerlab's own tools work on it too, from a shell in the
VM (`limactl shell pyite`; `sudo` is not needed there, the VM user may run containerlab), and so does
the containerlab extension for VS Code, whose link impairments run `containerlab tools netem set` and
whose captures are the ones below.
Both ways change the same Linux settings, so the last change wins: use whichever you like, but not both
on one link at once. Checked on `tcp-network-conditions` with containerlab 0.83.

**Find the topology file** with `sudo containerlab inspect --all`: its *Lab Path* column shows
`/pyite/.run/<lab>/topology.clab.yml`. Node names are the lab's (`r1`); the containers are
`nf-<lab>-<node>`.

**Impairments,** with `containerlab tools netem`
([set](https://containerlab.dev/cmd/tools/netem/set/), [show](https://containerlab.dev/cmd/tools/netem/show/),
[reset](https://containerlab.dev/cmd/tools/netem/reset/)):

```bash
sudo containerlab tools netem set -n r1 -t /pyite/.run/tcp-network-conditions/topology.clab.yml -i eth2 --delay 40ms --jitter 5ms --loss 1 --rate 20000 --corruption 0.5
sudo containerlab tools netem show -n r1 -t /pyite/.run/tcp-network-conditions/topology.clab.yml
sudo containerlab tools netem reset -n r1 -t /pyite/.run/tcp-network-conditions/topology.clab.yml -i eth2
```

How it differs from **Impair this link**:

| | containerlab `tools netem` | PYITE **Impair this link** |
|---|---|---|
| Where | one interface per command (one direction) | one link, both ends or one |
| Rate unit | kbit/s (`--rate 20000` is 20 Mbit/s) | Mbit/s |
| Setting one value | resets the others: all are applied at once, so `--loss 5` alone clears the delay | sets what the panel shows; an empty rate is no limit |
| The lab's own netem line | overwritten, queue limit too (on `tcp-network-conditions`, `limit 200` became `limit 10000`) | kept: **Reset** puts it back |
| Reset | deletes the netem queue, the lab's own line with it | back to the lab's own line, or none |
| Troubleshooting labs | works | not offered |
| Shows | a table of the values | the values and the `tc` commands it ran |

After a containerlab command, **Reset** in PYITE's panel still puts the lab's own line back.

**Captures,** from [containerlab's Wireshark page](https://containerlab.dev/manual/wireshark/):

- `containerlab capture` streams a link as pcapng: straight into Wireshark on the computer where it
  runs, or into a file you open later:

  ```bash
  sudo containerlab capture -t /pyite/.run/tcp-network-conditions/topology.clab.yml --target r1:eth2 -w r1-eth2.pcapng
  ```

- **Remote capture** over SSH into Wireshark on your own computer (needs Wireshark there):
  `ssh <host> "sudo ip netns exec nf-<lab>-<node> tcpdump -U -nni <interface> -w -" | wireshark -k -i -`.
- **Edgeshark**, already running in the PYITE VM: its web UI, or Wireshark through its `packetflix://`
  links, which need Edgeshark's capture plugin and link handler on your computer. PYITE's **Wireshark ▾ →
  Open in Wireshark ↗** is the same thing.
- **The containerlab extension for VS Code** opens a link in Wireshark on your computer, in Wireshark
  over VNC in a VS Code tab (nothing to install on your computer), or saves it as `.pcapng`.

What PYITE adds: the **capture presets** (one click per protocol the course teaches, the lab's own
first), a **decoded** stream in the browser with the protocol you are studying opened up (**Decode
protocol**), Live cards that animate real packets on the topology with their key fields, and the flow
viewer. Wireshark shows more fields and keeps every packet; PYITE's capture shows the lesson's packets
without leaving the lab. Both read the same packets, and **⇩ Export these packets** hands what you
captured to Wireshark.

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
cables go dark, so its neighbors notice at once) or **❄ Hang** (frozen with its cables still up: it forwards nothing, and
its neighbors notice only when their protocol timers run out). With a flow picked, PYITE probes it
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
  (from the fault to the first router declaring its neighbor down), **Flooded to all** (from the
  first copy of the new LSA to the last router receiving it), and **Probes lost** (each one about
  10 ms of lost traffic). Hover over a tile for how it's measured.
- **A verdict** in plain words, with **Why** to explain it.
- **An event strip:** one lane for the probe and one per router, from the fault to traffic back:
  BFD down, adjacency down, SPF, route changed, traffic back. Hover over a mark for its time and
  source; **▶ Replay** walks through the events in order.

Labs about other things show their own results: a QoS run, for example, gives one row per traffic
class (data delivered, queue delay, drops, ECN marks) and a chart of queue delay over time.

![A convergence run in the OSPF BFD lab: the four tiles, the verdict, and the event strip from the fault to traffic back, with the pinned run in gray](images/guide/runs-convergence.png)

### Pin a run and compare

**Pin this run** keeps a run to compare the next ones with. Change a lever and run again: the pinned
run is drawn gray under the new one, every value says *pinned: …*, and the verdict says which levers
changed and what that did. **Clear pin** lets it go; the drop-down above lists the runs kept for
this lab, newest last.

In the BFD lab: run once with BFD off and pin it, turn BFD on, run again, and compare how long
detection and downtime took. That loop (predict, change one thing, run, compare) is what the
experiments are for.

### Other kinds of run

Outside routing, a run can measure other things, always from the systems' own records, never from how
fast you type:

- **Probes:** a run times commands and checks (a DNS lookup, a web page, a service) before, during and
  after a change.
- **A shift:** in the on-call labs, a run plays a whole shift of faults and counts what reached a
  person: pages, escalations, duplicates and pages at night.
- **Two ways:** one task done by hand and by a workflow, each a run, compared side by side.
- **Live host state:** in some Linux labs the **Live** panel shows a host's services, memory, CPU and
  restarts every 2 seconds while the lab runs.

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

## Routing: the SPF tree and BGP best path

In labs that run OSPF, IS-IS or BGP, the viewer has a **Routing** tab, with two modes at its top.
It needs the lab running, and it isn't there in troubleshooting labs: there the CLI is your evidence.

**SPF tree.** Pick the protocol and the router under **Rooted at** (and the area or level, if
there's more than one). The map draws that router's shortest-path tree, computed from the router's
own link-state database: the links in the tree are bold, with the cost at each end, and a transit
network (OSPF) or a pseudonode (IS-IS) is a small diamond. The table lists every router with its
cost and next hops, and one more column checks it against the root's routing table: ✓ when the
router installed the same route, **differs** with both answers when it didn't (for example with
`maximum-paths 1`, the tree has two equal paths and the table only one). **|◀ ◀ ▶ ▶|** steps through
Dijkstra on the real database: which router goes into the tree next, and the candidate list. When the
database changes, after a pulled cable or a new cost, the tree is computed again and a line says so.

**BGP best path.** Pick a router and a prefix (the box offers the prefixes the router holds). The
waterfall shows every path the router has for it, one column each, and one row per rule in FRR's
order; the row that decides is marked, and under it the router's own answer and reason, as
`show bgp ipv4 unicast <prefix>` gives them. The map draws an arrow to each path's neighbor, the best
one bold. Tick **Everyone's choice** to draw each BGP router's best next hop for that prefix: it
shows which exit the whole network ends up using.

![The viewer's Routing tab: r1's OSPF shortest-path tree on the map, at step 3 of Dijkstra, with the costs and the check against the routing table in the sidebar](img/ui-routing-spf.png)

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
| `labctl --version` | print the release and the commit |

For lab authors there are also `validate`, `render`, `new`, `move` (move a lesson to another module, or a
module to another area, keeping its ids), `prompt` and `traffic`. `labctl --help`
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

Each lab has a size too: its measured peak from PYITE's lab test runs or, until it's measured, an
estimate from its nodes' images. The UI shows it only when it's above S: a badge
in the Labs menu and a **size** pill in the header, amber with ⚠ when the lab is bigger than your
VM. Starting such a lab asks first (**Bigger than this VM**): it may still run, but nothing else will
fit beside it, and **Start anyway** always tries. For more room, run the installer again with a
bigger size (answer its *Machine size* question, or `./vm/up.sh --size L`); your labs and progress are kept. With little memory,
**FRR only** makes almost every lab fit size S.

### The resource meter

The meter in the header shows the VM's **CPU** (30-second average, top bar) and **memory** (bottom
bar), each amber from 75% and red from 90%; the outline takes the worst of them, and of the disk
once that reaches 75%. Click it for memory, CPU and disk in numbers, each running lab with its
memory, CPU and a **Stop** button (click a lab to list its nodes), and what PYITE itself uses.

Under the disk bar, **history** is the disk that flow history takes: the running labs' and the stopped
labs' (a lab's history stays until it starts again). On a Mac the labs' state lives on the Mac's own
disk, so it isn't part of the VM's Disk bar. **Captures** counts the packet captures running: one
flow-history recorder per running lab, and any live capture (the capture panel, a Live card,
`labctl capture` or Wireshark), with its node and interface. While a live capture runs, the meter in
the header shows **⏺** and how many. Open a lab's row to see its own history and captures.

**This VM** compares the VM with its size: the memory, CPUs and disk the size sets, what the VM has
now, and the next size up. It gives the commands to raise them: rerun the set-up with a bigger size
for memory and CPUs (`./vm/up.sh --size L`; on Windows `up.ps1 -Size L`). Sizes don't change the disk.
Every new VM starts with 60 GB, and the table gives the command that grows it on the host
(`limactl edit`, or `multipass set` on Windows). A disk can only grow.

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

## Working in VS Code

PYITE has two ways in: the **web UI** in your browser, which the rest of this guide shows, and the
**PYITE extension for VS Code**. The extension doesn't run labs of its own: it connects to the same PYITE
server as the web UI and shows the web UI's own pages (the workbook, the topology, the viewer and their
panels) in VS Code, with VS Code's terminals, Save dialogs and status bar around them. Start a lab in
one and the other shows it running; your progress is the same in both, so you can use them side by side.

This section goes task by task: **in the browser** first, then **in VS Code**. For what the extension is
built on, and for the containerlab extension, see [VSCODE.md](VSCODE.md).

![An OSPF lab in VS Code: the PYITE view lists the labs by module, the topology fills the main window with Start, Start solved, Reset and Stop over it, and the workbook is open beside it](img/vscode-lab.png)

### Install the extension

The extension isn't on a marketplace yet. The easiest way to get it is the installer:

1. Answer yes at its **VS Code extension** question, or run `./vm/up.sh --vscode` in your PYITE folder
   (`up.ps1 -VsCode` on Windows). It builds the extension from your copy of PYITE and installs it in
   VS Code; on macOS and Linux that needs Node.js 20 or newer ([INSTALL.md](INSTALL.md#the-installers-questions)).
   Run it again after a `git pull` to update the extension too.
2. Or install a ready-built one: download `pyite.vsix` from the assets of the
   [Nightly build](https://github.com/Meetostikku/pyite/releases/tag/nightly) and run
   `code --install-extension pyite.vsix`, or in VS Code **Extensions → … → Install from VSIX…**.
3. Click the **PYITE** icon in the activity bar. The extension uses two other extensions, *Remote - SSH*
   and *Containerlab*; if one is missing it shows its page in VS Code's Extensions view, and you press
   Install (**Check prerequisites** in the Servers view asks again). Nothing is installed without you.

The extension sends nothing anywhere but the PYITE server you connect to: no telemetry.

### Connect to the server

**In the browser:** open <http://localhost:8080> (on Windows too; if you installed with `-NoLocalhost`,
<http://pyite.mshome.net:8080>).

**In VS Code:** in the PYITE view's **Servers** list:

- **Discover servers** finds the Lima VM (`lima-pyite`, from `~/.lima/pyite/ssh.config`) and any host in
  your `~/.ssh/config` whose PYITE UI answers on port 8080, and asks which to add.
- **Add a server** takes an SSH host and the UI's port, or a URL that reaches the UI from this computer.
  On Windows the VM is a Multipass VM, which Discover doesn't look for: add it by its URL,
  `http://localhost:8080` (or `http://pyite.mshome.net:8080` with `-NoLocalhost`; the extension hasn't
  been tried on Windows yet).
- **Connect** (the plug on the server's row) reaches the UI directly (Lima forwards port 8080 to your
  computer) or through an SSH port forward the extension starts. The **Labs** list fills in.

The server's other row buttons open the lab files over Remote-SSH (`pyite.remoteFolder`, `/pyite/labs` by
default), and the **Labs** title bar has **Refresh**, **Choose who's learning**, **Lab versions** (Mixed or
FRR only) and **Open the PYITE web UI in a browser**.

| Task | In the browser | In VS Code |
|---|---|---|
| Who's learning | the 👤 chip, top right | the 👤 item in the status bar (or the Labs title bar); *Who's learning?* in amber means no one is chosen and progress isn't kept |
| Mixed or FRR only | **Aa ▸ Lab versions** | **Lab versions** in the Labs title bar: the same setting |
| Find a lab | **☰ Labs**, by subject and module | the **Labs** list, by subject and module; a running lab always shows *running* |

### Open a lab: topology and workbook

**In the browser:** click a lab in **☰ Labs**. Its page has the workbook, the topology and the panels
you arrange ([Panels and layouts](#panels-and-layouts)).

**In VS Code:** click a lab in the **Labs** list. Its live **topology** fills the main window and its
**workbook** opens in a window of its own, which you can put on a second monitor. The setting
`pyite.workbook.location: beside` keeps the workbook in the main window instead. The workbook's title bar
has **Pop out** (a window of its own) and **Open beside** (a split next to the topology); you can also drag
it anywhere, as any VS Code editor, and the lesson keeps its place when it moves. Click another lab and
both move to it.

- Opening a lab never starts it: a stopped lab's topology says **Not running**, with a **Start** button.
- A **reading lesson** opens alone in the main window and closes the last lab's topology.
- After a VS Code restart the topology and workbook come back on their own; the workbook says
  *Reconnecting to the PYITE server…* until the server answers.
- VS Code names every window after the main window's tab, so the workbook's window shows the topology's
  name. To title each window by its own tab, set VS Code's `window.title` to `${activeEditorShort}` in your
  user settings.

### Start, check, reset and stop

**In the browser:** the lab header's **Start**, **Start solved**, **Apply solution**, **Reset** and **Stop**
([Start, stop and reset](#start-stop-and-reset)), and **Run checks** in the Checks panel.

**In VS Code:**

- The bar over the topology: **Start · Start solved · Reset · Stop**, enabled as the web UI's are. For a
  series running at another of its labs, Start reads **Move here**.
- The buttons over the topology and the workbook: **Start**, **Check**, **Next lab** (in a series), the
  **viewer**, a **terminal on a node**, and under **…** Start solved, Apply solution, Reset and Stop.
- In the **Labs** list: **▶ Start** on a stopped lab's row; **Check** and **■ Stop** on a running one.
  A lab's right-click menu has the rest.
- **Reset** and **Stop** ask first, and close the lab's terminals.

### The workbook, command blocks and terminals

**In the browser:** **⇥ paste** on a command block opens the node's terminal in the lab page and types
the block in; clicking a node opens its node window ([Command blocks and ⇥ paste](#command-blocks-and--paste)).

**In VS Code:** the workbook is the same page, with its figures, show cards, quizzes, Live cards and the
glossary. **⇥ paste** on a command block, or a click on a node in the topology, opens a **VS Code
terminal** on that node (`docker exec` on the server, over SSH from a local window) and pastes the
command; you press Enter.

- On a Linux host (bash), a block of several lines is held until you press Enter, then runs line by
  line; a second paste starts its own line.
- In FRR's `vtysh`, each line but the last runs as it arrives, and you press Enter for the last.
- SR Linux's `sr_cli` holds the whole block at its prompt until you press Enter.

All three behave as they do in the web UI. A node's terminals close when the lab stops or resets.

### Checks

**In the browser:** the **Checks** panel and **Run checks** ([Checks](#checks)).

**In VS Code:** **Check** (over the workbook or topology, or on the lab's row) opens the same Checks panel
below the lesson and runs it: PASS or FAIL, hints, your progress, and the workbook marks the tasks done.
The panel's footer names the learner. When every task passes it offers **Next lab**, which moves the
topology and workbook to the series' next lab and leaves any other running lab alone. With no workbook
open, results go to the *PYITE* output.

### Tests, flows, IPAM, node windows and Help

**In the browser:** **Panels ▾** opens Tests, Flows, IPAM and node windows; **?** opens the help.

**In VS Code:** **Tests** over the workbook opens the PYITE UI's Tests panel below the lesson, for the
steps that say "run … in Tests". Under **…** are the others: **Flows**, **IPAM**, a **node window** (its
views, flows and Run box; its CLI and Shell tabs open VS Code terminals) and **Help** (this guide, in
your browser). They open as tabs of one group below the lesson, which keeps its place.

### The viewer

**In the browser:** **Open the viewer** in the lab header ([The viewer](#the-viewer-one-packet-hop-by-hop)).

**In VS Code:** the **viewer** button over the topology or workbook, or **Open viewer** on a lab's row,
opens it as a VS Code tab, with its flows, levers, runs and the Routing tab. Show cards that open the
stage window open in VS Code too.

### Captures and Wireshark

**In the browser:** right-click a link, **Capture on this link** ([Captures and Wireshark](#captures-and-wireshark)).
**⇩ Capture to .pcap** and **⇩ Export these packets** download a file; **Wireshark ▾** offers Edgeshark's
**Open in Wireshark ↗** and a command to copy into a terminal on your computer.

**In VS Code:** click a link on the topology (or right-click it, **Capture on this link**) and the same
capture panel opens below the map: the presets, filters and decode, packets as they arrive, **■ Stop**.
Each link you capture is another tab there. A capture also stops when you change its filter or close the
topology.

- **.pcap** and **⇩ Export these packets** open VS Code's Save dialog (Downloads by default), then open the
  file in Wireshark if it is installed. The Flows panel's history pcap saves the same way.
- **▶ Wireshark** (the browser's Wireshark ▾) watches the chosen end of the link **live in Wireshark on your
  computer**: VS Code runs containerlab's capture of that interface on the server, over the server's SSH
  (Lima's too), and pipes it into Wireshark. Close Wireshark to stop. Without Wireshark, VS Code offers the
  download; for a server added by URL only, it offers the command to copy instead.

### Impair a link

**In the browser:** right-click a link, **Impair this link (delay, loss, rate…)**
([Impair a link](#impair-a-link-delay-loss-rate-corruption)).

**In VS Code:** the same right-click on a link in the topology offers **Impair this link**, with the same
panel: Apply to both directions or one end, delay, jitter, loss, rate and corruption, **Apply** and
**Reset**, and the `tc` commands PYITE ran. As in the browser, it isn't offered in troubleshooting labs.
The topology's right-click menu also has **Take link down (pull the cable)** and **Bring link up**.

The containerlab extension can impair links too (right-click a link in its TopoViewer); it runs
`containerlab tools netem`, with the differences [the containerlab way](#the-containerlab-way-netem-and-captures)
lists. Both change the same Linux settings, so the last change wins.

### Resources: the server's CPU and memory

**In the browser:** the resource meter in the lab header ([The resource meter](#the-resource-meter)).

**In VS Code:** the status bar shows the server's CPU (30-second average) and memory while you are
connected, amber from 75 % and red from 90 % (disk counts once it reaches 75 %). Hover for bars: the whole
server, then each running lab's share. Click for the **Resources** view in the PYITE sidebar: the same
bars, kept live while it is open, each lab's nodes, and **Stop** on your own labs after a confirmation.
Labs started by CI are marked *CI's* and can't be stopped there.

### Settings

| Setting | Default | What it does |
|---|---|---|
| `pyite.servers` | empty | the servers list; **Discover** and **Add a server** fill it in (`name`, `sshHost`, `sshConfig`, `uiPort`, `url`) |
| `pyite.workbook.location` | `window` | where a lab's workbook opens: `window` (a window of its own) or `beside` (a split in the main window) |
| `pyite.remoteFolder` | `/pyite/labs` | the folder **Open the lab files over Remote-SSH** opens on the server |

The extension also works in VS Code's Restricted Mode (an untrusted folder): there, the servers list and
remote folder come from your user settings only.

### What stays in the browser, for now

- The **home page** (progress by subject and module, Continue), **check-ins**, and the **lab builder** and
  lab packs are in the web UI only: **Open the PYITE web UI in a browser** in the Labs title bar opens it.
- The extension has been tried on macOS, with VS Code connected to the Lima VM. On Windows the installer
  builds and installs it, but it hasn't been tried there yet ([VSCODE.md](VSCODE.md#known-gaps)).

## FAQ and fixing common problems

**The UI doesn't load.**
The VM is probably stopped, for example after a restart. Run `limactl start pyite` (macOS, Linux) or
`multipass start pyite` (Windows) and try again. On Windows, if <http://localhost:8080> doesn't answer
but <http://pyite.mshome.net:8080> does, the localhost relay isn't running: run `vm\up.ps1` again.

**The page loads but the topology or terminals are missing.**
Reload the page. If it stays that way, the browser's console (F12) names the file that failed: the UI
loads its libraries from PYITE itself (`labctl/ui/vendor/`), so a missing one means an incomplete
checkout; update PYITE again.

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
Check **Aa ▸ Lab versions**: in *FRR only*, FRR versions replace their SR Linux originals, and a lab
that uses SR Linux with no FRR version isn't listed. A lab whose images you didn't install stays listed,
greyed as *not installed*, with the command that adds them.

**My panels are in a muddle.**
**Layout ▾ ▸ Reset to default (Learn)**.

**Help or a panel won't open in its own window.**
Your browser blocked the pop-up: allow pop-ups for the PYITE page.

**Open in Wireshark ↗ does nothing.**
It needs Wireshark with Edgeshark's capture plugin and link handler on your computer. Use the terminal
command under **Wireshark ▾** (it needs only Wireshark), or **⇩ Export these packets**.

**The Flows panel or the viewer shows no flows.**
Something has to send traffic: run a test from **Tests** (a steady ping is good), then look again.
Pings appear in **◷ History** only while **⏺ Record data 2 min** is on.

**Traffic seems capped.**
SR Linux runs under Nokia's terms without a license file, which limits its data path to 1000 packets
per second ([THIRD_PARTY.md](THIRD_PARTY.md)). The labs use small traffic, so this rarely shows.

**Play lab is grayed out.**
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

**How do I uninstall PYITE?**
Delete the VM and the PYITE folder; [INSTALL.md](INSTALL.md#uninstall) has the steps for each system.

**Can I use it from another computer?**
Yes, through an SSH tunnel: the UI has no login and never listens on your network
([INSTALL.md](INSTALL.md#use-it-from-another-computer)).

**Can several people share one PYITE?**
Profiles keep progress apart, but there's no sign-in and no per-person lab: anyone using the UI can
stop or change any lab. It's meant for one person on their own computer ([SECURITY.md](SECURITY.md)).

### When the install fails

**Linux: "This machine has no /dev/kvm".**
The PYITE VM needs hardware virtualization. Turn it on in the BIOS/UEFI setup ("Intel VT-x",
"Virtualization Technology", "AMD-V" or "SVM Mode"), boot again and rerun `./vm/up.sh`. If it is already
on, load the module (`sudo modprobe kvm_intel`, or `kvm_amd` on AMD). If your Linux is itself a VM, turn
on nested virtualization in the hypervisor that runs it.

**Linux: "KVM is on, but your user can't use /dev/kvm".**
Add yourself to the group the installer names (`sudo usermod -aG kvm "$USER"`), log out and back in,
and rerun `./vm/up.sh`.

**macOS, Linux: the VM doesn't start, or `up.sh` waits forever.**
Lima keeps the VM's logs in `~/.lima/pyite/` (`ha.stderr.log` and the serial console logs). Stop the VM
with `limactl stop -f pyite`, then run `./vm/up.sh` again; it picks up where it stopped. If it fails the
same way twice, report it with the end of `ha.stderr.log`.

**Windows: the installer asks you to restart, or Multipass can't create the VM.**
Turning on *Virtual Machine Platform* needs one restart of Windows; run `up.ps1` again after it.
`multipass get local.driver` should say `hcs`. `multipass list` shows the VM's state: if it is
*Stopped*, `multipass start pyite` and run `up.ps1` again ([INSTALL.md](INSTALL.md#windows-11)).

**The install stops with `pyite-lockcheck: ... differs from its lock file`.**
A package source changed after the release, so an image would not be the one that was tested. Don't
edit the lock file: report it as a [GitHub issue](https://github.com/Meetostikku/pyite/issues) with
the lines it printed ([INSTALL.md](INSTALL.md#frr-only-sizes-and-updates)).

**"No space left on device".**
The VM's disk grows as it fills, up to 60 GB, so your computer needs that much free space. Free some
and rerun the installer. To see what the VM uses: `limactl shell pyite df -h /` (Windows:
`multipass exec pyite -- df -h /`). On an FRR-only install, the installer printed a `docker image rm`
command that frees the 2.3 GB SR Linux image.

**macOS, Linux: <http://localhost:8080> shows another program, or nothing.**
The VM's port 8080 is forwarded to your computer's port 8080, so another program listening there gets
in the way. `lsof -nP -iTCP:8080 -sTCP:LISTEN` names it; stop it, then restart the VM
(`limactl stop pyite`, then `limactl start pyite`).

**A lesson video won't play.**
The videos stream from videos.pyite.network, so they need an Internet connection unless you
downloaded them; with neither, the Watch buttons are grayed and say why. A download is checked against
its size and SHA-256 and isn't kept if it doesn't match: download it again
([lesson videos](#lesson-videos)).

## Getting help and reporting problems

PYITE is a beta, and your reports make it better.

- **From a lab:** press **⚑ Report a problem** in the top bar, next to **?** (on a narrow window it's just
  the ⚑ flag). Pick what kind of problem it is (*Something in the text is wrong*, *The lab didn't work* or
  *Other*) and write what happened. A wrong fact is easiest to fix if you quote the sentence. The dialog lists
  everything that goes with your words: the lab id, the Part of the workbook you're reading, your browser and
  the PYITE version. Nothing else is included. **Open on GitHub** opens a new GitHub issue in a browser tab,
  already filled in, for you to read over and submit (you need a GitHub account). PYITE sends nothing itself,
  so nothing leaves your computer until you submit the issue. If you're offline, or the report is too long for
  a link, press **Copy report** and paste it into a new issue later. The browser labs have the same button.
- **Problems and ideas:** open a [GitHub issue](https://github.com/Meetostikku/pyite/issues) with
  the lab id (shown in the Labs menu and on the lab page, e.g. `basics-ethernet-arp`), your version
  (`limactl shell pyite labctl --version` on macOS and Linux, `multipass exec pyite -- labctl --version` on Windows; it prints the release and the commit), whether you used the web UI or VS Code, what you
  did, what you expected and what happened. Paste terminal output as text; use screenshots for the UI.
- **Reviewing labs:** use the **H1 finding** issue form, one issue per problem;
  [H1_REVIEW.md](H1_REVIEW.md) explains how.
- **Troubleshooting labs:** if something gives a fault away, say *where* it leaks, not what the
  fault is, so nobody else is spoiled.
- **Security problems** in the platform: report them privately, as
  [CONTRIBUTING.md](../CONTRIBUTING.md#security-problems) describes.

More: [INSTALL.md](INSTALL.md) (every system, sizes, updates, remote use) and
[RELEASE_NOTES_0.3.1.md](RELEASE_NOTES_0.3.1.md) (what's in this release and what comes next).
