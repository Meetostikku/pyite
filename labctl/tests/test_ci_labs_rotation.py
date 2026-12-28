"""The nightly lab run's rotation by date and its known-red baseline (scripts/ci/labs_rotation.py)."""
import datetime as dt
import importlib.util
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location("labs_rotation", ROOT / "scripts" / "ci" / "labs_rotation.py")
lr = importlib.util.module_from_spec(spec)
spec.loader.exec_module(lr)


def test_four_consecutive_nights_cover_every_shard_once():
    start = dt.date(2026, 12, 21)
    got = [lr.rotation_shard(start + dt.timedelta(days=i), 4) for i in range(8)]
    assert sorted(got[:4]) == [1, 2, 3, 4]
    assert got[:4] == got[4:]          # the cycle repeats every 4 nights


def test_rotation_depends_only_on_the_date():
    d = dt.date(2027, 3, 1)
    assert lr.rotation_shard(d, 4) == lr.rotation_shard(d, 4)
    assert lr.rotation_shard(d, 1) == 1


def test_known_red_file_and_judgement(tmp_path):
    f = tmp_path / "known.txt"
    f.write_text("# header\n\nlab-a  #12 broken image\nlab-b #13\n")
    known = lr.load_known_red(f)
    assert known == {"lab-a": "#12 broken image", "lab-b": "#13"}
    new, again, fixed = lr.judge(["lab-a", "lab-c"], ["lab-b", "lab-d"], known)
    assert new == ["lab-c"] and again == ["lab-a"] and fixed == ["lab-b"]
    assert lr.load_known_red(tmp_path / "missing.txt") == {}
