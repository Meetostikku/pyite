# Task 1: all three routers in the routers group, each with the address Ansible connects to
cat > /root/iac/ansible/inventory.yml <<'YAML'
all:
  children:
    routers:
      hosts:
        r1:
          ansible_host: 192.168.0.1
        r2:
          ansible_host: 192.168.0.2
        r3:
          ansible_host: 192.168.0.3
YAML
cd /root/iac/ansible && ansible routers -m ping -o
