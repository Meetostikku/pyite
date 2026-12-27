// Runs after the web UI's app.js in the pages VS Code shows from index.html: the same page as the
// browser's, with the header hidden (VS Code has the lab's buttons; the topology shows a bar of them) and one panel:
//  - page "workbook": the workbook alone (the "read" preset);
//  - page "topology": the live topology alone (nodes, links, their state).
// app.js is a classic script, so its function declarations are globals this can replace:
//  - restoreLayout: the page's one panel, not the browser's saved layout;
//  - openTerm/openNode: a node's terminal is a VS Code terminal. The workbook's paste button waits for
//    terms["<node>:<mode>"] and pastes into it, so that entry forwards the text to the terminal;
//  - openPanel: the Topology panel a show card needs opens beside the workbook, not as a tab over it;
//    a capture (cap:<link>) opens below the map, as in the web UI, several of them as tabs.
"use strict";
(function () {
  if (typeof applyPreset !== "function" || typeof restoreLayout !== "function" || typeof openPanel !== "function" || typeof PRESETS !== "object") {
    console.warn("PYITE: this server's app.js has no restoreLayout/applyPreset/openPanel; showing its full layout");
    return;
  }
  const page = PYITE_HOST.page;
  document.body.classList.add("pyite-vscode", "pyite-" + page);
  // A lab opened from VS Code opens as picked: the web UI would swap an FRR version for the original (or
  // back) to match the lab mode, but the tree already lists what that mode shows.
  const asPicked = id => { try { if (typeof AS_LINKED === "object" && id) AS_LINKED.add(id); } catch (e) { /* older app.js */ } };
  asPicked(PYITE_HOST.hash);
  PYITE_HOST.beforeHash = asPicked;

  PRESETS.vscodeTopology = {title: "Topology", hidden: true, build() {
    const p = dv.addPanel({id: "topology", component: "topology", title: "Topology"});
    // the map needs no tab of its own (VS Code's tab names it); captures below it keep theirs
    try { p.group.header.hidden = true; } catch (e) { /* older dockview */ }
  }};
  window.restoreLayout = function () {
    applyPreset(page === "topology" && lab && lab.type !== "reading" ? "vscodeTopology" : "read");
  };

  // Adding a panel beside or below the workbook splits its group: dockview moves the lesson's DOM and its
  // scroll position resets to the top (Gitea #734). Keep every scrolled element's position across it.
  const keepScroll = fn => {
    const saved = [...document.querySelectorAll("*")].filter(el => el.scrollTop > 0).map(el => [el, el.scrollTop]);
    const r = fn();
    const put = () => saved.forEach(([el, top]) => { if (el.isConnected && el.scrollTop !== top) el.scrollTop = top; });
    put(); requestAnimationFrame(put); setTimeout(put, 50); setTimeout(put, 250);
    return r;
  };
  const openPanel0 = window.openPanel;
  const BELOW = id => ["checks", "tests", "flows", "ipam"].includes(id) || String(id).startsWith("node:");
  window.openPanel = function (id, component, title, params) {
    if (id === "topology" && typeof dv === "object" && dv && !dv.getPanel("topology") && dv.getPanel("workbook")) {
      const p = keepScroll(() => dv.addPanel({id, component, title, params, position: {referencePanel: "workbook", direction: "right"}}));
      try { p.group.api.setSize({width: Math.round(innerWidth * 0.45)}); } catch (e) { /* older dockview */ }
      return p;
    }
    // Checks, Tests, Flows, IPAM and node windows open below the lesson, as tabs of one group (Gitea #739)
    if (BELOW(id) && typeof dv === "object" && dv && !dv.getPanel(id) && dv.getPanel("workbook")) {
      const near = dv.panels.find(x => x.id !== id && BELOW(x.id));
      const p = keepScroll(() => dv.addPanel({id, component, title, params,
        position: near ? {referencePanel: near.id, direction: "within"} : {referencePanel: "workbook", direction: "below"}}));
      if (!near) try { p.group.api.setSize({height: Math.round(innerHeight * 0.4)}); } catch (e) { /* older dockview */ }
      return p;
    }
    const args = arguments;
    return keepScroll(() => openPanel0.apply(this, args));
  };
  // Check from VS Code's title bar: the web UI's Checks panel, below the workbook, runs them. Its results,
  // hints and "n/total tasks" show here and the workbook's task marks update (Gitea #717).
  PYITE_HOST.runChecks = function () {
    if (!lab || typeof components !== "object" || !components.checks) return;
    window.openPanel("checks", "checks", "Checks", {});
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
  if (typeof nextLab === "function") window.nextLab = function () { PYITE_HOST.post({t: "nextLab"}); };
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
      <button data-src="#btnStart" data-act="start" class="primary">Start</button>
      <button data-src="#btnStartSolved" data-act="startSolved">Start solved</button>
      <button data-src="#btnReset" data-act="reset">Reset</button>
      <button data-src="#btnStop" data-act="stop">Stop</button>`;
    const banner = document.createElement("div");
    banner.className = "pyite-notrunning"; banner.hidden = true;
    banner.innerHTML = `<span class="msg">Not running</span><button class="primary" data-src="#btnStart" data-act="start">Start</button>`;
    if (app) { app.insertBefore(bar, app.firstChild); document.body.appendChild(banner); }
    const act = e => { const b = e.target.closest("button[data-act]"); if (b && !b.disabled) PYITE_HOST.post({t: "labAction", action: b.dataset.act}); };
    bar.addEventListener("click", act); banner.addEventListener("click", act);
    const sync = () => {
      for (const b of document.querySelectorAll(".pyite-labbar button, .pyite-notrunning button")) {
        const src = document.querySelector(b.dataset.src); if (!src) continue;
        b.disabled = src.disabled; b.textContent = src.textContent; b.title = src.title || "";
      }
      const st = document.getElementById("state"), txt = st ? st.textContent.trim() : "";
      const pill = bar.querySelector(".state"); pill.textContent = txt || "—"; if (st) pill.className = st.className + " state";
      const up = typeof lab === "object" && lab && lab.running;
      banner.hidden = !lab || up || lab.type === "reading" || !txt || txt === "—";
      banner.querySelector(".msg").textContent = /^series at/.test(txt) ? `The series is running at lab ${txt.replace(/^series at lab /, "")}`
        : /…/.test(txt) ? txt[0].toUpperCase() + txt.slice(1) : "Not running";
    };
    const watch = ["#btnStart", "#btnStartSolved", "#btnReset", "#btnStop", "#state"].map(s => document.querySelector(s)).filter(Boolean);
    const mo = new MutationObserver(sync);
    watch.forEach(el => mo.observe(el, {attributes: true, childList: true, characterData: true, subtree: true}));
    sync();
  }

  // A capture panel's ".pcap" sets window.location to the file (a download in a browser): in VS Code it
  // goes to the Save dialog instead, and to Wireshark if it's installed (Gitea #738).
  document.addEventListener("click", e => {
    const b = e.target && e.target.closest && e.target.closest(".capbar .pcap");
    if (!b) return;
    e.preventDefault(); e.stopImmediatePropagation();
    const root = b.closest(".panel");
    if (!lab || !lab.running) return alert("Start the lab first.");
    const [node, iface] = root.querySelector(".ep").value.split("|");
    const secs = root.querySelector(".secs").value || "30";
    PYITE_HOST.download(`/api/labs/${lab.id}/capture?node=${encodeURIComponent(node)}&iface=${encodeURIComponent(iface)}&filter=${encodeURIComponent(root.querySelector(".filter").value)}&format=pcap&seconds=${encodeURIComponent(secs)}`,
      `${lab.id}-${node}-${iface}.pcap`, +secs);
  }, true);
  // The web UI's Panels menu, from VS Code's title bar (Gitea #739): Tests, Flows and IPAM below the lesson,
  // a node's window (its views, flows and Run box; its CLI and Shell tabs open VS Code terminals), Help.
  const openNode0 = window.openNode;
  PYITE_HOST.openTool = function (what, node) {
    let tries = 0;
    const go = () => {
      if (typeof lab !== "object" || !lab || !dv) { if (++tries < 150) setTimeout(go, 100); return; }   // the lab is still loading
      const T = {tests: "Tests", flows: "Flows", ipam: "IPAM"};
      if (T[what]) { const p = window.openPanel(what, what, T[what], {}); try { p && p.api.setActive(); } catch (e) { /* older dockview */ } }
      else if (what === "help") window.open("/help.html");
      else if (what === "node" && node && typeof openNode0 === "function") {
        const p = openNode0(node, null); try { p && p.api.setActive(); } catch (e) { /* older dockview */ }
      }
    };
    go();
  };
  document.addEventListener("click", e => {   // a node window's CLI / Shell tab: a VS Code terminal on the node
    const b = e.target && e.target.closest && e.target.closest('.nodepanel .views button[data-v="__cli"], .nodepanel .views button[data-v="__shell"]');
    if (!b) return;
    e.preventDefault(); e.stopImmediatePropagation();
    const h = b.closest(".nodepanel").querySelector(".nodehead h3");
    if (h) PYITE_HOST.terminal(h.textContent.trim(), b.dataset.v === "__shell" ? "shell" : "cli", "");
  }, true);

  // The learner (Gitea #740): the 👤 chip is hidden here, so the Checks and reading footers name the learner
  // and their "Choose who's learning" opens VS Code's picker (also the status bar's learner item).
  const who = () => {
    for (const f of document.querySelectorAll(".ckfoot, .readfoot")) {
      if (f.querySelector(".vsc-who")) continue;
      const m = f.querySelector(".muted");
      if (typeof PROFILE === "object" && PROFILE) {
        const s = document.createElement("span"); s.className = "vsc-who muted"; s.textContent = `👤 ${PROFILE.name} ·`; s.style.marginRight = "6px";
        s.title = "Whose progress this is: switch in the status bar (PYITE learner)"; f.insertBefore(s, f.firstChild);
      } else if (m && /Choose who's learning/.test(m.textContent)) {
        m.classList.add("vsc-who");
        m.innerHTML = m.innerHTML.replace(/Choose who's learning \(👤, top right\)/, `<a href="#" class="vsc-choose">Choose who's learning</a>`);
        const a = m.querySelector(".vsc-choose");
        if (a) a.addEventListener("click", e => { e.preventDefault(); e.stopPropagation(); PYITE_HOST.post({t: "chooseLearner"}); }, true);
      }
    }
  };
  new MutationObserver(who).observe(document.body, {childList: true, subtree: true});

  // The capture panel's Wireshark ▾ (Gitea #821): in VS Code it starts Wireshark itself, watching the chosen
  // end live (containerlab's capture over the server's SSH, piped into Wireshark here), instead of the
  // browser's popover of a link handler and a command to copy.
  const wsLabel = () => document.querySelectorAll(".capbar .wshark:not([data-vsc])").forEach(b => {
    b.dataset.vsc = "1"; b.textContent = "▶ Wireshark"; b.removeAttribute("aria-haspopup");
    b.title = "Watch this end of the link live in Wireshark on this computer (VS Code starts it; close Wireshark to stop)";
  });
  new MutationObserver(wsLabel).observe(document.body, {childList: true, subtree: true});
  document.addEventListener("click", e => {
    const b = e.target && e.target.closest && e.target.closest(".capbar .wshark");
    if (!b) return;
    e.preventDefault(); e.stopImmediatePropagation();
    const ep = b.closest(".panel") && b.closest(".panel").querySelector(".ep");
    if (!ep) return;
    const [node, iface] = ep.value.split("|");
    PYITE_HOST.post({t: "wiresharkLive", node, iface});
  }, true);

  window.openTerm = function (id, mode) {
    mode = mode || "cli";
    const key = `${id}:${mode}`;
    try {
      if (typeof terms === "object" && !terms[key]) terms[key] = {paste: text => PYITE_HOST.terminal(id, mode, text), vscode: true};
    } catch (e) { /* no terms table: the terminal opens without the text */ }
    PYITE_HOST.terminal(id, mode, "");
    return null;
  };
  window.openNode = function (id, view) {   // a node clicked on the topology, or named in the workbook
    window.openTerm(id, view === "__shell" ? "shell" : "cli");
    return null;
  };
})();
