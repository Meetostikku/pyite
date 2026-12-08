# Task 1: reload FRR only when the file changed, from a handler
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
      notify: reload frr

  handlers:
    - name: reload frr
      ansible.builtin.command: /usr/lib/frr/frr-reload.py --reload {{ frr_intended }}
YAML
ansible-playbook site.yml
