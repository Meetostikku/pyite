// The extensions PYITE works with. Missing ones are offered on VS Code's own extension page, where the
// learner presses Install: this never installs anything by itself.
import * as vscode from "vscode";

const PREREQS = [
  {id: "ms-vscode-remote.remote-ssh", name: "Remote - SSH", why: "opens the lab files and terminals on the PYITE server"},
  {id: "srl-labs.vscode-containerlab", name: "Containerlab", why: "draws, captures on and impairs containerlab topologies (labs with a .clab.yml)", workspace: true},
];

/** At start-up, in a Remote-SSH window, the remote host's extensions are registered after this one starts:
 *  wait for the list to settle (no change for 5 s, at most 30 s) before saying one is missing. */
export function settled(): Promise<void> {
  return new Promise(resolve => {
    let t = setTimeout(done, 5000);
    const sub = vscode.extensions.onDidChange(() => { clearTimeout(t); t = setTimeout(done, 5000); });
    const cap = setTimeout(done, 30000);
    function done() { clearTimeout(t); clearTimeout(cap); sub.dispose(); resolve(); }
  });
}

export async function checkPrereqs(quietWhenAllThere: boolean) {
  if (quietWhenAllThere) await settled();
  // Containerlab runs on the remote host of a Remote-SSH window: this extension runs on this computer and
  // cannot always see it there (Gitea #719), so the quiet check at start-up leaves it to that window.
  const remote = !!vscode.env.remoteName;
  // In Restricted Mode VS Code disables extensions that don't support it, and a disabled one looks
  // missing: the quiet check says nothing then, and the explicit one says what it may be (Gitea #737).
  const restricted = !vscode.workspace.isTrusted;
  const missing = PREREQS.filter(p => !vscode.extensions.getExtension(p.id) && !(quietWhenAllThere && ((remote && p.workspace) || restricted)));
  if (!missing.length) {
    if (!quietWhenAllThere) vscode.window.showInformationMessage("PYITE: Remote - SSH and Containerlab are installed.");
    return;
  }
  for (const p of missing) {
    const pick = await vscode.window.showInformationMessage(
      `PYITE works best with the ${p.name} extension (${p.why}). ${restricted ? "It isn't active in this window: Restricted Mode may have turned it off (trust the folder to turn it on), or it isn't installed." : remote && p.workspace ? "PYITE cannot see it in this window: if it isn't installed on the remote host, install it there." : "It is not installed."}`, "Show it", "Not now");
    if (pick === "Show it") await vscode.commands.executeCommand("extension.open", p.id);
  }
}
