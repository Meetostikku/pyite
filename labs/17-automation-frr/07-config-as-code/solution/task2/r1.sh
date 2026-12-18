# Task 2: save the golden checkpoint, a full copy of running as YANG JSON, and note its commit
vtysh -c 'configure terminal' -c 'mgmt save-config running /etc/frr/golden.json'
vtysh -c 'show mgmt commit-history' | awk '$1 == "0" {print $2}' > /etc/frr/golden.commit
