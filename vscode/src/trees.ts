// The two views in the PYITE activity bar: Servers, and Labs (area > module > lab) from /api/labs.
import * as vscode from "vscode";
import {LabSummary} from "./api";
import {Server, servers} from "./servers";

export class ServerItem extends vscode.TreeItem {
  constructor(public readonly server: Server, connected: boolean) {
    super(server.name, vscode.TreeItemCollapsibleState.None);
    this.contextValue = connected ? "server.connected" : "server";
    this.description = connected ? "connected" : server.url ? server.url.replace(/^https?:\/\//, "") : server.sshHost ? `ssh ${server.sshHost}` : "";
    this.iconPath = new vscode.ThemeIcon(connected ? "vm-running" : "vm", connected ? new vscode.ThemeColor("charts.green") : undefined);
    this.tooltip = [server.sshHost && `SSH host: ${server.sshHost}`, server.sshConfig && `SSH config: ${server.sshConfig}`,
      `UI port: ${server.uiPort || 8080}`, server.url && `Direct URL: ${server.url}`].filter(Boolean).join("\n");
    if (!connected) this.command = {command: "pyite.connect", title: "Connect", arguments: [this]};
  }
}

export class ServersTree implements vscode.TreeDataProvider<ServerItem> {
  private ev = new vscode.EventEmitter<void>();
  readonly onDidChangeTreeData = this.ev.event;
  constructor(private connected: () => string | undefined) {}
  refresh() { this.ev.fire(); }
  getTreeItem(e: ServerItem) { return e; }
  getChildren() { return servers().map(s => new ServerItem(s, s.name === this.connected())); }
}

type Node = {kind: "area" | "module"; key: string; label: string; labs: LabSummary[]} | {kind: "lab"; lab: LabSummary; num?: number};

export class LabItem extends vscode.TreeItem {
  constructor(public readonly lab: LabSummary, num?: number) {
    super(num ? `${num}. ${lab.title}` : lab.title, vscode.TreeItemCollapsibleState.None);
    const reading = lab.type === "reading";
    this.contextValue = (reading ? "lab.reading" : lab.running ? "lab.running" : "lab.stopped")
      + (lab.has_solution ? ".solution" : "") + (lab.series ? ".series" : "");
    this.description = [lab.running ? "● running" : "", lab.variant_of ? "FRR" : "", lab.troubleshooting ? "tshoot" : "",
      reading ? "reading" : lab.size || ""].filter(Boolean).join(" · ");
    this.iconPath = new vscode.ThemeIcon(reading ? "book" : lab.troubleshooting ? "tools" : lab.running ? "pass-filled" : "beaker",
      lab.running ? new vscode.ThemeColor("charts.green") : undefined);
    this.tooltip = new vscode.MarkdownString(`**${lab.title}**  \n\`${lab.id}\`\n\n${lab.summary || ""}\n\n` +
      `${lab.level || ""}${lab.duration ? ` · ${lab.duration} min` : ""}${lab.tasks ? ` · ${lab.tasks} tasks` : ""}`);
    this.command = {command: "pyite.openLab", title: "Open lab", arguments: [lab.id]};
  }
}

export class LabsTree implements vscode.TreeDataProvider<Node> {
  private ev = new vscode.EventEmitter<void>();
  readonly onDidChangeTreeData = this.ev.event;
  all: LabSummary[] = [];
  labs: LabSummary[] = [];   // the ones the learner's lab mode lists, as the web UI's nav does
  /** mode "mixed": FRR versions are hidden where the original lab exists; "frr": labs needing SR Linux are. */
  private areas: {id: string; title: string}[] = [];
  set(all: LabSummary[], mode = "mixed", areas: {id: string; title: string}[] = []) {
    this.areas = areas;
    const ids = new Set(all.map(l => l.id));
    this.all = all;
    // a running lab always shows, whichever version the lab mode lists (Gitea #719)
    this.labs = all.filter(l => l.running || (mode === "frr" ? !(l as any).needs_srl : !(l.variant_of && ids.has(l.variant_of))));
    this.ev.fire();
  }
  byId(id: string) { return this.all.find(l => l.id === id); }
  /** A lab's title, or a series' (the server names a running series by its series id). */
  titleOf(id: string) {
    const l = this.byId(id); if (l) return l.title;
    const s = this.all.find(x => x.series && x.series.id === id);
    return s ? `${s.series.title} (series)` : id;
  }

  getTreeItem(n: Node): vscode.TreeItem {
    if (n.kind === "lab") return new LabItem(n.lab, n.num);
    const t = new vscode.TreeItem(n.label, vscode.TreeItemCollapsibleState.Collapsed);
    const up = n.labs.filter(l => l.running).length;
    // lab_sequence (module.yaml): a module in strict order says so, as the web drawer does
    const order = n.kind === "module" ? (n.labs[0]?.lab_sequence === false ? " · any order" : " · in order") : "";
    t.description = `${n.labs.length}${order}${up ? ` · ${up} running` : ""}`;
    t.id = `${n.kind}:${n.key}`;
    t.iconPath = new vscode.ThemeIcon(n.kind === "area" ? "library" : "folder");
    return t;
  }

  getChildren(n?: Node): Node[] {
    const sorted = (ls: LabSummary[]) => [...ls].sort((a, b) => (a.order ?? 0) - (b.order ?? 0) || a.title.localeCompare(b.title));
    const modules = (ls: LabSummary[], area: string): Node[] => {
      const m = new Map<string, LabSummary[]>();
      for (const l of ls) m.set(l.module, [...(m.get(l.module) || []), l]);
      // the server's module order (ADR-0017: lists in labs/areas.yaml), numbered by its position
      const num = (l: LabSummary) => l.module_pos == null ? "" : `${String(l.module_pos).padStart(2, "0")} `;
      return [...m.keys()].map(k => ({kind: "module" as const, key: `${area}/${k}`, labs: m.get(k)!,
        label: `${num(m.get(k)![0])}${m.get(k)![0].module_title || k}`}));
    };
    if (!n) {
      const areas = [...new Set(this.labs.map(l => l.area || "networking"))];
      if (areas.length === 1) return modules(this.labs, areas[0]);
      const order = (a: string) => { const i = this.areas.findIndex(x => x.id === a); return i < 0 ? 99 : i; };
      return areas.sort((a, b) => order(a) - order(b)).map(a => ({kind: "area" as const, key: a, labs: this.labs.filter(l => (l.area || "networking") === a),
        label: this.areas.find(x => x.id === a)?.title || a[0].toUpperCase() + a.slice(1)}));
    }
    if (n.kind === "area") return modules(n.labs, n.key);
    if (n.kind === "module") {   // a module in strict order numbers its labs
      const strict = n.labs[0]?.lab_sequence !== false;
      return sorted(n.labs).map((lab, i) => ({kind: "lab" as const, lab, num: strict ? i + 1 : undefined}));
    }
    return [];
  }
}
