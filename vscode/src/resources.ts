// The server's resource meter, as the web UI's header pill: CPU (30 s average) and memory in the status bar,
// amber from 75 %, red from 90 %, judged on the worst of CPU, memory, and disk once disk reaches 75 %.
// Hover for bars: the totals and each running lab. Click for the Resources view in the PYITE sidebar: the same
// bars, live, each lab's nodes, and Stop on the learner's own labs (Gitea #809; it was a dropdown).
import * as vscode from "vscode";
import {PyiteApi} from "./api";

interface Res {
  pending?: boolean;
  pct: {cpu: number; mem: number; disk: number};
  mem: {total_mb: number; used_mb: number};
  disk: {total_gb: number; used_gb: number};
  ncpu: number; size?: string; pyite_mb?: number;
  labs: {id: string; mem_mb: number; cpu: number; nodes: {node: string; kind: string; mem_mb: number; cpu: number}[]}[];
}

const mb = (n: number) => n >= 1024 ? `${(n / 1024).toFixed(1)} GB` : `${Math.round(n)} MB`;
const level = (p: number) => p >= 90 ? "red" : p >= 75 ? "amber" : "ok";

export class ResourcePill implements vscode.Disposable {
  readonly item = vscode.window.createStatusBarItem("pyite.resources", vscode.StatusBarAlignment.Left, 99);
  private timer: NodeJS.Timeout | undefined;
  private api: PyiteApi | undefined;
  data: Res | undefined;

  constructor(private title: (id: string) => string, private stopLab: (id: string) => Promise<unknown>) {
    this.item.name = "PYITE resources";
    this.item.command = "pyite.resources";
  }

  start(api: PyiteApi) {
    this.stop();
    this.api = api;
    this.item.text = "$(pulse) CPU … · MEM …";
    this.item.tooltip = "PYITE server resources: measuring…";
    this.item.show();
    const loop = () => { this.tick().finally(() => { if (this.api === api) this.timer = setTimeout(loop, 10000); }); };
    loop();
  }

  stop() {
    if (this.timer) clearTimeout(this.timer);
    this.timer = undefined; this.api = undefined; this.data = undefined;
    this.item.hide();
    this.ev?.fire();
  }

  async tick() {
    const api = this.api; if (!api) return;
    let d: Res;
    try { d = await api.get<Res>("/resources"); } catch { return; }
    if (api !== this.api) return;
    this.data = d;
    this.ev.fire();
    if (d.pending || !d.pct) { this.item.text = "$(pulse) CPU … · MEM …"; this.item.tooltip = "PYITE server resources: measuring…"; return; }
    const worst = Math.max(d.pct.cpu, d.pct.mem, d.pct.disk >= 75 ? d.pct.disk : 0);
    this.item.text = `$(pulse) CPU ${Math.round(d.pct.cpu)}% · MEM ${Math.round(d.pct.mem)}%`;
    this.item.backgroundColor = level(worst) === "red" ? new vscode.ThemeColor("statusBarItem.errorBackground")
      : level(worst) === "amber" ? new vscode.ThemeColor("statusBarItem.warningBackground") : undefined;
    const t = new vscode.MarkdownString(undefined, true);
    t.supportHtml = true;   // only for the bars' colour (VS Code keeps a span's color style)
    const row = (name: string, p: number, note: string) => `| ${name} | ${bar(p)} | ${Math.round(p)}% | ${note} |\n`;
    t.appendMarkdown(`**PYITE server** — ${d.size ? `size ${d.size} · ` : ""}${d.ncpu} CPUs · ${(d.mem.total_mb / 1024).toFixed(0)} GB\n\n`);
    t.appendMarkdown(`| | | | |\n|:--|:--|--:|:--|\n`);
    t.appendMarkdown(row("CPU", d.pct.cpu, "30 s average"));
    t.appendMarkdown(row("Memory", d.pct.mem, `${mb(d.mem.used_mb)} of ${mb(d.mem.total_mb)}`));
    if (d.pct.disk >= 75) t.appendMarkdown(row("Disk", d.pct.disk, `${d.disk.used_gb} of ${d.disk.total_gb} GB`));
    if (d.labs.length) {
      t.appendMarkdown(`\n| Running lab | memory | | CPU | |\n|:--|:--|--:|:--|--:|\n`);
      for (const L of d.labs) t.appendMarkdown(`| ${esc(this.labName(L.id))} | ${bar(100 * L.mem_mb / d.mem.total_mb)} | ${mb(L.mem_mb)} | ${bar(L.cpu)} | ${L.cpu.toFixed(1)}% |\n`);
      t.appendMarkdown(`\nA lab's bars are its share of the whole server.\n`);
    } else t.appendMarkdown(`\nNo labs running.\n`);
    t.appendMarkdown(`\nAmber from 75 %, red from 90 %. Click for the Resources view (live, with Stop).`);
    this.item.tooltip = t;
  }

  /** The click: the Resources view in the PYITE sidebar (Gitea #809), not a dropdown. */
  async show() {
    // VS Code adds a new version's views only when the window loads: after an update and Restart Extensions
    // the view isn't there yet, and its focus command doesn't exist (Gitea #816)
    const has = (await vscode.commands.getCommands(true)).includes("pyite.resourcesView.focus");
    let ok = has;
    if (has) try { await vscode.commands.executeCommand("pyite.resourcesView.focus"); } catch { ok = false; }
    if (!ok) {
      const d = this.data;
      const now = d && d.pct ? ` Now: CPU ${Math.round(d.pct.cpu)}%, memory ${Math.round(d.pct.mem)}%, ${d.labs.length} lab${d.labs.length === 1 ? "" : "s"} running.` : "";
      const pick = await vscode.window.showInformationMessage(`PYITE: the Resources view appears after VS Code reloads this window (the extension was updated).${now}`, "Reload Window");
      if (pick) await vscode.commands.executeCommand("workbench.action.reloadWindow");
      return;
    }
    await this.tick();
  }

  labName(id: string) { return id.startsWith("ci--") ? `${id} (CI's)` : this.title(id); }
  private ev = new vscode.EventEmitter<void>();
  /** Each new reading (the view redraws). */
  readonly onData = this.ev.event;
  private faster: NodeJS.Timeout | undefined;
  /** While the view is open it reads every 3 s, not 10. */
  live(on: boolean) {
    if (this.faster) clearInterval(this.faster);
    this.faster = on ? setInterval(() => { if (this.api) this.tick(); }, 3000) : undefined;
  }
  stopLabFromView(id: string) { return this.stopLab(id).then(() => this.tick()); }

  dispose() { this.stop(); this.live(false); this.item.dispose(); this.ev.dispose(); }
}

/** A ten-cell bar for a tooltip, amber from 75 %, red from 90 %. */
function bar(p: number) {
  const eighths = Math.max(0, Math.min(80, Math.round(p * 0.8)));   // ten cells of eighths: a small share still shows
  const full = Math.floor(eighths / 8), part = eighths % 8;
  // the empty part is a thin baseline (▁): a shaded block (░) drew as a solid grey square in VS Code's
  // hover, so 2 % looked nearly full (Gitea #815)
  const b = "█".repeat(full) + (part ? "▏▎▍▌▋▊▉"[part - 1] : "") + "▁".repeat(10 - full - (part ? 1 : 0));
  const c = level(p) === "red" ? "#f14c4c" : level(p) === "amber" ? "#cca700" : "";
  return c ? `<span style="color:${c};">${b}</span>` : b;
}

/** The Resources view in the PYITE sidebar: the server's bars and each running lab's, live while open. */
export class ResourcesView implements vscode.WebviewViewProvider {
  private view: vscode.WebviewView | undefined;
  /** For the integration test: whether VS Code showed the view, and what it drew last. */
  shown = false; lastHtml = "";
  constructor(private pill: ResourcePill) { pill.onData(() => this.draw()); }

  resolveWebviewView(view: vscode.WebviewView) {
    this.view = view; this.shown = true;
    view.webview.options = {enableScripts: true, localResourceRoots: []};
    view.webview.onDidReceiveMessage(m => { if (m && m.t === "stop" && typeof m.id === "string" && !m.id.startsWith("ci--")) this.pill.stopLabFromView(m.id); });
    view.onDidChangeVisibility(() => { this.pill.live(view.visible); if (view.visible) this.pill.tick(); });
    view.onDidDispose(() => { this.pill.live(false); this.view = undefined; });
    this.pill.live(view.visible);
    view.webview.html = this.page(this.body());
    this.pill.tick();
  }

  private page(first: string) {
    const nonce = Math.random().toString(36).slice(2) + Math.random().toString(36).slice(2);
    return `<!doctype html><html><head><meta charset="utf-8">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; script-src 'nonce-${nonce}'">
<style>
  body { font-size: var(--vscode-font-size); color: var(--vscode-foreground); padding: 4px 8px 10px; }
  .muted { color: var(--vscode-descriptionForeground); }
  .row { display: grid; grid-template-columns: 4.2em 1fr 3.2em; align-items: center; gap: 6px; margin: 5px 0; }
  .row .pct { text-align: right; font-variant-numeric: tabular-nums; }
  .track { height: 8px; border-radius: 4px; background: var(--vscode-editorWidget-border, rgba(128,128,128,.3)); overflow: hidden; }
  .fill { height: 100%; border-radius: 4px; background: var(--vscode-charts-green, #3fb950); }
  .fill.amber { background: var(--vscode-charts-yellow, #cca700); } .fill.red { background: var(--vscode-charts-red, #f14c4c); }
  .note { margin: 0 0 8px 4.8em; font-size: .9em; }
  h3 { font-size: 1em; margin: 12px 0 4px; font-weight: 600; }
  details { margin: 6px 0; border-top: 1px solid var(--vscode-widget-border, rgba(128,128,128,.25)); padding-top: 6px; }
  summary { cursor: pointer; display: flex; gap: 6px; align-items: center; }
  summary .name { flex: 1; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  button { font: inherit; color: var(--vscode-button-secondaryForeground); background: var(--vscode-button-secondaryBackground);
    border: none; border-radius: 2px; padding: 1px 8px; cursor: pointer; }
  button:hover { background: var(--vscode-button-secondaryHoverBackground); }
  table { width: 100%; border-collapse: collapse; margin: 4px 0 0; font-size: .92em; }
  td { padding: 1px 4px; } td.n { text-align: right; font-variant-numeric: tabular-nums; }
</style></head><body><div id="root">${first}</div>
<script nonce="${nonce}">
  const vscode = acquireVsCodeApi(); const open = new Set();
  addEventListener("message", e => {
    const m = e.data; if (!m || m.t !== "draw") return;
    document.querySelectorAll("details[open]").forEach(d => open.add(d.dataset.id));
    document.querySelectorAll("details:not([open])").forEach(d => open.delete(d.dataset.id));
    document.getElementById("root").innerHTML = m.html;
    document.querySelectorAll("details").forEach(d => { if (open.has(d.dataset.id)) d.open = true; });
  });
  document.addEventListener("click", e => {
    const b = e.target.closest("button[data-stop]"); if (!b) return;
    e.preventDefault(); vscode.postMessage({t: "stop", id: b.dataset.stop});
  });
</script></body></html>`;
  }

  private draw() { if (this.view) this.view.webview.postMessage({t: "draw", html: this.body()}); }

  private body() {
    const d = this.pill.data;
    const h = (s: string) => s.replace(/[&<>"]/g, c => ({"&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;"} as any)[c]);
    const row = (name: string, p: number, note = "") => `<div class="row"><span>${name}</span><div class="track"><div class="fill ${level(p) === "ok" ? "" : level(p)}" style="width:${Math.max(0, Math.min(100, p))}%"></div></div><span class="pct">${p < 1 && p > 0 ? p.toFixed(1) : Math.round(p)}%</span></div>${note ? `<div class="note muted">${note}</div>` : ""}`;
    let html: string;
    if (!d) html = `<div class="muted">Not connected to a PYITE server.</div>`;
    else if (d.pending || !d.pct) html = `<div class="muted">The server is measuring its resources…</div>`;
    else {
      html = `<div class="muted">${d.size ? `Size ${h(d.size)} · ` : ""}${d.ncpu} CPUs · ${(d.mem.total_mb / 1024).toFixed(0)} GB</div>`
        + row("CPU", d.pct.cpu, "30 s average")
        + row("Memory", d.pct.mem, `${mb(d.mem.used_mb)} of ${mb(d.mem.total_mb)}${d.pyite_mb != null ? ` · PYITE itself ${mb(d.pyite_mb)}` : ""}`)
        + row("Disk", d.pct.disk, `${d.disk.used_gb} of ${d.disk.total_gb} GB`);
      html += `<h3>Running labs</h3>`;
      if (!d.labs.length) html += `<div class="muted">None.</div>`;
      for (const L of [...d.labs].sort((a, b) => b.mem_mb - a.mem_mb)) {
        const ci = L.id.startsWith("ci--");
        html += `<details data-id="${h(L.id)}"><summary><span class="name" title="${h(L.id)}">${h(this.pill.labName(L.id))}</span>`
          + (ci ? `<span class="muted">CI's</span>` : `<button data-stop="${h(L.id)}" title="Stop this lab (asks first)">Stop</button>`) + `</summary>`
          + row("Memory", 100 * L.mem_mb / d.mem.total_mb, mb(L.mem_mb)) + row("CPU", L.cpu)
          + `<table>${[...L.nodes].sort((a, b) => b.mem_mb - a.mem_mb).map(n => `<tr><td>${h(n.node)}</td><td class="muted">${h(n.kind)}</td><td class="n">${mb(n.mem_mb)}</td><td class="n">${n.cpu.toFixed(1)}%</td></tr>`).join("")}</table></details>`;
      }
      html += `<div class="muted" style="margin-top:10px">Amber from 75 %, red from 90 %. CI's labs can't be stopped here.</div>`;
    }
    this.lastHtml = html;
    return html;
  }
}

const esc = (s: string) => s.replace(/[|\\`*_[\]<>]/g, c => "\\" + c);
