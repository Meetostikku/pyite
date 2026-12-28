# Task 3: one change in the design (the r2–r3 cable), loaded; then a second run that changes nothing
. /root/sot/netbox.env; export PATH=/opt/pyite/venv/bin:$PATH
sot-wait
cd /root/sot/design
grep -q '("r2", "eth3", "r3", "eth3")' gen_design.py || \
  sed -i 's/^CABLES_ONLY = \[.*/&\n    ("r2", "eth3", "r3", "eth3"),/' gen_design.py
python3 gen_design.py
cd /root/sot/ansible && ansible-playbook load.yml && ansible-playbook load.yml
