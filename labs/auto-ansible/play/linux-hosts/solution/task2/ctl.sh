# Task 2: a group and a user on both servers
cd /root/ans
cat > site.yml <<'YAML'
---
# site.yml: the web servers, from a fresh Debian install to a running site
- name: Web servers
  hosts: servers
  become: true
  tasks:
    - name: Trust the lab archive's signing key
      ansible.builtin.copy:
        src: /srv/repo/lab-archive.asc
        dest: /etc/apt/keyrings/lab-archive.asc
        mode: "0644"

    - name: Use ctl's lab repository
      ansible.builtin.copy:
        dest: /etc/apt/sources.list.d/lab.sources
        content: |
          Types: deb
          URIs: http://192.168.0.10/debian
          Suites: lab
          Components: main
          Signed-By: /etc/apt/keyrings/lab-archive.asc
        mode: "0644"

    - name: Install hello from it
      ansible.builtin.apt:
        name: hello
        state: present
        update_cache: true
        cache_valid_time: 3600

    - name: The webadmins group
      ansible.builtin.group:
        name: webadmins
        state: present

    - name: The webadmin user, a member of webadmins
      ansible.builtin.user:
        name: webadmin
        comment: Web site administrator
        groups: [webadmins]
        append: true
        shell: /bin/bash
YAML
ansible-playbook site.yml
