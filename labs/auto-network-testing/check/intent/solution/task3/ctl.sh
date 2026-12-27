# Task 3: run the suite against CHG-0472's network, keep the report, revert, and run it green again
# the whole script is read before it runs (it arrives on stdin, and ssh would read the rest of it)
solution() {
. /root/ntest/netbox.env
cd /root/ntest
python3 change.py CHG-0472
ntest-settle prod
pytest -q --tb=line tests/test_intent.py --junitxml=reports/CHG-0472.xml
python3 change.py CHG-0472 --revert
ntest-settle prod --up
pytest -q tests/test_intent.py --junitxml=reports/prod.xml
true
}
solution </dev/null
