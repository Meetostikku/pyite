// PYITE for VS Code: find a PYITE server, connect, list its labs, run them, and show their workbooks
// and the viewer with PYITE's own figures, show cards and quizzes. See docs/proposals/vscode-extension.md.
import * as vscode from "vscode";
import {Job, LabSummary} from "./api";
import {Pages} from "./pages";
import {checkPrereqs} from "./prereqs";
import {addServers, connect, Connection, discover, saveServers, Server, servers} from "./servers";
import {closeTerminals, nodeTerminal} from "./terminals";
import {ResourcePill, ResourcesView} from "./resources";
import {stopAllLive, wiresharkLive} from "./wireshark";
import {LabItem, LabsTree, ServerItem, ServersTree} from "./trees";

let conn: Connection | undefined;
let log: vscode.OutputChannel;
const LAST = "pyite.lastServer", STORE = "pyite.storage";

export async function activate(ctx: vscode.ExtensionContext) {
  const activatedAt = Date.now();
  log = vscode.window.createOutputChannel("PYITE");
  const serversTree = new ServersTree(() => conn?.server.name);
  const labsTree = new LabsTree();
  const status = vscode.window.createStatusBarItem(vscode.StatusBarAlignment.Left, 50);
  status.command = "pyite.connect";
  const setStatus = () => {
    status.text = conn ? `$(vm-running) PYITE: ${conn.server.name}` : "$(vm) PYITE";
    status.tooltip = conn ? `Connected to ${conn.server.name} (${conn.api.base})` : "Connect to a PYITE server";
    status.show();
    vscode.commands.executeCommand("setContext", "pyite.connected", !!conn);
  };
  setStatus();
  // who's learning: progress and lab time go to this learner (Gitea #740); the pages' 👤 chip is hidden
  const learner = vscode.window.createStatusBarItem("pyite.learner", vscode.StatusBarAlignment.Left, 49);
  learner.name = "PYITE learner";
  learner.command = "pyite.chooseLearner";
  let learnerNames: Record<string, string> = {};
  const showLearner = async (refetch = false) => {
    if (!conn) return learner.hide();
    const id = profile();
    if (id && (refetch || !learnerNames[id])) {
      const list = await conn.api.get<{id: string; name: string}[]>("/profiles").catch(() => []);
      learnerNames = Object.fromEntries(list.map(p => [p.id, p.name]));
    }
    const name = id ? learnerNames[id] : undefined;
    learner.text = name ? `$(person) ${name}` : "$(person) Who's learning?";
    learner.tooltip = name ? `PYITE: progress and lab time go to ${name}. Click to switch or add a learner.`
      : "PYITE: no learner chosen, so progress isn't kept. Click to choose or add one.";
    learner.backgroundColor = name ? undefined : new vscode.ThemeColor("statusBarItem.warningBackground");
    learner.show();
  };

  // ---------------------------------------------------------------- learner storage (shared with pages)
  const allStorage = (): Record<string, Record<string, string>> => ctx.globalState.get(STORE) || {};
  const storageFor = (server: string) => ({...(allStorage()[server] || {})});
  const store = (server: string, k: string, v: string | null) => {
    const all = allStorage(), s = {...(all[server] || {})};
    if (v === null) delete s[k]; else s[k] = v;
    all[server] = s;
    ctx.globalState.update(STORE, all);
    if (k === "nf-labmode") loadLabs();   // the learner switched lab versions in a page's Aa menu
    if (k === "pyite-profile" && conn && server === conn.server.name) showLearner(true);
  };
  const labMode = () => (conn && storageFor(conn.server.name)["nf-labmode"]) || "mixed";
  const profile = () => conn ? storageFor(conn.server.name)["pyite-profile"] : undefined;
  const withProfile = (b: Record<string, unknown> = {}) => profile() ? {...b, profile: profile()} : b;

  // ---------------------------------------------------------------- labs
  const details = new Map<string, any>();
  const detail = async (id: string, fresh = false) => {
    if (!conn) throw new Error("Not connected");
    if (fresh || !details.has(id)) details.set(id, await conn.api.get(`/labs/${encodeURIComponent(id)}`));
    return details.get(id);
  };
  let areaTitles: {id: string; title: string}[] | undefined;   // /api/areas: names and order, as the web UI shows them
  const loadLabs = async () => {
    if (!conn) return labsTree.set([]);
    try {
      if (!areaTitles) areaTitles = await conn.api.get<{id: string; title: string}[]>("/areas").catch(() => []);
      labsTree.set(await conn.api.get<LabSummary[]>("/labs"), labMode(), areaTitles);
    }
    catch (e: any) { vscode.window.showErrorMessage(`PYITE: could not list the labs: ${e.message}`); }
    labContext();
  };
  /** Context keys for the buttons over a PYITE page: what the lab in front can do. */
  const labContext = () => {
    const l = labsTree.byId(pages?.currentLab() || "");
    vscode.commands.executeCommand("setContext", "pyite.lab.running", !!l?.running);
    vscode.commands.executeCommand("setContext", "pyite.lab.solution", !!l?.has_solution);
    vscode.commands.executeCommand("setContext", "pyite.lab.series", !!l?.series);
    vscode.commands.executeCommand("setContext", "pyite.lab.reading", l?.type === "reading");
  };
  let poll: NodeJS.Timeout | undefined;
  const startPolling = () => { if (poll) clearInterval(poll); poll = setInterval(loadLabs, 15000); };

  // the server's resource meter in the status bar (the web UI's header pill); Stop there is the same Stop
  const resources = new ResourcePill(id => labsTree.titleOf(id), id => guard(async () => {
    if (labsTree.byId(id)) return stop(id);
    const ok = await vscode.window.showWarningMessage(`Stop ${id}? Every node in it is removed, with any changes made in it. If an agent or another learner is using it, their work there stops too.`, {modal: true}, "Stop");
    if (ok) { await conn!.api.post(`/labs/${encodeURIComponent(id)}/stop`, {}); await loadLabs(); }
  })());

  const resourcesView = new ResourcesView(resources);
  ctx.subscriptions.push(vscode.window.registerWebviewViewProvider("pyite.resourcesView", resourcesView));
  let labsView: vscode.TreeView<any> | undefined;
  const pages = new Pages(ctx, {
    conn: () => conn,
    storageFor, store,
    terminal: (labId, node, mode, text) => openTerminal(labId, node, mode, text).catch(e => vscode.window.showErrorMessage(`PYITE: ${e.message}`)),
    labChanged: id => { pages.showLab(id, labsTree.byId(id)?.title); loadLabs(); },   // the page moved to another lab
    nextLab: id => guard(() => nextLab(id))(),
    chooseLearner: () => guard(() => chooseLearner())(),
    wiresharkLive: (id, node, iface) => guard(async () => {
      if (!conn || !id || !node || !iface) return;
      const l = labsTree.byId(id);
      if (l && !l.running) return void vscode.window.showInformationMessage(`PYITE: start ${l.title} first: Wireshark watches a running lab's link.`);
      await wiresharkLive(conn.server, conn.api, id, l?.title || id, node, iface, log);
    })(),   // the Checks footer's "Choose who's learning" (Gitea #740)
    labAction: (id, action) => {   // the topology bar (Gitea #741)
      const fn = ({start: (a: any) => start(a, false), startSolved: (a: any) => start(a, true), reset, stop} as Record<string, (a: any) => Promise<unknown>>)[action];
      if (fn && id) guard(() => fn(id))();
    },   // the Checks panel's Next lab ▶: VS Code's, which doesn't ask about other labs (Gitea #720)
  }, log);

  const openTerminal = async (labId: string, node: string, mode: string, text: string) => {
    if (!conn) throw new Error("Not connected");
    const d = await detail(labId);
    const n = (d.nodes || []).find((x: any) => x.id === node);
    if (!n) throw new Error(`${node} is not in ${labId}`);
    if (!d.running && !d.topo_up) throw new Error(`${d.title} is not running: Start it first`);
    if (!conn.server.sshHost) throw new Error(`${conn.server.name} has no SSH host, so VS Code cannot open a terminal there`);
    nodeTerminal(conn.server, d.container_prefix, n, mode, text);
  };

  // ---------------------------------------------------------------- connecting
  // One connect at a time: the quiet reconnect at start-up and a Connect click must not interleave (a late
  // one would disconnect the other and leave the Labs view empty, Gitea #715).
  let connecting: Promise<void> = Promise.resolve();
  const doConnect = (s: Server) => connecting = connecting.catch(() => {}).then(async () => {
    if (conn && conn.server.name === s.name && await conn.api.alive()) { await loadLabs(); return; }
    if (conn) doDisconnect();
    await vscode.window.withProgress({location: vscode.ProgressLocation.Notification, title: `PYITE: connecting to ${s.name}`}, async () => {
      conn = await connect(s, log);
    });
    details.clear();
    await ctx.globalState.update(LAST, s.name);
    serversTree.refresh(); setStatus();
    await loadLabs(); startPolling(); resources.start(conn!.api);
    showLearner(true);
    if (!profile()) chooseLearner(true);
  });
  const doDisconnect = () => {
    pages.disposeAll();
    conn?.dispose(); conn = undefined; areaTitles = undefined;
    if (poll) clearInterval(poll);
    resources.stop();
    labsTree.set([]); serversTree.refresh(); setStatus(); learner.hide();
  };

  const chooseLearner = async (firstTime = false) => {
    if (!conn) return;
    const list = await conn.api.get<{id: string; name: string}[]>("/profiles");
    const cur = profile();
    const items = [...list.map(p => ({label: p.name, description: p.id === cur ? "current" : "", id: p.id})),
      {label: "$(add) Someone new…", description: "", id: "__new"}];
    const pick = await vscode.window.showQuickPick(items, {title: firstTime ? "PYITE: who's learning? (progress is kept per learner)" : "PYITE: who's learning?"});
    store(conn.server.name, "pyite-profile-asked", "1");   // the workbook page then doesn't ask again
    if (!pick) return;
    let id = pick.id;
    if (id === "__new") {
      const name = await vscode.window.showInputBox({prompt: "The learner's name (no password; it is kept on the PYITE server)"});
      if (!name) return;
      id = (await conn.api.post<{id: string}>("/profiles", {name})).id;
    }
    store(conn.server.name, "pyite-profile", id);
    pages.setProfile(id);   // the open pages switch now: their progress, the Checks footer
    await showLearner(true);
  };

  // ---------------------------------------------------------------- lab actions
  /** The lab an action is for, never asked: the lab clicked in the tree (an item, its tree element, or an
   *  id), else the lab of the PYITE page in front (or the last one opened), else the tree's selection. */
  const labOf = async (arg?: unknown): Promise<LabSummary | undefined> => {
    if (!conn) { vscode.window.showWarningMessage("PYITE: connect to a server first"); return; }
    if (arg instanceof LabItem) return arg.lab;
    if (arg && typeof arg === "object" && (arg as any).kind === "lab" && (arg as any).lab) return (arg as any).lab;
    if (typeof arg === "string") return labsTree.byId(arg);
    const id = pages.currentLab();
    if (id && labsTree.byId(id)) return labsTree.byId(id);
    const sel = labsView?.selection[0];
    if (sel && sel.kind === "lab") return sel.lab;
    vscode.window.showInformationMessage("PYITE: open a lab first (click it in the PYITE Labs tree).");
    return undefined;
  };

  /** Wait for a start/reset job (the server runs it in the background), showing its state. */
  const waitJob = async (lab: LabSummary, what: string) => {
    return vscode.window.withProgress({location: vscode.ProgressLocation.Notification, title: `PYITE: ${what} ${lab.title}`, cancellable: true}, async (p, cancel) => {
      const t0 = Date.now();
      for (;;) {
        if (cancel.isCancellationRequested) return;
        await new Promise(r => setTimeout(r, 2000));
        const j = await conn!.api.get<Job>(`/labs/${lab.id}/job`);
        p.report({message: `${Math.round((Date.now() - t0) / 1000)} s`});
        if (j.state === "done") { vscode.window.showInformationMessage(`PYITE: ${lab.title}: ${what} done${j.log ? ` (${j.log.split("\n").pop()})` : ""}`); return; }
        if (j.state === "error") { log.appendLine(j.log || ""); vscode.window.showErrorMessage(`PYITE: ${lab.title}: ${j.log || what + " failed"}`); return; }
      }
    });
  };
  // after a start, reset or stop: the tree, and the pages at once (they poll every 10 s; a capture or a
  // paste right after Start would otherwise find the lab "not running")
  const after = async (lab: LabSummary) => { details.delete(lab.id); pages.refreshState(); await loadLabs(); };
  const guard = (fn: (...a: any[]) => Promise<unknown>) => async (...a: any[]) => {
    try { return await fn(...a); } catch (e: any) { log.appendLine(String(e.stack || e)); vscode.window.showErrorMessage(`PYITE: ${e.message || e}`); }
  };

  const start = async (arg: any, solved: boolean) => {
    const lab = await labOf(arg); if (!lab) return;
    await conn!.api.post(`/labs/${lab.id}/start`, withProfile({solved}));
    pages.refreshState();   // the pages show "deploying…" / "stopping…" now and follow the job themselves   // other running labs keep running
    await waitJob(lab, solved ? "starting (solved)" : "starting"); await after(lab);
  };

  const check = async (arg: any) => {
    const lab = await labOf(arg); if (!lab) return;
    let r: {results: any[]};
    const inWorkbook = pages.workbookLab() === lab.id;
    if (inWorkbook) {   // the workbook's Checks panel runs them and shows the results there; this waits for them
      r = await vscode.window.withProgress({location: vscode.ProgressLocation.Window, title: `PYITE: checking ${lab.title}`}, () =>
        new Promise<any>((resolve, reject) => {
          const t = setTimeout(() => { sub.dispose(); reject(new Error(`${lab.title}: the checks gave no answer`)); }, 300000);
          const sub = pages.onEvent.event(e => { if (e.type === "checked" && e.lab === lab.id) { clearTimeout(t); sub.dispose(); resolve(e); } });
          pages.runChecksInWorkbook();
        }));
    } else {
      r = await vscode.window.withProgress({location: vscode.ProgressLocation.Notification, title: `PYITE: checking ${lab.title}`},
        () => conn!.api.post<{results: any[]}>(`/labs/${lab.id}/check`, withProfile(), 240000));
    }
    const res = r.results || [], ok = res.filter(x => x.ok).length;
    log.appendLine(`\n── Check: ${lab.title} (${ok}/${res.length} pass)`);
    for (const x of res) {
      log.appendLine(`${x.ok ? "✓" : "✗"} ${x.name}  [${x.node}]`);
      if (!x.ok && x.hint) log.appendLine(`    hint: ${x.hint}`);
      if (!x.ok && x.detail) log.appendLine(`    ${String(x.detail).split("\n").join("\n    ")}`);
    }
    const msg = `PYITE: ${lab.title}: ${ok} of ${res.length} checks pass`;
    if (inWorkbook) vscode.window.setStatusBarMessage(msg, 10000);   // the details are in the workbook
    else (ok === res.length ? vscode.window.showInformationMessage(msg, "Details") : vscode.window.showWarningMessage(msg, "Details"))
      .then(pick => { if (pick) log.show(true); });
    return {ok, total: res.length, results: res, inWorkbook};
  };

  /** The lab's node terminals end when its containers go: close them first rather than leave dead ones. */
  const closeLabTerminals = async (lab: LabSummary) => {
    const d = await detail(lab.id).catch(() => undefined);
    if (conn && d?.container_prefix) closeTerminals(conn.server, d.container_prefix);
  };

  const solve = async (arg: any) => {
    const lab = await labOf(arg); if (!lab) return;
    const ok = await vscode.window.showWarningMessage(`Apply the reference solution to ${lab.title}? (It counts as seen, not done.)`, {modal: true}, "Apply solution");
    if (!ok) return;
    const res = await conn!.api.post<any[]>(`/labs/${lab.id}/solve`, withProfile(), 240000);
    const bad = res.filter(x => x.rc);
    log.appendLine(`\n── Solution applied: ${lab.title}`);
    res.forEach(x => log.appendLine(`${x.rc ? "✗" : "✓"} ${x.node}${x.rc ? `: ${x.out}` : ""}`));
    vscode.window.showInformationMessage(`PYITE: solution applied to ${res.length - bad.length} of ${res.length} nodes`);
  };

  const reset = async (arg: any) => {
    const lab = await labOf(arg); if (!lab) return;
    const ok = await vscode.window.showWarningMessage(`Reset ${lab.title}? It goes back to where it starts: every change you made is lost.`, {modal: true}, "Reset");
    if (!ok) return;
    await closeLabTerminals(lab);
    await conn!.api.post(`/labs/${lab.id}/reset`, withProfile());
    pages.refreshState();   // the pages show "deploying…" / "stopping…" now and follow the job themselves
    await waitJob(lab, "resetting"); await after(lab);
  };

  const stop = async (arg: any) => {
    const lab = await labOf(arg); if (!lab) return;
    const ok = await vscode.window.showWarningMessage(`Stop ${lab.title}?`, {modal: true}, "Stop");
    if (!ok) return;
    await closeLabTerminals(lab);
    await conn!.api.post(`/labs/${lab.id}/stop`, withProfile());
    pages.refreshState();   // the pages show "deploying…" / "stopping…" now and follow the job themselves
    await waitJob(lab, "stopping"); await after(lab);
  };

  const nextLab = async (arg: any) => {
    const lab = await labOf(arg); if (!lab) return;
    const d = await detail(lab.id, true);
    const nid = d.series && d.series.labs && d.series.labs[d.series.step];
    if (!nid) return vscode.window.showInformationMessage(`PYITE: ${lab.title} is the last lab of its series`);
    if (d.topo_up) {   // the running topology moves on: the server applies this lab's solution on the way
      await conn!.api.post(`/labs/${nid}/start`, withProfile());
      await waitJob(labsTree.byId(nid) || {...lab, id: nid, title: nid}, "moving on to");
      pages.refreshState();
    }
    await loadLabs();
    if (!pages.showLab(nid, labsTree.byId(nid)?.title)) await openLab(nid);
  };

  /** Open lab: the topology in the main window, the workbook in its own window (or beside). Opening never
   *  starts the lab (Gitea #741): the topology's bar, the tree's ▶ and the title bar's Start do. A reading
   *  lesson is just its workbook. */
  const openLab = async (arg: any) => {
    const lab = await labOf(arg); if (!lab) return;
    if (lab.type === "reading") {   // just its workbook, in the main window; the last lab's topology goes (Gitea #717, #743)
      pages.close("topology");
      await pages.open("workbook", lab.id, lab.title, vscode.ViewColumn.One);
      await pages.placeWorkbook("main");   // the open workbook may be in a window of its own, or beside
      return;
    }
    await pages.open("topology", lab.id, `Topology: ${lab.title}`, vscode.ViewColumn.One);
    await openWorkbook(lab.id);   // last, so its window stays in front
  };

  const openWorkbook = async (arg: any) => {
    const lab = await labOf(arg); if (!lab) return;
    const where = vscode.workspace.getConfiguration("pyite").get<string>("workbook.location");
    const now = pages.whereIsWorkbook();
    await pages.open("workbook", lab.id, lab.title, where === "beside" ? vscode.ViewColumn.Beside : vscode.ViewColumn.Active, where !== "beside");
    // an open workbook stays where the learner put it (Pop out, Open beside); after a reading lesson filled
    // the main window, a lab's goes where pyite.workbook.location puts one
    if (now === "main" && lab.type !== "reading") await pages.placeWorkbook(where === "beside" ? "beside" : "window");
  };
  const openViewer = async (arg: any) => {
    const lab = await labOf(arg); if (!lab) return;
    await pages.open("viewer", lab.id, `Viewer: ${lab.title}`, vscode.ViewColumn.One);
  };

  const terminal = async (arg: any) => {
    const lab = await labOf(arg); if (!lab) return;
    const d = await detail(lab.id, true);
    type P = vscode.QuickPickItem & {node: string; mode: string};
    const pick = await vscode.window.showQuickPick<P>((d.nodes || []).flatMap((n: any): P[] => [
      {label: n.id, description: n.kind === "host" ? "Linux shell" : (n.family || n.kind) === "frr" ? "vtysh" : "CLI", node: n.id, mode: "cli"},
      ...(n.kind !== "host" ? [{label: n.id, description: "Linux shell", node: n.id, mode: "shell"}] : [])]),
      {title: `PYITE: a terminal on a node of ${lab.title}`});
    if (pick) await openTerminal(lab.id, pick.node, pick.mode, "");
  };

  // ---------------------------------------------------------------- servers
  const discoverCmd = async () => {
    const found = await vscode.window.withProgress({location: vscode.ProgressLocation.Notification, title: "PYITE: looking for servers"},
      p => discover(msg => p.report({message: msg})));
    if (!found.length) {
      const pick = await vscode.window.showInformationMessage("PYITE: no server found (Lima VMs, and SSH hosts whose PYITE UI answers on port 8080).", "Add a server");
      if (pick) await addServerCmd();
      return;
    }
    const known = new Set(servers().map(s => s.name));
    const picks = await vscode.window.showQuickPick(found.map(s => ({label: s.name, description: s.url || `ssh ${s.sshHost}`, picked: true, s,
      detail: known.has(s.name) ? "already in the list" : undefined})), {canPickMany: true, title: "PYITE: servers found: add which?"});
    if (!picks || !picks.length) return;
    await addServers(picks.map(p => p.s)); serversTree.refresh();
    if (!conn && picks.length === 1) await doConnect(picks[0].s);
  };

  const addServerCmd = async () => {
    const host = await vscode.window.showInputBox({title: "PYITE: add a server (1/2)", prompt: "SSH host: a Host from ~/.ssh/config or user@host. Or a URL that reaches the UI directly (http://…)",
      placeHolder: "lima-pyite, my-server, user@10.0.0.5, http://127.0.0.1:8080"});
    if (!host) return;
    let s: Server;
    if (/^https?:\/\//.test(host)) s = {name: host.replace(/^https?:\/\//, "").replace(/\/$/, ""), url: host.replace(/\/$/, "")};
    else {
      const port = await vscode.window.showInputBox({title: "PYITE: add a server (2/2)", prompt: "The port the PYITE UI listens on, on that host", value: "8080",
        validateInput: v => /^\d{1,5}$/.test(v) ? undefined : "a port number"});
      if (!port) return;
      s = {name: host, sshHost: host, uiPort: +port};
      if (host.startsWith("lima-")) { s.sshConfig = `~/.lima/${host.slice(5)}/ssh.config`; s.url = `http://127.0.0.1:${port}`; }
    }
    await addServers([s]); serversTree.refresh();
    await doConnect(s);
  };

  const pickServer = async (arg?: ServerItem): Promise<Server | undefined> => {
    if (arg instanceof ServerItem) return arg.server;
    const list = servers();
    if (!list.length) { await discoverCmd(); return; }
    if (list.length === 1) return list[0];
    return (await vscode.window.showQuickPick(list.map(s => ({label: s.name, description: s.url || s.sshHost, s})), {title: "PYITE: connect to"}))?.s;
  };

  const openRemote = async (arg?: ServerItem) => {
    const s = await pickServer(arg ?? (conn ? new ServerItem(conn.server, true) : undefined)); if (!s) return;
    if (!s.sshHost) return vscode.window.showWarningMessage(`PYITE: ${s.name} has no SSH host`);
    if (!vscode.extensions.getExtension("ms-vscode-remote.remote-ssh")) return checkPrereqs(true);
    const folder = vscode.workspace.getConfiguration("pyite").get<string>("remoteFolder") || "/pyite/labs";
    // Remote-SSH reads ~/.ssh/config: a Lima host needs `Include ~/.lima/<vm>/ssh.config` there (docs/VSCODE.md)
    await vscode.commands.executeCommand("vscode.openFolder", vscode.Uri.parse(`vscode-remote://ssh-remote+${s.sshHost}${folder}`), {forceNewWindow: true});
  };

  const c = (id: string, fn: (...a: any[]) => Promise<unknown>) => ctx.subscriptions.push(vscode.commands.registerCommand(id, guard(fn)));
  c("pyite.checkPrereqs", () => checkPrereqs(false));
  c("pyite.discover", discoverCmd);
  c("pyite.addServer", addServerCmd);
  c("pyite.removeServer", async (arg?: ServerItem) => {
    const s = await pickServer(arg); if (!s) return;
    if (conn?.server.name === s.name) doDisconnect();
    await saveServers(servers().filter(x => x.name !== s.name)); serversTree.refresh();
  });
  c("pyite.connect", async (arg?: ServerItem) => { const s = await pickServer(arg); if (s) await doConnect(s); });
  c("pyite.disconnect", async () => doDisconnect());
  c("pyite.openRemote", openRemote);
  c("pyite.openWebUi", async () => { if (conn) await vscode.env.openExternal(vscode.Uri.parse(conn.api.base + "/")); });
  c("pyite.refresh", async () => { details.clear(); await loadLabs(); });
  c("pyite.chooseLearner", () => chooseLearner());
  c("pyite.labMode", async () => {
    if (!conn) return;
    // an FRR-only install (installer's "FRR only", install.sh --no-srlinux): no SR Linux, so no choice
    const inst = await conn.api.get<{kinds_off?: string[]; srl_back?: string; srl_cmd?: string}>("/install").catch(() => ({} as any));
    if ((inst.kinds_off || []).includes("srl")) {
      const copy = inst.srl_cmd ? "Copy the command" : undefined;
      const msg = `PYITE: FRR only 🔒 SR Linux isn't installed on this server. ${inst.srl_back || ""} ${inst.srl_cmd || ""}`.trim();
      const pick = await (copy ? vscode.window.showInformationMessage(msg, copy) : vscode.window.showInformationMessage(msg));
      if (pick && inst.srl_cmd) await vscode.env.clipboard.writeText(inst.srl_cmd);
      return;
    }
    const cur = labMode();
    const pick = await vscode.window.showQuickPick([
      {label: "Mixed", description: cur === "mixed" ? "current" : "", detail: "Each lab once: the original, or its FRR version where there is no original", m: "mixed"},
      {label: "FRR only", description: cur === "frr" ? "current" : "", detail: "Only labs that run on FRR (no SR Linux)", m: "frr"}],
      {title: "PYITE: which lab versions to list (the same setting as the web UI's Aa menu)"});
    if (pick) store(conn.server.name, "nf-labmode", pick.m);
  });
  c("pyite.openLab", openLab);
  // the web UI's Panels menu (Gitea #739): in the workbook, below the lesson; the workbook opens if it isn't
  const tool = (what: string) => async (arg: any) => {
    const lab = await labOf(arg); if (!lab) return;
    if (what === "help") return pages.isOpen("workbook") ? pages.openTool("help") : openUrlHelp();
    if (pages.workbookLab() !== lab.id) await openWorkbook(lab.id);
    let node = "";
    if (what === "node") {
      const d = await detail(lab.id, true);
      const pick = await vscode.window.showQuickPick<vscode.QuickPickItem>((d.nodes || []).map((n: any) => ({label: String(n.id), description: n.kind})),
        {title: `PYITE: a node window in ${lab.title} (its views, flows and Run box)`});
      if (!pick) return; node = pick.label;
    }
    return pages.openTool(what, node);
  };
  const openUrlHelp = () => conn && vscode.env.openExternal(vscode.Uri.parse(`${conn.api.base}/help.html`));
  c("pyite.tests", tool("tests"));
  c("pyite.flows", tool("flows"));
  c("pyite.ipam", tool("ipam"));
  c("pyite.nodeWindow", tool("node"));
  c("pyite.help", tool("help"));
  // the workbook's title bar: its own window, or a split beside the topology or editor (Gitea #743)
  c("pyite.workbookPopOut", () => pages.placeWorkbook("window"));
  c("pyite.workbookBeside", () => pages.placeWorkbook("beside"));
  c("pyite.openWorkbook", openWorkbook);
  c("pyite.openViewer", openViewer);
  c("pyite.start", a => start(a, false));
  c("pyite.startSolved", a => start(a, true));
  c("pyite.check", check);
  c("pyite.solve", solve);
  c("pyite.reset", reset);
  c("pyite.stop", stop);
  c("pyite.nextLab", nextLab);
  c("pyite.terminal", terminal);
  c("pyite.resources", () => resources.show());

  ctx.subscriptions.push(pages.onLab.event(() => labContext()));
  ctx.subscriptions.push(log, status, resources,
    vscode.window.registerTreeDataProvider("pyite.servers", serversTree),
    labsView = vscode.window.createTreeView("pyite.labs", {treeDataProvider: labsTree, showCollapseAll: true}),
    vscode.workspace.onDidChangeConfiguration(e => { if (e.affectsConfiguration("pyite.servers")) serversTree.refresh(); }),
    {dispose: doDisconnect});

  checkPrereqs(true);
  // An editor group left empty by an earlier session (a PYITE page in a window of its own that VS Code
  // could not restore) comes back as an empty window: close those once the windows are restored (#720).
  setTimeout(() => {
    for (const g of vscode.window.tabGroups.all)
      if (!g.tabs.length && !g.isActive && vscode.window.tabGroups.all.length > 1) vscode.window.tabGroups.close(g).then(undefined, () => {});
  }, 15000);
  const api = {pageEvents: pages.onEvent.event, terminal: openTerminal, probe: (k: any, what?: string, extra?: object) => pages.probe(k, what, extra), labs: () => labsTree.labs, connection: () => conn, connect: doConnect, resources: () => resources.data,
    resourcesUi: () => ({text: resources.item.text, tooltip: (resources.item.tooltip as any)?.value ?? String(resources.item.tooltip || ""), viewShown: resourcesView.shown, viewHtml: resourcesView.lastHtml}), isOpen: (k: any) => pages.isOpen(k), workbookWhere: () => pages.whereIsWorkbook(), streams: (match?: string) => pages.openStreams(match)};
  // reconnect to the last server, quietly: a server that is down just leaves the tree empty
  const last = servers().find(s => s.name === ctx.globalState.get(LAST));
  if (last) doConnect(last).catch(e => log.appendLine(`reconnect to ${last.name}: ${e.message}`));
  // PYITE pages kept from the last session load again once the reconnect is done (or close)
  for (const kind of ["workbook", "topology", "viewer", "stage"] as const)
    ctx.subscriptions.push(vscode.window.registerWebviewPanelSerializer(`pyite.${kind}`, {
      deserializeWebviewPanel: async (panel, state) => {
        const t0 = Date.now(), at = () => `${((Date.now() - t0) / 1000).toFixed(1)} s`;
        pages.onEvent.fire({type: "trace", panel: panel.title, what: `restore: asked ${((t0 - activatedAt) / 1000).toFixed(1)} s after activation`});
        // something to see at once: the page itself waits for the reconnect (Gitea #723)
        panel.webview.html = `<!doctype html><html><body style="font-family:sans-serif;padding:2em;color:var(--vscode-foreground)">Reconnecting to the PYITE server…</body></html>`;
        await connecting.catch(() => {});
        pages.onEvent.fire({type: "trace", panel: panel.title, what: `restore: connected after ${at()}`});
        await pages.restore(panel, kind, state);
        log.appendLine(`restored ${panel.title}: asked ${((t0 - activatedAt) / 1000).toFixed(1)} s after start-up, loaded ${at()} later`);
      },
    }));
  return api;   // for the extension's integration test (test/suite.js)
}

export function deactivate() { stopAllLive(); conn?.dispose(); }
