# Task 3: CHG-0457 approved 10.255.1.53/32 on r1: record it in the design, load it, and run drift.py again
. /root/sot/netbox.env; export PATH=/opt/pyite/venv/bin:$PATH
sot-wait
cd /root/sot/design
grep -q '10.255.1.0/24' gen_design.py || sed -i 's|^EXTRA_PREFIXES = \[.*|&\n    {"prefix": "10.255.1.0/24", "status": "active", "description": "service addresses"},|' gen_design.py
grep -q '10.255.1.53/32' gen_design.py || sed -i 's|^EXTRA_ADDRESSES = \[.*|&\n    ("r1", "lo", "10.255.1.53/32", "DNS resolver (CHG-0457)"),|' gen_design.py
python3 gen_design.py
cd /root/sot/ansible && ansible-playbook load.yml
cd /root/sot/reconcile && python3 drift.py
