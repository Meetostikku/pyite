# Task 2: ctl's key for the ansible account (ansible.posix) and a narrow sudo rule for webadmins (community.general)
cd /root/ans
grep -q "^- name: Access to the servers" site.yml || cat >> site.yml <<'YAML'

- name: Access to the servers
  hosts: servers
  become: true
  tasks:
    - name: Let ctl's public key log in as ansible
      ansible.posix.authorized_key:
        user: ansible
        key: "{{ lookup('ansible.builtin.file', '/root/.ssh/id_ed25519.pub') }}"

    - name: Web admins may reload nginx, and nothing else, without a password
      community.general.sudoers:
        name: webadmins-nginx
        group: webadmins
        commands: /usr/bin/systemctl reload nginx
        nopassword: true
YAML
ansible-playbook site.yml
# from now on ctl logs in with its key; only sudo still needs the password
cat > group_vars/servers/main.yml <<'YAML'
---
# How ctl logs in to the servers: with ctl's SSH key (ans-play-collections). sudo still asks for the account's
# password; a test password for this lab series only, which ans-play-vault takes out of plain text.
ansible_user: ansible
ansible_become_password: srv-lab-pw
YAML
ansible servers -m ansible.builtin.ping
