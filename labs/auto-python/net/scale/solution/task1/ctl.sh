# Task 1: every router in Nornir's inventory, each in its group
cat > /root/py/scale/hosts.yaml <<'YAML'
# every router Nornir works on: its address, its group, and data of our own
r1:
  hostname: 192.168.0.1
  groups: [frr]
  data:
    status: installed
r2:
  hostname: 192.168.0.2
  groups: [frr]
  data:
    status: installed
srl1:
  hostname: 192.168.0.3
  groups: [srlinux]
  data:
    status: installed
r4:
  hostname: 192.168.0.4
  groups: [frr]
  data:
    status: planned
YAML
