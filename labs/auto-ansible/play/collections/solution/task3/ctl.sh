# Task 3: the team's collection lab.ops, pinned to 1.1.0 and installed into the project; its motd role on both servers
cd /root/ans
grep -q "lab-ops-1.1.0.tar.gz" collections/requirements.yml || cat >> collections/requirements.yml <<'YAML'
  - name: /srv/collections/lab-ops-1.1.0.tar.gz
    type: file
YAML
ansible-galaxy collection install -r collections/requirements.yml -p ./collections --offline
grep -q "^- name: Login message" site.yml || cat >> site.yml <<'YAML'

- name: Login message
  hosts: servers
  become: true
  roles:
    - role: lab.ops.motd
      motd_contact: "Lab operations, ops@lab.example"
YAML
ansible-playbook site.yml
