#!/bin/bash
# ctl: the Ansible control node. ansible-core, ansible-lint and the collections are in the image (pyite/auto); this
# script gives ctl its address, the lab's APT repository, an SSH key pair, the team's own collection and the
# Ansible project the series starts from.
ip addr add 192.168.0.10/24 dev eth1 2>/dev/null
ip link set eth1 up
ip -6 route del default dev eth0 2>/dev/null

# --- The lab's APT repository: the site has no Internet, so ctl serves the Debian packages its servers may install,
# signed with ctl's own key, over HTTP (the same method as the linux-packages module's repo1).
arch=$(dpkg --print-architecture)
export GNUPGHOME=/root/.gnupg; mkdir -p -m 700 $GNUPGHOME
if [ ! -s /srv/repo/lab-archive.asc ]; then
  gpg --batch --pinentry-mode loopback --passphrase '' --quick-gen-key "Lab archive <archive@lab.example>" ed25519 sign never 2>/dev/null
  d=/srv/repo/debian; mkdir -p $d/pool/main $d/dists/lab/main/binary-$arch
  cp /opt/pyite/pkg/debian/*.deb $d/pool/main/
  ( cd $d
    apt-ftparchive packages pool > dists/lab/main/binary-$arch/Packages
    gzip -9kf dists/lab/main/binary-$arch/Packages
    apt-ftparchive -o APT::FTPArchive::Release::Origin=Lab -o APT::FTPArchive::Release::Label=Lab \
      -o APT::FTPArchive::Release::Suite=lab -o APT::FTPArchive::Release::Codename=lab \
      -o APT::FTPArchive::Release::Architectures=$arch -o APT::FTPArchive::Release::Components=main \
      release dists/lab > dists/lab/Release.tmp && mv dists/lab/Release.tmp dists/lab/Release
    gpg --batch --yes -u archive@lab.example --clearsign -o dists/lab/InRelease dists/lab/Release )
  gpg --armor --export archive@lab.example > /srv/repo/lab-archive.asc
fi
cat > /etc/nginx/sites-available/default <<'CONF'
server {
    listen 192.168.0.10:80 default_server;
    root /srv/repo;
    autoindex on;
}
CONF
systemctl enable --now nginx.service 2>/dev/null

# --- ctl's own SSH key pair. The first lab logs in with passwords; ans-play-collections installs this public key.
[ -f /root/.ssh/id_ed25519 ] || ssh-keygen -q -t ed25519 -N '' -C ansible@ctl -f /root/.ssh/id_ed25519

# --- The team's own collection, lab.ops, as its two releases: the tarballs a release job would publish.
# 1.1.0 adds the motd role's motd_contact option. Built here from source, offline (ansible-galaxy collection build).
mkdir -p /srv/collections
for v in 1.0.0 1.1.0; do
  [ -f /srv/collections/lab-ops-$v.tar.gz ] && continue
  s=/root/src/lab.ops-$v; rm -rf $s; mkdir -p $s/meta $s/roles/motd/tasks $s/roles/motd/defaults $s/roles/motd/meta
  cat > $s/galaxy.yml <<YML
namespace: lab
name: ops
version: $v
readme: README.md
authors: [Lab operations team <ops@lab.example>]
description: The lab operations team's shared roles
license: [MIT]
YML
  printf '# lab.ops\n\nThe lab operations team'"'"'s shared roles. Release %s.\n' $v > $s/README.md
  printf -- "---\nrequires_ansible: '>=2.16.0'\n" > $s/meta/runtime.yml
  if [ $v = 1.0.0 ]; then
    cat > $s/roles/motd/defaults/main.yml <<'YML'
---
motd_text: "Managed by Ansible. Changes made by hand are overwritten."
YML
    cat > $s/roles/motd/meta/argument_specs.yml <<'YML'
---
argument_specs:
  main:
    short_description: Write /etc/motd, the message a user sees at login
    options:
      motd_text: {type: str, description: The message}
YML
    cat > $s/roles/motd/tasks/main.yml <<'YML'
---
- name: Write /etc/motd
  ansible.builtin.copy:
    dest: /etc/motd
    content: "{{ motd_text }}\n"
    mode: "0644"
YML
  else
    cat > $s/roles/motd/defaults/main.yml <<'YML'
---
motd_text: "Managed by Ansible. Changes made by hand are overwritten."
motd_contact: ""
YML
    cat > $s/roles/motd/meta/argument_specs.yml <<'YML'
---
argument_specs:
  main:
    short_description: Write /etc/motd, the message a user sees at login
    options:
      motd_text: {type: str, description: The message}
      motd_contact: {type: str, description: "Who to call about this server (new in 1.1.0)"}
YML
    cat > $s/roles/motd/tasks/main.yml <<'YML'
---
- name: Write /etc/motd
  ansible.builtin.copy:
    dest: /etc/motd
    content: |
      {{ motd_text }}
      {% if motd_contact %}Contact: {{ motd_contact }}
      {% endif %}
    mode: "0644"
YML
  fi
  (cd /srv/collections && ansible-galaxy collection build $s >/dev/null 2>&1)
done

# --- The Ansible project the series works in: the inventory, the variables, and nothing else yet.
p=/root/ans
mkdir -p $p/inventory $p/group_vars/all $p/group_vars/servers $p/group_vars/frr $p/group_vars/srl $p/host_vars $p/templates $p/files
[ -f $p/ansible.cfg ] || cat > $p/ansible.cfg <<'CFG'
[defaults]
inventory = inventory/hosts.yml
# Where Ansible searches for collections: the project's own folder, then the controller's.
collections_path = ./collections:/usr/share/ansible/collections
# Lab only: the servers make new host keys on every deploy, so ctl can't know them in advance (Security lens).
host_key_checking = False
interpreter_python = auto_silent
CFG
[ -f $p/inventory/hosts.yml ] || cat > $p/inventory/hosts.yml <<'YML'
# Every machine this project manages, in groups. Variables live in group_vars/ and host_vars/.
all:
  children:
    servers:              # the two web servers (Debian 13)
      hosts:
        srv1: {ansible_host: 192.168.0.21}
        srv2: {ansible_host: 192.168.0.22}
    routers:
      children:
        frr:              # FRRouting, over SSH to vtysh (the frr.frr collection)
          hosts:
            r1: {ansible_host: 192.168.0.1}
        srl:              # Nokia SR Linux, over its JSON-RPC API (the nokia.srlinux collection)
          hosts:
            srl1: {ansible_host: 192.168.0.2}
YML
[ -f $p/group_vars/servers/main.yml ] || cat > $p/group_vars/servers/main.yml <<'YML'
# How ctl logs in to the servers. Test passwords for this lab series only; ans-play-vault takes them out of
# plain text.
ansible_user: ansible
ansible_password: srv-lab-pw
ansible_become_password: srv-lab-pw
YML
[ -f $p/maintenance.yml ] || cat > $p/maintenance.yml <<'YML'
# maintenance.yml: a colleague's weekly clean-up, written in a hurry (ans-play-testing lints it)
- hosts: servers
  become: yes
  tasks:
  - name: clean old logs
    shell: find /var/log/nginx -name '*.gz' -mtime +30 -delete
  - apt: name=hello state=latest
YML
true
