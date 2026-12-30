// The UI's hook API: the one supported way for a page that embeds the workspace (VS Code's webviews,
// vscode/media/embed.js and host.js) to change what it does. Loaded before app.js in index.html. A host never
// replaces app.js's functions or reads its variables: it registers here, and app.js calls what it registered at
// each hook point; with nothing registered, app.js does what it always does (ADR-0012).
//
// window.pyite.hooks, version 1. The version goes up only on a breaking change: a host checks it and leaves the
// page alone when it doesn't know it. One function per hook: registering again replaces it; null removes it.
//
// What a host registers:
//   chooseLayout(fn)        fn({id, type}) -> a preset name to open the lab with, or nothing for the usual
//                           (the learner's saved layout, else Learn; Read for a reading lesson)
//   layoutPreset(name, build)  a preset of the host's own, for chooseLayout: build(dv) adds its panels to the
//                           dockview workspace. Never listed in the Layout menu.
//   placePanel(fn)          fn({id, component, title, params, anchors, dv}, open) -> the panel: where a panel opens.
//                           open() places it the usual way (beside its anchors, else below the topology);
//                           an open panel is brought to the front either way.
//   onNodeOpen(fn)          fn(id, view) -> "cli" or "shell" to open that node terminal instead of the node's
//                           window (a click on the map, a node menu), or nothing for the window
//   onTerminal(fn)          fn(node, mode, text): the host's own terminal on a node, mode "cli" or "shell", and
//                           text to paste into it ("" to only open it). It then has every node terminal: the
//                           workbook's paste buttons, Play, and a node window's CLI and Shell tabs.
//   onNextLab(fn)           fn(nextId): the Checks panel's and the workbook's Next lab ▶ (nextId may be null)
//   onDownload(fn)          fn({url, name, seconds}): a capture's ".pcap" file, saved by the host, not by the browser
//   panels.register(id, {title, module})  a panel of its own in the Labs menu (ADR-0021): module is a same-origin
//                           ES module URL whose mount(element, api) fills the panel; {} or null removes it.
//                           Installed plugins' panels (GET /api/plugins) are registered this way by app.js.
//   onWireshark(fn, {label, title})  fn({node, iface}): a capture's Wireshark button, with that label and tooltip,
//                           instead of the menu of a link handler and commands to copy
//
// What app.js answers (each works before a lab is open, and before app.js has loaded: null, [] or nothing):
//   labState.get()          {id, type, running, state: {text, className}, buttons: {start, startSolved, reset, stop}}:
//                           the lab shown and its header controls, each {disabled, text, title}
//   labState.subscribe(fn)  fn(get()) after each change of those; returns a function that unsubscribes
//   labState.refresh()      ask the server for the lab's state now, not at the next poll
//   labState.openAsPicked(id)  this lab id opens as named from now on, never swapped for its other version
//   profile.get()           the learner {id, name}, or null
//   profile.use(id)         switch to that learner (a Promise)
//   profile.onChoose(fn, {title})  the host picks the learner: progress footers name the learner (title: its
//                           tooltip) and their "Choose who's learning" is a link that calls fn()
//   panels.open(id)         open a work panel by id (checks, tests, flows, ipam), brought to the front
//   panels.openNode(id, view)  a node's window (not onNodeOpen's terminal), to the front
//   panels.openCapture(linkId) a capture panel on a link
//   panels.list()           the ids of the open panels
//   topology.links()        the map's link ids, in its order
"use strict";
window.pyite = window.pyite || {};
window.pyite.hooks = window.pyite.hooks || (function () {
  const host = {}, opts = {}, presets = {}, impl = {}, subs = new Set(), own = new Map(), ownSubs = new Set();
  let queued = false;
  const reg = name => (fn, o) => { host[name] = typeof fn === "function" ? fn : null; opts[name] = o || {}; };
  const ask = (part, fn, none) => (...a) => impl[part] && impl[part][fn] ? impl[part][fn](...a) : none();
  return {
    version: 1,
    chooseLayout: reg("chooseLayout"),
    layoutPreset(name, build) { presets[name] = typeof build === "function" ? build : null; },
    placePanel: reg("placePanel"),
    onNodeOpen: reg("onNodeOpen"),
    onTerminal: reg("onTerminal"),
    onNextLab: reg("onNextLab"),
    onDownload: reg("onDownload"),
    onWireshark: reg("onWireshark"),
    labState: {
      get: ask("labState", "get", () => null),
      subscribe(fn) { subs.add(fn); return () => { subs.delete(fn); }; },
      refresh: ask("labState", "refresh", () => {}),
      openAsPicked: ask("labState", "openAsPicked", () => {}),
    },
    profile: {
      get: ask("profile", "get", () => null),
      use: ask("profile", "use", () => Promise.resolve()),
      onChoose: reg("chooseLearner"),
    },
    panels: {
      open: ask("panels", "open", () => null),
      openNode: ask("panels", "openNode", () => null),
      openCapture: ask("panels", "openCapture", () => null),
      list: ask("panels", "list", () => []),
      register(id, spec) {
        if (spec && spec.module) own.set(String(id), {id: String(id), title: String(spec.title || id), module: String(spec.module)});
        else own.delete(String(id));
        ownSubs.forEach(fn => { try { fn(); } catch (e) { console.error("PYITE hook panels:", e); } });
      },
    },
    topology: {links: ask("topology", "links", () => [])},
    // ---- app.js's side, not for hosts
    _host: name => host[name] || null,
    _opts: name => opts[name] || {},
    _preset: name => presets[name] || null,
    _ownPanels: () => [...own.values()],
    _onOwnPanels(fn) { ownSubs.add(fn); },
    _provide(parts) { Object.assign(impl, parts); },
    _changed() {   // the lab's state changed: subscribers hear once, after the change is done
      if (queued) return;
      queued = true;
      queueMicrotask(() => {
        queued = false;
        const s = impl.labState ? impl.labState.get() : null;
        subs.forEach(fn => { try { fn(s); } catch (e) { console.error("PYITE hook labState:", e); } });
      });
    },
  };
})();
