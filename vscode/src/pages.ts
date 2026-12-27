// PYITE's own pages (the workbook and the topology in index.html, viewer.html, stage.html) in VS Code webviews. The page,
// its scripts and its styles come from the server as they are; the extension only adds media/host.js in
// front (the bridge) and, for index.html, media/embed.js after app.js. Local files are written to a
// cache folder and loaded as webview resources, the libraries under vendor/ and the fonts their CSS names too: nothing
// comes from outside hosts (Gitea #955).
import * as crypto from "crypto";
import * as cp from "child_process";
import * as fs from "fs";
import * as os from "os";
import * as nodePath from "path";
import * as vscode from "vscode";
import {Connection} from "./servers";

export type PageKind = "workbook" | "topology" | "viewer" | "stage";
const FILE: Record<PageKind, string> = {workbook: "index.html", topology: "index.html", viewer: "viewer.html", stage: "stage.html"};
const ONE_PER_KIND = new Set<PageKind>(["workbook", "topology"]);   // these move to the next lab instead of opening again

export interface PageHost {
  conn(): Connection | undefined;
  storageFor(server: string): Record<string, string>;
  store(server: string, k: string, v: string | null): void;
  terminal(labId: string, node: string, mode: string, text: string): void;
  labChanged(labId: string): void;
  nextLab(labId: string): void;
  chooseLearner(): void;
  /** The capture panel's Wireshark ▾: watch the link live in Wireshark here (Gitea #821). */
  wiresharkLive(labId: string, node: string, iface: string): void;
  /** The topology bar's Start · Start solved · Reset · Stop (Gitea #741). */
  labAction(labId: string, action: string): void;
}

export type Where = "main" | "beside" | "window";

export class Pages {
  readonly onEvent = new vscode.EventEmitter<any>();   // page reports and errors (the PYITE output; tests)
  private panels = new Map<string, vscode.WebviewPanel>();   // "<kind>:<lab>" -> its panel
  constructor(private ctx: vscode.ExtensionContext, private host: PageHost, private log: vscode.OutputChannel) {}

  private labs = new Map<vscode.WebviewPanel, string>();   // each panel's lab, as the page last said
  private lastLab: string | undefined;
  readonly onLab = new vscode.EventEmitter<string>();   // the lab of the PYITE page in front changed

  /** The lab of the PYITE page opened, moved or focused last. (Each VS Code window has an active editor of
   *  its own, so "the active panel" can be two pages at once: the most recent one is the context.) */
  currentLab(): string | undefined { return this.lastLab; }

  private setLab(panel: vscode.WebviewPanel, id: string) {
    this.labs.set(panel, id);
    this.lastLab = id;
    this.onLab.fire(id);
  }

  async open(kind: PageKind, hash: string, title: string, column?: vscode.ViewColumn, newWindow = false) {
    const conn = this.host.conn();
    if (!conn) throw new Error("Connect to a PYITE server first");
    const labId = hash.split("/")[0];
    const key = ONE_PER_KIND.has(kind) ? kind : `${kind}:${kind === "stage" ? hash : labId}`;
    const had = this.panels.get(key);
    if (had) {
      if (ONE_PER_KIND.has(kind) && this.labs.get(had) !== labId) {
        had.webview.postMessage({t: "hash", hash: labId});
        had.title = title;
        this.setLab(had, labId);
      }
      had.reveal(had.viewColumn, true);
      return had;
    }
    const panel = vscode.window.createWebviewPanel(`pyite.${kind}`, title, column ?? vscode.ViewColumn.Active, this.options());
    this.adopt(panel, kind, key, labId, conn);
    // Nothing loads before a move to a new window: a page loading as it moves can end up never running.
    const loading = () => { panel.webview.html = `<!doctype html><html><body style="font-family:sans-serif;padding:2em;color:var(--vscode-foreground)">Loading ${esc(title)} from ${esc(conn.server.name)}…</body></html>`; };
    if (!newWindow) loading();
    this.onEvent.fire({type: "trace", panel: title, what: `created in column ${panel.viewColumn}`});
    if (kind === "workbook") this.setWhere(newWindow ? "window" : column === vscode.ViewColumn.One ? "main" : "beside");
    if (newWindow) {
      // VS Code 1.85+: the active editor into a window of its own (a second monitor). Done before the
      // page loads, so the page loads once, in the window it stays in.
      try { await vscode.commands.executeCommand("workbench.action.moveEditorToNewWindow"); }
      catch (e: any) { this.log.appendLine(`moving the ${kind} to a new window: ${e.message || e}`); }
    }
    this.onEvent.fire({type: "trace", panel: title, what: `moved: column ${panel.viewColumn}, visible ${panel.visible}`});
    if (newWindow) loading();
    if (kind === "workbook") this.workbookWhere = newWindow ? "window" : "beside";
    await this.load(panel, conn, kind, hash, title);
    this.onEvent.fire({type: "trace", panel: title, what: "html set"});
    return panel;
  }

  /** A PYITE page VS Code kept from the last session (a window reload, a restart): it loads again where it
   *  is, if the server is connected; otherwise it closes, so no empty PYITE tab or window stays (Gitea #717). */
  async restore(panel: vscode.WebviewPanel, kind: PageKind, state: any) {
    const conn = this.host.conn();
    const hash = String(state?.hash || "");
    const labId = hash.split("/")[0];
    const key = ONE_PER_KIND.has(kind) ? kind : `${kind}:${kind === "stage" ? hash : labId}`;
    if (!conn || !labId || this.panels.has(key)) return panel.dispose();
    panel.webview.options = this.options();
    this.adopt(panel, kind, key, labId, conn);
    if (kind === "workbook") this.whereIsWorkbook();   // its Pop out / Open beside buttons
    await this.load(panel, conn, kind, hash, panel.title);
  }

  private options(): vscode.WebviewPanelOptions & vscode.WebviewOptions {
    return {
      enableScripts: true,
      retainContextWhenHidden: true,   // a running animation or a half-done quiz survives switching tabs
      localResourceRoots: [vscode.Uri.joinPath(this.ctx.globalStorageUri, "ui"), vscode.Uri.joinPath(this.ctx.extensionUri, "media")],
      enableFindWidget: true,
    };
  }

  private adopt(panel: vscode.WebviewPanel, kind: PageKind, key: string, labId: string, conn: Connection) {
    panel.iconPath = vscode.Uri.joinPath(this.ctx.extensionUri, "media", "pyite.svg");
    this.panels.set(key, panel);
    this.setLab(panel, labId);
    panel.onDidDispose(() => {
      if (this.panels.get(key) === panel) { this.panels.delete(key); if (key === "workbook") this.setWhere(undefined); }
      this.labs.delete(panel); this.disposed.add(panel);
      for (const c of this.streams.get(panel)?.values() || []) c();   // captures stop with their page
      this.streams.delete(panel);
    });
    panel.onDidChangeViewState(e => { if (e.webviewPanel.active) { const id = this.labs.get(panel); if (id) { this.lastLab = id; this.onLab.fire(id); } } });
    panel.webview.onDidReceiveMessage(m => this.onMessage(panel, conn, m, () => this.labs.get(panel) || labId, id => {
      if (ONE_PER_KIND.has(kind) && id && id !== this.labs.get(panel)) { this.setLab(panel, id); this.host.labChanged(id); }
    }));
  }

  private streams = new Map<vscode.WebviewPanel, Map<number, () => void>>();   // each panel's open requests
  private streamPaths = new Map<() => void, string>();
  private streamsOf(panel: vscode.WebviewPanel) {
    let m = this.streams.get(panel);
    if (!m) { m = new Map(); this.streams.set(panel, m); }
    return m;
  }

  /** A file from the server (a capture's .pcap, the history pcap): a Save dialog, then Wireshark if it's there. */
  private async download(conn: Connection, path: string, name: string, seconds: number) {
    if (!path.startsWith("/api/")) return;
    const dir = vscode.Uri.file(nodePath.join(os.homedir(), "Downloads"));
    const to = await vscode.window.showSaveDialog({defaultUri: vscode.Uri.joinPath(dir, name.replace(/[^A-Za-z0-9._-]/g, "_")),
      filters: {"Packet captures": ["pcap", "pcapng"]}, saveLabel: "Save capture"});
    if (!to) return;
    const out = fs.createWriteStream(to.fsPath);
    await vscode.window.withProgress({location: vscode.ProgressLocation.Notification, cancellable: true,
      title: `PYITE: ${seconds ? `capturing ${seconds} s into` : "saving"} ${nodePath.basename(to.fsPath)}`}, (_p, tok) =>
      new Promise<void>((resolve, reject) => {
        let status = 0;
        const cancel = conn.api.stream("GET", path, undefined, {
          head: st => { status = st; },
          data: c => { if (status === 200) out.write(c); },
          end: () => out.end(() => status === 200 ? resolve() : reject(new Error(`${name}: HTTP ${status}`))),
          error: e => { out.end(); reject(e); },
        }, (seconds + 60) * 1000);
        tok.onCancellationRequested(() => { cancel(); out.end(); reject(new Error("cancelled")); });
      }));
    const ws = await wireshark();
    if (ws) { ws(to.fsPath); vscode.window.showInformationMessage(`PYITE: saved ${to.fsPath}; opening it in Wireshark`); }
    else vscode.window.showInformationMessage(`PYITE: saved ${to.fsPath}`, "Show in folder").then(p => { if (p) vscode.commands.executeCommand("revealFileInOS", to); });
  }

  private booted = new WeakSet<vscode.WebviewPanel>();
  private disposed = new WeakSet<vscode.WebviewPanel>();

  private async load(panel: vscode.WebviewPanel, conn: Connection, kind: PageKind, hash: string, title: string, round = 0) {
    try {
      const html = await this.html(panel.webview, conn, kind, hash, vscode.Uri.joinPath(this.ctx.globalStorageUri, "ui"));
      panel.webview.html = html;
      // A page moved to a window of its own sometimes never runs (its webview is dead there). When it hasn't
      // started in 8 s: set it again; if that doesn't start either, a new panel in the same place replaces
      // it (opened first, so the window stays). Once.
      setTimeout(() => {
        if (this.disposed.has(panel) || this.booted.has(panel)) return;
        this.onEvent.fire({type: "trace", panel: title, what: `reload (visible ${panel.visible}, column ${panel.viewColumn})`});
        this.log.appendLine(`${title}: the page didn't start; loading it again`);
        panel.webview.html = html + "\n<!-- again -->";
        setTimeout(() => {
          if (this.disposed.has(panel) || this.booted.has(panel) || round > 0) return;
          this.onEvent.fire({type: "trace", panel: title, what: "new panel"});
          this.log.appendLine(`${title}: the page still didn't start; opening it again`);
          const labId = this.labs.get(panel) || hash.split("/")[0];
          const key = ONE_PER_KIND.has(kind) ? kind : `${kind}:${kind === "stage" ? hash : labId}`;
          const fresh = vscode.window.createWebviewPanel(panel.viewType, panel.title, {viewColumn: panel.viewColumn ?? vscode.ViewColumn.Active, preserveFocus: true}, this.options());
          this.adopt(fresh, kind, key, labId, conn);
          panel.dispose();
          this.load(fresh, conn, kind, labId === hash.split("/")[0] ? hash : labId, title, round + 1);
        }, 8000);
      }, 8000);
    } catch (e: any) {
      panel.webview.html = `<!doctype html><html><body style="font-family:sans-serif;padding:2em;color:var(--vscode-foreground)"><h3>Could not load ${esc(title)}</h3><pre>${esc(e.message || e)}</pre></body></html>`;
    }
  }

  /** Move the open workbook and topology to another lab (Next lab); false when none is open. */
  showLab(labId: string, title?: string) {
    let any = false;
    for (const kind of ONE_PER_KIND) {
      const p = this.panels.get(kind);
      if (!p) continue;
      any = true;
      if (this.labs.get(p) === labId) continue;
      p.webview.postMessage({t: "hash", hash: labId});
      if (title) p.title = kind === "topology" ? `Topology: ${title}` : title;
      this.setLab(p, labId);
    }
    return any;
  }

  isOpen(kind: PageKind) { return this.panels.has(kind); }

  /** How many requests the pages have open (the test: Stop cancels a capture's). */
  openStreams(match = "") {
    let n = 0;
    for (const m of this.streams.values()) for (const c of m.values()) if ((this.streamPaths.get(c) || "").includes(match)) n++;
    return n;
  }
  /** The lab the workbook page shows, if one is open. */
  workbookLab() { const p = this.panels.get("workbook"); return p ? this.labs.get(p) : undefined; }
  /** The workbook runs the checks in its own Checks panel (results, hints and progress where the learner reads). */
  /** One of the web UI's panels in the workbook, below the lesson (Gitea #739). The page may still be loading:
   *  this waits until its scripts run (it then waits for the lab itself). */
  async openTool(what: string, node = "") {
    const p = this.panels.get("workbook"); if (!p) return false;
    p.reveal(p.viewColumn, false);
    for (let t = 0; t < 100 && !this.booted.has(p) && !this.disposed.has(p); t++) await new Promise(r => setTimeout(r, 200));
    p.webview.postMessage({t: "tool", what, node});
    return true;
  }
  runChecksInWorkbook() { const p = this.panels.get("workbook"); if (p) { p.reveal(p.viewColumn, true); p.webview.postMessage({t: "check"}); } }
  /** Close a one-per-kind page (the topology, when a reading lesson opens: a reading has none). */
  close(kind: PageKind) { this.panels.get(kind)?.dispose(); }
  /** The learner changed in VS Code: the open pages use them now (Gitea #740). */
  setProfile(id: string) { for (const p of this.panels.values()) p.webview.postMessage({t: "profile", id}); }

  // ---------------------------------------------------------------- where the workbook is (Gitea #743)
  // "main": the main window's first column (a reading lesson; nothing else to show); "beside": the main
  // window's second column, next to the topology or the editor; "window": a window of its own. VS Code
  // gives an extension no way to ask which window a panel is in, so this remembers where it put it (a
  // workbook VS Code restored after a restart is taken to be where pyite.workbook.location puts one).
  private workbookWhere: Where | undefined;
  private lessonPlace: {top: number; hash: string} | undefined;   // the workbook's scroll, for one opened again
  private setWhere(w: Where | undefined) {
    this.workbookWhere = w;
    vscode.commands.executeCommand("setContext", "pyite.workbook.where", w || "");
  }
  whereIsWorkbook(): Where | undefined {
    if (!this.panels.get("workbook")) return undefined;
    if (!this.workbookWhere) this.setWhere(vscode.workspace.getConfiguration("pyite").get<string>("workbook.location") === "beside" ? "beside" : "window");
    return this.workbookWhere;
  }

  private pongs = new Map<number, () => void>();
  private pingN = 0;
  /** True when the page answers within ms (it may be loading again: give it time). */
  private alive(panel: vscode.WebviewPanel, ms: number) {
    return new Promise<boolean>(resolve => {
      const t0 = Date.now();
      const tryOnce = () => {
        const n = ++this.pingN;
        const t = setTimeout(() => { this.pongs.delete(n); if (Date.now() - t0 < ms && !this.disposed.has(panel)) tryOnce(); else resolve(false); }, 1500);
        this.pongs.set(n, () => { clearTimeout(t); resolve(true); });
        if (!this.disposed.has(panel)) panel.webview.postMessage({t: "ping", n});
      };
      tryOnce();
    });
  }
  /** After VS Code moved a page to another window: if it doesn't answer (its webview died in the move), load it again. */
  private async revive(panel: vscode.WebviewPanel, kind: PageKind, title: string) {
    if (await this.alive(panel, 10000) || this.disposed.has(panel)) return;
    const conn = this.host.conn(); if (!conn) return;
    this.onEvent.fire({type: "trace", panel: title, what: "dead after a move: loading again"});
    this.log.appendLine(`${title}: the page didn't come back after the move; loading it again`);
    await this.load(panel, conn, kind, this.labs.get(panel) || "", title);
  }

  /** Put the open workbook in the main window, beside, or in a window of its own. Within the main window it
   *  moves without loading again. Across windows VS Code's own move commands carry it (the page loads again
   *  there and goes back to where the learner was reading); if they don't, it opens again in the new place. */
  async placeWorkbook(where: Where) {
    const p = this.panels.get("workbook");
    if (!p) return undefined;
    const from = this.whereIsWorkbook();
    const col = where === "beside" ? vscode.ViewColumn.Two : vscode.ViewColumn.One;
    const sleep = (ms: number) => new Promise(r => setTimeout(r, ms));
    if (from === where) { p.reveal(where === "window" ? p.viewColumn : col, false); return {where, moved: false}; }
    let moved = false;
    if (from !== "window" && where !== "window") {   // both in the main window: one editor group to another
      p.reveal(col, false);
      moved = true;
    } else {
      const tabOf = (panel: vscode.WebviewPanel) => vscode.window.tabGroups.all.flatMap(g => g.tabs.map(t => ({g, t})))
        .find(x => x.t.input instanceof vscode.TabInputWebview && x.t.input.viewType.endsWith(panel.viewType) && x.t.label === panel.title);
      p.reveal(p.viewColumn, false);   // the move commands act on the focused window's active editor: make it the workbook
      await sleep(300);
      const before = tabOf(p);
      if (before && vscode.window.tabGroups.activeTabGroup.activeTab === before.t) {
        const topo = this.panels.get("topology"), topoBefore = topo && tabOf(topo);
        await vscode.commands.executeCommand(where === "window" ? "workbench.action.moveEditorToNewWindow" : "workbench.action.restoreEditorsToMainWindow");
        await sleep(500);
        const after = tabOf(p);
        moved = !!after && after.g !== before.g;
        if (topo && topoBefore && tabOf(topo)?.g !== topoBefore.g) topo.reveal(vscode.ViewColumn.One, true);   // the topology went instead: back
        if (moved && where !== "window") p.reveal(col, false);
        if (moved) {
          await this.revive(p, "workbook", p.title);
          // the page loaded again with its first HTML: make sure it shows the lab it shows now (Gitea #807)
          const now = this.labs.get(p);
          if (now && !this.disposed.has(p)) p.webview.postMessage({t: "hash", hash: now});
        }
      }
    }
    if (!moved) {   // open it again in the new place (the page goes back to the reader's place: lessonPlace)
      const lab = this.labs.get(p) || "", title = p.title;
      p.dispose();
      await sleep(600);   // a window of its own closes with it: make the new one after that
      const topo = this.panels.get("topology");
      if (topo) { topo.reveal(topo.viewColumn, false); await sleep(300); }   // the main window in front
      await this.open("workbook", lab, title, where === "window" ? vscode.ViewColumn.Active : col, where === "window");
    }
    this.setWhere(where);
    return {where, moved};
  }
  /** A lab was started, reset or stopped from VS Code: every page shows its state now. */
  refreshState() { for (const p of this.panels.values()) p.webview.postMessage({t: "state"}); }

  probe(kind: PageKind, what = "", extra: object = {}) {   // the integration test: answer a quiz and play a card, paste, report
    for (const [k, p] of this.panels) if (k === kind || k.startsWith(kind + ":")) p.webview.postMessage(what === "report" ? {t: "report"} : {...extra, t: "probe", what});
  }

  disposeAll() { for (const p of [...this.panels.values()]) p.dispose(); }

  private async html(webview: vscode.Webview, conn: Connection, kind: PageKind, hash: string, cache: vscode.Uri) {
    const r = await conn.api.raw("GET", "/" + FILE[kind]);
    if (r.status !== 200) throw new Error(`${FILE[kind]}: HTTP ${r.status}`);
    let page = r.body.toString("utf8");
    const nonce = crypto.randomBytes(16).toString("base64");
    const dir = vscode.Uri.joinPath(cache, slug(conn.server.name));
    fs.mkdirSync(dir.fsPath, {recursive: true});
    const isLocal = (u: string) => !/^[a-z]+:|^\/\//i.test(u);
    // A file of the page, from the server, as a webview resource. Its folders are kept (vendor/katex-0.19.1/...), so a
    // stylesheet's url(fonts/...) finds the fonts fetched next to it. A vendor/ path names one pinned release: a copy
    // already in the cache is used as it is, not fetched again.
    const fetchTo = async (name: string, search = "") => {
      const out = vscode.Uri.joinPath(dir, ...name.split("/").map(seg => seg === ".." ? "_" : seg.replace(/[^A-Za-z0-9._-]/g, "_")));
      if (name.startsWith("vendor/") && !search && fs.existsSync(out.fsPath)) return {out, body: fs.readFileSync(out.fsPath)};
      const f = await conn.api.raw("GET", "/" + name + search);
      if (f.status !== 200) throw new Error(`${name}: HTTP ${f.status}`);
      fs.mkdirSync(nodePath.dirname(out.fsPath), {recursive: true});
      fs.writeFileSync(out.fsPath, f.body);
      return {out, body: f.body};
    };
    const local = async (ref: string) => {
      const u = new URL(ref, "http://pyite.invalid/");
      const name = u.pathname.replace(/^\/+/, "");
      const {out, body} = await fetchTo(name, u.search);
      if (name.endsWith(".css")) {   // its fonts and images: only .woff2 of a font, every browser VS Code runs takes it
        const refs = new Set<string>();
        for (const m of body.toString("utf8").matchAll(/url\(\s*["']?([^"')]+)["']?\s*\)/g)) {
          if (isLocal(m[1]) && !/\.(woff|ttf|eot|otf)$/i.test(m[1].split(/[?#]/)[0])) refs.add(new URL(m[1], u).pathname.replace(/^\/+/, ""));
        }
        await Promise.all([...refs].map(r => fetchTo(r)));
      }
      return webview.asWebviewUri(out).toString() + "?" + crypto.createHash("sha1").update(body).digest("hex").slice(0, 10);
    };
    // <script src=local> and <link rel=stylesheet href=local>: replaced by cached copies
    const jobs: Promise<void>[] = [];
    const subst = new Map<string, string>();
    page.replace(/<script\b[^>]*\bsrc="([^"]+)"[^>]*><\/script>|<link\b[^>]*\bhref="([^"]+)"[^>]*>/g, (_m, s, h) => {
      const ref = s || h;
      if (ref && isLocal(ref) && !subst.has(ref)) { subst.set(ref, ""); jobs.push(local(ref).then(u => { subst.set(ref, u); })); }
      return _m;
    });
    await Promise.all(jobs);
    page = page.replace(/(<script\b[^>]*\bsrc=")([^"]+)("[^>]*>)/g, (_m, a, ref, b) => `${a.replace("<script", `<script nonce="${nonce}"`)}${subst.get(ref) || ref}${b}`);
    page = page.replace(/(<link\b[^>]*\bhref=")([^"]+)(")/g, (_m, a, ref, b) => `${a}${subst.get(ref) || ref}${b}`);
    page = page.replace(/<script>/g, `<script nonce="${nonce}">`);   // the page's own inline boot lines
    const media = (f: string) => webview.asWebviewUri(vscode.Uri.joinPath(this.ctx.extensionUri, "media", f)).toString();
    const csp = [
      "default-src 'none'",
      `script-src 'nonce-${nonce}'`,
      `style-src 'unsafe-inline' ${webview.cspSource}`,
      `font-src ${webview.cspSource} data:`,
      `img-src ${webview.cspSource} data: blob:`,
      "connect-src 'none'",
      "worker-src blob:",
      "frame-src 'none'",
      "form-action 'none'",
    ].join("; ");
    const boot = {page: kind, server: conn.server.name, hash, storage: this.host.storageFor(conn.server.name),
      place: kind === "workbook" ? this.lessonPlace : undefined};
    const head = `<meta http-equiv="Content-Security-Policy" content="${csp}">
<script type="application/json" id="pyite-boot">${JSON.stringify(boot).replace(/</g, "\\u003c")}</script>
<script nonce="${nonce}" src="${media("host.js")}"></script>
<style>body.pyite-vscode .app > header, body.pyite-vscode #drawer { display: none !important; }</style>`;
    page = page.replace(/<head>/i, `<head>\n${head}`);
    if (FILE[kind] === "index.html") page = page.replace(/<\/body>/i, `<script nonce="${nonce}" src="${media("embed.js")}"></script>\n</body>`);
    return page;
  }

  private async onMessage(panel: vscode.WebviewPanel, conn: Connection, m: any, lab: () => string, setLab: (id: string) => void) {
    const server = conn.server.name;
    switch (m && m.t) {
      case "fetch": {   // streamed: the head, then each chunk as it arrives (a live capture), then the end
        const isCheck = m.method === "POST" && /^\/api\/labs\/[^/]+\/check$/.test(String(m.path).split("?")[0]);
        const post = (x: any) => { if (!this.disposed.has(panel)) panel.webview.postMessage({id: m.id, ...x}); };
        const kept: Buffer[] = [];
        let status = 0;
        const open = this.streamsOf(panel);
        const cancel = conn.api.stream(m.method, m.path, typeof m.body === "string" ? m.body : undefined, {
          head: (st, contentType) => { status = st; post({t: "fetchHead", status: st, contentType}); },
          data: c => { if (isCheck) kept.push(c); post({t: "fetchChunk", data: c.toString("base64")}); },
          end: () => {
            open.delete(m.id); post({t: "fetchEnd"});
            if (isCheck && status === 200) {   // the page's Checks panel ran the checks: the extension logs them too
              try { this.onEvent.fire({type: "checked", lab: decodeURIComponent(String(m.path).split("/")[3]), ...JSON.parse(Buffer.concat(kept).toString("utf8"))}); } catch { /* not JSON */ }
            }
          },
          error: e => { open.delete(m.id); post({t: "fetchError", error: String(e.message || e)}); },
        }, isCheck ? 300000 : 120000);
        open.set(m.id, cancel); this.streamPaths.set(cancel, String(m.path));
        return;
      }
      case "fetchAbort": { const c = this.streamsOf(panel).get(m.id); if (c) { c(); this.streamsOf(panel).delete(m.id); } return; }   // Stop, another filter
      case "download": return void this.download(conn, String(m.path || ""), String(m.name || "pyite.pcap"), Number(m.seconds) || 0)
        .catch(e => vscode.window.showErrorMessage(`PYITE: ${e.message || e}`));
      case "log": this.log.appendLine(`[${conn.server.name} ${panel.title}] ${m.level}: ${m.msg}`); this.onEvent.fire({type: "log", panel: panel.title, ...m}); return;
      case "report": this.onEvent.fire({type: "report", panel: panel.title, ...m}); return;   // for the test; not logged (Gitea #719)
      case "probe": this.onEvent.fire({type: "probe", panel: panel.title, ...m}); return;
      case "pong": this.pongs.get(m.n)?.(); this.pongs.delete(m.n); return;
      case "place": if (panel === this.panels.get("workbook")) this.lessonPlace = {top: Number(m.top) || 0, hash: String(m.hash || "")}; return;
      case "boot": this.booted.add(panel); this.onEvent.fire({type: "boot", panel: panel.title, visible: panel.visible, ...m}); return;
      case "store": return this.host.store(server, m.k, m.v);
      case "alert": return void vscode.window.showInformationMessage(String(m.msg));
      case "terminal": return this.host.terminal(lab(), m.node, m.mode, m.text);
      case "lab": {
        const id = String(m.hash || "").split("/")[0];
        if (id) setLab(id);
        if (m.title) panel.title = (panel.viewType === "pyite.topology" ? "Topology: " : "") + String(m.title).replace(/\s*·\s*PYITE$/, "");
        return;
      }
      case "open": return this.openUrl(conn, String(m.url || ""), lab());
      case "nextLab": return this.host.nextLab(lab());
      case "chooseLearner": return this.host.chooseLearner();
      case "wiresharkLive": return this.host.wiresharkLive(lab(), String(m.node || ""), String(m.iface || ""));
      case "labAction": return this.host.labAction(lab(), String(m.action || ""));
    }
  }

  /** A window.open or a link from a page: the viewer and stage cards open in VS Code, the server's other
   *  pages in the browser (through the same address the extension uses), other sites in the browser. */
  private async openUrl(conn: Connection, url: string, lab: string) {
    if (/^https?:\/\//i.test(url)) return vscode.env.openExternal(vscode.Uri.parse(url));
    if (/^mailto:/i.test(url)) return vscode.env.openExternal(vscode.Uri.parse(url));
    const u = new URL(url || "/", "http://pyite.invalid/");
    if (u.origin !== "http://pyite.invalid") return;   // another scheme (packetflix:, javascript:): not opened
    const hash = decodeURIComponent(u.hash.slice(1));
    if (u.pathname === "/viewer.html") return this.open("viewer", hash || lab, `Viewer: ${hash || lab}`, vscode.ViewColumn.Active);
    if (u.pathname === "/stage.html") return this.open("stage", hash, `Card: ${decodeURIComponent(hash.split("/").slice(2).join("/")) || hash}`, vscode.ViewColumn.Beside);
    if ((u.pathname === "/" || u.pathname === "/index.html") && hash) return this.open("workbook", hash, `Workbook: ${hash}`);
    return vscode.env.openExternal(vscode.Uri.parse(conn.api.base + u.pathname + u.search + u.hash));
  }
}

const slug = (s: string) => s.replace(/[^A-Za-z0-9._-]/g, "_");
export const esc = (s: string) => String(s).replace(/[&<>"]/g, c => ({"&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;"}[c]!));

/** A way to open a file in Wireshark on this computer, if it's installed (macOS app, or on PATH). */
async function wireshark(): Promise<((file: string) => void) | undefined> {
  const run = (cmd: string, args: string[]) => { cp.spawn(cmd, args, {detached: true, stdio: "ignore"}).unref(); };
  if (process.platform === "darwin" && fs.existsSync("/Applications/Wireshark.app")) return f => run("open", ["-a", "Wireshark", f]);
  if (process.platform === "win32") {
    const exe = [process.env.ProgramFiles, process.env["ProgramFiles(x86)"]].filter(Boolean).map(d => `${d}\\Wireshark\\Wireshark.exe`).find(f => fs.existsSync(f));
    return exe ? f => run(exe, [f]) : undefined;
  }
  const found = cp.spawnSync("sh", ["-c", "command -v wireshark"], {encoding: "utf8"}).stdout.trim();
  return found ? f => run(found, [f]) : undefined;
}
