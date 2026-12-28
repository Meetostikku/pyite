# PYITE for VS Code

PYITE's network protocol labs inside VS Code: find a PYITE server (the local Lima VM, an SSH host, or one
you add), connect, and work through a lab with its workbook (figures, show cards, quizzes, live cards),
the PYITE viewer (topology, flows, levers) and node terminals, all in VS Code.

- **Servers** view: Discover finds Lima VMs and SSH hosts whose PYITE UI answers on port 8080; Add a
  server takes an SSH host and port, or a URL. Connect reaches the UI directly or through an SSH port
  forward the extension starts.
- **Labs** view: the labs by module. **Click a lab to open it**: its live topology in the main window, its
  workbook (figures, show cards, quizzes) in a window of its own (`pyite.workbook.location`). Opening never
  starts a lab: the topology has a bar with Start · Start solved · Reset · Stop (Move here for a series
  running at another lab) and says when the lab isn't running, and the tree's rows have ▶ Start, or Check
  and ■ Stop. The buttons over both act on that lab: Start, Check, Next lab, the viewer, node
  terminals, and Start solved, Apply solution, Reset and Stop under **…**. Tests opens the Tests panel below the lesson; Flows, IPAM, node windows and Help are under
  **…**. Check opens a Checks panel in
  the workbook (PASS or FAIL with hints, then Next lab). A reading opens alone in the main window and closes the topology. The workbook's title bar has
  Pop out (a window of its own) and Open beside (a split in the main window).
  Open pages come back after a VS Code restart.
- **Terminals**: click a node on the topology, or a paste button in the workbook, for a VS Code terminal
  on that node (the command is pasted; you press Enter). On a Linux host several lines are held until
  Enter; in FRR's CLI each line but the last runs as it arrives, and SR Linux's holds the block until Enter,
  both as in the web UI.
- **Live captures**: click a link on the topology for PYITE's capture panel below the map (packets as they
  arrive, Stop; one tab per link). **.pcap** saves a recording through VS Code's Save dialog and opens it in
  Wireshark if it is installed. **▶ Wireshark** watches the link live in Wireshark on this computer
  (containerlab's capture over the server's SSH, piped into it).
- **Learner** in the status bar: whose progress and lab time count; click to switch or add one. The
  Checks panel names them too.
- **Resources** in the status bar: the server's CPU and memory (amber at 75 %, red at 90 %). Hover for
  bars (the server, then each running lab); click for the live Resources view in the PYITE sidebar, with
  each lab's nodes and Stop. CI's labs are marked and can't be stopped.
- **Prerequisites**: Remote - SSH and Containerlab. Missing ones are shown on VS Code's extension page;
  nothing is installed without you pressing Install.

No telemetry, and no internet needed (only the server's narrated lesson videos stream, unless you
downloaded them into the VM). Every request goes to the PYITE server you connect to; the workbook's
libraries (marked, KaTeX and its fonts, mermaid, dockview, cytoscape, js-yaml) come from that server too,
which ships them under `labctl/ui/vendor/`, and are kept in the extension's cache.

Install: PYITE's installer builds and installs it when VS Code is found (`./vm/up.sh --vscode` from the
PYITE folder), or download `pyite.vsix` from the
[Nightly build](https://github.com/Meetostikku/pyite/releases/tag/nightly) and run
`code --install-extension pyite.vsix`. Build it yourself: `npm ci && npm run compile && npm run package`
(writes `pyite.vsix`).

License: Apache-2.0.
