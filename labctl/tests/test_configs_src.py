"""A lab whose configs/ is generated from a configs-src/ (build.sh) must match a fresh build: a file added to
configs/ only would be deleted by the next build.sh (#1922, chg-troubleshooting's sealed init scripts)."""
import shutil
import subprocess
from pathlib import Path

import pytest

REPO = Path(__file__).resolve().parents[2]
BUILDS = sorted(REPO.glob("labs/**/configs-src/build.sh"))


def _tree(d: Path) -> dict[str, bytes]:
    return {str(p.relative_to(d)): p.read_bytes() for p in sorted(d.rglob("*")) if p.is_file()}


def test_there_is_a_build_to_check():
    assert BUILDS, "no configs-src/build.sh found: the glob is wrong, or this test can go"


@pytest.mark.parametrize("build", BUILDS, ids=lambda b: str(b.parent.parent.relative_to(REPO)))
def test_configs_match_a_fresh_build(build, tmp_path):
    module = build.parent.parent
    copy = tmp_path / module.name
    shutil.copytree(module, copy, symlinks=True)
    labs = [d.name for d in build.parent.iterdir() if d.is_dir() and (module / d.name / "configs").is_dir()]
    assert labs, f"{build}: no lab folder with a configs/ next to configs-src/"
    subprocess.run(["bash", str(copy / "configs-src" / "build.sh"), *labs], check=True, capture_output=True,
                   timeout=300)
    for lab in labs:
        want, got = _tree(module / lab / "configs"), _tree(copy / lab / "configs")
        only_committed = sorted(set(want) - set(got))
        only_built = sorted(set(got) - set(want))
        differ = sorted(f for f in set(want) & set(got) if want[f] != got[f])
        assert not (only_committed or only_built or differ), (
            f"{lab}/configs is not what configs-src/build.sh writes (edit configs-src/, then run build.sh):"
            f" only in configs/ {only_committed}, only in the build {only_built}, different {differ}")
