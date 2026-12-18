# Task 2: a playbook that puts the rendered file on each router and reloads FRR from it
cd /root/iac/ansible
cat > site.yml <<'YAML'
- name: Configure the routers from their variables
  hosts: routers
  gather_facts: false
  tasks:
    - name: Put the rendered configuration on the router
      ansible.builtin.template:
        src: templates/frr.conf.j2
        dest: "{{ frr_intended }}"
        mode: "0640"

    - name: Make FRR's running configuration match the file
      ansible.builtin.command: /usr/lib/frr/frr-reload.py --reload {{ frr_intended }}
YAML
ansible-playbook site.yml
