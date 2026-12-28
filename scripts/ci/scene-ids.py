#!/usr/bin/env python3
"""The labs and lessons whose workbook has a scene card, once, for the UI shards (Gitea #1767). Prints, for
$GITHUB_OUTPUT:

  scene_all=a,b,...    every lab with a scene card (a ```show block with a scene: key), in course order
  scene_known=a,b,...  every lab this looked at, with or without one

scene-overlap.spec.mjs scanned the course for these itself, a request per lab: ~124-140 s in each of the three
shards that ran its parts, the shards' long pole. This takes ~6 s, from the same labs (core.all_labs(), as
GET /api/labs) and the same workbook text (lab.readme(), as GET /api/labs/<id>), set up as the UI test server is
(scripts/ui-tests/serve.py: no packs, no settings file, every kind on). The spec still scans, as before, every lab
its server lists that is not in scene_known (one a test made, say): a lab can't be missed.

  usage: scripts/ci/scene-ids.py
"""
from __future__ import annotations

import re
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "labctl"))
from pyite import core  # noqa: E402

# the spec's own test, in Python: a ```show block (up to its closing fence) with a line starting "scene:"
SCENE = re.compile(r"^```show[^\n]*\n(?:(?!^```)[\s\S])*?^scene:", re.M)


def main() -> int:
    import tempfile
    core.PACKS_DIR = Path(tempfile.mkdtemp(prefix="pyite-scene-ids-"))   # as serve.py: no packs
    core.SETTINGS = core.PACKS_DIR / "settings.yaml"                        # and no settings: every kind on
    core._SETTINGS = (None, {})
    labs = core.all_labs()
    ids = [lab.id for lab in labs if SCENE.search(lab.readme() or "")]
    print("scene_all=" + ",".join(ids))
    print("scene_known=" + ",".join(lab.id for lab in labs))
    print(f"scene-ids: {len(ids)} of {len(labs)} labs have scene cards", file=sys.stderr)
    return 0


if __name__ == "__main__":
    sys.exit(main())
