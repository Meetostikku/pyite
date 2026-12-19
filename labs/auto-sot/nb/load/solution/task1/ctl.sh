# Task 1: write the design out of gen_design.py and load its first half (places, catalogue, devices, cabling)
. /root/sot/netbox.env; export PATH=/opt/pyite/venv/bin:$PATH
sot-wait
cd /root/sot/design && python3 gen_design.py
cd /root/sot/ansible && ansible-playbook load.yml
