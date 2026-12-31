"""ADR-0022 step 1: everything that needs root goes through pyite/priv.py.

An AST scan of labctl/pyite: outside priv.py, no call may start a process whose program is one that needs
root or the Docker socket (docker, containerlab, nsenter, tc, ip, tcpdump, modprobe, the block-device
tools, sudo). A call whose program isn't written out (an argv built elsewhere) must be listed in ALLOWED
below with the reason it needs no root, so a new one is read before it lands. An argv variable assigned a
list in the same function counts as written out.
"""
import ast
from pathlib import Path

PKG = Path(__file__).resolve().parents[1] / "pyite"

PRIVILEGED = {"docker", "containerlab", "nsenter", "tc", "ip", "tcpdump", "modprobe", "sudo",
              "blkid", "mount", "umount", "swapoff", "dmsetup", "losetup", "mdadm", "setns"}

SUBPROCESS = {"run", "Popen", "call", "check_call", "check_output", "getoutput", "getstatusoutput"}
OS_SPAWN = {"system", "popen", "execv", "execve", "execvp", "execvpe", "execl", "execle", "execlp", "execlpe",
            "spawnv", "spawnve", "spawnvp", "spawnvpe", "spawnl", "spawnle", "spawnlp", "spawnlpe", "posix_spawn",
            "posix_spawnp"}

# the choke point itself: priv.py, and the helper that runs it as root for a caller (rootd.py, actions_rootd.py)
ROOT_SIDE = {"priv.py", "rootd.py", "actions_rootd.py"}

# (file, function) -> why what it runs is allowed outside priv.py
ALLOWED = {
    ("core.py", "sh"): "the generic runner; every privileged caller reaches it through priv.py",
    ("cli.py", "cmd_show"): "the learner's pager (glow or less)",
    ("cli.py", "cmd_prompt"): "the gemini CLI, as the learner",
    ("cli.py", "main"): "the CLI's own sudo re-run (ADR-0022 keeps the CLI's root path)",
    ("ui_server.py", "_stream"): "mergecap and cat of saved captures; live captures go to priv.capture_open",
    ("move.py", "apply"): "python on the repo's own scripts",
    ("plugins.py", "_labgen"): "the lab generator, python on the repo's own script",
    ("radios.py", "child_setup"): "radios.py's root child (started by priv.radios_child), inside a node's namespace",
}


def _program(call: ast.Call, lists: dict | None = None, rel: str = ""):
    """The program a spawn call runs: a string, None when not written out, or False when not a spawn.
    `lists`: {variable: first string} of the lists assigned in the enclosing function."""
    f = call.func
    if isinstance(f, ast.Attribute) and isinstance(f.value, ast.Name):
        if f.value.id == "subprocess" and f.attr in SUBPROCESS:
            kind = "subprocess"
        elif f.value.id == "os" and f.attr in OS_SPAWN:
            kind = "os"
        elif f.value.id == "core" and f.attr == "sh":
            kind = "subprocess"
        else:
            return False
    elif isinstance(f, ast.Name) and f.id == "sh" and rel in ("core.py", ""):   # tabs/ have an sh(lab, node, cmd) of their own
        kind = "subprocess"
    else:
        return False
    if not call.args:
        return None
    a = call.args[0]
    if kind == "os" and isinstance(a, ast.Constant) and isinstance(a.value, str):
        return a.value.split()[0] if a.value.split() else None
    if isinstance(a, ast.List) and a.elts and isinstance(a.elts[0], ast.Constant) and isinstance(a.elts[0].value, str):
        return a.elts[0].value
    if isinstance(a, ast.Constant) and isinstance(a.value, str):   # shell=True strings
        return a.value.split()[0] if a.value.split() else None
    if isinstance(a, ast.Name) and lists and a.id in lists:
        return lists[a.id]
    return None


def _lists(fn) -> dict:
    """{name: first string} for every `name = ["prog", …]` in a function (None when one assignment isn't)."""
    out: dict = {}
    for n in ast.walk(fn):
        if isinstance(n, ast.Assign) and len(n.targets) == 1 and isinstance(n.targets[0], ast.Name):
            v, name = n.value, n.targets[0].id
            first = v.elts[0].value if isinstance(v, ast.List) and v.elts and isinstance(v.elts[0], ast.Constant) \
                and isinstance(v.elts[0].value, str) else None
            out[name] = first if out.get(name, first) == first else None
    return {k: v for k, v in out.items() if v}


def _scan():
    bad, dynamic = [], set()
    for path in sorted(PKG.rglob("*.py")):
        rel = path.relative_to(PKG).as_posix()
        if rel in ROOT_SIDE:
            continue
        tree = ast.parse(path.read_text(), filename=rel)
        stack = []

        def visit(node):
            is_fn = isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef))
            if is_fn:
                stack.append((node.name, _lists(node)))
            if isinstance(node, ast.Call):
                prog = _program(node, stack[-1][1] if stack else {}, rel)
                if prog is not False:
                    where = (rel, stack[-1][0] if stack else "<module>")
                    priv_tool = prog is not None and prog.rsplit("/", 1)[-1] in PRIVILEGED
                    if where in ALLOWED and (prog is None or priv_tool):
                        dynamic.add(where)
                    elif prog is None:
                        bad.append(f"{rel}:{node.lineno} in {where[1]}(): argv not written out")
                    elif priv_tool:
                        bad.append(f"{rel}:{node.lineno} in {where[1]}(): runs {prog} (use priv.py)")
            for child in ast.iter_child_nodes(node):
                visit(child)
            if is_fn:
                stack.pop()
        visit(tree)
    return bad, dynamic


def test_root_commands_go_through_priv():
    bad, _ = _scan()
    assert not bad, "privileged commands outside priv.py (ADR-0022):\n" + "\n".join(bad)


def test_dynamic_list_has_no_stale_entries():
    _, used = _scan()
    assert set(ALLOWED) == used, f"ALLOWED entries no call uses any more: {sorted(set(ALLOWED) - used)}"


def test_scan_catches_a_direct_call(tmp_path):
    code = 'import subprocess\ndef f(c):\n    subprocess.run(["docker", "exec", c, "ls"])\n'
    call = next(n for n in ast.walk(ast.parse(code)) if isinstance(n, ast.Call))
    assert _program(call) == "docker"


LIFECYCLE = {"start", "reset", "destroy", "deploy", "series_goto"}


def test_lab_lifecycle_goes_through_priv():
    """Starting, resetting and stopping a lab go through priv.lab_start/lab_reset/lab_destroy, which send them to
    the helper as a whole with root_helper on; core's internals refuse to run outside it."""
    bad = []
    for path in sorted(PKG.rglob("*.py")):
        rel = path.relative_to(PKG).as_posix()
        if rel in ROOT_SIDE or rel == "core.py":
            continue
        for n in ast.walk(ast.parse(path.read_text())):
            if isinstance(n, ast.Call) and isinstance(n.func, ast.Attribute) and isinstance(n.func.value, ast.Name) \
                    and n.func.value.id == "core" and n.func.attr in LIFECYCLE:
                bad.append(f"{rel}:{n.lineno}: core.{n.func.attr}() (use priv.lab_start/lab_reset/lab_destroy)")
    assert not bad, "\n".join(bad)
