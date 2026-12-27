// Watch a lab's link live in Wireshark on this computer (Gitea #821): containerlab's own capture of the link
// runs on the PYITE server, over the server's SSH (Lima's SSH config included), and its pcap stream goes
// into Wireshark's standard input (wireshark -k -i -). The capture panel's "Wireshark ▾" starts it in VS Code;
// in a browser it can only offer a command to copy (GET /api/labs/<id>/wireshark).
import * as cp from "child_process";
import * as fs from "fs";
import * as vscode from "vscode";
import {PyiteApi} from "./api";
import {Server, sshArgs} from "./servers";

const DOWNLOAD = "https://www.wireshark.org/download.html";

/** Wireshark's program on this computer (the binary itself: it reads the stream on its standard input). */
export function wiresharkExe(): string | undefined {
  if (process.platform === "darwin") {
    const f = "/Applications/Wireshark.app/Contents/MacOS/Wireshark";
    return fs.existsSync(f) ? f : undefined;
  }
  if (process.platform === "win32") {
    return [process.env.ProgramFiles, process.env["ProgramFiles(x86)"]].filter(Boolean)
      .map(d => `${d}\\Wireshark\\Wireshark.exe`).find(f => fs.existsSync(f));
  }
  const found = cp.spawnSync("sh", ["-c", "command -v wireshark"], {encoding: "utf8"}).stdout?.trim();
  return found || undefined;
}

interface Routes { command: string; target: string; lima?: string; ssh?: string; }

const live = new Set<cp.ChildProcess>();
/** Every capture this extension started ends with it (deactivate). */
export function stopAllLive() { for (const p of live) { try { p.kill(); } catch { /* gone */ } } live.clear(); }

export async function wiresharkLive(server: Server, api: PyiteApi, labId: string, labTitle: string, node: string, iface: string, log: vscode.OutputChannel) {
  let r: Routes;
  try { r = await api.get<Routes>(`/labs/${encodeURIComponent(labId)}/wireshark?node=${encodeURIComponent(node)}&iface=${encodeURIComponent(iface)}`); }
  catch (e: any) {
    return void vscode.window.showErrorMessage(`PYITE: this server can't give the capture command for ${node}:${iface} (${e.message || e}). It may be older than this extension: use the capture panel, or ⇩ Export these packets.`);
  }
  const copyCmd = async (why: string) => {
    const cmd = r.ssh || r.command;
    const pick = await vscode.window.showWarningMessage(why, "Copy the command", "Download Wireshark");
    if (pick === "Copy the command") { await vscode.env.clipboard.writeText(cmd); vscode.window.setStatusBarMessage("PYITE: the Wireshark command is copied", 5000); }
    if (pick === "Download Wireshark") vscode.env.openExternal(vscode.Uri.parse(DOWNLOAD));
  };
  const exe = wiresharkExe();
  if (!exe) {
    const pick = await vscode.window.showWarningMessage(
      `PYITE: Wireshark isn't installed on this computer, so ${node}:${iface} can't be watched live in it. Wireshark is free and open source. ` +
      `(Or capture in the panel and use ⇩ Export these packets.)`, "Download Wireshark");
    if (pick) vscode.env.openExternal(vscode.Uri.parse(DOWNLOAD));
    return;
  }
  if (!server.sshHost) return copyCmd(`PYITE: ${server.name} is reached by its URL only, without SSH, so VS Code can't start the capture there. Run the command on a computer that can reach it over SSH.`);

  // ssh runs containerlab's capture on the server; its stdout (the pcap stream) is Wireshark's stdin
  const ssh = cp.spawn("ssh", ["-o", "BatchMode=yes", ...sshArgs(server), r.command], {stdio: ["ignore", "pipe", "pipe"]});
  let err = "";
  ssh.stderr!.on("data", (b: Buffer) => { err = (err + b.toString()).slice(-4000); });
  const ws = cp.spawn(exe, ["-k", "-i", "-"], {stdio: [ssh.stdout!, "ignore", "ignore"]});
  live.add(ssh); live.add(ws);
  log.appendLine(`── Wireshark: ${labTitle} ${r.target}: ssh ${sshArgs(server).join(" ")} ${r.command} | ${exe} -k -i -`);
  vscode.window.setStatusBarMessage(`$(pulse) PYITE: Wireshark is watching ${node}:${iface} live. Close Wireshark to stop.`, 15000);
  let wsDone = false;
  ws.on("exit", () => { wsDone = true; live.delete(ws); try { ssh.kill(); } catch { /* gone */ } });
  ws.on("error", e => { wsDone = true; live.delete(ws); try { ssh.kill(); } catch { /* gone */ } vscode.window.showErrorMessage(`PYITE: Wireshark didn't start: ${e.message}`); });
  ssh.on("error", e => { live.delete(ssh); vscode.window.showErrorMessage(`PYITE: ssh didn't start: ${e.message}`); });
  ssh.on("exit", code => {
    live.delete(ssh);
    if (wsDone || code === 0 || code === null) return;
    log.appendLine(err);
    // the capture ended on the server (the lab stopped, ssh refused, containerlab failed): Wireshark keeps
    // what it got; say why it stopped
    vscode.window.showWarningMessage(`PYITE: the live capture of ${node}:${iface} ended (${err.trim().split("\n").pop() || `ssh exit ${code}`}). Wireshark keeps the packets it got.`, "Details")
      .then(p => { if (p) log.show(true); });
  });
}
