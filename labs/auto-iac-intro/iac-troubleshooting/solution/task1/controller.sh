# Ticket 1: r3's host_vars logged Ansible in as the vendor's staging account; r3 trusts the key for netops only
cd /root/iac/ansible
sed -i '/^ansible_user: admin$/d' host_vars/r3.yml
