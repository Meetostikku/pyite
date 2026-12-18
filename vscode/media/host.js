// Runs first in every PYITE page the extension shows (workbook, viewer, stage card). PYITE's own scripts
// then run unchanged. This bridges what a webview cannot do the way a browser tab on the server can:
//  - fetch("/api/...") and the UI's other relative requests go to the extension, which makes them from
//    Node (the webview's connect-src is 'none'): the server keeps refusing cross-site browsers;
//  - localStorage is kept by the extension (a webview's own storage is new every time it opens), so the
//    learner, theme and layouts persist;
//  - window.open and links open the viewer or a stage card in VS Code, or the server's page in a browser.
"use strict";
(function () {
  const vscode = acquireVsCodeApi();
  const boot = JSON.parse(document.getElementById("pyite-boot").textContent);
  // The lab this page shows: the one it last showed, if VS Code loaded it again (a move to or from a window
  // of its own reloads the page with its first HTML), else the one it was opened with (Gitea #807)
  const startHash = (vscode.getState() || {}).hash || boot.hash;
  window.PYITE_HOST = {page: boot.page, server: boot.server, hash: startHash};
  vscode.postMessage({t: "boot", page: boot.page, hash: boot.hash});   // for the test: the page's scripts run
  addEventListener("load", () => vscode.postMessage({t: "boot", page: boot.page, hash: boot.hash, loaded: true}));

  // ---- storage
  const data = Object.assign({}, boot.storage || {});
  const storage = {
    getItem: k => Object.prototype.hasOwnProperty.call(data, k) ? data[k] : null,
    setItem: (k, v) => { data[k] = String(v); vscode.postMessage({t: "store", k, v: String(v)}); },
    removeItem: k => { delete data[k]; vscode.postMessage({t: "store", k, v: null}); },
    clear: () => { for (const k of Object.keys(data)) storage.removeItem(k); },
    key: i => Object.keys(data)[i] ?? null,
    get length() { return Object.keys(data).length; },
  };
  try { Object.defineProperty(window, "localStorage", {configurable: true, get: () => storage}); } catch (e) { console.warn("PYITE: storage bridge", e); }

  // ---- fetch
  const pending = new Map();
  let seq = 0;
  const b64 = s => { const bin = atob(s), u = new Uint8Array(bin.length); for (let i = 0; i < bin.length; i++) u[i] = bin.charCodeAt(i); return u; };
  const serverPath = url => {   // a URL the page asks for, as a path on the PYITE server, or null for another site
    const u = new URL(url, "http://pyite.invalid/");
    return u.origin === "http://pyite.invalid" ? u.pathname + u.search : null;
  };
  window.fetch = function (input, init) {
    init = init || {};
    const url = typeof input === "string" ? input : input instanceof URL ? input.href : input.url;
    const p = serverPath(url);
    if (p === null) return Promise.reject(new TypeError("PYITE in VS Code fetches only from its server: " + url));
    const sig = init.signal;
    if (sig && sig.aborted) return Promise.reject(new DOMException("aborted", "AbortError"));
    return new Promise((resolve, reject) => {
      // The extension streams the response: its head (the Response resolves then, with a body that is a
      // ReadableStream), each chunk as it arrives, then the end. A live capture reads it with getReader()
      // and stops it through its signal, which cancels the extension's request (Gitea #738).
      const id = ++seq, req = {resolve, reject, ctl: null, settled: false};
      pending.set(id, req);
      if (sig) sig.addEventListener("abort", () => {
        if (!pending.has(id)) return;
        pending.delete(id);
        vscode.postMessage({t: "fetchAbort", id});
        const err = new DOMException("aborted", "AbortError");
        if (req.ctl) { try { req.ctl.error(err); } catch (e) { /* closed */ } } else reject(err);
      });
      let body = init.body;
      if (body !== undefined && body !== null && typeof body !== "string") body = String(body);
      vscode.postMessage({t: "fetch", id, method: (init.method || "GET").toUpperCase(), path: p, body});
    });
  };
  const onFetch = m => {
    const req = pending.get(m.id);
    if (!req) return;
    if (m.t === "fetchHead") {
      const nobody = m.status === 204 || m.status === 304;
      const stream = nobody ? null : new ReadableStream({start: c => { req.ctl = c; }, cancel: () => {
        if (pending.delete(m.id)) vscode.postMessage({t: "fetchAbort", id: m.id});   // the reader gave up
      }});
      req.resolve(new Response(stream, {status: m.status, headers: {"Content-Type": m.contentType || ""}}));
      if (nobody) pending.delete(m.id);
    } else if (m.t === "fetchChunk") {
      if (req.ctl) req.ctl.enqueue(b64(m.data));
    } else if (m.t === "fetchEnd") {
      pending.delete(m.id);
      if (req.ctl) req.ctl.close();
    } else if (m.t === "fetchError") {
      pending.delete(m.id);
      const err = new TypeError(m.error || "the request failed");
      if (req.ctl) req.ctl.error(err); else req.reject(err);
    }
  };
  // a file to save (a capture's .pcap, the history pcap): VS Code's Save dialog, not a download
  PYITE_HOST.download = (url, name, seconds) => {
    const p = serverPath(url);
    if (p) vscode.postMessage({t: "download", path: p, name: name || p.split("?")[0].split("/").pop(), seconds: seconds || 0});
  };

  // ---- windows and links
  const open = url => { vscode.postMessage({t: "open", url: String(url || "")}); return null; };
  window.open = (url) => open(url);
  document.addEventListener("click", e => {
    const a = e.target && e.target.closest && e.target.closest("a[href]");
    if (!a || e.defaultPrevented) return;
    const href = a.getAttribute("href") || "";
    if (href.startsWith("#") && !a.target) return;   // in-page: the next lab, a section
    e.preventDefault();
    if (a.hasAttribute("download")) return PYITE_HOST.download(href, a.getAttribute("download") || "");
    open(href);
  }, true);
  window.alert = msg => vscode.postMessage({t: "alert", msg: String(msg)});

  // ---- terminals: the workbook's paste buttons and the viewer's node menus open VS Code terminals
  PYITE_HOST.post = m => vscode.postMessage(m);
  // the extension started, reset or stopped the lab: the page shows it now, not at its next 10 s poll
  addEventListener("message", e => { const m = e.data; if (m && m.t === "state" && typeof updateState === "function" && typeof lab === "object" && lab) updateState(); });
  PYITE_HOST.terminal = (node, mode, text) => vscode.postMessage({t: "terminal", node, mode: mode || "cli", text: text || ""});

  // ---- the lab this page shows, so the tab title and the tree follow a Next lab ▶
  const tellLab = () => {
    const hash = decodeURIComponent(location.hash.slice(1));
    vscode.setState(Object.assign({}, vscode.getState() || {}, {hash: hash || PYITE_HOST.hash}));   // VS Code keeps it: the page comes back after a reload
    vscode.postMessage({t: "lab", hash, title: document.title});
  };
  addEventListener("hashchange", tellLab);
  new MutationObserver(tellLab).observe(document.querySelector("title") || document.head, {childList: true, subtree: true, characterData: true});

  // ---- images the workbook names by a server path (docs/img/...): fetched through the bridge
  const fixImg = img => {
    const src = img.getAttribute("src") || "";
    if (!src || /^(data|blob|https?):/.test(src) || img.dataset.pyite) return;
    const p = serverPath(src);
    if (p === null) return;
    img.dataset.pyite = "1";
    fetch(p).then(r => r.ok ? r.blob() : null).then(b => { if (b) img.src = URL.createObjectURL(b); }).catch(() => {});
  };
  new MutationObserver(ms => ms.forEach(m => m.addedNodes.forEach(n => {
    if (n.nodeType !== 1) return;
    if (n.tagName === "IMG") fixImg(n); else n.querySelectorAll && n.querySelectorAll("img[src]").forEach(fixImg);
  }))).observe(document.documentElement, {childList: true, subtree: true});

  addEventListener("message", e => {
    const m = e.data || {};
    if (m.t && m.t.startsWith("fetch")) {
      onFetch(m);
    } else if (m.t === "report") {
      report();
    } else if (m.t === "probe" && m.what === "paste") {   // the integration test: a paste button
      const b = document.querySelector(".codeblock .run button"), cb = b && b.closest(".codeblock");
      if (b) b.click();
      vscode.postMessage({t: "probe", what: "paste", node: cb ? cb.dataset.node : null, buttons: document.querySelectorAll(".codeblock .run button").length,
        panels: document.querySelectorAll(".panel.md").length, hash: location.hash,
        text: (document.body.innerText || "").slice(0, 400), dvPanels: typeof dv === "object" && dv ? dv.panels.map(p => p.id) : null});
    } else if (m.t === "probe" && (m.what === "scrollset" || m.what === "scrollget")) {   // the test: the lesson's scroll
      const el = lesson();
      if (el && m.what === "scrollset") el.scrollTop = 1500;
      vscode.postMessage({t: "probe", what: m.what, scrollTop: el ? el.scrollTop : null});
    } else if (m.t === "probe" && m.what === "labbar") {   // the integration test: the topology's lab bar (Gitea #741)
      const bs = [...document.querySelectorAll(".pyite-labbar button")].map(b => ({act: b.dataset.act, text: b.textContent, disabled: b.disabled}));
      const ban = document.querySelector(".pyite-notrunning");
      if (m.click) { const b = document.querySelector(`.pyite-labbar button[data-act="${m.click}"]`); if (b && !b.disabled) b.click(); }
      vscode.postMessage({t: "probe", what: "labbar", buttons: bs, banner: !!ban && !ban.hidden, bannerText: ban ? ban.textContent : ""});
    } else if (m.t === "probe" && m.what === "capture") {   // the test: a capture on the first link, below the map
      const edge = typeof cy === "object" && cy ? cy.edges(".link")[0] : null;
      if (!edge || typeof openCapture !== "function") return vscode.postMessage({t: "probe", what: "capture", started: false});
      openCapture(edge.id());
      let tries = 0;
      const go = () => {
        const b = document.querySelector(".capbar .go");
        if (!b && ++tries < 50) return void setTimeout(go, 100);
        if (b) b.click();
        setTimeout(() => vscode.postMessage({t: "probe", what: "capture", started: !!b, link: edge.id(),
          dvPanels: dv.panels.map(p => p.id), tabBars: [...document.querySelectorAll(".dv-tabs-and-actions-container")].filter(x => x.offsetHeight > 0).length}), 500);
      };
      go();
    } else if (m.t === "probe" && m.what === "capstop") {   // the test: what arrived, then Stop
      const pk = document.querySelectorAll(".pkts details.pkt").length, count = (document.querySelector(".capbar .count") || {}).textContent;
      const sample = [...document.querySelectorAll(".pkts details.pkt summary")].slice(0, 3).map(x => x.textContent.trim());
      const st = document.querySelector(".capbar .stop"); if (st) st.click();
      setTimeout(() => vscode.postMessage({t: "probe", what: "capstop", packets: pk, count, sample,
        stopped: !!document.querySelector(".capbar .go:not([disabled])")}), 1000);
    } else if (m.t === "probe" && m.what === "nextlab") {   // the integration test: the Checks panel's Next lab ▶
      if (typeof openPanel === "function") openPanel("checks", "checks", "Checks", {});
      let tries = 0;
      const go = () => {
        const b = document.querySelector("button.nextlab");
        if (!b && ++tries < 50) return void setTimeout(go, 100);
        if (b) b.click();
        setTimeout(() => vscode.postMessage({t: "probe", what: "nextlab", clicked: !!b, dialog: !!document.querySelector(".qover")}), 1500);
      };
      go();
    } else if (m.t === "probe") {   // the integration test: answer a quiz, play a show card, report
      const card = document.querySelector(".show"), sim = card && card.querySelector('button[data-mode="sim"], button[data-mode="live"]');
      const before = card ? card.innerHTML.length : 0, choice = document.querySelector(".qz .qz-c");
      if (choice) choice.click();
      if (sim) sim.click();
      setTimeout(() => {
        const it = choice && choice.closest(".qz");
        vscode.postMessage({t: "probe", quizChoice: !!choice, quizHtmlAfter: it ? it.innerHTML.length : 0, quizClass: it ? it.className : "",
          showButton: sim ? sim.dataset.mode : null, showChanged: card ? card.innerHTML.length !== before : false, showClass: card ? card.className : ""});
      }, 3000);
    } else if (m.t === "ping") {   // the extension: is this page alive (after a move to another window)?
      vscode.postMessage({t: "pong", n: m.n});
    } else if (m.t === "profile") {   // the learner chosen in VS Code's status bar (Gitea #740)
      data["pyite-profile"] = String(m.id || "");
      if (typeof useProfile === "function") fetch("/api/profiles").then(r => r.json())
        .then(all => useProfile(all.find(p => p.id === m.id) || null)).catch(e => console.warn("PYITE: learner", e));
    } else if (m.t === "tool") {   // VS Code's title bar: Tests, Flows, IPAM, Help, a node window (Gitea #739)
      if (PYITE_HOST.openTool) PYITE_HOST.openTool(String(m.what || ""), m.node ? String(m.node) : "");
    } else if (m.t === "check") {   // Check from VS Code: the workbook's own Checks panel runs them
      if (PYITE_HOST.runChecks) PYITE_HOST.runChecks();
    } else if (m.t === "hash" && m.hash) {
      if (PYITE_HOST.beforeHash) PYITE_HOST.beforeHash(m.hash);
      location.hash = m.hash;
    }
  });
  // ---- the lesson's place (Gitea #743): a workbook moved to or from a window of its own loads again (and
  // one the extension had to open again is new); it comes back where the learner was reading, same lesson
  function lesson() {
    let el = document.querySelector(".panel.md");
    while (el && !(el.scrollHeight > el.clientHeight + 10 && getComputedStyle(el).overflowY !== "visible")) el = el.parentElement;
    return el;
  }
  if (boot.page === "workbook") {
    const st = vscode.getState() || {};
    const was = st.scroll > 0 ? {top: st.scroll, hash: st.scrollHash} : boot.place || {};
    let saveT = 0;
    document.addEventListener("scroll", e => {
      const el = lesson();
      if (!el || e.target !== el) return;
      clearTimeout(saveT);
      saveT = setTimeout(() => {
        vscode.setState(Object.assign({}, vscode.getState() || {}, {scroll: el.scrollTop, scrollHash: location.hash}));
        vscode.postMessage({t: "place", top: el.scrollTop, hash: location.hash});
      }, 300);
    }, true);
    if (was.top > 0) {   // once the lesson has drawn, if it is the same one: back to the place
      const t0 = Date.now();
      const put = () => {
        if (was.hash !== location.hash) return;
        const el = lesson(); if (el && el.scrollHeight > was.top) el.scrollTop = was.top; else if (Date.now() - t0 < 15000) setTimeout(put, 300);
      };
      setTimeout(put, 500);
    }
  }

  // ---- errors and a short report of what rendered go to the extension's PYITE output (and its tests)
  const say = (level, args) => { try { vscode.postMessage({t: "log", level, msg: args.map(a => a instanceof Error ? a.stack || a.message : typeof a === "string" ? a : JSON.stringify(a)).join(" ")}); } catch {} };
  addEventListener("error", e => say("error", [e.message + (e.filename ? ` (${e.filename.split("/").pop()}:${e.lineno})` : "")]));
  addEventListener("unhandledrejection", e => say("error", ["unhandled: ", e.reason]));
  const cerr = console.error.bind(console);
  console.error = (...a) => { say("error", a); cerr(...a); };
  const report = () => {
    const q = s => document.querySelectorAll(s).length;
    vscode.postMessage({t: "report", page: boot.page, hash: location.hash.slice(1), title: document.title, stats: {
      workbookPanels: q(".panel.md"), headings: q(".panel.md h2, .panel.md h3"), svg: q("svg"), figures: q(".figure"),
      showCards: q(".show"), stageCards: q(".show .stage, .show svg"), quizzes: q(".qz"), codeblocks: q(".codeblock"),
      pasteButtons: q(".codeblock .run button"), mermaid: q(".mermaid svg"), katex: q(".katex"), cy: q("canvas"),
      textLength: (document.body.innerText || "").length}});
  };
  // when the page has drawn (a workbook's text, a topology's canvas), or after 30 s: a busy server is slow
  const reportWhenDrawn = () => {
    const t0 = Date.now();
    const tick = () => {
      const drawn = boot.page === "workbook" ? document.querySelector(".panel.md h2, .panel.md h3, .panel.md p")
        : boot.page === "topology" ? document.querySelector("canvas") : true;
      if (drawn || Date.now() - t0 > 30000) setTimeout(report, 1500); else setTimeout(tick, 500);
    };
    setTimeout(tick, 1000);
  };
  addEventListener("load", reportWhenDrawn);
  addEventListener("hashchange", reportWhenDrawn);
  PYITE_HOST.report = report;
  if (startHash && location.hash.slice(1) !== startHash) history.replaceState(null, "", "#" + startHash);
})();
