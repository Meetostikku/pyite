# PYITE in VS Code

PYITE runs two ways, on the same labs and the same VM:

- **In the PYITE web UI** (<http://localhost:8080>): the workbook with figures, animations and quizzes,
  the live topology, the viewer, experiments and progress. Start here if you are new to PYITE
  ([user guide](USER_GUIDE.md)).
- **In VS Code**, with the **PYITE extension for VS Code** (below): the same labs, with the live topology,
  the full workbook (figures, animations, quizzes), checks, captures, tests and the viewer, next to the
  lab's files. This is the way to use PYITE in VS Code.
- **Also in VS Code**, with the [containerlab extension][ext]: every lab's topology is a plain containerlab
  file, so that extension can deploy it, draw it, capture on it, impair its links and destroy it, and each
  workbook is a **lab guide** in it, with buttons that run its commands on the routers. For people who
  already work with containerlab; it has no figures, quizzes, viewer or progress (its lab guide links to
  the PYITE UI for them).

All of them drive the same lab: start it in one and the others show it running. The [user guide](USER_GUIDE.md#working-in-vs-code)
shows each task both ways, in the browser and in VS Code.

[ext]: https://marketplace.visualstudio.com/items?itemName=srl-labs.vscode-containerlab

## The PYITE extension for VS Code

PYITE now has a VS Code extension of its own, in [`vscode/`](../vscode/README.md). It shows what the
containerlab extension's lab guide can't: PYITE's workbooks with their figures, show cards (animations),
quizzes and live cards, and the PYITE viewer (topology, flows, levers). It uses the PYITE UI server as it is: the web UI at `http://localhost:8080` and VS Code are two
ways into the same labs, and you can use both at once.

1. **Install it** (until it is on a marketplace): answer yes at the installer's **VS Code extension**
   question, or run `./vm/up.sh --vscode` (`up.ps1 -VsCode` on Windows). The installer builds it from
   your copy of PYITE (`cd vscode && npm ci && npm run compile && npm run package`, which writes
   `vscode/pyite.vsix`; Node.js 20 or newer on macOS and Linux, a Node.js container in the VM on Windows)
   and runs `code --install-extension`. Or download a ready-built `pyite.vsix` from the assets of the
   [Nightly build](https://github.com/Meetostikku/pyite/releases/tag/nightly) and run
   `code --install-extension pyite.vsix` (or *Extensions → … → Install from VSIX…* in VS Code).
2. **Open the PYITE view** (the activity bar icon). It offers *Remote - SSH* and *Containerlab* if they are
   missing, on VS Code's own extension page: you press Install.
3. **Servers → Discover** finds the Lima VM (`lima-pyite`) and any SSH host from `~/.ssh/config` whose PYITE
   UI answers on port 8080. **Add a server** takes an SSH host and the UI's port, or a URL. **Connect**
   reaches the UI directly (Lima forwards port 8080) or through an SSH port forward the extension starts.
4. **Labs**: the labs your lab mode lists (Mixed or FRR only, the filter button), by module. **Click a lab
   to open it**: its live **topology** fills the main window, its **workbook** opens in a window of its
   own (put it on a second monitor; setting `pyite.workbook.location: beside` keeps it in the main
   window). Opening a lab never starts it: a stopped lab's topology says **Not running** with a
   **Start** button, and the bar over the topology has **Start · Start solved · Reset · Stop**, enabled
   as the PYITE UI's are (for a series running at another of its labs, Start reads **Move here**). In the
   tree, a stopped lab has a **▶ Start** icon and a running one **Check** and **■ Stop**; Reset and Stop
   ask first. Click another lab and both move to it; a
   **reading** (no lab to run) opens alone in the main window, even when the workbook was in a window of
   its own, and closes the last lab's topology. The workbook's title bar has **Pop out** (a window of its
   own) and **Open beside** (a split next to the topology or editor), for a lab or a reading; the lesson
   keeps its place when it moves. You can also drag it anywhere, as any VS Code editor. A lab's workbook
   stays where you put it; after a reading, it goes back to where `pyite.workbook.location` says.
   A running lab always shows *running* in the tree, even one your lab mode would not list. The buttons
   over the topology and the workbook act on that lab: **Start**, **Check**, **Next lab** (series), the
   **viewer**, a **terminal on a node**, and under **…** Start solved, Apply solution, Reset and Stop. A
   lab's right-click menu has the same. **Tests** (over the workbook) opens the PYITE UI's Tests panel
   below the lesson, for the steps that say "run … in Tests"; under **…** are the rest of the UI's panels:
   **Flows**, **IPAM**, a **node window** (its views, flows and Run box; its CLI and Shell tabs open VS Code
   terminals) and **Help** (the user guide, in your browser). They open as tabs of one group below the
   lesson, which keeps its place. **Check** runs in the workbook's own Checks panel (PASS or FAIL,
   hints, your progress, and the workbook marks the tasks done); without a workbook open, results go to
   the *PYITE* output. When every task passes, the panel offers **Next lab**: it moves the topology and
   workbook to the series' next lab and leaves any other running lab alone. A node's terminals close
   when the lab stops or resets.
   After a VS Code restart the workbook and topology come back on their own (the workbook shows
   *Reconnecting to the PYITE server…* until the server answers), and windows left empty are closed.
   VS Code names every window after the main window's tab, so the workbook window's title shows the
   topology's name. That is VS Code's `window.title` setting; set it to `${activeEditorShort}` (in your
   user settings) if you want each window titled by its own tab.
   The status bar shows the server's **resources** while connected, as the web UI's meter does: CPU
   (30 s average) and memory, amber from 75 % and red from 90 % (disk counts once it reaches 75 %).
   Hover for bars: CPU and memory for the whole server, then each running lab's share of it. Click to open
   the **Resources** view in the PYITE sidebar: the same bars, kept live while it is open, each lab's
   nodes (open a lab's row), and **Stop** on your own labs, after a confirmation. Labs started by CI are
   marked *CI's* and can't be stopped from here. Beside it, **👤 the learner** whose progress and lab time
   count (as the PYITE UI's 👤 chip); click to switch or add one. With no learner chosen it reads
   *Who's learning?* and progress isn't kept. The Checks panel's footer names the learner too.
5. **Nodes and command blocks**: click a node on the topology, or **⇥ paste** on a workbook command block,
   and a VS Code terminal opens on that node (`docker exec`, over SSH from a local window) with the
   command pasted; you press Enter. On a Linux host (bash) a block of several lines is held until your
   Enter, then runs line by line, and pressing paste twice queues the second block on its own line. In a
   router's CLI, a block goes in as it does in the web UI. In FRR (`vtysh`) each line but the last runs
   as it arrives, and you press Enter for the last. SR Linux (`sr_cli`) holds the whole block at its
   prompt until you press Enter. A paste into a terminal that is just opening waits a moment for the
   shell to start.
6. **Live captures**: click a link on the topology (or right-click it, *Capture on this link*) and the
   PYITE UI's capture panel opens below the map: packets as they arrive, the same filters and side picker,
   **Stop**. Each link you capture opens as another tab there. A capture stops when you press Stop,
   change its filter or close the topology. **.pcap** asks where to save the file (Downloads by default),
   records for the seconds you set, then opens it in Wireshark if Wireshark is installed; the Flows
   panel's history `.pcap` link saves the same way. **⇩ Export these packets** saves exactly what the
   capture showed. **▶ Wireshark** watches the chosen end live in Wireshark on your computer: VS Code runs
   containerlab's capture of that interface on the server, over the server's SSH (Lima's too), and pipes it
   into Wireshark; close Wireshark to stop. It needs Wireshark installed (VS Code offers the download if it
   isn't) and a server reached over SSH; for a server added by URL only, it offers the command to copy.
   The topology's right-click menu on a link also has **Impair this link** (delay, jitter, loss, rate,
   corruption; not in troubleshooting labs) and **Take link down**, as in the web UI.
7. **Remote-SSH** (the server's remote button) opens `/pyite/labs` on the server, for the lab files and the
   containerlab extension.

## What is in a lab's folder

For example, `labs/routing-frr/redistribution/`
([lab format](LAB_FORMAT.md#the-topology-idclabyml)):

| File | What it is |
| --- | --- |
| `routing-redistribution-frr.clab.yml` | The topology. Any containerlab tool deploys it as it is. PYITE reads it too. |
| `routing-redistribution-frr.clab.yml.annotations.json` | Node positions, and the **Check**, **Start solved** and **Reset** buttons on the extension's canvas (a series also has **Next lab**). |
| `routing-redistribution-frr.clab.md` | The workbook as an extension **lab guide**: each Part is a step, with commands you can run on the nodes. Generated from `README.md`. |
| `lab.yaml`, `README.md`, `configs/`, `solution/` | Checks, tests, the workbook, start configs, the solution. |

A **series** (several short labs on one network) keeps one `.clab.yml` and one guide in the series'
folder: the guide has every lab of the series, one after the other.

## Set it up

1. **Rebuild the lab images** once, inside the VM, if you installed before December 2026, so the FRR
   image can start a lab from its file:

   ```bash
   limactl shell pyite -- sudo bash /pyite/scripts/install.sh
   ```

   `labctl start` tells you if you skip this step.
2. **Connect VS Code to the VM.** Install the *Remote - SSH* extension, then add Lima's SSH settings at
   the **top** of `~/.ssh/config` on the Mac (an `Include` below a `Host` block belongs to that host):

   ```text
   Include ~/.lima/pyite/ssh.config
   ```

   In VS Code: **Remote-SSH: Connect to Host…** → `lima-pyite`. The repository is at `/pyite`.
3. **Install the containerlab extension** in that remote window (*srl-labs.vscode-containerlab*, 0.28.0 or
   newer for lab guides). The VM user is already in the `clab_admins` and `docker` groups, as the
   extension needs.
4. **Open a module's or a lab's folder**, such as `/pyite/labs/routing-frr`, not all of `/pyite` (the
   extension lists every `*.clab.yml` under the folder you open, and the course has about 250).
5. **Start the PYITE agent** in a VS Code terminal and leave it running:

   ```bash
   sudo labctl agent
   ```

   It keeps PYITE's state right when the extension deploys or destroys a lab. Without it a lab
   still runs, but PYITE's history and crafted traffic don't start, and the hints don't know when the lab
   came up.

## Work through a lab

- **Deploy** from the extension (or `labctl start <lab>`, or the PYITE UI: all three deploy the same
  file). Open the topology (**Graph (TopoViewer)**) and its **Guide** tab.
- **Step through the guide.** Each Part of the workbook is a step. Router commands are written as you
  would type them: **Send** opens the router's terminal, enters its command line (`vtysh` on FRR,
  `sr_cli` on SR Linux), types the commands and leaves it again. Host commands go to the host's shell.
  Figures, animations and quizzes stay in the PYITE UI; the guide links to it. Lab guides can't fold
  text away, so "Going deeper" boxes are shown open, and answers to predictions are collected in an
  **Answers** step.
- **Check** on the canvas after each Task: it runs `labctl check` and shows which tasks pass. **Reset**
  and **Start solved** do what they do in the PYITE UI; in a series, **Next lab** moves on to the next
  lab without redeploying.
- **Capture and impair** from the extension: right-click a link to capture it in Wireshark (Edgeshark),
  or to set delay, jitter or loss on an interface (`containerlab tools netem`). PYITE's own levers
  and conditions set the same Linux netem settings, so the one applied last wins.
- **Destroy** from the extension when you're done. The agent clears PYITE's state for the lab, and the
  PYITE UI shows it stopped.

## Change a lab's topology

Edit the `.clab.yml` as you would any containerlab file (in the TopoViewer or by hand), keeping
PYITE's conventions ([lab format](LAB_FORMAT.md#the-topology-idclabyml)), then write it again so the
parts labctl works out (which FRR daemons each router runs, the kind defaults) and the guide are up
to date:

```bash
labctl clab <lab> --write
```

`labctl validate` fails a course lab whose file isn't what that command writes.

## Known gaps

- A deploy from the extension skips labctl's kernel-module check and its deploy lock: start one lab at a
  time from the extension.
- Impairments from the extension replace an interface's root qdisc. In labs with their own shaping or
  QoS (the QoS module), that changes the lab.
- `labctl agent` is started by hand; it is not yet a service in the VM.
- The containerlab extension's lab guide can't show figures, animations, quizzes, the viewer or
  progress: use the PYITE extension (above) or the PYITE web UI for those.
- PYITE extension, not yet: it isn't on a marketplace (the installer builds and installs it, or use the nightly's `.vsix`, as above), and it has been
  tried on macOS with VS Code connected to the Lima VM over Remote-SSH. A local window and Windows haven't
  been tried yet: on Windows the installer builds and installs it, but nobody has used it there.
