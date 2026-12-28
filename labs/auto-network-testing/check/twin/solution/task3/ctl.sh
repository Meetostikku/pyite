# Task 3: the twin passed, so production gets CHG-0475: snapshot, deploy, snapshot, the same tests, the two reports side by side
# the whole script is read before it runs (it arrives on stdin, and ssh would read the rest of it)
solution() {
. /root/ntest/netbox.env
cd /root/ntest
ntest-settle prod --up
python3 state.py prod-before
python3 deploy/deploy.py
ntest-settle prod --up
python3 state.py prod-after
pytest -q tests/test_change.py --change CHG-0475 --before prod-before --after prod-after --junitxml=reports/prod-CHG-0475-change.xml
pytest -q tests/test_intent.py --junitxml=reports/prod-CHG-0475.xml
ntest-report reports/twin-CHG-0475.xml reports/prod-CHG-0475.xml
true
}
solution </dev/null
