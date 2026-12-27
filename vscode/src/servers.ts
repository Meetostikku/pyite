// PYITE servers: where they are kept (the pyite.servers setting), how they are found (Lima VMs and the
// SSH hosts in ~/.ssh/config), and how this computer reaches their UI (directly, or an ssh -L forward).
import * as cp from "child_process";
import * as fs from "fs";
import * as net from "net";
import * as os from "os";
import * as path from "path";
import * as vscode from "vscode";
import {PyiteApi} from "./api";

export interface Server { name: string; sshHost?: string; sshConfig?: string; uiPort?: number; url?: string; }

const HOME = os.homedir();
const tilde = (p: string) => p.replace(/^~(?=$|\/)/, HOME);

export function servers(): Server[] {
  return (vscode.workspace.getConfiguration("pyite").get<Server[]>("servers") || []).filter(s => s && s.name);
}

export async function saveServers(list: Server[]) {
  await vscode.workspace.getConfiguration("pyite").update("servers", list, vscode.ConfigurationTarget.Global);
}

export async function addServers(add: Server[]) {
  const list = servers();
  for (const s of add) {
    const i = list.findIndex(x => x.name === s.name);
    if (i >= 0) list[i] = {...list[i], ...s}; else list.push(s);
  }
  await saveServers(list);
}

/** The ssh arguments that reach a server's host (its own config file first, as Lima's needs). */
export function sshArgs(s: Server): string[] {
  if (!s.sshHost) throw new Error(`${s.name} has no SSH host`);
  return [...(s.sshConfig ? ["-F", tilde(s.sshConfig)] : []), s.sshHost];
}

function run(cmd: string, args: string[], timeoutMs: number): Promise<{code: number; out: string}> {
  return new Promise(resolve => {
    const p = cp.spawn(cmd, args, {stdio: ["ignore", "pipe", "pipe"]});
    let out = "";
    const t = setTimeout(() => p.kill(), timeoutMs);
    p.stdout.on("data", d => out += d);
    p.stderr.on("data", d => out += d);
    p.on("error", () => { clearTimeout(t); resolve({code: -1, out}); });
    p.on("close", code => { clearTimeout(t); resolve({code: code ?? -1, out}); });
  });
}

/** Ask a host, over SSH without prompts, whether a PYITE UI answers on its port. */
async function probeSsh(s: Server): Promise<boolean> {
  const port = s.uiPort || 8080;
  const r = await run("ssh", ["-o", "BatchMode=yes", "-o", "ConnectTimeout=5", ...sshArgs(s),
    `curl -s -m 3 -o /dev/null -w '%{http_code}' http://localhost:${port}/api/install`], 15000);
  return r.code === 0 && r.out.trim().endsWith("200");
}

// ---------------------------------------------------------------- discovery
/** Lima VMs: each ~/.lima/<vm>/ssh.config names its host lima-<vm>. */
function limaServers(): Server[] {
  const dir = path.join(HOME, ".lima");
  let names: string[] = [];
  try { names = fs.readdirSync(dir).filter(n => !n.startsWith("_")); } catch { return []; }
  const out: Server[] = [];
  for (const n of names) {
    const cfg = path.join(dir, n, "ssh.config");
    if (!fs.existsSync(cfg)) continue;
    const host = (fs.readFileSync(cfg, "utf8").match(/^\s*Host\s+(\S+)/m) || [])[1] || `lima-${n}`;
    out.push({name: host, sshHost: host, sshConfig: `~/.lima/${n}/ssh.config`, uiPort: 8080, url: "http://127.0.0.1:8080"});
  }
  return out;
}

/** Plain Host names (no wildcards) in an ssh config file and the files it Includes. */
export function sshHosts(file = path.join(HOME, ".ssh", "config"), seen = new Set<string>()): string[] {
  if (seen.has(file)) return [];
  seen.add(file);
  let text = "";
  try { text = fs.readFileSync(file, "utf8"); } catch { return []; }
  const hosts: string[] = [];
  for (const line of text.split(/\r?\n/)) {
    const m = line.match(/^\s*(Host|Include)\s+(.+?)\s*$/i);
    if (!m) continue;
    const words = m[2].split(/\s+/);
    if (m[1].toLowerCase() === "host") hosts.push(...words.filter(w => !/[*?!]/.test(w)));
    else for (const w of words) {
      const p = tilde(w), full = path.isAbsolute(p) ? p : path.join(HOME, ".ssh", p);
      for (const f of expandGlob(full)) hosts.push(...sshHosts(f, seen));
    }
  }
  return [...new Set(hosts)];
}

function expandGlob(p: string): string[] {
  if (!/[*?]/.test(p)) return [p];
  const dir = path.dirname(p), re = new RegExp("^" + path.basename(p).replace(/[.+^${}()|[\]\\]/g, "\\$&").replace(/\*/g, ".*").replace(/\?/g, ".") + "$");
  try { return fs.readdirSync(dir).filter(f => re.test(f)).map(f => path.join(dir, f)); } catch { return []; }
}

/** Every server this computer can find: Lima VMs whose UI answers, and SSH hosts whose UI answers. */
export async function discover(progress?: (msg: string) => void): Promise<Server[]> {
  const found: Server[] = [];
  const lima = limaServers();
  for (const s of lima) {
    progress?.(`asking ${s.name}`);
    const direct = await new PyiteApi(s.url!).alive();
    if (direct || await probeSsh(s)) found.push(direct ? s : {...s, url: undefined});
  }
  const limaNames = new Set(lima.map(s => s.name));
  const hosts = sshHosts().filter(h => !limaNames.has(h));
  await Promise.all(hosts.map(async h => {
    progress?.(`asking ${h}`);
    const s: Server = {name: h, sshHost: h, uiPort: 8080};
    if (await probeSsh(s)) found.push(s);
  }));
  return found;
}

// ---------------------------------------------------------------- connecting
function freePort(): Promise<number> {
  return new Promise((resolve, reject) => {
    const srv = net.createServer();
    srv.listen(0, "127.0.0.1", () => { const a = srv.address() as net.AddressInfo; srv.close(() => resolve(a.port)); });
    srv.on("error", reject);
  });
}

export interface Connection { server: Server; api: PyiteApi; tunnel?: cp.ChildProcess; dispose(): void; }

/** Reach a server's UI: its direct URL when that answers, else an ssh -L forward to its UI port. */
export async function connect(s: Server, log: vscode.OutputChannel): Promise<Connection> {
  if (s.url) {
    const api = new PyiteApi(s.url);
    if (await api.alive()) {
      log.appendLine(`${s.name}: UI at ${s.url}`);
      return {server: s, api, dispose() {}};
    }
    log.appendLine(`${s.name}: ${s.url} does not answer${s.sshHost ? "; trying an SSH port forward" : ""}`);
  }
  if (!s.sshHost) throw new Error(`${s.name}: the UI at ${s.url} does not answer`);
  const port = await freePort(), remote = s.uiPort || 8080;
  const args = ["-N", "-o", "BatchMode=yes", "-o", "ExitOnForwardFailure=yes", "-o", "ConnectTimeout=10",
    "-L", `127.0.0.1:${port}:localhost:${remote}`, ...sshArgs(s)];
  log.appendLine(`${s.name}: ssh ${args.join(" ")}`);
  const tunnel = cp.spawn("ssh", args, {stdio: ["ignore", "ignore", "pipe"]});
  let err = "";
  tunnel.stderr!.on("data", d => { err += d; log.append(String(d)); });
  const api = new PyiteApi(`http://127.0.0.1:${port}`);
  for (let i = 0; i < 40; i++) {
    if (tunnel.exitCode !== null) break;
    if (await api.alive(1500)) {
      log.appendLine(`${s.name}: UI forwarded to 127.0.0.1:${port}`);
      return {server: s, api, tunnel, dispose() { tunnel.kill(); }};
    }
    await new Promise(r => setTimeout(r, 500));
  }
  tunnel.kill();
  throw new Error(`${s.name}: no PYITE UI on port ${remote} through SSH${err ? ` (${err.trim().split("\n").pop()})` : ""}`);
}
