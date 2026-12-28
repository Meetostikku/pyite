# Task 3: nginx serves the site from a template; a handler reloads it when its configuration changes
cd /root/ans
cat > group_vars/servers/web.yml <<'YAML'
---
# The web site, the same on every server
web_port: 8080
site_title: Lab web
YAML
cat > templates/site.conf.j2 <<'J2'
# {{ ansible_managed }}
server {
    listen {{ web_port }};
    root /var/www/site;
    index index.html;
}
J2
cat > templates/index.html.j2 <<'J2'
<h1>{{ site_title }}</h1>
<p>Served by {{ inventory_hostname }}</p>
J2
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
YAML
ansible-playbook site.yml
