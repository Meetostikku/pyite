// Integration test, run inside a VS Code instance with its own profile (test/run.sh), against a PYITE
// server: the learner's flow. Open lab (topology + workbook + Start) on a single lab, read what rendered,
// answer a quiz and play a show card, Check and paste with no lab picker, then a series: Open lab and
// Next lab. Labs this test starts are stopped again at the end; labs already running are left alone.
const vscode = require("vscode");
const assert = require("assert");
const fs = require("fs");

const LAB = process.env.PYITE_TEST_LAB || "basics-ping-traceroute-frr";
const SERIES = process.env.PYITE_TEST_SERIES || "shell-first-steps-commands";
const SERVER = {name: "lima-pyite", sshHost: "lima-pyite", sshConfig: "~/.lima/pyite/ssh.config", uiPort: 8080, url: "http://127.0.0.1:8080"};
const out = [];
const say = s => { out.push(s); console.log("[pyite-test] " + s); };
const sleep = ms => new Promise(r => setTimeout(r, ms));

function waitEvent(api, pred, ms, what) {
  return new Promise((resolve, reject) => {
    const t = setTimeout(() => { d.dispose(); reject(new Error("timed out waiting for " + what)); }, ms);
    const d = api.pageEvents(e => { if (pred(e)) { clearTimeout(t); d.dispose(); resolve(e); } });
  });
}

exports.run = async function () {
  const errors = [], stopAfter = [];
  let apiRef = null, pickers = 0;
  try {
    const ext = vscode.extensions.getExtension("pyite.pyite");
    const api = apiRef = await ext.activate();
    api.pageEvents(e => { if (e.type === "log" && e.level === "error") { errors.push(e.msg); say("page error: " + e.msg); } });
    api.pageEvents(e => { if (e.type === "trace") say(`trace ${e.panel}: ${e.what}`); });
    api.pageEvents(e => { if (e.type === "boot") say(`page ${e.page} ${e.hash}: ${e.loaded ? "loaded" : "scripts run"} (visible ${e.visible})`); });
    await vscode.workspace.getConfiguration("pyite").update("servers", [SERVER], vscode.ConfigurationTarget.Global);
    await api.connect(SERVER);
    say(`connected to ${api.connection().api.base}: ${api.labs().length} labs`);
    assert.ok(api.labs().length > 100, "the lab list");
    await sleep(3000);
    const res = api.resources();
    say("resources: " + (res && res.pct ? `CPU ${res.pct.cpu}% MEM ${res.pct.mem}% disk ${res.pct.disk}%, ${res.labs.length} labs running` : JSON.stringify(res)));
    assert.ok(res && (res.pending || (res.pct && res.labs)), "the resource meter reads /api/resources");
    const showQuickPick = vscode.window.showQuickPick;   // from here on, no action may ask which lab
    try { vscode.window.showQuickPick = (...a) => { pickers++; say("a picker opened: " + JSON.stringify(a[1] || {})); return Promise.resolve(undefined); }; }
    catch { say("(cannot watch for pickers)"); }

    const lab = async id => (await api.connection().api.get("/labs")).find(l => l.id === id);
    const up = (await api.connection().api.get("/labs")).filter(l => l.running).map(l => l.id);
    const hidden = up.filter(id => !api.labs().some(l => l.id === id));
    say(`running: ${up.join(", ") || "none"}; hidden from the tree: ${hidden.join(", ") || "none"}`);
    assert.deepStrictEqual(hidden, [], "every running lab is in the Labs tree");
    const series = async id => api.connection().api.get(`/labs/${id}`);

    // ---- a single lab: Open lab
    const before = await lab(LAB);
    if (!before.running) stopAfter.push(LAB);
    const topo = waitEvent(api, e => e.type === "report" && e.page === "topology", 90000, "the topology");
    const wb = waitEvent(api, e => e.type === "report" && e.page === "workbook", 90000, "the workbook");
    await vscode.commands.executeCommand("pyite.openLab", LAB);   // opening never starts it (Gitea #741)
    let r = await topo;
    say("topology: " + JSON.stringify(r.stats));
    assert.ok(r.stats.topology > 0, "the topology draws");
    const bar = async click => { const w = waitEvent(api, e => e.type === "probe" && e.what === "labbar", 10000, "the lab bar"); api.probe("topology", "labbar", click ? {click} : undefined); return w; };
    if (!before.running) {
      await sleep(1500);
      assert.ok(!(await lab(LAB)).running, "Open lab doesn't start the lab");
      const b0 = await bar();
      say("lab bar, stopped: " + JSON.stringify(b0));
      assert.ok(b0.banner, "the topology says the lab isn't running");
      assert.ok(b0.buttons.find(b => b.act === "start" && !b.disabled) && b0.buttons.find(b => b.act === "stop" && b.disabled), "Start on, Stop off");
      await bar("start");   // the bar's Start: VS Code's command, with its progress
      for (let t = 0; t < 120 && !(await lab(LAB)).running; t++) await sleep(2000);
      assert.ok((await lab(LAB)).running, "the bar's Start started the lab");
      let b1;   // the bar follows: the page polls while the job runs, and VS Code refreshes it when the job is done
      for (let t = 0; t < 30; t++) { b1 = await bar(); if (b1.buttons.find(b => b.act === "stop" && !b.disabled)) break; await sleep(2000); }
      say("lab bar, running: " + JSON.stringify(b1));
      assert.ok(!b1.banner && b1.buttons.find(b => b.act === "start" && b.disabled) && b1.buttons.find(b => b.act === "stop" && !b.disabled), "the bar follows the start");
    }

    // ---- the resource meter (Gitea #809): its hover card's bars, and a click opens the Resources view
    await sleep(11000);   // a reading with the lab running
    await vscode.commands.executeCommand("pyite.resources");
    await sleep(4000);
    const ru = api.resourcesUi();
    const strip = h => String(h).replace(/<[^>]+>/g, " ").replace(/\s+/g, " ").trim();
    say(`resource meter: ${ru.text}; hover card: ${JSON.stringify(ru.tooltip.slice(0, 600))}`);
    say(`Resources view shown ${ru.viewShown}: ${strip(ru.viewHtml).slice(0, 500)}`);
    assert.ok(/[█▏▎▍▌▋▊▉▁]/.test(ru.tooltip) && !/░/.test(ru.tooltip) && /Running lab/.test(ru.tooltip), "the hover card has bars and the running lab");
    assert.ok(ru.viewShown && /class="fill/.test(ru.viewHtml) && /Running labs/.test(ru.viewHtml), "the click opens the Resources view with its bars");
    r = await wb;
    say("workbook: " + JSON.stringify(r.stats));
    assert.ok(r.stats.workbookPanels >= 1 && r.stats.headings > 3, "workbook text");
    assert.ok(r.stats.figures > 0 && r.stats.svg > 0, "figures");
    assert.ok(r.stats.showCards > 0 && r.stats.quizzes > 0 && r.stats.pasteButtons > 0, "show cards, quizzes, paste buttons");
    assert.ok((await lab(LAB)).running, "Open lab started the lab");
    say("Open lab: topology, workbook, running");

    let ev = waitEvent(api, e => e.type === "probe" && !e.what, 30000, "the workbook probe");
    api.probe("workbook");
    const pr = await ev;
    say("quiz and show card: " + JSON.stringify(pr));
    assert.ok(pr.quizChoice && pr.showButton && pr.showChanged, "a quiz answers and a show card plays");

    // ---- a live capture below the map: lines arrive as they happen, Stop cancels the request (Gitea #738)
    const n0 = api.streams("/capture");
    ev = waitEvent(api, e => e.type === "probe" && e.what === "capture", 20000, "the capture");
    api.probe("topology", "capture");
    const cs = await ev;
    say("capture: " + JSON.stringify(cs));
    assert.ok(cs.started, "a capture starts below the map");
    assert.ok(cs.dvPanels.includes("cap:" + cs.link) && cs.tabBars === 1, "the capture is a tab below the map, which has no tab bar");
    await sleep(3000);
    await api.connection().api.post(`/labs/${LAB}/exec`, {node: "client", cmd: "ping -c 4 -i 0.3 192.168.1.1", shell: true}, 30000);
    await sleep(3000);
    const during = api.streams("/capture");
    ev = waitEvent(api, e => e.type === "probe" && e.what === "capstop", 20000, "the capture's Stop");
    api.probe("topology", "capstop");
    const cp = await ev;
    await sleep(1000);
    say(`capture lines: ${cp.packets} (${cp.count}), e.g. ${JSON.stringify(cp.sample)}; capture requests open ${n0} → ${during} → ${api.streams("/capture")}`);
    assert.ok(cp.packets >= 4, "capture lines arrive while it runs");
    assert.ok(cp.stopped && during === 1 && api.streams("/capture") === 0, "Stop cancels the capture's request");

    const scroll = async what => { const w = waitEvent(api, e => e.type === "probe" && e.what === what, 10000, what); api.probe("workbook", what); return (await w).scrollTop; };
    const top0 = await scroll("scrollset");
    const c = await vscode.commands.executeCommand("pyite.check");   // no argument: the open lab
    await sleep(1000);
    const top1 = await scroll("scrollget");
    say(`lesson scroll: ${top0} before Check, ${top1} after`);
    assert.ok(top0 > 0 && Math.abs(top1 - top0) < 50, "Check keeps the lesson where it was");
    say(`check (no argument): ${c && c.ok}/${c && c.total} pass`);
    assert.ok(c && c.total > 0, "Check ran on the open lab");
    assert.ok(c.inWorkbook, "Check ran in the workbook's Checks panel");

    await sleep(12000);   // the page polls the lab's state every 10 s
    ev = waitEvent(api, e => e.type === "probe" && e.what === "paste", 30000, "a paste button");
    api.probe("workbook", "paste");
    const pp = await ev;
    await sleep(4000);
    const isNode = t => t.name === pp.node || t.name === `${pp.node} (shell)`;   // a CLI block or a shell block
    for (let i = 0; i < 30 && !vscode.window.terminals.some(isNode); i++) await sleep(500);   // a busy server is slow
    say(`paste button on ${pp.node}: terminals ${JSON.stringify(vscode.window.terminals.map(t => t.name))}`);
    assert.ok(vscode.window.terminals.some(isNode), "the paste button opens the node's terminal");
    say("workbook panels: " + JSON.stringify(pp.dvPanels));
    assert.ok((pp.dvPanels || []).includes("checks"), "the workbook shows the Checks panel");

    // ---- Open beside, then Pop out (Gitea #743): the workbook moves, and the lesson keeps its place
    const boots = [];
    const bsub = api.pageEvents(e => { if (e.type === "boot" && e.page === "workbook" && !e.loaded) boots.push(e.hash); });
    const groups = () => vscode.window.tabGroups.all.map(g => `${g.viewColumn}[${g.tabs.map(t => t.label).join(", ")}]`).join(" ");
    say(`layout before (${api.workbookWhere()}): ${groups()}`);
    await scroll("scrollset"); await sleep(800);
    const w1 = await vscode.commands.executeCommand("pyite.workbookBeside");
    await sleep(7000);
    const sc1 = await scroll("scrollget");
    say(`Open beside ${JSON.stringify(w1)}: ${groups()}; workbook loaded again ${boots.length}×; lesson at ${sc1}`);
    const w2 = await vscode.commands.executeCommand("pyite.workbookPopOut");
    await sleep(7000);
    const sc2 = await scroll("scrollget");
    say(`Pop out ${JSON.stringify(w2)}: ${groups()}; workbook loaded again ${boots.length}× in all; lesson at ${sc2}`);
    bsub.dispose();
    assert.ok(w1.where === "beside" && w2.where === "window", "Open beside and Pop out move the workbook");
    assert.ok(Math.abs(sc1 - 1500) < 50 && Math.abs(sc2 - 1500) < 50, "the lesson keeps its place across the moves");
    const topoTab = vscode.window.tabGroups.all.find(g => g.tabs.some(t => t.label.startsWith("Topology:")));
    assert.ok(topoTab && topoTab.viewColumn === 1, "the topology stays in the main window's first group");

    // ---- Stop (from VS Code, only a lab this test started) closes the lab's terminals
    if (stopAfter.includes(LAB)) {
      const warn = vscode.window.showWarningMessage;
      vscode.window.showWarningMessage = async (...a) => (a[1] && a[1].modal ? "Stop" : undefined);
      try { await vscode.commands.executeCommand("pyite.stop"); } finally { vscode.window.showWarningMessage = warn; }
      await sleep(2000);
      say(`after Stop: terminal ${pp.node} ${vscode.window.terminals.some(isNode) ? "still open" : "closed"}`);
      assert.ok(!vscode.window.terminals.some(isNode), "Stop closes the lab's terminals");
    }

    // ---- a reading lesson: just its workbook, the topology goes
    const reading = (await api.connection().api.get("/labs")).find(l => l.type === "reading");
    if (reading) {
      ev = waitEvent(api, e => e.type === "report" && e.page === "workbook" && e.hash === reading.id, 90000, "the reading");
      await vscode.commands.executeCommand("pyite.openLab", reading.id);
      await ev;
      say(`reading ${reading.id}: topology ${api.isOpen("topology") ? "still open" : "closed"}; workbook ${api.workbookWhere()}: ${groups()}`);
      assert.ok(!api.isOpen("topology"), "a reading closes the topology");
      assert.ok(api.workbookWhere() === "main", "a reading opens in the main window, even from a popped-out workbook (Gitea #743)");
    }

    // ---- a series: Open lab moves both pages, Next lab moves the topology on
    const s0 = await series(SERIES);
    if (s0.topo_up) say(`${SERIES}'s series is already up: skipping the series part`);
    else {
      stopAfter.push(SERIES);
      ev = waitEvent(api, e => e.type === "report" && e.page === "workbook" && e.hash === SERIES, 90000, "the series workbook");
      await vscode.commands.executeCommand("pyite.openLab", SERIES);
      await ev;
      assert.ok(!(await series(SERIES)).running, "Open lab doesn't start the series");
      await vscode.commands.executeCommand("pyite.start", SERIES);
      const s1 = await series(SERIES);
      say(`series: ${SERIES} running=${s1.running}`);
      assert.ok(s1.running, "Start started the series");
      const next = s1.series.labs[s1.series.step];
      ev = waitEvent(api, e => e.type === "report" && e.page === "workbook" && e.hash === next, 90000, "the next workbook");
      const nl = waitEvent(api, e => e.type === "probe" && e.what === "nextlab", 30000, "the Checks panel's Next lab");
      api.probe("workbook", "nextlab");   // the Checks panel's button: VS Code's Next lab, no dialog about other labs
      const np = await nl;
      say("Checks panel Next lab: " + JSON.stringify(np));
      assert.ok(np.clicked && !np.dialog, "the Checks panel's Next lab moves on without the web UI's dialog");
      await ev;
      const s2 = await series(next);
      say(`next lab: ${next} running=${s2.running} series_at=${s2.series_at}`);
      assert.ok(s2.running && s2.series_at === 2, "Next lab moved the series on");
      stopAfter.push(next);
    }

    try { vscode.window.showQuickPick = showQuickPick; } catch {}
    assert.strictEqual(pickers, 0, "no lab picker");
    assert.deepStrictEqual(errors, [], "no errors in the pages");
    say("PASS");
  } catch (e) {
    say("FAIL: " + (e.stack || e));
    say("tab groups: " + vscode.window.tabGroups.all.map(g => `${g.viewColumn}[${g.tabs.map(t => t.label).join(", ")}]`).join(" "));
    throw e;
  } finally {
    const a = apiRef && apiRef.connection() && apiRef.connection().api;
    for (const id of stopAfter.reverse()) {   // only labs this test started
      if (!a) break;
      const d = await a.get(`/labs/${id}`).catch(() => null);
      if (!d || !(d.running || d.topo_up)) continue;
      await a.post(`/labs/${id}/stop`, {}).catch(() => {});
      for (let i = 0; i < 60; i++) { await sleep(2000); const j = await a.get(`/labs/${id}/job`).catch(() => ({})); if (j.state !== "running") break; }
      say("stopped " + id);
    }
    if (process.env.PYITE_TEST_OUT) fs.writeFileSync(process.env.PYITE_TEST_OUT, out.join("\n") + "\n");
  }
};
