# Task 1: ansible-lint's production profile, offline, and the colleague's playbook fixed until it passes
cd /root/ans
cat > .ansible-lint <<'YAML'
---
# ansible-lint's settings for this project
profile: production     # the strictest of the built-in rule sets
offline: true           # never try to download collections or check for updates
exclude_paths:
  - collections/        # installed collections are other people's code
YAML
cat > maintenance.yml <<'YAML'
---
# maintenance.yml: the weekly clean-up on the web servers
- name: Weekly maintenance on the web servers
  hosts: servers
  become: true
  tasks:
    - name: Find nginx logs older than 30 days
      ansible.builtin.find:
        paths: /var/log/nginx
        patterns: "*.gz"
        age: 30d
      register: old_logs

    - name: Delete them
      ansible.builtin.file:
        path: "{{ item.path }}"
        state: absent
      loop: "{{ old_logs.files }}"

    - name: Keep hello installed
      ansible.builtin.apt:
        name: hello
        state: present
YAML
ansible-lint
