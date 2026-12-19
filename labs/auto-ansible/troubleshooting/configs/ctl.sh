#!/bin/bash
# ctl: the Ansible control node, with the web team's project as it is this morning (/root/ans). ansible-core and the
# collections are in the image (pyite/auto).
ip addr add 192.168.0.10/24 dev eth1 2>/dev/null
ip link set eth1 up
ip -6 route del default dev eth0 2>/dev/null

# --- The team's own collection, lab.ops, as its two releases (the tarballs a release job publishes).
# 1.1.0 adds the motd role's motd_contact option.
mkdir -p /srv/collections
for v in 1.0.0 1.1.0; do
  [ -f /srv/collections/lab-ops-$v.tar.gz ] && continue
  s=/root/src/lab.ops-$v; rm -rf $s; mkdir -p $s/meta $s/roles/motd/tasks $s/roles/motd/defaults $s/roles/motd/meta
  printf 'namespace: lab\nname: ops\nversion: %s\nreadme: README.md\nauthors: [Lab operations team <ops@lab.example>]\ndescription: The lab operations team'"'"'s shared roles\nlicense: [MIT]\n' $v > $s/galaxy.yml
  printf '# lab.ops\n\nThe lab operations team'"'"'s shared roles. Release %s.\n' $v > $s/README.md
  printf -- "---\nrequires_ansible: '>=2.16.0'\n" > $s/meta/runtime.yml
  if [ $v = 1.0.0 ]; then
    printf -- '---\nmotd_text: "Managed by Ansible. Changes made by hand are overwritten."\n' > $s/roles/motd/defaults/main.yml
    printf -- '---\nargument_specs:\n  main:\n    short_description: Write /etc/motd, the message a user sees at login\n    options:\n      motd_text: {type: str, description: The message}\n' > $s/roles/motd/meta/argument_specs.yml
    printf -- '---\n- name: Write /etc/motd\n  ansible.builtin.copy:\n    dest: /etc/motd\n    content: "{{ motd_text }}\\n"\n    mode: "0644"\n' > $s/roles/motd/tasks/main.yml
  else
    printf -- '---\nmotd_text: "Managed by Ansible. Changes made by hand are overwritten."\nmotd_contact: ""\n' > $s/roles/motd/defaults/main.yml
    printf -- '---\nargument_specs:\n  main:\n    short_description: Write /etc/motd, the message a user sees at login\n    options:\n      motd_text: {type: str, description: The message}\n      motd_contact: {type: str, description: "Who to call about this server (new in 1.1.0)"}\n' > $s/roles/motd/meta/argument_specs.yml
    printf -- '---\n- name: Write /etc/motd\n  ansible.builtin.copy:\n    dest: /etc/motd\n    content: |\n      {{ motd_text }}\n      {%% if motd_contact %%}Contact: {{ motd_contact }}\n      {%% endif %%}\n    mode: "0644"\n' > $s/roles/motd/tasks/main.yml
  fi
  (cd /srv/collections && ansible-galaxy collection build $s >/dev/null 2>&1)
done

# --- The project. Vault password: a test value for this lab only.
mkdir -p -m 700 /root/.ansible/vault
[ -f /root/.ansible/vault/lab ] || { printf '%s\n' 'lab-vault-pass' > /root/.ansible/vault/lab; chmod 600 /root/.ansible/vault/lab; }
p=/root/ans
[ -d $p ] && exit 0
mkdir -p $p/inventory $p/group_vars/all $p/group_vars/servers $p/host_vars $p/templates $p/collections
cat > $p/ansible.cfg <<'CFG'
[defaults]
inventory = inventory/hosts.yml
vault_identity_list = lab@~/.ansible/vault/lab
# Where Ansible searches for collections: the project's own folder, then the controller's.
collections_path = ./collections:/usr/share/ansible/collections
# Lab only: the servers make new host keys on every deploy, so ctl can't know them in advance.
host_key_checking = False
interpreter_python = auto_silent
CFG
cat > $p/inventory/hosts.yml <<'YML'
# Every machine this project manages, in groups. Variables live in group_vars/ and host_vars/.
all:
  children:
    servers:              # the two web servers (Debian 13)
      hosts:
        srv1: {ansible_host: 192.168.0.21}
        srv2: {ansible_host: 192.168.0.22}
YML
cat > $p/group_vars/servers/main.yml <<'YML'
---
# How ctl logs in to the servers; both passwords are in vault.yml, encrypted.
ansible_user: ansible
ansible_password: "{{ vault_ssh_password }}"
ansible_become_password: "{{ vault_ssh_password }}"
YML
printf -- '---\nvault_ssh_password: srv-lab-pw\n' > $p/group_vars/servers/vault.yml
ansible-vault encrypt --vault-id lab@/root/.ansible/vault/lab --encrypt-vault-id lab $p/group_vars/servers/vault.yml >/dev/null
cat > $p/group_vars/servers/web.yml <<'YML'
---
# The web site, the same on every server. Yesterday's change: port 8081 and the new title.
web_port: 8081
site_title: Team web
YML
cat > $p/host_vars/srv2.yml <<'YML'
---
# srv2: kept from the load test in October
site_title: Lab web
YML
cat > $p/templates/site.conf.j2 <<'J2'
# {{ ansible_managed }}
server {
    listen {{ web_port }};
    root /var/www/site;
    index index.html;
}
J2
cat > $p/templates/index.html.j2 <<'J2'
<h1>{{ site_title }}</h1>
<p>Served by {{ inventory_hostname }}</p>
J2
cat > $p/site.yml <<'YML'
---
# site.yml: the web site on both servers
- name: Web servers
  hosts: servers
  become: true
  tasks:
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

    - name: The site's folder, owned by the web admins
      ansible.builtin.file:
        path: /var/www/site
        state: directory
        owner: webadmin
        group: webadmins
        mode: "2775"

    - name: The home page
      ansible.builtin.template:
        src: templates/index.html.j2
        dest: /var/www/site/index.html
        owner: webadmin
        group: webadmins
        mode: "0664"

    - name: The nginx configuration for the site
      ansible.builtin.template:
        src: templates/site.conf.j2
        dest: /etc/nginx/conf.d/site.conf
        mode: "0644"
      notify: Reload nginx

    - name: Keep nginx running, now and at every boot
      ansible.builtin.systemd_service:
        name: nginx
        state: started
        enabled: true

  handlers:
    - name: Reload nginx
      ansible.builtin.systemd_service:
        name: nginx
        state: reloaded
YML
cat > $p/motd.yml <<'YML'
---
# motd.yml: the login message on every server, from the team's lab.ops collection
- name: Login message
  hosts: servers
  become: true
  roles:
    - role: lab.ops.motd
      motd_contact: "Lab operations, ops@lab.example"
YML
cat > $p/collections/requirements.yml <<'YML'
---
# The collections this project uses, each pinned to the version it was tested with
collections:
  - name: /srv/collections/lab-ops-1.1.0.tar.gz
    type: file
YML
# the collection, installed into the project
ansible-galaxy collection install /srv/collections/lab-ops-1.0.0.tar.gz -p $p/collections >/dev/null 2>&1
true
