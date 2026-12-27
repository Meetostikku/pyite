# Ticket 2: the render time in the template made every rendered file new on every run, so the template task
# reported changed and notified the reload each time. Without it, a run with no change reports ok.
cd /root/iac/ansible
sed -i "/^! rendered {{ now(/d" roles/frr/templates/frr.conf.j2
ansible-playbook site.yml
