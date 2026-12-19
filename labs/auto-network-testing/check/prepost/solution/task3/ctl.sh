# Task 3: test_change.py fails on anything a change did not promise; it passes CHG-0470 and catches CHG-0471
# the whole script is read before it runs (it arrives on stdin, and ssh would read the rest of it)
solution() {
. /root/ntest/netbox.env
cat > /root/ntest/tests/test_change.py <<'PY'
"""test_change.py: a change may change what its record promises (expect:), and nothing else.

  pytest tests/test_change.py --change CHG-0470 --before before --after after
"""
from pathlib import Path

import pytest
import yaml

from diff import differences, load

ROUTERS = ["r1", "r2", "r3"]


@pytest.fixture(scope="module")
def changed(request):
    """The keys ("r1 routes 172.16.2.0/24") that differ between the two snapshots."""
    before, after = load(request.config.getoption("--before")), load(request.config.getoption("--after"))
    return {f"{r} {s} {k}": (old, new) for r, s, k, old, new in differences(before, after)}


@pytest.fixture(scope="module")
def promised(request):
    """The keys the change record says will change."""
    name = request.config.getoption("--change")
    record = yaml.safe_load((Path("/root/ntest/changes") / f"{name}.yaml").read_text())
    return set(record["expect"])


@pytest.mark.parametrize("router", ROUTERS)
def test_nothing_unexpected(router, changed, promised):
    surprises = {k: v for k, v in changed.items() if k.startswith(router + " ") and k not in promised}
    assert not surprises, f"{router} changed where the record promised nothing: {surprises}"


@pytest.mark.parametrize("router", ROUTERS)
def test_promise_kept(router, changed, promised):
    missing = {k for k in promised if k.startswith(router + " ") and k not in changed}
    assert not missing, f"{router} did not change as the record promised: {sorted(missing)}"
PY
cd /root/ntest
pytest -q tests/test_change.py --change CHG-0470 --junitxml=reports/CHG-0470.xml
python3 state.py before-0471
python3 change.py CHG-0471
ntest-settle prod --up
python3 state.py after-0471
pytest -q --tb=line tests/test_change.py --change CHG-0471 --before before-0471 --after after-0471 --junitxml=reports/CHG-0471.xml
python3 change.py CHG-0471 --revert
ntest-settle prod --up
true
}
solution </dev/null
