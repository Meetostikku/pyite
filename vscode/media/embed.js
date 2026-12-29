// Runs after the web UI's app.js in the pages VS Code shows from index.html: the same page as the
// browser's, with the header hidden (VS Code has the lab's buttons; the topology shows a bar of them) and one panel:
//  - page "workbook": the workbook alone (the "read" preset);
//  - page "topology": the live topology alone (nodes, links, their state).
// It changes the page only through the UI's hook API, window.pyite.hooks (labctl/ui/hooks.js, ADR-0012):
//  - chooseLayout: the page's one panel, not the browser's saved layout;
//  - onTerminal/onNodeOpen: a node's terminal is a VS Code terminal, and so is a paste button's;
//  - placePanel: the Topology panel a show card needs opens beside the workbook, not as a tab over it;
//    a capture (cap:<link>) opens below the map, as in the web UI, several of them as tabs.
"use strict";
(function () {
  const hooks = window.pyite && window.pyite.hooks;
  if (!hooks || hooks.version !== 1) {
    console.warn("PYITE: this server's UI has no hook API (version 1); showing its full layout");
    return;
  }
  const page = PYITE_HOST.page;
  document.body.classList.add("pyite-vscode", "pyite-" + page);
  // A lab opened from VS Code opens as picked: the web UI would swap an FRR version for the original (or
  // back) to match the lab mode, but the tree already lists what that mode shows.
  hooks.labState.openAsPicked(PYITE_HOST.hash);
  PYITE_HOST.beforeHash = id => hooks.labState.openAsPicked(id);

  hooks.layoutPreset("vscodeTopology", dv => {
    const p = dv.addPanel({id: "topology", component: "topology", title: "Topology"});
    // the map needs no tab of its own (VS Code's tab names it); captures below it keep theirs
    try { p.group.header.hidden = true; } catch (e) { /* older dockview */ }
  });
  hooks.chooseLayout(l => page === "topology" && l.type !== "reading" ? "vscodeTopology" : "read");

  // Adding a panel beside or below the workbook splits its group: dockview moves the lesson's DOM and its
  // scroll position resets to the top (Gitea #734). Keep every scrolled element's position across it.
  const keepScroll = fn => {
    const saved = [...document.querySelectorAll("*")].filter(el => el.scrollTop > 0).map(el => [el, el.scrollTop]);
    const r = fn();
    const put = () => saved.forEach(([el, top]) => { if (el.isConnected && el.scrollTop !== top) el.scrollTop = top; });
    put(); requestAnimationFrame(put); setTimeout(put, 50); setTimeout(put, 250);
    return r;
  };
  const BELOW = id => ["checks", "tests", "flows", "ipam"].includes(id) || String(id).startsWith("node:");
  hooks.placePanel(({id, component, title, params, dv}, open) => {
    if (id === "topology" && dv && !dv.getPanel("topology") && dv.getPanel("workbook")) {
      const p = keepScroll(() => dv.addPanel({id, component, title, params, position: {referencePanel: "workbook", direction: "right"}}));
      try { p.group.api.setSize({width: Math.round(innerWidth * 0.45)}); } catch (e) { /* older dockview */ }
      return p;
    }
    // Checks, Tests, Flows, IPAM and node windows open below the lesson, as tabs of one group (Gitea #739)
    if (BELOW(id) && dv && !dv.getPanel(id) && dv.getPanel("workbook")) {
      const near = dv.panels.find(x => x.id !== id && BELOW(x.id));
      const p = keepScroll(() => dv.addPanel({id, component, title, params,
        position: near ? {referencePanel: near.id, direction: "within"} : {referencePanel: "workbook", direction: "below"}}));
      if (!near) try { p.group.api.setSize({height: Math.round(innerHeight * 0.4)}); } catch (e) { /* older dockview */ }
      return p;
    }
    return keepScroll(open);
  });
  // Check from VS Code's title bar: the web UI's Checks panel, below the workbook, runs them. Its results,
  // hints and "n/total tasks" show here and the workbook's task marks update (Gitea #717).
  PYITE_HOST.runChecks = function () {
    const st = hooks.labState.get();
    if (!st || !st.id) return;
    hooks.panels.open("checks");
    let tries = 0;
    const go = () => {
      const b = [...document.querySelectorAll("button.go")].find(x => /^Run (checks|again)$/.test(x.textContent.trim()));
      if (b) return b.click();
      if (++tries < 40) setTimeout(go, 100);
    };
    go();
  };
  // The Checks panel's "Next lab ▶": VS Code's Next lab (the series moves on; other running labs keep
  // running, as the title bar's does), not the web UI's dialog about them (Gitea #720).
  hooks.onNextLab(() => PYITE_HOST.post({t: "nextLab"}));
  // The topology's lab bar (Gitea #741): Start · Start solved · Reset · Stop, over the map. Each button
  // follows the web UI's own (hidden) header button: enabled, named ("Move here", "Stopping…") and titled
  // the way app.js's updateState sets them. A click runs VS Code's command, which asks before Reset and
  // Stop and closes the lab's terminals first. While the lab is stopped, a banner over the map says so.
  if (page === "topology") {
    const css = document.createElement("style");
    css.textContent = `.pyite-labbar { display: flex; align-items: center; gap: 8px; padding: 4px 10px; flex: none;
        border-bottom: 1px solid var(--line); background: var(--panel); }
      .pyite-labbar .state { margin-right: auto; }
      .pyite-labbar button[disabled] { opacity: .45; }
      .pyite-notrunning { position: fixed; left: 50%; top: 52px; transform: translateX(-50%); z-index: 50;
        display: flex; align-items: center; gap: 12px; padding: 8px 14px; border: 1px solid var(--line);
        border-radius: 8px; background: var(--panel); box-shadow: 0 4px 18px rgba(0,0,0,.25); }
      .pyite-notrunning[hidden] { display: none; }
      body.reading .pyite-labbar, body.reading .pyite-notrunning { display: none; }`;
    document.head.appendChild(css);
    const app = document.querySelector(".app");
    const bar = document.createElement("div");
    bar.className = "pyite-labbar";
    bar.innerHTML = `<span class="pill state">—</span>
      <button data-act="start" class="primary">Start</button>
      <button data-act="startSolved">Start solved</button>
      <button data-act="reset">Reset</button>
      <button data-act="stop">Stop</button>`;
    const banner = document.createElement("div");
    banner.className = "pyite-notrunning"; banner.hidden = true;
    banner.innerHTML = `<span class="msg">Not running</span><button class="primary" data-act="start">Start</button>`;
    if (app) { app.insertBefore(bar, app.firstChild); document.body.appendChild(banner); }
    const act = e => { const b = e.target.closest("button[data-act]"); if (b && !b.disabled) PYITE_HOST.post({t: "labAction", action: b.dataset.act}); };
    bar.addEventListener("click", act); banner.addEventListener("click", act);
    const sync = s => {
      if (!s) return;
      for (const b of document.querySelectorAll(".pyite-labbar button, .pyite-notrunning button")) {
        const src = s.buttons[b.dataset.act]; if (!src) continue;
        b.disabled = src.disabled; b.textContent = src.text; b.title = src.title;
      }
      const txt = s.state.text;
      const pill = bar.querySelector(".state"); pill.textContent = txt || "—"; pill.className = s.state.className + " state";
      banner.hidden = !s.id || s.running || s.type === "reading" || !txt || txt === "—";
      banner.querySelector(".msg").textContent = /^series at/.test(txt) ? `The series is running at lab ${txt.replace(/^series at lab /, "")}`
        : /…/.test(txt) ? txt[0].toUpperCase() + txt.slice(1) : "Not running";
    };
    hooks.labState.subscribe(sync);
    sync(hooks.labState.get());
  }

  // A capture panel's ".pcap" sets window.location to the file (a download in a browser): in VS Code it
  // goes to the Save dialog instead, and to Wireshark if it's installed (Gitea #738).
  hooks.onDownload(({url, name, seconds}) => PYITE_HOST.download(url, name, seconds));
  // The web UI's Panels menu, from VS Code's title bar (Gitea #739): Tests, Flows and IPAM below the lesson,
  // a node's window (its views, flows and Run box; its CLI and Shell tabs open VS Code terminals), Help.
  PYITE_HOST.openTool = function (what, node) {
    let tries = 0;
    const go = () => {
      const st = hooks.labState.get();
      if (!st || !st.id) { if (++tries < 150) setTimeout(go, 100); return; }   // the lab is still loading
      if (["tests", "flows", "ipam"].includes(what)) hooks.panels.open(what);
      else if (what === "help") window.open("/help.html");
      else if (what === "node" && node) hooks.panels.openNode(node, null);
    };
    go();
  };

  // The learner (Gitea #740): the 👤 chip is hidden here, so the Checks and reading footers name the learner
  // and their "Choose who's learning" opens VS Code's picker (also the status bar's learner item).
  hooks.profile.onChoose(() => PYITE_HOST.post({t: "chooseLearner"}),
    {title: "Whose progress this is: switch in the status bar (PYITE learner)"});

  // The capture panel's Wireshark ▾ (Gitea #821): in VS Code it starts Wireshark itself, watching the chosen
  // end live (containerlab's capture over the server's SSH, piped into Wireshark here), instead of the
  // browser's popover of a link handler and a command to copy.
  hooks.onWireshark(({node, iface}) => PYITE_HOST.post({t: "wiresharkLive", node, iface}), {label: "▶ Wireshark",
    title: "Watch this end of the link live in Wireshark on this computer (VS Code starts it; close Wireshark to stop)"});

  // a node clicked on the topology, or named in the workbook: its VS Code terminal
  hooks.onTerminal((node, mode, text) => PYITE_HOST.terminal(node, mode, text));
  hooks.onNodeOpen((id, view) => view === "__shell" ? "shell" : "cli");
})();
