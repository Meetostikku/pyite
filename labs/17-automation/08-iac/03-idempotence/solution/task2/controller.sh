# Task 2: compare the router's running configuration with the file on every run, even in --check mode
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

    - name: Look for drift between running and the file
      ansible.builtin.command: /usr/lib/frr/frr-reload.py --test {{ frr_intended }}
      register: drift
      changed_when: drift.stdout | trim | length > 0
      check_mode: false
      notify: reload frr

    - name: Show the drift
      ansible.builtin.debug:
        var: drift.stdout_lines
      when: drift is changed

  handlers:
    - name: reload frr
      ansible.builtin.command: /usr/lib/frr/frr-reload.py --reload {{ frr_intended }}
YAML
ansible-playbook site.yml
