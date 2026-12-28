// Node terminals: a VS Code terminal running `docker exec -it <container> <shell>` on the server, over
// `ssh -t <host>` from this computer, or directly when this window is already a Remote-SSH window.
import * as vscode from "vscode";
import {Server, sshArgs} from "./servers";

export interface NodeInfo { id: string; kind: string; family?: string; }   // family: the kind it behaves as (frr-snmp is frr)

/** The program a node's CLI or Linux shell runs, as the UI server's /term does (images.yaml shell). */
export function shellFor(kind: string, mode: string): string[] {
  if (mode === "shell") return kind === "frr" ? ["sh"] : ["bash"];
  // vm: the guest's shell as the learner, over SSH from the node (images/vmguest/pyite-vm, ADR-0019)
  return kind === "frr" ? ["vtysh"] : kind === "srl" ? ["sr_cli"] : kind === "vm" ? ["pyite-vm", "ssh"] : ["bash"];
}

const open = new Map<string, vscode.Terminal>();
const ready = new Map<vscode.Terminal, Promise<void>>();   // a new terminal: when its node's shell is likely up
vscode.window.onDidCloseTerminal(t => { ready.delete(t); for (const [k, v] of open) if (v === t) open.delete(k); });

export async function nodeTerminal(server: Server, prefix: string, node: NodeInfo, mode: string, text = "") {
  const key = `${server.name}|${prefix}|${node.id}|${mode}`, container = prefix + node.id;
  let t = open.get(key);
  if (!t) {
    // `; exit 0`: when the lab stops, docker exec ends with 137 and VS Code would show an error for each
    // terminal (Gitea #717); ending 0 lets VS Code close the terminal quietly instead.
    const exec = ["docker", "exec", "-it", "-e", "TERM=xterm-256color", container, ...shellFor(node.family || node.kind, mode)].join(" ") + "; exit 0";
    const remoteHere = vscode.env.remoteName === "ssh-remote";
    const name = `${node.id}${mode === "shell" ? " (shell)" : ""}`;
    t = remoteHere
      ? vscode.window.createTerminal({name, shellPath: "sh", shellArgs: ["-c", exec], iconPath: new vscode.ThemeIcon("server")})
      : vscode.window.createTerminal({name, shellPath: "ssh", shellArgs: ["-t", ...sshArgs(server), exec], iconPath: new vscode.ThemeIcon("server")});
    open.set(key, t);
    // Text sent before the node's shell has its prompt up is echoed raw by the tty (^[[200~…, Gitea #721).
    // VS Code's API can't read a terminal's output, so: the process, then the time ssh and docker exec take.
    const born = t;
    ready.set(t, Promise.race([born.processId, new Promise(r => setTimeout(r, 5000))]).then(() => new Promise<void>(r => setTimeout(r, remoteHere ? 1500 : 2500))));
  }
  t.show(false);
  if (!text) return;
  await ready.get(t);
  // As the web UI's terminal pastes (xterm brackets a paste only for a shell that asks for it):
  //  - bash (also the guest's bash behind pyite-vm) and sr_cli ask: a bracketed paste, held until Enter, every line then run (Gitea #719). In bash
  //    each block ends with its newline inside the paste, so a second block starts its own line (#721);
  //  - vtysh doesn't ask, and takes a held buffer as ONE command (#726): plain text, so every line but the
  //    last runs as it arrives and the last waits for Enter. BusyBox sh: plain text too.
  const sh = shellFor(node.family || node.kind, mode)[0];
  if (sh === "bash" || sh === "pyite-vm") t.sendText(`\x1b[200~${text.endsWith("\n") ? text : text + "\n"}\x1b[201~`, false);
  else if (sh === "sr_cli") t.sendText(`\x1b[200~${text}\x1b[201~`, false);
  else t.sendText(text, false);
}

/** Close this server's terminals on a lab's containers (its container prefix), before the lab stops or resets. */
export function closeTerminals(server: Server, containerPrefix: string) {
  for (const [k, t] of [...open]) if (k.startsWith(`${server.name}|${containerPrefix}|`)) { open.delete(k); t.dispose(); }
}
