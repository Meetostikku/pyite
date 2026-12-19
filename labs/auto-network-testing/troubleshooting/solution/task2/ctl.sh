# Ticket 2: the missing test (every managed router has intents), shown failing, then r1 back in NetBox's design
# the whole script is read before it runs (it arrives on stdin, and ssh would read the rest of it)
solution() {
. /root/ntest/netbox.env
ntest-wait
cd /root/ntest
cat > tests/test_coverage.py <<'PY'
"""test_coverage.py: the suite tests every router ctl manages. A router with no intents is a router no test looks at.

  pytest tests/test_coverage.py
"""
from pathlib import Path

import pytest
import yaml

INTENTS = yaml.safe_load((Path(__file__).parent / "intents.yaml").read_text())
HOSTS = yaml.safe_load(open("/root/ntest/nornir/hosts.yaml"))
MANAGED = sorted(v["data"]["device"] for v in HOSTS.values() if "prod" in v["groups"])


@pytest.mark.parametrize("router", MANAGED)
def test_router_has_intents(router):
    kinds = [kind for kind, items in INTENTS.items() if any(router in (i.get("router"), i.get("a"), i.get("b")) for i in items)]
    assert {"links", "ospf", "bgp", "loopbacks"} <= set(kinds), \
        f"{router} is in the inventory, but the generated intents only cover it in: {kinds or 'nothing'}"
PY
[ -f reports/ticket2-before.xml ] || pytest -q --tb=line tests/test_coverage.py --junitxml=reports/ticket2-before.xml
# r1 has been offline in NetBox since CHG-0479's maintenance window: the generator skips it, and so does every test
cat > changes/CHG-0482.yaml <<'YAML'
id: CHG-0482
title: "r1: back in service after CHG-0479"
requested_by: incident, test coverage
netbox:
  - {device: r1, status: active}
expect: []
YAML
python3 change.py CHG-0482
ntest-settle prod --up
python3 gen_intents.py
pytest -q tests/test_coverage.py tests/test_intent.py tests/test_lans.py --junitxml=reports/ticket2-after.xml
true
}
solution </dev/null
