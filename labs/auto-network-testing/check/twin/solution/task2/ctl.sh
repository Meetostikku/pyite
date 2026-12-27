# Task 2: CHG-0475 on the twin first; it breaks r1-r3 there, so the record is fixed (both ends) and tried again
# the whole script is read before it runs (it arrives on stdin, and ssh would read the rest of it)
solution() {
. /root/ntest/netbox.env
cd /root/ntest
python3 state.py twin-before --target twin
python3 change.py CHG-0475 --target twin
sleep 45                      # OSPF's dead interval: a neighbor that stops being heard is dropped after 40 s
python3 state.py twin-after --target twin
pytest -q --tb=line tests/test_intent.py --target twin --junitxml=reports/twin-CHG-0475-first.xml
# the fix: authentication on both ends of the r1-r3 link, r1's eth3 as well as r3's eth2
grep -q 'device: r1, context: ospf.auth.eth3' changes/CHG-0475.yaml || \
  sed -i 's/^  - {device: r3, context: ospf.auth.eth2, value: md5}$/&\n  - {device: r1, context: ospf.auth.eth3, value: md5}/' changes/CHG-0475.yaml
python3 change.py CHG-0475 --target twin
ntest-settle twin --up
python3 state.py twin-after --target twin
pytest -q tests/test_change.py --change CHG-0475 --before twin-before --after twin-after --junitxml=reports/twin-CHG-0475-change.xml
pytest -q tests/test_intent.py --target twin --junitxml=reports/twin-CHG-0475.xml
true
}
solution </dev/null
