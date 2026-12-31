#!/usr/bin/env python3
"""Which UI tests a change needs (Gitea CI, ci / ui-shard). Prints lines for $GITHUB_OUTPUT:

  scope=full      the whole Playwright suite: anything outside the course content changed (labctl/ code,
                  scripts/, images/, images.yaml, .gitea/, ...), or not a pull request, or no usable base
  scope=browser   only the browser labs (browser/) changed, with or without docs and top-level Markdown: no
                  labctl UI specs at all. They never load browser/dist; the CI's browser gate runs browser/tests/
                  ui.mjs for the browser pages (test-regime review #5, Dec 31)
  scope=content   only course content changed (labs/, docs/ and top-level Markdown, the glossary): the
                  content specs (SPECS below), with the scene- and stage-card overlap checks on the changed
                  labs and lessons only (ids=..., read by the specs as SCENE_IDS and STAGE_IDS)
  ids=a,b,...     the changed labs and lessons (empty when no lab changed: the overlap checks then skip)

  usage: scripts/ci/ui-scope.py <event> <base sha> <head sha>

The nightly run and every platform change still run everything, so a content PR only skips specs that
test the platform, which its change cannot break (Gemini CI review #1, 2026-12-24).
"""
from __future__ import annotations

import re
import subprocess
import sys
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(REPO / "labctl"))

# what "course content" is: a change only to these runs the content specs
CONTENT = re.compile(r"^(labs/.*|docs/.*\.md|[^/]+\.md|labctl/ui/glossary\.yaml)$")
# the browser labs: a change only to these (and docs) runs no labctl UI specs
BROWSER = re.compile(r"^browser/")
DOCS = re.compile(r"^(docs/.*\.md|[^/]+\.md)$")
# the specs a content change can break: its own cards, the course-wide open of every module, the
# dashboard, search, links between labs, figures, diagrams, math, quizzes and workbook rendering
SPECS = ["scene-overlap", "stage-overlap", "course", "home", "home-folds", "search", "lab-links",
         "lab-links-series", "lab", "figures", "mermaid", "math", "quiz", "labels"]
MAX_IDS = 80   # more changed labs than this: the full overlap scan is as quick, so the overlap specs scan every lab
               # (no id filter, as in a full run); the platform specs still don't run (#2022)


def git(*args: str) -> str:
    return subprocess.run(["git", "-C", str(REPO), *args], capture_output=True, text=True, check=True).stdout


def changed_ids(files: list[str]) -> list[str]:
    from pyite import core
    labs = core.all_labs(include_off=True)
    root = (REPO / "labs").resolve()
    paths = [(lab, lab.path.resolve()) for lab in labs]
    out: list[str] = []
    for f in files:
        if not f.startswith("labs/"):
            continue
        p = (REPO / f).resolve()
        up = {p, *p.parents}
        own = [lab for lab, lp in paths if lp in up]
        # a file above the labs (a series file, a module README): every lab under its folder. Course-level
        # files (labs/*.yaml, labs/_checkins/) are covered by the course and home specs, not by ids.
        top = p.parent == root or p.parent.parent == root and p.parent.name.startswith("_")
        hits = own or ([] if top else [lab for lab, lp in paths if p.parent in lp.parents])
        out += [lab.id for lab in hits if lab.id not in out]
    return out


def scope(event: str, base: str, head: str) -> tuple[str, list[str]]:
    if event != "pull_request" or not base or not head:
        return "full", []
    try:
        files = [f for f in git("diff", "--name-only", f"{base}...{head}").splitlines() if f]
    except subprocess.CalledProcessError:
        return "full", []
    if files and any(BROWSER.match(f) for f in files) and all(BROWSER.match(f) or DOCS.match(f) for f in files):
        return "browser", []
    if not files or not all(CONTENT.match(f) for f in files):
        return "full", []
    ids = changed_ids(files)
    if len(ids) > MAX_IDS:
        return "content", None   # None: every lab, the overlap specs' full scan (#2022)
    return "content", ids


def main() -> int:
    if len(sys.argv) != 4:
        print(__doc__, file=sys.stderr)
        return 2
    s, ids = scope(*sys.argv[1:])
    # no changed lab: no overlap scan at all; every lab (ids None, past MAX_IDS): the full overlap scan, no filter
    specs = [n for n in SPECS if ids is None or ids or not n.endswith("-overlap")]
    print(f"scope={s}")
    print(f"ids={','.join(ids or [])}")
    print(f"specs={' '.join(f'tests/{n}.spec.mjs' for n in specs) if s == 'content' else ''}")
    if s == "browser":
        print("ui-scope: browser, no labctl UI specs (browser/ and docs only)", file=sys.stderr)
        return 0
    print(f"ui-scope: {s}, {'every lab (over ' + str(MAX_IDS) + ')' if ids is None else str(len(ids)) + ' changed labs/lessons'}", file=sys.stderr)
    return 0


if __name__ == "__main__":
    sys.exit(main())
