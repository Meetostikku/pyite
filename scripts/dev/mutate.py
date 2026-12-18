#!/usr/bin/env python3
"""Mutation check: do the tests notice when the code is wrong?

Makes one small change at a time to a module (flips a comparison, swaps and/or, changes a constant,
drops a `not`, ...), runs the tests against each changed copy, and counts the changes the tests catch
("killed"). Tests that pass whatever the code does score 0. This is the gate for test-writing agents:
their own claims don't count, the score does.

  scripts/dev/mutate.py labctl/pyite/peers.py labctl/tests/test_peers*.py [--only level,_frr] [--json out.json]

Each mutant runs in a temporary copy of labctl/, so the repo is never changed. Exit 0 always; read the
score (or --min to fail below a score).
"""
from __future__ import annotations

import argparse
import ast
import copy
import json
import os
import shutil
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

_IGNORE = shutil.ignore_patterns("__pycache__", "ui")
ROOT = Path(__file__).resolve().parents[2]
CMP_SWAP = {ast.Eq: ast.NotEq, ast.NotEq: ast.Eq, ast.Lt: ast.GtE, ast.GtE: ast.Lt, ast.Gt: ast.LtE,
            ast.LtE: ast.Gt, ast.In: ast.NotIn, ast.NotIn: ast.In, ast.Is: ast.IsNot, ast.IsNot: ast.Is}
BIN_SWAP = {ast.Add: ast.Sub, ast.Sub: ast.Add, ast.Mult: ast.FloorDiv, ast.FloorDiv: ast.Mult}


def sites(tree: ast.Module, only: set[str] | None):
    """(node index in ast.walk order, description) for every place a mutation applies."""
    inside = set()
    for fn in ast.walk(tree):
        if isinstance(fn, (ast.FunctionDef, ast.AsyncFunctionDef)) and (only is None or fn.name in only):
            inside.update(id(n) for n in ast.walk(fn))
    for i, n in enumerate(ast.walk(tree)):
        if id(n) not in inside:
            continue
        line = getattr(n, "lineno", "?")
        if isinstance(n, ast.Compare) and type(n.ops[0]) in CMP_SWAP:
            yield i, "cmp", f"line {line}: {type(n.ops[0]).__name__} -> {CMP_SWAP[type(n.ops[0])].__name__}"
        elif isinstance(n, ast.BoolOp):
            yield i, "bool", f"line {line}: {type(n.op).__name__} -> {'Or' if isinstance(n.op, ast.And) else 'And'}"
        elif isinstance(n, ast.BinOp) and type(n.op) in BIN_SWAP:
            yield i, "bin", f"line {line}: {type(n.op).__name__} -> {BIN_SWAP[type(n.op)].__name__}"
        elif isinstance(n, ast.UnaryOp) and isinstance(n.op, ast.Not):
            yield i, "not", f"line {line}: drop `not`"
        elif isinstance(n, ast.Constant) and isinstance(n.value, bool):
            yield i, "const", f"line {line}: {n.value} -> {not n.value}"
        elif isinstance(n, ast.Constant) and type(n.value) is int:
            yield i, "const", f"line {line}: {n.value} -> {n.value + 1}"
        elif isinstance(n, ast.Constant) and isinstance(n.value, str) and n.value and not _docstring(tree, n):
            yield i, "const", f"line {line}: {n.value[:30]!r} -> 'XX'"
        elif isinstance(n, ast.If):
            yield i, "if", f"line {line}: if-condition always False"


def _docstring(tree, node):
    for n in ast.walk(tree):
        if isinstance(n, (ast.Module, ast.FunctionDef, ast.ClassDef)) and n.body and isinstance(n.body[0], ast.Expr) \
                and n.body[0].value is node:
            return True
    return False


def mutate(tree: ast.Module, index: int, kind: str) -> str:
    t = copy.deepcopy(tree)
    n = list(ast.walk(t))[index]
    if kind == "cmp":
        n.ops[0] = CMP_SWAP[type(n.ops[0])]()
    elif kind == "bool":
        n.op = ast.Or() if isinstance(n.op, ast.And) else ast.And()
    elif kind == "bin":
        n.op = BIN_SWAP[type(n.op)]()
    elif kind == "not":
        n.__class__, n.op = ast.UnaryOp, ast.UAdd()   # +x is x for bools used as truth values
        n.operand = ast.Call(ast.Name("bool", ast.Load()), [n.operand], [])
    elif kind == "const":
        n.value = (not n.value) if isinstance(n.value, bool) else (n.value + 1 if type(n.value) is int else "XX")
    elif kind == "if":
        n.test = ast.Constant(False)
    return ast.unparse(ast.fix_missing_locations(t))


def run_tests(workdir: Path, tests: list[str], timeout: int, output: list | None = None) -> str:
    try:
        r = subprocess.run([sys.executable, "-m", "pytest", "-x", "-q", "-p", "no:cacheprovider", *tests],
                           cwd=workdir, capture_output=True, text=True, timeout=timeout)
        if output is not None: output.append(r.stdout + r.stderr)
        return "survived" if r.returncode == 0 else "killed"
    except subprocess.TimeoutExpired:
        if output is not None: output.append(f"timed out after {timeout}s")
        return "killed"   # a hang is noticed too


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("module"); ap.add_argument("tests", nargs="+")
    ap.add_argument("--only", help="comma-separated function names to mutate (default: all)")
    ap.add_argument("--json"); ap.add_argument("--min", type=float, default=0)
    ap.add_argument("--jobs", type=int, default=os.cpu_count() or 4); ap.add_argument("--timeout", type=int, default=60)
    a = ap.parse_args()
    mod = Path(a.module).resolve(); rel = mod.relative_to(ROOT)
    tests = [str(Path(t).resolve().relative_to(ROOT)) for t in a.tests]
    tree = ast.parse(mod.read_text())
    only = set(a.only.split(",")) if a.only else None
    todo = list(sites(tree, only))

    def _copy(dst):
        shutil.copytree(ROOT / "labctl", dst, ignore=_IGNORE, copy_function=shutil.copyfile)
        # labctl/pyite/protocols.py reads ui/protocols.yaml; the rest of ui/ stays out
        (dst / "ui").mkdir(exist_ok=True)
        shutil.copyfile(ROOT / "labctl/ui/protocols.yaml", dst / "ui/protocols.yaml")

    def one(site):
        i, kind, desc = site
        with tempfile.TemporaryDirectory() as d:
            w = Path(d)
            _copy(w / "labctl")   # writable copies, even of read-only files
            (w / rel).write_text(mutate(tree, i, kind))
            return desc, run_tests(w, tests, a.timeout)

    # the tests must pass on the real code first, or every mutant "dies" for nothing
    with tempfile.TemporaryDirectory() as d:
        _copy(Path(d) / "labctl")   # writable copies, even of read-only files
        log = []
        if run_tests(Path(d), tests, a.timeout, log) != "survived":
            tail = "\n".join(log[0].splitlines()[-25:]) if log else ""
            out = {"module": str(rel), "tests": tests, "error": "tests fail on the unchanged code", "score": 0,
                   "output": tail}
            print(json.dumps(out, indent=2)); a.json and Path(a.json).write_text(json.dumps(out, indent=2)); sys.exit(1)
    with ThreadPoolExecutor(a.jobs) as ex:
        res = list(ex.map(one, todo))
    killed = sum(r == "killed" for _, r in res)
    score = round(100 * killed / len(res), 1) if res else 0.0
    out = {"module": str(rel), "tests": tests, "only": sorted(only) if only else None, "mutants": len(res),
           "killed": killed, "score": score, "survived": [d for d, r in res if r == "survived"]}
    print(json.dumps(out, indent=2))
    if a.json:
        Path(a.json).write_text(json.dumps(out, indent=2))
    sys.exit(1 if score < a.min else 0)


if __name__ == "__main__":
    main()
