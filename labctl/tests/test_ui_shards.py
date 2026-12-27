"""scripts/ci/ui-shards.py: CI's UI shards by measured time (Gitea #1767). Every listed test runs in exactly
one shard, the plan is the same in every shard, and a once-cost file's tests go to as few shards as pay."""
from __future__ import annotations

import importlib.util
import contextlib
import io
import json
import os
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
SCRIPT = REPO / "scripts" / "ci" / "ui-shards.py"
spec = importlib.util.spec_from_file_location("ui_shards", SCRIPT)
us = importlib.util.module_from_spec(spec)
spec.loader.exec_module(us)


def listing(files: dict[str, list[str]]) -> dict:
    """What `playwright test --list --reporter=json` prints, for these files and their tests."""
    return {"suites": [{"title": f, "file": f, "specs": [{"title": t} for t in ts], "suites": []}
                       for f, ts in files.items()]}


def shards(tmp_path, files, times: str, total=6, env=None):
    (tmp_path / "list.json").write_text(json.dumps(listing(files)))
    t = tmp_path / "ui-times.txt"
    t.write_text(times)
    out = []
    old = us.TIMES
    us.TIMES = t
    try:
        for i in range(1, total + 1):
            buf = io.StringIO()
            saved = dict(os.environ)
            os.environ.update(env or {})
            try:
                with contextlib.redirect_stdout(buf):
                    assert us.main([str(i), str(total), str(tmp_path / "list.json")]) == 0
            finally:
                os.environ.clear(); os.environ.update(saved)
            out.append(buf.getvalue().splitlines())
    finally:
        us.TIMES = old
    return out


FILES = {"a.spec.mjs": ["a1"], "b.spec.mjs": ["b1", "b2"], "c.spec.mjs": ["c1"],
         "scene-overlap.spec.mjs": [f"part {i}/12" for i in range(1, 13)],
         "card-stability.spec.mjs": ["l1", "l2", "l3", "l4"], "new.spec.mjs": ["n1"]}
TIMES = "\n".join(["300 a.spec.mjs", "100 b.spec.mjs", "50 c.spec.mjs", "once 120 scene-overlap.spec.mjs",
                   *[f"45 scene-overlap.spec.mjs › part {i}/12" for i in range(1, 13)],
                   *[f"100 card-stability.spec.mjs › l{i}" for i in range(1, 5)]]) + "\n"


def test_every_listed_test_lands_in_exactly_one_shard(tmp_path):
    out = shards(tmp_path, FILES, TIMES)
    lines = [l for s in out for l in s]
    assert len(lines) == len(set(lines))
    whole = {f for f in FILES if f not in us.SPLIT}
    split = {f"{f} › {t}" for f in us.SPLIT for t in FILES[f]}
    assert set(lines) == whole | split   # new.spec.mjs, never measured, is in too


def test_the_split_files_go_test_by_test_and_the_others_whole(tmp_path):
    out = shards(tmp_path, FILES, TIMES)
    homes = {l: i for i, s in enumerate(out) for l in s}
    assert "b.spec.mjs" in homes and not any(l.startswith("b.spec.mjs ›") for l in homes)
    assert len({homes[f"card-stability.spec.mjs › l{i}"] for i in range(1, 5)}) > 1


def test_the_once_cost_file_is_held_to_few_shards_unless_scene_ids_skips_its_scan(tmp_path):
    held = {i for i, s in enumerate(shards(tmp_path, FILES, TIMES)) if any(l.startswith("scene-overlap") for l in s)}
    free = {i for i, s in enumerate(shards(tmp_path, FILES, TIMES, env={"SCENE_IDS": "x"}))
            if any(l.startswith("scene-overlap") for l in s)}
    assert len(held) < 6 and len(free) >= len(held)
    given = {i for i, s in enumerate(shards(tmp_path, FILES, TIMES, env={"SCENE_KNOWN": "x", "SCENE_ALL": "x"}))
             if any(l.startswith("scene-overlap") for l in s)}
    assert given == free   # CI's own scene list (scripts/ci/scene-ids.py) skips the scan too


def test_the_plan_is_the_same_every_time(tmp_path):
    assert shards(tmp_path, FILES, TIMES) == shards(tmp_path, FILES, TIMES)


def test_the_longest_shard_is_no_longer_than_playwrights_file_deal(tmp_path):
    times, once = {}, {}
    for l in TIMES.splitlines():
        if l.startswith("once "):
            once[l.split(None, 2)[2]] = float(l.split()[1])
        else:
            times[l.split(None, 1)[1]] = float(l.split()[0])
    bins = us.plan(us.units(listing(FILES), times), 6, once)
    whole_file_max = 120 + 12 * 45   # scene-overlap alone, as one shard took it before
    assert max(b[0] for b in bins) < whole_file_max
